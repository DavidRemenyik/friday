import { createHmac, timingSafeEqual } from "node:crypto";

const shape = /^(\d{9,12})\.([A-Za-z0-9_-]{32})$/;

const mac = (secret: string, expires: number) =>
  createHmac("sha256", secret).update(`friday-invite-link|${expires}`).digest("base64url").slice(0, 32);

export function mintInviteLink(secret: string, expiresAt: number) {
  const expires = Math.floor(expiresAt / 1000);
  return `${expires}.${mac(secret, expires)}`;
}

export function checkInviteLink(secret: string, code: string, now = Date.now()): "ok" | "expired" | "invalid" {
  const match = shape.exec(code);
  if (!match) return "invalid";
  const expires = Number(match[1]);
  const given = Buffer.from(match[2]!);
  const wanted = Buffer.from(mac(secret, expires));
  if (given.length !== wanted.length || !timingSafeEqual(given, wanted)) return "invalid";
  return expires * 1000 > now ? "ok" : "expired";
}
