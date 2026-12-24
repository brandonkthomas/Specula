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
    @Binding var quitting: Quitting?
    let canQuit: (AppUsage.ID) -> Bool
    let quit: (_ id: AppUsage.ID, _ force: Bool) -> LocalizedStringResource?

    /// The app the user is being asked about.
    struct Quitting {
        var id: AppUsage.ID
        var problem: LocalizedStringResource?
        /// The rows as they were. They stay put meanwhile: nothing may slip under the pointer.
        var order: [AppUsage.ID]
    }

    /// Rows shown at once while searching.
    static let searchCount = 10
    private static let minimumCount = 3

    var body: some View {
        let highest = max(apps.first?.value(for: metric.appMetric) ?? 0, metric.minimumAppValue)
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(apps) { app in
                    Group {
                        if let quitting, quitting.id == app.id {
                            QuitRow(app: app, problem: quitting.problem) { force in
                                if let problem = quit(app.id, force) { self.quitting?.problem = problem } else { self.quitting = nil }
                            } cancel: {
                                self.quitting = nil
                            }
                        } else {
                            let isHovered = hovered == app.id
                            AppRow(app: app, metric: metric, highest: highest, isHighlighted: isHovered,
                                   quit: isHovered && canQuit(app.id) ? { quitting = Quitting(id: app.id, order: apps.map(\.id)) } : nil)
                        }
                    }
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
