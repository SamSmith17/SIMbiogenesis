class_name SiteBuildQueue
extends RefCounted

## The swarm BUILD QUEUE (F-041 P2): which structures a crew starts now and
## which wait as packed kits, in a site build order the player can reorder.
## Pure static over plain records, so the selftest drives it offline; the
## director (SiteDeployDirector) is the only impure half.
##
## THE RULE. A crew's free hands = roster − Σ crew_for(structures it has in
## progress). The next structure in the order starts while free hands ≥
## crew_for(that structure) (SiteDeployPlanner.crew_for: 4 for a prop, 2 for
## a camp, more when its rows ask). The board-room caps still apply (rows
## and a project slot). A structure goes to the NEAREST crew that can field
## its full crew (roster ≥ crew_need) and has the hands free; it waits when
## only smaller crews are free. Only when NO crew could ever field it does it
## go to the largest crew, with the crew clamped to that roster.
##
## ORDER. `order` is a list of item ids in the order structures are taken
## (an id missing from it goes last, by id). A deploy order puts power first,
## then shelter, water, food, other (`default_order`); a pack-up reads the
## same list reversed. Later items may start before an earlier one that is
## blocked (a small job slips in beside a big one) — the first one still
## waiting is `next_up`.

const CATEGORIES := ["power", "shelter", "water", "food", "other"]

const POWER_WORDS := ["solar", "pv_", "panel", "battery", "bank", "inverter", "controller",
	"wind", "turbine", "hydro", "pelton", "generator", "genset", "csp", "heliostat", "trough",
	"linkage", "starshade", "toroid", "ctrllab", "batterylab"]
const SHELTER_WORDS := ["shiftpod", "dome", "zome", "tent", "house", "cabin", "yurt", "shelter",
	"shed", "earthship", "ez_up", "carport", "rack", "camp_kitchen", "kitchen"]
const WATER_WORDS := ["water", "tank", "cistern", "pond", "pump", "filter", "well", "culvert",
	"penstock", "shower", "toilet", "restroom"]
const FOOD_WORDS := ["greenhouse", "garden", "farm", "grow", "plot", "crop", "terrace", "food",
	"pantry", "orchard"]


## Which build category an item is in: an explicit `item.category`, else
## by the words in its model id and label, else by `item.power` / `item.bound_power`
## (the item is bound to a power source, inverter or bank).
static func category_of(item: Dictionary) -> String:
	var explicit := str(item.get("category", ""))
	if CATEGORIES.has(explicit):
		return explicit
	if bool(item.get("power", false)) or bool(item.get("bound_power", false)):
		return "power"
	if str(item.get("kind", "prop")) == "camp":
		return "shelter"
	var text := (str(item.get("model_id", "")) + " " + str(item.get("label", ""))).to_lower()
	for pair in [["power", POWER_WORDS], ["food", FOOD_WORDS], ["water", WATER_WORDS],
			["shelter", SHELTER_WORDS]]:
		for w in (pair[1] as Array):
			if text.contains(str(w)):
				return str(pair[0])
	return "other"


static func rank_of(item: Dictionary) -> int:
	return CATEGORIES.find(category_of(item))


## Item ids in the default DEPLOY order: power, shelter, water, food, other;
## ties by id.
static func default_order(items: Array) -> Array:
	var sorted: Array = items.duplicate()
	sorted.sort_custom(func(a, b) -> bool:
		var ra := rank_of(a as Dictionary)
		var rb := rank_of(b as Dictionary)
		if ra != rb:
			return ra < rb
		return str((a as Dictionary).get("id", "")) < str((b as Dictionary).get("id", "")))
	var out: Array = []
	for it in sorted:
		out.append(str((it as Dictionary).get("id", "")))
	return out


## The order an action reads: the saved deploy-sense order first (ids not in
## `items` dropped), what it does not name after it by default order; a
## pack-up reads the whole list reversed (power last).
static func effective_order(saved: Array, items: Array, action: String) -> Array:
	var have: Dictionary = {}
	for it in items:
		have[str((it as Dictionary).get("id", ""))] = true
	var out: Array = []
	for id in saved:
		if have.has(str(id)) and not out.has(str(id)):
			out.append(str(id))
	var rest: Array = []
	for it in items:
		if not out.has(str((it as Dictionary).get("id", ""))):
			rest.append(it)
	out.append_array(default_order(rest))
	if action == SiteDeploySchedule.ACTION_PACKUP:
		out.reverse()
	return out


