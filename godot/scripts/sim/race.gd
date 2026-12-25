## Race simulation: field, AI drivers, player physics, pit stops, weather, timing and collisions
## (port of js/race.js). Step it at a fixed 120 Hz with step(dt, input).
class_name Race
extends RefCounted

const G := 9.81 ## gravity, m/s²

## The opponents are real drivers, each with their set-up and character: see Drivers.ROSTER. With
## RaceSettings.real_drivers off the field is the JS reference's instead: [name, paint colour], all on the
## stock car, the first `RaceSettings.opponents` of them.
const BOTS := [
	["Giancarlo Bianchi", "#1d4fa3"], ["Marek Kowalski", "#f2c318"], ["Luca Ferraro", "#f4f4f4"],
	["Zbigniew Nowak", "#2e8b57"], ["Paolo Esposito", "#ff7f11"], ["Krzysztof Wiśniewski", "#7b2cbf"],
	["Matteo Romano", "#00a6d6"], ["Tomasz Wójcik", "#c9184a"], ["Hans Becker", "#404040"],
	["Jan Kamiński", "#9bd13b"], ["Sofia Greco", "#ff66b3"], ["Agnieszka Lewandowska", "#8d6e63"],
	["Klaus Schmidt", "#1b998b"], ["Andrzej Zieliński", "#b5838d"], ["Francesca Ricci", "#6a994e"],
]
const BOT_NUMBERS := [3, 5, 8, 11, 14, 17, 21, 23, 27, 33, 44, 55, 63, 77, 88]

## band: how hard the field is pulled back towards the player when a gap opens (rubber-band pace, ±).
## A single mistake shouldn't hand the win to someone three seconds a lap off your pace, so the bots
## give a little of that back the way real opposition would — pushing harder when they're behind,
## backing off a fraction when they've broken clear. It fades out on Hard and is off on Alien.
const DIFFICULTY := {
	"easy": {"skill": 0.93, "spread": 0.035, "mistakes": 0.12, "band": 0.05},
	"medium": {"skill": 0.955, "spread": 0.028, "mistakes": 0.07, "band": 0.035},
	"hard": {"skill": 0.975, "spread": 0.02, "mistakes": 0.04, "band": 0.015},
	"alien": {"skill": 0.995, "spread": 0.01, "mistakes": 0.02, "band": 0.0},
}
## Share of the racing line's limit speed the full-assist brake lets the player carry into a corner.
const ASSIST_PACE := 0.97
const DRIFT_ASSIST_FULL := 0.6 ## counter-steer help for the player in a slide (Physics.Env.drift_assist), by driving-aid level
const DRIFT_ASSIST_ABS := 0.35
const TOW_MAX := 0.35 ## drag lost in a full slipstream, right behind a car at speed
const RAIL_LOAD_NORM := 0.66 ## mean of 0.45 + 1.1u² over a lap, so a bot's average wear stays at the nominal figure

## Zero-alloc scratch structs returned by side_room(), traffic(), targets().
class SideOut:
	var lo := -INF
	var hi := INF
	var squeeze_v := NAN

class TrafOut:
	var vT := 0.0
	var dT := 0.0
	var drag := 1.0
	var has_room := false
	var room := Vector2(-INF, INF)
	var urgent := false

class TgtOut:
	var vT := 0.0
	var dT := 0.0
	var drag := 1.0
	var K := 0.0
	var err = null
	var rl := 0.0
	var room := Vector2(-INF, INF)
	var urgent := false

## Player controls for one tick.
class PlayerInput:
	var throttle := 0.0
	var brake := 0.0
	var steer := 0.0
	var shift_up := false
	var shift_down := false
	var handbrake := 0.0 ## 0..1: Space or the pad's A button
	var nitro := false ## the Nitrous modifier's button (Shift, pad L3)

# ---------------- weather ----------------
class Weather:
	var mode := "dry"
	var rain := 0.0
	var wet := 0.0
	var snow := 0.0
	var hail := 0.0
	var fog := 0.0
	var showers: Array = [] ## [{start, end, intensity}]

	func _init(mode_: String, duration: float, rng: SimUtil.Rng) -> void:
		mode = mode_
		if mode == "wet":
			rain = 0.7
			wet = 0.85
		elif mode == "snow":
			snow = 0.85
			wet = 0.65
			rain = 0.0
		elif mode == "hail":
			hail = 0.90
			wet = 0.75
			rain = 0.35
		elif mode == "fog":
			fog = 1.0
			wet = 0.15
			rain = 0.0
		if mode == "variable":
			if duration < 5400.0:
				var start := duration * (0.22 + 0.3 * rng.next())
				showers.append({"start": start, "end": start + duration * (0.22 + 0.25 * rng.next()), "intensity": 0.6 + 0.4 * rng.next()})
			else:
				# endurance races: a shower every few hours, each 20–80 minutes long
				var t := 1800.0 + rng.next() * 5400.0
				while t < duration - 1200.0:
					var len := 1200.0 + rng.next() * 3600.0
					showers.append({"start": t, "end": minf(duration, t + len), "intensity": 0.45 + 0.55 * rng.next()})
					t += len + 3600.0 * (2.0 + rng.next() * 4.0)

	func update(dt: float, t: float) -> void:
		if mode == "variable":
			var r := 0.0
			for sh in showers:
				r = maxf(r, sh.intensity * SimUtil.smooth01((t - sh.start) / 60.0) * SimUtil.smooth01((sh.end - t) / 60.0))
			rain = r
		if mode == "dry" or mode == "snow" or mode == "hail" or mode == "fog":
			return
		var target := minf(1.0, rain * 1.2)
		if rain > 0.05 and target > wet:
			wet = minf(target, wet + rain * dt / 140.0)
		else:
			wet = maxf(0.0, wet - dt / 420.0)

	func forecast(t: float) -> String:
		if mode == "dry":
			return "Dry all race"
		if mode == "wet":
			return "Rain all race"
		if mode == "snow":
			return "Snow all race — icy conditions"
		if mode == "hail":
			return "Severe hail storm — low traction"
		if mode == "fog":
			return "Dense fog all race — visibility restricted"
		var sh = null
		for x in showers:
			if t < x.end:
				sh = x
				break
		var mins := func(x: float) -> String:
			var m := maxi(1, SimUtil.js_round(x / 60.0))
			return "~%d min" % m if m < 90 else "~%.1f h" % (m / 60.0)
		if sh == null:
			return "Rain has passed — dry to the flag" if showers.size() else "Dry all race"
		if t < sh.start - 20.0:
			return "Rain expected in %s" % mins.call(sh.start - t)
		return "Raining — easing in %s" % mins.call(sh.end - t)

# ---------------- models ----------------
var car_model: CarModel
var mods := {} ## CarMods switched on for the player's car (set by the game; empty in tests and for parity)
var nitro := 1.0 ## the Nitrous bottle, 0..1
var nitro_burning := false
var brake_k := 1.0 ## rail braking against the stock car's (the hypercar's grip); 1.0 for the stock Seicento
var brake_aero := 0.0 ## rail braking from downforce, m/s² per (m/s)² at mu = 1
## [CarModel, Physics] for each car set-up in the race, so cars on the same one share them (Race.fit_setup).
var _setup_cars := {}
## The race's own car (s.car_class, the player's) as a CarCatalog key, and whether any opponent drives another
## (RaceSettings.field_classes): then each car carries its own class (RaceCar.class_model, prof, brake_k...).
var car_key := "stock"
var mixed := false
## CarCatalog key -> {model, phys, prof, brake_k, brake_aero} for each car class on the grid (_class_kit).
var _class_kits := {}
## CarCatalog key -> the CarModel of a rival class, kept across races so Track.profile_for's cache (by spec) holds.
static var _class_models := {}
var tyres: Tyres
var strategy: Strategy
var phys: Physics
var spec: CarSpec

# ---------------- state ----------------
var s: RaceSettings
var track: Track
var cal: Dictionary
var fpl := 0.0
var timed := false
var duration := 0.0
var R := 0 ## race distance in laps (a running estimate for timed races)
var start_hour := 14.0
var rng: SimUtil.Rng
var rules := {}
var clock := 0.0
var _player_wall_t := -INF ## clock at the player's last barrier contact (the drift handling rests just after one)
var green_at := INF
var lights_out_at := 0.0
var phase := "countdown" ## countdown | racing | finished
var events: Array = [] ## [{id, t, text, kind}]
var event_seq := 0
var cp := {} ## checkpoint index -> race time the leader passed it
var cp_step := 25.0
var finish_count := 0
var winner: RaceCar = null
var projected := false ## the finish was projected from the field's pace rather than raced (approximate_finish)
var fastest = null ## {t, car}
var penalty_time := 0.0
var weather: Weather
var plan_wet_start := 0.0
var cars: Array[RaceCar] = []
var order: Array[RaceCar] = []
var _collide_live: Array[RaceCar] = [] ## scratch for collide(), reused every tick
var _sat_axes := PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]) ## scratch for sat()
var _side_out := SideOut.new()
var _traf_out := TrafOut.new()
var _tgt_out := TgtOut.new()
var _contact_r2 := 16.0 ## collide(): centres further apart than this (m²) can't touch (4 m, or two of the field's longest cars)
## traffic() looks only at the cars near the one it drives: _ring holds every car sorted by where it was at
## the start of the tick (an insertion sort, as the order barely changes from tick to tick), and the search
## allows for how far any car can have moved since. A car that jumps further (a recovery, a rejoin) marks
## the ring stale and traffic() goes back to the whole field until the next tick.
var _ring: Array[RaceCar] = []
var _ring_s := PackedFloat64Array() ## distance along the lap of each _ring car at the start of the tick
var _ring_slack := 0.0 ## m a car may move in one tick before the ring is stale
var _ring_stale := true
var _near: Array[RaceCar] = [] ## scratch for traffic(): the cars near the one it drives
const RING_V_MAX := 100.0 ## m/s: faster than any car goes, for the ring's slack
## A car lies stranded somewhere: recounted every tick and set at once by RaceControl._strand, so
## avoid_wrecks() can be skipped while nobody is.
var any_stranded := false
var player: RaceCar
var phys_bots := true
var quali_bots: Array[RaceCar] = [] ## qualifying session: the field that "ran" elsewhere, kept off the circuit
var quali_times := {} ## bot id -> qualifying lap time
var quali_fuel := 0.0 ## litres in the tank for a qualifying run
var phys_near_only := false ## battery saver: bots far from the player stay on the rail model
var bot_smooth_line := true ## physics bots ease mistakes in (and slew their lateral target, see line_slew); false steers at the raw target, as the JS reference does
## m/s a bot may move its lateral target across the track; 0 leaves it unslewed. Off: at 6 or 12 m/s it cost more
## contacts and cautions than it saved (Monaco's damage doubled over 12 seeds), even with dodges exempt
var line_slew := 0.0
var line_slew_per_m := 0.25 ## and at most this far across per metre it travels
const ERR_RAMP := 0.8 ## s a driving error takes to build up to its full sideways offset
var bot_uturn := true ## a spun bot drives itself round; false lifts it back onto the line within 1.2 s, as the JS reference does (tests/test_race.gd)
var warp := 1
var brain: Brain = null
var limiter := false ## the player has the flag speed limiter switched on (V)
## An open-world event (EventField): the player's car is driven by the host (the open world's FreeCar) and only
## mirrored here, so the bots race it and touch it (collide) but the race never moves it, never finishes it and
## never holds it inside its walls (shove, room); the host sets its pose before each step and takes the contact back.
var external_player := false
var stop_at := INF ## m along the lap where cars home park (EventField: the end of the road past the finish); INF: they drive on
var collide_finished := false ## cars home still touch the others (EventField: parked past the finish line)
const PARK_GAP := 6.5 ## m between two parked cars on one side
var pass_wall := 0.0 ## > 0: a bot may pull out to overtake as far as this inside its wall (Track.reach), past the road's edge where the wall stands back (EventTrack: a single-track lane's verge)
var grip_mul := 1.0 ## every car's grip (grip()) scaled: EventField puts the open world's weather grip (FreeCar.mu) here
var mechanical_damage := false ## crashes cost power, grip and parts for every car (RaceSettings.mechanical_damage, or a rally stage); else cosmetic only
var rc: RaceControl = null ## flags, safety car, stewards and damage (null: contact is just physics, as before)
var stage: Rally.Stage = null ## s.mode == "rally": the special stage's clock, splits and penalties
var tt: TimeTrial = null ## s.mode == "time_trial": sectors, the live delta and the lap list
var drift: DriftScore = null ## s.drift_score: the player's drift points (a campaign drift mission)
var knocked_out: Array = [] ## s.knockout: [{car, lap}] in the order the cars were eliminated
var out_order := {} ## s.knockout: car -> the order it left the race in (1 first), knock-outs and retirements alike
var _start_run := {} ## s.finish_distance: car -> its s on the grid, so each car runs the same distance from its own spot
var _loose := false ## the baked loose spans grip as gravel or dirt (TrackDef.loose_grip or RaceSettings.loose_spans)
var last_contact := 0.0
## Hits for the game's sound (WorldAudio), oldest first, IMPACT_STRIDE floats each: x, y, closing speed (m/s),
## kind (0 a barrier, 1 another car) and the two cars' ids (the second -1 for a barrier). Only kept while
## hear_impacts is on, and whoever turns it on empties the list; the race itself never reads it.
var impacts := PackedFloat32Array()
var hear_impacts := false
const IMPACT_STRIDE := 6

var _env := Physics.Env.new()
var diff_params: Dictionary = {} ## the field's Race.DIFFICULTY row (moved by s.difficulty_shift: DifficultyProfile.race_params)
## the driving aids, read once from the settings (RaceSettings.aid): ABS, traction and stability control are the
## whole field's, steering and braking assist the player's
var aid_abs := true
var aid_tc := true
var aid_esc := true
var aid_steer := true
var aid_brake := true
var _ctl := Physics.Controls.new()
var _uturn_ctl := Physics.Controls.new()
var _surf_car: RaceCar
var _surf_nx := 0.0
var _surf_ny := 0.0
var _surf_hw := 0.0
var _surf_s_wrap := 0.0
var _surf_in_cobbles := false
var _surf_loose_kind := 0
var _surf_pit_ok := false
var _surface_fn: Callable
## Physics surface of the road itself: SURF_TRACK, or SURF_GRAVEL_ROAD on a gravel rally stage (the tyres meet
## the loose surface in the physics; plan_grip carries it into the drivers' judgement).
var road_surf := Physics.SURF_TRACK
var _steer_k := 1.0 ## Physics.SURF_STEER of road_surf

## Tracks are built (and calibrated) once per session.
static var _track_cache := {}

static func get_track(key: String) -> Track:
	if not _track_cache.has(key):
		_track_cache[key] = Track.new(Track.load_def(key))
	return _track_cache[key]

## models: {car_model, tyres, strategy} to share them between races (optional).
## seed_: PRNG seed; -1 picks a random one.
## Breaks the race's reference cycles (its learning AI and race control point back at it, the surface lookup
## captures it) so it is freed once dropped. Call when a race is discarded.
func dispose() -> void:
	_surface_fn = Callable()
	_env.surface = Callable()
	if brain:
		brain.race = null
	if rc:
		rc.race = null
	if stage:
		stage.race = null
	if tt:
		tt.race = null

func _surface_at_car(x: float, y: float) -> int:
	return surface_at(_surf_car, x, y)

func _init(settings: RaceSettings, player_plan = null, seed_ := -1, models := {}) -> void:
	car_model = models.get("car_model", CarModel.new())
	tyres = models.get("tyres", Tyres.new())
	strategy = models.get("strategy", Strategy.new(car_model, tyres))
	spec = car_model.spec
	phys = Physics.new(car_model)
	_setup_cars[_setup_key(CarSetup.stock())] = [car_model, phys]
	_surface_fn = _surface_at_car
	s = settings
	aid_abs = settings.aid("abs")
	aid_tc = settings.aid("tc")
	aid_esc = settings.aid("esc")
	aid_steer = settings.aid("steer")
	aid_brake = settings.aid("brake")
	if settings.surface == "gravel" or settings.surface == "dirt":
		road_surf = Physics.SURF_GRAVEL_ROAD if settings.surface == "gravel" else Physics.SURF_DIRT
		_steer_k = Physics.SURF_STEER[road_surf]
	track = get_track(settings.track)
	track.PROF = track.profile_for(car_model)
	_loose = track.cfg.loose_grip or settings.loose_spans
	if _loose:
		track.PROF = track.loose_profile(track.PROF) # the AI slows for the gravel it now meets (surface_at)
	if spec.resource_name != "": # a derived car (CarCatalog: the hypercar, the Golf...): its own grip and downforce
		brake_k = spec.grip_k / 1.4
		brake_aero = brake_k * 0.5 * 1.225 * maxf(0.0, -spec.lift_a) / car_model.mass_with_fuel(spec.tank * 0.5)
	car_key = settings.car_class if CarCatalog.is_key(settings.car_class) else "stock"
	_class_kits[car_key] = {"model": car_model, "phys": phys, "prof": track.PROF, "brake_k": brake_k, "brake_aero": brake_aero}
	cal = strategy.calibrate(track)
	fpl = cal.fuel_per_lap * settings.fuel_mult
	# timed races (up to 24 h) finish when the leader crosses the line after the clock runs out;
	# R is then a running estimate of the leader's total laps
	timed = settings.format == "time"
	duration = settings.hours * 3600.0 if timed else 0.0
	R = strategy.estimate_laps(track, duration, _est_settings()) if timed else settings.laps
	if settings.qualifying:
		R = 1 + Qualifying.timed_laps(cal.T0) # an out lap, then the timed laps
	start_hour = settings.start_hour
	rng = SimUtil.Rng.new(seed_ if seed_ >= 0 else randi() & 0x7fffffff)
	rules = {"mandatory_stop": settings.mandatory_stop, "two_compounds": settings.two_compounds, "refuel": settings.refuel}
	lights_out_at = 6.0 + rng.next() * 2.0
	if settings.qualifying:
		lights_out_at = 2.0 # no start lights: the session opens when the pit lane does
	penalty_time = SimUtil.js_round(cal.pit_drive_loss + 15.0)
	weather = Weather.new(settings.weather, duration if timed else R * cal.T0 * 1.08, rng)
	plan_wet_start = weather.wet
	# bots drive the same four-wheel physics as the player; the UI sets warp, and anything faster than
	# real time (or the menu demo) runs them on the cheaper rail model
	phys_bots = not settings.demo and settings.bot_physics != "off"
	phys_near_only = settings.bot_physics == "near"
	# learning AI (off: every bot drives one fixed pace everywhere, as before)
	brain = Brain.new(self, not settings.demo) if settings.ai_learning != "off" and not settings.qualifying else null
	build_field(player_plan)
	mechanical_damage = settings.mechanical_damage or settings.mode == "rally"
	if settings.damage_mode in ["off", "cosmetic"]:
		mechanical_damage = false # the player's profile: never slowed or retired by damage, a rally stage too
	elif settings.damage_mode == "full":
		mechanical_damage = true
	rc = RaceControl.new(self) if settings.race_control and not settings.demo and not settings.qualifying else null
	if settings.mode == "rally":
		stage = Rally.Stage.new(self)
	elif settings.mode == "time_trial":
		tt = TimeTrial.new(self)
	if settings.drift_score:
		drift = DriftScore.new()
		drift.tiers = Array(settings.drift_tiers)
	order = cars.duplicate()
	for i in cars.size():
		cars[i]._order_idx = i
	for c in cars:
		var cs := c.class_model.spec
		_contact_r2 = maxf(_contact_r2, cs.length * cs.length + cs.width * cs.width) # (2 half-diagonals)²

