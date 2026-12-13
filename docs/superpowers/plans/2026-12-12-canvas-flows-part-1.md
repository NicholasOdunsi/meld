# Canvas Prototype Flows, Part 1: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the buttons in Canvas screens work when you press ▶ (the frame swaps to the linked screen in place, with ‹ back). Add the data model, layout and board element for flow cards, and place one card per stored flow.

**Architecture:** The web stream gains each screen's `screenKey` and `links`. The legacy preview harness posts `goto` for targets that aren't in its one-screen document. On the Mac, a pure `ScreenPlayRoute` (OrionAppCore) tracks the back stack, and `LiveScreenHost` swaps the live session inside the same board element. Flows are pure data (`StreamFlow` → `PrototypeFlow`) laid out by a pure `FlowMapLayout`. A flow card is an `embeddable` element with an `orion-flow://<uuid>` link and its state in `customData`. `FlowCardLayer` draws the card's header and its open map, and `BoardScreenFrames.missing` places the cards.

**Tech Stack:** Swift 6.2 (SwiftPM, Swift Testing, SwiftUI/AppKit, macOS 26), OrionDesignSystem tokens; TypeScript (Next.js server actions, zod 4, vitest, jsdom) in `apps/web` and `packages/prototype`.

**Spec:** `docs/superpowers/specs/2026-12-12-canvas-prototype-flows-design.md` (sections 1a–1g).
**Shared contract (names and shapes are binding):** `docs/superpowers/plans/2026-12-12-canvas-flows-contract.md`.

## Global Constraints

- Mac app only. The web Canvas stays as it is. The only web changes are the stream rows (1a) and the preview harness (1b).
- Swift: no force unwraps, `try!`, `fatalError`, `print` or `AnyView`. Use OrionDesignSystem tokens (`OrionColorRole`, `OrionSpacing`, `OrionFont`, `OrionTextStyle`, `OrionRadius`, `OrionSize`). No raw hex or point literals where a token exists.
- Swift style: short doc comments in plain English; `@MainActor @Observable final class` for models, with `@ObservationIgnored` on closures and plumbing, as in `LiveScreenSession.swift`.
- Mac tests: `cd apps/mac && swift test --no-parallel --filter <Suite>`. Web: `pnpm --filter @meld/web exec vitest run <file>`. Prototype: `pnpm --filter @meld/prototype exec vitest run <file>`. Paths given to vitest are relative to the package folder.
- Screen key format everywhere: `^[a-z][a-z0-9_-]{0,63}$` (`BoardDocument.isValidScreenID` in Swift).
- Links: at most 40 per screen, label 1–80 characters (UTF-16 units), malformed rows dropped.
- Back stack: at most 50 entries, oldest dropped first.
- Dead link copy, exactly: `That button doesn't lead anywhere yet`
- Flow card copy, exactly: `See full flow`, `Fold`, `+N more`, `N screens` (`1 screen`), `Not built`.
- Map: main gap = 0.55 × node width; side nodes at 0.8 × scale; main arrows at 62% of node height; main labels 14 pt above the edge midpoint; labels hidden below zoom 0.4. Main lines are `OrionColorRole.accent`, 2 pt. Side lines are `OrionColorRole.textSecondary` at 45%, dashed 5/5.
- A flow has at most 12 screens.
- Flow card element: `kind == .embeddable`, `link = "orion-flow://" + flowID` (lowercased uuid). `customData` keys: `orionFlowExpanded`, `orionFlowOpenSides`, `orionFlowShown`, `orionFlowFoldedWidth`, `orionFlowFoldedHeight`.
- Expand, fold and opening a chip are each one `store.edit` (one undo step).
- Every commit message ends with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Executors running another model put their own model name in that line.
- Don't merge. One branch, one PR, stacked on PR #68's branch, as the spec says.

---

## File Structure

| File | Task | Responsibility |
|---|---|---|
| `apps/web/src/features/native/screen-links.ts` (new) | 1 | Pure: which links a screen version makes (legacy actions + layout actions, or html/react `links`) |
| `apps/web/src/features/native/screen-feed.ts` | 1 | Reads `screen_key`, the current version's actions/links and the layout's actions |
| `apps/web/src/features/native/bridge.ts` | 1 | `StreamScreenLink` type; `StreamScreen.screenKey/links` |
| `apps/web/src/features/native/stream-snapshot.ts` | 1 | Passes `screenKey`/`links` into each stream row |
| `apps/mac/Sources/OrionAppCore/Stream/StreamScreen.swift` | 2 | `StreamScreenLink`; `StreamScreen.screenKey/links` |
| `apps/mac/Sources/OrionAppCore/Stream/StreamSnapshot.swift` | 2, 6 | Decodes the new screen fields (2) and `flows` (6) |
| `packages/prototype/src/compose-layout.ts` | 3 | Per-action screen-key table beside the route table |
| `packages/prototype/src/prototype-document.ts` | 3 | Embeds `meld-route-keys`; the harness posts `goto` |
| `apps/mac/Sources/OrionAppCore/Canvas/ScreenPlayRoute.swift` (new) | 4 | Pure: current screen, back stack, key resolution, letterbox maths |
| `apps/mac/Sources/Orion/Canvas/Live/LiveScreenSession.swift` | 5 | Session forwards `goto`; host follows it in place, back, stop, letterbox size |
| `apps/mac/Sources/Orion/Canvas/Live/ScreenPlayLayer.swift` | 5 | ‹ back button on the frame's header row |
| `apps/mac/Sources/Orion/Canvas/NativeCanvasView.swift` | 5, 9 | Letterboxed live page (5); flow card layer and hooks (9) |
| `apps/mac/Sources/OrionAppCore/Stream/StreamFlow.swift` (new) | 6 | `StreamFlow`, `FlowPlan`, decoding |
| `apps/mac/Sources/OrionAppCore/Canvas/PrototypeFlow.swift` (new) | 6 | `PrototypeFlow.make` (edge rule) plus helpers |
| `apps/mac/Sources/OrionAppCore/Canvas/FlowMapLayout.swift` (new) | 7 | Pure full-flow layout |
| `apps/mac/Sources/OrionAppCore/Canvas/BoardFactory.swift` | 8 | `flowLinkPrefix`, `flowID(fromLink:)`, `flowCard(flowID:rect:ids:)` |
| `apps/mac/Sources/OrionAppCore/Canvas/FlowCardState.swift` (new) | 8 | Card state in `customData`; expand/fold/chip shifting |
| `apps/mac/Sources/Orion/Canvas/Live/FlowCardLayer.swift` (new) | 9 | `FlowCards` helpers, `FlowCardPlacement`, `FlowCardLayer`, `FlowCardHeader` |
| `apps/mac/Sources/Orion/Canvas/Live/FlowMapView.swift` (new) | 9 | Draws an open card's map |
| `apps/mac/Sources/Orion/Canvas/Live/FlowCardSiteContent.swift` (new) | 9 | Placeholder for site cards (Part 3 fills it) |
| `apps/mac/Sources/Orion/Canvas/BoardRenderer.swift` | 9 | Folded flow card draws its shown screen; an open one draws nothing |
| `apps/mac/Sources/Orion/Canvas/NativeCanvas.swift` | 10 | Placement skips flow screens and adds cards; focus finds the card |

## Order and parallel groups

| Wave | Tasks (parallel within a wave) | Spec |
|---|---|---|
| 1 | **Task 1** (web stream) ‖ **Task 2** (Mac decode) | 1a |
| 2 | **Task 3** (harness goto) ‖ **Task 4** (ScreenPlayRoute) ‖ **Task 6** (flow model) ‖ **Task 8** (flow card element) | 1b, 1c, 1d, 1f-core |
| 3 | **Task 5** (host follows goto; needs 2, 4) ‖ **Task 7** (FlowMapLayout; needs 6) | 1c, 1e |
| 4 | **Task 9** (FlowCardLayer; needs 5, 6, 7, 8) | 1f |
| 5 | **Task 10** (placement; needs 6, 8, 9) | 1g |

Task 8 depends on nothing and may start in wave 1. It sits in wave 2 to keep the spec's order.

---

### Task 1: Web stream rows carry `screenKey` and `links` (1a, web)

**Files:**
- Create: `apps/web/src/features/native/screen-links.ts`
- Create: `apps/web/src/features/native/screen-links.test.ts`
- Modify: `apps/web/src/features/native/screen-feed.ts` (whole file shown below)
- Modify: `apps/web/src/features/native/bridge.ts:92-98`
- Modify: `apps/web/src/features/native/stream-snapshot.ts:149-158`
- Modify: `apps/web/src/features/native/stream-snapshot.test.ts` (one new test at the end of the `describe`)
- Modify: `apps/web/src/features/native/stream-activity.test.ts:25-28`

**Interfaces:**
- Consumes: nothing new.
- Produces: `ScreenLink = { label: string; targetKey: string }`, `screenLinks(input: ScreenLinkInput): ScreenLink[]`, `SCREEN_LINKS_MAX = 40`, `SCREEN_LINK_LABEL_MAX = 80`. `ScreenFeedRow.screenKey?: string | null`, `ScreenFeedRow.links?: ScreenLink[]`. `StreamScreen.screenKey: string | null`, `StreamScreen.links: StreamScreenLink[]`. On the wire: `screens[].screenKey`, `screens[].links[{label,targetKey}]`.

- [ ] **Step 1: Write the failing test for the pure helper**

Create `apps/web/src/features/native/screen-links.test.ts`:

```ts
import { describe, expect, it } from "vitest";
import { SCREEN_LINKS_MAX, screenLinks } from "./screen-links";

const none = new Map<string, string>();

describe("screenLinks", () => {
  it("takes a legacy screen's own and layout actions that name a screen key", () => {
    expect(screenLinks({
      sourceKind: "legacy",
      actions: [
        { label: "Get started", targetScreenKey: "signup" },
        { label: "Help", targetScreenKey: null },
        { label: "Later" },
      ],
      layoutActions: [{ label: "Home", targetScreenKey: "home" }],
      links: [],
      nameByKey: none,
    })).toEqual([
      { label: "Get started", targetKey: "signup" },
      { label: "Home", targetKey: "home" },
    ]);
  });

  it("names an html or react link after the screen it opens", () => {
    expect(screenLinks({
      sourceKind: "react",
      actions: [],
      layoutActions: [],
      links: ["settings", "missing"],
      nameByKey: new Map([["settings", "Settings"]]),
    })).toEqual([
      { label: "Settings", targetKey: "settings" },
      { label: "missing", targetKey: "missing" },
    ]);
  });

  it("drops bad keys and blank labels, trims labels to 80 and keeps at most 40", () => {
    expect(screenLinks({
      sourceKind: "legacy",
      actions: [
        { label: "x".repeat(120), targetScreenKey: "ok" },
        { label: "   ", targetScreenKey: "ok2" },
        { label: "Bad", targetScreenKey: "Bad Key" },
      ],
      layoutActions: [],
      links: [],
      nameByKey: none,
    })).toEqual([{ label: "x".repeat(80), targetKey: "ok" }]);
    const many = Array.from({ length: 60 }, (_, index) => ({ label: `L${index}`, targetScreenKey: `k${index}` }));
    expect(screenLinks({ sourceKind: "legacy", actions: many, layoutActions: [], links: [], nameByKey: none }))
      .toHaveLength(SCREEN_LINKS_MAX);
  });

  it("keeps one copy of a repeated link", () => {
    expect(screenLinks({
      sourceKind: "html",
      actions: [],
      layoutActions: [],
      links: ["a", "a"],
      nameByKey: new Map([["a", "A"]]),
    })).toEqual([{ label: "A", targetKey: "a" }]);
  });
});
```

- [ ] **Step 2: Run it to verify it fails**

Run: `pnpm --filter @meld/web exec vitest run src/features/native/screen-links.test.ts`
Expected: FAIL. The module `./screen-links` can't be resolved.

- [ ] **Step 3: Write the helper**

Create `apps/web/src/features/native/screen-links.ts`:

```ts
// The links a screen's buttons make to other screens, as the Mac stream reads
// them. Pure: the feed reads the rows, this decides which links count.

export type ScreenLink = { label: string; targetKey: string };

export const SCREEN_LINKS_MAX = 40;
export const SCREEN_LINK_LABEL_MAX = 80;
const SCREEN_KEY = /^[a-z][a-z0-9_-]{0,63}$/;

export type LinkAction = { label: string; targetScreenKey?: string | null };

export type ScreenLinkInput = {
  sourceKind: "legacy" | "html" | "react";
  // The version's own actions (legacy screens).
  actions: readonly LinkAction[];
  // The shared layout's actions, when the screen sits in one (legacy screens).
  layoutActions: readonly LinkAction[];
  // design_screen_versions.links (html and react screens).
  links: readonly string[];
  // Each screen key in the room to its screen's name.
  nameByKey: ReadonlyMap<string, string>;
};

export function screenLinks(input: ScreenLinkInput): ScreenLink[] {
  const out: ScreenLink[] = [];
  const seen = new Set<string>();
  const add = (label: string, targetKey: string) => {
    const trimmed = label.trim().slice(0, SCREEN_LINK_LABEL_MAX).trim();
    if (!trimmed || !SCREEN_KEY.test(targetKey) || out.length >= SCREEN_LINKS_MAX) return;
    const id = `${targetKey}\u0000${trimmed}`;
    if (seen.has(id)) return;
    seen.add(id);
    out.push({ label: trimmed, targetKey });
  };
  if (input.sourceKind === "legacy") {
    for (const action of [...input.actions, ...input.layoutActions]) {
      if (action.targetScreenKey) add(action.label, action.targetScreenKey);
    }
  } else {
    for (const key of input.links) add(input.nameByKey.get(key)?.trim() || key, key);
  }
  return out;
}
```

- [ ] **Step 4: Run it to verify it passes**

Run: `pnpm --filter @meld/web exec vitest run src/features/native/screen-links.test.ts`
Expected: PASS (4 tests).

- [ ] **Step 5: Write the failing stream-snapshot test**

In `apps/web/src/features/native/stream-snapshot.test.ts`, add this test as the last test inside `describe("buildStreamSnapshot", ...)`, just before the file's final `});`:

```ts
  it("carries each screen's key and the links its buttons make", () => {
    const snapshot = buildStreamSnapshot({
      ...base,
      screenRows: [
        { id: "s1", name: "Welcome", state: "built", updating: false, currentVersionId: "v1", formFactor: "mobile",
          createdAt: "2026-11-15T10:00:00.000Z", screenKey: "welcome",
          links: [{ label: "Get started", targetKey: "signup" }] },
        { id: "s2", name: "Old", state: "built", updating: false, currentVersionId: "v2", formFactor: "mobile",
          createdAt: "2026-11-15T10:01:00.000Z" },
      ],
    });
    expect(snapshot.screens.map((screen) => [screen.id, screen.screenKey, screen.links])).toEqual([
      ["s1", "welcome", [{ label: "Get started", targetKey: "signup" }]],
      ["s2", null, []],
    ]);
  });
```

- [ ] **Step 6: Run it to verify it fails**

Run: `pnpm --filter @meld/web exec vitest run src/features/native/stream-snapshot.test.ts`
Expected: FAIL. The new test gets `undefined` for `screenKey`/`links`, and the TS types don't have the fields yet.

- [ ] **Step 7: Add the types and the mapping**

In `apps/web/src/features/native/bridge.ts`, replace:

```ts
export type StreamScreen = {
  id: string; name: string; state: "building" | "built" | "failed";
  versionId: string | null; formFactor: "mobile" | "tablet" | "desktop";
  createdAt: string; updating: boolean;
  /** The Star whose reply asked for this screen, when known. */
  starId?: string | null;
};
```

with:

```ts
/** One button on a screen that opens another screen, by that screen's key. */
export type StreamScreenLink = { label: string; targetKey: string };

export type StreamScreen = {
  id: string; name: string; state: "building" | "built" | "failed";
  versionId: string | null; formFactor: "mobile" | "tablet" | "desktop";
  createdAt: string; updating: boolean;
  /** The Star whose reply asked for this screen, when known. */
  starId?: string | null;
  /** The key other screens' buttons use to open this one, when it has one. */
  screenKey: string | null;
  /** Where this screen's buttons lead (at most 40). */
  links: StreamScreenLink[];
};
```

In `apps/web/src/features/native/stream-snapshot.ts`, replace:

```ts
    updating: row.updating,
    starId: starForMessage(row.sourceMessageId),
    }];
```

with:

```ts
    updating: row.updating,
    starId: starForMessage(row.sourceMessageId),
    screenKey: row.screenKey ?? null,
    links: row.links ?? [],
    }];
```

In `apps/web/src/features/native/stream-activity.test.ts`, replace:

```ts
    const building: StreamScreen = {
      id: "s1", name: "Balance", state: "building", versionId: null, formFactor: "mobile",
      createdAt: "2026-11-15T10:00:00.000Z", updating: false,
    };
```

with:

```ts
    const building: StreamScreen = {
      id: "s1", name: "Balance", state: "building", versionId: null, formFactor: "mobile",
      createdAt: "2026-11-15T10:00:00.000Z", updating: false, screenKey: null, links: [],
    };
```

- [ ] **Step 8: Read the keys and links in the feed**

Replace the whole of `apps/web/src/features/native/screen-feed.ts` with:

```ts
"use server";

import { z } from "zod";
import { isRoomFakeEnabled } from "@/features/rooms/e2e-gate";
import { createClient } from "@/lib/supabase/server";
import { screenLinks, type LinkAction, type ScreenLink } from "./screen-links";

export type ScreenFeedRow = {
  id: string;
  name: string;
  state: "empty" | "built";
  updating: boolean;
  currentVersionId: string | null;
  formFactor: "mobile" | "tablet" | "desktop";
  createdAt: string;
  generationTaskId?: string | null;
  /** The Orion reply that proposed this screen; links it to a Star. */
  sourceMessageId?: string | null;
  /** The key other screens' buttons use to open this one. */
  screenKey?: string | null;
  /** Where this screen's buttons lead, by screen key. */
  links?: ScreenLink[];
};

const Row = z.object({
  id: z.string().uuid(),
  name: z.string(),
  state: z.enum(["empty", "built"]),
  updating: z.boolean(),
  current_version_id: z.string().uuid().nullable(),
  form_factor: z.enum(["mobile", "tablet", "desktop"]),
  created_at: z.string(),
  screen_key: z.string().nullable(),
  layout_id: z.string().uuid().nullable(),
});

const LinkActionRow = z.object({ label: z.string(), targetScreenKey: z.string().nullable().optional() });

const VersionRow = z.object({
  id: z.string().uuid(),
  screen_id: z.string().uuid(),
  actions_json: z.array(LinkActionRow).catch([]),
  source_kind: z.enum(["legacy", "html", "react"]).catch("legacy"),
  links: z.array(z.string()).nullable().catch([]),
});

const LayoutRow = z.object({ id: z.string().uuid(), current_version_id: z.string().uuid().nullable() });
const LayoutVersionRow = z.object({
  id: z.string().uuid(),
  layout_id: z.string().uuid(),
  actions_json: z.array(LinkActionRow).catch([]),
});

type Supabase = Awaited<ReturnType<typeof createClient>>;
type FeedRow = z.infer<typeof Row>;

// The current version of each screen: its actions (legacy) or its links (html/react).
// A failed read only means no links.
async function readVersions(supabase: Supabase, roomId: string, rows: FeedRow[]) {
  const byId = new Map<string, z.infer<typeof VersionRow>>();
  const ids = rows.flatMap((row) => (row.current_version_id ? [row.current_version_id] : []));
  if (ids.length === 0) return byId;
  const { data, error } = await supabase
    .from("design_screen_versions")
    .select("id,screen_id,actions_json,source_kind,links")
    .eq("room_id", roomId)
    .in("id", ids);
  if (error) return byId;
  const parsed = z.array(VersionRow).safeParse(data ?? []);
  if (parsed.success) for (const version of parsed.data) byId.set(version.id, version);
  return byId;
}

// Each shared layout's own actions (its nav links), by layout id. A failed read only means no layout links.
async function readLayoutActions(supabase: Supabase, roomId: string, rows: FeedRow[]) {
  const byLayout = new Map<string, LinkAction[]>();
  const layoutIds = [...new Set(rows.flatMap((row) => (row.layout_id ? [row.layout_id] : [])))];
  if (layoutIds.length === 0) return byLayout;
  const { data: layouts, error } = await supabase
    .from("design_layouts")
    .select("id,current_version_id")
    .eq("room_id", roomId)
    .is("deleted_at", null)
    .in("id", layoutIds);
  if (error) return byLayout;
  const parsedLayouts = z.array(LayoutRow).safeParse(layouts ?? []);
  if (!parsedLayouts.success) return byLayout;
  const versionIds = parsedLayouts.data.flatMap((layout) => (layout.current_version_id ? [layout.current_version_id] : []));
  if (versionIds.length === 0) return byLayout;
  const { data: versions, error: versionError } = await supabase
    .from("design_layout_versions")
    .select("id,layout_id,actions_json")
    .eq("room_id", roomId)
    .in("id", versionIds);
  if (versionError) return byLayout;
  const parsedVersions = z.array(LayoutVersionRow).safeParse(versions ?? []);
  if (!parsedVersions.success) return byLayout;
  const current = new Map(parsedLayouts.data.map((layout) => [layout.id, layout.current_version_id] as const));
  for (const version of parsedVersions.data) {
    if (current.get(version.layout_id) === version.id) byLayout.set(version.layout_id, version.actions_json);
  }
  return byLayout;
}

export async function listRoomScreenFeed(roomId: string): Promise<ScreenFeedRow[]> {
  if (!z.string().uuid().safeParse(roomId).success) return [];
  try {
    if (isRoomFakeEnabled()) {
      const { fakeListRoomDesignScreens } = await import("@/features/rooms/e2e-fake");
      const rows = await fakeListRoomDesignScreens(roomId);
      return rows.map((row) => ({
        id: row.id, name: row.name, state: row.state, updating: row.updating,
        currentVersionId: row.current_version_id, formFactor: "mobile" as const,
        createdAt: new Date(0).toISOString(), screenKey: null, links: [],
      }));
    }
    const supabase = await createClient(new Headers());
    const { data, error } = await supabase
      .from("design_screens")
      .select("id,name,state,updating,current_version_id,form_factor,created_at,screen_key,layout_id")
      .eq("room_id", roomId)
      .is("deleted_at", null)
      .order("created_at", { ascending: true });
    if (error) return [];
    const parsed = z.array(Row).safeParse(data ?? []);
    if (!parsed.success) return [];
    // The generation table is participant-scoped. This association lets the
    // stream distinguish a build in progress from an empty flow placeholder.
    const { data: generations, error: generationError } = await supabase
      .from("design_screen_generations")
      .select("screen_id,task_id,created_at")
      .eq("room_id", roomId)
      .order("created_at", { ascending: true });
    const generationByScreen = new Map<string, string>();
    if (!generationError) {
      const generationRows = z.array(z.object({ screen_id: z.string().uuid(), task_id: z.string().uuid(), created_at: z.string() })).safeParse(generations ?? []);
      if (generationRows.success) {
        for (const generation of generationRows.data) generationByScreen.set(generation.screen_id, generation.task_id);
      }
    }
    // Which Orion reply asked for each screen. A failure only means no Star link.
    const sourceByScreen = new Map<string, string>();
    const { data: sources, error: sourceError } = await supabase
      .rpc("list_design_screen_sources", { target_room_id: roomId });
    if (!sourceError) {
      const sourceRows = z.array(z.object({ screen_id: z.string().uuid(), message_id: z.string().uuid() })).safeParse(sources ?? []);
      if (sourceRows.success) for (const source of sourceRows.data) sourceByScreen.set(source.screen_id, source.message_id);
    }
    const versions = await readVersions(supabase, roomId, parsed.data);
    const layoutActions = await readLayoutActions(supabase, roomId, parsed.data);
    const nameByKey = new Map(parsed.data.flatMap((row) => (row.screen_key ? [[row.screen_key, row.name] as const] : [])));
    return parsed.data.map((row) => {
      const version = row.current_version_id ? versions.get(row.current_version_id) : undefined;
      const links = version && version.screen_id === row.id
        ? screenLinks({
          sourceKind: version.source_kind,
          actions: version.actions_json,
          layoutActions: row.layout_id ? layoutActions.get(row.layout_id) ?? [] : [],
          links: version.links ?? [],
          nameByKey,
        })
        : [];
      return {
        id: row.id, name: row.name, state: row.state, updating: row.updating,
        currentVersionId: row.current_version_id, formFactor: row.form_factor,
        createdAt: row.created_at,
        generationTaskId: generationByScreen.get(row.id) ?? null,
        sourceMessageId: sourceByScreen.get(row.id) ?? null,
        screenKey: row.screen_key,
        links,
      };
    });
  } catch {
    return [];
  }
}
```

