class_name TrellisForms
extends RefCounted

## The structures vines are grown on, as plain geometry: posts, wires,
## strings, poles and the surfaces a vine runs over, in the trellis's own
## frame (origin on the ground at the middle of the footprint, length along
## X, width along Z, Y up). Pure (autoload-free).
##
## Forms (sizes are the common builds; all estimates unless noted):
##   tunnel     cattle panels bent into an arch between rows of T-posts: the
##              "gourd tunnel". A panel is 16 ft x 50 in (4.88 x 1.27 m), its
##              long wires following the arch about 15 cm apart and its cross
##              wires every 20 cm of arch (Red Brand / Tractor Supply panel
##              sheets; spacing rounded). Vines climb the outside, fruit hangs
##              inside through the mesh.
##   a_frame    two panels leaning together (cucumbers hang straight inside).
##   panel      one upright panel (a fence or wall).
##   pea_fence  a low upright net (10 cm mesh) for peas.
##   hop_yard   tall poles with a top wire and coir strings to ground pegs, two
##              strings a hill in a V (an 18 ft / 5.5 m trellis: Neve 1991).
##   vineyard   vertical shoot positioning: fruiting wire at 0.9 m and two
##              pairs of catch wires above (Smart & Robinson 1991, "Sunlight
##              into Wine", ch. 5).
##   pergola    four posts with beams and cross wires overhead (kiwi T-bar /
##              pergola, 1.8-2.2 m).
##   teepee     four poles tied at the top (pole beans).
##   ground     no structure: the vine runs over the ground.
##   climb      no structure of its own: the vine climbs the face of another
##              placed thing (a shed, a fence, a container) from its foot,
##              height_m up, then width_m back over its top. The trellis is
##              mounted on that host (PlacedPropHosts) and moves with it.

const FORMS := ["tunnel", "a_frame", "panel", "pea_fence", "hop_yard", "vineyard",
	"pergola", "teepee", "ground", "climb"]

const LABELS := {"tunnel": "Arch tunnel", "a_frame": "A-frame", "panel": "Trellis panel",
	"pea_fence": "Pea fence", "hop_yard": "Hop yard row", "vineyard": "Vineyard row",
	"pergola": "Pergola", "teepee": "Bean teepee", "ground": "Ground (no trellis)",
	"climb": "On a structure"}

const DEFAULTS := {
	"tunnel": {"length_m": 5.08, "width_m": 1.8, "height_m": 2.1},
	"a_frame": {"length_m": 2.4, "width_m": 1.4, "height_m": 1.6},
	"panel": {"length_m": 2.4, "width_m": 0.1, "height_m": 1.8},
	"pea_fence": {"length_m": 3.0, "width_m": 0.1, "height_m": 1.5},
	"hop_yard": {"length_m": 4.0, "width_m": 0.6, "height_m": 5.6},
	"vineyard": {"length_m": 6.0, "width_m": 0.6, "height_m": 1.9},
	"pergola": {"length_m": 4.5, "width_m": 3.0, "height_m": 2.2},
	"teepee": {"length_m": 1.1, "width_m": 1.1, "height_m": 2.3},
	"ground": {"length_m": 6.0, "width_m": 3.0, "height_m": 0.0},
	"climb": {"length_m": 3.0, "width_m": 0.0, "height_m": 2.4},
}

const WIRE_R := 0.0035
const NET_R := 0.0015
const STRING_R := 0.004
const C_GALV := Color(0.56, 0.58, 0.6)
const C_TPOST := Color(0.2, 0.33, 0.22)
const C_WOOD := Color(0.42, 0.33, 0.22)
const C_POLE := Color(0.5, 0.42, 0.3)
const C_STRING := Color(0.66, 0.56, 0.4)
const C_NET := Color(0.82, 0.84, 0.8)


