#!/usr/bin/env bash
# Release gate: every check a release needs, run on a clean copy of HEAD (council review 2026-11-23).
#
#   tools/release_gate.sh                           # all steps, both exports + export smoke
#   tools/release_gate.sh --no-export               # tests only (quick pre-commit check)
#   tools/release_gate.sh --out DIR                 # keep the build copy, logs and exports in DIR
#   tools/release_gate.sh --stage-only              # stage & verify allowlist only, then exit
#   tools/release_gate.sh --no-export --allow-missing-assets
#                                                   # allow missing fetched art (disallowed with exports)
#
# Steps (each must pass; the script stops at the first failure and exits 1):
#   1. copy:    clean `git archive HEAD godot` extract, then copy ONLY an explicit allowlist of required
#               gitignored runtime assets/imports (fetched assets/sky, assets/textures, assets/models,
#               .import sidecars for staged assets, allowlisted .godot metadata, and referenced
#               .godot/imported cache files) — never .godot/editor, export_credentials.cfg, .DS_Store,
#               wrc*, .gate_home*, or arbitrary ignored leftovers — followed by a strict post-stage guard
#   2. import:  godot --headless --import (retried once: the first import of a fresh copy can segfault 4.7.2)
#   3. boot:    godot --headless --quit-after 60, with no SCRIPT ERROR / Parse Error / exit leaks in the log
#   4. suite:   tests/run_tests.gd (no exit leaks)
#   5. qa:      tests/run_qa.gd (suites outside run_tests.gd; no exit leaks)
#   6. parity:  tests/_run_race_test.gd (completed=true errors=0; no exit leaks)
#   7. export:  the "Windows Desktop" (non-empty + MZ PE magic) and "macOS" presets, release mode,
#               plus a headless smoke launch of Seicento.app on macOS (no script errors or exit leaks)
#
# The tests run with HOME pointed at a scratch folder, so user:// (saves, caches, dev_sandbox) is the gate's
# own and never the player's or another worktree's. The exports use the real HOME (export templates).
# A GitHub runner cannot do full exports: the fetched art and most .import settings are gitignored and local.
set -u -o pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-godot}"
EXPORT=1
STAGE_ONLY=0
ALLOW_MISSING_ASSETS=0
OUT=""
while [ $# -gt 0 ]; do
	case "$1" in
		--no-export) EXPORT=0 ;;
		--stage-only) STAGE_ONLY=1; EXPORT=0 ;;
		--allow-missing-assets) ALLOW_MISSING_ASSETS=1 ;;
		--out)
			[ $# -ge 2 ] || { echo "--out requires a directory argument" >&2; exit 2; }
			OUT="$2"
			shift
			;;
		-h|--help) sed -n '2,28p' "$0"; exit 0 ;;
		*) echo "unknown option: $1" >&2; exit 2 ;;
	esac
	shift
done

if [ $EXPORT -eq 1 ] && [ $ALLOW_MISSING_ASSETS -eq 1 ]; then
	echo "--allow-missing-assets cannot be combined with exports (use --no-export)" >&2
	exit 2
fi

SHA="$(git -C "$REPO" rev-parse --short HEAD)"
_GATE_TMP="${TMPDIR:-/tmp}"
_GATE_TMP="${_GATE_TMP%/}"
OUT="${OUT:-$_GATE_TMP/seicento_gate_$SHA}"
OUT="${OUT%/}"
WORK="$OUT/godot"
LOGS="$OUT/logs"
GATE_HOME="$OUT/home"
TIMEOUT="$(command -v gtimeout || command -v timeout || true)"

mkdir -p "$LOGS" "$GATE_HOME"
RESULTS=()
START=$(date +%s)

say() { printf '\n== %s\n' "$*"; }
finish() {
	echo
	echo "Release gate for $SHA ($(( $(date +%s) - START )) s):"
	for r in "${RESULTS[@]}"; do echo "  $r"; done
	echo "Logs: $LOGS"
	exit "$1"
}

