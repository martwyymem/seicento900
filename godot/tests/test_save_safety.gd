## Saves and settings a player may have been handed. ConfigFile.load parses Variant text, which accepts
## `Resource("path")` / `Object(...)`: a shared cfg naming a crafted .tres with an embedded script would run it. Every
## user:// ConfigFile read goes through SaveData.load_cfg/load_cfg_into, which refuses such a file (checked here with a
## real payload script, first loading it the unsafe way to prove the test would notice). The JSON save loaders
## (championship, rally, campaign, open world, the AI's memory, lap records) survive garbage and wrong types.
extends RefCounted

var completed := false
var errors: Array[String] = []

const WORLD_ASSETS := preload("res://scripts/ui/world_assets.gd")
const PAYLOAD := "res://tests/save_safety_payload.gd"
const GARBAGE := ["[]", "\"x\"", "5", "null", "{}", "{\"stages\": 5}", "[1, 2, 3]", "{\"table\": 5}", "{\"tracks\": 7, \"v\": 1}",
	"{\"tracks\": {\"a\": 5}, \"v\": 1}", "{\"v\": [1], \"tracks\": {}}", "{not json at all"]

func check(ok: bool, what: String) -> void:
	if not ok:
		errors.append(what)

func run() -> Array:
	SaveData.sandboxed() # (makes the sandbox folder these files go in)
	_cfg_loading()
	_json_garbage()
	_world_progress()
	_stores()
	_lap_ghosts()
	_game_loaders()
	_world_assets()
	_music_player()
	_town_map_snapshot()
	completed = true
	return errors

# ---------------- ConfigFile ----------------
func _evil_tres(name: String) -> String:
	var path := SaveData.SANDBOX + name
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("[gd_resource type=\"Resource\" load_steps=2 format=3]\n\n[ext_resource type=\"Script\" path=\"%s\" id=\"1\"]\n\n[resource]\nscript = ExtResource(\"1\")\n" % PAYLOAD)
	f.close()
	return path

func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

func _ran() -> bool:
	var r: bool = Engine.has_meta("save_safety_ran")
	Engine.remove_meta("save_safety_ran")
	return r

func _cfg_loading() -> void:
	Engine.remove_meta("save_safety_ran")
	var cfg_path := SaveData.SANDBOX + "save_safety_test.cfg"
	# positive control: the unsafe load really does run a crafted resource's script, so the checks below mean something
	var control := _evil_tres("save_safety_control.tres")
	_write(cfg_path, "[graphics]\nquality=1\nr=Resource(\"%s\")\n" % control)
	var raw := ConfigFile.new()
	raw.load(cfg_path)
	check(_ran(), "positive control: ConfigFile.load should have run the payload script (the test cannot show the fix otherwise)")
	var variants := {
		"Resource": "r=Resource(\"%s\")",
		"spaced": "r = Resource  (\"%s\")",
		"control char": "r=Resource\u0001(\"%s\")",
		"comment between": "r=Resource ; hi\n\t(\"%s\")",
		"ExtResource": "r=ExtResource(\"%s\")",
		"Object": "r=Object(Resource,\"script\":null)",
		"nested": "r={\"a\": [Resource(\"%s\")]}",
	}
	var n := 0
	for label in variants:
		n += 1
		var tres := _evil_tres("save_safety_evil_%d.tres" % n)
		var body: String = variants[label] % tres if "%s" in variants[label] else variants[label]
		_write(cfg_path, "[graphics]\nquality=1\n%s\n" % body)
		check(SaveData.has_object_syntax(FileAccess.get_file_as_string(cfg_path)), "%s: object syntax not detected" % label)
		var cfg := SaveData.load_cfg(cfg_path)
		check(not _ran(), "%s: the payload script ran while loading a settings file" % label)
		check(cfg.get_sections().is_empty(), "%s: a refused file should give an empty ConfigFile" % label)
		var into := ConfigFile.new()
		check(SaveData.load_cfg_into(into, cfg_path) == ERR_INVALID_DATA and into.get_sections().is_empty(), "%s: load_cfg_into should refuse with ERR_INVALID_DATA" % label)
	# normal settings still load, including every value kind the game saves
	var ok := ConfigFile.new()
	ok.set_value("graphics", "quality", 2)
	ok.set_value("graphics", "vsync", true)
	ok.set_value("graphics", "scale", 0.75)
	ok.set_value("paint", "stock", "Rosso Corsa")
	ok.set_value("skies", "res://sky/a.hdr", {"stamp": 5, "sun": Vector3(1, 2, 3), "tint": Color(0.1, 0.2, 0.3), "dir": Vector2(1, 0)})
	ok.set_value("hud", "list", [1, "two", 3.0])
	ok.set_value("note", "text", "Resource is just a word here, and so is Object")
	ok.save(cfg_path)
	var back := SaveData.load_cfg(cfg_path)
	check(int(back.get_value("graphics", "quality", -1)) == 2 and bool(back.get_value("graphics", "vsync", false)) and absf(float(back.get_value("graphics", "scale", 0.0)) - 0.75) < 1e-6,
		"a normal settings file should load")
	check(String(back.get_value("paint", "stock", "")) == "Rosso Corsa", "a saved paint should load")
	var sky: Dictionary = back.get_value("skies", "res://sky/a.hdr", {})
	check(sky.get("sun") == Vector3(1, 2, 3) and sky.get("tint") == Color(0.1, 0.2, 0.3), "cache values (Vector3, Color) should load")
	check(String(back.get_value("note", "text", "")).begins_with("Resource is just a word"), "a string that merely contains the word should load")
	check(SaveData.load_cfg(SaveData.SANDBOX + "save_safety_missing.cfg").get_sections().is_empty(), "a missing file gives an empty ConfigFile")
	check(SaveData.load_cfg_into(ConfigFile.new(), SaveData.SANDBOX + "save_safety_missing.cfg") == ERR_FILE_NOT_FOUND, "a missing file is ERR_FILE_NOT_FOUND")
	# the call sites: a game-side reader given an evil file runs nothing
	var garage := SaveData.path(CarCatalog.PAINT_SAVE)
	var saved_garage = FileAccess.get_file_as_string(garage) if FileAccess.file_exists(garage) else null
	_write(garage, "[paint]\nstock=Resource(\"%s\")\n" % _evil_tres("save_safety_evil_garage.tres"))
	CarCatalog.saved_paint("stock", Color.RED)
	CarCatalog.save_paint("stock", Color.RED)
	check(not _ran(), "CarCatalog's garage.cfg read ran a payload script")
	if saved_garage == null:
		DirAccess.remove_absolute(garage)
	else:
		_write(garage, saved_garage)
	DirAccess.remove_absolute(cfg_path)

