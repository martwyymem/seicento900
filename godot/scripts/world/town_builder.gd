## Builds the open-world town's 3D scene from TownMap: the terrain with its land map, ponds and streams, every
## street (markings, kerbs and pavements in town, bridges and embankments), the railway, the buildings with
## the roofs Polish houses have, woods and gardens of trees, lamps, signals, bus shelters, the mine's headframes,
## church spires, chimneys, parked cars, the festival and the event beacons. Each step is a separate call so the
## caller can show progress between them. Godot X = map x, Z = map y, Y = height above sea level.
class_name TownBuilder
extends RefCounted

const WORLD := preload("res://scripts/ui/race_world.gd")
const SURROUNDINGS := preload("res://scripts/ui/surroundings.gd")
const WORLD_ASSETS := preload("res://scripts/ui/world_assets.gd")
const PROP_DETAIL := preload("res://scripts/ui/prop_detail.gd")
const GROUND_SHADER := preload("res://shaders/ground.gdshader")
const ROAD_SHADER := preload("res://shaders/town_road.gdshader")
const PAVEMENT_SHADER := preload("res://shaders/pavement.gdshader")
const BUILDING_SHADER := preload("res://shaders/building.gdshader")
const FOLIAGE_SHADER := preload("res://shaders/foliage.gdshader")
const WATER_SHADER := preload("res://shaders/water.gdshader")
const VEGETATION := preload("res://scripts/world/vegetation.gd")
const TOWN_MODELS := "res://models/town.glb"
const TRAFFIC_MODELS := "res://models/traffic_cars.glb" ## tools/blender/build_traffic.py (real-car traffic LODs)
const LANDMARK_MODELS := "res://models/brzeszcze_landmarks.glb" ## tools/blender/build_brzeszcze.py
const LAND_RES := 2.5 ## metres per texel of data/world/<key>_land.png (tools/build_open_world.py)

const TERRAIN_STEP := TownMap.BED_STEP
const WATER_TESS := 20.0 ## m: longest edge of a water surface triangle (it follows the ground)
const POND_DEPTH := TownMap.POND_DEPTH ## m: the terrain sinks this far below a pond's surface (FreeCar drives on the same bed)
const TERRAIN_CHUNK := 32 ## quads per chunk side
const CHUNK := 256.0 ## m: buildings and street batches
const TREE_CHUNK := 128.0
const SMALL_CHUNK := 128.0 ## m: cells of the distance-culled small things (fences, garden beds, parked cars)
const IMPOSTOR_CHUNK := 256.0
const TREE_NEAR := 380.0 ## m: full tree meshes this far, impostors beyond
const TREE_FAR := 1800.0
const BUILDING_RANGE := 2400.0 ## m: building chunk cull distance at draw scale 1
var _ranged: Array = [] ## [instance, its range at draw scale 1] for set_draw_scale
var _tree_shadow_proxies: Array[MultiMeshInstance3D] = [] ## 60-tri shadow-only near-tree proxies (hidden on Low preset)
var _tree_impostors: Array[MultiMeshInstance3D] = [] ## far tree cards (visibility_range_begin tracks draw_scale)
var _impostor_mat: StandardMaterial3D
var draw_scale := 1.0
const ROAD_LIFT := TownMap.ROAD_LIFT ## streets sit this far over the ground (TownMap.road_lift): the car rides on it, and the bigger road wins at a junction
const KERB_H := TownMap.KERB_H
const PAVEMENT_W := TownMap.PAVEMENT_W
const VERGE_W := 1.2 ## m: the grass slope from a pavement's outer edge down to the lawn
const HEADFRAME_SHAFT := 10.1 ## m from town.glb's Headframe origin forward (-Z) to its shaft

## Building palettes (sRGB): Polish plaster, brick and roofing
const HOUSE_WALLS := ["#ece2c8", "#e3d3ae", "#efe6b8", "#e8c9a8", "#f0eee6", "#d2cfc6", "#cddcbc", "#e5bba2",
	"#dcbd7c", "#d8d2c4", "#f2dcc0", "#e9e3d3"]
const HOUSE_ROOFS := ["#8f3f2a", "#6b3e2e", "#4a4d52", "#36393d", "#3f4a3d", "#a5523a", "#5a3a2c", "#7a2e22"]
const FLATS_WALLS := ["#efe6d2", "#f3e1b8", "#e9d6c0", "#dfe8cf", "#f4eab0", "#efd2c4", "#ece8dc", "#e6dccb"] ## the bloki, repainted warm
const INDUSTRIAL_WALLS := ["#c9ccd0", "#aeb4b8", "#8d9ba6", "#d8dadc", "#b8b09c", "#8e4b3a", "#9a5840"]
const INDUSTRIAL_ROOFS := ["#7a7f84", "#8a8e92", "#6a6e72", "#5c4a3f"]
const KIND_CODE := {"house": 0, "flats": 1, "commercial": 7, "public": 1, "industrial": 2, "garage": 3, "shed": 3,
	"farm": 4, "church": 5}
const CAR_PAINTS := ["#c62828", "#f5f5f5", "#1e3a5f", "#2e7d32", "#9e9e9e", "#212121", "#f9a825", "#5d4037",
	"#1565c0", "#ad1457", "#b0bec5", "#e65100", "#00695c", "#8d6e63"]

var map: TownMap
var root: Node3D
var assets: RefCounted
var wet_materials: Array[ShaderMaterial] = []
var night_materials: Array[ShaderMaterial] = []
var lamp_material: StandardMaterial3D ## street lamp heads, glowing after dark
var window_glow := 0.0
var lamp_spots := PackedVector3Array() ## lamp head positions, for the pool of real lights
var lamp_dirs := PackedVector3Array()
const LAMP_RANGE := 600.0 ## m: street lamps draw this far (a 8.6 m pole is under a degree tall beyond it); 4,500 of them
const LAMP_CELL := 64.0 ## m: cells of the lamp lookup (lamps_near)
var _lamp_cells := {} ## Vector2i cell -> PackedInt32Array of indices into lamp_spots
var beacon_nodes := {} ## spot name -> Node3D
var festival_pos := Vector3.ZERO
var festival: FestivalDressing
var crossing_points: Array = [] ## [Vector2 position, road index] where a street crosses the railway at grade
var models := {} ## town.glb meshes by object name

func _init(town: TownMap, parent: Node3D) -> void:
	map = town
	root = parent
	assets = WORLD_ASSETS.new()
	_load_models()

## The prop kit (town.glb), the real-car traffic LODs (traffic_cars.glb) and the hand-built Brzeszcze landmarks.
## All load before build_buildings(), which leaves out the generic mesh of every building a landmark model stands on.
func _load_models() -> void:
	for path in [TOWN_MODELS, TRAFFIC_MODELS, LANDMARK_MODELS]:
		if not ResourceLoader.exists(path) and not FileAccess.file_exists(path):
			continue
		var scene: Node = WORLD_ASSETS._load_model(path)
		if scene == null:
			continue
		PROP_DETAIL.collect(scene, wet_materials)
		for mi in scene.find_children("*", "MeshInstance3D", true, false):
			var m := mi as MeshInstance3D
			if m.mesh:
				# bake the node's own transform under the root into the mesh's placement
				models[String(m.name)] = [m.mesh, _global_of(m, scene)]
		scene.free()

static func _global_of(n: Node3D, top: Node) -> Transform3D:
	var xf := n.transform
	var p := n.get_parent()
	while p and p != top:
		if p is Node3D:
			xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf

func has_model(name: String) -> bool:
	return models.has(name)

# ============================================================================================ mesh cache

## Set to a folder (the open world uses MESH_CACHE_DIR) to keep what the slow steps (terrain, water, streets, railway, buildings,
## trees, fences) build between runs: a warm start loads it from disk in tens of milliseconds instead of rebuilding it for
## seconds. Off by default so tests always build.
##
## Each step has its own stamp (CACHE_STEPS), made of only what it reads: the sections of the baked map it uses, the
## code that builds it (CodeHash: its mesh-building function and everything that names, in this script and in TownMap)
## and the model files. Editing the lamps or the HUD leaves the buildings' cache valid; editing _wall() does not.
## Keep CACHE_STEPS true: a step that reads a section or file not listed there would serve stale meshes after it changes
## (tests/test_open_world_cache.gd checks the lists against the map's sections).
const MESH_CACHE_DIR := "user://open_world_cache"
const MESH_CACHE_VERSION := "3" ## bump to drop every cache (a change to how records are stored)
const CODE_HASH := preload("res://scripts/world/code_hash.gd")
const SELF_PATH := "res://scripts/world/town_builder.gd"
const MAP_PATH := "res://scripts/world/town_map.gd"
const ROADSIDE_MODELS := "res://models/roadside.glb"
var mesh_cache_dir := ""
var _stamps := {} ## tag -> stamp
var _file_md5 := {} ## path -> md5, shared across this builder's steps
var cache_log: Array[String] = [] ## "tag hit" / "tag miss" per cached step, for the loading probe

## What each cached step reads. "data": sections of the baked map (TownMap.section_hash). "code": the function that
## builds its meshes (the cache holds that function's result, so nothing else of it counts). "files": other files it
## reads. "models": it reads which models town.glb and the landmarks hold. "plan": it reads wall_plan_enabled.
## "map_code": the functions of TownMap it uses that CodeHash cannot see (used by festival, whose script is hashed as a file).
static func cache_spec(tag: String) -> Dictionary:
	match tag:
		"terrain":
			return {"data": ["terrain", "extent", "areas", "roads"], "code": "_terrain_meshes"} # roads keep their pond banks
		"water":
			return {"data": ["areas", "terrain", "waterways"], "code": "_water_meshes"}
		"streets":
			return {"data": ["roads", "terrain", "buildings", "boundary"], "code": "_street_meshes"}
		"rail":
			return {"data": ["rail", "tunnels", "terrain"], "code": "_rail_meshes"}
		"buildings":
			return {"data": ["buildings", "passages", "terrain", "places"], "code": "_building_meshes", "models": true, "plan": true,
				"files": [TOWN_MODELS, LANDMARK_MODELS]}
		"trees":
			return {"data": ["trees", "terrain"], "code": "_tree_records", "files": [SURROUNDINGS.TREES_PATH]}
		"fences":
			return {"data": ["fences", "garden_beds", "terrain", "roads"], "code": "_fence_records", "files": [TOWN_MODELS, ROADSIDE_MODELS]}
		"props":
			# the street furniture's placements (lamps, parked cars): they read the ground, the roads and pavements, the
			# buildings' walls, and every post the earlier steps stood (trees, fences, landmarks), so they cover what
			# those steps build with; the models' own transforms are baked in
			return {"data": ["terrain", "extent", "areas", "waterways", "roads", "rail", "tunnels", "buildings", "passages", "places", "boundary",
				"trees", "fences", "garden_beds", "lamps", "signals", "stops", "level_crossings"],
				"code": ["build_props", "build_roads", "build_rail", "build_tunnels", "build_buildings", "build_trees", "build_fences"],
				"models": true, "plan": true, "files": [TOWN_MODELS, TRAFFIC_MODELS, LANDMARK_MODELS, ROADSIDE_MODELS, SURROUNDINGS.TREES_PATH]}
		"festival":
			# the festival dressing's placements (main roads, busy corners, event gates): they read the map's roads,
			# nodes, buildings, water, rail, tunnels, play polygon, spots, mission tracks, and every wall/post stood by
			# earlier steps (including earlier parts of build_landmarks and _build_hub)
			var fest_files: Array = [
				"res://scripts/world/festival_dressing.gd",
				"res://scripts/world/map_missions.gd",
				"res://scripts/sim/missions.gd",
				"res://scripts/sim/rally.gd",
				TOWN_MODELS, TRAFFIC_MODELS, LANDMARK_MODELS, ROADSIDE_MODELS, SURROUNDINGS.TREES_PATH,
			]
			fest_files.append_array(_mission_track_files())
			return {"data": ["terrain", "extent", "areas", "waterways", "roads", "nodes", "rail", "tunnels", "buildings", "passages", "places",
				"boundary", "play", "spots", "trees", "fences", "garden_beds", "lamps", "signals", "stops", "level_crossings"],
				"code": ["build_landmarks", "build_props", "build_roads", "build_rail", "build_tunnels", "build_buildings", "build_trees", "build_fences"],
				"map_code": ["in_play", "in_town", "road_at", "inside_building", "buildings_near", "water_at", "rail_distance",
					"in_tunnel_cut", "decks_at", "walls_near", "posts_near", "along", "nearest_road", "kerb_at", "ground", "add_wall", "add_post"],
				"models": true, "plan": true, "files": fest_files}
	return {}

## Track files read by MapMissions.event() when placing mission event gates in FestivalDressing.
static func _mission_track_files() -> Array[String]:
	var keys := {}
	for m in Missions.MISSIONS:
		var t := String(m.get("track", ""))
		if t != "":
			keys[String(MapMissions.OFF_MAP.get(t, t))] = true
		if m.has("rally"):
			var re := Rally.event(String(m.rally))
			for sd in re.get("stages", []):
				var st := String(sd.get("track", ""))
				if st != "" and not MapMissions.OFF_MAP.has(st):
					keys[st] = true
	var out: Array[String] = []
	var sorted := keys.keys()
	sorted.sort()
	for k in sorted:
		out.append("res://data/tracks/%s.json" % k)
		out.append("res://data/tracks/%s.tres" % k)
	return out

## Sections of the baked map that no cached step reads (the test checks that every section is in one list or the other).
const UNCACHED_SECTIONS := ["name", "origin", "bounds", "closures", "credits"]
const CACHED_TAGS := ["terrain", "water", "streets", "rail", "buildings", "trees", "fences", "props", "festival"]

func _stamp(tag: String) -> String:
	if _stamps.has(tag):
		return _stamps[tag]
	var spec := cache_spec(tag)
	var parts := PackedStringArray([MESH_CACHE_VERSION, tag, map.key])
	for section in spec.data:
		parts.append(map.section_hash(section))
	var map_roots: Array = ["_load"]
	map_roots.append_array(spec.get("map_code", []))
	var code := CODE_HASH.closure(SELF_PATH, spec.code if spec.code is Array else [spec.code], MAP_PATH, map_roots)
	parts.append(code)
	parts.append(_md5_file("res://scripts/world/mesh_batch.gd"))
	for f in spec.get("files", []):
		parts.append(_md5_file(String(f)))
	if spec.get("models", false):
		var keys := models.keys()
		keys.sort()
		parts.append(",".join(PackedStringArray(keys)))
	if spec.get("plan", false):
		parts.append(str(wall_plan_enabled))
	# an exported game keeps neither script sources nor the source GLBs: its build stands in for them
	if code == "" or not OS.has_feature("editor"):
		parts.append(str(ProjectSettings.get_setting("application/config/version", "")))
		parts.append(str(FileAccess.get_modified_time(OS.get_executable_path())))
		var pck := OS.get_executable_path().get_basename() + ".pck"
		if FileAccess.file_exists(pck):
			parts.append(str(FileAccess.get_modified_time(pck)))
	_stamps[tag] = "|".join(parts).md5_text().substr(0, 16)
	return _stamps[tag]

func _md5_file(path: String) -> String:
	if not _file_md5.has(path):
		_file_md5[path] = FileAccess.get_md5(path) if FileAccess.file_exists(path) else "-"
	return _file_md5[path]

func _cache_path(tag: String) -> String:
	if mesh_cache_dir == "":
		return ""
	return "%s/%s_%s.bin" % [mesh_cache_dir, tag, _stamp(tag)]

## What step `tag` stored (in the order it was stored), or [] when there is nothing for this stamp.
## The file is plain data read with get_var (objects refused): a cache file is never loaded through ResourceLoader,
## which would run any script a crafted .res/.tres embeds (user:// files can come from anywhere, the stamp is
## predictable). Anything that is not the shape _store_meshes writes is a miss.
func _cached_meshes(tag: String) -> Array:
	var path := _cache_path(tag)
	if path == "":
		return []
	var hit: Array = []
	var f := FileAccess.open(path, FileAccess.READ) if FileAccess.file_exists(path) else null
	if f != null and f.get_length() > MESH_CACHE_MAGIC.length() \
			and f.get_buffer(MESH_CACHE_MAGIC.length()) == MESH_CACHE_MAGIC.to_ascii_buffer():
		var data: Variant = f.get_var(false)
		if data is Array and _plain_data(data):
			hit = _unpack_meshes(data)
	if f != null:
		f.close()
	cache_log.append("%s %s" % [tag, "hit" if not hit.is_empty() else "miss"])
	return hit

## The first bytes of every cache file (anything else at a cache path is a miss before get_var reads a byte of it).
const MESH_CACHE_MAGIC := "SEICMC3\n"

## Whether v holds no objects at any depth (what store_var/get_var without objects can carry whole), and every
## PACKED_MESH entry is a list of surface arrays.
static func _plain_data(v: Variant) -> bool:
	match typeof(v):
		TYPE_OBJECT, TYPE_CALLABLE, TYPE_SIGNAL, TYPE_RID:
			return false
		TYPE_ARRAY:
			for e in v:
				if not _plain_data(e):
					return false
		TYPE_DICTIONARY:
			var d := v as Dictionary
			if d.has(PACKED_MESH):
				if d.size() != 1 or not d[PACKED_MESH] is Array:
					return false
				for arr in d[PACKED_MESH]:
					if not arr is Array or (arr as Array).size() != Mesh.ARRAY_MAX:
						return false
			for k in d:
				if not _plain_data(k) or not _plain_data(d[k]):
					return false
	return true

const PACKED_MESH := "packed_mesh" ## a cached mesh stored as its surfaces' arrays: {PACKED_MESH: [arrays per surface]}

## The records with every mesh MeshBatch kept the arrays of (MeshBatch.set_keep_arrays) swapped for those arrays.
## Saving an ArrayMesh reads it back from the GPU, which from the build's worker thread waits on the main thread's
## frames: windowed, that doubled a cold build (20 s instead of 11 s). The arrays are the very ones the mesh was made of.
static func _pack_meshes(v: Variant) -> Variant:
	if v is ArrayMesh:
		var m := v as ArrayMesh
		var kept: Array = m.get_meta(MeshBatch.KEEP_META, [])
		if kept.size() == m.get_surface_count() and not kept.is_empty():
			return {PACKED_MESH: kept}
		return v # (left an object: _store_meshes refuses to store it)
	if v is Array:
		var a := v as Array
		# (a typed array keeps its type, unless it holds objects a packed mesh could not take the place of)
		var out: Array = a.duplicate() if a.is_typed() and a.get_typed_builtin() != TYPE_OBJECT else []
		out.resize(a.size())
		for i in a.size():
			var e: Variant = a[i]
			out[i] = _pack_meshes(e) if (e is Object or e is Array or e is Dictionary) else e
		return out
	if v is Dictionary:
		var d := {}
		for k in v:
			var e: Variant = v[k]
			d[k] = _pack_meshes(e) if (e is Object or e is Array or e is Dictionary) else e
		return d
	return v

## _pack_meshes undone: each packed mesh made again from its arrays, as MeshBatch.commit made it.
static func _unpack_meshes(v: Variant) -> Variant:
	if v is Dictionary and (v as Dictionary).size() == 1 and (v as Dictionary).has(PACKED_MESH):
		var m := ArrayMesh.new()
		for arr in v[PACKED_MESH]:
			m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		return m
	if v is Array:
		for i in (v as Array).size():
			var e: Variant = v[i]
			if e is Array or e is Dictionary:
				v[i] = _unpack_meshes(e)
		return v
	if v is Dictionary:
		for k in v:
			var e: Variant = v[k]
			if e is Array or e is Dictionary:
				v[k] = _unpack_meshes(e)
		return v
	return v

## Drops the arrays MeshBatch kept on the records' meshes (once they are stored, or not wanted).
static func _drop_kept(v: Variant) -> void:
	if v is ArrayMesh:
		(v as ArrayMesh).remove_meta(MeshBatch.KEEP_META)
	elif v is Array:
		for e in v:
			if e is Object or e is Array or e is Dictionary:
				_drop_kept(e)
	elif v is Dictionary:
		for e in (v as Dictionary).values():
			if e is Object or e is Array or e is Dictionary:
				_drop_kept(e)

## Keeps what step `tag` built for the next run and drops the files older stamps left for it. Written to a temporary
## name and renamed, so a game or test running at the same time never reads half a file.
func _store_meshes(tag: String, meshes: Array) -> void:
	MeshBatch.set_keep_arrays(false)
	var path := _cache_path(tag)
	if path == "":
		_drop_kept(meshes)
		return
	var packed: Variant = _pack_meshes(meshes)
	_drop_kept(meshes)
	# the cache holds plain data only (_cached_meshes reads it without objects): a record with an object left in it
	# (a mesh MeshBatch did not make, a material...) is a bug in the step, so say so and store nothing
	if not _plain_data(packed):
		push_error("The open world's %s cache was not stored: its records hold an object (store a reference instead)" % tag)
		return
	DirAccess.make_dir_recursive_absolute(mesh_cache_dir)
	var tmp := "%s/%s_%s.tmp%d.bin" % [mesh_cache_dir, tag, _stamp(tag), OS.get_process_id()]
	# written on another thread while the next steps build (it took a fifth of a cold build); wait_for_stores() joins it
	_store_tasks.append(WorkerThreadPool.add_task(_save_cache.bind(packed, tmp, path, tag, mesh_cache_dir), false, "Open world cache"))

var _store_tasks: Array[int] = []

static func _save_cache(data: Variant, tmp: String, path: String, tag: String, dir: String) -> void:
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	var ok := f != null and f.store_buffer(MESH_CACHE_MAGIC.to_ascii_buffer()) and f.store_var(data, false)
	if f != null:
		f.close()
	if not ok or DirAccess.rename_absolute(tmp, path) != OK:
		push_warning("Could not cache the open world's %s at %s" % [tag, path])
		DirAccess.remove_absolute(tmp)
		return
	for n in DirAccess.get_files_at(dir):
		if n.begins_with(tag + "_") and ".tmp" not in n and dir.path_join(n) != path:
			DirAccess.remove_absolute(dir.path_join(n))

## The cached steps a cold build makes on other threads (start_ahead) while the ones before them build: they read only
## what TownMap loaded (the terrain's grid and pond beds, the raw map, the buildings' rings) and builder state of their
## own, never what the steps running meanwhile add to the map (the buildings' faces go in in build_buildings, after the
## join). start_ahead builds the map's lazy road indexes first (_prime_map) and also sets the streets' own tasks going
## (_street_start); the railway and fences stay on the step thread.
const AHEAD_TAGS := ["buildings", "terrain", "water", "trees"]
var _ahead_tasks := {} ## tag -> WorkerThreadPool task (only the thread running the steps touches this)
var _ahead_buildings: Array = [] ## (one member per tag: each task writes only its own)
var _ahead_terrain: Array = []
var _ahead_water: Array = []
var _ahead_trees: Array = []

## Starts every AHEAD_TAGS step whose cache misses on another thread; the step takes the result (_take_ahead). A cold
## build of the slow steps then takes about as long as the streets alone. Call before the steps, on their thread.
func start_ahead() -> void:
	var primed := false
	for tag: String in AHEAD_TAGS:
		var path := _cache_path(tag)
		if path == "" or FileAccess.file_exists(path) or _ahead_tasks.has(tag):
			continue
		if not primed:
			_prime_map() # (the map's lazy indexes, made before anything reads them on another thread)
			primed = true
		var build: Callable
		match tag:
			"buildings": build = _building_meshes
			"terrain": build = _terrain_meshes
			"water": build = _water_meshes
			"trees": build = _tree_records.bind(SURROUNDINGS.tree_meshes())
		_ahead_tasks[tag] = WorkerThreadPool.add_task(_run_ahead.bind(tag, build), false, "Open world " + tag)
	# the streets' tasks too (they are the critical path): they run while the terrain step waits for its own
	var streets := _cache_path("streets")
	if streets != "" and not FileAccess.file_exists(streets) and _street_job.is_empty():
		_street_start()

func _run_ahead(tag: String, build: Callable) -> void:
	MeshBatch.set_keep_arrays(true)
	set("_ahead_" + tag, build.call())
	MeshBatch.set_keep_arrays(false)

## Step `tag`'s records: what start_ahead made for it (waiting for it), else build.call() here (keeping MeshBatch's
## arrays for _store_meshes only around the call itself, when the mesh cache is on).
func _take_ahead(tag: String, build: Callable) -> Array:
	if not _ahead_tasks.has(tag):
		MeshBatch.set_keep_arrays(mesh_cache_dir != "")
		var res: Array = build.call()
		MeshBatch.set_keep_arrays(false)
		return res
	var task: int = _ahead_tasks[tag]
	_ahead_tasks.erase(tag)
	_join_ahead(task)
	var out: Array = get("_ahead_" + tag)
	set("_ahead_" + tag, [])
	return out

## Joins a task of the build's (an ahead step, a cache write). Its RenderingServer calls wait for the main thread to
## flush the server's queue: on the main thread (headless), do that while waiting; a build on a worker thread has the
## main thread doing it (OpenWorld._build_world). Never join such a task with a bare wait_for_task_completion on the
## main thread: the worker sits in its server call and the main thread in the wait, for good.
func _join_ahead(task: int) -> void:
	var on_main := OS.get_thread_caller_id() == OS.get_main_thread_id()
	while on_main and not WorkerThreadPool.is_task_completed(task):
		RenderingServer.force_sync()
		OS.delay_usec(200)
	WorkerThreadPool.wait_for_task_completion(task)
	if on_main:
		RenderingServer.force_sync()

## Waits until every step's cache is on disk (the files are written on other threads, see _store_meshes).
func wait_for_stores() -> void:
	# a step start_ahead began but nobody took (its cache file turned up meanwhile, from another game or test): join it
	# and drop what it built, so no pool task outlives the build
	for tag in _ahead_tasks:
		_join_ahead(_ahead_tasks[tag])
		set("_ahead_" + tag, [])
	_ahead_tasks.clear()
	if not _street_job.is_empty(): # (the same for the streets' tasks)
		_join_streets(int(_street_job.group))
		_street_job = {}
	# (writes hold plain data now and touch no server, but joining through _join_ahead stays safe either way)
	for id in _store_tasks:
		_join_ahead(id)
	_store_tasks.clear()

## The steps in order, for the caller to run one per frame: [label, Callable].
func steps() -> Array:
	return [["Terrain", build_terrain], ["Ponds and streams", build_water], ["Streets", build_roads],
		["Railway", build_rail], ["Tunnels", build_tunnels], ["Buildings", build_buildings], ["Woods and gardens", build_trees], ["Garden fences", build_fences],
		["Fields and meadows", build_vegetation], ["Street furniture", build_props], ["Road ends", build_closures], ["Landmarks", build_landmarks], ["Horizon", build_horizon]]

static func color_lin(hex: String) -> Color:
	return Color(hex).srgb_to_linear()

static func hash2(x: float, y: float, salt: float) -> float:
	var v := sin(x * 12.9898 + y * 78.233 + salt * 37.719) * 43758.5453
	return v - floor(v)

