//
//  WhatsNew.swift
//  Mapsake
//
//  A concise feature summary shown once after a meaningful update. Group related features;
//  keep routine fixes, implementation details and operational notices in development notes.
//
//  Prepend an entry for a meaningful feature announcement and set `patchVersion`.
//  Fix-only patches keep the existing announcement and seen key to avoid another popup.
//  Entries from the same minor release are assembled into one card with labeled patch sections.
//  A new card starts only when the minor version changes (for example, 1.10 -> 1.11).
//
//  Mechanics: the seen key includes the latest patch version, so an existing user sees the same
//  minor card again when a new patch section is added. Fresh installs are baselined silently.
//

import SwiftUI

/// One user-facing change in a release.
struct WhatsNewItem: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let detail: String
    /// Tint for the icon chip; defaults to the visited accent at render time when nil.
    var tint: Color? = nil
}

/// One release's worth of changes.
struct WhatsNewRelease: Identifiable {
    let id: String
    let headline: String
    let patchVersion: String?
    let patches: [WhatsNewPatchSection]
    let items: [WhatsNewItem]

    init(id: String, headline: String, patchVersion: String? = nil, items: [WhatsNewItem]) {
        self.id = id
        self.headline = headline
        self.patchVersion = patchVersion
        self.patches = [WhatsNewPatchSection(version: patchVersion, items: items)]
        self.items = items
    }

    init(id: String, headline: String, patchVersion: String,
         patches: [WhatsNewPatchSection]) {
        self.id = id
        self.headline = headline
        self.patchVersion = patchVersion
        self.patches = patches
        self.items = patches.flatMap(\.items)
    }

    var presentationID: String {
        patchVersion.map { "\(id):\($0)" } ?? id
    }
}

struct WhatsNewPatchSection: Identifiable {
    let id = UUID()
    let version: String?
    let items: [WhatsNewItem]
}

