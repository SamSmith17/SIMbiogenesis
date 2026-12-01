class_name SiteDeployPlanner
extends RefCounted

## Turns "deploy / pack up the whole site" into Site Projects: which crew
## takes which structure, and the chore rows each structure needs. Pure
## static over plain records so the selftest can run it offline; the
## director (SiteDeployDirector) gathers the inventory and hands the rows to
## NpcPopulationBridge.create_site_project.
##
## An ITEM: {kind: "prop"|"camp", id, label, pos: Vector2, mass_kg,
##   model_id (prop), counts (linkage fab counts, prop), structures (camp)}.
## A CREW:  {iid, home: Vector2, roster, free_chores, free_projects, busy}
##   (busy = projects the crew already has running; optional, 0 if absent).
##
## Labour is priced in PERSON-HOURS from the packed mass (NpcChoreBoard
## credits every worker's hours into one chore): a 34 kg shiftpod is ~1.2 h
## for one person, a 350 kg pallet rack ~4.8 h (forklift class: the machine
## lifts, PackKitter.HANDLING labour_scale). Pack-up is
## PACKUP_SCALE of a deploy. These are estimates, not measurements — nobody
## has timed a festival build; the knobs are here to be tuned.

const HOURS_BASE := 0.4
const KG_PER_HOUR := 40.0
const HOURS_MIN := 0.4
const HOURS_MAX := 24.0
const UNKNOWN_MASS_HOURS := 1.0
const PACKUP_SCALE := 0.6
## A painted camp: person-hours per household structure (tent, awning, car).
const CAMP_HOURS_PER_STRUCTURE := 0.12
const CAMP_HOURS_MIN := 0.3
## People the director pins as ALL HANDS for one event (the full-tier
## budget it is willing to spend); the nearest camps to the work first.
const ALL_HANDS_MAX_PEOPLE := 320
## The whole day: a deploy set for 20:00 starts at 20:00. Sleep still wins.
const WORK_WINDOW := {"start_h": 0.0, "end_h": 24.0}
## People per concurrent project: a crew takes on at most roster / this at a
## time (at least one). Without it a 2-person camp nearest the work was handed
## a dozen projects at once while 20-person camps stood idle (the stuck
## pack-up, measured on Walton 2026-12-01: 15 strikes behind two people).
const PEOPLE_PER_PROJECT := 2
## A crate this close to where its structure stood is built where it is.
const RETURN_MIN_M := 1.0


static func labour_hours(mass_kg: float) -> float:
	if mass_kg <= 0.0:
		return UNKNOWN_MASS_HOURS
	# The handling class scales the lifting (PackKitter.HANDLING).
	var scale := float(PackKitter.handling(PackKitter.handling_for(mass_kg)).get("labour_scale", 1.0))
	return clampf(HOURS_BASE + mass_kg / KG_PER_HOUR * scale, HOURS_MIN, HOURS_MAX)


static func camp_hours(structures: int) -> float:
	return maxf(float(structures) * CAMP_HOURS_PER_STRUCTURE, CAMP_HOURS_MIN)


# ---------------------------------------------------------------------------
# Rows
# ---------------------------------------------------------------------------

## Chore-spec rows for one item and action (deploy / packup). Every prop —
## a Linkage Lab frame included since 2026-10-27 — is drawn piece by piece by
## the shared build site (PalletRackBuildSite) off the project's labour, so
## the rows carry no ghost stamps: only the finish unpacks and the pack packs.
static func rows_for(item: Dictionary, action: String, roster: int = 4) -> Array:
	var kind := str(item.get("kind", "prop"))
	if kind == "camp":
		return _camp_rows(item, action, roster)
	var model_id := str(item.get("model_id", ""))
	var pid := str(item.get("id", ""))
	var h := labour_hours(float(item.get("mass_kg", -1.0)))
	var label := str(item.get("label", "structure"))
	var target := {"kind": "prop", "id": pid}
	var r := maxi(roster, 1)
	if action == SiteDeploySchedule.ACTION_DEPLOY:
		return _with_return_home(item, _deploy_rows(item, model_id, pid, h, label, target, r))
	return _packup_rows(item, pid, h, label, target, r)


