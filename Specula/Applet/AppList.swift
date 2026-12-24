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
    /// The list is always this many rows high, so that the window doesn't change size as apps come and go,
    /// unless the screen is too small; then it is as high as fits, and scrolls.
    let visibleCount: Int
    let emptyText: LocalizedStringResource
    /// The app under the pointer.
    @Binding var hovered: AppUsage.ID?

    /// Rows shown at once while searching.
    static let searchCount = 10
    private static let minimumCount = 3

    var body: some View {
        let highest = max(apps.first?.value(for: metric.appMetric) ?? 0, metric.minimumAppValue)
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(apps) { app in
                    AppRow(app: app, metric: metric, highest: highest, isHighlighted: hovered == app.id)
                        .onHover { isInside in
                            if isInside { hovered = app.id } else if hovered == app.id { hovered = nil }
                        }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(.horizontal, -AppRow.overhang)
        .overlay(alignment: .top) {
            if apps.isEmpty {
                Text(emptyText)
                    .foregroundStyle(.secondary)
                    .frame(height: AppRow.height)
            }
        }
        .frame(minHeight: CGFloat(Self.minimumCount) * AppRow.height,
               idealHeight: CGFloat(visibleCount) * AppRow.height,
               maxHeight: CGFloat(visibleCount) * AppRow.height)
    }
}
