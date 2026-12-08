import { useState } from "react";
import { dashboardInvokeSafe } from "./bridge";
import { DashboardDivider, DashboardSection, StatusDot } from "./components";
import type { AccountSnapshot } from "./typesSystem";

export function InvitesSection({
  data,
  onChange,
}: {
  readonly data: AccountSnapshot;
  readonly onChange: (snap: AccountSnapshot) => void;
}) {
  const [address, setAddress] = useState("");
  const [sending, setSending] = useState(false);
  const [result, setResult] = useState<{
    readonly text: string;
    readonly ok: boolean;
  } | null>(null);

  const summary = !data.invitesLoaded
    ? "Loading…"
    : data.invitesLeft === null
      ? "Unlimited invites"
      : data.invitesLeft === 1
        ? "1 invite left"
        : `${data.invitesLeft} invites left`;

  const canSend =
    data.invitesLoaded &&
    data.invitesLeft !== 0 &&
    !sending &&
    address.includes("@");

  const send = () => {
    if (!canSend) return;
    const invitee = address.trim();
    setSending(true);
    setResult(null);
    void dashboardInvokeSafe<AccountSnapshot>("dashboard_account_send_invite", {
      email: invitee,
    })
      .then((snap) => {
        if (snap) onChange(snap);
        setResult({ text: `Invite sent to ${invitee}`, ok: true });
        setAddress("");
      })
      .catch((err: unknown) => {
        setResult({
          text: err instanceof Error ? err.message : String(err),
          ok: false,
        });
      })
      .finally(() => setSending(false));
  };

  return (
    <DashboardSection title="Invites">
      <span className="dash-caption">{summary}</span>
      <div className="dash-row">
        <input
          type="email"
          className="dash-input"
          style={{ flex: 1 }}
          placeholder="Email address"
          value={address}
          onChange={(e) => setAddress(e.target.value)}
        />
        <button
          type="button"
          className="dash-btn dash-btn--primary"
          disabled={!canSend}
          onClick={send}
        >
          {sending ? "Sending…" : "Send Invite"}
        </button>
      </div>
      {result && (
        <span className={`dash-caption ${result.ok ? "dash-ok" : "dash-error"}`}>
          {result.text}
        </span>
      )}
      {data.sentInvites.length > 0 && (
        <>
          <DashboardDivider />
          {data.sentInvites.map((invite) => (
            <div key={invite.email} className="dash-row">
              <span>{invite.email}</span>
              <span className="dash-spacer" />
              <StatusDot color={invite.joined ? "ok" : "muted"} />
              <span className="dash-caption">
                {invite.joined ? "Joined" : "Invited"}
              </span>
            </div>
          ))}
        </>
      )}
    </DashboardSection>
  );
}
