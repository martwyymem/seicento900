## Headless test suite for the in-game music & radio system (AudioSettings Music bus + MusicPlayer + Game wiring).
## Covers: Music bus routing & 70% default & ConfigFile round-trip, catalog & dynamic .ogg discovery, station
## filtering/cycling/track advancing, graceful missing-file handling with 0 engine errors, multi-reason ducking
## stack (menu + voice), NOW PLAYING toast trigger & auto-hide timer, graphics.cfg persistence, in-game hotkeys,
## and leak-free teardown.
extends RefCounted

var completed := false

func run() -> Array:
	var errors: Array[String] = []
	var saved_levels: Dictionary = AudioSettings.levels.duplicate()
	_test_audio_settings_music(errors)
	_test_catalog_and_discovery(errors)
	_test_stations_and_tracks(errors)
	_test_missing_files_graceful(errors)
	_test_ducking_and_mute(errors)
	_test_toast_lifecycle(errors)
	_test_game_wiring_and_persistence(errors)
	AudioSettings.levels = saved_levels
	AudioSettings.apply()
	completed = true
	return errors

func _test_audio_settings_music(errors: Array[String]) -> void:
	AudioSettings.ensure_buses()
	var music_bus := AudioServer.get_bus_index("Music")
	if music_bus <= 0 or AudioServer.get_bus_send(music_bus) != &"Master":
		errors.append("Music bus should exist after Master and send to Master (idx=%d)" % music_bus)
	if AudioSettings.default_level("music") != 70:
		errors.append("music default should be 70%%, got %d" % AudioSettings.default_level("music"))
	for k in ["master", "engine", "effects", "voice"]:
		if AudioSettings.default_level(k) != 100:
			errors.append("%s default should stay 100%%, got %d" % [k, AudioSettings.default_level(k)])
	# Loading an empty ConfigFile (fresh install / older save) gives music=70 and others=100
	var empty_cfg := ConfigFile.new()
	AudioSettings.load_from(empty_cfg)
	if AudioSettings.level("music") != 70:
		errors.append("loading empty cfg should default music to 70%%, got %d" % AudioSettings.level("music"))
	for k in ["master", "engine", "effects", "voice"]:
		if AudioSettings.level(k) != 100:
			errors.append("loading empty cfg should default %s to 100%%, got %d" % [k, AudioSettings.level(k)])
	# Applying music level updates the Music bus
	AudioSettings.set_level("music", 0)
	if not AudioServer.is_bus_mute(music_bus) or AudioServer.get_bus_volume_db(music_bus) > -79.0:
		errors.append("music 0%% should mute Music bus and drop to silent dB")
	AudioSettings.set_level("music", 50)
	if AudioServer.is_bus_mute(music_bus) or absf(AudioServer.get_bus_volume_db(music_bus) - linear_to_db(0.5)) > 0.001:
		errors.append("music 50%% should set Music bus to linear_to_db(0.5), unmuted")
	# Save / load round-trip
	var cfg := ConfigFile.new()
	AudioSettings.save_to(cfg)
	if int(cfg.get_value("audio", "music_volume", -1)) != 50:
		errors.append("save_to should persist music_volume=50, got %s" % cfg.get_value("audio", "music_volume", -1))
	AudioSettings.set_level("music", 90)
	AudioSettings.load_from(cfg)
	if AudioSettings.level("music") != 50:
		errors.append("load_from should restore music_volume=50, got %d" % AudioSettings.level("music"))

