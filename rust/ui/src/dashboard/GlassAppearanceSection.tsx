import { FridayFace } from "../face/FridayFace";
import type { EyeAvatar, EyeColor, FaceMood } from "../face/faceTypes";
import { DashboardDivider, DashboardSection } from "./components";

const GLASS_STYLES = [
  {
    id: "tinted",
    label: "Tinted",
    summary: "Frosted glass tinted for legibility on any wallpaper.",
  },
  {
    id: "clear",
    label: "Clear",
    summary: "More translucent glass that lets more of your desktop through.",
  },
  {
    id: "solid",
    label: "Solid",
    summary: "Opaque surfaces with maximum contrast.",
  },
] as const;

const IDLE_FACE_INPUTS = {
  phase: "idle" as const,
  micLevel: 0,
  outLevel: 0,
  asleep: false,
  micClosed: false,
  nudge: false,
};

export function GlassAppearanceSection({
  avatar,
  color,
  mood,
  glassStyle,
  glassClarity,
  onUpdate,
}: {
  readonly avatar: EyeAvatar;
  readonly color: EyeColor;
  readonly mood: FaceMood;
  readonly glassStyle: string;
  readonly glassClarity: number;
  readonly onUpdate: (payload: Record<string, unknown>) => void;
}) {
  const activeStyle =
    GLASS_STYLES.find((s) => s.id === glassStyle) ?? GLASS_STYLES[0];

  return (
    <DashboardSection title="Glass">
      <div className="dash-glass-preview">
        <div
          style={{
            width: 44,
            height: 44,
            borderRadius: "50%",
            background:
              glassStyle === "solid"
                ? "#000000"
                : `rgba(18, 18, 22, ${0.85 - glassClarity * 0.45})`,
            display: "flex",
            alignItems: "center",
            justifyContent: "center",
            border: "1px solid rgba(255,255,255,0.22)",
          }}
        >
          <FridayFace
            inputs={IDLE_FACE_INPUTS}
            width={32}
            height={24}
            avatar={avatar}
            color={color}
            mood={mood}
            animated={false}
          />
        </div>
        <div
          style={{
            width: 196,
            padding: 11,
            borderRadius: 14,
            background:
              glassStyle === "solid"
                ? "#121214"
                : `rgba(18, 18, 22, ${0.82 - glassClarity * 0.45})`,
            border: "1px solid rgba(255,255,255,0.20)",
            color: "#ffffff",
          }}
        >
          <div style={{ fontSize: 12, fontWeight: 600 }}>Friday</div>
          <div style={{ fontSize: 11, opacity: 0.8, marginTop: 4 }}>
            Send the signed lease
          </div>
          <div style={{ fontSize: 11, opacity: 0.6, marginTop: 2 }}>
            Review launch notes
          </div>
        </div>
      </div>

      <DashboardDivider />

      <div className="dash-col">
        <div className="dash-row">
          <span className="dash-title">Style</span>
          <span className="dash-spacer" />
          <div className="dash-segmented">
            {GLASS_STYLES.map((style) => (
              <button
                key={style.id}
                type="button"
                className={style.id === glassStyle ? "active" : ""}
                onClick={() => onUpdate({ glassStyle: style.id })}
              >
                {style.label}
              </button>
            ))}
          </div>
        </div>
        <span className="dash-caption">{activeStyle.summary}</span>
      </div>

      <DashboardDivider />

      <div
        className="dash-col dash-col--gap-sm"
        style={{ opacity: glassStyle === "solid" ? 0.5 : 1 }}
      >
        <div className="dash-row">
          <span className="dash-title">See-through</span>
          <span className="dash-spacer" />
          <span className="dash-caption dash-mono">
            {Math.round(glassClarity * 100)}%
          </span>
        </div>
        <div className="dash-row">
          <span className="dash-caption">Opaque</span>
          <input
            type="range"
            min={0}
            max={1}
            step={0.01}
            style={{ flex: 1 }}
            disabled={glassStyle === "solid"}
            value={glassClarity}
            onChange={(e) =>
              onUpdate({ glassClarity: Number.parseFloat(e.target.value) })
            }
          />
          <span className="dash-caption">Clear</span>
        </div>
      </div>
    </DashboardSection>
  );
}
