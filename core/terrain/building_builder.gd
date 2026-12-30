class_name BuildingBuilder
extends RefCounted

## Extrudes OSM building footprints onto the generated terrain with solid wall/roof
## materials (satellite drape on the ground already shows building roofs — draping
## extruded meshes too reads as doubled / floating copies).

const DEFAULT_HEIGHT_M := 8.0
const LEVELS_TO_METRES := 2.8
const MAX_HEIGHT_M := 200.0
const MIN_FOOTPRINT_AREA_M2 := 16.0
## The map's buildings are merged per square block this wide, not for the whole
## map, so the renderer can leave out the blocks no view or sun shadow needs.
## Measured on Berlin (12 000 buildings, 1080p): 26 to 27 ms of GPU as one mesh,
## 18 to 21 ms in 400 m blocks, the same picture (tools/bench/street_blocks_bench.gd).
const BLOCK_M := 400.0
const BLOCK_PREFIX := "Block_"
## Upper bound on footprints merged into the street meshes. Dense residential
## grids (e.g. Portland's ~10.7 k buildings inside the 3 km detail square) blew
## far past the old 800 cap, so ~93 % of houses silently never extruded — the
## crosshair still picked those un-built footprints and drew an amber roof-level
## outline over empty ground (the "floating highlight" + "most buildings missing"
## reports). 12 000 covers a full dense neighbourhood; when a mega-city exceeds
## it, build_buildings_node keeps the NEAREST N (distance-sorted) so the ring
## around the player stays solid instead of dropping an arbitrary array slice.
const MAX_BUILDINGS := 12000
## The foundation skirt embeds this far below the LOWEST corner sample so the
## downhill edge rests slightly into the ground instead of skimming DEM noise.
const FOUNDATION_SKIRT_M := 0.35
## Cap the auto-foundation height. The house body seats on the highest corner and
## the skirt runs down to the lowest; on a steep lot (or a lone DEM spike) that
## gap could balloon, so clamp it — beyond this the skirt just embeds at the cap.
const MAX_FOUNDATION_STEP_M := 6.0

## Building types that read as houses — default gabled when OSM has no roof:shape.
const RESIDENTIAL_TYPES := ["house", "detached", "residential", "semidetached_house",
	"semi", "bungalow", "terrace", "terraced_house", "farm", "farmhouse", "cabin",
	"hut", "dormitory", "static_caravan", "villa", "cottage"]
## Types that keep the flat default (big-box / multi-storey / utility).
const FLAT_TYPES := ["commercial", "retail", "industrial", "warehouse", "office",
	"supermarket", "school", "hospital", "university", "college", "civic",
	"government", "public", "apartments", "hotel", "garage", "garages", "parking",
	"service", "roof", "hangar"]
## Typical US residential pitch (~6:12) for defaulted gables.
const DEFAULT_GABLED_ANGLE_DEG := 28.0
## Untagged houses (F-023): walls are storeys x STOREY_M + PLATE_M, the roof
## rises pitch x run on top. A house under ONE_STOREY_MAX_M2 is one storey.
const STOREY_M := 2.7
const PLATE_M := 0.3
const ONE_STOREY_MAX_M2 := 120.0
const MAX_AUTO_RISE_M := 6.0
## Small outbuildings OSM marks as such: one low storey.
const OUTBUILDING_TYPES := ["shed", "hut", "cabin", "garage", "garages", "carport",
	"static_caravan", "caravan", "bungalow"]
## Fascia: the roof's edge drops this far below the roof plane at the overhang.
const FASCIA_M := 0.16
## Night light chips (one warm point per lit house, F-023).
const GLOW_SHADER := preload("res://core/terrain/building_glow.gdshader")
const GLOW_COLOR := Color(1.0, 0.70, 0.40)
const GLOW_LARGE_M2 := 250.0
## `building=yes` heuristic: small, elongated footprints read as houses.
const GABLED_YES_MAX_AREA_M2 := 350.0
const GABLED_YES_MIN_ASPECT := 1.2

## Procedural wall material modes — building_wall.gdshader branches on
## floor(UV2.x) of the wall surface. LAP (0) is the original lap-board path and
## must stay visually identical: meshes with no UV2 read (0,0) and land there.
enum WallMode { LAP = 0, TRAILER = 1, CORRUGATED = 2, PLYWOOD = 3, STUCCO = 4,
	BRICK = 5, BATTEN = 6, SHINGLE = 7, STONE = 8 }
## style["wall_mode"] value meaning "derive from tags/heuristics".
const WALL_MODE_AUTO := -1
## Footprints under this area read as trailer-town stock (mobile homes, plywood
## shacks) — the Bombay Beach case, where OSM has zero material tags and 336
## `building=house` ways are mostly ~40–60 m² trailers.
const SMALL_FOOTPRINT_M2 := 80.0

## Roof geo-UVs (UV2): every roof vertex carries the footprint's plan position
## normalized against the central "hyper" ortho square (TerrainLoader's
## HYPER_HALF_EXTENT references THIS const — one canonical value) so the roof
## shader can sample the real aerial photo geo-registered: UV2 (0,0) = NW corner
## of the patch (x=−500, z=−500; image row 0 = north, matching
## TerrainBuilder.build_mesh's drape UVs), (1,1) = SE. Buildings outside the
## patch get UV2 outside 0..1 and the shader falls back to procedural. Because
## UV2 is normalized against this fixed constant, meshes never rebuild when
## imagery arrives late.
const ORTHO_HALF_EXTENT_M := 500.0

## Facade elements (doors / windows) are solid boards: the casing lies ON the wall and the
## sash and glass sit back INSIDE its opening. Depths are from the wall's face, out positive.
const FACADE_FRAME_W_M := 0.06
const CASING_W_M := 0.09           ## the boards round an opening
const CASING_OUT_M := 0.028
const JAMB_W_M := 0.03             ## the frame lining the opening
const JAMB_IN_M := -0.09
const SASH_W_M := 0.045
const SASH_BACK_M := -0.075
const SASH_FRONT_M := -0.035
const GLASS_AT_M := -0.055
const SLAB_AT_M := -0.082          ## the panel of an opening with no room drawn behind it
const DORMER_AT_M := 0.09          ## a dormer's wall has no hole: its window stands on it, this far out
const DOOR_COLOR := Color(0.30, 0.19, 0.11)
const WINDOW_COLOR := Color(0.52, 0.64, 0.74)
const FACADE_SELECT_TINT := Color(1.0, 0.85, 0.3)
## Clear metre gap kept between adjacent facade elements on one wall.
const FACADE_LAYOUT_GAP_M := 0.5
const AREA_LIGHT_CAP := 8
const AREA_RANGE_M := 4.0
const WARM_LIGHT := Color(1.0, 0.72, 0.42)

## Per-batch build diagnostics — enabled only while build_buildings_node runs so
## build_single_building (the modal preview) never spams. Records why footprints
## are skipped so first-load "missing residential houses" is visible in the log.
static var _diag_enabled := false
static var _diag: Dictionary = {}


static func _diag_reset() -> void:
	_diag = {"pitched": 0, "flat": 0, "flat_fallback": 0, "tri_fail": 0,
		"too_few": 0, "no_geom": 0}


static func _bump(key: String) -> void:
	if _diag_enabled:
		_diag[key] = int(_diag.get(key, 0)) + 1


static func parse_height_m(tags: Dictionary) -> float:
	var from_levels := -1.0
	if tags.has("building:levels"):
		var lv := str(tags["building:levels"]).split("-")[0].split(";")[0].strip_edges().to_float()
		if not is_nan(lv) and lv > 0.0:
			from_levels = lv * LEVELS_TO_METRES
	var from_height := -1.0
	for key in ["height", "building:height"]:
		if tags.has(key):
			var parsed := _parse_length_to_metres(str(tags[key]))
			if parsed > 0.0:
				from_height = parsed
	if from_height > 0.0 and from_levels > 0.0:
		return clampf(minf(from_height, from_levels), 1.0, MAX_HEIGHT_M)
	if from_height > 0.0:
		return clampf(from_height, 1.0, MAX_HEIGHT_M)
	if from_levels > 0.0:
		return clampf(from_levels, 1.0, MAX_HEIGHT_M)
	return DEFAULT_HEIGHT_M


## OSM length tags may be metres, feet, or inches. Returns 0 when unparseable.
static func _parse_length_to_metres(raw: String) -> float:
	var s := raw.strip_edges().to_lower()
	if s.is_empty():
		return 0.0
	if s.contains("ft") or s.ends_with("'"):
		s = s.replace("feet", "").replace("foot", "").replace("ft", "").replace("'", "").strip_edges()
		var feet := s.to_float()
		return feet * 0.3048 if not is_nan(feet) and feet > 0.0 else 0.0
	if s.contains("in") or s.ends_with("\""):
		s = s.replace("inches", "").replace("inch", "").replace("in", "").replace("\"", "").strip_edges()
		var inches := s.to_float()
		return inches * 0.0254 if not is_nan(inches) and inches > 0.0 else 0.0
	s = s.trim_suffix("m").strip_edges()
	var metres := s.to_float()
	return metres if not is_nan(metres) and metres > 0.0 else 0.0


static func parse_roof_spec(tags: Dictionary) -> Dictionary:
	var shape := str(tags.get("roof:shape", tags.get("building:roof:shape", "flat"))).to_lower()
	var angle := 30.0
	if tags.has("roof:angle"):
		var av := str(tags["roof:angle"]).trim_suffix("°").strip_edges().to_float()
		if not is_nan(av):
			angle = clampf(av, 5.0, 60.0)
	var orient := str(tags.get("roof:orientation", "along")).to_lower()
	var dir_raw := str(tags.get("roof:direction", ""))
	var direction_deg := dir_raw.to_float() if dir_raw != "" else NAN
	var roof_h := 0.0
	if tags.has("roof:height"):
		roof_h = str(tags["roof:height"]).trim_suffix("m").strip_edges().to_float()
	return {
		"shape": shape,
		"angle_deg": angle,
		"orientation": orient,
		"direction_deg": direction_deg,
		"roof_height_m": roof_h,
	}


## Best-guess roof when OSM has no roof:shape: residential types default to a
## gabled roof, commercial/industrial stay flat, and bare `building=yes` falls
## back to a footprint heuristic. Explicit roof tags always win. The `source`
## key ("osm" | "default") records provenance for the Building Builder UI.
static func infer_roof_spec(tags: Dictionary, poly: PackedVector2Array) -> Dictionary:
	var spec := parse_roof_spec(tags)
	if tags.has("roof:shape") or tags.has("building:roof:shape"):
		spec["source"] = "osm"
		return spec
	spec["source"] = "default"
	var btype := str(tags.get("building", "")).to_lower()
	var gabled: bool
	if btype in RESIDENTIAL_TYPES:
		gabled = true
	elif btype in FLAT_TYPES:
		gabled = false
	else:
		gabled = footprint_area_m2(poly) < GABLED_YES_MAX_AREA_M2 \
			and _footprint_aspect(poly) >= GABLED_YES_MIN_ASPECT
	if gabled:
		spec["shape"] = "gabled"
		if not tags.has("roof:angle"):
			spec["angle_deg"] = DEFAULT_GABLED_ANGLE_DEG
	return spec


## OSM ways arrive in either winding; normalize to positive signed area in the
## XZ plane so wall quads always face outward and face orientation is
## deterministic downstream.
static func _ensure_ccw(poly: PackedVector2Array) -> PackedVector2Array:
	var area := 0.0
	for i in poly.size():
		var j := (i + 1) % poly.size()
		area += poly[i].x * poly[j].y - poly[j].x * poly[i].y
	if area < 0.0:
		var rev := poly.duplicate()
		rev.reverse()
		return rev
	return poly


## 2D cross (x,z plan view) of triangle p0→p1→p2. Positive = plan-CCW, which
## maps to a downward (-Y) face normal once lifted into 3D.
static func _plan_cross(p0: Vector2, p1: Vector2, p2: Vector2) -> float:
	return (p1 - p0).cross(p2 - p0)


## Perpendicular distance from p to the infinite line through a→b.
static func _perp_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var l := ab.length()
	if l < 1e-6:
		return p.distance_to(a)
	return absf((p - a).cross(ab)) / l


## Rescue pass for messy OSM footprints the ear-clipper rejects: drop
## consecutive duplicate vertices and near-collinear "spike" vertices (within
## 2 cm of the line through their neighbours). Returns the cleaned ring; the
## caller re-checks the size and winding.
static func _clean_poly(poly: PackedVector2Array) -> PackedVector2Array:
	var n := poly.size()
	if n < 3:
		return poly
	var dedup := PackedVector2Array()
	for i in n:
		var p := poly[i]
		if dedup.is_empty() or p.distance_squared_to(dedup[dedup.size() - 1]) > 1e-6:
			dedup.append(p)
	if dedup.size() >= 2 \
			and dedup[0].distance_squared_to(dedup[dedup.size() - 1]) < 1e-6:
		dedup.remove_at(dedup.size() - 1)
	if dedup.size() < 3:
		return dedup
	var out := PackedVector2Array()
	var m := dedup.size()
	for i in m:
		var prev := dedup[(i - 1 + m) % m]
		var cur := dedup[i]
		var nxt := dedup[(i + 1) % m]
		if _perp_dist(cur, prev, nxt) > 0.02:
			out.append(cur)
	return out if out.size() >= 3 else dedup


static func _footprint_aspect(poly: PackedVector2Array) -> float:
	if poly.size() < 3:
		return 1.0
	var min_x := poly[0].x
	var max_x := poly[0].x
	var min_z := poly[0].y
	var max_z := poly[0].y
	for p in poly:
		min_x = minf(min_x, p.x)
		max_x = maxf(max_x, p.x)
		min_z = minf(min_z, p.y)
		max_z = maxf(max_z, p.y)
	var w := max_x - min_x
	var d := max_z - min_z
	return maxf(w, d) / maxf(minf(w, d), 1.0)


static func footprint_area_m2(points: PackedVector2Array) -> float:
	if points.size() < 3:
		return 0.0
	var area := 0.0
	for i in points.size():
		var j := (i + 1) % points.size()
		area += points[i].x * points[j].y - points[j].x * points[i].y
	return absf(area) * 0.5


## Typical residential siding colours, hashed off the stable tag (deterministic
## per site) so a street reads as a varied-but-believable mix of painted houses:
## warm neutrals, greiges, sage/olive, colonial blue-grey, barn red, buttery
## yellow, slate, and clean whites.
const WALL_PALETTE: Array[Color] = [
	Color(0.86, 0.84, 0.79),  # warm white
	Color(0.78, 0.73, 0.62),  # tan / khaki
	Color(0.72, 0.72, 0.70),  # light grey
	Color(0.63, 0.66, 0.58),  # sage green
	Color(0.55, 0.60, 0.62),  # colonial blue-grey
	Color(0.70, 0.56, 0.48),  # muted terracotta
	Color(0.60, 0.36, 0.32),  # barn red
	Color(0.84, 0.78, 0.60),  # buttery yellow
	Color(0.50, 0.54, 0.52),  # slate green-grey
	Color(0.90, 0.89, 0.86)]  # off-white
## Shingle roofs default to near-black asphalt grey; OSM `roof:colour` overrides
## it. A tiny palette of dark grey shades keeps a street from looking
## rubber-stamped without drifting into the old brown/red mix that read as noise.
const DEFAULT_ROOF_COLOR := Color(0.15, 0.16, 0.18)  # near-black asphalt shingle
const ROOF_PALETTE: Array[Color] = [
	Color(0.15, 0.16, 0.18), Color(0.18, 0.19, 0.21),
	Color(0.12, 0.13, 0.14), Color(0.21, 0.22, 0.24)]


## Stable identity for a footprint: metre-rounded centroid (mirrors the solar
## array tag scheme) — survives re-fetches as long as the way's geometry holds.
static func building_tag(poly: PackedVector2Array) -> String:
	return tag_at(poly_centroid(poly))


static func tag_at(centroid: Vector2) -> String:
	return "bldg_%d_%d" % [roundi(centroid.x), roundi(centroid.y)]


