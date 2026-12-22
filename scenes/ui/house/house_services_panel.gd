class_name HouseServicesPanel
extends RefCounted

## The Home Designer's "Services" tool (F-043 Phase 7): the palette of fixtures and
## service tools, the selected fixture's card and the runs drawn on the plan. The
## modal hosts it; every edit goes through the modal's undo and `_after_edit`, and
## writes the graph through HouseServices once the house is placed.

const RUN_TOOLS := [
	["run:water", "Water pipe", "droplet", "Click the water entry, then a tap: a pipe runs through the walls and floor"],
	["run:drain", "Drain run", "waves", "Click a floor drain, then the stack: the run falls at least 2.08 %"],
	["run:duct", "Duct", "wind", "Click one vent, then another: a round duct sized by rule of thumb"],
	["run:data", "Data cable", "network", "Click a data jack, then another"],
]
const AMPS := [[15.0, "15 A"], [20.0, "20 A"], [30.0, "30 A"]]
const DIRECTORY_EDITOR := preload("res://scenes/ui/house/house_directory_editor.gd")

var m: Control = null
var _btns: Dictionary = {}
var _amps := 15.0
var _test_w := 4000.0
var _make_btn: Button = null


func _init(modal: Control) -> void:
	m = modal


func canvas() -> HousePlanCanvas:
	return m.get("_canvas") as HousePlanCanvas


func doc() -> Dictionary:
	return m.get("_doc") as Dictionary


func main() -> Node:
	var mm: Node = m.get("_main") as Node
	return mm if mm != null else m.get_tree().current_scene


func prop_id() -> String:
	return str(m.get("_prop_id"))


# --- palette ---------------------------------------------------------------------------

func palette(box: VBoxContainer) -> void:
	_btns.clear()
	_auto_rows(box)
	box.add_child(SectionHeader.make("Fixtures"))
	for k: String in HouseFixtures.ORDER:
		var kd: Dictionary = HouseFixtures.KINDS[k]
		box.add_child((m.get("_drop") as HouseFurnDrop).card("svc_%s" % k, str(kd["label"]), str(kd["icon"]), _tip_for(k), "svc:%s" % k))
	_backup_rows(box)
	box.add_child(SectionHeader.make("Wiring and pipes"))
	box.add_child(_btn("svc_circuit", "Circuit", "zap",
		"Click a panel, then the outlets, lights and switches it feeds, then Make circuit", "circuit"))
	var am := FormRow.option("Breaker", AMPS, func(v: Variant) -> void: _amps = float(v), "", "svc_amps")
	FormRow.select_meta(am.control as OptionButton, _amps)
	box.add_child(am)
	_make_btn = Button.new()
	_make_btn.name = "svc_circuit_make"
	_make_btn.text = "Make circuit"
	UITheme.style_button(_make_btn)
	_make_btn.focus_mode = Control.FOCUS_NONE
	_make_btn.pressed.connect(make_circuit, CONNECT_DEFERRED)
	box.add_child(_make_btn)
	for r: Array in RUN_TOOLS:
		box.add_child(_btn("svc_%s" % str(r[0]).replace(":", "_"), str(r[1]), str(r[2]), str(r[3]), str(r[0])))
	var l := Label.new()
	l.text = "Wires and pipes lie in the walls, the floor and the ceiling. They stay hidden in first person; the cutaway shows them."
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(120, 0)
	l.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	l.add_theme_color_override("font_color", UITheme.C_TEXT_M)
	box.add_child(l)
	if prop_id() == "":
		var l2 := Label.new()
		l2.text = "Place the house to see these in the systems graph. You can lay them out now."
		l2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l2.add_theme_font_size_override("font_size", UITheme.FONT_XS)
		l2.add_theme_color_override("font_color", UITheme.C_WARN)
		box.add_child(l2)
	_sync_btns()


# --- the house wires itself ----------------------------------------------------------------

const CHOICE_ROWS := [["look", "Show as", "What the wires and pipes look like in the world and in the x-ray view"],
	["wire", "Wires", "The cable in the walls"], ["drain", "Drains", "Drain and vent pipe"],
	["water", "Water", "Hot and cold water pipe"], ["gas", "Gas pipe", ""],
	["heater", "Water heater", "What heats the water"], ["stove", "Stoves", "Every stove in the house"],
	["fire", "Fireplaces", "A gas fireplace gets a gas line"]]


