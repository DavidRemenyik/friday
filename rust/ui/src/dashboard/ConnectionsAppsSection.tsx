import { useState } from "react";
import { dashboardInvokeSafe, openExternalUrl } from "./bridge";
import { DashboardDivider, DashboardSection, StatusDot } from "./components";
import type { ConnectionsSnapshot } from "./typesSystem";

export function ConnectionsAppsSection({
  data,
  onUpdate,
  onReload,
  onError,
}: {
  readonly data: ConnectionsSnapshot;
  readonly onUpdate: (snap: ConnectionsSnapshot) => void;
  readonly onReload: () => void;
  readonly onError: (msg: string) => void;
}) {
  const [ghToken, setGhToken] = useState("");

  return (
    <DashboardSection
      title="Friday in other apps"
      collapseKey="collapsed.connections.apps"
    >
      {data.calendarRows.length === 0 ? (
        <div className="dash-row">
          <StatusDot color="muted" />
          <div className="dash-col">
            <span className="dash-title">Google Calendar</span>
            <span className="dash-caption">
              Not set up: run friday --set-google-client &lt;client file&gt;
              &lt;domain&gt;
            </span>
          </div>
        </div>
      ) : (
        data.calendarRows.map((row, idx) => (
          <div key={`${row.email ?? row.domain ?? idx}`} className="dash-row">
            <StatusDot color={row.email ? "ok" : "muted"} />
            <div className="dash-col" style={{ flex: 1 }}>
              <span className="dash-title">Google Calendar</span>
              <span className="dash-caption">
                {row.email
                  ? `Connected · ${row.email}`
                  : row.domain
                    ? `Not connected · ${row.domain}`
                    : "Not connected"}
              </span>
            </div>
            <button
              type="button"
              className="dash-btn"
              onClick={() => {
                if (row.email) {
                  void dashboardInvokeSafe<ConnectionsSnapshot>(
                    "dashboard_connections_calendar_disconnect",
                    { email: row.email },
                  ).then((snap) => {
                    if (snap) onUpdate(snap);
                  });
                } else {
                  void dashboardInvokeSafe<string | null>(
                    "dashboard_connections_calendar_connect",
                    { domain: row.domain },
                  ).then((err) => {
                    if (err) onError(err);
                    onReload();
                  });
                }
              }}
            >
              {row.email ? "Disconnect" : "Connect"}
            </button>
          </div>
        ))
      )}

      <DashboardDivider />

      <div className="dash-col dash-col--gap-sm">
        <div className="dash-row">
          <StatusDot
            color={
              data.github.login ? "ok" : data.github.error ? "error" : "muted"
            }
          />
          <div className="dash-col" style={{ flex: 1 }}>
            <span className="dash-title">GitHub</span>
            <span className="dash-caption">
              {data.github.login
                ? `Connected · ${data.github.login}${data.github.source === "cli" ? " (GitHub CLI sign-in)" : ""}`
                : data.github.error ??
                  "Not connected: paste a token, or run gh auth login"}
            </span>
          </div>
          {data.github.source === "keychain" && (
            <button
              type="button"
              className="dash-btn"
              onClick={() =>
                void dashboardInvokeSafe<ConnectionsSnapshot>(
                  "dashboard_connections_github_disconnect",
                ).then((snap) => {
                  if (snap) onUpdate(snap);
                })
              }
            >
              Disconnect
            </button>
          )}
        </div>
        {(!data.github.login || data.github.source === "cli") && (
          <div className="dash-row">
            <input
              type="password"
              className="dash-input"
              style={{ flex: 1 }}
              placeholder="Personal access token"
              value={ghToken}
              onChange={(e) => setGhToken(e.target.value)}
            />
            <button
              type="button"
              className="dash-btn"
              disabled={!ghToken.trim()}
              onClick={() =>
                void dashboardInvokeSafe<string | null>(
                  "dashboard_connections_github_save",
                  { token: ghToken },
                ).then((err) => {
                  if (err) onError(err);
                  else setGhToken("");
                  onReload();
                })
              }
            >
              Save
            </button>
            <button
              type="button"
              className="dash-btn dash-btn--link"
              onClick={() =>
                void openExternalUrl(
                  "https://github.com/settings/personal-access-tokens/new",
                )
              }
            >
              Get a token
            </button>
          </div>
        )}
      </div>

      <DashboardDivider />

      {data.registeredApps.length === 0 ? (
        <span className="dash-caption">
          Friday is not registered in any MCP clients yet.
        </span>
      ) : (
        data.registeredApps.map((app, idx) => (
          <div key={app.name} className="dash-col dash-col--gap-sm">
            {idx > 0 && <DashboardDivider />}
            <div className="dash-row">
              <StatusDot color="ok" />
              <div className="dash-col">
                <span className="dash-title">{app.name}</span>
                <span className="dash-caption dash-mono">{app.path}</span>
              </div>
            </div>
          </div>
        ))
      )}
      {data.skillCount > 0 && (
        <span className="dash-caption">
          Also installed Friday’s SKILL.md in {data.skillCount} agent skill{" "}
          {data.skillCount === 1 ? "folder" : "folders"}.
        </span>
      )}
    </DashboardSection>
  );
}
