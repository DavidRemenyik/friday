import { useState } from "react";
import { DropIcon } from "../island/DropIcon";
import type { DropProject } from "../state/appState";
import { PROJECT_ICON_TINTS } from "../theme/tokens";

export interface DropProjectIconProps {
  readonly project: DropProject | null;
  readonly size: number;
}

export function DropProjectIcon({ project, size }: DropProjectIconProps) {
  const [imgFailed, setImgFailed] = useState(false);

  if (project?.iconPath && !imgFailed) {
    const src =
      project.iconPath.startsWith("http") ||
      project.iconPath.startsWith("data:") ||
      project.iconPath.startsWith("asset:") ||
      project.iconPath.startsWith("/")
        ? project.iconPath
        : project.iconPath;
    if (
      src.startsWith("http") ||
      src.startsWith("data:") ||
      src.startsWith("asset:")
    ) {
      return (
        <img
          src={src}
          alt=""
          width={size}
          height={size}
          className="drop-project-icon-img"
          style={{ width: size, height: size, borderRadius: size * 0.22 }}
          onError={() => setImgFailed(true)}
        />
      );
    }
  }

  if (project?.emoji) {
    return (
      <span
        className="drop-project-icon-emoji"
        aria-hidden="true"
        style={{
          width: size,
          height: size,
          fontSize: size * 0.82,
          lineHeight: `${size}px`,
        }}
      >
        {project.emoji}
      </span>
    );
  }

  if (project?.letters) {
    const rgb = PROJECT_ICON_TINTS[project.color ?? ""];
    const tint = rgb ? `rgb(${rgb[0]}, ${rgb[1]}, ${rgb[2]})` : "#ffffff";
    const bg = rgb
      ? `rgba(${rgb[0]}, ${rgb[1]}, ${rgb[2]}, 0.14)`
      : "rgba(255, 255, 255, 0.14)";
    return (
      <span
        className="drop-project-icon-letters"
        aria-hidden="true"
        style={{
          width: size,
          height: size,
          fontSize: Math.max(7, size * 0.5),
          color: tint,
          backgroundColor: bg,
          borderRadius: size * 0.25,
        }}
      >
        {project.letters}
      </span>
    );
  }

  return (
    <span
      className="drop-project-icon-folder"
      style={{ width: size, height: size }}
    >
      <DropIcon kind="folder" size={Math.round(size * 0.88)} lineWidth={1.45} />
    </span>
  );
}