func _surface_material(shader: Shader, folder: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	m.set_shader_parameter("grain", WORLD.noise_texture("grain"))
	m.set_shader_parameter("grain_normal", WORLD.noise_texture("grain_normal"))
	if folder != "":
		var set: Dictionary = assets.material_set(folder)
		if not set.is_empty():
			m.set_shader_parameter("use_textures", true)
			m.set_shader_parameter("albedo_tex", set.albedo)
			if set.get("normal"):
				m.set_shader_parameter("normal_tex", set.normal)
			if set.get("roughness") and shader == GROUND_SHADER:
				m.set_shader_parameter("rough_tex", set.roughness)
				m.set_shader_parameter("has_rough_tex", true)
	wet_materials.append(m)
	return m

func _add_mesh(parent: Node3D, mesh: Mesh, mat: Material, name := "", shadows := true) -> MeshInstance3D:
	var inst := MeshInstance3D.new()
	if name != "":
		inst.name = name
	inst.mesh = mesh
	inst.material_override = mat
	if not shadows:
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(inst)
	return inst

func _group(name: String) -> Node3D:
	var n := Node3D.new()
	n.name = name
	root.add_child(n)
	return n

# ============================================================================================ terrain

func build_terrain() -> void:
	var group := _group("Terrain")
	var mat := _surface_material(GROUND_SHADER, "grass")
	mat.set_shader_parameter("base_color", Color(0.36, 0.52, 0.2))
	mat.set_shader_parameter("forest_floor_color", Color(0.17, 0.22, 0.1))
	mat.set_shader_parameter("farm_color_a", VEGETATION.WHEAT_FAR_COLOR) # ripe wheat
	mat.set_shader_parameter("farm_color_b", VEGETATION.CORN_FAR_COLOR) # maize (matches corn_mat far_color)
	mat.set_shader_parameter("farm_color_c", Color(0.45, 0.34, 0.23)) # ploughed
	mat.set_shader_parameter("paved_color", Color(0.46, 0.45, 0.42))
	mat.set_shader_parameter("bare_color", Color(0.58, 0.5, 0.36))
	mat.set_shader_parameter("slope_rock", 0.4)
	SurfaceTextures.apply(mat)
	# meadows take the grass's olive (vegetation.gd MEADOW_FAR), so the planted grass ends without a change of colour
	mat.set_shader_parameter("meadow_amount", 0.8)
	mat.set_shader_parameter("meadow_color", VEGETATION.MEADOW_FAR)
	mat.set_shader_parameter("meadow_dry_color", VEGETATION.MEADOW_FAR_DRY)
	var land := load("res://data/world/%s_land.png" % map.key) as Texture2D
	if land:
		mat.set_shader_parameter("use_land", true)
		mat.set_shader_parameter("land_map", land)
		mat.set_shader_parameter("land_origin", Vector2(map.tx0, map.ty0))
		mat.set_shader_parameter("land_size", Vector2(land.get_width(), land.get_height()) * LAND_RES)
	var meshes := _cached_meshes("terrain")
	if meshes.is_empty():
		meshes = _take_ahead("terrain", _terrain_meshes)
		_store_meshes("terrain", meshes)
	for mesh in meshes:
		_add_mesh(group, mesh, mat, "", false)

## The terrain's meshes, one per TERRAIN_CHUNK square of quads (cached as the "terrain" step). The heights are
## TownMap.bed_vertex's (its ground() lookup written out per row, the pond beds from a flat copy of bed_mask) and each
## chunk's arrays are written in place, its indices shared by every chunk of one size: the same meshes, without a few
## million GDScript calls.
func _terrain_meshes() -> Array:
	var meshes: Array = []
	var ex := map.extent
	var nx := int(ex.size.x / TERRAIN_STEP) + 1
	var ny := int(ex.size.y / TERRAIN_STEP) + 1
	var bed := PackedFloat64Array()
	bed.resize(nx * ny)
	for k: int in map.bed_mask:
		if k >= 0 and k < nx * ny:
			bed[k] = float(map.bed_mask[k])
	var hs := PackedFloat32Array()
	hs.resize(nx * ny)
	var th := map.th
	var tnx := map.tnx
	for j in ny:
		# TownMap.ground(ex.position.x + i * TERRAIN_STEP, ex.position.y + j * TERRAIN_STEP), the row's half hoisted
		var fy := clampf((ex.position.y + j * TERRAIN_STEP - map.ty0) / map.tstep, 0.0, map.tny - 1.001)
		var gj := int(fy)
		var v := fy - gj
		var row := gj * tnx
		for i in nx:
			var fx := clampf((ex.position.x + i * TERRAIN_STEP - map.tx0) / map.tstep, 0.0, tnx - 1.001)
			var gi := int(fx)
			var u := fx - gi
			var g := row + gi
			var h := lerpf(lerpf(th[g], th[g + 1], u), lerpf(th[g + tnx], th[g + tnx + 1], u), v)
			hs[j * nx + i] = h - bed[j * nx + i] # the ground, sunk in and round the ponds
	var index_sets := {} # Vector2i(quads across, quads down) -> PackedInt32Array
	for cj in range(0, ny - 1, TERRAIN_CHUNK):
		for ci in range(0, nx - 1, TERRAIN_CHUNK):
			var mb := MeshBatch.new()
			var i1 := mini(ci + TERRAIN_CHUNK, nx - 1)
			var j1 := mini(cj + TERRAIN_CHUNK, ny - 1)
			var w := i1 - ci + 1
			var count := w * (j1 - cj + 1)
			var verts := PackedVector3Array()
			var normals := PackedVector3Array()
			var uvs := PackedVector2Array()
			verts.resize(count)
			normals.resize(count)
			uvs.resize(count)
			var at := 0
			for j in range(cj, j1 + 1):
				var up := maxi(j - 1, 0) * nx
				var down := mini(j + 1, ny - 1) * nx
				for i in range(ci, i1 + 1):
					var k := j * nx + i
					var hl := hs[j * nx + maxi(i - 1, 0)]
					var hr := hs[j * nx + mini(i + 1, nx - 1)]
					var hu := hs[up + i]
					var hd := hs[down + i]
					var p := Vector3(ex.position.x + i * TERRAIN_STEP, hs[k], ex.position.y + j * TERRAIN_STEP)
					verts[at] = p
					normals[at] = Vector3(hl - hr, 2.0 * TERRAIN_STEP, hu - hd).normalized()
					uvs[at] = Vector2(p.x, p.z)
					at += 1
			var shape := Vector2i(i1 - ci, j1 - cj)
			if not index_sets.has(shape):
				var idx := PackedInt32Array()
				idx.resize(shape.x * shape.y * 6)
				var q := 0
				for j in shape.y:
					for i in shape.x:
						var a := j * w + i
						# counter-clockwise seen from above (x east, z south): a, a+w, a+w+1, a+1 (MeshBatch.quad's order)
						idx[q] = a
						idx[q + 1] = a + w + 1
						idx[q + 2] = a + w
						idx[q + 3] = a
						idx[q + 4] = a + 1
						idx[q + 5] = a + w + 1
						q += 6
				index_sets[shape] = idx
			mb.verts = verts
			mb.normals = normals
			mb.uvs = uvs
			mb.indices = index_sets[shape]
			meshes.append(mb.commit())
	return meshes

# ============================================================================================ water

func build_water() -> void:
	var group := _group("Water")
	var mat := ShaderMaterial.new()
	mat.shader = WATER_SHADER
	mat.set_shader_parameter("ripples", WORLD.noise_texture("ripples"))
	mat.set_shader_parameter("deep_color", Color("#1b4752"))
	mat.set_shader_parameter("shallow_color", Color("#2f6b66"))
	mat.set_shader_parameter("choppy", 0.3)
	var meshes := _cached_meshes("water")
	if meshes.is_empty():
		meshes = _take_ahead("water", _water_meshes)
		_store_meshes("water", meshes)
	for mesh in meshes:
		_add_mesh(group, mesh, mat, "", false)

## The ponds' and streams' meshes, one per CHUNK square (cached as the "water" step).
func _water_meshes() -> Array:
	var batches := {}
	for k in map.water_rings.size():
		var ring := map.water_rings[k]
		var tris := Geometry2D.triangulate_polygon(ring)
		if tris.is_empty():
			continue
		var c := _chunk_of(ring[0])
		if not batches.has(c):
			batches[c] = MeshBatch.new()
		var mb: MeshBatch = batches[c]
		# the surface follows the ground (TownMap.water_surface), so the triangles are split until none is longer than
		# WATER_TESS: the baked ground leans by metres across a pond or along a river
		var todo: Array[PackedVector2Array] = []
		for t in range(0, tris.size(), 3):
			todo.append(PackedVector2Array([ring[tris[t]], ring[tris[t + 1]], ring[tris[t + 2]]]))
		while not todo.is_empty():
			var tri: PackedVector2Array = todo.pop_back()
			var e := 0
			var longest := 0.0
			for m in 3:
				var l := tri[m].distance_squared_to(tri[(m + 1) % 3])
				if l > longest:
					longest = l
					e = m
			if longest > WATER_TESS * WATER_TESS:
				var mid := (tri[e] + tri[(e + 1) % 3]) * 0.5
				var o := tri[(e + 2) % 3]
				todo.append(PackedVector2Array([tri[e], mid, o]))
				todo.append(PackedVector2Array([mid, tri[(e + 1) % 3], o]))
				continue
			var v: Array[Vector3] = []
			for q in tri:
				v.append(Vector3(q.x, map.water_surface(q.x, q.y) + 0.05, q.y))
			mb.flat_tri(v[0], v[1], v[2], Vector3.UP, Vector2(0.5, 0.5), Vector2(0.5, 0.5), Vector2(0.5, 0.5), Color.WHITE)
	# streams and ditches: a ribbon a little below the banks, following the ground
	for ww in map.raw.get("waterways", []):
		var width: float = ww[0]
		var pts := TownMap._flat(ww[1])
		if pts.size() < 2:
			continue
		var c := _chunk_of(pts[0])
		if not batches.has(c):
			batches[c] = MeshBatch.new()
		var mb: MeshBatch = batches[c]
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var side := Vector2(-(b - a).y, (b - a).x).normalized() * width * 0.5
			var ya := map.ground(a.x, a.y) - 0.35
			var yb := map.ground(b.x, b.y) - 0.35
			mb.flat_quad(Vector3(a.x - side.x, ya, a.y - side.y), Vector3(a.x + side.x, ya, a.y + side.y),
				Vector3(b.x + side.x, yb, b.y + side.y), Vector3(b.x - side.x, yb, b.y - side.y), Vector3.UP, Color.WHITE,
				[Vector2(0.5, 0.5), Vector2(0.5, 0.5), Vector2(0.5, 0.5), Vector2(0.5, 0.5)])
	var meshes: Array = []
	for c in batches:
		meshes.append((batches[c] as MeshBatch).commit())
	return meshes

func _chunk_of(p: Vector2, size := CHUNK) -> Vector2i:
	return Vector2i(int(floor(p.x / size)), int(floor(p.y / size)))

# ============================================================================================ streets

## Marking style per road class (town_road.gdshader UV2.y).
func _style(ri: int) -> int:
	return _style_of(map, ri)

## Marking style of street ri (town_road.gdshader's UV2.y): 0 none, 1 dashed centre, 2 centre + edges, 3 carriageway.
static func _style_of(map: TownMap, ri: int) -> int:
	var kind := map.road_kind[ri]
	if kind.begins_with("motorway") or kind == "trunk":
		return 3
	if kind in ["primary", "secondary", "tertiary"]:
		return 2 if map.road_oneway[ri] == 0 else 3
	if kind in ["unclassified", "residential"] and map.road_w[ri] >= 5.0 and map.road_oneway[ri] == 0:
		return 1
	return 0

const MITER_MAX := 2.0 ## the most a ribbon's offset grows at a corner (1 / cos of half the turn: up to 120 degrees)

## Street ri's ribbon as drawn: per centreline point its left and right edge (map x, y), their heights, and the half
## width there. At a corner the offset grows by 1 / cos(half the turn) (a mitre), so the ribbon keeps its width round
## it instead of pinching; at a way join (TownMap.way_joins) the direction takes in the next way's first segment, so
## the two ribbons' edges meet; a way joined to a narrower one (and no kerbs) tapers to its width over its last metres.
static func ribbon(map: TownMap, ri: int) -> Dictionary:
	var pts := map.road_pts[ri]
	var n := pts.size()
	var halves := map.road_halves(ri) # (tapered into a narrower way joined end to end)
	var before := map.joined_beyond(ri, 0)
	var after := map.joined_beyond(ri, n - 1)
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	left.resize(n)
	right.resize(n)
	for i in n:
		var prev := pts[i - 1] if i > 0 else before
		var next := pts[i + 1] if i < n - 1 else after
		var din := (pts[i] - prev).normalized() if prev.is_finite() else Vector2.ZERO
		var dout := (next - pts[i]).normalized() if next.is_finite() else Vector2.ZERO
		var seg := dout if not dout.is_zero_approx() else din
		var t := din + dout
		if t.length_squared() < 1e-4:
			t = seg # a hairpin, or a lone end
		t = t.normalized()
		var nrm := Vector2(-t.y, t.x) # right of travel (x east, y south)
		var c := absf(t.dot(seg))
		var k := minf(1.0 / c, MITER_MAX) if c > 1e-3 else MITER_MAX
		left[i] = pts[i] - nrm * halves[i] * k
		right[i] = pts[i] + nrm * halves[i] * k
	# on the inside of a bend tighter than the half width the offset edge would run backwards (a bow-tie quad):
	# those points meet instead, so the inner edge turns at one point like a kerb's corner
	left = _unfold(pts, left)
	right = _unfold(pts, right)
	var zs := map.road_z[ri]
	var lift := map.road_lift(ri)
	var hl := PackedFloat32Array()
	var hr := PackedFloat32Array()
	hl.resize(n)
	hr.resize(n)
	for i in n:
		var deck := zs[i] if not zs.is_empty() else 0.0
		# a raised deck is level across, as the car finds it (TownMap.deck_across)
		var level := smoothstep(TownMap.DECK_LEVEL_FROM, TownMap.DECK_LEVEL_TO, deck) if deck > TownMap.DECK_LEVEL_FROM else 0.0
		var gc := map.ground(pts[i].x, pts[i].y)
		var gl := map.ground(left[i].x, left[i].y)
		var gr := map.ground(right[i].x, right[i].y)
		if map.road_pave.size() > ri and map.road_pave[ri] == 0:
			# a street with no kerbs leans across no more than TownMap.CROSS_MAX (its downhill edge on fill)
			var lv := TownMap.level_pair(gl, gr, left[i].distance_to(right[i]))
			gl = lerpf(gl, lv.x, 1.0 - level)
			gr = lerpf(gr, lv.y, 1.0 - level)
		hl[i] = lerpf(gl, gc, level) + deck + lift
		hr[i] = lerpf(gr, gc, level) + deck + lift
	return {"left": left, "right": right, "hl": hl, "hr": hr, "half": halves}

static func _unfold(pts: PackedVector2Array, side: PackedVector2Array) -> PackedVector2Array:
	for _pass in 12:
		var changed := false
		for i in pts.size() - 1:
			var seg := pts[i + 1] - pts[i]
			if seg.length_squared() > 1e-6 and (side[i + 1] - side[i]).dot(seg) < -1e-4:
				var m := (side[i] + side[i + 1]) * 0.5
				side[i] = m
				side[i + 1] = m
				changed = true
		if not changed:
			break
	return side

## The road joined to road ri's end end_i at a way join, or -1.
static func _joined_road(map: TownMap, ri: int, end_i: int) -> int:
	for m in map.road_marks[ri]:
		if int(m[0]) != end_i:
			continue
		for e: Array in map.way_joins().get(str(m[1]), []):
			if not (int(e[0]) == ri and int(e[1]) == end_i):
				return int(e[0])
	return -1

## What each junction disc is drawn as: its biggest road's marking style (town_road.gdshader pot-holes style 0 and,
## less, 1, so a main road's junction stays as sound as the road the car finds there) and surface (a crossing of two
## dirt tracks is no tarmac disc), ties to the paved one. node id -> Vector2i(style, surface).
static func junction_styles(map: TownMap) -> Dictionary:
	var best := {}
	var out := {}
	for ri in map.road_pts.size():
		var key := map.road_rank[ri] * 4 + 2 - clampi(map.road_surface[ri], 0, 2)
		for m in map.road_marks[ri]:
			var nid := str(m[1])
			if key > int(best.get(nid, -1)):
				best[nid] = key
				out[nid] = Vector2i(_style_of(map, ri), clampi(map.road_surface[ri], 0, 2))
	return out

const BRIDGE_GIRDER_DEPTH := 0.45 ## m the two girders hang under a road bridge's soffit
const BRIDGE_GIRDER_WIDTH := 0.6
const BRIDGE_GIRDER_CLEAR := 3.0 ## m of deck over the ground before the girders are drawn (lower decks: a plain slab)
const BRIDGE_CAP_DEPTH := 0.6 ## m, the cross-head on a pier

func build_roads() -> void:
	var group := _group("Streets")
	var mat := _surface_material(ROAD_SHADER, "asphalt")
	mat.set_shader_parameter("potholes", TownMap.pothole_texture())
	SurfaceTextures.apply(mat)
	night_materials.append(mat)
	var kerb_mat := StandardMaterial3D.new()
	kerb_mat.vertex_color_use_as_albedo = true
	kerb_mat.roughness = 0.9
	var deck_mat := StandardMaterial3D.new()
	deck_mat.vertex_color_use_as_albedo = true
	deck_mat.roughness = 0.85
	var bank_mat := _surface_material(GROUND_SHADER, "grass")
	bank_mat.set_shader_parameter("base_color", Color(0.34, 0.5, 0.19))
	bank_mat.set_shader_parameter("slope_rock", 0.0)
	var pave_mat := ShaderMaterial.new()
	pave_mat.shader = PAVEMENT_SHADER
	pave_mat.set_shader_parameter("grain", WORLD.noise_texture("grain"))
	SurfaceTextures.apply(pave_mat)
	wet_materials.append(pave_mat)
	night_materials.append(pave_mat)
	var slots: Array = [mat, kerb_mat, deck_mat, bank_mat, pave_mat] # what STREET_* name
	var recs := _cached_meshes("streets")
	if recs.is_empty():
		recs = _take_ahead("streets", _street_meshes)
		_store_meshes("streets", recs)
	for rec in recs:
		_add_mesh(group, rec[0], slots[rec[1]], "", rec[2])

## What _street_meshes drew round each raised embankment's end (when it ran, not on a cache hit), for the tests:
## [{road, c, tris (three points a triangle, the drawn surface), roads and outs (the road ends it stands past)}].
var drawn_cones: Array = []
const CONE_RAYS := 18 ## sectors of an embankment cone's half-disc (10 degrees: the chord sags 2 cm under the cone)
const CONE_STEP := 0.6 ## m between the rings down a cone's slope
const CONE_SINK := 0.03 ## m: the cone lies this far under the deck it continues (no flicker against a bridge's deck)

## One raised embankment's end (TownMap.embankment_cones) into mb: a disc at the deck's height (a half-disc past a
## lone end, the whole disc round a raised junction's node), then the slope down to the ground on rings at
## TownMap.cone_height (what the car rides), the last ring sunk under the grass.
func _embankment_cone(mb: MeshBatch, cone: Dictionary) -> Dictionary:
	var c: Vector2 = cone.c
	var out: Vector2 = cone.out
	var pad: Array = cone.pad
	var full := not pad.is_empty()
	var rays_n := CONE_RAYS * 2 if full else CONE_RAYS
	var half := float(cone.half)
	var cones := map.embankment_cones()
	for ei: int in cone.ends:
		half = maxf(half, float(cones[ei].half))
	if full:
		half = maxf(half, float(pad[1]))
	var dirs: Array[Vector2] = []
	var feet: Array[float] = []
	var steps := 1
	for k in rays_n + 1:
		var dir := out.rotated(lerpf(-PI, PI, float(k) / rays_n) if full else lerpf(-PI * 0.5, PI * 0.5, float(k) / rays_n))
		# the foot on this ray: where the slope meets the ground (the ground under it may rise or fall)
		var foot := 0.0
		while foot < 30.0:
			var q := c + dir * (half + foot + 0.1)
			if map.cone_rise(cone, q) <= 0.001:
				break
			foot += 0.1
		dirs.append(dir)
		feet.append(foot)
		steps = maxi(steps, ceili((foot - 0.6) / CONE_STEP)) # (one ring count on every ray: quads between them)
	var rays: Array[PackedVector3Array] = []
	for k in rays_n + 1:
		var dir := dirs[k]
		var foot := feet[k]
		var overs: Array[float] = [-half, -half * 0.5, 0.0, 0.2, 0.4] # (the lift fades over LIFT_RAMP from the rim)
		for s in steps + 1:
			overs.append(lerpf(minf(0.6, foot), foot, float(s) / steps))
		var ray := PackedVector3Array()
		for o in overs:
			var q := c + dir * (half + minf(o, foot))
			ray.append(Vector3(q.x, _cone_vertex_y(cone, q), q.y))
		var qf := c + dir * (half + foot + 0.45)
		ray.append(Vector3(qf.x, map.ground(qf.x, qf.y) - 0.3, qf.y))
		rays.append(ray)
	var tris := PackedVector3Array()
	for k in rays_n:
		var r0 := rays[k]
		var r1 := rays[k + 1]
		for j in r0.size() - 1:
			var quad := [r0[j], r0[j + 1], r1[j + 1], r1[j]]
			for t: Array in [[0, 1, 2], [0, 2, 3]]:
				var a: Vector3 = quad[t[0]]
				var b: Vector3 = quad[t[1]]
				var d: Vector3 = quad[t[2]]
				var nrm := (b - a).cross(d - a)
				if nrm.length_squared() < 1e-10:
					continue # (the rays meet at the centre)
				nrm = nrm.normalized()
				if nrm.y < 0.0:
					nrm = -nrm
				mb.flat_tri(a, b, d, nrm, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Color.WHITE)
				tris.append_array([a, b, d])
	var ends := []
	var outs := []
	for ei: int in cone.ends:
		ends.append(cones[ei].road)
		outs.append(cones[ei].out)
	return {"road": cone.road, "c": c, "tris": tris, "roads": ends, "outs": outs}

## A cone's drawn height at q: TownMap.cone_height, kept under any road's carriageway there (where raised roads meet
## and one falls away from the node, the car rides that road: FreeCar.support).
func _cone_vertex_y(cone: Dictionary, q: Vector2) -> float:
	var h := map.cone_height(cone, q)
	for e: Array in map.decks_at(q.x, q.y, 0.0):
		if not e[5] and float(e[2]) <= 0.0 and e[3] != Vector2.RIGHT: # (a pad's disc is the mound's own top)
			h = minf(h, map.ground(q.x, q.y) + float(e[1]) + map.road_lift(int(e[0])))
	var low := map.road_at(q.x, q.y)
	if not low.is_empty() and float(low.deck) <= 0.05:
		h = minf(h, float(low.height))
	return h - CONE_SINK

## Material slots of the street step's meshes (build_roads' `slots`).
const STREET_ROAD := 0
const STREET_KERB := 1
const STREET_DECK := 2
const STREET_BANK := 3
const STREET_PAVEMENT := 4

## The street step's meshes as [mesh, material slot, casts shadows], cached as "streets": the carriageways with their
## bridge decks and embankments, the junction patches and the pavements. Built on WorkerThreadPool (_street_start: a task
## per CHUNK of streets and per chunk of pavements, each filling only its own batches) and merged here in the order one
## loop over the streets made them, so the meshes are the same as serial ones; a cold open world starts them in
## start_ahead, beside the terrain.
func _street_meshes() -> Array:
	if _street_job.is_empty():
		_street_start()
	var job := _street_job
	_street_job = {}
	_join_streets(int(job.group))
	var recs: Array = []
	for ch: Dictionary in job.chunks:
		recs.append([(ch.road as MeshBatch).commit(), STREET_ROAD, false])
		if not (ch.kerb as MeshBatch).is_empty():
			recs.append([(ch.kerb as MeshBatch).commit(), STREET_KERB, false])
		if not (ch.deck as MeshBatch).is_empty():
			recs.append([(ch.deck as MeshBatch).commit(), STREET_DECK, true])
		if not (ch.bank as MeshBatch).is_empty():
			recs.append([(ch.bank as MeshBatch).commit(), STREET_BANK, true])
	# the earth round each raised embankment's end, in the order of TownMap.embankment_cones then pad_mounds
	var drawn: Array = []
	for ch: Dictionary in job.chunks:
		drawn.append_array(ch.drawn)
	drawn.sort_custom(func(x: Array, y: Array) -> bool: return int(x[0]) < int(y[0]))
	drawn_cones.clear()
	for e: Array in drawn:
		drawn_cones.append(e[1])
	_build_junction_patches(recs, job.node_width, job.node_roads)
	_build_pavements(recs, job.paves)
	return recs

## What _street_start set going: {group (the WorkerThreadPool group task), chunks, paves, node_width, node_roads, joins}.
## Only the step's thread touches this; the tasks get the job itself, which nothing changes while they run.
var _street_job := {}

## Sets the street step's tasks going (see _street_meshes). Each chunk of streets: its streets in index order, then
## the embankment mounds standing in it; each chunk of pavements: its shapes in order. The map's lazily built road
## indexes are made first (_prime_map), so the tasks only read the map.
func _street_start() -> void:
	_prime_map()
	# the widest road meeting each junction (pavements and markings stop short of it)
	var node_width := {}
	var node_roads := {}
	for ri in map.road_pts.size():
		for m in map.road_marks[ri]:
			var nid := str(m[1])
			node_width[nid] = maxf(float(node_width.get(nid, 0.0)), map.road_w[ri])
			node_roads[nid] = int(node_roads.get(nid, 0)) + 1
	var chunks: Array[Dictionary] = []
	var at := {} # chunk -> index in chunks (in the order the streets first reach it)
	for ri in map.road_pts.size():
		var pts := map.road_pts[ri]
		if pts.size() < 2:
			continue
		var c := _chunk_of(pts[pts.size() / 2])
		if not at.has(c):
			at[c] = chunks.size()
			chunks.append({"roads": [], "cones": [], "drawn": [], "road": MeshBatch.new(true, true), "kerb": MeshBatch.new(false, true),
				"deck": MeshBatch.new(false, true), "bank": MeshBatch.new()})
		(chunks[at[c]].roads as Array).append(ri)
	# each mound goes in its road's chunk: [order, cone, (true: a pad's mound, no end of its own)]
	var order := 0
	for cone: Dictionary in map.embankment_cones():
		if cone.lead or (cone.pad as Array).is_empty(): # (one mound round a raised junction, drawn by its first end)
			var rp := map.road_pts[int(cone.road)]
			(chunks[at[_chunk_of(rp[rp.size() / 2])]].cones as Array).append([order, cone])
			order += 1
	# a raised junction pad where no raised end meets (roads joining mid-way): its mound too, as decks_at rides it
	for cone: Dictionary in map.pad_mounds():
		var rp := map.road_pts[int(cone.road)]
		(chunks[at[_chunk_of(rp[rp.size() / 2])]].cones as Array).append([order, cone, true])
		order += 1
	var paves: Array[Dictionary] = []
	var pat := {}
	for pi in map.pave_polys.size():
		var c := _chunk_of(map.pave_polys[pi][0])
		if not pat.has(c):
			pat[c] = paves.size()
			paves.append({"polys": [], "batch": MeshBatch.new(false, true), "verge": null, "first_verge": -1})
		(paves[pat[c]].polys as Array).append(pi)
	var job := {"chunks": chunks, "paves": paves, "node_width": node_width, "node_roads": node_roads, "joins": map.way_joins()}
	# threads: a release build's GDScript runs side by side, so most of them (some left for start_ahead's steps, among
	# them the buildings, the longest); a debug build's (the editor's) function calls contend across threads (four threads
	# calling functions run slower than one doing it all), so there one, beside the step thread rather than on it
	var threads := 1 if OS.is_debug_build() else maxi(1, OS.get_processor_count() - 4)
	var group := WorkerThreadPool.add_group_task(_street_task.bind(job), chunks.size() + paves.size(), threads, true, "Open world streets")
	_street_job = job.duplicate() # (the tasks' own job is never written to while they run)
	_street_job.group = group

## Builds the map's lazily made road indexes (way joins, the streets' half widths, embankment cones and raised pads), so
## the steps building beside each other on other threads only read the map.
func _prime_map() -> void:
	map.way_joins()
	for ri in map.road_pts.size():
		map.road_halves(ri)
	map.embankment_cones()
	map.raised_pads()
	map.prime_pavement_bands()
	map.prime_segments()

## Waits for the street tasks. On the main thread (headless) it serves the RenderingServer meanwhile, so the steps
## start_ahead began keep going (as _join_ahead does).
func _join_streets(group: int) -> void:
	var on_main := OS.get_thread_caller_id() == OS.get_main_thread_id()
	while on_main and not WorkerThreadPool.is_group_task_completed(group):
		RenderingServer.force_sync()
		OS.delay_usec(200)
	WorkerThreadPool.wait_for_group_task_completion(group)

## Street task i (_street_start): a chunk of streets, or past them a chunk of pavements.
func _street_task(i: int, job: Dictionary) -> void:
	var chunks: Array = job.chunks
	if i >= chunks.size():
		var pv: Dictionary = job.paves[i - chunks.size()]
		for pi: int in pv.polys:
			_pavement_poly(pv, map.pave_polys[pi], pi)
		return
	var ch: Dictionary = chunks[i]
	for ri: int in ch.roads:
		_street_road(ch, ri, job.node_width, job.node_roads, job.joins)
	for e: Array in ch.cones:
		var dc := _embankment_cone(ch.bank, e[1])
		if e.size() > 2:
			dc.mid = true
		(ch.drawn as Array).append([e[0], dc])

## Street ri into its chunk's batches (ch: road, kerb, deck, bank): the carriageway, its shoulders, rounded dead ends,
## and where it is raised its bridge deck or embankment.
func _street_road(ch: Dictionary, ri: int, node_width: Dictionary, node_roads: Dictionary, joins: Dictionary) -> void:
	var pts := map.road_pts[ri]
	var n := pts.size()
	var mb: MeshBatch = ch.road
	var half := map.road_w[ri] * 0.5
	var lift := map.road_lift(ri)
	var style := _style(ri)
	var surf: float = [0.0, 0.5, 1.0][clampi(map.road_surface[ri], 0, 2)]
	var lanes := float(map.road_lanes[ri]) / 8.0
	var oneway := float(map.road_oneway[ri])
	var zs := map.road_z[ri]
	# arc length, and the distance to the nearest junction for the markings
	var s := PackedFloat32Array()
	s.resize(n)
	for i in range(1, n):
		s[i] = s[i - 1] + pts[i].distance_to(pts[i - 1])
	var jd := PackedFloat32Array()
	jd.resize(n)
	jd.fill(INF)
	var junction_ix := []
	for m in map.road_marks[ri]:
		var nid := str(m[1])
		if int(node_roads.get(nid, 0)) >= 2 and not joins.has(nid): # the markings run on through a way join
			junction_ix.append([int(m[0]), float(node_width[nid]) * 0.5])
	for i in n:
		for jm in junction_ix:
			jd[i] = minf(jd[i], absf(s[i] - s[jm[0]]) - jm[1])
	var left := PackedVector3Array()
	var right := PackedVector3Array()
	left.resize(n)
	right.resize(n)
	var rib := ribbon(map, ri)
	var rl: PackedVector2Array = rib.left
	var rr: PackedVector2Array = rib.right
	var rhl: PackedFloat32Array = rib.hl
	var rhr: PackedFloat32Array = rib.hr
	var halves: PackedFloat32Array = rib.half
	var base := mb.verts.size()
	for i in n:
		left[i] = Vector3(rl[i].x, rhl[i], rl[i].y)
		right[i] = Vector3(rr[i].x, rhr[i], rr[i].y)
		var show := clampf((jd[i] - 1.5) / 4.0, 0.0, 1.0)
		var col := Color(show, surf, lanes, oneway)
		var up := Vector3(0.0, 1.0, 0.0)
		var hw := halves[i]
		mb.vertex(left[i], up, Vector2(-hw, s[i]), Vector2(hw, style), col)
		mb.vertex(right[i], up, Vector2(hw, s[i]), Vector2(hw, style), col)
	for i in n - 1:
		var a := base + 2 * i
		# seen from above (north up) with travel to the east, left_i is top left and right_i bottom left:
		# left_i, right_i, right_i+1, left_i+1 is the counter-clockwise order quad() wants
		mb.quad(a, a + 1, a + 3, a + 2)
	# the gravel shoulder: the tarmac stands road_lift proud of the ground and this runs down to it, where no
	# pavement, junction or other street takes the edge
	var kb: MeshBatch = ch.kerb
	for side: float in [-1.0, 1.0]:
		var edge: PackedVector3Array = left if side < 0.0 else right
		var foot := PackedVector3Array()
		foot.resize(n)
		for i in n:
			var across := right[i] - left[i]
			var o := Vector2(across.x, across.z).normalized() * side
			var q := Vector2(edge[i].x, edge[i].z) + o * TownMap.SHOULDER
			foot[i] = Vector3(q.x, map.ground(q.x, q.y) - TownMap.SHOULDER_DROP, q.y)
		for i in n - 1:
			if not zs.is_empty() and (zs[i] > 0.05 or zs[i + 1] > 0.05):
				continue
			if jd[i] < 0.6 or jd[i + 1] < 0.6:
				continue
			var mid := (foot[i] + foot[i + 1] + edge[i] + edge[i + 1]) * 0.25
			if map.kerb_at(mid.x, mid.z) > 0.0 or map.on_road(mid.x, mid.z):
				continue
			var tone := 0.9 + 0.2 * hash2(floorf(mid.x / 4.0), floorf(mid.z / 4.0), 7.0)
			var gravel := Color(0.07 * tone, 0.058 * tone, 0.04 * tone)
			var nrm3 := (edge[i + 1] - edge[i]).cross(foot[i] - edge[i]).normalized()
			if nrm3.y < 0.0:
				nrm3 = -nrm3
			if side > 0.0:
				kb.flat_quad(edge[i], foot[i], foot[i + 1], edge[i + 1], nrm3, gravel)
			else:
				kb.flat_quad(edge[i], edge[i + 1], foot[i + 1], foot[i], nrm3, gravel)
	# a dead end is rounded off (the car's road_at already ends in this half circle) and its shoulder runs round
	# it, wider at the tip where cars turn: not a tarmac strip cut square in the grass
	for e in 2:
		var ei := 0 if e == 0 else n - 1
		if not zs.is_empty() and zs[ei] > 0.05:
			continue
		var dir_out := (pts[ei] - pts[1 if e == 0 else n - 2]).normalized()
		var beyond := pts[ei] + dir_out * (half + 0.6)
		if map.on_road(beyond.x, beyond.y) or map.kerb_at(beyond.x, beyond.y) > 0.0:
			continue # it runs into another street or a pavement
		var side_v := Vector2(-dir_out.y, dir_out.x)
		var along := 1.0 if e == 1 else -1.0 # which way the arc length runs past the end
		var cap_col := Color(0.0, surf, lanes, oneway)
		var u2 := Vector2(half, style)
		var centre := Vector3(pts[ei].x, map.ground(pts[ei].x, pts[ei].y) + lift, pts[ei].y)
		var rim: Array[Vector3] = []
		var apron: Array[Vector3] = []
		var uvs: Array[Vector2] = []
		var steps := 10
		for k in steps + 1:
			var ang := -PI * 0.5 + PI * k / steps
			var o := dir_out * cos(ang) + side_v * sin(ang)
			var q := pts[ei] + o * half
			rim.append(Vector3(q.x, map.ground(q.x, q.y) + lift, q.y))
			# side_v is left of dir_out on the map; the mesh's UV.x runs to the right of travel
			uvs.append(Vector2(sin(ang) * half * -along, s[ei] + cos(ang) * half * along))
			var q2 := pts[ei] + o * (half + TownMap.SHOULDER * (1.0 + 0.8 * cos(ang)))
			apron.append(Vector3(q2.x, map.ground(q2.x, q2.y) - TownMap.SHOULDER_DROP, q2.y))
		for k in steps:
			mb.flat_tri(centre, rim[k], rim[k + 1], Vector3.UP, Vector2(0.0, s[ei]), uvs[k], uvs[k + 1], cap_col, u2)
			var tone := 0.9 + 0.2 * hash2(floorf(rim[k].x / 4.0), floorf(rim[k].z / 4.0), 7.0)
			var nrm3 := (rim[k + 1] - rim[k]).cross(apron[k] - rim[k]).normalized()
			if nrm3.y < 0.0:
				nrm3 = -nrm3
			kb.flat_quad(rim[k], rim[k + 1], apron[k + 1], apron[k], nrm3, Color(0.07 * tone, 0.058 * tone, 0.04 * tone))
	# raised stretches: a bridge deck with parapets, or an earth embankment down to the ground
	if not zs.is_empty():
		var db: MeshBatch = ch.deck
		var bb: MeshBatch = ch.bank
		var bridge := map.road_bridge[ri] == 1
		# whether segment k of the deck has girders under it (a deck, not an embankment, standing clear of the ground)
		var has_girders := func(k: int) -> bool:
			if k < 0 or k >= n - 1:
				return false
			var lo := minf(zs[k], zs[k + 1])
			return lo > BRIDGE_GIRDER_CLEAR and (bridge or lo > 4.0)
		for side: float in [-1.0, 1.0]:
			var edge: PackedVector3Array = left if side < 0.0 else right
			for i in n - 1:
				var d0 := zs[i]
				var d1 := zs[i + 1]
				if d0 < 0.25 and d1 < 0.25:
					continue
				var e0: Vector3 = edge[i]
				var e1: Vector3 = edge[i + 1]
				var t2 := Vector2(e1.x - e0.x, e1.z - e0.z).normalized()
				var out := Vector3(-t2.y, 0.0, t2.x) * side
				var g0 := map.ground(e0.x, e0.z) - 0.5
				var g1 := map.ground(e1.x, e1.z) - 0.5
				if bridge or (d0 > 4.0 and d1 > 4.0):
					var concrete := Color(0.62, 0.61, 0.58)
					# (no parapet across the mouth of a street joining at the deck's height: TownMap.parapet_open)
					var open := map.parapet_open(ri, i, side)
					db.flat_quad(e0 + out * 0.4 - Vector3.UP * 0.9, e1 + out * 0.4 - Vector3.UP * 0.9,
						e1 + out * 0.4 + (Vector3.ZERO if open else Vector3.UP * 0.95), e0 + out * 0.4 + (Vector3.ZERO if open else Vector3.UP * 0.95), out, concrete)
					if not open:
						db.flat_quad(e0 + Vector3.UP * 0.95, e1 + Vector3.UP * 0.95, e1 + out * 0.4 + Vector3.UP * 0.95,
							e0 + out * 0.4 + Vector3.UP * 0.95, Vector3.UP, concrete)
						db.flat_quad(e1, e0, e0 + Vector3.UP * 0.95, e1 + Vector3.UP * 0.95, -out, concrete.darkened(0.08))
					else:
						db.flat_quad(e0, e1, e1 + out * 0.4, e0 + out * 0.4, Vector3.UP, concrete) # the deck's edge, flush
					# underside: each side's half of the soffit, from under its parapet to the centre line (one slab
					# each, not two over the whole width in one plane), and where the deck stands clear of the ground
					# a girder under each half, so from below it reads as a beam bridge, not a floating sheet
					# the inner edge is the centre line's own vertex (shared by both halves and both neighbouring
					# segments), not e - out * half, which on a bend leaves a wedge of sky between the segments
					var down := Vector3.UP * 0.9
					var soffit := concrete.darkened(0.3)
					var m0 := (left[i] + right[i]) * 0.5
					var m1 := (left[i + 1] + right[i + 1]) * 0.5
					# (each slab runs 5 cm into its neighbours: the outer corners, offset per segment, don't meet)
					var lap := Vector3(t2.x, 0.0, t2.y) * 0.05
					db.flat_quad(e0 + out * 0.4 - down - lap, e1 + out * 0.4 - down + lap, m1 - down + lap, m0 - down - lap,
						Vector3.DOWN, soffit)
					var girders: bool = has_girders.call(i)
					if girders:
						var gd := Vector3.UP * BRIDGE_GIRDER_DEPTH
						var gc0 := e0.lerp(m0, 0.5) - down
						var gc1 := e1.lerp(m1, 0.5) - down
						var gw := out * (BRIDGE_GIRDER_WIDTH * 0.5)
						var girder := concrete.darkened(0.22)
						var tuck := Vector3.UP * 0.03 # the sides start inside the slab: no seam of sky along the top
						db.flat_quad(gc0 + gw + tuck, gc1 + gw + tuck, gc1 + gw - gd, gc0 + gw - gd, out, girder)
						db.flat_quad(gc1 - gw + tuck, gc0 - gw + tuck, gc0 - gw - gd, gc1 - gw - gd, -out, girder)
						db.flat_quad(gc0 + gw - gd, gc1 + gw - gd, gc1 - gw - gd, gc0 - gw - gd, Vector3.DOWN, soffit)
						# close the girder's end where the next segment has none
						var t3 := Vector3(t2.x, 0.0, t2.y)
						if not has_girders.call(i - 1):
							db.flat_quad(gc0 - gw, gc0 + gw, gc0 + gw - gd, gc0 - gw - gd, -t3, girder)
						if not has_girders.call(i + 1):
							db.flat_quad(gc1 + gw, gc1 - gw, gc1 - gw - gd, gc1 + gw - gd, t3, girder)
					if side > 0.0 and map.has_pier(ri, i):
						var cpt := (left[i] + right[i]) * 0.5
						var cg := map.ground(cpt.x, cpt.z)
						var cap_top := cpt.y - 0.9 - (BRIDGE_GIRDER_DEPTH if girders else 0.0)
						var cap_lo := maxf(cap_top - BRIDGE_CAP_DEPTH, cg)
						# the pier (its footprint is TownMap's pier collision) up to a cross-head under the girders
						# beam() runs a to b, so the pier spans 0.7 m either side along the road: 1.4 m square, not a 1 cm sheet
						db.beam(Vector3(cpt.x - t2.x * 0.7, cg - 0.5, cpt.z - t2.y * 0.7), Vector3(cpt.x + t2.x * 0.7, cg - 0.5, cpt.z + t2.y * 0.7), 1.4,
							cap_lo - cg + 0.5, concrete.darkened(0.15))
						if cap_top - cap_lo > 0.1:
							var across := (right[i] - left[i])
							across.y = 0.0
							var ha := across.normalized() * (half + 0.2)
							var ca := Vector3(cpt.x - ha.x, cap_lo, cpt.z - ha.z)
							var cb := Vector3(cpt.x + ha.x, cap_lo, cpt.z + ha.z)
							db.beam(ca, cb, 1.2, cap_top - cap_lo, concrete.darkened(0.12))
							var along := Vector3(t2.x, 0.0, t2.y) * 0.6
							db.flat_quad(ca - along, cb - along, cb + along, ca + along, Vector3.DOWN, soffit) # beam() has no bottom
				else:
					# grassy embankment at 1:1.5, as the car rides it (FreeCar.support, and the cone round a raised end:
					# no step where they meet): down to the ground at its foot, then a skirt sunk under the grass
					# (the road's lift fades over LIFT_RAMP past the edge, as the ride's does)
					var rlift := map.road_lift(ri)
					var h0 := e0.y - rlift - g0 - 0.5
					var h1 := e1.y - rlift - g1 - 0.5
					var f0 := maxf(0.3, h0 * TownMap.EMBANKMENT)
					var f1 := maxf(0.3, h1 * TownMap.EMBANKMENT)
					var o0 := minf(TownMap.LIFT_RAMP, f0)
					var o1 := minf(TownMap.LIFT_RAMP, f1)
					var r0 := e0 + out * o0
					var r1 := e1 + out * o1
					r0.y = g0 + 0.5 + maxf(0.0, h0 - o0 / TownMap.EMBANKMENT) + rlift * (1.0 - smoothstep(0.0, TownMap.LIFT_RAMP, o0))
					r1.y = g1 + 0.5 + maxf(0.0, h1 - o1 / TownMap.EMBANKMENT) + rlift * (1.0 - smoothstep(0.0, TownMap.LIFT_RAMP, o1))
					var m0 := e0 + out * f0
					var m1 := e1 + out * f1
					m0.y = map.ground(m0.x, m0.z)
					m1.y = map.ground(m1.x, m1.z)
					var b0 := e0 + out * (f0 + 0.45)
					var b1 := e1 + out * (f1 + 0.45)
					b0.y = map.ground(b0.x, b0.z) - 0.3
					b1.y = map.ground(b1.x, b1.z) - 0.3
					var quads := [[e0, e1, r1, r0], [m0, m1, b1, b0]]
					if f0 - o0 > 0.01 or f1 - o1 > 0.01:
						quads.append([r0, r1, m1, m0])
					for qd: Array in quads:
						var q0: Vector3 = qd[0]
						var nrm3: Vector3 = ((qd[1] as Vector3) - q0).cross((qd[3] as Vector3) - q0).normalized()
						if nrm3.y < 0.0:
							nrm3 = -nrm3
						bb.flat_quad(qd[0], qd[1], qd[2], qd[3], nrm3, Color.WHITE)
## The pavements: TownMap's merged shapes, flat at kerb height over the street surface. A kerb face drops to the
## carriageway; every other edge runs down to the grass in a short verge (grass material), so the slab never stands
## proud of the lawn like a concrete barrier.
func _build_pavements(recs: Array, paves: Array) -> void:
	for pv: Dictionary in paves:
		recs.append([(pv.batch as MeshBatch).commit(), STREET_PAVEMENT, false])
	# (the verges' batches in the order the shapes first made one)
	var verged := paves.filter(func(pv: Dictionary) -> bool: return pv.verge != null)
	verged.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return int(x.first_verge) < int(y.first_verge))
	for pv: Dictionary in verged:
		recs.append([(pv.verge as MeshBatch).commit(), STREET_BANK, false])

