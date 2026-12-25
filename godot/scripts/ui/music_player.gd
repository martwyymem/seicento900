## In-game soundtrack radio & self-contained "NOW PLAYING" HUD toast for Seicento 900 Cup.
## Plays Logic Pro-bounced Ogg Vorbis tracks from res://audio/music/ on the "Music" AudioServer bus
## (routed under Master via AudioSettings), supporting 4 genre stations + All Mix + Off, dynamic
## discovery of additional prefix-matched *.ogg tracks, smooth multi-reason ducking (menus, pause,
## co-driver TTS), and a Forza/NFS-style neon toast on CanvasLayer 20.
##
## Headless safety: never starts AudioStreamPlayer playback or displays the toast layer when
## DisplayServer.get_name() == "headless", while maintaining full state so headless tests can verify
## station switching, track progression, ducking, toast timing, and leak-free teardown.
class_name MusicPlayer
extends Node

signal track_changed(track: Dictionary, station_name: String)

const MUSIC_DIR := "res://audio/music/"
const STATIONS := ["all", "edm", "numetal", "hardrock", "hiphop", "off"]
const STATION_NAMES := ["All Mix", "EDM", "Nu-Metal", "Hard Rock", "Hip-Hop", "Off"]

const GENRE_ORDER := ["edm", "numetal", "hardrock", "hiphop"]
const GENRE_STATIONS := {
	"edm": "PULSE FM · EDM",
	"numetal": "STATIC · NU-METAL",
	"hardrock": "OCTANE · HARD ROCK",
	"hiphop": "MIDNIGHT · HIP-HOP",
}