## The spec with every key filled and clamped. Keys: form, crop, length_m,
## width_m, height_m, spacing_m (0 = the crop's), seed, plant_abs_h.
static func resolve(spec: Dictionary) -> Dictionary:
	var crop := str(spec.get("crop", "bottle_gourd"))
	if not VineCrops.has(crop):
		crop = "bottle_gourd"
	var form := str(spec.get("form", ""))
	# Only the builds a crop is really grown on (a pumpkin is not hung in a
	# vineyard row): anything else falls back to the crop's usual one.
	if not form in (VineCrops.info(crop)["forms"] as Array):
		form = str(VineCrops.info(crop)["default_form"])
	var d: Dictionary = DEFAULTS[form]
	var out := spec.duplicate(true)
	out["crop"] = crop
	out["form"] = form
	out["length_m"] = clampf(float(spec.get("length_m", d["length_m"])), 0.6, 30.0)
	out["width_m"] = clampf(float(spec.get("width_m", d["width_m"])), 0.0 if form == "climb" else 0.05, 8.0)
	out["height_m"] = clampf(float(spec.get("height_m", d["height_m"])), 0.0, 7.0)
	if form == "ground":
		out["height_m"] = 0.0
	var sp := float(spec.get("spacing_m", 0.0))
	out["spacing_m"] = sp if sp > 0.0 else float(VineCrops.info(crop)["spacing_m"])
	out["seed"] = int(spec.get("seed", 1))
	if not out.has("plant_abs_h"):
		out["plant_abs_h"] = 0.0
	return out


## What the geometry depends on (the clock is not in it).
static func key_of(spec: Dictionary) -> String:
	var r := resolve(spec)
	return "%s|%s|%.2f|%.2f|%.2f|%.2f|%d" % [r["form"], r["crop"], r["length_m"], r["width_m"],
		r["height_m"], r["spacing_m"], int(r["seed"])]


# ---------------------------------------------------------------------------
# Surfaces (tunnel, a_frame, panel, pea_fence, pergola top)
# ---------------------------------------------------------------------------

## A surface swept along X from a profile in the (z, y) plane. u is arc length
## along the profile from its first point. `out` is the side vines grow on.
class Surface:
	var prof := PackedVector2Array()
	var cum := PackedFloat32Array()
	var length := 0.0
	var x0 := 0.0
	var x1 := 0.0
	## +1: the vine side is to the left of the profile's direction; -1 right.
	var out_side := 1.0
	## Where fruit hangs: "inside" (through the mesh), "front", "below".
	var hang := "inside"

	func setup(pts: PackedVector2Array, xa: float, xb: float, side: float) -> void:
		prof = pts
		x0 = xa
		x1 = xb
		out_side = side
		cum = PackedFloat32Array()
		cum.append(0.0)
		for i in range(1, prof.size()):
			cum.append(cum[i - 1] + prof[i].distance_to(prof[i - 1]))
		length = cum[cum.size() - 1]

	## {pos: Vector3, out: Vector3 (unit, vine side), tu: Vector3 (along u)}.
	func at(x: float, u: float) -> Dictionary:
		u = clampf(u, 0.0, length)
		var i := 0
		while i < prof.size() - 2 and cum[i + 1] < u:
			i += 1
		var seg := maxf(cum[i + 1] - cum[i], 1e-6)
		var t := (u - cum[i]) / seg
		var p2 := prof[i].lerp(prof[i + 1], t)
		var d2 := (prof[i + 1] - prof[i]).normalized()
		# Smooth the normal across profile joints.
		if t < 0.5 and i > 0:
			var dp := (prof[i] - prof[i - 1]).normalized()
			d2 = dp.lerp(d2, 0.5 + t).normalized()
		elif t >= 0.5 and i < prof.size() - 2:
			var dn := (prof[i + 2] - prof[i + 1]).normalized()
			d2 = d2.lerp(dn, t - 0.5).normalized()
		# (z, y) -> world; left of the direction is (-dy, dz) in (z, y).
		var n2 := Vector2(-d2.y, d2.x) * out_side
		return {"pos": Vector3(x, p2.y, p2.x), "out": Vector3(0.0, n2.y, n2.x).normalized(),
			"tu": Vector3(0.0, d2.y, d2.x)}