- [ ] **Step 9: Run the web tests and the type check**

Run: `pnpm --filter @meld/web exec vitest run src/features/native/screen-links.test.ts src/features/native/stream-snapshot.test.ts src/features/native/stream-activity.test.ts src/features/native/native-stream-bridge.test.tsx`
Expected: PASS, every test in all four files.

Run: `pnpm --filter @meld/web exec tsc --noEmit`
Expected: exits 0 with no errors. If another file builds a `StreamScreen` literal and fails, add `screenKey: null, links: []` to it.

- [ ] **Step 10: Commit**

```bash
git add apps/web/src/features/native/screen-links.ts apps/web/src/features/native/screen-links.test.ts \
  apps/web/src/features/native/screen-feed.ts apps/web/src/features/native/bridge.ts \
  apps/web/src/features/native/stream-snapshot.ts apps/web/src/features/native/stream-snapshot.test.ts \
  apps/web/src/features/native/stream-activity.test.ts
git commit -m "Stream screens carry their key and where their buttons lead

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: Mac decodes `screenKey` and `links` (1a, Mac)

**Files:**
- Modify: `apps/mac/Sources/OrionAppCore/Stream/StreamScreen.swift:1-32`
- Modify: `apps/mac/Sources/OrionAppCore/Stream/StreamSnapshot.swift` (the `screens` decode inside `decode`)
- Test: `apps/mac/Tests/OrionAppCoreTests/StreamSnapshotTests.swift`

**Interfaces:**
- Consumes: wire rows `screens[].screenKey: string|null`, `screens[].links: [{label,targetKey}]` (Task 1).
- Produces (contract): `public struct StreamScreenLink { public let label: String; public let targetKey: String; public init(label:targetKey:) }`. `StreamScreen.screenKey: String?` and `StreamScreen.links: [StreamScreenLink]`. New init parameters `screenKey: String? = nil, links: [StreamScreenLink] = []` come after `starID`. Also `StreamScreenLink.maxPerScreen = 40` and `StreamScreenLink.maxLabel = 80`.

- [ ] **Step 1: Write the failing tests**

Add these two tests inside `struct StreamSnapshotTests` in `apps/mac/Tests/OrionAppCoreTests/StreamSnapshotTests.swift`, just after `decodesScreensAndActivity`:

```swift
    @Test func decodesScreenKeysAndLinks() throws {
        let fields: [String: Any] = [
            "roomId": "r1", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "screens": [
                ["id": "s1", "name": "Welcome", "state": "built", "versionId": "v1", "formFactor": "mobile",
                 "createdAt": "2026-11-15T10:05:00.000Z", "screenKey": "welcome",
                 "links": [
                    ["label": "Get started", "targetKey": "signup"],
                    ["label": "  ", "targetKey": "blank"],
                    ["label": String(repeating: "x", count: 81), "targetKey": "long"],
                    ["label": "Bad", "targetKey": "Bad Key"],
                    ["label": "No key"],
                 ]],
                ["id": "s2", "name": "Old", "state": "built", "versionId": "v2", "formFactor": "mobile",
                 "createdAt": "2026-11-15T10:06:00.000Z"],
                ["id": "s3", "name": "Odd", "state": "built", "versionId": "v3", "formFactor": "mobile",
                 "createdAt": "2026-11-15T10:07:00.000Z", "screenKey": "Not A Key", "links": "nope"],
            ],
        ]
        let snapshot = try #require(StreamSnapshot.decode(fields))
        #expect(snapshot.screens[0].screenKey == "welcome")
        #expect(snapshot.screens[0].links == [StreamScreenLink(label: "Get started", targetKey: "signup")])
        #expect(snapshot.screens[1].screenKey == nil)
        #expect(snapshot.screens[1].links.isEmpty)
        #expect(snapshot.screens[2].screenKey == nil)
        #expect(snapshot.screens[2].links.isEmpty)
    }

    @Test func keepsAtMostFortyLinksPerScreen() throws {
        let links: [[String: Any]] = (0..<60).map { ["label": "L\($0)", "targetKey": "k\($0)"] }
        let fields: [String: Any] = [
            "roomId": "r1", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "screens": [["id": "s1", "name": "Hub", "state": "built", "versionId": "v1", "formFactor": "desktop",
                         "createdAt": "2026-11-15T10:05:00.000Z", "screenKey": "hub", "links": links]],
        ]
        let snapshot = try #require(StreamSnapshot.decode(fields))
        #expect(snapshot.screens[0].links.count == 40)
        #expect(snapshot.screens[0].links.last?.targetKey == "k39")
    }
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd apps/mac && swift test --no-parallel --filter StreamSnapshotTests`
Expected: FAIL to compile. `StreamScreenLink` and `screenKey` don't exist.

- [ ] **Step 3: Add the type and fields**

In `apps/mac/Sources/OrionAppCore/Stream/StreamScreen.swift`, replace:

```swift
public struct StreamScreen: Identifiable, Equatable, Sendable {
    public enum State: String, Sendable { case building, built, failed }
    public let id: String
    public let name: String
    public let state: State
    public let versionID: String?
    public let formFactor: String
    public let createdAt: Date
    public let updating: Bool
    /// The Star whose reply asked for this screen, when known.
    public let starID: String?

    public init(id: String, name: String, state: State, versionID: String?, formFactor: String,
                createdAt: Date, updating: Bool, starID: String? = nil) {
        self.id = id; self.name = name; self.state = state; self.versionID = versionID
        self.formFactor = formFactor; self.createdAt = createdAt; self.updating = updating; self.starID = starID
    }
```

with:

```swift
/// One button on a screen that opens another screen, by that screen's key.
public struct StreamScreenLink: Equatable, Sendable {
    public static let maxPerScreen = 40
    public static let maxLabel = 80

    public let label: String
    public let targetKey: String

    public init(label: String, targetKey: String) {
        self.label = label; self.targetKey = targetKey
    }

    /// The links the web sent for one screen. A row with a blank or long label, or a bad key, is dropped.
    static func decodeList(_ value: Any?) -> [StreamScreenLink] {
        let rows = value as? [[String: Any]] ?? []
        let links = rows.compactMap { row -> StreamScreenLink? in
            guard let label = row["label"] as? String,
                  !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  label.utf16.count <= maxLabel,
                  let key = row["targetKey"] as? String, BoardDocument.isValidScreenID(key) else { return nil }
            return StreamScreenLink(label: label, targetKey: key)
        }
        return Array(links.prefix(maxPerScreen))
    }

    /// A screen's own key, or nil when it has none or it isn't a valid key.
    static func decodeKey(_ value: Any?) -> String? {
        guard let key = value as? String, BoardDocument.isValidScreenID(key) else { return nil }
        return key
    }
}

public struct StreamScreen: Identifiable, Equatable, Sendable {
    public enum State: String, Sendable { case building, built, failed }
    public let id: String
    public let name: String
    public let state: State
    public let versionID: String?
    public let formFactor: String
    public let createdAt: Date
    public let updating: Bool
    /// The Star whose reply asked for this screen, when known.
    public let starID: String?
    /// The key other screens' buttons use to open this one. Nil when it has none.
    public let screenKey: String?
    /// Where this screen's buttons lead, by screen key.
    public let links: [StreamScreenLink]

    public init(id: String, name: String, state: State, versionID: String?, formFactor: String,
                createdAt: Date, updating: Bool, starID: String? = nil,
                screenKey: String? = nil, links: [StreamScreenLink] = []) {
        self.id = id; self.name = name; self.state = state; self.versionID = versionID
        self.formFactor = formFactor; self.createdAt = createdAt; self.updating = updating; self.starID = starID
        self.screenKey = screenKey; self.links = links
    }
```

In `apps/mac/Sources/OrionAppCore/Stream/StreamSnapshot.swift`, replace:

```swift
                                updating: row["updating"] as? Bool ?? false,
                                starID: (row["starId"] as? String).flatMap { $0.isEmpty ? nil : $0 })
```

with:

```swift
                                updating: row["updating"] as? Bool ?? false,
                                starID: (row["starId"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                                screenKey: StreamScreenLink.decodeKey(row["screenKey"]),
                                links: StreamScreenLink.decodeList(row["links"]))
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd apps/mac && swift test --no-parallel --filter StreamSnapshotTests`
Expected: PASS, all tests in the suite. The older ones still pass because old payloads decode with `screenKey == nil` and `links == []`.

Run: `cd apps/mac && swift build`
Expected: builds, because the existing `StreamScreen(...)` call sites still compile.

- [ ] **Step 5: Commit**

```bash
git add apps/mac/Sources/OrionAppCore/Stream/StreamScreen.swift apps/mac/Sources/OrionAppCore/Stream/StreamSnapshot.swift \
  apps/mac/Tests/OrionAppCoreTests/StreamSnapshotTests.swift
git commit -m "Mac reads each screen's key and links from the stream

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: Legacy preview harness posts `goto` (1b)

**Files:**
- Modify: `packages/prototype/src/compose-layout.ts:34-73`
- Modify: `packages/prototype/src/prototype-document.ts` (HARNESS and `buildPrototypeDocument`)
- Test: `packages/prototype/src/compose-layout.test.ts`, `packages/prototype/src/prototype-document.harness.test.ts`

**Background:** `buildFramePreviewDoc` (apps/web/src/features/canvas/screen-preview-doc.ts) builds a one-screen document from `CanvasScreen.preview.actions` and `screen.layout.actions`. `canvas-screen-reader.ts` resolves both with `resolveActionTargets`, so every action already has `targetScreenKey`. `composeScreen` only keeps `targetScreenId` in `routes`. This task keeps a second per-action table, `keys`, embedded as `<script type="application/json" id="meld-route-keys">`. When the target isn't in the document, the harness posts `{source:"orion-frame", type:"goto", screenKey}` to `window.parent`. In the Mac's top-level WKWebView, `window.parent === window`. The Mac bridge script listens for `message` on that window, so the post must **not** be guarded by `window.parent !== window`. The web frame bridge (`frame-document.ts`) posts the same way.

**Interfaces:**
- Consumes: `PrototypeScreen.actions[].targetScreenKey`, `PrototypeLayout.actions[].targetScreenKey` (already present).
- Produces: `composeScreen(...)` returns `{ markup, contentStyles, layoutStyles, routes, keys }`, where `keys: Record<string, string | null>` (action id, or `layout__<id>`, to screen key). The document embeds `meld-route-keys`, shaped `Record<screenId, Record<actionId, key|null>>`. Wire message: `{ source: "orion-frame", type: "goto", screenKey: string }`.

- [ ] **Step 1: Write the failing tests**

Append inside `describe("composeScreen", ...)` in `packages/prototype/src/compose-layout.test.ts` (after the last `it` in that describe):

```ts
  it("keeps each action's screen key beside its route", () => {
    const r = composeScreen({
      ...base, markup: '<a data-meld-action="go">Go</a>',
      actions: [{ id: "go", label: "Go", targetScreenId: null, targetScreenKey: "two" }],
      layout: {
        id: "L1", shellStyles: "", shellMarkup: shell,
        actions: [{ id: "nav-home", label: "Home", targetScreenId: "s1", targetScreenKey: "home" }],
      },
    });
    expect(r.keys).toEqual({ go: "two", "layout__nav-home": "home" });
  });
```

Append these two tests at the end of the `describe(...)` block in `packages/prototype/src/prototype-document.harness.test.ts` (after the test "tells the host page which screen is showing and its form factor"):

```ts
  it("asks the host for a screen that isn't in this document by its key", () => {
    const messages: unknown[] = [];
    const originalParent = window.parent;
    Object.defineProperty(window, "parent", {
      configurable: true,
      value: { postMessage: (data: unknown) => messages.push(data) },
    });
    try {
      const base = { styles: "", script: null, layout: null };
      const html = buildPrototypeDocument({
        startScreenId: "g1",
        tokenCss: "",
        screens: [
          {
            ...base,
            id: "g1",
            name: "Welcome",
            markup: '<button data-meld-action="to-signup">Get started</button><button data-meld-action="to-nowhere">Later</button>',
            actions: [
              { id: "to-signup", label: "Get started", targetScreenId: "33333333-3333-4333-8333-333333333333", targetScreenKey: "signup" },
              { id: "to-nowhere", label: "Later", targetScreenId: null },
            ],
          },
        ],
      });
      render(html);
      (document.querySelector('[data-meld-action="to-signup"]') as HTMLElement).click();
      expect(messages).toContainEqual({ source: "orion-frame", type: "goto", screenKey: "signup" });
      expect(document.body.getAttribute("data-meld-unresolved")).toBe("to-signup");
      const before = messages.length;
      (document.querySelector('[data-meld-action="to-nowhere"]') as HTMLElement).click();
      const gotos = messages.slice(before).filter((message) => (message as { type?: string }).type === "goto");
      expect(gotos).toEqual([]);
    } finally {
      Object.defineProperty(window, "parent", { configurable: true, value: originalParent });
    }
  });

  it("asks the host for a layout nav target that isn't in this document", () => {
    const messages: unknown[] = [];
    const originalParent = window.parent;
    Object.defineProperty(window, "parent", {
      configurable: true,
      value: { postMessage: (data: unknown) => messages.push(data) },
    });
    try {
      const layout = {
        id: "L9",
        shellMarkup: '<nav><a data-meld-action="nav-settings">Settings</a></nav><main data-meld-slot></main>',
        shellStyles: "",
        actions: [{ id: "nav-settings", label: "Settings", targetScreenId: null, targetScreenKey: "settings" }],
      };
      const html = buildPrototypeDocument({
        startScreenId: "h1",
        tokenCss: "",
        screens: [{ styles: "", script: null, id: "h1", name: "Home", markup: "<p>home</p>", actions: [], layout }],
      });
      render(html);
      (document.querySelector('[data-meld-action="layout__nav-settings"]') as HTMLElement).click();
      expect(messages).toContainEqual({ source: "orion-frame", type: "goto", screenKey: "settings" });
    } finally {
      Object.defineProperty(window, "parent", { configurable: true, value: originalParent });
    }
  });
```

- [ ] **Step 2: Run them to verify they fail**

Run: `pnpm --filter @meld/prototype exec vitest run src/compose-layout.test.ts src/prototype-document.harness.test.ts`
Expected: FAIL. `r.keys` is undefined, and no `goto` message is posted.

- [ ] **Step 3: Keep the keys in `composeScreen`**

In `packages/prototype/src/compose-layout.ts`, replace:

```ts
  const routes: Record<string, string | null> = {};
  for (const a of screen.actions) routes[a.id] = a.targetScreenId ?? null;

  if (!screen.layout) {
    return { markup: screen.markup, contentStyles: screen.styles, layoutStyles: null as { id: string; css: string } | null, routes };
  }
```

with:

```ts
  const routes: Record<string, string | null> = {};
  // The screen key each action asked for, resolved or not. When the target
  // screen isn't in the document, the harness hands this key to the host.
  const keys: Record<string, string | null> = {};
  for (const a of screen.actions) {
    routes[a.id] = a.targetScreenId ?? null;
    keys[a.id] = a.targetScreenKey ?? null;
  }

  if (!screen.layout) {
    return { markup: screen.markup, contentStyles: screen.styles, layoutStyles: null as { id: string; css: string } | null, routes, keys };
  }
```

and replace:

```ts
  if (injected.ok) {
    for (const a of layout.actions) routes[namespaceLayoutActionId(a.id)] = a.targetScreenId ?? null;
  }

  return {
    markup,
    contentStyles: screen.styles,
    layoutStyles: injected.ok ? { id: layout.id, css: layout.shellStyles } : null,
    routes,
  };
```

with:

```ts
  if (injected.ok) {
    for (const a of layout.actions) {
      routes[namespaceLayoutActionId(a.id)] = a.targetScreenId ?? null;
      keys[namespaceLayoutActionId(a.id)] = a.targetScreenKey ?? null;
    }
  }

  return {
    markup,
    contentStyles: screen.styles,
    layoutStyles: injected.ok ? { id: layout.id, css: layout.shellStyles } : null,
    routes,
    keys,
  };
```

- [ ] **Step 4: Embed the key table and post `goto` from the harness**

In `packages/prototype/src/prototype-document.ts`, in `HARNESS`, replace:

```js
  var routes = JSON.parse(document.getElementById("meld-routes").textContent);
```

with:

```js
  var routes = JSON.parse(document.getElementById("meld-routes").textContent);
  var keysEl = document.getElementById("meld-route-keys");
  var keys = keysEl ? JSON.parse(keysEl.textContent) : {};
```

and replace:

```js
    if (target === null || !show(target)) {
      document.body.setAttribute("data-meld-unresolved", action);
      return;
    }
```

with:

```js
    if (target === null || !show(target)) {
      // The screen isn't in this document. If the action names one by key,
      // ask the host to open it. A top-level page is its own parent.
      var keyTable = screenId && keys[screenId] ? keys[screenId] : {};
      var key = Object.prototype.hasOwnProperty.call(keyTable, action) ? keyTable[action] : null;
      if (typeof key === "string" && key && typeof window !== "undefined" && window.parent) {
        window.parent.postMessage({ source: "orion-frame", type: "goto", screenKey: key }, "*");
      }
      document.body.setAttribute("data-meld-unresolved", action);
      return;
    }
```

In `buildPrototypeDocument`, replace:

```ts
  const routes: Record<string, Record<string, string | null>> = {};
  for (const screen of input.screens) {
    routes[screen.id] = composedByScreen.get(screen.id)!.routes;
  }
```

with:

```ts
  const routes: Record<string, Record<string, string | null>> = {};
  const keys: Record<string, Record<string, string | null>> = {};
  for (const screen of input.screens) {
    routes[screen.id] = composedByScreen.get(screen.id)!.routes;
    keys[screen.id] = composedByScreen.get(screen.id)!.keys;
  }
```

and replace:

```ts
    `<script type="application/json" id="meld-routes">${embedJson(routes)}</script>`,
```

with:

```ts
    `<script type="application/json" id="meld-routes">${embedJson(routes)}</script>`,
    `<script type="application/json" id="meld-route-keys">${embedJson(keys)}</script>`,
```

- [ ] **Step 5: Run the whole prototype package's tests**

Run: `pnpm --filter @meld/prototype exec vitest run`
Expected: PASS, every file, including the existing `prototype-document.test.ts`. Its fake `runInNewContext` harness has no `window`, and the `typeof window` guard covers that.

Run: `pnpm --filter @meld/web exec vitest run src/features/canvas/screen-preview-doc.test.ts`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add packages/prototype/src/compose-layout.ts packages/prototype/src/compose-layout.test.ts \
  packages/prototype/src/prototype-document.ts packages/prototype/src/prototype-document.harness.test.ts
git commit -m "Preview asks the host for screens it doesn't contain

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: `ScreenPlayRoute`, pure (1c core)

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/ScreenPlayRoute.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/ScreenPlayRouteTests.swift`

**Interfaces:**
- Consumes: `StreamScreen.screenKey` (Task 2).
- Produces (contract addition). Everything works in **board screen ids** (`"ds-<lowercased design id>"` for design screens):

```swift
public struct ScreenPlayRoute: Equatable, Sendable {
    public static let maxBack = 50
    public static let deadLinkMessage = "That button doesn't lead anywhere yet"
    public let home: String
    public private(set) var current: String
    public private(set) var backStack: [String]
    public init(home: String)
    public var canGoBack: Bool
    public mutating func go(to screen: String)
    @discardableResult public mutating func goBack() -> String?
    public static func target(forKey key: String, among screens: [StreamScreen]) -> StreamScreen?
    public static func boardScreenID(for screen: StreamScreen) -> String
    public static func pageSize(content: CGSize, box: CGSize) -> CGSize?
    public static func letterbox(_ content: CGSize, in box: CGRect) -> CGRect
}
```

- [ ] **Step 1: Write the failing tests**

Create `apps/mac/Tests/OrionAppCoreTests/Canvas/ScreenPlayRouteTests.swift`:

```swift
import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct ScreenPlayRouteTests {
    private func screen(_ id: String, key: String?, state: StreamScreen.State = .built) -> StreamScreen {
        StreamScreen(id: id, name: id, state: state, versionID: "v", formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: key)
    }

    private func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.001 }

    @Test func aKeyResolvesToABuiltScreen() {
        let screens = [screen("A1", key: "welcome"), screen("B2", key: "signup"), screen("C3", key: "later", state: .building)]
        #expect(ScreenPlayRoute.target(forKey: "signup", among: screens)?.id == "B2")
        #expect(ScreenPlayRoute.target(forKey: "later", among: screens) == nil)
        #expect(ScreenPlayRoute.target(forKey: "nope", among: screens) == nil)
        #expect(ScreenPlayRoute.boardScreenID(for: screens[1]) == "ds-b2")
    }

    @Test func goingForwardAndBack() {
        var route = ScreenPlayRoute(home: "ds-a")
        #expect(!route.canGoBack)
        #expect(route.current == "ds-a")
        route.go(to: "ds-b")
        route.go(to: "ds-c")
        #expect(route.current == "ds-c")
        #expect(route.backStack == ["ds-a", "ds-b"])
        #expect(route.goBack() == "ds-b")
        #expect(route.goBack() == "ds-a")
        #expect(route.goBack() == nil)
        #expect(route.current == "ds-a")
        #expect(!route.canGoBack)
    }

    @Test func goingToTheScreenAlreadyShownAddsNothing() {
        var route = ScreenPlayRoute(home: "ds-a")
        route.go(to: "ds-a")
        #expect(!route.canGoBack)
    }

    @Test func theBackStackKeepsTheLatestFifty() {
        var route = ScreenPlayRoute(home: "ds-0")
        for index in 1...60 { route.go(to: "ds-\(index)") }
        #expect(route.backStack.count == ScreenPlayRoute.maxBack)
        #expect(route.backStack.first == "ds-10")
        #expect(route.backStack.last == "ds-59")
        #expect(route.current == "ds-60")
    }

    @Test func thePageKeepsItsOwnSizeOnlyWhenTheShapeDiffers() {
        #expect(ScreenPlayRoute.pageSize(content: CGSize(width: 390, height: 844), box: CGSize(width: 390, height: 844)) == nil)
        #expect(ScreenPlayRoute.pageSize(content: CGSize(width: 390, height: 844), box: CGSize(width: 780, height: 1688)) == nil)
        #expect(ScreenPlayRoute.pageSize(content: CGSize(width: 1280, height: 832), box: CGSize(width: 390, height: 844))
                == CGSize(width: 1280, height: 832))
        #expect(ScreenPlayRoute.pageSize(content: .zero, box: CGSize(width: 390, height: 844)) == nil)
    }

