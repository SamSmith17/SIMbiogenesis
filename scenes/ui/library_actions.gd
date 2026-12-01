class_name LibraryActions
extends RefCounted

## What a library entry DOES, the same from the graph sidebar, the U library
## and a designer's own Place button (plan "One library"):
##   add_to_graph  the entry's graph node at the canvas centre
##   place         its 3D model in the world, bound to its graph node (a
##                 place-first system makes its own nodes)
##   edit          its designer, opened on its design
## Every path goes through the graph view's one place handler
## (`_on_lib_place_model_requested`), so a thing placed from a library row
## seeds exactly like the same thing placed from its designer.


## The entry's graph preset with its model on it: a graph preset that a
## designer draws gets that model id and design keys on its specs.
static func placeable_preset(e: Dictionary) -> Dictionary:
	var p: Dictionary = (e.get("preset", {}) as Dictionary).duplicate(true)
	var mid := str(e.get("model_id", ""))
	if p.is_empty():
		# A place-first system: no node of its own until it stands.
		var specs := {"name": str(e.get("label", ""))}
		for k in (e.get("model_extras", {}) as Dictionary):
			specs[k] = (e["model_extras"] as Dictionary)[k]
		specs["model_id"] = mid
		return {"type": "structure", "label": str(e.get("label", "")), "icon": "🏗", "specs": specs}
	var sp: Dictionary = p.get("specs", {}) as Dictionary
	if not mid.is_empty() and str(sp.get("model_id", "")).is_empty():
		sp["model_id"] = mid
		var ex: Dictionary = e.get("model_extras", {}) as Dictionary
		for k in ex:
			if not sp.has(k):
				sp[k] = ex[k]
	if not str(e.get("designer", "")).is_empty() and not sp.has("design_ref"):
		sp["design_ref"] = {"designer": str(e["designer"]), "preset_id": ""}
	p["specs"] = sp
	return p


static func graph_view(tree: SceneTree) -> Node:
	var sgv: Node = ServiceLocator.graph() if tree != null else null
	if sgv == null and tree != null and tree.root != null:
		sgv = tree.root.find_child("SystemGraphView", true, false)
	return sgv


## Add the entry to the graph (opens the graph if it is closed). Returns ""
## or the reason it could not.
static func add_to_graph(tree: SceneTree, e: Dictionary) -> String:
	var p := placeable_preset(e)
	if (e.get("preset", {}) as Dictionary).is_empty():
		return "Place it in the world: it makes its own graph nodes there."
	var sgv := graph_view(tree)
	if sgv == null:
		return "The system graph is not on this scene."
	if not bool(sgv.visible):
		if sgv.has_method("toggle"):
			sgv.call("toggle")
	if sgv.has_method("_spawn_at_canvas_center"):
		sgv.call("_spawn_at_canvas_center", p)
		return ""
	return "Could not add it to the graph."


## Place the entry in the world (ghost placement, or at `at_world`).
static func place(tree: SceneTree, e: Dictionary, at_world: Vector3 = Vector3.INF) -> String:
	var sgv := graph_view(tree)
	if sgv == null or not sgv.has_method("_on_lib_place_model_requested"):
		return "The system graph is not on this scene."
	var p := placeable_preset(e)
	var system := (e.get("preset", {}) as Dictionary).is_empty()
	sgv.call("_on_lib_place_model_requested", p, "", at_world, system)
	return ""


## Open the entry's designer on its design. Returns "" or the reason.
static func edit(tree: SceneTree, e: Dictionary, ctx: Dictionary = {}) -> String:
	var did := str(e.get("designer", ""))
	if did.is_empty():
		return "No designer makes this yet."
	var c := ctx.duplicate()
	var design: Dictionary = e.get("design", {}) as Dictionary
	if not design.is_empty() and not c.has("spec"):
		c["spec"] = ((design.get("entry", {}) as Dictionary).get("spec", {}) as Dictionary).duplicate(true)
	elif not c.has("spec"):
		var ex: Dictionary = e.get("model_extras", {}) as Dictionary
		var key := str(DesignerRegistry.info(did).get("key", ""))
		if ex.get(key) is Dictionary:
			c["spec"] = (ex[key] as Dictionary).duplicate(true)
	return DesignerRegistry.open(did, tree, c)


## Open the U Library on one designer's designs.
static func show_designer(tree: SceneTree, designer_id: String) -> String:
	var main := tree.current_scene if tree != null else null
	if main == null or not main.has_method("open_unified_library"):
		return "The library is not on this scene."
	main.call("open_unified_library", "Library")
	var lib: Node = main.get("unified_library_ui")
	if lib != null and lib.has_method("show_designer"):
		lib.call("show_designer", designer_id)
	return ""
