class_name HouseAutowire
extends RefCounted

## Wires and plumbs a house from what stands in it. Pure, autoload-free.
##
## Every appliance, bathroom fixture and gas fireplace says what it needs (NEEDS):
## an outlet, cold and hot water, a drain, gas. The planner puts the rough-in for
## each on the wall behind it, adds the outlets, lights and switches a house has
## anyway, shares them out over circuits, and lays every cable and pipe through
## the walls, the attic and the space under the floor (HouseRunRouter).
##
## It writes three things into the plan document:
##   fixtures  in each storey, marked `auto: true`, `akey` (what it is for) and
##             `serves` (the element's uid). An `akey` keeps its fixture id from
##             one planning to the next, so graph items and their state survive.
##   circuits  on the panel, marked `auto: true` with `akey`.
##   `doc.runs` [{key, svc, from, to, path, size, awg, amps, volts, circuit}]:
##             `path` in the plan frame, source end first.
## `doc.services` holds the player's choices (SERVICES). Nothing the player placed
## is moved or removed: a panel, entry, stack or outlet of theirs is used.
##
## Sizes and spacings follow the US residential codes where they give one (NEC
## 2023, IPC 2021) and are rules of thumb elsewhere; this is not an engineered
## design. Things the plan has to assume (where water and gas come in, a water
## heater nobody placed) are listed in `notes`.

const SERVICES := {"auto": false, "look": "service", "drain": "abs", "water": "pex", "wire": "romex",
	"gas": "iron", "heater": "electric", "stove": "electric", "fire": "gas"}
const CHOICES := {
	"look": [["service", "Service colours"], ["real", "Real pipes and cables"]],
	"drain": [["abs", "ABS (black)"], ["pvc", "PVC (white)"]],
	"water": [["pex", "PEX (red and blue)"], ["copper", "Copper"]],
	"wire": [["romex", "Romex"], ["emt", "EMT conduit"]],
	"gas": [["iron", "Black iron"], ["csst", "Flexible (CSST)"]],
	"heater": [["electric", "Electric"], ["gas", "Gas"]],
	"stove": [["electric", "Electric"], ["gas", "Gas"]],
	"fire": [["gas", "Gas"], ["wood", "Wood"]],
}

## What an element needs. power: {w, amps, volts, own (a circuit of its own), y};
## cold / hot: the stub's height; drain: {size (inches), y (on the wall) or none (in
## the floor)}; gas: the stub's height; `at`: where along the element's back (0 =
## its middle, metres to its right).
const NEEDS := {
	"fridge": {"power": {"w": 150.0, "amps": 20.0, "own": true, "y": 0.6}},
	"stove": {"power": {"w": 8000.0, "amps": 40.0, "volts": 240.0, "own": true, "y": 0.25}},
	"stove_gas": {"power": {"w": 60.0, "amps": 20.0, "y": 0.25, "group": "counter"}, "gas": 0.15},
	"sink": {"cold": 0.5, "hot": 0.5, "drain": {"size": 2.0, "y": 0.4}, "group": "kitchen"},
	"counter": {"power": {"w": 0.0, "amps": 20.0, "y": 1.12, "group": "counter"}},
	"small": {"power": {"w": 900.0, "amps": 20.0, "y": 1.12, "group": "counter"}},
	"washer": {"power": {"w": 500.0, "amps": 20.0, "y": 1.1, "group": "laundry"}, "cold": 1.0, "hot": 1.0,
		"drain": {"size": 2.0, "y": 0.8}},
	"dryer": {"power": {"w": 5000.0, "amps": 30.0, "volts": 240.0, "own": true, "y": 0.9}},
	"heater": {"power": {"w": 4500.0, "amps": 30.0, "volts": 240.0, "own": true, "y": 1.3}, "heater": 1.4},
	"heater_gas": {"gas": 0.4, "heater": 1.4},
	# a gas furnace: its blower on a 15 A circuit of its own (NEC 422.12) and a gas branch [E]
	"furnace": {"power": {"w": 600.0, "amps": 15.0, "own": true, "y": 0.9}, "furnace": 0.9, "gas": 0.5},
	"toilet": {"cold": 0.2, "drain": {"size": 3.0}},
	"shower": {"cold": 1.1, "hot": 1.1, "drain": {"size": 2.0}},
	"bathtub": {"cold": 0.6, "hot": 0.6, "drain": {"size": 1.5}},
	"basin": {"cold": 0.5, "hot": 0.5, "drain": {"size": 1.5, "y": 0.45},
		"power": {"w": 0.0, "amps": 20.0, "y": 1.1, "group": "bath"}},
	"tv": {"power": {"w": 120.0, "amps": 15.0, "y": 0.4, "group": "room"}},
	"desk": {"power": {"w": 150.0, "amps": 15.0, "y": 0.4, "group": "room"}},
	"lamp": {"power": {"w": 12.0, "amps": 15.0, "y": 0.4, "group": "room"}},
}

const CATALOG_NEED := {"fridge": "fridge", "stove": "stove", "sink": "sink", "counter_prep": "counter",
	"blender": "small", "rice_cooker": "small", "coffee_maker": "small", "microwave": "small",
	"washer": "washer", "dryer": "dryer", "water_heater": "heater"}
const FURNITURE_NEED := {"toilet": "toilet", "shower": "shower", "bathtub": "bathtub", "vanity": "basin",
	"pedestal_sink": "basin", "tv_stand": "tv", "desk": "desk", "floor_lamp": "lamp"}

const OUTLET_EVERY_M := 3.6       ## NEC 210.52(A): nowhere along a wall over 6 ft from an outlet
const OUTLET_WALL_MIN_M := 0.6    ## and every wall space 2 ft or wider has one
const OUTLETS_PER_CIRCUIT := 9
const LIGHTS_PER_CIRCUIT := 12
const LIGHT_M2 := 14.0
const AWG := {15: 14, 20: 12, 30: 10, 40: 8, 50: 6}
const UTILITY_ROOMS := ["utility", "laundry", "garage", "storage", "power", "workshop"]
const PANEL_SIZES := [8, 12, 16, 20, 24, 30, 40]
const GAS_IN := 0.5

## Heights of each service in the space under the floor, so they pass over each other.
const DY := {"hot": 0.07, "cold": 0.02, "gas": -0.03, "drain": -0.12, "power": 0.11, "vent": 0.14}

var doc: Dictionary = {}
var choice: Dictionary = {}
var router: HouseRunRouter
var notes: Array = []
var _ids := {}                    ## akey -> the fixture id it had
var _cids := {}                   ## circuit akey -> its id
var _spaces: Array = []           ## [{key, si, name, type, poly, area, point}]
var _elems: Array = []
var _runs: Array = []
var _slab := false
var _roof_y := Callable()


static func choices_of(d: Dictionary) -> Dictionary:
	var out := SERVICES.duplicate()
	var s: Variant = d.get("services")
	if s is Dictionary:
		for k: String in SERVICES:
			if (s as Dictionary).has(k):
				out[k] = (s as Dictionary)[k]
		if (s as Dictionary).get("skip") is Array:
			out["skip"] = ((s as Dictionary)["skip"] as Array).duplicate()   # what the player took out
	return out


## The need of one element ("" = none).
static func need_of(it: Dictionary, ch: Dictionary) -> String:
	var n := ""
	if str(it.get("catalog", "")) != "":
		n = str(CATALOG_NEED.get(str(it["catalog"]), ""))
	elif str(it.get("furniture_kind", "")) != "":
		n = str(FURNITURE_NEED.get(str(it["furniture_kind"]), ""))
	elif str(it.get("module", "")) == "water_heater":
		n = "heater"
	elif str(it.get("module", "")) == "furnace":
		n = "furnace"
	if n == "stove" and str(ch.get("stove", "")) == "gas":
		return "stove_gas"
	if n == "heater" and str(ch.get("heater", "")) == "gas":
		return "heater_gas"
	return n


# --- the whole job ------------------------------------------------------------------------

## Plans a house's services. `items` is HouseSpaces.items' list; opts: {foundation,
## roof_y (Callable: plan point -> roof height, or none)}. Returns {doc (a copy with
## the fixtures, circuits and runs in it), notes, stats}. The same input gives the
## same output, and planning its own output again changes nothing.
static func plan(d: Dictionary, items: Array, opts: Dictionary = {}) -> Dictionary:
	var w := HouseAutowire.new()
	return w._plan(d, items, opts)