const BUILTIN_TRACKS := [
	# PULSE FM · EDM (5)
	{
		"id": "edm_neon_apex",
		"genre": "edm",
		"station": "PULSE FM · EDM",
		"title": "Neon Apex",
		"bpm": 128,
		"path": "res://audio/music/edm_neon_apex.ogg",
	},
	{
		"id": "edm_nitro_velvet",
		"genre": "edm",
		"station": "PULSE FM · EDM",
		"title": "Nitro Velvet",
		"bpm": 126,
		"path": "res://audio/music/edm_nitro_velvet.ogg",
	},
	{
		"id": "edm_autobahn_pulse",
		"genre": "edm",
		"station": "PULSE FM · EDM",
		"title": "Autobahn Pulse",
		"bpm": 138,
		"path": "res://audio/music/edm_autobahn_pulse.ogg",
	},
	{
		"id": "edm_solar_drift",
		"genre": "edm",
		"station": "PULSE FM · EDM",
		"title": "Solar Drift",
		"bpm": 150,
		"path": "res://audio/music/edm_solar_drift.ogg",
	},
	{
		"id": "edm_hyper_slipstream",
		"genre": "edm",
		"station": "PULSE FM · EDM",
		"title": "Hyper Slipstream",
		"bpm": 172,
		"path": "res://audio/music/edm_hyper_slipstream.ogg",
	},
	# STATIC · NU-METAL (5)
	{
		"id": "numetal_redline_static",
		"genre": "numetal",
		"station": "STATIC · NU-METAL",
		"title": "Redline Static",
		"bpm": 102,
		"path": "res://audio/music/numetal_redline_static.ogg",
	},
	{
		"id": "numetal_iron_pistons",
		"genre": "numetal",
		"station": "STATIC · NU-METAL",
		"title": "Iron Pistons",
		"bpm": 96,
		"path": "res://audio/music/numetal_iron_pistons.ogg",
	},
	{
		"id": "numetal_shattered_glass",
		"genre": "numetal",
		"station": "STATIC · NU-METAL",
		"title": "Shattered Glass",
		"bpm": 114,
		"path": "res://audio/music/numetal_shattered_glass.ogg",
	},
	{
		"id": "numetal_black_exhaust",
		"genre": "numetal",
		"station": "STATIC · NU-METAL",
		"title": "Black Exhaust",
		"bpm": 108,
		"path": "res://audio/music/numetal_black_exhaust.ogg",
	},
	{
		"id": "numetal_zero_traction",
		"genre": "numetal",
		"station": "STATIC · NU-METAL",
		"title": "Zero Traction",
		"bpm": 124,
		"path": "res://audio/music/numetal_zero_traction.ogg",
	},
	# OCTANE · HARD ROCK (5)
	{
		"id": "hardrock_tarmac_overdrive",
		"genre": "hardrock",
		"station": "OCTANE · HARD ROCK",
		"title": "Tarmac Overdrive",
		"bpm": 136,
		"path": "res://audio/music/hardrock_tarmac_overdrive.ogg",
	},
	{
		"id": "hardrock_pistons_and_chrome",
		"genre": "hardrock",
		"station": "OCTANE · HARD ROCK",
		"title": "Pistons and Chrome",
		"bpm": 122,
		"path": "res://audio/music/hardrock_pistons_and_chrome.ogg",
	},
	{
		"id": "hardrock_midnight_highway",
		"genre": "hardrock",
		"station": "OCTANE · HARD ROCK",
		"title": "Midnight Highway",
		"bpm": 146,
		"path": "res://audio/music/hardrock_midnight_highway.ogg",
	},
	{
		"id": "hardrock_red_clay_fury",
		"genre": "hardrock",
		"station": "OCTANE · HARD ROCK",
		"title": "Red Clay Fury",
		"bpm": 116,
		"path": "res://audio/music/hardrock_red_clay_fury.ogg",
	},
	{
		"id": "hardrock_full_throttle_anthem",
		"genre": "hardrock",
		"station": "OCTANE · HARD ROCK",
		"title": "Full Throttle Anthem",
		"bpm": 140,
		"path": "res://audio/music/hardrock_full_throttle_anthem.ogg",
	},
	# MIDNIGHT · HIP-HOP (5)
	{
		"id": "hiphop_brzeszcze_midnight",
		"genre": "hiphop",
		"station": "MIDNIGHT · HIP-HOP",
		"title": "Brzeszcze Midnight",
		"bpm": 88,
		"path": "res://audio/music/hiphop_brzeszcze_midnight.ogg",
	},
	{
		"id": "hiphop_nitro_asphalt",
		"genre": "hiphop",
		"station": "MIDNIGHT · HIP-HOP",
		"title": "Nitro Asphalt",
		"bpm": 126,
		"path": "res://audio/music/hiphop_nitro_asphalt.ogg",
	},
	{
		"id": "hiphop_silesia_drill",
		"genre": "hiphop",
		"station": "MIDNIGHT · HIP-HOP",
		"title": "Silesia Drill",
		"bpm": 140,
		"path": "res://audio/music/hiphop_silesia_drill.ogg",
	},
	{
		"id": "hiphop_kopalnia_bars",
		"genre": "hiphop",
		"station": "MIDNIGHT · HIP-HOP",
		"title": "Kopalnia Bars",
		"bpm": 110,
		"path": "res://audio/music/hiphop_kopalnia_bars.ogg",
	},
	{
		"id": "hiphop_latarnie_drift",
		"genre": "hiphop",
		"station": "MIDNIGHT · HIP-HOP",
		"title": "Latarnie Drift",
		"bpm": 91,
		"path": "res://audio/music/hiphop_latarnie_drift.ogg",
	},
]

const DUCK_DB := {
	"menu": -8.0,
	"pause": -8.0,
	"voice": -6.0,
}
const DEFAULT_DUCK_DB := -8.0
const MAX_DUCK_DB := -18.0
const DUCK_LERP_SPEED := 7.0
const BASE_DB := 0.0
const MUTED_DB := -80.0

const TOAST_LAYER := 20
const TOAST_DURATION := 3.8
const TOAST_IN_SEC := 0.24
const TOAST_OUT_SEC := 0.45
const TOAST_SLIDE_PX := 26.0
const TOAST_WIDTH := 356.0
const TOAST_HEIGHT := 76.0
const TOAST_BOTTOM_MARGIN := 88.0
const TOAST_HINT_PLAYING := "[N] NEXT · [SHIFT+N] STATION"
const TOAST_HINT_OFF := "[N] RESUME · [SHIFT+N] STATION"

var player: AudioStreamPlayer
var auto_start := true ## set false before add_child() if caller applies persisted station later
var station := "all"
var catalog: Array[Dictionary] = []
var track_index := -1
var muted := false

var _current_track: Dictionary = {}
var _duck_reasons: Dictionary = {} ## reason -> dB offset (negative)
var _current_db := BASE_DB
var _target_db := BASE_DB
var _applied_db := INF

