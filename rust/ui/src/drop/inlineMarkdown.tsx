import { Fragment, type ReactNode } from "react";

const INLINE_TOKEN_RE = /(\*\*[^*]+\*\*|`[^`]+`|\*[^*\n]+\*)/g;

export function renderInlineMarkdown(text: string): ReactNode {
  const lines = text.split("\n");
  return lines.map((line, lineIdx) => {
    const tokens = line.split(INLINE_TOKEN_RE);
    const rendered = tokens.map((part, idx) => {
      if (part.startsWith("**") && part.endsWith("**") && part.length > 4) {
        return <strong key={idx}>{part.slice(2, -2)}</strong>;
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
