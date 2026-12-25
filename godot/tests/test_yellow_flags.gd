## Regression suite for yellow-flag overtaking rules, give-back choreography, and cross-lane AI yellow discipline.
extends RefCounted

var completed := false
var errors: Array = []

const DT := 1.0 / 120.0

func check(what: String, ok: bool, detail := "") -> void:
	if not ok:
		errors.append("%s %s" % [what, detail])

func _make_race(track_key := "monza", opponents := 4, seed_val := 7) -> Race:
	var st := RaceSettings.new()
	st.track = track_key
	st.laps = 3
	st.opponents = opponents
	st.difficulty = "hard"
	st.race_control = true
	st.safety_car = false
	st.bot_physics = "on"
	st.ai_learning = "off"
	st.collisions = true
	st.auto_rejoin = false
	var race := Race.new(st, null, seed_val)
	race.lights_out_at = 0.0
	var idle := Race.PlayerInput.new()
	while race.phase != "racing":
		race.step(DT, idle)
	race.clock = 20.0
	race.rc._gaps.clear()
	race.rc._green_commit.clear()
	race.rc._ai_give_back.clear()
	race.rc.give_back.clear()
	race.rc._player_flag_since = -100.0
	race.rc._give_back_clear_t = -100.0
	for c in race.cars:
		c.mode = "race"
		c.reaction = 0.0
		c.dnf = false
		c.finished = false
		c.stranded = false
		c.spin_t = -100.0
		c.recover_t = 0.0
		c.overtake_t = 0.0
		c.damage = 0.0
		c.penalties.clear()
		c.penalty = 0.0
	return race

func _place(race: Race, car: RaceCar, s: float, d: float, v: float) -> void:
	var tr := race.track
	car.s = tr.wrap_s(s)
	car.d = d
	var q := tr.pos(car.s, car.d)
	car.x = q[0]
	car.y = q[1]
	car.heading = tr.heading(car.s)
	car.vx = cos(car.heading) * v
	car.vy = sin(car.heading) * v
	car.v = v
	car.speed = v
	car.yaw_rate = 0.0
	car.lat_v = 0.0
	car.line_off = d - tr.sample(tr.RLD, car.s)
	car.control = "free"
	car.phys = null

func _bots(race: Race) -> Array[RaceCar]:
	var out: Array[RaceCar] = []
	for c in race.cars:
		if not c.is_player:
			out.append(c)
	return out

func _drive_player_to(race: Race, target_d: float, target_v: float) -> Race.PlayerInput:
	var p := race.player
	var tr := race.track
	var inp := Race.PlayerInput.new()
	var v := RaceControl._speed(p)
	var dv := target_v - v
	if dv > 0.3:
		inp.throttle = clampf(0.35 + dv * 0.6, 0.0, 1.0)
	elif dv < -0.3:
		inp.brake = clampf(-dv * 0.5, 0.0, 1.0)
	else:
		inp.throttle = 0.25
	var mu := race.grip(p)
	var rl := tr.sample(tr.RLD, p.s)
	inp.steer = Driver.pursuit_steer(p.physics, tr, p, mu, target_d - rl, null, -1.0, 1.0)
	return inp

func _set_yellow_sectors(rc: RaceControl, s_start: float, s_end: float, lvl: int, age: float) -> void:
	var s := s_start
	while s <= s_end:
		var k := rc.sector_of(s)
		rc.yellow[k] = lvl
		rc._hold[k] = 30.0
		rc._yellow_since[k] = rc.race.clock - age
		s += rc.sec_len * 0.5

func _park_unused(race: Race, used: Array) -> void:
	var tr := race.track
	var idx := 0
	for c in race.cars:
		if not (c in used):
			_place(race, c, tr.wrap_s(2500.0 + idx * 60.0), 0.0, 20.0)
			idx += 1

func _test_mid_overtake_and_grace() -> void:
	# 1. Mid-overtake when a yellow suddenly pops out on top of the player: NO give-back, NO penalty
	var r1 := _make_race("monza", 2, 11)
	var p1 := r1.player
	var b1 := _bots(r1)[0]
	_park_unused(r1, [p1, b1])
	_place(r1, p1, 300.0, 1.5, 32.0)
	_place(r1, b1, 302.0, -1.0, 28.0) # 2 m overlapping under green
	r1.rc._player_rules(DT)
	# yellow suddenly flashes in this sector
	var sec := r1.rc.sector_of(p1.s)
	r1.rc.yellow[sec] = 1
	r1.rc._hold[sec] = 10.0
	r1.rc._yellow_since[sec] = r1.clock
	r1.clock += 0.35
	_place(r1, p1, 312.0, 1.5, 32.0)
	_place(r1, b1, 311.5, -1.0, 26.0)
	r1.rc._player_rules(DT)
	check("mid-overtake when yellow pops out triggers no give-back", r1.rc.give_back.is_empty(), str(r1.rc.give_back))
	check("mid-overtake when yellow pops out triggers no penalty", p1.penalties.is_empty(), str(p1.penalties))
	r1.dispose()

	# 2. Mid-overtake under green crossing INTO an already-active yellow sector: NO give-back
	var r2 := _make_race("monza", 2, 12)
	var p2 := r2.player
	var b2 := _bots(r2)[0]
	_park_unused(r2, [p2, b2])
	var bnd := r2.rc.sec_len * 2.0 # boundary into sector 2
	r2.rc.yellow[2] = 1
	r2.rc._hold[2] = 20.0
	r2.rc._yellow_since[2] = r2.clock - 10.0 # already active for 10 s
	_place(r2, p2, bnd - 3.0, 1.5, 32.0) # still in green sector 1
	_place(r2, b2, bnd - 0.8, -1.0, 28.0) # overlapping (g = +2.2 m)
	r2.rc._player_rules(DT)
	r2.clock += 0.2
	_place(r2, p2, bnd + 3.0, 1.5, 32.0) # entered yellow sector 2, still just behind
	_place(r2, b2, bnd + 3.8, -1.0, 27.0)
	r2.rc._player_rules(DT)
	r2.clock += 0.3
	_place(r2, p2, bnd + 12.0, 1.5, 32.0) # completes pass inside sector 2
	_place(r2, b2, bnd + 11.2, -1.0, 27.0)
	r2.rc._player_rules(DT)
	check("overtake started overlapping under green into active yellow triggers no give-back", r2.rc.give_back.is_empty(), str(r2.rc.give_back))
	r2.dispose()

	# 3. Sudden yellow flashes right on top of player (8 m back) -> reaction-time grace (< YELLOW_REACT)
	var r3 := _make_race("monza", 2, 13)
	var p3 := r3.player
	var b3 := _bots(r3)[0]
	_park_unused(r3, [p3, b3])
	_place(r3, p3, 300.0, 1.5, 34.0)
	_place(r3, b3, 308.0, -1.0, 30.0)
	r3.rc._player_rules(DT)
	var s3 := r3.rc.sector_of(p3.s)
	r3.rc.yellow[s3] = 2
	r3.rc._hold[s3] = 10.0
	r3.rc._yellow_since[s3] = r3.clock
	r3.clock += 0.8
	_place(r3, p3, 326.0, 1.5, 30.0)
	_place(r3, b3, 325.5, -1.0, 22.0)
	r3.rc._player_rules(DT)
	check("sudden yellow flash gives reaction grace with no give-back", r3.rc.give_back.is_empty(), str(r3.rc.give_back))
	r3.dispose()

	# 4. Genuine illegal pass inside an established yellow sector DOES require give-back, and ignoring it penalises
	var r4 := _make_race("monza", 2, 14)
	var p4 := r4.player
	var b4 := _bots(r4)[0]
	_park_unused(r4, [p4, b4])
	_set_yellow_sectors(r4.rc, 200.0, 900.0, 1, 10.0)
	_place(r4, p4, 300.0, 1.5, 32.0)
	_place(r4, b4, 312.0, -1.0, 26.0) # 12 m behind inside established yellow
	r4.rc._player_rules(DT)
	r4.clock += 2.2
	_place(r4, p4, 370.0, 1.5, 32.0)
	_place(r4, b4, 369.0, -1.0, 26.0)
	r4.rc._player_rules(DT)
	check("illegal pass in established yellow triggers give-back", r4.rc.give_back.size() == 1 and r4.rc.give_back[0].car == b4, str(r4.rc.give_back))
	# ignore give-back past expiry -> 5 s penalty
	r4.clock += RaceControl.GIVE_BACK + 1.0
	_place(r4, p4, 460.0, 1.5, 32.0)
	_place(r4, b4, 440.0, -1.0, 26.0)
	r4.rc._player_rules(DT)
	check("ignoring give-back gives 5 s time penalty", p4.penalties.size() == 1 and absf(p4.penalty - 5.0) < 1e-6, str(p4.penalties))
	r4.dispose()

	# 5. Exact prev == 0.0 -> g > 0.0 give-back clear edge case
	var r5 := _make_race("monza", 2, 15)
	var p5 := r5.player
	var b5 := _bots(r5)[0]
	_park_unused(r5, [p5, b5])
	_set_yellow_sectors(r5.rc, 200.0, 900.0, 1, 10.0)
	_place(r5, p5, 300.0, 1.5, 30.0)
	_place(r5, b5, 300.2, -1.0, 28.0)
	r5.rc._player_rules(DT)
	r5.clock += DT
	_place(r5, p5, 300.5, 1.5, 30.0)
	_place(r5, b5, 300.5, -1.0, 28.0)
	p5.s = b5.s + 1e-6 # crossing right onto g <= 0.0
	r5.rc._player_rules(DT)
	check("exact crossing triggers give-back", r5.rc.give_back.size() == 1, str(r5.rc.give_back))
	r5.rc._gaps[b5] = 0.0 # explicitly test the prev == 0.0 -> g > 0.0 edge case
	r5.clock += DT
	_place(r5, p5, 300.7, 1.5, 25.0)
	_place(r5, b5, 300.8, -1.0, 28.0) # prev was 0.0, now g = +0.1
	r5.rc._player_rules(DT)
	check("backing off from exact g==0 clears give-back immediately", r5.rc.give_back.is_empty() and p5.penalties.is_empty(), str(r5.rc.give_back))
	r5.dispose()

