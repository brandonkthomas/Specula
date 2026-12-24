//
//  AppList.swift
//  Specula
//

import SpeculaCore
import SwiftUI

struct AppList: View {
    let metric: AppletMetric
    /// Busiest first.
    let apps: [AppUsage]
    /// The list is always this many rows high, so that the window doesn't change size as apps come and go.
    let visibleCount: Int
    let emptyText: LocalizedStringResource

    /// Rows shown at once while searching.
    static let searchCount = 10
    private static let spacing: CGFloat = 10

    var body: some View {
        let highest = max(apps.first?.value(for: metric.appMetric) ?? 0, metric.minimumAppValue)
        ScrollView {
            LazyVStack(spacing: Self.spacing) {
                ForEach(apps) { AppRow(app: $0, metric: metric, highest: highest) }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .overlay(alignment: .top) {
            if apps.isEmpty {
                Text(emptyText)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(height: CGFloat(visibleCount) * (AppRow.height + Self.spacing) - Self.spacing)
    }
}
