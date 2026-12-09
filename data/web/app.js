// RTV+ companion app. Talks only to the WorldFamilyTree RTV server on the
// local network; every request carries the device token issued at pairing.
"use strict";
const $ = s => document.querySelector(s);
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
let token = localStorage.getItem("rtvToken") || "";
let spoilerFree = localStorage.getItem("rtvSpoilerFree") === "1";
let status = null, hgs = [], lastLine = 0, curTab = "live", camTimer = 0;
const myVote = () => localStorage.getItem("rtvVote");

async function api(path, body) {
  const sep = path.includes("?") ? "&" : "?";
  const opt = { headers: { Authorization: "Bearer " + token } };
  if (body !== undefined) { opt.method = "POST"; opt.body = JSON.stringify(body); opt.headers["Content-Type"] = "application/json"; }
  const r = await fetch(path + (spoilerFree ? sep + "spoilerFree=1" : ""), opt);
  if (r.status === 401) { showPair("This device is no longer paired."); throw new Error("unpaired"); }
  if (!r.ok) throw new Error(await r.text());
  return r.json();
}
const withToken = u => u + (u.includes("?") ? "&" : "?") + "t=" + encodeURIComponent(token);
const fmtTime = s => { const d = Math.floor(s / 86400) + 1, h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60); return `Day ${d} ${String(h).padStart(2, "0")}:${String(m).padStart(2, "0")}`; };

// ------------------------------------------------------------ pairing
function showPair(msg) {
  $("#pairView").classList.remove("hidden"); $("#appView").classList.add("hidden");
  $("#pairMsg").textContent = msg || "";
}
$("#pairForm").addEventListener("submit", async e => {
  e.preventDefault();
  $("#pairMsg").textContent = "Pairing…";
  try {
    const r = await fetch("/api/pair", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ code: $("#pairCode").value.trim(), name: $("#pairName").value.trim() }) });
    const j = await r.json();
    if (!r.ok) { $("#pairMsg").textContent = j.error || "Pairing failed"; return; }
    token = j.token; localStorage.setItem("rtvToken", token);
    startApp();
  } catch (err) { $("#pairMsg").textContent = "Cannot reach the RTV server: " + err.message; }
});
$("#unpair").onclick = () => { localStorage.removeItem("rtvToken"); token = ""; location.reload(); };

// ------------------------------------------------------------ tabs
document.querySelectorAll("#tabs button").forEach(b => b.onclick = () => {
  document.querySelectorAll("#tabs button").forEach(x => x.classList.toggle("on", x === b));
  curTab = b.dataset.tab;
  document.querySelectorAll(".tab").forEach(t => t.classList.toggle("hidden", t.id !== "tab-" + curTab));
  refreshTab();
});

// ------------------------------------------------------------ live video
const video = $("#video");
let stillTimer = 0;
function startVideo() {
  const src = withToken("/live/live.m3u8");
  if (video.canPlayType("application/vnd.apple.mpegurl")) {
    // Safari / iOS: native HLS.
    video.classList.remove("hidden"); $("#still").classList.add("hidden");
    video.src = src; video.play().catch(() => {});
    video.onerror = () => fallbackStills("Live HLS unavailable - showing program snapshots.");
  } else {
    fallbackStills("This browser has no native HLS. Showing program snapshots (open in Safari on iPhone for live video and sound).");
  }
}
function fallbackStills(note) {
  video.classList.add("hidden"); const img = $("#still"); img.classList.remove("hidden");
  $("#feedNote").textContent = note;
  clearInterval(stillTimer);
  const tick = () => { img.src = withToken("/api/program.bmp?ts=" + Date.now()); };
  tick(); stillTimer = setInterval(tick, 2000);
}
$("#unmute").onclick = () => { video.muted = false; video.play().catch(() => {}); $("#unmute").classList.add("hidden"); };
$("#listen").onchange = async e => {
  const v = e.target.value;
  const cam = status ? status.programCamera : 0;
  let room = "";
  const c = camList.find(c => c.number === cam); if (c) room = c.room;
  await api("/api/listen", { mode: v, room }).catch(() => {});
};
video.addEventListener("loadedmetadata", () => { $("#feedNote").textContent = "Live HLS - a few seconds behind real time"; });