    @Test func letterboxFitsInsideAndCentres() {
        let rect = ScreenPlayRoute.letterbox(CGSize(width: 1280, height: 832), in: CGRect(x: 0, y: 0, width: 390, height: 844))
        #expect(close(rect.width, 390))
        #expect(close(rect.height, 253.5))
        #expect(close(rect.midY, 422))
        #expect(close(rect.minX, 0))
    }
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd apps/mac && swift test --no-parallel --filter ScreenPlayRouteTests`
Expected: FAIL to compile. `ScreenPlayRoute` doesn't exist.

- [ ] **Step 3: Write the type**

Create `apps/mac/Sources/OrionAppCore/Canvas/ScreenPlayRoute.swift`:

```swift
import CoreGraphics
import Foundation

/// Where a playing screen has got to after its buttons were followed: the screen it shows now and the
/// ones before it. Screens are board screen ids ("ds-<id>" for design screens).
public struct ScreenPlayRoute: Equatable, Sendable {
    /// The most screens ‹ can go back through. Older ones are forgotten.
    public static let maxBack = 50
    public static let deadLinkMessage = "That button doesn't lead anywhere yet"

    /// The element's own screen, where play started.
    public let home: String
    public private(set) var current: String
    public private(set) var backStack: [String] = []

    public init(home: String) {
        self.home = home
        current = home
    }

    public var canGoBack: Bool { !backStack.isEmpty }

    /// Moves on to `screen`, remembering the one shown now.
    public mutating func go(to screen: String) {
        guard screen != current else { return }
        backStack.append(current)
        if backStack.count > Self.maxBack { backStack.removeFirst(backStack.count - Self.maxBack) }
        current = screen
    }

    /// Goes back one screen and returns it, or nil when there's nowhere to go back to.
    @discardableResult
    public mutating func goBack() -> String? {
        guard let previous = backStack.popLast() else { return nil }
        current = previous
        return previous
    }

    /// The built design screen a button's key points at.
    public static func target(forKey key: String, among screens: [StreamScreen]) -> StreamScreen? {
        screens.first { $0.state == .built && $0.screenKey == key }
    }

    /// A design screen's id on the board.
    public static func boardScreenID(for screen: StreamScreen) -> String {
        "ds-" + screen.id.lowercased()
    }

    /// The page's own size when its shape doesn't match the box, so it sits letterboxed inside it.
    /// Nil when the shapes match (within 1%) and the page can simply fill the box.
    public static func pageSize(content: CGSize, box: CGSize) -> CGSize? {
        guard content.width > 0, content.height > 0, box.width > 0, box.height > 0 else { return nil }
        let page = content.width / content.height
        let frame = box.width / box.height
        return abs(page - frame) / frame < 0.01 ? nil : content
    }

