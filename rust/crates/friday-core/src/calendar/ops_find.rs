use jiff::tz::TimeZone;
use jiff::{SignedDuration, Timestamp};
use serde_json::{Value, json};

use crate::error::FridayError;

use super::GoogleCalendar;
use super::format::{parse_local, spoken};
use super::summary::{others, summary, times};
use super::types::LastEvent;

impl GoogleCalendar {
    pub async fn find(&self, args: &Value) -> Result<Value, FridayError> {
        let zone = self.zone();
        let text = |key: &str| args.get(key).and_then(Value::as_str).unwrap_or("").trim();
        if args.get("last").and_then(Value::as_bool) == Some(true) {
            return self.find_last(&zone).await;
        }
        let connected = self.accounts();
        let named = text("account").to_lowercase();
        if !named.is_empty() && !connected.iter().any(|acc| acc == &named) {
            return Ok(json!({
                "error": format!(
                    "{named} isn't connected to Friday. Connected: {}. Offer to connect it (calendar_connect).",
                    connected.join(", ")
                )
            }));
        }
        let searched = if named.is_empty() {
            connected
        } else {
            vec![named]
        };
        let (from, to) = match parse_find_window(args, self.now_ts(), &zone) {
            Ok(window) => window,
            Err(err_json) => return Ok(err_json),
        };
        let query = (!text("query").is_empty()).then(|| text("query"));
        let mut found: Vec<(Value, String)> = Vec::new();
        for account in &searched {
            for event in self.list_events(account, from, to, query).await? {
                found.push((event, account.clone()));
            }
        }
        found.sort_by_key(|(ev, _)| times(ev, &zone).map_or(Timestamp::MIN, |(s, _, _)| s));
        let guest = text("guest").to_lowercase();
        if !guest.is_empty() {
            found.retain(|(event, _)| matches_guest(event, &guest));
        }
        let last = self.last_event();
        if let Some(ref last_ev) = last
            && let Some(pos) = found.iter().position(|(ev, acc)| {
                ev.get("id").and_then(Value::as_str) == Some(last_ev.id.as_str())
                    && acc == &last_ev.account
            })
        {
            let item = found.remove(pos);
            found.insert(0, item);
        }
        if found.is_empty() {
            let suffix = if searched.len() > 1 {
                " on any connected calendar"
            } else {
                ""
            };
            return Ok(json!({
                "events": [],
                "note": format!("Nothing matched between {}{suffix}. Say so.", spoken(from, to, &zone)),
            }));
        }
        let summaries: Vec<Value> = found
            .iter()
            .take(5)
            .map(|(ev, acc)| summary(ev, acc, &zone, last.as_ref()))
            .collect();
        let mut out = json!({ "events": summaries });
        if found.len() > 1
            && let Some(obj) = out.as_object_mut()
        {
            obj.insert(
                "note".to_owned(),
                json!(format!(
                    "{} events match. Read them out and ask which one.",
                    found.len()
                )),
            );
        }
        Ok(out)
    }

    async fn find_last(&self, zone: &TimeZone) -> Result<Value, FridayError> {
        if let Some(last) = self.last_event()
            && let Ok(event) = self.get_event(&last.id, &last.account).await
            && event.get("status").and_then(Value::as_str) != Some("cancelled")
        {
            return Ok(json!({ "events": [summary(&event, &last.account, zone, Some(&last))] }));
        }
        let Some(made) = self.last_opened() else {
            return Ok(json!({
                "error": "Friday hasn't made or changed an event this session. Ask which one."
            }));
        };
        let account = made.account.to_lowercase();
        if !self.accounts().iter().any(|acc| acc == &account) {
            return Ok(json!({
                "error": format!(
                    "The event Friday opened is on {account}, which isn't connected to Friday. Offer to connect it, or use calendar_day."
                )
            }));
        }
        let from = made
            .start
            .checked_sub(SignedDuration::from_secs(60))
            .unwrap_or(made.start);
        let to = made
            .start
            .checked_add(SignedDuration::from_secs(60))
            .unwrap_or(made.start);
        let events = self.list_events(&account, from, to, None).await?;
        let picked = events
            .iter()
            .find(|ev| ev.get("summary").and_then(Value::as_str) == Some(made.title.as_str()))
            .or_else(|| events.first());
        let Some(event) = picked else {
            return Ok(json!({
                "error": format!(
                    "The event Friday opened ({}) isn't on the calendar: it may not have been saved.",
                    made.title
                )
            }));
        };
        let last = LastEvent {
            id: event
                .get("id")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned(),
            title: event
                .get("summary")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned(),
            account: account.clone(),
        };
        self.set_last_event(Some(last.clone()));
        Ok(json!({ "events": [summary(event, &account, zone, Some(&last))] }))
    }

    pub(super) async fn locate(
        &self,
        id: &str,
        named: &str,
    ) -> Result<(Value, String), FridayError> {
        let named = named.trim().to_lowercase();
        let connected = self.accounts();
        if !named.is_empty() {
            if !connected.iter().any(|acc| acc == &named) {
                return Err(FridayError::new(format!(
                    "{named} isn't connected to Friday"
                )));
            }
            return Ok((self.get_event(id, &named).await?, named));
        }
        let mut order = connected;
        if let Some(last) = self.last_event()
            && last.id == id
            && let Some(pos) = order.iter().position(|acc| acc == &last.account)
        {
            let acc = order.remove(pos);
            order.insert(0, acc);
        }
        let mut failure: Option<FridayError> = None;
        for account in order {
            match self.get_event(id, &account).await {
                Ok(ev) => return Ok((ev, account)),
                Err(err) => failure = Some(err),
            }
        }
        Err(failure.unwrap_or_else(|| FridayError::new("not connected")))
    }
}

fn parse_find_window(
    args: &Value,
    now: Timestamp,
    zone: &TimeZone,
) -> Result<(Timestamp, Timestamp), Value> {
    let text = |key: &str| args.get(key).and_then(Value::as_str).unwrap_or("").trim();
    let mut from = now
        .checked_sub(SignedDuration::from_secs(86_400))
        .unwrap_or(now);
    let mut to = now
        .checked_add(SignedDuration::from_secs(14 * 86_400))
        .unwrap_or(now);
    let day_text = text("day");
    if !day_text.is_empty() {
        let Some(day) = parse_local(&format!("{day_text}T00:00"), zone, false) else {
            return Err(json!({ "error": "day must be YYYY-MM-DD." }));
        };
        from = day;
        to = day
            .checked_add(SignedDuration::from_secs(86_400))
            .unwrap_or(day);
    }
    if !text("from").is_empty() {
        let Some(date) = parse_local(text("from"), zone, false) else {
            return Err(json!({ "error": "from must be YYYY-MM-DDTHH:MM." }));
        };
        from = date;
    }
    if !text("to").is_empty() {
        let Some(date) = parse_local(text("to"), zone, false) else {
            return Err(json!({ "error": "to must be YYYY-MM-DDTHH:MM." }));
        };
        to = date;
    }
    Ok((from, to))
}

fn matches_guest(event: &Value, guest: &str) -> bool {
    others(event).into_iter().any(|att| {
        att.get("email")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_lowercase()
            .contains(guest)
            || att
                .get("displayName")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_lowercase()
                .contains(guest)
    })
}
