//
//  ImportLiveActivityWidget.swift
//  MapsakeWidgetsExtension
//

import ActivityKit
import SwiftUI
import WidgetKit

// Keep this serialization contract identical to the app target's ImportActivityAttributes.
struct ImportActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var progressPermille: Int
        var processed: Int
        var total: Int
        var statusText: String
        var isComplete: Bool
        var isFailure: Bool
    }

    var sourceTitle: String
}

struct ImportLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ImportActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Image(systemName: statusSymbol(context.state))
                        .foregroundStyle(statusColor(context.state))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: context.attributes.sourceTitle).font(.headline)
                        Text(verbatim: context.state.statusText)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(verbatim: "\(percent(context.state))%")
                        .font(.headline.monospacedDigit())
                }
                ProgressView(value: Double(context.state.progressPermille), total: 1_000)
                    .tint(statusColor(context.state))
                if context.state.total > 0 {
                    Text(verbatim: "\(context.state.processed.formatted()) / \(context.state.total.formatted())")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding()
            .activityBackgroundTint(Color.black.opacity(0.88))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(verbatim: context.attributes.sourceTitle)
                    } icon: {
                        Image(systemName: statusSymbol(context.state))
                    }
                    .foregroundStyle(statusColor(context.state))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(verbatim: "\(percent(context.state))%")
                        .font(.headline.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(verbatim: context.state.statusText).font(.caption)
                        ProgressView(value: Double(context.state.progressPermille), total: 1_000)
                            .tint(statusColor(context.state))
                    }
                }
            } compactLeading: {
                Image(systemName: statusSymbol(context.state))
                    .foregroundStyle(statusColor(context.state))
            } compactTrailing: {
                Text(verbatim: "\(percent(context.state))%")
                    .font(.caption2.monospacedDigit())
            } minimal: {
                Image(systemName: statusSymbol(context.state))
                    .foregroundStyle(statusColor(context.state))
            }
            .keylineTint(statusColor(context.state))
        }
    }

    private func percent(_ state: ImportActivityAttributes.ContentState) -> Int {
        min(100, max(0, Int((Double(state.progressPermille) / 10).rounded())))
    }

    private func statusSymbol(_ state: ImportActivityAttributes.ContentState) -> String {
        if state.isFailure { return "exclamationmark.triangle.fill" }
        if state.isComplete { return "checkmark.circle.fill" }
        return "arrow.down.circle.fill"
    }

    private func statusColor(_ state: ImportActivityAttributes.ContentState) -> Color {
        if state.isFailure { return .red }
        if state.isComplete { return .green }
        return .orange
    }
}