    /// `content` scaled to fit inside `box`, centred.
    public static func letterbox(_ content: CGSize, in box: CGRect) -> CGRect {
        guard content.width > 0, content.height > 0, box.width > 0, box.height > 0 else { return box }
        let scale = min(box.width / content.width, box.height / content.height)
        let size = CGSize(width: content.width * scale, height: content.height * scale)
        return CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height)
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd apps/mac && swift test --no-parallel --filter ScreenPlayRouteTests`
Expected: PASS (6 tests).

- [ ] **Step 5: Commit**

```bash
git add apps/mac/Sources/OrionAppCore/Canvas/ScreenPlayRoute.swift apps/mac/Tests/OrionAppCoreTests/Canvas/ScreenPlayRouteTests.swift
git commit -m "ScreenPlayRoute: back stack and key lookup for playing screens

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: The Mac follows `goto` in place, with ‹ back (1c)

**Files:**
- Modify: `apps/mac/Sources/Orion/Canvas/Live/LiveScreenSession.swift` (session lines 69-77 and 206-207; `LiveScreenHost` from line 382 to the end)
- Modify: `apps/mac/Sources/Orion/Canvas/Live/ScreenPlayLayer.swift`
- Modify: `apps/mac/Sources/Orion/Canvas/NativeCanvasView.swift:41-42, 73-87, 132-138`
- Modify: `apps/mac/Tests/OrionTests/Canvas/LiveScreenSessionTests.swift` (`FakeLiveEngine` + one test)
- Test: `apps/mac/Tests/OrionTests/Canvas/ScreenPlayTests.swift`

**Background:** `LiveScreenHost` (bottom of `LiveScreenSession.swift`) owns the one live session per board. `NativeCanvasView` creates it and draws `LiveScreenView` over the element's box. `LiveScreenView` sets `pageZoom = zoom`, so the page's CSS width = box width / zoom. A letterboxed page therefore needs `zoom = fittedWidth / pageWidth`. The dead-link message goes through `BoardStore.say(_:)`, which `BoardChrome` already shows as a capsule at the top of the board. The Waly controller can't be reached from the Canvas (it's `@State` in `WorkspaceScreen`), and it doesn't exist on the classic Canvas.

**Interfaces:**
- Consumes: `ScreenPlayRoute` (Task 4), `StreamScreen.screenKey` (Task 2), `BoardScreenFrames.size(for:)` (existing, `NativeCanvas.swift`).
- Produces:
  - `LiveScreenSession.boardScreenID: String` (now readable), `LiveScreenSession.onGoto: (@MainActor (String) -> Void)?`.
  - `LiveScreenHost.route: ScreenPlayRoute?` (read-only), `LiveScreenHost.pageSize: CGSize?` (read-only), `LiveScreenHost.screens: @MainActor () -> [StreamScreen]`, `LiveScreenHost.flowHome: @MainActor (BoardElement) -> String?` (Task 9 sets it). Also `func canGoBack(_ elementID: String) -> Bool`, `func back(_ elementID: String)`, `func follow(_ key: String, from source: LiveScreenSession)` and `func playFromStart(_ elementID: String)`.
  - `ScreenPlayPlacement.nameFrame(forScreen:buttons:)` (the new `buttons` parameter defaults to 1), `ScreenPlayPlacement.backFrame(besidePlay:)`, `struct ScreenBackButton: View { init(action: @escaping () -> Void) }`.
  - Test support: `FakeLiveEngine.openedScreens: [String]`.

- [ ] **Step 1: Let the fake engine record what it opened**

In `apps/mac/Tests/OrionTests/Canvas/LiveScreenSessionTests.swift`, in the top-level `final class FakeLiveEngine`, replace:

```swift
    var closes: [String] = []

    func liveOpen(roomID: String, boardScreenID: String, boardHTML: String?) async -> LiveOpenResult { opened }
```

with:

```swift
    var closes: [String] = []
    var openedScreens: [String] = []

    func liveOpen(roomID: String, boardScreenID: String, boardHTML: String?) async -> LiveOpenResult {
        openedScreens.append(boardScreenID)
        return opened
    }
```

(Only the top-level `FakeLiveEngine` changes. The nested one inside `CodePanelTests` stays as it is.)

- [ ] **Step 2: Write the failing tests**

In the same file, add this test inside `struct LiveScreenSessionTests`, just before `private func session(_ engine:`:

```swift
    @Test func gotoAsksTheHostOnlyWhileTheScreenIsInUse() async {
        let engine = FakeLiveEngine()
        let session = session(engine)
        var asked: [String] = []
        session.onGoto = { asked.append($0) }
        await session.open()
        session.receive(.goto("signup"))
        #expect(asked.isEmpty, "tweak mode picks elements; buttons don't navigate")
        session.usingIt = true
        session.receive(.goto("signup"))
        #expect(asked == ["signup"])
        await session.close()
        session.receive(.goto("home"))
        #expect(asked == ["signup"])
    }
```

In `apps/mac/Tests/OrionTests/Canvas/ScreenPlayTests.swift`, add inside `struct ScreenPlayTests`, after `aFailedScreenWakesAgainOnPlay` and before `// MARK: Placement`:

```swift
    // MARK: Following buttons

    private let flowScreens = [
        StreamScreen(id: "1", name: "Welcome", state: .built, versionID: "v1", formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: "welcome"),
        StreamScreen(id: "2", name: "Sign up", state: .built, versionID: "v2", formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: "signup"),
        StreamScreen(id: "3", name: "Dashboard", state: .built, versionID: "v3", formFactor: "desktop",
                     createdAt: .distantPast, updating: false, screenKey: "dashboard"),
    ]

    private func playing(_ f: Fixture) async throws -> LiveScreenSession {
        let screens = flowScreens
        f.host.screens = { screens }
        f.host.togglePlay(f.frameID)
        return try #require(await awake(f.host))
    }

    @Test func aButtonOpensItsScreenInTheSameFrame() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        first.receive(.goto("signup"))
        let second = try #require(await awake(f.host))
        #expect(second !== first)
        #expect(second.elementID == f.frameID)
        #expect(second.boardScreenID == "ds-2")
        #expect(second.usingIt)
        #expect(f.engine.openedScreens == ["ds-1", "ds-2"])
        #expect(f.host.canGoBack(f.frameID))
        #expect(f.host.canGoBack(f.otherID) == false)
        #expect(f.host.playState(of: f.frameID) == .stop)
        #expect(f.store.selection == [f.frameID])
    }

    @Test func backReturnsToTheScreenBefore() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        first.receive(.goto("signup"))
        _ = try #require(await awake(f.host))
        f.host.back(f.frameID)
        let third = try #require(await awake(f.host))
        #expect(third.boardScreenID == "ds-1")
        #expect(third.usingIt)
        #expect(f.host.canGoBack(f.frameID) == false)
    }

    @Test func aButtonWithNoScreenSaysSo() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        first.receive(.goto("pricing"))
        #expect(f.host.session === first)
        #expect(f.store.notice == "That button doesn't lead anywhere yet")
        #expect(f.host.canGoBack(f.frameID) == false)
    }

    @Test func gotoIsIgnoredWhileTweaking() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let screens = flowScreens
        f.host.screens = { screens }
        f.host.open(f.frameID)
        let session = try #require(await awake(f.host))
        session.receive(.goto("signup"))
        #expect(f.host.session === session)
        #expect(f.engine.openedScreens == ["ds-1"])
    }

    @Test func stopReturnsToTheFramesOwnScreenInTweakMode() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        first.receive(.goto("signup"))
        _ = try #require(await awake(f.host))
        f.host.togglePlay(f.frameID)
        let home = try #require(await awake(f.host))
        #expect(home.boardScreenID == "ds-1")
        #expect(home.usingIt == false)
        #expect(f.host.route == nil)
        #expect(f.host.playState(of: f.frameID) == .play)
    }

    @Test func aScreenOfAnotherShapeLetterboxes() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        #expect(f.host.pageSize == nil)
        first.receive(.goto("dashboard"))
        _ = try #require(await awake(f.host))
        #expect(f.host.pageSize == BoardScreenFrames.size(for: "desktop"))
        f.host.back(f.frameID)
        _ = try #require(await awake(f.host))
        #expect(f.host.pageSize == nil)
    }

    @Test func playFromStartReopensTheOwnScreenInUseItMode() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        first.receive(.goto("signup"))
        _ = try #require(await awake(f.host))
        f.host.playFromStart(f.frameID)
        let again = try #require(await awake(f.host))
        #expect(again.boardScreenID == "ds-1")
        #expect(again.usingIt)
        #expect(f.host.route == nil)
    }

    @Test func theBackButtonSitsLeftOfPlayAndTheNameMakesRoom() throws {
        let box = CGRect(x: 100, y: 200, width: 390, height: 844)
        let play = try #require(ScreenPlayPlacement.frame(forScreen: box, in: CGSize(width: 2000, height: 2000)))
        let back = ScreenPlayPlacement.backFrame(besidePlay: play)
        #expect(back.maxX < play.minX)
        #expect(back.midY == play.midY)
        #expect(back.size == play.size)
        let name = try #require(ScreenPlayPlacement.nameFrame(forScreen: box, buttons: 2))
        #expect(name.maxX < back.minX)
        #expect(ScreenPlayPlacement.nameFrame(forScreen: box) == ScreenPlayPlacement.nameFrame(forScreen: box, buttons: 1))
    }
```

- [ ] **Step 3: Run them to verify they fail**

Run: `cd apps/mac && swift test --no-parallel --filter ScreenPlayTests`
Expected: FAIL to compile (`screens`, `canGoBack`, `back`, `route`, `pageSize`, `playFromStart`, `boardScreenID`, `backFrame` and `nameFrame(forScreen:buttons:)` are missing).

- [ ] **Step 4: Session forwards `goto`**

In `apps/mac/Sources/Orion/Canvas/Live/LiveScreenSession.swift`, replace:

```swift
    /// Takes that copy, to become the screen's sleeping picture.
    @ObservationIgnored var onStill: (@MainActor (String) -> Void)?

    @ObservationIgnored private let roomID: String
    @ObservationIgnored private let boardScreenID: String
```

with:

```swift
    /// Takes that copy, to become the screen's sleeping picture.
    @ObservationIgnored var onStill: (@MainActor (String) -> Void)?
    /// A button in the page asked for another screen by its key. Only sent while the screen is in use.
    @ObservationIgnored var onGoto: (@MainActor (String) -> Void)?

    @ObservationIgnored private let roomID: String
    /// The screen this session shows ("ds-<id>" for a design screen). Not always the element's own screen.
    @ObservationIgnored let boardScreenID: String
```

and replace:

```swift
        case .goto:
            break
```

with:

```swift
        case .goto(let key):
            guard !closed, usingIt else { return }
            onGoto?(key)
```

- [ ] **Step 5: Replace `LiveScreenHost`**

In the same file, replace everything from the line `/// Owns the single live screen for one board and puts it to sleep when the selection leaves it.` to the end of the file with:

```swift
/// Owns the single live screen for one board and puts it to sleep when the selection leaves it.
/// While a screen is in use, its buttons can open other screens in the same element's box.
@MainActor
@Observable
final class LiveScreenHost {
    private(set) var session: LiveScreenSession?
    /// Where the playing element has got to after its buttons were followed. Nil on a fresh wake.
    private(set) var route: ScreenPlayRoute?
    /// The live page's own size when its shape doesn't match the element's box; the page letterboxes.
    private(set) var pageSize: CGSize?
    @ObservationIgnored private let store: BoardStore
    @ObservationIgnored private let engine: any LiveEngine
    /// A live screen's page, as the sleeping picture for the board screen with this id.
    @ObservationIgnored var onStill: (@MainActor (_ boardScreenID: String, _ html: String) -> Void)?
    /// The project's design screens, to follow a button's key. The canvas view supplies them.
    @ObservationIgnored var screens: @MainActor () -> [StreamScreen] = { [] }
    /// The screen a folded flow card shows, as a board screen id. Nil for anything else. The canvas view supplies it.
    @ObservationIgnored var flowHome: @MainActor (BoardElement) -> String? = { _ in nil }

    init(store: BoardStore, engine: any LiveEngine) {
        self.store = store
        self.engine = engine
    }

    /// Double-click: wakes the screen so a click picks an element to tweak. Only while Select is the tool.
    func open(_ elementID: String) {
        guard store.tool == .select else { return }
        wake(elementID, usingIt: false)
    }

    /// What a screen's play button shows: play until the screen is awake and being used, then stop.
    func playState(of elementID: String) -> ScreenPlayState {
        guard let session, session.elementID == elementID, !session.isFailed else { return .play }
        return session.usingIt ? .stop : .play
    }

    /// True while ‹ has somewhere to go for this element.
    func canGoBack(_ elementID: String) -> Bool {
        guard let session, session.elementID == elementID, let route else { return false }
        return route.canGoBack
    }

    /// The play button. A sleeping screen wakes straight into use-it mode; an awake one flips between
    /// use-it and tweak mode. Stopping on another screen goes back to the element's own screen, in
    /// tweak mode. The screen is selected so its tweak panel follows, and Select becomes the tool.
    func togglePlay(_ elementID: String) {
        if let session, session.elementID == elementID, !session.isFailed {
            if session.usingIt, let route, route.current != route.home {
                self.route = nil
                show(route.home, on: elementID, usingIt: false)
                return
            }
            if session.usingIt { route = nil }
            session.usingIt.toggle()
            return
        }
        store.tool = .select
        store.select([elementID])
        wake(elementID, usingIt: true)
    }

    /// ‹: the screen before, in the same box.
    func back(_ elementID: String) {
        guard let session, session.elementID == elementID, var route, let previous = route.goBack() else { return }
        self.route = route
        show(previous, on: elementID, usingIt: true)
    }

    /// Plays the element from its own screen again, whatever was live on it.
    func playFromStart(_ elementID: String) {
        guard let element = store.document.element(id: elementID), !element.isDeleted,
              let home = homeScreen(of: element) else { return }
        store.tool = .select
        store.select([elementID])
        route = nil
        show(home, on: elementID, usingIt: true)
    }

    /// A button in the live screen asked for another screen by its key. A key with no built screen
    /// says so on the board instead.
    func follow(_ key: String, from source: LiveScreenSession) {
        guard session === source, source.usingIt else { return }
        guard let target = ScreenPlayRoute.target(forKey: key, among: screens()) else {
            store.say(ScreenPlayRoute.deadLinkMessage)
            return
        }
        let boardID = ScreenPlayRoute.boardScreenID(for: target)
        var next = route ?? ScreenPlayRoute(home: source.boardScreenID)
        guard boardID != next.current else { return }
        next.go(to: boardID)
        route = next
        show(boardID, on: source.elementID, usingIt: true)
    }

    func closeIfDeselected(_ selection: Set<String>) {
        guard let session, !selection.contains(session.elementID) else { return }
        sleep()
    }

    /// Puts the screen to sleep. Its page is copied first, so the picture it sleeps with is how it was left.
    func sleep() {
        guard let closing = session else { return }
        Task {
            await closing.captureStill()
            if self.session === closing {
                self.session = nil
                self.route = nil
                self.pageSize = nil
            }
            await closing.close()
        }
    }

    /// The element's own screen: its screen link, or the screen a folded flow card shows.
    private func homeScreen(of element: BoardElement) -> String? {
        BoardFactory.screenID(fromLink: element.link) ?? flowHome(element)
    }

    private func wake(_ elementID: String, usingIt: Bool) {
        guard let element = store.document.element(id: elementID), !element.isDeleted,
              let home = homeScreen(of: element) else { return }
        if let session, session.elementID == elementID, !session.isFailed { return }
        route = nil
        show(home, on: elementID, usingIt: usingIt)
    }

    /// Opens `boardScreenID` live in the element's box and closes whatever was live before.
    private func show(_ boardScreenID: String, on elementID: String, usingIt: Bool) {
        guard let element = store.document.element(id: elementID), !element.isDeleted else { return }
        let previous = session
        let next = LiveScreenSession(
            elementID: elementID, roomID: store.roomID, boardScreenID: boardScreenID,
            boardHTML: store.document.screens.first { $0.id == boardScreenID }?.html, engine: engine)
        // Set before opening, so the page's first "ready" already asks for the right mode.
        next.usingIt = usingIt
        next.onSleep = { [weak self, weak next] in
            guard let self, let next, self.session === next else { return }
            self.session = nil
            self.route = nil
            self.pageSize = nil
        }
        next.onGoto = { [weak self, weak next] key in
            guard let self, let next else { return }
            self.follow(key, from: next)
        }
        // Only the element's own linked screen becomes its sleeping picture.
        if boardScreenID == BoardFactory.screenID(fromLink: element.link) {
            next.onStill = { [weak self] html in self?.onStill?(boardScreenID, html) }
        }
        pageSize = Self.pageSize(of: boardScreenID, in: element, screens: screens())
        session = next
        Task {
            await previous?.close()
            guard self.session === next else { return }
            await next.open()
        }
    }

    /// A design screen shown in an element that isn't its own keeps its own size when the shapes differ.
    private static func pageSize(of boardScreenID: String, in element: BoardElement, screens: [StreamScreen]) -> CGSize? {
        guard boardScreenID != BoardFactory.screenID(fromLink: element.link),
              let screen = screens.first(where: { ScreenPlayRoute.boardScreenID(for: $0) == boardScreenID }) else { return nil }
        return ScreenPlayRoute.pageSize(content: BoardScreenFrames.size(for: screen.formFactor),
                                        box: BoardGeometry.box(of: element).size)
    }
}
```

Keep everything above that marker as it is: `ScreenPlayState`, `LiveScreenRegistry`, and the session itself apart from Step 4's edits. `LiveScreenSession.swift` imports `Foundation`, `Observation` and `OrionAppCore`. Add `import CoreGraphics` at the top if the compiler asks for `CGSize`.

- [ ] **Step 6: Back button and name room in `ScreenPlayLayer`**

In `apps/mac/Sources/Orion/Canvas/Live/ScreenPlayLayer.swift`, replace:

```swift
    /// The screen's name, on the play button's row: from the frame's left edge to just short of
    /// the button. In view points; nil when the frame is too small on screen for a readable name.
    static func nameFrame(forScreen box: CGRect) -> CGRect? {
        let width = box.width - side - gap
        guard box.width.isFinite, width >= minimumFrameWidth else { return nil }
        return CGRect(x: box.minX, y: box.minY - gap - side, width: width, height: side)
    }
```

with:

```swift
    /// The screen's name, on the play button's row: from the frame's left edge to just short of
    /// the buttons (play, and ‹ while there's a screen to go back to). In view points; nil when the
    /// frame is too small on screen for a readable name.
    static func nameFrame(forScreen box: CGRect, buttons: Int = 1) -> CGRect? {
        let count = CGFloat(max(1, buttons))
        let width = box.width - count * side - gap - (count - 1) * OrionSpacing.xxs
        guard box.width.isFinite, width >= minimumFrameWidth else { return nil }
        return CGRect(x: box.minX, y: box.minY - gap - side, width: width, height: side)
    }

    /// The ‹ button, just left of the play button on the same row.
    static func backFrame(besidePlay play: CGRect) -> CGRect {
        play.offsetBy(dx: -(side + OrionSpacing.xxs), dy: 0)
    }
```

Replace the body's `ForEach` content:

```swift
                if let rect = ScreenPlayPlacement.frame(forScreen: box, in: store.viewSize) {
                    if let name = name(of: element), let label = ScreenPlayPlacement.nameFrame(forScreen: box) {
```

with:

```swift
                if let rect = ScreenPlayPlacement.frame(forScreen: box, in: store.viewSize) {
                    let canGoBack = live.canGoBack(element.id)
                    if let name = name(of: element),
                       let label = ScreenPlayPlacement.nameFrame(forScreen: box, buttons: canGoBack ? 2 : 1) {
```

and replace:

```swift
                    ScreenPlayButton(state: live.playState(of: element.id)) { live.togglePlay(element.id) }
                        .position(x: rect.midX, y: rect.midY)
```

with:

```swift
                    if canGoBack {
                        let back = ScreenPlayPlacement.backFrame(besidePlay: rect)
                        ScreenBackButton { live.back(element.id) }
                            .position(x: back.midX, y: back.midY)
                    }
                    ScreenPlayButton(state: live.playState(of: element.id)) { live.togglePlay(element.id) }
                        .position(x: rect.midX, y: rect.midY)
```

Append at the end of the file:

```swift
/// ‹ on a playing screen's header row: back to the screen before.
struct ScreenBackButton: View {
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            OrionIconView(.caretLeft, weight: .bold)
                .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme).opacity(hovering ? 1 : 0.7))
                .frame(width: ScreenPlayPlacement.side, height: ScreenPlayPlacement.side)
                .background(
                    OrionColorRole.surfaceStrong.resolve(in: scheme).opacity(hovering ? 1 : 0),
                    in: .rect(cornerRadius: OrionRadius.small))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Back")
        .accessibilityLabel("Back")
    }
}
```

If `OrionIcon.Weight` has no `.bold`, use `.fill` (`ScreenPlayButton` uses `.fill`). Check with `grep -n "enum Weight" -A3 packages/orion-design-system/Sources/OrionDesignSystem/Icons/OrionIcon.swift`.

- [ ] **Step 7: Letterbox the live page and supply the screens**

In `apps/mac/Sources/Orion/Canvas/NativeCanvasView.swift`, replace:

```swift
        let live = LiveScreenHost(store: store, engine: engine)
        live.onStill = onStill
```

with:

```swift
        let live = LiveScreenHost(store: store, engine: engine)
        live.onStill = onStill
        live.screens = { [weak frame] in frame?.visibleStream?.screens ?? [] }
```

Replace:

```swift
            if let session = live.session, let box = liveBox(for: session) {
                let stage = wakeStage(of: session)
                LiveScreenView(
                    document: session.document, loadID: session.loadID, zoom: CGFloat(store.camera.zoom),
                    commands: session.hostCommands, box: box, state: session.state, showsPage: stage.showsLivePage,
                    focus: NSColor(OrionColorRole.focus.resolve(in: scheme)),
                    session: session, passThrough: interaction.handleZones())
                    // A new screen gets a new web view, never the last one's page.
                    .id(ObjectIdentifier(session))
                if stage.showsOpeningHint {
                    LiveOpeningHint()
                        .position(x: box.midX, y: box.midY)
                        .allowsHitTesting(false)
                }
            }
```

with:

```swift
            if let session = live.session, let fit = liveFrame(for: session) {
                let stage = wakeStage(of: session)
                if live.pageSize != nil {
                    // A screen of another shape sits in the middle of the box; the rest is plain canvas.
                    Rectangle()
                        .fill(OrionColorRole.canvas.resolve(in: scheme))
                        .frame(width: fit.box.width, height: fit.box.height)
                        .position(x: fit.box.midX, y: fit.box.midY)
                        .allowsHitTesting(false)
                }
                LiveScreenView(
                    document: session.document, loadID: session.loadID, zoom: fit.zoom,
                    commands: session.hostCommands, box: fit.page, state: session.state, showsPage: stage.showsLivePage,
                    focus: NSColor(OrionColorRole.focus.resolve(in: scheme)),
                    session: session, passThrough: interaction.handleZones())
                    // A new screen gets a new web view, never the last one's page.
                    .id(ObjectIdentifier(session))
                if stage.showsOpeningHint {
                    LiveOpeningHint()
                        .position(x: fit.page.midX, y: fit.page.midY)
                        .allowsHitTesting(false)
                }
            }
```

Replace the `liveBox(for:)` function:

```swift
    /// The screen's frame in view points, so the page moves and scales with the camera.
    private func liveBox(for session: LiveScreenSession) -> CGRect? {
        guard let element = store.document.element(id: session.elementID), !element.isDeleted else { return nil }
        let box = store.camera.toView(BoardGeometry.box(of: element))
        guard box.width >= 1, box.height >= 1 else { return nil }
        return box
    }
```

with:

```swift
    /// The element's box and the live page's place in it, in view points, so the page moves and scales
    /// with the camera. A page of another shape is letterboxed, and its zoom keeps its own CSS width.
    private func liveFrame(for session: LiveScreenSession) -> (box: CGRect, page: CGRect, zoom: CGFloat)? {
        guard let element = store.document.element(id: session.elementID), !element.isDeleted else { return nil }
        let box = store.camera.toView(BoardGeometry.box(of: element))
        guard box.width >= 1, box.height >= 1 else { return nil }
        guard let size = live.pageSize, size.width > 0 else { return (box, box, CGFloat(store.camera.zoom)) }
        let page = ScreenPlayRoute.letterbox(size, in: box)
        return (box, page, page.width / size.width)
    }
```

Run `grep -n "liveBox" apps/mac/Sources/Orion/Canvas/NativeCanvasView.swift` afterwards. Expected: no matches.

- [ ] **Step 8: Run the tests to verify they pass**

Run: `cd apps/mac && swift test --no-parallel --filter ScreenPlayTests`
Expected: PASS, all tests, old and new.

Run: `cd apps/mac && swift test --no-parallel --filter LiveScreenSessionTests`
Expected: PASS.

Run: `cd apps/mac && swift test --no-parallel --filter LiveWakeTests`
Expected: PASS.

- [ ] **Step 9: Commit**

```bash
git add apps/mac/Sources/Orion/Canvas/Live/LiveScreenSession.swift apps/mac/Sources/Orion/Canvas/Live/ScreenPlayLayer.swift \
  apps/mac/Sources/Orion/Canvas/NativeCanvasView.swift apps/mac/Tests/OrionTests/Canvas/LiveScreenSessionTests.swift \
  apps/mac/Tests/OrionTests/Canvas/ScreenPlayTests.swift
git commit -m "Playing screens follow their buttons in place, with back

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 6: Flows as data: `StreamFlow`, `FlowPlan`, `PrototypeFlow.make` (1d)

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Stream/StreamFlow.swift`
- Create: `apps/mac/Sources/OrionAppCore/Canvas/PrototypeFlow.swift`
- Modify: `apps/mac/Sources/OrionAppCore/Stream/StreamSnapshot.swift` (add `flows`)
- Test: `apps/mac/Tests/OrionAppCoreTests/StreamFlowTests.swift`, `apps/mac/Tests/OrionAppCoreTests/Canvas/PrototypeFlowTests.swift`

**Interfaces:**
- Consumes: `StreamScreen.screenKey/links` (Task 2). Wire `flows: [{id, name, kind, status, starId, plan: {screens:[{key,name,role,from,purpose,samplePath}], links:[{from,to,label}]}}]` (Part 2 sends it; absent today).
- Produces (contract types, plus public memberwise inits and these additions):
  - `FlowPlan.maxScreens = 12`; `StreamFlow.decode(_:) -> StreamFlow?` (internal); `StreamSnapshot.flows: [StreamFlow]`.
  - `PrototypeFlow.make(flow:screens:)`, plus `var start: Node?`, `var nodes: [Node]`, `var screenCount: Int`, `func node(key: String?) -> Node?` (nil or unknown key gives start), `func sides(of key: String) -> [Node]`, and `static func boardScreenID(for node: Node) -> String?`.
  - Decode rules: id must be a UUID (stored lowercased); name is trimmed, 1–120 characters; kind/status known; plan screens capped at 12. Design keys must be valid screen keys; site keys start with `/` and are ≤ 200 characters. Names are trimmed, 1–120. Duplicate keys are dropped. A side screen must hang, step by step, under a main screen (cycles dropped). Link ends must exist, `from != to`, label trimmed 1–80. A plan with no main screen makes the whole flow nil. `purpose` is cut to 300 characters. `samplePath` (site only) must start with `/` and be ≤ 500 characters.
  - `make` rules beyond the contract: a node's `screenID` is the **built** stream screen whose `screenKey` equals the node key (design only). Its name is the built screen's name, or the plan name when not built or blank. When a **design flow's status is `.ready`**, plan screens with no built screen are dropped as deleted, and side nodes left hanging under a dropped node go with them. In any other status they stay as unbuilt nodes (`screenID == nil`).

- [ ] **Step 1: Write the failing decode tests**

Create `apps/mac/Tests/OrionAppCoreTests/StreamFlowTests.swift`:

```swift
import Foundation
import Testing
@testable import OrionAppCore

struct StreamFlowTests {
    private func row(_ overrides: [String: Any] = [:], screens: [[String: Any]]? = nil, links: [[String: Any]]? = nil) -> [String: Any] {
        var row: [String: Any] = [
            "id": "0B9A6C1E-2F43-4C1D-9A51-0F1E2D3C4B5A", "name": " Onboarding ", "kind": "design",
            "status": "building", "starId": NSNull(),
            "plan": [
                "screens": screens ?? [
                    ["key": "welcome", "name": "Welcome", "role": "main", "from": NSNull(), "purpose": "Say hi"],
                    ["key": "signup", "name": "Sign up", "role": "main", "from": NSNull()],
                    ["key": "forgot", "name": "Forgot password", "role": "side", "from": "signup"],
                ],
                "links": links ?? [
                    ["from": "welcome", "to": "signup", "label": "Get started"],
                    ["from": "signup", "to": "forgot", "label": "Forgot password"],
                ],
            ],
        ]
        for (key, value) in overrides { row[key] = value }
        return row
    }

    @Test func decodesAFlow() throws {
        let flow = try #require(StreamFlow.decode(row()))
        #expect(flow.id == "0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a")
        #expect(flow.name == "Onboarding")
        #expect(flow.kind == .design)
        #expect(flow.status == .building)
        #expect(flow.starID == nil)
        #expect(flow.plan.screens.map(\.key) == ["welcome", "signup", "forgot"])
        #expect(flow.plan.screens[0].purpose == "Say hi")
        #expect(flow.plan.screens[2].from == "signup")
        #expect(flow.plan.links == [FlowPlan.Link(from: "welcome", to: "signup", label: "Get started"),
                                    FlowPlan.Link(from: "signup", to: "forgot", label: "Forgot password")])
    }

    @Test func dropsAFlowItCantDraw() {
        #expect(StreamFlow.decode(row(["id": "not-a-uuid"])) == nil)
        #expect(StreamFlow.decode(row(["name": "  "])) == nil)
        #expect(StreamFlow.decode(row(["kind": "diagram"])) == nil)
        #expect(StreamFlow.decode(row(["status": "done"])) == nil)
        #expect(StreamFlow.decode(row(screens: [["key": "a", "name": "A", "role": "side", "from": "b"]])) == nil)
    }

    @Test func dropsBadScreensAndLinks() throws {
        let flow = try #require(StreamFlow.decode(row(
            screens: [
                ["key": "welcome", "name": "Welcome", "role": "main"],
                ["key": "Bad Key", "name": "Bad", "role": "main"],
                ["key": "welcome", "name": "Again", "role": "main"],
                ["key": "orphan", "name": "Orphan", "role": "side", "from": "nowhere"],
                ["key": "loop-a", "name": "A", "role": "side", "from": "loop-b"],
                ["key": "loop-b", "name": "B", "role": "side", "from": "loop-a"],
                ["key": "help", "name": "Help", "role": "side", "from": "welcome"],
                ["key": "deep", "name": "Deep", "role": "side", "from": "help"],
            ],
            links: [
                ["from": "welcome", "to": "help", "label": "Help"],
                ["from": "welcome", "to": "missing", "label": "Gone"],
                ["from": "welcome", "to": "welcome", "label": "Self"],
                ["from": "help", "to": "deep", "label": String(repeating: "x", count: 81)],
            ])))
        #expect(flow.plan.screens.map(\.key) == ["welcome", "help", "deep"])
        #expect(flow.plan.links.map(\.to) == ["help"])
    }

    @Test func keepsAtMostTwelveScreens() throws {
        let screens: [[String: Any]] = (0..<20).map { ["key": "s\($0)", "name": "S\($0)", "role": "main"] }
        let flow = try #require(StreamFlow.decode(row(screens: screens, links: [])))
        #expect(flow.plan.screens.count == FlowPlan.maxScreens)
    }

    @Test func readsSiteRoutes() throws {
        let flow = try #require(StreamFlow.decode(row(
            ["kind": "site", "status": "ready", "starId": "star-1"],
            screens: [
                ["key": "/products", "name": "Products", "role": "main", "samplePath": "/products"],
                ["key": "/products/[id]", "name": "Product", "role": "main", "samplePath": "/products/kettle"],
            ],
            links: [["from": "/products", "to": "/products/[id]", "label": "Open"]])))
        #expect(flow.kind == .site)
        #expect(flow.starID == "star-1")
        #expect(flow.plan.screens[1].samplePath == "/products/kettle")
        #expect(flow.plan.links.count == 1)
    }

    @Test func theSnapshotCarriesFlowsWhenSent() throws {
        let base: [String: Any] = ["roomId": "r1", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true]]
        #expect(try #require(StreamSnapshot.decode(base)).flows.isEmpty)
        var withFlows = base
        withFlows["flows"] = [row(), row(["id": "bad"])]
        #expect(try #require(StreamSnapshot.decode(withFlows)).flows.map(\.name) == ["Onboarding"])
    }
}
```

- [ ] **Step 2: Write the failing `make` tests**

Create `apps/mac/Tests/OrionAppCoreTests/Canvas/PrototypeFlowTests.swift`:

```swift
import Foundation
import Testing
@testable import OrionAppCore

struct PrototypeFlowTests {
    private func plan() -> FlowPlan {
        FlowPlan(
            screens: [
                .init(key: "welcome", name: "Welcome", role: .main, from: nil, purpose: nil, samplePath: nil),
                .init(key: "signup", name: "Sign up", role: .main, from: nil, purpose: nil, samplePath: nil),
                .init(key: "done", name: "Done", role: .main, from: nil, purpose: nil, samplePath: nil),
                .init(key: "forgot", name: "Forgot", role: .side, from: "signup", purpose: nil, samplePath: nil),
                .init(key: "error", name: "Error", role: .side, from: "forgot", purpose: nil, samplePath: nil),
            ],
            links: [
                .init(from: "welcome", to: "signup", label: "Start"),
                .init(from: "signup", to: "done", label: "Plan continue"),
                .init(from: "forgot", to: "error", label: "Oops"),
            ])
    }

    private func flow(status: StreamFlow.Status, kind: StreamFlow.Kind = .design) -> StreamFlow {
        StreamFlow(id: "0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a", name: "Onboarding", kind: kind, status: status,
                   starID: nil, plan: plan())
    }

    private let screens = [
        StreamScreen(id: "W1", name: "Welcome!", state: .built, versionID: "v", formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: "welcome",
                     links: [.init(label: "Get started", targetKey: "signup"),
                             .init(label: "Again", targetKey: "signup"),
                             .init(label: "Pricing", targetKey: "pricing")]),
        StreamScreen(id: "S2", name: "Sign up", state: .built, versionID: "v", formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: "signup",
                     links: [.init(label: "Continue", targetKey: "done"),
                             .init(label: "Forgot password", targetKey: "forgot")]),
        StreamScreen(id: "D3", name: "Done", state: .building, versionID: nil, formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: "done"),
    ]

    @Test func edgesComeFromBuiltScreensAndThePlanForTheRest() {
        let made = PrototypeFlow.make(flow: flow(status: .building), screens: screens)
        #expect(made.main.map(\.key) == ["welcome", "signup", "done"])
        #expect(made.main.map(\.screenID) == ["W1", "S2", nil])
        #expect(made.main[0].name == "Welcome!")
        #expect(made.side.map(\.node.key) == ["forgot", "error"])
        #expect(made.side.map(\.from) == ["signup", "forgot"])
        #expect(made.edges == [
            .init(from: "welcome", to: "signup", label: "Get started", isSide: false),
            .init(from: "signup", to: "done", label: "Continue", isSide: false),
            .init(from: "signup", to: "forgot", label: "Forgot password", isSide: true),
            .init(from: "forgot", to: "error", label: "Oops", isSide: true),
        ])
    }

    @Test func aReadyFlowDropsScreensThatWereDeleted() {
        let made = PrototypeFlow.make(flow: flow(status: .ready), screens: screens)
        #expect(made.main.map(\.key) == ["welcome", "signup"])
        #expect(made.side.isEmpty)
        #expect(made.edges == [.init(from: "welcome", to: "signup", label: "Get started", isSide: false)])
    }

    @Test func siteEdgesComeFromThePlan() {
        let made = PrototypeFlow.make(flow: flow(status: .ready, kind: .site), screens: screens)
        #expect(made.main.allSatisfy { $0.screenID == nil })
        #expect(made.edges.map(\.label) == ["Start", "Plan continue", "Oops"])
    }

    @Test func helpers() {
        let made = PrototypeFlow.make(flow: flow(status: .building), screens: screens)
        #expect(made.start?.key == "welcome")
        #expect(made.node(key: nil)?.key == "welcome")
        #expect(made.node(key: "forgot")?.key == "forgot")
        #expect(made.node(key: "gone")?.key == "welcome")
        #expect(made.sides(of: "signup").map(\.key) == ["forgot"])
        #expect(made.screenCount == 5)
        #expect(made.start.flatMap(PrototypeFlow.boardScreenID(for:)) == "ds-w1")
        #expect(made.node(key: "done").flatMap(PrototypeFlow.boardScreenID(for:)) == nil)
    }
}
```

- [ ] **Step 3: Run them to verify they fail**

Run: `cd apps/mac && swift test --no-parallel --filter StreamFlowTests`
Expected: FAIL to compile (`StreamFlow` doesn't exist).

- [ ] **Step 4: Write `StreamFlow` and `FlowPlan`**

Create `apps/mac/Sources/OrionAppCore/Stream/StreamFlow.swift`:

```swift
import Foundation

/// A flow Waly planned (design) or read from a site's code (site): its screens in path order and the
/// links between them. The web sends these with the stream; Orion never guesses one.
public struct StreamFlow: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case design, site }
    public enum Status: String, Sendable { case planning, building, ready, failed }

    /// design_flows.id (uuid, lowercased).
    public let id: String
    public let name: String
    public let kind: Kind
    public let status: Status
    /// Site flows only: the Star whose site this is.
    public let starID: String?
    public let plan: FlowPlan

    public init(id: String, name: String, kind: Kind, status: Status, starID: String?, plan: FlowPlan) {
        self.id = id; self.name = name; self.kind = kind; self.status = status; self.starID = starID; self.plan = plan
    }

    /// One row of the stream's `flows`. Nil when it can't be drawn: a bad id, name, kind or status, or a
    /// plan with no main screen.
    static func decode(_ row: [String: Any]) -> StreamFlow? {
        guard let rawID = row["id"] as? String, let uuid = UUID(uuidString: rawID),
              let name = (row["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              (1...120).contains(name.count),
              let kind = (row["kind"] as? String).flatMap(Kind.init(rawValue:)),
              let status = (row["status"] as? String).flatMap(Status.init(rawValue:)),
              let planRow = row["plan"] as? [String: Any],
              let plan = FlowPlan.decode(planRow, kind: kind) else { return nil }
        let starID = (row["starId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return StreamFlow(id: uuid.uuidString.lowercased(), name: name, kind: kind, status: status, starID: starID, plan: plan)
    }
}

/// A flow's plan: its screens (main ones in path order, the first is the start) and its links.
public struct FlowPlan: Equatable, Sendable {
    public enum Role: String, Sendable { case main, side }

    public struct Screen: Equatable, Sendable {
        /// Design: the screen_key. Site: the code route, like "/products/[id]".
        public let key: String
        public let name: String
        public let role: Role
        /// Side screens only: the key of the screen it hangs under.
        public let from: String?
        /// Design only.
        public let purpose: String?
        /// Site only: a real path to open.
        public let samplePath: String?

        public init(key: String, name: String, role: Role, from: String?, purpose: String?, samplePath: String?) {
            self.key = key; self.name = name; self.role = role; self.from = from
            self.purpose = purpose; self.samplePath = samplePath
        }
    }

    public struct Link: Equatable, Sendable {
        public let from: String
        public let to: String
        public let label: String

        public init(from: String, to: String, label: String) {
            self.from = from; self.to = to; self.label = label
        }
    }

    /// What Waly can build in one go.
    public static let maxScreens = 12

    public let screens: [Screen]
    public let links: [Link]

    public init(screens: [Screen], links: [Link]) {
        self.screens = screens; self.links = links
    }

    static func decode(_ row: [String: Any], kind: StreamFlow.Kind) -> FlowPlan? {
        var screens: [Screen] = []
        var keys = Set<String>()
        for item in row["screens"] as? [[String: Any]] ?? [] {
            guard screens.count < maxScreens,
                  let key = item["key"] as? String, isValidKey(key, kind: kind), !keys.contains(key),
                  let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  (1...120).contains(name.count),
                  let role = (item["role"] as? String).flatMap(Role.init(rawValue:)) else { continue }
            let from = role == .side ? item["from"] as? String : nil
            if role == .side, from == nil || from == key { continue }
            let purpose = (item["purpose"] as? String).map { String($0.prefix(300)) }
            let samplePath = kind == .site ? (item["samplePath"] as? String).flatMap(validPath) : nil
            screens.append(Screen(key: key, name: name, role: role, from: from, purpose: purpose, samplePath: samplePath))
            keys.insert(key)
        }
        // Keep side screens that hang, step by step, under a main screen. Orphans and cycles go.
        var reached = Set(screens.filter { $0.role == .main }.map(\.key))
        guard !reached.isEmpty else { return nil }
        var grew = true
        while grew {
            grew = false
            for screen in screens where screen.role == .side && !reached.contains(screen.key) {
                if let from = screen.from, reached.contains(from) {
                    reached.insert(screen.key)
                    grew = true
                }
            }
        }
        let kept = screens.filter { reached.contains($0.key) }
        let links = (row["links"] as? [[String: Any]] ?? []).compactMap { item -> Link? in
            guard let from = item["from"] as? String, let to = item["to"] as? String,
                  from != to, reached.contains(from), reached.contains(to),
                  let label = (item["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !label.isEmpty, label.utf16.count <= StreamScreenLink.maxLabel else { return nil }
            return Link(from: from, to: to, label: label)
        }
        return FlowPlan(screens: kept, links: links)
    }

    private static func isValidKey(_ key: String, kind: StreamFlow.Kind) -> Bool {
        switch kind {
        case .design: BoardDocument.isValidScreenID(key)
        case .site: key.hasPrefix("/") && key.utf16.count <= 200
        }
    }

    private static func validPath(_ path: String) -> String? {
        path.hasPrefix("/") && path.utf16.count <= 500 ? path : nil
    }
}
```

- [ ] **Step 5: Add `flows` to the snapshot**

In `apps/mac/Sources/OrionAppCore/Stream/StreamSnapshot.swift`, replace:

```swift
    public let constellations: [String]

    public static func decode(_ fields: [String: Any]) -> Self? {
```

with:

```swift
    public let constellations: [String]
    /// Stored flows (Part 2 design flows, Part 3 site flows). Empty when the web sends none.
    public let flows: [StreamFlow]

    public static func decode(_ fields: [String: Any]) -> Self? {
```

Replace:

```swift
        return Self(roomID: roomID, projectID: projectID, currentUserName: currentUserName,
```

with:

```swift
        let flows = (fields["flows"] as? [[String: Any]] ?? []).compactMap(StreamFlow.decode)
        return Self(roomID: roomID, projectID: projectID, currentUserName: currentUserName,
```

and replace:

```swift
                    constellations: fields["constellations"] as? [String] ?? [])
```

with:

```swift
                    constellations: fields["constellations"] as? [String] ?? [],
                    flows: flows)
```

- [ ] **Step 6: Run the decode tests**

Run: `cd apps/mac && swift test --no-parallel --filter StreamFlowTests`
Expected: PASS (6 tests).

- [ ] **Step 7: Write `PrototypeFlow`**

Create `apps/mac/Sources/OrionAppCore/Canvas/PrototypeFlow.swift`:

```swift
import Foundation

/// A flow as the Canvas draws it: its main path, the side screens under it, and the arrows between them.
public struct PrototypeFlow: Equatable, Sendable {
    public struct Node: Equatable, Sendable {
        public let key: String
        public let name: String
        /// Design: the built StreamScreen id; nil until built, and for site flows.
        public let screenID: String?
        /// Site: the path to open.
        public let samplePath: String?

        public init(key: String, name: String, screenID: String?, samplePath: String?) {
            self.key = key; self.name = name; self.screenID = screenID; self.samplePath = samplePath
        }
    }

    public struct SideNode: Equatable, Sendable {
        public let node: Node
        /// The key of the main or side node it hangs under.
        public let from: String

        public init(node: Node, from: String) {
            self.node = node; self.from = from
        }
    }

    public struct Edge: Equatable, Sendable {
        public let from: String
        public let to: String
        public let label: String
        /// True when `to` is a side node.
        public let isSide: Bool

        public init(from: String, to: String, label: String, isSide: Bool) {
            self.from = from; self.to = to; self.label = label; self.isSide = isSide
        }
    }

    public let id: String
    public let name: String
    public let kind: StreamFlow.Kind
    public let main: [Node]
    public let side: [SideNode]
    public let edges: [Edge]

    public init(id: String, name: String, kind: StreamFlow.Kind, main: [Node], side: [SideNode], edges: [Edge]) {
        self.id = id; self.name = name; self.kind = kind; self.main = main; self.side = side; self.edges = edges
    }

    /// Design edges come from the built screens' own links into the flow, so lines can't drift from the
    /// buttons. The plan's links stand in only for a screen that isn't built yet. Site edges come from the
    /// plan. A repeated (from, to) pair keeps its first label. In a ready design flow, a plan screen with
    /// no built screen was deleted, so it drops out with anything hanging under it.
    public static func make(flow: StreamFlow, screens: [StreamScreen]) -> PrototypeFlow {
        var built: [String: StreamScreen] = [:]
        if flow.kind == .design {
            for screen in screens where screen.state == .built {
                if let key = screen.screenKey, built[key] == nil { built[key] = screen }
            }
        }
        let dropsUnbuilt = flow.kind == .design && flow.status == .ready
        func node(_ screen: FlowPlan.Screen) -> Node {
            let match = built[screen.key]
            let builtName = match?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Node(key: screen.key, name: builtName.isEmpty ? screen.name : builtName,
                        screenID: match?.id, samplePath: screen.samplePath)
        }

        var kept = Set<String>()
        var main: [Node] = []
        for screen in flow.plan.screens where screen.role == .main {
            let item = node(screen)
            if dropsUnbuilt && item.screenID == nil { continue }
            main.append(item)
            kept.insert(item.key)
        }
        var side: [SideNode] = []
        var pending = flow.plan.screens.filter { $0.role == .side }
        var grew = true
        while grew {
            grew = false
            for screen in pending {
                guard let from = screen.from, kept.contains(from) else { continue }
                pending.removeAll { $0.key == screen.key }
                grew = true
                let item = node(screen)
                if dropsUnbuilt && item.screenID == nil { continue }
                side.append(SideNode(node: item, from: from))
                kept.insert(item.key)
            }
        }

        let sideKeys = Set(side.map(\.node.key))
        var edges: [Edge] = []
        var seen = Set<String>()
        func add(_ from: String, _ to: String, _ label: String) {
            guard from != to, kept.contains(from), kept.contains(to),
                  seen.insert(from + "\u{0}" + to).inserted else { return }
            edges.append(Edge(from: from, to: to, label: label, isSide: sideKeys.contains(to)))
        }
        switch flow.kind {
        case .design:
            for item in main + side.map(\.node) {
                if let id = item.screenID, let screen = screens.first(where: { $0.id == id }) {
                    for link in screen.links { add(item.key, link.targetKey, link.label) }
                } else {
                    for link in flow.plan.links where link.from == item.key { add(link.from, link.to, link.label) }
                }
            }
        case .site:
            for link in flow.plan.links { add(link.from, link.to, link.label) }
        }
        return PrototypeFlow(id: flow.id, name: flow.name, kind: flow.kind, main: main, side: side, edges: edges)
    }
}

public extension PrototypeFlow {
    /// The first main screen.
    var start: Node? { main.first }
    /// Main nodes, then side nodes.
    var nodes: [Node] { main + side.map(\.node) }
    var screenCount: Int { main.count + side.count }

    /// The node with this key, or the start when the key is nil or no longer in the flow.
    func node(key: String?) -> Node? {
        if let key, let found = nodes.first(where: { $0.key == key }) { return found }
        return start
    }

    /// The side nodes hanging directly under `key`.
    func sides(of key: String) -> [Node] {
        side.filter { $0.from == key }.map(\.node)
    }

    /// A built design node's id on the board ("ds-<id>").
    static func boardScreenID(for node: Node) -> String? {
        node.screenID.map { "ds-" + $0.lowercased() }
    }
}
```

- [ ] **Step 8: Run both suites**

Run: `cd apps/mac && swift test --no-parallel --filter PrototypeFlowTests`
Expected: PASS (4 tests).

Run: `cd apps/mac && swift test --no-parallel --filter StreamSnapshotTests`
Expected: PASS.

- [ ] **Step 9: Commit**

```bash
git add apps/mac/Sources/OrionAppCore/Stream/StreamFlow.swift apps/mac/Sources/OrionAppCore/Canvas/PrototypeFlow.swift \
  apps/mac/Sources/OrionAppCore/Stream/StreamSnapshot.swift apps/mac/Tests/OrionAppCoreTests/StreamFlowTests.swift \
  apps/mac/Tests/OrionAppCoreTests/Canvas/PrototypeFlowTests.swift
git commit -m "Flows as data: stream flows and the drawn flow model

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 7: `FlowMapLayout`, pure (1e)

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/FlowMapLayout.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/FlowMapLayoutTests.swift`

**Interfaces:**
- Consumes: `PrototypeFlow` (Task 6).
- Produces (contract addition):

```swift
public struct FlowMapLayout: Equatable, Sendable {
    public struct NodeBox: Equatable, Sendable { public let key: String; public let rect: CGRect; public let isSide: Bool }
    public struct Chip: Equatable, Sendable { public let from: String; public let count: Int; public let rect: CGRect; public var title: String }
    public struct EdgePath: Equatable, Sendable {
        public let from, to, label: String; public let isSide: Bool
        public let start, end: CGPoint; public let control1, control2: CGPoint?; public let labelPoint: CGPoint
    }
    public let nodes: [NodeBox]; public let chips: [Chip]; public let edges: [EdgePath]; public let size: CGSize
    public static let labelMinZoom = 0.4
    public static func showsLabels(atZoom zoom: Double) -> Bool
    public func node(_ key: String) -> NodeBox?
    public static func layout(flow: PrototypeFlow, openSides: Set<String>, frameSize: CGSize) -> FlowMapLayout
}
```

Layout rules, in card-local space (top-left of the card = 0,0). `w × h` = `frameSize` (the folded size).
- Main nodes sit in one row at y 0, `w × h`, with gap `0.55 w`.
- Side nodes are `0.8w × 0.8h` and only shown when `openSides` contains their `from`. Each level of sides is a row. The first row's top is `h + 0.25 h`; each later row's top is the previous row's bottom `+ 0.25 h`. A group starts at `max(from.minX, previous group's right + 0.2 × side width)` and its nodes sit `0.2 × side width` apart.
- A node with sides that isn't open gets one chip, 112 × 32 scene units, centred under it, 16 below its bottom, titled `+N more` (N = direct sides).
- Edges with a missing end are skipped. Main→main edges are straight at `from.minY + 0.62 h`, from the facing side of `from` to the facing side of `to`. Their label sits 14 above the midpoint.
- Edges to a side node are cubics from the bottom centre of `from` to the top centre of `to`. Control points are `(start.x, midY)` and `(end.x, midY)`, and the label sits at the midpoint.
- Other edges (a side screen back to a main one) are cubics from `from`'s top centre to `to`'s bottom centre, with the same control-point rule.
- `size` is the maximum x and y over every node and chip.

- [ ] **Step 1: Write the failing tests**

Create `apps/mac/Tests/OrionAppCoreTests/Canvas/FlowMapLayoutTests.swift`:

```swift
import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct FlowMapLayoutTests {
    private let frame = CGSize(width: 390, height: 844)

    private func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.001 }