## Pavement shape `poly` (pave_polys[pi]) into its chunk's batches (pv: batch, and verge once one is needed).
func _pavement_poly(pv: Dictionary, poly: PackedVector2Array, pi: int) -> void:
	var top_y := TownMap.PAVEMENT_TOP
	var kb: MeshBatch = pv.batch
	var tris := Geometry2D.triangulate_polygon(poly)
	# the courses of slabs and paving blocks run along the pavement's longest edge
	var long_edge := Vector2.RIGHT
	var long_len := 0.0
	for k in poly.size():
		var ed := poly[(k + 1) % poly.size()] - poly[k]
		if ed.length_squared() > long_len:
			long_len = ed.length_squared()
			long_edge = ed
	var course := long_edge.normalized()
	var gy := PackedFloat64Array() # the ground under each corner, read once (the triangles and the faces share them)
	gy.resize(poly.size())
	for k in poly.size():
		gy[k] = map.ground(poly[k].x, poly[k].y)
	for t in range(0, tris.size(), 3):
		var cen := Vector2.ZERO
		for k in 3:
			cen += poly[tris[t + k]] / 3.0
		var q0 := poly[tris[t]]
		var q1 := poly[tris[t + 1]]
		var q2 := poly[tris[t + 2]]
		var pc := Color(0.38, 0.37, 0.35) if hash2(floorf(cen.x / 3.0), floorf(cen.y / 3.0), 4.0) > 0.5 else Color(0.34, 0.33, 0.32)
		kb.flat_tri(Vector3(q0.x, gy[tris[t]] + top_y, q0.y), Vector3(q1.x, gy[tris[t + 1]] + top_y, q1.y),
			Vector3(q2.x, gy[tris[t + 2]] + top_y, q2.y), Vector3.UP, course, course, course, pc)
	var sign_ := 1.0 if TownMap._area_of(poly) > 0.0 else -1.0
	var np := poly.size()
	# each edge: its outward normal and what it gets (0 nothing, 1 kerb face, 2 plain face, 3 grass verge)
	var nrm := PackedVector2Array()
	var kind := PackedByteArray()
	nrm.resize(np)
	kind.resize(np)
	for k in np:
		var a := poly[k]
		var b := poly[(k + 1) % np]
		var d := b - a
		kind[k] = 0
		if d.length_squared() < 1e-4:
			continue
		var n2 := Vector2(d.y, -d.x).normalized() * sign_
		nrm[k] = n2
		var mid := (a + b) * 0.5
		# clipping can leave zero-width slits (an edge out and straight back): no pavement inside, so no face
		var inner := mid - n2 * 0.1
		if map.kerb_at(inner.x, inner.y) == 0.0:
			continue
		if map.on_road(mid.x, mid.y, 0.35):
			kind[k] = 1
			continue
		var vo := mid + n2 * VERGE_W
		kind[k] = 3 if not map.on_road(vo.x, vo.y, 0.2) and map.kerb_at(vo.x, vo.y) == 0.0 else 2
	# where two verge edges meet, both use one mitred foot so the slopes join rather than overlap or gap
	var foot := PackedVector2Array()
	foot.resize(np)
	for k in np:
		var kp := (k - 1 + np) % np
		if kind[k] == 3 and kind[kp] == 3:
			var dir := (nrm[k] + nrm[kp]).normalized()
			foot[k] = poly[k] + dir * VERGE_W / maxf(dir.dot(nrm[k]), 0.6)
		else:
			foot[k] = poly[k] + (nrm[k] if kind[k] == 3 else nrm[kp]) * VERGE_W
	for k in np:
		if kind[k] == 0:
			continue
		var k1 := (k + 1) % np
		var a := poly[k]
		var b := poly[k1]
		var ta := Vector3(a.x, gy[k] + top_y, a.y)
		var tb := Vector3(b.x, gy[k1] + top_y, b.y)
		if kind[k] == 3:
			# a grass verge from the pavement's edge down into the lawn
			if pv.verge == null:
				pv.verge = MeshBatch.new()
				pv.first_verge = pi
			var oa := foot[k] if kind[(k - 1 + np) % np] == 3 else a + nrm[k] * VERGE_W
			var ob := foot[k1] if kind[k1] == 3 else b + nrm[k] * VERGE_W
			var ga := Vector3(oa.x, map.ground(oa.x, oa.y) - 0.04, oa.y)
			var gb := Vector3(ob.x, map.ground(ob.x, ob.y) - 0.04, ob.y)
			var vn := (tb - ta).cross(ga - ta).normalized()
			if vn.y < 0.0:
				vn = -vn
			(pv.verge as MeshBatch).flat_quad(ta, tb, gb, ga, vn, Color.WHITE)
			continue
		var n2 := nrm[k]
		var col := Color(0.5, 0.49, 0.47) if kind[k] == 1 else Color(0.36, 0.35, 0.33)
		var ba := Vector3(a.x, gy[k] - 0.2, a.y)
		var bb := Vector3(b.x, gy[k1] - 0.2, b.y)
		kb.flat_quad(ta, tb, bb, ba, Vector3(n2.x, 0.0, n2.y), col)

## A disc of plain asphalt over each junction, so the meeting streets' ends and corners join up.
func _build_junction_patches(recs: Array, node_width: Dictionary, node_roads: Dictionary) -> void:
	var batches := {}
	var node_lift := {}
	var node_deck := {}
	for ri in map.road_pts.size():
		for m in map.road_marks[ri]:
			var nid := str(m[1])
			node_lift[nid] = maxf(float(node_lift.get(nid, 0.0)), map.road_lift(ri))
			if map.road_z[ri].size() > int(m[0]):
				node_deck[nid] = maxf(float(node_deck.get(nid, 0.0)), map.road_z[ri][int(m[0])])
	var joins := map.way_joins()
	var styles := junction_styles(map)
	for nid in node_roads:
		if int(node_roads[nid]) < 2 or not map.node_pos.has(nid) or joins.has(nid):
			continue # (a way join: the two ribbons meet edge to edge, no disc)
		var p: Vector2 = map.node_pos[nid]
		var look: Vector2i = styles.get(nid, Vector2i.ZERO)
		var style := float(look.x)
		# the widest street's own half width: the disc fills the outside of a bend and the mouth of a side street
		# without standing proud of the carriageway's edge (0.6 m more made a wart on every bend and T-junction)
		var r := float(node_width[nid]) * 0.5 + 0.05
		var c := _chunk_of(p)
		if not batches.has(c):
			batches[c] = MeshBatch.new(true, true)
		var mb: MeshBatch = batches[c]
		var deck := float(node_deck.get(nid, 0.0))
		var y := map.ground(p.x, p.y) + float(node_lift[nid]) + 0.004 + deck
		var col := Color(0.0, [0.0, 0.5, 1.0][look.y], 0.125, 0.0)
		var center := mb.vertex(Vector3(p.x, y, p.y), Vector3.UP, Vector2(0.0, 0.0), Vector2(r, style), col)
		var seg := 14
		var first := mb.verts.size()
		for k in seg:
			var a := TAU * k / seg
			var q := p + Vector2(cos(a), sin(a)) * r
			var qy := y if deck > 0.3 else map.ground(q.x, q.y) + float(node_lift[nid]) + 0.004
			mb.vertex(Vector3(q.x, qy, q.y), Vector3.UP, Vector2(cos(a) * r, sin(a) * r), Vector2(r, style), col)
		for k in seg:
			var a := first + k
			var b := first + (k + 1) % seg
			# angles grow clockwise seen from above (y south): centre, b, a is counter-clockwise -> reverse
			mb.tri(center, a, b)
	for c in batches:
		recs.append([(batches[c] as MeshBatch).commit(), STREET_ROAD, false])

# ============================================================================================ railway

func build_rail() -> void:
	var group := _group("Railway")
	var mat_v := StandardMaterial3D.new()
	mat_v.vertex_color_use_as_albedo = true
	mat_v.roughness = 0.95
	var steel_mat := StandardMaterial3D.new()
	steel_mat.vertex_color_use_as_albedo = true
	steel_mat.metallic = 0.85
	steel_mat.roughness = 0.35
	var bank_mat := _surface_material(GROUND_SHADER, "grass")
	bank_mat.set_shader_parameter("base_color", Color(0.34, 0.5, 0.19))
	var slots: Array = [mat_v, steel_mat, bank_mat] # what RAIL_* name
	var recs := _cached_meshes("rail")
	if recs.is_empty():
		recs = _take_ahead("rail", _rail_meshes)
		_store_meshes("rail", recs)
	for rec in recs:
		var inst := _add_mesh(group, rec[0], slots[rec[1]], "", rec[2])
		if rec[3] > 0.0:
			inst.visibility_range_end = rec[3]
	var rail_lines := []
	for r in map.raw.get("rail", []):
		rail_lines.append([TownMap._flat(r.p), PackedFloat32Array(r.get("z", []))])
	_find_level_crossings(rail_lines)

## Material slots of the railway step's meshes (build_rail's `slots`).
const RAIL_BED := 0
const RAIL_STEEL := 1
const RAIL_BANK := 2

## The railway step's meshes as [mesh, material slot, casts shadows, visibility range end (0: none)], cached as "rail".
func _rail_meshes() -> Array:
	var chunks := {} # chunk -> [ballast, steel, sleepers, bank]
	var ballast_col := Color(0.42, 0.39, 0.36)
	var rail_col := Color(0.33, 0.3, 0.28)
	var sleeper_col := Color(0.28, 0.22, 0.17)
	for r in map.raw.get("rail", []):
		var pts := TownMap._flat(r.p)
		var zs := PackedFloat32Array(r.get("z", []))
		var gauge := 0.75 if int(r.get("g", 0)) else 1.435
		var bw := 2.4 if int(r.get("g", 0)) else 3.6
		var n := pts.size()
		var acc := 0.0
		for i in n - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var ck := _chunk_of(a)
			if not chunks.has(ck):
				chunks[ck] = [MeshBatch.new(false, true), MeshBatch.new(false, true), MeshBatch.new(false, true), MeshBatch.new()]
			var ballast: MeshBatch = chunks[ck][0]
			var steel: MeshBatch = chunks[ck][1]
			var sleepers: MeshBatch = chunks[ck][2]
			var bank: MeshBatch = chunks[ck][3]
			var t := (b - a).normalized()
			var nrm := Vector2(-t.y, t.x)
			var za := (zs[i] if not zs.is_empty() else 0.0)
			var zb := (zs[i + 1] if not zs.is_empty() else 0.0)
			# the bed and the embankment as TownMap.rail_section gives them (the car rides the same surfaces)
			var sec := map.rail_section(a, b, za, zb, bw, pts[i - 1] if i > 0 else Vector2.INF)
			var A: Vector3 = (sec.ballast[0][0] + sec.ballast[0][3]) * 0.5
			var B: Vector3 = (sec.ballast[0][1] + sec.ballast[0][2]) * 0.5
			var side := Vector3(nrm.x, 0.0, nrm.y)
			var bq: Array = sec.ballast
			ballast.flat_quad(bq[0][0], bq[0][1], bq[0][2], bq[0][3], Vector3.UP, ballast_col)
			ballast.flat_quad(bq[1][0], bq[1][1], bq[1][2], bq[1][3], (side + Vector3.UP).normalized(), ballast_col.darkened(0.1))
			ballast.flat_quad(bq[2][0], bq[2][1], bq[2][2], bq[2][3], (-side + Vector3.UP).normalized(), ballast_col.darkened(0.1))
			for g: float in [-1.0, 1.0]:
				var o: Vector3 = side * gauge * 0.5 * g
				steel.beam(A + o + Vector3.UP * 0.08, B + o + Vector3.UP * 0.08, 0.08, 0.14, rail_col)
			# sleepers every 0.65 m, as flat dark bars on the ballast
			var seg := a.distance_to(b)
			var d := fmod(0.65 - fmod(acc, 0.65), 0.65)
			while d < seg:
				var f := d / seg
				var q := A.lerp(B, f) + Vector3.UP * 0.02
				var hw := side * (gauge * 0.5 + 0.45)
				var ht := Vector3(t.x, 0.0, t.y) * 0.13
				sleepers.flat_quad(q - hw - ht, q - hw + ht, q + hw + ht, q + hw - ht, Vector3.UP, sleeper_col)
				d += 0.65
			acc += seg
			# embankments under raised track
			for q in sec.bank:
				var e0: Vector3 = q[0]
				var e1: Vector3 = q[1]
				var b0: Vector3 = q[3]
				var nn := (e1 - e0).cross(b0 - e0).normalized()
				if nn.y < 0.0:
					nn = -nn
				_bank_quad(bank, e0, e1, q[2], b0, nn, (a + b) * 0.5)
			# the wedge on the outside of the bend at a: bed and shoulder in ballast, the slope as embankment
			for k in sec.joint.size():
				var q: Array = sec.joint[k]
				if k < 2:
					ballast.flat_quad(q[0], q[1], q[2], q[3], Vector3.UP, ballast_col if k == 0 else ballast_col.darkened(0.1))
				else:
					var j0: Vector3 = q[0]
					var nn := (q[1] as Vector3 - j0).cross(q[3] as Vector3 - j0).normalized()
					if nn.y < 0.0:
						nn = -nn
					_bank_quad(bank, j0, q[1], q[2], q[3], nn, a)
	var recs: Array = []
	for ck in chunks:
		var parts: Array = chunks[ck]
		recs.append([(parts[0] as MeshBatch).commit(), RAIL_BED, false, 0.0])
		recs.append([(parts[2] as MeshBatch).commit(), RAIL_BED, false, 260.0])
		recs.append([(parts[1] as MeshBatch).commit(), RAIL_STEEL, false, 700.0])
		if not (parts[3] as MeshBatch).is_empty():
			recs.append([(parts[3] as MeshBatch).commit(), RAIL_BANK, true, 0.0])
	return recs

## One slope of a railway embankment, with the cut a street's underpass makes through it (TownMap.in_tunnel_cut:
## between the wing walls, from foot to foot of the embankment) clipped out exactly, so the slope's cut edge lies in
## the wing wall's plane. The quad is drawn as flat_quad draws it (two triangles e0 e1 b1, e0 b1 b0, which is what
## TownMap.rail_bank() holds the car up on), each triangle cut down to the pieces outside the strip.
func _bank_quad(bank: MeshBatch, e0: Vector3, e1: Vector3, b1: Vector3, b0: Vector3, nn: Vector3, mid: Vector2) -> void:
	var cut := []
	for t in map.tunnels:
		if (t.c as Vector2).distance_to(mid) < float(t.cut_len) + 16.0:
			cut.append(t)
	if cut.is_empty():
		bank.flat_quad(e0, e1, b1, b0, nn, Color.WHITE)
		return
	var polys := [[e0, e1, b1], [e0, b1, b0]]
	for t in cut:
		var c: Vector2 = t.c
		var v: Vector2 = t.v
		var n := Vector2(-v.y, v.x)
		var ch := float(t.cut_half)
		var cl := float(t.cut_len)
		# the strip's complement as four convex pieces (keep where (p - c) . dir >= k for each [dir, k])
		var pieces := [[[n, ch]], [[-n, ch]], [[n, -ch], [-n, -ch], [v, cl]], [[n, -ch], [-n, -ch], [-v, cl]]]
		var kept := []
		for poly in polys:
			for piece in pieces:
				var q: Array = poly
				for hp in piece:
					q = _clip_half(q, c, hp[0], float(hp[1]))
					if q.size() < 3:
						break
				if q.size() >= 3:
					kept.append(q)
		polys = kept
	for poly in polys:
		for k in range(1, poly.size() - 1):
			bank.flat_tri(poly[0], poly[k], poly[k + 1], nn, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Color.WHITE)

## Sutherland-Hodgman: the part of polygon poly (Vector3, map x = X, y = Z) where (p - c) . dir >= k, heights
## interpolated along the cut edges (the polygon is planar, so the piece lies in its plane).
func _clip_half(poly: Array, c: Vector2, dir: Vector2, k: float) -> Array:
	var out := []
	var m := poly.size()
	for i in m:
		var p: Vector3 = poly[i]
		var q: Vector3 = poly[(i + 1) % m]
		var fp := (Vector2(p.x, p.z) - c).dot(dir) - k
		var fq := (Vector2(q.x, q.z) - c).dot(dir) - k
		if fp >= 0.0:
			out.append(p)
		if (fp >= 0.0) != (fq >= 0.0):
			out.append(p.lerp(q, fp / (fp - fq)))
	return out

## Where a street crosses the railway at grade (for the barriers and the crossing signs).
func _find_level_crossings(rail_lines: Array) -> void:
	for line in rail_lines:
		var pts: PackedVector2Array = line[0]
		var zs: PackedFloat32Array = line[1]
		for i in pts.size() - 1:
			if not zs.is_empty() and maxf(zs[i], zs[i + 1]) > 0.5:
				continue # the railway is on a bridge or embankment here: the street passes under it
			var a: Vector2 = pts[i]
			var b: Vector2 = pts[i + 1]
			var mid := (a + b) * 0.5
			var hit := map.road_at(mid.x, mid.y, -INF, 6.0)
			if hit.is_empty():
				continue
			var ri: int = hit.road
			if map.road_rank[ri] < 2 or not map.road_z[ri].is_empty():
				continue
			var rp := map.road_pts[ri]
			var j: int = hit.i
			var cross = Geometry2D.segment_intersects_segment(a, b, rp[j], rp[j + 1])
			if cross == null:
				continue
			var dup := false
			for c in crossing_points:
				if (c[0] as Vector2).distance_to(cross) < 15.0:
					dup = true
			if not dup:
				crossing_points.append([cross, ri, (b - a).normalized(), j])

# ============================================================================================ tunnels

## The underpasses (TownMap.tunnels): the street runs through the railway embankment in a lined concrete bore under the
## deck, with a portal (a header beam over the opening and wing walls that follow the slope down to the ground) at each end.
func build_tunnels() -> void:
	var passages: Array = map.raw.get("passages", [])
	if map.tunnels.is_empty() and passages.is_empty():
		return
	var group := _group("Tunnels")
	var concrete := StandardMaterial3D.new()
	concrete.vertex_color_use_as_albedo = true
	concrete.roughness = 0.92
	concrete.cull_mode = BaseMaterial3D.CULL_DISABLED
	var lamp_mat := StandardMaterial3D.new()
	lamp_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lamp_mat.albedo_color = Color(1.0, 0.9, 0.62)
	lamp_mat.emission_enabled = true
	lamp_mat.emission = Color(1.0, 0.82, 0.45)
	lamp_mat.emission_energy_multiplier = 2.5
	lamp_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mb := MeshBatch.new(false, true)
	var lb := MeshBatch.new()
	var face := Color(0.64, 0.63, 0.6)
	var lining := Color(0.27, 0.27, 0.28)
	for t in map.tunnels:
		var c: Vector2 = t.c
		var v: Vector2 = t.v
		var n := Vector2(-v.y, v.x)
		var hb: float = t.half_bore
		var hf: float = t.half_foot
		var hw: float = t.cut_half # the bore's and the cut's half width (TownMap: the street and a verge each side)
		var deck_top: float = t.top # the highest track's rail level: the header beam's top
		var roof: float = deck_top - 0.9
		var at := func(s: float, l: float, y: float) -> Vector3:
			var q := c + v * s + n * l
			return Vector3(q.x, y, q.y)
		var lo := func(s: float, l: float) -> float:
			var q := c + v * s + n * l
			return map.ground(q.x, q.y) - 0.3
		# roof underside and the header beams that close the bore's ends
		mb.flat_quad(at.call(-hb, -hw - 0.3, roof), at.call(hb, -hw - 0.3, roof), at.call(hb, hw + 0.3, roof),
			at.call(-hb, hw + 0.3, roof), Vector3.DOWN, lining.darkened(0.3))
		# the deck's top under the ballast: between the tracks and at the header's edge it is what shows from above,
		# not the open cut
		mb.flat_quad(at.call(-hb, hw + 0.3, deck_top - 0.4), at.call(hb, hw + 0.3, deck_top - 0.4), at.call(hb, -hw - 0.3, deck_top - 0.4),
			at.call(-hb, -hw - 0.3, deck_top - 0.4), Vector3.UP, face.darkened(0.15))
		for e: float in [-1.0, 1.0]:
			mb.flat_quad(at.call(e * hb, -hw - 0.3, roof), at.call(e * hb, hw + 0.3, roof), at.call(e * hb, hw + 0.3, deck_top),
				at.call(e * hb, -hw - 0.3, deck_top), Vector3(v.x, 0.0, v.y) * e, face)
			# a darker band along the lintel: the portal's frame
			mb.flat_quad(at.call(e * (hb + 0.02), -hw - 0.3, roof), at.call(e * (hb + 0.02), hw + 0.3, roof),
				at.call(e * (hb + 0.02), hw + 0.3, roof + 0.35), at.call(e * (hb + 0.02), -hw - 0.3, roof + 0.35),
				Vector3(v.x, 0.0, v.y) * e, face.darkened(0.25))
		# walls: lining inside the bore, concrete wing walls outside it in the plane the embankment is cut along
		# (TownMap.in_tunnel_cut), their top a hand over the slope as drawn (TownMap.rail_bank), down to the foot
		var steps := []
		var k := -hf
		while k < hf - 0.01:
			if absf(absf(k) - hb) > 0.05:
				steps.append(k)
			k += 1.0
		steps.append(-hb)
		steps.append(hb)
		steps.append(hf)
		steps.sort()
		for sd: float in [-1.0, 1.0]:
			var l := hw * sd
			var top_at := func(s: float) -> float:
				var q := c + v * s + n * l
				return maxf(map.rail_bank(q.x, q.y, true) + 0.08, map.ground(q.x, q.y) + 0.1)
			for j in steps.size() - 1:
				var s0: float = steps[j]
				var s1: float = steps[j + 1]
				if s1 - s0 < 0.01:
					continue
				var inside := absf((s0 + s1) * 0.5) < hb
				var top0: float = roof if inside else top_at.call(s0)
				var top1: float = roof if inside else top_at.call(s1)
				var col := lining if inside else face
				var nrm := Vector3(n.x, 0.0, n.y) * -sd
				mb.flat_quad(at.call(s0, l, lo.call(s0, l)), at.call(s1, l, lo.call(s1, l)), at.call(s1, l, top1),
					at.call(s0, l, top0), nrm, col)
		# strip lights along the roof
		var ls := -hb + 1.2
		while ls < hb - 0.5:
			lb.flat_quad(at.call(ls, -0.5, roof - 0.03), at.call(ls + 0.35, -0.5, roof - 0.03), at.call(ls + 0.35, 0.5, roof - 0.03),
				at.call(ls, 0.5, roof - 0.03), Vector3.DOWN, Color.WHITE)
			ls += 2.4
		var light := OmniLight3D.new()
		light.name = "TunnelLight"
		light.light_color = Color(1.0, 0.86, 0.6)
		light.light_energy = 1.6
		light.omni_range = maxf(hb, 6.0) + 6.0
		light.shadow_enabled = false
		light.distance_fade_enabled = true
		light.distance_fade_begin = 90.0
		light.distance_fade_length = 30.0
		light.position = at.call(0.0, 0.0, roof - 0.5)
		group.add_child(light)
	_add_passage_linings(passages, mb, lb, group, face, lining)
	_add_mesh(group, mb.commit(), concrete, "Portals")
	_add_mesh(group, lb.commit(), lamp_mat, "TunnelLamps", false)

