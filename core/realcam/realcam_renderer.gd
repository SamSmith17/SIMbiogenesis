class_name RealCamRenderer
extends Node

## Draws the world through a real camera (F-052, plan §1.4, slice 2). IMPURE:
## it makes SubViewports and a shader, so the selftests never load it (the
## pure half is RealCamOverscan / RealCamOutput / CameraLens, pinned there).
##
## STRUCTURE (a lensed record)
##   RealCamRenderer
##     LensSVP        2D, the output size; its texture() IS the picture
##       ColorRect    full rect, the realcam_remap.gdshader material
##       OverscanSVP  a CHILD of the lens viewport, sharing the root's world_3d:
##         Camera3D   a plain perspective camera at the record's pose, fov from
##                    RealCamOverscan.plan, Environment / CameraAttributes /
##                    cull mask copied from the player's camera
##       CanvasLayer  (add_overlay_layer: the timecode) drawn AFTER the remap
## The engine draws a viewport's CHILD viewports first, so the remap never
## samples a stale overscan frame. Why a SubViewport and not a
## CompositorEffect: a Camera3D's own compositor REPLACES the WorldEnvironment's,
## which would drop the visual style (core/env/render_style_effect.gd); a
## viewport sharing the root world_3d gets that compositor for free and the
## remap runs after it.
##
## PINHOLE FAST PATH. A record with no lens curve (CameraLens.is_pinhole, F = 0)
## and a neutral vignette / colour skips the remap: ONE SubViewport at the
## output size, its Camera3D PROJECTION_FRUSTUM with keep_aspect KEEP_WIDTH and
## the size / offset of CameraLens.frustum_for_pinhole (the WindowWall contract).
## A pinhole with a vignette or colour set still goes through the remap (the
## plan's pinhole numbers fall out of it: Wo = W, s = 1).
##
## CAPS. The overscan is capped at 4096 px on its long side while interactive
## and 8192 px for an export (RealCamOverscan.CAP_*). When the lens needs more
## the centre is rendered below the output's density (plan.centre_density).
##
## CUBE MODE (slice 7). A lens whose border rays reach z <= 0.02 (about 150
## degrees and more), or whose cap would draw the centre below 0.6 of the density
## asked for (RealCamOverscan.plan use_cube), is drawn from 5 square faces (front,
## left, right, up, down; 6 with the back past RealCamCube.BACK_FACE_THETA_DEG):
##   LensSVP
##     ColorRect      realcam_remap_cube.gdshader
##     SubViewport    per face, 90 + 2 * overlap degrees, a CHILD of the lens
##       Camera3D     at the record's pose turned by RealCamCube.face_basis()
## The faces share ONE CameraAttributes copy with auto exposure OFF (each face
## would otherwise meter its own picture and the faces would disagree), the same
## copied render settings and the player's Environment. opts.force_cube forces
## it (the harness compares both paths); 5x the GPU work, so the workspace's
## preview should ask for a smaller density.
##
## The caller adds this node to the scene tree. It never touches the world's
## clock or camera claims: the owner (the export, the preview, the workspace)
## does, and frees this node (queue_free) when done.

const MODE_INTERACTIVE := "interactive"
const MODE_EXPORT := "export"
## MASK MODE (slice 6, the far-skyline refinement): a one-shot geometry mask. The
## camera gets a private Environment (BG_COLOR magenta: no sky, so no clouds, no
## fog, no stars), its own empty Compositor (no RenderStyle post pass), no
## CameraAttributes, no MSAA / TAA / 3D scaling, and a neutral record (no vignette,
## no colour). Both viewports stay UPDATE_DISABLED until render_mask() draws ONE
## frame (UPDATE_ONCE) and reads it back. Drawn twice by the workspace: far =
## the record's far plane, and far = RealCamSkyline.FAR_SPLIT_M.
const MODE_MASK := "mask"
## Layers the mask camera does not see, whatever the player's camera does:
## layer 17 (bit 16) is RESERVED FOR CLOUD GEOMETRY. Nothing renders there today
## (the cloud deck is in sky.gdshader, and the magenta background drops it); the
## bit is taken out of the cull mask so a mesh deck put on it later never shows
## up as a mountain. Layer 19 (bit 18) is the POI pin labels (PoiRuntime
## LABEL_RENDER_LAYER), floating text that is not terrain.
const MASK_CLOUD_LAYER := 1 << 16
const MASK_LABEL_LAYER := 1 << 18
const MASK_BG := Color(1.0, 0.0, 1.0)
const SHADER_PATH := "res://scenes/ui/realcam/realcam_remap.gdshader"
const CUBE_SHADER_PATH := "res://scenes/ui/realcam/realcam_remap_cube.gdshader"
const OVERLAY_LAYER := 1