enum WhatsNew {
    /// Newest first. Add an entry for a meaningful feature update; `latest` groups entries from the same
    /// minor release into a single card.
    /// Brand-new installs are baselined silently by `releaseToShow`; existing users see the card
    /// once for every new patch.
    static let releases: [WhatsNewRelease] = [
        WhatsNewRelease(id: "1.24", headline: String(localized: "Places and plans"), patchVersion: "1.24.0", items: [
            WhatsNewItem(icon: "airplane", title: String(localized: "Flight connections"), detail: String(localized: "Review layovers in Flighty and FlightRadar24 imports. A connection adds the airport without counting a country visit.")),
            WhatsNewItem(icon: "calendar", title: String(localized: "Lived calendar"), detail: String(localized: "See recorded days and plans by country, preview a stay and export a day-by-day CSV.")),
            WhatsNewItem(icon: "list.bullet", title: String(localized: "Destination lists"), detail: String(localized: "Organize places in Next into lists, see where you’ve saved the most and turn a list into a trip.")),
            WhatsNewItem(icon: "desktopcomputer", title: String(localized: "Travel workspace"), detail: String(localized: "On Mac, press ⇧⌘L to review files beside a map, edit places together and export selected pins as KML."))
        ]),
        WhatsNewRelease(id: "1.23", headline: String(localized: "Change of plans"), patchVersion: "1.23.2", items: [
            WhatsNewItem(icon: "calendar.badge.clock", title: String(localized: "Reschedule a trip"), detail: String(localized: "When you move an upcoming trip, dates set by the planner update in Next and Travel History. Completed visits and dates you edited stay the same."))
        ]),
        WhatsNewRelease(id: "1.23", headline: String(localized: "Mapsake is now open source"), patchVersion: "1.23.1", items: [
            WhatsNewItem(icon: "calendar", title: String(localized: "Edit visit"), detail: String(localized: "Tap the day count for a place to set your stay dates or enter the total, even if you took only a few photos.")),
            WhatsNewItem(icon: "person.crop.circle", title: String(localized: "Developer"), detail: String(localized: "Meet Cole and find his contact details in About Mapsake → Developer."))
        ]),
        WhatsNewRelease(id: "1.23", headline: String(localized: "Mapsake is now open source"), patchVersion: "1.23.0", items: [
            WhatsNewItem(icon: "chevron.left.forwardslash.chevron.right", title: String(localized: "View the app’s source code"), detail: String(localized: "Go to Settings → Support → About Mapsake and choose Mapsake on GitHub to explore the code or contribute."))
        ]),
        WhatsNewRelease(id: "1.22", headline: String(localized: "TripIt and Airbnb"), patchVersion: "1.22.0", items: [
            WhatsNewItem(icon: "suitcase", title: String(localized: "TripIt itineraries"), detail: String(localized: "Import your TripIt JSON to group flights, stays and other stops by trip. Future stops go to Next.")),
            WhatsNewItem(icon: "doc.zipper", title: String(localized: "Three export formats"), detail: String(localized: "Import your original Airbnb ZIP in JSON, HTML, or Excel format. JSON and HTML work best offline.")),
            WhatsNewItem(icon: "mappin.and.ellipse", title: String(localized: "Missing locations"), detail: String(localized: "Look up listings on Airbnb or use your search history offline. Add a city or country for any stay Mapsake can’t locate."))
        ]),
        WhatsNewRelease(id: "1.21", headline: String(localized: "Your year on the map"), patchVersion: "1.21.0", items: [
            WhatsNewItem(icon: "memories", title: String(localized: "Rewind"), detail: String(localized: "Choose a year to replay your travels, including countries you returned to, and share a video.")),
            WhatsNewItem(icon: "mappin.and.ellipse", title: String(localized: "Your first map"), detail: String(localized: "Add your first place by hand or switch to another source if your photos have no location."))
        ]),
        WhatsNewRelease(id: "1.20", headline: String(localized: "More airports"), patchVersion: "1.20.0", items: [
            WhatsNewItem(icon: "airplane.arrival", title: String(localized: "Regional airports"), detail: String(localized: "Over 4,000 small airports can now be searched and marked. Ones with scheduled flights also match your photos."))
        ]),
        WhatsNewRelease(id: "1.19", headline: String(localized: "Plan the journey ahead"), patchVersion: "1.19.4", items: [
            WhatsNewItem(icon: "mappin.and.ellipse", title: String(localized: "Easier trip planning"), detail: String(localized: "Link map stops to nearby cities, swipe to remove days, and jump from a plan to its Travel History.")),
            WhatsNewItem(icon: "chart.bar", title: String(localized: "Clearer totals"), detail: String(localized: "Combined totals now count only places you've visited or lived in."))
        ]),
        WhatsNewRelease(id: "1.19", headline: String(localized: "Plan the journey ahead"), patchVersion: "1.19.1", items: [
            WhatsNewItem(icon: "calendar.badge.checkmark", title: String(localized: "Plans on your map"), detail: String(localized: "New trip plans show their destinations in Next. When a trip ends, its completed visits are saved to Trips."))
        ]),
        WhatsNewRelease(id: "1.19", headline: String(localized: "Plan the journey ahead"), patchVersion: "1.19.0", items: [
            WhatsNewItem(icon: "calendar", title: String(localized: "Day-by-day trips"), detail: String(localized: "Organize sightseeing, stops and GPX routes into daily plans.")),
            WhatsNewItem(icon: "note.text", title: String(localized: "Details together"), detail: String(localized: "Keep notes, links and estimated costs alongside each stop.")),
            WhatsNewItem(icon: "checkmark.circle", title: String(localized: "From plans to memories"), detail: String(localized: "Record completed stops and keep your itinerary with your travel history."))
        ]),
        WhatsNewRelease(id: "1.18", headline: String(localized: "Your map, within reach"), patchVersion: "1.18.0", items: [
            WhatsNewItem(icon: "character.bubble", title: String(localized: "Finnish and Bulgarian"), detail: String(localized: "Use Mapsake in Finnish or Bulgarian, chosen in your device settings.")),
            WhatsNewItem(icon: "map", title: String(localized: "Atlas, your way"), detail: String(localized: "Explore every Atlas layer, save GPX paths and sync routes across your devices.")),
            WhatsNewItem(icon: "bookmark", title: String(localized: "Your favorite views"), detail: String(localized: "Pin shortcuts and save Atlas views to return to what matters.")),
            WhatsNewItem(icon: "square.and.pencil", title: String(localized: "Keep your place"), detail: String(localized: "Recover unfinished edits, build trips in one place and explore each destination’s history.")),
            WhatsNewItem(icon: "line.3.horizontal.decrease", title: String(localized: "Review before applying"), detail: String(localized: "Preview photo-filter changes and recover interrupted source updates.")),
            WhatsNewItem(icon: "sun.horizon", title: String(localized: "Tools for your destination"), detail: String(localized: "Open travel tools with your destination and dates ready to use."))
        ]),
        WhatsNewRelease(id: "1.17", headline: String(localized: "More comfortable travels"), patchVersion: "1.17.0", items: [
            WhatsNewItem(icon: "arrow.uturn.backward", title: String(localized: "Pick up where you left off"), detail: String(localized: "Recover unfinished goals and ratings, and undo recent changes.")),
            WhatsNewItem(icon: "info.circle", title: String(localized: "Understand your map"), detail: String(localized: "Explore places, shape your map, and understand your travel totals.")),
            WhatsNewItem(icon: "rectangle.stack", title: String(localized: "A Passport that fits you"), detail: String(localized: "Personalize your Passport, explore goal history, and share cards in more formats.")),
            WhatsNewItem(icon: "hand.raised", title: String(localized: "More control, less effort"), detail: String(localized: "Explore Movement with shared filters, pause recording, and edit stamps in batches.")),
        ]),
        WhatsNewRelease(id: "1.16", headline: String(localized: "A more personal atlas"), patchVersion: "1.16.1", items: [
            WhatsNewItem(icon: "line.3.horizontal.decrease", title: String(localized: "A cleaner Atlas"), detail: String(localized: "Explore your travels with simpler map views.")),
            WhatsNewItem(icon: "star.circle", title: String(localized: "Ratings, your way"), detail: String(localized: "Personalize your place ratings with custom categories and star scales.")),
            WhatsNewItem(icon: "rectangle.stack", title: String(localized: "Your next chapter"), detail: String(localized: "Share your travel goals and favorite places with new Passport cards."))
        ]),
        WhatsNewRelease(id: "2026.10.goals", headline: String(localized: "Your next chapter"), patchVersion: "1.16.0", items: [
            WhatsNewItem(icon: "target", title: String(localized: "Goals"), detail: String(localized: "Set travel goals and follow your progress.")),
            WhatsNewItem(icon: "star.bubble", title: String(localized: "Your experience, remembered"), detail: String(localized: "Remember your experiences with private place ratings and notes.")),
            WhatsNewItem(icon: "map", title: String(localized: "From a route to your atlas"), detail: String(localized: "Bring GPX routes and maps from mapsake.app into your atlas."))
        ]),
        WhatsNewRelease(id: "2026.10.movement.dashboard", headline: String(localized: "Remember where you go"), patchVersion: "1.15.3", items: [
            WhatsNewItem(icon: "square.and.arrow.down", title: String(localized: "Google Drive"), detail: String(localized: "Google Drive imports now open the review after you choose photos, so you can confirm locations before saving. Previous imports are preserved."))
        ]),
        WhatsNewRelease(id: "2026.10.movement.dashboard", headline: String(localized: "Remember where you go"), patchVersion: "1.15.2", items: [
            WhatsNewItem(icon: "square.and.arrow.down", title: String(localized: "Google Drive"), detail: String(localized: "Choose individual Google Drive photos and import their location, capture time and camera metadata without downloading images. Previous imports are preserved.")),
            WhatsNewItem(icon: "wand.and.rays", title: String(localized: "Record"), detail: String(localized: "Record opens in Visited mode, with Device imports and alphabetical Third party sources. Find Automation, passport scanning and Describe your changes together in the toolbar.")),
            WhatsNewItem(icon: "sparkle.magnifyingglass", title: String(localized: "Suggested places"), detail: String(localized: "Calendar destinations suggests cities and airports from event titles and locations, with help from Apple Intelligence on supported devices. Review suggestions in Choose a place before adding them to Next.")),
            WhatsNewItem(icon: "calendar.badge.plus", title: String(localized: "Calendar destinations"), detail: String(localized: "Connect Device calendars or Google Calendar to find upcoming destinations. Review uncertain routes before adding places to Next, or enable automatic additions for clear matches. Calendar connections recover after unlocking. Mapsake never changes calendar events."))
        ]),
        WhatsNewRelease(id: "2026.10.movement.dashboard", headline: String(localized: "Remember where you go"), patchVersion: "1.15.1", items: [
            WhatsNewItem(icon: "figure.walk", title: String(localized: "Movement"), detail: String(localized: "Explore your private routes, stops, timeline, and travel patterns on iPhone and Watch, with a customizable dashboard and routes on Atlas. Movement is available by default; recording starts only when you enable it.")),
            WhatsNewItem(icon: "apple.intelligence", title: String(localized: "Describe your changes"), detail: String(localized: "Type or speak in Record to change Visited, Lived, Next, or your primary home. Apple Intelligence processes your request on this device. Review, update, cancel, or approve the proposed changes before saving.")),
            WhatsNewItem(icon: "externaldrive", title: String(localized: "Yandex Disk"), detail: String(localized: "Connect Yandex Disk and choose a folder to import places from geotagged photos. Review the locations before saving. Originals may be downloaded temporarily; your photos remain in Yandex Disk.")),
            WhatsNewItem(icon: "wrench.and.screwdriver", title: String(localized: "Travel tools, refined"), detail: String(localized: "Enjoy compact city clocks with expandable details, city names on the dial, and more transparent time controls. Sun & Moon adds time and day sliders and moon age. Calculate tips, split bills, and compare country guidance. Trip merges preserve place links and sync more reliably."))
        ]),
        WhatsNewRelease(
            id: "2026.10.12.tools",
            headline: String(localized: "More useful travel tools"),
            patchVersion: "1.14.0",
            items: [
                WhatsNewItem(icon: "link", title: String(localized: "Shared maps"),
                    detail: String(localized: "Shared maps now use the app's current achievement categories and country details.")),
                WhatsNewItem(icon: "wrench.and.screwdriver", title: String(localized: "Tools"),
                    detail: String(localized: "Photo Explorer and Passport NFC now open from Tools. The GPS button sits on the right side of Atlas.")),
                WhatsNewItem(icon: "dollarsign.arrow.circlepath", title: String(localized: "Currency Converter"),
                    detail: String(localized: "Frankfurter brings a wider range of currencies. Enable it in Online connections, refresh when you need rates, and keep converting offline.")),
                WhatsNewItem(icon: "photo.on.rectangle", title: String(localized: "Photos"),
                    detail: String(localized: "Photo imports now include GPS photos synced from a computer through Finder or iTunes, including older photos.")),
                WhatsNewItem(icon: "text.bubble", title: String(localized: "Clearer Passport captions"),
                    detail: String(localized: "Passport map captions read naturally when you switch between the world and individual continents.")),
                WhatsNewItem(icon: "square.and.arrow.down", title: String(localized: "Save backups on your Mac"),
                    detail: String(localized: "Data exports on Mac open a save dialog so you can choose a folder and keep a local copy.")),
                WhatsNewItem(icon: "keyboard", title: String(localized: "More reliable Mac controls"),
                    detail: String(localized: "Open travel files with Command-O, and click anywhere on a tool row to open it.")),
                WhatsNewItem(icon: "person.2.fill", title: String(localized: "Better times to connect"),
                    detail: String(localized: "Compare availability across cities with a meeting timeline, a time slider that stays on screen, and details of upcoming clock changes.")),
                WhatsNewItem(icon: "sun.horizon.fill", title: String(localized: "Plan your light"),
                    detail: String(localized: "Explore sunrise, sunset, golden hour, blue hour and the moon for your destination and date, with offline calculations.")),
                WhatsNewItem(icon: "wrench.and.screwdriver", title: String(localized: "More useful travel tools"),
                    detail: String(localized: "Tools adds a multi-city clock, compass and currency converter. Download dated reference rates to use them offline.")),
                WhatsNewItem(icon: "link", title: String(localized: "Clearer trip recovery"),
                    detail: String(localized: "Trips with unavailable place links explain what is missing. Link existing places while keeping the original links, notes, dates and cover.")),
                WhatsNewItem(icon: "icloud.slash", title: String(localized: "A quieter first map"),
                    detail: String(localized: "When iCloud is signed out, a compact status row leaves more room for your map. Tap it for sync details.")),
                WhatsNewItem(icon: "tv", title: String(localized: "Your travels on the big screen"),
                    detail: String(localized: "Apple TV adds a new Home, remote-friendly maps, complete journey browsing, passport books, achievement details, and richer shared maps.")),
                WhatsNewItem(icon: "sparkles.tv", title: String(localized: "Explore from the sofa"),
                    detail: String(localized: "Browse photos and memories, discover visual connections, compare world clocks, and play travel games. Ambient scenes have playback controls and viewing preferences for this Apple TV.")),
                WhatsNewItem(icon: "appletvremote.gen4", title: String(localized: "Smoother Apple TV navigation"),
                    detail: String(localized: "The Apple TV menu keeps a clear selection as you move up and down. Home scrolls all the way to Discover, and recent trip cards stay compact even for journeys through many countries.")),
            ]),
        WhatsNewRelease(
            id: "2026.10.07.photos",
            headline: String(localized: "Live photo mapping"),
            patchVersion: "1.13.1",
            items: [
                WhatsNewItem(icon: "globe",
                    title: String(localized: "Photos"),
                    detail: String(localized: "Countries light up on the import globe as your photos are read. Your travel map changes only after you review and confirm the import.")),
                WhatsNewItem(icon: "rectangle.grid.2x2",
                    title: String(localized: "Profile"),
                    detail: String(localized: "Profile shortcuts stay compact, with captions beside their icons and consistent card sizing.")),
                WhatsNewItem(icon: "location",
                    title: String(localized: "Atlas"),
                    detail: String(localized: "The live location button is centered above the Atlas tray handle.")),
            ]),
        WhatsNewRelease(
            id: "2026.10.07",
            headline: String(localized: "Made for iPhone Duo"),
            patchVersion: "1.13.0",
            items: [
                WhatsNewItem(icon: "globe",
                    title: String(localized: "Atlas"),
                    detail: String(localized: "Atlas keeps the map and its controls in usable areas when iPhone Duo is partly folded. Navigation adjusts as you open and close the display.")),
                WhatsNewItem(icon: "rectangle.expand.vertical",
                    title: String(localized: "Flexible displays"),
                    detail: String(localized: "Photo previews adapt to your window, cinema taps follow the visible view, and import progress stays within reach as the available space changes.")),
                WhatsNewItem(icon: "person.crop.rectangle",
                    title: String(localized: "Profile"),
                    detail: String(localized: "Profile cards keep their titles and captions readable on narrow displays.")),
            ]),
        WhatsNewRelease(
            id: "2026.10.06",
            headline: String(localized: "Next and trip covers"),
            patchVersion: "1.12.8",
            items: [
                WhatsNewItem(icon: "checkmark.circle",
                    title: String(localized: "Next"),
                    detail: String(localized: "New visits complete matching Next plans. Older photos and future return plans stay separate. Removing a country from Next clears its planned places without blocking photo imports.")),
                WhatsNewItem(icon: "photo",
                    title: String(localized: "Photos"),
                    detail: String(localized: "Trip cover selection stays responsive. Photo preparation shows progress, cancellation stops pending changes, and unavailable photos leave your current cover intact.")),
            ]),
        WhatsNewRelease(
            id: "2026.09.30",
            headline: String(localized: "Saved trips"),
            patchVersion: "1.12.7",
            items: [
                WhatsNewItem(icon: "externaldrive.badge.checkmark",
                    title: String(localized: "Saved trips"),
                    detail: String(localized: "Trip restores keep their place links, and unavailable places no longer hide saved journeys. Failed saves leave your edits open and protect the original trip file.")),
                WhatsNewItem(icon: "photo",
                    title: String(localized: "Photos"),
                    detail: String(localized: "Trip cover photos are prepared in the background. Preview and save your cover without waiting for iCloud Photos.")),
                WhatsNewItem(icon: "globe",
                    title: String(localized: "Time Zones"),
                    detail: String(localized: "Explore time zones on the Atlas globe or flat map. Switch between them in Map mode.")),
            ]),
        WhatsNewRelease(
            id: "2026.09.26",
            headline: String(localized: "Storage inspector"),
            patchVersion: "1.12.6",
            items: [
                WhatsNewItem(icon: "airplane",
                    title: String(localized: "Flight routes and time zones"),
                    detail: String(localized: "Turn on time zones in the Flight Distance tool's 2D or 3D map. Compare airport clocks and estimate local arrival using your flight duration, including daylight saving and date changes.")),
                WhatsNewItem(icon: "externaldrive.badge.checkmark",
                    title: String(localized: "Smaller map storage"),
                    detail: String(localized: "Bundled maps use less space without losing detail. Obsolete sharing copies are cleaned up automatically. Raw-export cleanup still requires confirmation in Storage inspector.")),
                WhatsNewItem(icon: "internaldrive",
                    title: String(localized: "Storage inspector"),
                    detail: String(localized: "To clean up, open Profile > Settings and search for Storage Consumption. Open Storage inspector, choose Remove old temporary copies, then review and confirm. Saved travel data stays protected.")),
                WhatsNewItem(icon: "doc.text.magnifyingglass",
                    title: String(localized: "Detailed storage feedback"),
                    detail: String(localized: "Feedback opened from Advanced or Storage inspector can include original filenames and detailed storage metadata. Other feedback keeps filenames private.")),
            ]),
        WhatsNewRelease(
            id: "2026.09.24",
            headline: String(localized: "Countries & Territories"),
            patchVersion: "1.12.5",
            items: [
                WhatsNewItem(icon: "globe",
                    title: String(localized: "Countries & Territories"),
                    detail: String(localized: "Recorded territories stay visible in your places list, even when excluded from country totals. Your saved visits and counting choices stay unchanged.")),
                WhatsNewItem(icon: "slider.horizontal.3",
                    title: String(localized: "Country count"),
                    detail: String(localized: "See recorded and counted totals separately, open counting settings from your inventory, or include territories together.")),
            ]),
        WhatsNewRelease(
            id: "2026.09.20",
            headline: String(localized: "iCloud Sync"),
            patchVersion: "1.12.4",
            items: [
                WhatsNewItem(icon: "ipad",
                    title: String(localized: "Appearance"),
                    detail: String(localized: "The iCloud warning no longer covers navigation controls on iPad. Sidebar selections remain readable in dark mode.")),
                WhatsNewItem(icon: "ipad",
                    title: String(localized: "Photos"),
                    detail: String(localized: "Mapsake now opens on iPadOS 27 before Photos access is granted. Unavailable cloud photos no longer cause saved stamps to be removed.")),
                WhatsNewItem(icon: "photo.on.rectangle",
                    title: String(localized: "Photos"),
                    detail: String(localized: "Photo scans stop safely when background time runs out. Interrupted scans retry without changing your manually recorded places.")),
                WhatsNewItem(icon: "icloud",
                    title: String(localized: "iCloud Sync"),
                    detail: String(localized: "Repeated sync no longer creates extra copies of unchanged photo searches or rebuilds the photo index unnecessarily. Existing records and manual edits are preserved.")),
                WhatsNewItem(icon: "externaldrive",
                    title: String(localized: "Storage diagnostics"),
                    detail: String(localized: "Storage reports now include the shared database and protected temporary archives. Reports distinguish local storage from iCloud usage and never remove your data.")),
            ]),
        WhatsNewRelease(
            id: "2026.09.17",
            headline: String(localized: "Storage diagnostics"),
            patchVersion: "1.12.3",
            items: [
                WhatsNewItem(icon: "gauge.with.dots.needle.33percent",
                    title: String(localized: "Performance"),
                    detail: String(localized: "Faster photo counts for overlapping trips, quieter diagnostics, and Constellations that pause when hidden. Storage reports now identify protected archives more clearly.")),
                WhatsNewItem(icon: "externaldrive",
                    title: String(localized: "Storage diagnostics"),
                    detail: String(localized: "Include a private storage breakdown with feedback to help investigate disk usage. Preview device capacity and free space before sending.")),
                WhatsNewItem(icon: "arrow.up.doc",
                    title: String(localized: "Tidier sharing"),
                    detail: String(localized: "Friends and public sharing now remove their temporary upload files when the operation finishes. Your saved travel data stays untouched.")),
                WhatsNewItem(icon: "clock",
                    title: String(localized: "Time Zones"),
                    detail: String(localized: "Selected UTC zones now follow your standard-time or daylight-saving color choice.")),
                WhatsNewItem(icon: "applewatch",
                    title: String(localized: "Travel History"),
                    detail: String(localized: "Watch journeys now use the same trip grouping as your iPhone, without changing saved trips.")),
                WhatsNewItem(icon: "photo.on.rectangle",
                    title: String(localized: "Photos"),
                    detail: String(localized: "See your Photos access level and open Settings directly. Returning from photo selection refreshes access without clearing your records.")),
            ]),
        WhatsNewRelease(
            id: "2026.09.16",
            headline: String(localized: "Settings that travel with you"),
            patchVersion: "1.12.2",
            items: [
                WhatsNewItem(icon: "slider.horizontal.3",
                    title: String(localized: "Restore your settings"),
                    detail: String(localized: "Import feature settings from an earlier export. Widget choices and favorite clocks now sync with iCloud, with safeguards for fresh installations.")),
                WhatsNewItem(icon: "clock",
                    title: String(localized: "Time zones, your way"),
                    detail: String(localized: "Choose zone colors and favorite-city ordering directly in Atlas. Tap a UTC label to highlight its coverage, and dismiss search with Done.")),
                WhatsNewItem(icon: "suitcase.rolling",
                    title: String(localized: "Your earlier visits stay visible"),
                    detail: String(localized: "Saved-trip dates appear alongside existing place dates. Watch trip summaries follow the same legacy-trip display rules as your phone, without changing saved records.")),
                WhatsNewItem(icon: "externaldrive",
                    title: String(localized: "Tidier exports and photo access"),
                    detail: String(localized: "Raw ZIP shares clean up their temporary source files. Manage limited photo access when you choose, without the automatic reminder at every launch.")),
                WhatsNewItem(icon: "gauge.with.dots.needle.33percent",
                    title: String(localized: "Faster Passport cards"),
                    detail: String(localized: "Passport cards reuse unchanged summaries and QR artwork while you browse, reducing repeat work without changing your travel history.")),
                WhatsNewItem(icon: "photo.on.rectangle",
                    title: String(localized: "Photo access on Mac"),
                    detail: String(localized: "Mac photo imports can request access to your library. You stay in control of permission in System Settings.")),
            ]),
        WhatsNewRelease(
            id: "2026.09.10",
            headline: String(localized: "Clearer journeys, lighter browsing"),
            patchVersion: "1.12.1",
            items: [
                WhatsNewItem(icon: "flag.checkered",
                    title: String(localized: "More reliable flag-filled maps"),
                    detail: String(localized: "Fixed a crash when zooming maps with flags inside borders. Your flag artwork, map colors, and saved places are preserved.")),
                WhatsNewItem(icon: "calendar.badge.checkmark",
                    title: String(localized: "Trips and maps that respect your history"),
                    detail: String(localized: "Repeat visits stay separate from older saved trips. Photo heatmaps respect excluded countries and refresh after photo or filter changes, without changing your saved data.")),
                WhatsNewItem(icon: "gauge.with.dots.needle.33percent",
                    title: String(localized: "Smoother browsing and feedback"),
                    detail: String(localized: "Passport reuses unchanged heatmaps while you browse. Large diagnostic reports prepare dates more efficiently and give the interface time to respond.")),
                WhatsNewItem(icon: "calendar.badge.plus",
                    title: String(localized: "Add a past trip"),
                    detail: String(localized: "Create a dated trip right from Travel History using places on your map, without changing their existing dates. Export your PDF travel story from Manage data in Settings.")),
                WhatsNewItem(icon: "checkmark.circle",
                    title: String(localized: "Quieter photo notices"),
                    detail: String(localized: "Acknowledge excluded photos without changing your map. The warning returns only for newly added excluded photos. Atlas also avoids repeating unchanged photo preparation.")),
                WhatsNewItem(icon: "applewatch",
                    title: String(localized: "More reliable trip summaries"),
                    detail: String(localized: "Companion trip summaries preserve repeat visits and recover matching flags and cities without changing your saved places or trips.")),
                WhatsNewItem(icon: "map",
                    title: String(localized: "Your map, your colors"),
                    detail: String(localized: "Choose unshaded boundary flags or standard-time zone colors in Map & Globe settings. Live clocks still include daylight saving time.")),
                WhatsNewItem(icon: "gauge.with.dots.needle.33percent",
                    title: String(localized: "Lighter previews and clearer storage"),
                    detail: String(localized: "Passport prepares constellation previews only when visible, and large photo counts stay off the UI thread. Storage now separates the shared travel database from widget data and keeps protected files safe.")),
            ]),
        WhatsNewRelease(
            id: "2028.30",
            headline: String(localized: "See the shape of your memories"),
            patchVersion: "1.12.0",
            items: [
                WhatsNewItem(
                    icon: "calendar.badge.clock",
                    title: String(localized: "A new home for Memories"),
                    detail: String(localized: "Open On This Day, Constellations, Then & Now, Travel Calendar, and Elevation & Speed from one Memories button on Profile. Calendar views show up to three country flags per day or a photo-count heat map across days, weeks, months, and years.")
                ),
                WhatsNewItem(
                    icon: "chart.xyaxis.line",
                    title: String(localized: "Elevation and speed over time"),
                    detail: String(localized: "Explore day, week, month, and year charts derived privately from elevation and speed metadata already attached to your indexed photos. Missing metadata is handled quietly, and no travel record is changed.")
                ),
                WhatsNewItem(
                    icon: "photo.on.rectangle.angled",
                    title: String(localized: "Photos on the Atlas"),
                    detail: String(localized: "Turn on Photos on either the 2D map or 3D globe to see image-filled bubbles and local photo totals. Bubbles regroup and reveal more detail as you zoom, and a stable photo sheet opens without flashing or reopening.")
                ),
                WhatsNewItem(
                    icon: "flag.pattern.checkered",
                    title: String(localized: "Flags that follow the borders"),
                    detail: String(localized: "Keep familiar floating flag emoji, or choose crisp flags clipped into country and enabled region borders. Flag work is limited to the visible map for smoother movement, and an Appearance setting can hide flags for places outside your Visited, Lived, and Next maps.")
                ),
                WhatsNewItem(
                    icon: "doc.richtext.fill",
                    title: String(localized: "Share a polished travel story"),
                    detail: String(localized: "Export a polished one-page travel story using your Mapsake colors and a handful of meaningful highlights. Even a very large library stays compact and shareable, while private notes, coordinates, and sources remain off by default.")
                ),
                WhatsNewItem(
                    icon: "leaf.fill",
                    title: String(localized: "Richer park and heritage stories"),
                    detail: String(localized: "Park and heritage details put the name above the map and the travel controls directly below it. Places with matching library photos gain an Info and Photos switch, while Wikipedia images and summaries remain controlled by your existing setting.")
                ),
                WhatsNewItem(
                    icon: "person.crop.square.filled.and.at.rectangle",
                    title: String(localized: "A clearer Profile at a glance"),
                    detail: String(localized: "Memories, Travel DNA, Stamps, and Travel Games now form a balanced two-by-two grid. Profile also shows when your recorded story began, presents multiple homes cleanly, and keeps individually counted territories visible in your country list.")
                ),
                WhatsNewItem(
                    icon: "globe.americas.fill",
                    title: String(localized: "Country counts on your terms"),
                    detail: String(localized: "Choose each dependency, autonomous territory, limited-recognition territory, and remote claim individually, and decide whether Greenland counts in Europe, North America, or both. These controls affect totals only and never rewrite places.")
                ),
                WhatsNewItem(
                    icon: "checkmark.seal.fill",
                    title: String(localized: "Reliable country counts everywhere"),
                    detail: String(localized: "Legacy country names now join their matching country instead of appearing as duplicate all-caps rows. Profile, Your Visited Places, and the shareable PDF use the same count settings, without rewriting any saved place.")
                ),
                WhatsNewItem(
                    icon: "photo.badge.checkmark",
                    title: String(localized: "Photo regions stay in sync"),
                    detail: String(localized: "Cached photo locations are safely reconciled after app updates so newly recognized regions appear without rescanning your library. When photos sit inside an area you previously excluded, Atlas explains the mismatch and lets you explicitly include it without changing photos or manually added places.")
                ),
                WhatsNewItem(
                    icon: "waveform.path.ecg.rectangle",
                    title: String(localized: "Lighter Photo Routes"),
                    detail: String(localized: "Photo Routes uses less memory for large trips. Atlas restores its map reliably after resource changes and search resets. Saved trips, photos, and manually added places stay unchanged.")
                ),
                WhatsNewItem(
                    icon: "waveform.path.ecg.rectangle",
                    title: String(localized: "Performance snapshots when you need them"),
                    detail: String(localized: "An opt-in Advanced setting lets you shake your phone to privately send a detailed performance snapshot during a slowdown. Captures are queued, resumable, and exclude photos, travel records, passport data, friends, exports, and credentials.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.29",
            headline: String(localized: "The 3D globe is back"),
            patchVersion: "1.11.17",
            items: [
                WhatsNewItem(
                    icon: "globe.americas.fill",
                    title: String(localized: "A true globe in Atlas"),
                    detail: String(localized: "Choosing Globe now always shows the spherical 3D Atlas. Memory safeguards can reduce optional map detail when needed, but they no longer replace your selected globe with a flat map.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.28",
            headline: String(localized: "A faster Atlas and a fuller profile"),
            patchVersion: "1.11.16",
            items: [
                WhatsNewItem(
                    icon: "applewatch",
                    title: String(localized: "Your edited trips reach Apple Watch"),
                    detail: String(localized: "Trip splits, custom names, dates, and hidden trips now match between Travel History and Apple Watch. The Watch no longer rebuilds an older combined journey after you carefully edit it on iPhone.")
                ),
                WhatsNewItem(
                    icon: "photo.stack.fill",
                    title: String(localized: "Photo totals you can trust"),
                    detail: String(localized: "Travel History now shows each trip's distinct photo count. Apple Watch uses the same date-aware count instead of adding repeated country, region, city, and airport totals together.")
                ),
                WhatsNewItem(
                    icon: "magnifyingglass",
                    title: String(localized: "Search and measure on the real Atlas"),
                    detail: String(localized: "Search continents, countries, regions, cities, airports, parks, and heritage places, then zoom straight to the result. Map Radius Calculator now opens its circle on your normal 2D map or 3D globe, with your Visited, Lived, Next, and Combined controls still available.")
                ),
                WhatsNewItem(
                    icon: "building.columns.fill",
                    title: String(localized: "Crisp landmark highlights"),
                    detail: String(localized: "Famous parks and heritage places now use distinct scalable symbols that stay sharp in lists, Passport, and the 2D or 3D Atlas, with a consistent fallback for every other destination.")
                ),
                WhatsNewItem(
                    icon: "person.crop.rectangle.stack.fill",
                    title: String(localized: "More than one place can feel like home"),
                    detail: String(localized: "Add and edit multiple homes, and personalize your profile with a wide banner. Profile pictures and banners include a precise preview with pan, zoom, and rotation before the bounded image syncs privately across your devices.")
                ),
                WhatsNewItem(
                    icon: "newspaper.fill",
                    title: String(localized: "Read the Mapsake Journal in the app"),
                    detail: String(localized: "Open the Journal directly from About for a native, readable article view. The refreshed tour also introduces current Atlas, profile, privacy, and data tools without slowing down your first steps.")
                ),
                WhatsNewItem(
                    icon: "externaldrive.badge.checkmark",
                    title: String(localized: "See and keep every byte"),
                    detail: String(localized: "Manage Data can package a raw ZIP of the app's stored files without decoding or rewriting records. Storage Consumption explains the app, database, profile media, passport, indexes, caches, exports, and other data, while cleanup remains limited to explicitly regenerable files.")
                ),
                WhatsNewItem(
                    icon: "speedometer",
                    title: String(localized: "Smoother navigation and cleaner controls"),
                    detail: String(localized: "Atlas map switches no longer capture a full-screen bitmap, distant flags stay out of the render pass until useful, Reset reliably restores the expected view, and subtle edge cues replace the older control strip.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.27",
            headline: String(localized: "World times you can explore"),
            patchVersion: "1.11.15",
            items: [
                WhatsNewItem(
                    icon: "clock.arrow.2.circlepath",
                    title: String(localized: "Compare every clock at once"),
                    detail: String(localized: "The World Time widget now shows live time and the next seven whole hours. Tap an hour to compare every chosen city at that moment, then tap the return arrow to go live again. Time controls and unvisited land color are customizable in Widget settings.")
                ),
                WhatsNewItem(
                    icon: "clock.badge.checkmark.fill",
                    title: String(localized: "Plan across cities with precision"),
                    detail: String(localized: "Favorite clocks can display west to east across the widget and Apple Watch. World Clock keeps a five-minute meeting planner at the bottom, can show cached weather for favorite cities, and preserves your chosen ordering as an option.")
                ),
                WhatsNewItem(
                    icon: "wrench.and.screwdriver.fill",
                    title: String(localized: "Travel tools, now native"),
                    detail: String(localized: "Open Flight Distance Calculator and Map Radius Calculator from the Profile toolbar. Build a multi-city airport route with an Atlas map, or calculate and visualize a radius without adding places. Supported mapsake.app links can open these tools directly and carry input with them.")
                ),
                WhatsNewItem(
                    icon: "checkmark.shield.fill",
                    title: String(localized: "Duplicate evidence stays protected"),
                    detail: String(localized: "Data Health now distinguishes same-source repair candidates from matching photo, import, and manual evidence. Cross-source records are never merged by duplicate repair, while Record can quietly combine equivalent generated labels without changing stored or exported data.")
                ),
                WhatsNewItem(
                    icon: "location.fill",
                    title: String(localized: "See yourself on the Atlas"),
                    detail: String(localized: "Use the live location button above the Atlas lens selector to show Apple's familiar blue dot on either the 2D map or 3D globe. It stops when the Atlas is not active, and Mapsake never saves the coordinate to your travel history.")
                ),
                WhatsNewItem(
                    icon: "platter.filled.top.iphone",
                    title: String(localized: "Imports stay visible in the background"),
                    detail: String(localized: "Follow long imports and full photo re-scans from the Dynamic Island and Lock Screen. Updates are energy-conscious and contain only a generic source, percentage, and aggregate counts, never places, filenames, coordinates, or photo details.")
                ),
                WhatsNewItem(
                    icon: "photo.badge.arrow.down",
                    title: String(localized: "Trip covers recover across devices"),
                    detail: String(localized: "Trip cover choices and framing still sync privately through iCloud, and Mapsake now safely retries rebuilding the local cover when iCloud Photos becomes available on another device. Photo dots and galleries remain private to each device and rebuild from its Photos library.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.26",
            headline: String(localized: "Clearer settings and richer friend updates"),
            patchVersion: "1.11.14",
            items: [
                WhatsNewItem(
                    icon: "text.bubble.fill",
                    title: String(localized: "Settings with helpful context"),
                    detail: String(localized: "Every Settings category now explains what you will find inside, with a fuller layout that remains easy to scan.")
                ),
                WhatsNewItem(
                    icon: "clock.arrow.circlepath",
                    title: String(localized: "A friend's full activity history"),
                    detail: String(localized: "Tap any friend update to see that friend's available activity from newest to oldest, with place, status, country, type, and detected-time details. Updates stay read-only, and the full profile is one tap away.")
                ),
                WhatsNewItem(
                    icon: "seal.fill",
                    title: String(localized: "Passport stamps within reach"),
                    detail: String(localized: "Open Passport stamps from the compact button beside World Clock. The duplicate action at the bottom of Passport has been removed.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.25",
            headline: String(localized: "A calmer place for every setting"),
            patchVersion: "1.11.13",
            items: [
                WhatsNewItem(
                    icon: "person.crop.circle.badge.magnifyingglass",
                    title: String(localized: "Search from your Profile"),
                    detail: String(localized: "Global search now lives as a simple magnifying-glass button in Profile instead of adding another control to the Atlas.")
                ),
                WhatsNewItem(
                    icon: "rectangle.grid.2x2.fill",
                    title: String(localized: "Settings, clearly organized"),
                    detail: String(localized: "Settings now opens with four clear categories. Photo Routes customization lives under Customize, while the Atlas menu keeps only the quick on or off control.")
                ),
                WhatsNewItem(
                    icon: "arrow.triangle.branch",
                    title: String(localized: "Keep Photo Routes nearby"),
                    detail: String(localized: "Set the maximum distance between consecutive photos. Longer legs now split the route instead of drawing an arrow across the world.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.24",
            headline: String(localized: "Routes that follow your journeys"),
            patchVersion: "1.11.12",
            items: [
                WhatsNewItem(
                    icon: "globe.americas.fill",
                    title: String(localized: "Photo Routes on every Atlas"),
                    detail: String(localized: "Photo Routes now works on the 3D globe as well as the 2D map, with a renderer crash fixed. Group arrows by your existing Travel History trips or keep using a chosen time gap, and find every customization directly in Settings.")
                ),
                WhatsNewItem(
                    icon: "clock.badge.checkmark.fill",
                    title: String(localized: "Choose any world clock city"),
                    detail: String(localized: "Search or browse Mapsake's complete offline city catalog when customizing the world clock widget. Choices such as Detroit and Los Angeles remain available after relaunch even when they are not marked on your Atlas.")
                ),
                WhatsNewItem(
                    icon: "checkmark.shield.fill",
                    title: String(localized: "Know exactly what is saved"),
                    detail: String(localized: "Review each place's manual, photo, Been, or other available import source, inspect likely duplicates without automatic merging, and check backup, iCloud, import, photo-access, storage, and integrity status from the new Data Health page.")
                ),
                WhatsNewItem(
                    icon: "arrow.uturn.backward.circle.fill",
                    title: String(localized: "Faster changes with a safe way back"),
                    detail: String(localized: "Search across places, trips, settings, and actions, make reviewed bulk status, date, or trip-membership edits, and undo exact recent mark, trip, rename, merge, or import operations from a bounded device-local Change History. Settings also gains search, per-feature export and reset, and centralized accessibility and motion controls.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.23",
            headline: String(localized: "A safer, more personal Travel History"),
            patchVersion: "1.11.11",
            items: [
                WhatsNewItem(
                    icon: "point.bottomleft.forward.to.point.topright.scurvepath",
                    title: String(localized: "Follow your photos across the map"),
                    detail: String(localized: "Photo Routes turns dated photo dots into clean chronological arrows on the 2D Atlas, with localized distance and timing details. Choose the line, arrows, color, direction shading, labels, width, and maximum gap between journeys in Settings.")
                ),
                WhatsNewItem(
                    icon: "sparkle.magnifyingglass",
                    title: String(localized: "Shortcuts launch safely"),
                    detail: String(localized: "Opening Mapsake from Spotlight, Shortcuts, notifications, or a background Remote AI request no longer risks a startup crash when background work is enabled.")
                ),
                WhatsNewItem(
                    icon: "pencil.and.list.clipboard",
                    title: String(localized: "Name each journey your way"),
                    detail: String(localized: "Rename a saved place directly from Travel History. Only that exact visit's display name changes, while its dates, photos, coordinates, trip membership, identifier, and other visits stay untouched.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.22",
            headline: String(localized: "Your journeys, on your terms"),
            patchVersion: "1.11.10",
            items: [
                WhatsNewItem(
                    icon: "text.bubble.fill",
                    title: String(localized: "Memories worded your way"),
                    detail: String(localized: "Choose whether On This Day notifications show places, cities and countries, or countries alone. You can include a region or state, use country names or two-letter codes, put dates after each place, reverse the year order, include the month and day, and set a place limit. Existing wording remains the default.")
                ),
                WhatsNewItem(
                    icon: "bubble.left.and.bubble.right.fill",
                    title: String(localized: "Chat with your private atlas"),
                    detail: String(localized: "Opt in to connect ChatGPT, Claude, or another MCP assistant. Ask about places, trips, dates, photos, Next destinations, and safe passport-stamp details even when Mapsake is not in the foreground. Your app remains the source of truth, and relay content is end-to-end encrypted.")
                ),
                WhatsNewItem(
                    icon: "arrow.up.arrow.down.square.fill",
                    title: String(localized: "Reviewed imports and portable exports"),
                    detail: String(localized: "Ask an assistant to preview an attached Flighty or other supported travel export, then confirm the exact merge before Mapsake saves it. You can also request JSON, CSV, HTML, or Excel exports. Existing export PIN protection still applies.")
                ),
                WhatsNewItem(
                    icon: "clock.arrow.2.circlepath",
                    title: String(localized: "Clocks that plan with you"),
                    detail: String(localized: "Favorite city clocks can sort west to east, and a shared time slider previews every city at the same future or past hour. Widget settings keep every saved place choice, Apple Watch uses those choices and shows the complete trip history, and the clock widget can hide its progress badge to give the map more room.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.21",
            headline: String(localized: "A clearer, safer picture of every journey"),
            patchVersion: "1.11.9",
            items: [
                WhatsNewItem(
                    icon: "photo.stack.fill",
                    title: String(localized: "Complete photos and separate trips"),
                    detail: String(localized: "Trip galleries now use the same city attribution as photo import, so photos from major-city districts stay with the right journey. Trips separated by more than three days remain separate, and repeat visits show the date for that occurrence instead of the place's oldest date.")
                ),
                WhatsNewItem(
                    icon: "calendar.badge.clock",
                    title: String(localized: "Repeat visits stay clear in Record"),
                    detail: String(localized: "When photo evidence covers separate visits to the same place, Record and place details now show the detected visit windows. Your original saved place and every photo date remain unchanged.")
                ),
                WhatsNewItem(
                    icon: "photo.on.rectangle.angled",
                    title: String(localized: "More complete imported trip galleries"),
                    detail: String(localized: "Trip photo lookup now checks the trip dates before large-library limits and can safely use country and region stops when an imported place name differs from photo attribution.")
                ),
                WhatsNewItem(
                    icon: "sun.max.fill",
                    title: String(localized: "Daylight you can recognize"),
                    detail: String(localized: "World Clock now labels Daylight, Twilight, or Night and uses clearer local-sky shading. It also explains that distances are measured from Home after you set it in Profile.")
                ),
                WhatsNewItem(
                    icon: "checkmark.icloud.fill",
                    title: String(localized: "Evidence-based iCloud recovery"),
                    detail: String(localized: "After Check again proves every manual and imported place exists in iCloud, Mapsake marks an older temporary upload error as verified while keeping newer or permanent failures visible.")
                ),
                WhatsNewItem(
                    icon: "arrow.trianglehead.2.clockwise.rotate.90",
                    title: String(localized: "Trip detail stays reversible"),
                    detail: String(localized: "Showing countries and regions in Travel History no longer freezes them into a trip when you save a name or cover. Compatible duplicate repair can also preserve multiple saved trips by safely repointing their place references.")
                ),
                WhatsNewItem(
                    icon: "doc.text.magnifyingglass",
                    title: String(localized: "Understand an iCloud warning"),
                    detail: String(localized: "Open additional sync context from iCloud Sync to see a screenshot-safe explanation, current store and Apple Account state, retry status, and recent transfer error codes without exposing your travel data.")
                ),
                WhatsNewItem(
                    icon: "rectangle.grid.2x2.fill",
                    title: String(localized: "Cleaner map widgets, your way"),
                    detail: String(localized: "Map and Stats widgets now favor clear country fills at compact sizes. If you prefer state and province detail, turn it back on in Settings under Widgets, then Map and Stats.")
                ),
                WhatsNewItem(
                    icon: "character.bubble.fill",
                    title: String(localized: "Mapsake now speaks eleven languages"),
                    detail: String(localized: "Simplified Chinese, Ukrainian, Korean, and Italian join English, German, Spanish, French, Portuguese, Japanese, and Russian across the app. Choose Mapsake's language from its page in iOS Settings.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.20",
            headline: String(localized: "Travel records that stay true to your journey"),
            patchVersion: "1.11.8",
            items: [
                WhatsNewItem(
                    icon: "calendar.badge.clock",
                    title: String(localized: "Return visits split sooner"),
                    detail: String(localized: "Photo visits separated by three complete days now appear as different trips. Mapsake derives those trip windows without rewriting the saved place or any of its photo evidence.")
                ),
                WhatsNewItem(
                    icon: "mappin.and.ellipse",
                    title: String(localized: "More accurate city names"),
                    detail: String(localized: "Photo locations inside a major city are less likely to appear as a nearby district or an invented town between two stops. You can also edit the display name of one exact saved place while keeping its map and cloud identity.")
                ),
                WhatsNewItem(
                    icon: "externaldrive.badge.checkmark",
                    title: String(localized: "Lossless restores without noisy rows"),
                    detail: String(localized: "Record presents one row for an exact matching visit after a photo scan and backup restore, while every stored record remains available in backups. Backups still verify every portable travel field, and older backup formats continue to import normally.")
                ),
                WhatsNewItem(
                    icon: "rectangle.grid.2x2.fill",
                    title: String(localized: "More complete travel widgets"),
                    detail: String(localized: "Next Destination adds population and area and respects your unvisited-land color. Large World Clock widgets place up to three clocks above and three below the map for a clearer six-city layout.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.19",
            headline: String(localized: "Your travels on every Apple screen"),
            patchVersion: "1.11.7",
            items: [
                WhatsNewItem(
                    icon: "ipad.and.iphone",
                    title: String(localized: "First-class iPad and Mac controls"),
                    detail: String(localized: "Use hardware-keyboard shortcuts and native menus to move between every main section, add a place, review travel files, or open Maplight, Time Zones, and Parks & Heritage. Drop supported files anywhere in Mapsake to review them before saving.")
                ),
                WhatsNewItem(
                    icon: "applewatch",
                    title: String(localized: "A complete Mapsake for Apple Watch"),
                    detail: String(localized: "See your combined travel map, Next destinations and essentials, live world clocks, recent journeys, achievements, Parks & Heritage, and Maplight from your wrist. A new Next complication shows the country and its local time.")
                ),
                WhatsNewItem(
                    icon: "appletv.fill",
                    title: String(localized: "Journeys and live clocks on Apple TV"),
                    detail: String(localized: "Apple TV adds focus-friendly Journeys and World Clock screens for upcoming countries, recent trips, marked Parks & Heritage, cities, and capitals. Passport now includes the books and stamps already synced through your private iCloud store.")
                ),
                WhatsNewItem(
                    icon: "message.fill",
                    title: String(localized: "Share more of your travels in Messages"),
                    detail: String(localized: "Send polished cards for Next destinations, live clocks, recent journeys, achievements, Maplight, and Parks & Heritage, plus matching personalized stickers. A stable cache makes the Messages extension much faster to reopen.")
                ),
                WhatsNewItem(
                    icon: "square.and.arrow.up.fill",
                    title: String(localized: "Clearer sharing and smarter Shortcuts"),
                    detail: String(localized: "The Share extension now shows visible preparation and confirmation instead of disappearing silently. Siri and Shortcuts can summarize your Next destination, latest journey, or Parks & Heritage and open every special Atlas mode directly.")
                ),
                WhatsNewItem(
                    icon: "lock.shield.fill",
                    title: String(localized: "Companion views stay read-only"),
                    detail: String(localized: "New bounded cross-platform snapshots copy only the display values each companion needs. Regression and performance gates verify that Apple Watch, Apple TV, Messages, widgets, and Shortcuts never rewrite manual places, trip dates, notes, photos, or cloud identities.")
                ),
                WhatsNewItem(
                    icon: "thermometer.low",
                    title: String(localized: "A cooler, more battery-friendly Atlas"),
                    detail: String(localized: "Mapsake now stops hidden map and globe animation, lowers the idle globe's refresh rate, and automatically pauses optional motion under thermal pressure. A new Phone Getting Hot feedback type can attach a private performance snapshot to help diagnose device-specific issues.")
                ),
                WhatsNewItem(
                    icon: "clock.badge.checkmark",
                    title: String(localized: "Favorite clocks and Parks at a glance"),
                    detail: String(localized: "Passport adds a customizable city clock list with live local time, date, UTC offset, daylight shading, coordinates, and distance from home. Profile Inventory now includes a lens-aware Parks & Heritage count.")
                )
            ]
        ),
        WhatsNewRelease(
            id: "2028.18",
            headline: String(localized: "Privacy on your schedule"),
            patchVersion: "1.11.6",
            items: [
                WhatsNewItem(
                    icon: "lock.clock.fill",
                    title: String(localized: "Choose when Mapsake locks"),
                    detail: String(localized: "App Lock can secure Mapsake immediately or after 1, 5, 15, or 60 minutes away. Face ID and Touch ID start automatically when you return, while the app switcher stays covered right away.")
                ),
                WhatsNewItem(
                    icon: "square.and.arrow.up.badge.clock",
                    title: String(localized: "Protect every export"),
                    detail: String(localized: "A Mapsake PIN can protect App Lock, data exports, or both. Protected exports are not created until the PIN is verified, and your travel data remains unchanged.")
                ),
                WhatsNewItem(
                    icon: "tree.fill",
                    title: String(localized: "Park boundaries on your Atlas"),
                    detail: String(localized: "Parks & Heritage mode now draws bundled OpenStreetMap boundaries for supported destinations, with special emphasis on places you have marked. Pins remain available wherever a reliable boundary is unavailable.")
                ),
                WhatsNewItem(
                    icon: "person.2.fill",
                    title: String(localized: "Share and compare Parks & Heritage"),
                    detail: String(localized: "See a friend's marked parks, compare them with yours, and optionally include Parks & Heritage on your public Mapsake page. Notes and photos remain private.")
                ),
                WhatsNewItem(
                    icon: "speedometer",
                    title: String(localized: "A smoother Atlas"),
                    detail: String(localized: "Park geometry uses strict polygon and point budgets, Atlas overlays update incrementally, and new endurance benchmarks guard navigation and special map modes against performance regressions.")
                ),
                WhatsNewItem(
                    icon: "wave.3.right.circle.fill",
                    title: String(localized: "Your private Passport Era"),
                    detail: String(localized: "Opt in to read an electronic passport chip entirely offline, view its official portrait and security checks, and connect its validity dates to your Mapsake trips and travel statistics. View once or save only the fields you choose in an encrypted, device-only keepsake.")
                ),
                WhatsNewItem(
                    icon: "viewfinder.circle.fill",
                    title: String(localized: "Clearer, more reliable passport scanning"),
                    detail: String(localized: "Mapsake now shows exactly where to find the two passport code lines, preserves their checked chip-access key, and prevents an immediate App Lock from interrupting Apple's camera or NFC reader. Switching to another app still locks Mapsake normally.")
                ),
                WhatsNewItem(
                    icon: "photo.badge.checkmark.fill",
                    title: String(localized: "Share a censored passport image"),
                    detail: String(localized: "Share a polished passport card image instead of a text summary. It includes only fields you chose to save, masks the passport number except for its final four characters, and excludes the MRZ and chip data.")
                ),
                WhatsNewItem(
                    icon: "calendar.badge.plus",
                    title: String(localized: "Add every return visit"),
                    detail: String(localized: "Add another dated visit to a place without changing its earlier dates, notes, photos, source, or cloud identity. Photo imports also keep nearby photographed towns separate instead of inventing a city between them.")
                ),
                WhatsNewItem(
                    icon: "photo.stack.fill",
                    title: String(localized: "Photos and distances in every trip"),
                    detail: String(localized: "Travel History links directly to the photos from that exact trip and shows straight-line journey distances, plus clearly labeled approximate flight time between airport stops.")
                ),
                WhatsNewItem(
                    icon: "rectangle.grid.2x2.fill",
                    title: String(localized: "Clearer facts and widgets"),
                    detail: String(localized: "Country essentials now lead with area and population. Map and Stats widgets gain an independent visible land color, while large Travel World Clock widgets show up to six uncluttered cities.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.17",
            headline: String(localized: "Travel History you can trust"),
            patchVersion: "1.11.5",
            items: [
                WhatsNewItem(
                    icon: "calendar.badge.clock",
                    title: String(localized: "Repeat visits stay separate"),
                    detail: String(localized: "A city visited more than once now appears as separate dated visits in Travel History, including when a newer visit comes from photos. Existing trip names, notes, membership, and manually entered place data remain unchanged.")
                ),
                WhatsNewItem(
                    icon: "airplane.circle.fill",
                    title: String(localized: "Capital gateways checked worldwide"),
                    detail: String(localized: "Every capital's nearby passenger airports have been audited against annual traffic. Mapsake now chooses the busiest practical gateway, including airports outside the capital itself, and keeps the reviewed result available offline.")
                ),
                WhatsNewItem(
                    icon: "lock.shield.fill",
                    title: String(localized: "Lock Mapsake when you leave"),
                    detail: String(localized: "Turn on Face ID, Touch ID, or a device-only Mapsake PIN in Settings. App Lock covers Mapsake at launch and whenever you leave it, without changing or encrypting your travel data.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.16",
            headline: String(localized: "Travel History you can trust"),
            patchVersion: "1.11.4",
            items: [
                WhatsNewItem(
                    icon: "arrow.triangle.branch",
                    title: String(localized: "Trip corrections stay corrected"),
                    detail: String(localized: "Splitting an imported trip now keeps each exact group of cities separate. Removing a city from one trip stays in place after reopening or syncing, without changing the underlying manual or imported place.")
                ),
                WhatsNewItem(
                    icon: "lock.shield.fill",
                    title: String(localized: "Shared places stay protected"),
                    detail: String(localized: "Deleting a trip keeps any place that is still used by another saved trip. Mapsake also explains this protection before a destructive removal.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.15",
            headline: String(localized: "Weather, when it matters"),
            patchVersion: "1.11.3",
            items: [
                WhatsNewItem(
                    icon: "thermometer.sun.fill",
                    title: String(localized: "A timely weather choice"),
                    detail: String(localized: "The first time you open country details, Mapsake asks whether to show current capital weather. Weather stays off until you allow it, sends only the bundled capital coordinate to Open-Meteo, and remembers Not now so it will not keep asking.")
                ),
                WhatsNewItem(
                    icon: "rectangle.split.1x2.fill",
                    title: String(localized: "Country details, neatly organized"),
                    detail: String(localized: "Country pages now separate Logged, Stamps, Travel, and Info into focused tabs. Weather appears above travel essentials, and your Celsius or Fahrenheit choice is remembered everywhere.")
                ),
                WhatsNewItem(
                    icon: "rectangle.grid.2x2.fill",
                    title: String(localized: "Make every widget yours"),
                    detail: String(localized: "Customize colors and layouts for every Mapsake widget from Settings. Choose cities or country capitals for Travel World Clock, preview the result, and select more than three if you want them to rotate.")
                ),
                WhatsNewItem(
                    icon: "sparkles",
                    title: String(localized: "Next, at a glance"),
                    detail: String(localized: "Add the new Next Destination widget to see a small country map and offline travel essentials for your upcoming places. Use the arrow controls to browse your Next list, or let it rotate automatically.")
                ),
                WhatsNewItem(
                    icon: "clock.badge.fill",
                    title: String(localized: "Clearer time zones and clocks"),
                    detail: String(localized: "Adjacent time zones use stronger pastel contrast, including daylight-saving boundaries. Travel World Clock has clearer day and night colors, ordered clock cards, and no overlapping city labels.")
                ),
                WhatsNewItem(
                    icon: "leaf.fill",
                    title: String(localized: "Parks and heritage, mapped"),
                    detail: String(localized: "Turn on Parks & Heritage in Atlas to map places you have marked or browse all 170. The offline catalog is organized by continent with deep coverage of North America, Europe, East Asia, and Oceania, and each detail page includes common facts and an authoritative website.")
                ),
                WhatsNewItem(
                    icon: "checkmark.icloud.fill",
                    title: String(localized: "A precise iCloud repair"),
                    detail: String(localized: "Check Again can now requeue only the exact manual or imported places that a CloudKit inventory proves are missing, then verify the repair with a second export. All on-device place details remain intact.")
                ),
                WhatsNewItem(
                    icon: "arrow.trianglehead.merge",
                    title: String(localized: "Trip edits stay put"),
                    detail: String(localized: "Travel History now hides legacy duplicate stops without deleting their records, while separate dated revisits remain visible. Splitting and merging trips preserves titles, notes, cover references, exact membership, and original creation dates.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.14",
            headline: String(localized: "Know before you go"),
            patchVersion: "1.11.2",
            items: [
                WhatsNewItem(
                    icon: "list.bullet.clipboard.fill",
                    title: String(localized: "Travel essentials for every country"),
                    detail: String(localized: "Tap any country in Atlas, including one you have not marked, to see its capital time, currency, languages, calling code, internet domain, driving side, emergency numbers, electricity, and capital-area airport. The bundled facts never change your map." )
                ),
                WhatsNewItem(
                    icon: "powerplug.fill",
                    title: String(localized: "Plugs, daylight, and optional weather"),
                    detail: String(localized: "Country pages include original plug diagrams plus on-device sunrise and sunset times. Current capital weather is optional in Settings and sends only the bundled capital coordinate when you open a country." )
                ),
                WhatsNewItem(
                    icon: "photo.stack.fill",
                    title: String(localized: "New photo stops stay with the right trip"),
                    detail: String(localized: "Travel History now recognizes photo evidence even when an older place stores only individual presence days. Matching photo stops can enrich the correct imported trip while its name, notes, dates, membership, and manually entered data remain unchanged." )
                ),
                WhatsNewItem(
                    icon: "checkmark.icloud.fill",
                    title: String(localized: "More precise iCloud recovery"),
                    detail: String(localized: "CloudKit partial failures now follow their individual record errors. Mapsake retries genuinely temporary failures without hiding account, permission, schema, or validation problems, and stale interrupted-transfer warnings clear after recovery." )
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.13",
            headline: String(localized: "World time, mapped to your travels"),
            patchVersion: "1.11.1",
            items: [
                WhatsNewItem(
                    icon: "clock.badge.fill",
                    title: String(localized: "Time Zones comes to Atlas"),
                    detail: String(localized: "Turn on Time Zones from the Atlas map menu for an interactive 2D world map with live local-time colors, city clocks, search, panning, zooming, automatic movement, and optional political boundaries.")
                ),
                WhatsNewItem(
                    icon: "list.bullet.rectangle.portrait.fill",
                    title: String(localized: "Your places or the whole world"),
                    detail: String(localized: "Browse countries and cities you have visited or lived in, or switch to every country and more than 234,000 offline cities. Country pages show each city and its current local time without changing your saved map.")
                ),
                WhatsNewItem(
                    icon: "clock.arrow.2.circlepath",
                    title: String(localized: "Live time on every zone"),
                    detail: String(localized: "Every time-zone slice now shows its current local time and UTC offset on the Atlas map. Tap a city pin and its clock card automatically scrolls into view, with all Time Zones controls kept together in one row.")
                ),
                WhatsNewItem(
                    icon: "person.crop.circle.badge.minus",
                    title: String(localized: "Remove friends safely"),
                    detail: String(localized: "Open a friend's page to remove them with confirmation. Mapsake clears their activity and syncs the removal across your devices without changing your places or your own shared map.")
                ),
                WhatsNewItem(
                    icon: "globe.americas.fill",
                    title: String(localized: "Your travels, around the clock"),
                    detail: String(localized: "Add the Travel World Clock widget to see your visited and lived countries, live times in three rotating cities, country progress, and the moving day-and-night boundary. Country fills stay complete even when regional detail is enabled.")
                )
            ]
        ),
        WhatsNewRelease(
            id: "2028.12",
            headline: String(localized: "World time, mapped to your travels"),
            patchVersion: "1.11.0",
            items: [
                WhatsNewItem(
                    icon: "map.fill",
                    title: String(localized: "A world-time map for your travels"),
                    detail: String(localized: "Explore a new 2D map of time zones around the world, then browse the live local time in every city you have visited or lived in. It works offline, supports zooming and panning, and never changes your saved places.")
                ),
                WhatsNewItem(
                    icon: "point.topleft.down.to.point.bottomright.curvepath",
                    title: String(localized: "Saved trips include newly found stops"),
                    detail: String(localized: "A photo import can now add matching stops to an existing imported or edited trip without rewriting its saved name, notes, dates, or membership. All place levels also works for saved trips.")
                ),
                WhatsNewItem(
                    icon: "arrow.up.arrow.down.circle.fill",
                    title: String(localized: "Put every trip in the right order"),
                    detail: String(localized: "Same-day stops stay in a stable order. Open a trip to move stops earlier or later, add existing places, or remove a stop from only that trip before saving.")
                ),
                WhatsNewItem(
                    icon: "rectangle.grid.2x2.fill",
                    title: String(localized: "Countries stay visible in map widgets"),
                    detail: String(localized: "The Map and Stats widget keeps every visited country visible beneath its state or province detail, fixing missing fills for Canada and the United States without changing the Apple Watch map.")
                ),
                WhatsNewItem(
                    icon: "calendar.badge.checkmark",
                    title: String(localized: "Repeat-visit edits stay separate"),
                    detail: String(localized: "When the same place appears more than once, editing its dates, notes, or days now changes only the visit you selected. Your other visits stay untouched.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.10",
            headline: String(localized: "Trips that keep up with your travels"),
            patchVersion: "1.10.9",
            items: [
                WhatsNewItem(
                    icon: "point.topleft.down.to.point.bottomright.curvepath",
                    title: String(localized: "Saved trips include newly found stops"),
                    detail: String(localized: "A photo import can now add matching stops to an existing imported or edited trip without rewriting its saved name, notes, dates, or membership. All place levels also works for saved trips.")
                ),
                WhatsNewItem(
                    icon: "arrow.up.arrow.down.circle.fill",
                    title: String(localized: "Put every trip in the right order"),
                    detail: String(localized: "Same-day stops stay in a stable order. Open a trip to move stops earlier or later, add existing places, or remove a stop from only that trip before saving.")
                ),
                WhatsNewItem(
                    icon: "globe",
                    title: String(localized: "Live local time for your cities"),
                    detail: String(localized: "Turn on Time Zones in Atlas to see the live local date and time in cities you have visited or lived in. It works offline and respects daylight saving time worldwide.")
                ),
                WhatsNewItem(
                    icon: "rectangle.grid.2x2.fill",
                    title: String(localized: "Countries stay visible in map widgets"),
                    detail: String(localized: "The Map and Stats widget keeps every visited country visible beneath its state or province detail, fixing missing fills for Canada and the United States without changing the Apple Watch map.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.09",
            headline: String(localized: "Every visit, clearly shown"),
            patchVersion: "1.10.8",
            items: [
                WhatsNewItem(
                    icon: "map.fill",
                    title: String(localized: "Imported places light up the map widget"),
                    detail: String(localized: "The Map and Stats widget now includes the state geometry it needs, keeps a safe country fallback, and makes small countries visible, so manually added and imported places match its country totals without requiring photos.")
                ),
                WhatsNewItem(
                    icon: "calendar.badge.checkmark",
                    title: String(localized: "Repeat visits show their exact dates"),
                    detail: String(localized: "Each repeated city visit in Your visited places now shows its own exact date or date range, so it is easy to match the row to Travel History. Your saved visits are never changed.")
                ),
                WhatsNewItem(
                    icon: "calendar.badge.clock",
                    title: String(localized: "On This Day respects Lived places"),
                    detail: String(localized: "When a manual Lived place and a photo-derived Visited copy refer to the same location, On This Day now treats them as one Lived place and excludes it. Switches also use the familiar high-contrast on color again.")
                )
            ]
        ),
        WhatsNewRelease(
            id: "2028.08",
            headline: String(localized: "Calmer iCloud recovery"),
            patchVersion: "1.10.7",
            items: [
                WhatsNewItem(
                    icon: "checkmark.icloud.fill",
                    title: String(localized: "Recovered iCloud transfers stay healthy"),
                    detail: String(localized: "A temporary CloudKit interruption no longer leaves a warning after a newer transfer succeeds. Mapsake retries with a configuration-only check and never edits a place to force syncing.")
                ),
                WhatsNewItem(
                    icon: "map.fill",
                    title: String(localized: "Been reimports recognize the same visits"),
                    detail: String(localized: "Importing the same Been history in another language no longer adds new copies when the place, dates, and transport match. Duplicate review pairs translated copies from the same visit while keeping separate visits and saved trips untouched.")
                ),
                WhatsNewItem(
                    icon: "light.beacon.max.fill",
                    title: String(localized: "Maplight follows your source setting everywhere"),
                    detail: String(localized: "Atlas and the Maplight widget now include manually added and imported places when Settings is set to Added Places or Both, even when you have no photos.")
                ),
                WhatsNewItem(
                    icon: "building.columns.fill",
                    title: String(localized: "Vatican City and Singapore imports stay complete"),
                    detail: String(localized: "Been imports now keep the correct country flag and canonical city when a country and its city share a name.")
                )
            ]
        ),
        WhatsNewRelease(
            id: "2028.07",
            headline: String(localized: "Play with your journeys, safely"),
            patchVersion: "1.10.6",
            items: [
                WhatsNewItem(
                    icon: "puzzlepiece.extension.fill",
                    title: String(localized: "Five polished travel games"),
                    detail: String(localized: "Choose Easy, Medium, or Hard in every game, with a remembered difficulty and fair score multiplier. Pin the Photo gains a zoomable, pannable, landscape-ready result map with scoring rings; trip ordering gains larger photos and clear position results; and trivia clues read more naturally.")
                ),
                WhatsNewItem(
                    icon: "map.fill",
                    title: String(localized: "Country and City Guessing"),
                    detail: String(localized: "After recognizing a country outline, find the cities you actually marked among believable choices. Outlines now fill their card, microstates stay visible, and harder rounds can rotate the country. Travel Games also show each record and include a direct suggestion button.")
                ),
                WhatsNewItem(
                    icon: "person.crop.circle.badge.checkmark",
                    title: String(localized: "Made for maps without photos, too"),
                    detail: String(localized: "Travel Games, memories, data maps, trips, and photo-powered features handle a manually built map gracefully. Missing photos show a clear loading or unavailable state, while Country and City Guessing and optional Wikipedia Trivia work entirely from places you marked.")
                ),
                WhatsNewItem(
                    icon: "arrow.clockwise.icloud",
                    title: String(localized: "Feedback that survives weak connections"),
                    detail: String(localized: "Long feedback reports now show progress for every phase, retry each failed component up to three times, and resume after a relaunch without sending finished attachments again.")
                ),
                WhatsNewItem(
                    icon: "person.2.fill",
                    title: String(localized: "Calmer Friends updates"),
                    detail: String(localized: "Friends activity stays in a stable order instead of shifting while it refreshes. The Friends tab now shows the number of newly visited places since you last opened it, independent of notification settings.")
                ),
                WhatsNewItem(
                    icon: "circle.lefthalf.filled",
                    title: String(localized: "Clearer controls and first steps"),
                    detail: String(localized: "Buttons use a neutral adaptive treatment across light and dark appearances. An empty Atlas highlights Start your map, Stargazing has a visible achievement symbol, and iCloud verification no longer relies on unsupported record queries.")
                ),
                WhatsNewItem(
                    icon: "checkmark.shield.fill",
                    title: String(localized: "Safer place data and imports"),
                    detail: String(localized: "Been imports recognize more city and region names without rewriting existing rows. Mapsake reads legacy place identifiers safely, and a backup-protected duplicate review combines only compatible copies you explicitly approve.")
                ),
                WhatsNewItem(
                    icon: "calendar.badge.plus",
                    title: String(localized: "Add dates while drawing"),
                    detail: String(localized: "Apply one travel date range to the places you checked. Existing dates stay untouched unless you explicitly choose to replace them, and automatically added ancestors remain undated.")
                ),
                WhatsNewItem(
                    icon: "arrow.triangle.2.circlepath.icloud",
                    title: String(localized: "Safer iCloud recovery"),
                    detail: String(localized: "Known temporary export failures get two bounded, configuration-only retry attempts before Mapsake asks for attention. Manual and imported places are verified individually and are never edited to force a sync.")
                ),
                WhatsNewItem(
                    icon: "passport.fill",
                    title: String(localized: "Stamp scans avoid risky guesses"),
                    detail: String(localized: "Faded and ambiguous passport stamps now wait for your confirmation instead of automatically choosing a country from a weak airport-code match.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.06",
            headline: String(localized: "Small details, smoother journeys"),
            patchVersion: "1.10.5",
            items: [
                WhatsNewItem(
                    icon: "calendar.badge.clock",
                    title: String(localized: "Clearer On This Day settings"),
                    detail: String(localized: "The On This Day notification switch now comes first, with the option to exclude places marked as Lived directly below it.")
                ),
                WhatsNewItem(
                    icon: "doc.text.magnifyingglass",
                    title: String(localized: "Been joins supported apps"),
                    detail: String(localized: "Choose Been from the supported travel apps, follow the export steps, and open its text file directly. Mapsake preserves visited and wish-list countries, regions, dated city trips, and transport notes for review before adding anything.")
                ),
                WhatsNewItem(
                    icon: "calendar.badge.checkmark",
                    title: String(localized: "Manual trips keep their context"),
                    detail: String(localized: "All place levels now includes the country and region around manually dated cities, and choosing a historical Start date opens End on that same date. Your stored ancestor places remain unchanged.")
                ),
                WhatsNewItem(
                    icon: "character.book.closed.fill",
                    title: String(localized: "German regions read naturally"),
                    detail: String(localized: "German state names now appear consistently in your language throughout place lists and details, without rewriting the names stored in your map or backups.")
                ),
                WhatsNewItem(
                    icon: "arrow.triangle.2.circlepath.icloud",
                    title: String(localized: "iCloud retries transient errors quietly"),
                    detail: String(localized: "Mapsake now gives CloudKit a short automatic retry window before showing a sync warning. Persistent failures still appear, and your on-device places are never changed by the check.")
                )
            ]
        ),
        WhatsNewRelease(
            id: "2028.05",
            headline: String(localized: "Draw the journeys that matter"),
            patchVersion: "1.10.4",
            items: [
                WhatsNewItem(
                    icon: "point.bottomleft.forward.to.point.topright.scurvepath",
                    title: String(localized: "Draw an area or a route"),
                    detail: String(localized: "Trace a route freely or build one from connected, draggable waypoints. Mapsake finds the largest cities along the path for you to review before anything is added.")
                ),
                WhatsNewItem(
                    icon: "person.3.fill",
                    title: String(localized: "Choose which cities count"),
                    detail: String(localized: "Set a minimum city population for areas and routes, plus the distance around a route. Your choices are remembered only on this device.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.04",
            headline: String(localized: "More precise maps, richer country stories"),
            patchVersion: "1.10.3",
            items: [
                WhatsNewItem(
                    icon: "hand.draw.fill",
                    title: String(localized: "Draw with greater precision"),
                    detail: String(localized: "Draw in landscape, pinch or pan with two fingers, and circle multiple areas before reviewing one combined selection. Long-press Record in Atlas to begin.")
                ),
                WhatsNewItem(
                    icon: "chart.bar.xaxis",
                    title: String(localized: "Optional country economy insights"),
                    detail: String(localized: "Choose Wikipedia and OEC independently. Country stories can show chief exports and imports, goods-trade balance, and economic complexity only when you open them.")
                ),
                WhatsNewItem(
                    icon: "house.fill",
                    title: String(localized: "Focus On This Day on trips"),
                    detail: String(localized: "Optionally hide dates whose only marked places are Lived. Mixed dates keep their Visited places, and your saved places are never changed.")
                )
            ]
        ),
        WhatsNewRelease(
            id: "2028.03",
            headline: String(localized: "Safer data, more reliable journeys"),
            patchVersion: "1.10.3",
            items: [
                WhatsNewItem(
                    icon: "checkmark.shield.fill",
                    title: String(localized: "Your details stay yours"),
                    detail: String(localized: "Reading, syncing, and restoring your map no longer merges or rewrites separate place records. Backup conflicts are recovered without replacing your local notes or dates.")
                ),
                WhatsNewItem(
                    icon: "arrow.clockwise.icloud.fill",
                    title: String(localized: "A real iCloud retry"),
                    detail: String(localized: "Check Again now safely exercises iCloud and verifies pending manual places without changing them. CloudKit partial failures are explained correctly.")
                ),
                WhatsNewItem(
                    icon: "map.fill",
                    title: String(localized: "Trips match the places you remember"),
                    detail: String(localized: "Duplicate trips are hidden without deleting data, country-only visits appear correctly, and removing a stop keeps the place unless you explicitly delete it.")
                ),
                WhatsNewItem(
                    icon: "pencil.and.outline",
                    title: String(localized: "Draw places to add"),
                    detail: String(localized: "Circle an area, review its countries and cities, and add your checked selection in one step. Nearby city choices are broader and searchable.")
                ),
                WhatsNewItem(
                    icon: "photo.fill",
                    title: String(localized: "Zoom into photo details"),
                    detail: String(localized: "Pinch, pan, double-tap, or use accessible zoom controls while viewing photos, without accidentally paging away.")
                )
            ]
        ),
        WhatsNewRelease(
            id: "2028.02",
            headline: String(localized: "More control, fewer lost imports"),
            patchVersion: "1.10.2",
            items: [
                WhatsNewItem(
                    icon: "calendar.badge.clock",
                    title: String(localized: "On This Day, on your schedule"),
                    detail: String(localized: "Choose whether On This Day sends reminders, the time they arrive, and which days of the week are included.")
                ),
                WhatsNewItem(
                    icon: "arrow.clockwise.icloud",
                    title: String(localized: "Long imports pick up where they left off"),
                    detail: String(localized: "Mapsake checkpoints large Photos and Immich scans as they run. If the app closes, you can continue the saved mapping progress when you return.")
                ),
                WhatsNewItem(
                    icon: "hand.draw",
                    title: String(localized: "A smoother movable import"),
                    detail: String(localized: "The minimized mapping bubble now follows your finger while you drag it, making it easier to move out of the way.")
                ),
                WhatsNewItem(
                    icon: "photo.badge.minus",
                    title: String(localized: "Manage inaccessible photos"),
                    detail: String(localized: "Review photo records Mapsake can no longer access and permanently remove their cached data without changing Apple Photos.")
                ),
                WhatsNewItem(
                    icon: "eye.slash",
                    title: String(localized: "Hide a trip or remove its places"),
                    detail: String(localized: "Hide a trip from Travel History without losing its map data, restore it later, or explicitly remove a trip's places and visit history.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2028.01",
            headline: String(localized: "Smarter imports and more reliable trips"),
            patchVersion: "1.10.1",
            items: [
                WhatsNewItem(
                    icon: "doc.text.magnifyingglass",
                    title: String(localized: "Powerful, flexible imports"),
                    detail: String(localized: "Import multiple CSV, JSON, Excel, or HTML files and web URLs together. Create reusable templates or generate one from a sample, then validate, preview, and review everything before adding places.")
                ),
                WhatsNewItem(
                    icon: "magnifyingglass",
                    title: String(localized: "Search places and trips"),
                    detail: String(localized: "Search the Atlas for cities, streets, addresses, and hotels, or find trips by name, location, year, or date.")
                ),
                WhatsNewItem(
                    icon: "square.3.layers.3d",
                    title: String(localized: "More ways to explore"),
                    detail: String(localized: "Toggle political boundaries, choose which data powers your insights, and enjoy clearer Atlas controls.")
                ),
                WhatsNewItem(
                    icon: "calendar.badge.checkmark",
                    title: String(localized: "Trips that match your journeys"),
                    detail: String(localized: "Repeat visits to the same place now remain separate, while overlapping country, region, and city photo data no longer creates duplicate stops.")
                ),
                WhatsNewItem(
                    icon: "checkmark.icloud.fill",
                    title: String(localized: "Safer photo travel syncing"),
                    detail: String(localized: "On devices using iCloud, a local photo scan now preserves travel history and newer visit details synced from your other devices.")
                ),
                WhatsNewItem(
                    icon: "iphone.gen3",
                    title: String(localized: "Device-specific imports"),
                    detail: String(localized: "Photo, Immich, and Nomads automation stays on the device where you enabled it instead of changing settings on your other devices.")
                ),
                WhatsNewItem(
                    icon: "rectangle.stack.badge.person.crop",
                    title: String(localized: "Choose which photo albums to map"),
                    detail: String(localized: "Import your entire Apple Photos library or select specific albums. The same device-only selection powers manual imports and automatic updates.")
                ),
                WhatsNewItem(
                    icon: "camera.metering.center.weighted",
                    title: String(localized: "More reliable photo details"),
                    detail: String(localized: "Optionally fill in missing camera names from iCloud, while photos removed from this device's limited-library access are hidden without erasing your trips.")
                ),
                WhatsNewItem(
                    icon: "point.bottomleft.forward.to.point.topright.scurvepath",
                    title: String(localized: "Clearer trip stories"),
                    detail: String(localized: "Trips keep their full date range, choose a meaningful primary destination, and let you expand compact cards to see every stop.")
                ),
                WhatsNewItem(
                    icon: "crop",
                    title: String(localized: "Frame your Trip Capsules"),
                    detail: String(localized: "Drag, zoom, rotate, and straighten a Trip Capsule cover to find the right composition. Your framing syncs with the trip across devices.")
                ),
                WhatsNewItem(
                    icon: "exclamationmark.icloud.fill",
                    title: String(localized: "Know when iCloud needs attention"),
                    detail: String(localized: "Mapsake now explains when iCloud is unavailable, shows the affected account and store state, and guides you toward the right settings or diagnostics.")
                ),
                WhatsNewItem(
                    icon: "building.columns.fill",
                    title: String(localized: "Vatican City where it belongs"),
                    detail: String(localized: "Photos and Atlas selections inside Vatican City now stay attributed to Vatican City instead of nearby Italy.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2027.12",
            headline: String(localized: "Smarter imports and a more powerful Atlas"),
            patchVersion: "1.10.0",
            items: [
                WhatsNewItem(
                    icon: "doc.text.magnifyingglass",
                    title: String(localized: "Powerful, flexible imports"),
                    detail: String(localized: "Import multiple CSV, JSON, Excel, or HTML files and web URLs together. Create reusable templates or generate one from a sample, then validate, preview, and review everything before adding places.")
                ),
                WhatsNewItem(
                    icon: "magnifyingglass",
                    title: String(localized: "Search places and trips"),
                    detail: String(localized: "Search the Atlas for cities, streets, addresses, and hotels, or find trips by name, location, year, or date.")
                ),
                WhatsNewItem(
                    icon: "square.3.layers.3d",
                    title: String(localized: "More ways to explore"),
                    detail: String(localized: "Toggle political boundaries, choose which data powers your insights, and enjoy clearer Atlas controls.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2027.11",
            headline: String(localized: "Smarter multi-source imports"),
            items: [
                WhatsNewItem(
                    icon: "doc.text.magnifyingglass",
                    title: String(localized: "A template for every source"),
                    detail: String(localized: "Mapsake detects each file type and suggests its standard template, or the custom template you used most recently for that format. You can change the template for each source independently.")
                ),
                WhatsNewItem(
                    icon: "plus.circle",
                    title: String(localized: "Faster source entry"),
                    detail: String(localized: "Add files or web addresses directly from the source list, then manage all of your import templates from the same screen.")
                ),
                WhatsNewItem(
                    icon: "wand.and.stars",
                    title: String(localized: "Generate templates from samples"),
                    detail: String(localized: "Choose a file or web URL and Mapsake will detect its format and prefill a validated template with matching field mappings.")
                ),
                WhatsNewItem(
                    icon: "calendar.badge.clock",
                    title: String(localized: "Smarter date and time detection"),
                    detail: String(localized: "Generated templates recognize common date, time, timestamp, spreadsheet, and API formats automatically.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2027.10",
            headline: String(localized: "Imports that fit your data"),
            items: [
                WhatsNewItem(
                    icon: "doc.text.magnifyingglass",
                    title: String(localized: "Reusable import templates"),
                    detail: String(localized: "Create, edit, and reuse templates for CSV, JSON, Excel, and HTML. Mapsake can build a template from a local file or web URL, compare the schema, and show sample rows in a dry import before anything is added.")
                ),
                WhatsNewItem(
                    icon: "square.stack.3d.up",
                    title: String(localized: "Import several sources together"),
                    detail: String(localized: "Select multiple files, add multiple web addresses, or mix both. Mapsake combines every source into one review before adding anything.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2027.09",
            headline: String(localized: "Search, import, and explore"),
            items: [
                WhatsNewItem(
                    icon: "magnifyingglass",
                    title: String(localized: "Search while adding places"),
                    detail: String(localized: "Search the Atlas for cities, streets, addresses, and hotels, then add a result directly to your map.")
                ),
                WhatsNewItem(
                    icon: "square.3.layers.3d",
                    title: String(localized: "Political boundaries"),
                    detail: String(localized: "On the 2D map, turn emphasized country borders on or off without changing map modes.")
                ),
                WhatsNewItem(
                    icon: "slider.horizontal.3",
                    title: String(localized: "Choose what powers your insights"),
                    detail: String(localized: "In Settings, choose whether Maplight and Body Clock use photos, added places, or both. Dated places contribute to time-zone history without requiring photos.")
                ),
                WhatsNewItem(
                    icon: "location.fill",
                    title: String(localized: "Import without GPS coordinates"),
                    detail: String(localized: "Import JSON, CSV, Excel, or HTML from Record. Built-in examples show the expected columns and dates, and Mapsake finds matching coordinates offline.")
                ),
                WhatsNewItem(
                    icon: "magnifyingglass",
                    title: String(localized: "Search your trips"),
                    detail: String(localized: "Find a trip by its name, place, year, or date from Passport.")
                ),
                WhatsNewItem(
                    icon: "hand.draw",
                    title: String(localized: "Clearer Atlas controls"),
                    detail: String(localized: "A new swipe hint makes Maplight, photos, recency, and time spent easier to discover.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2027.08",
            headline: String(localized: "Easier trip building"),
            items: [
                WhatsNewItem(
                    icon: "flag.fill",
                    title: String(localized: "Flags for every trip stop"),
                    detail: String(localized: "Trip stops now pair each city with its current country flag and country name, making multi-country journeys easier to scan.")
                ),
                WhatsNewItem(
                    icon: "mappin.and.ellipse",
                    title: String(localized: "Pick places on the Atlas"),
                    detail: String(localized: "Choose Add on the Atlas, zoom to a city or town, and tap the map to add it without searching.")
                ),
                WhatsNewItem(
                    icon: "text.aligncenter",
                    title: String(localized: "Consistent tab titles"),
                    detail: String(localized: "Passport, Friends, and Profile now use centered titles aligned with their toolbar buttons.")
                ),
                WhatsNewItem(
                    icon: "point.3.connected.trianglepath.dotted",
                    title: String(localized: "Add several places at once"),
                    detail: String(localized: "Add stays active after you finish adding a place. If a map tap could mean more than one nearby city, you can choose the one you meant.")
                ),
                WhatsNewItem(
                    icon: "sparkles",
                    title: String(localized: "A smoother start"),
                    detail: String(localized: "The launch animation now stays smooth while the live Atlas prepares behind it.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2027.07",
            headline: String(localized: "A more detailed Atlas"),
            items: [
                WhatsNewItem(
                    icon: "square.3.layers.3d",
                    title: String(localized: "Choose your view"),
                    detail: String(localized: "Switch between Countries, Regions, and Cities to explore your travels at the right level of detail.")
                ),
                WhatsNewItem(
                    icon: "building.2.fill",
                    title: String(localized: "Cities on the Atlas"),
                    detail: String(localized: "Manually added, imported, and photo-derived cities now appear as clustered markers. Tap a city to open its story.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2027.06",
            headline: String(localized: "Better iCloud troubleshooting"),
            items: [
                WhatsNewItem(
                    icon: "icloud",
                    title: String(localized: "Include iCloud diagnostics"),
                    detail: String(localized: "You can now add complete iCloud sync diagnostics to any feedback report with one checkbox.")
                ),
                WhatsNewItem(
                    icon: "arrow.triangle.2.circlepath.icloud",
                    title: String(localized: "More complete iCloud sync"),
                    detail: String(localized: "Mapsake now refreshes after iCloud imports and recovers manual places stranded by an earlier sync failure.")
                ),
                WhatsNewItem(
                    icon: "checkmark.icloud.fill",
                    title: String(localized: "Your organization syncs too"),
                    detail: String(localized: "Trips, exclusions, Photo Explorer notes, favorites and searches, and app settings now follow you between devices without uploading your photos.")
                ),
                WhatsNewItem(
                    icon: "light.beacon.max.fill",
                    title: String(localized: "Maplight"),
                    detail: String(localized: "Your photo history now lights up a private world map with permanent discoveries, estimated land coverage, yearly playback, achievements, cards, and a shareable reel.")
                ),
                WhatsNewItem(
                    icon: "rosette",
                    title: String(localized: "40 new achievements"),
                    detail: String(localized: "Discover new geographic, photo, and history milestones across South America, the Gulf and Caribbean, Africa, the Middle East, and Oceania.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2027.05",
            headline: String(localized: "Reliable iCloud sync"),
            items: [
                WhatsNewItem(
                    icon: "exclamationmark.icloud.fill",
                    title: String(localized: "Sync problems are visible"),
                    detail: String(localized: "Manage Data now warns you when a recent iCloud import or export fails instead of showing a healthy status.")
                ),
                WhatsNewItem(
                    icon: "person.crop.circle.badge.checkmark",
                    title: String(localized: "One profile on every device"),
                    detail: String(localized: "Your name, photo, home, and sharing identity now resolve to the same synced profile on iPhone, iPad, and Mac.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2027.04",
            headline: String(localized: "Your travels, organized"),
            items: [
                WhatsNewItem(
                    icon: "photo.stack.fill",
                    title: String(localized: "A faster first map"),
                    detail: String(localized: "New users can build a private travel map from Photos with one clear step, while every other import remains close at hand.")
                ),
                WhatsNewItem(
                    icon: "calendar.badge.clock",
                    title: String(localized: "Atlas Digest"),
                    detail: String(localized: "Choose important discoveries, a weekly travel-memory roundup, daily On This Day reminders, or no notifications at all.")
                ),
                WhatsNewItem(
                    icon: "airplane",
                    title: String(localized: "Trips and Trip Capsules"),
                    detail: String(localized: "Turn your timeline into editable trips with names, notes, dates, cover photos, split and merge controls, and shareable Trip Capsules.")
                ),
                WhatsNewItem(
                    icon: "checkmark.icloud.fill",
                    title: String(localized: "Clearer iCloud sync"),
                    detail: String(localized: "Manage Data now shows whether iCloud sync is enabled and explains which data stays on each device.")
                ),
                WhatsNewItem(
                    icon: "stethoscope",
                    title: String(localized: "Better iCloud troubleshooting"),
                    detail: String(localized: "A dedicated iCloud Sync feedback option can collect the sync events, errors, device state, network details, and local records needed to diagnose a problem in one report.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2027.03",
            headline: String(localized: "Share your map and keep exploring"),
            items: [
                WhatsNewItem(
                    icon: "qrcode",
                    title: String(localized: "Sharing that travels farther"),
                    detail: String(localized: "Passport cards now include a scannable Mapsake code, and globe and Rewind videos finish with a clear download card.")
                ),
                WhatsNewItem(
                    icon: "square.grid.2x2",
                    title: String(localized: "The next step after import"),
                    detail: String(localized: "After Mapsake fills your map, you can add a widget or invite a friend right from the celebration.")
                ),
                WhatsNewItem(
                    icon: "newspaper.fill",
                    title: String(localized: "Mapsake Journal"),
                    detail: String(localized: "Open the Mapsake Journal from About to read product updates, feature stories, and developer notes.")
                ),
                WhatsNewItem(
                    icon: "person.crop.circle.badge.plus",
                    title: String(localized: "Follow Mapsake"),
                    detail: String(localized: "Follow Mapsake on Instagram, Facebook, and X from About. Installed social apps open directly when available.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2027.02",
            headline: String(localized: "Your photos, organized"),
            items: [
                WhatsNewItem(
                    icon: "speedometer",
                    title: String(localized: "Faster photo scanning and imports"),
                    detail: String(localized: "Finding the nearest city for each photo is dramatically faster, so rebuilding your map, importing trips, and discovering constellations all finish sooner, especially with very large photo libraries.")
                ),
                WhatsNewItem(
                    icon: "checkmark.circle",
                    title: String(localized: "Accurate maps when sources change"),
                    detail: String(localized: "Exempted or deleted photos now disappear from your map, photo stats, memories, and constellations. Photos, Immich, and Nomads refreshes also remove places and media that are no longer in those sources.")
                ),
                WhatsNewItem(
                    icon: "photo.stack.fill",
                    title: String(localized: "Photo Explorer"),
                    detail: String(localized: "Search your mapped photos by place, note, camera, year, source, elevation, speed, screenshots, and edits, including custom elevation and speed ranges. After its first private organization, Photo Explorer opens much faster, even with very large libraries.")
                ),
                WhatsNewItem(
                    icon: "star.fill",
                    title: String(localized: "Favorite photos and private notes"),
                    detail: String(localized: "Feature your favorite photos for a city, region, airport, or country so they appear first. Add searchable notes to individual photos and to the places in your story.")
                ),
                WhatsNewItem(
                    icon: "sparkles.rectangle.stack.fill",
                    title: String(localized: "A smarter Photo Explorer"),
                    detail: String(localized: "Search in everyday language, browse automatic trip and place collections, search an area on the map, save searches, revisit history, compare photos, follow a travel timeline, repair missing locations with confirmation, and organize photos with private tags, ratings, and color labels.")
                ),
                WhatsNewItem(
                    icon: "text.badge.checkmark",
                    title: String(localized: "Smarter, typo-tolerant photo search"),
                    detail: String(localized: "Photo Explorer now catches misspellings and related words. On supported devices, private on-device intelligence also understands more flexible searches without sending your query or photo details anywhere.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2027.01",
            headline: String(localized: "Faster under the hood"),
            items: [
                WhatsNewItem(
                    icon: "speedometer",
                    title: String(localized: "Faster photo scanning and imports"),
                    detail: String(localized: "Finding the nearest city for each photo is dramatically faster, so rebuilding your map, importing trips, and discovering constellations all finish sooner, especially with very large photo libraries.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2026.12",
            headline: String(localized: "Your memories, connected"),
            items: [
                WhatsNewItem(
                    icon: "sparkles",
                    title: String(localized: "Constellations"),
                    detail: String(localized: "Mapsake privately studies the photos on your map and discovers connections between distant places: the doorways, coastlines, light, and seasons you keep returning to. Watch your constellation form live, then explore the sky it leaves behind. Everything happens on your device.")
                ),
                WhatsNewItem(
                    icon: "speedometer",
                    title: String(localized: "A faster, lighter Mapsake"),
                    detail: String(localized: "Rebuilding your map from photos is now many times faster, even for very large libraries, and the app uses far less memory as you move between tabs.")
                ),
                WhatsNewItem(
                    icon: "mappin.and.ellipse",
                    title: String(localized: "Sharper city regions"),
                    detail: String(localized: "Photos taken in capital city regions like Berlin, Seoul, and Kyiv now always count toward the city itself instead of sometimes landing in the surrounding region.")
                ),
                WhatsNewItem(
                    icon: "play.circle",
                    title: String(localized: "Match-cut cinema"),
                    detail: String(localized: "Tap Play on any connection to watch its photos dissolve into each other full screen, one place into another, focused on what you photographed.")
                ),
                WhatsNewItem(
                    icon: "square.and.arrow.up",
                    title: String(localized: "Share your sky"),
                    detail: String(localized: "Share a star chart of your constellations or a single connection with its photo pair, and create a rotating constellation video for stories.")
                ),
                WhatsNewItem(
                    icon: "wallet.pass",
                    title: String(localized: "Constellations everywhere"),
                    detail: String(localized: "Two new passport cards, constellation moments in the Ambient Atlas, and a gentle notification when a new connection forms in the background.")
                ),
                WhatsNewItem(
                    icon: "gearshape",
                    title: String(localized: "A tidier Settings"),
                    detail: String(localized: "Settings is now a short list of clear groups: Appearance, Map & Globe, Features, your data, support, and About. Everything is still there, one tap down.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2026.11",
            headline: String(localized: "Your map, around the clock"),
            items: [
                WhatsNewItem(
                    icon: "airplane.circle",
                    title: String(localized: "Body Clock"),
                    detail: String(localized: "The jet-lag ledger of your life: hours of jet lag, time zones crossed, your longest day, and the hour bands of Earth you've stood in. Three new passport cards.")
                ),
                WhatsNewItem(
                    icon: "sparkles.tv",
                    title: String(localized: "Ambient Atlas"),
                    detail: String(localized: "Your world as living artwork: the glowing globe drifts while memories, stats, and places fade through, with a clock. The view rotates between your lenses and data heatmaps. In Settings on iPhone, iPad, and Mac, and a new tab on Apple TV.")
                ),
                WhatsNewItem(
                    icon: "wand.and.stars",
                    title: String(localized: "Polish everywhere"),
                    detail: String(localized: "Smoother animations, light mode fixes, snappier screens, tidier iPad and Mac layouts, fuller localization, and clear confirmations before anything is deleted.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2026.10",
            headline: String(localized: "Meet your Travel DNA"),
            items: [
                WhatsNewItem(
                    icon: "waveform.path.ecg",
                    title: String(localized: "Travel DNA"),
                    detail: String(localized: "Your places become a travel personality: six traits, a named archetype, and a helix that is yours alone. Find it on your Profile and share it as a card.")
                ),
                WhatsNewItem(
                    icon: "memories",
                    title: String(localized: "Rewind"),
                    detail: String(localized: "Watch your map draw itself in the order it grew, scrub through the years, and share it as a video.")
                ),
                WhatsNewItem(
                    icon: "photo.on.rectangle.angled",
                    title: String(localized: "Then & Now"),
                    detail: String(localized: "Your library holds pairs of photos taken in the same spot, years apart. Mapsake finds them and puts them side by side.")
                ),
                WhatsNewItem(
                    icon: "sparkles",
                    title: String(localized: "Almost There"),
                    detail: String(localized: "See which countries would unlock the most: the achievements they complete and the continents they finish.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2026.09",
            headline: String(localized: "Fixes and refinements"),
            items: [
                WhatsNewItem(
                    icon: "checkmark.circle",
                    title: String(localized: "A clearer Photos import"),
                    detail: String(localized: "When you import from Photos and every located photo is already on your map, you now see a friendly \"you're all caught up\" instead of a confusing \"no located places.\" There's a Re-scan all photos button right there if you want to rebuild your map from scratch.")
                ),
                WhatsNewItem(
                    icon: "person.2",
                    title: String(localized: "Friends diagnostics in feedback"),
                    detail: String(localized: "When you send feedback, you can now include friends diagnostics: your sharing state and a live check of whether your map and your friends' maps are reachable, so problems like a friend not seeing your map are much easier to solve. Place names are included, but never your photos.")
                ),
                WhatsNewItem(
                    icon: "macwindow",
                    title: String(localized: "Fixes for the Mac app"),
                    detail: String(localized: "Two Mac fixes: opening a country or place from the map now has a close button, so the details window no longer gets stuck, and online extras (Wikipedia place info, plus importing from Immich, Nomad List, Skratch, and Google Drive) now load instead of being blocked. Thanks to everyone who wrote in.")
                ),
                WhatsNewItem(
                    icon: "airplane",
                    title: String(localized: "All airports now show"),
                    detail: String(localized: "The airport list for large countries (like the United States) used to stop partway through the alphabet. Now every airport appears, so you can find and mark the one you need.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2026.08",
            headline: String(localized: "Your passport stamps, beautifully kept"),
            items: [
                WhatsNewItem(
                    icon: "doc.viewfinder",
                    title: String(localized: "Scan your passport stamps"),
                    detail: String(localized: "Photograph a stamp in your passport and we'll suggest the country, the date, and even the airport you arrived at. Add the point of entry, note whether you were arriving or departing, and keep each stamp in a passport book. You can also scan your passport's photo page to set up a book in seconds. Your photos always stay in your own library; we only link to them.")
                ),
                WhatsNewItem(
                    icon: "rectangle.stack.fill",
                    title: String(localized: "Your stamp collection, beautifully organized"),
                    detail: String(localized: "Open Stamps from your Profile or Passport to see every stamp grouped by continent and country, as a playful stack of cards for each place that fans open when you tap it. Share a gorgeous card for a whole continent or a single country, and blur out anything private with a censor brush before you do.")
                ),
                WhatsNewItem(
                    icon: "mappin.and.ellipse",
                    title: String(localized: "Even more places on your map"),
                    detail: String(localized: "We added hundreds of thousands more towns and villages, so even small border towns and out of the way places are found and added to your travels.")
                ),
                WhatsNewItem(
                    icon: "scope",
                    title: String(localized: "Sharper region highlighting"),
                    detail: String(localized: "Regions now light up wherever you actually took photos, not just near the biggest city, so a capital or a border district you visited shows up correctly. In Settings, under Advanced, a new \"Re-scan places from photos\" refreshes your whole map against the latest maps and shows you exactly what changed.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2026.07",
            headline: String(localized: "Sharing, rarity, and a fresh new look"),
            items: [
                WhatsNewItem(
                    icon: "link",
                    title: String(localized: "Share your map with anyone"),
                    detail: String(localized: "Publish a private web link to your map that anyone can open in a browser, no app needed. Choose what shows (globe, 2D map, passport, achievements), pick your own custom link, add a password or an end date, and switch it off whenever you like. It stays off until you turn it on, and your photos never leave your device.")
                ),
                WhatsNewItem(
                    icon: "sparkles",
                    title: String(localized: "See how rare your travels are"),
                    detail: String(localized: "Your Passport now shows how off the beaten path you are. Countries are worth more points the fewer tourists they get, from Common up to Legendary, with your rarest places highlighted and the full list ranked by rarity.")
                ),
                WhatsNewItem(
                    icon: "paintpalette.fill",
                    title: String(localized: "Make the globe your own"),
                    detail: String(localized: "Give the globe, passport, and place stories a fresh look with new styles like Night Lights, Terrain, Blueprint, Parchment, and Vaporwave. Mix your own colors, pick a one-tap color palette, and adjust the glow, all from the Theme button on your passport globe.")
                ),
                WhatsNewItem(
                    icon: "person.2.circle.fill",
                    title: String(localized: "Friends, made friendlier"),
                    detail: String(localized: "Your friends now appear as circles at the top of the Friends tab, so you can open anyone's map in a tap. When you invite someone, choose how long the link stays valid (30 minutes to a year), see how you'll appear to them, and rest easy that your photos stay on your device. Opening a friend always loads their map now.")
                ),
                WhatsNewItem(
                    icon: "calendar",
                    title: String(localized: "On This Day memories"),
                    detail: String(localized: "A new On This Day on your Profile brings back the places and photos from this day in past years. Swipe between days, open one for its gallery, and turn on a gentle daily reminder.")
                ),
                WhatsNewItem(
                    icon: "mappin.and.ellipse",
                    title: String(localized: "More accurate maps"),
                    detail: String(localized: "Photos taken near a border now land in the right country and state (no more a photo from Montana showing up in North Dakota). States and regions fill the correct area, and every place reliably shows the photos behind it. Re-scan your photos to refresh anything that was off.")
                ),
                WhatsNewItem(
                    icon: "square.grid.2x2.fill",
                    title: String(localized: "Explore your places in more detail"),
                    detail: String(localized: "Tap any tile on your Profile (countries, regions, cities, airports) to see the full list, and open any place to browse its photos, your visits day by day, and the cities and airports inside a country.")
                ),
                WhatsNewItem(
                    icon: "slider.horizontal.3",
                    title: String(localized: "Tidy up your map"),
                    detail: String(localized: "You decide what counts: exempt a stray photo so a place you only passed near drops off, removed places now stay removed for good, and adding places by hand ends with a clear Done.")
                ),
            ]
        ),
        WhatsNewRelease(
            id: "2026.06",
            headline: String(localized: "Under the hood"),
            items: [
                WhatsNewItem(
                    icon: "airplane",
                    title: String(localized: "Import from ForeFlight"),
                    detail: String(localized: "Pilots can now import their ForeFlight logbook: every airport in your flights is added to your map, in Record under Import.")
                ),
                WhatsNewItem(
                    icon: "bolt.fill",
                    title: String(localized: "Smoother maps"),
                    detail: String(localized: "The Atlas recolors your marked places far more efficiently, the passport globe appears without a pause, and the globe spins at a steady speed, so the whole app feels faster.")
                ),
                WhatsNewItem(
                    icon: "speedometer",
                    title: String(localized: "Performance diagnostics"),
                    detail: String(localized: "A live performance readout in Settings under Advanced, plus richer performance data when you include logs with feedback, so slowdowns are easier to track down and fix.")
                ),
                WhatsNewItem(
                    icon: "map",
                    title: String(localized: "Country diagnostics in feedback"),
                    detail: String(localized: "When you send feedback, you can now include country diagnostics: a per-country look at which photos put each country on your map, using only their location and never the photos themselves, so questions like why a country is or isn't showing are much easier to solve.")
                ),
            ]
        ),
    ]

    static var latest: WhatsNewRelease? {
        guard let first = releases.first else { return nil }
        guard let latestPatch = first.patchVersion,
              let minor = minorVersion(of: latestPatch) else { return first }

        let matching = releases.prefix { release in
            release.patchVersion.flatMap(minorVersion(of:)) == minor
        }
        var versions: [String] = []
        var itemsByVersion: [String: [WhatsNewItem]] = [:]
        for release in matching {
            guard let version = release.patchVersion else { continue }
            if itemsByVersion[version] == nil { versions.append(version) }
            itemsByVersion[version, default: []].append(contentsOf: release.items)
        }
        let patches = versions.map {
            WhatsNewPatchSection(version: $0, items: itemsByVersion[$0, default: []])
        }
        return WhatsNewRelease(id: minor, headline: first.headline,
                               patchVersion: latestPatch, patches: patches)
    }

    private static func minorVersion(of version: String) -> String? {
        let parts = version.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        return parts.prefix(2).joined(separator: ".")
    }

    private static let seenKey = "whatsNew.seenID"

    /// Decide whether to show the latest card, recording state so it shows at most once per
    /// release. Returns the release to present, or nil. `isFreshInstall` should be true for a
    /// brand-new user (not yet onboarded), who is baselined silently rather than shown old news.
    @MainActor
    static func releaseToShow(isFreshInstall: Bool) -> WhatsNewRelease? {
        guard let latest else { return nil }
        let d = UserDefaults.standard
        let seen = d.string(forKey: seenKey)
        if seen == latest.presentationID { return nil }   // already shown for this patch
        if seen == nil && isFreshInstall {                // genuine first run: baseline, don't show
            d.set(latest.presentationID, forKey: seenKey)
            return nil
        }
        return latest                                     // updated (or existing user gaining the feature)
    }

    /// Mark the latest release's card as seen (called when the card is dismissed).
    @MainActor
    static func markLatestSeen() {
        guard let latest else { return }
        UserDefaults.standard.set(latest.presentationID, forKey: seenKey)
    }

    /// Forget the seen state (factory reset), so the next eligible launch shows it again.
    static func reset() { UserDefaults.standard.removeObject(forKey: seenKey) }
}

/// A flashy-but-clean, themed card listing a release's changes, with one easy Close.
struct WhatsNewView: View {
    let release: WhatsNewRelease
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appear = false

    private var accent: Color { appState.accent(for: .visited) }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.09, blue: 0.16), .black],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(spacing: 14) {
                        ForEach(release.patches) { patch in
                            VStack(alignment: .leading, spacing: 12) {
                                if let version = patch.version {
                                    // Keep short release histories visible when people skip a version.
                                    if version == release.patchVersion || release.items.count <= 3 {
                                        patchHeading(version)
                                        patchRows(patch.items)
                                    } else {
                                        DisclosureGroup {
                                            patchRows(patch.items).padding(.top, 8)
                                        } label: {
                                            patchHeading(version)
                                        }
                                        .tint(.white)
                                    }
                                } else {
                                    patchRows(patch.items)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .accessibilityIdentifier("whatsNew.items")
                closeButton
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .preferredColorScheme(.dark)
        .onAppear { appear = true }
    }

    private var header: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(accent.opacity(0.18)).frame(width: 78, height: 78)
                if reduceMotion {
                    sparkles
                } else {
                    sparkles.symbolEffect(.bounce, options: .nonRepeating)
                }
            }
            .padding(.top, 44)
            Text(release.headline)
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
            Text("Here's what changed in this update.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(.bottom, 18)
    }

    private var sparkles: some View {
        Image(systemName: "sparkles")
            .font(.system(size: 36, weight: .semibold))
            .foregroundStyle(accent)
    }

    private func patchHeading(_ version: String) -> some View {
        Text(version)
            .font(.title2.bold())
            .foregroundStyle(.white)
            .accessibilityAddTraits(.isHeader)
    }

    private func patchRows(_ items: [WhatsNewItem]) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
            row(item)
                .opacity(appear ? 1 : 0)
                .offset(y: reduceMotion || appear ? 0 : 16)
                .animation(reduceMotion ? .easeIn(duration: 0.2)
                                        : .spring(duration: 0.5).delay(Double(idx) * 0.07),
                           value: appear)
        }
    }

    private func row(_ item: WhatsNewItem) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill((item.tint ?? accent).opacity(0.18))
                    .frame(width: 44, height: 44)
                Image(systemName: item.icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(item.tint ?? accent)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.headline).foregroundStyle(.white)
                Text(item.detail)
                    .font(.subheadline).foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(.white.opacity(0.06), lineWidth: 1))
    }

    private var closeButton: some View {
        Button {
            WhatsNew.markLatestSeen()
            dismiss()
        } label: {
            Text("Continue")
                .primaryCTA(fill: accent)
        }
        .buttonStyle(.pressableSoft)
        .accessibilityIdentifier("whatsNew.continue")
        .padding(.horizontal, 22)
        .padding(.bottom, 18)
    }
}