## Architectural Polish kamienica passageway lining (tunnel=building_passage): deep recessed coffered soffit with
## transverse ceiling beam ribs, projecting masonry portal header lintels with cornice & dark shadow reveal, solid
## dressed-stone jamb pilasters flanking the portal openings on the cut walls, lower stone plinth/kerb trim along the
## interior walls, and warm recessed bay lighting. Preserves clear height y_clear and never encroaches on the road.
func _add_passage_linings(passages: Array, mb: MeshBatch, lb: MeshBatch, group: Node3D, face: Color, lining: Color) -> void:
	var soffit_col := lining.darkened(0.45)
	var beam_col := lining.darkened(0.22)
	var beam_side_col := lining.darkened(0.32)
	var wall_col := lining.lerp(face, 0.16)
	var plinth_col := lining.darkened(0.20)
	var plinth_cap_col := face.darkened(0.24)
	var lintel_col := face.darkened(0.08)
	var lintel_cap_col := face.lightened(0.06)
	var reveal_col := lining.darkened(0.48)
	var pilaster_col := face.darkened(0.14)
	var pilaster_cap_col := face.darkened(0.04)
	for p: Dictionary in passages:
		var ring := TownMap._flat(p.get("ring", []))
		if ring.size() < 3:
			continue
		if ring_area(ring) > 0.0:
			ring.reverse()
		var y_clear := _passage_clear_y(p)
		var y_soffit := y_clear + 0.09 # 9 cm coffer recess above y_clear so ribs & reveals sit cleanly at >= y_clear
		var sides: Array = p.get("sides", [])
		var rs: Array = p.get("rs", [])
		# ceiling underside: follows the LoD2 roof outline when the bridge block uses LoD2 walls, else the strip ring,
		# so the soffit meets every upper wall edge with no slit of sky
		var ceil_polys: Array[PackedVector2Array] = []
		if not rs.is_empty() and _lod2_cover(rs, ring) >= LOD2_MIN_COVER:
			for f in rs:
				if not f is Array or f.size() < 9:
					continue
				var pl := PackedVector2Array()
				for j in range(0, f.size() - 2, 3):
					var q := Vector2(float(f[j]), float(f[j + 1]))
					if pl.is_empty() or pl[pl.size() - 1].distance_to(q) > 0.01:
						pl.append(q)
				if pl.size() > 2 and pl[0].distance_to(pl[pl.size() - 1]) < 0.01:
					pl.remove_at(pl.size() - 1)
				if pl.size() >= 3:
					ceil_polys.append(pl)
		if ceil_polys.is_empty():
			ceil_polys.append(ring)
		for pl in ceil_polys:
			var tris := Geometry2D.triangulate_polygon(pl)
			if tris.is_empty():
				tris = Geometry2D.triangulate_delaunay(pl)
			for k in range(0, tris.size(), 3):
				var a := pl[tris[k]]
				var b := pl[tris[k + 1]]
				var c := pl[tris[k + 2]]
				mb.flat_tri(Vector3(a.x, y_soffit, a.y), Vector3(b.x, y_soffit, b.y), Vector3(c.x, y_soffit, c.y),
					Vector3.DOWN, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, soffit_col)
		# cut side walls: warm dark masonry wall, lower stone plinth/kerb trim, upper soffit cornice, and solid masonry
		# jamb pilasters inset along the cut wall flanking each portal opening (flush against wall, never narrowing street)
		var long_ax := Vector2.ZERO
		var best_side_ln := 0.0
		for s in sides:
			var a := Vector2(float(s[0]), float(s[1]))
			var b := Vector2(float(s[2]), float(s[3]))
			var ln := a.distance_to(b)
			if ln < 0.2:
				continue
			var t := (b - a) / ln
			if ln > best_side_ln:
				best_side_ln = ln
				long_ax = t
			var in_n := Vector2(float(s[4]), float(s[5])).normalized()
			var n3 := Vector3(in_n.x, 0.0, in_n.y)
			var t3 := Vector3(t.x, 0.0, t.y)
			var ga := map.ground(a.x, a.y)
			var gb := map.ground(b.x, b.y)
			var ya := ga - 0.3
			var yb := gb - 0.3
			var ypa := minf(ga + 0.72, y_clear - 0.6)
			var ypb := minf(gb + 0.72, y_clear - 0.6)
			# upper interior masonry wall (5 cm proud of cut face to avoid z-fighting)
			var wa := a + in_n * 0.05
			var wb := b + in_n * 0.05
			mb.flat_quad(Vector3(wa.x, ypa, wa.y), Vector3(wb.x, ypb, wb.y), Vector3(wb.x, y_soffit, wb.y),
				Vector3(wa.x, y_soffit, wa.y), n3, wall_col)
			mb.flat_quad(Vector3(a.x, ypa, a.y), Vector3(wa.x, ypa, wa.y), Vector3(wa.x, y_soffit, wa.y),
				Vector3(a.x, y_soffit, a.y), -t3, wall_col.darkened(0.18))
			mb.flat_quad(Vector3(wb.x, ypb, wb.y), Vector3(b.x, ypb, b.y), Vector3(b.x, y_soffit, b.y),
				Vector3(wb.x, y_soffit, wb.y), t3, wall_col.darkened(0.18))
			# lower stone plinth / kerb trim along the wall base (9 cm proud, 72 cm high, stepped top cap)
			var pa := a + in_n * 0.09
			var pb := b + in_n * 0.09
			mb.flat_quad(Vector3(pa.x, ya, pa.y), Vector3(pb.x, yb, pb.y), Vector3(pb.x, ypb, pb.y),
				Vector3(pa.x, ypa, pa.y), n3, plinth_col)
			mb.flat_quad(Vector3(wa.x, ypa, wa.y), Vector3(wb.x, ypb, wb.y), Vector3(pb.x, ypb, pb.y),
				Vector3(pa.x, ypa, pa.y), Vector3.UP, plinth_cap_col)
			mb.flat_quad(Vector3(a.x, ya, a.y), Vector3(pa.x, ya, pa.y), Vector3(pa.x, ypa, pa.y),
				Vector3(a.x, ypa, a.y), -t3, plinth_col.darkened(0.15))
			mb.flat_quad(Vector3(pb.x, yb, pb.y), Vector3(b.x, yb, b.y), Vector3(b.x, ypb, b.y),
				Vector3(pb.x, ypb, pb.y), t3, plinth_col.darkened(0.15))
			# upper interior frieze / cornice moulding meeting the coffered ceiling
			var fa := a + in_n * 0.08
			var fb := b + in_n * 0.08
			var y_frieze := y_clear - 0.08
			mb.flat_quad(Vector3(fa.x, y_frieze, fa.y), Vector3(fb.x, y_frieze, fb.y), Vector3(fb.x, y_soffit, fb.y),
				Vector3(fa.x, y_soffit, fa.y), n3, face.darkened(0.32))
			mb.flat_quad(Vector3(wa.x, y_frieze, wa.y), Vector3(wb.x, y_frieze, wb.y), Vector3(fb.x, y_frieze, fb.y),
				Vector3(fa.x, y_frieze, fa.y), Vector3.DOWN, lining.darkened(0.42))
			# solid masonry jamb pilasters flanking the portal openings at both ends of the cut wall
			if ln >= 1.2:
				var pw := minf(0.52, ln * 0.18)
				for end_i in 2:
					var s0 := -0.08 if end_i == 0 else ln - pw
					var s1 := pw if end_i == 0 else ln + 0.08
					var q0 := a + t * s0
					var q1 := a + t * s1
					var gp := map.ground((q0.x + q1.x) * 0.5, (q0.y + q1.y) * 0.5)
					var y_pb := minf(gp + 0.76, y_clear - 0.56)
					var y_cap0 := maxf(y_pb + 0.15, y_clear - 0.26)
					# plinth base, dressed masonry shaft, and corbelled capital supporting the portal header
					_add_passage_pilaster_tier(mb, q0, q1, in_n, t, gp - 0.3, y_pb, 0.13, plinth_col.lightened(0.05), plinth_cap_col)
					_add_passage_pilaster_tier(mb, q0, q1, in_n, t, y_pb, y_cap0, 0.11, pilaster_col, pilaster_col.darkened(0.14))
					_add_passage_pilaster_tier(mb, q0, q1, in_n, t, y_cap0, y_clear, 0.14, pilaster_cap_col, pilaster_cap_col.darkened(0.16), true)
		# bold projecting architectural portal header lintels, upper cornice, central keystone & dark shadow reveal
		var nr := ring.size()
		var edge_cut: Array[bool] = []
		var edge_out: Array[Vector2] = []
		edge_cut.resize(nr)
		edge_out.resize(nr)
		for i in nr:
			var a := ring[i]
			var b := ring[(i + 1) % nr]
			var out2 := Vector2(-(b.y - a.y), b.x - a.x).normalized() if a.distance_to(b) >= 0.05 else Vector2.ZERO
			edge_out[i] = out2
			edge_cut[i] = out2 == Vector2.ZERO or _is_passage_cut_edge(a, b, out2, sides)
		for i in nr:
			if edge_cut[i]:
				continue
			var a := ring[i]
			var b := ring[(i + 1) % nr]
			var elen := a.distance_to(b)
			if elen < 0.2:
				continue
			var out2 := edge_out[i]
			var t := (b - a) / elen
			var o3 := Vector3(out2.x, 0.0, out2.y)
			var t3 := Vector3(t.x, 0.0, t.y)
			var prev_cut := edge_cut[(i - 1 + nr) % nr]
			var next_cut := edge_cut[(i + 1) % nr]
			var ni := (i + 1) % nr
			# 1. dark recessed shadow reveal tucked under the portal edge from y_clear up to y_soffit
			var ra := a + _passage_portal_off(i, i, nr, edge_cut, edge_out, -0.26)
			var rb := b + _passage_portal_off(ni, i, nr, edge_cut, edge_out, -0.26)
			mb.flat_quad(Vector3(a.x, y_clear, a.y), Vector3(b.x, y_clear, b.y),
				Vector3(rb.x, y_clear, rb.y), Vector3(ra.x, y_clear, ra.y), Vector3.DOWN, reveal_col)
			mb.flat_quad(Vector3(rb.x, y_clear, rb.y), Vector3(ra.x, y_clear, ra.y),
				Vector3(ra.x, y_soffit, ra.y), Vector3(rb.x, y_soffit, rb.y), -o3, lining.darkened(0.38))
			if prev_cut:
				mb.flat_quad(Vector3(a.x, y_clear, a.y), Vector3(ra.x, y_clear, ra.y),
					Vector3(ra.x, y_soffit, ra.y), Vector3(a.x, y_soffit, a.y), -t3, reveal_col)
			if next_cut:
				mb.flat_quad(Vector3(rb.x, y_clear, rb.y), Vector3(b.x, y_clear, b.y),
					Vector3(b.x, y_soffit, b.y), Vector3(rb.x, y_soffit, rb.y), t3, reveal_col)
			# 2. projecting masonry portal header lintel beam (y_clear .. y_clear + 0.32, 16 cm proud)
			var y_lin := y_clear + 0.32
			var la := a + _passage_portal_off(i, i, nr, edge_cut, edge_out, 0.16)
			var lb2 := b + _passage_portal_off(ni, i, nr, edge_cut, edge_out, 0.16)
			mb.flat_quad(Vector3(la.x, y_clear, la.y), Vector3(lb2.x, y_clear, lb2.y),
				Vector3(lb2.x, y_lin, lb2.y), Vector3(la.x, y_lin, la.y), o3, lintel_col)
			mb.flat_quad(Vector3(a.x, y_clear, a.y), Vector3(b.x, y_clear, b.y),
				Vector3(lb2.x, y_clear, lb2.y), Vector3(la.x, y_clear, la.y), Vector3.DOWN, face.darkened(0.32))
			if prev_cut:
				mb.flat_quad(Vector3(a.x, y_clear, a.y), Vector3(la.x, y_clear, la.y),
					Vector3(la.x, y_lin, la.y), Vector3(a.x, y_lin, a.y), -t3, face.darkened(0.20))
			if next_cut:
				mb.flat_quad(Vector3(lb2.x, y_clear, lb2.y), Vector3(b.x, y_clear, b.y),
					Vector3(b.x, y_lin, b.y), Vector3(lb2.x, y_lin, lb2.y), t3, face.darkened(0.20))
			# 3. projecting upper lintel cornice / drip moulding (y_clear + 0.32 .. y_clear + 0.40, 21 cm proud)
			var y_cor := y_clear + 0.40
			var ca := a + _passage_portal_off(i, i, nr, edge_cut, edge_out, 0.21)
			var cb := b + _passage_portal_off(ni, i, nr, edge_cut, edge_out, 0.21)
			mb.flat_quad(Vector3(ca.x, y_lin, ca.y), Vector3(cb.x, y_lin, cb.y),
				Vector3(cb.x, y_cor, cb.y), Vector3(ca.x, y_cor, ca.y), o3, lintel_cap_col)
			mb.flat_quad(Vector3(a.x, y_cor, a.y), Vector3(b.x, y_cor, b.y),
				Vector3(cb.x, y_cor, cb.y), Vector3(ca.x, y_cor, ca.y), Vector3.UP, face.lightened(0.10))
			mb.flat_quad(Vector3(la.x, y_lin, la.y), Vector3(lb2.x, y_lin, lb2.y),
				Vector3(cb.x, y_lin, cb.y), Vector3(ca.x, y_lin, ca.y), Vector3.DOWN, face.darkened(0.34))
			if prev_cut:
				mb.flat_quad(Vector3(a.x, y_lin, a.y), Vector3(ca.x, y_lin, ca.y),
					Vector3(ca.x, y_cor, ca.y), Vector3(a.x, y_cor, a.y), -t3, face.darkened(0.16))
			if next_cut:
				mb.flat_quad(Vector3(cb.x, y_lin, cb.y), Vector3(b.x, y_lin, b.y),
					Vector3(b.x, y_cor, b.y), Vector3(cb.x, y_cor, cb.y), t3, face.darkened(0.16))
			# 4. central stone keystone block on portal spans >= 2.6 m (stays at >= y_clear, <= y_clear + 0.44 < eave)
			if elen >= 2.6:
				var km := (a + b) * 0.5
				var ka := km - t * 0.22
				var kb := km + t * 0.22
				var ko := out2 * 0.23
				var kfa := ka + ko
				var kfb := kb + ko
				var y_key := y_clear + 0.44
				var key_col := face.lightened(0.04)
				mb.flat_quad(Vector3(kfa.x, y_clear, kfa.y), Vector3(kfb.x, y_clear, kfb.y),
					Vector3(kfb.x, y_key, kfb.y), Vector3(kfa.x, y_key, kfa.y), o3, key_col)
				mb.flat_quad(Vector3(ka.x, y_key, ka.y), Vector3(kb.x, y_key, kb.y),
					Vector3(kfb.x, y_key, kfb.y), Vector3(kfa.x, y_key, kfa.y), Vector3.UP, face.lightened(0.12))
				mb.flat_quad(Vector3(ka.x, y_clear, ka.y), Vector3(kb.x, y_clear, kb.y),
					Vector3(kfb.x, y_clear, kfb.y), Vector3(kfa.x, y_clear, kfa.y), Vector3.DOWN, face.darkened(0.32))
				mb.flat_quad(Vector3(ka.x, y_clear, ka.y), Vector3(kfa.x, y_clear, kfa.y),
					Vector3(kfa.x, y_key, kfa.y), Vector3(ka.x, y_key, ka.y), -t3, face.darkened(0.14))
				mb.flat_quad(Vector3(kfb.x, y_clear, kfb.y), Vector3(kb.x, y_clear, kb.y),
					Vector3(kb.x, y_key, kb.y), Vector3(kfb.x, y_key, kfb.y), t3, face.darkened(0.14))
		# transverse structural ceiling beam ribs clipped cleanly inside ring, plus recessed bay strip lights
		var cen := Vector2.ZERO
		for q in ring:
			cen += q
		cen /= ring.size()
		var rect := min_rect(ring)
		var ax: Vector2 = long_ax if long_ax.length_squared() > 0.5 else ((rect[1] as Vector2) if not rect.is_empty() else Vector2.RIGHT)
		var ay := Vector2(-ax.y, ax.x)
		var u_min := INF
		var u_max := -INF
		for q in ring:
			var u := (q - cen).dot(ax)
			u_min = minf(u_min, u)
			u_max = maxf(u_max, u)
		var span := (u_max - u_min) * 0.5
		var rib_us: Array[float] = []
		var rib_step := 2.4
		var inner_len := (u_max - u_min) - 1.7
		if inner_len >= 0.4:
			var n_ribs := maxi(1, int(floor(inner_len / rib_step)) + 1)
			var u_start := (u_min + u_max) * 0.5 - float(n_ribs - 1) * rib_step * 0.5
			var rib_hw := 0.13
			var ax3 := Vector3(ax.x, 0.0, ax.y)
			var ay3 := Vector3(ay.x, 0.0, ay.y)
			for ri in n_ribs:
				var ru := u_start + float(ri) * rib_step
				var sp0 := _passage_ring_span(ring, cen, ax, ay, ru - rib_hw)
				var sp1 := _passage_ring_span(ring, cen, ax, ay, ru + rib_hw)
				if sp0.x >= sp0.y or sp1.x >= sp1.y:
					continue
				var v0 := maxf(sp0.x, sp1.x) + 0.04
				var v1 := minf(sp0.y, sp1.y) - 0.04
				if v1 - v0 < 0.8:
					continue
				rib_us.append(ru)
				var p00 := cen + ax * (ru - rib_hw) + ay * v0
				var p01 := cen + ax * (ru - rib_hw) + ay * v1
				var p11 := cen + ax * (ru + rib_hw) + ay * v1
				var p10 := cen + ax * (ru + rib_hw) + ay * v0
				mb.flat_quad(Vector3(p00.x, y_clear, p00.y), Vector3(p01.x, y_clear, p01.y),
					Vector3(p11.x, y_clear, p11.y), Vector3(p10.x, y_clear, p10.y), Vector3.DOWN, beam_col)
				mb.flat_quad(Vector3(p00.x, y_clear, p00.y), Vector3(p01.x, y_clear, p01.y),
					Vector3(p01.x, y_soffit, p01.y), Vector3(p00.x, y_soffit, p00.y), -ax3, beam_side_col)
				mb.flat_quad(Vector3(p11.x, y_clear, p11.y), Vector3(p10.x, y_clear, p10.y),
					Vector3(p10.x, y_soffit, p10.y), Vector3(p11.x, y_soffit, p11.y), ax3, beam_side_col)
				mb.flat_quad(Vector3(p10.x, y_clear, p10.y), Vector3(p00.x, y_clear, p00.y),
					Vector3(p00.x, y_soffit, p00.y), Vector3(p10.x, y_soffit, p10.y), -ay3, beam_side_col)
				mb.flat_quad(Vector3(p01.x, y_clear, p01.y), Vector3(p11.x, y_clear, p11.y),
					Vector3(p11.x, y_soffit, p11.y), Vector3(p01.x, y_soffit, p01.y), ay3, beam_side_col)
		# ceiling strip lights tucked cleanly into the recessed coffer bays between ribs, plus warm interior fill
		var lamp_us: Array[float] = []
		if rib_us.size() >= 2:
			for ri in rib_us.size() - 1:
				lamp_us.append((rib_us[ri] + rib_us[ri + 1]) * 0.5)
		else:
			lamp_us.append((u_min + u_max) * 0.5)
		for lu in lamp_us:
			var lsp := _passage_ring_span(ring, cen, ax, ay, lu)
			var vc := (lsp.x + lsp.y) * 0.5 if lsp.x < lsp.y else 0.0
			var lc := cen + ax * lu + ay * vc
			var p0 := lc - ax * 0.2 - ay * 0.45
			var p1 := lc + ax * 0.2 - ay * 0.45
			var p2 := lc + ax * 0.2 + ay * 0.45
			var p3 := lc - ax * 0.2 + ay * 0.45
			lb.flat_quad(Vector3(p0.x, y_soffit - 0.015, p0.y), Vector3(p1.x, y_soffit - 0.015, p1.y),
				Vector3(p2.x, y_soffit - 0.015, p2.y), Vector3(p3.x, y_soffit - 0.015, p3.y), Vector3.DOWN, Color.WHITE)
		var light := OmniLight3D.new()
		light.name = "PassageLight"
		light.light_color = Color(1.0, 0.86, 0.6)
		light.light_energy = 1.4
		light.omni_range = maxf(span, 4.0) + 5.0
		light.shadow_enabled = false
		light.distance_fade_enabled = true
		light.distance_fade_begin = 90.0
		light.distance_fade_length = 30.0
		light.position = Vector3(cen.x, y_clear - 0.45, cen.y)
		group.add_child(light)

## Mitred offset vector for a portal header/reveal vertex meeting another non-cut edge, or straight normal at a cut wall.
static func _passage_portal_off(vi: int, edge_i: int, nr: int, edge_cut: Array[bool], edge_out: Array[Vector2], dist: float) -> Vector2:
	var other_i := (vi - 1 + nr) % nr if vi == edge_i else (edge_i + 1) % nr
	var n0 := edge_out[edge_i]
	if edge_cut[other_i]:
		return n0 * dist
	var n1 := edge_out[other_i]
	var dot := n0.dot(n1)
	if dot < -0.75:
		return n0 * dist
	var m := (n0 + n1) * (dist / maxf(0.5, 1.0 + dot))
	var cap := absf(dist) * 1.55
	return m.normalized() * cap if m.length() > cap else m

## One masonry tier of a passage jamb pilaster projecting `depth` m along `in_n` from segment q0..q1.
static func _add_passage_pilaster_tier(mb: MeshBatch, q0: Vector2, q1: Vector2, in_n: Vector2, t: Vector2,
		y0: float, y1: float, depth: float, col: Color, side_col: Color, cap_bottom := false) -> void:
	if y1 <= y0 + 0.01:
		return
	var f0 := q0 + in_n * depth
	var f1 := q1 + in_n * depth
	var n3 := Vector3(in_n.x, 0.0, in_n.y)
	var t3 := Vector3(t.x, 0.0, t.y)
	mb.flat_quad(Vector3(f0.x, y0, f0.y), Vector3(f1.x, y0, f1.y), Vector3(f1.x, y1, f1.y), Vector3(f0.x, y1, f0.y), n3, col)
	mb.flat_quad(Vector3(q0.x, y0, q0.y), Vector3(f0.x, y0, f0.y), Vector3(f0.x, y1, f0.y), Vector3(q0.x, y1, q0.y), -t3, side_col)
	mb.flat_quad(Vector3(f1.x, y0, f1.y), Vector3(q1.x, y0, q1.y), Vector3(q1.x, y1, q1.y), Vector3(f1.x, y1, f1.y), t3, side_col)
	mb.flat_quad(Vector3(q0.x, y1, q0.y), Vector3(q1.x, y1, q1.y), Vector3(f1.x, y1, f1.y), Vector3(f0.x, y1, f0.y), Vector3.UP, col.lightened(0.08))
	if cap_bottom:
		mb.flat_quad(Vector3(q0.x, y0, q0.y), Vector3(q1.x, y0, q1.y), Vector3(f1.x, y0, f1.y), Vector3(f0.x, y0, f0.y), Vector3.DOWN, col.darkened(0.28))

## Transverse interval [v_lo, v_hi] along `cross` where the line `origin + axis * u + cross * v` lies inside `ring`.
static func _passage_ring_span(ring: PackedVector2Array, origin: Vector2, axis: Vector2, cross: Vector2, u: float) -> Vector2:
	var p0 := origin + axis * u
	var hits: Array[float] = []
	var n := ring.size()
	for i in n:
		var a := ring[i] - p0
		var b := ring[(i + 1) % n] - p0
		var ua := a.dot(axis)
		var ub := b.dot(axis)
		if (ua <= 0.0 and ub > 0.0) or (ub <= 0.0 and ua > 0.0):
			var frac := -ua / (ub - ua)
			hits.append(lerpf(a.dot(cross), b.dot(cross), frac))
	if hits.size() < 2:
		return Vector2(1.0, -1.0)
	hits.sort()
	return Vector2(hits[0], hits[hits.size() - 1])

# ============================================================================================ buildings

## (How far a building's walls stand out from their footprint, _wall_pushes(), and its index travel through
## _add_building as `push` and `bi`, so buildings can be built on several threads.)

## Terraced houses, garages and sheds put walls in one plane facing one way. Both draw, they z-fight, and each
## has its own window layout, so patches of facade flip with every camera move.
## Where two such walls lie within SHARED_TOL of one plane, the lower building (the later one on a tie) does not
## draw its wall over the stretch the taller one covers: it is recorded as a cut in _cuts, which _wall() honours.
## Walls that are close to coplanar but not quite (up to 0.25 m) still stand out: the lower building (the later one
## on a tie) steps a few centimetres out, one step further per building it hides.
const SHARED_TOL := 0.04 ## m: walls this near one plane count as the same face
var wall_plan_enabled := true ## tests switch it off to see the raw overlaps
var log_walls := false ## tests set it to collect every wall rectangle drawn into wall_log
var wall_log: Array = [] ## [building, a, b, bottom at a, bottom at b, top at a, top at b, outward] in map x, y
var _cuts := {} ## building -> [[a, b, s0, s1, y0, y1, covered_to], ...] stretches of its wall edge a-b that are not drawn

func _wall_pushes(skip := {}) -> Dictionary:
	return _wall_plan(skip).push

## Absolute base and eave heights of building bi, as _add_building will place them.
func _bld_range(bi: int) -> Vector2:
	var ring := map.bld_rings[bi]
	var lo := INF
	var hi := -INF
	for p in ring:
		var g := map.ground(p.x, p.y)
		lo = minf(lo, g)
		hi = maxf(hi, g)
	var b: Array = map.buildings[bi]
	var extra: Dictionary = b[6] if b.size() > 6 and b[6] is Dictionary else {}
	return Vector2(lo - 0.5, hi + float(extra.get("eh", b[1])))

## skip: {building index: true} for buildings that are not drawn (landmark models, shaft houses): they hide nothing.
func _wall_plan(skip := {}) -> Dictionary:
	_cuts = {}
	if not wall_plan_enabled:
		return {"push": {}, "cuts": _cuts}
	# every building's outline walls on WorkerThreadPool (_wall_edges only reads the map), gathered in building order
	var todo := PackedInt32Array()
	for bi in map.buildings.size():
		if map.bld_rings[bi].size() >= 3 and not skip.has(bi):
			todo.append(bi)
	var walls: Array = []
	walls.resize(todo.size())
	_run_group(_wall_edges_task.bind(todo, walls), todo.size(), "Open world wall plan")
	var edges: Array = []
	var cells := {}
	for wi in todo.size():
		var bi := todo[wi]
		for we in walls[wi]:
			var a: Vector2 = we[0]
			var b: Vector2 = we[1]
			var ln := a.distance_to(b)
			if ln < 0.1:
				continue
			var t := (b - a) / ln
			var out: Vector2 = we[2]
			var ei := edges.size()
			edges.append([bi, a, t, ln, out, float(we[3]), float(we[4])])
			# every 10 m cell the edge passes through, so a long wall meets a neighbour beside any part of it
			var steps := int(ln / 5.0) + 1
			var seen := {}
			for k in steps + 1:
				var q := a + t * (ln * float(k) / float(steps))
				var cell := Vector2i(floori(q.x * 0.1), floori(q.y * 0.1))
				if seen.has(cell):
					continue
				seen[cell] = true
				if not cells.has(cell):
					cells[cell] = []
				cells[cell].append(ei)
	var below := {} # building -> buildings that hide part of its wall
	var done := {}
	var ranges := {}
	for cell: Vector2i in cells:
		var near: Array = [] # edges sampled in this cell or one beside it (samples are 5 m apart, cells 10 m)
		for dx in range(-1, 2):
			for dy in range(-1, 2):
				near.append_array(cells.get(cell + Vector2i(dx, dy), []))
		for ei: int in cells[cell]:
			var e: Array = edges[ei]
			for oi: int in near:
				var o: Array = edges[oi]
				if o[0] <= e[0] or (e[4] as Vector2).dot(o[4]) < 0.99:
					continue
				var pair := ei * 1000003 + oi
				if done.has(pair):
					continue
				var ea: Vector2 = e[1]
				var et: Vector2 = e[2]
				var nrm := Vector2(-et.y, et.x)
				var oa: Vector2 = o[1]
				var ob: Vector2 = oa + (o[2] as Vector2) * float(o[3])
				var da := (oa - ea).dot(nrm)
				var db := (ob - ea).dot(nrm)
				if absf(da) > 0.25 or absf(db) > 0.25:
					continue
				var s0: float = (oa - ea).dot(et)
				var s1: float = (ob - ea).dot(et)
				var lo := maxf(0.0, minf(s0, s1))
				var hi := minf(float(e[3]), maxf(s0, s1))
				if hi - lo < 0.1:
					continue
				done[pair] = true
				for bi in [e[0], o[0]]:
					if not ranges.has(bi):
						ranges[bi] = _bld_range(bi)
				# the one whose eave is lower where they stand (equal: the later index)
				var lower: int = e[0] if float((ranges[e[0]] as Vector2).y) < float((ranges[o[0]] as Vector2).y) else o[0]
				var upper: int = o[0] if lower == e[0] else e[0]
				if maxf(absf(da), absf(db)) <= SHARED_TOL:
					# one plane: the lower building leaves the shared stretch out
					var edge_l: Array = e if lower == e[0] else o
					var edge_u: Array = o if lower == e[0] else e
					var pa: Vector2 = ea + et * lo
					var pb: Vector2 = ea + et * hi
					var la: Vector2 = edge_l[1]
					var lt: Vector2 = edge_l[2]
					var sl0 := (pa - la).dot(lt)
					var sl1 := (pb - la).dot(lt)
					if sl0 > sl1:
						var sw := pa
						pa = pb
						pb = sw
						sl0 = (pa - la).dot(lt)
						sl1 = (pb - la).dot(lt)
					var rl: Vector2 = ranges[lower]
					var ru: Vector2 = ranges[upper]
					if not _cuts.has(lower):
						_cuts[lower] = []
					# up to the taller wall's top (it may slope with its roof), or the lower one's own top plus the
					# parapet a flat roof stands on its eave
					var y1a := minf(_edge_top(edge_u, pa), _edge_top(edge_l, pa) + 0.7)
					var y1b := minf(_edge_top(edge_u, pb), _edge_top(edge_l, pb) + 0.7)
					_cuts[lower].append([la, la + lt * float(edge_l[3]), sl0, sl1, maxf(rl.x, ru.x), y1a, y1b])
				else:
					# near but not on one plane: how far the lower wall stands in front of the upper one (negative: behind)
					var sep := (da + db) * 0.5 * signf(nrm.dot(e[4]))
					if lower != e[0]:
						sep = -sep
					if sep > -0.04:
						if not below.has(lower):
							below[lower] = {}
						below[lower][upper] = minf(float(below[lower].get(upper, INF)), sep)
	var push := {}
	for round in 6:
		for lower: int in below:
			var need := 0.0
			for upper: int in below[lower]:
				need = maxf(need, float(push.get(upper, 0.0)) + 0.04 - float(below[lower][upper]))
			push[lower] = need
	return {"push": push, "cuts": _cuts}

## _wall_plan's task i: the outline walls of building todo[i], into walls[i].
func _wall_edges_task(i: int, todo: PackedInt32Array, walls: Array) -> void:
	var bi := todo[i]
	walls[i] = _wall_edges(bi, map.bld_rings[bi])

## Runs task(i) for every i below count on WorkerThreadPool and waits for it (serving the RenderingServer meanwhile on the
## main thread, see _join_streets). The tasks may only read shared state and write their own slots. Threads as the
## streets use them in a release build (see _street_start); a debug build's GDScript calls contend across threads, and
## more than two there slowed the steps building beside it more than they saved (a cold open world, 12 cores).
func _run_group(task: Callable, count: int, label: String) -> void:
	if count == 0:
		return
	var threads := maxi(1, OS.get_processor_count() - 4)
	if OS.is_debug_build():
		threads = mini(threads, 2)
	_join_streets(WorkerThreadPool.add_group_task(task, count, threads, true, label))

## Height of a plan edge's top above its point p (on the edge's line).
func _edge_top(edge: Array, p: Vector2) -> float:
	var f := clampf((p - (edge[1] as Vector2)).dot(edge[2]) / maxf(float(edge[3]), 1e-3), 0.0, 1.0)
	return lerpf(float(edge[5]), float(edge[6]), f)

## The stretches of wall a-b (either direction) of the current building that _wall_plan() leaves out, as
## [[s0, s1, y0, y1 at s0, y1 at s1], ...] with s in metres from a: the wall is not drawn from y0 up to the line y1.
func _wall_cuts_for(a: Vector2, b: Vector2, bi: int) -> Array:
	var res: Array = []
	var recs: Array = _cuts.get(bi, [])
	if recs.is_empty():
		return res
	var ln := a.distance_to(b)
	for r in recs:
		var ra: Vector2 = r[0]
		var rb: Vector2 = r[1]
		if ra.distance_to(a) < 0.02 and rb.distance_to(b) < 0.02:
			res.append([r[2], r[3], r[4], r[5], r[6]])
		elif ra.distance_to(b) < 0.02 and rb.distance_to(a) < 0.02:
			res.append([ln - float(r[3]), ln - float(r[2]), r[4], r[6], r[5]])
	return res

## True if the plan leaves the whole of wall a-b out from y_from to y_to because a taller building's wall covers it.
func _parapet_covered(a: Vector2, b: Vector2, y_from: float, y_to: float, bi: int) -> bool:
	var ln := a.distance_to(b)
	for c in _wall_cuts_for(a, b, bi):
		if float(c[0]) <= 0.05 and float(c[1]) >= ln - 0.05 and float(c[2]) <= y_from + 0.01 and float(c[3]) >= y_to - 0.01 and float(c[4]) >= y_to - 0.01:
			return true
	return false