## Effective build parameters for one building record + optional per-building
## style overrides, precedence style > OSM tags > defaults. Recognized style
## keys: roof_shape, roof_pitch_deg, wall_color / roof_color (Color, [r,g,b,a]
## array, or CSS string), height_m, base_y_offset_m, elements.
static func resolve_building_params(d: Dictionary, style: Dictionary,
		pack_id: String = BuildingStylePacks.DEFAULT_ID) -> Dictionary:
	var pts: Variant = d.get("points", PackedVector2Array())
	var poly: PackedVector2Array = pts if pts is PackedVector2Array else PackedVector2Array()
	# Normalize the footprint HERE (strip closing point, force CCW) so facade
	# element edge indices mean the same thing in the modal's picking math and
	# the mesh build (_append_footprint's own normalization becomes a no-op).
	if poly.size() >= 4 and poly[0].distance_squared_to(poly[poly.size() - 1]) < 0.01:
		poly = poly.slice(0, poly.size() - 1)
	if poly.size() >= 3:
		poly = _ensure_ccw(poly)
	var tags: Dictionary = d.get("tags", {})
	var height_m := TerrainBuilder.dict_float(d, "height_m", DEFAULT_HEIGHT_M)
	var style_h := TerrainBuilder.dict_float(style, "height_m", 0.0)
	if style_h > 0.0:
		height_m = clampf(style_h, 1.0, MAX_HEIGHT_M)
	var roof_v: Variant = d.get("roof", infer_roof_spec(tags, poly))
	var roof: Dictionary = (roof_v as Dictionary).duplicate() if roof_v is Dictionary \
		else infer_roof_spec(tags, poly)
	if str(style.get("roof_shape", "")) != "":
		roof["shape"] = str(style["roof_shape"])
		roof["source"] = "user"
	if style.has("roof_pitch_deg"):
		roof["angle_deg"] = clampf(
			TerrainBuilder.dict_float(style, "roof_pitch_deg", 30.0), 5.0, 60.0)
		roof["roof_height_m"] = 0.0
		roof["source"] = "user"
	if str(style.get("ridge_axis", "")) == "across":
		roof["orientation"] = "across"
	if style.has("skillion_flip") and bool(style["skillion_flip"]):
		roof["skillion_flip"] = true
	# A house with a floor plan: its walls stand as high as the plan's storeys.
	if style.has("wall_top_m") and float(style["wall_top_m"]) > 0.0:
		roof["wall_m"] = float(style["wall_top_m"])
	# A roof made of pieces (core/terrain/roof_pieces.gd): its own shape, and
	# the walls stand as high as the plan says, else below the highest ridge.
	if style.get("roof_pieces") is Array and not (style["roof_pieces"] as Array).is_empty():
		var rp := RoofPieces.normalize(style["roof_pieces"])
		if not rp.is_empty():
			roof["pieces"] = rp
			roof["shape"] = "pieces"
			roof["source"] = "user"
			if not (style.has("wall_top_m") and float(style["wall_top_m"]) > 0.0):
				roof["wall_m"] = clampf(height_m - RoofPieces.max_rise(rp), 0.5, height_m)
	# An extracted house (core/house/) carries the OSM tag its look was hashed
	# from, so turning and centring its outline changes nothing about it.
	var stable_tag := str(style.get("seed_tag", ""))
	if stable_tag == "":
		stable_tag = building_tag(poly)
	var hsh := stable_tag.hash()
	var pack_key := str(style.get("street_style", pack_id))
	var pack := BuildingStylePacks.get_pack(pack_key)
	var btype := str(tags.get("building", "")).to_lower()
	var house := _is_house(btype, poly)
	# Per-house picks inside the style, each from its own slice of the hash.
	var h_roof := hsh / 3
	# The pack's roof shape and pitch, only where OSM said nothing about it.
	if house and str(roof.get("source", "")) == "default" and not style.has("roof_shape"):
		var ps := BuildingStylePacks.pick_roof_shape(pack, h_roof)
		if ps != "":
			roof["shape"] = ps
		if str(roof.get("shape", "flat")) != "flat" and not tags.has("roof:angle"):
			roof["angle_deg"] = clampf(BuildingStylePacks.pick_pitch(pack, hsh / 29), 5.0, 55.0)
	var flat_roof := str(roof.get("shape", "flat")) in ["flat", ""]
	var roof_mat := "flat" if flat_roof else "shingle"
	if not flat_roof:
		var rm := str(tags.get("roof:material", "")).to_lower()
		if rm.contains("metal") or rm.contains("tin") or rm.contains("steel"):
			roof_mat = "metal"
		elif rm.contains("tile") or rm.contains("clay"):
			roof_mat = "tile"
		elif house:
			roof_mat = BuildingStylePacks.pick_roof_mat(pack, hsh / 31)
	if style.has("roof_material") and not flat_roof:
		roof_mat = str(style["roof_material"])
	var colors := resolve_building_colors(tags, stable_tag)
	if house and not tags.has("building:colour"):
		colors["wall"] = BuildingStylePacks.pick_wall_color(pack, hsh, colors["wall"])
	if house and not tags.has("roof:colour"):
		colors["roof"] = BuildingStylePacks.pick_roof_color(pack, hsh, colors["roof"], roof_mat)
	if style.has("wall_color"):
		colors["wall"] = style_color(style["wall_color"], colors["wall"])
	if style.has("roof_color"):
		colors["roof"] = style_color(style["roof_color"], colors["roof"])
	var wall_mode := resolve_wall_mode(tags, poly, stable_tag)
	if house and not tags.has("building:material"):
		var pm := BuildingStylePacks.pick_wall_mode(pack, hsh / 17)
		if pm >= 0:
			wall_mode = pm
	if style.has("wall_mode") and int(style["wall_mode"]) >= 0:
		wall_mode = clampi(int(style["wall_mode"]), WallMode.LAP, WallMode.STONE)
	var upper := -1
	var shutters := -1
	var trim := 0
	var chimney := false
	if house:
		upper = BuildingStylePacks.pick_upper_mode(pack, hsh / 37, wall_mode)
		shutters = BuildingStylePacks.pick_shutters(pack, hsh)
		trim = BuildingStylePacks.pick_trim(pack, hsh)
		chimney = not flat_roof and BuildingStylePacks.has_chimney(pack, hsh) \
			and not btype in OUTBUILDING_TYPES
	if wall_mode in [WallMode.TRAILER, WallMode.CORRUGATED, WallMode.STUCCO]:
		upper = -1
	if style.has("upper_wall_mode"):
		upper = clampi(int(style["upper_wall_mode"]), -1, WallMode.STONE)
	if style.has("shutters"):
		shutters = clampi(int(style["shutters"]), -1, 7)
	if style.has("trim"):
		trim = clampi(int(style["trim"]), 0, 7)
	if style.has("chimney"):
		chimney = bool(style["chimney"]) and not flat_roof
	# Height: storeys + the roof's real rise, unless OSM or the style gave one.
	if style_h <= 0.0 and not bool(d.get("height_fixed", false)) \
			and not height_is_tagged(tags) and not tags.is_empty():
		var storeys := auto_storeys(tags, poly)
		if storeys == 1 and house and bool(pack.get("two_storey", false)) \
				and footprint_area_m2(poly) >= 70.0 and not btype in OUTBUILDING_TYPES \
				and not tags.has("building:levels"):
			storeys = 2
		if storeys > 0:
			var wall_m := float(storeys) * STOREY_M + PLATE_M
			if btype in OUTBUILDING_TYPES and not tags.has("building:levels"):
				wall_m = 2.6
			var rise := roof_rise_m(roof, poly)
			roof["wall_m"] = wall_m
			height_m = wall_m + rise
	var overhang := float(pack.get("overhang_m", 0.0)) if house and not flat_roof else 0.0
	if style.has("overhang_m"):
		overhang = float(style["overhang_m"])
	var grammar := BuildingStylePacks.grammar_for(pack, btype, hsh / 41)
	if style.has("window_grammar"):
		grammar = int(style["window_grammar"])
	return {
		"poly": poly,
		"height_m": height_m,
		"roof": roof,
		"colors": colors,
		"base_offset_m": clampf(
			TerrainBuilder.dict_float(style, "base_y_offset_m", 0.0), -5.0, 5.0),
		"elements": BuildingFeatures.resolve_list(style.get("elements", [])),
		"wall_mode": wall_mode,
		"wall_code": wall_mode + 16 * (upper + 1) + 256 * (shutters + 1),
		"upper_wall_mode": upper,
		"shutters": shutters,
		"trim": trim,
		"roof_material": roof_mat,
		"chimney": chimney,
		"chimney_opts": chimney_opts(style),
		"wall_seed": float(stable_tag.hash() % 1024) / 1024.0,
		"foundation": str(style.get("foundation", "slab")),
		"skirt_m": float(style.get("skirt_m", 0.0)),
		"spout_drop_m": float(style.get("spout_drop_m", 0.0)),
		"spout_below": style.get("spout_below", PackedVector2Array()),
		"flat_cover": style.get("flat_cover"),
		"overhang_m": clampf(overhang, 0.0, 1.5),
		"grammar": grammar,
		"lit": float(style.get("lit_fraction", pack.get("lit", 0.5))),
		"street_style": pack_key,
		"corner_trim": bool(style.get("corner_trim", false)),
		"light_windows": bool(style.get("light_windows", false)),
		"preview_night": bool(style.get("_preview_night", false)),
	}


## A chimney's own options, {} when the style sets none (the hashed brick chimney near
## the ridge): `chimney_material` brick | stone, `chimney_at` [x, z] in the footprint's
## frame, `chimney_w_m` / `chimney_d_m` (along / across the ridge), `chimney_h_m` (how far
## it stands over the roof at its highest corner).
const CHIMNEY_MATERIALS := ["brick", "stone"]
const CHIMNEY_KEYS := ["chimney_material", "chimney_at", "chimney_w_m", "chimney_d_m", "chimney_h_m"]


static func chimney_opts(style: Dictionary) -> Dictionary:
	var out := {}
	if str(style.get("chimney_material", "")) in CHIMNEY_MATERIALS and str(style["chimney_material"]) != "brick":
		out["material"] = str(style["chimney_material"])
	var at: Variant = style.get("chimney_at")
	if at is Array and (at as Array).size() >= 2:
		out["at"] = Vector2(float(at[0]), float(at[1]))
	for k: String in ["chimney_w_m", "chimney_d_m", "chimney_h_m"]:
		if style.has(k) and float(style[k]) > 0.0:
			out[k.trim_prefix("chimney_")] = clampf(float(style[k]), 0.3, 4.0)
	return out


## True when OSM gives a height or a storey count.
static func height_is_tagged(tags: Dictionary) -> bool:
	return tags.has("height") or tags.has("building:height")


## A house-sized residential building the street style dresses.
static func _is_house(btype: String, poly: PackedVector2Array) -> bool:
	if btype.is_empty():
		return false
	if btype in RESIDENTIAL_TYPES and btype != "residential":
		return true
	if btype == "residential":
		return footprint_area_m2(poly) < GABLED_YES_MAX_AREA_M2
	if btype in FLAT_TYPES:
		return false
	if btype in OUTBUILDING_TYPES:
		return true
	return footprint_area_m2(poly) < GABLED_YES_MAX_AREA_M2


## Storeys for an untagged-height building: building:levels when mapped, else
## one storey under ONE_STOREY_MAX_M2 and two above for houses. Big blocks
## (apartments, commercial, anything not a house) return 0: keep the old
## DEFAULT_HEIGHT_M.
static func auto_storeys(tags: Dictionary, poly: PackedVector2Array) -> int:
	if tags.has("building:levels"):
		var lv := str(tags["building:levels"]).split("-")[0].split(";")[0].strip_edges().to_float()
		if not is_nan(lv) and lv > 0.0:
			return clampi(int(round(lv)), 1, 60)
	var btype := str(tags.get("building", "")).to_lower()
	if not _is_house(btype, poly):
		return 0
	if btype in OUTBUILDING_TYPES:
		return 1
	return 1 if footprint_area_m2(poly) < ONE_STOREY_MAX_M2 else 2


## The roof's rise for its shape: pitch x run (the OBB half-width across the
## ridge), never a slice of the total height. roof_height_m (OSM roof:height)
## wins.
static func roof_rise_m(roof: Dictionary, poly: PackedVector2Array) -> float:
	var shape := str(roof.get("shape", "flat"))
	if shape in ["flat", ""]:
		return 0.0
	if shape == "pieces" and roof.get("pieces") is Array:
		return RoofPieces.max_rise(roof["pieces"])
	var rh := TerrainBuilder.dict_float(roof, "roof_height_m", 0.0)
	if rh > 0.0:
		return rh
	var angle := deg_to_rad(TerrainBuilder.dict_float(roof, "angle_deg", DEFAULT_GABLED_ANGLE_DEG))
	var run := _obb_half_width(poly, _ridge_axis(poly, roof))
	return clampf(run * tan(angle), 0.0, MAX_AUTO_RISE_M)


## Wall material mode for a building. OSM material/type tags win; with no tags
## (rural US OSM rarely has them) footprint size does the sorting: sub-80 m²
## reads as trailer-town stock, full-size houses stay lap siding with occasional
## plywood/stucco, commercial boxes go corrugated/stucco. Deterministic per
## building (hashed from the stable centroid tag).
static func resolve_wall_mode(tags: Dictionary, poly: PackedVector2Array,
		stable_tag: String = "") -> int:
	var mat := str(tags.get("building:material", "")).to_lower()
	if mat.contains("metal") or mat.contains("corrugated") or mat.contains("tin") \
			or mat.contains("steel"):
		return WallMode.CORRUGATED
	if mat.contains("wood") or mat.contains("plywood") or mat.contains("timber"):
		return WallMode.PLYWOOD
	if mat.contains("brick"):
		return WallMode.BRICK
	if mat.contains("concrete") or mat.contains("stucco") \
			or mat.contains("cement") or mat.contains("plaster") or mat.contains("masonry"):
		return WallMode.STUCCO
	var btype := str(tags.get("building", "")).to_lower()
	if btype == "static_caravan" or btype == "caravan":
		return WallMode.TRAILER
	var h := (stable_tag if stable_tag != "" else building_tag(poly)).hash()
	if btype == "shed" or btype == "hut" or btype == "cabin":
		return WallMode.PLYWOOD if h % 3 != 0 else WallMode.CORRUGATED
	if FLAT_TYPES.has(btype):
		return WallMode.CORRUGATED if h % 2 == 0 else WallMode.STUCCO
	if footprint_area_m2(poly) < SMALL_FOOTPRINT_M2:
		var pick := h % 10
		if pick < 5:
			return WallMode.TRAILER
		if pick < 8:
			return WallMode.PLYWOOD
		return WallMode.CORRUGATED
	var pick2 := h % 20
	if pick2 < 10:
		return WallMode.LAP
	if pick2 < 13:
		return WallMode.BRICK
	if pick2 < 15:
		return WallMode.BATTEN
	if pick2 < 16:
		return WallMode.SHINGLE
	if pick2 < 18:
		return WallMode.PLYWOOD
	return WallMode.STUCCO


## Style colors may be Color values, [r,g,b(,a)] JSON arrays, or CSS strings.
static func style_color(v: Variant, fallback: Color) -> Color:
	if v is Color:
		return v
	if v is Array and (v as Array).size() >= 3:
		var arr: Array = v
		var a := float(arr[3]) if arr.size() > 3 else 1.0
		return Color(float(arr[0]), float(arr[1]), float(arr[2]), a)
	if v is String:
		# a Color that went through JSON is the text "(r, g, b, a)", which Color.from_string
		# does not read: a saved house lost its colours on the next load
		var s := (v as String).strip_edges()
		if s.begins_with("(") and s.ends_with(")"):
			var parts := s.substr(1, s.length() - 2).split(",")
			if parts.size() >= 3 and parts[0].strip_edges().is_valid_float() and parts[1].strip_edges().is_valid_float() \
					and parts[2].strip_edges().is_valid_float():
				var al := parts[3].strip_edges().to_float() if parts.size() > 3 and parts[3].strip_edges().is_valid_float() else 1.0
				return Color(parts[0].strip_edges().to_float(), parts[1].strip_edges().to_float(), parts[2].strip_edges().to_float(), al)
		return Color.from_string(v, fallback)
	return fallback


## Wall/roof colors: OSM building:colour / roof:colour when tagged, otherwise
## a deterministic palette pick + value jitter hashed from the stable tag.
static func resolve_building_colors(tags: Dictionary, stable_tag: String) -> Dictionary:
	var h := stable_tag.hash()
	# Siding: a varied typical-house colour with a gentle value jitter (keeps the
	# hue, just lightens/darkens per building so identical picks aren't twins).
	var wall: Color = WALL_PALETTE[h % WALL_PALETTE.size()]
	var wall_jitter := 0.92 + 0.16 * float(h % 97) / 97.0
	wall = Color(wall.r * wall_jitter, wall.g * wall_jitter, wall.b * wall_jitter)
	# Roof: dark grey asphalt shingle by default, with a barely-there shade spread
	# so a row of grey roofs still has life. OSM tags win over both.
	var roof: Color = ROOF_PALETTE[(h / 7) % ROOF_PALETTE.size()]
	var roof_jitter := 0.94 + 0.12 * float((h / 13) % 89) / 89.0
	roof = Color(roof.r * roof_jitter, roof.g * roof_jitter, roof.b * roof_jitter)
	if tags.has("building:colour"):
		wall = Color.from_string(str(tags["building:colour"]).strip_edges(), wall)
	if tags.has("roof:colour"):
		roof = Color.from_string(str(tags["roof:colour"]).strip_edges(), roof)
	return {"wall": wall, "roof": roof}


static func _sample_ground_y(x: float, z: float, elev: PackedFloat32Array, res: int,
		extent_m: float, center_elev: float,
		detail_elev: PackedFloat32Array = PackedFloat32Array(),
		detail_cols: int = 0, detail_rows: int = 0, detail_extent_m: float = 0.0) -> float:
	return TerrainBuilder.sample_footing_height(
		x, z, elev, res, extent_m, center_elev,
		detail_elev, detail_cols, detail_rows, detail_extent_m)


const WALL_SHADER := preload("res://core/terrain/building_wall.gdshader")
const ROOF_SHADER := preload("res://core/terrain/building_roof.gdshader")


## Procedural lap-siding walls; per-building tint arrives in vertex COLOR.
## Shared instance semantics: each call returns a fresh material so callers
## (world mesh vs Building Builder studio) can tweak uniforms independently.
## Optional wall_tex (styled hero buildings): a real/AI facade strip tiled in
## metric wall UVs — wall_tex_size_m = the metres one tile covers.
static func make_wall_material(wall_tex: Texture2D = null,
		wall_tex_size_m: Vector2 = Vector2(4.0, 3.0)) -> Material:
	var mat := ShaderMaterial.new()
	mat.shader = WALL_SHADER
	# A fresh material may be a studio's (a private world): no weather look
	# until the world says so (TerrainLoader pushes 1 with the snow cover).
	mat.set_shader_parameter("wx_look_receive", 0.0)
	mat.set_shader_parameter("snow_map_receive", 0.0)
	if wall_tex != null:
		mat.set_shader_parameter("use_wall_tex", true)
		mat.set_shader_parameter("wall_tex", wall_tex)
		mat.set_shader_parameter("wall_tex_size_m", wall_tex_size_m)
	return mat


## Procedural shingle/membrane roof; COLOR.a picks the branch per building.
static func make_roof_material() -> Material:
	var mat := ShaderMaterial.new()
	mat.shader = ROOF_SHADER
	mat.set_shader_parameter("wx_look_receive", 0.0)
	mat.set_shader_parameter("snow_map_receive", 0.0)
	return mat


## Ruins (F-045): lets a street material take the ruined look, or not. The look
## is part of the wall and roof shaders themselves (one shader each: a second
## building shader cost 2 ms of GPU on a dense city street); with `on` false, or
## with nothing ruined in the world, they draw the plain house. Studios and
## placed houses never call this, so they stay plain.
static func set_ruin_look(mat: Material, on: bool) -> void:
	var sm := mat as ShaderMaterial
	if sm == null or not is_building_shader(sm.shader):
		return
	sm.set_shader_parameter("ruin_receive", 1.0 if on else 0.0)
	if on and sm.get_shader_parameter("ruin_noise") == null:
		sm.set_shader_parameter("ruin_noise", ruin_noise_texture())


static var _ruin_noise: ImageTexture

## The ruined look's noise (RuinModel.noise_image), made once.
static func ruin_noise_texture() -> Texture2D:
	if _ruin_noise == null:
		var img := RuinModel.noise_image()
		img.generate_mipmaps()
		_ruin_noise = ImageTexture.create_from_image(img)
	return _ruin_noise


## May this material take the ruined look?
static func has_ruin_look(mat: Material) -> bool:
	var sm := mat as ShaderMaterial
	if sm == null or not is_building_shader(sm.shader):
		return false
	var v: Variant = sm.get_shader_parameter("ruin_receive")
	return v != null and float(v) > 0.5


