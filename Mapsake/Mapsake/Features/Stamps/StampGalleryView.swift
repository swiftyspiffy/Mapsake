//
//  StampGalleryView.swift
//  Mapsake
//
//  The passport-stamp gallery: the signature, show-it-to-friends surface. Stamps are organized by
//  continent, then by country (alphabetical), and each country is a fanned STACK of stamp cards that
//  "explodes" into a spread when tapped. Continent and country headers open a shareable collage. A
//  floating + adds a stamp or a passport book. Replaces the old book-grouped wall. iOS / iPad / Mac only.
//

#if !os(tvOS) && !APPCLIP
import SwiftUI
import SwiftData
import UIKit
import OSLog

/// Localized count phrases, composed from translatable strings (not raw "stamp"/"stamps" fragments).
func stampsCountText(_ n: Int) -> String { n == 1 ? String(localized: "1 stamp") : String(localized: "\(n) stamps") }
func countriesCountText(_ n: Int) -> String { n == 1 ? String(localized: "1 country") : String(localized: "\(n) countries") }

/// Wall-style filter carried over from the retired wall (arrivals = entry, departures = exit).
enum StampDirectionFilter: CaseIterable, Identifiable {
    case all, arrivals, departures
    var id: Self { self }
    var title: LocalizedStringKey {
        switch self { case .all: "All"; case .arrivals: "Arrivals"; case .departures: "Departures" }
    }
}

/// A country's stack of stamps within the gallery.
struct CountryStack: Identifiable {
    let iso2: String
    let name: String
    let stamps: [PassportStamp]
    var id: String { iso2 }
}