## The plans a bot that gambles picks from: the best four, with the best plan of another shape (stop count
## and fuel mixes) in the last place when it is close, so at a fuel race some of the field runs flat out
## and stops more while the rest save.
func _wild_pool(options: Array) -> Array:
	var pool := options.slice(0, 4)
	if pool.size() < 2:
		return pool
	var shape := func(o: Dictionary) -> String:
		var k := str(o.stops)
		for st in o.stints:
			k += st.get("mix", "normal")
		return k
	var first: String = shape.call(options[0])
	for o in pool:
		if shape.call(o) != first:
			return pool
	for o in options.slice(4):
		if o.time > options[0].time * 1.03:
			break
		if shape.call(o) != first:
			pool[-1] = o
			break
	return pool

func _est_settings() -> Dictionary:
	return {"fuel_mult": s.fuel_mult, "weather": s.weather, "wear_mult": s.wear_mult, "crew": s.crew,
		"parallel": s.parallel, "refuel": s.refuel}

var race_time: float:
	get: return clock - green_at

## Local time of day in hours (0–24): the clock starts at start_hour and runs in real time.
var time_of_day: float:
	get: return fposmod(start_hour + maxf(0.0, race_time) / 3600.0, 24.0)

## Seconds left in a timed race (-1 for a race over laps).
var time_left: float:
	get: return maxf(0.0, duration - maxf(0.0, race_time)) if timed else -1.0

func log_event(text: String, kind := "info") -> void:
	event_seq += 1
	events.append({"id": event_seq, "t": clock, "text": text, "kind": kind})
	if events.size() > 60:
		events.pop_front()

func plan_opts(extra := {}) -> Dictionary:
	var o := {
		"track": track, "laps": R, "wet": weather.wet, "wear_mult": s.wear_mult, "fuel_mult": s.fuel_mult,
		"rules": rules, "crew": s.crew, "parallel": s.parallel,
	}
	o.merge(extra, true)
	return o

## Tyre for a qualifying run: the softest slick, or the wets when the track is soaked.
func quali_compound() -> String:
	return "W" if weather.wet > 0.4 else "S"

## key: the CarCatalog car it drives ("" or the race's own car_key: the race's car_model and phys).
func make_car(id: int, name: String, color: Color, number: int, is_player: bool, key := "") -> RaceCar:
	var c := RaceCar.new()
	c.id = id
	c.name = name
	c.color = color
	c.number = number
	c.is_player = is_player
	c.control = "free" if is_player else "rail"
	c.setup = CarSetup.stock()
	var kit := _class_kit(key if key != "" else car_key)
	c.car_key = key if _class_kits.has(key) else car_key
	c.class_model = kit.model
	c.class_phys = kit.phys
	c.prof = kit.prof
	c.brake_k = kit.brake_k
	c.brake_aero = kit.brake_aero
	c.model = kit.model
	c.physics = kit.phys
	c.plan_wet = weather.wet
	c.rpm = c.class_model.spec.idle_rpm
	return c

## The race's kit for a car class (a CarCatalog key): the race's own car for its car_key, else the class's
## CarModel (shared across races, see _class_models), its Physics, speed profile and rail braking, built once.
func _class_kit(key: String) -> Dictionary:
	if not _class_kits.has(key):
		if not CarCatalog.is_key(key):
			return _class_kits[car_key]
		if not _class_models.has(key):
			_class_models[key] = CarCatalog.model(key)
		var cm: CarModel = _class_models[key]
		var cs: CarSpec = cm.spec
		var bk := 1.0
		var ba := 0.0
		if cs.resource_name != "":
			bk = cs.grip_k / 1.4
			ba = bk * 0.5 * 1.225 * maxf(0.0, -cs.lift_a) / cm.mass_with_fuel(cs.tank * 0.5)
		var pr := track.profile_for(cm)
		if _loose:
			pr = track.loose_profile(pr)
		_class_kits[key] = {"model": cm, "phys": Physics.new(cm), "prof": pr, "brake_k": bk, "brake_aero": ba}
	return _class_kits[key]

const START_FUEL_LAPS := 0.2 ## extra fuel a standing start burns, in laps of the car's mix

func apply_plan(car: RaceCar, p: Dictionary) -> void:
	car.plan = []
	for st in p.stints:
		car.plan.append({"c": st.c, "laps": st.laps, "mix": st.get("mix", "normal")})
	car.stint_idx = 0
	set_mix(car, stint_mix(car))
	car.mix_set = false
	var c0: String = p.stints[0].c
	car.tyre = {"c": c0, "wear": 1.0, "temp": 0.6}
	if s.dynamic_running:
		car.tyre.q = _tyre_quality()
	car.used_mask = Tyres.compound_bit(c0)
	car.history = [c0]
	var f: float = p.stints[0].get("fuel", 0.0)
	car.fuel = minf(spec.tank, f if f else Strategy.fuel_need(R, fpl))
	if s.dynamic_running and not s.qualifying:
		# the plan's fuel is for flying laps; the standing start costs a car about a fifth of a lap more, which
		# would eat a stint's margin (at Indianapolis a car out of the tow then can't make six laps on the save mix).
		# Only with dynamic running: without it the race keeps the JS reference's loads (tests/test_race.gd).
		car.fuel = minf(spec.tank, car.fuel + START_FUEL_LAPS * fpl * car.mix_fuel)
	if timed and not rules.refuel:
		# R is an estimate and the leader finishes the lap the clock runs out on, so a timed race can run a lap
		# or two longer than planned; without refuelling, fuel short then is a retirement for the whole field
		car.fuel = minf(spec.tank, car.fuel + fpl * (1.0 + ceilf(R * 0.04)))

## Wear multiplier of one set of tyres: no two sets last exactly as long.
func _tyre_quality() -> float:
	return 0.92 + 0.16 * rng.next()

## Puts a car on a set-up (CarSetup notches): its own CarModel and Physics, shared with any other car of its
## class on the same set-up. The stock set-up is the class's own model (the race's car_model and phys).
func fit_setup(car: RaceCar, setup: Dictionary) -> void:
	car.setup = CarSetup.clean(setup)
	var key := _setup_key(car.setup)
	var own := car.car_key == "" or car.car_key == car_key
	if not own:
		key = car.car_key + ":" + key
		if not _setup_cars.has(key) and _setup_key(car.setup) == _setup_key(CarSetup.stock()):
			_setup_cars[key] = [car.class_model, car.class_phys]
	if not _setup_cars.has(key):
		var cm := CarModel.new(CarSetup.apply(spec if own else car.class_model.spec, car.setup))
		_setup_cars[key] = [cm, Physics.new(cm)]
	car.model = _setup_cars[key][0]
	car.physics = _setup_cars[key][1]

static func _setup_key(setup: Dictionary) -> String:
	var k := ""
	for name in CarSetup.SETTINGS:
		k += str(setup.get(name, 0)) + ","
	return k

## The grip a car's tyres give it: the compound in the conditions, and in the wet how good the driver is in it.
## The road's own surface (a gravel stage) is not in it: the physics meets it under each wheel (surface_at).
func grip(car: RaceCar) -> float:
	var g := tyres.tyre_grip(car.tyre, weather.wet) * (1.0 + (car.wet_skill - 1.0) * minf(1.0, weather.wet * 2.0))
	if weather.snow > 0.1:
		g *= (1.0 - weather.snow * 0.42)
	if weather.hail > 0.1:
		g *= (1.0 - weather.hail * 0.36)
	if weather.fog > 0.1:
		g *= 0.94
	return g * grip_mul

## The grip a driver judges the road by (speeds, braking points, how hard the tyres work): the tyres' grip
## and, on a loose stage, the road's surface (Rally.SURFACE_GRIP, = Physics.SURF_GRIP of road_surf).
func plan_grip(car: RaceCar) -> float:
	var g := grip(car)
	if s.surface != "tarmac":
		g *= Rally.SURFACE_GRIP.get(s.surface, 1.0)
	return g

## The CarCatalog car opponent i drives: its RaceSettings.field_classes entry, else the race's own.
func field_class(i: int) -> String:
	if i >= 0 and i < s.field_classes.size() and CarCatalog.is_key(String(s.field_classes[i])):
		return String(s.field_classes[i])
	return car_key

## How many opponents before i drive the same car as opponent i (each class's paints are dealt in turn).
func _class_count(i: int) -> int:
	var k := field_class(i)
	var n := 0
	for j in i:
		if field_class(j) == k:
			n += 1
	return n

const DRIVER_PACE_CENTER := 0.6
const DRIVER_PACE_WEIGHT := 0.9
const DRIVER_QUALI_WEIGHT := 0.25

## Deterministic qualifying score for a Drivers.ROSTER entry under a DifficultyProfile.race_params() row
## (matches build_field() with zero RNG noise).
static func expected_quali_score(who: Dictionary, diff: Dictionary, skill_boost := 0.0) -> float:
	var spread := float(diff.get("spread", 0.0))
	var skill := float(diff.get("skill", 0.0)) + (float(who.get("pace", 0.0)) - DRIVER_PACE_CENTER) * spread * DRIVER_PACE_WEIGHT + skill_boost
	return skill + float(who.get("quali", 0.0)) * spread * DRIVER_QUALI_WEIGHT

func build_field(player_plan) -> void:
	mixed = false
	for i in s.opponents:
		if field_class(i) != car_key:
			mixed = true
	var diff: Dictionary = DifficultyProfile.race_params(s.difficulty, s.difficulty_shift)
	diff_params = diff
	# a rally stage, time trial or arcade no-pit race has no pit strategy: everyone gets the one-stint fallback
	var use_strategy := s.mode == "race" and s.pits_enabled
	var options: Array = strategy.plan(plan_opts({"diverse": true})) if use_strategy else []
	var wild := _wild_pool(options)
	var single_c := "W" if weather.wet > 0.4 else ("S" if not s.pits_enabled else "M")
	var fallback := {"stops": 0, "stints": [{"c": single_c, "laps": R, "fuel": minf(spec.tank, Strategy.fuel_need(R, fpl))}]}
	var bots: Array[RaceCar] = []
	for i in s.opponents:
		var who: Dictionary = Drivers.ROSTER[i] if s.real_drivers else {}
		var car: RaceCar
		var ck := field_class(i)
		if who:
			car = make_car(i + 1, who.name, Color(who.color), who.number, false, ck)
			# the driver's own pace against the field, around the difficulty's level, and a little form on the day
			car.skill = diff.skill + (who.pace - DRIVER_PACE_CENTER) * diff.spread * DRIVER_PACE_WEIGHT + (rng.next() - 0.5) * diff.spread * 0.3
			car.skill += s.skill_boost
		else:
			car = make_car(i + 1, BOTS[i][0], Color(BOTS[i][1]), BOT_NUMBERS[i], false, ck)
			car.skill = diff.skill + (rng.next() - 0.6) * diff.spread
			car.skill += s.skill_boost
		# the field wears the driven car's factory paints (CarCatalog.PALETTES), the player's own left out; no rng drawn
		car.color = CarCatalog.field_color(car_key, i, s.player_color) if car.car_key == car_key else \
			CarCatalog.field_color(car.car_key, _class_count(i), s.player_color, CarCatalog.index_of(car.car_key) * 3)
		if s.quali_grid.has("skills") and s.quali_grid.skills.has(str(car.id)):
			car.skill = float(s.quali_grid.skills[str(car.id)]) # the field races as it qualified
		car.stripes = rng.next() < 0.3
		if who:
			car.agg = who.wear
			car.mistake_rate = diff.mistakes * who.errors
			car.wet_skill = who.wet
			fit_setup(car, who.setup)
		else:
			car.agg = 0.9 + rng.next() * 0.2
			car.mistake_rate = diff.mistakes
		if s.dynamic_running and rng.next() < 0.3:
			car.pit_bias = 1
		if brain:
			brain.add_bot(car, diff.spread)
		car.wet_threshold = who.wets if who else 0.36 + rng.next() * 0.14
		var pick: Dictionary = options[0] if options.size() else fallback
		if options.size() > 1:
			var pool := options.filter(func(o): return o.time < options[0].time * 1.012)
			if rng.next() < 0.2:
				pick = wild[int(floorf(rng.next() * wild.size()))]
			else:
				pick = pool[int(floorf(pow(rng.next(), 1.5) * pool.size()))]
		apply_plan(car, pick)
		car.strategy_label = Strategy.label(pick)
		if who:
			car.quali = car.skill + who.quali * diff.spread * DRIVER_QUALI_WEIGHT + (rng.next() - 0.5) * 0.012
		else:
			car.quali = car.skill + (rng.next() - 0.5) * 0.02
		if s.quali_grid.has("quali") and s.quali_grid.quali.has(str(car.id)):
			car.quali = float(s.quali_grid.quali[str(car.id)])
		bots.append(car)
	_stable_sort(bots, func(a: RaceCar, b: RaceCar) -> bool: return b.quali < a.quali)

	var pl := make_car(0, s.player_name, s.player_color, s.player_number, true)
	pl.stripes = s.stripes
	pl.finish = s.finish
	pl.skill = 0.97 # used only while on autopilot
	fit_setup(pl, s.car_setup)
	var solo_mode := s.mode != "race"
	var no_plan := solo_mode or not s.pits_enabled
	var pp: Dictionary = player_plan if player_plan and not no_plan else (options[0] if options.size() else fallback)
	if s.qualifying:
		quali_fuel = minf(spec.tank, Strategy.fuel_need(R, fpl))
		pp = {"stops": 0, "stints": [{"c": quali_compound(), "laps": R, "fuel": quali_fuel}]}
	elif (not player_plan or no_plan) and not pp.get("stints", []).is_empty():
		pp = pp.duplicate(true)
		pp.stints[0].c = s.starting_tyre
	apply_plan(pl, pp)
	pl.strategy_label = Strategy.label(pp)
	player = pl

	var field: Array[RaceCar] = bots.duplicate()
	if s.qualifying:
		# the player runs alone; the rest of the field only sets times on the sheet
		quali_bots = bots
		field = [pl]
	elif s.quali_grid.has("order"):
		field = _qualified_field(bots, pl)
	else:
		var slot: int
		var n := bots.size() + 1
		if s.grid == "pole":
			slot = 0
		elif s.grid == "back":
			slot = n - 1
		elif s.grid == "middle":
			slot = n / 2
		elif s.grid.begins_with("p") and s.grid.substr(1).is_valid_int():
			slot = clampi(s.grid.substr(1).to_int() - 1, 0, n - 1) # a set slot: "p3" starts third (campaign stages)
		else:
			slot = int(floorf(rng.next() * n))
		field.insert(slot, pl)

	var tr := track
	var s0 := s.stage_from if s.sprint else 0.0 # a sprint grids behind its start line A, not the track's line
	for k in field.size():
		var car := field[k]
		car.grid = k + 1
		car.box = k
		car.s = s0 - (9.0 + k * 6.5)
		car.d = (-1.0 if k % 2 == 0 else 1.0) * tr.half * 0.36
		var p := tr.pos(car.s, car.d)
		car.x = p[0]
		car.y = p[1]
		car.heading = tr.heading(car.s)
		car.reaction = 0.18 + rng.next() * 0.35 + (1.0 - car.skill) * 2.0
		car.pace = 1.0
		cars.append(car)
	if s.finish_distance > 0.0:
		_drag_grid()
	if s.qualifying:
		var times := Qualifying.lap_times(self, bots.map(func(b: RaceCar) -> float: return b.quali))
		for i in bots.size():
			quali_times[bots[i].id] = times[i]
		log_event("Qualifying — out lap, then %d timed lap%s" % [R - 1, "s" if R > 2 else ""], "info")
	else:
		log_event("Grid set — you start P%d of %d" % [pl.grid, field.size()])

## The grid a championship round's qualifying produced: order is car ids, fastest first. A car missing
## from it (the player when no time was set) starts behind the rest.
func _qualified_field(bots: Array[RaceCar], pl: RaceCar) -> Array[RaceCar]:
	var by_id := {pl.id: pl}
	for b in bots:
		by_id[b.id] = b
	var field: Array[RaceCar] = []
	for id in s.quali_grid.order:
		var car: RaceCar = by_id.get(int(id))
		if car and not field.has(car):
			field.append(car)
	for b in bots:
		if not field.has(b):
			field.append(b)
	if not field.has(pl):
		field.append(pl)
	return field

