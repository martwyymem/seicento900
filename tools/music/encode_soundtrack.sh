#!/usr/bin/env bash
# Encode Logic Pro bounced soundtrack masters into loudness-normalized (-14 LUFS) Ogg Vorbis files
# for Godot's MusicPlayer (godot/audio/music/*.ogg).
#
# Usage:
#   tools/music/encode_soundtrack.sh [BOUNCE_DIR]
#
# Defaults to "$HOME/Music/Logic/Seicento Soundtrack/Bounces".
# Looks for each track stem (wav, aif, aiff, caf, m4a, mp3, flac):
#   edm_neon_apex
#   numetal_redline_static
#   hardrock_tarmac_overdrive
#   hiphop_brzeszcze_midnight
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
SRC_DIR="${1:-$HOME/Music/Logic/Seicento Soundtrack/Bounces}"
OUT_DIR="$REPO/godot/audio/music"
mkdir -p "$OUT_DIR"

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
	edm_neon_apex
	numetal_redline_static
	hardrock_tarmac_overdrive
	hiphop_brzeszcze_midnight
)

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
	if [ "$USE_OGGENC" -eq 1 ]; then
		tmp_wav="$(mktemp "${TMPDIR:-/tmp}/${stem}.XXXXXX.wav")"
		ffmpeg -y -hide_banner -loglevel error -i "$src" \
			-af "loudnorm=I=-14:TP=-1.0:LRA=9,afade=t=in:st=0:d=0.05" \
			-ar 44100 -ac 2 -c:a pcm_s24le \
			"$tmp_wav"
		oggenc -Q -q 5 -o "$out" "$tmp_wav"
		rm -f "$tmp_wav"
	else
		ffmpeg -y -hide_banner -loglevel error -i "$src" \
			-af "loudnorm=I=-14:TP=-1.0:LRA=9,afade=t=in:st=0:d=0.05" \
			-ar 44100 -ac 2 -c:a libvorbis -q:a 5 \
			"$out"
	fi
	ls -lh "$out"
	encoded=$((encoded + 1))
done

echo "Encoded $encoded / ${#TRACKS[@]} soundtrack tracks into $OUT_DIR"
if [ "$encoded" -gt 0 ] && command -v godot >/dev/null 2>&1; then
	echo "Run 'godot --headless --path godot --import' to import the new .ogg tracks."
fi
