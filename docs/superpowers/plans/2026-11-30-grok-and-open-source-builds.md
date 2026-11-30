# Grok and open-source builds — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let Orion builds run on Grok (xAI CLI) and open-source models (OpenCode + OpenRouter) as well as Claude Code and Codex, managed from a new "AI connections" section in the Mac app's Settings.

**Architecture:** The pinned T3 build engine (0.1.11) already has `grok` and `opencode` drivers. The connector installs the two CLIs at pinned versions, registers them as engine provider instances, reports their status, and maps build tasks to them. The OpenRouter key lives in the macOS Keychain and is injected into the engine's environment. The web app accepts the two new providers for builds, stores a per-device build preference, and exposes it to the Mac app via a shelf-token API.

**Tech Stack:** TypeScript (zod, vitest), Next.js route handlers/server actions, Supabase Postgres (plpgsql + pgTAP), Swift/SwiftUI (Swift Package tests).

**Spec:** `docs/superpowers/specs/2026-11-30-grok-and-open-source-builds-design.md` — read the "Decisions" section before starting any task.

## Global Constraints

- Node for every pnpm/vitest command: `export PATH="$HOME/.nvm/versions/node/v22.23.2/bin:$PATH"` (the default `node` is v18 and breaks vitest).
- Provider ids: `grok`, `opencode`. User-facing labels: `Grok`, `Open-source models`.
- `grok` and `opencode` are **build-only**. Content tasks (PRD, research, design, room replies) must never route to them. Contracts export `BUILD_PROVIDERS = ["claude","codex","grok","opencode"]` and `CONTENT_PROVIDERS = ["claude","codex","deepseek"]`.
- Pins: `@xai-official/grok@1.0.77` integrity `sha512-zNGi+PGXR/cxL3URtxEIHX91Lm06jOb28ra98FWEO9keIJOO83Pr67rpmLtwufp7A51NvMM4Nm0Kh77/9l9rQg==`; `opencode-ai@1.15.13` integrity `sha512-9LvgcILITiYPsKrBYSHQYR4ur/WBQYMHN5jEnboa/NVboPyl+WBGgvDHQ2SJasPpBmCAd2YTTorz2uMbcF7Hhw==`.
- Grok models: default `grok-build`. Open-source models (exact strings): `openrouter/qwen/qwen3-coder-next` (default), `openrouter/moonshotai/kimi-k2.7-code`, `openrouter/z-ai/glm-5.3`, `openrouter/deepseek/deepseek-v3.2`.
- Engine instance ids: `claude→claudeAgent`, `codex→codex`, `grok→grok`, `opencode→opencode`.
- OpenRouter key: Keychain service `com.meld.agent`, account `provider-key.openrouter`. Never logged, never sent to Orion servers, never written to `settings.json`; it reaches OpenCode only as `OPENROUTER_API_KEY` in the engine child environment.
- Web UI follows `AGENTS.md` (Astryx components, tokens, no raw div/hex/px).
- Commit after each task with a message ending `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Never push.

---

### Task 1: Contracts — new providers, build/content split, web label maps

**Files:**
- Modify: `packages/contracts/src/ai.ts` (ProviderSchema ~line 31)
- Modify every `Record<Provider, …>` in web: `apps/web/src/features/activity/describe.ts:6`, `features/ai/components/ai-connection-setup.tsx:45`, `features/ai/components/agent-task-state.tsx:22`, `features/ai/components/agent-activity.tsx:11`, `features/rooms/components/provider-models.ts:11`, `features/rooms/components/conversation.tsx:285`, `features/rooms/components/agent-routing-chip.tsx:18,26`
- Modify: `apps/web/src/features/ai/components/use-pairing-code.ts:32` (`providerLabel`)
- Modify: content-routing readers so they only consider `CONTENT_PROVIDERS` — start from `apps/web/src/features/ai/agent-readiness.ts` (`resolveAgentReadiness`) and `features/rooms/components/provider-models.ts`; grep `providers.filter` / `provider.provider ===` under `apps/web/src/features` for other pickers.
- Create: `apps/web/public/grok-mark.svg`, `apps/web/public/opencode-mark.svg` (simple neutral marks, not the real logos: Grok = 24×24 rounded square with the letter "G"; OpenCode = rounded square with "</>"). Use `currentColor` fills.
- Test: `packages/contracts/src/ai.test.ts` (create if absent, else extend), the existing tests beside each modified web module.

**Interfaces — Produces:**
```ts
export const ProviderSchema = z.enum(["codex", "claude", "deepseek", "grok", "opencode"]);
export const BUILD_PROVIDERS = ["claude", "codex", "grok", "opencode"] as const;
export type BuildProvider = (typeof BUILD_PROVIDERS)[number];
export const BuildProviderSchema = z.enum(BUILD_PROVIDERS);
export const CONTENT_PROVIDERS = ["claude", "codex", "deepseek"] as const;
export type ContentProvider = (typeof CONTENT_PROVIDERS)[number];
export function isBuildProvider(p: Provider): p is BuildProvider;
export function isContentProvider(p: Provider): p is ContentProvider;
export const PROVIDER_DISPLAY_NAME: Record<Provider, string>; // codex "Codex", claude "Claude Code", deepseek "DeepSeek", grok "Grok", opencode "Open-source models"
```

- [ ] **Step 1: Write failing contract tests**
```ts
import { describe, expect, it } from "vitest";
import { ProviderSchema, BuildProviderSchema, isBuildProvider, isContentProvider, PROVIDER_DISPLAY_NAME } from "./ai";