## Takes out everything the planner made (the player's own stays).
static func strip(d: Dictionary) -> void:
	for e: Dictionary in HouseFixtures.of_kind(d, "panel"):
		var panel: Dictionary = e["fx"]
		for c_v: Variant in (panel.get("circuits", []) as Array).duplicate():
			if bool((c_v as Dictionary).get("auto", false)):
				HouseFixtures.remove_circuit(d, str((c_v as Dictionary)["id"]))
		panel.erase("slots")
	for si in HouseDoc.count(d):
		var plan_d := HouseDoc.storey(d, si)
		var keep: Array = []
		for fx_v: Variant in plan_d["fixtures"]:
			var fx: Dictionary = fx_v
			if bool(fx.get("auto", false)):
				continue
			fx.erase("switch")
			keep.append(fx)
		plan_d["fixtures"] = keep
	d.erase("runs")


func _plan(d: Dictionary, items: Array, opts: Dictionary) -> Dictionary:
	doc = HouseDoc.normalize(d.duplicate(true))
	choice = choices_of(doc)
	doc["services"] = choice.duplicate()
	for e: Dictionary in HouseFixtures.all(doc):
		var fx: Dictionary = e["fx"]
		if bool(fx.get("auto", false)):
			_ids[str(fx["akey"])] = str(fx["id"])
		for c_v: Variant in fx.get("circuits", []):
			if bool((c_v as Dictionary).get("auto", false)):
				_cids[str((c_v as Dictionary)["akey"])] = str((c_v as Dictionary)["id"])
	strip(doc)
	var found := str(opts.get("foundation", "slab"))
	router = HouseRunRouter.new(doc, found)
	_slab = not router.crawl
	_roof_y = opts.get("roof_y", Callable())
	_find_spaces()
	_find_elements(items)
	_place_rough_ins()
	_place_general()
	_place_supply()
	_make_circuits()
	_backup_runs()
	_lay_pipes()
	doc["runs"] = _runs
	return {"doc": doc, "notes": notes, "stats": stats(doc)}


## {circuits, outlets, lights, fixtures, wire_m, water_m, drain_m, gas_m, vent_m}.
static func stats(d: Dictionary) -> Dictionary:
	var out := {"circuits": 0, "outlets": 0, "lights": 0, "taps": 0, "drains": 0,
		"power_m": 0.0, "cold_m": 0.0, "hot_m": 0.0, "drain_m": 0.0, "vent_m": 0.0, "gas_m": 0.0}
	for e: Dictionary in HouseFixtures.all(d):
		match str((e["fx"] as Dictionary)["kind"]):
			"panel":
				out["circuits"] += ((e["fx"] as Dictionary).get("circuits", []) as Array).size()
			"outlet":
				out["outlets"] += 1
			"light":
				out["lights"] += 1
			"tap", "tap_hot":
				out["taps"] += 1
			"drain":
				out["drains"] += 1
	for r: Dictionary in d.get("runs", []):
		out["%s_m" % str(r["svc"])] += HouseRunRouter.length(path_of(r))
	return out


## The conduit a run is: {type, style} for its service, its size and the player's choice of
## material (ConduitKinds ids, ConduitSpecs style keys).
static func conduit_for(r: Dictionary, ch: Dictionary) -> Dictionary:
	var size := float(r.get("size", 0.0))
	match str(r.get("svc", "")):
		"power":
			var awg := float(r.get("awg", 12))
			if str(ch["wire"]) == "emt":
				return {"type": "emt_conduit", "style": {"pipe_size_in": 0.5 if awg >= 12 else 0.75, "awg": awg}}
			return {"type": "romex", "style": {"awg": awg}}
		"cold", "hot":
			var st := {"size_in": size if size > 0.0 else 0.5}
			if str(ch["water"]) == "copper":
				return {"type": "copper_type_l", "style": st}
			return {"type": "pex_red" if str(r["svc"]) == "hot" else "pex_blue", "style": st}
		"drain", "vent":
			return {"type": "pvc_pipe" if str(ch["drain"]) == "pvc" else "abs_dwv",
				"style": {"pipe_size_in": size if size > 0.0 else 2.0}}
		"gas":
			return {"type": "gas_csst" if str(ch["gas"]) == "csst" else "gas_iron",
				"style": {"size_in": size if size > 0.0 else GAS_IN}}
	return {}


static func path_of(r: Dictionary) -> PackedVector3Array:
	var out := PackedVector3Array()
	for p: Array in r.get("path", []):
		out.append(Vector3(float(p[0]), float(p[1]), float(p[2])))
	return out


# --- spaces and elements ---------------------------------------------------------------------

func _find_spaces() -> void:
	for si in HouseDoc.count(doc):
		var plan_d := HouseDoc.storey(doc, si)
		var rs := HousePlan.rooms(plan_d)
		var zs := HousePlan.zones(plan_d, rs)
		for z: Dictionary in zs:
			_spaces.append(_space(si, "z:%s" % str(z["zid"]), z))
		for r: Dictionary in rs:
			var covered := 0.0
			for z: Dictionary in zs:
				for q: PackedVector2Array in Geometry2D.intersect_polygons(z["poly"], r["poly"]):
					covered += absf(HouseGeo.area(q))
			if covered > absf(HouseGeo.area(r["poly"])) * 0.6:
				continue
			var ids: Array = (r["nodes"] as Array).duplicate()
			ids.sort()
			_spaces.append(_space(si, "r:%s" % (str(r.get("tag", "")) if str(r.get("tag", "")) != "" else "-".join(PackedStringArray(ids))), r))


func _space(si: int, key: String, r: Dictionary) -> Dictionary:
	var net: PackedVector2Array = r.get("net", r["poly"])
	if net.size() < 3:
		net = r["poly"]
	var ty := str(r.get("type", ""))
	var nm := str(r.get("name", ""))
	return {"key": "%d:%s" % [si, key], "si": si, "name": nm if nm != "" else "Room", "type": ty, "poly": net,
		"area": absf(HouseGeo.area(net)), "point": HouseRooms.room_point(r)}


## The smallest space holding plan point `p` ({} outside every one).
func _space_at(si: int, p: Vector2) -> Dictionary:
	var best := {}
	for s: Dictionary in _spaces:
		if int(s["si"]) == si and (best.is_empty() or float(s["area"]) < float(best["area"])) \
				and Geometry2D.is_point_in_polygon(p, s["poly"]):
			best = s
	return best


func _find_elements(items: Array) -> void:
	for it: Dictionary in items:
		var n := need_of(it, choice)
		if n == "":
			continue
		_elems.append({"uid": str(it["uid"]), "need": n, "label": str(it.get("label", "")), "si": int(it["storey"]),
			"it": it})
	_elems.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["uid"]) < str(b["uid"]))
	if str(choice["fire"]) != "gas":
		return
	for si in HouseDoc.count(doc):
		var plan_d := HouseDoc.storey(doc, si)
		var oids: Array = (plan_d["openings"] as Dictionary).keys()
		oids.sort()
		for oid: String in oids:
			var o: Dictionary = plan_d["openings"][oid]
			if HouseFireplace.is_fireplace(o):
				var w: Dictionary = plan_d["walls"][str(o["wall"])]
				var dir := (HousePlan.pos(plan_d, str(w["b"])) - HousePlan.pos(plan_d, str(w["a"]))).normalized()
				_elems.append({"uid": "fire:%s" % oid, "need": "fire", "label": "Fireplace", "si": si,
					"p": HousePlan.opening_pos(plan_d, oid) + dir * float(o["w"]) * 0.3})


# --- spots on walls --------------------------------------------------------------------------

func _wall(si: int, wid: String) -> Dictionary:
	var plan_d := HouseDoc.storey(doc, si)
	var w: Dictionary = plan_d["walls"][wid]
	var a := HousePlan.pos(plan_d, str(w["a"]))
	var b := HousePlan.pos(plan_d, str(w["b"]))
	var dir := (b - a).normalized()
	return {"a": a, "dir": dir, "nl": Vector2(-dir.y, dir.x), "len": a.distance_to(b), "t": float(w["t"])}


func _wall_ids(si: int) -> Array:
	var ids: Array = (HouseDoc.storey(doc, si)["walls"] as Dictionary).keys()
	ids.sort()
	return ids


