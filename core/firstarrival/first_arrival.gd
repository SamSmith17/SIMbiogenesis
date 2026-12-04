class_name FirstArrival
extends RefCounted

## The first arrival (F-041 P3): on a new world, or on any empty world the
## player accepts it on, a convoy drives in at dawn with ten people and a
## StarShade in crates, and the crew builds it. Written as EVENTS on the
## existing schedule (ARRIVE at dawn, DEPLOY after the last vehicle parks) and
## ordinary prop records, so the clock runs, scrubs and saves it like any
## other world; nothing here is a cutscene.
##
## begin() builds the world: the week's tanks (CampProvisioning "week"), the
## crew, the convoy (a bus, a cargo truck or two, a camper van) with the kit
## stowed in the truck, and the schedule. The pure parts are
## ArrivalWorldRules / FirstArrivalKit; the world half of a design is
## SiteBlueprintApplier.
##
## world.json keeps `first_arrival` = {state: offered | running | done |
## declined, template, season, started_abs_h, arrive_h, deploy_h, rules:
## "real" | "off", trucks}. "real" locks this computer's testing switches out
## of the world (PopTestPrefs.set_real_rules).

const KEY := "first_arrival"
const TEMPLATE_ID := "starshade_v1"
## Every prop the opening places carries this key = true (a restart finds them).
const PROP_TAG := "first_arrival"
const CLAIM := "convoy_follow"
## The convoy's vehicles set off this far apart (F-041 P9): close enough to
## read as one convoy, far enough that a follower's look-ahead for people and
## vehicles in its way (DriveYields) does not reach the one in front.
const CONVOY_HEADWAY_H := 24.0 / 3600.0
const Site := preload("res://core/simkit/simkit_site.gd")
const Builder := preload("res://core/simkit/simkit_builder.gd")

const STATE_OFFERED := "offered"
const STATE_RUNNING := "running"
const STATE_DONE := "done"
const STATE_DECLINED := "declined"


# --- the world's record ----------------------------------------------------------

static func read_state() -> Dictionary:
	var rec := WorldSession.active_record()
	var s: Variant = rec.get(KEY, {})
	return (s as Dictionary).duplicate(true) if s is Dictionary else {}


static func write_state(state: Dictionary) -> bool:
	var rec := WorldSession.active_record()
	if rec.is_empty():
		return false
	rec[KEY] = state.duplicate(true)
	return WorldStore.save_record(rec)


static func set_state_field(key: String, value: Variant) -> void:
	var s := read_state()
	s[key] = value
	write_state(s)


## Every world load: this world's rules decide whether the testing switches
## reach it. Safe to call on any world (no record = no lock).
static func apply_world_rules() -> void:
	PopTestPrefs.set_real_rules(ArrivalWorldRules.rules_lock(read_state()))


## The "Real rules" chip's choice: turn the lock off for this world (or on).
static func set_rules(rules: String) -> void:
	var s := read_state()
	if s.is_empty():
		return
	s["rules"] = "real" if rules == "real" else "off"
	write_state(s)
	apply_world_rules()


# --- the offer -------------------------------------------------------------------

static func _under_test_harness() -> bool:
	var args := OS.get_cmdline_user_args()
	if args.has("--first-arrival-offer"):
		return false
	for a in args:
		var s := str(a)
		if s.begins_with("--capture") or s.begins_with("--run-script") or s.begins_with("--sculpt-test"):
			return true
	return false


## True when this world should be offered the arrival: it has never been
## offered, it is empty, and no test run is driving it.
static func should_offer(main: Node) -> bool:
	if _under_test_harness() or not read_state().is_empty():
		return false
	return world_is_empty(main)


static func world_is_empty(main: Node) -> bool:
	var sgv := ServiceLocator.graph()
	var loader: Node = main.find_child("TerrainLoader", true, false) if main != null else null
	if sgv == null or loader == null:
		return false
	var model: GraphModel = sgv.get("model")
	return model != null and ArrivalWorldRules.is_empty_world(model.items, loader.call("placed_prop_records"))


