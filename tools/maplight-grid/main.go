// maplight-grid generates Mapsake's compact equal-area land grid from the bundled country GeoJSON.
//
// The runtime never ships a second global bitmap or calls a coverage API. Each 2 km² Lambert
// cylindrical equal-area row is stored as country-owned run-length spans. Reveal circles become
// row intervals that can be unioned and intersected with these spans without double-counting.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"math"
	"os"
	"sort"
)

const (
	earthRadiusKM = 6371.0088
	cellKM        = 2.0
)

type featureCollection struct {
	Features []feature `json:"features"`
}

type feature struct {
	Properties struct {
		ISO2      string `json:"iso_a2"`
		Continent string `json:"continent"`
	} `json:"properties"`
	Geometry struct {
		Type        string          `json:"type"`
		Coordinates json.RawMessage `json:"coordinates"`
	} `json:"geometry"`
}

type country struct {
	ISO2      string
	Continent string
	Polygons  [][][][]float64
}

type edge struct {
	country int
	group   int
	lon1    float64
	lat1    float64
	lon2    float64
	lat2    float64
}

type groupKey struct {
	country int
	group   int
}

type output struct {
	Version                   int      `json:"version"`
	CellKilometers            float64  `json:"cellKilometers"`
	Columns                   int      `json:"columns"`
	Rows                      int      `json:"rows"`
	EarthLandSquareKilometers float64  `json:"earthLandSquareKilometers"`
	Countries                 []string `json:"countries"`
	Continents                []string `json:"continents"`
	RowOffsets                []int    `json:"rowOffsets"`
	Spans                     []int    `json:"spans"`
}

func main() {
	in := flag.String("in", "Mapsake/Mapsake/Resources/countries-10m.geojson", "input country GeoJSON")
	out := flag.String("out", "Mapsake/Mapsake/Resources/maplight-land-grid-v1.json", "output grid JSON")
	flag.Parse()

	data, err := os.ReadFile(*in)
	must(err)
	var fc featureCollection
	must(json.Unmarshal(data, &fc))

	countries := collectCountries(fc.Features)
	columns := int(math.Ceil(2 * math.Pi * earthRadiusKM / cellKM))
	rows := int(math.Ceil(2 * earthRadiusKM / cellKM))
	buckets := make([][]edge, rows)
	group := 0
	for ci, c := range countries {
		for _, polygon := range c.Polygons {
			addPolygonEdges(buckets, polygon, ci, group, rows)
			group++
		}
	}

	rowOffsets := make([]int, rows+1)
	spans := make([]int, 0, rows*12)
	owner := make([]int, columns)
	landCells := 0
	for row := 0; row < rows; row++ {
		for i := range owner {
			owner[i] = -1
		}
		lat := rowLatitude(row, rows)
		crossings := map[groupKey][]float64{}
		for _, e := range buckets[row] {
			if !crosses(lat, e.lat1, e.lat2) {
				continue
			}
			t := (lat - e.lat1) / (e.lat2 - e.lat1)
			lon := e.lon1 + t*(e.lon2-e.lon1)
			k := groupKey{country: e.country, group: e.group}
			crossings[k] = append(crossings[k], lon)
		}
		keys := make([]groupKey, 0, len(crossings))
		for k := range crossings {
			keys = append(keys, k)
		}
		sort.Slice(keys, func(i, j int) bool {
			if keys[i].country == keys[j].country {
				return keys[i].group < keys[j].group
			}
			return keys[i].country < keys[j].country
		})
		for _, k := range keys {
			xs := crossings[k]
			sort.Float64s(xs)
			for i := 0; i+1 < len(xs); i += 2 {
				fillLongitudeInterval(owner, xs[i], xs[i+1], k.country, columns)
			}
		}
		for start := 0; start < columns; {
			ci := owner[start]
			if ci < 0 {
				start++
				continue
			}
			end := start + 1
			for end < columns && owner[end] == ci {
				end++
			}
			spans = append(spans, ci, start, end-1)
			landCells += end - start
			start = end
		}
		rowOffsets[row+1] = len(spans) / 3
	}

	result := output{
		Version:                   1,
		CellKilometers:            cellKM,
		Columns:                   columns,
		Rows:                      rows,
		EarthLandSquareKilometers: float64(landCells) * cellKM * cellKM,
		RowOffsets:                rowOffsets,
		Spans:                     spans,
	}
	for _, c := range countries {
		result.Countries = append(result.Countries, c.ISO2)
		result.Continents = append(result.Continents, continentCode(c.Continent))
	}
	encoded, err := json.Marshal(result)
	must(err)
	must(os.WriteFile(*out, encoded, 0o644))
	fmt.Printf("maplight grid: %d x %d, %d land cells, %.0f km², %d spans, %d bytes\n",
		columns, rows, landCells, result.EarthLandSquareKilometers, len(spans)/3, len(encoded))
}