## The wall an element stands against: {wall, side, u (its middle along the wall),
## flip (its right runs toward the wall's a)} or {} in the middle of a room.
func _behind(it: Dictionary) -> Dictionary:
	var si := int(it["storey"])
	var yaw := deg_to_rad(float(it.get("yaw", 0.0)))
	var ux := Vector2(cos(yaw), -sin(yaw))
	var uz := Vector2(sin(yaw), cos(yaw))
	var bl: Vector2 = it.get("back", Vector2(0, -1))
	var back := (ux * bl.x + uz * bl.y).normalized()
	var c: Vector2 = it["centre"]
	var sz: Vector2 = it["size"]
	var best := {}
	var bs := INF
	for wid: String in _wall_ids(si):
		var w := _wall(si, wid)
		for side: String in ["l", "r"]:
			var n: Vector2 = (w["nl"] as Vector2) * (1.0 if side == "l" else -1.0)
			var dist := (c - (w["a"] as Vector2)).dot(n) - float(w["t"]) * 0.5
			var u := (c - (w["a"] as Vector2)).dot(w["dir"])
			if dist < -0.05 or u < -0.2 or u > float(w["len"]) + 0.2:
				continue
			var ext := absf(ux.dot(n)) * sz.x * 0.5 + absf(uz.dot(n)) * sz.y * 0.5
			var gap := maxf(dist - ext, 0.0)
			if gap > 0.8:
				continue
			var score := gap + (1.0 + back.dot(n)) * 0.35
			if score < bs - 1e-4:
				bs = score
				best = {"wall": wid, "side": side, "u": clampf(u, 0.1, float(w["len"]) - 0.1),
					"flip": (-n).orthogonal().dot(w["dir"]) > 0.0}
	return best


## The nearest place to `at` on a wall side where a box can go at height `y`: clear of
## doors and windows at that height and of the fixtures already there. NAN = none.
func _free_at(si: int, wid: String, side: String, at: float, y: float, reach: float = 1.5, gap: float = 0.12) -> float:
	var plan_d := HouseDoc.storey(doc, si)
	var spans := HouseRunRouter.clear_spans(plan_d, wid, y, 0.06)
	var k := 0
	while float(k) * 0.05 <= reach:
		for sg: float in ([1.0] if k == 0 else [1.0, -1.0]):
			var u := at + sg * float(k) * 0.05
			var ok := false
			for iv: Array in spans:
				ok = ok or (u >= float(iv[0]) and u <= float(iv[1]))
			if not ok:
				continue
			for fx_v: Variant in plan_d["fixtures"]:
				var fx: Dictionary = fx_v
				if str(fx.get("wall", "")) != wid or str(fx.get("side", "")) != side:
					continue
				var kd: Dictionary = HouseFixtures.KINDS[str(fx["kind"])]
				if absf(float(fx["at"]) - u) < maxf(gap, float(kd["w"]) * 0.5 + 0.06) \
						and absf(float(fx["y"]) - y) < float(kd["h"]) * 0.5 + 0.07:
					ok = false
					break
			if ok:
				return u
		k += 1
	return NAN


## The wall place nearest plan point `near` at height `y`. o: {key (only this space),
## types (only these kinds of room), outer (only outside walls, seen from inside),
## half (clear wall either side)}. -> {si, wall, side, at, d} or {}.
func _spot(si: int, near: Vector2, y: float, o: Dictionary = {}) -> Dictionary:
	var plan_d := HouseDoc.storey(doc, si)
	var outer: Array = HousePlan.outer_walls(plan_d) if bool(o.get("outer", false)) else []
	var half := float(o.get("half", 0.15))
	var best := {}
	for wid: String in _wall_ids(si):
		if bool(o.get("outer", false)) and not outer.has(wid):
			continue
		var w := _wall(si, wid)
		for iv: Array in HouseRunRouter.clear_spans(plan_d, wid, y, half):
			for side: String in ["l", "r"]:
				var n: Vector2 = (w["nl"] as Vector2) * (1.0 if side == "l" else -1.0)
				var steps := maxi(int((float(iv[1]) - float(iv[0])) / 0.2), 1)
				for i in steps + 1:
					var u := lerpf(float(iv[0]), float(iv[1]), float(i) / float(steps))
					var q := (w["a"] as Vector2) + (w["dir"] as Vector2) * u
					var dist := q.distance_to(near)
					if not best.is_empty() and dist >= float(best["d"]) - 1e-4:
						continue
					var sp := _space_at(si, q + n * (float(w["t"]) * 0.5 + 0.25))
					if sp.is_empty():
						continue
					if o.has("key") and str(sp["key"]) != str(o["key"]):
						continue
					if o.has("types") and not (o["types"] as Array).has(str(sp["type"])):
						continue
					var f := _free_at(si, wid, side, u, y, 0.0, half)
					if is_nan(f):
						continue
					best = {"si": si, "wall": wid, "side": side, "at": u, "d": dist}
	return best


# --- fixtures ---------------------------------------------------------------------------------

## Puts a planned fixture into the document; a wall one at {wall, side, at}, else at
## plan point `p`. Keeps the id this `akey` had before.
func _put(kind: String, akey: String, si: int, y: float, spot: Dictionary, p: Vector2, extra: Dictionary = {}) -> Dictionary:
	var plan_d := HouseDoc.storey(doc, si)
	var fx := {"kind": kind, "auto": true, "akey": akey}
	if not spot.is_empty():
		fx["wall"] = str(spot["wall"])
		fx["side"] = str(spot["side"])
		fx["at"] = snappedf(float(spot["at"]), 0.001)
		fx["y"] = y
	else:
		fx["p"] = [snappedf(p.x, 0.001), snappedf(p.y, 0.001)]
	fx.merge(extra, true)
	for e: Dictionary in HouseFixtures.all(doc):          # one the player moved is theirs: it stays there
		if str((e["fx"] as Dictionary).get("akey", "")) == akey:
			return e
	if (choice.get("skip", []) as Array).has(akey):
		return {}
	fx["id"] = str(_ids[akey]) if _ids.has(akey) else HouseFixtures.new_id(doc, si, _ids.values())
	(plan_d["fixtures"] as Array).append(fx)
	return {"storey": si, "fx": fx}


## The player's own fixture of `kind` near plan point `q` ({} = none).
func _own(kind: String, si: int, q: Vector2, r: float) -> Dictionary:
	var best := {}
	var bd := r
	for fx_v: Variant in HouseFixtures.list(doc, si):
		var fx: Dictionary = fx_v
		if str(fx["kind"]) != kind or bool(fx.get("auto", false)):
			continue
		var dist := HouseFixtures.plan_point(doc, si, fx).distance_to(q)
		if dist < bd:
			bd = dist
			best = {"storey": si, "fx": fx}
	return best


## One stub for an element: on the wall behind it, `du` metres to its right, else up
## through the floor under it.
func _stub(el: Dictionary, kind: String, what: String, y: float, du: float, extra: Dictionary = {}) -> Dictionary:
	var it: Dictionary = el["it"]
	var si := int(el["si"])
	var ex := extra.duplicate()
	ex["serves"] = str(el["uid"])
	ex["name"] = str(el["label"])
	var bh: Dictionary = el["behind"]
	var c: Vector2 = it["centre"]
	if not bh.is_empty():
		var want := float(bh["u"]) + du * (-1.0 if bool(bh["flip"]) else 1.0)
		var at := _free_at(si, str(bh["wall"]), str(bh["side"]), want, y)
		if not is_nan(at):
			var w := _wall(si, str(bh["wall"]))
			var own := _own(kind, si, (w["a"] as Vector2) + (w["dir"] as Vector2) * at, 0.6)
			if not own.is_empty():
				return own
			return _put(kind, "%s:%s" % [str(el["uid"]), what], si, y,
				{"wall": bh["wall"], "side": bh["side"], "at": at}, Vector2.ZERO, ex)
	return _put(kind, "%s:%s" % [str(el["uid"]), what], si, y, {}, c + Vector2(du, 0.0), ex)


func _place_rough_ins() -> void:
	for el: Dictionary in _elems:
		el["f"] = {}
		if str(el["need"]) == "fire":
			el["f"]["gas"] = _put("gas", "%s:gas" % str(el["uid"]), int(el["si"]), 0.0, {}, el["p"],
				{"serves": el["uid"], "name": "Fireplace"})
			continue
		var it: Dictionary = el["it"]
		var nd: Dictionary = NEEDS[str(el["need"])]
		el["behind"] = _behind(it)
		var c: Vector2 = it["centre"]
		el["space"] = _space_at(int(el["si"]), c)
		if (el["behind"] as Dictionary).is_empty() and (nd.has("cold") or nd.has("power")) and str(el["need"]) != "counter":
			notes.append("The %s stands away from the walls, so its connections come up through the floor." % str(el["label"]).to_lower())
		if str(el["need"]) == "counter" and (el["behind"] as Dictionary).is_empty():
			continue
		if nd.has("drain"):
			var dr: Dictionary = nd["drain"]
			if dr.has("y"):
				el["f"]["drain"] = _stub(el, "drain", "drain", float(dr["y"]), 0.0, {"size": dr["size"]})
			else:
				el["f"]["drain"] = _put("drain", "%s:drain" % str(el["uid"]), int(el["si"]), 0.0, {}, _floor_drain(el),
					{"size": dr["size"], "serves": el["uid"], "name": el["label"]})
		if nd.has("hot"):
			el["f"]["hot"] = _stub(el, "tap_hot", "hot", float(nd["hot"]), -0.1)
		if nd.has("cold"):
			el["f"]["cold"] = _stub(el, "tap", "cold", float(nd["cold"]), 0.1 if nd.has("hot") else -0.18)
		if nd.has("heater"):
			el["f"]["heater"] = _stub(el, "heater", "heater", float(nd["heater"]), 0.0, {"placed": true})
		if nd.has("furnace"):
			el["f"]["furnace"] = _stub(el, "furnace", "furnace", float(nd["furnace"]), -0.15, {"placed": true})
		if nd.has("gas"):
			el["f"]["gas"] = _stub(el, "gas", "gas", float(nd["gas"]), 0.15)
		if nd.has("power"):
			var pw: Dictionary = nd["power"]
			var ex := {"watts": pw["w"]}
			if float(pw.get("volts", 120.0)) > 200.0:
				ex["volts"] = 240.0
			if str(pw.get("group", "")) in ["counter", "bath", "laundry"]:
				ex["gfci"] = true
			# a heater and a furnace are wired straight in; everything else plugs in
			if nd.has("heater") or nd.has("furnace"):
				continue
			el["f"]["power"] = _stub(el, "outlet", "power", float(pw["y"]), 0.3 if str(pw.get("group", "")) == "bath" else 0.0, ex)


