extends SceneTree

## How the cloud deck on screen follows the weather's (offline, headless):
##   Godot --headless --path . --script core/env/cloud_deck_ease_selftest.gd
## CloudDeckEase (heights held to what the drift hides, types that morph, towers that grow
## in), the CloudDeck parts it rests on (one layer a height band between two hours, the morph's
## covers, heights that wander instead of being drawn again every hour) and the shader mirrors.
## A runtime error aborts a test function while PASS still prints, so the count is pinned.

const EXPECTED_CHECKS := 41
const P_COVER := "res://core/env/sky_clouds_cover.gdshaderinc"
const P_INC := "res://core/env/sky_clouds.gdshaderinc"
const P_SKY := "res://core/env/sky.gdshader"
const P_MAP := "res://core/env/cloud_shadow_map.gdshader"

var _n := 0
var _bad := 0
var G := CloudDeck.Genus
var O := CloudDeck.Org


func _check(what: String, ok: bool, detail: String = "") -> void:
	_n += 1
	if not ok:
		_bad += 1
		push_error("FAIL: %s  %s" % [what, detail])


func _initialize() -> void:
	_test_snap_and_hold()
	_test_height()
	_test_far_height()
	_test_morph()
	_test_slots()
	_test_cells()
	_test_flicker()
	_test_deck_parts()
	_test_mirrors()
	_check("every check ran", _n == EXPECTED_CHECKS - 1, "%d" % (_n + 1))
	print("cloud deck ease selftest: %d checks, %d failure(s) -> %s" % [_n, _bad, "PASS" if _bad == 0 else "FAIL"])
	quit(0 if _bad == 0 else 1)


func _l(genus: int, base: float, cover: float, org: int = 1, thick: float = 600.0) -> Dictionary:
	return {"genus": genus, "base_m": base, "top_m": base + thick, "cover": cover, "org": org, "seed": 1}


func _deck(layers: Array, cells: Array = []) -> Dictionary:
	return {"layers": layers, "cells": cells, "source": "model", "inferred": true, "total_cover": 0.5}


func _cell(id: int, x: float = 1000.0, genus: int = 4) -> Dictionary:
	return {"x_m": x, "z_m": -5000.0, "base_m": 1200.0, "top_m": 5200.0, "radius_m": 2000.0, "anvil_base_m": 0.0,
		"anvil_radius_m": 0.0, "maturity": 0.8, "genus": genus, "id": id, "vx_ms": 10.0, "vz_ms": 0.0}


## `secs` seconds at 30 steps a second; the last deck shown.
func _run(e: CloudDeckEase, target: Dictionary, secs: float, hps: float = 2.0, drift: float = 100.0) -> Dictionary:
	var out := e.shown()
	for i in int(round(secs * 30.0)):
		out = e.step(target, 1.0 / 30.0, hps, Vector3(drift, drift, drift), 10.0)
	return out


func _test_snap_and_hold() -> void:
	var e := CloudDeckEase.new()
	var a := _deck([_l(G.CU, 1200.0, 0.4)])
	_check("the first deck is shown as it is", is_same(e.step(a, 0.03, 1.0, Vector3.ZERO, 1.0), a))
	var b := _deck([_l(G.CU, 2000.0, 0.8)])
	_check("no time, no change", is_same(e.step(b, 0.0, 1.0, Vector3.ZERO, 1.0), a))
	_check("a bad dt is no time", is_same(e.step(b, NAN, 1.0, Vector3.ZERO, 1.0), a))
	_check("snap shows the target itself", is_same(e.snap(b), b) and e.arrived(b))
	var still := _run(e, b, 3.0)
	_check("a deck that has arrived stays (uniforms equal)",
		CloudDeck.to_uniforms(still, 0.0)["cloud_layers_a"] == CloudDeck.to_uniforms(b, 0.0)["cloud_layers_a"])


