import AppKit
import OrionDesignSystem
import SwiftUI

/// Edit, Layers, Styles, Brand, Pages and History.
enum PreviewEditTab: Hashable, CaseIterable {
    case edit
    case layers
    case styles
    case brand
    case pages
    case history

    var title: String {
        switch self {
        case .edit: "Edit"
        case .layers: "Layers"
        case .styles: "Styles"
        case .brand: "Brand"
        case .pages: "Pages"
        case .history: "History"
        }
    }

    var icon: OrionIcon {
        switch self {
        case .edit: .pencil
        case .layers: .shapes
        case .styles: .paintBrush
        case .brand: .palette
        case .pages: .globe
        case .history: .arrowClockwise
        }
    }
}

/// The panel's tabs, then a header with the open tab's name and Add and Remove on the right.
/// Each tab is an icon with its name as the tooltip.
struct PreviewEditTabBar: View {
    let tab: PreviewEditTab
    let structureEnabled: Bool
    let choose: (PreviewEditTab) -> Void
    let insert: (String, String) -> Void
    let remove: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            HStack(spacing: OrionSpacing.xxs) {
                ForEach(PreviewEditTab.allCases, id: \.self) { item in
                    PreviewEditTabButton(item: item, selected: tab == item) { choose(item) }
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(OrionSpacing.xxs)
            .background(OrionColorRole.surface.resolve(in: scheme), in: .rect(cornerRadius: OrionRadius.small))
            HStack(spacing: OrionSpacing.xxs) {
                Text(tab.title)
                    .font(Inspector.titleFont)
                    .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                AddMenu(enabled: structureEnabled, insert: insert)
                Button(action: remove) {
                    OrionIconView(.trash)
                        .frame(width: Inspector.fieldHeight, height: Inspector.fieldHeight)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .disabled(!structureEnabled)
                .help("Remove")
                .accessibilityLabel("Remove")
            }
        }
        .padding(.horizontal, OrionSpacing.sm)
        .padding(.top, OrionSpacing.sm)
        .padding(.bottom, OrionSpacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { InspectorHairline() }
    }
}

private struct PreviewEditTabButton: View {
    let item: PreviewEditTab
    let selected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            OrionIconView(item.icon)
                .frame(maxWidth: .infinity, minHeight: Inspector.fieldHeight)
                .foregroundStyle((selected ? OrionColorRole.textPrimary : OrionColorRole.textSecondary).resolve(in: scheme))
                .background(selected ? OrionColorRole.surfaceStrong.resolve(in: scheme) : Color.clear,
                            in: .rect(cornerRadius: OrionRadius.small))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(item.title)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Inserts Text, Box, Image or Button after the selection. Option inserts inside it.
struct AddMenu: View {
    let enabled: Bool
    let insert: (String, String) -> Void
    @State private var optionHeld = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // The menu button does not draw a Canvas label, so the icon sits on top of a clear menu.
        ZStack {
            Menu {
                Button("Text") { choose("text") }
                Button("Box") { choose("box") }
                Button("Image") { choose("image") }
                Button("Button") { choose("button") }
            } label: {
                Color.clear
                    .frame(width: Inspector.fieldHeight, height: Inspector.fieldHeight)
                    .contentShape(.rect)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .disabled(!enabled)
            OrionIconView(.plus)
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .opacity(enabled ? 1 : 0.35)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .frame(width: Inspector.fieldHeight, height: Inspector.fieldHeight)
        .help(optionHeld ? "Add inside" : "Add")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(optionHeld ? "Add inside" : "Add")
        .onModifierKeysChanged(mask: .option) { _, modifiers in
            optionHeld = modifiers.contains(.option)
        }
    }

    private func choose(_ snippet: String) {
        let inside = NSEvent.modifierFlags.contains(.option)
        insert(snippet, inside ? "inside-end" : "after")
    }
}
