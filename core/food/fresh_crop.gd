class_name FreshCrop
extends RefCounted

## F-054 phase 3: the blend and the credit of ONE Fresh Crop Store. Pure: no
## Node, no autoload, no randomness, so it loads under `--script`.
##
## A Fresh Crop Store is a resource tank of kind `fresh_crop` (kg). Whatever a
## crew picks (fruit held on a food forest, grain or roots held on a flat field)
## lands there before anything dries, hulls or threshes it, and it is NEVER kind
## `food`. The tank keeps a list of LOTS on its specs, one per species:
##
##   lots = [{"species": "apple", "kg": 10.0, "kcal_per_kg": 520.0}, ...]
##
## and a `kcal_per_kg` that is the mass-weighted mean of the lots (10 kg apple at
## 520 and 10 kg walnut at 6540 read 3530). Species coalesce, so a season of
## ticks is one row per species and never one row per tick. Kcal figures are
## float64 scalars in dictionaries; never put one in a Vector2.
##
## THE CREDIT. `credit` says how much of a hold a crew's progress moves, capped
## by the room in the store. What it does not move is still on the tree / field
## (`left_kg`): never food. `credit_since` is the same against a BASE (the hold
## the chore was posted for) and the fraction already applied, so a tick that
## repeats the same progress does not move the same fruit twice.

const KIND := "fresh_crop"
## The most lots one store keeps. More species than this merge their two
## smallest lots into one `mixed` lot (kcal the mass-weighted mean).
const MAX_LOTS := 32
const MIXED := "mixed"
const EPS := 1.0e-9


## One lot row.
static func lot(species: String, kg: float, kcal_per_kg: float) -> Dictionary:
	return {"species": species, "kg": kg, "kcal_per_kg": kcal_per_kg}


## Total kg over the lots.
static func total_kg(lots: Array) -> float:
	var s := 0.0
	for l in lots:
		s += maxf(float((l as Dictionary).get("kg", 0.0)), 0.0)
	return s


## Mass-weighted mean kcal per kg of the lots (0 for an empty store).
static func kcal_per_kg(lots: Array) -> float:
	var kg := 0.0
	var kcal := 0.0
	for l in lots:
		var d: Dictionary = l
		var m := maxf(float(d.get("kg", 0.0)), 0.0)
		kg += m
		kcal += m * float(d.get("kcal_per_kg", 0.0))
	return kcal / kg if kg > EPS else 0.0


## The lots after depositing `kg` of `species` at `kcal` per kg. Returns a NEW
## array (the input is not changed). The same species coalesces: kg summed, kcal
## the mass-weighted mean of what was there and what was added. A deposit of no
## mass changes nothing.
static func add_lot(lots: Array, species: String, kg: float, kcal: float) -> Array:
	var out: Array = []
	for l in lots:
		out.append((l as Dictionary).duplicate())
	if kg <= EPS:
		return out
	var sp := species if not species.is_empty() else MIXED
	for d in out:
		var row: Dictionary = d
		if str(row.get("species", "")) == sp:
			var old := maxf(float(row.get("kg", 0.0)), 0.0)
			row["kcal_per_kg"] = (old * float(row.get("kcal_per_kg", 0.0)) + kg * kcal) / (old + kg)
			row["kg"] = old + kg
			return out
	out.append(lot(sp, kg, kcal))
	while out.size() > MAX_LOTS:
		out = _merge_two_smallest(out)
	return out


