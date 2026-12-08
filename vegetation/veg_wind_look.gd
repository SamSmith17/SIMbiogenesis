class_name VegWindLook
extends RefCounted

## Wind you can see (F-048 slice 4): the rules for the steady LEAN of plants in
## strong wind, the GUST field that travels downwind across a canopy, and how
## much loose DEBRIS (leaves, needles, twigs) is in the air.
##
## Pure and autoload-free. vegetation/veg_wind_look.gdshaderinc is the
## line-for-line MIRROR of the lean and gust functions here: edit both.
## vegetation/veg_wind_look_selftest.gd parses the include's constants.
##
## LOOK ONLY. Nothing here is read by energy, turbines, people or the sim.
##
## Numbers. Wind drag on a rigid body grows with v^2, but plants streamline
## ("reconfigure") so their drag, and with it the bend, grows more slowly at
## high speed (Vogel 1989; de Langre 2008, "Effects of wind on plants", Annu.
## Rev. Fluid Mech. 40). The curve below has that shape: quadratic at first,
## levelling off. Its constants (calm speed, reference speed, largest angles,
## bend heights, gust size, debris thresholds) are ESTIMATES tuned to read
## like photographs of trees in gales and hurricanes, not measurements.

## Below this wind (m/s) nothing leans: calm and light air are exactly the
## sway-about-upright the game always drew.
const LEAN_CALM_MS := 3.0
## The wind over calm at which the lean reaches half its largest angle.
const LEAN_REF_MS := 20.0
## Largest lean of a trunk far above its base (radians, about 31 degrees).
const LEAN_MAX_RAD := 0.55
## Height (m) over which a trunk turns from upright at the base to its lean.
const LEAN_H0_M := 6.0
## Grass lies over much further, and bends within centimetres of the ground.
const GRASS_LEAN_MAX_RAD := 0.9
const GRASS_LEAN_H0_M := 0.12
## A material's wind_strength at or above this leans fully; 0 (the impostor
## bake, a still studio) leans not at all. Bark carries 0.3 x the foliage's
## wind_strength, so the lean must NOT scale with it: only this gate.
const STRENGTH_GATE := 0.0005

## The gust field: fronts ACROSS the wind that travel downwind. Two waves along
## the wind (GUST_PERIOD_M / GUST_KA = 120 m and / GUST_KB = 72 m apart), each
## bent along its length by a slow wave across the wind, so a front is wavy
## and broken, not a ruled line. KA and KB are whole numbers: the field
## repeats every GUST_PERIOD_M along the wind, which lets the drift be wrapped.
const GUST_PERIOD_M := 360.0
const GUST_KA := 3.0
const GUST_KB := 5.0
## The bends repeat every this many metres across the wind.
const GUST_CROSS_M := 400.0
const GUST_BEND_A := 0.7
const GUST_BEND_B := 0.9
const GUST_B_SHARE := 0.8
const GUST_GAIN := 0.36
## Gusts show from this wind (m/s) and fully from GUST_FULL_MS. Below, the
## field is not even evaluated: ordinary weather is today's look.
const GUST_FROM_MS := 6.0
const GUST_FULL_MS := 14.0
## In a lull the local wind falls this share of the gust excess UNDER the mean.
const GUST_LULL := 0.5
## The sheen: full from this gust intensity; how much each kind of plant shows
## (estimates), and the lift itself (x (1 + GAIN x sheen) + PALE x sheen).
const SHEEN_GUST_FULL := 0.4
const SHEEN_CONIFER := 0.22
const SHEEN_BROADLEAF := 0.5
const SHEEN_SHRUB := 0.4
const SHEEN_GRASS := 0.55
const SHEEN_GAIN := 0.6
const SHEEN_PALE := Vector3(0.04, 0.05, 0.035)
## The field travels at this share of the mean wind (gusts ride the wind at
## canopy height, a little slower than the 10 m wind).
const GUST_TRAVEL := 0.8

## Debris: none below DEBRIS_FROM_MS of local wind, all of it at DEBRIS_FULL_MS.
const DEBRIS_FROM_MS := 14.0
const DEBRIS_FULL_MS := 30.0
## Trees within reach for the air to be full of their leaves.
const DEBRIS_TREES_FULL := 10.0

## Batches keep this much room for a bent crown (wind for the margin, and how
## much taller than its mesh an instance may be drawn).
const CULL_WIND_MS := 40.0
const CULL_SCALE := 1.3


## Lean angle (radians) far above the base at a wind speed. 0 up to
## LEAN_CALM_MS, rising, never past `max_rad`.
static func lean_rad(speed_ms: float, max_rad: float = LEAN_MAX_RAD) -> float:
	if not is_finite(speed_ms):
		return 0.0
	var u := maxf(speed_ms - LEAN_CALM_MS, 0.0) / LEAN_REF_MS
	var u2 := u * u
	return max_rad * u2 / (1.0 + u2)


