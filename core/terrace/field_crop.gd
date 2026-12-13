class_name FieldCrop
extends RefCounted

## A crop on a FLAT field: an OSM landuse=farmland polygon (or a meadow the
## player designates). F-054 phase 6. Terrace yield maths and terrace labour,
## but no steps, no cascade, no solve, and no flood except rice.
##
## WHAT IT REUSES. TerraceField's crop rows (`crop_info`: HI, LUE, Kc, cycle),
## TerraceField.et0_mm_day / paddy_loss_mm_h / cascade_step / paddy_water_factor
## for ONE one-row paddy table, and TerraceFarm.step for the stage machine
## (prepare, plant, grow, tend rounds, harvest), the PlantGrowth Monteith LUE
## integral, and the harvest-index split. The hillside terrace code is not
## touched and does not read the climate block: only this file does.
##
## THE NODE. A plant item whose specs carry `field_id` (not `terrace_id`, not
## `food_forest`). ResourceFlowEngine._process_plant hands it to `step` with ONE
## call and returns. Ports (GraphPortService): optional `water_in` (irrigation),
## optional `nutrients_in`, `sunlight_in`, `residue_out` (biomass) and, since
## phase 3, `fresh_out` (kind fresh_crop). There is no `water_out` and no food
## port: THE HARVEST IS NEVER KIND FOOD.
##
## SPEC KEYS (all saved with the graph). field_id, crop, fresh_held_kg,
## field_farm (the one-row TerraceFarm state), climate_factor. Also area_m2,
## labour, flooded and the telemetry the engine writes (water_factor,
## nutrient_factor, crop_pct, standing_kg, field_stage, field_jobs). An old
## graph has no `field_id` and stays on the hourly plant path.
##
## THE HARVEST. Grain / roots go into `fresh_held_kg` as the crew cuts them (at
## once when labour is "free"). They stay on the node as FRESH crop: nothing
## here writes a food store. F-054 phase 3 carries them away: `step` hands
## `fresh_held_kg` to ResourceFlowEngine._fresh_pick, which moves what a crew (or
## free labour) picks into the Fresh Crop Store on `fresh_out` (kind fresh_crop,
## kcal from FoodHarvest.KCAL_PER_KG) and lowers the hold by exactly that; with
## no store wired the crop sits here. The chores are `specs.field_jobs` (TerraceFarm.open_jobs rows: paddy 0, seq, task,
## need_h, frac, crew_min, crew_max, verb); a crew's progress comes back as
## `specs.field_credit = {"0": [seq, frac]}`. Phase 6 only RECORDS the chore.
## The straw / stalks / tops (1 − HI) go to `residue_out` as biomass, or are left
## on the field when nothing is wired (`residue_left_kg`).
##
## THE CROP. OSM `crop=` when it names a crop row, else `fallow` (never wheat
## by default). A fallow field grows and yields nothing and is drawn as bare
## soil, a flat colour (`ground_color`); cereals and maize stay bare until
## later slices; root haulm and canopy come from `FieldRowVisual` (slice 7a
## instances them).

const FALLOW := "fallow"

## What the ground looks like with nothing on it. est: a mid-brown loam.
const SOIL_COLOR := Color(0.36, 0.28, 0.2)

## --- Climate (flat fields only) --------------------------------------------
## The crop's `climate` block is the tree catalog's envelope. Inside it the
## factor is 1; outside it falls linearly to CLIMATE_FLOOR over LAT_RAMP_DEG of
## latitude or WINTER_RAMP_C of winter minimum. All three are est. The winter
## test takes the catalog's own slack (VegSpeciesRegistry.WINTER_MIN_TOLERANCE_C).
const CLIMATE_FLOOR := 0.15
const LAT_RAMP_DEG := 15.0
const WINTER_RAMP_C := 10.0

## --- Water -----------------------------------------------------------------
## A field with no history starts this full (a share of the store's capacity).
## est: soil is usually part-full when a field is first met.
const INIT_FILL := 0.5
## The most irrigation a field takes (L/h): TerraceField.resolve's own clamp.
const IRRIGATION_MAX_LPH := 200000.0

## --- Nutrients -------------------------------------------------------------
## What an unfertilised field yields relative to the unstressed figure. The
## library's LUE and HI are for ordinary farmed soil, so this is 1 (est): there
## is no fertility floor to defend, and a tracked store cannot lower it (see
## `nutrient_factor`).
const UNFERTILISED := 1.0

