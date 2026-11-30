extends SceneTree

## Offline: DesignerRegistry (every designer wrapped, its presets, graph
## presets, models, ownership) and LibraryCatalog (one list, stable ids,
## aliases, hidden abstract nodes, coverage, the parity table for presets a
## designer now stands for).
##   Godot --headless --path . --script core/library/library_catalog_selftest.gd

## The count grows with the player's saved designs (they are catalog entries
## too), so the guard is a floor: 2059 checks on 2026-11-29 with an empty library.
const MIN_CHECKS := 2000

var _pass := 0
var _fail := 0


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


func _initialize() -> void:
	_test_registry()
	_test_catalog()
	_test_grouping()
	_test_parity()
	print("library_catalog_selftest: %d passed, %d failed" % [_pass, _fail])
	if _pass + _fail < MIN_CHECKS:
		print("FAIL expected at least %d checks, ran %d" % [MIN_CHECKS, _pass + _fail])
		_fail += 1
	print("PASS" if _fail == 0 else "FAILED")
	quit(0 if _fail == 0 else 1)


func _meshes(n: Node) -> int:
	var c := 0
	if n is MeshInstance3D or n is MultiMeshInstance3D:
		c += 1
	for ch in n.get_children():
		c += _meshes(ch)
	return c


func _test_registry() -> void:
	for did in DesignerRegistry.ids():
		var id := str(did)
		var row := DesignerRegistry.info(id)
		_ok(not row.is_empty(), "%s has a row" % id)
		var b := DesignerRegistry.builtins(id)
		_ok(b.size() > 0, "%s has built-ins (%d)" % [id, b.size()])
		if b.is_empty():
			continue
		var first: Dictionary = b[0]
		_ok(not str(first.get("label", "")).is_empty(), "%s built-ins have labels" % id)
		_ok(first.get("spec") is Dictionary, "%s built-ins have a spec" % id)
		var kind := str(row["kind"])
		if kind != DesignerRegistry.KIND_SYSTEM:
			for e in b:
				var p := DesignerRegistry.graph_preset(id, e as Dictionary)
				_ok(not p.is_empty(), "%s:%s has a graph preset" % [id, str((e as Dictionary)["id"])])
				if p.is_empty():
					continue
				var sp: Dictionary = p.get("specs", {}) as Dictionary
				_ok(not str(sp.get("model_id", "")).is_empty(), "%s preset has model_id" % id)
				_ok(sp.get("design_ref") is Dictionary, "%s preset has design_ref" % id)
				var owner := DesignerRegistry.for_specs(sp)
				_ok(owner == id or (id == "pv_module" and owner == "pvlab"),
					"%s preset is owned by its designer (got %s)" % [id, owner])
		var t0 := Time.get_ticks_msec()
		var node := DesignerRegistry.build(id, first.get("spec", {}) as Dictionary, first)
		_ok(node != null, "%s builds a model" % id)
		if node != null:
			_ok(_meshes(node) > 0, "%s model has meshes" % id)
			node.free()
		var ms := Time.get_ticks_msec() - t0
		if ms > 1500:
			print("  note: %s first model took %d ms" % [id, ms])
	_ok(DesignerRegistry.for_model("tclab_biochar_reactor") == "tclab", "tclab model id prefix")
	_ok(DesignerRegistry.for_model("vehiclelab_van") == "vehiclelab", "vehiclelab model id prefix")
	_ok(DesignerRegistry.for_item({"type": "controller", "specs": {}}) == "ctrllab", "controllers belong to the Controller Lab")
	_ok(DesignerRegistry.for_specs({"controller_preset": "eg4_6000xp"}) == "ctrllab", "controller_preset is the Controller Lab's")
	_ok(DesignerRegistry.for_specs({"domelab_spec": {"x": 1}}) == "domelab", "a spec key names its designer")


## Every group is ONE run inside its category, and categories come in
## CATEGORIES order: a view walking the list never shows a heading twice.
func _test_grouping() -> void:
	var seen := {}
	var last := ""
	var split: Array = []
	var cat_order: Array = []
	for e in LibraryCatalog.listed():
		var gk := "%s|%s" % [str(e["category"]), str(e.get("group", ""))]
		if gk != last:
			if seen.has(gk):
				split.append(gk)
			seen[gk] = true
			last = gk
		if cat_order.is_empty() or cat_order[-1] != str(e["category"]):
			cat_order.append(str(e["category"]))
	_ok(split.is_empty(), "every group is one run in its category (split: %s)" % str(split))
	var ranks: Array = []
	for c in cat_order:
		for i in LibraryCatalog.CATEGORIES.size():
			if str((LibraryCatalog.CATEGORIES[i] as Dictionary)["id"]) == c:
				ranks.append(i)
	var sorted := ranks.duplicate()
	sorted.sort()
	_ok(ranks == sorted and ranks.size() == cat_order.size(), "categories come in their order, once each")


