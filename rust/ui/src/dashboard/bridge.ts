import { invoke } from "@tauri-apps/api/core";
import { emit, listen } from "@tauri-apps/api/event";

let pendingOps = 0;
const idleWaiters: Array<() => void> = [];

function trackOp<T>(promise: Promise<T>): Promise<T> {
  pendingOps += 1;
  return promise.finally(() => {
    pendingOps -= 1;
    if (pendingOps === 0) {
      for (const resolve of idleWaiters.splice(0)) {
        resolve();
      }
    }
  });
}

function nextFrame(): Promise<void> {
  if (typeof requestAnimationFrame !== "function") {
    return Promise.resolve();
  }
  return new Promise((resolve) => {
    requestAnimationFrame(() => resolve());
  });
}

export async function waitForDashboardSettled(): Promise<void> {
  if (!isTauriRuntime()) return;
  while (pendingOps > 0) {
    await new Promise<void>((resolve) => {
      idleWaiters.push(resolve);
    });
  }
  await nextFrame();
  await nextFrame();
}

export function isTauriRuntime(): boolean {
  return (
    typeof window !== "undefined" &&
    ("__TAURI_INTERNALS__" in window || "__TAURI__" in window)
  );
}

export async function dashboardInvoke<T>(
  command: string,
  args?: Record<string, unknown>,
): Promise<T> {
  if (!isTauriRuntime()) {
    throw new Error(`Tauri runtime unavailable for ${command}`);
  }
  return trackOp(invoke<T>(command, args));
}

export async function dashboardInvokeSafe<T>(
  command: string,
  args?: Record<string, unknown>,
): Promise<T | null> {
  if (!isTauriRuntime()) return null;
  return trackOp(invoke<T>(command, args));
}

export async function emitDashboardReady(page: string): Promise<void> {
  if (!isTauriRuntime()) return;
  await waitForDashboardSettled();
  await emit("dashboard-ready", { page });
}

export function subscribeDashboardNavigate(
  onNavigate: (page: string) => void,
): () => void {
  if (!isTauriRuntime()) return () => {};
  let unlisten: (() => void) | undefined;
  let disposed = false;
  void trackOp(
    listen<string>("dashboard-navigate", (event) => {
      if (typeof event.payload === "string") {
        onNavigate(event.payload);
      }
    }),
  ).then((fn) => {
    if (disposed) {
      fn();
    } else {
      unlisten = fn;
    }
  });
  return () => {
    disposed = true;
    unlisten?.();
  };
}

export async function openExternalUrl(url: string): Promise<void> {
  if (isTauriRuntime()) {
    await invoke("dashboard_open_url", { url });
  }
}
