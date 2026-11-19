// mathlens popup page. The Python side owns all state and pushes events through
// window.ml.on(); the page sends commands back with post(). Model output is
// untrusted: it only reaches the DOM via textContent or the sanitising renderer.
"use strict";

const $ = (id) => document.getElementById(id);
const post = (cmd, extra = {}) => window.webkit.messageHandlers.ml.postMessage(JSON.stringify({ cmd, ...extra }));

const ICONS = {
  close: '<path d="M6 6l12 12M18 6L6 18"/>',
  chev: '<path d="M9 6l6 6-6 6"/>',
  cloud: '<path d="M7 18a4.5 4.5 0 0 1-.6-8.96A6 6 0 0 1 18 10.5a3.75 3.75 0 0 1-.5 7.5z"/>',
  warn: '<path d="M12 4l9 16H3zM12 10v4M12 17.2v.1"/>',
  ok: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
  info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v5M12 8v.1"/>',
  send: '<path d="M12 19V5M6 11l6-6 6 6"/>',
  redo: '<path d="M20 11a8 8 0 1 0-2.3 6.3M20 5v6h-6"/>',
  stop: '<rect x="6" y="6" width="12" height="12" rx="2"/>',
  scale: '<path d="M12 4v16M7 20h10M5 7h14M5 7l-3 7a3.5 3.5 0 0 0 6 0zM19 7l-3 7a3.5 3.5 0 0 0 6 0z"/>',
  copy: '<rect x="9" y="9" width="11" height="11" rx="2"/><path d="M5 15V6a2 2 0 0 1 2-2h8"/>',
  code: '<path d="M8 8l-4 4 4 4M16 8l4 4-4 4"/>',
};
const icon = (name) => `<svg viewBox="0 0 24 24" aria-hidden="true">${ICONS[name]}</svg>`;

function el(tag, cls, text) {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  if (text !== undefined) node.textContent = text;
  return node;
}

// --- colour: the same derivations as theme/Theme.qml ------------------------
function rgb(hex) { const n = parseInt(hex.slice(1), 16); return [(n >> 16) & 255, (n >> 8) & 255, n & 255]; }
function toHsv([r, g, b]) {
  const v = Math.max(r, g, b), d = v - Math.min(r, g, b), s = v ? d / v : 0;
  let h = 0;
  if (d) {
    if (v === r) h = ((g - b) / d + 6) % 6; else if (v === g) h = (b - r) / d + 2; else h = (r - g) / d + 4;
  }
  return [h, s, v];
}
function fromHsv([h, s, v]) {
  const c = v * s, x = c * (1 - Math.abs(h % 2 - 1)), m = v - c;
  const [r, g, b] = [[c, x, 0], [x, c, 0], [0, c, x], [0, x, c], [x, 0, c], [c, 0, x]][Math.floor(h) % 6];
  return [r + m, g + m, b + m].map((n) => Math.round(n));
}
const hex = (c) => "#" + c.map((n) => n.toString(16).padStart(2, "0")).join("");
function lighter(col, f) {  // Qt.lighter: scale value; overflow bleeds into saturation
  let [h, s, v] = toHsv(rgb(col));
  v *= f;
  if (v > 255) { s = Math.max(s - (v - 255) / 255, 0); v = 255; }
  return hex(fromHsv([h, s, v]));
}
function darker(col, f) { const [h, s, v] = toHsv(rgb(col)); return hex(fromHsv([h, s, v / f])); }

function applyTheme(t) {
  const r = document.documentElement.style;
  r.setProperty("--base", t.base);
  r.setProperty("--base-rgb", rgb(t.base).join(", "));
  r.setProperty("--alpha", t.alpha);
  r.setProperty("--accent", t.c1);
  r.setProperty("--accent-rgb", rgb(t.c1).join(", "));
  r.setProperty("--accent-bright", lighter(t.c1, 1.3));
  r.setProperty("--accent-dim", darker(t.c1, 1.45));
  r.setProperty("--c2", t.c2);
  r.setProperty("--c3", t.c3);
  r.setProperty("--c4", t.c4);
  r.setProperty("--sans", t.font_sans);
  r.setProperty("--mono", t.font_mono);
}

