class_name StreetLook
extends RefCounted

## The look of the mapped streets (F-058 phase 3b), the pure half: what each
## street carries (surface, paint, lanes), where stop lines and crossings go,
## how wet the road is at an hour, and the per-vertex data the street shader
## reads. `street_marks.gdshaderinc` and `street_look.gdshaderinc` mirror the
## constants below (the selftest reads them out of the shader text).
## Look only: nothing in the simulation reads any of this.

# --- the per-vertex data ---------------------------------------------------------------------------------------------
# UV    = (metres along the street, metres across: + is LEFT of the way the points run)
# UV2   = (half the paved width, where along the street this stretch's stop line or crossing is)
# COLOR = four bytes, the same on every corner of a stretch:
#   r = part + 8 x surface
#   g = paint: centre line (0 none, 1 broken, 2 double) + 4 x edge lines + 8 x lane lines
#   b = lanes + 16 x one way (0 both ways, 1 with the points, 2 against them)
#   a = mark (0 none, 1 stop line, 2 crossing, 3 crossing with stop lines)
#       + 4 x which halves stop (1 the right half, 2 the left half) + 16 x keep left

const PART_ROAD := 0
const PART_WALK := 1    # kerb and sidewalk
const PART_SOFT := 2    # the soft edge of a street with no kerb
const PART_PLATE := 3   # a junction: no lanes, no paint
const PART_SKIRT := 4   # what hangs under an edge

const SURF_ASPHALT := 0
const SURF_CONCRETE := 1
const SURF_SETT := 2
const SURF_DIRT := 3
const SURF_GRAVEL := 4

const CENTRE_NONE := 0
const CENTRE_BROKEN := 1
const CENTRE_DOUBLE := 2
const PAINT_EDGE := 4
const PAINT_LANES := 8

const MARK_NONE := 0
const MARK_STOP := 1
const MARK_ZEBRA := 2
const MARK_BOTH := 3

# --- paint sizes (m); street_marks.gdshaderinc holds the same numbers ------------------------------------------------
## A line is 4 to 6 inches wide (MUTCD 3A.06); a broken line is 10 ft of paint
## and 30 ft of gap; a stop line 12 to 24 inches.
const LINE_W := 0.12
const DASH_ON := 3.05
const DASH_PERIOD := 12.2
const EDGE_INSET := 0.3
const DOUBLE_OFF := 0.11
const STOP_W := 0.45
const ZEBRA_LEN := 3.0
const ZEBRA_BAR := 0.5
const ZEBRA_PERIOD := 1.0
const STOP_BACK := 2.6
## Broken lines keep this far clear of a stop line or crossing, and a stop line's
## own side of the junction is kept clear this far ahead of it (m).
const MARK_CLEAR := 0.5
const STOP_AHEAD := 6.0
## No centre line on a street narrower than this half width.
const MIN_CENTRE_HALF_W := 2.6
## A deck narrower than this (half its paved width, m) gets no edge lines.
const DECK_EDGE_MIN_HALF_W := 1.5

## A mapped node this close to a street's middle line is on it (m).
const NODE_ON_M := 1.5
## A stop line or crossing keeps this far from a junction's mouth (m).
const MOUTH_M := 1.6
## A stop line and a crossing this close along a street are one mark (m).
const MERGE_M := 7.0
## A stretch takes a mark no further than this from its middle (m).
const MARK_REACH_M := 14.0

# --- wet roads (estimates) --------------------------------------------------------------------------------------------
## A road dries with this time constant (h); puddles last longer.
const WET_TAU_H := 1.6
const POOL_TAU_H := 5.0
## Rain (mm, weighted by how long ago it fell) that wets the road through, where
## puddles start, and how much more fills them.
const WET_FULL_MM := 0.8
const POOL_FROM_MM := 2.0
const POOL_SPAN_MM := 9.0
const WET_HOURS := 12

## Ploughed: what is left of the snow on the driven part (plans/SNOW_PLAN.md).
const PLOUGH_KEEP := 0.15

## Yearly rain under which road edges are dusty, and over which they are not (mm).
const DUST_DRY_MM := 250.0
const DUST_WET_MM := 900.0

## Sealed cracks in old asphalt (street_look.gdshaderinc holds the same numbers).
const CRACK_HW := 0.008
const CRACK_RUN_M := 17.0
const CRACK_KNOT_M := 4.0
const CRACK_JAG_M := 0.4
const CRACK_CROSS_M := 9.0