// ------------------------------------------------------------ cameras
let camList = [];
async function refreshCams() {
  camList = await api("/api/cameras");
  const el = $("#cams");
  if (el.children.length !== camList.length) {
    el.innerHTML = camList.map(c => `<button class="cam" data-cam="${c.number}"><img alt=""><div><span class="occ"></span>CAM ${c.number} · ${esc(c.name)}</div></button>`).join("");
    el.querySelectorAll(".cam").forEach(b => b.onclick = async () => { await api("/api/camera", { camera: +b.dataset.cam }).catch(() => {}); refreshStatus(); });
  }
  camList.forEach((c, i) => {
    const b = el.children[i];
    b.classList.toggle("on", status && status.programCamera === c.number);
    b.querySelector(".occ").textContent = c.occupancy ? "👤 " + c.occupancy : "empty";
    // Previews refresh only when fresh frames exist; an age is always shown.
    const img = b.querySelector("img");
    if (c.previewAge >= 0 && c.previewAge < 30) img.src = withToken(`/api/preview/${c.number}?ts=${Date.now()}`);
    img.title = c.previewAge < 0 ? "no frame yet" : `rendered ${c.previewAge.toFixed(0)} s ago`;
  });
}

// ------------------------------------------------------------ status
async function refreshStatus() {
  status = await api("/api/status");
  const b = $("#liveBadge");
  b.textContent = status.liveLabel; b.className = "badge " + (status.liveLabel === "LIVE" ? "live" : status.liveLabel === "PAUSED" ? "pause" : "acc");
  $("#clock").textContent = `S${status.season} · Wk ${status.week} · ${status.clock}`;
  if (!status.streaming && video.src) fallbackStills("The live encoder is not running on the server. Showing program snapshots.");
  $("#convos").innerHTML = (status.conversations || []).map(c => `<div>${c.members.map(esc).join(", ")} <span class="t">in ${esc(c.room)}${c.whisper ? " · whispering" : ""}${c.strategic ? " · strategy" : ""}</span></div>`).join("") || `<div class="t">Nobody is talking right now.</div>`;
  document.querySelectorAll("[data-mode]").forEach(x => x.classList.toggle("on", x.dataset.mode === status.timeMode));
  $("#sys").textContent = `Phase: ${status.phase}\nNext: ${status.next}\nTime mode: ${status.timeMode} (x${(+status.timeScale).toFixed(1)})\nProgram: CAM ${status.programCamera} (${status.directorReason || "manual"})\nDialogue AI: ${status.llm}\nFeed: ${status.feed} · quality ${status.quality}\nRender: ${(+status.perf.renderMs).toFixed(1)} ms · CPU ${(+status.perf.cpu).toFixed(0)}% · RAM ${(+status.perf.ramMB).toFixed(0)} MB · disk free ${(+status.perf.diskFreeGB).toFixed(1)} GB\nFFmpeg: ${status.ffmpeg ? "found" : "missing"} · streaming: ${status.streaming}\nEpisodes: ${status.episodeStatus}`;
  renderBoard();
}
function renderBoard() {
  if (!status) return;
  const s = status;
  $("#board").innerHTML = `<div><b>Head of Household</b>${esc(s.hoh || "—")}</div><div><b>Power of Veto</b>${esc(s.veto || "—")}</div>
    <div><b>Nominees</b>${(s.nominees || []).map(esc).join(", ") || "—"}</div><div><b>Remaining</b>${s.remaining}</div>
    <div><b>Jury</b>${(s.jury || []).map(esc).join(", ") || "—"}</div><div><b>Phase</b>${esc(s.phase)}<br><span class="t">${esc(s.next)}</span></div>
    ${s.winner ? `<div><b>Winner</b>${esc(s.winner)}</div><div><b>Fan favourite</b>${esc(s.fanFavorite || "not enough real votes")}</div>` : ""}`;
  const c = s.competition;
  $("#comp").innerHTML = c ? `<div><b>${esc(c.title)}</b> <span class="t">${esc(c.type)} · ${esc(c.purpose)}</span><br>${esc(c.description)}<br><i>${esc(c.commentary)}</i></div>` +
    c.participants.map((p, i) => `<div>${i + 1}. ${esc(p.name)} <span class="t">${p.out ? "OUT" : esc(p.status)} · ${(+p.score).toFixed(1)}</span></div>`).join("") : `<div class="t">No competition in progress.</div>`;
}