## Array.sort that keeps equal elements in order (JS sort is stable, sort_custom isn't).
static func _stable_sort(arr: Array, before: Callable) -> void:
	var idx := {}
	for i in arr.size():
		idx[arr[i]] = i
	arr.sort_custom(func(a, b): return before.call(a, b) or (not before.call(b, a) and idx[a] < idx[b]))

# ---------------- main step ----------------
func step(dt: float, input: PlayerInput) -> void:
	clock += dt
	if phase == "countdown" and clock >= lights_out_at:
		phase = "racing"
		green_at = clock
		log_event("Lights out — go go go!", "good")
	if phase == "racing":
		var before := weather.rain
		weather.update(dt, race_time)
		if before <= 0.05 and weather.rain > 0.05:
			log_event("Rain is falling!", "warn")
		if before > 0.05 and weather.rain <= 0.05:
			log_event("Rain has stopped — the track will dry", "info")

	_sort_ring(dt)
	if rc:
		rc.begin_tick()
	for car in cars:
		car.px = car.x
		car.py = car.y
		car.ph = car.heading
		car.ps = car.s
		car.has_prev = true
		if car.dnf:
			continue
		if external_player and car.is_player:
			track.project_into(car.x, car.y, car.s)
			car.s = track.proj_s
			car.d = track.proj_d
			if not _ring_stale and absf(track.rel(car.s - _ring_s[car.ring_i])) > _ring_slack:
				_ring_stale = true
			continue
		var prev_p := track.rel(car.s)
		if not car.is_player:
			bot_control(car, dt)
		update_mix(car)
		if car.control == "free":
			if car.is_player:
				if s.auto_rejoin:
					player_rejoin(car, dt)
				var ab := brake_assist(car) if aid_brake else 0.0
				car.brake = input.brake
				step_free(car, dt, input.throttle * (1.0 - ab), maxf(input.brake, ab), input.steer, input)
			else:
				var c := bot_input(car, dt)
				step_free(car, dt, c.throttle, c.brake, c.steer, null)
		else:
			step_rail(car, dt)
		after_move(car, prev_p)
		if not _ring_stale and absf(track.rel(car.s - _ring_s[car.ring_i])) > _ring_slack:
			_ring_stale = true
	if s.collisions:
		collide()
	update_order()
	if phase == "racing" and (s.knockout or s.finish_distance > 0.0 or s.sprint or drift):
		_mission_rules(dt)
	if rc:
		rc.step(dt)
		rc.end_tick()
	if stage:
		stage.tick(dt, input)
	elif tt:
		tt.tick()
	if brain:
		brain.observe()
	rubber_band(dt)

	if winner and phase == "racing":
		var any_waiting := false
		for c in cars:
			if not c.finished and not c.dnf:
				any_waiting = true
				break
		var cap := maxf(240.0, cal.T0 * 1.6)
		if not any_waiting or race_time - winner.finish_time > cap:
			if any_waiting:
				for c in cars:
					if not c.finished and not c.dnf:
						finish(c, true)
			phase = "finished"
			if brain:
				brain.commit(true)
	elif phase == "racing" and not winner and not _anyone_running():
		# every car is out before anyone took the flag: nobody is left to finish, so the race is over
		phase = "finished"
		if brain:
			brain.commit(true)

## Sorts _ring by where the cars are along the lap and recounts the stranded cars, once a tick.
func _sort_ring(dt: float) -> void:
	var n := cars.size()
	if _ring.size() != n:
		_ring.assign(cars)
		_ring_s.resize(n)
	var tr := track
	for i in n:
		_ring_s[i] = tr.wrap_s(_ring[i].s)
	for i in range(1, n):
		var c: RaceCar = _ring[i]
		var cs := _ring_s[i]
		var j := i - 1
		while j >= 0 and _ring_s[j] > cs:
			_ring[j + 1] = _ring[j]
			_ring_s[j + 1] = _ring_s[j]
			j -= 1
		_ring[j + 1] = c
		_ring_s[j + 1] = cs
	for i in n:
		_ring[i].ring_i = i
	_ring_slack = RING_V_MAX * dt + 0.25
	_ring_stale = false
	any_stranded = false
	for c in cars:
		if c.stranded:
			any_stranded = true
			break

## The cars that can be from back m behind to fwd m ahead of car along the lap this tick, in no particular
## order (more than that, never fewer: the callers still test each one), or the whole field while the ring
## is stale. Reuses one array: read it before the next call.
func _near_cars(car: RaceCar, back: float, fwd: float) -> Array[RaceCar]:
	var near := _near
	near.clear()
	if _ring_stale:
		near.append_array(cars)
		return near
	var n := _ring.size()
	var i0 := car.ring_i
	var s0 := _ring_s[i0]
	var L := track.L
	var m := 2.0 * _ring_slack
	fwd += m
	back += m
	var j := i0
	var taken := 0
	for k in n - 1:
		j += 1
		if j == n:
			j = 0
		var g := _ring_s[j] - s0
		if g < 0.0:
			g += L
		if g > fwd:
			break
		near.append(_ring[j])
		taken += 1
	j = i0
	for k in n - 1 - taken:
		j -= 1
		if j < 0:
			j = n - 1
		var g := s0 - _ring_s[j]
		if g < 0.0:
			g += L
		if g > back:
			break
		near.append(_ring[j])
	return near

func _anyone_running() -> bool:
	for c in cars:
		if not c.dnf and not c.finished:
			return true
	return false

## Share of the race still to run: 1 at the start, 0 once the chequered flag is out.
func remaining_fraction() -> float:
	if winner or phase == "finished":
		return 0.0
	if phase != "racing":
		return 1.0
	if timed:
		return time_left / duration if duration > 0.0 else 0.0
	var lead := 0.0
	for c in cars:
		if not c.dnf:
			lead = maxf(lead, sprint_run(c) if s.sprint else c.lap * track.L + c.s)
	if s.sprint:
		return clampf(1.0 - lead / sprint_length(), 0.0, 1.0)
	return clampf(1.0 - lead / (R * track.L), 0.0, 1.0) if R > 0 else 0.0

## Ends the race at once by projecting every running car to the flag from its recent pace and
## its remaining planned stops, instead of simulating the laps (used once the player is out).
func approximate_finish() -> void:
	if phase == "finished":
		return
	if not is_finite(green_at):
		# called off before the lights went out (the player retired on the grid): the field starts now, so the
		# projected times are measured from here instead of from a green light that never came (INF - INF)
		green_at = clock
		phase = "racing"
	projected = true
	var runs := {} # car -> {t0, lt, p0, stops: [[lap, cost, compound]]}
	var paces := []
	for c in cars:
		if not c.dnf and not c.finished:
			runs[c] = _projection(c)
			if runs[c].n:
				paces.append(runs[c].lt)
	# a few laps say little about a car's real pace: pull thin samples towards the field's
	paces.sort()
	var field: float = paces[paces.size() >> 1] if paces.size() else cal.T0 * 1.05
	for c in runs:
		var r: Dictionary = runs[c]
		r.lt = field + (r.lt - field) * r.n / (r.n + 3.0)
	if s.knockout:
		for c in cars:
			if c.dnf:
				_mark_out(c) # retired before the projection (the player, usually): out at that moment, before any projected knock-out
		var cur_leader_lap := 0
		for c in runs:
			cur_leader_lap = maxi(cur_leader_lap, c.lap)
		for target_lap in range(cur_leader_lap + 1, R):
			if runs.size() <= 2:
				break
			var slowest_c: RaceCar = null
			var slowest_t := -INF
			for c in runs:
				var t := _projected_time(runs[c], target_lap)
				if t > slowest_t:
					slowest_t = t
					slowest_c = c
			if slowest_c != null and runs.size() > 2:
				slowest_c.dnf = true
				slowest_c.dnf_reason = "Knocked out on lap %d" % target_lap
				slowest_c.recovered = true
				slowest_c.vx = 0.0
				slowest_c.vy = 0.0
				slowest_c.v = 0.0
				knocked_out.append({"car": slowest_c, "lap": target_lap, "t": slowest_t})
				_mark_out(slowest_c)
				runs.erase(slowest_c)
	if not runs.is_empty() and not winner:
		# the winner: first to complete R laps, or in a timed race the leader's first crossing after time
		var best_t := INF
		var best_n := -1
		for c in runs:
			var n: int = R if not timed else c.lap + 1
			if timed:
				while _projected_time(runs[c], n) < duration:
					n += 1
			var t := _projected_time(runs[c], maxi(n, c.lap + 1))
			if (timed and (n > best_n or (n == best_n and t < best_t))) or (not timed and t < best_t):
				best_t = t
				best_n = n
				winner = c
		winner.lap = best_n
	var tw: float = winner.finish_time if winner and winner.finish_time != null else race_time
	if winner and runs.has(winner):
		tw = _projected_time(runs[winner], winner.lap)
		if timed:
			R = winner.lap
	var cap := maxf(240.0, cal.T0 * 1.6)
	var arrivals := []
	for c in runs:
		var n: int = c.lap if c == winner else c.lap + 1
		while _projected_time(runs[c], n) < tw:
			n += 1
		var t := _projected_time(runs[c], n)
		var running := t - tw > cap
		if running:
			t = tw + cap
			n -= 1 # still out on track when the marshals call it
		arrivals.append({"car": c, "lap": n, "t": t, "running": running})
	arrivals.sort_custom(func(a, b): return a.t < b.t)
	for a in arrivals:
		var c: RaceCar = a.car
		for st in runs[c].stops:
			if st[0] < a.lap:
				c.stops += 1
				c.used_mask |= Tyres.compound_bit(st[2])
				c.history.append(st[2])
		if a.running:
			var r: Dictionary = runs[c]
			var p: float = r.p0 + (a.t - r.t0 - _stop_time(r, a.lap)) / r.lt * track.L
			c.lap = maxi(c.lap, floori(p / track.L))
			c.s = clampf(p - c.lap * track.L, 0.0, track.L - 0.01)
		else:
			c.lap = a.lap
			c.s = 0.0
		c.mode = "race"
		c.pit = null
		clock = green_at + a.t
		finish(c, a.running)
	update_order()
	phase = "finished"
	if brain:
		brain.commit(true)

## A running car's recent pace and the stops its plan still has in it.
func _projection(c: RaceCar) -> Dictionary:
	# the median of the last few laps (never the standing start) ignores pit and safety-car laps
	var recent: Array = c.lap_times.slice(maxi(1, c.lap_times.size() - 5))
	recent.sort()
	var lt: float = recent[recent.size() >> 1] if recent.size() else 0.0
	var stops := []
	var start := c.stint_start_lap
	var idx := c.stint_idx
	if c.mode == "pit" and c.pit and (c.pit.phase == "in" or c.pit.phase == "service"):
		# a stop already under way costs what is left of it
		var cost: float = c.pit.left if c.pit.phase == "service" else cal.pit_drive_loss + (c.service.time if c.service else 0.0)
		var nxt: Dictionary = c.service if c.service else {"c": c.tyre.c}
		stops.append([c.lap, cost, nxt.c if nxt.c else c.tyre.c])
		idx += 1
		start = c.lap
	while idx + 1 < c.plan.size():
		start = maxi(start + int(c.plan[idx].laps), c.lap + 1)
		var nxt: Dictionary = c.plan[idx + 1]
		var litres := minf(spec.tank, Strategy.fuel_need(int(nxt.laps), car_fpl(c) * Strategy.mix_fuel(cal, nxt.get("mix", "normal")))) if rules.refuel else 0.0
		var cost: float = cal.pit_drive_loss + Strategy.service_time(s.crew, s.parallel, true, litres)
		if stops.is_empty() and rc:
			cost += rc.repair_time(c)
		stops.append([start, cost, nxt.c])
		idx += 1
	return {"t0": race_time, "lt": lt, "n": recent.size(), "p0": c.lap * track.L + c.s, "stops": stops}

## Race time at which a projected car crosses the line to complete lap n.
func _projected_time(r: Dictionary, n: int) -> float:
	return r.t0 + (n * track.L - r.p0) / track.L * r.lt + _stop_time(r, n)

func _stop_time(r: Dictionary, n: int) -> float:
	var t := 0.0
	for st in r.stops:
		if st[0] < n:
			t += st[1]
	return t

func move_s(car: RaceCar, ds: float) -> void:
	var L := track.L
	car.s += ds
	if car.s >= L:
		car.s -= L
		car.lap += 1
		on_line(car)
	elif car.s < 0.0 and car.lap > 0:
		car.s += L
		car.lap -= 1
		car.invalid_lap = true

func on_line(car: RaceCar) -> void:
	if phase == "countdown" or s.sprint:
		return # (a sprint counts no laps: it finishes at its line B, _mission_rules)
	var rt := race_time
	var lt := rt - car.lap_start
	car.lap_start = rt
	car.last_lap = lt
	car.lap_times.append(lt)
	if not car.invalid_lap and not (s.qualifying and car.lap <= 1): # the out lap is only a warm-up
		if car.best_lap == null or lt < car.best_lap:
			car.best_lap = lt
		if not fastest or lt < fastest.t:
			fastest = {"t": lt, "car": car}
			if car.lap > 1:
				log_event("Fastest lap: %s %s" % [car.name, fmt_time(lt)], "purple")
	car.invalid_lap = false
	car.pace = 1.0 + (rng.next() - 0.5) * 0.008
	car.mistake_p = rng.next() * track.L if rng.next() < car.mistake_rate else null
	if brain:
		brain.lap(car)
	if rc:
		rc.on_line(car)
	if car.finished:
		return
	if timed and not winner and car == order[0]:
		# re-estimate the race distance from the leader's recent pace
		var recent := car.lap_times.slice(-3)
		var avg := 0.0
		for x in recent:
			avg += x
		avg /= recent.size()
		var left := duration - rt
		R = car.lap if left <= 0.0 else car.lap + maxi(1, ceili(left / avg))
		if left <= 0.0:
			log_event("🏁 Time is up — the leader takes the chequered flag", "good")
	var done := (car == order[0] and rt >= duration) if timed else car.lap >= R
	if s.finish_distance > 0.0:
		done = false # a drag race ends at its distance (_mission_rules), not at the line
	elif s.knockout and not done and not winner and car == order[0]:
		_knock_out(car.lap)
	if rc and rc.flag == "red":
		done = false # nobody takes the flag in the pit lane: the race resumes first
	if not winner and done:
		winner = car
		finish(car)
	elif winner:
		finish(car)

func finish(car: RaceCar, still_running := false) -> void:
	car.finished = true
	car.finish_lap = car.lap
	finish_count += 1
	car.finish_order = finish_count
	car.finish_time = null if still_running else race_time
	car.running = still_running
	if rules.mandatory_stop and car.stops == 0:
		car.penalties.append(["No mandatory pit stop", penalty_time])
	if rules.two_compounds and not (car.used_mask & Tyres.compound_bit("W")):
		var dry := 0
		for c in ["S", "M", "H"]:
			if car.used_mask & Tyres.compound_bit(c):
				dry += 1
		if dry < 2:
			car.penalties.append(["Used only one tyre compound", penalty_time])
	if car.is_player and not still_running and rc != null:
		rc.settle_player_finish()
	car.penalty = 0.0
	for p in car.penalties:
		car.penalty += p[1]
	if not still_running:
		if car == winner:
			log_event("🏁 You win the race!" if car.is_player else "🏁 %s wins the race!" % car.name, "good")
		if car.is_player:
			log_event("🏁 You finished P%d" % car.pos, "good")
	# the cool-down lap is driven on rails
	if car.control == "free":
		to_rail(car)
		car.v = maxf(car.v, sqrt(car.vx * car.vx + car.vy * car.vy))

func after_move(car: RaceCar, prev_p: float) -> void:
	var tr := track
	var cfg := tr.cfg
	var p := tr.rel(car.s)
	# "crossed x this tick": prev_p < x and p >= x and p - prev_p < 60 (inlined, runs per car per tick)
	if phase == "racing" and car.mode == "race" and not car.finished:
		var x := cfg.pit_entry - 280.0
		if prev_p < x and p >= x and p - prev_p < 60.0:
			decide(car)
		x = cfg.pit_entry
		if s.pits_enabled and (car.pit_request or (rc and rc.flag == "red")) and prev_p < x and p >= x and p - prev_p < 60.0:
			enter_pit(car)
	if car.mode == "pit" and car.pit.phase == "out" and p >= cfg.pit_exit and p - cfg.pit_exit < 60.0:
		exit_pit(car)
	if s.qualifying and car.lap >= 1 and car.mode == "race" and absf(car.d) > tr.half + 1.0:
		car.invalid_lap = true # a timed lap with the car off the tarmac does not count (the out lap is free; the line clears the flag)
	if car.mistake_p != null and absf(tr.wrap_s(car.s) - car.mistake_p) < 3.0:
		car.mistake_p = null
		bot_mistake(car, 1.3)
	if phase == "racing":
		var prog := car.lap * tr.L + car.s
		var k := int(floorf(prog / cp_step))
		if k > car.cp_idx and k >= 0:
			car.cp_idx = k
			if not cp.has(k):
				cp[k] = race_time
			car.gap = race_time - cp[k]
	if car.fuel <= 0.0 and not car.out_of_fuel and not car.finished:
		car.out_of_fuel = true
		log_event("%s has run out of fuel!" % car.name, "bad")
	if car.out_of_fuel and car.v < 0.2 and sqrt(car.vx * car.vx + car.vy * car.vy) < 0.2 and car.mode != "pit" and not car.finished:
		car.dnf = true
		car.dnf_reason = "Out of fuel"
		log_event("%s retires — out of fuel" % car.name, "bad")

# ---------------- strategy decisions ----------------
## Litres a lap costs this car on the normal mix: what it has really burned lately, else the calibrated figure.
func car_fpl(car: RaceCar) -> float:
	return car.fuel_lap if s.dynamic_running and car.fuel_lap > 0.0 else fpl

