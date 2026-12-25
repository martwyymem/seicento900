## The waypoint/map marker maths (MapMarker): minimap projection (ahead, behind, left/right, rotated),
## the rim clamp for markers beyond the minimap, the big map's pixel <-> metre round trip, keeping a
## placed waypoint inside the play area, and the HUD replacing (not stacking) the waypoint marker.
extends RefCounted

var completed := false
const SZ := Vector2(250, 250)

func run() -> Array:
	var errors: Array[String] = []
	_check_projection(errors)
	_check_rim(errors)
	_check_big_map(errors)
	_check_inside(errors)
	_check_race_minimap(errors)
	await _check_hud(errors, Engine.get_main_loop() as SceneTree)
	await _check_disc_clamp(errors, Engine.get_main_loop() as SceneTree)
	completed = true
	return errors

static func _near(a: Vector2, b: Vector2, e := 0.01) -> bool:
	return a.distance_to(b) <= e

func _check_projection(errors: Array[String]) -> void:
	var car := Vector2(1000, 2000)
	# heading east (0 rad; +y is south): ahead is up, the car's right (south) is right, behind is down
	var cases := [
		["ahead", Vector2(100, 0), 0.0, Vector2(125, 125 - 125 * 100.0 / 250.0)],
		["behind", Vector2(-100, 0), 0.0, Vector2(125, 125 + 125 * 100.0 / 250.0)],
		["right", Vector2(0, 100), 0.0, Vector2(125 + 125 * 100.0 / 250.0, 125)],
		["left", Vector2(0, -100), 0.0, Vector2(125 - 125 * 100.0 / 250.0, 125)],
		# heading south (PI/2): ahead is +y, its right-hand side is west
		["ahead facing south", Vector2(0, 100), PI * 0.5, Vector2(125, 125 - 125 * 100.0 / 250.0)],
		["right facing south", Vector2(-100, 0), PI * 0.5, Vector2(125 + 125 * 100.0 / 250.0, 125)],
		["behind facing north", Vector2(0, 100), -PI * 0.5, Vector2(125, 125 + 125 * 100.0 / 250.0)],
		["on the car", Vector2.ZERO, 1.234, Vector2(125, 125)]]
	for c in cases:
		var got := MapMarker.mini_xy(car + c[1], car, c[2], 250.0, SZ)
		if not _near(got, c[3]):
			errors.append("minimap %s: %s, expected %s" % [c[0], got, c[3]])
	# turning the car turns the map: a marker 100 m ahead stays at the same pixel at any heading
	for h in [0.3, 1.9, -2.5, 3.0]:
		var f := Vector2(cos(h), sin(h))
		if not _near(MapMarker.mini_xy(car + f * 100.0, car, h, 250.0, SZ), Vector2(125, 75)):
			errors.append("a marker dead ahead drifts at heading %s" % h)
	# a zero or negative radius does not blow up
	var z := MapMarker.mini_xy(car + Vector2(50, 0), car, 0.0, 0.0, SZ)
	if not (is_finite(z.x) and is_finite(z.y)):
		errors.append("a zero minimap radius gives %s" % z)