## A crate a pack-up carried to a container (`item.home` = where the
## structure stood, recorded by the load-out) is carried back there before
## anything is laid out, so it rebuilds where it was.
static func _with_return_home(item: Dictionary, rows: Array) -> Array:
	var home: Variant = item.get("home")
	if not (home is Dictionary) or not (home as Dictionary).has("x") or not (home as Dictionary).has("z"):
		return rows
	var hd := home as Dictionary
	var dest := Vector2(float(hd["x"]), float(hd["z"]))
	var src: Vector2 = item.get("pos", dest)
	if src.distance_to(dest) < RETURN_MIN_M:
		return rows
	var pid := str(item.get("id", ""))
	var label := str(item.get("label", "structure"))
	var target := {"kind": "prop", "id": pid}
	var row := {}
	var fid := str(item.get("forklift_id", ""))
	if not fid.is_empty() and SiteProject.crate_needs_forklift({"mass_kg": float(item.get("mass_kg", -1.0)),
			"handling": str(item.get("handling", ""))}):
		var park := ForkliftPlanner.park_beside(dest, src)
		row = {
			"task_id": "return", "label": I18n.f("Forklift back to its spot — {label}", {"label": label}),
			"chore_hours": ForkliftPlanner.trip_hours(src.distance_to(dest), 0.0), "priority": 0,
			"min_workers": 1, "max_workers": 1, "exposure": "outdoor", "target": target,
			"carry_to": {"x": dest.x, "z": dest.y}, "forklift_id": fid,
			"effect": {"op": "fork_move", "prop_id": pid, "forklift_id": fid,
				"x": dest.x, "z": dest.y, "y_offset": 0.0, "collision_enabled": true,
				"from_x": src.x, "from_z": src.y, "park_x": park.x, "park_z": park.y,
				"park_yaw": ForkliftPlanner.facing_yaw_deg(park, dest), "clear_home": true},
		}
	else:
		row = {
			"task_id": "return", "label": I18n.f("Carry back to its spot — {label}", {"label": label}),
			"chore_hours": clampf(src.distance_to(dest) / 4000.0 + 0.1, 0.1, 0.6), "priority": 0,
			"min_workers": 1, "max_workers": 2, "exposure": "outdoor", "target": target,
			"carry_to": {"x": dest.x, "z": dest.y},
			"effect": {"op": "move_prop", "prop_id": pid, "x": dest.x, "z": dest.y,
				"y_offset": 0.0, "clear_home": true},
		}
	var out: Array = [row]
	for rr in rows:
		var d := (rr as Dictionary).duplicate(true)
		var deps: Array = d.get("depends_on", [])
		if deps.is_empty():
			d["depends_on"] = ["return"]
		out.append(d)
	return out


static func _deploy_rows(_item: Dictionary, model_id: String, pid: String, h: float,
		label: String, target: Dictionary, r: int) -> Array:
	if model_id == PalletRackBuilder.MODEL_ID:
		return [{
			"task_id": "unpack", "label": I18n.f("Lay out the bundles — {label}", {"label": label}),
			"chore_hours": maxf(h * 0.2, 0.1), "priority": 1,
			"min_workers": 1, "max_workers": mini(3, r), "exposure": "outdoor",
			"target": target,
		}, {
			"task_id": "frames", "label": I18n.f("Raise the frames — {label}", {"label": label}),
			"chore_hours": maxf(h * 0.45, 0.15), "priority": 2,
			"min_workers": mini(4, r), "max_workers": mini(8, maxi(r, 1)),
			"exposure": "outdoor", "depends_on": ["unpack"], "target": target,
		}, {
			"task_id": "decks", "label": I18n.f("Decks, walls and stairs — {label}", {"label": label}),
			"chore_hours": maxf(h * 0.25, 0.1), "priority": 3,
			"min_workers": 1, "max_workers": mini(6, r), "exposure": "outdoor",
			"depends_on": ["frames"], "target": target,
		}, {
			"task_id": "finish", "label": I18n.f("Finish — {label}", {"label": label}),
			"chore_hours": maxf(h * 0.1, 0.05), "priority": 4,
			"min_workers": 1, "max_workers": mini(2, r), "exposure": "outdoor",
			"depends_on": ["decks"], "target": target,
			"effect": {"op": "unpack_prop", "prop_id": pid},
		}]
	return [{
		"task_id": "lay_out", "label": I18n.f("Unpack and lay out — {label}", {"label": label}),
		"chore_hours": maxf(h * 0.25, 0.1), "priority": 1,
		"min_workers": 1, "max_workers": mini(2, r), "exposure": "outdoor",
		"target": target,
	}, {
		"task_id": "assemble", "label": I18n.f("Assemble — {label}", {"label": label}),
		"chore_hours": maxf(h * 0.6, 0.1), "priority": 2,
		"min_workers": 2 if (h > 3.0 and r >= 2) else 1,
		"max_workers": clampi(r, 2, 6) if r >= 2 else 1, "exposure": "outdoor",
		"depends_on": ["lay_out"], "target": target,
	}, {
		"task_id": "finish", "label": I18n.f("Raise and finish — {label}", {"label": label}),
		"chore_hours": maxf(h * 0.15, 0.05), "priority": 3,
		"min_workers": 1, "max_workers": mini(4, r), "exposure": "outdoor",
		"depends_on": ["assemble"], "target": target,
		"effect": {"op": "unpack_prop", "prop_id": pid},
	}]