## Who works the field. A fresh field is "free" (its stages complete the moment
## they are due); "people" records the chores on the node (`field_jobs`).
const DEFAULT_LABOUR := "free"


# ---------------------------------------------------------------------------
# Crop and climate (pure)
# ---------------------------------------------------------------------------

## Is `id` a crop row a field can grow (the terrace table, flat-only rows too)?
static func is_crop(id: String) -> bool:
	return TerraceField.CROPS.has(id)


## The crop for an OSM polygon's tags: the `crop` tag when it names a crop row
## (the first one of a ";" list that does), else "fallow". NEVER a default.
static func crop_for_tags(tags: Dictionary) -> String:
	var raw := str(tags.get("crop", "")).strip_edges().to_lower()
	if raw.is_empty():
		return FALLOW
	for part in raw.split(";"):
		var id := part.strip_edges().replace(" ", "_")
		if is_crop(id):
			return id
	return FALLOW


## Does this crop stand in water? Rice (and the other `wet` rows) are the only
## flooded flat fields.
static func wants_flood(crop: String) -> bool:
	return bool(TerraceField.crop_info(crop).get("wet", false))


## The yield factor of the crop's climate envelope at a site, 0.15..1.
## `latitude` in degrees (either sign); `winter_min_c` NAN = unknown, so only
## the latitude applies. A crop with no `climate` block is 1.
static func climate_factor(crop: String, latitude: float, winter_min_c: float = NAN) -> float:
	var raw: Variant = TerraceField.crop_info(crop).get("climate", {})
	if not (raw is Dictionary) or (raw as Dictionary).is_empty():
		return 1.0
	var c: Dictionary = raw
	var f := 1.0
	if is_finite(latitude):
		var lat := absf(latitude)
		var excess := maxf(float(c.get("abs_lat_min", 0.0)) - lat,
				lat - float(c.get("abs_lat_max", 90.0)))
		if excess > 0.0:
			f = minf(f, lerpf(1.0, CLIMATE_FLOOR, clampf(excess / LAT_RAMP_DEG, 0.0, 1.0)))
	if is_finite(winter_min_c) and c.has("min_winter_c"):
		var short := (float(c["min_winter_c"]) - VegSpeciesRegistry.WINTER_MIN_TOLERANCE_C) - winter_min_c
		if short > 0.0:
			f = minf(f, lerpf(1.0, CLIMATE_FLOOR, clampf(short / WINTER_RAMP_C, 0.0, 1.0)))
	return f


## The nutrient factor. `mix` is NutrientMix.factor of a wired, stocked, TRACKED
## store, or NAN (unwired, empty or untracked). Unwired = 1, an empty wired
## store = unwired = 1, and a tracked store can only raise the unwired figure
## toward the unstressed yield, never push it under (there is no 0.6 floor to
## copy because there is nothing to floor).
static func nutrient_factor(mix: float) -> float:
	if is_nan(mix):
		return UNFERTILISED
	return clampf(maxf(UNFERTILISED, mix), 0.0, 1.0)


## A flat colour for a field's ground: bare soil until the crop is up, then the
## crop's own young colour toward its ripe one over the cycle. `progress` 0..1
## through the cycle (-1 = nothing growing).
static func ground_color(crop: String, progress: float) -> Color:
	if crop == FALLOW or progress < 0.0:
		return SOIL_COLOR
	var info := TerraceField.crop_info(crop)
	var y: Array = info.get("young", [0.3, 0.5, 0.2])
	var r: Array = info.get("ripe", y)
	var cy := Color(float(y[0]), float(y[1]), float(y[2]))
	var cr := Color(float(r[0]), float(r[1]), float(r[2]))
	return SOIL_COLOR.lerp(cy, clampf(progress * 4.0, 0.0, 1.0)).lerp(cr, clampf((progress - 0.5) * 2.0, 0.0, 1.0))


# ---------------------------------------------------------------------------
# Registration (pure)
# ---------------------------------------------------------------------------