## The arch of a bent panel: a superellipse from (-w/2, 0) over (0, h) to
## (w/2, 0); n 2.6 keeps the sides steep (a bent cattle panel stands nearly
## upright at the posts).
static func arch_profile(w: float, h: float, n_pts: int = 25) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in n_pts:
		var th := PI * (1.0 - float(i) / float(n_pts - 1))
		var c := cos(th)
		var s := sin(th)
		var e := 2.0 / 2.6
		out.append(Vector2(0.5 * w * signf(c) * pow(absf(c), e), h * pow(absf(s), e)))
	return out


## Surfaces of a form, each with the plant sites along it:
## [{surface, sites: [{x, u, dir (+1 up the profile, -1 down it)}]}].
static func surfaces(spec: Dictionary) -> Array:
	var r := resolve(spec)
	var form := str(r["form"])
	var L := float(r["length_m"])
	var W := float(r["width_m"])
	var H := float(r["height_m"])
	var sp := float(r["spacing_m"])
	var xa := -0.5 * L
	var xb := 0.5 * L
	var out: Array = []
	match form:
		"tunnel":
			var s := Surface.new()
			# Profile from the left foot over the top: left of travel is
			# outside the arch.
			s.setup(arch_profile(W, H), xa, xb, 1.0)
			s.hang = "inside"
			out.append({"surface": s, "sites": _sites_both(s, xa, xb, sp)})
		"a_frame":
			var s2 := Surface.new()
			var pts := PackedVector2Array([Vector2(-0.5 * W, 0.0), Vector2(0.0, H), Vector2(0.5 * W, 0.0)])
			s2.setup(pts, xa, xb, 1.0)
			s2.hang = "inside"
			out.append({"surface": s2, "sites": _sites_both(s2, xa, xb, sp)})
		"panel", "pea_fence":
			var s3 := Surface.new()
			s3.setup(PackedVector2Array([Vector2(0.0, 0.0), Vector2(0.0, H)]), xa, xb, -1.0)
			s3.hang = "front"
			var sites: Array = []
			var n := maxi(1, int(floor(L / sp)))
			for i in n:
				sites.append({"x": xa + (float(i) + 0.5) * L / float(n), "u": 0.0, "dir": 1.0})
			out.append({"surface": s3, "sites": sites})
		"climb":
			# Up the host's face (the face is z = 0, the vine side +z), then back
			# over its top when it has one to grow on.
			var s5 := Surface.new()
			var pts5 := PackedVector2Array([Vector2(0.0, 0.0), Vector2(0.0, H)])
			if W >= 0.3:
				pts5.append(Vector2(-W, H))
			s5.setup(pts5, xa, xb, -1.0)
			s5.hang = "front"
			var sites5: Array = []
			var n5 := maxi(1, int(floor(L / sp)))
			for i in n5:
				sites5.append({"x": xa + (float(i) + 0.5) * L / float(n5), "u": 0.0, "dir": 1.0})
			out.append({"surface": s5, "sites": sites5})
		"pergola":
			var s4 := Surface.new()
			# Overhead plane from z -W/2 to W/2 at H; vines on top (left of +z
			# travel in (z, y) is +y).
			s4.setup(PackedVector2Array([Vector2(-0.5 * W, H), Vector2(0.5 * W, H)]), xa, xb, 1.0)
			s4.hang = "below"
			out.append({"surface": s4, "sites": []})
	return out


static func _sites_both(s: Surface, xa: float, xb: float, sp: float) -> Array:
	var sites: Array = []
	var L := xb - xa
	var n := maxi(1, int(floor(L / sp)))
	for i in n:
		var x := xa + (float(i) + 0.5) * L / float(n)
		sites.append({"x": x, "u": 0.0, "dir": 1.0})
		# The other side is staggered half a spacing.
		var x2 := x + 0.5 * L / float(n)
		if x2 < xb:
			sites.append({"x": x2, "u": s.length, "dir": -1.0})
	return sites


