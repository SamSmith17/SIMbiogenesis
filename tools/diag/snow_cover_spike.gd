extends RefCounted

## What drawing the snow's cover map costs, with and without leaving the small parts out (F-051 Phase 4a;
## NOT a check). Sandbox, windowed, about a minute:
##   tools\harness.ps1 -World walton -RunScript res://tools/diag/snow_cover_spike.gd -Label snow_cover_spike -Timeout 600
## At two places (where the player stands, and the most built-up 256 m near by) the structures go on the cover
## layer twice: every part, then only those that can show at half a metre a texel (SnowCoverParts, with the
## far meshes standing in). Each time it prints the parts, the DRAWS and triangles of a redraw, and what the
## frames round a redraw take over the idle frames JUST BEFORE it:
##   extra = longest of the 4 frames from the redraw on, minus longest of the 4 before it.
## The same sum over 8 idle frames is printed as the noise. A slab of known height is read back through the
## real compute step (SnowCoverGpu), and the two maps are compared texel by texel.
## The last line is `snow-cover-spike GO` or `snow-cover-spike NO GO` with the reasons: with the filter on,
## the median extra at most MEDIAN_MAX_MS and the worst under WORST_MAX_MS at both places.
## Env: SCS_AT=player | dense (default both).

const SPAN_M := SnowCoverMap.WINDOW_M
const PX := SnowCoverMap.PX
const REDRAWS := 16
const NEAR_FRAMES := 4
const GAP_FRAMES := 12
const MEDIAN_MAX_MS := 3.0
const WORST_MAX_MS := 8.0
const HEIGHT_MAX_M := 0.1

var _tree: SceneTree
var _main: Node
var _vp: SubViewport
var _cam: Camera3D
var _cap: SnowCoverGpu.Capture
var _gpu: SnowCoverGpu
var _at := Vector2.ZERO
var _tagged: Array = []
var _stands: Array = []
var _lo := 0.0
var _hi := 0.0
var _heights := PackedFloat32Array()
var _why: Array = []


func _say(s: String) -> void:
	print("snow-cover-spike %s" % s)


func _med(v: Array) -> float:
	if v.is_empty():
		return 0.0
	var s := v.duplicate()
	s.sort()
	return float(s[s.size() / 2])


func _top(v: Array) -> float:
	var m := -INF
	for x in v:
		m = maxf(m, float(x))
	return m


func _info(what: int) -> int:
	return RenderingServer.viewport_get_render_info(_vp.get_viewport_rid(), RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, what)


# --- the rig ------------------------------------------------------------------------------------------------

func _rig() -> void:
	_gpu = SnowCoverGpu.new()
	_gpu.start(PX)
	_vp = SubViewport.new()
	_vp.size = Vector2i(PX, PX)
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_vp.positional_shadow_atlas_size = 0
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.use_occlusion_culling = false
	_vp.mesh_lod_threshold = 1.0
	_vp.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
	_vp.gui_disable_input = true
	_vp.audio_listener_enable_3d = false
	_main.add_child(_vp)
	_vp.world_3d = _tree.root.world_3d
	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = SPAN_M
	_cam.cull_mask = SnowCoverMap.LAYER | SnowCoverMap.STAND_LAYER
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	_cam.environment = env
	_cap = SnowCoverGpu.Capture.new()
	_cap.gpu = _gpu
	var comp := Compositor.new()
	comp.compositor_effects = [_cap]
	_cam.compositor = comp
	_vp.add_child(_cam)
	_cam.current = true
	RenderingServer.viewport_set_measure_render_time(_vp.get_viewport_rid(), true)


func _drop_rig() -> void:
	_cap.job = {}
	RenderingServer.viewport_set_measure_render_time(_vp.get_viewport_rid(), false)
	_vp.queue_free()
	_vp = null
	await _tree.process_frame
	await _tree.process_frame
	_gpu.free_all()
	_gpu = null
	_cap = null


# --- the structures ---------------------------------------------------------------------------------------------

func _tag(filter: bool, slab: Node3D) -> Dictionary:
	var win := Rect2(_at - Vector2.ONE * SPAN_M * 0.5, Vector2.ONE * SPAN_M)
	var t0 := Time.get_ticks_usec()
	var out := {"units": 0, "parts": 0, "draws": 0, "left": 0, "stands": 0, "ms": 0.0}
	_lo = INF
	_hi = -INF
	for e: Array in SnowCoverParts.units(_main.get_node_or_null("Terrain")) + [[slab, "slab"]]:
		if not SnowCoverMap._rect_of(e[0]).intersects(win, true):
			continue
		var p := SnowCoverParts.new()
		p.start(e[0], filter)
		p.step(1 << 30)
		if p.parts.is_empty() and p.stands.is_empty():
			out["left"] += p.left_draws
			continue
		for g in p.parts:
			g.layers |= SnowCoverMap.LAYER
			_tagged.append(g)
		for g in p.stands:
			var s := SnowCoverMap.stand_in(g)
			_main.add_child(s)
			s.global_transform = g.global_transform
			_stands.append(s)
		_lo = minf(_lo, p.box.position.y)
		_hi = maxf(_hi, p.box.end.y)
		out["units"] += 1
		out["parts"] += p.parts.size()
		out["stands"] += p.stands.size()
		out["draws"] += p.draws
		out["left"] += p.left_draws
	out["ms"] = float(Time.get_ticks_usec() - t0) / 1000.0
	return out


