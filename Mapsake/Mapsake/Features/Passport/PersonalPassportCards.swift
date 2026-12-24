import SwiftUI

/// These cards receive immutable display values. Private notes never enter the share renderer.
struct PersonalGoalCard: View {
    let goal: PersonalGoalSnapshot
    let owner: String
    let accent: Color
    let theme: ShareTheme
    @ScaledMetric(relativeTo: .largeTitle) private var progressSize: CGFloat = 76
    private var complete: Bool { goal.progress >= goal.target }
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            personalCardEyebrow(owner, theme: theme)
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("The next chapter").font(.caption.weight(.semibold)).textCase(.uppercase).tracking(2).foregroundStyle(theme.subtext)
                    Text(goal.title).shareSensitive(.places).font(.system(.title, design: .rounded, weight: .bold)).foregroundStyle(theme.text).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: complete ? "checkmark.seal.fill" : PlaceKind(rawValue: goal.kind)?.systemImage ?? "target")
                    .font(.system(size: 36, weight: .light)).foregroundStyle(accent)
                    .padding(.top, 28)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(goal.progress.formatted()).font(.system(size: progressSize, weight: .bold, design: .rounded)).foregroundStyle(accent).minimumScaleFactor(0.5)
                Text("of \(goal.target)").font(.title3).foregroundStyle(theme.subtext)
            }.lineLimit(1)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(accent.opacity(0.12))
                    Capsule().fill(LinearGradient(colors: [accent.opacity(0.6), accent], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geometry.size.width * min(1, max(0, Double(goal.progress) / Double(goal.target))))
                }
            }.frame(height: 10).accessibilityLabel(Text("\(goal.progress) of \(goal.target)"))
            HStack {
                Text(PlaceKind(rawValue: goal.kind)?.pluralTitle ?? "")
                Spacer()
                Text(goal.endDate, style: .date).shareSensitive(.dates)
            }.font(.caption.weight(.medium)).foregroundStyle(theme.subtext)
            if complete { Label("Goal reached", systemImage: "sparkles").font(.subheadline.bold()).foregroundStyle(accent) }
            passportBrandFooter([accent], theme)
        }
        .padding(28).frame(maxWidth: .infinity, minHeight: 410, alignment: .topLeading)
        .background(personalCardBackground(accent, theme: theme))
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(accent.opacity(0.22)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("passport.goal.\(goal.id.uuidString)")
    }
}

struct PersonalRatingCard: View {
    let rating: PersonalRatingSnapshot
    let owner: String
    let accent: Color
    let theme: ShareTheme
    @ScaledMetric(relativeTo: .largeTitle) private var scoreSize: CGFloat = 44
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            personalCardEyebrow(owner, theme: theme)
            HStack(spacing: 10) {
                Image(systemName: rating.icon).foregroundStyle(accent)
                Text(rating.title).shareSensitive(.places).font(.system(.title2, design: .rounded, weight: .bold)).foregroundStyle(theme.text)
            }.padding(.top, 8).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .center, spacing: 22) {
                ZStack {
                    Circle().stroke(accent.opacity(0.13), lineWidth: 9)
                    Circle().trim(from: 0, to: min(1, max(0, rating.score)))
                        .stroke(accent.gradient, style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90))
                    VStack(spacing: 2) {
                        Text((rating.score * 100).formatted(.number.precision(.fractionLength(0))))
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .font(.system(size: scoreSize, weight: .bold, design: .rounded)).foregroundStyle(theme.text)
                        Text("out of 100").font(.caption2).foregroundStyle(theme.subtext)
                    }
                }.frame(width: 122, height: 122)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Through my eyes").font(.headline).foregroundStyle(theme.text)
                    Text("\(rating.placeCount) rated places").font(.subheadline).foregroundStyle(theme.subtext)
                }
            }.padding(.vertical, 6)
            VStack(spacing: 10) {
                ForEach(Array(rating.places.enumerated()), id: \.element.id) { index, place in
                    HStack(spacing: 10) {
                        Text((index + 1).formatted()).font(.caption.monospacedDigit()).foregroundStyle(accent).frame(width: 18)
                        Text(place.name).shareSensitive(.places).font(.subheadline.weight(.medium)).lineLimit(2).foregroundStyle(theme.text)
                        Spacer(minLength: 8)
                        Text((place.score * 100).formatted(.number.precision(.fractionLength(0))))
                            .font(.subheadline.monospacedDigit().bold()).foregroundStyle(accent)
                    }
                }
            }
            passportBrandFooter([accent], theme)
        }
        .padding(28).frame(maxWidth: .infinity, minHeight: 440, alignment: .topLeading)
        .background(personalCardBackground(accent, theme: theme))
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(accent.opacity(0.22)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("passport.rating.\(rating.id)")
    }
}

private func personalCardEyebrow(_ owner: String, theme: ShareTheme) -> some View {
    HStack {
        Text(owner).shareSensitive(.name).font(.caption.weight(.semibold)).lineLimit(1)
        Spacer(minLength: 44) // Reserve room for the in-app share button.
    }.foregroundStyle(theme.subtext)
}
private func personalCardBackground(_ accent: Color, theme: ShareTheme) -> some View {
    LinearGradient(colors: [accent.opacity(theme.isLight ? 0.12 : 0.18), .clear], startPoint: .topTrailing, endPoint: .bottomLeading)
        .background(LinearGradient(colors: theme.bg, startPoint: .topLeading, endPoint: .bottomTrailing))
}
