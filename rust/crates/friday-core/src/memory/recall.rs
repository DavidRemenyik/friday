use std::collections::{HashMap, HashSet};

use crate::memory::error::Item;
use crate::memory::format::{take_chars, term_counts, tokenize};

const BM25_K1: f64 = 1.5;
const BM25_B: f64 = 0.75;
const MIN_PASSIVE_SCORE: f64 = 0.9;
const PASSIVE_BUDGET_CHARS: usize = 1250;
const MAX_LINKED_NOTES: usize = 2;

#[derive(Debug, Clone)]
pub struct IndexedDoc {
    pub item: Item,
    pub title_terms: HashMap<String, usize>,
    pub body_terms: HashMap<String, usize>,
    pub length: usize,
}

impl IndexedDoc {
    pub fn from_item(item: Item) -> Self {
        let title_terms = term_counts(&item.title);
        let body_terms = term_counts(&item.text);
        let body_len: usize = body_terms.values().copied().sum();
        let title_len: usize = title_terms.values().copied().sum();
        let length = body_len.saturating_add(title_len.saturating_mul(3)).max(1);
        Self {
            item,
            title_terms,
            body_terms,
            length,
        }
    }
}

pub fn scored_search(docs: &[IndexedDoc], query: &str, limit: usize) -> Vec<(Item, f64)> {
    let query_terms = tokenize(query);
    if query_terms.is_empty() || docs.is_empty() || limit == 0 {
        return Vec::new();
    }

    #[expect(
        clippy::cast_precision_loss,
        reason = "memory document counts fit accurately in f64"
    )]
    let n = docs.len() as f64;
    let total_len: usize = docs.iter().map(|d| d.length).sum();
    #[expect(
        clippy::cast_precision_loss,
        reason = "document token lengths fit accurately in f64"
    )]
    let safe_avg_len = (total_len as f64 / n).max(1.0);

    let unique_terms: HashSet<&str> = query_terms.iter().map(String::as_str).collect();
    let mut idf_by_term: HashMap<&str, f64> = HashMap::with_capacity(unique_terms.len());
    for term in unique_terms {
        let count = docs.iter().filter(|doc| doc_matches(doc, term)).count();
        if count > 0 {
            #[expect(
                clippy::cast_precision_loss,
                reason = "document frequencies fit accurately in f64"
            )]
            let df = count as f64;
            let idf = ((n - df + 0.5) / (df + 0.5) + 1.0).ln();
            idf_by_term.insert(term, idf);
        }
    }

    let mut scored: Vec<(Item, f64)> = Vec::new();
    for doc in docs {
        #[expect(
            clippy::cast_precision_loss,
            reason = "document token length fits accurately in f64"
        )]
        let length_norm = BM25_K1 * (1.0 - BM25_B + BM25_B * (doc.length as f64) / safe_avg_len);
        let mut score = 0.0;
        for term in &query_terms {
            let Some(&idf) = idf_by_term.get(term.as_str()) else {
                continue;
            };
            let tf = term_freq(&doc.title_terms, term) * 3.0 + term_freq(&doc.body_terms, term);
            if tf > 0.0 {
                score += idf * (tf * (BM25_K1 + 1.0) / (tf + length_norm));
            }
        }
        if score > 0.0 {
            scored.push((doc.item.clone(), score));
        }
    }

    scored.sort_by(|a, b| {
        b.1.total_cmp(&a.1)
            .then_with(|| b.0.updated.total_cmp(&a.0.updated))
    });
    scored.truncate(limit);
    scored
}

fn doc_matches(doc: &IndexedDoc, term: &str) -> bool {
    term_freq(&doc.title_terms, term) > 0.0 || term_freq(&doc.body_terms, term) > 0.0
}

fn term_freq(counts: &HashMap<String, usize>, term: &str) -> f64 {
    if let Some(&exact) = counts.get(term) {
        #[expect(
            clippy::cast_precision_loss,
            reason = "term frequencies fit accurately in f64"
        )]
        return exact as f64;
    }
    if term.chars().count() < 3 {
        return 0.0;
    }
    let mut total = 0.0;
    for (key, &count) in counts {
        if key.starts_with(term) {
            #[expect(
                clippy::cast_precision_loss,
                reason = "term frequencies fit accurately in f64"
            )]
            {
                total += (count as f64) * 0.7;
            }
        }
    }
    total
}

