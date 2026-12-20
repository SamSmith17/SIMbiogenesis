class_name VegShrubBuilder
extends RefCounted

## Shrubs and hedges built the way the trees are: real stems or canes, leaf
## sprays (textured twigs) on and between them, and leafy patches inside so
## the plant reads as a mass. Pure: arrays in, arrays out, no nodes.
##
## It replaced 3-10 clusters of crossed cards (VegetationCardFactory
## ._build_shrub_mesh, still there behind the style key
## `shrub_builder` = "cards"), which looked like cut-outs beside the trees.
##
## Frame: the plant stands on y = 0 with its middle at the origin. A hedge is
## one SECTION, HEDGE_SECTION_M long along its own X axis and `width` thick
## along Z; sections overlap a little so a row of them has no gaps.
##
## The leaf surface carries the colours the foliage shader reads in
## spray_mode: r = depth into the plant, g = height fraction (wind), b = a
## random number per spray (leaf fall keys on it).

const HEDGE_SECTION_M := 2.0
## How far a section's leaves run past each end, into its neighbour.
const HEDGE_OVERLAP_M := 0.10
const MAX_SPRAYS := 620
const MIN_SPRAYS := 26
## The far mesh carries this share of the sprays, each bigger to match.
const FAR_DETAIL := 0.26
## Past ~150 m: a dozen patches and sprays, no stems.
const DISTANT_DETAIL := 0.06
## The texture: a twig spray on top, a dense leafy patch below it.
const TEX_W := VegBroadleafBuilder.TEX_W
const TEX_H := VegBroadleafBuilder.TEX_H * 2
const HEDGE_SHAPES: Array[String] = ["box", "taper", "round", "natural"]

