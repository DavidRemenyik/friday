use friday_platform::{CharRange, FieldText, TextField, WriteMode};

use super::ports::FieldClipboard;
use super::text_ops::apply_replacement;
use super::types::{DeliverOutcome, WriterError, WriterTarget};

pub fn snapshot_focused(field: &dyn TextField) -> Result<WriterTarget, WriterError> {
    let focused = field
        .focused()
        .map_err(|err| WriterError::Delivery(err.to_string()))?
        .ok_or(WriterError::NoField)?;
    if focused.secure {
        return Err(WriterError::PasswordField);
    }
    Ok(target_from_field(focused))
}

pub fn target_from_field(field: FieldText) -> WriterTarget {
    let total_chars = field.text.chars().count();
    let start = field.selection.start.min(total_chars);
    let len = field.selection.len.min(total_chars.saturating_sub(start));
    WriterTarget {
        app: field.app,
        text: field.text,
        selection: CharRange { start, len },
        bounds: field.bounds,
        paste: false,
        secure: field.secure,
    }
}

pub fn focus_matches(target: &WriterTarget, current: &FieldText) -> bool {
    if current.secure || current.app != target.app {
        return false;
    }
    if let (Some(a), Some(b)) = (target.bounds, current.bounds) {
        let same_bounds = (a.x - b.x).abs() < 2.0
            && (a.y - b.y).abs() < 2.0
            && (a.width - b.width).abs() < 2.0
            && (a.height - b.height).abs() < 2.0;
        if !same_bounds {
            return false;
        }
    }
    target.paste || current.text == target.text
}

pub fn deliver_text(
    field: &dyn TextField,
    clipboard: &dyn FieldClipboard,
    target: &WriterTarget,
    range: CharRange,
    text: &str,
) -> Result<DeliverOutcome, WriterError> {
    let copied = || {
        let _written = clipboard.write_text(text);
        DeliverOutcome::CopiedToClipboard
    };

    let Ok(Some(current)) = field.focused() else {
        return Ok(copied());
    };
    if !focus_matches(target, &current) {
        return Ok(copied());
    }

    if target.paste {
        return match field.write(text, WriteMode::Insert) {
            Ok(()) => Ok(DeliverOutcome::Applied),
            Err(_) => Ok(copied()),
        };
    }

    let expected = apply_replacement(&target.text, range, text);
    if expected == target.text {
        return Ok(DeliverOutcome::Applied);
    }

    let total_chars = target.text.chars().count();
    let is_whole = range.start == 0 && range.len == total_chars;

    let write_result = if is_whole {
        field.write(text, WriteMode::ReplaceAll)
    } else if range == target.selection {
        match field.write(text, WriteMode::Insert) {
            Ok(()) => {
                if confirmed(field, target, &expected) {
                    return Ok(DeliverOutcome::Applied);
                }
                field.write(&expected, WriteMode::ReplaceAll)
            }
            Err(_) => field.write(&expected, WriteMode::ReplaceAll),
        }
    } else {
        field.write(&expected, WriteMode::ReplaceAll)
    };

    if write_result.is_ok() && confirmed(field, target, &expected) {
        return Ok(DeliverOutcome::Applied);
    }
    Ok(copied())
}

fn confirmed(field: &dyn TextField, target: &WriterTarget, expected: &str) -> bool {
    let Ok(Some(now)) = field.focused() else {
        return false;
    };
    if now.secure || now.app != target.app {
        return false;
    }
    now.text == expected || now.text != target.text
}