## The fuel mix the car's plan has for the stint it is on.
func stint_mix(car: RaceCar) -> String:
	return car.plan[car.stint_idx].get("mix", "normal") if car.stint_idx < car.plan.size() else "normal"

## Burn fuel, keeping the normal-mix equivalent the strategist measures consumption by.
func burn_fuel(car: RaceCar, litres: float) -> void:
	car.fuel = maxf(0.0, car.fuel - litres)
	car.fuel_burn += litres / car.mix_fuel

## Laps (fractional) the car still has to drive before its next planned stop, or to the flag.
func laps_to_stop(car: RaceCar) -> float:
	var target := R
	if car.stint_idx < car.plan.size() - 1:
		target = car.stint_start_lap + int(car.plan[car.stint_idx].laps)
	return maxf(0.0, target - car.lap - car.s / track.L) # s runs from the line (negative on the grid)

## Litres in hand over what the car needs to reach its next stop (or the flag) on its planned mix:
## negative means it has to save.
func fuel_margin(car: RaceCar) -> float:
	var need := laps_to_stop(car) * car_fpl(car) * Strategy.mix_fuel(cal, stint_mix(car))
	return car.fuel - need - Strategy.RESERVE * 0.5

## Switch a car's fuel mix, caching its figures on the car.
func set_mix(car: RaceCar, mix: String) -> void:
	var mx: Dictionary = Strategy.MIXES[mix]
	car.mix = mix
	car.mix_power = mx.power
	car.mix_burn = mx.burn
	car.mix_fuel = Strategy.mix_fuel(cal, mix)

const MIX_EVERY := 0.25 ## s between a bot's fuel-mix decisions: its fuel margin moves by millilitres a tick
const MIX_BAND := 0.05 ## laps of fuel between a bot's switch to the save mix and its switch back off it

## The mix the car runs this tick: the player's own pick, else the plan's; bots (and the autopilot) manage it,
## a few times a second (staggered by car), and at once on a new lap or stint.
func update_mix(car: RaceCar) -> void:
	if car.is_player and not car.autopilot:
		if not car.mix_set and car.mix != stint_mix(car):
			set_mix(car, stint_mix(car))
			if phase == "racing":
				log_event("Strategist: fuel mix %s" % Strategy.MIXES[car.mix].name, "box")
		return
	var key := car.lap * 64 + car.stint_idx
	if clock < car.mix_next and key == car.mix_key:
		return
	car.mix_key = key
	car.mix_next = clock + MIX_EVERY * (1.0 + float(car.id % 8) / 8.0) if car.mix_next == 0.0 else clock + MIX_EVERY
	var mix := _bot_mix(car)
	if mix != car.mix:
		set_mix(car, mix)

## F: the player switches between save and normal; the pick holds until the next stop.
func player_cycle_mix() -> void:
	var p := player
	if not p or p.finished or p.dnf or not s.pits_enabled or s.fuel_mult <= 0.0:
		return
	if p.autopilot:
		log_event("Fuel mix: the co-driver manages it while it drives", "info")
		return
	set_mix(p, "normal" if p.mix == "save" else "save")
	p.mix_set = true
	log_event("Fuel mix: %s" % Strategy.MIXES[p.mix].name, "info")

## A bot's mix: its plan's, saving when it is short of its fuel target, and off a planned save to attack or
## defend when it has the fuel in hand to cover the extra burn to its stop.
func _bot_mix(car: RaceCar) -> String:
	var base := stint_mix(car)
	var margin := fuel_margin(car)
	var lap_fuel := car_fpl(car) * Strategy.mix_fuel(cal, base)
	# each switch away from saving wants MIX_BAND more in hand than the switch back: right at one threshold the
	# margin moves by millilitres a tick, and the mix would flick between the two at every decision
	if margin < (0.05 + (MIX_BAND if car.mix == "save" and base != "save" else 0.0)) * lap_fuel:
		return "save"
	if base == "save" and car.brain and (car.brain.mind == "attack" or car.brain.mind == "defend"):
		var extra := laps_to_stop(car) * car_fpl(car) * (1.0 - Strategy.mix_fuel(cal, "save"))
		if margin > extra + 0.2 + (0.0 if car.mix == "normal" else MIX_BAND * lap_fuel):
			return "normal"
	return base

## Nominal tread fraction a lap costs these tyres at this car's aggression.
func nominal_lap_wear(car: RaceCar, c: String) -> float:
	return track.L * tyres.wear_per_metre(c, weather.wet, s.wear_mult) * car.agg

## Measure what the last lap really cost in tread and fuel. Rises are believed quickly and falls slowly,
## so a few slow laps behind a safety car don't leave a car short of fuel or tyres.
func _observe_rates(car: RaceCar) -> void:
	var m = car.rate_mark
	if m != null and m.stops == car.stops and m.lap == car.lap - 1:
		var dw: float = m.wear - car.tyre.wear
		var df: float = car.fuel_burn - m.burn
		if dw > 0.0:
			car.obs_wear = dw if car.obs_wear <= 0.0 else lerpf(car.obs_wear, dw, 0.6 if dw > car.obs_wear else 0.3)
		if df > 0.0:
			var f := clampf(df, fpl * 0.7, fpl * 1.6)
			car.fuel_lap = f if car.fuel_lap <= 0.0 else lerpf(car.fuel_lap, f, 0.6 if f > car.fuel_lap else 0.3)
	car.rate_mark = {"lap": car.lap, "stops": car.stops, "wear": car.tyre.wear, "burn": car.fuel_burn}

## Laps a car in a timed race still has to drive after the one it is on, by the clock: R is only re-estimated
## as the leader crosses the line, after this lap's pit call, so on a long lap it can be a whole lap short
## (a 15-minute Nordschleife race estimated at 1 lap runs 2, and nobody stops for the fuel). The clock still
## running when the car reaches the line means at least one more lap.
func _timed_laps_after(car: RaceCar) -> int:
	var lap_t: float = car.last_lap if car.last_lap != null and car.last_lap > 0.0 else cal.T0 * 1.05
	var to_line := lap_t * (1.0 - track.wrap_s(car.s) / track.L)
	var left := time_left - to_line
	return ceili(left / lap_t) if left > 0.0 else 0

func decide(car: RaceCar) -> void:
	if s.qualifying or s.mode != "race" or not s.pits_enabled:
		return # nobody pits in a qualifying run, a rally stage, a time trial or a no-pit arcade race
	var dyn := s.dynamic_running
	if dyn:
		_observe_rates(car)
	var rem_after := R - (car.lap + 1)
	if timed and not winner:
		rem_after = maxi(rem_after, _timed_laps_after(car))
	if rem_after <= 0 or winner:
		return
	var wet := weather.wet
	var cur: String = car.tyre.c
	var nominal_wear := nominal_lap_wear(car, cur)
	var per_lap_wear := nominal_wear
	var lap_fuel := fpl * Strategy.mix_fuel(cal, stint_mix(car))
	var wear_ratio := 1.0
	var fuel_ratio := 1.0
	if dyn:
		# the stop calls follow what the car is really using, not the figures the plan started from
		if car.obs_wear > 0.0:
			wear_ratio = car.obs_wear / maxf(nominal_wear, 1e-9)
			per_lap_wear = car.obs_wear * 1.05
		else:
			# a fresh set not measured yet: the driver's wear so far still holds. Reading it as nominal (1.0) made a
			# tyre-gentle driver's out-lap look like a 10-20% drift, re-planned on nominal wear with an extra stop
			wear_ratio = car.plan_wear_ratio
			per_lap_wear = nominal_wear * wear_ratio
		if car.fuel_lap > 0.0:
			fuel_ratio = car.fuel_lap / fpl
			lap_fuel = car.fuel_lap * 1.03 * Strategy.mix_fuel(cal, stint_mix(car))
	var laps_in_stint := car.lap + 1 - car.stint_start_lap
	var wear_end: float = car.tyre.wear - per_lap_wear * 0.15
	var fuel_end := car.fuel - lap_fuel * 0.15
	var reason := ""

	var cur0 = car.plan[car.stint_idx] if car.stint_idx < car.plan.size() else null
	var planned_now: bool = cur0 != null and car.stint_idx < car.plan.size() - 1 and laps_in_stint >= cur0.laps
	var weather_shift := absf(wet - car.plan_wet) > 0.12 or (cur != "W" and wet > car.wet_threshold) or (cur == "W" and wet < 0.18)
	var tyre_trouble := not planned_now and wear_end - per_lap_wear < 0.02
	var fuel_trouble := not planned_now and fuel_end - lap_fuel < Strategy.RESERVE * 0.5
	# the car is using tyres or fuel noticeably faster or slower than its plan assumed
	var wear_drift := dyn and absf(wear_ratio / car.plan_wear_ratio - 1.0) > 0.1
	var fuel_drift := dyn and absf(fuel_ratio / car.plan_fuel_ratio - 1.0) > 0.08
	var drifted := wear_drift or fuel_drift
	if weather_shift or tyre_trouble or fuel_trouble or car.plan_stale or drifted:
		var next_before := player_next_stop_lap() if car.is_player else -1
		car.plan_stale = false
		car.plan_wet = wet
		var wear_up := wear_ratio > car.plan_wear_ratio
		var fuel_up := fuel_ratio > car.plan_fuel_ratio
		car.plan_wear_ratio = wear_ratio
		car.plan_fuel_ratio = fuel_ratio
		# a gentle driver's ratio is measured on this set only; another compound or set need not wear as kindly
		# (Prost: 0.86 on mediums, 0.91 on softs), and a plan that banked all of it ran its last stint down to the
		# 4% floor and stopped again a lap from the flag. Half the saving is planned on; a harsh ratio counts in full.
		var plan_wear := wear_ratio if wear_ratio >= 1.0 else lerpf(wear_ratio, 1.0, 0.5)
		var opts := strategy.plan(plan_opts({
			"laps": rem_after, "wet": wet, "agg": car.agg, "max_stops": 4,
			"wear_mult": s.wear_mult * plan_wear, "fuel_mult": s.fuel_mult * fuel_ratio,
			"current": {"c": cur, "wear": maxf(0.0, wear_end), "fuel": maxf(0.0, fuel_end), "mask": car.used_mask, "stops_done": car.stops},
		}))
		if opts.size():
			var best: Dictionary = opts[0]
			var first = best.stints[0] if best.stints.size() else null
			_replace_plan(car, best, laps_in_stint)
			if not (first and first.get("cont", false)):
				if weather_shift:
					reason = "Wets — it is raining" if best.stints[0].c == "W" else "Slicks — track drying"
				elif tyre_trouble:
					reason = "tyres are finished"
				elif fuel_trouble:
					reason = "fuel"
				else:
					reason = "new strategy"
			if car.is_player:
				car.service_edited = false
				var next_now := player_next_stop_lap()
				if drifted and not reason and next_now != next_before and next_now > 0:
					log_event("Strategist: %s than planned — stop moved to lap %d" % [
						"tyres wearing faster" if wear_drift and wear_up else ("tyres lasting longer" if wear_drift else
						("fuel use up" if fuel_up else "fuel use down")), next_now], "box")
	var st = car.plan[car.stint_idx] if car.stint_idx < car.plan.size() else null
	var last_stint: bool = car.stint_idx >= car.plan.size() - 1
	if not reason and st and not last_stint and laps_in_stint >= st.laps:
		reason = "planned stop"
		# some bots gamble on one more lap when tyres and tank can take it
		if dyn and car.pit_bias > 0 and laps_in_stint == st.laps and not car.is_player \
				and wear_end - 2.0 * per_lap_wear > 0.05 and fuel_end - 2.0 * lap_fuel > Strategy.RESERVE:
			reason = ""
	if not car.is_player or not car.service_edited:
		car.service = default_service(car)
	if car.is_player and not reason and not car.autopilot:
		var short := -fuel_margin(car)
		if short > 0.05:
			log_event("Strategist: %.1f L short of %s — save fuel, lift or tuck in behind a car" % [
				short, "the flag" if car.stint_idx >= car.plan.size() - 1 else "lap %d" % player_next_stop_lap()], "warn")
	if not reason:
		return
	if car.is_player:
		var sv: Dictionary = car.service
		var text := "Strategist: box this lap (%s) → %s%s" % [reason,
			tyres.compounds[sv.c].display_name if sv.c else "no tyres",
			", +%.1f L" % sv.litres if sv.litres > 0.05 else ""]
		if s.auto_strategist or car.autopilot:
			car.pit_request = true
			log_event(text, "box")
		else:
			log_event(text.replace("box this lap", "suggests boxing") + " — press P", "box")
	else:
		car.pit_request = true

## Splice a fresh plan from the planner onto the stints already driven.
func _replace_plan(car: RaceCar, best: Dictionary, laps_in_stint: int) -> void:
	var done := car.plan.slice(0, car.stint_idx)
	var first = best.stints[0] if best.stints.size() else null
	var rest := []
	if first and first.get("cont", false):
		done.append({"c": car.tyre.c, "laps": laps_in_stint + first.laps, "mix": first.get("mix", "normal")})
		rest = best.stints.slice(1)
	else:
		done.append({"c": car.tyre.c, "laps": laps_in_stint, "mix": stint_mix(car)})
		rest = best.stints
	for x in rest:
		done.append({"c": x.c, "laps": x.laps, "mix": x.get("mix", "normal")})
	car.plan = done

## Fuel and tyres for the car's next stop, from its plan.
func default_service(car: RaceCar) -> Dictionary:
	var rem_after := maxi(1, R - (car.lap + 1))
	if timed and not winner:
		rem_after = maxi(rem_after, _timed_laps_after(car))
	var next = car.plan[car.stint_idx + 1] if car.stint_idx + 1 < car.plan.size() else {"c": _weather_tyre(car), "laps": rem_after}
	var is_last := car.stint_idx + 1 >= car.plan.size() - 1
	var laps: int = rem_after if is_last else mini(next.laps, rem_after)
	var fuel_target := minf(spec.tank, Strategy.fuel_need(laps, car_fpl(car) * Strategy.mix_fuel(cal, next.get("mix", "normal"))))
	return make_service(car, next.c, fuel_target)

## Tyres for an unplanned stop: wets once the car's own rain call says so, slicks once the track has dried
## (the same thresholds as the strategist's weather_shift), else the compound it is on.
func _weather_tyre(car: RaceCar) -> String:
	var cur: String = car.tyre.c
	if cur != "W" and weather.wet > car.wet_threshold:
		return "W"
	if cur == "W" and weather.wet < 0.18:
		return "M"
	return cur

func make_service(car: RaceCar, c, fuel_target: float) -> Dictionary:
	var arrival := maxf(0.0, car.fuel - car_fpl(car) * car.mix_fuel * 0.1)
	var litres := clampf(fuel_target - arrival, 0.0, spec.tank - arrival) if rules.refuel else 0.0
	var sv := {"c": c, "fuel_target": fuel_target, "litres": litres, "time": Strategy.service_time(s.crew, s.parallel, c != null, litres)}
	if rc:
		sv.repair = rc.repair_time(car)
		sv.time += sv.repair
	return sv

func enter_pit(car: RaceCar) -> void:
	car.mode = "pit"
	# under a red flag the field queues at the end of the pit lane instead of stopping at the boxes
	var red := rc != null and rc.flag == "red"
	car.pit = {"phase": "red" if red else "in", "entered_at": race_time, "hold": 0.0, "wait": 0.0}
	car.pit_request = false
	if not car.service:
		car.service = default_service(car)
	if car.control == "free":
		to_rail(car)
	if car.is_player:
		log_event("Pit lane — red flag, queue at the pit exit" if red else "Pit lane — limiter on, the crew is ready", "box")

func start_service(car: RaceCar) -> void:
	car.v = 0.0
	car.s += track.rel(track.box_s(car.box) - car.s)
	var sv := make_service(car, car.service.c, car.service.fuel_target)
	car.service = sv
	car.pit.phase = "service"
	car.pit.left = sv.time
	car.pit.total = sv.time

func finish_service(car: RaceCar) -> void:
	var sv: Dictionary = car.service
	var old: String = car.tyre.c
	if sv.c:
		car.tyre = {"c": sv.c, "wear": 1.0, "temp": 0.3}
		if s.dynamic_running:
			car.tyre.q = _tyre_quality()
			car.obs_wear = 0.0
		car.used_mask |= Tyres.compound_bit(sv.c)
		car.history.append(sv.c)
	car.fuel = minf(spec.tank, car.fuel + sv.litres)
	car.out_of_fuel = false
	car.stops += 1
	var p := track.rel(car.s)
	car.stint_start_lap = car.lap + 1 if p < 0.0 else car.lap
	car.stint_idx += 1
	var planned = car.plan[car.stint_idx] if car.stint_idx < car.plan.size() else null
	if not planned or planned.c != car.tyre.c:
		car.plan = car.plan.slice(0, car.stint_idx)
		car.plan.append({"c": car.tyre.c, "laps": maxi(1, R - car.stint_start_lap), "mix": "normal"})
		car.plan_stale = true
	elif car.stint_idx >= car.plan.size() - 1 and R - car.stint_start_lap > planned.laps + 1:
		# long races are planned a few stints ahead: extend the plan once its horizon is reached
		car.plan_stale = true
	car.mix_set = false
	set_mix(car, stint_mix(car))
	var tyre_txt := "%s→%s" % [old, sv.c] if sv.c else "no tyres"
	var fuel_txt := ", +%.1f L" % sv.litres if sv.litres > 0.05 else ""
	if sv.get("repair", 0.0) > 0.0:
		rc.repaired(car)
		fuel_txt += ", repairs"
		car.plan_stale = true
	log_event("%s: %s%s — %.1f s" % ["Your stop" if car.is_player else car.name, tyre_txt, fuel_txt, sv.time], "box" if car.is_player else "pit")
	car.service = null
	car.service_edited = false
	car.pit.phase = "out"

func exit_pit(car: RaceCar) -> void:
	car.mode = "race"
	car.pit = null
	if car.is_player and not car.autopilot and not car.finished:
		to_free(car)
	car.service = default_service(car)

