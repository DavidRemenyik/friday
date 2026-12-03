# Friday Agent Bridge Protocol (v1)

A lightweight, language-agnostic local protocol allowing any interactive coding agent (omo native TUI, OmO desktop app, Claude Code, Codex, IDE agents, or custom scripts) to send turn finishes and interactive questions to Friday on Mac and iPhone, and receive user answers or follow-up prompts back.

## Transport

- **Socket**: Unix domain stream socket at `~/Library/Application Support/Friday/agent-bridge.sock` (or `$FRIDAY_HOME/agent-bridge.sock`), file mode `0600`.
- **Framing**: Newline-delimited UTF-8 JSON (`\n` after each JSON object, max 256 KB per line).
- **Liveness**: One persistent socket connection per interactive agent session. When the terminal tab, window, or app closes, the socket closes (`EOF`) and Friday immediately clears that session and any stale notifications/questions from it.
- **Reconnect**: Agents should reconnect with bounded exponential backoff if Friday restarts and re-send `hello`.
- **One-shot messages**: A connection that never sends `hello` may send single messages carrying `session_id`; Friday handles them as if they came from that session's own connection. Claude Code's connector (`Sources/Friday/ClaudeConnector`, a mod Friday installs at `~/.claude/skills/friday-connector` while the Claude Code skill is on) holds its session open through `Friday --agent-relay <socket>` and sends its events this way with `nc -U`.

## Interactive Session Rule

Friday only notifies the user on Mac or iPhone for **open interactive sessions** (`interactive: true` and `surface` in `["tui", "desktop", "ide", "custom"]`). Headless workers, subagents, print-mode runs, and closed terminals must either not connect or set `interactive: false` (which Friday ignores for user notifications).

## Agent -> Friday Messages

### `hello` (required first message)
```json
{
  "type": "hello",
  "version": 1,
  "agent": "omo",
  "session_id": "01a22cd3-86d3-76ed-89ff-52f584ab53b0",
  "title": "FRIDAY connector",
  "cwd": "/Users/kristianvastveit/projects/FRIDAY",
  "surface": "tui",
  "interactive": true,
  "pid": 55065,
  "tty": "/dev/ttys018",
  "pane_id": "wR:p3B",
  "transcript_path": "/Users/.../session.jsonl",
  "capabilities": ["prompt", "question"]
}
```

### `session_update`
Sent when title, cwd, state, or transcript path changes.
```json
{
  "type": "session_update",
  "session_id": "01a22cd3-...",
  "title": "Updated title",
  "cwd": "/Users/kristianvastveit/projects/FRIDAY",
  "state": "working",
  "transcript_path": "/Users/.../session.jsonl"
}
```

### `turn_finished`
Sent once when an active turn settles (same rule as Herdr: `working` -> `idle` with no active wake sources/children running).
```json
{
  "type": "turn_finished",
  "event_id": "uuid",
  "session_id": "01a22cd3-...",
  "title": "FRIDAY connector",
  "cwd": "/Users/kristianvastveit/projects/FRIDAY",
  "last_user_message": "Fix the build",
  "last_assistant_message": "Updated Package.swift and swift build passes.",
  "transcript_path": "/Users/.../session.jsonl"
}
```

### `question_opened`
Sent when the agent opens an interactive question waiting for user input.
```json
{
  "type": "question_opened",
  "request_id": "uuid",
  "session_id": "01a22cd3-...",
  "title": "FRIDAY connector",
  "cwd": "/Users/kristianvastveit/projects/FRIDAY",
  "required": false,
  "timeout_ms": 1800000,
  "context_excerpt": "Optional brief context leading up to the question",
  "questions": [
    {
      "id": "q1",
      "header": "Transport",
      "question": "Which transport should we use?",
      "multi_select": false,
      "options": [
        { "label": "Unix socket", "description": "Fast local IPC with liveness" },
        { "label": "HTTP", "description": "Loopback REST endpoint" }
      ]
    }
  ]
}
```

### `question_resolved`
Sent when the user answers or cancels the question inside the agent's own UI, so Friday immediately dismisses the notification/card on Mac and iPhone.
```json
{
  "type": "question_resolved",
  "request_id": "uuid",
  "session_id": "01a22cd3-...",
  "status": "answered"
}
```

### `prompt_ack`
Optional acknowledgement after receiving `send_prompt`.
```json
{
  "type": "prompt_ack",
  "request_id": "uuid",
  "ok": true,
  "error": null
}
```

## Friday -> Agent Messages

### `hello_ack`
```json
{ "type": "hello_ack", "version": 1, "accepted": true }
```

### `answer_question`
Delivered when the user answers an agent question via Friday (Mac island or iPhone). The agent should resolve its pending question UI and return the answer to the model.
```json
{
  "type": "answer_question",
  "request_id": "uuid",
  "answers": {
    "q1": { "selected": ["Unix socket"], "text": "" }
  },
  "comment": "optional free-text comment",
  "cancelled": false
}
```

### `send_prompt`
Delivered when the user (directly or via Friday) sends a follow-up prompt to the agent session.
```json
{
  "type": "send_prompt",
  "request_id": "uuid",
  "text": "Now run the test suite and fix any failures.",
  "mode": "follow_up"
}
```
