//
//  ImportEngine.swift
//  Mapsake
//
//  The UI-free core of importing, shared by the foreground celebration flow (ImportModel)
//  and the headless background sync (BackgroundSyncService): expand parsed places into the
//  gazetteer hierarchy (offline), then merge them into the SwiftData store (dedupe by
//  kind:gazetteerID, union presence days, sum photo counts, widen dates).
//

import Foundation
import SwiftData
import Photos
import OSLog

enum ImportEngine {
    static let clusterThresholdKm = 60.0
    // Five-kilometre cells prevent photos from two nearby towns from sharing a centroid that lies
    // in a third town. Destination-key merging below still combines cells that resolve to the same
    // city, so the smaller safety cell does not fragment a genuine city visit.
    static let preciseCityClusterThresholdKm = 5.0
    private struct PhotoClusterCell: Hashable { let x: Int; let y: Int }

    /// When the nearest gazetteer city is farther than this, the area is sparse enough that the city
    /// may sit across a border, so country attribution is verified against the country polygon (see
    /// `resolveImpl`). Below it, the nearest city is trusted (dense urban areas + small enclaves),
    /// keeping the fast path and avoiding point-in-polygon work for the vast majority of clusters.
    static let borderCheckKm = 15.0

    /// Equirectangular great-circle approximation (plenty accurate at city/border scale).
    nonisolated static func distanceKm(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let meanLat = (lat1 + lat2) / 2 * .pi / 180
        let dLat = (lat2 - lat1) * .pi / 180
        let dLon = (lon2 - lon1) * .pi / 180 * cos(meanLat)
        return 6371.0 * (dLat * dLat + dLon * dLon).squareRoot()
    }

    /// Enumerate located photos (skipping already-scanned ids), cluster them spatially, and
    /// return the clusters + the new asset ids + the located-photo count. Runs OFF the main
    /// thread (PhotoKit fetch/enumerate and the metadata reads are thread-safe; the gazetteer
    /// and stores are nonisolated), so the headless background sync no longer freezes the UI.
    static func scanPhotoClusters(skip: Set<String>) async ->
        (clusters: [PhotoCluster], newIDs: [String], located: Int, indexChanged: Bool) {
        await Log.measure("import.scanPhotos") {
            await CancellableImportWork.run { await scanPhotoClustersImpl(skip: skip) }
        }
    }

    nonisolated private static func scanPhotoClustersImpl(skip: Set<String>) async ->
        (clusters: [PhotoCluster], newIDs: [String], located: Int, indexChanged: Bool) {
        let snapshot = PhotoLibraryAssetScanner.locatedNewAssets(skip: skip)
        guard !Task.isCancelled, snapshot.isComplete else { return ([], [], 0, false) }
        let cached = PhotoMetadataStore.load()
        let newAssets = snapshot.assets
        let hasRemovals = snapshot.authoritative && !PhotoIndexCoordinator.applePhotoAssetIDs(in: cached.keys)
            .subtracting(snapshot.currentLocatedIDs).isEmpty
        guard !newAssets.isEmpty else {
            Log.imports.info("Photo scan: no new located assets (already-scanned set: \(skip.count, privacy: .public))")
            if hasRemovals { PendingPhotoMapReconciliation.request() }
            let removed = PhotoLibraryAssetScanner.complete(snapshot)
            return ([], [], snapshot.currentLocatedIDs.count, !removed.isEmpty)
        }
        Log.imports.info("Photo scan: \(newAssets.count, privacy: .public) new located assets to read")
        // Read + cache each new located asset's metadata, then drop any that fail a per-asset filter.
        let metas = await PhotoMetadataStore.readMetas(for: newAssets) { _, _ in }
        // Metadata readers return their partial batch on cancellation for checkpointing. A
        // background sync has no checkpoint, so it must not commit that as a finished scan.
        guard !Task.isCancelled else { return ([], [], 0, false) }
        if !metas.isEmpty || hasRemovals { PendingPhotoMapReconciliation.request() }
        let changedExisting = Set(metas.compactMap { key, value in cached[key] == nil || cached[key] == value ? nil : key })
        ConstellationIndex.remove(changedExisting)
        ScannedAssetsStore.remove(changedExisting)
        PhotoMetadataStore.merge(metas)
        let removed = PhotoLibraryAssetScanner.complete(snapshot)
        let pts = PhotoMetadataStore.filteredPoints(metas)
        let clusters = photoCityClusters(pts).sorted { $0.count > $1.count }
        Log.imports.info("Photo scan: \(pts.count, privacy: .public) points after filters -> \(clusters.count, privacy: .public) clusters")
        return (clusters, Array(metas.keys), snapshot.currentLocatedIDs.count,
                !removed.isEmpty || !changedExisting.isEmpty)
    }

    /// Group already-reverse-geocoded points (Immich) by (city, state, country) into places.
    nonisolated static func groupImmich(_ points: [LocatedPoint]) -> [InferredPlace] {
        struct Key: Hashable { let city: String; let state: String; let country: String }
        var groups: [Key: (sumLat: Double, sumLon: Double, n: Int, minD: Date?, maxD: Date?, days: Set<Date>)] = [:]
        for p in points {
            let city = p.city ?? "", state = p.state ?? "", country = p.country ?? ""
            if city.isEmpty && state.isEmpty && country.isEmpty { continue }
            let key = Key(city: city, state: state, country: country)
            var g = groups[key] ?? (0, 0, 0, nil, nil, [])
            g.sumLat += p.lat; g.sumLon += p.lon; g.n += 1
            if let d = p.date {
                g.minD = min(g.minD ?? d, d); g.maxD = max(g.maxD ?? d, d)
                g.days.insert(Calendar.current.startOfDay(for: d))
            }
            groups[key] = g
        }
        let gaz = GazetteerService.shared
        Log.imports.info("Immich grouping: \(points.count, privacy: .public) points -> \(groups.count, privacy: .public) place(s)")
        return groups.map { key, g in
            let lat = g.sumLat / Double(g.n), lon = g.sumLon / Double(g.n)
            let kind: PlaceKind = key.city.isEmpty ? (key.state.isEmpty ? .country : .region) : .city
            let name = key.city.isEmpty ? (key.state.isEmpty ? key.country : key.state) : key.city
            return InferredPlace(name: name, subtitle: "", kind: kind,
                                 countryISO2: gaz.countryISO2(forName: key.country),
                                 lat: lat, lon: lon, geoKey: ImportModel.geoKey(lat, lon),
                                 photoCount: g.n, firstDate: g.minD, lastDate: g.maxD, days: Array(g.days))
        }
    }

