# site-v2

A second Friday website, built 2026-11-27 as a recreation of the structure and feel of a 3D portfolio site the user named, with Friday's own scenes, copy and media. This folder is served as is, so nothing in it names that site. `site/` is the other site and is not touched by work here.

## Layout
- Static, no build step. Serve the folder with `Bun.serve` (directory index, `404.html` for misses).
- Pages: `index.html` (home), `about/`, `contact/`, `guide/`, `tools/`, `credits/`, `privacy/`, `404.html`. Each sets `data-root` on `<html>` (the relative path to this folder) and `data-page` on `<body>`.
- `app.js` (module) injects the header, menu and footer on every page, runs the preloader and mounts the scene. On the home page it builds the overlays from the hidden semantic `<main>`, so home copy is edited there, once.
- `scene.js` exports `STOPS` and `mountScene(canvas, { mode, screens, reducedMotion })`. The controller has `ready`, `setProgress`, `setActiveScreen`, `setOpenScreen`, `setOpenImage`, `setDim`, `setPointer`, `resize`, `dispose`. `mode: "home"` is the camera path through five stops; `mode: "page"` is the dim sign wall behind subpages. All geometry is generated in code; three.js is vendored in `vendor/`.
- `media/work/<id>.mp4` is the looping clip on each home screen (the first slot of the open view); `media/work/<id>-<1..4>.jpg` are stills from it, shown in the open view, the guide and under reduced motion. The ids are the `data-id` values of the home `#work` articles. All of them are rendered from `../clips-v2/`: edit there, render once, cut each clip and its stills with ffmpeg.
- `face.js` is a copy of `site/face.js`; `app.js` calls `FridayFace.init()`.
- `fonts/Doto-latin.woff2` (SIL Open Font License, text in `fonts/Doto-OFL.txt`) is the only typeface.

## Rules
- The company one-liner is "It's not dictation. It's delegation." It is the home hero tagline and the home page title; say it once per page.
- The home page has no document scroll. Wheel, touch and keys move a 0..1 position that `PATH` in `app.js` maps to the scene's progress; `sceneName` decides which overlay shows.
- Show and hide interactive overlays with opacity plus `inert`, never with `visibility` under a transition: focus calls fail on an element that is still hidden.
- Getting Friday is `contact/`: Sign in with Google (the gateway's `/signin`, which shows Friday Cloud access and puts others on the list), then `download/Friday.dmg`. The DMG is not in git: `scripts/release.sh` builds it and the deploy copies it to `download/Friday.dmg`.
- No analytics, cookies or third-party requests; `privacy/` says so.
- The page never names a model or cloud vendor: the cloud is "Friday Cloud".
- No comments in code unless essential.

## Deploy
Production is https://friday.vastveit.dev: Caddy on the VM `kv-terminal` (project `agrointel-dd8f6`, zone `europe-north1-a`) serves `/srv/sites/friday`. Deploy by tarring this folder without `AGENTS.md`, `wrangler.jsonc`, `.assetsignore`, `.wrangler`, `.DS_Store`, copying it with `gcloud compute scp`, and swapping the directory over SSH with sudo (`/srv/sites` is root-owned; keep `friday.prev` and `chown` the new tree to `kristianvastveit:staff`). Caddy has no error page there, so misses get an empty 404. Include `download/Friday.dmg` (copy `.build/Friday-<version>.dmg` from `scripts/release.sh`) in the tar. Earlier copies: `site/` in `/srv/sites/friday-v1-2026-11-27` and `-11-28`, an older site-v2 in `friday-v2-2026-11-27`.

A copy also runs as the Cloudflare Worker `friday` (`wrangler.jsonc`, `.assetsignore` keeps this file and the config off it) at https://friday.kristian-218.workers.dev: `env -u SSL_CERT_FILE -u SSL_CERT_DIR wrangler deploy` from this folder. It cannot take `friday.vastveit.dev`, because that name has its own DNS record to the VM.

## Check
Serve the folder, open it in headless Chrome with GPU (`--headless --enable-gpu --use-angle=metal`), wait for `html[data-ready]`, then look at screenshots at 1440 and 390 wide. Twelve wheel steps of 900 px on the home page must pass through `body[data-scene]` values `intro`, `work`, `about`, `who`, `last`.
