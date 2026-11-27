class_name SimFidelity
extends RefCounted

## Sim detail tiers (F-022, plans/SIM_FIDELITY_PLAN.md). Pure and
## autoload-free: selftests and the simkit kernel load it under --script.
##
## A TIER is a level for every modelling SYSTEM. Sketch / Engineer / Full are
## built-in tiers; the player can set each system on its own and save the
## result as a custom tier (D9). A world saves the tier it runs at; a world
## with nothing saved runs at FULL, which is exactly how the game ran before
## tiers existed (every Full level is "do what the code did").
##
## Levels within a system are ordered most detailed first: index 0 is Full's.
## That order is what `rank_tier` uses to put a custom tier's results on the
## board of the most detailed named tier it matches on every system.
##
## Which systems are honoured where: APPLIED_IN. Phase 1 put `flow_step` and
## `logic` in the offline runners (pre-render, challenge bake, A/B worlds,
## simkit); Phase 2 added live play, the greenhouse cadence and the people
## budget. The "baked" greenhouse level runs the 15-minute schedule until the
## surrogate lands (Phase 4).

const FULL := "full"
const ENGINEER := "engineer"
const SKETCH := "sketch"
const CUSTOM := "custom"
const NAMED := [FULL, ENGINEER, SKETCH]

const LIBRARY_PATH := "user://sim_tiers.json"
## Tests point this at a TEMP file.
static var library_path_override := ""

## Systems, each with its levels (most detailed first). `hint` words are what
## Settings shows beside a level; numbers come from Phase 0's measurements on
## Closed Loop Ten (plans/SIM_FIDELITY_PLAN.md "Phase 0 results").
const SYSTEMS := [
	{"id": "flow_step", "label": "Resources (tanks, machines, water)",
		"levels": [
			{"id": "1", "label": "Every minute", "step_h": 0.0, "hint": "As the game always ran"},
			{"id": "5", "label": "Every 5 minutes", "step_h": 5.0 / 60.0,
				"hint": "About 7× faster to pre-render · tanks within ~1 pt"},
			{"id": "15", "label": "Every 15 minutes", "step_h": 0.25,
				"hint": "About 19× faster · tanks within ~1 pt"},
			{"id": "60", "label": "Every hour", "step_h": 1.0,
				"hint": "About 65× faster · tanks within ~2 pt"},
		]},
	{"id": "greenhouse", "label": "Greenhouse climate",
		"levels": [
			{"id": "live", "label": "Solved every step", "hint": "As the game always ran"},
			{"id": "schedule_15", "label": "Every 15 minutes", "cadence_h": 0.25,
				"hint": "Climate solved every 15 min · air within ~1 °C"},
			{"id": "baked", "label": "Baked fast model", "cadence_h": 0.25,
				"hint": "Runs the 15-minute schedule until the baked model lands"},
		]},
	{"id": "people", "label": "People",
		"levels": [
			{"id": "full", "label": "Everyone simulated", "hint": "As the game always ran"},
			{"id": "budgeted", "label": "Nearby camps in full", "max_full": 60,
				"hint": "60 people in full near you, the rest a light crowd"},
			{"id": "light", "label": "Light crowd for all", "max_full": 0,
				"hint": "Fastest · cooking and chores run slower, loads can read far lower"},
		]},
	{"id": "logic", "label": "Control logic",
		"levels": [
			{"id": "every_step", "label": "Every step", "hint": "As the game always ran"},
			{"id": "every_minute", "label": "Every minute", "hint": "The same switches; cheaper at coarse steps"},
		]},
]

## The built-in tiers. FULL is today's behaviour on every system. People stay
## "full" in Engineer and Sketch until Phase 2 finds a people level that is
## ballpark on a working camp (Phase 0: the light tier cut load 72 %).
const TIERS := {
	FULL: {"flow_step": "1", "greenhouse": "live", "people": "full", "logic": "every_step"},
	ENGINEER: {"flow_step": "5", "greenhouse": "schedule_15", "people": "full", "logic": "every_minute"},
	SKETCH: {"flow_step": "15", "greenhouse": "baked", "people": "full", "logic": "every_minute"},
}

const LABELS := {FULL: "Full detail", ENGINEER: "Engineer", SKETCH: "Sketch", CUSTOM: "Custom"}
const BLURBS := {
	FULL: "Every model at its finest. The answer the game trusts most.",
	ENGINEER: "Coarser steps where they barely change the answer. For testing a design.",
	SKETCH: "Fast and close enough. For roughing out a site or learning.",
}

## Where each system's level takes effect today (Settings shows the rest as
## "not used yet").
const APPLIED_IN := {
	"flow_step": ["render", "challenge", "experiment", "simkit", "live"],
	"greenhouse": ["render", "challenge", "experiment", "simkit", "live"],
	"people": ["render", "challenge", "simkit", "live"],
	"logic": ["render", "challenge", "experiment", "simkit"],
}


# ---------------------------------------------------------------------------
# Tiers and levels
# ---------------------------------------------------------------------------

static func system_ids() -> Array:
	var out: Array = []
	for s in SYSTEMS:
		out.append(str((s as Dictionary)["id"]))
	return out


