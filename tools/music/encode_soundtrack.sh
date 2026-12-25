#!/usr/bin/env bash
# Encode Logic Pro bounced soundtrack masters into loudness-normalized (-14 LUFS) Ogg Vorbis files
# for Godot's MusicPlayer (godot/audio/music/*.ogg), plus optional 192 kbps MP3 listening drafts.
#
# Usage:
#   tools/music/encode_soundtrack.sh [BOUNCE_DIR]
#   WRITE_DRAFTS=1 tools/music/encode_soundtrack.sh [BOUNCE_DIR]
#
# Defaults to "$HOME/Music/Logic/Seicento Soundtrack/Bounces".
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
SRC_DIR="${1:-$HOME/Music/Logic/Seicento Soundtrack/Bounces}"
OUT_DIR="$REPO/godot/audio/music"
DRAFT_DIR="$REPO/tools/music/drafts"
WRITE_DRAFTS="${WRITE_DRAFTS:-0}"
if [ ! -d "$SRC_DIR" ]; then
	echo "error: SRC_DIR=\"$SRC_DIR\" not found." >&2
	echo "Logic Pro bounce masters live locally outside git; bounce tracks in Logic Pro or pass [BOUNCE_DIR] explicitly." >&2
	exit 1
fi
mkdir -p "$OUT_DIR"
if [ "$WRITE_DRAFTS" = "1" ]; then
	mkdir -p "$DRAFT_DIR"
fi

command -v ffmpeg >/dev/null 2>&1 || { echo "ffmpeg not found in PATH" >&2; exit 1; }

USE_OGGENC=0
if ! ffmpeg -hide_banner -encoders 2>/dev/null | grep -q 'libvorbis'; then
	if command -v oggenc >/dev/null 2>&1; then
		USE_OGGENC=1
	else
		echo "Neither ffmpeg libvorbis nor oggenc (vorbis-tools) found in PATH" >&2
		exit 1
	fi
fi

TRACKS=(
	# EDM (5)
	edm_neon_apex
	edm_nitro_velvet
	edm_autobahn_pulse
	edm_solar_drift
	edm_hyper_slipstream
	# Nu-Metal (5)
	numetal_redline_static
	numetal_iron_pistons
	numetal_shattered_glass
	numetal_black_exhaust
	numetal_zero_traction
	# Hard Rock (5)
	hardrock_tarmac_overdrive
	hardrock_pistons_and_chrome
	hardrock_midnight_highway
	hardrock_red_clay_fury
	hardrock_full_throttle_anthem
	# Hip-Hop (5)
	hiphop_brzeszcze_midnight
	hiphop_nitro_asphalt
	hiphop_silesia_drill
	hiphop_kopalnia_bars
	hiphop_latarnie_drift
)

_ENC_TMP="${TMPDIR:-/tmp}"
_ENC_TMP="${_ENC_TMP%/}"
tmp_wav=""
trap 'rm -f "${tmp_wav:-}"' EXIT

encoded=0
for stem in "${TRACKS[@]}"; do
	src=""
	for ext in wav aif aiff caf flac m4a mp3; do
		if [ -f "$SRC_DIR/$stem.$ext" ]; then
			src="$SRC_DIR/$stem.$ext"
			break
		fi
	done
	if [ -z "$src" ]; then
		echo "skip $stem (not found in $SRC_DIR)"
		continue
	fi
	out="$OUT_DIR/$stem.ogg"
	echo "encode $src -> $out (-14 LUFS, Vorbis q5, 44.1 kHz stereo)"
	tmp_wav="$(mktemp "$_ENC_TMP/${stem}.XXXXXX")"
	ffmpeg -y -hide_banner -loglevel error -i "$src" \
		-af "areverse,silenceremove=start_periods=1:start_silence=1.0:start_threshold=-55dB,areverse,loudnorm=I=-14:TP=-1.0:LRA=9,afade=t=in:st=0:d=0.05" \
		-ar 44100 -ac 2 -f wav -c:a pcm_s24le \
		"$tmp_wav"
	if [ "$USE_OGGENC" -eq 1 ]; then
		oggenc -Q -q 5 -o "$out" "$tmp_wav"
	else
		ffmpeg -y -hide_banner -loglevel error -f wav -i "$tmp_wav" \
			-c:a libvorbis -q:a 5 "$out"
	fi
	if [ "$WRITE_DRAFTS" = "1" ]; then
		ffmpeg -y -hide_banner -loglevel error -f wav -i "$tmp_wav" \
			-c:a libmp3lame -b:a 192k "$DRAFT_DIR/$stem.mp3"
	fi
	rm -f "$tmp_wav"
	tmp_wav=""
	ls -lh "$out"
	encoded=$((encoded + 1))
done

if [ "$encoded" -eq 0 ]; then
	echo "error: no matching soundtrack master files found in SRC_DIR=\"$SRC_DIR\" (0 / ${#TRACKS[@]} encoded)." >&2
	exit 1
fi
echo "Encoded $encoded / ${#TRACKS[@]} soundtrack tracks into $OUT_DIR"
if command -v godot >/dev/null 2>&1; then
	echo "Run 'godot --headless --path godot --import' to import the new .ogg tracks."
fi
