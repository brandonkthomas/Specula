//
//  AlertsCard.swift
//  Specula
//

import SpeculaCore
import SwiftUI

struct AlertsCard: View {
    let alerts: [AppAlert]
    let now: Date
    @State private var isExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(reduceMotion ? nil : .unfold) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(alerts.count, format: .number)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(alerts.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                        .frame(width: 26, height: 26)
                        .background(alerts.isEmpty ? AnyShapeStyle(.primary.opacity(0.1)) : AnyShapeStyle(.orange), in: .circle)
                    Text("Recent Alerts")
                        .fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .fontWeight(.semibold)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if isExpanded { AlertList(alerts: alerts, now: now) }
        }
        .padding(8)
        .padding(.trailing, 6)
        .clipped()
        .hoverCard()
    }
}

private struct AlertList: View {
    let alerts: [AppAlert]
    let now: Date

    var body: some View {
        if alerts.isEmpty {
            Text("Specula logs alerts when an app uses excessive resources.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        } else {
            ForEach(alerts.prefix(4)) { alert in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(alert.title).font(.callout.weight(.medium))
                        Spacer(minLength: 4)
                        Text(Format.age(now.timeIntervalSince(alert.date)))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Text(alert.body).font(.caption).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
            }
        }
    }
}
