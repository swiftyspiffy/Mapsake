//
//  CountryGroups.swift
//  Mapsake
//
//  Curated political / historical / regional country groups that power the "visit all of
//  …" achievements (e.g. all NATO, all EU, all ex-Soviet states). Each is a set of ISO2
//  codes; the achievement's progress is how many of the set you've visited.
//

import Foundation

struct CountryGroup: Identifiable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    let members: Set<String>
    var count: Int { members.count }

    init(id: String, title: LocalizedStringResource, detail: LocalizedStringResource,
         icon: String, members: Set<String>) {
        self.id = id
        // The catalog itself is static for a process. Resolve each immutable group once rather than
        // repeating 200+ String Catalog lookups on every achievement/ambient refresh.
        self.title = String(localized: title)
        self.detail = String(localized: detail)
        self.icon = icon
        self.members = members
    }
}

enum CountryGroups {
    /// All groups. Members are ISO 3166-1 alpha-2 codes.
    static let all: [CountryGroup] = [
        CountryGroup(id: "nato", title: "Full NATO", detail: "Visit every NATO member", icon: "shield.lefthalf.filled",
                     members: ["AL","BE","BG","CA","HR","CZ","DK","EE","FI","FR","DE","GR","HU","IS","IT","LV","LT","LU","ME","NL","MK","NO","PL","PT","RO","SK","SI","ES","SE","TR","GB","US"]),
        CountryGroup(id: "eu", title: "European Union", detail: "Visit all 27 EU members", icon: "star.circle.fill",
                     members: ["AT","BE","BG","HR","CY","CZ","DK","EE","FI","FR","DE","GR","HU","IE","IT","LV","LT","LU","MT","NL","PL","PT","RO","SK","SI","ES","SE"]),
        CountryGroup(id: "eurozone", title: "The Eurozone", detail: "Visit every euro-using country", icon: "eurosign.circle.fill",
                     members: ["AT","BE","HR","CY","EE","FI","FR","DE","GR","IE","IT","LV","LT","LU","MT","NL","PT","SK","SI","ES"]),
        CountryGroup(id: "schengen", title: "Schengen Area", detail: "Visit the whole Schengen zone", icon: "checkmark.shield.fill",
                     members: ["AT","BE","BG","HR","CZ","DK","EE","FI","FR","DE","GR","HU","IS","IT","LV","LI","LT","LU","MT","NL","NO","PL","PT","RO","SK","SI","ES","SE","CH"]),
        CountryGroup(id: "nordics", title: "The Nordics", detail: "Visit all five Nordic countries", icon: "snowflake",
                     members: ["DK","FI","IS","NO","SE"]),
        CountryGroup(id: "scandinavia", title: "Scandinavia", detail: "Visit Denmark, Norway, and Sweden", icon: "snowflake.circle.fill",
                     members: ["DK","NO","SE"]),
        CountryGroup(id: "baltics", title: "The Baltics", detail: "Visit Estonia, Latvia, and Lithuania", icon: "water.waves",
                     members: ["EE","LV","LT"]),
        CountryGroup(id: "benelux", title: "Benelux", detail: "Visit Belgium, the Netherlands, and Luxembourg", icon: "building.2.fill",
                     members: ["BE","NL","LU"]),
        CountryGroup(id: "iberia", title: "Iberia", detail: "Visit Spain and Portugal", icon: "sun.max.fill",
                     members: ["ES","PT"]),
        CountryGroup(id: "britishIsles", title: "British Isles", detail: "Visit the UK and Ireland", icon: "cloud.rain.fill",
                     members: ["GB","IE"]),
        CountryGroup(id: "balkans", title: "The Balkans", detail: "Visit the Balkan countries", icon: "mountain.2.fill",
                     members: ["AL","BA","BG","HR","GR","ME","MK","RO","RS","SI","XK"]),
        CountryGroup(id: "alpine", title: "The Alps", detail: "Visit every Alpine country", icon: "mountain.2.circle.fill",
                     members: ["AT","FR","DE","IT","LI","MC","SI","CH"]),
        CountryGroup(id: "visegrad", title: "Visegrád Four", detail: "Visit Czechia, Hungary, Poland, Slovakia", icon: "v.circle.fill",
                     members: ["CZ","HU","PL","SK"]),
        CountryGroup(id: "mediterranean", title: "The Mediterranean", detail: "Visit the countries on the Med", icon: "water.waves.and.arrow.trianglehead.up",
                     members: ["ES","FR","MC","IT","SI","HR","BA","ME","AL","GR","TR","CY","SY","LB","IL","EG","LY","TN","DZ","MA","MT"]),
        CountryGroup(id: "exSoviet", title: "Ex-Soviet states", detail: "Visit all 15 former USSR republics", icon: "hammer.fill",
                     members: ["AM","AZ","BY","EE","GE","KZ","KG","LV","LT","MD","RU","TJ","TM","UA","UZ"]),
        CountryGroup(id: "centralAsia", title: "The Stans", detail: "Visit all five Central Asian states", icon: "tent.fill",
                     members: ["KZ","KG","TJ","TM","UZ"]),
        CountryGroup(id: "caucasus", title: "The Caucasus", detail: "Visit Armenia, Azerbaijan, Georgia", icon: "mountain.2",
                     members: ["AM","AZ","GE"]),
        CountryGroup(id: "g7", title: "The G7", detail: "Visit all seven G7 nations", icon: "crown.fill",
                     members: ["CA","FR","DE","IT","JP","GB","US"]),
        CountryGroup(id: "g20", title: "The G20", detail: "Visit every G20 nation", icon: "globe",
                     members: ["AR","AU","BR","CA","CN","FR","DE","IN","ID","IT","JP","MX","RU","SA","ZA","KR","TR","GB","US"]),
        CountryGroup(id: "brics", title: "BRICS", detail: "Visit Brazil, Russia, India, China, South Africa", icon: "b.circle.fill",
                     members: ["BR","RU","IN","CN","ZA"]),
        CountryGroup(id: "fiveEyes", title: "Five Eyes", detail: "Visit the Five Eyes nations", icon: "eye.fill",
                     members: ["AU","CA","NZ","GB","US"]),
        CountryGroup(id: "unsc", title: "UN Security Council", detail: "Visit the five permanent members", icon: "building.columns.fill",
                     members: ["CN","FR","RU","GB","US"]),
        CountryGroup(id: "asean", title: "ASEAN", detail: "Visit all ten ASEAN nations", icon: "leaf.fill",
                     members: ["BN","KH","ID","LA","MY","MM","PH","SG","TH","VN"]),
        CountryGroup(id: "eastAsia", title: "East Asia", detail: "Visit the East Asian countries", icon: "yensign.circle.fill",
                     members: ["CN","JP","KR","KP","MN","TW"]),
        CountryGroup(id: "southAsia", title: "South Asia", detail: "Visit every SAARC nation", icon: "flame.fill",
                     members: ["AF","BD","BT","IN","MV","NP","PK","LK"]),
        CountryGroup(id: "gcc", title: "The Gulf", detail: "Visit all six GCC states", icon: "drop.fill",
                     members: ["BH","KW","OM","QA","SA","AE"]),
        CountryGroup(id: "levant", title: "The Levant", detail: "Visit Israel, Jordan, Lebanon, Syria", icon: "building.columns",
                     members: ["IL","JO","LB","SY"]),
        CountryGroup(id: "maghreb", title: "The Maghreb", detail: "Visit the Maghreb countries", icon: "sun.dust.fill",
                     members: ["DZ","LY","MR","MA","TN"]),
        CountryGroup(id: "hornOfAfrica", title: "Horn of Africa", detail: "Visit Djibouti, Eritrea, Ethiopia, Somalia", icon: "hare.fill",
                     members: ["DJ","ER","ET","SO"]),
        CountryGroup(id: "eastAfrica", title: "East Africa", detail: "Visit the East African Community", icon: "sunrise.fill",
                     members: ["BI","KE","RW","SS","TZ","UG"]),
        CountryGroup(id: "centralAmerica", title: "Central America", detail: "Visit all seven Central American countries", icon: "sun.haze.fill",
                     members: ["BZ","CR","SV","GT","HN","NI","PA"]),
        CountryGroup(id: "caribbean", title: "The Caribbean", detail: "Visit the Caribbean nations", icon: "beach.umbrella.fill",
                     members: ["AG","BS","BB","CU","DM","DO","GD","HT","JM","KN","LC","VC","TT"]),
        CountryGroup(id: "andean", title: "The Andes", detail: "Visit Bolivia, Colombia, Ecuador, Peru", icon: "mountain.2.circle",
                     members: ["BO","CO","EC","PE"]),
        CountryGroup(id: "mercosur", title: "Mercosur", detail: "Visit the Mercosur bloc", icon: "leaf.arrow.triangle.circlepath",
                     members: ["AR","BR","PY","UY","BO"]),
        CountryGroup(id: "lusophone", title: "Lusophone world", detail: "Visit the Portuguese-speaking countries", icon: "book.fill",
                     members: ["AO","BR","CV","GW","MZ","PT","ST","TL"]),
        CountryGroup(id: "transAtlantic", title: "Atlantic crossing", detail: "Visit both sides of the Atlantic", icon: "airplane.departure",
                     members: ["US","GB"]),

        // MARK: Arts & music
        CountryGroup(id: "composers", title: "Classical composers", detail: "Visit the great classical music nations", icon: "music.note",
                     members: ["AT","DE","IT","RU","FR","PL","HU","CZ"]),
        CountryGroup(id: "opera", title: "Great opera houses", detail: "Visit the world's great opera nations", icon: "theatermasks.fill",
                     members: ["IT","AT","DE","FR","RU"]),
        CountryGroup(id: "renaissance", title: "The Renaissance", detail: "Visit the cradles of Renaissance art", icon: "paintbrush.pointed.fill",
                     members: ["IT","NL"]),
        CountryGroup(id: "impressionism", title: "Impressionism", detail: "Visit the home of the Impressionists", icon: "paintpalette.fill",
                     members: ["FR"]),
        CountryGroup(id: "jazzBlues", title: "Jazz and blues", detail: "Visit the birthplace of jazz", icon: "music.quarternote.3",
                     members: ["US"]),
        CountryGroup(id: "kpop", title: "K-pop", detail: "Visit the home of K-pop", icon: "music.mic",
                     members: ["KR"]),
        CountryGroup(id: "bollywood", title: "Bollywood", detail: "Visit the world's busiest film industry", icon: "film.fill",
                     members: ["IN"]),
        CountryGroup(id: "reggae", title: "Reggae", detail: "Visit the birthplace of reggae", icon: "music.note.house.fill",
                     members: ["JM"]),
        CountryGroup(id: "tango", title: "Tango", detail: "Visit the home of tango", icon: "music.note.list",
                     members: ["AR","UY"]),
        CountryGroup(id: "flamenco", title: "Flamenco", detail: "Visit the home of flamenco", icon: "guitars.fill",
                     members: ["ES"]),
        CountryGroup(id: "samba", title: "Samba and bossa nova", detail: "Visit the rhythms of Brazil", icon: "music.note",
                     members: ["BR"]),
        CountryGroup(id: "britRock", title: "British rock", detail: "Visit the home of the British Invasion", icon: "guitars",
                     members: ["GB"]),
        CountryGroup(id: "afrobeats", title: "Afrobeats", detail: "Visit the heart of Afrobeats", icon: "music.mic",
                     members: ["NG","GH"]),
        CountryGroup(id: "eurovision", title: "Eurovision greats", detail: "Visit Eurovision's most successful nations", icon: "star.bubble.fill",
                     members: ["IE","SE","GB","FR","LU","NL","IL","IT","NO"]),
        CountryGroup(id: "museums", title: "Great museums", detail: "Visit the world's great museum cities", icon: "building.columns.fill",
                     members: ["FR","GB","IT","US","RU","ES","NL"]),
        CountryGroup(id: "cinema", title: "Film capitals", detail: "Visit the great film-making nations", icon: "film.stack.fill",
                     members: ["US","IN","FR","IT","JP","CN","GB","KR"]),
        CountryGroup(id: "anime", title: "Anime and manga", detail: "Visit the home of anime", icon: "tv.fill",
                     members: ["JP"]),
        CountryGroup(id: "nordicNoir", title: "Nordic noir", detail: "Visit the lands of Scandinavian storytelling", icon: "books.vertical.fill",
                     members: ["SE","NO","DK","IS","FI"]),
        CountryGroup(id: "salsa", title: "Salsa", detail: "Visit the homes of salsa", icon: "music.note",
                     members: ["CU","CO"]),
        CountryGroup(id: "theatre", title: "Theatre capitals", detail: "Visit the great theatre cities", icon: "theatermasks",
                     members: ["GB","US","FR"]),

        // MARK: Science & technology
        CountryGroup(id: "spaceRace", title: "The Space Race", detail: "Visit both Space Race rivals", icon: "moon.stars.fill",
                     members: ["US","RU"]),
        CountryGroup(id: "spacefarers", title: "Spacefaring nations", detail: "Visit the nations that reach orbit", icon: "globe.americas.fill",
                     members: ["US","RU","CN","IN","JP","FR"]),
        CountryGroup(id: "nuclear", title: "Nuclear powers", detail: "Visit every nuclear-armed nation", icon: "atom",
                     members: ["US","RU","GB","FR","CN","IN","PK","KP","IL"]),
        CountryGroup(id: "cern", title: "CERN members", detail: "Visit every CERN member state", icon: "circle.hexagongrid.fill",
                     members: ["AT","BE","BG","CZ","DK","EE","FI","FR","DE","GR","HU","IL","IT","NL","NO","PL","PT","RO","RS","SK","SI","ES","SE","CH","GB"]),
        CountryGroup(id: "techPowers", title: "Tech powers", detail: "Visit the world's technology powers", icon: "cpu",
                     members: ["US","CN","KR","JP","TW","IN"]),
        CountryGroup(id: "semiconductors", title: "Chip makers", detail: "Visit the semiconductor leaders", icon: "memorychip",
                     members: ["US","KR","TW","JP","NL","CN"]),
        CountryGroup(id: "nobelPhysics", title: "Physics greats", detail: "Visit the great physics nations", icon: "lightbulb.fill",
                     members: ["US","GB","DE","FR","RU","JP","CH","NL","SE","IT","AT"]),
        CountryGroup(id: "internet", title: "Birth of the internet", detail: "Visit where the internet and the web began", icon: "network",
                     members: ["US","CH","GB"]),
        CountryGroup(id: "computing", title: "Computing pioneers", detail: "Visit the birthplaces of computing", icon: "desktopcomputer",
                     members: ["GB","US","DE"]),
        CountryGroup(id: "aviation", title: "Aviation pioneers", detail: "Visit the pioneers of flight", icon: "airplane.circle.fill",
                     members: ["US","FR","GB","DE"]),
        CountryGroup(id: "automobiles", title: "Automobile pioneers", detail: "Visit the birthplaces of the car", icon: "car.fill",
                     members: ["DE","FR","US","IT","JP","GB"]),
        CountryGroup(id: "highSpeedRail", title: "High-speed rail", detail: "Visit the high-speed rail nations", icon: "train.side.front.car",
                     members: ["JP","FR","DE","CN","ES","IT","KR"]),
        CountryGroup(id: "cleanEnergy", title: "Clean energy", detail: "Visit the renewable energy leaders", icon: "bolt.fill",
                     members: ["DK","DE","IS","NO","SE","CR"]),
        CountryGroup(id: "observatories", title: "Stargazing", detail: "Visit the world's great observatories", icon: "moon.stars.fill",
                     members: ["CL","US","ES"]),
        CountryGroup(id: "mathematics", title: "Mathematics", detail: "Visit the great mathematical nations", icon: "x.squareroot",
                     members: ["FR","US","RU","GB","JP","DE"]),
        CountryGroup(id: "robotics", title: "Robotics", detail: "Visit the robotics leaders", icon: "gearshape.2.fill",
                     members: ["JP","KR","DE","US"]),
        CountryGroup(id: "medicine", title: "Medicine and pharma", detail: "Visit the medical research leaders", icon: "cross.case.fill",
                     members: ["CH","US","GB","DE"]),
        CountryGroup(id: "marsMissions", title: "Mars missions", detail: "Visit the nations that reached Mars", icon: "sparkles",
                     members: ["US","RU","CN","IN","AE"]),
        CountryGroup(id: "supercomputers", title: "Supercomputing", detail: "Visit the supercomputing powers", icon: "server.rack",
                     members: ["US","JP","CN","DE","FR","IT","FI"]),
        CountryGroup(id: "genomics", title: "Genomics", detail: "Visit the genome-sequencing nations", icon: "waveform.path.ecg",
                     members: ["US","GB","CN","JP","FR","DE"]),

        // Nature & geology
        CountryGroup(id: "himalayas", title: "The Himalayas", detail: "Visit the Himalayan nations", icon: "mountain.2.fill",
                     members: ["NP","IN","BT","CN","PK"]),
        CountryGroup(id: "sahara", title: "The Sahara", detail: "Visit the Sahara desert countries", icon: "sun.max.fill",
                     members: ["DZ","TD","EG","LY","ML","MR","MA","NE","SD","TN"]),
        CountryGroup(id: "amazonBasin", title: "The Amazon", detail: "Visit the Amazon basin countries", icon: "leaf.fill",
                     members: ["BR","PE","CO","VE","EC","BO","GY","SR"]),
        CountryGroup(id: "ringOfFire", title: "Ring of Fire", detail: "Visit the Pacific Ring of Fire", icon: "flame.fill",
                     members: ["JP","PH","ID","CL","MX","NZ","PG","US"]),
        CountryGroup(id: "glacierNations", title: "Glaciers", detail: "Visit the great glacier countries", icon: "snowflake",
                     members: ["IS","NO","CH","CA","NZ","AR","CL"]),
        CountryGroup(id: "coralReefs", title: "Coral Reefs", detail: "Visit the coral reef nations", icon: "fish.fill",
                     members: ["AU","ID","PH","MV","BZ","EG","FJ"]),
        CountryGroup(id: "fjords", title: "Fjordlands", detail: "Visit the fjord countries", icon: "water.waves",
                     members: ["NO","NZ","CL","IS","CA"]),
        CountryGroup(id: "patagonia", title: "Patagonia", detail: "Visit Argentina and Chile", icon: "wind",
                     members: ["AR","CL"]),
        CountryGroup(id: "greatLakes", title: "Great Lakes", detail: "Visit the Great Lakes shores", icon: "drop.fill",
                     members: ["US","CA"]),
        CountryGroup(id: "savanna", title: "The Savanna", detail: "Visit the great savanna countries", icon: "sun.dust.fill",
                     members: ["KE","TZ","ZA","BW","NA"]),
        CountryGroup(id: "rainforests", title: "Rainforests", detail: "Visit the great rainforest nations", icon: "tree.fill",
                     members: ["BR","CD","ID","PE","CO"]),
        CountryGroup(id: "volcanoes", title: "Volcanoes", detail: "Visit the volcano countries", icon: "flame.circle.fill",
                     members: ["IS","IT","ID","JP","US"]),
        CountryGroup(id: "deserts", title: "Great Deserts", detail: "Visit the world's great deserts", icon: "sun.max.circle.fill",
                     members: ["DZ","NA","CL","MN","SA","AU"]),
        CountryGroup(id: "waterfalls", title: "Great Waterfalls", detail: "Visit the great waterfall countries", icon: "drop.circle.fill",
                     members: ["US","CA","BR","AR","ZM","ZW","VE"]),
        CountryGroup(id: "caves", title: "Caves & Karst", detail: "Visit the great cave countries", icon: "circle.bottomhalf.filled",
                     members: ["VN","SI","US","MX","FR"]),
        CountryGroup(id: "tundra", title: "The Tundra", detail: "Visit the tundra nations", icon: "snowflake.circle.fill",
                     members: ["RU","CA","NO","FI","IS"]),
        CountryGroup(id: "mightyRivers", title: "Mighty Rivers", detail: "Visit the great river nations", icon: "water.waves",
                     members: ["EG","BR","CN","US","RU"]),
        CountryGroup(id: "canyons", title: "Great Canyons", detail: "Visit the great canyon countries", icon: "triangle.fill",
                     members: ["US","PE","NA","MX"]),
        CountryGroup(id: "saltFlats", title: "Salt Flats", detail: "Visit the great salt flats", icon: "square.grid.3x3.fill",
                     members: ["BO","CL","US","TN"]),
        CountryGroup(id: "arcticCircle", title: "The Arctic", detail: "Visit countries above the Arctic Circle", icon: "snowflake",
                     members: ["NO","SE","FI","RU","US","CA","IS"]),

        // Economics
        CountryGroup(id: "trillionEconomies", title: "Trillion-Dollar Club", detail: "Visit the trillion-dollar economies", icon: "dollarsign.circle.fill",
                     members: ["US","CN","JP","DE","IN","GB","FR","IT","BR","CA"]),
        CountryGroup(id: "opec", title: "OPEC", detail: "Visit the OPEC oil nations", icon: "fuelpump.fill",
                     members: ["SA","IR","IQ","AE","KW","VE","NG","DZ","AO","LY"]),
        CountryGroup(id: "financialCenters", title: "Financial Centers", detail: "Visit the global financial capitals", icon: "building.columns.fill",
                     members: ["US","GB","SG","CH","DE","JP","FR"]),
        CountryGroup(id: "busiestPorts", title: "Busiest Ports", detail: "Visit the world's busiest ports", icon: "ferry.fill",
                     members: ["CN","SG","NL","KR","AE","US","BE"]),
        CountryGroup(id: "luxuryGoods", title: "Luxury Houses", detail: "Visit the luxury-goods nations", icon: "bag.fill",
                     members: ["FR","IT","CH","GB"]),
        CountryGroup(id: "goldReserves", title: "Gold Reserves", detail: "Visit the top gold-holding nations", icon: "banknote.fill",
                     members: ["US","DE","IT","FR","RU","CN","CH"]),
        CountryGroup(id: "sovereignWealth", title: "Sovereign Wealth", detail: "Visit the sovereign-wealth-fund nations", icon: "chart.line.uptrend.xyaxis",
                     members: ["NO","AE","SG","SA","KW","QA","CN"]),
        CountryGroup(id: "lowTax", title: "Low-Tax Hubs", detail: "Visit the low-tax financial hubs", icon: "percent",
                     members: ["CH","LU","IE","SG","AE","MT","CY","NL"]),
        CountryGroup(id: "manufacturing", title: "Workshops of the World", detail: "Visit the manufacturing powers", icon: "gearshape.2.fill",
                     members: ["CN","US","JP","DE","KR","IN","IT"]),
        CountryGroup(id: "tourismGiants", title: "Tourism Giants", detail: "Visit the most-visited nations", icon: "suitcase.fill",
                     members: ["FR","ES","US","CN","IT","TR","MX","TH"]),
        CountryGroup(id: "agExporters", title: "Breadbaskets", detail: "Visit the great food exporters", icon: "carrot.fill",
                     members: ["US","BR","NL","DE","FR","AR","CA"]),
        CountryGroup(id: "wineTrade", title: "Wine Economies", detail: "Visit the great wine producers", icon: "wineglass.fill",
                     members: ["FR","IT","ES","US","AR","CL","AU","ZA"]),
        CountryGroup(id: "coffeeTrade", title: "Coffee Belt", detail: "Visit the coffee-growing nations", icon: "cup.and.saucer.fill",
                     members: ["BR","VN","CO","ID","ET","HN"]),
        CountryGroup(id: "miningPowers", title: "Mining Powers", detail: "Visit the great mining nations", icon: "hammer.fill",
                     members: ["AU","CL","CN","PE","ZA","RU","CA","BR"]),
        CountryGroup(id: "stockExchanges", title: "Stock Exchanges", detail: "Visit the major stock-exchange nations", icon: "chart.bar.fill",
                     members: ["US","JP","CN","GB","IN","FR","DE","CA"]),
        CountryGroup(id: "reserveCurrency", title: "Reserve Currencies", detail: "Visit the reserve-currency nations", icon: "banknote.fill",
                     members: ["US","GB","JP","CH","CN","DE","FR"]),
        CountryGroup(id: "emergingMarkets", title: "Emerging Markets", detail: "Visit the big emerging markets", icon: "arrow.up.right.circle.fill",
                     members: ["MX","ID","NG","TR","ZA","BR","IN"]),
        CountryGroup(id: "shippingRegistries", title: "Flags of Convenience", detail: "Visit the great ship-registry nations", icon: "sailboat.fill",
                     members: ["PA","LR","MT","SG","MH"]),
        CountryGroup(id: "cryptoFriendly", title: "Crypto Hubs", detail: "Visit the crypto-friendly nations", icon: "bitcoinsign.circle.fill",
                     members: ["US","SG","CH","AE","SV","DE"]),
        CountryGroup(id: "unicornNations", title: "Unicorn Nations", detail: "Visit the startup-unicorn powers", icon: "sparkles",
                     members: ["US","CN","IN","GB","DE","IL","FR"]),
    ]