## Where an element's drain goes into the floor: under a toilet's bowl, in the middle of a
## shower, at the tap end of a tub.
func _floor_drain(el: Dictionary) -> Vector2:
	var it: Dictionary = el["it"]
	var yaw := deg_to_rad(float(it.get("yaw", 0.0)))
	var uz := Vector2(sin(yaw), cos(yaw))
	var sz: Vector2 = it["size"]
	var c: Vector2 = it["centre"]
	match str(el["need"]):
		"toilet":
			return c - uz * (sz.y * 0.5 - 0.31)      # 12 in from the wall
		"bathtub":
			return c - uz * (sz.y * 0.5 - 0.25)
	return c


# --- outlets, lights and switches every room has ----------------------------------------------

func _place_general() -> void:
	for si in HouseDoc.count(doc):
		_wall_outlets(si)
	for sp: Dictionary in _spaces:
		_lights(sp)


func _wall_outlets(si: int) -> void:
	var plan_d := HouseDoc.storey(doc, si)
	for wid: String in _wall_ids(si):
		var w := _wall(si, wid)
		for side: String in ["l", "r"]:
			var n: Vector2 = (w["nl"] as Vector2) * (1.0 if side == "l" else -1.0)
			var k := 0
			for iv: Array in HouseRunRouter.clear_spans(plan_d, wid, 0.4, 0.1):
				var len := float(iv[1]) - float(iv[0])
				if len < OUTLET_WALL_MIN_M:
					continue
				var cnt := int(ceil(len / OUTLET_EVERY_M))
				for i in cnt:
					k += 1
					var u := float(iv[0]) + len * (float(i) + 0.5) / float(cnt)
					var q := (w["a"] as Vector2) + (w["dir"] as Vector2) * u
					var sp := _space_at(si, q + n * (float(w["t"]) * 0.5 + 0.25))
					if sp.is_empty() or str(sp["type"]) == "bathroom":
						continue
					var y := 1.1 if str(sp["type"]) in ["garage", "workshop"] else 0.4
					if _outlet_near(si, wid, side, u, 1.3):
						continue
					var at := _free_at(si, wid, side, u, y, 0.8)
					if is_nan(at):
						continue
					_put("outlet", "wall:%d:%s:%s:%d" % [si, wid, side, k], si, y, {"wall": wid, "side": side, "at": at},
						Vector2.ZERO, {"watts": 0.0})


func _outlet_near(si: int, wid: String, side: String, u: float, r: float) -> bool:
	for fx_v: Variant in HouseFixtures.list(doc, si):
		var fx: Dictionary = fx_v
		if str(fx["kind"]) == "outlet" and str(fx.get("wall", "")) == wid and str(fx.get("side", "")) == side \
				and absf(float(fx["at"]) - u) < r and float(fx.get("volts", 120.0)) < 200.0:
			return true
	return false


func _lights(sp: Dictionary) -> void:
	if float(sp["area"]) < 1.5:
		return
	var si := int(sp["si"])
	var sw := ""
	var has := false
	for fx_v: Variant in HouseFixtures.list(doc, si):
		var fx: Dictionary = fx_v
		if bool(fx.get("auto", false)) or not str(fx["kind"]) in ["light", "switch"]:
			continue
		if str(_space_at(si, HouseFixtures.room_point(doc, si, fx)).get("key", "")) != str(sp["key"]):
			continue
		if str(fx["kind"]) == "light":
			has = true
		else:
			sw = str(fx["id"])
	if has:
		return                             # the player lit this room
	if sw == "":
		var s := _switch_spot(sp)
		if s.is_empty():
			return
		var se := _put("switch", "switch:%s" % str(sp["key"]), si, 1.2, s, Vector2.ZERO, {"name": sp["name"]})
		sw = str((se["fx"] as Dictionary)["id"]) if not se.is_empty() else ""
	var poly: PackedVector2Array = sp["poly"]
	var box := Rect2(poly[0], Vector2.ZERO)
	for q: Vector2 in poly:
		box = box.expand(q)
	var n := clampi(int(ceil(float(sp["area"]) / LIGHT_M2)), 1, 6)
	var nx := 1
	var nz := 1
	while nx * nz < n:
		if box.size.x / float(nx) >= box.size.y / float(nz):
			nx += 1
		else:
			nz += 1
	var pts: Array = []
	for i in nx:
		for j in nz:
			var q := box.position + Vector2(box.size.x * (float(i) + 0.5) / float(nx), box.size.y * (float(j) + 0.5) / float(nz))
			if Geometry2D.is_point_in_polygon(q, poly) and str(_space_at(si, q).get("key", "")) == str(sp["key"]):
				pts.append(q)
	if pts.is_empty():
		pts = [sp["point"]]
	for i in pts.size():
		_put("light", "light:%s:%d" % [str(sp["key"]), i], si, 0.0, {}, pts[i], {"switch": sw, "name": sp["name"]})


## Beside a door of the space, on its own side of the wall.
func _switch_spot(sp: Dictionary) -> Dictionary:
	var si := int(sp["si"])
	var plan_d := HouseDoc.storey(doc, si)
	var outer := HousePlan.outer_walls(plan_d)
	var best := {}
	var bs := INF
	var oids: Array = (plan_d["openings"] as Dictionary).keys()
	oids.sort()
	for oid: String in oids:
		var o: Dictionary = plan_d["openings"][oid]
		if not str(o["type"]) in ["door", "opening"] or str(o.get("style", "")) == "garage":
			continue
		var wid := str(o["wall"])
		var w := _wall(si, wid)
		for side: String in ["l", "r"]:
			var n: Vector2 = (w["nl"] as Vector2) * (1.0 if side == "l" else -1.0)
			for sg: float in [1.0, -1.0]:
				var u := float(o["at"]) + sg * (float(o["w"]) * 0.5 + 0.2)
				var q := (w["a"] as Vector2) + (w["dir"] as Vector2) * u + n * (float(w["t"]) * 0.5 + 0.25)
				if str(_space_at(si, q).get("key", "")) != str(sp["key"]):
					continue
				var at := _free_at(si, wid, side, u, 1.2, 0.2)
				if is_nan(at):
					continue
				var score := (4.0 if outer.has(wid) else 0.0) + absf(at - u)
				if score < bs - 1e-4:
					bs = score
					best = {"wall": wid, "side": side, "at": at}
	return best if not best.is_empty() else _spot(si, sp["point"], 1.2, {"key": sp["key"]})


# --- where the services come from ---------------------------------------------------------------

func _users(what: String) -> Array:
	var out: Array = []
	for el: Dictionary in _elems:
		if (el["f"] as Dictionary).has(what):
			out.append((el["f"] as Dictionary)[what])
	return out


func _middle(es: Array) -> Vector2:
	var m := Vector2.ZERO
	for e: Dictionary in es:
		m += HouseFixtures.plan_point(doc, int(e["storey"]), e["fx"] as Dictionary)
	return m / maxf(float(es.size()), 1.0)


func _first(kind: String) -> Dictionary:
	var l := HouseFixtures.of_kind(doc, kind)
	return l[0] if not l.is_empty() else {}


func _where(e: Dictionary) -> String:
	var sp := _space_at(int(e["storey"]), HouseFixtures.room_point(doc, int(e["storey"]), e["fx"] as Dictionary))
	return str(sp.get("name", "")).to_lower() if not sp.is_empty() else "outside wall"


