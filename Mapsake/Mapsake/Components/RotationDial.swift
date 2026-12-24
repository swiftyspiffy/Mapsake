//
//  RotationDial.swift
//  Mapsake
//
//  Shared fine-straightening control for photo and Trip Capsule composition.
//

#if !os(tvOS)
import SwiftUI

struct RotationDial: View {
    @Binding var degrees: Double
    var tint: Color
    private let range: ClosedRange<Double> = -45...45
    private let pointsPerDegree: CGFloat = 6
    @State private var startDegrees: Double?

    var body: some View {
        VStack(spacing: 6) {
            Text("\(Int(degrees.rounded()))°")
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(tint)
                .accessibilityIdentifier("rotationDial.value")
            GeometryReader { geometry in
                let middle = geometry.size.width / 2
                Canvas { context, size in
                    var degree = ceil(range.lowerBound)
                    while degree <= range.upperBound {
                        let x = middle + (CGFloat(degree) - CGFloat(degrees)) * pointsPerDegree
                        if x >= 0 && x <= size.width {
                            let major = Int(degree) % 10 == 0
                            let height = major ? size.height * 0.5 : size.height * 0.26
                            var path = Path()
                            path.move(to: CGPoint(x: x, y: size.height / 2 - height / 2))
                            path.addLine(to: CGPoint(x: x, y: size.height / 2 + height / 2))
                            context.stroke(
                                path,
                                with: .color(Color.primary.opacity(major ? 0.85 : 0.4)),
                                lineWidth: major ? 1.5 : 1
                            )
                        }
                        degree += 1
                    }
                }
                .overlay { Rectangle().fill(tint).frame(width: 2) }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            let base = startDegrees ?? degrees
                            if startDegrees == nil { startDegrees = degrees }
                            degrees = min(
                                max(
                                    base - Double(value.translation.width / pointsPerDegree),
                                    range.lowerBound
                                ),
                                range.upperBound
                            )
                        }
                        .onEnded { _ in startDegrees = nil }
                )
                .accessibilityIdentifier("rotationDial.control")
                .accessibilityLabel("Straighten")
                .accessibilityValue("\(Int(degrees.rounded())) degrees")
            }
            .frame(height: 40)
            .onTapGesture(count: 2) { withAnimation(.snappy) { degrees = 0 } }
        }
    }
}
#endif