run_with_timeout() {
	local limit="$1"; shift
	if [ -n "$TIMEOUT" ]; then
		"$TIMEOUT" -k 10 "$limit" "$@"
	elif command -v python3 >/dev/null 2>&1; then
		python3 - "$limit" "$@" <<'PY'
import subprocess, sys
limit = int(sys.argv[1])
cmd = sys.argv[2:]
try:
    p = subprocess.run(cmd, timeout=limit)
    sys.exit(p.returncode)
except subprocess.TimeoutExpired:
    sys.exit(124)
PY
	else
		"$@"
	fi
}

# run_in DIR NAME LIMIT_S CMD...: runs CMD in DIR, logs it, records pass/fail.
run_in() {
	local dir="$1" name="$2" limit="$3"; shift 3
	local log="$LOGS/$name.log" t0=$(date +%s) code
	say "$name: $*"
	(cd "$dir" && run_with_timeout "$limit" "$@") >"$log" 2>&1
	code=$?
	tail -n 4 "$log"
	if [ $code -ne 0 ]; then
		[ $code -eq 124 ] && echo "(timed out after $limit s)"
		RESULTS+=("FAIL $name (exit $code, $(( $(date +%s) - t0 )) s)")
		return 1
	fi
	RESULTS+=("ok   $name ($(( $(date +%s) - t0 )) s)")
}

# run NAME LIMIT_S CMD...: runs CMD in the staged $WORK copy.
run() {
	run_in "$WORK" "$@"
}

fail_now() { RESULTS+=("FAIL $1"); finish 1; }

LEAK_PATTERN='ObjectDB instances leaked|resources still in use at exit|RID allocations of type'

# check_no_leaks NAME [LOG]: fails the step if Godot printed exit-time ObjectDB/Resource/RID leaks
# (Godot prints these after OS.remove_logger() and still exits 0).
check_no_leaks() {
	local name="$1"
	local log="${2:-$LOGS/$name.log}"
	if grep -qE "$LEAK_PATTERN" "$log"; then
		grep -nE "$LEAK_PATTERN" "$log" | head -10 >&2 || true
		if [ "${#RESULTS[@]}" -gt 0 ]; then
			unset 'RESULTS[${#RESULTS[@]}-1]'
		fi
		fail_now "$name (Godot exit leaks in the log)"
	fi
}

