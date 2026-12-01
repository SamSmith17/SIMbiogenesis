class_name DisplayBuilder
extends RefCounted

## F-032 Display Lab, Phase 2a: one screen or projector as a placed model
## (ModelCatalog id `displaylab_display`, record key `display_spec`).
##
## Frame (the model's local space): the origin is on the ground under the
## middle of the body; nothing is drawn below y = 0.
##   - A PANEL faces +Z: its lit face is the `Screen` MeshInstance3D, a quad
##     of exactly DisplaySpec.panel_size_m, on a bezel box, on a stand (two
##     feet for a TV, a pedestal for a monitor) or a wall bracket by `mount`.
##   - A PROJECTOR throws along -Z (the projector frame of DisplayThrow:
##     forward -Z, up +Y). Its LENS POINT is `lens_local(spec)`: the tip of the
##     barrel on the front face, or the window on top of an ultra-short-throw
##     body.
## Metas on the root: display_kind, display_screen (the Screen's node name, ""
## for a projector), display_screen_centre, display_screen_size,
## display_lens (the lens point, projectors), display_pattern.
##
## Built from Godot primitive meshes (BoxMesh, CylinderMesh, QuadMesh): no
## hand-wound triangles. The patch mesh below is the one hand-built mesh; its
## triangles are CLOCKWISE seen from the projector (Godot's front face).
##
## Lit state is one function, `apply_state`, used by the placed prop's runtime
## (DisplayLabRuntime) and by the designer's studio, so the two cannot differ.
## Pure of autoloads (the selftest builds every catalog row under --script).

const MODEL_ID := "displaylab_display"
const SCREEN_NODE := "Screen"
const LENS_NODE := "Lens"
const LIGHT_NODE := "DisplayLight"
const SCREEN_SHADER_PATH := "res://scenes/ui/displaylab/display_screen.gdshader"
const PATCH_SHADER_PATH := "res://scenes/ui/displaylab/display_patch.gdshader"
## The Screen quad stands this far proud of the bezel box.
const SCREEN_PROUD_M := 0.0015
## The patch lies this far off the surface it lands on.
const PATCH_OFFSET_M := 0.005
const PATCH_COLS := 8
const PATCH_ROWS := 6
## Lights fade out with distance like the J studio's (PlacedStringLight).
const DEFAULT_FADE_M := 90.0
## Packing estimates: a boxed panel weighs about 0.3 kg per diagonal inch, a
## boxed projector about 8 kg (a pico about 1.2 kg).
const PANEL_KG_PER_IN := 0.3
const PROJECTOR_KG := 8.0
const PICO_KG := 1.2

const C_BEZEL := Color(0.05, 0.05, 0.06)
const C_STAND := Color(0.10, 0.10, 0.11)
const C_BODY_LIGHT := Color(0.86, 0.87, 0.88)
const C_BODY_DARK := Color(0.12, 0.12, 0.13)
const C_LENS := Color(0.02, 0.02, 0.03)

static var _mats: Dictionary = {}
static var _shaders: Dictionary = {}


# ---------------------------------------------------------------------------
# Dimensions (pure)
# ---------------------------------------------------------------------------

static func is_projector(spec: Dictionary) -> bool:
	return str(spec.get("kind", "panel")) == "projector"


## A panel's parts in metres: {w, h (the lit face), bezel, thick, stand_h,
## bottom_y (the body's underside), centre (the screen's middle), mount}.
static func panel_dims(spec: Dictionary) -> Dictionary:
	var s := DisplaySpec.resolve(spec)
	var size := DisplaySpec.panel_size_m(s)
	var bezel := clampf(0.006 + 0.008 * size.x, 0.004, 0.03)
	var thick := clampf(0.012 + 0.03 * size.x, 0.012, 0.09)
	var mount := str(s.get("mount", "stand"))
	var stand_h := 0.0
	if mount == "stand" or mount == "floor":
		stand_h = clampf(0.03 + 0.05 * size.x, 0.03, 0.12)
	var body_h := size.y + 2.0 * bezel
	return {
		"w": size.x, "h": size.y, "bezel": bezel, "thick": thick, "stand_h": stand_h,
		"bottom_y": stand_h, "mount": mount,
		"centre": Vector3(0.0, stand_h + body_h * 0.5, thick * 0.5 + SCREEN_PROUD_M),
		"diag_in": float((s["panel"] as Dictionary)["diag_in"]),
	}