## The button that wires and plumbs the house from what stands in it, and how it is done.
func _auto_rows(box: VBoxContainer) -> void:
	box.add_child(SectionHeader.make("Automatic"))
	var b := Button.new()
	b.name = "svc_auto"
	b.text = "Wire and plumb the house"
	UiIcons.apply(b, "wand-2" if UiIcons.has("wand-2") else "zap", "Puts in the outlets, circuits, water, drains, vents and gas that everything in the house needs, through the walls and under the floor. What you put in yourself stays.")
	UITheme.style_button(b)
	b.focus_mode = Control.FOCUS_NONE
	b.disabled = prop_id() == ""
	b.pressed.connect(wire_house, CONNECT_DEFERRED)
	box.add_child(b)
	var ch := HouseAutowire.choices_of(doc())
	box.add_child(FormRow.check("Keep up to date", "When things move", func(v: Variant) -> void: set_choice("auto", bool(v)),
		"Plans the wires and pipes again whenever something is added, moved or taken away", "svc_keep"))
	var cb := (box.get_child(box.get_child_count() - 1) as FormRow).control
	(cb as BaseButton).set_pressed_no_signal(bool(ch["auto"]))
	for r: Array in CHOICE_ROWS:
		var k := str(r[0])
		var row := FormRow.option(str(r[1]), HouseAutowire.CHOICES[k], func(v: Variant) -> void: set_choice(k, v), str(r[2]), "svc_opt_%s" % k)
		FormRow.select_meta(row.control as OptionButton, ch[k])
		box.add_child(row)
	_note_box = VBoxContainer.new()
	_note_box.name = "svc_notes"
	box.add_child(_note_box)
	_fill_notes()
	var cl := Button.new()
	cl.name = "svc_auto_clear"
	cl.text = "Take the automatic ones out"
	UITheme.style_button(cl)
	cl.focus_mode = Control.FOCUS_NONE
	cl.pressed.connect(clear_auto, CONNECT_DEFERRED)
	box.add_child(cl)


func _fill_notes() -> void:
	if _note_box == null or not is_instance_valid(_note_box):
		return
	for c in _note_box.get_children():
		c.queue_free()
	var st := HouseAutowire.stats(doc())
	var lines: Array = []
	if not (doc().get("runs", []) as Array).is_empty():
		lines.append("%d circuits, %.0f m of cable, %.0f m of water pipe, %.0f m of drain" % [
			int(st["circuits"]), float(st["power_m"]), float(st["cold_m"]) + float(st["hot_m"]), float(st["drain_m"])])
	lines.append_array(_notes)
	for t: String in lines:
		var l := Label.new()
		l.text = t
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(120, 0)
		l.add_theme_font_size_override("font_size", UITheme.FONT_XS)
		l.add_theme_color_override("font_color", UITheme.C_TEXT_M)
		_note_box.add_child(l)


var _note_box: VBoxContainer = null
var _notes: Array = []


## Plans the house from what stands in it, one undo step, and writes it into the world.
func wire_house() -> void:
	if prop_id() == "":
		m.call("_say", "Place the house first: it is wired from what stands in it")
		return
	m.call("_push_undo")
	var sv := HouseAutowire.choices_of(doc())
	sv["auto"] = true
	sv.erase("skip")                  # pressing the button asks for everything again
	doc()["services"] = sv
	_replan()
	changed()
	m.call("_rebuild_tool_opts")
	m.call("_say", "The house is wired and plumbed")


func clear_auto() -> void:
	m.call("_push_undo")
	var sv := HouseAutowire.choices_of(doc())
	sv["auto"] = false
	sv.erase("skip")
	HouseAutowire.strip(doc())
	doc()["services"] = sv
	_notes = []
	changed()
	m.call("_rebuild_tool_opts")
	m.call("_say", "The automatic wires and pipes are out")


func set_choice(key: String, v: Variant) -> void:
	var sv := HouseAutowire.choices_of(doc())
	if sv[key] == v:
		return
	m.call("_push_undo")
	sv[key] = v
	doc()["services"] = sv
	var wired := not (doc().get("runs", []) as Array).is_empty()
	if wired and (key in ["heater", "stove", "fire"] or (key == "auto" and bool(v))):
		_replan()
	if prop_id() != "":
		changed()
	else:
		m.call("_after_edit")
	_fill_notes()


func _replan() -> void:
	var r := HouseServices.plan_auto(main(), prop_id(), doc(), m.get("_spec") as Dictionary)
	_notes = r["notes"]
	m.call("_take_doc", r["doc"])


var _follow_sig := 0


func _sig_now() -> int:
	return hash([doc().hash(), str(m.call("furniture")).hash(), str((m.get("_spec") as Dictionary).get("foundation", ""))])


## Something in the house changed: plan again when it is kept up to date. No undo step of
## its own (it follows the edit that caused it). Writes the world only when the plan's
## other edits are in it already.
func follow() -> void:
	if prop_id() == "" or not bool(HouseAutowire.choices_of(doc())["auto"]):
		return
	var before := doc()
	if _follow_sig == _sig_now():
		return
	var r := HouseServices.plan_auto(main(), prop_id(), before, m.get("_spec") as Dictionary)
	_notes = r["notes"]
	if not HouseServices.plan_differs(before, r["doc"]):
		_follow_sig = _sig_now()
		return
	var live: bool = before.hash() == int(m.get("_applied_sig"))
	m.call("_take_doc", r["doc"])
	_follow_sig = _sig_now()
	m.call("_after_edit")
	if live:
		sync()
	refresh_marks()
	_fill_notes()


