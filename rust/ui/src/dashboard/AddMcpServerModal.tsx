import { useState } from "react";
import type { McpServerDto } from "./typesSystem";

export function AddMcpServerModal({
  onCancel,
  onSubmit,
}: {
  readonly onCancel: () => void;
  readonly onSubmit: (server: McpServerDto) => void;
}) {
  const [name, setName] = useState("");
  const [command, setCommand] = useState("");
  const [argsText, setArgsText] = useState("");

  return (
    <div className="dash-modal-backdrop" role="dialog" aria-modal="true">
      <div className="dash-modal">
        <div className="dash-title" style={{ fontSize: 15 }}>
          Add MCP Server
        </div>
        <input
          type="text"
          className="dash-input"
          placeholder="Name (e.g. filesystem)"
          value={name}
          onChange={(e) => setName(e.target.value)}
        />
        <input
          type="text"
          className="dash-input dash-mono"
          placeholder="Command (e.g. npx)"
          value={command}
          onChange={(e) => setCommand(e.target.value)}
        />
        <input
          type="text"
          className="dash-input dash-mono"
          placeholder="Arguments (space-separated)"
          value={argsText}
          onChange={(e) => setArgsText(e.target.value)}
        />
        <div className="dash-row">
          <span className="dash-spacer" />
          <button type="button" className="dash-btn" onClick={onCancel}>
            Cancel
          </button>
          <button
            type="button"
            className="dash-btn dash-btn--primary"
            disabled={!name.trim() || !command.trim()}
            onClick={() =>
              onSubmit({
                name: name.trim(),
                command: command.trim(),
                args: argsText
                  .trim()
                  .split(/\s+/)
                  .filter((s) => s.length > 0),
                env: {},
                enabled: true,
              })
            }
          >
            Add Server
          </button>
        </div>
      </div>
    </div>
  );
}
