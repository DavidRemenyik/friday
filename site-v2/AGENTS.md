# site-v2

A second Friday website, built 2026-11-27 as a recreation of the structure and feel of a 3D portfolio site the user named, with Friday's own scenes, copy and media. This folder is served as is, so nothing in it names that site. `site/` is the other site and is not touched by work here.

## Layout
- Static, no build step. Serve the folder with `Bun.serve` (directory index, `404.html` for misses).
- Pages: `index.html` (home), `about/`, `contact/`, `guide/`, `tools/`, `credits/`, `privacy/`, `404.html`. Each sets `data-root` on `<html>` (the relative path to this folder) and `data-page` on `<body>`.
- `app.js` (module) injects the header, menu and footer on every page, runs the preloader and mounts the scene. On the home page it builds the overlays from the hidden semantic `<main>`, so home copy is edited there, once.
- `scene.js` exports `STOPS` and `mountScene(canvas, { mode, screens, reducedMotion })`. The controller has `ready`, `corridorReady`, `enter`, `setProgress`, `setActiveScreen`, `setOpenScreen`, `setOpenImage`, `setDim`, `setPointer`, `resize`, `dispose`. `mode: "home"` is the camera path through five stops; `mode: "page"` is the dim sign wall behind subpages. Three.js (`three.module.min.js`, `gltf-loader.min.js`, `room-environment.min.js`) is vendored in `vendor/`. The `about` corridor (`corridor.js`, `corridor-conveyor.js`, `corridor-instancer.js`, `corridor-screens.js`, `corridor-ui.js`) loads `models/friday-corridor.glb` and `models/friday-corridor-meta.json` (rebuilt deterministically with `/opt/homebrew/bin/blender --background --factory-startup --python ../blender/build_corridor_assets.py`).
- `media/work/<id>.mp4` is the looping clip on each home screen (the first slot of the open view); `media/work/<id>-<1..4>.jpg` are stills from it, shown in the open view, the guide and under reduced motion. The ids are the `data-id` values of the home `#work` articles. All of them are rendered from `../clips-v2/`: edit there, render once, cut each clip and its stills with ffmpeg.
- `face.js` is a copy of `site/face.js`; `app.js` calls `FridayFace.init()`.
- `fonts/Doto-latin.woff2` (SIL Open Font License, text in `fonts/Doto-OFL.txt`) is the only typeface.

## Rules
- The company one-liner is "Your context, every device, every agent." It is the home hero tagline and the home page title; say it once per page.
- Home `#work` holds five showcase clips (`teach`, `talk`, `write`, `memory`, `today`) rendered from `../clips-v2/`.
- The home page has no document scroll. Wheel, touch and keys move a 0..1 position that `PATH` in `app.js` maps to the scene's progress; `sceneName` decides which overlay shows.
- Show and hide interactive overlays with opacity plus `inert`, never with `visibility` under a transition: focus calls fail on an element that is still hidden.
- Getting Friday is direct download (`download/Friday.dmg`, no website login needed) from the home page, `contact/`, `about/`, and menu; users sign in once inside Friday (or bring their own model key). `worker.js` serves `/account` from the gateway's `/signin` page (Friday Cloud access, invites, download, sign out; it calls the gateway across origins) and passes `/__/auth/*` to `friday-voice-tvomt.firebaseapp.com`, so Firebase's auth domain, and the domain Google's account screen names, is friday.vastveit.dev. `/download/FridayComplex.dmg` redirects to the `friday-complex` GitHub release asset of `kristianvast/friday`, because the Friday Complex DMG is far over the 25 MiB static asset limit. Everything else is a static asset. The DMG is not in git: `scripts/release.sh` builds it from `main`, copies it to `download/Friday.dmg` and deploys.
- No analytics, cookies or third-party requests; `privacy/` says so.
- The page never names a model or cloud vendor: the cloud is "Friday Cloud".
- No comments in code unless essential.

## Deploy
Production is https://friday.vastveit.dev, the Cloudflare Worker `friday` (`wrangler.jsonc`, script `worker.js`; `.assetsignore` keeps this file, the script and the config off the assets). **Never run `wrangler deploy` locally from `site-v2/`**: Wrangler snapshots the local folder for static assets, and `download/` (`Friday.dmg`, `latest.json`) is git-ignored and only populated inside the CI runner's checkout, so a local deploy either rolls `Friday.dmg` back to a stale copy or wipes `/download/*` to 404. Deploy only by committing and pushing to `main`, which triggers the self-hosted `Release` GitHub Actions workflow (`scripts/release.sh` on `friday-mac`) to deploy the site together with the matching notarized `Friday.dmg` and `latest.json`. The deploy token needs Workers edit plus Zone DNS edit on `vastveit.dev`.

After pushing, always verify the live deployment: wait for the `Release` workflow run for the pushed commit to pass, then check `https://friday.vastveit.dev/` for the deployed site change, confirm `https://friday.vastveit.dev/download/latest.json` returns HTTP 200 with the expected `build` and `commit`, and confirm `https://friday.vastveit.dev/download/Friday.dmg` returns HTTP 200 with the SHA-256 and byte size matching `latest.json`.

## Check
Serve the folder, open it in headless Chrome with GPU (`--headless --enable-gpu --use-angle=metal`), wait for `html[data-ready]`, then look at screenshots at 1440 and 390 wide. Seventeen wheel steps of 900 px, 700 ms apart, on the home page must pass through `body[data-scene]` values `intro`, `work`, `about`, `who`, `last`.