func _tip_for(kind: String) -> String:
	if bool((HouseFixtures.KINDS.get(kind, {}) as Dictionary).get("outside", false)):
		return "Goes on the outside of an outer wall: a %s. Its height follows the ground." % HouseFixtures.label_of(kind).to_lower()
	match HouseFixtures.mount_of(kind):
		"wall":
			return "Goes on a wall: a %s" % HouseFixtures.label_of(kind).to_lower()
		"ceiling":
			return "Hangs from the ceiling of a room"
	return "Stands on the floor"


func _btn(id: String, label: String, icon: String, tip: String, pick: String) -> Button:
	var b := Button.new()
	b.name = id
	b.text = label
	b.toggle_mode = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	UiIcons.apply(b, icon, tip)
	UITheme.style_button(b)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(func() -> void: arm(pick if canvas().svc_pick != pick else ""), CONNECT_DEFERRED)
	_btns[pick] = b
	return b


func arm(pick: String) -> void:
	canvas().set_svc_pick(pick)
	_sync_btns()
	if pick == "":
		m.call("_say", "Click a fixture to select it")
	elif pick == "circuit":
		m.call("_say", "Click a panel, then what it feeds, then Make circuit")
	elif pick.begins_with("run:"):
		m.call("_say", "Click the first fixture, then the second")
	elif pick == "generator":
		m.call("_say", "Click in the yard where the generator stands: it gets a pad under it")
	else:
		m.call("_say", _tip_for(pick))


func _sync_btns() -> void:
	for k: String in _btns:
		(_btns[k] as Button).set_pressed_no_signal(k == canvas().svc_pick)


# --- the canvas's events ---------------------------------------------------------------

func on_place(kind: String, p: Vector2) -> void:
	m.call("_push_undo")
	var r := HouseFixtures.add(doc(), canvas().si, kind, p)
	if not bool(r["ok"]):
		m.call("_pop_undo")
		m.call("_say", str(r["why"]))
		return
	if bool((HouseFixtures.KINDS[kind] as Dictionary).get("outside", false)):
		HouseBackupParts.seat(doc(), str(r["id"]), ground_fn())
	canvas().svc_sel = str(r["id"])
	m.call("_say", "%s put down" % HouseFixtures.label_of(kind))
	changed()


func on_picked(fid: String, _p: Vector2) -> void:
	var pick := canvas().svc_pick
	if pick == "circuit" and fid != "":
		_circuit_click(fid)
	elif pick.begins_with("run:") and fid != "":
		_run_click(fid, pick)
	m.set("_insp_dirty", true)
	refresh_marks()


func on_remove(fid: String) -> void:
	m.call("_push_undo")
	HouseFixtures.remove(doc(), fid)
	canvas().svc_sel = ""
	m.call("_say", "Removed")
	changed()


func _circuit_click(fid: String) -> void:
	var e := HouseFixtures.find(doc(), fid)
	if e.is_empty():
		return
	var kind := str((e["fx"] as Dictionary)["kind"])
	var cv := canvas()
	if kind == "panel":
		cv.svc_first = fid
		m.call("_say", "Panel chosen. Click the outlets, lights and switches it feeds, then Make circuit")
	elif kind in ["outlet", "light", "switch"]:
		if cv.svc_first == "":
			m.call("_say", "Click the panel first")
			return
		if cv.svc_members.has(fid):
			cv.svc_members.erase(fid)
		else:
			cv.svc_members.append(fid)
		m.call("_say", "%d on this circuit" % cv.svc_members.size())
	else:
		m.call("_say", "A circuit feeds outlets, lights and switches")


func make_circuit() -> void:
	var cv := canvas()
	if cv.svc_first == "" or cv.svc_members.is_empty():
		m.call("_say", "Click a panel, then at least one outlet or light")
		return
	m.call("_push_undo")
	var cid := HouseFixtures.add_circuit(doc(), cv.svc_first, cv.svc_members, _amps)
	if cid == "":
		m.call("_pop_undo")
		m.call("_say", "That panel is full")
		return
	cv.svc_members = []
	m.call("_say", "Circuit made: %d A" % int(_amps))
	changed()


