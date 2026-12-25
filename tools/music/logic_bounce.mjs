#!/usr/bin/env node
/**
 * Automates Apple Logic Pro Creator Studio 13.0 (com.apple.mobilelogic) to produce & bounce
 * all 20 Seicento 900 Cup soundtrack tracks (5 per genre) using Logic's full studio feature set:
 *   - Type-1 MIDI import with exact tempo map
 *   - Per-track real Logic Studio Library patches (Drum Kit Designer, Drum Machine Designer,
 *     Studio Bass, Studio Horns, Studio Strings, Hard Rock / Amp Designer guitars, Alchemy /
 *     Retro Synth, Vintage Electric Piano, Vintage B3 Organ) — patched in reverse order (7 -> 2)
 *     so DMD Track Stacks never shift track indices!
 *   - Optional extra AU/Logic FX insertion via Mix -> Search and Add Plug-in… (ChromaGlow, etc.)
 *   - Aligned Audio Layer import at Bar 1 Beat 1 (Logic Stem-Split Polish rap vocal cuts for all
 *     5 Hip-Hop tracks + Logic Vocal studio patches; Apple Loops Transition FX risers/impacts
 *     for all 5 EDM tracks)
 *   - Logic Pro Mastering Assistant analysis on Stereo Out (Mix -> Mastering Assistant…)
 *   - Lossless 48 kHz AIFF bounce + .logicx project archive
 *
 * Usage:
 *   node tools/music/logic_bounce.mjs [track_stem ...]
 */