func _test_catalog_and_discovery(errors: Array[String]) -> void:
	var mp := MusicPlayer.new()
	var expect_ids := [
		"edm_neon_apex",
		"numetal_redline_static",
		"hardrock_tarmac_overdrive",
		"hiphop_brzeszcze_midnight",
	]
	for id in expect_ids:
		var found := mp.catalog.filter(func(t: Dictionary) -> bool: return String(t.get("id", "")) == id)
		if found.size() != 1:
			errors.append("builtin catalog should include track '%s' once, got %d" % [id, found.size()])
	# Dynamic discovery of additional prefix-matched *.ogg files in a temporary directory
	SaveData.sandboxed()
	var dir_path := SaveData.SANDBOX + "music_discovery_%d/" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(dir_path)
	var files := [
		"edm_afterburner_pulse.ogg",
		"numetal_chrome_riff.ogg.import",
		"hardrock_asphalt_fury.ogg",
		"hiphop_night_shift.ogg",
		"unknown_ignored.ogg",
		"edm_not_audio.txt",
		"edm_neon_apex.ogg", # duplicate of builtin should not be added twice
	]
	for fname in files:
		var f := FileAccess.open(dir_path + fname, FileAccess.WRITE)
		if f:
			f.store_string("")
			f.close()
	mp.rescan_catalog(dir_path)
	var edm_tracks := mp.tracks_for_station("edm")
	if edm_tracks.size() < 2:
		errors.append("dynamic discovery should find extra edm_ track (got %d edm tracks)" % edm_tracks.size())
	var extra_edm := edm_tracks.filter(func(t: Dictionary) -> bool: return String(t.id) == "edm_afterburner_pulse")
	if extra_edm.size() != 1 or String(extra_edm[0].title) != "Afterburner Pulse" or String(extra_edm[0].station) != "PULSE FM · EDM":
		errors.append("discovered edm track metadata mismatch: %s" % [extra_edm])
	var extra_nu := mp.tracks_for_station("numetal").filter(func(t: Dictionary) -> bool: return String(t.id) == "numetal_chrome_riff")
	if extra_nu.size() != 1 or String(extra_nu[0].title) != "Chrome Riff":
		errors.append("discovered .ogg.import numetal track mismatch: %s" % [extra_nu])
	if mp.catalog.any(func(t: Dictionary) -> bool: return String(t.id) in ["unknown_ignored", "edm_not_audio"]):
		errors.append("dynamic discovery should ignore unmatched prefixes and non-.ogg files")
	var apex_count := mp.catalog.filter(func(t: Dictionary) -> bool: return String(t.id) == "edm_neon_apex").size()
	if apex_count != 1:
		errors.append("builtin edm_neon_apex should not be duplicated by discovery, count=%d" % apex_count)
	# Multi-track station next_track stays inside that station
	mp.set_station("edm", false)
	var first_edm := String(mp.current_track().get("id", ""))
	mp.next_track(1)
	var second_edm := String(mp.current_track().get("id", ""))
	if first_edm == second_edm or String(mp.current_track().get("genre", "")) != "edm":
		errors.append("next_track on multi-track edm station should stay in edm and advance (%s -> %s)" % [first_edm, second_edm])
	# Clean up temp dir
	for fname in files:
		if FileAccess.file_exists(dir_path + fname):
			DirAccess.remove_absolute(dir_path + fname)
	DirAccess.remove_absolute(dir_path)
	mp.free()

