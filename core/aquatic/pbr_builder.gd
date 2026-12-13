class_name PbrBuilder
extends RefCounted

## Photobioreactors, phototrons and culture ponds as placed models (the
## algae pass, 2026-12-13). Every model is built from primitives into ONE
## MeshInstance3D per material (Kit), in metres, origin on the ground under
## the middle, front +Z. Measures follow real equipment:
##   pbr_tubular     a fence-type tubular reactor: 50 mm borosilicate tubes in
##                   a serpentine, 12 runs a side on a steel frame, a degassing
##                   column and the circulation pump (the Varicon / IGV
##                   tubular reactors: Acién et al. 2012, Biotechnol. Adv.
##                   30:1344; tubes 40-60 mm, loops ~ 4 m);
##   pbr_flat_panel  four vertical acrylic panels 2.4 x 1.2 m, 50 mm light
##                   path, 0.6 m apart, airlift sparger along the bottom
##                   (Tredici & Zittelli 1998, Biotechnol. Bioeng. 57:187);
##   pbr_column      six bubble columns 0.25 m across, 2.2 m tall
##                   (Sánchez Mirón et al. 1999, J. Biotechnol. 70:249);
##   pbr_bag         a frame hung with polyethylene bags 0.3 m across
##                   (the hanging-bag reactors of hatcheries; Trentacoste 2015);
##   phototron_cabinet  an indoor LED culture cabinet: three shelves of 2 L
##                   flasks under LED panels behind a glass door (est);
##   phototron_carboy   a lab rack of 20 L carboys in front of an LED wall (est);
##   culture_raceway an open raceway with a paddlewheel, 6 x 2.4 m, 0.3 m deep
##                   (Borowitzka 1999, J. Biotechnol. 70:313);
##   culture_tray    a shallow lined tray for Azolla or duckweed, 3 x 2 m.
## Every size not cited is an estimate. PbrRuntime (gameplay/) colours the
## culture from the bound graph node and runs the bubbles, the paddle and the
## LEDs.

const MODEL_IDS := ["pbr_tubular", "pbr_flat_panel", "pbr_column", "pbr_bag",
	"phototron_cabinet", "phototron_carboy", "culture_raceway", "culture_tray"]

const LABELS := {
	"pbr_tubular": "Tubular photobioreactor",
	"pbr_flat_panel": "Flat-panel photobioreactor",
	"pbr_column": "Bubble-column photobioreactor",
	"pbr_bag": "Hanging-bag photobioreactor",
	"phototron_cabinet": "Phototron (LED culture cabinet)",
	"phototron_carboy": "Phototron carboy rack",
	"culture_raceway": "Raceway pond (paddlewheel)",
	"culture_tray": "Azolla / duckweed tray",
}

## Overall size [w (x), d (z), h (y)] in metres.
const SIZES := {
	"pbr_tubular": [4.4, 0.9, 2.2],
	"pbr_flat_panel": [2.8, 2.2, 1.6],
	"pbr_column": [1.7, 0.9, 2.65],
	"pbr_bag": [2.6, 0.9, 2.3],
	"phototron_cabinet": [1.2, 0.72, 1.95],
	"phototron_carboy": [1.5, 0.65, 1.85],
	"culture_raceway": [6.4, 2.8, 0.75],
	"culture_tray": [3.2, 2.2, 0.45],
}

## The culture each model grows (the tint, and what a placed model shows
## before it is bound to a node).
const CULTURES := {
	"pbr_tubular": "chlorella", "pbr_flat_panel": "chlorella", "pbr_column": "chlorella",
	"pbr_bag": "chlorella", "phototron_cabinet": "chlorella", "phototron_carboy": "spirulina",
	"culture_raceway": "spirulina", "culture_tray": "azolla",
}

## Models with lamps of their own (the runtime switches them with the node).
const LIT_MODELS := ["phototron_cabinet", "phototron_carboy"]

const CULTURE_SHADER := "res://core/aquatic/pbr_culture.gdshader"


static func is_pbr(model_id: String) -> bool:
	return MODEL_IDS.has(model_id)


## The water-life record a culture stands for (an open tray's mat kind, a
## spirulina culture's blue-green): shader `tint` and `mat_kind`.
static func culture_tint(culture: String) -> float:
	return 1.0 if culture == "spirulina" else 0.0


static func mat_kind_of(culture: String) -> int:
	match AquaticLife.culture_kind(culture):
		AquaticLife.KIND_DUCKWEED: return 1
		AquaticLife.KIND_AZOLLA: return 2
		AquaticLife.KIND_LETTUCE: return 3
	return 2


# --- the kit -------------------------------------------------------------------

