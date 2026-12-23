extends SceneTree

## Offline checks of the look of streets (F-058 phase 3b): the shader's numbers
## against their GDScript mirrors (read out of the shader text: nothing headless
## compiles a shader), which streets are painted, the colour of the centre line
## by country, stop lines and crossings only at mapped nodes, the dash, the
## vertex data, wet roads as a function of the clock, shoulders, name clashes.
## Made-up roads at a made-up place (48.4321, -122.1234) only.
##   Godot --headless --path . --script core/city/street_look_selftest.gd

const EXPECTED_CHECKS := 120

const P_SHADER := "res://core/city/street.gdshader"
const P_MARKS := "res://core/city/street_marks.gdshaderinc"
const P_LOOK := "res://core/city/street_look.gdshaderinc"

var _n := 0
var _fail := 0


func _initialize() -> void:
	_test_mirrors()
	_test_flags()
	_test_paint_rules()
	_test_country()
	_test_dash()
	_test_paint_at()
	_test_mark_kinds()
	_test_marks()
	_test_vertex_data()
	_test_wetness()
	_test_covers()
	_test_tint()
	_test_shader_text()
	_test_clashes()
	_test_cache_and_wiring()
	_test_plates()
	_test_wide_centre()
	_test_dash_zones()
	_test_cracks()
	_test_round_one_text()
	_test_round_two()
	if _n != EXPECTED_CHECKS:
		_ok(false, "check count %d, expected %d" % [_n, EXPECTED_CHECKS])
	print("street_look_selftest: %d checks, %d failed -> %s" % [_n, _fail, "PASS" if _fail == 0 else "FAIL"])
	quit(0 if _fail == 0 else 1)


func _ok(c: bool, what: String, got: String = "") -> void:
	_n += 1
	if not c:
		_fail += 1
		print("  FAIL ", what, "" if got.is_empty() else "  (" + got + ")")


