import { useState } from "react";
import { DashboardDivider, DashboardSection, StatusDot } from "./components";

export function PrivacyCaptureSection({
  capturePaused,
  ignoreList,
  onPause,
  onSetIgnoreList,
}: {
  readonly capturePaused: boolean;
  readonly ignoreList: readonly string[];
  readonly onPause: (minutes: number | null) => void;
  readonly onSetIgnoreList: (entries: readonly string[]) => void;
}) {
  const [newIgnored, setNewIgnored] = useState("");

  const addIgnored = () => {
    const trimmed = newIgnored.trim();
    if (!trimmed) return;
    const exists = ignoreList.some(
      (item) => item.toLowerCase() === trimmed.toLowerCase(),
    );
    const next = exists ? ignoreList : [...ignoreList, trimmed];
    setNewIgnored("");
    onSetIgnoreList(next);
  };

  return (
    <DashboardSection title="Memory capture">
      <div className="dash-row dash-row--wrap">
        <StatusDot color={capturePaused ? "warn" : "ok"} />
        <div className="dash-col">
          <span className="dash-title">
            {capturePaused
              ? "Capture is paused"
              : "Capturing active window text"}
          </span>
          <span className="dash-caption">Stored locally in activity.sqlite.</span>
        </div>
        <span className="dash-spacer" />
        {capturePaused ? (
          <button
            type="button"
            className="dash-btn dash-btn--primary"
            onClick={() => onPause(0)}
          >
            Resume
          </button>
        ) : (
          <div className="dash-row" style={{ gap: 6 }}>
            <span className="dash-caption">Pause</span>
            <button type="button" className="dash-btn" onClick={() => onPause(15)}>
              15 min
            </button>
            <button type="button" className="dash-btn" onClick={() => onPause(60)}>
              1 hour
            </button>
            <button type="button" className="dash-btn" onClick={() => onPause(null)}>
              Until I resume
            </button>
          </div>
        )}
      </div>

      <DashboardDivider />

      <div className="dash-col dash-col--gap-sm">
        <span className="dash-title">Ignore list</span>
        <div className="dash-row">
          <input
            type="text"
            className="dash-input"
            style={{ flex: 1 }}
            placeholder="App name or website (e.g. Slack, mail.google.com)"
            value={newIgnored}
            onChange={(e) => setNewIgnored(e.target.value)}
          />
          <button
            type="button"
            className="dash-btn"
            disabled={!newIgnored.trim()}
            onClick={addIgnored}
          >
            Add
          </button>
        </div>
        {ignoreList.map((entry) => (
          <div key={entry} className="dash-row dash-tile">
            <span>{entry}</span>
            <span className="dash-spacer" />
            <button
              type="button"
              className="dash-btn"
              onClick={() => onSetIgnoreList(ignoreList.filter((i) => i !== entry))}
            >
              Remove
            </button>
          </div>
        ))}
      </div>

      <DashboardDivider />
      <span className="dash-caption">
        Never captured: password managers, private windows, sign-in pages, and
        banking or payment sites; secrets are masked automatically.
      </span>
    </DashboardSection>
  );
}
