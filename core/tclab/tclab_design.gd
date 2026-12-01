class_name TcDesign
extends RefCounted

## THE solved TC design every reader uses (modal, builder, exports):
## `solve(spec)` → {spec (resolved), res (TcAssembly.solve), bom, checks,
## stats, clashes}. Cached by TcSpec.key_of (a small LRU); a mid-drag call
## can use `solve_transient` to skip the cache.

const CACHE_MAX := 24

static var _cache: Dictionary = {}
static var _order: Array = []
static var misses := 0


static func solve(spec: Dictionary) -> Dictionary:
	var key := TcSpec.key_of(spec)
	if _cache.has(key):
		_order.erase(key)
		_order.append(key)
		return _cache[key]
	misses += 1
	var d := solve_transient(spec)
	_cache[key] = d
	_order.append(key)
	while _order.size() > CACHE_MAX:
		_cache.erase(_order.pop_front())
	return d


static func clear_cache() -> void:
	_cache.clear()
	_order.clear()


static func solve_transient(spec: Dictionary) -> Dictionary:
	var s := TcSpec.resolve(spec)
	var res := TcAssembly.solve(s)
	var clashes := TcAssembly.clashes(res)
	var bom := TcBom.compute(s, res)
	var d := {"spec": s, "res": res, "bom": bom, "clashes": clashes}
	d["checks"] = _checks(s, res, clashes)
	d["stats"] = _stats(res, bom)
	return d


static func _stats(res: Dictionary, bom: Dictionary) -> Dictionary:
	var bb := AABB()
	var first := true
	for id in res.get("order", []):
		var pd: Dictionary = res["parts"].get(id, {})
		if pd.is_empty():
			continue
		var b: AABB = (pd["built"] as Dictionary)["bounds"]
		var xf: Transform3D = pd["xf"]
		var wb := xf * b
		bb = wb if first else bb.merge(wb)
		first = false
	return {"bounds_mm": bb, "mass_kg": float(bom["mass_kg"]), "volume_l": float(bom["volume_l"]),
		"parts": (res.get("order", []) as Array).size(), "joints": (res.get("joints", []) as Array).size(),
		"open_ports": (res.get("open", []) as Array).size()}


## Flow-path rules that are LINKS in the process model (TcFlowPaths).
const LINK_RULES := ["valve", "valve3", "cvalve", "check", "relief", "pump"]


