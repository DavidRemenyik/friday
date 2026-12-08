use std::collections::BTreeMap;

use jiff::{SignedDuration, Timestamp};
use serde_json::{Map, Value, json};

use crate::error::FridayError;

use super::GoogleCalendar;
use super::browser::{LastOpened, open_event};
use super::event::{BuiltDraft, build_draft};
use super::format::rfc3339_stamp;
use super::summary::summary;
use super::types::LastEvent;

impl GoogleCalendar {
    pub async fn run(&self, name: &str, args: &Value) -> Value {
        if name == "calendar_connect" {
            let account = args
                .get("account")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_lowercase);
            return self.connect(account.as_deref(), None).await;
        }
        if self.accounts().is_empty() {
            return json!({
                "error": "Google Calendar isn't connected. Offer to connect it (calendar_connect). To fix the event Friday just made meanwhile, use calendar_day to open its day in Chrome."
            });
        }
        let outcome = match name {
            "calendar_find" => self.find(args).await,
            "calendar_change" => self.change(args).await,
            _ => self.delete(args).await,
        };
        match outcome {
            Ok(val) => val,
            Err(err) => json!({ "error": format!("Google Calendar: {err}") }),
        }
    }

    pub async fn book(&self, args: &Value) -> Value {
        let now = self.now_ts();
        let zone = self.zone();
        let draft = match build_draft(args, now, &zone) {
            Ok(d) => d,
            Err(msg) => return json!({ "error": msg }),
        };
        let connected = self.accounts();
        if !connected.iter().any(|acc| acc == &draft.account) {
            let reason = if connected.is_empty() {
                "Google Calendar isn't connected".to_owned()
            } else {
                format!(
                    "{} isn't connected to Friday (connected: {})",
                    draft.account,
                    connected.join(", ")
                )
            };
            let mut result = open_event(args, now, &zone, self.browser.as_ref(), &self.last_opened);
            if result.get("error").is_none()
                && let Some(obj) = result.as_object_mut()
            {
                obj.insert(
                    "route".to_owned(),
                    json!(format!(
                        "{reason}, so the filled form is open in Chrome. Friday doesn't save it: the user clicks Save."
                    )),
                );
            }
            return result;
        }
        match self.create(&draft, args).await {
            Ok(val) => val,
            Err(err) => json!({ "error": format!("Google Calendar: {err}") }),
        }
    }

    async fn create(&self, draft: &BuiltDraft, args: &Value) -> Result<Value, FridayError> {
        let cal = self.calendar_name(&draft.account);
        let read_back = if cal.is_empty() {
            draft.say.clone()
        } else {
            format!("{}{cal}.", draft.say.trim_end_matches('.'))
        };
        let notify = args.get("notify").and_then(Value::as_bool);
        if let Some(stop) = self.gate(
            &fingerprint("create", args),
            &format!("{read_back} Save it?"),
            &draft.guests,
            notify,
        ) {
            return Ok(stop);
        }
        let mut body = Map::new();
        body.insert("summary".to_owned(), json!(draft.title));
        body.insert(
            "start".to_owned(),
            json!({
                "dateTime": rfc3339_stamp(draft.start, &draft.zone),
                "timeZone": draft.zone_name,
            }),
        );
        body.insert(
            "end".to_owned(),
            json!({
                "dateTime": rfc3339_stamp(draft.end, &draft.zone),
                "timeZone": draft.zone_name,
            }),
        );
        if !draft.guests.is_empty() {
            let attendees: Vec<Value> =
                draft.guests.iter().map(|e| json!({ "email": e })).collect();
            body.insert("attendees".to_owned(), Value::Array(attendees));
        }
        if let Some(details) = &draft.details {
            body.insert("description".to_owned(), json!(details));
        }
        if let Some(location) = &draft.location {
            body.insert("location".to_owned(), json!(location));
        }
        let send_updates = if notify == Some(true) { "all" } else { "none" };
        let made = self
            .send_api(
                &draft.account,
                "POST",
                "events",
                &[("sendUpdates", send_updates)],
                Some(&Value::Object(body)),
            )
            .await?;
        let id = made
            .get("id")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_owned();
        self.set_last_event(Some(LastEvent {
            id,
            title: draft.title.clone(),
            account: draft.account.clone(),
        }));
        self.set_last_opened(Some(LastOpened {
            title: draft.title.clone(),
            start: draft.start,
            account: draft.account.clone(),
        }));
        let zone = self.zone();
        let last = self.last_event();
        let mut out = json!({
            "done": format!("Saved: {read_back}"),
            "event": summary(&made, &draft.account, &zone, last.as_ref()),
            "next": "Tell the user in one short line it's saved.",
        });
        if !draft.guests.is_empty()
            && let Some(obj) = out.as_object_mut()
        {
            obj.insert("guests_emailed".to_owned(), json!(notify == Some(true)));
        }
        Ok(out)
    }

    pub async fn insert_for_test(
        &self,
        title: &str,
        start: Timestamp,
        minutes: i64,
        account: &str,
    ) -> Result<Value, FridayError> {
        let zone = self.zone();
        let tz_name = zone.iana_name().unwrap_or("UTC");
        let end = start
            .checked_add(SignedDuration::from_mins(minutes))
            .unwrap_or(start);
        let body = json!({
            "summary": title,
            "start": { "dateTime": rfc3339_stamp(start, &zone), "timeZone": tz_name },
            "end": { "dateTime": rfc3339_stamp(end, &zone), "timeZone": tz_name },
        });
        self.send_api(
            account,
            "POST",
            "events",
            &[("sendUpdates", "none")],
            Some(&body),
        )
        .await
    }
}

pub(super) fn fingerprint(prefix: &str, args: &Value) -> String {
    let mut sorted = BTreeMap::new();
    if let Some(map) = args.as_object() {
        for (k, v) in map {
            if k != "notify" {
                sorted.insert(k.as_str(), v);
            }
        }
    }
    let body = sorted
        .into_iter()
        .map(|(k, v)| format!("{k}={v}"))
        .collect::<Vec<_>>()
        .join("|");
    format!("{prefix} {body}")
}