func _place_supply() -> void:
	var hot := _users("hot")
	var cold := _users("cold")
	var drains := _users("drain")
	# the panel
	if _first("panel").is_empty():
		var near := _middle(HouseFixtures.of_kind(doc, "outlet")) if not HouseFixtures.of_kind(doc, "outlet").is_empty() else Vector2.ZERO
		var s := _spot(0, near, 1.4, {"types": UTILITY_ROOMS, "half": 0.4})
		if s.is_empty():
			s = _spot(0, near, 1.4, {"outer": true, "half": 0.4})
		if not s.is_empty():
			var pe := _put("panel", "supply:panel", 0, 1.4, s, Vector2.ZERO, {"circuits": []})
			notes.append("No panel was placed: one is assumed in the %s." % _where(pe))
	# a water heater
	var heater := _first("heater")
	if heater.is_empty() and not hot.is_empty():
		var near2 := _middle(hot)
		var s2 := _spot(0, near2, 1.4, {"types": UTILITY_ROOMS, "half": 0.35})
		if s2.is_empty():
			s2 = _spot(0, near2, 1.4, {"half": 0.35})
		if not s2.is_empty():
			heater = _put("heater", "supply:heater", 0, 1.4, s2, Vector2.ZERO, {"name": "Water heater"})
			notes.append("No water heater was placed: one is assumed on the %s wall. Put one in with the Furnish tool to choose its place." % _where(heater))
			if str(choice["heater"]) == "gas":
				var at := _free_at(0, str(s2["wall"]), str(s2["side"]), float(s2["at"]) + 0.3, 0.6)
				if not is_nan(at):
					_elems.append({"uid": "supply:heater", "need": "heater_gas", "label": "Water heater", "si": 0, "f": {
						"gas": _put("gas", "supply:heater_gas", 0, 0.6, {"wall": s2["wall"], "side": s2["side"], "at": at},
							Vector2.ZERO, {"name": "Water heater"})}})
	# water in
	if _first("entry").is_empty() and not cold.is_empty():
		var near3 := HouseFixtures.plan_point(doc, int(heater["storey"]), heater["fx"] as Dictionary) if not heater.is_empty() else _middle(cold)
		var s3 := _spot(0, near3, 0.5, {"outer": true, "types": UTILITY_ROOMS})
		if s3.is_empty() or float(s3["d"]) > 12.0:
			s3 = _spot(0, near3, 0.5, {"outer": true})
		if not s3.is_empty():
			var ee := _put("entry", "supply:entry", 0, 0.5, s3, Vector2.ZERO)
			notes.append("The water is assumed to come in by the %s." % _where(ee))
	# the stack, by the toilet that is nearest everything else
	if _first("stack").is_empty() and not drains.is_empty():
		var best := {}
		var bc := INF
		for e: Dictionary in drains:
			var q := HouseFixtures.plan_point(doc, int(e["storey"]), e["fx"] as Dictionary)
			var c := 0.0 if float((e["fx"] as Dictionary).get("size", 2.0)) >= 3.0 else 40.0
			for e2: Dictionary in drains:
				var q2 := HouseFixtures.plan_point(doc, int(e2["storey"]), e2["fx"] as Dictionary)
				c += (absf(q.x - q2.x) + absf(q.y - q2.y)) * float((e2["fx"] as Dictionary).get("size", 2.0))
			if c < bc - 1e-4:
				bc = c
				best = e
		var q0 := HouseFixtures.plan_point(doc, int(best["storey"]), best["fx"] as Dictionary)
		var s4 := _spot(0, q0, 0.3, {"half": 0.12})
		if not s4.is_empty():
			var se := _put("stack", "supply:stack", 0, 0.3, s4, Vector2.ZERO, {"size": 3.0})
			notes.append("The drains meet at a stack in the %s wall, vented through the roof." % _where(se))
	var stack := _first("stack")
	if not stack.is_empty() and not drains.is_empty():
		var ps := HouseFixtures.pose(doc, int(stack["storey"]), stack["fx"] as Dictionary)
		var cav: Vector3 = ps["cavity"]
		_put("roof_vent", "supply:roof_vent", HouseDoc.count(doc) - 1, 0.0, {}, Vector2(cav.x, cav.z))
	# gas in
	var gas := _users("gas")
	if _first("gas_entry").is_empty() and not gas.is_empty():
		var s5 := _spot(0, _middle(gas), 0.6, {"outer": true, "half": 0.2})
		if not s5.is_empty():
			var ge := _put("gas_entry", "supply:gas", 0, 0.6, s5, Vector2.ZERO)
			notes.append("The gas is assumed to come in by the %s." % _where(ge))


# --- circuits ------------------------------------------------------------------------------------

func _make_circuits() -> void:
	var pe := _first("panel")
	if pe.is_empty():
		return
	var want: Array = []        # [{akey, name, amps, volts, members}]
	var pools := {"counter": [], "bath": [], "laundry": []}
	var rooms: Array = []       # general outlets and the ones of tv, desk, lamps
	var taken := {}
	for el: Dictionary in _elems:
		var f: Dictionary = el["f"]
		var nd: Dictionary = NEEDS.get(str(el["need"]), {})
		if not nd.has("power"):
			continue
		var pw: Dictionary = nd["power"]
		var e: Dictionary = f.get("power", f.get("heater", f.get("furnace", {})))
		if e.is_empty():
			continue
		var fid := str((e["fx"] as Dictionary)["id"])
		if taken.has(fid) or str((e["fx"] as Dictionary).get("circuit", "")) != "":
			continue
		taken[fid] = true
		if bool(pw.get("own", false)):
			want.append({"akey": "own:%s" % str(el["uid"]), "name": str(el["label"]), "amps": float(pw["amps"]),
				"volts": float(pw.get("volts", 120.0)), "members": [e]})
		elif pools.has(str(pw.get("group", ""))):
			(pools[str(pw["group"])] as Array).append(e)
		else:
			rooms.append(e)
	var heater := _first("heater")
	if not heater.is_empty() and bool((heater["fx"] as Dictionary).get("auto", false)) \
			and not taken.has(str((heater["fx"] as Dictionary)["id"])) and str(choice["heater"]) == "electric":
		taken[str((heater["fx"] as Dictionary)["id"])] = true
		want.append({"akey": "own:heater", "name": "Water heater", "amps": 30.0, "volts": 240.0, "members": [heater]})
	# two counter circuits (NEC 210.11(C)(1)), turn about along the counter
	var counter: Array = pools["counter"]
	var ab := [[], []]
	for i in counter.size():
		(ab[i % 2] as Array).append(counter[i])
	for i in 2:
		if not (ab[i] as Array).is_empty():
			want.append({"akey": "counter:%d" % i, "name": "Kitchen counter %d" % (i + 1), "amps": 20.0, "members": ab[i]})
	if not (pools["bath"] as Array).is_empty():
		want.append({"akey": "bath", "name": "Bathrooms", "amps": 20.0, "members": pools["bath"]})
	if not (pools["laundry"] as Array).is_empty():
		want.append({"akey": "laundry", "name": "Laundry", "amps": 20.0, "members": pools["laundry"]})
	# the rest by room, the room nearest the last one next
	for fx_e: Dictionary in HouseFixtures.of_kind(doc, "outlet"):
		var fx: Dictionary = fx_e["fx"]
		if not taken.has(str(fx["id"])) and str(fx.get("circuit", "")) == "":
			rooms.append(fx_e)
	var garage: Array = []
	var house: Array = []
	for e: Dictionary in rooms:
		var sp := _space_at(int(e["storey"]), HouseFixtures.room_point(doc, int(e["storey"]), e["fx"] as Dictionary))
		if str(sp.get("type", "")) in ["garage", "workshop"]:
			garage.append(e)
		else:
			house.append(e)
	if not garage.is_empty():
		want.append({"akey": "garage", "name": "Garage", "amps": 20.0, "members": garage})
	want.append_array(_by_room(house, OUTLETS_PER_CIRCUIT, "room", "", pe))
	var sw: Array = []
	for k: String in ["switch", "light"]:
		for e: Dictionary in HouseFixtures.of_kind(doc, k):
			if str((e["fx"] as Dictionary).get("circuit", "")) == "":
				sw.append(e)
	want.append_array(_by_room(sw, LIGHTS_PER_CIRCUIT, "light", " lights", pe))
	# onto the panel
	var panel: Dictionary = pe["fx"]
	var pid := str(panel["id"])
	var cs: Array = panel.get("circuits", []) as Array
	var top := 0
	for c_v: Variant in cs:
		top = maxi(top, int(str((c_v as Dictionary)["id"]).get_slice(".", 1)))
	for k: String in _cids:
		if str(_cids[k]).begins_with(pid + "."):
			top = maxi(top, int(str(_cids[k]).get_slice(".", 1)))
	# What the player typed in the panel directory takes what it names first (F-061).
	var typed_for := _match_typed(cs, want)
	for i in want.size():
		var c: Dictionary = want[i]
		if typed_for.has(i):
			for e: Dictionary in c["members"]:
				(e["fx"] as Dictionary)["circuit"] = str(typed_for[i])
			continue
		var cid := str(_cids.get(str(c["akey"]), ""))
		if not cid.begins_with(pid + "."):
			top += 1
			cid = "%s.%d" % [pid, top]
		for e: Dictionary in c["members"]:
			(e["fx"] as Dictionary)["circuit"] = cid
		cs.append({"id": cid, "amps": float(c["amps"]), "name": str(c["name"]), "auto": true, "akey": str(c["akey"]),
			"volts": float(c.get("volts", 120.0))})
	panel["circuits"] = cs
	if panel.get("load_center") is Dictionary:
		panel["load_center"] = LoadCenter.sync_breakers(LoadCenter.normalize(panel["load_center"] as Dictionary), cs)
	var lc := LoadCenter.of(panel)
	var by_cid := {}
	for e: Dictionary in HouseFixtures.all(doc):
		var on := str((e["fx"] as Dictionary).get("circuit", ""))
		if on != "":
			var arr: Array = by_cid.get(on, [])
			arr.append(e)
			by_cid[on] = arr
	var idle: Array = []
	var no_room: Array = []
	for lane in cs.size():
		var c: Dictionary = cs[lane]
		var cid := str(c["id"])
		var mem: Array = by_cid.get(cid, [])
		if mem.is_empty():
			if not bool(c.get("auto", false)):
				idle.append(str(c.get("name", cid)))
			continue
		if LoadCenter.breaker_of(lc, cid).is_empty():
			no_room.append(str(c.get("name", cid)))
		_lay_circuit(pe, cid, mem, lane, float(c.get("amps", 15.0)), float(c.get("volts", 120.0)), lc)
	if not idle.is_empty():
		notes.append("Nothing in the house was found for %s: put in what it feeds, or name it after it." % ", ".join(PackedStringArray(idle)))
	if not no_room.is_empty():
		notes.append("No room on the panel for %s: its cable ends at the top of the box." % ", ".join(PackedStringArray(no_room)))
	var slots := 8
	for n: int in PANEL_SIZES:
		slots = n
		if n >= cs.size():
			break
	if slots > HouseFixtures.PANEL_CIRCUITS:
		panel["slots"] = slots


