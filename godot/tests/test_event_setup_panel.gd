## Pre-start event menu (EventSetupPanel): Forza Horizon-style 2x3 tile hub over the paused open world
## (START RACE EVENT, OPTIONS, QUIT EVENT / DIFFICULTY, CAR, STARTING GRID) plus in-place Difficulty & Assists
## and Starting Grid & Briefing sub-pages; builds for lap stages, A->B sprints, Away Races, missions and live events;
## enforces strict bounded layout from frame 0 across aspect ratios and UI scales; saves DifficultyProfile.current
## live with updated fan reward; controller-first 2D tile + sub-page navigation; pauses OpenWorld behind it.
extends RefCounted

var completed := false
var errors: Array[String] = []

const TEST_PROFILE := "test_event_setup_difficulty.cfg"
const TEST_CAMPAIGN := "test_event_setup_campaign.json"

func check(ok: bool, what: String) -> void:
	if not ok:
		errors.append(what)

static func _key(code: Key, pressed := true, shift := false) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = pressed
	e.shift_pressed = shift
	return e

static func _pad(button: JoyButton, pressed := true) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = button
	e.pressed = pressed
	return e

static func _axis(axis: JoyAxis, v: float) -> InputEventJoypadMotion:
	var e := InputEventJoypadMotion.new()
	e.axis = axis
	e.axis_value = v
	return e

func run() -> Array:
	Brain.use_disk = false
	LapRecords.use_disk = false
	var saved_profile := DifficultyProfile.current.duplicate()
	var saved_camp := Campaign.save_file
	var profile_path := SaveData.path(TEST_PROFILE)
	var real_profile_path := SaveData.path(DifficultyProfile.FILE)
	var real_profile_bytes: Variant = FileAccess.get_file_as_bytes(real_profile_path) if FileAccess.file_exists(real_profile_path) else null
	Campaign.save_file = TEST_CAMPAIGN
	Campaign.reset_progress()
	DifficultyProfile.current = DifficultyProfile.defaults()

	await _test_headers_and_layout(profile_path)
	_test_grid_sort_weighting()
	await _test_profile_editing_and_save(profile_path)
	await _test_callbacks_and_buttons(profile_path)
	await _test_controller_focus_and_stick(profile_path)
	await _test_open_world_integration()

	DifficultyProfile.current = saved_profile
	Campaign.save_file = saved_camp
	DirAccess.remove_absolute(ProjectSettings.globalize_path(profile_path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveData.path(TEST_CAMPAIGN)))
	if real_profile_bytes == null:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(real_profile_path))
	else:
		var fa := FileAccess.open(real_profile_path, FileAccess.WRITE)
		if fa:
			fa.store_buffer(real_profile_bytes as PackedByteArray)
			fa.close()
	completed = true
	return errors

