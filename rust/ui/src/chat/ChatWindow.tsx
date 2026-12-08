import { listen } from "@tauri-apps/api/event";
import { useEffect, useMemo, useRef, useState, type KeyboardEvent } from "react";
import { MarkdownView } from "../drop/MarkdownView";
import { FridayFace } from "../face/FridayFace";
import type { FaceInputs } from "../face/faceTypes";
import { DropIcon } from "../island/DropIcon";
import { useReducedMotion } from "../island/useReducedMotion";
import type { ChatLine } from "../state/appState";
import { isTauriRuntime } from "../state/outbound";
import { ChatEngine, type ChatEngineSnapshot } from "./chatEngine";
import type { ChatMessage } from "./chatTypes";
import {
  createDemoChatBundle,
  fetchTurnContext,
  loadTauriChatStore,
  refreshTauriChatStore,
  syncIslandFromChatWindow,
  TauriChatStorage,
  TauriChatTools,
  TauriTurnTransport,
  triggerChatConsolidate,
  triggerChatLearn,
} from "./tauriChatBridge";

function MessageCopyButton({ text }: { readonly text: string }) {
  const [copied, setCopied] = useState(false);

  const handleCopy = () => {
    if (typeof navigator !== "undefined" && navigator.clipboard) {
      void navigator.clipboard.writeText(text);
    }
    setCopied(true);
    window.setTimeout(() => setCopied(false), 2000);
  };

  return (
    <button
      type="button"
      className={copied ? "chat-msg-copy chat-msg-copy--copied" : "chat-msg-copy"}
      aria-label={copied ? "Copied" : "Copy reply"}
      title={copied ? "Copied" : "Copy"}
      onClick={handleCopy}
    >
      <DropIcon kind={copied ? "checkmark" : "copy"} size={12} lineWidth={1.7} />
    </button>
  );
}

function ChatMessageItem({
  message,
  isStreaming,
}: {
  readonly message: ChatMessage;
  readonly isStreaming: boolean;
}) {
  const fromUser = message.role === "user";
  return (
    <div
      className={
        fromUser
          ? "chat-msg-row chat-msg-row--user"
          : "chat-msg-row chat-msg-row--friday"
      }
    >
      <div className={fromUser ? "chat-bubble chat-bubble--user" : "chat-bubble chat-bubble--friday"}>
        {fromUser ? (
          <div className="chat-user-text">{message.text}</div>
        ) : (
          <>
            {message.actions.length > 0 ? (
              <div className="chat-actions-strip">
                {message.actions.map((label, idx) => (
                  <span key={idx} className="chat-action-chip">
                    {label}
                  </span>
                ))}
              </div>
            ) : null}
            <MarkdownView text={message.text} streaming={isStreaming} />
          </>
        )}
      </div>
      {!fromUser && !isStreaming && message.text.length > 0 ? (
        <MessageCopyButton text={message.text} />
      ) : null}
    </div>
  );
}

