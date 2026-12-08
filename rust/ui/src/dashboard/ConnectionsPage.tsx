import { useEffect, useState } from "react";
import { AddMcpServerModal } from "./AddMcpServerModal";
import { ConnectionsAppsSection } from "./ConnectionsAppsSection";
import { dashboardInvokeSafe } from "./bridge";
import {
  DashboardDivider,
  DashboardScroll,
  DashboardSection,
  StatusDot,
  ToggleSwitch,
  type StatusColor,
} from "./components";
import type {
  ConnectionStatusDto,
  ConnectionsSnapshot,
  McpServerDto,
} from "./typesSystem";

const DEFAULT_CONNECTIONS: ConnectionsSnapshot = {
  servers: [],
  statuses: {},
  skills: [],
  calendarRows: [],
  github: { login: null, source: null, error: null },
  registeredApps: [],
  skillCount: 0,
};

function phaseDot(phase: ConnectionStatusDto["phase"]): StatusColor {
  if (phase === "ready") return "ok";
  if (phase === "connecting") return "warn";
  if (phase === "failed") return "error";
  return "muted";
}

function phaseLabel(status: ConnectionStatusDto): string {
  if (status.phase === "ready") {
    return `Ready · ${status.tool_count} ${status.tool_count === 1 ? "tool" : "tools"}`;
  }
  if (status.phase === "connecting") return "Connecting…";
  if (status.phase === "failed") return status.reason ?? "Failed";
  return "Disabled";
}

export function ConnectionsPage({
  initialData,
}: {
  readonly initialData?: ConnectionsSnapshot;
} = {}) {
  const [data, setData] = useState<ConnectionsSnapshot>(
    initialData ?? DEFAULT_CONNECTIONS,
  );
  const [showingAdd, setShowingAdd] = useState(false);
  const [errorText, setErrorText] = useState<string | null>(null);

  const reload = () => {
    void dashboardInvokeSafe<ConnectionsSnapshot>(
      "dashboard_connections_get",
    ).then((snap) => {
      if (snap) setData(snap);
    });
  };

  useEffect(() => {
    if (!initialData) reload();
  }, [initialData]);

  const addServer = (server: McpServerDto) => {
    void dashboardInvokeSafe<ConnectionsSnapshot>(
      "dashboard_connections_add_server",
      { server },
    )
      .then((snap) => {
        if (snap) setData(snap);
        setShowingAdd(false);
        setErrorText(null);
      })
      .catch((err: unknown) => {
        setErrorText(err instanceof Error ? err.message : String(err));
      });
  };

  return (
    <DashboardScroll>
      {errorText && (
        <DashboardSection>
          <div className="dash-row">
            <StatusDot color="error" />
            <span className="dash-error">{errorText}</span>
            <span className="dash-spacer" />
            <button
              type="button"
              className="dash-btn"
              onClick={() => setErrorText(null)}
            >
              Dismiss
            </button>
          </div>
        </DashboardSection>
      )}

      <DashboardSection
        title="MCP Servers"
        collapseKey="collapsed.connections.mcp"
        header={
          <div className="dash-row" style={{ width: "100%" }}>
            <span>MCP Servers</span>
            <span className="dash-spacer" />
            <button
              type="button"
              className="dash-btn"
              onClick={() => setShowingAdd(true)}
            >
              + Add Server
            </button>
          </div>
        }
      >
        {data.servers.length === 0 ? (
          <span className="dash-caption">
            No MCP servers configured. Add a stdio server or Friday will also
            discover servers from Claude configs.
          </span>
        ) : (
          data.servers.map((server, idx) => {
            const st = data.statuses[server.name] ?? {
              phase: server.enabled ? "connecting" : "disabled",
              reason: null,
              tool_count: 0,
            };
            return (
              <div key={server.name} className="dash-col dash-col--gap-sm">
                {idx > 0 && <DashboardDivider />}
                <div className="dash-row">
                  <StatusDot color={phaseDot(st.phase)} />
                  <div className="dash-col" style={{ flex: 1 }}>
                    <div className="dash-row">
                      <span className="dash-title">{server.name}</span>
                      <span className="dash-caption">{phaseLabel(st)}</span>
                    </div>
                    <span className="dash-caption dash-mono">
                      {[server.command, ...server.args].join(" ")}
                    </span>
                  </div>
                  <ToggleSwitch
                    checked={server.enabled}
                    ariaLabel={`Enable ${server.name}`}
                    onChange={(enabled) =>
                      void dashboardInvokeSafe<ConnectionsSnapshot>(
                        "dashboard_connections_toggle_server",
                        { name: server.name, enabled },
                      ).then((snap) => {
                        if (snap) setData(snap);
                      })
                    }
                  />
                  <button
                    type="button"
                    className="dash-btn dash-btn--danger"
                    onClick={() =>
                      void dashboardInvokeSafe<ConnectionsSnapshot>(
                        "dashboard_connections_remove_server",
                        { name: server.name },
                      ).then((snap) => {
                        if (snap) setData(snap);
                      })
                    }
                  >
                    Remove
                  </button>
                </div>
              </div>
            );
          })
        )}
      </DashboardSection>

      <DashboardSection title="Skills" collapseKey="collapsed.connections.skills">
        {data.skills.map((skill, idx) => {
          const color: StatusColor =
            skill.availability === "ready"
              ? "ok"
              : skill.availability === "needsSetup"
                ? "warn"
                : "muted";
          const label =
            skill.availability === "ready"
              ? "Ready"
              : skill.availability === "needsSetup"
                ? "Needs setup"
                : "Unavailable";
          return (
            <div key={skill.id} className="dash-col dash-col--gap-sm">
              {idx > 0 && <DashboardDivider />}
              <div className="dash-row">
                <StatusDot color={color} />
                <div className="dash-col" style={{ flex: 1 }}>
                  <div className="dash-row">
                    <span className="dash-title">{skill.displayName}</span>
                    <span className="dash-caption">{label}</span>
                  </div>
                  <span className="dash-caption">{skill.subtitle}</span>
                </div>
                <ToggleSwitch
                  checked={skill.enabled}
                  disabled={skill.availability === "unavailable"}
                  ariaLabel={`Enable ${skill.displayName}`}
                  onChange={(enabled) =>
                    void dashboardInvokeSafe<ConnectionsSnapshot>(
                      "dashboard_connections_toggle_skill",
                      { id: skill.id, enabled },
                    ).then((snap) => {
                      if (snap) setData(snap);
                    })
                  }
                />
              </div>
            </div>
          );
        })}
      </DashboardSection>

      <ConnectionsAppsSection
        data={data}
        onUpdate={setData}
        onReload={reload}
        onError={setErrorText}
      />

      {showingAdd && (
        <AddMcpServerModal
          onCancel={() => setShowingAdd(false)}
          onSubmit={addServer}
        />
      )}
    </DashboardScroll>
  );
}
