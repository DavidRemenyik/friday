import type { PermissionItem } from "./types";

export interface AddonDto {
  readonly id: string;
  readonly name: string;
  readonly summary: string;
  readonly added: boolean;
}

export interface PlatformDownload {
  readonly url: string;
  readonly sha256: string;
  readonly sigUrl?: string;
}

export interface PluginListing {
  readonly id: string;
  readonly name: string;
  readonly author: string;
  readonly summary: string;
  readonly version: string;
  readonly url: string;
  readonly sha256: string;
  readonly tools: readonly string[];
  readonly instructions?: string;
  readonly tick?: boolean;
  readonly source?: string;
  readonly app?: string;
  readonly uses?: readonly string[];
  readonly plugin?: string;
  readonly pluginSha256?: string;
  readonly downloads?: Readonly<Record<string, PlatformDownload>>;
  readonly pluginDownloads?: Readonly<Record<string, PlatformDownload>>;
}

export interface InstalledPlugin {
  readonly listing: PluginListing;
  readonly enabled: boolean;
}

export interface StoreSnapshot {
  readonly addons: readonly AddonDto[];
  readonly installed: readonly InstalledPlugin[];
  readonly store: readonly PluginListing[];
  readonly problems: Readonly<Record<string, string>>;
  readonly storeProblem: string | null;
  readonly appVersions: Readonly<Record<string, string>>;
  readonly targetPlatform?: string;
}

export interface McpServerDto {
  readonly name: string;
  readonly command: string;
  readonly args: readonly string[];
  readonly env: Readonly<Record<string, string>>;
  readonly enabled: boolean;
}

export interface ConnectionStatusDto {
  readonly phase: "connecting" | "ready" | "failed" | "disabled";
  readonly reason: string | null;
  readonly tool_count: number;
}

export interface SkillItemDto {
  readonly id: string;
  readonly displayName: string;
  readonly subtitle: string;
  readonly availability: "ready" | "needsSetup" | "unavailable";
  readonly enabled: boolean;
}

export interface CalendarRowDto {
  readonly email: string | null;
  readonly domain: string | null;
}

export interface GitHubStatusDto {
  readonly login: string | null;
  readonly source: "keychain" | "cli" | null;
  readonly error: string | null;
}

export interface RegisteredAppDto {
  readonly name: string;
  readonly path: string;
}

export interface ConnectionsSnapshot {
  readonly servers: readonly McpServerDto[];
  readonly statuses: Readonly<Record<string, ConnectionStatusDto>>;
  readonly skills: readonly SkillItemDto[];
  readonly calendarRows: readonly CalendarRowDto[];
  readonly github: GitHubStatusDto;
  readonly registeredApps: readonly RegisteredAppDto[];
  readonly skillCount: number;
}

export interface AgentSessionDto {
  readonly id: string;
  readonly agent: string;
  readonly title: string;
  readonly cwd: string;
  readonly surface: string;
  readonly state: string;
  readonly paneId: string;
}

export interface AgentsSnapshot {
  readonly omoInstalled: boolean;
  readonly deskPath: string;
  readonly idleThresholdSeconds: number;
  readonly socketPath: string;
  readonly sessions: readonly AgentSessionDto[];
}

export interface PrivacySnapshot {
  readonly platformLabel: string;
  readonly permissions: readonly PermissionItem[];
  readonly capturePaused: boolean;
  readonly ignoreList: readonly string[];
  readonly launchAtLogin: boolean;
  readonly showInDock: boolean;
}

export interface BackendOptionDto {
  readonly id: string;
  readonly title: string;
  readonly keyHint: string;
  readonly keyPlaceholder: string;
  readonly defaultChatModel: string;
  readonly defaultFastModel: string;
  readonly usesOmoSignIn: boolean;
}

export interface SentInviteDto {
  readonly email: string;
  readonly joined: boolean;
}

export interface AccountSnapshot {
  readonly backend: string;
  readonly backends: readonly BackendOptionDto[];
  readonly providerReady: boolean;
  readonly providerSubtitle: string;
  readonly geminiKey: string;
  readonly textKey: string;
  readonly baseUrl: string;
  readonly chatModel: string;
  readonly fastModel: string;
  readonly liveModel: string;
  readonly defaultWorkerModel: string;
  readonly defaultMemoryModel: string;
  readonly defaultLiveModel: string;
  readonly signedIn: boolean;
  readonly waitlisted: boolean;
  readonly email: string | null;
  readonly usageText: string;
  readonly usingCustomGateway: boolean;
  readonly customGatewayUrl: string;
  readonly customFirebaseApiKey: string;
  readonly defaultGatewayUrl: string;
  readonly cloudEnabled: boolean;
  readonly cloudStatusText: string;
  readonly cloudFailure: string | null;
  readonly relayAutomatic: boolean;
  readonly testFlightUrl: string | null;
  readonly invitesLoaded: boolean;
  readonly invitesLeft: number | null;
  readonly sentInvites: readonly SentInviteDto[];
}

export interface ReleaseUpdateDto {
  readonly version: string;
  readonly build: number;
  readonly notes: readonly string[];
  readonly url: string;
  readonly size: number;
}

export interface UpdatesSnapshot {
  readonly version: string;
  readonly channel: string;
  readonly shortCommit: string;
  readonly lastChecked: string | null;
  readonly statusMessage: string;
  readonly errorMessage: string | null;
  readonly hasActionableUpdate: boolean;
  readonly available: ReleaseUpdateDto | null;
  readonly githubUsername: string;
  readonly claPhrase: string;
  readonly repoUrl: string;
}

export interface HelpSnapshot {
  readonly wakePhrase: string;
  readonly talkKeyLabel: string;
  readonly platformLabel: string;
}