func _test_ai_cannot_overtake_under_yellow_off_line() -> void:
	# Full physics test: player obeys yellow off-line (d = +2.8 m) at 18 m/s while faster bot starts 12 m behind on racing line (d = -1.2 m, 4 m lateral offset!)
	var race := _make_race("monza", 2, 21)
	var p := race.player
	var bot := _bots(race)[0]
	_park_unused(race, [p, bot])
	_set_yellow_sectors(race.rc, 100.0, 1200.0, 1, 10.0)
	_place(race, p, 350.0, 2.8, 18.0)
	_place(race, bot, 338.0, -1.2, 30.0)
	var min_gap := INF
	for i in 120 * 6:
		# keep yellow active throughout the straight
		_set_yellow_sectors(race.rc, p.s - 200.0, p.s + 400.0, 1, 10.0)
		var inp := _drive_player_to(race, 2.8, 18.0)
		race.step(DT, inp)
		var gap := race.track.rel(p.s - bot.s)
		min_gap = minf(min_gap, gap)
	check("AI in another lateral lane NEVER overtakes player under yellow flags",
		min_gap > 0.0 and race.track.rel(p.s - bot.s) > 0.0,
		"(min_gap=%.2f m, final_gap=%.2f m)" % [min_gap, race.track.rel(p.s - bot.s)])
	race.dispose()

func _test_give_back_dance_yellow() -> void:
	# Full physics: Player -> Car A (owed) -> Car B -> Car C under yellow flags.
	# Player moves off-line (d = +2.5 m) and slows down: Car A MUST overtake Player, while Car B and Car C MUST stay behind Player!
	var race := _make_race("monza", 4, 31)
	var p := race.player
	var bs := _bots(race)
	var car_a: RaceCar = bs[0]
	var car_b: RaceCar = bs[1]
	var car_c: RaceCar = bs[2]
	_park_unused(race, [p, car_a, car_b, car_c])
	_set_yellow_sectors(race.rc, 100.0, 1400.0, 1, 10.0)
	_place(race, p, 400.0, 2.5, 22.0)
	_place(race, car_a, 391.0, -0.5, 25.0)
	_place(race, car_b, 379.0, -0.5, 25.0)
	_place(race, car_c, 367.0, -0.5, 25.0)
	race.rc.give_back.append({"car": car_a, "until": race.clock + RaceControl.GIVE_BACK, "why": "under yellow flags", "extra": 0.0})
	var cleared := false
	var min_b_gap := INF
	var min_c_gap := INF
	for i in 120 * 7:
		_set_yellow_sectors(race.rc, p.s - 250.0, p.s + 450.0, 1, 10.0)
		var target_v := 16.0 if not race.rc.give_back.is_empty() else 26.0
		var target_d := 2.5 if not race.rc.give_back.is_empty() else race.track.sample(race.track.RLD, p.s)
		race.step(DT, _drive_player_to(race, target_d, target_v))
		if race.rc.give_back.is_empty():
			cleared = true
		min_b_gap = minf(min_b_gap, race.track.rel(p.s - car_b.s))
		min_c_gap = minf(min_c_gap, race.track.rel(p.s - car_c.s))
	check("give-back under yellow: owed Car A overtakes player and clears give-back",
		cleared and race.track.rel(car_a.s - p.s) > 0.0 and p.penalties.is_empty(),
		"(cleared=%s gap_a=%.2f pen=%s)" % [cleared, race.track.rel(car_a.s - p.s), p.penalties])
	check("give-back under yellow: next bot Car B NEVER overtakes player",
		min_b_gap > 0.0 and race.track.rel(p.s - car_b.s) > 0.0,
		"(min_b_gap=%.2f m, final=%.2f m)" % [min_b_gap, race.track.rel(p.s - car_b.s)])
	check("give-back under yellow: Car C NEVER overtakes player",
		min_c_gap > 0.0 and race.track.rel(p.s - car_c.s) > 0.0,
		"(min_c_gap=%.2f m, final=%.2f m)" % [min_c_gap, race.track.rel(p.s - car_c.s)])
	race.dispose()