func _test_stations_and_tracks(errors: Array[String]) -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var mp := MusicPlayer.new()
	root.add_child(mp)
	if mp.player == null or mp.player.bus != &"Music":
		errors.append("MusicPlayer should route its AudioStreamPlayer to the Music bus")
	if mp.player.playing:
		errors.append("MusicPlayer must never start AudioStreamPlayer playback in headless mode")
	var signals_seen: Array = []
	mp.track_changed.connect(func(tr: Dictionary, st: String) -> void:
		signals_seen.append({"track": tr, "station": st})
	)
	# Filter checks
	if mp.tracks_for_station("all").size() < 4:
		errors.append("All Mix should contain at least the 4 built-in tracks")
	if not mp.tracks_for_station("off").is_empty():
		errors.append("Off station should have 0 tracks")
	for genre in ["edm", "numetal", "hardrock", "hiphop"]:
		var list := mp.tracks_for_station(genre)
		if list.is_empty() or list.any(func(t: Dictionary) -> bool: return String(t.genre) != genre):
			errors.append("tracks_for_station(%s) should return only %s tracks" % [genre, genre])
	# Cycling forward through all stations and wrapping back to "all"
	mp.set_station("all", false)
	var visited: Array[String] = [mp.station]
	for _i in MusicPlayer.STATIONS.size():
		mp.cycle_station(1)
		visited.append(mp.station)
	if visited != ["all", "edm", "numetal", "hardrock", "hiphop", "off", "all"]:
		errors.append("cycle_station(1) order mismatch: %s" % [visited])
	# Reverse cycle from "all" goes to "off"
	mp.cycle_station(-1)
	if mp.station != "off" or not mp.current_track().is_empty():
		errors.append("cycle_station(-1) from all should land on off with empty current_track")
	if signals_seen.is_empty() or String(signals_seen[-1].station) != "Off":
		errors.append("track_changed signal should emit station_name='Off' when turning off")
	# next_track while "off" turns radio back on to "all"
	mp.next_track(1)
	if mp.station != "all" or String(mp.current_track().get("id", "")) == "":
		errors.append("next_track from off should turn radio on to all")
	# Advancing across "all" visits distinct tracks and wraps cleanly
	var start_id := String(mp.current_track().get("id", ""))
	mp.next_track(1)
	var next_id := String(mp.current_track().get("id", ""))
	if next_id == start_id:
		errors.append("next_track(1) on All Mix should advance to a different track")
	mp.next_track(-1)
	if String(mp.current_track().get("id", "")) != start_id:
		errors.append("next_track(-1) should step back to %s, got %s" % [start_id, mp.current_track().get("id", "")])
	# Single-track station next_track advances across full catalog
	mp.catalog = []
	for entry in MusicPlayer.BUILTIN_TRACKS:
		mp.catalog.append((entry as Dictionary).duplicate())
	mp.set_station("edm", false)
	if String(mp.current_track().get("id", "")) != "edm_neon_apex":
		errors.append("edm station should select edm_neon_apex, got %s" % mp.current_track().get("id", ""))
	mp.next_track(1)
	if String(mp.current_track().get("id", "")) != "numetal_redline_static":
		errors.append("next_track on single-track station should advance across catalog to numetal_redline_static, got %s" % mp.current_track().get("id", ""))
	# Unknown station name normalizes to "all"
	mp.set_station("nonexistent_genre", false)
	if mp.station != "all":
		errors.append("unknown station should normalize to 'all', got '%s'" % mp.station)
	mp.free()

func _test_missing_files_graceful(errors: Array[String]) -> void:
	# Loading non-existent .ogg paths must return null with 0 engine errors (captured by run_tests _ErrorLog)
	var missing := MusicPlayer.load_stream_safe("res://audio/music/__definitely_missing_track__.ogg")
	if missing != null:
		errors.append("load_stream_safe on missing file should return null")
	# All 4 built-in Logic Pro soundtrack tracks should load as valid Ogg Vorbis streams
	for entry in MusicPlayer.BUILTIN_TRACKS:
		var p := String(entry.get("path", ""))
		var s := MusicPlayer.load_stream_safe(p)
		if s == null or not (s is AudioStreamOggVorbis):
			errors.append("built-in soundtrack '%s' failed to load as AudioStreamOggVorbis" % p)
		else:
			var ogg := s as AudioStreamOggVorbis
			if ogg.get_length() < 90.0:
				errors.append("built-in soundtrack '%s' unexpectedly short (%.1fs)" % [p, ogg.get_length()])
			if ogg.loop:
				errors.append("load_stream_safe should ensure loop=false on '%s' so playlist advances" % p)
	var root := (Engine.get_main_loop() as SceneTree).root
	var mp := MusicPlayer.new()
	root.add_child(mp)
	for st in MusicPlayer.STATIONS:
		mp.set_station(st, true)
	mp.next_track(1)
	mp.free()

