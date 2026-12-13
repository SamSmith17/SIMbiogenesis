class_name AquaticRuntime
extends Node

## Algae and water plants on a world's water (TerrainLoader child "Aquatic",
## `TerrainLoader.aquatic()`). It owns the world's AquaticLayer (what the
## player set for each pond or lake, and the site-wide defaults), and
## publishes what every water shader reads (water_life.gdshaderinc):
##   - the map (AquaticMap) of every body with a record of its own, plus
##     the ponds a floating culture node on the graph grows on (an Azolla
##     pond wired from a pond tank draws its mat ON that pond);
##   - the two defaults (still, flowing) and the day's season vector.
## The map is repainted only when something it shows changes (checked once
## a second); the season once a day of the clock.

const NODE_NAME := "Aquatic"
const POLL_S := 1.0

var loader: Node = null
var _layer: AquaticLayer = AquaticLayer.create_empty()
var _path := ""
var _poll := POLL_S
var _sig := ""
var _doy := -1
var _tex: ImageTexture = null
var _map: Dictionary = {}
var _bodies_drawn := 0
var _cultures: Dictionary = {}   # key -> {kind, cover} from the graph
var _blank_tex: ImageTexture = null
## Checks: the season vector used instead of the clock's when set.
var season_override := Vector4(-1, -1, -1, -1)


func setup(p_loader: Node, lat: float, lon: float) -> void:
	loader = p_loader
	_path = WorldPaths.site_file("aquatic", lat, lon)
	_layer = AquaticLayer.load_from(_path)


func _ready() -> void:
	# A sampler global with no texture reads as an engine default: give it a
	# blank 1x1 one so nothing is painted until a map exists.
	var img := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	_blank_tex = ImageTexture.create_from_image(img)
	RenderingServer.global_shader_parameter_set("water_life_tex", _blank_tex)
	_publish_defaults()


func _exit_tree() -> void:
	# The next world starts clear.
	RenderingServer.global_shader_parameter_set("water_life_rect", Vector4.ZERO)
	RenderingServer.global_shader_parameter_set("water_life_still", Vector4.ZERO)
	RenderingServer.global_shader_parameter_set("water_life_flowing", Vector4.ZERO)
	RenderingServer.global_shader_parameter_set("water_life_season", Vector4.ONE)


func layer() -> AquaticLayer:
	return _layer


func save() -> bool:
	return _layer.save_to(_path)


func _process(delta: float) -> void:
	_poll += delta
	if _poll < POLL_S:
		return
	_poll = 0.0
	refresh()


## Recomputes the cultures and repaints when anything changed.
func refresh(force: bool = false) -> void:
	_publish_season()
	_cultures = _graph_cultures()
	var bodies := _gather_bodies()
	var sig := "%d|%s|%s" % [_layer.rev, str(_cultures.hash()), str(_body_sig(bodies))]
	if not force and sig == _sig:
		return
	_sig = sig
	_publish_defaults()
	_paint(bodies)


func _publish_defaults() -> void:
	RenderingServer.global_shader_parameter_set("water_life_still", AquaticLife.default_vec(_layer.still))
	RenderingServer.global_shader_parameter_set("water_life_flowing", AquaticLife.default_vec(_layer.flowing))


func _publish_season() -> void:
	if season_override.x >= 0.0:
		RenderingServer.global_shader_parameter_set("water_life_season", season_override)
		_doy = -2
		return
	var main := _main()
	if main == null:
		return
	var y := int(main.get("year")) if main.get("year") != null else 2026
	var m := int(main.get("month")) if main.get("month") != null else 7
	var d := int(main.get("day")) if main.get("day") != null else 15
	var doy := SiteReportMetrics.day_of_year(y, m, d)
	if doy == _doy:
		return
	_doy = doy
	var lat := float(main.get("latitude")) if main.get("latitude") != null else 45.0
	RenderingServer.global_shader_parameter_set("water_life_season", AquaticLife.season_vec(doy, lat))