func _read(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_as_text() if f != null else ""


## The text without its comments.
func _bare(path: String) -> String:
	var out := PackedStringArray()
	for line in _read(path).split("\n"):
		var i := line.find("//")
		out.append(line.substr(0, i) if i >= 0 else line)
	return "\n".join(out)


func _const(src: String, name: String) -> float:
	var re := RegEx.create_from_string("const\\s+(?:float|int)\\s+%s\\s*=\\s*([-0-9.]+)\\s*;" % name)
	var m := re.search(src)
	return float(m.get_string(1)) if m != null else NAN


func _vec3(src: String, name: String) -> Color:
	var re := RegEx.create_from_string("const\\s+vec3\\s+%s\\s*=\\s*vec3\\(\\s*([-0-9.]+)\\s*,\\s*([-0-9.]+)\\s*,\\s*([-0-9.]+)\\s*\\)" % name)
	var m := re.search(src)
	return Color(float(m.get_string(1)), float(m.get_string(2)), float(m.get_string(3))) if m != null else Color(-1, -1, -1)


func _line(a: Vector2, b: Vector2, tags: Dictionary, step: float = 20.0) -> Dictionary:
	var n := maxi(1, ceili(a.distance_to(b) / step))
	var pts := PackedVector2Array()
	for k in n + 1:
		pts.append(a.lerp(b, float(k) / float(n)))
	return {"points": pts, "tags": tags}


func _flat(_x: float, _z: float) -> float:
	return 10.0


func _net(roads: Array) -> StreetNet:
	var gr := StreetGround.make(WaterGroundSampler.from_fn(Callable(self, "_flat")), TerrainEditTiles.new(), TerrainEditTiles.new())
	var net := StreetNet.build(roads, Vector2.ZERO, 600.0)
	StreetProfile.run(net, gr)
	return net


func _nodes(list: Array) -> Dictionary:
	var xy := PackedVector2Array()
	var tags := {}
	for i in list.size():
		xy.append(list[i][0])
		tags[i] = list[i][1]
	return {"id": PackedInt64Array(), "xy": xy, "tags": tags}


# ----------------------------------------------------------------------------------------------------------------------

func _test_mirrors() -> void:
	var m := _read(P_MARKS)
	var pairs := {"STM_LINE_W": StreetLook.LINE_W, "STM_DASH_ON": StreetLook.DASH_ON, "STM_DASH_PERIOD": StreetLook.DASH_PERIOD,
		"STM_EDGE_INSET": StreetLook.EDGE_INSET, "STM_DOUBLE_OFF": StreetLook.DOUBLE_OFF, "STM_STOP_W": StreetLook.STOP_W,
		"STM_ZEBRA_LEN": StreetLook.ZEBRA_LEN, "STM_ZEBRA_BAR": StreetLook.ZEBRA_BAR, "STM_ZEBRA_PERIOD": StreetLook.ZEBRA_PERIOD,
		"STM_STOP_BACK": StreetLook.STOP_BACK}
	var bad: Array = []
	for k: String in pairs:
		if not is_equal_approx(_const(m, k), float(pairs[k])):
			bad.append(k)
	_ok(bad.is_empty(), "the paint's sizes are the same in the shader and in StreetLook", str(bad))
	var l := _read(P_LOOK)
	var ids := {"STL_PART_ROAD": StreetLook.PART_ROAD, "STL_PART_WALK": StreetLook.PART_WALK, "STL_PART_SOFT": StreetLook.PART_SOFT,
		"STL_PART_PLATE": StreetLook.PART_PLATE, "STL_PART_SKIRT": StreetLook.PART_SKIRT, "STL_SURF_ASPHALT": StreetLook.SURF_ASPHALT,
		"STL_SURF_CONCRETE": StreetLook.SURF_CONCRETE, "STL_SURF_SETT": StreetLook.SURF_SETT, "STL_SURF_DIRT": StreetLook.SURF_DIRT,
		"STL_SURF_GRAVEL": StreetLook.SURF_GRAVEL}
	bad = []
	for k: String in ids:
		if int(_const(l, k)) != int(ids[k]) or is_nan(_const(l, k)):
			bad.append(k)
	_ok(bad.is_empty(), "the part and surface ids are the same", str(bad))
	_ok(is_equal_approx(_const(l, "STL_PLOUGH_KEEP"), StreetLook.PLOUGH_KEEP) and is_equal_approx(StreetLook.PLOUGH_KEEP, 0.15),
		"a ploughed road keeps 15 % of its snow")
	_ok(_vec3(l, "STL_ASPHALT").is_equal_approx(StreetRibbon.ASPHALT) and _vec3(l, "STL_CONCRETE").is_equal_approx(StreetRibbon.CONCRETE)
		and _vec3(l, "STL_DIRT").is_equal_approx(StreetRibbon.DIRT), "the plain ribbon's three colours are phase 3a's")
	# A line is 4 to 6 in wide, a broken line 10 ft with 30 ft gaps, a stop line 12 to 24 in.
	_ok(StreetLook.LINE_W >= 0.1 and StreetLook.LINE_W <= 0.155 and absf(StreetLook.DASH_ON - 3.048) < 0.01
		and absf(StreetLook.DASH_PERIOD - 12.192) < 0.02 and StreetLook.STOP_W >= 0.3 and StreetLook.STOP_W <= 0.61,
		"line widths and the dash are the road-marking sizes")


func _test_flags() -> void:
	var bad := 0
	var n := 0
	for part in 5:
		for surf in 5:
			for paint in [0, 1, 2, 5, 6, 9, 14]:
				for lanes in [1, 2, 4, 6]:
					for ow in 3:
						for mark in [0, 1, 2, 3, StreetLook.mark_bits(3, 3, true), StreetLook.mark_bits(1, 2, false)]:
							var c := StreetLook.pack_flags(part, surf, paint, lanes, ow, mark)
							# As the mesh keeps it: one byte a channel.
							var b := PackedColorArray([c]).to_byte_array()
							var q := Color8(roundi(c.r * 255.0), roundi(c.g * 255.0), roundi(c.b * 255.0), roundi(c.a * 255.0))
							var u := StreetLook.unpack_flags(q)
							n += 1
							if u["part"] != part or u["surface"] != surf or u["paint"] != paint or u["lanes"] != lanes \
									or u["oneway"] != ow or u["mark_bits"] != mark or b.size() != 16:
								bad += 1
	_ok(bad == 0 and n > 3000, "every flag survives a byte per channel", "%d of %d" % [bad, n])
	var u := StreetLook.unpack_flags(StreetLook.pack_flags(0, 0, 0, 2, 0, StreetLook.mark_bits(StreetLook.MARK_BOTH, 2, true)))
	_ok(u["mark"] == StreetLook.MARK_BOTH and u["halves"] == 2 and u["left"] == true, "a mark's kind, halves and side unpack")


func _paint(cls: String, tags: Dictionary, ow: int = 0, w: float = -1.0) -> int:
	var dirt := StreetRules.DIRT.has(str(tags.get("surface", ""))) or cls == "track"
	var surf := StreetLook.surface_code(tags, cls, dirt)
	var hw := w if w > 0.0 else StreetRules.half_width(tags, cls)
	return StreetLook.paint_code(cls, surf, ow, StreetLook.lanes_of(tags, cls, ow), hw)


func _test_paint_rules() -> void:
	_ok(_paint("residential", {}) == 0 and _paint("service", {}) == 0 and _paint("living_street", {}) == 0
		and _paint("unclassified", {}) == 0, "residential and service streets are bare")
	_ok(_paint("track", {}) == 0 and _paint("primary", {"surface": "dirt"}) == 0 and _paint("secondary", {"surface": "gravel"}) == 0
		and _paint("tertiary", {"surface": "unpaved"}) == 0, "no paint on a track, dirt or gravel")
	_ok(_paint("primary", {"surface": "sett"}) == 0, "no paint on sett")
	var p := _paint("primary", {})
	_ok(p % 4 == StreetLook.CENTRE_DOUBLE and (p & StreetLook.PAINT_EDGE) != 0, "a primary road has a double centre line and edge lines")
	var s := _paint("secondary", {})
	_ok(s % 4 == StreetLook.CENTRE_BROKEN and (s & StreetLook.PAINT_EDGE) != 0, "a secondary road a broken centre line and edge lines")
	var t := _paint("tertiary", {})
	_ok(t % 4 == StreetLook.CENTRE_BROKEN and (t & StreetLook.PAINT_EDGE) == 0, "a tertiary road a broken centre line and no edge lines")
	_ok(_paint("tertiary", {}, 0, 2.2) % 4 == 0, "a road too narrow for two lanes has no centre line")
	var o := _paint("primary", {"lanes": "3"}, 1)
	_ok(o % 4 == 0 and (o & StreetLook.PAINT_LANES) != 0, "a one-way road has lane lines and no centre line")
	_ok(_paint("motorway_link", {}, 1) == StreetLook.PAINT_EDGE, "a ramp has edge lines only")
	_ok((_paint("primary", {"lanes": "4"}) & StreetLook.PAINT_LANES) != 0 and (_paint("primary", {"lanes": "2"}) & StreetLook.PAINT_LANES) == 0,
		"lane lines only where a direction has more than one lane")
	_ok(StreetLook.surface_code({"surface": "concrete:plates"}, "primary", false) == StreetLook.SURF_CONCRETE
		and StreetLook.surface_code({"surface": "cobblestone"}, "residential", false) == StreetLook.SURF_SETT
		and StreetLook.surface_code({}, "track", true) == StreetLook.SURF_DIRT
		and StreetLook.surface_code({}, "residential", false) == StreetLook.SURF_ASPHALT, "the surface is read from the map's tag")


func _test_country() -> void:
	_ok(StreetLook.yellow_centre(48.4321, -122.1234) and StreetLook.yellow_centre(19.4, -99.1) and StreetLook.yellow_centre(45.5, -73.6),
		"the centre line is yellow in North America")
	_ok(not StreetLook.yellow_centre(52.5, 13.4) and not StreetLook.yellow_centre(-33.9, 151.2) and not StreetLook.yellow_centre(35.7, 139.7)
		and not StreetLook.yellow_centre(-23.5, -46.6), "and white in Europe, Australia, Japan and Brazil")
	var y := StreetLook.centre_color(48.4321, -122.1234)
	var w := StreetLook.centre_color(52.5, 13.4)
	_ok(y.r > y.b * 4.0 and absf(w.r - w.b) < 0.05, "yellow is yellow and white is white", "%s %s" % [y, w])


func _test_dash() -> void:
	_ok(StreetLook.dash(1.0, 0.01) > 0.99 and StreetLook.dash(6.0, 0.01) < 0.01 and StreetLook.dash(12.2 + 1.0, 0.01) > 0.99,
		"a broken line is painted from 0 to 3 m of every 12 m")
	# A pixel as long as the whole pattern sees its mean, wherever it lies: nothing to shimmer.
	var worst := 0.0
	for i in 50:
		worst = maxf(worst, absf(StreetLook.dash(float(i) * 0.37, StreetLook.DASH_PERIOD) - StreetLook.DASH_ON / StreetLook.DASH_PERIOD))
	_ok(worst < 1e-4, "seen from far the dash is its mean cover at every place", str(worst))
	# Sliding a pixel along changes its cover no faster than the slide.
	var jump := 0.0
	var prev := StreetLook.dash(0.0, 0.8)
	for i in range(1, 400):
		var d := StreetLook.dash(float(i) * 0.05, 0.8)
		jump = maxf(jump, absf(d - prev))
		prev = d
	_ok(jump <= 0.05 / 0.8 + 1e-4, "the cover never jumps as the view pans", str(jump))
	_ok(is_equal_approx(StreetLook.band(0.0, 0.0, 0.06, 0.001), 1.0) and StreetLook.band(0.2, 0.0, 0.06, 0.001) == 0.0
		and absf(StreetLook.band(0.0, 0.0, 0.06, 1.2) - 0.1) < 1e-4, "a line thinner than a pixel covers its share of it")


func _test_paint_at() -> void:
	var w := 3.5
	var broken := {"part": 0, "centre": 1, "lanes": 2, "oneway": 0}
	_ok(StreetLook.paint_at(1.0, 0.0, w, broken, 0.0).y > 0.99 and StreetLook.paint_at(6.0, 0.0, w, broken, 0.0).y < 0.01
		and StreetLook.paint_at(1.0, 0.5, w, broken, 0.0) == Vector2.ZERO, "a broken centre line lies on the middle, in dashes")
	var dbl := {"part": 0, "centre": 2, "edge": true, "lanes": 2, "oneway": 0}
	_ok(StreetLook.paint_at(7.0, 0.11, w, dbl, 0.0).y > 0.99 and StreetLook.paint_at(7.0, -0.11, w, dbl, 0.0).y > 0.99
		and StreetLook.paint_at(7.0, 0.0, w, dbl, 0.0).y < 0.01, "a double line is two lines with a gap")
	_ok(StreetLook.paint_at(7.0, w - 0.3, w, dbl, 0.0).x > 0.99 and StreetLook.paint_at(7.0, -(w - 0.3), w, dbl, 0.0).x > 0.99,
		"edge lines are white, just inside both edges")
	var ow := {"part": 0, "centre": 0, "edge": true, "lane_lines": true, "lanes": 2, "oneway": 1}
	var le := StreetLook.paint_at(1.0, w - 0.3, w, ow, 0.0)
	var re := StreetLook.paint_at(1.0, -(w - 0.3), w, ow, 0.0)
	_ok(le.y > 0.99 and le.x < 0.01 and re.x > 0.99 and re.y < 0.01, "a one-way road's left edge takes the centre colour")
	_ok(StreetLook.paint_at(1.0, 0.0, w, ow, 0.0).x > 0.99 and StreetLook.paint_at(6.0, 0.0, w, ow, 0.0).x < 0.01,
		"its lane line is white and broken")
	var walk := dbl.duplicate()
	walk["part"] = StreetLook.PART_WALK
	var plate := dbl.duplicate()
	plate["part"] = StreetLook.PART_PLATE
	_ok(StreetLook.paint_at(7.0, 0.11, w, walk, 0.0) == Vector2.ZERO and StreetLook.paint_at(7.0, 0.11, w, plate, 0.0) == Vector2.ZERO,
		"nothing is painted on a sidewalk or a junction")
	var none := 0.0
	for i in 200:
		var pa := StreetLook.paint_at(float(i) * 0.31, float(i % 29) * 0.25 - 3.5, w, {"part": 0, "centre": 0, "lanes": 2, "oneway": 0}, 0.0)
		none += pa.x + pa.y
	_ok(none == 0.0, "with no paint and no mark nothing is drawn anywhere")
	# A stop line: across the half that drives toward it, not the other.
	var stop := {"part": 0, "centre": 0, "lanes": 2, "oneway": 0, "mark": StreetLook.MARK_STOP, "halves": 1, "left": false}
	_ok(StreetLook.paint_at(50.0, -1.5, w, stop, 50.0).x > 0.99 and StreetLook.paint_at(50.0, 1.5, w, stop, 50.0).x < 0.01
		and StreetLook.paint_at(52.0, -1.5, w, stop, 50.0).x < 0.01, "a stop line crosses one half of the road, 45 cm thick")
	var zebra := {"part": 0, "centre": 2, "lanes": 2, "oneway": 0, "mark": StreetLook.MARK_ZEBRA, "halves": 0, "left": false}
	var bars := 0
	var prev := 0.0
	for i in 140:
		var v := StreetLook.paint_at(50.0, -w + float(i) * 0.05, w, zebra, 50.0).x
		if v > 0.5 and prev <= 0.5:
			bars += 1
		prev = v
	_ok(bars >= 5 and bars <= 7 and StreetLook.paint_at(50.0, 0.11, w, zebra, 50.0).y < 0.01
		and StreetLook.paint_at(53.0, 0.11, w, zebra, 50.0).y > 0.99, "a crossing is bars across the road, and the centre line stops for it",
		str(bars))


func _test_mark_kinds() -> void:
	_ok(StreetLook.mark_kind({"highway": "stop"}) == StreetLook.MARK_STOP
		and StreetLook.mark_kind({"highway": "traffic_signals"}) == StreetLook.MARK_STOP
		and StreetLook.mark_kind({"highway": "crossing", "crossing": "zebra"}) == StreetLook.MARK_ZEBRA
		and StreetLook.mark_kind({"highway": "crossing", "crossing:markings": "zebra"}) == StreetLook.MARK_ZEBRA
		and StreetLook.mark_kind({"highway": "crossing", "crossing": "traffic_signals"}) == StreetLook.MARK_BOTH,
		"stop signs, signals and marked crossings paint the road")
	_ok(StreetLook.mark_kind({"highway": "crossing", "crossing": "unmarked"}) == 0
		and StreetLook.mark_kind({"highway": "crossing", "crossing:markings": "no"}) == 0
		and StreetLook.mark_kind({"highway": "crossing"}) == 0 and StreetLook.mark_kind({"highway": "give_way"}) == 0
		and StreetLook.mark_kind({"highway": "street_lamp"}) == 0 and StreetLook.mark_kind({}) == 0,
		"an unmarked crossing, a bare crossing node and a give-way sign do not")


func _roads() -> Array:
	return [_line(Vector2(-300, 0), Vector2(300, 0), {"highway": "primary"}),
		_line(Vector2(0, -250), Vector2(0, 250), {"highway": "secondary"}),
		_line(Vector2(-300, 120), Vector2(300, 120), {"highway": "track"})]


func _test_marks() -> void:
	var net := _net(_roads())
	_ok(StreetLook.marks_for(net, {}, Vector2.ZERO, false).is_empty()
		and StreetLook.marks_for(net, _nodes([]), Vector2.ZERO, false).is_empty(), "with no mapped node nothing is marked")
	var nodes := _nodes([
		[Vector2(150, 0), {"highway": "crossing", "crossing": "zebra"}],          # on the primary road
		[Vector2(-150, 0), {"highway": "crossing", "crossing": "unmarked"}],      # not painted
		[Vector2(0, -100), {"highway": "stop"}],                                  # on the secondary road, north arm
		[Vector2(200, 200), {"highway": "crossing", "crossing": "zebra"}],        # on no street
		[Vector2(100, 120), {"highway": "crossing", "crossing": "zebra"}],        # on the dirt track
		[Vector2(-100, 6.0), {"highway": "stop"}],                                # 6 m off the road
	])
	var marks := StreetLook.marks_for(net, nodes, Vector2.ZERO, false)
	var total := 0
	var kinds := {}
	var zebra_s := -1.0
	var stop_ci := -1
	for ci: int in marks:
		for m: Array in marks[ci]:
			total += 1
			var k := int(m[1]) % 4
			kinds[k] = int(kinds.get(k, 0)) + 1
			var c: Dictionary = net.chains[ci]
			var p := StreetNet.point_at(c, float(m[0]))
			if k == StreetLook.MARK_ZEBRA:
				zebra_s = p.distance_to(Vector2(150, 0))
			if k == StreetLook.MARK_STOP:
				stop_ci = ci
	_ok(total == 2 and kinds.get(StreetLook.MARK_ZEBRA, 0) == 1 and kinds.get(StreetLook.MARK_STOP, 0) == 1,
		"only the marked crossing and the stop sign on a paved street are painted", "%d %s" % [total, kinds])
	_ok(zebra_s >= 0.0 and zebra_s < 0.5, "the crossing is where its node is", str(zebra_s))
	# The stop line is on the half that drives toward the junction.
	var okh := false
	var flip := false
	if stop_ci >= 0:
		var c: Dictionary = net.chains[stop_ci]
		var m: Array = marks[stop_ci][0]
		var u := StreetLook.unpack_flags(Color(0, 0, 0, float(m[1]) / 255.0))
		var to_junction := 1 if StreetNet.point_at(c, float(c["L"])).length() < StreetNet.point_at(c, 0.0).length() else -1
		var fl := {"part": 0, "centre": 0, "lanes": 2, "oneway": 0, "mark": u["mark"], "halves": u["halves"], "left": false}
		var neg := StreetLook.paint_at(float(m[0]), -1.5, float(c["w"]), fl, float(m[0])).x
		var pos := StreetLook.paint_at(float(m[0]), 1.5, float(c["w"]), fl, float(m[0])).x
		var lat_on := -1.5 if neg > 0.5 else 1.5
		okh = (neg > 0.5) != (pos > 0.5) and StreetLook.travel_dir(lat_on, 0, false) == to_junction
		var left := StreetLook.marks_for(net, nodes, Vector2.ZERO, true)
		var ul := StreetLook.unpack_flags(Color(0, 0, 0, float(left[stop_ci][0][1]) / 255.0))
		flip = int(ul["halves"]) == 3 - int(u["halves"]) and ul["left"] == true
	_ok(okh, "the stop line is on the half that drives toward the junction")
	_ok(flip, "where traffic keeps left it is on the other half")
	var moved := StreetLook.marks_for(net, _nodes([[Vector2(150, -40), {"highway": "crossing", "crossing": "zebra"}]]), Vector2(0, 40), false)
	_ok(moved.size() == 1, "a node is moved by the map's shift before it is matched")
	# A stop sign beside a crossing is one mark.
	var both := StreetLook.marks_for(net, _nodes([[Vector2(150, 0), {"highway": "crossing", "crossing": "zebra"}],
		[Vector2(146, 0), {"highway": "stop"}]]), Vector2.ZERO, false)
	var bk := -1
	var bn := 0
	for ci: int in both:
		bn += (both[ci] as Array).size()
		bk = int(both[ci][0][1]) % 4
	_ok(bn == 1 and bk == StreetLook.MARK_BOTH, "a stop sign at a crossing is one mark: the crossing with its stop line", "%d %d" % [bn, bk])
	# The ribbon carries them, and only near them.
	var plain := StreetRibbon.build(_net(_roads()))
	var marked := StreetRibbon.build(_net(_roads()), StreetLook.marks_for(_net(_roads()), nodes, Vector2.ZERO, false))
	var with_plain := 0
	var with_marks := 0
	var far := 0
	for k: Variant in plain.blocks:
		for c: Color in (plain.blocks[k][Mesh.ARRAY_COLOR] as PackedColorArray):
			if roundi(c.a * 255.0) % 4 != 0:
				with_plain += 1
	for k: Variant in marked.blocks:
		var cols: PackedColorArray = marked.blocks[k][Mesh.ARRAY_COLOR]
		var uv: PackedVector2Array = marked.blocks[k][Mesh.ARRAY_TEX_UV]
		var uv2: PackedVector2Array = marked.blocks[k][Mesh.ARRAY_TEX_UV2]
		for i in cols.size():
			if roundi(cols[i].a * 255.0) % 4 != 0:
				with_marks += 1
				if absf(uv[i].x - uv2[i].y) > 320.0:
					far += 1
	_ok(with_plain == 0 and with_marks > 0 and far == 0, "the mesh is marked only where a node is", "%d %d %d" % [with_plain, with_marks, far])
	_ok(str(plain.quads) == str(marked.quads), "marks cut the drawn strip, never the graded ground")


func _test_vertex_data() -> void:
	var roads: Array = [_line(Vector2(-200, 0), Vector2(200, 0), {"highway": "secondary", "sidewalk": "left"})]
	var net := _net(roads)
	var rib := StreetRibbon.build(net)
	var c: Dictionary = net.chains[0]
	var w := float(c["w"])
	var sizes := true
	var worst := 0.0
	var parts := {}
	var walk_side := 0.0
	var flat := true
	for k: Variant in rib.blocks:
		var arr: Array = rib.blocks[k]
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		var uv2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2]
		var col: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		if uv.size() != v.size() or uv2.size() != v.size() or col.size() != v.size() or v.size() % 3 != 0:
			sizes = false
			continue
		for i in v.size():
			var u := StreetLook.unpack_flags(col[i])
			parts[u["part"]] = true
			var p := StreetNet.point_at(c, uv[i].x) + StreetNet.normal_at(c, minf(uv[i].x, float(c["L"]) - 0.01)) * uv[i].y
			worst = maxf(worst, p.distance_to(Vector2(v[i].x, v[i].z)))
			if absf(uv2[i].x - w) > 1e-4:
				sizes = false
			if u["part"] == StreetLook.PART_WALK and absf(uv[i].y) > w + 0.5:
				walk_side += signf(uv[i].y)
			if i % 3 == 0 and (col[i] != col[i + 1] or col[i] != col[i + 2] or uv2[i] != uv2[i + 1]):
				flat = false
	_ok(sizes and not rib.blocks.is_empty(), "every corner has its place along and across, its width and its flags")
	_ok(worst < 0.02, "metres along and across give the corner's place on the map back", str(worst))
	_ok(flat, "flags and the mark's place are the same on a triangle's three corners")
	_ok(parts.has(StreetLook.PART_ROAD) and parts.has(StreetLook.PART_WALK) and parts.has(StreetLook.PART_SOFT),
		"the road, the sidewalk and the soft edge are told apart", str(parts.keys()))
	# + across is the left of the way the points run: east-going, that is north (-z).
	var left_is_north := StreetNet.normal_at(c, 10.0).y < 0.0 if StreetNet.point_at(c, 20.0).x > StreetNet.point_at(c, 0.0).x \
		else StreetNet.normal_at(c, 10.0).y > 0.0
	var fwd := StreetLook.runs_with_way(net, c)
	_ok(left_is_north and walk_side != 0.0 and (walk_side > 0.0) == fwd, "a sidewalk mapped on the left is drawn on the way's left",
		"%s %s" % [walk_side, fwd])
	var look := StreetRibbon.chain_look(net, c)
	_ok(look["surface"] == StreetLook.SURF_ASPHALT and look["oneway"] == 0 and look["lanes"] == 2
		and int(look["paint"]) % 4 == StreetLook.CENTRE_BROKEN, "a chain's look is read from its tags")
	var one := _net([_line(Vector2(-200, 0), Vector2(200, 0), {"highway": "primary", "oneway": "yes"}),
		_line(Vector2(200, 40), Vector2(-200, 40), {"highway": "primary", "oneway": "-1"})])
	var dirs: Array = []
	for ch: Dictionary in one.chains:
		var ow := StreetLook.oneway_of(one, ch)
		var east := StreetNet.point_at(ch, float(ch["L"])).x > StreetNet.point_at(ch, 0.0).x
		# Traffic runs with the points when ow is 1.
		dirs.append((ow == 1) == east if ow != 0 else null)
	_ok(dirs.size() == 2 and dirs[0] == true and dirs[1] == true, "a one-way street knows which way it runs", str(dirs))


