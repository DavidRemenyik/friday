export type FirebaseConfig = {
  readonly apiKey: string;
  readonly authDomain: string;
  readonly projectId: string;
};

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
form:not([hidden]) { display: grid; gap: .5rem; margin-block: 1.5rem; }
button, input { font: inherit; padding: .55rem; min-height: 2.75rem; box-sizing: border-box; }
</style>
</head>
<body>
<main>
<h1>Sign in to Friday</h1>
<p id="status" role="status">Loading sign-in…</p>
<button type="button" id="google" disabled>Continue with Google</button>
<form id="form">
<label for="email">Email address</label>
<input id="email" type="email" autocomplete="email" required>
<button id="email-submit" disabled>Email me a sign-in link</button>
</form>
<button type="button" id="open" hidden>Open Friday</button>
</main>
<script nonce="${nonce}" type="module">
const config = ${settings};
const status = document.querySelector("#status");
const google = document.querySelector("#google");
const form = document.querySelector("#form");
const email = document.querySelector("#email");
const submit = document.querySelector("#email-submit");
const open = document.querySelector("#open");
const query = new URLSearchParams(location.search);
const state = query.get("state") ?? "";
const stateOK = /^[a-f0-9]{64}$/.test(state);
const emailSlot = "friday.email." + state;
const begin = async () => {
  if (!config.apiKey || !config.authDomain || !config.projectId) {
    status.textContent = "Friday sign-in is not configured.";
    return;
  }
  if (!stateOK) {
    status.textContent = "Start sign-in from the Friday app.";
    return;
  }
  const { initializeApp } = await import("https://www.gstatic.com/firebasejs/13.4.0/firebase-app.js");
  const sdk = await import("https://www.gstatic.com/firebasejs/13.4.0/firebase-auth.js");
  const auth = sdk.getAuth(initializeApp(config));
  await sdk.setPersistence(auth, sdk.inMemoryPersistence);
  const complete = sdk.isSignInWithEmailLink(auth, location.href);
  const handoff = async (user) => {
    const callback = new URL("friday://auth");
    callback.searchParams.set("refresh_token", user.refreshToken);
    callback.searchParams.set("email", user.email ?? "");
    callback.searchParams.set("state", state);
    await sdk.signOut(auth);
    google.hidden = form.hidden = true;
    status.textContent = "If Friday didn’t open, use the button below.";
    open.hidden = false;
    open.onclick = () => location.assign(callback.href);
    location.assign(callback.href);
  };
  const busy = (value) => {
    google.disabled = value;
    submit.disabled = value;
  };
  google.hidden = complete;
  google.onclick = async () => {
    busy(true);
    try {
      await handoff((await sdk.signInWithPopup(auth, new sdk.GoogleAuthProvider())).user);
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
        history.replaceState(null, "", "/signin?" + new URLSearchParams({ state }));
        await handoff(credential.user);
      } else {
        const url = new URL("/signin", location.origin);
        url.searchParams.set("state", state);
        await sdk.sendSignInLinkToEmail(auth, email.value, { url: url.href, handleCodeInApp: true });
        try { localStorage.setItem(emailSlot, email.value); } catch {}
        status.textContent = "Check your email for the sign-in link.";
      }
    } catch {
      status.textContent = complete ? "Couldn’t use that link. Check the address or request a new link from Friday." :
        "Couldn’t send the sign-in link. Try again.";
    } finally { busy(false); }
  };
  if (complete) {
    try { email.value = localStorage.getItem(emailSlot) ?? ""; } catch {}
    submit.textContent = "Finish signing in";
    status.textContent = "Confirm the email address you used to request the link.";
  } else {
    status.textContent = "Use Google or sign in with a link sent to your email.";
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