class Kit:
	var sts: Dictionary = {}

	func st(key: String) -> SurfaceTool:
		if not sts.has(key):
			var s := SurfaceTool.new()
			s.begin(Mesh.PRIMITIVE_TRIANGLES)
			sts[key] = s
		return sts[key]

	## One triangle, wound so Godot's front face (clockwise) faces `n`.
	func tri(key: String, a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3) -> void:
		var s := st(key)
		var f := (b - a).cross(c - a)
		if f.dot(na + nb + nc) > 0.0:
			var t := b
			b = c
			c = t
			var tn := nb
			nb = nc
			nc = tn
		for pair in [[a, na], [b, nb], [c, nc]]:
			var p: Vector3 = pair[0]
			s.set_normal(pair[1])
			s.set_uv(Vector2(p.x + p.z, p.y))
			s.add_vertex(p)

	func quad(key: String, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, n: Vector3) -> void:
		tri(key, p0, p1, p2, n, n, n)
		tri(key, p0, p2, p3, n, n, n)

	## An axis-aligned box (or turned by `basis` about its centre).
	func box(key: String, c: Vector3, size: Vector3, basis: Basis = Basis.IDENTITY) -> void:
		var h := size * 0.5
		var axes := [basis.x.normalized(), basis.y.normalized(), basis.z.normalized()]
		for ai in 3:
			for sgn: float in [-1.0, 1.0]:
				var n: Vector3 = axes[ai] * sgn
				var u: Vector3 = axes[(ai + 1) % 3]
				var v: Vector3 = axes[(ai + 2) % 3]
				var hu: float = [h.x, h.y, h.z][(ai + 1) % 3]
				var hv: float = [h.x, h.y, h.z][(ai + 2) % 3]
				var hn: float = [h.x, h.y, h.z][ai]
				var fc := c + n * hn
				quad(key, fc - u * hu - v * hv, fc + u * hu - v * hv, fc + u * hu + v * hv, fc - u * hu + v * hv, n)

	## A cylinder from a to b (caps optional).
	func cyl(key: String, a: Vector3, b: Vector3, r: float, segs: int = 12, caps: bool = true) -> void:
		var ax := b - a
		if ax.length() < 1e-5:
			return
		var t := ax.normalized()
		var n0 := t.cross(Vector3.UP if absf(t.y) < 0.95 else Vector3.RIGHT).normalized()
		var b0 := t.cross(n0).normalized()
		for i in segs:
			var a0 := TAU * float(i) / float(segs)
			var a1 := TAU * float(i + 1) / float(segs)
			var d0 := n0 * cos(a0) + b0 * sin(a0)
			var d1 := n0 * cos(a1) + b0 * sin(a1)
			tri(key, a + d0 * r, b + d0 * r, b + d1 * r, d0, d0, d1)
			tri(key, a + d0 * r, b + d1 * r, a + d1 * r, d0, d1, d1)
			if caps:
				tri(key, a, a + d0 * r, a + d1 * r, -t, -t, -t)
				tri(key, b, b + d1 * r, b + d0 * r, t, t, t)

	## A tube swept along a polyline (parallel-transported rings); `caps`
	## closes both ends.
	func sweep(key: String, pts: Array, r: float, segs: int = 12, caps: bool = true) -> void:
		var n := pts.size()
		if n < 2:
			return
		var rings: Array = []
		var tan0: Vector3 = (pts[1] - pts[0]).normalized()
		var nrm := tan0.cross(Vector3.UP if absf(tan0.y) < 0.95 else Vector3.RIGHT).normalized()
		for i in n:
			var tg: Vector3
			if i == 0:
				tg = (pts[1] - pts[0]).normalized()
			elif i == n - 1:
				tg = (pts[n - 1] - pts[n - 2]).normalized()
			else:
				tg = ((pts[i + 1] - pts[i]).normalized() + (pts[i] - pts[i - 1]).normalized()).normalized()
			nrm = (nrm - tg * nrm.dot(tg)).normalized()
			var bn := tg.cross(nrm).normalized()
			var ring: Array = []
			for j in segs:
				var a := TAU * float(j) / float(segs)
				ring.append(nrm * cos(a) + bn * sin(a))
			rings.append([pts[i], ring, tg])
		for i in n - 1:
			var p0: Vector3 = rings[i][0]
			var p1: Vector3 = rings[i + 1][0]
			var r0: Array = rings[i][1]
			var r1: Array = rings[i + 1][1]
			for j in segs:
				var j1 := (j + 1) % segs
				tri(key, p0 + r0[j] * r, p1 + r1[j] * r, p1 + r1[j1] * r, r0[j], r1[j], r1[j1])
				tri(key, p0 + r0[j] * r, p1 + r1[j1] * r, p0 + r0[j1] * r, r0[j], r1[j1], r0[j1])
		if caps:
			for e: int in [0, n - 1]:
				var pc: Vector3 = rings[e][0]
				var rg: Array = rings[e][1]
				var out: Vector3 = rings[e][2] * (-1.0 if e == 0 else 1.0)
				for j in segs:
					var j1 := (j + 1) % segs
					tri(key, pc, pc + rg[j] * r, pc + rg[j1] * r, out, out, out)

	func sphere(key: String, c: Vector3, r: float, segs: int = 10, rings: int = 6) -> void:
		for i in rings:
			var t0 := PI * float(i) / float(rings)
			var t1 := PI * float(i + 1) / float(rings)
			for j in segs:
				var a0 := TAU * float(j) / float(segs)
				var a1 := TAU * float(j + 1) / float(segs)
				var q := func(t: float, a: float) -> Vector3:
					return Vector3(sin(t) * cos(a), cos(t), sin(t) * sin(a))
				var v00: Vector3 = q.call(t0, a0)
				var v01: Vector3 = q.call(t0, a1)
				var v10: Vector3 = q.call(t1, a0)
				var v11: Vector3 = q.call(t1, a1)
				tri(key, c + v00 * r, c + v10 * r, c + v11 * r, v00, v10, v11)
				tri(key, c + v00 * r, c + v11 * r, c + v01 * r, v00, v11, v01)

	## A horizontal polygon (y fixed, facing up or down).
	func flat(key: String, poly: PackedVector2Array, y: float, up: bool = true) -> void:
		var idx := Geometry2D.triangulate_polygon(poly)
		var n := Vector3.UP if up else Vector3.DOWN
		for k in range(0, idx.size(), 3):
			var a := poly[idx[k]]
			var b := poly[idx[k + 1]]
			var c := poly[idx[k + 2]]
			tri(key, Vector3(a.x, y, a.y), Vector3(b.x, y, b.y), Vector3(c.x, y, c.y), n, n, n)

	## Commits each material key as "Mesh_<key>" under `root`.
	func commit(root: Node3D, mats: Dictionary) -> void:
		for key in sts:
			var s: SurfaceTool = sts[key]
			var mesh := s.commit()
			if mesh == null or mesh.get_surface_count() == 0:
				continue
			var mi := MeshInstance3D.new()
			mi.name = "Mesh_%s" % key
			mi.mesh = mesh
			var m: Material = mats.get(key)
			if m != null:
				mi.material_override = m
			if key in ["glass", "film", "culture", "led", "water"]:
				mi.set_meta("skip_prop_collision", true)
			if key in ["glass", "film"]:
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(mi)