    /// Turn photo clusters into resolvable places (each is just a coordinate; `resolve`
    /// expands it into country / region / city offline via the gazetteer).
    static func clustersToPlaces(_ clusters: [PhotoCluster]) -> [InferredPlace] {
        clusters.map { c in
            InferredPlace(name: "", subtitle: "", kind: .city, countryISO2: nil,
                          lat: c.lat, lon: c.lon, geoKey: ImportModel.geoKey(c.lat, c.lon),
                          photoCount: c.count, firstDate: c.minDate, lastDate: c.maxDate, days: Array(c.days))
        }
    }

    /// Expand each parsed place into its full gazetteer hierarchy (country + region + city +
    /// airport, by kind), deduped by "kind:gazetteerID". A coordinate becomes a city (+ its
    /// region) via `nearestCity`; an airport keeps its IATA and also yields its city/region/
    /// country. Offline (no network), so it's safe to run in a background task.
    /// `nonisolated`: every dependency (gazetteer, settings, log) is thread-safe, so callers can
    /// run the whole reverse-geocode pass in a detached task instead of stalling the main thread.

    /// Memoizes the pure gazetteer lookups of one derivation run. Cluster coordinates
    /// repeat exactly across derivePhotoMarks' filtered and unfiltered passes, and country/region
    /// records repeat across places within a single pass, so sharing one memo turns most of the
    /// per-cluster SQLite round trips into dictionary hits. Lookups are pure functions of their
    /// inputs; nil results are cached too.
    nonisolated final class ResolveMemo {
        fileprivate var places: [String: GazetteerPlace?] = [:]
    }

    nonisolated static func resolve(_ places: [InferredPlace], memo: ResolveMemo? = nil,
                                    respectExclusions: Bool = true, exclusions: [String: String]? = nil,
                                    inferNearbyPlaces: Bool = true) -> [ResolvedLocale] {
        Log.measure("import.resolve") { resolveImpl(places, memo: memo, respectExclusions: respectExclusions, exclusions: exclusions,
                                                    inferNearbyPlaces: inferNearbyPlaces) }
    }