func _test_height() -> void:
	var e := CloudDeckEase.new()
	e.snap(_deck([_l(G.CU, 1200.0, 0.4)]))
	var to := _deck([_l(G.CU, 1700.0, 0.4)])
	var prev := 1200.0
	var worst := 0.0
	var mono := true
	for i in 300:
		var d := e.step(to, 1.0 / 30.0, 2.0, Vector3(100, 100, 100), 10.0)
		var b := float(d["layers"][0]["base_m"])
		worst = maxf(worst, (b - prev) * 30.0)
		mono = mono and b >= prev - 1e-6
		prev = b
	_check("a rising deck never climbs faster than its drift hides", worst <= CloudDeckEase.CLIMB_PER_DRIFT * 100.0 + 1.0, "%.2f m/s" % worst)
	_check("it does rise, and never sinks on the way", mono and prev > 1240.0 and prev < 1700.0, "%.0f" % prev)
	_check("a faster drift allows a faster climb", CloudDeckEase.climb_limit_ms(1200.0, 400.0) > 3.0 * CloudDeckEase.climb_limit_ms(1200.0, 100.0))
	_check("a still deck may still climb slowly", CloudDeckEase.climb_limit_ms(1200.0, 0.0) > 1.0)
	prev = float(_run(e, to, 120.0)["layers"][0]["base_m"])
	_check("it gets there", absf(prev - 1700.0) < 20.0, "%.0f" % prev)
	# A layer nobody can see yet starts at its own height.
	e.snap(_deck([]))
	e.step(to, 0.03, 1.0, Vector3.ZERO, 1.0)
	_check("a layer that appears appears at its height, thin", absf(float(e.shown()["layers"][0]["base_m"]) - 1700.0) < 1e-3
		and float(e.shown()["layers"][0]["cover"]) < 0.05)


func _test_far_height() -> void:
	var e := CloudDeckEase.new()
	e.snap(_deck([_l(G.ST, 300.0, 0.9, O.SHEET)]))
	var to := _deck([_l(G.CU, 1500.0, 0.4)])
	var d := _run(e, to, 0.5)
	_check("a far height is a new layer, the old one fading beside it", (d["layers"] as Array).size() == 2
		and float(d["layers"][0]["base_m"]) < 320.0 and float(d["layers"][1]["base_m"]) == 1500.0)
	d = _run(e, to, 15.0)
	_check("and then the old one is gone", (d["layers"] as Array).size() == 1 and int(d["layers"][0]["genus"]) == G.CU)


func _test_morph() -> void:
	var e := CloudDeckEase.new()
	e.snap(_deck([_l(G.CU, 1200.0, 0.5)]))
	var to := _deck([_l(G.SC, 1200.0, 0.5, O.SHEET)])
	var d := _run(e, to, 2.0)
	var l: Dictionary = d["layers"][0]
	_check("a new type is a morph inside the one layer", (d["layers"] as Array).size() == 1 and int(l["genus"]) == G.CU
		and int(l["genus_b"]) == G.SC and int(l["org_b"]) == O.SHEET and float(l["morph"]) > 0.05 and float(l["morph"]) < 0.9)
	var m0 := float(l["morph"])
	l = _run(e, _deck([_l(G.CU, 1200.0, 0.5)]), 0.5)["layers"][0]
	_check("a change of mind runs it backwards, from where it was", float(l["morph"]) < m0 and float(l["morph"]) > 0.0 and int(l["genus_b"]) == G.SC)
	var um := float(l["morph"])
	l = _run(e, _deck([_l(G.ST, 1200.0, 0.5, O.SHEET)]), 0.2)["layers"][0]
	_check("a third type waits for the running morph", int(l["genus_b"]) == G.SC and float(l["morph"]) > um)
	l = _run(e, _deck([_l(G.ST, 1200.0, 0.5, O.SHEET)]), 14.0)["layers"][0]
	_check("and is reached after it", int(l["genus"]) == G.ST and float(l["morph"]) == 0.0)
	# How long: at least MORPH_MIN_S, and MORPH_H of the clock when that is longer.
	e.snap(_deck([_l(G.CU, 1200.0, 0.5)]))
	_run(e, to, 20.0, 60.0 / 3600.0)
	_check("at 60x a type takes MORPH_H of the clock (45 s)", float(e.shown()["layers"][0]["morph"]) > 0.05 and float(e.shown()["layers"][0]["morph"]) < 0.75)
	# The covers: the two types always close the layer's own cover between them.
	var ok := true
	for c in [0.0, 0.1, 0.5, 0.9, 1.0]:
		for k in 11:
			var cv := CloudDeck.morph_covers(c, k / 10.0)
			ok = ok and absf((1.0 - (1.0 - cv.x) * (1.0 - cv.y)) - minf(c, 0.999)) < 1e-4 and cv.x >= 0.0 and cv.y >= 0.0
	_check("the two types always close the layer's cover between them", ok)
	var a := CloudDeck.morph_covers(0.5, 0.0)
	var b := CloudDeck.morph_covers(0.5, 1.0)
	_check("all of the old at the start, all of the new at the end", absf(a.x - 0.5) < 1e-6 and a.y < 1e-6 and b.x < 1e-6 and absf(b.y - 0.5) < 1e-6)


