pub const LIVE_MODEL: &str = "gemini-4-live";
pub const WORKER_MODEL: &str = "gemini-4-hydrogen";
pub const DRAW_MODEL: &str = "gemini-3.8-flash";
pub const MEMORY_MODEL: &str = "gemini-3.5-flash-lite";
pub const SUBAGENT_MODEL: &str = "gemini-4-neon";
pub const OMO_CHATGPT_MODEL: &str = "gpt-6-luna";
pub const OMO_CHATGPT_FAST_MODEL: &str = "gpt-6-luna-fast";
pub const OMO_CLAUDE_MODEL: &str = "claude-sonnet-5-5";
pub const OMO_CLAUDE_FAST_MODEL: &str = "claude-haiku-5-5";
pub const WRITER_MODEL: &str = "gemini-3.5-flash-lite";

pub const VOICES: &[&str] = &["Aoede", "Kore", "Leda", "Puck", "Charon", "Fenrir"];

pub const OMO_CHATGPT_URL: &str = "https://chatgpt.com/backend-api/codex/responses";
pub const OMO_CHATGPT_TOKEN_URL: &str = "https://auth.openai.com/oauth/token";
pub const DEFAULT_GATEWAY_URL: &str = "https://gateway.friday.vastveit.dev";
pub const DEFAULT_CONTEXT_URL: &str = "https://context.friday.vastveit.dev";
pub const DEFAULT_TESTFLIGHT_URL: &str = "https://testflight.apple.com/join/wg38agYN";
pub const DEFAULT_UPDATE_URL: &str = "https://friday.vastveit.dev/download/latest.json";
pub const DEFAULT_REPO_URL: &str = "https://github.com/kristianvast/friday";

pub const DEFAULT_TEAM_ID: &str = "CVJWS3US42";
pub const DEFAULT_FIREBASE_API_KEY: &str = "AIzaSyBOFFWj9kmKo8rGsPKNRG9eu3t_eOhTa54";
pub const CODING_PORT: u16 = 47219;

pub const DEFAULT_WRITER_EDIT_RULES: &str = "\
- scope selection (text is highlighted, from a tap or the edit bar): replace; text is the rewritten highlight only,
  following the instruction if one is given.
- scope edit: replace; text is the whole draft changed as the instruction says, or the text the instruction asks
  for when the field is empty. When the field is blank and the instruction reads as the user's own message to
  whoever reads this field (a prompt for an agent, a chat message, an email), not a request to Friday, text is
  that message in the user's own words, cleaned up; in an agent's or a chat's input, \"you\" means that recipient.
- Write the way the user would type it: plain, simple words in their own tone, never more formal, longer or more
  polished than asked.";

pub const DEFAULT_WRITER_TAP_RULES: &str = "\
- scope ask: replace; text is the answer to the /f line and replaces that line only.
- scope reply: replace; text is the user's next reply to the conversation, message or page shown in window or the
  image. When no message is waiting, answer the latest visible one, or write the user's likely next message for
  what is on screen. Leave out any fact you cannot see instead of inventing it.
- scope draft and the field is a request to you (a message addressed to Friday, or an instruction describing text
  to produce): replace; text is the requested text.
- scope draft and draft_ends_unfinished is true: insert; text is only the words that finish the sentence the user
  started, beginning with a space if one is needed. Do not repeat, correct or rephrase what is written.
- scope draft otherwise: replace; text is the same draft with spelling, grammar and clarity fixed. Ambiguous cases
  are drafts.
- Sound like the user: plain, simple words in their own tone, never more formal or polished than they write.";