// --- markdown + math --------------------------------------------------------
const md = new marked.Marked({ gfm: true, breaks: false });
md.use({
  renderer: {
    html({ text }) { return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;"); },
    image({ text }) { return (text || "").replace(/&/g, "&amp;").replace(/</g, "&lt;"); },
    link({ tokens }) { return this.parser.parseInline(tokens); },
  },
});
// Models often write \\text{ \\Omega} or \\text{\\mu m}. KaTeX rejects math commands in
// text mode, so give each one its own math span: \\text{ $\\Omega$}.
const fixTextMode = (src) => src.replace(/\\(text(?:bf|it|rm)?|mbox)\{([^{}$]*)\}/g, (_, cmd, body) =>
  `\\${cmd}{${body.replace(/\\[a-zA-Z]+/g, (m) => `$${m}$`)}}`);
const mathCache = new Map();
function mathHtml(raw, display) {
  const src = fixTextMode(raw);
  const key = (display ? "D" : "I") + src;
  if (!mathCache.has(key)) {
    mathCache.set(key, katex.renderToString(src, { displayMode: display, throwOnError: false, strict: false, trust: false, output: "html" }));
    if (mathCache.size > 800) mathCache.delete(mathCache.keys().next().value);
  }
  return mathCache.get(key);
}
const MATH_OR_CODE = /```[\s\S]*?(?:```|$)|`[^`\n]*`|\$\$[\s\S]+?\$\$|\\\[[\s\S]+?\\\]|\\\([\s\S]+?\\\)|(?<![\\$\w])\$(?!\s)(?:\\\$|[^$\n])+?(?<!\s)\$(?![\d$])/g;
function render(text) {
  const maths = [];
  const hidden = text.replace(/[\uE000\uE001]/g, "").replace(MATH_OR_CODE, (m) => {
    if (m[0] === "`") return m;
    let display = false, src;
    if (m.startsWith("$$")) { display = true; src = m.slice(2, -2); }
    else if (m.startsWith("\\[")) { display = true; src = m.slice(2, -2); }
    else if (m.startsWith("\\(")) { src = m.slice(2, -2); }
    else { src = m.slice(1, -1); }
    maths.push(mathHtml(src.trim(), display));
    return `\uE000${maths.length - 1}\uE001`;
  });
  return md.parse(boxBare(hidden, maths)).replace(/\uE000(\d+)\uE001/g, (_, i) => maths[+i]);
}

// Models often write \boxed{...} with no $ around it. This runs after the real math is
// hidden, and matches braces by hand because a regex can't.
function boxBare(text, maths) {
  let out = "", i = 0;
  for (;;) {
    const at = text.indexOf("\\boxed{", i);
    if (at < 0) return out + text.slice(i);
    let depth = 0, end = at + 6;
    for (; end < text.length; end++) {
      if (text[end] === "\\") { end++; continue; }
      if (text[end] === "{") depth++;
      else if (text[end] === "}" && --depth === 0) break;
    }
    if (end >= text.length) return out + text.slice(i);    // still streaming: not closed yet
    maths.push(mathHtml(text.slice(at, end + 1), true));
    out += text.slice(i, at) + `\uE000${maths.length - 1}\uE001`;
    i = end + 1;
  }
}

// --- state ------------------------------------------------------------------
let models = [], selected = null, keys = {};
let busy = false, hasAnswer = false, hasAnything = false;
const runs = new Map();

function setBusy(b) {
  busy = b;
  $("rerun").innerHTML = b ? `${icon("stop")}<span>Stop</span>` : `${icon("redo")}<span>Re-run</span>`;
  refreshButtons();
}
function refreshButtons() {
  $("rerun").disabled = !hasAnything;
  $("rerun").title = busy ? "Stop this run" : `Run again with ${labelOf(selected)} (${keys.rerun || ""})`;
  $("second").disabled = busy || !hasAnswer;
  $("copyAnswer").disabled = !hasAnswer;
  $("copySolution").disabled = !hasAnswer;
  $("followup").disabled = !hasAnswer;
  $("send").disabled = !hasAnswer || !$("followup").value.trim();
}
const labelOf = (key) => (models.find((m) => m.key === key) || {}).label || key || "";