    private func node(_ key: String) -> PrototypeFlow.Node {
        PrototypeFlow.Node(key: key, name: key, screenID: key, samplePath: nil)
    }

    private var flow: PrototypeFlow {
        PrototypeFlow(
            id: "f", name: "Onboarding", kind: .design,
            main: [node("welcome"), node("signup"), node("done")],
            side: [.init(node: node("forgot"), from: "signup"), .init(node: node("terms"), from: "signup"),
                   .init(node: node("error"), from: "forgot")],
            edges: [
                .init(from: "welcome", to: "signup", label: "Get started", isSide: false),
                .init(from: "signup", to: "done", label: "Continue", isSide: false),
                .init(from: "signup", to: "forgot", label: "Forgot password", isSide: true),
                .init(from: "forgot", to: "error", label: "Oops", isSide: true),
                .init(from: "done", to: "welcome", label: "Start over", isSide: false),
                .init(from: "forgot", to: "signup", label: "Back to sign up", isSide: false),
            ])
    }

    @Test func mainNodesSitInOneRow() throws {
        let map = FlowMapLayout.layout(flow: flow, openSides: [], frameSize: frame)
        #expect(map.nodes.filter { !$0.isSide }.map(\.key) == ["welcome", "signup", "done"])
        let xs = map.nodes.filter { !$0.isSide }.map(\.rect.minX)
        #expect(close(xs[0], 0) && close(xs[1], 604.5) && close(xs[2], 1209))
        #expect(map.nodes.allSatisfy { $0.rect.minY == 0 && $0.rect.size == frame })
    }

    @Test func closedSidesBecomeOneChip() throws {
        let map = FlowMapLayout.layout(flow: flow, openSides: [], frameSize: frame)
        #expect(map.nodes.count == 3)
        #expect(map.chips.count == 1)
        let chip = try #require(map.chips.first)
        #expect(chip.from == "signup")
        #expect(chip.count == 2)
        #expect(chip.title == "+2 more")
        #expect(close(chip.rect.midX, 799.5))
        #expect(close(chip.rect.minY, 860))
        #expect(chip.rect.size == FlowMapLayout.chipSize)
        #expect(close(map.size.width, 1599) && close(map.size.height, 892))
        #expect(map.edges.map(\.label) == ["Get started", "Continue", "Start over"])
    }

    @Test func openSidesSitSmallerInARowBelow() throws {
        let map = FlowMapLayout.layout(flow: flow, openSides: ["signup"], frameSize: frame)
        let forgot = try #require(map.node("forgot"))
        let terms = try #require(map.node("terms"))
        #expect(forgot.isSide)
        #expect(close(forgot.rect.width, 312) && close(forgot.rect.height, 675.2))
        #expect(close(forgot.rect.minX, 604.5) && close(forgot.rect.minY, 1055))
        #expect(close(terms.rect.minX, 978.9))
        #expect(map.node("error") == nil)
        let chip = try #require(map.chips.first)
        #expect(chip.from == "forgot")
        #expect(close(chip.rect.minY, 1746.2))
        #expect(close(map.size.height, 1778.2))
    }

    @Test func aSecondLevelOpensUnderItsSide() throws {
        let map = FlowMapLayout.layout(flow: flow, openSides: ["signup", "forgot"], frameSize: frame)
        let error = try #require(map.node("error"))
        #expect(close(error.rect.minX, 604.5) && close(error.rect.minY, 1941.2))
        #expect(map.chips.isEmpty)
        #expect(close(map.size.height, 2616.4))
    }

    @Test func mainArrowsAreStraightAt62PercentWithTheLabelAbove() throws {
        let map = FlowMapLayout.layout(flow: flow, openSides: [], frameSize: frame)
        let edge = try #require(map.edges.first { $0.label == "Get started" })
        #expect(edge.control1 == nil && edge.control2 == nil)
        #expect(close(edge.start.x, 390) && close(edge.end.x, 604.5))
        #expect(close(edge.start.y, 523.28) && close(edge.end.y, 523.28))
        #expect(close(edge.labelPoint.x, 497.25) && close(edge.labelPoint.y, 509.28))
        let back = try #require(map.edges.first { $0.label == "Start over" })
        #expect(close(back.start.x, 1209) && close(back.end.x, 390))
    }

    @Test func sideEdgesCurveFromBottomToTop() throws {
        let map = FlowMapLayout.layout(flow: flow, openSides: ["signup"], frameSize: frame)
        let edge = try #require(map.edges.first { $0.label == "Forgot password" })
        #expect(edge.isSide)
        #expect(close(edge.start.x, 799.5) && close(edge.start.y, 844))
        #expect(close(edge.end.x, 760.5) && close(edge.end.y, 1055))
        #expect(edge.control1.map { close($0.x, 799.5) } == true)
        #expect(edge.control2.map { close($0.x, 760.5) } == true)
        #expect(close(edge.labelPoint.x, 780) && close(edge.labelPoint.y, 949.5))
        let up = try #require(map.edges.first { $0.label == "Back to sign up" })
        #expect(close(up.start.y, 1055) && close(up.end.y, 844))
    }

