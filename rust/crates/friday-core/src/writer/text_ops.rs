use friday_platform::CharRange;

use super::types::Scope;

pub fn is_blank(text: &str) -> bool {
    text.chars().all(|ch| {
        ch.is_whitespace() || matches!(ch, '\u{200B}' | '\u{200C}' | '\u{200D}' | '\u{FEFF}')
    })
}

pub fn char_range_to_byte_range(text: &str, range: CharRange) -> Option<(usize, usize)> {
    let end_char = range.start.checked_add(range.len)?;
    let mut start_byte = None;
    let mut end_byte = None;
    for (idx, (byte_idx, _)) in text.char_indices().enumerate() {
        if idx == range.start {
            start_byte = Some(byte_idx);
        }
        if idx == end_char {
            end_byte = Some(byte_idx);
            break;
        }
    }
    let total_chars = text.chars().count();
    if range.start == total_chars {
        start_byte = Some(text.len());
    }
    if end_char == total_chars {
        end_byte = Some(text.len());
    }
    Some((start_byte?, end_byte?))
}

pub fn slice_chars(text: &str, range: CharRange) -> Option<&str> {
    let (start, end) = char_range_to_byte_range(text, range)?;
    text.get(start..end)
}

pub fn line_range_at(text: &str, char_pos: usize) -> CharRange {
    let chars: Vec<char> = text.chars().collect();
    let clamped = char_pos.min(chars.len());
    let mut start = clamped;
    while start > 0 {
        let prev = chars.get(start - 1).copied();
        if matches!(prev, Some('\n' | '\r')) {
            break;
        }
        start -= 1;
    }
    let mut end = clamped;
    while end < chars.len() {
        let cur = chars.get(end).copied();
        if matches!(cur, Some('\n' | '\r')) {
            break;
        }
        end += 1;
    }
    CharRange {
        start,
        len: end.saturating_sub(start),
    }
}

pub fn is_ask_line(line: &str) -> bool {
    let trimmed = line.trim_start();
    let Some(rest) = trimmed.strip_prefix("/f") else {
        return false;
    };
    rest.is_empty() || rest.starts_with(char::is_whitespace)
}

pub fn is_draft_unfinished(scope: Scope, before: &str, after: &str) -> bool {
    if scope != Scope::Draft || !after.trim().is_empty() {
        return false;
    }
    before
        .trim_end()
        .chars()
        .last()
        .is_some_and(|ch| ch.is_alphanumeric() || ch == ',')
}

pub fn apply_replacement(original: &str, range: CharRange, text: &str) -> String {
    let Some((start, end)) = char_range_to_byte_range(original, range) else {
        return text.to_owned();
    };
    let mut out = String::with_capacity(original.len().saturating_add(text.len()));
    if let Some(prefix) = original.get(..start) {
        out.push_str(prefix);
    }
    out.push_str(text);
    if let Some(suffix) = original.get(end..) {
        out.push_str(suffix);
    }
    out
}

pub fn format_edit_bar_words(words: &str, app: &str, minutes: u64) -> String {
    let when = if minutes < 1 {
        "just now".to_owned()
    } else {
        format!("{minutes} min ago")
    };
    let in_app = if app.is_empty() {
        String::new()
    } else {
        format!(" in {app}")
    };
    format!(
        "\n\nWhat the user last said or typed in the edit bar {when}{in_app}: \"{words}\". When they ask you to type what they told you, write these words with write_text."
    )
}

pub fn take_chars(text: &str, max_chars: usize) -> String {
    text.chars().take(max_chars).collect()
}