# Build sorted list of .godot/imported/<name> entries referenced by staged .import files in $WORK
# (plus each entry's matching <stem>-<32hex>.md5 sidecar), rejecting wrc*, hidden, or traversal names.
collect_allowed_imported() {
	local out_file="$1"
	: > "$out_file"
	find "$WORK" -name '*.import' -type f -exec grep -hoE 'res://\.godot/imported/[^"]+' {} + 2>/dev/null \
		| sed 's|^res://\.godot/imported/||' \
		| while IFS= read -r entry; do
			case "$entry" in
				""|*/*|*..*|.*|[Ww][Rr][Cc]*) continue ;;
			esac
			printf '%s\n' "$entry"
			local md5_base
			md5_base="$(printf '%s\n' "$entry" | sed -nE 's/^(.+-[0-9a-fA-F]{32})\..*$/\1.md5/p')"
			[ -n "$md5_base" ] && printf '%s\n' "$md5_base"
		done | LC_ALL=C sort -u > "$out_file"
}

stage_work() {
	local src_godot="$REPO/godot"
	local allowed_imp="$OUT/.allowed_imported"

	say "copy: HEAD $SHA -> $WORK"
	rm -rf "$WORK"
	mkdir -p "$OUT"
	(cd "$REPO" && git archive HEAD godot) | tar -x -C "$OUT" || fail_now "copy (git archive)"

	# Allowlist 1: fetched sky panoramas (WorldAssets.SKY_EXTS in assets/sky/).
	# Tracked assets/sky/*.hdr.import from HEAD are never overwritten.
	if [ -d "$src_godot/assets/sky" ]; then
		mkdir -p "$WORK/assets/sky"
		while IFS= read -r -d '' src; do
			local base
			base="$(basename "$src")"
			case "$base" in
				[Ww][Rr][Cc]*|.*) continue ;;
				*.hdr|*.exr|*.png|*.jpg|*.webp|*.HDR|*.EXR|*.PNG|*.JPG|*.WEBP) ;;
				*) continue ;;
			esac
			if [ ! -e "$WORK/assets/sky/$base" ]; then
				cp -p "$src" "$WORK/assets/sky/$base" || fail_now "copy (assets/sky/$base)"
			fi
		done < <(find "$src_godot/assets/sky" -maxdepth 1 -type f -print0)
	fi

	# Allowlist 2: fetched PBR ground textures (WorldAssets.IMAGE_EXTS under assets/textures/).
	if [ -d "$src_godot/assets/textures" ]; then
		while IFS= read -r -d '' src; do
			local rel="${src#"$src_godot/"}"
			case "$rel" in
				[Ww][Rr][Cc]*|*/[Ww][Rr][Cc]*|.*|*/.*) continue ;;
				*.png|*.jpg|*.jpeg|*.webp|*.PNG|*.JPG|*.JPEG|*.WEBP) ;;
				*) continue ;;
			esac
			if [ ! -e "$WORK/$rel" ]; then
				mkdir -p "$WORK/$(dirname "$rel")"
				cp -p "$src" "$WORK/$rel" || fail_now "copy ($rel)"
			fi
		done < <(find "$src_godot/assets/textures" -type f -print0)
	fi

	# Allowlist 3: optional fetched tree models (WorldAssets.MODEL_EXTS under assets/models/).
	if [ -d "$src_godot/assets/models" ]; then
		while IFS= read -r -d '' src; do
			local rel="${src#"$src_godot/"}"
			case "$rel" in
				[Ww][Rr][Cc]*|*/[Ww][Rr][Cc]*|.*|*/.*) continue ;;
				*.glb|*.gltf|*.GLB|*.GLTF) ;;
				*) continue ;;
			esac
			if [ ! -e "$WORK/$rel" ]; then
				mkdir -p "$WORK/$(dirname "$rel")"
				cp -p "$src" "$WORK/$rel" || fail_now "copy ($rel)"
			fi
		done < <(find "$src_godot/assets/models" -type f -print0)
	fi

	# Allowlist 4: gitignored .import sidecars for assets already staged in $WORK
	# (covers models/, audio/, fonts/, data/, shaders/, textures/{buildings,car,surfaces}/,
	# addons/, road_demos/, assets/textures/, assets/models/ without ever overwriting
	# HEAD-tracked .import files or copying sidecars for untracked/deleted/wrc* files).
	while IFS= read -r -d '' staged; do
		local rel="${staged#"$WORK/"}"
		case "$rel" in
			*.import|.godot/*|[Ww][Rr][Cc]*|*/[Ww][Rr][Cc]*) continue ;;
		esac
		if [ ! -e "$WORK/$rel.import" ] && [ -f "$src_godot/$rel.import" ]; then
			cp -p "$src_godot/$rel.import" "$WORK/$rel.import" || fail_now "copy ($rel.import)"
		fi
	done < <(find "$WORK" -type f -print0)

	# Allowlist 5: required .godot/ metadata caches only (excludes editor/, export_credentials.cfg,
	# exported/, shader_cache/, and any unknown entries).
	if [ -d "$src_godot/.godot" ]; then
		local meta
		for meta in .gdignore global_script_class_cache.cfg scene_groups_cache.cfg uid_cache.bin; do
			if [ -f "$src_godot/.godot/$meta" ]; then
				mkdir -p "$WORK/.godot"
				cp -p "$src_godot/.godot/$meta" "$WORK/.godot/$meta" || fail_now "copy (.godot/$meta)"
			fi
		done
	fi

	# Allowlist 6: .godot/imported/ cache files referenced by staged .import files only
	# (excludes wrc* and orphaned/stale imports from other branches or deleted assets).
	collect_allowed_imported "$allowed_imp"
	if [ -d "$src_godot/.godot/imported" ] && [ -s "$allowed_imp" ]; then
		mkdir -p "$WORK/.godot/imported"
		while IFS= read -r entry; do
			if [ -f "$src_godot/.godot/imported/$entry" ]; then
				cp -p "$src_godot/.godot/imported/$entry" "$WORK/.godot/imported/$entry" \
					|| fail_now "copy (.godot/imported/$entry)"
			fi
		done < "$allowed_imp"
	fi
}

