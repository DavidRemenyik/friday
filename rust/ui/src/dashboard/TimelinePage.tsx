import { useEffect, useState } from "react";
import { dashboardInvokeSafe } from "./bridge";
import { DashboardDivider, DashboardScroll, DashboardSection } from "./components";
import type { TimelineSnapshot } from "./types";

const DEFAULT_TIMELINE: TimelineSnapshot = { summaries: [], activities: [] };

function formatDate(ts: number): string {
  return new Date(ts * 1000).toLocaleDateString(undefined, {
    month: "short",
    day: "numeric",
    year: "numeric",
  });
}

function formatTime(ts: number): string {
  return new Date(ts * 1000).toLocaleTimeString(undefined, {
    hour: "2-digit",
    minute: "2-digit",
    hour12: false,
  });
}

export function TimelinePage({
  initialData,
}: {
  readonly initialData?: TimelineSnapshot;
} = {}) {
  const [data, setData] = useState<TimelineSnapshot>(
    initialData ?? DEFAULT_TIMELINE,
  );
  const [loading, setLoading] = useState(false);

  const reload = () => {
    setLoading(true);
    void dashboardInvokeSafe<TimelineSnapshot>("dashboard_timeline_get").then(
      (snap) => {
        if (snap) setData(snap);
        setLoading(false);
      },
    );
  };

  useEffect(() => {
    if (!initialData) reload();
  }, [initialData]);

  return (
    <DashboardScroll>
      <DashboardSection
        title="Daily Summaries"
        header={
          <div className="dash-row" style={{ width: "100%" }}>
            <span>Daily Summaries</span>
            <span className="dash-spacer" />
            <button
              type="button"
              className="dash-btn"
              disabled={loading}
              onClick={reload}
            >
              Refresh
            </button>
          </div>
        }
      >
        {data.summaries.length === 0 ? (
          <span className="dash-caption">
            {data.activities.length === 0
              ? "Nothing captured yet. Friday quietly records your front window locally as you work."
              : "No daily summary written yet. Friday summarizes each completed day automatically."}
          </span>
        ) : (
          data.summaries.map((entry, idx) => (
            <div key={entry.id} className="dash-col dash-col--gap-sm">
              {idx > 0 && <DashboardDivider />}
              <span
                className="dash-caption dash-mono"
                style={{ color: "var(--dash-accent)", fontWeight: 600 }}
              >
                {formatDate(entry.timestamp)}
              </span>
              <span>{entry.text}</span>
            </div>
          ))
        )}
      </DashboardSection>

      <DashboardSection
        title="Recent Activity"
        header={
          <div className="dash-row" style={{ width: "100%" }}>
            <span>Recent Activity</span>
            <span className="dash-spacer" />
            <span className="dash-caption">Last 4 hours</span>
          </div>
        }
      >
        {data.activities.length === 0 ? (
          <span className="dash-caption">
            No window activity captured in the last 4 hours.
          </span>
        ) : (
          data.activities.map((item, idx) => (
            <div key={item.id} className="dash-col dash-col--gap-sm">
              {idx > 0 && <DashboardDivider />}
              <div className="dash-row dash-row--top">
                <span className="dash-caption dash-mono" style={{ width: 44 }}>
                  {formatTime(item.timestamp)}
                </span>
                <div className="dash-col" style={{ flex: 1 }}>
                  <div className="dash-row">
                    <span className="dash-title">{item.app}</span>
                    {item.title && (
                      <span className="dash-caption">{item.title}</span>
                    )}
                  </div>
                  {item.preview && (
                    <span className="dash-caption">{item.preview}</span>
                  )}
                </div>
              </div>
            </div>
          ))
        )}
      </DashboardSection>
    </DashboardScroll>
  );
}