## A wall or roof material of ours?
static func is_building_shader(shader: Shader) -> bool:
	return shader != null and (shader == WALL_SHADER or shader == ROOF_SHADER)


## Roof UV2 is baked at build time normalized against the FIXED ORTHO_HALF_EXTENT_M
## square (see _roof_geo_uv). Whatever ortho texture is actually bound at material
## time may cover a DIFFERENT half-extent (the quality-tier hyper patch, or the
## 3 km detail drape as a fallback) — this ratio rescales UV2 so the shader
## samples the correct footprint regardless of which texture/extent won.
static func roof_ortho_uv_scale(ortho_half_extent_m: float) -> float:
	if ortho_half_extent_m <= 0.0:
		return 1.0
	return ORTHO_HALF_EXTENT_M / ortho_half_extent_m


## Flatten hi-res terrain under building footprints so extruded walls meet the mesh.
static func flatten_footprint_areas(grid: PackedFloat32Array, res: int, extent_m: float,
		buildings: Array) -> PackedFloat32Array:
	var polys: Array = []
	for item in buildings:
		if not (item is Dictionary):
			continue
		var pts: Variant = (item as Dictionary).get("points", PackedVector2Array())
		if pts is PackedVector2Array and (pts as PackedVector2Array).size() >= 3:
			polys.append({"points": pts})
	if polys.is_empty():
		return grid
	return TerrainRoadFlatten.apply_polygon_flattens(grid, res, extent_m, polys)


static func block_name(key: Vector2i) -> String:
	return "%s%d_%d" % [BLOCK_PREFIX, key.x, key.y]


## The merged street meshes under a "Buildings" root, one per BLOCK_M block.
## Surface 0 = walls, 1 = roofs; the two materials are shared by every block.
static func block_meshes(root: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if root == null:
		return out
	for c in root.get_children():
		if c is MeshInstance3D and str(c.name).begins_with(BLOCK_PREFIX) and (c as MeshInstance3D).mesh != null:
			out.append(c as MeshInstance3D)
	return out


## The block a footprint belongs to: the one its middle stands in. A long
## building reaches into the next block; its mesh's own bounds cover that.
static func block_of(poly: PackedVector2Array) -> Vector2i:
	var c := Vector2.ZERO
	for p in poly:
		c += p
	c /= maxf(float(poly.size()), 1.0)
	return Vector2i(floori(c.x / BLOCK_M), floori(c.y / BLOCK_M))


## Build the combined meshes, one per block, for all footprints. Returns null when empty.
## `height_extent_m` / `elev` is the natural DEM footing (no road flatten).
## Optional `detail_elev` supplies hi-res ground inside the centre patch.
## `ruin_of(tag, centroid) -> Color` = a house's own ruin record (F-045). `only`
## {block: true} builds those blocks alone, with no night lights, as far down the
## list as the whole street got (its "visited" meta): a record that changes
## costs its own blocks, not the town.
static func build_buildings_node(buildings: Array, elev: PackedFloat32Array, res: int,
		height_extent_m: float, center_elev: float, base_drape: Texture2D,
		detail_drape: Texture2D = null, detail_extent_m: float = 0.0,
		terrain_extent_m: float = 0.0,
		detail_elev: PackedFloat32Array = PackedFloat32Array(), detail_cols: int = 0,
		detail_rows: int = 0, excluded_indices: Array = [],
		cast_shadows: bool = true,
		pack_id: String = BuildingStylePacks.DEFAULT_ID,
		ruin_of: Callable = Callable(), only: Dictionary = {}, only_upto: int = 0) -> Node3D:
	var excluded: Dictionary = {}
	for i in excluded_indices:
		excluded[int(i)] = true
	var detail_foot_extent := detail_extent_m if not detail_elev.is_empty() else 0.0
	var blocks: Dictionary = {}     # Vector2i -> [walls, roof] SurfaceTools
	# When the set exceeds the merge budget, keep the footprints nearest the map
	# centre (where the player spawns) so the surrounding blocks stay solid rather
	# than dropping a scattered array slice. Cheap enough to skip when under budget.
	var ordered := buildings
	if buildings.size() > MAX_BUILDINGS:
		ordered = _sort_by_distance_to_centre(buildings)
	_diag_enabled = true
	_diag_reset()
	# Houses with a ruin record of their own (F-045), and the blocks they are in:
	# only those blocks' meshes carry CUSTOM1.
	var own: Dictionary = {}        # position in `ordered` -> Color
	var own_blocks: Dictionary = {}
	if ruin_of.is_valid():
		for i in ordered.size():
			var pts_v: Variant = (ordered[i] as Dictionary).get("points") if ordered[i] is Dictionary else null
			if pts_v is PackedVector2Array and (pts_v as PackedVector2Array).size() >= 3 \
					and (only.is_empty() or only.has(block_of(pts_v))):
				var rc: Color = ruin_of.call(building_tag(pts_v), poly_centroid(pts_v))
				if rc.g > 0.0:
					own[i] = rc
					own_blocks[block_of(pts_v)] = true
	var chips: Array = []
	var added := 0
	var visited := 0
	for item in ordered:
		if added >= MAX_BUILDINGS or (not only.is_empty() and visited >= only_upto):
			break
		visited += 1
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var bidx := int(d.get("idx", -1))
		if excluded.has(bidx):
			continue
		var pts: Variant = d.get("points", PackedVector2Array())
		if not (pts is PackedVector2Array):
			continue
		var poly: PackedVector2Array = pts
		if poly.size() < 3:
			continue
		if footprint_area_m2(poly) < MIN_FOOTPRINT_AREA_M2:
			continue
		var key := block_of(poly)
		if not only.is_empty() and not only.has(key):
			continue
		var params := resolve_building_params(d, {}, pack_id)
		if not blocks.has(key):
			var pair: Array = [SurfaceTool.new(), SurfaceTool.new()]
			for st: SurfaceTool in pair:
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				if own_blocks.has(key):
					st.set_custom_format(1, SurfaceTool.CUSTOM_RGBA_FLOAT)
			blocks[key] = pair
		if _append_footprint(blocks[key][0], blocks[key][1], poly, params["height_m"],
				params["roof"], params["colors"], elev, res,
				height_extent_m, center_elev,
				detail_elev, detail_cols, detail_rows, detail_foot_extent,
				0.0, int(params["wall_mode"]), float(params["wall_seed"]),
				"slab", [], float(params["overhang_m"]), int(params["grammar"]),
				float(params["lit"]), chips, params,
				own.get(visited - 1, Color(0, 0, 0, 0)) if own_blocks.has(key) else null):
			added += 1
	if _diag_enabled and not only.is_empty():
		print("BuildingBuilder: rebuilt %d houses in %d blocks" % [added, only.size()])
	elif _diag_enabled:
		print("BuildingBuilder: extruded %d of %d (pitched %d, flat %d, flat-fallback %d); skipped tri_fail=%d too_few=%d no_geom=%d" % [
			added, buildings.size(), int(_diag["pitched"]), int(_diag["flat"]),
			int(_diag["flat_fallback"]), int(_diag["tri_fail"]),
			int(_diag["too_few"]), int(_diag["no_geom"])])
	_diag_enabled = false
	if added == 0:
		return null
	# Normals are set per-face in _append_footprint for crisp, faceted walls/roofs;
	# generate_normals() here would average them across corners and smear the look.
	# Surface 0 = walls (+ gable fills + floor), surface 1 = roof planes: two
	# draw calls a block, each surface with its own material.
	var root := Node3D.new()
	root.name = "Buildings"
	# How far down the (distance-sorted, when over budget) list this street got.
	root.set_meta("visited", visited)
	var wall_mat := make_wall_material()
	var roof_mat := make_roof_material()
	for key: Vector2i in blocks:
		var mesh: ArrayMesh = (blocks[key][0] as SurfaceTool).commit()
		mesh = (blocks[key][1] as SurfaceTool).commit(mesh)
		_keep_roof(mesh, blocks[key][1])
		if mesh == null or mesh.get_surface_count() < 2:
			continue   # every footprint here failed to extrude
		var mi := MeshInstance3D.new()
		mi.name = block_name(key)
		mi.mesh = mesh
		mi.set_surface_override_material(0, wall_mat)
		mi.set_surface_override_material(1, roof_mat)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
	var glow := build_glow_node(chips) if only.is_empty() else null
	if glow != null:
		root.add_child(glow)
	return root


## The street's night lights: one MultiMesh of warm camera-facing points, one
## per lit house (building_glow.gdshader: dark by day, constant apparent size
## far away, faded out up close where the shader windows take over).
static func build_glow_node(chips: Array) -> MultiMeshInstance3D:
	if chips.is_empty():
		return null
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = quad
	mm.instance_count = chips.size()
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	var homes := PackedVector2Array()
	for i in chips.size():
		homes.append(chips[i][2])
		var p: Vector3 = chips[i][0]
		var w := float(chips[i][1])
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, p))
		mm.set_instance_color(i, Color(GLOW_COLOR.r, GLOW_COLOR.g * w, GLOW_COLOR.b * w, CHIP_WORLD))
		lo = lo.min(p)
		hi = hi.max(p)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "BuildingGlow"
	mmi.multimesh = mm
	var mat := ShaderMaterial.new()
	mat.shader = GLOW_SHADER
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.custom_aabb = AABB(lo - Vector3(40, 40, 40), (hi - lo) + Vector3(80, 80, 80))
	mmi.set_meta("glow_count", chips.size())
	mmi.set_meta("homes", homes)
	return mmi


## Whose rule a night light follows (its colour's alpha, building_glow.gdshader).
const CHIP_DARK := 0.0
const CHIP_LIT := 0.5
const CHIP_WORLD := 1.0


## Re-marks the street's night lights: `rule(tag, centroid)` -> CHIP_*.
static func mark_glow(glow: MultiMeshInstance3D, rule: Callable) -> void:
	if glow == null or glow.multimesh == null:
		return
	var homes: PackedVector2Array = glow.get_meta("homes", PackedVector2Array())
	for i in homes.size():
		var c := glow.multimesh.get_instance_color(i)
		var a := float(rule.call(tag_at(homes[i]), homes[i]))
		if not is_equal_approx(c.a, a):
			c.a = a
			glow.multimesh.set_instance_color(i, c)


## Order building records by squared distance of their centroid to the map centre
## (0,0), nearest first. Used only when the set overflows MAX_BUILDINGS so the cap
## keeps the ring around the player instead of an arbitrary OSM-id slice.
static func _sort_by_distance_to_centre(buildings: Array) -> Array:
	var out := buildings.duplicate()
	out.sort_custom(func(a: Variant, b: Variant) -> bool:
		return _record_centre_dist2(a) < _record_centre_dist2(b))
	return out


static func _record_centre_dist2(item: Variant) -> float:
	if not (item is Dictionary):
		return INF
	var pts: Variant = (item as Dictionary).get("points", PackedVector2Array())
	if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 1:
		return INF
	var poly: PackedVector2Array = pts
	var c := Vector2.ZERO
	for p in poly:
		c += p
	c /= float(poly.size())
	return c.length_squared()


static func _edge_frame(poly: PackedVector2Array, edge: int) -> Dictionary:
	var n := poly.size()
	if n < 3:
		return {"ok": false}
	var i := posmod(edge, n)
	var p0: Vector2 = poly[i]
	var p1: Vector2 = poly[(i + 1) % n]
	var length := p0.distance_to(p1)
	if length < 0.05:
		return {"ok": false}
	var dir := (p1 - p0) / length
	return {
		"ok": true, "p0": p0, "dir": dir, "out": Vector2(dir.y, -dir.x), "len": length,
		"dir3": Vector3(dir.x, 0.0, dir.y), "out3": Vector3(dir.y, 0.0, -dir.x),
	}


static func _trim_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	var nrm := (b - a).cross(c - a)
	if nrm.length_squared() < 1e-10:
		return
	nrm = nrm.normalized()
	for p in [a, b, c]:
		st.set_normal(nrm)
		st.set_color(col)
		st.add_vertex(p)


## A face whose stored normal is cross(right, up), centred on origin.
static func _trim_quad(st: SurfaceTool, origin: Vector3, right: Vector3, up: Vector3,
		hx: float, hy: float, col: Color) -> void:
	var bl := origin - right * hx - up * hy
	var br := origin + right * hx - up * hy
	var tr := origin + right * hx + up * hy
	var tl := origin - right * hx + up * hy
	_trim_tri(st, bl, tr, tl, col)
	_trim_tri(st, bl, br, tr, col)


static func _trim_box(st: SurfaceTool, center: Vector3, ax: Vector3, ay: Vector3, az: Vector3,
		hx: float, hy: float, hz: float, col: Color) -> void:
	_trim_quad(st, center + az * hz, ax, ay, hx, hy, col)
	_trim_quad(st, center - az * hz, -ax, ay, hx, hy, col)
	_trim_quad(st, center + ax * hx, -az, ay, hz, hy, col)
	_trim_quad(st, center - ax * hx, az, ay, hz, hy, col)
	_trim_quad(st, center + ay * hy, ax, -az, hx, hz, col)
	_trim_quad(st, center - ay * hy, ax, az, hx, hz, col)


static func _trim_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.82
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	return mat


const ROOF_TRIM_MEMO_MAX := 8
static var _roof_trim_memo: Array = []


## Ridge and hip caps, valley flashing, drip edges, soffits, gutters and
## downspouts of a roof made of pieces (core/terrain/roof_trim.gd), added to
## the house's one trim surface. Normals are RoofTrim's own, written by hand.
static func _append_roof_trim(st: SurfaceTool, poly: PackedVector2Array, params: Dictionary,
		base_y: float, height_m: float) -> bool:
	var roof: Dictionary = params["roof"]
	if not roof.get("pieces") is Array:
		return false
	var wall_h := _wall_height_m(height_m, roof, poly)
	var model := RoofPieces.model(roof["pieces"], {-1: base_y + wall_h}, base_y)
	var skirt := FOUNDATION_SKIRT_M
	if float(params.get("skirt_m", 0.0)) > 0.0:
		skirt = clampf(float(params["skirt_m"]), FOUNDATION_SKIRT_M, MAX_FOUNDATION_STEP_M)
	var roof_col: Color = (params["colors"] as Dictionary).get("roof", Color(0.35, 0.33, 0.32))
	var trim_i := clampi(int(params.get("trim", 0)), 0, 7)
	var material := str(params.get("roof_material", "shingle"))
	var ground_y := base_y - skirt
	# The trim of one roof model is kept: a rebuild that did not change the roof
	# (a moved window, a new wall colour's neighbour) pays for it once. Keyed on
	# the model ITSELF, so RoofPieces.clear_cache also drops it.
	var below: PackedVector2Array = params.get("spout_below", PackedVector2Array())
	var drop_m := float(params.get("spout_drop_m", 0.0))
	var key := hash([poly, roof_col, trim_i, material, ground_y, below, drop_m])
	var arr: Array = []
	for e: Dictionary in _roof_trim_memo:
		if is_same(e["model"], model) and int(e["key"]) == key:
			arr = e["arr"]
			break
	if arr.is_empty():
		var hm := HouseMesh.new()
		RoofTrim.emit(hm, model, poly, {
			"roof": roof_col,
			"trim": BuildingStylePacks.TRIM[trim_i],
			"material": material,
			"ground_y": ground_y,
			"below": below,
			"drop_m": drop_m,
		})
		if not hm.has_surface(RoofTrim.SURFACE):
			return false
		arr = hm.arrays_of(RoofTrim.SURFACE)
		_roof_trim_memo.append({"model": model, "key": key, "arr": arr})
		if _roof_trim_memo.size() > ROOF_TRIM_MEMO_MAX:
			_roof_trim_memo.remove_at(0)
	var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var ns: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var cs: PackedColorArray = arr[Mesh.ARRAY_COLOR]
	for i in vs.size():
		st.set_normal(ns[i])
		st.set_color(cs[i])
		st.add_vertex(vs[i])
	return true


static func _append_trim(st: SurfaceTool, poly: PackedVector2Array, params: Dictionary,
		base_y: float, height_m: float) -> bool:
	var wrote := [false]
	var roof: Dictionary = params["roof"] if params["roof"] is Dictionary else {}
	var eave_y := base_y + _wall_height_m(height_m, roof, poly)
	var wood := Color(0.55, 0.42, 0.30)
	var trim_col := Color(0.90, 0.88, 0.84)
	var n := poly.size()
	if bool(params.get("corner_trim", false)):
		for i in n:
			var fr: Dictionary = _edge_frame(poly, i)
			if not fr["ok"]:
				continue
			var dir3: Vector3 = fr["dir3"]
			var out3: Vector3 = fr["out3"]
			var p0: Vector2 = fr["p0"]
			var edge_len: float = fr["len"]
			var band := Vector3(p0.x, base_y + 0.1, p0.y) \
				+ dir3 * (edge_len * 0.5) + out3 * 0.025
			_trim_box(st, band, dir3, Vector3.UP, out3, edge_len * 0.5, 0.1, 0.012, trim_col)
			wrote[0] = true
			var hy := maxf((eave_y - base_y) * 0.5, 0.2)
			for end_u in [0.06, edge_len - 0.06]:
				var c: Vector3 = Vector3(p0.x, base_y + hy, p0.y) + dir3 * float(end_u) + out3 * 0.02
				_trim_box(st, c, dir3, Vector3.UP, out3, 0.06, hy, 0.012, trim_col)
	var overhang := float(params.get("overhang_m", 0.0))
	if overhang > 0.02 and str(roof.get("shape", "flat")) in ["flat", ""]:
		for i in n:
			var fr2: Dictionary = _edge_frame(poly, i)
			if not fr2["ok"]:
				continue
			var dir3b: Vector3 = fr2["dir3"]
			var out3b: Vector3 = fr2["out3"]
			var p0b: Vector2 = fr2["p0"]
			var edge_len2: float = fr2["len"]
			var along := Vector3(p0b.x, eave_y, p0b.y) + dir3b * (edge_len2 * 0.5)
			_trim_box(st, along + out3b * overhang + Vector3(0, -0.08, 0),
				dir3b, Vector3.UP, out3b, edge_len2 * 0.5, 0.075, 0.015, trim_col)
			_trim_box(st, along + out3b * (overhang * 0.5) + Vector3(0, -0.02, 0),
				dir3b, Vector3.UP, out3b, edge_len2 * 0.5, 0.012, overhang * 0.5, wood)
			wrote[0] = true
	if str(params.get("foundation", "slab")) == "piers":
		for i in n:
			var p: Vector2 = poly[i]
			_trim_box(st, Vector3(p.x, base_y - 0.45, p.y),
				Vector3.RIGHT, Vector3.UP, Vector3.FORWARD, 0.15, 0.45, 0.15, Color(0.62, 0.60, 0.56))
			wrote[0] = true
	var elements: Array = params["elements"] if params["elements"] is Array else []
	for el in elements:
		if el is Dictionary and _append_feature_trim(st, poly, el, base_y, height_m, wood, trim_col):
			wrote[0] = true
	return wrote[0]