# ---------------- JSON loaders ----------------
func _json_garbage() -> void:
	for text in GARBAGE:
		var parsed = SaveData.parse_json(text)
		var c := SaveData.clean_championship(parsed)
		check(c.is_empty() or (c.get("table") is Dictionary and c.get("round") is int), "championship cleaner kept %s" % text)
		if parsed is Dictionary:
			check(Campaign.migrate(Campaign.clean_progress(parsed)) is Dictionary, "campaign cleaner failed on %s" % text)
		check(SaveData.clean_carried_car(parsed) is Dictionary, "carried-car cleaner failed on %s" % text)
	var messy := SaveData.clean_championship({"round": [2], "scored": "yes", "table": {"a": 5, "b": {"points": [1], "name": [], "wins": "3"}},
		"config": 7, "car": {"parts": 3, "pull": {}}})
	check(not messy.is_empty() and int(messy.round) == -1 and messy.scored == false, "a championship with wrong-typed round/scored should clean to defaults (%s)" % [messy])
	check(messy.table.size() == 1 and messy.table.b.points == 0 and messy.table.b.wins == 3 and messy.table.b.name == "?", "table entries should be rebuilt typed (%s)" % [messy.table])
	check(not messy.has("config") and messy.car.parts.is_empty(), "a non-Dictionary config is dropped and the car cleaned (%s)" % [messy])
	var good := {"round": 3, "scored": true, "table": {"7": {"id": 7, "name": "A", "number": 7, "color": "ff0000", "is_player": true, "points": 25, "wins": 1}},
		"config": {"calendar": ["monza"]}, "car": {"parts": {"Engine": 0.5}, "pull": 0.1, "used": 4, "serviced": false}}
	var kept := SaveData.clean_championship(good)
	check(kept.round == 3 and kept.scored and kept.table["7"] == good.table["7"] and kept.config == good.config and kept.car == good.car, "a valid championship should survive cleaning (%s)" % [kept])
	# the campaign file, on a file of this suite's own
	var saved_file := Campaign.save_file
	Campaign.save_file = "test_save_safety_campaign.json"
	for text in GARBAGE + ["{\"unlocked\": [1], \"best_pos\": 3, \"trophies\": 9, \"arc\": {}, \"missions\": []}"]:
		_write(SaveData.path(Campaign.save_file), text)
		var prog := Campaign.load_progress()
		check(prog.get("unlocked", 0) is int and prog.get("trophies", []) is Array and prog.get("best_pos", {}) is Dictionary,
			"campaign progress from %s has wrong types: %s" % [text, prog])
	DirAccess.remove_absolute(SaveData.path(Campaign.save_file))
	Campaign.save_file = saved_file