## Builds the menu for a lap stage, A->B sprint, Away Races stage, mission, and live event; checks header fields,
## hub tiles, sub-pages, and frame-0 + resized layout bounds across 16:9, 4:3, 21:9, 16:10 and 1.3x scale.
func _test_headers_and_layout(profile_path: String) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var host := Control.new()
	host.size = Vector2(1600, 900)
	tree.root.add_child(host)

	# 1. Lap stage (Bór, 2 laps) — also verifies frame-0 layout WITHOUT manual _layout() call!
	var bor_idx := Campaign.index_of("stage_3")
	var bor_st := Campaign.get_stage(bor_idx)
	var p := EventSetupPanel.open_in(host, EventSetupPanel.describe_stage(bor_idx, "stock"), profile_path)
	await tree.process_frame
	await tree.process_frame
	check(p.page == "hub", "menu did not open on hub page: %s" % p.page)
	var f0_rect := p.panel.get_global_rect()
	check(f0_rect.size.y <= 900.0 and Rect2(Vector2.ZERO, host.size).grow(1.0).encloses(f0_rect),
		"frame-0 hub panel overflowed viewport: %s" % f0_rect)
	check(f0_rect.grow(1.0).encloses(p.start_button.get_global_rect()),
		"frame-0 START tile outside panel: %s vs %s" % [p.start_button.get_global_rect(), f0_rect])
	check(p.title_label.text == String(bor_st.title), "lap stage title: '%s'" % p.title_label.text)
	check(p.meta_label.text.contains(Campaign.length_label(bor_st)), "lap stage length missing: '%s'" % p.meta_label.text)
	check(p.meta_label.text.contains(String(bor_st.weather).capitalize()), "lap stage weather missing: '%s'" % p.meta_label.text)
	check(p.meta_label.text.contains("16:30"), "lap stage time missing: '%s'" % p.meta_label.text)
	check(p.class_label.text == Campaign.class_line(bor_st), "lap stage class_line mismatch: '%s'" % p.class_label.text)
	check(p.rivals_label.text.contains("P7 of 9"), "lap stage grid slot missing: '%s'" % p.rivals_label.text)
	check(p.rivals_label.text.contains("rivals"), "lap stage rival level missing: '%s'" % p.rivals_label.text)
	check(p.fuel_wear_label.text == "Off in campaign", "fuel/wear label: '%s'" % p.fuel_wear_label.text)
	check(p.start_button.visible and p.options_button.visible and p.cancel_button.visible
		and p.difficulty_button.visible and p.car_button.visible and p.grid_button.visible,
		"not all 6 hub tiles visible for lap stage")
	p.cancel()
	await tree.process_frame

	# 2. A->B sprint stage (Wola sprint)
	var wola_idx := Campaign.index_of("stage_wola")
	var wola_st := Campaign.get_stage(wola_idx)
	p = EventSetupPanel.open_in(host, EventSetupPanel.describe_stage(wola_idx, "sandero"), profile_path)
	await tree.process_frame
	check(p.kicker_label.text.contains("SPRINT"), "sprint stage kicker: '%s'" % p.kicker_label.text)
	check(p.meta_label.text.contains(Campaign.length_label(wola_st)) and p.meta_label.text.contains("km sprint"),
		"sprint stage length: '%s'" % p.meta_label.text)
	check(p.class_label.text == Campaign.class_line(wola_st), "sprint stage class_line: '%s'" % p.class_label.text)
	p.cancel()
	await tree.process_frame

	# 3. Away Races stage (Monza)
	var monza_idx := Campaign.index_of("stage_monza")
	p = EventSetupPanel.open_in(host, EventSetupPanel.describe_stage(monza_idx, "stock", true), profile_path)
	await tree.process_frame
	check(p.kicker_label.text.contains("AWAY RACES"), "away stage kicker: '%s'" % p.kicker_label.text)
	check(p.class_note_label.visible and p.class_note_label.text.contains("Milan"), "away stage travel note: '%s'" % p.class_note_label.text)
	p.cancel()
	await tree.process_frame

	# 4. Campaign mission (drag + drift)
	var drag_idx := Missions.index_of("drag_quarter")
	p = EventSetupPanel.open_in(host, EventSetupPanel.describe_mission(drag_idx, "stock"), profile_path)
	await tree.process_frame
	check(p.kicker_label.text.contains("DRAG RACE MISSION"), "mission kicker: '%s'" % p.kicker_label.text)
	check(p.title_label.text.contains("Ćwierć Mili"), "mission title: '%s'" % p.title_label.text)
	check(p.meta_label.text.contains("402 m") and p.meta_label.text.contains("21:30"), "mission meta: '%s'" % p.meta_label.text)
	check(p.rivals_label.text.contains("Pole") and p.rivals_label.text.contains("3 rivals"), "mission rivals/grid: '%s'" % p.rivals_label.text)
	p.cancel()
	await tree.process_frame

	var drift_idx := Missions.index_of("drift_babudy")
	p = EventSetupPanel.open_in(host, EventSetupPanel.describe_mission(drift_idx, "stock"), profile_path)
	await tree.process_frame
	var before_drift_rivals := p.rivals_label.text
	p.open_settings("step")
	(p.controls.step as MenuSelector).step(2) # Average -> Expert scales drift targets
	check(p.rivals_label.text != before_drift_rivals, "drift mission targets did not update on rival step change")
	DifficultyProfile.current = DifficultyProfile.defaults()
	p.cancel()
	await tree.process_frame

	# EventField map missions (sprint, knockout, offroad) also report Pole (grid_slot == 1) matching EventField
	for mid in ["sprint_s1", "knockout_bor", "offroad_kolonia"]:
		var md := EventSetupPanel.describe_mission(Missions.index_of(mid), "i20")
		check(String(md.get("grid", "")) == "Pole" and int(md.get("grid_slot", 0)) == 1,
			"EventField mission %s did not report Pole (grid='%s' slot=%d)" % [mid, md.get("grid", ""), int(md.get("grid_slot", 0))])

	# 5. Live event (sprint) + multi-aspect layout checks on hub, settings (collapsed/expanded), and grid
	var fake_live := {
		"id": "live_99", "kind": "race", "mkind": "sprint", "title": "ul. Dworcowa ▸ ul. Bór",
		"length": 2800.0, "rivals": 6, "target": 3, "difficulty": "medium", "color": Color("#ff3d8b"),
		"path": PackedVector2Array([Vector2.ZERO, Vector2(2800.0, 0.0)]),
	}
	p = EventSetupPanel.open_in(host, EventSetupPanel.describe_live(fake_live, null, "golf4", 22.25, "Wet"), profile_path)
	await tree.process_frame
	check(p.kicker_label.text.contains("LIVE SPRINT"), "live event kicker: '%s'" % p.kicker_label.text)
	check(p.title_label.text == "ul. Dworcowa ▸ ul. Bór", "live event title: '%s'" % p.title_label.text)
	check(p.meta_label.text.contains("2.8 km") and p.meta_label.text.contains("Wet") and p.meta_label.text.contains("22:15"),
		"live event meta: '%s'" % p.meta_label.text)
	check(String(p.info.get("grid", "")) == "Pole" and int(p.info.get("grid_slot", 0)) == 1,
		"live sprint describe_live did not report Pole / slot 1: grid='%s' slot=%d" % [p.info.get("grid", ""), int(p.info.get("grid_slot", 0))])
	check(p.rivals_label.text.contains("Grid: Pole") and p.rivals_label.text.contains("6 rivals"),
		"live event rivals/grid: '%s'" % p.rivals_label.text)

	# Verify Starting Grid rows are ordered by deterministic Race.expected_quali_score descending with YOU on Pole (P1)
	p.open_grid()
	await tree.process_frame
	var grid_rows := p._grid_rows_box.get_children()
	check(grid_rows.size() == 7, "live sprint grid row count: %d (want 7)" % grid_rows.size())
	var live_diff := EventSetupPanel.effective_diff_params(p.info)
	var rival_scores: Array[float] = []
	var rival_names: Array[String] = []
	for idx in grid_rows.size():
		var rrow := (grid_rows[idx] as PanelContainer).get_child(0) as HBoxContainer
		var pos_txt := (rrow.get_child(0) as Label).text
		var drv_txt := (rrow.get_child(1) as Label).text
		check(pos_txt == "P%d" % (idx + 1), "grid row %d position label: '%s'" % [idx, pos_txt])
		if idx == 0:
			check(drv_txt == "YOU", "live sprint P1 row should be YOU, got '%s'" % drv_txt)
		else:
			var d_entry := Drivers.find(drv_txt)
			check(not d_entry.is_empty(), "unknown driver '%s' in grid row %d" % [drv_txt, idx + 1])
			rival_names.append(drv_txt)
			rival_scores.append(Race.expected_quali_score(d_entry, live_diff))
	for i in range(1, rival_scores.size()):
		check(rival_scores[i - 1] >= rival_scores[i] - 1e-9,
			"grid rows not ordered by expected quali score descending at %d: %s (%s)" % [i, rival_names, rival_scores])
	var want_6 := ["Ayrton Senna", "Michael Schumacher", "Alain Prost", "Colin McRae", "Jenson Button", "David Coulthard"]
	check(rival_names == want_6,
		"6-rival grid order mismatch (expected pace+quali weighting with Prost P3, Coulthard P6): got %s, want %s" % [rival_names, want_6])

	for canvas: Vector2 in [Vector2(1600, 900), Vector2(1440, 900), Vector2(1600, 1200), Vector2(2133, 900), Vector2(1231, 692)]:
		host.size = canvas
		p.size = canvas
		p.open_hub()
		await tree.process_frame
		var pr := p.panel.get_global_rect()
		check(Rect2(Vector2.ZERO, canvas).grow(1.0).encloses(pr), "%s hub: panel leaves canvas (%s)" % [canvas, pr])
		check(pr.grow(1.0).encloses(p.start_button.get_global_rect()), "%s hub: START outside panel" % canvas)
		check(pr.grow(1.0).encloses(p.grid_button.get_global_rect()), "%s hub: GRID outside panel" % canvas)

		p.open_settings("step")
		await tree.process_frame
		pr = p.panel.get_global_rect()
		check(Rect2(Vector2.ZERO, canvas).grow(1.0).encloses(pr), "%s settings: panel leaves canvas (%s)" % [canvas, pr])
		check(pr.grow(1.0).encloses(p.back_button.get_global_rect()), "%s settings: BACK outside panel" % canvas)
		check(pr.grow(1.0).encloses(p.sub_start_button.get_global_rect()), "%s settings: START outside panel" % canvas)
		p.set_aids_expanded(true)
		await tree.process_frame
		pr = p.panel.get_global_rect()
		check(Rect2(Vector2.ZERO, canvas).grow(1.0).encloses(pr), "%s settings expanded: panel leaves canvas (%s)" % [canvas, pr])
		check(pr.grow(1.0).encloses(p.sub_start_button.get_global_rect()), "%s settings expanded: START pushed outside panel" % canvas)
		p.set_aids_expanded(false)

		p.open_grid()
		await tree.process_frame
		pr = p.panel.get_global_rect()
		check(Rect2(Vector2.ZERO, canvas).grow(1.0).encloses(pr), "%s grid: panel leaves canvas (%s)" % [canvas, pr])
		check(pr.grow(1.0).encloses(p.grid_start_button.get_global_rect()), "%s grid: START outside panel" % canvas)

	p.cancel()
	host.queue_free()
	await tree.process_frame