## Show the offer card on an empty, never-offered world. The state is stamped
## "offered" so it is shown once; Start / Not now / No thanks all leave it.
static func offer_if_empty(main: Node) -> bool:
	if not should_offer(main) or not main.has_method("show_first_arrival_offer"):
		return false
	write_state({"state": STATE_OFFERED, "template": TEMPLATE_ID, "rules": "real"})
	main.call("show_first_arrival_offer")
	return true


static func decline() -> void:
	var s := read_state()
	s["state"] = STATE_DECLINED
	write_state(s)


# --- the pure shape of the opening -----------------------------------------------

## The world block of the template with the convoy filled in from the kit
## plan: [bus, cargo truck(s), van], each truck a ready `spec`.
static func world_block(tmpl: Dictionary, trucks: Array) -> Dictionary:
	var world: Dictionary = (tmpl.get("world", {}) as Dictionary).duplicate(true)
	var vehicles: Array = []
	for v in (world.get("vehicles", []) as Array):
		var vd: Dictionary = v
		if bool(vd.get("truck", false)):
			for i in trucks.size():
				var tv: Dictionary = {"spec": (trucks[i] as Dictionary)["spec"], "name": "truck %d" % (i + 1),
					"at": [float((vd["at"] as Array)[0]) + 6.0 * float(i), float((vd["at"] as Array)[1])],
					"yaw": float(vd.get("yaw", 0.0))}
				vehicles.append(tv)
		else:
			vehicles.append(vd)
	world["vehicles"] = vehicles
	return world


## The index into the placed vehicle list of the i-th cargo truck (the trucks
## follow the bus in world_block's order).
static func truck_vehicle_index(tmpl: Dictionary, i: int) -> int:
	var idx := 0
	for v in ((tmpl.get("world", {}) as Dictionary).get("vehicles", []) as Array):
		if bool((v as Dictionary).get("truck", false)):
			return idx + i
		idx += 1
	return -1


## Where each crate of a unit stands once built (east, south of the marker):
## the frame on the structure spot, the power cabinet in a row, shiftpods in a row.
static func crate_home(tmpl: Dictionary, unit_id: String, k: int) -> Dictionary:
	var w: Dictionary = tmpl.get("world", {})
	var pw: Dictionary = w.get("power", {})
	match unit_id:
		"frame":
			var s: Dictionary = w.get("structure", {})
			return {"at": s.get("at", [0, -44]), "yaw": float(s.get("yaw", 180.0))}
		"controller":
			return {"at": pw.get("controller_at", [14, -18]), "yaw": float(pw.get("yaw", 0.0))}
		"battery":
			var b: Array = pw.get("bank_at", [14, -15])
			return {"at": [float(b[0]) + float(pw.get("bank_step", 1.2)) * float(k), float(b[1])],
				"yaw": float(pw.get("yaw", 0.0))}
		"shiftpod":
			var sp: Array = w.get("shiftpods_at", [-14, 6])
			var st: Array = w.get("shiftpod_step", [3.2, 0.0])
			return {"at": [float(sp[0]) + float(st[0]) * float(k), float(sp[1]) + float(st[1]) * float(k)], "yaw": 0.0}
	return {"at": [0, 0], "yaw": 0.0}


## The lead driving vehicle at `abs_h`: {id, pos, yaw} of the one that has been
## on the road longest, {} when none is driving.
static func lead_driving(records: Array, abs_h: float) -> Dictionary:
	var best := {}
	var best_start := INF
	for r in records:
		var rec: Dictionary = r
		if not (rec.get("arrival") is Dictionary) and not (rec.get("departure") is Dictionary):
			continue
		var pose := VehicleDrive.pose_of(rec, abs_h)
		if str(pose.get("state", "")) != VehicleDrive.STATE_DRIVING:
			continue
		var a: Variant = rec.get("arrival")
		var start := float((a as Dictionary).get("start_h", 0.0)) if a is Dictionary else 0.0
		if start < best_start:
			best_start = start
			best = {"id": str(rec.get("id", "")), "pos": pose["pos"], "yaw": float(pose["yaw"])}
	return best