func _world_progress() -> void:
	for text in GARBAGE + ["{\"pos\": 5, \"roads\": 3, \"mods\": \"x\", \"landmarks\": {}, \"tips\": 1, \"hour\": [1], \"fans\": {}, \"weather_dynamic\": []}",
			"{\"pos\": [\"a\", null, {}], \"roads\": [[1], \"b\"]}"]:
		var w := WorldProgress.from_dict(SaveData.parse_json(text))
		check(w != null and w.roads is Dictionary, "WorldProgress.from_dict failed on %s" % text)
	var w := WorldProgress.from_dict({"pos": [1.5, 2.5, 0.5], "roads": [3, 4], "fans": 12, "hour": 7.5, "weather_dynamic": false, "mods": ["a"]})
	check(w.has_pos and w.pos == Vector2(1.5, 2.5) and w.roads.size() == 2 and w.fans == 12 and w.hour == 7.5 and not w.weather_dynamic and w.mods.has("a"),
		"a valid open-world save should still load")
	# malformed traps, live sub-fields, out-of-range car_class and negative counters are sanitized cleanly
	var messy := WorldProgress.from_dict({
		"traps": {"t0": [1], "t1": "bad", "t2": -10.0, "t3": 115.5},
		"live": {"tries": [], "done": "x", "bronze": -2, "fails": {"sprint": {}}, "kinds": {"sprint": "x"}},
		"car_class": 999,
		"fans": -500,
		"best_chain": -42,
		"odometer": -12.5,
	})
	check(messy.traps.get("t0", -1.0) is float and is_equal_approx(float(messy.traps.get("t0", -1.0)), 0.0)
			and is_equal_approx(float(messy.traps.get("t1", -1.0)), 0.0)
			and is_equal_approx(float(messy.traps.get("t2", -1.0)), 0.0)
			and is_equal_approx(float(messy.traps.get("t3", -1.0)), 115.5),
		"WorldProgress.from_dict should sanitize traps to non-negative floats (%s)" % [messy.traps])
	check(messy.car_class == maxi(CarCatalog.KEYS.size() - 1, 0),
		"out-of-range high car_class should clamp (%d)" % messy.car_class)
	check(messy.fans == 0 and messy.best_chain == 0 and is_equal_approx(messy.odometer, 0.0),
		"negative fans/best_chain/odometer should clamp to 0")
	check(WorldProgress.from_dict({"car_class": -5}).car_class == 0,
		"negative car_class should clamp to 0")
	check(messy.live.get("tries", -1) is int and int(messy.live.get("tries", -1)) == 0
			and (messy.live.get("fails", {}) as Dictionary).get("sprint", -1) is int
			and (messy.live.get("kinds", {}) as Dictionary).get("sprint", -1) is int,
		"WorldProgress.from_dict should sanitize live sub-fields (%s)" % [messy.live])
	# LiveEvents.ease_field() and record_live() both run cleanly on the sanitized save
	var le := LiveEvents.new(null, 1)
	le.stats = messy.live
	var ev := {"mkind": "sprint", "difficulty": "hard", "base_difficulty": "hard"}
	le.ease_field(ev)
	check(ev.has("fails") and int(ev.fails) == 0,
		"LiveEvents.ease_field failed on sanitized WorldProgress.live (%s)" % [ev])
	messy.record_live("sprint", 1)
	check(int(messy.live.get("tries", 0)) == 1 and int(messy.live.get("done", 0)) == 1
			and int(messy.live.get("bronze", 0)) == 1 and int((messy.live.get("kinds", {}) as Dictionary).get("sprint", 0)) == 1,
		"WorldProgress.record_live failed on sanitized live stats (%s)" % [messy.live])
	# record_live() also survives in-memory mutated dictionaries
	messy.live["tries"] = [1]
	messy.live["fails"] = {"sprint": {}}
	messy.record_live("sprint", 0)
	check(int(messy.live.get("tries", 0)) == 1 and int((messy.live.get("fails", {}) as Dictionary).get("sprint", 0)) == 1,
		"WorldProgress.record_live should survive mutated live fields (%s)" % [messy.live])
	le.ease_field(ev)
	check(int(ev.fails) == 1, "LiveEvents.ease_field should read fail count after record_live (%s)" % [ev])
	# corrupt non-dict open_world.json is quarantined as .bad and returns a fresh WorldProgress
	var wp_path := SaveData.path(WorldProgress.SAVE_FILE)
	var wp_bad := wp_path + ".bad"
	var saved_wp = FileAccess.get_file_as_string(wp_path) if FileAccess.file_exists(wp_path) else null
	var saved_wp_bad = FileAccess.get_file_as_string(wp_bad) if FileAccess.file_exists(wp_bad) else null
	if FileAccess.file_exists(wp_bad):
		DirAccess.remove_absolute(wp_bad)
	for bad_text in ["[1, 2, 3]", "{broken"]:
		_write(wp_path, bad_text)
		var loaded_wp := WorldProgress.load_progress()
		check(loaded_wp != null and not loaded_wp.has_pos and loaded_wp.fans == 0,
			"WorldProgress.load_progress should return fresh progress for %s" % bad_text)
		check(FileAccess.file_exists(wp_bad) and not FileAccess.file_exists(wp_path),
			"WorldProgress.load_progress should quarantine %s as .bad" % bad_text)
		DirAccess.remove_absolute(wp_bad)
	if saved_wp == null:
		if FileAccess.file_exists(wp_path):
			DirAccess.remove_absolute(wp_path)
	else:
		_write(wp_path, saved_wp)
	if saved_wp_bad == null:
		if FileAccess.file_exists(wp_bad):
			DirAccess.remove_absolute(wp_bad)
	else:
		_write(wp_bad, saved_wp_bad)

func _stores() -> void:
	var prev_brain = Brain._store
	var prev_laps = LapRecords._store
	var brain_path := SaveData.path("brain.json")
	var laps_path := SaveData.path(LapRecords.FILE)
	var saved := {}
	for p in [brain_path, laps_path, brain_path + ".bad", laps_path + ".bad"]:
		saved[p] = FileAccess.get_file_as_string(p) if FileAccess.file_exists(p) else null
	var was_brain := Brain.use_disk
	var was_laps := LapRecords.use_disk
	Brain.use_disk = true
	LapRecords.use_disk = true
	for text in GARBAGE + ["{\"v\": %d, \"tracks\": {\"monza\": [1]}}" % Brain.VER, "{\"v\": %d, \"tracks\": {\"monza\": {\"dry\": 5}}}" % LapRecords.VER]:
		var is_laps_only: bool = "\"dry\": 5" in text
		_write(brain_path, text)
		_write(laps_path, text)
		Brain._store = null
		LapRecords._store = null
		var b := Brain.load_store()
		var l := LapRecords.load_store()
		check(b.get("tracks") is Dictionary and ((b.tracks as Dictionary).is_empty() or is_laps_only) and l.get("tracks") is Dictionary and (l.tracks as Dictionary).is_empty(),
			"Brain/LapRecords did not fall back to a fresh store for %s" % text)
		check(LapRecords.record("monza", "dry").is_empty() and Brain.dec([[1], "x", null, 2], 4).size() == 4, "reading a fresh store failed for %s" % text)
	# not even valid JSON: set aside as .bad
	_write(brain_path, "{broken")
	Brain._store = null
	Brain.load_store()
	check(FileAccess.file_exists(brain_path + ".bad") and not FileAccess.file_exists(brain_path), "an unreadable brain.json should be kept as brain.json.bad")
	# a valid store is kept
	_write(laps_path, JSON.stringify({"v": LapRecords.VER, "tracks": {"monza": {"dry": {"t": 81.5, "car": "stock"}}}, "ghost": {"solo": true, "race": false}}))
	LapRecords._store = null
	check(is_equal_approx(float(LapRecords.record("monza", "dry").get("t", 0.0)), 81.5), "a valid lap-records file should load")
	for p in saved:
		if saved[p] == null:
			DirAccess.remove_absolute(p)
		else:
			_write(p, saved[p])
	Brain.use_disk = was_brain
	LapRecords.use_disk = was_laps
	Brain._store = prev_brain
	LapRecords._store = prev_laps

