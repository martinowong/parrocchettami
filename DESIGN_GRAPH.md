# Parrocchettami Design Graph

The design graph is development infrastructure for inspecting meaningful UI
states. It is not part of the shipped app and has no product menu or window.

## Open it

1. Open `Parrocchettami/Package.swift` in Xcode so the package target is loaded.
2. Choose **My Mac** as the run destination.
3. Open `Sources/Parrocchettami/DesignGraph.swift` from the project navigator.
4. Show the Canvas with **Editor → Canvas** (`Option-Command-Return`).
5. Press **Resume** if the preview is paused.

The preview uses production SwiftUI views with deterministic fixtures. Its
toolbar can change canvas width, interface zoom, and light/dark appearance.

## Surfaces

- **Overview** — product flow, state axes, and graph maintenance rules.
- **Product Screens** — wide and compact input pages, processing, and results.
- **Audio Input** — ready, unavailable, no-microphone, permission, recording,
  paused, and finishing states.
- **Progress & Errors** — compact statuses, model setup/download failures,
  transcription, diarization failures, and chunked progress.
- **Transcript Editor** — rendered, malformed, and safely repairable Markdown;
  the production contextual speaker toolbar; confidence review; and pinned
  toolbar scrolling.
- **History** — empty history, empty search, matching results, and archives.
- **Core Components** — icon roles, buttons, menus, and window-width boundaries.

Each node exposes a stable accessibility identifier with the prefix
`design-graph-node-`. Add a node whenever a UI bug reveals a missing state;
prefer real production components and deterministic fixture data.

Static nodes cover deterministic visual states. Hover, keyboard focus, drag
targeting, and native menu presentation are exercised interactively in the
preview; the graph does not label those states as forced when SwiftUI owns them.

Release builds exclude both the graph and its fixture hooks with `#if DEBUG`.
