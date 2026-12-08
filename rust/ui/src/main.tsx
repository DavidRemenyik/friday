import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import "./styles/tokens.css";
import "./styles/island.css";
import "./styles/hover.css";
import "./styles/nudge.css";
import "./styles/drop.css";
import "./styles/chat.css";
import "./styles/writer.css";
import { ChatWindow } from "./chat/ChatWindow";
import { InkOverlay } from "./ink/InkOverlay";
import { Island } from "./island/Island";
import { LassoOverlay } from "./lasso/LassoOverlay";
import { FieldFaceOverlay } from "./writer/FieldFaceOverlay";
import { WriterOverlay } from "./writer/WriterOverlay";

const view =
  typeof window !== "undefined"
    ? new URLSearchParams(window.location.search).get("view")
    : null;

const root = document.getElementById("root");
if (root) {
  const content =
    view === "chat" ? (
      <ChatWindow />
    ) : view === "ink" ? (
      <InkOverlay />
    ) : view === "lasso" ? (
      <LassoOverlay />
    ) : view === "writer" ? (
      <WriterOverlay />
    ) : view === "field-face" ? (
      <FieldFaceOverlay />
    ) : (
      <Island />
    );
  createRoot(root).render(<StrictMode>{content}</StrictMode>);
}