# ---------------- LapRecords ghosts ----------------
func _lap_ghosts() -> void:
	Engine.remove_meta("save_safety_ran")
	var was_disk := LapRecords.use_disk
	LapRecords.use_disk = true
	var track := "_test_safety_ghost"
	DirAccess.make_dir_recursive_absolute(SaveData.path(LapRecords.GHOST_DIR))
	var gpath := LapRecords._ghost_path(track, "dry")
	# 1. crafted Object/Resource-encoded binary var fails cleanly without executing or loading objects
	var obj_f := FileAccess.open(gpath, FileAccess.WRITE)
	obj_f.store_var(Resource.new(), true)
	obj_f.close()
	check(LapRecords.load_ghost(track, "dry").is_empty(),
		"LapRecords.load_ghost accepted an Object/Resource-encoded ghost file")
	check(not _ran(), "LapRecords.load_ghost unexpectedly ran a script")
	# 2. garbage bytes, empty array, wrong stride, and oversized sample count header all fail cleanly
	_write(gpath, "not a ghost blob at all")
	check(LapRecords.load_ghost(track, "dry").is_empty(), "LapRecords.load_ghost accepted garbage bytes")
	var bad_f := FileAccess.open(gpath, FileAccess.WRITE)
	bad_f.store_var(PackedFloat32Array([1.0, 2.0, 3.0]))
	bad_f.close()
	check(LapRecords.load_ghost(track, "dry").is_empty(), "LapRecords.load_ghost accepted wrong-stride array")
	var empty_f := FileAccess.open(gpath, FileAccess.WRITE)
	empty_f.store_var(PackedFloat32Array())
	empty_f.close()
	check(LapRecords.load_ghost(track, "dry").is_empty(), "LapRecords.load_ghost accepted empty array")
	var cap_f := FileAccess.open(gpath, FileAccess.WRITE)
	cap_f.store_32(8 + LapRecords.STRIDE * (LapRecords.MAX_GHOST_SAMPLES + 1) * 4)
	cap_f.store_32(TYPE_PACKED_FLOAT32_ARRAY)
	cap_f.store_32(LapRecords.STRIDE * (LapRecords.MAX_GHOST_SAMPLES + 1))
	cap_f.close()
	check(LapRecords.load_ghost(track, "dry").is_empty(), "LapRecords.load_ghost accepted oversized sample header")
	# 3. NaN / INF / -INF values in a stride-aligned PackedFloat32Array are rejected
	for bad_val in [NAN, INF, -INF]:
		var bad_arr := PackedFloat32Array()
		for i in LapRecords.STRIDE:
			bad_arr.append(float(i))
		bad_arr[3] = bad_val
		var f := FileAccess.open(gpath, FileAccess.WRITE)
		f.store_var(bad_arr)
		f.close()
		check(LapRecords.load_ghost(track, "dry").is_empty(),
			"LapRecords.load_ghost accepted non-finite ghost value (%s)" % bad_val)
	# 4. valid ghost round-trips cleanly
	var good := PackedFloat32Array()
	for i in LapRecords.STRIDE * 2:
		good.append(float(i) * 0.5)
	LapRecords._save_ghost(track, "dry", good)
	check(LapRecords.load_ghost(track, "dry") == good, "LapRecords.load_ghost failed to read back a valid ghost")
	if FileAccess.file_exists(gpath):
		DirAccess.remove_absolute(gpath)
	LapRecords.use_disk = was_disk

# ---------------- Game: championship, rally, settings ----------------
func _game_loaders() -> void:
	var names := ["championship.json", "championship.json.bad", "rally.json", "rally.json.bad", "graphics.cfg", "race_settings.cfg"]
	var saves := {}
	for f in names:
		var p := SaveData.path(f)
		saves[p] = FileAccess.get_file_as_string(p) if FileAccess.file_exists(p) else null
	var game = load("res://ui/game.tscn").instantiate()
	(Engine.get_main_loop() as SceneTree).root.add_child(game)
	# an evil graphics.cfg / race_settings.cfg is not run
	Engine.remove_meta("save_safety_ran")
	_write(SaveData.path("graphics.cfg"), "[graphics]\nquality=Resource(\"%s\")\n" % _evil_tres("save_safety_evil_gfx.tres"))
	_write(SaveData.path("race_settings.cfg"), "[race]\nlaps=Resource(\"%s\")\n" % _evil_tres("save_safety_evil_race.tres"))
	game._load_graphics_settings()
	game._load_race_settings()
	game._save_graphics_settings()
	check(not _ran(), "Game's settings loaders ran a payload script")
	# championship
	var cpath := SaveData.path("championship.json")
	for text in GARBAGE + ["{\"round\": [1], \"table\": {}, \"config\": 5, \"car\": 9}",
			"{\"round\": 99, \"table\": {}}", "{\"round\": 1, \"scored\": [], \"table\": {\"a\": {\"points\": {}}}, \"config\": {\"opponents\": [3], \"calendar\": 4}}"]:
		_write(cpath, text)
		game.champ_data = {}
		game._load_championship()
		check(game.champ_data.get("table") is Dictionary and game.champ_data.get("round") is int and game._calendar() is Array and not game._calendar().is_empty(),
			"championship loader left a bad state for %s: %s" % [text, game.champ_data])
		check(game._sorted_standings() is Array and (game._season().opponents is int or game._season().opponents is float), "championship readers failed after loading %s" % text)
		DirAccess.remove_absolute(cpath + ".bad")
	_write(cpath, "[1,")
	game._load_championship()
	check(FileAccess.file_exists(cpath + ".bad") and game.champ_data.round == 0, "an unreadable championship.json should be set aside as .bad")
	# rally
	var rpath := SaveData.path("rally.json")
	var key: String = Rally.EVENTS[0].key
	var rally_garbage := GARBAGE + ["{\"key\": \"%s\", \"results\": 5, \"stage_index\": [1], \"parts\": 3, \"player\": \"x\", \"service_log\": 4, \"car\": 7}" % key,
		"{\"key\": \"%s\", \"stage_index\": 2, \"results\": [{\"player\": 5, \"rivals\": 3}]}" % key,
		"{\"key\": [1]}", "{\"key\": \"%s\", \"results\": [{\"player\": {\"time\": [], \"penalty\": 0, \"penalties\": [], \"dnf\": false, \"splits\": []}, \"rivals\": []}]}" % key]
	for text in rally_garbage:
		_write(rpath, text)
		game.rally_event = null
		game._load_rally()
		var ev: RallyEvent = game.rally_event
		check(ev != null and ev.stage_index <= ev.results.size() and ev.stage_index <= ev.stage_count(), "rally loader left a bad state for %s" % text)
		if ev != null:
			check(ev.standings().size() > 0 and (ev.results.is_empty() or ev.stage_results(0).size() > 0), "rally readers failed after loading %s" % text)
		check(game.rally_car is Dictionary, "rally car is not a Dictionary after %s" % text)
		DirAccess.remove_absolute(rpath + ".bad")
	# a rally save that round-trips
	game.rally_event = null
	game._new_rally(key)
	game._rally().record_stage(100.0, [["cut", 5.0]], false, [30.0, 60.0, 100.0], [{"id": 1, "time": 101.0, "splits": [], "dnf": false, "note": ""}, {"id": 2, "time": null, "splits": [], "dnf": true, "note": "off"}])
	game._save_rally()
	game.rally_event = null
	game._load_rally()
	check(game.rally_event.results.size() == 1 and game.rally_event.stage_index == 1 and game.rally_event.standings().size() > 0, "a valid rally save should round-trip")
	game.free()
	for p in saves:
		if saves[p] == null:
			DirAccess.remove_absolute(p)
		else:
			_write(p, saves[p])

