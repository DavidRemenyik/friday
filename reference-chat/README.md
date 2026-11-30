# Reference Chat teardown for Friday

Date: 2026-11-29. Target: Reference Chat for macOS `com.openai.chat` 1.2026.183, from the public DMG `https://persistent.oaistatic.com/sidekick/public/ReferenceChat.dmg` (78,575,566 bytes). It was unpacked into a temp folder and never installed: `/Applications/ReferenceChat.app` on this Mac is Codex (`com.openai.codex`). The code is in `Contents/Frameworks/ReferenceChat.framework` (arm64 Mach-O, 114,840,064 bytes, sha256 `2243935f...0354`). The iOS app can't be read: App Store builds are FairPlay-encrypted, and the Simulator can't run them. The Mac build shares the iOS code base, though: 1,500+ Swift source names, and strings like `reference-chat-ios-*`.

Method: REA `open_bundle_resources` and `inspect_plist` (Info.plist, URL schemes), `codesign` entitlements, the Swift source-file names compiled into the binary, the Objective-C/Swift field and class metadata (`otool -oV`, 18,432 names), the binary's strings (feature-flag and analytics keys), and the `otool -L` link list. REA `open_binary` bound the framework, but `binary_overview` on a binary this large timed out on the REA side (-32001), so no function-level decompilation was done. Nothing was launched, no account was used, and no network traffic was captured.

Tags: **Observed** means the identifier is in the binary. **Inferred** means a conclusion drawn from identifiers. **Unknown** means it could not be settled statically.

Files:
- `01-architecture.md`: modules, stack, auth, storage.
- `02-chat.md`: the chat thread, streaming, rendering and why it feels fast.
- `03-voice-memory-extensions.md`: voice mode, memory, launcher, extensions.
- `04-friday-plan.md`: what Friday's iPhone app and Mac full-screen chat take from this.