describe("providers", () => {
  it("accepts grok and opencode", () => {
    expect(ProviderSchema.parse("grok")).toBe("grok");
    expect(ProviderSchema.parse("opencode")).toBe("opencode");
  });
  it("splits build and content providers", () => {
    expect(isBuildProvider("grok")).toBe(true);
    expect(isBuildProvider("deepseek")).toBe(false);
    expect(isContentProvider("opencode")).toBe(false);
    expect(isContentProvider("claude")).toBe(true);
    expect(BuildProviderSchema.safeParse("deepseek").success).toBe(false);
  });
  it("names every provider", () => {
    expect(PROVIDER_DISPLAY_NAME.opencode).toBe("Open-source models");
    expect(Object.keys(PROVIDER_DISPLAY_NAME).sort()).toEqual([...ProviderSchema.options].sort());
  });
});
```
- [ ] **Step 2:** `pnpm --filter @meld/contracts exec vitest run src/ai.test.ts` → FAIL.
- [ ] **Step 3:** Implement the Produces block in `ai.ts` (export from the package index if `ai.ts` exports are re-exported there).
- [ ] **Step 4:** Run the test → PASS. Then `pnpm --filter web exec tsc --noEmit -p .` and `pnpm --filter @meld/connector exec tsc --noEmit -p .` — fix every exhaustiveness error. Web maps: add `grok: "Grok"`, `opencode: "Open-source models"` (marks `/grok-mark.svg`, `/opencode-mark.svg`); `providerLabel` returns `PROVIDER_DISPLAY_NAME[provider]` (keep "Claude" wording where a test pins it — check the test before changing copy). `FALLBACK_MODELS` for the new providers uses the Global Constraints model lists. In connector, `Partial<Record<…>>` maps need no entry; exhaustive `Record<ManagedCliProvider,…>` maps are Task 3's job — if tsc fails there only because `ManagedCliProvider` didn't change, leave it.
- [ ] **Step 5:** Add a test beside `agent-readiness.ts` proving a device whose only ready provider is `grok` is **not** content-ready, then make readers filter with `isContentProvider`. Run `pnpm --filter web exec vitest run src/features/ai src/features/rooms src/features/activity` → PASS.
- [ ] **Step 6:** Commit `Contracts: add grok and opencode providers (build-only)`.

---

### Task 2: Database — enum values, status cap, build queue, build preference RPCs

**Files:**
- Create: `supabase/migrations/20261130120000_grok_opencode_providers.sql`
- Create: `supabase/tests/grok_opencode_providers.test.sql`

**Interfaces — Produces (SQL):**
- `public.ai_provider` gains `'grok'`, `'opencode'`.
- `public.upsert_provider_connections(uuid, jsonb)` accepts up to **5** statuses and providers `('codex','claude','deepseek','grok','opencode')`. Copy the full latest body from `supabase/migrations/20261108000003_deepseek_provider.sql` and change only those two checks.
- `public.queue_build_task(...)` (latest body in `supabase/migrations/20261124080901_build_task_queue.sql` — grep later migrations for a newer `create or replace function public.queue_build_task` and use the newest) accepts `target_provider in ('claude','codex','grok','opencode')`. Do the same for any other build function with a `('claude', 'codex')` provider check (grep `'claude', 'codex'` across migrations; use the newest definition of each).
- Columns: `alter table public.execution_devices add column preferred_build_provider public.ai_provider null, add column preferred_build_model text null check (preferred_build_model is null or char_length(btrim(preferred_build_model)) between 1 and 200), add constraint execution_devices_preferred_build_provider_check check (preferred_build_provider is null or preferred_build_provider in ('claude','codex','grok','opencode'));`
- `public.set_build_preference(actor_user_id uuid, target_provider public.ai_provider, target_model text) returns void` — security definer, `set search_path = ''`, updates the actor's single active, non-revoked device; raises `no_active_device` (P0001) if none; null provider clears both columns. `revoke all … from public, anon, authenticated; grant execute … to service_role;`
- `public.list_ai_connections(actor_user_id uuid) returns jsonb` — security definer, same grants; returns `{"deviceId": uuid|null, "deviceName": text|null, "preferredProvider": text|null, "preferredModel": text|null, "providers": [ {provider, installation, authentication, compatibility, version, models, defaultModel} … ]}` for the actor's active device (read provider rows from the same table `upsert_provider_connections` writes — read that function to find it). No device → `deviceId` null and `providers` `[]`.

Note: `alter type … add value` cannot be used in the same transaction as statements that use the new value. Put the two `alter type` lines first and reference the new values only as text literals inside function bodies and `in (...)` checks on `::text` casts (e.g. `preferred_build_provider::text in (...)`), which is safe.

- [ ] **Step 1: Write the pgTAP test** (follow `supabase/tests/workspace_attention.test.sql` style): `has_function` for both RPCs; `anon` and `authenticated` lack EXECUTE on both; `enum_has_labels`/`ok(… 'grok' = any(enum_range…))`; insert a user + active device fixture (copy fixture style from an existing test that creates `execution_devices` rows — grep `insert into public.execution_devices` in `supabase/tests`), call `upsert_provider_connections` with 5 statuses → lives_ok; with a sixth → throws `invalid_provider_connections`; `set_build_preference(user, 'grok', 'grok-build')` then `list_ai_connections(user) ->> 'preferredProvider' = 'grok'`; `set_build_preference(user, 'deepseek', null)` → throws (check constraint); user without device → `set_build_preference` throws `no_active_device` and `list_ai_connections` returns `deviceId` null.
- [ ] **Step 2: Apply on a scratch DB and run the test.** Use the "branch-pure pgTAP" recipe: create scratch DB `meld_scratch_grok` in container `supabase_db_meld`, clone schema-only from `postgres`, `drop schema public cascade; create schema public;`, `alter default privileges for role postgres in schema public revoke execute on functions from public;`, `create extension if not exists pgtap with schema extensions;`, replay **all** `supabase/migrations/*.sql` in filename order as `postgres` with `docker exec -i supabase_db_meld psql -v ON_ERROR_STOP=1 -U postgres -d meld_scratch_grok < file`, then run the new test file the same way. Expect FAIL before the migration exists (or the migration replay to be the thing under test). If Docker/Supabase is not running, start colima + `supabase start` (`which supabase` must be `~/.local/share/supabase/supabase`, CLI 2.109.1). NEVER run `supabase db reset`.
- [ ] **Step 3:** Write the migration.
- [ ] **Step 4:** Re-create the scratch DB, replay, run the new test plus `supabase/tests/*build*.test.sql` and any test mentioning `upsert_provider_connections` → all `ok`. Drop the scratch DB.
- [ ] **Step 5:** Commit `DB: grok/opencode providers and build preference`.

---

### Task 3: Connector — install, detect and sign in to Grok and OpenCode

**Files:**
- Modify: `apps/connector/src/providers/release-manifest.ts` (schema ~line 75-115, RELEASES ~line 120-190)
- Modify: `apps/connector/src/providers/provider-installer.ts` (`MANAGED_CLI_PROVIDERS` ~line 120, `PROVIDER_BINARY`, `PROVIDER_CONFIG_VARIABLE`, `managedProviderEnvironment`)
- Modify: `apps/connector/src/providers/provider-detector.ts` (`STATUS_COMMAND`, `detect`, `authentication`)
- Modify: `apps/connector/src/providers/provider-setup.ts` (`LOGIN_COMMAND` ~line 57)
- Test: the `*.test.ts` beside each.

**Interfaces — Consumes:** `ProviderSchema` (Task 1). **Produces:**
```ts
export const MANAGED_CLI_PROVIDERS = ["codex", "claude", "grok", "opencode"] as const;
// release-manifest: RELEASES.providers.grok / .opencode with { package, version, integrity, models, defaultModel }
// provider-detector: opencode authentication is decided by an injected `hasOpenRouterKey(): Promise<boolean>` dependency
export interface ProviderDetectorDependencies { paths; fileSystem; processRunner; hasOpenRouterKey?: () => Promise<boolean> }
```

- [ ] **Step 1: Failing tests.**
  - manifest: `providerRelease("grok")` → `{ package: "@xai-official/grok", version: "1.0.77", defaultModel: "grok-build" }`; `providerRelease("opencode").package === "opencode-ai"`, `.defaultModel === "openrouter/qwen/qwen3-coder-next"`, `.models` equals the 4 Global Constraints strings; schema still rejects a non-npm name like `"../evil"`.
  - installer: `PROVIDER_BINARY.grok === "grok"`, `PROVIDER_BINARY.opencode === "opencode"`; `managedProviderEnvironment` for `grok` sets `GROK_HOME` to `paths.providerHome("grok")`; for `opencode` sets `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_CACHE_HOME`, `XDG_STATE_HOME` under `paths.providerHome("opencode")` (look at how codex/claude tests assert their config variable and mirror them).
  - detector: grok installed + `grok models` exit 0 → `authentication: "authenticated"`; exit non-zero or output containing `grok login` → `"signed_out"`. opencode installed + `hasOpenRouterKey` resolves true → `"authenticated"`; false → `"signed_out"`. Version probe for both uses `--version` and must contain the pinned version.
  - setup: grok login runs `["login"]`; opencode setup completes install and returns without launching a browser login, leaving status `signed_out` when there is no key (read how `ProviderSetup` sequences install → login → poll; add an explicit "no browser login" branch for `opencode`).
- [ ] **Step 2:** `cd apps/connector && pnpm exec vitest run src/providers` → FAIL.
- [ ] **Step 3: Implement.**
  - Manifest schema: change the `package` regex to `/^(?:@[a-z0-9][a-z0-9-]*\/)?[a-z0-9][a-z0-9.-]*$/` and update its message to "package must be an npm package name". Add `grok` and `opencode` to the `providers` object schema (use `ProviderReleaseSchema`; Claude keeps its stricter schema). Add RELEASES entries using Global Constraints pins.
  - `STATUS_COMMAND.grok = ["models"]`; `STATUS_COMMAND.opencode` is unused (key-based) — model it as a separate branch in `authentication()`.
  - `LOGIN_COMMAND.grok = ["login"]`, `LOGIN_COMMAND.opencode = []` and skip login when empty.
  - Grok signed-in rule (mirror the engine): exit code 0 and combined output does not match `/grok login|not logged in|unauthenticated/i`.
- [ ] **Step 4:** Run `pnpm exec vitest run` (whole connector) and `pnpm exec tsc --noEmit -p .` → PASS.
- [ ] **Step 5:** Commit `Connector: manage Grok and OpenCode CLIs`.

---

### Task 4: Connector — OpenRouter key, engine registration, build mapping

**Files:**
- Create: `apps/connector/src/pairing/provider-key-store.ts` + `provider-key-store.test.ts`
- Modify: `apps/connector/src/cli.ts` (`runCli` switch ~line 357)
- Modify: `apps/connector/src/engine/engine-process.ts` (`writeEngineProviderSettings` ~line 65, engine env ~line 50)
- Modify: `apps/connector/src/tasks/build-task.ts` (~line 44 and ~line 64)
- Modify: `apps/connector/src/agent.ts` (pass `hasOpenRouterKey` to `ProviderDetector`)
- Test: `cli.test.ts`, `engine-process.test.ts`, `build-task.test.ts` (or the existing test beside build-task).

**Interfaces — Produces:**
```ts
export const OPENROUTER_KEY_ACCOUNT = "provider-key.openrouter";
export class ProviderKeyStore {
  constructor(runner: CommandRunner);
  read(): Promise<string | undefined>;      // security find-generic-password -s com.meld.agent -a provider-key.openrouter -w ; exit 44 → undefined
  save(key: string): Promise<void>;         // validates /^sk-or-[A-Za-z0-9_-]{16,}$/ else throws "That doesn't look like an OpenRouter key."; add-generic-password -U -s … -a … -w <key>
  clear(): Promise<void>;                   // delete-generic-password; exit 44 is fine
}
export function buildInstanceId(provider: BuildProvider): "claudeAgent" | "codex" | "grok" | "opencode";
// cli: `cli key set openrouter` (reads key from stdin, trims), `cli key clear openrouter`; both then run
// `launchctl kickstart -k gui/<uid>/<paths.launchLabel>` (ignore failure, print "Saved. The connector is restarting.")
```

- [ ] **Step 1: Failing tests.**
  - key store with a fake `CommandRunner` recording calls: `save("sk-or-v1-abcdefghijklmnop")` calls `/usr/bin/security` with `add-generic-password -U -s com.meld.agent -a provider-key.openrouter -w sk-or-v1-abcdefghijklmnop`; `save("hello")` throws without calling the runner; `read()` returns trimmed stdout on exit 0 and `undefined` on exit 44; any other exit code throws an error whose message does **not** contain the key.
  - cli: `runCli(["key","set","openrouter"], deps)` with stdin `"sk-or-v1-abcdefghijklmnop\n"` saves the trimmed key and kicks the agent; `["key","set","grok"]` throws the usage error; key never appears in `output` calls. Add `readStdin(): Promise<string>` and `keyStore` to `CliDependencies`.
  - engine-process: `writeEngineProviderSettings` writes `providerInstances.grok = { driver: "grok", enabled: true, config: { binaryPath: <providerCurrent("grok")>/node_modules/.bin/grok, homePath: <providerHome("grok")> } }` and the same for `opencode`, keeping claudeAgent/codex as today; the settings JSON never contains `OPENROUTER_API_KEY`. Engine environment builder: given a key, the child env has `OPENROUTER_API_KEY`; without one it is absent.
  - build-task: provider `grok` with no model → `modelSelection { instanceId: "grok", model: "grok-build" }`; `opencode` → `{ instanceId: "opencode", model: "openrouter/qwen/qwen3-coder-next" }`; `deepseek` → throws "Select a connected coding AI for this build."
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3: Implement.** In `build-task.ts` replace the claude/codex guard with `if (!isBuildProvider(payload.provider)) throw new Error("Select a connected coding AI for this build.");` and use `buildInstanceId`. Widen `BuildModel.instanceId` in `engine/engine-client.ts:222` to the four ids. The engine env function must read the key through an injected `ProviderKeyStore` (do not read the Keychain inside `writeEngineProviderSettings`).
  - Out-of-credits: in the build event projection (`engine/build-projection.ts`), when a turn fails with text matching `/insufficient (credits|balance)|payment required|\b402\b|quota exceeded/i`, set the Star's last step / failure text to "Out of credits with this AI's provider. Top up, or pick another AI in Settings → AI connections." Add a projection test.
- [ ] **Step 4:** `pnpm exec vitest run && pnpm exec tsc --noEmit -p .` in `apps/connector` → PASS.
- [ ] **Step 5:** Commit `Connector: OpenRouter key, engine registration, build mapping for Grok/OpenCode`.

---

### Task 5: Web — builds use the new providers and the preference; connection cards

**Files:**
- Modify: `apps/web/src/features/rooms/build-actions.ts` (`Target` line 11, `managedProvider` lines 43-50)
- Modify: `apps/web/src/features/ai/device-service.ts` (expose `preferredBuildProvider`, `preferredBuildModel` on the device)
- Modify: devices page `apps/web/src/app/(app)/[workspaceId]/settings/devices/page.tsx`, `features/ai/components/connect-device.tsx` (list providers to connect: claude, codex, grok, opencode; never deepseek), auto-start on `?connect=<provider>`.
- Test: `build-actions.test.ts` (create beside if absent), `connect-device.test.tsx`, devices page test if present.

**Interfaces — Consumes:** `BuildProviderSchema`, `isBuildProvider`, `PROVIDER_DISPLAY_NAME` (Task 1); `execution_devices.preferred_build_provider/model` (Task 2).
**Produces:** `export function pickBuildProvider(providers: ProviderStatus[], requested: BuildProvider | null | undefined, preferred: BuildProvider | null): BuildProvider` (pure, exported from `features/rooms/build-provider.ts`).

- [ ] **Step 1: Failing tests** for `pickBuildProvider`: ready = installed+authenticated+supported. requested ready → requested; requested not ready → throws `"Grok isn't connected on the linked Mac. Connect it in Settings → AI connections."` (uses display name); no request + preferred ready → preferred; preferred not ready → first ready in `BUILD_PROVIDERS` order; nothing ready → throws `"Connect a coding AI (Claude Code, Codex, Grok or Open-source models) on the linked Mac to build."`; deepseek in the list is ignored.
- [ ] **Step 2:** `pnpm --filter web exec vitest run src/features/rooms/build-provider.test.ts` → FAIL.
- [ ] **Step 3:** Implement `pickBuildProvider`; `managedProvider` calls it with the device's statuses and preference; `Target.provider` becomes `BuildProviderSchema.nullish()`. When the request has no model and the chosen provider equals the preferred one, pass `preferred_build_model` as `target_model`.
- [ ] **Step 4:** Connect cards: `connect-device.tsx` renders one Connect per build provider (Astryx components, marks from Task 1). The open-source card shows supporting text "Add your OpenRouter key in the Orion Mac app → Settings → AI connections, then press Connect." When the page URL has `?connect=grok|opencode|claude|codex`, the matching setup starts once on mount (guard against double start in React strict mode with a ref). Tests: renders four providers; `?connect=grok` triggers exactly one create-setup call for `grok`.
- [ ] **Step 5:** `pnpm --filter web exec vitest run src/features/rooms src/features/ai "src/app/(app)"` and `pnpm --filter web exec tsc --noEmit -p .` → PASS.
- [ ] **Step 6:** Commit `Web: build with Grok/open-source, honour build preference, connect cards`.

---

### Task 6: Web — `api/shelf/ai-connections` for the Mac app

**Files:**
- Create: `apps/web/src/app/api/shelf/ai-connections/route.ts` + `route.test.ts`
- Modify: `packages/contracts/src/` (add `AIConnectionsResponseSchema`, `BuildPreferenceRequestSchema` next to other shelf contracts — grep `ShelfRoom` to find the file)

**Interfaces — Consumes:** `list_ai_connections`, `set_build_preference` (Task 2), `authenticateShelfRequest`, `createShelfServerClient`, `shelfError` (see `app/api/shelf/rooms/route.ts`).
**Produces (JSON):**
```ts
// GET → 200
type AIConnectionsResponse = {
  device: { id: string; name: string } | null;
  preferred: { provider: BuildProvider; model: string | null } | null;
  providers: Array<{ provider: BuildProvider; label: string; state: "connected" | "not_connected" | "needs_attention";
                     detail: string | null; models: string[]; defaultModel: string | null }>; // always the 4 build providers, in BUILD_PROVIDERS order
  devicesUrl: string; // `/${workspaceId}/settings/devices`
};
// PATCH body { provider: BuildProvider | null, model: string | null } → 204
```
State rule: `connected` = installed+authenticated+supported; `not_connected` = not_installed or no row; else `needs_attention` with `detail` ("Sign in again", "Update needed", "Add your OpenRouter key" for opencode signed_out).

- [ ] **Step 1: Failing route tests** (copy the mocking style from `app/api/shelf/rooms/route.test.ts`): unauthorized → shelf 401 shape; GET maps an RPC payload with claude connected, grok signed_out, opencode signed_out → states `connected`, `needs_attention` ("Sign in again"), `needs_attention` ("Add your OpenRouter key"), codex missing → `not_connected`; PATCH `{provider:"grok",model:"grok-build"}` calls `set_build_preference` with `actor_user_id` = principal; PATCH `{provider:"deepseek"}` → 400; RPC `no_active_device` → 409 `{ error: "Connect your Mac first." }`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement (pure mapper in `features/ai/ai-connections.ts` with its own unit test). **Step 4:** Run route + mapper tests + `tsc` → PASS.
- [ ] **Step 5:** Commit `Web: shelf API for AI connections`.

---

### Task 7: Mac app — "AI connections" in Settings, OpenRouter key, Settings window fix

**Files:**
- Modify: `apps/mac/Sources/ShelfCore/Network/OrionClient.swift`, `URLSessionOrionClient.swift`, and every type conforming to `OrionClient` (grep `: OrionClient` in `Sources` and `Tests`).
- Create: `apps/mac/Sources/ShelfCore/Network/AIConnections.swift` (Codable models matching Task 6).
- Create: `apps/mac/Sources/Orion/Shelf/Settings/AIConnectionsSection.swift`, `apps/mac/Sources/Orion/Shelf/Settings/ConnectorKeyHelper.swift`
- Modify: `apps/mac/Sources/Orion/Shelf/Settings/SettingsView.swift`
- Test: `apps/mac/Tests/…` (find the ShelfCore tests target; add `AIConnectionsDecodingTests.swift`, `ConnectorKeyHelperTests.swift`).

**Interfaces — Consumes:** Task 6 JSON; connector CLI `key set|clear openrouter` (Task 4).
**Produces:**
```swift
public struct AIConnections: Codable, Sendable, Equatable { public let device: Device?; public let preferred: Preferred?; public let providers: [Provider]; public let devicesUrl: String }
// protocol OrionClient additions:
func aiConnections(token: String) async throws(ShelfAPIError) -> AIConnections
func setBuildPreference(provider: String?, model: String?, token: String) async throws(ShelfAPIError)
// ConnectorKeyHelper
struct ConnectorKeyHelper { 
  static func command(root: URL) -> (executable: URL, arguments: [String]) // node = root/runtime/current/bin/node, script = root/connector/current/cli.mjs (verify the real cli entry name in ~/Library/Application Support/Meld/connector/current and in apps/connector/package.json build output)
  func save(_ key: String) async throws // runs `<node> <cli> key set openrouter`, writes key to stdin, never in arguments
  func clear() async throws
}
```

- [ ] **Step 1: Failing Swift tests:** decoding a sample Task 6 JSON; `ConnectorKeyHelper` with an injected process runner records arguments `["<cli>", "key", "set", "openrouter"]` and stdin `"sk-or-…\n"`, and the key never appears in arguments.
- [ ] **Step 2:** `cd apps/mac && swift test --filter "AIConnections|ConnectorKeyHelper"` → FAIL.
- [ ] **Step 3: Implement** client methods (GET/PATCH `api/shelf/ai-connections`, Bearer token like `rooms`), `ConnectorKeyHelper`, and `AIConnectionsSection`:
  - Loads on appear via `appModel.libraryClient().aiConnections(token:)`; shows `ProgressView` while loading and "Connect your Mac first" text when `device == nil`.
  - One row per provider: label, status text (`Connected` / `Not connected` / detail), and `Button("Connect")` (hidden when connected) that calls `appModel.openInWindow?(baseURL + devicesUrl + "?connect=<provider>")`.
  - Under "Open-source models": `SecureField("OpenRouter key", …)` + `Save` / `Remove` buttons using `ConnectorKeyHelper` (show inline errors as `.foregroundStyle(.secondary)` text; clear the field after save; reload status after 3 s), and a `Picker("Model", …)` over that provider's `models`.
  - `Picker("Builds use", …)` with "Automatic" (nil) + the four providers; on change call `setBuildPreference`.
  - Add the section to `SettingsView` between "General" and "Waly".
- [ ] **Step 4: Fix the Settings window.** Reproduce: build and open Settings (`cd apps/mac && swift build`, then run the app per `apps/mac/README.md`) and screenshot to `.context/settings-before.png`. The owner's screenshot shows only the Waly section, full-window width. Find where Settings is presented (grep `SettingsView(` and `Settings {` in `Sources`) and why other sections are missing (e.g. a different view being shown, frame/scroll clipping, or `.formStyle(.grouped)` inside an unbounded container). Fix the cause, keep `ShelfDesign.settingsWidth`, and make the form scroll. Screenshot after to `.context/settings-after.png`. If you cannot reproduce, write what you checked in your report — do not guess-fix.
- [ ] **Step 5:** `swift test` (whole package) and `swift build -c release` → PASS.
- [ ] **Step 6:** Commit `Mac: AI connections in Settings, OpenRouter key, Settings window fix`.

---

### Task 8: End-to-end verification

- [ ] Run all suites: `pnpm --filter @meld/contracts exec vitest run`, `pnpm --filter @meld/connector exec vitest run`, `pnpm --filter web exec vitest run`, the three `tsc --noEmit` checks, `pnpm lint` (repo root), `cd apps/mac && swift test`.
- [ ] Re-run the Task 2 pgTAP recipe for the new test file.
- [ ] Build the connector bundle (`cd apps/connector && pnpm build`) and confirm `dist/agent.mjs` contains `provider-key.openrouter` and `@xai-official/grok`. Do **not** install it over the owner's running connector.
- [ ] Write a short manual test checklist for the owner to `.context/grok-opencode-manual-test.md` (connect Grok, add OpenRouter key, set "Builds use", run one build with each).