func _untag() -> void:
	for g: Variant in _tagged:
		if is_instance_valid(g):
			(g as GeometryInstance3D).layers &= ~SnowCoverMap.LAYER
	for s: Variant in _stands:
		if is_instance_valid(s):
			(s as Node).queue_free()
	_tagged.clear()
	_stands.clear()


# --- one redraw ------------------------------------------------------------------------------------------------------

func _on_map(b: PackedByteArray) -> void:
	# What the real map does with it on the main thread as well.
	_heights = b.to_float32_array()


func _frames(count: int) -> float:
	var worst := 0.0
	var last := Time.get_ticks_usec()
	for i in count:
		await _tree.process_frame
		var now := Time.get_ticks_usec()
		worst = maxf(worst, float(now - last) / 1000.0)
		last = now
	return worst


## {extra, noise, gpu, draws, prims, back}
func _redraw() -> Dictionary:
	var a := await _frames(NEAR_FRAMES)
	var before := await _frames(NEAR_FRAMES)
	_heights = PackedFloat32Array()
	var y := _hi + 2.0
	_cam.near = 0.5
	_cam.far = _hi - _lo + 6.0
	_cam.global_transform = Transform3D(Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP), Vector3(_at.x, y, _at.y))
	for s: Node3D in _stands:
		s.visible = true
	var taken := _cap.taken
	_cap.job = {"near_y": y - 0.5, "depth_m": _cam.far - 0.5}
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var out := {"noise": before - a, "gpu": 0.0, "draws": 0, "prims": 0, "back": -1}
	var worst := 0.0
	var asked := false
	var last := Time.get_ticks_usec()
	for i in GAP_FRAMES:
		await _tree.process_frame
		var now := Time.get_ticks_usec()
		if i < NEAR_FRAMES:
			worst = maxf(worst, float(now - last) / 1000.0)
		last = now
		out["gpu"] = maxf(float(out["gpu"]), RenderingServer.viewport_get_measured_render_time_gpu(_vp.get_viewport_rid()))
		if i == 0:
			_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
			for s: Node3D in _stands:
				s.visible = false
			out["draws"] = _info(RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)
			out["prims"] = _info(RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME)
		if not asked and _cap.taken > taken:
			asked = true
			_gpu.read(_on_map)
		if int(out["back"]) < 0 and not _heights.is_empty():
			out["back"] = i
	out["extra"] = worst - before
	return out


## One way of tagging, measured: {extra, worst, heights}
func _pass(name: String, filter: bool, slab: Node3D) -> Dictionary:
	var t := _tag(filter, slab)
	await _frames(8)
	await _redraw() # the first one compiles
	var rows := {"extra": [], "noise": [], "gpu": [], "draws": [], "prims": [], "back": []}
	for i in REDRAWS:
		var r: Dictionary = await _redraw()
		for k: String in rows:
			(rows[k] as Array).append(r[k])
	var h := _heights
	_untag()
	_say("%s, %s: %d structures, %d parts + %d stand-ins (%d surfaces, %d left out), sorted in %.1f ms" % [name,
			"small parts left out" if filter else "every part", t["units"], t["parts"], t["stands"], t["draws"], t["left"], t["ms"]])
	_say("  a redraw: %d draws, %d triangles; frames round it %+.2f ms (median), %+.2f (worst); noise %+.2f, %+.2f; back after %d frames; its own GPU time %s" % [
			int(_med(rows["draws"])), int(_med(rows["prims"])), _med(rows["extra"]), _top(rows["extra"]), _med(rows["noise"]), _top(rows["noise"]),
			int(_med(rows["back"])), "%.2f ms" % _med(rows["gpu"]) if _med(rows["gpu"]) > 0.0 else "not measured"])
	return {"extra": _med(rows["extra"]), "worst": _top(rows["extra"]), "heights": h}


func _height_at(v: PackedFloat32Array, x: float, z: float) -> float:
	var t := SnowRaster.texel_of(x, z, _at - Vector2.ONE * SPAN_M * 0.5, SPAN_M, PX)
	return v[t.y * PX + t.x] if v.size() == PX * PX else NAN


