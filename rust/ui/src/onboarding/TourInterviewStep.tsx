import { useState } from "react";
import { EYE_COLOR_HEX } from "./catalog";
import { IntroHeader, SuccessPill } from "./OnboardingChrome";
import type { OnboardingAction, OnboardingState } from "./types";

export function FridayInterviewStep({
  state,
  onAction,
}: {
  readonly state: OnboardingState;
  readonly onAction: (action: OnboardingAction) => void;
}) {
  const [input, setInput] = useState("");
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];

  const submit = () => {
    const trimmed = input.trim();
    if (!trimmed) return;
    onAction({ type: "submitInterview", answer: trimmed });
    setInput("");
  };

  return (
    <div className="onb-step-col">
      <IntroHeader
        title="I'm curious about you."
        subtitle="A few quick questions about you, so I can make this whole thing actually useful for you."
      />
      <div className="onb-row-between">
        <span className="onb-status-pill">
          {state.interviewTranscript.length === 0
            ? "Friday is saying hello…"
            : "Getting to know you"}
        </span>
        <button
          type="button"
          className="onb-btn-link"
          onClick={() => onAction({ type: "skipInterview" })}
        >
          Skip interview
        </button>
      </div>
      <div className="onb-chat-box">
        {state.interviewTranscript.map((line) => (
          <div
            key={line.id}
            className={`onb-bubble-row ${line.fromFriday ? "is-friday" : "is-user"}`}
          >
            <div
              className={`onb-bubble ${line.fromFriday ? "is-friday" : "is-user"}`}
              style={!line.fromFriday ? { background: accent, color: "#000000" } : undefined}
            >
              {line.text}
            </div>
          </div>
        ))}
      </div>
      {state.interviewDone ? (
        <SuccessPill text="thanks for the chat (◕‿◕)" />
      ) : (
        <div className="onb-inline-input">
          <input
            type="text"
            className="onb-input"
            placeholder="Type your answer…"
            value={input}
            onChange={(e) => setInput(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Enter") submit();
            }}
          />
          <button
            type="button"
            className="onb-btn-gel onb-btn-compact"
            style={{ background: accent, color: "#000000" }}
            disabled={!input.trim()}
            onClick={submit}
          >
            Send
          </button>
        </div>
      )}
    </div>
  );
}