## One wall a-b (map x, y) from y_lo up to the heights top_a (at a) and top_b (at b): quads standing `push` out of the
## plane, minus the stretches _wall_plan() cut. UV.x is metres from the wall's start, UV.y metres over `hi`; UV2 carries
## the seed, kind, the wall's length and (when the top is level) its height, which the shader turns into quoins and a
## cornice (see building.gdshader). rec: the chunk's records (_building_meshes) that building bi's walls go in.
func _wall(mb: MeshBatch, a: Vector2, b: Vector2, y_lo: float, top_a: float, top_b: float, out: Vector3, color: Color, hi: float, seed: float, code: float, bi := -1, push := 0.0, rec := {}) -> void:
	var ln := a.distance_to(b)
	if ln < 0.01:
		return
	if bi >= 0 and not rec.is_empty(): # what the car meets (see _building_meshes): the wall's line, pushed out as drawn, and its outside
		var o := Vector2(out.x, out.z).normalized()
		var po := o * push
		var drawn: Dictionary = rec.faces
		if not drawn.has(bi):
			drawn[bi] = PackedFloat32Array()
		drawn[bi].append_array(PackedFloat32Array([a.x + po.x, a.y + po.y, b.x + po.x, b.y + po.y, o.x, o.y]))
	var t := (b - a) / ln
	var level := absf(top_a - top_b) < 0.05
	var uv2 := Vector2(seed + (roundf((top_a - hi) * 10.0) if level else 0.0), code + 20.0 * minf(roundf(ln * 10.0), 4000.0))
	var cuts := _wall_cuts_for(a, b, bi)
	# slice the wall at every cut boundary; within a slice a cut either covers it or it does not
	var marks := [0.0, ln]
	for c in cuts:
		for s: float in [c[0], c[1]]:
			if s > 0.01 and s < ln - 0.01:
				marks.append(s)
	marks.sort()
	var po := out * push
	for k in marks.size() - 1:
		var s0: float = marks[k]
		var s1: float = marks[k + 1]
		if s1 - s0 < 0.01:
			continue
		var mid := (s0 + s1) * 0.5
		# each cut covering this slice as [y from at s0, at s1, y to at s0, at s1], lowest first
		var gaps: Array = []
		for c in cuts:
			if mid > c[0] and mid < c[1]:
				var span: float = maxf(float(c[1]) - float(c[0]), 1e-3)
				var ya: float = lerpf(float(c[3]), float(c[4]), (s0 - float(c[0])) / span)
				var yb: float = lerpf(float(c[3]), float(c[4]), (s1 - float(c[0])) / span)
				gaps.append([float(c[2]), float(c[2]), ya, yb])
		gaps.sort_custom(func(p, q): return p[0] < q[0])
		var ta0: float = top_a + (top_b - top_a) * s0 / ln
		var ta1: float = top_a + (top_b - top_a) * s1 / ln
		var pa := a + t * s0
		var pb := a + t * s1
		var lo_a := y_lo
		var lo_b := y_lo
		var pieces: Array = [] # [bottom at s0, bottom at s1, top at s0, top at s1]
		for g in gaps:
			if g[0] > lo_a + 0.01 or g[1] > lo_b + 0.01:
				pieces.append([lo_a, lo_b, g[0], g[1]])
			lo_a = maxf(lo_a, g[2])
			lo_b = maxf(lo_b, g[3])
		pieces.append([lo_a, lo_b, ta0, ta1])
		for pc in pieces:
			var y0a: float = pc[0]
			var y0b: float = pc[1]
			var y1a: float = pc[2]
			var y1b: float = pc[3]
			var da := y1a - y0a
			var db := y1b - y0b
			if da < 0.01 and db < 0.01:
				continue
			if da < 0.0 or db < 0.0:
				# the top dips under the bottom across this slice (a sloped cut meets a sloped top): keep the triangle where it does not
				var f := da / (da - db)
				var pcx := a + t * lerpf(s0, s1, f)
				var yc := lerpf(y0a, y0b, f)
				var tri_pts: Array = [Vector3(pcx.x, yc, pcx.y), Vector3(pb.x, y0b, pb.y), Vector3(pb.x, y1b, pb.y)] if da < 0.0 else [Vector3(pa.x, y0a, pa.y), Vector3(pcx.x, yc, pcx.y), Vector3(pa.x, y1a, pa.y)]
				var tri_s: Array = [lerpf(s0, s1, f), s1, s1] if da < 0.0 else [s0, lerpf(s0, s1, f), s0]
				var tri_y: Array = [yc, y0b, y1b] if da < 0.0 else [y0a, yc, y1a]
				mb.flat_tri(tri_pts[0] + po, tri_pts[1] + po, tri_pts[2] + po, out, Vector2(tri_s[0], tri_y[0] - hi), Vector2(tri_s[1], tri_y[1] - hi), Vector2(tri_s[2], tri_y[2] - hi), color, uv2)
				continue
			mb.flat_quad(Vector3(pa.x, y0a, pa.y) + po, Vector3(pb.x, y0b, pb.y) + po, Vector3(pb.x, y1b, pb.y) + po, Vector3(pa.x, y1a, pa.y) + po, out, color,
				[Vector2(s0, y0a - hi), Vector2(s1, y0b - hi), Vector2(s1, y1b - hi), Vector2(s0, y1a - hi)], uv2)
			if log_walls and not rec.is_empty():
				var walls: Dictionary = rec.log
				if not walls.has(bi):
					walls[bi] = []
				(walls[bi] as Array).append([bi, Vector2(pa.x, pa.y) + Vector2(po.x, po.z), Vector2(pb.x, pb.y) + Vector2(po.x, po.z), y0a, y0b, y1a, y1b, Vector2(out.x, out.z)])

## The outline walls of building bi as [a, b, outward unit normal on the map, absolute top height at a, at b]: the
## footprint's edges, or for a measured (LoD2) building the roof plane edges that no other plane shares, which is where
## _add_lod2_roof builds walls.
func _wall_edges(bi: int, ring: PackedVector2Array) -> Array:
	var b: Array = map.buildings[bi]
	var extra: Dictionary = b[6] if b.size() > 6 and b[6] is Dictionary else {}
	var planes: Array[PackedVector2Array] = []
	var heights: Array[PackedFloat32Array] = [] # roof corner heights over the building's highest ground
	for face in extra.get("rs", []):
		if not face is Array or face.size() < 9:
			continue
		var pl := PackedVector2Array()
		var zs := PackedFloat32Array()
		for j in range(0, face.size() - 2, 3):
			var q := Vector2(float(face[j]), float(face[j + 1]))
			if pl.is_empty() or pl[pl.size() - 1].distance_to(q) > 0.01:
				pl.append(q)
				zs.append(float(face[j + 2]))
		if pl.size() > 2 and pl[0].distance_to(pl[pl.size() - 1]) < 0.01:
			pl.remove_at(pl.size() - 1)
			zs.remove_at(zs.size() - 1)
		if pl.size() >= 3:
			planes.append(pl)
			heights.append(zs)
	if not planes.is_empty() and extra.has("rh"):
		# the same test as _add_building: a survey that puts the ridge far over the eaves is built from the footprint
		var lod_rect := min_rect(ring)
		if not lod_rect.is_empty() and (float(extra.rh) - float(extra.get("eh", b[1]))) > 1.6 * maxf(float(lod_rect[3]), 0.5):
			planes.clear()
	# _add_building gives up measured planes that cover too little of the footprint and builds footprint walls instead
	if not planes.is_empty() and _lod2_cover(extra.get("rs", []), ring) < LOD2_MIN_COVER:
		planes.clear()
	var ground_hi := -INF
	for p in ring:
		ground_hi = maxf(ground_hi, map.ground(p.x, p.y))
	var res: Array = []
	if planes.is_empty():
		# facing from the winding, as _add_building does: the centre of an L lies outside it and turned walls inward
		var turn := -signf(ring_area(ring))
		var top := _bld_range(bi).y
		for i in ring.size():
			var d := (ring[(i + 1) % ring.size()] - ring[i]).normalized()
			res.append([ring[i], ring[(i + 1) % ring.size()], Vector2(-d.y, d.x) * turn, top, top])
		return res
	# a shared edge (ridge, hip, valley) is judged in 3D, as _add_lod2_roof does: two planes' edges can overlap on
	# the map while one is a gable wall edge far above the other
	var polys: Array[PackedVector3Array] = []
	for pi in planes.size():
		var poly := PackedVector3Array()
		for k in planes[pi].size():
			poly.append(Vector3(planes[pi][k].x, heights[pi][k], planes[pi][k].y))
		polys.append(poly)
	var boxes := _plane_boxes(polys)
	for pi in polys.size():
		var poly := polys[pi]
		var wind := 1.0 if ring_area(planes[pi]) > 0.0 else -1.0
		for k in poly.size():
			var a3 := poly[k]
			var c3 := poly[(k + 1) % poly.size()]
			var e2 := Vector2(c3.x - a3.x, c3.z - a3.z)
			if e2.length() < 0.05:
				continue
			var out2 := Vector2(e2.y, -e2.x).normalized() * wind
			for run in _open_runs(polys, pi, a3, c3, out2, boxes):
				var p0 := a3.lerp(c3, float(run[0]))
				var p1 := a3.lerp(c3, float(run[1]))
				res.append([Vector2(p0.x, p0.z), Vector2(p1.x, p1.z), out2, ground_hi + p0.y, ground_hi + p1.y])
	return res

## The 3D box of every plane (a hit test for _open_runs needs only the planes whose box meets an edge's).
static func _plane_boxes(polys: Array[PackedVector3Array]) -> Array[AABB]:
	var boxes: Array[AABB] = []
	for poly in polys:
		var lo := poly[0]
		var hi := poly[0]
		for q in poly:
			lo = lo.min(q)
			hi = hi.max(q)
		boxes.append(AABB(lo, hi - lo))
	return boxes

## The edges of the other planes that come within 0.15 m of the edge a-b, in plane then edge order, as flat
## [plane, from, to] triples: the only edges a point on a-b can lie on (see _on_other_plane_edge).
static func _edge_candidates(polys: Array[PackedVector3Array], boxes: Array[AABB], pi: int, a: Vector3, b: Vector3) -> Array:
	var lo := a.min(b) - Vector3.ONE * 0.15
	var span := a.max(b) + Vector3.ONE * 0.15 - lo
	var reach := AABB(lo, span)
	var cands: Array = []
	for pj in polys.size():
		if pj == pi or not boxes[pj].intersects(reach):
			continue
		var other := polys[pj]
		var m := other.size()
		for k in m:
			var e0 := other[k]
			var e1 := other[(k + 1) % m]
			var elo := e0.min(e1)
			if elo.x > lo.x + span.x or elo.y > lo.y + span.y or elo.z > lo.z + span.z:
				continue
			var ehi := e0.max(e1)
			if ehi.x < lo.x or ehi.y < lo.y or ehi.z < lo.z:
				continue
			cands.append(pj)
			cands.append(e0)
			cands.append(e1)
	return cands

## True if point p (x, height, y) on an edge of plane pi lies on an edge of another plane that continues the roof
## past it (on the side out2, the edge's outward direction on the map): a ridge, hip or valley, not an outer edge.
## `cands` is _edge_candidates() of the edge p is on; `flats` caches the planes' outlines on the map.
static func _on_other_plane_edge(polys: Array[PackedVector3Array], cands: Array, flats: Dictionary, p: Vector3, out2: Vector2) -> bool:
	var beyond := Vector2(p.x, p.z) + out2 * 0.2
	var skip := -1
	for c in range(0, cands.size(), 3):
		var pj: int = cands[c]
		if pj == skip:
			continue
		if Geometry3D.get_closest_point_to_segment(p, cands[c + 1], cands[c + 2]).distance_to(p) < 0.15:
			if not flats.has(pj):
				var flat := PackedVector2Array()
				for q in polys[pj]:
					flat.append(Vector2(q.x, q.z))
				flats[pj] = flat
			if TownMap.inside(beyond, flats[pj]):
				return true
			skip = pj # only the first of a plane's edges near p counts
	return false

## The stretches of plane pi's edge a-b that no other plane shares, as [[from, to], ...] fractions of a-b, where
## _add_lod2_roof stands walls. Planes need not share corners, so an edge can be a ridge or valley for part of its
## length and an outer wall for the rest; judging it by its midpoint alone left that rest open.
## boxes: _plane_boxes(polys), when the caller has it (one building's edges share it).
static func _open_runs(polys: Array[PackedVector3Array], pi: int, a: Vector3, b: Vector3, out2: Vector2, boxes: Array[AABB] = []) -> Array:
	if boxes.is_empty():
		boxes = _plane_boxes(polys)
	var cands := _edge_candidates(polys, boxes, pi, a, b)
	if cands.is_empty():
		return [[0.0, 1.0]]
	var flats := {}
	var probe: Array[bool] = []
	for f in [0.05, 0.25, 0.5, 0.75, 0.95]:
		probe.append(_on_other_plane_edge(polys, cands, flats, a.lerp(b, f), out2))
	if not probe.has(true):
		return [[0.0, 1.0]]
	# (all five on another plane's edge is not enough to skip the samples: a metre of open edge between two of them
	# would get no wall, a hole)
	var steps := maxi(4, ceili(Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z)) / 0.5))
	var open: Array[bool] = []
	for s in steps:
		open.append(not _on_other_plane_edge(polys, cands, flats, a.lerp(b, (float(s) + 0.5) / float(steps)), out2))
	# each change between two samples is narrowed down by bisection: a step in the roof, where a higher plane's edge
	# runs over a lower one's and they meet at one corner, otherwise lost up to a whole sample (0.5 m) of wall there,
	# a sliver of sky between the planes
	var runs: Array = []
	var start := 0.0 if open[0] else -1.0
	for s in range(1, steps):
		if open[s] == open[s - 1]:
			continue
		var lo := (float(s) - 0.5) / float(steps)
		var hi := (float(s) + 0.5) / float(steps)
		for _i in 6:
			var mid := (lo + hi) * 0.5
			if (not _on_other_plane_edge(polys, cands, flats, a.lerp(b, mid), out2)) == open[s - 1]:
				lo = mid
			else:
				hi = mid
		var cut := (lo + hi) * 0.5
		if open[s]:
			start = cut
		else:
			runs.append([start, cut])
			start = -1.0
	if start >= 0.0:
		runs.append([start, 1.0])
	return runs

func build_buildings() -> void:
	var group := _group("Buildings")
	var mat := ShaderMaterial.new()
	mat.shader = BUILDING_SHADER
	mat.set_shader_parameter("grain", WORLD.noise_texture("grain"))
	apply_building_textures(mat)
	# lighter glass that catches the sky, white frames: the bright, clean look of Forza's towns
	mat.set_shader_parameter("glass_color", Color(0.3, 0.38, 0.45))
	mat.set_shader_parameter("frame_color", Color(0.95, 0.94, 0.9))
	wet_materials.append(mat)
	night_materials.append(mat)
	var meshes := _cached_meshes("buildings")
	if meshes.is_empty():
		meshes = _take_ahead("buildings", _building_meshes)
		_store_meshes("buildings", meshes)
	for mesh in meshes:
		if mesh is Dictionary: # the walls drawn off the OSM footprint: what the car meets (TownMap.building_faces)
			for bi: int in mesh:
				map.set_building_faces(bi, mesh[bi])
			continue
		var inst := _add_mesh(group, mesh, mat)
		inst.visibility_range_end = BUILDING_RANGE * draw_scale
		inst.visibility_range_end_margin = 80.0
		_ranged.append([inst, BUILDING_RANGE])

## The buildings' meshes, one per CHUNK square (cached as the "buildings" step).
func _building_meshes() -> Array:
	var shafts := shaft_towers()
	var not_drawn := {} # landmark models and shaft houses: their walls hide nothing behind them
	for bi in map.buildings.size():
		var b: Array = map.buildings[bi]
		var extra: Dictionary = b[6] if b.size() > 6 and b[6] is Dictionary else {}
		if (extra.has("lm") and has_model(String(extra.lm))) or shafts.hidden.has(bi):
			not_drawn[bi] = true
	var pushes := _wall_pushes(not_drawn)
	# the buildings of each 256 m chunk go into one mesh, in the order the buildings and then the passages first reach
	# the chunks; each chunk is built on WorkerThreadPool (_building_task) into its own batch and records: faces
	# (building -> the walls _wall drew for it: ax, ay, bx, by, outward nx, ny each), lod2 (building -> true: its walls
	# stand on the measured roof's outline, not on its OSM ring) and log (building -> its wall_log entries)
	var chunks: Array[Dictionary] = []
	var at := {} # chunk -> index in chunks
	var chunk_of := PackedInt32Array() # building -> index in chunks (-1: not drawn)
	chunk_of.resize(map.buildings.size())
	chunk_of.fill(-1)
	for bi in map.buildings.size():
		var ring := map.bld_rings[bi]
		if ring.size() < 3 or not_drawn.has(bi):
			continue
		var centre := Vector2.ZERO
		for p in ring:
			centre += p
		centre /= ring.size()
		var c := _chunk_of(centre)
		if not at.has(c):
			at[c] = chunks.size()
			chunks.append({"batch": MeshBatch.new(true, true), "blds": [], "passages": [], "faces": {}, "lod2": {}, "log": {}})
		chunk_of[bi] = at[c]
		(chunks[at[c]].blds as Array).append([bi, centre])
	for p: Dictionary in map.raw.get("passages", []):
		var ring := TownMap._flat(p.get("ring", []))
		if ring.size() < 3:
			continue
		var centre := Vector2.ZERO
		for q in ring:
			centre += q
		centre /= ring.size()
		var c := _chunk_of(centre)
		if not at.has(c):
			at[c] = chunks.size()
			chunks.append({"batch": MeshBatch.new(true, true), "blds": [], "passages": [], "faces": {}, "lod2": {}, "log": {}})
		(chunks[at[c]].passages as Array).append([ring, p, centre])
	_run_group(_building_task.bind(chunks, pushes), chunks.size(), "Open world buildings")
	var built: Array = []
	for ch: Dictionary in chunks:
		built.append((ch.batch as MeshBatch).commit())
	# where the walls stand on the measured roof's outline (slid onto the footprint by the baker, up to 4 m), the car
	# meets those walls, not the OSM ring: the faces go last in the step's result (and its cache), in building order
	var faces := {}
	for bi in chunk_of.size():
		if chunk_of[bi] < 0:
			continue
		var ch: Dictionary = chunks[chunk_of[bi]]
		if (ch.lod2 as Dictionary).has(bi):
			faces[bi] = (ch.faces as Dictionary).get(bi, PackedFloat32Array())
		if log_walls:
			wall_log.append_array((ch.log as Dictionary).get(bi, []))
	built.append(faces)
	return built

## Building task i (_building_meshes): chunk i's buildings in index order, then its passages, into its own batch and
## records. It reads only the map, the wall plan (_cuts) and the pushes.
func _building_task(i: int, chunks: Array, pushes: Dictionary) -> void:
	var ch: Dictionary = chunks[i]
	var mb: MeshBatch = ch.batch
	for e: Array in ch.blds:
		var bi: int = e[0]
		var b: Array = map.buildings[bi]
		var extra: Dictionary = b[6] if b.size() > 6 and b[6] is Dictionary else {}
		_add_building(mb, map.bld_rings[bi], String(b[0]), float(b[1]), String(b[3]), e[1], extra, bi, float(pushes.get(bi, 0.0)), ch)
	for e: Array in ch.passages:
		_add_passage(mb, e[0], e[1], e[2])

## The baked detail textures (tools/build_building_textures.py) building.gdshader multiplies onto its facades and roofs.
static func apply_building_textures(mat: ShaderMaterial) -> void:
	for pair in [["tex_wall", "building_wall"], ["tex_brick", "building_brick"], ["tex_roof", "building_roof"]]:
		var path := "res://textures/buildings/%s.png" % pair[1]
		if ResourceLoader.exists(path):
			mat.set_shader_parameter(pair[0], load(path))

func _palette(kind: String, seed: float, centre: Vector2) -> Array:
	var wall: String
	var roof: String
	match kind:
		"flats":
			wall = FLATS_WALLS[int(seed * 997.0) % FLATS_WALLS.size()]
			roof = "#6f7276"
		"industrial":
			wall = INDUSTRIAL_WALLS[int(seed * 997.0) % INDUSTRIAL_WALLS.size()]
			roof = INDUSTRIAL_ROOFS[int(seed * 613.0) % INDUSTRIAL_ROOFS.size()]
		"church":
			wall = "#9a4a36"
			roof = "#3d5a50" if seed > 0.5 else "#45484c"
		"commercial", "public":
			wall = ["#e9e4d8", "#dfe6ea", "#efe2c4", "#d6d0c6", "#e8d8b0"][int(seed * 97.0) % 5]
			roof = "#6a6d70"
		"garage", "shed":
			wall = ["#b9b4aa", "#a8a397", "#c9c2b2", "#8f8a80", "#9c6b4a"][int(seed * 97.0) % 5]
			roof = ["#5a5d60", "#7a3a2a", "#4d4f52"][int(seed * 61.0) % 3]
		"farm":
			wall = ["#9b5a3f", "#b8a88c", "#c9bba0", "#8e4b3a"][int(seed * 97.0) % 4]
			roof = HOUSE_ROOFS[int(seed * 61.0) % HOUSE_ROOFS.size()]
		_:
			wall = HOUSE_WALLS[int(seed * 997.0) % HOUSE_WALLS.size()]
			roof = HOUSE_ROOFS[int(seed * 613.0) % HOUSE_ROOFS.size()]
	return [color_lin(wall), color_lin(roof)]

## The minimum-area rectangle round a ring: [centre, axis (unit, along the long side), half long, half short].
static func min_rect(ring: PackedVector2Array) -> Array:
	var best := []
	var best_area := INF
	for k in ring.size():
		var a := ring[k]
		var b := ring[(k + 1) % ring.size()]
		var ax := (b - a)
		if ax.length_squared() < 1e-6:
			continue
		ax = ax.normalized()
		var ay := Vector2(-ax.y, ax.x)
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for p in ring:
			var q := Vector2(p.dot(ax), p.dot(ay))
			lo = lo.min(q)
			hi = hi.max(q)
		var area := (hi.x - lo.x) * (hi.y - lo.y)
		if area < best_area:
			best_area = area
			var mid := (lo + hi) * 0.5
			var centre := ax * mid.x + ay * mid.y
			var hx := (hi.x - lo.x) * 0.5
			var hy := (hi.y - lo.y) * 0.5
			if hx >= hy:
				best = [centre, ax, hx, hy, area]
			else:
				best = [centre, ay, hy, hx, area]
	return best

static func ring_area(ring: PackedVector2Array) -> float:
	var a := 0.0
	for i in ring.size():
		var p := ring[i]
		var q := ring[(i + 1) % ring.size()]
		a += p.x * q.y - q.x * p.y
	return a * 0.5

func _add_building(mb: MeshBatch, ring: PackedVector2Array, kind: String, height: float, roof_shape: String, centre: Vector2, extra: Dictionary = {}, bi := -1, push := 0.0, rec := {}) -> void:
	var r := ring.duplicate()
	# counter-clockwise seen from above (x east, z south) means negative shoelace area here
	if ring_area(r) > 0.0:
		r.reverse()
	var seed := hash2(centre.x, centre.y, 13.0)
	var pal := _palette(kind, seed, centre)
	var wall: Color = pal[0]
	var roof: Color = pal[1]
	if extra.has("wc"):
		wall = color_lin(String(extra.wc))
	if extra.has("rc"):
		roof = color_lin(String(extra.rc))
	var code: int = KIND_CODE.get(kind, 0)
	var lo := INF
	var hi := -INF
	for p in r:
		var g := map.ground(p.x, p.y)
		lo = minf(lo, g)
		hi = maxf(hi, g)
	var base := lo - 0.5
	var eave_height := float(extra.get("eh", height))
	var eave := hi + eave_height
	var roof_surfaces: Array = extra.get("rs", [])
	if kind == "church" and roof_surfaces.is_empty() and absf(ring_area(r)) < 80.0:
		eave_height = minf(eave_height, 3.5)
		eave = hi + eave_height
		if not extra.has("wc"):
			wall = color_lin("#dfd9cb")
		if not extra.has("rc"):
			roof = color_lin("#38322c")
	var uv2_wall := Vector2(seed, code)
	var uv2_roof := Vector2(seed, code + 10.0)
	# pitched roofs over footprints close to a rectangle
	var rect := []
	var pitched := roof_shape in ["hipped", "gabled", "pyramidal", "half_hipped", "mansard"] and height < 18.0
	if not roof_surfaces.is_empty() and extra.has("rh"):
		# a survey that puts the ridge 5 m over the eaves of a 4 m wide shed raised a tower of wall; build it from the footprint
		var lod_rect := min_rect(r)
		if not lod_rect.is_empty() and (float(extra.rh) - eave_height) > 1.6 * maxf(float(lod_rect[3]), 0.5):
			roof_surfaces = []
	if not roof_surfaces.is_empty():
		# LoD2 roof planes: map x, y and a height over the building's highest ground
		# measured planes that leave a good part of the footprint uncovered would show the sky through the roof
		# (a tall wall with no gable over it): build the OSM walls and a roof of our own instead
		var mark := mb.mark()
		if _lod2_cover(roof_surfaces, r) >= LOD2_MIN_COVER \
				and _add_lod2_roof(mb, roof_surfaces, hi, base, roof, wall, uv2_roof, uv2_wall, bi, push, rec):
			if not rec.is_empty():
				(rec.lod2 as Dictionary)[bi] = true
			return
		mb.rollback(mark) # a roof given up half way leaves nothing behind
		roof_surfaces = [] # unusable planes: the OSM walls and a roof of our own
	if roof_surfaces.is_empty() and pitched:
		rect = min_rect(r)
		if rect.is_empty() or absf(ring_area(r)) / maxf(float(rect[4]), 1e-3) < PITCHED_MIN_FIT or float(rect[3]) > 13.0:
			pitched = false
	var n := r.size()
	for i in n:
		var a := r[i]
		var b := r[(i + 1) % n]
		var ln := a.distance_to(b)
		if ln < 0.01:
			continue
		# r runs clockwise on the map (negative shoelace area), so the outside is always on this side of a-b; the
		# centre of a concave (L, U, T) footprint can lie outside it and would turn walls inward, culled from outside
		var out := Vector3(-(b.y - a.y), 0.0, b.x - a.x).normalized()
		_wall(mb, a, b, base, eave, eave, out, wall, hi, seed, float(code), bi, push, rec)
	if pitched and roof_surfaces.is_empty():
		var cen: Vector2 = rect[0]
		var ax: Vector2 = rect[1]
		var ay := Vector2(-ax.y, ax.x)
		var hl: float = rect[2] + 0.45 # eaves overhang
		var hw: float = rect[3] + 0.45
		var pitch := 0.62 + 0.25 * hash2(centre.x, centre.y, 5.0) # rise per run
		if extra.has("rh") and float(extra.rh) > eave_height:
			pitch = clampf((float(extra.rh) - eave_height) / maxf(hw, 0.5), 0.08, 1.4)
		var rise := hw * pitch
		var c4 := [cen - ax * hl - ay * hw, cen + ax * hl - ay * hw, cen + ax * hl + ay * hw, cen - ax * hl + ay * hw]
		var q := []
		for p in c4:
			q.append(Vector3(p.x, eave, p.y))
		var top := eave + rise
		if roof_shape == "pyramidal" or hl - hw < 0.6:
			var apex := Vector3(cen.x, top, cen.y)
			for k in 4:
				var p0: Vector3 = q[k]
				var p1: Vector3 = q[(k + 1) % 4]
				var nn := (p1 - p0).cross(apex - p0).normalized()
				if nn.y < 0.0:
					nn = -nn
				mb.flat_tri(p0, p1, apex, nn, Vector2(0, 0), Vector2(p0.distance_to(p1), 0), Vector2(p0.distance_to(p1) * 0.5, hw), roof, uv2_roof)
		elif roof_shape in ["hipped", "half_hipped", "mansard"]:
			var r1 := cen - ax * (hl - hw)
			var r2 := cen + ax * (hl - hw)
			var R1 := Vector3(r1.x, top, r1.y)
			var R2 := Vector3(r2.x, top, r2.y)
			for side in [[q[0], q[1], R2, R1], [q[2], q[3], R1, R2]]:
				var nn: Vector3 = (side[1] - side[0]).cross(side[3] - side[0]).normalized()
				if nn.y < 0.0:
					nn = -nn
				var sl: float = (side[0] as Vector3).distance_to(side[1])
				mb.flat_quad(side[0], side[1], side[2], side[3], nn, roof,
					[Vector2(0, 0), Vector2(sl, 0), Vector2(sl - hw, hw * 1.2), Vector2(hw, hw * 1.2)], uv2_roof)
			for tri in [[q[1], q[2], R2], [q[3], q[0], R1]]:
				var nn: Vector3 = (tri[1] - tri[0]).cross(tri[2] - tri[0]).normalized()
				if nn.y < 0.0:
					nn = -nn
				mb.flat_tri(tri[0], tri[1], tri[2], nn, Vector2(0, 0), Vector2(hw * 2.0, 0), Vector2(hw, hw * 1.2), roof, uv2_roof)
		else:
			# gabled: ridge along the long axis, walls up into the gable ends
			var m1 := cen - ax * hl
			var m2 := cen + ax * hl
			var R1 := Vector3(m1.x, top, m1.y)
			var R2 := Vector3(m2.x, top, m2.y)
			for side in [[q[0], q[1], R2, R1], [q[2], q[3], R1, R2]]:
				var nn: Vector3 = (side[1] - side[0]).cross(side[3] - side[0]).normalized()
				if nn.y < 0.0:
					nn = -nn
				var sl: float = (side[0] as Vector3).distance_to(side[1])
				mb.flat_quad(side[0], side[1], side[2], side[3], nn, roof,
					[Vector2(0, 0), Vector2(sl, 0), Vector2(sl, hw * 1.2), Vector2(0, hw * 1.2)], uv2_roof)
			for tri in [[q[3], q[0], R1], [q[1], q[2], R2]]:
				var nn: Vector3 = Vector3((tri[1] - tri[0]).z, 0.0, -(tri[1] - tri[0]).x).normalized()
				var mid3: Vector3 = (tri[0] + tri[1]) * 0.5
				if nn.dot(Vector3(mid3.x - cen.x, 0.0, mid3.z - cen.y)) < 0.0:
					nn = -nn
				mb.flat_tri(tri[0], tri[1], tri[2], nn, Vector2(0, eave - hi), Vector2(hw * 2.0, eave - hi), Vector2(hw, eave - hi + rise), wall, uv2_wall)
		# soffit under the overhang so the eaves don't look paper-thin from below
		mb.flat_quad(q[0], q[3], q[2], q[1], Vector3.DOWN, wall.darkened(0.35))
	elif roof_surfaces.is_empty():
		var tris := Geometry2D.triangulate_polygon(r)
		var parapet := 0.0
		if kind in ["flats", "industrial", "commercial", "public"]:
			parapet = 0.6
		for k in range(0, tris.size(), 3):
			var a := r[tris[k]]
			var b := r[tris[k + 1]]
			var cc := r[tris[k + 2]]
			mb.flat_tri(Vector3(a.x, eave, a.y), Vector3(b.x, eave, b.y), Vector3(cc.x, eave, cc.y), Vector3.UP, a, b, cc, roof, uv2_roof)
		if parapet > 0.0:
			for i in n:
				var a := r[i]
				var b := r[(i + 1) % n]
				var t := (b - a).normalized()
				var inn := Vector2(t.y, -t.x) # inward, from the ring's winding (see the walls above)
				var ai := a + inn * 0.3
				var bj := b + inn * 0.3
				mb.flat_quad(Vector3(ai.x, eave, ai.y), Vector3(bj.x, eave, bj.y), Vector3(bj.x, eave + parapet, bj.y),
					Vector3(ai.x, eave + parapet, ai.y), Vector3(inn.x, 0.0, inn.y), wall.darkened(0.1),
					[Vector2.ZERO, Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)], Vector2(seed, 3.0))
				mb.flat_quad(Vector3(a.x, eave + parapet, a.y), Vector3(b.x, eave + parapet, b.y), Vector3(bj.x, eave + parapet, bj.y),
					Vector3(ai.x, eave + parapet, ai.y), Vector3.UP, wall.darkened(0.2),
					[Vector2.ZERO, Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)], Vector2(seed, 3.0))
				var out := -inn
				if _parapet_covered(a, b, eave, eave + parapet, bi):
					continue # a taller neighbour's wall stands in this plane right over it
				mb.flat_quad(Vector3(a.x, eave, a.y), Vector3(b.x, eave, b.y), Vector3(b.x, eave + parapet, b.y),
					Vector3(a.x, eave + parapet, a.y), Vector3(out.x, 0.0, out.y), wall,
					[Vector2.ZERO, Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)], Vector2(seed, 3.0))

const LOD2_MIN_COVER := 0.85 ## share of the footprint (sampled) the measured roof planes must lie over; below it we build our own roof, so no wall is left open to the sky
const PITCHED_MIN_FIT := 0.92 ## footprint area / bounding rectangle area a pitched roof needs; looser fits leave roof overhanging where the walls are not, and gaps where they are

## The share of the footprint `ring` that lies under at least one roof plane (map x, y, height triples), by a
## grid of sample points. Overlapping planes count once, and planes belonging to a neighbour count for nothing.
static func _lod2_cover(faces: Array, ring: PackedVector2Array) -> float:
	var polys: Array[PackedVector2Array] = []
	for face in faces:
		if not face is Array or face.size() < 9:
			continue
		var poly := PackedVector2Array()
		for j in range(0, face.size() - 2, 3):
			poly.append(Vector2(float(face[j]), float(face[j + 1])))
		polys.append(poly)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in ring:
		lo = lo.min(p)
		hi = hi.max(p)
	var step := maxf(maxf(hi.x - lo.x, hi.y - lo.y) / 14.0, 0.4) # ~150 points over the box, so thin or L-shaped houses still get a dozen or more inside
	var inside := 0
	var covered := 0
	var y := lo.y + step * 0.5
	while y < hi.y:
		var x := lo.x + step * 0.5
		while x < hi.x:
			var pt := Vector2(x, y)
			if TownMap.inside(pt, ring):
				inside += 1
				for poly in polys:
					if TownMap.inside(pt, poly):
						covered += 1
						break
			x += step
		y += step
	return float(covered) / float(inside) if inside > 0 else 1.0