func _place(name: String, at: Vector2, loader: Node) -> void:
	_at = at
	var ground := float(loader.call("ground_height_at", at.x, at.y))
	# A slab of known height, 6 x 4 m, turned 30 degrees and tilted 12, 7 m over the ground.
	var slab := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(6.0, 0.2, 4.0)
	slab.mesh = bm
	_main.add_child(slab)
	slab.global_transform = Transform3D(Basis(Vector3.UP, deg_to_rad(30.0)) * Basis(Vector3.RIGHT, deg_to_rad(12.0)),
			Vector3(at.x + 3.0, ground + 7.0, at.y + 3.0))
	var all: Dictionary = await _pass(name, false, slab)
	var few: Dictionary = await _pass(name, true, slab)
	var a: PackedFloat32Array = all["heights"]
	var b: PackedFloat32Array = few["heights"]
	if a.size() != PX * PX or b.size() != PX * PX:
		_why.append("%s: no map came back (%s)" % [name, _gpu.error])
	else:
		var cov := 0
		var lost := 0
		var won := 0
		for i in a.size():
			cov += 1 if a[i] > SnowRaster.NONE else 0
			lost += 1 if a[i] > SnowRaster.NONE and b[i] <= SnowRaster.NONE else 0
			won += 1 if a[i] <= SnowRaster.NONE and b[i] > SnowRaster.NONE else 0
		_say("  the two maps: %d texels covered with every part; %d of them open without the small ones, %d the other way" % [cov, lost, won])
		var worst := 0.0
		for ix in range(-4, 5):
			for iz in range(-2, 3):
				var p := slab.global_transform * Vector3(float(ix) * 0.6, 0.1, float(iz) * 0.7)
				var o := _at - Vector2.ONE * SPAN_M * 0.5
				var m := SnowRaster.middle_of(SnowRaster.texel_of(p.x, p.z, o, SPAN_M, PX), o, SPAN_M, PX)
				var up := slab.global_transform.basis.y.normalized()
				var c := slab.global_transform * Vector3(0.0, 0.1, 0.0)
				worst = maxf(worst, absf(_height_at(b, p.x, p.z) - (c.y - (up.x * (m.x - c.x) + up.z * (m.y - c.z)) / up.y)))
		_say("  the slab: the furthest of 45 points is %.3f m from its real height" % worst)
		if worst > HEIGHT_MAX_M:
			_why.append("%s: heights are %.2f m out" % [name, worst])
	if float(few["extra"]) > MEDIAN_MAX_MS:
		_why.append("%s: a redraw costs %.2f ms (median, %.0f allowed)" % [name, few["extra"], MEDIAN_MAX_MS])
	if float(few["worst"]) >= WORST_MAX_MS:
		_why.append("%s: the worst redraw costs %.2f ms (under %.0f wanted)" % [name, few["worst"], WORST_MAX_MS])
	slab.queue_free()
	await _tree.process_frame


## The middle of the 256 m that holds the most drawn parts, within 1500 m of the player.
static func dense_spot(main: Node, eye: Vector2) -> Vector2:
	var cells := {}
	for e: Array in SnowCoverParts.units(main.get_node_or_null("Terrain")):
		for g: GeometryInstance3D in (e[0] as Node).find_children("*", "GeometryInstance3D", true, false):
			var c := (g.global_transform * g.get_aabb()).get_center()
			if Vector2(c.x, c.z).distance_to(eye) < 1500.0:
				var k := Vector2i((Vector2(c.x, c.z) / 128.0).floor())
				cells[k] = int(cells.get(k, 0)) + 1
	var best := eye
	var most := -1
	for k: Vector2i in cells:
		var sum := 0
		for i in 4:
			sum += int(cells.get(k + Vector2i(i & 1, i >> 1), 0))
		if sum > most:
			most = sum
			best = Vector2(k + Vector2i.ONE) * 128.0
	return best


func run(main: Node, _harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	var loader := main.find_child("TerrainLoader", true, false)
	if loader == null or not SnowCoverGpu.available():
		_say("NO GO: no terrain map, or no rendering device")
		return {"ok": false, "error": "no TerrainLoader or rendering device"}
	# The world's own map stays out of it.
	((loader.call("snow") as Node).get("cover") as Node).call("set_enabled", false)
	var vsync := DisplayServer.window_get_vsync_mode()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	main.call("push_clock_claim", "snow_cover_spike", {"time_scale": 0.0}, true)
	await _tree.create_timer(4.0).timeout
	_rig()
	await _frames(8)
	var cam: Camera3D = main.get_viewport().get_camera_3d()
	var eye := Vector2(cam.global_position.x, cam.global_position.z)
	_say("tier %s, window %s" % [str(main.get("graphics_quality")), str(DisplayServer.window_get_size())])
	var only := OS.get_environment("SCS_AT")
	if only != "dense":
		await _place("where the player stands", eye, loader)
	if only != "player":
		await _place("the most built-up spot", dense_spot(main, eye), loader)
	await _drop_rig()
	main.call("pop_clock_claim", "snow_cover_spike")
	DisplayServer.window_set_vsync_mode(vsync)
	((loader.call("snow") as Node).get("cover") as Node).call("set_enabled", true)
	if _why.is_empty():
		_say("GO: the drawn map stays (SnowCoverMap.GPU_MAP true)")
	else:
		_say("NO GO: %s" % "; ".join(PackedStringArray(_why)))
	return {"ok": true, "go": _why.is_empty(), "why": _why}