# Toast HUD state (self-contained CanvasLayer 20)
var _toast_layer: CanvasLayer
var _toast_root: Control
var _toast_safe: Control
var _toast_panel: PanelContainer
var _toast_badge_label: Label
var _toast_station_label: Label
var _toast_title_label: Label
var _toast_hint_label: Label
var _toast_active := false
var _toast_timer := 0.0
var _toast_elapsed := 0.0
var _toast_alpha := 0.0
var _toast_station_text := ""
var _toast_title_text := ""
var _toast_hint_text := ""
var _toast_genre := "edm"
var _viewport_connected := false
var _toast_pose_alpha := -1.0
var _toast_pose_slide := INF

func _init() -> void:
	rescan_catalog()

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	AudioSettings.ensure_buses()
	player = AudioStreamPlayer.new()
	player.name = "MusicStreamPlayer"
	player.bus = "Music"
	_applied_db = MUTED_DB if muted else _current_db
	player.volume_db = _applied_db
	player.finished.connect(_on_track_finished)
	add_child(player)
	_build_toast()
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(layout_toast):
		vp.size_changed.connect(layout_toast)
		_viewport_connected = true
	layout_toast()
	if auto_start:
		set_station(station, false)
	_sync_process()

func _exit_tree() -> void:
	stop_and_release()
	if _viewport_connected:
		var vp := get_viewport()
		if vp != null and vp.size_changed.is_connected(layout_toast):
			vp.size_changed.disconnect(layout_toast)
		_viewport_connected = false

## Stops playback and drops any loaded stream reference so teardown leaves zero AudioServer/ObjectDB leaks.
func stop_and_release() -> void:
	if is_instance_valid(player):
		if player.finished.is_connected(_on_track_finished):
			player.finished.disconnect(_on_track_finished)
		player.stop()
		player.stream_paused = false
		player.stream = null
	_toast_active = false
	_toast_timer = 0.0
	_toast_alpha = 0.0
	if is_instance_valid(_toast_layer):
		_toast_layer.visible = false

static func is_headless() -> bool:
	return DisplayServer.get_name() == "headless"

static func normalize_station(key: String) -> String:
	var k := key.to_lower().strip_edges()
	return k if k in STATIONS else "all"

static func station_index(key: String) -> int:
	return STATIONS.find(normalize_station(key))

static func station_key_at(index: int) -> String:
	return STATIONS[clampi(index, 0, STATIONS.size() - 1)]

static func station_display_name(key: String) -> String:
	return STATION_NAMES[station_index(key)]

static func _genre_from_stem(stem: String) -> String:
	var low := stem.to_lower()
	for genre in GENRE_STATIONS:
		if low.begins_with(String(genre) + "_"):
			return String(genre)
	return ""

static func _title_from_stem(stem: String, genre: String) -> String:
	var rest := stem.substr(genre.length() + 1)
	var parts: Array[String] = []
	for token in rest.replace("-", "_").split("_", false):
		var t := token.strip_edges()
		if t != "":
			parts.append(t.substr(0, 1).to_upper() + t.substr(1).to_lower())
	return " ".join(parts) if not parts.is_empty() else stem

## Only packaged res:// paths may go through ResourceLoader (a user:// .import/.remap/.tres could run scripts).
static func _is_packaged(path: String) -> bool:
	return path.begins_with("res://")

