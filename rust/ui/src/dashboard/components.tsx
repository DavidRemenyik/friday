import { useState, type ReactNode } from "react";
import type { DashboardPageId } from "./types";

export type StatusColor = "ok" | "warn" | "error" | "muted" | "accent";

const STATUS_VAR: Readonly<Record<StatusColor, string>> = {
  ok: "var(--dash-status-ok)",
  warn: "var(--dash-status-warn)",
  error: "var(--dash-status-error)",
  muted: "var(--dash-status-muted)",
  accent: "var(--dash-accent)",
};

export function StatusDot({
  color,
  size = 8,
}: {
  readonly color: StatusColor;
  readonly size?: number;
}) {
  return (
    <span
      className="dash-dot"
      style={{ color: STATUS_VAR[color], width: size, height: size }}
    />
  );
}

export function DashboardScroll({ children }: { readonly children: ReactNode }) {
  return <div className="dash-scroll">{children}</div>;
}

export function DashboardDivider() {
  return <div className="dash-divider" />;
}

export function DashboardSection({
  title,
  header,
  collapseKey,
  children,
}: {
  readonly title?: string;
  readonly header?: ReactNode;
  readonly collapseKey?: string;
  readonly children: ReactNode;
}) {
  const [collapsed, setCollapsed] = useState<boolean>(() => {
    if (!collapseKey || typeof window === "undefined") return false;
    return window.localStorage.getItem(collapseKey) === "1";
  });

  const toggle = () => {
    const next = !collapsed;
    setCollapsed(next);
    if (collapseKey && typeof window !== "undefined") {
      window.localStorage.setItem(collapseKey, next ? "1" : "0");
    }
  };

  return (
    <section className="dash-section" data-section={title ?? ""}>
      {(title || header) && (
        <div className="dash-section-header">
          {collapseKey && (
            <button
              type="button"
              className="dash-collapse-btn"
              onClick={toggle}
              aria-label={collapsed ? "Expand section" : "Collapse section"}
            >
              {collapsed ? "▸" : "▾"}
            </button>
          )}
          {header ?? <span>{title}</span>}
        </div>
      )}
      {!collapsed && <div className="dash-card">{children}</div>}
    </section>
  );
}

export function KeyCap({ label }: { readonly label: string }) {
  return <span className="dash-keycap">{label}</span>;
}

export function ToggleSwitch({
  checked,
  disabled = false,
  ariaLabel,
  onChange,
}: {
  readonly checked: boolean;
  readonly disabled?: boolean;
  readonly ariaLabel: string;
  readonly onChange: (next: boolean) => void;
}) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      aria-label={ariaLabel}
      disabled={disabled}
      className={`dash-switch${checked ? " dash-switch--on" : ""}`}
      onClick={() => onChange(!checked)}
    >
      <span className="dash-switch-thumb" />
    </button>
  );
}

const PAGE_ICONS: Readonly<Record<DashboardPageId, string>> = {
  home: "M3 10.5L10 4l7 6.5V17a1 1 0 0 1-1 1h-4v-5H8v5H4a1 1 0 0 1-1-1z",
  voice: "M4 10v0M7 7v6M10 4v12M13 7v6M16 10v0",
  appearance: "M12 3a7 7 0 1 0 0 14h1a2 2 0 0 0 0-4h-1a1 1 0 0 1 0-2h3a4 4 0 0 0 0-8z",
  memory: "M10 3a5 5 0 0 0-5 5c0 2 1 3.5 2 4.5V16h6v-3.5c1-1 2-2.5 2-4.5a5 5 0 0 0-5-5z",
  timeline: "M10 5v5l3.5 2M17 10a7 7 0 1 1-7-7",
  reminders: "M10 3a5 5 0 0 0-5 5v3l-1.5 2h13L15 11V8a5 5 0 0 0-5-5zm-2 12a2 2 0 0 0 4 0",
  connections: "M5 6a2 2 0 1 0 0-4 2 2 0 0 0 0 4zm10 0a2 2 0 1 0 0-4 2 2 0 0 0 0 4zM10 18a2 2 0 1 0 0-4 2 2 0 0 0 0 4zM6.5 5.5L9 14M13.5 5.5L11 14",
  store: "M4 4h5v5H4zm7 0h5v5h-5zM4 11h5v5H4zm7 0h5v5h-5z",
  agents: "M4 6l4 4-4 4M10 14h6",
  privacy: "M10 3l6 2.5V10c0 3.8-2.6 6.4-6 7.5-3.4-1.1-6-3.7-6-7.5V5.5z",
  account: "M10 10a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7zm-6 7a6 6 0 0 1 12 0",
  updates: "M16 10a6 6 0 1 1-1.5-4M16 4v3.5h-3.5",
  help: "M10 17a7 7 0 1 0 0-14 7 7 0 0 0 0 14zm-1.5-9.5a2 2 0 1 1 2.8 1.8c-.8.4-1.3.9-1.3 1.7m0 2.5h.01",
};

export function DashboardIcon({ page }: { readonly page: DashboardPageId }) {
  return (
    <span className="dash-nav-icon" aria-hidden="true">
      <svg width="16" height="16" viewBox="0 0 20 20" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round">
        <path d={PAGE_ICONS[page]} />
      </svg>
    </span>
  );
}