## Shares fixtures over circuits, room by room: [{akey, name, amps, members}].
func _by_room(es: Array, per: int, akey: String, suffix: String, pe: Dictionary) -> Array:
	var rooms := {}
	for e: Dictionary in es:
		var fx: Dictionary = e["fx"]
		var sp := _space_at(int(e["storey"]), HouseFixtures.room_point(doc, int(e["storey"]), fx))
		var key := str(sp.get("key", "%d:" % int(e["storey"])))
		if not rooms.has(key):
			rooms[key] = {"si": int(e["storey"]), "name": str(sp.get("name", "Hall")), "es": [],
				"p": sp.get("point", HouseFixtures.plan_point(doc, int(e["storey"]), fx))}
		(rooms[key]["es"] as Array).append(e)
	var left: Array = rooms.keys()
	left.sort()
	var at := HouseFixtures.plan_point(doc, int(pe["storey"]), pe["fx"] as Dictionary)
	var si := int(pe["storey"])
	var out: Array = []
	var cur: Array = []
	var names: Array = []
	while not left.is_empty():
		var best := ""
		var bd := INF
		for k: String in left:
			var r: Dictionary = rooms[k]
			var dist := at.distance_to(r["p"]) + absf(float(int(r["si"]) - si)) * 50.0
			if dist < bd - 1e-4:
				bd = dist
				best = k
		left.erase(best)
		var r: Dictionary = rooms[best]
		at = r["p"]
		si = int(r["si"])
		var mine: Array = r["es"]
		if not cur.is_empty() and cur.size() + mine.size() > per:
			out.append({"akey": "%s:%d" % [akey, out.size()], "name": _names(names) + suffix, "amps": 15.0, "members": cur})
			cur = []
			names = []
		# a room with more than a circuit's worth is shared over several
		var i := 0
		if suffix == "":
			while mine.size() - i > per:
				out.append({"akey": "%s:%d" % [akey, out.size()], "name": str(r["name"]), "amps": 15.0, "members": mine.slice(i, i + per)})
				i += per
		cur.append_array(mine.slice(i))
		names.append(str(r["name"]))
	if not cur.is_empty():
		out.append({"akey": "%s:%d" % [akey, out.size()], "name": _names(names) + suffix, "amps": 15.0, "members": cur})
	return out


static func _names(names: Array) -> String:
	var cnt := {}
	for n: String in names:
		cnt[n] = int(cnt.get(n, 0)) + 1
	var out: Array = []
	for n: String in cnt:
		out.append("%s ×%d" % [n, int(cnt[n])] if int(cnt[n]) > 1 else n)
	var s := ", ".join(PackedStringArray(out.slice(0, 3)))
	if out.size() > 3:
		s += " and more"
	return s.substr(0, 1).to_upper() + s.substr(1)


# --- cables ----------------------------------------------------------------------------------------

func _term(e: Dictionary) -> Dictionary:
	var fx: Dictionary = e["fx"]
	var ps := HouseFixtures.pose(doc, int(e["storey"]), fx)
	return {"storey": int(e["storey"]), "cav": ps["cavity"], "pos": ps["pos"], "mount": ps["mount"],
		"wall": str(fx.get("wall", "")), "at": float(fx.get("at", 0.0))}


## A terminal moved along its wall (a panel's knockouts, a heater's two pipes).
func _shifted(t: Dictionary, du: float, dy: float) -> Dictionary:
	var out := t.duplicate()
	var d := Vector3(0.0, dy, 0.0)
	if str(t["wall"]) != "":
		var dir: Vector2 = _wall(int(t["storey"]), str(t["wall"]))["dir"]
		d += Vector3(dir.x, 0.0, dir.y) * du
		out["at"] = float(t["at"]) + du
	else:
		d.x += du
	out["cav"] = (t["cav"] as Vector3) + d
	out["pos"] = (t["pos"] as Vector3) + d
	return out


func _level(svc: String, lane: int = 0) -> void:
	router.dy_under = float(DY[svc]) + (-0.14 if _slab else 0.0) + float(lane % 8) * 0.006
	router.dy_mid = float(DY[svc]) * 0.6
	router.dy_attic = float(lane % 16) * 0.014


## One circuit's cables: from the panel to the nearest box, and on from whichever box is
## nearest the next. Lights hang off their switch.
func _lay_circuit(pe: Dictionary, cid: String, members: Array, lane: int, amps: float, volts: float,
		lc: Dictionary = {}) -> void:
	_level("power", lane)
	var home := _home_for(pe, lc, cid, lane)
	var boxes: Array = []
	var lights: Array = []
	for e: Dictionary in members:
		if str((e["fx"] as Dictionary)["kind"]) == "light":
			lights.append(e)
		else:
			boxes.append({"id": str((e["fx"] as Dictionary)["id"]), "t": _term(e)})
	# `feed` is what powers a box on the graph: a switch box passes its power on before the switch
	var done: Array = [{"id": "", "t": home, "feed": ""}]
	while not boxes.is_empty():
		var ba := 0
		var bb := 0
		var bd := INF
		for i in done.size():
			for j in boxes.size():
				var d := _apart(done[i]["t"], boxes[j]["t"])
				if d < bd - 1e-4:
					bd = d
					ba = i
					bb = j
		var b: Dictionary = boxes.pop_at(bb)
		b["feed"] = str(b["id"]) if _kind(str(b["id"])) == "outlet" else str(done[ba]["feed"])
		_cable(str(done[ba]["feed"]), done[ba]["t"], b, cid, amps, volts)
		if done.size() == 1 and str(done[0]["id"]) == "":
			done.clear()                  # one cable leaves the panel per circuit
		done.append(b)
	var by_switch := {}
	for e: Dictionary in lights:
		var s := str((e["fx"] as Dictionary).get("switch", ""))
		var arr: Array = by_switch.get(s, [])
		arr.append(e)
		by_switch[s] = arr
	for s: String in by_switch:
		var se := HouseFixtures.find(doc, s)
		var from: Array = [_term(se)] if not se.is_empty() else [home]
		var ls: Array = by_switch[s]
		while not ls.is_empty():
			var ia := 0
			var ib := 0
			var dd := INF
			for i in from.size():
				for j in ls.size():
					var d := _apart(from[i], _term(ls[j]))
					if d < dd - 1e-4:
						dd = d
						ia = i
						ib = j
			var e: Dictionary = ls.pop_at(ib)
			var b := {"id": str((e["fx"] as Dictionary)["id"]), "t": _term(e)}
			_cable(s, from[ia], b, cid, amps, volts)
			from.append(b["t"])


