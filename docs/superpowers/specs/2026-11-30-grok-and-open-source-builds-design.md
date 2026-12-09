# Grok and open-source models that build code — design

Date: 2026-11-30 · Status: approved by owner in chat ("yeah then build")

## Read this part first (plain language)

Today only **Claude Code** and **Codex** can do build work in Orion. This adds two more:

- **Grok**, xAI's own coding tool. You sign in with your xAI account in the browser, the
  same way Claude works now.
- **Open-source models** (Qwen, Kimi, GLM, DeepSeek…), hosted by **OpenRouter**. You paste
  one OpenRouter key and pick a model.

Both are real coding agents: they edit files, run commands and make branches, exactly like
Claude Code does in a build Star today.

**What you'll see**

1. **Mac app → Settings → "AI connections".** Four rows: Claude Code, Codex, Grok,
   Open-source models. Each shows *Connected*, *Not connected* or *Needs attention*, and has a
   **Connect** button.
   - Claude Code, Codex, Grok: **Connect** opens Orion's connection page in the Orion window
     and starts the usual install + browser sign-in.
   - Open-source models: a box for your **OpenRouter key** (Save / Remove), a **model**
     picker, and Connect (installs the tool).
2. **"Builds use"** dropdown in the same section: which AI does build work by default. If
   you never pick, Orion uses the first connected one (today's behaviour).
3. **Builds look the same** whichever AI runs them: steps in the Star, the hat sways, it asks
   before risky things, and ends with the changed files and branch name.
4. **Your OpenRouter key stays on your Mac.** It goes from Settings straight to the Mac's
   Keychain. It is never sent to Orion's servers.

**When things go wrong**

- Sign-in not finished or key wrong → the row says so in plain words and offers Connect again.
  Builds skip that AI.
- The chosen AI isn't ready when a build starts → the Star says which one and points to
  Settings, instead of failing silently.
- Out of credits (xAI or OpenRouter) → the Star says "out of credits".

**Also fixed:** the Settings window currently shows only the Waly section, stretched across
the window. It must show all its sections again.

**Not in this piece:** models running on your own Mac (Ollama); choosing a different AI per
build; using Grok/open-source for research, PRDs or other non-build jobs.

## How it works (one picture)

```
Mac Settings ──(status, default, model)──► Orion web API (api/shelf/ai-connections)
     │                                              │
     └──(OpenRouter key, local only)──► connector CLI ──► Keychain
                                                    │
Connector on the Mac ──► T3 build engine 0.1.11 (already installed, already has drivers)
                              ├── claudeAgent  (today)
                              ├── codex        (today)
                              ├── grok         (new: xAI CLI @xai-official/grok)
                              └── opencode     (new: OpenCode CLI, OpenRouter models)
```

Key finding: the pinned engine (T3 Code 0.1.11) **already ships `grok` and `opencode`
drivers**. Its settings accept `providerInstances.<id> = { driver, enabled, config:{binaryPath,…},
environment:[…] }`. Grok's driver checks sign-in with `grok models`, signs in with
`grok login`, and also accepts `XAI_API_KEY`. OpenCode model slugs are
`<providerID>/<modelID>`, e.g. `openrouter/qwen/qwen3-coder`; OpenCode reads
`OPENROUTER_API_KEY` from its environment.

## Decisions

- **Provider ids:** `grok` and `opencode` join `codex | claude | deepseek`. User-facing labels:
  "Grok" and "Open-source models".
- **Grok auth:** browser login via `grok login` (managed home dir, same isolation as Claude/Codex).
  No API-key path in the UI.
- **Open-source host:** OpenRouter only (owner chose "A"). Key stored in the macOS Keychain
  (service `com.meld.agent`, account `provider-key.openrouter`), read by the connector.
- **Pinned versions** (connector release manifest, exact + sha512 integrity like the others):
  `@xai-official/grok@1.0.77` (the version the engine was built against) and
  `opencode-ai@1.15.13` (matches the `@opencode-ai/sdk@1.15.13` bundled in the engine;
  integrity `sha512-9LvgcILITiYPsKrBYSHQYR4ur/WBQYMHN5jEnboa/NVboPyl+WBGgvDHQ2SJasPpBmCAd2YTTorz2uMbcF7Hhw==`).
  Grok integrity: `sha512-zNGi+PGXR/cxL3URtxEIHX91Lm06jOb28ra98FWEO9keIJOO83Pr67rpmLtwufp7A51NvMM4Nm0Kh77/9l9rQg==`. The manifest's
  "scoped package" rule is widened to allow the unscoped `opencode-ai`.
- **Open-source model list** (pinned in the release manifest, all verified on
  `https://openrouter.ai/api/v1/models` on 2026-11-30): `openrouter/qwen/qwen3-coder-next`
  (default), `openrouter/moonshotai/kimi-k2.7-code`, `openrouter/z-ai/glm-5.3`,
  `openrouter/deepseek/deepseek-v3.2`.
- **Grok model list:** `grok-build` (engine default) plus whatever `grok models` reports;
  manifest pins `grok-build` as default.
- **Build preference** is stored on the server per active device:
  `execution_devices.preferred_build_provider` and `preferred_build_model` (nullable).
  `build-actions.ts` uses: explicit request → device preference if ready → first ready.
- **Connect for CLI providers** reuses the existing web flow: Mac opens
  `/{workspaceId}/settings/devices?connect=<provider>` in the Orion window; that page starts
  the existing `create_provider_setup_request` path for that provider automatically.

## Technical design (for implementers)

### 1. Contracts and database
- `packages/contracts/src/ai.ts`: `ProviderSchema = z.enum(["codex","claude","deepseek","grok","opencode"])`.
  Fix every exhaustive `Record<Provider, …>` (e.g. `PROVIDER_MARK`, `providerLabel`).
  Check `packages/contracts/src/ws.ts` / `activity.ts` for array-length caps on provider lists.
- Migration: `alter type public.ai_provider add value if not exists 'grok'` and `'opencode'`;
  recreate `upsert_provider_connections` allowing the two values and up to 5 statuses; any
  other function/check that lists providers is updated the same way (grep migrations for
  `'deepseek'`). Add the two nullable preference columns + a `security definer` RPC
  `set_build_preference(actor_user_id uuid, target_provider ai_provider, target_model text)`
  (service-role only, like `list_capture_rooms`) and a read RPC
  `list_ai_connections(actor_user_id uuid)` returning the active device's provider statuses +
  preference. pgTAP tests for both.

### 2. Connector
- `release-manifest.ts`: add `grok` and `opencode` releases (package, version, integrity,
  models, defaultModel). Schema allows unscoped `opencode-ai`.
- `provider-installer.ts`: `MANAGED_CLI_PROVIDERS` gains `grok`, `opencode`;
  `PROVIDER_BINARY` (`grok`, `opencode`); config-dir variable (`GROK_HOME`; OpenCode uses
  `XDG_CONFIG_HOME`/`XDG_DATA_HOME` pointed at the managed home so it never touches
  `~/.config/opencode`).
- `provider-detector.ts`: Grok authenticated ⇔ `grok models` exits 0 without a login prompt
  (mirror the engine's rule). OpenCode authenticated ⇔ OpenRouter key present in Keychain.
- `provider-setup.ts`: `LOGIN_COMMAND.grok = ["login"]`. OpenCode has no browser login: setup
  installs, then reports `signed_out` with a "Add your OpenRouter key in Settings" message
  until the key exists.
- New `pairing/provider-key-store.ts` (Keychain read/write/delete via `/usr/bin/security`,
  same patterns as `keychain-store.ts`) and CLI commands
  `cli key set openrouter` (key on **stdin**, never argv) and `cli key clear openrouter`.
  After a change the CLI restarts the launch agent (`launchctl kickstart -k`) so the
  connector re-reports status and restarts the engine with the new key.
- `engine-process.ts`: `writeEngineProviderSettings` registers `grok` and `opencode`
  instances (`enabled: true`, `binaryPath`, home) when installed. The engine child env gets
  `OPENROUTER_API_KEY` from the Keychain when present (never written to settings.json).
- `build-task.ts`: accept all four CLI providers; map provider → instanceId
  (`claude→claudeAgent`, `codex→codex`, `grok→grok`, `opencode→opencode`); default model from
  the manifest. Error message: "Select a connected coding AI for this build."
- Map provider failures that mean "no credits / quota / 402" to a clear `out_of_credits`
  message surfaced in the Star.

### 3. Web
- `features/rooms/build-actions.ts`: allow the four CLI providers; apply the preference rule.
- Devices page / `ai-connection-setup.tsx`: cards for Grok and Open-source models with marks
  in `public/` (`grok-mark.svg`, `opencode-mark.svg`); `?connect=<provider>` auto-starts setup.
  Open-source card explains the key lives in the Mac app's Settings.
- New `app/api/shelf/ai-connections/route.ts`: `GET` (statuses + preference + model lists) and
  `PATCH` (`{ provider, model }` preference) using `authenticateShelfRequest` and the two RPCs.
  Fake-mode branch like other shelf routes. Route tests.

### 4. Mac app
- `ShelfCore`: `aiConnections(token:)` and `setBuildPreference(_:token:)` on `OrionClient` +
  `URLSessionOrionClient` + test doubles.
- `SettingsView.swift`: new "AI connections" section — four rows (label, status text,
  Connect button), OpenRouter `SecureField` with Save/Remove (calls the connector CLI via
  `Process`, key passed on stdin), model `Picker` for open-source, "Builds use" `Picker`.
  Connect opens the devices URL in the Orion window via `appModel.openInWindow`.
  Shows "Connect your Mac first" when there is no device.
- Fix the Settings window so every section is visible (diagnose why only Waly renders).

### 5. Testing
- Unit tests next to every changed connector/web module (existing patterns).
- pgTAP for the migration.
- Swift unit tests for the client decoding and the connector-key helper (stdin, no argv).
- Manual check on the owner's Mac: connect Grok, add OpenRouter key, run one build with each.
