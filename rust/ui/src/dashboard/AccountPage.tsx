import { useEffect, useState } from "react";
import { AccountByokControls } from "./AccountByokControls";
import { CloudContextSection } from "./AccountCloudSections";
import { AccountGatewaySection } from "./AccountGatewaySection";
import { MobileAppSection } from "./CloudViews";
import { InvitesSection } from "./InvitesSection";
import { dashboardInvokeSafe } from "./bridge";
import {
  DashboardDivider,
  DashboardScroll,
  DashboardSection,
  StatusDot,
} from "./components";
import type { AccountSnapshot } from "./typesSystem";

const DEFAULT_ACCOUNT: AccountSnapshot = {
  backend: "cloud",
  backends: [
    {
      id: "cloud",
      title: "Friday Cloud",
      keyHint: "",
      keyPlaceholder: "",
      defaultChatModel: "gemini-3.5-flash",
      defaultFastModel: "gemini-3.5-flash-lite",
      usesOmoSignIn: false,
    },
  ],
  providerReady: false,
  providerSubtitle: "Sign in to use Friday Cloud.",
  geminiKey: "",
  textKey: "",
  baseUrl: "",
  chatModel: "",
  fastModel: "",
  liveModel: "",
  defaultWorkerModel: "",
  defaultMemoryModel: "",
  defaultLiveModel: "",
  signedIn: false,
  waitlisted: false,
  email: null,
  usageText: "Sign in to use Friday Cloud.",
  usingCustomGateway: false,
  customGatewayUrl: "",
  customFirebaseApiKey: "",
  defaultGatewayUrl: "",
  cloudEnabled: false,
  cloudStatusText: "Off.",
  cloudFailure: null,
  relayAutomatic: false,
  testFlightUrl: null,
  invitesLoaded: false,
  invitesLeft: null,
  sentInvites: [],
};

export function AccountPage({
  initialData,
}: {
  readonly initialData?: AccountSnapshot;
} = {}) {
  const [data, setData] = useState<AccountSnapshot>(
    initialData ?? DEFAULT_ACCOUNT,
  );
  const [testing, setTesting] = useState(false);
  const [testStatus, setTestStatus] = useState<{
    readonly ok: boolean;
    readonly text: string;
  } | null>(null);

  const apply = (snap: AccountSnapshot | null) => {
    if (snap) setData(snap);
  };

  useEffect(() => {
    if (!initialData) {
      void dashboardInvokeSafe<AccountSnapshot>("dashboard_account_get").then(
        apply,
      );
    }
  }, [initialData]);

  const updateProvider = (payload: Record<string, unknown>) => {
    setTestStatus(null);
    void dashboardInvokeSafe<AccountSnapshot>(
      "dashboard_account_update_provider",
      { payload },
    ).then(apply);
  };

  const activeBackend =
    data.backends.find((b) => b.id === data.backend) ?? data.backends[0];

  const runTest = () => {
    setTesting(true);
    setTestStatus(null);
    void dashboardInvokeSafe<string>("dashboard_account_test_provider")
      .then((msg) => {
        if (msg) setTestStatus({ ok: true, text: msg });
      })
      .catch((err: unknown) => {
        setTestStatus({
          ok: false,
          text: err instanceof Error ? err.message : String(err),
        });
      })
      .finally(() => setTesting(false));
  };

  return (
    <DashboardScroll>
      <DashboardSection title="Model Provider">
        <div className="dash-row">
          <select
            className="dash-select"
            aria-label="Provider"
            value={data.backend}
            onChange={(e) => updateProvider({ backend: e.target.value })}
          >
            {data.backends.map((b) => (
              <option key={b.id} value={b.id}>
                {b.title}
              </option>
            ))}
          </select>
          <span className="dash-spacer" />
          <button
            type="button"
            className="dash-btn"
            disabled={testing || !data.providerReady}
            onClick={runTest}
          >
            {testing ? "Testing…" : "Test"}
          </button>
        </div>

        <div className="dash-row">
          <StatusDot color={data.providerReady ? "ok" : "warn"} />
          <span className="dash-caption">{data.providerSubtitle}</span>
        </div>

        {testStatus && (
          <span
            className={`dash-caption ${testStatus.ok ? "dash-ok" : "dash-error"}`}
          >
            {testStatus.text}
          </span>
        )}

        <DashboardDivider />

        {data.backend === "cloud" ? (
          <>
            {data.signedIn ? (
              <div className="dash-row">
                <div className="dash-col">
                  <span className="dash-title">{data.email ?? "Signed in"}</span>
                  <span className="dash-caption">{data.usageText}</span>
                </div>
                <span className="dash-spacer" />
                {data.waitlisted && (
                  <>
                    <button
                      type="button"
                      className="dash-btn dash-btn--primary"
                      onClick={() => updateProvider({ backend: "gemini" })}
                    >
                      Use own key
                    </button>
                    <button
                      type="button"
                      className="dash-btn"
                      onClick={() =>
                        void dashboardInvokeSafe<AccountSnapshot>(
                          "dashboard_account_check_access",
                        ).then(apply)
                      }
                    >
                      Check again
                    </button>
                  </>
                )}
                <button
                  type="button"
                  className="dash-btn"
                  onClick={() =>
                    void dashboardInvokeSafe<AccountSnapshot>(
                      "dashboard_account_sign_out",
                    ).then(apply)
                  }
                >
                  Sign Out
                </button>
              </div>
            ) : (
              <div className="dash-row">
                <div className="dash-col">
                  <span className="dash-title">
                    {data.usingCustomGateway
                      ? "Custom Friday Gateway"
                      : "Friday Cloud"}
                  </span>
                  <span className="dash-caption">{data.usageText}</span>
                </div>
                <span className="dash-spacer" />
                <button
                  type="button"
                  className="dash-btn dash-btn--primary"
                  onClick={() =>
                    void dashboardInvokeSafe("dashboard_account_sign_in")
                  }
                >
                  Sign in
                </button>
              </div>
            )}

            <DashboardDivider />
            <AccountGatewaySection data={data} onApply={apply} />
          </>
        ) : (
          <AccountByokControls
            data={data}
            activeBackend={activeBackend}
            onUpdate={updateProvider}
          />
        )}
      </DashboardSection>

      <MobileAppSection
        signedIn={data.signedIn}
        waitlisted={data.waitlisted}
        cloudEnabled={data.cloudEnabled}
        testFlightUrl={data.testFlightUrl}
        onEnableCloud={() =>
          void dashboardInvokeSafe<AccountSnapshot>(
            "dashboard_account_cloud_context",
            { enabled: true },
          ).then(apply)
        }
      />

      {data.signedIn && !data.waitlisted && (
        <>
          <CloudContextSection data={data} onChange={setData} />
          <InvitesSection data={data} onChange={setData} />
        </>
      )}
    </DashboardScroll>
  );
}
