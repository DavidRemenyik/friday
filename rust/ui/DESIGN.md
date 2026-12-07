# Friday Desktop UI Design System

Source of truth: native macOS Friday UI (`Sources/FridayUI/IslandTheme.swift`, `NotchShape.swift`, `IslandVisuals.swift`, `IslandController.swift`, `DropBubbleStackView.swift`, `GlassSurface.swift`, `FridayChat/Sources/FridayChat/FridayFaceModels.swift`).

This document governs `rust/ui/` (Windows and Linux Tauri 2 pages: island, and later drop chat, onboarding, dashboard). Every visual token traces to a named Swift symbol; do not invent new looks.

## 1. Visual Theme & Surface Contract

- **Window canvas:** Transparent (`background: transparent`) fixed-size overlay window (`720 x 420` CSS px at top center). Nothing outside drawn shapes may be painted.
- **Island shell:** Pure black surface (`#000000`, `IslandTheme.Colors.surface`) docked to the top screen edge with concave ear curves (`DockedDropShape`) and subtle hairline contour stroke (`0.75px`, `IslandTheme.Colors.rimSubtle` / gradient rim).
- **Phase glow:** Subtle centered radial tint (`10%` opacity; `16%` for `error`) inside the island silhouette, driven by `IslandPalette.dark.accent(for:micClosed:)`.
- **Nudge glass bubble:** Ported directly from the concrete Mac reference `DropGlassFill` (`DropBubbleStackView.swift` / `GlassSurface.swift`): frosted dark/light glass (`backdrop-filter: blur(20px) saturate(160%)` over translucent `#28282c` / `#fafafc`), falling back to opaque solid fill under `prefers-reduced-transparency: reduce` or `glass="solid"`.

## 2. Color Roles

Defined in `src/theme/tokens.ts` and `src/styles/tokens.css`:

- **Island surface & rims:** `surface` (`#000000`), `rimNeutral` (`rgba(255,255,255,0.16)`), `rimSubtle` (`rgba(255,255,255,0.08)`), `divider` (`rgba(255,255,255,0.09)`).
- **Text (dark island):** `textPrimary` (`rgba(255,255,255,0.96)`), `textSecondary` (`rgba(255,255,255,0.76)`), `textMuted` (`rgba(255,255,255,0.62)`).
- **Phase accents (dark / light):**
  - `accentSystem` (`rgb(56,189,247)` / `rgb(0,122,214)`) — listening, acting
  - `accentSystemLight` (`rgb(143,222,255)` / `rgb(15,143,230)`) — acting spinner tip
  - `accentConnect` (`rgb(179,224,255)` / `rgb(36,117,199)`) — connecting
  - `accentThinking` (`rgb(130,140,250)` / `rgb(82,89,214)`) — thinking
  - `accentVoice` (`rgb(250,191,48)` / `rgb(209,122,0)`) — speaking
  - `accentError` (`rgb(245,71,92)` / `rgb(209,36,56)`) — error dot/glow
  - `accentErrorLight` (`rgb(255,143,153)` / `rgb(219,46,66)`) — error text
  - `accentNudge` (`rgb(255,138,41)` / `rgb(235,107,13)`) — proactive nudge & agent question dot
  - `accentSuccess` (`rgb(64,214,122)` / `rgb(26,148,71)`) — finished / Friday prompt dot
  - `accentMuted` (`rgba(255,255,255,0.52)` / `rgba(0,0,0,0.45)`) — listening with mic closed
- **Eye colors (`EyeColor`):** `white` (`#ffffff`), `mint` (`#73f2c7`), `sky` (`#73bfff`), `lavender` (`#bd9eff`), `pink` (`#ff8cb8`), `amber` (`#ffc252`).

## 3. Typography & Spacing

- **Font stacks:** System UI (`system-ui, -apple-system, "Segoe UI", Roboto, sans-serif`) and rounded UI (`ui-rounded, "SF Pro Rounded", system-ui, sans-serif`) for panel titles and badges.
- **Scale (`IslandTheme.Typography`):** `badge` 10px/700, `wingLabel` 10.5px/600, `tooltip` 11px/400, `rowDetail` 11px/400, `pendingText` 12px/500, `bubbleText` 13px/400, `composerInput` 14px/400.
- **Spacing (`IslandTheme.Spacing`):** `xs` 4px, `sm` 8px, `md` 12px, `tooltipV` 3px, `tooltipH` 8px, `bubbleGap` 8px, `bubbleStackOffset` 10px.
- **Radii (`IslandTheme.Radius`):** `tooltip` 6px, `bubbleTail` 7px, `button` 8px, `row` 10px, `pendingPill` 13px, `bubble` 19px, `composer` 22px.

## 4. Layout & Motion

`Layout:` Top-centered transparent overlay shell (`720 x 420` CSS px), non-scrolling (`overflow: hidden`; main scroller: none). Island body docks flush at `y = 0`, horizontally centered (`x = (720 - dropWidth) / 2`). Nudge bubble renders centered `10px` below the drop bottom edge; hover tooltip renders `16px` below the drop bottom edge aligned to the hovered action button.

- **Notchless top-edge sizes (`IslandSurfaceLayout.resolve`):**
  - Compact rest: `66 x 36` (`earRadius: 10`, `outerCornerRadius: 18`)
  - Compact brief error peek: `244 x 36` (`earRadius: 10`, `outerCornerRadius: 18`, 3.5s duration)
  - Hover: `128 x 36` (or `128 x 56` with extra status strip for error / nudge / acting / caption)
  - Nudge rest: compact `66 x 36` drop + bubble below (column width 344 / 372 / 432 px, bubble max-width 88%)
- **Springs & timings (`IslandTheme.Motion`):**
  - `hoverSpring`: duration 0.50s, bounce 0.15
  - `composeOpenSpring`: duration 0.50s, bounce 0.18
  - `composeCloseSpring`: duration 0.42s, bounce 0.0
  - `hoverOpenDelay`: 0.35s, `hoverCloseDelay`: 0.26s, `tooltipDelay`: 0.45s
  - `hoverIconFadeInDelay`: 0.09s, `hoverIconFadeIn`: 0.22s, `hoverIconFadeOut`: 0.14s
  - `errorShake`: amplitude 6px, 3 oscillations, 0.42s ease-out quadratic decay
  - `reducedMotion`: `prefers-reduced-motion: reduce` switches springs to 0.22s critically damped / instant settle, disables eye animation loops (uses `FaceBrain.staticPose`), disables error shake, and pauses pulse/spinner motion.

## 5. Components & Brief (Island Screen)

- **Primary action:** Pressing Friday's face (`island-pressed` event to host).
- **Secondary actions:** Hover action buttons (`Chat`, `Dashboard`) and nudge dismiss button (`×`).
- **Information priorities:** 1) Friday's expressive eyes, 2) Phase indicator (level meter / nudge dot / brief error / hover status strip), 3) Proactive nudge bubble.
- **Left out on purpose:** Drop chat composer & message thread, Agent Home panel, sub-agent heads/zoo, ink overlay, drag/throw physics, onboarding.
- **Reusable components:** `FridayFace`, `DropShape`, `DropIcon`, `DropTooltipBadge`, `LevelMeter`, `ActingSpinner`, `NudgeDot`, `NudgeBubble`.
