import { useEffect, useState } from "react";
import { MemoryNoteRow } from "./MemoryNoteRow";
import { dashboardInvokeSafe } from "./bridge";
import { DashboardDivider, DashboardScroll, DashboardSection } from "./components";
import type { MemoryItemDto, MemorySnapshot } from "./types";

const DEFAULT_MEMORY: MemorySnapshot = { core: "", items: [], commits: [] };

export function MemoryPage({
  initialData,
}: {
  readonly initialData?: MemorySnapshot;
} = {}) {
  const [data, setData] = useState<MemorySnapshot>(initialData ?? DEFAULT_MEMORY);
  const [coreDraft, setCoreDraft] = useState(initialData?.core ?? "");
  const [savedCore, setSavedCore] = useState(initialData?.core ?? "");
  const [showSaved, setShowSaved] = useState(false);
  const [query, setQuery] = useState("");
  const [dreaming, setDreaming] = useState(false);
  const [dreamMessage, setDreamMessage] = useState("");
  const [editingId, setEditingId] = useState<string | null>(null);
  const [editDraft, setEditDraft] = useState("");
  const [pendingDelete, setPendingDelete] = useState<MemoryItemDto | null>(null);

  const load = (q: string) => {
    void dashboardInvokeSafe<MemorySnapshot>("dashboard_memory_get", {
      query: q,
    }).then((snap) => {
      if (!snap) return;
      setData(snap);
      if (q === "" && coreDraft === savedCore) {
        setCoreDraft(snap.core);
        setSavedCore(snap.core);
      }
    });
  };

  useEffect(() => {
    if (!initialData) load("");
  }, [initialData]);

  const hasUnsavedCore = coreDraft !== savedCore;

  const saveCore = () => {
    void dashboardInvokeSafe<MemorySnapshot>("dashboard_memory_save_core", {
      core: coreDraft,
      query,
    }).then((snap) => {
      if (!snap) return;
      setData(snap);
      setCoreDraft(snap.core);
      setSavedCore(snap.core);
      setShowSaved(true);
    });
  };

  const saveEdit = (item: MemoryItemDto) => {
    const trimmed = editDraft.trim();
    if (!trimmed || trimmed === item.text) return;
    void dashboardInvokeSafe<MemorySnapshot>("dashboard_memory_update", {
      id: item.id,
      text: editDraft,
      query,
    }).then((snap) => {
      if (snap) setData(snap);
      setEditingId(null);
    });
  };

  const confirmDelete = () => {
    if (!pendingDelete) return;
    const target = pendingDelete;
    setPendingDelete(null);
    void dashboardInvokeSafe<MemorySnapshot>("dashboard_memory_delete", {
      id: target.id,
      query,
    }).then((snap) => {
      if (snap) setData(snap);
      if (editingId === target.id) setEditingId(null);
    });
  };

  const runDream = () => {
    setDreaming(true);
    setDreamMessage("");
    void dashboardInvokeSafe<boolean>("dashboard_memory_dream").then((changed) => {
      setDreaming(false);
      setDreamMessage(changed ? "Consolidated" : "Already clean");
      load(query);
    });
  };

  return (
    <DashboardScroll>
      <DashboardSection title="Core Memory (core.md)">
        <textarea
          className="dash-textarea dash-mono"
          value={coreDraft}
          onChange={(e) => {
            setCoreDraft(e.target.value);
            setShowSaved(false);
          }}
        />
        <div className="dash-row">
          <span className={`dash-caption${coreDraft.length > 2000 ? " dash-warn" : ""}`}>
            {Math.min(coreDraft.length, 2000)} / 2000 characters
          </span>
          {showSaved && <span className="dash-caption dash-ok">Saved</span>}
          <span className="dash-spacer" />
          <button
            type="button"
            className="dash-btn"
            onClick={() => void dashboardInvokeSafe("dashboard_memory_open_folder")}
          >
            Open Memory Folder
          </button>
          <button
            type="button"
            className="dash-btn dash-btn--primary"
            disabled={!hasUnsavedCore}
            onClick={saveCore}
          >
            Save
          </button>
        </div>
      </DashboardSection>

      <DashboardSection
        title="Markdown Notes & People"
        header={
          <div className="dash-row" style={{ width: "100%" }}>
            <span>Markdown Notes & People</span>
            <span className="dash-spacer" />
            {dreamMessage && <span className="dash-caption">{dreamMessage}</span>}
            <button
              type="button"
              className="dash-btn"
              disabled={dreaming}
              onClick={runDream}
            >
              {dreaming ? "Shrinking…" : "Shrink Memory"}
            </button>
            <span className="dash-caption">{data.items.length}</span>
          </div>
        }
      >
        <div className="dash-row">
          <input
            type="text"
            className="dash-input"
            style={{ width: "100%" }}
            placeholder="Search notes and people…"
            value={query}
            onChange={(e) => {
              const next = e.target.value;
              setQuery(next);
              load(next);
            }}
          />
          {query && (
            <button
              type="button"
              className="dash-btn"
              onClick={() => {
                setQuery("");
                load("");
              }}
            >
              Clear
            </button>
          )}
        </div>

        {data.items.length === 0 ? (
          <>
            <DashboardDivider />
            <span className="dash-caption">
              {query ? `No notes match “${query}”.` : "No saved notes yet."}
            </span>
          </>
        ) : (
          data.items.map((item) => (
            <MemoryNoteRow
              key={item.id}
              item={item}
              editing={editingId === item.id}
              editDraft={editDraft}
              onEditDraftChange={setEditDraft}
              onStartEdit={() => {
                setEditDraft(item.text);
                setEditingId(item.id);
              }}
              onCancelEdit={() => setEditingId(null)}
              onSaveEdit={() => saveEdit(item)}
              onRequestDelete={() => setPendingDelete(item)}
            />
          ))
        )}
      </DashboardSection>

      {data.commits.length > 0 && (
        <DashboardSection title="Git History">
          {data.commits.map((commit, idx) => (
            <div key={commit.id} className="dash-col dash-col--gap-sm">
              {idx > 0 && <DashboardDivider />}
              <div className="dash-row">
                <span className="dash-caption dash-mono" style={{ color: "var(--dash-accent)" }}>
                  {commit.id}
                </span>
                <span className="dash-caption">{commit.message}</span>
                <span className="dash-spacer" />
                <span className="dash-caption dash-mono">{commit.date}</span>
              </div>
            </div>
          ))}
        </DashboardSection>
      )}

      {pendingDelete && (
        <div className="dash-modal-backdrop" role="dialog" aria-modal="true">
          <div className="dash-modal">
            <div className="dash-title">Delete this memory?</div>
            <div className="dash-caption">{pendingDelete.text}</div>
            <div className="dash-row">
              <span className="dash-spacer" />
              <button type="button" className="dash-btn" onClick={() => setPendingDelete(null)}>
                Cancel
              </button>
              <button type="button" className="dash-btn dash-btn--danger" onClick={confirmDelete}>
                Delete
              </button>
            </div>
          </div>
        </div>
      )}
    </DashboardScroll>
  );
}
