use std::collections::BTreeMap;
use std::fs;
use std::path::Path;

use chrono::{DateTime, FixedOffset, Utc};
use gix::bstr::BString;
use gix::objs::tree::{Entry, EntryKind};
use gix::objs::{Tree, WriteTo};

use crate::memory::error::{Commit, MemoryError};

const AUTHOR_NAME: &str = "Friday";
const AUTHOR_EMAIL: &str = "friday@local";

#[derive(Default)]
struct DirNode {
    files: BTreeMap<String, gix::ObjectId>,
    dirs: BTreeMap<String, DirNode>,
}

pub fn init_repo(root: &Path) -> Result<bool, MemoryError> {
    let git_dir = root.join(".git");
    if git_dir.exists() {
        return Ok(false);
    }
    let _repo = gix::init(root).map_err(|err| MemoryError::Git(err.to_string()))?;
    ensure_user_config(&git_dir)?;
    Ok(true)
}

fn ensure_user_config(git_dir: &Path) -> Result<(), MemoryError> {
    let config_path = git_dir.join("config");
    let existing = fs::read_to_string(&config_path).unwrap_or_default();
    if existing.contains("[user]") {
        return Ok(());
    }
    let sep = if existing.is_empty() || existing.ends_with('\n') {
        ""
    } else {
        "\n"
    };
    let next = format!("{existing}{sep}[user]\n\tname = {AUTHOR_NAME}\n\temail = {AUTHOR_EMAIL}\n");
    fs::write(&config_path, next).map_err(|source| MemoryError::Io {
        path: config_path,
        source,
    })
}

pub fn commit_all(root: &Path, message: &str) -> Result<bool, MemoryError> {
    let repo = gix::open(root).map_err(|err| MemoryError::Git(err.to_string()))?;
    let mut tree_root = DirNode::default();
    collect_worktree(&repo, root, &mut tree_root)?;
    let tree_id = write_tree(&repo, &tree_root)?;

    let parent_commit = repo.head_commit().ok();
    if let Some(ref parent) = parent_commit
        && parent.tree_id().ok().map(gix::Id::detach) == Some(tree_id)
    {
        return Ok(false);
    }

    let mut index = repo
        .index_from_tree(&tree_id)
        .map_err(|err| MemoryError::Git(err.to_string()))?;
    #[expect(
        clippy::default_trait_access,
        reason = "gix::fs::SharedPermissions is not re-exported without the unstable feature"
    )]
    index
        .write(gix::index::write::Options::default(), Default::default())
        .map_err(|err| MemoryError::Git(err.to_string()))?;

    let now = gix::date::Time::now_local_or_utc();
    let mut time_buf = gix::date::parse::TimeBuf::default();
    let time_str = now.to_str(&mut time_buf);
    let sig = gix::actor::SignatureRef {
        name: AUTHOR_NAME.into(),
        email: AUTHOR_EMAIL.into(),
        time: time_str,
    };
    let parents: Vec<gix::ObjectId> = parent_commit.into_iter().map(|c| c.id).collect();
    let _commit_id = repo
        .commit_as(sig, sig, "HEAD", message, tree_id, parents)
        .map_err(|err| MemoryError::Git(err.to_string()))?;
    Ok(true)
}

fn collect_worktree(
    repo: &gix::Repository,
    dir: &Path,
    node: &mut DirNode,
) -> Result<(), MemoryError> {
    let entries = fs::read_dir(dir).map_err(|source| MemoryError::Io {
        path: dir.to_path_buf(),
        source,
    })?;
    for entry in entries {
        let entry = entry.map_err(|source| MemoryError::Io {
            path: dir.to_path_buf(),
            source,
        })?;
        let name = entry.file_name().to_string_lossy().into_owned();
        let is_tmp = Path::new(&name)
            .extension()
            .is_some_and(|ext| ext.eq_ignore_ascii_case("tmp"));
        if name == ".git" || name == ".dream-state.json" || is_tmp {
            continue;
        }
        let path = entry.path();
        let file_type = entry.file_type().map_err(|source| MemoryError::Io {
            path: path.clone(),
            source,
        })?;
        if file_type.is_dir() {
            let child = node.dirs.entry(name).or_default();
            collect_worktree(repo, &path, child)?;
        } else if file_type.is_file() {
            let bytes = fs::read(&path).map_err(|source| MemoryError::Io {
                path: path.clone(),
                source,
            })?;
            let blob_id = repo
                .write_blob(&bytes)
                .map_err(|err| MemoryError::Git(err.to_string()))?
                .detach();
            node.files.insert(name, blob_id);
        }
    }
    Ok(())
}

fn write_tree(repo: &gix::Repository, node: &DirNode) -> Result<gix::ObjectId, MemoryError> {
    let mut entries = Vec::with_capacity(node.files.len().saturating_add(node.dirs.len()));
    for (name, oid) in &node.files {
        entries.push(Entry {
            mode: EntryKind::Blob.into(),
            filename: BString::from(name.as_str()),
            oid: *oid,
        });
    }
    for (name, child) in &node.dirs {
        if child.files.is_empty() && child.dirs.is_empty() {
            continue;
        }
        let sub_id = write_tree(repo, child)?;
        entries.push(Entry {
            mode: EntryKind::Tree.into(),
            filename: BString::from(name.as_str()),
            oid: sub_id,
        });
    }
    entries.sort();
    let tree = Tree { entries };
    let _size = tree.size();
    repo.write_object(&tree)
        .map(gix::Id::detach)
        .map_err(|err| MemoryError::Git(err.to_string()))
}

pub fn recent_commits(root: &Path, limit: usize) -> Vec<Commit> {
    let Ok(repo) = gix::open(root) else {
        return Vec::new();
    };
    let Ok(head_id) = repo.head_id() else {
        return Vec::new();
    };
    let Ok(walk) = repo.rev_walk([head_id.detach()]).all() else {
        return Vec::new();
    };
    let max_count = limit.max(1);
    let mut commits = Vec::new();
    for info in walk.take(max_count) {
        let Ok(info) = info else { continue };
        let Ok(commit) = info.object() else { continue };
        let short_id = commit.id().to_hex_with_len(7).to_string();
        let date = commit
            .author()
            .ok()
            .and_then(|a| a.time().ok())
            .map_or_else(String::new, format_git_date);
        let raw_msg = String::from_utf8_lossy(commit.message_raw_sloppy());
        let subject = raw_msg.lines().next().unwrap_or("").trim().to_owned();
        commits.push(Commit {
            id: short_id,
            date,
            message: subject,
        });
    }
    commits
}

fn format_git_date(time: gix::date::Time) -> String {
    let Some(utc) = DateTime::<Utc>::from_timestamp(time.seconds, 0) else {
        return String::new();
    };
    match FixedOffset::east_opt(time.offset) {
        Some(offset) => utc.with_timezone(&offset).format("%Y-%m-%d").to_string(),
        None => utc.format("%Y-%m-%d").to_string(),
    }
}
