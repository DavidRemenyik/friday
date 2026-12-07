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
- **Composer & chat bubbles:**
  - `composerPlaceholder` (`rgba(255,255,255,0.42)`), `composerActionIcon` (`rgba(255,255,255,0.50)`), `composerActionHoverFill` (`rgba(255,255,255,0.12)`), `composerSendIdleFill` (`rgba(255,255,255,0.14)`), `composerSendReadyInk` (`#000000`).
  - User chat bubble: dark fill `rgba(56,189,247,0.92)` with `#081a29` ink (`bubbleUserDarkInk`) and `rgba(255,255,255,0.35)` 0.5px border; light fill `rgba(0,122,214,0.94)` with `#ffffff` ink and `rgba(255,255,255,0.28)` 0.5px border.
  - Friday / nudge / prompt glass bubble: `DropGlassFill` (`#28282c` dark / `#fafafc` light, blur 20px saturate 160%, solid fallback under `prefers-reduced-transparency` or `glass="solid"`).
  - Prompt card accent border: `accentNudge` (`agentQuestion`) or `accentSuccess` (`agentFinished` / `fridayQuestion`) at `0.28` dark / `0.22` light opacity.
- **Project icon badge tints (`DropProjectIcon.tints`):** 18 named tints (`gray`, `red`, `orange`, `amber`, `yellow`, `lime`, `green`, `emerald`, `teal`, `cyan`, `sky`, `blue`, `indigo`, `violet`, `purple`, `fuchsia`, `pink`, `rose`) rendered at `100%` ink over `14%` tint background.
- **Agent eye swatches (`AgentEyeSwatch`):** `coral`, `cyan`, `lime`, `tangerine`, `violet`, `magenta`, `emerald`, `gold`.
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

`Layout:` Top-centered transparent overlay shell (`720 x 420` CSS px today; recommended `720 x 680` CSS px for tall drop-chat/question cards), outer shell non-scrolling (`overflow: hidden`). Island body docks flush at `y = 0`, horizontally centered (`x = (windowWidth - dropWidth) / 2`).
- **Scroll ownership:** Main scroller is `.drop-bubble-scroll` (bubble stack / prompt card) or `.drop-picker-scroll` (project picker) when content exceeds `bubbleMaxHeight`; `.drop-prompt-tabs-scroll` owns horizontal scroll for step tabs when narrow; composer `<textarea>` owns vertical scroll only past 5 lines (~140px max composer height). All other regions are `overflow: hidden`.
- **Anti-patterns avoided:** No document scroll, no nested same-direction scrollers, no full-window hit target (only drawn shapes register via `set_interactive`).

- **Notchless top-edge sizes (`IslandSurfaceLayout.resolve`):**
  - Compact rest: `66 x 36` (`earRadius: 10`, `outerCornerRadius: 18`)
  - Compact brief error peek: `244 x 36` (`earRadius: 10`, `outerCornerRadius: 18`, 3.5s duration)
  - Hover: `128 x 36` (or `128 x 56` with extra status strip for error / nudge / acting / caption)
  - Nudge rest: compact `66 x 36` drop + bubble below centered in its `120px` scroll area (~`32px` below drop bottom for a 2-line nudge), column width `344 / 372 / 432 px`, bubble max-width `88%`, shrink-wrapped to rendered text line width.
  - Compose (`earRadius: 11`, `outerCornerRadius: 22`):
    - `dropWidth = bubbleColumnWidth + 22` (`366 / 394 / 454 px` for chat; `338 / 398 / 438 / 458 / 478 px` for prompts)
    - `dropHeight = clamp(measuredComposerHeight, 48, 168)`
    - Bubble stack sits `10px` below composer bottom (`marginTop: -2px` accounting for `12px` inner vertical scroll padding), width `bubbleColumnWidth + 36` (`18px` horizontal padding for shadows).
    - Project picker sits `10px` below composer bottom, width `bubbleColumnWidth`, height `clamp(contentHeight, 40, bubbleMaxHeight)`.
- **Springs & timings (`IslandTheme.Motion`):**
  - `hoverSpring`: duration 0.50s, bounce 0.15
  - `composeOpenSpring`: duration 0.50s, bounce 0.18
  - `composeCloseSpring`: duration 0.42s, bounce 0.0
  - `bubbleMoveSpring`: duration 0.50s, bounce 0.12 (stagger `28ms` enter, capped at 8 items)
  - `bubbleExitCurve`: `cubic-bezier(0.32, 0, 0.67, 0)`, 0.34s (stagger `32ms` exit, capped at 8 items)
  - `contentRevealDelay`: 0.09s, `contentFadeIn`: 0.26s, `contentBlurIn`: 0.32s, `contentExit`: 0.11s
  - `hoverOpenDelay`: 0.35s, `hoverCloseDelay`: 0.26s, `tooltipDelay`: 0.45s
  - `hoverIconFadeInDelay`: 0.09s, `hoverIconFadeIn`: 0.22s, `hoverIconFadeOut`: 0.14s
  - `errorShake`: amplitude 6px, 3 oscillations, 0.42s ease-out quadratic decay
  - `reducedMotion`: `prefers-reduced-motion: reduce` switches springs to 0.22s critically damped / instant settle, disables eye animation loops (uses `FaceBrain.staticPose`), disables error shake, removes blur/offset reveals in favor of quick fades, and keeps typing dots static at 0.7 pulse.

## 5. Components & Brief

