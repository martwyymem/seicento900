## Accumulates triangles into packed arrays and commits them as one ArrayMesh surface: much faster than
## SurfaceTool for the tens of thousands of quads the open world's terrain, streets and buildings need.
class_name MeshBatch
extends RefCounted

var verts := PackedVector3Array()
var normals := PackedVector3Array()
var uvs := PackedVector2Array()
var uv2s := PackedVector2Array()
var colors := PackedColorArray()
var indices := PackedInt32Array()
var use_uv2 := false
var use_color := false

## On a thread set_keep_arrays(true) was called on, commit() keeps each surface's arrays on the mesh, meta KEEP_META, so
## the open world's mesh cache can store them without reading the mesh back from the GPU (TownBuilder sets and clears it).
const KEEP_META := &"surface_arrays"
static var _keep_lock := Mutex.new()
static var _keep_threads := {} ## thread caller id -> true

static func set_keep_arrays(on: bool) -> void:
	_keep_lock.lock()
	if on:
		_keep_threads[OS.get_thread_caller_id()] = true
	else:
		_keep_threads.erase(OS.get_thread_caller_id())
	_keep_lock.unlock()

static func keeps_arrays(any_thread := false) -> bool:
	_keep_lock.lock()
	var on := not _keep_threads.is_empty() if any_thread else _keep_threads.has(OS.get_thread_caller_id())
	_keep_lock.unlock()
	return on

func _init(with_uv2 := false, with_color := false) -> void:
	use_uv2 = with_uv2
	use_color = with_color

## How many vertices and indices there are now, for rollback().
func mark() -> Vector2i:
	return Vector2i(verts.size(), indices.size())

## Drop everything added since mark() (a builder that gave up half way).
func rollback(m: Vector2i) -> void:
	verts.resize(m.x)
	normals.resize(m.x)
	uvs.resize(m.x)
	if use_uv2:
		uv2s.resize(m.x)
	if use_color:
		colors.resize(m.x)
	indices.resize(m.y)

func is_empty() -> bool:
	return indices.is_empty()

func vertex(p: Vector3, n: Vector3, uv := Vector2.ZERO, uv2 := Vector2.ZERO, c := Color.WHITE) -> int:
	verts.append(p)
	normals.append(n)
	uvs.append(uv)
	if use_uv2:
		uv2s.append(uv2)
	if use_color:
		colors.append(c)
	return verts.size() - 1

## A triangle of existing vertices, wound so its front faces n (Godot: clockwise seen from the front).
func tri(a: int, b: int, c: int) -> void:
	indices.append(a)
	indices.append(b)
	indices.append(c)

## Quad a-b-c-d given counter-clockwise seen from the side it faces.
func quad(a: int, b: int, c: int, d: int) -> void:
	indices.append(a)
	indices.append(c)
	indices.append(b)
	indices.append(a)
	indices.append(d)
	indices.append(c)

## One flat-shaded triangle facing n (the winding is fixed to match). (vertex() written out: this is the hot call of
## every builder, and a GDScript call each vertex was most of its cost.)
func flat_tri(p0: Vector3, p1: Vector3, p2: Vector3, n: Vector3, uv0: Vector2, uv1: Vector2, uv2_: Vector2, c: Color, u2 := Vector2.ZERO) -> void:
	var base := verts.size()
	verts.append(p0)
	uvs.append(uv0)
	if (p1 - p0).cross(p2 - p0).dot(n) > 0.0:
		verts.append(p2)
		verts.append(p1)
		uvs.append(uv2_)
		uvs.append(uv1)
	else:
		verts.append(p1)
		verts.append(p2)
		uvs.append(uv1)
		uvs.append(uv2_)
	normals.append(n)
	normals.append(n)
	normals.append(n)
	if use_uv2:
		uv2s.append(u2)
		uv2s.append(u2)
		uv2s.append(u2)
	if use_color:
		colors.append(c)
		colors.append(c)
		colors.append(c)
	indices.append(base)
	indices.append(base + 1)
	indices.append(base + 2)

const _NO_UV := [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]

## A flat quad p0-p1-p2-p3 (in order round it) facing n, emitted as 4 indexed vertices and 6 indices.
func flat_quad(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, n: Vector3, c: Color, uv: Array = _NO_UV, u2 := Vector2.ZERO) -> void:
	var base := verts.size()
	verts.append(p0)
	verts.append(p1)
	verts.append(p2)
	verts.append(p3)
	normals.append(n)
	normals.append(n)
	normals.append(n)
	normals.append(n)
	uvs.append(uv[0])
	uvs.append(uv[1])
	uvs.append(uv[2])
	uvs.append(uv[3])
	if use_uv2:
		uv2s.append(u2)
		uv2s.append(u2)
		uv2s.append(u2)
		uv2s.append(u2)
	if use_color:
		colors.append(c)
		colors.append(c)
		colors.append(c)
		colors.append(c)
	if (p1 - p0).cross(p2 - p0).dot(n) > 0.0:
		indices.append(base)
		indices.append(base + 2)
		indices.append(base + 1)
	else:
		indices.append(base)
		indices.append(base + 1)
		indices.append(base + 2)
	if (p2 - p0).cross(p3 - p0).dot(n) > 0.0:
		indices.append(base)
		indices.append(base + 3)
		indices.append(base + 2)
	else:
		indices.append(base)
		indices.append(base + 2)
		indices.append(base + 3)

## A box between two points on the ground plane, h tall from y0, w wide (for posts, rails, kerbs).
func beam(a: Vector3, b: Vector3, w: float, h: float, c: Color) -> void:
	var d := b - a
	d.y = 0.0
	if d.length_squared() < 1e-6:
		d = Vector3.FORWARD
	var side := Vector3(-d.z, 0.0, d.x).normalized() * w * 0.5
	var up := Vector3.UP * h
	var p := [a - side, a + side, b + side, b - side]
	flat_quad(p[0] + up, p[1] + up, p[2] + up, p[3] + up, Vector3.UP, c)
	for k in 4:
		var q0: Vector3 = p[k]
		var q1: Vector3 = p[(k + 1) % 4]
		var n := (q1 - q0).cross(Vector3.UP).normalized()
		if n.dot(q0 - (a + b) * 0.5) < 0.0:
			n = -n
		flat_quad(q0, q1, q1 + up, q0 + up, n, c)

func commit(mesh: ArrayMesh = null) -> ArrayMesh:
	if mesh == null:
		mesh = ArrayMesh.new()
	if indices.is_empty():
		return mesh
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = normals
	arr[Mesh.ARRAY_TEX_UV] = uvs
	if use_uv2:
		arr[Mesh.ARRAY_TEX_UV2] = uv2s
	if use_color:
		arr[Mesh.ARRAY_COLOR] = colors
	arr[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	if keeps_arrays():
		var kept: Array = mesh.get_meta(KEEP_META, [])
		kept.append(arr)
		mesh.set_meta(KEEP_META, kept)
	return mesh
