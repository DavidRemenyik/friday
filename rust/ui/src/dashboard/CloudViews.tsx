import { useState } from "react";
import { openExternalUrl } from "./bridge";
import { DashboardDivider, DashboardSection, StatusDot, type StatusColor } from "./components";
import type { DashboardPageId } from "./types";

const CLOUD_UNLOCKS = [
  {
    title: "iPhone app & shared memory",
    detail: "Use the same notes, daily summaries, and synced chats on your phone.",
  },
  {
    title: "Control your computer from your phone",
    detail: "Send tasks and screen actions from your iPhone for Friday to run here.",
  },
  {
    title: "External agents",
    detail: "Connect Claude Code or other MCP clients using scoped, revocable tokens.",
  },
] as const;

export function CloudContextConfirmModal({
  onCancel,
  onConfirm,
}: {
  readonly onCancel: () => void;
  readonly onConfirm: () => void;
}) {
  return (
    <div className="dash-modal-backdrop" role="dialog" aria-modal="true">
      <div className="dash-modal">
        <div className="dash-col">
          <div style={{ fontSize: 16, fontWeight: 600 }}>
            Share context with Friday Cloud?
          </div>
          <div className="dash-caption">
            Choose whether this computer syncs an encrypted copy of your Friday context.
          </div>
        </div>
        <div className="dash-card" style={{ gap: 10, padding: 12 }}>
          {CLOUD_UNLOCKS.map((item) => (
            <div key={item.title} className="dash-col">
              <span className="dash-title">{item.title}</span>
              <span className="dash-caption">{item.detail}</span>
            </div>
          ))}
        </div>
        <div className="dash-col">
          <span className="dash-caption" style={{ fontWeight: 600, color: "var(--dash-text)" }}>
            End-to-end encrypted to Confidential Space
          </span>
          <span className="dash-caption">
            Syncs Core Memory, Markdown notes and people, daily summaries, and a rolling 7-day
            window of snapshots. Sealed locally with a vault key released only after hardware
            attestation. Turn it off anytime to erase all cloud data and revoke agent tokens.
          </span>
        </div>
        <div className="dash-row">
          <span className="dash-spacer" />
          <button type="button" className="dash-btn" onClick={onCancel}>
            Cancel
          </button>
          <button type="button" className="dash-btn dash-btn--primary" onClick={onConfirm}>
            Share Encrypted Context
          </button>
        </div>
      </div>
    </div>
  );
}

export function MobileAppSection({
  signedIn,
  waitlisted,
  cloudEnabled,
  testFlightUrl,
  onEnableCloud,
}: {
  readonly signedIn: boolean;
  readonly waitlisted: boolean;
  readonly cloudEnabled: boolean;
  readonly testFlightUrl: string | null;
  readonly onEnableCloud: () => void;
}) {
  const [copied, setCopied] = useState(false);

  const copyLink = () => {
    if (!testFlightUrl || typeof navigator === "undefined" || !navigator.clipboard) return;
    void navigator.clipboard.writeText(testFlightUrl);
    setCopied(true);
  };

  return (
    <DashboardSection title="iPhone App (TestFlight)">
      <div className="dash-row">
        <div className="dash-col">
          <span className="dash-title">Friday for iPhone</span>
          <span className="dash-caption">
            Chat, share the same memory, and run tasks on this computer from your phone.
          </span>
        </div>
        <span className="dash-spacer" />
        {testFlightUrl && (
          <>
            <button type="button" className="dash-btn" onClick={copyLink}>
              {copied ? "Copied" : "Copy Link"}
            </button>
            <button
              type="button"
              className={`dash-btn${signedIn && !waitlisted ? " dash-btn--primary" : ""}`}
              onClick={() => void openExternalUrl(testFlightUrl)}
            >
              Join TestFlight
            </button>
          </>
        )}
      </div>

      {!signedIn || waitlisted ? (
        <>
          <DashboardDivider />
          <span className="dash-caption">
            Sign in to Friday Cloud above and turn on Cloud Context so your iPhone can access your
            memory and tasks.
          </span>
        </>
      ) : !cloudEnabled ? (
        <>
          <DashboardDivider />
          <div className="dash-row">
            <StatusDot color="warn" />
            <span className="dash-caption">
              Cloud Context is off. Turn it on to share memory and control this computer from your
              iPhone.
            </span>
            <span className="dash-spacer" />
            <button type="button" className="dash-btn" onClick={onEnableCloud}>
              Enable…
            </button>
          </div>
        </>
      ) : null}
    </DashboardSection>
  );
}

export function HomeCloudSection({
  signedIn,
  waitlisted,
  cloudEnabled,
  cloudSynced,
  cloudFailure,
  cloudStatusText,
  testFlightUrl,
  navigate,
  onEnableCloud,
}: {
  readonly signedIn: boolean;
  readonly waitlisted: boolean;
  readonly cloudEnabled: boolean;
  readonly cloudSynced: boolean;
  readonly cloudFailure: string | null;
  readonly cloudStatusText: string;
  readonly testFlightUrl: string | null;
  readonly navigate: (page: DashboardPageId) => void;
  readonly onEnableCloud: () => void;
}) {
  const cloudDot: StatusColor = cloudFailure
    ? "error"
    : !cloudEnabled
      ? "muted"
      : cloudSynced
        ? "ok"
        : "warn";

  return (
    <DashboardSection title="iPhone & Cloud">
      <div className="dash-row">
        <StatusDot color={cloudDot} />
        <div className="dash-col">
          <span className="dash-title">
            {cloudEnabled ? "Cloud Context is on" : "Cloud Context is off"}
          </span>
          <span className={`dash-caption${cloudFailure ? " dash-error" : ""}`}>
            {cloudStatusText}
          </span>
        </div>
        <span className="dash-spacer" />
        {!signedIn || waitlisted ? (
          <button type="button" className="dash-btn" onClick={() => navigate("account")}>
            Set up
          </button>
        ) : !cloudEnabled ? (
          <button
            type="button"
            className="dash-btn dash-btn--primary"
            onClick={onEnableCloud}
          >
            Enable…
          </button>
        ) : (
          <button type="button" className="dash-btn" onClick={() => navigate("account")}>
            Manage
          </button>
        )}
      </div>

      {testFlightUrl && (
        <>
          <DashboardDivider />
          <div className="dash-row">
            <div className="dash-col">
              <span className="dash-title">Friday for iPhone</span>
              <span className="dash-caption">
                Join TestFlight to use your memory and tasks on iOS.
              </span>
            </div>
            <span className="dash-spacer" />
            <button
              type="button"
              className="dash-btn"
              onClick={() => void openExternalUrl(testFlightUrl)}
            >
              Join TestFlight
            </button>
          </div>
        </>
      )}
    </DashboardSection>
  );
}
