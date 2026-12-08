export const DASHBOARD_PAGE_IDS = [
  "home",
  "voice",
  "appearance",
  "memory",
  "timeline",
  "reminders",
  "connections",
  "store",
  "agents",
  "privacy",
  "account",
  "updates",
  "help",
] as const;

export type DashboardPageId = (typeof DASHBOARD_PAGE_IDS)[number];

export interface DashboardPageMeta {
  readonly id: DashboardPageId;
  readonly title: string;
  readonly subtitle: string;
}

export const DASHBOARD_PAGES: Readonly<Record<DashboardPageId, DashboardPageMeta>> = {
  home: {
    id: "home",
    title: "Home",
    subtitle: "Status, permissions, and cloud context.",
  },
  voice: {
    id: "voice",
    title: "Voice & Keys",
    subtitle: "Pick how Friday sounds and review the global talk shortcuts.",
  },
  appearance: {
    id: "appearance",
    title: "Appearance",
    subtitle: "Friday's face, eye color and Liquid Glass style.",
  },
  memory: {
    id: "memory",
    title: "Memory",
    subtitle: "Git-backed Markdown memory: standing notes in core.md, notes, and people.",
  },
  timeline: {
    id: "timeline",
    title: "Timeline",
    subtitle: "Daily summaries and recent window activity.",
  },
  reminders: {
    id: "reminders",
    title: "Reminders",
    subtitle: "Upcoming reminders, daily briefs, nudges, and recent messages.",
  },
  connections: {
    id: "connections",
    title: "Connections",
    subtitle:
      "Connect Google Calendar and external MCP servers to Friday, and expose Friday to other apps.",
  },
  store: {
    id: "store",
    title: "Extensions",
    subtitle: "Add built-in features, apps and reviewed community extensions to Friday.",
  },
  agents: {
    id: "agents",
    title: "Agent Sessions",
    subtitle:
      "Your open coding agents, hand-off settings and when their questions go to your iPhone.",
  },
  privacy: {
    id: "privacy",
    title: "Privacy & Permissions",
    subtitle: "System permissions, memory capture, and login startup.",
  },
  account: {
    id: "account",
    title: "Account",
    subtitle: "Sign in to Friday Cloud, connect a custom gateway, or bring your own API key.",
  },
  updates: {
    id: "updates",
    title: "Updates",
    subtitle: "App updates, local checkout sync, pull requests, and contributor CLA.",
  },
  help: {
    id: "help",
    title: "Help",
    subtitle: "The basics. Ask Friday for anything else.",
  },
};

export function parseDashboardPageId(raw: string | null | undefined): DashboardPageId {
  if (!raw) return "home";
  const lower = raw.toLowerCase();
  for (const id of DASHBOARD_PAGE_IDS) {
    if (id === lower) return id;
  }
  return "home";
}

export interface PermissionItem {
  readonly id: string;
  readonly title: string;
  readonly detail: string;
  readonly state: string;
}

export interface HomeSnapshot {
  readonly providerReady: boolean;
  readonly providerTitle: string;
  readonly providerSubtitle: string;
  readonly permissions: readonly PermissionItem[];
  readonly signedIn: boolean;
  readonly waitlisted: boolean;
  readonly cloudEnabled: boolean;
  readonly cloudStatusText: string;
  readonly cloudFailure: string | null;
  readonly cloudSynced: boolean;
  readonly testFlightUrl: string | null;
}

export interface MemoryItemDto {
  readonly id: string;
  readonly kind: string;
  readonly title: string;
  readonly text: string;
  readonly links: readonly string[];
  readonly related: readonly string[];
}

export interface MemoryCommitDto {
  readonly id: string;
  readonly message: string;
  readonly date: string;
}

export interface MemorySnapshot {
  readonly core: string;
  readonly items: readonly MemoryItemDto[];
  readonly commits: readonly MemoryCommitDto[];
}

export interface SummaryEntryDto {
  readonly id: string;
  readonly level: string;
  readonly timestamp: number;
  readonly text: string;
}

export interface ActivityEntryDto {
  readonly id: number;
  readonly timestamp: number;
  readonly app: string;
  readonly title: string;
  readonly preview: string;
}

export interface TimelineSnapshot {
  readonly summaries: readonly SummaryEntryDto[];
  readonly activities: readonly ActivityEntryDto[];
}

export interface ReminderDto {
  readonly id: string;
  readonly text: string;
  readonly at: number;
  readonly repeat: string;
  readonly everyMinutes: number | null;
  readonly prompt: boolean;
}

export interface ProactiveHistoryDto {
  readonly id: string;
  readonly at: string;
  readonly kind: string;
  readonly text: string;
}

export interface RemindersSnapshot {
  readonly reminders: readonly ReminderDto[];
  readonly morningBrief: boolean;
  readonly morningTime: string;
  readonly eveningWrap: boolean;
  readonly eveningTime: string;
  readonly nudges: boolean;
  readonly history: readonly ProactiveHistoryDto[];
}

export interface VoiceSnapshot {
  readonly voice: string;
  readonly voices: readonly string[];
  readonly speechEngine: string;
  readonly wakeWord: boolean;
  readonly wakePhrase: string;
  readonly defaultWakePhrase: string;
  readonly meetingNotes: boolean;
  readonly writerTapRules: string;
  readonly writerEditRules: string;
  readonly defaultWriterTapRules: string;
  readonly defaultWriterEditRules: string;
  readonly talkKeyLabel: string;
}

export interface AppearanceSnapshot {
  readonly avatar: string;
  readonly eyeColor: string;
  readonly mood: string;
  readonly hideDuringVideo: boolean;
  readonly besideFields: boolean;
  readonly agentsFollowScreen: boolean;
  readonly glassStyle: string;
  readonly glassClarity: number;
  readonly appearance: string;
}