var _rain := {}


func _rain_at(h: float) -> float:
	return float(_rain.get(int(floorf(h)), 0.0))


func _test_wetness() -> void:
	var fn := Callable(self, "_rain_at")
	_rain = {}
	_ok(StreetLook.wetness(fn, 17000000.3) == Vector2.ZERO, "with no rain the road is dry")
	_rain = {1000: 4.0, 1001: 6.0}
	var a := StreetLook.wetness(fn, 1001.5)
	var later := StreetLook.wetness(fn, 1008.0)
	var back := StreetLook.wetness(fn, 1001.5)
	_ok(a == back, "the same hour gives the same road, whatever was asked before")
	_ok(a.x > 0.95 and later.x < a.x and later.x > 0.0 and StreetLook.wetness(fn, 1030.0) == Vector2.ZERO
		and StreetLook.wetness(fn, 999.5) == Vector2.ZERO, "it is wet in the rain, dries after it, and was dry before it",
		"%s %s" % [a, later])
	var prev := 2.0
	var mono := true
	var step := 0.0
	var last := StreetLook.wetness(fn, 1002.0).x
	for i in range(1, 120):
		var v := StreetLook.wetness(fn, 1002.0 + float(i) * 0.05).x
		if v > prev + 1e-6:
			mono = false
		step = maxf(step, absf(v - last))
		prev = v
		last = v
	_ok(mono and step < 0.05, "it dries smoothly, with no jump at the hour", str(step))
	_rain = {1000: 0.3}
	var light := StreetLook.wetness(fn, 1001.0)
	_rain = {1000: 12.0, 1001: 12.0}
	var heavy := StreetLook.wetness(fn, 1002.0)
	_ok(light.x > 0.1 and light.y == 0.0 and heavy.y > 0.5, "light rain wets the road, heavy rain leaves puddles", "%s %s" % [light, heavy])
	_ok(StreetLook.wetness(Callable(), 5.0) == Vector2.ZERO and StreetLook.wetness(fn, NAN) == Vector2.ZERO, "junk gives a dry road")
	_ok(StreetLook.dust_for(80.0) == 1.0 and StreetLook.dust_for(1200.0) == 0.0 and StreetLook.dust_for(500.0) > 0.2
		and StreetLook.dust_for(500.0) < 0.9 and StreetLook.dust_for(NAN) == 0.3, "a dry place has dusty road edges, a wet one clean ones")