## Downwind offset (m) of a point `h_m` above the base: 0 at the base, with
## no kink there, and a slope that never exceeds `theta`.
static func lean_offset_m(h_m: float, theta: float, h0: float = LEAN_H0_M) -> float:
	var h := maxf(h_m, 0.0)
	return theta * h * h / (h + h0)


## How far the same point comes DOWN, so a bent trunk keeps its length
## (to second order: half the offset squared over the height).
static func lean_drop_m(h_m: float, offset_m: float) -> float:
	return 0.5 * offset_m * offset_m / maxf(h_m, 0.001)


## The lean as a world offset: (downwind x, -drop, downwind z).
static func lean_world(h_m: float, theta: float, h0: float, downwind: Vector2) -> Vector3:
	var d := lean_offset_m(h_m, theta, h0)
	return Vector3(downwind.x * d, -lean_drop_m(maxf(h_m, 0.0), d), downwind.y * d)


## A world vector in an instance's own frame (its basis may turn and scale).
static func to_local(b: Basis, w: Vector3) -> Vector3:
	return Vector3(
		w.dot(b.x) / maxf(b.x.dot(b.x), 1e-8),
		w.dot(b.y) / maxf(b.y.dot(b.y), 1e-8),
		w.dot(b.z) / maxf(b.z.dot(b.z), 1e-8))


## The gust field at a world spot, 0 (lull) .. 1 (gust). `drift.x` is how far
## the field has travelled along the wind (step_drift; y is spare).
static func gust_field(xz: Vector2, drift: Vector2, downwind: Vector2) -> float:
	var d := downwind.normalized() if downwind.length_squared() > 1e-8 else Vector2(0.0, 1.0)
	var s := (xz.dot(d) - drift.x) * (TAU / GUST_PERIOD_M)
	var c := xz.dot(Vector2(-d.y, d.x)) * (TAU / GUST_CROSS_M)
	var f := sin(GUST_KA * s + GUST_BEND_A * sin(c)) + GUST_B_SHARE * sin(GUST_KB * s + GUST_BEND_B * sin(2.0 * c + 1.0))
	return clampf(0.5 + f * GUST_GAIN, 0.0, 1.0)


## How much of the gust field shows at a mean wind speed (0..1).
static func gust_weight(speed_ms: float) -> float:
	return smoothstep(GUST_FROM_MS, GUST_FULL_MS, speed_ms)


## The gust at a plant: (the wind it feels, the sheen 0..1). The wind is the
## mean, less in a lull, the gust speed in a gust. The sheen is the passing
## gust seen as a lighter band (leaf undersides, bent grass); it is full from
## a gust intensity of SHEEN_GUST_FULL. Both are (mean, 0) in ordinary wind.
## `gust_intensity` = (gust - mean) / mean, as the driver pushes it.
static func gust_at(speed_ms: float, gust_intensity: float, xz: Vector2, drift: Vector2,
		downwind: Vector2) -> Vector2:
	var gw := gust_weight(speed_ms)
	var w := gw * gust_intensity
	if w <= 0.0:
		return Vector2(speed_ms, 0.0)
	var f := gust_field(xz, drift, downwind)
	return Vector2(speed_ms * (1.0 + w * ((1.0 + GUST_LULL) * f - GUST_LULL)),
		gw * minf(gust_intensity / SHEEN_GUST_FULL, 1.0) * f)


static func local_speed(speed_ms: float, gust_intensity: float, xz: Vector2,
		drift: Vector2, downwind: Vector2) -> float:
	return gust_at(speed_ms, gust_intensity, xz, drift, downwind).x


## How strongly a kind of plant shows the sheen (by the shaders' wind_profile:
## 0 conifer, 1 broadleaf, 2 shrub, 3 grass). Needles barely change; broad
## leaves turn their pale undersides up and grass lies over.
static func sheen_amount(wind_profile: float) -> float:
	if wind_profile < 0.5:
		return SHEEN_CONIFER
	if wind_profile < 1.5:
		return SHEEN_BROADLEAF
	if wind_profile < 2.5:
		return SHEEN_SHRUB
	return SHEEN_GRASS


## The sheen on a colour: lighter and a little paler. 0 = unchanged.
static func sheen_lift(albedo: Color, sheen: float) -> Color:
	return Color(albedo.r * (1.0 + SHEEN_GAIN * sheen) + SHEEN_PALE.x * sheen,
		albedo.g * (1.0 + SHEEN_GAIN * sheen) + SHEEN_PALE.y * sheen,
		albedo.b * (1.0 + SHEEN_GAIN * sheen) + SHEEN_PALE.z * sheen, albedo.a)


