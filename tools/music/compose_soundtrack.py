#!/usr/bin/env python3
"""Compose 20 original full-length multi-track racing soundtrack pieces (5 per genre) as Standard
MIDI Files (Type 1) for studio production, realistic instrument patching, Amp Designer/Alchemy/
Drum Kit Designer/Session/Vocal processing, and Mastering Assistant bouncing in Apple Logic Pro
Creator Studio 13.0.

Genres (5 tracks each = 20 total):
  EDM (PULSE FM · EDM):
    1. edm_neon_apex              — "Neon Apex"             (128 BPM, Fm, 64 bars ~ 2:00)
    2. edm_nitro_velvet           — "Nitro Velvet"          (126 BPM, Am, 64 bars ~ 2:02)
    3. edm_autobahn_pulse         — "Autobahn Pulse"        (138 BPM, Cm, 68 bars ~ 1:58)
    4. edm_solar_drift            — "Solar Drift"           (150 BPM, Gm, 72 bars ~ 1:55)
    5. edm_hyper_slipstream       — "Hyper Slipstream"      (172 BPM, Dm, 84 bars ~ 1:57)

  Nu-Metal (STATIC · NU-METAL):
    6. numetal_redline_static     — "Redline Static"        (102 BPM, Drop D / Dm, 56 bars ~ 2:12)
    7. numetal_iron_pistons       — "Iron Pistons"          ( 96 BPM, Drop C / Cm, 52 bars ~ 2:10)
    8. numetal_shattered_glass    — "Shattered Glass"       (114 BPM, Drop C# / C#m, 60 bars ~ 2:06)
    9. numetal_black_exhaust      — "Black Exhaust"         (108 BPM, Drop D Phrygian, 56 bars ~ 2:04)
   10. numetal_zero_traction      — "Zero Traction"         (124 BPM, Drop B / Bm, 64 bars ~ 2:04)

  Hard Rock (OCTANE · HARD ROCK):
   11. hardrock_tarmac_overdrive  — "Tarmac Overdrive"      (136 BPM, Em, 68 bars ~ 2:00)
   12. hardrock_pistons_and_chrome— "Pistons and Chrome"    (122 BPM, Am, 60 bars ~ 1:58)
   13. hardrock_midnight_highway  — "Midnight Highway"      (146 BPM, Dm, 72 bars ~ 1:58)
   14. hardrock_red_clay_fury     — "Red Clay Fury"         (116 BPM, Gm, 56 bars ~ 1:56)
   15. hardrock_full_throttle_anthem — "Full Throttle Anthem" (140 BPM, Bm, 68 bars ~ 1:57)

  Hip-Hop (MIDNIGHT · HIP-HOP — BPM & key-locked to Logic Stem-Split Polish rap vocal cuts):
   16. hiphop_brzeszcze_midnight  — "Brzeszcze Midnight"    ( 88 BPM, Am, 44 bars ~ 2:00)
   17. hiphop_nitro_asphalt       — "Nitro Asphalt"         (126 BPM, Dm, 64 bars ~ 2:02)
   18. hiphop_silesia_drill       — "Silesia Drill"         (140 BPM, Am, 68 bars ~ 1:57)
   19. hiphop_kopalnia_bars       — "Kopalnia Bars"         (110 BPM, Dm, 56 bars ~ 2:02)
   20. hiphop_latarnie_drift      — "Latarnie Drift"        ( 91 BPM, Dm, 48 bars ~ 2:07)

Pure Python stdlib (no third-party MIDI dependencies). Outputs to tools/music/midi/*.mid.
"""
from __future__ import annotations

import os
import random
import struct
from dataclasses import dataclass, field

PPQ = 480  # ticks per quarter note

# General MIDI Drum Map (Channel 10 -> zero-indexed channel 9, matches Drum Kit/Machine Designer)
KICK = 36
RIM = 37
SNARE = 38
CLAP = 39
SNARE2 = 40
TOM_LO = 41
CHH = 42
TOM_FL = 43
PHH = 44
TOM_MID = 45
OHH = 46
TOM_HI = 48
CRASH = 49
RIDE = 51
RIDE_BELL = 53
TAMB = 54
CRASH2 = 57


def note_num(name: str | int) -> int:
    if isinstance(name, int):
        return name
    base = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}[name[0].upper()]
    idx = 1
    acc = 0
    while idx < len(name) and name[idx] in "#b":
        acc += 1 if name[idx] == "#" else -1
        idx += 1
    octave = int(name[idx:])
    return (octave + 1) * 12 + base + acc


def _vlq(value: int) -> bytes:
    value = max(0, int(value))
    out = [value & 0x7F]
    value >>= 7
    while value:
        out.append((value & 0x7F) | 0x80)
        value >>= 7
    return bytes(reversed(out))


@dataclass
class MidiTrack:
    name: str
    channel: int  # 0..15 (9 = drums)
    program: int  # GM program 0..127 (ignored for channel 9)
    volume: int = 105
    pan: int = 64
    reverb: int = 24
    humanize_ticks: int = 0
    humanize_vel: int = 0
    seed: int = 1337
    events: list[tuple[int, int, bytes]] = field(default_factory=list)
    _order: int = 0
    _rng: random.Random = field(init=False, repr=False)

    def __post_init__(self) -> None:
        self._rng = random.Random(self.seed + self.channel * 97 + sum(ord(c) for c in self.name))

    def _add(self, tick: int, data: bytes, priority: int = 10) -> None:
        self._order += 1
        self.events.append((max(0, tick), priority * 1_000_000 + self._order, data))

    def note(self, pitch: int | str, start_beat: float, dur_beat: float, vel: int = 96, exact: bool = False) -> None:
        p = max(0, min(127, note_num(pitch)))
        jt = 0 if (exact or self.humanize_ticks <= 0) else self._rng.randint(-self.humanize_ticks, self.humanize_ticks)
        jv = 0 if (exact or self.humanize_vel <= 0) else self._rng.randint(-self.humanize_vel, self.humanize_vel)
        v = max(1, min(127, int(vel) + jv))
        t0 = max(0, round(start_beat * PPQ) + jt)
        t1 = max(t0 + 12, round((start_beat + dur_beat) * PPQ) + jt)
        self._add(t0, bytes([0x90 | self.channel, p, v]), priority=5)
        self._add(t1, bytes([0x80 | self.channel, p, 0]), priority=3)

    def chord(self, pitches: list[int | str], start_beat: float, dur_beat: float, vel: int = 86, strum: float = 0.0) -> None:
        for i, p in enumerate(pitches):
            self.note(p, start_beat + i * strum, max(0.05, dur_beat - i * strum), vel + (i % 2) * 3 - 2)

    def cc(self, controller: int, value: int, beat: float) -> None:
        self._add(round(beat * PPQ), bytes([0xB0 | self.channel, controller & 0x7F, max(0, min(127, int(value)))]), priority=2)

    def pitch_bend(self, bend_14: int, beat: float) -> None:
        val = max(0, min(16383, 8192 + int(bend_14)))
        self._add(round(beat * PPQ), bytes([0xE0 | self.channel, val & 0x7F, (val >> 7) & 0x7F]), priority=4)

    def bend_slide(self, start_beat: float, dur_beat: float, start_bend: int, end_bend: int = 0, steps: int = 8) -> None:
        for i in range(steps + 1):
            frac = i / steps
            b = round(start_bend + (end_bend - start_bend) * frac)
            self.pitch_bend(b, start_beat + dur_beat * frac)

    def vibrato_note(self, pitch: int | str, start_beat: float, dur_beat: float, vel: int = 114, depth: int = 58) -> None:
        self.note(pitch, start_beat, dur_beat, vel)
        if dur_beat >= 0.75:
            self.cc(1, 0, start_beat)
            self.cc(1, depth, start_beat + dur_beat * 0.35)
            self.cc(1, 0, start_beat + dur_beat * 0.96)

    def serialize(self) -> bytes:
        header_events: list[tuple[int, int, bytes]] = []
        name_b = self.name.encode("ascii", "replace")
        header_events.append((0, 0, b"\xFF\x03" + _vlq(len(name_b)) + name_b))
        if self.channel != 9:
            header_events.append((0, 1, bytes([0xC0 | self.channel, self.program & 0x7F])))
        header_events.append((0, 2, bytes([0xB0 | self.channel, 7, max(0, min(127, self.volume))])))
        header_events.append((0, 3, bytes([0xB0 | self.channel, 10, max(0, min(127, self.pan))])))
        header_events.append((0, 4, bytes([0xB0 | self.channel, 91, max(0, min(127, self.reverb))])))
        all_ev = header_events + self.events
        all_ev.sort(key=lambda e: (e[0], e[1]))
        body = bytearray()
        prev_t = 0
        for t, _, data in all_ev:
            body.extend(_vlq(t - prev_t))
            body.extend(data)
            prev_t = t
        body.extend(b"\x00\xFF\x2F\x00")
        return b"MTrk" + struct.pack(">I", len(body)) + bytes(body)


def write_midi(path: str, title: str, bpm: float, tracks: list[MidiTrack]) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    meta = bytearray()
    tb = title.encode("ascii", "replace")
    meta.extend(b"\x00\xFF\x03" + _vlq(len(tb)) + tb)
    meta.extend(b"\x00\xFF\x58\x04\x04\x02\x18\x08")
    us_per_beat = round(60_000_000 / bpm)
    meta.extend(b"\x00\xFF\x51\x03" + struct.pack(">I", us_per_beat)[1:])
    meta.extend(b"\x00\xFF\x2F\x00")
    trk0 = b"MTrk" + struct.pack(">I", len(meta)) + bytes(meta)
    chunks = [trk0] + [t.serialize() for t in tracks]
    header = b"MThd" + struct.pack(">IHHH", 6, 1, len(chunks), PPQ)
    with open(path, "wb") as f:
        f.write(header)
        for ch in chunks:
            f.write(ch)


def p5(root: int) -> list[int]:
    return [root, root + 7, root + 12]


def drop_power(root: int) -> list[int]:
    return [root, root + 7, root + 12]


# ==============================================================================
# EDM (5 TRACKS)
# ==============================================================================

