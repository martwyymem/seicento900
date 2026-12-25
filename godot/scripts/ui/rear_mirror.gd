class_name RearMirror
extends Control
## Gran Turismo style rear-view mirror: a small SubViewport sharing the main World3D, with a camera on the
## player's roof looking backwards, shown top-centre through a rounded, flipped, bezelled TextureRect.

const SIZE_PX := Vector2i(512, 128)
const ROOF := Vector3(0.0, 1.25, 2.9) ## in the car's frame (front is -Z): just past the tail, so the view behind
## is clear of the cabin and roll cage, as in Gran Turismo

var _vp: SubViewport
var _cam: Camera3D
var _rect: TextureRect
var _target: Callable ## -> Node3D of the player's car, or null when no mirror should show
var _quality := 2
var _frame_accum := 0
var _env_sync_accum := 0
var _last_screen := Vector2.ZERO
var _src_env: Environment
var _mirror_env: Environment

## Where the mirror on screen ends (global canvas y, px; 0 while none shows): the HUDs lay their top centre out
## below it (RaceHud._layout, OpenWorldHud._layout) so the chain, the pace notes and the drift meter stay clear.
static var screen_bottom := 0.0

func setup(world: World3D, target: Callable) -> void:
	_target = target
	_vp = SubViewport.new()
	_vp.size = SIZE_PX
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.positional_shadow_atlas_size = 0
	_vp.mesh_lod_threshold = 6.0
	_vp.anisotropic_filtering_level = Viewport.ANISOTROPY_DISABLED
	_vp.world_3d = world
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_vp.handle_input_locally = false
	add_child(_vp)
	_cam = Camera3D.new()
	_cam.fov = 62.0
	_cam.near = 0.5
	_cam.far = 350.0
	if _mirror_env:
		_cam.environment = _mirror_env
	_vp.add_child(_cam)
	set_quality(_quality)
	_rect = TextureRect.new()
	_rect.texture = _vp.get_texture()
	_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/rear_mirror.gdshader")
	_rect.material = mat
	add_child(_rect)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_priority = 1000
	visible = false
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func set_quality(level: int) -> void:
	_quality = clampi(level, 0, 3)
	if is_instance_valid(_vp):
		_vp.size = Vector2i(256, 64) if _quality == 0 else (Vector2i(384, 96) if _quality == 1 else SIZE_PX)
	if is_instance_valid(_cam):
		_cam.far = 220.0 if _quality == 0 else (280.0 if _quality == 1 else 350.0)

func set_source_environment(src: Environment) -> void:
	_src_env = src
	if not is_instance_valid(_src_env):
		_src_env = null
		_mirror_env = null
		if is_instance_valid(_cam):
			_cam.environment = null
		return
	if _mirror_env == null:
		_mirror_env = Environment.new()
		_mirror_env.ssao_enabled = false
		_mirror_env.ssil_enabled = false
		_mirror_env.ssr_enabled = false
		_mirror_env.glow_enabled = false
		_mirror_env.volumetric_fog_enabled = false
		_mirror_env.sdfgi_enabled = false
	_sync_mirror_env(true)
	if is_instance_valid(_cam):
		_cam.environment = _mirror_env

func _sync_mirror_env(full: bool) -> void:
	if _mirror_env == null or not is_instance_valid(_src_env):
		return
	if full:
		_mirror_env.background_mode = _src_env.background_mode
		_mirror_env.sky = _src_env.sky
		_mirror_env.ambient_light_source = _src_env.ambient_light_source
		_mirror_env.reflected_light_source = _src_env.reflected_light_source
		_mirror_env.tonemap_mode = _src_env.tonemap_mode
		_mirror_env.tonemap_white = _src_env.tonemap_white
		_mirror_env.fog_mode = _src_env.fog_mode
	_mirror_env.ambient_light_color = _src_env.ambient_light_color
	_mirror_env.ambient_light_energy = _src_env.ambient_light_energy
	_mirror_env.ambient_light_sky_contribution = _src_env.ambient_light_sky_contribution
	_mirror_env.tonemap_exposure = _src_env.tonemap_exposure
	_mirror_env.fog_enabled = _src_env.fog_enabled
	_mirror_env.fog_light_color = _src_env.fog_light_color
	_mirror_env.fog_light_energy = _src_env.fog_light_energy
	_mirror_env.fog_sun_scatter = _src_env.fog_sun_scatter
	_mirror_env.fog_density = _src_env.fog_density
	_mirror_env.fog_aerial_perspective = _src_env.fog_aerial_perspective
	_mirror_env.fog_sky_affect = _src_env.fog_sky_affect

func _process(_delta: float) -> void:
	if _vp == null:
		return
	var car: Node3D = null
	var show_it := false
	if GfxFx.rear_mirror and _target.is_valid():
		car = _target.call()
		show_it = is_instance_valid(car) and car.is_inside_tree()
	var just_shown := false
	if show_it != visible:
		visible = show_it
		if show_it:
			just_shown = true
			_frame_accum = 0
			_env_sync_accum = 0
		else:
			_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
			screen_bottom = 0.0
			_last_screen = Vector2.ZERO
	if not show_it:
		return
	var screen := get_viewport_rect().size
	if just_shown or screen != _last_screen:
		_last_screen = screen
		var w := clampf(screen.x * 0.34, 240.0, 560.0)
		var h := w * float(SIZE_PX.y) / float(SIZE_PX.x)
		_rect.size = Vector2(w, h)
		_rect.position = Vector2((screen.x - w) * 0.5, 10.0)
		screen_bottom = _rect.get_global_rect().end.y
		(_rect.material as ShaderMaterial).set_shader_parameter("aspect", Vector2(w / h, 1.0))
	var cadence := 3 if _quality == 0 else 2
	var should_update := just_shown or (_frame_accum % cadence) == 0
	_frame_accum += 1
	if should_update:
		_cam.global_transform = car.global_transform * Transform3D(Basis(Vector3.UP, PI), ROOF)
		if not is_instance_valid(_src_env):
			var w3d := _vp.find_world_3d()
			if w3d and is_instance_valid(w3d.environment):
				set_source_environment(w3d.environment)
		if is_instance_valid(_src_env) and (just_shown or (_env_sync_accum & 3) == 0):
			_sync_mirror_env(just_shown)
		_env_sync_accum += 1
		_vp.render_target_update_mode = SubViewport.UPDATE_ONCE

func _exit_tree() -> void:
	if visible:
		screen_bottom = 0.0
	if is_instance_valid(_cam):
		_cam.environment = null
	_mirror_env = null
	_src_env = null