static func _apart(a: Dictionary, b: Dictionary) -> float:
	var d: Vector3 = (a["cav"] as Vector3) - (b["cav"] as Vector3)
	var m := absf(d.x) + absf(d.y) + absf(d.z) + absf(float(int(a["storey"]) - int(b["storey"]))) * 3.0
	return m + (0.0 if str(a["wall"]) == str(b["wall"]) and str(a["wall"]) != "" else 4.0)


func _kind(fid: String) -> String:
	return str((HouseFixtures.find(doc, fid).get("fx", {}) as Dictionary).get("kind", ""))


## `src`: the fixture that powers the box ("" = the panel). The cable itself may come
## from a nearer box.
func _cable(src: String, a: Dictionary, b: Dictionary, cid: String, amps: float, volts: float) -> void:
	var r := router.route(a, b["t"])
	var path: PackedVector3Array = r["path"]
	if a.has("lead"):                   # a home run starts on its breaker's lug, inside the box
		var full: PackedVector3Array = (a["lead"] as PackedVector3Array).duplicate()
		full.append_array(path)
		path = full
	_add_run({"key": "%s>%s" % [src if src != "" else cid, str(b["id"])], "svc": "power", "from": src, "to": str(b["id"]),
		"circuit": cid, "amps": amps, "volts": volts, "awg": int(AWG.get(int(amps), 12))}, path)


## Where a circuit's home run leaves the panel: up its own line in the gutter from its
## breaker's lug, out through the top of the box into the wall (LoadCenter.landing).
## `lead` = the points inside the box, lug first. A circuit with no breaker (a full
## panel) leaves from beside the box as before.
func _home_for(pe: Dictionary, lc: Dictionary, cid: String, lane: int) -> Dictionary:
	var b := LoadCenter.breaker_of(lc, cid) if not lc.is_empty() else {}
	return _home_at(pe, lc, b, lane)


## The same from one breaker `b` ({} = beside the box).
func _home_at(pe: Dictionary, lc: Dictionary, b: Dictionary, lane: int) -> Dictionary:
	var t := _term(pe)
	if b.is_empty():
		return _shifted(t, (float(lane % 12) - 5.5) * 0.026, 0.2)
	var ps := HouseFixtures.pose(doc, int(pe["storey"]), pe["fx"] as Dictionary)
	var fr := LoadCenter.frame_of(lc, ps)
	var cav: Vector3 = ps["cavity"]
	var wall_z := (cav - (fr["o"] as Vector3)).dot(fr["out"] as Vector3)
	var pts := PackedVector3Array()
	for p: Vector3 in LoadCenter.landing(lc, b, wall_z):
		pts.append(LoadCenter.to_house(fr, p))
	var exit := pts[pts.size() - 1]
	var out := t.duplicate()
	var d := exit - (t["cav"] as Vector3)
	if str(t["wall"]) != "":
		var dir: Vector2 = _wall(int(t["storey"]), str(t["wall"]))["dir"]
		out["at"] = float(t["at"]) + d.dot(Vector3(dir.x, 0.0, dir.y))
	out["cav"] = exit
	out["pos"] = exit
	out["lead"] = pts.slice(0, pts.size() - 1)
	return out


## The backup power gear's cables (F-061 P3a): the service from the
## meter into the top of the panel, the generator inlet to the transfer switch (or to the
## panel's generator breaker under an interlock) and the transfer switch on to the panel.
## Their runs carry `backup` and no circuit.
func _backup_runs() -> void:
	var pe := _first("panel")
	var meter := _first("meter")
	var inlet := _first("gen_inlet")
	var ts := _first("transfer_switch")
	var bat := _first("home_battery")
	if pe.is_empty():
		if not meter.is_empty() or not inlet.is_empty():
			notes.append("The meter and inlet have no panel to feed: put one in.")
		return
	var pid := str((pe["fx"] as Dictionary)["id"])
	var lc := LoadCenter.of(pe["fx"] as Dictionary)
	_level("power", 15)
	if not meter.is_empty():
		_backup_cable(meter, pe, _shifted(_term(pe), 0.0, 0.24), "%s>%s" % [str((meter["fx"] as Dictionary)["id"]), pid],
			100.0, 3)
	if not bat.is_empty():
		# the battery's inverter feeds the panel's backed-up circuits through its own breaker
		var bid := str((bat["fx"] as Dictionary)["id"])
		_backup_cable(bat, pe, _shifted(_term(pe), -0.08, 0.2), "%s>%s" % [bid, pid], 30.0, 10)
	if inlet.is_empty():
		return
	var iid := str((inlet["fx"] as Dictionary)["id"])
	var kind := str(((doc.get(HouseBackupParts.KEY, {}) as Dictionary).get("transfer", {}) as Dictionary).get("kind", "none"))
	if not ts.is_empty():
		var tid := str((ts["fx"] as Dictionary)["id"])
		_backup_cable(inlet, ts, _term(ts), "%s>%s" % [iid, tid], 30.0, 10)
		_backup_cable(ts, pe, _shifted(_term(pe), 0.08, 0.2), "%s>%s" % [tid, pid], 30.0, 10)
		return
	var gen: Dictionary = {}
	for b: Dictionary in lc.get("breakers", []):
		if str(b.get("role", "")) == "gen_in":
			gen = b
	if kind == "interlock" and gen.is_empty():
		notes.append("The interlock has no generator breaker in the panel.")
	_backup_cable(inlet, pe, _home_at(pe, lc, gen, 14), "%s>%s" % [iid, pid], 30.0, 10)


func _backup_cable(a: Dictionary, b: Dictionary, b_t: Dictionary, key: String, amps: float, awg: int) -> void:
	var a_t := _term(a)
	var r := router.route(b_t, a_t)
	var path: PackedVector3Array = r["path"]
	if b_t.has("lead"):
		var full: PackedVector3Array = (b_t["lead"] as PackedVector3Array).duplicate()
		full.append_array(path)
		path = full
	path.reverse()
	_add_run({"key": "backup:" + key, "svc": "power", "from": str((a["fx"] as Dictionary)["id"]),
		"to": str((b["fx"] as Dictionary)["id"]), "circuit": "", "amps": amps, "volts": 240.0, "awg": awg,
		"backup": true}, path)


const MATCH_SKIP := ["circuit", "the", "and", "more", "plug", "plugs", "outlet", "outlets", "breaker", "room"]
## Words a directory uses for what the house calls otherwise.
const MATCH_SAME := {"refrigerator": "fridge", "range": "stove", "oven": "stove", "cooktop": "stove",
	"washer": "laundry", "dryer": "laundry", "bath": "bathroom", "lighting": "light", "lamp": "light",
	"hvac": "furnace", "boiler": "furnace"}


## Words of a circuit's name (or what it feeds): letters of 3 and up, and numbers, a
## plural's "s" dropped ("Bedrooms" is "bedroom").
static func _words(s: String) -> Dictionary:
	var clean := ""
	for ch in s.to_lower():
		clean += ch if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") else " "
	var out := {}
	for w0: String in clean.split(" ", false):
		var w := w0.substr(0, w0.length() - 1) if w0.length() > 4 and w0.ends_with("s") and not w0.ends_with("ss") else w0
		if (w.length() >= 3 or w.is_valid_int()) and not MATCH_SKIP.has(w):
			out[str(MATCH_SAME.get(w, w))] = true
	return out


