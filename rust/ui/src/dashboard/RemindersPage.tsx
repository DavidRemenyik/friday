import { useEffect, useState } from "react";
import { dashboardInvokeSafe } from "./bridge";
import {
  DashboardDivider,
  DashboardScroll,
  DashboardSection,
  ToggleSwitch,
} from "./components";
import type { ReminderDto, RemindersSnapshot } from "./types";

const DEFAULT_REMINDERS: RemindersSnapshot = {
  reminders: [],
  morningBrief: false,
  morningTime: "08:45",
  eveningWrap: false,
  eveningTime: "16:45",
  nudges: true,
  history: [],
};

function repeatLabel(r: ReminderDto): string | null {
  if (r.everyMinutes && r.everyMinutes > 0) return `Every ${r.everyMinutes}m`;
  return r.repeat === "none" ? null : r.repeat;
}

export function RemindersPage({
  initialData,
}: {
  readonly initialData?: RemindersSnapshot;
} = {}) {
  const [data, setData] = useState<RemindersSnapshot>(
    initialData ?? DEFAULT_REMINDERS,
  );
  const [morningTime, setMorningTime] = useState(
    initialData?.morningTime ?? "08:45",
  );
  const [eveningTime, setEveningTime] = useState(
    initialData?.eveningTime ?? "16:45",
  );

  const apply = (snap: RemindersSnapshot | null) => {
    if (!snap) return;
    setData(snap);
    setMorningTime(snap.morningTime);
    setEveningTime(snap.eveningTime);
  };

  useEffect(() => {
    if (!initialData) {
      void dashboardInvokeSafe<RemindersSnapshot>(
        "dashboard_reminders_get",
      ).then(apply);
    }
  }, [initialData]);

  const update = (payload: Record<string, unknown>) => {
    void dashboardInvokeSafe<RemindersSnapshot>("dashboard_reminders_update", {
      payload,
    }).then(apply);
  };

  const cancel = (id: string) => {
    void dashboardInvokeSafe<RemindersSnapshot>("dashboard_reminders_cancel", {
      id,
    }).then(apply);
  };

  return (
    <DashboardScroll>
      <DashboardSection
        title="Upcoming Reminders"
        header={
          <div className="dash-row" style={{ width: "100%" }}>
            <span>Upcoming Reminders</span>
            <span className="dash-spacer" />
            <span className="dash-caption">
              {data.reminders.length === 0 ? "None" : String(data.reminders.length)}
            </span>
          </div>
        }
      >
        {data.reminders.length === 0 ? (
          <span className="dash-caption">
            No upcoming reminders. Ask Friday to remind you about anything.
          </span>
        ) : (
          data.reminders.map((rem, idx) => {
            const rep = repeatLabel(rem);
            return (
              <div key={rem.id} className="dash-col dash-col--gap-sm">
                {idx > 0 && <DashboardDivider />}
                <div className="dash-row">
                  <div className="dash-col" style={{ flex: 1 }}>
                    <span className="dash-title">{rem.text}</span>
                    <div className="dash-row">
                      <span className="dash-caption dash-mono">
                        {new Date(rem.at * 1000).toLocaleString()}
                      </span>
                      {rep && <span className="dash-pill">{rep}</span>}
                      {rem.prompt && <span className="dash-pill">Prompt</span>}
                    </div>
                  </div>
                  <button
                    type="button"
                    className="dash-btn"
                    onClick={() => cancel(rem.id)}
                  >
                    Cancel
                  </button>
                </div>
              </div>
            );
          })
        )}
      </DashboardSection>

      <DashboardSection title="Briefs & Nudges">
        <div className="dash-row">
          <div className="dash-col">
            <span className="dash-title">Morning brief</span>
            <span className="dash-caption">
              Yesterday’s highlights and today’s focus.
            </span>
          </div>
          <span className="dash-spacer" />
          <input
            type="text"
            className="dash-input dash-mono"
            style={{ width: 68 }}
            disabled={!data.morningBrief}
            value={morningTime}
            onChange={(e) => setMorningTime(e.target.value)}
            onBlur={() => update({ morningTime })}
          />
          <ToggleSwitch
            checked={data.morningBrief}
            ariaLabel="Morning brief"
            onChange={(v) => update({ morningBrief: v })}
          />
        </div>

        <DashboardDivider />

        <div className="dash-row">
          <div className="dash-col">
            <span className="dash-title">Evening wrap</span>
            <span className="dash-caption">
              What moved today and what is still unfinished.
            </span>
          </div>
          <span className="dash-spacer" />
          <input
            type="text"
            className="dash-input dash-mono"
            style={{ width: 68 }}
            disabled={!data.eveningWrap}
            value={eveningTime}
            onChange={(e) => setEveningTime(e.target.value)}
            onBlur={() => update({ eveningTime })}
          />
          <ToggleSwitch
            checked={data.eveningWrap}
            ariaLabel="Evening wrap"
            onChange={(v) => update({ eveningWrap: v })}
          />
        </div>

        <DashboardDivider />

        <div className="dash-row">
          <div className="dash-col">
            <span className="dash-title">Nudges</span>
            <span className="dash-caption">
              Short proactive tips and check-ins, capped at 4 per day.
            </span>
          </div>
          <span className="dash-spacer" />
          <ToggleSwitch
            checked={data.nudges}
            ariaLabel="Nudges"
            onChange={(v) => update({ nudges: v })}
          />
        </div>
      </DashboardSection>

      <DashboardSection title="Last Delivered Messages">
        {data.history.length === 0 ? (
          <span className="dash-caption">
            No reminders, briefs, or nudges have been delivered yet.
          </span>
        ) : (
          data.history.map((entry, idx) => (
            <div key={entry.id} className="dash-col dash-col--gap-sm">
              {idx > 0 && <DashboardDivider />}
              <div className="dash-row dash-row--top">
                <span className="dash-pill">{entry.kind}</span>
                <div className="dash-col" style={{ flex: 1 }}>
                  <span>{entry.text}</span>
                  <span className="dash-caption dash-mono">{entry.at}</span>
                </div>
              </div>
            </div>
          ))
        )}
      </DashboardSection>
    </DashboardScroll>
  );
}