## Verifies Starting Grid preview sort weighting aligns with Race.build_field() and EventField across the full
## Drivers.ROSTER, difficulty spreads, rival ladder steps, tie-breaks, and actual Race / EventField builds.
func _test_grid_sort_weighting() -> void:
	# 1. Race.expected_quali_score matches the exact Race.build_field() deterministic formula across spreads and skill_boost
	var diffs: Array[Dictionary] = [
		DifficultyProfile.NOVICE_RACE,
		Race.DIFFICULTY.easy,
		Race.DIFFICULTY.medium,
		Race.DIFFICULTY.hard,
		Race.DIFFICULTY.alien,
		DifficultyProfile.race_params("medium", 0.5),
		DifficultyProfile.race_params("hard", -0.5),
	]
	for diff in diffs:
		for who in Drivers.ROSTER:
			var expected := float(diff.skill) + (float(who.pace) - 0.6) * float(diff.spread) * 0.9 + float(who.quali) * float(diff.spread) * 0.25
			var got := Race.expected_quali_score(who, diff)
			check(absf(got - expected) < 1e-12,
				"expected_quali_score mismatch for %s at spread %.4f: got %.9f want %.9f" % [who.name, float(diff.spread), got, expected])
			var got_boost := Race.expected_quali_score(who, diff, 0.015)
			check(absf(got_boost - (expected + 0.015)) < 1e-12,
				"expected_quali_score skill_boost mismatch for %s: got %.9f want %.9f" % [who.name, got_boost, expected + 0.015])

	# 2. Default optional diff parameter stays backwards-compatible (defaults to Race.DIFFICULTY.medium) and keeps field_classes per driver
	var mixed_classes := PackedStringArray(["sandero", "golf4", "stock", "i20", "focus", "v50"])
	var default_6 := EventSetupPanel.sorted_grid_rivals(6, "stock", mixed_classes)
	var medium_6 := EventSetupPanel.sorted_grid_rivals(6, "stock", mixed_classes, Race.DIFFICULTY.medium)
	check(default_6 == medium_6, "sorted_grid_rivals default diff did not match Race.DIFFICULTY.medium")
	for row in default_6:
		var idx := int(row.order)
		check(String(row.car_key) == String(mixed_classes[idx]),
			"car_key lost mapping after sort for %s (order %d): got '%s' want '%s'" % [row.name, idx, row.car_key, mixed_classes[idx]])
		check(absf(float(row.quali_score) - Race.expected_quali_score(Drivers.ROSTER[idx], Race.DIFFICULTY.medium)) < 1e-12,
			"stored quali_score does not match expected_quali_score for %s" % row.name)

	# 3. Full 15-driver roster order across all positive difficulty spreads (including Alien where Hamilton vs Verstappen is 5e-5)
	var want_15 := [
		"Ayrton Senna", "Lewis Hamilton", "Max Verstappen", "Michael Schumacher",
		"Fernando Alonso", "Charles Leclerc", "Mika Häkkinen", "Sebastian Vettel",
		"Alain Prost", "Nigel Mansell", "Kimi Räikkönen", "Niki Lauda",
		"Colin McRae", "Jenson Button", "David Coulthard",
	]
	var prev_span := INF
	for diff in [DifficultyProfile.NOVICE_RACE, Race.DIFFICULTY.easy, Race.DIFFICULTY.medium, Race.DIFFICULTY.hard, Race.DIFFICULTY.alien]:
		var sorted_15 := EventSetupPanel.sorted_grid_rivals(Drivers.ROSTER.size(), "stock", PackedStringArray(), diff)
		var names: Array[String] = []
		for i in sorted_15.size():
			names.append(String(sorted_15[i].name))
			if i > 0:
				check(float(sorted_15[i - 1].quali_score) >= float(sorted_15[i].quali_score),
					"sorted_grid_rivals not non-increasing at %d for spread %.4f" % [i, float(diff.spread)])
		check(names == want_15, "15-driver grid order mismatch at spread %.4f: got %s" % [float(diff.spread), names])
		var span := float(sorted_15[0].quali_score) - float(sorted_15[sorted_15.size() - 1].quali_score)
		check(absf(span - 0.97 * float(diff.spread)) < 1e-12,
			"score span at spread %.4f: got %.9f want %.9f" % [float(diff.spread), span, 0.97 * float(diff.spread)])
		check(span < prev_span, "score span did not tighten with narrower difficulty spread (%.6f vs %.6f)" % [span, prev_span])
		prev_span = span

	# 4. Zero-spread and wrapped-roster tie-breaking preserve roster index order (matching Race._stable_sort)
	var zero_sorted := EventSetupPanel.sorted_grid_rivals(Drivers.ROSTER.size(), "stock", PackedStringArray(), {"skill": 0.95, "spread": 0.0})
	for i in zero_sorted.size():
		check(int(zero_sorted[i].order) == i and String(zero_sorted[i].name) == String(Drivers.ROSTER[i].name),
			"zero-spread tie-break broke roster order at %d: %s" % [i, zero_sorted[i]])
	var wrapped := EventSetupPanel.sorted_grid_rivals(Drivers.ROSTER.size() + 3, "stock", PackedStringArray(), Race.DIFFICULTY.medium)
	var senna_orders: Array[int] = []
	for row in wrapped:
		if String(row.name) == "Ayrton Senna":
			senna_orders.append(int(row.order))
	check(senna_orders == [0, 15], "wrapped duplicate tie-break did not preserve order ascending: %s" % [senna_orders])

	# 5. Effective difficulty mapping matches Campaign.configure_stage() across all rival steps (including fractional level_shift)
	for st_id in ["stage_1", "stage_3", "stage_wola", "stage_eifel", "stage_10"]:
		var st_idx := Campaign.index_of(st_id)
		var st := Campaign.get_stage(st_idx)
		var desc := EventSetupPanel.describe_stage(st_idx, "stock")
		for step in DifficultyProfile.STEPS.size():
			var rs := RaceSettings.new()
			Campaign.configure_stage(rs, st, step)
			var sim_diff := DifficultyProfile.race_params(rs.difficulty, rs.difficulty_shift)
			var ui_diff := EventSetupPanel.effective_diff_params(desc, step)
			check(absf(float(ui_diff.skill) - float(sim_diff.skill)) < 1e-9
				and absf(float(ui_diff.spread) - float(sim_diff.spread)) < 1e-9,
				"effective_diff_params diverged from Campaign.configure_stage for %s step %d: ui=%s sim=%s" % [st_id, step, ui_diff, sim_diff])
	var frac_stage := Campaign.get_stage(Campaign.index_of("stage_3"))
	frac_stage["difficulty"] = "medium"
	frac_stage["level_shift"] = 0.5
	var frac_desc := {"kind": "stage", "base_difficulty": "medium", "level_shift": 0.5}
	for step in DifficultyProfile.STEPS.size():
		var rs := RaceSettings.new()
		Campaign.configure_stage(rs, frac_stage, step)
		var sim_diff := DifficultyProfile.race_params(rs.difficulty, rs.difficulty_shift)
		var ui_diff := EventSetupPanel.effective_diff_params(frac_desc, step)
		check(absf(float(ui_diff.skill) - float(sim_diff.skill)) < 1e-9
			and absf(float(ui_diff.spread) - float(sim_diff.spread)) < 1e-9,
			"effective_diff_params diverged on fractional level_shift step %d: ui=%s sim=%s" % [step, ui_diff, sim_diff])

	# 6. Effective difficulty mapping matches EventField -> Race.build_field() for missions/live events (incl. out-of-range fallback)
	var line := PackedVector2Array([Vector2.ZERO, Vector2(400.0, 0.0)])
	for base_d in ["easy", "medium", "hard", "alien"]:
		var live_desc := EventSetupPanel.describe_live({"id": "t", "kind": "race", "mkind": "sprint", "length": 400.0, "rivals": 6, "difficulty": base_d}, null, "stock")
		for step in [0, DifficultyProfile.AVERAGE, 3, 6]:
			var shift := DifficultyProfile.shift_of(step)
			var ef := EventField.new(line, "stock", 6, 42, {"difficulty": base_d, "difficulty_shift": shift})
			var ui_diff := EventSetupPanel.effective_diff_params(live_desc, step)
			check(absf(float(ui_diff.skill) - float(ef.race.diff_params.skill)) < 1e-9
				and absf(float(ui_diff.spread) - float(ef.race.diff_params.spread)) < 1e-9,
				"effective_diff_params diverged from EventField for %s step %d: ui=%s ef=%s" % [base_d, step, ui_diff, ef.race.diff_params])
			# Verify every EventField bot's actual quali lies within the exact build_field() RNG envelope around expected_quali_score
			var max_rng := float(ef.race.diff_params.spread) * 0.15 + 0.006 + 1e-6
			for b in ef.bots:
				var who := Drivers.find(b.name)
				var exp_q := Race.expected_quali_score(who, ef.race.diff_params)
				check(absf(b.quali - exp_q) <= max_rng,
					"EventField bot %s quali %.6f outside build_field RNG bound of expected %.6f (±%.6f)" % [b.name, b.quali, exp_q, max_rng])
			ef.dispose()

	# 7. Real Race.build_field() with skill_boost and full 15-driver roster: exact RNG envelope and descending quali sort
	var st_race := RaceSettings.new()
	st_race.track = "gp"
	st_race.opponents = Drivers.ROSTER.size()
	st_race.difficulty = "medium"
	st_race.difficulty_shift = 0.5
	st_race.skill_boost = 0.012
	st_race.real_drivers = true
	st_race.pits_enabled = false
	var race := Race.new(st_race, null, 12345)
	var r_max_rng := float(race.diff_params.spread) * 0.15 + 0.006 + 1e-6
	var prev_q := INF
	for c in race.cars:
		if c.is_player:
			continue
		var who := Drivers.find(c.name)
		check(not who.is_empty(), "Race bot '%s' not found in Drivers.ROSTER" % c.name)
		var exp_q := Race.expected_quali_score(who, race.diff_params, st_race.skill_boost)
		check(absf(c.quali - exp_q) <= r_max_rng,
			"Race bot %s quali %.6f outside RNG bound of expected %.6f (±%.6f)" % [c.name, c.quali, exp_q, r_max_rng])
		check(c.quali <= prev_q + 1e-12, "Race.build_field bots not sorted descending by quali at %s" % c.name)
		prev_q = c.quali
	race.dispose()