func _run_click(fid: String, pick: String) -> void:
	var cv := canvas()
	if cv.svc_first == "" or cv.svc_first == fid:
		cv.svc_first = fid
		m.call("_say", "Now click the second fixture")
		return
	var first := cv.svc_first
	cv.svc_first = ""
	if prop_id() == "":
		m.call("_say", "Place the house first: runs are drawn on the placed house")
		return
	m.call("_ensure_applied")
	var r := HouseServices.add_run(main(), prop_id(), doc(), first, fid, "House")
	if not bool(r.get("ok", false)):
		m.call("_say", str(r.get("why", "That did not work")))
		return
	var note := ""
	if str(r.get("kind", "")) == "duct":
		var d: Dictionary = r.get("duct", {}) as Dictionary
		note = " · %d CFM in a %d\" duct. %s" % [int(d.get("cfm", 0)), int(d.get("size_in", 6)), HouseZones.DUCT_NOTE]
	m.call("_say", "Run drawn%s" % note)
	_last_run = str(r.get("id", ""))


var _last_run := ""


func last_run() -> String:
	return _last_run


## After a doc edit: refresh the plan, write the house, reconcile the graph.
func changed() -> void:
	m.call("_after_edit")
	sync()
	refresh_marks()
	_fill_backup_checks()


func sync() -> void:
	if prop_id() == "":
		return
	m.call("_ensure_applied")
	HouseServices.sync(main(), prop_id(), doc(), "House")
	m.call("refresh_xray")


# --- backup power (F-061 P3a) -------------------------------------------------------------

const MOUNT_CHOICES := [["portable", "Portable"], ["standby", "Standby (on a pad)"]]
const TRANSFER_CHOICES := [["none", "None yet"], ["interlock", "Interlock kit"], ["manual", "Transfer switch"]]
const CORD_CHOICES := [[6.1, "20 ft"], [7.6, "25 ft"], [9.1, "30 ft"], [12.2, "40 ft"], [15.2, "50 ft"]]

var _backup_box: VBoxContainer = null


## The ground over the house's lower floor at a plan point (NAN until the house is placed).
func ground_fn() -> Callable:
	return Callable(m, "_ground_over_floor")


## What stands on a floor, for the panel's working space.
func obstacles() -> Array:
	var out: Array = []
	for it_v: Variant in m.call("furniture"):
		var it: Dictionary = it_v
		if not it.has("centre") or not it.has("size"):
			continue
		out.append({"id": str(it.get("uid", "")), "label": str(it.get("label", it.get("kind", "something"))).to_lower(),
			"storey": int(it.get("storey", 0)),
			"poly": HouseRooms.item_poly(it["centre"], it["size"], float(it.get("yaw", 0.0)))})
	return out


func backup_issues() -> Array:
	return HouseBackupCheck.run(doc(), {"ground_fn": ground_fn(), "obstacles": obstacles()})


func _backup_rows(box: VBoxContainer) -> void:
	box.add_child(SectionHeader.make("Backup power"))
	var note := Label.new()
	note.text = "Look only for now: nothing here carries power yet."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(120, 0)
	note.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	note.add_theme_color_override("font_color", UITheme.C_TEXT_M)
	box.add_child(note)
	for k: String in ["meter", "gen_inlet", "transfer_switch"]:
		var kd: Dictionary = HouseFixtures.KINDS[k]
		box.add_child((m.get("_drop") as HouseFurnDrop).card("svc_%s" % k, str(kd["label"]), str(kd["icon"]), _tip_for(k), "svc:%s" % k))
	box.add_child(_btn("svc_generator", "Generator", "battery-charging" if UiIcons.has("battery-charging") else "zap",
		"Click in the yard where the generator stands; drag it on the plan to move it", "generator"))
	var auto := Button.new()
	auto.name = "svc_backup_auto"
	auto.text = "Place for me"
	UiIcons.apply(auto, "wand-2" if UiIcons.has("wand-2") else "zap",
		"Puts the meter and inlet on the outside wall nearest the panel and the generator where the rules allow, with an interlock kit")
	UITheme.style_button(auto)
	auto.focus_mode = Control.FOCUS_NONE
	auto.pressed.connect(place_for_me, CONNECT_DEFERRED)
	box.add_child(auto)
	var svc := HouseBackupParts.of(doc())
	var g: Dictionary = svc["generator"]
	var mo := FormRow.option("Generator", MOUNT_CHOICES, _on_mount, "Portable: on wheels, plugged in with a cord. Standby: fixed on its pad, wired in", "svc_gen_mount")
	FormRow.select_meta(mo.control as OptionButton, str(g["mount"]))
	box.add_child(mo)
	var co := FormRow.option("Cord", CORD_CHOICES, _on_cord, "How long the generator's cord is", "svc_gen_cord")
	FormRow.select_meta(co.control as OptionButton, _nearest_cord(float(g["cord_m"])))
	box.add_child(co)
	var tr := FormRow.option("Transfer", TRANSFER_CHOICES, _on_transfer, "How the generator reaches the panel: never back-feed a house without one", "svc_transfer")
	FormRow.select_meta(tr.control as OptionButton, str((svc["transfer"] as Dictionary)["kind"]))
	box.add_child(tr)
	if bool(g["placed"]):
		var rm := Button.new()
		rm.name = "svc_gen_remove"
		rm.text = "Take the generator away"
		UITheme.style_button(rm)
		rm.focus_mode = Control.FOCUS_NONE
		rm.pressed.connect(remove_generator, CONNECT_DEFERRED)
		box.add_child(rm)
	_backup_box = VBoxContainer.new()
	_backup_box.name = "svc_backup_checks"
	box.add_child(_backup_box)
	_fill_backup_checks()


