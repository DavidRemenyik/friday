import type { InstalledPlugin, PluginListing, StoreSnapshot } from "./typesSystem";

export const FRIDAY_CHAT_ID = "friday-agents";

export const DEFAULT_STORE: StoreSnapshot = {
  addons: [
    {
      id: "agents",
      name: "Agent Sessions",
      summary:
        "Your open coding agents by Friday's eyes: their questions, finishes and follow-ups.",
      added: true,
    },
  ],
  installed: [],
  store: [],
  problems: {},
  storeProblem: null,
  appVersions: {},
};

const USES_LABELS: Readonly<Record<string, string>> = {
  provider: "route Friday to a model on this computer",
  screen: "see your screen",
  input: "use your mouse and keyboard",
  model: "call Friday's model",
  voice: "speak through Friday",
  tasks: "read and run Friday's hand-offs",
  account: "use your Friday Cloud sign-in",
};

export function describeListingPermissions(listing: PluginListing): string {
  const lines = [
    listing.summary,
    `By ${listing.author}, version ${listing.version}. It runs as code inside Friday.`,
  ];
  if (listing.tools.length > 0) {
    lines.push(`Tools: ${listing.tools.join(", ")}`);
  }
  if (listing.instructions && listing.instructions.length > 0) {
    lines.push(`Tells Friday: ${listing.instructions}`);
  }
  if (listing.tick) {
    lines.push("Runs in the background and can show notes.");
  }
  if (listing.uses && listing.uses.length > 0) {
    const mapped = listing.uses.map((u) => USES_LABELS[u] ?? u).join(", ");
    lines.push(`It can ${mapped}.`);
  }
  return lines.join("\n\n");
}

export function resolveStoreAction(
  listing: PluginListing,
  installed: readonly InstalledPlugin[],
  appVersions: Readonly<Record<string, string>>,
  targetPlatform?: string,
): {
  readonly label: "Install" | "Open" | "Update" | "Installed";
  readonly disabled: boolean;
} {
  const current = installed.find((i) => i.listing.id === listing.id)?.listing;
  const samePlugin =
    current !== undefined &&
    current.version === listing.version &&
    current.sha256 === listing.sha256;

  if (listing.app) {
    const haveVersion = appVersions[listing.id];
    const expectsPlugin =
      listing.id !== FRIDAY_CHAT_ID &&
      (listing.pluginDownloads
        ? targetPlatform !== undefined && targetPlatform in listing.pluginDownloads
        : Boolean(listing.plugin) &&
          (targetPlatform === undefined || targetPlatform.startsWith("macos-")));
    const upToDate =
      haveVersion === listing.version && (!expectsPlugin || samePlugin);
    if (!haveVersion) return { label: "Install", disabled: false };
    return { label: upToDate ? "Open" : "Update", disabled: false };
  }

  if (!current) return { label: "Install", disabled: false };
  if (samePlugin) return { label: "Installed", disabled: true };
  return { label: "Update", disabled: false };
}
