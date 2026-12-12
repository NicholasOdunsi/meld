# Native Canvas: dispatch guide (read before handing out any task)

Spec: `docs/superpowers/specs/2026-12-09-native-canvas-design.md`

This guide is for the **orchestrator** (the Claude session that hands tasks out and reviews them) and is pasted, in part, into every builder agent's brief. Builder agents may be weaker models (Grok 4.7 through Cursor, Sonnet, Haiku). The plans are written so a careful builder can do one task with no other context.

---

## 1. How the work flows

1. The orchestrator picks the next task(s) from the wave table below.
2. For each task it creates **one Conductor workspace** from `main` (or from the part's integration branch, see 4) and **one session** with the brief in section 3.
3. The builder does exactly that task, runs the checks, commits, pushes the branch and reports.
4. The orchestrator reviews (section 5). If it fails, the orchestrator sends the findings back to the **same** session. After two failed rounds the orchestrator fixes it or re-dispatches to a stronger model.
5. Passed tasks are merged into the part's integration branch: `native-canvas/part-1`, `native-canvas/part-2` and so on. **Nothing merges to `main` without the owner's go-ahead.** Merging to `main` deploys to production (web, gateway and database) about 5 minutes after CI.
6. When a part's last task passes, the orchestrator runs that part's acceptance checklist with the owner, then opens one PR from the integration branch to `main`.

## 2. Waves (what can run at the same time)

Tasks in the same wave touch different files and can run in parallel. A wave starts only when the wave before it is merged into the integration branch.

| Part | Wave | Tasks | Suggested model |
|---|---|---|---|
| 1 | 1 | 1.1 elements, 1.3 camera | Grok 4.7 high |
| 1 | 2 | 1.2 document, 1.4 geometry | Grok 4.7 high |
| 1 | 3 | 1.5 factory, 1.7 history+sync, 1.8 bridge | 1.5, 1.7: Grok 4.7 high · 1.8 (web + Swift): Grok 4.7 xhigh or Sonnet 5.5 |
| 1 | 4 | 1.6 editing, 1.9 store | Grok 4.7 xhigh |
| 1 | 5 | 1.10 renderer + view | Sonnet 5.5 (first UI, sets the pattern) |
| 1 | 6 | 1.11 select/move/keys, 1.13 dock/panel | Grok 4.7 xhigh |
| 1 | 7 | 1.12 create tools + text, 1.14 pictures | Grok 4.7 xhigh |
| 1 | 8 | 1.15 switch, wiring, acceptance | Sonnet 5.5 / Opus |
| 2 | 1 | 2.1 live engine (web) | Sonnet 5.5 |
| 2 | 2 | 2.2 wake screens | Sonnet 5.5 |
| 2 | 3 | 2.3 Tweak panel, 2.5 paste code | Grok 4.7 xhigh |
| 2 | 4 | 2.4 Code panel, 2.6 Build previews | Grok 4.7 xhigh |
| 2 | 5 | 2.7 Sizes | Grok 4.7 xhigh |
| 2 | 6 | 2.8 acceptance | Opus |
| 3 | 1 | 3.1 page tree, 3.2 remove/move/add (TS), 3.4 checkpoints | Grok 4.7 xhigh |
| 3 | 2 | 3.3 classes/tokens/pages (TS), 3.5 Layers tab | Grok 4.7 xhigh |
| 3 | 3 | 3.6 Styles/Brand/Pages tabs | Grok 4.7 xhigh |
| 3 | 4 | 3.7 History tab + auto checkpoints | Grok 4.7 xhigh |
| 3 | 5 | 3.8 acceptance | Opus |
| 4 | 1 | 4.1 Waly drawing, 4.2 circling | Grok 4.7 xhigh |
| 4 | 2 | 4.3 voice edits | Sonnet 5.5 |
| 4 | 3 | 4.4 default on + final acceptance | Opus |

Why these are in order, not parallel: 1.5 uses `BoardGeometry` (1.4) and `BoardDocument` (1.2); 1.14 passes its picker into the chrome 1.13 builds; 2.6 reuses `TweakFieldRow` from 2.3; 3.2 and 3.3 both edit `cli.ts`; 3.6 and 3.7 both edit `PreviewEditPanel`.

Parts 2–4 carry less code inline than Part 1. Each starts with an **orchestrator refresh step**: re-read the plan against the merged code of the part before it, fix moved paths and names, and only then dispatch.

## 3. The builder brief (paste this, then the task)

```
You are building ONE task of Orion's Native Canvas. Work only in this workspace.

Read, in this order, before writing code:
1. AGENTS.md (repo root)
2. docs/superpowers/specs/2026-12-09-native-canvas-design.md, the "How it works" section
3. docs/superpowers/plans/2026-12-09-native-canvas-dispatch-guide.md, sections 3 and 4
4. Your task, in docs/superpowers/plans/<plan file>: "Task <N>" (only that task)
5. For any Swift: .claude/skills/swiftui-pro/SKILL.md and the references it points to

Do exactly what the task says, step by step, test first. Don't change files the task
doesn't list. If the task looks wrong or impossible, STOP and report why.
Don't improvise a different design.

When done:
- Run every command in the task's "Verify" step and paste the final summary lines.
- Commit with the message the task gives (end it with the Co-Authored-By line the session uses).
- Push the branch. Don't open a PR. Don't merge anything.
- Report: files changed, test summary lines, anything you were unsure about.
```

## 4. Code rules (every task, no exceptions)

**Swift (apps/mac, packages/orion-design-system)**

- Swift 6 language mode, strict concurrency. No `@unchecked Sendable` unless the task shows it.
- Pure logic goes in `OrionAppCore/Canvas/` and imports only `Foundation` (and `CoreGraphics` for `CGPoint`/`CGRect`). No SwiftUI or AppKit there.
- Views and stores go in `Orion/Canvas/`. Stores are `@MainActor @Observable final class`. No `ObservableObject`, `@Published` or `@StateObject`.
- No force unwraps (`!`), no `try!`, no `fatalError` outside unreachable `switch` defaults the task shows.
- No `print`. No `AnyView`. No `DispatchQueue.main.async` in new code (use `Task { @MainActor in }` or async/await).
- No new package dependencies.
- Files stay under ~350 lines. If one grows past that, split it the way the task's file list says.
- Colours, spacing, radii and fonts come from `OrionDesignSystem` (`OrionColorRole.x.resolve(in: scheme)`, `OrionSpacing`, `OrionRadius`, `OrionFont.ui(size:)`). No raw hex in views. The one exception is element colours, which are data read from the board.
- **Flat rule:** no drop shadows. Depth comes from colour and borders only.
- User-facing text is plain, short and friendly, copied exactly from the task.
- Tests use Swift Testing (`import Testing`, `@Test`, `#expect`), never XCTest.

**TypeScript (apps/web, packages/*)**

- Follow AGENTS.md (Astryx components, tokens, no raw `<div>` layout in UI).
- Validate every bridge input with zod and check `roomId` against the page's room.
- Tests are vitest, colocated (`x.ts` + `x.test.ts`).

**Verify commands**

- Swift: `cd apps/mac && swift build && swift test 2>&1 | tail -5`
- Web: `pnpm --filter @meld/web test -- <pattern>` and `pnpm --filter @meld/web typecheck`
- Preview-edit helper: `pnpm --filter @meld/preview-edit test && pnpm --filter @meld/preview-edit build` (the build rewrites `apps/mac/Sources/Orion/Resources/PreviewEdit/*`, so commit those too. CI checks they're up to date.)
- CI runs on Linux and never runs Swift tests, so the builder's local `swift test` is the only gate. Paste its result.

## 5. Orchestrator review checklist (per task)

Read the diff (`git diff native-canvas/part-N...<branch>`). Fail the task on any of these:

1. Files changed outside the task's list (except the generated PreviewEdit bundle).
2. Any rule in section 4 broken.
3. A test missing that the task named, or tests that only check "doesn't crash".
4. Names or signatures differ from the task's **Interfaces** block. Later tasks depend on them.
5. Builder didn't paste passing `swift test` / vitest summaries, or the orchestrator's own run fails.
6. Copy differs from the task's exact strings.
7. Any change to board JSON that drops, renames or re-types a field it didn't own.

Then run the task's tests yourself and merge into the integration branch with `git merge --no-ff`.

## 6. Conductor mechanics (for the orchestrator)

- Create the workspace with `CreateWorkspace` (repository meld, base branch = integration branch), then `CreateSession` with agent `cursor`, model `grok-4.7`, effort as in the wave table. Name the session `NC <task number> <task title>`.
- Wait with `WaitForSessions`. Read the report with `ListSessionMessages`.
- Track progress in `.context/native-canvas-progress.md` of the orchestrator workspace: one line per task with its state (queued, building, review, merged), branch and notes.
