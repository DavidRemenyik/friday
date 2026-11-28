import { googleHeaders } from "./quota";

export const site = "https://friday.vastveit.dev";
export const sender = process.env.EMAIL_FROM ?? "Friday <friday@vastveit.dev>";

export type Mail = { readonly subject: string; readonly html: string; readonly text: string };

const escape = (value: string) => value.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const type = "font-family:Doto,ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;text-transform:uppercase";

function mail(input: {
  subject: string; preview: string; title: string; lines: string[];
  button: { label: string; href: string }; after: string[];
}): Mail {
  const paragraph = (text: string, size: number, color: string) =>
    `<p style="margin:0 0 14px;${type};font-size:${size}px;line-height:1.55;letter-spacing:.03em;color:${color};text-align:center">${escape(text)}</p>`;
  const href = escape(input.button.href);
  const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="dark">
<meta name="supported-color-schemes" content="dark">
<title>${escape(input.subject)}</title>
<style>@font-face{font-family:Doto;src:url(${site}/fonts/Doto-latin.woff2) format("woff2");font-weight:100 900}</style>
</head>
<body style="margin:0;padding:0;background:#050505">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">${escape(input.preview)}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#050505">
<tr><td align="center" style="padding:48px 16px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:480px">
<tr><td align="center" style="padding-bottom:26px"><img src="${site}/media/mail-icon.png" width="48" height="48" alt="Friday" style="display:block;border:0;border-radius:11px"></td></tr>
<tr><td align="center" style="padding-bottom:28px;${type};font-size:30px;font-weight:900;line-height:1.1;letter-spacing:.05em;color:#ffffff">${escape(input.title)}</td></tr>
<tr><td style="border:1px solid #808080;border-radius:40px;padding:40px 32px 30px">
${input.lines.map((line) => paragraph(line, 13, "#b3b3b3")).join("\n")}
<table role="presentation" cellpadding="0" cellspacing="0" align="center" style="margin:22px auto 26px">
<tr><td style="background:#ffffff;border-radius:5px"><a href="${href}" style="display:inline-block;padding:15px 26px;${type};font-size:14px;font-weight:900;letter-spacing:.06em;color:#000000;text-decoration:none">&gt;&nbsp; ${escape(input.button.label)} &nbsp;&lt;</a></td></tr>
</table>
${input.after.map((line) => paragraph(line, 11, "#8c8c8c")).join("\n")}
<p style="margin:6px 0 0;font-family:ui-monospace,Menlo,Consolas,monospace;font-size:10px;line-height:1.5;color:#666666;text-align:center;word-break:break-all"><a href="${href}" style="color:#666666">${href}</a></p>
</td></tr>
<tr><td align="center" style="padding-top:24px;${type};font-size:11px;letter-spacing:.05em"><a href="${site}" style="color:#999999;text-decoration:none">friday.vastveit.dev</a></td></tr>
</table>
</td></tr>
</table>
</body>
</html>`;
  const text = [input.title, "", ...input.lines, "", `${input.button.label}: ${input.button.href}`, "", ...input.after, "", site].join("\n");
  return { subject: input.subject, html, text };
}

export const signInMail = (email: string, link: string) => mail({
  subject: "Sign in to Friday",
  preview: "Your Friday sign-in link.",
  title: "Sign in to Friday",
  lines: [`Tap below to sign in as ${email}.`],
  button: { label: "Sign in", href: link },
  after: ["The link works once. Open it on the Mac where you asked for it.", "Didn't ask for this? Ignore this email."],
});

export const inviteMail = (email: string, inviter?: string) => mail({
  subject: inviter ? `${inviter} invited you to Friday` : "You're in: Friday Cloud is ready",
  preview: inviter ? `${inviter} invited you to Friday Cloud.` : "Friday Cloud is on for your account.",
  title: "You're in",
  lines: [
    inviter ? `${inviter} invited you to Friday. Friday Cloud is on for ${email}.` : `Friday Cloud is on for ${email}.`,
    "Download Friday, open it and choose Sign in with this address. Setup takes a minute.",
  ],
  button: { label: "Get Friday", href: `${site}/contact/` },
  after: [inviter ? `Reply to this email to reach ${inviter}.` : "Questions? Reply to this email."],
});

export async function signInLink(project: string, email: string, continueUrl: string) {
  const reply = await fetch(`https://identitytoolkit.googleapis.com/v1/projects/${project}/accounts:sendOobCode`, {
    method: "POST",
    headers: { ...await googleHeaders(), "x-goog-user-project": project },
    signal: AbortSignal.timeout(10_000),
    body: JSON.stringify({ requestType: "EMAIL_SIGNIN", email, continueUrl, canHandleCodeInApp: true, returnOobLink: true }),
  });
  const body: unknown = await reply.json().catch(() => null);
  const link = typeof body === "object" && body !== null && "oobLink" in body ? body.oobLink : null;
  if (!reply.ok || typeof link !== "string") throw new Error(`Sign-in link failed (${reply.status})`);
  return link;
}

export async function sendMail(apiKey: string, to: string, message: Mail, replyTo?: string) {
  const reply = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { authorization: `Bearer ${apiKey}`, "content-type": "application/json" },
    signal: AbortSignal.timeout(10_000),
    body: JSON.stringify({ from: sender, to: [to], subject: message.subject, html: message.html, text: message.text,
      ...replyTo ? { reply_to: replyTo } : {} }),
  });
  if (!reply.ok) throw new Error(`Resend failed (${reply.status}): ${(await reply.text()).slice(0, 200)}`);
}
