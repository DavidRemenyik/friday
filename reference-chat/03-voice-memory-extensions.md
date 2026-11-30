# Voice, memory, launcher, extensions

## Voice mode
- **Transport**: WebRTC through `LiveKitWebRTC.framework`, to `realtime.reference-chat.example`. Observed. Signalling details: Unknown (no traffic captured).
- **Audio on the device**: `libwebrtc-audio-processing-2.1.dylib`, `AECStream`, `AssistantCoreAudioProcessor`, `BaseAudioPostProcessor`, `MicInputAudioSource`, `CoreAudioTapAudioSource` (a Core Audio process tap, Inferred to capture system audio for echo reference or screen sharing), `AudioActivityStream`/`AudioActivityObserver` (level meters for the orb). Observed. Reference Chat runs its own WebRTC echo canceller rather than Apple's voice processing. Inferred from the bundled library, and it is the same problem Friday hit with voice processing on the shared mic (AGENTS.md).
- **Playback**: `RemoteOpusAudioStreamPlayer`, `RemoteURLStreamingAudioPlayer`, `AVFoundationAudioPlayerService` (read aloud). Observed.
- **Session control**: `_voiceSession`, `voiceCoordinator`, `activeVoiceConversationIDPublisher`, `voiceCallResumptionTracker`, analytics `new_voice_conversation`, `pause_voice_conversation`, `end_voice_conversation`, `resume_listening`. Voice is a conversation like any other, so its transcript lands in history. Observed names; history behaviour Inferred.
- **Settings**: `_backgroundVoiceEnabled` (keeps talking with the app in the background), `_startWithVoiceEnabled` / `didOpenVoiceOnColdStart`, `_voiceLanguageSetting`, `voice_main_language`, `NewVoicesService`, `voiceModelSelectionService`, `voice_training_allowed`. Observed.
- **UI**: `VoiceCallEndBanner`, `HorizonShaderRenderer` and `AdaptiveMeshGradientView` (shader-drawn orb and backgrounds), Lottie animations. Observed.

## Memory and personalization
- `MemoryService`, `MemoryStorageService` (`_memoryStorageUsage`, `memory_almost_full`), `MemoryHistoryScreen`, `MemorySummaryService` + `MemorySummaryCoordinator` (prewarmed: `isPrewarmingMemorySummary`), `MemoryCitationDetailView` (a reply cites the memory it used), `personalization_reference_chat_history` (it answers from past chats), `memory_in_search`, `save_usage_to_memory`, per-chat `do_not_use_memory`. Observed.
- Custom instructions: `CustomInstructionsTextEditor`, `CustomInstructionsPersonalityPicker`, `CustomInstructionsFieldsTraitPicker`, `ProjectInstructionsEditor`. Observed.

## Mac launcher and companion
`LauncherViewModel`, `launcherPanel`, `LauncherNUXScreen`/`LauncherNUXSession` (a floating quick-ask panel with its own first-run tour), `helperLauncher`, `MessageInputAppPairingOverlay` (pairs the composer with the front app: "work with apps"), `AccessibilityContentAdapter` (+`Highlights`, reads the paired app through accessibility), `RecordingWindowController` (meeting recording), keyboard-shortcut copy ("You can change this shortcut in Settings."). Observed.

## Extensions and system hooks
- AppIntents and Intents are linked, `intent_continuous_response_interrupted`, `voice_intent_activated`: Siri/Shortcuts start voice or a chat. Observed.
- CoreSpotlight is linked: conversations are indexed for Spotlight. Inferred.
- The app group `group.com.openai.chat` is shared with extensions (widgets, Share). Observed entitlement; the iOS extension list itself is Unknown, because the iOS bundle is encrypted and was not available.
- `reference-chat-ios-preprogrammed-image-shortcut-setup`, `screen-actions-shortcut-logo`: iOS Action-button and Shortcuts setup. Observed strings.
