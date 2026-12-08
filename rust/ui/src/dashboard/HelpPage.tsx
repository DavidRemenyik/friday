import { useEffect, useState } from "react";
import { dashboardInvokeSafe } from "./bridge";
import { DashboardDivider, DashboardScroll, DashboardSection } from "./components";
import type { HelpSnapshot } from "./typesSystem";

const DEFAULT_HELP: HelpSnapshot = {
  wakePhrase: "Hey Friday",
  talkKeyLabel: "right Ctrl",
  platformLabel: "Desktop",
};

export function HelpPage({
  initialData,
}: {
  readonly initialData?: HelpSnapshot;
} = {}) {
  const [data, setData] = useState<HelpSnapshot>(initialData ?? DEFAULT_HELP);

  useEffect(() => {
    if (!initialData) {
      void dashboardInvokeSafe<HelpSnapshot>("dashboard_help_get").then(
        (snap) => {
          if (snap) setData(snap);
        },
      );
    }
  }, [initialData]);

  const basics = [
    {
      title: "Talk",
      detail: `Tap ${data.talkKeyLabel} to talk, tap again to end, or hold it. Or say “${data.wakePhrase}”.`,
    },
    {
      title: "Write",
      detail: `In any text field, double tap ${data.talkKeyLabel} to edit; tap once more to draft, fix or rewrite from context.`,
    },
    {
      title: "The drop",
      detail: "Drag it to any edge. Hover for Chat and Dashboard.",
    },
    {
      title: `Your ${data.platformLabel}`,
      detail:
        "Ask her to open apps, switch tabs, type or click. She asks before anything risky.",
    },
    {
      title: "Stop",
      detail: `Hold ${data.talkKeyLabel} and press Esc to stop everything.`,
    },
    {
      title: "Anything else",
      detail: "Just ask Friday how something works.",
    },
  ] as const;

  return (
    <DashboardScroll>
      <DashboardSection title="Basics">
        {basics.map((item, idx) => (
          <div key={item.title} className="dash-col dash-col--gap-sm">
            {idx > 0 && <DashboardDivider />}
            <div className="dash-row dash-row--top">
              <span className="dash-title" style={{ width: 118, flexShrink: 0 }}>
                {item.title}
              </span>
              <span className="dash-caption">{item.detail}</span>
            </div>
          </div>
        ))}
      </DashboardSection>

      <DashboardSection title="Actions">
        <div className="dash-row">
          <button
            type="button"
            className="dash-btn"
            onClick={() =>
              void dashboardInvokeSafe("dashboard_help_action", {
                action: "replayOnboarding",
              })
            }
          >
            Replay Onboarding
          </button>
          <span className="dash-spacer" />
          <button
            type="button"
            className="dash-btn dash-btn--danger"
            onClick={() =>
              void dashboardInvokeSafe("dashboard_help_action", {
                action: "quit",
              })
            }
          >
            Quit Friday
          </button>
        </div>
      </DashboardSection>
    </DashboardScroll>
  );
}