## Carries the field downwind for `dt` seconds (0 while the world is paused).
## Integrated, so a change of speed never moves the field at once; wrapped to
## the field's period. The drift is a distance ALONG the wind (x; y stays 0).
static func step_drift(drift: Vector2, downwind: Vector2, speed_ms: float, dt: float) -> Vector2:
	if not is_finite(speed_ms) or not is_finite(dt) or dt <= 0.0:
		return drift
	if downwind.length_squared() < 1e-8:
		return drift
	return Vector2(fposmod(drift.x + maxf(speed_ms, 0.0) * GUST_TRAVEL * dt, GUST_PERIOD_M), 0.0)


## What the shaders add to a vertex for the LEAN (the mirror of the include's
## lean block), returned in the instance's own frame.
##   v_local   the vertex, model space, after growth
##   basis     the instance's basis (MODEL_MATRIX's 3x3); origin_xz its place
##   strength  the material's wind_strength; grass = wind_profile > 2.5
static func lean_local(v_local: Vector3, basis: Basis, origin_xz: Vector2, speed_ms: float,
		gust_intensity: float, downwind: Vector2, drift: Vector2, strength: float,
		grass: bool = false) -> Vector3:
	var gate := clampf(strength / STRENGTH_GATE, 0.0, 1.0)
	if gate <= 0.0:
		return Vector3.ZERO
	var v_loc := local_speed(speed_ms, gust_intensity, origin_xz, drift, downwind)
	if v_loc <= LEAN_CALM_MS:
		return Vector3.ZERO
	var theta := lean_rad(v_loc, GRASS_LEAN_MAX_RAD if grass else LEAN_MAX_RAD) * gate
	var h_m := v_local.y * basis.y.length()
	return to_local(basis, lean_world(h_m, theta, GRASS_LEAN_H0_M if grass else LEAN_H0_M,
		downwind.normalized()))


## The hazard's LOOK floor: a damaging-winds event (or its Settings preview) on
## a still day must still read as a gale. Identity when the hazard carries no
## floor (HazardState.blank: 0).
static func apply_look_floor(speed_ms: float, gust_ms: float, hz: Dictionary) -> Vector2:
	var fs := float(hz.get("wind_look_floor_ms", 0.0))
	var fg := float(hz.get("gust_look_floor_ms", 0.0))
	if not is_finite(fs) or fs <= 0.0:
		fs = 0.0
	if not is_finite(fg) or fg <= 0.0:
		fg = 0.0
	if fs <= 0.0 and fg <= 0.0:
		return Vector2(speed_ms, gust_ms)
	var s := maxf(speed_ms, fs)
	return Vector2(s, maxf(maxf(gust_ms, fg), s))


## Share of the debris emitter in use at a local wind speed (0..1).
static func debris_amount(local_speed_ms: float) -> float:
	if not is_finite(local_speed_ms):
		return 0.0
	return smoothstep(DEBRIS_FROM_MS, DEBRIS_FULL_MS, local_speed_ms)


## Debris needs plants to come from: 0 with no trees near, 1 from
## DEBRIS_TREES_FULL trees.
static func debris_presence(trees_near: int) -> float:
	return clampf(float(trees_near) / DEBRIS_TREES_FULL, 0.0, 1.0)


## Colour of what is in the air. `broadleaf_share` 0 = conifers (needles and
## twigs), 1 = broadleaves (leaves in the season's colour; bare twigs in winter).
static func debris_color(season: Dictionary, broadleaf_share: float) -> Color:
	var autumn := clampf(float(season.get("autumn", 0.0)), 0.0, 1.0)
	var coverage := clampf(float(season.get("leaf_coverage", 1.0)), 0.0, 1.0)
	var twig := Color(0.36, 0.26, 0.15)
	var leaf := Color(0.30, 0.42, 0.14).lerp(Color(0.90, 0.62, 0.10), autumn * 0.8) \
			.lerp(Color(0.62, 0.22, 0.06), autumn * autumn * 0.35)
	var broad := twig.lerp(leaf, coverage)
	var needle := Color(0.24, 0.30, 0.14).lerp(twig, 0.35)
	return needle.lerp(broad, clampf(broadleaf_share, 0.0, 1.0))


## The three colours the debris shader takes: broad leaves in the season's
## colour, needles, and bare twigs.
static func debris_colors(season: Dictionary) -> Dictionary:
	var autumn := clampf(float(season.get("autumn", 0.0)), 0.0, 1.0)
	var leaf := Color(0.30, 0.42, 0.14).lerp(Color(0.90, 0.62, 0.10), autumn * 0.8)
	leaf = leaf.lerp(Color(0.62, 0.22, 0.06), autumn * autumn * 0.35)
	return {
		"leaf": leaf,
		"needle": Color(0.20, 0.29, 0.13),
		"twig": Color(0.36, 0.26, 0.15),
	}