export function ChatWindow() {
  const tauri = useMemo(() => isTauriRuntime(), []);
  const reduceMotion = useReducedMotion();
  const [engine, setEngine] = useState<ChatEngine | null>(null);
  const [snapshot, setSnapshot] = useState<ChatEngineSnapshot | null>(null);
  const [draft, setDraft] = useState("");
  const [searchQuery, setSearchQuery] = useState("");
  const storageRef = useRef<TauriChatStorage | null>(null);
  const threadEndRef = useRef<HTMLDivElement | null>(null);
  const textareaRef = useRef<HTMLTextAreaElement | null>(null);

  useEffect(() => {
    let active = true;
    const init = async () => {
      if (tauri) {
        const { storage, activeChatId } = await loadTauriChatStore();
        if (!active) return;
        storageRef.current = storage;
        let cachedPersona = "";
        const eng = new ChatEngine({
          storage,
          turns: new TauriTurnTransport(),
          tools: new TauriChatTools(),
          persona: async () => {
            if (!cachedPersona) {
              const ctx = await fetchTurnContext(eng.getSnapshot().chat.id, "");
              cachedPersona = ctx.persona;
            }
            return cachedPersona;
          },
          attach: async (chatId, latestUserText) => {
            const ctx = await fetchTurnContext(chatId, latestUserText);
            cachedPersona = ctx.persona;
            return ctx.attachments;
          },
          onReplyFinished: (user, assistant, actions) => {
            triggerChatLearn(user, assistant, actions);
          },
          onConsolidate: (transcript) => {
            triggerChatConsolidate(transcript);
          },
        });
        if (activeChatId && storage.readText(`${activeChatId}.json`)) {
          eng.open(activeChatId);
        }
        setEngine(eng);
        setSnapshot(eng.getSnapshot());
        return;
      }

      const demo = createDemoChatBundle();
      const eng = new ChatEngine({
        storage: demo.storage,
        turns: demo.turns,
        tools: demo.tools,
        persona: () => "You are Friday.",
        flushIntervalMs: 0,
      });
      const params = new URLSearchParams(window.location.search);
      const demoPrompt = params.get("prompt");
      if (demoPrompt) {
        eng.send(demoPrompt);
      }
      setEngine(eng);
      setSnapshot(eng.getSnapshot());
    };
    void init();
    return () => {
      active = false;
    };
  }, [tauri]);

  useEffect(() => {
    if (!engine) return;
    setSnapshot(engine.getSnapshot());
    return engine.subscribe(() => {
      const next = engine.getSnapshot();
      setSnapshot(next);
      const lines: ChatLine[] = next.chat.messages
        .filter((m) => m.text.length > 0)
        .map((m) => ({
          id: m.id,
          fromUser: m.role === "user",
          text: m.text,
        }));
      const replyMsg = next.replyID
        ? next.chat.messages.find((m) => m.id === next.replyID)
        : null;
      const streaming =
        next.replying && Boolean(replyMsg && replyMsg.text.length > 0) && next.action === "";
      syncIslandFromChatWindow({
        lines,
        replying: next.replying,
        streaming,
        action: next.action,
      });
    });
  }, [engine]);

  useEffect(() => {
    if (!tauri || !engine) return;
    let active = true;
    const unlistenPromise = listen<{ readonly chatId?: string }>(
      "chat-store-updated",
      (event) => {
        if (!active || !storageRef.current) return;
        void refreshTauriChatStore(storageRef.current).then((activeId) => {
          if (!active) return;
          engine.reloadFromStore(event.payload?.chatId ?? activeId);
        });
      },
    );
    return () => {
      active = false;
      void unlistenPromise.then((fn) => fn());
    };
  }, [tauri, engine]);

  useEffect(() => {
    threadEndRef.current?.scrollIntoView({ behavior: reduceMotion ? "auto" : "smooth" });
  }, [snapshot?.chat.messages.length, snapshot?.chat.messages[snapshot.chat.messages.length - 1]?.text, reduceMotion]);

  const faceInputs: FaceInputs = useMemo(
    () => ({
      phase: snapshot?.replying ? "thinking" : "idle",
      micLevel: 0,
      outLevel: 0,
      awake: true,
      micClosed: false,
      lookX: 0,
      lookY: 0,
      isHovered: false,
    }),
    [snapshot?.replying],
  );

  const visibleSummaries = useMemo(() => {
    if (!engine || !snapshot) return [];
    const q = searchQuery.trim();
    if (!q) return snapshot.summaries;
    const hits = new Set(engine.search(q).map((h) => h.chat));
    return snapshot.summaries.filter((s) => hits.has(s.id));
  }, [engine, snapshot, searchQuery]);

  const submit = () => {
    if (!engine) return;
    const trimmed = draft.trim();
    if (!trimmed) return;
    setDraft("");
    engine.send(trimmed);
  };

  const handleKeyDown = (event: KeyboardEvent<HTMLTextAreaElement>) => {
    if (event.nativeEvent.isComposing || event.keyCode === 229) return;
    if (event.key === "Enter" && !event.shiftKey) {
      event.preventDefault();
      submit();
    }
  };

  if (!engine || !snapshot) {
    return <main className="chat-shell chat-shell--loading">Loading Friday Chat…</main>;
  }

  const canSend = draft.trim().length > 0;
  const activeReply = snapshot.replyID
    ? snapshot.chat.messages.find((m) => m.id === snapshot.replyID)
    : null;
  const showPendingPill =
    snapshot.replying && (!activeReply || activeReply.text.length === 0 || snapshot.action !== "");

  return (
    <main className="chat-shell" aria-label="Friday Chat">
      <aside className="chat-sidebar" aria-label="Conversations">
        <div className="chat-sidebar-top">
          <div className="chat-brand">
            <FridayFace
              inputs={faceInputs}
              width={24}
              height={24}
              avatar="classic"
              color="white"
              mood="happy"
              reduceMotion={reduceMotion}
            />
            <span>Friday</span>
          </div>
          <button
            type="button"
            className="drop-composer-tool-btn"
            aria-label="New chat"
            title="New chat"
            onClick={() => {
              engine.newChat();
              textareaRef.current?.focus();
            }}
          >
            <DropIcon kind="newChat" size={14} lineWidth={1.7} />
          </button>
        </div>

        <input
          type="search"
          className="chat-search-input"
          placeholder="Search chats…"
          aria-label="Search chats"
          value={searchQuery}
          onChange={(e) => setSearchQuery(e.target.value)}
        />

        <div className="chat-summary-list">
          {visibleSummaries.length === 0 ? (
            <div className="chat-summary-empty">No conversations yet</div>
          ) : (
            visibleSummaries.map((item) => {
              const selected = item.id === snapshot.chat.id;
              return (
                <div
                  key={item.id}
                  className={
                    selected
                      ? "chat-summary-row chat-summary-row--selected"
                      : "chat-summary-row"
                  }
                >
                  <button
                    type="button"
                    className="chat-summary-btn"
                    onClick={() => engine.open(item.id)}
                  >
                    <span className="chat-summary-title">
                      {item.title || "Untitled chat"}
                    </span>
                  </button>
                  <button
                    type="button"
                    className="chat-summary-del"
                    aria-label={`Delete ${item.title || "chat"}`}
                    title="Delete"
                    onClick={() => engine.delete(item.id)}
                  >
                    <DropIcon kind="close" size={10} lineWidth={1.6} />
                  </button>
                </div>
              );
            })
          )}
        </div>
      </aside>

      <section className="chat-main">
        <header className="chat-header">
          <h1 className="chat-header-title">
            {snapshot.chat.title || "New conversation"}
          </h1>
          <div className="drop-kind-toggle" role="group" aria-label="Chat mode">
            {(["fast", "thinking"] as const).map((mode) => {
              const selected = snapshot.mode === mode;
              return (
                <button
                  key={mode}
                  type="button"
                  className={
                    selected
                      ? "drop-kind-pill drop-kind-pill--selected"
                      : "drop-kind-pill"
                  }
                  aria-pressed={selected}
                  onClick={() => engine.setMode(mode)}
                >
                  {mode === "fast" ? "Auto" : "Thinking"}
                </button>
              );
            })}
          </div>
        </header>

        <div className="chat-thread">
          {snapshot.chat.messages.length === 0 ? (
            <div className="chat-empty-state">
              <FridayFace
                inputs={faceInputs}
                width={42}
                height={42}
                avatar="classic"
                color="white"
                mood="happy"
                reduceMotion={reduceMotion}
              />
              <p>Ask Friday anything</p>
            </div>
          ) : (
            snapshot.chat.messages
              .filter((m) => m.text.length > 0 || m.actions.length > 0)
              .map((message) => (
                <ChatMessageItem
                  key={message.id}
                  message={message}
                  isStreaming={snapshot.replying && message.id === snapshot.replyID}
                />
              ))
          )}

          {showPendingPill ? (
            <div className="chat-pending-row">
              <span className="drop-typing-dots" aria-hidden="true">
                <span className="drop-typing-dot chat-dot" />
                <span className="drop-typing-dot chat-dot" />
                <span className="drop-typing-dot chat-dot" />
              </span>
              {snapshot.action ? (
                <span className="drop-pending-text">{snapshot.action}</span>
              ) : null}
            </div>
          ) : null}

          {snapshot.failure ? (
            <div className="chat-failure-banner" role="alert">
              {snapshot.failure}
            </div>
          ) : null}

          <div ref={threadEndRef} />
        </div>

        <footer className="chat-composer-bar">
          <textarea
            ref={textareaRef}
            rows={1}
            className="chat-composer-input"
            placeholder="Message Friday…"
            aria-label="Message Friday"
            value={draft}
            onChange={(e) => setDraft(e.target.value)}
            onKeyDown={handleKeyDown}
          />
          {snapshot.replying ? (
            <button
              type="button"
              className="chat-stop-btn"
              aria-label="Stop"
              title="Stop"
              onClick={() => engine.stop()}
            >
              <DropIcon kind="stop" size={12} lineWidth={2} />
            </button>
          ) : (
            <button
              type="button"
              className={canSend ? "drop-send-btn drop-send-btn--ready" : "drop-send-btn"}
              disabled={!canSend}
              aria-label="Send"
              title="Send"
              onClick={submit}
            >
              <DropIcon kind="sendArrow" size={14} lineWidth={2} />
            </button>
          )}
        </footer>
      </section>
    </main>
  );
}