func _test_ducking_and_mute(errors: Array[String]) -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var mp := MusicPlayer.new()
	root.add_child(mp)
	if mp.is_ducked() or not is_equal_approx(mp.target_duck_db(), 0.0):
		errors.append("fresh MusicPlayer should start unducked at 0 dB")
	# Menu ducking (-8 dB)
	mp.set_ducked(true, "menu")
	if not mp.is_ducked("menu") or not is_equal_approx(mp.target_duck_db(), -8.0):
		errors.append("menu ducking should target -8 dB, got %.2f" % mp.target_duck_db())
	# Stack voice ducking (-6 dB) on top of menu
	mp.set_ducked(true, "voice")
	if not mp.is_ducked("voice") or mp.target_duck_db() >= -8.0:
		errors.append("stacking voice ducking on menu should duck deeper than -8 dB, got %.2f" % mp.target_duck_db())
	# Smooth interpolation during _process moves player.volume_db toward target
	for _i in 40:
		mp._process(0.05)
	if absf(mp.player.volume_db - mp.target_duck_db()) > 0.2:
		errors.append("player.volume_db should converge to target duck dB (%.2f), got %.2f" % [mp.target_duck_db(), mp.player.volume_db])
	# Releasing menu keeps voice ducking active at -6 dB
	mp.set_ducked(false, "menu")
	if mp.is_ducked("menu") or not mp.is_ducked("voice") or not is_equal_approx(mp.target_duck_db(), -6.0):
		errors.append("releasing menu while voice is active should hold at -6 dB, got %.2f" % mp.target_duck_db())
	# Releasing voice restores to 0 dB cleanly
	mp.set_ducked(false, "voice")
	if mp.is_ducked() or not is_equal_approx(mp.target_duck_db(), 0.0):
		errors.append("releasing all duck reasons should restore 0 dB, got %.2f" % mp.target_duck_db())
	for _i in 40:
		mp._process(0.05)
	if absf(mp.player.volume_db) > 0.2:
		errors.append("player.volume_db should smoothly recover to 0 dB, got %.2f" % mp.player.volume_db)
	# Mute toggle immediately silences and unmute restores
	mp.set_muted(true)
	if not mp.muted or mp.player.volume_db > -79.0:
		errors.append("set_muted(true) should drop player.volume_db to silent, got %.2f" % mp.player.volume_db)
	mp.set_muted(false)
	if mp.muted or mp.player.volume_db < -1.0:
		errors.append("set_muted(false) should restore player.volume_db, got %.2f" % mp.player.volume_db)
	mp.free()

func _test_toast_lifecycle(errors: Array[String]) -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var mp := MusicPlayer.new()
	root.add_child(mp)
	# Startup with auto_start does not pop a toast
	if mp.is_toast_active():
		errors.append("startup auto_start should not pop a toast")
	if mp._toast_layer == null or mp._toast_layer.layer != MusicPlayer.TOAST_LAYER:
		errors.append("toast CanvasLayer should be on layer %d" % MusicPlayer.TOAST_LAYER)
	if mp._toast_layer.visible:
		errors.append("toast CanvasLayer should stay hidden in headless mode")
	# Announcing a station activates toast with station + title + hotkey hint
	mp.set_station("hardrock", true)
	if not mp.is_toast_active() or mp.toast_remaining() <= 0.0:
		errors.append("set_station(..., true) should activate toast timer")
	var info := mp.toast_text()
	if not String(info.station).contains("HARD ROCK") or String(info.title) == "" or not String(info.hint).contains("[N]"):
		errors.append("toast text missing expected fields: %s" % [info])
	if mp._toast_layer.visible:
		errors.append("toast CanvasLayer must remain hidden in headless mode even when active")
	# Mid-way through duration, toast alpha should be at full opacity (~1.0)
	mp._process(0.5)
	if not mp.is_toast_active() or mp.toast_alpha() < 0.95:
		errors.append("toast should be faded in at 0.5s (active=%s, alpha=%.2f)" % [mp.is_toast_active(), mp.toast_alpha()])
	# Near end of duration, toast fades out
	mp._process(MusicPlayer.TOAST_DURATION - 0.7)
	if not mp.is_toast_active() or mp.toast_alpha() >= 0.95 or mp.toast_alpha() <= 0.0:
		errors.append("toast should be fading out near end (active=%s, alpha=%.2f)" % [mp.is_toast_active(), mp.toast_alpha()])
	# After full duration elapses, toast auto-hides cleanly
	mp._process(0.5)
	if mp.is_toast_active() or mp.toast_remaining() != 0.0 or mp.toast_alpha() != 0.0:
		errors.append("toast should auto-hide after TOAST_DURATION (active=%s, rem=%.2f)" % [mp.is_toast_active(), mp.toast_remaining()])
	mp.free()

