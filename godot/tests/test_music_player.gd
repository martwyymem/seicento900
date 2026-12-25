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
	_test_toast_layout_non_overlap(errors)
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
	if MusicPlayer.BUILTIN_TRACKS.size() != 20 or mp.catalog.size() != 20:
		errors.append("expected 20 built-in tracks in BUILTIN_TRACKS/catalog, got %d / %d" % [MusicPlayer.BUILTIN_TRACKS.size(), mp.catalog.size()])
	var seen_builtin := {}
	var genre_counts := {"edm": 0, "numetal": 0, "hardrock": 0, "hiphop": 0}
	for entry in MusicPlayer.BUILTIN_TRACKS:
		var id := String(entry.get("id", ""))
		var g := String(entry.get("genre", ""))
		if id == "" or seen_builtin.has(id):
			errors.append("duplicate or empty built-in track id: '%s'" % id)
		seen_builtin[id] = true
		if genre_counts.has(g):
			genre_counts[g] = int(genre_counts[g]) + 1
		var found := mp.catalog.filter(func(t: Dictionary) -> bool: return String(t.get("id", "")) == id)
		if found.size() != 1:
			errors.append("builtin catalog should include track '%s' once, got %d" % [id, found.size()])
	for g in genre_counts:
		if int(genre_counts[g]) != 5:
			errors.append("expected 5 built-in %s tracks, got %d" % [g, int(genre_counts[g])])

	# Packaging guard: only res:// paths are treated as packaged for ResourceLoader / .ogg.import stripping
	if not MusicPlayer._is_packaged("res://audio/music/edm_neon_apex.ogg"):
		errors.append("_is_packaged should return true for res:// paths")
	if MusicPlayer._is_packaged("user://music/edm_custom.ogg") or MusicPlayer._is_packaged("/tmp/edm_custom.ogg"):
		errors.append("_is_packaged must return false for non-res:// paths")
	var res_import := MusicPlayer._discover_file_names(PackedStringArray(["numetal_chrome_riff.ogg.import"]), "res://audio/music/", {})
	if res_import.size() != 1 or String(res_import[0].id) != "numetal_chrome_riff" or String(res_import[0].title) != "Chrome Riff":
		errors.append("packaged res:// .ogg.import discovery mismatch: %s" % [res_import])
	var user_import := MusicPlayer._discover_file_names(PackedStringArray(["numetal_chrome_riff.ogg.import", "numetal_bad.ogg.remap"]), "user://music/", {})
	if not user_import.is_empty():
		errors.append("non-res:// discovery must ignore .ogg.import and .ogg.remap, got: %s" % [user_import])

	# Dynamic discovery of additional prefix-matched *.ogg files in a temporary user:// sandbox directory
	SaveData.sandboxed()
	Engine.remove_meta("save_safety_ran")
	var dir_path := SaveData.SANDBOX + "music_discovery_%d/" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(dir_path)
	var evil_tres := dir_path + "evil_payload.tres"
	var tf := FileAccess.open(evil_tres, FileAccess.WRITE)
	if tf:
		tf.store_string("[gd_resource type=\"Resource\" load_steps=2 format=3]\n\n[ext_resource type=\"Script\" path=\"res://tests/save_safety_payload.gd\" id=\"1\"]\n\n[resource]\nscript = ExtResource(\"1\")\n")
		tf.close()
	var remap_file := dir_path + "numetal_evil_redirect.ogg.remap"
	var rf := FileAccess.open(remap_file, FileAccess.WRITE)
	if rf:
		rf.store_string("[remap]\n\npath=\"%s\"\n" % evil_tres)
		rf.close()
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
	if edm_tracks.size() != 6:
		errors.append("dynamic discovery should find 1 extra edm_ track (expected 6 edm tracks, got %d)" % edm_tracks.size())
	var extra_edm := edm_tracks.filter(func(t: Dictionary) -> bool: return String(t.id) == "edm_afterburner_pulse")
	if extra_edm.size() != 1 or String(extra_edm[0].title) != "Afterburner Pulse" or String(extra_edm[0].station) != "PULSE FM · EDM":
		errors.append("discovered edm track metadata mismatch: %s" % [extra_edm])
	# Under user://, .ogg.import and .ogg.remap MUST be ignored (no ResourceLoader attack surface)
	if mp.catalog.any(func(t: Dictionary) -> bool: return String(t.id) in ["numetal_chrome_riff", "numetal_evil_redirect", "evil_payload", "unknown_ignored", "edm_not_audio"]):
		errors.append("user:// discovery must ignore .ogg.import, .ogg.remap, .tres, unmatched prefixes, and non-.ogg files")
	if MusicPlayer.has_audio_file(dir_path + "numetal_evil_redirect.ogg"):
		errors.append("has_audio_file must not follow user:// .remap via ResourceLoader")
	for unsafe_path in [
		dir_path + "numetal_evil_redirect.ogg",
		remap_file,
		dir_path + "numetal_chrome_riff.ogg.import",
		evil_tres,
		dir_path + "edm_afterburner_pulse.ogg", # 0-byte file, invalid Ogg magic
	]:
		if MusicPlayer.load_stream_safe(unsafe_path) != null:
			errors.append("load_stream_safe should return null for unsafe/invalid user:// file '%s'" % unsafe_path)
	if Engine.has_meta("save_safety_ran"):
		Engine.remove_meta("save_safety_ran")
		errors.append("MusicPlayer executed a user:// .remap/.tres payload script via ResourceLoader!")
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
	for extra_path in [remap_file, evil_tres]:
		if FileAccess.file_exists(extra_path):
			DirAccess.remove_absolute(extra_path)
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
	# Filter checks (5 tracks per genre = 20 total built-in) & round-robin interleaving on "all"
	var all_tracks := mp.tracks_for_station("all")
	if all_tracks.size() != 20:
		errors.append("All Mix should contain all 20 built-in tracks, got %d" % all_tracks.size())
	var expected_order := ["edm", "numetal", "hardrock", "hiphop"]
	if all_tracks.size() >= 8:
		var first_four: Array[String] = []
		var next_four: Array[String] = []
		for i in 4:
			first_four.append(String(all_tracks[i].get("genre", "")))
			next_four.append(String(all_tracks[i + 4].get("genre", "")))
		if first_four != expected_order or next_four != expected_order:
			errors.append("All Mix should interleave genres round-robin %s, got %s / %s" % [expected_order, first_four, next_four])
	if not mp.tracks_for_station("off").is_empty():
		errors.append("Off station should have 0 tracks")
	for genre in expected_order:
		var list := mp.tracks_for_station(genre)
		if list.size() != 5 or list.any(func(t: Dictionary) -> bool: return String(t.genre) != genre):
			errors.append("tracks_for_station(%s) should return 5 %s tracks, got %d" % [genre, genre, list.size()])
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
	# Advancing across "all" visits all 4 genres in the first 4 tracks & keeps track_index synced to catalog
	var start_id := String(mp.current_track().get("id", ""))
	var played_genres: Array[String] = [String(mp.current_track().get("genre", ""))]
	for _step in 3:
		mp.next_track(1)
		played_genres.append(String(mp.current_track().get("genre", "")))
		if mp.track_index < 0 or mp.track_index >= mp.catalog.size() or String(mp.catalog[mp.track_index].get("id", "")) != String(mp.current_track().get("id", "")):
			errors.append("track_index (%d) out of sync with current_track '%s'" % [mp.track_index, mp.current_track().get("id", "")])
	if played_genres != expected_order:
		errors.append("stepping All Mix should cycle genres %s in first 4 tracks, got %s" % [expected_order, played_genres])
	for _back in 3:
		mp.next_track(-1)
	if String(mp.current_track().get("id", "")) != start_id:
		errors.append("next_track(-1) x3 should step back to %s, got %s" % [start_id, mp.current_track().get("id", "")])

	# Automatic track rollover (_on_track_finished): suppresses toast on menu/pause, shows toast while driving
	mp._process(MusicPlayer.TOAST_DURATION + 1.0)
	var before_menu_finish := String(mp.current_track().get("id", ""))
	mp.set_ducked(true, "menu")
	mp._on_track_finished()
	var after_menu_finish := String(mp.current_track().get("id", ""))
	if after_menu_finish == before_menu_finish:
		errors.append("_on_track_finished() should advance track even while ducked for menu")
	if mp.is_toast_active():
		errors.append("_on_track_finished() must suppress NOW PLAYING toast while ducked for 'menu'")
	mp.set_ducked(false, "menu")
	mp.set_ducked(true, "pause")
	var before_pause_finish := after_menu_finish
	mp._on_track_finished()
	var after_pause_finish := String(mp.current_track().get("id", ""))
	if after_pause_finish == before_pause_finish:
		errors.append("_on_track_finished() should advance track even while ducked for pause")
	if mp.is_toast_active():
		errors.append("_on_track_finished() must suppress NOW PLAYING toast while ducked for 'pause'")
	mp.set_ducked(false, "pause")
	mp._on_track_finished()
	if String(mp.current_track().get("id", "")) == after_pause_finish:
		errors.append("_on_track_finished() while driving should advance track")
	if not mp.is_toast_active() or String(mp.toast_text().get("title", "")) != String(mp.current_track().get("title", "")):
		errors.append("_on_track_finished() while driving unducked should display toast for new track")

	# Multi-track genre station stays inside that genre when pressing next_track
	mp.set_station("edm", false)
	if String(mp.current_track().get("id", "")) != "edm_neon_apex":
		errors.append("edm station should select edm_neon_apex, got %s" % mp.current_track().get("id", ""))
	mp.next_track(1)
	var second_edm_id := String(mp.current_track().get("id", ""))
	if String(mp.current_track().get("genre", "")) != "edm" or second_edm_id == "edm_neon_apex":
		errors.append("next_track on multi-track edm station should advance to next edm track, got %s" % second_edm_id)
	# Calling set_station() with the same station does NOT restart playback (still shows toast if announce=true)
	mp._process(MusicPlayer.TOAST_DURATION + 1.0)
	var sig_count_before := signals_seen.size()
	mp.set_station("edm", false)
	if String(mp.current_track().get("id", "")) != second_edm_id or signals_seen.size() != sig_count_before or mp.is_toast_active():
		errors.append("set_station(same, false) should not restart playback or pop toast (id=%s, sigs=%d->%d, toast=%s)" % [
			mp.current_track().get("id", ""), sig_count_before, signals_seen.size(), mp.is_toast_active()])
	mp.set_station("edm", true)
	if String(mp.current_track().get("id", "")) != second_edm_id or signals_seen.size() != sig_count_before or not mp.is_toast_active():
		errors.append("set_station(same, true) should keep playing without restart while announcing toast")
	# Single-track station next_track advances across full catalog
	mp.catalog = [
		MusicPlayer.BUILTIN_TRACKS[0].duplicate(),
		MusicPlayer.BUILTIN_TRACKS[5].duplicate(),
	]
	mp.set_station("edm", false)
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
	# All 20 built-in Logic Pro soundtrack tracks should load as valid Ogg Vorbis streams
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