# ---------------------------------------------------------------------------
# Lines (strings, poles, wires) a vine follows
# ---------------------------------------------------------------------------

## The hop strings: two per hill in a V along the row, from a peg at the hill
## to the top wire. [{a: peg, b: top, hill: i}]
static func hop_strings(spec: Dictionary) -> Array:
	var r := resolve(spec)
	var L := float(r["length_m"])
	var H := float(r["height_m"])
	var n := maxi(1, int(floor(L / float(r["spacing_m"]))))
	var top := H - 0.15
	var out: Array = []
	for i in n:
		var x := -0.5 * L + (float(i) + 0.5) * L / float(n)
		for side: float in [-1.0, 1.0]:
			out.append({"a": Vector3(x + 0.04 * side, 0.02, 0.0),
				"b": Vector3(x + side * minf(0.32, 0.25 * L / float(n)), top, 0.0), "hill": i})
	return out


## Teepee poles: [{a: foot, b: top}], four from a circle to the apex.
static func teepee_poles(spec: Dictionary) -> Array:
	var r := resolve(spec)
	var rad := 0.5 * minf(float(r["length_m"]), float(r["width_m"]))
	var H := float(r["height_m"])
	var out: Array = []
	for i in 4:
		var a := float(i) * TAU / 4.0 + PI / 4.0
		var foot := Vector3(cos(a) * rad, 0.0, sin(a) * rad)
		var dirv := (Vector3(0.0, H, 0.0) - foot).normalized()
		# Poles cross above the tie and stick out 0.25 m.
		out.append({"a": foot, "b": Vector3(0.0, H, 0.0) + dirv * 0.25,
			"tie": Vector3(0.0, H, 0.0) - dirv * 0.05})
	return out


## Vine positions along a vineyard / pergola row (x of each plant).
static func row_plants(spec: Dictionary) -> PackedFloat32Array:
	var r := resolve(spec)
	var L := float(r["length_m"])
	var sp := float(r["spacing_m"])
	var n := maxi(1, int(floor(L / sp)))
	var out := PackedFloat32Array()
	for i in n:
		out.append(-0.5 * L + (float(i) + 0.5) * L / float(n))
	return out


## VSP wire heights (fruiting wire, two catch pairs, top), m.
const VSP_WIRES := [0.9, 1.25, 1.6]
const VSP_CATCH_DZ := 0.11


## Pergola overhead cross-wire x positions and the posts.
static func pergola_cross_x(spec: Dictionary) -> PackedFloat32Array:
	var r := resolve(spec)
	var L := float(r["length_m"])
	var n := maxi(2, int(round(L / 0.45)))
	var out := PackedFloat32Array()
	for i in n + 1:
		out.append(-0.5 * L + L * float(i) / float(n))
	return out


# ---------------------------------------------------------------------------
# The structure itself
# ---------------------------------------------------------------------------

