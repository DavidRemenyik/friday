import type { ServerWebSocket } from "bun";

type Wire = Pick<ServerWebSocket, "send" | "close" | "getBufferedAmount">;

export type AgentsRelay = {
  kind: "agents";
  uid: string;
  room: string;
  role: "mac" | "phone";
  peer?: Wire;
  timer?: ReturnType<typeof setTimeout>;
};

export type AgentsRelayLimits = {
  readonly maxFrame?: number;
  readonly maxBuffered?: number;
  readonly maxTotal?: number;
  readonly maxPerUser?: number;
  readonly phoneWaitMs?: number;
  readonly sessionLifetimeMs?: number;
};

const defaultMaxFrame = 4 * 1024 * 1024;
const defaultMaxBuffered = 8 * 1024 * 1024;
const defaultMaxTotal = 1024;
const defaultMaxPerUser = 16;
const defaultPhoneWaitMs = 15_000;
const defaultSessionLifetimeMs = 45 * 60_000;

export function agentsRelay(limits: AgentsRelayLimits = {}) {
  const maxFrame = limits.maxFrame ?? defaultMaxFrame;
  const maxBuffered = limits.maxBuffered ?? defaultMaxBuffered;
  const maxTotal = limits.maxTotal ?? defaultMaxTotal;
  const maxPerUser = limits.maxPerUser ?? defaultMaxPerUser;
  const phoneWaitMs = limits.phoneWaitMs ?? defaultPhoneWaitMs;
  const sessionLifetimeMs = limits.sessionLifetimeMs ?? defaultSessionLifetimeMs;
  const sockets = new Map<Wire, AgentsRelay>();

  return {
    open(socket: Wire, data: AgentsRelay) {
      const owned = Array.from(sockets).filter(([, other]) => other.uid === data.uid);
      if (data.role === "mac") {
        const waitingMacs = owned.filter(([, other]) => other.room === data.room && other.role === "mac" && !other.peer);
        while (waitingMacs.length >= 2) {
          const oldest = waitingMacs.shift();
          if (!oldest) break;
          sockets.delete(oldest[0]);
          clearTimeout(oldest[1].timer);
          oldest[0].close(1001, "Replaced");
        }
      }
      const userCount = Array.from(sockets.values()).filter((other) => other.uid === data.uid).length;
      if (sockets.size >= maxTotal || userCount >= maxPerUser) return socket.close(1008, "Relay busy");
      sockets.set(socket, data);
      const match = Array.from(sockets).find(([, other]) =>
        other !== data && other.uid === data.uid && other.room === data.room && other.role !== data.role && !other.peer);
      if (!match) {
        data.timer = setTimeout(
          () => socket.close(1001, data.role === "mac" ? "Reconnect" : "Mac offline"),
          data.role === "mac" ? sessionLifetimeMs : phoneWaitMs,
        );
        return;
      }
      const [peer, other] = match;
      clearTimeout(other.timer);
      data.peer = peer;
      other.peer = socket;
      const expire = () => {
        socket.close(1001, "Renew session");
        peer.close(1001, "Renew session");
      };
      data.timer = setTimeout(expire, sessionLifetimeMs);
      peer.send("paired");
      socket.send("paired");
    },
    message(socket: Wire, data: AgentsRelay, raw: string | Buffer) {
      if (typeof raw === "string" || raw.byteLength === 0 || raw.byteLength > maxFrame || !data.peer) {
        return socket.close(1008, "Invalid frame");
      }
      if (data.peer.getBufferedAmount() > maxBuffered || data.peer.send(raw) === 0) {
        socket.close(1013, "Slow receiver");
      }
    },
    close(socket: Wire, data: AgentsRelay) {
      sockets.delete(socket);
      clearTimeout(data.timer);
      if (data.peer) {
        const peer = data.peer;
        const peerData = sockets.get(peer);
        data.peer = undefined;
        if (peerData) {
          peerData.peer = undefined;
          clearTimeout(peerData.timer);
        }
        peer.close(1001, "Peer disconnected");
      }
    },
  };
}