## Growth habit per species. Missing keys come from FORMS["shrub"].
##   habit     mound | upright | vase | level | low | crown | hedge — the outline
##   stems     stems (or canes) from the root
##   stem_cm   stem thickness at the ground
##   arch      0 straight .. 1 canes that bow over and come back down
##   along     share of the sprays that grow along the canes (a bramble),
##             the rest fill the outline
##   tips      share of the sprays set in rosettes on the shoot ends
##             (rhododendron, sumac)
##   open      fraction of the height below which the stems are bare
##   spray_m   length of a leafy twig; aspect = its width / length
##   fill      how much leaf it carries; body = the leafy patches inside
##   rise      how much twigs point up instead of out
##   droop     how much they hang at the end
##   face_up   how much leaves lie flat to the sky
##   lump      how uneven the outline is
##   single    the twig picture is ONE big compound leaf (sumac)
##   leaf, leaf_cm, leaflets, leaflet, leaflet_len, gloss, twig: as in
##             VegBroadleafBuilder.FORMS
const FORMS := {
	"shrub": {"habit": "mound", "stems": 9, "stem_cm": 2.2, "arch": 0.25, "along": 0.0,
		"tips": 0.0, "open": 0.08, "spray_m": 0.34, "aspect": 0.62, "fill": 1.0,
		"body": 1.0, "rise": 0.45, "droop": 0.12, "face_up": 0.5, "lump": 0.16,
		"leaf": "ovate", "leaf_cm": 5.5, "gloss": 0.1, "under": 0.0, "leaflets": 0},
	# Himalayan blackberry: long stout canes that arch over and root, a
	# tangle of them, leaves of five toothed leaflets.
	"blackberry": {"habit": "mound", "stems": 20, "stem_cm": 1.6, "arch": 0.95,
		"along": 0.6, "open": 0.0, "spray_m": 0.42, "aspect": 0.72, "fill": 1.0,
		"body": 0.8, "rise": 0.35, "droop": 0.2, "lump": 0.24,
		"leaf": "palmcomp", "leaflet": "serrate", "leaflets": 5, "leaf_cm": 16.0,
		"gloss": 0.25, "twig": Color(0.40, 0.16, 0.15)},
	"salal": {"habit": "mound", "stems": 14, "stem_cm": 0.9, "arch": 0.3,
		"open": 0.05, "spray_m": 0.34, "aspect": 0.66, "fill": 1.15, "rise": 0.7,
		"lump": 0.2, "leaf": "ovate", "leaf_cm": 8.0, "gloss": 0.5},
	"highbush_blueberry": {"habit": "vase", "stems": 11, "stem_cm": 2.6, "arch": 0.15,
		"open": 0.2, "spray_m": 0.30, "aspect": 0.6, "fill": 0.9, "rise": 0.55,
		"lump": 0.2, "leaf": "elliptic", "leaf_cm": 5.5, "gloss": 0.15,
		"twig": Color(0.40, 0.28, 0.14)},
	"lowbush_blueberry": {"habit": "low", "stems": 16, "stem_cm": 0.4, "arch": 0.1,
		"open": 0.1, "spray_m": 0.17, "aspect": 0.62, "fill": 0.9, "rise": 0.8,
		"lump": 0.3, "leaf": "elliptic", "leaf_cm": 2.6, "gloss": 0.1},
	# Mountain laurel: few crooked bare stems, leaves in whorls at the ends.
	"mountain_laurel": {"habit": "mound", "stems": 7, "stem_cm": 4.0, "arch": 0.2,
		"tips": 0.75, "open": 0.28, "spray_m": 0.26, "aspect": 0.62, "fill": 1.05,
		"rise": 0.55, "lump": 0.26, "leaf": "elliptic", "leaf_cm": 8.0, "gloss": 0.6},
	"rhododendron": {"habit": "mound", "stems": 8, "stem_cm": 4.0, "arch": 0.25,
		"tips": 0.85, "open": 0.14, "spray_m": 0.34, "aspect": 0.6, "fill": 1.15,
		"rise": 0.5, "lump": 0.22, "leaf": "oblong_long", "leaf_cm": 14.0, "gloss": 0.55,
		"droop": 0.25},
	"winterberry": {"habit": "vase", "stems": 13, "stem_cm": 2.4, "arch": 0.1,
		"open": 0.22, "spray_m": 0.32, "aspect": 0.56, "fill": 0.85, "rise": 0.65,
		"lump": 0.18, "leaf": "serrate", "leaf_cm": 6.5, "gloss": 0.15},
	"witch_hazel": {"habit": "vase", "stems": 8, "stem_cm": 5.5, "arch": 0.3,
		"open": 0.3, "spray_m": 0.46, "aspect": 0.66, "fill": 0.8, "rise": 0.3,
		"face_up": 0.75, "lump": 0.24, "leaf": "round", "leaf_cm": 10.0},
	"spicebush": {"habit": "vase", "stems": 12, "stem_cm": 2.2, "arch": 0.15,
		"open": 0.25, "spray_m": 0.38, "aspect": 0.58, "fill": 0.75, "rise": 0.4,
		"face_up": 0.75, "lump": 0.22, "leaf": "obovate", "leaf_cm": 9.0},
	"sweet_pepperbush": {"habit": "upright", "stems": 14, "stem_cm": 1.6, "arch": 0.05,
		"open": 0.15, "spray_m": 0.30, "aspect": 0.56, "fill": 0.95, "rise": 0.8,
		"lump": 0.16, "leaf": "serrate", "leaf_cm": 7.5, "gloss": 0.15},
	"viburnum": {"habit": "vase", "stems": 16, "stem_cm": 2.0, "arch": 0.3,
		"open": 0.12, "spray_m": 0.34, "aspect": 0.62, "fill": 1.0, "rise": 0.5,
		"lump": 0.18, "leaf": "heart", "leaf_cm": 7.0, "gloss": 0.15},
	"multiflora_rose": {"habit": "mound", "stems": 22, "stem_cm": 1.2, "arch": 0.9,
		"along": 0.6, "open": 0.0, "spray_m": 0.38, "aspect": 0.66, "fill": 0.95,
		"body": 0.8, "rise": 0.3, "droop": 0.35, "lump": 0.22,
		"leaf": "pinnate", "leaflet": "serrate", "leaflets": 4, "leaflet_len": 0.34,
		"leaf_cm": 9.0, "gloss": 0.1, "twig": Color(0.30, 0.34, 0.14)},
	"barberry": {"habit": "mound", "stems": 24, "stem_cm": 0.8, "arch": 0.65,
		"along": 0.55, "open": 0.0, "spray_m": 0.24, "aspect": 0.5, "fill": 1.1,
		"rise": 0.4, "droop": 0.2, "lump": 0.18, "leaf": "paddle", "leaf_cm": 2.4,
		"twig": Color(0.42, 0.24, 0.14)},
	"burning_bush": {"habit": "level", "stems": 13, "stem_cm": 2.2, "arch": 0.15,
		"open": 0.1, "spray_m": 0.32, "aspect": 0.58, "fill": 1.1, "rise": 0.25,
		"face_up": 0.8, "lump": 0.14, "leaf": "elliptic", "leaf_cm": 4.5},
	"buckthorn": {"habit": "upright", "stems": 8, "stem_cm": 4.0, "arch": 0.1,
		"open": 0.18, "spray_m": 0.38, "aspect": 0.6, "fill": 0.95, "rise": 0.5,
		"lump": 0.24, "leaf": "elliptic", "leaf_cm": 6.5, "gloss": 0.4},
	# Staghorn sumac: bare forked stems, an umbrella of long pinnate leaves.
	"sumac": {"habit": "crown", "stems": 7, "stem_cm": 5.0, "arch": 0.2,
		"tips": 0.95, "open": 0.55, "spray_m": 0.62, "aspect": 0.40, "fill": 1.7,
		"body": 0.0, "single": true, "rise": 0.15, "droop": 0.35, "face_up": 0.85, "lump": 0.2,
		"leaf": "pinnate", "leaflet": "lance_serrate", "leaflets": 11, "leaflet_len": 0.24,
		"leaf_cm": 60.0},
	"lilac": {"habit": "upright", "stems": 13, "stem_cm": 3.4, "arch": 0.1,
		"open": 0.2, "spray_m": 0.36, "aspect": 0.64, "fill": 1.05, "rise": 0.65,
		"lump": 0.16, "leaf": "heart", "leaf_cm": 8.0, "gloss": 0.2},
	"forsythia": {"habit": "mound", "stems": 24, "stem_cm": 1.3, "arch": 0.8,
		"along": 0.6, "open": 0.0, "spray_m": 0.40, "aspect": 0.46, "fill": 0.9,
		"rise": 0.5, "droop": 0.25, "lump": 0.22, "leaf": "lance_serrate", "leaf_cm": 8.0,
		"twig": Color(0.46, 0.36, 0.16)},
	"hydrangea": {"habit": "mound", "stems": 14, "stem_cm": 1.4, "arch": 0.1,
		"open": 0.08, "spray_m": 0.34, "aspect": 0.72, "fill": 1.1, "rise": 0.55,
		"lump": 0.12, "leaf": "serrate", "leaf_cm": 13.0, "gloss": 0.1},
	"boxwood": {"habit": "mound", "stems": 8, "stem_cm": 2.0, "arch": 0.0,
		"open": 0.0, "spray_m": 0.15, "aspect": 0.62, "fill": 1.35, "body": 1.6,
		"rise": 0.35, "droop": 0.0, "lump": 0.05, "leaf": "paddle", "leaf_cm": 2.0,
		"gloss": 0.45},
	"yew": {"habit": "level", "stems": 10, "stem_cm": 3.0, "arch": 0.1,
		"open": 0.0, "spray_m": 0.30, "aspect": 0.5, "fill": 1.25, "body": 1.3,
		"rise": 0.4, "droop": 0.15, "face_up": 0.6, "lump": 0.16,
		"leaf": "needle", "leaf_cm": 2.6, "gloss": 0.25},
	"privet": {"habit": "upright", "stems": 14, "stem_cm": 1.8, "arch": 0.1,
		"open": 0.05, "spray_m": 0.28, "aspect": 0.52, "fill": 1.1, "rise": 0.65,
		"lump": 0.16, "leaf": "elliptic", "leaf_cm": 4.0, "gloss": 0.4},
	# --- hedges. `clip` 1 = freshly clipped (every twig ends on the face),
	# 0 = shaggy; `shape` = HEDGE_SHAPES.
	"hedge_boxwood": {"habit": "hedge", "shape": "box", "clip": 0.95, "stems": 8,
		"stem_cm": 1.8, "open": 0.0, "spray_m": 0.14, "aspect": 0.62, "fill": 1.15,
		"body": 1.5, "rise": 0.3, "droop": 0.0, "lump": 0.03, "leaf": "paddle",
		"leaf_cm": 2.0, "gloss": 0.45},
	"hedge_yew": {"habit": "hedge", "shape": "taper", "clip": 0.92, "stems": 7,
		"stem_cm": 3.0, "open": 0.0, "spray_m": 0.20, "aspect": 0.5, "fill": 1.15,
		"body": 1.5, "rise": 0.35, "droop": 0.0, "lump": 0.03, "leaf": "needle",
		"leaf_cm": 2.4, "gloss": 0.25},
	"hedge_privet": {"habit": "hedge", "winter_twigs": 420, "shape": "round", "clip": 0.75, "stems": 12,
		"stem_cm": 1.8, "open": 0.04, "spray_m": 0.24, "aspect": 0.54, "fill": 1.1,
		"body": 1.3, "rise": 0.5, "droop": 0.0, "lump": 0.06, "leaf": "elliptic",
		"leaf_cm": 4.0, "gloss": 0.4},
	"hedge_arborvitae": {"habit": "hedge", "shape": "taper", "clip": 0.6, "stems": 6,
		"stem_cm": 4.0, "open": 0.0, "spray_m": 0.34, "aspect": 0.5, "fill": 1.15,
		"body": 1.4, "rise": 0.85, "droop": 0.0, "lump": 0.10, "leaf": "scale",
		"leaf_cm": 9.0, "gloss": 0.15},
	"hedge_hemlock": {"habit": "hedge", "shape": "taper", "clip": 0.7, "stems": 6,
		"stem_cm": 3.0, "open": 0.0, "spray_m": 0.30, "aspect": 0.56, "fill": 1.1,
		"body": 1.4, "rise": 0.2, "droop": 0.2, "lump": 0.07, "leaf": "needle",
		"leaf_cm": 1.7, "gloss": 0.15},
	"hedge_beech": {"habit": "hedge", "winter_twigs": 400, "shape": "box", "clip": 0.85, "stems": 9,
		"stem_cm": 2.4, "open": 0.03, "spray_m": 0.26, "aspect": 0.6, "fill": 1.1,
		"body": 1.3, "rise": 0.4, "droop": 0.0, "lump": 0.05, "leaf": "elliptic",
		"leaf_cm": 6.5, "gloss": 0.2},
	"hedge_mixed": {"habit": "hedge", "winter_twigs": 400, "shape": "natural", "clip": 0.0, "stems": 16,
		"stem_cm": 2.6, "arch": 0.4, "open": 0.05, "spray_m": 0.40, "aspect": 0.62,
		"fill": 1.0, "body": 1.1, "rise": 0.45, "droop": 0.15, "lump": 0.30,
		"leaf": "ovate", "leaf_cm": 6.0, "gloss": 0.1},
}


