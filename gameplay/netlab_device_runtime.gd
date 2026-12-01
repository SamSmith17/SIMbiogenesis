class_name NetLabDeviceRuntime
extends Node

## A placed Network Designer device or comms cabinet in the world: once a
## second a label over it says what each device is doing — "PoE 6 W",
## "Outlet 9 W", "No power: its PoE switch is off", "Not heard: no path to
## the server" — and the device's status lights go out (no power) or turn
## amber (not heard). Reads the scada hub's network reach (already computed)
## and the graph; writes nothing to either. The label hangs off
## the PROP (a runtime is a plain Node: parented to itself it drew at the
## world origin, the EspLabRuntime lesson).

const NODE_NAME := "NetLabDeviceRuntime"
const POLL_S := 1.0

var lines: Array = []          ## [{uid, gid, text, ok}] last shown (for checks)
var _poll := 0.0
var _prop: Node3D = null
var _prop_id := ""
var _label: Label3D = null


static func attach(prop: Node3D, rec: Dictionary) -> void:
	var mid := str(rec.get("model_id", ""))
	if (mid != NetPlace.DEVICE_MODEL_ID and mid != NetPlace.CABINET_MODEL_ID) or prop.get_node_or_null(NODE_NAME) != null:
		return
	var rt := NetLabDeviceRuntime.new()
	rt.name = NODE_NAME
	rt._prop = prop
	rt._prop_id = str(rec.get("id", ""))
	prop.add_child(rt)


func _ready() -> void:
	add_to_group("netlab_runtimes")
	_label = Label3D.new()
	_label.name = "NetLabel"
	_label.font = UITheme.font("semibold")
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.pixel_size = 0.0022
	_label.font_size = 30
	_label.outline_size = 8
	_label.no_depth_test = true
	_label.modulate = Color(0.9, 0.95, 1.0)
	var top := 1.2
	var mr := _prop.get_node_or_null("ModelRoot")
	if mr != null:
		for c in mr.find_children("*", "NetBuilder", true, false):
			if (c as Node).has_meta("net_bounds"):
				var bb: AABB = (c as Node).get_meta("net_bounds")
				top = bb.end.y
	_label.position = Vector3(0.0, top + 0.3, 0.0)
	_prop.add_child.call_deferred(_label)
	_refresh.call_deferred()


func _process(delta: float) -> void:
	_poll -= delta
	if _poll > 0.0:
		return
	_poll = POLL_S
	_refresh()


func _refresh() -> void:
	var gv: Node = ServiceLocator.graph()
	if gv == null or _label == null:
		return
	var model: Variant = gv.get("model")
	if not (model is GraphModel):
		return
	var hub: Node = gv.call("scada_hub") if gv.has_method("scada_hub") else null
	var reach: Dictionary = hub.call("net_reach") if hub != null else {}
	var power: Dictionary = reach.get("power", {}) as Dictionary
	var enforced := bool(reach.get("enforced", false))
	var nodes: Dictionary = reach.get("nodes", {}) as Dictionary
	var seen: Dictionary = hub.call("net_observed") if hub != null and hub.has_method("net_observed") else {}
	lines.clear()
	var texts: Array = []
	var all_ok := true
	for it in (model as GraphModel).items:
		var d := it as Dictionary
		var sp: Dictionary = d.get("specs", {}) as Dictionary
		if str(sp.get("bound_prop_id", "")) != _prop_id or str(sp.get("net_uid", "")) == "":
			continue
		var gid := str(d["id"])
		var pw: Dictionary = power.get(gid, {}) as Dictionary
		var ok := bool(pw.get("ok", true))
		var t := ""
		if not ok:
			t = UiText.sentence(str(pw.get("why", "no power")))
		else:
			var via := str(sp.get("power_via", ""))
			var w := UiText.num(float(sp.get("own_max_w", sp.get("avg_watts", 0.0))), "W")
			t = ("PoE " + w) if via == "poe" else ("Outlet " + w)
			var nn: Dictionary = nodes.get(gid, {}) as Dictionary
			if enforced and not nn.is_empty() and not bool(nn.get("ok", true)):
				t = "Not heard: " + str(nn.get("why", ""))
				ok = false
		# What is really there (NetObserved): a server knows whether Home
		# Assistant answers; a measured board its Wi-Fi signal.
		var m: Dictionary = seen.get(gid, {}) as Dictionary
		if not m.is_empty() and ok:
			if str(m.get("kind", "")) == "server":
				t += " · " + str(m.get("word", ""))
			elif str(m.get("entity", "")) != "" and bool(seen.get("_ha_connected", false)):
				t += " · Wi-Fi " + NetMeasure.badge_text(m)
		all_ok = all_ok and ok
		var b := _builder()
		if b != null:
			b.set_status(str(sp["net_uid"]), "ok" if ok else ("off" if not bool(pw.get("ok", true)) else "warn"))
		lines.append({"uid": str(sp["net_uid"]), "gid": gid, "text": t, "ok": ok})
		texts.append("%s · %s" % [str(sp.get("name", "")), t])
	_label.text = "\n".join(PackedStringArray(texts))
	_label.modulate = Color(0.75, 1.0, 0.8) if all_ok else Color(1.0, 0.6, 0.5)


func _builder() -> NetBuilder:
	var mr := _prop.get_node_or_null("ModelRoot") if is_instance_valid(_prop) else null
	if mr == null:
		return null
	for c in mr.find_children("*", "NetBuilder", true, false):
		return c as NetBuilder
	return null


## What the label says now (checks).
func label_text() -> String:
	return _label.text if _label != null else ""
