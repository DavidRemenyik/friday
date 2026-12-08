import { useEffect, useState } from "react";
import { dashboardInvokeSafe } from "./bridge";
import {
  DashboardDivider,
  DashboardScroll,
  DashboardSection,
  StatusDot,
} from "./components";
import type { AgentsSnapshot } from "./typesSystem";

const DEFAULT_AGENTS: AgentsSnapshot = {
  omoInstalled: false,
  deskPath: "~/projects/friday-chat",
  idleThresholdSeconds: 120,
  socketPath: "",
  sessions: [],
};

const THRESHOLDS = [
  { label: "1 min", value: 60 },
  { label: "2 min", value: 120 },
  { label: "5 min", value: 300 },
] as const;

export function AgentSessionsPage({
  initialData,
}: {
  readonly initialData?: AgentsSnapshot;
} = {}) {
  const [data, setData] = useState<AgentsSnapshot>(
    initialData ?? DEFAULT_AGENTS,
  );
  const [deskPath, setDeskPath] = useState(
    initialData?.deskPath ?? "~/projects/friday-chat",
  );

  const apply = (snap: AgentsSnapshot | null) => {
    if (!snap) return;
    setData(snap);
    setDeskPath(snap.deskPath);
  };

  useEffect(() => {
    if (!initialData) {
      void dashboardInvokeSafe<AgentsSnapshot>("dashboard_agents_get").then(
        apply,
      );
    }
  }, [initialData]);

  const update = (payload: Record<string, unknown>) => {
    void dashboardInvokeSafe<AgentsSnapshot>(
      "dashboard_agents_update",
      payload,
    ).then(apply);
  };

  return (
    <DashboardScroll>
      <DashboardSection title="Coding Agents">
        <div className="dash-row">
          <div className="dash-col">
            <span className="dash-title">omo sub-agents</span>
            <span className="dash-caption">
              {data.omoInstalled
                ? "Installed. Friday can hand jobs to sub-agents in Friday Agents Chat."
                : "Install omo sub-agents that work for you and Friday can monitor."}
            </span>
          </div>
          <span className="dash-spacer" />
          <button type="button" className="dash-btn" disabled={data.omoInstalled}>
            {data.omoInstalled ? "Installed" : "Install"}
          </button>
        </div>

        <DashboardDivider />

        <div className="dash-row">
          <div className="dash-col">
            <span className="dash-title">Developer copy</span>
            <span className="dash-caption">
              A Friday Agents Chat checkout. When set, hand-offs run there
              instead of the bundled app.
            </span>
          </div>
          <span className="dash-spacer" />
          <input
            type="text"
            className="dash-input dash-mono"
            style={{ width: 240 }}
            value={deskPath}
            onChange={(e) => setDeskPath(e.target.value)}
            onBlur={() => update({ deskPath })}
          />
        </div>

        <DashboardDivider />

        <div className="dash-row">
          <span className="dash-title">Route to iPhone when idle</span>
          <span className="dash-spacer" />
          <div className="dash-segmented">
            {THRESHOLDS.map((item) => (
              <button
                key={item.value}
                type="button"
                className={
                  Math.abs(data.idleThresholdSeconds - item.value) < 1
                    ? "active"
                    : ""
                }
                onClick={() => update({ idleThresholdSeconds: item.value })}
              >
                {item.label}
              </button>
            ))}
          </div>
        </div>

        <DashboardDivider />

        {data.sessions.length === 0 ? (
          <span className="dash-caption dash-mono">
            No live interactive agents connected. Socket: {data.socketPath}
          </span>
        ) : (
          data.sessions.map((session, idx) => (
            <div key={session.id} className="dash-col dash-col--gap-sm">
              {idx > 0 && <DashboardDivider />}
              <div className="dash-row">
                <StatusDot color={session.state === "working" ? "accent" : "ok"} />
                <div className="dash-col">
                  <span className="dash-title">
                    {session.agent} · {session.title || session.cwd}
                  </span>
                  <span className="dash-caption dash-mono">
                    {session.surface} · {session.state}
                    {session.paneId ? ` · ${session.paneId}` : ""}
                  </span>
                </div>
              </div>
            </div>
          ))
        )}
      </DashboardSection>
    </DashboardScroll>
  );
}