## A projector's parts: {style "ust" | "std" | "pico", body (Vector3 w, h, d),
## feet_h, lens (Vector3), mount}.
static func projector_dims(spec: Dictionary) -> Dictionary:
	var s := DisplaySpec.resolve(spec)
	var pj: Dictionary = s.get("projector", {}) as Dictionary
	var tr := float(pj.get("throw_ratio", 0.25))
	var lm := float(pj.get("lumens", 0.0))
	var style := "std"
	var body := Vector3(0.33, 0.12, 0.27)
	if lm < 1000.0:
		style = "pico"
		body = Vector3(0.13, 0.045, 0.13)
	elif tr < 0.4:
		style = "ust"
		body = Vector3(0.52, 0.12, 0.34)
	var feet_h := 0.012 if style != "pico" else 0.006
	var lens := Vector3.ZERO
	if style == "ust":
		# The window on top, toward the wall side: the light leaves upward and
		# forward, clear of the body.
		lens = Vector3(0.0, feet_h + body.y + 0.014, -body.z * 0.5 + 0.09)
	else:
		lens = Vector3(0.0, feet_h + body.y * 0.55, -body.z * 0.5 - 0.02)
	return {"style": style, "body": body, "feet_h": feet_h, "lens": lens, "mount": str(s.get("mount", "stand"))}


## The lens point in the model's frame (projectors); the screen's middle for a
## panel.
static func lens_local(spec: Dictionary) -> Vector3:
	if is_projector(spec):
		return projector_dims(spec)["lens"] as Vector3
	return panel_dims(spec)["centre"] as Vector3


## The pattern a spec shows (its feed when that is a pattern, else the bars).
static func pattern_of(spec: Dictionary) -> String:
	var feed: Variant = spec.get("feed")
	if feed is Dictionary and str((feed as Dictionary).get("kind", "pattern")) == "pattern":
		return DisplayPatterns.normalize(str((feed as Dictionary).get("id", "bars")))
	return "bars"


## Shipping box (estimates): the panel in its carton on edge, or the
## projector in its box.
static func packed_spec(spec: Dictionary) -> Dictionary:
	var s := DisplaySpec.resolve(spec)
	if is_projector(s):
		var pd := projector_dims(s)
		var b: Vector3 = pd["body"]
		return {
			"w_m": b.x + 0.12, "d_m": b.z + 0.12, "h_m": b.y + 0.12,
			"mass_kg": PICO_KG if str(pd["style"]) == "pico" else PROJECTOR_KG,
			"form": "crate", "this_side_up": true, "source": "estimated",
			"label": str(s.get("name", "Projector")),
		}
	var d := panel_dims(s)
	return {
		"w_m": float(d["w"]) + 2.0 * float(d["bezel"]) + 0.10,
		"d_m": float(d["thick"]) + 0.14,
		"h_m": float(d["h"]) + 2.0 * float(d["bezel"]) + 0.12,
		"mass_kg": maxf(PANEL_KG_PER_IN * float(d["diag_in"]), 0.3),
		"form": "crate", "this_side_up": true, "source": "estimated",
		"label": str(s.get("name", "Screen")),
	}


# ---------------------------------------------------------------------------
# The model
# ---------------------------------------------------------------------------

## Build the model. opts: {lit: bool} draws the picture at full brightness
## straight away (the designer's studio); a placed prop starts dark and its
## runtime lights it.
static func build_node(spec: Dictionary, node_name: String = "Display", opts: Dictionary = {}) -> Node3D:
	var s := DisplaySpec.resolve(spec)
	var root := Node3D.new()
	root.name = node_name
	root.set_meta("display_kind", str(s["kind"]))
	root.set_meta("display_pattern", pattern_of(s))
	root.set_meta("display_spec_key", DisplaySpec.key_of(s))
	if is_projector(s):
		_build_projector(root, s)
	else:
		_build_panel(root, s)
	if bool(opts.get("lit", false)):
		apply_state(root, s, true, 1.0)
	return root


