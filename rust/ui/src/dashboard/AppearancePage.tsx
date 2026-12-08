import { useEffect, useState } from "react";
import { FridayFace } from "../face/FridayFace";
import type { EyeAvatar, EyeColor, FaceMood } from "../face/faceTypes";
import { GlassAppearanceSection } from "./GlassAppearanceSection";
import { dashboardInvokeSafe } from "./bridge";
import {
  DashboardDivider,
  DashboardScroll,
  DashboardSection,
  ToggleSwitch,
} from "./components";
import type { AppearanceSnapshot } from "./types";

const AVATARS: readonly { readonly id: EyeAvatar; readonly label: string }[] = [
  { id: "classic", label: "Classic" },
  { id: "glow", label: "Glow" },
  { id: "sparkle", label: "Sparkle" },
  { id: "pixel", label: "Pixel" },
  { id: "beads", label: "Beads" },
];

const EYE_COLORS: readonly {
  readonly id: EyeColor;
  readonly label: string;
  readonly hex: string;
}[] = [
  { id: "white", label: "White", hex: "#ffffff" },
  { id: "mint", label: "Mint", hex: "#73f2c7" },
  { id: "sky", label: "Sky", hex: "#73bfff" },
  { id: "lavender", label: "Lavender", hex: "#bd9eff" },
  { id: "pink", label: "Pink", hex: "#ff8cb8" },
  { id: "amber", label: "Amber", hex: "#ffc252" },
];

const MOODS: readonly { readonly id: FaceMood; readonly label: string }[] = [
  { id: "happy", label: "Happy" },
  { id: "playful", label: "Playful" },
  { id: "calm", label: "Calm" },
  { id: "sassy", label: "Sassy" },
];

const IDLE_FACE_INPUTS = {
  phase: "idle" as const,
  micLevel: 0,
  outLevel: 0,
  asleep: false,
  micClosed: false,
  nudge: false,
};

const DEFAULT_APPEARANCE: AppearanceSnapshot = {
  avatar: "classic",
  eyeColor: "white",
  mood: "happy",
  hideDuringVideo: true,
  besideFields: true,
  agentsFollowScreen: true,
  glassStyle: "tinted",
  glassClarity: 0.5,
  appearance: "dark",
};

export function AppearancePage({
  onAppearanceChange,
  initialData,
}: {
  readonly onAppearanceChange?: (appearance: "dark" | "light") => void;
  readonly initialData?: AppearanceSnapshot;
} = {}) {
  const [data, setData] = useState<AppearanceSnapshot>(
    initialData ?? DEFAULT_APPEARANCE,
  );

  useEffect(() => {
    if (!initialData) {
      void dashboardInvokeSafe<AppearanceSnapshot>(
        "dashboard_appearance_get",
      ).then((snap) => {
        if (snap) setData(snap);
      });
    }
  }, [initialData]);

  const update = (payload: Record<string, unknown>) => {
    void dashboardInvokeSafe<AppearanceSnapshot>(
      "dashboard_appearance_update",
      { payload },
    ).then((snap) => {
      if (!snap) return;
      setData(snap);
      if (snap.appearance === "light" || snap.appearance === "dark") {
        onAppearanceChange?.(snap.appearance);
      }
    });
  };

  const color = (EYE_COLORS.find((c) => c.id === data.eyeColor)?.id ??
    "white") as EyeColor;
  const mood = (MOODS.find((m) => m.id === data.mood)?.id ??
    "happy") as FaceMood;
  const avatar = (AVATARS.find((a) => a.id === data.avatar)?.id ??
    "classic") as EyeAvatar;

  return (
    <DashboardScroll>
      <DashboardSection title="Face">
        <div className="dash-avatar-grid">
          {AVATARS.map((item) => {
            const selected = item.id === avatar;
            return (
              <button
                key={item.id}
                type="button"
                className="dash-col"
                style={{
                  alignItems: "center",
                  background: "transparent",
                  border: 0,
                  cursor: "pointer",
                  color: "inherit",
                  gap: 6,
                }}
                onClick={() => update({ avatar: item.id })}
              >
                <div
                  className={`dash-avatar-box${selected ? " dash-avatar-box--selected" : ""}`}
                >
                  <FridayFace
                    inputs={IDLE_FACE_INPUTS}
                    width={52}
                    height={36}
                    avatar={item.id}
                    color={color}
                    mood={mood}
                    animated={false}
                  />
                </div>
                <span className="dash-caption">{item.label}</span>
              </button>
            );
          })}
        </div>

        <DashboardDivider />

        <div className="dash-row">
          <span className="dash-title">Eye color</span>
          <span className="dash-spacer" />
          <div className="dash-row" style={{ gap: 8 }}>
            {EYE_COLORS.map((swatch) => (
              <button
                key={swatch.id}
                type="button"
                title={swatch.label}
                aria-label={swatch.label}
                className={`dash-swatch${swatch.id === color ? " dash-swatch--selected" : ""}`}
                onClick={() => update({ eyeColor: swatch.id })}
              >
                <span
                  className="dash-swatch-dot"
                  style={{ background: swatch.hex }}
                />
              </button>
            ))}
          </div>
        </div>

        <DashboardDivider />

        <div className="dash-row">
          <span className="dash-title">Mood</span>
          <span className="dash-spacer" />
          <div className="dash-segmented">
            {MOODS.map((m) => (
              <button
                key={m.id}
                type="button"
                className={m.id === mood ? "active" : ""}
                onClick={() => update({ mood: m.id })}
              >
                {m.label}
              </button>
            ))}
          </div>
        </div>

        <DashboardDivider />

        <div className="dash-row">
          <div className="dash-col">
            <span className="dash-title">Hide during full-screen video</span>
            <span className="dash-caption">
              While Friday is idle. Point at the drop to bring the eyes back.
            </span>
          </div>
          <span className="dash-spacer" />
          <ToggleSwitch
            checked={data.hideDuringVideo}
            ariaLabel="Hide during full-screen video"
            onChange={(v) => update({ hideDuringVideo: v })}
          />
        </div>

        <DashboardDivider />

        <div className="dash-row">
          <div className="dash-col">
            <span className="dash-title">Eyes beside text fields</span>
            <span className="dash-caption">
              Friday watches from the left of the field you type in and reacts
              to typing, editing and talking.
            </span>
          </div>
          <span className="dash-spacer" />
          <ToggleSwitch
            checked={data.besideFields}
            ariaLabel="Eyes beside text fields"
            onChange={(v) => update({ besideFields: v })}
          />
        </div>

        <DashboardDivider />

        <div className="dash-row">
          <div className="dash-col">
            <span className="dash-title">Sub-agents follow your screen</span>
            <span className="dash-caption">
              The zoo and sub-agent heads move to the screen your pointer is on.
              Off: they stay on the screen you last dragged the zoo to.
            </span>
          </div>
          <span className="dash-spacer" />
          <ToggleSwitch
            checked={data.agentsFollowScreen}
            ariaLabel="Sub-agents follow your screen"
            onChange={(v) => update({ agentsFollowScreen: v })}
          />
        </div>
      </DashboardSection>

      <GlassAppearanceSection
        avatar={avatar}
        color={color}
        mood={mood}
        glassStyle={data.glassStyle}
        glassClarity={data.glassClarity}
        onUpdate={update}
      />
    </DashboardScroll>
  );
}