struct StampGalleryView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var stamps: [PassportStamp] = []
    @State private var books: [PassportBook] = []
    @State private var directionFilter: StampDirectionFilter = .all
    @State private var favoritesOnly = false
    @State private var bookFilter: UUID?   // nil = all books
    @State private var expanded: CountryStack?
    @State private var selected: PassportStamp?
    @State private var shareTarget: GalleryShareTarget?
    @State private var showScan = false
    @State private var showBooks = false
    @State private var showNewBook = false
    @State private var showExplainer = false
    @State private var showBulkEdit = false

    private var accent: Color { appState.accent }
    private let gaz = GazetteerService.shared
    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 22)]

    var body: some View {
        NavigationStack {
            Group {
                if stamps.isEmpty && books.isEmpty { emptyState } else { gallery }
            }
            .frameContext("stamps")
            .background(Theme.background)
            .navigationTitle("Passport Stamps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showBulkEdit = true } label: { Image(systemName: "checklist") }
                        .accessibilityLabel("Edit stamp metadata").accessibilityIdentifier("stamps.bulk.edit")
                        .disabled(stamps.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showExplainer = true } label: { Image(systemName: "info.circle") }
                        .accessibilityLabel("How stamps work")
                }
            }
            .mapsakeSensoryFeedback(.impact(flexibility: .soft), trigger: expanded?.id)
            .task { reload(); await StampStore.reconcile(in: context) }
            .onReceive(NotificationCenter.default.publisher(for: .stampDidChange)) { _ in reload() }
            .sheet(item: $selected, onDismiss: reload) { stamp in
                NavigationStack { StampDetailView(stamp: stamp) }.environment(appState)
            }
            .sheet(isPresented: $showScan, onDismiss: reload) {
                StampScanView().environment(appState).environment(marks)
            }
            .sheet(isPresented: $showBooks, onDismiss: reload) {
                ManagePassportBooksView().environment(appState)
            }
            .sheet(isPresented: $showNewBook, onDismiss: reload) {
                ManagePassportBooksView(startInNewEditor: true).environment(appState)
            }
            .sheet(isPresented: $showBulkEdit, onDismiss: reload) { BulkStampEditView() }
            .safeAreaInset(edge: .bottom) { RecentChangeUndoBanner() }
            .sheet(isPresented: $showExplainer) { StampExplainerView(style: .flow) }
            .fullScreenCover(item: $shareTarget) { target in
                GalleryShareView(target: target, stamps: stamps).environment(appState)
            }
            .fullScreenCover(item: $expanded, onDismiss: reload) { stack in
                StampStackExpandedView(stack: stack, accent: accent)
                    .environment(appState).environment(marks)
            }
        }
    }

    // MARK: Gallery

    private var gallery: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                filterBar
                if groups.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "line.3.horizontal.decrease.circle").font(.largeTitle).foregroundStyle(.secondary)
                        Text("No stamps match this filter").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 50)
                } else {
                    ForEach(groups) { group in continentSection(group) }
                }
            }
            .padding()
            .frame(maxWidth: 820).frame(maxWidth: .infinity)
            .padding(.bottom, 96)
        }
        .overlay(alignment: .bottomTrailing) { addButton }
    }

    private var bookFilterLabel: String {
        guard let bookFilter, let b = books.first(where: { $0.id == bookFilter }) else { return String(localized: "All books") }
        return b.name.isEmpty ? String(localized: "Untitled book") : b.name
    }

    private var filterBar: some View {
        VStack(spacing: 10) {
            Picker("Show", selection: $directionFilter) {
                ForEach(StampDirectionFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack(spacing: 12) {
                Menu {
                    Picker("Book", selection: $bookFilter) {
                        Text("All books").tag(UUID?.none)
                        ForEach(books) { b in
                            Text(b.name.isEmpty ? String(localized: "Untitled book") : b.name).tag(Optional(b.id))
                        }
                    }
                    Divider()
                    Button { showBooks = true } label: { Label("Manage books", systemImage: "books.vertical") }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "books.vertical")
                        Text(bookFilterLabel).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                }
                .tint(.primary)
                Spacer()
                Button { favoritesOnly.toggle() } label: {
                    Image(systemName: favoritesOnly ? "star.fill" : "star")
                        .foregroundStyle(favoritesOnly ? accent : .secondary)
                }
                .accessibilityLabel("Favorites only")
            }
        }
    }

    private func continentSection(_ group: ContinentGroup) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Button { shareTarget = .continent(code: group.code, name: group.name) } label: {
                continentHeader(group)
            }
            .buttonStyle(.pressableSoft)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 28) {
                ForEach(group.stacks) { stack in
                    Button {
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) { expanded = stack }
                    } label: {
                        CountryStackView(stack: stack)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func continentHeader(_ group: ContinentGroup) -> some View {
        let color = ContinentPalette.color(for: group.code)
        let stampCount = group.stacks.reduce(0) { $0 + $1.stamps.count }
        return HStack(spacing: 12) {
            Image(systemName: continentIcon(group.code)).font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name).font(.title3.bold())
                Text(verbatim: "\(countriesCountText(group.stacks.count)) · \(stampsCountText(stampCount))")
                    .font(.caption).opacity(0.9)
            }
            Spacer()
            Image(systemName: "square.and.arrow.up").font(.subheadline)
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(LinearGradient(colors: [color, color.mix(with: .black, by: 0.28)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var addButton: some View {
        Menu {
            Button { showScan = true } label: { Label("Add Stamp", systemImage: "camera.viewfinder") }
            Button { showNewBook = true } label: { Label("Add Passport Book", systemImage: "book.closed.fill") }
        } label: {
            Image(systemName: "plus").font(.title2.weight(.bold)).foregroundStyle(Theme.controlForeground)
                .frame(width: 58, height: 58)
                .background(Theme.controlTint, in: Circle())
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
        }
        .padding(.trailing, 22).padding(.bottom, 30)
        .accessibilityLabel("Add")
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "seal.fill").font(.system(size: 58)).foregroundStyle(accent)
            Text("Your passport, beautifully").font(.title2.bold()).multilineTextAlignment(.center)
            Text("Add a passport book, then scan your stamps. We'll organize them by continent and country, ready to share.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            VStack(spacing: 12) {
                Button { showNewBook = true } label: {
                    Label("Add a passport book", systemImage: "book.closed.fill")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(Theme.controlTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundStyle(Theme.controlForeground)
                }
                .buttonStyle(.pressable)
                Button { showScan = true } label: {
                    Label("Scan a stamp", systemImage: "camera.viewfinder")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.pressable)
            }
            .padding(.top, 6)
            Button { showExplainer = true } label: { Text("How it works") }
                .font(.subheadline).tint(Theme.controlTint).padding(.top, 2)
        }
        .padding(28).frame(maxWidth: 460)
    }

    // MARK: Data

    private var shown: [PassportStamp] {
        var pool = favoritesOnly ? stamps.filter(\.isFavorite) : stamps
        if let bookFilter { pool = pool.filter { $0.bookID == bookFilter } }
        switch directionFilter {
        case .all: break
        case .arrivals: pool = pool.filter { $0.type == .entry }
        case .departures: pool = pool.filter { $0.type == .exit }
        }
        return pool
    }

    private var groups: [ContinentGroup] {
        let pool = shown
        guard !pool.isEmpty else { return [] }
        var byCountry: [String: [PassportStamp]] = [:]
        for s in pool { byCountry[normalizedISO2(s.countryISO2), default: []].append(s) }

        let names = gaz.continentNames
        let byISO = gaz.continentByISO2
        var byCont: [String: [CountryStack]] = [:]
        for (iso, ss) in byCountry {
            let cc = byISO[iso].flatMap { $0.isEmpty ? nil : $0 } ?? "ZZ"
            byCont[cc, default: []].append(CountryStack(
                iso2: iso, name: PlaceNameLocalization.countryName(iso2: iso), stamps: ss))
        }
        var out: [ContinentGroup] = []
        for place in gaz.continents() where byCont[place.rawID] != nil {   // continents sorted by name
            out.append(ContinentGroup(code: place.rawID, name: names[place.rawID] ?? place.name,
                                      stacks: byCont[place.rawID]!.sorted { $0.name < $1.name }))
        }
        if let other = byCont["ZZ"] {
            out.append(ContinentGroup(code: "ZZ", name: String(localized: "Other"),
                                      stacks: other.sorted { $0.name < $1.name }))
        }
        return out
    }

    private func reload() {
        stamps = StampStore.stamps(in: context)
        books = StampStore.books(in: context)
    }
}

struct ContinentGroup: Identifiable {
    let code: String
    let name: String
    let stacks: [CountryStack]
    var id: String { code }
}

/// SF Symbol per continent for the section header.
func continentIcon(_ code: String) -> String {
    switch code {
    case "EU", "AF": "globe.europe.africa.fill"
    case "AS", "OC": "globe.asia.australia.fill"
    case "NA", "SA": "globe.americas.fill"
    default: "globe"
    }
}

// MARK: - Country stack (collapsed)

struct CountryStackView: View {
    let stack: CountryStack
    private let cardWidth: CGFloat = 132

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                // Card backs hint at more stamps behind the top one.
                ForEach(0..<backCount, id: \.self) { i in
                    let depth = backCount - i
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(white: 0.5).opacity(0.18))
                        .frame(width: cardWidth, height: cardWidth * 1.38)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12)))
                        .rotationEffect(.degrees(Double(depth) * 4), anchor: .bottom)
                        .offset(x: CGFloat(depth) * 5, y: CGFloat(depth) * -3)
                }
                StampCard(stamp: stack.stamps[0], width: cardWidth)
            }
            .overlay(alignment: .topTrailing) {
                if stack.stamps.count > 1 {
                    Text("\(stack.stamps.count)")
                        .font(.caption2.bold().monospacedDigit()).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(.black.opacity(0.6), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.5)))
                        .padding(6)
                }
            }
            VStack(spacing: 1) {
                Text(stack.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(verbatim: "\(countryFlag(stack.iso2))  \(stampsCountText(stack.stamps.count))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: cardWidth + 24)
        }
    }

    private var backCount: Int { min(stack.stamps.count - 1, 2) }
}