func _check_rim(errors: Array[String]) -> void:
	var inside := MapMarker.rim_clamp(Vector2(125, 60), SZ)
	if inside.edge or inside.pos != Vector2(125, 60):
		errors.append("a marker inside the rim is left alone: %s" % [inside])
	var out := MapMarker.rim_clamp(Vector2(125 + 1000, 125 - 1000), SZ)
	var lim := SZ.x * 0.44
	if not out.edge or absf((out.pos as Vector2).distance_to(SZ * 0.5) - lim) > 0.01:
		errors.append("a far marker lands on the rim circle (%f): %s" % [lim, out])
	if not _near(out.dir, Vector2(1, -1).normalized(), 0.001):
		errors.append("the rim marker keeps its direction: %s" % out.dir)
	# on the boundary stays put; just past it is pulled in
	if MapMarker.rim_clamp(Vector2(125 + lim, 125), SZ).edge:
		errors.append("a marker exactly on the rim is not an edge marker")
	if not MapMarker.rim_clamp(Vector2(125 + lim + 1.0, 125), SZ).edge:
		errors.append("a marker 1 px past the rim is an edge marker")
	var centre := MapMarker.rim_clamp(SZ * 0.5, SZ)
	if centre.edge or not is_finite((centre.dir as Vector2).x):
		errors.append("a marker at the centre has a finite direction: %s" % [centre])
	# the waypoint far behind the car (the camera/minimap looks forward): clamped to the bottom of the rim
	var car := Vector2(0, 0)
	var behind := MapMarker.rim_clamp(MapMarker.mini_xy(Vector2(-5000, 0), car, 0.0, 250.0, SZ), SZ)
	if not behind.edge or (behind.pos as Vector2).y <= SZ.y * 0.5 or absf((behind.pos as Vector2).x - SZ.x * 0.5) > 0.5:
		errors.append("a waypoint straight behind clamps to the bottom of the rim: %s" % [behind])

func _check_big_map(errors: Array[String]) -> void:
	var sz := Vector2(1600, 900)
	var centre := Vector2(-300, 1200)
	for aspect in [1.0, 16.0 / 9.0, 21.0 / 9.0]:
		for p in [Vector2(0, 0), Vector2(-2500, 3000), Vector2(4000, -900)]:
			var q := MapMarker.big_xy(p, centre, 3200.0, aspect, sz)
			var back := MapMarker.big_world(q, centre, 3200.0, aspect, sz)
			if not _near(back, p, 0.01):
				errors.append("big map round trip at aspect %.2f: %s -> %s -> %s" % [aspect, p, q, back])
	if not _near(MapMarker.big_xy(centre, centre, 3200.0, 1.78, sz), sz * 0.5):
		errors.append("the map centre sits mid-screen")
	if not _near(MapMarker.big_xy(centre + Vector2(0, 3200), centre, 3200.0, 1.78, sz), Vector2(800, 900)):
		errors.append("`radius` metres south is the bottom edge")
	if not _near(MapMarker.big_xy(centre + Vector2(3200 * 1.78, 0), centre, 3200.0, 1.78, sz), Vector2(1600, 450)):
		errors.append("`radius * aspect` metres east is the right edge")

func _check_inside(errors: Array[String]) -> void:
	var poly := PackedVector2Array([Vector2(0, 0), Vector2(1000, 0), Vector2(1000, 500), Vector2(500, 1000), Vector2(0, 500)])
	if MapMarker.keep_inside(Vector2(300, 300), poly) != Vector2(300, 300):
		errors.append("a waypoint inside the play area stays where it was put")
	for far in [Vector2(3000, 200), Vector2(-400, -400), Vector2(900, 900), Vector2(500, 5000)]:
		var q := MapMarker.keep_inside(far, poly)
		if not TownMap.inside(q, poly):
			errors.append("%s lands at %s, outside the play area" % [far, q])
		# and it is the nearest edge, not somewhere arbitrary
		if q.distance_to(far) > far.distance_to(Vector2(500, 400)) + 0.1:
			errors.append("%s moved further than the centre would be: %s" % [far, q])
	# Vertex-collinear horizontal rays (exact vertex Y = 500): inside stays put, outside is pulled inside
	# without Geometry2D.is_point_in_polygon's corner-ray miscount.
	for p_in in [Vector2(300, 500), Vector2(500, 500)]:
		if MapMarker.keep_inside(p_in, poly) != p_in:
			errors.append("vertex-collinear interior point %s should stay unchanged, got %s" % [p_in, MapMarker.keep_inside(p_in, poly)])
	for p_out in [Vector2(-200, 500), Vector2(1200, 500)]:
		var q := MapMarker.keep_inside(p_out, poly)
		if q == p_out or not TownMap.inside(q, poly):
			errors.append("vertex-collinear exterior point %s should be pulled inside, got %s" % [p_out, q])
	# Concave polygon with a reflex vertex at y = 700: horizontal rays grazing the peak classify accurately
	var notch := PackedVector2Array([
		Vector2(0, 0), Vector2(1000, 0), Vector2(1000, 1000),
		Vector2(600, 1000), Vector2(500, 700), Vector2(400, 1000), Vector2(0, 1000),
	])
	for p_in in [Vector2(200, 700), Vector2(800, 700)]:
		if MapMarker.keep_inside(p_in, notch) != p_in:
			errors.append("reflex-vertex collinear interior point %s should stay unchanged, got %s" % [p_in, MapMarker.keep_inside(p_in, notch)])
	for p_out in [Vector2(-200, 700), Vector2(1200, 700), Vector2(500, 705)]:
		var q := MapMarker.keep_inside(p_out, notch)
		if q == p_out or not TownMap.inside(q, notch):
			errors.append("reflex-vertex exterior point %s should be pulled inside, got %s" % [p_out, q])
	if MapMarker.keep_inside(Vector2(9, 9), PackedVector2Array()) != Vector2(9, 9):
		errors.append("no outline: the waypoint is left alone")