## Changing every selector on the Settings sub-page writes DifficultyProfile.current, saves to disk, and updates fan reward.
func _test_profile_editing_and_save(profile_path: String) -> void:
	DifficultyProfile.current = DifficultyProfile.defaults()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(profile_path))
	var tree := Engine.get_main_loop() as SceneTree
	var host := Control.new()
	host.size = Vector2(1600, 900)
	tree.root.add_child(host)
	var p := EventSetupPanel.open_in(host, EventSetupPanel.describe_stage(0, "stock"), profile_path)
	await tree.process_frame

	check(p.fans_label.text.contains("×1.00") and p.fans_label.text.contains("STANDARD"), "default fan multiplier: '%s'" % p.fans_label.text)
	var base_rivals := p.rivals_label.text

	# Open Difficulty sub-page via the DIFFICULTY tile
	p.difficulty_button.pressed.emit()
	await tree.process_frame
	check(p.page == "settings", "DIFFICULTY tile did not open settings page")

	# Rival step via LB / RB on the step selector
	(p.controls.step as Control).grab_focus()
	p._input(_pad(JOY_BUTTON_RIGHT_SHOULDER))
	check(int(DifficultyProfile.current.step) == DifficultyProfile.AVERAGE + 1, "RB did not increment rival step (%d)" % int(DifficultyProfile.current.step))
	check(p.fans_label.text.contains("+10%"), "fan multiplier after step +1: '%s'" % p.fans_label.text)
	check(p.rivals_label.text != base_rivals, "header rival level did not update with step")
	check(FileAccess.file_exists(profile_path), "changing rival step did not save profile")

	p._input(_pad(JOY_BUTTON_LEFT_SHOULDER))
	check(int(DifficultyProfile.current.step) == DifficultyProfile.AVERAGE, "LB did not decrement rival step")

	# Preset -> Pro via D-pad Right twice (Beginner -> Default -> Pro)
	(p.controls.preset as Control).grab_focus()
	p._input(_pad(JOY_BUTTON_DPAD_RIGHT))
	check(DifficultyProfile.preset_index(DifficultyProfile.current) == 1, "preset did not step to Default")
	p._input(_pad(JOY_BUTTON_DPAD_RIGHT))
	check(DifficultyProfile.preset_index(DifficultyProfile.current) == 2 and String(DifficultyProfile.current.shifting) == "manual" and String(DifficultyProfile.current.line) == "off",
		"preset did not step to Pro: %s" % DifficultyProfile.current)

	# Expand individual aids and toggle ABS back on -> preset switches to Custom
	p.aids_toggle.grab_focus()
	p._input(_pad(JOY_BUTTON_A))
	check(p.aids_expanded and p.aids_box.visible, "A on aids_toggle did not expand individual aids")
	(p.controls.abs as Control).grab_focus()
	p._input(_pad(JOY_BUTTON_DPAD_RIGHT))
	check(bool(DifficultyProfile.current.abs) and DifficultyProfile.preset_index(DifficultyProfile.current) == 3,
		"toggling ABS did not update profile to Custom: %s" % DifficultyProfile.current)
	check((p.controls.preset as MenuSelector).selected == 3, "preset selector did not show Custom")

	# Stepping Right from Custom wraps cleanly to Beginner (does not get stuck on disabled Custom)
	(p.controls.preset as Control).grab_focus()
	p._input(_pad(JOY_BUTTON_DPAD_RIGHT))
	check(DifficultyProfile.preset_index(DifficultyProfile.current) == 0, "stepping right from Custom did not select Beginner")

	# Shifting, racing line, damage, auto-recover
	(p.controls.shifting as Control).grab_focus()
	p._input(_key(KEY_RIGHT))
	check(String(DifficultyProfile.current.shifting) == "manual", "shifting did not switch to manual")

	(p.controls.line as Control).grab_focus()
	p._input(_key(KEY_RIGHT))
	check(String(DifficultyProfile.current.line) == "braking", "line did not switch to braking")

	(p.controls.damage as Control).grab_focus()
	for _i in 3:
		p._input(_key(KEY_RIGHT))
	check(String(DifficultyProfile.current.damage) == "full", "damage did not switch to full")

	(p.controls.recover as Control).grab_focus()
	p._input(_key(KEY_LEFT))
	check(not bool(DifficultyProfile.current.recover), "auto-recover did not switch off")

	# Reload from disk and verify exact round-trip
	var expected := DifficultyProfile.current.duplicate()
	DifficultyProfile.current = DifficultyProfile.defaults()
	check(DifficultyProfile.load_profile(profile_path), "saved profile failed to load back")
	check(DifficultyProfile.current == expected, "reloaded profile differs: %s vs %s" % [DifficultyProfile.current, expected])

	# Esc on settings sub-page returns to hub (does NOT cancel whole event); second Esc cancels
	p._input(_key(KEY_ESCAPE))
	check(p.page == "hub" and not p.is_queued_for_deletion(), "Esc on settings did not return to hub")

	p.cancel()
	host.queue_free()
	await tree.process_frame
	DifficultyProfile.current = DifficultyProfile.defaults()