func _on_mount(v: Variant) -> void:
	m.call("_push_undo")
	HouseBackupParts.set_mount(doc(), str(v))
	_after_backup()


func _on_cord(v: Variant) -> void:
	m.call("_push_undo")
	HouseBackupParts.set_cord(doc(), float(v))
	_after_backup()


func _on_transfer(v: Variant) -> void:
	m.call("_push_undo")
	var r := HouseBackupParts.set_transfer(doc(), str(v))
	if str(r.get("why", "")) != "":
		m.call("_say", str(r["why"]))
	_after_backup()


func remove_generator() -> void:
	m.call("_push_undo")
	HouseBackupParts.remove_generator(doc())
	m.call("_say", "Generator taken away")
	_after_backup()


static func _nearest_cord(m_: float) -> float:
	var best := 9.1
	for c: Array in CORD_CHOICES:
		if absf(float(c[0]) - m_) < absf(best - m_):
			best = float(c[0])
	return best


func _fill_backup_checks() -> void:
	if _backup_box == null or not is_instance_valid(_backup_box):
		return
	for c in _backup_box.get_children():
		c.queue_free()
	if not HouseBackupParts.has_any(doc()):
		canvas().backup_level = ""
		return
	var issues := backup_issues()
	var gl := ""
	for i: Dictionary in issues:
		if (i["ids"] as Array).has("generator") or (i["ids"] as Array).has("pad"):
			if gl == "" or (str(i["level"]) == "bad") or (str(i["level"]) == "warn" and gl == "info"):
				gl = str(i["level"])
	canvas().backup_level = gl
	if issues.is_empty():
		var ok := Label.new()
		ok.name = "backup_ok"
		ok.text = "The backup gear's placement passes every rule."
		ok.add_theme_font_size_override("font_size", UITheme.FONT_XS)
		ok.add_theme_color_override("font_color", UITheme.C_OK)
		_backup_box.add_child(ok)
		return
	var n := 0
	for i: Dictionary in issues:
		var lv := str(i["level"])
		var l := Label.new()
		l.name = "backup_issue_%d" % n
		l.text = str(i["text"])
		l.tooltip_text = str(i["why"])
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(120, 0)
		l.add_theme_font_size_override("font_size", UITheme.FONT_XS)
		l.add_theme_color_override("font_color", UITheme.C_ERROR if lv == "bad" else (UITheme.C_WARN if lv == "warn" else UITheme.C_TEXT_M))
		_backup_box.add_child(l)
		if str(i["src"]) != "":
			var lb := LinkButton.new()
			lb.text = "Source"
			lb.uri = str(i["src"])
			lb.add_theme_font_size_override("font_size", UITheme.FONT_XS)
			_backup_box.add_child(lb)
		n += 1
	canvas().queue_redraw()


func _after_backup() -> void:
	HouseBackupParts.seat_ground(doc(), ground_fn())
	if bool(HouseAutowire.choices_of(doc())["auto"]) and prop_id() != "":
		_replan()
	changed()
	m.call("_rebuild_tool_opts")


func on_gen_placed(p: Vector2) -> void:
	var svc := HouseBackupParts.of(doc())
	var placed := bool((svc["generator"] as Dictionary)["placed"])
	var fp := HouseDoc.storey_footprint(doc(), 0)
	m.call("_push_undo")
	HouseBackupParts.place_generator(doc(), p, HouseBackupParts.gen_yaw(svc) if placed else _face_house(p))
	if fp.size() >= 3 and Geometry2D.is_point_in_polygon(p, fp):
		m.call("_say", "That is inside the house: a generator never runs indoors")
	else:
		m.call("_say", "Generator moved" if placed else "Generator put down on its pad")
	if canvas().svc_pick == "generator":
		arm("")
	_after_backup()


## Turns the generator's long side to face the house.
func _face_house(p: Vector2) -> float:
	var inl := HouseBackupParts.inlet_at(doc())
	if inl.is_empty():
		return 0.0
	var d: Vector2 = (inl["p"] as Vector2) - p
	return rad_to_deg(atan2(d.y, d.x)) - 90.0


