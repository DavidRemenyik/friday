import { useState } from "react";
import { dashboardInvokeSafe } from "./bridge";
import type { AccountSnapshot } from "./typesSystem";

export function AccountGatewaySection({
  data,
  onApply,
}: {
  readonly data: AccountSnapshot;
  readonly onApply: (snap: AccountSnapshot | null) => void;
}) {
  const [gatewayInput, setGatewayInput] = useState(data.customGatewayUrl);
  const [firebaseInput, setFirebaseInput] = useState(data.customFirebaseApiKey);
  const [expanded, setExpanded] = useState(data.usingCustomGateway);
  const [status, setStatus] = useState<string | null>(null);

  const dirty =
    gatewayInput.trim() !== data.customGatewayUrl ||
    firebaseInput.trim() !== data.customFirebaseApiKey;

  const saveGateway = () => {
    void dashboardInvokeSafe<AccountSnapshot>("dashboard_account_save_gateway", {
      gatewayUrl: gatewayInput,
      firebaseApiKey: firebaseInput,
    })
      .then((snap) => {
        onApply(snap);
        setStatus(gatewayInput.trim() ? "Gateway saved." : "Using Friday Cloud.");
      })
      .catch((err: unknown) => {
        setStatus(err instanceof Error ? err.message : String(err));
      });
  };

  return (
    <details
      open={expanded}
      onToggle={(e) => setExpanded(e.currentTarget.open)}
    >
      <summary className="dash-title" style={{ cursor: "pointer" }}>
        Self-hosted Gateway
      </summary>
      <div className="dash-col dash-col--gap-sm" style={{ marginTop: 8 }}>
        <span className="dash-caption">
          Point Friday at your own gateway deployment, or leave blank for Friday
          Cloud.
        </span>
        <input
          type="text"
          className="dash-input dash-mono"
          placeholder={data.defaultGatewayUrl}
          value={gatewayInput}
          onChange={(e) => setGatewayInput(e.target.value)}
        />
        <input
          type="text"
          className="dash-input dash-mono"
          placeholder="Firebase API key (optional)"
          value={firebaseInput}
          onChange={(e) => setFirebaseInput(e.target.value)}
        />
        <div className="dash-row">
          <button
            type="button"
            className="dash-btn dash-btn--primary"
            disabled={!dirty}
            onClick={saveGateway}
          >
            Save Gateway
          </button>
          {(data.usingCustomGateway || data.customFirebaseApiKey.length > 0) && (
            <button
              type="button"
              className="dash-btn"
              onClick={() => {
                setGatewayInput("");
                setFirebaseInput("");
                void dashboardInvokeSafe<AccountSnapshot>(
                  "dashboard_account_save_gateway",
                  { gatewayUrl: "", firebaseApiKey: "" },
                ).then(onApply);
              }}
            >
              Reset to Friday Cloud
            </button>
          )}
          {status && <span className="dash-caption">{status}</span>}
        </div>
      </div>
    </details>
  );
}