static func _merge_two_smallest(lots: Array) -> Array:
	var order: Array = range(lots.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		return float((lots[a] as Dictionary).get("kg", 0.0)) < float((lots[b] as Dictionary).get("kg", 0.0)))
	var ia: int = order[0]
	var ib: int = order[1]
	var a: Dictionary = lots[ia]
	var b: Dictionary = lots[ib]
	var kg := float(a.get("kg", 0.0)) + float(b.get("kg", 0.0))
	var kcal := (float(a.get("kg", 0.0)) * float(a.get("kcal_per_kg", 0.0))
			+ float(b.get("kg", 0.0)) * float(b.get("kcal_per_kg", 0.0))) / maxf(kg, EPS)
	var out: Array = []
	for i in lots.size():
		if i != ia and i != ib:
			out.append(lots[i])
	# The merged pair may already include a `mixed` lot: fold it in.
	for d in out:
		if str((d as Dictionary).get("species", "")) == MIXED:
			var m: Dictionary = d
			var mk := float(m.get("kg", 0.0))
			m["kcal_per_kg"] = (mk * float(m.get("kcal_per_kg", 0.0)) + kg * kcal) / maxf(mk + kg, EPS)
			m["kg"] = mk + kg
			return out
	out.append(lot(MIXED, kg, kcal))
	return out


## The lots scaled down so they total no more than the store really holds
## (`stock_kg`, level x capacity): something may have drawn the store down since
## the last pick. Never scales up. A negative stock (unknown) changes nothing.
static func trim_to_stock(lots: Array, stock_kg: float) -> Array:
	var out: Array = []
	for l in lots:
		out.append((l as Dictionary).duplicate())
	if stock_kg < 0.0:
		return out
	var t := total_kg(out)
	if t <= stock_kg + EPS or t <= EPS:
		return out
	var k := maxf(stock_kg, 0.0) / t
	for d in out:
		(d as Dictionary)["kg"] = float((d as Dictionary).get("kg", 0.0)) * k
	return out


## How much of a hold a crew's progress moves into a store of `dest_kind`.
## `progress` is the share of `held_kg` picked (0..1; 1 = free labour);
## `headroom_kg` is the room left in the store. Returns {taken_kg, left_kg}:
## `left_kg` is still on the tree / field. A destination that is not a
## fresh_crop store (a `food` store included) takes nothing.
static func credit(held_kg: float, progress: float, headroom_kg: float,
		dest_kind: String = KIND) -> Dictionary:
	var held := maxf(held_kg, 0.0)
	if dest_kind.strip_edges() != KIND:
		return {"taken_kg": 0.0, "left_kg": held}
	var take := minf(held * clampf(progress, 0.0, 1.0), maxf(headroom_kg, 0.0))
	take = clampf(take, 0.0, held)
	return {"taken_kg": take, "left_kg": held - take}


## `credit` against a base: `base_kg` is the hold the crew's progress counts
## from, `applied_frac` the share of it already moved (store it on the node), so
## the same progress applied twice moves it once. Returns {taken_kg, left_kg,
## applied_frac}; `applied_frac` only advances by what actually went in, so a
## full store lets a later tick catch up.
static func credit_since(held_kg: float, base_kg: float, applied_frac: float, progress: float,
		headroom_kg: float, dest_kind: String = KIND) -> Dictionary:
	var held := maxf(held_kg, 0.0)
	var applied := clampf(applied_frac, 0.0, 1.0)
	if base_kg <= EPS or dest_kind.strip_edges() != KIND:
		return {"taken_kg": 0.0, "left_kg": held, "applied_frac": applied}
	var want := maxf(base_kg * (clampf(progress, 0.0, 1.0) - applied), 0.0)
	var take := clampf(minf(want, maxf(headroom_kg, 0.0)), 0.0, held)
	return {"taken_kg": take, "left_kg": held - take,
		"applied_frac": minf(applied + take / base_kg, 1.0)}


## Draw `kg` from one species lot (never scales up). Lots at or below EPS drop out.
static func draw_lot(lots: Array, species: String, kg: float) -> Array:
	var out: Array = []
	for l in lots:
		out.append((l as Dictionary).duplicate())
	if kg <= EPS:
		return out
	var sp := species if not species.is_empty() else MIXED
	var left := kg
	for d in out:
		var row: Dictionary = d
		if str(row.get("species", "")) != sp:
			continue
		var have := maxf(float(row.get("kg", 0.0)), 0.0)
		var take := minf(left, have)
		row["kg"] = have - take
		left -= take
		break
	var trimmed: Array = []
	for d in out:
		if float((d as Dictionary).get("kg", 0.0)) > EPS:
			trimmed.append(d)
	return trimmed