static func _build_panel(root: Node3D, s: Dictionary) -> void:
	var d := panel_dims(s)
	var w := float(d["w"])
	var h := float(d["h"])
	var bz := float(d["bezel"])
	var th := float(d["thick"])
	var centre: Vector3 = d["centre"]
	var body_c := Vector3(0.0, centre.y, 0.0)
	root.add_child(_box("Body", Vector3(w + 2.0 * bz, h + 2.0 * bz, th), body_c, _mat(C_BEZEL, 0.45)))
	var screen := MeshInstance3D.new()
	screen.name = SCREEN_NODE
	var qm := QuadMesh.new()
	qm.size = Vector2(w, h)
	screen.mesh = qm
	screen.position = centre
	screen.material_override = screen_material(pattern_of(s))
	screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	screen.set_meta("skip_prop_collision", true)
	root.add_child(screen)
	var mount := str(d["mount"])
	var stand_h := float(d["stand_h"])
	var stand := _mat(C_STAND, 0.6)
	if stand_h > 0.0:
		if float(d["diag_in"]) >= 40.0:
			# A TV's two feet.
			var foot_d := clampf(0.22 * w, 0.18, 0.34)
			for sx in [-1.0, 1.0]:
				root.add_child(_box("Foot", Vector3(0.035, stand_h, foot_d),
					Vector3(float(sx) * w * 0.36, stand_h * 0.5, 0.0), stand))
		else:
			# A monitor's pedestal: a base plate and a neck behind the panel.
			var base_w := clampf(0.42 * w, 0.06, 0.30)
			var base_d := clampf(0.36 * w, 0.05, 0.22)
			root.add_child(_box("Base", Vector3(base_w, 0.012, base_d), Vector3(0.0, 0.006, -th * 0.5), stand))
			var neck_h := stand_h + h * 0.35
			root.add_child(_box("Neck", Vector3(clampf(0.10 * w, 0.02, 0.06), neck_h, 0.02),
				Vector3(0.0, neck_h * 0.5, -th * 0.5 - 0.01), stand))
	else:
		# A wall bracket on the back (the prop is raised onto its wall with the
		# prop editor; a "ceiling" mount gets a pole instead).
		root.add_child(_box("Bracket", Vector3(clampf(0.30 * w, 0.04, 0.5), clampf(0.30 * h, 0.03, 0.4), 0.025),
			Vector3(0.0, centre.y, -th * 0.5 - 0.0125), stand))
		if mount == "ceiling":
			var pole := _cyl("Pole", 0.015, 0.35, stand)
			pole.position = Vector3(0.0, centre.y + (h + 2.0 * bz) * 0.5 + 0.175, -th * 0.5 - 0.0125)
			root.add_child(pole)
	root.set_meta("display_screen", SCREEN_NODE)
	root.set_meta("display_screen_centre", centre)
	root.set_meta("display_screen_size", Vector2(w, h))