func to_rail(car: RaceCar) -> void:
	car.control = "rail"
	car.v = maxf(0.0, car.vx * cos(car.heading) + car.vy * sin(car.heading))
	car.d_kick = 0.0
	car.lat_v = 0.0
	car.err = null

func to_free(car: RaceCar) -> void:
	car.control = "free"
	car.vx = cos(car.heading) * car.v
	car.vy = sin(car.heading) * car.v
	car.yaw_rate = 0.0
	car.phys = null
	car.rev = false
	car.line_off = car.d - track.sample(track.RLD, car.s)

# ---------------- AI / rail driving ----------------
## Where a car home parks (stop_at): (s, d), pulled over past the line, the first home furthest on; two abreast
## (one each side) where the road takes them, else single file in the middle.
func park_spot(car: RaceCar) -> Vector2:
	var k := car.finish_order - 1
	var side := maxf(track.half_at(stop_at) - 1.3, 0.0)
	if 2.0 * side < spec.width + 0.6:
		return Vector2(stop_at - float(k) * PARK_GAP, 0.0)
	return Vector2(stop_at - float(k / 2) * PARK_GAP, side * (1.0 if k % 2 == 0 else -1.0))

func traffic(car: RaceCar, vT: float, rl: float, dt: float) -> TrafOut:
	var tr := track
	var lim := tr.half_at(car.s) - 1.0
	if pass_wall > 0.0: # (a lane too narrow for two: pass on its verge, this far inside the wall)
		lim = maxf(lim, minf(tr.reach(car.s, 1.0), tr.reach(car.s, -1.0)) - pass_wall)
	var ahead: RaceCar = null
	var ahead_gap := INF
	var drag := 1.0
	# nearest car up to 45 m ahead within 2 m sideways. Runs for every car every tick, so it looks only at
	# the cars near this one along the lap (_near_cars, which also covers side_room() and the overtake
	# check below), the cheap tests go first and track.rel() is inlined. A tie goes to the car earlier
	# in `cars`, as when every car was scanned in that order.
	var near := _near_cars(car, maxf(spec.length + 1.2, 8.0), 45.0)
	var cs := car.s
	var cd := car.d
	var L := tr.L
	var hL := L / 2
	for o in near:
		if o == car or not absf(o.d - cd) < 2.0 or o.dnf or o.finished:
			continue
		var g := fmod(fmod(o.s - cs + hL, L) + L, L) - hL
		if not (g > 0.0 and g < 45.0 and (g < ahead_gap or (g == ahead_gap and o._order_idx < ahead._order_idx))):
			continue
		if o.mode == "pit" and tr.pit_blend(o.s) > 0.4:
			continue
		ahead = o
		ahead_gap = g
	var side := side_room(car, near)
	if not ahead:
		var repassing := rc != null and rc.may_repass_player(car)
		if rc != null and (rc.no_pass(car) or rc.hold_behind_player(car)) and not repassing:
			car.overtake_t = 0.0
		if car.overtake_t > 0.0:
			car.overtake_t -= dt
			if repassing and player:
				var gp := tr.rel(player.s - car.s)
				if gp > -4.0 and gp < 20.0:
					car.overtake_t = maxf(car.overtake_t, 0.6)
		if s.draft:
			drag = tow_drag(car, 0.0, dt)
		var t := _traf_out
		t.vT = vT
		t.dT = car.overtake_d if car.overtake_t > 0.0 else rl
		t.drag = drag
		t.has_room = false
		t.room = Vector2(-INF, INF)
		t.urgent = false
		if rc and any_stranded:
			t = avoid_wrecks(car, t)
		return apply_side_room(car, t, side)
	var lat0 := ahead.d - car.d
	var ahead_v := sqrt(ahead.vx * ahead.vx + ahead.vy * ahead.vy) if ahead.control == "free" else ahead.v
	if s.draft:
		drag = tow_drag(car, wake_strength(ahead_gap, absf(lat0), ahead_v), dt)
	elif ahead_gap < 30.0 and absf(lat0) < 1.3:
		drag = 1.0 - 0.3 * (1.0 - ahead_gap / 30.0)
	var wants_by := vT > ahead_v + 0.4 or car.v > ahead_v + 0.6
	# under yellow flags or the safety car only a stricken car (or a player giving this bot its place back) may be passed
	var repass := rc != null and (ahead.is_player or rc._between_owed_and_player(car, ahead)) and rc.may_repass_player(car)
	var no_pass := rc != null and not rc.can_pass(car, ahead)
	if repass and ahead_v < vT + 0.5:
		wants_by = true
	if no_pass:
		wants_by = false
		car.overtake_t = 0.0
	if wants_by and ahead_gap < (30.0 if repass else 24.0) and (car.overtake_t <= 0.0 or (repass and absf(car.overtake_d - ahead.d) < 1.8)):
		var sides := []
		for d in [ahead.d - 2.4, ahead.d + 2.4]:
			if absf(d) > lim:
				continue
			var blocked := false
			for c in near:
				if c != car and c != ahead and not c.finished and not c.recovered and c.mode != "pit" and absf(c.d - d) < 2.0 and absf(tr.rel(c.s - car.s) - 3.0) < 11.0:
					blocked = true
					break
			if not blocked:
				sides.append(d)
		if repass and sides.is_empty():
			var o_w := ahead.class_model.spec.width if ahead.class_model and ahead.class_model.spec else spec.width
			var c_w := car.class_model.spec.width if car.class_model and car.class_model.spec else spec.width
			var tight := (c_w + o_w) * 0.5 + 0.55
			var fallback: Array = []
			for d in [ahead.d - tight, ahead.d + tight]:
				if absf(d) <= lim + 0.4:
					var cand := clampf(d, -lim, lim)
					var blocked := false
					for c in near:
						if c != car and c != ahead and not c.finished and not c.recovered and c.mode != "pit" and absf(c.d - cand) < 2.0 and absf(tr.rel(c.s - car.s) - 3.0) < 11.0:
							blocked = true
							break
					if not blocked:
						sides.append(cand)
					else:
						fallback.append(cand)
			if sides.is_empty():
				sides = fallback
		if sides.size() == 2:
			var clear0 := absf(float(sides[0]) - ahead.d)
			var clear1 := absf(float(sides[1]) - ahead.d)
			if repass and absf(clear1 - clear0) > 0.05:
				if clear1 > clear0:
					sides.reverse()
			else:
				var pref := car.d if repass else rl
				if absf(sides[1] - pref) < absf(sides[0] - pref):
					sides.reverse()
		if sides.size() and (car.overtake_t <= 0.0 or absf(float(sides[0]) - ahead.d) > absf(car.overtake_d - ahead.d) + 0.1):
			car.overtake_d = sides[0]
			car.overtake_t = 3.5
			car.overtake_t0 += 1
	var dT := rl
	if car.overtake_t > 0.0:
		car.overtake_t -= dt
		dT = car.overtake_d
	if absf(lat0) < 1.8:
		vT = minf(vT, ahead_v + maxf(0.0, ahead_gap - 6.0) * 0.7)
		if ahead_gap < 5.0:
			vT = minf(vT, ahead_v - 0.6)
	var tf := _traf_out
	tf.vT = vT
	tf.dT = dT
	tf.drag = drag
	tf.has_room = false
	tf.room = Vector2(-INF, INF)
	tf.urgent = false
	if rc and any_stranded:
		tf = avoid_wrecks(car, tf)
	return apply_side_room(car, tf, side)

## Steer round cars lying on the track (wrecks, beached cars): pick the side with room, slow down to
## get past, and stop if there's no way through.
func avoid_wrecks(car: RaceCar, t: TrafOut) -> TrafOut:
	var tr := track
	var lim := tr.half_at(car.s) - 1.0
	for o in cars:
		if not o.stranded or o == car or absf(o.d) > tr.half_at(o.s) + 1.0:
			continue
		var g := tr.rel(o.s - car.s)
		if g < -8.0 or g > 140.0:
			continue
		if absf(o.d - car.d) > 4.5 and absf(o.d - t.dT) > 4.5:
			continue
		var left := o.d + 3.0
		var right := o.d - 3.0
		var can_l := left <= lim
		var can_r := right >= -lim
		var d := o.d
		if can_l and can_r:
			d = left if lim - o.d > o.d + lim else right
		elif can_l:
			d = left
		elif can_r:
			d = right
		else:
			t.vT = minf(t.vT, sqrt(2.0 * 3.0 * maxf(0.0, g - 10.0)))
			continue
		t.dT = d
		t.urgent = true # bot_input does not ease a swerve round a wreck
		var lat := absf(car.d - o.d)
		if lat < 2.8:
			t.vT = minf(t.vT, clampf(5.0 + maxf(0.0, g - 12.0) * 0.3, 5.0, 30.0))
		elif g < 30.0:
			t.vT = minf(t.vT, 13.0)
	return t

## Lateral space left by cars running alongside: {lo, hi} offsets this car may steer to without
## leaning on anyone, plus the speed of whoever is squeezing it (squeeze_v, NAN if nobody).
func side_room(car: RaceCar, near: Array[RaceCar]) -> SideOut:
	var tr := track
	var gap_min := spec.width + 0.55
	var lo := -INF
	var hi := INF
	var squeeze_v := NAN
	var reach := spec.length + 1.2
	var cs := car.s
	var L := tr.L
	var hL := L / 2
	for o in near:
		if o == car:
			continue
		# track.rel() inlined; the distance test rejects most cars before the flag reads
		var g := fmod(fmod(o.s - cs + hL, L) + L, L) - hL
		if absf(g) > reach or (o.dnf and not o.stranded) or o.finished or o.mode == "pit":
			continue
		var lat := o.d - car.d
		var extra_m := 0.0
		if brain and not (o.is_player and rc != null and rc.may_repass_player(car)):
			extra_m = brain.margin(o)
		var gm := gap_min + extra_m
		if absf(lat) > gm + 1.2:
			continue
		if lat >= 0.0:
			hi = minf(hi, o.d - gm)
		else:
			lo = maxf(lo, o.d + gm)
		var ov := sqrt(o.vx * o.vx + o.vy * o.vy) if o.control == "free" else o.v
		if g > -0.5:
			squeeze_v = ov if is_nan(squeeze_v) else minf(squeeze_v, ov)
	var out := _side_out
	out.lo = lo
	out.hi = hi
	out.squeeze_v = squeeze_v
	return out

func apply_side_room(car: RaceCar, t: TrafOut, side: SideOut) -> TrafOut:
	if brain and car.brain:
		t = brain.adjust(car, t, track.half_at(car.s) - 1.0)
	if side.lo == -INF and side.hi == INF:
		return t
	var lim := track.half_at(car.s) + track.cfg.runoff - 1.2
	var lo := maxf(side.lo, -lim)
	var hi := minf(side.hi, lim)
	if lo <= hi:
		t.dT = clampf(t.dT, lo, hi)
		t.room = Vector2(lo, hi)
		t.has_room = true
	else:
		# no room alongside: stay in the middle of the gap and drop back rather than lean on anyone
		t.dT = clampf((side.lo + side.hi) / 2.0, -lim, lim)
		t.urgent = true
		if not is_nan(side.squeeze_v):
			t.vT = minf(t.vT, side.squeeze_v - 1.5)
	if car.overtake_t > 0.0 and (car.overtake_d < lo - 0.3 or car.overtake_d > hi + 0.3):
		car.overtake_t = 0.0
	return t

## Follow the car ahead in the pit lane instead of driving through it.
func pit_traffic(car: RaceCar, vT: float) -> float:
	var tr := track
	# under the safety car the queue out of the pit lane also minds the car that has just rejoined
	var queue := rc != null and rc.neutral
	for o in cars:
		if o == car or o.dnf or (o.mode != "pit" and not (queue and o.mode == "race")):
			continue
		var g := tr.rel(o.s - car.s)
		if g <= 0.0 or g > 20.0 or absf(o.d - car.d) > 1.9:
			continue
		if o.mode != "pit":
			vT = minf(vT, maxf(0.0, RaceControl._speed(o) + (g - 8.0) * 0.8))
			continue
		# a car still parked in its box isn't in the way of someone in the fast lane
		if o.pit.phase != "in" and o.v < 0.5 and absf(o.d - tr.cfg.pit_offset) > 2.5:
			continue
		vT = minf(vT, maxf(0.0, o.v + (g - 6.0) * 0.8))
		if g < 4.5:
			vT = minf(vT, maxf(0.0, o.v - 0.8))
	# pulling out of the box: give way to anyone moving down the fast lane beside or just behind,
	# but only while still parked in the box lane, and never for more than a few seconds
	var lane := tr.cfg.pit_offset
	var box_lane := lane + signf(lane) * 3.6
	if car.pit.phase == "out" and absf(car.d - box_lane) < 0.8 and car.pit.wait < 4.0:
		for o in cars:
			if o == car or o.mode != "pit" or o.dnf or o.v < 1.0 or absf(o.d - lane) > 1.5:
				continue
			var behind := tr.rel(car.s - o.s)
			if behind > -4.5 and behind < 14.0:
				vT = 0.0
				break
	return vT

## Unsafe-release check: hold a serviced car while someone is coming down the fast lane.
func pit_lane_clear(car: RaceCar) -> bool:
	var tr := track
	var lane := tr.cfg.pit_offset
	if car.pit.hold > 5.0:
		return true
	for o in cars:
		if o == car or o.mode != "pit" or o.dnf or o.pit.phase == "service" or o.v < 1.0:
			continue
		var behind := tr.rel(car.s - o.s)
		if behind > -4.0 and behind < 28.0 and absf(o.d - lane) < 2.2:
			return false
	return true

func pit_speed(car: RaceCar, v_race: float) -> float:
	var tr := track
	var p := tr.rel(car.s)
	var box_p := tr.box_s(car.box)
	var vT := v_race
	if rc and car.pit.get("go", 0.0) > race_time:
		return 0.0 # red-flag restart: the queue leaves the pit lane one car at a time
	if car.pit.phase == "in" or car.pit.phase == "red":
		var to_lane := tr.lane_start - p
		vT = minf(vT, sqrt(Strategy.PIT_SPEED * Strategy.PIT_SPEED + 2.0 * 5.5 * to_lane) if to_lane > 0.0 else Strategy.PIT_SPEED)
		if car.pit.phase == "red":
			# red flag: line up at the end of the pit lane
			vT = minf(vT, sqrt(maxf(0.0, 2.0 * 4.0 * (rc.red_stop - p - 0.3))))
		else:
			var to_box := box_p - p
			vT = minf(vT, maxf(0.8, sqrt(maxf(0.0, 2.0 * 4.5 * (to_box - 0.3)))))
	elif p < tr.lane_end:
		vT = minf(vT, Strategy.PIT_SPEED)
	return vT

func pit_lateral(car: RaceCar, rl: float) -> float:
	var tr := track
	var po := tr.cfg.pit_offset
	var p := tr.rel(car.s)
	# swing into the box only in the last few metres, clear of the neighbouring boxes
	var near := SimUtil.smooth01(1.0 - maxf(0.0, absf(p - tr.box_s(car.box)) - 1.5) / 6.0)
	if car.pit.phase == "red":
		near = 0.0 # queueing in the fast lane
	var lane := po + signf(po) * 3.6 * near
	return rl + (lane - rl) * tr.pit_blend(car.s)

## What a racing car wants right now: speed, lateral position and slipstream, from its pace, the
## car ahead and anyone alongside. Shared by bots on rails and bots driving the full physics.
func targets(car: RaceCar, dt: float, mu: float, is_phys: bool) -> TgtOut:
	var tr := track
	var rl := tr.sample(tr.RLD, car.s)
	var br: Brain = brain if brain and car.brain else null
	var v := maxf(0.0, car.speed) if is_phys else car.v
	var look := car.s + v * 0.12
	var K := sqrt(mu) * (br.pace_at(car, look) if br else car.skill) * car.pace * car.pace_scale
	if car.err and car.err.kind == "late":
		K *= 1.05
	var vT := tr.sample(car.prof, look) * K
	var dT := rl
	var drag := 1.0
	var room := Vector2(-INF, INF) # the lateral room cars alongside leave
	var urgent := false # dT dodges a wreck or a squeeze
	var hindered: bool = car.finished or car.slow_t > 0.0 or car.err != null
	if car.finished:
		vT *= 0.8
		if stop_at < INF:
			var spot := park_spot(car)
			vT = minf(vT, sqrt(2.0 * 3.0 * maxf(spot.x - car.s, 0.0)))
			dT = spot.y
	if car.slow_t > 0.0:
		car.slow_t -= dt
		vT *= 0.82
	if not car.finished:
		var t := traffic(car, vT, rl, dt)
		if rc:
			rc.limit_speed(car, t, mu)
			if rc.slowed(car):
				hindered = true
		if t.vT < vT - 0.3 or car.overtake_t > 0.0:
			hindered = true
		vT = t.vT
		dT = t.dT
		drag = t.drag
		if t.has_room:
			room = t.room
		urgent = t.urgent
	if phase != "racing" or race_time < car.reaction:
		vT = 0.0
	if br:
		br.rail_step(car, dt, hindered)
	var out := _tgt_out
	out.vT = vT
	out.dT = dT
	out.drag = drag
	out.K = K
	out.err = car.err
	out.rl = rl
	out.room = room
	out.urgent = urgent
	return out

