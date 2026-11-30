<div align="center">

# 🛠️ Contributing to Friday

**Small, sharp, verified changes. Welcome aboard.**

</div>

---

## 🧭 The spirit

Friday is deliberately **slim**. Before you open a PR, check it against these:

- 🪶 **No extra abstractions.** Build on the code that already does the job. No helpers or protocols for hypothetical needs, no parallel copies.
- 🤫 **No comments unless essential.** Names and structure should carry the meaning.
- 🎛️ **User control over guardrails.** Prefer a simple mode the user picks (push-to-talk, a toggle) over extra prompt rules.
- 🏠 **Local first.** Memory stays on the Mac. Nothing new leaves the machine without a clear reason and a setting.
- ✅ **Proof over promises.** A change is done when a check shows it working on the real surface.

---

## ✍️ License and CLA

Friday is licensed under the [GNU AGPL v3.0](LICENSE). If you run a modified Friday gateway as a service, AGPL requires you to offer its users your source: point `GET /source` in `server/index.ts` at your fork. Before your first pull request can be merged, you sign the [Contributor License Agreement](CLA.md) once:

1. Open your pull request. The CLA Assistant bot comments on it.
2. Reply on the pull request with exactly: `I have read the CLA Document and I hereby sign the CLA`
3. The check turns green and covers all your later pull requests. If it doesn't update, comment `recheck`.

The CLA lets the project ship your work under AGPL and under other terms (dual licensing, Friday Cloud), while you keep the copyright. If your employer owns what you write, email kristian@agrointel.no before signing.

Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

---

## ⚡ Setup