## What a farmland polygon adds to its plant node. THE ONE registration
## function: TerrainLoader.add_veg_area_plant_to_graph calls it once, for kind
## farmland, and the graph view merges `field_specs` into the node's specs.
## `info` is VegAreaPicker.area_info, `tags` the polygon's OSM tags, `site`
## {latitude, winter_min_c}. Returns {label, field_specs}.
static func payload(info: Dictionary, tags: Dictionary, site: Dictionary) -> Dictionary:
	var crop := crop_for_tags(tags)
	var tag := str(info.get("tag", ""))
	return {
		"label": I18n.f("{crop} field", {"crop": TerraceField.crop_label(crop)}),
		"field_specs": {
			"field_id": "fld_%s" % tag,
			"crop": crop,
			"crop_from_osm": crop != FALLOW,
			"flooded": wants_flood(crop),
			"labour": DEFAULT_LABOUR,
			"fresh_held_kg": 0.0,
			"climate_factor": climate_factor(crop, float(site.get("latitude", NAN)),
				float(site.get("winter_min_c", NAN))),
			"lue_g_per_mj": float(TerraceField.crop_info(crop).get("lue", 0.0)),
		},
	}


## Put another crop on a field's specs (the player's pick; phase 6 has no
## picker panel, so this is the API one will call). Resets the stage machine
## (a field that changes crop starts again from preparing: TerraceFarm.fit) and
## recomputes the climate factor. The held crop stays: it is already cut.
static func set_crop(specs: Dictionary, crop: String, latitude: float, winter_min_c: float = NAN) -> void:
	var id := crop if is_crop(crop) else FALLOW
	specs["crop"] = id
	specs["flooded"] = wants_flood(id)
	specs["climate_factor"] = climate_factor(id, latitude, winter_min_c)
	specs["lue_g_per_mj"] = float(TerraceField.crop_info(id).get("lue", 0.0))
	specs.erase("field_farm")


# ---------------------------------------------------------------------------
# The one-row table
# ---------------------------------------------------------------------------

static func crop_of(specs: Dictionary) -> String:
	var id := str(specs.get("crop", FALLOW))
	return id if is_crop(id) else FALLOW


## The TerraceField record the water maths reads for this field.
static func water_rec(specs: Dictionary) -> Dictionary:
	var crop := crop_of(specs)
	return {"crop": crop, "flooded": wants_flood(crop),
		"bund_h": float(specs.get("bund_h", 0.15)),
		"perc_mm_d": float(specs.get("perc_mm_d", 2.0))}


## The ONE-row paddy table TerraceFarm and TerraceField read:
## [area, catch, capacity L, [down], [dw], step, crop, flooded]. Capacity is
## the water to the bund for rice, the soil's plant-available water (80 mm,
## TerraceField.DRY_AWC_M) otherwise. There are no steps (the step is 0) and
## no paddies below.
static func table_for(specs: Dictionary) -> Array:
	var rec := water_rec(specs)
	var area := maxf(float(specs.get("area_m2", 0.0)), 0.0)
	var flooded := bool(rec["flooded"])
	return [[area, area, TerraceField.capacity_l(area, rec), [], [], 0, str(rec["crop"]), flooded]]


## Person-hours (by hand) for one job on a plot of `area_m2`: the terrace's own
## figure for the field's crop.
static func job_hours(crop: String, task: String, area_m2: float) -> float:
	return TerraceFarm.job_hours(crop, task, area_m2)


## The verb a crew's chore carries for a task on this crop.
static func job_verb(crop: String, task: String) -> String:
	return TerraceFarm.job_verb(crop, task)


# ---------------------------------------------------------------------------
# One step (pure)
# ---------------------------------------------------------------------------

## A field's own running state (kept by the engine; snapshotted with it).
static func fresh_state() -> Dictionary:
	return {"s": -1.0, "last_h": -1.0, "pend_kg": 0.0, "farm": {}}


