import { useEffect, useState } from "react";
import { CloudContextConfirmModal, HomeCloudSection } from "./CloudViews";
import { dashboardInvokeSafe } from "./bridge";
import {
  DashboardDivider,
  DashboardScroll,
  DashboardSection,
  StatusDot,
} from "./components";
import type { DashboardPageId, HomeSnapshot } from "./types";

const DEFAULT_HOME: HomeSnapshot = {
  providerReady: false,
  providerTitle: "Friday Cloud",
  providerSubtitle: "Sign in to use Friday Cloud.",
  permissions: [
    { id: "microphone", title: "Microphone", detail: "", state: "granted" },
    { id: "screen", title: "Screen", detail: "", state: "granted" },
    { id: "accessibility", title: "Accessibility", detail: "", state: "granted" },
  ],
  signedIn: false,
  waitlisted: false,
  cloudEnabled: false,
  cloudStatusText: "Sign in to Friday Cloud to sync memory with your iPhone and agents.",
  cloudFailure: null,
  cloudSynced: false,
  testFlightUrl: null,
};

export function HomePage({
  navigate,
  initialData,
}: {
  readonly navigate: (page: DashboardPageId) => void;
  readonly initialData?: HomeSnapshot;
}) {
  const [data, setData] = useState<HomeSnapshot>(initialData ?? DEFAULT_HOME);
  const [confirmingCloud, setConfirmingCloud] = useState(false);

  const reload = () => {
    void dashboardInvokeSafe<HomeSnapshot>("dashboard_home").then((snap) => {
      if (snap) setData(snap);
    });
  };

  useEffect(() => {
    if (!initialData) reload();
  }, [initialData]);

  const enableCloud = () => {
    setConfirmingCloud(false);
    void dashboardInvokeSafe("dashboard_account_cloud_context", {
      enabled: true,
    }).then(() => reload());
  };

  return (
    <DashboardScroll>
      <DashboardSection title="Status">
        <div className="dash-row">
          <StatusDot color={data.providerReady ? "ok" : "warn"} />
          <div className="dash-col">
            <span className="dash-title">{data.providerTitle}</span>
            <span className="dash-caption">{data.providerSubtitle}</span>
          </div>
          <span className="dash-spacer" />
          <button
            type="button"
            className="dash-btn"
            onClick={() => navigate("account")}
          >
            Manage
          </button>
        </div>

        <DashboardDivider />

        <div className="dash-row dash-row--wrap">
          {data.permissions.map((perm) => (
            <span key={perm.id} className="dash-pill">
              <StatusDot color={perm.state === "granted" ? "ok" : "warn"} size={6} />
              <span>{perm.title}</span>
            </span>
          ))}
          <span className="dash-spacer" />
          <button
            type="button"
            className="dash-btn dash-btn--link"
            onClick={() => navigate("privacy")}
          >
            Permissions
          </button>
        </div>
      </DashboardSection>

      <HomeCloudSection
        signedIn={data.signedIn}
        waitlisted={data.waitlisted}
        cloudEnabled={data.cloudEnabled}
        cloudSynced={data.cloudSynced}
        cloudFailure={data.cloudFailure}
        cloudStatusText={data.cloudStatusText}
        testFlightUrl={data.testFlightUrl}
        navigate={navigate}
        onEnableCloud={() => setConfirmingCloud(true)}
      />

      {confirmingCloud && (
        <CloudContextConfirmModal
          onCancel={() => setConfirmingCloud(false)}
          onConfirm={enableCloud}
        />
      )}
    </DashboardScroll>
  );
}
