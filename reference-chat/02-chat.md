# Chat: thread, streaming, rendering

## Streaming a reply
- **Server-sent events.** `EventSourceMessage`, `_eventSourceURL`, flag `event_source_message_stream_enabled`. Observed.
- **Patch stream, not plain text.** `OboePatchApplicationService` and `oboeDiffService` (`_isOboeEnabled`): the reply arrives as patches applied to a message document, so tool calls, citations and multiple parts update in place. Names Observed; the patch semantics are Inferred.
- **Resumable turns.** `resumableStreamingConfiguration`, `canResumeAfterAppBackground`, `StatsigExperimentLayer+ResumableStreaming`, `ConversationResumeFetchRecovery` (with `recoverConversationWithNewPollingIfPossible(...)` and `fetchConversationIfPossible(...)`), and counters `_numResumeAttempts`/`_numSuccessfulResumes`/`_numFailedResumes`. If the socket drops or the app is backgrounded mid-reply, it reattaches to the running turn, and falls back to polling the finished conversation. Observed.
- **Abandoned turns.** `AbandonedTurnNotificationConversationObserver` and `NotificationsAbandonedTurnPermissionPromptPolicy`: a reply that finishes while you are away arrives as a notification. Observed names; behaviour Inferred.
- **Turn bookkeeping.** `ConversationTurnTracker`, `TurnExchangeReloadTracker`, `AppTerminationConversationObserver`. Observed.

## Rendering (why it feels fast)
- **Markdown is compiled once per message and cached.** `messageMarkdownCompiler`, `MarkdownCompiler`, `MarkdownContent`, `_cachedMarkdownResultsForMessages`, `_lastTraitCollectionUsedForMarkdownCompilation`: results are recompiled only when the text or the trait collection (size, dark mode) changes. Observed.
- **Recompiles during streaming are coalesced.** `markdownStreamingCompilationCoalescingPolicy`, flags `markdown_streaming_compilation_coalescing_enabled` and `markdown_streaming_compilation_coalescing_interval_milliseconds`: incoming tokens are batched, and markdown is reparsed at a fixed interval, not per token. Observed. The interval value is remote config: Unknown.
- **Text fades in instead of jumping.** `textFadeAnimatorConfiguration`, flags `text_fade_enabled`, `text_fade_animation`, `text_accent_fade_enabled`, `text_fade_optimized_rendering_updates_enabled`. Observed.
- **Message throttle.** `message_throttle_enabled`, `messageThrottleEnabled`, `throttle_interval_ms`: UI updates per message are rate-limited. Observed.
- **Display-link-synced drawing.** `DisplayLinkBlitRenderer`, `DisplayLinkSyncedMTKView`, `DILRenderStatscMetrics`: some content draws on the display link with Metal. Observed; which views use it is Unknown.
- **Specialised blocks.** `CodeBlock`, `MarkdownCodeBlock`, `HighlightrCodeHighlighter` (Highlightr syntax highlighting), `HorizontallyScrollingMarkdownTextView` (wide tables and code scroll sideways), `KatexMathLabel` + `LatexMarkdownPlugin` (math), `MarkdownFlexibleWidthHostedAttachmentView` (embedded views), `FileCitationMarkdownPostProcessor`, `codeOnlyMarkdownPlugins`. Observed.
- **Draft typing is coalesced too.** `message_input_draft_update_coalescing_enabled`, so a long composer draft does not re-render the thread per keystroke. Observed.

## Thread view
- `messageListAdapter`: a list adapter over the conversation, not one big SwiftUI stack. Observed name; the collection type is Inferred.
- Scrolling: `autoscroll_enabled`, `_scrollTarget`, `_scrollPositionSubject`, `scrollToBottomProvider`, `_showMessagesScrollToTopButton`, `adjacentMessageScrollingEnabled` with `lastAdjacentMessageScrollTarget` (jump to the previous/next message), `scrollInsetsLocked`, `scrollOffscreenCueActive`, `openConversationInitialScrollTask` (cancelled when another conversation opens). Observed.
- Edits: `StatsigExperimentLayer+EditMessageOverlay`; branches through `API+ConversationContinuation`. Observed.

## History and sidebar
- `HistorySideMenu`, `HistoryViewController`, `HistoryViewModel`, `HistoryCell`, `EmptyHistoryView`, `ArchivedConversationsView`. Observed.
- Search: `HistoryGlobalSearchViewModel`, `GlobalSearchController`, `GlobalSearchImagePreview`, `library_search_cache`. Observed.
- Paging: `enable_history_fetch_more_fix`. Unread dots: `ConversationUnreadIndicatorStore`. Observed.
- Flag `conversation_history_immediate_side_menu_close_enabled`: the sidebar closes the moment a row is tapped, before the conversation loads. Observed.
- Cross-device Handoff: `resumeConversationHandoff(userActivity:for:accountID:)`, `received_handoff_draft`, `sent_handoff_draft`; an NSUserActivity carries the open conversation and even the unsent draft between Mac and iPhone. Observed.

## Composer
`ConversationInputBanner`, `FileUploadService`, `DataUploadWorker`, `MultipartBodyStreamBuilder`, `LibraryFileUploadRestorer`, `FileUploadPersistenceBannerPresenter` (uploads survive relaunch), `DictationStreamingSession` with `DictationTranscriptionFallback` and `DictationTranscriptionRetryConfig` (server dictation through `API+SpeechToText`). Observed.

## Export and share
`MarkdownExportFormatter`, `API+ConversationPDFExport` (`exportConversationPDF(conversationId:title:locale:)`), `API+Share`. Observed.