    @Test func labelsHideBelowFortyPercentZoom() {
        #expect(FlowMapLayout.showsLabels(atZoom: 0.39) == false)
        #expect(FlowMapLayout.showsLabels(atZoom: 0.4))
        #expect(FlowMapLayout.showsLabels(atZoom: 1))
    }
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd apps/mac && swift test --no-parallel --filter FlowMapLayoutTests`
Expected: FAIL to compile (`FlowMapLayout` doesn't exist).

- [ ] **Step 3: Write the layout**

Create `apps/mac/Sources/OrionAppCore/Canvas/FlowMapLayout.swift`:

```swift
import CoreGraphics
import Foundation

/// The full-flow map in a flow card's own space (the card's top-left is 0,0), with every screen at the
/// card's folded size: the main path in a row, side screens in smaller rows below, "+N more" chips for
/// side screens not shown, and the arrows between them.
public struct FlowMapLayout: Equatable, Sendable {
    public struct NodeBox: Equatable, Sendable {
        public let key: String
        public let rect: CGRect
        public let isSide: Bool
    }

    public struct Chip: Equatable, Sendable {
        /// The node whose side screens this stands for.
        public let from: String
        public let count: Int
        public let rect: CGRect
        public var title: String { "+\(count) more" }
    }

    public struct EdgePath: Equatable, Sendable {
        public let from: String
        public let to: String
        public let label: String
        public let isSide: Bool
        public let start: CGPoint
        public let end: CGPoint
        /// Cubic control points; nil for a straight arrow.
        public let control1: CGPoint?
        public let control2: CGPoint?
        public let labelPoint: CGPoint
    }

    public static let gapRatio = 0.55
    public static let sideScale = 0.8
    public static let arrowHeightRatio = 0.62
    /// How far a main arrow's label sits above the arrow.
    public static let labelLift = 14.0
    public static let rowGapRatio = 0.25
    public static let sideGapRatio = 0.2
    public static let chipSize = CGSize(width: 112, height: 32)
    public static let chipGap = 16.0
    /// Below this zoom only the arrows show.
    public static let labelMinZoom = 0.4

    public let nodes: [NodeBox]
    public let chips: [Chip]
    public let edges: [EdgePath]
    public let size: CGSize

    public static func showsLabels(atZoom zoom: Double) -> Bool { zoom >= labelMinZoom }

    public func node(_ key: String) -> NodeBox? { nodes.first { $0.key == key } }

    public static func layout(flow: PrototypeFlow, openSides: Set<String>, frameSize: CGSize) -> FlowMapLayout {
        let w = max(Double(frameSize.width), 1)
        let h = max(Double(frameSize.height), 1)
        var boxes: [NodeBox] = []
        var rects: [String: CGRect] = [:]
        for (index, item) in flow.main.enumerated() {
            let rect = CGRect(x: Double(index) * (w + gapRatio * w), y: 0, width: w, height: h)
            boxes.append(NodeBox(key: item.key, rect: rect, isSide: false))
            rects[item.key] = rect
        }

        let sideWidth = w * sideScale
        let sideHeight = h * sideScale
        let sideGap = sideGapRatio * sideWidth
        var chips: [Chip] = []
        var parents = flow.main.map(\.key)
        var rowTop = h + rowGapRatio * h
        while !parents.isEmpty {
            var next: [String] = []
            var rowRight: Double?
            var rowBottom = rowTop
            for parent in parents {
                guard let parentRect = rects[parent] else { continue }
                let children = flow.sides(of: parent)
                guard !children.isEmpty else { continue }
                guard openSides.contains(parent) else {
                    let chip = CGRect(x: Double(parentRect.midX) - Double(chipSize.width) / 2,
                                      y: Double(parentRect.maxY) + chipGap,
                                      width: Double(chipSize.width), height: Double(chipSize.height))
                    chips.append(Chip(from: parent, count: children.count, rect: chip))
                    continue
                }
                var x = max(Double(parentRect.minX), rowRight.map { $0 + sideGap } ?? -Double.greatestFiniteMagnitude)
                for child in children {
                    let rect = CGRect(x: x, y: rowTop, width: sideWidth, height: sideHeight)
                    boxes.append(NodeBox(key: child.key, rect: rect, isSide: true))
                    rects[child.key] = rect
                    next.append(child.key)
                    x += sideWidth + sideGap
                    rowRight = Double(rect.maxX)
                    rowBottom = max(rowBottom, Double(rect.maxY))
                }
            }
            parents = next
            rowTop = rowBottom + rowGapRatio * h
        }

        let mainKeys = Set(flow.main.map(\.key))
        var paths: [EdgePath] = []
        for edge in flow.edges {
            guard let a = rects[edge.from], let b = rects[edge.to] else { continue }
            if mainKeys.contains(edge.from) && mainKeys.contains(edge.to) {
                let y = Double(a.minY) + arrowHeightRatio * h
                let forward = b.minX >= a.maxX
                let start = CGPoint(x: forward ? a.maxX : a.minX, y: y)
                let end = CGPoint(x: forward ? b.minX : b.maxX, y: y)
                let label = CGPoint(x: (start.x + end.x) / 2, y: y - labelLift)
                paths.append(EdgePath(from: edge.from, to: edge.to, label: edge.label, isSide: edge.isSide,
                                      start: start, end: end, control1: nil, control2: nil, labelPoint: label))
            } else if edge.isSide {
                paths.append(curve(edge, from: CGPoint(x: a.midX, y: a.maxY), to: CGPoint(x: b.midX, y: b.minY)))
            } else {
                // A side screen leading back up: from its top to the target's bottom.
                paths.append(curve(edge, from: CGPoint(x: a.midX, y: a.minY), to: CGPoint(x: b.midX, y: b.maxY)))
            }
        }

        let all = boxes.map(\.rect) + chips.map(\.rect)
        let width = all.map { Double($0.maxX) }.max() ?? w
        let height = all.map { Double($0.maxY) }.max() ?? h
        return FlowMapLayout(nodes: boxes, chips: chips, edges: paths, size: CGSize(width: width, height: height))
    }

    /// A cubic that leaves and arrives vertically. Its midpoint, where the label sits, is halfway between the ends.
    private static func curve(_ edge: PrototypeFlow.Edge, from start: CGPoint, to end: CGPoint) -> EdgePath {
        let midY = (start.y + end.y) / 2
        return EdgePath(from: edge.from, to: edge.to, label: edge.label, isSide: edge.isSide, start: start, end: end,
                        control1: CGPoint(x: start.x, y: midY), control2: CGPoint(x: end.x, y: midY),
                        labelPoint: CGPoint(x: (start.x + end.x) / 2, y: midY))
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd apps/mac && swift test --no-parallel --filter FlowMapLayoutTests`
Expected: PASS (7 tests).

- [ ] **Step 5: Commit**

```bash
git add apps/mac/Sources/OrionAppCore/Canvas/FlowMapLayout.swift apps/mac/Tests/OrionAppCoreTests/Canvas/FlowMapLayoutTests.swift
git commit -m "FlowMapLayout: the full-flow site map, laid out

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 8: The flow card element, its state and expand/fold shifting (1f core)

**Files:**
- Modify: `apps/mac/Sources/OrionAppCore/Canvas/BoardFactory.swift` (after `screenID(fromLink:)`)
- Create: `apps/mac/Sources/OrionAppCore/Canvas/FlowCardState.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/FlowCardTests.swift`

**Background:** `BoardDocument` doesn't validate element links. Elements are raw-backed (`BoardElement.raw`), so an `orion-flow://` element already round-trips. This task adds the test that proves it.

**Interfaces:**
- Consumes: nothing from other tasks.
- Produces (contract):
  - `BoardFactory.flowLinkPrefix = "orion-flow://"`
  - `BoardFactory.flowID(fromLink:) -> String?` (valid uuid only, lowercased)
  - `BoardFactory.flowCard(flowID:rect:ids:) -> BoardElement` (id `"flow-" + ids.makeID()`, embeddable, transparent stroke, `customData` set, folded size = `rect.size`)
- Produces (contract additions):

```swift
public struct FlowCardState: Equatable, Sendable {
    public static let expandedKey = "orionFlowExpanded", openSidesKey = "orionFlowOpenSides", shownKey = "orionFlowShown",
                      foldedWidthKey = "orionFlowFoldedWidth", foldedHeightKey = "orionFlowFoldedHeight"
    public let flowID: String
    public var expanded: Bool; public var openSides: [String]; public var shown: String?; public var foldedSize: CGSize
    public init?(element: BoardElement)
    public func write(to element: inout BoardElement)
}
public enum FlowCardShift {
    public static func resize(cardID: String, to size: CGSize, in elements: inout [BoardElement], ids: BoardIDs)
    public static func setExpanded(_ expanded: Bool, cardID: String, mapSize: CGSize, in elements: inout [BoardElement], ids: BoardIDs)
    public static func setOpenSides(_ openSides: [String], cardID: String, mapSize: CGSize, in elements: inout [BoardElement], ids: BoardIDs)
    public static func show(_ key: String?, cardID: String, in elements: inout [BoardElement], ids: BoardIDs)
}
```

Shift rule: every live element except the card whose bounds' `minX ≥` the card's old right edge, and which overlaps vertically the span from the card's top to `top + max(oldHeight, newHeight)`, moves right by `newWidth − oldWidth`. A negative value moves it back. The move bumps each moved element's version. Group and frame members aren't pulled in; the move goes by position only.

- [ ] **Step 1: Write the failing tests**

Create `apps/mac/Tests/OrionAppCoreTests/Canvas/FlowCardTests.swift`:

```swift
import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct FlowCardTests {
    private let flowID = "0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a"

    private func rect(_ x: Double, _ y: Double, _ w: Double = 100, _ h: Double = 100, ids: BoardIDs) -> BoardElement {
        BoardFactory.shape(.rectangle, rect: CGRect(x: x, y: y, width: w, height: h), style: BoardStyle(), ids: ids)
    }

    @Test func aCardIsAFlowLinkedEmbeddable() throws {
        let ids = BoardIDs.counting(now: 1)
        let card = BoardFactory.flowCard(flowID: flowID.uppercased(), rect: CGRect(x: 10, y: 20, width: 390, height: 844), ids: ids)
        #expect(card.kind == .embeddable)
        #expect(card.id.hasPrefix("flow-"))
        #expect(card.link == "orion-flow://" + flowID)
        #expect(BoardFactory.flowID(fromLink: card.link) == flowID)
        #expect(BoardFactory.screenID(fromLink: card.link) == nil)
        let state = try #require(FlowCardState(element: card))
        #expect(state.flowID == flowID)
        #expect(state.expanded == false)
        #expect(state.openSides.isEmpty)
        #expect(state.shown == nil)
        #expect(state.foldedSize == CGSize(width: 390, height: 844))
    }

    @Test func onlyAUUIDIsAFlowID() {
        #expect(BoardFactory.flowID(fromLink: "orion-flow://not-a-uuid") == nil)
        #expect(BoardFactory.flowID(fromLink: "orion-screen://ds-1") == nil)
        #expect(BoardFactory.flowID(fromLink: nil) == nil)
        #expect(BoardFactory.flowID(fromLink: "orion-flow://0B9A6C1E-2F43-4C1D-9A51-0F1E2D3C4B5A") == flowID)
    }

    @Test func aCardSurvivesSavingAndLoading() throws {
        let ids = BoardIDs.counting(now: 1)
        var card = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        var state = try #require(FlowCardState(element: card))
        state.openSides = ["signup"]
        state.shown = "signup"
        state.write(to: &card)
        let board = BoardDocument(elements: [card])
        let again = try BoardDocument.decode(try board.encoded())
        #expect(again == board)
        #expect(FlowCardState(element: try #require(again.elements.first)) == state)
    }

    @Test func writingKeepsOtherCustomData() throws {
        let ids = BoardIDs.counting(now: 1)
        var card = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        card.customData?["future"] = .string("kept")
        var state = try #require(FlowCardState(element: card))
        state.expanded = true
        state.write(to: &card)
        #expect(card.customData?["future"] == .string("kept"))
        #expect(card.customData?[FlowCardState.expandedKey] == .bool(true))
    }

    @Test func expandingMovesWhatIsToTheRightAndFoldingMovesItBack() throws {
        let ids = BoardIDs.counting(now: 1)
        let card = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        let right = rect(470, 100, ids: ids)
        let below = rect(0, 2000, ids: ids)
        let rightButAbove = rect(470, -500, ids: ids)
        let left = rect(-500, 0, ids: ids)
        let farBelowRight = rect(600, 1500, ids: ids)
        var deleted = rect(470, 200, ids: ids)
        deleted.isDeleted = true
        let original = [card, right, below, rightButAbove, left, farBelowRight, deleted]
        var elements = original

        FlowCardShift.setExpanded(true, cardID: card.id, mapSize: CGSize(width: 1599, height: 1778), in: &elements, ids: ids)
        func x(_ id: String) -> Double { elements.first { $0.id == id }?.x ?? .nan }
        #expect(elements[0].width == 1599 && elements[0].height == 1778)
        #expect(FlowCardState(element: elements[0])?.expanded == true)
        #expect(x(right.id) == 470 + 1209)
        #expect(x(farBelowRight.id) == 600 + 1209, "it overlaps the card's new, taller span")
        #expect(x(below.id) == 0)
        #expect(x(rightButAbove.id) == 470)
        #expect(x(left.id) == -500)
        #expect(x(deleted.id) == 470)

        FlowCardShift.setExpanded(false, cardID: card.id, mapSize: .zero, in: &elements, ids: ids)
        #expect(elements[0].width == 390 && elements[0].height == 844)
        #expect(FlowCardState(element: elements[0])?.expanded == false)
        #expect(x(right.id) == 470)
        #expect(x(farBelowRight.id) == 600)
    }

    @Test func expandingTwiceDoesNothingMore() {
        let ids = BoardIDs.counting(now: 1)
        let card = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        let right = rect(470, 100, ids: ids)
        var elements = [card, right]
        FlowCardShift.setExpanded(true, cardID: card.id, mapSize: CGSize(width: 1599, height: 892), in: &elements, ids: ids)
        let once = elements
        FlowCardShift.setExpanded(true, cardID: card.id, mapSize: CGSize(width: 1599, height: 892), in: &elements, ids: ids)
        #expect(elements == once)
    }

    @Test func openingAChipGrowsAnOpenCardOnly() throws {
        let ids = BoardIDs.counting(now: 1)
        let card = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        var elements = [card]
        FlowCardShift.setOpenSides(["signup"], cardID: card.id, mapSize: CGSize(width: 1599, height: 1778), in: &elements, ids: ids)
        #expect(FlowCardState(element: elements[0])?.openSides.isEmpty == true, "a folded card ignores chips")
        FlowCardShift.setExpanded(true, cardID: card.id, mapSize: CGSize(width: 1599, height: 892), in: &elements, ids: ids)
        FlowCardShift.setOpenSides(["signup"], cardID: card.id, mapSize: CGSize(width: 1599, height: 1778), in: &elements, ids: ids)
        #expect(FlowCardState(element: elements[0])?.openSides == ["signup"])
        #expect(elements[0].height == 1778)
    }

    @Test func showingAScreenFoldsTheCardOntoIt() throws {
        let ids = BoardIDs.counting(now: 1)
        let card = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        let right = rect(470, 100, ids: ids)
        var elements = [card, right]
        FlowCardShift.setExpanded(true, cardID: card.id, mapSize: CGSize(width: 1599, height: 892), in: &elements, ids: ids)
        FlowCardShift.show("signup", cardID: card.id, in: &elements, ids: ids)
        let state = try #require(FlowCardState(element: elements[0]))
        #expect(state.shown == "signup")
        #expect(state.expanded == false)
        #expect(elements[0].width == 390)
        #expect(elements[1].x == 470)
    }
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd apps/mac && swift test --no-parallel --filter FlowCardTests`
Expected: FAIL to compile (`flowCard`, `FlowCardState` and `FlowCardShift` are missing).

- [ ] **Step 3: Add the factory pieces**

In `apps/mac/Sources/OrionAppCore/Canvas/BoardFactory.swift`, replace:

```swift
    public static let screenLinkPrefix = "orion-screen://"
```

with:

```swift
    public static let screenLinkPrefix = "orion-screen://"
    public static let flowLinkPrefix = "orion-flow://"
```

and insert this after the closing brace of `screenID(fromLink:)`, before `// MARK: Pieces`:

```swift
    /// A folded flow card. `rect` is the start screen's size, kept as the card's folded size.
    public static func flowCard(flowID: String, rect: CGRect, ids: BoardIDs) -> BoardElement {
        var style = BoardStyle()
        style.strokeColor = "transparent"
        let r = rect.standardized
        var fields = base(rect: r, style: style, ids: ids)
        fields["link"] = .string(flowLinkPrefix + flowID.lowercased())
        fields["customData"] = .object([
            FlowCardState.expandedKey: .bool(false),
            FlowCardState.openSidesKey: .array([]),
            FlowCardState.shownKey: .null,
            FlowCardState.foldedWidthKey: .numeric(Double(r.width)),
            FlowCardState.foldedHeightKey: .numeric(Double(r.height)),
        ])
        return BoardElement(id: "flow-\(ids.makeID())", type: "embeddable", fields: fields)
    }

    /// The flow a card stands for: a valid uuid, lowercased.
    public static func flowID(fromLink link: String?) -> String? {
        guard let link, link.hasPrefix(flowLinkPrefix),
              let uuid = UUID(uuidString: String(link.dropFirst(flowLinkPrefix.count))) else { return nil }
        return uuid.uuidString.lowercased()
    }
```

- [ ] **Step 4: Write the state and the shifting**

Create `apps/mac/Sources/OrionAppCore/Canvas/FlowCardState.swift`:

```swift
import CoreGraphics
import Foundation

/// What a flow card remembers on the board: open or folded, which "+more" chips are open, the screen
/// it shows, and its folded size. Kept in the element's `customData`, so it saves with the Canvas.
public struct FlowCardState: Equatable, Sendable {
    public static let expandedKey = "orionFlowExpanded"
    public static let openSidesKey = "orionFlowOpenSides"
    public static let shownKey = "orionFlowShown"
    public static let foldedWidthKey = "orionFlowFoldedWidth"
    public static let foldedHeightKey = "orionFlowFoldedHeight"

    public let flowID: String
    public var expanded: Bool
    /// Node keys whose side screens are shown.
    public var openSides: [String]
    /// The node key the folded card shows. Nil means the start screen.
    public var shown: String?
    public var foldedSize: CGSize

    public init?(element: BoardElement) {
        guard element.kind == .embeddable, let flowID = BoardFactory.flowID(fromLink: element.link) else { return nil }
        let data = element.customData ?? [:]
        self.flowID = flowID
        expanded = data[Self.expandedKey]?.boolValue ?? false
        openSides = (data[Self.openSidesKey]?.arrayValue ?? []).compactMap(\.stringValue)
        shown = data[Self.shownKey]?.stringValue
        let width = data[Self.foldedWidthKey]?.doubleValue ?? element.width
        let height = data[Self.foldedHeightKey]?.doubleValue ?? element.height
        foldedSize = CGSize(width: max(width, 1), height: max(height, 1))
    }

    /// Writes the state back, keeping any other custom data the element has.
    public func write(to element: inout BoardElement) {
        var data = element.customData ?? [:]
        data[Self.expandedKey] = .bool(expanded)
        data[Self.openSidesKey] = .array(openSides.map(BoardValue.string))
        data[Self.shownKey] = shown.map(BoardValue.string) ?? .null
        data[Self.foldedWidthKey] = .numeric(Double(foldedSize.width))
        data[Self.foldedHeightKey] = .numeric(Double(foldedSize.height))
        element.customData = data
    }
}

/// Opening a flow card into its full map and folding it again. Whatever sits to its right moves over to
/// make room, and back. Callers run each change inside one `store.edit`, so it undoes in one step.
public enum FlowCardShift {
    /// Sizes the card to `size` and moves what sits to its right by the width gained (or lost): every live
    /// element whose bounds start at or right of the card's old right edge and overlap the card's taller span.
    public static func resize(cardID: String, to size: CGSize, in elements: inout [BoardElement], ids: BoardIDs) {
        guard let index = elements.firstIndex(where: { $0.id == cardID && !$0.isDeleted }) else { return }
        let old = BoardGeometry.box(of: elements[index])
        let newWidth = Double(size.width)
        let newHeight = Double(size.height)
        let delta = newWidth - Double(old.width)
        if delta != 0 {
            let top = Double(old.minY)
            let bottom = top + max(Double(old.height), newHeight)
            let right = Double(old.maxX)
            for other in elements.indices where other != index && !elements[other].isDeleted {
                let bounds = BoardGeometry.bounds(of: elements[other])
                guard Double(bounds.minX) >= right, Double(bounds.maxY) > top, Double(bounds.minY) < bottom else { continue }
                elements[other].x += delta
                elements[other].touch(nowMilliseconds: ids.nowMilliseconds(), nonce: ids.makeNonce())
            }
        }
        elements[index].width = newWidth
        elements[index].height = newHeight
        elements[index].touch(nowMilliseconds: ids.nowMilliseconds(), nonce: ids.makeNonce())
    }

    /// Opens the card to `mapSize`, or folds it back to its folded size (`mapSize` is ignored then).
    public static func setExpanded(_ expanded: Bool, cardID: String, mapSize: CGSize,
                                   in elements: inout [BoardElement], ids: BoardIDs) {
        guard let index = elements.firstIndex(where: { $0.id == cardID && !$0.isDeleted }),
              var state = FlowCardState(element: elements[index]), state.expanded != expanded else { return }
        state.expanded = expanded
        state.write(to: &elements[index])
        resize(cardID: cardID, to: expanded ? mapSize : state.foldedSize, in: &elements, ids: ids)
    }

    /// Changes which side screens an open card shows; the card takes the new map's size.
    public static func setOpenSides(_ openSides: [String], cardID: String, mapSize: CGSize,
                                    in elements: inout [BoardElement], ids: BoardIDs) {
        guard let index = elements.firstIndex(where: { $0.id == cardID && !$0.isDeleted }),
              var state = FlowCardState(element: elements[index]), state.expanded else { return }
        state.openSides = openSides
        state.write(to: &elements[index])
        resize(cardID: cardID, to: mapSize, in: &elements, ids: ids)
    }

    /// Folds the card onto one of its screens (nil = the start screen).
    public static func show(_ key: String?, cardID: String, in elements: inout [BoardElement], ids: BoardIDs) {
        guard let index = elements.firstIndex(where: { $0.id == cardID && !$0.isDeleted }),
              var state = FlowCardState(element: elements[index]) else { return }
        let wasExpanded = state.expanded
        state.shown = key
        state.expanded = false
        state.write(to: &elements[index])
        if wasExpanded {
            resize(cardID: cardID, to: state.foldedSize, in: &elements, ids: ids)
        } else {
            elements[index].touch(nowMilliseconds: ids.nowMilliseconds(), nonce: ids.makeNonce())
        }
    }
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `cd apps/mac && swift test --no-parallel --filter FlowCardTests`
Expected: PASS (8 tests).

Run: `cd apps/mac && swift test --no-parallel --filter BoardDocumentTests`
Expected: PASS.

Run: `cd apps/mac && swift test --no-parallel --filter BoardFactoryTests`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add apps/mac/Sources/OrionAppCore/Canvas/BoardFactory.swift apps/mac/Sources/OrionAppCore/Canvas/FlowCardState.swift \
  apps/mac/Tests/OrionAppCoreTests/Canvas/FlowCardTests.swift
git commit -m "Flow card element: state on the board, open and fold with room made

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 9: `FlowCardLayer`: header, open map and play (1f UI)

**Files:**
- Create: `apps/mac/Sources/Orion/Canvas/Live/FlowCardLayer.swift`
- Create: `apps/mac/Sources/Orion/Canvas/Live/FlowMapView.swift`
- Create: `apps/mac/Sources/Orion/Canvas/Live/FlowCardSiteContent.swift`
- Modify: `apps/mac/Sources/Orion/Canvas/BoardRenderer.swift:5-14, 73-75`
- Modify: `apps/mac/Sources/Orion/Canvas/NativeCanvasView.swift` (init, ZStack, `renderer`)
- Test: `apps/mac/Tests/OrionTests/Canvas/FlowCardLayerTests.swift`

**Interfaces:**
- Consumes:
  - From Task 5: `LiveScreenHost.togglePlay(_:)`, `.back(_:)`, `.canGoBack(_:)`, `.playState(of:)`, `.playFromStart(_:)`, `.sleep()`, `.flowHome`, `.screens`; `ScreenPlayButton(state:action:)`; `ScreenBackButton(action:)`; `ScreenPlayPlacement.gap`.
  - From Task 6: `StreamFlow`, `StreamSnapshot.flows`, `PrototypeFlow.make/node(key:)/nodes/screenCount/boardScreenID(for:)`.
  - From Task 7: `FlowMapLayout.layout/showsLabels`.
  - From Task 8: `FlowCardState`, `FlowCardShift`, `BoardFactory.flowID(fromLink:)`.
- Produces:
  - `enum FlowCards`, with `static func flow(for:flows:screens:) -> PrototypeFlow?`, `static func shownBoardScreenID(of:flows:screens:) -> String?` and `static func map(for:flow:) -> FlowMapLayout?`.
  - `enum FlowCardPlacement`, with `static func header(forCard:in:) -> CGRect?` and `static func countLabel(_:) -> String`.
  - `struct FlowCardLayer: View`.
  - `struct FlowCardSiteContent: View { init(element: BoardElement, flow: PrototypeFlow, node: PrototypeFlow.Node) }` (contract addition; Part 3 replaces the body).
  - `BoardRenderer.flowScreen: (BoardElement) -> String?` (default `{ _ in nil }`).

- [ ] **Step 1: Write the failing tests**

Create `apps/mac/Tests/OrionTests/Canvas/FlowCardLayerTests.swift`:

```swift
import CoreGraphics
import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct FlowCardLayerTests {
    private let flowID = "0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a"

    private var flow: StreamFlow {
        StreamFlow(id: flowID, name: "Onboarding", kind: .design, status: .ready, starID: nil, plan: FlowPlan(
            screens: [
                .init(key: "welcome", name: "Welcome", role: .main, from: nil, purpose: nil, samplePath: nil),
                .init(key: "signup", name: "Sign up", role: .main, from: nil, purpose: nil, samplePath: nil),
            ],
            links: [.init(from: "welcome", to: "signup", label: "Get started")]))
    }

    private let screens = [
        StreamScreen(id: "AAAA1", name: "Welcome", state: .built, versionID: "v1", formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: "welcome",
                     links: [.init(label: "Get started", targetKey: "signup")]),
        StreamScreen(id: "BBBB2", name: "Sign up", state: .built, versionID: "v2", formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: "signup"),
    ]

    private func card(ids: BoardIDs) -> BoardElement {
        BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
    }

    @Test func aFoldedCardShowsItsStartOrItsShownScreen() throws {
        let ids = BoardIDs.counting(now: 1)
        var element = card(ids: ids)
        #expect(FlowCards.shownBoardScreenID(of: element, flows: [flow], screens: screens) == "ds-aaaa1")
        var state = try #require(FlowCardState(element: element))
        state.shown = "signup"
        state.write(to: &element)
        #expect(FlowCards.shownBoardScreenID(of: element, flows: [flow], screens: screens) == "ds-bbbb2")
        state.expanded = true
        state.write(to: &element)
        #expect(FlowCards.shownBoardScreenID(of: element, flows: [flow], screens: screens) == nil)
        #expect(FlowCards.shownBoardScreenID(of: card(ids: ids), flows: [], screens: screens) == nil)
    }

    @Test func theHeaderSitsAboveTheCard() throws {
        let box = CGRect(x: 100, y: 200, width: 390, height: 844)
        let header = try #require(FlowCardPlacement.header(forCard: box, in: CGSize(width: 2000, height: 2000)))
        #expect(header.minX == box.minX)
        #expect(header.width == box.width)
        #expect(header.maxY < box.minY)
        #expect(FlowCardPlacement.header(forCard: CGRect(x: 0, y: 100, width: 60, height: 120), in: CGSize(width: 2000, height: 2000)) == nil)
        #expect(FlowCardPlacement.header(forCard: CGRect(x: 3000, y: 100, width: 390, height: 844), in: CGSize(width: 2000, height: 2000)) == nil)
        #expect(FlowCardPlacement.countLabel(1) == "1 screen")
        #expect(FlowCardPlacement.countLabel(7) == "7 screens")
    }

    @Test func openingACardIsOneUndoStep() async {
        let source = FakeBoardSource()
        let store = BoardStore(roomID: "room", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        let element = card(ids: store.ids)
        let right = BoardFactory.shape(.rectangle, rect: CGRect(x: 470, y: 100, width: 100, height: 100),
                                       style: BoardStyle(), ids: store.ids)
        store.edit { $0.append(element); $0.append(right) }
        let before = store.elements
        let model = PrototypeFlow.make(flow: flow, screens: screens)
        let map = FlowMapLayout.layout(flow: model, openSides: [], frameSize: CGSize(width: 390, height: 844))
        store.edit { FlowCardShift.setExpanded(true, cardID: element.id, mapSize: map.size, in: &$0, ids: store.ids) }
        #expect(store.document.element(id: right.id)?.x == 470 + Double(map.size.width) - 390)
        store.undo()
        #expect(store.elements == before)
        withExtendedLifetime(source) {}
    }

    @Test func playOnACardWakesItsShownScreen() async throws {
        let source = FakeBoardSource()
        let store = BoardStore(roomID: "room", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        var element = card(ids: store.ids)
        var state = try #require(FlowCardState(element: element))
        state.shown = "signup"
        state.write(to: &element)
        store.edit { $0.append(element) }
        let engine = FakeLiveEngine()
        let host = LiveScreenHost(store: store, engine: engine)
        let flows = [flow]
        let screens = screens
        host.screens = { screens }
        host.flowHome = { FlowCards.shownBoardScreenID(of: $0, flows: flows, screens: screens) }
        host.togglePlay(element.id)
        let session = try #require(host.session)
        for _ in 0..<200 where session.state != .live { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(session.boardScreenID == "ds-bbbb2")
        #expect(session.usingIt)
        #expect(engine.openedScreens == ["ds-bbbb2"])
        withExtendedLifetime(source) {}
    }
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd apps/mac && swift test --no-parallel --filter FlowCardLayerTests`
Expected: FAIL to compile (`FlowCards` and `FlowCardPlacement` don't exist).

- [ ] **Step 3: Write the site placeholder**

Create `apps/mac/Sources/Orion/Canvas/Live/FlowCardSiteContent.swift`:

```swift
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
```

- [ ] **Step 4: Write the open-map view**

Create `apps/mac/Sources/Orion/Canvas/Live/FlowMapView.swift`:

```swift
import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// An open flow card: each screen's picture, the arrows between them with their labels, and "+N more"
/// chips. Clicking a screen opens it in the folded card; clicking a chip shows its side screens.
struct FlowMapView: View {
    let map: FlowMapLayout
    let flow: PrototypeFlow
    /// The card's top-left corner, in view points.
    let origin: CGPoint
    let zoom: Double
    /// A sleeping screen's picture, by board screen id and size on the board.
    let screenPicture: (String, CGSize) -> SleepingScreen
    let onNode: (String) -> Void
    let onChip: (String) -> Void
    @Environment(\.colorScheme) private var scheme

    /// Side lines are dashed 5 on, 5 off.
    private static let sideDash: [CGFloat] = [5, 5]
    /// Side lines are the secondary text colour at this opacity.
    private static let sideOpacity = 0.45

    var body: some View {
        let captionFont = OrionFont.ui(size: OrionTextStyle.caption.size)
        let nameFont = OrionFont.ui(size: OrionTextStyle.caption.size, weight: .semibold)
        ZStack {
            Canvas(rendersAsynchronously: false) { context, _ in
                draw(in: &context, captionFont: captionFont, nameFont: nameFont)
            }
            .allowsHitTesting(false)
            ForEach(map.nodes, id: \.key) { node in
                let rect = view(node.rect)
                Color.clear
                    .contentShape(.rect)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .onTapGesture { onNode(node.key) }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(name(of: node.key))
            }
            ForEach(map.chips, id: \.from) { chip in
                let rect = view(chip.rect)
                Button { onChip(chip.from) } label: {
                    Text(chip.title)
                        .font(nameFont)
                        .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                        .padding(.horizontal, OrionSpacing.sm)
                        .padding(.vertical, OrionSpacing.xxs)
                        .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .capsule)
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .position(x: rect.midX, y: rect.midY)
            }
        }
    }

    private func name(of key: String) -> String {
        flow.nodes.first { $0.key == key }?.name ?? key
    }

    private func view(_ rect: CGRect) -> CGRect {
        CGRect(x: origin.x + rect.minX * zoom, y: origin.y + rect.minY * zoom,
               width: rect.width * zoom, height: rect.height * zoom)
    }

    private func view(_ point: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + point.x * zoom, y: origin.y + point.y * zoom)
    }

    private func draw(in context: inout GraphicsContext, captionFont: Font, nameFont: Font) {
        let accent = OrionColorRole.accent.resolve(in: scheme)
        let sideColour = OrionColorRole.textSecondary.resolve(in: scheme).opacity(Self.sideOpacity)
        let labels = FlowMapLayout.showsLabels(atZoom: zoom)

        for node in map.nodes {
            let rect = view(node.rect)
            let shape = Path(roundedRect: rect, cornerRadius: OrionRadius.small)
            let item = flow.nodes.first { $0.key == node.key }
            if let item, let board = PrototypeFlow.boardScreenID(for: item),
               let image = screenPicture(board, node.rect.size).image {
                context.drawLayer { layer in
                    layer.clip(to: shape)
                    layer.draw(Image(nsImage: image), in: rect)
                }
            } else {
                context.fill(shape, with: .color(OrionColorRole.surfaceStrong.resolve(in: scheme)))
                let caption = flow.kind == .site ? (item?.name ?? node.key) : "Not built"
                context.draw(Text(caption).font(captionFont).foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme)),
                             at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
            }
            context.stroke(shape, with: .color(OrionColorRole.border.resolve(in: scheme)), lineWidth: OrionSize.border)
            if labels, let item {
                context.draw(Text(item.name).font(nameFont).foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme)),
                             at: CGPoint(x: rect.minX, y: rect.minY - OrionSpacing.xxs), anchor: .bottomLeading)
            }
        }

        for edge in map.edges {
            let start = view(edge.start)
            let end = view(edge.end)
            var path = Path()
            path.move(to: start)
            if let c1 = edge.control1, let c2 = edge.control2 {
                path.addCurve(to: end, control1: view(c1), control2: view(c2))
            } else {
                path.addLine(to: end)
            }
            if edge.isSide {
                context.stroke(path, with: .color(sideColour),
                               style: StrokeStyle(lineWidth: OrionSize.focusBorder, dash: Self.sideDash))
            } else {
                context.stroke(path, with: .color(accent), lineWidth: OrionSize.focusBorder)
                let from = edge.control2.map(view) ?? start
                context.stroke(arrowhead(at: end, from: from), with: .color(accent),
                               style: StrokeStyle(lineWidth: OrionSize.focusBorder, lineCap: .round, lineJoin: .round))
            }
        }

        guard labels else { return }
        for edge in map.edges where !edge.label.isEmpty {
            let text = context.resolve(Text(edge.label).font(captionFont)
                .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme)))
            let size = text.measure(in: CGSize(width: OrionSize.contentWidth, height: OrionSpacing.xl))
            let point = view(edge.labelPoint)
            let pill = CGRect(x: point.x - size.width / 2 - OrionSpacing.xs, y: point.y - size.height / 2 - OrionSpacing.xxs,
                              width: size.width + 2 * OrionSpacing.xs, height: size.height + 2 * OrionSpacing.xxs)
            let shape = Path(roundedRect: pill, cornerRadius: OrionRadius.pill)
            context.fill(shape, with: .color(OrionColorRole.canvas.resolve(in: scheme)))
            context.stroke(shape, with: .color(edge.isSide ? sideColour : accent), lineWidth: OrionSize.border)
            context.draw(text, at: point, anchor: .center)
        }
    }

