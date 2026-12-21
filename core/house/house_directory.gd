class_name HouseDirectory
extends RefCounted

## The panel directory the player types in (F-061 P1): one row per breaker, as on the
## label inside a panel door. Pure: `rows_of` reads a panel fixture into rows, `apply`
## turns edited rows back into the panel's `circuits` and `load_center`, `sample` is a
## made-up directory to start from.
##
## A row: {space, half "" | "a" | "b", poles 1 | 2, amps, name, feeds, backup, circuit, auto}.
## `circuit` is the circuit id the row was read from ("" = a new one). A row with no
## name and no amps is an empty space; amps and no name is a spare breaker.
##
## Rules kept: an existing circuit keeps its id and its place in `panel.circuits` (the
## graph's `circuit_k` order); new circuits go on the end; a circuit whose row went is
## listed in `removed` for the caller to take out (its fixtures lose their circuit).

const AMPS := [15.0, 20.0, 30.0, 40.0, 50.0, 60.0]


static func rows_of(panel_fx: Dictionary) -> Array:
	var lc := LoadCenter.of(panel_fx)
	var by_id := {}
	for c_v: Variant in panel_fx.get("circuits", []):
		by_id[str((c_v as Dictionary)["id"])] = c_v
	var out: Array = []
	for b: Dictionary in lc.get("breakers", []):
		var c: Dictionary = by_id.get(str(b.get("circuit", "")), {}) as Dictionary
		out.append({"space": int(b["space"]), "half": str(b.get("half", "")), "poles": int(b.get("poles", 1)),
			"amps": float(c.get("amps", b.get("amps", 15.0))) if not c.is_empty() else float(b.get("amps", 15.0)),
			"name": str(c.get("name", b.get("label", ""))) if not c.is_empty() else str(b.get("label", "")),
			"feeds": str(c.get("feeds", "")), "backup": bool(b.get("backup", false)),
			"circuit": str(c.get("id", "")), "auto": bool(c.get("auto", false)), "role": str(b.get("role", "branch"))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["space"]) != int(b["space"]):
			return int(a["space"]) < int(b["space"])
		return str(a["half"]) < str(b["half"]))
	return out


## The box settings the directory shows: {spaces, main_a, tandem_ok, make, mount}.
static func box_of(panel_fx: Dictionary) -> Dictionary:
	var lc := LoadCenter.of(panel_fx)
	return {"spaces": int(lc["spaces"]), "main_a": float(lc["main_a"]), "tandem_ok": lc["tandem_ok"],
		"make": str(lc["make"]), "mount": str(lc["mount"]), "source": str(lc["source"])}


static func _blank(row: Dictionary) -> bool:
	return str(row.get("name", "")).strip_edges() == "" and float(row.get("amps", 0.0)) <= 0.0 \
		and str(row.get("role", "branch")) != "gen_in"