func step_rail(car: RaceCar, dt: float) -> void:
	var tr := track
	var wet := weather.wet
	if car.mode == "pit" and car.pit.phase == "service":
		car.v = 0.0
		car.throttle = 0.0
		car.rpm = car.class_model.spec.idle_rpm
		car.pit.left = maxf(0.0, car.pit.left - dt) # the work is done once it reaches 0; a held car waits there
		if car.pit.left <= 0.0:
			car.pit.hold += dt
		if car.pit.left <= 0.0 and pit_lane_clear(car):
			finish_service(car)
		return
	var mu := plan_grip(car)
	var cm := car.class_model # the car's own class on the stock set-up (the race's car_model in a one-make race)
	var mass := cm.mass_with_fuel(car.fuel)
	var rl := tr.sample(tr.RLD, car.s)
	var vT: float
	var dT: float
	var drag: float
	if car.mode == "pit":
		vT = pit_traffic(car, pit_speed(car, tr.sample(car.prof, car.s + car.v * 0.12) * sqrt(mu)))
		dT = pit_lateral(car, rl)
		drag = 1.0
		if car.pit.phase == "out" and car.v < 0.5:
			car.pit.wait += dt
		if car.pit.phase == "in" and tr.rel(car.s) >= tr.box_s(car.box) - 0.6:
			start_service(car)
			return
		if phase != "racing":
			vT = 0.0
		if brain and car.brain:
			brain.rail_step(car, dt, true)
	else:
		var tg := targets(car, dt, mu, false)
		vT = tg.vT
		dT = tg.dT
		drag = tg.drag
		vT *= 1.0 - 0.012 * absf(car.d - rl)
		if absf(car.d) > tr.half_at(car.s) + 0.3:
			vT *= 0.75
		if car.damage > 0.0:
			vT *= 1.0 - (0.3 if rc else 0.06) * car.damage
			drag *= 1.0 + 0.5 * car.damage
			if car.fx_on:
				vT *= sqrt(car.fx_grip)
				drag *= car.fx_drag

	var a := 0.0
	var climb := G * tr.sample(tr.GRADE, car.s) + (0.0 if car.mode == "pit" else cm.scrub(car.v, tr.sample(tr.RK, car.s), mu))
	var a_max := cm.max_accel(car.v, mass, mu, drag, car.mix_power) * (1.0 - 0.3 * car.damage) * car.fx_power - climb
	if car.v < vT and car.fuel > 0.0 and a_max > 0.0:
		a = minf(a_max, (vT - car.v) / dt)
	elif car.v > vT:
		a = -minf(mu * G * car.fx_brake * car.brake_k + mu * car.brake_aero * car.v * car.v + climb, (car.v - vT) / dt)
	else:
		a = -cm.resistance(car.v, mass, drag) / mass - climb
	car.brake_on = a < -2.5
	car.v = maxf(0.0, car.v + a * dt)
	var force := mass * 1.05 * a + cm.resistance(car.v, mass, drag) + mass * climb if a >= -climb else 0.0
	car.gear = cm.best_gear(car.v)
	var f_max := maxf(1.0, cm.full_force() * car.mix_power)
	car.throttle = clampf(force / f_max, 0.0, 1.0)
	car.rpm = cm.engine_rpm(car.v, car.gear, car.throttle)
	burn_fuel(car, cm.fuel_rate(force * car.v / cm.spec.efficiency) * car.mix_burn * dt * s.fuel_mult)

	var in_pit := car.mode == "pit"
	var lat_max := 5.0 if in_pit else 1.2 + 0.1 * car.v
	# follow the line's own sideways drift, correct the error smoothly, and never jerk sideways
	var ff := 0.0 if in_pit else (tr.sample(tr.RLD, car.s + 1.0) - rl) * car.v
	var want := clampf(ff + (dT - car.d) * (5.0 if in_pit else 2.0), -lat_max, lat_max)
	var a_lat := 14.0 if in_pit else 4.0 + 0.12 * car.v
	car.lat_v = car.lat_v + clampf(want - car.lat_v, -a_lat * dt, a_lat * dt)
	var dd := car.lat_v + car.d_kick
	car.d_kick *= exp(-5.0 * dt)
	car.d += dd * dt
	if car.mode != "pit":
		var lim := tr.half_at(car.s) + tr.cfg.runoff - 1.0
		car.d = clampf(car.d, -lim, lim)
	move_s(car, car.v * dt * tr.s_rate(car.s, car.d))
	tr.pos_into(car.s, car.d)
	car.x = tr.pos_x
	car.y = tr.pos_y
	car.heading = tr.heading(car.s) + atan2(dd, maxf(3.0, car.v))
	car.vx = cos(car.heading) * car.v
	car.vy = sin(car.heading) * car.v
	car.speed = car.v
	var factor := 0.3 if car.mode == "pit" else car.agg * (0.85 if car.brain and car.brain.mind == "manage" else 1.0)
	if s.dynamic_running and car.mode != "pit":
		# a bot's tyres wear with the same load the player's do: cornering and braking or accelerating
		# against the grip available, so hard corners, dirty air and a heavy tank all cost tread
		var g_lat := car.v * car.v * absf(tr.sample(tr.RK, car.s))
		var u := minf(1.5, sqrt(g_lat * g_lat + a * a) / (mu * G))
		factor *= (0.45 + 1.1 * u * u) / RAIL_LOAD_NORM
	wear_tyres(car, car.v * dt, factor)

func wear_tyres(car: RaceCar, dist: float, factor: float) -> void:
	var t: Dictionary = car.tyre
	if s.dynamic_running:
		# cold tyres slide and grain, a heavy tank leans on them, and every set wears a little differently
		var load_mass: float = car_model.mass_with_fuel(car.fuel) / cal.m_ref
		factor *= (1.0 + 0.4 * (1.0 - t.temp) * (1.0 - t.temp)) * pow(load_mass, 0.7) * t.get("q", 1.0)
	t.wear = maxf(0.0, t.wear - dist * tyres.wear_per_metre(t.c, weather.wet, s.wear_mult) * factor)
	t.temp = minf(1.0, t.temp + dist / 1500.0)
	if t.wear <= 0.0 and not t.get("dead", false) and not car.finished:
		t.dead = true
		log_event("%s tyres are completely worn out!" % ("Your" if car.is_player else car.name + "'s"), "bad")
		if not car.is_player or s.auto_strategist or car.autopilot:
			car.plan_stale = true

# ---------------- player physics ----------------
## Surface (Physics.SURF_*) under one wheel, from its lateral offset on the track.
var _monster_player := false

## Sets the player's CarMods (the game passes the ones switched on and unlocked).
func set_mods(on: Dictionary) -> void:
	mods = on
	_monster_player = on.has("monster")

## The modifiers' physics on the player's car (CarMods): ice, moon gravity on the slopes, Drift King, Nitrous.
func _apply_mods(car: RaceCar, env: Physics.Env, input: PlayerInput, dt: float) -> void:
	if mods.has("ice"):
		env.mu *= CarMods.ICE_GRIP
	if mods.has("moon"):
		env.gx *= CarMods.MOON_GRAVITY
		env.gy *= CarMods.MOON_GRAVITY
	if mods.has("drift"):
		env.rear_grip = CarMods.DRIFT_REAR_GRIP
		env.drift_assist = 1.0
	nitro_burning = false
	if mods.has("nitro"):
		# no skill chains in a race: the bottle refills by itself, a full one in RACE_NITRO_REFILL seconds
		nitro_burning = input != null and input.nitro and nitro > 0.0 and _ctl.throttle > 0.1
		if nitro_burning:
			nitro = maxf(0.0, nitro - CarMods.NITRO_BURN * dt)
			env.power *= CarMods.NITRO_POWER
		else:
			nitro = minf(1.0, nitro + dt / CarMods.RACE_NITRO_REFILL)

## Whether lap distance s (0..L) lies in one of the track's cobbled stretches (TrackDef.cobbles).
func in_cobbles(s: float) -> bool:
	for z in track.cfg.cobbles:
		if s >= z.x and s <= z.y:
			return true
	return false

func surface_at(car: RaceCar, x: float, y: float) -> int:
	if car.is_player and _monster_player:
		return Physics.SURF_TRACK # grips like tarmac anywhere, a gravel stage too
	var tr := track
	var c := tr.cfg
	if car == _surf_car:
		var d := car.d + (x - car.x) * _surf_nx + (y - car.y) * _surf_ny
		var ad := absf(d)
		if ad <= _surf_hw + 0.3:
			if ad <= _surf_hw:
				if _surf_in_cobbles:
					return Physics.SURF_COBBLE
				if _surf_loose_kind > 0:
					return Track.loose_surf(_surf_loose_kind)
			return road_surf
		if _surf_pit_ok and signf(d) == signf(c.pit_offset):
			return Physics.SURF_ASPHALT
		match c.runoff_surface:
			"asphalt": return Physics.SURF_ASPHALT
			"gravel": return Physics.SURF_GRAVEL
		return Physics.SURF_GRASS
	var d := car.d + (x - car.x) * tr.sample(tr.NX, car.s) + (y - car.y) * tr.sample(tr.NY, car.s)
	var ad := absf(d)
	var hw := tr.half_at(car.s)
	if ad <= hw + 0.3:
		# a cobbled stretch (street stages) grips less than the tarmac round it; tracks without cobbles are untouched
		if not c.cobbles.is_empty() and ad <= hw and in_cobbles(tr.wrap_s(car.s)):
			return Physics.SURF_COBBLE
		# a gravel or dirt stretch of a street stage (TrackDef.loose_grip: Pszczyna's park) grips as it looks
		if _loose and ad <= hw:
			var kind := tr.loose_at(tr.wrap_s(car.s))
			if kind > 0:
				return Track.loose_surf(kind)
		return road_surf
	var p := tr.rel(car.s)
	if signf(d) == signf(c.pit_offset) and p > c.pit_entry - 20.0 and p < c.pit_exit + 20.0:
		return Physics.SURF_ASPHALT
	match c.runoff_surface:
		"asphalt": return Physics.SURF_ASPHALT
		"gravel": return Physics.SURF_GRAVEL
	return Physics.SURF_GRASS

## input: the player's controls (shift requests are consumed), or null for a bot.
func step_free(car: RaceCar, dt: float, thr: float, brk: float, steer_in: float, input: PlayerInput) -> void:
	var tr := track
	# a rally car waits on the handbrake, but throttle before the start lets it go: a jump start (Rally.Stage)
	var hold := phase != "racing" and not (stage != null and car.is_player and phase == "countdown" and thr > 0.2)
	if car.fuel <= 0.0:
		thr = 0.0
	var cm := car.model
	var cp := car.physics
	var mass := cm.mass_with_fuel(car.fuel)
	var ch := cos(car.heading)
	var sh := sin(car.heading)
	var vF := car.vx * ch + car.vy * sh

	# reverse: hold the brake at a standstill; throttle selects first again
	if not car.rev and brk > 0.3 and thr < 0.05 and absf(vF) < 0.4 and not hold:
		car.rev = true
		car.gear = 0
	elif car.rev and thr > 0.05:
		# still rolling backwards: the pedals stay swapped below, so throttle brakes (never speeds up reverse)
		if vF >= -0.5:
			car.rev = false
	if car.rev:
		var t := thr
		thr = brk
		brk = t

	if not car.rev and (not car.is_player or s.gearbox == "auto"):
		auto_shift(car, vF, thr, brk)
	elif not car.rev and input:
		if input.shift_up and car.gear < spec.gears.size() - 1:
			car.gear += 1
			car.shift_t = 0.18
		if input.shift_down and car.gear > 0:
			car.gear -= 1
			car.shift_t = 0.18
	if input:
		input.shift_up = false
		input.shift_down = false

	if hold:
		car.rpm += (spec.idle_rpm + thr * 5200.0 - car.rpm) * minf(1.0, dt * 6.0)
		car.throttle = thr
		car.vx = 0.0
		car.vy = 0.0
		car.yaw_rate = 0.0
		car.phys = null
		return

	var car_s_wrap := tr.wrap_s(car.s)
	var su := car_s_wrap / tr.step
	var sfu := floorf(su)
	var si0 := int(sfu) % tr.n
	var si1 := (si0 + 1) % tr.n
	var sfrac := su - sfu
	var grade := G * tr.sample_at(tr.GRADE, si0, si1, sfrac)
	var tx := tr.sample_at(tr.TX, si0, si1, sfrac)
	var ty := tr.sample_at(tr.TY, si0, si1, sfrac)
	var nx := tr.sample_at(tr.NX, si0, si1, sfrac)
	var ny := tr.sample_at(tr.NY, si0, si1, sfrac)
	var car_hw := tr.half if tr.HW.size() != tr.n or tr.n == 0 else tr.sample_at(tr.HW, si0, si1, sfrac)
	# bots run the same driving aids the player chose — no free assist the player didn't pick
	var drag_mul := slipstream(car, dt) if car.is_player else car.slip_drag
	var mu := grip(car)
	var steer := steer_assist(car, steer_in, plan_grip(car) if road_surf != Physics.SURF_TRACK else mu, aid_steer) if car.is_player else steer_in
	var env := _env
	env.mu = mu
	env.mass = mass
	_surf_car = car
	_surf_nx = nx
	_surf_ny = ny
	_surf_hw = car_hw
	_surf_s_wrap = car_s_wrap
	_surf_in_cobbles = not tr.cfg.cobbles.is_empty() and in_cobbles(car_s_wrap)
	_surf_loose_kind = tr.loose_at(car_s_wrap) if _loose else 0
	var sp := tr.rel(car.s)
	_surf_pit_ok = sp > tr.cfg.pit_entry - 20.0 and sp < tr.cfg.pit_exit + 20.0
	env.surface = _surface_fn
	# a banked turn pulls the car down the slope, towards the inside
	var bsl := tr.sample_at(tr.BANK, si0, si1, sfrac)
	var bu := signf(bsl) * car.d + tr.half
	var bank := bsl if bu > 0.0 and bu < tr.width + tr.cfg.runoff + 0.5 else 0.0
	var bank_g := G * bank / sqrt(1.0 + bank * bank)
	env.gx = -grade * tx - bank_g * nx
	env.gy = -grade * ty - bank_g * ny
	if car.is_player and limiter and rc and not car.rev:
		# the limiter holds the car under the speed the flags allow and short of the car ahead; the driver
		# still steers and brakes
		var cap := rc.limiter_cap(car)
		if cap > 0.0 or rc.neutral:
			var over := vF - (cap - 1.0)
			thr = minf(thr, clampf(-over * 0.5, 0.0, 1.0))
			if over > 0.5:
				brk = maxf(brk, clampf((over - 0.5) * 0.4, 0.0, 0.8))
	if car.damage > 0.0:
		# bent bodywork and suspension: less power, more drag, a pull to one side
		thr *= 1.0 - 0.3 * car.damage
		drag_mul *= 1.0 + 0.5 * car.damage
		steer = clampf(steer + car.dmg_pull, -1.0, 1.0)
		if car.fx_on:
			# and each damaged part breaks its own system (Service): misfires, brakes, grip, drag, gears
			thr = Service.misfire(car, clock, thr)
			brk *= car.fx_brake
			steer = Service.steer_feel(car, steer, brk)
			env.mu = mu * car.fx_grip
			drag_mul *= car.fx_drag
			Service.gearbox(car, car.class_model.spec.gears.size() - 1, clock)
	# the fuel mix: a lean map gives the engine less to work with
	env.power = car.mix_power
	env.drag_mul = drag_mul
	env.abs_on = aid_abs
	env.tc_on = aid_tc
	env.esc_on = aid_esc
	_ctl.throttle = thr
	_ctl.brake = brk
	_ctl.steer = steer
	_ctl.handbrake = input.handbrake if input and car.is_player else 0.0
	# the car helps the player hold a slide, as far as the driving aids allow
	env.drift_assist = 0.0 if not car.is_player else (DRIFT_ASSIST_FULL if aid_esc else (DRIFT_ASSIST_ABS if aid_abs else 0.0))
	env.rear_grip = 1.0
	# the player's drift handling (Physics.DH_*), not while a barrier is shoving the car; the AI keeps its own physics
	env.drift_handling = Physics.player_drift_handling if car.is_player and clock - _player_wall_t > Physics.DH_CONTACT_HOLD else 0.0
	if car.is_player and not mods.is_empty():
		_apply_mods(car, env, input, dt)
	cp.step(car, _ctl, env, dt)
	_surf_car = null
	car.shift_t = maxf(0.0, car.shift_t - dt)
	car.hold_t = maxf(0.0, car.hold_t - dt)

	tr.project_into(car.x, car.y, car.s)
	move_s(car, tr.rel(tr.proj_s - car.s))
	car.d = tr.proj_d
	barrier_contact(car, mass)

	burn_fuel(car, cm.fuel_rate(cp.engine_power) * car.mix_burn * dt * s.fuel_mult)
	# wear follows the energy the tyres dissipate while sliding, on top of normal running
	var mu_g := plan_grip(car) * G
	var acc := sqrt(car.phys.ax_f * car.phys.ax_f + car.phys.ay_f * car.phys.ay_f)
	var u := minf(1.5, acc / mu_g)
	var slide := minf(3.0, cp.slide_power / (mass * mu_g * 1.5))
	var off_track := absf(car.d) > tr.half_at(car.s) + 0.5
	# (agg: how hard the driver is on tyres, Drivers.ROSTER "wear"; 1 for the player)
	var factor := (0.45 + 1.1 * u * u + 0.5 * slide) * (1.4 if off_track else 1.0) * (car.agg if s.real_drivers else 1.0)
	wear_tyres(car, absf(car.speed) * dt, factor)

## Automatic gearbox, shared by the player's auto option and every bot.
func auto_shift(car: RaceCar, vF: float, thr: float, brk: float) -> void:
	var cm := car.model
	var vp := maxf(0.0, vF)
	var top := cm.spec.gears.size() - 1
	if car.fx_on and Service.top_gear_lost(car):
		top -= 1 # a wrecked gearbox has lost top gear: hold the one below instead of trying it every tick
	var g := car.gear
	if vF < 1.0:
		g = 0
	# upshift at the point where the next gear pulls harder, or just before the limiter
	elif g < top and (car.rpm > cm.spec.limiter - 150.0 or cm.wheel_force(vp, g + 1, 1.0) > cm.wheel_force(vp, g, 1.0)) and cm.rpm_for(vF, g + 1) > cm.spec.limiter * 4.0 / 9.0:
		g += 1
	# on the power, drop a gear as soon as it pulls clearly harder; on the brakes, keep the revs up for the exit
	elif g > 0 and car.hold_t <= 0.0 and (cm.spec.shift_hold <= 0.0 or cm.rpm_for(vF, g) < cm.spec.limiter * 0.5) and cm.rpm_for(vF, g - 1) < cm.spec.limiter - 400.0 and (cm.wheel_force(vp, g - 1, 1.0) > cm.wheel_force(vp, g, 1.0) * 1.06 or (brk > 0.1 and cm.rpm_for(vF, g) < cm.spec.limiter * 32.0 / 63.0)):
		g -= 1
	if g != car.gear:
		# part-throttle or braking shifts are quicker to settle than a flat-out upshift
		car.shift_t = 0.15 if g > car.gear else 0.12
		if g > car.gear:
			car.hold_t = cm.spec.shift_hold
		car.gear = g

