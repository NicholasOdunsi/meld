import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// What a folded site flow card shows. Part 3 puts the running site (or its snapshot) here; for now it
/// names the page.
struct FlowCardSiteContent: View {
    let element: BoardElement
    let flow: PrototypeFlow
    let node: PrototypeFlow.Node
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: OrionRadius.small)
                .fill(OrionColorRole.surface.resolve(in: scheme))
            Text(node.name)
                .font(OrionFont.ui(size: OrionTextStyle.callout.size, weight: .semibold))
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(OrionSpacing.sm)
        }
        .allowsHitTesting(false)
    }
}