func place_for_me() -> void:
	m.call("_push_undo")
	var r := HouseBackupParts.place_for_me(doc(), ground_fn(), {"obstacles": obstacles()})
	if not bool(r["ok"]):
		m.call("_pop_undo")
		m.call("_say", " ".join(r["notes"]))
		return
	var notes: Array = r["notes"]
	m.call("_say", "Backup gear placed" + ("" if notes.is_empty() else ": " + " ".join(notes)))
	_after_backup()


# --- marks on the plan -------------------------------------------------------------------

func refresh_marks() -> void:
	var cv := canvas()
	var marks: Array = []
	var d := doc()
	var si := cv.si
	var laid := {}
	for r_v: Variant in d.get("runs", []):
		laid[str((r_v as Dictionary)["to"])] = true
	for e: Dictionary in HouseFixtures.all(d):
		if int(e["storey"]) != si:
			continue
		var fx: Dictionary = e["fx"]
		var cid := str(fx.get("circuit", ""))
		if cid == "" or str(fx["kind"]) == "panel":
			continue
		var pe := HouseFixtures.find(d, cid.get_slice(".", 0))
		if pe.is_empty() or int(pe["storey"]) != si:
			continue
		if not laid.has(str(fx["id"])):      # its cable has no planned way yet: a straight line
			marks.append({"a": HouseFixtures.plan_point(d, si, pe["fx"]), "b": HouseFixtures.plan_point(d, si, fx),
				"col": Color(0.98, 0.78, 0.2)})
	marks.append_array(_planned_marks(d, si))
	var mdl := HouseServices.model_of(main()) if prop_id() != "" else null
	if mdl != null:
		var idx := HouseServices.index(mdl, prop_id())
		var inv := {}
		for fid: String in (idx["fixtures"] as Dictionary):
			inv[str((idx["fixtures"] as Dictionary)[fid])] = fid
		for c: Dictionary in HouseServices.runs_of(mdl, prop_id()):
			if c.has("house_wire"):
				continue
			var fa := str(inv.get(str(c.get("source_item_id", "")), ""))
			var fb := str(inv.get(str(c.get("target_item_id", "")), ""))
			var ea := HouseFixtures.find(d, fa)
			var eb := HouseFixtures.find(d, fb)
			if ea.is_empty() or eb.is_empty() or int(ea["storey"]) != si:
				continue
			var dom := str((HouseFixtures.KINDS[str((ea["fx"] as Dictionary)["kind"])] as Dictionary)["domain"])
			marks.append({"a": HouseFixtures.plan_point(d, si, ea["fx"]), "b": HouseFixtures.plan_point(d, si, eb["fx"]),
				"col": HousePlanCanvas.SVC_COLORS.get(dom, Color.WHITE)})
	cv.svc_marks = marks
	cv.queue_redraw()


## The planned runs, seen from above on this storey's plan.
func _planned_marks(d: Dictionary, si: int) -> Array:
	var out: Array = []
	for r_v: Variant in d.get("runs", []):
		var r: Dictionary = r_v
		var to := HouseFixtures.find(d, str(r["to"]))
		if to.is_empty() or int(to["storey"]) != si:
			continue
		var p := HouseAutowire.path_of(r)
		var col: Color = HousePlanCanvas.SVC_COLORS.get({"cold": "water", "vent": "drain"}.get(str(r["svc"]), str(r["svc"])), Color.WHITE)
		if str(r["svc"]) == "power":
			col.a = 0.55
		for i in range(p.size() - 1):
			var a := Vector2(p[i].x, p[i].z)
			var b := Vector2(p[i + 1].x, p[i + 1].z)
			if a.distance_to(b) > 0.02:
				out.append({"a": a, "b": b, "col": col})
	return out


# --- the selected fixture ------------------------------------------------------------------

