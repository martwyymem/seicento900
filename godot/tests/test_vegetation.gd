## Open-world vegetation: wheat and maize stand in the fields the land map paints, grass and flowers on the plain
## ground, nothing on a road, and the cells around a moving camera are planted and freed.
extends RefCounted

var completed := false

func run() -> Array:
	var errors: Array[String] = []
	var map := TownMap.load_map("brzeszcze")
	var veg: Node3D = preload("res://scripts/world/vegetation.gd").new()
	if map == null or not veg.setup(map):
		errors.append("vegetation could not set up (map, land map or roadside.glb missing)")
		veg.free()
		completed = true
		return errors
	for kind in ["GrassPatch", "GrassPatchLow", "WheatPatch", "WheatPatchLow", "WheatFar", "Corn", "CornFar", "Flower", "BushCluster"]:
		if not veg.meshes.has(kind):
			errors.append("roadside.glb has no %s mesh (rebuild tools/blender/build_roadside.py)" % kind)
	# a wheat field and a maize field found in the land map
	var wheat := Vector2(-1640.0, -60.0)
	var wheat_ok := false
	for dx in range(-40, 41, 8):
		for dy in range(-40, 41, 8):
			if veg._crop_at(veg._px(wheat.x + dx, wheat.y + dy)) == 1:
				wheat_ok = true
	if not wheat_ok:
		errors.append("the land map shows no ripe field near the probe point (map rebaked? move the point)")
	veg.update_around(wheat)
	veg.plant_all()
	if int(veg.counts.get("WheatPatchLow", 0)) < 500:
		errors.append("only %d wheat patches around a wheat field" % int(veg.counts.get("WheatPatchLow", 0)))
	if int(veg.counts.get("WheatFar", 0)) < 100:
		errors.append("only %d far wheat tufts around a wheat field" % int(veg.counts.get("WheatFar", 0)))
	# Wola maize field: dense row-planted near Corn + far CornFar fill, with draw ranges scaling with ow_draw_scale
	var corn := Vector2(-1901.0, -2959.0)
	veg.update_around(corn)
	veg.plant_all()
	if int(veg.counts.get("Corn", 0)) < 5000:
		errors.append("only %d maize patches around Wola cornfield (expected dense rows)" % int(veg.counts.get("Corn", 0)))
	if int(veg.counts.get("CornFar", 0)) < 500:
		errors.append("only %d far maize tufts around Wola cornfield" % int(veg.counts.get("CornFar", 0)))
	var corn_r1 := _first_range(veg, "Corn")
	var cfar_r1 := _first_range(veg, "CornFar")
	veg.set_draw_scale(0.6)
	var corn_r0 := _first_range(veg, "Corn")
	var cfar_r0 := _first_range(veg, "CornFar")
	if corn_r1 <= 0.0 or corn_r0 >= corn_r1 * 0.85:
		errors.append("set_draw_scale(0.6) did not shorten Corn range (%.1f -> %.1f)" % [corn_r1, corn_r0])
	if cfar_r1 <= 0.0 or cfar_r0 >= cfar_r1 * 0.75:
		errors.append("set_draw_scale(0.6) did not shorten CornFar range (%.1f -> %.1f)" % [cfar_r1, cfar_r0])
	veg.set_draw_scale(1.0)
	# a meadow carpet: grass patches near the town's open ground, the dense ones only nearest the camera
	veg.update_around(Vector2(1500.0, -1200.0))
	veg.plant_all()
	var low := int(veg.counts.get("GrassPatchLow", 0))
	if low < 2000:
		errors.append("only %d grass patches around open ground" % low)
	if int(veg.counts.get("GrassPatch", 0)) != low:
		errors.append("the dense and sparse grass differ in patch count (%d / %d)" % [int(veg.counts.get("GrassPatch", 0)), low])
	# nothing stands on a road or a pavement (the blurred land map let grass over road edges and dirt tracks): at the
	# festival field's track and along ul. Bór, where it was seen
	var on_road := 0
	var checked := 0
	veg.record = true
	for spot in ["festival", "bor_stage"]:
		var sp: Array = map.spots[spot]
		veg.update_around(Vector2(sp[0], sp[1]))
		veg.plant_all()
	veg.update_around(corn)
	veg.plant_all()
	var r := _plants_on_road(veg, map)
	on_road += r[0]
	checked += r[1]
	veg.record = false
	if checked == 0 or on_road > 0:
		errors.append("%d of %d plants stand on a road or pavement" % [on_road, checked])
	veg.update_around(Vector2(1500.0, -1200.0))
	veg.plant_all()
	# Low quality draws no dense patches
	veg.set_quality(0)
	veg.update_around(Vector2(1500.0, -1200.0))
	veg.plant_all()
	if int(veg.counts.get("GrassPatch", 0)) != 0 or int(veg.counts.get("GrassPatchLow", 0)) < 1000:
		errors.append("Low quality: %d dense, %d sparse grass patches" % [int(veg.counts.get("GrassPatch", 0)), int(veg.counts.get("GrassPatchLow", 0))])
	# LOD handover overlap & far-fade clearance across all presets (no bare mid-range band)
	for q in veg.GRASS_QUALITY.size():
		veg.set_quality(q)
		var qd: Dictionary = veg.GRASS_QUALITY[q]
		var lod_in: Vector2 = veg.grass_mat.get_shader_parameter("lod_in")
		var lod_out: Vector2 = veg.grass_near_mat.get_shader_parameter("lod_out")
		var fade_s: float = veg.grass_mat.get_shader_parameter("fade_start")
		var fade_e: float = veg.grass_mat.get_shader_parameter("fade_end")
		if fade_e - fade_s < 18.0:
			errors.append("quality %d: grass far fade band too narrow (%.1f..%.1f)" % [q, fade_s, fade_e])
		if float(qd.near) > 0.0:
			if not (lod_in.x < lod_in.y and lod_out.x < lod_out.y):
				errors.append("quality %d: invalid LOD bands in=%s out=%s" % [q, lod_in, lod_out])
			if lod_in.y >= lod_out.y or lod_in.x >= lod_out.x:
				errors.append("quality %d: GrassPatchLow lod_in %s does not finish rising before GrassPatch lod_out %s clears" % [q, lod_in, lod_out])
			if fade_s <= lod_out.y + 4.0:
				errors.append("quality %d: grass fade_start %.1f begins too close to lod_out.y %.1f" % [q, fade_s, lod_out.y])
		else:
			if lod_in != Vector2.ZERO or lod_out != Vector2.ZERO:
				errors.append("quality %d: Low preset should not set LOD handover bands (%s / %s)" % [q, lod_in, lod_out])
		if q == 2 and fade_s < 40.0:
			errors.append("High preset: grass fade_start %.1f should hold full height past 40 m" % fade_s)
		if q == 3 and fade_s < 50.0:
			errors.append("Ultra preset: grass fade_start %.1f should hold full height past 50 m" % fade_s)
	veg.set_quality(2)
	veg.update_around(Vector2(1500.0, -1200.0))
	veg.plant_all()
	var hi_in: Vector2 = veg.grass_mat.get_shader_parameter("lod_in")
	var hi_out: Vector2 = veg.grass_near_mat.get_shader_parameter("lod_out")
	var near_end := _first_range(veg, "GrassPatch")
	var low_begin := _first_range_begin(veg, "GrassPatchLow")
	if near_end < hi_out.y + veg.CELL * veg.HALF_DIAG:
		errors.append("GrassPatch visibility_range_end %.1f clips before lod_out.y %.1f + cell diag" % [near_end, hi_out.y])
	if low_begin > maxf(0.0, hi_in.x - veg.CELL * veg.HALF_DIAG) + 0.1:
		errors.append("GrassPatchLow visibility_range_begin %.1f starts after lod_in.x %.1f - cell diag" % [low_begin, hi_in.x])
	# forward-biased queue priority: cells ahead along camera forward plant before symmetric rear cells
	var probe_p := Vector2(1500.0, -1200.0)
	var c0 := Vector2i(floori(probe_p.x / veg.CELL), floori(probe_p.y / veg.CELL))
	var cell_centre := Vector2((c0.x + 0.5) * veg.CELL, (c0.y + 0.5) * veg.CELL)
	veg.set_quality(2)
	veg.update_around(cell_centre, Vector2(1.0, 0.0))
	var fwd_idx := _queue_index(veg, veg.cell_key(c0.x + 2, c0.y))
	var back_idx := _queue_index(veg, veg.cell_key(c0.x - 2, c0.y))
	if fwd_idx < 0 or back_idx < 0 or fwd_idx >= back_idx:
		errors.append("forward priority (+X): ahead cell idx %d did not precede rear cell idx %d" % [fwd_idx, back_idx])
	veg.update_around(cell_centre, Vector2(-1.0, 0.0))
	var fwd_idx2 := _queue_index(veg, veg.cell_key(c0.x - 2, c0.y))
	var back_idx2 := _queue_index(veg, veg.cell_key(c0.x + 2, c0.y))
	if fwd_idx2 < 0 or back_idx2 < 0 or fwd_idx2 >= back_idx2:
		errors.append("forward priority re-sort (-X): ahead cell idx %d did not precede rear cell idx %d" % [fwd_idx2, back_idx2])
	veg.plant_all()
	# moving the camera frees the far cells and plants the near ones
	var before: int = veg.cells.size()
	veg.update_around(wheat + Vector2(2000.0, 0.0))
	veg.plant_all()
	if veg.cells.is_empty() or veg.cells.has(veg.cell_key(floori(wheat.x / veg.CELL), floori(wheat.y / veg.CELL))):
		errors.append("old cells were not freed or new ones not planted (%d before, %d after)" % [before, veg.cells.size()])
	veg.free()
	completed = true
	return errors

