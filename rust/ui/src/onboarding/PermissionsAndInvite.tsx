import { EYE_COLOR_HEX, PERMISSION_COPY } from "./catalog";
import { BrandMark } from "./OnboardingChrome";
import { PERMISSION_STEPS, type OnboardingAction, type OnboardingState } from "./types";

interface Props {
  readonly state: OnboardingState;
  readonly onAction: (action: OnboardingAction) => void;
}

export function NotchPermissionsView({ state, onAction }: Props) {
  const accent = EYE_COLOR_HEX[state.pickedEyeColor];
  const current = state.activePermissionStep;
  const copy = PERMISSION_COPY[current];
  const stepIndex = PERMISSION_STEPS.indexOf(current) + 1;

  return (
    <div className="onb-notch-wrap">
      <div className="onb-panel onb-panel-perms">
        {state.notchCardPhase === "permissionIntro" ? (
          <div className="onb-step-col">
            <div className="onb-row-gap">
              <BrandMark
                avatar={state.pickedEyeAvatar}
                color={state.pickedEyeColor}
                size={32}
                blinking={!state.cleanCaptureMode}
              />
              <div>
                <div className="onb-card-title">Need permissions to get started.</div>
                <div className="onb-muted-xs">
                  Three quick checks so I can hear you, see your screen, and stay attached.
                </div>
              </div>
            </div>
            <div className="onb-perm-chips">
              {PERMISSION_STEPS.map((kind) => (
                <div key={kind} className="onb-perm-chip">
                  {PERMISSION_COPY[kind].shortName}
                </div>
              ))}
            </div>
            <button
              type="button"
              className="onb-btn-gel onb-btn-full"
              onClick={() => onAction({ type: "advancePermission", simulateGrant: true })}
            >
              Continue →
            </button>
          </div>
        ) : state.notchCardPhase === "permissionActive" ? (
          <div className="onb-step-col">
            <div className="onb-row-between">
              <div className="onb-row-gap">
                <BrandMark
                  avatar={state.pickedEyeAvatar}
                  color={state.pickedEyeColor}
                  size={22}
                  blinking={!state.cleanCaptureMode}
                />
                <span className="onb-muted-xs">Step {stepIndex} of 3</span>
              </div>
              <div className="onb-row-gap">
                {PERMISSION_STEPS.map((kind) => {
                  const granted = state.grantedPermissions.includes(kind);
                  const active = current === kind && !granted;
                  return (
                    <span
                      key={kind}
                      className={`onb-mini-pill ${granted ? "is-ok" : ""}`}
                      style={active ? { borderColor: accent, color: "#ffffff" } : undefined}
                    >
                      {granted ? "✓ " : ""}
                      {PERMISSION_COPY[kind].shortName}
                    </span>
                  );
                })}
              </div>
            </div>
            <div className="onb-progress-track">
              <div
                className="onb-progress-fill"
                style={{ width: `${(stepIndex / 3) * 100}%`, background: accent }}
              />
            </div>
            <div className="onb-card">
              <div className="onb-card-title">{copy.title}</div>
              <p className="onb-card-body">{copy.explanation}</p>
              <div className="onb-privacy-line">🔒 {copy.privacyLine}</div>
            </div>
            <button
              type="button"
              className="onb-btn-gel onb-btn-compact onb-btn-full"
              onClick={() => onAction({ type: "advancePermission", simulateGrant: true })}
            >
              {copy.actionTitle}
            </button>
          </div>
        ) : (
          <div className="onb-step-col onb-center">
            <div className="onb-success-pill">✓ All permissions are ready.</div>
            <button
              type="button"
              className="onb-btn-gel onb-btn-full"
              onClick={() => onAction({ type: "advancePermission", simulateGrant: true })}
            >
              Continue
            </button>
          </div>
        )}
      </div>

      {state.showPermissionGuide && state.notchCardPhase === "permissionActive" ? (
        <div className="onb-guide-strip">
          <span>
            {current === "microphone"
              ? "I'm Friday — allow microphone access above."
              : "I'm Friday — grant permission in your system prompt above."}
          </span>
          <button
            type="button"
            className="onb-btn-secondary onb-btn-compact"
            onClick={() => onAction({ type: "advancePermission", simulateGrant: true })}
          >
            Done
          </button>
        </div>
      ) : null}
    </div>
  );
}

export function TourInviteView({ state, onAction }: Props) {
  return (
    <div className="onb-panel onb-panel-invite">
      <div className="onb-row-gap">
        <BrandMark
          avatar={state.pickedEyeAvatar}
          color={state.pickedEyeColor}
          size={34}
          blinking={!state.cleanCaptureMode}
        />
        <div>
          <div className="onb-card-title">Friday is getting ready…</div>
          <div className="onb-muted-xs">Starting in the background</div>
        </div>
      </div>
      <div className="onb-status-pill">✓ Ready for your 2-minute tour</div>
      <div className="onb-btn-stack">
        <button
          type="button"
          className="onb-btn-gel onb-btn-full"
          onClick={() => onAction({ type: "startTour" })}
        >
          Let&apos;s start →
        </button>
        <button
          type="button"
          className="onb-btn-link"
          onClick={() => onAction({ type: "openSkipWinBack" })}
        >
          Skip demo
        </button>
      </div>
    </div>
  );
}
