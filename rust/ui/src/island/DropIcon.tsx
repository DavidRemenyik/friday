import type { DropAction } from "../state/appState";
import { ISLAND_SIZE } from "../theme/tokens";
import { assertNever } from "./layout";

export type DropIconKind =
  | "chat"
  | "dashboard"
  | "newChat"
  | "expand"
  | "sendArrow"
  | "close";

export interface DropIconProps {
  readonly kind: DropIconKind;
  readonly size?: number;
  readonly lineWidth?: number;
  readonly className?: string;
}

export function iconForAction(action: DropAction): DropIconKind {
  switch (action) {
    case "chat":
      return "chat";
    case "dashboard":
      return "dashboard";
    default:
      return assertNever(action);
  }
}

export function labelForAction(action: DropAction): string {
  switch (action) {
    case "chat":
      return "Chat";
    case "dashboard":
      return "Dashboard";
    default:
      return assertNever(action);
  }
}

// DropIconShape (DropIcons.swift, 16x16 coordinate grid)
export function DropIcon({
  kind,
  size = ISLAND_SIZE.hoverIconGlyph,
  lineWidth = 1.5,
  className,
}: DropIconProps) {
  const strokeWidth = (lineWidth * 16) / size;

  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 16 16"
      fill="none"
      stroke="currentColor"
      strokeWidth={strokeWidth}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      className={className}
    >
      {kind === "chat" ? (
        <path d="M 13.4 7.9 C 13.4 4.9 11 2.5 8 2.5 C 5 2.5 2.6 4.9 2.6 7.9 C 2.6 8.9 2.9 9.9 3.4 10.7 L 2.6 13.4 L 5.4 12.6 C 6.2 13.05 7.1 13.3 8 13.3 C 11 13.3 13.4 10.9 13.4 7.9 Z" />
      ) : null}
      {kind === "dashboard" ? (
        <>
          <rect x="2.6" y="2.6" width="4.5" height="4.5" rx="1" />
          <rect x="8.9" y="2.6" width="4.5" height="4.5" rx="1" />
          <rect x="2.6" y="8.9" width="4.5" height="4.5" rx="1" />
          <rect x="8.9" y="8.9" width="4.5" height="4.5" rx="1" />
        </>
      ) : null}
      {kind === "expand" ? (
        <>
          <path d="M 9.6 3.2 L 12.8 3.2 L 12.8 6.4 M 12.8 3.2 L 9.2 6.8" />
          <path d="M 6.4 12.8 L 3.2 12.8 L 3.2 9.6 M 3.2 12.8 L 6.8 9.2" />
        </>
      ) : null}
      {kind === "newChat" ? (
        <path d="M 8 3 L 8 13 M 3 8 L 13 8" />
      ) : null}
      {kind === "sendArrow" ? (
        <path d="M 8 12.4 L 8 3.6 M 4.3 7.1 L 8 3.4 L 11.7 7.1" />
      ) : null}
      {kind === "close" ? (
        <path d="M 4.5 4.5 L 11.5 11.5 M 11.5 4.5 L 4.5 11.5" />
      ) : null}
    </svg>
  );
}

export interface DropTooltipBadgeProps {
  readonly text: string;
}

export function DropTooltipBadge({ text }: DropTooltipBadgeProps) {
  return (
    <span className="island-tooltip" role="tooltip">
      {text}
    </span>
  );
}
