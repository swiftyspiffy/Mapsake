//
//  ProfileView.swift
//  Mapsake
//
//  The "you" tab: your name + picture, a snapshot of your travel inventory, and
//  your achievements (a preview, with a link to the full wall). The toolbar's More
//  menu opens settings and public sharing; tap your photo/name to edit.
//

import SwiftUI
import SwiftData
import UIKit
import OSLog

struct ProfileView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(ProManager.self) private var pro
    @Environment(TravelDNAModel.self) private var dna
    @Environment(ConstellationModel.self) private var constellations
    @Environment(\.modelContext) private var context
    @State private var sheet: ProfileSheet?
    @State private var placesTarget: PlacesTarget?
    @State private var showMemories = false
    @State private var hasMemoriesToday = false
    @State private var memoriesSeen = Memories.isTodaySeen
    @State private var showStamps = false
    @State private var showParksInventory = false
    @State private var showDNA = false
    @State private var constellationSeen = ConstellationSeen.isSeen
    @State private var dnaSeen = TravelDNASeen.isSeen
    @State private var syncStatus = DataSyncStatus.shared
    /// The sharing menu glows until Public link has been opened once.
    @AppStorage("publicShareButtonSeen") private var publicShareSeen = false
    @AppStorage(SyncSettings.memoryExcludeLivedKey) private var excludeLivedMemories = false

    @State private var toolLaunch: ToolLaunch?

    enum ProfileSheet: String, Identifiable {
        case settings, edit, home, share, tools, history, movement
        var id: String { rawValue }
    }

    // Custom places are hidden from the inventory (manual gazetteer-less marks are an edge case).
    private let kinds: [PlaceKind] = [.country, .region, .city, .airport, .continent]
    private let columns = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]

    /// Which kind a tapped inventory tile browses. Continents have no dedicated browser, so they
    /// open the countries list (the closest browsable view).
    private func browseKind(_ kind: PlaceKind) -> PlaceKind { kind == .continent ? .country : kind }

    private func inventoryCount(_ kind: PlaceKind, status: TravelStatus) -> Int {
        switch kind {
        case .country:
            return appState.countedCount(marks.countryCodes(status: status))
        case .continent:
            return appState.continentCount(marks.countryCodes(status: status))
        default:
            return marks.count(kind: kind, status: status)
        }
    }

    private var featuredDestinationCount: Int {
        FeaturedDestinationInventory.count(in: marks.marks, status: appState.currentStatus)
    }

    @SceneStorage("profile.section") private var sectionAnchor: String?
    var body: some View {
        @Bindable var appState = appState
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    header
                        .tourAnchor(.profile).id("header")
                    QuickAccessView(open: openQuickAccess).id("quickAccess")
                    #if targetEnvironment(macCatalyst)
                    Button { PlatformCommand.post(.mapsakeWorkspace) } label: {
                        Label("Travel workspace", systemImage: "rectangle.split.2x1").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered)
                    #endif
                    featureGrid.id("features")
                    inventorySection.id("inventory")
                    #if os(iOS) && !APPCLIP
                    if appState.currentStatus == .lived {
                        NavigationLink { LivedCalendar() } label: {
                            Label("Lived calendar", systemImage: "calendar").frame(maxWidth: .infinity)
                        }.buttonStyle(.bordered)
                    } else if appState.currentStatus == .next {
                        NavigationLink { DestinationLists() } label: {
                            Label("Destination lists", systemImage: "list.bullet").frame(maxWidth: .infinity)
                        }.buttonStyle(.bordered)
                    }
                    #endif
                    StatisticsSection().id("statistics")
                }
                .scrollTargetLayout()
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .padding()
                // Only show "On This Day" when today actually has a memory (disabled otherwise, e.g. a
                // brand-new user); recompute after an import (markCount changes) so it can turn on.
                .task(id: "\(marks.markCount):\(excludeLivedMemories)") {
                    dna.refreshIfNeeded(marks)
                    let c = Calendar.current.dateComponents([.month, .day], from: .now)
                    let memoriesToday = !(await Memories.onThisDay(
                        month: c.month ?? 1, day: c.day ?? 1, marks: marks.marks,
                        excludeLived: excludeLivedMemories
                    )).isEmpty
                    withAnimation(.snappy) {
                        hasMemoriesToday = memoriesToday
                    }
                }
                .onAppear { memoriesSeen = Memories.isTodaySeen }
            }
            .scrollPosition(id: $sectionAnchor, anchor: .top)
            .frameContext("profile")
            .background(Theme.background)
            .navigationTitle("Profile")
            #if !os(tvOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                // Titled labels, shown as icons. If iOS folds these into its overflow menu
                // (the short closed Duo rail does), each entry keeps a readable name.
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { toolLaunch = nil; sheet = .tools } label: {
                        Label("Tools", systemImage: "wrench.and.screwdriver.fill").labelStyle(.iconOnly)
                    }
                    .accessibilityIdentifier("profile.tools")
                    Button {
                        NotificationCenter.default.post(name: .openGlobalSearch, object: nil)
                    } label: {
                        Label("Search Mapsake", systemImage: "magnifyingglass").labelStyle(.iconOnly)
                    }
                    .accessibilityIdentifier("globalSearch.open")
                    .keyboardShortcut("k", modifiers: .command)
                }
                #if targetEnvironment(macCatalyst)
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        publicLinkButton
                        settingsButton
                    } label: {
                        Image(systemName: "ellipsis")
                            .overlay(alignment: .topTrailing) {
                                if syncStatus.needsAttention {
                                    Circle()
                                        .fill(.orange)
                                        .frame(width: 8, height: 8)
                                        .overlay(Circle().stroke(Theme.background, lineWidth: 1.5))
                                        .offset(x: 3, y: -3)
                                }
                            }
                    }
                    .tint(publicShareSeen ? nil : appState.accent)
                    .shadow(color: publicShareSeen ? .clear : appState.accent.opacity(0.9),
                            radius: publicShareSeen ? 0 : 7)
                    .accessibilityLabel("More")
                    .accessibilityIdentifier("profile.more")
                    .accessibilityValue(syncStatus.needsAttention ? "iCloud sync needs attention" : "")
                }
                #else
                // The system's own More menu. On the closed iPhone Duo, iOS also folds the leading
                // items into it, so a custom ellipsis menu here showed up as "..." inside "...".
                ToolbarItemGroup(placement: .secondaryAction) {
                    publicLinkButton
                    settingsButton
                }
                #endif
            }
            .navigationDestination(isPresented: $showParksInventory) {
                FeaturedDestinationsView().environment(marks)
            }
            .navigationDestination(isPresented: $showDNA) {
                TravelDNAView()
                    .environment(appState)
                    .environment(marks)
                    .environment(dna)
            }
            .sheet(item: $placesTarget) { target in
                PlacesBrowserView(initialKind: target.kind, status: target.status)
                    .environment(appState)
                    .environment(marks)
            }
            .sheet(isPresented: $showMemories, onDismiss: { memoriesSeen = Memories.isTodaySeen }) {
                MemoriesHubView()
                    .environment(appState)
                    .environment(marks)
                    .environment(constellations)
            }
            #if !os(tvOS) && !APPCLIP
            .sheet(isPresented: $showStamps) {
                StampGalleryView().environment(appState).environment(marks)
            }
            #endif
            .sheet(item: $sheet) { which in
                switch which {
                case .settings:
                    SettingsView()
                        .environment(appState)
                        .environment(marks)
                        .environment(pro)
                        .environment(dna)
                        .environment(\.modelContext, context)
                case .edit:
                    if let profile = marks.profile {
                        ProfileEditView(profile: profile)
                            .environment(\.modelContext, context)
                    }
                case .home:
                    if let profile = marks.profile {
                        HomeLocationView(profile: profile)
                            .environment(appState)
                            .environment(\.modelContext, context)
                    }
                case .share:
                    NavigationStack {
                        PublicShareView()
                            .environment(appState)
                            .environment(marks)
                            .environment(\.modelContext, context)
                    }
                case .history:
                    NavigationStack {
                        TimelineView().toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Done") { sheet = nil } }
                        }
                    }
                case .movement:
                    MovementView()
                case .tools:
                    MapsakeToolsView(initialLaunch: toolLaunch)
                        .environment(appState)
                        .environment(marks)
                }
            }
            .onAppear { consumePendingTool() }
            .onChange(of: appState.pendingToolLaunch) { _, _ in consumePendingTool() }
        }
    }

    private var publicLinkButton: some View {
        Button {
            publicShareSeen = true
            sheet = .share
            Log.profile.info("Opened public sharing from Profile menu")
        } label: {
            Label("Public link", systemImage: "link")
        }
    }

    /// The system More button cannot carry the sync badge, so on iOS the Settings entry shows an
    /// iCloud warning symbol instead (menus drop subtitles). The Mac keeps its badged More button.
    private var settingsButton: some View {
        Button {
            sheet = .settings
            Log.profile.info("Opened settings from Profile menu, sync attention: \(syncStatus.needsAttention)")
        } label: {
            #if targetEnvironment(macCatalyst)
            Label("Settings", systemImage: "gearshape.fill")
            #else
            Label("Settings", systemImage: syncStatus.needsAttention ? "exclamationmark.icloud.fill" : "gearshape.fill")
            #endif
        }
    }

    private func openQuickAccess(_ destination: QuickAccessDestination) {
        if let tool = destination.tool { toolLaunch = ToolLaunch(tool: tool); sheet = .tools; return }
        switch destination {
        case .photos: appState.pendingNavigation = .photoExplorer
        case .history: sheet = .history
        case .stamps: showStamps = true
        case .movement: sheet = .movement
        default: break
        }
    }

    // MARK: Sections

    private var header: some View {
        ZStack(alignment: .top) {
            GeometryReader { proxy in
                profileBanner(width: proxy.size.width)
            }
            .frame(height: 286)
            VStack(spacing: 6) {
                Button { sheet = .edit } label: { avatar }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("profile.avatar")
                Text(marks.profile?.displayName ?? String(localized: "Me"))
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                Button("Edit") { sheet = .edit }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(appState.accent)
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                    .accessibilityIdentifier("profile.edit")
                Text("\(marks.marks.count) places recorded")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.82))
                    .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                if let since = profileSinceDate {
                    Text("Since \(since.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.76))
                        .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                        .accessibilityIdentifier("profile.since")
                }
                homesRow
            }
            .padding(.top, 14)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 286)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.hero")
    }

    @ViewBuilder
    private func profileBanner(width: CGFloat) -> some View {
        if let data = marks.profile?.bannerData, let image = UIImage(data: data) {
            ZStack {
                profileBannerImage(image, width: width)
                profileBannerImage(image, width: width)
                    .blur(radius: 14)
                    .mask(ProfileBannerEdgeMask())
                    .accessibilityHidden(true)
                LinearGradient(
                    colors: [.black.opacity(0.10), .black.opacity(0.40)],
                    startPoint: .top, endPoint: .bottom)
            }
                .frame(width: width, height: 286)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else {
            LinearGradient(
                colors: [Color.indigo.opacity(0.68), Color.blue.opacity(0.38), Color.cyan.opacity(0.28)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
                .frame(width: width, height: 286)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay {
                    LinearGradient(
                        colors: [.black.opacity(0.02), .black.opacity(0.24)],
                        startPoint: .top, endPoint: .bottom)
                }
        }
    }

    private func profileBannerImage(_ image: UIImage, width: CGFloat) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: width, height: 286)
            .clipped()
    }

    private func consumePendingTool() {
        guard let launch = appState.pendingToolLaunch else { return }
        appState.pendingToolLaunch = nil
        toolLaunch = launch
        sheet = .tools
    }

    private var profileSinceDate: Date? {
        ProfileSummaryProjection.earliestRecordedDate(
            marks.marks.map(ProfileRecordedPlaceInput.init))
    }

    @ViewBuilder
    private var homesRow: some View {
        let homes = ProfileHomePresentation.project(marks.profile?.allHomes ?? [])
        if homes.visible.isEmpty {
            homeCapsule(name: nil, countryISO2: nil, identifier: "profile.home")
        } else {
            HStack(spacing: 6) {
                ForEach(Array(homes.visible.enumerated()), id: \.element.id) { index, home in
                    homeCapsule(
                        name: home.name, countryISO2: home.countryISO2,
                        identifier: "profile.home.\(index)")
                }
                if homes.additionalCount > 0 {
                    Button { sheet = .home } label: {
                        Text("+\(homes.additionalCount) places")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("profile.home.more")
                }
            }
            .padding(.top, 2)
        }
    }

    private func homeCapsule(
        name: String?, countryISO2: String?, identifier: String
    ) -> some View {
        Button { sheet = .home } label: {
            HStack(spacing: 5) {
                Image(systemName: "house.fill").font(.caption2)
                if let name {
                    Text((countryISO2.map { countryFlag($0) + " " } ?? "") + name)
                        .lineLimit(1)
                } else {
                    Text("Set home location")
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.white.opacity(name == nil ? 0.78 : 1))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.pressable)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private var avatar: some View {
        if let data = marks.profile?.avatarData, let ui = UIImage(data: data) {
            Image(uiImage: ui)
                .resizable().scaledToFill()
                .frame(width: 88, height: 88)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(appState.accent.opacity(0.6), lineWidth: 2))
                .shadow(color: appState.accent.opacity(0.35), radius: 14)
        } else {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 78))
                .foregroundStyle(appState.accent)
                .shadow(color: appState.accent.opacity(0.4), radius: 16)
        }
    }

    /// A predictable 2x2 collection keeps all four destinations equal and easy to scan.
    private var featureGrid: some View {
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                featureTile(
                    icon: "clock.arrow.circlepath", title: "Memories",
                    caption: String(localized: "Calendar, moments, and motion"),
                    unread: (hasMemoriesToday && !memoriesSeen) || !constellationSeen
                ) {
                    Memories.markTodaySeen()
                    memoriesSeen = true
                    constellationSeen = true
                    ConstellationSeen.markSeen()
                    showMemories = true
                }
                .accessibilityIdentifier("profile.memories")
                dnaTile
                .accessibilityIdentifier("profile.travelDNA")
            }
            #if !os(tvOS) && !APPCLIP
            GridRow {
                featureTile(
                    icon: "seal.fill", title: "Stamps",
                    caption: String(localized: "Your collection"), unread: false
                ) { showStamps = true }
                .accessibilityIdentifier("profile.stamps")
                NavigationLink {
                    TravelGoalsView().environment(appState).environment(marks)
                } label: {
                    ProfileTileLayout {
                        Image(systemName: "target")
                            .font(.title3).foregroundStyle(.white)
                            .frame(width: 42, height: 42)
                            .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 12))
                    } content: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Goals").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            Text("Make room for what’s next").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("profile.goals")
            }
            GridRow {
                NavigationLink { RatingQueueView().environment(marks) } label: {
                    HStack {
                        Label("Rate your places", systemImage: "star")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }.padding(14).foregroundStyle(.primary)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                }.gridCellColumns(2).accessibilityIdentifier("profile.ratings")
            }
            #endif
        }
    }

    /// Compact Travel DNA entry: a mini helix thumbnail, a NEW badge until first opened, and the
    /// archetype (or forming progress) as the caption. Pushes the dedicated screen.
    private var dnaTile: some View {
        let result = dna.result
        let forming = result?.forming ?? true
        return Button {
            showDNA = true
            TravelDNASeen.markSeen()
            dnaSeen = true
        } label: {
            ProfileTileLayout {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.black.opacity(0.62))
                        .frame(width: 42, height: 42)
                    Image(systemName: "waveform.path.ecg")
                        .font(.title3).foregroundStyle(.white)
                }
            } content: {
                VStack(alignment: .leading, spacing: 2) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Travel DNA")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if !dnaSeen {
                            Text("NEW")
                                .font(.system(size: 8, weight: .bold))
                                .kerning(0.5)
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Color.white, in: Capsule())
                                .layoutPriority(1)
                        }
                    }
                    Group {
                        if forming {
                            Text("\(min(result?.visitedCountries ?? 0, 3)) of 3 countries")
                        } else if let name = result?.primary?.name {
                            Text(name)
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Travel DNA")
    }

    private func featureTile(icon: String, title: LocalizedStringKey, caption: String,
                             unread: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ProfileTileLayout {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.62))
                        .frame(width: 42, height: 42)
                    Image(systemName: icon).font(.title3).foregroundStyle(.white)
                }
                .overlay(alignment: .topTrailing) {
                    if unread { Circle().fill(Color.white).frame(width: 9, height: 9) }
                }
            } content: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(caption).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Text(title))
    }

    /// when you haven't opened today's memories yet.
    private var onThisDayCard: some View {
        Button {
            Memories.markTodaySeen(); memoriesSeen = true; showMemories = true
        } label: {
            HStack(spacing: 14) {
                calendarTile
                VStack(alignment: .leading, spacing: 2) {
                    Text("On This Day").font(.headline).foregroundStyle(.primary)
                    Text("Where you were on \(Date.now.formatted(.dateTime.month(.wide).day()))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                if !memoriesSeen {
                    Circle().fill(appState.accent).frame(width: 10, height: 10)
                }
                Image(systemName: "chevron.forward").font(.subheadline).foregroundStyle(.tertiary)
            }
            .padding()
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.pressable)
    }

    /// A little calendar tile (weekday + day number, like the Calendar app icon).
    private var calendarTile: some View {
        VStack(spacing: 0) {
            Text(Date.now.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity).padding(.vertical, 2)
                .background(appState.accent)
            Text("\(Calendar.current.component(.day, from: .now))")
                .font(.system(size: 18, weight: .bold)).foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
        }
        .frame(width: 40, height: 40)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.secondary.opacity(0.2)))
    }

    private var inventorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Inventory").font(.headline)
                Spacer(minLength: 0)
                ForEach(TravelStatus.allCases) { status in
                    HStack(spacing: 4) {
                        Circle().fill(appState.accent(for: status)).frame(width: 6, height: 6)
                        Text(status.localizedTitle).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
            }
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(kinds) { kind in
                    InventoryTripleCell(title: kind.pluralTitle, icon: kind.systemImage, identifier: "profile.inventory.\(kind.rawValue)",
                        counts: TravelStatus.allCases.map { inventoryCount(kind, status: $0) }) { status in
                            placesTarget = PlacesTarget(kind: browseKind(kind), status: status)
                        }

                }
                InventoryTripleCell(title: String(localized: "Parks & Heritage"), icon: "leaf.fill", identifier: "profile.inventory.parksHeritage",
                    counts: TravelStatus.allCases.map { FeaturedDestinationInventory.count(in: marks.marks, status: $0) }) { status in
                        appState.currentStatus = status
                        sheet = nil
                        showParksInventory = true
                    }

            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

}