func _test_covers() -> void:
	_ok(GroundCoverLayer.KINDS[StreetCovers.KIND_GRAVEL] == "gravel" and GroundCoverLayer.KINDS[StreetCovers.KIND_DIRT] == "dirt",
		"shoulders are the ground covers gravel and dirt")
	_ok(is_equal_approx(StreetCovers.CHUNK_M, SwardMesh.CHUNK_M) and is_equal_approx(StreetCovers.APRON_M, float(SwardMesh.APRON_PX) * SwardMesh.TEXEL_M),
		"they are sorted by the grass runtime's own chunks")
	var net := _net([_line(Vector2(-200, 0), Vector2(200, 0), {"highway": "secondary"}),
		_line(Vector2(-200, 150), Vector2(200, 150), {"highway": "track"}),
		_line(Vector2(-200, -150), Vector2(200, -150), {"highway": "residential", "sidewalk": "both"})])
	var cv := StreetCovers.build(net)
	var kinds := {}
	var width := {}
	var misplaced := 0
	var longest := 0.0
	var kerbed := 0
	for key: Vector2i in cv:
		for it: Dictionary in cv[key]:
			var poly: PackedVector2Array = it["poly"]
			var r := Rect2(poly[0], Vector2.ZERO)
			for p in poly:
				r = r.expand(p)
			kinds[it["kind"]] = true
			width[it["kind"]] = r.size.y
			longest = maxf(longest, r.size.x)
			if not r.grow(StreetCovers.APRON_M + 0.01).intersects(Rect2(Vector2(key) * StreetCovers.CHUNK_M, Vector2(StreetCovers.CHUNK_M, StreetCovers.CHUNK_M))):
				misplaced += 1
			if absf(r.get_center().y + 150.0) < 20.0:
				kerbed += 1
	var w2 := 2.0 * (StreetRules.half_width({}, "secondary") + StreetCovers.SHOULDER_M)
	_ok(kinds.has(StreetCovers.KIND_GRAVEL) and not kinds.has(StreetCovers.KIND_DIRT) and kinds.size() == 1 and kerbed == 0,
		"a paved road with no kerb gets a gravel bed; a track and a kerbed street get nothing", str(kinds.keys()))
	_ok(absf(float(width.get(StreetCovers.KIND_GRAVEL, 0.0)) - w2) < 0.05, "the bed is as wide as the paved part, so the street hides it",
		"%s vs %s" % [width.get(StreetCovers.KIND_GRAVEL, 0.0), w2])
	_ok(misplaced == 0 and longest <= StreetCovers.PIECE_M + StreetCovers.STEP_M + 0.5 and StreetCovers.count(cv) > 10,
		"in short pieces, each under the chunks it touches", "%d %s" % [misplaced, longest])
	_ok(StreetCovers.build(null).is_empty(), "no streets, no shoulders")
	var sr := _read("res://vegetation/sward/sward_runtime.gd")
	var under := sr.find("for cv: Dictionary in _under.get(key, [])")
	var own := sr.find("for cv in _covers:\n\t\tif (cv[\"aabb\"] as Rect2).intersects(rect):\n\t\t\tM.fill_polygon")
	_ok(under > 0 and own > under, "the grass runtime lays them under the player's own covers")


