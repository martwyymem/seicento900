#!/usr/bin/env python3
"""Compose 4 original full-length multi-track racing soundtrack pieces as Standard MIDI Files (Type 1)
for production and bouncing in Apple Logic Pro Creator Studio.

Genres:
  1. EDM       — "Neon Apex"            (128 BPM, F minor, 64 bars ~ 2:00)
  2. Nu-Metal  — "Redline Static"       (102 BPM, Drop D / D minor, 56 bars ~ 2:12)
  3. Hard Rock — "Tarmac Overdrive"     (136 BPM, E minor, 68 bars ~ 2:00)
  4. Hip-Hop   — "Brzeszcze Midnight"   ( 94 BPM, C minor, 48 bars ~ 2:02)

Pure Python stdlib (no third-party MIDI dependencies). Outputs to tools/music/midi/*.mid.
"""
from __future__ import annotations

import os
import struct
from dataclasses import dataclass, field

PPQ = 480  # ticks per quarter note (standard high-res DAW grid)

# General MIDI Drum Map (Channel 10 -> zero-indexed channel 9, matches Logic Drum Kit/Machine Designer)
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


def note_num(name: str) -> int:
    """Scientific pitch notation: C4 = 60 (Logic shows C3)."""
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
    volume: int = 105  # CC7 0..127
    pan: int = 64  # CC10 0..127
    reverb: int = 24  # CC91 0..127
    events: list[tuple[int, int, bytes]] = field(default_factory=list)
    _order: int = 0

    def _add(self, tick: int, data: bytes, priority: int = 10) -> None:
        self._order += 1
        self.events.append((max(0, tick), priority * 1_000_000 + self._order, data))

    def note(self, pitch: int | str, start_beat: float, dur_beat: float, vel: int = 96) -> None:
        p = note_num(pitch) if isinstance(pitch, str) else int(pitch)
        p = max(0, min(127, p))
        v = max(1, min(127, int(vel)))
        t0 = round(start_beat * PPQ)
        t1 = max(t0 + 10, round((start_beat + dur_beat) * PPQ))
        self._add(t0, bytes([0x90 | self.channel, p, v]), priority=5)
        self._add(t1, bytes([0x80 | self.channel, p, 0]), priority=3)

    def chord(self, pitches: list[int | str], start_beat: float, dur_beat: float, vel: int = 86, strum: float = 0.0) -> None:
        for i, p in enumerate(pitches):
            self.note(p, start_beat + i * strum, max(0.05, dur_beat - i * strum), vel + (i % 2) * 3 - 2)

    def cc(self, controller: int, value: int, beat: float) -> None:
        self._add(round(beat * PPQ), bytes([0xB0 | self.channel, controller & 0x7F, max(0, min(127, int(value)))]), priority=2)

    def pitch_bend(self, bend_14: int, beat: float) -> None:
        # bend_14: -8192 .. +8191, center = 8192
        val = max(0, min(16383, 8192 + int(bend_14)))
        self._add(round(beat * PPQ), bytes([0xE0 | self.channel, val & 0x7F, (val >> 7) & 0x7F]), priority=4)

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
    # Tempo / meta track (Track 0)
    meta = bytearray()
    tb = title.encode("ascii", "replace")
    meta.extend(b"\x00\xFF\x03" + _vlq(len(tb)) + tb)
    # 4/4 time signature
    meta.extend(b"\x00\xFF\x58\x04\x04\x02\x18\x08")
    # Tempo in microseconds per quarter note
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