# ---------------- WorldAssets (user://assets) ----------------
func _write_bytes(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()

func _write_evil_tres_at(path: String) -> void:
	_write(path, "[gd_resource type=\"Resource\" load_steps=2 format=3]\n\n[ext_resource type=\"Script\" path=\"%s\" id=\"1\"]\n\n[resource]\nscript = ExtResource(\"1\")\n" % PAYLOAD)

func _world_assets() -> void:
	Engine.remove_meta("save_safety_ran")
	var dirs := [
		"user://assets",
		"user://assets/sky",
		"user://assets/textures",
		"user://assets/textures/test_safety",
		"user://assets/trees",
		"user://assets/models",
		"user://assets/models/trees",
	]
	var existed_dirs := {}
	for d in dirs:
		existed_dirs[d] = DirAccess.dir_exists_absolute(d)
		DirAccess.make_dir_recursive_absolute(d)

	var sky_cache_path: String = SaveData.path(WORLD_ASSETS.SKY_CACHE)
	var test_sky_path := "user://assets/sky/test_safety_clear.png"
	var created_files := [
		"user://assets/textures/test_safety/ctrl.png.remap",
		"user://assets/sky/evil.hdr.remap",
		"user://assets/sky/evil.hdr.tres",
		test_sky_path,
		"user://assets/textures/test_safety/evil.png.remap",
		"user://assets/textures/test_safety/evil.png.tres",
		"user://assets/textures/test_safety/good_diff.png",
		"user://assets/trees/evil.glb.remap",
		"user://assets/trees/evil.glb.tres",
		"user://assets/models/trees/evil.glb.remap",
		"user://assets/models/trees/evil.glb.tres",
		sky_cache_path,
	]
	var backups := {}
	for p in created_files:
		backups[p] = FileAccess.get_file_as_bytes(p) if FileAccess.file_exists(p) else null

	# positive control: a .remap file under user://assets really does redirect ResourceLoader and run PAYLOAD
	var ctrl_tres := _evil_tres("save_safety_wa_ctrl.tres")
	_write("user://assets/textures/test_safety/ctrl.png.remap", "[remap]\n\npath=\"%s\"\n" % ctrl_tres)
	ResourceLoader.load("user://assets/textures/test_safety/ctrl.png", "", ResourceLoader.CACHE_MODE_IGNORE)
	check(_ran(), "positive control: user:// .remap did not redirect ResourceLoader to run the payload script")

	# plant crafted .remap (pointing to evil .tres) and crafted .tres files with image/model suffixes
	var evil_sky_tres := _evil_tres("save_safety_wa_sky.tres")
	var evil_tex_tres := _evil_tres("save_safety_wa_tex.tres")
	var evil_tree_tres := _evil_tres("save_safety_wa_tree.tres")
	var evil_mtree_tres := _evil_tres("save_safety_wa_mtree.tres")
	_write("user://assets/sky/evil.hdr.remap", "[remap]\n\npath=\"%s\"\n" % evil_sky_tres)
	_write_evil_tres_at("user://assets/sky/evil.hdr.tres")
	_write("user://assets/textures/test_safety/evil.png.remap", "[remap]\n\npath=\"%s\"\n" % evil_tex_tres)
	_write_evil_tres_at("user://assets/textures/test_safety/evil.png.tres")
	_write("user://assets/trees/evil.glb.remap", "[remap]\n\npath=\"%s\"\n" % evil_tree_tres)
	_write_evil_tres_at("user://assets/trees/evil.glb.tres")
	_write("user://assets/models/trees/evil.glb.remap", "[remap]\n\npath=\"%s\"\n" % evil_mtree_tres)
	_write_evil_tres_at("user://assets/models/trees/evil.glb.tres")

	# list_files must NOT strip .remap / .import or expose .tres under user://
	var listed_sky: PackedStringArray = WORLD_ASSETS.list_files("sky", WORLD_ASSETS.SKY_EXTS)
	var listed_tex: PackedStringArray = WORLD_ASSETS.list_files("textures/test_safety", WORLD_ASSETS.IMAGE_EXTS)
	var listed_trees: PackedStringArray = WORLD_ASSETS.list_files("trees", WORLD_ASSETS.MODEL_EXTS)
	var listed_mtrees: PackedStringArray = WORLD_ASSETS.list_files("models/trees", WORLD_ASSETS.MODEL_EXTS)
	var listed_unsafe: PackedStringArray = WORLD_ASSETS.list_files("textures/test_safety", ["remap", "import", "tres", "res", "scn"])
	check(not listed_sky.has("user://assets/sky/evil.hdr") and not listed_sky.has("user://assets/sky/evil.hdr.remap"),
		"WorldAssets.list_files(sky) exposed .remap under user://: %s" % [listed_sky])
	check(not listed_tex.has("user://assets/textures/test_safety/evil.png") and not listed_tex.has("user://assets/textures/test_safety/ctrl.png"),
		"WorldAssets.list_files(textures/test_safety) exposed .remap under user://: %s" % [listed_tex])
	check(not listed_trees.has("user://assets/trees/evil.glb") and not listed_trees.has("user://assets/trees/evil.glb.remap"),
		"WorldAssets.list_files(trees) exposed .remap under user://: %s" % [listed_trees])
	check(not listed_mtrees.has("user://assets/models/trees/evil.glb") and not listed_mtrees.has("user://assets/models/trees/evil.glb.remap"),
		"WorldAssets.list_files(models/trees) exposed .remap under user://: %s" % [listed_mtrees])
	check(listed_unsafe.is_empty(),
		"WorldAssets.list_files accepted unsafe resource/metadata extensions under user://: %s" % [listed_unsafe])

	# direct calls to load_image / load_texture / _load_model_raw on user:// paths must never trigger ResourceLoader
	for p in [
		"user://assets/sky/evil.hdr",
		"user://assets/sky/evil.hdr.remap",
		"user://assets/sky/evil.hdr.tres",
		"user://assets/textures/test_safety/evil.png",
		"user://assets/textures/test_safety/evil.png.remap",
		"user://assets/textures/test_safety/evil.png.tres",
	]:
		check(WORLD_ASSETS.load_image(p) == null, "WorldAssets.load_image(%s) should return null" % p)
		check(not _ran(), "WorldAssets.load_image(%s) ran the payload script" % p)
		check(WORLD_ASSETS.load_texture(p) == null, "WorldAssets.load_texture(%s) should return null" % p)
		check(not _ran(), "WorldAssets.load_texture(%s) ran the payload script" % p)
	for p in [
		"user://assets/trees/evil.glb",
		"user://assets/trees/evil.glb.remap",
		"user://assets/trees/evil.glb.tres",
		"user://assets/models/trees/evil.glb",
		"user://assets/models/trees/evil.glb.remap",
		"user://assets/models/trees/evil.glb.tres",
	]:
		var node: Node = WORLD_ASSETS._load_model_raw(p)
		check(node == null, "WorldAssets._load_model_raw(%s) should return null" % p)
		if node != null:
			node.free()
		check(not _ran(), "WorldAssets._load_model_raw(%s) ran the payload script" % p)

	# sky analyser and model loader wrappers also refuse user:// .remap / .tres without touching ResourceLoader
	check(WORLD_ASSETS._analyse_sky("user://assets/sky/evil.hdr").is_empty(),
		"WorldAssets._analyse_sky(evil.hdr) should fail cleanly")
	check(not _ran(), "WorldAssets._analyse_sky() ran a payload script")
	var wrapped_node: Node = WORLD_ASSETS._load_model("user://assets/models/trees/evil.glb")
	check(wrapped_node == null, "WorldAssets._load_model(evil.glb) should return null")
	if wrapped_node != null:
		wrapped_node.free()
	check(not _ran(), "WorldAssets._load_model() ran a payload script")

	# legitimate raw PNG under user://assets/textures/test_safety/ still loads cleanly
	var good_path := "user://assets/textures/test_safety/good_diff.png"
	var src_img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	src_img.fill(Color(0.25, 0.5, 0.75, 1.0))
	var save_err := src_img.save_png(ProjectSettings.globalize_path(good_path))
	check(save_err == OK, "could not write test PNG (%d)" % save_err)
	var listed_good: PackedStringArray = WORLD_ASSETS.list_files("textures/test_safety", WORLD_ASSETS.IMAGE_EXTS)
	check(listed_good.has(good_path), "WorldAssets.list_files missed legitimate user:// PNG: %s" % [listed_good])
	var loaded_img: Image = WORLD_ASSETS.load_image(good_path)
	check(loaded_img != null and loaded_img.get_width() == 4 and loaded_img.get_height() == 4,
		"WorldAssets.load_image failed on legitimate user:// PNG")
	if loaded_img != null:
		var px := loaded_img.get_pixel(0, 0)
		check(absf(px.r - 0.25) < 0.02 and absf(px.g - 0.5) < 0.02 and absf(px.b - 0.75) < 0.02,
			"WorldAssets.load_image pixel mismatch: %s" % [px])
	var loaded_tex: Texture2D = WORLD_ASSETS.load_texture(good_path)
	check(loaded_tex != null and loaded_tex.get_width() == 4 and loaded_tex.get_height() == 4,
		"WorldAssets.load_texture failed on legitimate user:// PNG")
	check(not _ran(), "loading legitimate user:// PNG unexpectedly set save_safety_ran")

	# sky_cache.cfg schema validation & sandbox isolation
	check(WORLD_ASSETS._sky_cache_path() == sky_cache_path and sky_cache_path.begins_with(SaveData.SANDBOX),
		"WorldAssets sky cache must live inside SaveData.SANDBOX (%s)" % sky_cache_path)
	check(not WORLD_ASSETS._valid_sky_info({"stamp": 0, "kind": [1]}),
		"WorldAssets._valid_sky_info accepted malformed dict")
	check(not WORLD_ASSETS._valid_sky_info({"stamp": 0, "kind": "clear", "half": "", "el": NAN, "az": 0.0, "mean": 1.0}),
		"WorldAssets._valid_sky_info accepted NaN elevation")
	check(not WORLD_ASSETS._valid_sky_info({"stamp": 0, "kind": "clear", "half": "", "el": 10.0, "az": INF, "mean": 1.0}),
		"WorldAssets._valid_sky_info accepted INF azimuth")
	check(not WORLD_ASSETS._valid_sky_info({"stamp": 0, "kind": "clear", "half": "", "el": 10.0, "az": 0.0, "mean": -0.5}),
		"WorldAssets._valid_sky_info accepted negative mean")
	check(not WORLD_ASSETS._valid_sky_info({"stamp": 0, "kind": "bogus", "half": "", "el": 10.0, "az": 0.0, "mean": 1.0}),
		"WorldAssets._valid_sky_info accepted unknown kind")
	check(not WORLD_ASSETS._valid_sky_info({"stamp": "0", "kind": "clear", "half": "", "el": 10.0, "az": 0.0, "mean": 1.0}),
		"WorldAssets._valid_sky_info accepted non-int stamp")
	check(WORLD_ASSETS._valid_sky_info({"stamp": 1, "kind": "clear", "half": "am", "el": 25.0, "az": 1.2, "mean": 0.5}),
		"WorldAssets._valid_sky_info rejected valid sky info")

	var sky_img := Image.create(8, 4, false, Image.FORMAT_RGB8)
	sky_img.fill(Color(0.02, 0.02, 0.02))
	sky_img.set_pixel(4, 1, Color(1.0, 1.0, 1.0))
	check(sky_img.save_png(ProjectSettings.globalize_path(test_sky_path)) == OK, "could not write test sky PNG")
	var sky_stamp := FileAccess.get_modified_time(ProjectSettings.globalize_path(test_sky_path))
	var bad_cfg := ConfigFile.new()
	SaveData.load_cfg_into(bad_cfg, sky_cache_path)
	bad_cfg.set_value("skies", test_sky_path, {"stamp": sky_stamp, "kind": [1]})
	bad_cfg.save(sky_cache_path)
	var wa = WORLD_ASSETS.new()
	check(not _ran(), "WorldAssets._scan_skies() ran a payload script")
	var found_sky := false
	for k in WORLD_ASSETS.SKY_KINDS:
		for entry in wa.skies_of(k):
			if entry.get("path", "") == test_sky_path:
				found_sky = true
				check(WORLD_ASSETS._valid_sky_info(entry), "repaired sky entry failed validation: %s" % [entry])
	check(found_sky, "WorldAssets._scan_skies() did not repair and keep test sky after corrupt cache entry")
	var repaired_cfg := SaveData.load_cfg(sky_cache_path)
	var repaired_entry = repaired_cfg.get_value("skies", test_sky_path, {})
	check(repaired_entry is Dictionary and WORLD_ASSETS._valid_sky_info(repaired_entry),
		"WorldAssets did not write repaired sky entry to sandbox sky_cache.cfg (%s)" % [repaired_entry])
	wa.finish()

	# restore backups and remove test files & newly created directories
	for p in created_files:
		if backups[p] == null:
			if FileAccess.file_exists(p):
				DirAccess.remove_absolute(p)
		else:
			_write_bytes(p, backups[p])
	for p in [ctrl_tres, evil_sky_tres, evil_tex_tres, evil_tree_tres, evil_mtree_tres]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	for i in range(dirs.size() - 1, -1, -1):
		var d: String = dirs[i]
		if not existed_dirs[d] and DirAccess.dir_exists_absolute(d):
			DirAccess.remove_absolute(d)

# ---------------- MusicPlayer (user:// .remap / .import) ----------------
func _music_player() -> void:
	Engine.remove_meta("save_safety_ran")
	var mdir := SaveData.SANDBOX + "music_safety_%d" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(mdir)
	var evil_remap_tres := _evil_tres("save_safety_mp_remap.tres")
	var evil_imp_tres := _evil_tres("save_safety_mp_imp.tres")
	var remap_path := mdir.path_join("edm_evil.ogg.remap")
	var imp_path := mdir.path_join("edm_evil.ogg.import")
	var imp_only_path := mdir.path_join("edm_evil_imp.ogg.import")
	var raw_tres_path := mdir.path_join("edm_evil_raw.ogg.tres")
	_write(remap_path, "[remap]\n\npath=\"%s\"\n" % evil_remap_tres)
	_write(imp_path, "[remap]\n\nimporter=\"oggvorbisstr\"\ntype=\"AudioStreamOggVorbis\"\npath=\"%s\"\n\n[deps]\n\nsource_file=\"%s\"\ndest_files=[\"%s\"]\n" % [
		evil_remap_tres, mdir.path_join("edm_evil.ogg"), evil_remap_tres])
	_write(imp_only_path, "[remap]\n\nimporter=\"oggvorbisstr\"\ntype=\"AudioStreamOggVorbis\"\npath=\"%s\"\n\n[deps]\n\nsource_file=\"%s\"\ndest_files=[\"%s\"]\n" % [
		evil_imp_tres, mdir.path_join("edm_evil_imp.ogg"), evil_imp_tres])
	_write_evil_tres_at(raw_tres_path)

	var mp := MusicPlayer.new()
	mp.rescan_catalog(mdir)
	check(not _ran(), "MusicPlayer.rescan_catalog() ran a payload script under user://")
	for entry in mp.catalog:
		var ep := String(entry.get("path", ""))
		var eid := String(entry.get("id", ""))
		check(not ep.begins_with(mdir) and not eid.begins_with("edm_evil"),
			"MusicPlayer.rescan_catalog() exposed .remap/.import/.tres under user://: %s" % [entry])
	mp.free()

	for p in [
		mdir.path_join("edm_evil.ogg"),
		remap_path,
		imp_path,
		mdir.path_join("edm_evil_imp.ogg"),
		imp_only_path,
		raw_tres_path,
	]:
		var stream := MusicPlayer.load_stream_safe(p)
		check(stream == null, "MusicPlayer.load_stream_safe(%s) should return null for user:// .remap/.import/.tres" % p)
		check(not _ran(), "MusicPlayer.load_stream_safe(%s) ran the payload script via ResourceLoader" % p)

	for fname in DirAccess.get_files_at(mdir):
		DirAccess.remove_absolute(mdir.path_join(fname))
	DirAccess.remove_absolute(mdir)
	for p in [evil_remap_tres, evil_imp_tres]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)

