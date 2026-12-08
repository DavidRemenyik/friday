use std::collections::BTreeMap;

use serde_json::{Value, json};

use super::crypto::{file_id, open, seal};

#[derive(Default)]
pub(super) struct VaultState {
    pub(super) vault_key: Option<[u8; 32]>,
    pub(super) records: BTreeMap<String, String>,
    pub(super) inbox: Vec<(String, String)>,
    pub(super) files: BTreeMap<String, Vec<u8>>,
    pub(super) chats: BTreeMap<String, Value>,
    pub(super) preferences: Option<Value>,
    pub(super) tokens: BTreeMap<String, bool>,
    pub(super) next_id: u64,
}

pub(super) fn route_authed(
    v: &mut VaultState,
    uid: &str,
    key: [u8; 32],
    method: &str,
    path: &str,
    auth: &str,
    body: &[u8],
) -> (&'static str, &'static str, Vec<u8>) {
    match (method, path) {
        ("GET", "/v1/context/ids") => {
            let mut ids: Vec<String> = v.records.keys().cloned().collect();
            for cid in v.chats.keys() {
                ids.push(format!("chat:{cid}"));
            }
            if v.preferences.is_some() {
                ids.push("preferences".to_owned());
            }
            (
                "200 OK",
                "application/json",
                json!({ "ids": ids }).to_string().into_bytes(),
            )
        }
        ("POST", "/v1/context/sync") => apply_sync(v, body),
        ("GET", "/v1/context/inbox") => {
            let items: Vec<Value> = v
                .inbox
                .iter()
                .map(|(id, data)| json!({ "id": id, "data": data }))
                .collect();
            (
                "200 OK",
                "application/json",
                json!({ "items": items }).to_string().into_bytes(),
            )
        }
        ("POST", "/v1/context/inbox/ack") => {
            if let Ok(val) = serde_json::from_slice::<Value>(body)
                && let Some(ids) = val.get("ids").and_then(Value::as_array)
            {
                let drop_ids: Vec<&str> = ids.iter().filter_map(Value::as_str).collect();
                v.inbox.retain(|(id, _)| !drop_ids.contains(&id.as_str()));
            }
            ("200 OK", "application/json", b"{\"ok\":true}".to_vec())
        }
        ("POST", "/v1/context/tokens") => {
            let write = serde_json::from_slice::<Value>(body)
                .ok()
                .and_then(|val| val.get("write").and_then(Value::as_bool))
                .unwrap_or(false);
            v.next_id = v.next_id.saturating_add(1);
            let tok = format!("fri_test_{}", v.next_id);
            v.tokens.insert(tok.clone(), write);
            (
                "200 OK",
                "application/json",
                json!({ "token": tok }).to_string().into_bytes(),
            )
        }
        ("GET", "/v1/context/preferences") => match &v.preferences {
            Some(p) => ("200 OK", "application/json", p.to_string().into_bytes()),
            None => ("404 Not Found", "application/json", b"{}".to_vec()),
        },
        ("PUT", "/v1/context/preferences") => {
            if let Ok(p) = serde_json::from_slice::<Value>(body) {
                v.preferences = Some(p.clone());
                return (
                    "200 OK",
                    "application/json",
                    json!({ "preferences": p }).to_string().into_bytes(),
                );
            }
            ("400 Bad Request", "application/json", b"{}".to_vec())
        }
        ("GET", "/v1/context/chats") => {
            let chats: Vec<Value> = v
                .chats
                .iter()
                .map(|(id, val)| json!({ "id": id, "title": val.get("title") }))
                .collect();
            (
                "200 OK",
                "application/json",
                json!({ "chats": chats }).to_string().into_bytes(),
            )
        }
        ("POST", "/v1/context/task") => {
            let text = serde_json::from_slice::<Value>(body)
                .ok()
                .and_then(|val| {
                    val.get("text")
                        .and_then(Value::as_str)
                        .map(ToOwned::to_owned)
                })
                .unwrap_or_default();
            push_inbox(
                v,
                uid,
                &key,
                &json!({ "tool": "friday_task", "text": text }),
            );
            ("200 OK", "application/json", b"{\"ok\":true}".to_vec())
        }
        ("POST", "/mcp") => handle_mcp(v, uid, &key, auth, body),
        _ => route_dynamic(v, method, path, body),
    }
}