var _root_vp: Viewport = null
var _opts: Dictionary = {}
var _mode := MODE_INTERACTIVE
var _cap_px := RealCamOverscan.CAP_INTERACTIVE
var _density := 1.0
var _rec: Dictionary = {}
var _out_size := Vector2i(1920, 1080)
var _lens: CameraLens = null           # the record's lens AT THE OUTPUT SIZE
var _plan: Dictionary = {}
var _remap := false
var _rec_remap := false                 # RealCamOutput.uses_remap(record): the cube also remaps
var _cube := false
var _refusal := ""
var _active := true
var _xf := Transform3D.IDENTITY
var _lens_sig := PackedFloat64Array()
var _env: Environment = null
var _attrs: CameraAttributes = null
var _cull_mask := 0xFFFFF

var _lens_svp: SubViewport = null
var _over_svp: SubViewport = null
var _cam: Camera3D = null
# Cube mode: one viewport and one camera per face (index = RealCamCube.FACE_*);
# _over_svp / _cam are the FRONT face.
var _face_svps: Array = []
var _face_cams: Array = []
var _cube_attrs: CameraAttributes = null
var _rect: ColorRect = null
var _mat: ShaderMaterial = null
var _lut_tex: ImageTexture = null
var _overlays: Array = []


## Build the viewports. `root_vp` is the viewport whose world is drawn (the
## game window's), `source_cam` the camera whose Environment / CameraAttributes /
## cull mask the render copies (null: take them from `opts`), `rec` a
## RealCameraRecord dict, `out_size` the picture's size in pixels.
## opts: {mode: "interactive" | "export", cap_px, density (default 1),
##        supersample (true), msaa / taa (ClimelapseCapture.copy_render_settings),
##        environment, attributes, cull_mask (used when source_cam is null),
##        force_cube (draw through the cube even when one overscan would do),
##        cube_exposure (the one exposure multiplier every face gets; default
##        the attributes' own exposure_multiplier, auto exposure off)}.
## Returns false only in mask mode for a lens that needs the cube (refusal()).
func setup(root_vp: Viewport, source_cam: Camera3D, rec: Dictionary, out_size: Vector2i, opts: Dictionary = {}) -> bool:
	_free_nodes()
	_root_vp = root_vp
	_opts = opts.duplicate()
	_mode = str(opts.get("mode", MODE_INTERACTIVE))
	_cap_px = int(opts.get("cap_px", RealCamOverscan.CAP_EXPORT if _mode == MODE_EXPORT else RealCamOverscan.CAP_INTERACTIVE))
	_density = float(opts.get("density", 1.0))
	_out_size = Vector2i(maxi(out_size.x, 2), maxi(out_size.y, 2))
	if source_cam != null:
		_env = source_cam.environment
		_attrs = source_cam.attributes
		_cull_mask = source_cam.cull_mask
	else:
		_env = opts.get("environment", null) as Environment
		_attrs = opts.get("attributes", null) as CameraAttributes
		_cull_mask = int(opts.get("cull_mask", 0xFFFFF))
	if _mode == MODE_MASK:
		_env = mask_environment()
		_attrs = null
		_cull_mask &= ~(MASK_CLOUD_LAYER | MASK_LABEL_LAYER)
		_opts["msaa"] = 0
		_opts["taa"] = 0
		_opts["supersample"] = false
		_active = false
	_rec = RealCameraRecord.from_dict(rec)
	if _mode == MODE_MASK:
		_rec = _neutral_look(_rec)
	_refusal = ""
	_lens_sig = PackedFloat64Array()
	_replan()
	if _refusal != "":
		return false
	_build()
	_xf = xform_of(_rec)
	_apply_pose()
	return true