static func _append_feature_trim(st: SurfaceTool, poly: PackedVector2Array, el: Dictionary,
		base_y: float, height_m: float, wood: Color, trim_col: Color) -> bool:
	var typ := BuildingFeatures.element_type(el)
	if typ not in ["porch", "steps", "column", "light"]:
		return false
	var fr: Dictionary = _edge_frame(poly, int(el.get("edge", 0)))
	if not fr["ok"]:
		return false
	var dir3: Vector3 = fr["dir3"]
	var out3: Vector3 = fr["out3"]
	var p0: Vector2 = fr["p0"]
	var edge_len: float = fr["len"]
	var u := float(el.get("u_m", edge_len * 0.5))
	if typ == "porch":
		var depth := clampf(float(el.get("depth_m", 2.0)), 0.6, 4.0)
		var span := float(el.get("w_m", 0.0))
		if span < 0.3:
			span = maxf(edge_len - 1.0, 0.8)
		span = minf(span, edge_len - 0.2)
		var deck_y := base_y + 0.48
		var centre := Vector3(p0.x, deck_y, p0.y) + dir3 * u + out3 * (depth * 0.5)
		_trim_box(st, centre, dir3, Vector3.UP, out3, span * 0.5, 0.02, depth * 0.5, wood)
		var spacing := maxf(float(el.get("post_spacing", 2.4)), 0.8)
		var posts := maxi(2, int(span / spacing) + 1)
		for k in posts:
			var uu := u - span * 0.5 + span * float(k) / float(posts - 1)
			var foot := Vector3(p0.x, base_y + 0.24, p0.y) + dir3 * uu + out3 * (depth - 0.08)
			_trim_box(st, foot, dir3, Vector3.UP, out3, 0.06, 0.24, 0.06, trim_col)
		if bool(el.get("roof", true)):
			var roof_y := base_y + minf(2.6, height_m - 0.3)
			var slab := Vector3(p0.x, roof_y, p0.y) + dir3 * u + out3 * (depth * 0.5)
			_trim_box(st, slab, dir3, Vector3.UP, out3, span * 0.5, 0.025, depth * 0.5, wood)
			for k in posts:
				var uu2 := u - span * 0.5 + span * float(k) / float(posts - 1)
				var post_h := (roof_y - deck_y) * 0.5
				var post := Vector3(p0.x, deck_y + post_h, p0.y) + dir3 * uu2 + out3 * (depth - 0.08)
				_trim_box(st, post, dir3, Vector3.UP, out3, 0.05, post_h, 0.05, trim_col)
		if bool(el.get("rail", true)):
			var rail_y := deck_y + 0.9
			var outer := Vector3(p0.x, rail_y, p0.y) + dir3 * u + out3 * (depth - 0.06)
			_trim_box(st, outer, dir3, Vector3.UP, out3, span * 0.5, 0.03, 0.02, trim_col)
		return true
	if typ == "steps":
		var width := clampf(float(el.get("width_m", 1.0)), 0.6, 3.0)
		var run := clampf(float(el.get("run_m", 1.2)), 0.4, 3.0)
		var deck_y2 := base_y + 0.48
		var rise_total := maxf(deck_y2 - base_y, 0.16)
		var count := maxi(1, int(ceil(rise_total / 0.18)))
		var rise := rise_total / float(count)
		var tread := run / float(count)
		for k in count:
			var y := base_y + rise * (float(k) + 0.5)
			var dist := tread * (float(count - k) - 0.5)
			var c := Vector3(p0.x, y, p0.y) + dir3 * u + out3 * dist
			_trim_box(st, c, dir3, Vector3.UP, out3, width * 0.5, rise * 0.5, tread * 0.5, wood)
		return true
	if typ == "column":
		var h := clampf(float(el.get("h_m", 2.4)), 1.2, height_m)
		var c2 := Vector3(p0.x, base_y + h * 0.5, p0.y) + dir3 * u + out3 * 0.16
		_trim_box(st, c2, dir3, Vector3.UP, out3, 0.08, h * 0.5, 0.08, trim_col)
		return true
	var v := float(el.get("v_m", 1.8))
	var fix := Vector3(p0.x, base_y + v, p0.y) + dir3 * u + out3 * 0.06
	_trim_box(st, fix, dir3, Vector3.UP, out3, 0.06, 0.1, 0.04, Color(0.25, 0.24, 0.22))
	return true


static func _attach_openings(host: MeshInstance3D, poly: PackedVector2Array, elements: Array,
		base_y: float, height_m: float, _windows_on: bool) -> void:
	var area_n := 0
	for el in elements:
		if not (el is Dictionary):
			continue
		var item: Dictionary = el
		var typ := BuildingFeatures.element_type(item)
		if typ == "crawl":
			continue        # only a hole in the foundation; HouseCrawlspace draws its door
		var fr: Dictionary = _edge_frame(poly, int(item.get("edge", 0)))
		if not fr["ok"]:
			continue
		var dir3: Vector3 = fr["dir3"]
		var out3: Vector3 = fr["out3"]
		var p0: Vector2 = fr["p0"]
		var u := float(item.get("u_m", 0.0))
		if typ == "window":
			var w := float(item.get("w_m", 0.9))
			var h := float(item.get("h_m", 1.4))
			var v := float(item.get("v_m", 0.9))
			var centre := Vector3(p0.x, base_y + v + h * 0.5, p0.y) + dir3 * u \
				+ out3 * (clampf(float(item.get("bay_m", 0.0)), 0.0, 1.2) + GLASS_AT_M)
			var pane := MeshInstance3D.new()
			pane.name = "Glass"
			# the whole opening: its edges end inside the frame, so no gap shows round the pane
			var glass_size := Vector2(w - JAMB_W_M, h - JAMB_W_M)
			var sheet := QuadMesh.new()
			sheet.size = glass_size
			pane.mesh = sheet
			var basis := Basis(Vector3.UP.cross(out3), Vector3.UP, out3)
			pane.transform = Transform3D(basis, centre)
			# Sky-reflecting glass (building_glass.gdshader); BuildingLightRig sets `lit`.
			var mat := ShaderMaterial.new()
			mat.shader = load("res://core/terrain/building_glass.gdshader") as Shader
			mat.set_shader_parameter("lit_color", WARM_LIGHT)
			mat.set_shader_parameter("lit", 0.0)
			pane.material_override = mat
			pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			pane.set_meta("bld_glass", true)
			pane.set_meta("bld_lit", str(item.get("lit", "auto")))
			host.add_child(pane)
			var mode := str(item.get("lit", "auto"))
			if mode != "off" and area_n < AREA_LIGHT_CAP:
				var area := AreaLight3D.new()
				area.name = "WindowLight"
				area.area_size = glass_size
				area.area_range = AREA_RANGE_M
				area.area_normalize_energy = true
				area.shadow_enabled = false
				area.light_energy = 1.4
				area.light_color = WARM_LIGHT
				area.transform = Transform3D(Basis.looking_at(out3, Vector3.UP), centre + out3 * 0.01)
				area.set_meta("bld_light_mode", mode)
				host.add_child(area)
				area_n += 1
		elif typ == "light":
			var vv := float(item.get("v_m", 1.8))
			var style_name := str(item.get("style", "sconce"))
			var at := Vector3(p0.x, base_y + vv, p0.y) + dir3 * u + out3 * 0.12
			if style_name == "hanging":
				at = Vector3(p0.x, base_y + minf(2.45, height_m - 0.45), p0.y) + dir3 * u + out3 * 0.8
			var col := style_color(item.get("color", WARM_LIGHT), WARM_LIGHT)
			var energy := clampf(float(item.get("energy", 1.0)), 0.05, 8.0)
			var lamp: Light3D
			if style_name == "down":
				var spot := SpotLight3D.new()
				spot.spot_angle = 35.0
				spot.spot_range = 6.0
				spot.transform = Transform3D(Basis.looking_at(Vector3.DOWN, dir3), at)
				lamp = spot
			else:
				var omni := OmniLight3D.new()
				omni.omni_range = 6.0
				omni.position = at
				lamp = omni
			lamp.name = "PorchLight"
			lamp.shadow_enabled = false
			lamp.light_energy = energy
			lamp.light_color = col
			lamp.set_meta("bld_light_mode", str(item.get("lit", "auto")))
			host.add_child(lamp)


## The roof's corners and triangles stay readable in ordinary memory (F-051: snow caps are made from them; reading a mesh
## back from the graphics card stalls a whole frame).
const META_ROOF := "roof_shape"


static func _keep_roof(mesh: ArrayMesh, roof: SurfaceTool) -> void:
	var arr := roof.commit_to_arrays()
	if mesh == null or arr.size() <= Mesh.ARRAY_INDEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
		return
	mesh.set_meta(META_ROOF, [arr[Mesh.ARRAY_VERTEX],
			arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] is PackedInt32Array else PackedInt32Array(),
			arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array else PackedVector3Array()])


## One styled building as its own MeshInstance3D. Styled buildings are
## excluded from the merged mesh and rebuilt individually; the Building
## Builder studio calls this with a flat 2×2 zero DEM so the preview and the
## world share one geometry code path.
static func build_single_building(d: Dictionary, style: Dictionary,
		elev: PackedFloat32Array, res: int, height_extent_m: float, center_elev: float,
		detail_elev: PackedFloat32Array = PackedFloat32Array(), detail_cols: int = 0,
		detail_rows: int = 0, detail_extent_m: float = 0.0,
		cast_shadows: bool = true,
		pack_id: String = BuildingStylePacks.DEFAULT_ID,
		ruin: Color = Color(0, 0, 0, 0)) -> MeshInstance3D:
	var params := resolve_building_params(d, style, pack_id)
	var poly: PackedVector2Array = params["poly"]
	if poly.size() < 3:
		return null
	var st_walls := SurfaceTool.new()
	st_walls.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_roof := SurfaceTool.new()
	st_roof.begin(Mesh.PRIMITIVE_TRIANGLES)
	if ruin.g > 0.0:
		st_walls.set_custom_format(1, SurfaceTool.CUSTOM_RGBA_FLOAT)
		st_roof.set_custom_format(1, SurfaceTool.CUSTOM_RGBA_FLOAT)
	var detail_foot_extent := detail_extent_m if not detail_elev.is_empty() else 0.0
	var elements: Array = params["elements"] if params["elements"] is Array else []
	var openings: Array = []
	for item in elements:
		if item is Dictionary and BuildingFeatures.element_type(item) in ["door", "window"]:
			openings = elements
			break
	if not _append_footprint(st_walls, st_roof, poly, params["height_m"],
			params["roof"], params["colors"], elev, res, height_extent_m, center_elev,
			detail_elev, detail_cols, detail_rows, detail_foot_extent,
			float(params["base_offset_m"]), int(params["wall_mode"]),
			float(params["wall_seed"]), str(params["foundation"]), openings,
			float(params["overhang_m"]), int(params["grammar"]), float(params["lit"]),
			null, params, ruin if ruin.g > 0.0 else null):
		return null
	var mi := MeshInstance3D.new()
	mi.name = "BuildingMesh"
	var mesh: ArrayMesh = st_walls.commit()
	mesh = st_roof.commit(mesh)
	_keep_roof(mesh, st_roof)

	var base_y := footprint_base_y(poly, elev, res, height_extent_m, center_elev,
		detail_elev, detail_cols, detail_rows, detail_foot_extent) \
		+ float(params["base_offset_m"])
	var height_m := float(params["height_m"])
	# Facade elements (doors/windows) ride on a third surface with their own
	# flat-color material — only styled buildings pay for it.
	var has_facade := false
	var dormer_wins: Array = []
	if str(params["roof"].get("shape", "")) == "pieces":
		dormer_wins = _dormer_windows(params["roof"], poly, base_y, height_m)
	if not elements.is_empty() or not dormer_wins.is_empty():
		var selected := int(TerrainBuilder.dict_float(style, "selected_element", -1.0))
		var st_fac := SurfaceTool.new()
		st_fac.begin(Mesh.PRIMITIVE_TRIANGLES)
		for e_i in elements.size():
			if elements[e_i] is Dictionary:
				if _append_facade_element(st_fac, poly, base_y,
						height_m, elements[e_i], e_i == selected):
					has_facade = true
		if not dormer_wins.is_empty():
			_append_dormer_windows(st_fac, dormer_wins)
			has_facade = true
		if has_facade:
			mesh = st_fac.commit(mesh)
	var st_trim := SurfaceTool.new()
	st_trim.begin(Mesh.PRIMITIVE_TRIANGLES)
	var has_trim := _append_trim(st_trim, poly, params, base_y, height_m)
	# The roof's own trim (caps, flashing, gutters, soffits): only a roof made
	# of pieces has it, so the street's merged mesh and plain roofs pay nothing.
	if str(params["roof"].get("shape", "")) == "pieces" and not bool(style.get("no_roof_trim", false)):
		if _append_roof_trim(st_trim, poly, params, base_y, height_m):
			has_trim = true
	if has_trim:
		mesh = st_trim.commit(mesh)

	# Assign every surface override AFTER mi.mesh so the internal override array
	# is sized to the surface count first — setting surface 2 before the mesh
	# exists silently drops the facade material and doors/windows render bare.
	mi.mesh = mesh
	mi.set_surface_override_material(0, make_wall_material())
	mi.set_surface_override_material(1, make_roof_material())
	var extra := 2
	if has_facade:
		mi.set_surface_override_material(extra, make_facade_material())
		extra += 1
	if has_trim:
		mi.set_surface_override_material(extra, _trim_material())
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows \
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_meta("light_windows", bool(params["light_windows"]))
	mi.set_meta("night_override", 1 if bool(params["preview_night"]) else -1)
	_attach_openings(mi, poly, elements, base_y, height_m, bool(params["light_windows"]))
	var rig := BuildingLightRig.new()
	rig.name = "BuildingLightRig"
	mi.add_child(rig)
	return mi


## Placed house. An empty spec builds the cottage so a catalog instantiate
## with no extras still has a mesh.
static func build_node(spec: Dictionary, node_name: String = "ParametricBuilding") -> Node3D:
	var use := spec
	if use.is_empty():
		use = BuildingPresets.cottage()
	# A house with a floor plan (core/house/): the shell, the rooms inside it
	# and the walk-in collision. Without one, everything below as before.
	if HouseSync.has_plan(use) and HouseDoc.footprint(use["plan"]).size() >= 3:
		return HouseShell.build_node(use, node_name)
	var rec := BuildingFeatures.record_for(use)
	var elev := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var root := Node3D.new()
	root.name = node_name
	var mi := build_single_building(rec, use, elev, 2, 400.0, 0.0)
	if mi != null:
		mi.name = "Mesh"
		root.add_child(mi)
	# A basement (core/earthworks/basement_builder.gd): foundation walls, slab
	# and the entry door under the house; the placed record's earthworks open
	# the terrain over it.
	if BasementBuilder.has_basement(use):
		root.add_child(BasementBuilder.build(BuildingFeatures.footprint_of(use), use[BasementBuilder.KEY]))
	return root


## Lowest corner ground sample — the Y the whole building seats at (before the
## style layer's base offset). Shared by walls/roof and facade elements.
## Lowest and highest ground samples under the footprint corners, returned as
## [low, high]. The house body seats on `high` (so no corner buries into the
## hill) and the foundation skirt reaches down to `low`, filling the downhill gap.
static func footprint_ground_extents(poly: PackedVector2Array, elev: PackedFloat32Array,
		res: int, height_extent_m: float, center_elev: float,
		detail_elev: PackedFloat32Array = PackedFloat32Array(), detail_cols: int = 0,
		detail_rows: int = 0, detail_extent_m: float = 0.0) -> Array:
	var lo := INF
	var hi := -INF
	for p in poly:
		var y := _sample_ground_y(p.x, p.y, elev, res, height_extent_m,
			center_elev, detail_elev, detail_cols, detail_rows, detail_extent_m)
		lo = minf(lo, y)
		hi = maxf(hi, y)
	if lo == INF:
		return [0.0, 0.0]
	return [lo, hi]


## The Y the house body seats at — the HIGHEST corner ground sample, so eaves and
## floors clear the uphill terrain and a foundation fills the downhill gap. Shared
## by the wall/roof build and facade-element placement so they stay aligned.
static func footprint_base_y(poly: PackedVector2Array, elev: PackedFloat32Array,
		res: int, height_extent_m: float, center_elev: float,
		detail_elev: PackedFloat32Array = PackedFloat32Array(), detail_cols: int = 0,
		detail_rows: int = 0, detail_extent_m: float = 0.0) -> float:
	return footprint_ground_extents(poly, elev, res, height_extent_m, center_elev,
		detail_elev, detail_cols, detail_rows, detail_extent_m)[1]


## Ray-pick a wall face (pure math — the Building Builder studio has no
## physics). poly must be the resolve_building_params-normalized footprint.
## Returns {valid, edge, u_m (metres along edge), v_m (metres above base)}.
static func pick_wall_point(poly: PackedVector2Array, base_y: float, height_m: float,
		origin: Vector3, ray_dir: Vector3) -> Dictionary:
	var n := poly.size()
	var best := {"valid": false}
	var best_t := INF
	for i in n:
		var p_i := poly[i]
		var p_j := poly[(i + 1) % n]
		var edge_len := p_i.distance_to(p_j)
		if edge_len < 0.05:
			continue
		var dir2 := (p_j - p_i) / edge_len
		var out := Vector2(dir2.y, -dir2.x)
		var nrm := Vector3(out.x, 0.0, out.y)
		var denom := ray_dir.dot(nrm)
		if absf(denom) < 1e-6:
			continue
		var t := (Vector3(p_i.x, base_y, p_i.y) - origin).dot(nrm) / denom
		if t <= 0.0 or t >= best_t:
			continue
		var hit := origin + ray_dir * t
		var u := (Vector2(hit.x, hit.z) - p_i).dot(dir2)
		var v := hit.y - base_y
		if u < 0.0 or u > edge_len or v < 0.0 or v > height_m:
			continue
		best = {"valid": true, "edge": i, "u_m": u, "v_m": v}
		best_t = t
	return best