static func system(id: String) -> Dictionary:
	for s in SYSTEMS:
		if str((s as Dictionary)["id"]) == id:
			return s
	return {}


static func level_ids(system_id: String) -> Array:
	var out: Array = []
	for l in system(system_id).get("levels", []) as Array:
		out.append(str((l as Dictionary)["id"]))
	return out


static func level(system_id: String, level_id: String) -> Dictionary:
	for l in system(system_id).get("levels", []) as Array:
		if str((l as Dictionary)["id"]) == level_id:
			return l
	return {}


## 0 = most detailed. An unknown level reads as Full's (index 0).
static func level_index(system_id: String, level_id: String) -> int:
	var ids := level_ids(system_id)
	var i := ids.find(level_id)
	return maxi(i, 0)


## A full, valid level assignment: every system present, unknown levels or
## systems replaced by Full's (forward-compatible as systems are added).
static func clean_levels(levels: Variant) -> Dictionary:
	var src: Dictionary = levels if levels is Dictionary else {}
	var out := {}
	var full: Dictionary = TIERS[FULL]
	for sid in system_ids():
		var want := str(src.get(sid, full.get(sid, "")))
		out[sid] = want if level_ids(sid).has(want) else str(full.get(sid, level_ids(sid)[0]))
	return out


static func levels_of(tier_id: String, custom: Dictionary = {}) -> Dictionary:
	if TIERS.has(tier_id):
		return clean_levels(TIERS[tier_id])
	if tier_id.begins_with(CUSTOM + ":") and custom.get("levels", null) is Dictionary:
		return clean_levels(custom["levels"])
	return clean_levels(TIERS[FULL])


## Absent / null / garbage → FULL. A custom id is kept as it is.
static func from_string(v: Variant) -> String:
	var s := str(v).strip_edges().to_lower() if v != null else ""
	if NAMED.has(s):
		return s
	if s.begins_with(CUSTOM + ":") and s.length() > CUSTOM.length() + 1:
		return s
	return FULL


static func label(tier_id: String, custom: Dictionary = {}) -> String:
	if LABELS.has(tier_id):
		return str(LABELS[tier_id])
	if tier_id.begins_with(CUSTOM + ":"):
		var n := str(custom.get("name", ""))
		return n if not n.is_empty() else str(LABELS[CUSTOM])
	return str(LABELS[FULL])


## The named tier a level assignment ranks with: the most detailed named tier
## it is at least as detailed as on EVERY system; "custom" when it is coarser
## than Sketch anywhere. Equal to a named tier → that tier.
static func rank_tier(levels: Dictionary) -> String:
	var lv := clean_levels(levels)
	for t in NAMED:
		var ok := true
		var tl: Dictionary = clean_levels(TIERS[t])
		for sid in system_ids():
			if level_index(sid, str(lv[sid])) > level_index(sid, str(tl[sid])):
				ok = false
				break
		if ok:
			return str(t)
	return CUSTOM


## Same assignment → same hash, named or custom (the pins key on it).
static func levels_hash(levels: Dictionary) -> String:
	var lv := clean_levels(levels)
	var parts: PackedStringArray = []
	for sid in system_ids():
		parts.append("%s=%s" % [sid, str(lv[sid])])
	return ";".join(parts).sha256_text().substr(0, 12)


## What a result carries (D2): the tier it ran at, the board it ranks on and
## the full level assignment.
static func stamp(tier_id: String, custom: Dictionary = {}) -> Dictionary:
	var lv := levels_of(tier_id, custom)
	return {"tier": tier_id, "rank": rank_tier(lv), "levels": lv, "label": label(tier_id, custom), "v": 1}


# ---------------------------------------------------------------------------
# The numbers the runners read
# ---------------------------------------------------------------------------

## The levels that actually take effect in `context`: a system not applied
## there runs at Full's level. What a result ran at = this, and its board =
## rank_tier of this (live play in Phase 1 always ranks Full).
static func effective_levels(levels: Dictionary, context: String) -> Dictionary:
	var lv := clean_levels(levels)
	var full: Dictionary = clean_levels(TIERS[FULL])
	var out := {}
	for sid in system_ids():
		out[sid] = lv[sid] if (APPLIED_IN.get(sid, []) as Array).has(context) else full[sid]
	return out


## stamp() for one context: tier + the levels that took effect + their rank.
static func stamp_for(tier_id: String, custom: Dictionary, context: String) -> Dictionary:
	var st := stamp(tier_id, custom)
	var eff := effective_levels(st["levels"] as Dictionary, context)
	st["levels"] = eff
	st["rank"] = rank_tier(eff)
	st["context"] = context
	return st