## Which wanted circuit goes on which circuit the player typed: {want index: circuit id}.
## A name mostly found in the house circuit's first, best first, one each; then a typed
## circuit whose name and feeds cover the house circuit's name.
## 240 V only with 240 V. Typed circuits are never renamed or taken away.
func _match_typed(cs: Array, want: Array) -> Dictionary:
	var pairs: Array = []      # [tier, score, want i, typed j]
	for j in cs.size():
		var tc: Dictionary = cs[j]
		if bool(tc.get("auto", false)):
			continue
		var tn := _words(str(tc.get("name", "")))
		var tf := _words(str(tc.get("feeds", "")))
		if tn.is_empty() and tf.is_empty():
			continue
		var t240 := float(tc.get("volts", 120.0)) > 200.0
		for i in want.size():
			var wc: Dictionary = want[i]
			if (float(wc.get("volts", 120.0)) > 200.0) != t240:
				continue
			var ww := _words(str(wc["name"]))
			if ww.is_empty():
				continue
			var by_name := 0
			var by_feeds := 0
			for w: String in ww:
				if tn.has(w):
					by_name += 1
				elif tf.has(w):
					by_feeds += 1
			# most of the typed name is in the house's: "Lights" for "Kitchen, Bathroom lights"
			var sn := float(by_name) / float(maxi(tn.size(), 1))
			if by_name > 0 and sn >= 0.5:
				pairs.append([0, sn + float(by_name) / float(ww.size()) * 0.01, i, j])
			elif by_name + by_feeds == ww.size():
				pairs.append([1, float(by_name + by_feeds) / float(maxi(tn.size() + tf.size(), 1)), i, j])
	pairs.sort_custom(func(a: Array, b: Array) -> bool:
		if int(a[0]) != int(b[0]):
			return int(a[0]) < int(b[0])
		if absf(float(a[1]) - float(b[1])) > 1e-6:
			return float(a[1]) > float(b[1])
		return int(a[2]) * 1000 + int(a[3]) < int(b[2]) * 1000 + int(b[3]))
	var out := {}
	var used := {}
	for p: Array in pairs:
		if out.has(int(p[2])) or used.has(int(p[3])):
			continue
		out[int(p[2])] = str((cs[int(p[3])] as Dictionary)["id"])
		used[int(p[3])] = true
	return out


func _add_run(r: Dictionary, path: PackedVector3Array) -> void:
	var arr: Array = []
	for p: Vector3 in path:
		arr.append([snappedf(p.x, 0.001), snappedf(p.y, 0.001), snappedf(p.z, 0.001)])
	r["path"] = arr
	_runs.append(r)


# --- pipes -----------------------------------------------------------------------------------------

func _lay_pipes() -> void:
	var entry := _first("entry")
	var heater := _first("heater")
	var cold := _users("cold")
	if not entry.is_empty() and not cold.is_empty():
		var ts := _terms(cold)
		if not heater.is_empty():
			ts.append({"id": str((heater["fx"] as Dictionary)["id"]), "t": _shifted(_term(heater), -0.1, -0.3), "size": 0.75})
		_supply("cold", str((entry["fx"] as Dictionary)["id"]), _term(entry), ts, 0.75, 0.5)
	var hot := _users("hot")
	if not heater.is_empty() and not hot.is_empty():
		_supply("hot", str((heater["fx"] as Dictionary)["id"]), _shifted(_term(heater), 0.1, -0.3), _terms(hot), 0.75, 0.5)
	var ge := _first("gas_entry")
	var gas := _users("gas")
	if not ge.is_empty() and not gas.is_empty():
		_supply("gas", str((ge["fx"] as Dictionary)["id"]), _term(ge), _terms(gas), 0.75, GAS_IN)
	var stack := _first("stack")
	if stack.is_empty():
		return
	_drains(stack)
	_vents(stack)


func _terms(es: Array) -> Array:
	var out: Array = []
	for e: Dictionary in es:
		out.append({"id": str((e["fx"] as Dictionary)["id"]), "t": _term(e), "size": float((e["fx"] as Dictionary).get("size", 0.0))})
	return out


func _near_first(root: Dictionary, ts: Array) -> void:
	ts.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da := _flat(root, a["t"])
		var db := _flat(root, b["t"])
		return da < db - 1e-4 or (absf(da - db) <= 1e-4 and str(a["id"]) < str(b["id"])))


static func _flat(a: Dictionary, b: Dictionary) -> float:
	var d: Vector3 = (a["cav"] as Vector3) - (b["cav"] as Vector3)
	return absf(d.x) + absf(d.z)


## Water or gas: a tree from where it comes in, each tap teeing off the nearest pipe.
func _supply(svc: String, from: String, root: Dictionary, ts: Array, trunk: float, branch: float) -> void:
	_level(svc)
	_near_first(root, ts)
	var tr := router.tree(root, 0)
	var fed := {}
	var made: Array = []
	for t: Dictionary in ts:
		var j := router.join(tr, t["t"])
		made.append({"id": t["id"], "j": j, "t": t["t"], "size": maxf(float(t["size"]), 0.0)})
		var on := int(j["on"])
		while on >= 0:                     # every pipe upstream of a tee feeds more than its own tap
			fed[on] = int(fed.get(on, 0)) + 1
			on = int((made[on]["j"] as Dictionary)["on"])
	for i in made.size():
		var m: Dictionary = made[i]
		var path: PackedVector3Array = ((m["j"] as Dictionary)["path"] as PackedVector3Array).duplicate()
		path.insert(0, (m["t"] as Dictionary)["pos"])
		if int((m["j"] as Dictionary)["on"]) < 0 and path[path.size() - 1].distance_to(root["cav"]) < 0.01:
			path.append(root["pos"])
		path.reverse()
		var sz := maxf(trunk if int(fed.get(i, 0)) >= 2 else branch, float(m["size"]))
		_add_run({"key": "%s:%s" % [svc, str(m["id"])], "svc": svc, "from": from, "to": str(m["id"]), "size": sz,
			"tee": "a" if int((m["j"] as Dictionary)["on"]) >= 0 else ""}, HouseRunRouter.clean(path))


func _drains(stack: Dictionary) -> void:
	_level("drain")
	var root := _term(stack)
	var ts := _terms(_users("drain"))
	for e: Dictionary in HouseFixtures.of_kind(doc, "drain"):      # the player's own floor drains too
		if not bool((e["fx"] as Dictionary).get("auto", false)):
			ts.append_array(_terms([e]))
	if ts.is_empty():
		return
	_near_first(root, ts)
	var tr := router.tree(root, 0)
	var joins: Array = []
	for t: Dictionary in ts:
		joins.append(router.join(tr, t["t"]))
	var size: Array = []
	for t: Dictionary in ts:
		size.append(maxf(float(t["size"]), 1.5))
	for i in range(ts.size() - 1, -1, -1):           # a drain is never smaller than what runs into it
		var on := int((joins[i] as Dictionary)["on"])
		if on >= 0:
			size[on] = maxf(float(size[on]), float(size[i]))
	var f := HouseRunRouter.fall(tr["runs"], joins, HouseZones.DRAIN_DESIGN, router.plane_y(0))
	var sid := str((stack["fx"] as Dictionary)["id"])
	for i in ts.size():
		var path: PackedVector3Array = ((f["runs"] as Array)[i] as PackedVector3Array).duplicate()
		path.insert(0, ((ts[i] as Dictionary)["t"] as Dictionary)["pos"])
		_add_run({"key": "drain:%s" % str(ts[i]["id"]), "svc": "drain", "from": str(ts[i]["id"]), "to": sid, "size": size[i],
			"tee": "b" if int((joins[i] as Dictionary)["on"]) >= 0 else ""}, HouseRunRouter.clean(path))


## The stack's own vent through the roof, and one from each sink's wall drain up
## the wall and across the attic to it.
func _vents(stack: Dictionary) -> void:
	var rv := _first("roof_vent")
	if rv.is_empty():
		return
	_level("vent")
	router.dy_attic = 0.16
	var top := router.attic()
	var st := _term(stack)
	var q := Vector2((st["cav"] as Vector3).x, (st["cav"] as Vector3).z)
	var ry := HouseDoc.ceiling_y(doc, HouseDoc.count(doc) - 1) + 1.0
	if _roof_y.is_valid():
		var y: float = _roof_y.call(q)
		if is_finite(y):
			ry = y + 0.35
	var root := {"storey": HouseDoc.count(doc) - 1, "cav": Vector3(q.x, maxf(ry, router.plane_y(top) + 0.1), q.y), "mount": "ceiling", "wall": ""}
	var tr := router.tree(root, top)
	var rid := str((rv["fx"] as Dictionary)["id"])
	var ts: Array = [{"id": str((stack["fx"] as Dictionary)["id"]), "t": st, "size": 3.0}]
	var rooms := {str(_space_at(int(stack["storey"]), HouseFixtures.room_point(doc, int(stack["storey"]), stack["fx"] as Dictionary)).get("key", "")): true}
	var more: Array = []
	for e: Dictionary in _users("drain"):
		var fx: Dictionary = e["fx"]
		if str(fx.get("wall", "")) == "":
			continue
		var key := str(_space_at(int(e["storey"]), HouseFixtures.room_point(doc, int(e["storey"]), fx)).get("key", ""))
		if not rooms.has(key):
			rooms[key] = true
			more.append_array(_terms([e]))
	_near_first(st, more)
	for t: Dictionary in more:
		t["size"] = 1.5
		ts.append(t)
	for t: Dictionary in ts:
		var j := router.join(tr, t["t"])
		_add_run({"key": "vent:%s" % str(t["id"]), "svc": "vent", "from": str(t["id"]), "to": rid, "size": t["size"],
			"tee": "b" if int(j["on"]) >= 0 else ""}, j["path"])
