//
//  AchievementEducation.swift
//  Mapsake
//
//  Optional "Learn more" content for achievements that have real educational value (the curated
//  country groups: NATO, CERN, the Himalayas, OPEC, …). A short plain-language summary plus a few
//  Wikipedia links. Count milestones ("visit 5 cities") have no entry and show nothing.
//
//  Keyed by the achievement id, which for groups is "group-<CountryGroup.id>" and for the
//  continent-completion ones is "continent-<code>". To add content for a new group, add a case to
//  `byGroupID` using the CountryGroup's `id`.
//

import Foundation

/// A single external reference shown as a small link.
struct EduLink: Identifiable, Hashable {
    let title: String
    let url: URL
    var id: String { url.absoluteString }

    init?(_ title: LocalizedStringResource, _ wiki: String) {
        // `wiki` is the Wikipedia article path (spaces allowed; we percent-encode).
        let base = "https://en.wikipedia.org/wiki/"
        guard let encoded = wiki.replacingOccurrences(of: " ", with: "_")
                .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: base + encoded) else { return nil }
        self.title = String(localized: title)
        self.url = url
    }
}

/// Educational blurb + links for one achievement.
struct AchievementEducation {
    let summary: String
    let links: [EduLink]

    init(_ summary: LocalizedStringResource, _ links: [EduLink?]) {
        self.summary = String(localized: summary)
        self.links = links.compactMap { $0 }
    }
}

enum AchievementEducationStore {
    /// Content for an achievement id, or nil if it has none (e.g. count milestones).
    static func content(for achievementID: String) -> AchievementEducation? {
        if achievementID.hasPrefix("group-") {
            return byGroupID[String(achievementID.dropFirst("group-".count))]
        }
        return nil
    }

    /// Whether an achievement has learn-more content (for showing the section).
    static func has(_ achievementID: String) -> Bool { content(for: achievementID) != nil }