    private func arrowhead(at tip: CGPoint, from previous: CGPoint) -> Path {
        let angle = atan2(Double(tip.y - previous.y), Double(tip.x - previous.x))
        let spread = Double.pi / 7
        let length = Double(OrionSpacing.xs)
        var path = Path()
        path.move(to: CGPoint(x: tip.x - length * cos(angle - spread), y: tip.y - length * sin(angle - spread)))
        path.addLine(to: tip)
        path.addLine(to: CGPoint(x: tip.x - length * cos(angle + spread), y: tip.y - length * sin(angle + spread)))
        return path
    }
}
```

- [ ] **Step 5: Write the layer, header and helpers**

Create `apps/mac/Sources/Orion/Canvas/Live/FlowCardLayer.swift`:

```swift
import CoreGraphics
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Reading flow cards against the project's flows.
enum FlowCards {
    /// The flow a card stands for, with its screens as they are now. Nil when the flow isn't in the stream.
    static func flow(for element: BoardElement, flows: [StreamFlow], screens: [StreamScreen]) -> PrototypeFlow? {
        guard let state = FlowCardState(element: element),
              let flow = flows.first(where: { $0.id == state.flowID }) else { return nil }
        return PrototypeFlow.make(flow: flow, screens: screens)
    }

    /// The board screen id ("ds-<id>") a folded design card shows. Nil while open, for site cards, or when
    /// that screen isn't built.
    static func shownBoardScreenID(of element: BoardElement, flows: [StreamFlow], screens: [StreamScreen]) -> String? {
        guard let state = FlowCardState(element: element), !state.expanded,
              let flow = flow(for: element, flows: flows, screens: screens), flow.kind == .design,
              let node = flow.node(key: state.shown) else { return nil }
        return PrototypeFlow.boardScreenID(for: node)
    }

    /// The full map of a card, at its folded size.
    static func map(for element: BoardElement, flow: PrototypeFlow) -> FlowMapLayout? {
        guard let state = FlowCardState(element: element) else { return nil }
        return FlowMapLayout.layout(flow: flow, openSides: Set(state.openSides), frameSize: state.foldedSize)
    }
}

/// Where a flow card's header row sits, in view points. It keeps its height at every zoom.
enum FlowCardPlacement {
    static let height = OrionSpacing.lg
    static let gap = ScreenPlayPlacement.gap
    /// A card narrower than this on screen has no room for its header, so it hides.
    static let minimumCardWidth = OrionSpacing.xxl * 3

    /// The header row above the card, as wide as the card, or nil when it wouldn't fit or is off the board's view.
    static func header(forCard box: CGRect, in viewSize: CGSize) -> CGRect? {
        guard box.width.isFinite, box.height.isFinite, box.width >= minimumCardWidth else { return nil }
        let rect = CGRect(x: box.minX, y: box.minY - gap - height, width: box.width, height: height)
        guard rect.maxX > 0, rect.maxY > 0, rect.minX < viewSize.width, rect.minY < viewSize.height else { return nil }
        return rect
    }

    static func countLabel(_ count: Int) -> String { count == 1 ? "1 screen" : "\(count) screens" }
}

/// Every flow card's header and, while a card is open, its full map. A folded design card shows its
/// screen through the board's sleeping picture and the live screen, like any screen frame.
struct FlowCardLayer: View {
    let store: BoardStore
    let live: LiveScreenHost
    var flows: [StreamFlow] = []
    var screens: [StreamScreen] = []
    /// A sleeping screen's picture, by board screen id and size. The same one the board draws with.
    let screenPicture: (String, CGSize) -> SleepingScreen

    private struct Card {
        let element: BoardElement
        let state: FlowCardState
        let flow: PrototypeFlow
    }

