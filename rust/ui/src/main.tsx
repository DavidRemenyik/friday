import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import "./styles/tokens.css";
import "./styles/island.css";
import "./styles/hover.css";
import "./styles/nudge.css";
import "./styles/drop.css";
import { Island } from "./island/Island";

const root = document.getElementById("root");
if (root) {
  createRoot(root).render(
    <StrictMode>
      <Island />
    </StrictMode>,
  );
}