// ------------------------------------------------------------ transcript
async function refreshTranscript() {
  const lines = await api("/api/transcript?since=" + lastLine);
  if (!lines.length) return;
  const el = $("#transcript");
  const stick = el.scrollTop + el.clientHeight >= el.scrollHeight - 30;
  for (const l of lines) {
    lastLine = Math.max(lastLine, l.id);
    const p = document.createElement("p");
    if (l.whisper) p.className = "w";
    p.innerHTML = `<b>${esc(l.speaker)}</b> ${esc(l.text)} <span class="r">${esc(l.room)} · ${fmtTime(l.time)}${l.llm ? " · local LLM" : ""}</span>`;
    el.appendChild(p);
  }
  while (el.children.length > 200) el.removeChild(el.firstChild);
  if (stick) el.scrollTop = el.scrollHeight;
}

// ------------------------------------------------------------ house
async function refreshHouse() {
  hgs = await api("/api/houseguests");
  const s = status || {};
  $("#hgs").innerHTML = hgs.map(h => {
    const tags = [];
    if (s.hoh === h.name) tags.push('<span class="tag hoh">HOH</span>');
    if (s.veto === h.name) tags.push('<span class="tag pov">POV</span>');
    if ((s.nominees || []).includes(h.name)) tags.push('<span class="tag nom">NOM</span>');
    if (h.juror) tags.push('<span class="tag jury">JURY</span>');
    (h.alliances || []).forEach(a => tags.push(`<span class="tag">${esc(a)}</span>`));
    return `<div class="hg ${h.active ? "" : "out"}"><div class="mic"><i style="height:${Math.min(100, h.micLevel * 300)}%"></i></div>
      <span class="dot" style="background:${h.shirt}"></span><span class="name">${esc(h.name)}</span>
      <div class="sub">${esc(h.occupation)} · ${esc(h.hometown)}</div>
      <div class="sub">${h.active ? esc(h.activity) + " · " + esc(h.roomName) : h.evicted ? "Evicted" + (h.placement ? " · #" + h.placement : "") : "—"}</div>
      <div class="sub">${esc(h.label || "")}</div>${tags.join("")}</div>`;
  }).join("");
  const r = await api("/api/relationships");
  const color = v => { const x = Math.max(-1, Math.min(1, v)); return x >= 0 ? `rgba(62,207,142,${x})` : `rgba(230,57,70,${-x})`; };
  let t = `<table class="rel"><tr><th class="rh"></th>${r.names.map(n => `<th>${esc(n)}</th>`).join("")}</tr>`;
  r.matrix.forEach((row, i) => {
    t += `<tr><th class="rh">${esc(r.names[i])}</th>` + row.map((c, j) => i === j ? "<td></td>" : `<td style="background:${color(c.opinion ?? c.friendship)}" title="${esc(r.names[i])} → ${esc(r.names[j])}: friendship ${(+c.friendship).toFixed(2)}${c.trust !== undefined ? ", trust " + (+c.trust).toFixed(2) : ""}"></td>`).join("") + "</tr>";
  });
  t += "</table>";
  if (r.alliances && r.alliances.length) t += r.alliances.map(a => `<div class="fine">Alliance <b>${esc(a.name)}</b>: ${a.members.map(esc).join(", ")}</div>`).join("");
  $("#rels").innerHTML = t;
}

