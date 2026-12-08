import type { DropAction } from "../state/appState";
import { ISLAND_SIZE } from "../theme/tokens";
import { assertNever } from "./layout";

export type DropIconKind =
  | "chat"
  | "dashboard"
  | "newChat"
  | "expand"
  | "sendArrow"
  | "close"
  | "chevronLeft"
  | "chevronRight"
  | "arrowRight"
  | "checkmark"
  | "note"
  | "folder"
  | "envelopeBadge"
  | "checkCircle"
  | "circleDashed"
  | "copy"
  | "stop";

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

// DropIconShape (DropIcons.swift, 16x16 grid) + SF Symbol equivalents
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
      {kind === "chevronLeft" ? (
        <path d="M 10 3.5 L 5.5 8 L 10 12.5" />
      ) : null}
      {kind === "chevronRight" ? (
        <path d="M 6 3.5 L 10.5 8 L 6 12.5" />
      ) : null}
      {kind === "arrowRight" ? (
        <path d="M 3.2 8 L 12.4 8 M 8.7 4.3 L 12.6 8 L 8.7 11.7" />
      ) : null}
      {kind === "checkmark" ? (
        <path d="M 3.3 8.4 L 6.5 11.6 L 12.8 4.4" />
      ) : null}
      {kind === "note" ? (
        <>
          <rect x="2.8" y="2.4" width="10.4" height="11.2" rx="1.8" />
          <path d="M 5.4 6 L 10.6 6 M 5.4 8.6 L 10.6 8.6 M 5.4 11.2 L 8.4 11.2" />
        </>
      ) : null}
      {kind === "folder" ? (
        <path d="M 2.2 4.6 C 2.2 3.7 2.9 3 3.8 3 L 6.4 3 L 7.8 4.6 L 12.2 4.6 C 13.1 4.6 13.8 5.3 13.8 6.2 L 13.8 11.4 C 13.8 12.3 13.1 13 12.2 13 L 3.8 13 C 2.9 13 2.2 12.3 2.2 11.4 Z" />
      ) : null}
      {kind === "envelopeBadge" ? (
        <>
          <rect x="2.2" y="3.8" width="11.6" height="8.4" rx="1.6" />
          <path d="M 2.8 4.8 L 8 8.6 L 13.2 4.8" />
          <circle cx="12.5" cy="3.5" r="1.5" fill="currentColor" stroke="none" />
        </>
      ) : null}
      {kind === "checkCircle" ? (
        <>
          <circle cx="8" cy="8" r="6" fill="currentColor" stroke="none" />
          <path d="M 5.2 8.2 L 7.2 10.2 L 10.9 5.9" stroke="#000000" strokeWidth={2} />
        </>
      ) : null}
      {kind === "circleDashed" ? (
        <circle cx="8" cy="8" r="5.6" strokeDasharray="2.4 2.2" />
      ) : null}
      {kind === "copy" ? (
        <>
          <rect x="5.6" y="5.2" width="7.4" height="8.4" rx="1.4" />
          <path d="M 3.6 10.6 L 3.4 10.6 C 2.9 10.6 2.6 10.2 2.6 9.7 L 2.6 3.5 C 2.6 2.9 3 2.5 3.6 2.5 L 9.2 2.5 C 9.7 2.5 10.1 2.8 10.2 3.3" />
        </>
      ) : null}
      {kind === "stop" ? (
        <rect x="4" y="4" width="8" height="8" rx="1.5" fill="currentColor" stroke="none" />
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