// MARK: - Stamp card (portrait)

struct StampCard: View {
    let stamp: PassportStamp
    var width: CGFloat = 150
    @State private var image: UIImage?
    @State private var loaded = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.secondary.opacity(0.14))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if loaded {
                Image(systemName: "seal").font(.title).foregroundStyle(.secondary)
            }
        }
        .frame(width: width, height: width * 1.38)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(.easeIn(duration: 0.18), value: image)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.18)))
        .overlay(alignment: .bottomLeading) {
            Text(countryFlag(stamp.countryISO2))
                .font(.subheadline)
                .padding(4)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .padding(6)
        }
        .overlay(alignment: .topTrailing) {
            if let dir = stampDirectionBadge(stamp.type) {
                Image(systemName: dir.symbol)
                    .font(.system(size: width * 0.11, weight: .bold)).foregroundStyle(.white)
                    .padding(width * 0.045)
                    .background(dir.color, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1))
                    .padding(6)
                    .accessibilityLabel(dir.label)
            }
        }
        .shadow(color: .black.opacity(0.18), radius: 5, y: 3)
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .stampDidChange)) { note in
            if note.object as? UUID == stamp.id { Task { await load() } }
        }
    }

    private func load() async {
        image = await StampImageLoader.thumbnail(for: stamp)
        loaded = true
    }
}

