import { useEffect, useState } from "react";
import { DropIcon } from "../island/DropIcon";
import {
  abbreviatePath,
  projectMatches,
  type Appearance,
  type DropProject,
  type GlassPreferences,
} from "../state/appState";
import { ISLAND_COLORS } from "../theme/tokens";
import { DropProjectIcon } from "./DropProjectIcon";
import { resolveDropGlassSurface } from "./glassStyle";

export interface DropProjectPickerProps {
  readonly projects: readonly DropProject[];
  readonly selectedPath: string | null;
  readonly query: string;
  readonly columnWidth: number;
  readonly maxHeight: number;
  readonly glass: GlassPreferences;
  readonly appearance: Appearance;
  readonly onPick: (path: string) => void;
  readonly onCreate: (name: string) => void;
  readonly onLayoutChange: () => void;
}

export function DropProjectPicker({
  projects,
  selectedPath,
  query,
  columnWidth,
  maxHeight,
  glass,
  appearance,
  onPick,
  onCreate,
  onLayoutChange,
}: DropProjectPickerProps) {
  const [hoveredId, setHoveredId] = useState<string | null>(null);
  const surface = resolveDropGlassSurface(glass, appearance);
  const isDark = appearance === "dark";
  const trimmedQuery = query.trim();
  const matches = projectMatches(projects, query);
  const canCreate =
    trimmedQuery.length > 0 &&
    !matches.some(
      (project) => project.title.toLowerCase() === trimmedQuery.toLowerCase(),
    );

  useEffect(() => {
    onLayoutChange();
  }, [matches.length, canCreate, columnWidth, maxHeight, onLayoutChange]);

  const litBg = isDark
    ? "rgba(255, 255, 255, 0.10)"
    : "rgba(18, 18, 20, 0.10)";

  return (
    <div
      data-hit-rect="true"
      className={
        surface.useBlur
          ? `drop-project-picker drop-bubble--glass drop-bubble--${appearance}`
          : `drop-project-picker drop-bubble--${appearance}`
      }
      style={{
        width: columnWidth,
        maxHeight,
        backgroundColor: surface.backgroundColor,
        borderColor: surface.borderColor,
        color: surface.textColor,
      }}
      role="listbox"
      aria-label="Projects"
    >
      <div className="drop-picker-scroll" style={{ maxHeight }}>
        <div className="drop-picker-list">
          {matches.map((project, index) => {
            const lit =
              hoveredId === project.path || (hoveredId === null && index === 0);
            const active = project.path === selectedPath;
            return (
              <button
                key={project.path}
                type="button"
                role="option"
                aria-selected={active}
                className="drop-picker-row"
                style={{
                  backgroundColor: lit ? litBg : "transparent",
                  color: surface.textColor,
                }}
                onPointerEnter={() => setHoveredId(project.path)}
                onPointerLeave={() => {
                  if (hoveredId === project.path) setHoveredId(null);
                }}
                onClick={() => onPick(project.path)}
              >
                <span className="drop-picker-icon">
                  <DropProjectIcon project={project} size={18} />
                </span>
                <span className="drop-picker-copy">
                  <span className="drop-picker-title">{project.title}</span>
                  <span className="drop-picker-path">
                    {abbreviatePath(project.path)}
                  </span>
                </span>
                {active ? (
                  <span
                    className="drop-picker-check"
                    style={{ color: ISLAND_COLORS.accentSystem }}
                  >
                    <DropIcon kind="checkmark" size={11} lineWidth={2.2} />
                  </span>
                ) : null}
              </button>
            );
          })}

          {canCreate ? (
            <button
              type="button"
              role="option"
              aria-selected={false}
              className="drop-picker-row"
              style={{
                backgroundColor:
                  hoveredId === "__new__" ||
                  (hoveredId === null && matches.length === 0)
                    ? litBg
                    : "transparent",
                color: surface.textColor,
              }}
              onPointerEnter={() => setHoveredId("__new__")}
              onPointerLeave={() => {
                if (hoveredId === "__new__") setHoveredId(null);
              }}
              onClick={() => onCreate(trimmedQuery)}
            >
              <span className="drop-picker-icon">
                <DropIcon kind="newChat" size={13} lineWidth={1.8} />
              </span>
              <span className="drop-picker-title">
                New project “{trimmedQuery}”
              </span>
            </button>
          ) : matches.length === 0 ? (
            <div className="drop-picker-empty">
              Type a name to start a new project
            </div>
          ) : null}
        </div>
      </div>
    </div>
  );
}
