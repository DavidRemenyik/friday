use friday_platform::CharRange;
use serde_json::{Value, json};

use crate::mask::mask_secrets;

use super::text_ops::{
    is_ask_line, is_blank, is_draft_unfinished, line_range_at, slice_chars, take_chars,
};
use super::types::{
    ClarifyTurn, Generation, MAX_CLARIFY_ROUNDS, Replacement, Scope, WriterError, WriterRequest,
    WriterTarget,
};

pub fn classify_request(
    target: WriterTarget,
    instruction: Option<String>,
    dictated: bool,
    clarifications: Vec<ClarifyTurn>,
) -> WriterRequest {
    let total_chars = target.text.chars().count();
    let line = line_range_at(&target.text, target.selection.start);
    let line_text = slice_chars(&target.text, line).unwrap_or("");
    let (scope, range) = if target.selection.len > 0 {
        (Scope::Selection, target.selection)
    } else if instruction.is_some() {
        (
            Scope::Edit,
            CharRange {
                start: 0,
                len: total_chars,
            },
        )
    } else if is_ask_line(line_text) {
        (Scope::Ask, line)
    } else {
        let scope = if is_blank(&target.text) {
            Scope::Reply
        } else {
            Scope::Draft
        };
        (
            scope,
            CharRange {
                start: 0,
                len: total_chars,
            },
        )
    };
    WriterRequest {
        target,
        instruction,
        dictated,
        scope,
        range,
        clarifications,
    }
}

#[derive(Debug, Clone)]
pub struct PayloadContext<'a> {
    pub request: &'a WriterRequest,
    pub window_text: &'a str,
    pub memory_text: &'a str,
    pub style_text: &'a str,
}

pub fn build_payload(ctx: &PayloadContext<'_>) -> (Value, bool, bool) {
    let req = ctx.request;
    let target = &req.target;
    let field_empty = !target.paste && is_blank(&target.text);
    let total_chars = target.text.chars().count();
    let sel_start = target.selection.start.min(total_chars);
    let sel_len = target
        .selection
        .len
        .min(total_chars.saturating_sub(sel_start));
    let before = slice_chars(
        &target.text,
        CharRange {
            start: 0,
            len: sel_start,
        },
    )
    .unwrap_or("");
    let selected = slice_chars(
        &target.text,
        CharRange {
            start: sel_start,
            len: sel_len,
        },
    )
    .unwrap_or("");
    let after = slice_chars(
        &target.text,
        CharRange {
            start: sel_start.saturating_add(sel_len),
            len: total_chars.saturating_sub(sel_start.saturating_add(sel_len)),
        },
    )
    .unwrap_or("");

    let m_before = mask_secrets(before);
    let m_selected = mask_secrets(selected);
    let m_after = mask_secrets(after);
    let m_whole = mask_secrets(&target.text);
    let split_safe = format!("{m_before}{m_selected}{m_after}") == m_whole;

    let unfinished = is_draft_unfinished(req.scope, before, after);
    let can_clarify = req.clarifications.len() < MAX_CLARIFY_ROUNDS;
    let clarify_json: Vec<Value> = req
        .clarifications
        .iter()
        .map(|turn| {
            json!({
                "question": mask_secrets(&turn.question),
                "answer": mask_secrets(&turn.answer),
            })
        })
        .collect();

    let field_value = if field_empty {
        String::new()
    } else if split_safe {
        format!("{m_before}⟦caret⟧{m_selected}{m_after}")
    } else {
        m_whole
    };
    let selection_value = if split_safe {
        m_selected
    } else {
        "[redacted]".to_owned()
    };

    let payload = json!({
        "scope": req.scope.as_str(),
        "app": target.app,
        "field_empty": field_empty,
        "field_unreadable": target.paste,
        "input": mask_secrets(req.instruction.as_deref().unwrap_or("")),
        "dictated": req.dictated,
        "draft_ends_unfinished": unfinished,
        "can_clarify": can_clarify,
        "clarifications": clarify_json,
        "field": field_value,
        "selection": selection_value,
        "window": mask_secrets(ctx.window_text),
        "memory": mask_secrets(ctx.memory_text),
        "style": mask_secrets(ctx.style_text),
    });
    (payload, unfinished, can_clarify)
}

pub fn parse_generation(
    reply: &Value,
    req: &WriterRequest,
    unfinished: bool,
    can_clarify: bool,
) -> Result<Generation, WriterError> {
    let op = reply.get("operation").and_then(Value::as_str).unwrap_or("");
    if op == "clarify" {
        let question = reply
            .get("text")
            .and_then(Value::as_str)
            .map_or("", str::trim);
        if can_clarify && !question.is_empty() {
            return Ok(Generation::Clarify(take_chars(question, 160)));
        }
        let msg = if question.is_empty() {
            "Need more detail to write this.".to_owned()
        } else {
            take_chars(question, 80)
        };
        return Err(WriterError::ClarifyLimit(msg));
    }
    if op == "none" {
        let reason = reply
            .get("text")
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
            .map_or_else(
                || "Nothing here to write.".to_owned(),
                |s| take_chars(s, 60),
            );
        return Err(WriterError::NothingToWrite(reason));
    }
    let allow_insert = matches!(req.scope, Scope::Draft | Scope::Edit) || req.target.paste;
    let valid_op = op == "replace" || (op == "insert" && allow_insert);
    let Some(text) = reply.get("text").and_then(Value::as_str) else {
        return Err(WriterError::BadOperation);
    };
    if !valid_op {
        return Err(WriterError::BadOperation);
    }
    if unfinished
        && op == "replace"
        && text.starts_with(&req.target.text)
        && text.chars().count() > req.target.text.chars().count()
    {
        let suffix = text
            .strip_prefix(&req.target.text)
            .unwrap_or(text)
            .to_owned();
        return Ok(Generation::Replace(Replacement {
            text: suffix,
            insert: true,
            erase: 0,
        }));
    }
    let erase = if req.target.paste && op == "replace" {
        reply
            .get("typed")
            .and_then(Value::as_str)
            .map_or(0, |s| s.chars().count())
    } else {
        0
    };
    Ok(Generation::Replace(Replacement {
        text: text.to_owned(),
        insert: op == "insert",
        erase,
    }))
}