function buildSwitcher() {
  const sw = $("switcher");
  sw.querySelectorAll(".seg").forEach((n) => n.remove());
  models.forEach((m, i) => {
    const b = el("button", "seg");
    b.setAttribute("role", "radio");
    b.dataset.key = m.key;
    b.title = `${m.name || m.label}${m.cloud ? " (cloud)" : " (on this PC)"}  ${keys[`model_${i + 1}`] || ""}`;
    b.innerHTML = m.cloud ? icon("cloud") : "";
    b.append(document.createTextNode(m.label));
    b.addEventListener("click", () => post("select_model", { model: m.key }));
    sw.append(b);
  });
  buildSecondMenu();
}
function movePill() {
  const on = $("switcher").querySelector('.seg[aria-checked="true"]');
  const pill = $("pill");
  if (!on) { pill.style.width = 0; return; }
  pill.style.width = on.offsetWidth + "px";
  pill.style.transform = `translateX(${on.offsetLeft}px)`;
}
function selectModel(key) {
  selected = key;
  $("switcher").querySelectorAll(".seg").forEach((b) => b.setAttribute("aria-checked", String(b.dataset.key === key)));
  movePill();
  refreshButtons();
  buildSecondMenu();
}
function buildSecondMenu() {
  const menu = $("secondMenu");
  menu.replaceChildren();
  const primary = [...runs.values()].find((r) => r.kind === "answer" && r.done);
  models.filter((m) => !primary || m.key !== primary.answeredBy).forEach((m) => {
    const b = el("button");
    b.setAttribute("role", "menuitem");
    b.append(document.createTextNode(m.label));
    b.append(el("small", null, m.cloud ? "cloud" : "this PC"));
    b.addEventListener("click", () => { closeMenu(); post("second_opinion", { model: m.key }); });
    menu.append(b);
  });
}
function closeMenu() { $("secondMenu").classList.remove("open"); }
const menuOpen = () => $("secondMenu").classList.contains("open");

