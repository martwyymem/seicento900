class_name SpeedBlur
extends CanvasLayer
## Fake motion blur: a full-screen radial blur beneath the HUD, strength from GfxFx.blur (rises above ~80 km/h).

var _rect: ColorRect
var _mat: ShaderMaterial
var _last_strength := -1.0

func _ready() -> void:
	layer = -1
	_mat = ShaderMaterial.new()
	_mat.shader = load("res://shaders/speed_blur.gdshader")
	_rect = ColorRect.new()
	_rect.material = _mat
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.visible = false
	add_child(_rect)

func _process(_delta: float) -> void:
	if _rect == null:
		return
	var on := GfxFx.speed_blur and GfxFx.blur > 0.01
	var became_visible := on and not _rect.visible
	if _rect.visible != on:
		_rect.visible = on
	if on and (became_visible or absf(GfxFx.blur - _last_strength) > 0.005):
		_last_strength = GfxFx.blur
		_mat.set_shader_parameter("strength", _last_strength)