## Race minimap zoom choice, heading-up car-below-centre projection/transform, and polyline culling.
func _check_race_minimap(errors: Array[String]) -> void:
	# Speed-based zoom: clamped to [400, 1500] m and shows ~RACE_LOOK_SECS of road ahead in the middle range
	var z0 := MapMarker.race_zoom_span(0.0)
	var z_slow := MapMarker.race_zoom_span(25.0)
	var z_mid := MapMarker.race_zoom_span(60.0)
	var z_fast := MapMarker.race_zoom_span(92.0)
	var z_extreme := MapMarker.race_zoom_span(250.0)
	if absf(z0 - MapMarker.RACE_ZOOM_MIN) > 0.01 or absf(z_slow - MapMarker.RACE_ZOOM_MIN) > 0.01:
		errors.append("low speed zoom should clamp to %.0f m, got %.1f / %.1f" % [MapMarker.RACE_ZOOM_MIN, z0, z_slow])
	if absf(z_extreme - MapMarker.RACE_ZOOM_MAX) > 0.01:
		errors.append("extreme speed zoom should clamp to %.0f m, got %.1f" % [MapMarker.RACE_ZOOM_MAX, z_extreme])
	if not (z_mid > z_slow and z_fast > z_mid and z_fast < z_extreme):
		errors.append("zoom span should grow smoothly with speed: %.1f < %.1f < %.1f < %.1f" % [z_slow, z_mid, z_fast, z_extreme])
	var ahead_secs := (z_fast * MapMarker.RACE_CAR_Y_FRAC) / 92.0
	if absf(ahead_secs - MapMarker.RACE_LOOK_SECS) > 0.1:
		errors.append("at 92 m/s minimap should show %.1f s ahead, got %.2f s" % [MapMarker.RACE_LOOK_SECS, ahead_secs])
	# Car-below-centre projection and exact affine transform equivalence
	var sz := Vector2(214.0, 214.0)
	var car := Vector2(1250.0, -840.0)
	var yfrac := MapMarker.RACE_CAR_Y_FRAC
	var radius := z_fast * 0.5
	for h in [0.0, 0.7, PI * 0.5, -2.1, PI]:
		var xf := MapMarker.mini_xform(car, h, radius, sz, yfrac)
		var car_px := xf * car
		var want_car := Vector2(sz.x * 0.5, sz.y * yfrac)
		if not _near(car_px, want_car, 0.02):
			errors.append("car should sit below centre at %s (h=%.2f), got %s" % [want_car, h, car_px])
		var fwd := Vector2(cos(h), sin(h))
		var ahead_edge := xf * (car + fwd * (z_fast * yfrac))
		if absf(ahead_edge.y) > 0.05 or absf(ahead_edge.x - sz.x * 0.5) > 0.05:
			errors.append("point %.0f m ahead should land at top centre (h=%.2f), got %s" % [z_fast * yfrac, h, ahead_edge])
		for off: Vector2 in [Vector2(150, 0), Vector2(-80, 220), Vector2(400, -350)]:
			var p: Vector2 = car + off
			var via_fn := MapMarker.mini_xy_offset(p, car, h, radius, sz, yfrac)
			var via_xf: Vector2 = xf * p
			if not _near(via_fn, via_xf, 0.02):
				errors.append("mini_xform mismatch at h=%.2f off=%s: %s vs %s" % [h, off, via_xf, via_fn])
	# Ribbon culling drops far segments while keeping local points with clean overlap
	var line := PackedVector2Array()
	for i in 200:
		line.append(Vector2(i * 50.0, 0.0))
	var xf0 := MapMarker.mini_xform(Vector2(5000.0, 0.0), 0.0, 300.0, sz, yfrac)
	var runs := RaceHud._cull_world_ribbon(line, Vector2(5000.0, 0.0), 350.0, xf0)
	if runs.size() != 1 or runs[0].size() < 10 or runs[0].size() > 25:
		errors.append("ribbon cull should keep only the local window, got %d run(s) sizes %s" % [runs.size(), runs.map(func(r): return r.size())])