func inspector(box: VBoxContainer) -> void:
	var fid := canvas().svc_sel
	var e := HouseFixtures.find(doc(), fid)
	if e.is_empty():
		return
	var fx: Dictionary = e["fx"]
	var kind := str(fx["kind"])
	box.add_child(KVRow.make("Fixture", "%s (%s)" % [HouseFixtures.label_of(kind), fid]))
	var room := HouseFixtures.room_of(doc(), int(e["storey"]), fx)
	box.add_child(KVRow.make("Room", str(room.get("name", "")) if not room.is_empty() and str(room.get("name", "")) != "" else "(unnamed)"))
	var co := HouseFixtures.circuit_of(doc(), fid)
	if kind in ["outlet", "light", "switch"]:
		box.add_child(KVRow.make("Circuit", ("%s · %d A" % [str(co.get("name", "")), int(co.get("amps", 0.0))]) if not co.is_empty() else "none yet"))
	var mdl := HouseServices.model_of(main()) if prop_id() != "" else null
	var iid := ""
	if mdl != null:
		iid = str((HouseServices.index(mdl, prop_id())["fixtures"] as Dictionary).get(fid, ""))
	if kind == "outlet" and iid != "":
		var w := FormRow.spin("Test load", 0.0, 20000.0, 100.0, "W", func(v: float) -> void: _test_w = v, "What to plug into it", "svc_test_w")
		(w.control as SpinBox).set_value_no_signal(_test_w)
		box.add_child(w)
		var plug := Button.new()
		plug.name = "svc_test_load"
		plug.text = "Plug in the test load"
		UITheme.style_button(plug)
		plug.focus_mode = Control.FOCUS_NONE
		plug.pressed.connect(func() -> void:
			HouseServices.set_test_load(main(), prop_id(), fid, _test_w)
			m.call("_say", "%d W plugged in" % int(_test_w)), CONNECT_DEFERRED)
		box.add_child(plug)
	if kind == "switch" and iid != "":
		var closed := bool((mdl.get_item(iid).get("specs", {}) as Dictionary).get("closed", true))
		var tg := Button.new()
		tg.name = "svc_toggle"
		tg.text = "Turn off" if closed else "Turn on"
		UITheme.style_button(tg)
		tg.focus_mode = Control.FOCUS_NONE
		tg.pressed.connect(func() -> void:
			HouseServices.toggle_switch(main(), prop_id(), fid)
			m.set("_insp_dirty", true), CONNECT_DEFERRED)
		box.add_child(tg)
	if kind == "panel":
		var dir_btn := Button.new()
		dir_btn.name = "svc_directory"
		dir_btn.text = "Panel directory…"
		dir_btn.tooltip_text = "Type in what each breaker feeds, as written inside the panel door"
		UITheme.style_button(dir_btn)
		dir_btn.focus_mode = Control.FOCUS_NONE
		dir_btn.pressed.connect(func() -> void: DIRECTORY_EDITOR.open(m, fid), CONNECT_DEFERRED)
		box.add_child(dir_btn)
		var inside := CheckBox.new()
		inside.name = "svc_show_inside"
		inside.text = "Show inside (cover off)"
		inside.tooltip_text = "For looking only. Only an electrician should remove this cover."
		inside.focus_mode = Control.FOCUS_NONE
		inside.button_pressed = _panel_inside(fid)
		inside.toggled.connect(func(on: bool) -> void: _set_panel_inside(fid, on))
		box.add_child(inside)
		var lcd := LoadCenter.of(fx)
		box.add_child(KVRow.make("Panel", "%d spaces · %d A main%s" % [int(lcd["spaces"]), int(lcd["main_a"]),
			" · sample" if str(lcd["source"]) == "sample" else ""]))
		var idx := HouseServices.index(mdl, prop_id()) if mdl != null else {"circuits": {}}
		for c_v: Variant in fx.get("circuits", []):
			var c: Dictionary = c_v
			var cid := str(c["id"])
			var bi := str((idx["circuits"] as Dictionary).get(cid, ""))
			var words := "%d A" % int(c.get("amps", 15.0))
			if bi != "" and mdl != null:
				words = BreakerTrip.state_words((mdl.get_item(bi).get("specs", {}) as Dictionary))
			box.add_child(KVRow.make(str(c.get("name", cid)), words))
			var tripped := bi != "" and bool((mdl.get_item(bi).get("specs", {}) as Dictionary).get("tripped", false))
			var rs := Button.new()
			rs.name = "svc_reset_%s" % cid.replace(".", "_")
			rs.text = "Reset %s" % str(c.get("name", cid))
			UITheme.style_button(rs)
			rs.focus_mode = Control.FOCUS_NONE
			rs.disabled = not tripped
			rs.pressed.connect(func() -> void:
				var sgv := HouseServices.view(main())
				if sgv != null and bi != "":
					sgv.call("reset_breaker", bi)
				m.set("_insp_dirty", true), CONNECT_DEFERRED)
			box.add_child(rs)
	if mdl != null and iid != "":
		_runs_card(box, mdl, iid, fid)
	var ch := HouseAutowire.choices_of(doc())
	for r_v: Variant in doc().get("runs", []):          # what the automatic plan brought here
		var r: Dictionary = r_v
		if str(r["to"]) != fid and not (str(r["from"]) == fid and kind == "drain"):
			continue
		var cd := HouseAutowire.conduit_for(r, ch)
		box.add_child(KVRow.make({"power": "Cable", "cold": "Cold water", "hot": "Hot water", "drain": "Drain", "vent": "Vent", "gas": "Gas"}.get(str(r["svc"]), "Run"),
			"%s · %.1f m" % [str(ConduitSpecs.row(str(cd["type"]), cd["style"]).get("label", "")), HouseRunRouter.length(HouseAutowire.path_of(r))]))
	var rm := Button.new()
	rm.name = "svc_remove"
	rm.text = "Remove fixture"
	UITheme.style_button(rm)
	rm.focus_mode = Control.FOCUS_NONE
	rm.pressed.connect(func() -> void: on_remove(fid), CONNECT_DEFERRED)
	box.add_child(rm)