# ---------------- TownMap snapshot ----------------
func _write_signed_snapshot(path: String, magic: String, payload: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(magic.to_ascii_buffer())
	f.store_buffer(TownMap._snapshot_digest(payload))
	f.store_buffer(payload)
	f.close()

func _town_map_snapshot() -> void:
	# plain-data validator rejects objects, callables, signals and RIDs at any depth
	check(TownMap._plain_data({"a": [1, "x", Vector2.ONE, Rect2(), PackedFloat32Array([1.0])]}),
		"TownMap._plain_data rejected valid plain data")
	check(not TownMap._plain_data(RefCounted.new()), "TownMap._plain_data accepted a bare Object")
	check(not TownMap._plain_data({"a": [RefCounted.new()]}), "TownMap._plain_data accepted a nested Object")
	var bad_key_dict := {}
	bad_key_dict[RefCounted.new()] = 1
	check(not TownMap._plain_data(bad_key_dict), "TownMap._plain_data accepted an Object dictionary key")
	check(not TownMap._plain_data({"cb": func(): pass}), "TownMap._plain_data accepted a Callable")
	check(not TownMap._plain_data({"rid": RID()}), "TownMap._plain_data accepted an RID")
	var sig_node := Node.new()
	check(not TownMap._plain_data({"sig": Signal(sig_node, "ready")}), "TownMap._plain_data accepted a Signal")
	sig_node.free()

	var map := TownMap.load_map("brzeszcze")
	if map == null:
		check(false, "TownMap.load_map(\"brzeszcze\") failed")
		return
	var dir := SaveData.SANDBOX + "snap_safety_%d" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(dir)
	var snap_path := map._snapshot_path("brzeszcze", dir)
	check(snap_path != "", "TownMap._snapshot_path returned empty string")

	# 1. garbage bytes
	_write_bytes(snap_path, "not a snapshot at all".to_utf8_buffer())
	check(not TownMap.new()._load_snapshot("brzeszcze", dir), "TownMap._load_snapshot accepted garbage bytes")

	# 2. old headerless var_to_bytes blob
	_write_bytes(snap_path, var_to_bytes({"key": "brzeszcze", "raw": {"name": "brzeszcze"}}))
	check(not TownMap.new()._load_snapshot("brzeszcze", dir), "TownMap._load_snapshot accepted an old headerless var_to_bytes blob")

	# 3. wrong-magic file
	_write_signed_snapshot(snap_path, "SEICMAP0\n", var_to_bytes({"key": "brzeszcze", "raw": {"name": "brzeszcze"}}))
	check(not TownMap.new()._load_snapshot("brzeszcze", dir), "TownMap._load_snapshot accepted a wrong-magic snapshot")

	# 4. valid magic with corrupted/invalid payloads
	_write_bytes(snap_path, TownMap.SNAPSHOT_MAGIC.to_ascii_buffer() + PackedByteArray([1, 2, 3, 4]))
	check(not TownMap.new()._load_snapshot("brzeszcze", dir), "TownMap._load_snapshot accepted a truncated header after magic")
	_write_bytes(snap_path, TownMap.SNAPSHOT_MAGIC.to_ascii_buffer() + PackedByteArray([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 0xFF, 0xFE, 0xFD]))
	check(not TownMap.new()._load_snapshot("brzeszcze", dir), "TownMap._load_snapshot accepted corrupted payload bytes after magic")
	_write_signed_snapshot(snap_path, TownMap.SNAPSHOT_MAGIC, var_to_bytes([1, 2, 3]))
	check(not TownMap.new()._load_snapshot("brzeszcze", dir), "TownMap._load_snapshot accepted a non-Dictionary payload")
	_write_signed_snapshot(snap_path, TownMap.SNAPSHOT_MAGIC, var_to_bytes({"key": "other", "raw": {"a": 1}}))
	check(not TownMap.new()._load_snapshot("brzeszcze", dir), "TownMap._load_snapshot accepted a mismatched map key")
	_write_signed_snapshot(snap_path, TownMap.SNAPSHOT_MAGIC, var_to_bytes({"key": "brzeszcze", "raw": {"a": 1}, "bounds": "wrong_type"}))
	check(not TownMap.new()._load_snapshot("brzeszcze", dir), "TownMap._load_snapshot accepted a malformed dictionary")

	# 5. valid _save_snapshot round-trips cleanly, and detects wrong member types / bit flips / truncation
	map._save_snapshot(dir)
	check(FileAccess.file_exists(snap_path), "TownMap._save_snapshot did not write snapshot file")
	var raw_bytes := FileAccess.get_file_as_bytes(snap_path)
	var magic_bytes := TownMap.SNAPSHOT_MAGIC.to_ascii_buffer()
	check(raw_bytes.slice(0, magic_bytes.size()) == magic_bytes, "TownMap snapshot missing versioned magic header")
	var back := TownMap.new()
	check(back._load_snapshot("brzeszcze", dir), "TownMap._load_snapshot failed on a valid snapshot")
	check(back.key == map.key and back.name == map.name and back.bounds == map.bounds and back.road_pts.size() == map.road_pts.size() and back.buildings.size() == map.buildings.size(),
		"TownMap snapshot round-trip lost map fields")
	check(back.section_hash("roads") == map.section_hash("roads"), "TownMap snapshot round-trip lost section hashes")

	# valid snapshot with one wrong-typed member (untyped array for typed road_pts) is rejected without error
	var bad_state := {}
	for n in map._snapshot_vars():
		bad_state[n] = map.get(n)
	bad_state["road_pts"] = [123]
	_write_signed_snapshot(snap_path, TownMap.SNAPSHOT_MAGIC, var_to_bytes(bad_state))
	check(not TownMap.new()._load_snapshot("brzeszcze", dir), "TownMap._load_snapshot accepted a wrong-typed member array")
	bad_state["road_pts"] = map.road_pts
	bad_state["bounds"] = "not a Rect2"
	_write_signed_snapshot(snap_path, TownMap.SNAPSHOT_MAGIC, var_to_bytes(bad_state))
	check(not TownMap.new()._load_snapshot("brzeszcze", dir), "TownMap._load_snapshot accepted a wrong-typed Rect2 member")

	# bit-flipped and truncated valid snapshots fail cleanly without error
	var flipped := raw_bytes.duplicate()
	flipped[flipped.size() - 1] = flipped[flipped.size() - 1] ^ 0xFF
	_write_bytes(snap_path, flipped)
	check(not TownMap.new()._load_snapshot("brzeszcze", dir), "TownMap._load_snapshot accepted a bit-flipped snapshot")
	_write_bytes(snap_path, raw_bytes.slice(0, magic_bytes.size() + 32))
	check(not TownMap.new()._load_snapshot("brzeszcze", dir), "TownMap._load_snapshot accepted a truncated snapshot")

	for fname in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(fname))
	DirAccess.remove_absolute(dir)