## A digital key (or a twitchy pad) asks for full lock the instant it's pressed — the bots never do
## that; their pure-pursuit steering only ever asks for exactly the angle the coming curvature needs.
## On the Full driving-aid tier, hold the player to the same standard: cap steering to a bit more than
## that ideal angle, so mashing the key on a gentle bend doesn't ask for more lock than the corner
## wants and throw the car into a slide the bots would never suffer for the same corner. It only caps
## steering that's already pointed the way the line wants — an opposite-lock correction, a deliberate
## drift, anything that isn't "turning the way the corner goes" is left alone.
func steer_assist(car: RaceCar, raw: float, mu: float, on: bool) -> float:
	if not on or absf(raw) < 1e-3:
		return raw
	var ideal := Driver.line_steer(car.physics, track, car, mu, grip(car) if road_surf != Physics.SURF_TRACK else -1.0, _steer_k)
	if signf(raw) != signf(ideal):
		return raw
	var cap := absf(ideal) * 1.35 + 0.05
	return signf(raw) * cap if absf(raw) > cap else raw

## Full assists: brake for the corners ahead the way the bots judge them (Driver.control), but only as
## far as the car is over the speed they allow — the pedal is never eased, and a car on the limit is left alone.
## Returns the brake to add (0–1); step() lifts the throttle by the same amount.
func brake_assist(car: RaceCar) -> float:
	if car.rev or phase != "racing" or car.mode != "race" or car.finished:
		return 0.0
	var v := car.vx * cos(car.heading) + car.vy * sin(car.heading)
	if v < 8.0:
		return 0.0
	var tr := track
	var mu := tyres.tyre_grip(car.tyre, weather.wet)
	var K := sqrt(mu) * ASSIST_PACE
	var aB := 0.86 * mu * G
	var lead := v * 0.12
	var v_ref := INF
	var x := 0.0
	while x < 140.0:
		var va := tr.sample(tr.PROF, car.s + lead + x) * K
		var room := va * va + 2.0 * aB * x
		v_ref = minf(v_ref, sqrt(room))
		if room > v * v + 400.0:
			break
		x += 5.0
	return clampf((v - v_ref - 1.0) * 0.35, 0.0, 1.0)

## A beached player car is set back on the track after a moment — the bots get the same
## (bot_control), so one slide into the gravel doesn't end the race. A car that has merely spun to face
## the wrong way is never moved: the player turns it round themselves (reverse and lock), so this only
## counts time spent stopped while pointing along the track.
## Whether a car has another one (or the safety car) close in front of it, in its lane: it is held up.
func _held_up(car: RaceCar) -> bool:
	var others: Array = cars
	if rc and rc.sc_on_track:
		others = cars + [rc.sc]
	for o in others:
		if o == car or o.mode != "race":
			continue
		var ahead := track.rel(o.s - car.s)
		if ahead > 0.0 and ahead < 14.0 and absf(o.d - car.d) < spec.width + 0.8:
			return true
	return false

## Instant recovery (Forza Horizon / NFS style): resets the player car onto the racing surface facing forward.
func reset_player_car() -> bool:
	if not player or phase != "racing" or player.mode != "race" or player.finished or player.dnf or player.out_of_fuel:
		return false # (a car out of the race, crashed or retired, stays out)
	var tr := track
	var lim := tr.half - 1.5
	player.d = clampf(player.d, -lim, lim)
	var p := tr.pos(player.s, player.d)
	player.x = p[0]
	player.y = p[1]
	player.heading = tr.heading(player.s)
	player.px = player.x
	player.py = player.y
	player.ph = player.heading
	player.vx = cos(player.heading) * 6.0
	player.vy = sin(player.heading) * 6.0
	player.v = 6.0
	player.speed = 6.0
	player.yaw_rate = 0.0
	player.phys = null
	player.rev = false
	player.gear = 0
	player.stuck_t = 0.0
	log_event("Car reset to track — green flag!", "good")
	return true

func player_rejoin(car: RaceCar, dt: float) -> void:
	if phase != "racing" or race_time < 3.0 or car.mode != "race" or car.finished or car.out_of_fuel:
		car.stuck_t = 0.0
		return
	var tr := track
	var off := absf(SimUtil.wrap_angle(car.heading - tr.heading(car.s)))
	var v := sqrt(car.vx * car.vx + car.vy * car.vy)
	# stopped facing the right way off the road (in the gravel, against the barrier): back on after a moment.
	# On the road it can just drive on, and in a queue (behind a pile-up, the safety car) it is waiting, not
	# stuck: putting it "back" every few seconds kept it standing there. Facing the wrong way the driver may be
	# turning round, so only a car that has stayed wedged (sideways in the gravel, nose in a wall) is put back.
	var stuck := false
	if v < 2.5 and not _held_up(car):
		stuck = off > 1.4 or (absf(car.d) > tr.half - 0.5 and not (rc and rc.neutral))
	car.stuck_t = car.stuck_t + dt if stuck else 0.0
	if car.stuck_t < (3.0 if off <= 1.4 else 10.0):
		return
	car.stuck_t = 0.0
	var lim := tr.half - 1.5
	car.d = clampf(car.d, -lim, lim)
	var p := tr.pos(car.s, car.d)
	car.x = p[0]
	car.y = p[1]
	car.heading = tr.heading(car.s)
	car.px = car.x
	car.py = car.y
	car.ph = car.heading
	car.vx = 0.0
	car.vy = 0.0
	car.yaw_rate = 0.0
	car.phys = null
	car.rev = false
	car.gear = 0
	log_event("Back on track — keep going!", "info")

## Strength 0..1 of the wake of a car `gap` m ahead (centre to centre) and `lat` m to one side, moving at `v`.
## It is densest right behind the car, thins out over a few car lengths, widens as it goes and needs the
## car ahead to be moving fast enough to leave one.
static func wake_strength(gap: float, lat: float, v: float) -> float:
	if gap <= 0.0 or gap > 60.0:
		return 0.0
	var behind := maxf(0.0, gap - 3.6) # bumper to bumper
	var x := lat / (0.9 + 0.02 * behind)
	return clampf((v - 8.0) / 22.0, 0.0, 1.0) * exp(-behind / 14.0 - x * x)

## The tow builds up over about 0.7 s once a car tucks in behind another and is lost within 0.4 s of
## leaving the wake, so speed is gained and shed gradually. Returns the drag multiplier.
func tow_drag(car: RaceCar, strength: float, dt: float) -> float:
	car.tow = move_toward(car.tow, strength, (1.5 if strength > car.tow else 2.5) * dt)
	return 1.0 - TOW_MAX * car.tow

## Drag multiplier from the wake of the cars ahead of the player.
func slipstream(car: RaceCar, dt: float) -> float:
	var tr := track
	var cs := car.s
	var L := tr.L
	var hL := L / 2
	if s.draft:
		var best := 0.0
		for o in cars:
			if o == car or not absf(o.d - car.d) < 2.5 or o.dnf or o.finished or o.mode == "pit":
				continue
			var g := fmod(fmod(o.s - cs + hL, L) + L, L) - hL
			if g > 0.0 and g < 60.0:
				var ov := sqrt(o.vx * o.vx + o.vy * o.vy) if o.control == "free" else o.v
				best = maxf(best, wake_strength(g, absf(o.d - car.d), ov))
		return tow_drag(car, best, dt)
	var drag := 1.0
	for o in cars:
		if o == car or not absf(o.d - car.d) < 1.3 or o.dnf or o.finished or o.mode == "pit":
			continue
		var g := fmod(fmod(o.s - cs + hL, L) + L, L) - hL
		if g > 0.0 and g < 30.0:
			drag = minf(drag, 1.0 - 0.3 * (1.0 - g / 30.0))
	return drag

const NEAR_PHYS_PICK_UP := 250.0 ## m ahead of the player along the track: a rail bot this close switches to the physics
const NEAR_PHYS_DROP := 350.0 ## m ahead: a physics bot this far away goes back on the rail model
## m behind the player: the cars racing it. Further back no forward view (chase, in-car, bird's-eye) shows a car,
## so it stays on the rail model; from pole that keeps most of the field off the physics.
const NEAR_PHYS_BEHIND := 60.0
const NEAR_PHYS_BEHIND_DROP := 110.0

## Bots drive the full car physics at normal speed. Under time warp, in the pits, after the flag, or
## while recovering from a spin they fall back to the rail model.
func bot_control(car: RaceCar, dt: float) -> void:
	var tr := track
	if car.recover_t > 0.0:
		car.recover_t -= dt
	var want := phys_bots and warp == 1 and car.mode == "race" and not car.finished and not (car.recover_t > 0.0)
	if want and phys_near_only and player:
		# battery saver: the physics only runs on the road the player can see ahead and for the cars just behind
		# it (with a margin so a car on the edge does not flip between models every tick)
		var g := track.rel(car.s - player.s)
		var free := car.control == "free"
		want = g < (NEAR_PHYS_DROP if free else NEAR_PHYS_PICK_UP) and g > -(NEAR_PHYS_BEHIND_DROP if free else NEAR_PHYS_BEHIND)
	if not want:
		if car.control == "free":
			to_rail(car)
		return
	if car.control == "rail":
		to_free(car)
		return
	if phase != "racing" or race_time < car.reaction + 3.0:
		return
	# spun or stuck: a car facing the wrong way drives itself round (bot_input) instead of being lifted
	# back onto the line; only one that stays wedged and stopped is put back
	var off := absf(SimUtil.wrap_angle(car.heading - tr.heading(car.s)))
	var v := sqrt(car.vx * car.vx + car.vy * car.vy)
	if bot_uturn:
		if off > 1.4 and v < 14.0:
			car.uturn = true
		elif off < 0.7:
			car.uturn = false
	# without the U-turn a car facing the wrong way counts as stuck at any speed and is put back quickly
	var wrong_way := off > 1.4 and not bot_uturn
	# under a flag a stopped car may just be queueing, but one stopped facing the wrong way, or with nobody in
	# front of it, is wedged (two bots nose to nose against the wall at Sainte Dévote stopped the whole field
	# for good: the safety car stayed out for them and they were never put back while it was out)
	car.stuck_t = car.stuck_t + dt if wrong_way or (v < 2.5 and not car.out_of_fuel \
			and (off > 1.4 or not (rc and rc.neutral) or not _held_up(car))) else 0.0
	if car.stuck_t > ((10.0 if bot_uturn else 1.2) if off > 1.4 else 2.5):
		car.stuck_t = 0.0
		car.uturn = false
		to_rail(car)
		car.v = minf(car.v, 3.0)
		car.recover_t = 4.0
		if absi(car.pos - player.pos) <= 3:
			log_event("%s spins and rejoins" % car.name, "info")

func bot_input(car: RaceCar, dt: float) -> Physics.Controls:
	if car.uturn:
		car.line_off = car.d - track.sample(track.RLD, car.s) # rejoins easing across from wherever it turned round
		# facing the wrong way: creep forwards on full lock towards the direction of the track
		var diff := SimUtil.wrap_angle(track.heading(car.s) - car.heading)
		var v := sqrt(car.vx * car.vx + car.vy * car.vy)
		_uturn_ctl.steer = signf(diff) if diff != 0.0 else 1.0
		_uturn_ctl.throttle = 0.45 if v < 6.0 else 0.0
		_uturn_ctl.brake = 0.3 if v > 9.0 else 0.0
		return _uturn_ctl
	var mu := plan_grip(car)
	var tg := targets(car, dt, mu, true)
	car.slip_drag = tg.drag
	if bot_smooth_line and line_slew > 0.0:
		# targets() can jump (an overtake, a block, the racing line after a squeeze): a driver moves across the
		# track smoothly instead of snapping the wheel to the new line, and no faster than the car is moving
		# (on the grid it holds its slot). Dodging a wreck or a squeeze is not eased, and the room a car
		# alongside leaves is a hard limit either way.
		var rl: float = tg.rl
		if tg.urgent:
			car.line_off = tg.dT - rl
		else:
			var rate := minf(line_slew, line_slew_per_m * maxf(0.0, car.speed)) * dt
			car.line_off += clampf(tg.dT - rl - car.line_off, -rate, rate)
		tg.dT = clampf(rl + car.line_off, tg.room.x, tg.room.y)
		car.line_off = tg.dT - rl
	if car.err:
		if bot_smooth_line:
			car.err.age = car.err.get("age", 0.0) + dt
		car.err.t -= dt
		if car.err.t <= 0.0:
			car.err = null
	return Driver.control(car.physics, track, car, tg, mu, _ctl, grip(car) if road_surf != Physics.SURF_TRACK else -1.0, _steer_k)

## A driving error: on rails a sideways twitch, in the physics a braking point missed or a line run wide
## that the car then has to live with.
func bot_mistake(car: RaceCar, severity := 1.0) -> void:
	var tr := track
	var k := tr.sample(tr.KC, car.s + 25.0)
	var outward := -signf(k if k != 0.0 else 1.0)
	if car.control == "free":
		var late := rng.next() < 0.55
		var d := outward * (1.2 + 2.2 * rng.next()) * severity
		car.err = {"kind": "late" if late else "wide", "d": d, "t": 1.6 + rng.next() * 1.4}
	else:
		car.slow_t = maxf(car.slow_t, (0.7 + rng.next() * 0.9) * severity)
		car.d_kick += outward * (1.2 + 2.0 * rng.next())

## Car corners against the barriers: push back out and apply a rigid-body impulse (with scraping friction),
## so a glancing hit spins the car the way the corner struck.
func barrier_contact(car: RaceCar, mass: float) -> void:
	var tr := track
	tr.limits_into(car.s)
	var lim0 := tr.lim_lo
	var lim1 := tr.lim_hi
	var cs := car.class_model.spec # each car's own size (the race's spec in a one-make race)
	var hl := cs.length / 2.0
	var hw := cs.width / 2.0
	# a corner sits at most the half-diagonal from the centre (the interpolated normal is no longer than 1),
	# so with that much room to both walls no corner can touch: skip the corner tests
	var reach := sqrt(hl * hl + hw * hw) + 0.01
	if car.d + reach < lim1 + hw and car.d - reach > lim0 - hw:
		return
	var nx := tr.sample(tr.NX, car.s)
	var ny := tr.sample(tr.NY, car.s)
	var ch := cos(car.heading)
	var sh := sin(car.heading)
	var hit := 0.0
	var hit_f := 0.0 ## where the hardest hit came from (cosine against the heading), for the damaged parts
	var hit_r := Vector2.ZERO ## and the corner it landed on (for the visual)
	for si in 2:
		var side := 1.0 if si == 0 else -1.0
		var wall: float = lim1 + hw if side > 0.0 else lim0 - hw
		var pen := 0.0
		var rx := 0.0
		var ry := 0.0
		for ci in 4:
			var sx := hl if ci < 2 else -hl
			var sy := hw if (ci & 1) == 0 else -hw
			var ox := sx * ch - sy * sh
			var oy := sx * sh + sy * ch
			var p: float = (car.d + ox * nx + oy * ny - wall) * side
			if p > pen:
				pen = p
				rx = ox
				ry = oy
		if pen <= 0.0:
			continue
		car.x -= nx * pen * side
		car.y -= ny * pen * side
		car.d -= pen * side
		if tr.verge_kind(car.s, side) == Track.VERGE_OPEN:
			# the far edge of an open verge: the car bogs down in the soft ground past it, no wall to hit
			var vn: float = (car.vx * nx + car.vy * ny) * side
			if vn > 0.0:
				car.vx -= nx * side * vn
				car.vy -= ny * side * vn
			car.vx *= 0.97
			car.vy *= 0.97
			car.yaw_rate *= 0.9
			continue
		var h := car.class_phys.barrier_hit(car, nx * side, ny * side, rx, ry, mass)
		if car.is_player and h > 0.0:
			_player_wall_t = clock
		if h > hit:
			hit = h
			hit_f = (ch * nx + sh * ny) * side
			hit_r = Vector2(rx, ry)
	if hit > 0.0:
		car.note_hit(hit_r.x, hit_r.y, hit)
	if rc and hit > 0.0:
		rc.report_barrier(car, hit, hit_f)
	if hear_impacts and hit > 0.0:
		_heard(car.x, car.y, hit, 0, car.id, -1)
	if hit > 5.0 and clock - car.last_hit > 1.5 and (car.is_player or not rc):
		car.last_hit = clock
		log_event("Ouch — that was the barrier!", "bad")

# ---------------- contact ----------------
## Separating-axis test between two car rectangles: [nx, ny, depth] (n from a to b) or [] if clear.
func sat(a: RaceCar, b: RaceCar) -> PackedFloat64Array:
	var hl := a.class_model.spec.length / 2.0 # a's half size; b's (bl, bw) differ only in a mixed-class field
	var hw := a.class_model.spec.width / 2.0
	var bl := b.class_model.spec.length / 2.0
	var bw := b.class_model.spec.width / 2.0
	var ca := cos(a.heading)
	var sa := sin(a.heading)
	var cb := cos(b.heading)
	var sb := sin(b.heading)
	var axes := _sat_axes
	axes[0] = ca
	axes[1] = sa
	axes[2] = -sa
	axes[3] = ca
	axes[4] = cb
	axes[5] = sb
	axes[6] = -sb
	axes[7] = cb
	var dx := b.x - a.x
	var dy := b.y - a.y
	var best := INF
	var bnx := 0.0
	var bny := 0.0
	for k in 4:
		var ax: float = axes[2 * k]
		var ay: float = axes[2 * k + 1]
		var ra := hl * absf(ca * ax + sa * ay) + hw * absf(-sa * ax + ca * ay)
		var rb := bl * absf(cb * ax + sb * ay) + bw * absf(-sb * ax + cb * ay)
		var dist := dx * ax + dy * ay
		var o := ra + rb - absf(dist)
		if o <= 0.0:
			return PackedFloat64Array()
		if o < best:
			best = o
			bnx = -ax if dist < 0.0 else ax
			bny = -ay if dist < 0.0 else ay
	return PackedFloat64Array([bnx, bny, best])

