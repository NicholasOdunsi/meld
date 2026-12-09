import AppKit
import OrionDesignSystem
import SwiftUI

/// The two tabs this task adds. Later tasks add Styles, Brand, Pages and History.
enum PreviewEditTab: Hashable {
    case edit
    case layers

    var title: String {
        switch self {
        case .edit: "Edit"
        case .layers: "Layers"
        }
    }

    var icon: OrionIcon {
        switch self {
        case .edit: .pencil
        case .layers: .shapes
        }
    }
}

/// Edit and Layers, plus Add and Remove. Each tab is an icon with its name as the tooltip.
struct PreviewEditTabBar: View {
    let tab: PreviewEditTab
    let structureEnabled: Bool
    let choose: (PreviewEditTab) -> Void
    let insert: (String, String) -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: OrionSpacing.xxs) {
            PreviewEditTabButton(item: .edit, selected: tab == .edit) { choose(.edit) }
            PreviewEditTabButton(item: .layers, selected: tab == .layers) { choose(.layers) }
            Spacer(minLength: OrionSpacing.xxs)
            AddMenu(enabled: structureEnabled, insert: insert)
            Button(action: remove) {
                PixelIconView(.trash)
                    .frame(width: OrionSpacing.xl, height: OrionSpacing.xl)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!structureEnabled)
            .help("Remove")
            .accessibilityLabel("Remove")
        }
    }
}

private struct PreviewEditTabButton: View {
    let item: PreviewEditTab
    let selected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: OrionSpacing.xxs) {
                PixelIconView(item.icon)
                Text(item.title)
                    .font(OrionFont.ui(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, OrionSpacing.xxs)
            .frame(height: OrionSpacing.xl)
            .foregroundStyle((selected ? OrionColorRole.accent : OrionColorRole.textSecondary).resolve(in: scheme))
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
                    .frame(width: OrionSpacing.xl, height: OrionSpacing.xl)
                    .contentShape(.rect)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .disabled(!enabled)
            PixelIconView(.plus)
                .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
                .opacity(enabled ? 1 : 0.35)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .frame(width: OrionSpacing.xl, height: OrionSpacing.xl)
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