/// A blurred copy is visible only near the frame edges. The sharp image remains underneath, so
/// banners keep their detail while hard crop boundaries and busy edge content are softened.
private struct ProfileBannerEdgeMask: View {
    var body: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: .white, location: 0),
                    .init(color: .clear, location: 0.11),
                    .init(color: .clear, location: 0.89),
                    .init(color: .white, location: 1)
                ],
                startPoint: .leading, endPoint: .trailing)
            LinearGradient(
                stops: [
                    .init(color: .white, location: 0),
                    .init(color: .clear, location: 0.14),
                    .init(color: .clear, location: 0.86),
                    .init(color: .white, location: 1)
                ],
                startPoint: .top, endPoint: .bottom)
        }
        .compositingGroup()
    }
}

/// One inventory stat tile (kind glyph + count). Shared by Profile.
struct InventoryCell: View {
    let kind: PlaceKind
    let count: Int
    let accent: Color

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: kind.systemImage)
                .font(.title3)
                .foregroundStyle(count > 0 ? accent : Color.secondary)
            Text("\(count)")
                .font(.title2.weight(.bold))
                .contentTransition(.numericText())
            Text(kind.pluralTitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        // A small corner chevron hints the tile opens its list.
        .overlay(alignment: .topTrailing) {
            Image(systemName: "chevron.forward")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(8)
        }
    }
}