## {level error | warn | info, text, why, ids (part ids to show)}.
static func _checks(s: Dictionary, res: Dictionary, clashes: Array) -> Array:
	var out: Array = []
	for jd in res.get("joints", []):
		var pa: String = TcAssembly.split_ref(str(jd["a"]))[0]
		var pb: String = TcAssembly.split_ref(str(jd["b"]))[0]
		if not bool(jd["ok"]):
			out.append({"level": "error", "text": I18n.f("These two ends cannot be joined: {why}.", {"why": str(jd["why"])}),
				"why": "Clamp faces only seal on a face of the same clamp size; threads only on their own size.",
				"ids": [pa, pb]})
		elif bool(jd["closing"]) and (float(jd["err_mm"]) > TcAssembly.CLOSE_OK_MM or float(jd["err_deg"]) > TcAssembly.CLOSE_OK_DEG):
			out.append({"level": "warn",
				"text": I18n.f("A loop does not close: the faces miss by {err_mm} mm and {err_deg}°.", {"err_mm": "%.1f" % float(jd["err_mm"]), "err_deg": "%.1f" % float(jd["err_deg"])}),
				"why": "A run that comes back on itself has to meet exactly or it will not clamp up. Tick Fit length on a spool in the loop, or change a part.",
				"ids": [pa, pb]})
	var names := {}
	for id in res.get("order", []):
		names[id] = str(res["parts"][id]["built"]["label"])
	for c in clashes:
		out.append({"level": "warn", "text": I18n.f("{c} runs into {c_2} ({c_3} mm).", {"c": names.get(c[0], c[0]), "c_2": names.get(c[1], c[1]), "c_3": "%.0f" % float(c[2])}),
			"why": "Two parts take the same space. Turn one (its joint's roll), or move the run.",
			"ids": [c[0], c[1]]})
	var bar := float(s.get("design_bar", 0.0))
	if bar > 0.0:
		var low := INF
		var low_j := {}
		for jd in res.get("joints", []):
			if str(jd["kind"]) != "tc":
				continue
			var r := TcStandards.clamp_rating_bar(str(jd["clamp"]), str(jd["size"]))
			if r < low:
				low = r
				low_j = jd
		if not low_j.is_empty() and low < bar:
			out.append({"level": "error", "text": I18n.f("The {size} clamps are rated about {low} bar, under the {bar} bar design pressure.", {"size": TcStandards.size_label(str(low_j["size"])), "low": "%.0f" % low, "bar": "%.1f" % bar}),
				"why": "Clamp ratings fall with size and temperature (these are typical figures — check the clamp's own sheet). Use bolted high-pressure clamps or lower the pressure.",
				"ids": [TcAssembly.split_ref(str(low_j["a"]))[0]]})
	var tc := float(s.get("design_c", 0.0))
	if tc != 0.0:
		for jd in res.get("joints", []):
			if str(jd["kind"]) != "tc":
				continue
			var g: Dictionary = TcStandards.GASKETS[str(jd["gasket"])]
			if tc > float(g["t_max_c"]) or tc < float(g["t_min_c"]):
				out.append({"level": "warn", "text": I18n.f("{label} gaskets are good for {t_min_c} to {t_max_c} °C, not {tc} °C.", {"label": str(g["label"]), "t_min_c": "%.0f" % float(g["t_min_c"]), "t_max_c": "%.0f" % float(g["t_max_c"]), "tc": "%.0f" % tc}),
					"why": "Typical ranges — PTFE or silicone take steam and hot vapour.",
					"ids": [TcAssembly.split_ref(str(jd["a"]))[0]]})
				break
	# A pump and a valve (or two valves) clamped face to face: the process
	# model needs a length of pipe between them.
	var type_of := {}
	for pt in s.get("parts", []):
		type_of[str(pt.get("id", ""))] = str(pt.get("type", ""))
	for jd2 in s.get("joints", []):
		var pa := str(TcAssembly.split_ref(str(jd2["a"]))[0])
		var pb := str(TcAssembly.split_ref(str(jd2["b"]))[0])
		var la := str(TcFlowPaths.TYPE_RULES.get(str(type_of.get(pa, "")), ""))
		var lb := str(TcFlowPaths.TYPE_RULES.get(str(type_of.get(pb, "")), ""))
		if la in LINK_RULES and lb in LINK_RULES and not str(jd2["a"]).ends_with(":stem") and not str(jd2["b"]).ends_with(":stem"):
			out.append({"level": "warn", "text": I18n.f("{pa} is clamped straight to {pb}.", {"pa": TcParts.label_of(str(type_of[pa])), "pb": TcParts.label_of(str(type_of[pb])).to_lower()}),
				"why": "Process mode needs a length of pipe between a pump and a valve, or between two valves: put a short spool between them, or neither will carry anything there.",
				"ids": [pa, pb]})
	var n_open := (res.get("open", []) as Array).size()
	if n_open > 0:
		out.append({"level": "info", "text": I18n.f("{n_open} still open.", {"n_open": UiText.count(n_open, "port")}),
			"why": "Cap an end, or label it as an inlet or outlet so the world can connect to it.", "ids": []})
	return out


## Group of the checks by level (for the badge): [errors, warnings].
static func counts(d: Dictionary) -> Array:
	var e := 0
	var w := 0
	for c in d.get("checks", []):
		match str(c["level"]):
			"error": e += 1
			"warn": w += 1
	return [e, w]


# ---------------------------------------------------------------------------
# The world (Phase 7)
# ---------------------------------------------------------------------------

## Mm shift that stands a solved assembly in the prop's frame: its plan
## centre on the origin, its lowest point on y = 0. The builder, the
## connection ports and the crew-build pieces all use it.
static func world_offset(d: Dictionary) -> Vector3:
	var bb: AABB = (d.get("stats", {}) as Dictionary).get("bounds_mm", AABB())
	if bb.size == Vector3.ZERO:
		return Vector3.ZERO
	return Vector3(-(bb.position.x + bb.size.x * 0.5), -bb.position.y, -(bb.position.z + bb.size.z * 0.5))


