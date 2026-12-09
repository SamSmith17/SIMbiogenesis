class_name FloodSurface
extends Node3D
## The water of a flood, drawn (F-048 slice 9). One mesh over every cell the flood ever reaches (and a
## cell's margin), cut into chunks of CHUNK cells so they cull on their own; never rebuilt as the clock
## moves. A texel a channel segment (stage, speed, backwater level) is rewritten at most 10 times a
## second, and only when something moved by 5 mm; the vertex stage of flood_water.gdshaderinc puts every
## vertex at its level. The chunks' arrays are made by `chunk_arrays` on the worker (pure); the meshes
## are made here, on the main thread.
##
## WaterLook makes the material (the FLOOD surface), so the Water quality setting reaches it.

const CHUNK := 64
const ATLAS_W := 1024
const UPDATE_S := 0.1
## Chunk meshes made a frame: all at once held one frame for 100 ms.
const CHUNKS_A_FRAME := 3
const SPAN_M := 14.0
const MOVE_EPS_M := 0.005
## Silt: brown, and it absorbs hard (the look's turbidity multiplies this).
const BODY_COLOR := Color(0.33, 0.24, 0.13)
const ABSORB := Vector3(2.4, 3.4, 4.8)

var flood_id := ""
var _map: Dictionary = {}
var _main: Node = null
var _mat: ShaderMaterial = null
var _tex: ImageTexture = null
var _ns := 0
var _data := PackedFloat32Array()
var _t := 0.0
var _last_h := NAN
var _chunks: Array = []
var _todo: Array = []
var _shown_h := NAN


## The pure half: the chunks' mesh arrays for the cells with a flood in them.
## Returns [{arrays, lo (Vector3), hi (Vector3)}].
static func chunk_arrays(map: Dictionary) -> Array:
	var land: Dictionary = map["land"]
	var n: int = land["n"]
	var cell: float = land["cell"]
	var half: float = land["half"]
	var ground: PackedFloat32Array = land["ground"]
	var ca: PackedInt32Array = land["ca"]
	var cb: PackedInt32Array = land["cb"]
	var cw: PackedFloat32Array = land["cw"]
	var dat: PackedFloat32Array = land["dat"]
	var gate: PackedFloat32Array = land["gate"]
	var tc: PackedInt32Array = land["tc"]
	var cdir: PackedVector2Array = land["cdir"]
	var peak: PackedFloat32Array = map["peak"]
	var out: Array = []
	var cols := (n + CHUNK - 1) / CHUNK
	for cr in cols:
		for cc in cols:
			var r0 := cr * CHUNK
			var c0 := cc * CHUNK
			var r1 := mini(r0 + CHUNK, n - 1)
			var c1 := mini(c0 + CHUNK, n - 1)
			# Any node of a quad ever wet puts the quad in.
			var any := false
			var quads := PackedByteArray()
			var qw := c1 - c0
			quads.resize((r1 - r0) * qw)
			for r in range(r0, r1):
				for c in range(c0, c1):
					var i := r * n + c
					if peak[i] > 0.03 or peak[i + 1] > 0.03 or peak[i + n] > 0.03 or peak[i + n + 1] > 0.03:
						quads[(r - r0) * qw + (c - c0)] = 1
						any = true
			if not any:
				continue
			var vw := c1 - c0 + 1
			var vh := r1 - r0 + 1
			var verts := PackedVector3Array()
			var cus := PackedFloat32Array()
			var uvs := PackedVector2Array()
			var uv2s := PackedVector2Array()
			verts.resize(vw * vh)
			uvs.resize(vw * vh)
			uv2s.resize(vw * vh)
			cus.resize(vw * vh * 4)
			var ymin := INF
			var ymax := -INF
			for r in range(r0, r1 + 1):
				for c in range(c0, c1 + 1):
					var i2 := r * n + c
					var v := (r - r0) * vw + (c - c0)
					var g := ground[i2]
					verts[v] = Vector3(-half + float(c) * cell, g, -half + float(r) * cell)
					ymin = minf(ymin, g)
					ymax = maxf(ymax, g)
					if ca[i2] >= 0:
						cus[v * 4] = float(ca[i2])
						cus[v * 4 + 1] = float(cb[i2])
						cus[v * 4 + 2] = cw[i2]
						cus[v * 4 + 3] = dat[i2]
						uv2s[v] = Vector2(gate[i2], 0.0)
						uvs[v] = cdir[tc[i2]]
					else:
						cus[v * 4] = -1.0
						cus[v * 4 + 1] = -1.0
			var idx := PackedInt32Array()
			for r in range(r0, r1):
				for c in range(c0, c1):
					if quads[(r - r0) * qw + (c - c0)] == 0:
						continue
					var a := (r - r0) * vw + (c - c0)
					idx.append_array(PackedInt32Array([a, a + 1, a + vw, a + 1, a + vw + 1, a + vw]))
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = verts
			arrays[Mesh.ARRAY_TEX_UV] = uvs
			arrays[Mesh.ARRAY_TEX_UV2] = uv2s
			arrays[Mesh.ARRAY_CUSTOM0] = cus
			arrays[Mesh.ARRAY_INDEX] = idx
			out.append({"arrays": arrays, "lo": Vector3(-half + float(c0) * cell, ymin, -half + float(r0) * cell),
				"hi": Vector3(-half + float(c1) * cell, ymax, -half + float(r1) * cell), "tris": idx.size() / 3})
	return out


