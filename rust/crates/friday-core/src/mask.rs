use std::sync::LazyLock;

use regex::Regex;

static SECRET_PATTERNS: LazyLock<Vec<Regex>> = LazyLock::new(|| {
    let patterns = [
        r"(?s)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|\z)",
        r"\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b",
        r"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b",
        r"\b(?:gh[pousr]_|github_pat_)[A-Za-z0-9_]{10,}\b",
        r"\bxox[a-zA-Z0-9]*-[A-Za-z0-9-]{10,}\b",
        r"\bAIza[A-Za-z0-9_-]{35}\b",
        r"\bya29\.[A-Za-z0-9_.-]{10,}",
        r"\b[A-Z]{2}\d{2}(?:[ -]?[A-Z0-9]){11,30}\b",
    ];
    patterns
        .into_iter()
        .filter_map(|pattern| Regex::new(pattern).ok())
        .collect()
});

static CARD_PATTERN: LazyLock<Option<Regex>> =
    LazyLock::new(|| Regex::new(r"(?:[0-9][ -]?){12,18}[0-9]").ok());

pub fn mask_secrets(text: &str) -> String {
    let mut result = text.to_owned();
    for regex in &*SECRET_PATTERNS {
        result = regex.replace_all(&result, "[redacted]").into_owned();
    }
    mask_luhn_cards(&result)
}

fn mask_luhn_cards(input: &str) -> String {
    let Some(regex) = CARD_PATTERN.as_ref() else {
        return input.to_owned();
    };
    let bytes = input.as_bytes();
    let mut out = String::with_capacity(input.len());
    let mut cursor = 0;

    for matched in regex.find_iter(input) {
        let start = matched.start();
        let end = matched.end();
        let prev_is_digit = start
            .checked_sub(1)
            .and_then(|i| bytes.get(i))
            .is_some_and(u8::is_ascii_digit);
        let next_is_digit = bytes.get(end).is_some_and(u8::is_ascii_digit);
        if prev_is_digit || next_is_digit || !passes_luhn(matched.as_str()) {
            continue;
        }
        if let Some(prefix) = input.get(cursor..start) {
            out.push_str(prefix);
        }
        out.push_str("[redacted]");
        cursor = end;
    }

    if let Some(tail) = input.get(cursor..) {
        out.push_str(tail);
    }
    out
}

fn passes_luhn(candidate: &str) -> bool {
    let mut total: u32 = 0;
    let mut count: usize = 0;
    for byte in candidate.bytes().rev() {
        if !byte.is_ascii_digit() {
            continue;
        }
        let digit = u32::from(byte - b'0');
        let value = if count % 2 == 0 {
            digit
        } else {
            let doubled = digit * 2;
            if doubled > 9 { doubled - 9 } else { doubled }
        };
        total = total.saturating_add(value);
        count = count.saturating_add(1);
    }
    count >= 13 && total % 10 == 0
}