## The debris atlas: DEBRIS_CELLS shapes in a row, each drawn along the cell's
## x. 0 an oval leaf, 1 a lobed leaf, 2 a needle sprig, 3 a twig.
const DEBRIS_CELLS := 4
## Width over length of each shape (the quad a particle draws).
const DEBRIS_ASPECT: Array[float] = [0.5, 0.95, 0.45, 0.3]
## Length in metres, shortest and longest, per shape (real sizes: leaves 4 to
## 9 cm, a sprig 6 to 12, a twig 12 to 30).
const DEBRIS_LEN_MIN: Array[float] = [0.04, 0.05, 0.06, 0.12]
const DEBRIS_LEN_MAX: Array[float] = [0.09, 0.09, 0.12, 0.30]
## Share of the debris that is twigs; the rest is leaves or sprigs by the
## broadleaf share of the trees near.
const DEBRIS_TWIG_SHARE := 0.18


static func _seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-9), 0.0, 1.0)
	return p.distance_to(a + ab * t)


## Is the point inside shape `cell`? u, v in -1..1 across the cell (u along
## the shape). Shapes keep clear of the cell's edge so mipmaps do not bleed.
static func debris_shape(cell: int, u: float, v: float) -> bool:
	if absf(u) > 0.95 or absf(v) > 0.95:
		return false
	var q := Vector2(u, v * DEBRIS_ASPECT[clampi(cell, 0, DEBRIS_CELLS - 1)])
	match cell:
		0:
			# A pointed oval, widest behind its middle, on a short stalk.
			var c := (u - 0.12) / 0.82
			var k := 1.0 - c * c
			if k > 0.0 and absf(q.y) < 0.42 * pow(k, 0.75) * (1.0 - 0.22 * u):
				return true
			return u < -0.6 and u > -0.94 and absf(q.y) < 0.028
		1:
			if u < -0.55 and absf(q.y) < 0.03:
				return u > -0.94
			var th := atan2(q.y, q.x)
			return q.length() < 0.4 + 0.47 * pow(absf(cos(2.5 * th)), 0.7)
		2:
			if absf(q.y) < 0.03 and absf(u) < 0.93:
				return true
			for i in 10:
				var x0 := -0.85 + 0.17 * float(i)
				if _seg_dist(q, Vector2(x0, 0.0), Vector2(x0 + 0.18, 0.38)) < 0.024:
					return true
				if _seg_dist(q, Vector2(x0, 0.0), Vector2(x0 + 0.18, -0.38)) < 0.024:
					return true
			return false
		_:
			if absf(u) < 0.93 and absf(q.y - 0.1 * sin(3.0 * u)) < 0.045:
				return true
			return _seg_dist(q, Vector2(0.0, 0.0), Vector2(0.45, 0.24)) < 0.035


## The atlas image (RGBA8, mipmaps): alpha is the shape, the colour a grey
## shade (a darker midrib on the leaves) the shader multiplies its colour by.
## The colour outside a shape is the shape's own, so mipmaps stay clean.
static func debris_atlas_image(cell_px: int = 64) -> Image:
	var n := maxi(cell_px, 8)
	var img := Image.create(n * DEBRIS_CELLS, n, false, Image.FORMAT_RGBA8)
	for cell in DEBRIS_CELLS:
		for y in n:
			var v := (float(y) + 0.5) / float(n) * 2.0 - 1.0
			for x in n:
				var u := (float(x) + 0.5) / float(n) * 2.0 - 1.0
				# Four taps a texel: a soft edge for the scissor to cut.
				var cover := 0.0
				for s in 4:
					var du := (float(s % 2) - 0.5) / float(n)
					var dv := (float(s >> 1) - 0.5) / float(n)
					if debris_shape(cell, u + du, v + dv):
						cover += 0.25
				var shade := 1.0
				if cell <= 1:
					shade = 1.0 - 0.3 * exp(-absf(v * DEBRIS_ASPECT[cell]) * 30.0)
				img.set_pixel(cell * n + x, y, Color(shade, shade, shade, cover))
	img.generate_mipmaps()
	return img


## Room a batch needs round its instances for crowns bent by a storm (m).
static func cull_margin_m(mesh_top_m: float) -> float:
	var h := maxf(mesh_top_m, 0.0) * CULL_SCALE
	return maxf(
		lean_offset_m(h, lean_rad(CULL_WIND_MS, LEAN_MAX_RAD), LEAN_H0_M),
		lean_offset_m(minf(h, 2.0), lean_rad(CULL_WIND_MS, GRASS_LEAN_MAX_RAD), GRASS_LEAN_H0_M))


## The same, from a batch's MultiMesh (0 with no mesh).
static func cull_margin_for(mm: MultiMesh) -> float:
	if mm == null or mm.mesh == null:
		return 0.0
	return cull_margin_m(mm.mesh.get_aabb().end.y)
