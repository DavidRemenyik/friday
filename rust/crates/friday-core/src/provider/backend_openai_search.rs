use std::sync::LazyLock;
use std::time::Duration;

use friday_setup::prompts;
use regex::Regex;
use serde_json::{Value, json};
use url::Url;

use super::error::ProviderError;
use super::http::check_http;
use super::types::{Backend, OPENAI_SEARCH_MODEL, ProviderSnapshot};

static CITE_RE: LazyLock<Option<Regex>> =
    LazyLock::new(|| Regex::new(r"\s*\(\[[^\]]*\]\([^)]*\)\)").ok());

pub async fn web_search(
    http: &reqwest::Client,
    query: &str,
    snapshot: &ProviderSnapshot,
) -> Result<Value, ProviderError> {
    if snapshot.backend != Backend::OpenAI || snapshot.text_key.is_empty() {
        return Err(ProviderError::new(
            "Web search needs your OpenAI API key in Account settings.",
        ));
    }
    let url = Url::parse(&format!(
        "{}/responses",
        snapshot.openai_base.trim_end_matches('/')
    ))
    .map_err(|_| ProviderError::new("Invalid OpenAI URL"))?;
    let payload = json!({
        "model": OPENAI_SEARCH_MODEL,
        "reasoning": { "effort": "low" },
        "tools": [{ "type": "web_search" }],
        "instructions": prompts::WEB_SEARCH,
        "input": query,
    });
    let response = http
        .post(url)
        .timeout(Duration::from_secs(60))
        .header(reqwest::header::CONTENT_TYPE, "application/json")
        .header(
            reqwest::header::AUTHORIZATION,
            format!("Bearer {}", snapshot.text_key.expose()),
        )
        .json(&payload)
        .send()
        .await
        .map_err(|err| ProviderError::new(format!("OpenAI search failed: {err}")))?;
    let status = response.status().as_u16();
    let data = response
        .bytes()
        .await
        .map(|b| b.to_vec())
        .map_err(|err| ProviderError::new(format!("OpenAI search read failed: {err}")))?;
    check_http(status, &data, "OpenAI")?;
    let reply: Value = serde_json::from_slice(&data)
        .map_err(|_| ProviderError::new("OpenAI returned an unreadable search reply"))?;
    let mut answer = String::new();
    let mut sources: Vec<String> = Vec::new();
    if let Some(outputs) = reply.get("output").and_then(Value::as_array) {
        for item in outputs {
            if item.get("type").and_then(Value::as_str) != Some("message") {
                continue;
            }
            if let Some(contents) = item.get("content").and_then(Value::as_array) {
                for content in contents {
                    if let Some(t) = content.get("text").and_then(Value::as_str) {
                        answer.push_str(t);
                    }
                    if let Some(notes) = content.get("annotations").and_then(Value::as_array) {
                        for note in notes {
                            if let Some(link) = note.get("url").and_then(Value::as_str)
                                && !sources.iter().any(|s| s == link)
                            {
                                sources.push(link.to_owned());
                            }
                        }
                    }
                }
            }
        }
    }
    if let Some(re) = CITE_RE.as_ref() {
        answer = re.replace_all(&answer, "").into_owned();
    }
    if answer.is_empty() {
        return Err(ProviderError::new("The web search found nothing."));
    }
    sources.truncate(5);
    Ok(json!({ "ok": true, "answer": answer, "sources": sources }))
}