## START emits started (and not cancelled); QUIT / Esc / B on hub emits cancelled; CAR emits garage_requested.
func _test_callbacks_and_buttons(profile_path: String) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var host := Control.new()
	host.size = Vector2(1600, 900)
	tree.root.add_child(host)

	# START via Enter (opens focused on START tile)
	var counts := [0, 0] # [started, cancelled]
	var p := EventSetupPanel.open_in(host, EventSetupPanel.describe_stage(0), profile_path)
	p.started.connect(func(): counts[0] += 1)
	p.cancelled.connect(func(): counts[1] += 1)
	await tree.process_frame
	check(host.get_viewport().gui_get_focus_owner() == p.start_button, "focus did not start on START")
	p._input(_key(KEY_ENTER))
	check(counts == [1, 0] and p.is_queued_for_deletion(), "Enter on START: counts=%s" % [counts])
	await tree.process_frame

	# START via pad A on START
	counts = [0, 0]
	p = EventSetupPanel.open_in(host, EventSetupPanel.describe_stage(0), profile_path)
	p.started.connect(func(): counts[0] += 1)
	p.cancelled.connect(func(): counts[1] += 1)
	await tree.process_frame
	p._input(_pad(JOY_BUTTON_A))
	check(counts == [1, 0], "Pad A on START: counts=%s" % [counts])
	await tree.process_frame

	# Gamepad START launches from inside the Settings sub-page too
	counts = [0, 0]
	p = EventSetupPanel.open_in(host, EventSetupPanel.describe_stage(0), profile_path)
	p.started.connect(func(): counts[0] += 1)
	p.cancelled.connect(func(): counts[1] += 1)
	await tree.process_frame
	p.open_settings("step")
	p._input(_pad(JOY_BUTTON_START))
	check(counts == [1, 0], "Pad START from settings sub-page: counts=%s" % [counts])
	await tree.process_frame

	# CANCEL via Esc on hub
	counts = [0, 0]
	p = EventSetupPanel.open_in(host, EventSetupPanel.describe_stage(0), profile_path)
	p.started.connect(func(): counts[0] += 1)
	p.cancelled.connect(func(): counts[1] += 1)
	await tree.process_frame
	p._input(_key(KEY_ESCAPE))
	check(counts == [0, 1] and p.is_queued_for_deletion(), "Esc cancel: counts=%s" % [counts])
	await tree.process_frame

	# CANCEL via pad B on hub
	counts = [0, 0]
	p = EventSetupPanel.open_in(host, EventSetupPanel.describe_stage(0), profile_path)
	p.started.connect(func(): counts[0] += 1)
	p.cancelled.connect(func(): counts[1] += 1)
	await tree.process_frame
	p._input(_pad(JOY_BUTTON_B))
	check(counts == [0, 1], "Pad B cancel: counts=%s" % [counts])
	await tree.process_frame

	# CANCEL by stepping Right twice on Row 1: START -> OPTIONS -> QUIT EVENT, then Enter
	counts = [0, 0]
	p = EventSetupPanel.open_in(host, EventSetupPanel.describe_stage(0), profile_path)
	p.started.connect(func(): counts[0] += 1)
	p.cancelled.connect(func(): counts[1] += 1)
	await tree.process_frame
	p._input(_pad(JOY_BUTTON_DPAD_RIGHT))
	check(host.get_viewport().gui_get_focus_owner() == p.options_button, "Right from START did not focus OPTIONS")
	p._input(_pad(JOY_BUTTON_DPAD_RIGHT))
	check(host.get_viewport().gui_get_focus_owner() == p.cancel_button, "Right from OPTIONS did not focus QUIT EVENT")
	p._input(_key(KEY_ENTER))
	check(counts == [0, 1], "Enter on QUIT EVENT: counts=%s" % [counts])
	await tree.process_frame

	# CAR tile emits garage_requested; STARTING GRID opens grid sub-page and B returns to hub
	var garage_hits := [0]
	p = EventSetupPanel.open_in(host, EventSetupPanel.describe_stage(0), profile_path)
	p.garage_requested.connect(func(): garage_hits[0] += 1)
	await tree.process_frame
	p.car_button.pressed.emit()
	check(garage_hits[0] == 1, "CAR tile did not emit garage_requested")
	p.grid_button.pressed.emit()
	check(p.page == "grid", "STARTING GRID tile did not open grid sub-page")
	p._input(_pad(JOY_BUTTON_B))
	check(p.page == "hub", "Pad B on grid sub-page did not return to hub")
	p.cancel()
	await tree.process_frame

	# Clicking CAR tile on The Goliath (forced_car == "hypercar") stays on hub, shows lock notice, keeps focus & bounds valid
	var goliath_idx := Campaign.index_of("stage_10")
	var goliath_info := EventSetupPanel.describe_stage(goliath_idx, "stock")
	check(String(goliath_info.get("forced_car", "")) == "hypercar", "Goliath forced_car should be hypercar")
	check(not String(goliath_info.get("tip", "")).contains("Save the tyres"), "Goliath tip still mentions tyre saving: '%s'" % goliath_info.get("tip", ""))
	garage_hits = [0]
	p = EventSetupPanel.open_in(host, goliath_info, profile_path)
	p.garage_requested.connect(func(): garage_hits[0] += 1)
	await tree.process_frame
	p.car_button.grab_focus()
	p._input(_key(KEY_ENTER))
	await tree.process_frame
	check(p.page == "hub", "CAR tile on The Goliath jumped to '%s' instead of staying on hub" % p.page)
	check(garage_hits[0] == 0, "CAR tile on The Goliath emitted garage_requested")
	check(p._car_sub.text.contains("LOCKED"), "CAR tile on The Goliath did not show lock notice: '%s'" % p._car_sub.text)
	check(host.get_viewport().gui_get_focus_owner() == p.car_button, "CAR tile on The Goliath lost controller focus")
	var gol_rect := p.panel.get_global_rect()
	check(Rect2(Vector2.ZERO, host.size).grow(1.0).encloses(gol_rect) and gol_rect.grow(1.0).encloses(p.car_button.get_global_rect()),
		"CAR tile lock notice on The Goliath broke panel bounds: %s" % gol_rect)
	p.cancel()

	host.queue_free()
	await tree.process_frame