static func _anchored_rect(safe_rect: Rect2, c: Control) -> Rect2:
	var x0 := safe_rect.position.x + c.anchor_left * safe_rect.size.x + c.offset_left
	var y0 := safe_rect.position.y + c.anchor_top * safe_rect.size.y + c.offset_top
	var x1 := safe_rect.position.x + c.anchor_right * safe_rect.size.x + c.offset_right
	var y1 := safe_rect.position.y + c.anchor_bottom * safe_rect.size.y + c.offset_bottom
	return Rect2(Vector2(x0, y0), Vector2(maxf(0.0, x1 - x0), maxf(0.0, y1 - y0)))

func _test_toast_layout_non_overlap(errors: Array[String]) -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var mp := MusicPlayer.new()
	root.add_child(mp)
	mp.set_station("hardrock", true)

	var race_hud := RaceHud.new()
	root.add_child(race_hud)
	race_hud.set_anchors_preset(Control.PRESET_TOP_LEFT)
	race_hud.set_hints(true)
	var ow_hud := OpenWorldHud.new()
	root.add_child(ow_hud)
	ow_hud.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ow_hud.help_label.visible = true
	var rows: Array = []
	for i in 8:
		rows.append({"pos": i + 1, "name": "Driver %d" % (i + 1), "gap": "+%.1fs" % (i * 0.4), "is_player": i == 0})
	ow_hud.set_standings(rows, CmrStyle.ORANGE)
	ow_hud.set_street("UL. DWORCOWA")

	var title_fs_720 := 0
	var title_fs_1080 := 0
	for canvas in [Vector2(1280.0, 720.0), Vector2(1920.0, 1080.0)]:
		var safe := HudLayout.safe_rect(canvas)
		mp._style_toast(canvas)
		var fs := mp._toast_title_label.get_theme_font_size("font_size")
		if canvas.y < 800.0:
			title_fs_720 = fs
		else:
			title_fs_1080 = fs
		var toast_r := mp.toast_rect_for(canvas)
		if toast_r.size.x <= 100.0 or toast_r.size.y <= 40.0 or not safe.encloses(toast_r):
			errors.append("toast rect %s should fit inside safe zone %s at %s" % [toast_r, safe, canvas])
		# Check RaceHud panels at this canvas
		race_hud.size = canvas
		race_hud._layout()
		for pair in [
			["RaceHud.clock", race_hud.clock],
			["RaceHud.dash", race_hud.dash],
			["RaceHud.pitwall", race_hud.pitwall],
			["RaceHud.minimap", race_hud.minimap],
			["RaceHud.pacenote", race_hud.pacenote],
			["RaceHud.help", race_hud.help],
		]:
			var r := _anchored_rect(safe, pair[1] as Control)
			if toast_r.intersects(r):
				errors.append("toast %s overlaps %s %s at %s" % [toast_r, pair[0], r, canvas])
		# Check OpenWorldHud panels at this canvas (including 8-row tower, street plate & control hints)
		ow_hud.size = canvas
		ow_hud._layout()
		for pair in [
			["OpenWorldHud.tower", ow_hud.tower],
			["OpenWorldHud.minimap", ow_hud.minimap],
			["OpenWorldHud.speedo", ow_hud.speedo],
			["OpenWorldHud.street_plate", ow_hud.street_plate],
			["OpenWorldHud.help_label", ow_hud.help_label],
		]:
			var r := _anchored_rect(safe, pair[1] as Control)
			if toast_r.intersects(r):
				errors.append("toast %s overlaps %s %s at %s" % [toast_r, pair[0], r, canvas])

	if title_fs_720 < 14 or title_fs_720 > title_fs_1080:
		errors.append("toast title font should scale cleanly with resolution (720p=%d, 1080p=%d)" % [title_fs_720, title_fs_1080])

	race_hud.free()
	ow_hud.free()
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
	# Event result card & StoryCard in open world duck for "menu" and block KEY_N / Shift+KEY_N
	ow.paused = false
	ow._result = {"pos": 1}
	game._sync_music_state(true)
	if not game.music_player.is_ducked("menu"):
		errors.append("open world event result card should duck music_player with reason 'menu'")
	var res_track_before: String = String(game.music_player.current_track().get("id", ""))
	game._unhandled_key_input(_key_event(KEY_N, false))
	if String(game.music_player.current_track().get("id", "")) != res_track_before:
		errors.append("KEY_N while open world result card is open should be ignored")
	ow._result = {}
	ow.story = StoryDirector.attach(ow)
	ow.story.card.play([{"title": "Test", "lines": [["mirek", "Hold on."]]}])
	game._sync_music_state(true)
	if not game.music_player.is_ducked("menu"):
		errors.append("open world StoryCard should duck music_player with reason 'menu'")
	var story_track_before: String = String(game.music_player.current_track().get("id", ""))
	game._unhandled_key_input(_key_event(KEY_N, false))
	if String(game.music_player.current_track().get("id", "")) != story_track_before:
		errors.append("KEY_N while open world StoryCard is open should be ignored")
	ow.story.card.play([])
	game._sync_music_state(true)
	if game.music_player.is_ducked("menu"):
		errors.append("closing StoryCard should release 'menu' ducking in open world")
	# Physical-only KEY_N event also works cleanly
	var phys_only := InputEventKey.new()
	phys_only.physical_keycode = KEY_N
	phys_only.keycode = KEY_NONE
	phys_only.pressed = true
	var phys_track_before: String = String(game.music_player.current_track().get("id", ""))
	game._unhandled_key_input(phys_only)
	if String(game.music_player.current_track().get("id", "")) == phys_track_before:
		errors.append("physical_keycode-only KEY_N should advance track during open-world driving")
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