## Changing the waypoint replaces its marker; the HUD keeps one waypoint, and every marker has a place.
func _check_hud(errors: Array[String], tree: SceneTree) -> void:
	var hud := OpenWorldHud.new()
	hud.size = Vector2(1600, 900)
	tree.root.add_child(hud)
	await tree.process_frame
	var events := [{"pos": Vector2(100, 100), "color": Color.ORANGE, "label": "1. Fiat"}]
	for wp in [Vector2(5, 5), Vector2(900, -300), Vector2(-60000, 9000)]:
		hud.set_markers(events + [{"pos": wp, "color": OpenWorldHud.PURPLE, "label": "WAYPOINT", "kind": "waypoint", "info": "Your waypoint"}])
		hud.car_pos = Vector2(10, 10)
		hud.car_heading = 2.0
		hud.overlay.set_meta("radius", 250.0)
		hud.overlay.size = Vector2(250, 250)
		hud.overlay.queue_redraw() # (draws without errors even for a marker far off the map)
		await tree.process_frame
		var pins := hud.markers.filter(func(m: Dictionary) -> bool: return m.get("kind", "") == "waypoint")
		if pins.size() != 1 or pins[0].pos != wp:
			errors.append("the HUD keeps exactly the latest waypoint (%s): %s" % [wp, pins])
	hud.free()