import { execFileSync, spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, rmSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const MIDI_DIR = join(HERE, "midi");
const LOGIC_BOUNCES = join(homedir(), "Music", "Logic", "Bounces");
const OUT_ROOT = join(homedir(), "Music", "Logic", "Seicento Soundtrack");
const OUT_BOUNCES = join(OUT_ROOT, "Bounces");
const AUDIO_LAYERS = join(OUT_ROOT, "AudioLayers");
const BUNDLE_ID = process.env.LOGIC_BUNDLE_ID ?? "com.apple.mobilelogic";

// Track numbering after File -> New (Track 1 = empty Inst 1) + File -> Import -> MIDI File:
//   Track 2 = MIDI Track 0 (Drums)
//   Track 3 = MIDI Track 1 (Bass / Rhythm L / 808)
//   Track 4 = MIDI Track 2 (Chords / Rhythm R / Keys)
//   Track 5 = MIDI Track 3 (Lead / Brass)
//   Track 6 = MIDI Track 4 (Arp / Bass / Synth)
//   Track 7 = MIDI Track 5 (Pad / Synth / Organ / Strings)
export const ALL_TRACKS = [
  // ===================== EDM (5) =====================
  {
    stem: "edm_neon_apex",
    project: "Neon Apex (EDM)",
    patches: [
      { track: 7, search: "Bright Majestic Waves", wait: 2.2 },
      { track: 6, search: "Neon Drive", wait: 2.2 },
      { track: 5, search: "Anthemic Lead", wait: 2.2 },
      { track: 4, search: "Classic Rave Chord", wait: 2.2 },
      { track: 3, search: "Big Stadium Bass", wait: 2.2 },
      { track: 2, search: "Festival Drop", wait: 4.5 },
    ],
    audioLayer: "edm_neon_apex_layer.wav",
    audioPatch: "",
    mastering: true,
  },
  {
    stem: "edm_nitro_velvet",
    project: "Nitro Velvet (EDM)",
    patches: [
      { track: 7, search: "Airy Vocal Shimmer", wait: 2.2 },
      { track: 6, search: "Midnight Drive", wait: 2.2 },
      { track: 5, search: "Arena Sidechain Lead", wait: 2.2 },
      { track: 4, search: "Chicago Chords", wait: 2.2 },
      { track: 3, search: "Classic Slap House Bass", wait: 2.2 },
      { track: 2, search: "Hard Bass House", wait: 4.5 },
    ],
    audioLayer: "edm_nitro_velvet_layer.wav",
    audioPatch: "",
    mastering: true,
  },
  {
    stem: "edm_autobahn_pulse",
    project: "Autobahn Pulse (EDM)",
    patches: [
      { track: 7, search: "Crimson Horizon Synth Pad", wait: 2.2 },
      { track: 6, search: "Bleep City", wait: 2.2 },
      { track: 5, search: "Anthemic Sync Lead", wait: 2.2 },
      { track: 4, search: "Dark Chords", wait: 2.2 },
      { track: 3, search: "Acid Etched Bass", wait: 2.2 },
      { track: 2, search: "Ibiza Tech", wait: 4.5 },
    ],
    audioLayer: "edm_autobahn_pulse_layer.wav",
    audioPatch: "",
    mastering: true,
  },
  {
    stem: "edm_solar_drift",
    project: "Solar Drift (EDM)",
    patches: [
      { track: 7, search: "Crystal Sun", wait: 2.2 },
      { track: 6, search: "Electric Plink Pluck", wait: 2.2 },
      { track: 5, search: "Dopamine Lead", wait: 2.2 },
      { track: 4, search: "Detroit Chords", wait: 2.2 },
      { track: 3, search: "Big Wide Reese", wait: 2.2 },
      { track: 2, search: "Hyper Drop", wait: 4.5 },
    ],
    audioLayer: "edm_solar_drift_layer.wav",
    audioPatch: "",
    mastering: true,
  },
  {
    stem: "edm_hyper_slipstream",
    project: "Hyper Slipstream (EDM)",
    patches: [
      { track: 7, search: "Above The Clouds", wait: 2.2 },
      { track: 6, search: "Cosmic Arp Cycles", wait: 2.2 },
      { track: 5, search: "Event Horizon Lead", wait: 2.2 },
      { track: 4, search: "Classic Rave Chord", wait: 2.2 },
      { track: 3, search: "Filthy Drop Bass", wait: 2.2 },
      { track: 2, search: "Modular Drop", wait: 4.5 },
    ],
    audioLayer: "edm_hyper_slipstream_layer.wav",
    audioPatch: "",
    mastering: true,
  },

  // ===================== NU-METAL (5) =====================
  {
    stem: "numetal_redline_static",
    project: "Redline Static (Nu-Metal)",
    patches: [
      { track: 7, search: "Cinematic Suspense", wait: 2.2 },
      { track: 6, search: "Hard Rock", wait: 2.5 },
      { track: 5, search: "Rock Growl", wait: 2.5 },
      { track: 4, search: "Hard Rock", wait: 2.5, plugins: ["ChromaGlow"] },
      { track: 3, search: "Hard Rock", wait: 2.5, plugins: ["Overdrive"] },
      { track: 2, search: "Heavy", wait: 4.0 },
    ],
    audioLayer: "",
    audioPatch: "",
    mastering: true,
  },
  {
    stem: "numetal_iron_pistons",
    project: "Iron Pistons (Nu-Metal)",
    patches: [
      { track: 7, search: "Anxious Strings", wait: 2.2 },
      { track: 6, search: "Hard Rock", wait: 2.5 },
      { track: 5, search: "Fuzzy", wait: 2.5 },
      { track: 4, search: "Hard Rock", wait: 2.5, plugins: ["Overdrive"] },
      { track: 3, search: "Hard Rock", wait: 2.5, plugins: ["ChromaGlow"] },
      { track: 2, search: "Smash", wait: 4.0 },
    ],
    audioLayer: "",
    audioPatch: "",
    mastering: true,
  },
  {
    stem: "numetal_shattered_glass",
    project: "Shattered Glass (Nu-Metal)",
    patches: [
      { track: 7, search: "Bloomsbury", wait: 2.5 },
      { track: 6, search: "Hard Rock", wait: 2.5 },
      { track: 5, search: "Wide Rock", wait: 2.5 },
      { track: 4, search: "Hard Rock", wait: 2.5, plugins: ["ChromaGlow"] },
      { track: 3, search: "Hard Rock", wait: 2.5, plugins: ["Overdrive"] },
      { track: 2, search: "Brooklyn", wait: 4.0 },
    ],
    audioLayer: "",
    audioPatch: "",
    mastering: true,
  },
  {
    stem: "numetal_black_exhaust",
    project: "Black Exhaust (Nu-Metal)",
    patches: [
      { track: 7, search: "Atmospheric Noise Pad", wait: 2.2 },
      { track: 6, search: "Hard Rock", wait: 2.5 },
      { track: 5, search: "Retro Crunch", wait: 2.5 },
      { track: 4, search: "Hard Rock", wait: 2.5, plugins: ["Overdrive"] },
      { track: 3, search: "Hard Rock", wait: 2.5, plugins: ["ChromaGlow"] },
      { track: 2, search: "Heavy", wait: 4.0 },
    ],
    audioLayer: "",
    audioPatch: "",
    mastering: true,
  },
  {
    stem: "numetal_zero_traction",
    project: "Zero Traction (Nu-Metal)",
    patches: [
      { track: 7, search: "Dark Lo-Fi Piano", wait: 2.2 },
      { track: 6, search: "Hard Rock", wait: 2.5 },
      { track: 5, search: "Punchy Bottom", wait: 2.5 },
      { track: 4, search: "Hard Rock", wait: 2.5, plugins: ["ChromaGlow"] },
      { track: 3, search: "Hard Rock", wait: 2.5, plugins: ["Overdrive"] },
      { track: 2, search: "East Bay", wait: 4.0 },
    ],
    audioLayer: "",
    audioPatch: "",
    mastering: true,
  },

  // ===================== HARD ROCK (5) =====================
  {
    stem: "hardrock_tarmac_overdrive",
    project: "Tarmac Overdrive (Hard Rock)",
    patches: [
      { track: 7, search: "Classic Rock Organ", wait: 2.2 },
      { track: 6, search: "Rock Legend", wait: 2.5 },
      { track: 5, search: "Hard Rock", wait: 2.5, plugins: ["ChromaGlow"] },
      { track: 4, search: "Hard Rock", wait: 2.5 },
      { track: 3, search: "Hard Rock", wait: 2.5 },
      { track: 2, search: "Retro Rock", wait: 4.0 },
    ],
    audioLayer: "",
    audioPatch: "",
    mastering: true,
  },
  {
    stem: "hardrock_pistons_and_chrome",
    project: "Pistons and Chrome (Hard Rock)",
    patches: [
      { track: 7, search: "Soul Organ", wait: 2.2 },
      { track: 6, search: "Wide Rock", wait: 2.5 },
      { track: 5, search: "Hard Rock", wait: 2.5, plugins: ["ChromaGlow"] },
      { track: 4, search: "Hard Rock", wait: 2.5 },
      { track: 3, search: "Hard Rock", wait: 2.5 },
      { track: 2, search: "Detroit Garage", wait: 4.0 },
    ],
    audioLayer: "",
    audioPatch: "",
    mastering: true,
  },
  {
    stem: "hardrock_midnight_highway",
    project: "Midnight Highway (Hard Rock)",
    patches: [
      { track: 7, search: "Hard Rock Organ", wait: 2.2 },
      { track: 6, search: "Rock Growl", wait: 2.5 },
      { track: 5, search: "Hard Rock", wait: 2.5, plugins: ["ChromaGlow"] },
      { track: 4, search: "Hard Rock", wait: 2.5 },
      { track: 3, search: "Hard Rock", wait: 2.5 },
      { track: 2, search: "SoCal", wait: 4.0 },
    ],
    audioLayer: "",
    audioPatch: "",
    mastering: true,
  },
  {
    stem: "hardrock_red_clay_fury",
    project: "Red Clay Fury (Hard Rock)",
    patches: [
      { track: 7, search: "Heavy Metal Organ", wait: 2.2 },
      { track: 6, search: "Retro Crunch", wait: 2.5 },
      { track: 5, search: "Hard Rock", wait: 2.5, plugins: ["ChromaGlow"] },
      { track: 4, search: "Hard Rock", wait: 2.5 },
      { track: 3, search: "Hard Rock", wait: 2.5 },
      { track: 2, search: "Smash", wait: 4.0 },
    ],
    audioLayer: "",
    audioPatch: "",
    mastering: true,
  },
  {
    stem: "hardrock_full_throttle_anthem",
    project: "Full Throttle Anthem (Hard Rock)",
    patches: [
      { track: 7, search: "Tonewheel Organ", wait: 2.2 },
      { track: 6, search: "Rock Legend", wait: 2.5 },
      { track: 5, search: "Hard Rock", wait: 2.5, plugins: ["ChromaGlow"] },
      { track: 4, search: "Hard Rock", wait: 2.5 },
      { track: 3, search: "Hard Rock", wait: 2.5 },
      { track: 2, search: "Brooklyn", wait: 4.0 },
    ],
    audioLayer: "",
    audioPatch: "",
    mastering: true,
  },

  // ===================== HIP-HOP (5 — STEM-SPLIT POLISH RAP VOCALS) =====================
  {
    stem: "hiphop_brzeszcze_midnight",
    project: "Brzeszcze Midnight (Hip-Hop)",
    patches: [
      { track: 7, search: "Bloomsbury", wait: 2.5 },
      { track: 6, search: "70s Analog Lead", wait: 2.2 },
      { track: 5, search: "Memphis Blast", wait: 2.5 },
      { track: 4, search: "Classic Suitcase Mk IV", wait: 2.2 },
      { track: 3, search: "808 Bass", wait: 2.2 },
      { track: 2, search: "Mixed Boom Bap", wait: 4.5 },
    ],
    audioLayer: "hiphop_brzeszcze_midnight_layer.wav",
    audioPatch: "Mix Vocals",
    mastering: true,
  },
  {
    stem: "hiphop_nitro_asphalt",
    project: "Nitro Asphalt (Hip-Hop)",
    patches: [
      { track: 7, search: "Kensington", wait: 2.5 },
      { track: 6, search: "Dark Edge Lead", wait: 2.2 },
      { track: 5, search: "Sugar Hill", wait: 2.5 },
      { track: 4, search: "Dark Lo-Fi Piano", wait: 2.2 },
      { track: 3, search: "Destroyed 808 Bass", wait: 2.2 },
      { track: 2, search: "Blowing Speakers", wait: 4.5 },
    ],
    audioLayer: "hiphop_nitro_asphalt_layer.wav",
    audioPatch: "Modern Air",
    mastering: true,
  },
  {
    stem: "hiphop_silesia_drill",
    project: "Silesia Drill (Hip-Hop)",
    patches: [
      { track: 7, search: "King's Cross", wait: 2.5 },
      { track: 6, search: "Glass Reflection Lead", wait: 2.2 },
      { track: 5, search: "Hell's Kitchen", wait: 2.5 },
      { track: 4, search: "Dark Lo-Fi Piano", wait: 2.2 },
      { track: 3, search: "Chrome 808 Bass", wait: 2.2 },
      { track: 2, search: "Brixton Bando", wait: 4.5 },
    ],
    audioLayer: "hiphop_silesia_drill_layer.wav",
    audioPatch: "Warm Vocal",
    mastering: true,
  },
  {
    stem: "hiphop_kopalnia_bars",
    project: "Kopalnia Bars (Hip-Hop)",
    patches: [
      { track: 7, search: "Eden Park", wait: 2.5 },
      { track: 6, search: "70s Analog Lead", wait: 2.2 },
      { track: 5, search: "Funkhouse", wait: 2.5 },
      { track: 4, search: "Wide Suitcase", wait: 2.2 },
      { track: 3, search: "808 Mutation Bass", wait: 2.2 },
      { track: 2, search: "Mixed Boom Bap", wait: 4.5 },
    ],
    audioLayer: "hiphop_kopalnia_bars_layer.wav",
    audioPatch: "Classic Vocal",
    mastering: true,
  },
  {
    stem: "hiphop_latarnie_drift",
    project: "Latarnie Drift (Hip-Hop)",
    patches: [
      { track: 7, search: "Bloomsbury", wait: 2.5 },
      { track: 6, search: "Ambient Lead", wait: 2.2 },
      { track: 5, search: "Memphis Blast", wait: 2.5 },
      { track: 4, search: "Worn Tape Piano", wait: 2.2 },
      { track: 3, search: "Bally 808 Bass", wait: 2.2 },
      { track: 2, search: "Dusty Fingers", wait: 4.5 },
    ],
    audioLayer: "hiphop_latarnie_drift_layer.wav",
    audioPatch: "Ducked Delay Vocal",
    mastering: true,
  },
];

const JXA_BODY = `
ObjC.import("CoreGraphics");
const BUNDLE_ID = ${JSON.stringify(BUNDLE_ID)};
const SE = Application("System Events");
const app = Application(BUNDLE_ID);
app.activate();
const p = SE.processes.whose({ bundleIdentifier: BUNDLE_ID })[0];

function ensureFront() {
  for (let i = 0; i < 8 && !safe(() => p.frontmost(), false); i++) {
    safe(() => app.activate(), null);
    safe(() => { p.frontmost = true; }, null);
    delay(0.15);
  }
}
function safe(fn, fb) { try { return fn(); } catch (e) { return fb; } }
function labelOf(e) { return safe(() => e.title() || e.name() || e.description() || "", ""); }
function clickXY(x, y) {
  ensureFront();
  const pt = $.CGPointMake(x, y);
  $.CGEventPost($.kCGHIDEventTap, $.CGEventCreateMouseEvent(null, $.kCGEventLeftMouseDown, pt, $.kCGMouseButtonLeft));
  delay(0.05);
  $.CGEventPost($.kCGHIDEventTap, $.CGEventCreateMouseEvent(null, $.kCGEventLeftMouseUp, pt, $.kCGMouseButtonLeft));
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
    for (const k of safe(() => el.uiElements(), [])) { const f = walk(k, d + 1); if (f) return f; }
    return null;
  }
  return walk(win, 0);
}
function findFirst(el, pred, d, maxD) {
  if (d > (maxD || 7)) return null;
  if (pred(el)) return el;
  const r = safe(() => el.role(), "");
  if (r === "AXTable" || r === "AXOutline") return null;
  const kids = safe(() => el.uiElements(), []);
  if (kids.length > 80) return null;
  for (const k of kids) { const f = findFirst(k, pred, d + 1, maxD); if (f) return f; }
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
    for (const k of safe(() => el.uiElements(), [])) { const f = walk(k, d + 1); if (f) return f; }
    return null;
  }
  return walk(win, 0);
}
function dismissDialogs(prefer, maxSteps) {
  const log = [];
  const norm = (s) => String(s || "").replace(/[\u2018\u2019]/g, "'");
  const wantNorm = prefer.map(norm);
  for (let s = 0; s < (maxSteps || 5); s++) {
    const targets = [];
    for (const w of safe(() => p.windows(), [])) {
      if (safe(() => w.subrole(), "") === "AXDialog") targets.push(w);
      for (const sh of safe(() => w.sheets(), [])) targets.push(sh);
    }
    if (targets.length === 0) break;
    let clicked = null;
    let hitTitle = "";
    for (const target of targets) {
      for (let i = 0; i < prefer.length; i++) {
        const b = findButton(target, prefer[i]) || findButton(target, wantNorm[i]);
        if (b) { b.click(); clicked = prefer[i]; hitTitle = safe(() => target.title(), ""); delay(0.9); break; }
      }
      if (clicked) break;
    }
    log.push({ title: hitTitle, clicked });
    if (!clicked) break;
  }
  return log;
}
function openGoToFile(impDlg, filePath) {
  let goField = null;
  for (let attempt = 0; attempt < 3 && !goField; attempt++) {
    ensureFront();
    delay(0.3);
    SE.keystroke("g", { using: ["command down", "shift down"] });
    delay(0.85);
    const candidates = [].concat(safe(() => impDlg.sheets(), []), safe(() => p.windows().filter(w => /Go to/i.test(safe(() => w.title(), ""))), []), [impDlg]);
    for (const root of candidates) {
      goField = findFirst(root, e => {
        const r = safe(() => e.role(), "");
        return r === "AXTextField" || r === "AXComboBox";
      }, 0, 7);
      if (goField) break;
    }
  }
  if (!goField) throw new Error("Go To Folder field not found");
  goField.focused = true;
  goField.value = filePath;
  delay(0.35);
  ensureFront();
  SE.keyCode(36);
  delay(1.0);
}
function getControlBar(mainW) {
  return safe(() => mainW.uiElements().find(e => safe(() => e.role(), "") === "AXToolbar"), null) || mainW.uiElements()[0];
}
function getTracksHeader(mainW) {
  const grp = safe(() => mainW.uiElements().find(e => safe(() => e.role(), "") === "AXGroup" && safe(() => e.description(), "") === "group"), null);
  if (!grp) return null;
  return findFirst(grp, e => safe(() => e.description(), "") === "Tracks header", 0, 6);
}
function selectTrackItem(trk) {
  const pos = safe(() => trk.position(), null);
  const sz = safe(() => trk.size(), null);
  if (!pos || !sz) return false;
  // Click on track icon region (x+40, y+24) which is clear of Mute/Solo/Record/Input/Volume/Name
  clickXY(pos[0] + 40, pos[1] + Math.min(24, sz[1] / 2));
  delay(0.35);
  return safe(() => Boolean(trk.selected()), false);
}
function setLibraryOpen(mainW, wantOpen) {
  const cb = getControlBar(mainW);
  const libBtn = cb ? findFirst(cb, e => safe(() => e.role(), "") === "AXCheckBox" && safe(() => e.description(), "") === "Library", 0, 4) : null;
  if (libBtn && String(safe(() => libBtn.value(), "")) !== (wantOpen ? "1" : "0")) {
    libBtn.click();
    delay(wantOpen ? 0.9 : 0.4);
  }
}
function getBrowserParts(mainW) {
  const br = safe(() => mainW.uiElements().find(e => safe(() => e.description(), "") === "Browser"), null);
  if (!br) return null;
  const sf = findFirst(br, e => safe(() => e.role(), "") === "AXTextField" && /search/i.test(safe(() => e.description(), "")), 0, 6);
  const innerSplit = findFirst(br, e => safe(() => e.role(), "") === "AXSplitGroup" && safe(() => e.uiElements().length, 0) === 3, 0, 6);
  const rightPane = innerSplit ? safe(() => innerSplit.uiElements()[2], null) : null;
  return { br, sf, rightPane };
}
function clearBrowserFilters(rightPane) {
  if (!rightPane) return;
  const kids = safe(() => rightPane.uiElements(), []);
  // When search pills are active, rightPane has [pillsScrollArea, clearButton, tableScrollArea, bottomGroup]
  if (kids.length >= 4 && safe(() => kids[1].role(), "") === "AXButton") {
    const cp = safe(() => kids[1].position(), null);
    const cs = safe(() => kids[1].size(), null);
    if (cp && cs) {
      clickXY(cp[0] + cs[0] / 2, cp[1] + cs[1] / 2);
      delay(0.35);
    }
  }
}
function findStaticTextIn(el, d) {
  if (d > 4) return "";
  if (safe(() => el.role(), "") === "AXStaticText") return safe(() => String(el.value()), "").trim();
  for (const k of safe(() => el.uiElements(), [])) {
    const t = findStaticTextIn(k, d + 1);
    if (t) return t;
  }
  return "";
}
function closeWin(w) {
  const closeB = safe(() => w.buttons().find(b => safe(() => b.subrole(), "") === "AXCloseButton" || /^close/i.test(safe(() => b.description(), ""))), null);
  if (closeB) { closeB.click(); delay(0.35); return true; }
  return false;
}
function closeSoundLibrary() {
  let closed = false;
  for (const w of safe(() => p.windows(), [])) {
    const t = safe(() => w.title(), "");
    if (/Sound Library/i.test(t)) {
      if (closeWin(w)) closed = true;
    }
  }
  return closed;
}
function closeFloatingWindows() {
  for (const w of safe(() => p.windows(), [])) {
    const t = safe(() => w.title(), "");
    if (/Tracks/i.test(t) || /Choose a Project/i.test(t)) continue;
    if (/Sound Library|Stereo Out|Master|ChromaGlow|Overdrive/i.test(t) || safe(() => w.subrole(), "") !== "AXStandardWindow") {
      closeWin(w);
    }
  }
}
function tryClickPatchXY(x, y, waitSec) {
  clickXY(x, y);
  delay(0.8);
  if (closeSoundLibrary()) {
    return false; // Uninstalled Producer Pack opened Sound Library
  }
  delay(Math.max(0.2, (waitSec || 2.5) - 0.8));
  if (closeSoundLibrary()) {
    return false;
  }
  return true;
}
function loadPatchInLibrary(mainW, searchText, waitSec) {
  closeSoundLibrary();
  setLibraryOpen(mainW, true);
  const parts = getBrowserParts(mainW);
  if (!parts || !parts.sf || !parts.rightPane) return null;
  const { sf, rightPane } = parts;
  clearBrowserFilters(rightPane);

  // Focus search box (verify focus so keystrokes never leak as Solo 'S' / Mute 'M' shortcuts!)
  const sp = safe(() => sf.position(), null);
  const ss = safe(() => sf.size(), null);
  if (!sp || !ss) return null;
  for (let a = 0; a < 3; a++) {
    clickXY(sp[0] + Math.min(100, ss[0] / 2), sp[1] + ss[1] / 2);
    delay(0.18);
    if (safe(() => sf.focused(), false)) break;
    safe(() => { sf.focused = true; }, null);
    delay(0.15);
  }
  if (!safe(() => sf.focused(), false)) return null;
  SE.keystroke("a", { using: ["command down"] });
  delay(0.08);
  SE.keyCode(51); // Delete
  delay(0.1);
  SE.keystroke(searchText);
  delay(0.45);
  SE.keyCode(125); // Down arrow -> Name Contains "<searchText>"
  delay(0.18);
  SE.keyCode(36); // Return
  delay(0.75);

  // Check count label before inspecting rows to avoid slow AX queries on huge tables
  const rpKids = safe(() => rightPane.uiElements(), []);
  const botGroup = rpKids.length ? rpKids[rpKids.length - 1] : null;
  const countLabel = botGroup ? findStaticTextIn(botGroup, 0) : "";
  const mCount = countLabel.match(/([\\d.,]+)\\s+Item/i);
  const itemCount = mCount ? parseInt(mCount[1].replace(/[.,]/g, ""), 10) : 999;

  const tblScroll = rpKids.find(e => safe(() => e.role(), "") === "AXScrollArea" && safe(() => e.uiElements()[0].role(), "") === "AXTable");
  const tbl = tblScroll ? safe(() => tblScroll.uiElements()[0], null) : null;
  let loaded = null;
  if (tbl && itemCount > 0) {
    if (itemCount <= 120) {
      const rows = safe(() => tbl.rows(), []);
      const lowWant = searchText.toLowerCase();
      const candidates = [];
      for (let i = 0; i < Math.min(rows.length, 15); i++) {
        const r = rows[i];
        const rsz = safe(() => r.size(), null);
        const rpos = safe(() => r.position(), null);
        if (!rsz || rsz[1] <= 0 || !rpos) continue;
        const val = findStaticTextIn(r, 0) || ("row-" + i);
        candidates.push({ val, pos: rpos, sz: rsz, exact: val.toLowerCase() === lowWant });
      }
      candidates.sort((a, b) => (b.exact ? 1 : 0) - (a.exact ? 1 : 0));
      for (const c of candidates.slice(0, 6)) {
        if (tryClickPatchXY(c.pos[0] + 100, c.pos[1] + c.sz[1] / 2, waitSec)) {
          loaded = c.val;
          break;
        }
      }
    } else {
      const tp = safe(() => tbl.position(), null);
      if (tp) {
        for (let r = 0; r < 5; r++) {
          if (tryClickPatchXY(tp[0] + 100, tp[1] + 12 + r * 24, waitSec)) {
            loaded = "top-row-" + r + "(" + itemCount + ")";
            break;
          }
        }
      }
    }
  }
  // Fallback to Logic Pro 13.0 semantic search if Name Contains had 0 installed matches
  if (!loaded && tbl) {
    clearBrowserFilters(rightPane);
    for (let a = 0; a < 3; a++) {
      clickXY(sp[0] + Math.min(100, ss[0] / 2), sp[1] + ss[1] / 2);
      delay(0.15);
      if (safe(() => sf.focused(), false)) break;
      safe(() => { sf.focused = true; }, null);
      delay(0.15);
    }
    if (!safe(() => sf.focused(), false)) { clearBrowserFilters(rightPane); return null; }
    SE.keystroke("a", { using: ["command down"] });
    delay(0.08);
    SE.keyCode(51);
    delay(0.1);
    SE.keystroke(searchText);
    delay(0.45);
    SE.keyCode(36); // Return -> Semantic "Sounds like"
    delay(0.75);
    const tp = safe(() => tbl.position(), null);
    if (tp) {
      for (let r = 0; r < 6; r++) {
        if (tryClickPatchXY(tp[0] + 100, tp[1] + 12 + r * 24, waitSec)) {
          loaded = "semantic:" + searchText + "#r" + r;
          break;
        }
      }
    }
  }
  clearBrowserFilters(rightPane);
  return loaded;
}
function addPluginToSelectedTrack(pluginName) {
  try {
    clickMenu(["Mix", "Search and Add Plug-in…"]);
    delay(0.6);
    SE.keystroke(pluginName);
    delay(0.5);
    SE.keyCode(36);
    delay(1.0);
    // Close newly opened plugin floating window if one popped up
    closeFloatingWindows();
    return true;
  } catch (e) {
    return false;
  }
}

ensureFront();
closeFloatingWindows();

// 1. Close any open project cleanly without saving
dismissDialogs(["Don’t Save", "Don't Save", "Delete", "Close", "OK"], 4);
if (safe(() => p.windows().some(w => /Tracks/i.test(safe(() => w.title(), ""))), false)) {
  safe(() => clickMenu(["File", "Close Project"]), null);
  for (let i = 0; i < 16; i++) {
    delay(0.35);
    dismissDialogs(["Don’t Save", "Don't Save", "Delete", "Close", "OK"], 3);
    const stillOpen = safe(() => p.windows().some(w => /Tracks/i.test(safe(() => w.title(), "")) || safe(() => w.subrole(), "") === "AXDialog"), false);
    if (!stillOpen) break;
  }
  delay(0.5);
}

// 2. Open fresh empty project and wait until its Tracks window is ready
clickMenu(["File", "New"]);
for (let i = 0; i < 30; i++) {
  if (safe(() => p.windows().some(w => /Tracks/i.test(safe(() => w.title(), "")) || safe(() => w.subrole(), "") === "AXDialog"), false)) break;
  delay(0.25);
}
delay(1.2);
dismissDialogs(["Create", "Choose", "OK"], 5);
for (let i = 0; i < 20; i++) {
  if (safe(() => p.windows().some(w => /Tracks/i.test(safe(() => w.title(), ""))), false)) break;
  dismissDialogs(["Create", "Choose", "OK"], 2);
  delay(0.3);
}
delay(1.0);

// 3. Import MIDI file with Tempo
clickMenu(["File", "Import", "MIDI File…"]);
let impDlg = null;
for (let i = 0; i < 25; i++) {
  impDlg = safe(() => p.windows().find(w => findButton(w, "Import") !== null || findButton(w, "Open") !== null), null);
  if (impDlg) break;
  delay(0.25);
}
if (!impDlg) throw new Error("Import MIDI dialog did not open; wins=" + JSON.stringify(safe(() => p.windows().map(w => w.title()), [])));
openGoToFile(impDlg, args.midiPath);
const impBtn = findButton(impDlg, "Import") || findButton(impDlg, "Open");
if (!impBtn) throw new Error("Import button not found");
impBtn.click();
delay(2.0);
const tempoLog = dismissDialogs(["Import Tempo", "Import", "OK"], 5);
delay(2.0);

const mainW = safe(() => p.windows().find(w => /Tracks/i.test(safe(() => w.title(), ""))), null) || p.windows()[0];

// 4. Patch every MIDI track with real Logic Pro Studio patches (reverse order 7 -> 2 so DMD stacks never shift indices!)
const patchLog = [];
let hdr = getTracksHeader(mainW);
const initialTracks = hdr ? safe(() => hdr.uiElements(), []) : [];
// Imported 6 MIDI tracks are the last 6 tracks (so Track 2..7 map cleanly regardless of starter track count)
const midiBaseIdx = Math.max(0, initialTracks.length - 6);
for (const spec of args.patches) {
  hdr = getTracksHeader(mainW);
  const trks = hdr ? safe(() => hdr.uiElements(), []) : [];
  const idx = midiBaseIdx + (spec.track - 2);
  const trk = (idx >= 0 && idx < trks.length) ? trks[idx] : null;
  if (trk) {
    const before = safe(() => trk.description(), "");
    const selOk = selectTrackItem(trk);
    const loaded = loadPatchInLibrary(mainW, spec.search, spec.wait);
    const plugs = [];
    if (spec.plugins && spec.plugins.length) {
      setLibraryOpen(mainW, false);
      for (const pl of spec.plugins) {
        plugs.push({ pl, ok: addPluginToSelectedTrack(pl) });
      }
    }
    const afterHdr = getTracksHeader(mainW);
    const afterTrk = afterHdr ? safe(() => afterHdr.uiElements()[idx], null) : null;
    const after = afterTrk ? safe(() => afterTrk.description(), "") : "";
    patchLog.push({ track: spec.track, idx, selOk, want: spec.search, loaded, before, after, plugs });
  } else {
    patchLog.push({ track: spec.track, idx, want: spec.search, error: "track-not-found" });
  }
}
setLibraryOpen(mainW, false);

// 5. Optional Audio Layer import at Bar 1 Beat 1 (Stem-Split Rap Vocals or EDM Apple Loops FX)
let audioLog = null;
if (args.audioLayerPath) {
  // Select the last track first so New Audio Track appends cleanly at the bottom
  hdr = getTracksHeader(mainW);
  const trksNow = hdr ? safe(() => hdr.uiElements(), []) : [];
  if (trksNow.length > 0) selectTrackItem(trksNow[trksNow.length - 1]);
  clickMenu(["Track", "New Audio Track"]);
  delay(0.8);
  // Ensure playhead is strictly at Bar 1 Beat 1 (Return key in Logic Pro)
  ensureFront();
  SE.keyCode(36);
  delay(0.3);
  clickMenu(["File", "Import", "Audio File…"]);
  let aDlg = null;
  for (let i = 0; i < 25; i++) {
    aDlg = safe(() => p.windows().find(w => /Open|Import/i.test(safe(() => w.title(), "")) || findButton(w, "Open") !== null), null);
    if (aDlg) break;
    delay(0.2);
  }
  if (!aDlg) throw new Error("Import Audio File dialog did not open for audio layer");
  openGoToFile(aDlg, args.audioLayerPath);
  const aBtn = findButton(aDlg, "Open") || findButton(aDlg, "Import");
  if (!aBtn) throw new Error("Open button not found for audio layer");
  aBtn.click();
  delay(2.0);
  dismissDialogs(["Don’t Import", "Don't Import", "OK", "Continue"], 4);
  delay(1.0);
  let vocalPatchLoaded = null;
  if (args.audioPatch) {
    vocalPatchLoaded = loadPatchInLibrary(mainW, args.audioPatch, 2.2);
    setLibraryOpen(mainW, false);
  }
  audioLog = { imported: args.audioLayerPath, vocalPatchLoaded };
}

// 5b. Guard against any accidental Solo or Mute before Mastering & Bounce!
const unmuteLog = [];
{
  const cb = getControlBar(mainW);
  if (cb) {
    const soloGlobal = findFirst(cb, e => safe(() => e.role(), "") === "AXCheckBox" && /Solo/i.test(safe(() => e.description(), "")), 0, 4);
    if (soloGlobal && String(safe(() => soloGlobal.value(), "0")) === "1") {
      soloGlobal.click();
      unmuteLog.push("controlbar-solo");
      delay(0.2);
    }
  }
  const hdrChk = getTracksHeader(mainW);
  if (hdrChk) {
    for (const tr of safe(() => hdrChk.uiElements(), [])) {
      const tdesc = safe(() => tr.description(), "");
      for (const k of safe(() => tr.uiElements(), [])) {
        const kd = safe(() => k.description(), "");
        if ((kd === "Solo" || kd === "Mute") && String(safe(() => k.value(), "0")) === "1") {
          safe(() => k.actions.byName("AXPress").perform(), null);
          unmuteLog.push(tdesc + ":" + kd);
          delay(0.1);
        }
      }
    }
  }
}

// 6. Run Logic Pro Mastering Assistant on Stereo Out!
let masteringLog = null;
if (args.mastering) {
  try {
    clickMenu(["Mix", "Mastering Assistant…"]);
    // Wait up to 15s for the Stereo Out Mastering window to appear
    let sawStereo = false;
    for (let i = 0; i < 30; i++) {
      sawStereo = safe(() => p.windows().some(w => /Stereo Out|Master/i.test(safe(() => w.title(), "")) && !/Tracks/i.test(safe(() => w.title(), ""))), false);
      if (sawStereo) break;
      delay(0.5);
    }
    // Wait for any analysis progress dialog/sheet AND give Mastering Assistant full time to finish analyzing
    // (bouncing before analysis finishes produces silent output while Mastering Assistant mutes Stereo Out!)
    const tMaster0 = Date.now();
    for (let i = 0; i < 80; i++) {
      const analyzing = safe(() => p.windows().some(w => {
        const t = safe(() => w.title(), "");
        if (t === "Logic Pro" || /Analyz|Master.*Progress/i.test(t)) return true;
        if (/Stereo Out|Master/i.test(t) && safe(() => w.sheets().length, 0) > 0) return true;
        return false;
      }), false);
      const elapsedSec = (Date.now() - tMaster0) / 1000;
      if (!analyzing && elapsedSec >= 18.0) break;
      delay(0.5);
    }
    delay(1.0);
    // Close the Mastering floating window cleanly and verify it is actually closed
    for (let c = 0; c < 6; c++) {
      closeFloatingWindows();
      const stillOpen = safe(() => p.windows().some(w => /Stereo Out|Master/i.test(safe(() => w.title(), "")) && !/Tracks/i.test(safe(() => w.title(), ""))), false);
      if (!stillOpen) break;
      delay(0.5);
    }
    masteringLog = sawStereo ? "applied" : "applied-no-win";
  } catch (e) {
    masteringLog = "err: " + String(e);
  }
}

// 7. Bounce Project or Section -> Uncompressed 48 kHz AIFF
closeFloatingWindows();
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
for (let i = 0; i < 240; i++) {
  const busy = safe(() => p.windows().some(w => {
    const t = safe(() => w.title(), "");
    if (/Sound Library|Stereo Out|Choose a Project|Tracks/i.test(t)) return false;
    return /Bounc|Progress|Export/i.test(t) || safe(() => w.subrole(), "") === "AXDialog";
  }), false);
  if (!busy) break;
  delay(0.5);
}
delay(1.2);

// 8. Optional Save Logic Pro .logicx project (set SAVE_PROJECT=1 to archive .logicx)
if (args.saveProject) {
  safe(() => {
    const docs = app.documents();
    if (docs.length > 0) docs[0].save({ in: Path(args.projectPath) });
  }, null);
  delay(1.5);
  dismissDialogs(["Replace", "Save", "OK"], 4);
}

return { tempoLog, patchLog, audioLog, unmuteLog, masteringLog };
`;

function runJxa(args) {
  const script = `function run(argv) {
  const args = JSON.parse(argv[0]);
  const res = (function() { ${JXA_BODY} })();
  return JSON.stringify(res);
}`;
  const out = execFileSync("osascript", ["-l", "JavaScript", "-e", script, JSON.stringify(args)], {
    encoding: "utf8",
    timeout: 360_000,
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
    const audioLayerPath = t.audioLayer ? resolve(AUDIO_LAYERS, t.audioLayer) : "";
    if (audioLayerPath && !existsSync(audioLayerPath)) {
      console.error(`Missing audio layer: ${audioLayerPath}`);
      process.exit(1);
    }
    const bounceFileName = `seicento_${t.stem}.aif`;
    const srcBounce = join(LOGIC_BOUNCES, bounceFileName);
    const dstBounce = join(OUT_BOUNCES, `${t.stem}.aif`);
    const projectPath = join(OUT_ROOT, `${t.project}.logicx`);
    let ok = false;
    for (let attempt = 1; attempt <= 2 && !ok; attempt++) {
      if (existsSync(srcBounce)) rmSync(srcBounce, { force: true });
      if (existsSync(projectPath)) rmSync(projectPath, { recursive: true, force: true });
      console.log(`\n=== Logic Pro Studio: ${t.project} (${t.stem})${attempt > 1 ? " [retry " + attempt + "]" : ""} ===`);
      const res = runJxa({
        midiPath,
        bounceFileName,
        projectPath,
        patches: t.patches,
        audioLayerPath,
        audioPatch: t.audioPatch || "",
        mastering: Boolean(t.mastering),
        saveProject: process.env.SAVE_PROJECT === "1",
      });
      console.log(JSON.stringify(res, null, 2));
      const actual = existsSync(srcBounce)
        ? srcBounce
        : existsSync(srcBounce + "f")
          ? srcBounce + "f"
          : null;
      if (!actual) {
        throw new Error(`Expected bounce file not found in ${LOGIC_BOUNCES}: ${bounceFileName}`);
      }
      copyFileSync(actual, dstBounce);
      console.log(`Copied master bounce -> ${dstBounce}`);
      const vd = spawnSync("ffmpeg", ["-hide_banner", "-i", dstBounce, "-af", "volumedetect", "-f", "null", "-"], { encoding: "utf8" });
      const errOut = vd.stderr || "";
      const meanM = errOut.match(/mean_volume:\s*([-\d.]+)\s*dB/);
      const maxM = errOut.match(/max_volume:\s*([-\d.]+)\s*dB/);
      const meanDb = meanM ? parseFloat(meanM[1]) : -999;
      const maxDb = maxM ? parseFloat(maxM[1]) : -999;
      console.log(`Audio verify: mean=${meanDb} dB, max=${maxDb} dB`);
      if (maxDb >= -40) {
        ok = true;
      } else if (attempt === 2) {
        throw new Error(`SILENT BOUNCE detected for ${t.stem}: mean=${meanDb} dB, max=${maxDb} dB`);
      } else {
        console.warn(`Silent bounce (${maxDb} dB) on ${t.stem}; retrying once...`);
      }
    }
  }
}

main();
