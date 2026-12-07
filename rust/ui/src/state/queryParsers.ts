export function flagOn(
  params: URLSearchParams,
  ...keys: readonly string[]
): boolean {
  for (const key of keys) {
    if (!params.has(key)) continue;
    const raw = (params.get(key) ?? "").trim().toLowerCase();
    return raw !== "0" && raw !== "false" && raw !== "no";
  }
  return false;
}

export function firstValue(
  params: URLSearchParams,
  ...keys: readonly string[]
): string | null {
  for (const key of keys) {
    if (params.has(key)) {
      const val = params.get(key);
      if (val !== null) return val;
    }
  }
  return null;
}

export function matchEnum<T extends string>(
  raw: string | null,
  allowed: readonly T[],
  fallback: T,
): T {
  if (!raw) return fallback;
  const lowered = raw.trim().toLowerCase();
  return (allowed as readonly string[]).includes(lowered)
    ? (lowered as T)
    : fallback;
}

export function matchNullableEnum<T extends string>(
  raw: string | null,
  allowed: readonly T[],
): T | null {
  if (!raw) return null;
  const lowered = raw.trim().toLowerCase();
  return (allowed as readonly string[]).includes(lowered) ? (lowered as T) : null;
}

export function parseFinite(raw: string | null): number | null {
  if (raw === null || raw.trim() === "") return null;
  const parsed = Number(raw);
  return Number.isFinite(parsed) ? parsed : null;
}