## A measured (GUGiK LoD2) roof: each plane triangulated in its own plane, and walls from the ground up to
## every roof edge that no other plane shares, so the walls meet the eaves and gables of the roof exactly.
## False if the planes are unusable (the caller builds the OSM walls and roof instead).
func _add_lod2_roof(mb: MeshBatch, faces: Array, hi: float, base: float, roof: Color, wall: Color, uv2_roof: Vector2, uv2_wall: Vector2, bi := -1, push := 0.0, rec := {}) -> bool:
	var polys: Array[PackedVector3Array] = []
	for face in faces:
		if not face is Array or face.size() < 9:
			continue
		var poly := PackedVector3Array()
		for j in range(0, face.size() - 2, 3):
			var q := Vector3(float(face[j]), hi + float(face[j + 2]), float(face[j + 1]))
			if poly.is_empty() or poly[poly.size() - 1].distance_to(q) > 0.01:
				poly.append(q)
		if poly.size() > 2 and poly[0].distance_to(poly[poly.size() - 1]) < 0.01:
			poly.remove_at(poly.size() - 1)
		if poly.size() >= 3:
			polys.append(poly)
	if polys.is_empty():
		return false
	var drawn := 0
	for poly in polys:
		# Newell normal, then a 2D frame in the plane (a steep plane projected on the ground would fold up)
		var nrm := Vector3.ZERO
		for k in poly.size():
			var a := poly[k]
			var b := poly[(k + 1) % poly.size()]
			nrm += Vector3((a.y - b.y) * (a.z + b.z), (a.z - b.z) * (a.x + b.x), (a.x - b.x) * (a.y + b.y))
		if nrm.length() < 1e-4:
			return false # a degenerate plane: same, fall back
		nrm = nrm.normalized()
		if nrm.y < 0.0:
			nrm = -nrm
		var ax := Vector3.UP.cross(nrm)
		if ax.length() < 0.05:
			ax = Vector3.RIGHT
		ax = ax.normalized()
		var ay := nrm.cross(ax)
		var flat := PackedVector2Array()
		for q in poly:
			flat.append(Vector2(q.dot(ax), q.dot(ay)))
		# tile UVs run along the eave (u) and up the slope (v), both in metres in the plane, from the plane's lowest
		# corner: the roof texture's courses then follow the eave on every plane, whichever way the building faces
		var corner := Vector2(INF, INF)
		for q in flat:
			corner = corner.min(q)
		var tris := Geometry2D.triangulate_polygon(flat)
		if tris.is_empty():
			tris = Geometry2D.triangulate_delaunay(flat)
		if tris.is_empty():
			return false # a plane we cannot draw would leave a hole its walls still reach up to: use our own roof
		for j in range(0, tris.size(), 3):
			var ia: int = tris[j]
			var ib: int = tris[j + 1]
			var ic: int = tris[j + 2]
			var p0 := poly[ia]
			var p1 := poly[ib]
			var p2 := poly[ic]
			if (p1 - p0).cross(p2 - p0).length() < 1e-4:
				continue
			mb.flat_tri(p0, p1, p2, nrm, flat[ia] - corner, flat[ib] - corner, flat[ic] - corner, roof, uv2_roof)
			drawn += 1
	if drawn == 0:
		return false
	# outline edges: the stretches of a plane's edge that no other plane's edge runs along (not ridges, hips or valleys)
	var boxes := _plane_boxes(polys)
	for pi in polys.size():
		var poly := polys[pi]
		# the plane's winding on the map says which side of each edge is outside (its centre can lie outside a concave plane)
		var flat2 := PackedVector2Array()
		for q in poly:
			flat2.append(Vector2(q.x, q.z))
		var wind := 1.0 if ring_area(flat2) > 0.0 else -1.0
		for k in poly.size():
			var a := poly[k]
			var b := poly[(k + 1) % poly.size()]
			var a2 := Vector2(a.x, a.z)
			var b2 := Vector2(b.x, b.z)
			var ln := a2.distance_to(b2)
			if ln < 0.05:
				continue # a vertical edge: the walls either side carry it
			var t := (b2 - a2) / ln
			var out := Vector3(t.y, 0.0, -t.x) * wind
			for run in _open_runs(polys, pi, a, b, Vector2(out.x, out.z), boxes):
				var p0 := a.lerp(b, float(run[0]))
				var p1 := a.lerp(b, float(run[1]))
				_wall(mb, Vector2(p0.x, p0.z), Vector2(p1.x, p1.z), base, p0.y, p1.y, out, wall, hi, uv2_wall.x, uv2_wall.y, bi, push, rec)
	return true

## Clear ceiling height (m above sea level) of a building passage: shared by _add_passage() (upper facade bottom) and
## _add_passage_linings() (dark ceiling and side walls) so they meet with zero seam.
func _passage_clear_y(p: Dictionary) -> float:
	var ring := TownMap._flat(p.get("ring", []))
	var road_hi := -INF
	for q in ring:
		road_hi = maxf(road_hi, map.ground(q.x, q.y))
	var hi := road_hi
	var bi := int(p.get("bi", -1))
	if bi >= 0 and bi < map.bld_rings.size() and not map.bld_rings[bi].is_empty():
		hi = -INF
		for q in map.bld_rings[bi]:
			hi = maxf(hi, map.ground(q.x, q.y))
	var eave := hi + float(p.get("top", p.get("h", 4.0)))
	return minf(road_hi + TownMap.ROAD_LIFT + float(p.get("clear", 4.0)), eave - 0.55)

## True when edge a-b (outward normal out2) lies on a cut side wall of a passage facing back into the cut building.
static func _is_passage_cut_edge(a: Vector2, b: Vector2, out2: Vector2, sides: Array) -> bool:
	var mid := (a + b) * 0.5
	for s in sides:
		var sa := Vector2(float(s[0]), float(s[1]))
		var sb := Vector2(float(s[2]), float(s[3]))
		var in_n := Vector2(float(s[4]), float(s[5])).normalized()
		if out2.dot(in_n) < -0.9 and Geometry2D.get_closest_point_to_segment(mid, sa, sb).distance_to(mid) < 0.18:
			return true
	return false

## One exterior wall quad of an overhead passage bridge block (starts at y_lo = y_clear, above the street, so it adds
## no ground-level collision face to the faces _wall records and no entry to wall_log). Same UV / UV2 layout as _wall().
static func _passage_wall(mb: MeshBatch, a: Vector2, b: Vector2, y_lo: float, top_a: float, top_b: float, out: Vector3, color: Color, hi: float, seed: float, code: float) -> void:
	var ln := a.distance_to(b)
	if ln < 0.01 or (top_a < y_lo + 0.01 and top_b < y_lo + 0.01):
		return
	var ya := maxf(top_a, y_lo)
	var yb := maxf(top_b, y_lo)
	var level := absf(ya - yb) < 0.05
	var uv2 := Vector2(seed + (roundf((ya - hi) * 10.0) if level else 0.0), code + 20.0 * minf(roundf(ln * 10.0), 4000.0))
	mb.flat_quad(Vector3(a.x, y_lo, a.y), Vector3(b.x, y_lo, b.y), Vector3(b.x, yb, b.y), Vector3(a.x, ya, a.y), out, color,
		[Vector2(0.0, y_lo - hi), Vector2(ln, y_lo - hi), Vector2(ln, yb - hi), Vector2(0.0, ya - hi)], uv2)

## The building continuing above a tunnel=building_passage street: walls from clear height up to the eaves/roof and
## the roof itself (restoring clipped LoD2 roof planes when present, else a matching pitched or flat roof). Inherits
## the cut building's seed, palette and ground reference `hi` so facades and roof planes meet seamlessly.
func _add_passage(mb: MeshBatch, ring: PackedVector2Array, p: Dictionary, centre: Vector2) -> void:
	var r := ring.duplicate()
	if ring_area(r) > 0.0:
		r.reverse()
	var kind := String(p.get("kind", "house"))
	var height := float(p.get("h", 4.0))
	var roof_shape := String(p.get("roof", "flat"))
	var bi := int(p.get("bi", -1))
	var seed_pos := centre
	var hi := -INF
	if bi >= 0 and bi < map.bld_rings.size() and not map.bld_rings[bi].is_empty():
		var pr := map.bld_rings[bi]
		seed_pos = Vector2.ZERO
		for q in pr:
			seed_pos += q
			hi = maxf(hi, map.ground(q.x, q.y))
		seed_pos /= pr.size()
	else:
		for q in r:
			hi = maxf(hi, map.ground(q.x, q.y))
	var seed := hash2(seed_pos.x, seed_pos.y, 13.0)
	var pal := _palette(kind, seed, seed_pos)
	var wall: Color = pal[0]
	var roof: Color = pal[1]
	if p.has("wc"):
		wall = color_lin(String(p.wc))
	if p.has("rc"):
		roof = color_lin(String(p.rc))
	var code: int = KIND_CODE.get(kind, 0)
	var eave_height := float(p.get("top", height))
	var eave := hi + eave_height
	var y_clear := _passage_clear_y(p)
	var uv2_wall := Vector2(seed, code)
	var uv2_roof := Vector2(seed, code + 10.0)
	var sides: Array = p.get("sides", [])
	var roof_surfaces: Array = p.get("rs", [])
	if not roof_surfaces.is_empty() and _lod2_cover(roof_surfaces, r) >= LOD2_MIN_COVER:
		var mark := mb.mark()
		if _add_passage_lod2(mb, roof_surfaces, hi, y_clear, roof, wall, uv2_roof, uv2_wall, sides):
			return
		mb.rollback(mark)
	var n := r.size()
	for i in n:
		var a := r[i]
		var b := r[(i + 1) % n]
		if a.distance_to(b) < 0.01:
			continue
		var out2 := Vector2(-(b.y - a.y), b.x - a.x).normalized()
		if _is_passage_cut_edge(a, b, out2, sides):
			continue
		_passage_wall(mb, a, b, y_clear, eave, eave, Vector3(out2.x, 0.0, out2.y), wall, hi, seed, float(code))
	var rect := []
	var pitched := roof_shape in ["hipped", "gabled", "pyramidal", "half_hipped", "mansard"] and height < 18.0
	if pitched:
		rect = min_rect(r)
		if rect.is_empty() or absf(ring_area(r)) / maxf(float(rect[4]), 1e-3) < PITCHED_MIN_FIT or float(rect[3]) > 13.0:
			pitched = false
	if pitched:
		var cen: Vector2 = rect[0]
		var ax: Vector2 = rect[1]
		var ay := Vector2(-ax.y, ax.x)
		var hl: float = rect[2] + 0.45
		var hw: float = rect[3] + 0.45
		var pitch := 0.62 + 0.25 * hash2(seed_pos.x, seed_pos.y, 5.0)
		if p.has("rh") and float(p.rh) > eave_height:
			pitch = clampf((float(p.rh) - eave_height) / maxf(hw, 0.5), 0.08, 1.4)
		var rise := hw * pitch
		var c4 := [cen - ax * hl - ay * hw, cen + ax * hl - ay * hw, cen + ax * hl + ay * hw, cen - ax * hl + ay * hw]
		var q := []
		for pt in c4:
			q.append(Vector3(pt.x, eave, pt.y))
		var top := eave + rise
		if roof_shape == "pyramidal" or hl - hw < 0.6:
			var apex := Vector3(cen.x, top, cen.y)
			for k in 4:
				var p0: Vector3 = q[k]
				var p1: Vector3 = q[(k + 1) % 4]
				var nn := (p1 - p0).cross(apex - p0).normalized()
				if nn.y < 0.0:
					nn = -nn
				mb.flat_tri(p0, p1, apex, nn, Vector2(0, 0), Vector2(p0.distance_to(p1), 0), Vector2(p0.distance_to(p1) * 0.5, hw), roof, uv2_roof)
		elif roof_shape in ["hipped", "half_hipped", "mansard"]:
			var r1 := cen - ax * (hl - hw)
			var r2 := cen + ax * (hl - hw)
			var R1 := Vector3(r1.x, top, r1.y)
			var R2 := Vector3(r2.x, top, r2.y)
			for side in [[q[0], q[1], R2, R1], [q[2], q[3], R1, R2]]:
				var nn: Vector3 = (side[1] - side[0]).cross(side[3] - side[0]).normalized()
				if nn.y < 0.0:
					nn = -nn
				var sl: float = (side[0] as Vector3).distance_to(side[1])
				mb.flat_quad(side[0], side[1], side[2], side[3], nn, roof,
					[Vector2(0, 0), Vector2(sl, 0), Vector2(sl - hw, hw * 1.2), Vector2(hw, hw * 1.2)], uv2_roof)
			for tri in [[q[1], q[2], R2], [q[3], q[0], R1]]:
				var nn: Vector3 = (tri[1] - tri[0]).cross(tri[2] - tri[0]).normalized()
				if nn.y < 0.0:
					nn = -nn
				mb.flat_tri(tri[0], tri[1], tri[2], nn, Vector2(0, 0), Vector2(hw * 2.0, 0), Vector2(hw, hw * 1.2), roof, uv2_roof)
		else:
			var m1 := cen - ax * hl
			var m2 := cen + ax * hl
			var R1 := Vector3(m1.x, top, m1.y)
			var R2 := Vector3(m2.x, top, m2.y)
			for side in [[q[0], q[1], R2, R1], [q[2], q[3], R1, R2]]:
				var nn: Vector3 = (side[1] - side[0]).cross(side[3] - side[0]).normalized()
				if nn.y < 0.0:
					nn = -nn
				var sl: float = (side[0] as Vector3).distance_to(side[1])
				mb.flat_quad(side[0], side[1], side[2], side[3], nn, roof,
					[Vector2(0, 0), Vector2(sl, 0), Vector2(sl, hw * 1.2), Vector2(0, hw * 1.2)], uv2_roof)
			for tri in [[q[3], q[0], R1], [q[1], q[2], R2]]:
				var nn: Vector3 = Vector3((tri[1] - tri[0]).z, 0.0, -(tri[1] - tri[0]).x).normalized()
				var mid3: Vector3 = (tri[0] + tri[1]) * 0.5
				if nn.dot(Vector3(mid3.x - cen.x, 0.0, mid3.z - cen.y)) < 0.0:
					nn = -nn
				mb.flat_tri(tri[0], tri[1], tri[2], nn, Vector2(0, eave - hi), Vector2(hw * 2.0, eave - hi), Vector2(hw, eave - hi + rise), wall, uv2_wall)
		mb.flat_quad(q[0], q[3], q[2], q[1], Vector3.DOWN, wall.darkened(0.35),
			[Vector2.ZERO, Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)], Vector2(seed, 3.0))
	else:
		var tris := Geometry2D.triangulate_polygon(r)
		var parapet := 0.6 if kind in ["flats", "industrial", "commercial", "public"] else 0.0
		for k in range(0, tris.size(), 3):
			var a := r[tris[k]]
			var b := r[tris[k + 1]]
			var cc := r[tris[k + 2]]
			mb.flat_tri(Vector3(a.x, eave, a.y), Vector3(b.x, eave, b.y), Vector3(cc.x, eave, cc.y), Vector3.UP, a, b, cc, roof, uv2_roof)
		if parapet > 0.0:
			for i in n:
				var a := r[i]
				var b := r[(i + 1) % n]
				var t := (b - a).normalized()
				var inn := Vector2(t.y, -t.x)
				var out2 := -inn
				if _is_passage_cut_edge(a, b, out2, sides):
					continue
				var ai := a + inn * 0.3
				var bj := b + inn * 0.3
				mb.flat_quad(Vector3(ai.x, eave, ai.y), Vector3(bj.x, eave, bj.y), Vector3(bj.x, eave + parapet, bj.y),
					Vector3(ai.x, eave + parapet, ai.y), Vector3(inn.x, 0.0, inn.y), wall.darkened(0.1),
					[Vector2.ZERO, Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)], Vector2(seed, 3.0))
				mb.flat_quad(Vector3(a.x, eave + parapet, a.y), Vector3(b.x, eave + parapet, b.y), Vector3(bj.x, eave + parapet, bj.y),
					Vector3(ai.x, eave + parapet, ai.y), Vector3.UP, wall.darkened(0.2),
					[Vector2.ZERO, Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)], Vector2(seed, 3.0))
				mb.flat_quad(Vector3(a.x, eave, a.y), Vector3(b.x, eave, b.y), Vector3(b.x, eave + parapet, b.y),
					Vector3(a.x, eave + parapet, a.y), Vector3(out2.x, 0.0, out2.y), wall,
					[Vector2.ZERO, Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)], Vector2(seed, 3.0))

## LoD2 roof and exterior walls above y_clear for a passage bridge block (same plane UVs and _open_runs as _add_lod2_roof).
func _add_passage_lod2(mb: MeshBatch, faces: Array, hi: float, y_clear: float, roof: Color, wall: Color, uv2_roof: Vector2, uv2_wall: Vector2, sides: Array) -> bool:
	var polys: Array[PackedVector3Array] = []
	for face in faces:
		if not face is Array or face.size() < 9:
			continue
		var poly := PackedVector3Array()
		for j in range(0, face.size() - 2, 3):
			var q := Vector3(float(face[j]), hi + float(face[j + 2]), float(face[j + 1]))
			if poly.is_empty() or poly[poly.size() - 1].distance_to(q) > 0.01:
				poly.append(q)
		if poly.size() > 2 and poly[0].distance_to(poly[poly.size() - 1]) < 0.01:
			poly.remove_at(poly.size() - 1)
		if poly.size() >= 3:
			polys.append(poly)
	if polys.is_empty():
		return false
	var drawn := 0
	for poly in polys:
		var nrm := Vector3.ZERO
		for k in poly.size():
			var a := poly[k]
			var b := poly[(k + 1) % poly.size()]
			nrm += Vector3((a.y - b.y) * (a.z + b.z), (a.z - b.z) * (a.x + b.x), (a.x - b.x) * (a.y + b.y))
		if nrm.length() < 1e-4:
			return false
		nrm = nrm.normalized()
		if nrm.y < 0.0:
			nrm = -nrm
		var ax := Vector3.UP.cross(nrm)
		if ax.length() < 0.05:
			ax = Vector3.RIGHT
		ax = ax.normalized()
		var ay := nrm.cross(ax)
		var flat := PackedVector2Array()
		for q in poly:
			flat.append(Vector2(q.dot(ax), q.dot(ay)))
		var corner := Vector2(INF, INF)
		for q in flat:
			corner = corner.min(q)
		var tris := Geometry2D.triangulate_polygon(flat)
		if tris.is_empty():
			tris = Geometry2D.triangulate_delaunay(flat)
		if tris.is_empty():
			return false
		for j in range(0, tris.size(), 3):
			var ia: int = tris[j]
			var ib: int = tris[j + 1]
			var ic: int = tris[j + 2]
			var p0 := poly[ia]
			var p1 := poly[ib]
			var p2 := poly[ic]
			if (p1 - p0).cross(p2 - p0).length() < 1e-4:
				continue
			mb.flat_tri(p0, p1, p2, nrm, flat[ia] - corner, flat[ib] - corner, flat[ic] - corner, roof, uv2_roof)
			drawn += 1
	if drawn == 0:
		return false
	var boxes := _plane_boxes(polys)
	for pi in polys.size():
		var poly := polys[pi]
		var flat2 := PackedVector2Array()
		for q in poly:
			flat2.append(Vector2(q.x, q.z))
		var wind := 1.0 if ring_area(flat2) > 0.0 else -1.0
		for k in poly.size():
			var a := poly[k]
			var b := poly[(k + 1) % poly.size()]
			var a2 := Vector2(a.x, a.z)
			var b2 := Vector2(b.x, b.z)
			var ln := a2.distance_to(b2)
			if ln < 0.05:
				continue
			var t := (b2 - a2) / ln
			var out2 := Vector2(t.y, -t.x) * wind
			var out := Vector3(out2.x, 0.0, out2.y)
			for run in _open_runs(polys, pi, a, b, out2, boxes):
				var p0 := a.lerp(b, float(run[0]))
				var p1 := a.lerp(b, float(run[1]))
				var pa := Vector2(p0.x, p0.z)
				var pb := Vector2(p1.x, p1.z)
				if _is_passage_cut_edge(pa, pb, out2, sides):
					continue
				_passage_wall(mb, pa, pb, y_clear, p0.y, p1.y, out, wall, hi, uv2_wall.x, uv2_wall.y)
	return true

# ============================================================================================ trees

## Tree kinds from the baker: 0 mapped, 1 row, 2 needle wood, 3 broadleaf wood, 4 mixed wood, 5 park,
## 6 garden, 7 scrub, 8 allotment.
const KIND_SPECIES := {
	0: {"Broadleaf": 0.6, "Birch": 0.4}, 1: {"Poplar": 0.5, "Broadleaf": 0.5},
	2: {"Pine": 0.85, "Spruce": 0.1, "Birch": 0.05}, 3: {"Broadleaf": 0.7, "Birch": 0.3},
	4: {"Pine": 0.45, "Broadleaf": 0.3, "Birch": 0.15, "Spruce": 0.1}, 5: {"Broadleaf": 0.7, "Birch": 0.2, "Spruce": 0.1},
	6: {"Broadleaf": 0.45, "Birch": 0.25, "Spruce": 0.2, "Poplar": 0.1}, 7: {"Broadleaf": 0.6, "Birch": 0.4},
	8: {"Broadleaf": 1.0}}
const KIND_SCALE := {0: 1.0, 1: 1.0, 2: 1.05, 3: 1.0, 4: 1.0, 5: 0.95, 6: 0.75, 7: 0.45, 8: 0.5}

func build_trees() -> void:
	var group := _group("Trees")
	var meshes: Dictionary = SURROUNDINGS.tree_meshes()
	var foliage := ShaderMaterial.new()
	foliage.shader = FOLIAGE_SHADER
	foliage.set_shader_parameter("grain", WORLD.noise_texture("grain"))
	foliage.set_shader_parameter("linear_colors", true)
	foliage.set_shader_parameter("variety", 1.0)
	foliage.set_shader_parameter("translucency", 0.45)
	wet_materials.append(foliage)
	var impostor_mat := _impostor_material()
	_impostor_mat = impostor_mat
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	quad.center_offset = Vector3(0.0, 0.5, 0.0)
	var recs := _cached_meshes("trees")
	if recs.is_empty():
		recs = _take_ahead("trees", _tree_records.bind(meshes))
		_store_meshes("trees", recs)
	for rec in recs: # [species ("" for the far cards), instance buffer, count]
		_add_trees(group, rec[0], rec[1], rec[2], meshes, foliage, quad, impostor_mat)

## The trees as instance buffers: one record [species, buffer, count] per TREE_CHUNK cell and species (the full meshes),
## then one with species "" per IMPOSTOR_CHUNK cell (the far cards). Cached as "trees". `meshes` says which species
## exist; the rest are planted as Broadleaf. hash2 and _pick are inlined: this runs 750,000 times.
func _tree_records(meshes: Dictionary) -> Array:
	var trees: Array = map.raw.get("trees", [])
	# per kind: the species and the cumulative share at which _pick(KIND_SPECIES[kind], r) takes each
	var kind_names := {}
	var kind_cum := {}
	for kind in KIND_SPECIES:
		var weights: Dictionary = KIND_SPECIES[kind]
		var total := 0.0
		for k in weights:
			total += weights[k]
		var names := []
		var cum := []
		var acc := 0.0
		for k in weights:
			acc += weights[k] / total
			names.append(k if meshes.has(k) else "Broadleaf")
			cum.append(acc)
		kind_names[kind] = names
		kind_cum[kind] = cum
	var dims := {}
	var leaf := {}
	for species in ["Pine", "Spruce", "Broadleaf", "Birch", "Poplar"]:
		dims[species] = _tree_dims(species)
		leaf[species] = _species_colour(species)
	# chunk -> species -> [transforms, tints]; and chunk -> impostor [transforms, tints]
	var near := {}
	var far := {}
	var s3 := 3.0 * 37.719 # hash2's salt terms
	var s5 := 5.0 * 37.719
	var s6 := 6.0 * 37.719
	var s7 := 7.0 * 37.719
	var s8 := 8.0 * 37.719
	var s9 := 9.0 * 37.719
	var s10 := 10.0 * 37.719
	for k in range(0, trees.size(), 3):
		var x: float = trees[k]
		var y: float = trees[k + 1]
		var kind := int(trees[k + 2])
		var base := x * 12.9898 + y * 78.233
		var v := sin(base + s3) * 43758.5453
		var r := v - floorf(v)
		var sel := kind if kind_cum.has(kind) else 0 # (an unknown kind plants as kind 0 but keeps its own scale)
		var cum: Array = kind_cum[sel]
		var names: Array = kind_names[sel]
		var species: String = names[0]
		for q in cum.size():
			if r <= cum[q]:
				species = names[q]
				break
		v = sin(base + s5) * 43758.5453
		var size := (0.72 + (v - floorf(v)) * 0.5) * float(KIND_SCALE.get(kind, 1.0))
		v = sin(base + s7) * 43758.5453
		var tall := size * (0.9 + (v - floorf(v)) * 0.25)
		var g := map.ground(x, y) - 0.25
		var at := Vector2(x, y) # (single precision, as _chunk_of(Vector2(x, y)) cuts it)
		var c := Vector2i(floori(at.x / TREE_CHUNK), floori(at.y / TREE_CHUNK))
		var cf := Vector2i(floori(at.x / IMPOSTOR_CHUNK), floori(at.y / IMPOSTOR_CHUNK))
		if not near.has(c):
			near[c] = {}
		if not far.has(cf):
			far[cf] = [[], []]
		if not near[c].has(species):
			near[c][species] = [[], []]
		v = sin(base + s6) * 43758.5453
		var basis := Basis(Vector3.UP, (v - floorf(v)) * TAU).scaled(Vector3(size, tall, size))
		v = sin(base + s8) * 43758.5453
		var tint := 0.82 + (v - floorf(v)) * 0.3
		v = sin(base + s9) * 43758.5453
		var cr := tint * (0.94 + (v - floorf(v)) * 0.12)
		v = sin(base + s10) * 43758.5453
		var col := Color(cr, tint, tint * (0.88 + (v - floorf(v)) * 0.16))
		var origin := Vector3(x, g, y)
		near[c][species][0].append(Transform3D(basis, origin))
		near[c][species][1].append(col)
		var d: Vector2 = dims[species]
		far[cf][0].append(Transform3D(Basis.from_scale(Vector3(d.x * 2.0 * size, d.y * tall, 1.0)), origin))
		var lc: Color = leaf[species]
		far[cf][1].append(Color(lc.r * tint, lc.g * tint, lc.b * tint, 1.0))
	var recs: Array = []
	for c in near:
		for species in near[c]:
			var lists: Array = near[c][species]
			recs.append([species, instance_buffer(lists[0], lists[1]), lists[0].size()])
	for cf in far:
		recs.append(["", instance_buffer(far[cf][0], far[cf][1]), far[cf][0].size()])
	return recs

## One chunk's trees of one species (full meshes near the camera), or with species "" one big chunk's far cards
## (few draw calls; the shader drops the cards near the camera, where the real trees stand).
func _add_trees(group: Node3D, species: String, buf: PackedFloat32Array, count: int, meshes: Dictionary, foliage: Material,
		quad: Mesh, impostor_mat: Material) -> void:
	if species != "":
		var mmi := _multimesh_buffer(group, meshes[species], buf, count, true, foliage)
		mmi.visibility_range_end = TREE_NEAR * draw_scale
		mmi.visibility_range_end_margin = 40.0
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		_ranged.append([mmi, TREE_NEAR])
		var proxy_mesh: Mesh = SURROUNDINGS._tree_proxy(species, meshes[species])
		var twin := _multimesh_buffer(group, proxy_mesh, buf, count, true, SURROUNDINGS._tree_proxy_material)
		twin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		twin.visibility_range_end = TREE_NEAR * draw_scale
		twin.visibility_range_end_margin = 40.0
		twin.visible = draw_scale > 0.65
		_ranged.append([twin, TREE_NEAR])
		_tree_shadow_proxies.append(twin)
	else:
		var imp := _multimesh_buffer(group, quad, buf, count, true, impostor_mat)
		imp.visibility_range_begin = maxf(0.0, TREE_NEAR * draw_scale - 50.0 - 182.0)
		imp.visibility_range_end = (TREE_FAR + IMPOSTOR_CHUNK) * draw_scale
		_ranged.append([imp, TREE_FAR + IMPOSTOR_CHUNK])
		_tree_impostors.append(imp)
		imp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

## Plot fences are baked as short independent segments so gaps remain clear for driveways.
## Fence segments that a longer, parallel one within 0.8 m already covers (a mapped barrier next to a generated
## plot boundary): both would draw, and their panels cross like a double fence. Returns {index: true}.
func _doubled_fences(walls: Array) -> Dictionary:
	return TownMap.doubled_fences(walls)

const HEDGE_STEP := 1.7 ## m between the bush clusters of a hedge row

func build_fences() -> void:
	var group := _group("Garden Fences")
	var fence := _model("Fence", _fallback_fence)
	var recs := _cached_meshes("fences")
	if recs.is_empty():
		recs = _take_ahead("fences", _fence_records.bind(fence))
		_store_meshes("fences", recs)
	var cells: Array = recs[0] # the panels
	var panels := _multimesh_cells(group, fence[0], cells, false, null, 280.0)
	for k in panels.size():
		panels[k].name = "PlotFencePanels" if k == 0 else "PlotFencePanels%d" % k
		panels[k].cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Low shrubs on selected boundaries soften the hard edges and make garden rows read from the street.
	var bush := _bush_mesh() if recs[1] == true else null
	if bush != null:
		for bm in _multimesh_cells(group, bush, recs[2], false, null, 320.0):
			bm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Simple dark soil rectangles inside home gardens and the mapped allotments.
	var bed_mesh := BoxMesh.new()
	bed_mesh.size = Vector3.ONE
	var soil := StandardMaterial3D.new()
	soil.albedo_color = Color(0.22, 0.14, 0.075)
	soil.roughness = 1.0
	for gm in _multimesh_cells(group, bed_mesh, recs[3], false, soil, 240.0):
		gm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

var _bush: Variant = false ## _bush_mesh(): false until looked up, then the Mesh or null

## The hedges' bush: roadside.glb's BushCluster (null when the model or the mesh is missing). Looked up once per builder.
## The fences' cache stores only whether there was one (the cache holds no objects, see _pack_meshes).
func _bush_mesh() -> Mesh:
	if _bush is bool:
		_bush = null
		var roadside: Node = WORLD_ASSETS._load_model(ROADSIDE_MODELS)
		if roadside:
			for mi in roadside.find_children("BushCluster", "MeshInstance3D", true, false):
				_bush = (mi as MeshInstance3D).mesh
				break
			roadside.free()
	return _bush

## The fences step's instance data, cached as "fences": [panel cells, whether there is a shrub mesh (_bush_mesh), shrub cells, bed
## cells], each a list of [instance buffer, count] per SMALL_CHUNK cell (_chunk_cells). `fence` is the panel model
## ([mesh, its transform in town.glb]).
func _fence_records(fence: Array) -> Array:
	var xfs := []
	var walls: Array = map.raw.get("fences", [])
	var doubled := _doubled_fences(walls)
	for wi in walls.size():
		if doubled.has(wi):
			continue
		var w: Array = walls[wi]
		var style := int(w[4]) if w.size() > 4 else 0
		if style == 2 or style == 4:
			continue # hedge rows use the bush mesh below instead of metal panels
		if Vector2(float(w[0]), float(w[1])).distance_to(Vector2(float(w[2]), float(w[3]))) < 0.35:
			continue
		# the stretches off the streets' lanes (TownMap.fence_pieces: the same ones are solid)
		for piece_ab: Array in map.fence_pieces(Vector2(float(w[0]), float(w[1])), Vector2(float(w[2]), float(w[3]))):
			var a: Vector2 = piece_ab[0]
			var b: Vector2 = piece_ab[1]
			var d := b - a
			var length := d.length()
			var piece := 2.5
			var count := maxi(1, int(ceil(length / piece)))
			for i in count:
				var start := length * float(i) / count
				var span := length / count
				var p := a + d.normalized() * start
				var scale_y := 0.68 if style == 2 else (0.9 if style == 3 else 1.0)
				var basis := Basis(Vector3.UP, atan2(-d.y, d.x)).scaled_local(Vector3(span / 2.5, scale_y, 1.0)) # the panel runs along +X
				xfs.append(Transform3D(basis, Vector3(p.x, map.ground(p.x, p.y), p.y)))
	var local: Transform3D = fence[1]
	var placed := []
	for xf in xfs:
		placed.append(xf * local)
	var panel_cells := _chunk_cells(placed, [])
	var bush := _bush_mesh()
	var bush_cells: Array = []
	if bush:
		var bushes := []
		# a hedge (style 2) is a row of bush clusters standing on its line, end to end (the cluster is ~2.1 m long
		# along its X), so the hedge the car hits (TownMap: a 0.48 m half-thick wall on that line) is the one drawn
		for wi in walls.size():
			var w: Array = walls[wi]
			if int(w[4]) != 2:
				continue
			if Vector2(float(w[0]), float(w[1])).distance_to(Vector2(float(w[2]), float(w[3]))) < 0.35:
				continue
			for piece_ab: Array in map.fence_pieces(Vector2(float(w[0]), float(w[1])), Vector2(float(w[2]), float(w[3]))):
				var a: Vector2 = piece_ab[0]
				var d: Vector2 = piece_ab[1] - a
				var steps := maxi(1, int(ceil(d.length() / HEDGE_STEP)))
				var yaw := atan2(-d.y, d.x)
				for j in steps:
					var p := a + d * ((float(j) + 0.5) / float(steps))
					var s := 0.8 + hash2(p.x, p.y, 17.0) * 0.3
					var turn := yaw + (hash2(p.x, p.y, 19.0) - 0.5) * 0.5 + (PI if hash2(p.x, p.y, 23.0) > 0.5 else 0.0)
					bushes.append(Transform3D(Basis(Vector3.UP, turn).scaled(Vector3.ONE * s), Vector3(p.x, map.ground(p.x, p.y), p.y)))
		bush_cells = _chunk_cells(bushes, [])
	var beds := []
	for bed in map.raw.get("garden_beds", []):
		var p := Vector2(float(bed[0]), float(bed[1]))
		var basis := Basis(Vector3.UP, float(bed[2])).scaled_local(Vector3(float(bed[3]), 0.12, float(bed[4])))
		beds.append(Transform3D(basis, Vector3(p.x, map.ground(p.x, p.y) + 0.05, p.y)))
	return [panel_cells, bush != null, bush_cells, _chunk_cells(beds, [])]