fn route_dynamic(
    v: &mut VaultState,
    method: &str,
    path: &str,
    body: &[u8],
) -> (&'static str, &'static str, Vec<u8>) {
    if let Some(fid) = path.strip_prefix("/v1/context/files/") {
        if method == "PUT" {
            if file_id(body) != fid {
                return ("400 Bad Request", "application/json", b"{}".to_vec());
            }
            v.files.insert(fid.to_owned(), body.to_vec());
            return ("200 OK", "application/json", b"{\"ok\":true}".to_vec());
        }
        if method == "GET" {
            return match v.files.get(fid) {
                Some(data) => ("200 OK", "application/octet-stream", data.clone()),
                None => ("404 Not Found", "application/json", b"{}".to_vec()),
            };
        }
    }
    if let Some(cid) = path.strip_prefix("/v1/context/chats/")
        && method == "PUT"
        && let Ok(val) = serde_json::from_slice::<Value>(body)
    {
        v.chats.insert(cid.to_owned(), val);
        return ("200 OK", "application/json", b"{\"ok\":true}".to_vec());
    }
    ("404 Not Found", "application/json", b"{}".to_vec())
}

fn handle_mcp(
    v: &mut VaultState,
    uid: &str,
    key: &[u8; 32],
    auth: &str,
    body: &[u8],
) -> (&'static str, &'static str, Vec<u8>) {
    let tok = auth.strip_prefix("Bearer ").unwrap_or("");
    let Some(&can_write) = v.tokens.get(tok) else {
        return ("401 Unauthorized", "application/json", b"{}".to_vec());
    };
    let Ok(req) = serde_json::from_slice::<Value>(body) else {
        return ("400 Bad Request", "application/json", b"{}".to_vec());
    };
    let tool = req
        .pointer("/params/name")
        .and_then(Value::as_str)
        .unwrap_or("");
    let args = req
        .pointer("/params/arguments")
        .cloned()
        .unwrap_or_else(|| json!({}));
    match tool {
        "friday_recall" => {
            let q = args
                .get("query")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_lowercase();
            let mut hits = Vec::new();
            for (id, sealed) in &v.records {
                if let Ok(plain) = open(sealed, key, &format!("{uid}|{id}"))
                    && let Ok(text) = String::from_utf8(plain)
                    && q.split_whitespace()
                        .all(|w| text.to_lowercase().contains(w))
                {
                    hits.push(text);
                }
            }
            let out = json!({
                "jsonrpc": "2.0",
                "id": 1,
                "result": { "content": [{ "type": "text", "text": hits.join("\n") }] }
            });
            ("200 OK", "application/json", out.to_string().into_bytes())
        }
        "friday_remember" => {
            if !can_write {
                return ("403 Forbidden", "application/json", b"{}".to_vec());
            }
            let mut entry = args;
            if let Some(map) = entry.as_object_mut() {
                map.insert("tool".to_owned(), json!("friday_remember"));
            }
            push_inbox(v, uid, key, &entry);
            let out = json!({
                "jsonrpc": "2.0",
                "id": 1,
                "result": { "content": [{ "type": "text", "text": "saved" }] }
            });
            ("200 OK", "application/json", out.to_string().into_bytes())
        }
        _ => ("400 Bad Request", "application/json", b"{}".to_vec()),
    }
}

fn apply_sync(v: &mut VaultState, body: &[u8]) -> (&'static str, &'static str, Vec<u8>) {
    if let Ok(val) = serde_json::from_slice::<Value>(body) {
        if let Some(upserts) = val.get("upserts").and_then(Value::as_array) {
            for u in upserts {
                if let (Some(id), Some(data)) = (
                    u.get("id").and_then(Value::as_str),
                    u.get("data").and_then(Value::as_str),
                ) {
                    v.records.insert(id.to_owned(), data.to_owned());
                }
            }
        }
        if let Some(deletes) = val.get("deletes").and_then(Value::as_array) {
            for d in deletes.iter().filter_map(Value::as_str) {
                v.records.remove(d);
                if let Some(cid) = d.strip_prefix("chat:") {
                    v.chats.remove(cid);
                }
            }
        }
    }
    ("200 OK", "application/json", b"{\"ok\":true}".to_vec())
}

fn push_inbox(v: &mut VaultState, uid: &str, key: &[u8; 32], entry: &Value) {
    v.next_id = v.next_id.saturating_add(1);
    let id = format!("inbox:{}", v.next_id);
    if let Ok(plain) = serde_json::to_vec(entry)
        && let Ok(sealed) = seal(&plain, key, &format!("{uid}|{id}"))
    {
        v.inbox.push((id, sealed));
    }
}
