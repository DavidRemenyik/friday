import { useEffect, useState } from "react";
import { AccountPage } from "./AccountPage";
import { AgentSessionsPage } from "./AgentSessionsPage";
import { AppearancePage } from "./AppearancePage";
import { ConnectionsPage } from "./ConnectionsPage";
import { HelpPage } from "./HelpPage";
import { HomePage } from "./HomePage";
import { MemoryPage } from "./MemoryPage";
import { PrivacyPage } from "./PrivacyPage";
import { RemindersPage } from "./RemindersPage";
import { StorePage } from "./StorePage";
import { TimelinePage } from "./TimelinePage";
import { UpdatesPage } from "./UpdatesPage";
import { VoicePage } from "./VoicePage";
import {
  dashboardInvokeSafe,
  emitDashboardReady,
  subscribeDashboardNavigate,
} from "./bridge";
import { DashboardDivider, DashboardIcon, StatusDot } from "./components";
import {
  DASHBOARD_PAGES,
  parseDashboardPageId,
  type DashboardPageId,
} from "./types";
import type { StoreSnapshot, UpdatesSnapshot } from "./typesSystem";

export interface DashboardAppProps {
  readonly initialPage?: DashboardPageId;
  readonly initialAppearance?: "dark" | "light";
  readonly initialAgentsAdded?: boolean;
}

function readQueryPage(): DashboardPageId {
  if (typeof window === "undefined") return "home";
  const params = new URLSearchParams(window.location.search);
  return parseDashboardPageId(params.get("page"));
}

function readQueryAppearance(): "dark" | "light" {
  if (typeof window === "undefined") return "dark";
  const params = new URLSearchParams(window.location.search);
  return params.get("appearance") === "light" ? "light" : "dark";
}

function assertNever(value: never): never {
  throw new Error(`Unhandled dashboard page: ${String(value)}`);
}

export function DashboardApp({
  initialPage,
  initialAppearance,
  initialAgentsAdded = true,
}: DashboardAppProps = {}) {
  const [page, setPage] = useState<DashboardPageId>(
    () => initialPage ?? readQueryPage(),
  );
  const [appearance, setAppearance] = useState<"dark" | "light">(
    () => initialAppearance ?? readQueryAppearance(),
  );
  const [agentsAdded, setAgentsAdded] = useState<boolean>(initialAgentsAdded);
  const [hasUpdate, setHasUpdate] = useState<boolean>(false);

  useEffect(() => {
    const unsub = subscribeDashboardNavigate((target) => {
      setPage(parseDashboardPageId(target));
    });
    return unsub;
  }, []);

  useEffect(() => {
    void dashboardInvokeSafe<StoreSnapshot>("dashboard_store_get").then((snap) => {
      const agents = snap?.addons.find((a) => a.id === "agents");
      if (agents) setAgentsAdded(agents.added);
    });
    void dashboardInvokeSafe<UpdatesSnapshot>("dashboard_updates_get").then(
      (snap) => {
        if (snap) setHasUpdate(snap.hasActionableUpdate);
      },
    );
  }, []);

  useEffect(() => {
    let cancelled = false;
    void emitDashboardReady(page).catch((err: unknown) => {
      if (!cancelled) {
        console.error("emitDashboardReady failed:", err);
      }
    });
    return () => {
      cancelled = true;
    };
  }, [page]);

  const meta = DASHBOARD_PAGES[page];

  const renderNavButton = (id: DashboardPageId) => {
    const selected = page === id;
    return (
      <button
        key={id}
        type="button"
        className={`dash-nav-btn${selected ? " dash-nav-btn--active" : ""}`}
        onClick={() => setPage(id)}
        data-nav={id}
      >
        <DashboardIcon page={id} />
        <span>{DASHBOARD_PAGES[id].title}</span>
        <span className="dash-spacer" />
        {id === "updates" && hasUpdate && <StatusDot color="warn" />}
      </button>
    );
  };

  const renderDetail = () => {
    switch (page) {
      case "home":
        return <HomePage navigate={setPage} />;
      case "voice":
        return <VoicePage />;
      case "appearance":
        return <AppearancePage onAppearanceChange={setAppearance} />;
      case "memory":
        return <MemoryPage />;
      case "timeline":
        return <TimelinePage />;
      case "reminders":
        return <RemindersPage />;
      case "connections":
        return <ConnectionsPage />;
      case "store":
        return <StorePage onAgentsAddonChange={setAgentsAdded} />;
      case "agents":
        return <AgentSessionsPage />;
      case "privacy":
        return <PrivacyPage />;
      case "account":
        return <AccountPage />;
      case "updates":
        return <UpdatesPage onHasUpdateChange={setHasUpdate} />;
      case "help":
        return <HelpPage />;
      default:
        return assertNever(page);
    }
  };

  return (
    <div
      className="dash-root"
      data-appearance={appearance}
      data-dashboard-page={page}
    >
      <aside className="dash-sidebar" aria-label="Dashboard sections">
        {renderNavButton("home")}

        <div className="dash-sidebar-group">Memory</div>
        {renderNavButton("memory")}
        {renderNavButton("timeline")}
        {renderNavButton("reminders")}

        <div className="dash-sidebar-group">Friday</div>
        {renderNavButton("voice")}
        {renderNavButton("appearance")}

        <div className="dash-sidebar-group">Extensions</div>
        {renderNavButton("store")}
        {renderNavButton("connections")}
        {agentsAdded && renderNavButton("agents")}

        <div className="dash-sidebar-group">System</div>
        {renderNavButton("privacy")}
        {renderNavButton("account")}
        {renderNavButton("updates")}
        {renderNavButton("help")}
      </aside>

      <main className="dash-main">
        <header className="dash-header">
          <h1 className="dash-header-title">{meta.title}</h1>
          <p className="dash-header-subtitle">{meta.subtitle}</p>
        </header>
        <DashboardDivider />
        {renderDetail()}
      </main>
    </div>
  );
}