## The graph preset a design binds to ({} = none): ComponentPresets by label.
## The graph node a bound process unit becomes (Phase 8): {node_type,
## specs, width, height, label}. "holder" → a woodgas tank the size of the
## bell; "genset" → the Woodgas DC Generator rated from the part (its Wh per
## m³ is the 5 MJ/Nm³ reference gas times its efficiency; the engine scales
## it by the gas it is actually fed).
static func unit_node(d: Dictionary, pid: String, label: String) -> Dictionary:
	var pd: Dictionary = ((d.get("res", {}) as Dictionary).get("parts", {}) as Dictionary).get(pid, {})
	if pd.is_empty():
		return {}
	var b: Dictionary = pd["built"]
	var p: Dictionary = b.get("params", {})
	match label:
		"holder":
			var cap := float(p.get("volume_l", 300.0)) * 0.001
			return {"node_type": "resource", "width": 90.0, "height": 100.0, "label": str(b.get("label", "Gas holder")),
				"specs": {"name": str(b.get("label", "Gas holder")), "resource_kind": "woodgas",
					"capacity_qty": cap, "capacity_unit": "m³", "level": 0.0, "tc_part": pid}}
		"genset":
			var preset := ComponentPresets.find_preset_by_label("Woodgas DC Generator")
			var specs: Dictionary = (preset.get("specs", {}) as Dictionary).duplicate(true)
			var kw := float(p.get("rated_kw", 2.5))
			var wh := 5.0 / 3.6 * 1000.0 * float(p.get("efficiency", 0.22))
			specs["name"] = str(b.get("label", "Gas genset"))
			specs["energy_wh_per_unit"] = wh
			specs["efficiency"] = 1.0
			specs["inputs"] = [{"kind": "woodgas", "rate": kw * 1000.0 / wh, "unit": "m³/h"}]
			specs["outputs"] = [{"kind": "dc_electricity", "rate": kw, "unit": "kW"}]
			specs["tc_part"] = pid
			return {"node_type": str(preset.get("type", "processor")), "width": float(preset.get("width", 150.0)),
				"height": float(preset.get("height", 140.0)), "label": str(preset.get("label", "")), "specs": specs}
	var pr := ComponentPresets.find_preset_by_label(label)
	if pr.is_empty():
		return {}
	var sp: Dictionary = (pr.get("specs", {}) as Dictionary).duplicate(true)
	sp["tc_part"] = pid
	return {"node_type": str(pr.get("type", "processor")), "width": float(pr.get("width", 150.0)),
		"height": float(pr.get("height", 140.0)), "label": str(pr.get("label", "")), "specs": sp}


static func bound_preset(spec: Dictionary) -> Dictionary:
	var lab := str(spec.get("binds", ""))
	if lab.is_empty():
		return {}
	return ComponentPresets.find_preset_by_label(lab)


## Labelled open end ref → the bound graph node's handle id. A label's
## "carries" kind meets the preset's first unused output of that kind, else
## its first unused input (res_out_<i> / res_in_<i>, GraphPortService's
## names). Unmatched labels get no handle (the port still shows in 3D).
static func graph_handles(spec: Dictionary) -> Dictionary:
	var preset := bound_preset(spec)
	var out := {}
	if preset.is_empty():
		return out
	var ps: Dictionary = preset.get("specs", {})
	var ins: Array = ps.get("inputs", [])
	var outs: Array = ps.get("outputs", [])
	var used := {}
	var labels: Dictionary = spec.get("labels", {})
	var refs := labels.keys()
	refs.sort()
	for ref in refs:
		var k := ResourceKinds.normalize_kind(str((labels[ref] as Dictionary).get("kind", "")))
		if k.is_empty():
			continue
		var h := ""
		for i in outs.size():
			if ResourceKinds.normalize_kind(str((outs[i] as Dictionary).get("kind", ""))) == k and not used.has("res_out_%d" % i):
				h = "res_out_%d" % i
				break
		if h.is_empty():
			for i in ins.size():
				if ResourceKinds.normalize_kind(str((ins[i] as Dictionary).get("kind", ""))) == k and not used.has("res_in_%d" % i):
					h = "res_in_%d" % i
					break
		if not h.is_empty():
			used[h] = true
			out[str(ref)] = h
	return out