## The structure's members: [{a, b, r, col, sides, kind}] (kind post | wire
## | string | pole | net | beam). Ground form: none.
static func members(spec: Dictionary) -> Array:
	var r := resolve(spec)
	var form := str(r["form"])
	var L := float(r["length_m"])
	var W := float(r["width_m"])
	var H := float(r["height_m"])
	var m: Array = []
	match form:
		"tunnel", "a_frame":
			var prof := arch_profile(W, H) if form == "tunnel" \
					else PackedVector2Array([Vector2(-0.5 * W, 0.0), Vector2(0.0, H), Vector2(0.5 * W, 0.0)])
			var s := Surface.new()
			s.setup(prof, -0.5 * L, 0.5 * L, -1.0)
			# Long wires follow the arch every 15 cm along the tunnel.
			var nh := maxi(2, int(round(L / 0.15)))
			var steps := 24 if form == "tunnel" else 2
			for i in nh + 1:
				var x := -0.5 * L + L * float(i) / float(nh)
				var prev: Vector3 = (s.at(x, 0.0)["pos"] as Vector3)
				for k in range(1, steps + 1):
					var p: Vector3 = (s.at(x, s.length * float(k) / float(steps))["pos"] as Vector3)
					m.append({"a": prev, "b": p, "r": WIRE_R, "col": C_GALV, "sides": 4, "kind": "wire"})
					prev = p
			# Cross wires along the tunnel every 20 cm of arch.
			var nc := maxi(2, int(round(s.length / 0.2)))
			for k in nc + 1:
				var u := s.length * float(k) / float(nc)
				m.append({"a": s.at(-0.5 * L, u)["pos"], "b": s.at(0.5 * L, u)["pos"], "r": WIRE_R,
					"col": C_GALV, "sides": 4, "kind": "wire"})
			# T-posts at each panel join, both sides, 1.2 m above ground.
			var npost := maxi(1, int(round(L / 1.27)))
			for i in npost + 1:
				var x2 := -0.5 * L + L * float(i) / float(npost)
				for z: float in [-0.5 * W - 0.03, 0.5 * W + 0.03]:
					m.append({"a": Vector3(x2, -0.1, z), "b": Vector3(x2, minf(1.2, 0.6 * H), z),
						"r": 0.022, "col": C_TPOST, "sides": 4, "kind": "post"})
		"panel", "pea_fence":
			var mesh_dx := 0.15 if form == "panel" else 0.1
			var rr := WIRE_R if form == "panel" else NET_R
			var col := C_GALV if form == "panel" else C_NET
			var nx := maxi(2, int(round(L / mesh_dx)))
			for i in nx + 1:
				var x3 := -0.5 * L + L * float(i) / float(nx)
				m.append({"a": Vector3(x3, 0.08, 0.0), "b": Vector3(x3, H, 0.0), "r": rr, "col": col,
					"sides": 4, "kind": "net"})
			var ny := maxi(2, int(round((H - 0.08) / mesh_dx)))
			for k in ny + 1:
				var y := 0.08 + (H - 0.08) * float(k) / float(ny)
				m.append({"a": Vector3(-0.5 * L, y, 0.0), "b": Vector3(0.5 * L, y, 0.0), "r": rr,
					"col": col, "sides": 4, "kind": "net"})
			var pc := C_WOOD if form == "panel" else C_TPOST
			for x4: float in [-0.5 * L - 0.04, 0.5 * L + 0.04]:
				m.append({"a": Vector3(x4, -0.1, 0.0), "b": Vector3(x4, H + 0.05, 0.0),
					"r": 0.04 if form == "panel" else 0.018, "col": pc, "sides": 6, "kind": "post"})
		"hop_yard":
			var top := H - 0.15
			for x5: float in [-0.5 * L - 0.35, 0.5 * L + 0.35]:
				var lean := signf(x5) * 0.25
				var base := Vector3(x5, -0.2, 0.0)
				var head := Vector3(x5 + lean, H, 0.0)
				m.append({"a": base, "b": head, "r": 0.075, "col": C_POLE, "sides": 7, "kind": "pole"})
				# A guy wire from the pole head to an anchor beyond it.
				m.append({"a": head, "b": Vector3(x5 + signf(x5) * 2.2, 0.0, 0.0), "r": WIRE_R,
					"col": C_GALV, "sides": 4, "kind": "wire"})
			m.append({"a": Vector3(-0.5 * L - 0.35 - 0.23, top, 0.0), "b": Vector3(0.5 * L + 0.35 + 0.23, top, 0.0),
				"r": 0.005, "col": C_GALV, "sides": 4, "kind": "wire"})
			for st in hop_strings(r):
				var sd: Dictionary = st
				m.append({"a": sd["a"], "b": sd["b"], "r": STRING_R, "col": C_STRING, "sides": 4, "kind": "string"})
				m.append({"a": (sd["a"] as Vector3) + Vector3(0, -0.15, 0), "b": (sd["a"] as Vector3) + Vector3(0, 0.05, 0),
					"r": 0.012, "col": C_WOOD, "sides": 4, "kind": "post"})
		"vineyard":
			var npost2 := maxi(1, int(ceil(L / 4.6)))
			for i in npost2 + 1:
				var x6 := -0.5 * L - 0.2 + (L + 0.4) * float(i) / float(npost2)
				var end_post := i == 0 or i == npost2
				m.append({"a": Vector3(x6, -0.1, 0.0), "b": Vector3(x6, H, 0.0),
					"r": 0.055 if end_post else 0.04, "col": C_WOOD, "sides": 6, "kind": "post"})
			var xa := -0.5 * L - 0.2
			var xb := 0.5 * L + 0.2
			m.append({"a": Vector3(xa, VSP_WIRES[0], 0.0), "b": Vector3(xb, VSP_WIRES[0], 0.0), "r": 0.0028,
				"col": C_GALV, "sides": 4, "kind": "wire"})
			for k in range(1, VSP_WIRES.size()):
				for dz: float in [-VSP_CATCH_DZ, VSP_CATCH_DZ]:
					m.append({"a": Vector3(xa, VSP_WIRES[k], dz), "b": Vector3(xb, VSP_WIRES[k], dz), "r": 0.0025,
						"col": C_GALV, "sides": 4, "kind": "wire"})
			m.append({"a": Vector3(xa, H - 0.05, 0.0), "b": Vector3(xb, H - 0.05, 0.0), "r": 0.0025,
				"col": C_GALV, "sides": 4, "kind": "wire"})
		"pergola":
			for x7: float in [-0.5 * L, 0.5 * L]:
				for z7: float in [-0.5 * W, 0.5 * W]:
					m.append({"a": Vector3(x7, -0.1, z7), "b": Vector3(x7, H + 0.12, z7), "r": 0.06,
						"col": C_WOOD, "sides": 6, "kind": "post"})
			for z8: float in [-0.5 * W, 0.5 * W]:
				m.append({"a": Vector3(-0.5 * L - 0.25, H + 0.06, z8), "b": Vector3(0.5 * L + 0.25, H + 0.06, z8),
					"r": 0.06, "col": C_WOOD, "sides": 4, "kind": "beam"})
			for cx in pergola_cross_x(r):
				m.append({"a": Vector3(cx, H, -0.5 * W), "b": Vector3(cx, H, 0.5 * W), "r": WIRE_R,
					"col": C_GALV, "sides": 4, "kind": "wire"})
			m.append({"a": Vector3(-0.5 * L, H, 0.0), "b": Vector3(0.5 * L, H, 0.0), "r": WIRE_R,
				"col": C_GALV, "sides": 4, "kind": "wire"})
			# A stake beside each plant up to the overhead.
			for px in row_plants(r):
				m.append({"a": Vector3(px, -0.1, 0.06), "b": Vector3(px, H, 0.06), "r": 0.018,
					"col": C_WOOD, "sides": 4, "kind": "post"})
		"teepee":
			for pl in teepee_poles(r):
				var pd: Dictionary = pl
				m.append({"a": pd["a"], "b": pd["b"], "r": 0.016, "col": C_POLE, "sides": 5, "kind": "pole"})
	return m


## The footprint (x, z extent) the structure and vines take, m.
static func footprint(spec: Dictionary) -> Vector2:
	var r := resolve(spec)
	match str(r["form"]):
		"panel", "pea_fence", "vineyard", "hop_yard":
			return Vector2(float(r["length_m"]) + 0.8, 0.9)
		"ground":
			return Vector2(float(r["length_m"]), float(r["width_m"]))
		"climb":
			return Vector2(float(r["length_m"]), 0.4)
	return Vector2(float(r["length_m"]) + 0.3, float(r["width_m"]) + 0.4)