    nonisolated private static func resolveImpl(_ places: [InferredPlace], memo: ResolveMemo? = nil,
                                                respectExclusions: Bool = true, exclusions: [String: String]? = nil,
                                                inferNearbyPlaces: Bool = true) -> [ResolvedLocale] {
        let gaz = GazetteerService.shared
        /// Route a pure gazetteer lookup through the run memo (or straight through without one).
        func cached(_ key: String, _ lookup: () -> GazetteerPlace?) -> GazetteerPlace? {
            guard let memo else { return lookup() }
            if let hit = memo.places[key] { return hit }
            let value = lookup()
            memo.places[key] = value
            return value
        }
        // Read the exclude list ONCE: isBlacklisted re-decodes the whole list from UserDefaults
        // per call, and this loop consulted it up to 5x per place.
        let blacklist = respectExclusions ? (exclusions ?? RecordSettings.blacklist) : [:]
        var byKey: [String: ResolvedLocale] = [:]
        func add(_ kind: PlaceKind, _ id: String, _ name: String, country: String, region: String?,
                 continent: String?, lat: Double?, lon: Double?, _ first: Date?, _ last: Date?, _ photos: Int,
                 _ days: [Date]) {
            guard !id.isEmpty, !country.isEmpty else { return }
            if blacklist[RecordSettings.blacklistKey(kind, id)] != nil { return }   // user excluded this exact place
            let key = "\(kind.rawValue):\(id)"
            if var loc = byKey[key] {
                if let f = first { loc.firstDate = min(loc.firstDate ?? f, f) }
                if let l = last { loc.lastDate = max(loc.lastDate ?? l, l) }
                loc.photoCount += photos
                loc.days.formUnion(days)
                byKey[key] = loc
            } else {
                byKey[key] = ResolvedLocale(kind: kind, gazetteerID: id, name: name, countryISO2: country,
                                            regionCode: region, continentCode: continent, lat: lat, lon: lon,
                                            firstDate: first, lastDate: last, photoCount: photos, days: Set(days))
            }
        }
        // A connection must not widen a separate stay at the same airport.
        var transfers = [String: ResolvedLocale]()
        for p in places {
            if p.airportOnly, let id = p.gazetteerID {
                guard blacklist[RecordSettings.blacklistKey(.airport, id)] == nil else { continue }
                var loc = transfers[id] ?? ResolvedLocale(kind: .airport, gazetteerID: id, name: p.name,
                    countryISO2: "", regionCode: nil, continentCode: nil, lat: p.lat, lon: p.lon,
                    firstDate: nil, lastDate: nil, photoCount: 0)
                loc.days.formUnion(p.days)
                loc.firstDate = loc.days.min()
                loc.lastDate = loc.days.max()
                transfers[id] = loc
                continue
            }
            // Bail out promptly if the enclosing sync task was cancelled (e.g. the app is being
            // backgrounded) so we don't hold the gazetteer SQLite lock across suspension.
            if Task.isCancelled { Log.imports.info("resolve cancelled mid-run (\(byKey.count, privacy: .public) locales so far)"); break }
            let hasCoords = !(abs(p.lat) < 0.0001 && abs(p.lon) < 0.0001)
            var city: GazetteerPlace?
            if p.kind == .city, let id = p.gazetteerID {
                city = cached("city:\(id)") { gaz.city(id: id) }
            }
            // Keep a ticket from creating a visit to the town beside the airport.
            if city == nil, hasCoords, inferNearbyPlaces || p.kind == .city {
                city = cached("c:\(p.lat),\(p.lon)") {
                    if p.kind == .city, p.name.isEmpty, p.countryISO2 == nil {
                        return gaz.preferredPhotoCity(lat: p.lat, lon: p.lon)
                    }
                    return gaz.nearestCity(lat: p.lat, lon: p.lon)
                }
            }
            if city == nil, p.kind == .city, let iso = p.countryISO2 { city = cached("cn:\(p.name),\(iso)") { gaz.cityNamed(p.name, inCountry: iso) } }
            if hasCoords, p.countryISO2 == nil,
               let microstate = CountryAttributionResolver.microstateOverride(lat: p.lat, lon: p.lon) {
                city = cached("cc:\(p.lat),\(p.lon),\(microstate.iso2)") {
                    gaz.nearestCity(lat: p.lat, lon: p.lon, inCountry: microstate.iso2)
                } ?? GazetteerPlace(rawID: "", kind: .city, name: "", subtitle: "",
                                    countryISO2: microstate.iso2, regionCode: nil,
                                    continentCode: nil, latitude: p.lat, longitude: p.lon)
            }
            // Polygon-authoritative country fix. `nearestCity` picks the closest city by distance with
            // no awareness of borders, so a photo just inside a sparse border can resolve to a town
            // across it (e.g. a shot in rural Lithuania -> Pastavy, Belarus, fabricating a Belarus
            // visit). Only when the country is derived from the coordinate (the source didn't supply
            // one) AND the chosen city is far enough to be border-ambiguous: trust the country polygon
            // and, if it disagrees, re-resolve the nearest city WITHIN the correct country. The
            // distance gate keeps the common dense-city case (and tiny enclaves, whose own town is
            // nearby) on the fast nearest-city path, and bounds the polygon work to sparse areas.
            if hasCoords, p.countryISO2 == nil, let c = city, let cIso = c.countryISO2?.uppercased(),
               Self.distanceKm(p.lat, p.lon, c.latitude ?? p.lat, c.longitude ?? p.lon) > borderCheckKm,
               let polyISO = CountryGeometryStore.shared.countryISO2Containing(lat: p.lat, lon: p.lon)?.uppercased(),
               polyISO != cIso {
                Log.imports.debug("Border fix: (\(p.lat, privacy: .public),\(p.lon, privacy: .public)) nearest city in \(cIso, privacy: .public) but polygon says \(polyISO, privacy: .public); re-resolving in \(polyISO, privacy: .public)")
                // Keep the correct country even if it has no nearby city (country-only mark): a blank
                // rawID is skipped by `add`, and a nil regionCode just yields no region mark.
                city = cached("cc:\(p.lat),\(p.lon),\(polyISO)") { gaz.nearestCity(lat: p.lat, lon: p.lon, inCountry: polyISO) }
                    ?? GazetteerPlace(rawID: "", kind: .city, name: "", subtitle: "",
                                      countryISO2: polyISO, regionCode: nil, continentCode: nil,
                                      latitude: p.lat, longitude: p.lon)
            }
            // Admin-1 (state/region) polygon fix, one level below the country fix. `nearestCity` is
            // border-blind, so the raw nearest city can be across a STATE line in a sparse area (a
            // photo objectively in Montana whose closest town is in North Dakota), which would mark the
            // wrong state AND a city the user never visited. When the chosen city is far enough to be
            // border-ambiguous and the admin-1 polygon disagrees with that city's region, trust the
            // polygon: re-resolve the nearest city WITHIN the correct region, or, if none is nearby,
            // keep the correct region with no specific city (a blank rawID is skipped by `add`).
            if hasCoords, p.kind != .country, let c = city, let cReg = c.regionCode, !cReg.isEmpty,
               Self.distanceKm(p.lat, p.lon, c.latitude ?? p.lat, c.longitude ?? p.lon) > borderCheckKm,
               let polyReg = CountryGeometryStore.shared.regionContaining(lat: p.lat, lon: p.lon),
               polyReg != cReg {
                Log.imports.debug("State fix: (\(p.lat, privacy: .public),\(p.lon, privacy: .public)) nearest city in \(cReg, privacy: .public) but polygon says \(polyReg, privacy: .public); re-resolving in \(polyReg, privacy: .public)")
                if let better = cached("cr:\(p.lat),\(p.lon),\(polyReg)") { gaz.nearestCity(lat: p.lat, lon: p.lon, inRegion: polyReg) } {
                    city = better
                } else if let reg = gaz.region(code: polyReg) {
                    city = GazetteerPlace(rawID: "", kind: .city, name: "", subtitle: "",
                                          countryISO2: reg.countryISO2, regionCode: polyReg,
                                          continentCode: nil, latitude: p.lat, longitude: p.lon)
                }
            }
            let iso = (p.countryISO2 ?? city?.countryISO2 ?? "").uppercased()
            guard !iso.isEmpty else { continue }
            let country = cached("co:\(iso)") { gaz.country(iso2: iso) }
            // Whole-place exclude: if the country (or its continent) is on the exclude list,
            // skip it and all its child places.
            if blacklist[RecordSettings.blacklistKey(.country, iso)] != nil { continue }
            if let cc = country?.continentCode, blacklist[RecordSettings.blacklistKey(.continent, cc)] != nil { continue }
            add(.country, iso, country?.name ?? gaz.countryName(forISO2: iso) ?? iso,
                country: iso, region: nil, continent: country?.continentCode,
                lat: country?.latitude, lon: country?.longitude, p.firstDate, p.lastDate, p.photoCount, p.days)
            if p.kind != .country, let rc = city?.regionCode, let region = cached("re:\(rc)") { gaz.region(code: rc) } {
                add(.region, rc, region.name, country: iso, region: rc, continent: nil,
                    lat: region.latitude, lon: region.longitude, p.firstDate, p.lastDate, p.photoCount, p.days)
            }
            if (p.kind == .city || p.kind == .airport), let c = city {
                add(.city, c.rawID, c.name, country: iso, region: c.regionCode, continent: nil,
                    lat: c.latitude, lon: c.longitude, p.firstDate, p.lastDate, p.photoCount, p.days)
            }
            if p.kind == .airport, let iata = p.gazetteerID, !iata.isEmpty {
                add(.airport, iata, p.name, country: iso, region: city?.regionCode, continent: nil,
                    lat: p.lat, lon: p.lon, p.firstDate, p.lastDate, p.photoCount, p.days)
            }
            // Photos / Immich points carry no airport, but a coordinate sitting on one means the user
            // passed through it. Mark the nearest airport when the point is within a tight radius, so
            // airports populate from photo + media-server imports, not just flight-log files.
            if inferNearbyPlaces, p.kind != .airport, hasCoords, let ap = cached("a:\(p.lat),\(p.lon)") { gaz.nearestAirport(lat: p.lat, lon: p.lon) }, !ap.rawID.isEmpty {
                add(.airport, ap.rawID, ap.name, country: ap.countryISO2 ?? iso, region: city?.regionCode,
                    continent: nil, lat: ap.latitude, lon: ap.longitude, p.firstDate, p.lastDate, p.photoCount, p.days)
            }
        }
        for (id, transfer) in transfers where byKey["airport:" + id] == nil {
            byKey["airport:" + id] = transfer
        }
        let resolved = Array(byKey.values)
        Log.imports.info("Resolved \(places.count, privacy: .public) place(s) -> \(resolved.count, privacy: .public) gazetteer locale(s)")
        return resolved
    }