func _fallback_fence() -> Mesh:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(2.5, 1.0, 0.12)
	return mesh

func _multimesh(parent: Node3D, mesh: Mesh, xfs: Array, tints: Array, mat: Material) -> MultiMeshInstance3D:
	return _multimesh_buffer(parent, mesh, instance_buffer(xfs, tints), xfs.size(), not tints.is_empty(), mat)

## MultiMesh's raw instance data for transforms (and colours): 12 floats a transform (its 3x4 rows), 4 a colour.
## One buffer write is much faster than a set_instance_transform() call per instance.
static func instance_buffer(xfs: Array, tints: Array) -> PackedFloat32Array:
	var stride := 16 if not tints.is_empty() else 12
	var buf := PackedFloat32Array()
	buf.resize(xfs.size() * stride)
	var o := 0
	for i in xfs.size():
		var t: Transform3D = xfs[i]
		buf[o] = t.basis.x.x; buf[o + 1] = t.basis.y.x; buf[o + 2] = t.basis.z.x; buf[o + 3] = t.origin.x
		buf[o + 4] = t.basis.x.y; buf[o + 5] = t.basis.y.y; buf[o + 6] = t.basis.z.y; buf[o + 7] = t.origin.y
		buf[o + 8] = t.basis.x.z; buf[o + 9] = t.basis.y.z; buf[o + 10] = t.basis.z.z; buf[o + 11] = t.origin.z
		if stride == 16:
			var c: Color = tints[i]
			buf[o + 12] = c.r; buf[o + 13] = c.g; buf[o + 14] = c.b; buf[o + 15] = c.a
		o += stride
	return buf

func _multimesh_buffer(parent: Node3D, mesh: Mesh, buf: PackedFloat32Array, count: int, colors: bool, mat: Material) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = colors
	mm.mesh = mesh
	mm.instance_count = count
	if count > 0:
		mm.buffer = buf
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	parent.add_child(mmi)
	return mmi

static func _pick(weights: Dictionary, r: float) -> String:
	var total := 0.0
	for k in weights:
		total += weights[k]
	var acc := 0.0
	for k in weights:
		acc += weights[k] / total
		if r <= acc:
			return k
	return weights.keys()[0]

static func _tree_dims(species: String) -> Vector2:
	return {"Pine": Vector2(3.0, 16.0), "Spruce": Vector2(3.0, 17.0), "Broadleaf": Vector2(4.5, 14.0),
		"Birch": Vector2(2.8, 11.0), "Poplar": Vector2(1.8, 20.0)}.get(species, Vector2(3.5, 13.0))

static func _species_colour(species: String) -> Color:
	return {"Pine": Color(0.16, 0.25, 0.13), "Spruce": Color(0.11, 0.2, 0.12), "Broadleaf": Color(0.24, 0.36, 0.14),
		"Birch": Color(0.34, 0.45, 0.2), "Poplar": Color(0.24, 0.36, 0.15)}.get(species, Color(0.22, 0.33, 0.14))