## [plants within 0.75 m of an at-grade road or on a pavement, plants checked] among the recorded plants.
static func _plants_on_road(veg, map: TownMap) -> Array:
	var on_road := 0
	var checked := 0
	for kind in ["GrassPatchLow", "Flower", "BushCluster", "Corn", "CornFar", "WheatPatchLow", "WheatFar"]:
		for o in veg.recorded.get(kind, PackedVector3Array()):
			checked += 1
			var hit: Dictionary = map.road_at(o.x, o.z, -INF, 0.75)
			if (not hit.is_empty() and float(hit.deck) < 1.0) or map.kerb_at(o.x, o.z) > 0.0:
				on_road += 1
	return [on_road, checked]

static func _first_range(veg, kind: String) -> float:
	for k in veg.cells:
		for ch in (veg.cells[k] as Node3D).get_children():
			if ch is MultiMeshInstance3D and String(ch.name) == kind:
				return (ch as MultiMeshInstance3D).visibility_range_end
	return -1.0

static func _first_range_begin(veg, kind: String) -> float:
	for k in veg.cells:
		for ch in (veg.cells[k] as Node3D).get_children():
			if ch is MultiMeshInstance3D and String(ch.name) == kind:
				return (ch as MultiMeshInstance3D).visibility_range_begin
	return -1.0

static func _queue_index(veg, key: int) -> int:
	for i in veg.queue.size():
		if int(veg.queue[i][0]) == key:
			return i
	return -1