    /// Keyed by `CountryGroup.id`. Summaries are 1-2 sentences; links point at Wikipedia.
    static let byGroupID: [String: AchievementEducation] = [
        // MARK: Politics / blocs
        "nato": AchievementEducation(
            "NATO, the North Atlantic Treaty Organization, is a military alliance founded in 1949 binding North America and much of Europe to collective defense: an attack on one is treated as an attack on all.",
            [EduLink("NATO", "NATO"), EduLink("Collective defense (Article 5)", "Article 5 of the North Atlantic Treaty")]),
        "eu": AchievementEducation(
            "The European Union is a political and economic union of 27 member states with a single market that lets people, goods, services, and capital move freely across borders.",
            [EduLink("European Union", "European Union"), EduLink("Single market", "European Single Market")]),
        "eurozone": AchievementEducation(
            "The eurozone is the group of EU countries that have adopted the euro as their currency, sharing a single monetary policy set by the European Central Bank.",
            [EduLink("Eurozone", "Eurozone"), EduLink("The euro", "Euro")]),
        "schengen": AchievementEducation(
            "The Schengen Area is a zone of European countries that have abolished passport checks at their mutual borders, so travel between them feels like one country.",
            [EduLink("Schengen Area", "Schengen Area")]),
        "visegrad": AchievementEducation(
            "The Visegrád Four (Czechia, Hungary, Poland, Slovakia) is a Central European cultural and political alliance named after a 1991 summit in Visegrád, Hungary.",
            [EduLink("Visegrád Group", "Visegrád Group")]),
        "exSoviet": AchievementEducation(
            "These fifteen countries were the constituent republics of the Soviet Union until its dissolution in 1991, after which each became independent.",
            [EduLink("Post-Soviet states", "Post-Soviet states"), EduLink("Dissolution of the USSR", "Dissolution of the Soviet Union")]),
        "g7": AchievementEducation(
            "The G7 is an informal grouping of seven of the world's advanced economies (Canada, France, Germany, Italy, Japan, the UK, and the US) that meets to coordinate on global policy.",
            [EduLink("Group of Seven", "Group of Seven")]),
        "g20": AchievementEducation(
            "The G20 brings together 19 countries plus the EU, representing the bulk of the world economy, to coordinate on finance and global issues.",
            [EduLink("G20", "G20")]),
        "brics": AchievementEducation(
            "BRICS is a bloc of major emerging economies, originally Brazil, Russia, India, China, and South Africa, seen as a counterweight to the Western-led order.",
            [EduLink("BRICS", "BRICS")]),
        "fiveEyes": AchievementEducation(
            "The Five Eyes is an intelligence-sharing alliance of Australia, Canada, New Zealand, the UK, and the US, rooted in WWII signals-intelligence cooperation.",
            [EduLink("Five Eyes", "Five Eyes")]),
        "unsc": AchievementEducation(
            "The five permanent members of the UN Security Council (China, France, Russia, the UK, and the US) each hold a veto over Council resolutions.",
            [EduLink("UN Security Council", "United Nations Security Council"), EduLink("Permanent members", "Permanent members of the United Nations Security Council")]),
        "asean": AchievementEducation(
            "ASEAN, the Association of Southeast Asian Nations, is a ten-member regional bloc promoting economic growth and stability across Southeast Asia.",
            [EduLink("ASEAN", "ASEAN")]),
        "gcc": AchievementEducation(
            "The Gulf Cooperation Council unites six Arab monarchies of the Persian Gulf (Bahrain, Kuwait, Oman, Qatar, Saudi Arabia, and the UAE) in economic and security cooperation.",
            [EduLink("Gulf Cooperation Council", "Gulf Cooperation Council")]),
        "mercosur": AchievementEducation(
            "Mercosur is a South American trade bloc, a customs union founded in 1991 to integrate the economies of its members.",
            [EduLink("Mercosur", "Mercosur")]),
        "lusophone": AchievementEducation(
            "The Lusophone world is the community of Portuguese-speaking countries across four continents, a legacy of the Portuguese empire and today linked through the CPLP.",
            [EduLink("Lusophone", "Lusophone"), EduLink("CPLP", "Community of Portuguese Language Countries")]),
        "transAtlantic": AchievementEducation(
            "The transatlantic relationship between the US and the UK has shaped politics, trade, and culture across the Atlantic for over a century.",
            [EduLink("Special Relationship", "Special Relationship")]),
        "eastAfrica": AchievementEducation(
            "The East African Community is a regional bloc integrating the economies of its member states around the African Great Lakes.",
            [EduLink("East African Community", "East African Community")]),

        // MARK: Geographic regions
        "nordics": AchievementEducation(
            "The Nordic countries (Denmark, Finland, Iceland, Norway, and Sweden) share deep historical, cultural, and political ties and famously generous welfare states.",
            [EduLink("Nordic countries", "Nordic countries")]),
        "scandinavia": AchievementEducation(
            "Scandinavia proper refers to Denmark, Norway, and Sweden, three monarchies bound by closely related languages and a shared Viking heritage.",
            [EduLink("Scandinavia", "Scandinavia")]),
        "baltics": AchievementEducation(
            "The Baltic states, Estonia, Latvia, and Lithuania, sit on the eastern Baltic Sea and regained independence from the USSR in 1991.",
            [EduLink("Baltic states", "Baltic states")]),
        "benelux": AchievementEducation(
            "Benelux is the economic union of Belgium, the Netherlands, and Luxembourg, a forerunner of wider European integration.",
            [EduLink("Benelux", "Benelux")]),
        "iberia": AchievementEducation(
            "The Iberian Peninsula in southwest Europe is home to Spain and Portugal, separated from the rest of the continent by the Pyrenees.",
            [EduLink("Iberian Peninsula", "Iberian Peninsula")]),
        "britishIsles": AchievementEducation(
            "The British Isles are an archipelago off northwest Europe encompassing Great Britain, Ireland, and thousands of smaller islands.",
            [EduLink("British Isles", "British Isles")]),
        "balkans": AchievementEducation(
            "The Balkans are a mountainous peninsula in southeastern Europe, a crossroads of empires whose nations include Kosovo and the former Yugoslav republics.",
            [EduLink("Balkans", "Balkans"), EduLink("Kosovo", "Kosovo")]),
        "alpine": AchievementEducation(
            "The Alpine countries straddle Europe's highest mountain range, the Alps, which arc from France through Switzerland and Austria to Slovenia.",
            [EduLink("Alps", "Alps"), EduLink("Alpine states", "Alpine states")]),
        "mediterranean": AchievementEducation(
            "The Mediterranean basin, ringed by Europe, Africa, and Asia, has been the cradle of Western civilization and a hub of trade for millennia.",
            [EduLink("Mediterranean Sea", "Mediterranean Sea")]),
        "centralAsia": AchievementEducation(
            "The five Central Asian republics, all ending in -stan, sit on the historic Silk Road between China, Russia, and the Middle East.",
            [EduLink("Central Asia", "Central Asia"), EduLink("Silk Road", "Silk Road")]),
        "caucasus": AchievementEducation(
            "The Caucasus is a rugged region between the Black and Caspian Seas where Europe meets Asia, home to Armenia, Azerbaijan, and Georgia.",
            [EduLink("Caucasus", "Caucasus")]),
        "eastAsia": AchievementEducation(
            "East Asia, anchored by China, Japan, and Korea, is one of the world's most populous and economically dynamic regions.",
            [EduLink("East Asia", "East Asia")]),
        "southAsia": AchievementEducation(
            "South Asia, home to roughly a quarter of humanity, includes the Indian subcontinent and its SAARC neighbors.",
            [EduLink("South Asia", "South Asia"), EduLink("SAARC", "South Asian Association for Regional Cooperation")]),
        "levant": AchievementEducation(
            "The Levant is the eastern Mediterranean region historically spanning Israel, Jordan, Lebanon, and Syria, an ancient crossroads of cultures and faiths.",
            [EduLink("Levant", "Levant")]),
        "maghreb": AchievementEducation(
            "The Maghreb is the western part of North Africa, the lands west of Egypt shaped by Berber, Arab, and Mediterranean influences.",
            [EduLink("Maghreb", "Maghreb")]),
        "hornOfAfrica": AchievementEducation(
            "The Horn of Africa is the peninsula in northeast Africa that juts into the Arabian Sea, comprising Djibouti, Eritrea, Ethiopia, and Somalia.",
            [EduLink("Horn of Africa", "Horn of Africa")]),
        "centralAmerica": AchievementEducation(
            "Central America is the tropical isthmus connecting North and South America, a land bridge of seven countries and remarkable biodiversity.",
            [EduLink("Central America", "Central America")]),
        "caribbean": AchievementEducation(
            "The Caribbean is a region of islands, reefs, and coasts around the Caribbean Sea, famed for its diverse colonial history and cultures.",
            [EduLink("Caribbean", "Caribbean")]),
        "andean": AchievementEducation(
            "The Andean countries run along the Andes, the world's longest continental mountain range and the heartland of the Inca Empire.",
            [EduLink("Andes", "Andes"), EduLink("Andean states", "Andean Community")]),

        // MARK: Arts & music
        "composers": AchievementEducation(
            "The classical canon was shaped above all in the German-speaking and Italian lands, from Bach and Beethoven to Mozart and Verdi.",
            [EduLink("Classical music", "Classical music"), EduLink("List of composers", "List of classical music composers by era")]),
        "opera": AchievementEducation(
            "Opera was born in Italy around 1600 and flowered in the great houses of Italy, Austria, Germany, and France.",
            [EduLink("Opera", "Opera"), EduLink("La Scala", "La Scala")]),
        "renaissance": AchievementEducation(
            "The Renaissance, a rebirth of art and learning, began in 14th-century Italy (Florence above all) and spread through the Low Countries and beyond.",
            [EduLink("Renaissance", "Renaissance"), EduLink("Italian Renaissance", "Italian Renaissance")]),
        "impressionism": AchievementEducation(
            "Impressionism emerged in 1860s France, with painters like Monet and Renoir capturing fleeting light and everyday scenes in loose brushwork.",
            [EduLink("Impressionism", "Impressionism")]),
        "jazzBlues": AchievementEducation(
            "Jazz and the blues were born in the African American communities of the American South, with New Orleans as jazz's birthplace.",
            [EduLink("Jazz", "Jazz"), EduLink("Blues", "Blues")]),
        "kpop": AchievementEducation(
            "K-pop is South Korea's globally popular music industry, blending pop, hip-hop, and slick choreography into a worldwide cultural export.",
            [EduLink("K-pop", "K-pop")]),
        "bollywood": AchievementEducation(
            "Bollywood, India's Hindi-language film industry centered in Mumbai, is one of the largest film producers on Earth.",
            [EduLink("Bollywood", "Bollywood"), EduLink("Cinema of India", "Cinema of India")]),
        "reggae": AchievementEducation(
            "Reggae developed in Jamaica in the late 1960s and, through artists like Bob Marley, carried Jamaican culture around the world.",
            [EduLink("Reggae", "Reggae")]),
        "tango": AchievementEducation(
            "Tango, a passionate partner dance and music, arose in the working-class ports of Buenos Aires and Montevideo in the late 19th century.",
            [EduLink("Tango", "Tango (dance)")]),
        "flamenco": AchievementEducation(
            "Flamenco is an expressive art of song, guitar, and dance from Andalusia in southern Spain, rooted in Romani and Andalusian traditions.",
            [EduLink("Flamenco", "Flamenco")]),
        "samba": AchievementEducation(
            "Samba and bossa nova are signature Brazilian rhythms, born of African and Brazilian roots and central to Rio's Carnival.",
            [EduLink("Samba", "Samba"), EduLink("Bossa nova", "Bossa nova")]),
        "britRock": AchievementEducation(
            "British rock, from the Beatles-led British Invasion onward, reshaped popular music worldwide.",
            [EduLink("British rock", "British rock"), EduLink("British Invasion", "British Invasion")]),
        "afrobeats": AchievementEducation(
            "Afrobeats is a contemporary West African pop genre, centered on Nigeria and Ghana, that has surged onto global charts.",
            [EduLink("Afrobeats", "Afrobeats")]),
        "eurovision": AchievementEducation(
            "The Eurovision Song Contest, held annually since 1956, is one of the world's longest-running and most-watched televised events.",
            [EduLink("Eurovision Song Contest", "Eurovision Song Contest")]),
        "museums": AchievementEducation(
            "These nations hold the world's greatest museums, from the Louvre and the British Museum to the Hermitage and the Prado.",
            [EduLink("List of most-visited museums", "List of most-visited museums"), EduLink("Louvre", "Louvre")]),
        "cinema": AchievementEducation(
            "These countries are the world's great film-making centers, from Hollywood and Bollywood to the European and East Asian traditions.",
            [EduLink("History of film", "History of film")]),
        "anime": AchievementEducation(
            "Anime is the distinctive style of Japanese animation that has grown into a global cultural and commercial phenomenon.",
            [EduLink("Anime", "Anime")]),
        "nordicNoir": AchievementEducation(
            "Nordic noir is a genre of dark, atmospheric crime fiction and television from the Nordic countries that found global audiences.",
            [EduLink("Nordic noir", "Nordic noir")]),
        "salsa": AchievementEducation(
            "Salsa music and dance grew from Cuban and Puerto Rican roots and were popularized by Latin communities in the Caribbean and New York.",
            [EduLink("Salsa music", "Salsa music")]),
        "theatre": AchievementEducation(
            "London's West End and New York's Broadway, with Paris close behind, are the English-speaking world's great theatre capitals.",
            [EduLink("West End theatre", "West End theatre"), EduLink("Broadway theatre", "Broadway theatre")]),

        // MARK: Science & technology
        "spaceRace": AchievementEducation(
            "The Space Race was the Cold War contest between the United States and the Soviet Union for spaceflight supremacy, culminating in the 1969 Moon landing.",
            [EduLink("Space Race", "Space Race")]),
        "spacefarers": AchievementEducation(
            "Only a handful of nations have independently launched humans or spacecraft into orbit, joining an exclusive spacefaring club.",
            [EduLink("Spaceflight", "Spaceflight"), EduLink("Timeline of spaceflight", "Timeline of spaceflight")]),
        "nuclear": AchievementEducation(
            "Nine states are known or believed to possess nuclear weapons, a group whose membership shapes global security and diplomacy.",
            [EduLink("Nuclear weapon states", "List of states with nuclear weapons")]),
        "cern": AchievementEducation(
            "CERN, near Geneva, runs the Large Hadron Collider, the world's largest particle accelerator, and is funded by its European member states. The World Wide Web was invented there in 1989.",
            [EduLink("CERN", "CERN"), EduLink("Large Hadron Collider", "Large Hadron Collider")]),
        "techPowers": AchievementEducation(
            "These countries lead the world in technology, from Silicon Valley and Shenzhen to the research hubs of East Asia.",
            [EduLink("Technology", "Technology"), EduLink("Silicon Valley", "Silicon Valley")]),
        "semiconductors": AchievementEducation(
            "The semiconductor industry, which makes the chips behind all modern electronics, is concentrated in a few countries led by Taiwan, South Korea, and the US.",
            [EduLink("Semiconductor industry", "Semiconductor industry"), EduLink("TSMC", "TSMC")]),
        "nobelPhysics": AchievementEducation(
            "These nations have produced the lion's share of Nobel laureates in physics, from Einstein's Germany to the laboratories of Britain and the US.",
            [EduLink("Nobel Prize in Physics", "Nobel Prize in Physics")]),
        "internet": AchievementEducation(
            "The internet grew from US research networks like ARPANET, while the World Wide Web was invented at CERN in Switzerland in 1989.",
            [EduLink("History of the Internet", "History of the Internet"), EduLink("World Wide Web", "World Wide Web")]),
        "computing": AchievementEducation(
            "The foundations of computing were laid in Britain (Babbage and Turing), Germany (Zuse), and the United States (ENIAC and the transistor).",
            [EduLink("History of computing", "History of computing"), EduLink("Alan Turing", "Alan Turing")]),
        "aviation": AchievementEducation(
            "Powered flight was pioneered by the Wright brothers in the US in 1903, building on aeronautical work in France, Britain, and Germany.",
            [EduLink("History of aviation", "History of aviation"), EduLink("Wright brothers", "Wright brothers")]),
        "automobiles": AchievementEducation(
            "The automobile was born in Germany with Karl Benz in 1886, then transformed by mass production in the US and refined in Italy, Japan, and beyond.",
            [EduLink("History of the automobile", "History of the automobile"), EduLink("Karl Benz", "Karl Benz")]),
        "highSpeedRail": AchievementEducation(
            "High-speed rail began with Japan's Shinkansen in 1964 and now links cities across France, Germany, China, and more at 300 km/h and beyond.",
            [EduLink("High-speed rail", "High-speed rail"), EduLink("Shinkansen", "Shinkansen")]),
        "cleanEnergy": AchievementEducation(
            "These countries lead in renewable energy, from Iceland's geothermal power to Denmark's wind and Norway's hydroelectricity.",
            [EduLink("Renewable energy", "Renewable energy")]),
        "observatories": AchievementEducation(
            "The clear, high skies of Chile, Hawaii, and the Canary Islands host many of the world's most powerful astronomical observatories.",
            [EduLink("Observatory", "Observatory"), EduLink("Atacama observatories", "Paranal Observatory")]),
        "mathematics": AchievementEducation(
            "These nations have shaped modern mathematics, from the French and German schools to the Russian and Anglo-American traditions.",
            [EduLink("History of mathematics", "History of mathematics"), EduLink("Fields Medal", "Fields Medal")]),
        "robotics": AchievementEducation(
            "Japan, South Korea, Germany, and the US lead the world in robotics, from industrial automation to humanoid research.",
            [EduLink("Robotics", "Robotics")]),
        "medicine": AchievementEducation(
            "Switzerland, the US, the UK, and Germany are home to the world's leading pharmaceutical companies and medical research.",
            [EduLink("Pharmaceutical industry", "Pharmaceutical industry")]),
        "marsMissions": AchievementEducation(
            "A small group of nations and agencies have successfully sent missions to Mars, whether orbiters, landers, or rovers.",
            [EduLink("Exploration of Mars", "Exploration of Mars")]),
        "supercomputers": AchievementEducation(
            "The world's fastest supercomputers, ranked twice a year, are built and operated by a handful of technological powers.",
            [EduLink("Supercomputer", "Supercomputer"), EduLink("TOP500", "TOP500")]),
        "genomics": AchievementEducation(
            "The Human Genome Project and the genomics revolution were driven by research consortia across the US, UK, China, and beyond.",
            [EduLink("Genomics", "Genomics"), EduLink("Human Genome Project", "Human Genome Project")]),

        // MARK: Nature & geology
        "himalayas": AchievementEducation(
            "The Himalayas are the world's highest mountain range, home to Everest and K2, formed where the Indian plate collides with Asia.",
            [EduLink("Himalayas", "Himalayas"), EduLink("Mount Everest", "Mount Everest")]),
        "sahara": AchievementEducation(
            "The Sahara is the largest hot desert on Earth, spanning much of North Africa at roughly the size of the United States.",
            [EduLink("Sahara", "Sahara")]),
        "amazonBasin": AchievementEducation(
            "The Amazon basin holds the world's largest rainforest and river by volume, a biodiversity treasure shared by nine countries.",
            [EduLink("Amazon rainforest", "Amazon rainforest"), EduLink("Amazon River", "Amazon River")]),
        "ringOfFire": AchievementEducation(
            "The Pacific Ring of Fire is a horseshoe of volcanoes and earthquake zones rimming the Pacific Ocean, home to most of the world's active volcanoes.",
            [EduLink("Ring of Fire", "Ring of Fire")]),
        "glacierNations": AchievementEducation(
            "From Iceland and Norway to Patagonia and New Zealand, these countries hold some of the planet's most spectacular glaciers.",
            [EduLink("Glacier", "Glacier")]),
        "coralReefs": AchievementEducation(
            "These tropical nations are home to the great coral reefs, from Australia's Great Barrier Reef to the reefs of the Coral Triangle.",
            [EduLink("Coral reef", "Coral reef"), EduLink("Great Barrier Reef", "Great Barrier Reef")]),
        "fjords": AchievementEducation(
            "Fjords, deep glacier-carved sea inlets, line the coasts of Norway, New Zealand, Chile, and other formerly glaciated lands.",
            [EduLink("Fjord", "Fjord")]),
        "patagonia": AchievementEducation(
            "Patagonia is the wild, sparsely populated southern end of South America, shared by Argentina and Chile, famed for its peaks and steppe.",
            [EduLink("Patagonia", "Patagonia")]),
        "greatLakes": AchievementEducation(
            "The Great Lakes of North America are the largest group of freshwater lakes on Earth by area, straddling the US-Canada border.",
            [EduLink("Great Lakes", "Great Lakes")]),
        "savanna": AchievementEducation(
            "The African savanna is the vast tropical grassland that hosts the continent's iconic wildlife and great migrations.",
            [EduLink("Savanna", "Savanna"), EduLink("Serengeti", "Serengeti")]),
        "rainforests": AchievementEducation(
            "Tropical rainforests, the richest ecosystems on land, blanket parts of the Amazon, the Congo basin, and Southeast Asia.",
            [EduLink("Rainforest", "Rainforest")]),
        "volcanoes": AchievementEducation(
            "Iceland, Italy, Indonesia, Japan, and the US sit atop some of the world's most famous and active volcanoes.",
            [EduLink("Volcano", "Volcano")]),
        "deserts": AchievementEducation(
            "From the Sahara to the Atacama and the Australian Outback, these countries hold the planet's great deserts.",
            [EduLink("Desert", "Desert")]),
        "waterfalls": AchievementEducation(
            "These nations are home to the world's most famous waterfalls, including Niagara, Iguazú, and Victoria Falls.",
            [EduLink("Waterfall", "Waterfall"), EduLink("Iguazu Falls", "Iguazu Falls")]),
        "caves": AchievementEducation(
            "Vietnam, Slovenia, the US, and Mexico hold spectacular cave and karst systems, including the world's largest cave passage.",
            [EduLink("Cave", "Cave"), EduLink("Karst", "Karst")]),
        "tundra": AchievementEducation(
            "The tundra is the treeless biome of the far north, where the subsoil stays frozen as permafrost year-round.",
            [EduLink("Tundra", "Tundra")]),
        "mightyRivers": AchievementEducation(
            "The Nile, Amazon, Yangtze, Mississippi, and Volga are among the world's mightiest rivers, lifelines for the nations they cross.",
            [EduLink("List of longest rivers", "List of river systems by length")]),
        "canyons": AchievementEducation(
            "From the Grand Canyon to Peru's Colca, these countries hold the world's deepest and most dramatic canyons.",
            [EduLink("Canyon", "Canyon"), EduLink("Grand Canyon", "Grand Canyon")]),
        "saltFlats": AchievementEducation(
            "Salt flats like Bolivia's Salar de Uyuni, the largest on Earth, are vast mirror-like expanses left by evaporated lakes.",
            [EduLink("Salt flat", "Salt pan (geology)"), EduLink("Salar de Uyuni", "Salar de Uyuni")]),
        "arcticCircle": AchievementEducation(
            "Eight countries have territory north of the Arctic Circle, the line above which the sun never sets at midsummer.",
            [EduLink("Arctic Circle", "Arctic Circle"), EduLink("Midnight sun", "Midnight sun")]),

        // MARK: Economics
        "trillionEconomies": AchievementEducation(
            "A select group of countries have economies exceeding one trillion dollars in annual output, together making up most of global GDP.",
            [EduLink("List of countries by GDP", "List of countries by GDP (nominal)")]),
        "opec": AchievementEducation(
            "OPEC, the Organization of the Petroleum Exporting Countries, coordinates oil production policy among major exporters to influence prices.",
            [EduLink("OPEC", "OPEC")]),
        "financialCenters": AchievementEducation(
            "New York, London, Singapore, Hong Kong, and Zurich top the rankings of global financial centers where the world's capital flows.",
            [EduLink("Financial centre", "Financial centre"), EduLink("Global Financial Centres Index", "Global Financial Centres Index")]),
        "busiestPorts": AchievementEducation(
            "The world's busiest container ports, led by Shanghai and Singapore, are the arteries of global seaborne trade.",
            [EduLink("Busiest container ports", "List of busiest container ports")]),
        "luxuryGoods": AchievementEducation(
            "France, Italy, Switzerland, and the UK are home to the great luxury houses, from haute couture to fine watchmaking.",
            [EduLink("Luxury goods", "Luxury goods")]),
        "goldReserves": AchievementEducation(
            "These countries hold the largest official gold reserves, with the US Federal Reserve's holdings the biggest of all.",
            [EduLink("Gold reserves", "Gold reserve")]),
        "sovereignWealth": AchievementEducation(
            "Sovereign wealth funds invest national surpluses, with Norway's oil fund and Gulf state funds among the largest.",
            [EduLink("Sovereign wealth fund", "Sovereign wealth fund")]),
        "lowTax": AchievementEducation(
            "These low-tax financial hubs attract multinational companies and capital with favorable corporate tax regimes.",
            [EduLink("Tax haven", "Tax haven")]),
        "manufacturing": AchievementEducation(
            "China, the US, Japan, and Germany lead global manufacturing, the workshops that produce the world's goods.",
            [EduLink("Manufacturing", "Manufacturing"), EduLink("List by manufacturing output", "List of countries by manufacturing output")]),
        "tourismGiants": AchievementEducation(
            "France, Spain, and the US top the rankings for international visitors, the world's most-visited destinations.",
            [EduLink("World Tourism rankings", "World Tourism rankings")]),
        "agExporters": AchievementEducation(
            "These breadbasket nations, led by the US and Brazil, feed much of the world through their agricultural exports.",
            [EduLink("Agricultural exports", "Agriculture")]),
        "wineTrade": AchievementEducation(
            "France, Italy, and Spain anchor the Old World of wine, while the US, Argentina, Chile, and Australia lead the New World.",
            [EduLink("Wine", "Wine"), EduLink("List of wine-producing countries", "List of wine-producing regions")]),
        "coffeeTrade": AchievementEducation(
            "The coffee belt, led by Brazil, Vietnam, and Colombia, grows the beans that fuel the world's favorite drink.",
            [EduLink("Coffee production", "Economics of coffee")]),
        "miningPowers": AchievementEducation(
            "Australia, Chile, China, and others supply the world's metals and minerals, the backbone of modern industry.",
            [EduLink("Mining", "Mining")]),
        "stockExchanges": AchievementEducation(
            "The New York Stock Exchange and Nasdaq dwarf all others, followed by exchanges in Shanghai, Tokyo, and London.",
            [EduLink("Stock exchange", "Stock exchange"), EduLink("List by market cap", "List of stock exchanges")]),
        "reserveCurrency": AchievementEducation(
            "A few currencies, led by the US dollar and the euro, are held as reserves by central banks worldwide.",
            [EduLink("Reserve currency", "Reserve currency")]),
        "emergingMarkets": AchievementEducation(
            "Emerging markets like India, Brazil, and Indonesia are fast-growing economies in transition toward developed status.",
            [EduLink("Emerging market", "Emerging market")]),
        "shippingRegistries": AchievementEducation(
            "Panama, Liberia, and the Marshall Islands register much of the world's merchant fleet under flags of convenience.",
            [EduLink("Flag of convenience", "Flag of convenience")]),
        "cryptoFriendly": AchievementEducation(
            "These countries have embraced cryptocurrency, from El Salvador's bitcoin experiment to Switzerland's Crypto Valley.",
            [EduLink("Cryptocurrency", "Cryptocurrency")]),
        "unicornNations": AchievementEducation(
            "These countries produce the most unicorns, privately held startups valued at over a billion dollars.",
            [EduLink("Unicorn (finance)", "Unicorn (finance)")]),
    ]
}
