//
//  ConstellationShareCards.swift
//  Mapsake
//
//  The shareable renders: a star-chart card of the whole sky (the 3D layout projected flat,
//  drawn by a nonisolated Canvas painter so the live preview and the ImageRenderer export are
//  pixel-identical) and a thread card (the match-cut pair side by side with the why). Both are
//  deliberately dark; they are pictures of a night sky.
//

import SwiftUI

enum ConstellationShareFormat: String, CaseIterable, Identifiable {
    case story, square
    var id: String { rawValue }
    var size: CGSize {
        switch self {
        case .story: CGSize(width: 360, height: 640)
        case .square: CGSize(width: 360, height: 360)
        }
    }
    var label: Text {
        switch self {
        case .story: Text("Story")
        case .square: Text("Square")
        }
    }
}

// MARK: - Sky card

struct ConstellationSkyShareCard: View {
    let snapshot: UIImage?
    let connectionCount: Int
    let placeCount: Int
    let format: ConstellationShareFormat

    var body: some View {
        VStack(spacing: 10) {
            VStack(spacing: 3) {
                Text("My constellations")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                Text("\(connectionCount) connections across \(placeCount) places")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
            }
            .padding(.top, 18)
            Group {
                if let snapshot {
                    Image(uiImage: snapshot)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    ProgressView().tint(.white.opacity(0.4))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 12)
            brandFooter
                .padding(.bottom, 14)
        }
        .frame(width: format.size.width, height: format.size.height)
        .background(
            LinearGradient(colors: [Color(red: 0.03, green: 0.04, blue: 0.11), .black],
                           startPoint: .top, endPoint: .bottom)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }
}

// MARK: - Thread card

struct ConstellationThreadShareCard: View {
    let thread: ConstellationThread
    let places: [String: ConstellationPlace]
    let pairImages: [String: UIImage]
    let format: ConstellationShareFormat

    private var familyTitle: Text {
        switch thread.family {
        case .motif(let m): Text(m.displayName)
        case .visualEcho: Text("A visual echo")
        case .ritual: Text("Same week every year")
        case .light(let l): Text(l.displayName)
        }
    }

    private func placeLine(_ key: String) -> String {
        places[key].map { ($0.countryISO2.map { countryFlag($0) + " " } ?? "") + $0.name } ?? ""
    }

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 3) {
                familyTitle
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                Text(verbatim: thread.placeKeys.prefix(3).map(placeLine).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            .padding(.top, 18)
            .padding(.horizontal, 14)
            if let pair = thread.pairs.first {
                HStack(spacing: 8) {
                    pairPhoto(pair.assetKeyA, caption: places[pair.placeKeyA]?.name)
                    pairPhoto(pair.assetKeyB, caption: places[pair.placeKeyB]?.name)
                }
                .padding(.horizontal, 14)
                .frame(maxHeight: .infinity)
            }
            if case .distanceKm(let km) = thread.whyChips.first(where: {
                if case .distanceKm = $0 { return true } else { return false }
            }) ?? .distanceKm(0), km > 0 {
                let distance = Measurement(value: Double(km), unit: UnitLength.kilometers)
                    .formatted(.measurement(width: .abbreviated, usage: .road))
                Text("\(distance) apart")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
            }
            brandFooter
                .padding(.bottom, 14)
        }
        .frame(width: format.size.width, height: format.size.height)
        .background(
            LinearGradient(colors: [Color(red: 0.03, green: 0.04, blue: 0.11), .black],
                           startPoint: .top, endPoint: .bottom)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private func pairPhoto(_ assetKey: String, caption: String?) -> some View {
        VStack(spacing: 4) {
            Group {
                if let image = pairImages[assetKey] {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Rectangle().fill(.white.opacity(0.08))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            if let caption {
                Text(verbatim: caption)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
    }
}

/// Small shared brand footer (brand text stays English by rule).
private var brandFooter: some View {
    HStack {
        HStack(spacing: 3) {
            Text(verbatim: "Mapsake")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.8))
            Circle().fill(.orange).frame(width: 4, height: 4).offset(y: 3)
        }
        Spacer()
        Text(verbatim: "mapsake.app")
            .font(.caption2.weight(.medium))
            .foregroundStyle(.white.opacity(0.55))
    }
}
