import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { Island } from "./Island";

const root = document.getElementById("root");
if (root) {
  createRoot(root).render(
    <StrictMode>
      <Island />
    </StrictMode>,
  );
}
