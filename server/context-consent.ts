import { eyes, font } from "./signin";
import type { FirebaseConfig } from "./signin";

const escapeHTML = (text: string) => text.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);

const styles = `@font-face { font-family: "Doto"; src: url("${font}") format("woff2"); font-weight: 100 900; font-display: swap; }
:root { --bg: #050505; --ink: #fff; --dim: rgb(255 255 255 / .6); --line: rgb(255 255 255 / .5); --glow: 0 0 .375rem rgb(230 230 230 / .7); color-scheme: dark; }
*, *::before, *::after { box-sizing: border-box; }
html { font-size: clamp(15px, 1.2037vw, 24px); background: var(--bg); }
body { margin: 0; min-height: 100dvh; display: grid; place-items: center; padding: 2rem 1.2rem; background: var(--bg); color: var(--ink); font: 400 1rem/1.5 "Doto", ui-monospace, SFMono-Regular, Menlo, monospace; text-transform: uppercase; -webkit-font-smoothing: antialiased; }
h1, p { margin: 0; }
button { font: inherit; color: inherit; text-transform: inherit; background: none; border: 0; padding: 0; cursor: pointer; }
:focus-visible { outline: 1px solid var(--ink); outline-offset: .25rem; }
[hidden] { display: none !important; }
main { width: min(29.4rem, 100%); display: grid; justify-items: center; gap: 2.2rem; }
.mark { width: 2.4rem; color: #e6e6e6; filter: drop-shadow(0 0 .3rem rgb(230 230 230 / .6)); }
h1 { font-size: 2.15rem; font-weight: 900; line-height: 1.1; text-align: center; text-shadow: var(--glow); }
.card { width: 100%; display: grid; gap: 1.6rem; padding: 3rem 2.8rem 2.6rem; border: 1px solid var(--line); border-radius: 3.2rem / 2.6rem; }
.note { font-size: .75rem; font-weight: 700; line-height: 1.2; color: var(--dim); text-align: center; }
.note b { color: var(--ink); text-transform: none; }
.primary { display: flex; justify-content: center; align-items: center; gap: .6rem; width: 100%; min-height: 2.2rem; padding: .5rem .8rem; background: var(--ink); color: #000; border-radius: .3rem; font-size: .875rem; font-weight: 900; line-height: 1; }
.primary::before { content: ">"; }
.primary::after { content: "<"; }
.primary:disabled { background: #8a8a8a; cursor: default; }
.ghost { justify-self: center; min-height: 2.2rem; font-size: .875rem; font-weight: 700; }
.ghost::before { content: "> "; color: rgb(255 255 255 / .5); }
fieldset { display: grid; gap: .6rem; margin: 0; padding: 0; border: 0; font-size: .75rem; font-weight: 700; }
label { display: flex; gap: .6rem; align-items: center; cursor: pointer; }
input { accent-color: #fff; }
@media (hover: hover) { .primary:not(:disabled):hover { box-shadow: var(--glow); } .ghost:hover { text-shadow: var(--glow); } }
@media (max-width: 40rem) { .card { padding: 2.6rem 1.4rem 2.4rem; border-radius: 2.4rem; } .primary, .ghost { min-height: 2.95rem; } .note, fieldset { font-size: .87rem; } }`;

export function page(title: string, body: string, status = 200, script = "", nonce = crypto.randomUUID()) {
  return new Response(`<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escapeHTML(title)}</title>
<style nonce="${nonce}">${styles}</style>
</head>
<body>
<main>
<span class="mark">${eyes}</span>
<h1>${escapeHTML(title)}</h1>
<section class="card">${body}</section>
</main>
${script ? `<script nonce="${nonce}" type="module">${script}</script>` : ""}
</body>
</html>`, {
    status,
    headers: {
      "content-type": "text/html; charset=utf-8",
      "cache-control": "no-store",
      "referrer-policy": "no-referrer",
      "cross-origin-opener-policy": "same-origin-allow-popups",
      "x-content-type-options": "nosniff",
      "content-security-policy": `base-uri 'none'; frame-ancestors 'none'; object-src 'none'; form-action 'none'; script-src 'nonce-${nonce}' https://www.gstatic.com https://apis.google.com https://www.google.com https://www.recaptcha.net; style-src 'nonce-${nonce}'`,
    },
  });
}

export function consentPage(firebase: FirebaseConfig, client: string, request: Record<string, string>, deny: string, write: boolean) {
  const data = JSON.stringify({ config: firebase, request, deny }).replaceAll("<", "\\u003c");
  return page("Connect to Friday", `
<p class="note"><b>${escapeHTML(client)}</b> wants to use your Friday context.</p>
<p id="status" class="note" role="status">Waking up…</p>
<button type="button" id="google" class="primary" disabled>Continue with Google</button>
<fieldset id="choice" hidden>
<label><input type="radio" name="access" value="read"${write ? "" : " checked"}> Read only</label>
<label><input type="radio" name="access" value="write"${write ? " checked" : ""}> Read and save memories</label>
</fieldset>
<button type="button" id="allow" class="primary" hidden>Allow</button>
<button type="button" id="deny" class="ghost">Deny</button>`, 200, `
const { config, request, deny } = ${data};
const $ = (selector) => document.querySelector(selector);
const [status, google, choice, allow, refuse] = ["#status", "#google", "#choice", "#allow", "#deny"].map($);
refuse.onclick = () => location.assign(deny);
const begin = async () => {
  const { initializeApp } = await import("https://www.gstatic.com/firebasejs/13.4.0/firebase-app.js");
  const sdk = await import("https://www.gstatic.com/firebasejs/13.4.0/firebase-auth.js");
  const auth = sdk.getAuth(initializeApp(config));
  await sdk.setPersistence(auth, sdk.browserLocalPersistence);
  await auth.authStateReady();
  const ready = (user) => {
    status.textContent = "Signed in as " + (user.email ?? "you") + ".";
    google.hidden = true;
    choice.hidden = allow.hidden = false;
    allow.onclick = async () => {
      allow.disabled = true;
      try {
        const reply = await fetch("/oauth/authorize", {
          method: "POST",
          headers: { authorization: "Bearer " + await user.getIdToken(), "content-type": "application/json" },
          body: JSON.stringify({ ...request, write: $("input[name=access]:checked").value === "write" }),
          signal: AbortSignal.timeout(15000),
        });
        const body = await reply.json().catch(() => ({}));
        if (!reply.ok) throw new Error(body.error?.message ?? "");
        location.assign(body.redirect);
      } catch (error) {
        status.textContent = error.message || "Couldn’t connect. Try again.";
        allow.disabled = false;
      }
    };
  };
  if (auth.currentUser) return ready(auth.currentUser);
  status.textContent = "Sign in with the account you use in Friday.";
  google.disabled = false;
  google.onclick = async () => {
    google.disabled = true;
    try {
      ready((await sdk.signInWithPopup(auth, new sdk.GoogleAuthProvider())).user);
    } catch {
      status.textContent = "Google sign-in didn’t finish. Try again.";
      google.disabled = false;
    }
  };
};
begin().catch(() => { status.textContent = "Couldn’t load Friday sign-in. Reload to try again."; });`);
}
