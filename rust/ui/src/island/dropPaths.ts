export interface DropSvgPaths {
  readonly fillPath: string;
  readonly contourPath: string;
}

export function buildDockedDropPaths(
  width: number,
  height: number,
  earRadius: number,
  outerCornerRadius: number,
): DropSvgPaths {
  const span = Math.max(1, width);
  const depth = Math.max(1, height);
  const ear = Math.max(0, Math.min(earRadius, depth * 0.5, span * 0.28));
  const radius = Math.max(
    0,
    Math.min(outerCornerRadius, depth - ear, (span - 2 * ear) * 0.5),
  );
  const leftX = ear;
  const rightX = span - ear;
  const k = 0.55228475;
  const n = (v: number) => Number(v.toFixed(3));

  const parts: string[] = ["M 0 0"];
  if (ear > 0) {
    parts.push(
      `C ${n(ear * k)} 0 ${n(leftX)} ${n(ear * (1 - k))} ${n(leftX)} ${n(ear)}`,
    );
  }
  parts.push(`L ${n(leftX)} ${n(depth - radius)}`);
  if (radius > 0) {
    parts.push(
      `C ${n(leftX)} ${n(depth - radius * (1 - k))} ${n(leftX + radius * (1 - k))} ${n(depth)} ${n(leftX + radius)} ${n(depth)}`,
    );
  }
  parts.push(`L ${n(rightX - radius)} ${n(depth)}`);
  if (radius > 0) {
    parts.push(
      `C ${n(rightX - radius * (1 - k))} ${n(depth)} ${n(rightX)} ${n(depth - radius * (1 - k))} ${n(rightX)} ${n(depth - radius)}`,
    );
  }
  parts.push(`L ${n(rightX)} ${n(ear)}`);
  if (ear > 0) {
    parts.push(
      `C ${n(rightX)} ${n(ear * (1 - k))} ${n(span - ear * k)} 0 ${n(span)} 0`,
    );
  }

  const contourPath = parts.join(" ");
  return {
    contourPath,
    fillPath: `${contourPath} Z`,
  };
}
