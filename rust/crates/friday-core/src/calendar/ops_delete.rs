use serde_json::{Value, json};

use crate::connections::turns::rfc3986_encode;
use crate::error::FridayError;

use super::GoogleCalendar;
use super::format::spoken;
use super::summary::{others, times};

impl GoogleCalendar {
    pub async fn delete(&self, args: &Value) -> Result<Value, FridayError> {
        let id = args.get("id").and_then(Value::as_str).unwrap_or("").trim();
        if id.is_empty() {
            return Ok(json!({ "error": "Pass the event id from calendar_find." }));
        }
        let account_arg = args.get("account").and_then(Value::as_str).unwrap_or("");
        let (event, account) = self.locate(id, account_arg).await?;
        let zone = self.zone();
        let title = event
            .get("summary")
            .and_then(Value::as_str)
            .unwrap_or("(no title)");
        let when_part =
            times(&event, &zone).map_or_else(|| "all day".to_owned(), |(s, e, z)| spoken(s, e, &z));
        let when = format!("{when_part}{}", self.calendar_name(&account));
        let guests: Vec<String> = others(&event)
            .into_iter()
            .filter_map(|att| att.get("email").and_then(Value::as_str).map(str::to_owned))
            .collect();
        let notify = args.get("notify").and_then(Value::as_bool);
        if let Some(stop) = self.gate(
            &format!("delete {account} {id}"),
            &format!("Delete “{title}”, {when}?"),
            &guests,
            notify,
        ) {
            return Ok(stop);
        }
        let send_updates = if notify == Some(true) { "all" } else { "none" };
        let _empty = self
            .send_api(
                &account,
                "DELETE",
                &format!("events/{}", rfc3986_encode(id)),
                &[("sendUpdates", send_updates)],
                None,
            )
            .await?;
        if self
            .last_event()
            .is_some_and(|last| last.id == id && last.account == account)
        {
            self.set_last_event(None);
        }
        Ok(json!({
            "done": format!("Deleted “{title}”, {when}"),
            "guests_emailed": notify == Some(true) && !guests.is_empty(),
        }))
    }
}