// --- one run's card ---------------------------------------------------------
function scrollFollow() {
  const s = $("scroll");
  if (s.scrollHeight - s.scrollTop - s.clientHeight < 140) s.scrollTop = s.scrollHeight;
}
function makeRun(ev) {
  const root = el("section", "run");
  if (ev.user_text) root.append(el("div", "you", ev.user_text));
  const head = el("div", "run-head");
  const tag = el("span", "tag model");
  const timer = el("span", "timer");
  head.append(tag);
  const KIND = { second: "second opinion", verify: "verification run" };
  if (KIND[ev.kind]) head.append(el("span", "tag", KIND[ev.kind]));
  head.append(el("span", "spacer"), timer);
  const banners = el("div");
  const status = el("div", "status");
  status.hidden = true;
  const answer = el("div", "answer");
  root.append(head, banners, status, answer);
  $("runs").append(root);
  const run = { id: ev.run, kind: ev.kind, root, head, tag, timer, banners, status, answer, think: null, thinkText: null, tools: new Map(),
    text: "", thought: "", started: performance.now(), done: false, answeredBy: ev.model, frame: 0, toolCount: 0 };
  setBackend(run, ev.label, ev.cloud, ev.notice);
  run.tick = setInterval(() => { run.timer.textContent = `${Math.round((performance.now() - run.started) / 1000)} s`; }, 250);
  runs.set(ev.run, run);
  return run;
}
function setBackend(run, label, cloud, notice) {
  run.tag.className = "tag " + (cloud ? "cloud" : "model");
  run.tag.innerHTML = cloud ? icon("cloud") : "";
  run.tag.append(document.createTextNode(label));
  if (cloud && notice) addBanner(run, "cloud", "cloud", notice);
}
function addBanner(run, cls, iconName, text, extra) {
  const b = el("div", "banner " + cls);
  b.innerHTML = icon(iconName);
  const body = el("div", null, text);
  if (extra) extra.forEach((line) => body.append(el("span", "ans", line)));
  b.append(body);
  run.banners.append(b);
  scrollFollow();
  return b;
}
function setStatus(run, state, text) {
  if (!text) { run.status.hidden = true; return; }
  run.status.hidden = false;
  run.status.replaceChildren();
  if (state === "loading") {
    const bar = el("span", "loadbar");
    bar.append(el("i"));
    run.status.append(bar);
  } else {
    const dots = el("span", "dots");
    dots.append(el("i"), el("i"), el("i"));
    run.status.append(dots);
  }
  run.status.append(el("span", null, text));
}
function ensureThink(run) {
  if (run.think) return;
  const box = el("div", "think");
  const headBtn = el("button", "think-head");
  headBtn.innerHTML = `<span class="chev">${icon("chev")}</span>`;
  const label = el("span", null, "Thinking…");
  const tail = el("span", "tail");
  headBtn.append(label, tail);
  headBtn.addEventListener("click", () => box.classList.toggle("open"));
  const body = el("div", "think-body");
  const inner = el("div", "think-inner");
  body.append(inner);
  box.append(headBtn, body);
  run.root.insertBefore(box, run.answer);
  Object.assign(run, { think: box, thinkLabel: label, thinkTail: tail, thinkInner: inner, thinkText: null, thinkStart: performance.now() });
}
function appendThinking(run, delta) {
  ensureThink(run);
  if (!run.thinkText) {
    run.thinkText = el("pre", "think-text");
    run.thinkInner.append(run.thinkText);
  }
  run.thinkText.append(document.createTextNode(delta));
  run.thought += delta;
  run.thinkTail.textContent = run.thought.slice(-120).replace(/\s+/g, " ");
  scrollFollow();
}
function finishThinking(run) {
  if (!run.think || run.thinkEnd) return;
  run.thinkEnd = performance.now();
  run.thinkTail.textContent = "";
  updateThinkLabel(run);
}
function updateThinkLabel(run) {
  const secs = Math.max(1, Math.round((run.thinkEnd - run.thinkStart) / 1000));
  const tools = run.toolCount ? ` · ${run.toolCount} python ${run.toolCount === 1 ? "run" : "runs"}` : "";
  run.thinkLabel.textContent = `Thought for ${secs} s${tools}`;
}
function addTool(run, ev) {
  ensureThink(run);
  run.toolCount += 1;
  run.thinkText = null;
  if (run.thinkEnd) updateThinkLabel(run); else run.thinkLabel.textContent = `Thinking… · ${run.toolCount} python ${run.toolCount === 1 ? "run" : "runs"}`;
  const box = el("div", "tool");
  const head = el("div", "tool-head");
  head.innerHTML = icon("code");
  const title = el("span", null, "python · running in the sandbox…");
  head.append(title);
  const code = el("pre", null, ev.code);
  box.append(head, code);
  run.thinkInner.append(box);
  run.tools.set(ev.id, { head, title, box });
  setStatus(run, "reading", "Running python…");
  scrollFollow();
}
function toolResult(run, ev) {
  const t = run.tools.get(ev.id);
  setStatus(run, "", "");
  if (!t) return;
  t.title.textContent = `python · ${ev.ok ? "finished" : "failed"} in ${ev.seconds} s`;
  if (!ev.ok) t.head.classList.add("bad");
  t.box.append(el("pre", "out", ev.output));
  run.tailReset = true;
}
function queueRender(run) {
  if (run.frame) return;
  run.frame = setTimeout(() => {
    run.frame = 0;
    run.answer.innerHTML = render(run.text);
    scrollFollow();
  }, 70);
}
function resetOutput(run) {
  run.text = ""; run.thought = "";
  clearTimeout(run.frame); run.frame = 0;
  run.answer.replaceChildren();
  if (run.think) { run.think.remove(); run.think = null; run.thinkEnd = 0; }
  run.toolCount = 0; run.tools.clear();
}
function endRun(run) {
  clearInterval(run.tick);
  run.done = true;
  setStatus(run, "", "");
  finishThinking(run);
}