## The camera's transform in site metres from a record's pose (the "site"
## position; a "geo" pose is resolved by the workspace in a later slice and is
## read as its stored site position until then).
static func xform_of(rec: Dictionary) -> Transform3D:
	var pose: Dictionary = rec.get("pose", {})
	return RealCamPose.xform_of(pose, pose.get("site", [0.0, 0.0, 0.0]))


## A new record. The lens, plan and LUT are rebuilt only when something that
## shapes them changed (lens, image, curve, size, cap, density, fast path or
## not); the vignette / colour uniforms are always refreshed.
func set_record(rec: Dictionary) -> void:
	if _root_vp == null:
		return
	var was_remap := _remap
	var was_cube := _cube
	_rec = RealCameraRecord.from_dict(rec)
	if _mode == MODE_MASK:
		_rec = _neutral_look(_rec)
	var had_nodes := _over_svp != null and is_instance_valid(_over_svp)
	var sig := _signature(_rec)
	if had_nodes and sig == _lens_sig and RealCamOutput.uses_remap(_rec) == _rec_remap:
		_push_look()
		return
	_replan()
	if _refusal != "":
		_free_nodes()
		return
	if not had_nodes or _remap != was_remap or _cube != was_cube or _face_count_changed():
		_free_nodes_keep_overlays()
		_build()
		_apply_pose()
	else:
		_apply_plan()


## Where the camera stands (a transform in site metres).
func set_pose(xf: Transform3D) -> void:
	_xf = xf
	_apply_pose()


## Both viewports draw every frame (true) or never (false).
func set_active(on: bool) -> void:
	_active = on
	_apply_active()


## The overscan's pixel density against the output centre (the dialog offers
## 0.5 / 0.75 / 1; the workspace drops to 0.5 while dragging).
func set_density(s: float) -> void:
	if is_equal_approx(s, _density):
		return
	_density = s
	if _root_vp == null or _refusal != "" or not is_instance_valid(_over_svp):
		return
	var was_remap := _remap
	var was_cube := _cube
	_replan()
	if _refusal != "":
		_free_nodes()
		return
	if _remap != was_remap or _cube != was_cube or _face_count_changed():
		# The density moved the lens across the cube trigger.
		_free_nodes_keep_overlays()
		_build()
		_apply_pose()
		return
	_apply_plan()


## Cube mode with a different number of faces than the plan now asks for.
func _face_count_changed() -> bool:
	return _cube and _face_svps.size() != int(_plan["n_faces"])


## The lens output (what the camera records). Null when set up was refused.
func texture() -> Texture2D:
	var out := _output_svp()
	return out.get_texture() if out != null else null


## The rectilinear overscan render (the pinhole's own picture on the fast path).
func overscan_texture() -> Texture2D:
	return _over_svp.get_texture() if is_instance_valid(_over_svp) else null


## The viewport holding the output picture (the same as the overscan viewport
## on the pinhole fast path).
func lens_viewport() -> SubViewport:
	return _output_svp()


## The 3D camera: the overscan camera (or, on the fast path, THE camera).
func overscan_camera() -> Camera3D:
	return _cam if is_instance_valid(_cam) else null


## The record's lens at the output size.
func lens() -> CameraLens:
	return _lens


## The RealCamOverscan plan in force (the output's own: wo/ho are the overscan
## render's size; on the fast path stats() has the real sizes).
func plan() -> Dictionary:
	return _plan.duplicate()


## "" or "needs_cube": only mask mode (one rectilinear viewport) refuses a lens
## that needs the cube; every other mode draws it through the cube.
func refusal() -> String:
	return _refusal


func uses_remap() -> bool:
	return _remap


## true when the picture is drawn from the cube faces.
func uses_cube() -> bool:
	return _cube


## The face cameras in RealCamCube.FACE_* order (only the faces in use). Empty
## outside cube mode.
func face_cameras() -> Array:
	return _face_cams.duplicate() if _cube else []


## The face viewports (same order). Empty outside cube mode.
func face_viewports() -> Array:
	return _face_svps.duplicate() if _cube else []


## The attributes every face camera shares in cube mode (auto exposure off), or null.
func cube_attributes() -> CameraAttributes:
	return _cube_attrs if _cube else null