## What the photo may say asphalt is (linear brightness): shadows, cars and
## trees over the road pull its middle colour down, so it is held in this range,
## and only this share of its hue is kept (the verge is green, asphalt is not).
const TINT_LUM_MIN := 0.24
const TINT_LUM_MAX := 0.38
const TINT_HUE_KEEP := 0.2
## The surface's noise texture (street.gdshader mirrors the three tile sizes):
## how many metres one copy covers where it is read as mottle, grain, and the
## slow fields (hollows, broad tone).
const TILE_MID := 9.0
const TILE_FINE := 1.9
const TILE_FAR := 53.0
const NOISE_PX := 256
## No line's paint reaches further than this from its middle (m).
const NEAR_M := 0.2
## The small picture of the ground the dirt roads take their colour from (px a side).
const GROUND_PX := 256

## Where the centre line is yellow: the United States, Canada and Mexico.
## [lat0, lat1, lon0, lon1]
const YELLOW_CENTRE := [
	[14.0, 72.0, -170.0, -52.0],
]

const PAVED_PAINT := ["motorway", "trunk", "primary", "secondary", "tertiary"]


static func pack_flags(part: int, surface: int, paint: int, lanes: int, oneway: int, mark: int) -> Color:
	return Color(float(part + 8 * surface) / 255.0, float(paint) / 255.0,
		float(clampi(lanes, 0, 15) + 16 * oneway) / 255.0, float(mark) / 255.0)


static func unpack_flags(c: Color) -> Dictionary:
	var r := roundi(c.r * 255.0)
	var g := roundi(c.g * 255.0)
	var b := roundi(c.b * 255.0)
	var a := roundi(c.a * 255.0)
	return {"part": r % 8, "surface": r / 8, "paint": g, "centre": g % 4, "edge": (g & PAINT_EDGE) != 0,
		"lane_lines": (g & PAINT_LANES) != 0, "lanes": b % 16, "oneway": (b / 16) % 4,
		"mark": a % 4, "halves": (a / 4) % 4, "left": (a / 16) % 2 == 1, "mark_bits": a}


static func mark_bits(kind: int, halves: int, left: bool) -> int:
	return kind + 4 * halves + (16 if left else 0)


## What a street is made of.
static func surface_code(tags: Dictionary, cls: String, dirt: bool) -> int:
	var s := str(tags.get("surface", "")).to_lower()
	if s.begins_with("concrete"):
		return SURF_CONCRETE
	if s in ["sett", "cobblestone", "unhewn_cobblestone", "paving_stones", "bricks", "brick"]:
		return SURF_SETT
	if s in ["gravel", "fine_gravel", "compacted", "pebblestone"]:
		return SURF_GRAVEL
	if dirt or cls == "track":
		return SURF_DIRT
	return SURF_ASPHALT


## 0 both ways, 1 one way with the chain's points, 2 one way against them.
static func oneway_of(net: StreetNet, c: Dictionary) -> int:
	if net == null or net.g == null or not c.has("a"):
		return 0
	var g := net.g
	var a := int(c["a"])
	var pts: PackedVector2Array = c["pts"]
	if a < 0 or a >= g.adj.size() or pts.size() < 2:
		return 0
	for e in (g.adj[a] as PackedInt32Array):
		if g.nodes[g.other(e, a)].distance_squared_to(pts[1]) > 0.01:
			continue
		var d := g.e_dir[e]
		if d == 0:
			return 0
		return 1 if (d == 1) == (g.e_a[e] == a) else 2
	return 0


## Whether a chain's points run the way the mapped way's own points do (so the
## way's "left" is the chain's left). True when it cannot be told.
static func runs_with_way(net: StreetNet, c: Dictionary) -> bool:
	if net == null or net.g == null or not c.has("a"):
		return true
	var g := net.g
	var a := int(c["a"])
	var pts: PackedVector2Array = c["pts"]
	if a < 0 or a >= g.adj.size() or pts.size() < 2:
		return true
	for e in (g.adj[a] as PackedInt32Array):
		if g.nodes[g.other(e, a)].distance_squared_to(pts[1]) <= 0.01:
			return g.e_a[e] == a
	return true


## Lanes across the whole street.
static func lanes_of(tags: Dictionary, cls: String, oneway: int) -> int:
	if tags.has("lanes"):
		var l := str(tags["lanes"]).to_int()
		if l >= 1 and l <= 10:
			return l
	if oneway != 0:
		return 2 if cls in ["motorway", "trunk"] else 1
	return 2


