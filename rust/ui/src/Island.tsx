import { invoke } from "@tauri-apps/api/core";
import { emit } from "@tauri-apps/api/event";
import { useEffect, useRef } from "react";
import "./island.css";

export function Island() {
  const pill = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    const element = pill.current;
    if (!element) return;
    const report = () => {
      const box = element.getBoundingClientRect();
      const x = Math.floor(box.left);
      const y = Math.floor(box.top);
      const rect = { x, y, width: Math.ceil(box.right) - x, height: Math.ceil(box.bottom) - y };
      void invoke("set_interactive", { rects: [rect] });
    };
    const observer = new ResizeObserver(report);
    observer.observe(element);
    return () => observer.disconnect();
  }, []);

  return (
    <button
      ref={pill}
      className="island"
      type="button"
      aria-label="Friday"
      onClick={() => void emit("island-pressed")}
    >
      <span className="eye" />
      <span className="eye" />
    </button>
  );
}