func _test_tint() -> void:
	var net := _net([_line(Vector2(-200, 0), Vector2(200, 0), {"highway": "secondary"}),
		_line(Vector2(-200, 100), Vector2(200, 100), {"highway": "track"})])
	var rib := StreetRibbon.build(net)
	var img := Image.create(128, 128, false, Image.FORMAT_RGB8)
	img.fill(Color(0.1, 0.6, 0.1))
	for x in 128:
		for dz in range(-1, 2):
			img.set_pixel(x, 64 + dz, Color(0.5, 0.5, 0.5))      # the paved road: z = 0
			img.set_pixel(x, 64 + 26 + dz, Color(0.7, 0.6, 0.4)) # the track: z = 100 of a 500 m square
	var sm := StreetLook.tint_samples(rib.quads)
	var t := StreetLook.photo_tint(sm, img, Vector2.ZERO, 250.0)
	var p: Color = t["paved"]
	var d: Color = t["dirt"]
	_ok(sm.size() > 40 and p.a == 1.0 and absf(p.r - StreetLook.TINT_LUM_MIN) < 0.01 and absf(p.r - p.b) < 0.005, "the paved roads' brightness is read off the photo and held in a sane range", str(p))
	_ok(d.a == 1.0 and d.r > d.b * 2.0, "and the dirt roads' own", str(d))
	var none := StreetLook.photo_tint(sm, null, Vector2.ZERO, 250.0)
	var off := StreetLook.photo_tint(sm, img, Vector2(5000, 5000), 250.0)
	_ok((none["paved"] as Color).a == 0.0 and (off["paved"] as Color).a == 0.0, "no photo, or streets outside it: the colour is not known")


func _test_shader_text() -> void:
	var sh := _bare(P_SHADER)
	var marks := _bare(P_MARKS)
	var look := _bare(P_LOOK)
	_ok(sh.count("shader_type spatial;") == 1 and not sh.contains("instance uniform") and not marks.contains("uniform") and not look.contains("uniform"),
		"one shader, no per-street uniforms, and the two includes are pure")
	var no_sin := true
	for s: String in [sh, marks, look]:
		if s.contains("sin(") or s.contains("sin (") or s.contains("TIME"):
			no_sin = false
	_ok(no_sin, "no sine hash and no TIME anywhere in it")
	var frag := sh.substr(sh.find("void fragment()"))
	_ok(not frag.contains("return"), "the fragment stage never returns early")
	var first_if := frag.find("if (")
	var last_fw := maxi(frag.rfind("fwidth("), maxi(frag.rfind("dFdx("), frag.rfind("dFdy(")))
	_ok(last_fw > 0 and last_fw < first_if and not marks.contains("fwidth") and not look.contains("fwidth")
		and not marks.contains("dFdx") and not look.contains("dFdx"), "every derivative is taken before the first branch")
	_ok(sh.contains("uniform float street_plain") and sh.contains("bool st_full = street_plain <= 0.5;")
		and sh.contains("stl_plain( st_part, st_surf )"), "a switch draws the plain phase 3a ribbon")
	# At zero the looks leave the dry street alone.
	_ok(look.contains("float stl_p = 0.0;\n\tif ( stl_wetness > 0.0 || stl_pool > 0.0 ) {") and look.contains("return stl_p;")
		and sh.contains("if (wxl_sa > 0.001 || wxl_sd > 0.001) {\n\t\tif ( st_full ) {") and sh.contains("st_emit += st_sky * ( 0.3 * st_f * st_pool * water_sky_zenith.a );")
		and sh.contains("st_col = mix( st_col, st_burnt, 0.4 * step( 0.0005, st_fire_a ) );"),
		"with no rain, snow or fire those steps change nothing")
	_ok(sh.contains("uniform vec2 street_wet = vec2( 0.0 );") and sh.contains("uniform float snow_amount : hint_range( 0.0, 1.0 ) = 0.0;")
		and sh.contains("uniform float snow_depth_m : hint_range( 0.0, 3.0 ) = 0.0;"), "and they start at nothing")
	_ok(sh.contains("rg_apply( st_col, st_rough, v_world_pos, CAMERA_POSITION_WORLD, st_px );"), "ruins are the ground's own, at the same places")
	_ok(sh.contains("st_kind == GCV_ASPHALT || st_kind == GCV_CONCRETE || st_kind == GCV_PAVERS")
		and GroundCoverLayer.KINDS[2] == "asphalt" and GroundCoverLayer.KINDS[3] == "concrete" and GroundCoverLayer.KINDS[4] == "pavers",
		"a painted asphalt, concrete or paver cover wins over the street")
	_ok(sh.contains("st_part == STL_PART_ROAD && ( v_flags.g != 0 || v_flags.a % 4 != 0 )"), "paint is asked for only where a flag says so")
	_ok(look.contains("return mix( STL_PLOUGH_KEEP * ( 1.0 - 0.85 * stl_low ), 1.0, stl_bank );"), "the driven part keeps the ploughed share of its snow")


func _includes(path: String, into: Dictionary) -> void:
	var re := RegEx.create_from_string("#include\\s+\"([^\"]+)\"")
	for m in re.search_all(_read(path)):
		var p := m.get_string(1)
		if not into.has(p):
			into[p] = true
			_includes(p, into)


func _test_clashes() -> void:
	var re_v := RegEx.create_from_string("\\b(?:float|int|bool|vec2|vec3|vec4|ivec2|ivec4|mat3|mat4|void|sampler2D)\\s+(\\w+)")
	var bad: Array = []
	var count := 0
	for pair: Array in [[P_MARKS, "stm_", "STM_"], [P_LOOK, "stl_", "STL_"]]:
		for m in re_v.search_all(_bare(pair[0])):
			count += 1
			var nm := m.get_string(1)
			if not (nm.begins_with(pair[1]) or nm.begins_with(pair[2])):
				bad.append(nm)
	_ok(bad.is_empty() and count > 80, "every name in the two includes carries its prefix", "%s of %d" % [bad, count])
	# The shader's own uniforms and varyings against every name any included file declares.
	var sh := _bare(P_SHADER)
	var mine := {}
	var re_u := RegEx.create_from_string("(?m)^\\s*(?:global\\s+)?(?:uniform|varying)\\s+(?:flat\\s+)?\\w+\\s+(\\w+)")
	for m in re_u.search_all(sh):
		mine[m.get_string(1)] = true
	var inc := {}
	_includes(P_SHADER, inc)
	var clash: Array = []
	var seen := 0
	for path: String in inc:
		var src := _bare(path)
		var theirs := {}
		for m in re_u.search_all(src):
			theirs[m.get_string(1)] = true
		for m in re_v.search_all(src):
			seen += 1
			var nm := m.get_string(1)
			if mine.has(nm) and not theirs.has(nm):
				clash.append("%s:%s" % [path.get_file(), nm])
		# A uniform declared twice (here and in an include) does not compile either.
		for nm: String in theirs:
			if mine.has(nm):
				clash.append("%s declares %s too" % [path.get_file(), nm])
	_ok(inc.size() >= 9 and mine.size() >= 14 and seen > 300 and clash.is_empty(),
		"no included file uses one of the shader's uniform names for something else", "%d files, %d names: %s" % [inc.size(), seen, clash])
	# A local of the shader named like something an include declares would hide it.
	var frag := sh.substr(sh.find("void vertex()"))
	var locals := {}
	for m in re_v.search_all(frag):
		locals[m.get_string(1)] = true
	var hid: Array = []
	for path: String in inc:
		var src := _bare(path)
		for m in re_u.search_all(src):
			if locals.has(m.get_string(1)):
				hid.append(m.get_string(1))
		for m in RegEx.create_from_string("(?m)^(?:float|int|bool|vec2|vec3|vec4|void)\\s+(\\w+)\\s*\\(").search_all(src):
			if locals.has(m.get_string(1)):
				hid.append(m.get_string(1))
	_ok(hid.is_empty() and locals.size() > 30, "and no local of the shader hides an include's uniform or function", str(hid))
	var twice: Array = []
	for path: String in inc:
		if sh.count("#include \"%s\"" % path) > 1:
			twice.append(path)
	_ok(twice.is_empty(), "nothing is included twice", str(twice))