## Which lines a street carries. Dirt, gravel and sett carry none, and so do
## residential and service streets and tracks.
static func paint_code(cls: String, surface: int, oneway: int, lanes: int, half_w: float) -> int:
	if surface != SURF_ASPHALT and surface != SURF_CONCRETE:
		return 0
	var centre := CENTRE_NONE
	var edge := false
	var lane := false
	if cls in ["motorway", "trunk", "primary"]:
		edge = true
		lane = true
		centre = CENTRE_DOUBLE
	elif cls == "secondary":
		edge = true
		lane = true
		centre = CENTRE_BROKEN
	elif cls == "tertiary":
		lane = true
		centre = CENTRE_BROKEN
	elif cls.ends_with("_link"):
		edge = true
	else:
		return 0
	# Two or more lanes each way with nothing between them: a solid double line.
	if oneway == 0 and lanes >= 4 and centre != CENTRE_NONE:
		centre = CENTRE_DOUBLE
	if oneway != 0 or half_w < MIN_CENTRE_HALF_W:
		centre = CENTRE_NONE
	if oneway == 0 and (lanes < 4 or lanes % 2 == 1):
		lane = false
	if oneway != 0 and lanes < 2:
		lane = false
	return centre + (PAINT_EDGE if edge else 0) + (PAINT_LANES if lane else 0)


## On a bridge the carriageway's edge is always lined (phase 5c): there is no verge to
## show where it ends, and the parapet stands right beside it. Paved streets wide
## enough for a car only; whatever else the street is painted with stays.
static func deck_paint(code: int, surface: int, half_w: float) -> int:
	if (surface != SURF_ASPHALT and surface != SURF_CONCRETE) or half_w < DECK_EDGE_MIN_HALF_W:
		return code
	return code | PAINT_EDGE


## What a junction's plate is made of: the surface most of its arms' width has
## (`arms` = [[surface, paved half width]]); on a tie the harder one.
static func plate_surface(arms: Array) -> int:
	var sum := {}
	for a: Array in arms:
		var k := int(a[0])
		sum[k] = float(sum.get(k, 0.0)) + maxf(float(a[1]), 0.1)
	var best := SURF_ASPHALT
	var most := -1.0
	for k: int in [SURF_ASPHALT, SURF_CONCRETE, SURF_SETT, SURF_GRAVEL, SURF_DIRT]:
		if float(sum.get(k, 0.0)) > most * 1.05 and sum.has(k):
			most = float(sum[k])
			best = k
	return best


## Whether the centre line is yellow at this place (white everywhere else).
static func yellow_centre(lat: float, lon: float) -> bool:
	for b: Array in YELLOW_CENTRE:
		if lat >= float(b[0]) and lat <= float(b[1]) and lon >= float(b[2]) and lon <= float(b[3]):
			return true
	return false


## The centre line's colour (linear).
static func centre_color(lat: float, lon: float) -> Color:
	return Color(0.78, 0.56, 0.05) if yellow_centre(lat, lon) else Color(0.72, 0.72, 0.7)


# --- the shader's paint, in GDScript (the selftest's mirror) ----------------------------------------------------------

## How much of a pixel `f` wide at x the band |x - c| < hw covers.
static func band(x: float, c: float, hw: float, f: float) -> float:
	var fw := maxf(f, 1e-4)
	return clampf((x - c + hw) / fw + 0.5, 0.0, 1.0) - clampf((x - c - hw) / fw + 0.5, 0.0, 1.0)


static func pulse_int(x: float, on: float, period: float) -> float:
	var k := floorf(x / period)
	return k * on + minf(x - k * period, on)


## How much of a pixel `f` long at s a broken line's paint covers.
static func dash(s: float, f: float) -> float:
	var fw := maxf(f, 1e-3)
	return (pulse_int(s + fw * 0.5, DASH_ON, DASH_PERIOD) - pulse_int(s - fw * 0.5, DASH_ON, DASH_PERIOD)) / fw


## The way traffic on one half runs along the street: +1 with the points.
## `lat` + is the left of the points' direction.
static func travel_dir(lat: float, oneway: int, left: bool) -> int:
	if oneway == 1:
		return 1
	if oneway == 2:
		return -1
	return 1 if (lat < 0.0) != left else -1