    var body: some View {
        ZStack {
            ForEach(cards, id: \.element.id) { card in
                let box = store.camera.toView(BoardGeometry.box(of: card.element))
                if card.state.expanded, let map = FlowCards.map(for: card.element, flow: card.flow) {
                    FlowMapView(map: map, flow: card.flow, origin: box.origin, zoom: store.camera.zoom,
                                screenPicture: screenPicture,
                                onNode: { open(card, key: $0) }, onChip: { showSides(card, of: $0) })
                } else if card.flow.kind == .site, let node = card.flow.node(key: card.state.shown) {
                    FlowCardSiteContent(element: card.element, flow: card.flow, node: node)
                        .frame(width: box.width, height: box.height)
                        .position(x: box.midX, y: box.midY)
                }
                if let header = FlowCardPlacement.header(forCard: box, in: store.viewSize) {
                    FlowCardHeader(
                        name: card.flow.name, count: card.flow.screenCount, expanded: card.state.expanded,
                        canPlay: card.flow.kind == .design, playState: live.playState(of: card.element.id),
                        canGoBack: live.canGoBack(card.element.id),
                        onPlay: { live.togglePlay(card.element.id) },
                        onBack: { live.back(card.element.id) },
                        onToggle: { toggle(card) })
                        .frame(width: header.width, height: header.height)
                        .position(x: header.midX, y: header.midY)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var cards: [Card] {
        store.elements.compactMap { element in
            guard !element.isDeleted, let state = FlowCardState(element: element),
                  let flow = FlowCards.flow(for: element, flows: flows, screens: screens) else { return nil }
            return Card(element: element, state: state, flow: flow)
        }
    }

    /// See full flow / Fold. Opening puts the card's live screen to sleep first.
    private func toggle(_ card: Card) {
        if card.state.expanded {
            store.edit { FlowCardShift.setExpanded(false, cardID: card.element.id, mapSize: .zero, in: &$0, ids: store.ids) }
            return
        }
        if live.session?.elementID == card.element.id { live.sleep() }
        let map = FlowMapLayout.layout(flow: card.flow, openSides: Set(card.state.openSides), frameSize: card.state.foldedSize)
        store.edit { FlowCardShift.setExpanded(true, cardID: card.element.id, mapSize: map.size, in: &$0, ids: store.ids) }
    }

    /// A "+N more" chip: shows that node's side screens.
    private func showSides(_ card: Card, of key: String) {
        guard !card.state.openSides.contains(key) else { return }
        let sides = card.state.openSides + [key]
        let map = FlowMapLayout.layout(flow: card.flow, openSides: Set(sides), frameSize: card.state.foldedSize)
        store.edit { FlowCardShift.setOpenSides(sides, cardID: card.element.id, mapSize: map.size, in: &$0, ids: store.ids) }
    }

    /// A screen in the open map: fold onto it and start using it. An unbuilt design screen does nothing.
    private func open(_ card: Card, key: String) {
        if card.flow.kind == .design, card.flow.nodes.first(where: { $0.key == key })?.screenID == nil { return }
        store.edit { FlowCardShift.show(key, cardID: card.element.id, in: &$0, ids: store.ids) }
        if card.flow.kind == .design { live.playFromStart(card.element.id) }
    }
}

/// A flow card's header row: name, screen count, ‹ and ▶/■ while folded, and See full flow / Fold.
struct FlowCardHeader: View {
    let name: String
    let count: Int
    let expanded: Bool
    let canPlay: Bool
    let playState: ScreenPlayState
    let canGoBack: Bool
    let onPlay: () -> Void
    let onBack: () -> Void
    let onToggle: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.xs) {
            Text(name)
                .font(OrionFont.ui(size: OrionTextStyle.caption.size, weight: .semibold))
                .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
                .lineLimit(1)
                .truncationMode(.tail)
            Text(FlowCardPlacement.countLabel(count))
                .font(OrionFont.ui(size: OrionTextStyle.caption.size))
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .lineLimit(1)
            Spacer(minLength: OrionSpacing.xs)
            if !expanded && canPlay && canGoBack { ScreenBackButton(action: onBack) }
            if !expanded && canPlay { ScreenPlayButton(state: playState, action: onPlay) }
            Button(expanded ? "Fold" : "See full flow", action: onToggle)
                .buttonStyle(.borderless)
                .font(OrionFont.ui(size: OrionTextStyle.caption.size, weight: .semibold))
                .lineLimit(1)
        }
    }
}
```

- [ ] **Step 6: Let the renderer draw a folded card's screen**

In `apps/mac/Sources/Orion/Canvas/BoardRenderer.swift`, replace:

```swift
    let gridColor: Color
    let selectionColor: Color
```

with:

```swift
    let gridColor: Color
    let selectionColor: Color
    /// The board screen id a folded flow card shows, or nil. The canvas view supplies it.
    var flowScreen: (BoardElement) -> String? = { _ in nil }
```

and replace:

```swift
        case .embeddable:
            let screen = BoardFactory.screenID(fromLink: element.link).map { screenPicture($0, box.size) }
            drawSleepingScreen(screen ?? .unavailable, in: box, context: context)
```

with:

```swift
        case .embeddable:
            // An open flow card's map is drawn by FlowCardLayer.
            if FlowCardState(element: element)?.expanded == true { break }
            let id = BoardFactory.screenID(fromLink: element.link) ?? flowScreen(element)
            let screen = id.map { screenPicture($0, box.size) }
            drawSleepingScreen(screen ?? .unavailable, in: box, context: context)
```

- [ ] **Step 7: Wire it into the canvas view**

In `apps/mac/Sources/Orion/Canvas/NativeCanvasView.swift`, replace (the line Task 5 added):

```swift
        live.screens = { [weak frame] in frame?.visibleStream?.screens ?? [] }
```

with:

```swift
        live.screens = { [weak frame] in frame?.visibleStream?.screens ?? [] }
        live.flowHome = { [weak frame] element in
            FlowCards.shownBoardScreenID(of: element, flows: frame?.visibleStream?.flows ?? [],
                                         screens: frame?.visibleStream?.screens ?? [])
        }
```

Replace:

```swift
            BoardEventCatcher(interaction: interaction)
            // Above the catcher, but the page only accepts clicks inside its frame.
```

with:

```swift
            BoardEventCatcher(interaction: interaction)
            // Above the catcher so headers, map screens and chips take clicks; below the live page.
            FlowCardLayer(store: store, live: live, flows: frame.visibleStream?.flows ?? [],
                          screens: frame.visibleStream?.screens ?? [], screenPicture: screenPicture)
            // Above the catcher, but the page only accepts clicks inside its frame.
```

Replace:

```swift
            gridColor: OrionColorRole.border.resolve(in: scheme),
            selectionColor: OrionColorRole.selection.resolve(in: scheme)
        )
```

with:

```swift
            gridColor: OrionColorRole.border.resolve(in: scheme),
            selectionColor: OrionColorRole.selection.resolve(in: scheme),
            flowScreen: { [frame] element in
                FlowCards.shownBoardScreenID(of: element, flows: frame.visibleStream?.flows ?? [],
                                             screens: frame.visibleStream?.screens ?? [])
            }
        )
```

- [ ] **Step 8: Run the tests and build**

Run: `cd apps/mac && swift test --no-parallel --filter FlowCardLayerTests`
Expected: PASS (4 tests).

Run: `cd apps/mac && swift test --no-parallel --filter SleepingScreenRenderTests`
Expected: PASS.

Run: `cd apps/mac && swift test --no-parallel --filter ScreenPlayTests`
Expected: PASS.

Run: `cd apps/mac && swift build`
Expected: builds with no new warnings about `AnyView`, force unwraps or `print`.

- [ ] **Step 9: Commit**

```bash
git add apps/mac/Sources/Orion/Canvas/Live/FlowCardLayer.swift apps/mac/Sources/Orion/Canvas/Live/FlowMapView.swift \
  apps/mac/Sources/Orion/Canvas/Live/FlowCardSiteContent.swift apps/mac/Sources/Orion/Canvas/BoardRenderer.swift \
  apps/mac/Sources/Orion/Canvas/NativeCanvasView.swift apps/mac/Tests/OrionTests/Canvas/FlowCardLayerTests.swift
git commit -m "Flow cards on the Canvas: header, play, full-flow map and fold

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 10: Placement and focus for flows (1g)

**Files:**
- Modify: `apps/mac/Sources/Orion/Canvas/NativeCanvas.swift:55-72, 118-121, 217-232`
- Test: `apps/mac/Tests/OrionTests/Canvas/NativeCanvasWiringTests.swift`

**Interfaces:**
- Consumes: `StreamSnapshot.flows`, `StreamFlow`, `FlowPlan` (Task 6); `BoardFactory.flowCard/flowID/flowLinkPrefix` (Task 8).
- Produces:
  - `BoardScreenFrames.missing(screens:elements:ids:flows:)`, where `flows` defaults to `[]`, so the existing call and test still compile.
  - `BoardScreenFrames.element(showing screenID: String, elements: [BoardElement], screens: [StreamScreen], flows: [StreamFlow]) -> BoardElement?`.
  - Rules: built screens whose `screenKey` is a key in any **design** flow's plan get no loose frame. Each design flow with no live card gets one folded card, but only once its first main plan screen is built. The card is sized to that screen's form factor (`size(for:)`) and placed right of everything, after any new loose frames, 80 apart, at y 0.

- [ ] **Step 1: Write the failing tests**

Add inside `struct NativeCanvasWiringTests` in `apps/mac/Tests/OrionTests/Canvas/NativeCanvasWiringTests.swift`, after `aNewDesignLandsToTheRightOfTheBoard`:

```swift
    private let flowID = "0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a"

    private func onboarding() -> StreamFlow {
        StreamFlow(id: flowID, name: "Onboarding", kind: .design, status: .building, starID: nil, plan: FlowPlan(
            screens: [
                .init(key: "welcome", name: "Welcome", role: .main, from: nil, purpose: nil, samplePath: nil),
                .init(key: "signup", name: "Sign up", role: .main, from: nil, purpose: nil, samplePath: nil),
            ],
            links: []))
    }

    private func screen(_ n: Int, key: String, state: StreamScreen.State = .built, form: String = "mobile") -> StreamScreen {
        StreamScreen(id: "AAAAAAAA-0000-0000-0000-00000000000\(n)", name: key, state: state, versionID: "v\(n)",
                     formFactor: form, createdAt: Date(timeIntervalSince1970: 0), updating: false, screenKey: key)
    }

    @Test func aFlowsScreensLandAsOneCard() throws {
        let welcome = screen(1, key: "welcome")
        let signup = screen(2, key: "signup")
        let settings = screen(3, key: "settings", form: "desktop")
        let ids = BoardIDs.counting(now: 1)
        let existing = BoardFactory.frame(rect: CGRect(x: 0, y: 0, width: 100, height: 50), name: "Frame", ids: ids)
        let added = BoardScreenFrames.missing(screens: [welcome, signup, settings], elements: [existing], ids: ids,
                                              flows: [onboarding()])
        #expect(added.count == 2)
        #expect(BoardFactory.screenID(fromLink: added[0].link) == "ds-aaaaaaaa-0000-0000-0000-000000000003")
        #expect(added[0].x == 180)
        let card = added[1]
        #expect(BoardFactory.flowID(fromLink: card.link) == flowID)
        #expect(card.x == 180 + 1280 + 80)
        #expect(card.y == 0)
        #expect(card.width == 390 && card.height == 844)
        #expect(FlowCardState(element: card)?.expanded == false)
        #expect(BoardScreenFrames.missing(screens: [welcome, signup, settings], elements: [existing] + added, ids: ids,
                                          flows: [onboarding()]).isEmpty)
    }

    @Test func noCardUntilTheStartScreenIsBuilt() {
        let welcome = screen(1, key: "welcome", state: .building)
        let signup = screen(2, key: "signup")
        let ids = BoardIDs.counting(now: 1)
        #expect(BoardScreenFrames.missing(screens: [welcome, signup], elements: [], ids: ids, flows: [onboarding()]).isEmpty)
    }

    @Test func focusingAScreenFindsItsFrameOrItsFlowsCard() throws {
        let welcome = screen(1, key: "welcome")
        let loose = screen(3, key: "settings")
        let ids = BoardIDs.counting(now: 1)
        let frame = BoardFactory.screenFrame(screenID: "ds-aaaaaaaa-0000-0000-0000-000000000003",
                                             rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        let card = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 500, y: 0, width: 390, height: 844), ids: ids)
        let elements = [frame, card]
        #expect(BoardScreenFrames.element(showing: loose.id, elements: elements, screens: [welcome, loose],
                                          flows: [onboarding()])?.id == frame.id)
        #expect(BoardScreenFrames.element(showing: welcome.id, elements: elements, screens: [welcome, loose],
                                          flows: [onboarding()])?.id == card.id)
        #expect(BoardScreenFrames.element(showing: "nope", elements: elements, screens: [welcome, loose],
                                          flows: [onboarding()]) == nil)
    }
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd apps/mac && swift test --no-parallel --filter NativeCanvasWiringTests`
Expected: FAIL to compile (the `flows:` argument and `element(showing:...)` don't exist).

- [ ] **Step 3: Teach placement about flows**

In `apps/mac/Sources/Orion/Canvas/NativeCanvas.swift`, replace the whole `missing` function:

```swift
    static func missing(screens: [StreamScreen], elements: [BoardElement], ids: BoardIDs) -> [BoardElement] {
        let present = Set(elements.filter { !$0.isDeleted && $0.kind == .embeddable }
            .compactMap { BoardFactory.screenID(fromLink: $0.link) })
        var right = BoardGeometry.bounds(of: elements.filter { !$0.isDeleted })?.maxX
        var added: [BoardElement] = []
        for screen in screens where screen.state == .built {
            let boardID = "ds-" + screen.id.lowercased()
            guard BoardFactory.screenID(fromLink: BoardFactory.screenLinkPrefix + boardID) == boardID,
                  !present.contains(boardID) else { continue }
            let size = size(for: screen.formFactor)
            let origin = CGPoint(x: Double(right ?? -gap) + gap, y: 0)
            added.append(BoardFactory.screenFrame(screenID: boardID, rect: CGRect(origin: origin, size: size), ids: ids))
            right = origin.x + size.width
        }
        return added
    }
```

with:

```swift
    /// New frames for built screens, and one folded card per stored design flow. A screen that belongs to
    /// a flow gets no frame of its own. A card waits until its flow's start screen is built, so it can
    /// take that screen's size.
    static func missing(screens: [StreamScreen], elements: [BoardElement], ids: BoardIDs,
                        flows: [StreamFlow] = []) -> [BoardElement] {
        let live = elements.filter { !$0.isDeleted }
        let embeds = live.filter { $0.kind == .embeddable }
        let present = Set(embeds.compactMap { BoardFactory.screenID(fromLink: $0.link) })
        let cards = Set(embeds.compactMap { BoardFactory.flowID(fromLink: $0.link) })
        let designFlows = flows.filter { $0.kind == .design }
        let inFlows = Set(designFlows.flatMap { $0.plan.screens.map(\.key) })
        var right = BoardGeometry.bounds(of: live)?.maxX
        var added: [BoardElement] = []
        for screen in screens where screen.state == .built {
            if let key = screen.screenKey, inFlows.contains(key) { continue }
            let boardID = "ds-" + screen.id.lowercased()
            guard BoardFactory.screenID(fromLink: BoardFactory.screenLinkPrefix + boardID) == boardID,
                  !present.contains(boardID) else { continue }
            let size = size(for: screen.formFactor)
            let origin = CGPoint(x: Double(right ?? -gap) + gap, y: 0)
            added.append(BoardFactory.screenFrame(screenID: boardID, rect: CGRect(origin: origin, size: size), ids: ids))
            right = origin.x + size.width
        }
        for flow in designFlows where !cards.contains(flow.id) {
            guard let startKey = flow.plan.screens.first(where: { $0.role == .main })?.key,
                  let start = screens.first(where: { $0.state == .built && $0.screenKey == startKey }) else { continue }
            let size = size(for: start.formFactor)
            let origin = CGPoint(x: Double(right ?? -gap) + gap, y: 0)
            added.append(BoardFactory.flowCard(flowID: flow.id, rect: CGRect(origin: origin, size: size), ids: ids))
            right = origin.x + size.width
        }
        return added
    }

    /// The element that shows a design screen: its own frame, or else the card of the flow it belongs to.
    static func element(showing screenID: String, elements: [BoardElement], screens: [StreamScreen],
                        flows: [StreamFlow]) -> BoardElement? {
        let id = screenID.lowercased()
        let link = BoardFactory.screenLinkPrefix + "ds-" + id
        let live = elements.filter { !$0.isDeleted && $0.kind == .embeddable }
        if let frame = live.first(where: { $0.link == link }) { return frame }
        guard let key = screens.first(where: { $0.id.lowercased() == id })?.screenKey,
              let flow = flows.first(where: { $0.kind == .design && $0.plan.screens.contains { $0.key == key } })
        else { return nil }
        return live.first { BoardFactory.flowID(fromLink: $0.link) == flow.id }
    }
```

- [ ] **Step 4: Use them in the host**

In the same file, replace:

```swift
        let screens = frame.visibleStream?.screens
            .map { "\($0.id):\($0.state.rawValue):\($0.formFactor)" }
            .joined(separator: ",") ?? ""
        return "\(store.roomID)|\(ready)|\(screens)"
```

with:

```swift
        let screens = frame.visibleStream?.screens
            .map { "\($0.id):\($0.state.rawValue):\($0.formFactor)" }
            .joined(separator: ",") ?? ""
        let flows = frame.visibleStream?.flows
            .map { "\($0.id):\($0.status.rawValue)" }
            .joined(separator: ",") ?? ""
        return "\(store.roomID)|\(ready)|\(screens)|\(flows)"
```

Replace:

```swift
        let added = BoardScreenFrames.missing(
            screens: frame.visibleStream?.screens ?? [], elements: store.elements, ids: store.ids)
```

with:

```swift
        let added = BoardScreenFrames.missing(
            screens: frame.visibleStream?.screens ?? [], elements: store.elements, ids: store.ids,
            flows: frame.visibleStream?.flows ?? [])
```

Replace:

```swift
    private func focusScreen(_ screenID: String, in store: BoardStore) {
        let link = BoardFactory.screenLinkPrefix + "ds-" + screenID.lowercased()
        fit(store) { $0.kind == .embeddable && $0.link == link }
    }
```

with:

```swift
    /// Fits the screen's own frame, or the card of the flow it belongs to.
    private func focusScreen(_ screenID: String, in store: BoardStore) {
        guard let element = BoardScreenFrames.element(
            showing: screenID, elements: store.elements, screens: frame.visibleStream?.screens ?? [],
            flows: frame.visibleStream?.flows ?? []) else { return }
        fit(store) { $0.id == element.id }
    }
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `cd apps/mac && swift test --no-parallel --filter NativeCanvasWiringTests`
Expected: PASS, all tests including the old `aNewDesignLandsToTheRightOfTheBoard`.

- [ ] **Step 6: Run the full Mac suite once**

Run: `cd apps/mac && swift test --no-parallel`
Expected: PASS with 0 failures. Known flakes (see the Mac release parallel-test notes) should not appear with `--no-parallel`. If any test outside this plan's files fails, re-run that suite alone before investigating.

- [ ] **Step 7: Commit**

```bash
git add apps/mac/Sources/Orion/Canvas/NativeCanvas.swift apps/mac/Tests/OrionTests/Canvas/NativeCanvasWiringTests.swift
git commit -m "Stored flows land on the Canvas as one card each

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

## Manual check (after Task 10, by the orchestrator)

1. Open an old project with linked legacy screens. Press ▶ on a frame and tap a button that leads to another screen. The frame swaps in place, ‹ appears, ‹ goes back, and ■ returns to the frame's own screen.
2. Tap a button whose target doesn't exist. The capsule `That button doesn't lead anywhere yet` shows at the top of the Canvas.
3. Follow a link from a mobile frame to a desktop screen. The page letterboxes inside the frame, and the frame doesn't resize.
4. Flow cards can't be fully checked until Part 2 sends `flows`. A hand-made flow card can be checked by injecting a `flows` row in a debug build (optional).

---

## Self-review

**1. Spec coverage**

| Spec item | Task |
|---|---|
| 1a stream rows `screenKey`, `links` (legacy screen + layout actions; html/react `links` with target name; ≤80, ≤40; malformed dropped; old payloads decode) | 1 (web), 2 (Mac) |
| 1b harness posts `goto` for targets not in doc; key carried with route table; layout nav does the same | 3 |
| 1c `ScreenPlayRoute` (pure, back ≤50, key → screen) | 4 |
| 1c host swaps session in the same box, pushes back, keeps `usingIt` | 5 |
| 1c dead link pill | 5 (via `BoardStore.say`; see deviations) |
| 1c sleeping picture stays the element's own; letterbox; ‹ on header row; Stop clears route | 5 |
| 1d `PrototypeFlow` + edge rule (built links first; plan links for unbuilt `from`; out-of-flow links not drawn but still work on ▶) | 6 (drawing), 5 (▶ resolves any built key) |
| 1d `StreamFlow` decode (contract: Part 1 decodes) | 6 |
| 1e `FlowMapLayout` (row, 0.55 gap, 0.8 sides, chips, 62% arrows, curves, label 14 above, label hiding at 0.4) | 7 |
| 1f element, `orion-flow://`, customData, round-trip | 8 |
| 1f `FlowCardLayer` header (name, N screens, ▶/■ hidden while open, ‹, See full flow / Fold), folded via sleeping picture/live session, expanded map with pictures, accent/45% dashed lines, pill labels, node click folds and plays | 9 |
| 1f expand/fold shifting as one `store.edit`, fold restores | 8 (pure), 9 (one edit, undo test) |
| 1f `FlowCardSiteContent` placeholder (contract) | 9 |
| 1g `missing` skips flow screens, adds one card per flow; `focusWorkspaceScreen` fits the card | 10 |
| Errors: unbuilt plan screens show "Not built"; ▶ to them → pill; deleted screen drops out | 6 (rule), 9 (Not built), 5 (pill) |
| Testing list: ScreenPlayRoute, FlowEdges/`make`, FlowMapLayout, shifting + undo, StreamSnapshot fields present/absent, LiveFrameMessage goto (existing `LiveFrameMessageTests` already covers it), BoardDocument round-trip, web stream rows, harness goto | 1–10 |

No gaps for Part 1. Parts 2 and 3 are out of scope.

**2. Placeholder scan.** No "TBD", "TODO", "similar to" or "handle edge cases" steps. Every code step has full code. The one conditional instruction (Task 5, Step 6: icon weight `.bold`, else `.fill`) comes with a grep command to settle it.

**3. Type consistency (checked):**
- `StreamScreen(..., screenKey:, links:)`, used in Tasks 4, 5, 6, 9 and 10, matches Task 2.
- `ScreenPlayRoute.target(forKey:among:)`, `.boardScreenID(for:)`, `.pageSize(content:box:)`, `.letterbox(_:in:)`, `.deadLinkMessage` and `.route?.home/current` are defined in Task 4 and used in Task 5.
- The host API used in Task 9 (`togglePlay`, `back`, `canGoBack`, `playState(of:)`, `playFromStart`, `sleep`, `flowHome`, `screens`, `session?.elementID`) is all defined in Task 5. `LiveScreenSession.boardScreenID` is made readable in Task 5 and used in Tasks 5 and 9.
- `FlowPlan.Screen.init(key:name:role:from:purpose:samplePath:)`, `FlowPlan.Link.init(from:to:label:)` and `StreamFlow.init(id:name:kind:status:starID:plan:)` are defined in Task 6 and used in Tasks 6, 9 and 10.
- `PrototypeFlow.Node.init(key:name:screenID:samplePath:)`, `.SideNode.init(node:from:)`, `.Edge.init(from:to:label:isSide:)`, `sides(of:)`, `nodes`, `node(key:)`, `screenCount` and `boardScreenID(for:)` are defined in Task 6 and used in Tasks 7 and 9.
- `FlowMapLayout.layout(flow:openSides:frameSize:)`, `.chipSize`, `.showsLabels(atZoom:)`, `.node(_:)` and `Chip.title` are defined in Task 7 and used in Task 9.
- `FlowCardState` keys and `FlowCardShift.setExpanded/setOpenSides/show(_:cardID:in:ids:)` are defined in Task 8 and used in Tasks 9 and 10.
- `BoardFactory.flowCard(flowID:rect:ids:)`, `flowID(fromLink:)` and `flowLinkPrefix` are defined in Task 8 and used in Tasks 9 and 10.
- `ScreenBackButton(action:)` is defined in Task 5 and used in Task 9.
- `FakeLiveEngine.openedScreens` is defined in Task 5 and used in Tasks 5 and 9.
- `BoardScreenFrames.size(for:)` already exists and is used in Task 5.
