# Friday

Talk to your Mac instead of using the keyboard and mouse. Friday listens, sees the screen your pointer is on (and can look at your other screens), knows which apps and Chrome tabs are open, speaks, and controls apps for you. It runs on Gemini Live through your Google Cloud project.

## Run

```
scripts/bundle.sh
open /Applications/Friday.app
```

- Opening the app (double-click, Spotlight or the Dock) starts a conversation; opening it again ends it. Launch at login starts it quietly; only the on-device wake word listens.
- **Tap right Option** to open a conversation with the microphone on; tap again to end it.
- **Hold right Option** to talk walkie-talkie style: Friday hears you only while the key is down and answers when you let go. The conversation stays open for the next hold; a tap ends it. She keeps the half second before the press, so start speaking as you press. Use this when other people are talking nearby.
- **In a text field**, while no conversation is open, a tap writes there instead (see Write anywhere) and a hold still talks. During a conversation the key always talks or ends it, wherever the cursor is.
- Option shortcuts such as Option-2 for @ still type normally and never wake her. Without Accessibility the key is off and the drop shows a message with a link to the setting; if Friday is already switched on there after a signing change, remove her and add her again.
- **Say "Hey Friday"** to open a conversation hands-free. The wake word runs on the Mac with Apple's on-device speech model (macOS 26 or later, English); no audio leaves the Mac until she wakes. Change the phrase or turn it off in Dashboard > Voice & Keys > Wake Word, or toggle it from the menu.
- A conversation closes by itself after 30 seconds of quiet, or after three turns of only background noise (TV, music, other people).
- **Hold right Option and press Esc** to stop everything, including background tasks.
- The menu bar icon shows status, permissions, voice and the memory folder.

Friday needs three macOS permissions: Microphone, Screen Recording and Accessibility. The menu shows which are missing.

## Write anywhere

Put the cursor in any text field and tap right Option. In an empty field Friday drafts a reply to the conversation around it; with a draft she fixes it, or continues it when it stops mid-sentence; with a selection she rewrites only the selection; a typed instruction is replaced by its result, and a line starting with `/f` is a question to her. Tap twice quickly for the edit bar, where you type or (holding right Option) say what to change, as many rounds as you like. Small eyes by the cursor show she is working; click them or press Esc to cancel. She never reads or writes password fields, and if the field changed while she worked the result is left on the clipboard.

## Today

The Today widget shows your top three open to-dos. Friday fills it from what she saw on your screen (mail, calendar and chat windows you had open), from conversations with her, and from what you add. She does not read mail or calendars directly. An automatic item needs a quote from the window it came from, at most six are kept, and one is ticked off only when a later window shows it was done.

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
- `activity.sqlite`: passive capture of the front window's title and text, foreground time tracking, hourly/daily/weekly/monthly Chronicle summaries, and a local Wiki of people, projects, organizations, tools and topics. Password managers, private windows, sign-in pages, and banking or payment sites are never captured, and secrets are masked. Pause capture or manage your ignore list in Dashboard > Privacy.
- `profile.md`: your "About you" profile, refreshed about weekly from your activity and wiki while keeping your edits. Edit it in Dashboard > About you.
- `proactive.json`: scheduled reminders, optional morning brief and evening wrap, and nudges (Dashboard > Reminders).
- `frames/`: opt-in extensive capture (off by default in Dashboard > Privacy). Saves screenshots and on-screen text (with on-device OCR fallback) on app switches, clicks, scrolls, typing pauses and clipboard copies, kept on this Mac for 14 days.
- `friday.log`: what Friday did.

Browse Timeline, Wiki, About you, Reminders, and Memory capture settings in the Dashboard (`⌘,`).

## MCP

Friday registers herself as a local MCP server in Claude Code, Codex, VS Code, Claude Desktop and Cursor so other AI apps can read her memory and activity: `friday_recall`, `friday_remember`, `friday_core_memory`, `friday_today`, `friday_task`, `friday_recent_activity`, `friday_search_activity`, `friday_snapshots`, `friday_chronicle`, `friday_time_report`, `friday_wiki`, and `friday_about_me`.

## Checks

Each check talks to the real service and prints `SELFTEST PASS` or `SELFTEST FAIL`. Run them one at a time, with `FRIDAY_HOME` pointing at a scratch folder so your real memory is untouched.

```
swift build --product Friday
FRIDAY_HOME=/tmp/friday-check .build/debug/Friday --selftest doctor
```

Available: `doctor [app] [find]`, `live`, `voice`, `audio`, `wake`, `idle`, `noise`, `push-to-talk`, `end-mid-turn`, `action`, `scroll`, `open-apps`, `memory-write`, `memory-read`, `capture`, `personal`, `extensive`, `reminders`, `guide`, `onboarding`, `dashboard-shots`, `worker`, `worker-cancel`, `soak <seconds>`. `doctor "Google Chrome"` also prints exactly what Friday reads from that app's window; `doctor` always prints what `list_open` returns and captures each screen.

The log (`friday.log`) records each exchange with its actions, how long Friday took to start answering, how long each tool took, and why each conversation ended.

`swift run IslandDemo --phase listening` shows one state of the notch overlay without the agent.
