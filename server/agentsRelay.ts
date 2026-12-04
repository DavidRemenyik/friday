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

export function agentsRelay({
  maxFrame = 4 * 1024 * 1024,
  maxBuffered = 8 * 1024 * 1024,
  maxTotal = 1024,
  maxPerUser = 16,
  phoneWaitMs = 15_000,
  sessionLifetimeMs = 45 * 60_000,
}: AgentsRelayLimits = {}) {
  const sockets = new Map<Wire, AgentsRelay>();

  return {
    open(socket: Wire, data: AgentsRelay) {
      let userCount = 0;
      let match: [Wire, AgentsRelay] | undefined;
      const waitingMacs: [Wire, AgentsRelay][] = [];
      for (const entry of sockets) {
        const [, other] = entry;
        if (other.uid !== data.uid) continue;
        userCount++;
        if (other.room === data.room && !other.peer) {
          if (data.role === "mac" && other.role === "mac") waitingMacs.push(entry);
          else if (!match && other.role !== data.role) match = entry;
        }
      }
      for (const [oldSocket, oldData] of waitingMacs.slice(0, -1)) {
        sockets.delete(oldSocket);
        clearTimeout(oldData.timer);
        oldSocket.close(1001, "Replaced");
        userCount--;
      }
      if (sockets.size >= maxTotal || userCount >= maxPerUser) return socket.close(1008, "Relay busy");
      sockets.set(socket, data);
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