## [lo, hi] along the street between which no dash of a broken line is painted
## near a mark ([] = no mark). A stop line that stops one half keeps its own
## side of the junction clear for STOP_AHEAD.
static func clear_zone(mark: int, halves: int, left: bool, oneway: int, mark_s: float) -> Array:
	if mark == MARK_NONE:
		return []
	var reach := MARK_CLEAR
	if mark == MARK_STOP:
		reach += STOP_W * 0.5
	elif mark == MARK_ZEBRA:
		reach += ZEBRA_LEN * 0.5
	else:
		reach += STOP_BACK + STOP_W * 0.5
	var lo := mark_s - reach
	var hi := mark_s + reach
	if mark != MARK_ZEBRA and (halves == 1 or halves == 2):
		if travel_dir(-1.0 if halves == 1 else 1.0, oneway, left) > 0:
			hi = mark_s + maxf(reach, STOP_AHEAD)
		else:
			lo = mark_s - maxf(reach, STOP_AHEAD)
	return [lo, hi]


## 1 where a dash of a broken line may be painted at `s`, 0 for a dash any part
## of which lies in the mark's clear zone (whole dashes go: no stubs).
static func dash_clear(s: float, mark: int, halves: int, left: bool, oneway: int, mark_s: float) -> float:
	var z := clear_zone(mark, halves, left, oneway, mark_s)
	if z.is_empty():
		return 1.0
	var k0 := floorf(s / DASH_PERIOD) * DASH_PERIOD
	return 0.0 if (k0 < float(z[1]) and k0 + DASH_ON > float(z[0])) else 1.0


## [white paint 0..1, centre-colour paint 0..1] at a point of a street, as the
## shader paints it (`fs`, `fl` = the pixel's size along and across, m).
static func paint_at(s: float, lat: float, w: float, flags: Dictionary, mark_s: float, fs: float = 0.001,
		fl: float = 0.001) -> Vector2:
	if int(flags.get("part", 0)) != PART_ROAD:
		return Vector2.ZERO
	var white := 0.0
	var cen := 0.0
	var centre := int(flags.get("centre", 0))
	var ow := int(flags.get("oneway", 0))
	var lanes := int(flags.get("lanes", 2))
	var edge_at := w - EDGE_INSET
	var mark := int(flags.get("mark", 0))
	var halves := int(flags.get("halves", 0))
	var left := bool(flags.get("left", false))
	var clear := dash_clear(s, mark, halves, left, ow, mark_s)
	if centre == CENTRE_BROKEN:
		cen = band(lat, 0.0, LINE_W * 0.5, fl) * dash(s, fs) * clear
	elif centre == CENTRE_DOUBLE:
		cen = band(lat, -DOUBLE_OFF, LINE_W * 0.5, fl) + band(lat, DOUBLE_OFF, LINE_W * 0.5, fl)
	if bool(flags.get("edge", false)):
		var e := band(absf(lat), edge_at, LINE_W * 0.5, fl)
		# A one-way road's left edge takes the centre colour.
		if ow != 0 and (lat > 0.0) == (ow == 1):
			cen += e
		else:
			white += e
	if bool(flags.get("lane_lines", false)) and lanes >= 2:
		var lw := 2.0 * edge_at / float(lanes)
		var u := (lat + edge_at) / lw
		var k := floorf(u + 0.5)
		if k >= 1.0 and k <= float(lanes) - 1.0 and not (ow == 0 and centre != 0 and int(k) * 2 == lanes):
			white += band((u - k) * lw, 0.0, LINE_W * 0.5, fl) * dash(s, fs) * clear
	if mark != MARK_NONE:
		var ds := s - mark_s
		var keep := 1.0
		if mark >= MARK_ZEBRA:
			var zone := band(ds, 0.0, ZEBRA_LEN * 0.5, fs)
			var bars := (pulse_int(lat + w + fl * 0.5 + 64.0, ZEBRA_BAR, ZEBRA_PERIOD)
				- pulse_int(lat + w - fl * 0.5 + 64.0, ZEBRA_BAR, ZEBRA_PERIOD)) / maxf(fl, 1e-3)
			keep = 1.0 - band(ds, 0.0, ZEBRA_LEN * 0.5 + 0.3, fs)
			white = white * keep + zone * bars * band(lat, 0.0, edge_at, fl)
			cen *= keep
		if mark == MARK_STOP or mark == MARK_BOTH:
			var on := (halves & 1) != 0 if lat < 0.0 else (halves & 2) != 0
			if on:
				var dir := travel_dir(lat, ow, left)
				var c := -float(dir) * STOP_BACK if mark == MARK_BOTH else 0.0
				var span := band(lat, 0.0, edge_at, fl) if ow != 0 \
					else band(absf(lat), (edge_at + 0.1) * 0.5, (edge_at - 0.1) * 0.5, fl)
				white = maxf(white, band(ds, c, STOP_W * 0.5, fs) * span)
	return Vector2(clampf(white, 0.0, 1.0), clampf(cen, 0.0, 1.0))