static func form_for(species: String) -> Dictionary:
	var base: Dictionary = FORMS["shrub"]
	if not FORMS.has(species) or species == "shrub":
		return base.duplicate()
	var out := base.duplicate()
	out.merge(FORMS[species] as Dictionary, true)
	return out


static func is_hedge(form: Dictionary) -> bool:
	return str(form.get("habit", "")) == "hedge"


## The form with the player's Tune look settings on it. Every key is neutral
## at its default, so an untouched style is the species' own form.
static func tuned_form(species: String, s: Dictionary) -> Dictionary:
	var f := form_for(species)
	f["stems"] = maxi(int(round(float(f["stems"])
		* clampf(float(s.get("shrub_stems", 1.0)), 0.2, 3.0))), 1)
	f["stem_cm"] = float(f["stem_cm"]) * clampf(float(s.get("shrub_stem_thickness", 1.0)), 0.3, 3.0)
	f["arch"] = clampf(float(f["arch"]) + float(s.get("shrub_arch", 0.0)), 0.0, 1.0)
	var size := clampf(float(s.get("shrub_leaf_size", 1.0)), 0.4, 2.5)
	f["spray_m"] = float(f["spray_m"]) * size
	f["leaf_cm"] = float(f["leaf_cm"]) * size
	f["fill"] = float(f["fill"]) * clampf(float(s.get("shrub_foliage", 1.0)), 0.2, 2.2)
	f["body"] = float(f["body"]) * clampf(float(s.get("shrub_foliage", 1.0)), 0.2, 1.6)
	f["open"] = clampf(float(f["open"]) + float(s.get("shrub_bare_base", 0.0)), 0.0, 0.8)
	f["lump"] = clampf(float(f["lump"]) * clampf(float(s.get("shrub_unevenness", 1.0)), 0.0, 3.0),
		0.0, 0.7)
	if is_hedge(f):
		f["clip"] = clampf(float(f.get("clip", 0.8)) + float(s.get("shrub_hedge_clip", 0.0)),
			0.0, 1.0)
		var shape := str(s.get("shrub_hedge_shape", ""))
		if shape in HEDGE_SHAPES:
			f["shape"] = shape
	return f


# --- the plant ---------------------------------------------------------------

