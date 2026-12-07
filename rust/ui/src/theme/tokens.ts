export const ISLAND_COLORS = {
  // IslandTheme.Colors
  surface: "#000000",
  surfaceRow: "rgba(255, 255, 255, 0.05)",
  surfaceRowHover: "rgba(255, 255, 255, 0.11)",
  surfaceRowDone: "rgba(255, 255, 255, 0.025)",
  surfaceButton: "rgba(255, 255, 255, 0.14)",
  surfaceButtonHover: "rgba(255, 255, 255, 0.22)",

  rimNeutral: "rgba(255, 255, 255, 0.16)",
  rimSubtle: "rgba(255, 255, 255, 0.08)",
  divider: "rgba(255, 255, 255, 0.09)",

  textPrimary: "rgba(255, 255, 255, 0.96)",
  textSecondary: "rgba(255, 255, 255, 0.68)",
  textMuted: "rgba(255, 255, 255, 0.46)",

  accentSystem: "rgb(56, 189, 247)",
  accentSystemLight: "rgb(143, 222, 255)",
  accentThinking: "rgb(130, 140, 250)",
  accentVoice: "rgb(250, 191, 48)",
  accentError: "rgb(245, 71, 92)",
  accentErrorLight: "rgb(255, 143, 153)",
  accentConnect: "rgb(179, 224, 255)",
  accentNudge: "rgb(255, 138, 41)",
  accentSuccess: "rgb(64, 214, 122)",
  accentMuted: "rgba(255, 255, 255, 0.52)",

  hoverIcon: "rgba(255, 255, 255, 0.88)",
  hoverIconFill: "rgba(255, 255, 255, 0.16)",
  tooltipFill: "rgba(24, 24, 26, 0.94)",
  tooltipBorder: "rgba(255, 255, 255, 0.14)",
  tooltipText: "rgba(255, 255, 255, 0.94)",

  composerPlaceholder: "rgba(255, 255, 255, 0.42)",
  composerActionIcon: "rgba(255, 255, 255, 0.50)",
  composerActionHoverFill: "rgba(255, 255, 255, 0.12)",
  composerSendIdleFill: "rgba(255, 255, 255, 0.14)",
  composerSendReadyInk: "#000000",

  bubbleGlassDarkSolid: "#28282c",
  bubbleGlassDarkText: "rgba(255, 255, 255, 0.95)",
  bubbleGlassDarkRim: "rgba(255, 255, 255, 0.28)",
  bubbleGlassLightSolid: "#fafafc",
  bubbleGlassLightText: "#121214",
  bubbleGlassLightRim: "rgba(255, 255, 255, 0.85)",
  bubbleUserDarkInk: "rgb(8, 26, 41)",
  bubbleUserDarkFill: "rgba(56, 189, 247, 0.92)",
  bubbleUserDarkBorder: "rgba(255, 255, 255, 0.35)",
  bubbleUserLightFill: "rgba(0, 122, 214, 0.94)",
  bubbleUserLightBorder: "rgba(255, 255, 255, 0.28)",
  hoverExtraText: "rgba(255, 255, 255, 0.84)",
} as const;

// DropProjectIcon.tints (DropProjectPicker.swift)
export const PROJECT_ICON_TINTS: Readonly<Record<string, readonly [number, number, number]>> = {
  gray: [156, 163, 175],
  red: [248, 113, 113],
  orange: [251, 146, 60],
  amber: [251, 191, 36],
  yellow: [250, 204, 21],
  lime: [163, 230, 53],
  green: [74, 222, 128],
  emerald: [52, 211, 153],
  teal: [45, 212, 191],
  cyan: [34, 211, 238],
  sky: [56, 189, 248],
  blue: [96, 165, 250],
  indigo: [129, 140, 248],
  violet: [167, 139, 250],
  purple: [192, 132, 252],
  fuchsia: [232, 121, 249],
  pink: [244, 114, 182],
  rose: [251, 113, 133],
} as const;

