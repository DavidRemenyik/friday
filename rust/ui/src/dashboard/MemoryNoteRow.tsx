import { DashboardDivider } from "./components";
import type { MemoryItemDto } from "./types";

export function MemoryNoteRow({
  item,
  editing,
  editDraft,
  onEditDraftChange,
  onStartEdit,
  onCancelEdit,
  onSaveEdit,
  onRequestDelete,
}: {
  readonly item: MemoryItemDto;
  readonly editing: boolean;
  readonly editDraft: string;
  readonly onEditDraftChange: (value: string) => void;
  readonly onStartEdit: () => void;
  readonly onCancelEdit: () => void;
  readonly onSaveEdit: () => void;
  readonly onRequestDelete: () => void;
}) {
  return (
    <div className="dash-col dash-col--gap-sm">
      <DashboardDivider />
      <div className="dash-row dash-row--top">
        <span className="dash-pill">{item.kind}</span>
        {editing ? (
          <div className="dash-col dash-col--gap-sm" style={{ flex: 1 }}>
            <textarea
              className="dash-textarea"
              style={{ minHeight: 72 }}
              value={editDraft}
              onChange={(e) => onEditDraftChange(e.target.value)}
            />
            <div className="dash-row">
              <span className="dash-spacer" />
              <button type="button" className="dash-btn" onClick={onCancelEdit}>
                Cancel
              </button>
              <button
                type="button"
                className="dash-btn dash-btn--primary"
                disabled={!editDraft.trim() || editDraft.trim() === item.text}
                onClick={onSaveEdit}
              >
                Save
              </button>
            </div>
          </div>
        ) : (
          <>
            <div className="dash-col" style={{ flex: 1 }}>
              <span className="dash-title">{item.title}</span>
              <span>{item.text}</span>
              {item.related.length > 0 && (
                <span className="dash-caption">
                  Related: {item.related.join(", ")}
                </span>
              )}
              <span className="dash-caption dash-mono">{item.id}</span>
            </div>
            <button type="button" className="dash-btn" onClick={onStartEdit}>
              Edit
            </button>
            <button
              type="button"
              className="dash-btn dash-btn--danger"
              onClick={onRequestDelete}
            >
              Delete
            </button>
          </>
        )}
      </div>
    </div>
  );
}
