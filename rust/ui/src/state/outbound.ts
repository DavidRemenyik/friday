import { emit } from "@tauri-apps/api/event";
import type {
  DropAction,
  DropChatKind,
  PromptSubmission,
} from "./appState";

export type OutboundEvent =
  | { readonly event: "island-pressed"; readonly payload: Record<string, never> }
  | { readonly event: "island-action"; readonly payload: { readonly action: DropAction } }
  | { readonly event: "island-dismiss-nudge"; readonly payload: Record<string, never> }
  | {
      readonly event: "drop-chat-send";
      readonly payload: {
        readonly text: string;
        readonly kind: DropChatKind | null;
        readonly projectPath: string | null;
      };
    }
  | {
      readonly event: "drop-chat-kind-changed";
      readonly payload: { readonly kind: DropChatKind | null };
    }
  | { readonly event: "drop-chat-new"; readonly payload: Record<string, never> }
  | { readonly event: "drop-chat-open-window"; readonly payload: Record<string, never> }
  | {
      readonly event: "drop-chat-closed";
      readonly payload: { readonly dismissViewedFinished: boolean };
    }
  | { readonly event: "drop-projects-refresh"; readonly payload: Record<string, never> }
  | {
      readonly event: "drop-project-pick";
      readonly payload: { readonly path: string };
    }
  | {
      readonly event: "drop-project-create";
      readonly payload: { readonly name: string };
    }
  | {
      readonly event: "drop-prompt-submit";
      readonly payload: PromptSubmission;
    }
  | {
      readonly event: "drop-prompt-dismiss";
      readonly payload: { readonly id: string };
    }
  | {
      readonly event: "drop-prompt-interact";
      readonly payload: { readonly id: string };
    }
  | {
      readonly event: "drop-prompt-leave-unread";
      readonly payload: { readonly id: string };
    };

export type IslandInboundCommand =
  | {
      readonly type: "openCompose";
      readonly focus?: boolean;
      readonly forPrompt?: boolean;
      readonly promptId?: string | null;
      readonly draft?: string;
    }
  | {
      readonly type: "closeCompose";
      readonly dismissViewedFinished?: boolean;
    }
  | {
      readonly type: "openPrompt";
      readonly promptId: string;
      readonly focus?: boolean;
    };

declare global {
  interface Window {
    __fridayOutboundLog?: OutboundEvent[];
  }
}

export function isTauriRuntime(): boolean {
  return typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;
}

export function emitOutbound(item: OutboundEvent): void {
  if (typeof window !== "undefined") {
    const log = window.__fridayOutboundLog ?? [];
    log.push(item);
    if (log.length > 50) log.shift();
    window.__fridayOutboundLog = log;
  }
  if (isTauriRuntime()) {
    void emit(item.event, item.payload);
  }
}