def compose_edm_neon_apex(out_path: str) -> None:
    """128 BPM, F minor, 64 bars — Progressive Festival House."""
    bpm = 128.0
    drums = MidiTrack("EDM Drums", 9, 0, volume=114, pan=64, reverb=16, humanize_vel=4, seed=101)
    bass = MidiTrack("EDM Bass", 0, 38, volume=108, pan=64, reverb=10, humanize_vel=3, seed=102)
    chords = MidiTrack("EDM Chords", 1, 81, volume=96, pan=56, reverb=40, humanize_vel=4, seed=103)
    lead = MidiTrack("EDM Lead", 2, 80, volume=104, pan=72, reverb=46, humanize_vel=5, seed=104)
    arp = MidiTrack("EDM Arp", 3, 88, volume=86, pan=48, reverb=48, humanize_vel=4, seed=105)
    pad = MidiTrack("EDM Pad", 4, 90, volume=78, pan=64, reverb=62, seed=106)

    prog = [
        ("F1", ["F3", "Ab3", "C4", "F4"], ["F4", "Ab4", "C5", "F5"]),
        ("Db1", ["Db3", "F3", "Ab3", "Db4"], ["Db4", "F4", "Ab4", "Db5"]),
        ("Ab1", ["Eb3", "Ab3", "C4", "Eb4"], ["Eb4", "Ab4", "C5", "Eb5"]),
        ("Eb1", ["Eb3", "G3", "Bb3", "Eb4"], ["Eb4", "G4", "Bb4", "Eb5"]),
    ]
    lead_a = [
        ("C5", 0.0, 0.75, 108), ("Eb5", 0.75, 0.75, 112), ("F5", 1.5, 0.5, 118),
        ("Eb5", 2.0, 0.5, 104), ("C5", 2.5, 0.5, 102), ("Bb4", 3.0, 0.5, 100), ("Ab4", 3.5, 0.5, 106),
        ("Ab4", 4.0, 0.75, 110), ("C5", 4.75, 0.75, 112), ("Db5", 5.5, 0.5, 116),
        ("C5", 6.0, 0.75, 106), ("Ab4", 6.75, 0.75, 102), ("F4", 7.5, 0.5, 98),
        ("Eb5", 8.0, 0.75, 114), ("F5", 8.75, 0.75, 118), ("Ab5", 9.5, 1.0, 122),
        ("G5", 10.5, 0.5, 112), ("F5", 11.0, 0.5, 110), ("Eb5", 11.5, 0.5, 108),
        ("G5", 12.0, 0.75, 116), ("F5", 12.75, 0.75, 112), ("Eb5", 13.5, 1.0, 110),
        ("D5", 14.5, 0.5, 104), ("Eb5", 15.0, 0.5, 108), ("F5", 15.5, 0.5, 114),
    ]
    lead_b = [
        ("C5", 0.0, 0.5, 112), ("F5", 0.5, 0.5, 116), ("Eb5", 1.0, 0.5, 108), ("F5", 1.5, 0.5, 118),
        ("Ab5", 2.0, 1.0, 124), ("G5", 3.0, 0.5, 114), ("F5", 3.5, 0.5, 112),
        ("F5", 4.0, 0.75, 115), ("Eb5", 4.75, 0.75, 110), ("Db5", 5.5, 0.5, 112),
        ("C5", 6.0, 0.75, 108), ("Db5", 6.75, 0.75, 112), ("Eb5", 7.5, 0.5, 114),
        ("Eb5", 8.0, 0.5, 116), ("Ab5", 8.5, 0.75, 122), ("G5", 9.25, 0.75, 116),
        ("F5", 10.0, 0.5, 112), ("Eb5", 10.5, 0.5, 108), ("C5", 11.0, 1.0, 114),
        ("Bb4", 12.0, 0.75, 110), ("Eb5", 12.75, 0.75, 116), ("G5", 13.5, 1.0, 120),
        ("F5", 14.5, 0.5, 114), ("Eb5", 15.0, 0.5, 112), ("C5", 15.5, 0.5, 108),
    ]

    for bar in range(64):
        b0 = bar * 4.0
        root, ch_lo, ch_hi = prog[bar % 4]
        rn = note_num(root)
        in_intro = bar < 8
        in_b1 = 8 <= bar < 16
        in_d1 = 16 <= bar < 32
        in_brk = 32 <= bar < 40
        in_b2 = 40 <= bar < 48
        in_d2 = 48 <= bar < 60
        in_out = bar >= 60

        if in_intro or in_d1 or in_d2 or in_out:
            for beat in range(4):
                drums.note(KICK, b0 + beat, 0.25, 124 if (in_d1 or in_d2) else 108, exact=True)
        if in_d1 or in_d2 or (in_intro and bar >= 4) or in_out:
            for beat in (1.0, 3.0):
                drums.note(CLAP, b0 + beat, 0.2, 114 if (in_d1 or in_d2) else 94)
                if in_d1 or in_d2:
                    drums.note(SNARE, b0 + beat, 0.18, 94)
        if in_d1 or in_d2 or in_out:
            for beat in range(4):
                drums.note(OHH, b0 + beat + 0.5, 0.25, 98 if in_d2 else 88)
                drums.note(CHH, b0 + beat + 0.25, 0.12, 62)
                drums.note(CHH, b0 + beat + 0.75, 0.12, 72)
        if (in_d1 or in_d2) and bar % 4 == 0:
            drums.note(CRASH, b0, 0.5, 118)
        if in_d2 and bar % 8 == 4:
            drums.note(CRASH2, b0, 0.5, 114)
        if in_b1 or in_b2:
            rel = bar - (8 if in_b1 else 40)
            if rel < 4:
                for beat in range(4):
                    drums.note(KICK, b0 + beat, 0.22, 102 + rel * 4, exact=True)
                    drums.note(CHH, b0 + beat + 0.5, 0.15, 76 + rel * 4)
                drums.note(SNARE, b0 + 1.0, 0.18, 88 + rel * 5)
                drums.note(SNARE, b0 + 3.0, 0.18, 92 + rel * 5)
            elif rel < 6:
                for i in range(8):
                    drums.note(SNARE, b0 + i * 0.5, 0.14, 78 + rel * 5 + i * 2)
                    if i % 2 == 0:
                        drums.note(KICK, b0 + i * 0.5, 0.18, 108, exact=True)
            elif rel == 6:
                for i in range(16):
                    drums.note(SNARE, b0 + i * 0.25, 0.1, 72 + i * 3)
            else:
                for i in range(12):
                    drums.note(SNARE, b0 + i * 0.25, 0.08, 92 + i * 2)
                    drums.note(CLAP, b0 + i * 0.25, 0.08, 84 + i * 2)
                drums.note(CRASH, b0 + 3.0, 0.25, 108)
        if (in_d1 or in_d2) and bar % 8 == 7:
            for i, tom in enumerate([TOM_HI, TOM_MID, TOM_LO, TOM_FL]):
                drums.note(tom, b0 + 3.0 + i * 0.25, 0.18, 100 + i * 5)

        if in_d1 or in_d2 or (in_intro and bar >= 4) or in_out:
            pat = [
                (0.5, 0.35, 106, 0), (0.75, 0.2, 88, 12),
                (1.25, 0.2, 92, 0), (1.5, 0.35, 112, 0), (1.75, 0.2, 94, 12),
                (2.5, 0.35, 108, 0), (2.75, 0.2, 90, 12),
                (3.25, 0.2, 96, 0), (3.5, 0.35, 114, 0), (3.75, 0.2, 98, 7 if bar % 4 == 3 else 12),
            ]
            for off, dur, vel, oa in pat:
                bass.note(rn + 12 + oa, b0 + off, dur, vel if (in_d1 or in_d2) else vel - 16)
        elif in_b1 or in_b2:
            rel = bar - (8 if in_b1 else 40)
            if rel < 7:
                for i in range(8):
                    bass.note(rn + 12, b0 + i * 0.5, 0.3, 80 + rel * 5)

        if in_d1 or in_d2:
            for off, dur, vel in [(0.0, 0.65, 102), (0.75, 0.6, 98), (1.5, 0.45, 104), (2.25, 0.6, 100), (3.0, 0.45, 96), (3.5, 0.4, 104)]:
                chords.chord(ch_lo, b0 + off, dur, vel if in_d2 else vel - 6)
        elif in_brk or in_b1 or in_b2:
            chords.chord(ch_lo, b0, 3.85, 76 if in_brk else 88)

        if in_intro or in_b1 or in_brk or in_b2 or in_d2 or in_out:
            arp_notes = ch_hi + [ch_hi[2], ch_hi[1]]
            steps = 8 if in_brk else 16
            step_len = 4.0 / steps
            for s in range(steps):
                vel = 68 + (s % 4) * 7 + (10 if (in_b1 or in_b2) else 0) - ((bar - 60) * 6 if in_out else 0)
                arp.note(arp_notes[s % len(arp_notes)], b0 + s * step_len, step_len * 0.72, vel)

        if in_intro or in_brk or in_b1 or in_b2:
            pad.chord(ch_lo[:3], b0, 3.9, 72 if in_brk else 64)

        if (in_d1 or in_d2) and bar % 4 == 0:
            phrase = lead_a if (bar // 4) % 2 == 0 else lead_b
            for pn, st, dur, vel in phrase:
                lead.note(pn, b0 + st, dur * 0.92, vel)
                if in_d2:
                    lead.note(note_num(pn) - 12, b0 + st, dur * 0.9, vel - 18)

        if in_b1 or in_b2:
            rel = bar - (8 if in_b1 else 40)
            chords.cc(74, 48 + rel * 10, b0)
            arp.cc(74, 52 + rel * 10, b0)
        elif in_d1 or in_d2:
            chords.cc(74, 120, b0)
            arp.cc(74, 118, b0)
        elif in_brk:
            chords.cc(74, 62, b0)
            arp.cc(74, 70, b0)

    write_midi(out_path, "Neon Apex (EDM)", bpm, [drums, bass, chords, lead, arp, pad])


def compose_edm_nitro_velvet(out_path: str) -> None:
    """126 BPM, A minor, 64 bars — Punchy Slap / Bass House."""
    bpm = 126.0
    drums = MidiTrack("EDM Drums", 9, 0, volume=116, pan=64, reverb=14, humanize_vel=4, seed=111)
    bass = MidiTrack("EDM Bass", 0, 38, volume=114, pan=64, reverb=8, humanize_vel=4, seed=112)
    chords = MidiTrack("EDM Chords", 1, 81, volume=92, pan=54, reverb=34, humanize_vel=4, seed=113)
    lead = MidiTrack("EDM Lead", 2, 80, volume=102, pan=74, reverb=42, humanize_vel=5, seed=114)
    arp = MidiTrack("EDM Arp", 3, 88, volume=84, pan=46, reverb=44, seed=115)
    pad = MidiTrack("EDM Pad", 4, 90, volume=76, pan=64, reverb=58, seed=116)

    # Am - F - C - E7 (club slap-house dark minor groove)
    prog = [
        ("A1", ["A3", "C4", "E4", "G4"], ["A4", "C5", "E5", "G5"]),
        ("F1", ["F3", "A3", "C4", "E4"], ["F4", "A4", "C5", "E5"]),
        ("C2", ["G3", "C4", "E4", "G4"], ["G4", "C5", "E5", "G5"]),
        ("E1", ["E3", "G#3", "B3", "D4"], ["E4", "G#4", "B4", "D5"]),
    ]
    slap_rhythm = [
        (0.0, 0.35, 118, 0), (0.75, 0.35, 112, 0), (1.5, 0.35, 120, 12),
        (2.0, 0.3, 108, 0), (2.75, 0.35, 116, 7), (3.25, 0.25, 104, 0), (3.5, 0.35, 118, 12),
    ]
    hook = [
        ("E5", 0.0, 0.5, 114), ("A5", 0.5, 0.75, 120), ("G5", 1.25, 0.5, 112), ("E5", 1.75, 0.5, 108),
        ("D5", 2.5, 0.5, 110), ("C5", 3.0, 0.5, 108), ("B4", 3.5, 0.5, 106),
        ("C5", 4.0, 0.75, 114), ("A4", 4.75, 0.75, 110), ("F5", 5.5, 0.75, 118), ("E5", 6.25, 0.75, 112), ("C5", 7.0, 1.0, 108),
        ("G5", 8.0, 0.5, 116), ("E5", 8.5, 0.75, 112), ("C5", 9.25, 0.75, 110), ("D5", 10.0, 0.5, 112), ("E5", 10.5, 1.25, 118),
        ("G#5", 12.0, 0.75, 120), ("E5", 12.75, 0.5, 112), ("B4", 13.25, 0.75, 110), ("E5", 14.0, 0.75, 116), ("G#5", 14.75, 0.75, 120), ("A5", 15.5, 0.5, 122),
    ]

    for bar in range(64):
        b0 = bar * 4.0
        root, ch_lo, ch_hi = prog[bar % 4]
        rn = note_num(root)
        in_intro = bar < 8
        in_b1 = 8 <= bar < 16
        in_d1 = 16 <= bar < 32
        in_brk = 32 <= bar < 40
        in_b2 = 40 <= bar < 48
        in_d2 = 48 <= bar < 60
        in_out = bar >= 60

        if in_intro or in_d1 or in_d2 or in_out:
            for beat in range(4):
                drums.note(KICK, b0 + beat, 0.24, 124 if (in_d1 or in_d2) else 106, exact=True)
            if in_d1 or in_d2:
                drums.note(CLAP, b0 + 1.0, 0.18, 116)
                drums.note(CLAP, b0 + 3.0, 0.18, 118)
                drums.note(RIM, b0 + 2.75, 0.12, 82)
                for beat in range(4):
                    drums.note(OHH, b0 + beat + 0.5, 0.22, 96 if in_d2 else 88)
                    drums.note(CHH, b0 + beat + 0.25, 0.1, 68)
                    if in_d2:
                        drums.note(TAMB, b0 + beat + 0.5, 0.15, 76)
        if in_b1 or in_b2:
            rel = bar - (8 if in_b1 else 40)
            step = 1.0 if rel < 4 else (0.5 if rel < 6 else 0.25)
            nsteps = int((3.0 if rel == 7 else 4.0) / step)
            for i in range(nsteps):
                drums.note(SNARE, b0 + i * step, min(0.18, step * 0.6), 76 + rel * 5 + (i % 4) * 3)
            if rel < 6:
                for beat in range(4):
                    drums.note(KICK, b0 + beat, 0.2, 108, exact=True)
        if (in_d1 or in_d2) and bar % 4 == 0:
            drums.note(CRASH, b0, 0.5, 116)

        if in_d1 or in_d2 or (in_intro and bar >= 4) or in_out:
            for off, dur, vel, oa in slap_rhythm:
                bass.note(rn + 12 + oa, b0 + off, dur, vel if (in_d1 or in_d2) else vel - 18)
        elif in_b1 or in_b2:
            rel = bar - (8 if in_b1 else 40)
            if rel < 7:
                for i in range(4):
                    bass.note(rn + 12, b0 + i, 0.45, 86 + rel * 4)

        if in_d1 or in_d2:
            for off in (0.75, 1.5, 2.75, 3.5):
                chords.chord(ch_lo, b0 + off, 0.32, 100 if in_d2 else 92)
        elif in_brk or in_b1 or in_b2:
            chords.chord(ch_lo, b0, 3.8, 78 if in_brk else 86)

        if in_intro or in_brk or in_b1 or in_b2 or in_out:
            pad.chord(ch_lo[:3], b0, 3.85, 74)
            for s in range(8):
                arp.note(ch_hi[s % 4], b0 + s * 0.5, 0.3, 72 + (s % 2) * 10)

        if (in_d1 or in_d2) and bar % 4 == 0:
            for pn, st, dur, vel in hook:
                lead.note(pn, b0 + st, dur * 0.9, vel)
                if in_d2:
                    lead.note(note_num(pn) - 12, b0 + st, dur * 0.85, vel - 20)

        if in_b1 or in_b2:
            rel = bar - (8 if in_b1 else 40)
            chords.cc(74, 42 + rel * 11, b0)
            bass.cc(74, 58 + rel * 9, b0)
        elif in_d1 or in_d2:
            chords.cc(74, 122, b0)
            bass.cc(74, 122, b0)

    write_midi(out_path, "Nitro Velvet (EDM)", bpm, [drums, bass, chords, lead, arp, pad])


def compose_edm_autobahn_pulse(out_path: str) -> None:
    """138 BPM, C minor, 68 bars — Dark Melodic Techno / Acid."""
    bpm = 138.0
    drums = MidiTrack("EDM Drums", 9, 0, volume=116, pan=64, reverb=18, humanize_vel=3, seed=121)
    bass = MidiTrack("EDM Bass", 0, 38, volume=114, pan=64, reverb=8, seed=122)
    chords = MidiTrack("EDM Chords", 1, 81, volume=94, pan=58, reverb=42, seed=123)
    lead = MidiTrack("EDM Lead", 2, 80, volume=102, pan=70, reverb=48, seed=124)
    arp = MidiTrack("EDM Arp", 3, 88, volume=88, pan=48, reverb=46, seed=125)
    pad = MidiTrack("EDM Pad", 4, 90, volume=80, pan=64, reverb=64, seed=126)

    # Cm - Cm - Ab - G (hypnotic Berlin/Autobahn driving techno)
    roots = [36, 36, 32, 31]
    chords_m = [
        ["C3", "G3", "C4", "Eb4"],
        ["C3", "G3", "Bb3", "D4"],
        ["Ab2", "Eb3", "Ab3", "C4"],
        ["G2", "D3", "G3", "B3"],
    ]
    acid_offsets = [0, 0, 12, 0, 3, 0, 7, 12, 0, 10, 0, 7, 3, 0, 12, 7]
    lead_seq = [
        ("G5", 0.0, 0.5, 114), ("Eb5", 0.75, 0.5, 110), ("C5", 1.5, 0.75, 116), ("D5", 2.5, 0.5, 112), ("Eb5", 3.0, 1.0, 118),
        ("F5", 4.0, 0.75, 114), ("Eb5", 4.75, 0.5, 110), ("D5", 5.5, 0.5, 112), ("C5", 6.0, 1.25, 118), ("G4", 7.25, 0.75, 106),
        ("Ab5", 8.0, 0.75, 120), ("G5", 8.75, 0.75, 116), ("Eb5", 9.5, 1.0, 114), ("C5", 10.5, 1.5, 112),
        ("B5", 12.0, 0.75, 122), ("G5", 12.75, 0.75, 116), ("F5", 13.5, 0.5, 114), ("D5", 14.0, 1.0, 118), ("G5", 15.0, 1.0, 120),
    ]

    for bar in range(68):
        b0 = bar * 4.0
        r = roots[bar % 4]
        ch = chords_m[bar % 4]
        in_intro = bar < 8
        in_b1 = 8 <= bar < 16
        in_d1 = 16 <= bar < 36
        in_brk = 36 <= bar < 44
        in_b2 = 44 <= bar < 52
        in_d2 = 52 <= bar < 64
        in_out = bar >= 64

        if not in_brk:
            for beat in range(4):
                drums.note(KICK, b0 + beat, 0.22, 125 if (in_d1 or in_d2) else 108, exact=True)
                if in_d1 or in_d2 or in_out:
                    drums.note(OHH, b0 + beat + 0.5, 0.2, 98 if in_d2 else 90)
                    for sub in (0.25, 0.75):
                        drums.note(CHH, b0 + beat + sub, 0.08, 72 if sub == 0.75 else 58)
                    if in_d2:
                        drums.note(RIDE, b0 + beat + 0.5, 0.16, 86)
            if in_d1 or in_d2 or (in_intro and bar >= 4):
                drums.note(CLAP, b0 + 1.0, 0.18, 114)
                drums.note(CLAP, b0 + 3.0, 0.18, 116)
        if in_b1 or in_b2:
            rel = bar - (8 if in_b1 else 44)
            if rel >= 4:
                step = 0.5 if rel < 6 else 0.25
                for i in range(int((3.0 if rel == 7 else 4.0) / step)):
                    drums.note(SNARE, b0 + i * step, 0.1, 80 + rel * 5 + (i % 4) * 3)
        if (in_d1 or in_d2) and bar % 8 == 0:
            drums.note(CRASH, b0, 0.5, 118)

        # Rolling 16th hypnotic acid bass
        if not in_brk:
            for s in range(16):
                if s % 4 == 0:
                    continue  # leave beat 1/2/3/4 clear for sidechained kick punch!
                vel = 112 if s % 4 == 2 else 94
                if in_intro:
                    vel -= 18
                bass.note(r + acid_offsets[s], b0 + s * 0.25, 0.19, vel)
            if in_b1 or in_b2:
                rel = bar - (8 if in_b1 else 44)
                bass.cc(74, 44 + rel * 11, b0)
            elif in_d1 or in_d2:
                bass.cc(74, 118, b0)

        # Dark rave stabs
        if in_d1 or in_d2:
            for off in (0.0, 0.75, 1.5, 2.75):
                chords.chord(ch, b0 + off, 0.28, 102 if in_d2 else 94)
        elif in_brk or in_b1 or in_b2:
            chords.chord(ch, b0, 3.85, 80)

        # Shimmering dark techno arp
        if in_intro or in_brk or in_b1 or in_b2 or in_d2:
            notes = [note_num(x) + 12 for x in ch]
            for s in range(16):
                arp.note(notes[s % len(notes)], b0 + s * 0.25, 0.18, 72 + (s % 4) * 7)

        if in_brk or in_intro or in_b1 or in_b2:
            pad.chord(ch[:3], b0, 3.9, 76)

        if (in_d1 or in_d2) and bar % 4 == 0:
            for pn, st, dur, vel in lead_seq:
                lead.note(pn, b0 + st, dur * 0.9, vel)

    write_midi(out_path, "Autobahn Pulse (EDM)", bpm, [drums, bass, chords, lead, arp, pad])


def compose_edm_solar_drift(out_path: str) -> None:
    """150 BPM (75 half-time), G minor, 72 bars — Future Bass / Melodic Trap-EDM."""
    bpm = 150.0
    drums = MidiTrack("EDM Drums", 9, 0, volume=116, pan=64, reverb=18, humanize_vel=4, seed=131)
    bass = MidiTrack("EDM Bass", 0, 38, volume=112, pan=64, reverb=6, seed=132)
    chords = MidiTrack("EDM Chords", 1, 81, volume=102, pan=56, reverb=46, seed=133)
    lead = MidiTrack("EDM Lead", 2, 80, volume=104, pan=72, reverb=50, seed=134)
    arp = MidiTrack("EDM Arp", 3, 88, volume=88, pan=48, reverb=52, seed=135)
    pad = MidiTrack("EDM Pad", 4, 90, volume=80, pan=64, reverb=64, seed=136)

    # Gm - Eb - Bb - F (euphoric horizon festival future bass)
    prog = [
        (31, ["G3", "Bb3", "D4", "F4", "A4"], ["G4", "Bb4", "D5", "F5"]),
        (27, ["Eb3", "G3", "Bb3", "D4", "G4"], ["Eb4", "G4", "Bb4", "D5"]),
        (34, ["F3", "Bb3", "D4", "F4", "A4"], ["F4", "Bb4", "D5", "F5"]),
        (29, ["F3", "A3", "C4", "E4", "G4"], ["F4", "A4", "C5", "E5"]),
    ]
    lead_mel = [
        ("D5", 0.0, 1.0, 114), ("F5", 1.0, 0.5, 116), ("G5", 1.5, 1.5, 122), ("F5", 3.0, 1.0, 112),
        ("Bb5", 4.0, 1.5, 124), ("A5", 5.5, 0.5, 116), ("G5", 6.0, 1.0, 114), ("D5", 7.0, 1.0, 110),
        ("F5", 8.0, 1.0, 116), ("G5", 9.0, 0.5, 118), ("A5", 9.5, 1.5, 122), ("G5", 11.0, 1.0, 114),
        ("C6", 12.0, 1.5, 126), ("A5", 13.5, 0.5, 118), ("G5", 14.0, 1.0, 116), ("F5", 15.0, 1.0, 114),
    ]

    for bar in range(72):
        b0 = bar * 4.0
        rn, ch_lo, ch_hi = prog[bar % 4]
        in_intro = bar < 8
        in_b1 = 8 <= bar < 16
        in_d1 = 16 <= bar < 32
        in_brk = 32 <= bar < 40
        in_b2 = 40 <= bar < 48
        in_d2 = 48 <= bar < 64
        in_out = bar >= 64

        # Half-time future bass drums (kick 0 / 1.5 / 2.75, massive snare+clap on beat 2.0!)
        if in_d1 or in_d2 or in_out:
            kicks = [0.0, 1.5, 2.75] if bar % 2 == 0 else [0.0, 0.75, 2.5, 3.25]
            for k in kicks:
                drums.note(KICK, b0 + k, 0.25, 124, exact=True)
            drums.note(SNARE, b0 + 2.0, 0.25, 124)
            drums.note(CLAP, b0 + 2.0, 0.22, 116)
            for i in range(8):
                drums.note(CHH, b0 + i * 0.5, 0.1, 86 if i % 2 == 0 else 66)
            if in_d2 and bar % 2 == 1:
                for j in range(6):
                    drums.note(CHH, b0 + 2.5 + j * 0.25, 0.08, 72 + j * 6)
            if bar % 4 == 0:
                drums.note(CRASH, b0, 0.5, 120)
        elif in_b1 or in_b2:
            rel = bar - (8 if in_b1 else 40)
            step = 1.0 if rel < 4 else (0.5 if rel < 6 else 0.25)
            for i in range(int((3.0 if rel == 7 else 4.0) / step)):
                drums.note(SNARE, b0 + i * step, 0.12, 74 + rel * 6 + (i % 4) * 3)
            if rel < 6:
                drums.note(KICK, b0 + 0.0, 0.22, 110, exact=True)
                drums.note(KICK, b0 + 2.0, 0.22, 110, exact=True)

        # Deep Reese sub bass
        if in_d1 or in_d2 or in_out:
            bass.note(rn + 12, b0 + 0.0, 1.45, 118)
            bass.note(rn + 12, b0 + 1.5, 1.2, 112)
            bass.note(rn + 12, b0 + 2.75, 1.2, 116)
        elif in_brk or in_b1 or in_b2:
            bass.note(rn + 12, b0, 3.8, 92)

        # Lush pumped Future Bass supersaw chords
        if in_d1 or in_d2:
            for off, dur, vel in [(0.0, 1.3, 112), (1.5, 0.45, 104), (2.25, 0.45, 108), (2.75, 1.15, 114)]:
                chords.chord(ch_lo, b0 + off, dur, vel if in_d2 else vel - 6)
        elif in_brk or in_b1 or in_b2 or in_intro:
            chords.chord(ch_lo[:4], b0, 3.85, 76 if in_brk else 84)

        # Bright melodic plucks
        if in_intro or in_brk or in_b1 or in_b2 or in_d2 or in_out:
            for s in range(8):
                arp.note(ch_hi[s % len(ch_hi)], b0 + s * 0.5, 0.32, 76 + (s % 4) * 6)

        if in_intro or in_brk or in_b1 or in_b2:
            pad.chord(ch_lo[:3], b0, 3.9, 74)

        if (in_d1 or in_d2) and bar % 4 == 0:
            for pn, st, dur, vel in lead_mel:
                lead.note(pn, b0 + st, dur * 0.92, vel)

        if in_b1 or in_b2:
            rel = bar - (8 if in_b1 else 40)
            chords.cc(74, 46 + rel * 10, b0)
        elif in_d1 or in_d2:
            chords.cc(74, 124, b0)

    write_midi(out_path, "Solar Drift (EDM)", bpm, [drums, bass, chords, lead, arp, pad])


def compose_edm_hyper_slipstream(out_path: str) -> None:
    """172 BPM, D minor, 84 bars — High-Velocity Liquid / Neuro Drum & Bass."""
    bpm = 172.0
    drums = MidiTrack("EDM Drums", 9, 0, volume=118, pan=64, reverb=16, humanize_vel=5, seed=141)
    bass = MidiTrack("EDM Bass", 0, 38, volume=114, pan=64, reverb=6, seed=142)
    chords = MidiTrack("EDM Chords", 1, 81, volume=92, pan=56, reverb=46, seed=143)
    lead = MidiTrack("EDM Lead", 2, 80, volume=102, pan=72, reverb=48, seed=144)
    arp = MidiTrack("EDM Arp", 3, 88, volume=86, pan=48, reverb=50, seed=145)
    pad = MidiTrack("EDM Pad", 4, 90, volume=80, pan=64, reverb=64, seed=146)

    # Dm - Bb - F - C (Pendulum / Netsky racing DnB!)
    prog = [
        (38, ["D3", "F3", "A3", "C4"], ["D4", "F4", "A4", "C5"]),
        (34, ["Bb2", "D3", "F3", "A3"], ["Bb3", "D4", "F4", "A4"]),
        (29, ["F3", "A3", "C4", "E4"], ["F4", "A4", "C5", "E5"]),
        (36, ["C3", "E3", "G3", "B3"], ["C4", "E4", "G4", "B4"]),
    ]
    dnb_lead = [
        ("A5", 0.0, 1.5, 118), ("G5", 1.5, 0.5, 112), ("F5", 2.0, 1.0, 114), ("E5", 3.0, 1.0, 110),
        ("F5", 4.0, 1.5, 118), ("D5", 5.5, 0.5, 112), ("A4", 6.0, 2.0, 110),
        ("C5", 8.0, 1.0, 114), ("E5", 9.0, 1.0, 116), ("G5", 10.0, 1.5, 122), ("F5", 11.5, 0.5, 116),
        ("E5", 12.0, 1.5, 118), ("D5", 13.5, 0.5, 112), ("C5", 14.0, 1.0, 114), ("E5", 15.0, 1.0, 116),
    ]

    for bar in range(84):
        b0 = bar * 4.0
        rn, ch_lo, ch_hi = prog[bar % 4]
        in_intro = bar < 8
        in_b1 = 8 <= bar < 16
        in_d1 = 16 <= bar < 40
        in_brk = 40 <= bar < 48
        in_b2 = 48 <= bar < 56
        in_d2 = 56 <= bar < 76
        in_out = bar >= 76

        # Authentic 172 BPM 2-step Drum & Bass beat!
        if in_d1 or in_d2 or in_out or (in_intro and bar >= 4):
            drums.note(KICK, b0 + 0.0, 0.22, 124, exact=True)
            drums.note(KICK, b0 + 2.5, 0.22, 120, exact=True)
            drums.note(SNARE, b0 + 1.0, 0.22, 124)
            drums.note(SNARE, b0 + 3.0, 0.22, 126)
            # Ghost snare shuffle (classic breakbeat feel)
            drums.note(SNARE2, b0 + 1.75, 0.12, 72)
            drums.note(SNARE2, b0 + 2.25, 0.12, 68)
            for i in range(8):
                drums.note(CHH if i % 2 == 0 else OHH, b0 + i * 0.5, 0.14, 92 if i % 2 == 0 else 78)
            if in_d2:
                for i in range(8):
                    drums.note(RIDE, b0 + i * 0.5, 0.16, 82)
            if bar % 8 == 0:
                drums.note(CRASH, b0, 0.5, 120)
            if bar % 8 == 7:
                drums.note(SNARE, b0 + 3.5, 0.14, 114)
                drums.note(SNARE, b0 + 3.75, 0.14, 120)
        elif in_b1 or in_b2:
            rel = bar - (8 if in_b1 else 48)
            step = 1.0 if rel < 4 else (0.5 if rel < 6 else 0.25)
            for i in range(int((3.0 if rel == 7 else 4.0) / step)):
                drums.note(SNARE, b0 + i * step, 0.12, 76 + rel * 6)

        # Growling Reese / Neuro Bass with pitch-bend grit
        if in_d1 or in_d2 or in_out:
            bass.note(rn, b0 + 0.0, 1.75, 122)
            bass.note(rn, b0 + 2.5, 1.4, 120)
            if bar % 4 == 3:
                bass.bend_slide(b0 + 3.25, 0.65, 0, -2400, steps=6)
                bass.pitch_bend(0, b0 + 3.95)
        elif in_brk or in_b1 or in_b2:
            bass.note(rn, b0, 3.85, 96)

        if in_d1 or in_d2:
            chords.chord(ch_lo, b0 + 0.0, 1.8, 96)
            chords.chord(ch_lo, b0 + 2.5, 1.4, 94)
        elif in_intro or in_brk or in_b1 or in_b2:
            chords.chord(ch_lo, b0, 3.85, 76)

        if in_intro or in_brk or in_b1 or in_b2 or in_d2 or in_out:
            for s in range(8):
                arp.note(ch_hi[s % 4], b0 + s * 0.5, 0.32, 74 + (s % 4) * 6)

        pad.chord(ch_lo[:3], b0, 3.9, 76 if in_brk else 64)

        if (in_d1 or in_d2) and bar % 4 == 0:
            for pn, st, dur, vel in dnb_lead:
                lead.note(pn, b0 + st, dur * 0.92, vel)

    write_midi(out_path, "Hyper Slipstream (EDM)", bpm, [drums, bass, chords, lead, arp, pad])


# ==============================================================================
# NU-METAL (5 TRACKS)
# ==============================================================================

def _build_numetal_song(
    out_path: str,
    title: str,
    bpm: float,
    total_bars: int,
    riff_2bar: list[tuple[float, float, int, int]],
    verse_root: int,
    chorus_roots: list[int],
    chorus_melody: list[tuple[int, float, float, int]],
    break_hits: list[tuple[float, float, int]],
    fx_chords: list[list[str]],
    seed: int,
) -> None:
    drums = MidiTrack("NuMetal Drums", 9, 0, volume=116, pan=64, reverb=22, humanize_ticks=7, humanize_vel=6, seed=seed)
    gtr_l = MidiTrack("NuMetal Rhythm L", 0, 30, volume=112, pan=20, reverb=16, humanize_ticks=8, humanize_vel=5, seed=seed + 1)
    gtr_r = MidiTrack("NuMetal Rhythm R", 1, 30, volume=112, pan=108, reverb=16, humanize_ticks=10, humanize_vel=5, seed=seed + 2)
    bass = MidiTrack("NuMetal Bass", 2, 34, volume=108, pan=64, reverb=8, humanize_ticks=6, humanize_vel=5, seed=seed + 3)
    lead = MidiTrack("NuMetal Lead", 3, 29, volume=98, pan=64, reverb=34, humanize_ticks=9, humanize_vel=6, seed=seed + 4)
    fx = MidiTrack("NuMetal Synth", 4, 89, volume=82, pan=64, reverb=54, seed=seed + 5)

    # Dynamic section map scaled to total_bars
    intro_end = 4
    riff_end = 12
    v1_end = 20
    c1_end = 28
    v2_end = 36
    brk_end = total_bars - 12
    c2_end = total_bars - 4

    for bar in range(total_bars):
        b0 = bar * 4.0
        in_intro = bar < intro_end
        in_riff = (intro_end <= bar < riff_end) or (bar >= c2_end)
        in_verse = (riff_end <= bar < v1_end) or (c1_end <= bar < v2_end)
        in_chorus = (v1_end <= bar < c1_end) or (brk_end <= bar < c2_end)
        in_break = v2_end <= bar < brk_end

        if in_intro:
            if bar >= 2:
                for i in range(8):
                    drums.note(CHH, b0 + i * 0.5, 0.14, 78 if i % 2 == 0 else 62)
                if bar == intro_end - 1:
                    for i in range(4):
                        drums.note(SNARE, b0 + 2.0 + i * 0.5, 0.2, 92 + i * 8)
                    drums.note(TOM_FL, b0 + 3.5, 0.25, 114)
        elif in_riff:
            if bar % 2 == 0:
                drums.note(CRASH, b0, 0.5, 122)
            for beat in range(4):
                drums.note(OHH, b0 + beat, 0.24, 96)
                drums.note(OHH, b0 + beat + 0.5, 0.2, 82)
            for k in [0.0, 0.75, 1.5, 2.0, 3.25]:
                drums.note(KICK, b0 + k, 0.22, 122)
            drums.note(SNARE, b0 + 1.0, 0.22, 122)
            drums.note(SNARE, b0 + 3.0, 0.22, 124)
            drums.note(SNARE, b0 + 2.75, 0.12, 66)
        elif in_verse:
            for i in range(8):
                drums.note(CHH, b0 + i * 0.5, 0.13, 88 if i % 2 == 0 else 66)
            for k in [0.0, 0.75, 2.0, 2.5]:
                drums.note(KICK, b0 + k, 0.22, 118)
            drums.note(SNARE, b0 + 1.0, 0.22, 118)
            drums.note(SNARE, b0 + 3.0, 0.22, 120)
            if bar % 4 == 3:
                drums.note(TOM_HI, b0 + 3.25, 0.16, 102)
                drums.note(TOM_MID, b0 + 3.5, 0.16, 108)
                drums.note(TOM_FL, b0 + 3.75, 0.18, 116)
        elif in_chorus:
            drums.note(CRASH if bar % 2 == 0 else CRASH2, b0, 0.5, 124)
            for beat in range(4):
                drums.note(RIDE if bar < brk_end else CRASH, b0 + beat, 0.25, 104)
                drums.note(OHH, b0 + beat + 0.5, 0.22, 92)
            for k in [0.0, 0.5, 1.5, 2.0, 2.5, 3.5]:
                drums.note(KICK, b0 + k, 0.22, 124)
            drums.note(SNARE, b0 + 1.0, 0.24, 124)
            drums.note(SNARE, b0 + 3.0, 0.24, 126)
        elif in_break:
            drums.note(CRASH, b0, 0.5, 125)
            drums.note(RIDE_BELL, b0 + 1.0, 0.25, 106)
            drums.note(CRASH2, b0 + 2.0, 0.5, 124)
            drums.note(RIDE_BELL, b0 + 3.0, 0.25, 108)
            for k in [0.0, 0.25, 0.5, 1.25, 1.5, 2.75, 3.0, 3.25]:
                drums.note(KICK, b0 + k, 0.2, 124)
            drums.note(SNARE, b0 + 2.0, 0.28, 127)
            if bar == brk_end - 1:
                for i in range(8):
                    drums.note(SNARE, b0 + 2.0 + i * 0.25, 0.12, 94 + i * 4)

        if in_intro:
            fx.chord(fx_chords[bar % len(fx_chords)], b0, 3.9, 78)
            lead.note(verse_root + 24, b0 + 0.0, 0.8, 86)
            lead.note(verse_root + 25, b0 + 1.5, 0.6, 84)
            lead.note(verse_root + 19, b0 + 2.5, 1.2, 84)
            if bar >= 2:
                gtr_l.chord(drop_power(verse_root), b0, 0.45, 98, strum=0.01)
                gtr_r.chord(drop_power(verse_root), b0 + 0.025, 0.45, 98, strum=0.01)
        elif in_riff:
            if bar % 2 == 0:
                for off, dur, rm, vel in riff_2bar:
                    gtr_l.chord(drop_power(rm), b0 + off, dur, vel, strum=0.008)
                    gtr_r.chord(drop_power(rm), b0 + off + 0.02, dur, vel - 2, strum=0.01)
                    bass.note(rm, b0 + off, dur, vel)
        elif in_verse:
            vr = verse_root if bar % 4 < 3 else verse_root - 2
            for off, dur, nr, vel in [
                (0.0, 0.3, vr, 116), (0.75, 0.25, vr, 104), (1.5, 0.3, vr + 3, 108),
                (2.0, 0.3, vr, 114), (2.5, 0.25, vr + 1, 106), (3.25, 0.35, vr - 2, 110),
            ]:
                bass.note(nr, b0 + off, dur, vel)
                if off in (0.0, 2.0, 3.25):
                    gtr_l.chord(drop_power(nr), b0 + off, 0.22, 108)
                    gtr_r.chord(drop_power(nr), b0 + off + 0.02, 0.22, 106)
            fx.chord(fx_chords[bar % len(fx_chords)], b0, 3.8, 74)
            if bar >= c1_end:
                lead.note(verse_root + 24, b0 + 0.5, 0.45, 94)
                lead.note(verse_root + 27, b0 + 1.5, 0.45, 98)
                lead.note(verse_root + 25, b0 + 2.5, 0.65, 96)
        elif in_chorus:
            cr = chorus_roots[bar % 4]
            for i in range(8):
                vel = 122 if i in (0, 3, 6) else 104
                gtr_l.chord(drop_power(cr), b0 + i * 0.5, 0.44, vel, strum=0.008)
                gtr_r.chord(drop_power(cr), b0 + i * 0.5 + 0.02, 0.44, vel - 2, strum=0.01)
                bass.note(cr, b0 + i * 0.5, 0.46, vel)
            if bar % 4 == 0:
                for p_oct, st, dur, vel in chorus_melody:
                    lead.vibrato_note(p_oct, b0 + st, dur * 0.94, vel)
                    lead.note(p_oct + 12, b0 + st, dur * 0.94, vel - 10)
            fx.chord([cr + 12, cr + 19, cr + 24], b0, 3.9, 80)
        elif in_break:
            for off, dur, rm in break_hits:
                note_r = rm if bar % 2 == 0 or off < 3.0 else rm + 3
                gtr_l.chord(drop_power(note_r), b0 + off, dur, 126, strum=0.006)
                gtr_r.chord(drop_power(note_r), b0 + off + 0.02, dur, 124, strum=0.008)
                bass.note(note_r, b0 + off, dur, 124)
            fx.chord(fx_chords[0], b0, 3.8, 78)

    # Crushing final power chord sustain
    end_b = (total_bars - 1) * 4.0 + 3.5
    gtr_l.chord(drop_power(verse_root), end_b, 1.5, 126)
    gtr_r.chord(drop_power(verse_root), end_b + 0.02, 1.5, 126)
    bass.note(verse_root, end_b, 1.5, 125)
    drums.note(CRASH, end_b, 0.6, 126)
    drums.note(KICK, end_b, 0.3, 126)

    write_midi(out_path, title, bpm, [drums, gtr_l, gtr_r, bass, lead, fx])


def compose_numetal_redline_static(out_path: str) -> None:
    """102 BPM, Drop D / Dm, 56 bars — Linkin Park / Deftones bounce."""
    riff = [
        (0.0, 0.35, 38, 122), (0.5, 0.22, 38, 92), (0.75, 0.22, 38, 96),
        (1.0, 0.42, 41, 118), (1.5, 0.22, 38, 94), (1.75, 0.22, 38, 96),
        (2.0, 0.45, 39, 120), (2.5, 0.42, 38, 110),
        (3.0, 0.22, 38, 94), (3.25, 0.22, 38, 98), (3.5, 0.42, 36, 116),
        (4.0, 0.35, 38, 122), (4.5, 0.22, 38, 92), (4.75, 0.22, 38, 96),
        (5.0, 0.42, 43, 120), (5.5, 0.42, 41, 114),
        (6.0, 0.45, 39, 122), (6.5, 0.22, 38, 94), (6.75, 0.22, 38, 98),
        (7.0, 0.45, 41, 116), (7.5, 0.45, 39, 120),
    ]
    mel = [
        (62, 0.0, 1.5, 108), (65, 1.5, 1.0, 112), (64, 2.5, 1.5, 106),
        (62, 4.0, 1.5, 108), (65, 5.5, 1.0, 114), (69, 6.5, 1.5, 118),
        (67, 8.0, 1.0, 112), (65, 9.0, 1.0, 110), (64, 10.0, 1.0, 108), (62, 11.0, 1.0, 106),
        (64, 12.0, 1.5, 114), (67, 13.5, 1.0, 116), (65, 14.5, 1.5, 112),
    ]
    brk = [(0.0, 0.45, 38), (0.5, 0.35, 38), (1.25, 0.5, 39), (2.0, 0.6, 38), (2.75, 0.3, 38), (3.25, 0.55, 36)]
    _build_numetal_song(out_path, "Redline Static (Nu-Metal)", 102.0, 56, riff, 38, [38, 34, 41, 36], mel, brk, [["D3", "A3", "Eb4"], ["C3", "G3", "D4"]], 201)


def compose_numetal_iron_pistons(out_path: str) -> None:
    """96 BPM, Drop C / Cm, 52 bars — Sludgy Korn / Slipknot syncopated chug."""
    riff = [
        (0.0, 0.4, 36, 124), (0.5, 0.25, 36, 98), (1.0, 0.45, 37, 122), (1.75, 0.22, 36, 96),
        (2.0, 0.45, 39, 120), (2.5, 0.25, 36, 98), (3.0, 0.45, 37, 122), (3.5, 0.42, 34, 118),
        (4.0, 0.4, 36, 124), (4.5, 0.22, 36, 96), (4.75, 0.22, 36, 102), (5.0, 0.5, 42, 124),
        (5.75, 0.22, 36, 98), (6.0, 0.45, 39, 122), (6.5, 0.45, 37, 120), (7.0, 0.45, 36, 118), (7.5, 0.45, 34, 122),
    ]
    mel = [
        (60, 0.0, 1.5, 112), (63, 1.5, 1.0, 114), (62, 2.5, 1.5, 110),
        (63, 4.0, 1.0, 114), (67, 5.0, 1.5, 120), (65, 6.5, 1.5, 114),
        (68, 8.0, 1.5, 122), (67, 9.5, 1.0, 116), (63, 10.5, 1.5, 112),
        (62, 12.0, 1.5, 114), (63, 13.5, 1.0, 116), (67, 14.5, 1.5, 118),
    ]
    brk = [(0.0, 0.5, 36), (0.75, 0.35, 36), (1.25, 0.45, 37), (2.0, 0.55, 36), (2.75, 0.35, 37), (3.25, 0.6, 34)]
    _build_numetal_song(out_path, "Iron Pistons (Nu-Metal)", 96.0, 52, riff, 36, [36, 32, 39, 34], mel, brk, [["C3", "G3", "Db4"], ["Bb2", "F3", "C4"]], 211)


def compose_numetal_shattered_glass(out_path: str) -> None:
    """114 BPM, Drop C# / C#m, 60 bars — Hybrid Theory anthemic rap-rock bounce."""
    riff = [
        (0.0, 0.4, 37, 122), (0.5, 0.4, 37, 104), (1.0, 0.4, 40, 118), (1.5, 0.4, 42, 120),
        (2.0, 0.4, 37, 116), (2.75, 0.22, 37, 96), (3.0, 0.45, 44, 122), (3.5, 0.45, 40, 116),
        (4.0, 0.4, 37, 122), (4.5, 0.22, 37, 96), (4.75, 0.22, 37, 100), (5.0, 0.45, 45, 124),
        (5.5, 0.45, 44, 118), (6.0, 0.45, 42, 118), (6.5, 0.45, 40, 116), (7.0, 0.45, 39, 116), (7.5, 0.45, 35, 120),
    ]
    mel = [
        (61, 0.0, 1.0, 112), (64, 1.0, 1.0, 116), (68, 2.0, 1.5, 122), (66, 3.5, 0.5, 114),
        (64, 4.0, 1.5, 116), (61, 5.5, 1.0, 112), (64, 6.5, 1.5, 118),
        (68, 8.0, 1.0, 120), (69, 9.0, 1.0, 124), (68, 10.0, 1.0, 118), (64, 11.0, 1.0, 114),
        (66, 12.0, 1.5, 118), (64, 13.5, 1.0, 116), (63, 14.5, 1.5, 114),
    ]
    brk = [(0.0, 0.4, 37), (0.5, 0.4, 37), (1.0, 0.5, 40), (2.0, 0.5, 37), (2.5, 0.35, 37), (3.0, 0.45, 42), (3.5, 0.45, 35)]
    _build_numetal_song(out_path, "Shattered Glass (Nu-Metal)", 114.0, 60, riff, 37, [37, 33, 40, 35], mel, brk, [["C#3", "G#3", "E4"], ["A2", "E3", "B3"]], 221)


def compose_numetal_black_exhaust(out_path: str) -> None:
    """108 BPM, Drop D Phrygian, 56 bars — Industrial aggressive staccato chug."""
    riff = [
        (0.0, 0.25, 38, 124), (0.25, 0.22, 38, 100), (0.5, 0.25, 39, 120), (0.75, 0.22, 38, 98),
        (1.0, 0.4, 44, 124), (1.5, 0.22, 38, 98), (1.75, 0.22, 38, 102),
        (2.0, 0.35, 39, 122), (2.5, 0.22, 38, 96), (3.0, 0.35, 41, 120), (3.5, 0.4, 39, 122),
        (4.0, 0.25, 38, 124), (4.25, 0.22, 38, 100), (4.5, 0.25, 39, 120), (4.75, 0.22, 38, 98),
        (5.0, 0.45, 45, 126), (5.5, 0.4, 44, 120), (6.0, 0.4, 41, 118), (6.5, 0.4, 39, 120),
        (7.0, 0.4, 38, 116), (7.5, 0.4, 36, 122),
    ]
    mel = [
        (62, 0.0, 1.0, 116), (63, 1.0, 1.0, 118), (69, 2.0, 2.0, 124),
        (68, 4.0, 1.0, 118), (65, 5.0, 1.0, 116), (63, 6.0, 2.0, 114),
        (62, 8.0, 1.0, 114), (65, 9.0, 1.0, 118), (69, 10.0, 1.0, 122), (70, 11.0, 1.0, 124),
        (69, 12.0, 1.5, 120), (65, 13.5, 1.0, 116), (63, 14.5, 1.5, 118),
    ]
    brk = [(0.0, 0.3, 38), (0.375, 0.25, 38), (0.75, 0.4, 39), (1.5, 0.4, 38), (2.0, 0.6, 39), (3.0, 0.4, 38), (3.5, 0.45, 36)]
    _build_numetal_song(out_path, "Black Exhaust (Nu-Metal)", 108.0, 56, riff, 38, [38, 39, 34, 36], mel, brk, [["D3", "Eb3", "A3"], ["Bb2", "F3", "C4"]], 231)


def compose_numetal_zero_traction(out_path: str) -> None:
    """124 BPM, Drop B / Bm, 64 bars — Fast NFS Underground aggro-metal riff barrage."""
    riff = [
        (0.0, 0.3, 35, 124), (0.5, 0.22, 35, 100), (0.75, 0.22, 35, 104), (1.0, 0.4, 38, 120),
        (1.5, 0.22, 35, 100), (1.75, 0.22, 35, 104), (2.0, 0.4, 40, 122), (2.5, 0.4, 38, 116),
        (3.0, 0.4, 37, 120), (3.5, 0.4, 35, 118),
        (4.0, 0.3, 35, 124), (4.5, 0.22, 35, 100), (4.75, 0.22, 35, 104), (5.0, 0.4, 42, 124),
        (5.5, 0.4, 40, 120), (6.0, 0.4, 38, 118), (6.5, 0.4, 37, 118), (7.0, 0.4, 38, 116), (7.5, 0.4, 33, 122),
    ]
    mel = [
        (59, 0.0, 1.0, 114), (62, 1.0, 1.0, 118), (66, 2.0, 1.5, 124), (64, 3.5, 0.5, 116),
        (67, 4.0, 1.5, 122), (66, 5.5, 1.0, 118), (62, 6.5, 1.5, 114),
        (64, 8.0, 1.0, 116), (66, 9.0, 1.0, 120), (67, 10.0, 1.0, 122), (69, 11.0, 1.0, 124),
        (66, 12.0, 1.5, 122), (64, 13.5, 1.0, 118), (61, 14.5, 1.5, 116),
    ]
    brk = [(0.0, 0.4, 35), (0.5, 0.3, 35), (1.0, 0.45, 36), (2.0, 0.5, 35), (2.5, 0.35, 35), (3.0, 0.45, 38), (3.5, 0.45, 33)]
    _build_numetal_song(out_path, "Zero Traction (Nu-Metal)", 124.0, 64, riff, 35, [35, 31, 38, 33], mel, brk, [["B2", "F#3", "D4"], ["G2", "D3", "A3"]], 241)


# ==============================================================================
# HARD ROCK (5 TRACKS)
# ==============================================================================

def _build_hardrock_song(
    out_path: str,
    title: str,
    bpm: float,
    total_bars: int,
    riff_2bar: list[tuple[float, float, int, int]],
    verse_roots: list[int],
    pre_roots: tuple[int, int],
    chorus_chords: list[tuple[int, list[str]]],
    chorus_hooks: list[list[tuple[str, float, float]]],
    solo_notes: list[tuple[str, float, float, int]],
    tonic_root: int,
    tonic_organ: list[str],
    swing: float,
    seed: int,
) -> None:
    drums = MidiTrack("HardRock Drums", 9, 0, volume=114, pan=64, reverb=26, humanize_ticks=8, humanize_vel=6, seed=seed)
    rhythm_l = MidiTrack("HardRock Rhythm L", 0, 29, volume=110, pan=26, reverb=20, humanize_ticks=8, humanize_vel=5, seed=seed + 1)
    rhythm_r = MidiTrack("HardRock Rhythm R", 1, 29, volume=106, pan=102, reverb=20, humanize_ticks=10, humanize_vel=5, seed=seed + 2)
    lead = MidiTrack("HardRock Lead", 2, 30, volume=106, pan=64, reverb=32, humanize_ticks=9, humanize_vel=6, seed=seed + 3)
    bass = MidiTrack("HardRock Bass", 3, 33, volume=108, pan=64, reverb=10, humanize_ticks=6, humanize_vel=5, seed=seed + 4)
    organ = MidiTrack("HardRock Organ", 4, 18, volume=86, pan=50, reverb=36, humanize_ticks=7, humanize_vel=4, seed=seed + 5)

    solo_start = total_bars - 28
    pre2_start = total_bars - 20
    c2_start = total_bars - 16
    outro_start = total_bars - 8

    for bar in range(total_bars):
        b0 = bar * 4.0
        in_intro = bar < 4
        in_riff = (4 <= bar < 12) or (32 <= bar < solo_start) or (bar >= outro_start)
        in_verse = 12 <= bar < 20
        in_pre = (20 <= bar < 24) or (pre2_start <= bar < c2_start)
        in_chorus = (24 <= bar < 32) or (c2_start <= bar < outro_start)
        in_solo = solo_start <= bar < pre2_start

        if in_intro:
            if bar == 0:
                for beat in range(4):
                    drums.note(CHH, b0 + beat, 0.15, 92)
            elif bar < 3:
                for i in range(8):
                    sw = swing if i % 2 == 1 else 0.0
                    drums.note(CHH, b0 + i * 0.5 + sw, 0.14, 90 if i % 2 == 0 else 72)
                drums.note(KICK, b0, 0.2, 110)
                drums.note(SNARE, b0 + 1.0, 0.2, 110)
                drums.note(SNARE, b0 + 3.0, 0.2, 114)
            else:
                for i in range(4):
                    drums.note(SNARE, b0 + i * 0.5, 0.18, 104 + i * 5)
                drums.note(TOM_HI, b0 + 2.0, 0.2, 110)
                drums.note(TOM_MID, b0 + 2.5, 0.2, 114)
                drums.note(TOM_LO, b0 + 3.0, 0.22, 118)
                drums.note(TOM_FL, b0 + 3.5, 0.25, 122)
        elif in_pre:
            for i in range(8):
                sw = swing if i % 2 == 1 else 0.0
                drums.note(TOM_FL, b0 + i * 0.5 + sw, 0.2, 104 + (bar % 4) * 5)
                if i % 2 == 0:
                    drums.note(KICK, b0 + i * 0.5, 0.2, 116)
                if i in (2, 6):
                    drums.note(SNARE, b0 + i * 0.5, 0.22, 118)
            if bar % 4 == 3:
                for i in range(8):
                    drums.note(SNARE, b0 + i * 0.5, 0.16, 102 + i * 3)
                    drums.note(TOM_FL, b0 + i * 0.5, 0.16, 102 + i * 3)
        else:
            if bar % 4 == 0:
                drums.note(CRASH, b0, 0.5, 122)
            cym = RIDE if (in_chorus or in_solo) else OHH if in_riff else CHH
            for i in range(8):
                sw = swing if i % 2 == 1 else 0.0
                drums.note(cym, b0 + i * 0.5 + sw, 0.18, 98 if i % 2 == 0 else 80)
            drums.note(KICK, b0 + 0.0, 0.22, 122)
            drums.note(KICK, b0 + 1.5 + swing, 0.22, 112)
            drums.note(KICK, b0 + 2.0, 0.22, 120)
            if in_chorus or in_solo:
                drums.note(KICK, b0 + 2.5 + swing, 0.2, 114)
            drums.note(SNARE, b0 + 1.0, 0.24, 124)
            drums.note(SNARE, b0 + 3.0, 0.24, 126)
            if bar % 8 == 7:
                drums.note(SNARE, b0 + 3.25, 0.15, 114)
                drums.note(TOM_MID, b0 + 3.5, 0.18, 116)
                drums.note(TOM_FL, b0 + 3.75, 0.2, 120)

        if in_intro:
            if bar % 2 == 0:
                for off, dur, rm, vel in riff_2bar:
                    rhythm_l.chord(p5(rm), b0 + off, dur * 0.9, vel - 8, strum=0.01)
                    if bar >= 2:
                        rhythm_r.chord(p5(rm), b0 + off + 0.02, dur * 0.9, vel - 10, strum=0.01)
        elif in_riff:
            if bar % 2 == 0:
                for off, dur, rm, vel in riff_2bar:
                    rhythm_l.chord(p5(rm), b0 + off, dur * 0.92, vel, strum=0.008)
                    rhythm_r.chord(p5(rm), b0 + off + 0.02, dur * 0.92, vel - 3, strum=0.01)
                    bass.note(rm, b0 + off, dur * 0.95, vel - 2)
                    if bar >= 32:
                        lead.note(rm + 12, b0 + off, dur * 0.85, vel - 10)
            organ.chord(tonic_organ, b0, 3.85, 78)
        elif in_verse:
            vr = verse_roots[bar % 4]
            for i in range(8):
                sw = swing if i % 2 == 1 else 0.0
                vel = 116 if i in (0, 3, 6) else 94
                rhythm_l.chord(p5(vr), b0 + i * 0.5 + sw, 0.36, vel, strum=0.008)
                rhythm_r.chord(p5(vr), b0 + i * 0.5 + sw + 0.02, 0.36, vel - 4, strum=0.01)
                bass.note(vr, b0 + i * 0.5 + sw, 0.44, vel)
            if bar % 2 == 1:
                lead.note(tonic_root + 24, b0 + 2.5, 0.45, 102)
                lead.note(tonic_root + 22, b0 + 3.0, 0.45, 100)
                lead.note(tonic_root + 19, b0 + 3.5, 0.45, 104)
            organ.chord([vr + 12, vr + 19, vr + 24], b0, 3.8, 72)
        elif in_pre:
            pr = pre_roots[0] if bar % 4 < 2 else pre_roots[1]
            for i in range(8):
                sw = swing if i % 2 == 1 else 0.0
                rhythm_l.chord(p5(pr), b0 + i * 0.5 + sw, 0.42, 108 + i * 2)
                rhythm_r.chord(p5(pr), b0 + i * 0.5 + sw + 0.02, 0.42, 106 + i * 2)
                bass.note(pr, b0 + i * 0.5 + sw, 0.45, 108 + i * 2)
            organ.chord([pr + 12, pr + 16, pr + 19, pr + 24], b0, 3.9, 88)
        elif in_chorus or in_solo:
            cr, org_notes = chorus_chords[bar % 4]
            for i in range(8):
                sw = swing if i % 2 == 1 else 0.0
                vel = 120 if i % 2 == 0 else 106
                rhythm_l.chord(p5(cr), b0 + i * 0.5 + sw, 0.45, vel, strum=0.008)
                rhythm_r.chord(p5(cr), b0 + i * 0.5 + sw + 0.02, 0.45, vel - 3, strum=0.01)
                bass.note(cr, b0 + i * 0.5 + sw, 0.46, vel)
            organ.chord(org_notes, b0, 3.9, 90 if in_chorus else 82)
            if in_chorus:
                for pn, st, dur in chorus_hooks[bar % 4]:
                    lead.vibrato_note(pn, b0 + st, dur * 0.92, 116 if bar >= c2_start else 108)
        if bar == solo_start:
            for pn, st, dur, vel in solo_notes:
                lead.vibrato_note(pn, b0 + st, dur * 0.93, vel)
                if dur >= 1.25:
                    lead.bend_slide(b0 + st, 0.18, -1400, 0, steps=5)

    end_b = (total_bars - 1) * 4.0
    rhythm_l.chord(p5(tonic_root), end_b, 3.5, 126)
    rhythm_r.chord(p5(tonic_root), end_b + 0.02, 3.5, 126)
    lead.vibrato_note(tonic_root + 24, end_b, 3.5, 124)
    bass.note(tonic_root, end_b, 3.5, 124)
    organ.chord(tonic_organ, end_b, 3.5, 108)
    drums.note(CRASH, end_b, 0.8, 126)
    drums.note(KICK, end_b, 0.3, 126)

    write_midi(out_path, title, bpm, [drums, rhythm_l, rhythm_r, lead, bass, organ])


def compose_hardrock_tarmac_overdrive(out_path: str) -> None:
    """136 BPM, E minor, 68 bars — AC/DC / Foo Fighters arena overdrive."""
    riff = [
        (0.0, 0.45, 40, 120), (0.5, 0.45, 40, 108), (1.0, 0.45, 43, 116), (1.5, 0.45, 45, 118),
        (2.0, 0.45, 40, 116), (2.5, 0.45, 40, 106), (3.0, 0.5, 47, 120), (3.5, 0.45, 45, 114),
        (4.0, 0.45, 40, 120), (4.5, 0.45, 40, 108), (5.0, 0.45, 50, 122), (5.5, 0.45, 47, 116),
        (6.0, 0.5, 45, 118), (6.5, 0.45, 43, 114), (7.0, 0.45, 45, 116), (7.5, 0.45, 43, 112),
    ]
    chords = [
        (40, ["E3", "G3", "B3", "E4"]), (36, ["C3", "E3", "G3", "C4"]),
        (43, ["G3", "B3", "D4", "G4"]), (38, ["D3", "F#3", "A3", "D4"]),
    ]
    hooks = [
        [("E5", 0.0, 1.0), ("G5", 1.0, 1.0), ("B5", 2.0, 1.5), ("A5", 3.5, 0.5)],
        [("G5", 0.0, 1.5), ("E5", 1.5, 1.0), ("G5", 2.5, 1.5)],
        [("B5", 0.0, 1.0), ("A5", 1.0, 1.0), ("G5", 2.0, 1.0), ("F#5", 3.0, 1.0)],
        [("A5", 0.0, 1.5), ("F#5", 1.5, 1.0), ("D5", 2.5, 1.5)],
    ]
    solo = [
        ("E5", 0.0, 0.75, 118), ("G5", 0.75, 0.75, 120), ("A5", 1.5, 0.5, 122), ("B5", 2.0, 1.0, 125),
        ("A5", 3.0, 0.5, 116), ("G5", 3.5, 0.5, 114),
        ("E5", 4.0, 0.5, 116), ("D5", 4.5, 0.5, 112), ("E5", 5.0, 0.5, 118), ("G5", 5.5, 0.5, 116),
        ("A5", 6.0, 0.75, 122), ("G5", 6.75, 0.5, 116), ("E5", 7.25, 0.75, 114),
        ("B4", 8.0, 0.25, 110), ("D5", 8.25, 0.25, 112), ("E5", 8.5, 0.5, 118), ("G5", 9.0, 0.5, 120),
        ("A5", 9.5, 0.25, 122), ("Bb5", 9.75, 0.25, 124), ("A5", 10.0, 0.5, 120), ("G5", 10.5, 0.5, 116),
        ("E5", 11.0, 1.0, 118), ("D5", 12.0, 0.5, 114), ("E5", 12.5, 0.5, 116), ("G5", 13.0, 0.5, 118),
        ("A5", 13.5, 0.5, 120), ("B5", 14.0, 1.5, 126), ("D6", 15.5, 0.5, 124),
        ("E6", 16.0, 1.5, 127), ("D6", 17.5, 0.5, 122), ("B5", 18.0, 0.5, 118), ("A5", 18.5, 0.5, 116),
        ("G5", 19.0, 0.5, 116), ("A5", 19.5, 0.5, 120), ("B5", 20.0, 0.5, 122), ("A5", 20.5, 0.5, 118),
        ("G5", 21.0, 0.5, 116), ("E5", 21.5, 0.5, 114), ("D5", 22.0, 0.5, 112), ("E5", 22.5, 0.5, 116),
        ("G5", 23.0, 1.0, 120), ("A5", 24.0, 0.5, 120), ("B5", 24.5, 0.5, 122), ("D6", 25.0, 0.5, 124),
        ("B5", 25.5, 0.5, 120), ("A5", 26.0, 0.5, 118), ("G5", 26.5, 0.5, 116), ("E5", 27.0, 1.0, 120),
        ("B5", 28.0, 0.75, 124), ("A5", 28.75, 0.75, 120), ("G5", 29.5, 0.5, 118),
        ("F#5", 30.0, 0.75, 120), ("G5", 30.75, 0.5, 122), ("B5", 31.25, 0.75, 125),
    ]
    _build_hardrock_song(out_path, "Tarmac Overdrive (Hard Rock)", 136.0, 68, riff, [40, 40, 43, 45], (36, 38), chords, hooks, solo, 40, ["E3", "B3", "E4"], 0.0, 301)


def compose_hardrock_pistons_and_chrome(out_path: str) -> None:
    """122 BPM, A minor, 60 bars — Swung blues-rock / Royal Blood / ZZ Top stomp."""
    riff = [
        (0.0, 0.45, 45, 122), (0.55, 0.35, 45, 104), (1.0, 0.45, 48, 118), (1.55, 0.35, 50, 120),
        (2.0, 0.45, 51, 122), (2.55, 0.35, 50, 114), (3.0, 0.45, 48, 116), (3.55, 0.35, 45, 112),
        (4.0, 0.45, 45, 122), (4.55, 0.35, 45, 104), (5.0, 0.45, 52, 124), (5.55, 0.35, 50, 116),
        (6.0, 0.45, 48, 118), (6.55, 0.35, 45, 112), (7.0, 0.45, 43, 116), (7.55, 0.35, 45, 120),
    ]
    chords = [
        (45, ["A3", "C4", "E4", "A4"]), (43, ["G3", "B3", "D4", "G4"]),
        (41, ["F3", "A3", "C4", "F4"]), (40, ["E3", "G#3", "B3", "E4"]),
    ]
    hooks = [
        [("A5", 0.0, 1.5), ("G5", 1.5, 0.5), ("E5", 2.0, 2.0)],
        [("G5", 0.0, 1.0), ("A5", 1.0, 1.0), ("B5", 2.0, 2.0)],
        [("C6", 0.0, 1.5), ("A5", 1.5, 1.0), ("G5", 2.5, 1.5)],
        [("G#5", 0.0, 1.5), ("E5", 1.5, 1.0), ("B5", 2.5, 1.5)],
    ]
    solo = [
        ("A5", 0.0, 1.0, 120), ("C6", 1.0, 0.5, 122), ("D6", 1.5, 1.0, 124), ("Eb6", 2.5, 0.5, 126), ("D6", 3.0, 1.0, 120),
        ("C6", 4.0, 0.75, 118), ("A5", 4.75, 0.75, 116), ("G5", 5.5, 0.5, 114), ("E5", 6.0, 1.5, 118), ("G5", 7.5, 0.5, 116),
        ("A5", 8.0, 0.5, 118), ("C6", 8.5, 0.5, 120), ("D6", 9.0, 0.5, 122), ("E6", 9.5, 1.5, 126), ("D6", 11.0, 1.0, 118),
        ("C6", 12.0, 0.75, 120), ("A5", 12.75, 0.75, 118), ("G5", 13.5, 0.5, 116), ("A5", 14.0, 2.0, 124),
        ("E6", 16.0, 1.5, 127), ("D6", 17.5, 0.5, 122), ("C6", 18.0, 1.0, 120), ("A5", 19.0, 1.0, 118),
        ("G5", 20.0, 0.5, 116), ("A5", 20.5, 0.5, 118), ("C6", 21.0, 1.0, 122), ("D6", 22.0, 1.0, 124), ("C6", 23.0, 1.0, 120),
        ("A5", 24.0, 1.0, 120), ("G5", 25.0, 0.5, 116), ("E5", 25.5, 0.5, 114), ("D5", 26.0, 1.0, 116), ("E5", 27.0, 1.0, 118),
        ("G5", 28.0, 1.0, 120), ("G#5", 29.0, 1.0, 124), ("A5", 30.0, 2.0, 126),
    ]
    _build_hardrock_song(out_path, "Pistons and Chrome (Hard Rock)", 122.0, 60, riff, [45, 45, 43, 41], (41, 43), chords, hooks, solo, 45, ["A3", "E4", "A4"], 0.06, 311)


def compose_hardrock_midnight_highway(out_path: str) -> None:
    """146 BPM, D minor, 72 bars — Motorhead / QOTSA high-speed highway blitz."""
    riff = [
        (0.0, 0.45, 38, 124), (0.5, 0.45, 38, 112), (1.0, 0.45, 41, 120), (1.5, 0.45, 43, 122),
        (2.0, 0.45, 45, 124), (2.5, 0.45, 43, 116), (3.0, 0.45, 41, 118), (3.5, 0.45, 38, 116),
        (4.0, 0.45, 38, 124), (4.5, 0.45, 38, 112), (5.0, 0.45, 48, 124), (5.5, 0.45, 45, 120),
        (6.0, 0.45, 43, 118), (6.5, 0.45, 41, 118), (7.0, 0.45, 40, 116), (7.5, 0.45, 36, 120),
    ]
    chords = [
        (38, ["D3", "F3", "A3", "D4"]), (34, ["Bb2", "D3", "F3", "Bb3"]),
        (41, ["F3", "A3", "C4", "F4"]), (36, ["C3", "E3", "G3", "C4"]),
    ]
    hooks = [
        [("D5", 0.0, 1.0), ("F5", 1.0, 1.0), ("A5", 2.0, 1.5), ("G5", 3.5, 0.5)],
        [("F5", 0.0, 1.5), ("D5", 1.5, 1.0), ("F5", 2.5, 1.5)],
        [("A5", 0.0, 1.0), ("G5", 1.0, 1.0), ("F5", 2.0, 1.0), ("E5", 3.0, 1.0)],
        [("G5", 0.0, 1.5), ("E5", 1.5, 1.0), ("C5", 2.5, 1.5)],
    ]
    solo = [
        ("D5", 0.0, 0.5, 118), ("F5", 0.5, 0.5, 120), ("G5", 1.0, 0.5, 122), ("A5", 1.5, 1.5, 126), ("G5", 3.0, 1.0, 118),
        ("F5", 4.0, 0.5, 118), ("G5", 4.5, 0.5, 120), ("A5", 5.0, 0.5, 122), ("C6", 5.5, 1.5, 126), ("A5", 7.0, 1.0, 118),
        ("D6", 8.0, 1.5, 127), ("C6", 9.5, 0.5, 122), ("A5", 10.0, 1.0, 120), ("G5", 11.0, 1.0, 118),
        ("F5", 12.0, 0.5, 116), ("E5", 12.5, 0.5, 116), ("D5", 13.0, 1.0, 118), ("A5", 14.0, 2.0, 124),
        ("D6", 16.0, 1.0, 126), ("C6", 17.0, 0.5, 122), ("A5", 17.5, 0.5, 120), ("G5", 18.0, 1.0, 118), ("F5", 19.0, 1.0, 118),
        ("G5", 20.0, 0.5, 118), ("A5", 20.5, 0.5, 120), ("C6", 21.0, 1.0, 124), ("D6", 22.0, 2.0, 127),
        ("C6", 24.0, 1.0, 122), ("A5", 25.0, 1.0, 120), ("G5", 26.0, 1.0, 118), ("F5", 27.0, 1.0, 118),
        ("E5", 28.0, 1.0, 118), ("G5", 29.0, 1.0, 122), ("A5", 30.0, 2.0, 125),
    ]
    _build_hardrock_song(out_path, "Midnight Highway (Hard Rock)", 146.0, 72, riff, [38, 38, 34, 36], (34, 36), chords, hooks, solo, 38, ["D3", "A3", "D4"], 0.0, 321)


def compose_hardrock_red_clay_fury(out_path: str) -> None:
    """116 BPM, G minor, 56 bars — Heavy grunge-rock / Soundgarden / Audioslave groove."""
    riff = [
        (0.0, 0.45, 43, 124), (0.5, 0.3, 43, 104), (1.0, 0.5, 46, 120), (1.75, 0.25, 43, 102),
        (2.0, 0.5, 48, 122), (2.75, 0.25, 46, 114), (3.0, 0.5, 45, 118), (3.5, 0.45, 41, 116),
        (4.0, 0.45, 43, 124), (4.5, 0.3, 43, 104), (5.0, 0.5, 50, 124), (5.5, 0.45, 48, 120),
        (6.0, 0.5, 46, 118), (6.5, 0.45, 43, 116), (7.0, 0.45, 41, 118), (7.5, 0.45, 43, 122),
    ]
    chords = [
        (43, ["G3", "Bb3", "D4", "G4"]), (39, ["Eb3", "G3", "Bb3", "Eb4"]),
        (46, ["Bb3", "D4", "F4", "Bb4"]), (41, ["F3", "A3", "C4", "F4"]),
    ]
    hooks = [
        [("G5", 0.0, 1.5), ("Bb5", 1.5, 1.0), ("D6", 2.5, 1.5)],
        [("C6", 0.0, 1.0), ("Bb5", 1.0, 1.0), ("G5", 2.0, 2.0)],
        [("Bb5", 0.0, 1.5), ("A5", 1.5, 1.0), ("F5", 2.5, 1.5)],
        [("A5", 0.0, 1.0), ("G5", 1.0, 1.0), ("F5", 2.0, 1.0), ("D5", 3.0, 1.0)],
    ]
    solo = [
        ("G5", 0.0, 1.0, 120), ("Bb5", 1.0, 0.5, 122), ("C6", 1.5, 1.0, 124), ("Db6", 2.5, 0.5, 125), ("C6", 3.0, 1.0, 120),
        ("Bb5", 4.0, 1.0, 118), ("G5", 5.0, 1.0, 116), ("F5", 6.0, 1.0, 116), ("G5", 7.0, 1.0, 120),
        ("D6", 8.0, 1.5, 126), ("C6", 9.5, 0.5, 122), ("Bb5", 10.0, 1.0, 120), ("G5", 11.0, 1.0, 118),
        ("F5", 12.0, 1.0, 116), ("G5", 13.0, 1.0, 120), ("Bb5", 14.0, 2.0, 124),
        ("G6", 16.0, 1.5, 127), ("F6", 17.5, 0.5, 122), ("D6", 18.0, 1.0, 120), ("C6", 19.0, 1.0, 118),
        ("Bb5", 20.0, 1.0, 118), ("C6", 21.0, 1.0, 122), ("D6", 22.0, 2.0, 125),
        ("C6", 24.0, 1.0, 120), ("Bb5", 25.0, 1.0, 118), ("G5", 26.0, 1.0, 118), ("F5", 27.0, 1.0, 116),
        ("G5", 28.0, 1.0, 120), ("A5", 29.0, 1.0, 122), ("Bb5", 30.0, 2.0, 125),
    ]
    _build_hardrock_song(out_path, "Red Clay Fury (Hard Rock)", 116.0, 56, riff, [43, 43, 39, 41], (39, 41), chords, hooks, solo, 43, ["G3", "D4", "G4"], 0.0, 331)


def compose_hardrock_full_throttle_anthem(out_path: str) -> None:
    """140 BPM, B minor, 68 bars — Burnout Takedown stadium racing rock anthem."""
    riff = [
        (0.0, 0.45, 47, 122), (0.5, 0.45, 47, 110), (1.0, 0.45, 50, 118), (1.5, 0.45, 52, 120),
        (2.0, 0.45, 47, 116), (2.5, 0.45, 47, 108), (3.0, 0.45, 54, 122), (3.5, 0.45, 52, 118),
        (4.0, 0.45, 43, 120), (4.5, 0.45, 43, 110), (5.0, 0.45, 50, 122), (5.5, 0.45, 47, 116),
        (6.0, 0.45, 45, 120), (6.5, 0.45, 45, 110), (7.0, 0.45, 49, 120), (7.5, 0.45, 45, 116),
    ]
    chords = [
        (47, ["B3", "D4", "F#4", "B4"]), (43, ["G3", "B3", "D4", "G4"]),
        (38, ["D3", "F#3", "A3", "D4"]), (45, ["A3", "C#4", "E4", "A4"]),
    ]
    hooks = [
        [("B5", 0.0, 1.0), ("D6", 1.0, 1.0), ("F#6", 2.0, 1.5), ("E6", 3.5, 0.5)],
        [("D6", 0.0, 1.5), ("B5", 1.5, 1.0), ("D6", 2.5, 1.5)],
        [("F#6", 0.0, 1.0), ("E6", 1.0, 1.0), ("D6", 2.0, 1.0), ("C#6", 3.0, 1.0)],
        [("E6", 0.0, 1.5), ("C#6", 1.5, 1.0), ("A5", 2.5, 1.5)],
    ]
    solo = [
        ("B5", 0.0, 0.75, 120), ("D6", 0.75, 0.75, 122), ("E6", 1.5, 0.5, 124), ("F#6", 2.0, 1.5, 126), ("E6", 3.5, 0.5, 120),
        ("D6", 4.0, 1.0, 120), ("B5", 5.0, 0.5, 116), ("A5", 5.5, 0.5, 116), ("B5", 6.0, 1.5, 122), ("D6", 7.5, 0.5, 120),
        ("E6", 8.0, 0.75, 122), ("F#6", 8.75, 0.75, 125), ("A6", 9.5, 1.5, 127), ("F#6", 11.0, 1.0, 122),
        ("E6", 12.0, 0.75, 120), ("D6", 12.75, 0.75, 118), ("C#6", 13.5, 0.5, 118), ("E6", 14.0, 2.0, 124),
        ("F#6", 16.0, 1.5, 127), ("E6", 17.5, 0.5, 122), ("D6", 18.0, 1.0, 120), ("B5", 19.0, 1.0, 118),
        ("A5", 20.0, 0.5, 116), ("B5", 20.5, 0.5, 118), ("D6", 21.0, 1.0, 122), ("E6", 22.0, 2.0, 125),
        ("D6", 24.0, 1.0, 122), ("B5", 25.0, 1.0, 120), ("A5", 26.0, 1.0, 118), ("F#5", 27.0, 1.0, 118),
        ("A5", 28.0, 1.0, 120), ("C#6", 29.0, 1.0, 124), ("B5", 30.0, 2.0, 126),
    ]
    _build_hardrock_song(out_path, "Full Throttle Anthem (Hard Rock)", 140.0, 68, riff, [47, 47, 43, 45], (43, 45), chords, hooks, solo, 47, ["B3", "F#4", "B4"], 0.0, 341)


# ==============================================================================
# HIP-HOP (5 TRACKS — EXACTLY BPM & KEY-MATCHED TO STEM-SPLIT POLISH RAP VOCALS!)
# ==============================================================================

def _build_hiphop_song(
    out_path: str,
    title: str,
    bpm: float,
    total_bars: int,
    prog: list[tuple[int, list[str], list[str]]],
    hook_lead: list[tuple[str, float, float, int]],
    style: str,  # "boomtrap" | "trap" | "drill" | "boombap" | "lofi"
    seed: int,
) -> None:
    drums = MidiTrack("HipHop Drums", 9, 0, volume=116, pan=64, reverb=16, humanize_ticks=6, humanize_vel=5, seed=seed)
    sub808 = MidiTrack("HipHop 808 Bass", 0, 39, volume=114, pan=64, reverb=4, seed=seed + 1)
    keys = MidiTrack("HipHop Keys", 1, 4, volume=96, pan=54, reverb=44, humanize_ticks=7, humanize_vel=5, seed=seed + 2)
    brass = MidiTrack("HipHop Brass", 2, 61, volume=92, pan=74, reverb=40, humanize_ticks=6, humanize_vel=4, seed=seed + 3)
    lead = MidiTrack("HipHop Synth", 3, 80, volume=86, pan=68, reverb=46, humanize_ticks=6, humanize_vel=4, seed=seed + 4)
    strings = MidiTrack("HipHop Strings", 4, 48, volume=80, pan=58, reverb=56, seed=seed + 5)

    # Clear arrangement with dedicated Verse & Hook pockets so rap vocal cuts sit front-and-center!
    intro_end = 4
    v1_end = 12 if total_bars <= 48 else 20
    h1_end = v1_end + (8 if total_bars <= 48 else 12)
    v2_end = h1_end + (8 if total_bars <= 48 else 12)
    brk_end = v2_end + 4
    h2_end = total_bars - (8 if total_bars >= 56 else 4)

    for bar in range(total_bars):
        b0 = bar * 4.0
        r808, k_ch, b_ch = prog[bar % 4]
        in_intro = bar < intro_end
        in_v1 = intro_end <= bar < v1_end
        in_h1 = v1_end <= bar < h1_end
        in_v2 = h1_end <= bar < v2_end
        in_brk = v2_end <= bar < brk_end
        in_h2 = brk_end <= bar < h2_end
        in_out = bar >= h2_end
        in_hook = in_h1 or in_h2

        # --- DRUMS BY SUB-GENRE ---
        if in_intro:
            if bar >= 2:
                for i in range(8):
                    sw = 0.045 if (i % 2 == 1 and style in ("boomtrap", "boombap", "lofi")) else 0.0
                    drums.note(CHH, b0 + i * 0.5 + sw, 0.1, 68 if i % 2 == 0 else 50)
                drums.note(RIM, b0 + (2.0 if style in ("trap", "drill") else 1.0), 0.15, 80)
                if style not in ("trap", "drill"):
                    drums.note(RIM, b0 + 3.0, 0.15, 84)
        elif in_brk:
            drums.note(KICK, b0, 0.25, 104, exact=True)
            drums.note(RIM, b0 + 2.0, 0.15, 88)
            if bar == brk_end - 1:
                for i in range(6):
                    drums.note(SNARE, b0 + 2.5 + i * 0.25, 0.12, 82 + i * 7)
        else:
            if style == "drill":
                # 140 BPM UK/Polish drill: snare on beat 2.0 (bar A) and 2.5 / 3.0 syncopated!
                kicks = [0.0, 1.5, 3.5] if bar % 2 == 0 else [0.0, 1.75, 2.75]
                for k in kicks:
                    drums.note(KICK, b0 + k, 0.24, 124 if in_hook else 116, exact=True)
                drums.note(SNARE, b0 + 2.0, 0.22, 122)
                if bar % 2 == 1:
                    drums.note(SNARE, b0 + 3.5, 0.2, 112)
                drums.note(CLAP, b0 + 2.0, 0.2, 98)
                # Signature drill 3-3-2 hi-hat bounce!
                for off in [0.0, 0.75, 1.5, 2.0, 2.75, 3.5]:
                    drums.note(CHH, b0 + off, 0.1, 90)
                if in_hook:
                    for j in range(4):
                        drums.note(CHH, b0 + 3.0 + j * 0.125, 0.07, 74 + j * 6)
            elif style == "trap":
                # 126 BPM hard street trap: half-time snare on beat 2.0, rolling 16th/triplet hats
                kicks = [0.0, 0.75, 2.5, 3.25] if bar % 2 == 0 else [0.0, 1.5, 2.5, 3.5]
                for k in kicks:
                    drums.note(KICK, b0 + k, 0.25, 124 if in_hook else 116, exact=True)
                drums.note(SNARE, b0 + 2.0, 0.22, 122)
                drums.note(CLAP, b0 + 2.0, 0.2, 104)
                for i in range(8):
                    drums.note(CHH, b0 + i * 0.5, 0.09, 88 if i % 2 == 0 else 66)
                if in_hook or in_v2:
                    for j in range(3):
                        drums.note(CHH, b0 + 1.5 + j * (0.5 / 3.0), 0.07, 74 + j * 8)
                    if bar % 2 == 1:
                        for j in range(4):
                            drums.note(CHH, b0 + 3.5 + j * 0.125, 0.07, 76 + j * 6)
                drums.note(OHH, b0 + 0.5, 0.22, 78)
            else:
                # Swung boom-bap / boom-trap / lofi (88-110 BPM): snare on 2 & 4
                kicks = [0.0, 0.75, 2.25, 2.5] if bar % 2 == 0 else [0.0, 1.75, 2.25, 3.5]
                for k in kicks:
                    drums.note(KICK, b0 + k, 0.25, 122 if in_hook else 114, exact=True)
                drums.note(SNARE, b0 + 1.0, 0.22, 118 if in_hook else 110)
                drums.note(SNARE, b0 + 3.0, 0.22, 120 if in_hook else 112)
                if in_hook or in_v1:
                    drums.note(CLAP, b0 + 1.0, 0.18, 96 if in_hook else 82)
                    drums.note(CLAP, b0 + 3.0, 0.18, 98 if in_hook else 84)
                elif in_v2:
                    drums.note(RIM, b0 + 1.0, 0.16, 94)
                    drums.note(RIM, b0 + 3.0, 0.16, 96)
                for i in range(8):
                    sw = 0.048 if i % 2 == 1 else 0.0
                    drums.note(CHH, b0 + i * 0.5 + sw, 0.1, 86 if i % 2 == 0 else 64)
                if in_hook and style in ("boomtrap", "boombap"):
                    for j in range(3):
                        drums.note(CHH, b0 + 1.5 + j * (0.5 / 3.0), 0.08, 72 + j * 8)
                drums.note(OHH, b0 + 3.5 if not in_hook else b0 + 0.5, 0.24, 76)
            if in_hook and bar % 4 == 0:
                drums.note(CRASH, b0, 0.5, 104)

        # --- 808 SUB BASS (with real pitch-bend slides on drill & trap!) ---
        if not in_intro and not in_brk:
            if style == "drill":
                sub808.note(r808, b0 + 0.0, 1.4, 122)
                sub808.note(r808, b0 + 1.5, 1.2, 118)
                if bar % 2 == 1:
                    sub808.note(r808 + 12, b0 + 2.75, 0.5, 116)
                    sub808.bend_slide(b0 + 2.75, 0.45, 0, -4096, steps=6)
                    sub808.note(r808 + 7, b0 + 3.35, 0.55, 114)
                    sub808.bend_slide(b0 + 3.35, 0.5, 0, 2800, steps=6)
                    sub808.pitch_bend(0, b0 + 3.92)
                else:
                    sub808.note(r808, b0 + 3.5, 0.45, 114)
            elif style == "trap":
                sub808.note(r808, b0 + 0.0, 0.7, 122)
                sub808.note(r808, b0 + 0.75, 1.6, 116)
                sub808.note(r808 + (12 if bar % 2 == 1 else 0), b0 + 2.5, 0.7, 118)
                sub808.note(r808 + 7, b0 + 3.25, 0.65, 112)
            else:
                if bar % 2 == 0:
                    sub808.note(r808, b0 + 0.0, 0.7, 120)
                    sub808.note(r808, b0 + 0.75, 1.3, 112)
                    sub808.note(r808, b0 + 2.25, 0.22, 104)
                    sub808.note(r808 + 12, b0 + 2.5, 0.45, 110)
                    sub808.note(r808, b0 + 3.0, 0.9, 114)
                else:
                    sub808.note(r808, b0 + 0.0, 1.5, 120)
                    sub808.note(r808, b0 + 1.75, 0.45, 110)
                    sub808.note(r808, b0 + 2.25, 1.1, 116)
                    sub808.note(r808 + 7, b0 + 3.5, 0.45, 108)
        elif in_brk:
            sub808.note(r808, b0, 3.6, 100)

        # --- KEYS (Rhodes / Dark Lo-Fi Piano) ---
        if style == "drill":
            # Haunting minor drill piano arpeggio
            notes = [note_num(x) + 12 for x in k_ch[:4]]
            for s in range(8):
                keys.note(notes[s % len(notes)], b0 + s * 0.5, 0.45, 78 if (in_v1 or in_v2) else 88)
        elif in_intro or in_brk or in_out:
            keys.chord(k_ch, b0 + 0.0, 2.75, 84, strum=0.04)
            keys.chord(k_ch[1:], b0 + 2.75, 1.15, 74, strum=0.03)
        elif in_v1 or in_v2:
            keys.chord(k_ch, b0 + 0.0, 1.4, 82, strum=0.03)
            keys.chord(k_ch[1:], b0 + 1.75, 0.7, 72, strum=0.02)
            keys.chord(k_ch, b0 + 2.5, 1.35, 80, strum=0.03)
        else:
            keys.chord(k_ch, b0 + 0.0, 1.75, 92, strum=0.03)
            keys.chord(k_ch, b0 + 2.0, 1.85, 90, strum=0.03)

        # --- STUDIO HORNS / BRASS STABS (kept clear of verse vocal midrange!) ---
        if in_hook:
            brass.chord(b_ch, b0 + 0.0, 0.65, 112)
            brass.chord(b_ch, b0 + 2.75, 0.85, 114)
        elif in_v2 and bar % 4 == 0:
            brass.chord(b_ch, b0 + 0.0, 0.5, 92)

        # --- STUDIO STRINGS ---
        if in_intro or in_brk or in_h2:
            strings.chord([note_num(n) + 12 for n in b_ch], b0, 3.9, 78 if in_h2 else 72)

        # --- SUBTLE HOOK SYNTH MOTIF (hooks only, leaves verses open for rap vocals!) ---
        if in_hook and bar % 4 == 0:
            for pn, st, dur, vel in hook_lead:
                lead.note(pn, b0 + st, dur * 0.9, vel - 6 + (6 if in_h2 else 0))

    write_midi(out_path, title, bpm, [drums, sub808, keys, brass, lead, strings])


def compose_hiphop_brzeszcze_midnight(out_path: str) -> None:
    """88 BPM, A minor, 44 bars — Boom-trap hybrid locked to Pezet 'Top 5' vocals."""
    prog = [
        (33, ["A2", "C3", "E3", "G3", "B3"], ["A3", "C4", "E4"]),
        (29, ["F2", "A2", "C3", "E3", "G3"], ["F3", "A3", "C4"]),
        (26, ["D2", "F2", "A2", "C3", "E3"], ["D3", "F3", "A3"]),
        (28, ["E2", "G#2", "B2", "D3", "F3"], ["E3", "G#3", "B3"]),
    ]
    hook = [
        ("E5", 0.0, 0.75, 98), ("C5", 0.75, 0.5, 94), ("D5", 1.25, 0.25, 90), ("E5", 1.5, 0.75, 102),
        ("G5", 2.25, 0.75, 104), ("E5", 3.0, 0.75, 96),
        ("F5", 4.0, 0.75, 100), ("E5", 4.75, 0.5, 96), ("C5", 5.25, 0.75, 94), ("A4", 6.0, 1.5, 96),
        ("D5", 8.0, 0.75, 98), ("E5", 8.75, 0.5, 96), ("F5", 9.25, 0.75, 102), ("E5", 10.0, 0.5, 94),
        ("C5", 11.0, 0.75, 96), ("B4", 12.0, 1.0, 98), ("E5", 13.0, 0.5, 100), ("G#5", 14.0, 1.25, 106),
    ]
    _build_hiphop_song(out_path, "Brzeszcze Midnight (Hip-Hop)", 88.0, 44, prog, hook, "boomtrap", 401)


def compose_hiphop_nitro_asphalt(out_path: str) -> None:
    """126 BPM, D minor, 64 bars — Hard dark street trap locked to Pezet 'Nitro' vocals."""
    prog = [
        (38, ["D3", "F3", "A3", "C4"], ["D4", "F4", "A4"]),
        (34, ["Bb2", "D3", "F3", "A3"], ["Bb3", "D4", "F4"]),
        (31, ["G2", "Bb2", "D3", "F3"], ["G3", "Bb3", "D4"]),
        (33, ["A2", "C#3", "E3", "G3"], ["A3", "C#4", "E4"]),
    ]
    hook = [
        ("A5", 0.0, 0.75, 102), ("F5", 0.75, 0.75, 98), ("G5", 1.5, 0.5, 96), ("A5", 2.0, 1.25, 106),
        ("Bb5", 4.0, 1.0, 104), ("A5", 5.0, 0.75, 100), ("F5", 5.75, 1.25, 98),
        ("G5", 8.0, 0.75, 100), ("A5", 8.75, 0.75, 102), ("Bb5", 9.5, 1.5, 106),
        ("A5", 12.0, 1.0, 104), ("G5", 13.0, 0.5, 98), ("E5", 13.5, 1.5, 102),
    ]
    _build_hiphop_song(out_path, "Nitro Asphalt (Hip-Hop)", 126.0, 64, prog, hook, "trap", 411)


def compose_hiphop_silesia_drill(out_path: str) -> None:
    """140 BPM, A minor, 68 bars — Sliding-808 Polish street drill locked to Taco 'Tramwaje' vocals."""
    prog = [
        (33, ["A2", "C3", "E3", "F3"], ["A3", "C4", "E4"]),
        (33, ["A2", "C3", "E3", "G3"], ["A3", "C4", "G4"]),
        (29, ["F2", "A2", "C3", "E3"], ["F3", "A3", "C4"]),
        (28, ["E2", "G#2", "B2", "E3"], ["E3", "G#3", "B3"]),
    ]
    hook = [
        ("E5", 0.0, 0.75, 100), ("F5", 0.75, 0.75, 104), ("E5", 1.5, 1.0, 98), ("C5", 2.5, 1.5, 96),
        ("E5", 4.0, 0.75, 100), ("G5", 4.75, 0.75, 104), ("E5", 5.5, 1.5, 100),
        ("F5", 8.0, 1.0, 102), ("E5", 9.0, 1.0, 98), ("C5", 10.0, 1.5, 96),
        ("B4", 12.0, 1.0, 100), ("E5", 13.0, 1.0, 104), ("G#5", 14.0, 1.5, 106),
    ]
    _build_hiphop_song(out_path, "Silesia Drill (Hip-Hop)", 140.0, 68, prog, hook, "drill", 421)


def compose_hiphop_kopalnia_bars(out_path: str) -> None:
    """110 BPM, D minor, 56 bars — Gritty street boom-bap locked to Quebonafide 'Północ Południe' vocals."""
    prog = [
        (38, ["D3", "F3", "A3", "C4", "E4"], ["D4", "F4", "A4"]),
        (36, ["C3", "E3", "G3", "B3", "D4"], ["C4", "E4", "G4"]),
        (34, ["Bb2", "D3", "F3", "A3", "C4"], ["Bb3", "D4", "F4"]),
        (33, ["A2", "C#3", "E3", "G3", "Bb3"], ["A3", "C#4", "E4"]),
    ]
    hook = [
        ("D5", 0.0, 0.75, 100), ("F5", 0.75, 0.5, 98), ("A5", 1.25, 1.0, 106), ("G5", 2.25, 1.25, 100),
        ("E5", 4.0, 0.75, 98), ("G5", 4.75, 0.75, 102), ("C6", 5.5, 1.5, 106),
        ("Bb5", 8.0, 0.75, 102), ("A5", 8.75, 0.75, 100), ("F5", 9.5, 1.5, 98),
        ("E5", 12.0, 1.0, 100), ("G5", 13.0, 0.75, 102), ("A5", 13.75, 1.5, 106),
    ]
    _build_hiphop_song(out_path, "Kopalnia Bars (Hip-Hop)", 110.0, 56, prog, hook, "boombap", 431)


def compose_hiphop_latarnie_drift(out_path: str) -> None:
    """91 BPM, D minor, 48 bars — Late-night atmospheric jazz-rap locked to Taco 'Latarnie' vocals."""
    prog = [
        (38, ["D3", "F3", "A3", "C4", "E4"], ["D4", "F4", "A4"]),
        (31, ["G2", "Bb2", "D3", "F3", "A3"], ["G3", "Bb3", "D4"]),
        (34, ["Bb2", "D3", "F3", "A3", "C4"], ["Bb3", "D4", "F4"]),
        (33, ["A2", "C#3", "E3", "G3", "B3"], ["A3", "C#4", "E4"]),
    ]
    hook = [
        ("A5", 0.0, 1.0, 96), ("G5", 1.0, 0.5, 94), ("F5", 1.5, 1.0, 98), ("E5", 2.5, 1.25, 94),
        ("D5", 4.0, 1.0, 96), ("F5", 5.0, 1.0, 98), ("G5", 6.0, 1.5, 100),
        ("F5", 8.0, 1.0, 98), ("E5", 9.0, 0.5, 94), ("D5", 9.5, 1.5, 96),
        ("C#5", 12.0, 1.0, 96), ("E5", 13.0, 1.0, 100), ("A5", 14.0, 1.5, 102),
    ]
    _build_hiphop_song(out_path, "Latarnie Drift (Hip-Hop)", 91.0, 48, prog, hook, "lofi", 441)


ALL_JOBS = [
    # EDM (5)
    ("edm_neon_apex.mid", compose_edm_neon_apex),
    ("edm_nitro_velvet.mid", compose_edm_nitro_velvet),
    ("edm_autobahn_pulse.mid", compose_edm_autobahn_pulse),
    ("edm_solar_drift.mid", compose_edm_solar_drift),
    ("edm_hyper_slipstream.mid", compose_edm_hyper_slipstream),
    # Nu-Metal (5)
    ("numetal_redline_static.mid", compose_numetal_redline_static),
    ("numetal_iron_pistons.mid", compose_numetal_iron_pistons),
    ("numetal_shattered_glass.mid", compose_numetal_shattered_glass),
    ("numetal_black_exhaust.mid", compose_numetal_black_exhaust),
    ("numetal_zero_traction.mid", compose_numetal_zero_traction),
    # Hard Rock (5)
    ("hardrock_tarmac_overdrive.mid", compose_hardrock_tarmac_overdrive),
    ("hardrock_pistons_and_chrome.mid", compose_hardrock_pistons_and_chrome),
    ("hardrock_midnight_highway.mid", compose_hardrock_midnight_highway),
    ("hardrock_red_clay_fury.mid", compose_hardrock_red_clay_fury),
    ("hardrock_full_throttle_anthem.mid", compose_hardrock_full_throttle_anthem),
    # Hip-Hop (5)
    ("hiphop_brzeszcze_midnight.mid", compose_hiphop_brzeszcze_midnight),
    ("hiphop_nitro_asphalt.mid", compose_hiphop_nitro_asphalt),
    ("hiphop_silesia_drill.mid", compose_hiphop_silesia_drill),
    ("hiphop_kopalnia_bars.mid", compose_hiphop_kopalnia_bars),
    ("hiphop_latarnie_drift.mid", compose_hiphop_latarnie_drift),
]


def main() -> None:
    root = os.path.dirname(os.path.abspath(__file__))
    midi_dir = os.path.join(root, "midi")
    os.makedirs(midi_dir, exist_ok=True)
    for fname, fn in ALL_JOBS:
        out = os.path.join(midi_dir, fname)
        fn(out)
        print(f"Wrote {out} ({os.path.getsize(out)} bytes)")
    print(f"Total MIDI tracks generated: {len(ALL_JOBS)}")


if __name__ == "__main__":
    main()
