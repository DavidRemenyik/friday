# Architecture

## Bundle (Observed)
| Part | Size | Role |
|---|---|---|
| `MacOS/Reference Chat` | 268 KB | Launcher stub; links everything below |
| `ReferenceChat.framework` | 120 MB | All app code: one Swift module shared with iOS |
| `Assets.framework` | 19 MB | Asset catalog bundle (`Assets_Assets.bundle`) |
| `LiveKitWebRTC.framework` | 12 MB | WebRTC transport for voice |
| `libwebrtc-audio-processing-2.1.dylib` | 2.6 MB | WebRTC echo cancellation and noise suppression |
| `Lottie.framework` | 2.1 MB | Vector animations |
| `Sparkle.framework` | 2.2 MB | Mac updates (2.8.1) |
| `Resources/ReferenceChatHelper` | - | Helper executable (Inferred: launcher/hotkey or app pairing) |

System frameworks linked: AppIntents, CoreSpotlight, AppKit, Combine, CoreText, QuartzCore, Metal/MetalKit (via Swift overlays), NaturalLanguage, QuickLookUI, Intents.

## Layering (Observed names, Inferred layering)
- **API**: `AccountAPI`, `AccountAgnosticAPI`, `API+*` extensions per feature (`API+ConversationContinuation`, `API+SpeechToText`, `API+Tasks`, `API+Share`, `API+FileService`), `APIProviding`, `APICoding`, `APIResponse+ErrorType`.
- **Repositories plus caches**: `ConversationRepository`, `ExperimentalConversationRepository`, `ConversationCache`, `FileBackedCache`, `AccountScopedResponseCache`, `GizmoRepository`, `CanvasRepository`, `FileLibraryRepository`, `AutomationRepository`. These are account-scoped (`AccountScopedObserver`, `AccountScopedSetting`).
- **View models per screen**: `HistoryViewModel`, `ConversationViewModel` (+ extensions such as `+VoicePostCallFeedback`), `PersonalizationViewModel`, `MemorySummaryViewModel`, `LauncherViewModel`.
- **Views**: SwiftUI plus UIKit/AppKit hosts (`HistoryViewController`, `AdaptiveNavigationStack`, `HistorySideMenu`).
- **Feature flags and experiments everywhere**: `StatsigExperimentLayer+*`, `StatsigFeatureFlag+*`, `AccountFeatureFlagManager+*`; 516 snake_case flag/analytics keys matched the chat, render, voice and memory areas alone.

## Auth (Observed)
- Auth0 grant types (`password-realm`, `passwordless/otp`, `mfa-oob`, `mfa-otp`, `apple-authz-code`), `auth.openai.com/oauth/token`, `auth.openai.com/api/accounts/authorize`.
- `AuthCredentialsStore`, `AppAttestKeyStore`, `AppAttestAPI` (device attestation), `AuthChallengeService`.
- URL schemes `com.openai.chat` (Auth0 callback), `openai`, `reference-chat`. Associated domains: `reference-chat.example`, `chat.openai.com`, `chat.com`, plus `webcredentials:openai.com`.

## Entitlements (Observed)
APNs (production), one app group `group.com.openai.chat` (shared with extensions), Apple Pay merchant, Apple Events automation, mic, camera, contacts, calendars, photos, a shared keychain group.

## Backends (Observed)
`reference-chat.example` (`/backend-api/...`, including `/backend-api/sentinel/heartbeat`), `realtime.reference-chat.example` (voice), `ab.reference-chat.example` (Statsig experiments), `api.openai.com`, Datadog browser intake (telemetry), `cdn.openai.com` onboarding images.

## What it means for Friday
Friday doesn't need most of this: no Statsig layer, no ads (`Bazaar*`, `ConversationAdsHydration`), no GPT store. What matters is one shared Swift code base across Mac and iPhone, account-scoped repositories with a file-backed cache in front of the network, and an app group for extensions.
