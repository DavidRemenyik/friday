export type FirebaseConfig = {
  readonly apiKey: string;
  readonly authDomain: string;
  readonly projectId: string;
};

export const download = "https://friday.vastveit.dev/download/Friday.dmg";

export function signInPage(config: FirebaseConfig) {
  const nonce = crypto.randomUUID();
  const settings = JSON.stringify(config).replaceAll("<", "\\u003c");
  return new Response(`<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Sign in to Friday</title>
<style nonce="${nonce}">
:root { color-scheme: light dark; font: 100% system-ui, sans-serif; }
body { max-width: 25rem; margin: 12vh auto 0; padding: 0 1.25rem; }
form:not([hidden]), #signed:not([hidden]) { display: grid; gap: .5rem; margin-block: 1.5rem; }
button, input, a.button { font: inherit; padding: .55rem; min-height: 2.75rem; box-sizing: border-box; }
a.button { display: grid; place-items: center; border-radius: .4rem; background: CanvasText; color: Canvas; text-decoration: none; font-weight: 600; }
#google { width: 100%; }
</style>
</head>
<body>
<main>
<h1>Sign in to Friday</h1>
<p id="status" role="status">Loading sign-in…</p>
<button type="button" id="google" disabled>Continue with Google</button>
<form id="form">
<label for="email">Or use your email address</label>
<input id="email" type="email" autocomplete="email" required>
<button id="email-submit" disabled>Email me a sign-in link</button>
</form>
<div id="signed" hidden>
<p id="access"></p>
<button type="button" id="open" hidden>Open Friday</button>
<a class="button" id="download" href="${download}" hidden>Download Friday for Mac</a>
<button type="button" id="signout">Sign out</button>
</div>
</main>
<script nonce="${nonce}" type="module">
const config = ${settings};
const $ = (selector) => document.querySelector(selector);
const [status, google, form, email, submit, signed, access, open, getApp, out] =
  ["#status", "#google", "#form", "#email", "#email-submit", "#signed", "#access", "#open", "#download", "#signout"].map($);
const query = new URLSearchParams(location.search);
const state = query.get("state") ?? "";
const fromApp = /^[a-f0-9]{64}$/.test(state);
const emailSlot = "friday.email";
const here = "/signin" + (fromApp ? "?" + new URLSearchParams({ state }) : "");
const begin = async () => {
  if (!config.apiKey || !config.authDomain || !config.projectId) {
    status.textContent = "Friday sign-in is not configured.";
    return;
  }
  if (state && !fromApp) {
    status.textContent = "Start sign-in from the Friday app.";
    return;
  }
  const { initializeApp } = await import("https://www.gstatic.com/firebasejs/13.4.0/firebase-app.js");
  const sdk = await import("https://www.gstatic.com/firebasejs/13.4.0/firebase-auth.js");
  const auth = sdk.getAuth(initializeApp(config));
  await sdk.setPersistence(auth, sdk.browserLocalPersistence);
  await auth.authStateReady();
  const complete = sdk.isSignInWithEmailLink(auth, location.href);
  const showSigned = () => {
    google.hidden = form.hidden = true;
    signed.hidden = false;
  };
  const handoff = (user) => {
    const callback = new URL("friday://auth");
    callback.searchParams.set("refresh_token", user.refreshToken);
    callback.searchParams.set("email", user.email ?? "");
    callback.searchParams.set("state", state);
    status.textContent = "Signed in. If Friday didn’t open, use the button below.";
    open.textContent = "Open Friday";
    open.onclick = () => location.assign(callback.href);
    location.assign(callback.href);
  };
  const welcome = async (user) => {
    status.textContent = "Signed in as " + (user.email ?? "you") + ".";
    getApp.hidden = false;
    access.textContent = "Checking Friday Cloud access…";
    try {
      const reply = await fetch("/v1/access", {
        method: "POST",
        headers: { authorization: "Bearer " + await user.getIdToken() },
        signal: AbortSignal.timeout(15000),
      });
      const body = await reply.json();
      if (!reply.ok) throw new Error();
      access.textContent = body.access === "approved"
        ? "You have Friday Cloud. Install Friday, open it and choose Sign in."
        : "You’re on the Friday Cloud list. We’ll email you when you’re in. Until then Friday runs on your own Google Cloud project.";
    } catch {
      access.textContent = "Couldn’t check Friday Cloud access. Reload to try again.";
    }
  };
  const finish = async (user) => {
    showSigned();
    if (fromApp) handoff(user);
    else await welcome(user);
  };
  const busy = (value) => {
    google.disabled = value;
    submit.disabled = value;
  };
  out.onclick = async () => {
    await sdk.signOut(auth);
    location.replace(here);
  };
  if (auth.currentUser && !complete) {
    showSigned();
    if (fromApp) {
      status.textContent = "Signed in as " + (auth.currentUser.email ?? "you") + ".";
      open.textContent = "Continue as " + (auth.currentUser.email ?? "this account");
      open.hidden = false;
      open.onclick = () => handoff(auth.currentUser);
    } else {
      await welcome(auth.currentUser);
    }
    return;
  }
  open.hidden = !fromApp;
  google.hidden = complete;
  google.onclick = async () => {
    busy(true);
    try {
      await finish((await sdk.signInWithPopup(auth, new sdk.GoogleAuthProvider())).user);
    } catch {
      status.textContent = "Google sign-in didn’t finish. Try again.";
    } finally { busy(false); }
  };
  form.onsubmit = async (event) => {
    event.preventDefault();
    busy(true);
    try {
      if (complete) {
        const credential = await sdk.signInWithEmailLink(auth, email.value, location.href);
        try { localStorage.removeItem(emailSlot); } catch {}
        history.replaceState(null, "", here);
        await finish(credential.user);
      } else {
        await sdk.sendSignInLinkToEmail(auth, email.value, { url: new URL(here, location.origin).href, handleCodeInApp: true });
        try { localStorage.setItem(emailSlot, email.value); } catch {}
        status.textContent = "Check your email for the sign-in link.";
      }
    } catch {
      status.textContent = complete ? "Couldn’t use that link. Check the address or request a new link." :
        "Couldn’t send the sign-in link. Try again.";
    } finally { busy(false); }
  };
  if (complete) {
    try { email.value = localStorage.getItem(emailSlot) ?? ""; } catch {}
    submit.textContent = "Finish signing in";
    status.textContent = "Confirm the email address you used to request the link.";
  } else {
    status.textContent = fromApp ? "Sign in to connect Friday on this Mac." : "Sign in to get Friday and Friday Cloud.";
  }
  busy(false);
};
begin().catch(() => { status.textContent = "Couldn’t load Friday sign-in. Reload to try again."; });
</script>
</body>
</html>`, {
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