## spec: {width, height} in metres. detail 1 = the near mesh, FAR_DETAIL =
## the far one (same draws, fewer and bigger sprays, three stems).
## Returns {"stems": [verts, uvs, normals, indices],
##          "leaves": [verts, uvs, normals, colors, indices],
##          "accents": [[pos, dir], ...] shoot ends on the outline}.
static func build(spec: Dictionary, form: Dictionary, seed: int, detail: float = 1.0) -> Dictionary:
	var w := maxf(float(spec.get("width", 1.4)), 0.15)
	var h := maxf(float(spec.get("height", 1.15)), 0.12)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var near := detail > 0.6
	var distant := detail < 0.12
	var P := _Plant.new()
	P.form = form
	P.w = w
	P.h = h
	P.hedge = is_hedge(form)
	P.length = HEDGE_SECTION_M + HEDGE_OVERLAP_M * 2.0 if P.hedge else w
	# Hedge sections of one kind all wobble alike, so any two of them meet.
	P.phase = [4.1, 1.7, 2.9, 0.6] if P.hedge else [rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU]
	var stems := _grow_stems(P, rng)
	var sv := PackedVector3Array()
	var su := PackedVector2Array()
	var sn := PackedVector3Array()
	var si := PackedInt32Array()
	var joints := PackedVector3Array()
	var drawn := 0
	for st in stems:
		var pts: PackedVector3Array = st["pts"]
		if near or (drawn < 5 and not distant):
			_tube(sv, su, sn, si, pts, float(st["r"]), near)
		drawn += 1
		for k in range(1, pts.size()):
			joints.append(pts[k])
			joints.append(pts[k - 1].lerp(pts[k], 0.5))
	var leaves := _grow_leaves(P, stems, joints, rng, detail, near, sv, su, sn, si)
	var fitted := _fit(P, sv, leaves[0])
	leaves[0] = fitted[1]
	return {"stems": [fitted[0], su, sn, si], "leaves": leaves, "accents": P.accents}


class _Plant:
	var form: Dictionary = {}
	var w := 1.0
	var h := 1.0
	var length := 1.0
	var hedge := false
	var phase: Array = [0.0, 0.0, 0.0, 0.0]
	var accents: Array = []

	## Outline radius (share of the half width) at height t.
	func profile(t: float) -> float:
		match str(form["habit"]):
			"upright":
				return lerpf(0.62, 1.0, smoothstep(0.0, 0.45, t)) \
					* pow(maxf(1.0 - pow(t, 4.0), 0.0), 0.5)
			"vase":
				return lerpf(0.45, 1.0, smoothstep(0.0, 0.62, t)) \
					* pow(maxf(1.0 - pow(t, 4.6), 0.0), 0.5)
			"level":
				return lerpf(0.78, 1.0, smoothstep(0.0, 0.35, t)) \
					* pow(maxf(1.0 - pow(t, 4.5), 0.0), 0.5)
			"low":
				return lerpf(0.94, 1.0, smoothstep(0.0, 0.3, t)) \
					* pow(maxf(1.0 - pow(t, 3.0), 0.0), 0.55)
			"crown":
				return pow(maxf(1.0 - pow(absf(t - 0.72) / 0.40, 2.4), 0.0), 0.5)
		return lerpf(0.86, 1.0, smoothstep(0.0, 0.3, t)) \
			* pow(maxf(1.0 - pow(t, 3.0), 0.0), 0.5)

	func lumps(az: float, t: float) -> float:
		var l := float(form["lump"])
		return 1.0 + l * (0.5 * sin(az * 2.0 + float(phase[0]) + t * 2.1) \
			+ 0.35 * sin(az * 3.0 + float(phase[1]) - t * 4.3) \
			+ 0.25 * sin(az * 5.0 + float(phase[2]) + t * 6.0))

	func shell(az: float, t: float) -> Vector3:
		var r := profile(t) * w * 0.5 * lumps(az, t)
		# The bumps fade toward the middle of the crown, or one twig there stands
		# over everything else.
		return Vector3(cos(az) * r, t * h * (1.0 + (lumps(az + 1.3, t) - 1.0) * 0.5
			* smoothstep(0.1, 0.7, profile(t))), sin(az) * r)

	func shell_normal(az: float, t: float) -> Vector3:
		var dt := 0.03
		var r0 := profile(clampf(t - dt, 0.0, 1.0)) * w * 0.5
		var r1 := profile(clampf(t + dt, 0.0, 1.0)) * w * 0.5
		var slope := (r0 - r1) / maxf(2.0 * dt * h, 0.001)
		return Vector3(cos(az), clampf(slope, -0.8, 4.0), sin(az)).normalized()

	## Half thickness of a hedge at height t, by shape.
	func hedge_half(t: float, x: float) -> float:
		var hw := w * 0.5
		match str(form.get("shape", "box")):
			"taper":
				hw *= lerpf(1.0, 0.70, t)
			"round":
				hw *= pow(maxf(1.0 - pow(maxf(t - 0.45, 0.0) / 0.55, 2.6), 0.0), 0.5)
			"natural":
				hw *= lerpf(0.86, 1.0, smoothstep(0.0, 0.35, t)) \
					* pow(maxf(1.0 - pow(t, 3.0), 0.0), 0.5)
		# Along the row the wobble has to match at both ends of a section, so
		# its period is the section itself.
		return hw * (1.0 + hedge_wobble(x, t))

	func hedge_wobble(x: float, t: float) -> float:
		var l := float(form["lump"])
		var u := x / HEDGE_SECTION_M * TAU
		return l * (0.5 * sin(u + float(phase[0])) * 0.6 + 0.4 * sin(u * 2.0 + float(phase[1]) + t * 4.0))

	func hedge_top(x: float) -> float:
		return h * (1.0 + hedge_wobble(x, 0.0) * 0.6)