## Auto-arrange every facade element that shares one wall edge: the (first) door
## sits dead-centre and all other elements flank it symmetrically, so 1 door +
## 2 windows reads as window–door–window. With no door, windows are centred as an
## even symmetric group. Mutates each element's `u_m` in place (sizes/heights
## untouched); this replaces the old free-form "Along m" nudge with predictable,
## centred placement. `poly` must be the resolve_building_params-normalized ring.
static func layout_elements_on_edge(poly: PackedVector2Array, edge: int,
		elements: Array) -> void:
	var n := poly.size()
	if edge < 0 or edge >= n:
		return
	var edge_len := poly[edge].distance_to(poly[(edge + 1) % n])
	if edge_len <= 0.0:
		return
	var on_edge: Array = []
	for e in elements:
		if e is Dictionary and int((e as Dictionary).get("edge", -1)) == edge:
			on_edge.append(e)
	if on_edge.is_empty():
		return
	var center := edge_len * 0.5
	var door: Dictionary = {}
	var flankers: Array = []
	for e in on_edge:
		if door.is_empty() and str((e as Dictionary).get("kind", "window")) == "door":
			door = e
		else:
			flankers.append(e)
	if not door.is_empty():
		# Door pinned to centre; flankers grow outward, alternating right/left.
		door["u_m"] = center
		var right_b := center + _elem_half_w(door, edge_len)
		var left_b := center - _elem_half_w(door, edge_len)
		for i in flankers.size():
			var el: Dictionary = flankers[i]
			var hw := _elem_half_w(el, edge_len)
			if i % 2 == 0:
				right_b += FACADE_LAYOUT_GAP_M + hw
				el["u_m"] = right_b
				right_b += hw
			else:
				left_b -= FACADE_LAYOUT_GAP_M + hw
				el["u_m"] = left_b
				left_b -= hw
	else:
		# No door: centre the windows as one symmetric, evenly-spaced group.
		var total := 0.0
		for e in flankers:
			total += 2.0 * _elem_half_w(e, edge_len)
		total += FACADE_LAYOUT_GAP_M * float(maxi(flankers.size() - 1, 0))
		var cursor := center - total * 0.5
		for e in flankers:
			var hw := _elem_half_w(e, edge_len)
			cursor += hw
			(e as Dictionary)["u_m"] = cursor
			cursor += hw + FACADE_LAYOUT_GAP_M
	# Final clamp so nothing spills past the wall corners.
	for e in on_edge:
		var hw := _elem_half_w(e, edge_len)
		(e as Dictionary)["u_m"] = clampf(
			float((e as Dictionary).get("u_m", center)), hw, maxf(edge_len - hw, hw))


static func _elem_half_w(elem: Dictionary, edge_len: float) -> float:
	return clampf(TerrainBuilder.dict_float(elem, "w_m", 1.2), 0.2,
		maxf(edge_len - 0.1, 0.2)) * 0.5


static func _append_facade_element(st: SurfaceTool, poly: PackedVector2Array,
		base_y: float, height_m: float, elem: Dictionary, selected: bool) -> bool:
	var n := poly.size()
	var edge := int(TerrainBuilder.dict_float(elem, "edge", -1.0))
	if edge < 0 or edge >= n:
		return false
	var p_i := poly[edge]
	var p_j := poly[(edge + 1) % n]
	var edge_len := p_i.distance_to(p_j)
	if edge_len < 0.5:
		return false
	var dir := (p_j - p_i) / edge_len
	var out := Vector2(dir.y, -dir.x)  # outward for the CCW-normalized footprint
	var kind := str(elem.get("kind", ""))
	if kind == "":
		kind = str(elem.get("type", ""))
	if kind != "door" and kind != "window":
		return false
	# Clamp the element inside its wall rectangle.
	var w := clampf(TerrainBuilder.dict_float(elem, "w_m", 1.2), 0.2,
		maxf(edge_len - 0.1, 0.2))
	var h := clampf(TerrainBuilder.dict_float(elem, "h_m", 1.4), 0.2, height_m)
	var u := clampf(TerrainBuilder.dict_float(elem, "u_m", edge_len * 0.5),
		w * 0.5, edge_len - w * 0.5)
	var v := clampf(TerrainBuilder.dict_float(elem, "v_m", 0.0), 0.0, height_m - h)
	var col := DOOR_COLOR if kind == "door" else WINDOW_COLOR
	var frame_col := Color(0.85, 0.82, 0.78) if kind == "door" else Color(0.9, 0.9, 0.88)
	if selected:
		col = col.lerp(FACADE_SELECT_TINT, 0.45)
		frame_col = frame_col.lerp(FACADE_SELECT_TINT, 0.45)
	var nrm := Vector3(out.x, 0.0, out.y)

	# A door or window of a floor plan is an open hole (the leaf / the room is drawn
	# inside), so no slab: from inside you would see its back.
	var y0 := base_y + v
	if not bool(elem.get("from_plan", false)):
		_facade_quad(st, p_i, dir, out, u - w * 0.5, u + w * 0.5, y0, y0 + h, SLAB_AT_M, col, nrm)
	var look := str(elem.get("style", ""))
	var grid := str(elem.get("grid", ""))
	if kind == "window":
		var bay := clampf(float(elem.get("bay_m", 0.0)), 0.0, 1.2)
		if bay > 0.02:
			# a box bay: the casing stands out from the wall on cheeks, a seat board and a head
			_facade_bay(st, p_i, dir, out, u, w, y0, h, bay, frame_col)
			_window_unit(st, p_i, dir, out, u, w, y0, h, look, grid, bay, frame_col)
			return true
		_facade_casing(st, p_i, dir, out, u, w, y0, h, edge_len, base_y, base_y + height_m, true, frame_col)
		_window_unit(st, p_i, dir, out, u, w, y0, h, look, grid, 0.0, frame_col)
		return true
	_facade_casing(st, p_i, dir, out, u, w, y0, h, edge_len, base_y, base_y + height_m, false, frame_col)
	if not bool(elem.get("from_plan", false)):
		_facade_ring(st, p_i, dir, out, u, w, y0, h, JAMB_W_M, JAMB_IN_M, 0.0, frame_col.darkened(0.06), false)
	if bool(elem.get("casing", false)):
		return true                     # the casing alone: the door itself is drawn elsewhere
	if look in ["double", "sliding", "garage"]:
		_facade_box(st, p_i, dir, out, u - 0.03, u + 0.03, y0, y0 + h, SASH_BACK_M, SASH_FRONT_M, frame_col)
	return true


## A solid board on a facade: along the wall u0..u1, up y0..y1, from d0 to d1 out of its face.
static func _facade_box(st: SurfaceTool, p_i: Vector2, dir: Vector2, out: Vector2,
		u0: float, u1: float, y0: float, y1: float, d0: float, d1: float, col: Color) -> void:
	if u1 - u0 < 1e-3 or y1 - y0 < 1e-3 or d1 - d0 < 1e-4:
		return
	var c: Array[Vector3] = []
	for d: float in [d0, d1]:
		for y: float in [y0, y1]:
			for u: float in [u0, u1]:
				var q := p_i + dir * u + out * d
				c.append(Vector3(q.x, y, q.y))
	var d3 := Vector3(dir.x, 0.0, dir.y)
	var o3 := Vector3(out.x, 0.0, out.y)
	_facade_face(st, c[4], c[5], c[7], c[6], o3, col)
	_facade_face(st, c[0], c[1], c[3], c[2], -o3, col)
	_facade_face(st, c[0], c[2], c[6], c[4], -d3, col)
	_facade_face(st, c[1], c[3], c[7], c[5], d3, col)
	_facade_face(st, c[0], c[1], c[5], c[4], Vector3.DOWN, col)
	_facade_face(st, c[2], c[3], c[7], c[6], Vector3.UP, col)


## A frame just inside a w x h opening: two uprights, a head and (`foot`) a bottom rail.
static func _facade_ring(st: SurfaceTool, p_i: Vector2, dir: Vector2, out: Vector2, u: float, w: float,
		y0: float, h: float, rail: float, d0: float, d1: float, col: Color, foot: bool = true) -> void:
	var r := minf(rail, minf(w, h) * 0.3)
	var ua := u - w * 0.5
	var ub := u + w * 0.5
	var low := y0 + (r if foot else 0.0)
	_facade_box(st, p_i, dir, out, ua, ua + r, low, y0 + h - r, d0, d1, col)
	_facade_box(st, p_i, dir, out, ub - r, ub, low, y0 + h - r, d0, d1, col)
	_facade_box(st, p_i, dir, out, ua, ub, y0 + h - r, y0 + h, d0, d1, col)
	if foot:
		_facade_box(st, p_i, dir, out, ua, ub, y0, y0 + r, d0, d1, col)


## The boards round an opening, lying on the wall: two sides, a taller head standing a little
## further out, and under a window a sill that runs back into the opening, with an apron.
## Kept on its own wall (0..edge_len), between its foot and its top.
static func _facade_casing(st: SurfaceTool, p_i: Vector2, dir: Vector2, out: Vector2, u: float, w: float,
		y0: float, h: float, edge_len: float, base_y: float, top_y: float, window: bool, col: Color) -> void:
	var a := u - w * 0.5
	var b := u + w * 0.5
	var ua := maxf(a - CASING_W_M, 0.0)
	var ub := minf(b + CASING_W_M, edge_len)
	var y1 := y0 + h
	_facade_box(st, p_i, dir, out, ua, a, y0, y1, 0.0, CASING_OUT_M, col)
	_facade_box(st, p_i, dir, out, b, ub, y0, y1, 0.0, CASING_OUT_M, col)
	_facade_box(st, p_i, dir, out, maxf(ua - 0.015, 0.0), minf(ub + 0.015, edge_len),
		y1, minf(y1 + 0.11, maxf(top_y, y1)), 0.0, CASING_OUT_M + 0.012, col)
	if window:
		_facade_box(st, p_i, dir, out, maxf(ua - 0.025, 0.0), minf(ub + 0.025, edge_len),
			maxf(y0 - 0.04, base_y), y0, 0.0, 0.07, col)
		_facade_box(st, p_i, dir, out, ua, ub, maxf(y0 - 0.11, base_y), y0 - 0.04, 0.0, CASING_OUT_M - 0.006, col)


## The window itself, set in the opening behind `face` (0 = the wall, a bay's front otherwise):
## the frame lining it, the sash, and the bars. The glass (_attach_openings) runs through them.
static func _window_unit(st: SurfaceTool, p_i: Vector2, dir: Vector2, out: Vector2, u: float, w: float,
		y0: float, h: float, look: String, grid: String, face: float, col: Color) -> void:
	_facade_ring(st, p_i, dir, out, u, w, y0, h, JAMB_W_M, face + JAMB_IN_M, face, col.darkened(0.06))
	var wi := w - JAMB_W_M * 2.0
	var hi := h - JAMB_W_M * 2.0
	if wi < 0.08 or hi < 0.08:
		return
	_facade_ring(st, p_i, dir, out, u, wi, y0 + JAMB_W_M, hi, SASH_W_M, face + SASH_BACK_M, face + SASH_FRONT_M, col)
	_window_bars(st, p_i, dir, out, u, wi, y0 + JAMB_W_M, hi, look, grid, face, col)


## How a window style is cut into sashes: Vector2i(across, up).
static func window_sashes(look: String) -> Vector2i:
	match look:
		"triple":
			return Vector2i(3, 1)
		"double_hung":
			return Vector2i(2, 2)
		"pair", "casement", "slider":
			return Vector2i(2, 1)
	return Vector2i(1, 1)


## The lights a divided sash is cut into: Vector2i(across, up). "colonial" divides the
## whole sash into panes about 0.28 x 0.36 m; "cross" into four; "craftsman" divides only
## its top third, by upright bars (`up` is 1 and the caller draws the one rail under them).
const WINDOW_GRIDS := ["", "colonial", "cross", "craftsman"]
const PANE_W_M := 0.28
const PANE_H_M := 0.36


static func window_lights(grid: String, sash_w: float, sash_h: float) -> Vector2i:
	if grid == "colonial":
		return Vector2i(clampi(int(round(sash_w / PANE_W_M)), 2, 8), clampi(int(round(sash_h / PANE_H_M)), 2, 8))
	if grid == "cross":
		return Vector2i(2, 2)
	if grid == "craftsman":
		return Vector2i(clampi(int(round(sash_w / PANE_W_M)), 2, 8), 1)
	return Vector2i(1, 1)


## The bars of a window, the glass running through them: the mullions and rails between its
## sashes, then the glazing bars of a divided light.
static func _window_bars(st: SurfaceTool, p_i: Vector2, dir: Vector2, out: Vector2, u: float, w: float,
		y0: float, h: float, look: String, grid: String, face: float, col: Color) -> void:
	var sash := window_sashes(look)
	var sw := w / float(sash.x)
	var sh := h / float(sash.y)
	var mull := 0.035 if sash.x == 3 else 0.025
	var m0 := face + SASH_BACK_M
	var m1 := face + SASH_FRONT_M
	var b0d := face + GLASS_AT_M - 0.011
	var b1d := face + GLASS_AT_M + 0.011
	for i in range(1, sash.x):
		var mu := u - w * 0.5 + sw * float(i)
		_facade_box(st, p_i, dir, out, mu - mull, mu + mull, y0, y0 + h, m0, m1, col)
	for j in range(1, sash.y):
		var my := y0 + sh * float(j)
		_facade_box(st, p_i, dir, out, u - w * 0.5 + SASH_W_M, u + w * 0.5 - SASH_W_M, my - 0.025, my + 0.025, m0, m1 + 0.008, col)
	if grid == "":
		return
	var lights := window_lights(grid, sw, sh)
	var bar := 0.011
	for i in sash.x:
		var u0 := u - w * 0.5 + sw * float(i)
		for j in sash.y:
			var b0 := y0 + sh * float(j)
			var top0 := b0
			if grid == "craftsman":
				top0 = b0 + sh * 0.66
				_facade_box(st, p_i, dir, out, u0, u0 + sw, top0 - bar, top0 + bar, b0d, b1d, col)
			for k in range(1, lights.x):
				var bu := u0 + sw * float(k) / float(lights.x)
				_facade_box(st, p_i, dir, out, bu - bar, bu + bar, top0, b0 + sh, b0d, b1d, col)
			for k in range(1, lights.y):
				var by := b0 + sh * float(k) / float(lights.y)
				_facade_box(st, p_i, dir, out, u0, u0 + sw, by - bar, by + bar, b0d, b1d, col)


## A box bay round a window: cheeks, a seat board, a head and the casing at its front.
static func _facade_bay(st: SurfaceTool, p_i: Vector2, dir: Vector2, out: Vector2, u: float, w: float,
		y0: float, h: float, depth: float, col: Color) -> void:
	var fw := FACADE_FRAME_W_M + 0.03
	var nrm := Vector3(out.x, 0.0, out.y)
	var d3 := Vector3(dir.x, 0.0, dir.y)
	var ua := u - w * 0.5 - fw
	var ub := u + w * 0.5 + fw
	var ya := y0 - fw
	var yb := y0 + h + fw
	# the casing, at the bay's front
	_facade_quad(st, p_i, dir, out, ua, ub, y0 + h, yb, depth, col, nrm)
	_facade_quad(st, p_i, dir, out, ua, ub, ya, y0, depth, col, nrm)
	_facade_quad(st, p_i, dir, out, ua, u - w * 0.5, y0, y0 + h, depth, col, nrm)
	_facade_quad(st, p_i, dir, out, u + w * 0.5, ub, y0, y0 + h, depth, col, nrm)
	var at := func(uu: float, yy: float, dd: float) -> Vector3:
		var q := p_i + dir * uu + out * dd
		return Vector3(q.x, yy, q.y)
	var shade := col.darkened(0.08)
	# cheeks (outward along the wall), the seat (down) and the head (up, a little shed)
	_facade_face(st, at.call(ua, ya, 0.0), at.call(ua, yb, 0.0), at.call(ua, yb, depth), at.call(ua, ya, depth), -d3, shade)
	_facade_face(st, at.call(ub, ya, depth), at.call(ub, yb, depth), at.call(ub, yb, 0.0), at.call(ub, ya, 0.0), d3, shade)
	_facade_face(st, at.call(ua, ya, 0.0), at.call(ua, ya, depth), at.call(ub, ya, depth), at.call(ub, ya, 0.0), Vector3.DOWN, col.darkened(0.2))
	var lift := minf(depth * 0.35, 0.12)
	_facade_face(st, at.call(ua - 0.03, yb + lift, 0.0), at.call(ub + 0.03, yb + lift, 0.0), at.call(ub + 0.03, yb, depth + 0.04),
		at.call(ua - 0.03, yb, depth + 0.04), (Vector3.UP * depth + nrm * lift).normalized(), col.darkened(0.04))
	# the inside faces of the cheeks, seat and head, seen through the glass
	_facade_face(st, at.call(u - w * 0.5, y0, depth), at.call(u - w * 0.5, y0 + h, depth), at.call(u - w * 0.5, y0 + h, 0.0),
		at.call(u - w * 0.5, y0, 0.0), d3, shade)
	_facade_face(st, at.call(u + w * 0.5, y0, 0.0), at.call(u + w * 0.5, y0 + h, 0.0), at.call(u + w * 0.5, y0 + h, depth),
		at.call(u + w * 0.5, y0, depth), -d3, shade)
	_facade_face(st, at.call(u - w * 0.5, y0, 0.0), at.call(u + w * 0.5, y0, 0.0), at.call(u + w * 0.5, y0, depth),
		at.call(u - w * 0.5, y0, depth), Vector3.UP, col)
	_facade_face(st, at.call(u - w * 0.5, y0 + h, depth), at.call(u + w * 0.5, y0 + h, depth), at.call(u + w * 0.5, y0 + h, 0.0),
		at.call(u - w * 0.5, y0 + h, 0.0), Vector3.DOWN, shade)


## One four-cornered face on the facade surface, its front toward `nrm` (clockwise from
## there: a back face is lit with its normal turned round, so the frames lit from behind).
static func _facade_face(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3,
		nrm: Vector3, col: Color) -> void:
	var tris := [a, b, c, a, c, d]
	if (b - a).cross(c - a).dot(nrm) > 0.0:
		tris = [a, c, b, a, d, c]
	for v: Vector3 in tris:
		st.set_normal(nrm)
		st.set_color(col)
		st.set_uv(Vector2.ZERO)
		st.add_vertex(v)