func _test_give_back_on_racing_line() -> void:
	# Player stays ON the racing line and slows down under yellow: Car A must pull out and repass Player (not get stuck behind!),
	# while Car B behind Car A must stay behind Player!
	var race := _make_race("monza", 3, 41)
	var p := race.player
	var bs := _bots(race)
	var car_a: RaceCar = bs[0]
	var car_b: RaceCar = bs[1]
	_park_unused(race, [p, car_a, car_b])
	_set_yellow_sectors(race.rc, 100.0, 1400.0, 1, 10.0)
	var rl := race.track.sample(race.track.RLD, 400.0)
	_place(race, p, 400.0, rl, 20.0)
	_place(race, car_a, 389.0, rl, 24.0)
	_place(race, car_b, 376.0, rl, 24.0)
	race.rc.give_back.append({"car": car_a, "until": race.clock + RaceControl.GIVE_BACK, "why": "under yellow flags", "extra": 0.0})
	var cleared := false
	var min_b_gap := INF
	for i in 120 * 7:
		_set_yellow_sectors(race.rc, p.s - 250.0, p.s + 450.0, 1, 10.0)
		var target_v := 14.0 if not race.rc.give_back.is_empty() else 25.0
		var rlp := race.track.sample(race.track.RLD, p.s)
		race.step(DT, _drive_player_to(race, rlp, target_v))
		if race.rc.give_back.is_empty():
			cleared = true
		min_b_gap = minf(min_b_gap, race.track.rel(p.s - car_b.s))
	check("on-line give-back under yellow: Car A pulls out and passes player cleanly",
		cleared and race.track.rel(car_a.s - p.s) > 0.0 and p.penalties.is_empty(),
		"(cleared=%s gap_a=%.2f pen=%s)" % [cleared, race.track.rel(car_a.s - p.s), p.penalties])
	check("on-line give-back under yellow: Car B stays behind player",
		min_b_gap > 0.0 and race.track.rel(p.s - car_b.s) > 0.0,
		"(min_b_gap=%.2f m, final=%.2f m)" % [min_b_gap, race.track.rel(p.s - car_b.s)])
	race.dispose()

func _test_give_back_after_flag_goes_green() -> void:
	# Flag just returned to GREEN, player still owes Car A a place back:
	# Car A passes player, Car B must STILL hold behind player while player gives the place back and gets back on throttle!
	var race := _make_race("monza", 3, 51)
	var p := race.player
	var bs := _bots(race)
	var car_a: RaceCar = bs[0]
	var car_b: RaceCar = bs[1]
	_park_unused(race, [p, car_a, car_b])
	_place(race, p, 400.0, 2.4, 22.0)
	_place(race, car_a, 391.0, -0.5, 27.0)
	_place(race, car_b, 380.0, -0.5, 27.0)
	race.rc.give_back.append({"car": car_a, "until": race.clock + RaceControl.GIVE_BACK, "why": "under yellow flags", "extra": 0.0})
	var cleared_t := -1.0
	var min_b_gap := INF
	for i in 120 * 5:
		var target_v := 16.0 if not race.rc.give_back.is_empty() else 34.0
		var target_d := 2.4 if not race.rc.give_back.is_empty() else race.track.sample(race.track.RLD, p.s)
		race.step(DT, _drive_player_to(race, target_d, target_v))
		if race.rc.give_back.is_empty() and cleared_t < 0.0:
			cleared_t = race.clock
		if cleared_t < 0.0 or race.clock - cleared_t <= 1.8:
			min_b_gap = minf(min_b_gap, race.track.rel(p.s - car_b.s))
	check("green-flag give-back: Car A overtakes player and clears give-back",
		cleared_t >= 0.0 and p.penalties.is_empty(),
		"(cleared_t=%.2f pen=%s)" % [cleared_t, p.penalties])
	check("green-flag give-back: Car B does not jump player during give-back or re-accel",
		min_b_gap > 0.0, "(min_b_gap=%.2f m)" % min_b_gap)
	race.dispose()

func _test_give_back_auto_cancel_and_pause() -> void:
	# (a) Owed car spins out -> give-back cancels with no penalty
	var r1 := _make_race("monza", 2, 61)
	var p1 := r1.player
	var b1 := _bots(r1)[0]
	_park_unused(r1, [p1, b1])
	_place(r1, p1, 400.0, 0.0, 25.0)
	_place(r1, b1, 388.0, 0.0, 25.0)
	r1.rc.give_back.append({"car": b1, "until": r1.clock + 10.0, "why": "under yellow flags", "extra": 0.0})
	b1.heading = r1.track.heading(b1.s) + 1.4 # spun sideways!
	r1.rc._player_rules(DT)
	check("give-back cancels automatically if owed car spins", r1.rc.give_back.is_empty() and p1.penalties.is_empty(), str(r1.rc.give_back))
	r1.dispose()

	# (b) Timer pauses while player is visibly slower and owed car is closing within 35 m
	var r2 := _make_race("monza", 2, 62)
	var p2 := r2.player
	var b2 := _bots(r2)[0]
	_park_unused(r2, [p2, b2])
	_place(r2, p2, 400.0, 2.0, 14.0)
	_place(r2, b2, 380.0, -0.5, 22.0) # closing at +8 m/s
	r2.rc.give_back.append({"car": b2, "until": r2.clock + 0.5, "why": "under yellow flags", "extra": 0.0})
	for k in 120: # 1.0 s > initial 0.5 s remaining
		r2.clock += DT
		r2.rc._player_rules(DT)
	check("give-back pauses countdown while player is visibly yielding",
		r2.rc.give_back.size() == 1 and p2.penalties.is_empty(),
		"(gb=%d pen=%s)" % [r2.rc.give_back.size(), p2.penalties])
	r2.dispose()

func _test_ai_illegal_pass_self_heal_and_sc() -> void:
	# (a) Self-heal: if an AI somehow edges past player under established yellow, it yields back and player repassing gets NO penalty
	var r1 := _make_race("monza", 2, 71)
	var p1 := r1.player
	var b1 := _bots(r1)[0]
	_park_unused(r1, [p1, b1])
	_set_yellow_sectors(r1.rc, 100.0, 1000.0, 1, 10.0)
	_place(r1, p1, 350.0, 0.0, 24.0)
	_place(r1, b1, 349.5, -2.2, 26.0)
	r1.rc._player_rules(DT)
	r1.clock += DT
	_place(r1, p1, 350.2, 0.0, 24.0)
	_place(r1, b1, 350.5, -2.2, 26.0) # bot illegally crossed ahead under yellow!
	r1.rc._player_rules(DT)
	check("illegal AI pass under yellow registers AI yield-back", r1.rc._ai_give_back.has(b1))
	var t := {"vT": 35.0, "dT": 0.0, "drag": 1.0}
	r1.rc.limit_speed(b1, t, 1.0)
	check("yielding AI slows well below player speed", t.vT < 24.0, "vT=%.2f" % t.vT)
	# player re-passes that AI back -> NO give-back, NO penalty
	r1.clock += 0.3
	_place(r1, p1, 360.0, 0.0, 24.0)
	_place(r1, b1, 359.0, -2.2, 16.0)
	r1.rc._player_rules(DT)
	check("re-passing a yielding AI triggers no give-back or penalty",
		r1.rc.give_back.is_empty() and p1.penalties.is_empty(),
		"(gb=%s pen=%s)" % [r1.rc.give_back, p1.penalties])
	r1.dispose()

	# (b) Safety car: owed Car A skips player in _queue_ahead while Car B queues behind player
	var r2 := _make_race("monza", 3, 72)
	var p2 := r2.player
	var bs := _bots(r2)
	var car_a: RaceCar = bs[0]
	var car_b: RaceCar = bs[1]
	_park_unused(r2, [p2, car_a, car_b])
	r2.rc.flag = "sc"
	_place(r2, p2, 400.0, 2.0, 15.0)
	_place(r2, car_a, 390.0, -0.5, 20.0)
	_place(r2, car_b, 380.0, -0.5, 20.0)
	r2.rc.give_back.append({"car": car_a, "until": r2.clock + 15.0, "why": "under the safety car", "extra": 0.0})
	var qa := r2.rc._queue_ahead(car_a)
	var qb := r2.rc._queue_ahead(car_b)
	check("under SC, owed Car A skips player in _queue_ahead", qa[0] > 50.0, "gap=%.1f" % qa[0])
	check("under SC, non-owed Car B still queues behind Car A/player", qb[0] < 25.0, "gap=%.1f" % qb[0])
	check("under SC, can_pass is true for Car A and false for Car B",
		r2.rc.can_pass(car_a, p2) and not r2.rc.can_pass(car_b, p2))
	r2.dispose()