verify_stage() {
	local src_godot="$REPO/godot"
	local tracked_list="$OUT/.tracked_files"
	local staged_list="$OUT/.staged_files"
	local allowed_imp="$OUT/.allowed_imported"
	local extra_list="$OUT/.extra_files"
	local bad_file="$OUT/.unexpected_files"

	# Guard 1: forbidden filenames anywhere in $WORK (files or directories).
	if find "$WORK" -iname 'wrc*' -print -quit | grep -q .; then
		find "$WORK" -iname 'wrc*' | head -10 >&2
		fail_now "copy (wrc* files found in staged worktree)"
	fi
	if find "$WORK" -name '.DS_Store' -print -quit | grep -q .; then
		find "$WORK" -name '.DS_Store' | head -10 >&2
		fail_now "copy (.DS_Store found in staged worktree)"
	fi
	if find "$WORK" -name '.gate_home*' -print -quit | grep -q .; then
		find "$WORK" -name '.gate_home*' | head -10 >&2
		fail_now "copy (.gate_home* found in staged worktree)"
	fi

	# Guard 2: no unallowlisted entries directly inside $WORK/.godot/ (catches empty dirs too).
	if [ -d "$WORK/.godot" ]; then
		while IFS= read -r -d '' entry; do
			local base
			base="$(basename "$entry")"
			case "$base" in
				.gdignore|global_script_class_cache.cfg|scene_groups_cache.cfg|uid_cache.bin|imported) ;;
				*)
					echo "forbidden .godot entry in staged worktree: .godot/$base" >&2
					fail_now "copy (unexpected .godot/$base in staged worktree)"
					;;
			esac
		done < <(find "$WORK/.godot" -mindepth 1 -maxdepth 1 -print0)
	fi

	# Guard 3: every file in $WORK that is not tracked in HEAD must match the explicit allowlist.
	collect_allowed_imported "$allowed_imp"
	LC_ALL=C git -C "$REPO" -c core.quotepath=false ls-tree -r --name-only HEAD -- godot \
		| sed 's|^godot/||' | LC_ALL=C sort > "$tracked_list"
	(cd "$WORK" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) > "$staged_list"
	LC_ALL=C comm -23 "$staged_list" "$tracked_list" > "$extra_list"

	: > "$bad_file"
	while IFS= read -r rel; do
		[ -n "$rel" ] || continue
		case "$rel" in
			assets/sky/*)
				local sky_sub="${rel#assets/sky/}"
				case "$sky_sub" in
					*/*|.*|[Ww][Rr][Cc]*) printf '%s\n' "$rel" >> "$bad_file" ;;
					*.import)
						local base="${rel%.import}"
						[ -f "$WORK/$base" ] || printf '%s\n' "$rel" >> "$bad_file"
						;;
					*.hdr|*.exr|*.png|*.jpg|*.webp|*.HDR|*.EXR|*.PNG|*.JPG|*.WEBP) ;;
					*) printf '%s\n' "$rel" >> "$bad_file" ;;
				esac
				;;
			assets/textures/*)
				case "$rel" in
					.*|*/.*|[Ww][Rr][Cc]*|*/[Ww][Rr][Cc]*) printf '%s\n' "$rel" >> "$bad_file" ;;
					*.import)
						local base="${rel%.import}"
						[ -f "$WORK/$base" ] || printf '%s\n' "$rel" >> "$bad_file"
						;;
					*.png|*.jpg|*.jpeg|*.webp|*.PNG|*.JPG|*.JPEG|*.WEBP) ;;
					*) printf '%s\n' "$rel" >> "$bad_file" ;;
				esac
				;;
			assets/models/*)
				case "$rel" in
					.*|*/.*|[Ww][Rr][Cc]*|*/[Ww][Rr][Cc]*) printf '%s\n' "$rel" >> "$bad_file" ;;
					*.import)
						local base="${rel%.import}"
						[ -f "$WORK/$base" ] || printf '%s\n' "$rel" >> "$bad_file"
						;;
					*.glb|*.gltf|*.GLB|*.GLTF) ;;
					*) printf '%s\n' "$rel" >> "$bad_file" ;;
				esac
				;;
			.godot/.gdignore|.godot/global_script_class_cache.cfg|.godot/scene_groups_cache.cfg|.godot/uid_cache.bin)
				;;
			.godot/imported/*)
				local imp_name="${rel#.godot/imported/}"
				case "$imp_name" in
					*/*|.*|[Ww][Rr][Cc]*) printf '%s\n' "$rel" >> "$bad_file" ;;
					*)
						grep -Fqx "$imp_name" "$allowed_imp" || printf '%s\n' "$rel" >> "$bad_file"
						;;
				esac
				;;
			*.import)
				local base="${rel%.import}"
				case "$base" in
					.godot/*|[Ww][Rr][Cc]*|*/[Ww][Rr][Cc]*) printf '%s\n' "$rel" >> "$bad_file" ;;
					*) [ -f "$WORK/$base" ] || printf '%s\n' "$rel" >> "$bad_file" ;;
				esac
				;;
			*)
				printf '%s\n' "$rel" >> "$bad_file"
				;;
		esac
	done < "$extra_list"

	if [ -s "$bad_file" ]; then
		echo "Unexpected non-allowlisted files in staged worktree:" >&2
		head -20 "$bad_file" >&2
		rm -f "$tracked_list" "$staged_list" "$allowed_imp" "$extra_list" "$bad_file"
		fail_now "copy (unexpected ignored leftovers in staged worktree)"
	fi

	# Guard 4: verify fetched sky HDRIs when $REPO/godot/assets/sky exists.
	if [ -d "$src_godot/assets/sky" ]; then
		local work_hdr_count=0
		while IFS= read -r -d '' src; do
			local base
			base="$(basename "$src")"
			case "$base" in
				[Ww][Rr][Cc]*|.*) continue ;;
			esac
			if [ ! -s "$WORK/assets/sky/$base" ]; then
				echo "Expected fetched sky missing from staged worktree: assets/sky/$base" >&2
				rm -f "$tracked_list" "$staged_list" "$allowed_imp" "$extra_list" "$bad_file"
				fail_now "copy (assets/sky/$base missing after staging)"
			fi
		done < <(find "$src_godot/assets/sky" -maxdepth 1 -type f -name '*.hdr' -print0)

		work_hdr_count="$(find "$WORK/assets/sky" -maxdepth 1 -type f -name '*.hdr' 2>/dev/null | wc -l | tr -d ' ')"
		if [ "$work_hdr_count" -eq 0 ]; then
			if [ $ALLOW_MISSING_ASSETS -eq 1 ] && [ $EXPORT -eq 0 ]; then
				echo "note: no fetched assets/sky/*.hdr found (--allow-missing-assets set; continuing without fetched skies)"
			else
				echo "Missing fetched sky HDRIs in $src_godot/assets/sky." >&2
				echo "Run 'python3 tools/fetch_assets.py' from $REPO (or pass --no-export --allow-missing-assets for a tracked-only check)." >&2
				rm -f "$tracked_list" "$staged_list" "$allowed_imp" "$extra_list" "$bad_file"
				fail_now "copy (missing fetched assets/sky/*.hdr; run 'python3 tools/fetch_assets.py')"
			fi
		fi

		if [ $EXPORT -eq 1 ]; then
			local missing_skies=0
			while IFS= read -r -d '' imp; do
				local hdr="${imp%.import}"
				if [ ! -s "$hdr" ]; then
					echo "Missing fetched sky required for release export: ${hdr#"$WORK/"}" >&2
					missing_skies=$((missing_skies + 1))
				fi
			done < <(find "$WORK/assets/sky" -maxdepth 1 -type f -name '*.hdr.import' -print0)
			if [ "$missing_skies" -gt 0 ]; then
				echo "Run 'python3 tools/fetch_assets.py' from $REPO before building release exports." >&2
				rm -f "$tracked_list" "$staged_list" "$allowed_imp" "$extra_list" "$bad_file"
				fail_now "copy ($missing_skies fetched sky HDRIs missing for export)"
			fi
		fi
	fi

	rm -f "$tracked_list" "$staged_list" "$allowed_imp" "$extra_list" "$bad_file"
}