# --- sealed cracks, in GDScript (the selftest's mirror of stl_cracks) -------------------------------------------------

static func _fract(x: float) -> float:
	return x - floorf(x)


## stl_hash( vec2( x, y ) ).
static func hash2(x: float, y: float) -> float:
	var qx := _fract(x * 0.1031)
	var qy := _fract(y * 0.1031)
	var qz := qx
	var d := qx * (qy + 33.33) + qy * (qz + 33.33) + qz * (qx + 33.33)
	return _fract((qx + d + qy + d) * (qz + d))


## A jagged value along one line: straight runs between knots.
static func jag(x: float, seed_v: float) -> float:
	var i := floorf(x)
	return lerpf(hash2(i, seed_v), hash2(i + 1.0, seed_v), x - i)


## Where the long crack lies across the street at `a` metres along.
static func crack_lat(a: float, w: float) -> float:
	return w * 0.8 * (jag(a / CRACK_KNOT_M, 7.0) - 0.5) + 0.16 * (jag(a / CRACK_JAG_M, 11.0) - 0.5)


## How dark the cracks make the point `a` m along and `b` m across a street of
## half width `w`, 0..1 (`soft` = the line's soft half width). Every crack is
## the graph of a function: the long one of the distance along, the ones across
## of the distance across, a twig of the distance along. None can close on itself,
## and a twig (early in a 9 m cell) never meets a crack across (late in it).
static func crack_at(a: float, b: float, w: float, soft: float) -> float:
	var out := 0.0
	var on := smoothstep(0.5, 0.58, jag(a / CRACK_RUN_M, 5.0))
	var off := b - crack_lat(a, w)
	if on > 0.0:
		out = (1.0 - smoothstep(CRACK_HW, soft, absf(off))) * on
		var k := floorf(a / CRACK_CROSS_M)
		var r := hash2(k, 41.0)
		var u := a - (k + 0.05 + 0.25 * _fract(r * 7.31)) * CRACK_CROSS_M
		var length := 1.0 + 1.8 * _fract(r * 13.7)
		if r > 0.45 and u > 0.0 and u < length:
			var m := (1.0 if r > 0.72 else -1.0) * (0.45 + 0.6 * _fract(r * 29.3))
			var d := absf(off - m * u - 0.07 * (jag(u / 0.27, k + 43.0) - 0.5) * minf(u * 4.0, 1.0))
			out = maxf(out, (1.0 - smoothstep(CRACK_HW, soft, d)) * on * (1.0 - smoothstep(0.7, 1.0, u / length)))
	var c := floorf(a / CRACK_CROSS_M)
	var q := hash2(c, 21.0)
	if q > 0.55:
		var at := (c + 0.7 + 0.25 * _fract(q * 9.7)) * CRACK_CROSS_M
		if absf(a - at) < 0.3 + soft:
			var d2 := absf(a - at - 0.4 * (jag(b / 0.9, c + 31.0) - 0.5))
			var part := 1.0
			if q > 0.78 and on > 0.0:
				part = smoothstep(-soft, soft, off * (1.0 if _fract(q * 3.3) > 0.5 else -1.0))
			out = maxf(out, (1.0 - smoothstep(CRACK_HW, soft, d2)) * part)
	return out


# --- stop lines and crossings from the mapped nodes -------------------------------------------------------------------

## What a mapped node paints on the road: a MARK_ value (0 = nothing).
static func mark_kind(tags: Dictionary) -> int:
	var hw := str(tags.get("highway", "")).to_lower()
	if hw == "stop" or hw == "traffic_signals":
		return MARK_STOP
	if hw != "crossing":
		return MARK_NONE
	var c := str(tags.get("crossing", "")).to_lower()
	var m := str(tags.get("crossing:markings", "")).to_lower()
	if c in ["unmarked", "no", "informal"] or m == "no":
		return MARK_NONE
	if c == "traffic_signals" or str(tags.get("crossing:signals", "")).to_lower() == "yes":
		return MARK_BOTH
	if c in ["marked", "zebra", "uncontrolled"] or (not m.is_empty() and m != "no"):
		return MARK_ZEBRA
	return MARK_NONE


