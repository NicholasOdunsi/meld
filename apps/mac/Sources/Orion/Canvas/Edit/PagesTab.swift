import OrionDesignSystem
import SwiftUI

struct ListedPage: Equatable, Sendable, Identifiable {
    var route: String
    var file: String
    var id: String { route + "\u{1f}" + file }
}

/// Fills `:param` and `*` segments, then joins the result onto the preview's base URL.
enum PageRoute {
    static func promptTitle(_ token: String) -> String { "Value for \(token)" }

    static func placeholders(in route: String) -> [String] {
        route.split(separator: "/").map(String.init).filter(isPlaceholder)
    }

    static func fill(_ route: String, _ values: [String: String]) -> String {
        route.split(separator: "/", omittingEmptySubsequences: false).map { segment -> String in
            let part = String(segment)
            guard isPlaceholder(part), let value = values[part], !value.isEmpty else { return part }
            return value
        }.joined(separator: "/")
    }

    /// `base` keeps its scheme, host and port. `route` replaces the path.
    static func url(base: URL, route: String) -> URL? {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        components.path = route.hasPrefix("/") ? route : "/" + route
        components.query = nil
        components.fragment = nil
        return components.url
    }

    private static func isPlaceholder(_ segment: String) -> Bool {
        segment == "*" || (segment.hasPrefix(":") && segment.count > 1)
    }
}

/// Routes in the project. A click moves the existing preview there.
struct PagesTab: View {
    let editor: PreviewEditor
    @State private var loaded = false
    @State private var prompt: PageAsk?

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xxs) {
            if loaded {
                ForEach(editor.pageList) { page in
                    PageRow(page: page) { choose(page) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pages")
        .popover(item: $prompt, arrowEdge: .leading) { ask in
            PageValuePrompt(tokens: ask.tokens) { values in
                let route = ask.route
                prompt = nil
                open(route, values: values)
            }
        }
        .task(id: editor.starID) { await load() }
    }

    private func load() async {
        loaded = false
        await editor.handle(.pages)
        guard !Task.isCancelled else { return }
        loaded = true
    }

    private func choose(_ page: ListedPage) {
        let tokens = PageRoute.placeholders(in: page.route)
        guard !tokens.isEmpty else {
            open(page.route, values: [:])
            return
        }
        prompt = PageAsk(route: page.route, file: page.file, tokens: tokens)
    }

    private func open(_ route: String, values: [String: String]) {
        PreviewPageRegistry.current?.open(route: route, values: values)
    }
}

private struct PageAsk: Equatable, Identifiable {
    let route: String
    let file: String
    let tokens: [String]
    var id: String { route + "\u{1f}" + file }
}

private struct PageRow: View {
    let page: ListedPage
    let choose: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 0) {
                Text(page.route)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
                    .lineLimit(1)
                Text(page.file)
                    .font(OrionFont.ui(size: 12))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, OrionSpacing.xs)
            .padding(.vertical, OrionSpacing.xxs)
            .background(hovered ? OrionColorRole.surfaceStrong.resolve(in: scheme) : Color.clear, in: .rect(cornerRadius: OrionRadius.small))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel("\(page.route), \(page.file)")
    }
}

/// One field per `:param` or `*`. Return stores it and, after the last one, navigates.
private struct PageValuePrompt: View {
    let tokens: [String]
    let submit: ([String: String]) -> Void
    @State private var index = 0
    @State private var draft = ""
    @State private var values: [String: String] = [:]
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            Text(PageRoute.promptTitle(token))
                .font(OrionFont.ui(size: 13, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            TextField(token, text: $draft, prompt: Text(token))
                .textFieldStyle(.plain)
                .font(OrionFont.ui(size: 13))
                .autocorrectionDisabled()
                .padding(.horizontal, OrionSpacing.xs)
                .padding(.vertical, OrionSpacing.xxs)
                .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .rect(cornerRadius: OrionRadius.small))
                .overlay {
                    RoundedRectangle(cornerRadius: OrionRadius.small)
                        .strokeBorder(OrionColorRole.border.resolve(in: scheme), lineWidth: focused ? OrionSize.focusBorder : OrionSize.border)
                }
                .focused($focused)
                .onSubmit(advance)
        }
        .padding(OrionSpacing.sm)
        .frame(width: 220)
        .onAppear { focused = true }
    }

    private var token: String {
        tokens.indices.contains(index) ? tokens[index] : ""
    }

    private func advance() {
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, tokens.indices.contains(index) else { return }
        values[tokens[index]] = value
        draft = ""
        if index + 1 < tokens.count {
            index += 1
            focused = true
        } else {
            submit(values)
        }
    }
}