## The proud windows of a roof's dormers.
static func _dormer_windows(roof: Dictionary, poly: PackedVector2Array, base_y: float,
		height_m: float) -> Array:
	if not roof.get("pieces") is Array:
		return []
	var wall_h := _wall_height_m(height_m, roof, poly)
	var m := RoofPieces.model(roof["pieces"], {-1: base_y + wall_h}, base_y)
	return RoofPieces.dormer_geometry(m)["windows"]


static func _append_dormer_windows(st: SurfaceTool, windows: Array) -> void:
	for w: Dictionary in windows:
		var p: Vector2 = w["p"]
		var dir: Vector2 = w["dir"]
		var out: Vector2 = w["out"]
		var nrm := Vector3(out.x, 0.0, out.y)
		var u0 := float(w["u0"])
		var u1 := float(w["u1"])
		var y0 := float(w["y0"])
		var y1 := float(w["y1"])
		var frame_col := Color(0.9, 0.9, 0.88)
		var u := (u0 + u1) * 0.5
		var open := bool(w.get("open", false))
		# an open clerestory pane is a real hole (the interior draws its glass): its window sits in
		# it. Any other dormer window stands on its wall, in a frame deep enough to hold it.
		var face := 0.0 if open else DORMER_AT_M
		if not open:
			_facade_quad(st, p, dir, out, u0, u1, y0, y1, face + GLASS_AT_M, WINDOW_COLOR, nrm)
		_facade_ring(st, p, dir, out, u, u1 - u0 + FACADE_FRAME_W_M * 2.0, y0 - FACADE_FRAME_W_M,
			y1 - y0 + FACADE_FRAME_W_M * 2.0, FACADE_FRAME_W_M, 0.0, face + CASING_OUT_M * 0.5, frame_col)
		_facade_ring(st, p, dir, out, u, u1 - u0, y0, y1 - y0, SASH_W_M, face + SASH_BACK_M, face + SASH_FRONT_M, frame_col)
		_facade_box(st, p, dir, out, u - 0.02, u + 0.02, y0, y1, face + SASH_BACK_M, face + SASH_FRONT_M, frame_col)


static func _facade_quad(st: SurfaceTool, p_i: Vector2, dir: Vector2, out: Vector2,
		u0: float, u1: float, y0: float, y1: float, proud: float,
		col: Color, nrm: Vector3) -> void:
	if u1 <= u0 or y1 <= y0:
		return
	var o := out * proud
	var a2 := p_i + dir * u0 + o
	var b2 := p_i + dir * u1 + o
	var a0 := Vector3(a2.x, y0, a2.y)
	var a1 := Vector3(a2.x, y1, a2.y)
	var b0 := Vector3(b2.x, y0, b2.y)
	var b1 := Vector3(b2.x, y1, b2.y)
	for v in [a0, b1, a1, a0, b0, b1]:
		st.set_normal(nrm)
		st.set_color(col)
		st.set_uv(Vector2.ZERO)
		st.add_vertex(v)


static func make_facade_material() -> Material:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://core/terrain/building_facade.gdshader")
	return mat


static func _append_footprint(st_walls: SurfaceTool, st_roof: SurfaceTool,
		poly: PackedVector2Array, height_m: float, roof: Dictionary, colors: Dictionary,
		elev: PackedFloat32Array, res: int,
		height_extent_m: float, center_elev: float,
		detail_elev: PackedFloat32Array = PackedFloat32Array(),
		detail_cols: int = 0, detail_rows: int = 0, detail_extent_m: float = 0.0,
		base_offset_m: float = 0.0, wall_mode: int = WallMode.LAP,
		wall_seed: float = 0.0, foundation: String = "slab",
		openings: Array = [], overhang_m: float = 0.0, grammar: int = 0,
		lit: float = 0.0, chips: Variant = null, look: Dictionary = {}, ruin: Variant = null) -> bool:
	var home := poly_centroid(poly)   # as building_tag takes it, before any cleaning
	var n := poly.size()
	if n < 3:
		_bump("too_few")
		return false
	if poly[0].distance_squared_to(poly[n - 1]) < 0.01:
		poly = poly.slice(0, n - 1)
		n = poly.size()
	if n < 3:
		_bump("too_few")
		return false
	poly = _ensure_ccw(poly)

	# Triangulate; if the ear-clipper rejects the raw OSM way, retry on a cleaned
	# footprint (dedupe + drop collinear spikes). This rescues the many messy
	# residential ways that would otherwise vanish entirely on first load.
	var tri_indices := Geometry2D.triangulate_polygon(poly)
	if tri_indices.is_empty():
		var cleaned := _ensure_ccw(_clean_poly(poly))
		if cleaned.size() >= 3:
			var tri2 := Geometry2D.triangulate_polygon(cleaned)
			if not tri2.is_empty():
				poly = cleaned
				n = poly.size()
				tri_indices = tri2
	if tri_indices.is_empty():
		_bump("tri_fail")
		return false

	# Seat the house body on the HIGHEST corner sample so eaves/floors clear the
	# uphill terrain (no more sunk-into-the-hill look), then drop a foundation
	# skirt to the LOWEST corner so the downhill side rests on a plinth instead of
	# floating — the wall shader paints everything below the base line as concrete.
	# base_offset_m is the user's vertical-placement nudge from the style layer.
	var extents := footprint_ground_extents(poly, elev, res, height_extent_m,
		center_elev, detail_elev, detail_cols, detail_rows, detail_extent_m)
	var foot_low: float = extents[0]
	var foot_high: float = extents[1]
	var base_y := foot_high + base_offset_m
	var skirt_y := foot_low - FOUNDATION_SKIRT_M
	# Clamp the auto-foundation so a steep lot or a lone DEM spike can't launch the
	# house onto an absurd plinth (the skirt just embeds at the cap instead).
	# An extracted house on a slope: the skirt reaches down the drop its
	# footing had on the map.
	if float(look.get("skirt_m", 0.0)) > 0.0:
		skirt_y = base_y - clampf(float(look["skirt_m"]), FOUNDATION_SKIRT_M, MAX_FOUNDATION_STEP_M)
	if base_y - skirt_y > MAX_FOUNDATION_STEP_M:
		skirt_y = base_y - MAX_FOUNDATION_STEP_M
	if foundation == "stem":
		skirt_y = minf(skirt_y, base_y - 0.85)
	elif foundation == "piers" or foundation == "none":
		# "none" = an upper storey: it stands on the storey below (or hangs
		# over it), so no skirt and no piers under its corners
		skirt_y = base_y - 0.06

	# OSM `height` is top-of-structure above local ground — roof must not exceed it.
	var wall_h := _wall_height_m(height_m, roof, poly)
	var frame := _roof_frame(poly, roof, base_y, wall_h, height_m)
	var top_y := base_y + height_m

	var bottom_p: Array[Vector3] = []
	bottom_p.resize(n)
	for i in n:
		bottom_p[i] = Vector3(poly[i].x, skirt_y, poly[i].y)

	# Flat shading: every triangle carries its own three vertices + a single face
	# normal, so wall corners and roof edges stay crisp instead of being averaged
	# into a smeared, balloon-like surface (shared vertices + generate_normals).
	# Wall faces carry explicit metric UVs ([a, b, c, uv_a, uv_b, uv_c]); roof
	# UVs are derived per-face at emission time.
	var wall_faces: Array = []
	var roof_faces: Array = []

	# Floor (faces down), on the walls surface — unseen underground; its
	# negative V lands in the wall shader's foundation band.
	for t in range(0, tri_indices.size(), 3):
		var f0 := tri_indices[t]
		var f1 := tri_indices[t + 1]
		var f2 := tri_indices[t + 2]
		if _plan_cross(poly[f0], poly[f1], poly[f2]) < 0.0:
			var tmp := f1
			f1 = f2
			f2 = tmp
		var floor_v := skirt_y - base_y
		wall_faces.append([bottom_p[f0], bottom_p[f1], bottom_p[f2],
			Vector2(poly[f0].x, floor_v),
			Vector2(poly[f1].x, floor_v),
			Vector2(poly[f2].x, floor_v)])

	# Pitched roofs take the crease-split ridge path; flat roofs (explicit tag,
	# unknown shape, degenerate-footprint guardrail) get walls straight up + a
	# level cap. When the ridge path collapses to zero valid triangles (slivers,
	# self-intersections), fall back to the flat cap so the house never vanishes.
	var used_flat := frame.is_empty()
	if not used_flat:
		var pitched_roof: Array = []
		var roof_poly := poly
		var roof_tris := tri_indices
		if frame.has("model"):
			var ol := RoofPieces.outline(frame["model"], poly)
			var ol_tris := Geometry2D.triangulate_polygon(ol)
			if not ol_tris.is_empty():
				roof_poly = ol
				roof_tris = ol_tris
		elif overhang_m > 0.02:
			var ext := _expanded_footprint(poly, overhang_m)
			if not ext.is_empty():
				var ext_tris := Geometry2D.triangulate_polygon(ext)
				if not ext_tris.is_empty():
					frame["ext"] = overhang_m
					roof_poly = ext
					roof_tris = ext_tris
		_emit_pitched_roof(pitched_roof, roof_poly, roof_tris, frame)
		if frame.has("model"):
			_mark_membrane(pitched_roof, frame["model"])
			_mark_materials(pitched_roof, frame["model"], float(BuildingStylePacks.ROOF_MAT_ALPHA.get(
				str(look.get("roof_material", "shingle")), 1.0)))
		if frame.has("ext") or bool(frame.get("fascia", false)):
			_emit_fascia(pitched_roof, roof_poly, frame)
		if bool(look.get("chimney", false)):
			_emit_chimney(wall_faces, frame, base_y, wall_seed, look.get("chimney_opts", {}))
		if _count_valid_tris(pitched_roof) == 0:
			used_flat = true
			_bump("flat_fallback")
		else:
			roof_faces.append_array(pitched_roof)
			_emit_pitched_walls(wall_faces, poly, frame, skirt_y, base_y, openings)
			if frame.has("model"):
				_emit_dormer_walls(wall_faces, frame["model"], base_y, poly)
	if used_flat:
		_emit_flat_walls_roof(wall_faces, roof_faces, poly, tri_indices,
			skirt_y, top_y, base_y, openings, look.get("flat_cover"))

	var wall_col: Color = colors.get("wall", Color(0.74, 0.71, 0.67))
	# Wall COLOR.a = the trim colour index (building_wall.gdshader).
	var trim_i := clampi(int(look.get("trim", 0)), 0, 7)
	wall_col.a = (float(trim_i) + 0.5) / 8.0 if not look.is_empty() else 1.0
	var roof_col: Color = colors.get("roof", Color(0.35, 0.33, 0.32))
	# COLOR.a picks the roof material (building_roof.gdshader): 0 flat
	# membrane, 0.25 fascia, 0.5 tile, 0.75 metal, 1 shingle.
	roof_col.a = 0.0 if used_flat else float(BuildingStylePacks.ROOF_MAT_ALPHA.get(
		str(look.get("roof_material", "shingle")), 1.0))
	var fascia_col: Color = BuildingStylePacks.TRIM[trim_i]
	fascia_col.a = 0.25
	var membrane_col := roof_col
	membrane_col.a = 0.0
	var chim_col := Color(0.55, 0.30, 0.24, wall_col.a)

	# UV2 on walls carries (material mode + 0.5, per-building weathering seed)
	# for building_wall.gdshader — see WallMode.
	var wall_uv2 := Vector2(float(int(look.get("wall_code", wall_mode))) + 0.5, wall_seed)
	var chim_uv2 := Vector2(float(WallMode.BRICK) + 0.5, wall_seed)
	var stone_col := Color(0.50, 0.45, 0.40, wall_col.a)
	var stone_uv2 := Vector2(float(WallMode.STONE) + 0.5, wall_seed)
	# CUSTOM0 for the wall shader's windows: (facade length m, eave height above
	# base m, window grammar + 0.5, lit fraction). Floors carry length 0.
	var eave_h := (float(frame["eave_y"]) - base_y) if not used_flat else (top_y - base_y)
	var g_use := grammar if openings.is_empty() else 0
	st_walls.set_custom_format(0, SurfaceTool.CUSTOM_RGBA_FLOAT)
	var emitted := false
	for f in wall_faces:
		var a: Vector3 = f[0]
		var b: Vector3 = f[1]
		var c: Vector3 = f[2]
		var nrm := (b - a).cross(c - a)
		if nrm.length_squared() < 1e-10:
			continue
		nrm = nrm.normalized()
		var flen := float(f[6]) if (f as Array).size() > 6 else 0.0
		var cust := Color(flen, eave_h, float(g_use) + 0.5, lit)
		var chim := (f as Array).size() > 7
		var stone := chim and str(f[7]) == "chim_stone"
		for k in 3:
			st_walls.set_normal(nrm)
			st_walls.set_color((stone_col if stone else chim_col) if chim else wall_col)
			st_walls.set_uv(f[3 + k])
			st_walls.set_uv2((stone_uv2 if stone else chim_uv2) if chim else wall_uv2)
			st_walls.set_custom(0, cust)
			if ruin != null:
				st_walls.set_custom(1, ruin)
			st_walls.add_vertex(f[k])
		emitted = true
	var piece_uv := not used_flat and frame.has("model")
	# CUSTOM0 on roofs is for the ruined look (F-045): a roof must age with its
	# walls, so it carries the house's seed, height, eave and wall material. Half
	# floats, always there: moving the world's slider then rebuilds nothing.
	st_roof.set_custom_format(0, SurfaceTool.CUSTOM_RGBA_HALF)
	var wall_mat_i := float(RuinModel.wall_mat(int(look.get("wall_code", wall_mode)) % 16))
	for f in roof_faces:
		var a: Vector3 = f[0]
		var b: Vector3 = f[1]
		var c: Vector3 = f[2]
		var nrm := (b - a).cross(c - a)
		if nrm.length_squared() < 1e-10:
			continue
		nrm = nrm.normalized()
		var uvs := _roof_face_uvs(a, b, c, nrm)
		if piece_uv:
			_piece_course_uvs(uvs, a, b, c, nrm, float(frame["eave_y"]))
		var rc := roof_col
		if (f as Array).size() > 3:
			var tag := str(f[3])
			if tag == "membrane":
				rc = membrane_col
			elif tag.begins_with("mat:"):
				rc = roof_col
				rc.a = float(tag.substr(4))
			else:
				rc = fascia_col
		for k in 3:
			st_roof.set_normal(nrm)
			st_roof.set_color(rc)
			st_roof.set_uv(uvs[k])
			st_roof.set_uv2(_roof_geo_uv(f[k]))
			st_roof.set_custom(0, Color(wall_seed, (f[k] as Vector3).y - base_y, eave_h, wall_mat_i))
			if ruin != null:
				st_roof.set_custom(1, ruin)
			st_roof.add_vertex(f[k])
		emitted = true
	if emitted:
		_bump("flat" if used_flat else "pitched")
		if chips is Array and g_use > 0 and lit > 0.0:
			_add_glow_chips(chips, poly, base_y, eave_h, wall_seed, lit, home)
	else:
		_bump("no_geom")
	return emitted


## The footprint grown by `d` metres (the roof's outline over the eaves);
## empty when the offset fails.
static func _expanded_footprint(poly: PackedVector2Array, d: float) -> PackedVector2Array:
	var res := Geometry2D.offset_polygon(poly, d, Geometry2D.JOIN_MITER)
	var best := PackedVector2Array()
	var best_a := 0.0
	for r in res:
		var pr: PackedVector2Array = r
		var a := footprint_area_m2(pr)
		if a > best_a:
			best_a = a
			best = pr
	if best.size() < 3 or best_a < footprint_area_m2(poly):
		return PackedVector2Array()
	return _ensure_ccw(best)


## A vertical fascia board down from the roof's outer edge, split at the
## creases so its top follows the roof planes.
static func _emit_fascia(roof_faces: Array, poly: PackedVector2Array, frame: Dictionary) -> void:
	var creases := _crease_lines(frame)
	var n := poly.size()
	for i in n:
		var j := (i + 1) % n
		var pts := _split_edge_at_creases(poly[i], poly[j], frame, creases)
		for k in pts.size() - 1:
			var q0: Vector2 = pts[k]
			var q1: Vector2 = pts[k + 1]
			var h0 := _roof_height_at(q0, frame)
			var h1 := _roof_height_at(q1, frame)
			var t0 := Vector3(q0.x, h0, q0.y)
			var t1 := Vector3(q1.x, h1, q1.y)
			var b0 := Vector3(q0.x, h0 - FASCIA_M, q0.y)
			var b1 := Vector3(q1.x, h1 - FASCIA_M, q1.y)
			roof_faces.append([b0, t0, t1, "fascia"])
			roof_faces.append([b0, t1, b1, "fascia"])


