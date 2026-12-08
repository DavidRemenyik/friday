import { Fragment, useState, type ReactNode } from "react";
import { DropIcon } from "../island/DropIcon";
import { assertNever } from "../island/layout";
import { parseMarkdownBlocks, type MarkdownBlock } from "./markdownBlocks";

const INLINE_RE =
  /(\[[^\]]+\]\(https?:\/\/[^\s)]+\)|\*\*[^*]+\*\*|~~[^~]+~~|`[^`]+`|\*[^*\n]+\*)/g;

export function renderRichInline(text: string): ReactNode {
  const lines = text.split("\n");
  return lines.map((line, lineIdx) => {
    const tokens = line.split(INLINE_RE);
    const rendered = tokens.map((part, idx) => {
      if (part.startsWith("[") && part.includes("](") && part.endsWith(")")) {
        const sep = part.indexOf("](");
        const label = part.slice(1, sep);
        const href = part.slice(sep + 2, -1);
        return (
          <a
            key={idx}
            href={href}
            target="_blank"
            rel="noreferrer"
            className="md-link"
          >
            {label}
          </a>
        );
      }
      if (part.startsWith("**") && part.endsWith("**") && part.length > 4) {
        return <strong key={idx}>{part.slice(2, -2)}</strong>;
      }
      if (part.startsWith("~~") && part.endsWith("~~") && part.length > 4) {
        return <del key={idx}>{part.slice(2, -2)}</del>;
      }
      if (part.startsWith("`") && part.endsWith("`") && part.length > 2) {
        return (
          <code key={idx} className="drop-inline-code">
            {part.slice(1, -1)}
          </code>
        );
      }
      if (part.startsWith("*") && part.endsWith("*") && part.length > 2) {
        return <em key={idx}>{part.slice(1, -1)}</em>;
      }
      return <Fragment key={idx}>{part}</Fragment>;
    });
    return (
      <Fragment key={lineIdx}>
        {rendered}
        {lineIdx < lines.length - 1 ? <br /> : null}
      </Fragment>
    );
  });
}

function CodeBlockView({
  language,
  text,
  compact,
}: {
  readonly language: string;
  readonly text: string;
  readonly compact: boolean;
}) {
  const [copied, setCopied] = useState(false);

  const handleCopy = () => {
    if (typeof navigator !== "undefined" && navigator.clipboard) {
      void navigator.clipboard.writeText(text);
    }
    setCopied(true);
    window.setTimeout(() => setCopied(false), 1800);
  };

  return (
    <div className={compact ? "md-code-card md-code-card--compact" : "md-code-card"}>
      <div className="md-code-header">
        <span className="md-code-lang">{language || "code"}</span>
        <button
          type="button"
          className="md-code-copy"
          aria-label={copied ? "Copied" : "Copy code"}
          title={copied ? "Copied" : "Copy"}
          onClick={handleCopy}
        >
          <DropIcon kind={copied ? "checkmark" : "copy"} size={11} lineWidth={1.6} />
          <span>{copied ? "Copied" : "Copy"}</span>
        </button>
      </div>
      <pre className="md-code-pre">
        <code>{text}</code>
      </pre>
    </div>
  );
}

function MarkdownBlockItem({
  block,
  compact,
}: {
  readonly block: MarkdownBlock;
  readonly compact: boolean;
}) {
  switch (block.kind) {
    case "heading": {
      const cls = `md-heading md-heading--l${Math.min(3, block.level)}${compact ? " md-heading--compact" : ""}`;
      return <div className={cls}>{renderRichInline(block.text)}</div>;
    }
    case "paragraph":
      return <p className="md-paragraph">{renderRichInline(block.text)}</p>;
    case "code":
      return (
        <CodeBlockView
          language={block.language}
          text={block.text}
          compact={compact}
        />
      );
    case "list":
      return (
        <ul className="md-list">
          {block.items.map((item, idx) => (
            <li
              key={idx}
              className="md-list-item"
              style={{ paddingLeft: item.depth * 12 }}
            >
              <span className="md-list-marker" aria-hidden="true">
                {item.checked === true
                  ? "☑"
                  : item.checked === false
                    ? "☐"
                    : item.marker}
              </span>
              <span className="md-list-text">{renderRichInline(item.text)}</span>
            </li>
          ))}
        </ul>
      );
    case "quote":
      return <blockquote className="md-quote">{renderRichInline(block.text)}</blockquote>;
    case "table": {
      const header = block.rows[0] ?? [];
      const body = block.rows.slice(1);
      return (
        <div className="md-table-wrap">
          <table className="md-table">
            <thead>
              <tr>
                {header.map((cell, idx) => (
                  <th key={idx}>{renderRichInline(cell)}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {body.map((row, rIdx) => (
                <tr key={rIdx}>
                  {row.map((cell, cIdx) => (
                    <td key={cIdx}>{renderRichInline(cell)}</td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      );
    }
    case "rule":
      return <hr className="md-rule" />;
    default:
      return assertNever(block);
  }
}

export interface MarkdownViewProps {
  readonly text: string;
  readonly compact?: boolean;
  readonly streaming?: boolean;
}

export function MarkdownView({
  text,
  compact = false,
  streaming = false,
}: MarkdownViewProps) {
  const blocks = parseMarkdownBlocks(text);
  return (
    <div
      className={compact ? "md-root md-root--compact" : "md-root"}
      data-streaming={streaming ? "true" : undefined}
    >
      {blocks.map((block, idx) => (
        <MarkdownBlockItem key={idx} block={block} compact={compact} />
      ))}
    </div>
  );
}