if [ -n "$(git -C "$REPO" status --porcelain --untracked-files=no)" ]; then
	echo "note: the working tree has uncommitted changes; the gate checks HEAD ($SHA) without them."
fi

# 1. clean copy of HEAD + explicit allowlist of gitignored runtime/import assets + post-stage guard
stage_work
verify_stage
RESULTS+=("ok   copy")

if [ $STAGE_ONLY -eq 1 ]; then
	finish 0
fi

# 2. import (retry once)
if ! HOME="$GATE_HOME" run import 900 "$GODOT" --headless --path . --import; then
	unset 'RESULTS[${#RESULTS[@]}-1]'
	HOME="$GATE_HOME" run import-retry 900 "$GODOT" --headless --path . --import || finish 1
fi

# 3. boot
HOME="$GATE_HOME" run boot 180 "$GODOT" --headless --path . --quit-after 60 || finish 1
if grep -qE 'SCRIPT ERROR|Parse Error|Failed to load script' "$LOGS/boot.log"; then
	grep -nE 'SCRIPT ERROR|Parse Error|Failed to load script' "$LOGS/boot.log" | head -5
	unset 'RESULTS[${#RESULTS[@]}-1]'
	fail_now "boot (script errors in the log)"
fi
check_no_leaks boot

# 4-6. tests
HOME="$GATE_HOME" run suite 2400 "$GODOT" --headless --path . -s tests/run_tests.gd || finish 1
check_no_leaks suite
HOME="$GATE_HOME" run qa 900 "$GODOT" --headless --path . -s tests/run_qa.gd || finish 1
check_no_leaks qa
HOME="$GATE_HOME" run parity 900 "$GODOT" --headless --path . -s tests/_run_race_test.gd || finish 1
if ! grep -q 'completed=true errors=0' "$LOGS/parity.log"; then
	unset 'RESULTS[${#RESULTS[@]}-1]'
	fail_now "parity (no 'completed=true errors=0')"
