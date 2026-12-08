import { useState } from "react";
import { CloudContextConfirmModal } from "./CloudViews";
import { dashboardInvokeSafe } from "./bridge";
import { DashboardDivider, DashboardSection, ToggleSwitch } from "./components";
import type { AccountSnapshot } from "./typesSystem";

export function CloudContextSection({
  data,
  onChange,
}: {
  readonly data: AccountSnapshot;
  readonly onChange: (snap: AccountSnapshot) => void;
}) {
  const [name, setName] = useState("");
  const [canWrite, setCanWrite] = useState(false);
  const [createdToken, setCreatedToken] = useState<string | null>(null);
  const [creating, setCreating] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [confirmEnable, setConfirmEnable] = useState(false);
  const [confirmDisable, setConfirmDisable] = useState(false);

  const setCloudEnabled = (enabled: boolean) => {
    setConfirmEnable(false);
    setConfirmDisable(false);
    void dashboardInvokeSafe<AccountSnapshot>(
      "dashboard_account_cloud_context",
      { enabled },
    ).then((snap) => {
      if (snap) onChange(snap);
    });
  };

  const createToken = () => {
    const label = name.trim();
    if (!label || creating) return;
    setCreating(true);
    setProblem(null);
    void dashboardInvokeSafe<string>("dashboard_account_create_token", {
      name: label,
      write: canWrite,
    })
      .then((tok) => {
        if (tok) {
          setCreatedToken(tok);
          setName("");
        }
      })
      .catch((err: unknown) => {
        setProblem(err instanceof Error ? err.message : String(err));
      })
      .finally(() => setCreating(false));
  };

  return (
    <DashboardSection title="Cloud Context">
      <div className="dash-row">
        <div className="dash-col">
          <span className="dash-title">Share context with Friday Cloud</span>
          <span
            className={`dash-caption${data.cloudFailure ? " dash-error" : ""}`}
          >
            {data.cloudStatusText}
          </span>
        </div>
        <span className="dash-spacer" />
        <ToggleSwitch
          checked={data.cloudEnabled}
          ariaLabel="Share context with Friday Cloud"
          onChange={(want) => {
            if (want) setConfirmEnable(true);
            else setConfirmDisable(true);
          }}
        />
      </div>

      {data.cloudEnabled && (
        <>
          <DashboardDivider />
          <div className="dash-row">
            <div className="dash-col">
              <span className="dash-title">
                Run tasks from your iPhone automatically
              </span>
              <span className="dash-caption">
                On: starts phone tasks as a Casual thread right away. Off: asks
                on the island first.
              </span>
            </div>
            <span className="dash-spacer" />
            <ToggleSwitch
              checked={data.relayAutomatic}
              ariaLabel="Run tasks from your iPhone automatically"
              onChange={(v) =>
                void dashboardInvokeSafe<AccountSnapshot>(
                  "dashboard_account_cloud_context",
                  { relayAutomatic: v },
                ).then((snap) => {
                  if (snap) onChange(snap);
                })
              }
            />
          </div>

          <DashboardDivider />
          <div className="dash-row">
            <input
              type="text"
              className="dash-input"
              style={{ flex: 1 }}
              placeholder="Agent name"
              value={name}
              onChange={(e) => setName(e.target.value)}
            />
            <label className="dash-row" style={{ gap: 6 }}>
              <input
                type="checkbox"
                checked={canWrite}
                onChange={(e) => setCanWrite(e.target.checked)}
              />
              <span className="dash-caption">Can write</span>
            </label>
            <button
              type="button"
              className="dash-btn dash-btn--primary"
              disabled={creating || !name.trim()}
              onClick={createToken}
            >
              {creating ? "Creating…" : "Create Token"}
            </button>
          </div>
          {problem && <span className="dash-caption dash-error">{problem}</span>}
          {createdToken && (
            <div className="dash-col">
              <span className="dash-caption">Shown once:</span>
              <span className="dash-caption dash-mono">{createdToken}</span>
            </div>
          )}
        </>
      )}

      {confirmEnable && (
        <CloudContextConfirmModal
          onCancel={() => setConfirmEnable(false)}
          onConfirm={() => setCloudEnabled(true)}
        />
      )}

      {confirmDisable && (
        <div className="dash-modal-backdrop" role="dialog" aria-modal="true">
          <div className="dash-modal">
            <div className="dash-title">Turn off Cloud Context?</div>
            <span className="dash-caption">
              This deletes your encrypted cloud vault, stops iPhone sync, and
              revokes all agent tokens.
            </span>
            <div className="dash-row">
              <span className="dash-spacer" />
              <button
                type="button"
                className="dash-btn"
                onClick={() => setConfirmDisable(false)}
              >
                Cancel
              </button>
              <button
                type="button"
                className="dash-btn dash-btn--danger"
                onClick={() => setCloudEnabled(false)}
              >
                Turn Off & Erase
              </button>
            </div>
          </div>
        </div>
      )}
    </DashboardSection>
  );
}
