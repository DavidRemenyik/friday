const firebase = "https://friday-voice-tvomt.firebaseapp.com";
const gateway = "https://gateway.friday.vastveit.dev";

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname.startsWith("/__/auth/")) {
      return fetch(new Request(firebase + url.pathname + url.search, request));
    }
    if (url.pathname === "/account" || url.pathname === "/account/") {
      return fetch(gateway + "/signin" + url.search);
    }
    return env.ASSETS.fetch(request);
  },
};
