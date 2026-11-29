#!/usr/bin/env node
/**
 * Automates Apple Logic Pro Creator Studio 13.0 (com.apple.mobilelogic) to import the 4 Seicento
 * soundtrack MIDI files, swap genre-specific drum kits via Logic's Browser where desired, bounce
 * lossless 48 kHz AIFF masters, and save .logicx projects under ~/Music/Logic/Seicento Soundtrack/.
 *
 * Requires Accessibility ("System & App Protection Override" on macOS 26+) and Automation permissions
 * for the launching app (e.g. T3 Code).
 *
 * Usage:
 *   node tools/music/logic_bounce.mjs [track_stem ...]
 */
import { execFileSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, rmSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const MIDI_DIR = join(HERE, "midi");
const LOGIC_BOUNCES = join(homedir(), "Music", "Logic", "Bounces");
const OUT_ROOT = join(homedir(), "Music", "Logic", "Seicento Soundtrack");
const OUT_BOUNCES = join(OUT_ROOT, "Bounces");
const BUNDLE_ID = process.env.LOGIC_BUNDLE_ID ?? "com.apple.mobilelogic";

const ALL_TRACKS = [
  { stem: "edm_neon_apex", project: "Neon Apex (EDM)", drumSearch: "Big Room" },
  { stem: "numetal_redline_static", project: "Redline Static (Nu-Metal)", drumSearch: "" },
  { stem: "hardrock_tarmac_overdrive", project: "Tarmac Overdrive (Hard Rock)", drumSearch: "" },
  { stem: "hiphop_brzeszcze_midnight", project: "Brzeszcze Midnight (Hip-Hop)", drumSearch: "808" },
];

const JXA_BODY = `
const BUNDLE_ID = ${JSON.stringify(BUNDLE_ID)};
const SE = Application("System Events");
const app = Application(BUNDLE_ID);
app.activate();
const p = SE.processes.whose({ bundleIdentifier: BUNDLE_ID })[0];
function ensureFront() {
  for (let i = 0; i < 20 && !p.frontmost(); i++) { p.frontmost = true; delay(0.15); }
  if (!p.frontmost()) throw new Error("Logic Pro did not become frontmost");
}
function safe(fn, fb) { try { return fn(); } catch (e) { return fb; } }
function labelOf(e) {
  return safe(() => e.title() || e.name() || e.description() || "", "");
}
function clickMenu(path) {
  ensureFront();
  let el = p.menuBars[0].menuBarItems.byName(path[0]);
  for (let i = 1; i < path.length; i++) el = el.menus[0].menuItems.byName(path[i]);
  el.click();
}
function findButton(win, wanted) {
  const direct = safe(() => win.buttons(), []);
  for (const b of direct) if (labelOf(b) === wanted) return b;
  function walk(el, d) {
    if (d > 5) return null;
    const r = safe(() => el.role(), "");
    if (r === "AXButton" && labelOf(el) === wanted) return el;
    if (r === "AXBrowser" || r === "AXOutline" || r === "AXTable") return null;
    const kids = safe(() => el.uiElements(), []);
    for (const k of kids) { const f = walk(k, d + 1); if (f) return f; }
    return null;
  }
  return walk(win, 0);
}
function findFirst(el, pred, depth, maxDepth) {
  if (depth > (maxDepth || 8)) return null;
  if (pred(el)) return el;
  const kids = safe(() => el.uiElements(), []);
  if (kids.length > 80) return null;
  for (const k of kids) { const f = findFirst(k, pred, depth + 1, maxDepth); if (f) return f; }
  return null;
}
function findCheckBox(win, wanted) {
  return findFirst(win, e => safe(() => e.role(), "") === "AXCheckBox" && labelOf(e) === wanted, 0, 7);
}
function findSaveAsField(win) {
  function walk(el, d) {
    if (d > 4) return null;
    const r = safe(() => el.role(), "");
    if (r === "AXTextField") {
      const v = safe(() => String(el.value()), "");
      if (/Output|aif|wav|mp3/i.test(v) || /Save As/i.test(labelOf(el))) return el;
    }
    if (r === "AXBrowser" || r === "AXOutline" || r === "AXTable") return null;
    const kids = safe(() => el.uiElements(), []);
    for (const k of kids) { const f = walk(k, d + 1); if (f) return f; }
    return null;
  }
  return walk(win, 0);
}
function dismissDialogs(prefer, maxSteps) {
  const log = [];
  for (let s = 0; s < (maxSteps || 5); s++) {
    let target = null;
    for (const w of safe(() => p.windows(), [])) {
      const sheets = safe(() => w.sheets(), []);
      if (sheets.length > 0) { target = sheets[0]; break; }
      if (safe(() => w.subrole(), "") === "AXDialog") { target = w; break; }
    }
    if (!target) break;
    let clicked = null;
    for (const want of prefer) {
      const b = findButton(target, want);
      if (b) { b.click(); clicked = want; delay(1.2); break; }
    }
    log.push({ title: safe(() => target.title(), ""), clicked });
    if (!clicked) break;
  }
  return log;
}

ensureFront();

// 1. Close any open project cleanly without saving
if (safe(() => p.windows().length, 0) > 0) {
  safe(() => clickMenu(["File", "Close Project"]), null);
  delay(1.0);
  dismissDialogs(["Don’t Save", "Don't Save", "Close", "OK"], 4);
  delay(0.8);
}

// 2. Open fresh empty project
clickMenu(["File", "New"]);
delay(1.8);
dismissDialogs(["Create", "Choose", "OK"], 4);
delay(1.5);

// 3. Import MIDI file via File -> Import -> MIDI File…
clickMenu(["File", "Import", "MIDI File…"]);
let impDlg = null;
for (let i = 0; i < 25; i++) {
  impDlg = safe(() => p.windows().find(w => safe(() => w.subrole(), "") === "AXDialog"), null);
  if (impDlg) break;
  delay(0.2);
}
if (!impDlg) throw new Error("Import MIDI dialog did not open");
ensureFront();
delay(0.2);
SE.keystroke("g", { using: ["command down", "shift down"] });
delay(0.8);
const impSheets = safe(() => impDlg.sheets(), []);
const goRoot = impSheets.length > 0 ? impSheets[0] : impDlg;
const goField = findFirst(goRoot, e => {
  const r = safe(() => e.role(), "");
  return r === "AXTextField" || r === "AXComboBox";
}, 0, 6);
if (!goField) throw new Error("Go To Folder field not found");
goField.focused = true;
goField.value = args.midiPath;
delay(0.3);
ensureFront();
SE.keyCode(36);
delay(1.0);
const impBtn = findButton(impDlg, "Import") || findButton(impDlg, "Open");
if (!impBtn) throw new Error("Import button not found");
impBtn.click();
delay(2.0);
const tempoLog = dismissDialogs(["Import Tempo", "Import", "OK"], 5);
delay(3.0);

// 4. Collect imported tracks
const mainW = p.windows()[0];
const tracksBefore = [];
function walkTracks(el, d, out) {
  if (d > 8) return;
  const r = safe(() => el.role(), "");
  const desc = safe(() => el.description(), "");
  if (r === "AXLayoutItem" && /^Track \\d+/i.test(desc)) { out.push(desc); return; }
  const kids = safe(() => el.uiElements(), []);
  if (kids.length < 60) for (const k of kids) walkTracks(k, d + 1, out);
}
walkTracks(mainW, 0, tracksBefore);

// 5. Optional genre drum-kit swap via Browser Search + Return
let drumSwap = null;
if (args.drumSearch) {
  const trk2 = findFirst(mainW, e => safe(() => e.role(), "") === "AXLayoutItem" && /^Track 2\\b/.test(safe(() => e.description(), "")), 0, 8);
  if (trk2) safe(() => trk2.actions.byName("AXPress").perform(), null);
  delay(0.4);
  const libBtn = findFirst(mainW, e => safe(() => e.role(), "") === "AXCheckBox" && safe(() => e.description(), "") === "Library", 0, 5);
  if (libBtn && String(libBtn.value()) === "0") { libBtn.click(); delay(1.0); }
  const br = safe(() => mainW.uiElements().find(e => safe(() => e.description(), "") === "Browser"), null);
  const sf = br ? findFirst(br, e => safe(() => e.role(), "") === "AXTextField" && /search/i.test(safe(() => e.description(), "")), 0, 8) : null;
  if (sf) {
    sf.focused = true;
    delay(0.2);
    sf.value = args.drumSearch;
    delay(0.2);
    ensureFront();
    SE.keyCode(36); // Return executes search
    delay(1.2);
    const tbl = findFirst(br, e => { const r = safe(() => e.role(), ""); return r === "AXTable" || r === "AXOutline"; }, 0, 9);
    const rows = tbl ? safe(() => tbl.rows(), []) : [];
    if (rows.length > 0) {
      safe(() => { rows[0].selected = true; }, null);
      delay(0.2);
      const cell = findFirst(rows[0], e => safe(() => e.role(), "") === "AXStaticText", 0, 6) || rows[0];
      drumSwap = safe(() => String(cell.value()), "row-0");
      safe(() => cell.actions.byName("AXPress").perform(), null);
      delay(0.3);
      ensureFront();
      SE.keyCode(36);
      delay(5.5); // Let Drum Machine Designer load all pads
    }
    sf.value = "";
    ensureFront();
    SE.keyCode(36);
    delay(0.3);
  }
  if (libBtn && String(libBtn.value()) === "1") { libBtn.click(); delay(0.6); }
}

const tracksAfter = [];
walkTracks(mainW, 0, tracksAfter);

// 6. Bounce Project or Section -> Uncompressed AIFF
clickMenu(["File", "Bounce", "Project or Section…"]);
let bdlg = null;
for (let i = 0; i < 25; i++) {
  bdlg = safe(() => p.windows().find(w => /Bounce/i.test(safe(() => w.title(), "")) && findButton(w, "OK") !== null), null);
  if (bdlg) break;
  delay(0.25);
}
if (!bdlg) throw new Error("Bounce settings dialog did not open; wins=" + JSON.stringify(safe(() => p.windows().map(w => w.title()), [])));

for (const [lbl, want] of [["Uncompressed", "1"], ["MP3", "0"], ["Add to Project", "0"]]) {
  const cb = findCheckBox(bdlg, lbl);
  if (cb && String(cb.value()) !== want) { cb.click(); delay(0.25); }
}
findButton(bdlg, "OK").click();
delay(1.0);

let sdlg = null;
for (let i = 0; i < 25; i++) {
  sdlg = safe(() => p.windows().find(w => findButton(w, "Bounce") !== null), null);
  if (sdlg) break;
  delay(0.25);
}
if (!sdlg) throw new Error("Save bounce dialog did not appear");

const nf = findSaveAsField(sdlg);
if (nf) {
  nf.focused = true;
  nf.value = args.bounceFileName;
  delay(0.3);
}
findButton(sdlg, "Bounce").click();
delay(1.0);
for (let i = 0; i < 5; i++) {
  const rep = safe(() => p.windows().find(w => findButton(w, "Replace") !== null), null);
  if (rep) { findButton(rep, "Replace").click(); delay(0.5); break; }
  delay(0.2);
}
for (let i = 0; i < 180; i++) {
  const busy = safe(() => p.windows().some(w => /Bounc/i.test(safe(() => w.title(), "")) || safe(() => w.subrole(), "") === "AXDialog"), false);
  if (!busy) break;
  delay(0.5);
}
delay(1.0);

// 7. Save Logic Pro project
safe(() => {
  const docs = app.documents();
  if (docs.length > 0) docs[0].save({ in: Path(args.projectPath) });
}, null);

return { tracksBefore, drumSwap, tracksAfter, tempoLog };
`;

function runJxa(args) {
  const script = `function run(argv) {
  const args = JSON.parse(argv[0]);
  const res = (function() { ${JXA_BODY} })();
  return JSON.stringify(res);
}`;
  const out = execFileSync("osascript", ["-l", "JavaScript", "-e", script, JSON.stringify(args)], {
    encoding: "utf8",
    timeout: 240_000,
  });
  return JSON.parse(out.trim() || "null");
}

function main() {
  mkdirSync(OUT_BOUNCES, { recursive: true });
  const requested = process.argv.slice(2);
  const targets = requested.length
    ? ALL_TRACKS.filter((t) => requested.includes(t.stem))
    : ALL_TRACKS;
  if (targets.length === 0) {
    console.error("No matching track stems. Available:", ALL_TRACKS.map((t) => t.stem).join(", "));
    process.exit(1);
  }
  for (const t of targets) {
    const midiPath = resolve(MIDI_DIR, `${t.stem}.mid`);
    if (!existsSync(midiPath)) {
      console.error(`Missing MIDI: ${midiPath}`);
      process.exit(1);
    }
    const bounceFileName = `seicento_${t.stem}.aif`;
    const srcBounce = join(LOGIC_BOUNCES, bounceFileName);
    const dstBounce = join(OUT_BOUNCES, `${t.stem}.aif`);
    const projectPath = join(OUT_ROOT, `${t.project}.logicx`);
    if (existsSync(srcBounce)) rmSync(srcBounce, { force: true });
    console.log(`\n=== Logic Pro: ${t.project} (${t.stem}) ===`);
    const res = runJxa({ midiPath, bounceFileName, projectPath, drumSearch: t.drumSearch });
    console.log(JSON.stringify(res, null, 2));
    // Logic may save as .aif or .aiff
    const actual = existsSync(srcBounce)
      ? srcBounce
      : existsSync(srcBounce + "f")
        ? srcBounce + "f"
        : null;
    if (!actual) {
      throw new Error(`Expected bounce file not found in ${LOGIC_BOUNCES}: ${bounceFileName}`);
    }
    copyFileSync(actual, dstBounce);
    console.log(`Copied bounce -> ${dstBounce}`);
  }
}

main();