    /// Merge resolved locales into the store as visited marks: update an existing mark (union
    /// presence days, sum photoCount, widen dates) or insert a new one. Returns the NEW marks
    /// created (for notifications / counts). Does not save — the caller saves the context.
    /// Only writes fields that actually change (a no-op background sync used to dirty every
    /// matched mark with a fresh updatedAt, churning the whole table through CloudKit).
    /// `reconcilePhotoCounts` (the photo-map rebuild) ASSIGNS each locale's photo count instead
    /// of adding, replacing the old zero-everything-then-re-add pass.
    @MainActor
    @discardableResult
    static func merge(_ locales: [ResolvedLocale], into context: ModelContext, existing: [PlaceMark],
                      profile: Profile?, source: EntrySource = .photo, status: TravelStatus = .visited,
                      reconcilePhotoCounts: Bool = false,
                      preserveSyncedPhotoEvidence: Bool = false,
                      completePlans: Bool = true,
                      dataOrigin: RemoteAIProvenance.Origin = .unknown) -> [PlaceMark] {
        Log.measure("import.merge") {
            let origin: RemoteAIProvenance.Origin = source == .photo
                && PhotoMetadataStore.containsDriveMetadata() ? .google : dataOrigin
            if origin == .unknown && !RemoteAIProvenance.hasMarkHistory(context: context) {
                return mergeImpl(locales, into: context, existing: existing, profile: profile, source: source,
                    status: status, reconcilePhotoCounts: reconcilePhotoCounts,
                    preserveSyncedPhotoEvidence: preserveSyncedPhotoEvidence, completePlans: completePlans)
            }
            let keys = Set(locales.map { "\($0.kind.rawValue):\($0.gazetteerID):\(status.rawValue)" })
            let affected = existing.filter { keys.contains(MarkController.key($0)) }
            // Every origin compares with the pre-merge rows, so a contribution that leaves a row
            // unchanged cannot revoke that row's existing proof.
            let before = affected.map(BackupService.MarkDTO.init)
            let created = mergeImpl(locales, into: context, existing: existing, profile: profile, source: source,
                      status: status, reconcilePhotoCounts: reconcilePhotoCounts,
                      preserveSyncedPhotoEvidence: preserveSyncedPhotoEvidence,
                      completePlans: completePlans)
            RemoteAIProvenance.record(before: before, after: affected + created,
                                      contribution: origin, context: context)
            return created
        }
    }

    static func completedPlans(_ locales: [ResolvedLocale], existing: [PlaceMark]) -> [PlaceMark] {
        // No visit date means no evidence that an imported entry happened after a return plan.
        let evidence = locales.flatMap { loc -> [NextVisitCompletion.Evidence] in
            guard let date = loc.lastDate ?? loc.days.max() ?? loc.firstDate else { return [] }
            var reached = [NextVisitCompletion.Evidence(kind: loc.kind, id: loc.gazetteerID, date: date)]
            if !loc.countryISO2.isEmpty {
                reached.append(.init(kind: .country, id: loc.countryISO2, date: date))
            }
            if let region = loc.regionCode, !region.isEmpty {
                reached.append(.init(kind: .region, id: region, date: date))
            }
            if let continent = loc.continentCode, !continent.isEmpty {
                reached.append(.init(kind: .continent, id: continent, date: date))
            }
            return reached
        }
        return NextVisitCompletion.completed(in: existing, evidence: evidence)
    }