    // Category tags for the achievement type filter. Everything not listed is a geographic region.
    static let artsIDs: Set<String> = ["composers","opera","renaissance","impressionism","jazzBlues","kpop","bollywood",
                                       "reggae","tango","flamenco","samba","britRock","afrobeats","eurovision","museums",
                                       "cinema","anime","nordicNoir","salsa","theatre"]
    static let scienceIDs: Set<String> = ["spaceRace","spacefarers","nuclear","cern","techPowers","semiconductors",
                                          "nobelPhysics","internet","computing","aviation","automobiles","highSpeedRail",
                                          "cleanEnergy","observatories","mathematics","robotics","medicine","marsMissions",
                                          "supercomputers","genomics"]
    static let politicsIDs: Set<String> = ["nato","eu","eurozone","schengen","visegrad","exSoviet","g7","g20","brics",
                                           "fiveEyes","unsc","mercosur","lusophone","transAtlantic","asean","gcc","eastAfrica"]
    static let natureIDs: Set<String> = ["himalayas","sahara","amazonBasin","ringOfFire","glacierNations","coralReefs",
                                         "fjords","patagonia","greatLakes","savanna","rainforests","volcanoes","deserts",
                                         "waterfalls","caves","tundra","mightyRivers","canyons","saltFlats","arcticCircle"]
    static let economicsIDs: Set<String> = ["trillionEconomies","opec","financialCenters","busiestPorts","luxuryGoods",
                                            "goldReserves","sovereignWealth","lowTax","manufacturing","tourismGiants",
                                            "agExporters","wineTrade","coffeeTrade","miningPowers","stockExchanges",
                                            "reserveCurrency","emergingMarkets","shippingRegistries","cryptoFriendly","unicornNations"]
}

extension CountryGroup {
    /// Thematic category for the achievement type filter.
    var category: AchievementCategory {
        if CountryGroups.artsIDs.contains(id) { return .arts }
        if CountryGroups.scienceIDs.contains(id) { return .science }
        if CountryGroups.politicsIDs.contains(id) { return .politics }
        if CountryGroups.natureIDs.contains(id) { return .nature }
        if CountryGroups.economicsIDs.contains(id) { return .economics }
        return .regions
    }
}