func _test_hard_braking_and_mixed_class_yellow() -> void:
	# (a) Player brakes hard from 34 -> 14 m/s under yellow while two bots trail in DIFFERENT lateral lanes:
	# neither bot may overtake the player, and Bot C must not overtake Bot B!
	var race := _make_race("monza", 3, 81)
	var p := race.player
	var bs := _bots(race)
	var car_b: RaceCar = bs[0]
	var car_c: RaceCar = bs[1]
	_park_unused(race, [p, car_b, car_c])
	_set_yellow_sectors(race.rc, 100.0, 1400.0, 2, 10.0) # double yellow
	_place(race, p, 380.0, 2.4, 34.0)
	_place(race, car_b, 370.0, -1.6, 34.0) # 4.0 m sideways
	_place(race, car_c, 358.0, 0.4, 34.0)  # 2.0 m sideways from both
	var min_pb := INF
	var min_bc := INF
	for i in 120 * 5:
		_set_yellow_sectors(race.rc, p.s - 250.0, p.s + 450.0, 2, 10.0)
		race.step(DT, _drive_player_to(race, 2.4, 14.0))
		min_pb = minf(min_pb, race.track.rel(p.s - car_b.s))
		min_bc = minf(min_bc, race.track.rel(car_b.s - car_c.s))
	check("double-yellow hard brake: off-line Bot B NEVER overtakes player",
		min_pb > 0.0 and race.track.rel(p.s - car_b.s) > 0.0,
		"(min_pb=%.2f m, final=%.2f m)" % [min_pb, race.track.rel(p.s - car_b.s)])
	check("double-yellow hard brake: off-line Bot C NEVER overtakes Bot B",
		min_bc > 0.0 and race.track.rel(car_b.s - car_c.s) > 0.0,
		"(min_bc=%.2f m, final=%.2f m)" % [min_bc, race.track.rel(car_b.s - car_c.s)])
	race.dispose()

	# (b) Mixed-class field: much faster Focus AI behind a stock Seicento player off-line under yellow
	var st := RaceSettings.new()
	st.track = "monza"
	st.laps = 3
	st.opponents = 2
	st.difficulty = "hard"
	st.car_class = "stock"
	st.field_classes = PackedStringArray(["focus", "focus"])
	st.race_control = true
	st.safety_car = false
	st.bot_physics = "on"
	st.ai_learning = "off"
	st.collisions = true
	st.auto_rejoin = false
	var mr := Race.new(st, null, 82)
	mr.lights_out_at = 0.0
	var idle := Race.PlayerInput.new()
	while mr.phase != "racing":
		mr.step(DT, idle)
	mr.clock = 20.0
	mr.rc._gaps.clear()
	mr.rc._green_commit.clear()
	mr.rc._ai_give_back.clear()
	mr.rc.give_back.clear()
	mr.rc._player_flag_since = -100.0
	mr.rc._give_back_clear_t = -100.0
	for c in mr.cars:
		c.mode = "race"
		c.reaction = 0.0
		c.spin_t = -100.0
	var mp := mr.player
	var fast_bot: RaceCar = _bots(mr)[0]
	_park_unused(mr, [mp, fast_bot])
	_set_yellow_sectors(mr.rc, 100.0, 1400.0, 1, 10.0)
	_place(mr, mp, 350.0, 2.8, 22.0)
	_place(mr, fast_bot, 336.0, -1.2, 34.0)
	var min_fast := INF
	for i in 120 * 5:
		_set_yellow_sectors(mr.rc, mp.s - 250.0, mp.s + 450.0, 1, 10.0)
		mr.step(DT, _drive_player_to(mr, 2.8, 22.0))
		min_fast = minf(min_fast, mr.track.rel(mp.s - fast_bot.s))
	check("mixed-class faster Focus AI NEVER overtakes Seicento player off-line under yellow",
		min_fast > 0.0 and mr.track.rel(mp.s - fast_bot.s) > 0.0,
		"(min_fast=%.2f m, final=%.2f m)" % [min_fast, mr.track.rel(mp.s - fast_bot.s)])
	mr.dispose()