## Offset from a car's centre to its corner furthest along (nx, ny).
func corner(car: RaceCar, nx: float, ny: float) -> PackedFloat64Array:
	var ch := cos(car.heading)
	var sh := sin(car.heading)
	var fx := (1.0 if ch * nx + sh * ny >= 0.0 else -1.0) * car.class_model.spec.length / 2.0
	var fy := (1.0 if -sh * nx + ch * ny >= 0.0 else -1.0) * car.class_model.spec.width / 2.0
	return PackedFloat64Array([fx * ch - fy * sh, fx * sh + fy * ch])

func collide() -> void:
	# only cars racing on track touch (pit-lane cars are skipped); nothing below changes those flags,
	# so gather them once instead of re-testing every pair. Pairs keep their (i < j) order.
	var live := _collide_live
	live.clear()
	for c in cars:
		if (not c.finished or collide_finished) and (not c.dnf or c.stranded) and c.mode != "pit":
			live.append(c)
	var n := live.size()
	for i in n:
		var a: RaceCar = live[i]
		for j in range(i + 1, n):
			var b: RaceCar = live[j]
			var dx := a.x - b.x
			var dy := a.y - b.y
			if dx * dx + dy * dy > _contact_r2:
				continue
			# where the track crosses itself (Suzuka), one car is on the bridge and the other under it
			if absf(track.sample(track.H, a.s) - track.sample(track.H, b.s)) > 3.0:
				continue
			var hit := sat(a, b)
			if hit.is_empty():
				continue
			var nx := hit[0]
			var ny := hit[1]
			var depth := hit[2]
			# share the separation, but a car pinned against its barrier can't give way
			var room_a := room(a, -nx, -ny)
			var room_b := room(b, nx, ny)
			var da := minf(depth * 0.5, room_a)
			var db := minf(depth - da, room_b)
			da = minf(depth - db, room_a)
			shove(a, -nx * da, -ny * da)
			shove(b, nx * db, ny * db)
			var rel_v := (b.vx - a.vx) * nx + (b.vy - a.vy) * ny
			if rel_v < 0.0:
				var jimp := -(1.0 + 0.25) * rel_v / 2.0
				var wa := 0.0 if room_a < 0.05 else (2.0 if room_b < 0.05 else 1.0)
				var wb := 2.0 - wa
				# contact point: midway between each car's corner nearest the other
				var ca := corner(a, nx, ny)
				var cb := corner(b, -nx, -ny)
				var px := (a.x + ca[0] + b.x + cb[0]) / 2.0
				var py := (a.y + ca[1] + b.y + cb[1]) / 2.0
				kick(a, -nx * jimp * wa, -ny * jimp * wa, px - a.x, py - a.y)
				kick(b, nx * jimp * wb, ny * jimp * wb, px - b.x, py - b.y)
				a.note_hit(px - a.x, py - a.y, jimp * wa)
				b.note_hit(px - b.x, py - b.y, jimp * wb)
				if rc:
					rc.report_contact(a, b, nx, ny, jimp * wa, jimp * wb)
				if hear_impacts:
					_heard(px, py, jimp, 1, a.id, b.id)
				if brain and jimp > 1.0:
					brain.contact(a, b, nx, ny)
				if (a.is_player or b.is_player) and jimp > 2.5 and clock - last_contact > 1.0:
					last_contact = clock
					log_event("Contact with %s!" % (b.name if a.is_player else a.name), "bad")

## One hit for the sound (impacts). Capped, in case whoever listens stops emptying the list.
func _heard(x: float, y: float, dv: float, kind: int, id_a: int, id_b: int) -> void:
	if impacts.size() >= IMPACT_STRIDE * 1024:
		return
	impacts.append(x)
	impacts.append(y)
	impacts.append(dv)
	impacts.append(kind)
	impacts.append(id_a)
	impacts.append(id_b)

## How far a car can be pushed along (ux, uy) before its lateral limit (barrier / run-off edge).
func room(car: RaceCar, ux: float, uy: float) -> float:
	if external_player and car.is_player:
		return INF # the host's world holds it (the open world's buildings and fences), not this track's walls
	var tr := track
	var un := ux * tr.sample(tr.NX, car.s) + uy * tr.sample(tr.NY, car.s)
	if absf(un) < 0.2:
		return INF
	var lo: float
	var hi: float
	if car.control == "free":
		tr.limits_into(car.s)
		lo = tr.lim_lo
		hi = tr.lim_hi
	else:
		hi = tr.half_at(car.s) + tr.cfg.runoff - 1.0
		lo = -hi
	var r := (hi - car.d) / un if un > 0.0 else (car.d - lo) / -un
	return maxf(0.0, r)

func shove(car: RaceCar, dx: float, dy: float) -> void:
	if external_player and car.is_player:
		car.x += dx
		car.y += dy
		return
	var tr := track
	if car.control == "free":
		car.x += dx
		car.y += dy
		tr.project_into(car.x, car.y, car.s)
		tr.limits_into(car.s)
		var pd := tr.proj_d
		var d := clampf(pd, tr.lim_lo, tr.lim_hi)
		if d != pd:
			car.x += tr.sample(tr.NX, car.s) * (d - pd)
			car.y += tr.sample(tr.NY, car.s) * (d - pd)
		car.d = d
		return
	var lim := tr.half_at(car.s) + tr.cfg.runoff - 1.0
	car.d = clampf(car.d + dx * tr.sample(tr.NX, car.s) + dy * tr.sample(tr.NY, car.s), -lim, lim)
	move_s(car, dx * tr.sample(tr.TX, car.s) + dy * tr.sample(tr.TY, car.s))
	tr.pos_into(car.s, car.d)
	car.x = tr.pos_x
	car.y = tr.pos_y

func kick(car: RaceCar, ix: float, iy: float, rx: float, ry: float) -> void:
	if car.control == "free":
		car.class_phys.kick(car, ix, iy, rx, ry)
		return
	var tr := track
	car.v = maxf(0.0, car.v + ix * tr.sample(tr.TX, car.s) + iy * tr.sample(tr.TY, car.s))
	car.d_kick += ix * tr.sample(tr.NX, car.s) + iy * tr.sample(tr.NY, car.s)
	car.vx = cos(car.heading) * car.v
	car.vy = sin(car.heading) * car.v

## Nudge the field's pace a little towards the player's, scaled by difficulty: bots that have broken
## clear ease off a fraction, bots that have fallen behind push a little harder. Small and slow enough
## that it never overturns a real pace difference — it only takes the sting out of a single mistake.
func rubber_band(dt: float) -> void:
	var band: float = float(diff_params.get("band", 0.0))
	var p := player
	if not band or phase != "racing" or p.dnf:
		return
	var L := track.L
	var v_avg: float = L / cal.T0
	var pp := p.lap * L + p.s
	for c in cars:
		if c.is_player:
			continue
		if c.dnf or c.finished or c.mode != "race":
			c.pace_scale = 1.0
			continue
		var gap_sec := (c.lap * L + c.s - pp) / v_avg
		var over := clampf((absf(gap_sec) - 5.0) / 20.0, 0.0, 1.0)
		var want := 1.0 - signf(gap_sec) * band * over
		c.pace_scale = c.pace_scale + clampf(want - c.pace_scale, -dt * 0.04, dt * 0.04)

# ---------------- ordering + results ----------------
func _order_key(c: RaceCar) -> float:
	var L := track.L
	if c.dnf:
		return -1e12 + c.lap * L + c.s
	if c.finished:
		return c.finish_lap * L + L - 1.0 - c.finish_order * 1e-3
	if not _start_run.is_empty():
		return c.lap * L + c.s - float(_start_run.get(c, 0.0)) # a drag race: the distance run from the car's own spot
	return c.lap * L + c.s

## Runs every physics tick (120/s), so this sorts `order` in place instead of the
## cars.duplicate() + _stable_sort() combo, which allocated a fresh array, a fresh
## index Dictionary, and two fresh closures every single tick. `cars` never changes
## after the grid is built, and car order only shifts a little tick to tick, so a plain
## insertion sort over the persistent `order` array settles in close to O(n).
func update_order() -> void:
	for c in order:
		c._order_key = _order_key(c)
	for i in range(1, order.size()):
		var cur: RaceCar = order[i]
		var cur_key: float = cur._order_key
		var cur_idx: int = cur._order_idx
		var j := i - 1
		while j >= 0:
			var oj: RaceCar = order[j]
			var oj_key: float = oj._order_key
			if oj_key > cur_key or (oj_key == cur_key and oj._order_idx < cur_idx):
				break
			order[j + 1] = oj
			j -= 1
		order[j + 1] = cur
	for i in order.size():
		order[i].pos = i + 1

# ---------------- campaign missions (RaceSettings.knockout, finish_distance, drift_score) ----------------
## A drag race: the field lines up two abreast in rows, every car's run measured from its own spot.
func _drag_grid() -> void:
	var tr := track
	for k in cars.size():
		var car: RaceCar = cars[k]
		car.s = -(9.0 + (k / 2) * 8.0)
		car.d = (-1.0 if k % 2 == 0 else 1.0) * minf(2.0, tr.half * 0.5)
		var p := tr.pos(car.s, car.d)
		car.x = p[0]
		car.y = p[1]
		car.heading = tr.heading(car.s)
		_start_run[car] = car.s

## How far a car has run from its grid spot (a drag race), m.
func run_distance(car: RaceCar) -> float:
	return car.lap * track.L + car.s - float(_start_run.get(car, 0.0))

## An A->B sprint (s.sprint): metres from its start line A to its finish line B.
func sprint_length() -> float:
	return (s.stage_to if s.stage_to > s.stage_from else s.stage_to + track.L) - s.stage_from

## How far a car is past a sprint's start line A, m (negative on the grid).
func sprint_run(car: RaceCar) -> float:
	return car.lap * track.L + car.s - s.stage_from

## The car a knockout drops next: the last one still running (null when there is none).
func knockout_zone() -> RaceCar:
	for i in range(order.size() - 1, -1, -1):
		var c: RaceCar = order[i]
		if not c.dnf and not c.finished:
			return c
	return null

func _running_count() -> int:
	var n := 0
	for c in cars:
		if not c.dnf and not c.finished:
			n += 1
	return n

## The leader has completed lap `lap`: the last running car is out (cleared off the track at once).
func _knock_out(lap: int) -> void:
	if _running_count() <= 2:
		return # the final: the two left race to the flag
	var victim := knockout_zone()
	if victim == null or victim == order[0]:
		return
	victim.dnf = true
	victim.dnf_reason = "Knocked out on lap %d" % lap
	victim.recovered = true # off the track at once: no wreck to dodge, no yellow flag
	victim.pit_request = false
	victim.vx = 0.0
	victim.vy = 0.0
	victim.v = 0.0
	knocked_out.append({"car": victim, "lap": lap, "t": race_time})
	_mark_out(victim)
	log_event("You are knocked out!" if victim.is_player else "%s is knocked out" % victim.name, "bad" if victim.is_player else "warn")

func _mark_out(car: RaceCar) -> void:
	if not out_order.has(car):
		out_order[car] = out_order.size() + 1

func _mission_rules(dt: float) -> void:
	if s.knockout:
		for c in cars:
			if c.dnf and not out_order.has(c):
				_mark_out(c) # crashed or out of fuel: out at that moment, like a knock-out
		if not winner and cars.size() > 1 and _running_count() == 1:
			var last := knockout_zone() # everyone else is out: the last car standing wins
			winner = last
			finish(last)
	if s.finish_distance > 0.0:
		for c in cars:
			if c.finished or c.dnf or (external_player and c.is_player):
				continue
			var over := run_distance(c) - s.finish_distance
			if over < 0.0:
				continue
			if not winner:
				winner = c
			finish(c)
			# the line was crossed part-way through the tick
			c.finish_time = race_time - minf(dt, over / maxf(1.0, absf(c.speed) if c.control == "free" else c.v))
	if s.sprint:
		var length := sprint_length()
		for c in cars:
			if c.finished or c.dnf:
				continue
			var over := sprint_run(c) - length
			if over < 0.0:
				continue
			if not winner:
				winner = c
			finish(c)
			c.finish_time = race_time - minf(dt, over / maxf(1.0, absf(c.speed) if c.control == "free" else c.v))
	if drift:
		drift.tick(self, player, dt)

## Final classification: [{pos, car, laps, total, gap, status}].
func results() -> Array:
	var rows := []
	for c in cars:
		rows.append({"car": c, "laps": c.finish_lap if c.finished else c.lap,
			"total": c.finish_time + c.penalty if c.finish_time != null else null})
	var before := func(a: Dictionary, b: Dictionary) -> bool:
		if a.car.dnf != b.car.dnf:
			return not a.car.dnf
		if a.car.dnf and not out_order.is_empty():
			# a knockout ranks the cars that left in reverse: the last one out is the best of them
			return int(out_order.get(a.car, 0)) > int(out_order.get(b.car, 0))
		if b.laps != a.laps:
			return a.laps > b.laps
		if a.total != null and b.total != null:
			return a.total < b.total
		if a.total != null:
			return true
		if b.total != null:
			return false
		return a.car.s > b.car.s
	_stable_sort(rows, before)
	var win: Dictionary = rows[0]
	var out := []
	for i in rows.size():
		var r: Dictionary = rows[i]
		var gap := ""
		if i > 0:
			if r.laps < win.laps and not s.sprint: # (a sprint's line A may lie either side of the track's line)
				var dl: int = win.laps - r.laps
				gap = "+%d lap%s" % [dl, "s" if dl > 1 else ""]
			elif r.total != null and win.total != null:
				gap = "+%.3f" % (r.total - win.total)
		var status := ""
		if r.car.dnf:
			status = "DNF — " + r.car.dnf_reason
		elif r.car.running:
			status = "Not classified (still running)"
		out.append({"pos": i + 1, "car": r.car, "laps": r.laps, "total": r.total, "gap": gap, "status": status})
	return out

# ---------------- player pit-wall controls ----------------
func player_toggle_pit() -> void:
	var p := player
	if p.mode == "pit" or p.finished or s.qualifying or not s.pits_enabled:
		return
	p.pit_request = not p.pit_request
	if not p.service:
		p.service = default_service(p)
	log_event("Pit request confirmed — box at the end of this lap" if p.pit_request else "Pit request cancelled", "box")

func player_cycle_compound(dir: int) -> void:
	var p := player
	if not s.pits_enabled or (p.mode == "pit" and p.pit.phase != "in"):
		return
	if not p.service:
		p.service = default_service(p)
	var list := ["S", "M", "H", "W", null]
	var i := list.find(p.service.c)
	var c = list[posmod(i + dir, list.size())]
	p.service = make_service(p, c, p.service.fuel_target)
	p.service_edited = true

func player_adjust_fuel(delta: float) -> void:
	var p := player
	if not s.pits_enabled or not rules.refuel or (p.mode == "pit" and p.pit.phase != "in"):
		return
	if not p.service:
		p.service = default_service(p)
	p.service = make_service(p, p.service.c, clampf(p.service.fuel_target + delta, 0.0, spec.tank))
	p.service_edited = true

func player_replan() -> void:
	if not s.pits_enabled:
		return
	var p := player
	p.plan_stale = true
	p.service_edited = false
	var rem := R - (p.lap + 1)
	if timed and not winner:
		rem = maxi(rem, _timed_laps_after(p))
	if rem <= 0:
		return
	var opts := strategy.plan(plan_opts({
		"laps": rem, "wet": weather.wet, "max_stops": 4,
		"current": {"c": p.tyre.c, "wear": p.tyre.wear, "fuel": p.fuel, "mask": p.used_mask, "stops_done": p.stops},
	}))
	if not opts.size():
		log_event("Strategist: no valid plan found from here", "bad")
		return
	_replace_plan(p, opts[0], p.lap + 1 - p.stint_start_lap)
	p.plan_stale = false
	p.plan_wet = weather.wet
	p.service = default_service(p)
	var nxt = p.plan[p.stint_idx + 1] if p.stint_idx + 1 < p.plan.size() else null
	if nxt:
		log_event("Strategist: box after lap %d for %s" % [p.stint_start_lap + p.plan[p.stint_idx].laps, tyres.compounds[nxt.c].display_name], "box")
	else:
		log_event("Strategist: no more stops, bring it home", "box")

func set_autopilot(on: bool) -> void:
	var p := player
	if p.finished or p.mode == "pit":
		return
	p.autopilot = on
	if on:
		p.control = "rail"
		p.v = maxf(0.0, p.vx * cos(p.heading) + p.vy * sin(p.heading))
		p.d_kick = 0.0
		p.lat_v = 0.0
	else:
		to_free(p)

## Lap the player's next planned stop is after (1-based), or -1.
func player_next_stop_lap() -> int:
	if not s.pits_enabled:
		return -1
	var p := player
	if p.stint_idx >= p.plan.size() - 1:
		return -1
	return p.stint_start_lap + p.plan[p.stint_idx].laps

static func fmt_time(t) -> String:
	if t == null or not is_finite(t):
		return "—"
	var m := int(floorf(t / 60.0))
	var sec: float = t - m * 60
	if m > 0:
		return "%d:%s" % [m, ("%.3f" % sec).lpad(6, "0")]
	return "%.3f" % sec
