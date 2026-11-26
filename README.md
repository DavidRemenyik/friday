# Friday

Talk to your Mac instead of using the keyboard and mouse. Friday listens, sees the screen your pointer is on (and can look at your other screens), knows which apps and Chrome tabs are open, speaks, and controls apps for you. It runs on Gemini Live through your Google Cloud project.

## Run

```
scripts/bundle.sh
open build/Friday.app
```

- Opening the app (double-click, Spotlight or the Dock) starts a conversation; opening it again ends it. Launch at login starts it quietly; only the on-device wake word listens.
- **Tap right Option** to open a conversation with the microphone on; tap again to end it.
- **Hold right Option** to talk walkie-talkie style: Friday hears you only while the key is down and answers when you let go. Option shortcuts such as Option-2 for @ still type normally. The conversation stays open for the next hold; a tap ends it. Use this when other people are talking nearby.
- **Say "Hey Friday"** to open a conversation hands-free. The wake word runs on the Mac with Apple's on-device speech model (macOS 26 or later, English); no audio leaves the Mac until she wakes. Change the phrase or turn it off in Dashboard > Voice & Keys > Wake Word, or toggle it from the menu.
- A conversation closes by itself after 30 seconds of quiet, or after three turns of only background noise (TV, music, other people).
- **ctrl+opt+escape** stops everything, including background tasks.
- The menu bar icon shows status, permissions, voice and the memory folder.

Friday needs three macOS permissions: Microphone, Screen Recording and Accessibility. The menu shows which are missing.

## Google Cloud

Friday uses your gcloud login, with no API key:

```
gcloud auth application-default login
gcloud config set project <project-id>
```

The project needs Vertex AI enabled. The voice model is `gemini-3.8-live` in `us-central1`; background tasks use `gemini-3.8-flash`.

## Memory

Everything is local, in `~/Library/Application Support/Friday`:

- `core.md`: short notes about you that are always in Friday's instructions. Friday edits it; so can you.
- `memory.sqlite`: facts, preferences and saved procedures, plus a summary of each conversation.
- `friday.log`: what Friday did.

## Checks

Each check talks to the real service and prints `SELFTEST PASS` or `SELFTEST FAIL`. Run them one at a time, with `FRIDAY_HOME` pointing at a scratch folder so your real memory is untouched.

```
swift build --product Friday
FRIDAY_HOME=/tmp/friday-check .build/debug/Friday --selftest doctor
```

Available: `doctor [app] [find]`, `live`, `voice`, `audio`, `wake`, `idle`, `noise`, `push-to-talk`, `end-mid-turn`, `action`, `scroll`, `open-apps`, `memory-write`, `memory-read`, `worker`, `worker-cancel`, `soak <seconds>`. `doctor "Google Chrome"` also prints exactly what Friday reads from that app's window; `doctor` always prints what `list_open` returns and captures each screen.

The log (`friday.log`) records each exchange with its actions, how long Friday took to start answering, how long each tool took, and why each conversation ended.

`swift run IslandDemo --phase listening` shows one state of the notch overlay without the agent.
