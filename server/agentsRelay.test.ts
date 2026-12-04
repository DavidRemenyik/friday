import { expect, test } from "bun:test";
import { agentsRelay, type AgentsRelay } from "./agentsRelay";

function makeRelay(limits?: Parameters<typeof agentsRelay>[0]) {
  const relay = agentsRelay(limits);
  function join(uid: string, room: string, role: AgentsRelay["role"]) {
    const data: AgentsRelay = { kind: "agents", uid, room, role };
    const inbox: unknown[] = [];
    const closed: number[] = [];
    const wire = {
      send: (frame: unknown) => inbox.push(frame),
      close: (code = 1000) => { closed.push(code); },
      buffered: 0,
      getBufferedAmount: () => wire.buffered,
    };
    relay.open(wire, data);
    return { data, inbox, closed, wire };
  }
  return { relay, join };
}

test("rooms isolate accounts and machines, forward bytes unchanged, and shed slow/invalid peers", () => {
  const { relay, join } = makeRelay({ maxFrame: 16, maxBuffered: 32 });
  const mac = join("one", "a", "mac");
  const stranger = join("two", "a", "phone");
  const different = join("one", "b", "phone");
  expect(mac.inbox).toBeEmpty();

  const phone = join("one", "a", "phone");
  const bytes = Buffer.from([255, 0, 7]);
  relay.message(phone.wire, phone.data, bytes);
  expect(mac.inbox).toEqual(["paired", bytes]);
  expect(stranger.inbox).toBeEmpty();
  expect(different.inbox).toBeEmpty();

  mac.wire.buffered = 64;
  relay.message(phone.wire, phone.data, bytes);
  expect(phone.closed).toEqual([1013]);

  relay.message(mac.wire, mac.data, Buffer.alloc(17));
  expect(mac.closed).toEqual([1008]);

  relay.message(mac.wire, mac.data, "plaintext");
  expect(mac.closed).toEqual([1008, 1008]);

  for (const peer of [phone, stranger, different, mac]) relay.close(peer.wire, peer.data);
});

test("replaces stale waiting Mac sockets and enforces per-user cap", () => {
  const { relay, join } = makeRelay({ maxPerUser: 3 });
  const m1 = join("u1", "room1", "mac");
  const m2 = join("u1", "room1", "mac");
  const m3 = join("u1", "room1", "mac");
  expect(m1.closed).toEqual([1001]);
  expect(m2.closed).toBeEmpty();
  expect(m3.closed).toBeEmpty();

  const p1 = join("u1", "room2", "phone");
  const extra = join("u1", "room3", "phone");
  expect(p1.closed).toBeEmpty();
  expect(extra.closed).toEqual([1008]);

  for (const peer of [m2, m3, p1]) relay.close(peer.wire, peer.data);
});