## Focus starts on START, moves cleanly in 2D on the hub and vertically on sub-pages, and never leaves the panel.
func _test_controller_focus_and_stick(profile_path: String) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var host := Control.new()
	host.size = Vector2(1600, 900)
	tree.root.add_child(host)
	var outside := Button.new()
	outside.text = "OUTSIDE"
	host.add_child(outside)

	var p := EventSetupPanel.open_in(host, EventSetupPanel.describe_stage(0), profile_path)
	await tree.process_frame
	var vp := host.get_viewport()
	check(vp.gui_get_focus_owner() == p.start_button, "focus did not start on START")

	# 2D hub navigation: START -> Down -> DIFFICULTY -> Right -> CAR -> Right -> STARTING GRID -> Up -> OPTIONS
	p._input(_pad(JOY_BUTTON_DPAD_DOWN))
	check(vp.gui_get_focus_owner() == p.difficulty_button, "Down from START did not land on DIFFICULTY")
	p._input(_pad(JOY_BUTTON_DPAD_RIGHT))
	check(vp.gui_get_focus_owner() == p.car_button, "Right from DIFFICULTY did not land on CAR")
	p._input(_pad(JOY_BUTTON_DPAD_RIGHT))
	check(vp.gui_get_focus_owner() == p.grid_button, "Right from CAR did not land on STARTING GRID")
	p._input(_pad(JOY_BUTTON_DPAD_UP))
	check(vp.gui_get_focus_owner() == p.options_button, "Up from STARTING GRID did not land on OPTIONS")

	# Left stick latch & deadzone on Settings sub-page
	p.open_settings("step")
	await tree.process_frame
	check(vp.gui_get_focus_owner() == p.controls.step, "settings did not open focused on step")
	p._input(_axis(JOY_AXIS_LEFT_Y, 0.8)) # Down -> preset
	check(vp.gui_get_focus_owner() == p.controls.preset, "stick down did not move focus to preset")
	p._input(_axis(JOY_AXIS_LEFT_Y, 0.9)) # held -> latched, should not move again
	check(vp.gui_get_focus_owner() == p.controls.preset, "held stick moved focus twice")
	p._input(_axis(JOY_AXIS_LEFT_Y, 0.1)) # release
	p._input(_axis(JOY_AXIS_LEFT_Y, 0.8)) # next push -> aids_toggle
	check(vp.gui_get_focus_owner() == p.aids_toggle, "stick after release did not move to aids_toggle")

	# Focus recovery if focus is externally cleared or moved outside
	outside.grab_focus()
	p._input(_pad(JOY_BUTTON_DPAD_DOWN))
	check(p.focus_items().has(vp.gui_get_focus_owner()), "focus did not recover inside panel from outside button")
	vp.gui_release_focus()
	p._input(_key(KEY_TAB))
	check(p.focus_items().has(vp.gui_get_focus_owner()), "Tab did not keep focus inside panel")

	# Collapsing individual aids while an aid has focus moves focus back to aids_toggle
	p.set_aids_expanded(true)
	(p.controls.esc as Control).grab_focus()
	p.set_aids_expanded(false)
	check(vp.gui_get_focus_owner() == p.aids_toggle, "collapsing aids lost focus: %s" % vp.gui_get_focus_owner())

	p.cancel()
	host.queue_free()
	await tree.process_frame