### Island Screen (Compact / Hover / Nudge)
- **Primary action:** Pressing Friday's face (`island-pressed` event to host).
- **Secondary actions:** Hover action buttons (`Chat`, `Dashboard`) and nudge dismiss button (`×`).
- **Information priorities:** 1) Friday's expressive eyes, 2) Phase indicator (level meter / nudge dot / brief error / hover status strip), 3) Proactive nudge bubble.

### Drop Chat Surface (Composer, Bubble Stack, Agent Cards, Project Picker)
- **Reference product:** Native macOS Friday (`DropComposerBar.swift`, `DropBubbleStackView.swift`, `DropPromptBubbleRow.swift`, `DropProjectPicker.swift`).
- **Primary action:** Send message / Next / Review / Submit / Ask Friday trailing action button in the composer (accent-filled `#38bdf7` or prompt accent when ready).
- **Secondary actions:** Agent kind toggle (`Casual | Complex`, tapping selected clears to Friday), Project picker button, New chat (`+`), Expand (`Open Friday Agents Chat`), `Direct | Ask Friday` mode toggle, option checkboxes/radios, step tabs, prompt pager (`< 1/N >`), dismiss (`×`), leave unread.
- **Information priorities:** 1) Composer input + primary send/advance control, 2) Active conversation bubbles or active agent question/finished card (or project picker list when open), 3) Secondary composer tools and mode strip.
- **Required content:** Composer face (Friday or deterministic agent face), multiline input with dynamic placeholder, Casual/Complex toggle, project picker button & list with search + "New project" row + active checkmark, New chat & Expand buttons, Send / Back / Next / Review / Ask Friday buttons, user & Friday chat bubbles with inline markdown & text selection, replying typing-dots pill with `chatAction` label, nudge bubble with dismiss, agent question card (header, source label, pager, step tabs, single/multi-select options with descriptions, Review & optional note step, Direct | Ask Friday strip), agent finished card (bulleted summary, dismiss, optional leave-unread).
- **Left out on purpose:** Agent Home panel, sub-agent heads/zoo, ink overlay, drag/throw physics, onboarding, backend networking (all actions emit typed Tauri events).

### State Table (Drop Chat & Project Picker)
| State | What decides it | User sees | Next action | Outbound events | Must not show | Leaves by |
|---|---|---|---|---|---|---|
| Compact / Nudge rest | `!isComposing && !isHovered` | 66x36 drop (+ nudge bubble if `nudge` non-empty) | Click face, hover, or tap nudge | `island-pressed`, `island-dismiss-nudge` | Composer, picker | Hover or open compose |
| Compose idle (empty draft) | `isComposing && !projectPickerOpen && !activePrompt && draft === ""` | Expanded black composer with tools (`+`, project, Casual/Complex, expand) + disabled send + existing bubbles | Type, pick agent/project, click `+`/expand | `drop-projects-refresh` on open | Replying pill (unless `chatReplying`) | Type, Escape, outside click |
| Compose typing (draft) | `isComposing && !projectPickerOpen && draft.trim() !== ""` | Tools hide; send button activates (`#38bdf7`, black arrow) | Return or click Send | `drop-chat-send` | Secondary tools | Send, clear text, Escape |
| Replying (waiting) | `chatReplying && !chatStreaming` | Placeholder `"Friday is replying…"`, tools hidden, glass typing-dots pill with `chatAction` below bubbles | Wait or close | none | Secondary tools | Stream starts or reply completes |
| Streaming | `chatReplying && chatStreaming` | Latest Friday bubble updates live; pending typing-dots pill hidden | Read or type next | none | Pending reply pill | `chatReplying` false |
| Project picker open | `isComposing && projectPickerOpen` | Placeholder `"Search…"`, only project icon active, glass picker list below composer | Type to filter, Arrow/Return pick or create, Escape close | `drop-project-pick` or `drop-project-create` | Chat bubble stack | Pick, create, Escape, toggle project button |
| Agent pending project gate | Send with `dropChatKind !== null && dropProjectPath === null` | Picker opens automatically with `pendingProjectMessage` held | Pick/create project or Escape to cancel | `drop-projects-refresh`, then `drop-project-pick` + `drop-chat-send` | Premature send | Pick project or Escape |
| Agent question card | `isComposing && composeShowsPrompt && activePrompt.isQuestion` | Agent face in composer, `Direct \| Ask Friday` strip, amber-accented glass card with step tabs & options | Select options, type custom answer/note, Next/Review/Submit, dismiss | `drop-prompt-interact`, `drop-prompt-submit`, `drop-prompt-dismiss` | Normal chat bubbles | Submit, dismiss, Escape |
| Agent finished card | `isComposing && composeShowsPrompt && activePrompt.kind === "agentFinished"` | Agent face, `Direct \| Ask Friday` strip, green-accented glass card with bulleted summary | Reply, Ask Friday, leave unread, or dismiss | `drop-prompt-submit`, `drop-prompt-dismiss`, `drop-prompt-leave-unread` | Question step tabs | Submit, dismiss, Escape |

- **Reusable components:** `FridayFace`, `AgentFace`, `DropShape`, `DropIcon`, `DropTooltipBadge`, `LevelMeter`, `ActingSpinner`, `NudgeDot`, `DropComposerBar`, `DropBubbleStack`, `DropBubbleRow`, `DropPendingReplyPill`, `DropPromptBubbleRow`, `DropProjectPicker`, `DropProjectIcon`.