## The flat preset a runner reads, for one context (render | challenge |
## experiment | simkit | live). Levels that are not applied in that context
## read as Full's.
static func preset(levels: Dictionary, context: String = "render") -> Dictionary:
	var lv := clean_levels(levels)
	var out := {"flow_step_h": 0.0, "logic_step_h": 0.0, "gh_cadence_h": 0.0, "people_max_full": -1,
		"levels": lv, "context": context}
	if (APPLIED_IN["flow_step"] as Array).has(context):
		out["flow_step_h"] = float(level("flow_step", str(lv["flow_step"])).get("step_h", 0.0))
	if (APPLIED_IN["greenhouse"] as Array).has(context):
		out["gh_cadence_h"] = float(level("greenhouse", str(lv["greenhouse"])).get("cadence_h", 0.0))
	if (APPLIED_IN["people"] as Array).has(context):
		out["people_max_full"] = int(level("people", str(lv["people"])).get("max_full", -1))
	if (APPLIED_IN["logic"] as Array).has(context) and str(lv["logic"]) == "every_minute":
		out["logic_step_h"] = 1.0 / 60.0
	return out


## The step a runner takes: never finer than what it took before tiers
## (`today_h`), and never finer than the tier asks. Full (0) = today exactly.
static func step_for(today_h: float, preset_d: Dictionary) -> float:
	return maxf(today_h, float(preset_d.get("flow_step_h", 0.0)))


## Grid tolerance in STEPS, not hours: absolute hours are ~1.8e7, so t/step
## is ~2e8 and its float64 rounding (~3e-8) swamps a 1e-9 tolerance (a grid
## instant read as the one before it). 1e-6 of a step is a third of a ms at 5 min.
const GRID_EPS := 1e-6

## The one grid rule (live and offline alike): a step is due when `t` has
## crossed a multiple of `step_h` since `last_t`. A step of 0 is always due.
static func flow_due(t: float, last_t: float, step_h: float) -> bool:
	if step_h <= 0.0:
		return true
	return floorf(t / step_h + GRID_EPS) > floorf(last_t / step_h + GRID_EPS)


## The grid instant at or before `t`.
static func grid_point(t: float, step_h: float) -> float:
	if step_h <= 0.0:
		return t
	return floorf(t / step_h + GRID_EPS) * step_h


## Every grid instant in (a, b], for things that must run on a finer grid
## than a coarse step (control logic every minute inside a 15-min step).
static func grid_points(a: float, b: float, step_h: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	if step_h <= 0.0 or b <= a:
		out.append(b)
		return out
	var k := floorf(a / step_h + GRID_EPS) + 1.0
	var t := k * step_h
	while t <= b + step_h * GRID_EPS:
		out.append(minf(t, b))
		k += 1.0
		t = k * step_h
	if out.is_empty() or out[out.size() - 1] < b - step_h * GRID_EPS:
		out.append(b)
	return out


## Plain words for the Settings hint of a level assignment.
static func summary(levels: Dictionary) -> String:
	var lv := clean_levels(levels)
	var st := level("flow_step", str(lv["flow_step"]))
	return "Resources %s. %s." % [str(st.get("label", "")).to_lower(), str(st.get("hint", ""))]


# ---------------------------------------------------------------------------
# The player's custom tiers (user://sim_tiers.json)
# ---------------------------------------------------------------------------

static func _library_path() -> String:
	return library_path_override if not library_path_override.is_empty() else LIBRARY_PATH


static func load_library() -> Array:
	var p := _library_path()
	if not FileAccess.file_exists(p):
		return []
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return []
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	var out: Array = []
	var arr: Array = (parsed as Dictionary).get("tiers", []) if parsed is Dictionary else []
	for t in arr:
		if t is Dictionary and not str((t as Dictionary).get("id", "")).is_empty():
			out.append(clean_custom(t))
	return out


static func clean_custom(t: Dictionary) -> Dictionary:
	var id := str(t.get("id", "")).strip_edges()
	if not id.begins_with(CUSTOM + ":"):
		id = CUSTOM + ":" + id
	var name := str(t.get("name", "")).strip_edges()
	return {"id": id, "name": name if not name.is_empty() else "My tier", "levels": clean_levels(t.get("levels", {}))}


static func save_library(tiers: Array) -> bool:
	var out: Array = []
	for t in tiers:
		if t is Dictionary:
			out.append(clean_custom(t))
	var p := _library_path()
	DirAccess.make_dir_recursive_absolute(p.get_base_dir())
	var f := FileAccess.open(p, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify({"v": 1, "tiers": out}, "\t"))
	f.close()
	return true


## Add or replace a custom tier by id; returns it (cleaned).
static func save_custom(name: String, levels: Dictionary, id: String = "") -> Dictionary:
	var lib := load_library()
	var tid := id if not id.is_empty() else CUSTOM + ":" + str(abs(hash(name + str(Time.get_ticks_usec()))))
	var t := clean_custom({"id": tid, "name": name, "levels": levels})
	var replaced := false
	for i in lib.size():
		if str((lib[i] as Dictionary)["id"]) == str(t["id"]):
			lib[i] = t
			replaced = true
	if not replaced:
		lib.append(t)
	save_library(lib)
	return t


static func forget_custom(id: String) -> void:
	var lib := load_library()
	var keep: Array = []
	for t in lib:
		if str((t as Dictionary)["id"]) != id:
			keep.append(t)
	save_library(keep)


static func find_custom(id: String) -> Dictionary:
	for t in load_library():
		if str((t as Dictionary)["id"]) == id:
			return t
	return {}