## The season vector in force (checks).
func season_now() -> Vector4:
	if season_override.x >= 0.0:
		return season_override
	var main := _main()
	if main == null:
		return Vector4.ONE
	var doy := SiteReportMetrics.day_of_year(int(main.get("year")), int(main.get("month")), int(main.get("day")))
	return AquaticLife.season_vec(doy, float(main.get("latitude")))


func _main() -> Node:
	if loader != null and loader.get("_main") != null:
		return loader.get("_main")
	return get_tree().current_scene if is_inside_tree() else null


# --- bodies -----------------------------------------------------------------

## The layer key of a water record (`_water_data` entry): a dug pond by its
## stable pond id, any other water by its tag.
static func key_of_record(rec: Dictionary) -> String:
	var pid := str(rec.get("pond_id", ""))
	if bool(rec.get("user", false)) and not pid.is_empty():
		return AquaticLayer.pond_key(pid)
	var tag := str(rec.get("tag", ""))
	if tag.is_empty():
		var poly: PackedVector2Array = rec.get("points", PackedVector2Array())
		if poly.size() >= 3:
			var c := SolarArrayBuilder.centroid(poly)
			tag = "osm_water_%d_%d" % [roundi(c.x), roundi(c.y)]
	return AquaticLayer.water_key(tag)


func _water_records() -> Array:
	if loader == null:
		return []
	var w: Variant = loader.get("_water_data")
	return w if w is Array else []


func key_for_water_index(idx: int) -> String:
	var recs := _water_records()
	if idx < 0 or idx >= recs.size() or not (recs[idx] is Dictionary):
		return ""
	return key_of_record(recs[idx])


## A pond / lake's own record (or the still default when it has none).
func body_for_water_index(idx: int) -> Dictionary:
	var k := key_for_water_index(idx)
	return _layer.body(k) if not k.is_empty() else AquaticLife.resolve({})


func has_own_record(idx: int) -> bool:
	var k := key_for_water_index(idx)
	return not k.is_empty() and _layer.has_body(k)


func set_body_for_water_index(idx: int, rec: Variant) -> void:
	var k := key_for_water_index(idx)
	if k.is_empty():
		return
	_layer.set_body(k, rec)
	save()
	refresh()


func clear_body_for_water_index(idx: int) -> void:
	set_body_for_water_index(idx, {})


func set_default(which: String, rec: Variant) -> void:
	_layer.set_default(which, rec)
	save()
	refresh(true)


## A culture node growing on this water (checks, the pond window): {kind, cover}.
func culture_on_water_index(idx: int) -> Dictionary:
	return _cultures.get(key_for_water_index(idx), {})


func _terrain_xform() -> Transform3D:
	var main := _main()
	var t: Node = main.get_node_or_null("Terrain") if main != null else null
	return (t as Node3D).global_transform if t is Node3D else Transform3D.IDENTITY


## [{poly (world xz), color, key}] of everything painted.
func _gather_bodies() -> Array:
	var out: Array = []
	var xf := _terrain_xform()
	var keyed: Dictionary = {}
	for k in _layer.bodies:
		keyed[k] = AquaticLife.resolve(_layer.bodies[k])
	for k in _cultures:
		var c: Dictionary = _cultures[k]
		var base: Dictionary = keyed.get(k, AquaticLife.resolve(_layer.still))
		keyed[k] = AquaticLife.with_culture(base, str(c["kind"]), float(c["cover"]))
	if not keyed.is_empty():
		for rec_v in _water_records():
			if not (rec_v is Dictionary):
				continue
			var rec: Dictionary = rec_v
			var k2 := key_of_record(rec)
			if not keyed.has(k2):
				continue
			var poly: PackedVector2Array = rec.get("points", PackedVector2Array())
			if poly.size() < 3:
				continue
			out.append({"key": k2, "poly": _to_world(poly, xf), "color": AquaticLife.texel(keyed[k2])})
	return out


static func _to_world(poly: PackedVector2Array, xf: Transform3D) -> PackedVector2Array:
	if xf == Transform3D.IDENTITY:
		return poly
	var o := PackedVector2Array()
	o.resize(poly.size())
	for i in poly.size():
		var p := xf * Vector3(poly[i].x, 0.0, poly[i].y)
		o[i] = Vector2(p.x, p.z)
	return o


