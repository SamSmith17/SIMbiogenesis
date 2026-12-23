class_name HouseBackupNode
extends Node3D

## A house's backup generator, its pad and its cord in the world (F-061 P3a):
## HouseBackupMesh drawn in the house's plan frame, beside the rooms. Made by
## HouseInteriorBuilder after the house is built (attach_all); rebuilt with the house.
## The crosshair starts and stops the generator and moves the switch (P4b), with a state
## light on each.

const NAME := "BackupPower"
const FAR_M := 120.0
## The crosshair works the generator and the transfer switch (F-061 P4b): VehicleWalkIn's
## duck-typed door API, like the panel. Index i is `_picks[i]`.
const GROUP := "vehicle_walk_in"
const REACH_M := 2.6
const LAMP_S := 0.5
const LAMP_COLORS := {"green": Color(0.25, 0.95, 0.35), "amber": Color(1.0, 0.68, 0.15),
	"red": Color(1.0, 0.18, 0.12), "dark": Color(0.10, 0.10, 0.10)}

static var _mats: Dictionary = {}

const TAG_TICK_S := 0.25
const TAG_FADE_PER_S := 5.0

var _tags: Array = []
var _tick := 0.0
var _want: Dictionary = {}       ## tag name -> shown
var _picks: Array = []
var _lamps: Dictionary = {}      ## pick id -> MeshInstance3D
var _lamp_state: Dictionary = {} ## pick id -> colour name shown
var _last_dist := INF
var _prop_id := ""


func _ready() -> void:
	if _picks.is_empty():
		return
	add_to_group(GROUP)
	var n: Node = get_parent()
	while n != null and _prop_id == "":
		var v: Variant = n.get("prop_id")
		if v != null and str(v) != "":
			_prop_id = str(v)
		n = n.get_parent()
	var tm := Timer.new()
	tm.name = "LampTimer"
	tm.wait_time = LAMP_S
	tm.autostart = true
	tm.timeout.connect(refresh_lamps)
	add_child(tm)
	refresh_lamps.call_deferred()


func _main() -> Node:
	var n: Node = self
	while n != null:
		if str(n.name) == "Main":
			return n
		n = n.get_parent()
	return get_tree().current_scene if is_inside_tree() else null


## The house's power now ({} while it runs from the site), and its group.
func power_now() -> Dictionary:
	var main := _main()
	var v := HouseServices.view(main) if main != null else null
	var mdl := HouseServices.model_of(main) if main != null else null
	if v == null or mdl == null or _prop_id == "" or not v.has_method("house_power_now"):
		return {}
	var gid := str(HouseServices.group_of(mdl, _prop_id).get("id", ""))
	if gid == "":
		return {}
	var now: Dictionary = v.call("house_power_now", gid)
	now["group"] = gid
	now["view"] = v
	return now


## The state lights: the generator's (green running, amber starting or cooling, red out of
## fuel or overloaded, dark off) and the switch's (green on the utility, amber on the backup).
func refresh_lamps() -> void:
	var now := power_now()
	var smp: Dictionary = now.get("sample", {})
	for id: String in _lamps:
		var col := "dark"
		if not smp.is_empty():
			if id == "generator":
				match str(smp.get("gen", "off")):
					"running":
						col = "green"
					"starting", "warming", "cooling":
						col = "amber"
					"tripped", "empty":
						col = "red"
			else:
				match str(smp.get("pos", "utility")):
					"utility":
						col = "green" if bool(smp.get("u", true)) else "red"
					"alternate":
						col = "amber"
		if str(_lamp_state.get(id, "")) == col:
			continue
		_lamp_state[id] = col
		var mi := _lamps[id] as MeshInstance3D
		var mt := mi.material_override as StandardMaterial3D
		mt.albedo_color = LAMP_COLORS[col]
		mt.emission = LAMP_COLORS[col]
		mt.emission_energy_multiplier = 0.0 if col == "dark" else 2.5