# --- open ground in a city (F-041 P8) ---------------------------------------------

## Whether the site is urban and, when its marker's spot is built over, the
## marker moved to the nearest open ground the camp's layout fits on.
## {urban, moved_to?: [x, z], from: [x, z]}.
static func city_ground(main: Node, loader: Node, tmpl: Dictionary) -> Dictionary:
	var c := SiteCentre.xz(main)
	var blds: Array = []
	for b in loader.call("get_osm_buildings"):
		var poly: PackedVector2Array = (b as Dictionary).get("points", PackedVector2Array())
		if poly.size() >= 3 and poly[0].distance_to(c) < ArrivalWorldRules.OPEN_SEARCH_M + 300.0:
			blds.append(poly)
	var out := {"urban": ArrivalWorldRules.is_urban(c, blds), "from": [c.x, c.y]}
	if not bool(out["urban"]):
		return out
	var fps := blds.duplicate()
	var g: RoadGraph = loader.call("road_graph", true) if loader.has_method("road_graph") else null
	if g != null:
		for e in g.e_a.size():
			var a := g.nodes[g.e_a[e]]
			var b2 := g.nodes[g.e_b[e]]
			if a.distance_to(c) > ArrivalWorldRules.OPEN_SEARCH_M + 200.0:
				continue
			fps.append(ArrivalWorldRules.corridor(a, b2, float(g.e_half[e]) + 1.0))
	var rect := ArrivalWorldRules.layout_rect(tmpl)
	var at := ArrivalWorldRules.open_centre(c, rect, fps)
	if not at.is_finite() or at.distance_to(c) < 0.5:
		return out
	var soi := main.get_tree().root.get_node_or_null("SoiService") if main.is_inside_tree() else null
	if soi != null and soi.has_method("set_center_xz"):
		soi.call("set_center_xz", at.x, at.y)
		out["moved_to"] = [at.x, at.y]
		print("first_arrival: the marker stood on built-over ground; moved %.0f m to open ground at %.1f, %.1f" % [
			at.distance_to(c), at.x, at.y])
	return out


# --- the opening -----------------------------------------------------------------