static func _grow_stems(P: _Plant, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	var n := int(P.form["stems"])
	var arch := float(P.form["arch"])
	var r0 := float(P.form["stem_cm"]) / 200.0
	# Thickness follows the size the plant was authored at loosely: a shrub
	# twice as tall has stems ~1.5x as thick.
	for i in n:
		var pts := PackedVector3Array()
		var az := TAU * (float(i) + rng.randf_range(-0.35, 0.35)) / float(n)
		if P.hedge:
			var x := lerpf(-0.5, 0.5, (float(i) + rng.randf()) / float(n)) * HEDGE_SECTION_M
			var z := rng.randf_range(-0.18, 0.18) * P.w
			var top := P.hedge_top(x) * rng.randf_range(0.72, 0.92)
			var lean := Vector3(rng.randf_range(-0.12, 0.12), 0.0, rng.randf_range(-0.22, 0.22) * P.w)
			for k in 5:
				var s := float(k) / 4.0
				pts.append(Vector3(x, 0.0, z) + lean * s * s + Vector3.UP * top * s)
			out.append({"pts": pts, "r": r0 * rng.randf_range(0.7, 1.1)})
			continue
		# The root sits near the middle: canes of a thicket over a wider patch.
		var root_r := P.w * 0.5 * (0.10 + 0.22 * arch) * sqrt(rng.randf())
		var root := Vector3(cos(az) * root_r, 0.0, sin(az) * root_r)
		var t := rng.randf_range(0.62, 0.97)
		var bow := arch * rng.randf_range(0.75, 1.1)
		var az2 := az + rng.randf_range(-0.5, 0.5)
		if bow > 0.5:
			# A cane: up, over, and back down to t of the height.
			var reach := P.w * 0.5 * rng.randf_range(0.70, 0.98)
			var peak := P.h * rng.randf_range(0.62, 0.96)
			var end_y := P.h * rng.randf_range(0.10, 0.42)
			var away := Vector3(cos(az2), 0.0, sin(az2))
			for k in 8:
				var s := float(k) / 7.0
				var y := peak * sin(minf(s * 1.45, 1.0) * PI * 0.5)
				y = lerpf(y, end_y, smoothstep(0.5, 1.0, s) * bow)
				pts.append(root.lerp(away * reach, pow(s, 1.35)) * Vector3(1, 0, 1)
					+ Vector3.UP * y)
		else:
			var tip := P.shell(az2, t) * Vector3(0.82, 0.93, 0.82)
			var ctrl := root.lerp(tip, 0.25 + bow * 0.2)
			ctrl.y = tip.y * (0.62 + bow * 0.5)
			var kink := P.w * 0.035 * (1.0 + float(P.form["lump"]) * 3.0)
			for k in 6:
				var s := float(k) / 5.0
				var p := root.lerp(ctrl, s).lerp(ctrl.lerp(tip, s), s)
				if k > 0 and k < 5:
					p += Vector3(rng.randf_range(-kink, kink), 0.0, rng.randf_range(-kink, kink))
				pts.append(p)
		out.append({"pts": pts, "r": r0 * rng.randf_range(0.65, 1.15)})
	return out


static func _grow_leaves(P: _Plant, stems: Array, joints: PackedVector3Array,
		rng: RandomNumberGenerator, detail: float, near: bool,
		sv: PackedVector3Array, su: PackedVector2Array, sn: PackedVector3Array,
		si: PackedInt32Array) -> Array:
	var L := _Leaves.new()
	L.h = P.h
	var form := P.form
	var spray := float(form["spray_m"])
	var aspect := float(form["aspect"])
	# Never longer than a third of the plant, or a low one is three leaves.
	spray = minf(spray, maxf(P.w, P.h) * 0.42)
	var area := _outline_area(P)
	var want := float(form["fill"]) * area * 3.3 / (spray * spray * aspect)
	var n := clampi(int(want), MIN_SPRAYS, MAX_SPRAYS)
	# Capped: the sprays grow until they cover the plant again.
	var grow := clampf(sqrt(want / float(n)), 1.0, 2.4)
	if want < float(MIN_SPRAYS):
		grow = 1.0
	if detail < 0.999:
		var n2 := maxi(int(float(n) * detail), 12)
		grow *= sqrt(float(n) / float(n2)) * (0.92 if detail > 0.12 else 0.62)
		n = n2
	spray *= grow
	var droop := float(form["droop"])
	var rise := float(form["rise"])
	var face_up := float(form["face_up"])
	var open := float(form["open"])
	var clip := float(form.get("clip", 0.0)) if P.hedge else 0.0

	# --- the leafy mass inside
	var body_n := int(area * float(form["body"]) * 1.5 / maxf(spray * spray * 2.2, 0.0004)
		* (1.0 if near else 0.9))
	var distant := detail < 0.12
	var lo := 10 if near else (24 if P.hedge and not distant else 15)
	var hi := 170 if near else (60 if not distant else (34 if P.hedge else 16))
	body_n = clampi(body_n, mini(lo, hi), hi) if float(form["body"]) > 0.0 else 0
	var patch := sqrt(area * float(form["body"]) * 1.5 / float(maxi(body_n, 1))) * 1.15
	patch = clampf(patch, spray * 0.7, maxf(P.w, P.h) * 0.55)
	for i in body_n:
		var s := _surface_point(P, (float(i) + 0.5) / float(body_n), i, rng, open)
		var pos: Vector3 = s[0]
		var nrm: Vector3 = s[1]
		var depth := rng.randf_range(0.20, 0.46) if not P.hedge else 0.0
		var inner := pos
		if P.hedge:
			inner = pos - nrm * minf(spray * lerpf(0.55, 0.30, clip) + 0.02, P.w * 0.3)
		else:
			inner = pos * Vector3(1.0 - depth, 1.0 - depth * 0.7, 1.0 - depth)
		L.patch(inner, (nrm + _jitter(rng, 0.35)).normalized(), patch, rng)

	# --- sprays along the canes
	var n_along := int(float(n) * float(form["along"]))
	if n_along > 0 and not stems.is_empty():
		for i in n_along:
			var st: PackedVector3Array = stems[i % stems.size()]["pts"]
			var s := rng.randf_range(0.18, 1.0) * float(st.size() - 1)
			var k := mini(int(s), st.size() - 2)
			var p := st[k].lerp(st[k + 1], s - float(k))
			var dir := (st[k + 1] - st[k]).normalized()
			var side := dir.cross(Vector3.UP)
			side = side.normalized() if side.length_squared() > 1e-5 else Vector3.RIGHT
			var sgn := 1.0 if (i / stems.size()) % 2 == 0 else -1.0
			var out := (side * sgn * 0.9 + dir * 0.55 + Vector3.UP * (0.25 + rise)
				+ _jitter(rng, 0.3)).normalized()
			var nrm := (p * Vector3(1, 0.4, 1) + Vector3.UP * P.h * 0.35).normalized()
			L.spray(p, out, nrm, spray * rng.randf_range(0.75, 1.1), aspect, droop, face_up,
				clampf(0.25 - 0.3 * p.y / P.h + 0.15, 0.02, 0.4), rng, near)

	# --- rosettes on the shoot ends
	var n_tips := int(float(n) * float(form["tips"]))
	if n_tips > 0:
		var per := 6
		var ros := maxi(n_tips / per, 3)
		for i in ros:
			var s := _surface_point(P, (float(i) + 0.5) / float(ros), i, rng, open)
			var nrm: Vector3 = ((s[1] as Vector3) + Vector3.UP * rise * 1.4).normalized()
			var hub: Vector3 = (s[0] as Vector3) - (s[1] as Vector3) * spray * 0.45
			var a1 := nrm.cross(Vector3.UP)
			a1 = a1.normalized() if a1.length_squared() > 1e-5 else Vector3.RIGHT
			var a2 := nrm.cross(a1)
			var spin := rng.randf() * TAU
			for k in per:
				var a := spin + TAU * float(k) / float(per)
				var d := ((a1 * cos(a) + a2 * sin(a)) * rng.randf_range(0.8, 1.15)
					+ nrm * rng.randf_range(0.35, 0.8)).normalized()
				L.spray(hub, d, nrm, spray * rng.randf_range(0.8, 1.1), aspect, droop, 0.9,
					rng.randf_range(0.0, 0.12), rng, near)
			P.accents.append([hub + nrm * spray * 0.35, nrm])
			if near:
				_connect(sv, su, sn, si, joints, hub, rng)

	# --- twigs over the rest of the outline
	var n_shell := n - n_along - n_tips
	for i in n_shell:
		var s := _surface_point(P, (float(i) + 0.5) / float(n_shell), i, rng, open)
		var pos: Vector3 = s[0]
		var nrm: Vector3 = s[1]
		var depth := pow(rng.randf(), 1.7) * 0.42
		var l := spray * rng.randf_range(0.75, 1.15)
		var dir := (nrm * (1.15 - rise * 0.6) + Vector3.UP * rise * 1.1
			+ _jitter(rng, 0.55)).normalized()
		var tip := pos
		if P.hedge:
			# A clipped face: twigs end ON it. Shaggier = they run past it.
			tip = pos - nrm * depth * spray * 1.1 \
				+ nrm * (1.0 - clip) * rng.randf_range(-0.05, 0.55) * spray
			if nrm.y < 0.5:
				dir = (nrm * 0.8 + Vector3.UP * rise * 0.9
					+ Vector3(rng.randf_range(-0.9, 0.9), 0.0, 0.0)
					+ _jitter(rng, 0.3)).normalized()
			else:
				dir = (nrm * 0.8 + _jitter(rng, 0.9)).normalized()
		else:
			tip = pos * Vector3(1.0 - depth, 1.0 - depth * 0.6, 1.0 - depth)
		var base := tip - dir * l * 0.82
		base.y = maxf(base.y, 0.02)
		L.spray(base, dir, nrm, l, aspect, droop, face_up, depth, rng, near)
		if depth < 0.12:
			P.accents.append([tip, dir])
		if near and i % 3 == 0 and not P.hedge:
			_connect(sv, su, sn, si, joints, base, rng)
	# A leafless clipped hedge is a block of twigs, not a row of stalks: twigs
	# from the inside out, each one a place the next can grow from.
	var bare := int(float(form.get("winter_twigs", 0)) * (1.0 if near else 0.3))
	if P.hedge and bare > 0 and not distant:
		for i in bare:
			var s := _surface_point(P, fposmod(0.5 + 0.6180340 * float(i), 1.0), i, rng, 0.06)
			var inside := (1.0 - float(i) / float(bare)) * P.w * 0.32
			var to := (s[0] as Vector3) - (s[1] as Vector3) * inside
			_connect(sv, su, sn, si, joints, to, rng, 1.9 if near else 2.8, P.h * 0.30)
			joints.append(to)
	return [L.verts, L.uvs, L.normals, L.colors, L.indices]


static func _jitter(rng: RandomNumberGenerator, amount: float) -> Vector3:
	return Vector3(rng.randf_range(-amount, amount), rng.randf_range(-amount, amount) * 0.7,
		rng.randf_range(-amount, amount))


static func _outline_area(P: _Plant) -> float:
	if P.hedge:
		return 2.0 * (P.length * P.h + P.w * P.h) * 0.94 + P.length * P.w * 0.8
	var a := 0.0
	var open := float(P.form["open"])
	for k in 16:
		var t0 := lerpf(open, 1.0, float(k) / 16.0)
		var t1 := lerpf(open, 1.0, float(k + 1) / 16.0)
		var r0 := P.profile(t0) * P.w * 0.5
		var r1 := P.profile(t1) * P.w * 0.5
		a += PI * (r0 + r1) * sqrt(pow(r1 - r0, 2.0) + pow((t1 - t0) * P.h, 2.0))
	return maxf(a, 0.02)


## An even spread of points over the outline: [position, outward normal].
## u = 0..1 walks it, i turns the golden angle.
static func _surface_point(P: _Plant, u: float, i: int, rng: RandomNumberGenerator,
		open: float) -> Array:
	if P.hedge:
		return _hedge_point(P, u, i, rng, open)
	# Walk the outline from the bottom up by AREA, not by height, or the flat
	# top of a mound gets a handful of sprays.
	var total := 0.0
	var steps := 20
	var acc := PackedFloat32Array()
	for k in steps:
		var t0 := lerpf(open, 1.0, float(k) / float(steps))
		var t1 := lerpf(open, 1.0, float(k + 1) / float(steps))
		var r0 := P.profile(t0) * P.w * 0.5
		var r1 := P.profile(t1) * P.w * 0.5
		total += (r0 + r1) * sqrt(pow(r1 - r0, 2.0) + pow((t1 - t0) * P.h, 2.0)) + 1e-6
		acc.append(total)
	var target := u * total
	var kk := 0
	while kk < steps - 1 and acc[kk] < target:
		kk += 1
	var prev := acc[kk - 1] if kk > 0 else 0.0
	var f := (target - prev) / maxf(acc[kk] - prev, 1e-6)
	var t := lerpf(open, 1.0, (float(kk) + f) / float(steps))
	var az := float(i) * 2.39996 + rng.randf_range(-0.25, 0.25)
	return [P.shell(az, t), P.shell_normal(az, t)]


## Spread evenly by a low-discrepancy sequence (plain random points leave
## holes you can see through). The ends carry little: they only show where a
## row of sections stops.
static func _hedge_point(P: _Plant, u: float, i: int, rng: RandomNumberGenerator,
		open: float) -> Array:
	var q0 := fposmod(0.5 + 0.7548777 * float(i), 1.0)
	var q1 := fposmod(0.5 + 0.5698403 * float(i), 1.0)
	var side_a := 2.0 * P.length * P.h
	var top_a := P.length * P.w
	var end_a := 2.0 * P.w * P.h * 0.35
	var pick := u * (side_a + top_a + end_a)
	var x := (q0 - 0.5) * P.length
	if pick < side_a:
		var sgn := 1.0 if pick < side_a * 0.5 else -1.0
		var t := lerpf(open, 1.0, q1)
		var z := P.hedge_half(t, x)
		var dt := 0.04
		var slope := (P.hedge_half(clampf(t - dt, 0.0, 1.0), x)
			- P.hedge_half(clampf(t + dt, 0.0, 1.0), x)) / (2.0 * dt * P.h)
		return [Vector3(x, t * P.hedge_top(x), z * sgn),
			Vector3(0.0, clampf(slope, 0.0, 3.0), sgn).normalized()]
	if pick < side_a + top_a:
		# The top: as wide as the hedge still is near its top.
		var z2 := q1 * 2.0 - 1.0
		var t2 := 0.94 if str(P.form.get("shape", "box")) in ["round", "natural"] else 0.99
		return [Vector3(x, P.hedge_top(x), z2 * P.hedge_half(t2, x)), Vector3.UP]
	var ex := 0.5 if rng.randf() < 0.5 else -0.5
	var t3 := lerpf(open, 1.0, rng.randf())
	return [Vector3(ex * P.length, t3 * P.hedge_top(ex * P.length),
		rng.randf_range(-0.6, 0.6) * P.hedge_half(t3, ex * P.length)),
		Vector3(signf(ex), 0.0, 0.0)]


class _Leaves:
	var h := 1.0
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	## A leafy twig from `base` along `dir`: two lengths of card, so it bows.
	func spray(base: Vector3, dir: Vector3, out_n: Vector3, l: float, aspect: float,
			droop: float, face_up: float, depth: float, rng: RandomNumberGenerator,
			near: bool) -> void:
		var side := dir.cross(Vector3.UP)
		side = side.normalized() if side.length_squared() > 1e-5 else Vector3.RIGHT
		side = side.rotated(dir, rng.randf_range(-1.0, 1.0) * (1.0 - face_up) * PI * 0.62)
		var card_n := side.cross(dir).normalized()
		if card_n.y < 0.0:
			card_n = -card_n
		var half := side * l * aspect * 0.5
		var segs := 2 if near else 1
		var b0 := verts.size()
		var seed := rng.randf()
		var flip := rng.randf() < 0.5
		# Lit as part of the plant's round mass, a little by its own face.
		var n := (card_n * 0.35 + out_n + Vector3.UP * 0.15).normalized()
		for k in segs + 1:
			var f := float(k) / float(segs)
			var p := base + dir * l * f + Vector3.DOWN * droop * l * 0.55 * f * f
			var v0 := 0.0 if not flip else 0.5
			var v1 := 0.5 - v0
			for e in 2:
				var q := p + half * (1.0 if e == 1 else -1.0)
				q.y = maxf(q.y, 0.004)
				verts.append(q)
				uvs.append(Vector2(f, v0 if e == 0 else v1))
				normals.append(n)
				var hf := clampf(q.y / h, 0.0, 1.0)
				# Darker low down and deep in, where the sky does not reach.
				colors.append(Color(clampf(depth + 0.28 * (1.0 - hf), 0.0, 1.0), hf, seed, 1.0))
		for k in segs:
			var a := b0 + k * 2
			_tri(a, a + 2, a + 1, n)
			_tri(a + 1, a + 2, a + 3, n)

	## A leafy patch facing `n`, from the lower half of the texture.
	func patch(pos: Vector3, n: Vector3, size: float, rng: RandomNumberGenerator) -> void:
		var side := n.cross(Vector3.UP)
		side = side.normalized() if side.length_squared() > 1e-5 else Vector3.RIGHT
		side = side.rotated(n, rng.randf_range(-PI, PI))
		var up := n.cross(side).normalized()
		var hs := size * 0.5 * rng.randf_range(0.85, 1.2)
		var b0 := verts.size()
		var seed := rng.randf()
		var lit := (n * 0.9 + Vector3.UP * 0.2).normalized()
		for e in 4:
			var sx := -1.0 if e < 2 else 1.0
			var sy := -1.0 if e % 2 == 0 else 1.0
			var q := pos + side * sx * hs + up * sy * hs * 0.8
			q.y = maxf(q.y, 0.01)
			verts.append(q)
			uvs.append(Vector2(0.5 + sx * 0.5, 0.75 + sy * 0.25))
			normals.append(lit)
			var hf := clampf(q.y / h, 0.0, 1.0)
			colors.append(Color(0.60 + 0.3 * (1.0 - hf), hf, seed, 1.0))
		_tri(b0, b0 + 2, b0 + 1, lit)
		_tri(b0 + 1, b0 + 2, b0 + 3, lit)

	## Wound so the front face looks the way `n` does. Godot turns the normal
	## round on a back face, so a card wound the other way is lit from behind
	## and a sunny side comes out half black.
	func _tri(a: int, b: int, c: int, n: Vector3) -> void:
		if (verts[b] - verts[a]).cross(verts[c] - verts[a]).dot(n) > 0.0:
			indices.append_array([a, c, b])
		else:
			indices.append_array([a, b, c])


## A bare twig from the nearest stem to a spray, so leaves hang on something
## and a leafless shrub is a shrub.
static func _connect(sv: PackedVector3Array, su: PackedVector2Array, sn: PackedVector3Array,
		si: PackedInt32Array, joints: PackedVector3Array, to: Vector3,
		rng: RandomNumberGenerator, thick: float = 1.0, reach: float = INF) -> void:
	if joints.is_empty():
		return
	var best := joints[0]
	var best_d := INF
	for j in joints:
		if j.y > to.y + 0.02:
			continue
		var d := j.distance_squared_to(to)
		if d < best_d:
			best_d = d
			best = j
	if best_d == INF or best_d < 0.0009 or best_d > reach * reach:
		return
	var l := sqrt(best_d)
	_tube(sv, su, sn, si, PackedVector3Array([best, to + _jitter(rng, l * 0.04)]),
		clampf(l * 0.010, 0.0016, 0.008) * thick, false)


## A tapering three-sided stem along `pts`.
static func _tube(sv: PackedVector3Array, su: PackedVector2Array, sn: PackedVector3Array,
		si: PackedInt32Array, pts: PackedVector3Array, r: float, near: bool) -> void:
	var sides := 4 if near and r > 0.012 else 3
	var n := pts.size()
	var b0 := sv.size()
	for k in n:
		var dir := (pts[mini(k + 1, n - 1)] - pts[maxi(k - 1, 0)]).normalized()
		var a1 := dir.cross(Vector3.RIGHT)
		if a1.length_squared() < 0.05:
			a1 = dir.cross(Vector3.BACK)
		a1 = a1.normalized()
		var a2 := dir.cross(a1)
		var f := float(k) / float(n - 1)
		var rr := r * lerpf(1.0, 0.30, f)
		for i in sides + 1:
			var a := TAU * float(i) / float(sides)
			var d := a1 * cos(a) + a2 * sin(a)
			sv.append(pts[k] + d * rr)
			sn.append(d)
			su.append(Vector2(0.5 + 0.10 * sin(a), 1.0 - f))
	var stride := sides + 1
	for k in n - 1:
		for i in sides:
			var v0 := b0 + k * stride + i
			si.append_array([v0, v0 + 1, v0 + stride, v0 + 1, v0 + stride + 1, v0 + stride])


## Stretch what grew to exactly the authored width and height. A hedge keeps
## its length (the overlap is part of the design). Returns [stems, leaves].
static func _fit(P: _Plant, stems: PackedVector3Array, leaves: PackedVector3Array) -> Array:
	if leaves.is_empty():
		return [stems, leaves]
	# Sized by where nearly all the leaves end, so one stray twig does not
	# shrink the rest; the strays are then held to the top (and a hedge's
	# faces).
	var ys := PackedFloat32Array()
	var xs := PackedFloat32Array()
	var zs := PackedFloat32Array()
	for v in leaves:
		ys.append(v.y)
		xs.append(absf(v.x))
		zs.append(absf(v.z))
	ys.sort()
	xs.sort()
	zs.sort()
	var q := int(float(leaves.size() - 1) * 0.985)
	if ys[q] <= 0.001:
		return [stems, leaves]
	# The last few per cent of the height belong to the stray shoots.
	var soft := P.h * (0.03 if P.hedge else 0.10)
	var sy := (P.h - soft) / ys[q]
	var sz := P.w * 0.5 / maxf(zs[q], 0.005)
	var sx := 1.0
	if not P.hedge:
		sx = P.w * 0.5 / maxf(maxf(xs[q], zs[q]), 0.005)
		sz = sx
	var hz := P.w * 0.5 * (1.0 if P.hedge else 1.12)
	var hx := 1e6 if P.hedge else hz
	for i in leaves.size():
		var v := leaves[i]
		leaves[i] = Vector3(clampf(v.x * sx, -hx, hx), _soft_top(v.y * sy, P.h, soft),
			clampf(v.z * sz, -hz, hz))
	for i in stems.size():
		var v := stems[i]
		stems[i] = Vector3(v.x * sx, clampf(v.y * sy, 0.0, P.h), v.z * sz)
	for a in P.accents:
		var p: Vector3 = a[0]
		a[0] = Vector3(p.x * sx, p.y * sy, p.z * sz)
	return [stems, leaves]


## Heights past h - soft run out smoothly toward h instead of piling up on it.
static func _soft_top(y: float, h: float, soft: float) -> float:
	var over := y - (h - soft)
	return y if over <= 0.0 else h - soft + soft * (1.0 - exp(-over / soft))


# --- the texture -------------------------------------------------------------

static func texture(spec: Dictionary, form: Dictionary, seed: int) -> ImageTexture:
	return ImageTexture.create_from_image(VegBroadleafBuilder.finalize_cutout(
		image(spec, form, seed), VegBroadleafBuilder.ALPHA_CUT))


static func image(spec: Dictionary, form: Dictionary, seed: int) -> Image:
	var l := float(form["spray_m"])
	var top := VegBroadleafBuilder.leaf_image(spec, form, seed, l)
	var mass := VegBroadleafBuilder.leaf_mass_image(spec, form, seed + 1, l * 1.15)
	var img := Image.create(TEX_W, TEX_H, false, Image.FORMAT_RGBA8)
	var hh := VegBroadleafBuilder.TEX_H
	img.blit_rect(top, Rect2i(0, 0, TEX_W, hh), Vector2i.ZERO)
	img.blit_rect(mass, Rect2i(0, 0, TEX_W, hh), Vector2i(0, hh))
	return img