func _test_cache_and_wiring() -> void:
	_ok(CityStreets.CACHE_VERSION >= 2, "the saved copy's version moved with the mesh")
	var a := CityStreets.look_sig({"nodes": _nodes([[Vector2(1, 2), {"highway": "stop"}]]), "offset": Vector2.ZERO, "left": false})
	var b := CityStreets.look_sig({"nodes": _nodes([[Vector2(1, 2), {"highway": "stop"}]]), "offset": Vector2.ZERO, "left": true})
	var c := CityStreets.look_sig({"nodes": _nodes([[Vector2(1, 3), {"highway": "stop"}]]), "offset": Vector2.ZERO, "left": false})
	var a2 := CityStreets.look_sig({"nodes": _nodes([[Vector2(1, 2), {"highway": "stop"}]]), "offset": Vector2.ZERO, "left": false})
	_ok(a == a2 and a != b and a != c, "the saved copy is named by the mapped nodes and the side of the road")
	var cs := _read("res://core/city/city_streets.gd")
	_ok(cs.contains("_look_timer.timeout.connect(func() -> void: _timed(\"look\", _look_step))") and cs.contains("_timed(\"covers\", _hand_covers)"),
		"the look's main-thread steps are timed like the rest (row 5)")
	var drv := _read("res://core/city/street_look_driver.gd")
	_ok(not drv.contains("WeatherService.") and not drv.contains("ServiceLocator") and drv.contains("StreetLook.wetness(_rain_at, now_h)")
		and drv.contains("if _sent.has(key) and typeof(_sent[key]) == typeof(v) and _sent[key] == v:\n\t\treturn"),
		"the driver names no autoload, reads the rain by the clock and sends a value only when it moved")
	# Streets are look only: the simulation never reads them.
	var readers: Array = []
	for dir: String in ["res://power_system", "res://core/population", "res://core/sim", "res://core/simkit", "res://core/power",
			"res://core/water", "res://core/experiment"]:
		_scan(dir, readers)
	_ok(readers.is_empty(), "nothing in energy, flow or people code reads the streets' look", str(readers))


func _scan(dir: String, out: Array) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f in d.get_files():
		if f.ends_with(".gd"):
			var t := _read(dir + "/" + f)
			if t.contains("StreetLook") or t.contains("StreetCovers") or t.contains("street_look") or t.contains("StreetRibbon"):
				out.append(f)
	for sub in d.get_directories():
		_scan(dir + "/" + sub, out)


func _plate_surfaces(roads: Array) -> Dictionary:
	var rib := StreetRibbon.build(_net(roads))
	var out := {}
	for k: Variant in rib.blocks:
		var col: PackedColorArray = (rib.blocks[k] as Array)[Mesh.ARRAY_COLOR]
		for i in range(0, col.size(), 3):
			var u := StreetLook.unpack_flags(col[i])
			if int(u["part"]) == StreetLook.PART_PLATE:
				out[int(u["surface"])] = int(out.get(int(u["surface"]), 0)) + 1
	return out


## Bug 1: a junction's plate is made of what its arms are made of.
func _test_plates() -> void:
	var d := StreetLook.SURF_DIRT
	var a := StreetLook.SURF_ASPHALT
	_ok(StreetLook.plate_surface([[d, 2.0], [d, 2.0], [d, 2.0]]) == d and StreetLook.plate_surface([]) == a
		and StreetLook.plate_surface([[StreetLook.SURF_SETT, 3.0], [StreetLook.SURF_SETT, 3.0], [a, 2.5]]) == StreetLook.SURF_SETT,
		"a plate between dirt roads is dirt, between sett streets sett")
	_ok(StreetLook.plate_surface([[a, 3.5], [a, 3.5], [d, 2.0]]) == a and StreetLook.plate_surface([[a, 3.0], [d, 3.0]]) == a
		and StreetLook.plate_surface([[d, 2.0], [d, 2.0], [d, 2.0], [a, 3.5]]) == d,
		"where surfaces meet the wider share wins, and asphalt on a tie")
	var tracks := _plate_surfaces([_line(Vector2(-160, 0), Vector2(160, 0), {"highway": "track"}),
		_line(Vector2(0, -160), Vector2(0, 160), {"highway": "track"})])
	_ok(tracks.size() == 1 and tracks.has(d), "the ribbon draws a crossing of two tracks as dirt", str(tracks))
	var sett := _plate_surfaces([_line(Vector2(-160, 0), Vector2(160, 0), {"highway": "residential", "surface": "sett"}),
		_line(Vector2(0, -160), Vector2(0, 160), {"highway": "residential", "surface": "sett"})])
	_ok(sett.size() == 1 and sett.has(StreetLook.SURF_SETT), "and a crossing of two sett streets as sett", str(sett))
	var mixed := _plate_surfaces([_line(Vector2(-160, 0), Vector2(160, 0), {"highway": "secondary"}),
		_line(Vector2(0, 0), Vector2(0, 160), {"highway": "track"})])
	_ok(mixed.size() == 1 and mixed.has(a), "a track meeting a paved road gets the road's asphalt", str(mixed))


## Bug 3: two or more lanes each way with nothing between them is a solid double line.
func _test_wide_centre() -> void:
	_ok(_paint("secondary", {"lanes": "4"}) % 4 == StreetLook.CENTRE_DOUBLE and _paint("tertiary", {"lanes": "4"}, 0, 7.0) % 4 == StreetLook.CENTRE_DOUBLE
		and _paint("primary", {"lanes": "6"}) % 4 == StreetLook.CENTRE_DOUBLE, "a four-lane two-way road has a solid double centre line")
	_ok(_paint("secondary", {"lanes": "2"}) % 4 == StreetLook.CENTRE_BROKEN and _paint("secondary", {"lanes": "3"}) % 4 == StreetLook.CENTRE_BROKEN
		and _paint("secondary", {"lanes": "4"}, 1) % 4 == StreetLook.CENTRE_NONE and _paint("residential", {"lanes": "4"}) == 0,
		"a two-lane road keeps its broken line, a one-way or bare street gets none")
	_ok((_paint("secondary", {"lanes": "4"}) & StreetLook.PAINT_LANES) != 0, "and its lanes are still divided by broken lines")


## The lengths of the painted runs of a line sampled along the street, and how much paint lies in [lo, hi].
func _runs(flags: Dictionary, lat: float, w: float, mark_s: float, centre: bool, lo: float, hi: float) -> Dictionary:
	var runs: Array = []
	var run := 0.0
	var inside := 0.0
	var s := mark_s - 60.0
	var whole := false   # a dash already under way at the first sample is not measured
	while s < mark_s + 60.0:
		var p := StreetLook.paint_at(s, lat, w, flags, mark_s)
		var v := p.y if centre else p.x
		if v > 0.5:
			run += 0.05
			if s > lo and s < hi:
				inside += 0.05
		else:
			if run > 0.0 and whole:
				runs.append(run)
			run = 0.0
			whole = true
		s += 0.05
	return {"runs": runs, "inside": inside}


