## Small shared pool for race particle effects. Presets follow the compact, soft-edged emitters in
## WRC 3DS (roughly 20-60 particles, short bursts for grit and longer, slower smoke/dust trails).
class_name FxParticles
extends RefCounted

const SHADER := preload("res://shaders/fx_particle.gdshader")
const MAX_BURST_SYSTEMS_PER_PRESET := 4
const QUALITY_SCALE := [0.35, 0.6, 0.82, 1.0]
const PRESETS := {
	"kickup_grass": {"amount": 36, "life": 1.0, "color": Color(0.40, 0.38, 0.26, 0.35), "speed": Vector2(1.5, 3.8), "up": 0.25, "gravity": 6.0, "drag": 1.4, "scale": Vector2(0.14, 0.26), "grow": 1.8, "spread": 30.0, "inherit": 0.25},
	"kickup_gravel": {"amount": 32, "life": 1.15, "color": Color(0.78, 0.72, 0.63, 0.72), "speed": Vector2(5.0, 11.0), "up": 0.38, "gravity": 10.0, "drag": 2.4, "scale": Vector2(0.045, 0.09), "grow": 1.0, "spread": 25.0, "inherit": 0.25},
	"kickup_dirt": {"amount": 54, "life": 1.6, "color": Color(0.67, 0.57, 0.43, 0.28), "speed": Vector2(0.8, 2.4), "up": 0.12, "gravity": 1.0, "drag": 1.8, "scale": Vector2(0.18, 0.32), "grow": 3.0, "spread": 24.0, "inherit": 0.22},
	# a gravel road: a pale cloud that lifts off the road and hangs behind the car, in puffs that grow to 3-4 m quads
	# (the dirt road's half-metre ones at 28 % hardly show from the chase camera), and the small stones the tyres flick
	# up (too small to soften into the ground: "soft")
	"kickup_gravel_dust": {"amount": 150, "life": 3.0, "color": Color(0.96, 0.92, 0.84, 0.8), "speed": Vector2(1.4, 3.4), "up": 0.6, "gravity": -0.15, "drag": 1.1, "scale": Vector2(0.8, 1.2), "grow": 3.5, "spread": 36.0, "inherit": 0.2},
	"kickup_grit": {"amount": 24, "life": 0.8, "color": Color(0.62, 0.58, 0.5, 0.9), "speed": Vector2(3.0, 7.0), "up": 0.3, "gravity": 11.0, "drag": 1.8, "scale": Vector2(0.04, 0.075), "grow": 1.0, "spread": 22.0, "inherit": 0.3, "soft": 0.06},
	"kickup_snow": {"amount": 30, "life": 1.0, "color": Color(0.92, 0.95, 1.0, 0.72), "speed": Vector2(0.25, 0.7), "up": 0.35, "gravity": 0.3, "drag": 0.6, "scale": Vector2(0.12, 0.2), "grow": 1.5, "spread": 20.0, "inherit": 0.2},
	"sparks": {"amount": 22, "life": 0.45, "color": Color(1.0, 0.58, 0.18, 0.95), "speed": Vector2(5.0, 12.0), "up": 0.18, "gravity": 18.0, "drag": 0.4, "scale": Vector2(0.025, 0.055), "grow": 0.35, "spread": 55.0, "emission": true},
	# a smashed window or lamp: bright little shards that fly out, glint and drop (emissive so they glint in shade)
	"glass": {"amount": 40, "life": 0.9, "color": Color(0.78, 0.88, 0.92, 0.9), "speed": Vector2(2.0, 6.5), "up": 0.5, "gravity": 14.0, "drag": 0.5, "scale": Vector2(0.012, 0.03), "grow": 0.8, "spread": 75.0, "soft": 0.05, "emission": true, "box": Vector3(0.3, 0.12, 0.3)},
	"debris": {"amount": 18, "life": 0.85, "color": Color(0.56, 0.49, 0.39, 0.9), "speed": Vector2(3.0, 9.0), "up": 0.55, "gravity": 13.0, "drag": 0.7, "scale": Vector2(0.04, 0.11), "grow": 0.55, "spread": 65.0},
	# tyre smoke (a drift, wheelspin, a lock-up): thick billows off both rear tyres that swell to 4-6 m, rise slowly,
	# hang about for seconds and drift off downwind ("wind": m/s2 sideways in the world; "box": the emission half
	# extents, the rear track; "reach": the culling box, as the cloud is left far behind a car at speed)
	"smoke": {"amount": 150, "life": 3.6, "color": Color(0.9, 0.91, 0.93, 0.5), "speed": Vector2(0.8, 2.4), "up": 0.45, "gravity": -0.4, "drag": 1.0, "scale": Vector2(0.9, 1.4), "grow": 4.4, "spread": 50.0, "inherit": 0.3,
		"wind": Vector3(1.1, 0.0, 0.65), "box": Vector3(0.72, 0.05, 0.22), "reach": 70.0, "fast_in": true,
		"offset": Vector3(0.0, 0.14, 0.0), "soft": 0.3, "cam_fade": 1.6},
	"splash": {"amount": 30, "life": 0.7, "color": Color(0.72, 0.84, 0.91, 0.5), "speed": Vector2(2.0, 5.5), "up": 0.7, "gravity": 8.0, "drag": 2.0, "scale": Vector2(0.08, 0.16), "grow": 1.4, "spread": 38.0, "inherit": 0.25},
	"spray": {"amount": 36, "life": 0.9, "color": Color(0.82, 0.88, 0.93, 0.32), "speed": Vector2(2.0, 5.0), "up": 0.38, "gravity": 1.5, "drag": 1.6, "scale": Vector2(0.12, 0.25), "grow": 2.0, "spread": 24.0, "inherit": 0.3},
	"exhaust": {"amount": 12, "life": 1.0, "color": Color(0.7, 0.72, 0.74, 0.19), "speed": Vector2(0.2, 0.7), "up": 0.08, "gravity": -0.4, "drag": 0.6, "scale": Vector2(0.07, 0.13), "grow": 1.4, "spread": 10.0},
	"backfire": {"amount": 8, "life": 0.2, "color": Color(1.0, 0.34, 0.07, 0.95), "speed": Vector2(1.0, 3.0), "up": 0.05, "gravity": -1.0, "drag": 0.2, "scale": Vector2(0.06, 0.12), "grow": 0.3, "spread": 14.0, "emission": true},
	"leaves": {"amount": 22, "life": 4.0, "color": Color(0.72, 0.48, 0.2, 0.72), "speed": Vector2(0.25, 1.1), "up": 0.0, "gravity": 0.25, "drag": 0.15, "scale": Vector2(0.09, 0.16), "grow": 0.9, "spread": 180.0},
	"dust_motes": {"amount": 16, "life": 3.5, "color": Color(1.0, 0.82, 0.5, 0.22), "speed": Vector2(0.05, 0.35), "up": 0.0, "gravity": -0.03, "drag": 0.05, "scale": Vector2(0.025, 0.06), "grow": 1.0, "spread": 180.0},
	"fog_wisp": {"amount": 12, "life": 5.0, "color": Color(0.8, 0.86, 0.9, 0.15), "speed": Vector2(0.08, 0.35), "up": 0.06, "gravity": -0.04, "drag": 0.08, "scale": Vector2(0.5, 0.9), "grow": 1.8, "spread": 180.0}
}