## Starts drawing `map` (its "chunks" already made). `main` gives the clock.
func begin(main: Node, id: String, map: Dictionary) -> void:
	flood_id = id
	_main = main
	_map = map
	_ns = int(map["ns"])
	name = "FloodSurface_" + id
	_mat = WaterLook.make_material(WaterLook.FLOOD)
	_mat.set_shader_parameter("body_color", BODY_COLOR)
	_mat.set_shader_parameter("absorb_per_m", ABSORB)
	var h := maxi((_ns + ATLAS_W - 1) / ATLAS_W, 1)
	_data.resize(ATLAS_W * h * 4)
	_data.fill(0.0)
	_tex = ImageTexture.create_from_image(Image.create_from_data(ATLAS_W, h, false, Image.FORMAT_RGBAF, _data.to_byte_array()))
	_mat.set_shader_parameter("flood_tex", _tex)
	_todo = (map.get("chunks", []) as Array).duplicate()
	visible = false
	_update(true)


func _make_chunk(ch: Dictionary) -> void:
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ch["arrays"], [], {},
		Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	var lo: Vector3 = ch["lo"]
	var hi: Vector3 = ch["hi"]
	am.custom_aabb = AABB(lo - Vector3(0.0, 1.0, 0.0), (hi - lo) + Vector3(0.0, SPAN_M + 1.0, 0.0))
	var mi := MeshInstance3D.new()
	mi.mesh = am
	mi.material_override = _mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 2.0
	add_child(mi)
	_chunks.append(mi)


static func atlas_texels(map: Dictionary, abs_h: float, out: PackedFloat32Array) -> void:
	var ns: int = map["ns"]
	var r := FloodStage.row_of(map, abs_h)
	var k0: int = r[0]
	var f: float = r[2]
	var st: PackedFloat32Array = map["st"]
	var spd: PackedFloat32Array = map["spd"]
	var lbw: PackedFloat32Array = map["lbw"]
	var act := FloodStage.active(map, abs_h)
	for s in ns:
		var o := s * 4
		if act:
			out[o] = FloodStage._lerp_row(st, ns, k0, f, s)
			out[o + 1] = FloodStage._lerp_row(spd, ns, k0, f, s)
			out[o + 2] = FloodStage._lerp_row(lbw, ns, k0, f, s)
		else:
			out[o] = 0.0
			out[o + 1] = 0.0
			out[o + 2] = FloodStage.NO_LEVEL
		out[o + 3] = 0.0


func _process(delta: float) -> void:
	for _i in mini(_todo.size(), CHUNKS_A_FRAME):
		_make_chunk(_todo.pop_back())
	_t += delta
	if _t < UPDATE_S:
		return
	_t = 0.0
	_update(false)


func _update(force: bool) -> void:
	if _main == null or not is_instance_valid(_main) or _tex == null:
		return
	var h := float(_main.call("get_absolute_hours"))
	var act := FloodStage.active(_map, h)
	if visible != act:
		visible = act
	if not force and (not act or h == _last_h):
		return
	_last_h = h
	var fresh := PackedFloat32Array()
	fresh.resize(_data.size())
	atlas_texels(_map, h, fresh)
	var moved := force
	if not moved:
		for s in _ns:
			var o := s * 4
			if absf(fresh[o] - _data[o]) > MOVE_EPS_M or absf(fresh[o + 2] - _data[o + 2]) > MOVE_EPS_M \
					or absf(fresh[o + 1] - _data[o + 1]) > 0.05:
				moved = true
				break
	if not moved:
		return
	_data = fresh
	_shown_h = h
	var rows := _data.size() / (ATLAS_W * 4)
	_tex.update(Image.create_from_data(ATLAS_W, rows, false, Image.FORMAT_RGBAF, _data.to_byte_array()))


## The water level (world Y) the GPU draws at (x, z): the shader's maths over the texels last
## uploaded. NAN where none. For checks.
func drawn_level_at(x: float, z: float) -> float:
	var land: Dictionary = _map["land"]
	var i := FloodLand.cell_at(land, x, z)
	if i < 0 or (land["ca"] as PackedInt32Array)[i] < 0:
		return NAN
	var a: int = (land["ca"] as PackedInt32Array)[i]
	var b: int = (land["cb"] as PackedInt32Array)[i]
	var w: float = (land["cw"] as PackedFloat32Array)[i]
	var d: float = (land["dat"] as PackedFloat32Array)[i]
	var lvl := maxf(d + lerpf(_data[a * 4], _data[b * 4], w), _data[a * 4 + 2])
	return lvl if FloodStage.depth_of(lvl, (land["gate"] as PackedFloat32Array)[i], (land["ground"] as PackedFloat32Array)[i]) > 0.0 else NAN


func chunk_count() -> int:
	return _chunks.size()


func material() -> ShaderMaterial:
	return _mat


func last_hour() -> float:
	return _shown_h