## Advance one field by `inp.dt_h` hours. Pure: everything it needs is in
## `specs` (the node), `st_in` (fresh_state, as returned before) and `inp`:
##   abs_h, dt_h, hour, month, par_wm2, temp_c, rain_mmh,
##   irrig_avail_lph  — the most the wired water store can give (0 = unwired /
##                      empty: never a block, the field is just rain-fed),
##   nutrient_mix     — NutrientMix.factor of a tracked wired store, else NAN,
##   crews            — true where no live crew can work (a pre-render).
## Returns {st, irrigation_lph, food_kg (fresh crop cut this step), residue_kg,
## grown_kg_h, wf, nf, cf, stage, table, jobs, labour_h, runoff_lph, store_l,
## progress}.
static func advance(specs: Dictionary, st_in: Dictionary, inp: Dictionary) -> Dictionary:
	var st := st_in.duplicate(true)
	var crop := crop_of(specs)
	var dt := float(inp.get("dt_h", 0.0))
	var abs_h := float(inp.get("abs_h", 0.0))
	var table := table_for(specs)
	var row: Array = table[0]
	var flooded := bool(row[7])
	var cap := float(row[2])
	var labour := str(specs.get("labour", DEFAULT_LABOUR))
	# --- The farm state: this node's own, else the saved one, else fresh ---
	var fs: Dictionary = st.get("farm", {}) as Dictionary
	if fs.is_empty():
		var saved: Variant = specs.get("field_farm", null)
		fs = (saved as Dictionary).duplicate(true) if saved is Dictionary and not (saved as Dictionary).is_empty() \
				else TerraceFarm.fresh(table)
	fs = TerraceFarm.fit(fs, table)
	var p0: Dictionary = (fs["p"] as Array)[0]
	var growing := str(p0.get("st", "")) == TerraceFarm.STAGE_GROW \
			or str(p0.get("st", "")) == TerraceFarm.STAGE_HARVEST
	# --- Water: ONE store. Rain, then the crop's ET (ET0 x Kc, Blaney-Criddle
	# ET0), then an optional top-up from the wired store. Nothing here is a gate.
	var store := float(st.get("s", -1.0))
	if store < 0.0:
		store = INIT_FILL * cap
	store = minf(store, cap)
	var loss := TerraceField.paddy_loss_mm_h(water_rec(specs), crop, flooded,
			float(inp.get("temp_c", 15.0)), growing)
	var rain := float(inp.get("rain_mmh", 0.0))
	var store_arr := PackedFloat64Array([store])
	var irrigation := 0.0
	if crop != FALLOW and cap > 0.0:
		var want := TerraceField.intake_lph({"inflow_mode": "keep", "inflow_lph": IRRIGATION_MAX_LPH},
				table, store_arr, rain, [loss], dt)
		irrigation = minf(want, maxf(float(inp.get("irrig_avail_lph", 0.0)), 0.0))
	var wr := TerraceField.cascade_step(table, store_arr, [0], irrigation, rain, [loss], dt)
	var new_store := float((wr["store"] as PackedFloat64Array)[0])
	var wf := TerraceField.paddy_water_factor(row, new_store) if crop != FALLOW else 0.0
	var nf := nutrient_factor(float(inp.get("nutrient_mix", NAN)))
	var cf := clampf(float(specs.get("climate_factor", 1.0)), 0.0, 1.0)
	# --- The crop: TerraceFarm grows it by light x (water x nutrient x climate) ---
	var fr := TerraceFarm.step(table, fs, abs_h, dt, {
		"labour": labour, "hour": float(inp.get("hour", 12.0)),
		"par_wm2": float(inp.get("par_wm2", 0.0)), "month": int(inp.get("month", 6)),
		"wf": [wf * nf * cf], "built": [true], "fuel_ok": true,
		"crews": bool(inp.get("crews", false)),
		"credit": specs.get("field_credit", {}) if specs.get("field_credit", {}) is Dictionary else {}})
	fs = fr["fs"]
	var p1: Dictionary = (fs["p"] as Array)[0]
	var stage := str(p1.get("st", ""))
	var cyc_h := float(TerraceField.crop_info(crop).get("cycle_d", 100.0)) * 24.0
	var progress := -1.0
	if stage == TerraceFarm.STAGE_GROW and float(p1.get("sow", -1.0)) >= 0.0:
		progress = clampf((abs_h - float(p1["sow"])) / maxf(cyc_h, 1.0), 0.0, 1.0)
	elif stage == TerraceFarm.STAGE_HARVEST:
		progress = 1.0
	var residue := float(fr["straw_kg"]) + float(fr["biomass_kg"])
	st["s"] = new_store
	st["farm"] = fs
	st["last_h"] = abs_h
	st["pend_kg"] = float(st.get("pend_kg", 0.0)) + residue
	return {"st": st, "irrigation_lph": irrigation, "food_kg": float(fr["food_kg"]),
		"residue_kg": residue, "grown_kg_h": float(fr["grown_kg_h"]), "wf": wf, "nf": nf,
		"cf": cf, "stage": stage, "table": table,
		"jobs": TerraceFarm.open_jobs(table, fs, labour), "labour_h": float(fr["labour_h"]),
		"runoff_lph": float(wr["outflow_lph"]), "store_l": new_store, "progress": progress}


# ---------------------------------------------------------------------------
# The engine adapter
# ---------------------------------------------------------------------------