## The light shown on a pick ("green" | "amber" | "red" | "dark"), for checks.
func lamp_color(id: String) -> String:
	return str(_lamp_state.get(id, ""))


func pick_count() -> int:
	return _picks.size()


func pick_index(id: String) -> int:
	for i in _picks.size():
		if str((_picks[i] as Dictionary)["id"]) == id:
			return i
	return -1


## The middle of a pick in the world, for checks that aim at it.
func pick_world(id: String) -> Vector3:
	var i := pick_index(id)
	if i < 0:
		return Vector3.INF
	return global_transform * ((_picks[i] as Dictionary)["box"] as Transform3D).origin


func door_at(origin: Vector3, dir: Vector3) -> int:
	_last_dist = INF
	var inv := global_transform.affine_inverse()
	var o := inv * origin
	var dv := (inv.basis * dir).normalized()
	var best := -1
	for i in _picks.size():
		var pk: Dictionary = _picks[i]
		var bi := (pk["box"] as Transform3D).affine_inverse()
		var sz: Vector3 = pk["size"]
		var hit: Variant = AABB(-sz * 0.5, sz).intersects_ray(bi * o, (bi.basis * dv).normalized())
		if hit == null:
			continue
		var t := (global_transform * ((pk["box"] as Transform3D) * (hit as Vector3))).distance_to(origin)
		if t <= REACH_M and t < _last_dist:
			_last_dist = t
			best = i
	return best


func door_dist(_idx: int) -> float:
	return _last_dist


func _what(idx: int, smp: Dictionary) -> Array:
	if idx < 0 or idx >= _picks.size():
		return ["", "", null]
	var id := str((_picks[idx] as Dictionary)["id"])
	if id == "generator":
		var gen := str(smp.get("gen", "off"))
		if GraphHousePower.GEN_RUNNING.has(gen):
			return ["Stop the generator", "gen_stop", null]
		if not smp.is_empty() and float(smp.get("fuel_l", 1.0)) <= 0.0:
			return ["Refuel the generator", "refuel", null]
		return ["Start the generator", "gen_start", null]
	if str(smp.get("pos", "utility")) == "alternate":
		return ["Move to utility", "transfer", "utility"]
	return ["Move to generator", "transfer", "alternate"]


func prompt_for(idx: int) -> String:
	return str(_what(idx, power_now().get("sample", {}))[0])


## Does what the prompt says; a refusal is said as a toast.
func toggle(idx: int) -> void:
	var now := power_now()
	var w := _what(idx, now.get("sample", {}))
	if str(w[1]) == "":
		return
	var why := "This house has no utility service of its own"
	if now.has("view"):
		why = str((now["view"] as Object).call("house_power_op", str(now["group"]), str(w[1]), w[2]))
	if why != "":
		var main := _main()
		if main != null and main.has_method("show_toast"):
			main.call("show_toast", why)
	refresh_lamps()
	last_refusal = why


var last_refusal := ""


## Which tags the camera looks at, four times a second; each fades in and out.
func _process(delta: float) -> void:
	if _tags.is_empty():
		set_process(false)
		return
	_tick -= delta
	if _tick <= 0.0:
		_tick = TAG_TICK_S
		var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
		for lb_v: Variant in _tags:
			var lb := lb_v as Label3D
			if lb == null:
				continue
			var on := false
			if cam != null:
				var n_w := (global_transform.basis * (lb.get_meta("tag_n", Vector3.ZERO) as Vector3))
				on = HouseBackupParts.tag_looked_at(cam.global_position, -cam.global_transform.basis.z,
					lb.global_position, n_w.normalized() if n_w.length() > 1e-4 else Vector3.ZERO)
			_want[lb.name] = on
	for lb_v: Variant in _tags:
		var lb := lb_v as Label3D
		if lb == null:
			continue
		var a := lb.modulate.a
		var to := 1.0 if bool(_want.get(lb.name, false)) else 0.0
		if is_equal_approx(a, to):
			continue
		a = move_toward(a, to, delta * TAG_FADE_PER_S)
		lb.modulate.a = a
		lb.outline_modulate = Color(0, 0, 0, a * 0.85)
		lb.visible = a > 0.01


