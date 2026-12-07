import {
  isPromptQuestion,
  type ChatLine,
  type IslandPromptItem,
} from "../state/appState";

export interface DropBubbleItem {
  readonly id: string;
  readonly fromUser: boolean;
  readonly text: string;
  readonly isNudge: boolean;
}

function textScore(text: string): number {
  const lines = text.split("\n").length;
  return text.length + Math.max(0, lines - 1) * 48;
}

function textBucketWidth(
  text: string,
  compact: number,
  medium: number,
  wide: number,
): number {
  const trimmed = text.trim();
  const lines =
    trimmed === ""
      ? 0
      : trimmed.split("\n").filter((line) => line.length > 0).length;
  const chars = trimmed.length;
  if (chars <= 72 && lines <= 1) return compact;
  if (chars <= 185 && lines <= 3) return medium;
  return wide;
}

function promptIdealWidth(prompt: IslandPromptItem): number {
  if (isPromptQuestion(prompt) && prompt.questions.length > 0) {
    let maxQuestionLen = 0;
    let maxDescLen = 0;
    let maxLabelLen = 0;
    let maxOptionCount = 0;
    for (const q of prompt.questions) {
      if (q.question.length > maxQuestionLen) maxQuestionLen = q.question.length;
      if (q.options.length > maxOptionCount) maxOptionCount = q.options.length;
      for (const opt of q.options) {
        if (opt.description.length > maxDescLen) maxDescLen = opt.description.length;
        if (opt.label.length > maxLabelLen) maxLabelLen = opt.label.length;
      }
    }
    if (
      maxQuestionLen > 110 ||
      maxDescLen > 52 ||
      maxOptionCount >= 4 ||
      prompt.questions.length >= 3
    ) {
      return 456;
    }
    if (
      maxQuestionLen > 55 ||
      maxDescLen > 0 ||
      maxLabelLen > 24 ||
      prompt.questions.length > 1
    ) {
      return 416;
    }
    return 376;
  }

  const trimmedSummary = prompt.summary.trim();
  const body = trimmedSummary.length > 0 ? trimmedSummary : prompt.preview;
  return textBucketWidth(body, 316, 376, 436);
}

function chatIdealWidth(chat: readonly ChatLine[], nudge: string): number {
  const samples = chat.map((line) => line.text);
  const trimmedNudge = nudge.trim();
  if (trimmedNudge.length > 0) samples.push(trimmedNudge);
  if (samples.length === 0) return 344;
  let longest = samples[0] ?? "";
  let bestScore = textScore(longest);
  for (let i = 1; i < samples.length; i++) {
    const candidate = samples[i] ?? "";
    const candidateScore = textScore(candidate);
    if (candidateScore > bestScore) {
      longest = candidate;
      bestScore = candidateScore;
    }
  }
  return textBucketWidth(longest, 344, 372, 432);
}

export function computeColumnWidth(options: {
  readonly chat: readonly ChatLine[];
  readonly nudge: string;
  readonly prompt: IslandPromptItem | null;
  readonly windowWidth: number;
}): number {
  const ideal = options.prompt
    ? promptIdealWidth(options.prompt)
    : chatIdealWidth(options.chat, options.nudge);
  const floorWidth = 296;
  const screenCap = Math.max(floorWidth, options.windowWidth - 48);
  return Math.min(screenCap, Math.max(floorWidth, ideal));
}

export function computeMaxStackHeight(
  dropHeight: number,
  windowHeight: number,
): number {
  return Math.max(120, Math.min(580, Math.floor(windowHeight - dropHeight - 36)));
}

export function computeReservedStackHeight(
  measuredHeight: number,
  maxStackHeight: number,
  hasContent: boolean,
): number {
  if (!hasContent) return 0;
  if (measuredHeight <= 1) return Math.min(maxStackHeight, 164);
  return Math.min(maxStackHeight, Math.max(64, Math.ceil(measuredHeight)));
}

export function buildDropBubbleItems(
  chat: readonly ChatLine[],
  nudge: string,
): readonly DropBubbleItem[] {
  const rows: DropBubbleItem[] = chat.map((line) => ({
    id: line.id,
    fromUser: line.fromUser,
    text: line.text,
    isNudge: false,
  }));
  const trimmed = nudge.trim();
  if (
    trimmed.length > 0 &&
    !rows.some((row) => !row.fromUser && row.text === trimmed)
  ) {
    rows.push({
      id: "proactive-nudge",
      fromUser: false,
      text: trimmed,
      isNudge: true,
    });
  }
  return rows;
}