func _test_slots() -> void:
	var e := CloudDeckEase.new()
	e.snap(_deck([_l(G.CU, 1200.0, 0.3), _l(G.AC, 4000.0, 0.4), _l(G.CI, 9000.0, 0.4, O.STREAKS)]))
	# Another low deck far above the cumulus: no free slot, so a track carries it or it waits.
	var to := _deck([_l(G.CU, 1200.0, 0.3), _l(G.SC, 2600.0, 0.5), _l(G.CI, 9000.0, 0.4, O.STREAKS)])
	var most := 0
	for i in 600:
		var d := e.step(to, 1.0 / 30.0, 2.0, Vector3(100, 100, 100), 10.0)
		most = maxi(most, (d["layers"] as Array).size())
		for k in range(1, (d["layers"] as Array).size()):
			if float(d["layers"][k]["base_m"]) < float(d["layers"][k - 1]["base_m"]):
				most = 99
	_check("never more than three layers, always lowest first", most == 3, str(most))
	_check("a layer that had to wait for a slot gets it", e.arrived(to), str(e.shown()["layers"]))
	var two := _deck([_l(G.SC, 800.0, 0.5), _l(G.SC, 1400.0, 0.4)])
	e.snap(two)
	var d2 := _run(e, two, 2.0)
	_check("two decks in one height band each keep their own track", absf(float(d2["layers"][0]["base_m"]) - 800.0) < 1.0
		and absf(float(d2["layers"][1]["base_m"]) - 1400.0) < 1.0)


func _test_cells() -> void:
	var e := CloudDeckEase.new()
	var layers := [_l(G.TCU, 1200.0, 0.5, O.TOWERS, 3000.0)]
	e.snap(_deck(layers))
	var d := _run(e, _deck(layers, [_cell(7)]), 1.0)
	var c: Dictionary = d["cells"][0]
	_check("a tower grows in", float(c["top_m"]) > 1200.0 and float(c["top_m"]) < 4500.0 and float(c["maturity"]) < 0.8)
	_check("the deck gives way to its towers by degrees", float(d["layers"][0]["towers"]) > 0.05 and float(d["layers"][0]["towers"]) < 0.9)
	_check("it travels at the decks' pace, not the clock's", absf(float(c["x_m"]) - (1000.0 + 10.0 * 10.0)) < 5.0, "%.0f" % float(c["x_m"]))
	_check("the cells' wind is known", e.cell_velocity() == Vector2(10.0, 0.0))
	_run(e, _deck(layers, [_cell(7)]), 15.0)
	d = _run(e, _deck(layers), 1.0)
	_check("a tower the weather has dropped shrinks away", (d["cells"] as Array).size() == 1 and float(d["cells"][0]["top_m"]) < 5150.0)
	d = _run(e, _deck(layers), 15.0)
	_check("and is gone", (d["cells"] as Array).is_empty() and float(d["layers"][0]["towers"]) == 0.0)
	var many: Array = []
	for i in 12:
		many.append(_cell(100 + i, 1000.0 * i))
	d = _run(e, _deck(layers, many), 1.0)
	_check("never more than the shader's slots", (d["cells"] as Array).size() == CloudDeck.MAX_CELLS)


## A year a minute: the weather is another one every frame. What is shown stays smooth.
func _test_flicker() -> void:
	var e := CloudDeckEase.new()
	var kinds := [[_l(G.CU, 1400.0, 0.3)], [_l(G.SC, 900.0, 0.95, O.SHEET), _l(G.CS, 8000.0, 0.8, O.SHEET)], [],
		[_l(G.NS, 700.0, 0.97, O.SHEET, 4000.0)], [_l(G.AC, 4200.0, 0.5), _l(G.CI, 9000.0, 0.3, O.STREAKS)]]
	e.snap(_deck(kinds[0]))
	var worst := 0.0
	var finite := true
	var prev: Dictionary = {}
	for i in 900:
		var d := e.step(_deck(kinds[(i * 7 + i / 3) % kinds.size()]), 1.0 / 60.0, 364.0, Vector3(400, 600, 800), 40.0)
		var now := {}
		for l in d["layers"]:
			now[[CloudDeck.etage_of(int(l["genus"])), int(round(float(l["base_m"]) / 300.0))]] = float(l["cover"])
			finite = finite and is_finite(float(l["base_m"])) and is_finite(float(l["cover"]))
		for k in now:
			worst = maxf(worst, absf(float(now[k]) - float(prev.get(k, now[k]))))
		prev = now
	_check("another weather every frame: no layer's cover jumps", worst < 0.05, "%.3f" % worst)
	_check("and every number stays finite", finite)