## OpenWorld hooks: Enter at a beacon opens the event menu, hides the beacon card, pauses sim + clock;
## Cancel returns to free roam; Start applies DifficultyProfile changes and launches stage / mission / live event.
func _test_open_world_integration() -> void:
	var map := TownMap.load_map(OpenWorld.MAP_KEY)
	check(map != null, "open world map failed to load")
	if map == null:
		return
	var world_file := SaveData.path(WorldProgress.SAVE_FILE)
	var saved_world: Variant = FileAccess.get_file_as_string(world_file) if FileAccess.file_exists(world_file) else null
	DifficultyProfile.current = DifficultyProfile.defaults()
	Campaign.reset_progress()
	Story.mark_seen([Story.before_key(0)])

	var tree := Engine.get_main_loop() as SceneTree
	var ow := OpenWorld.new()
	ow.size = Vector2(1600, 900)
	tree.root.add_child(ow)
	await tree.process_frame
	ow.map = map
	ow.progress = WorldProgress.new()
	ow.world = Node3D.new()
	ow.add_child(ow.world)
	ow.route_mesh = MeshInstance3D.new()
	ow.world.add_child(ow.route_mesh)
	ow.builder = TownBuilder.new(map, ow.world)
	ow.drive = FreeCar.new(map)
	ow.car_visual = OpenWorld.CAR_SCENE.instantiate()
	ow.world.add_child(ow.car_visual)
	ow.camera = Camera3D.new()
	ow.world.add_child(ow.camera)
	ow.built = true
	ow.active = true
	ow.set_process(false)
	ow.show()
	ow.hour = 14.0
	ow._refresh_events()

	var asked: Array[int] = []
	ow.stage_requested.connect(func(i: int): asked.append(i))

	# 1. Stage beacon (stage 0 sprint): Enter opens EventSetupPanel, hides beacon card, pauses car & clock
	var s0 := -1
	for k in ow.events.size():
		if not ow.events[k].has("live") and not ow.events[k].has("mission") and int(ow.events[k].stage) == 0:
			s0 = k
			break
	check(s0 >= 0, "stage 0 beacon not found")
	if s0 >= 0:
		ow.drive.place(ow.events[s0].pos as Vector2, 0.0)
		ow.drive.car.vx = 12.0
		ow._check_events()
		var st0 := Campaign.get_stage(0)
		check(ow.hud.card.visible, "stage 0 beacon card did not appear")
		check(ow.hud.card_body.text.contains(Campaign.length_label(st0)) and not ow.hud.card_body.text.contains("1 laps"),
			"stage 0 sprint beacon card should show length_label ('%s'), not '1 laps': '%s'" % [Campaign.length_label(st0), ow.hud.card_body.text])
		check(ow.hud.card_body.text.contains(Campaign.class_line(st0)),
			"stage 0 beacon card missing Campaign.class_line: '%s'" % ow.hud.card_body.text)
		ow._input(_key(KEY_ENTER))
		await tree.process_frame
		check(ow._setup_open() and asked.is_empty(), "Enter at stage beacon did not open EventSetupPanel")
		check(not ow.hud.card.visible, "open-world event card stayed visible behind EventSetupPanel")
		# Open world is paused behind it: car does not move and hour does not advance
		var pos0 := Vector2(ow.drive.car.x, ow.drive.car.y)
		var hour0 := ow.hour
		ow._process(0.5)
		check(Vector2(ow.drive.car.x, ow.drive.car.y).distance_to(pos0) < 1e-4, "car moved while EventSetupPanel was open")
		check(is_equal_approx(ow.hour, hour0), "clock advanced while EventSetupPanel was open (%.4f -> %.4f)" % [hour0, ow.hour])
		# Cancel closes menu without starting stage
		ow.event_setup._input(_key(KEY_ESCAPE))
		await tree.process_frame
		check(not ow._setup_open() and asked.is_empty(), "Esc did not cancel EventSetupPanel cleanly")
		# Open again, open Settings, switch shifting to manual, back to hub, press Enter on START
		ow._input(_key(KEY_ENTER))
		await tree.process_frame
		ow.event_setup.open_settings("shifting")
		(ow.event_setup.controls.shifting as MenuSelector).step(1)
		ow.event_setup.open_hub()
		ow.event_setup._input(_key(KEY_ENTER))
		await tree.process_frame
		check(not ow._setup_open() and asked == [0], "START did not launch stage 0: asked=%s" % [asked])
		check(ow.drive.gearbox == "manual", "profile shifting change did not apply to OpenWorld drive")

	# 2. Live event beacon: Enter opens EventSetupPanel, START launches countdown
	ow.live = LiveEvents.new(map, 42)
	var home := Vector2(map.spots.festival[0], map.spots.festival[1])
	var sp := ow.live.generate(home + Vector2(400.0, 0.0), ow._beacon_points(), "sprint")
	if not sp.is_empty():
		ow.live.board.append(sp)
		ow._live_sync()
		var li := -1
		for k in ow.events.size():
			if String(ow.events[k].get("live", "")) == String(sp.id):
				li = k
				break
		if li >= 0:
			ow.progress.car_class = CarCatalog.index_of("golf4")
			ow.drive.place(ow.events[li].pos as Vector2, 0.0)
			ow._check_events()
			ow._input(_key(KEY_ENTER))
			await tree.process_frame
			check(ow._setup_open() and not ow.live.is_running(), "Enter at live beacon did not open EventSetupPanel")
			ow.event_setup._input(_key(KEY_ENTER))
			await tree.process_frame
			check(not ow._setup_open() and ow.live.holding(), "START on live event did not start countdown")
			check(ow.live.rivals() is EventField and not ow._rival_nodes.is_empty(), "live sprint did not spawn EventField rivals")
			for rn in ow._rival_nodes:
				check(String(rn.get("car_key")) == "golf4",
					"EventField rival visual model '%s' does not match player's driven car 'golf4'" % String(rn.get("car_key")))
			ow._end_run()
			ow.progress.car_class = 0

	# 3. Mission beacon: Enter opens EventSetupPanel, START launches mission on map
	var di := Missions.index_of("drag_quarter")
	Campaign.record_result(0, 1)
	ow.progress.record_live("sprint", 1)
	ow.progress.record_live("drift", 1)
	Story.mark_seen([Story.before_key(di)])
	ow._refresh_events()
	var mi := -1
	for k in ow.events.size():
		if ow.events[k].has("mission") and int(ow.events[k].stage) == di and bool(ow.events[k].open):
			mi = k
			break
	if mi >= 0:
		ow.drive.place(ow.events[mi].pos as Vector2, 0.0)
		ow._check_events()
		ow._input(_key(KEY_ENTER))
		await tree.process_frame
		check(ow._setup_open() and not ow.live.is_running(), "Enter at mission beacon did not open EventSetupPanel")
		ow.event_setup._input(_key(KEY_ENTER))
		await tree.process_frame
		check(not ow._setup_open() and ow.live.holding(), "START on mission did not start countdown")
		ow._end_run()

	ow.queue_free()
	await tree.process_frame
	if saved_world == null:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(world_file))
	else:
		var f := FileAccess.open(world_file, FileAccess.WRITE)
		if f:
			f.store_string(String(saved_world))
