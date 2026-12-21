class_name RuinModel
extends RefCounted

## Ruins and reclamation (F-045): what a building looks like N years after the
## last person left it. Pure: no node, no autoload, no randf.
##
##   record (years or a date, plant growth, pace, damage) + wall material + the
##   house's own seed  ->  condition channels 0..1 (grime, peel, moss, ...)
##
## LOOK ONLY: nothing in the simulation reads any of it.
##
## core/ruins/ruin_look.gdshaderinc is the line-for-line shader MIRROR of
## `resolve_own`, `effective` and `channels` (RL_ constants); edit both. The
## selftest parses its constants. Every window below is an ESTIMATE chosen for
## the look, not a decay study.

enum Mat { WOOD = 0, STUCCO = 1, MASONRY = 2, METAL = 3 }
enum RoofClass { FLAT = 0, FASCIA = 1, TILE = 2, METAL = 3, SHINGLE = 4 }

const YEARS_MAX := 500.0
const PACE_MIN := 0.25
const PACE_MAX := 3.0
const FLOOD_MAX_M := 6.2
const YEAR_MIN := 1800.0
const YEAR_MAX := 2500.0
## Calendar years travel to the shader less this, so a float keeps the day.
const YEAR_REF := 2000.0
## A damage year that is not set (slider damage: always there, no age).
const UNDATED := -9999.0

# ---- channel windows: [years it starts, years it is complete] ----
const GRIME := [0.0, 12.0]
## Per Mat: peel share and window.
const PEEL_K := [1.0, 1.0, 0.0, 0.6]
const PEEL_A := [3.0, 6.0, 6.0, 8.0]
const PEEL_B := [25.0, 40.0, 40.0, 50.0]
const MOSS := [4.0, 40.0]
const MOSS_METAL := 0.3
const RUST := [5.0, 45.0]
const RUST_OTHER := 0.25
const CRACK := [10.0, 120.0]
const CRACK_K := [0.3, 1.0, 1.0, 0.0]
const GLASS := [2.0, 30.0]
const GLASS_MAX := 0.95
## Per RoofClass (a fascia board goes with shingles).
const ROOF_A := [15.0, 20.0, 40.0, 30.0, 20.0]
const ROOF_B := [80.0, 90.0, 200.0, 140.0, 90.0]
const SAG := [15.0, 80.0]
const SAG_OTHER := 0.4
const WALL_A := [60.0, 60.0, 150.0, 80.0]
const WALL_B := [200.0, 200.0, 600.0, 250.0]
const VINE := [3.0, 45.0]
## Lean at full quake damage.
const LEAN_MAX_DEG := 3.0
## Soot and tide marks fade with the years after the event, to a floor.
const SOOT_TAU_Y := 40.0
const SOOT_MIN := 0.4
const FLOOD_TAU_Y := 15.0
const FLOOD_MIN := 0.25
## Nobody lives here any more: no lit windows from this many years on.
const DARK_YEARS := 2.0

# ---- CUSTOM1 packing (see pack) ----
const F_YEARS := 1
const F_FIXED := 2
const F_VERDANCY := 4
const F_KEEP := 8
const F_PACE := 16
const F_NO_LEAN := 32

const CAUSES := ["fire", "flood_m", "quake", "wind"]

const WORLD_DEFAULTS := {
	"on": false, "mode": "years", "years": 0.0, "abandoned_y": 2026.0,
	"verdancy": 0.5, "pace": 1.0,
	"fire": 0.0, "flood_m": 0.0, "quake": 0.0, "wind": 0.0,
	"preset": "", "marks": false, "overgrowth": true, "rubble": true,
}

const PRESETS := {
	"lived_in": {"label": "Lived in", "years": 0.0, "verdancy": 0.5},
	"neglected": {"label": "Neglected, 8 years", "years": 8.0},
	"abandoned": {"label": "Abandoned, 25 years", "years": 25.0},
	"long_abandoned": {"label": "Long abandoned, 70 years", "years": 70.0},
	"ancient": {"label": "Ancient, 300 years", "years": 300.0},
}
const PRESET_TONES := {"bleak": 0.05, "verdant": 0.95}


# ---------------------------------------------------------------- time ----

static func is_leap(y: int) -> bool:
	return (y % 4 == 0 and y % 100 != 0) or y % 400 == 0