func _test_game_wiring_and_persistence(errors: Array[String]) -> void:
	var cfg_path := SaveData.path("graphics.cfg")
	var backup := FileAccess.get_file_as_bytes(cfg_path) if FileAccess.file_exists(cfg_path) else PackedByteArray()
	var root := (Engine.get_main_loop() as SceneTree).root
	var game = load("res://ui/game.tscn").instantiate()
	root.add_child(game)

	if not is_instance_valid(game.music_player):
		errors.append("Game should instantiate music_player in _ready()")
	if not is_instance_valid(game.radio_station_picker):
		errors.append("Options -> Audio should create radio_station_picker")
	elif game.radio_station_picker.item_count != MusicPlayer.STATION_NAMES.size():
		errors.append("radio_station_picker should have %d stations, got %d" % [MusicPlayer.STATION_NAMES.size(), game.radio_station_picker.item_count])
	# On main menu, music should be ducked for "menu"
	if is_instance_valid(game.music_player) and not game.music_player.is_ducked("menu"):
		errors.append("music_player should be ducked for 'menu' on the home screen")
	# Select Hip-Hop via Options picker -> updates music_player & persists in graphics.cfg
	var hiphop_idx := MusicPlayer.station_index("hiphop")
	game.radio_station_picker.select(hiphop_idx)
	game.radio_station_picker.item_selected.emit(hiphop_idx)
	if game.radio_station != "hiphop" or game.music_player.station != "hiphop":
		errors.append("picking Hip-Hop in Options should set station='hiphop', got %s / %s" % [game.radio_station, game.music_player.station])
	# Reload into a fresh Game instance -> restores radio_station and picker selection
	var reloaded = load("res://ui/game.tscn").instantiate()
	root.add_child(reloaded)
	_restore_cfg(cfg_path, backup)
	if reloaded.radio_station != "hiphop" or reloaded.music_player.station != "hiphop" or reloaded.radio_station_picker.selected != hiphop_idx:
		errors.append("reloaded Game should restore radio_station='hiphop' (got %s / %s / idx %d)" % [
			reloaded.radio_station, reloaded.music_player.station, reloaded.radio_station_picker.selected])
	reloaded.free()

	# KEY_N must NOT trigger while on the front-end menu
	game._show_home()
	var menu_station_before: String = game.music_player.station
	var menu_track_before: String = String(game.music_player.current_track().get("id", ""))
	game._unhandled_key_input(_key_event(KEY_N, false))
	game._unhandled_key_input(_key_event(KEY_N, true))
	if game.music_player.station != menu_station_before or String(game.music_player.current_track().get("id", "")) != menu_track_before:
		errors.append("KEY_N / Shift+KEY_N should be ignored in front-end menus")

	# In a race: KEY_N advances track, Shift+KEY_N cycles station, M syncs mute, pause ducks music
	var rs := RaceSettings.new()
	rs.track = "gp"
	rs.laps = 1
	rs.opponents = 1
	game.race = Race.new(rs)
	game.menu_tint.hide()
	game.paused = false
	game.skipping = false
	game.race.phase = "racing"
	game._sync_music_state(true)
	if game.music_player.is_ducked("menu") or game.music_player.is_ducked("pause"):
		errors.append("during live racing music should not be ducked for menu or pause")
	game.music_player.set_station("all", false)
	game.radio_station = "all"
	var race_track_0: String = String(game.music_player.current_track().get("id", ""))
	game._unhandled_key_input(_key_event(KEY_N, false))
	var race_track_1: String = String(game.music_player.current_track().get("id", ""))
	if race_track_1 == race_track_0:
		errors.append("pressing N during a race should advance to the next track")
	game._unhandled_key_input(_key_event(KEY_N, true))
	if game.music_player.station != "edm" or game.radio_station != "edm":
		errors.append("pressing Shift+N during a race should cycle station to 'edm', got %s" % game.music_player.station)
	# Mute toggle syncs music_player.muted
	game._toggle_mute()
	if not game.music_player.muted:
		errors.append("_toggle_mute() should mute music_player alongside RaceAudio")
	game._toggle_mute()
	if game.music_player.muted:
		errors.append("second _toggle_mute() should unmute music_player")
	# Pausing ducks music_player for "pause"
	game._set_paused(true)
	if not game.music_player.is_ducked("pause"):
		errors.append("pausing a race should duck music_player with reason 'pause'")
	game._set_paused(false)
	if game.music_player.is_ducked("pause"):
		errors.append("unpausing a race should release 'pause' ducking")

	# Editing a text field suppresses KEY_N / Shift+KEY_N
	var edit := LineEdit.new()
	game.add_child(edit)
	edit.grab_focus()
	edit.edit()
	var edit_station_before: String = game.music_player.station
	var edit_track_before: String = String(game.music_player.current_track().get("id", ""))
	game._unhandled_key_input(_key_event(KEY_N, false))
	game._unhandled_key_input(_key_event(KEY_N, true))
	if game.music_player.station != edit_station_before or String(game.music_player.current_track().get("id", "")) != edit_track_before:
		errors.append("KEY_N / Shift+KEY_N should be ignored while editing a LineEdit")
	edit.unedit()
	edit.free()

	game.race.dispose()
	game.race = null

	# Open-world free roam: KEY_N advances track, Shift+KEY_N cycles station, open_world.paused ducks music
	var ow := OpenWorld.new()
	ow.active = true
	ow.paused = false
	game.open_world = ow
	game.add_child(ow)
	game.menu_tint.hide()
	game._sync_music_state(true)
	if game.music_player.is_ducked("menu") or game.music_player.is_ducked("pause"):
		errors.append("during open-world driving music should not be ducked")
	game.music_player.set_station("all", false)
	game.radio_station = "all"
	var ow_track_0: String = String(game.music_player.current_track().get("id", ""))
	game._unhandled_key_input(_key_event(KEY_N, false))
	var ow_track_1: String = String(game.music_player.current_track().get("id", ""))
	if ow_track_1 == ow_track_0:
		errors.append("pressing N in open world should advance to the next track")
	game._unhandled_key_input(_key_event(KEY_N, true))
	if game.music_player.station != "edm" or game.radio_station != "edm":
		errors.append("pressing Shift+N in open world should cycle station to 'edm', got %s" % game.music_player.station)
	ow.paused = true
	game._sync_music_state(true)
	if not game.music_player.is_ducked("pause"):
		errors.append("pausing open world should duck music_player with reason 'pause'")
	var ow_station_paused: String = game.music_player.station
	game._unhandled_key_input(_key_event(KEY_N, true))
	if game.music_player.station != ow_station_paused:
		errors.append("Shift+N while open world is paused should be ignored")
	ow.active = false
	game.open_world = null
	ow.free()

	game.free()
	_restore_cfg(cfg_path, backup)

static func _key_event(code: Key, shift := false) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.shift_pressed = shift
	ev.pressed = true
	ev.echo = false
	return ev

func _restore_cfg(cfg_path: String, backup: PackedByteArray) -> void:
	if backup.is_empty():
		if FileAccess.file_exists(cfg_path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(cfg_path))
	else:
		var f := FileAccess.open(cfg_path, FileAccess.WRITE)
		if f:
			f.store_buffer(backup)
			f.close()