## The deploy-sense list to SAVE for an order shown to the player for
## `action` (the inverse of the reversal in effective_order).
static func stored_order(shown: Array, action: String) -> Array:
	var out: Array = shown.duplicate()
	if action == SiteDeploySchedule.ACTION_PACKUP:
		out.reverse()
	return out


## Move one id up (dir −1) or down (+1) in a shown order; a no-op at the ends.
static func move(shown: Array, id: String, dir: int) -> Array:
	var out: Array = shown.duplicate()
	var i := out.find(id)
	var j := i + (-1 if dir < 0 else 1)
	if i < 0 or j < 0 or j >= out.size():
		return out
	out[i] = out[j]
	out[j] = id
	return out


## What each crew starts now.
## pending: items waiting. crews: [{iid, home: Vector2, roster, free_chores,
## free_projects}]. in_progress: {crew iid: [items it is working]}. order: an
## effective order (ids). Returns {start: {iid: [item, …]}, wait: [item, …]
## (in order), next_up: id of the first waiting item ("" = none)}.
static func release(pending: Array, crews: Array, in_progress: Dictionary, order: Array,
		action: String) -> Dictionary:
	var start: Dictionary = {}
	var wait: Array = []
	var index: Dictionary = {}
	for i in order.size():
		index[str(order[i])] = i
	var sorted_items: Array = pending.duplicate()
	sorted_items.sort_custom(func(a, b) -> bool:
		var ia: int = int(index.get(str((a as Dictionary).get("id", "")), order.size()))
		var ib: int = int(index.get(str((b as Dictionary).get("id", "")), order.size()))
		if ia != ib:
			return ia < ib
		return str((a as Dictionary).get("id", "")) < str((b as Dictionary).get("id", "")))
	var free: Dictionary = {}
	var chores: Dictionary = {}
	var projects: Dictionary = {}
	var max_roster := 0
	for c in crews:
		var cd := c as Dictionary
		var iid := str(cd.get("iid", ""))
		var roster := int(cd.get("roster", 4))
		max_roster = maxi(max_roster, roster)
		var used := 0
		for it in in_progress.get(iid, []):
			used += SiteDeployPlanner.crew_for(it as Dictionary, roster, action)
		free[iid] = roster - used
		chores[iid] = int(cd.get("free_chores", 0))
		projects[iid] = int(cd.get("free_projects", 0))
	for it in sorted_items:
		var item := it as Dictionary
		var pos := SiteDeploySchedule.as_vec2(item.get("pos", Vector2.ZERO))
		var need_full := SiteDeployPlanner.crew_need(item, action)
		var rows_n := SiteDeployPlanner.rows_for(item, action, 4).size()
		var can_ever := false
		var best_roster := 0
		for c in crews:
			var r := int((c as Dictionary).get("roster", 4))
			best_roster = maxi(best_roster, r)
			if r >= need_full:
				can_ever = true
		var order_c: Array = crews.duplicate()
		order_c.sort_custom(func(a, b) -> bool:
			var da: float = ((a as Dictionary).get("home", Vector2.ZERO) as Vector2).distance_to(pos)
			var db: float = ((b as Dictionary).get("home", Vector2.ZERO) as Vector2).distance_to(pos)
			if absf(da - db) > 1e-6:
				return da < db
			return str((a as Dictionary).get("iid", "")) < str((b as Dictionary).get("iid", "")))
		var taken := false
		for c in order_c:
			var cd := c as Dictionary
			var iid := str(cd.get("iid", ""))
			var roster := int(cd.get("roster", 4))
			# Only crews that could field the whole crew; if none could, only
			# the biggest ones (clamped).
			if can_ever:
				if roster < need_full:
					continue
			elif roster < best_roster:
				continue
			var need := mini(need_full, maxi(roster, 1))
			if int(free.get(iid, 0)) < need or int(chores.get(iid, 0)) < rows_n \
					or int(projects.get(iid, 0)) < 1:
				continue
			free[iid] = int(free[iid]) - need
			chores[iid] = int(chores[iid]) - rows_n
			projects[iid] = int(projects[iid]) - 1
			if not start.has(iid):
				start[iid] = []
			(start[iid] as Array).append(item)
			taken = true
			break
		if not taken:
			wait.append(item)
	var next_up := ""
	if not wait.is_empty():
		next_up = str((wait[0] as Dictionary).get("id", ""))
	return {"start": start, "wait": wait, "next_up": next_up}
