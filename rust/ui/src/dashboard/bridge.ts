import { invoke } from "@tauri-apps/api/core";
import { emit, listen } from "@tauri-apps/api/event";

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
  return invoke<T>(command, args);
}

export async function dashboardInvokeSafe<T>(
  command: string,
  args?: Record<string, unknown>,
): Promise<T | null> {
  if (!isTauriRuntime()) return null;
  return invoke<T>(command, args);
}

export async function emitDashboardReady(page: string): Promise<void> {
  if (!isTauriRuntime()) return;
  await emit("dashboard-ready", { page });
}

export function subscribeDashboardNavigate(
  onNavigate: (page: string) => void,
): () => void {
  if (!isTauriRuntime()) return () => {};
  let unlisten: (() => void) | undefined;
  void listen<string>("dashboard-navigate", (event) => {
    if (typeof event.payload === "string") {
      onNavigate(event.payload);
    }
  }).then((fn) => {
    unlisten = fn;
  });
  return () => {
    unlisten?.();
  };
}

export async function openExternalUrl(url: string): Promise<void> {
  if (isTauriRuntime()) {
    await invoke("dashboard_open_url", { url });
  }
}