    @MainActor
    private static func mergeImpl(_ locales: [ResolvedLocale], into context: ModelContext, existing: [PlaceMark],
                                  profile: Profile?, source: EntrySource, status: TravelStatus,
                                  reconcilePhotoCounts: Bool,
                                  preserveSyncedPhotoEvidence: Bool,
                                  completePlans: Bool) -> [PlaceMark] {
        var index: [String: PlaceMark] = [:]
        var plans: [PlaceMark] = []
        for m in existing {
            index[MarkController.key(m)] = m
            if completePlans, status != .next, m.status == .next { plans.append(m) }
        }
        var created: [PlaceMark] = []
        for loc in locales {
            let key = "\(loc.kind.rawValue):\(loc.gazetteerID):\(status.rawValue)"
            if let m = index[key] {
                if loc.airportOnly, m.countryISO2 != nil || m.source != .imported || m.hasVisitRange { continue }
                var changed = false
                if m.kind == .airport, m.countryISO2 == nil, !loc.airportOnly {
                    if m.source == .imported, !m.hasVisitRange, m.dayCountOverride == nil {
                        m.presenceDays = []
                        m.startDate = nil
                        m.endDate = nil
                    }
                    m.countryISO2 = loc.countryISO2
                    m.regionCode = loc.regionCode
                    changed = true
                }
                // Keep the original evidence available for reset, without letting a rescan
                // silently replace or widen a confirmed stay.
                let pinned = m.hasVisitRange
                if pinned, !loc.days.isEmpty {
                    // An older manual visit may still carry a generated prefix. A reset should
                    // only offer the actual imported days, including after the first rescan.
                    if m.generatedVisitDays != nil { m.presenceDays = []; changed = true }
                    if m.usesVisitDates == nil { m.usesVisitDates = true; changed = true }
                }
                if reconcilePhotoCounts, m.source == .photo, !preserveSyncedPhotoEvidence {
                    let days = Set(m.presenceDays)
                    if days != loc.days { m.presenceDays = Array(loc.days); changed = true }
                    if !pinned, m.startDate != loc.firstDate { m.startDate = loc.firstDate; changed = true }
                    if !pinned, m.endDate != loc.lastDate { m.endDate = loc.lastDate; changed = true }
                } else {
                    let days = Set(m.presenceDays).union(loc.days)
                    if days.count != m.presenceDays.count { m.presenceDays = Array(days); changed = true }
                    if !pinned, let s = loc.firstDate, m.startDate.map({ s < $0 }) ?? true { m.startDate = s; changed = true }
                    if !pinned, let e = loc.lastDate, m.endDate.map({ e > $0 }) ?? true { m.endDate = e; changed = true }
                }
                if reconcilePhotoCounts {
                    let reconciledCount = preserveSyncedPhotoEvidence
                        ? max(m.photoCount, loc.photoCount) : loc.photoCount
                    if m.photoCount != reconciledCount { m.photoCount = reconciledCount; changed = true }
                } else if loc.photoCount != 0 {
                    m.photoCount += loc.photoCount; changed = true
                }
                // An imported trip is durable even if a photo source originally created the row.
                // This prevents a later photo exclusion from erasing a place another source confirms.
                if source == .imported, m.source == .photo { m.source = .imported; changed = true }
                if changed { m.updatedAt = .now }
            } else {
                let mark = PlaceMark(
                    status: status, kind: loc.kind, gazetteerID: loc.gazetteerID, name: loc.name,
                    latitude: loc.lat, longitude: loc.lon, countryISO2: loc.airportOnly ? nil : loc.countryISO2,
                    regionCode: loc.regionCode, continentCode: loc.continentCode,
                    startDate: loc.firstDate, endDate: loc.lastDate,
                    presenceDays: Array(loc.days), photoCount: loc.photoCount, source: source)
                mark.profile = profile
                context.insert(mark)
                index[key] = mark
                created.append(mark)
            }
        }
        // Keep completion in the caller's transaction. A read, backup restore, or additive
        // upgrade pass never opts into removing plans. The no-plan hot path does no extra scan.
        if !plans.isEmpty {
            let completed = completedPlans(locales, existing: plans)
            completed.forEach { context.delete($0) }
            if !completed.isEmpty { Log.imports.info("Completed \(completed.count) planned mark(s) with imported visits") }
        }
        Log.imports.info("Merge (\(source.rawValue, privacy: .public)/\(status.rawValue, privacy: .public)): \(locales.count, privacy: .public) locale(s) -> \(created.count, privacy: .public) new, \(locales.count - created.count, privacy: .public) updated")
        return created
    }

    // MARK: Photo-map rebuild (re-derive photo marks from cached metadata + current filters)

    /// Spatially cluster located points (shared by the scans and the rebuild). Grid-buckets by
    /// ~threshold-sized cells, which is O(n); the old greedy "nearest existing cluster" scan was
    /// O(n × clusters) and dragged badly on very large libraries (180k photos). Points landing in
    /// neighbouring cells become separate clusters, which `resolve` collapses anyway when they map
    /// to the same city / country.
    static func clusterPoints(_ pts: [LocatedPoint]) -> [PhotoCluster] {
        Array(photoBuckets(pts, cellDegrees: clusterThresholdKm / 111.0).values)
    }

    /// Shared deliberately-small hot loop. Keeping this separate ensures city-safe clustering and
    /// the established generic path have identical O(n) first-pass code generation.
    private static func photoBuckets(_ points: [LocatedPoint], cellDegrees: Double)
        -> [PhotoClusterCell: PhotoCluster] {
        guard !points.isEmpty else { return [:] }
        var buckets: [PhotoClusterCell: PhotoCluster] = [:]
        buckets.reserveCapacity(min(points.count, 4_096))
        for p in points {
            let cell = PhotoClusterCell(
                x: Int((p.lon / cellDegrees).rounded(.down)),
                y: Int((p.lat / cellDegrees).rounded(.down)))
            if buckets[cell] != nil { buckets[cell]!.add(p) } else { buckets[cell] = PhotoCluster(p) }
        }
        return buckets
    }

    /// Bin every photo at city scale, then merge cells only when the bundled gazetteer proves they
    /// resolve to the same city or airport. The city lookup is allocation-free and the airport
    /// lookup uses its spatial index, so downstream hierarchy resolution stays bounded by actual
    /// destinations rather than fine-cell count. Every count, date, and presence day is retained.
    static func photoCityClusters(_ points: [LocatedPoint]) -> [PhotoCluster] {
        guard !Task.isCancelled, !points.isEmpty else { return [] }
        let fine = photoBuckets(
            points, cellDegrees: preciseCityClusterThresholdKm / 111.0)
        let gazetteer = GazetteerService.shared
        var destinations: [String: PhotoCluster] = [:]
        destinations.reserveCapacity(fine.count)
        for (cell, cluster) in fine {
            guard !Task.isCancelled else { return [] }
            let key: String
            if let airport = gazetteer.nearestAirport(lat: cluster.lat, lon: cluster.lon) {
                key = "airport:\(airport.rawID)"
            } else if let city = gazetteer.preferredPhotoCity(
                lat: cluster.lat, lon: cluster.lon) {
                key = "city:\(city.rawID)"
            } else {
                // Never fabricate an identity for a cell the bundled data cannot resolve.
                key = "cell:\(cell.x):\(cell.y)"
            }
            if destinations[key] != nil {
                mergePhotoCluster(cluster, into: &destinations[key]!)
            } else {
                destinations[key] = cluster
            }
        }
        return Array(destinations.values)
    }