static func is_paved(c: Dictionary) -> bool:
	var s := surface_code(c.get("tags", {}), str(c.get("cls", "")), bool(c.get("dirt", false)))
	return s != SURF_DIRT and s != SURF_GRAVEL


## {chain index: [[s, mark bits]] sorted by s}: the stop lines and crossings of
## every paved chain, from the streets pack's node table `nodes`
## ({xy, tags by index}), moved by `offset` (the map's registration). `left` =
## traffic keeps left here.
static func marks_for(net: StreetNet, nodes: Dictionary, offset: Vector2, left: bool) -> Dictionary:
	var out := {}
	var xy: PackedVector2Array = nodes.get("xy", PackedVector2Array())
	var tags: Dictionary = nodes.get("tags", {})
	if xy.is_empty() or tags.is_empty() or net == null:
		return out
	var cell := 64.0
	var grid := {}
	for ci in net.chains.size():
		var c: Dictionary = net.chains[ci]
		if bool(c.get("dead", false)) or not c.has("hs") or not is_paved(c):
			continue
		var pts: PackedVector2Array = c["pts"]
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var x0 := floori((minf(a.x, b.x) - NODE_ON_M) / cell)
			var x1 := floori((maxf(a.x, b.x) + NODE_ON_M) / cell)
			var z0 := floori((minf(a.y, b.y) - NODE_ON_M) / cell)
			var z1 := floori((maxf(a.y, b.y) + NODE_ON_M) / cell)
			for gz in range(z0, z1 + 1):
				for gx in range(x0, x1 + 1):
					var k := Vector2i(gx, gz)
					if not grid.has(k):
						grid[k] = {}
					(grid[k] as Dictionary)[ci] = true
	var raw := {}   # ci -> [[s, kind, toward, both]]
	for idx: Variant in tags:
		var i := int(idx)
		if i < 0 or i >= xy.size() or not (tags[idx] is Dictionary):
			continue
		var kind := mark_kind(tags[idx])
		if kind == MARK_NONE:
			continue
		var p := xy[i] + offset
		var here: Dictionary = grid.get(Vector2i(floori(p.x / cell), floori(p.y / cell)), {})
		for ci: int in here:
			var c: Dictionary = net.chains[ci]
			var nr := StreetNet.nearest(c, p)
			var s := float(nr[0])
			if StreetNet.point_at(c, s).distance_to(p) > NODE_ON_M:
				continue
			var total_m := float(c["L"])
			var lo := float(c["ca"]) + MOUTH_M
			var hi := total_m - float(c["cb"]) - MOUTH_M
			if hi - lo < 1.0:
				continue
			var at_a := s <= float(c["ca"]) + 0.5
			var at_b := s >= total_m - float(c["cb"]) - 0.5
			var toward := -1 if at_a else (1 if at_b else (-1 if s < total_m * 0.5 else 1))
			if (at_a or at_b) and kind != MARK_STOP:
				# A crossing mapped on the junction itself: each arm's own crossing is not known.
				if s <= 0.05 or s >= total_m - 0.05:
					continue
			if not raw.has(ci):
				raw[ci] = []
			(raw[ci] as Array).append([clampf(s, lo, hi), kind, toward, kind == MARK_BOTH and not at_a and not at_b])
	for ci: int in raw:
		var c: Dictionary = net.chains[ci]
		var ow := oneway_of(net, c)
		var list: Array = raw[ci]
		list.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
		# A stop line beside a crossing is one mark, at the crossing.
		var merged: Array = []
		for f: Array in list:
			var took := false
			if not merged.is_empty():
				var last: Array = merged[merged.size() - 1]
				if float(f[0]) - float(last[0]) < MERGE_M:
					var lk := int(last[1])
					var fk := int(f[1])
					if lk == fk or (lk == MARK_BOTH and fk == MARK_ZEBRA) or (lk == MARK_BOTH and fk == MARK_STOP):
						took = true
					elif lk == MARK_STOP and fk != MARK_STOP:
						merged[merged.size() - 1] = [f[0], MARK_BOTH, last[2], f[3]]
						took = true
					elif lk == MARK_ZEBRA and fk == MARK_STOP:
						merged[merged.size() - 1] = [last[0], MARK_BOTH, f[2], false]
						took = true
					elif lk == MARK_ZEBRA and fk == MARK_BOTH:
						merged[merged.size() - 1] = [last[0], MARK_BOTH, f[2], f[3]]
						took = true
			if not took:
				merged.append(f)
		var res: Array = []
		for f: Array in merged:
			var kind := int(f[1])
			var halves := 0
			if kind != MARK_ZEBRA:
				if bool(f[3]):
					halves = 3
				elif ow != 0:
					halves = 3 if (1 if ow == 1 else -1) == int(f[2]) else 0
				else:
					halves = 1 if travel_dir(-1.0, 0, left) == int(f[2]) else 2
				if halves == 0:
					if kind == MARK_STOP:
						continue
					kind = MARK_ZEBRA
			res.append([float(f[0]), mark_bits(kind, halves, left)])
		if not res.is_empty():
			out[ci] = res
	return out