func collectCountries(features []feature) []country {
	byISO := map[string]*country{}
	for _, f := range features {
		if len(f.Properties.ISO2) != 2 || f.Properties.ISO2 == "-99" {
			continue
		}
		c := byISO[f.Properties.ISO2]
		if c == nil {
			c = &country{ISO2: f.Properties.ISO2, Continent: f.Properties.Continent}
			byISO[c.ISO2] = c
		}
		switch f.Geometry.Type {
		case "Polygon":
			var p [][][]float64
			must(json.Unmarshal(f.Geometry.Coordinates, &p))
			c.Polygons = append(c.Polygons, p)
		case "MultiPolygon":
			var p [][][][]float64
			must(json.Unmarshal(f.Geometry.Coordinates, &p))
			c.Polygons = append(c.Polygons, p...)
		}
	}
	keys := make([]string, 0, len(byISO))
	for k := range byISO {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	out := make([]country, 0, len(keys))
	for _, k := range keys {
		out = append(out, *byISO[k])
	}
	return out
}

func addPolygonEdges(buckets [][]edge, rings [][][]float64, country, group, rows int) {
	for _, raw := range rings {
		if len(raw) < 3 {
			continue
		}
		ring := unwrap(raw)
		for i := 0; i < len(ring)-1; i++ {
			a, b := ring[i], ring[i+1]
			if len(a) < 2 || len(b) < 2 || a[1] == b[1] {
				continue
			}
			e := edge{country: country, group: group, lon1: a[0], lat1: a[1], lon2: b[0], lat2: b[1]}
			minLat, maxLat := math.Min(a[1], b[1]), math.Max(a[1], b[1])
			lo := clamp(rowForLatitude(minLat)-1, 0, rows-1)
			hi := clamp(rowForLatitude(maxLat)+1, 0, rows-1)
			for row := lo; row <= hi; row++ {
				lat := rowLatitude(row, rows)
				if crosses(lat, minLat, maxLat) {
					buckets[row] = append(buckets[row], e)
				}
			}
		}
	}
}

func unwrap(raw [][]float64) [][]float64 {
	out := make([][]float64, len(raw))
	var previous float64
	for i, point := range raw {
		if len(point) < 2 {
			continue
		}
		lon := point[0]
		if i > 0 {
			for lon-previous > 180 {
				lon -= 360
			}
			for lon-previous < -180 {
				lon += 360
			}
		}
		out[i] = []float64{lon, point[1]}
		previous = lon
	}
	return out
}

func crosses(v, a, b float64) bool {
	lo, hi := math.Min(a, b), math.Max(a, b)
	return v >= lo && v < hi
}

func rowForLatitude(lat float64) int {
	y := earthRadiusKM * math.Sin(lat*math.Pi/180)
	return int(math.Floor((y + earthRadiusKM) / cellKM))
}

func rowLatitude(row, rows int) float64 {
	y := -earthRadiusKM + (float64(row)+0.5)*cellKM
	y = math.Max(-earthRadiusKM, math.Min(earthRadiusKM, y))
	return math.Asin(y/earthRadiusKM) * 180 / math.Pi
}

func fillLongitudeInterval(owner []int, lo, hi float64, country, columns int) {
	if hi < lo {
		lo, hi = hi, lo
	}
	for lo < -180 {
		lo += 360
		hi += 360
	}
	for lo >= 180 {
		lo -= 360
		hi -= 360
	}
	if hi-lo >= 360 {
		fillColumns(owner, 0, columns-1, country)
		return
	}
	if hi <= 180 {
		fillNormalized(owner, lo, hi, country, columns)
	} else {
		fillNormalized(owner, lo, 180, country, columns)
		fillNormalized(owner, -180, hi-360, country, columns)
	}
}

func fillNormalized(owner []int, lo, hi float64, country, columns int) {
	step := 360 / float64(columns)
	start := int(math.Ceil((lo+180)/step - 0.5))
	end := int(math.Floor((hi+180)/step - 0.5))
	fillColumns(owner, clamp(start, 0, columns-1), clamp(end, 0, columns-1), country)
}

func fillColumns(owner []int, start, end, country int) {
	if end < start {
		return
	}
	for i := start; i <= end; i++ {
		if owner[i] < 0 || country < owner[i] {
			owner[i] = country
		}
	}
}

func continentCode(name string) string {
	switch name {
	case "Africa":
		return "AF"
	case "Asia":
		return "AS"
	case "Europe":
		return "EU"
	case "North America":
		return "NA"
	case "South America":
		return "SA"
	case "Oceania":
		return "OC"
	case "Antarctica":
		return "AN"
	default:
		return ""
	}
}

func clamp(v, lo, hi int) int {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

func must(err error) {
	if err != nil {
		panic(err)
	}
}