    private static func mergePhotoCluster(_ source: PhotoCluster, into target: inout PhotoCluster) {
        let oldCount = target.count
        let totalCount = oldCount + source.count
        target.lat = (target.lat * Double(oldCount) + source.lat * Double(source.count))
            / Double(totalCount)
        target.lon = (target.lon * Double(oldCount) + source.lon * Double(source.count))
            / Double(totalCount)
        target.count = totalCount
        if let sourceMin = source.minDate {
            target.minDate = min(target.minDate ?? sourceMin, sourceMin)
        }
        if let sourceMax = source.maxDate {
            target.maxDate = max(target.maxDate ?? sourceMax, sourceMax)
        }
        target.days.formUnion(source.days)
    }

    /// Drop resolved photo locales below their kind's minimum-photo threshold, and drop everything
    /// on a continent that has fewer than the continent threshold. Photo counts here are pure
    /// photo counts (one per photo, summed up the hierarchy), so the thresholds mean what they say.
    nonisolated static func applyMinCounts(_ locales: [ResolvedLocale], minimums: [String: Int]? = nil) -> [ResolvedLocale] {
        let counts = minimums ?? RecordSettings.minCounts
        let minCont = (counts[PlaceKind.continent.rawValue] ?? 0)
        let minCountry = (counts[PlaceKind.country.rawValue] ?? 0)
        let minRegion = (counts[PlaceKind.region.rawValue] ?? 0)
        let minCity = (counts[PlaceKind.city.rawValue] ?? 0)
        let minAirport = (counts[PlaceKind.airport.rawValue] ?? 0)
        guard minCont + minCountry + minRegion + minCity + minAirport > 0 else { return locales }
        let gaz = GazetteerService.shared
        var continentPhotos: [String: Int] = [:]
        for l in locales where l.kind == .country {
            if let cc = gaz.continentByISO2[l.countryISO2] { continentPhotos[cc, default: 0] += l.photoCount }
        }
        return locales.filter { l in
            if minCont > 0, let cc = gaz.continentByISO2[l.countryISO2], (continentPhotos[cc] ?? 0) < minCont {
                return false
            }
            switch l.kind {
            case .country: return l.photoCount >= minCountry
            case .region: return l.photoCount >= minRegion
            case .city: return l.photoCount >= minCity
            case .airport: return l.photoCount >= minAirport
            default: return true
            }
        }
    }

    /// The CPU-heavy half of the photo-map rebuild, computed entirely off the SwiftData layer so
    /// callers can run it in a detached task: which places the cache can account for, and which
    /// survive the current filters + minimum counts. nil when there is no photo cache.
    struct PhotoMarkDerivation: Sendable {
        let coveredKeys: Set<String>       // "kind:gazetteerID" the cache can reconstruct at all
        let previouslyCoveredKeys: Set<String> // keys from the prior successful derivation
        let filtered: [ResolvedLocale]     // places surviving the current filters + min counts
        let cachedAssetCount: Int
    }

    /// Country + region marks binned PER PHOTO by the polygon the coordinate falls in (the admin-1
    /// polygon for the region, the country polygon for the country), memoized on a ~2 km grid so it
    /// costs one point-in-polygon test per occupied cell. Falls back to the nearest city's
    /// country/region where the geometry has no coverage. This replaces deriving region/country from
    /// a 60 km photo cluster's single nearest city, which collapsed many adjacent regions a user
    /// actually visited into just the one nearest a dominant city (e.g. central Moldova -> Chisinau
    /// only, Bender -> Tiraspol, Podgorica -> Danilovgrad) and mis-filed border photos in the wrong
    /// country (Niksic photos under Bosnia). City + airport marks keep the coarse clustering.
    /// One resolved ~2 km cell: the country ISO2 + admin-1 code every photo in that cell shares.
    nonisolated struct GeoCell: Hashable, Sendable {
        let x: Int
        let y: Int
    }

    nonisolated static let geoCellDeg = 0.02   // ~2 km: finer than admin-1 borders, coarse enough to memoize hard

    nonisolated static func resolvePhotoRegions(_ points: [LocatedPoint]) -> [ResolvedLocale] {
        var cells: [GeoCell: (iso: String, region: String?)] = [:]
        return resolvePhotoRegions(points, reusing: &cells)
    }