## Where a chain's strip must be cut so every stretch has one nearest mark.
static func mark_cuts(marks: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for i in marks.size() - 1:
		out.append((float(marks[i][0]) + float(marks[i + 1][0])) * 0.5)
	return out


## [s, mark bits] of the mark a stretch whose middle is at `mid` takes ([0, 0] = none).
static func mark_near(marks: Array, mid: float) -> Array:
	var best := MARK_REACH_M
	var out := [0.0, 0]
	for m: Array in marks:
		var d := absf(float(m[0]) - mid)
		if d < best:
			best = d
			out = m
	return out


# --- wet roads ---------------------------------------------------------------------------------------------------------

## (wet 0..1, puddles 0..1) at `abs_h`: rain over the last hours, each hour's
## weighed by how long ago it fell. `rain_at(abs hour) -> mm/h` is the hourly
## rain (one value per whole hour is enough). A function of the clock alone.
static func wetness(rain_at: Callable, abs_h: float) -> Vector2:
	if not rain_at.is_valid() or not is_finite(abs_h):
		return Vector2.ZERO
	var h0 := floorf(abs_h)
	var wet := 0.0
	var pool := 0.0
	for k in WET_HOURS + 1:
		var a := h0 - float(k)            # this hour runs from a to b
		var b := minf(a + 1.0, abs_h)
		if b <= a:
			continue
		var r: Variant = rain_at.call(a + 0.5)
		var mm := float(r) if (r is float or r is int) else 0.0
		if not is_finite(mm) or mm <= 0.0:
			continue
		wet += mm * WET_TAU_H * (exp(-(abs_h - b) / WET_TAU_H) - exp(-(abs_h - a) / WET_TAU_H))
		pool += mm * POOL_TAU_H * (exp(-(abs_h - b) / POOL_TAU_H) - exp(-(abs_h - a) / POOL_TAU_H))
	return Vector2(clampf(wet / WET_FULL_MM, 0.0, 1.0), clampf((pool - POOL_FROM_MM) / POOL_SPAN_MM, 0.0, 1.0))


## How dusty road edges are here, 0..1, from a year's rain (mm; NAN = not known).
static func dust_for(annual_mm: float) -> float:
	if not is_finite(annual_mm):
		return 0.3
	return 1.0 - smoothstep(DUST_DRY_MM, DUST_WET_MM, annual_mm)


# --- the aerial photo's colour of the roads ---------------------------------------------------------------------------

static func _lin(v: float) -> float:
	return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)


## [[point, paved]] along the middle of every drawn stretch (StreetRibbon.quads), at most ~6000.
static func tint_samples(quads: Array) -> Array:
	var out: Array = []
	var total := 0.0
	for q: Array in quads:
		total += (q[0] as Vector2).distance_to(q[1])
	var step := maxf(6.0, total / 6000.0)
	for q: Array in quads:
		var a: Vector2 = q[0]
		var b: Vector2 = q[1]
		var surf := int(q[13]) if q.size() > 13 else SURF_ASPHALT
		var paved := surf != SURF_DIRT and surf != SURF_GRAVEL
		var n := maxi(1, int(a.distance_to(b) / step))
		for k in n:
			out.append([a.lerp(b, (float(k) + 0.5) / float(n)), paved])
	return out


