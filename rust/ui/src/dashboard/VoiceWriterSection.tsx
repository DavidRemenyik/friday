import { DashboardDivider, DashboardSection, KeyCap } from "./components";

export function VoiceWriterSection({
  talkKeyLabel,
  tapRules,
  editRules,
  rulesChanged,
  rulesDefault,
  rulesSaved,
  onTapRulesChange,
  onEditRulesChange,
  onReset,
  onSave,
}: {
  readonly talkKeyLabel: string;
  readonly tapRules: string;
  readonly editRules: string;
  readonly rulesChanged: boolean;
  readonly rulesDefault: boolean;
  readonly rulesSaved: boolean;
  readonly onTapRulesChange: (value: string) => void;
  readonly onEditRulesChange: (value: string) => void;
  readonly onReset: () => void;
  readonly onSave: () => void;
}) {
  return (
    <>
      <DashboardSection title="Talk Shortcuts">
        <div className="dash-row dash-row--top">
          <KeyCap label={`Tap ${talkKeyLabel}`} />
          <div className="dash-col">
            <span className="dash-title">Talk</span>
            <span className="dash-caption">
              Tap to talk openly, tap again to end. Or hold the key while you
              speak and release to hear Friday’s reply.
            </span>
          </div>
        </div>
        <DashboardDivider />
        <div className="dash-row dash-row--top">
          <KeyCap label={`Double tap ${talkKeyLabel}`} />
          <div className="dash-col">
            <span className="dash-title">Write</span>
            <span className="dash-caption">
              In a text field, opens the edit bar. Say what to change, or tap
              once more and Friday drafts, fixes or rewrites from context.
            </span>
          </div>
        </div>
        <DashboardDivider />
        <div className="dash-row dash-row--top">
          <KeyCap label={`${talkKeyLabel} + Esc`} />
          <div className="dash-col">
            <span className="dash-title">Stop everything</span>
            <span className="dash-caption">
              Ends the active voice conversation and stops whatever she is doing
              immediately.
            </span>
          </div>
        </div>
      </DashboardSection>

      <DashboardSection title="Writer Prompts">
        <div className="dash-col">
          <span className="dash-title">From context</span>
          <span className="dash-caption">
            How Friday replies, fixes, finishes your sentence and answers /f
            lines.
          </span>
          <textarea
            className="dash-textarea dash-mono"
            value={tapRules}
            onChange={(e) => onTapRulesChange(e.target.value)}
          />
        </div>
        <div className="dash-col">
          <span className="dash-title">Edit bar</span>
          <span className="dash-caption">
            How Friday applies what you type or say in the edit bar, and
            highlighted text.
          </span>
          <textarea
            className="dash-textarea dash-mono"
            value={editRules}
            onChange={(e) => onEditRulesChange(e.target.value)}
          />
        </div>
        <div className="dash-row">
          <span className="dash-caption">
            The reply format and safety rules stay built in.
          </span>
          {rulesSaved && <span className="dash-caption dash-ok">Saved</span>}
          <span className="dash-spacer" />
          <button
            type="button"
            className="dash-btn"
            disabled={rulesDefault}
            onClick={onReset}
          >
            Reset to Default
          </button>
          <button
            type="button"
            className="dash-btn dash-btn--primary"
            disabled={!rulesChanged}
            onClick={onSave}
          >
            Save
          </button>
        </div>
      </DashboardSection>
    </>
  );
}