static func _build_projector(root: Node3D, s: Dictionary) -> void:
	var d := projector_dims(s)
	var b: Vector3 = d["body"]
	var feet_h := float(d["feet_h"])
	var lens: Vector3 = d["lens"]
	var style := str(d["style"])
	var shell := _mat(C_BODY_DARK if style == "pico" else C_BODY_LIGHT, 0.5)
	var dark := _mat(C_STAND, 0.6)
	root.add_child(_box("Body", b, Vector3(0.0, feet_h + b.y * 0.5, 0.0), shell))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var foot := _cyl("Foot", minf(0.012, b.x * 0.06), feet_h, dark)
			foot.position = Vector3(float(sx) * b.x * 0.4, feet_h * 0.5, float(sz) * b.z * 0.38)
			root.add_child(foot)
	var lens_r := clampf(b.y * 0.26, 0.008, 0.032)
	if style == "ust":
		# A dark sloped window on top with the lens under it.
		var win := _box("Window", Vector3(b.x * 0.34, 0.014, 0.11), Vector3(lens.x, feet_h + b.y + 0.007, lens.z), dark)
		root.add_child(win)
	else:
		var barrel := _cyl("Barrel", lens_r * 1.25, 0.03, dark)
		barrel.rotation = Vector3(PI * 0.5, 0.0, 0.0)
		barrel.position = Vector3(lens.x, lens.y, lens.z + 0.015)
		root.add_child(barrel)
	# The lens: a small disc that glows while the projector is on.
	var glass := MeshInstance3D.new()
	glass.name = LENS_NODE
	var cm := CylinderMesh.new()
	cm.top_radius = lens_r
	cm.bottom_radius = lens_r
	cm.height = 0.004
	cm.radial_segments = 16
	cm.rings = 1
	glass.mesh = cm
	var lm := StandardMaterial3D.new()
	lm.albedo_color = C_LENS
	lm.roughness = 0.1
	lm.emission_enabled = true
	lm.emission = Color(1.0, 0.97, 0.9)
	lm.emission_energy_multiplier = 0.0
	glass.material_override = lm
	glass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	glass.set_meta("skip_prop_collision", true)
	if style == "ust":
		glass.position = Vector3(lens.x, lens.y - 0.004, lens.z)
	else:
		glass.rotation = Vector3(PI * 0.5, 0.0, 0.0)
		glass.position = Vector3(lens.x, lens.y, lens.z + 0.001)
	root.add_child(glass)
	if str(d["mount"]) == "ceiling":
		var pole := _cyl("Pole", 0.015, 0.30, dark)
		pole.position = Vector3(0.0, feet_h + b.y + 0.15, b.z * 0.2)
		root.add_child(pole)
		root.add_child(_box("Plate", Vector3(0.14, 0.008, 0.14), Vector3(0.0, feet_h + b.y + 0.304, b.z * 0.2), dark))
	root.set_meta("display_screen", "")
	root.set_meta("display_lens", lens)