## The tag looked at now, "" when none (checks).
func shown_tags() -> PackedStringArray:
	var out := PackedStringArray()
	for lb_v: Variant in _tags:
		var lb := lb_v as Label3D
		if lb != null and lb.visible and lb.modulate.a > 0.5:
			out.append(lb.text)
	return out


## Adds the node under `inner` (the rooms' frame) when the plan has a generator.
static func attach_all(inner: Node3D, spec: Dictionary) -> void:
	var plan_v: Variant = spec.get("plan")
	if inner == null or not (plan_v is Dictionary):
		return
	var doc := HouseDoc.normalize((plan_v as Dictionary).duplicate(true))
	var tag_list := HouseBackupParts.tags(doc)
	var placed := bool((HouseBackupParts.of(doc)["generator"] as Dictionary)["placed"])
	var picks := HouseBackupParts.pick_boxes(doc)
	if not placed and tag_list.is_empty() and picks.is_empty():
		return
	var n := HouseBackupNode.new()
	n.name = NAME
	n._picks = picks
	var lamps := Node3D.new()
	lamps.name = "Lamps"
	n.add_child(lamps)
	for pk: Dictionary in picks:
		var lm := MeshInstance3D.new()
		lm.name = "Lamp_" + str(pk["id"])
		var sm := SphereMesh.new()
		sm.radius = 0.016
		sm.height = 0.032
		sm.radial_segments = 12
		sm.rings = 6
		lm.mesh = sm
		var mt := StandardMaterial3D.new()
		mt.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mt.albedo_color = LAMP_COLORS["dark"]
		mt.emission_enabled = true
		mt.emission = LAMP_COLORS["dark"]
		mt.emission_energy_multiplier = 0.0
		lm.material_override = mt
		lm.position = pk["lamp"]
		lm.visibility_range_end = 40.0
		lm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		lm.set_meta("skip_prop_collision", true)
		lamps.add_child(lm)
		n._lamps[str(pk["id"])] = lm
	if placed:
		var hm := HouseBackupMesh.build(doc)
		var kept: Array = []
		var mesh := hm.to_mesh(HouseBackupMesh.SURFACES, kept)
		var mi := MeshInstance3D.new()
		mi.name = "Mesh"
		mi.mesh = mesh
		for s in kept.size():
			mi.set_surface_override_material(s, mat(str(kept[s])))
		mi.visibility_range_end = FAR_M
		mi.visibility_range_end_margin = 4.0
		mi.set_meta("skip_prop_collision", true)
		n.add_child(mi)
	var tags_root := Node3D.new()
	tags_root.name = "Tags"
	n.add_child(tags_root)
	for t: Dictionary in tag_list:
		var lb := Label3D.new()
		lb.name = "Tag_" + str(t["id"])
		lb.text = str(t["text"])
		lb.position = t["pos"]
		lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lb.pixel_size = 0.0011
		lb.font_size = 40
		lb.outline_size = 10
		lb.modulate = Color(1, 1, 1, 0)
		lb.outline_modulate = Color(0, 0, 0, 0)
		lb.visible = false
		lb.set_meta("tag_n", t["n"])
		lb.font = UITheme.font("semibold")
		tags_root.add_child(lb)
	n._tags = tags_root.get_children()
	n.set_meta("skip_prop_collision", true)
	n.set_meta("storey", 0)
	inner.add_child(n)


static func mat(kind: String) -> StandardMaterial3D:
	if _mats.has(kind):
		return _mats[kind]
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	match kind:
		"pad":
			m.roughness = 0.95
		"frame":
			m.roughness = 0.45
			m.metallic = 0.3
		"body":
			m.roughness = 0.4
			m.metallic_specular = 0.5
		"dark":
			m.roughness = 0.7
		"cord":
			m.roughness = 0.55
	_mats[kind] = m
	return m