## Checks the 4-byte Ogg capture pattern ("OggS") so empty or non-Ogg files fail silently before decoding.
static func _has_ogg_magic(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var hdr := f.get_buffer(4)
	f.close()
	return hdr.size() == 4 and hdr[0] == 0x4F and hdr[1] == 0x67 and hdr[2] == 0x67 and hdr[3] == 0x53

## Discovers additional prefix-matched *.ogg tracks in `dir_path` (strips PCK .ogg.import only under res://).
static func discover_in_dir(dir_path: String, seen_ids: Dictionary = {}) -> Array[Dictionary]:
	if dir_path == "" or not DirAccess.dir_exists_absolute(dir_path):
		return []
	var scan_path := dir_path if _is_packaged(dir_path) else ProjectSettings.globalize_path(dir_path)
	var dir := DirAccess.open(scan_path)
	if dir == null:
		return []
	return _discover_file_names(dir.get_files(), dir_path, seen_ids)

static func _discover_file_names(file_names: PackedStringArray, dir_path: String, seen_ids: Dictionary = {}) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var packaged := _is_packaged(dir_path)
	var base_dir := dir_path if dir_path.ends_with("/") else dir_path + "/"
	var raw_names: Array[String] = []
	for fname in file_names:
		var f := String(fname)
		var low := f.to_lower()
		if packaged and low.ends_with(".ogg.import"):
			raw_names.append(f.substr(0, f.length() - 7))
		elif low.ends_with(".ogg"):
			raw_names.append(f)
	raw_names.sort()
	for fname in raw_names:
		var stem := fname.get_basename()
		var id := stem.to_lower()
		if seen_ids.has(id):
			continue
		var genre := _genre_from_stem(stem)
		if genre == "":
			continue
		seen_ids[id] = true
		found.append({
			"id": id,
			"genre": genre,
			"station": String(GENRE_STATIONS[genre]),
			"title": _title_from_stem(stem, genre),
			"bpm": 0,
			"path": base_dir + fname,
		})
	return found

## Rebuilds the catalog from the built-in tracks plus any extra *.ogg files found in MUSIC_DIR (and optional extra_dir).
func rescan_catalog(extra_dir := "") -> void:
	catalog.clear()
	var seen := {}
	for entry in BUILTIN_TRACKS:
		var d: Dictionary = (entry as Dictionary).duplicate()
		seen[String(d.id).to_lower()] = true
		catalog.append(d)
	for entry in discover_in_dir(MUSIC_DIR, seen):
		catalog.append(entry)
	if extra_dir != "" and extra_dir != MUSIC_DIR:
		for entry in discover_in_dir(extra_dir, seen):
			catalog.append(entry)

## Returns true if the audio asset exists as a packaged res:// resource or as a raw file on disk.
static func has_audio_file(path: String) -> bool:
	if path == "":
		return false
	if _is_packaged(path):
		return ResourceLoader.exists(path) or FileAccess.file_exists(path)
	return FileAccess.file_exists(path)

## Safely loads an Ogg Vorbis AudioStream without logging engine errors when files are missing.
## Only packaged res:// paths may enter ResourceLoader; non-res:// files decode strictly as raw Ogg Vorbis.
static func load_stream_safe(path: String) -> AudioStream:
	if path == "":
		return null
	var stream: AudioStream = null
	if _is_packaged(path):
		var has_import := FileAccess.file_exists(path + ".import") or OS.has_feature("standalone")
		if has_import and ResourceLoader.exists(path):
			var res := ResourceLoader.load(path)
			if res is AudioStream:
				stream = res as AudioStream
		elif path.to_lower().ends_with(".ogg") and FileAccess.file_exists(path) and _has_ogg_magic(path):
			stream = AudioStreamOggVorbis.load_from_file(ProjectSettings.globalize_path(path))
	elif path.to_lower().ends_with(".ogg") and FileAccess.file_exists(path) and _has_ogg_magic(path):
		stream = AudioStreamOggVorbis.load_from_file(ProjectSettings.globalize_path(path))
	if stream is AudioStreamOggVorbis and (stream as AudioStreamOggVorbis).loop:
		# Keep playlist advancement working even if an imported .ogg had loop enabled.
		var dup := stream.duplicate() as AudioStreamOggVorbis
		if dup != null:
			dup.loop = false
			stream = dup
	return stream

func tracks_for_station(key: String) -> Array[Dictionary]:
	var k := normalize_station(key)
	var out: Array[Dictionary] = []
	if k == "off":
		return out
	if k == "all":
		var buckets := {}
		var max_len := 0
		for t in catalog:
			var g := String(t.get("genre", ""))
			if not buckets.has(g):
				buckets[g] = []
			var arr: Array = buckets[g]
			arr.append(t)
			if arr.size() > max_len:
				max_len = arr.size()
		var genres: Array[String] = []
		for g in GENRE_ORDER:
			if buckets.has(g):
				genres.append(g)
		var extra: Array[String] = []
		for g in buckets:
			var gs := String(g)
			if gs not in genres:
				extra.append(gs)
		extra.sort()
		genres.append_array(extra)
		for round_i in max_len:
			for g in genres:
				var arr: Array = buckets[g]
				if round_i < arr.size():
					out.append((arr[round_i] as Dictionary).duplicate())
		return out
	for t in catalog:
		if String(t.get("genre", "")) == k:
			out.append(t.duplicate())
	return out

func current_track() -> Dictionary:
	return _current_track.duplicate() if not _current_track.is_empty() else {}

func set_station(station_key: String, announce := true) -> void:
	var next_station := normalize_station(station_key)
	var same_station := (next_station == station)
	station = next_station
	if station == "off":
		_current_track = {}
		track_index = -1
		_stop_player()
		track_changed.emit({}, station_display_name(station))
		if announce:
			_show_toast("RADIO OFF", "Soundtrack Muted", TOAST_HINT_OFF, "off")
		return
	var pool := tracks_for_station(station)
	if pool.is_empty():
		_current_track = {}
		track_index = -1
		_stop_player()
		track_changed.emit({}, station_display_name(station))
		return
	var cur_id := String(_current_track.get("id", ""))
	var cur_in_pool := _find_track_index(pool, cur_id)
	var already_active := is_headless() or (is_instance_valid(player) and (player.playing or (player.stream_paused and player.stream != null)))
	if same_station and cur_in_pool >= 0 and already_active:
		track_index = _find_track_index(catalog, cur_id)
		if announce:
			_announce_current_track()
		return
	var chosen_idx := cur_in_pool if (same_station and cur_in_pool >= 0) else 0
	_select_track(pool[chosen_idx], announce)

func cycle_station(dir := 1) -> void:
	var step := -1 if dir < 0 else 1
	var idx := station_index(station)
	var next_idx := posmod(idx + step, STATIONS.size())
	set_station(STATIONS[next_idx], true)

## Advances to the next (or previous) track in the current station. If the station has only 1 track
## or is "all", advances across the station/interleaved catalog. If the radio is "off", turns it on to "all".
func next_track(dir := 1) -> void:
	_advance_track(dir, true)

func _advance_track(dir: int, announce: bool) -> void:
	var step := -1 if dir < 0 else 1
	if station == "off":
		set_station("all", announce)
		return
	if catalog.is_empty():
		return
	var pool := tracks_for_station(station)
	if pool.size() > 1:
		var cur_idx := _find_track_index(pool, String(_current_track.get("id", "")))
		var next_idx := posmod((0 if cur_idx < 0 else cur_idx) + step, pool.size())
		_select_track(pool[next_idx], announce)
		return
	var all_pool := tracks_for_station("all")
	if all_pool.is_empty():
		return
	var cur_all := _find_track_index(all_pool, String(_current_track.get("id", "")))
	var next_all := posmod((0 if cur_all < 0 else cur_all) + step, all_pool.size())
	_select_track(all_pool[next_all], announce)

static func _find_track_index(list: Array[Dictionary], track_id: String) -> int:
	if track_id == "":
		return -1
	for i in list.size():
		if String(list[i].get("id", "")) == track_id:
			return i
	return -1

func _select_track(track: Dictionary, announce: bool) -> void:
	_current_track = track.duplicate()
	track_index = _find_track_index(catalog, String(_current_track.get("id", "")))
	_play_current_track()
	track_changed.emit(_current_track.duplicate(), station_display_name(station))
	if announce:
		_announce_current_track()

func _announce_current_track() -> void:
	if _current_track.is_empty():
		return
	var st_label := String(_current_track.get("station", station_display_name(station)))
	if station == "all":
		st_label = "%s  ·  ALL MIX" % st_label
	var title := String(_current_track.get("title", "Unknown Track"))
	var genre := String(_current_track.get("genre", "edm"))
	_show_toast(st_label, title, TOAST_HINT_PLAYING, genre)

func _stop_player() -> void:
	if not is_instance_valid(player):
		return
	player.stop()
	player.stream_paused = false
	player.stream = null

func _play_current_track() -> void:
	if not is_instance_valid(player):
		return
	if is_headless():
		# Never start AudioStreamPlayer playback in headless mode (zero AudioServer leaks).
		return
	var path := String(_current_track.get("path", ""))
	var stream := load_stream_safe(path)
	if stream == null:
		_stop_player()
		return
	player.stop()
	player.stream = stream
	_applied_db = MUTED_DB if muted else _current_db
	player.volume_db = _applied_db
	player.play()
	player.stream_paused = muted

func _on_track_finished() -> void:
	if station == "off" or _current_track.is_empty():
		return
	var pool := tracks_for_station(station)
	if station != "all" and pool.size() == 1:
		# Single-track genre station loops its track when it finishes naturally.
		_play_current_track()
		return
	var announce := not (_duck_reasons.has("menu") or _duck_reasons.has("pause"))
	_advance_track(1, announce)

## Smoothly ducks music volume for a named reason ("menu", "pause", "voice", etc.).
## Multiple reasons stack independently and restore cleanly as each reason is released.
func set_ducked(ducked: bool, reason := "menu") -> void:
	var val := float(DUCK_DB.get(reason, DEFAULT_DUCK_DB))
	if ducked:
		if _duck_reasons.has(reason) and is_equal_approx(float(_duck_reasons[reason]), val):
			return
		_duck_reasons[reason] = val
	else:
		if not _duck_reasons.has(reason):
			return
		_duck_reasons.erase(reason)
	_target_db = BASE_DB + target_duck_db()
	_sync_process()

func is_ducked(reason := "") -> bool:
	if reason != "":
		return _duck_reasons.has(reason)
	return not _duck_reasons.is_empty()

func target_duck_db() -> float:
	var total := 0.0
	for r in _duck_reasons:
		total += float(_duck_reasons[r])
	return clampf(total, MAX_DUCK_DB, 0.0)

func snap_ducking() -> void:
	_target_db = BASE_DB + target_duck_db()
	_current_db = _target_db
	if is_instance_valid(player):
		var want_db := MUTED_DB if muted else _current_db
		if want_db != _applied_db:
			_applied_db = want_db
			player.volume_db = _applied_db
	_sync_process()

func set_muted(is_muted: bool) -> void:
	if muted == is_muted:
		return
	muted = is_muted
	if is_instance_valid(player):
		var want_db := MUTED_DB if muted else _current_db
		if want_db != _applied_db:
			_applied_db = want_db
			player.volume_db = _applied_db
		if player.stream != null:
			player.stream_paused = muted
	_sync_process()

func _sync_process() -> void:
	var need_duck := not is_equal_approx(_current_db, _target_db)
	var want_db := MUTED_DB if muted else _current_db
	var need_apply := is_instance_valid(player) and want_db != _applied_db
	set_process(need_duck or need_apply or _toast_active)

func _process(delta: float) -> void:
	var dt := maxf(delta, 0.0)
	if not is_equal_approx(_current_db, _target_db):
		var blend := 1.0 - exp(-DUCK_LERP_SPEED * dt)
		_current_db = lerpf(_current_db, _target_db, blend)
		if absf(_current_db - _target_db) < 0.05:
			_current_db = _target_db
		if is_instance_valid(player):
			var want_db := MUTED_DB if muted else _current_db
			if want_db != _applied_db:
				player.volume_db = want_db
				_applied_db = want_db
	elif is_instance_valid(player):
		var want_db := MUTED_DB if muted else _current_db
		if want_db != _applied_db:
			player.volume_db = want_db
			_applied_db = want_db
	if _toast_active:
		_update_toast(dt)
	if not _toast_active and is_equal_approx(_current_db, _target_db):
		set_process(false)

# ---------------- Self-contained "NOW PLAYING" HUD Toast ----------------

func is_toast_active() -> bool:
	return _toast_active

func toast_remaining() -> float:
	return _toast_timer

func toast_alpha() -> float:
	return _toast_alpha

func toast_text() -> Dictionary:
	return {
		"station": _toast_station_text,
		"title": _toast_title_text,
		"hint": _toast_hint_text,
		"active": _toast_active,
	}

static func _genre_accent(genre: String) -> Color:
	match genre:
		"edm": return HudLayout.neon_primary()
		"numetal": return HudLayout.neon_hot()
		"hardrock": return CmrStyle.ORANGE
		"hiphop": return CmrStyle.VIOLET
		"off": return CmrStyle.MUTED
		_: return HudLayout.neon_primary()

func _build_toast() -> void:
	_toast_layer = CanvasLayer.new()
	_toast_layer.name = "MusicToastLayer"
	_toast_layer.layer = TOAST_LAYER
	_toast_layer.visible = false
	add_child(_toast_layer)

	_toast_root = Control.new()
	_toast_root.name = "MusicToastRoot"
	_toast_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_toast_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_layer.add_child(_toast_root)

	_toast_safe = Control.new()
	_toast_safe.name = "MusicToastSafe"
	_toast_safe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_root.add_child(_toast_safe)

	_toast_panel = PanelContainer.new()
	_toast_panel.name = "MusicToastPanel"
	_toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_panel.anchor_left = 0.5
	_toast_panel.anchor_right = 0.5
	_toast_panel.anchor_top = 1.0
	_toast_panel.anchor_bottom = 1.0
	_toast_safe.add_child(_toast_panel)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 2)
	_toast_panel.add_child(vbox)

	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_theme_constant_override("separation", 8)
	vbox.add_child(head)

	_toast_badge_label = Label.new()
	_toast_badge_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_badge_label.text = "NOW PLAYING"
	head.add_child(_toast_badge_label)

	_toast_station_label = Label.new()
	_toast_station_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_station_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_toast_station_label.clip_text = true
	_toast_station_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(_toast_station_label)

	_toast_title_label = Label.new()
	_toast_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_title_label.clip_text = true
	_toast_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	vbox.add_child(_toast_title_label)

	_toast_hint_label = Label.new()
	_toast_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_hint_label.text = TOAST_HINT_PLAYING
	vbox.add_child(_toast_hint_label)

	_style_toast()