fi
check_no_leaks parity

# 7. exports + binary smoke verification
if [ $EXPORT -eq 1 ]; then
	rm -rf "$OUT/build"
	mkdir -p "$OUT/build"
	run export-windows 1800 "$GODOT" --headless --path . --export-release "Windows Desktop" "$OUT/build/seicento.exe" || finish 1
	[ -s "$OUT/build/seicento.exe" ] || fail_now "export-windows (no exe written)"
	if ! LC_ALL=C head -c 2 "$OUT/build/seicento.exe" | cmp -s - <(printf 'MZ'); then
		fail_now "export-windows (seicento.exe does not start with MZ PE magic)"
	fi

	run export-macos 1800 "$GODOT" --headless --path . --export-release "macOS" "$OUT/build/Seicento.app" || finish 1
	[ -d "$OUT/build/Seicento.app" ] || fail_now "export-macos (no app written)"
	if [ "$(uname -s)" = "Darwin" ]; then
		MACOS_BINS=()
		for bin in "$OUT/build/Seicento.app/Contents/MacOS/"*; do
			if [ -f "$bin" ] && [ -x "$bin" ]; then
				MACOS_BINS+=("$bin")
			fi
		done
		if [ "${#MACOS_BINS[@]}" -ne 1 ]; then
			fail_now "export-macos-smoke (expected 1 executable in Seicento.app/Contents/MacOS, found ${#MACOS_BINS[@]})"
		fi
		HOME="$GATE_HOME" run_in "$OUT/build" export-macos-smoke 180 "${MACOS_BINS[0]}" --headless --quit-after 60 || finish 1
		if grep -qE 'SCRIPT ERROR|Parse Error|Failed to load script' "$LOGS/export-macos-smoke.log"; then
			grep -nE 'SCRIPT ERROR|Parse Error|Failed to load script' "$LOGS/export-macos-smoke.log" | head -5
			unset 'RESULTS[${#RESULTS[@]}-1]'
			fail_now "export-macos-smoke (script errors in the log)"
		fi
		check_no_leaks export-macos-smoke
	fi

	RESULTS+=("     exe $(du -h "$OUT/build/seicento.exe" | cut -f1), app $(du -sh "$OUT/build/Seicento.app" | cut -f1)")
else
	RESULTS+=("skip export (--no-export)")
fi

finish 0