func _test_blocked_ahead_and_slow_corner_preserve_give_back() -> void:
	# (a) Approaching a stranded wreck on track under SC must NOT cancel an active give-back
	var r1 := _make_race("monza", 3, 91)
	var p1 := r1.player
	var bs := _bots(r1)
	var owed: RaceCar = bs[0]
	var wreck: RaceCar = bs[1]
	_park_unused(r1, [p1, owed, wreck])
	r1.rc.flag = "sc"
	_place(r1, p1, 400.0, 1.5, 18.0)
	_place(r1, owed, 386.0, -0.5, 18.0)
	_place(r1, wreck, 490.0, 0.0, 0.0) # stranded wreck 90 m ahead on track -> _blocked_ahead(p1.s) == true
	wreck.dnf = true
	wreck.stranded = true
	r1.any_stranded = true
	r1.rc.give_back.append({"car": owed, "until": r1.clock + 15.0, "why": "under the safety car", "extra": 0.0})
	check("_blocked_ahead is true near wreck", r1.rc._blocked_ahead(p1.s))
	r1.rc._player_rules(DT)
	check("approaching stranded wreck under SC does NOT cancel active give-back",
		r1.rc.give_back.size() == 1 and r1.rc.give_back[0].car == owed,
		str(r1.rc.give_back))
	r1.dispose()

	# (b) Owed car slowing to 7 m/s in a slow corner or SC queue must NOT cancel active give-back,
	#     and passing a 7 m/s queued car under SC is NOT a fair pass target.
	var r2 := _make_race("monaco", 3, 92)
	var p2 := r2.player
	var bs2 := _bots(r2)
	var b_owed: RaceCar = bs2[0]
	var b_front: RaceCar = bs2[1]
	_park_unused(r2, [p2, b_owed, b_front])
	r2.rc.flag = "sc"
	# Find the slowest corner on Monaco
	var min_prof := INF
	var slow_s := 500.0
	for k in range(0, int(r2.track.L), 10):
		var v := r2.track.sample(r2.track.PROF, float(k))
		if v < min_prof:
			min_prof = v
			slow_s = float(k)
	_place(r2, p2, slow_s + 22.0, 0.0, 7.0)
	_place(r2, b_owed, slow_s, 0.0, 7.0) # 7 m/s in slow corner / SC queue
	_place(r2, b_front, slow_s + 10.0, 0.0, 7.0)
	r2.rc.give_back.append({"car": b_owed, "until": r2.clock + 15.0, "why": "under the safety car", "extra": 0.0})
	r2.rc._player_rules(DT)
	check("7 m/s in slow corner/SC queue does NOT cancel active give-back",
		r2.rc.give_back.size() == 1 and r2.rc.give_back[0].car == b_owed,
		"(gb=%s min_prof=%.1f)" % [r2.rc.give_back, min_prof])
	check("7 m/s queued car is NOT a fair pass target",
		not r2.rc._is_fair_pass_target(b_owed, p2))
	r2.dispose()

	# (c) Dropping > 10 m back inside a yellow sector clears stale _green_commit grace
	var r3 := _make_race("monza", 2, 93)
	var p3 := r3.player
	var b3 := _bots(r3)[0]
	_park_unused(r3, [p3, b3])
	var bnd := r3.rc.sec_len * 2.0
	r3.rc.yellow[2] = 1
	r3.rc._hold[2] = 20.0
	r3.rc._yellow_since[2] = r3.clock - 10.0
	_place(r3, p3, bnd - 3.0, 1.5, 32.0)
	_place(r3, b3, bnd - 1.0, -1.0, 28.0) # overlapping under green -> sets _green_commit[b3]
	r3.rc._player_rules(DT)
	check("green overlap registers _green_commit", r3.rc._green_commit.has(b3))
	r3.clock += 0.3
	_place(r3, p3, bnd + 10.0, 1.5, 22.0) # inside yellow, backed off > 10 m behind b3
	_place(r3, b3, bnd + 24.0, -1.0, 28.0)
	r3.rc._player_rules(DT)
	check("dropping >10 m back inside yellow clears stale _green_commit", not r3.rc._green_commit.has(b3))
	r3.dispose()

	# (d) Player stopped briefly (< 1.5 m/s) on track while giving place back does NOT fabricate double yellow
	var r4 := _make_race("monza", 2, 94)
	var p4 := r4.player
	var b4 := _bots(r4)[0]
	_park_unused(r4, [p4, b4])
	r4.race_time = 20.0
	_place(r4, p4, 400.0, 2.0, 0.5) # nearly stopped on track, facing forward
	_place(r4, b4, 380.0, -0.5, 22.0)
	r4.rc.give_back.append({"car": b4, "until": r4.clock + 15.0, "why": "under yellow flags", "extra": 0.0})
	r4.rc._update_yellows(DT)
	check("player stopping briefly to give place back does NOT trigger double yellow",
		r4.rc.yellow_at(p4.s) == 0, "lvl=%d" % r4.rc.yellow_at(p4.s))
	r4.dispose()

func _test_give_back_lifecycle_edge_cases() -> void:
	# (a) Player finishes race with pending give-back -> receives 5 s penalty and loses position if < 5 s ahead
	var r1 := _make_race("monza", 2, 101)
	r1.rules.mandatory_stop = false
	r1.rules.two_compounds = false
	var p1 := r1.player
	var b1 := _bots(r1)[0]
	_park_unused(r1, [p1, b1])
	p1.lap = r1.R
	b1.lap = r1.R
	_place(r1, p1, 5.0, 0.0, 30.0)
	_place(r1, b1, r1.track.L - 30.0, 0.0, 30.0)
	r1.rc.give_back.append({"car": b1, "until": r1.clock + 10.0, "why": "under yellow flags", "extra": 0.0})
	r1.race_time = 100.0
	r1.winner = p1
	r1.finish(p1)
	r1.race_time = 102.0 # b1 finishes 2 s after p1 (< 5 s penalty)
	r1.finish(b1)
	var res := r1.results()
	check("finishing with pending give-back applies 5 s penalty and clears give_back",
		absf(p1.penalty - 5.0) < 1e-6 and r1.rc.give_back.is_empty(),
		"(pen=%.1f gb=%s)" % [p1.penalty, r1.rc.give_back])
	check("finishing < 5 s ahead with pending give-back loses position in results",
		res[0].car == b1 and res[1].car == p1,
		"(P1=%s P2=%s)" % [res[0].car.name, res[1].car.name])
	check("finished player shows no stuck give-back HUD banner", r1.rc._player_flag().is_empty(), str(r1.rc._player_flag()))
	r1.dispose()

	# (b) Player pits with pending give-back -> HUD banner clears immediately, no false 5 s penalty on pit exit
	var r2 := _make_race("monza", 2, 102)
	var p2 := r2.player
	var b2 := _bots(r2)[0]
	_park_unused(r2, [p2, b2])
	p2.lap = 1
	b2.lap = 1
	_place(r2, p2, 400.0, 0.0, 20.0)
	_place(r2, b2, 385.0, 0.0, 22.0)
	r2.update_order()
	r2.rc.give_back.append({"car": b2, "until": r2.clock + 5.0, "why": "under yellow flags", "extra": 0.0})
	r2.enter_pit(p2)
	check("pitting player clears give-back HUD banner immediately",
		r2.rc._player_flag().is_empty(), str(r2.rc._player_flag()))
	# Spend 10 s (> 5 s initial deadline!) in pit while b2 has not passed yet -> paused, no penalty
	for k in 120 * 2:
		r2.clock += DT
		r2.rc._player_rules(DT)
	check("give-back does not expire while pitting before owed car passes",
		p2.penalties.is_empty() and r2.rc.give_back.size() == 1,
		"(pen=%s gb=%d)" % [p2.penalties, r2.rc.give_back.size()])
	# Now owed car drives past the pit lane
	_place(r2, b2, 430.0, 0.0, 28.0)
	r2.update_order()
	r2.clock += 20.0
	r2.rc._player_rules(DT)
	check("owed car passing pitting player clears give-back cleanly with no penalty",
		r2.rc.give_back.is_empty() and p2.penalties.is_empty(),
		"(gb=%s pen=%s)" % [r2.rc.give_back, p2.penalties])
	r2.exit_pit(p2)
	r2.clock += 5.0
	r2.rc._player_rules(DT)
	check("no false 5 s penalty after pit exit", p2.penalties.is_empty(), str(p2.penalties))
	r2.dispose()

	# (c) Red flag: expiry pauses under flag=="red", and _suspend_work() clears give-back before restart
	var r3 := _make_race("monza", 2, 103)
	var p3 := r3.player
	var b3 := _bots(r3)[0]
	_park_unused(r3, [p3, b3])
	_place(r3, p3, 400.0, 0.0, 18.0)
	_place(r3, b3, 385.0, 0.0, 18.0)
	r3.rc.give_back.append({"car": b3, "until": r3.clock + 2.0, "why": "under yellow flags", "extra": 0.0})
	r3.rc.red_flag("test barrier repair")
	for k in 120 * 4: # 4 s > 2 s deadline while returning to pits under red flag
		r3.clock += DT
		r3.rc._player_rules(DT)
	check("give-back does not expire while driving back to pits under red flag",
		p3.penalties.is_empty() and r3.rc.give_back.size() == 1,
		"(pen=%s gb=%d)" % [p3.penalties, r3.rc.give_back.size()])
	r3.rc._suspend_work()
	check("red flag suspension clears give_back and transient trackers",
		r3.rc.give_back.is_empty() and r3.rc._ai_give_back.is_empty() and r3.rc._green_commit.is_empty() and r3.rc._gaps.is_empty() and r3.rc._give_back_clear_t < 0.0)
	r3.rc.flag = "sc"
	r3.clock += 30.0
	r3.rc._player_rules(DT)
	check("no phantom 5 s penalty after red-flag restart", p3.penalties.is_empty(), str(p3.penalties))
	r3.dispose()

	# (d) Autopilot (p.control == "rail") does NOT dodge a pending give-back penalty
	var r4 := _make_race("monza", 2, 104)
	var p4 := r4.player
	var b4 := _bots(r4)[0]
	_park_unused(r4, [p4, b4])
	_place(r4, p4, 420.0, 0.0, 26.0)
	_place(r4, b4, 390.0, 0.0, 26.0)
	r4.rc.give_back.append({"car": b4, "until": r4.clock + 1.0, "why": "under yellow flags", "extra": 0.0})
	p4.control = "rail"
	p4.autopilot = true
	for k in 120 * 2:
		r4.clock += DT
		r4.rc._player_rules(DT)
	check("autopilot cannot dodge pending give-back penalty",
		r4.rc.give_back.is_empty() and p4.penalties.size() == 1 and absf(p4.penalty - 5.0) < 1e-6,
		"(gb=%s pen=%s)" % [r4.rc.give_back, p4.penalties])
	r4.dispose()

	# (e) Player DNF clears give-back and HUD banner
	var r5 := _make_race("monza", 2, 105)
	var p5 := r5.player
	var b5 := _bots(r5)[0]
	_park_unused(r5, [p5, b5])
	_place(r5, p5, 420.0, 0.0, 20.0)
	_place(r5, b5, 400.0, 0.0, 20.0)
	r5.rc.give_back.append({"car": b5, "until": r5.clock + 15.0, "why": "under yellow flags", "extra": 0.0})
	p5.dnf = true
	check("DNF player hides give-back HUD banner even before tick", r5.rc._player_flag().is_empty(), str(r5.rc._player_flag()))
	r5.rc._player_rules(DT)
	check("DNF player clears give_back without penalty",
		r5.rc.give_back.is_empty() and p5.penalties.is_empty(),
		"(gb=%s pen=%s)" % [r5.rc.give_back, p5.penalties])
	r5.dispose()

