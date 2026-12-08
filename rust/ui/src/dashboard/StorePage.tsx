import { useEffect, useState } from "react";
import { dashboardInvokeSafe, openExternalUrl } from "./bridge";
import {
  DashboardDivider,
  DashboardScroll,
  DashboardSection,
  StatusDot,
  ToggleSwitch,
} from "./components";
import { StoreConfirmModal } from "./StoreConfirmModal";
import { DEFAULT_STORE, FRIDAY_CHAT_ID, resolveStoreAction } from "./storeLogic";
import type { PluginListing, StoreSnapshot } from "./typesSystem";

export function StorePage({
  onAgentsAddonChange,
  initialData,
}: {
  readonly onAgentsAddonChange?: (added: boolean) => void;
  readonly initialData?: StoreSnapshot;
} = {}) {
  const [data, setData] = useState<StoreSnapshot>(initialData ?? DEFAULT_STORE);
  const [busyIds, setBusyIds] = useState<readonly string[]>([]);
  const [confirming, setConfirming] = useState<PluginListing | null>(null);
  const [actionError, setActionError] = useState<string | null>(null);

  const apply = (snap: StoreSnapshot | null) => {
    if (!snap) return;
    setData(snap);
    const agents = snap.addons.find((a) => a.id === "agents");
    if (agents) onAgentsAddonChange?.(agents.added);
  };

  useEffect(() => {
    if (!initialData) {
      void dashboardInvokeSafe<StoreSnapshot>("dashboard_store_get").then(apply);
      void dashboardInvokeSafe<StoreSnapshot>("dashboard_store_refresh").then(
        apply,
      );
    }
  }, [initialData]);

  const installListing = (listing: PluginListing) => {
    setConfirming(null);
    setActionError(null);
    setBusyIds((prev) => [...prev, listing.id]);
    void dashboardInvokeSafe<StoreSnapshot>("dashboard_store_install", {
      listing,
    })
      .then(apply)
      .catch((err: unknown) => {
        setActionError(err instanceof Error ? err.message : String(err));
      })
      .finally(() => {
        setBusyIds((prev) => prev.filter((id) => id !== listing.id));
      });
  };

  const fridayChatListing = data.store.find((l) => l.id === FRIDAY_CHAT_ID);
  const communityStore = data.store.filter((l) => l.id !== FRIDAY_CHAT_ID);
  const fridayChatVersion = data.appVersions[FRIDAY_CHAT_ID];
  const fridayChatProblem = data.problems[FRIDAY_CHAT_ID];
  const fridayChatBusy = busyIds.includes(FRIDAY_CHAT_ID);
  const fridayChatAction = fridayChatListing
    ? resolveStoreAction(
        fridayChatListing,
        data.installed,
        data.appVersions,
        data.targetPlatform,
      )
    : { label: fridayChatVersion ? "Open" : "Install", disabled: !fridayChatVersion };
  const fridayChatDot = fridayChatProblem
    ? "error"
    : fridayChatVersion
      ? "ok"
      : "muted";

  return (
    <DashboardScroll>
      {actionError && (
        <DashboardSection>
          <div className="dash-row">
            <StatusDot color="error" />
            <span className="dash-error">{actionError}</span>
            <span className="dash-spacer" />
            <button
              type="button"
              className="dash-btn"
              onClick={() => setActionError(null)}
            >
              Dismiss
            </button>
          </div>
        </DashboardSection>
      )}

      <DashboardSection title="Built in">
        {data.addons.map((addon, idx) => (
          <div key={addon.id} className="dash-col dash-col--gap-sm">
            {idx > 0 && <DashboardDivider />}
            <div className="dash-row">
              <StatusDot color={addon.added ? "ok" : "muted"} />
              <div className="dash-col" style={{ flex: 1 }}>
                <span className="dash-title">{addon.name}</span>
                <span className="dash-caption">{addon.summary}</span>
              </div>
              <button
                type="button"
                className="dash-btn"
                onClick={() =>
                  void dashboardInvokeSafe<StoreSnapshot>(
                    "dashboard_store_toggle_addon",
                    { id: addon.id, added: !addon.added },
                  ).then(apply)
                }
              >
                {addon.added ? "Remove" : "Add"}
              </button>
            </div>
          </div>
        ))}
        <DashboardDivider />
        <div className="dash-row" data-builtin="friday-chat">
          <StatusDot color={fridayChatDot} />
          <div className="dash-col" style={{ flex: 1 }}>
            <div className="dash-row">
              <span className="dash-title">Friday Chat</span>
              {(fridayChatVersion ?? fridayChatListing?.version) && (
                <span className="dash-caption">
                  {fridayChatVersion ?? fridayChatListing?.version}
                </span>
              )}
            </div>
            <span className={`dash-caption${fridayChatProblem ? " dash-error" : ""}`}>
              {fridayChatProblem ??
                fridayChatListing?.summary ??
                "Friday's coding agent app: Casual and Complex agents that take the jobs Friday hands off."}
            </span>
          </div>
          <button
            type="button"
            className="dash-btn"
            disabled={fridayChatBusy || fridayChatAction.disabled}
            onClick={() => {
              if (!fridayChatListing) return;
              if (fridayChatAction.label === "Open") {
                void dashboardInvokeSafe("dashboard_store_open_app", {
                  listing: fridayChatListing,
                });
              } else {
                installListing(fridayChatListing);
              }
            }}
          >
            {fridayChatBusy ? "Working…" : fridayChatAction.label}
          </button>
        </div>
      </DashboardSection>

      <DashboardSection title="Installed">
        {data.installed.length === 0 ? (
          <span className="dash-caption">
            No extensions yet. Install one from the community list below.
          </span>
        ) : (
          data.installed.map((item, idx) => {
            const problem = data.problems[item.listing.id];
            const dotColor = problem ? "error" : item.enabled ? "ok" : "muted";
            return (
              <div key={item.listing.id} className="dash-col dash-col--gap-sm">
                {idx > 0 && <DashboardDivider />}
                <div className="dash-row">
                  <StatusDot color={dotColor} />
                  <div className="dash-col" style={{ flex: 1 }}>
                    <div className="dash-row">
                      <span className="dash-title">{item.listing.name}</span>
                      <span className="dash-caption">{item.listing.version}</span>
                    </div>
                    <span className={`dash-caption${problem ? " dash-error" : ""}`}>
                      {problem ?? item.listing.summary}
                    </span>
                  </div>
                  <ToggleSwitch
                    checked={item.enabled}
                    ariaLabel={`Enable ${item.listing.name}`}
                    onChange={(v) =>
                      void dashboardInvokeSafe<StoreSnapshot>(
                        "dashboard_store_set_enabled",
                        { id: item.listing.id, enabled: v },
                      ).then(apply)
                    }
                  />
                  <button
                    type="button"
                    className="dash-btn dash-btn--danger"
                    onClick={() =>
                      void dashboardInvokeSafe<StoreSnapshot>(
                        "dashboard_store_uninstall",
                        { id: item.listing.id },
                      ).then(apply)
                    }
                  >
                    Remove
                  </button>
                </div>
              </div>
            );
          })
        )}
      </DashboardSection>

      <DashboardSection
        title="Community"
        header={
          <div className="dash-row" style={{ width: "100%" }}>
            <span>Community</span>
            <span className="dash-spacer" />
            <button
              type="button"
              className="dash-btn"
              onClick={() =>
                void dashboardInvokeSafe<StoreSnapshot>(
                  "dashboard_store_refresh",
                ).then(apply)
              }
            >
              Refresh
            </button>
          </div>
        }
      >
        {data.storeProblem ? (
          <span className="dash-error">{data.storeProblem}</span>
        ) : data.store.length === 0 ? (
          <span className="dash-caption">Loading the reviewed extensions…</span>
        ) : null}

        {communityStore.map((listing, idx) => {
          const isBusy = busyIds.includes(listing.id);
          const action = resolveStoreAction(
            listing,
            data.installed,
            data.appVersions,
            data.targetPlatform,
          );
          const current = data.installed.find((i) => i.listing.id === listing.id);
          const problem = !current ? data.problems[listing.id] : undefined;
          return (
            <div key={listing.id} className="dash-col dash-col--gap-sm">
              {idx > 0 && <DashboardDivider />}
              <div className="dash-row">
                <div className="dash-col" style={{ flex: 1 }}>
                  <div className="dash-row">
                    <span className="dash-title">{listing.name}</span>
                    <span className="dash-caption">by {listing.author}</span>
                  </div>
                  <span className={`dash-caption${problem ? " dash-error" : ""}`}>
                    {problem ?? listing.summary}
                  </span>
                </div>
                <button
                  type="button"
                  className="dash-btn"
                  disabled={isBusy || action.disabled}
                  onClick={() => {
                    if (action.label === "Open") {
                      void dashboardInvokeSafe("dashboard_store_open_app", {
                        listing,
                      });
                    } else if (listing.app) {
                      installListing(listing);
                    } else {
                      setConfirming(listing);
                    }
                  }}
                >
                  {isBusy ? "Working…" : action.label}
                </button>
              </div>
            </div>
          );
        })}

        <DashboardDivider />
        <button
          type="button"
          className="dash-btn dash-btn--link"
          style={{ alignSelf: "flex-start" }}
          onClick={() =>
            void openExternalUrl("https://github.com/kristianvast/friday-extensions")
          }
        >
          Share your own extension on GitHub
        </button>
      </DashboardSection>

      {confirming && (
        <StoreConfirmModal
          listing={confirming}
          onCancel={() => setConfirming(null)}
          onInstall={() => installListing(confirming)}
        />
      )}
    </DashboardScroll>
  );
}
