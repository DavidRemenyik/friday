# What Friday takes from it

Friday today: `Sources/Friday/Chat.swift` (131 lines: an `ObservableObject` with `send`, `newChat`, `reply`, and no history, markdown pipeline or resume) plus the drop composer in `FridayUI`. The context service (`server/context.ts`) holds sealed records `meta|core|profile|today|memory:*|wiki:*|snapshot:*|time:*|chronicle:*` (l.311), an inbox that agents write to and the Mac acks (`/v1/context/inbox`, `/inbox/ack`), remote MCP at `/mcp` with Friday's 11 tools, OAuth 2.1, and agent tokens.

## Shared Swift package (Mac + iPhone)
One `FridayChat` library target in `Package.swift`, built for macOS and iOS. Reference Chat does the same with one `ReferenceChat.framework`.
1. **Conversation model and store**: conversations and messages in SQLite (`chats.sqlite` under `Config.home` on the Mac, the app container on iPhone), account-scoped, with a file-backed cache in front of the network (Reference Chat: `ConversationRepository` + `ConversationCache`).
2. **Streaming client**: SSE from the gateway, applied as appends and patches to a message document with parts (text, tool call, citation, image), so tool steps update in place (Reference Chat: `EventSourceMessage`, Oboe patches).
3. **Resume**: each turn has an id; a reply that drops reattaches, or falls back to fetching the finished turn (Reference Chat: `ConversationResumeFetchRecovery`). This needs the gateway to keep the in-flight turn for a short window.
4. **Markdown pipeline**: parse once per message into blocks (paragraph, heading, list, code, table, math, quote), cache by text hash plus width/appearance, and recompile on a coalescing interval while streaming, never per token. New text fades in, the composer draft is coalesced, and wide code and tables scroll sideways.
5. **Thread view**: a lazy list keyed by message id, autoscroll only while pinned to the bottom, a jump-to-latest button, initial scroll cancelled on switch, and previous/next message navigation.

## Sync between Mac and iPhone
- A new sealed record kind `chat:<id>` in the context service (one record per conversation: title, updated, messages), so history lives in the same encrypted vault as memory and Today. The Mac seals and syncs it with the existing `CloudContext` sync, and the phone reads it through the service.
- Handoff (NSUserActivity) between the Mac and the iPhone for the open conversation and its draft, as Reference Chat does.

## iPhone app (`ios/`)
- Sign-in: Friday Cloud (Google plus invite allowlist) in the browser, back to the app via a URL scheme; context through OAuth 2.1 on the context service (it is already an OAuth server).
- Screens: conversation list with search, the thread, the composer (camera, photos, files, dictation), voice mode (Gemini Live through the gateway's `/v1/live`, full screen, Friday face), a context browser (Today, memories, wiki, profile, chronicle through the MCP tools), and settings.
- Extensions: Share extension (send to Friday as a new chat), a widget (Today and "ask Friday"), App Intents (ask, start voice, add to Today), all over one app group.
- Mac relay: the phone writes a `task` item to the context inbox; the Mac's `CloudContext` inbox poll runs it through the existing task path and writes the result back as a chat message.

## Mac full-screen chat
A real window (`ChatWindow`) that the drop composer and the island can expand into: sidebar of conversations, the shared thread view, the composer and native full screen, on the same `FridayChat` package as the phone.

## Not taken
Ads, GPT store, Statsig-style remote flag layer, Datadog telemetry, App Attest, Auth0, Apple Pay.