func _toast_canvas() -> Vector2:
	var vp := get_viewport()
	var canvas := vp.get_visible_rect().size if vp != null else Vector2(1600.0, 900.0)
	if canvas.x <= 1.0 or canvas.y <= 1.0:
		canvas = Vector2(1600.0, 900.0)
	return canvas

func _style_toast(canvas_override := Vector2.ZERO) -> void:
	if not is_instance_valid(_toast_panel):
		return
	var canvas := canvas_override if (canvas_override.x > 1.0 and canvas_override.y > 1.0) else _toast_canvas()
	var safe := HudLayout.safe_rect(canvas)
	var sc := HudLayout.hud_scale(safe.size)
	var accent := _genre_accent(_toast_genre)
	var pad_h := roundf(16.0 * sc)
	var pad_v := roundf(8.0 * sc)
	_toast_panel.add_theme_stylebox_override("panel", HudLayout.neon_box(accent, 0.90, 6, -0.09, 12, pad_h, pad_v))
	if is_instance_valid(_toast_badge_label):
		_toast_badge_label.add_theme_font_override("font", HudLayout.italic_font(800, -0.12))
		_toast_badge_label.add_theme_font_size_override("font_size", maxi(9, roundi(10.0 * sc)))
		_toast_badge_label.add_theme_color_override("font_color", accent.lightened(0.28))
	if is_instance_valid(_toast_station_label):
		_toast_station_label.add_theme_font_override("font", HudLayout.italic_font(800, -0.12))
		_toast_station_label.add_theme_font_size_override("font_size", maxi(10, roundi(11.0 * sc)))
		_toast_station_label.add_theme_color_override("font_color", accent)
	if is_instance_valid(_toast_title_label):
		_toast_title_label.add_theme_font_override("font", HudLayout.italic_font(900, -0.14))
		_toast_title_label.add_theme_font_size_override("font_size", maxi(14, roundi(17.0 * sc)))
		_toast_title_label.add_theme_color_override("font_color", CmrStyle.TEXT)
	if is_instance_valid(_toast_hint_label):
		_toast_hint_label.add_theme_font_override("font", CmrStyle.font(600))
		_toast_hint_label.add_theme_font_size_override("font_size", maxi(9, roundi(10.0 * sc)))
		_toast_hint_label.add_theme_color_override("font_color", CmrStyle.MUTED)

