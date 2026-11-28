const video = $("#demo-video");
const tabs = $$(".tab");
const starts = tabs.map(t => Number(t.dataset.at));
const pauseBtn = $("#demo-pause");
const soundBtn = $("#demo-sound");
const pad = n => String(Math.floor(n)).padStart(2, "0");
const clock = s => `${pad(s / 60)}:${pad(s % 60)}`;

function sync() {
  const t = video.currentTime, end = video.duration || 34;
  const i = starts.reduce((acc, s, n) => (t >= s ? n : acc), 0);
  const next = starts[i + 1] ?? end;
  tabs.forEach((tab, n) => {
    tab.setAttribute("aria-selected", n === i);
    $(".bar", tab).style.width = n === i ? `${Math.min(100, ((t - starts[i]) / (next - starts[i])) * 100)}%` : "0";
  });
  $("#demo-time").textContent = `${clock(t)} / ${clock(end)}`;
}
video.addEventListener("timeupdate", sync);
video.addEventListener("loadedmetadata", sync);

function setPaused(p) {
  if (p) video.pause(); else video.play();
  pauseBtn.textContent = p ? "Play" : "Pause";
  pauseBtn.setAttribute("aria-label", p ? "Play the film" : "Pause the film");
}
pauseBtn.addEventListener("click", () => setPaused(!video.paused));
soundBtn.addEventListener("click", () => {
  video.muted = !video.muted;
  soundBtn.textContent = video.muted ? "Sound on" : "Sound off";
  soundBtn.setAttribute("aria-label", video.muted ? "Turn sound on" : "Turn sound off");
  if (!video.muted && video.paused) setPaused(false);
});
tabs.forEach((tab, n) => tab.addEventListener("click", () => {
  video.currentTime = starts[n];
  setPaused(false);
}));
if (reduced) setPaused(true);

const demo = $("#demo");
const hero = $(".hero");
hero.addEventListener("pointermove", e => {
  if (reduced || innerWidth <= 1080) return;
  const r = demo.getBoundingClientRect();
  const nx = Math.max(-1, Math.min(1, (e.clientX - r.left - r.width / 2) / (innerWidth / 2)));
  const ny = Math.max(-1, Math.min(1, (e.clientY - r.top - r.height / 2) / (innerHeight / 2)));
  demo.style.transform = `perspective(1400px) rotateY(${(nx * 4).toFixed(2)}deg) rotateX(${(-ny * 3).toFixed(2)}deg)`;
});
hero.addEventListener("pointerleave", () => (demo.style.transform = ""));
