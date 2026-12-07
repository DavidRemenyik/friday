import type { IslandPromptItem } from "../state/appState";
import { renderInlineMarkdown } from "./inlineMarkdown";
import { withRgbAlpha } from "./DropPromptBodies";

export function PromptFinishedBody({
  item,
  accent,
  primaryText,
}: {
  readonly item: IslandPromptItem;
  readonly accent: string;
  readonly primaryText: string;
}) {
  const bodyText = item.summary.trim().length > 0 ? item.summary : item.preview;
  const lines = bodyText
    .replace(/\r/g, "")
    .split("\n")
    .map((line) => line.trim())
    .filter((line) => line.length > 0);

  return (
    <div className="drop-finished-body">
      {lines.map((line, idx) => {
        const isBullet = line.startsWith("- ") || line.startsWith("• ");
        const content = isBullet ? line.slice(2).trim() : line;
        return (
          <div key={idx} className="drop-finished-line">
            {isBullet ? (
              <span
                className="drop-finished-bullet"
                style={{ backgroundColor: withRgbAlpha(accent, 0.85) }}
                aria-hidden="true"
              />
            ) : null}
            <span className="drop-finished-text" style={{ color: primaryText }}>
              {renderInlineMarkdown(content)}
            </span>
          </div>
        );
      })}
    </div>
  );
}
