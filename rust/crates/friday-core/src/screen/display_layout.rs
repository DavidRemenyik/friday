use friday_platform::{Display, DisplayId, Rect};
use serde_json::{Value, json};

#[derive(Debug, Clone, PartialEq)]
pub struct DisplayInfo {
    pub id: DisplayId,
    pub number: usize,
    pub name: String,
    pub bounds: Rect,
    pub scale: f64,
    pub summary: String,
}

pub fn describe_displays(raw: &[Display]) -> Vec<DisplayInfo> {
    let mut sorted: Vec<&Display> = raw.iter().collect();
    sorted.sort_by(|a, b| a.bounds.x.total_cmp(&b.bounds.x));
    let main = sorted
        .iter()
        .find(|d| {
            d.bounds.x <= 0.0
                && d.bounds.x + d.bounds.width > 0.0
                && d.bounds.y <= 0.0
                && d.bounds.y + d.bounds.height > 0.0
        })
        .or_else(|| sorted.first())
        .copied();
    let main_id = main.map(|m| m.id);
    let main_center = main.map_or((0.0, 0.0), |m| {
        (
            m.bounds.x + m.bounds.width / 2.0,
            m.bounds.y + m.bounds.height / 2.0,
        )
    });
    sorted
        .into_iter()
        .enumerate()
        .map(|(idx, d)| {
            let number = idx + 1;
            let place = if Some(d.id) == main_id {
                "main"
            } else {
                let dx = (d.bounds.x + d.bounds.width / 2.0) - main_center.0;
                let dy = (d.bounds.y + d.bounds.height / 2.0) - main_center.1;
                if dx.abs() >= dy.abs() {
                    if dx < 0.0 {
                        "left of the main one"
                    } else {
                        "right of the main one"
                    }
                } else if dy < 0.0 {
                    "above the main one"
                } else {
                    "below the main one"
                }
            };
            let summary = format!("screen {number}: {}, {place}", d.name);
            DisplayInfo {
                id: d.id,
                number,
                name: d.name.clone(),
                bounds: d.bounds,
                scale: d.scale,
                summary,
            }
        })
        .collect()
}

pub(super) fn no_screen_error(number: i32, list: &[DisplayInfo]) -> Value {
    let summaries = list
        .iter()
        .map(|d| d.summary.as_str())
        .collect::<Vec<_>>()
        .join("; ");
    json!({ "error": format!("There is no screen {number}; screens: {summaries}") })
}
