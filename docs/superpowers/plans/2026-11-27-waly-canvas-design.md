# Waly Canvas Design Implementation Plan

**Goal** — Create prototypes and revise selected design screens by voice.

**Architecture** — Extend the existing Waly classifier. The board resolves a circled screen from its scene coordinates. The room bridge queues and monitors the existing design-generation task, and the workspace focuses the resulting screen once its version is ready.

**Tech stack** — SwiftUI, Swift Testing, TypeScript, Zod, Excalidraw.

- Add prototype and edit choices to the classifier. Keep the screen identifier out of its control.
- Expose screen hit testing through the existing Canvas bridge. Reject missing and ambiguous selections.
- Queue and monitor generation in the current room. On completion focus the new or revised screen, preserving the existing version history.
- Verify selection, routing, generation dispatch, and the completed workspace flow.