## ResourceFlowEngine._process_plant's ONE call for a node with `field_id`.
## `eng` is the engine (untyped: the two classes would otherwise name each
## other); `specs` is the engine's own working copy of the node's specs. Reads
## the weather and the wired stores, calls `advance`, then does the engine's
## side of it: the irrigation draw, the residue delivery, the telemetry and the
## node state. A scrub back holds (the terrace rule); the farm state rides the
## graph save once a sim-hour and whenever a job starts or ends.
static func step(eng: Object, item: Dictionary, specs: Dictionary, net_rates: Dictionary,
		dt_hours: float, abs_h: float) -> void:
	var iid := str(item.get("id", ""))
	var model: Object = eng.get("_model")
	var states: Dictionary = eng.get("_terrace_state")
	var st: Dictionary = states.get(iid, fresh_state())
	var last_h := float(st.get("last_h", -1.0))
	if dt_hours <= 0.0 or (last_h >= 0.0 and abs_h < last_h - 1e-6):
		st["last_h"] = abs_h
		states[iid] = st
		return
	var atmo: Dictionary = eng.call("_atmosphere_sample")
	var ghi := float(eng.call("_sun_ghi_wm2"))
	var par := SolarIrradiance.par_wm2_from_ghi(ghi)
	# --- Irrigation: a wired store with water in it, as much as it can give ---
	var water_id := str(eng.call("_tank_at_port", iid, "water_in", true))
	var avail := 0.0
	if not water_id.is_empty():
		var ws: Dictionary = eng.call("_tank_specs_view", model.call("get_item", water_id))
		var wtl: ResourceTimeline = (eng.get("_timelines") as Dictionary).get(water_id) as ResourceTimeline
		if bool(eng.call("_tank_has_supply", ws, wtl, abs_h)):
			avail = INF
			if not bool(eng.call("_tank_is_unlimited", ws)) and not bool(ws.get("allow_negative", false)) \
					and wtl != null:
				avail = maxf(wtl.level_at(abs_h) - 0.001, 0.0) \
						* float(eng.call("_effective_capacity_qty", ws)) / dt_hours
	# --- Nutrients: only a stocked, tracked store says anything; nothing is drawn ---
	var mix := NAN
	var nid := str(eng.call("_tank_at_port", iid, "nutrients_in", true))
	if not nid.is_empty():
		var ns: Dictionary = eng.call("_tank_specs_view", model.call("get_item", nid))
		var ntl: ResourceTimeline = (eng.get("_timelines") as Dictionary).get(nid) as ResourceTimeline
		if bool(eng.call("_tank_has_supply", ns, ntl, abs_h)) and bool(ns.get("track_composition", false)):
			mix = NutrientMix.factor(eng.call("tank_make_up", nid), NutrientMix.demand_of(specs))
	var out := advance(specs, st, {
		"abs_h": abs_h, "dt_h": dt_hours, "hour": fposmod(abs_h, 24.0),
		"month": int(eng.call("_sim_month")), "par_wm2": par,
		"temp_c": float(atmo.get("temp_c", 15.0)), "rain_mmh": float(eng.call("_rain_rate_mmh")),
		"irrig_avail_lph": avail, "nutrient_mix": mix,
		"crews": bool(eng.get("_render_ctx_active"))})
	st = out["st"]
	var irrigation := float(out["irrigation_lph"])
	if irrigation > 0.0 and not water_id.is_empty():
		net_rates[water_id] = float(net_rates.get(water_id, 0.0)) - irrigation
	# --- The residue goes to the biomass store on residue_out when one will take
	# it; with nothing wired it is left on the field. Fresh crop stays on the node.
	var pend := float(st.get("pend_kg", 0.0))
	var left := float(specs.get("residue_left_kg", 0.0))
	var put := 0.0
	if pend > 0.001:
		put = float(eng.call("_terrace_deliver", iid, "residue_out", "biomass", pend, net_rates,
				dt_hours, abs_h))
		pend -= put
		if str(eng.call("_tank_at_port", iid, "residue_out", false)).is_empty():
			left += pend
			pend = 0.0
	st["pend_kg"] = pend
	states[iid] = st
	# --- Telemetry ---
	var fs: Dictionary = st["farm"]
	var p0: Dictionary = (fs["p"] as Array)[0]
	var crop := crop_of(specs)
	var held := float(specs.get("fresh_held_kg", 0.0)) + float(out["food_kg"])
	var grown_h := float(out["grown_kg_h"])
	var jobs: Array = out["jobs"]
	# F-054 phase 3: a crew carries the fresh crop to the Fresh Crop Store on
	# `fresh_out`, if one is wired (the engine's one pick; nothing here is food).
	specs["fresh_held_kg"] = held
	eng.call("_fresh_pick", iid, specs, "fresh_held_kg", crop, FoodHarvest.kcal_per_kg(crop),
			true, net_rates, dt_hours, abs_h)
	held = float(specs["fresh_held_kg"])
	specs["fresh_held_kg"] = snappedf(held, 0.001)
	specs["residue_left_kg"] = snappedf(left, 0.001)
	specs["residue_waiting_kg"] = snappedf(pend, 0.001)
	specs["water_factor"] = snappedf(float(out["wf"]), 0.01)
	specs["nutrient_factor"] = snappedf(float(out["nf"]), 0.01)
	specs["field_water_l"] = snappedf(float(out["store_l"]), 1.0)
	specs["field_stage"] = str(out["stage"])
	specs["field_jobs"] = jobs
	specs["standing_kg"] = snappedf(float(p0.get("kg", 0.0)), 0.1)
	specs["crop_pct"] = roundf(float(out["progress"]) * 100.0) if float(out["progress"]) >= 0.0 else -1.0
	specs["biomass_kg_h"] = snappedf(grown_h, 0.0001)
	specs["food_kg_h"] = 0.0   # never kind food: the crop is held fresh
	specs["residue_kg_h"] = snappedf(put / dt_hours, 0.0001)
	specs["water_lph"] = snappedf(irrigation, 1.0)
	specs["farm_ledger"] = TerraceFarm.ledger_summary(fs["ledger"])
	var fseq := int(fs.get("seq", 0))
	var fhour := int(floor(abs_h))
	var save_farm := fseq != int(st.get("saved_seq", -1)) or fhour != int(st.get("saved_hour", -1))
	if save_farm:
		specs["field_farm"] = fs.duplicate(true)
		st["saved_seq"] = fseq
		st["saved_hour"] = fhour
	var dv := ""
	if crop == FALLOW:
		dv = I18n.f("fallow — pick a crop", {})
	elif float(out["progress"]) >= 0.0:
		dv = I18n.f("{label} {f}% · water {wf}% · {kg} kg held", {
			"label": TerraceField.crop_label(crop),
			"f": "%d" % int(roundf(float(out["progress"]) * 100.0)),
			"wf": "%d" % int(roundf(float(out["wf"]) * 100.0)),
			"kg": "%.0f" % held})
	else:
		dv = I18n.f("{label} · {stage} · {kg} kg held", {
			"label": TerraceField.crop_label(crop), "stage": str(out["stage"]), "kg": "%.0f" % held})
	if float(out["cf"]) < 0.999:
		dv += I18n.f(" · climate {cf}%", {"cf": "%d" % int(roundf(float(out["cf"]) * 100.0))})
	specs["display_value"] = dv
	var keys := ["fresh_held_kg", "residue_left_kg", "residue_waiting_kg", "water_factor",
		"nutrient_factor", "field_water_l", "field_stage", "field_jobs", "standing_kg", "crop_pct",
		"biomass_kg_h", "food_kg_h", "residue_kg_h", "water_lph", "farm_ledger", "display_value",
		"fresh_pick_base", "fresh_pick_frac", "fresh_chore_on", "fresh_kg_h", "fresh_picked_kg"]
	if save_farm:
		keys.append("field_farm")
	eng.call("_write_if_changed", iid, item, specs, keys)
	eng.call("_write_node_state", iid, specs,
			GraphNodeState.RUNNING if grown_h > 0.0 else GraphNodeState.IDLE)
	# --- The wires: irrigation in, residue out ---
	var by_target: Dictionary = eng.get("_resource_conns_by_target_item")
	for conn: Dictionary in (by_target.get(iid, []) as Array):
		if str(conn.get("target_handle_id", conn.get("target_handle", ""))) == "water_in":
			eng.call("_cache_conn_flow", str(conn.get("id", "")), irrigation, "water")
	var by_source: Dictionary = eng.get("_resource_conns_by_source_item")
	for conn: Dictionary in (by_source.get(iid, []) as Array):
		if str(conn.get("source_handle_id", conn.get("source_handle", ""))) == "residue_out":
			eng.call("_cache_conn_flow", str(conn.get("id", "")), put / dt_hours, "biomass")