## A brick chimney through one slope near the ridge: a 0.65 m box from below
## the roof to 0.7 m over the ridge, with a cap. Faces carry slot 7 so the
## wall pass draws them as brick with no windows or trim.
static func _emit_chimney(faces: Array, frame_in: Dictionary, base_y: float, seed: float,
		opts: Dictionary = {}) -> void:
	# A roof of pieces puts it on its biggest ridged piece.
	var frame := frame_in
	if frame_in.has("model"):
		if not frame_in.has("chim"):
			return
		frame = frame_in["chim"]
	var shape := str(frame.get("shape", ""))
	if shape in ["skillion", "lean_to", "flat", ""]:
		return
	var h := int(seed * 1024.0)
	var side := 1.0 if h % 2 == 0 else -1.0
	var along := float(frame["ridge_half_len"]) * (0.55 if h % 3 != 0 else -0.55)
	var across := float(frame["half_w"]) * 0.32 * side
	var axis: Vector2 = frame["axis"]
	var perp: Vector2 = frame["perp"]
	var c: Vector2 = (frame["center"] as Vector2) + axis * along + perp * across
	if opts.has("at"):
		c = opts["at"]
	var hw := 0.4
	# its own size: w along the ridge, d across it
	var ha := float(opts.get("w_m", hw * 2.0)) * 0.5
	var hd := float(opts.get("d_m", opts.get("w_m", hw * 2.0))) * 0.5
	var corners := [c + (axis + perp) * hw, c + (axis - perp) * hw,
		c + (-axis - perp) * hw, c + (-axis + perp) * hw]
	if opts.has("w_m") or opts.has("d_m"):
		corners = [c + axis * ha + perp * hd, c + axis * ha - perp * hd,
			c - axis * ha - perp * hd, c - axis * ha + perp * hd]
	var low := INF
	var high := -INF
	for q in corners:
		var ry := _roof_height_at(q, frame_in)
		low = minf(low, ry)
		high = maxf(high, ry)
	# a valley can run under the stack: the roof is lowest inside it, not at a corner
	for gi in (5 if frame_in.has("model") else 0):
		for gj in 5:
			var gq: Vector2 = (corners[0] as Vector2).lerp(corners[1], float(gi) / 4.0).lerp(
				(corners[3] as Vector2).lerp(corners[2], float(gi) / 4.0), float(gj) / 4.0)
			var gy := _roof_height_at(gq, frame_in)
			if is_finite(gy):
				low = minf(low, gy)
	# a hair into the roof only: any deeper and it shows under a vaulted ceiling
	# (a roof of pieces may have a vaulted room under it; a plain roof keeps its old stack)
	var y0 := low - (0.04 if frame_in.has("model") else 0.15)
	var y1 := float(frame["top_y"]) + 1.0
	if opts.has("h_m"):
		y1 = high + float(opts["h_m"])
	elif opts.has("at"):
		y1 = maxf(high + 0.9, float(frame["top_y"]) + 0.6)
	var tag := "chim_stone" if str(opts.get("material", "")) == "stone" else "chim"
	_chimney_box(faces, c, corners, y0, y1, base_y, tag, not opts.is_empty())
	if not opts.is_empty():
		# a cap course standing a little proud of the stack, and a flue over it
		var e := 0.06
		var cap := [c + axis * (ha + e) + perp * (hd + e), c + axis * (ha + e) - perp * (hd + e),
			c - axis * (ha + e) - perp * (hd + e), c - axis * (ha + e) + perp * (hd + e)]
		_chimney_box(faces, c, cap, y1, y1 + 0.1, base_y, tag, true)
		var fa := minf(ha, hd) * 0.45
		var flue := [c + (axis + perp) * fa, c + (axis - perp) * fa, c + (-axis - perp) * fa, c + (-axis + perp) * fa]
		_chimney_box(faces, c, flue, y1 + 0.1, y1 + 0.28, base_y, "chim")


## One closed box of a chimney into the wall faces: four sides wound outward and a top.
static func _chimney_box(faces: Array, c: Vector2, corners: Array, y0: float, y1: float,
		base_y: float, tag: String, wrap: bool = false) -> void:
	var run := 0.0
	for i in 4:
		var q0: Vector2 = corners[i]
		var q1: Vector2 = corners[(i + 1) % 4]
		# Outward winding: corners run clockwise in plan seen from above here,
		# so build each side as q1 -> q0 when needed by checking the normal.
		var b0 := Vector3(q0.x, y0, q0.y)
		var b1 := Vector3(q1.x, y0, q1.y)
		var t0 := Vector3(q0.x, y1, q0.y)
		var t1 := Vector3(q1.x, y1, q1.y)
		var mid := (q0 + q1) * 0.5 - c
		var nrm := (t0 - b0).cross(b1 - b0)
		var wd := q0.distance_to(q1)
		var uv_b0 := Vector2(0.0, y0 - base_y)
		var uv_b1 := Vector2(0.8, y0 - base_y)
		var uv_t0 := Vector2(0.0, y1 - base_y)
		var uv_t1 := Vector2(0.8, y1 - base_y)
		if wrap:
			# the courses run on round the corners
			uv_b0.x = run
			uv_t0.x = run
			uv_b1.x = run + wd
			uv_t1.x = run + wd
			run += wd
		if Vector2(nrm.x, nrm.z).dot(mid) >= 0.0:
			faces.append([b0, t0, t1, uv_b0, uv_t0, uv_t1, 0.0, tag])
			faces.append([b0, t1, b1, uv_b0, uv_t1, uv_b1, 0.0, tag])
		else:
			faces.append([b1, t1, t0, uv_b1, uv_t1, uv_t0, 0.0, tag])
			faces.append([b1, t0, b0, uv_b1, uv_t0, uv_b0, 0.0, tag])
	var top: Array = []
	for q in corners:
		top.append(Vector3((q as Vector2).x, y1, (q as Vector2).y))
	var tn: Vector3 = ((top[1] as Vector3) - (top[0] as Vector3)).cross((top[2] as Vector3) - (top[0] as Vector3))
	var uvt := Vector2(0.0, y1 - base_y)
	if tn.y >= 0.0:
		faces.append([top[0], top[1], top[2], uvt, uvt, uvt, 0.0, tag])
		faces.append([top[0], top[2], top[3], uvt, uvt, uvt, 0.0, tag])
	else:
		faces.append([top[0], top[2], top[1], uvt, uvt, uvt, 0.0, tag])
		faces.append([top[0], top[3], top[2], uvt, uvt, uvt, 0.0, tag])


## One warm point a lit house (more on a big footprint), a hand's width out
## from the middle of its longest walls at window height. Whether a house is
## lit is a hash of its seed against the pack's lit fraction.
static func _add_glow_chips(chips: Array, poly: PackedVector2Array, base_y: float,
		eave_h: float, seed: float, lit: float, home: Vector2 = Vector2.ZERO) -> void:
	var n := poly.size()
	var h := int(seed * 1024.0)
	if float((h * 7919 + 13) % 1000) / 1000.0 >= lit:
		return
	var edges: Array = []
	for i in n:
		var j := (i + 1) % n
		edges.append([poly[i].distance_to(poly[j]), i])
	edges.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var count := 3 if footprint_area_m2(poly) > GLOW_LARGE_M2 else 1
	var y := base_y + clampf(eave_h * 0.45, 1.2, 2.2)
	for e_i in mini(count, edges.size()):
		var i := int(edges[e_i][1])
		var j := (i + 1) % n
		var dir := (poly[j] - poly[i]).normalized()
		var out := Vector2(dir.y, -dir.x)
		var mid := (poly[i] + poly[j]) * 0.5 + out * 0.35
		var warm := 0.85 + 0.3 * float((h * (e_i + 3)) % 97) / 97.0
		chips.append([Vector3(mid.x, y, mid.y), warm, home])


## Walls straight up to a level roof cap, plus the flat roof triangles. Shared
## by explicitly-flat buildings and the pitched-roof fallback so a house with
## broken ridge geometry still renders a solid (if flat) roof instead of a hole.
static func _emit_flat_walls_roof(wall_faces: Array, roof_faces: Array,
		poly: PackedVector2Array, tri_indices: PackedInt32Array,
		skirt_y: float, top_y: float, base_y: float, openings: Array = [], cover: Variant = null) -> void:
	var n := poly.size()
	for i in n:
		var j := (i + 1) % n
		var dir := (poly[j] - poly[i]).normalized()
		var start := wall_faces.size()
		if openings.is_empty():
			_wall_quad(wall_faces, poly[i], dir, poly[i], poly[j],
				skirt_y, top_y, top_y, base_y)
		else:
			var holes := BuildingFeatures.holes_on_edge(openings, i,
				poly[i].distance_to(poly[j]), base_y)
			_wall_span(wall_faces, poly[i], dir, poly[i], poly[j],
				skirt_y, top_y, top_y, base_y, holes)
		_tag_edge_faces(wall_faces, start, poly[i].distance_to(poly[j]))
	if cover is Array:
		# A storey under another one (HouseShell): its flat top is drawn only where it
		# is in the open (a deck). Under the floor above it would show through every
		# stairwell and open-to-below area.
		for cp: Variant in cover:
			if not cp is PackedVector2Array or (cp as PackedVector2Array).size() < 3:
				continue
			var cpoly: PackedVector2Array = cp
			var ci := Geometry2D.triangulate_polygon(cpoly)
			for t in range(0, ci.size(), 3):
				var a := cpoly[ci[t]]
				var b := cpoly[ci[t + 1]]
				var c := cpoly[ci[t + 2]]
				if _plan_cross(a, b, c) > 0.0:
					var tmp2 := b
					b = c
					c = tmp2
				roof_faces.append([Vector3(a.x, top_y, a.y), Vector3(b.x, top_y, b.y), Vector3(c.x, top_y, c.y)])
		return
	for t in range(0, tri_indices.size(), 3):
		var r0 := tri_indices[t]
		var r1 := tri_indices[t + 1]
		var r2 := tri_indices[t + 2]
		if _plan_cross(poly[r0], poly[r1], poly[r2]) > 0.0:
			var tmp := r1
			r1 = r2
			r2 = tmp
		roof_faces.append([Vector3(poly[r0].x, top_y, poly[r0].y),
			Vector3(poly[r1].x, top_y, poly[r1].y),
			Vector3(poly[r2].x, top_y, poly[r2].y)])


## Pitched walls (incl. triangular gable-end fills): each boundary edge is split
## where a roof crease crosses it, then extruded up to the roof height field.
## Sharing _roof_height_at with the roof surface keeps wall tops watertight.
static func _emit_pitched_walls(wall_faces: Array, poly: PackedVector2Array,
		frame: Dictionary, skirt_y: float, base_y: float, openings: Array = []) -> void:
	var n := poly.size()
	var creases := _crease_lines(frame)
	var model: Dictionary = frame.get("model", {})
	if not model.is_empty():
		creases = creases + RoofPieces.body_lines(model)
	for i in n:
		var j := (i + 1) % n
		var dir := (poly[j] - poly[i]).normalized()
		var holes: Array = []
		if not openings.is_empty():
			holes = BuildingFeatures.holes_on_edge(openings, i,
				poly[i].distance_to(poly[j]), base_y)
		var edge_pts := _split_edge_at_creases(poly[i], poly[j], frame, creases)
		var start := wall_faces.size()
		for k in edge_pts.size() - 1:
			var q0: Vector2 = edge_pts[k]
			var q1: Vector2 = edge_pts[k + 1]
			var h0 := _roof_height_at(q0, frame)
			var h1 := _roof_height_at(q1, frame)
			if not model.is_empty():
				# up to the roofs standing on walls along THIS stretch, never to a
				# taller neighbour's overhang above it
				var mid := (q0 + q1) * 0.5
				var w0 := RoofPieces.wall_top_in(model, q0, mid)
				var w1 := RoofPieces.wall_top_in(model, q1, mid)
				if w0 != -INF and w1 != -INF:
					h0 = w0
					h1 = w1
			if holes.is_empty():
				_wall_quad(wall_faces, poly[i], dir, q0, q1, skirt_y, h0, h1, base_y)
			else:
				_wall_span(wall_faces, poly[i], dir, q0, q1, skirt_y, h0, h1, base_y, holes)
		_tag_edge_faces(wall_faces, start, poly[i].distance_to(poly[j]))


## Face records from `start` on belong to one facade of length `length`: the
## wall shader lays windows out along it (face slot 6).
static func _tag_edge_faces(faces: Array, start: int, length: float) -> void:
	for k in range(start, faces.size()):
		var f: Array = faces[k]
		if f.size() == 6:
			f.append(length)


## Pitched roof faces: footprint triangulation split along every crease line so
## each resulting triangle lies inside one planar roof face, then lifted onto the
## ridge height field. Appends [a, b, c] Vector3 triples to roof_faces.
static func _emit_pitched_roof(roof_faces: Array, poly: PackedVector2Array,
		tri_indices: PackedInt32Array, frame: Dictionary) -> void:
	var creases := _crease_lines(frame)
	var tris2d: Array = []
	for t in range(0, tri_indices.size(), 3):
		tris2d.append([poly[tri_indices[t]], poly[tri_indices[t + 1]],
			poly[tri_indices[t + 2]]])
	if frame.has("model"):
		tris2d = RoofPieces.split(tris2d, frame["model"])
	else:
		for line in creases:
			tris2d = _split_tris_at_line(tris2d, frame, line)
	for tri2 in tris2d:
		var p0: Vector2 = tri2[0]
		var p1: Vector2 = tri2[1]
		var p2: Vector2 = tri2[2]
		if _plan_cross(p0, p1, p2) > 0.0:
			var tmp2 := p1
			p1 = p2
			p2 = tmp2
		if frame.has("model"):
			# each corner as the pieces over THIS triangle give it (a raised piece's edge)
			var cc := (p0 + p1 + p2) / 3.0
			var e := float(frame["eave_y"])
			var hs: Array = []
			for q: Vector2 in [p0, p1, p2]:
				var hq := RoofPieces.height_in(frame["model"], q, cc)
				hs.append(e if hq == -INF else hq)
			roof_faces.append([Vector3(p0.x, float(hs[0]), p0.y), Vector3(p1.x, float(hs[1]), p1.y),
				Vector3(p2.x, float(hs[2]), p2.y)])
			for un: Array in RoofPieces.under_layers(frame["model"], [p0, p1, p2], cc):
				roof_faces.append([Vector3(p0.x, float(un[0]), p0.y), Vector3(p1.x, float(un[1]), p1.y),
					Vector3(p2.x, float(un[2]), p2.y)])
			continue
		roof_faces.append([Vector3(p0.x, _roof_height_at(p0, frame), p0.y),
			Vector3(p1.x, _roof_height_at(p1, frame), p1.y),
			Vector3(p2.x, _roof_height_at(p2, frame), p2.y)])


## Faces of a roof of pieces no piece covers are a flat membrane at the eave.
static func _mark_membrane(faces: Array, model: Dictionary) -> void:
	for f in faces:
		if (f as Array).size() > 3:
			continue
		var c := Vector2(f[0].x + f[1].x + f[2].x, f[0].z + f[1].z + f[2].z) / 3.0
		if not RoofPieces.is_covered(model, c):
			(f as Array).append("membrane")


## A piece with a material of its own (building_spec.roof_pieces[i].material)
## gets that material's COLOR.a on the faces it shows; a piece that matches the
## house, or has none, is left as it was.
static func _mark_materials(faces: Array, model: Dictionary, house_alpha: float) -> void:
	var alphas := {}
	for pm: Dictionary in model["pieces"]:
		var mat := str(pm.get("material", ""))
		if mat != "" and BuildingStylePacks.ROOF_MAT_ALPHA.has(mat):
			var al := float(BuildingStylePacks.ROOF_MAT_ALPHA[mat])
			if absf(al - house_alpha) > 0.001:
				alphas[str(pm["id"])] = al
	if alphas.is_empty():
		return
	for f in faces:
		if (f as Array).size() > 3:
			continue
		var c := Vector2(f[0].x + f[1].x + f[2].x, f[0].z + f[1].z + f[2].z) / 3.0
		var id := RoofPieces.piece_at(model, c)
		if alphas.has(id):
			(f as Array).append("mat:%.3f" % float(alphas[id]))


## Dormer front walls and cheeks (RoofPieces.dormer_geometry) as wall faces,
## standing on the host roof. Length 0: the wall shader paints no windows on
## them; the proud window is a facade element.
static func _emit_dormer_walls(wall_faces: Array, model: Dictionary, base_y: float,
		foot: PackedVector2Array = PackedVector2Array()) -> void:
	var geo := RoofPieces.dormer_geometry(model)
	for f: Dictionary in geo["faces"]:
		var t: Array = f["tri"]
		var a: Vector3 = t[0]
		var b: Vector3 = t[1]
		var c: Vector3 = t[2]
		# a gable end that is a house wall is already drawn up to the roof
		if str(f["kind"]) == "step" and foot.size() >= 3:
			var mid := Vector2(a.x + b.x + c.x, a.z + b.z + c.z) / 3.0
			if _on_outline(mid, foot, 0.04):
				continue
		var nrm := (b - a).cross(c - a)
		var horiz := Vector2(-nrm.z, nrm.x)
		if horiz.length_squared() < 1e-12:
			horiz = Vector2(1, 0)
		horiz = horiz.normalized()
		wall_faces.append([a, b, c,
			Vector2(a.x * horiz.x + a.z * horiz.y, a.y - base_y),
			Vector2(b.x * horiz.x + b.z * horiz.y, b.y - base_y),
			Vector2(c.x * horiz.x + c.z * horiz.y, c.y - base_y)])


static func _on_outline(p: Vector2, poly: PackedVector2Array, tol: float) -> bool:
	for i in poly.size():
		var q := Geometry2D.get_closest_point_to_segment(p, poly[i], poly[(i + 1) % poly.size()])
		if q.distance_to(p) <= tol:
			return true
	return false


## Count roof triangles that survive the degenerate-normal filter, so the
## pitched branch knows whether it produced any real geometry before committing.
static func _count_valid_tris(faces: Array) -> int:
	var c := 0
	for f in faces:
		var nrm: Vector3 = (f[1] - f[0]).cross(f[2] - f[0])
		if nrm.length_squared() >= 1e-10:
			c += 1
	return c


## Two wall triangles for the sub-edge q0→q1, with metric UVs measured from the
## façade start: U = metres along the edge (courses restart per façade, no
## corner stretch), V = metres above the building base (the skirt goes
## negative, which the wall shader renders as foundation concrete).
static func _wall_quad(faces: Array, edge_start: Vector2, edge_dir: Vector2,
		q0: Vector2, q1: Vector2, skirt_y: float, h0: float, h1: float,
		base_y: float) -> void:
	var u0 := (q0 - edge_start).dot(edge_dir)
	var u1 := (q1 - edge_start).dot(edge_dir)
	var vb := skirt_y - base_y
	var b0 := Vector3(q0.x, skirt_y, q0.y)
	var b1 := Vector3(q1.x, skirt_y, q1.y)
	var t0 := Vector3(q0.x, h0, q0.y)
	var t1 := Vector3(q1.x, h1, q1.y)
	faces.append([b0, t0, t1,
		Vector2(u0, vb), Vector2(u0, h0 - base_y), Vector2(u1, h1 - base_y)])
	faces.append([b0, t1, b1,
		Vector2(u0, vb), Vector2(u1, h1 - base_y), Vector2(u1, vb)])