## Called automatically by CmrStyle.restyle() when the retro skin changes live.
func _skin_changed() -> void:
	_style_toast()
	layout_toast()

func _show_toast(station_tag: String, title_text: String, hint_text: String, genre: String) -> void:
	_toast_station_text = station_tag
	_toast_title_text = title_text
	_toast_hint_text = hint_text
	_toast_genre = genre
	_toast_active = true
	_toast_timer = TOAST_DURATION
	_toast_elapsed = 0.0
	_toast_alpha = 0.0
	_toast_pose_alpha = -1.0
	_toast_pose_slide = INF
	if is_instance_valid(_toast_panel):
		_toast_badge_label.text = "RADIO" if genre == "off" else "NOW PLAYING"
		_toast_station_label.text = station_tag
		_toast_title_label.text = title_text
		_toast_hint_label.text = hint_text
		_style_toast()
		_apply_toast_pose(0.0, TOAST_SLIDE_PX)
	if is_instance_valid(_toast_layer):
		_toast_layer.visible = not is_headless()
	_sync_process()

func _update_toast(dt: float) -> void:
	if not _toast_active:
		return
	_toast_elapsed += dt
	_toast_timer = maxf(0.0, _toast_timer - dt)
	if _toast_timer <= 0.0:
		_toast_active = false
		_toast_alpha = 0.0
		if is_instance_valid(_toast_layer):
			_toast_layer.visible = false
		return
	var in_t := clampf(_toast_elapsed / TOAST_IN_SEC, 0.0, 1.0)
	var ease_in := 1.0 - pow(1.0 - in_t, 3.0)
	var out_t := clampf(_toast_timer / TOAST_OUT_SEC, 0.0, 1.0)
	_toast_alpha = minf(ease_in, out_t)
	var slide_px := TOAST_SLIDE_PX * (1.0 - ease_in)
	if is_instance_valid(_toast_layer):
		_toast_layer.visible = not is_headless()
	if not is_headless():
		_apply_toast_pose(_toast_alpha, slide_px)