## The calendar as one rising number. `doy` from 1.
static func cal_year(year: int, doy: float, hour: float) -> float:
	var days := 366.0 if is_leap(year) else 365.0
	return float(year) + clampf((doy - 1.0 + hour / 24.0) / days, 0.0, 1.0)


## Years since the place was left: a fixed number, or counted from a date (0
## before it).
static func years_at(rec: Dictionary, now_y: float) -> float:
	if str(rec.get("mode", "years")) == "date":
		return clampf(now_y - float(rec.get("abandoned_y", now_y)), 0.0, YEARS_MAX)
	return clampf(float(rec.get("years", 0.0)), 0.0, YEARS_MAX)


# ----------------------------------------------------------- materials ----

## BuildingBuilder.WallMode -> Mat.
static func wall_mat(mode: int) -> int:
	match mode:
		4: return Mat.STUCCO
		5, 8: return Mat.MASONRY
		2: return Mat.METAL
	return Mat.WOOD


## Roof COLOR.a (quarters) -> RoofClass.
static func roof_class(alpha: float) -> int:
	return clampi(int(roundf(alpha * 4.0)), 0, 4)


# ------------------------------------------------------------ channels ----

static func s(a: float, b: float, x: float) -> float:
	var t := clampf((x - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## Two marks on one spot: 1 - (1-a)(1-b).
static func join(a: float, b: float) -> float:
	return 1.0 - (1.0 - clampf(a, 0.0, 1.0)) * (1.0 - clampf(b, 0.0, 1.0))


## Every channel for one house. `dmg` = {fire, flood_m, quake, wind, age
## (years since it happened, 0 = undated)}. Years 0 and no damage = all zeros.
static func channels(years: float, verdancy: float, pace: float, wet: float,
		mat: int, seed: float, dmg: Dictionary = {}, roof: int = RoofClass.SHINGLE) -> Dictionary:
	var y := maxf(years, 0.0) * pace * (0.75 + 0.5 * seed)
	var v := clampf(verdancy, 0.0, 1.0)
	var m := clampi(mat, 0, 3)
	var r := clampi(roof, 0, 4)
	var fire := clampf(float(dmg.get("fire", 0.0)), 0.0, 1.0)
	var flood := maxf(float(dmg.get("flood_m", 0.0)), 0.0)
	var quake := clampf(float(dmg.get("quake", 0.0)), 0.0, 1.0)
	var wind := clampf(float(dmg.get("wind", 0.0)), 0.0, 1.0)
	var age := maxf(float(dmg.get("age", 0.0)), 0.0)
	var out := {}
	out["grime"] = s(GRIME[0], GRIME[1], y)
	out["peel"] = join(join(PEEL_K[m] * s(PEEL_A[m], PEEL_B[m], y), PEEL_K[m] * fire), PEEL_K[m] * 0.4 * wind)
	out["moss"] = clampf(wet, 0.0, 1.0) * (0.25 + 0.75 * v) * s(MOSS[0], MOSS[1], y) \
		* (MOSS_METAL if m == Mat.METAL else 1.0)
	out["rust"] = s(RUST[0], RUST[1], y) * (1.0 if m == Mat.METAL else RUST_OTHER)
	out["crack"] = join(CRACK_K[m] * s(CRACK[0], CRACK[1], y),
		s(0.1, 0.6, quake) * (1.0 if m == Mat.MASONRY else 0.5))
	out["glass"] = join(join(GLASS_MAX * s(GLASS[0], GLASS[1], y), s(0.1, 0.5, fire)), 0.7 * s(0.4, 0.9, wind))
	out["roof_loss"] = join(join(join(s(ROOF_A[r], ROOF_B[r], y),
		s(0.4, 1.0, fire) * (1.0 if m == Mat.WOOD else 0.8)),
		0.5 * s(0.6, 1.0, quake)), 0.8 * s(0.3, 0.9, wind))
	out["wall_loss"] = join(s(WALL_A[m], WALL_B[m], y), 0.6 * s(0.7, 1.0, fire) * (1.0 if m == Mat.WOOD else 0.0))
	out["vine"] = v * s(VINE[0], VINE[1], y)
	out["soot"] = s(0.0, 0.5, fire) * maxf(SOOT_MIN, exp(-age / SOOT_TAU_Y))
	out["flood_line_m"] = flood
	out["flood"] = maxf(FLOOD_MIN, exp(-age / FLOOD_TAU_Y)) if flood > 0.05 else 0.0
	out["sag"] = s(SAG[0], SAG[1], y) * (1.0 if m == Mat.WOOD else SAG_OTHER)
	out["lean_deg"] = LEAN_MAX_DEG * s(0.5, 1.0, quake)
	return out


# ------------------------------------------------------------- presets ----

static func preset_ids() -> PackedStringArray:
	var out := PackedStringArray(["lived_in"])
	for id: String in PRESETS:
		if id == "lived_in":
			continue
		for tone: String in PRESET_TONES:
			out.append("%s_%s" % [id, tone])
	return out


## The world keys a preset sets ({} for an unknown one). Damage is the
## player's: a preset never touches it.
static func preset(id: String) -> Dictionary:
	if id == "lived_in":
		return {"on": false, "mode": "years", "years": 0.0, "verdancy": 0.5, "pace": 1.0, "preset": id}
	for base: String in PRESETS:
		for tone: String in PRESET_TONES:
			if id == "%s_%s" % [base, tone] and base != "lived_in":
				return {"on": true, "mode": "years", "years": float(PRESETS[base]["years"]),
					"verdancy": float(PRESET_TONES[tone]), "pace": 1.0, "preset": id}
	return {}


## The region record a painted outline carries for a toolbar preset ("none" = {}
## = erase, "lived_in" = keep the houses as they are).
static func region_rec(id: String) -> Dictionary:
	if id == "none" or id.is_empty():
		return {}
	if id == "lived_in":
		return {"keep": true}
	var p := preset(id)
	if p.is_empty():
		return {}
	return {"mode": "years", "years": float(p["years"]), "verdancy": float(p["verdancy"]), "pace": 1.0}


static func preset_label(id: String) -> String:
	if id == "lived_in":
		return str(PRESETS["lived_in"]["label"])
	for base: String in PRESETS:
		for tone: String in PRESET_TONES:
			if id == "%s_%s" % [base, tone]:
				return "%s, %s" % [str(PRESETS[base]["label"]), "overgrown" if tone == "verdant" else "bare"]
	return id


# ------------------------------------------- one house's own condition ----
# The House designer's Condition rows (phase 8). A house's record holds only
# what it sets: {} = the same as the area round it, {keep: true} = kept as lived
# in, else years / verdancy / pace and its own damage.

const HOUSE_SAME := ""
const HOUSE_KEEP := "keep"
const HOUSE_OWN := "own"
const HOUSE_DAMAGE_KEYS := ["fire", "flood_m", "quake", "wind"]
## What "Its own" starts from when the house had nothing of its own.
const HOUSE_OWN_START := {"mode": "years", "years": 25.0, "verdancy": 0.5, "pace": 1.0}


## Which choice a record is: "" (same as the area), "keep", a preset id (its
## years and plants match one; damage does not matter), or "own".
static func house_choice(rec: Dictionary) -> String:
	if bool(rec.get("keep", false)):
		return HOUSE_KEEP
	if is_blank(rec):
		return HOUSE_SAME
	if rec.has("years") and str(rec.get("mode", "years")) == "years" \
			and is_equal_approx(float(rec.get("pace", 1.0)), 1.0):
		for id in preset_ids():
			if id == "lived_in":
				continue
			var p := preset(id)
			if is_equal_approx(float(rec["years"]), float(p["years"])) \
					and is_equal_approx(float(rec.get("verdancy", 0.5)), float(p["verdancy"])):
				return id
	return HOUSE_OWN


## The record a choice makes from the one the house has now. A preset keeps the
## house's own damage; "keep" and "" drop everything.
static func house_rec_for_choice(choice: String, cur: Dictionary) -> Dictionary:
	if choice == HOUSE_SAME:
		return {}
	if choice == HOUSE_KEEP:
		return {"keep": true}
	var out := {}
	if choice == HOUSE_OWN:
		if not bool(cur.get("keep", false)) and not is_blank(cur):
			return clean(cur)
		out = HOUSE_OWN_START.duplicate()
	else:
		var p := preset(choice)
		if p.is_empty():
			return clean(cur)
		out = {"mode": "years", "years": float(p["years"]), "verdancy": float(p["verdancy"]), "pace": 1.0}
	if not bool(cur.get("keep", false)):
		for k: String in HOUSE_DAMAGE_KEYS:
			if float(cur.get(k, 0.0)) > 0.0:
				out[k] = float(cur[k])
	return clean(out)


## One slider moved: `key` is years, verdancy or a damage key. The house stops
## being "kept"; years count as a fixed number; a damage of 0 is erased.
static func house_rec_with(cur: Dictionary, key: String, value: float) -> Dictionary:
	var out := {} if bool(cur.get("keep", false)) else cur.duplicate(true)
	out.erase("keep")
	if key == "years":
		out["mode"] = "years"
		out["years"] = value
		out.erase("abandoned_y")
	elif key in HOUSE_DAMAGE_KEYS:
		if value > 0.0:
			out[key] = value
		else:
			out.erase(key)
	else:
		out[key] = value
	if key == "verdancy" and not out.has("years") and not out.has("abandoned_y"):
		out["mode"] = "years"
		out["years"] = float(HOUSE_OWN_START["years"])
	return clean(out)


## What a house is now as a record of its own: the world and the area baked into
## fixed numbers (the designer's studio, where the world's years must not count
## twice). Nothing ruined = {keep: true}.
static func house_baked(world: Dictionary, own: Dictionary, now_y: float) -> Dictionary:
	var eff := effective(world, own, now_y)
	if not bool(eff["any"]):
		return {"keep": true}
	var out := {"mode": "years", "years": float(eff["years"]), "verdancy": float(eff["verdancy"]),
		"pace": float(eff["pace"])}
	var dmg: Dictionary = eff["dmg"]
	for k: String in HOUSE_DAMAGE_KEYS:
		if float(dmg.get(k, 0.0)) > 0.0:
			out[k] = float(dmg[k])
	return clean(out)


# ------------------------------------------------------------- records ----

## Clamps what it knows, drops what is not a number, keeps keys it does not
## know. Missing keys stay missing (a region or house says only what it sets).
static func clean(rec: Dictionary) -> Dictionary:
	var out := rec.duplicate(true)
	for k: String in ["on", "keep", "marks", "overgrowth", "rubble"]:
		if out.has(k):
			out[k] = out[k] if out[k] is bool else (_num(out[k]) != 0.0 and not is_nan(_num(out[k])))
	_clamp_key(out, "years", 0.0, YEARS_MAX)
	_clamp_key(out, "abandoned_y", YEAR_MIN, YEAR_MAX)
	_clamp_key(out, "damage_y", YEAR_MIN, YEAR_MAX)
	_clamp_key(out, "verdancy", 0.0, 1.0)
	_clamp_key(out, "pace", PACE_MIN, PACE_MAX)
	_clamp_key(out, "fire", 0.0, 1.0)
	_clamp_key(out, "flood_m", 0.0, FLOOD_MAX_M)
	_clamp_key(out, "quake", 0.0, 1.0)
	_clamp_key(out, "wind", 0.0, 1.0)
	if out.has("mode") and not (str(out["mode"]) in ["years", "date"]):
		out.erase("mode")
	return out


## The whole-world record with every key present.
static func clean_world(rec: Dictionary) -> Dictionary:
	var out := WORLD_DEFAULTS.duplicate(true)
	out.merge(clean(rec), true)
	out["preset"] = str(out["preset"])
	return out


static func _num(v: Variant) -> float:
	return float(v) if (v is float or v is int or v is bool) else NAN


static func _clamp_key(d: Dictionary, k: String, lo: float, hi: float) -> void:
	if not d.has(k):
		return
	var v := _num(d[k])
	if not is_finite(v):
		d.erase(k)
	else:
		d[k] = clampf(v, lo, hi)


## A building's record laid over the region it stands in: per key the building
## wins, but each kind of damage takes the larger (marks add up).
static func merge_own(region: Dictionary, building: Dictionary) -> Dictionary:
	if region.is_empty():
		return building.duplicate(true)
	var out := region.duplicate(true)
	if building.has("years") or building.has("abandoned_y"):
		for k: String in ["mode", "years", "abandoned_y"]:
			out.erase(k)
	out.merge(building, true)
	for c: String in CAUSES:
		if region.has(c) and building.has(c):
			out[c] = maxf(float(region[c]), float(building[c]))
	return out


## Does a record change anything at all?
static func is_blank(own: Dictionary) -> bool:
	for k: String in ["keep", "years", "abandoned_y", "verdancy", "pace"]:
		if own.has(k) and not (k == "keep" and not bool(own[k])):
			return false
	for c: String in CAUSES:
		if float(own.get(c, 0.0)) > 0.0:
			return false
	return true


## What one building is, now: the world under its own record.
## {years, verdancy, pace, dmg, any}. GDScript mirror of rl_effective.
static func effective(world: Dictionary, own: Dictionary, now_y: float) -> Dictionary:
	var none := {"years": 0.0, "verdancy": 0.5, "pace": 1.0, "dmg": {}, "any": false}
	if bool(own.get("keep", false)):
		return none
	var on := bool(world.get("on", false))
	var years := years_at(world, now_y) if on else 0.0
	if own.has("years") or own.has("abandoned_y"):
		years = years_at(_own_time(own), now_y)
	var dmg := {}
	var w_any := false
	for c: String in CAUSES:
		dmg[c] = float(world.get(c, 0.0)) if on else 0.0
		w_any = w_any or dmg[c] > 0.0
	var age := 0.0
	var dated := own.has("damage_y")
	if not dated or now_y >= float(own["damage_y"]):
		for c: String in CAUSES:
			dmg[c] = maxf(dmg[c], float(own.get(c, 0.0)))
		if dated and not w_any:
			age = now_y - float(own["damage_y"])
	dmg["age"] = age
	var any := years > 0.0
	for c: String in CAUSES:
		any = any or dmg[c] > 0.0
	return {"years": years, "verdancy": float(own.get("verdancy", world.get("verdancy", 0.5))),
		"pace": float(own.get("pace", world.get("pace", 1.0))), "dmg": dmg, "any": any}


static func _own_time(own: Dictionary) -> Dictionary:
	var out := own.duplicate()
	if not out.has("mode"):
		out["mode"] = "years" if own.has("years") else "date"
	elif str(out["mode"]) == "date" and not own.has("abandoned_y"):
		out["mode"] = "years"
	elif str(out["mode"]) == "years" and not own.has("years"):
		out["mode"] = "date"
	return out


# ------------------------------------------- what travels to the shader ----

## One building's own record as the mesh's CUSTOM1 (RGBA float32). {} = all
## zeros = no override.
##   R  years (F_FIXED) or the year it was left, less YEAR_REF
##   G  flags + 64 x verdancy (0..31) + 2048 x pace (0..31), + 0.5
##   B  fire + 32 x flood (0.2 m steps) + 1024 x quake + 32768 x wind
##      (each 0..31), + 0.5
##   A  the damage's year less YEAR_REF, or UNDATED
static func pack(own: Dictionary, no_lean: bool = false) -> Color:
	if is_blank(own):
		return Color(0.0, 0.0, 0.0, 0.0)
	var flags := F_NO_LEAN if no_lean else 0
	var r := 0.0
	if own.has("years") or own.has("abandoned_y"):
		flags |= F_YEARS
		var t := _own_time(own)
		if str(t["mode"]) == "years":
			flags |= F_FIXED
			r = float(own["years"])
		else:
			r = float(own["abandoned_y"]) - YEAR_REF
	var vq := 0
	if own.has("verdancy"):
		flags |= F_VERDANCY
		vq = _q(float(own["verdancy"]), 0.0, 1.0)
	var pq := 0
	if own.has("pace"):
		flags |= F_PACE
		pq = _q(float(own["pace"]), PACE_MIN, PACE_MAX)
	if bool(own.get("keep", false)):
		flags |= F_KEEP
	var b := _q(float(own.get("fire", 0.0)), 0.0, 1.0) \
		+ 32 * _q(float(own.get("flood_m", 0.0)), 0.0, FLOOD_MAX_M) \
		+ 1024 * _q(float(own.get("quake", 0.0)), 0.0, 1.0) \
		+ 32768 * _q(float(own.get("wind", 0.0)), 0.0, 1.0)
	var a := UNDATED
	if own.has("damage_y"):
		a = float(own["damage_y"]) - YEAR_REF
	return Color(r, float(flags + 64 * vq + 2048 * pq) + 0.5, float(b) + 0.5, a)


static func _q(v: float, lo: float, hi: float) -> int:
	return clampi(int(roundf((v - lo) / (hi - lo) * 31.0)), 0, 31)


## The record back out of a CUSTOM1 (to within a step of each scale).
static func unpack(c: Color) -> Dictionary:
	var out := {}
	if c.g < 0.5:
		return out
	var g := int(floorf(c.g))
	var flags := g % 64
	if flags & F_YEARS:
		if flags & F_FIXED:
			out["years"] = c.r
		else:
			out["abandoned_y"] = c.r + YEAR_REF
	if flags & F_VERDANCY:
		out["verdancy"] = float((g / 64) % 32) / 31.0
	if flags & F_PACE:
		out["pace"] = PACE_MIN + float((g / 2048) % 32) / 31.0 * (PACE_MAX - PACE_MIN)
	if flags & F_KEEP:
		out["keep"] = true
	var b := int(floorf(c.b))
	var parts := [["fire", b % 32, 1.0], ["flood_m", (b / 32) % 32, FLOOD_MAX_M],
		["quake", (b / 1024) % 32, 1.0], ["wind", (b / 32768) % 32, 1.0]]
	for p: Array in parts:
		if int(p[1]) > 0:
			out[p[0]] = float(p[1]) / 31.0 * float(p[2])
	if c.a > UNDATED + 1.0:
		out["damage_y"] = c.a + YEAR_REF
	return out


## The three shader globals. `active` false = all zeros.
static func world_vecs(world: Dictionary, now_y: float, wet: float, tier: int,
		geometry: bool, active: bool) -> Dictionary:
	if not active:
		return {"ruin_world": Vector4.ZERO, "ruin_damage": Vector4.ZERO, "ruin_look": Vector4.ZERO}
	var on := bool(world.get("on", false))
	var d := Vector4.ZERO
	if on:
		d = Vector4(float(world.get("fire", 0.0)), float(world.get("flood_m", 0.0)),
			float(world.get("quake", 0.0)), float(world.get("wind", 0.0)))
	return {
		"ruin_world": Vector4(years_at(world, now_y) if on else 0.0, float(world.get("verdancy", 0.5)),
			now_y - YEAR_REF, 1.0),
		"ruin_damage": d,
		"ruin_look": Vector4(float(world.get("pace", 1.0)), clampf(wet, 0.0, 1.0), float(tier),
			1.0 if geometry else 0.0),
	}


## The look's noise (shader constant RLK_TEX_PX): side of noise_image().
const NOISE_PX := 128


## Four unrelated smooth fields 0..1 for the look's shader, one a channel:
## value noise on a lattice of 8 cells a side plus half as much on 16, so the
## picture is seamless, the same on every run, and its mean is 0.5. No randf.
static func noise_image() -> Image:
	var n := NOISE_PX
	var data := PackedByteArray()
	data.resize(n * n * 4)
	for ch in 4:
		var field := PackedFloat32Array()
		field.resize(n * n)
		var sum := 0.0
		for oct: Array in [[8, 1.0], [16, 0.5]]:
			var cells: int = oct[0]
			var lat := PackedFloat32Array()
			lat.resize(cells * cells)
			for i in cells * cells:
				lat[i] = float(hash(Vector3i(i, cells, ch * 7919 + 13)) % 100003) / 100003.0
			var step := float(cells) / float(n)
			for y in n:
				var fy := y * step
				var y0 := int(fy)
				var ty := fy - y0
				ty = ty * ty * (3.0 - 2.0 * ty)
				var r0 := (y0 % cells) * cells
				var r1 := ((y0 + 1) % cells) * cells
				for x in n:
					var fx := x * step
					var x0 := int(fx)
					var tx := fx - x0
					tx = tx * tx * (3.0 - 2.0 * tx)
					var c0 := x0 % cells
					var c1 := (x0 + 1) % cells
					field[y * n + x] += float(oct[1]) * lerpf(lerpf(lat[r0 + c0], lat[r0 + c1], tx), lerpf(lat[r1 + c0], lat[r1 + c1], tx), ty)
		for v in field:
			sum += v
		var mean := sum / float(n * n)
		for i in n * n:
			# Spread about the mean: a lattice sum sits close to its middle.
			data[i * 4 + ch] = clampi(roundi((0.5 + (field[i] - mean) * 1.25) * 255.0), 0, 255)
	return Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, data)


## How damp a place is, from its year's rain: moss needs it. Unknown = 0.5.
static func wetness(annual_mm: float) -> float:
	if not is_finite(annual_mm) or annual_mm < 0.0:
		return 0.5
	return clampf(annual_mm / 1200.0, 0.1, 1.0)
