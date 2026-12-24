//
//  TileGrid.swift
//  Specula
//

import SwiftUI

struct TileGrid: View {
    struct Item: Identifiable, Equatable {
        var tile: AppletTile
        var content: TileContent
        /// Whether the applet has the tab the tile belongs to.
        var opensTab: Bool
        var id: AppletTile { tile }
    }

    let tiles: [Item]
    let open: (AppletMetric) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(spacing: 8), GridItem()], spacing: 8) {
            ForEach(tiles) { item in
                Button { open(item.tile.metric) } label: {
                    TileView(symbol: item.tile.symbol, title: item.tile.title, content: item.content)
                }
                .buttonStyle(.plain)
                .allowsHitTesting(item.opensTab)
                .accessibilityRemoveTraits(item.opensTab ? [] : .isButton)
            }
        }
    }
}

private struct TileView: View {
    let symbol: String
    let title: LocalizedStringResource
    let content: TileContent

    var body: some View {
        HStack(spacing: 6) {
            VStack(spacing: 0) {
                Image(systemName: content.symbol ?? symbol)
                    .font(.system(size: content.symbolCaption == nil ? 14 : 12))
                if let caption = content.symbolCaption {
                    Text(caption)
                        .font(.system(size: 9, weight: .semibold))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(.secondary)
            .frame(width: 30, height: 30)
            .background(.primary.opacity(0.08), in: .rect(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 1) {
                if let caption = content.caption {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                TileValue(text: content.value, symbol: content.valueSymbol)
                if let second = content.second { TileValue(text: second, symbol: content.secondSymbol) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .padding(8)
        .frame(height: 46)
        .contentShape(.rect)
        .hoverCard()
        .help(Text(title))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(title))
        .accessibilityValue([content.symbolCaption, content.caption, content.value, content.second].compactMap { $0 }.joined(separator: ", "))
    }
}

private struct TileValue: View {
    let text: String
    let symbol: String?

    var body: some View {
        HStack(spacing: 4) {
            Text(text)
                .fontWeight(.semibold)
                .monospacedDigit()
            if let symbol {
                Image(systemName: symbol)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