struct ParksHeritageInventoryCell: View {
    let count: Int
    let accent: Color

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "leaf.fill")
                .font(.title3)
                .foregroundStyle(count > 0 ? accent : Color.secondary)
            Text("\(count)")
                .font(.title2.weight(.bold))
                .contentTransition(.numericText())
            Text("Parks & Heritage")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .topTrailing) {
            Image(systemName: "chevron.forward")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(8)
        }
    }
}

#Preview {
    ProfileView()
        .environment(AppState())
        .environment(MarkController())
        .environment(ProManager())
        .preferredColorScheme(.dark)
}

/// Let captions wrap beside their icons instead of making one card switch layouts.
/// A shared minimum accommodates the DNA badge; accessibility sizes can still grow.
private struct ProfileTileLayout<Icon: View, Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var minimumHeight = 54.0
    @ViewBuilder var icon: Icon
    @ViewBuilder var content: Content

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    icon
                    content
                }
            } else {
                HStack(spacing: 12) {
                    icon
                    content
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: minimumHeight, maxHeight: .infinity,
               alignment: .leading)
    }
}

private struct InventoryTripleCell: View {
    let title: String
    let icon: String
    let identifier: String
    let counts: [Int]
    let open: (TravelStatus) -> Void
    @Environment(AppState.self) private var appState
    var body: some View {
        VStack(spacing: 8) {
            Button { open(.visited) } label: {
                Image(systemName: icon).font(.title3).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 28)
            }.buttonStyle(.plain).accessibilityLabel(title).accessibilityIdentifier(identifier)
            ViewThatFits(in: .horizontal) {
                numbers(font: .system(size: 19, weight: .bold, design: .rounded))
                numbers(font: .system(size: 14, weight: .bold, design: .rounded))
            }
            Text(title).font(.caption2).foregroundStyle(.secondary)
                .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 5).padding(.vertical, 12).frame(maxWidth: .infinity)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
    private func numbers(font: Font) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(TravelStatus.allCases.enumerated()), id: \.element) { index, status in
                if index > 0 { Text("/").foregroundStyle(.tertiary) }
                Button { open(status) } label: {
                    Text(counts[index].formatted()).foregroundStyle(appState.accent(for: status))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.vertical, 8)
                }.buttonStyle(.plain)
                    .accessibilityLabel(Text(status.localizedTitle) + Text(": \(counts[index]) \(title)"))
            }
        }.font(font)
    }
}