## Every drawn satnav element (stage, mission, live event, waypoint, nearby & routed POIs, the North "N" badge,
## edge arrows and the GPS route) stays strictly inside the inner bezel of the neon ring at every zoom, heading
## and window aspect — even with markers placed kilometres away in every direction.
func _check_disc_clamp(errors: Array[String], tree: SceneTree) -> void:
	var car := Vector2(400.0, -300.0)
	var ms := []
	# 16 compass directions, mixing stage, mission, live, waypoint, and POIs at near, rim-edge and far distances
	for k in 16:
		var ang := TAU * float(k) / 16.0
		var dir := Vector2(cos(ang), sin(ang))
		var dist: float = [120.0, 210.0, 245.0, 1200.0, 8000.0][k % 5]
		var kind: String = ["", "mission", "live", "poi", "poi"][k % 5]
		var m := {"pos": car + dir * dist, "color": Color.ORANGE, "label": "m%d" % k, "kind": kind}
		if kind == "poi":
			m["shape"] = "diamond" if k % 2 == 0 else "square"
			m["unknown"] = k % 4 == 3
			m["routed"] = false
		ms.append(m)
	# far waypoint + far routed POI + close rim-edge POI + long GPS route leaving the disc
	ms.append({"pos": car + Vector2(-9500.0, 3200.0), "color": OpenWorldHud.PURPLE, "label": "WAYPOINT", "kind": "waypoint"})
	ms.append({"pos": car + Vector2(6400.0, -4800.0), "color": Poi.KINDS[Poi.TRAP].color, "label": "Trap", "kind": "poi",
		"shape": "diamond", "unknown": false, "routed": true})
	var route := PackedVector2Array([
		car + Vector2(-400.0, -400.0), car, car + Vector2(180.0, 40.0),
		car + Vector2(900.0, 220.0), car + Vector2(4000.0, -1500.0),
	])
	var canvases: Array[Vector2] = [Vector2(1600, 900), Vector2(1231, 692), Vector2(1440, 1080), Vector2(2520, 1080)]
	var zooms := [170.0, 250.0, 330.0]
	var headings := [0.0, 0.73, PI * 0.5, -2.15, PI]
	for canvas in canvases:
		var host := Control.new()
		host.size = canvas
		tree.root.add_child(host)
		var hud := OpenWorldHud.new()
		host.add_child(hud)
		hud.set_markers(ms)
		hud.set_route(route)
		await tree.process_frame
		hud._layout()
		var sz := hud.minimap.size
		if sz.x < 100.0 or absf(sz.x - sz.y) > 1.0:
			errors.append("satnav at %s is not a square disc: %s" % [canvas, sz])
		var test_sizes: Array[Vector2] = [sz, Vector2(sz.x, sz.x * 0.8)]
		for tsz in test_sizes:
			for radius in zooms:
				for h in headings:
					hud.car_pos = car
					hud.car_heading = h
					var plan := hud.minimap_draw_plan(tsz, radius)
					var c: Vector2 = plan.centre
					var inner_r: float = plan.inner_r
					var items: Array = plan.items
					if items.is_empty():
						errors.append("satnav plan had no markers at %s r=%.0f h=%.2f" % [tsz, radius, h])
					var saw_edge := false
					for it: Dictionary in items:
						var q: Vector2 = it.pos
						var outer_r: float = it.outer_r
						var tip: Vector2 = it.tip
						if q.distance_to(c) + outer_r > inner_r + 0.05:
							errors.append("satnav marker '%s' exceeds inner ring (%.1f + %.1f > %.1f) at %s r=%.0f h=%.2f" % [
								it.marker.get("label", "?"), q.distance_to(c), outer_r, inner_r, tsz, radius, h])
						if tip.distance_to(c) > inner_r + 0.05:
							errors.append("satnav edge arrow '%s' exceeds inner ring (%.1f > %.1f) at %s r=%.0f h=%.2f" % [
								it.marker.get("label", "?"), tip.distance_to(c), inner_r, tsz, radius, h])
						if bool(it.edge):
							saw_edge = true
					if not saw_edge:
						errors.append("far markers were not clamped to the rim at %s r=%.0f h=%.2f" % [tsz, radius, h])
					var nd: Dictionary = plan.north
					if (nd.pos as Vector2).distance_to(c) + float(nd.outer_r) > inner_r + 0.05:
						errors.append("satnav North badge exceeds inner ring (%.1f + %.1f > %.1f) at %s h=%.2f" % [
							(nd.pos as Vector2).distance_to(c), float(nd.outer_r), inner_r, tsz, h])
					var rhw: float = plan.route_half_w
					for run: PackedVector2Array in plan.route_runs:
						for v in run:
							if v.distance_to(c) + rhw > inner_r + 0.05:
								errors.append("satnav route vertex exceeds inner ring (%.1f + %.1f > %.1f) at %s r=%.0f h=%.2f" % [
									v.distance_to(c), rhw, inner_r, tsz, radius, h])
		# also exercise _draw_minimap_overlay end-to-end
		hud.overlay.set_meta("radius", 250.0)
		hud.overlay.queue_redraw()
		await tree.process_frame
		host.free()