## Edited rows -> {circuits, load_center, removed, issues}. `source` "typed" | "sample".
static func apply(panel_fx: Dictionary, rows: Array, box: Dictionary, source: String = "typed") -> Dictionary:
	var pid := str(panel_fx.get("id", "f0"))
	var old: Array = panel_fx.get("circuits", []) as Array
	var old_by := {}
	var top := 0
	for c_v: Variant in old:
		var c: Dictionary = c_v
		old_by[str(c["id"])] = c
		top = maxi(top, int(str(c["id"]).get_slice(".", 1)))
	var lc := LoadCenter.normalize({"v": LoadCenter.VERSION, "source": source if source in LoadCenter.SOURCES else "typed",
		"make": str(box.get("make", "")), "mount": str(box.get("mount", "flush")),
		"spaces": int(box.get("spaces", 20)), "main_a": float(box.get("main_a", 100.0)),
		"bus_a": float(box.get("bus_a", box.get("main_a", 100.0))), "tandem_ok": box.get("tandem_ok", "all"),
		"breakers": []})
	lc["box_mm"] = (panel_fx.get("load_center", {}) as Dictionary).get("box_mm", LoadCenter.box_mm_for(int(lc["spaces"]))) \
		if panel_fx.get("load_center") is Dictionary else LoadCenter.box_mm_for(int(lc["spaces"]))
	lc = LoadCenter.normalize(lc)
	var kept := {}          # circuit id -> the new circuit dict
	var added: Array = []
	for r_v: Variant in rows:
		var r: Dictionary = r_v
		if _blank(r):
			continue
		var name := str(r.get("name", "")).strip_edges()
		var amps := maxf(float(r.get("amps", 15.0)), 0.0)
		var poles := 2 if int(r.get("poles", 1)) == 2 else 1
		var role := str(r.get("role", "branch"))
		var cid := ""
		if role != "gen_in" and name != "":
			cid = str(r.get("circuit", ""))
			if cid == "" or not old_by.has(cid) or kept.has(cid):
				top += 1
				cid = "%s.%d" % [pid, top]
			var c: Dictionary = (old_by.get(cid, {}) as Dictionary).duplicate(true)
			var was_auto := bool(c.get("auto", false))
			var changed := c.is_empty() or str(c.get("name", "")) != name or absf(float(c.get("amps", 0.0)) - amps) > 0.01
			c["id"] = cid
			c["name"] = name
			c["amps"] = amps
			c["volts"] = 240.0 if poles == 2 else 120.0
			var feeds := str(r.get("feeds", "")).strip_edges()
			if feeds != "":
				c["feeds"] = feeds
			else:
				c.erase("feeds")
			if was_auto and changed:      # an automatic circuit the player renamed is theirs now
				c.erase("auto")
				c.erase("akey")
			kept[cid] = c
			if not old_by.has(cid):
				added.append(cid)
		elif role != "gen_in":
			role = "spare"
		(lc["breakers"] as Array).append({"space": int(r.get("space", 1)), "poles": poles, "half": str(r.get("half", "")),
			"amps": amps, "kind": "std", "role": role, "circuit": cid, "label": name, "backup": bool(r.get("backup", false))})
	lc = LoadCenter.normalize(lc)
	var circuits: Array = []
	var removed: Array = []
	for c_v: Variant in old:
		var cid := str((c_v as Dictionary)["id"])
		if kept.has(cid):
			circuits.append(kept[cid])
		else:
			removed.append(cid)
	for cid: String in added:
		circuits.append(kept[cid])
	return {"circuits": circuits, "load_center": lc, "removed": removed, "issues": LoadCenter.check(lc, circuits)}


## Writes an `apply` result into the panel fixture of `doc`: the removed circuits taken
## off their fixtures first. The caller holds the undo step.
static func write(doc: Dictionary, panel_id: String, res: Dictionary) -> bool:
	var pe := HouseFixtures.find(doc, panel_id)
	if pe.is_empty():
		return false
	var panel: Dictionary = pe["fx"]
	for cid: String in res.get("removed", []):
		for e: Dictionary in HouseFixtures.all(doc):
			if str((e["fx"] as Dictionary).get("circuit", "")) == cid:
				(e["fx"] as Dictionary).erase("circuit")
	panel["circuits"] = (res["circuits"] as Array).duplicate(true)
	panel["load_center"] = (res["load_center"] as Dictionary).duplicate(true)
	panel.erase("slots")
	return true


## A made-up directory for a 100 A 20-space panel, to start from (clearly a sample).
static func sample() -> Dictionary:
	var rows: Array = []
	var list := [
		[1, 1, 20.0, "Kitchen counter 1", "kitchen", false], [2, 1, 20.0, "Kitchen counter 2", "kitchen", false],
		[3, 1, 20.0, "Refrigerator", "kitchen", true], [4, 1, 15.0, "Dishwasher", "kitchen", false],
		[5, 1, 20.0, "Bathrooms", "bath", false], [6, 1, 20.0, "Laundry", "laundry", false],
		[7, 1, 15.0, "Furnace", "furnace", true], [8, 1, 15.0, "Living room", "living", false],
		[9, 1, 15.0, "Bedrooms", "bedroom", false], [10, 1, 15.0, "Lights", "lights", true],
		[11, 1, 20.0, "Garage", "garage", false], [12, 1, 20.0, "Microwave", "kitchen", false],
		[13, 2, 30.0, "Dryer", "laundry", false], [14, 2, 40.0, "Range", "kitchen", false],
		[17, 1, 15.0, "Outside", "outside", false], [18, 1, 15.0, "Smoke alarms", "", true],
		[19, 1, 20.0, "", "", false]]
	for e: Array in list:
		rows.append({"space": e[0], "half": "", "poles": e[1], "amps": e[2], "name": e[3], "feeds": e[4],
			"backup": e[5], "circuit": "", "auto": false, "role": "branch"})
	return {"rows": rows, "box": {"spaces": 20, "main_a": 100.0, "tandem_ok": "all", "make": "Sample (made up)", "mount": "flush"}}
