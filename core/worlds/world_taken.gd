class_name WorldTaken
extends RefCounted

## Why something else has the world right now, so a background job (the
## SCADA hub's real outputs, the optimizer) must wait: "" = free.
## `view` = the SystemGraphView. Duck-typed: no autoload names, so it loads
## under --script.

static func reason(view: Node) -> String:
	if view == null:
		return ""
	if bool(view.get("_sandbox_active")):
		return "a tutorial sandbox has the graph"
	if not str(view.get("_fork_edit_id")).is_empty():
		return "a fork is being edited"
	if bool(view.get("_ambient_flow_suspended")):
		return "a render or a challenge has the world"
	if view.has_method("_mp_is_replica") and bool(view.call("_mp_is_replica")):
		return "this is a guest's copy of the world"
	return ""
