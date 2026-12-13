# Canvas prototype flows: shared contract

Every plan for this feature (Part 1, 2 and 3) uses exactly these names, shapes and wire formats. Spec: `docs/superpowers/specs/2026-12-12-canvas-prototype-flows-design.md`. When a plan needs something new that crosses parts, add it here first.

## Mac (OrionAppCore, `apps/mac/Sources/OrionAppCore/`)

```swift
// Stream/StreamScreen.swift (Part 1)
public struct StreamScreenLink: Equatable, Sendable {
    public let label: String       // 1–80 chars
    public let targetKey: String   // matches ^[a-z][a-z0-9_-]{0,63}$
}
// StreamScreen gains (defaults keep old call sites compiling):
public let screenKey: String?            // nil when the screen has none
public let links: [StreamScreenLink]     // ≤ 40, malformed rows dropped

// Stream/StreamFlow.swift (Part 1 decodes; Part 2 web sends)
public struct StreamFlow: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case design, site }
    public enum Status: String, Sendable { case planning, building, ready, failed }
    public let id: String          // design_flows.id (uuid, lowercased)
    public let name: String
    public let kind: Kind
    public let status: Status
    public let starID: String?     // site flows only
    public let plan: FlowPlan
}
public struct FlowPlan: Equatable, Sendable {
    public enum Role: String, Sendable { case main, side }
    public struct Screen: Equatable, Sendable {
        public let key: String        // design: screen_key; site: route like "/products/[id]"
        public let name: String
        public let role: Role
        public let from: String?      // side screens only: key of the screen it hangs under
        public let purpose: String?   // design only
        public let samplePath: String? // site only
    }
    public struct Link: Equatable, Sendable { public let from: String; public let to: String; public let label: String }
    public let screens: [Screen]     // main screens in path order; first main = start
    public let links: [Link]
}
// StreamSnapshot gains: public let flows: [StreamFlow]  (default [])

// Canvas/PrototypeFlow.swift (Part 1)
public struct PrototypeFlow: Equatable, Sendable {
    public struct Node: Equatable, Sendable {
        public let key: String; public let name: String
        public let screenID: String?   // design: built StreamScreen id; nil until built / for site
        public let samplePath: String? // site
    }
    public struct SideNode: Equatable, Sendable { public let node: Node; public let from: String }
    public struct Edge: Equatable, Sendable { public let from: String; public let to: String; public let label: String; public let isSide: Bool }
    public let id: String; public let name: String; public let kind: StreamFlow.Kind
    public let main: [Node]; public let side: [SideNode]; public let edges: [Edge]
    public static func make(flow: StreamFlow, screens: [StreamScreen]) -> PrototypeFlow
}
```

Edge rule (`PrototypeFlow.make`): for design flows, edges come from the built screens' `links` whose `targetKey` is in the flow, using each link's label. Plan links are only used for a `from` screen that isn't built yet. For site flows, edges come from `plan.links`. `isSide` is true when the edge's `to` is a side node. Duplicate (from,to) pairs keep the first label.

## Board (Part 1)

- Flow card element: `kind == .embeddable`, `link = "orion-flow://" + flowID`.
- `BoardFactory.flowLinkPrefix = "orion-flow://"`, `BoardFactory.flowID(fromLink:) -> String?` (valid uuid only, lowercased), `BoardFactory.flowCard(flowID:rect:ids:) -> BoardElement`.
- `customData` keys on a flow card: `orionFlowExpanded` (bool), `orionFlowOpenSides` ([string] of node keys), `orionFlowShown` (string node key, nil = start), `orionFlowFoldedWidth` / `orionFlowFoldedHeight` (numbers).
- `FlowCardLayer` draws the header, folded and expanded states for both kinds. The folded content for `.site` cards goes through `FlowCardSiteContent`, a SwiftUI view type that Part 1 creates as a placeholder (it shows the node's name centred) and Part 3 fills in.

## Web ↔ Mac bridge (`window.__orionStream`, Part 2 and Part 3)

```ts
// Part 2
designFlow({ roomId, instruction, docTitle?, docText? })
  -> { status: "queued", flowId, taskId } | { status: "error", message }
designFlowStatus({ roomId, flowId })
  -> { status: "planning" } | { status: "building", ready: number, total: number }
   | { status: "ready", flowId } | { status: "error", message }
// Part 3
saveSiteFlows({ roomId, starId, flows: Array<{ name, plan }> }) -> { status: "saved" } | { status: "error" }
```

The stream snapshot (`postToNative({type:"stream", ...})`) gains:

- `screens[].screenKey: string | null` and `screens[].links: {label, targetKey}[]` (Part 1, task 1a);
- `flows: {id, name, kind, status, starId, plan}[]` (Part 2).

## Database (Part 2)

The `design_flows` table, with columns as in spec 2a. `plan` jsonb has the same shape as `FlowPlan`: `{screens:[{key,name,role,from,purpose,samplePath}], links:[{from,to,label}]}`; missing optional fields are null. RPCs: `create_design_flow_plan`, `start_design_flow_build`, `save_site_flows`. New ai task kind: `design_flow_plan`.

## Rules for every task

- Swift: no force unwraps, `try!`, `fatalError`, `print` or `AnyView`. Use the OrionDesignSystem tokens (`OrionColorRole`, `OrionSpacing`, `OrionFont`, `OrionRadius`, `OrionSize`). No raw hex or point literals where a token exists.
- Mac tests: `cd apps/mac && swift test --no-parallel --filter <Suite>`; the full suite runs before the PR.
- Web: `pnpm --filter @meld/web exec vitest run <file>`; connector: `pnpm --filter @meld/connector exec vitest run <file>`; prototype package: `pnpm --filter @meld/prototype exec vitest run <file>`.
- Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`; executors running another model use their own model name in that line.

## Additions from the Part 2 plan (2026-12-13, binding)

- `design_flows.side_build_task_id uuid null` (main and side batches claim separately).
- `create_design_flow_plan(target_room_id, target_device_id, target_provider, target_instruction)` → `{flowId, taskId}`.
- `start_design_flow_build(target_flow_id, target_batch 'main'|'side', target_name, target_plan, target_screen_name, target_instruction)` → `{taskId, claimed}`.
- `finish_design_flow(flow, 'ready'|'failed')` and `read_design_flow_state(flow)` (security invoker).
- `save_site_flows` returns `{status:'saved', flowIds}` and raises `invalid_site_flows`. It takes at most 4 flows, each with 1–12 screens and up to 40 links.
- `designFlowStatus`:
  - `building` adds `name`;
  - `ready` is `{status:"ready", flowId, name, screenIds, total}`.
- A partially built flow is stored as `failed`. The Mac still places its card once the first main screen exists.
- `design_flow_plan` tasks are private to their requester. The `design_screen_generate` prompt version moves to v6.
- `@meld/contracts` exports `DesignFlowPlanResultSchema`, `StoredFlowPlanSchema`, `toStoredFlowPlan`, `flowPlanProblems` and the `DESIGN_FLOW_*` limits.
