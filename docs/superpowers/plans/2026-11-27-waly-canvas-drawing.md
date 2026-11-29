# Waly Canvas Drawing Implementation Plan

**Goal** — Add editable boxes, decisions, arrows and notes to the project Canvas from a spoken request.

**Architecture** — Waly routes drawing requests to a connected-agent task with a bounded diagram schema. The existing Canvas converts the result to native elements, finds clear space near the viewport and commits it through normal board persistence. The previous sketch-to-screen path returns HTML and stays dedicated to screen generation.

**Tech stack** — SwiftUI, TypeScript, Zod, Supabase, Excalidraw.

- Add the draw route and validate graph IDs, grid positions and connections before rendering.
- Queue drawing work with the connected agent and expose only the initiating user’s result in its room.
- Append the diagram using stable task IDs, one undo step and existing optimistic revision checks.
- Verify placement, mutable arrow bindings, permission checks and native progress through a saved result.
