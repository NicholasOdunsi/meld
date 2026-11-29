# Waly Site on Canvas Implementation Plan

**Goal** — Put the project's live site on Canvas through Waly.

**Architecture** — Use the existing Build preview and Waly setup flow. Keep the Canvas destination in the setup purpose so approvals and retries preserve it. Use the connected agent to recognize natural requests with a three-second fallback.

**Tech stack** — SwiftUI, Swift Testing, TypeScript, Zod, Supabase.

- Wire the native action through WorkspaceScreen, WalyDevelopment and FrameModel. Reuse the current room's live preview, show Run the site when needed, and handle a full workspace before starting setup.
- Add the waly_action task to contracts, connector execution and the room-scoped web bridge. Validate output, preserve instant commands and fall back to existing dispatch on timeout.
- Verify the native action with a supplied local preview and a missing preview, then run the relevant Swift and TypeScript tests.
