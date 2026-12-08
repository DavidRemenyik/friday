export interface MarkdownListItem {
  readonly marker: string;
  readonly depth: number;
  readonly checked: boolean | null;
  readonly text: string;
}

export type MarkdownBlock =
  | { readonly kind: "heading"; readonly level: number; readonly text: string }
  | { readonly kind: "paragraph"; readonly text: string }
  | { readonly kind: "code"; readonly language: string; readonly text: string }
  | { readonly kind: "list"; readonly items: ReadonlyArray<MarkdownListItem> }
  | { readonly kind: "quote"; readonly text: string }
  | { readonly kind: "table"; readonly rows: ReadonlyArray<ReadonlyArray<string>> }
  | { readonly kind: "rule" };

function parseListItem(line: string): MarkdownListItem | null {
  let leading = 0;
  while (leading < line.length && (line[leading] === " " || line[leading] === "\t")) {
    leading += 1;
  }
  const body = line.slice(leading);
  const depth = Math.floor(leading / 2);
  const first = body[0];
  if ((first === "-" || first === "*" || first === "+") && body[1] === " ") {
    const content = body.slice(2);
    if (content.startsWith("[ ] ")) {
      return { marker: "", depth, checked: false, text: content.slice(4) };
    }
    if (content.startsWith("[x] ") || content.startsWith("[X] ")) {
      return { marker: "", depth, checked: true, text: content.slice(4) };
    }
    return { marker: "•", depth, checked: null, text: content };
  }
  const numMatch = /^(\d{1,3})[.)] (.*)$/.exec(body);
  if (numMatch) {
    return {
      marker: `${numMatch[1] ?? "1"}.`,
      depth,
      checked: null,
      text: numMatch[2] ?? "",
    };
  }
  return null;
}

function parseTableCells(line: string): string[] {
  const parts = line.split("|").map((cell) => cell.trim());
  if (parts[0] === "") parts.shift();
  if (parts[parts.length - 1] === "") parts.pop();
  return parts;
}

function isTableDivider(line: string): boolean {
  if (!line.includes("-")) return false;
  const parts = parseTableCells(line);
  return parts.length > 0 && parts.every((cell) => cell.length > 0 && /^[-: ]+$/.test(cell));
}

function isHorizontalRule(trimmed: string): boolean {
  if (trimmed.length < 3) return false;
  const ch = trimmed[0];
  if (ch !== "-" && ch !== "*" && ch !== "_") return false;
  for (let i = 1; i < trimmed.length; i += 1) {
    if (trimmed[i] !== ch) return false;
  }
  return true;
}

export function parseMarkdownBlocks(text: string): ReadonlyArray<MarkdownBlock> {
  const lines = text.replace(/\r\n/g, "\n").split("\n");
  const blocks: MarkdownBlock[] = [];
  let paragraph: string[] = [];

  const closeParagraph = () => {
    if (paragraph.length > 0) {
      blocks.push({ kind: "paragraph", text: paragraph.join("\n") });
      paragraph = [];
    }
  };

  let index = 0;
  while (index < lines.length) {
    const line = lines[index] ?? "";
    const trimmed = line.trim();

    if (trimmed.startsWith("```")) {
      closeParagraph();
      const language = trimmed.slice(3).trim().toLowerCase();
      const body: string[] = [];
      index += 1;
      while (index < lines.length) {
        const cur = lines[index] ?? "";
        if (cur.trim().startsWith("```")) break;
        body.push(cur);
        index += 1;
      }
      blocks.push({ kind: "code", language, text: body.join("\n") });
      index += 1;
      continue;
    }

    if (trimmed.length === 0) {
      closeParagraph();
      index += 1;
      continue;
    }

    const headingMatch = /^(#{1,6}) (.+)$/.exec(trimmed);
    if (headingMatch) {
      closeParagraph();
      const hashes = headingMatch[1] ?? "#";
      const headingText = headingMatch[2] ?? "";
      blocks.push({ kind: "heading", level: hashes.length, text: headingText });
      index += 1;
      continue;
    }

    if (isHorizontalRule(trimmed)) {
      closeParagraph();
      blocks.push({ kind: "rule" });
      index += 1;
      continue;
    }

    if (trimmed.startsWith(">")) {
      closeParagraph();
      const body: string[] = [];
      while (index < lines.length) {
        const cur = (lines[index] ?? "").trim();
        if (!cur.startsWith(">")) break;
        body.push(cur.slice(1).trim());
        index += 1;
      }
      blocks.push({ kind: "quote", text: body.join("\n") });
      continue;
    }

    const nextLine = lines[index + 1];
    if (line.includes("|") && nextLine !== undefined && isTableDivider(nextLine)) {
      closeParagraph();
      const rows: string[][] = [parseTableCells(line)];
      index += 2;
      while (index < lines.length && (lines[index] ?? "").includes("|")) {
        rows.push(parseTableCells(lines[index] ?? ""));
        index += 1;
      }
      blocks.push({ kind: "table", rows });
      continue;
    }

    const firstItem = parseListItem(line);
    if (firstItem) {
      closeParagraph();
      const items: { marker: string; depth: number; checked: boolean | null; text: string }[] = [
        { ...firstItem },
      ];
      index += 1;
      while (index < lines.length) {
        const cur = lines[index] ?? "";
        if (cur.trim().length === 0) break;
        const nextItem = parseListItem(cur);
        if (nextItem) {
          items.push({ ...nextItem });
        } else if (cur.startsWith(" ") || cur.startsWith("\t")) {
          const prev = items[items.length - 1];
          if (prev) prev.text += `\n${cur.trim()}`;
        } else {
          break;
        }
        index += 1;
      }
      blocks.push({ kind: "list", items });
      continue;
    }

    paragraph.push(line);
    index += 1;
  }

  closeParagraph();
  return blocks;
}