## Build the opening on the loaded world. opts: season ("spring" ...), force
## (skip the empty-world check), and a "kit" override for tests. Returns
## {ok, reason, t0, arrive_h, deploy_h, trucks, notes, kits}.
static func begin(main: Node, opts: Dictionary = {}) -> Dictionary:
	var out := {"ok": false, "reason": ""}
	var sgv := ServiceLocator.graph()
	var loader: Node = main.find_child("TerrainLoader", true, false) if main != null else null
	if sgv == null or loader == null:
		out["reason"] = "there is no world to start on"
		return out
	var model: GraphModel = sgv.get("model")
	if not bool(opts.get("force", false)) and not ArrivalWorldRules.is_empty_world(
			model.items, loader.call("placed_prop_records")):
		out["reason"] = "this world already has things built on it"
		return out
	var tmpl := FirstArrivalKit.template()
	var kit: Dictionary = tmpl.get("kit", {})
	var season := str(opts.get("season", ArrivalWorldRules.DEFAULT_SEASON))
	var lat := float(main.get("latitude"))
	var lon := float(main.get("longitude"))
	var year := int(main.get("year"))
	var dawn := ArrivalWorldRules.start_abs_h(season, lat, lon, year)
	var t0 := dawn - float(tmpl.get("lead_in_h", 0.15))
	var d: Dictionary = main.get("clock").call("abs_hours_to_date", t0)

	# The kit: which trucks it needs.
	var plan := FirstArrivalKit.plan_trucks(kit)
	if not bool(plan["ok"]):
		out["reason"] = "the kit does not fit %d cargo trucks" % FirstArrivalKit.MAX_TRUCKS
		return out
	var trucks: Array = plan["trucks"]

	PopTestPrefs.set_real_rules(true)
	main.set("time_scale", 0.0)
	# In a city the camp needs open ground: the marker moves to the nearest
	# patch the layout fits on, clear of buildings and roads (F-041 P8).
	var city := city_ground(main, loader, tmpl)
	var urban := bool(city.get("urban", false))
	if city.has("moved_to"):
		out["moved_to"] = city["moved_to"]
	var ap := SiteBlueprintApplier.new()
	if not ap.setup(main, PROP_TAG, {PROP_TAG: true}):
		out["reason"] = "the world is not ready"
		return out
	var world := world_block(tmpl, trucks)
	var sd: Object = sgv.call("site_deploy")

	# 1. The graph: the crew, their loads, a week of supplies.
	var design := tmpl.duplicate(true)
	design["start"] = {"year": int(d["year"]), "month": int(d["month"]), "day": int(d["day"]),
		"hour": float(d["day_time"])}
	design["_keep_environment"] = true
	var built := Site.apply(main, sgv, design)
	if not bool(built.get("ok", false)):
		out["reason"] = "the graph did not build: %s" % str((built.get("errors", []) as Array).slice(0, 2))
		return out
	ap.ids = built["ids"]
	await Site.ensure_weather(main, t0)
	var hab_id := str((ap.ids.get("hab", [""]) as Array)[0])
	sgv.call("provision_habitat", hab_id, str(tmpl.get("provision", "week")))
	sgv.get("_resource_flow").call("clear_timelines")
	await ap.frames(3)

	# 2. The gate and the convoy. The old schedule goes first: its ARRIVE
	# events would give the new vehicles a drive in, and a vehicle on its
	# way is no host, so no crate would stow in it.
	sd.call("clear")
	await ap.frames(2)
	# A city has no gate: the convoy stops at the kerb and parks on the street.
	if not urban:
		ap.place_gate(world)
	var vehicle_ids: Array = []
	for vid in await ap.place_vehicles(world):
		vehicle_ids.append(vid)
	await ap.frames(5)

	# 3. The kit as props: power first (the controller before the banks that
	# wire to it, the frame last: its array wires to the controller).
	var by_truck := {}   # instance id -> truck index
	for ti in trucks.size():
		for inst in ((trucks[ti] as Dictionary)["unit_ids"] as Array):
			by_truck[str(inst)] = ti
	var ctrl_item := ""
	var units_by_id := {}
	for u in FirstArrivalKit.units(kit):
		units_by_id[str((u as Dictionary)["id"])] = u
	for uid in ["controller", "battery", "frame", "shiftpod"]:
		var u: Dictionary = units_by_id.get(uid, {})
		for k in int(u.get("count", 0)):
			var home := crate_home(tmpl, uid, k)
			var p := ap.at(home["at"])
			var extras := ap.stamp((u["record"] as Dictionary).duplicate(true))
			extras["yaw"] = float(home["yaw"])
			var res := PlacedPropService.place_model_at_xz(main, str(u["model_id"]), p.x, p.y, extras)
			if not bool(res.get("ok", false)):
				ap.notes.append("%s %d was not placed" % [uid, k])
				continue
			var pid := str(res["prop_id"])
			await _wait_bound(main, pid, uid)
			if uid == "controller":
				ctrl_item = str(PlacedPropService.get_prop_record(main, pid).get("graph_item_id", ""))
			var truck_idx := int(by_truck.get("%s#%d" % [uid, k], -1))
			ap.kits.append({"pid": pid, "x": p.x, "z": p.y, "yaw": float(home["yaw"]), "stow": true,
				"truck": truck_idx})
	await ap.frames(8)

	# 4. The loads on the inverter.
	var wired := 0
	if not ctrl_item.is_empty():
		for lid in (tmpl.get("ac_loads", []) as Array):
			for iid: String in (ap.ids.get(str(lid), []) as Array):
				Builder._ac(model, ctrl_item, iid)
				wired += 1
	else:
		ap.notes.append("no controller node: the loads are not wired")

	# 5. The people's spaces, then the kits packed and stowed in the trucks.
	var bridge: Object = sgv.call("npc_population_bridge")
	for i in 240:
		if bridge != null:
			break
		await main.get_tree().process_frame
		bridge = sgv.call("npc_population_bridge")
	var n_spaces := ap.tag_spaces(bridge, design)
	var truck_hosts: Array = []
	for ti in trucks.size():
		var vi := truck_vehicle_index(tmpl, ti)
		truck_hosts.append(str(vehicle_ids[vi]) if vi >= 0 and vi < vehicle_ids.size() else "")
	var stowed: int = await ap.pack_and_stow_kits("", truck_hosts)

	# 6. The schedule: ARRIVE at dawn, DEPLOY after the last vehicle parks.
	sd.call("clear")
	var sched: Dictionary = await ap.schedule_arrive_deploy(vehicle_ids, dawn, float(tmpl.get("deploy_gap_h", 0.25)),
		float(tmpl.get("convoy_headway_h", CONVOY_HEADWAY_H)))
	ap.set_crew_labour()

	# 7. Where the player stands, the date, the speed.
	main.call("set_absolute_hours", t0)
	var pl: Dictionary = world.get("player", {})
	var player: Node3D = main.get_node_or_null("Player")
	if player != null and not pl.is_empty():
		var pp := ap.at(pl.get("at", [0, 60]))
		player.global_position = Vector3(pp.x, TerrainSurfaceQuery.ground_height_at(main, pp.x, pp.y) + 0.2, pp.y)
		var la := ap.at(pl.get("look_at", [0, 0]))
		player.rotation.y = atan2(-(la.x - pp.x), -(la.y - pp.y))
	var insp: Variant = sgv.get("_inspector_panel")
	if insp != null and insp.has_method("sync_all_load_automations"):
		insp.call("sync_all_load_automations", model)
	sgv.set("_autosave_pending", true)
	sgv.call("_flush_graph_autosave")
	main.set("time_scale", float(world.get("time_scale", 1.0 / 60.0)))

	write_state({"state": STATE_RUNNING, "template": TEMPLATE_ID, "season": season,
		"started_abs_h": t0, "arrive_h": float(sched["arrive_h"]), "deploy_h": float(sched["deploy_h"]),
		"rules": "real", "trucks": trucks.size(), "hab": hab_id, "last_park": float(sched["last_park"]),
		"kits": ap.kits.map(func(k: Dictionary) -> String: return str(k["pid"]))})
	apply_world_rules()
	ensure_runtime(main)
	for n in ap.notes:
		print("first_arrival: note: ", n)
	print("first_arrival: %s opening, %d crates (%d stowed in %d trucks), %d loads wired, %d spaces; arrive %.2f, last park %.2f, deploy %.2f" % [
		season, ap.kits.size(), stowed, trucks.size(), wired, n_spaces,
		float(sched["arrive_h"]), float(sched["last_park"]), float(sched["deploy_h"])])
	out.merge({"ok": true, "t0": t0, "arrive_h": float(sched["arrive_h"]),
		"last_park": float(sched["last_park"]), "deploy_h": float(sched["deploy_h"]),
		"trucks": trucks.size(), "notes": ap.notes, "kits": ap.kits, "vehicles": vehicle_ids,
		"stowed": stowed, "hab": hab_id, "controller": ctrl_item}, true)
	return out