## {wo, ho, centre_density, live, capped, cap_px, mode, remap}. `live` counts the
## viewports that are drawing (0 when set_active(false), or nothing is built).
func stats() -> Dictionary:
	var live := 0
	for svp in _drawn_viewports():
		if is_instance_valid(svp) and (svp as SubViewport).render_target_update_mode != SubViewport.UPDATE_DISABLED:
			live += 1
	var wo := 0
	var ho := 0
	var dens := 0.0
	if is_instance_valid(_over_svp):
		wo = _over_svp.size.x
		ho = _over_svp.size.y
		dens = float(_plan.get("centre_density", 1.0)) if _remap else 1.0
		if _cube:
			dens = float(_plan.get("face_density", 1.0))
	return {"wo": wo, "ho": ho, "centre_density": dens, "live": live,
		"capped": (bool(_plan.get("capped", false)) and _remap and not _cube)
			or (_cube and bool(_plan.get("face_capped", false))),
		"cap_px": _cap_px, "mode": _mode, "remap": _remap,
		"cube": _cube, "faces": _face_svps.size() if _cube else 0}


## Every viewport that draws: the lens viewport and the overscan (or the faces).
func _drawn_viewports() -> Array:
	var out: Array = [_lens_svp]
	if _cube:
		out.append_array(_face_svps)
	else:
		out.append(_over_svp)
	return out


## A CanvasLayer on the output viewport, drawn after the remap (the timecode).
## Kept across a rebuild.
func add_overlay_layer() -> CanvasLayer:
	var out := _output_svp()
	var layer := CanvasLayer.new()
	layer.layer = OVERLAY_LAYER
	layer.name = "RealCamOverlay"
	_overlays.append(layer)
	if out != null:
		out.add_child(layer)
	return layer


# -- Mask mode -----------------------------------------------------------------------------------

## The mask camera's Environment: a flat magenta background and nothing else.
static func mask_environment() -> Environment:
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = MASK_BG
	e.background_energy_multiplier = 1.0
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	e.fog_enabled = false
	e.volumetric_fog_enabled = false
	e.glow_enabled = false
	e.adjustment_enabled = false
	return e


## A record with no vignette and neutral colour (so the pinhole fast path is taken
## and the remap, when a curved lens needs it, only warps).
static func _neutral_look(rec: Dictionary) -> Dictionary:
	var r := rec.duplicate(true)
	(r["vignette"] as Dictionary)["v"] = [0.0, 0.0, 0.0]
	var col: Dictionary = r["color"]
	col["exposure_ev"] = 0.0
	col["wb_temp_k"] = 6500.0
	col["wb_tint"] = 0.0
	col["saturation"] = 1.0
	col["match_exposure"] = false
	col["ev_by_frame"] = {}
	return r