// MARK: - Exploded stack

struct StampStackExpandedView: View {
    let stack: CountryStack
    var accent: Color
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @State private var appeared = false
    @State private var selected: PassportStamp?
    @State private var share: GalleryShareTarget?

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 20)]

    var body: some View {
        ZStack {
            Color.black.opacity(0.94).ignoresSafeArea()
            VStack(spacing: 0) {
                header
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 24) {
                        ForEach(Array(stack.stamps.enumerated()), id: \.element.id) { index, stamp in
                            Button { selected = stamp } label: {
                                VStack(spacing: 6) {
                                    StampCard(stamp: stamp, width: 158)
                                    Text(stamp.entryDate?.formatted(.dateTime.month().day().year()) ?? " ")
                                        .font(.caption2).foregroundStyle(.white.opacity(0.7))
                                }
                            }
                            .buttonStyle(.plain)
                            .scaleEffect(appeared ? 1 : 0.5)
                            .opacity(appeared ? 1 : 0)
                            .animation(.spring(response: 0.5, dampingFraction: 0.7).delay(Double(index) * 0.04), value: appeared)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 760).frame(maxWidth: .infinity)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .task { appeared = true }
        .sheet(item: $selected) { stamp in
            NavigationStack { StampDetailView(stamp: stamp) }.environment(appState)
        }
        .fullScreenCover(item: $share) { target in
            GalleryShareView(target: target, stamps: stack.stamps).environment(appState)
        }
    }

    private var header: some View {
        // Close on the left (standard), share on the right, both as matching circular buttons; the
        // flag + country name + count sit centered between them.
        HStack(spacing: 12) {
            circleButton("xmark") { dismiss() }.accessibilityLabel("Close")
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                Text(countryFlag(stack.iso2)).font(.title)
                VStack(alignment: .leading, spacing: 0) {
                    Text(stack.name).font(.headline).foregroundStyle(.white).lineLimit(1)
                    Text(stampsCountText(stack.stamps.count))
                        .font(.caption).foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer(minLength: 8)
            circleButton("square.and.arrow.up") { share = .country(iso2: stack.iso2) }
                .accessibilityLabel("Share")
        }
        .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 10)
    }

    private func circleButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Color.white.opacity(0.14), in: Circle())
        }
    }
}
#endif