const PUFF_NOISE_SIZE := 128

static var _materials: Dictionary = {}
static var _meshes: Dictionary = {}
static var _pools: Dictionary = {}
static var _noise_tex: ImageTexture = null
static var _current_ambient := Vector3(0.52, 0.56, 0.62)
static var _current_sun := Vector3(1.0, 0.95, 0.88)
static var _current_sun_dir := Vector3(0.42, 0.78, 0.46)

## Update sun and ambient lighting tint across all shared particle materials
static func set_environment_lighting(ambient: Color, sun: Color, sun_dir: Vector3) -> void:
	_current_ambient = Vector3(ambient.r, ambient.g, ambient.b)
	_current_sun = Vector3(sun.r, sun.g, sun.b)
	_current_sun_dir = sun_dir.normalized()
	for key in _meshes:
		var q = _meshes[key]
		if is_instance_valid(q) and q is QuadMesh and q.material is ShaderMaterial:
			var sm: ShaderMaterial = q.material
			sm.set_shader_parameter("ambient_color", _current_ambient)
			sm.set_shader_parameter("sun_color", _current_sun)
			sm.set_shader_parameter("sun_direction", _current_sun_dir)

## Add a continuous, preset-configured emitter beneath parent. Set amount_ratio/emitting from gameplay.
static func attach(parent: Node3D, preset: String, quality: int = 2, density: float = 1.0) -> GPUParticles3D:
	if not is_instance_valid(parent) or not PRESETS.has(preset):
		return null
	var p := _new_system(preset, quality, density)
	p.name = "Fx_" + preset
	parent.add_child(p)
	return p