// ------------------------------------------------------------ game
async function refreshGame() {
  if (!hgs.length) hgs = await api("/api/houseguests");
  $("#vote").innerHTML = hgs.filter(h => h.active || h.juror).map(h => `<button data-hg="${h.idx}" class="${myVote() == h.idx ? "voted" : ""}">${esc(h.first)}</button>`).join("");
  $("#vote").querySelectorAll("button").forEach(b => b.onclick = async () => {
    try { await api("/api/vote", { houseguest: +b.dataset.hg }); localStorage.setItem("rtvVote", b.dataset.hg); refreshGame(); } catch (e) { alert(e.message); }
  });
  const ev = await api("/api/events");
  $("#events").innerHTML = ev.map(e => `<div><span class="t">${fmtTime(e.time)}</span>${esc(e.text)}${e.detail ? `<br><span class="t">${esc(e.detail)}</span>` : ""}</div>`).join("");
}

// ------------------------------------------------------------ episodes
async function refreshEpisodes() {
  const eps = await api("/api/episodes");
  $("#eps").innerHTML = eps.slice().reverse().map(e => `<div class="ep"><img src="${e.thumbUrl && e.published ? withToken(e.thumbUrl) : "icon.svg"}" alt="">
    <div class="meta"><b>${esc(e.id)} · ${esc(e.title)}</b><small>${esc(e.status)} · ${((+e.duration || 0) / 60).toFixed(1)} min · ${e.footageScenes || 0} live-footage scenes, ${e.reconstructedScenes || 0} reconstructed summaries</small>
    ${e.published ? `<button data-url="${esc(e.url)}">Watch</button>` : `<button data-pub="${esc(e.id)}">Approve &amp; publish</button>`}</div></div>`).join("") || `<div class="t">No episodes yet. The first episode is produced automatically from recorded footage, or tap “Produce episode now” in Settings.</div>`;
  $("#eps").querySelectorAll("[data-url]").forEach(b => b.onclick = () => { const v = $("#epVideo"); v.classList.remove("hidden"); v.src = withToken(b.dataset.url); v.play().catch(() => {}); });
  $("#eps").querySelectorAll("[data-pub]").forEach(b => b.onclick = async () => { await api("/api/control", { action: "publish", value: b.dataset.pub }); refreshEpisodes(); });
}

// ------------------------------------------------------------ settings
$("#spoilerFree").checked = spoilerFree;
$("#spoilerFree").onchange = e => { spoilerFree = e.target.checked; localStorage.setItem("rtvSpoilerFree", spoilerFree ? "1" : "0"); $("#transcript").innerHTML = ""; lastLine = 0; refreshTab(); };
document.querySelectorAll("[data-mode]").forEach(b => b.onclick = async () => { const r = await api("/api/control", { action: "timemode", value: b.dataset.mode }); $("#ctlMsg").textContent = r.message; refreshStatus(); });
$("#btnEpisode").onclick = async () => { const r = await api("/api/control", { action: "episode" }); $("#ctlMsg").textContent = r.message; };
$("#btnCheckpoint").onclick = async () => { const r = await api("/api/control", { action: "checkpoint" }); $("#ctlMsg").textContent = r.message === "ok" ? "Checkpoint saved." : r.message; };

function refreshTab() {
  const p = { live: refreshCams, house: refreshHouse, game: refreshGame, episodes: refreshEpisodes, settings: async () => {} }[curTab];
  p && p().catch(() => {});
}

function startApp() {
  $("#pairView").classList.add("hidden"); $("#appView").classList.remove("hidden");
  refreshStatus().then(() => { startVideo(); refreshCams(); }).catch(() => {});
  setInterval(() => refreshStatus().catch(() => {}), 2000);
  setInterval(() => { if (curTab === "live") refreshTranscript().catch(() => {}); }, 1500);
  clearInterval(camTimer); camTimer = setInterval(refreshTab, 5000);
}

if ("serviceWorker" in navigator) navigator.serviceWorker.register("sw.js").catch(() => {});
if (token) startApp(); else showPair();