function metaLine(run, m) {
  const box = el("div", "meta");
  const who = el("span");
  who.append(el("b", null, m.label));
  who.append(document.createTextNode(m.model_name && m.model_name !== m.label ? ` · ${m.model_name}` : ""));
  box.append(who, el("span", null, m.cloud ? "in the cloud" : "on this PC"), el("span", null, `${m.elapsed} s`));
  if (m.load_s) box.append(el("span", null, `model loaded in ${m.load_s} s`));
  if (m.gen_tps) box.append(el("span", null, `${m.gen_tps} tokens/s`));
  if (m.tool_calls) box.append(el("span", null, `${m.tool_calls} python ${m.tool_calls === 1 ? "run" : "runs"}`));
  if (m.truncated) box.append(el("span", "cut", "cut off at the token limit"));
  run.root.append(box);
}

// --- events from Python -----------------------------------------------------
const handlers = {
  init(ev) {
    models = ev.models; keys = ev.keys;
    buildSwitcher();
    selectModel(ev.current);
    $("verify").checked = ev.verify;
    setBusy(false);
    if (ev.error) toast(ev.error, 6000);
  },
  theme(ev) { applyTheme(ev.tokens); requestAnimationFrame(movePill); },
  selected(ev) { selectModel(ev.model); },
  verify(ev) { $("verify").checked = ev.on; },
  problem(ev) {
    runs.forEach((r) => { clearInterval(r.tick); clearTimeout(r.frame); });
    runs.clear();
    $("runs").replaceChildren();
    hasAnswer = false; hasAnything = true;
    $("shot").hidden = false;
    $("shot").classList.remove("open");
    $("shotImg").src = ev.image;
    $("followup").value = "";
    $("scroll").scrollTop = 0;
    closeMenu();
    setBusy(true);
    autosize();
  },
  clear() {
    runs.forEach((r) => { clearInterval(r.tick); clearTimeout(r.frame); });
    runs.clear();
    $("runs").replaceChildren();
    hasAnswer = false;
    setBusy(true);
  },
  run_start(ev) { makeRun(ev); setBusy(true); scrollFollow(); },
  status(ev) { const r = runs.get(ev.run); if (r) setStatus(r, ev.state, ev.text); },
  thinking(ev) { const r = runs.get(ev.run); if (r) appendThinking(r, ev.delta); },
  answer(ev) {
    const r = runs.get(ev.run);
    if (!r) return;
    setStatus(r, "", "");
    finishThinking(r);
    r.text += ev.delta;
    queueRender(r);
  },
  tool_call(ev) { const r = runs.get(ev.run); if (r) addTool(r, ev); },
  tool_result(ev) { const r = runs.get(ev.run); if (r) toolResult(r, ev); },
  fallback(ev) {
    const r = runs.get(ev.run);
    if (!r) return;
    resetOutput(r);
    r.answeredBy = ev.to;
    addBanner(r, "warn", "warn", `${ev.from} couldn't answer: ${ev.reason} Trying ${ev.label} instead.`);
    setBackend(r, ev.label, ev.cloud, ev.notice);
  },
  run_end(ev) {
    const r = runs.get(ev.run);
    if (!r) return;
    clearTimeout(r.frame); r.frame = 0;
    r.text = ev.text;
    r.answer.innerHTML = render(r.text);
    r.answeredBy = ev.meta.backend;
    endRun(r);
    metaLine(r, ev.meta);
    r.timer.textContent = "";
    if (r.kind === "answer" || r.kind === "followup") hasAnswer = true;
    buildSecondMenu();
    setBusy(ev.more === true);
    scrollFollow();
  },
  run_error(ev) {
    const r = runs.get(ev.run);
    if (!r) return;
    endRun(r);
    r.timer.textContent = "";
    addBanner(r, "warn", "warn", ev.message);
    setBusy(false);
  },
  run_cancelled(ev) {
    const r = runs.get(ev.run);
    if (r) {
      endRun(r);
      r.timer.textContent = "";
      addBanner(r, "", "info", "Stopped.");
    }
    setBusy(false);
  },
  comparison(ev) {
    const last = [...runs.values()].pop();
    if (!last) return;
    setBusy(false);
    if (ev.agree === true) addBanner(last, "ok", "ok", `${ev.label_a} and ${ev.label_b} agree on the final answer.`);
    else if (ev.agree === false) addBanner(last, "warn", "warn", `The final answers disagree. Check the work before trusting either one.`, [`${ev.label_a}: ${ev.a}`, `${ev.label_b}: ${ev.b}`]);
    else addBanner(last, "", "info", "These answers couldn't be compared automatically. Check them by eye.", [`${ev.label_a}: ${ev.a || "(nothing boxed)"}`, `${ev.label_b}: ${ev.b || "(nothing boxed)"}`]);
  },
  notice(ev) { toast(ev.text); },
  copied(ev) { toast(ev.ok ? `Copied ${ev.what}` : `Couldn't copy: ${ev.error}`); },
};