## Reuse one of at most four systems per preset for short bursts. Returns null when the pool is busy/full.
static func burst(parent: Node3D, preset: String, world_position: Vector3, count: int = -1, quality: int = 2) -> GPUParticles3D:
	if not is_instance_valid(parent) or not PRESETS.has(preset):
		return null
	var pool: Array = _pools.get(preset, [])
	pool = pool.filter(func(candidate): return is_instance_valid(candidate))
	var p: GPUParticles3D
	for candidate in pool:
		if is_instance_valid(candidate) and not candidate.emitting:
			p = candidate
			break
	if p == null:
		if pool.size() >= MAX_BURST_SYSTEMS_PER_PRESET:
			return null
		p = _new_system(preset, quality, 1.0)
		p.one_shot = true
		p.finished.connect(func(): p.emitting = false)
		pool.append(p)
		_pools[preset] = pool
		parent.add_child(p)
	elif p.get_parent() != parent:
		p.reparent(parent)
	p.global_position = world_position
	var cap := maxi(1, int(PRESETS[preset].amount * QUALITY_SCALE[clampi(quality, 0, 3)]))
	p.amount = clampi(count, 1, cap) if count > 0 else cap
	p.restart()
	return p

static func _new_system(preset: String, quality: int, density: float) -> GPUParticles3D:
	if not _materials.has(preset):
		_build_resources()
	var spec: Dictionary = PRESETS[preset]
	var p := GPUParticles3D.new()
	p.amount = maxi(1, int(spec.amount * QUALITY_SCALE[clampi(quality, 0, 3)] * clampf(density, 0.0, 1.5)))
	p.lifetime = spec.life
	p.randomness = 0.35
	p.local_coords = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var reach := float(spec.get("reach", 18.0))
	p.visibility_aabb = AABB(Vector3(-reach, -5, -reach), Vector3(reach * 2.0, 18.0 + reach * 0.3, reach * 2.0))
	p.process_material = _materials[preset]
	p.draw_pass_1 = _meshes[preset]
	p.emitting = false
	return p

static func _puff_noise_texture() -> ImageTexture:
	if _noise_tex != null:
		return _noise_tex
	var n := PUFF_NOISE_SIZE
	var freqs := [8, 16, 32]
	var grids: Array[PackedFloat32Array] = []
	var idx0_tbl: Array[PackedInt32Array] = []
	var idx1_tbl: Array[PackedInt32Array] = []
	var w_tbl: Array[PackedFloat32Array] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 42197
	for o in freqs.size():
		var p: int = freqs[o]
		var g := PackedFloat32Array()
		g.resize(p * p)
		for k in p * p:
			g[k] = rng.randf()
		grids.append(g)
		var i0 := PackedInt32Array()
		var i1 := PackedInt32Array()
		var w := PackedFloat32Array()
		i0.resize(n)
		i1.resize(n)
		w.resize(n)
		var scale := float(p) / float(n)
		for c in n:
			var f := float(c) * scale
			var ci := int(floorf(f))
			var t := f - float(ci)
			i0[c] = ci % p
			i1[c] = (ci + 1) % p
			w[c] = t * t * (3.0 - 2.0 * t)
		idx0_tbl.append(i0)
		idx1_tbl.append(i1)
		w_tbl.append(w)
	var bytes := PackedByteArray()
	bytes.resize(n * n)
	var g0 := grids[0]
	var g1 := grids[1]
	var g2 := grids[2]
	var i0_0 := idx0_tbl[0]
	var i1_0 := idx1_tbl[0]
	var w_0 := w_tbl[0]
	var i0_1 := idx0_tbl[1]
	var i1_1 := idx1_tbl[1]
	var w_1 := w_tbl[1]
	var i0_2 := idx0_tbl[2]
	var i1_2 := idx1_tbl[2]
	var w_2 := w_tbl[2]
	for y in n:
		var row_off := y * n
		var y0_0 := i0_0[y] * 8
		var y1_0 := i1_0[y] * 8
		var wy_0 := w_0[y]
		var y0_1 := i0_1[y] * 16
		var y1_1 := i1_1[y] * 16
		var wy_1 := w_1[y]
		var y0_2 := i0_2[y] * 32
		var y1_2 := i1_2[y] * 32
		var wy_2 := w_2[y]
		for x in n:
			var x0 := i0_0[x]
			var x1 := i1_0[x]
			var wx := w_0[x]
			var v := 0.55 * lerpf(lerpf(g0[y0_0 + x0], g0[y0_0 + x1], wx), lerpf(g0[y1_0 + x0], g0[y1_0 + x1], wx), wy_0)
			x0 = i0_1[x]
			x1 = i1_1[x]
			wx = w_1[x]
			v += 0.275 * lerpf(lerpf(g1[y0_1 + x0], g1[y0_1 + x1], wx), lerpf(g1[y1_1 + x0], g1[y1_1 + x1], wx), wy_1)
			x0 = i0_2[x]
			x1 = i1_2[x]
			wx = w_2[x]
			v += 0.1375 * lerpf(lerpf(g2[y0_2 + x0], g2[y0_2 + x1], wx), lerpf(g2[y1_2 + x0], g2[y1_2 + x1], wx), wy_2)
			bytes[row_off + x] = clampi(int(roundf(v * 255.0)), 0, 255)
	var img := Image.create_from_data(n, n, false, Image.FORMAT_R8, bytes)
	_noise_tex = ImageTexture.create_from_image(img)
	return _noise_tex