export interface IslandPalette {
  readonly isLight: boolean;
  readonly surfaceRow: string;
  readonly surfaceRowHover: string;
  readonly surfaceRowDone: string;
  readonly surfaceButton: string;
  readonly surfaceButtonHover: string;
  readonly rimNeutral: string;
  readonly rimSubtle: string;
  readonly divider: string;
  readonly textPrimary: string;
  readonly textSecondary: string;
  readonly textMuted: string;
  readonly accentSystem: string;
  readonly accentSystemLight: string;
  readonly accentThinking: string;
  readonly accentVoice: string;
  readonly accentError: string;
  readonly accentErrorLight: string;
  readonly accentConnect: string;
  readonly accentNudge: string;
  readonly accentSuccess: string;
  readonly accentMuted: string;
  readonly spinnerTrack: string;
  readonly nudgeStroke: string;
}

// IslandPalette.dark
export const ISLAND_PALETTE_DARK: IslandPalette = {
  isLight: false,
  surfaceRow: ISLAND_COLORS.surfaceRow,
  surfaceRowHover: ISLAND_COLORS.surfaceRowHover,
  surfaceRowDone: ISLAND_COLORS.surfaceRowDone,
  surfaceButton: ISLAND_COLORS.surfaceButton,
  surfaceButtonHover: ISLAND_COLORS.surfaceButtonHover,
  rimNeutral: ISLAND_COLORS.rimNeutral,
  rimSubtle: ISLAND_COLORS.rimSubtle,
  divider: ISLAND_COLORS.divider,
  textPrimary: ISLAND_COLORS.textPrimary,
  textSecondary: "rgba(255, 255, 255, 0.76)",
  textMuted: "rgba(255, 255, 255, 0.62)",
  accentSystem: ISLAND_COLORS.accentSystem,
  accentSystemLight: ISLAND_COLORS.accentSystemLight,
  accentThinking: ISLAND_COLORS.accentThinking,
  accentVoice: ISLAND_COLORS.accentVoice,
  accentError: ISLAND_COLORS.accentError,
  accentErrorLight: ISLAND_COLORS.accentErrorLight,
  accentConnect: ISLAND_COLORS.accentConnect,
  accentNudge: ISLAND_COLORS.accentNudge,
  accentSuccess: ISLAND_COLORS.accentSuccess,
  accentMuted: ISLAND_COLORS.accentMuted,
  spinnerTrack: "rgba(255, 255, 255, 0.14)",
  nudgeStroke: "rgba(0, 0, 0, 0.85)",
} as const;

// IslandPalette.light
export const ISLAND_PALETTE_LIGHT: IslandPalette = {
  isLight: true,
  surfaceRow: "rgba(0, 0, 0, 0.06)",
  surfaceRowHover: "rgba(0, 0, 0, 0.12)",
  surfaceRowDone: "rgba(0, 0, 0, 0.03)",
  surfaceButton: "rgba(0, 0, 0, 0.09)",
  surfaceButtonHover: "rgba(0, 0, 0, 0.15)",
  rimNeutral: "rgba(0, 0, 0, 0.22)",
  rimSubtle: "rgba(0, 0, 0, 0.10)",
  divider: "rgba(0, 0, 0, 0.12)",
  textPrimary: "rgba(0, 0, 0, 0.92)",
  textSecondary: "rgba(0, 0, 0, 0.70)",
  textMuted: "rgba(0, 0, 0, 0.56)",
  accentSystem: "rgb(0, 122, 214)",
  accentSystemLight: "rgb(15, 143, 230)",
  accentThinking: "rgb(82, 89, 214)",
  accentVoice: "rgb(209, 122, 0)",
  accentError: "rgb(209, 36, 56)",
  accentErrorLight: "rgb(219, 46, 66)",
  accentConnect: "rgb(36, 117, 199)",
  accentNudge: "rgb(235, 107, 13)",
  accentSuccess: "rgb(26, 148, 71)",
  accentMuted: "rgba(0, 0, 0, 0.45)",
  spinnerTrack: "rgba(0, 0, 0, 0.14)",
  nudgeStroke: "rgba(255, 255, 255, 0.85)",
} as const;