## Pack-up (rack and generic alike): take it down, then pack it, then —
## with a container or vehicle in reach (`item.loadout` = its door, `host_id`
## the host) — carry the crate to the door and stow it in the bay
## (`stow_in`), remembering where the structure stood (`store_home`).
static func _packup_rows(item: Dictionary, pid: String, h: float,
		label: String, target: Dictionary, r: int) -> Array:
	var p := h * PACKUP_SCALE
	var rows_p: Array = [{
		"task_id": "strip", "label": I18n.f("Take down — {label}", {"label": label}),
		"chore_hours": maxf(p * 0.5, 0.1), "priority": 1,
		"min_workers": 1, "max_workers": mini(4, r), "exposure": "outdoor",
		"target": target,
	}, {
		"task_id": "pack", "label": I18n.f("Pack — {label}", {"label": label}),
		"chore_hours": maxf(p * 0.5, 0.1), "priority": 2,
		"min_workers": 1, "max_workers": mini(3, r), "exposure": "outdoor",
		"depends_on": ["strip"], "target": target,
		"effect": {"op": "pack_prop", "prop_id": pid},
	}]
	var lo: Dictionary = item.get("loadout", {})
	var fid := str(item.get("forklift_id", lo.get("forklift_id", "")))
	if lo.has("x") and lo.has("z") and not fid.is_empty() and item.get("pos") is Vector2 \
			and SiteProject.crate_needs_forklift({"mass_kg": float(item.get("mass_kg", -1.0)),
				"handling": str(item.get("handling", ""))}):
		var src: Vector2 = item["pos"]
		var door := Vector2(float(lo["x"]), float(lo["z"]))
		var park := ForkliftPlanner.park_beside(door, src)
		rows_p.append({
			"task_id": "load_out", "label": I18n.f("Forklift to the container — {label}", {"label": label}),
			"chore_hours": ForkliftPlanner.trip_hours(src.distance_to(door), 0.0), "priority": 3,
			"min_workers": 1, "max_workers": 1, "exposure": "outdoor",
			"depends_on": ["pack"], "target": target,
			"carry_to": {"x": door.x, "z": door.y},
			"forklift_id": fid,
			"effect": {"op": "fork_move", "prop_id": pid, "forklift_id": fid,
				"x": door.x, "z": door.y, "y_offset": 0.0, "collision_enabled": true,
				"from_x": src.x, "from_z": src.y,
				"park_x": park.x, "park_z": park.y,
				"park_yaw": ForkliftPlanner.facing_yaw_deg(park, door), "store_home": true,
				"stow_in": str(lo.get("host_id", ""))},
		})
	elif lo.has("x") and lo.has("z"):
		rows_p.append({
			"task_id": "load_out", "label": I18n.f("Carry to the container — {label}", {"label": label}),
			"chore_hours": 0.15, "priority": 3,
			"min_workers": 1, "max_workers": 1, "exposure": "outdoor",
			"depends_on": ["pack"], "target": target,
			"carry_to": {"x": float(lo["x"]), "z": float(lo["z"])},
			"effect": {"op": "move_prop", "prop_id": pid, "x": float(lo["x"]), "z": float(lo["z"]),
				"store_home": true, "stow_in": str(lo.get("host_id", ""))},
		})
	return rows_p


static func _camp_rows(item: Dictionary, action: String, roster: int) -> Array:
	var cid := str(item.get("id", ""))
	var name := str(item.get("label", "camp"))
	var pos: Vector2 = item.get("pos", Vector2.ZERO)
	var h := camp_hours(int(item.get("structures", 0)))
	var deploy := action == SiteDeploySchedule.ACTION_DEPLOY
	if not deploy:
		h *= PACKUP_SCALE
	var r := maxi(roster, 1)
	return [{
		"task_id": "pitch" if deploy else "strike",
		"label": ("Pitch camp — %s" if deploy else "Strike camp — %s") % name,
		"chore_hours": h, "priority": 1,
		# Two hands when the camp has people to spare; a camp of two or three
		# strikes / pitches with whoever is free (waiting for both of a pair to
		# be awake and idle at once stalled whole-site pack-ups, 2026-12-01).
		"min_workers": 2 if r >= 4 else 1, "max_workers": mini(8, r), "exposure": "outdoor",
		"target": {"kind": "pos", "x": pos.x, "z": pos.y},
		"effect": {"op": "set_camp_built", "camp_id": cid, "built": deploy},
	}]


