import { useState } from "react";
import { EYE_COLOR_HEX } from "./catalog";
import {
  BrandMark,
  IntroHeader,
  SpokenBubble,
  SuccessPill,
} from "./OnboardingChrome";
import type { OnboardingAction, OnboardingState, TutorialStep } from "./types";

interface StepProps {
  readonly state: OnboardingState;
  readonly onAction: (action: OnboardingAction) => void;
}

export function RealGestureStep({
  step,
  state,
  isCompleted,
}: {
  readonly step: "drawDemo" | "drawHologram" | "drawToAsk" | "fridayDrive" | "textMode";
  readonly state: OnboardingState;
  readonly isCompleted: boolean;
}) {
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  const copy =
    step === "drawDemo"
      ? {
          title: "Ask me about your screen",
          body: "Hold Right Ctrl, ask about anything you can see, then let go. I point and draw right on it.",
          say: "What is this on my screen?",
          done: "drawn on your screen",
        }
      : step === "drawHologram"
        ? {
            title: "Now ask for a hologram",
            body: "Hold Right Ctrl and ask how something works. I build it in 3D in front of you.",
            say: "How does a rocket work?",
            done: "that was a 3D hologram",
          }
        : step === "drawToAsk"
          ? {
              title: "Circle anything, ask about it",
              body: "Hold Right Ctrl, circle something on your screen with the pointer, ask about it, then let go.",
              say: "What does this mean?",
              done: "circled and answered",
            }
          : step === "fridayDrive"
            ? {
                title: "I can drive your computer too",
                body: "Hold Right Ctrl and ask me to do something. I take the mouse while you watch. Press Esc or move the mouse and it's yours again.",
                say: "Open Notepad and write a to-do list",
                done: "that was me on your mouse",
              }
            : {
                title: "Text mode",
                body: "Double-tap Ctrl and type to me instead of talking.",
                say: null,
                done: "the composer is open in my drop",
              };

  return (
    <div className="onb-step-col onb-center">
      <IntroHeader title={copy.title} subtitle={copy.body} />
      {copy.say ? <SpokenBubble text={copy.say} accent={accent} /> : null}
      {isCompleted ? <SuccessPill text={copy.done} /> : null}
    </div>
  );
}

export function PracticeFieldStep({
  step,
  state,
  isCompleted,
}: {
  readonly step: "emailDraft" | "dictation" | "editText";
  readonly state: OnboardingState;
  readonly isCompleted: boolean;
}) {
  const [focused, setFocused] = useState(false);
  const [text, setText] = useState(
    step === "emailDraft"
      ? state.emailDraftText
      : step === "dictation"
        ? state.dictationText
        : state.editText,
  );

  const meta =
    step === "emailDraft"
      ? {
          title: "Three taps and I write the reply",
          body: "Click the box below.",
          hint: "Double-tap Right Ctrl, say nothing, then tap once more to write the reply.",
          placeholder: "Your reply…",
          done: "written at your cursor",
          promptMessage:
            "Mom: Why is there a goat in the backyard? It's eating the patio chairs and looks proud of itself.",
        }
      : step === "dictation"
        ? {
            title: "Dictate anywhere",
            body: "Click the box below.",
            hint: "Double-tap Right Ctrl, talk, then tap Right Ctrl to send.",
            placeholder: "Your words land here…",
            done: "typed from your voice",
            promptMessage: null,
          }
        : {
            title: "Or just type",
            body: "Click the box below.",
            hint: "Double-tap Right Ctrl, type a change like \"make it fancy\", and press Enter.",
            placeholder: "Your words land here…",
            done: "changed as you typed",
            promptMessage: null,
          };

  return (
    <div className="onb-step-col onb-center">
      <IntroHeader title={meta.title} subtitle={meta.body} />
      <div className="onb-card onb-full">
        {meta.promptMessage ? (
          <div className="onb-practice-msg">{meta.promptMessage}</div>
        ) : null}
        <textarea
          className="onb-textarea"
          rows={3}
          placeholder={meta.placeholder}
          value={text}
          onFocus={() => setFocused(true)}
          onChange={(e) => setText(e.target.value)}
        />
        {focused ? (
          <div className="onb-focus-hint" data-testid="completion-hint">
            {meta.hint}
          </div>
        ) : null}
      </div>
      {isCompleted ? <SuccessPill text={meta.done} /> : null}
    </div>
  );
}

export function FinaleStep({ state, onAction }: StepProps) {
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  return (
    <div className="onb-step-col onb-center">
      <div className="onb-spacer" />
      <BrandMark
        avatar={state.pickedEyeAvatar}
        color={state.pickedEyeColor}
        size={56}
        blinking={!state.cleanCaptureMode}
      />
      <IntroHeader
        title="There's one more thing..."
        subtitle="Voice, drawing, text mode, agents: you've seen it all. But, hey, can I show you one more thing?"
      />
      {!state.finaleDrawingShown ? (
        <button
          type="button"
          className="onb-btn-gel"
          style={{ background: accent, color: "#000000" }}
          onClick={() => onAction({ type: "completeFinale" })}
        >
          ✦ Show me
        </button>
      ) : (
        <div className="onb-card onb-center onb-full" style={{ borderColor: `${accent}55` }}>
          <div className="onb-card-title">Welcome home, {state.signedInFirstName}!</div>
          <div className="onb-muted-xs">
            Hold Right Ctrl anywhere to talk to me.
          </div>
        </div>
      )}
      <div className="onb-spacer" />
    </div>
  );
}

export function isPracticeStep(step: TutorialStep): step is "emailDraft" | "dictation" | "editText" {
  return step === "emailDraft" || step === "dictation" || step === "editText";
}