// IslandTheme.Spacing (CSS px)
export const ISLAND_SPACING = {
  xs: 4,
  sm: 8,
  md: 12,
  tooltipV: 3,
  tooltipH: 8,
  bubbleGap: 8,
  bubbleStackOffset: 10,
} as const;

// IslandTheme.Radius (CSS px)
export const ISLAND_RADIUS = {
  row: 10,
  button: 8,
  tooltip: 6,
  composer: 22,
  bubble: 19,
  bubbleTail: 7,
  pendingPill: 13,
} as const;

// IslandTheme.Size (CSS px)
export const ISLAND_SIZE = {
  hoverButton: 24,
  hoverIconGlyph: 15,
  hoverIconStep: 26,
  hoverWingWidth: 76,
  composerMinHeight: 48,
  composerButton: 28,
  pendingHeight: 26,
  nudgeDot: 8,
  agentHomeMinWidth: 340,
  agentHomePreferredWidth: 416,
  agentHomeMinBodyHeight: 156,
  agentHomeMaxBodyHeight: 488,
} as const;

// IslandTheme.Typography
export const ISLAND_TYPOGRAPHY = {
  fontSans: 'system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif',
  fontRounded: 'ui-rounded, "SF Pro Rounded", system-ui, -apple-system, "Segoe UI", sans-serif',
  wingLabel: { size: 10.5, weight: 600 },
  tooltip: { size: 11, weight: 400 },
  composerInput: { size: 14, weight: 400 },
  bubbleText: { size: 13, weight: 400 },
  pendingText: { size: 12, weight: 500 },
  panelTitle: { size: 13, weight: 600 },
  rowTitle: { size: 12.5, weight: 600 },
  rowDetail: { size: 11, weight: 400 },
  actionButton: { size: 11, weight: 600 },
  badge: { size: 10, weight: 700 },
} as const;

export interface SpringSpec {
  readonly duration: number; // seconds
  readonly bounce: number;
}

// IslandTheme.Motion & IslandController.animatePanel
export const ISLAND_MOTION = {
  hoverOpenDelayMs: 350,
  hoverCloseDelayMs: 260,
  tooltipDelayMs: 450,
  hoverIconFadeInDelayMs: 90,
  hoverIconFadeInMs: 220,
  hoverIconFadeOutMs: 140,
  contentRevealDelayMs: 90,
  contentFadeInMs: 260,
  contentBlurInMs: 320,
  contentExitMs: 110,
  bubbleEnterStaggerMs: 28,
  bubbleExitStaggerMs: 32,
  errorPeekDurationMs: 3500,
  errorShakeDurationMs: 420,
  errorShakeAmplitudePx: 6,
  errorShakeCycles: 3,

  hoverSpring: { duration: 0.5, bounce: 0.15 } satisfies SpringSpec,
  composeOpenSpring: { duration: 0.5, bounce: 0.18 } satisfies SpringSpec,
  composeCloseSpring: { duration: 0.42, bounce: 0.0 } satisfies SpringSpec,
  bubbleMoveSpring: { duration: 0.5, bounce: 0.12 } satisfies SpringSpec,
  panelSpring: { duration: 0.42, bounce: 0.32 } satisfies SpringSpec,
  pointerHoverScaleSpring: { duration: 0.3, bounce: 0.2 } satisfies SpringSpec,
  reducedMotion: { duration: 0.22, bounce: 0.0 } satisfies SpringSpec,
  bubbleExitEasing: "cubic-bezier(0.32, 0, 0.67, 0)",
  bubbleExitDurationMs: 340,
} as const;

// EyeColor (FridayFaceModels.swift & site/face.js)
export const EYE_COLOR_HEX = {
  white: "#ffffff",
  mint: "#73f2c7",
  sky: "#73bfff",
  lavender: "#bd9eff",
  pink: "#ff8cb8",
  amber: "#ffc252",
} as const;

// GlassSettings defaults (GlassSurface.swift)
export const GLASS_DEFAULTS = {
  style: "tinted",
  clarity: 0.55,
} as const;