static func _body_sig(bodies: Array) -> int:
	var parts: Array = []
	for b_v in bodies:
		var b: Dictionary = b_v
		var poly: PackedVector2Array = b["poly"]
		parts.append([str(b.get("key", "")), poly.size(), snappedf(poly[0].x, 0.1), snappedf(poly[0].y, 0.1),
			str(b["color"])])
	return parts.hash()


func _paint(bodies: Array) -> void:
	_bodies_drawn = bodies.size()
	if bodies.is_empty():
		_map = {}
		RenderingServer.global_shader_parameter_set("water_life_rect", Vector4.ZERO)
		return
	_map = AquaticMap.build(bodies)
	if _map.is_empty():
		RenderingServer.global_shader_parameter_set("water_life_rect", Vector4.ZERO)
		return
	var img: Image = _map["image"]
	if _tex != null and _tex.get_size() == Vector2(img.get_size()):
		_tex.update(img)
	else:
		_tex = ImageTexture.create_from_image(img)
	RenderingServer.global_shader_parameter_set("water_life_tex", _tex)
	RenderingServer.global_shader_parameter_set("water_life_rect", _map["rect"])


# --- cultures on the graph ---------------------------------------------------

## Floating culture nodes (an Azolla pond) whose water comes from a pond tank
## that IS a water body: {layer key: {kind, cover}}.
func _graph_cultures() -> Dictionary:
	var out: Dictionary = {}
	var view: Node = ServiceLocator.graph()
	if view == null:
		return out
	var model = view.get("model")
	if model == null:
		return out
	var items: Array = model.get("items")
	var conns: Array = model.get("connections")
	var plants: Dictionary = {}
	for it_v in items:
		var it: Dictionary = it_v
		if str(it.get("type", "")) != "plant":
			continue
		var sp: Dictionary = it.get("specs", {})
		var kind := AquaticLife.culture_kind(str(sp.get("culture", "")))
		if kind.is_empty():
			continue
		plants[str(it.get("id", ""))] = [kind, sp]
	if plants.is_empty():
		return out
	for c_v in conns:
		var c: Dictionary = c_v
		var tid := str(c.get("target_item_id", ""))
		if not plants.has(tid) or str(c.get("target_handle_id", "")) != "water_in":
			continue
		var src: Dictionary = model.get_item(str(c.get("source_item_id", "")))
		var ssp: Dictionary = src.get("specs", {})
		var tag := str(ssp.get("osm_water_tag", ""))
		if tag.is_empty() or not bool(ssp.get("pond_storage", false)):
			continue
		var wrec: Dictionary = loader.call("_water_rec_for_tag", tag) if loader != null and loader.has_method("_water_rec_for_tag") else {}
		if wrec.is_empty():
			continue
		var key := key_of_record(wrec)
		var poly: PackedVector2Array = wrec.get("points", PackedVector2Array())
		var pond_area := BuildingBuilder.footprint_area_m2(poly) if poly.size() >= 3 else 0.0
		var pl: Array = plants[tid]
		var sp2: Dictionary = pl[1]
		var cover := AquaticLife.culture_cover(CultureSurface.density_of(sp2),
			float(sp2.get("area_m2", 10.0)), pond_area)
		var prev: Dictionary = out.get(key, {})
		if prev.is_empty() or cover > float(prev["cover"]):
			out[key] = {"kind": pl[0], "cover": snappedf(cover, 0.01)}
	return out


## What is drawn (checks).
func state() -> Dictionary:
	return {"bodies": _bodies_drawn, "rect": _map.get("rect", Vector4.ZERO),
		"texel_m": float(_map.get("texel_m", 0.0)), "cultures": _cultures.duplicate(true),
		"still": AquaticLife.default_vec(_layer.still), "flowing": AquaticLife.default_vec(_layer.flowing),
		"season": season_now(), "rev": _layer.rev}


## The painted texel at a world point (checks).
func texel_at(x: float, z: float) -> Color:
	return AquaticMap.sample(_map, x, z)