# ==============================================================================
# 1. EDM — "Neon Apex" (128 BPM, F minor, 64 bars = 120.0 s)
# ==============================================================================
def compose_edm(out_path: str) -> None:
    bpm = 128.0
    drums = MidiTrack("EDM Drums", channel=9, program=0, volume=114, pan=64, reverb=16)
    bass = MidiTrack("EDM Sub Acid Bass", channel=0, program=38, volume=108, pan=64, reverb=10)       # Synth Bass 1
    chords = MidiTrack("EDM Supersaw Chords", channel=1, program=81, volume=96, pan=56, reverb=42)    # Lead 2 (Sawtooth)
    lead = MidiTrack("EDM Anthem Lead", channel=2, program=80, volume=102, pan=72, reverb=46)         # Lead 1 (Square/Synth)
    arp = MidiTrack("EDM Pluck Arp", channel=3, program=88, volume=86, pan=48, reverb=50)             # Pad 1 / Pluck
    pad = MidiTrack("EDM Uplift Pad", channel=4, program=90, volume=78, pan=64, reverb=64)            # Polysynth Pad

    # Fm - Db - Ab - Eb (classic festival progressive/electro progression)
    prog = [
        ("F1", ["F3", "Ab3", "C4", "F4"], ["F4", "Ab4", "C5", "F5"]),
        ("Db1", ["Db3", "F3", "Ab3", "Db4"], ["Db4", "F4", "Ab4", "Db5"]),
        ("Ab1", ["Eb3", "Ab3", "C4", "Eb4"], ["Eb4", "Ab4", "C5", "Eb5"]),
        ("Eb1", ["Eb3", "G3", "Bb3", "Eb4"], ["Eb4", "G4", "Bb4", "Eb5"]),
    ]

    # Hook melody (8-bar phrase in F minor, energetic syncopated festival synth hook)
    lead_phrase = [
        # Bar 0 (Fm)
        ("C5", 0.0, 0.75, 108), ("Eb5", 0.75, 0.75, 112), ("F5", 1.5, 0.5, 118),
        ("Eb5", 2.0, 0.5, 104), ("C5", 2.5, 0.5, 102), ("Bb4", 3.0, 0.5, 100), ("Ab4", 3.5, 0.5, 106),
        # Bar 1 (Db)
        ("Ab4", 4.0, 0.75, 110), ("C5", 4.75, 0.75, 112), ("Db5", 5.5, 0.5, 116),
        ("C5", 6.0, 0.75, 106), ("Ab4", 6.75, 0.75, 102), ("F4", 7.5, 0.5, 98),
        # Bar 2 (Ab)
        ("Eb5", 8.0, 0.75, 114), ("F5", 8.75, 0.75, 118), ("Ab5", 9.5, 1.0, 122),
        ("G5", 10.5, 0.5, 112), ("F5", 11.0, 0.5, 110), ("Eb5", 11.5, 0.5, 108),
        # Bar 3 (Eb)
        ("G5", 12.0, 0.75, 116), ("F5", 12.75, 0.75, 112), ("Eb5", 13.5, 1.0, 110),
        ("D5", 14.5, 0.5, 104), ("Eb5", 15.0, 0.5, 108), ("F5", 15.5, 0.5, 114),
    ]
    lead_phrase_b = [
        ("C5", 0.0, 0.5, 112), ("F5", 0.5, 0.5, 116), ("Eb5", 1.0, 0.5, 108), ("F5", 1.5, 0.5, 118),
        ("Ab5", 2.0, 1.0, 124), ("G5", 3.0, 0.5, 114), ("F5", 3.5, 0.5, 112),
        ("F5", 4.0, 0.75, 115), ("Eb5", 4.75, 0.75, 110), ("Db5", 5.5, 0.5, 112),
        ("C5", 6.0, 0.75, 108), ("Db5", 6.75, 0.75, 112), ("Eb5", 7.5, 0.5, 114),
        ("Eb5", 8.0, 0.5, 116), ("Ab5", 8.5, 0.75, 122), ("G5", 9.25, 0.75, 116),
        ("F5", 10.0, 0.5, 112), ("Eb5", 10.5, 0.5, 108), ("C5", 11.0, 1.0, 114),
        ("Bb4", 12.0, 0.75, 110), ("Eb5", 12.75, 0.75, 116), ("G5", 13.5, 1.0, 120),
        ("F5", 14.5, 0.5, 114), ("Eb5", 15.0, 0.5, 112), ("C5", 15.5, 0.5, 108),
    ]

    # Sections across 64 bars:
    # 0..7   : Intro (pulsing kick + filtered arp + pad)
    # 8..15  : Build 1 (claps, rising snare roll bars 12-15, filter sweep)
    # 16..31 : Drop 1 (full 4-on-floor, rolling sidechain bass, supersaw stabs, anthem lead)
    # 32..39 : Breakdown (pad + half-time arp + emotional chords)
    # 40..47 : Build 2 (accelerating snare roll + pitch riser feeling)
    # 48..59 : Drop 2 (max energy, octave lead + fuller hats + crash accents)
    # 60..63 : Outro (clean beat-out into seamless loop)
    for bar in range(64):
        b0 = bar * 4.0
        root, ch_lo, ch_hi = prog[bar % 4]
        rn = note_num(root)

        in_intro = bar < 8
        in_build1 = 8 <= bar < 16
        in_drop1 = 16 <= bar < 32
        in_break = 32 <= bar < 40
        in_build2 = 40 <= bar < 48
        in_drop2 = 48 <= bar < 60
        in_outro = bar >= 60

        # --- DRUMS ---
        if in_intro or in_drop1 or in_drop2 or in_outro:
            for beat in range(4):
                drums.note(KICK, b0 + beat, 0.25, 122 if (in_drop1 or in_drop2) else 108)
        if in_drop1 or in_drop2 or (in_intro and bar >= 4) or in_outro:
            drums.note(CLAP, b0 + 1.0, 0.2, 112 if (in_drop1 or in_drop2) else 94)
            drums.note(CLAP, b0 + 3.0, 0.2, 114 if (in_drop1 or in_drop2) else 96)
            if in_drop1 or in_drop2:
                drums.note(SNARE, b0 + 1.0, 0.18, 92)
                drums.note(SNARE, b0 + 3.0, 0.18, 95)
        if in_drop1 or in_drop2 or in_outro:
            for beat in range(4):
                drums.note(OHH, b0 + beat + 0.5, 0.25, 96 if in_drop2 else 88)
                drums.note(CHH, b0 + beat + 0.25, 0.12, 62)
                drums.note(CHH, b0 + beat + 0.75, 0.12, 70)
        if (in_drop1 or in_drop2) and bar % 4 == 0:
            drums.note(CRASH, b0, 0.5, 116)
        if in_drop2 and bar % 8 == 4:
            drums.note(CRASH2, b0, 0.5, 112)
        # Build snare rolls
        if in_build1 or in_build2:
            rel = bar - (8 if in_build1 else 40)
            if rel < 4:
                for beat in range(4):
                    drums.note(KICK, b0 + beat, 0.22, 102 + rel * 4)
                    drums.note(CHH, b0 + beat + 0.5, 0.15, 76 + rel * 4)
                drums.note(SNARE, b0 + 1.0, 0.18, 88 + rel * 5)
                drums.note(SNARE, b0 + 3.0, 0.18, 92 + rel * 5)
            elif rel < 6:
                for i in range(8):
                    drums.note(SNARE, b0 + i * 0.5, 0.14, 78 + rel * 5 + i * 2)
                    if i % 2 == 0:
                        drums.note(KICK, b0 + i * 0.5, 0.18, 108)
            elif rel == 6:
                for i in range(16):
                    drums.note(SNARE, b0 + i * 0.25, 0.1, 72 + i * 3)
            else:  # rel == 7: frantic 16th roll into 1-beat silence drop!
                for i in range(12):
                    drums.note(SNARE, b0 + i * 0.25, 0.08, 92 + i * 2)
                    drums.note(CLAP, b0 + i * 0.25, 0.08, 84 + i * 2)
                drums.note(CRASH, b0 + 3.0, 0.25, 105)
        # Drop fills every 8 bars
        if (in_drop1 or in_drop2) and bar % 8 == 7:
            for i, tom in enumerate([TOM_HI, TOM_MID, TOM_LO, TOM_FL]):
                drums.note(tom, b0 + 3.0 + i * 0.25, 0.18, 100 + i * 5)

        # --- BASS (driving off-beat rolling 16ths for sidechain pump feel) ---
        if in_drop1 or in_drop2 or (in_intro and bar >= 4) or in_outro:
            pattern = [
                (0.5, 0.35, 106, 0), (0.75, 0.2, 88, 12),
                (1.25, 0.2, 92, 0), (1.5, 0.35, 112, 0), (1.75, 0.2, 94, 12),
                (2.5, 0.35, 108, 0), (2.75, 0.2, 90, 12),
                (3.25, 0.2, 96, 0), (3.5, 0.35, 114, 0), (3.75, 0.2, 98, 7 if bar % 4 == 3 else 12),
            ]
            for off, dur, vel, oct_add in pattern:
                v = vel if (in_drop1 or in_drop2) else vel - 16
                bass.note(rn + 12 + oct_add, b0 + off, dur, v)
        elif in_build1 or in_build2:
            rel = bar - (8 if in_build1 else 40)
            if rel < 7:
                for i in range(8):
                    bass.note(rn + 12, b0 + i * 0.5, 0.3, 80 + rel * 5)

        # --- SUPERSAW CHORDS (syncopated festival stabs in drops, sustained in break/build) ---
        if in_drop1 or in_drop2:
            stabs = [(0.0, 0.65, 102), (0.75, 0.6, 98), (1.5, 0.45, 104), (2.25, 0.6, 100), (3.0, 0.45, 96), (3.5, 0.4, 104)]
            for off, dur, vel in stabs:
                chords.chord(ch_lo, b0 + off, dur, vel if in_drop2 else vel - 6)
        elif in_break or in_build1 or in_build2:
            chords.chord(ch_lo, b0, 3.85, 76 if in_break else 88)

        # --- ARPEGGIO (16th-note shimmering synth arpeggio) ---
        if in_intro or in_build1 or in_break or in_build2 or in_drop2 or in_outro:
            arp_notes = ch_hi + [ch_hi[2], ch_hi[1]]
            steps = 8 if in_break else 16
            step_len = 4.0 / steps
            for s in range(steps):
                vel = 68 + (s % 4) * 7
                if in_build1 or in_build2:
                    vel += 10
                if in_outro:
                    vel -= (bar - 60) * 6
                arp.note(arp_notes[s % len(arp_notes)], b0 + s * step_len, step_len * 0.72, vel)

        # --- UPLIFT PAD ---
        if in_intro or in_break or in_build1 or in_build2:
            pad.chord(ch_lo[:3], b0, 3.9, 72 if in_break else 64)

        # --- ANTHEM LEAD (Drops 1 & 2, doubled octave in Drop 2) ---
        if in_drop1 or in_drop2:
            rel4 = bar % 4
            if rel4 == 0:
                phrase = lead_phrase if (bar // 4) % 2 == 0 else lead_phrase_b
                for pname, st, dur, vel in phrase:
                    lead.note(pname, b0 + st, dur * 0.92, vel)
                    if in_drop2:
                        lead.note(note_num(pname) - 12, b0 + st, dur * 0.9, vel - 18)

        # Filter / modulation expression sweeps on builds
        if in_build1 or in_build2:
            rel = bar - (8 if in_build1 else 40)
            chords.cc(74, 48 + rel * 10, b0)
            arp.cc(74, 52 + rel * 10, b0)
        elif in_drop1 or in_drop2:
            chords.cc(74, 120, b0)
            arp.cc(74, 118, b0)
        elif in_break:
            chords.cc(74, 62, b0)
            arp.cc(74, 70, b0)

    write_midi(out_path, "Neon Apex (EDM)", bpm, [drums, bass, chords, lead, arp, pad])


# ==============================================================================
# 2. NU-METAL — "Redline Static" (102 BPM, Drop D / D minor, 56 bars ~ 2:12)
# ==============================================================================
def compose_numetal(out_path: str) -> None:
    bpm = 102.0
    drums = MidiTrack("NuMetal Heavy Drums", channel=9, program=0, volume=116, pan=64, reverb=22)
    gtr_l = MidiTrack("NuMetal DropD Rhythm L", channel=0, program=30, volume=112, pan=24, reverb=16)  # Distortion Guitar
    gtr_r = MidiTrack("NuMetal DropD Rhythm R", channel=1, program=30, volume=112, pan=104, reverb=16) # Double-tracked
    bass = MidiTrack("NuMetal Heavy Bass", channel=2, program=34, volume=108, pan=64, reverb=8)        # Picked Electric Bass
    lead = MidiTrack("NuMetal Octave Lead", channel=3, program=29, volume=96, pan=64, reverb=34)       # Overdriven Guitar
    fx = MidiTrack("NuMetal Dark Synth", channel=4, program=89, volume=82, pan=64, reverb=54)          # Warm/Dark Pad/FX

    def drop_power(root_midi: int) -> list[int]:
        # Drop-D power chord: root + 5th + octave (D2=38, A2=45, D3=50)
        return [root_midi, root_midi + 7, root_midi + 12]

    # Main bounce Nu-Metal riff (2-bar syncopated Drop-D chug: D - D - F - D - Eb - C - D)
    # Format: (beat_offset, dur, root_midi, vel, accented)
    main_riff_2bar = [
        (0.0, 0.35, 38, 122, True), (0.5, 0.22, 38, 92, False), (0.75, 0.22, 38, 96, False),
        (1.0, 0.42, 41, 118, True), (1.5, 0.22, 38, 94, False), (1.75, 0.22, 38, 96, False),
        (2.0, 0.45, 39, 120, True), (2.5, 0.42, 38, 110, True),
        (3.0, 0.22, 38, 94, False), (3.25, 0.22, 38, 98, False), (3.5, 0.42, 36, 116, True),
        # Bar 2
        (4.0, 0.35, 38, 122, True), (4.5, 0.22, 38, 92, False), (4.75, 0.22, 38, 96, False),
        (5.0, 0.42, 43, 120, True), (5.5, 0.42, 41, 114, True),
        (6.0, 0.45, 39, 122, True), (6.5, 0.22, 38, 94, False), (6.75, 0.22, 38, 98, False),
        (7.0, 0.45, 41, 116, True), (7.5, 0.45, 39, 120, True),
    ]

    # Chorus chords (huge anthemic Linkin Park / Deftones power wall: Dm - Bb - F - C)
    chorus_roots = [38, 34, 41, 36]
    # Octave lead melody over chorus (D4..F5)
    chorus_octaves = [
        # Bar 0 (Dm)
        (62, 0.0, 1.5, 108), (65, 1.5, 1.0, 112), (64, 2.5, 1.5, 106),
        # Bar 1 (Bb)
        (62, 4.0, 1.5, 108), (65, 5.5, 1.0, 114), (69, 6.5, 1.5, 118),
        # Bar 2 (F)
        (67, 8.0, 1.0, 112), (65, 9.0, 1.0, 110), (64, 10.0, 1.0, 108), (62, 11.0, 1.0, 106),
        # Bar 3 (C)
        (64, 12.0, 1.5, 114), (67, 13.5, 1.0, 116), (65, 14.5, 1.5, 112),
    ]

    # Sections across 56 bars:
    # 0..3   : Eerie dark synth + filtered guitar riff intro
    # 4..11  : Main Drop-D bounce riff (full band explodes at bar 4)
    # 12..19 : Verse 1 (tight hip-hop-influenced nu-metal groove, choppy muted guitar + heavy bass)
    # 20..27 : Chorus 1 (huge power chord wall + high octave guitar + crashing drums)
    # 28..35 : Verse 2 (driving syncopated riff + eerie synth stabs)
    # 36..43 : Breakdown (crushing half-time Drop-D chug + double kicks!)
    # 44..51 : Final Chorus (max intensity, double-crash + soaring octaves)
    # 52..55 : Outro Riff Slam (heavy riff ending on crushing D power chord)
    for bar in range(56):
        b0 = bar * 4.0
        in_intro = bar < 4
        in_riff = (4 <= bar < 12) or (52 <= bar < 56)
        in_verse = (12 <= bar < 20) or (28 <= bar < 36)
        in_chorus = (20 <= bar < 28) or (44 <= bar < 52)
        in_break = 36 <= bar < 44

        # --- DRUMS ---
        if in_intro:
            if bar >= 2:
                for beat in range(4):
                    drums.note(CHH, b0 + beat, 0.15, 76)
                    drums.note(CHH, b0 + beat + 0.5, 0.15, 64)
                if bar == 3:
                    for i in range(4):
                        drums.note(SNARE, b0 + 2.0 + i * 0.5, 0.2, 92 + i * 8)
                    drums.note(TOM_LO, b0 + 3.5, 0.25, 112)
        elif in_riff:
            if bar % 2 == 0:
                drums.note(CRASH, b0, 0.5, 120)
            for beat in range(4):
                drums.note(OHH, b0 + beat, 0.25, 96)
                drums.note(OHH, b0 + beat + 0.5, 0.2, 82)
            # Punchy nu-metal kick syncopation matching Drop-D riff
            for k in [0.0, 0.75, 1.5, 2.0, 3.25]:
                drums.note(KICK, b0 + k, 0.22, 120)
            drums.note(SNARE, b0 + 1.0, 0.22, 122)
            drums.note(SNARE, b0 + 3.0, 0.22, 124)
            drums.note(SNARE, b0 + 2.75, 0.12, 68)  # ghost note
        elif in_verse:
            # Tight bounce hip-hop/nu-metal drum groove
            for i in range(8):
                drums.note(CHH, b0 + i * 0.5, 0.14, 88 if i % 2 == 0 else 68)
            for k in [0.0, 0.75, 2.0, 2.5]:
                drums.note(KICK, b0 + k, 0.22, 116)
            drums.note(SNARE, b0 + 1.0, 0.22, 118)
            drums.note(SNARE, b0 + 3.0, 0.22, 120)
            if bar % 4 == 3:
                drums.note(TOM_HI, b0 + 3.25, 0.16, 102)
                drums.note(TOM_MID, b0 + 3.5, 0.16, 108)
                drums.note(TOM_FL, b0 + 3.75, 0.18, 114)
        elif in_chorus:
            drums.note(CRASH if bar % 2 == 0 else CRASH2, b0, 0.5, 122)
            for beat in range(4):
                drums.note(RIDE if bar < 44 else CRASH, b0 + beat, 0.25, 102)
                drums.note(OHH, b0 + beat + 0.5, 0.22, 92)
            for k in [0.0, 0.5, 1.5, 2.0, 2.5, 3.5]:
                drums.note(KICK, b0 + k, 0.22, 122)
            drums.note(SNARE, b0 + 1.0, 0.24, 124)
            drums.note(SNARE, b0 + 3.0, 0.24, 126)
        elif in_break:
            # Crushing half-time breakdown (snare on beat 3, double-kick bursts!)
            drums.note(CRASH, b0, 0.5, 124)
            drums.note(RIDE_BELL, b0 + 1.0, 0.25, 104)
            drums.note(CRASH2, b0 + 2.0, 0.5, 122)
            drums.note(RIDE_BELL, b0 + 3.0, 0.25, 106)
            for k in [0.0, 0.25, 0.5, 1.25, 1.5, 2.75, 3.0, 3.25]:
                drums.note(KICK, b0 + k, 0.2, 124)
            drums.note(SNARE, b0 + 2.0, 0.28, 127)
            if bar == 43:
                for i in range(8):
                    drums.note(SNARE, b0 + 2.0 + i * 0.25, 0.12, 96 + i * 4)

        # --- GUITARS & BASS ---
        if in_intro:
            # Eerie sparse harmonics + dark pad
            fx.chord(["D3", "A3", "Eb4"], b0, 3.9, 76)
            lead.note("D5", b0 + 0.0, 0.7, 86)
            lead.note("Eb5", b0 + 1.5, 0.5, 82)
            lead.note("A4", b0 + 2.5, 1.2, 84)
            if bar >= 2:
                gtr_l.chord(drop_power(38), b0, 0.4, 96)
                gtr_r.chord(drop_power(38), b0 + 0.02, 0.4, 96)
        elif in_riff:
            if bar % 2 == 0:
                for off, dur, rm, vel, _acc in main_riff_2bar:
                    gtr_l.chord(drop_power(rm), b0 + off, dur, vel)
                    gtr_r.chord(drop_power(rm), b0 + off + 0.015, dur, vel - 2)
                    bass.note(rm - 12 if rm >= 40 else rm, b0 + off, dur, vel)
        elif in_verse:
            # Tight bass groove + palm-muted stabs + atmospheric synth
            v_root = 38 if bar % 4 < 3 else 36
            for off, dur, note_r, vel in [(0.0, 0.3, v_root, 114), (0.75, 0.25, v_root, 102), (1.5, 0.3, v_root + 3, 106),
                                          (2.0, 0.3, v_root, 112), (2.5, 0.25, v_root + 1, 104), (3.25, 0.35, v_root - 2, 108)]:
                bass.note(note_r, b0 + off, dur, vel)
                if off in (0.0, 2.0, 3.25):
                    gtr_l.chord(drop_power(note_r), b0 + off, 0.22, 106)
                    gtr_r.chord(drop_power(note_r), b0 + off + 0.015, 0.22, 104)
            if bar % 2 == 0:
                fx.chord(["D4", "F4", "A4"], b0, 3.8, 72)
            else:
                fx.chord(["C4", "Eb4", "G4"], b0, 3.8, 72)
            if bar >= 28:
                lead.note("D5", b0 + 0.5, 0.4, 92)
                lead.note("F5", b0 + 1.5, 0.4, 96)
                lead.note("Eb5", b0 + 2.5, 0.6, 94)
        elif in_chorus:
            cr = chorus_roots[bar % 4]
            # Heavy eighth-note chugging power chords
            for i in range(8):
                vel = 120 if i in (0, 3, 6) else 104
                gtr_l.chord(drop_power(cr), b0 + i * 0.5, 0.44, vel)
                gtr_r.chord(drop_power(cr), b0 + i * 0.5 + 0.015, 0.44, vel - 2)
                bass.note(cr, b0 + i * 0.5, 0.46, vel)
            if bar % 4 == 0:
                for p_oct, st, dur, vel in chorus_octaves:
                    lead.note(p_oct, b0 + st, dur * 0.94, vel)
                    lead.note(p_oct + 12, b0 + st, dur * 0.94, vel - 8)
            fx.chord([cr + 12, cr + 19, cr + 24], b0, 3.9, 78)
        elif in_break:
            # Heavy Drop-D breakdown chugs
            hits = [(0.0, 0.45, 38), (0.5, 0.35, 38), (1.25, 0.5, 39), (2.0, 0.6, 38), (2.75, 0.3, 38), (3.25, 0.55, 36 if bar % 2 == 1 else 41)]
            for off, dur, rm in hits:
                gtr_l.chord(drop_power(rm), b0 + off, dur, 126)
                gtr_r.chord(drop_power(rm), b0 + off + 0.015, dur, 124)
                bass.note(rm, b0 + off, dur, 124)
            fx.note("D4", b0, 3.8, 78)
            fx.note("Eb4", b0, 3.8, 72)

    # Final ringing hit at bar 56 beat 0
    gtr_l.chord(drop_power(38), 55 * 4.0 + 3.5, 1.5, 126)
    gtr_r.chord(drop_power(38), 55 * 4.0 + 3.515, 1.5, 126)
    bass.note(38, 55 * 4.0 + 3.5, 1.5, 124)
    drums.note(CRASH, 55 * 4.0 + 3.5, 0.6, 126)
    drums.note(KICK, 55 * 4.0 + 3.5, 0.3, 126)

    write_midi(out_path, "Redline Static (Nu-Metal)", bpm, [drums, gtr_l, gtr_r, bass, lead, fx])


# ==============================================================================
# 3. HARD ROCK — "Tarmac Overdrive" (136 BPM, E minor, 68 bars ~ 2:00)
# ==============================================================================
def compose_hardrock(out_path: str) -> None:
    bpm = 136.0
    drums = MidiTrack("HardRock Live Drums", channel=9, program=0, volume=114, pan=64, reverb=26)
    rhythm = MidiTrack("HardRock Crunch Guitar", channel=0, program=29, volume=110, pan=34, reverb=22)  # Overdriven Guitar
    lead = MidiTrack("HardRock Lead Guitar", channel=1, program=30, volume=106, pan=92, reverb=32)     # Distortion Guitar
    bass = MidiTrack("HardRock Driving Bass", channel=2, program=33, volume=108, pan=64, reverb=10)    # Fingered Electric Bass
    organ = MidiTrack("HardRock Hammond Organ", channel=3, program=18, volume=86, pan=52, reverb=36)   # Rock Organ

    def p5(root: int) -> list[int]:
        return [root, root + 7, root + 12]

    # Classic driving E-minor hard-rock riff (2 bars, AC/DC / Motorhead / Foo Fighters energy)
    # E2=40, G2=43, A2=45, B2=47, D3=50, E3=52
    rock_riff_2bar = [
        (0.0, 0.45, 40, 120), (0.5, 0.45, 40, 108), (1.0, 0.45, 43, 116), (1.5, 0.45, 45, 118),
        (2.0, 0.45, 40, 116), (2.5, 0.45, 40, 106), (3.0, 0.5, 47, 120), (3.5, 0.45, 45, 114),
        (4.0, 0.45, 40, 120), (4.5, 0.45, 40, 108), (5.0, 0.45, 50, 122), (5.5, 0.45, 47, 116),
        (6.0, 0.5, 45, 118), (6.5, 0.45, 43, 114), (7.0, 0.45, 45, 116), (7.5, 0.45, 43, 112),
    ]

    # Chorus: Em - C - G - D (classic roaring stadium rock chorus)
    chorus_chords = [
        (40, ["E3", "G3", "B3", "E4"]),
        (36, ["C3", "E3", "G3", "C4"]),
        (43, ["G3", "B3", "D4", "G4"]),
        (38, ["D3", "F#3", "A3", "D4"]),
    ]

    # 8-bar E-minor pentatonic / Dorian guitar solo (bars 40..47)
    solo_notes = [
        # Bars 0-1
        ("E5", 0.0, 0.75, 118), ("G5", 0.75, 0.75, 120), ("A5", 1.5, 0.5, 122), ("B5", 2.0, 1.0, 125),
        ("A5", 3.0, 0.5, 116), ("G5", 3.5, 0.5, 114),
        ("E5", 4.0, 0.5, 116), ("D5", 4.5, 0.5, 112), ("E5", 5.0, 0.5, 118), ("G5", 5.5, 0.5, 116),
        ("A5", 6.0, 0.75, 122), ("G5", 6.75, 0.5, 116), ("E5", 7.25, 0.75, 114),
        # Bars 2-3 (faster blues-rock licks)
        ("B4", 8.0, 0.25, 110), ("D5", 8.25, 0.25, 112), ("E5", 8.5, 0.5, 118), ("G5", 9.0, 0.5, 120),
        ("A5", 9.5, 0.25, 122), ("Bb5", 9.75, 0.25, 124), ("A5", 10.0, 0.5, 120), ("G5", 10.5, 0.5, 116),
        ("E5", 11.0, 1.0, 118),
        ("D5", 12.0, 0.5, 114), ("E5", 12.5, 0.5, 116), ("G5", 13.0, 0.5, 118), ("A5", 13.5, 0.5, 120),
        ("B5", 14.0, 1.5, 126), ("D6", 15.5, 0.5, 124),
        # Bars 4-7 (climax climbing into E6)
        ("E6", 16.0, 1.5, 127), ("D6", 17.5, 0.5, 122), ("B5", 18.0, 0.5, 118), ("A5", 18.5, 0.5, 116),
        ("G5", 19.0, 0.5, 116), ("A5", 19.5, 0.5, 120),
        ("B5", 20.0, 0.5, 122), ("A5", 20.5, 0.5, 118), ("G5", 21.0, 0.5, 116), ("E5", 21.5, 0.5, 114),
        ("D5", 22.0, 0.5, 112), ("E5", 22.5, 0.5, 116), ("G5", 23.0, 1.0, 120),
        ("A5", 24.0, 0.5, 120), ("B5", 24.5, 0.5, 122), ("D6", 25.0, 0.5, 124), ("B5", 25.5, 0.5, 120),
        ("A5", 26.0, 0.5, 118), ("G5", 26.5, 0.5, 116), ("E5", 27.0, 1.0, 120),
        ("B5", 28.0, 0.75, 124), ("A5", 28.75, 0.75, 120), ("G5", 29.5, 0.5, 118),
        ("F#5", 30.0, 0.75, 120), ("G5", 30.75, 0.5, 122), ("B5", 31.25, 0.75, 125),
    ]

    # Sections across 68 bars:
    # 0..3   : Guitar + hi-hat count intro
    # 4..11  : Main Rock Riff (full band)
    # 12..19 : Verse 1 (tight driving chug + organ swells)
    # 20..23 : Pre-Chorus (C - D climbing anticipation)
    # 24..31 : Chorus 1 (anthem Em-C-G-D)
    # 32..39 : Verse 2 / Riff return
    # 40..47 : Blistering Lead Guitar Solo over Chorus progression!
    # 48..51 : Pre-Chorus Drum Build
    # 52..59 : Final Chorus (full throttle + harmony lead)
    # 60..67 : Outro Riff & Big Rock Ending
    for bar in range(68):
        b0 = bar * 4.0
        in_intro = bar < 4
        in_riff = (4 <= bar < 12) or (32 <= bar < 40) or (60 <= bar < 68)
        in_verse = 12 <= bar < 20
        in_pre = (20 <= bar < 24) or (48 <= bar < 52)
        in_chorus = (24 <= bar < 32) or (52 <= bar < 60)
        in_solo = 40 <= bar < 48

        # --- DRUMS ---
        if in_intro:
            if bar == 0:
                for beat in range(4):
                    drums.note(CHH, b0 + beat, 0.15, 90)
            elif bar < 3:
                for i in range(8):
                    drums.note(CHH, b0 + i * 0.5, 0.14, 88 if i % 2 == 0 else 72)
                drums.note(KICK, b0, 0.2, 108)
                drums.note(SNARE, b0 + 1.0, 0.2, 108)
                drums.note(SNARE, b0 + 3.0, 0.2, 112)
            else:
                for i in range(4):
                    drums.note(SNARE, b0 + i * 0.5, 0.18, 104 + i * 5)
                drums.note(TOM_HI, b0 + 2.0, 0.2, 110)
                drums.note(TOM_MID, b0 + 2.5, 0.2, 114)
                drums.note(TOM_LO, b0 + 3.0, 0.22, 118)
                drums.note(TOM_FL, b0 + 3.5, 0.25, 122)
        elif in_pre:
            # Driving floor-tom + snare build
            for i in range(8):
                drums.note(TOM_FL, b0 + i * 0.5, 0.2, 104 + (bar % 4) * 5)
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
                drums.note(CRASH, b0, 0.5, 120)
            cym = RIDE if (in_chorus or in_solo) else OHH if in_riff else CHH
            for i in range(8):
                drums.note(cym, b0 + i * 0.5, 0.18, 98 if i % 2 == 0 else 80)
            drums.note(KICK, b0 + 0.0, 0.22, 120)
            drums.note(KICK, b0 + 1.5, 0.22, 110)
            drums.note(KICK, b0 + 2.0, 0.22, 118)
            if in_chorus or in_solo:
                drums.note(KICK, b0 + 2.5, 0.2, 112)
            drums.note(SNARE, b0 + 1.0, 0.24, 122)
            drums.note(SNARE, b0 + 3.0, 0.24, 124)
            if bar % 8 == 7:
                drums.note(SNARE, b0 + 3.25, 0.15, 114)
                drums.note(TOM_MID, b0 + 3.5, 0.18, 116)
                drums.note(TOM_FL, b0 + 3.75, 0.2, 120)

        # --- GUITARS, BASS, ORGAN ---
        if in_intro:
            if bar % 2 == 0:
                for off, dur, rm, vel in rock_riff_2bar:
                    rhythm.chord(p5(rm), b0 + off, dur * 0.9, vel - 8)
        elif in_riff:
            if bar % 2 == 0:
                for off, dur, rm, vel in rock_riff_2bar:
                    rhythm.chord(p5(rm), b0 + off, dur * 0.92, vel)
                    bass.note(rm, b0 + off, dur * 0.95, vel - 2)
                    if bar >= 32:
                        lead.note(rm + 12, b0 + off, dur * 0.85, vel - 10)
            organ.chord(["E3", "B3", "E4"], b0, 3.85, 76)
        elif in_verse:
            vr = [40, 40, 43, 45][bar % 4]
            for i in range(8):
                vel = 114 if i in (0, 3, 6) else 94
                rhythm.chord(p5(vr), b0 + i * 0.5, 0.36, vel)
                bass.note(vr, b0 + i * 0.5, 0.44, vel)
            if bar % 2 == 1:
                lead.note("E5", b0 + 2.5, 0.45, 102)
                lead.note("D5", b0 + 3.0, 0.45, 100)
                lead.note("B4", b0 + 3.5, 0.45, 104)
            organ.chord([vr + 12, vr + 19, vr + 24], b0, 3.8, 72)
        elif in_pre:
            pr = 36 if bar % 4 < 2 else 38  # C -> D climb
            for i in range(8):
                rhythm.chord(p5(pr), b0 + i * 0.5, 0.42, 108 + i * 2)
                bass.note(pr, b0 + i * 0.5, 0.45, 108 + i * 2)
            organ.chord([pr + 12, pr + 16, pr + 19, pr + 24], b0, 3.9, 88)
        elif in_chorus or in_solo:
            cr, org_notes = chorus_chords[bar % 4]
            for i in range(8):
                vel = 120 if i % 2 == 0 else 106
                rhythm.chord(p5(cr), b0 + i * 0.5, 0.45, vel)
                bass.note(cr, b0 + i * 0.5, 0.46, vel)
            organ.chord(org_notes, b0, 3.9, 90 if in_chorus else 82)
            if in_chorus:
                # Soaring rock chorus lead hook
                hook_map = [
                    [("E5", 0.0, 1.0), ("G5", 1.0, 1.0), ("B5", 2.0, 1.5), ("A5", 3.5, 0.5)],
                    [("G5", 0.0, 1.5), ("E5", 1.5, 1.0), ("G5", 2.5, 1.5)],
                    [("B5", 0.0, 1.0), ("A5", 1.0, 1.0), ("G5", 2.0, 1.0), ("F#5", 3.0, 1.0)],
                    [("A5", 0.0, 1.5), ("F#5", 1.5, 1.0), ("D5", 2.5, 1.5)],
                ]
                for pn, st, dur in hook_map[bar % 4]:
                    lead.note(pn, b0 + st, dur * 0.92, 114 if bar >= 52 else 106)
        if bar == 40:
            for pn, st, dur, vel in solo_notes:
                lead.note(pn, b0 + st, dur * 0.93, vel)

    # Big final crash on bar 67 beat 3.5 -> sustain
    rhythm.chord(p5(40), 67 * 4.0, 3.5, 126)
    lead.note("E5", 67 * 4.0, 3.5, 124)
    bass.note(40, 67 * 4.0, 3.5, 124)
    organ.chord(["E3", "G3", "B3", "E4"], 67 * 4.0, 3.5, 108)
    drums.note(CRASH, 67 * 4.0, 0.8, 126)
    drums.note(KICK, 67 * 4.0, 0.3, 126)

    write_midi(out_path, "Tarmac Overdrive (Hard Rock)", bpm, [drums, rhythm, lead, bass, organ])


# ==============================================================================
# 4. HIP-HOP — "Brzeszcze Midnight" (94 BPM, C minor, 48 bars ~ 2:02)
# ==============================================================================
def compose_hiphop(out_path: str) -> None:
    bpm = 94.0
    drums = MidiTrack("HipHop BoomTrap Drums", channel=9, program=0, volume=116, pan=64, reverb=18)
    sub808 = MidiTrack("HipHop 808 Sub Bass", channel=0, program=39, volume=114, pan=64, reverb=4)     # Synth Bass 2 (808)
    rhodes = MidiTrack("HipHop Midnight Rhodes", channel=1, program=4, volume=98, pan=54, reverb=46)   # Electric Piano 1
    brass = MidiTrack("HipHop Cinematic Brass", channel=2, program=61, volume=96, pan=74, reverb=42)   # Brass Section
    lead = MidiTrack("HipHop Synth Lead", channel=3, program=80, volume=92, pan=68, reverb=48)         # West-Coast / Midnight Synth
    strings = MidiTrack("HipHop Dark Strings", channel=4, program=48, volume=82, pan=58, reverb=58)    # String Ensemble

    # Cm9 - Abmaj7 - Fm9 - G7alt (classic late-night NFS MW / boom-bap street racing minor harmony)
    prog = [
        (36, ["C3", "Eb3", "G3", "Bb3", "D4"], ["C4", "Eb4", "G4"]),
        (32, ["Ab2", "C3", "Eb3", "G3", "Bb3"], ["Ab3", "C4", "Eb4"]),
        (29, ["F2", "Ab2", "C3", "Eb3", "G3"], ["F3", "Ab3", "C4"]),
        (31, ["G2", "B2", "D3", "F3", "Ab3"], ["G3", "B3", "D4"]),
    ]

    # Midnight hook melody (4-bar synth lead / whistle motif)
    hook_lead = [
        ("G5", 0.0, 0.75, 102), ("Eb5", 0.75, 0.5, 96), ("F5", 1.25, 0.25, 92), ("G5", 1.5, 0.75, 106),
        ("Bb5", 2.25, 0.75, 108), ("G5", 3.0, 0.75, 100),
        ("Ab5", 4.0, 0.75, 104), ("G5", 4.75, 0.5, 98), ("Eb5", 5.25, 0.75, 96), ("C5", 6.0, 1.5, 100),
        ("F5", 8.0, 0.75, 102), ("G5", 8.75, 0.5, 100), ("Ab5", 9.25, 0.75, 106), ("G5", 10.0, 0.5, 98),
        ("F5", 10.5, 0.5, 96), ("Eb5", 11.0, 0.75, 100),
        ("D5", 12.0, 1.0, 102), ("F5", 13.0, 0.5, 104), ("G5", 13.5, 0.5, 106), ("B5", 14.0, 1.25, 110), ("G5", 15.25, 0.5, 100),
    ]

    # Sections across 48 bars:
    # 0..3   : Moody Rhodes + Strings Intro (vinyl street-night atmosphere)
    # 4..11  : Verse 1 (head-nod boom-bap/trap beat + deep 808 + Rhodes)
    # 12..19 : Hook 1 (cinematic brass stabs + midnight synth lead + hi-hat rolls)
    # 20..27 : Verse 2 (stripped back kick/808 bounce + rimshots + Rhodes chops)
    # 28..31 : Bridge (strings swell + filtered chords + rising hi-hat roll)
    # 32..39 : Hook 2 (full max-impact brass + strings + synth lead + trap rolls)
    # 40..47 : Outro Groove (smooth ride-out beat + Rhodes)
    for bar in range(48):
        b0 = bar * 4.0
        r808, rh_ch, br_ch = prog[bar % 4]

        in_intro = bar < 4
        in_v1 = 4 <= bar < 12
        in_h1 = 12 <= bar < 20
        in_v2 = 20 <= bar < 28
        in_bridge = 28 <= bar < 32
        in_h2 = 32 <= bar < 40
        in_outro = bar >= 40
        in_hook = in_h1 or in_h2

        # --- DRUMS (94 BPM swung boom-bap / trap hybrid) ---
        if in_intro:
            if bar >= 2:
                for i in range(8):
                    swing = 0.04 if i % 2 == 1 else 0.0
                    drums.note(CHH, b0 + i * 0.5 + swing, 0.12, 68 if i % 2 == 0 else 52)
                drums.note(RIM, b0 + 1.0, 0.15, 78)
                drums.note(RIM, b0 + 3.0, 0.15, 82)
        elif in_bridge:
            drums.note(KICK, b0 + 0.0, 0.25, 104)
            drums.note(RIM, b0 + 1.0, 0.15, 86)
            drums.note(RIM, b0 + 3.0, 0.15, 90)
            if bar == 31:
                for i in range(6):
                    drums.note(SNARE, b0 + 2.5 + i * 0.25, 0.12, 82 + i * 7)
        else:
            # Classic head-nod kick pattern with trap bounce
            kicks = [0.0, 0.75, 2.25, 2.5] if bar % 2 == 0 else [0.0, 1.75, 2.25, 3.5]
            for k in kicks:
                drums.note(KICK, b0 + k, 0.25, 122 if in_hook else 114)
            # Layered snare + clap on 2 & 4
            drums.note(SNARE, b0 + 1.0, 0.22, 118 if in_hook else 110)
            drums.note(SNARE, b0 + 3.0, 0.22, 120 if in_hook else 112)
            if in_hook or in_v1:
                drums.note(CLAP, b0 + 1.0, 0.2, 98 if in_hook else 84)
                drums.note(CLAP, b0 + 3.0, 0.2, 100 if in_hook else 86)
            elif in_v2:
                drums.note(RIM, b0 + 1.0, 0.16, 94)
                drums.note(RIM, b0 + 3.0, 0.16, 96)
            # Swung 8th/16th hi-hats + triplet trap rolls on hooks
            for i in range(8):
                swing = 0.045 if i % 2 == 1 else 0.0
                drums.note(CHH, b0 + i * 0.5 + swing, 0.1, 86 if i % 2 == 0 else 64)
            if in_hook:
                # 16th/triplet hi-hat rolls on beat 2.5 and 3.5
                for j in range(3):
                    drums.note(CHH, b0 + 1.5 + j * (0.5 / 3.0), 0.08, 72 + j * 8)
                if bar % 2 == 1:
                    for j in range(4):
                        drums.note(CHH, b0 + 3.5 + j * 0.125, 0.07, 74 + j * 7)
            drums.note(OHH, b0 + 3.5 if not in_hook else b0 + 0.5, 0.25, 76)
            if in_hook and bar % 4 == 0:
                drums.note(CRASH, b0, 0.5, 104)

        # --- 808 SUB BASS (locked to kick with octave slide punch) ---
        if not in_intro and not in_bridge:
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
        elif in_bridge:
            sub808.note(r808, b0, 3.6, 100)

        # --- MIDNIGHT RHODES ELECTRIC PIANO (jazzy minor 9th voicings with strum) ---
        if in_intro or in_bridge or in_outro:
            rhodes.chord(rh_ch, b0 + 0.0, 2.75, 82, strum=0.04)
            rhodes.chord(rh_ch[1:], b0 + 2.75, 1.15, 74, strum=0.03)
        elif in_v1 or in_v2:
            rhodes.chord(rh_ch, b0 + 0.0, 1.4, 86, strum=0.03)
            rhodes.chord(rh_ch[1:], b0 + 1.75, 0.7, 76, strum=0.02)
            rhodes.chord(rh_ch, b0 + 2.5, 1.35, 84, strum=0.03)
        else:  # Hook
            rhodes.chord(rh_ch, b0 + 0.0, 1.75, 92, strum=0.03)
            rhodes.chord(rh_ch, b0 + 2.0, 1.85, 90, strum=0.03)

        # --- CINEMATIC BRASS STABS (Hooks & Verse 2 accents) ---
        if in_hook:
            brass.chord(br_ch, b0 + 0.0, 0.65, 114)
            brass.chord(br_ch, b0 + 2.25, 0.4, 102)
            brass.chord(br_ch, b0 + 2.75, 0.85, 116)
        elif in_v2 and bar % 2 == 0:
            brass.chord(br_ch, b0 + 0.0, 0.5, 94)

        # --- DARK STRINGS ---
        if in_intro or in_bridge or in_h2:
            strings.chord([note_num(n) + 12 for n in br_ch], b0, 3.9, 78 if in_h2 else 72)

        # --- SYNTH LEAD HOOK ---
        if in_hook and bar % 4 == 0:
            for pn, st, dur, vel in hook_lead:
                lead.note(pn, b0 + st, dur * 0.92, vel + (6 if in_h2 else 0))

    write_midi(out_path, "Brzeszcze Midnight (Hip-Hop)", bpm, [drums, sub808, rhodes, brass, lead, strings])


def main() -> None:
    root = os.path.dirname(os.path.abspath(__file__))
    midi_dir = os.path.join(root, "midi")
    os.makedirs(midi_dir, exist_ok=True)
    jobs = [
        ("edm_neon_apex.mid", compose_edm),
        ("numetal_redline_static.mid", compose_numetal),
        ("hardrock_tarmac_overdrive.mid", compose_hardrock),
        ("hiphop_brzeszcze_midnight.mid", compose_hiphop),
    ]
    for fname, fn in jobs:
        out = os.path.join(midi_dir, fname)
        fn(out)
        print(f"Wrote {out} ({os.path.getsize(out)} bytes)")


if __name__ == "__main__":
    main()
