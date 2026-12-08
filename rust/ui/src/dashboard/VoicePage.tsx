import { useEffect, useState } from "react";
import { VoiceWriterSection } from "./VoiceWriterSection";
import { dashboardInvokeSafe } from "./bridge";
import {
  DashboardDivider,
  DashboardScroll,
  DashboardSection,
  ToggleSwitch,
} from "./components";
import type { VoiceSnapshot } from "./types";

const VOICE_DESCRIPTIONS: Readonly<Record<string, string>> = {
  Aoede: "Warm and natural",
  Kore: "Clear and steady",
  Leda: "Light and conversational",
  Puck: "Bright and lively",
  Charon: "Deep and calm",
  Fenrir: "Crisp and direct",
};

const DEFAULT_VOICE: VoiceSnapshot = {
  voice: "Aoede",
  voices: ["Aoede", "Kore", "Leda", "Puck", "Charon", "Fenrir"],
  speechEngine: "parakeet",
  wakeWord: true,
  wakePhrase: "Hey Friday",
  defaultWakePhrase: "Hey Friday",
  meetingNotes: true,
  writerTapRules: "",
  writerEditRules: "",
  defaultWriterTapRules: "",
  defaultWriterEditRules: "",
  talkKeyLabel: "right Ctrl",
};

export function VoicePage({
  initialData,
}: {
  readonly initialData?: VoiceSnapshot;
} = {}) {
  const [data, setData] = useState<VoiceSnapshot>(initialData ?? DEFAULT_VOICE);
  const [wakePhrase, setWakePhrase] = useState(
    initialData?.wakePhrase ?? "Hey Friday",
  );
  const [phraseSaved, setPhraseSaved] = useState(false);
  const [tapRules, setTapRules] = useState(initialData?.writerTapRules ?? "");
  const [editRules, setEditRules] = useState(
    initialData?.writerEditRules ?? "",
  );
  const [rulesSaved, setRulesSaved] = useState(false);

  const apply = (snap: VoiceSnapshot | null) => {
    if (!snap) return;
    setData(snap);
    setWakePhrase(snap.wakePhrase);
    setTapRules(snap.writerTapRules);
    setEditRules(snap.writerEditRules);
  };

  useEffect(() => {
    if (!initialData) {
      void dashboardInvokeSafe<VoiceSnapshot>("dashboard_voice_get").then(apply);
    }
  }, [initialData]);

  const update = (payload: Record<string, unknown>) => {
    void dashboardInvokeSafe<VoiceSnapshot>("dashboard_voice_update", {
      payload,
    }).then(apply);
  };

  const phraseChanged = wakePhrase.trim() !== data.wakePhrase;
  const rulesChanged =
    tapRules !== data.writerTapRules || editRules !== data.writerEditRules;
  const rulesDefault =
    tapRules === data.defaultWriterTapRules &&
    editRules === data.defaultWriterEditRules;

  return (
    <DashboardScroll>
      <DashboardSection title="Voice">
        <div className="dash-grid-2">
          {data.voices.map((voice) => {
            const selected = data.voice === voice;
            return (
              <button
                key={voice}
                type="button"
                className={`dash-tile${selected ? " dash-tile--selected" : ""}`}
                onClick={() => update({ voice })}
              >
                <div className="dash-row">
                  <span style={{ color: selected ? "var(--dash-accent)" : "var(--dash-text-secondary)" }}>
                    {selected ? "●" : "○"}
                  </span>
                  <div className="dash-col">
                    <span className="dash-title">{voice}</span>
                    {VOICE_DESCRIPTIONS[voice] && (
                      <span className="dash-caption">
                        {VOICE_DESCRIPTIONS[voice]}
                      </span>
                    )}
                  </div>
                </div>
              </button>
            );
          })}
        </div>
      </DashboardSection>

      <DashboardSection title="Speech Recognition">
        <div className="dash-row">
          <div className="dash-col">
            <span className="dash-title">On-device engine</span>
            <span className="dash-caption">
              Hears the wake word and your dictation in the edit bar. Parakeet
              downloads about 480 MB once and stays loaded.
            </span>
          </div>
          <span className="dash-spacer" />
          <div className="dash-segmented">
            <button
              type="button"
              className={data.speechEngine === "parakeet" ? "active" : ""}
              onClick={() => update({ speechEngine: "parakeet" })}
            >
              Parakeet
            </button>
          </div>
        </div>
      </DashboardSection>

      <DashboardSection title="Wake Word">
        <div className="dash-row">
          <div className="dash-col">
            <span className="dash-title">Listen for a wake word</span>
            <span className="dash-caption">
              While idle, Friday listens locally for the phrase below and opens
              a conversation. No audio leaves your computer until she wakes.
            </span>
          </div>
          <span className="dash-spacer" />
          <ToggleSwitch
            checked={data.wakeWord}
            ariaLabel="Listen for a wake word"
            onChange={(v) => update({ wakeWord: v })}
          />
        </div>
        <DashboardDivider />
        <div className="dash-row">
          <div className="dash-col">
            <span className="dash-title">Wake phrase</span>
            <span className="dash-caption">
              Two or more words wake her less by accident.
            </span>
            {phraseSaved && (
              <span className="dash-caption dash-ok">
                Saved. Friday now listens for “{data.wakePhrase}”.
              </span>
            )}
          </div>
          <span className="dash-spacer" />
          <input
            type="text"
            className="dash-input"
            style={{ width: 180 }}
            disabled={!data.wakeWord}
            placeholder={data.defaultWakePhrase}
            value={wakePhrase}
            onChange={(e) => {
              setWakePhrase(e.target.value);
              setPhraseSaved(false);
            }}
          />
          <button
            type="button"
            className="dash-btn dash-btn--primary"
            disabled={!data.wakeWord || !phraseChanged}
            onClick={() => {
              update({ wakePhrase });
              setPhraseSaved(true);
            }}
          >
            Save
          </button>
        </div>
      </DashboardSection>

      <DashboardSection title="Meeting Notes">
        <div className="dash-row">
          <div className="dash-col">
            <span className="dash-title">Offer notes during calls</span>
            <span className="dash-caption">
              When a call app or browser starts using the microphone, Friday
              asks to take notes, transcribes locally, and saves a summary to
              memory when the call ends.
            </span>
          </div>
          <span className="dash-spacer" />
          <ToggleSwitch
            checked={data.meetingNotes}
            ariaLabel="Offer notes during calls"
            onChange={(v) => update({ meetingNotes: v })}
          />
        </div>
      </DashboardSection>

      <VoiceWriterSection
        talkKeyLabel={data.talkKeyLabel}
        tapRules={tapRules}
        editRules={editRules}
        rulesChanged={rulesChanged}
        rulesDefault={rulesDefault}
        rulesSaved={rulesSaved}
        onTapRulesChange={(v) => {
          setTapRules(v);
          setRulesSaved(false);
        }}
        onEditRulesChange={(v) => {
          setEditRules(v);
          setRulesSaved(false);
        }}
        onReset={() => {
          update({ resetWriterRules: true });
          setRulesSaved(true);
        }}
        onSave={() => {
          update({ writerTapRules: tapRules, writerEditRules: editRules });
          setRulesSaved(true);
        }}
      />
    </DashboardScroll>
  );
}
