import { useState } from "react";
import { DashboardDivider } from "./components";
import type { AccountSnapshot, BackendOptionDto } from "./typesSystem";

export function AccountByokControls({
  data,
  activeBackend,
  onUpdate,
}: {
  readonly data: AccountSnapshot;
  readonly activeBackend: BackendOptionDto | undefined;
  readonly onUpdate: (payload: Record<string, unknown>) => void;
}) {
  const [modelsExpanded, setModelsExpanded] = useState(false);

  return (
    <div className="dash-col dash-col--gap-sm">
      {activeBackend && (
        <span className="dash-caption">{activeBackend.keyHint}</span>
      )}
      {data.backend === "gemini" ? (
        <>
          <input
            type="password"
            className="dash-input dash-mono"
            placeholder={activeBackend?.keyPlaceholder ?? "AIza..."}
            value={data.geminiKey}
            onChange={(e) => onUpdate({ geminiKey: e.target.value })}
          />
          <details
            open={modelsExpanded}
            onToggle={(e) => setModelsExpanded(e.currentTarget.open)}
          >
            <summary className="dash-title" style={{ cursor: "pointer" }}>
              Model Overrides
            </summary>
            <div className="dash-col dash-col--gap-sm" style={{ marginTop: 8 }}>
              <input
                type="text"
                className="dash-input dash-mono"
                placeholder={data.defaultWorkerModel}
                value={data.chatModel}
                onChange={(e) => onUpdate({ chatModel: e.target.value })}
              />
              <input
                type="text"
                className="dash-input dash-mono"
                placeholder={data.defaultMemoryModel}
                value={data.fastModel}
                onChange={(e) => onUpdate({ fastModel: e.target.value })}
              />
              <input
                type="text"
                className="dash-input dash-mono"
                placeholder={data.defaultLiveModel}
                value={data.liveModel}
                onChange={(e) => onUpdate({ liveModel: e.target.value })}
              />
            </div>
          </details>
        </>
      ) : (
        <>
          {data.backend === "custom" && (
            <input
              type="text"
              className="dash-input dash-mono"
              placeholder="https://api.example.com/v1"
              value={data.baseUrl}
              onChange={(e) => onUpdate({ baseUrl: e.target.value })}
            />
          )}
          {!activeBackend?.usesOmoSignIn && (
            <input
              type="password"
              className="dash-input dash-mono"
              placeholder={activeBackend?.keyPlaceholder ?? "API key"}
              value={data.textKey}
              onChange={(e) => onUpdate({ textKey: e.target.value })}
            />
          )}
          <div className="dash-grid-2">
            <input
              type="text"
              className="dash-input dash-mono"
              placeholder={activeBackend?.defaultChatModel || "model-id"}
              value={data.chatModel}
              onChange={(e) => onUpdate({ chatModel: e.target.value })}
            />
            <input
              type="text"
              className="dash-input dash-mono"
              placeholder={activeBackend?.defaultFastModel || "Optional"}
              value={data.fastModel}
              onChange={(e) => onUpdate({ fastModel: e.target.value })}
            />
          </div>
          <DashboardDivider />
          <input
            type="password"
            className="dash-input dash-mono"
            placeholder="Gemini API Key (optional — voice & screen control)"
            value={data.geminiKey}
            onChange={(e) => onUpdate({ geminiKey: e.target.value })}
          />
        </>
      )}
    </div>
  );
}