static func _build_resources() -> void:
	var noise_tex := _puff_noise_texture()
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.08, 0.35, 0.7, 1.0])
	gradient.colors = PackedColorArray([
		Color(1, 1, 1, 0.0),
		Color(1, 1, 1, 1.0),
		Color(1, 1, 1, 0.8),
		Color(1, 1, 1, 0.35),
		Color(1, 1, 1, 0.0)
	])
	var ramp := GradientTexture1D.new()
	ramp.gradient = gradient
	# a puff that is there at once (tyre smoke: the chase camera is only a few metres behind the wheels, so a slow
	# fade-in had the puffs behind the camera before they showed)
	var fast := Gradient.new()
	fast.offsets = PackedFloat32Array([0.0, 0.015, 0.3, 0.72, 1.0])
	fast.colors = gradient.colors
	var fast_ramp := GradientTexture1D.new()
	fast_ramp.gradient = fast
	for key in PRESETS:
		var spec: Dictionary = PRESETS[key]
		var pm := ParticleProcessMaterial.new()
		pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		pm.emission_box_extents = spec.get("box", Vector3(0.58, 0.015, 0.12))
		pm.emission_shape_offset = spec.get("offset", Vector3.ZERO) # (tyre smoke starts at the wheels' height, not half in the road)
		pm.direction = Vector3(0.0, float(spec.up), 1.0).normalized()
		pm.spread = spec.spread
		pm.initial_velocity_min = spec.speed.x
		pm.initial_velocity_max = spec.speed.y
		pm.gravity = Vector3(0.0, -float(spec.gravity), 0.0) + spec.get("wind", Vector3.ZERO)
		pm.damping_min = float(spec.drag) * 0.7
		pm.damping_max = float(spec.drag)
		pm.inherit_velocity_ratio = float(spec.get("inherit", 0.0))
		pm.angle_min = -180.0
		pm.angle_max = 180.0
		pm.angular_velocity_min = -100.0 if key == "leaves" else -40.0
		pm.angular_velocity_max = 100.0 if key == "leaves" else 40.0
		pm.scale_min = spec.scale.x
		pm.scale_max = spec.scale.y
		var curve := Curve.new()
		curve.max_value = maxf(1.0, float(spec.grow))
		curve.add_point(Vector2(0.0, 0.6 if spec.get("fast_in", false) else 0.2))
		curve.add_point(Vector2(0.18, 0.8))
		curve.add_point(Vector2(0.5, 1.8))
		curve.add_point(Vector2(1.0, float(spec.grow)))
		var curve_tex := CurveTexture.new()
		curve_tex.curve = curve
		pm.scale_curve = curve_tex
		pm.color = spec.color
		pm.color_ramp = fast_ramp if spec.get("fast_in", false) else ramp
		var material := ShaderMaterial.new()
		material.shader = SHADER
		material.set_shader_parameter("soft_distance", float(spec.get("soft", 0.55))) # metres a particle fades out over into what is behind it
		material.set_shader_parameter("camera_fade_distance", float(spec.get("cam_fade", 3.0)))
		material.set_shader_parameter("camera_fade_min", 0.85)
		material.set_shader_parameter("emissive", bool(spec.get("emission", false)))
		material.set_shader_parameter("leaf_shape", key == "leaves")
		material.set_shader_parameter("ambient_color", _current_ambient)
		material.set_shader_parameter("sun_color", _current_sun)
		material.set_shader_parameter("sun_direction", _current_sun_dir)
		material.set_shader_parameter("puff_noise", noise_tex)
		material.set_shader_parameter("use_puff_noise", true)
		var quad := QuadMesh.new()
		quad.size = Vector2(1.0, 1.0)
		quad.material = material
		_materials[key] = pm
		_meshes[key] = quad

static func clear_pools() -> void:
	_pools.clear()
	_materials.clear()
	_meshes.clear()
	_noise_tex = null