## A growth arrival (F-041 P14): a vehicle with `k` new people placed on a
## free slot of the template's `world.growth` (no placed thing within
## GROWTH_CLEAR_M) and routed in alone, setting off
## ArrivalMilestones.GROWTH_LEAD_H from now. Its entry {at_h, vehicle_id, k,
## park_h} joins the record's `growth`; the runtime adds the people at its
## door once it is here. {} when there is no free slot or no world.
const GROWTH_CLEAR_M := 6.0


static func begin_growth(main: Node, k: int = -1) -> Dictionary:
	var loader: Node = main.find_child("TerrainLoader", true, false) if main != null else null
	if loader == null or not loader.has_method("schedule_vehicle_arrivals"):
		return {}
	var state := read_state()
	var growth: Array = (state.get("growth", []) as Array).duplicate(true) if state.get("growth") is Array else []
	var gw: Dictionary = ((FirstArrivalKit.template().get("world", {}) as Dictionary).get("growth", {}) as Dictionary)
	if k < 1:
		k = int(gw.get("k", 2))
	var ap := SiteBlueprintApplier.new()
	if not ap.setup(main, PROP_TAG, {PROP_TAG: true, "growth": true}):
		return {}
	var records: Array = loader.call("placed_prop_records")
	var slot: Array = []
	for sl in (gw.get("slots", []) as Array):
		var p := ap.at([(sl as Array)[0], (sl as Array)[1]])
		var clear := true
		for r in records:
			var rec: Dictionary = r
			var rp := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
			if rp.distance_to(p) < GROWTH_CLEAR_M:
				clear = false
				break
		if clear:
			slot = sl
			break
	if slot.is_empty():
		return {}
	var p2 := ap.at([slot[0], slot[1]])
	var spec := VehicleSpec.to_json_safe(VehiclePresets.builtin(str(gw.get("preset", "van"))))
	var vid := PlacedPropService.place_prepped_at(main, VehicleBuilder.MODEL_ID, {"record_extra":
		ap.stamp({"vehicle_spec": spec, "collision_enabled": true})}, p2.x, p2.y, float(slot[2]))
	if vid.is_empty():
		return {}
	var now := float(main.call("get_absolute_hours"))
	loader.call("schedule_vehicle_arrivals", now + ArrivalMilestones.GROWTH_LEAD_H,
		VehicleDrive.DEFAULT_SPACING_H, [vid])
	var rec2 := PlacedPropService.get_prop_record(main, vid)
	var park := now + ArrivalMilestones.GROWTH_LEAD_H
	if rec2.get("arrival") is Dictionary:
		park = float(VehicleDrive.here_h(rec2["arrival"]))
	var entry := {"at_h": now, "vehicle_id": vid, "k": k, "park_h": park}
	growth.append(entry)
	set_state_field("growth", growth)
	return entry