## Same quad as _wall_quad when no hole overlaps the span. A hole splits the
## span into columns and cuts a rectangle out of each, leaving the skirt under
## a door and the roof above a window.
static func _wall_span(faces: Array, edge_start: Vector2, edge_dir: Vector2,
		q0: Vector2, q1: Vector2, skirt_y: float, h0: float, h1: float,
		base_y: float, holes: Array) -> void:
	var u0 := (q0 - edge_start).dot(edge_dir)
	var u1 := (q1 - edge_start).dot(edge_dir)
	if holes.is_empty() or u1 < u0 + 0.0001:
		_wall_quad(faces, edge_start, edge_dir, q0, q1, skirt_y, h0, h1, base_y)
		return
	var cuts: Array[float] = [u0, u1]
	var hit := false
	for hole in holes:
		var hu0 := float(hole["u0"])
		var hu1 := float(hole["u1"])
		if hu1 <= u0 + 0.0001 or hu0 >= u1 - 0.0001:
			continue
		hit = true
		cuts.append(clampf(hu0, u0, u1))
		cuts.append(clampf(hu1, u0, u1))
	if not hit:
		_wall_quad(faces, edge_start, edge_dir, q0, q1, skirt_y, h0, h1, base_y)
		return
	cuts.sort()
	var us: Array[float] = []
	for c in cuts:
		if us.is_empty() or absf(c - us[us.size() - 1]) > 0.001:
			us.append(c)
	var span := u1 - u0
	for i in us.size() - 1:
		var ua: float = us[i]
		var ub: float = us[i + 1]
		if ub - ua < 0.001:
			continue
		var ta := (ua - u0) / span
		var tb := (ub - u0) / span
		var ya := lerpf(h0, h1, ta)
		var yb := lerpf(h0, h1, tb)
		var roof_hi := maxf(ya, yb)
		var blocks: Array = []
		for hole in holes:
			if float(hole["u1"]) <= ua + 0.0001 or float(hole["u0"]) >= ub - 0.0001:
				continue
			var y_lo := float(hole["y0"])
			var y_hi := float(hole["y1"])
			if y_hi <= skirt_y or y_lo >= roof_hi:
				continue
			blocks.append([maxf(y_lo, skirt_y), minf(y_hi, roof_hi)])
		var qa := edge_start + edge_dir * ua
		var qb := edge_start + edge_dir * ub
		if blocks.is_empty():
			_wall_quad(faces, edge_start, edge_dir, qa, qb, skirt_y, ya, yb, base_y)
			continue
		blocks.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
		var merged: Array = []
		for b in blocks:
			if merged.is_empty() or float(b[0]) > float(merged[merged.size() - 1][1]) + 0.001:
				merged.append([float(b[0]), float(b[1])])
			else:
				merged[merged.size() - 1][1] = maxf(float(merged[merged.size() - 1][1]), float(b[1]))
		var cursor := skirt_y
		var roof_lo := minf(ya, yb)
		for b in merged:
			var y_cut0 := float(b[0])
			if y_cut0 > cursor + 0.001:
				_wall_column_solid(faces, edge_start, edge_dir, qa, qb,
					cursor, y_cut0, ya, yb, base_y, roof_lo)
			cursor = maxf(cursor, float(b[1]))
		if cursor < roof_hi - 0.001:
			_wall_column_solid(faces, edge_start, edge_dir, qa, qb,
				cursor, roof_hi, ya, yb, base_y, roof_lo)


static func _wall_column_solid(faces: Array, edge_start: Vector2, edge_dir: Vector2,
		qa: Vector2, qb: Vector2, y_bot: float, y_top: float,
		ya: float, yb: float, base_y: float, roof_lo: float) -> void:
	if y_top >= roof_lo - 0.001 and y_bot <= roof_lo + 0.001:
		_wall_band(faces, edge_start, edge_dir, qa, qb, y_bot, y_bot, ya, yb, base_y)
	elif y_top >= maxf(ya, yb) - 0.001 and y_bot > roof_lo:
		_wall_band(faces, edge_start, edge_dir, qa, qb,
			minf(y_bot, ya), minf(y_bot, yb), ya, yb, base_y)
	else:
		_wall_band(faces, edge_start, edge_dir, qa, qb, y_bot, y_bot, y_top, y_top, base_y)


static func _wall_band(faces: Array, edge_start: Vector2, edge_dir: Vector2,
		q0: Vector2, q1: Vector2, yb0: float, yb1: float, yt0: float, yt1: float,
		base_y: float) -> void:
	yt0 = maxf(yt0, yb0)
	yt1 = maxf(yt1, yb1)
	if yt0 <= yb0 + 0.0001 and yt1 <= yb1 + 0.0001:
		return
	var u0 := (q0 - edge_start).dot(edge_dir)
	var u1 := (q1 - edge_start).dot(edge_dir)
	var b0 := Vector3(q0.x, yb0, q0.y)
	var b1 := Vector3(q1.x, yb1, q1.y)
	var t0 := Vector3(q0.x, yt0, q0.y)
	var t1 := Vector3(q1.x, yt1, q1.y)
	faces.append([b0, t0, t1,
		Vector2(u0, yb0 - base_y), Vector2(u0, yt0 - base_y), Vector2(u1, yt1 - base_y)])
	faces.append([b0, t1, b1,
		Vector2(u0, yb0 - base_y), Vector2(u1, yt1 - base_y), Vector2(u1, yb1 - base_y)])


## Geo-registered UV2 for a roof vertex: plan position normalized against the
## central ortho square (see ORTHO_HALF_EXTENT_M). Pure plan projection — the
## aerial photo is orthographic, so pitched faces sample the same footprint
## pixels the satellite saw from above.
static func _roof_geo_uv(p: Vector3) -> Vector2:
	var span := ORTHO_HALF_EXTENT_M * 2.0
	return Vector2(p.x / span + 0.5, p.z / span + 0.5)


## Per-face planar UVs for a roof triangle: U runs along the eave (course
## direction), V is true metric distance up the slope — shingle courses stay
## level and square on any face. Flat faces use plan-space metres.
static func _roof_face_uvs(a: Vector3, b: Vector3, c: Vector3, nrm: Vector3) -> Array:
	if nrm.y > 0.99:
		return [Vector2(a.x, a.z), Vector2(b.x, b.z), Vector2(c.x, c.z)]
	var course := Vector3(nrm.z, 0.0, -nrm.x).normalized()
	var slope_dir := nrm.cross(course).normalized()
	return [
		Vector2(a.dot(course), a.dot(slope_dir)),
		Vector2(b.dot(course), b.dot(slope_dir)),
		Vector2(c.dot(course), c.dot(slope_dir)),
	]


## A roof of pieces: V counts courses up the slope from the eave height, so
## two planes of one pitch carry their courses at the same heights and the
## rows meet across a valley or a hip (the plain V depends on where each
## plane happens to stand). Only roofs of pieces use it.
static func _piece_course_uvs(uvs: Array, a: Vector3, b: Vector3, c: Vector3, nrm: Vector3,
		eave_y: float) -> void:
	if nrm.y > 0.99:
		return
	var course := Vector3(nrm.z, 0.0, -nrm.x).normalized()
	var sy := nrm.cross(course).normalized().y
	if absf(sy) < 0.05:
		return
	uvs[0] = Vector2((uvs[0] as Vector2).x, (a.y - eave_y) / sy)
	uvs[1] = Vector2((uvs[1] as Vector2).x, (b.y - eave_y) / sy)
	uvs[2] = Vector2((uvs[2] as Vector2).x, (c.y - eave_y) / sy)


## Wall height below the OSM total height; remainder is reserved for roof slope.
static func _wall_height_m(total_m: float, roof: Dictionary, poly: PackedVector2Array) -> float:
	var shape := str(roof.get("shape", "flat"))
	if shape in ["flat", ""]:
		return total_m
	var wall_m := TerrainBuilder.dict_float(roof, "wall_m", 0.0)
	if wall_m > 0.0:
		return clampf(wall_m, 0.5, total_m)
	var roof_rise := TerrainBuilder.dict_float(roof, "roof_height_m", 0.0)
	if roof_rise <= 0.0:
		var angle := deg_to_rad(TerrainBuilder.dict_float(roof, "angle_deg", 30.0))
		if shape in ["gabled", "saltbox", "pyramidal", "hipped", "round", "mansard"]:
			# Slope run is the OBB half-width for every ridge/hip shape (the
			# height field is Chebyshev distance to the ridge segment).
			roof_rise = _obb_half_width(poly, _ridge_axis(poly, roof)) * tan(angle)
		elif shape in ["skillion", "lean_to"]:
			roof_rise = total_m * 0.2
	roof_rise = clampf(roof_rise, 0.0, minf(total_m * 0.3, 3.5))
	return maxf(total_m - roof_rise, total_m * 0.72)


## Ridge frame for a pitched roof: the local (along-ridge a, across-ridge b)
## coordinate system plus the ridge segment half-length. Returns {} for flat /
## unknown shapes and for degenerate footprints (star-shaped or self-
## intersecting ways get a flat roof rather than garbage creases).
static func _roof_frame(poly: PackedVector2Array, roof: Dictionary, base_y: float,
		wall_h: float, height_m: float) -> Dictionary:
	var shape := str(roof.get("shape", "flat"))
	if shape == "pieces":
		if not roof.get("pieces") is Array:
			return {}
		return RoofPieces.frame(RoofPieces.model(roof["pieces"], {-1: base_y + wall_h}, base_y))
	if shape in ["flat", ""] or wall_h >= height_m - 0.001:
		return {}
	if not shape in ["gabled", "saltbox", "hipped", "pyramidal", "round", "mansard",
			"skillion", "lean_to"]:
		return {}
	var axis := _ridge_axis(poly, roof)
	var center := poly_centroid(poly)
	var half_w := _obb_half_width(poly, axis)
	var half_len := _obb_half_len(poly, axis)
	if footprint_area_m2(poly) < 0.3 * (4.0 * half_w * half_len):
		return {}
	var eave_y := base_y + wall_h
	var top_y := base_y + height_m
	var frame := {
		"shape": shape,
		"axis": axis,
		"perp": Vector2(-axis.y, axis.x),
		"center": center,
		"half_w": half_w,
		"eave_y": eave_y,
		"top_y": top_y,
		"rise": maxf(top_y - eave_y, 0.0),
		"ridge_half_len": half_len,
	}
	if shape in ["hipped", "round", "mansard"]:
		frame["ridge_half_len"] = maxf(half_len - half_w, 0.0)
	elif shape == "pyramidal":
		frame["ridge_half_len"] = 0.0
	elif shape in ["skillion", "lean_to"]:
		var slope := tan(deg_to_rad(TerrainBuilder.dict_float(roof, "angle_deg", 30.0)))
		if bool(roof.get("skillion_flip", false)):
			slope = -slope
		frame["slope"] = slope
	return frame


## Roof surface height at plan position p. Ridge shapes use Chebyshev distance
## to the ridge segment (u = max(|b|, |a| - ridge_half_len)) which produces the
## classic planar gable/hip/pyramid faces; skillion is a one-sided ramp.
static func _roof_height_at(p: Vector2, frame: Dictionary) -> float:
	if frame.has("model"):
		var hp := RoofPieces.height_at(frame["model"], p)
		return float(frame["eave_y"]) if hp == -INF else hp
	var rel: Vector2 = p - (frame["center"] as Vector2)
	var a := rel.dot(frame["axis"] as Vector2)
	var b := rel.dot(frame["perp"] as Vector2)
	var eave_y := float(frame["eave_y"])
	if str(frame["shape"]) in ["skillion", "lean_to"]:
		var sext := float(frame.get("ext", 0.0)) * absf(float(frame["slope"]))
		return eave_y + clampf(b * float(frame["slope"]), -sext,
			float(frame["top_y"]) - eave_y + sext)
	var r := float(frame["ridge_half_len"])
	var ext := float(frame.get("ext", 0.0))
	var u := maxf(maxf(absf(b), a - r), maxf(-a - r, 0.0))
	if ext > 0.0 and str(frame["shape"]) in ["gabled", "saltbox"]:
		# Gable rakes: the planes run on past the gable end wall unchanged.
		u = absf(b)
	var hw := maxf(float(frame["half_w"]), 0.001)
	var t := clampf(u / hw, 0.0, 1.0 + ext / hw)
	return eave_y + float(frame["rise"]) * (1.0 - t)


## The roof's surface at plan point p, for a building as resolve_building_params
## gives it (poly, roof, height_m) seated at base_y: {y, normal, flat}. The
## same frame and height field the mesh is built from (_roof_frame,
## _roof_height_at), the normal from its slope a few centimetres either side
## (each roof face is a plane between creases). A flat roof is the top.
static func roof_plane_at(poly: PackedVector2Array, roof: Dictionary, height_m: float, base_y: float,
		p: Vector2) -> Dictionary:
	var pl := poly
	if pl.size() >= 4 and pl[0].distance_squared_to(pl[pl.size() - 1]) < 0.01:
		pl = pl.slice(0, pl.size() - 1)
	if pl.size() < 3:
		return {}
	pl = _ensure_ccw(pl)
	var wall_h := _wall_height_m(height_m, roof, pl)
	var frame := _roof_frame(pl, roof, base_y, wall_h, height_m)
	if frame.is_empty():
		return {"y": base_y + height_m, "normal": Vector3.UP, "flat": true}
	var e := 0.03
	var y := _roof_height_at(p, frame)
	var dx := (_roof_height_at(p + Vector2(e, 0), frame) - _roof_height_at(p - Vector2(e, 0), frame)) / (2.0 * e)
	var dz := (_roof_height_at(p + Vector2(0, e), frame) - _roof_height_at(p - Vector2(0, e), frame)) / (2.0 * e)
	return {"y": y, "normal": Vector3(-dx, 1.0, -dz).normalized(), "flat": false}


## Crease lines of the roof height field as Vector3(ca, cb, c0) coefficients
## over ridge-frame coordinates: the crease is the zero set of ca*a + cb*b + c0.
static func _crease_lines(frame: Dictionary) -> Array:
	if frame.has("model"):
		return RoofPieces.lines(frame["model"])
	var shape := str(frame["shape"])
	if shape in ["skillion", "lean_to"]:
		var lines: Array = [Vector3(0, 1, 0)]
		var slope := float(frame["slope"])
		if slope > 0.001:
			var clamp_b := (float(frame["top_y"]) - float(frame["eave_y"])) / slope
			lines.append(Vector3(0, 1, -clamp_b))
		return lines
	if shape in ["gabled", "saltbox"]:
		return [Vector3(0, 1, 0)]
	var r := float(frame["ridge_half_len"])
	if r <= 0.001:
		# Pyramid: the two plan diagonals |b| == |a|.
		return [Vector3(-1, 1, 0), Vector3(1, 1, 0)]
	# Hip: ridge plus the four hip creases |b| == ±a - r.
	return [Vector3(0, 1, 0), Vector3(-1, 1, r), Vector3(1, 1, -r),
		Vector3(1, 1, r), Vector3(-1, 1, -r)]


static func _crease_eval(p: Vector2, frame: Dictionary, line: Vector3) -> float:
	var rel: Vector2 = p - (frame["center"] as Vector2)
	return line.x * rel.dot(frame["axis"] as Vector2) \
		+ line.y * rel.dot(frame["perp"] as Vector2) + line.z


## Split 2D triangles at the zero set of one crease line so each output
## triangle lies entirely on one side (each side of a crease is planar).
static func _split_tris_at_line(tris_2d: Array, frame: Dictionary, line: Vector3) -> Array:
	var out: Array = []
	for tri in tris_2d:
		var d0 := _crease_eval(tri[0], frame, line)
		var d1 := _crease_eval(tri[1], frame, line)
		var d2 := _crease_eval(tri[2], frame, line)
		var ds := [d0, d1, d2]
		var has_pos := false
		var has_neg := false
		for dv in ds:
			if dv > 0.001:
				has_pos = true
			elif dv < -0.001:
				has_neg = true
		if not (has_pos and has_neg):
			out.append(tri)
			continue
		var pos: Array = []
		var neg: Array = []
		for i in 3:
			var j := (i + 1) % 3
			var di: float = ds[i]
			var dj: float = ds[j]
			if di >= -0.001:
				pos.append(tri[i])
			if di <= 0.001:
				neg.append(tri[i])
			if (di > 0.001 and dj < -0.001) or (di < -0.001 and dj > 0.001):
				var x: Vector2 = (tri[i] as Vector2).lerp(tri[j], di / (di - dj))
				pos.append(x)
				neg.append(x)
		for side in [pos, neg]:
			for k in range(1, side.size() - 1):
				if absf(_plan_cross(side[0], side[k], side[k + 1])) > 1e-7:
					out.append([side[0], side[k], side[k + 1]])
	return out


## Points along boundary edge p0→p1, split where crease lines cross it.
static func _split_edge_at_creases(p0: Vector2, p1: Vector2, frame: Dictionary,
		creases: Array) -> Array:
	var ts: Array[float] = []
	for line in creases:
		var d0 := _crease_eval(p0, frame, line)
		var d1 := _crease_eval(p1, frame, line)
		if (d0 > 0.001 and d1 < -0.001) or (d0 < -0.001 and d1 > 0.001):
			ts.append(d0 / (d0 - d1))
	ts.sort()
	var pts: Array = [p0]
	for t in ts:
		if t <= 1e-5 or t >= 1.0 - 1e-5:
			continue
		var q := p0.lerp(p1, t)
		if q.distance_squared_to(pts[pts.size() - 1]) > 1e-10:
			pts.append(q)
	pts.append(p1)
	return pts


static func _ridge_axis(poly: PackedVector2Array, roof: Dictionary) -> Vector2:
	var dir_deg: float = TerrainBuilder.dict_float(roof, "direction_deg", NAN)
	if not is_nan(dir_deg):
		var rad := deg_to_rad(dir_deg)
		return Vector2(sin(rad), cos(rad)).normalized()
	var best_len := 0.0
	var best := Vector2(1, 0)
	for i in poly.size():
		var j := (i + 1) % poly.size()
		var edge := poly[j] - poly[i]
		var l := edge.length_squared()
		if l > best_len:
			best_len = l
			best = edge.normalized()
	if str(roof.get("orientation", "along")) == "across":
		best = Vector2(-best.y, best.x)
	return best


static func _obb_half_width(poly: PackedVector2Array, axis: Vector2) -> float:
	var perp := Vector2(-axis.y, axis.x)
	var center := Vector2.ZERO
	for p in poly:
		center += p
	center /= float(poly.size())
	var max_d := 0.0
	for p in poly:
		max_d = maxf(max_d, absf((p - center).dot(perp)))
	return maxf(max_d, 1.0)


static func _obb_half_len(poly: PackedVector2Array, axis: Vector2) -> float:
	var center := poly_centroid(poly)
	var max_d := 0.0
	for p in poly:
		max_d = maxf(max_d, absf((p - center).dot(axis)))
	return maxf(max_d, 1.0)


static func _signed_ridge_dist(p: Vector2, axis: Vector2, center: Vector2) -> float:
	var perp := Vector2(-axis.y, axis.x)
	return (p - center).dot(perp)


static func poly_centroid(poly: PackedVector2Array) -> Vector2:
	var c := Vector2.ZERO
	for p in poly:
		c += p
	return c / float(maxi(poly.size(), 1))
