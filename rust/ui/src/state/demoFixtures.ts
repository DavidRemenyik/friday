import type { ChatLine, DropProject, IslandPromptItem } from "./appState";

// Exact sample fixtures mirroring Sources/IslandDemo/main.swift
export const DEMO_COMPOSE_CHAT: readonly ChatLine[] = [
  { id: "demo-c-1", fromUser: true, text: "What’s left on my list before 3 PM?" },
  {
    id: "demo-c-2",
    fromUser: false,
    text: "Two things: **Review Q2 pricing sheet** and reply to Sara about the Thursday launch notes.",
  },
  { id: "demo-c-3", fromUser: true, text: "Check if Chrome still has the pricing sheet open." },
  {
    id: "demo-c-4",
    fromUser: false,
    text: "Yes — it’s open in your second Chrome tab right next to GitHub.",
  },
] as const;

export const DEMO_COMPOSE_REPLYING_CHAT: readonly ChatLine[] = DEMO_COMPOSE_CHAT.slice(0, 3);

export const DEMO_PROJECTS: readonly DropProject[] = [
  { title: "FRIDAY", path: "/Users/kristian/projects/FRIDAY", letters: "FR", color: "sky" },
  { title: "friday-chat", path: "/Users/kristian/projects/friday-chat", letters: "FC", color: "sky" },
  { title: "Harry-website", path: "/Users/kristian/projects/Harry-website", emoji: "🌲" },
  { title: "musicroom", path: "/Users/kristian/projects/musicroom", letters: "MM", color: "green" },
] as const;

export const DEMO_SAMPLE_QUESTION: IslandPromptItem = {
  id: "demo-q-1",
  kind: "agentQuestion",
  agent: "omo",
  sessionID: "sess-friday-ui",
  sessionTitle: "Island prompts",
  cwd: "/Users/kristianvastveit/projects/FRIDAY",
  surface: "mac",
  preview: "Question: Which transport should relay agent events?",
  summary: "Choosing the event channel for live agent prompt updates.",
  questions: [
    {
      id: "transport",
      header: "Transport",
      question: "Which transport should relay live agent prompts to the island?",
      options: [
        {
          label: "Local Unix socket",
          description: "Zero-config IPC in Application Support with sub-millisecond delivery.",
        },
        {
          label: "Loopback HTTP + SSE",
          description: "Easy to inspect with curl and works across sandboxed helper tools.",
        },
        {
          label: "Distributed notifications",
          description: "Lightweight macOS broadcast without maintaining a persistent connection.",
        },
      ],
      multiSelect: false,
    },
    {
      id: "behaviors",
      header: "Behaviors",
      question: "Which prompt behaviors should be enabled by default?",
      options: [
        {
          label: "Hover preview expansion",
          description: "Expand the interactive card smoothly after a brief hover over the bubble.",
        },
        {
          label: "Soundless visual dot",
          description: "Show an amber dot for questions and mint dot when a turn finishes.",
        },
        {
          label: "Ask Friday routing",
          description: "Allow switching from Direct reply to Ask Friday for extra context.",
        },
      ],
      multiSelect: true,
    },
  ],
  createdAt: "2026-12-07T12:00:00Z",
};

export const DEMO_SAMPLE_FINISHED: IslandPromptItem = {
  id: "demo-fin-1",
  kind: "agentFinished",
  agent: "omo",
  sessionID: "sess-friday-build",
  sessionTitle: "Release build",
  cwd: "/Users/kristianvastveit/projects/FRIDAY",
  surface: "mac",
  preview: "Mac app relaunched, push live, iOS build 266 on TestFlight",
  summary:
    "- Mac app is fixed and relaunched with accurate idle detection.\n- Gateway push notifications are live on Cloud Run.\n- iOS build 266 is uploaded to TestFlight with Push enabled.",
  questions: [],
  createdAt: "2026-12-07T11:59:00Z",
};

export const DEMO_SHORT_FINISHED: IslandPromptItem = {
  id: "demo-fin-short",
  kind: "agentFinished",
  agent: "omo",
  sessionID: "sess-ios-ship",
  sessionTitle: "iOS deploy",
  cwd: "/Users/kristianvastveit/projects/FRIDAY",
  surface: "mac",
  preview: "iOS build 266 is uploaded to TestFlight.",
  summary: "iOS build 266 is uploaded to TestFlight.",
  questions: [],
  createdAt: "2026-12-07T11:58:00Z",
};

export const DEMO_LONG_QUESTION: IslandPromptItem = {
  id: "demo-long-q-1",
  kind: "agentQuestion",
  agent: "omo",
  sessionID: "sess-long-test",
  sessionTitle: "Refactor auth & offline sync",
  cwd: "/Users/kristianvastveit/projects/FRIDAY",
  surface: "desktop",
  preview: "How should we structure the multi-device session sync and conflict resolution?",
  summary:
    "When both Mac and iPhone edit the same thread offline before reconnecting, we need a clear conflict policy so messages and tool results are never lost or duplicated.",
  questions: [
    {
      id: "sync",
      header: "Conflict Policy",
      question:
        "How should we handle conflicting offline edits across Mac and iPhone when both devices reconnect to Cloud Context after working independently for several hours with interleaved tool calls?",
      options: [
        {
          label: "Timestamp-ordered merge with per-message UUID deduplication",
          description:
            "Preserves every user turn and assistant reply from both devices by merging arrays by stable message UUID and sorting chronologically, while flagging divergent branches cleanly.",
        },
        {
          label: "Fork into a second branch chat automatically on 409 conflict",
          description:
            "Keeps the primary thread linear and untouched while creating a sibling chat holding the offline device's local turns so nothing is silently overwritten or interleaved out of order.",
        },
        {
          label: "Last-writer-wins with local backup snapshot before overwrite",
          description:
            "Simplest protocol semantics; saves a recoverable local JSON snapshot of the overwritten draft before accepting the remote version from Cloud Context.",
        },
        {
          label: "Prompt the user to pick local vs remote per conflicting thread",
          description:
            "Blocks background sync for that specific thread until you explicitly choose which version to keep in the chat header banner.",
        },
      ],
      multiSelect: false,
    },
    {
      id: "notify",
      header: "Notifications",
      question: "Which events should also notify your phone?",
      options: [
        { label: "Agent questions", description: "Always push when waiting on your choice." },
        { label: "Task finishes", description: "Push when a long turn completes." },
      ],
      multiSelect: true,
    },
  ],
  createdAt: "2026-12-07T12:01:00Z",
};