    /// `cells` persists resolved cells across calls: derivePhotoMarks shares one map between its
    /// filtered and unfiltered passes (the second pass only pays for cells unique to it), and the
    /// persisted GeoCellCache seeds it across launches. `seed` is a read-only warm store:
    /// hits are copied into `cellInfo`, so the caller's map ends up holding exactly the cells
    /// this run touched (which is what gets persisted back, self-pruning deleted photos' cells).
    nonisolated static func resolvePhotoRegions(_ points: [LocatedPoint],
                                                reusing cellInfo: inout [GeoCell: (iso: String, region: String?)],
                                                seed: [GeoCell: (iso: String, region: String?)] = [:],
                                                logResults: Bool = true, exclusions: [String: String]? = nil) -> [ResolvedLocale] {
        let gaz = GazetteerService.shared
        let geo = CountryGeometryStore.shared
        let blacklist = exclusions ?? RecordSettings.blacklist
        let cellDeg = geoCellDeg
        // Memoize the gazetteer lookups (there are only a handful of distinct regions/countries
        // across a whole library), so the per-photo loop never re-hits SQLite for the same code.
        var regionCache: [String: GazetteerPlace?] = [:]
        var countryCache: [String: GazetteerPlace?] = [:]
        func regionOf(_ code: String) -> GazetteerPlace? {
            if let c = regionCache[code] { return c }
            let r = gaz.region(code: code); regionCache[code] = r; return r
        }
        func countryOf(_ iso: String) -> GazetteerPlace? {
            if let c = countryCache[iso] { return c }
            let c = gaz.country(iso2: iso); countryCache[iso] = c; return c
        }
        var byKey: [String: ResolvedLocale] = [:]
        func bump(_ kind: PlaceKind, _ id: String, _ date: Date?, _ make: () -> ResolvedLocale) {
            let key = "\(kind.rawValue):\(id)"
            if var loc = byKey[key] {
                if let d = date {
                    loc.firstDate = min(loc.firstDate ?? d, d)
                    loc.lastDate = max(loc.lastDate ?? d, d)
                    loc.days.insert(Calendar.current.startOfDay(for: d))
                }
                loc.photoCount += 1
                byKey[key] = loc
            } else {
                var loc = make()
                loc.photoCount = 1
                if let d = date { loc.firstDate = d; loc.lastDate = d; loc.days = [Calendar.current.startOfDay(for: d)] }
                byKey[key] = loc
            }
        }
        for p in points {
            if Task.isCancelled { break }
            if abs(p.lat) < 0.0001 && abs(p.lon) < 0.0001 { continue }
            let cell = GeoCell(x: Int((p.lon / cellDeg).rounded(.down)), y: Int((p.lat / cellDeg).rounded(.down)))
            let info: (iso: String, region: String?)
            if let precise = CountryAttributionResolver.microstateOverride(lat: p.lat, lon: p.lon) {
                // Never memoize a tiny enclave into a 2 km cell shared with its surrounding country.
                info = (precise.iso2, precise.regionCode)
            } else if let cached = cellInfo[cell] {
                info = cached
            } else if let warm = seed[cell] {
                info = warm
                cellInfo[cell] = warm
            } else {
                // Region polygon first: when it resolves and its region record carries a country,
                // the (much more expensive) country ray cast is skipped entirely, and so is the
                // nearest-city fallback (the pre-change code computed the country polygon
                // per cell and then usually discarded it).
                let polyReg = geo.regionContaining(lat: p.lat, lon: p.lon)
                var nc: GazetteerPlace?
                if polyReg == nil { nc = gaz.nearestCity(lat: p.lat, lon: p.lon) }
                let regCode = polyReg ?? nc?.regionCode
                // Country: prefer the region's own country (authoritative across borders), else the
                // country polygon, else the nearest city.
                var iso = regCode.flatMap { regionOf($0)?.countryISO2 }?.uppercased()
                if iso == nil {
                    let polyCtry = geo.countryISO2Containing(lat: p.lat, lon: p.lon)?.uppercased()
                    if polyCtry == nil && nc == nil { nc = gaz.nearestCity(lat: p.lat, lon: p.lon) }
                    iso = polyCtry ?? nc?.countryISO2?.uppercased()
                }
                info = (iso ?? "", regCode)
                cellInfo[cell] = info
            }
            let iso = info.iso
            guard !iso.isEmpty, blacklist[RecordSettings.blacklistKey(.country, iso)] == nil else { continue }
            let country = countryOf(iso)
            if let cc = country?.continentCode, blacklist[RecordSettings.blacklistKey(.continent, cc)] != nil { continue }
            bump(.country, iso, p.date) {
                ResolvedLocale(kind: .country, gazetteerID: iso,
                               name: country?.name ?? gaz.countryName(forISO2: iso) ?? iso,
                               countryISO2: iso, regionCode: nil, continentCode: country?.continentCode,
                               lat: country?.latitude, lon: country?.longitude,
                               firstDate: nil, lastDate: nil, photoCount: 0)
            }
            if let rc = info.region, !rc.isEmpty,
               blacklist[RecordSettings.blacklistKey(.region, rc)] == nil,
               let region = regionOf(rc) {
                bump(.region, rc, p.date) {
                    ResolvedLocale(kind: .region, gazetteerID: rc, name: region.name,
                                   countryISO2: (region.countryISO2 ?? iso).uppercased(),
                                   regionCode: rc, continentCode: nil,
                                   lat: region.latitude, lon: region.longitude,
                                   firstDate: nil, lastDate: nil, photoCount: 0)
                }
            }
        }
        let out = Array(byKey.values)
        let cellCount = cellInfo.count   // local copy: os_log interpolation cannot capture inout
        if logResults {
            Log.imports.info("Polygon region pass: \(points.count, privacy: .public) photo(s) -> \(out.count, privacy: .public) country/region locale(s) over \(cellCount, privacy: .public) cell(s)")
        }
        return out
    }