let toastTimer = 0;
function toast(text, ms = 1800) {
  const t = $("toast");
  t.textContent = text;
  t.classList.add("show");
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => t.classList.remove("show"), ms);
}

window.ml = { on(ev) { const fn = handlers[ev.ev]; if (fn) fn(ev); } };

// --- controls ---------------------------------------------------------------
function autosize() {
  const t = $("followup");
  t.style.height = "";              // empty: one row, even if there's no layout yet to measure
  if (t.value) t.style.height = Math.min(t.scrollHeight, 110) + "px";
}
function sendFollowup() {
  const t = $("followup");
  const text = t.value.trim();
  if (!text || t.disabled) return;
  post("followup", { text });
  t.value = "";
  autosize();
  refreshButtons();
}
$("close").innerHTML = icon("close");
$("send").innerHTML = icon("send");
$("second").innerHTML = `${icon("scale")}<span>Second opinion</span>`;
$("copyAnswer").innerHTML = `${icon("copy")}<span>Copy answer</span>`;
$("copySolution").innerHTML = `${icon("copy")}<span>Copy full solution</span>`;
$("close").addEventListener("click", () => post("close"));
$("send").addEventListener("click", sendFollowup);
$("rerun").addEventListener("click", () => post(busy ? "stop" : "rerun"));
$("second").addEventListener("click", (e) => { e.stopPropagation(); $("secondMenu").classList.toggle("open"); });
$("copyAnswer").addEventListener("click", () => post("copy", { what: "answer" }));
$("copySolution").addEventListener("click", () => post("copy", { what: "solution" }));
$("verify").addEventListener("change", (e) => post("verify", { on: e.target.checked }));
$("shotImg").addEventListener("click", () => $("shot").classList.toggle("open"));
document.addEventListener("click", (e) => { if (menuOpen() && !$("secondMenu").contains(e.target)) closeMenu(); });
window.addEventListener("resize", movePill);

const followup = $("followup");
followup.addEventListener("input", () => { autosize(); refreshButtons(); });
followup.addEventListener("keydown", (e) => {
  if (e.key === "Enter" && !e.shiftKey) { e.preventDefault(); sendFollowup(); }
});

function comboOf(e) {
  const parts = [];
  if (e.ctrlKey) parts.push("Ctrl");
  if (e.altKey) parts.push("Alt");
  if (e.shiftKey) parts.push("Shift");
  if (["Control", "Alt", "Shift", "Meta"].includes(e.key)) return "";
  parts.push(e.key.length === 1 ? e.key.toUpperCase() : e.key);
  return parts.join("+");
}
document.addEventListener("keydown", (e) => {
  if (e.key === "Escape") {
    e.preventDefault();
    if (menuOpen()) closeMenu(); else post("close");
    return;
  }
  const combo = comboOf(e);
  if (!combo) return;
  const action = Object.keys(keys).find((k) => keys[k] === combo);
  if (!action) return;
  e.preventDefault();
  const n = action.match(/^model_(\d)$/);
  if (n) { const m = models[+n[1] - 1]; if (m) post("select_model", { model: m.key }); return; }
  if (action === "cycle_model") post("cycle_model");
  else if (action === "rerun") { if (!$("rerun").disabled) post(busy ? "stop" : "rerun"); }
  else if (action === "copy_answer") { if (hasAnswer) post("copy", { what: "answer" }); }
  else if (action === "copy_solution") { if (hasAnswer) post("copy", { what: "solution" }); }
  else if (action === "second_opinion") { if (!$("second").disabled) $("secondMenu").classList.toggle("open"); }
  else if (action === "followup") { if (!followup.disabled) followup.focus(); }
});

post("ready");