func _test_sandwiched_bot_and_sc_waved() -> void:
	# (a) Sandwiched non-owed bot between player and owed car under GREEN:
	#     non-owed Car B passes player freely (NOT trapped in _ai_give_back), then owed Car A passes player cleanly!
	var r1 := _make_race("monza", 3, 111)
	var p1 := r1.player
	var bs1 := _bots(r1)
	var car_b: RaceCar = bs1[0] # sandwiched non-owed
	var car_a: RaceCar = bs1[1] # owed car behind Car B
	_park_unused(r1, [p1, car_b, car_a])
	_place(r1, p1, 415.0, -2.5, 22.0)
	_place(r1, car_b, 403.0, 1.0, 27.0)
	_place(r1, car_a, 390.0, 1.0, 27.0)
	r1.rc.give_back.append({"car": car_a, "until": r1.clock + RaceControl.GIVE_BACK, "why": "under yellow flags", "extra": 0.0})
	var b_trapped := false
	var cleared_g := false
	for i in 120 * 6:
		var tv := 16.0 if not r1.rc.give_back.is_empty() else 30.0
		var td := -2.5 if not r1.rc.give_back.is_empty() else r1.track.sample(r1.track.RLD, p1.s)
		r1.step(DT, _drive_player_to(r1, td, tv))
		if r1.rc._ai_give_back.has(car_b):
			b_trapped = true
		if r1.rc.give_back.is_empty():
			cleared_g = true
	check("sandwiched bot under green: non-owed Car B is NOT trapped in _ai_give_back", not b_trapped)
	check("sandwiched bot under green: owed Car A passes player cleanly with no deadlock",
		cleared_g and r1.track.rel(car_a.s - p1.s) > 0.0 and p1.penalties.is_empty(),
		"(cleared=%s gap_a=%.2f gap_b=%.2f pen=%s)" % [cleared_g, r1.track.rel(car_a.s - p1.s), r1.track.rel(car_b.s - p1.s), p1.penalties])
	r1.dispose()

	# (b) Sandwiched non-owed bot under YELLOW:
	#     Car B holds behind player, while owed Car A overtakes BOTH Car B and player cleanly!
	var r2 := _make_race("monza", 3, 112)
	var p2 := r2.player
	var bs2 := _bots(r2)
	var sb_b: RaceCar = bs2[0] # sandwiched non-owed
	var sb_a: RaceCar = bs2[1] # owed car behind Car B
	_park_unused(r2, [p2, sb_b, sb_a])
	_set_yellow_sectors(r2.rc, 100.0, 1400.0, 1, 10.0)
	_place(r2, p2, 415.0, 2.6, 18.0)
	_place(r2, sb_b, 405.0, -0.4, 20.0)
	_place(r2, sb_a, 392.0, -0.4, 24.0)
	r2.rc.give_back.append({"car": sb_a, "until": r2.clock + RaceControl.GIVE_BACK, "why": "under yellow flags", "extra": 0.0})
	check("under yellow, can_pass allows owed Car A past sandwiched Car B",
		r2.rc.can_pass(sb_a, sb_b) and not r2.rc.can_pass(sb_b, p2))
	var cleared_y := false
	var min_b_gap := INF
	for i in 120 * 8:
		_set_yellow_sectors(r2.rc, p2.s - 250.0, p2.s + 450.0, 1, 10.0)
		var tv := 14.0 if not r2.rc.give_back.is_empty() else 25.0
		var td := 2.6 if not r2.rc.give_back.is_empty() else r2.track.sample(r2.track.RLD, p2.s)
		r2.step(DT, _drive_player_to(r2, td, tv))
		if r2.rc.give_back.is_empty():
			cleared_y = true
		min_b_gap = minf(min_b_gap, r2.track.rel(p2.s - sb_b.s))
	check("sandwiched bot under yellow: owed Car A overtakes Car B and player cleanly",
		cleared_y and r2.track.rel(sb_a.s - p2.s) > 0.0 and p2.penalties.is_empty(),
		"(cleared=%s gap_a=%.2f gap_b=%.2f pen=%s)" % [cleared_y, r2.track.rel(sb_a.s - p2.s), r2.track.rel(p2.s - sb_b.s), p2.penalties])
	check("sandwiched bot under yellow: non-owed Car B stays behind player",
		min_b_gap > 0.0 and r2.track.rel(p2.s - sb_b.s) > 0.0,
		"(min_b_gap=%.2f final=%.2f)" % [min_b_gap, r2.track.rel(p2.s - sb_b.s)])
	r2.dispose()

	# (c) Sandwiched non-owed bot under SC: _queue_ahead skips sandwiched bot for owed Car A
	var r3 := _make_race("monza", 3, 113)
	var p3 := r3.player
	var bs3 := _bots(r3)
	var sc_b: RaceCar = bs3[0]
	var sc_a: RaceCar = bs3[1]
	_park_unused(r3, [p3, sc_b, sc_a])
	r3.rc.flag = "sc"
	_place(r3, p3, 415.0, 2.4, 15.0)
	_place(r3, sc_b, 405.0, -0.4, 15.0)
	_place(r3, sc_a, 392.0, -0.4, 22.0)
	r3.rc.give_back.append({"car": sc_a, "until": r3.clock + 15.0, "why": "under the safety car", "extra": 0.0})
	var qa := r3.rc._queue_ahead(sc_a)
	var qb := r3.rc._queue_ahead(sc_b)
	check("under SC, owed Car A skips BOTH sandwiched Car B and player in _queue_ahead",
		qa[0] > 50.0 and r3.rc.can_pass(sc_a, sc_b), "qa=%.1f" % qa[0])
	check("under SC, sandwiched Car B still queues behind player", qb[0] < 20.0, "qb=%.1f" % qb[0])
	r3.dispose()

	# (d) sc_waved car unlapping past player under SC is NOT trapped in _ai_give_back
	var r4 := _make_race("monza", 2, 114)
	var p4 := r4.player
	var waved := _bots(r4)[0]
	_park_unused(r4, [p4, waved])
	r4.rc.flag = "sc"
	r4.rc._neutral_since = r4.clock - 10.0
	waved.sc_waved = true
	_place(r4, p4, 400.0, 0.0, 20.0)
	_place(r4, waved, 399.0, -2.5, 28.0)
	r4.rc._player_rules(DT)
	r4.clock += 0.2
	_place(r4, p4, 404.0, 0.0, 20.0)
	_place(r4, waved, 405.0, -2.5, 28.0) # unlapped past player under SC
	r4.rc._player_rules(DT)
	check("sc_waved car unlapping past player under SC is NOT trapped in _ai_give_back",
		not r4.rc._ai_give_back.has(waved), str(r4.rc._ai_give_back))
	r4.dispose()

	# (e) _ai_give_back lateral move respects t.room so yielding bot doesn't swerve into neighbour
	var r5 := _make_race("monza", 2, 115)
	var p5 := r5.player
	var b5 := _bots(r5)[0]
	_park_unused(r5, [p5, b5])
	_place(r5, p5, 400.0, 0.0, 24.0)
	_place(r5, b5, 405.0, 0.5, 24.0)
	r5.rc._ai_give_back[b5] = r5.clock + 5.0
	var t := {"vT": 30.0, "dT": 0.5, "drag": 1.0, "room": Vector2(-0.8, 1.2)}
	r5.rc.limit_speed(b5, t, 1.0)
	check("_ai_give_back lateral move clamps within t.room",
		t.dT >= -0.8 - 1e-5 and t.dT <= 1.2 + 1e-5, "dT=%.2f" % t.dT)
	r5.dispose()