func _runs_card(box: VBoxContainer, mdl: GraphModel, iid: String, fid: String) -> void:
	var checks := ProcessChecks.run(mdl.items, mdl.connections)
	for c: Dictionary in HouseServices.runs_of(mdl, prop_id()):
		if str(c.get("source_item_id", "")) != iid and str(c.get("target_item_id", "")) != iid:
			continue
		var cid := str(c["id"])
		var svc := str(c.get("house_service", "run"))
		box.add_child(SectionHeader.make("%s run" % svc.capitalize()))
		box.add_child(KVRow.make("Length", "%.1f m" % float(c.get("route_length_m", 0.0))))
		if svc == "duct":
			box.add_child(KVRow.make("Airflow", "%d CFM · %d\" round" % [int(c.get("duct_cfm", 0)), int(c.get("duct_size_in", 6))]))
			var note := Label.new()
			note.name = "svc_duct_note"
			note.text = str(c.get("duct_note", HouseZones.DUCT_NOTE))
			note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			note.custom_minimum_size = Vector2(120, 0)
			note.add_theme_font_size_override("font_size", UITheme.FONT_XS)
			note.add_theme_color_override("font_color", UITheme.C_TEXT_M)
			box.add_child(note)
		if svc == "drain":
			var y0 := float(c.get("invert_in_m", NAN))
			var y1 := float(c.get("invert_out_m", NAN))
			var len_m := float(c.get("route_length_m", 0.0))
			if not is_nan(y0) and not is_nan(y1) and len_m > 0.1:
				box.add_child(KVRow.make("Fall", "%.2f %%" % ((y0 - y1) / len_m * 100.0)))
		for ch: Dictionary in checks:
			if (ch.get("ids", []) as Array).has(cid):
				var l := Label.new()
				l.text = str(ch["text"])
				l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				l.custom_minimum_size = Vector2(120, 0)
				l.add_theme_font_size_override("font_size", UITheme.FONT_XS)
				l.add_theme_color_override("font_color", UITheme.C_WARN)
				box.add_child(l)
		var row := HBoxContainer.new()
		var eb := Button.new()
		eb.name = "svc_edit_route_%s" % cid
		eb.text = "Edit route"
		UITheme.style_button(eb)
		eb.focus_mode = Control.FOCUS_NONE
		eb.pressed.connect(func() -> void: edit_route(cid), CONNECT_DEFERRED)
		row.add_child(eb)
		var pb := Button.new()
		pb.name = "svc_open_process_%s" % cid
		pb.text = "Open in Process"
		UITheme.style_button(pb)
		pb.focus_mode = Control.FOCUS_NONE
		pb.pressed.connect(func() -> void: open_in_process(cid), CONNECT_DEFERRED)
		row.add_child(pb)
		var db := Button.new()
		db.name = "svc_run_remove_%s" % cid
		db.text = "Remove run"
		UITheme.style_button(db)
		db.focus_mode = Control.FOCUS_NONE
		db.pressed.connect(func() -> void:
			HouseServices.remove_run(main(), cid)
			refresh_marks()
			m.set("_insp_dirty", true), CONNECT_DEFERRED)
		row.add_child(db)
		box.add_child(row)


func edit_route(cid: String) -> void:
	var loader: Node = m.get("_loader") as Node
	m.call("close")
	if loader != null and loader.has_method("open_route_tools_on"):
		loader.call("open_route_tools_on", cid, "route_bend")


func open_in_process(cid: String) -> void:
	var sgv := HouseServices.view(main())
	m.call("close")
	if sgv != null and sgv.has_method("open_run_in_process"):
		sgv.call("open_run_in_process", cid)


## The 3D panels drawn for fixture `fid` (the designer's studio and the world).
func _panel_nodes(fid: String) -> Array:
	var out: Array = []
	if m == null or not m.is_inside_tree():
		return out
	for n: Node in m.get_tree().get_nodes_in_group("vehicle_walk_in"):
		if n is LoadCenterNode and (n as LoadCenterNode).panel_id == fid:
			out.append(n)
	return out


func _panel_inside(fid: String) -> bool:
	for n: LoadCenterNode in _panel_nodes(fid):
		if n.show_inside():
			return true
	return false


func _set_panel_inside(fid: String, on: bool) -> void:
	for n: LoadCenterNode in _panel_nodes(fid):
		n.set_show_inside(on)