## Every LABELLED open end as a ConnectionPortDefs port in the prop's frame
## (metres): its face centre, its outward axis, the label as its name, the
## carried kind, and the bound node's handle so a 3D conduit ends on it.
static func connection_ports(d: Dictionary) -> Array:
	var spec: Dictionary = d.get("spec", {})
	var labels: Dictionary = spec.get("labels", {})
	var handles := graph_handles(spec)
	var off := world_offset(d)
	var out: Array = []
	for op in (d.get("res", {}) as Dictionary).get("open", []):
		var ref := str(op["ref"])
		if not labels.has(ref):
			continue
		var lab: Dictionary = labels[ref]
		var xf: Transform3D = op["xf"]
		var pos := (xf.origin + off) * 0.001
		var text := str(lab.get("text", ""))
		var port := ConnectionPortDefs.make_port("tc_" + ref.replace(":", "_"), text if not text.is_empty() else ref,
			pos, xf.basis.z, str(handles.get(ref, "")), "", str(lab.get("kind", "")), "", 0.25)
		out.append(port)
	return out


## Order a crew puts the parts on: the vessel first, then outward joint by
## joint (depth from its group's root, which TcAssembly makes the vessel
## when there is one).
static func part_depths(d: Dictionary) -> Dictionary:
	var res: Dictionary = d.get("res", {})
	var pj: Dictionary = res.get("parent_joint", {})
	var joints: Array = res.get("joints", [])
	var depth := {}
	for id in res.get("order", []):
		var dd := 0
		if pj.has(id):
			var jd: Dictionary = joints[int(pj[id])]
			var a: String = TcAssembly.split_ref(str(jd["a"]))[0]
			var b: String = TcAssembly.split_ref(str(jd["b"]))[0]
			var other: String = b if a == id else a
			dd = int(depth.get(other, 0)) + 1
		depth[id] = dd
	return depth


## Estimated clamp mass (kg) from its clamp face OD: a 2" single-pin clamp
## is about 0.25 kg, a 4" about 0.36 kg (catalogue weights vary; an estimate).
static func clamp_kg(size: String) -> float:
	return 0.12 + 0.002 * float(TcStandards.tube(size)["flange"])


## The assembly as PackKitter part rows: the vessel a piece of its own, each
## fitting a piece of its own box, spools as sticks, gaskets + clamps loose.
static func parts_for_packing(d: Dictionary) -> Array:
	var res: Dictionary = d.get("res", {})
	var rows := {}
	for id in res.get("order", []):
		var b: Dictionary = res["parts"][id]["built"]
		var bb: AABB = b["bounds"]
		var s := bb.size * 0.001
		var dims := [s.x, s.y, s.z]
		dims.sort()
		var kind := "stick" if str(b["type"]) == "spool" and dims[2] > 0.4 else "piece"
		var key := "%s|%s|%.3f|%.3f|%.3f" % [str(b["label"]), kind, dims[0], dims[1], dims[2]]
		if not rows.has(key):
			rows[key] = PackKitter.part(str(b["label"]), kind, dims[2], dims[1], dims[0],
				maxf(float(b["mass_kg"]), 0.05), 0, {"round": kind == "stick"})
		rows[key]["qty"] = int(rows[key]["qty"]) + 1
	var out: Array = rows.values()
	var clamps := {}
	for jd in res.get("joints", []):
		if str(jd["kind"]) == "tc":
			var cls := TcStandards.clamp_class(str(jd["size"]))
			clamps[cls] = int(clamps.get(cls, 0)) + 1
	for cls in clamps:
		var f := float(TcStandards.tube(cls)["flange"]) * 0.001
		out.append(PackKitter.part(I18n.f("{cls} clamp + gasket", {"cls": TcStandards.size_label(cls)}), "loose",
			f * 1.6, f * 1.2, 0.03, clamp_kg(cls) + 0.02, int(clamps[cls])))
	return out


## The shipping spec (PackedSpec shape) for the record's packed form.
static func packed_spec(d: Dictionary) -> Dictionary:
	var env := PackKitter.envelope(PackKitter.kit(parts_for_packing(d)), "crate")
	if env.is_empty():
		return {}
	env["source"] = "computed"
	env["count"] = 1
	return env