## Wait (up to ~2 s) for a placed prop's deferred seeder to bind its graph node.
static func _wait_bound(main: Node, pid: String, uid: String) -> void:
	if uid == "shiftpod":
		await main.get_tree().process_frame
		return
	for i in 180:
		await main.get_tree().process_frame
		var rec := PlacedPropService.get_prop_record(main, pid)
		if uid == "frame":
			# The array is the node a linkage structure makes (tag linkage_<id>).
			var sgv := ServiceLocator.graph()
			if sgv != null:
				var tag := PlacedPropService.linkage_array_tag(pid)
				for it in (sgv.get("model") as GraphModel).items:
					if str(((it as Dictionary).get("specs", {}) as Dictionary).get("osm_tag", "")) == tag:
						return
		elif not str(rec.get("graph_item_id", "")).is_empty():
			return


## Create the runtime node (camera stub, the Real rules chip, finishing the record).
static func ensure_runtime(main: Node) -> Node:
	if main == null:
		return null
	var existing := main.get_node_or_null("FirstArrivalRuntime")
	if existing != null:
		return existing
	var rt := FirstArrivalRuntime.new()
	rt.name = "FirstArrivalRuntime"
	main.add_child(rt)
	return rt


## A world load's hook (TerrainLoader): the lock for this world's rules, the
## runtime for a world that has an arrival, then either the arrival the player
## asked for on the picker (`pending`) or the offer on an empty world.
static func on_world_loaded(main: Node, pending: Dictionary = {}) -> void:
	apply_world_rules()
	if not read_state().is_empty() and str(read_state().get("state", "")) in [STATE_RUNNING, STATE_DONE]:
		ensure_runtime(main)
	if bool(pending.get("arrival", false)):
		var r := await begin(main, {"season": str(pending.get("season", ArrivalWorldRules.DEFAULT_SEASON)), "force": true})
		if not bool(r.get("ok", false)):
			push_warning("FirstArrival: the arrival did not start: %s" % str(r.get("reason", "")))
		return
	if not bool(pending.get("resume", false)):
		# A fresh world is offered the arrival once its graph and props are in.
		await main.get_tree().create_timer(3.0).timeout
	offer_if_empty(main)