func _test_deck_parts() -> void:
	var a := _deck([_l(G.CU, 1000.0, 0.4), _l(G.CI, 9000.0, 0.3, O.STREAKS)])
	var b := _deck([_l(G.SC, 1400.0, 0.8, O.SHEET), _l(G.AC, 4000.0, 0.5)])
	var q := CloudDeck.blend_etages(a, b, 0.25)
	_check("between two hours a height band is one layer", (q["layers"] as Array).size() == 3)
	_check("its height and cover are part-way, its type the nearer hour's", int(q["layers"][0]["genus"]) == G.CU
		and absf(float(q["layers"][0]["base_m"]) - 1100.0) < 1e-3 and absf(float(q["layers"][0]["cover"]) - 0.5) < 1e-6)
	_check("a band only one hour fills fades", absf(float(q["layers"][1]["cover"]) - 0.125) < 1e-6 and absf(float(q["layers"][2]["cover"]) - 0.225) < 1e-6)
	# Heights wander: an hour never moves them far, a day does.
	var site := CloudDeck.site_seed(44.0, -123.6)
	var step := 0.0
	var lo := 1.0
	var hi := 0.0
	for h in 400:
		var u := CloudDeck._slow_u(site, 17700000.0 + h, 12)
		step = maxf(step, absf(u - CloudDeck._slow_u(site, 17700000.0 + h + 1, 12)))
		lo = minf(lo, u)
		hi = maxf(hi, u)
	_check("a layer's height wanders over hours", step < 0.2 and hi - lo > 0.6, "step %.2f range %.2f" % [step, hi - lo])
	# Packing and unpacking a layer between two types.
	var l := _l(G.CU, 1200.0, 0.5)
	l.merge({"genus_b": G.SC, "org_b": O.ROLLS, "morph": 0.4, "towers": 0.0})
	var u2 := CloudDeck.to_uniforms(_deck([l]), 0.0)
	var t := CloudDeck.unpack_layers(u2)
	_check("the second type survives the packing", t.size() >= 2 and int(t[0]["genus"]) == G.CU and int(t[1]["genus"]) == G.SC
		and int(t[1]["org"]) == O.ROLLS and absf(float(t[1]["cover"]) - CloudDeck.morph_covers(0.5, 0.4).y) < 1e-5)
	var plain := CloudDeck.to_uniforms(_deck([_l(G.TCU, 1200.0, 0.5, O.TOWERS)], [_cell(1)]), 0.0)
	_check("a deck with cells and no say of its own has its towers", (plain["cloud_layers_b"] as PackedVector4Array)[0].y == 1.0
		and (plain["cloud_layers_b"] as PackedVector4Array)[0].w == 0.0)


func _test_mirrors() -> void:
	var cover := FileAccess.get_file_as_string(P_COVER)
	var inc := FileAccess.get_file_as_string(P_INC)
	var sky := FileAccess.get_file_as_string(P_SKY)
	var mp := FileAccess.get_file_as_string(P_MAP)
	_check("the shader's morph covers are CloudDeck's", cover.contains("float ca = c * ( 1.0 - clamp( m, 0.0, 1.0 ) );")
		and cover.contains("max( 1.0 - ( 1.0 - c ) / ( 1.0 - ca ), 0.0 )"))
	var pt := FileAccess.get_file_as_string("res://project.godot")
	var ok := true
	for g in ["cloud_ahead_lm", "cloud_ahead_h", "cloud_ahead_cells", "cloud_evolve_km"]:
		ok = ok and pt.contains("\n%s={" % g) and sky.contains(" %s;" % g)
	_check("the four motion globals are in the project and the sky declares them", ok and mp.contains("global uniform float cloud_evolve_km;")
		and mp.find("cloud_evolve_km;") < mp.find("env/sky_clouds_cover.gdshaderinc\"") and inc.contains("cloud_ahead_cells"))