## A camera-facing card with a soft round crown on a short trunk, for the trees past TREE_NEAR.
func _impostor_material() -> StandardMaterial3D:
	var img := Image.create(64, 128, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var noise := FastNoiseLite.new()
	noise.frequency = 0.12
	for y in 128:
		for x in 64:
			var u := (x - 31.5) / 31.5
			var v := y / 127.0 # 0 top
			var crown := 1.0 - Vector2(u, (v - 0.4) / 0.42).length()
			var n := noise.get_noise_2d(x, y) * 0.35
			if crown + n > 0.0:
				var shade := 0.75 + 0.35 * (1.0 - v) + n * 0.4
				img.set_pixel(x, y, Color(shade, shade, shade, 1.0))
			elif absf(u) < 0.08 and v > 0.7:
				img.set_pixel(x, y, Color(0.35, 0.28, 0.22, 1.0))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.vertex_color_use_as_albedo = true
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	m.alpha_scissor_threshold = 0.5
	m.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	m.billboard_keep_scale = true
	m.roughness = 1.0
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	# invisible near the camera, where the real trees stand; dithered in over the hand-over
	m.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_DITHER
	m.distance_fade_min_distance = TREE_NEAR - 50.0
	m.distance_fade_max_distance = TREE_NEAR - 5.0
	return m

# ============================================================================================ props

var _vegetation: Node3D

## How far the trees, crops and the range-limited props (fences, hedges, garden beds, lamps, signals, shelters, parked
## cars) draw, as a share of their full ranges: the graphics preset's ow_draw_scale. The impostor cards hand over at
## the near trees' new range.
func set_draw_scale(k: float) -> void:
	draw_scale = k
	for pair in _ranged:
		var inst: GeometryInstance3D = pair[0]
		if is_instance_valid(inst):
			inst.visibility_range_end = float(pair[1]) * k
	var show_tree_shadows := k > 0.65
	for twin in _tree_shadow_proxies:
		if is_instance_valid(twin):
			twin.visible = show_tree_shadows
	var imp_begin := maxf(0.0, TREE_NEAR * k - 50.0 - 182.0)
	for imp in _tree_impostors:
		if is_instance_valid(imp):
			imp.visibility_range_begin = imp_begin
	if _impostor_mat:
		_impostor_mat.distance_fade_min_distance = TREE_NEAR * k - 50.0
		_impostor_mat.distance_fade_max_distance = TREE_NEAR * k - 5.0
	if is_instance_valid(_vegetation) and _vegetation.has_method("set_draw_scale"):
		_vegetation.set_draw_scale(k)

## A town.glb mesh by name, or the fallback built here.
func _model(name: String, fallback: Callable) -> Array:
	if models.has(name):
		return models[name]
	return [fallback.call(), Transform3D.IDENTITY]

## With range_end > 0 the instances are split into SMALL_CHUNK cells that each stop drawing past range_end, and
## the first cell's MultiMeshInstance3D is returned (so don't index instances through it).
func _place_many(parent: Node3D, name: String, mesh_xf: Array, xfs: Array, tints := [], mat: Material = null, range_end := 0.0) -> MultiMeshInstance3D:
	if xfs.is_empty():
		return null
	var local: Transform3D = mesh_xf[1]
	var out := []
	for xf in xfs:
		out.append(xf * local)
	if range_end > 0.0:
		var cells := _multimesh_chunked(parent, mesh_xf[0], out, tints, mat, range_end)
		for k in cells.size():
			cells[k].name = name if k == 0 else "%s%d" % [name, k]
		return cells[0]
	var mmi := _multimesh(parent, mesh_xf[0], out, tints, mat)
	mmi.name = name
	return mmi

## One MultiMesh per SMALL_CHUNK cell, each drawn only while the camera is within range_end of the cell's
## centre: a single town-wide MultiMesh of small things (fence panels, parked cars) is drawn whole whenever any
## of it is in view. Things show at least range_end - 91 m away (half a cell's diagonal).
func _multimesh_chunked(parent: Node3D, mesh: Mesh, xfs: Array, tints: Array, mat: Material, range_end: float) -> Array[MultiMeshInstance3D]:
	return _multimesh_cells(parent, mesh, _chunk_cells(xfs, tints), not tints.is_empty(), mat, range_end)

## The instances split into `cell_size` squares (SMALL_CHUNK by default), each as [instance buffer (instance_buffer), count].
func _chunk_cells(xfs: Array, tints: Array, cell_size := SMALL_CHUNK) -> Array:
	var cells := {}
	for i in xfs.size():
		var o: Vector3 = (xfs[i] as Transform3D).origin
		var c := _chunk_of(Vector2(o.x, o.z), cell_size)
		if not cells.has(c):
			cells[c] = [[], []]
		cells[c][0].append(xfs[i])
		if not tints.is_empty():
			cells[c][1].append(tints[i])
	var out := []
	for c in cells:
		out.append([instance_buffer(cells[c][0], cells[c][1]), cells[c][0].size()])
	return out

## One MultiMeshInstance3D per cell of _chunk_cells(), drawn within range_end.
func _multimesh_cells(parent: Node3D, mesh: Mesh, cells: Array, colors: bool, mat: Material, range_end: float) -> Array[MultiMeshInstance3D]:
	var out: Array[MultiMeshInstance3D] = []
	for cell in cells:
		var mmi := _multimesh_buffer(parent, mesh, cell[0], cell[1], colors, mat)
		mmi.visibility_range_end = range_end
		mmi.visibility_range_end_margin = 20.0
		_ranged.append([mmi, range_end])
		out.append(mmi)
	return out

## Wheat, maize, grass, flowers and bushes, planted around the camera as it drives (vegetation.gd).
func build_vegetation() -> void:
	var veg: Node3D = VEGETATION.new()
	veg.name = "Vegetation"
	if veg.setup(map):
		_vegetation = veg
		if not is_equal_approx(draw_scale, 1.0):
			veg.set_draw_scale(draw_scale)
		for m in veg.weather_materials():
			wet_materials.append(m)
		root.add_child(veg)
	else:
		veg.free()

## Barriers where a road meets the edge of the playable area: a striped beam across it on posts with a red sign, or
## for the S1's turn-around a long row of concrete blocks. The collision comes from the baked style-4 fence segment.
func build_closures() -> void:
	var group := _group("Road ends")
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.85
	var xfs := []
	var tints := []
	var red := Color(0.78, 0.08, 0.06)
	var white := Color(0.93, 0.93, 0.9)
	var grey := Color(0.62, 0.62, 0.6)
	for c in map.closures:
		var p := Vector2(float(c[0]), float(c[1]))
		var h := float(c[2])
		var w := float(c[3])
		var turn := int(c[4]) == 1
		var side := Vector2(-sin(h), cos(h)) # along the barrier
		var yaw := atan2(-side.y, side.x)
		var g := map.ground(p.x, p.y)
		if turn:
			var n := int(w / 3.0)
			for i in n:
				var q: Vector2 = p + side * ((float(i) + 0.5) / n - 0.5) * w
				xfs.append(Transform3D(Basis(Vector3.UP, yaw).scaled_local(Vector3(3.0, 0.9, 0.5)), Vector3(q.x, map.ground(q.x, q.y) + 0.45, q.y)))
				tints.append(grey)
				xfs.append(Transform3D(Basis(Vector3.UP, yaw).scaled_local(Vector3(3.0, 0.2, 0.52)), Vector3(q.x, map.ground(q.x, q.y) + 1.0, q.y)))
				tints.append(red if i % 2 == 0 else white)
			continue
		for end in [-1.0, 1.0]:
			var q: Vector2 = p + side * end * (w * 0.5)
			xfs.append(Transform3D(Basis().scaled(Vector3(0.18, 1.5, 0.18)), Vector3(q.x, map.ground(q.x, q.y) + 0.75, q.y)))
			tints.append(white)
		var parts := maxi(2, int(w / 1.2) / 2 * 2)
		for row in 2:
			for i in parts:
				var q: Vector2 = p + side * ((float(i) + 0.5) / parts - 0.5) * w
				var y := map.ground(q.x, q.y) + 0.85 + row * 0.4
				xfs.append(Transform3D(Basis(Vector3.UP, yaw).scaled_local(Vector3(w / parts, 0.2, 0.08)), Vector3(q.x, y, q.y)))
				tints.append(red if (i + row) % 2 == 0 else white)
		# a red board on a post at the middle: the road is closed
		xfs.append(Transform3D(Basis().scaled(Vector3(0.1, 1.4, 0.1)), Vector3(p.x, g + 0.7, p.y)))
		tints.append(grey)
		xfs.append(Transform3D(Basis(Vector3.UP, yaw).scaled_local(Vector3(0.9, 0.9, 0.05)), Vector3(p.x, g + 1.75, p.y)))
		tints.append(red)
		xfs.append(Transform3D(Basis(Vector3.UP, yaw).scaled_local(Vector3(0.65, 0.14, 0.06)), Vector3(p.x, g + 1.75, p.y)))
		tints.append(white)
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	if not xfs.is_empty():
		_multimesh(group, box, xfs, tints, mat)

func build_props() -> void:
	var group := _group("Props")
	var hit := _cached_props()
	var fresh := {}
	_build_lamps(group, hit, fresh)
	_build_signals(group)
	# bus shelters at the stops, back to the pavement, facing the road
	var stop_xfs := []
	for s in map.raw.get("stops", []):
		var p := Vector2(s[0], s[1])
		var near := map.nearest_road(p, 25.0)
		if near.is_empty():
			continue
		var dir: Vector2 = near.dir
		var side := Vector2(-dir.y, dir.x)
		var sgn := signf((p - near.pos).dot(side))
		if sgn == 0.0:
			sgn = 1.0
		var q: Vector2 = near.pos + side * sgn * (map.road_w[near.road] * 0.5 + 2.6)
		if map.inside_building(q) or not map.road_at(q.x, q.y, -INF, 1.3).is_empty():
			continue # in a house, or its 1.1 m post reaches a lane (a bend, another street)
		var face := -side * sgn
		stop_xfs.append(Transform3D(Basis(Vector3.UP, atan2(face.x, face.y) + PI), Vector3(q.x, map.ground(q.x, q.y), q.y)))
		map.add_post(q, 1.1)
	_place_many(group, "BusShelters", _model("BusShelter", _fallback_shelter), stop_xfs, [], null, 450.0)
	_build_level_crossings(group)
	_build_parked_cars(group, hit, fresh)
	if hit.is_empty() and mesh_cache_dir != "":
		_store_meshes("props", [fresh])

## What the last warm run kept of the street furniture's placements (_lamp_placements, _parked_placements), {} on a miss.
## Those are ~0.2 s of map queries; the nodes are made from the stored cells either way.
func _cached_props() -> Dictionary:
	var hit := _cached_meshes("props")
	if hit.is_empty() or not hit[0] is Dictionary:
		return {}
	return hit[0]

## The instances of a _chunk_cells() result as MultiMeshInstance3Ds named name, name1, name2... (as _place_many names them).
func _place_cells(parent: Node3D, name: String, mesh: Mesh, cells: Array, colors: bool, mat: Material, range_end: float, shadows := true) -> void:
	var nodes := _multimesh_cells(parent, mesh, cells, colors, mat, range_end)
	for k in nodes.size():
		nodes[k].name = name if k == 0 else "%s%d" % [name, k]
		if not shadows:
			nodes[k].cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _build_lamps(group: Node3D, hit := {}, fresh := {}) -> void:
	var mesh_xf := _model("Streetlamp", _fallback_lamp)
	var lamp_mesh := _with_surface_material(mesh_xf[0], "Lamp", _new_lamp_material())
	var made: Dictionary = hit
	if not hit.has("lamps"):
		made = _lamp_placements(mesh_xf[1])
		fresh.merge(made)
	lamp_spots = made.lamp_spots
	lamp_dirs = made.lamp_dirs
	_lamp_cells = made.lamp_grid
	_place_cells(group, "Streetlamps", lamp_mesh, made.lamps, false, null, LAMP_RANGE, false)

## The glowing lamp-head material the open world drives at night (made once, here).
func _new_lamp_material() -> StandardMaterial3D:
	lamp_material = StandardMaterial3D.new()
	lamp_material.albedo_color = Color(0.95, 0.92, 0.82)
	lamp_material.emission_enabled = true
	lamp_material.emission = Color(1.0, 0.82, 0.55)
	lamp_material.emission_energy_multiplier = 0.0
	return lamp_material

## Every streetlamp's placement: the instance cells (_chunk_cells of its transforms times the model's local one), the
## head positions and directions the lights hang at, and the lookup grid over them.
func _lamp_placements(local: Transform3D) -> Dictionary:
	var spots := PackedVector3Array()
	var dirs := PackedVector3Array()
	var grid := {}
	var lamps := TownMap._flat(map.raw.get("lamps", []))
	var xfs := []
	for p in lamps:
		var near := map.nearest_road(p, 14.0)
		var face := Vector2(0, 1)
		if not near.is_empty():
			face = ((near.pos as Vector2) - p).normalized()
			if face == Vector2.ZERO:
				face = Vector2(0, 1)
		var g := map.ground(p.x, p.y)
		# the arm reaches over the road: the model's front (-Z) points at it
		var basis := Basis(Vector3.UP, atan2(-face.x, -face.y))
		xfs.append(Transform3D(basis, Vector3(p.x, g, p.y)))
		var spot := lamp_head(map, p, face, g)
		var cell := Vector2i(floori(spot.x / LAMP_CELL), floori(spot.z / LAMP_CELL))
		var in_cell: PackedInt32Array = grid.get(cell, PackedInt32Array())
		in_cell.append(spots.size())
		grid[cell] = in_cell
		spots.append(spot)
		dirs.append(Vector3(face.x, 0.0, face.y))
	var out := []
	for xf in xfs:
		out.append(xf * local)
	return {"lamps": _chunk_cells(out, []), "lamp_spots": spots, "lamp_dirs": dirs, "lamp_grid": grid}

## m a lamp's light keeps from the building walls: OpenWorld hangs its pooled OmniLight3D (falling off as d^-1.8) at
## lamp_spots, and a head 1-2 m from a facade lit the wall 10-30x brighter than the road 8 m below, an over-bright
## blob on the house (2026-11-16 QA, Rajsko). Only the light moves (towards the road, out from the wall); the pole
## and its glowing head stay where they are drawn.
const LAMP_WALL_CLEAR := 4.0

## Where the light of the lamp whose pole stands at p hangs: the head 1.6 m out over the road (face: towards the road,
## g: ground height), pushed out to LAMP_WALL_CLEAR from any building wall near it (outward along the wall's normal,
## so a pole drawn inside a footprint still gets its light out; at most 3 m). clear 0: the head itself.
static func lamp_head(map: TownMap, p: Vector2, face := Vector2.INF, g := NAN, clear := LAMP_WALL_CLEAR) -> Vector3:
	if face == Vector2.INF:
		face = Vector2(0, 1)
		var near := map.nearest_road(p, 14.0)
		if not near.is_empty():
			face = ((near.pos as Vector2) - p).normalized()
			if face == Vector2.ZERO:
				face = Vector2(0, 1)
	if is_nan(g):
		g = map.ground(p.x, p.y)
	var h := p + face * 1.6
	var start := h
	if clear > 0.0:
		for it in 4:
			var push := Vector2.ZERO
			for bi in map.buildings_near(h, clear):
				var f := map.building_faces(bi)
				for k in range(0, f.size(), 6):
					var a := Vector2(f[k], f[k + 1])
					var b := Vector2(f[k + 2], f[k + 3])
					var n := Vector2(f[k + 4], f[k + 5])
					var q := Geometry2D.get_closest_point_to_segment(h, a, b)
					var off := h - q
					if off.length() >= clear:
						continue
					# signed: negative behind the wall (inside the footprint)
					var sd := off.length() * (1.0 if off.dot(n) >= 0.0 else -1.0)
					var amount := clear - sd
					if amount > push.dot(n):
						push += n * (amount - maxf(push.dot(n), 0.0))
			if push == Vector2.ZERO:
				break
			h += push
			if h.distance_to(start) > 3.0:
				h = start + (h - start).normalized() * 3.0
				break
	return Vector3(h.x, g + 8.6, h.y)

## The up to count lamp heads nearest to (x, z) within radius metres, nearest first, from the lamp grid: a few dozen
## candidates however many lamps the town has (the open world's real lights follow the car through this).
func lamps_near(x: float, z: float, count: int, radius: float) -> PackedVector3Array:
	var best_d := PackedFloat32Array()
	var best_i := PackedInt32Array()
	var r2 := radius * radius
	var c0 := Vector2i(floori((x - radius) / LAMP_CELL), floori((z - radius) / LAMP_CELL))
	var c1 := Vector2i(floori((x + radius) / LAMP_CELL), floori((z + radius) / LAMP_CELL))
	for cx in range(c0.x, c1.x + 1):
		for cz in range(c0.y, c1.y + 1):
			var ids = _lamp_cells.get(Vector2i(cx, cz))
			if ids == null:
				continue
			for k in ids:
				var q := lamp_spots[k]
				var d := (q.x - x) * (q.x - x) + (q.z - z) * (q.z - z)
				if d >= r2:
					continue
				if best_d.size() >= count and d >= best_d[best_d.size() - 1]:
					continue
				var at := best_d.size()
				while at > 0 and best_d[at - 1] > d:
					at -= 1
				best_d.insert(at, d)
				best_i.insert(at, k)
				if best_d.size() > count:
					best_d.resize(count)
					best_i.resize(count)
	var out := PackedVector3Array()
	for k in best_i:
		out.append(lamp_spots[k])
	return out

## A copy of mesh whose surfaces with the material named material_name use mat instead (a MultiMesh can't
## override one surface's material per instance node, so the mesh itself carries it).
static func _with_surface_material(mesh: Mesh, material_name: String, mat: Material) -> Mesh:
	var copy := mesh.duplicate() as Mesh
	for i in copy.get_surface_count():
		var m := copy.surface_get_material(i)
		if m and m.resource_name == material_name:
			copy.surface_set_material(i, mat)
	return copy

func _build_level_crossings(group: Node3D) -> void:
	var xfs := []
	for c in crossing_points:
		var p: Vector2 = c[0]
		var ri: int = c[1]
		var half := map.road_w[ri] * 0.5
		var pts := map.road_pts[ri]
		var j: int = c[3]
		var road_dir := (pts[j + 1] - pts[j]).normalized()
		var side := Vector2(-road_dir.y, road_dir.x)
		for s: float in [-1.0, 1.0]:
			# a barrier post on the right of each approach, 5 m back from the rails, its boom across the lane
			var q := p - road_dir * 5.0 * s + side * (half + 0.9) * s
			var boom_dir := -side * s
			var xf := Transform3D(Basis(Vector3.UP, atan2(-boom_dir.y, boom_dir.x)), Vector3(q.x, map.ground(q.x, q.y), q.y))
			xfs.append(xf)
			map.add_post(q, 0.2)
			# the boom reaches across the approach lane (the road's half), not the oncoming one
			map.booms.append([q, q + boom_dir * minf(6.0, half + 0.9), false, BOOM_UP])
			_boom_posts.append(xf)
	_place_many(group, "LevelCrossings", _model("LevelCrossing", _fallback_crossing), xfs)
	_boom_angle.resize(_boom_posts.size())
	_boom_angle.fill(BOOM_UP)
	var boom_xf := []
	for k in _boom_posts.size():
		boom_xf.append(_boom_transform(k))
	if has_model("LevelCrossingBoom"):
		_boom_local = models["LevelCrossingBoom"][1]
		_boom_mmi = _place_many(group, "LevelCrossingBooms", models["LevelCrossingBoom"], boom_xf)

const BOOM_UP := 1.45 ## rad: a raised boom (0 lies across the road)
const BOOM_RATE := 0.35 ## rad/s: a boom takes about 4 s to come down or go up
const BOOM_HINGE := Vector3(0.0, 1.0, -0.34) ## on the post, in the LevelCrossing model's frame
var _boom_posts: Array = [] ## each boom's post transform (two per crossing, in crossing_points order)
var _boom_angle := PackedFloat32Array()
var _boom_mmi: MultiMeshInstance3D
var _boom_local := Transform3D.IDENTITY

func _boom_transform(k: int) -> Transform3D:
	var post: Transform3D = _boom_posts[k]
	return post * Transform3D(Basis(Vector3(0, 0, 1), _boom_angle[k]), BOOM_HINGE)

## Lowers (closed) or raises the booms of crossing i (an index into crossing_points).
func set_crossing(i: int, closed: bool) -> void:
	for k in [2 * i, 2 * i + 1]:
		if k < map.booms.size():
			map.booms[k][2] = closed

## Swings the booms towards their state; a boom only stops cars once it is nearly down.
func update_crossings(delta: float) -> void:
	if _boom_mmi == null:
		return
	for k in _boom_angle.size():
		var closed: bool = map.booms[k][2]
		var target := 0.0 if closed else BOOM_UP
		if is_equal_approx(_boom_angle[k], target):
			continue
		_boom_angle[k] = move_toward(_boom_angle[k], target, BOOM_RATE * delta)
		map.booms[k][3] = _boom_angle[k]
		_boom_mmi.multimesh.set_instance_transform(k, _boom_transform(k) * _boom_local)

## Traffic signals: one head per arm a signal controls (TownMap.signal_heads), at the kerb beside its stop line,
## facing the traffic it stops. Each is a node of its own so update_signals() can light its lenses.
const SIGNAL_RANGE := 500.0
var _signal_nodes: Array[MeshInstance3D] = []
var _signal_shown := PackedInt32Array()
var _signal_lens := PackedInt32Array() ## surface index of the red, amber and green lens (-1: the fallback mesh has none)
static var _lens_mats := {} ## lens (0 red, 1 amber, 2 green) * 2 + 1 if lit -> material

func _build_signals(group: Node3D) -> void:
	var heads := map.signal_heads()
	if heads.is_empty():
		return
	var parent := Node3D.new()
	parent.name = "TrafficLights"
	group.add_child(parent)
	var mx := _model("TrafficLight", _fallback_signal)
	var mesh: Mesh = mx[0]
	var local: Transform3D = mx[1]
	_signal_lens = PackedInt32Array([-1, -1, -1])
	for i in mesh.get_surface_count():
		var m := mesh.surface_get_material(i)
		var k := ["SignalRed", "SignalAmber", "SignalGreen"].find(m.resource_name if m else "")
		if k >= 0:
			_signal_lens[k] = i
			if not _lens_mats.has(k * 2 + 1) and m is StandardMaterial3D:
				var lit := (m as StandardMaterial3D).duplicate() as StandardMaterial3D
				lit.emission_enabled = true
				lit.emission = lit.albedo_color
				lit.emission_energy_multiplier = 4.0
				var off := (m as StandardMaterial3D).duplicate() as StandardMaterial3D
				off.emission_enabled = false
				off.albedo_color = off.albedo_color.darkened(0.75)
				_lens_mats[k * 2 + 1] = lit
				_lens_mats[k * 2] = off
	for h in heads:
		var q: Vector2 = h[0]
		var face: Vector2 = -(h[1] as Vector2) # the head looks at the traffic coming at it
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.transform = Transform3D(Basis(Vector3.UP, atan2(-face.x, -face.y)), Vector3(q.x, map.ground(q.x, q.y), q.y)) * local
		mi.visibility_range_end = SIGNAL_RANGE
		mi.visibility_range_end_margin = 20.0
		_ranged.append([mi, SIGNAL_RANGE])
		parent.add_child(mi)
		_signal_nodes.append(mi)
		_signal_shown.append(-1)
		map.add_post(q, 0.15)
	update_signals()

## Lights each head's lenses for what it shows at the map's signal clock (only the heads whose state changed).
func update_signals() -> void:
	if _signal_nodes.is_empty() or _signal_lens[0] < 0 or not _lens_mats.has(1):
		return
	var heads := map.signal_heads()
	for i in _signal_nodes.size():
		var st := TownMap.signal_state(heads[i], map.signal_t)
		if st == _signal_shown[i]:
			continue
		_signal_shown[i] = st
		var on := [st == TownMap.SIG_RED or st == TownMap.SIG_RED_AMBER,
			st == TownMap.SIG_AMBER or st == TownMap.SIG_RED_AMBER, st == TownMap.SIG_GREEN]
		for k in 3:
			_signal_nodes[i].set_surface_override_material(_signal_lens[k], _lens_mats[k * 2 + (1 if on[k] else 0)])

const PARKED_CHUNK := 256.0 ## m: larger cells keep 10 parked car models to roughly the same draw-call count as 4 in 128 m cells
const PARKED_RANGE := 400.0
const PARKED_KINDS := ["CarGolf4", "CarSeicento", "CarFocus", "CarSandero", "CarLogan", "CarZafira", "CarI20", "CarV50", "CarVan", "Maluch"]
const PARKED_WEIGHTS := [0.20, 0.15, 0.10, 0.10, 0.10, 0.09, 0.08, 0.06, 0.06, 0.06]

## Cars parked along the residential streets and in the car parks: a realistic Polish town mix in factory colours.
func _build_parked_cars(group: Node3D, hit := {}, fresh := {}) -> void:
	var mesh_xf := {}
	var local_of := {}
	for k in PARKED_KINDS:
		mesh_xf[k] = _model(k, _fallback_car.bind(k))
		local_of[k] = mesh_xf[k][1]
	var made: Dictionary = hit
	if not hit.has("parked"):
		made = _parked_placements(local_of)
		fresh.merge(made)
	else:
		for v in hit.parked_posts: # the cars' collision posts, as _parked_placements stood them
			map.add_post(Vector2(v.x, v.y), v.z)
	var paint := StandardMaterial3D.new()
	paint.vertex_color_use_as_albedo = true
	paint.metallic = 0.25
	paint.roughness = 0.26
	paint.clearcoat_enabled = true
	paint.clearcoat = 0.9
	paint.clearcoat_roughness = 0.06
	for k in PARKED_KINDS:
		var mesh: Mesh = mesh_xf[k][0]
		if models.has(k):
			_place_cells(group, "Parked" + k, _with_surface_material(mesh, "Paint", paint), made.parked[k], true, null, PARKED_RANGE)
		else:
			_place_cells(group, "Parked" + k, mesh, made.parked[k], true, paint, PARKED_RANGE)

## Where the cars park: the instance cells of each kind (_chunk_cells of its transforms times the model's local one, tinted)
## and the collision posts each car stood (in the order it stood them; a later car keeps clear of an earlier one's).
func _parked_placements(local_of: Dictionary) -> Dictionary:
	var posts := PackedVector3Array()
	var lists := {}
	for k in PARKED_KINDS:
		lists[k] = [[], []]
	for ri in map.road_pts.size():
		var kind := map.road_kind[ri]
		if not kind in ["residential", "living_street", "unclassified"] or map.road_bridge[ri]:
			continue
		var pts := map.road_pts[ri]
		var mid := pts[pts.size() / 2]
		if not map.in_town(mid) or map.buildings_near(mid, 35.0).is_empty():
			continue
		var acc := 0.0
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var ln := a.distance_to(b)
			var t := (b - a) / maxf(ln, 1e-3)
			var side := Vector2(-t.y, t.x)
			var d := 9.0 - fmod(acc, 9.0)
			while d < ln:
				var q := a + t * d
				var r := hash2(q.x, q.y, 21.0)
				if r < 0.16:
					var sgn := 1.0 if hash2(q.x, q.y, 22.0) > 0.5 else -1.0
					var spot := q + side * sgn * (map.road_w[ri] * 0.5 + 1.0)
					if not map.inside_building(spot) and map.posts_near(spot, 2.0).is_empty():
						var pick := _pick_index(PARKED_WEIGHTS, hash2(q.x, q.y, 23.0))
						var car_kind: String = PARKED_KINDS[pick]
						var h := atan2(t.y, t.x) + (PI if sgn < 0.0 else 0.0)
						var at := spot + side * sgn * _pavement_nudge(spot, h, side * sgn, car_kind)
						if _parked_clear(at, h, car_kind): # not across another street's lanes (a bend, a junction)
							_add_parked(lists[car_kind], at, h, posts, car_kind)
				d += 9.0
			acc += ln
	var cells := {}
	for k in PARKED_KINDS:
		var out := []
		for xf in lists[k][0]:
			out.append(xf * (local_of[k] as Transform3D))
		cells[k] = _chunk_cells(out, lists[k][1], PARKED_CHUNK)
	return {"parked": cells, "parked_posts": posts}

## Half-length and half-width of a parked car kind (metres).
static func _parked_half(kind: String) -> Vector2:
	var sp := Traffic.kind_spec(kind)
	return Vector2(float(sp.len) * 0.5, float(sp.w) * 0.5)

## The four corners of a parked car's footprint.
func _parked_corners(p: Vector2, heading: float, kind := "CarGolf4") -> PackedVector2Array:
	var hs := _parked_half(kind)
	var f := Vector2(cos(heading), sin(heading)) * hs.x
	var r := Vector2(-f.y, f.x).normalized() * hs.y
	return PackedVector2Array([p + f + r, p + f - r, p - f - r, p - f + r])

## Whether a car parked at p (its footprint and its two collision circles) keeps off every carriageway.
func _parked_clear(p: Vector2, heading: float, kind := "CarGolf4") -> bool:
	var hs := _parked_half(kind)
	var f := Vector2(cos(heading), sin(heading))
	var r := Vector2(-f.y, f.x)
	for fu: float in [-1.0, -0.5, 0.0, 0.5, 1.0]:
		for fv: float in [-1.0, 0.0, 1.0]:
			var q: Vector2 = p + f * (fu * hs.x) + r * (fv * hs.y)
			var hit := map.road_at(q.x, q.y)
			if not hit.is_empty() and float(hit.deck) < 0.5:
				return false
	return true

## How far to slide a car parked at the kerb along `out` (away from the road) so it stands wholly on the pavement
## rather than straddling the kerb step; 0 when it already does or sits wholly off it.
func _pavement_nudge(p: Vector2, heading: float, out: Vector2, kind := "CarGolf4") -> float:
	for d in [0.0, 0.2, 0.4, 0.6, 0.8, 1.0]:
		var n := 0
		for q in _parked_corners(p + out * d, heading, kind):
			if map.kerb_at(q.x, q.y) > 0.0:
				n += 1
		if n == 0 or n == 4:
			return d if n == 4 else 0.0
	return 0.0

## Height a parked car rests at: ground, plus the kerb if any wheel stands on the pavement (none sink into it).
func _parked_y(p: Vector2, heading: float, kind := "CarGolf4") -> float:
	var k := 0.0
	for q in _parked_corners(p, heading, kind):
		k = maxf(k, map.kerb_at(q.x, q.y))
	return map.ground(p.x, p.y) + 0.02 + k

func _add_parked(list: Array, p: Vector2, heading: float, posts: PackedVector3Array, kind := "CarGolf4") -> void:
	var basis := Basis(Vector3.UP, -heading - PI / 2.0)
	list[0].append(Transform3D(basis, Vector3(p.x, _parked_y(p, heading, kind), p.y)))
	var pal := Traffic.paint_palette(kind)
	var col: Color = pal[int(hash2(p.x, p.y, 31.0) * 997.0) % pal.size()]
	list[1].append(col.srgb_to_linear())
	var hs := _parked_half(kind)
	var rad := clampf(hs.y, 0.72, 0.98)
	var span := maxf(0.55, hs.x - rad)
	var f := Vector2(cos(heading), sin(heading))
	for sgn: float in [1.0, -1.0]:
		var q := p + f * (sgn * span)
		map.add_post(q, rad)
		posts.append(Vector3(q.x, q.y, rad))

static func _pick_index(weights: Array, r: float) -> int:
	var acc := 0.0
	for i in weights.size():
		acc += weights[i]
		if r <= acc:
			return i
	return weights.size() - 1

# ---- fallbacks while models/town.glb is missing

static func _fallback_lamp() -> Mesh:
	var pole := MeshBatch.new(false, true)
	var grey := Color(0.45, 0.47, 0.5)
	pole.beam(Vector3(0, 0, 0), Vector3(0, 0, 0.001), 0.18, 8.8, grey)
	pole.beam(Vector3(0, 8.6, 0), Vector3(0, 8.6, -1.7), 0.1, 0.12, grey)
	var mesh := pole.commit()
	var head := MeshBatch.new(false, true)
	head.beam(Vector3(0, 8.45, -1.2), Vector3(0, 8.45, -1.9), 0.32, 0.18, Color(1, 1, 1))
	head.commit(mesh)
	var m0 := StandardMaterial3D.new()
	m0.vertex_color_use_as_albedo = true
	m0.metallic = 0.5
	m0.roughness = 0.5
	mesh.surface_set_material(0, m0)
	var m1 := StandardMaterial3D.new()
	m1.resource_name = "Lamp"
	mesh.surface_set_material(1, m1)
	return mesh

static func _fallback_signal() -> Mesh:
	var mb := MeshBatch.new(false, true)
	mb.beam(Vector3(0, 0, 0), Vector3(0, 0, 0.001), 0.12, 3.2, Color(0.2, 0.2, 0.2))
	mb.beam(Vector3(0, 2.4, -0.05), Vector3(0, 2.4, -0.25), 0.32, 0.95, Color(0.1, 0.1, 0.1))
	mb.beam(Vector3(0, 3.05, -0.26), Vector3(0, 3.05, -0.27), 0.18, 0.18, Color(1.0, 0.1, 0.05))
	mb.beam(Vector3(0, 2.8, -0.26), Vector3(0, 2.8, -0.27), 0.18, 0.18, Color(1.0, 0.7, 0.05))
	mb.beam(Vector3(0, 2.52, -0.26), Vector3(0, 2.52, -0.27), 0.18, 0.18, Color(0.1, 0.9, 0.3))
	var mesh := mb.commit()
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	mesh.surface_set_material(0, m)
	return mesh

static func _fallback_shelter() -> Mesh:
	var mb := MeshBatch.new(false, true)
	var steel := Color(0.3, 0.33, 0.36)
	for x: float in [-1.9, 1.9]:
		for z: float in [-0.7, 0.7]:
			mb.beam(Vector3(x, 0, z), Vector3(x, 0, z + 0.001), 0.08, 2.5, steel)
	mb.beam(Vector3(-2.0, 2.5, 0), Vector3(2.0, 2.5, 0), 1.7, 0.12, steel)
	mb.beam(Vector3(-1.9, 0.2, 0.7), Vector3(1.9, 0.2, 0.7), 0.04, 2.2, Color(0.6, 0.75, 0.8))
	mb.beam(Vector3(-1.5, 0.45, 0.4), Vector3(1.5, 0.45, 0.4), 0.35, 0.06, Color(0.5, 0.35, 0.2))
	var mesh := mb.commit()
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	mesh.surface_set_material(0, m)
	return mesh

static func _fallback_crossing() -> Mesh:
	var mb := MeshBatch.new(false, true)
	mb.beam(Vector3(0, 0, 0), Vector3(0, 0, 0.001), 0.25, 1.1, Color(0.85, 0.85, 0.85))
	for k in 6:
		var x0 := 0.2 + k * 1.0
		mb.beam(Vector3(x0, 0.95, 0), Vector3(x0 + 1.0, 0.95, 0), 0.08, 0.08, Color(0.85, 0.08, 0.06) if k % 2 == 0 else Color(0.95, 0.95, 0.95))
	mb.beam(Vector3(-0.3, 0, 0), Vector3(-0.3, 0, 0.001), 0.08, 2.8, Color(0.4, 0.4, 0.4))
	mb.beam(Vector3(-0.85, 2.5, 0.05), Vector3(0.25, 2.9, 0.05), 0.05, 0.18, Color(0.85, 0.08, 0.06))
	mb.beam(Vector3(-0.85, 2.9, 0.05), Vector3(0.25, 2.5, 0.05), 0.05, 0.18, Color(0.95, 0.95, 0.95))
	var mesh := mb.commit()
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	mesh.surface_set_material(0, m)
	return mesh

static func _fallback_car(kind: String) -> Mesh:
	var sp := Traffic.kind_spec(kind)
	var l: float = float(sp.len)
	var w: float = float(sp.w)
	var h: float = {"CarVan": 2.22, "Maluch": 1.33, "CarZafira": 1.64}.get(kind, 1.48)
	var mb := MeshBatch.new(false, true)
	var white := Color.WHITE
	mb.beam(Vector3(0, 0.3, -l * 0.5), Vector3(0, 0.3, l * 0.5), w, h * 0.45, white)
	var cab := l * (0.75 if kind == "CarVan" else 0.5)
	mb.beam(Vector3(0, 0.3 + h * 0.45, -cab * 0.45 + 0.1), Vector3(0, 0.3 + h * 0.45, cab * 0.55 + 0.1), w * 0.9, h * 0.5, white * 0.95)
	for x in [-w * 0.5, w * 0.5]:
		for z in [-l * 0.33, l * 0.33]:
			mb.beam(Vector3(x, 0.0, z - 0.3), Vector3(x, 0.0, z + 0.3), 0.2, 0.6, Color(0.08, 0.08, 0.08))
	return mb.commit()

# ============================================================================================ landmarks

## The landmark model a mapped mine shaft gets: the hand-made Andrzej I, II and V, else the generic headframe.
static func shaft_model(shaft_name: String) -> String:
	if not shaft_name.contains("Andrzej"):
		return "Headframe"
	match shaft_name.get_slice(" ", shaft_name.get_slice_count(" ") - 1):
		"I": return "AndrzejI"
		"II": return "AndrzejII"
		"V": return "AndrzejV"
	return "Headframe"

const SHAFT_TOWER_H := 25.0 ## m: a measured building this tall over a shaft is its tower, kept instead of a headframe
var _shaft_towers := {}

## How the mapped shafts meet the buildings over them: {hidden: {building index: true}} for shaft houses a
## headframe model replaces, {kept: {shaft position: true}} for shafts whose tall tower building stays (no
## generic headframe is put through it). A hand-made shaft model always replaces the building.
func shaft_towers() -> Dictionary:
	if not _shaft_towers.is_empty():
		return _shaft_towers
	var hidden := {}
	var kept := {}
	for pl in map.places:
		if String(pl.k) != "mineshaft":
			continue
		var sp := Vector2(pl.x, pl.y)
		var bespoke := shaft_model(String(pl.name)) != "Headframe" and has_model(shaft_model(String(pl.name)))
		var under: Array[int] = []
		var tall := false
		for bi in map.buildings_near(sp, 0.0):
			if TownMap.inside(sp, map.bld_rings[bi]):
				under.append(bi)
				tall = tall or float(map.buildings[bi][1]) >= SHAFT_TOWER_H
		if tall and not bespoke:
			kept[sp] = true
			continue
		for bi in under:
			hidden[bi] = true
	_shaft_towers = {"hidden": hidden, "kept": kept}
	return _shaft_towers

## Landmark building footprints reserved by tools/open_world/landmarks.json: [model, ring, ridge height, metadata, building].
func landmark_buildings() -> Array:
	var out: Array = []
	for bi in map.buildings.size():
		var b: Array = map.buildings[bi]
		if b.size() <= 6 or not b[6] is Dictionary or not b[6].has("lm"):
			continue
		out.append([String(b[6].lm), map.bld_rings[bi], float(b[6].get("lmh", b[1])), b[6], bi])
	return out

func build_landmarks() -> void:
	var group := _group("Landmarks")
	var brick := StandardMaterial3D.new()
	brick.vertex_color_use_as_albedo = true
	brick.roughness = 0.9
	# Named building landmarks use their actual OSM footprint for centre, orientation and scale.
	for record in landmark_buildings():
		var model_name := String(record[0])
		# Leave the baker's generic building and the established church-spire fallback in place
		# when the local landmark GLB has not been imported.
		if not models.has(model_name):
			continue
		var ring: PackedVector2Array = record[1]
		var rect := min_rect(ring)
		if rect.is_empty():
			continue
		var mesh_xf: Array = models[model_name]
		var centre: Vector2 = rect[0]
		var axis: Vector2 = rect[1]
		var long_half := float(rect[2])
		var short_half := float(rect[3])
		var long_is_z := model_name != "DworzecBrzeszcze"
		var angle := atan2(axis.x, axis.y) if long_is_z else atan2(-axis.y, axis.x)
		var sx := clampf((long_half if not long_is_z else short_half) * 2.0 / (34.0 if not long_is_z else 20.0 if model_name == "KosciolUrbana" else 16.8), 0.65, 1.5)
		var sz := clampf((short_half if not long_is_z else long_half) * 2.0 / (14.0 if not long_is_z else 42.1 if model_name == "KosciolUrbana" else 37.0), 0.65, 1.5)
		var h_model := 39.0 if model_name == "KosciolUrbana" else 23.5 if model_name == "KosciolMarcina" else 10.0
		var h_target := float(record[2])
		if model_name == "DworzecBrzeszcze" and h_target < 7.0:
			h_target = 10.0
		var sy := clampf(h_target / h_model, 0.7, 1.35)
		var inst := _add_mesh(group, mesh_xf[0], null, model_name)
		inst.transform = Transform3D(Basis(Vector3.UP, angle).scaled(Vector3(sx, sy, sz)),
			Vector3(centre.x, map.ground(centre.x, centre.y), centre.y)) * (mesh_xf[1] as Transform3D)
		# the car meets the model (scaled and turned to the footprint), not the OSM ring
		map.set_building_faces(int(record[4]), _model_faces(mesh_xf[0], inst.transform, map.ground(centre.x, centre.y)))
	for pl in map.places:
		var p := Vector2(pl.x, pl.y)
		var g := map.ground(p.x, p.y)
		match String(pl.k):
			"mineshaft":
				if shaft_towers().kept.has(Vector2(pl.x, pl.y)):
					continue # a measured shaft tower building stands there already
				var model_name := shaft_model(String(pl.name))
				var mesh_xf := _model(model_name, _fallback_headframe)
				var near := map.nearest_road(p, 200.0)
				var face := 0.0
				if not near.is_empty():
					var d: Vector2 = (near.pos as Vector2) - p
					face = atan2(-d.x, -d.y)
				var inst := _add_mesh(group, mesh_xf[0], null, String(pl.name))
				# Legacy town.glb headframe model places its shaft forward of the origin.
				var shaft := Transform3D(Basis(), Vector3(0, 0, HEADFRAME_SHAFT if model_name == "Headframe" and models.has("Headframe") else 0.0))
				inst.transform = Transform3D(Basis(Vector3.UP, face), Vector3(p.x, g, p.y)) * shaft * (mesh_xf[1] as Transform3D)
				# the shaft houses hidden under it collide as the model stands, not as their OSM rings
				var model_faces := _model_faces(mesh_xf[0], inst.transform, g)
				var first := true
				for bi in map.buildings_near(p, 0.0):
					if shaft_towers().hidden.has(bi) and TownMap.inside(p, map.bld_rings[bi]):
						map.set_building_faces(bi, model_faces if first else PackedFloat32Array())
						first = false
				if first and model_name == "Headframe": map.add_post(p, 6.0)
			"chimney":
				var h := float(pl.get("h", 45.0))
				var mb := MeshBatch.new(false, true)
				_cylinder(mb, Vector3(p.x, g - 0.5, p.y), 2.6, 1.4, h, 12, Color(0.55, 0.3, 0.24))
				_cylinder(mb, Vector3(p.x, g + h - 3.0, p.y), 1.55, 1.5, 3.0, 12, Color(0.25, 0.22, 0.2))
				_add_mesh(group, mb.commit(), brick, "Chimney")
				map.add_post(p, 2.6)
			"water_tower":
				var mb := MeshBatch.new(false, true)
				_cylinder(mb, Vector3(p.x, g - 0.5, p.y), 2.2, 2.2, 24.0, 12, Color(0.75, 0.73, 0.68))
				_cylinder(mb, Vector3(p.x, g + 22.0, p.y), 6.0, 6.5, 8.0, 16, Color(0.8, 0.78, 0.72))
				_add_mesh(group, mb.commit(), brick, "WaterTower")
				map.add_post(p, 2.4)
	# Keep the old spire fallback for unlisted churches; detailed listed churches are placed above.
	for bi in map.buildings.size():
		var b: Array = map.buildings[bi]
		if String(b[0]) != "church" or map.bld_rings[bi].size() < 4:
			continue
		if b.size() > 6 and b[6] is Dictionary and b[6].has("lm") and models.has(String(b[6].lm)):
			continue
		var ring := map.bld_rings[bi]
		var rect := min_rect(ring)
		if rect.is_empty() or float(rect[2]) < 9.0:
			continue
		var cen: Vector2 = rect[0]
		var ax: Vector2 = rect[1]
		var e1: Vector2 = cen + ax * (float(rect[2]) - 3.5)
		var e2: Vector2 = cen - ax * (float(rect[2]) - 3.5)
		var n1 := map.nearest_road(e1, 80.0)
		var n2 := map.nearest_road(e2, 80.0)
		var end := e1
		if not n2.is_empty() and (n1.is_empty() or float(n2.dist) < float(n1.dist)):
			end = e2
		var mesh_xf := _model("ChurchSpire", _fallback_spire)
		var inst := _add_mesh(group, mesh_xf[0], null if models.has("ChurchSpire") else brick, "Spire")
		var face := atan2(-(end - cen).x, -(end - cen).y)
		var scale := clampf(float(rect[3]) / 5.0, 0.6, 1.1)
		inst.transform = Transform3D(Basis(Vector3.UP, face).scaled(Vector3(scale, scale, scale)),
			Vector3(end.x, map.ground(end.x, end.y), end.y)) * (mesh_xf[1] as Transform3D)
	_build_festival(group)
	_build_billboards(group)

## A model's footprint as building faces (TownMap.set_building_faces): the convex hull, in map x, y, of its vertices
## within 2 m of the ground (eaves, spires and a headframe's sheaves overhang nothing a car hits).
func _model_faces(mesh: Mesh, xf: Transform3D, ground_y: float) -> PackedFloat32Array:
	var low := PackedVector2Array()
	var all := PackedVector2Array()
	for v in mesh.get_faces():
		var w := xf * v
		all.append(Vector2(w.x, w.z))
		if w.y < ground_y + 2.0:
			low.append(Vector2(w.x, w.z))
	var hull := Geometry2D.convex_hull(low if low.size() >= 3 else all)
	var out := PackedFloat32Array()
	if hull.size() > 1 and hull[0].is_equal_approx(hull[hull.size() - 1]):
		hull.remove_at(hull.size() - 1)
	var m := hull.size()
	if m < 3:
		return out
	var area := 0.0
	for k in m:
		area += hull[k].cross(hull[(k + 1) % m])
	for k in m:
		var a := hull[k]
		var b := hull[(k + 1) % m]
		var t := (b - a).normalized()
		var n := Vector2(t.y, -t.x) if area > 0.0 else Vector2(-t.y, t.x)
		out.append_array(PackedFloat32Array([a.x, a.y, b.x, b.y, n.x, n.y]))
	return out

func _build_festival(group: Node3D) -> void:
	var spot: Array = map.spots.get("festival", [])
	if spot.is_empty():
		return
	festival = FestivalDressing.new()
	festival.setup(map, self)
	festival_pos = festival.festival_pos
	group.add_child(festival)

## What the last warm run kept of the festival dressing's placements (main roads, busy corners, event gates), {} on a miss.
func _cached_festival() -> Dictionary:
	var hit := _cached_meshes("festival")
	if hit.is_empty() or not hit[0] is Dictionary:
		return {}
	return hit[0]

func _tint_banner(inst: MeshInstance3D, mat: Material) -> void:
	var mesh := inst.mesh
	if mesh == null:
		return
	var any := false
	for i in mesh.get_surface_count():
		var m := mesh.surface_get_material(i)
		if m and m.resource_name == "Banner":
			inst.set_surface_override_material(i, mat)
			any = true
	if not any and not models.has("FestivalStage"):
		inst.material_override = mat

static func _fallback_festival(kind: String) -> Mesh:
	var mb := MeshBatch.new(false, true)
	match kind:
		"FestivalStage":
			mb.beam(Vector3(-8, 0, 0), Vector3(8, 0, 0), 10.0, 1.5, Color.WHITE)
			for x: float in [-8.0, 8.0]:
				mb.beam(Vector3(x, 1.5, -5), Vector3(x, 1.5, -4.99), 0.4, 8.5, Color(0.2, 0.2, 0.2))
				mb.beam(Vector3(x, 1.5, 5), Vector3(x, 1.5, 5.01), 0.4, 8.5, Color(0.2, 0.2, 0.2))
			mb.beam(Vector3(-8.5, 10, 0), Vector3(8.5, 10, 0), 11.0, 0.5, Color.WHITE)
		"FestivalArch":
			for x: float in [-7.0, 7.0]:
				mb.beam(Vector3(x, 0, 0), Vector3(x, 0, 0.01), 0.8, 8.0, Color(0.25, 0.25, 0.25))
			mb.beam(Vector3(-7.4, 6.5, 0), Vector3(7.4, 6.5, 0), 0.6, 1.8, Color.WHITE)
		"Tent":
			for x: float in [-2.4, 2.4]:
				for z: float in [-2.4, 2.4]:
					mb.beam(Vector3(x, 0, z), Vector3(x, 0, z + 0.01), 0.1, 2.4, Color(0.8, 0.8, 0.8))
			mb.beam(Vector3(-2.5, 2.4, 0), Vector3(2.5, 2.4, 0), 5.0, 0.9, Color.WHITE)
		_:
			mb.beam(Vector3(0, 0, 0), Vector3(0, 0, 0.01), 0.08, 8.0, Color(0.8, 0.8, 0.8))
			mb.beam(Vector3(0.05, 4.5, 0), Vector3(1.0, 4.5, 0), 0.03, 3.3, Color.WHITE)
	return mb.commit()

## Seicento billboards along the main roads (the circuits' trackside advert atlas, when it is there).
func _build_billboards(group: Node3D) -> void:
	var atlas := load("res://models/trackside_seicento_ads_atlas.jpg") as Texture2D
	var face_mat := StandardMaterial3D.new()
	if atlas:
		face_mat.albedo_texture = atlas
	else:
		face_mat.albedo_color = Color("#ff6a1a")
	face_mat.roughness = 0.6
	var frame_mat := StandardMaterial3D.new()
	frame_mat.albedo_color = Color(0.25, 0.26, 0.28)
	frame_mat.metallic = 0.6
	var frames := MeshBatch.new()
	var faces := MeshBatch.new()
	var count := 0
	for ri in map.road_pts.size():
		if not map.road_kind[ri] in ["secondary", "tertiary", "primary"] or count > 40:
			continue
		var pts := map.road_pts[ri]
		if pts.size() < 4 or map.road_len[ri] < 250.0:
			continue
		var at := map.along(ri, map.road_len[ri] * 0.5)
		var p: Vector2 = at[0]
		var dir: Vector2 = at[1]
		var side := Vector2(-dir.y, dir.x) * (1.0 if hash2(p.x, p.y, 2.0) > 0.5 else -1.0)
		var q := p + side * (map.road_w[ri] * 0.5 + 6.0)
		if map.inside_building(q) or not map.buildings_near(q, 6.0).is_empty():
			continue
		count += 1
		var g := map.ground(q.x, q.y)
		var right := Vector3(dir.x, 0, dir.y) * 3.0
		var c3 := Vector3(q.x, g, q.y)
		for s: float in [-0.8, 0.8]:
			frames.beam(c3 + right * s, c3 + right * s + Vector3(0.01, 0, 0), 0.25, 4.2, Color.WHITE)
		var bottom := 4.0
		var top := 7.0
		var face_n := Vector3(-side.x, 0, -side.y)
		var col := int(hash2(q.x, q.y, 9.0) * 4.0)
		var u0 := col * 0.25
		faces.flat_quad(c3 - right + Vector3.UP * bottom, c3 + right + Vector3.UP * bottom, c3 + right + Vector3.UP * top,
			c3 - right + Vector3.UP * top, face_n, Color.WHITE,
			[Vector2(u0, 1.0), Vector2(u0 + 0.25, 1.0), Vector2(u0 + 0.25, 0.0), Vector2(u0, 0.0)])
		map.add_post(q, 0.4)
	if count > 0:
		_add_mesh(group, frames.commit(), frame_mat, "BillboardFrames")
		_add_mesh(group, faces.commit(), face_mat, "BillboardFaces")

static func _cylinder(mb: MeshBatch, base: Vector3, r0: float, r1: float, h: float, seg: int, col: Color) -> void:
	for k in seg:
		var a0 := TAU * k / seg
		var a1 := TAU * (k + 1) / seg
		var p0 := base + Vector3(cos(a0) * r0, 0, sin(a0) * r0)
		var p1 := base + Vector3(cos(a1) * r0, 0, sin(a1) * r0)
		var q0 := base + Vector3(cos(a0) * r1, h, sin(a0) * r1)
		var q1 := base + Vector3(cos(a1) * r1, h, sin(a1) * r1)
		var n := Vector3(cos((a0 + a1) * 0.5), (r0 - r1) / h, sin((a0 + a1) * 0.5)).normalized()
		mb.flat_quad(p0, p1, q1, q0, n, col)

static func _fallback_headframe() -> Mesh:
	var mb := MeshBatch.new(false, true)
	var red := Color(0.55, 0.18, 0.12)
	for x: float in [-4.0, 4.0]:
		for z: float in [-3.0, 3.0]:
			mb.beam(Vector3(x, 0, z), Vector3(x * 0.4, 0, z * 0.4 + 0.01), 0.6, 40.0, red)
	mb.beam(Vector3(0, 38, -3), Vector3(0, 38, 3), 6.0, 1.0, red)
	mb.beam(Vector3(-2.5, 0, -14), Vector3(-1.5, 38, -2), 0.8, 0.8, red)
	mb.beam(Vector3(2.5, 0, -14), Vector3(1.5, 38, -2), 0.8, 0.8, red)
	mb.beam(Vector3(-7, 0, -22), Vector3(7, 0, -22), 10.0, 9.0, Color(0.6, 0.32, 0.25))
	return mb.commit()

static func _fallback_spire() -> Mesh:
	var mb := MeshBatch.new(false, true)
	var brick := Color(0.6, 0.29, 0.21)
	mb.beam(Vector3(0, -0.5, -3.5), Vector3(0, -0.5, 3.5), 7.0, 38.5, brick)
	var apex := Vector3(0, 58, 0)
	var c := [Vector3(-3.5, 38, -3.5), Vector3(3.5, 38, -3.5), Vector3(3.5, 38, 3.5), Vector3(-3.5, 38, 3.5)]
	for k in 4:
		var a: Vector3 = c[k]
		var b: Vector3 = c[(k + 1) % 4]
		var n := (b - a).cross(apex - a).normalized()
		if n.dot((a + b) * 0.5) < 0.0:
			n = -n
		mb.flat_tri(a, b, apex, n, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Color(0.24, 0.45, 0.38))
	return mb.commit()

# ============================================================================================ horizon

## Fields beyond the map's edge and the Beskidy on the southern skyline, so the town doesn't end at a cliff.
func build_horizon() -> void:
	var group := _group("Horizon")
	var ex := map.extent
	var mat := _surface_material(GROUND_SHADER, "grass")
	mat.set_shader_parameter("base_color", Color(0.34, 0.48, 0.2))
	mat.set_shader_parameter("slope_rock", 0.0)
	var mb := MeshBatch.new()
	var reach := 9000.0
	var g0 := map.ground(ex.position.x, ex.position.y)
	var ring_in := [ex.position, Vector2(ex.end.x, ex.position.y), ex.end, Vector2(ex.position.x, ex.end.y)]
	var ring_out := [ex.position + Vector2(-reach, -reach), Vector2(ex.end.x + reach, ex.position.y - reach),
		ex.end + Vector2(reach, reach), Vector2(ex.position.x - reach, ex.end.y + reach)]
	for k in 4:
		var a: Vector2 = ring_in[k]
		var b: Vector2 = ring_in[(k + 1) % 4]
		var c: Vector2 = ring_out[(k + 1) % 4]
		var d: Vector2 = ring_out[k]
		var ha := map.ground(a.x, a.y) - 0.4
		var hb := map.ground(b.x, b.y) - 0.4
		mb.flat_quad(Vector3(a.x, ha, a.y), Vector3(b.x, hb, b.y), Vector3(c.x, g0 - 6.0, c.y), Vector3(d.x, g0 - 6.0, d.y),
			Vector3.UP, Color.WHITE)
	_add_mesh(group, mb.commit(), mat, "Fields", false)
	# the Beskid ridge 25-40 km south, a hazy blue silhouette (Bielsko-Biała's Szyndzielnia, Skrzyczne)
	var ridge := MeshBatch.new(false, true)
	var noise := FastNoiseLite.new()
	noise.frequency = 0.00012
	noise.fractal_octaves = 4
	var prev_top := Vector3.ZERO
	var prev_bot := Vector3.ZERO
	var haze := Color(0.47, 0.56, 0.68)
	for k in 121:
		var a := deg_to_rad(-75.0 + k * 1.25) # bearing from south
		var dist := 30000.0 + noise.get_noise_1d(k * 37.0) * 5000.0
		var x := sin(a) * dist
		var y := cos(a) * dist
		var height := 700.0 + 450.0 * (0.5 + 0.5 * noise.get_noise_2d(x, y)) * (1.0 - absf(a) / deg_to_rad(90.0))
		var top := Vector3(x, g0 + height, y)
		var bot := Vector3(x, g0 - 50.0, y)
		if k > 0:
			ridge.flat_quad(prev_bot, bot, top, prev_top, Vector3(-x, 0, -y).normalized(), haze)
		prev_top = top
		prev_bot = bot
	var rmat := StandardMaterial3D.new()
	rmat.vertex_color_use_as_albedo = true
	rmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	rmat.disable_fog = false
	_add_mesh(group, ridge.commit(), rmat, "Beskidy", false)

# ============================================================================================ beacons

## A glowing column and ground ring at each event spot (Forza-style), coloured by kind.
func add_beacon(name: String, p: Vector2, color: Color, label_text: String) -> Node3D:
	var node := Node3D.new()
	node.name = "Beacon_" + name
	var g := map.road_at(p.x, p.y, -INF, 2.0)
	var y: float = float(g.height) if not g.is_empty() else map.ground(p.x, p.y)
	node.position = Vector3(p.x, y, p.y)
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glow.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	glow.cull_mode = BaseMaterial3D.CULL_DISABLED
	glow.albedo_color = Color(color.r, color.g, color.b, 0.4)
	glow.disable_fog = true
	# the column melts away when the camera is close (or inside it), and shows from afar
	glow.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	glow.distance_fade_min_distance = 12.0
	glow.distance_fade_max_distance = 90.0
	var col := CylinderMesh.new()
	col.top_radius = 2.6
	col.bottom_radius = 3.0
	col.height = 160.0
	col.cap_top = false
	col.cap_bottom = false
	col.radial_segments = 24
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 0.0))
	grad.set_color(1, Color(1, 1, 1, 1.0))
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(0, 1)
	glow.albedo_texture = gt
	var col_inst := MeshInstance3D.new()
	col_inst.mesh = col
	col_inst.material_override = glow
	col_inst.position = Vector3(0, 80.0, 0)
	col_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.add_child(col_inst)
	# the start ring: a flat band painted on the ground (each vertex at the road or ground height under it), not a
	# floating torus; plain alpha blend, so it never runs past its colour into the night glow as a neon hoop
	var ring_mat := StandardMaterial3D.new()
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	ring_mat.albedo_color = Color(color.r * 0.8, color.g * 0.8, color.b * 0.8, 0.7)
	ring_mat.render_priority = 1
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs := 64
	var ring_pts := []
	for i in segs + 1:
		var a := TAU * float(i) / segs
		var pair := []
		for r: float in [5.4, 6.0]:
			var q := p + Vector2(cos(a), sin(a)) * r
			var rg := map.road_at(q.x, q.y, -INF, 2.0)
			var h: float = float(rg.height) if not rg.is_empty() else map.ground(q.x, q.y)
			pair.append(Vector3(q.x - p.x, h - y + 0.07, q.y - p.y))
		ring_pts.append(pair)
	for i in segs:
		var a0: Array = ring_pts[i]
		var a1: Array = ring_pts[i + 1]
		for v in [a0[0], a0[1], a1[1], a0[0], a1[1], a1[0]]:
			st.add_vertex(v)
	var ring_inst := MeshInstance3D.new()
	ring_inst.mesh = st.commit()
	ring_inst.material_override = ring_mat
	ring_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring_inst.visibility_range_end = 300.0
	node.add_child(ring_inst)
	var label := Label3D.new()
	label.name = "Label"
	label.text = label_text
	label.font_size = 72
	label.pixel_size = 0.020
	label.outline_size = 14
	label.modulate = Color.WHITE
	label.outline_modulate = color.darkened(0.6)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = false
	label.fixed_size = false
	var near_hub := festival_pos != Vector3.ZERO and Vector2(p.x - festival_pos.x, p.y - festival_pos.z).length() < 40.0
	label.position = Vector3(0, 20.5 if near_hub else 11.5, 0)
	label.visibility_range_end = 420.0
	label.layers = CarReflections.OVERLAY_LAYER # seen, never mirrored in the car parked under it
	label.set_meta("base_color", label.modulate)
	label.set_meta("base_outline", label.outline_modulate)
	label.set_meta("is_cp", name == "live_cp")
	node.add_child(label)
	node.set_meta("label_ref", label)
	root.add_child(node)
	beacon_nodes[name] = node
	return node
