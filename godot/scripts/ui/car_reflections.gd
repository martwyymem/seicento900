## A reflection probe that follows the player's car, so glossy paint, glass and chrome mirror the street round it
## (houses, lit windows, lamps, other cars, the grandstands) instead of only the sky. It re-renders (Godot's
## UPDATE_ONCE: a cube face a frame) when the car has moved RESNAP metres or MAX_AGE seconds have passed (the light
## changes with the hour). The followed car is moved to its own render layer so the probe, which sits inside it,
## does not see it. Used by the open world and the races on the presets that afford it (GraphicsPresets
## car_reflections).
class_name CarReflections
extends ReflectionProbe

const CAR_LAYER := 1 << 19 ## render layer 20: the followed car, left out of its own reflections
## render layer 19: overlays the cameras show but no paint or glass should mirror (beacon titles hanging over a stage
## spot: from the probe inside a car parked under one they filled the windscreen and rear glass with mirrored lettering)
const OVERLAY_LAYER := 1 << 18
const RESNAP := 12.0 ## m the car moves before the reflections are drawn again
const MIN_INTERVAL := 0.35 ## s minimum between distance-triggered redraws (refresh() bypasses this)
const MAX_AGE := 5.0 ## s between redraws when the car stands still (the hour, lamps switching on)

var target: Node3D
var _last := Vector3.INF
var _age := 0.0
var _nudge := 0.01
var _last_child_count := -1
var _dirty_layers := false

func _init() -> void:
	name = "CarReflections"
	update_mode = UPDATE_ONCE
	size = Vector3(180.0, 80.0, 180.0)
	max_distance = 140.0
	ambient_mode = AMBIENT_DISABLED # the fill stays the sky's
	enable_shadows = false
	box_projection = false
	interior = false
	intensity = 1.0
	blend_distance = 25.0
	mesh_lod_threshold = 2.0
	cull_mask = 0xFFFFF & ~CAR_LAYER & ~OVERLAY_LAYER

## Follows car (null stops). The car before it goes back to the ordinary render layer.
func follow(car: Node3D) -> void:
	if car == target:
		return
	if is_instance_valid(target):
		_set_layers(target, 1)
	target = car
	_last = Vector3.INF
	_last_child_count = -1
	_dirty_layers = false
	if car:
		_set_layers(car, CAR_LAYER)
		_last_child_count = car.get_child_count()

## Marks the probe stale so its next frame redraws the cubemap (e.g. when weather or time of day changes).
func refresh() -> void:
	_age = MAX_AGE
	_dirty_layers = true

func _process(delta: float) -> void:
	if not is_instance_valid(target) or not visible:
		return
	_age += delta
	var p := target.global_position + Vector3.UP * 1.2
	var first_snap := _last == Vector3.INF
	var moved_enough := _age >= MIN_INTERVAL and p.distance_to(_last) >= RESNAP
	if not first_snap and not moved_enough and _age < MAX_AGE:
		return
	# a move is what marks an UPDATE_ONCE probe for a redraw; standing still, a centimetre's nudge does it
	if not first_snap and p.distance_to(_last) < 0.005:
		_nudge = -_nudge
		p.x += _nudge
	var child_count := target.get_child_count()
	if _dirty_layers or child_count != _last_child_count:
		_set_layers(target, CAR_LAYER) # parts fitted since (mods, a new body) join the hidden layer too
		_last_child_count = child_count
		_dirty_layers = false
	global_position = p
	_last = p
	_age = 0.0

static func _set_layers(node: Node, layers: int) -> void:
	if node is VisualInstance3D and not node is Light3D and not node is ReflectionProbe and not node is Decal:
		(node as VisualInstance3D).layers = layers
	for c in node.get_children():
		_set_layers(c, layers)