pub fn linked_notes<F, S: std::hash::BuildHasher>(
    docs: &[IndexedDoc],
    hits: &[Item],
    excluding: &HashSet<String, S>,
    surprise: bool,
    pick_index: F,
) -> Vec<(Item, &'static str)>
where
    F: FnOnce(usize) -> usize,
{
    if hits.is_empty() {
        return Vec::new();
    }
    let by_id: HashMap<&str, &Item> = docs.iter().map(|d| (d.item.id.as_str(), &d.item)).collect();
    let mut taken: HashSet<&str> = excluding.iter().map(String::as_str).collect();
    for hit in hits {
        taken.insert(hit.id.as_str());
    }

    let mut linked: Vec<&Item> = Vec::new();
    for id in hits.iter().flat_map(|h| h.links.iter()) {
        if linked.len() >= MAX_LINKED_NOTES {
            break;
        }
        if taken.contains(id.as_str()) {
            continue;
        }
        if let Some(&item) = by_id.get(id.as_str()) {
            linked.push(item);
            taken.insert(item.id.as_str());
        }
    }

    let mut result: Vec<(Item, &'static str)> = linked
        .iter()
        .map(|item| ((*item).clone(), "linked"))
        .collect();

    if surprise {
        let candidates: Vec<&Item> = linked
            .iter()
            .flat_map(|item| item.links.iter())
            .filter(|id| !taken.contains(id.as_str()))
            .filter_map(|id| by_id.get(id.as_str()).copied())
            .collect();
        if !candidates.is_empty() {
            let idx = pick_index(candidates.len()) % candidates.len();
            if let Some(&far) = candidates.get(idx) {
                if result.len() == MAX_LINKED_NOTES {
                    result.pop();
                }
                result.push((far.clone(), "surprise"));
            }
        }
    }
    result
}

pub fn passive_recall_with<F, S: std::hash::BuildHasher>(
    docs: &[IndexedDoc],
    query: &str,
    excluding: &mut HashSet<String, S>,
    limit: usize,
    surprise: bool,
    pick_index: F,
) -> String
where
    F: FnOnce(usize) -> usize,
{
    let trimmed = query.trim();
    if tokenize(trimmed).is_empty() || limit == 0 {
        return String::new();
    }

    let hits: Vec<Item> = scored_search(docs, trimmed, limit.saturating_add(excluding.len()))
        .into_iter()
        .filter(|(item, score)| *score >= MIN_PASSIVE_SCORE && !excluding.contains(&item.id))
        .take(limit)
        .map(|(item, _)| item)
        .collect();

    let mut lines = Vec::with_capacity(hits.len());
    for hit in &hits {
        excluding.insert(hit.id.clone());
        let snippet = take_chars(&hit.text, 220);
        lines.push(format!(
            "- [{} \u{00B7} {}] {}: {snippet}",
            hit.kind, hit.id, hit.title
        ));
    }

    let mut linked_lines = Vec::new();
    for (item, label) in linked_notes(docs, &hits, excluding, surprise, pick_index) {
        excluding.insert(item.id.clone());
        let snippet = take_chars(&item.text, 160);
        linked_lines.push(format!(
            "- [{label} \u{00B7} {} \u{00B7} {}] {}: {snippet}",
            item.kind, item.id, item.title
        ));
    }

    let mut kept = Vec::new();
    let mut used = 0usize;
    for line in lines.into_iter().chain(linked_lines) {
        let len = line.chars().count();
        if used.saturating_add(len) < PASSIVE_BUDGET_CHARS {
            kept.push(line);
            used = used.saturating_add(len).saturating_add(1);
        }
    }
    if kept.is_empty() {
        return String::new();
    }
    friday_setup::prompts::recalled(&kept.join("\n"))
}

pub fn default_surprise() -> bool {
    getrandom::u32().is_ok_and(|n| n % 5 == 0)
}

pub fn default_pick_index(len: usize) -> usize {
    if len == 0 {
        return 0;
    }
    let raw = getrandom::u32().unwrap_or(0);
    usize::try_from(raw).unwrap_or(0) % len
}