## {paved: Color, dirt: Color} (linear; alpha 0 = not known): the middle colour
## of the photo at the samples ([[point, paved]]). `img` covers the square of
## half size `half_m` round `centre` (north up). Worker-safe.
static func photo_tint(samples: Array, img: Image, centre: Vector2, half_m: float) -> Dictionary:
	var out := {"paved": Color(0, 0, 0, 0), "dirt": Color(0, 0, 0, 0)}
	if img == null or img.is_empty() or half_m <= 1.0:
		return out
	var w := img.get_width()
	var h := img.get_height()
	var got := {"paved": [], "dirt": []}
	for sm: Array in samples:
		var p: Vector2 = (sm[0] as Vector2) - centre
		var u := p.x / (2.0 * half_m) + 0.5
		var v := p.y / (2.0 * half_m) + 0.5
		if u <= 0.0 or v <= 0.0 or u >= 1.0 or v >= 1.0:
			continue
		var px := img.get_pixel(clampi(int(u * w), 0, w - 1), clampi(int(v * h), 0, h - 1))
		(got["paved" if bool(sm[1]) else "dirt"] as Array).append(Vector3(_lin(px.r), _lin(px.g), _lin(px.b)))
	for key: String in got:
		var a: Array = got[key]
		if a.size() < 24:
			continue
		a.sort_custom(func(x: Vector3, y: Vector3) -> bool: return x.x + x.y + x.z < y.x + y.y + y.z)
		# The middle half: cars, paint and shadows are at the ends.
		var sum := Vector3.ZERO
		var n := 0
		for i in range(a.size() / 4, a.size() * 3 / 4):
			sum += a[i]
			n += 1
		sum /= float(maxi(n, 1))
		out[key] = Color(sum.x, sum.y, sum.z, 1.0)
	if (out["paved"] as Color).a > 0.5:
		out["paved"] = paved_tint(out["paved"])
	return out


## What asphalt is taken to be from the photo's middle colour of the paved roads:
## its brightness, held in a sane range, and a small share of its hue.
static func paved_tint(c: Color) -> Color:
	var lum := 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
	if lum <= 1e-5:
		return Color(TINT_LUM_MIN, TINT_LUM_MIN, TINT_LUM_MIN, c.a)
	var want := clampf(lum, TINT_LUM_MIN, TINT_LUM_MAX)
	var k := want / lum
	return Color(lerpf(want, c.r * k, TINT_HUE_KEEP), lerpf(want, c.g * k, TINT_HUE_KEEP), lerpf(want, c.b * k, TINT_HUE_KEEP), c.a)


## The streets' noise texture: NOISE_PX a side, tiling, with mipmaps.
## r = mottle (about eight lumps across), g = grain, b = where a road's hollows
## are (five across), a = broad tone (two or three across). Made once, in code.
static func noise_image() -> Image:
	var chans: Array = []
	for spec: Array in [[8.0, 3, 11], [56.0, 2, 23], [5.0, 2, 37], [2.5, 1, 53]]:
		var fn := FastNoiseLite.new()
		fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		fn.seed = int(spec[2])
		fn.frequency = float(spec[0]) / float(NOISE_PX)
		fn.fractal_type = FastNoiseLite.FRACTAL_FBM if int(spec[1]) > 1 else FastNoiseLite.FRACTAL_NONE
		fn.fractal_octaves = int(spec[1])
		var im := fn.get_seamless_image(NOISE_PX, NOISE_PX, false, false, 0.25, true)
		if im.get_format() != Image.FORMAT_L8:
			im.convert(Image.FORMAT_L8)
		chans.append(im.get_data())
	var n := NOISE_PX * NOISE_PX
	var data := PackedByteArray()
	data.resize(n * 4)
	var r: PackedByteArray = chans[0]
	var g: PackedByteArray = chans[1]
	var b: PackedByteArray = chans[2]
	var a: PackedByteArray = chans[3]
	for i in n:
		var o := i * 4
		data[o] = r[i]
		data[o + 1] = g[i]
		data[o + 2] = b[i]
		data[o + 3] = a[i]
	var img := Image.create_from_data(NOISE_PX, NOISE_PX, false, Image.FORMAT_RGBA8, data)
	img.generate_mipmaps()
	return img


## A small, smoothed copy of the photo (GROUND_PX a side): the colour of the
## ground beside a dirt road, which the road is drawn close to. Worker-safe.
## It shrinks `img` itself (the photo is large; no second copy is made).
static func ground_picture(img: Image) -> Image:
	if img == null or img.is_empty():
		return null
	if img.is_compressed():
		img.decompress()
	if img.get_format() != Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGB8)
	# Halving averages; a plain resize from far up would pick single pixels.
	while img.get_width() >= GROUND_PX * 4 and img.get_height() >= GROUND_PX * 4:
		img.shrink_x2()
	img.resize(GROUND_PX, GROUND_PX, Image.INTERPOLATE_BILINEAR)
	return img