    nonisolated static func derivePhotoMarks(settings: PhotoFilterConfiguration = .init(), persistCache: Bool = true,
                                            cachedPhotos: [String: PhotoMeta]? = nil) -> PhotoMarkDerivation? {
        Log.measure("import.rebuildPhotoMarks") { () -> PhotoMarkDerivation? in
            guard !Task.isCancelled else { return nil }
            let cache = cachedPhotos ?? PhotoMetadataStore.load()
            let previous = PhotoDerivedPlaceStore.load()
            if cache.isEmpty {
                return PhotoMarkDerivation(coveredKeys: [], previouslyCoveredKeys: previous,
                                           filtered: [], cachedAssetCount: 0)
            }
            func localeKey(_ l: ResolvedLocale) -> String { "\(l.kind.rawValue):\(l.gazetteerID)" }
            let allPoints = PhotoMetadataStore.allPoints(cache)
            let filteredPoints = PhotoMetadataStore.filteredSpots(cache, settings: settings).map {
                LocatedPoint(lat: $0.meta.lat, lon: $0.meta.lon, date: $0.meta.date, city: nil, state: nil, country: nil)
            }
            // City + airport use adaptive city-aware clustering; country +
            // region are binned per photo by the polygon each coordinate falls in, so every region
            // the user actually has photos in is marked, not just the cluster's nearest city.
            // One shared cell map across both passes: when filters are active the unfiltered pass
            // only pays polygon work for cells the filtered pass never saw. The persisted
            // cache seeds it, so repeat derivations (filter changes, Places-browser opens) only
            // resolve cells no earlier run has seen; the touched set is persisted back after.
            let seed = GeoCellCache.load()
            var sharedCells: [GeoCell: (iso: String, region: String?)] = [:]
            let memo = ResolveMemo()   // cluster coords repeat exactly across the two passes
            func derive(_ points: [LocatedPoint]) -> [ResolvedLocale] {
                let cityAirport = resolve(clustersToPlaces(photoCityClusters(points)), memo: memo, exclusions: settings.blacklist)
                    .filter { $0.kind == .city || $0.kind == .airport }
                return cityAirport + resolvePhotoRegions(points, reusing: &sharedCells, seed: seed, exclusions: settings.blacklist)
            }
            defer { if persistCache && !Task.isCancelled { GeoCellCache.persist(sharedCells) } }
            let resolvedFiltered = derive(filteredPoints)
            // Places the cache knows about at all (no per-asset filters) — the only ones we may
            // remove. Filters only ever REMOVE points, so equal counts mean identical point sets:
            // reuse the derive output instead of running the whole pipeline a second time.
            let covered = filteredPoints.count == allPoints.count
                ? Set(resolvedFiltered.map(localeKey))
                : Set(derive(allPoints).map(localeKey))
            guard !Task.isCancelled else { return nil }
            return PhotoMarkDerivation(coveredKeys: covered, previouslyCoveredKeys: previous,
                                       filtered: applyMinCounts(resolvedFiltered, minimums: settings.minCounts),
                                       cachedAssetCount: cache.count)
        }
    }

    /// An app update is not permission to rewrite existing travel history. Add newly recognized
    /// visited places while retaining every field of manual, imported, and legacy photo records,
    /// including evidence unavailable in this device's cache. Explicit rescans/filter changes keep
    /// using the full reconciliation below. Case-normalized keys also prevent legacy duplicates.
    @MainActor
    @discardableResult
    static func addMissingPhotoMarks(
        _ locales: [ResolvedLocale], into context: ModelContext,
        existing: [PlaceMark], profile: Profile?
    ) -> [PlaceMark] {
        var known = Set(existing.filter { $0.status == .visited }.map {
            "\($0.kindRaw):\(($0.gazetteerID ?? "").uppercased())"
        })
        let missing = locales.filter {
            known.insert("\($0.kind.rawValue):\($0.gazetteerID.uppercased())").inserted
        }
        guard !missing.isEmpty else { return [] }
        // The cache describes the user's own photo library, like the import that filled it.
        // merge(...) still treats every photo merge as Google data when Drive assets are cached.
        return merge(missing, into: context, existing: existing, profile: profile, source: .photo,
                     completePlans: false, dataOrigin: .independent)
    }

    /// Apply a derivation to the store (the cheap half; must run on the main actor). Only places
    /// the cache can account for are touched: a photo mark the filters now exclude is removed,
    /// surviving ones are reconciled in place, and everything the cache doesn't cover (photos
    /// imported before metadata caching existed, manual marks) is left exactly as-is, so a rebuild
    /// can never wipe a map it can't reconstruct. Does not save.
    @MainActor
    static func applyPhotoMarks(_ d: PhotoMarkDerivation, into context: ModelContext,
                                existing: [PlaceMark], profile: Profile?) {
        func markKey(_ kind: String, _ id: String?) -> String { "\(kind):\(id ?? "")" }
        let filteredKeys = Set(d.filtered.map { "\($0.kind.rawValue):\($0.gazetteerID)" })
        let photoKnownKeys = d.coveredKeys.union(d.previouslyCoveredKeys)
        var deleted = Set<PersistentIdentifier>()
        let visitedRaw = TravelStatus.visited.rawValue
        // A CloudKit-backed PlaceMark may have been derived from another device's photo library.
        // This device's local cache cannot prove that shared evidence is stale, so cloud stores are
        // additive. Explicit synced exclusions still remove unwanted places via enforceExcludeList.
        let preservesSharedEvidence = DataSyncStatus.shared.modelStoreMode == .cloud
        for m in existing {
            let key = markKey(m.kindRaw, m.gazetteerID)
            if m.source == .photo, !m.hasVisitRange, m.dayCountOverride == nil {
                // Photo marks are fully derived from the photo cache. If the current cache + filters
                // no longer produce this place, it is stale (its photos were deleted, excluded, or now
                // resolve to a different place): remove it, so a place you never visited can't linger
                // with a phantom photo count. Surviving (visited) photo marks are reconciled by merge.
                if !preservesSharedEvidence, !filteredKeys.contains(key) {
                    context.delete(m)
                    deleted.insert(m.persistentModelID)
                }
            } else if !preservesSharedEvidence,
                      (photoKnownKeys.contains(key) || m.photoCount != 0),
                      !(m.statusRaw == visitedRaw && filteredKeys.contains(key)),
                      m.photoCount != 0 {
                // A manual/imported place photos used to feed, but no longer: drop its photo
                // contribution. (Matched visited marks are reconciled by the merge below; only
                // touch the rest, and only when the value actually changes.)
                m.photoCount = 0
                m.updatedAt = .now
            }
            // else: a place the cache can't speak to — leave it exactly as-is.
        }
        let stillThere = existing.filter { !deleted.contains($0.persistentModelID) }
        // Same origin as the photo import that built the cache (Google when Drive assets are cached,
        // decided inside merge). The old unknown default restricted every verified photo place.
        _ = merge(d.filtered, into: context, existing: stillThere, profile: profile,
                  source: .photo, reconcilePhotoCounts: true,
                  preserveSyncedPhotoEvidence: preservesSharedEvidence, completePlans: false,
                  dataOrigin: .independent)
        Log.imports.info("Rebuilt photo marks: \(d.cachedAssetCount) cached assets, \(d.filtered.count) locales after filters, pruned \(deleted.count) stale photo place(s), cloud-safe=\(preservesSharedEvidence, privacy: .public)")
    }
}