| You need | Why |
| :-- | :-- |
| macOS 14+ (26 for Liquid Glass) + Xcode 26 (Swift 6.1) | Builds everything; Liquid Glass and Apple speech need macOS 26 |
| Friday Cloud sign-in **or** your own API key | Friday Cloud (invite), a Gemini API key, OpenAI / OpenRouter / Anthropic / custom OpenAI-compatible API, or a self-hosted gateway |
| [Bun](https://bun.sh) | Only for `server/` |

```bash
git clone https://github.com/kristianvast/friday.git && cd friday
scripts/bundle.sh --debug --relaunch
```

- **Already signed in from the DMG?** Your Friday Cloud session (`~/Library/Application Support/Friday/account.json`), memory, and chats carry over automatically to your source build (including bare `swift build && .build/debug/Friday`).
- **No Friday Cloud invite?** Pick **Use your own key** during onboarding (or open **Dashboard → Account**) to paste a **Gemini API key** (voice, chat, writing, screen control), an **OpenAI / OpenRouter / Anthropic / custom OpenAI-compatible** key (chat, writing, memory; an OpenAI key also runs voice through OpenAI Realtime and web search; add a Gemini key for screen control, and for voice with the others), or point at your own self-hosted gateway. Env vars (`GEMINI_API_KEY`, `OPENAI_API_KEY`, `OPENROUTER_API_KEY`, `ANTHROPIC_API_KEY`) also work out of the box when not signed in.

`scripts/bundle.sh` builds a release app by default (`--debug` for fast edit-compile loops, `--relaunch` to restart Friday). It signs with the first Developer ID or Apple Development certificate on your Mac (sign in to Xcode with any Apple ID to get a free one). With neither, it creates a self-signed "Friday Local" certificate in your login keychain once and uses that. `FRIDAY_SIGN_IDENTITY` picks one by name. macOS may ask once whether `codesign` can use the key; choose **Always Allow**.

> [!IMPORTANT]
> macOS ties Accessibility and Screen Recording grants to the certificate. Grant them once when Friday asks; they survive your rebuilds. They reset once when the certificate changes (for example switching from the downloaded DMG to your own build); `scripts/bundle.sh` detects this and prints the one-time reset command. To reset manually, remove Friday from **System Settings → Privacy & Security** and let her ask again.

---

## 🗺️ Find your way

Start with the `AGENTS.md` next to the code. Each one has a "where to look" table, conventions and known traps:

| Area | Map |
| :-- | :-- |
| 🧠 App target: agent, tools, memory, capture, dashboard | [`Sources/Friday/AGENTS.md`](Sources/Friday/AGENTS.md) |
| 🏝️ Notch island, drop, Today widget, glass | [`Sources/FridayUI/AGENTS.md`](Sources/FridayUI/AGENTS.md) |
| 🛡️ Gateway | [`server/AGENTS.md`](server/AGENTS.md) |

`AppState.swift` is the contract between the agent and the UI. `Config` in `Support.swift` holds every setting.

---

## 🔧 Adding a tool

The six steps (details in [`Sources/Friday/AGENTS.md`](Sources/Friday/AGENTS.md#adding-a-tool)):

1. Declare it in `Tools.declarations(live:)`.
2. Give it a status label in the switch at the top of `Tools.swift`.
3. Handle it in the device switch in `Tools.swift`, or in `Agent.perform` for session-level tools.
4. If it changes the screen, add it to `Tools.changesScreen` so Live gets a fresh frame.
5. To expose it over MCP, add a case in `MCPServer.swift` and its text in `MCPRegistration.swift`.
6. Update the matching topic in `Guide.swift`.

Tools return JSON error payloads and **never throw across the Live boundary**.

---

## 🧪 Verify your change

Match the checks to the change:

| You changed | Run |
| :-- | :-- |
| Anything Swift | `swift build --product Friday` (SourceKit can be stale; the build is the authority) |
| A feature with a selftest | That selftest, alone |
| The island or Today widget | `swift run IslandDemo --phase <state>` and look at it |
| The dashboard | `--selftest dashboard` (off-screen) or `--selftest dashboard-shot <page> [out.png]` |
| `server/` | `cd server && bun test` |

### Selftest rules

```bash
FRIDAY_HOME=$(mktemp -d) FRIDAY_REGISTER_HOME=$(mktemp -d) \
  .build/debug/Friday --selftest <name>
```

> [!WARNING]
> - **Always** set `FRIDAY_HOME` to a scratch folder, or the test writes into your real memory.
> - **Always** set `FRIDAY_REGISTER_HOME` for `mcp` and any real app launch, or Friday rewrites your real Claude Code, Codex and VS Code configs.
> - Run selftests **one at a time**. Parallel screen captures hang.
> - Some tests (`action`, `scroll`, `open-apps`, `writer`, `capture-live`) drive real windows and take focus for a few seconds. Hands off the keyboard while they run.
> - `action` passing is not proof on its own: read the TextEdit document back to confirm.
> - Live tests open the microphone and may create memories. Keep them short and clean up.

### Test hygiene

No fixed sleeps, and no tests that pass by timing luck. Wait on the exact event with a bounded timeout. Mocks must keep the behavior being asserted.

---

## 📬 Pull requests

- [ ] One focused change per PR, with a title that says what it does.
- [ ] `swift build --product Friday` is green (and `bun test` if you touched `server/`).
- [ ] The relevant selftest output (`SELFTEST PASS ...`) or a screenshot is in the description.
- [ ] Docs updated where behavior changed: `README.md`, the nearest `AGENTS.md`, `Guide.swift`.
- [ ] No secrets, personal memory files, or `friday.log` excerpts with private content.
- [ ] The CLA is signed.

Commit messages describe the user-visible result in plain words, for example:

```
Writer: a double tap opens the edit bar, Esc cancels from either place
```

---

## 🐞 Reporting bugs

Open an issue with:

1. What you did, what you expected, and what happened.
2. Your macOS version and whether you use gcloud or the gateway.
3. The relevant lines from `~/Library/Application Support/Friday/friday.log`. It records each exchange, tool timings and why each conversation ended. **Strip anything private first.**
4. `--selftest doctor` output, if the problem is about reading apps or screens.

---

## 🔐 Security

Found a way to get audio, screen content or memory off the Mac unexpectedly, or a gateway bypass? Please **don't open a public issue**. See [SECURITY.md](SECURITY.md) for how to report it privately.

---

<div align="center">

<sub>Thanks for helping Friday get better. 🧡</sub>

</div>