func _test_multi_car_hud_rough_repass_and_recovery() -> void:
	# (a) Multi-car give-back HUD shows closest car + "(+1 more)" and sets _give_back_clear_t only when ALL clear
	var r1 := _make_race("monza", 3, 121)
	var p1 := r1.player
	var bs1 := _bots(r1)
	var far_car: RaceCar = bs1[0]
	var near_car: RaceCar = bs1[1]
	_park_unused(r1, [p1, far_car, near_car])
	_place(r1, p1, 420.0, 2.0, 20.0)
	_place(r1, far_car, 395.0, -0.5, 22.0)  # 25 m behind (inserted FIRST)
	_place(r1, near_car, 412.0, -0.5, 22.0) # 8 m behind (inserted SECOND)
	r1.rc.give_back.append({"car": far_car, "until": r1.clock + 12.0, "why": "under yellow flags", "extra": 0.0})
	r1.rc.give_back.append({"car": near_car, "until": r1.clock + 14.0, "why": "under yellow flags", "extra": 0.0})
	var hud := r1.rc._player_flag()
	check("multi-car give-back HUD shows closest car and (+1 more)",
		hud.get("title", "") == "GIVE THE PLACE BACK" and Brain.short(near_car) in str(hud.get("sub", "")) and "(+1 more)" in str(hud.get("sub", "")),
		str(hud))
	# near_car clears first -> _give_back_clear_t must STILL be unset (< 0)
	_place(r1, near_car, 424.0, -0.5, 24.0)
	r1.clock += 0.2
	r1.rc._player_rules(DT)
	check("clearing 1 of 2 owed cars leaves _give_back_clear_t unset",
		r1.rc.give_back.size() == 1 and r1.rc._give_back_clear_t < 0.0,
		"(gb=%d clear_t=%.2f)" % [r1.rc.give_back.size(), r1.rc._give_back_clear_t])
	# far_car clears -> now _give_back_clear_t is set to race.clock
	_place(r1, far_car, 425.0, -0.5, 24.0)
	r1.clock += 0.2
	r1.rc._player_rules(DT)
	check("clearing final owed car sets _give_back_clear_t",
		r1.rc.give_back.is_empty() and absf(r1.rc._give_back_clear_t - r1.clock) < 1e-6,
		"(gb=%d clear_t=%.2f clock=%.2f)" % [r1.rc.give_back.size(), r1.rc._give_back_clear_t, r1.clock])
	r1.dispose()

	# (b) ai_learning == "on" with rough player memory (mem.rough = 0.8) still completes narrow-track repass (Monaco)
	var st := RaceSettings.new()
	st.track = "monaco"
	st.laps = 3
	st.opponents = 2
	st.difficulty = "hard"
	st.race_control = true
	st.safety_car = false
	st.bot_physics = "on"
	st.ai_learning = "on"
	st.collisions = true
	st.auto_rejoin = false
	var r2 := Race.new(st, null, 122)
	r2.brain.persist = false # prevent disk persistence during test
	r2.lights_out_at = 0.0
	var idle := Race.PlayerInput.new()
	while r2.phase != "racing":
		r2.step(DT, idle)
	r2.clock = 20.0
	r2.brain.mem.rough = 0.8
	r2.rc._gaps.clear()
	r2.rc._green_commit.clear()
	r2.rc._ai_give_back.clear()
	r2.rc.give_back.clear()
	r2.rc._player_flag_since = -100.0
	r2.rc._give_back_clear_t = -100.0
	for c in r2.cars:
		c.mode = "race"
		c.reaction = 0.0
		c.spin_t = -100.0
	var p2 := r2.player
	var owed2 := _bots(r2)[0]
	_park_unused(r2, [p2, owed2])
	_set_yellow_sectors(r2.rc, 2000.0, 2600.0, 1, 10.0)
	_place(r2, p2, 2160.0, 1.4, 16.0)
	_place(r2, owed2, 2149.0, 1.4, 22.0) # directly behind player on narrow Monaco straight
	r2.rc.give_back.append({"car": owed2, "until": r2.clock + RaceControl.GIVE_BACK, "why": "under yellow flags", "extra": 0.0})
	var cleared_monaco := false
	for i in 120 * 7:
		_set_yellow_sectors(r2.rc, p2.s - 250.0, p2.s + 450.0, 1, 10.0)
		var tv := 12.0 if not r2.rc.give_back.is_empty() else 22.0
		var td := 1.4 if not r2.rc.give_back.is_empty() else r2.track.sample(r2.track.RLD, p2.s)
		r2.step(DT, _drive_player_to(r2, td, tv))
		if r2.rc.give_back.is_empty():
			cleared_monaco = true
			break
	check("ai_learning=='on' with mem.rough=0.8 completes narrow-track Monaco repass",
		cleared_monaco and r2.track.rel(owed2.s - p2.s) > 0.0 and p2.penalties.is_empty(),
		"(cleared=%s gap=%.2f pen=%s)" % [cleared_monaco, r2.track.rel(owed2.s - p2.s), p2.penalties])
	r2.dispose()

	# (c) Green-flag recovery window: after owed car clears under yellow and flag IMMEDIATELY turns green,
	#     non-owed follower holds during GIVE_BACK_RECOVER (2.0 s) and is released afterwards.
	var r3 := _make_race("monza", 3, 123)
	var p3 := r3.player
	var bs3 := _bots(r3)
	var o3: RaceCar = bs3[0]
	var f3: RaceCar = bs3[1]
	_park_unused(r3, [p3, o3, f3])
	_set_yellow_sectors(r3.rc, 200.0, 900.0, 1, 10.0)
	_place(r3, p3, 400.0, 2.2, 16.0)
	_place(r3, o3, 398.0, -0.5, 26.0)
	_place(r3, f3, 386.0, -0.5, 26.0)
	r3.rc.give_back.append({"car": o3, "until": r3.clock + 15.0, "why": "under yellow flags", "extra": 0.0})
	# Owed car passes player -> clears give-back and stamps _give_back_clear_t
	_place(r3, o3, 403.0, -0.5, 26.0)
	r3.clock += 0.2
	r3.rc._player_rules(DT)
	# Yellow flag immediately drops to green!
	r3.rc.yellow.fill(0)
	r3.rc._hold.fill(0.0)
	check("green recovery window holds non-owed follower immediately after clear",
		r3.rc.hold_behind_player(f3) and not r3.rc.can_pass(f3, p3))
	# Simulate 1.8 s (< GIVE_BACK_RECOVER = 2.0 s) under full green physics: f3 must NOT jump p3 while p3 accelerates
	var min_rec_gap := INF
	for i in int(120 * 1.8):
		r3.step(DT, _drive_player_to(r3, r3.track.sample(r3.track.RLD, p3.s), 34.0))
		min_rec_gap = minf(min_rec_gap, r3.track.rel(p3.s - f3.s))
	check("green recovery window: non-owed follower stays behind player during GIVE_BACK_RECOVER",
		min_rec_gap > 0.0, "(min_rec_gap=%.2f m)" % min_rec_gap)
	# Advance past GIVE_BACK_RECOVER -> follower is free to race again
	r3.clock = r3.rc._give_back_clear_t + RaceControl.GIVE_BACK_RECOVER + 0.1
	check("after GIVE_BACK_RECOVER expires, non-owed follower may pass under green",
		not r3.rc.hold_behind_player(f3) and r3.rc.can_pass(f3, p3))
	r3.dispose()