static func _box(node_name: String, size: Vector3, at: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = at
	mi.material_override = mat
	return mi


static func _cyl(node_name: String, r: float, h: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r
	cm.height = h
	cm.radial_segments = 12
	cm.rings = 1
	mi.mesh = cm
	mi.material_override = mat
	return mi


static func _mat(c: Color, rough: float) -> StandardMaterial3D:
	var key := "%s|%.2f" % [c.to_html(false), rough]
	if _mats.has(key):
		return _mats[key] as StandardMaterial3D
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	_mats[key] = m
	return m


static func _shader(path: String) -> Shader:
	if _shaders.has(path):
		return _shaders[path] as Shader
	var sh := load(path) as Shader
	_shaders[path] = sh
	return sh


## A fresh screen material (one per display), dark until `apply_state`.
static func screen_material(pattern: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _shader(SCREEN_SHADER_PATH)
	m.set_shader_parameter("tex", DisplayPatterns.texture(pattern))
	m.set_shader_parameter("energy", 0.0)
	return m


## A fresh patch material for a projector's picture.
static func patch_material(pattern: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _shader(PATCH_SHADER_PATH)
	m.set_shader_parameter("tex", DisplayPatterns.texture(pattern))
	m.set_shader_parameter("gain", 0.0)
	return m


# ---------------------------------------------------------------------------
# Light and lit state
# ---------------------------------------------------------------------------

## The model's one light, placed in the MODEL's frame, switched off (energy
## 0) until `apply_state`. A panel gets an OmniLight3D in front of its
## screen; a projector a SpotLight3D at its lens whose cone just holds the
## off-axis frustum. Both fade out with distance. Add it under the model root.
static func make_light(spec: Dictionary) -> Light3D:
	var s := DisplaySpec.resolve(spec)
	var light: Light3D = null
	if is_projector(s):
		var sp := SpotLight3D.new()
		var cone := DisplayThrow.cone_of(s)
		var axis: Vector3 = cone["axis"]
		sp.position = lens_local(s)
		# A light shines along its own -Z: turn -Z onto the cone's axis.
		var up := Vector3.UP if absf(axis.dot(Vector3.UP)) < 0.98 else Vector3.BACK
		sp.basis = Basis.looking_at(axis, up)
		sp.spot_angle = clampf(float(cone["half_angle_deg"]) + 1.0, 5.0, 89.0)
		# Soft toward the rim: it is the room's bounce light, the patch is the
		# picture.
		sp.spot_angle_attenuation = 2.0
		sp.spot_range = DisplayPhoto.light_range_m(DisplaySpec.lumens_at(s, 1.0)) * 1.6
		sp.spot_attenuation = 1.0
		sp.shadow_enabled = true
		light = sp
	else:
		var om := OmniLight3D.new()
		var d := panel_dims(s)
		var centre: Vector3 = d["centre"]
		om.position = centre + Vector3(0.0, 0.0, clampf(0.35 * float(d["h"]), 0.08, 0.5))
		om.omni_range = DisplayPhoto.light_range_m(DisplaySpec.panel_lumens(s, 1.0))
		om.omni_attenuation = 1.0
		om.shadow_enabled = false
		light = om
	light.name = LIGHT_NODE
	light.light_energy = 0.0
	light.visible = false
	# No specular: the light sits a hand's width in front of a glossy screen
	# (or behind a projector lens facing a glossy wall), and its highlight drew
	# a white hot spot in the middle of every picture.
	light.light_specular = 0.0
	light.distance_fade_enabled = true
	light.distance_fade_begin = DEFAULT_FADE_M * 0.75
	light.distance_fade_length = DEFAULT_FADE_M * 0.25
	light.distance_fade_shadow = DEFAULT_FADE_M * 0.5
	return light


## The lumens that light the room at brightness b: a panel's flux or a
## projector's output, times the picture's mean level.
static func room_lumens(spec: Dictionary) -> float:
	var s := DisplaySpec.resolve(spec)
	var b := float(s.get("brightness", 1.0))
	var apl := DisplayPatterns.mean_luma(pattern_of(s))
	if is_projector(s):
		return DisplaySpec.lumens_at(s, b) * apl
	return DisplaySpec.panel_lumens(s, b) * apl


## Set everything that shows whether the display is lit: the screen's
## emission (panel), the lens glow (projector) and the light under `root`
## named DisplayLight when there is one. `night` 0..1 (the time-of-day
## exposure). `feed_tex` is a live feed's texture (DisplayFeedBus) shown in
## place of the pattern; null = the spec's test pattern. Returns {screen_energy,
## light_energy}.
static func apply_state(root: Node3D, spec: Dictionary, on: bool, night: float, feed_tex: Texture2D = null) -> Dictionary:
	var s := DisplaySpec.resolve(spec)
	var b := float(s.get("brightness", 1.0))
	var se := 0.0
	var le := 0.0
	if on:
		le = DisplayPhoto.light_energy(room_lumens(s))
		if not is_projector(s):
			se = DisplayPhoto.screen_energy(float((s["panel"] as Dictionary)["nits"]), b) * DisplayPhoto.screen_exposure(night)
	if root == null:
		return {"screen_energy": se, "light_energy": le}
	var screen := root.get_node_or_null(SCREEN_NODE) as MeshInstance3D
	if screen != null and screen.material_override is ShaderMaterial:
		var sm := screen.material_override as ShaderMaterial
		sm.set_shader_parameter("energy", se)
		sm.set_shader_parameter("tex", feed_tex if feed_tex != null else DisplayPatterns.texture(pattern_of(s)))
	var lens := root.get_node_or_null(LENS_NODE) as MeshInstance3D
	if lens != null and lens.material_override is StandardMaterial3D:
		(lens.material_override as StandardMaterial3D).emission_energy_multiplier = (2.0 + 4.0 * b) if on else 0.0
	var light := root.get_node_or_null(LIGHT_NODE) as Light3D
	if light != null:
		light.light_energy = le
		light.visible = le > 0.0
		var mc := DisplayPatterns.mean_color(pattern_of(s))
		var mx := maxf(maxf(mc.r, mc.g), maxf(mc.b, 0.001))
		# The picture's own hue, pulled halfway to white (a screen full of
		# colour bars lights a room near-white).
		light.light_color = Color(mc.r / mx, mc.g / mx, mc.b / mx).lerp(Color.WHITE, 0.5)
	return {"screen_energy": se, "light_energy": le}


# ---------------------------------------------------------------------------
# The projector's picture on a surface (the patch)
# ---------------------------------------------------------------------------

## A grid of the picture on a flat surface: {cols, rows, points (world,
## (cols + 1) x (rows + 1), row by row from the bottom, left to right as the
## projector sees them), normals, uvs, emit (DisplayPhoto.patch_emission of
## the simplified lux at each point)}. {} when any ray misses the plane.
## `xf` is the LENS transform (see DisplayThrow.patch_corners).
static func patch_grid_on_plane(xf: Transform3D, spec: Dictionary, plane: Plane,
		cols: int = PATCH_COLS, rows: int = PATCH_ROWS) -> Dictionary:
	var s := DisplaySpec.resolve(spec)
	var n := plane.normal.normalized()
	# The normal that faces the lens.
	if plane.distance_to(xf.origin) < 0.0:
		n = -n
	var pts := PackedVector3Array()
	var nrm := PackedVector3Array()
	for j in rows + 1:
		for i in cols + 1:
			var uv := Vector2(-1.0 + 2.0 * float(i) / float(cols), -1.0 + 2.0 * float(j) / float(rows))
			var p: Variant = DisplayThrow.ray_plane(xf, s, uv, plane)
			if p == null:
				return {}
			pts.append(p as Vector3)
			nrm.append(n)
	return finish_patch_grid(xf, s, cols, rows, pts, nrm)


## Fill in a grid's uvs and emission from its points and normals (the
## runtime's physics hits come through here too).
static func finish_patch_grid(xf: Transform3D, spec: Dictionary, cols: int, rows: int,
		pts: PackedVector3Array, nrm: PackedVector3Array) -> Dictionary:
	var lm := DisplaySpec.lumens_at(spec, float(spec.get("brightness", 1.0)))
	var uvs := PackedVector2Array()
	var emit := PackedFloat32Array()
	var k := 0
	for j in rows + 1:
		for i in cols + 1:
			# Texture v runs DOWN the picture; pixel v runs up.
			uvs.append(Vector2(float(i) / float(cols), 1.0 - float(j) / float(rows)))
			emit.append(DisplayPhoto.patch_emission(DisplayThrow.lux_at(xf, spec, lm, pts[k], nrm[k])))
			k += 1
	return {"cols": cols, "rows": rows, "points": pts, "normals": nrm, "uvs": uvs, "emit": emit}


## The grid's four corners: bottom-left, bottom-right, top-right, top-left.
static func patch_grid_corners(grid: Dictionary) -> PackedVector3Array:
	if grid.is_empty():
		return PackedVector3Array()
	var cols := int(grid["cols"])
	var rows := int(grid["rows"])
	var pts: PackedVector3Array = grid["points"]
	var w := cols + 1
	return PackedVector3Array([pts[0], pts[cols], pts[rows * w + cols], pts[rows * w]])


## The patch mesh of a grid: vertices relative to `origin`, PATCH_OFFSET_M
## off the surface along each normal, UV = the picture, UV2.x = emission.
## Triangles are clockwise seen from the projector (Godot's front face).
static func patch_mesh(grid: Dictionary, origin: Vector3) -> ArrayMesh:
	if grid.is_empty():
		return null
	var cols := int(grid["cols"])
	var rows := int(grid["rows"])
	var pts: PackedVector3Array = grid["points"]
	var nrm: PackedVector3Array = grid["normals"]
	var uvs: PackedVector2Array = grid["uvs"]
	var emit: PackedFloat32Array = grid["emit"]
	var verts := PackedVector3Array()
	var uv2 := PackedVector2Array()
	verts.resize(pts.size())
	uv2.resize(pts.size())
	for k in pts.size():
		verts[k] = pts[k] + nrm[k] * PATCH_OFFSET_M - origin
		uv2[k] = Vector2(emit[k], 0.0)
	var idx := PackedInt32Array()
	var w := cols + 1
	for j in rows:
		for i in cols:
			var bl := j * w + i
			var br := bl + 1
			var tl := bl + w
			var tr := tl + 1
			# From the projector: +u is right, +v is up. BL -> TL -> TR turns
			# clockwise, and so does BL -> TR -> BR.
			idx.append_array(PackedInt32Array([bl, tl, tr, bl, tr, br]))
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = nrm
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_TEX_UV2] = uv2
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return mesh