## Bug 4: broken lines keep out of the crossing and stop-line zone, as whole dashes.
func _test_dash_zones() -> void:
	var w := 7.0
	var edge_at := w - StreetLook.EDGE_INSET
	var lane_lat := -edge_at + 2.0 * edge_at / 4.0   # the line between lanes 1 and 2 of 4
	var worst_stub := 99.0
	var in_zone := 0.0
	var painted := 0
	# Every place a crossing can fall against the dashes.
	for i in 25:
		var ms := 100.0 + float(i) * 0.5
		var fl := {"part": 0, "centre": 2, "edge": true, "lane_lines": true, "lanes": 4, "oneway": 0, "mark": StreetLook.MARK_ZEBRA, "halves": 0}
		var z := StreetLook.clear_zone(StreetLook.MARK_ZEBRA, 0, false, 0, ms)
		var r := _runs(fl, lane_lat, w, ms, false, float(z[0]), float(z[1]))
		in_zone += float(r["inside"])
		for len_m: float in r["runs"]:
			worst_stub = minf(worst_stub, len_m)
			painted += 1
	_ok(in_zone < 0.01 and painted > 100, "no lane dash lies within half a metre of a crossing", "%.2f m of paint in the zones" % in_zone)
	_ok(worst_stub > StreetLook.DASH_ON - 0.15, "and none is cut short beside it: whole dashes or none", "shortest %.2f m" % worst_stub)
	var zb := StreetLook.clear_zone(StreetLook.MARK_ZEBRA, 0, false, 0, 50.0)
	var zs := StreetLook.clear_zone(StreetLook.MARK_STOP, 3, false, 0, 50.0)
	var zboth := StreetLook.clear_zone(StreetLook.MARK_BOTH, 3, false, 0, 50.0)
	_ok(is_equal_approx(float(zb[1]) - float(zb[0]), StreetLook.ZEBRA_LEN + 2.0 * StreetLook.MARK_CLEAR)
		and is_equal_approx(float(zs[1]) - float(zs[0]), StreetLook.STOP_W + 2.0 * StreetLook.MARK_CLEAR)
		and is_equal_approx(float(zboth[1]) - float(zboth[0]), 2.0 * StreetLook.STOP_BACK + StreetLook.STOP_W + 2.0 * StreetLook.MARK_CLEAR)
		and StreetLook.clear_zone(StreetLook.MARK_NONE, 0, false, 0, 50.0).is_empty(), "the clear zone covers the mark and half a metre each way")
	# A stop line for one half: the junction lies the way that half drives, and stays clear for 6 m.
	var z1 := StreetLook.clear_zone(StreetLook.MARK_STOP, 1, false, 0, 50.0)
	var z2 := StreetLook.clear_zone(StreetLook.MARK_STOP, 2, false, 0, 50.0)
	var d1 := StreetLook.travel_dir(-1.0, 0, false)
	_ok(((d1 > 0 and is_equal_approx(float(z1[1]), 50.0 + StreetLook.STOP_AHEAD)) or (d1 < 0 and is_equal_approx(float(z1[0]), 50.0 - StreetLook.STOP_AHEAD)))
		and not is_equal_approx(float(z1[0]) + float(z1[1]), float(z2[0]) + float(z2[1])), "a stop line keeps the centre line clear on to the junction", "%s %s" % [z1, z2])
	var brk := {"part": 0, "centre": 1, "lanes": 2, "oneway": 0, "mark": StreetLook.MARK_STOP, "halves": 1}
	var rb := _runs(brk, 0.0, 3.5, 50.0, true, float(z1[0]), float(z1[1]))
	var plain := _runs({"part": 0, "centre": 1, "lanes": 2, "oneway": 0}, 0.0, 3.5, 50.0, true, float(z1[0]), float(z1[1]))
	_ok(float(rb["inside"]) < 0.01 and (rb["runs"] as Array).size() < (plain["runs"] as Array).size()
		and (rb["runs"] as Array).size() >= (plain["runs"] as Array).size() - 2, "the broken centre line stops for it and starts again", "%d of %d dashes" % [(rb["runs"] as Array).size(), (plain["runs"] as Array).size()])
	_ok(StreetLook.dash_clear(13.0, StreetLook.MARK_NONE, 0, false, 0, 13.0) == 1.0, "with no mark every dash is painted")


## Bug 2: sealed cracks run along and across, branch, and never close into a small ring.
func _test_cracks() -> void:
	var w := 3.5
	var cell := 0.04
	var soft := 0.09          # lines three cells thick: none leaks, so a ring would be found
	var nx := int(60.0 / cell)
	var ny := int(2.0 * w / cell)
	var small_rings := 0
	var crack_cells := 0
	var along := 0
	var across := 0
	var total := 0
	for stretch in 4:
		var a0 := 37.0 + 400.0 * float(stretch)
		var grid := PackedByteArray()
		grid.resize(nx * ny)
		for y in ny:
			var b := -w + (float(y) + 0.5) * cell
			for x in nx:
				if StreetLook.crack_at(a0 + (float(x) + 0.5) * cell, b, w, soft) > 0.3:
					grid[y * nx + x] = 1
					crack_cells += 1
		total += nx * ny
		# Runs of crack along one row (a crack along the street) and down one column (one across it).
		for y in range(0, ny, 8):
			var run := 0
			for x in nx:
				run = run + 1 if grid[y * nx + x] == 1 else 0
				if run == 40:
					along += 1
		for x in range(0, nx, 8):
			var run2 := 0
			for y in ny:
				run2 = run2 + 1 if grid[y * nx + x] == 1 else 0
				if run2 == 40:
					across += 1
		# Flood the uncracked surface: a piece that does not reach the picture's edge is ringed by cracks.
		for start in nx * ny:
			if grid[start] != 0:
				continue
			var stack := PackedInt32Array([start])
			grid[start] = 2
			var count := 0
			var open := false
			while not stack.is_empty():
				var c := stack[stack.size() - 1]
				stack.remove_at(stack.size() - 1)
				count += 1
				var cx := c % nx
				var cy := c / nx
				if cx == 0 or cy == 0 or cx == nx - 1 or cy == ny - 1:
					open = true
				for o: int in [-1, 1, -nx, nx]:
					var q := c + o
					if q < 0 or q >= nx * ny or (o == -1 and cx == 0) or (o == 1 and cx == nx - 1):
						continue
					if grid[q] == 0:
						grid[q] = 2
						stack.append(q)
			if not open and float(count) * cell * cell < 0.5:
				small_rings += 1
	var share := float(crack_cells) / float(maxi(total, 1))
	_ok(share > 0.002 and share < 0.08, "old asphalt has cracks, and they are thin lines", "%.2f %% of the surface" % (share * 100.0))
	_ok(small_rings == 0, "no crack closes into a ring, a loop or a blob", "%d small pieces ringed by cracks" % small_rings)
	_ok(along > 0 and across > 0, "they run along the street and across it", "%d along, %d across" % [along, across])
	# The long crack is a function of the distance along: one place across, and it jags (never rounds).
	var same := true
	var turns := 0
	var last_d := 0.0
	for i in 400:
		var s := 500.0 + float(i) * 0.1
		if StreetLook.crack_lat(s, w) != StreetLook.crack_lat(s, w) or absf(StreetLook.crack_lat(s, w)) > 0.5 * w:
			same = false
		var dd := StreetLook.crack_lat(s + 0.1, w) - StreetLook.crack_lat(s, w)
		if i > 0 and signf(dd) != signf(last_d) and absf(dd - last_d) > 0.01:
			turns += 1
		last_d = dd
	_ok(same and turns > 20, "the long crack keeps to the road's middle half and jags as it goes", "%d turns in 40 m" % turns)
	var l := _read(P_LOOK)
	_ok(is_equal_approx(_const(l, "STL_CRACK_HW"), StreetLook.CRACK_HW) and is_equal_approx(_const(l, "STL_CRACK_RUN_M"), StreetLook.CRACK_RUN_M)
		and is_equal_approx(_const(l, "STL_CRACK_KNOT_M"), StreetLook.CRACK_KNOT_M) and is_equal_approx(_const(l, "STL_CRACK_JAG_M"), StreetLook.CRACK_JAG_M)
		and is_equal_approx(_const(l, "STL_CRACK_CROSS_M"), StreetLook.CRACK_CROSS_M), "the crack rule's numbers are the same in the shader")
	var bare := _bare(P_LOOK)
	_ok(not bare.contains("abs( stl_n - 0.75 )") and bare.contains("float stl_cracks( float stl_a, float stl_b, float stl_w, float stl_soft )")
		and bare.contains("stl_jag( stl_a / STL_CRACK_KNOT_M, 7.0 )") and bare.contains("( stl_k + 0.05 + 0.25 * fract( stl_r * 7.31 ) ) * STL_CRACK_CROSS_M")
		and bare.contains("( stl_c + 0.7 + 0.25 * fract( stl_q * 9.7 ) ) * STL_CRACK_CROSS_M"),
		"the shader draws cracks as graphs of a jagged function, not as a noise contour")
	# The GDScript hash is the shader's (same arithmetic), in 0..1 and well spread.
	var lo := 1.0
	var hi := 0.0
	var mean := 0.0
	for i in 500:
		var h := StreetLook.hash2(float(i), 41.0)
		lo = minf(lo, h)
		hi = maxf(hi, h)
		mean += h / 500.0
	_ok(lo >= 0.0 and hi < 1.0 and hi - lo > 0.9 and absf(mean - 0.5) < 0.06, "the mirror's hash is spread over 0..1", "%.3f..%.3f mean %.3f" % [lo, hi, mean])