## Mask mode only. Draw ONE frame with the camera's far plane at `far_m` (<= 0: the
## record's own) and return it as an Image (magenta = open sky; classify it with
## RealCamSkyline.sim_sky_mask). Both viewports are UPDATE_ONCE for it and
## UPDATE_DISABLED again straight after, so nothing draws per frame. A coroutine:
## `var img: Image = await rc.render_mask(far)`. An empty Image when not in mask
## mode, refused, or the renderer has no pixels (a headless run).
func render_mask(far_m: float = 0.0) -> Image:
	if _mode != MODE_MASK or _refusal != "" or not is_instance_valid(_cam) or not is_inside_tree():
		return Image.new()
	if DisplayServer.get_name() == "headless":
		return Image.new()
	_cam.far = far_m if far_m > 0.0 else _lens.far
	for svp in [_lens_svp, _over_svp]:
		if is_instance_valid(svp):
			(svp as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var out := _output_svp()
	var img := Image.new()
	if out != null and out.get_texture() != null:
		img = out.get_texture().get_image()
	for svp in [_lens_svp, _over_svp]:
		if is_instance_valid(svp):
			(svp as SubViewport).render_target_update_mode = SubViewport.UPDATE_DISABLED
	if is_instance_valid(_cam):
		_cam.far = _lens.far
	return img


# -- Build ---------------------------------------------------------------------------------------

func _output_svp() -> SubViewport:
	if is_instance_valid(_lens_svp):
		return _lens_svp
	return _over_svp if is_instance_valid(_over_svp) else null


## Lens at the output size, the fast-path decision, the plan, and the refusal.
func _replan() -> void:
	_lens = RealCamOutput.lens_for(_rec, _out_size.x, _out_size.y)
	_rec_remap = RealCamOutput.uses_remap(_rec)
	_plan = RealCamOverscan.plan(_lens, _cap_px, _density)
	# The cube draws what one rectilinear overscan cannot (mask mode has only the
	# one rectilinear viewport, so it still refuses such a lens).
	_cube = _mode != MODE_MASK and (bool(_opts.get("force_cube", false)) or bool(_plan["use_cube"]))
	_remap = _rec_remap or _cube
	_refusal = "needs_cube" if bool(_plan["needs_cube"]) and not _cube else ""
	_lens_sig = _signature(_rec)


## What shapes the lens, the plan and the LUT (not the vignette / colour).
func _signature(rec: Dictionary) -> PackedFloat64Array:
	var l := RealCamOutput.lens_for(rec, _out_size.x, _out_size.y)
	return PackedFloat64Array([float(l.w), float(l.h), l.f, l.cx, l.cy, l.fisheye,
		l.k[0], l.k[1], l.k[2], l.k[3], l.near, l.far,
		float(_cap_px), _density, 1.0 if RealCamOutput.uses_remap(rec) else 0.0])


func _build() -> void:
	if _cube:
		_build_cube()
		return
	if _remap:
		_lens_svp = SubViewport.new()
		_lens_svp.name = "RealCamLensViewport"
		_lens_svp.size = _out_size
		_lens_svp.disable_3d = true
		_lens_svp.transparent_bg = false
		_lens_svp.gui_disable_input = true
		add_child(_lens_svp)
		_mat = ShaderMaterial.new()
		_mat.shader = load(SHADER_PATH) as Shader
		_rect = ColorRect.new()
		_rect.name = "RealCamRemap"
		_rect.color = Color.WHITE
		_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_rect.size = Vector2(_out_size)
		_rect.material = _mat
		_lens_svp.add_child(_rect)
		_over_svp = SubViewport.new()
		_over_svp.name = "RealCamOverscanViewport"
		_over_svp.size = Vector2i(int(_plan["wo"]), int(_plan["ho"]))
		_over_svp.gui_disable_input = true
		ClimelapseCapture.copy_render_settings(_root_vp, _over_svp, _opts)
		_lens_svp.add_child(_over_svp)
	else:
		_lens_svp = null
		_mat = null
		_rect = null
		_over_svp = SubViewport.new()
		_over_svp.name = "RealCamViewport"
		_over_svp.size = _out_size
		_over_svp.gui_disable_input = true
		ClimelapseCapture.copy_render_settings(_root_vp, _over_svp, _opts)
		add_child(_over_svp)
	if _mode == MODE_MASK:
		for svp in [_lens_svp, _over_svp]:
			if is_instance_valid(svp):
				(svp as SubViewport).scaling_3d_scale = 1.0
				(svp as SubViewport).scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
				(svp as SubViewport).use_debanding = false
	_cam = Camera3D.new()
	_cam.name = "RealCamCamera"
	_cam.environment = _env
	_cam.attributes = _attrs
	_cam.cull_mask = _cull_mask
	if _mode == MODE_MASK:
		_cam.compositor = Compositor.new()  # an empty one REPLACES the world's: no RenderStyle post pass
	_over_svp.add_child(_cam)
	_cam.current = true
	_apply_plan()
	_apply_active()
	var out := _output_svp()
	for layer in _overlays:
		if is_instance_valid(layer) and out != null and (layer as CanvasLayer).get_parent() == null:
			out.add_child(layer)


## Cube mode: the lens viewport with the cube shader, and one square viewport +
## camera per face as its children (the engine draws children first).
func _build_cube() -> void:
	_lens_svp = SubViewport.new()
	_lens_svp.name = "RealCamLensViewport"
	_lens_svp.size = _out_size
	_lens_svp.disable_3d = true
	_lens_svp.transparent_bg = false
	_lens_svp.gui_disable_input = true
	add_child(_lens_svp)
	_mat = ShaderMaterial.new()
	_mat.shader = load(CUBE_SHADER_PATH) as Shader
	_rect = ColorRect.new()
	_rect.name = "RealCamRemapCube"
	_rect.color = Color.WHITE
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.size = Vector2(_out_size)
	_rect.material = _mat
	_lens_svp.add_child(_rect)
	_cube_attrs = _make_cube_attributes()
	var face_px := int(_plan["face_px"])
	_face_svps = []
	_face_cams = []
	for face in int(_plan["n_faces"]):
		var svp := SubViewport.new()
		svp.name = "RealCamFace_" + str(RealCamCube.FACE_NAMES[face])
		svp.size = Vector2i(face_px, face_px)
		svp.gui_disable_input = true
		ClimelapseCapture.copy_render_settings(_root_vp, svp, _opts)
		_lens_svp.add_child(svp)
		var cam := Camera3D.new()
		cam.name = "RealCamFaceCamera_" + str(RealCamCube.FACE_NAMES[face])
		cam.environment = _env
		cam.attributes = _cube_attrs
		cam.cull_mask = _cull_mask
		svp.add_child(cam)
		cam.current = true
		_face_svps.append(svp)
		_face_cams.append(cam)
	_over_svp = _face_svps[0] as SubViewport
	_cam = _face_cams[0] as Camera3D
	_apply_plan()
	_apply_active()
	for layer in _overlays:
		if is_instance_valid(layer) and (layer as CanvasLayer).get_parent() == null:
			_lens_svp.add_child(layer)


## ONE CameraAttributes for every face: a copy of the player's with auto exposure
## OFF and one exposure multiplier (opts.cube_exposure, else the attributes' own).
## Each face's own auto exposure would meter a different picture (the sky face
## brighter than the ground face) and the seams would show. null when the player
## has no attributes and none is asked for (nothing to meter, nothing to copy).
func _make_cube_attributes() -> CameraAttributes:
	if _attrs == null and not _opts.has("cube_exposure"):
		return null
	var a: CameraAttributes = null
	if _attrs != null:
		a = _attrs.duplicate() as CameraAttributes
	if a == null:
		a = CameraAttributesPractical.new()
	a.auto_exposure_enabled = false
	var mult := float(_attrs.exposure_multiplier) if _attrs != null else 1.0
	a.exposure_multiplier = maxf(float(_opts.get("cube_exposure", mult)), 0.0001)
	return a


## The cameras at the record's pose, each turned to its face.
func _apply_pose() -> void:
	if _cube:
		for i in _face_cams.size():
			if is_instance_valid(_face_cams[i]):
				(_face_cams[i] as Camera3D).transform = _xf * Transform3D(RealCamCube.face_basis(i), Vector3.ZERO)
	elif is_instance_valid(_cam):
		_cam.transform = _xf


## Cube mode: face size, cameras and the cube shader's uniforms from the plan.
func _apply_cube_plan() -> void:
	var face_px := int(_plan["face_px"])
	for cam in _face_cams:
		var c := cam as Camera3D
		c.keep_aspect = Camera3D.KEEP_HEIGHT
		c.fov = RealCamCube.face_fov_deg()
		c.near = _lens.near
		c.far = _lens.far
	for svp in _face_svps:
		if (svp as SubViewport).size != Vector2i(face_px, face_px):
			(svp as SubViewport).size = Vector2i(face_px, face_px)
	_lut_tex = _make_lut(_lens)
	_mat.set_shader_parameter("lut", _lut_tex)
	_mat.set_shader_parameter("out_size", Vector2(_out_size))
	_mat.set_shader_parameter("f", _lens.f)
	_mat.set_shader_parameter("c", Vector2(_lens.cx, _lens.cy))
	_mat.set_shader_parameter("rd_max", _lens.lut_rd_max())
	_mat.set_shader_parameter("supersample", bool(_opts.get("supersample", true)))
	_mat.set_shader_parameter("has_back", bool(_plan["back_face"]))
	_mat.set_shader_parameter("face_tan_out", RealCamCube.tan_outer())
	_mat.set_shader_parameter("face_tan_in", RealCamCube.tan_inner())
	_mat.set_shader_parameter("face_f", float(_plan["face_f_o"]))
	var names := ["face_front", "face_left", "face_right", "face_up", "face_down", "face_back"]
	for i in _face_svps.size():
		_mat.set_shader_parameter(names[i], (_face_svps[i] as SubViewport).get_texture())
	_push_look()


## The camera, the overscan size and the shader's lens uniforms from the
## current plan (after a lens, density or size change).
func _apply_plan() -> void:
	if _cube:
		_apply_cube_plan()
		return
	_cam.near = _lens.near
	_cam.far = _lens.far
	if _remap:
		var wo := int(_plan["wo"])
		var ho := int(_plan["ho"])
		if _over_svp.size != Vector2i(wo, ho):
			_over_svp.size = Vector2i(wo, ho)
		_cam.keep_aspect = Camera3D.KEEP_HEIGHT
		_cam.fov = clampf(float(_plan["fov_v_deg"]), 1.0, 179.0)
		_lut_tex = _make_lut(_lens)
		_mat.set_shader_parameter("lut", _lut_tex)
		_mat.set_shader_parameter("overscan", _over_svp.get_texture())
		_mat.set_shader_parameter("out_size", Vector2(_out_size))
		_mat.set_shader_parameter("f", _lens.f)
		_mat.set_shader_parameter("c", Vector2(_lens.cx, _lens.cy))
		_mat.set_shader_parameter("f_o", float(_plan["f_o"]))
		_mat.set_shader_parameter("overscan_size", Vector2(float(wo), float(ho)))
		_mat.set_shader_parameter("rd_max", _lens.lut_rd_max())
		_mat.set_shader_parameter("supersample", bool(_opts.get("supersample", true)))
		_push_look()
	else:
		if _over_svp.size != _out_size:
			_over_svp.size = _out_size
		_cam.keep_aspect = Camera3D.KEEP_WIDTH
		var fr := _lens.frustum_for_pinhole(_lens.near)
		_cam.set_frustum(float(fr["size"]), fr["offset"] as Vector2, _lens.near, _lens.far)
		# Unused by a frustum projection, but the export's culling and the
		# crowd read it: the plain vertical field of view.
		_cam.fov = clampf(rad_to_deg(2.0 * atan(float(_out_size.y) / (2.0 * _lens.f))), 1.0, 179.0)


## Vignette and colour uniforms from the record (cheap; every set_record).
func _push_look() -> void:
	if _mat == null:
		return
	var vig: Array = (_rec["vignette"] as Dictionary)["v"]
	var col: Dictionary = _rec["color"]
	var gains := RealCamColor.wb_gains(float(col["wb_temp_k"]), float(col["wb_tint"]))
	_mat.set_shader_parameter("v1", float(vig[0]))
	_mat.set_shader_parameter("v2", float(vig[1]))
	_mat.set_shader_parameter("v3", float(vig[2]))
	_mat.set_shader_parameter("exposure", float(col["exposure_ev"]))
	_mat.set_shader_parameter("wb_gain", Vector3(gains.r, gains.g, gains.b))
	_mat.set_shader_parameter("saturation", float(col["saturation"]))


## theta by r_d, 1024 float32 samples in a 1024 x 1 FORMAT_RF image.
static func _make_lut(lens_in: CameraLens) -> ImageTexture:
	var samples := lens_in.lut(CameraLens.LUT_N)
	var img := Image.create_from_data(CameraLens.LUT_N, 1, false, Image.FORMAT_RF, samples.to_byte_array())
	return ImageTexture.create_from_image(img)


func _apply_active() -> void:
	var mode := SubViewport.UPDATE_ALWAYS if _active else SubViewport.UPDATE_DISABLED
	if is_instance_valid(_lens_svp):
		_lens_svp.render_target_update_mode = mode
	if _cube:
		for svp in _face_svps:
			if is_instance_valid(svp):
				(svp as SubViewport).render_target_update_mode = mode
	elif is_instance_valid(_over_svp):
		_over_svp.render_target_update_mode = mode


# -- Free ----------------------------------------------------------------------------------------

## Take the overlay layers off the viewport that is about to be freed (they are
## re-added to the new one by _build).
func _free_nodes_keep_overlays() -> void:
	for layer in _overlays:
		if is_instance_valid(layer) and (layer as CanvasLayer).get_parent() != null:
			(layer as CanvasLayer).get_parent().remove_child(layer)
	_free_nodes()


func _free_nodes() -> void:
	if is_instance_valid(_lens_svp):
		_lens_svp.queue_free()
	if is_instance_valid(_over_svp) and _over_svp.get_parent() == self:
		_over_svp.queue_free()
	# The cube faces are children of the lens viewport and go with it.
	_lens_svp = null
	_over_svp = null
	_cam = null
	_face_svps = []
	_face_cams = []
	_cube_attrs = null
	_rect = null
	_mat = null
	_lut_tex = null