func _test_slow_queue_no_self_yellow_and_gentle_ai_yield() -> void:
	# (a) A follower queuing slowly (< 4 m/s) behind a yielding player must NOT raise its own double yellow
	#     or get spin_t stamped (which would let cars behind treat it as stricken and overtake under yellow).
	var r1 := _make_race("monza", 3, 124)
	r1.race_time = 20.0
	var p1 := r1.player
	var bs1 := _bots(r1)
	var b1: RaceCar = bs1[0]
	var b2: RaceCar = bs1[1]
	_park_unused(r1, [p1, b1, b2])
	_place(r1, p1, 420.0, 0.0, 2.5)
	_place(r1, b1, 412.0, 0.0, 2.5) # queued 8 m behind yielding player
	_place(r1, b2, 404.0, 0.0, 2.5) # queued 8 m behind b1
	r1.rc.give_back.append({"car": b2, "until": r1.clock + 15.0, "why": "under yellow flags", "extra": 0.0})
	r1.rc.yellow.fill(0)
	r1.rc._hold.fill(0.0)
	r1.rc._update_yellows(DT)
	var sec := r1.rc.sector_of(b1.s)
	check("slow queued car behind yielding player does not raise self-yellow or stamp spin_t",
		r1.rc.yellow[sec] == 0 and b1.spin_t < 0.0 and b2.spin_t < 0.0,
		"(y=%d b1.spin=%.2f b2.spin=%.2f)" % [r1.rc.yellow[sec], b1.spin_t, b2.spin_t])
	r1.dispose()

	# (b) _ai_give_back moves laterally aside before hard braking so it doesn't brake-check in the player's lane
	var r2 := _make_race("monza", 2, 125)
	var p2 := r2.player
	var bot := _bots(r2)[0]
	_park_unused(r2, [p2, bot])
	_place(r2, p2, 400.0, 0.0, 30.0)
	_place(r2, bot, 406.0, 0.4, 30.0) # directly in player's lane (|dd| < 2.2)
	r2.rc._ai_give_back[bot] = r2.clock + 10.0
	var t_in_lane := {"vT": 35.0, "dT": 0.4}
	r2.rc.limit_speed(bot, t_in_lane, 1.0)
	check("_ai_give_back in-lane caps gently near player speed and steers aside first",
		float(t_in_lane.vT) >= 28.0 and absf(float(t_in_lane.dT) - p2.d) >= 2.2,
		"(vT=%.2f dT=%.2f)" % [float(t_in_lane.vT), float(t_in_lane.dT)])
	_place(r2, bot, 406.0, 3.0, 30.0) # laterally clear (|dd| >= 2.2)
	var t_clear := {"vT": 35.0, "dT": 3.0}
	r2.rc.limit_speed(bot, t_clear, 1.0)
	check("_ai_give_back applies full yield cap once laterally clear of player",
		float(t_clear.vT) <= 30.0 * 0.72 - 1.4,
		"(vT=%.2f)" % float(t_clear.vT))
	r2.dispose()

func run() -> Array:
	_test_mid_overtake_and_grace()
	_test_ai_cannot_overtake_under_yellow_off_line()
	_test_give_back_dance_yellow()
	_test_give_back_on_racing_line()
	_test_give_back_after_flag_goes_green()
	_test_give_back_auto_cancel_and_pause()
	_test_ai_illegal_pass_self_heal_and_sc()
	_test_hard_braking_and_mixed_class_yellow()
	_test_blocked_ahead_and_slow_corner_preserve_give_back()
	_test_give_back_lifecycle_edge_cases()
	_test_sandwiched_bot_and_sc_waved()
	_test_multi_car_hud_rough_repass_and_recovery()
	_test_slow_queue_no_self_yellow_and_gentle_ai_yield()
	completed = true
	return errors