# ---------------------------------------------------------------------------
# Crews
# ---------------------------------------------------------------------------

## Which crews to pin as ALL HANDS for a set of items: nearest to the
## items' centroid first, until their rosters reach `max_people` (always at
## least one crew). Returns the iids in that order.
static func pick_crews(crews: Array, items: Array, max_people: int = ALL_HANDS_MAX_PEOPLE) -> Array:
	if crews.is_empty():
		return []
	var centre := Vector2.ZERO
	for it in items:
		centre += (it as Dictionary).get("pos", Vector2.ZERO)
	if not items.is_empty():
		centre /= float(items.size())
	var sorted: Array = crews.duplicate()
	sorted.sort_custom(func(a, b) -> bool:
		var da: float = ((a as Dictionary).get("home", Vector2.ZERO) as Vector2).distance_to(centre)
		var db: float = ((b as Dictionary).get("home", Vector2.ZERO) as Vector2).distance_to(centre)
		if absf(da - db) > 1e-6:
			return da < db
		return str((a as Dictionary).get("iid", "")) < str((b as Dictionary).get("iid", "")))
	var out: Array = []
	var people := 0
	for c in sorted:
		var cd := c as Dictionary
		out.append(str(cd.get("iid", "")))
		people += int(cd.get("roster", 0))
		if people >= max_people:
			break
	return out


## Hand every item to the nearest crew that has room on its board (rows +
## one project slot). Greedy, deterministic (items by id, crews by distance).
## Returns {assigned: {iid: [item, …]}, unassigned: [item, …]}.
## How many projects a crew of this size works on at once.
static func project_cap(roster: int) -> int:
	return maxi(1, roster / PEOPLE_PER_PROJECT)


static func assign(items: Array, crews: Array, action: String) -> Dictionary:
	var caps: Dictionary = {}   # iid -> {chores, projects}
	for c in crews:
		var cd := c as Dictionary
		var room := project_cap(int(cd.get("roster", 4))) - int(cd.get("busy", 0))
		caps[str(cd.get("iid", ""))] = {"chores": int(cd.get("free_chores", 0)),
			"projects": mini(int(cd.get("free_projects", 0)), room)}
	var sorted_items: Array = items.duplicate()
	sorted_items.sort_custom(func(a, b) -> bool:
		return str((a as Dictionary).get("id", "")) < str((b as Dictionary).get("id", "")))
	var assigned: Dictionary = {}
	var unassigned: Array = []
	for it in sorted_items:
		var item := it as Dictionary
		var pos: Vector2 = item.get("pos", Vector2.ZERO)
		var order: Array = crews.duplicate()
		order.sort_custom(func(a, b) -> bool:
			var da: float = ((a as Dictionary).get("home", Vector2.ZERO) as Vector2).distance_to(pos)
			var db: float = ((b as Dictionary).get("home", Vector2.ZERO) as Vector2).distance_to(pos)
			if absf(da - db) > 1e-6:
				return da < db
			return str((a as Dictionary).get("iid", "")) < str((b as Dictionary).get("iid", "")))
		var taken := false
		for c in order:
			var iid := str((c as Dictionary).get("iid", ""))
			var need := rows_for(item, action, int((c as Dictionary).get("roster", 4))).size()
			var cap: Dictionary = caps.get(iid, {})
			if cap.is_empty() or int(cap["chores"]) < need or int(cap["projects"]) < 1:
				continue
			cap["chores"] = int(cap["chores"]) - need
			cap["projects"] = int(cap["projects"]) - 1
			if not assigned.has(iid):
				assigned[iid] = []
			(assigned[iid] as Array).append(item)
			taken = true
			break
		if not taken:
			unassigned.append(item)
	return {"assigned": assigned, "unassigned": unassigned}


## The label a project gets: "Deploy: Shiftpod" / "Pack up: Camp Awesome".
static func project_label(item: Dictionary, action: String) -> String:
	var verb := "Deploy" if action == SiteDeploySchedule.ACTION_DEPLOY else "Pack up"
	return "%s: %s" % [verb, str(item.get("label", "structure"))]