# --- materials -----------------------------------------------------------------

static func _std(albedo: Color, rough: float, metal: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	m.roughness = rough
	m.metallic = metal
	return m


static func _glass(alpha: float, tintc: Color = Color(0.86, 0.94, 0.97)) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(tintc.r, tintc.g, tintc.b, alpha)
	m.roughness = 0.04
	m.metallic_specular = 0.8
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


static func materials(model_id: String) -> Dictionary:
	var culture := str(CULTURES.get(model_id, "chlorella"))
	var cm := ShaderMaterial.new()
	cm.shader = load(CULTURE_SHADER)
	cm.set_shader_parameter("tint", culture_tint(culture))
	cm.set_shader_parameter("density", 0.85)
	var mode := 0
	if model_id == "culture_raceway":
		mode = 1
	elif model_id == "culture_tray":
		mode = 2
		cm.set_shader_parameter("mat_kind", mat_kind_of(culture))
	cm.set_shader_parameter("mode", mode)
	cm.set_shader_parameter("flow_x", 1.0 if model_id == "pbr_tubular" else 0.0)
	var led := StandardMaterial3D.new()
	led.albedo_color = Color(0.95, 0.9, 1.0)
	led.emission_enabled = true
	led.emission = Color(1.0, 0.78, 0.92)
	led.emission_energy_multiplier = 2.4
	return {
		"steel": _std(Color(0.62, 0.64, 0.66), 0.42, 0.55),
		"white": _std(Color(0.88, 0.89, 0.88), 0.5),
		"dark": _std(Color(0.12, 0.13, 0.14), 0.6),
		"blue": _std(Color(0.10, 0.30, 0.62), 0.45, 0.2),
		"liner": _std(Color(0.10, 0.11, 0.12), 0.75),
		"concrete": _std(Color(0.58, 0.57, 0.54), 0.9),
		"yellow": _std(Color(0.85, 0.68, 0.12), 0.5),
		"glass": _glass(0.14),
		"film": _glass(0.28, Color(0.92, 0.95, 0.93)),
		"culture": cm,
		"led": led,
	}


# --- models --------------------------------------------------------------------

## The placed model (ModelRoot child of a PlacedProp). Metas: pbr_model,
## pbr_culture_mat (the ShaderMaterial PbrRuntime drives), pbr_lit.
static func build_node(model_id: String) -> Node3D:
	var root := Node3D.new()
	root.name = "PbrModel"
	var k := Kit.new()
	match model_id:
		"pbr_tubular": _tubular(k)
		"pbr_flat_panel": _flat_panel(k)
		"pbr_column": _column(k)
		"pbr_bag": _bag(k)
		"phototron_cabinet": _cabinet(k)
		"phototron_carboy": _carboy(k)
		"culture_raceway": _raceway(k, root)
		"culture_tray": _tray(k)
		_: _flat_panel(k)
	var mats := materials(model_id)
	k.commit(root, mats)
	root.set_meta("pbr_model", model_id)
	root.set_meta("pbr_culture_mat", mats["culture"])
	root.set_meta("pbr_led_mat", mats["led"])
	root.set_meta("pbr_lit", LIT_MODELS.has(model_id))
	if LIT_MODELS.has(model_id):
		var sz: Array = SIZES[model_id]
		var lamp := OmniLight3D.new()
		lamp.name = "GrowLight"
		lamp.light_color = Color(1.0, 0.82, 0.94)
		lamp.light_energy = 1.2
		lamp.omni_range = 1.6
		lamp.shadow_enabled = false
		lamp.distance_fade_enabled = true
		lamp.distance_fade_begin = 40.0
		lamp.distance_fade_length = 10.0
		lamp.position = Vector3(0.0, float(sz[2]) * 0.55, 0.15)
		root.add_child(lamp)
	return root


## A steel frame of square tube: posts at the corners and rails at `ys`.
static func _frame(k: Kit, w: float, d: float, h: float, ys: Array, t: float = 0.04) -> void:
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			k.box("steel", Vector3(sx * (w * 0.5 - t * 0.5), h * 0.5, sz * (d * 0.5 - t * 0.5)), Vector3(t, h, t))
	for y: float in ys:
		for sz: float in [-1.0, 1.0]:
			k.box("steel", Vector3(0, y, sz * (d * 0.5 - t * 0.5)), Vector3(w, t, t))
		for sx: float in [-1.0, 1.0]:
			k.box("steel", Vector3(sx * (w * 0.5 - t * 0.5), y, 0), Vector3(t, t, d))


## A pump on a base plate: motor, volute, pipe stubs (est sizes).
static func _pump(k: Kit, at: Vector3, facing_x: float = 1.0) -> void:
	k.box("dark", at + Vector3(0, 0.03, 0), Vector3(0.42, 0.06, 0.24))
	k.cyl("blue", at + Vector3(-0.16 * facing_x, 0.17, 0), at + Vector3(0.08 * facing_x, 0.17, 0), 0.09, 16)
	k.cyl("dark", at + Vector3(0.08 * facing_x, 0.17, 0), at + Vector3(0.16 * facing_x, 0.17, 0), 0.11, 16)
	k.cyl("dark", at + Vector3(0.12 * facing_x, 0.28, 0), at + Vector3(0.12 * facing_x, 0.42, 0), 0.03, 10)
	k.box("dark", at + Vector3(-0.16 * facing_x, 0.30, 0), Vector3(0.1, 0.06, 0.12))


static func _tubular(k: Kit) -> void:
	var w := 4.4
	var d := 0.9
	var runs := 12
	var y0 := 0.35
	var gap := 0.13
	var r := 0.026   # 52 mm OD borosilicate
	var x0 := -w * 0.5 + 0.35
	var x1 := w * 0.5 - 0.55
	_frame(k, w - 0.2, d, y0 + gap * runs + 0.15, [0.15, y0 + gap * runs + 0.1], 0.05)
	for side: float in [-1.0, 1.0]:
		var z := side * 0.22
		var path: Array = []
		for i in runs:
			var y := y0 + gap * float(i)
			var a := Vector3(x0, y, z)
			var b := Vector3(x1, y, z)
			if i % 2 == 1:
				var t := a
				a = b
				b = t
			if path.is_empty():
				path.append(a)
			path.append(b)
			if i < runs - 1:
				# U-bend to the next run (a half circle in the frame's plane).
				var cx := b.x
				var dir := 1.0 if i % 2 == 0 else -1.0
				for s in range(1, 9):
					var ang := PI * float(s) / 8.0
					path.append(Vector3(cx + dir * sin(ang) * gap * 0.5, y + gap * 0.5 - cos(ang) * gap * 0.5, z))
		k.sweep("glass", path, r, 14, true)
		k.sweep("culture", path, r * 0.86, 10, true)
		# Tube clamps on the frame's uprights every metre.
		for xi: float in [-1.2, 0.0, 1.2]:
			k.box("steel", Vector3(xi, y0 + gap * runs * 0.5, z - side * 0.04), Vector3(0.04, gap * runs + 0.1, 0.02))
	# Degassing column at the +x end, with its culture and headspace.
	var cx2 := w * 0.5 - 0.22
	k.cyl("glass", Vector3(cx2, 0.15, 0), Vector3(cx2, 2.15, 0), 0.12, 20)
	k.cyl("culture", Vector3(cx2, 0.17, 0), Vector3(cx2, 1.85, 0), 0.11, 16)
	k.cyl("steel", Vector3(cx2, 2.15, 0), Vector3(cx2, 2.2, 0), 0.13, 20)
	k.cyl("steel", Vector3(cx2, 0.1, 0), Vector3(cx2, 0.15, 0), 0.14, 20)
	# The manifold from the column to both tube lines.
	k.cyl("steel", Vector3(cx2 - 0.1, 0.35, -0.22), Vector3(cx2 - 0.1, 0.35, 0.22), 0.03, 10)
	k.cyl("steel", Vector3(x1 + 0.05, y0 + gap * (runs - 1), -0.24), Vector3(cx2 - 0.1, 1.7, -0.02), 0.025, 10)
	k.cyl("steel", Vector3(x1 + 0.05, y0 + gap * (runs - 1), 0.24), Vector3(cx2 - 0.1, 1.7, 0.02), 0.025, 10)
	_pump(k, Vector3(cx2 - 0.15, 0.0, 0.62), -1.0)
	# Control box on the frame.
	k.box("white", Vector3(-w * 0.5 + 0.3, 1.2, 0.5), Vector3(0.36, 0.46, 0.18))
	k.box("dark", Vector3(-w * 0.5 + 0.3, 1.28, 0.595), Vector3(0.18, 0.1, 0.01))
	# Feet.
	for sx: float in [-1.0, 1.0]:
		k.box("steel", Vector3(sx * (w * 0.5 - 0.15), 0.01, 0), Vector3(0.2, 0.02, d + 0.1))


static func _flat_panel(k: Kit) -> void:
	var n := 4
	var pw := 2.4
	var ph := 1.2
	var t := 0.05     # light path (Tredici & Zittelli 1998: 1.3-17 cm; 5 cm here)
	var gap := 0.6
	var base := 0.25
	var z0 := -gap * float(n - 1) * 0.5
	for i in n:
		var z := z0 + gap * float(i)
		# Acrylic walls, culture to 92 %, a steel edge frame.
		k.box("glass", Vector3(0, base + ph * 0.5, z), Vector3(pw, ph, t + 0.01))
		k.box("culture", Vector3(0, base + ph * 0.46, z), Vector3(pw - 0.04, ph * 0.9, t - 0.008))
		for sx: float in [-1.0, 1.0]:
			k.box("steel", Vector3(sx * (pw * 0.5 + 0.02), base + ph * 0.5, z), Vector3(0.04, ph + 0.04, t + 0.04))
		k.box("steel", Vector3(0, base - 0.02, z), Vector3(pw + 0.08, 0.04, t + 0.06))
		k.box("steel", Vector3(0, base + ph + 0.02, z), Vector3(pw + 0.08, 0.04, t + 0.06))
		# Legs to the ground.
		for sx: float in [-1.0, 1.0]:
			k.box("steel", Vector3(sx * (pw * 0.5 - 0.1), base * 0.5, z), Vector3(0.04, base, 0.04))
			k.box("steel", Vector3(sx * (pw * 0.5 - 0.1), 0.01, z), Vector3(0.06, 0.02, 0.5))
		# Sparger air line along the bottom, the harvest valve.
		k.cyl("dark", Vector3(-pw * 0.5, base + 0.04, z), Vector3(pw * 0.5, base + 0.04, z), 0.008, 6)
		k.cyl("dark", Vector3(pw * 0.5 + 0.02, base + 0.1, z), Vector3(pw * 0.5 + 0.12, base + 0.1, z), 0.015, 8)
	# Air header across the panels and the blower.
	k.cyl("dark", Vector3(-pw * 0.5 - 0.1, base + 0.08, z0 - 0.1), Vector3(-pw * 0.5 - 0.1, base + 0.08, -z0 + 0.1), 0.02, 8)
	k.box("white", Vector3(-pw * 0.5 - 0.15, 0.2, -z0 + 0.35), Vector3(0.3, 0.4, 0.3))
	k.cyl("dark", Vector3(-pw * 0.5 - 0.15, 0.4, -z0 + 0.35), Vector3(-pw * 0.5 - 0.15, 0.48, -z0 + 0.35), 0.06, 12)


static func _column(k: Kit) -> void:
	var r := 0.125
	var h := 2.2
	var base := 0.2
	var xs := [-0.55, 0.0, 0.55]
	var zs := [-0.2, 0.2]
	k.box("steel", Vector3(0, base * 0.5, 0), Vector3(1.6, 0.05, 0.8))
	_frame(k, 1.6, 0.8, base, [0.02], 0.05)
	for x: float in xs:
		for z: float in zs:
			var c := Vector3(x, base, z)
			k.cyl("glass", c, c + Vector3(0, h, 0), r, 22)
			k.cyl("culture", c + Vector3(0, 0.02, 0), c + Vector3(0, h * 0.9, 0), r - 0.006, 18)
			k.cyl("dark", c + Vector3(0, -0.02, 0), c + Vector3(0, 0.05, 0), r + 0.015, 22)
			k.cyl("dark", c + Vector3(0, h - 0.02, 0), c + Vector3(0, h + 0.05, 0), r + 0.012, 22)
			# Air line down into the column from the top.
			k.cyl("dark", c + Vector3(0.05, h + 0.05, 0), c + Vector3(0.05, h + 0.18, 0), 0.006, 6)
	# The column's top tie rail and the air header.
	k.box("steel", Vector3(0, base + h + 0.2, 0), Vector3(1.6, 0.04, 0.04))
	for x: float in [-0.78, 0.78]:
		k.box("steel", Vector3(x, (base + h + 0.2) * 0.5, 0), Vector3(0.04, base + h + 0.2, 0.04))
	k.cyl("dark", Vector3(-0.7, base + h + 0.18, 0.04), Vector3(0.7, base + h + 0.18, 0.04), 0.012, 8)
	k.box("white", Vector3(0.62, 0.5, 0.36), Vector3(0.26, 0.3, 0.16))


static func _bag(k: Kit) -> void:
	var w := 2.4
	var h := 2.25
	var d := 0.8
	# A goalpost frame: two A-legs and a top beam.
	for sx: float in [-1.0, 1.0]:
		var x := sx * (w * 0.5)
		k.cyl("steel", Vector3(x, 0, -d * 0.5), Vector3(x, h, 0), 0.025, 10)
		k.cyl("steel", Vector3(x, 0, d * 0.5), Vector3(x, h, 0), 0.025, 10)
	k.cyl("steel", Vector3(-w * 0.5, h, 0), Vector3(w * 0.5, h, 0), 0.03, 10)
	var bags := 7
	for i in bags:
		var x := -w * 0.5 + 0.25 + (w - 0.5) * float(i) / float(bags - 1)
		var top := h - 0.12
		var bottom := 0.35
		var r := 0.15 + 0.01 * float(i % 3)
		# A tapered film bag: wider at the bottom, tied at the top.
		var pts: Array = []
		var rs: Array = []
		for s in 9:
			var f := float(s) / 8.0
			pts.append(Vector3(x, lerpf(bottom, top, f), 0.0))
			rs.append(r * (0.7 + 0.3 * sin(PI * (0.15 + f * 0.7))) * (1.0 - 0.6 * pow(f, 6.0)))
		_bag_shape(k, "film", pts, rs, 1.0, 16)
		_bag_shape(k, "culture", pts.slice(0, 8), rs.slice(0, 8), 0.93, 14)
		k.cyl("dark", Vector3(x, top, 0), Vector3(x, h, 0), 0.004, 4)
		k.cyl("dark", Vector3(x + 0.02, top - 0.05, 0), Vector3(x + 0.02, h, 0.02), 0.004, 4)
		k.cyl("dark", Vector3(x, bottom - 0.05, 0), Vector3(x, bottom, 0), 0.02, 8)
	# A drain trough under the bags.
	k.box("dark", Vector3(0, 0.12, 0), Vector3(w - 0.2, 0.06, 0.32))


## A body of revolution through `pts` (a vertical axis) with radii `rs`.
static func _bag_shape(k: Kit, key: String, pts: Array, rs: Array, scale: float, segs: int) -> void:
	for i in pts.size() - 1:
		var c0: Vector3 = pts[i]
		var c1: Vector3 = pts[i + 1]
		var r0: float = float(rs[i]) * scale
		var r1: float = float(rs[i + 1]) * scale
		var slope := (r0 - r1) / maxf(c1.y - c0.y, 1e-4)
		for j in segs:
			var a0 := TAU * float(j) / float(segs)
			var a1 := TAU * float(j + 1) / float(segs)
			var d0 := Vector3(cos(a0), 0, sin(a0))
			var d1 := Vector3(cos(a1), 0, sin(a1))
			var n0 := (d0 + Vector3(0, slope, 0)).normalized()
			var n1 := (d1 + Vector3(0, slope, 0)).normalized()
			k.tri(key, c0 + d0 * r0, c1 + d0 * r1, c1 + d1 * r1, n0, n0, n1)
			k.tri(key, c0 + d0 * r0, c1 + d1 * r1, c0 + d1 * r0, n0, n1, n1)
	var bc: Vector3 = pts[0]
	var br: float = float(rs[0]) * scale
	for j in segs:
		var a0 := TAU * float(j) / float(segs)
		var a1 := TAU * float(j + 1) / float(segs)
		k.tri(key, bc, bc + Vector3(cos(a0), 0, sin(a0)) * br, bc + Vector3(cos(a1), 0, sin(a1)) * br,
			Vector3.DOWN, Vector3.DOWN, Vector3.DOWN)


## An Erlenmeyer flask: a cone body and a neck (the culture to 60 %).
static func _flask(k: Kit, at: Vector3, s: float) -> void:
	var pts: Array = []
	var rs: Array = []
	var prof := [[0.0, 0.08], [0.02, 0.082], [0.11, 0.05], [0.15, 0.022], [0.21, 0.022]]
	for p in prof:
		pts.append(at + Vector3(0, float(p[0]) * s, 0))
		rs.append(float(p[1]) * s)
	_bag_shape(k, "glass", pts, rs, 1.0, 14)
	var cp: Array = [at + Vector3(0, 0.004 * s, 0), at + Vector3(0, 0.02 * s, 0), at + Vector3(0, 0.075 * s, 0)]
	var cr: Array = [0.078 * s, 0.079 * s, 0.062 * s]
	_bag_shape(k, "culture", cp, cr, 1.0, 12)
	k.cyl("white", at + Vector3(0, 0.205 * s, 0), at + Vector3(0, 0.24 * s, 0), 0.026 * s, 10)


static func _cabinet(k: Kit) -> void:
	var w := 1.2
	var d := 0.72
	var h := 1.95
	var t := 0.03
	# Body: back, sides, top, plinth (the door is glass).
	k.box("white", Vector3(0, h * 0.5, -d * 0.5 + t * 0.5), Vector3(w, h, t))
	for sx: float in [-1.0, 1.0]:
		k.box("white", Vector3(sx * (w * 0.5 - t * 0.5), h * 0.5, 0), Vector3(t, h, d))
	k.box("white", Vector3(0, h - t * 0.5, 0), Vector3(w, t, d))
	k.box("dark", Vector3(0, 0.06, 0), Vector3(w, 0.12, d))
	# Control panel strip over the door.
	k.box("dark", Vector3(0, h - 0.12, d * 0.5 - 0.01), Vector3(w - 0.06, 0.16, 0.02))
	k.box("blue", Vector3(-0.3, h - 0.12, d * 0.5 + 0.002), Vector3(0.22, 0.08, 0.004))
	# Glass door with a frame and a handle.
	k.box("glass", Vector3(0, (h - 0.2) * 0.5 + 0.12, d * 0.5 - 0.005), Vector3(w - 0.08, h - 0.36, 0.01))
	k.box("white", Vector3(0, 0.16, d * 0.5 - 0.005), Vector3(w, 0.06, 0.02))
	for sx: float in [-1.0, 1.0]:
		k.box("white", Vector3(sx * (w * 0.5 - 0.03), (h - 0.2) * 0.5 + 0.12, d * 0.5 - 0.005), Vector3(0.05, h - 0.36, 0.02))
	k.box("steel", Vector3(w * 0.5 - 0.1, 1.0, d * 0.5 + 0.03), Vector3(0.02, 0.36, 0.03))
	# Shelves: an LED panel under each, a row of flasks on each.
	var shelves := [0.26, 0.82, 1.38]
	for y: float in shelves:
		k.box("steel", Vector3(0, y, 0), Vector3(w - 2 * t, 0.02, d - 0.08))
		k.box("led", Vector3(0, y + 0.5, -0.02), Vector3(w - 0.14, 0.012, d - 0.2))
		for i in 4:
			for j in 2:
				var x := -0.42 + 0.28 * float(i)
				var z := -0.14 + 0.24 * float(j)
				_flask(k, Vector3(x, y + 0.01, z), 1.0)


static func _carboy(k: Kit) -> void:
	var w := 1.5
	var d := 0.65
	# A two-tier steel rack, an LED wall behind it.
	_frame(k, w, d, 1.8, [0.08, 0.95, 1.78], 0.035)
	for y: float in [0.1, 0.97]:
		k.box("steel", Vector3(0, y, 0), Vector3(w - 0.07, 0.02, d - 0.07))
	k.box("led", Vector3(0, 0.95, -d * 0.5 + 0.02), Vector3(w - 0.12, 1.65, 0.015))
	k.box("dark", Vector3(0, 0.95, -d * 0.5 - 0.005), Vector3(w - 0.08, 1.7, 0.02))
	# Three 20 L carboys a shelf (Ø 0.27 m, 0.48 m tall; est).
	for y: float in [0.11, 0.98]:
		for i in 3:
			var x := -0.48 + 0.48 * float(i)
			var at := Vector3(x, y, 0.04)
			var prof := [[0.0, 0.13], [0.02, 0.135], [0.34, 0.135], [0.42, 0.06], [0.46, 0.03], [0.52, 0.03]]
			var pts: Array = []
			var rs: Array = []
			for p in prof:
				pts.append(at + Vector3(0, float(p[0]), 0))
				rs.append(float(p[1]))
			_bag_shape(k, "glass", pts, rs, 1.0, 18)
			_bag_shape(k, "culture", [at + Vector3(0, 0.005, 0), at + Vector3(0, 0.02, 0), at + Vector3(0, 0.33, 0)],
				[0.128, 0.13, 0.13], 1.0, 16)
			k.cyl("white", at + Vector3(0, 0.5, 0), at + Vector3(0, 0.55, 0), 0.036, 12)
			# Air line and vent from the cap.
			k.cyl("dark", at + Vector3(0.01, 0.55, 0), at + Vector3(0.01, 0.75, -0.2), 0.004, 4)


static func _raceway(k: Kit, root: Node3D) -> void:
	# An oval channel: two 1.1 m lanes round a centre wall, half-circle ends.
	var L := 4.0
	var R := 1.2       # outer radius of the ends
	var wall := 0.08
	var depth := 0.3
	var rim := 0.45
	# Water surface between the outer wall and the centre wall.
	k.flat("culture", _oval(L - 0.01, R - 0.02, 24), rim - 0.12)
	# Liner floor, outer wall, centre wall.
	k.flat("liner", _oval(L, R, 24), rim - 0.12 - depth)
	var ring := _oval(L, R + wall, 24)
	for i in ring.size():
		var a := ring[i]
		var b := ring[(i + 1) % ring.size()]
		var mid := (a + b) * 0.5
		var seg := (b - a)
		var c := Vector3(mid.x, rim * 0.5, mid.y)
		k.box("concrete", c, Vector3(seg.length() + 0.02, rim, wall), Basis(Vector3.UP, -seg.angle()))
	k.box("concrete", Vector3(0, rim * 0.5, 0), Vector3(L, rim, 0.1))
	# Paddlewheel on one lane: a shaft, two hubs and eight blades (node
	# "Paddle" so the runtime turns it), a geared motor on the wall.
	var paddle := Node3D.new()
	paddle.name = "Paddle"
	paddle.position = Vector3(-0.8, rim - 0.05, 0.62)
	root.add_child(paddle)
	var pk := Kit.new()
	pk.cyl("steel", Vector3(0, 0, -0.55), Vector3(0, 0, 0.55), 0.03, 10)
	for i in 8:
		var a := TAU * float(i) / 8.0
		var dir := Vector3(cos(a), sin(a), 0)
		pk.box("steel", dir * 0.22, Vector3(0.36, 0.015, 1.0), Basis(Vector3.BACK, a))
	for z: float in [-0.5, 0.5]:
		pk.cyl("steel", Vector3(0, 0, z - 0.02), Vector3(0, 0, z + 0.02), 0.42, 20)
	pk.commit(paddle, {"steel": _std(Color(0.62, 0.64, 0.66), 0.42, 0.55)})
	k.box("blue", Vector3(-0.8, rim + 0.08, 1.33), Vector3(0.22, 0.2, 0.28))
	k.box("yellow", Vector3(-0.8, rim + 0.01, 1.33), Vector3(0.3, 0.04, 0.34))


## A stadium (racetrack) outline: straight length L, end radius R.
static func _oval(L: float, R: float, segs: int) -> PackedVector2Array:
	var p := PackedVector2Array()
	for i in segs + 1:
		var a := -PI * 0.5 + PI * float(i) / float(segs)
		p.append(Vector2(L * 0.5 + cos(a) * R, sin(a) * R))
	for i in segs + 1:
		var a := PI * 0.5 + PI * float(i) / float(segs)
		p.append(Vector2(-L * 0.5 + cos(a) * R, sin(a) * R))
	return p


static func _tray(k: Kit) -> void:
	var w := 3.0
	var d := 2.0
	var h := 0.4
	var t := 0.05
	# Timber sides on blocks, a black liner, the water at 0.3 m.
	for sz: float in [-1.0, 1.0]:
		k.box("concrete", Vector3(0, h * 0.5, sz * (d * 0.5 + t * 0.5)), Vector3(w + 2 * t, h, t))
	for sx: float in [-1.0, 1.0]:
		k.box("concrete", Vector3(sx * (w * 0.5 + t * 0.5), h * 0.5, 0), Vector3(t, h, d))
	k.box("liner", Vector3(0, 0.05, 0), Vector3(w, 0.02, d))
	var poly := PackedVector2Array([Vector2(-w * 0.5, -d * 0.5), Vector2(w * 0.5, -d * 0.5),
		Vector2(w * 0.5, d * 0.5), Vector2(-w * 0.5, d * 0.5)])
	k.flat("culture", poly, h - 0.08)
	# A liner lip over the edge.
	for sz: float in [-1.0, 1.0]:
		k.box("liner", Vector3(0, h + 0.005, sz * (d * 0.5 + t * 0.5)), Vector3(w + 2 * t + 0.02, 0.01, t + 0.02))
