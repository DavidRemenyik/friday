# Sources/FridayUI - island, drop and shared glass

Library target (10 files, ~5.3k lines) with the public UI types the app and `IslandDemo` import. It has its own file because it is a separate module with a public API (`GlassSettings` alone has ~40 uses in the app) and its own layout and motion rules.

## WHERE TO LOOK
| Task | Location | Notes |
|------|----------|-------|
| Agent <-> UI contract | `AppState.swift` | `AgentPhase` (idle, connecting, listening, thinking, speaking, acting, error), published fields, callback closures (`perform`, `sendChat`, `toggleTodo`, ...) |
| Panel, frames, hover/compose/home/drag | `IslandController.swift` | `DropPanel`, `IslandModel.canvasMode`, `IslandSurfaceLayout.resolve` (every surface size), `computeFrame`, `animatePanel` spring |
| Content per mode | `IslandView.swift` `IslandRootView` | compact, hover, compose, agentHome, nudge, dragging |
| Agent eyes & wall | `AgentEyes.swift`, `AgentEyesWall.swift` | `AgentEyesController`, `AgentWallLayout`, flying & docked agent eye pods |
| Agent home | `AgentHome.swift` | `AgentHomeView`, `AgentHomeFilter`, opens on face click; shows running, waiting, finished, empty state & quick actions |
| Tokens | `IslandTheme.swift` | `IslandTheme.Colors/Size/Spacing/Radius/Typography/Motion`, `IslandPalette`, `DropEdge`, `DropPlacement`, `ScreenMetrics` |
| Glass shared with the dashboard | `IslandTheme.swift` | `GlassSettings`, `GlassStyle`, `GlassWindowHostView`, `FridayGlassSurface` (macOS 26, solid fallback below) |
| Chat blue (drop) | `IslandTheme.swift` `FridayChatColors` | dashboard mint is `FridayStyle` in the app target |
| Face and eyes | `FridayFace.swift` | `FridayFace`, `FaceMood`, `EyeAvatar`, `EyeColor`, `FaceSettings` keys, `FridayFacePreview` |
| Composer and bubbles | `DropComposerView.swift` | `DropComposerBar`, `DropBubbleStackView` |
| Drop outline | `NotchShape.swift` | `DockedDropShape`, `DockedDropContourShape` |
| Hover icons | `DropIcons.swift` | |
| Today widget | `TodayPanel.swift` | `TodayPanelController` (typealias `TodayPanel`) |
| Onboarding flow | `FridayOnboarding/` | 27-screen onboarding flow (`FridayOnboardingCoordinator`, `FridayOnboardingVariant` `animation`/`hologram` default `hologram`, per-variant `films-onboarding/renders/<variant>/{intro,paywall,drive,spatial}.mp4` and `films-onboarding/cues/<variant>.json`, pre-sign-in modal, notch permissions, chromeless cursor-following intro film with live cues, welcome tour, skip win-back, paywall, and modal-to-island mark flight) |

## CONVENTIONS
- The app uses only `IslandController.shared.install` / `currentFrame` / `openCompose` (menu and hover chat) and `TodayPanelController`. `setEdge`, `setPlacement`, `setForcedHover`, `setForcedCompose`, `setForcedAgentHome` and `triggerAnimated*` exist for `IslandDemo`.
- Clicking Friday's face (compact or hover) toggles Agent Home; quick actions (`Talk`, `Chat`, `Dashboard`, `Today`) and any pending Friday question remain reachable inside Agent Home, and hovering still opens the hover menu. Holding + dragging >= 5 pt keeps its orb drag/throw meaning.
- Rest mode precedence: nudge > compact.
- Hover opens after `Motion.hoverOpenDelay` (0.35 s) and closes 0.26 s after the pointer leaves. A drag starts after 5 pt. Placement persists under `friday.drop.placement.v1`, with the fraction clamped to 0.08...0.92.
- SwiftUI springs live in `IslandTheme.Motion`. Panel frame moves use the custom damped spring in `animatePanel`, which is skipped under reduce motion.
- `IslandRootView` hard-codes `palette: .dark`. `IslandPalette.light` is literal RGB, separate from `Colors`.

## ANTI-PATTERNS
- Changing a size in only one place: the literals in `IslandSurfaceLayout.resolve` must match the frame literals in `IslandView` (hover wing 112, drag 44, face 30/32/34, hover button 24 with step 26).
- An empty trailing wing `.frame(width:)` collapses and slides the right eye behind the camera.
- On the notch, the eyes shift left when the hover menu opens. Pointer QA must recompute their position after hover.
- The face blinks at about 1.5 s in `IslandDemo`; take captures after 2 s or more.
- Esc is handled in two places on `DropPanel` (`cancelOperation`, `performKeyEquivalent`); change both.
