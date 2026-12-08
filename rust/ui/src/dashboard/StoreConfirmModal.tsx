import { describeListingPermissions } from "./storeLogic";
import type { PluginListing } from "./typesSystem";

export function StoreConfirmModal({
  listing,
  onCancel,
  onInstall,
}: {
  readonly listing: PluginListing;
  readonly onCancel: () => void;
  readonly onInstall: () => void;
}) {
  return (
    <div className="dash-modal-backdrop" role="dialog" aria-modal="true">
      <div className="dash-modal">
        <div className="dash-title" style={{ fontSize: 15 }}>
          Install {listing.name}?
        </div>
        <div className="dash-caption" style={{ whiteSpace: "pre-line" }}>
          {describeListingPermissions(listing)}
        </div>
        <div className="dash-row">
          <span className="dash-spacer" />
          <button type="button" className="dash-btn" onClick={onCancel}>
            Cancel
          </button>
          <button
            type="button"
            className="dash-btn dash-btn--primary"
            onClick={onInstall}
          >
            Install
          </button>
        </div>
      </div>
    </div>
  );
}