func _test_catalog() -> void:
	var all := LibraryCatalog.entries()
	_ok(all.size() > 200, "catalog has entries (%d)" % all.size())
	var ids := {}
	var dup := 0
	for e in all:
		var id := str((e as Dictionary)["id"])
		if ids.has(id):
			dup += 1
			print("  duplicate id ", id)
		ids[id] = true
	_ok(dup == 0, "entry ids unique")
	LibraryCatalog.invalidate()
	var again := LibraryCatalog.entries()
	var same := again.size() == all.size()
	for i in mini(again.size(), all.size()):
		if str((again[i] as Dictionary)["id"]) != str((all[i] as Dictionary)["id"]):
			if same:
				print("  first id change at %d: %s vs %s (sizes %d/%d)" % [i, (all[i] as Dictionary)["id"],
					(again[i] as Dictionary)["id"], all.size(), again.size()])
			same = false
	if again.size() != all.size():
		print("  sizes %d / %d" % [all.size(), again.size()])
	_ok(same, "ids stable across two builds")
	var cats := {}
	for c in LibraryCatalog.CATEGORIES:
		cats[str((c as Dictionary)["id"])] = true
	var bad_cat := 0
	for e in all:
		if not cats.has(str((e as Dictionary)["category"])):
			bad_cat += 1
			print("  bad category ", (e as Dictionary)["id"], " ", (e as Dictionary)["category"])
	_ok(bad_cat == 0, "every entry in a known category")
	# Every old graph label still finds something.
	var unresolved := 0
	for cat in ComponentPresets.CATEGORIES:
		for p in ComponentPresets.presets_for_category(str((cat as Dictionary)["id"])):
			var lbl := str((p as Dictionary).get("label", ""))
			if lbl.is_empty():
				continue
			if LibraryCatalog.resolve(lbl).is_empty():
				unresolved += 1
				print("  unresolved ", lbl)
	_ok(unresolved == 0, "every graph preset label resolves")
	for lbl in LibraryCatalog.HIDDEN_LABELS:
		var e := LibraryCatalog.resolve(str(lbl))
		if e.is_empty():
			continue
		_ok(bool(e["hidden"]) or str(e["id"]).begins_with("cp:") == false,
			"%s is hidden or found under a designer" % lbl)
	for e in LibraryCatalog.listed():
		var d: Dictionary = e
		_ok(str(d["label"]) not in ["Sunlight", "Rain", "Population"], "abstract %s not listed" % d["label"])
	# The EG4 6000XP is the Controller Lab's now, under its old label.
	var eg := LibraryCatalog.resolve("EG4 6000XP")
	_ok(str(eg.get("designer", "")) == "ctrllab" and not bool(eg.get("hidden", true)),
		"EG4 6000XP is listed as the Controller Lab's (got %s)" % str(eg.get("id", "")))
	_ok(not LibraryCatalog.search("eg4").is_empty(), "search finds eg4")
	_ok(not LibraryCatalog.search("dome").is_empty(), "search finds a dome")
	var cov := LibraryCatalog.coverage_counts()
	print("  coverage: ", cov)
	var bad_model := 0
	for e in LibraryCatalog.listed():
		var d: Dictionary = e
		if str(d["coverage"]) != "none" and str(d["model_id"]).is_empty():
			bad_model += 1
		if str(d["coverage"]) == "none" and str(d["missing"]).is_empty() and str(d["source"]) == "builtin":
			print("  no model and no missing designer: ", d["label"])
	_ok(bad_model == 0, "covered entries carry a model id")
	# Thumbnail builds for a sample of designer-drawn graph presets.
	var sample := 0
	for e in LibraryCatalog.listed():
		var d: Dictionary = e
		if not str(d["id"]).begins_with("cp:") or str(d["coverage"]) != "designer":
			continue
		var fn := LibraryCatalog.model_builder(d)
		var n: Variant = fn.call() if fn.is_valid() else null
		_ok(n is Node3D, "%s draws a model" % d["label"])
		if n is Node3D:
			(n as Node3D).free()
		sample += 1
		if sample >= 40:
			break
	var by_cat := {}
	for e in LibraryCatalog.listed():
		var c := str((e as Dictionary)["category"])
		by_cat[c] = int(by_cat.get(c, 0)) + 1
	print("  listed by category: ", by_cat)


## Graph presets a designer now stands for: the designer's numbers against
## the old preset's, printed so they can be made to agree.
func _test_parity() -> void:
	var rows := 0
	for e in LibraryCatalog.entries():
		var d: Dictionary = e
		for a in (d.get("aliases", []) as Array):
			var old := ComponentPresets.find_preset_by_label(str(a))
			if old.is_empty() or (d.get("preset", {}) as Dictionary).is_empty():
				continue
			var os: Dictionary = old.get("specs", {}) as Dictionary
			var ns: Dictionary = (d["preset"] as Dictionary).get("specs", {}) as Dictionary
			var diffs: PackedStringArray = []
			for k in os:
				var ov: Variant = os[k]
				if not (ov is float or ov is int) or not ns.has(k):
					continue
				var nv := float(ns[k])
				if absf(nv - float(ov)) > maxf(0.02 * absf(float(ov)), 0.011):
					diffs.append("%s %s→%s" % [k, str(ov), str(ns[k])])
			_ok(str((d["preset"] as Dictionary).get("type", "")) == str(old.get("type", "")),
				"%s keeps its node type" % a)
			if not diffs.is_empty():
				print("  parity %s: %s" % [a, ", ".join(diffs)])
			rows += 1
	print("  parity rows: %d" % rows)