## Computes the toast panel's Rect2 in canvas coordinates (bottom-center, above bottom key hints & street plate,
## clear of corner widgets in both RaceHud and OpenWorldHud).
func toast_rect_for(canvas: Vector2, slide_px := 0.0) -> Rect2:
	var c := canvas if (canvas.x > 1.0 and canvas.y > 1.0) else Vector2(1600.0, 900.0)
	var safe := HudLayout.safe_rect(c)
	var sc := HudLayout.hud_scale(safe.size)
	var half_w := roundf(TOAST_WIDTH * sc * 0.5)
	var w := half_w * 2.0
	var min_h := _toast_panel.get_combined_minimum_size().y if is_instance_valid(_toast_panel) else 0.0
	var h := maxf(roundf(TOAST_HEIGHT * sc), ceilf(min_h))
	var bottom_gap := maxf(82.0, roundf(TOAST_BOTTOM_MARGIN * sc))
	var x := safe.position.x + safe.size.x * 0.5 - half_w
	var y := safe.position.y + safe.size.y - bottom_gap - h + slide_px * sc
	return Rect2(x, y, w, h)

## Positions the toast panel inside the active HudLayout safe zone (bottom-center, above key hints).
func layout_toast() -> void:
	if not is_instance_valid(_toast_safe) or not is_instance_valid(_toast_panel):
		return
	var canvas := _toast_canvas()
	HudLayout.apply_safe_frame(_toast_safe, canvas)
	_style_toast(canvas)
	var slide_px := 0.0
	if _toast_active:
		var in_t := clampf(_toast_elapsed / TOAST_IN_SEC, 0.0, 1.0)
		slide_px = TOAST_SLIDE_PX * (1.0 - (1.0 - pow(1.0 - in_t, 3.0)))
	_toast_pose_alpha = -1.0
	_toast_pose_slide = INF
	_apply_toast_pose(_toast_alpha, slide_px)

func _apply_toast_pose(alpha: float, slide_px: float) -> void:
	if not is_instance_valid(_toast_panel):
		return
	var ca := clampf(alpha, 0.0, 1.0)
	if is_equal_approx(ca, _toast_pose_alpha) and is_equal_approx(slide_px, _toast_pose_slide):
		return
	_toast_pose_alpha = ca
	_toast_pose_slide = slide_px
	var canvas := _toast_canvas()
	var safe := HudLayout.safe_rect(canvas)
	var rect := toast_rect_for(canvas, slide_px)
	var half_w := rect.size.x * 0.5
	var bottom_offset := rect.end.y - (safe.position.y + safe.size.y)
	_toast_panel.offset_left = -half_w
	_toast_panel.offset_right = half_w
	_toast_panel.offset_bottom = bottom_offset
	_toast_panel.offset_top = bottom_offset - rect.size.y
	_toast_panel.modulate.a = ca