func _test_round_one_text() -> void:
	var m := _read(P_MARKS)
	var mb := _bare(P_MARKS)
	_ok(is_equal_approx(_const(m, "STM_MARK_CLEAR"), StreetLook.MARK_CLEAR) and is_equal_approx(_const(m, "STM_STOP_AHEAD"), StreetLook.STOP_AHEAD)
		and mb.count("stm_dash( stm_s, stm_fs ) * stm_clear") == 2 and mb.contains("stm_clear = stm_dash_clear( stm_s, stm_lo, stm_hi );"),
		"the shader keeps both kinds of broken line out of the mark's zone by the same rule")
	var sh := _bare(P_SHADER)
	_ok(sh.contains("if ( street_hard_covers > 0.5 && ground_cover_rect.w > 0.5") and sh.contains("float st_deep = 1.0 + 2.0 * smoothstep( 0.5, 0.95, st_share );")
		and sh.contains("float sf_hemi = 0.75 + 0.25 * clamp( v_world_normal.y, 0.0, 1.0 );"),
		"covers are read only while one is painted, a snow bank hides the paint, shade is filled as the ground's is")
	var c := StreetLook.paved_tint(Color(0.16, 0.20, 0.14, 1.0))
	var lum := 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
	_ok(absf(c.g - c.r) < 0.012 and absf(c.g - c.b) < 0.02 and lum >= StreetLook.TINT_LUM_MIN - 0.001 and lum <= StreetLook.TINT_LUM_MAX + 0.001
		and StreetLook.paved_tint(Color(0.9, 0.9, 0.9, 1.0)).r <= StreetLook.TINT_LUM_MAX + 0.001, "a greenish photo gives grey asphalt, never green and never black", str(c))
	var img := Image.create(1024, 1024, false, Image.FORMAT_RGB8)
	img.fill(Color(0.6, 0.5, 0.3))
	var g := StreetLook.ground_picture(img)
	_ok(g != null and g.get_width() == StreetLook.GROUND_PX and g.get_pixel(100, 100).is_equal_approx(Color(0.6, 0.5, 0.3)) or
		(g != null and absf(g.get_pixel(100, 100).r - 0.6) < 0.01), "the ground's colour beside dirt roads is a small smoothed copy of the photo")


## Round two: the noise texture, puddles here and there, paint's early way out, the sliced sink copy.
func _test_round_two() -> void:
	var sh := _read(P_SHADER)
	var l := _read(P_LOOK)
	var m := _read(P_MARKS)
	_ok(is_equal_approx(_const(sh, "ST_TILE_MID"), StreetLook.TILE_MID) and is_equal_approx(_const(sh, "ST_TILE_FINE"), StreetLook.TILE_FINE)
		and is_equal_approx(_const(sh, "ST_TILE_FAR"), StreetLook.TILE_FAR) and _bare(P_SHADER).count("texture( street_noise_tex,") == 3
		and not _bare(P_LOOK).contains("stl_noise") and not _bare(P_LOOK).contains("texture"),
		"the surface's noises are three reads of one texture")
	var img := StreetLook.noise_image()
	var n := StreetLook.NOISE_PX
	var mean := [0.0, 0.0, 0.0, 0.0]
	var seam := 0.0
	var inner := 0.0
	var pools := 0
	var at := _const(l, "STL_POOL_AT") - _const(l, "STL_POOL_GAIN") * 0.7
	for y in range(0, n, 2):
		for x in range(0, n, 2):
			var c := img.get_pixel(x, y)
			mean[0] += c.r
			mean[1] += c.g
			mean[2] += c.b
			mean[3] += c.a
			if 0.7 * c.b + 0.3 * c.r > at:
				pools += 1
		seam += absf(img.get_pixel(0, y).r - img.get_pixel(n - 1, y).r) + absf(img.get_pixel(y, 0).b - img.get_pixel(y, n - 1).b)
		inner += absf(img.get_pixel(0, y).r - img.get_pixel(n / 2, y).r) + absf(img.get_pixel(y, 0).b - img.get_pixel(y, n / 2).b)
	var cnt := float(n * n / 4)
	var ok_mean := true
	for i in 4:
		if absf(float(mean[i]) / cnt - 0.5) > 0.12:
			ok_mean = false
	_ok(img.get_width() == n and img.has_mipmaps() and img.get_format() == Image.FORMAT_RGBA8 and ok_mean,
		"the noise texture is small, has mipmaps, and each channel's mean is a half", str([mean[0] / cnt, mean[1] / cnt, mean[2] / cnt, mean[3] / cnt]))
	_ok(seam < inner * 0.35, "and it tiles: its edges meet", "%.2f across the seam, %.2f across the middle" % [seam, inner])
	var share := float(pools) / cnt
	_ok(share > 0.005 and share < 0.15, "after heavy rain puddles stand on a small share of the road, not all along it", "%.1f %%" % (share * 100.0))
	# Paint: nothing further than NEAR_M from a line, so those pixels can stop at once.
	var w := 7.0
	var fl := {"part": 0, "centre": 2, "edge": true, "lane_lines": true, "lanes": 4, "oneway": 0}
	var edge_at := w - StreetLook.EDGE_INSET
	var stray := 0
	var lat := -w
	while lat < w:
		var gap := minf(absf(lat), absf(absf(lat) - edge_at))
		var lw := 2.0 * edge_at / 4.0
		var u := (lat + edge_at) / lw
		gap = minf(gap, absf(u - floorf(u + 0.5)) * lw)
		if gap > StreetLook.NEAR_M:
			for s: float in [1.0, 7.0, 13.5]:
				if StreetLook.paint_at(s, lat, w, fl, 0.0) != Vector2.ZERO:
					stray += 1
		lat += 0.05
	_ok(stray == 0 and is_equal_approx(_const(m, "STM_NEAR_M"), StreetLook.NEAR_M) and _bare(P_MARKS).contains("if ( stm_gap > STM_NEAR_M + stm_fl && !stm_at_mark ) {\n\t\treturn vec2( 0.0 );"),
		"no paint lies further than 20 cm from a line's middle, so the rest of the road skips the paint", str(stray))
	var cs := _read("res://core/city/city_streets.gd")
	var tl := _read("res://core/terrain/terrain_loader.gd")
	_ok(cs.contains("not bool(_loader.call(\"detail_sink_ready\", SINK_SLICE_USEC))") and tl.contains("func _sink_snapshot_step(budget_usec: int) -> bool:")
		and not tl.contains("_sink_snap = _composed_tiles.clone()"), "the sink's copy of the tiles is made a slice a step, never all in one")
