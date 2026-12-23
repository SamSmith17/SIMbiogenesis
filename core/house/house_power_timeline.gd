class_name HousePowerTimeline
extends RefCounted
## A house's power, one sample a simulated minute (F-061 P4a, section 3.7). Pure: the
## outdoor temperature comes in through `outdoor_fn(h) -> float`, outages as a list.
##
##   fill_forward_chunk(target_h, budget_usec) -> bool   (true once filled to target_h)
##   sample_at(abs_h) -> Dictionary                       ({} = not filled there)
##   add_op(op)    an op at hour h drops every later op and the samples after h
##
## Sample i covers (t0 + i/60, t0 + (i + 1)/60]. Numbers are kept in packed arrays; the
## model's whole state is kept every KEY_EVERY samples, so a cut restarts from the nearest
## one before it. At most MAX_SAMPLES (14 days, as EnergyTimeline); past that the oldest day
## is folded into the base state.

const STEP_H := 1.0 / 60.0
const MAX_SAMPLES := 20160
const KEY_EVERY := 60
const FOLD := 1440
const MAX_OPS := 200

var spec: Dictionary = {}
var t0 := 0.0
var base: Dictionary = {}           ## the state at t0
var ops: Array = []                 ## sorted by h
var outages: Array = []             ## [{from_h, to_h}]
var outdoor_fn: Callable = Callable()

var _state: Dictionary = {}         ## the state at the end of the last sample
var _keys := {}                     ## sample index -> the state at its end
var _temp := PackedFloat32Array()
var _fuel := PackedFloat32Array()
var _soc := PackedFloat32Array()
var _util := PackedFloat32Array()
var _alt := PackedFloat32Array()
var _heat := PackedFloat32Array()
var _gas := PackedFloat32Array()
var _out := PackedFloat32Array()
var _flags := PackedInt32Array()
var _src := PackedStringArray()
var _open := PackedStringArray()
var _notes := {}                    ## sample index -> note


func _init(p_spec: Dictionary = {}, p_t0: float = 0.0, p_base: Dictionary = {}) -> void:
	setup(p_spec, p_t0, p_base)


func setup(p_spec: Dictionary, p_t0: float, p_base: Dictionary = {}) -> void:
	spec = HousePowerModel.resolve_spec(p_spec)
	t0 = snappedf(p_t0, STEP_H)
	base = p_base.duplicate(true) if not p_base.is_empty() else HousePowerModel.initial_state(spec, t0)
	base["h"] = t0
	_reset_to_base()


func count() -> int:
	return _src.size()


func end_h() -> float:
	return t0 + float(count()) * STEP_H


func state() -> Dictionary:
	return _state


func set_outages(list: Array) -> void:
	var first := INF
	var old := {}
	for o: Dictionary in outages:
		old[_okey(o)] = true
	var nw := {}
	for o: Dictionary in list:
		nw[_okey(o)] = true
		if not old.has(_okey(o)):
			first = minf(first, float(o["from_h"]))
	for o: Dictionary in outages:
		if not nw.has(_okey(o)):
			first = minf(first, float(o["from_h"]))
	outages = list.duplicate(true)
	if first < INF:
		invalidate_from(first)


func _okey(o: Dictionary) -> String:
	return "%.6f|%.6f" % [float(o.get("from_h", 0.0)), float(o.get("to_h", 0.0))]


func utility_up(h: float) -> bool:
	for o: Dictionary in outages:
		# The grid's own rule (OutageEvent.down_at): down from the start minute up to the end one.
		if h >= float(o.get("from_h", 0.0)) - 1e-7 and h < float(o.get("to_h", 0.0)) - 1e-7:
			return false
	return true


## Adds an op. Every op after it is dropped and the samples from its minute on are cut.
func add_op(op: Dictionary) -> void:
	var h := maxf(float(op.get("h", end_h())), t0 + 1e-6)
	var o := op.duplicate(true)
	o["h"] = h
	ops = ops.filter(func(x: Dictionary) -> bool: return float(x["h"]) <= h)
	ops.append(o)
	ops.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["h"]) < float(b["h"]))
	while ops.size() > MAX_OPS:
		ops.pop_front()
	invalidate_from(h)


## Drops the samples whose step holds `h` or comes after it.
func invalidate_from(h: float) -> void:
	var i := int(ceil((h - t0) / STEP_H - 1e-6)) - 1       # the step holding h
	if i >= count():
		return
	var keep := 0
	var st := base
	var k := i - 1
	while k >= 0:
		if _keys.has(k):
			keep = k + 1
			st = _keys[k]
			break
		k -= 1
	_cut(keep)
	_state = st.duplicate(true)


func _reset_to_base() -> void:
	_cut(0)
	_state = base.duplicate(true)


func _cut(n: int) -> void:
	_temp.resize(n)
	_fuel.resize(n)
	_soc.resize(n)
	_util.resize(n)
	_alt.resize(n)
	_heat.resize(n)
	_gas.resize(n)
	_out.resize(n)
	_flags.resize(n)
	_src.resize(n)
	_open.resize(n)
	for k: int in _keys.keys():
		if k >= n:
			_keys.erase(k)
	for k: int in _notes.keys():
		if k >= n:
			_notes.erase(k)


func _ops_in(h0: float, h1: float) -> Array:
	var out: Array = []
	for o: Dictionary in ops:
		var oh := float(o["h"])
		if oh > h1 + 1e-9:
			break
		if oh > h0 - 1e-9:
			out.append(o)
	return out


## Fills forward to `target_h` within `budget_usec` (0 = no budget). True once there.
func fill_forward_chunk(target_h: float, budget_usec: int = 0) -> bool:
	var start := Time.get_ticks_usec()
	while end_h() < target_h - 1e-6:
		_step_once()
		if budget_usec > 0 and Time.get_ticks_usec() - start >= budget_usec:
			return end_h() >= target_h - 1e-6
	return true


func _step_once() -> void:
	var i := count()
	var h1 := t0 + float(i + 1) * STEP_H
	var h0 := h1 - STEP_H
	var out_c := float(outdoor_fn.call(h1)) if outdoor_fn.is_valid() else 5.0
	var inp := {"h": h1, "utility_up": utility_up(h1), "outdoor_c": out_c, "ops": _ops_in(h0 + 1e-9, h1)}
	var r := HousePowerModel.step(spec, _state, inp, STEP_H, false)
	_state = r["state"]
	var smp: Dictionary = r["sample"]
	_temp.append(float(smp["temp_c"]))
	_fuel.append(float(smp["fuel_l"]))
	_soc.append(float(smp["soc_kwh"]))
	_util.append(float(smp["util_w"]))
	_alt.append(float(smp["alt_w"]))
	_heat.append(float(smp["heat_w"]))
	_gas.append(float(smp["gas_kwh"]))
	_out.append(out_c)
	_flags.append(_pack_flags(smp))
	_src.append(str(smp["src"]))
	_open.append(",".join(smp["open"]))
	if str(smp["note"]) != "":
		_notes[i] = str(smp["note"])
	if (i + 1) % KEY_EVERY == 0:
		_keys[i] = _state.duplicate(true)
	if count() > MAX_SAMPLES:
		_fold()


func _fold() -> void:
	var k := FOLD - 1
	while k < count() and not _keys.has(k):
		k += 1
	if k >= count():
		return
	var n := k + 1
	base = (_keys[k] as Dictionary).duplicate(true)
	t0 += float(n) * STEP_H
	base["h"] = t0
	_temp = _temp.slice(n)
	_fuel = _fuel.slice(n)
	_soc = _soc.slice(n)
	_util = _util.slice(n)
	_alt = _alt.slice(n)
	_heat = _heat.slice(n)
	_gas = _gas.slice(n)
	_out = _out.slice(n)
	_flags = _flags.slice(n)
	_src = _src.slice(n)
	_open = _open.slice(n)
	var keys := {}
	for kk: int in _keys:
		if kk >= n:
			keys[kk - n] = _keys[kk]
	_keys = keys
	var notes := {}
	for kk: int in _notes:
		if kk >= n:
			notes[kk - n] = _notes[kk]
	_notes = notes
	ops = ops.filter(func(x: Dictionary) -> bool: return float(x["h"]) > t0)


static func _idx(arr: Array, v: String) -> int:
	return maxi(arr.find(v), 0)


func _pack_flags(smp: Dictionary) -> int:
	var f := 1 if bool(smp["u"]) else 0
	f |= _idx(HouseTransfer.POSITIONS, str(smp["pos"])) << 1
	f |= _idx(HousePowerModel.STATES_GEN, str(smp["gen"])) << 3
	f |= _idx(HousePowerModel.STATES_BAT, str(smp["bat"])) << 6
	f |= _idx(HousePowerModel.STATES_FURN, str(smp["furnace"])) << 9
	f |= (1 if bool(smp["main_open"]) else 0) << 12
	return f


## The sample whose minute holds `abs_h`. {} where nothing is filled.
func sample_at(abs_h: float) -> Dictionary:
	if count() == 0 or abs_h < t0 - 1e-9 or abs_h > end_h() + 1e-9:
		return {}
	var i := clampi(int(ceil((abs_h - t0) / STEP_H - 1e-6)) - 1, 0, count() - 1)
	var f := _flags[i]
	return {"h": t0 + float(i + 1) * STEP_H, "u": (f & 1) == 1,
		"pos": HouseTransfer.POSITIONS[(f >> 1) & 3], "gen": HousePowerModel.STATES_GEN[(f >> 3) & 7],
		"bat": HousePowerModel.STATES_BAT[(f >> 6) & 7], "furnace": HousePowerModel.STATES_FURN[(f >> 9) & 7],
		"main_open": ((f >> 12) & 1) == 1, "temp_c": _temp[i], "out_c": _out[i], "fuel_l": _fuel[i],
		"soc_kwh": _soc[i], "util_w": _util[i], "alt_w": _alt[i], "total_w": _util[i] + _alt[i], "heat_w": _heat[i],
		"gas_kwh": _gas[i], "src": _src[i], "open": Array(_open[i].split(",", false)), "note": str(_notes.get(i, ""))}


## The hour the furnace last stopped being able to heat (no power, no gas, off), up to and
## including the sample holding `abs_h`. NAN while it can heat, or when nothing is filled.
## Gas use over [a, b] (kWh of the furnace's input) comes from gas_kwh_between.
func heat_lost_since(abs_h: float) -> float:
	if count() == 0:
		return NAN
	var i := clampi(int(ceil((abs_h - t0) / STEP_H - 1e-6)) - 1, 0, count() - 1)
	var furn_shift := 9
	var ok := func(k: int) -> bool:
		var st := (_flags[k] >> furn_shift) & 7
		return st == 0 or st == 1           # idle or heating
	if not bool(ok.call(i)):
		var j := i
		while j > 0 and not bool(ok.call(j - 1)):
			j -= 1
		return t0 + float(j) * STEP_H
	return NAN


func gas_kwh_between(a_h: float, b_h: float) -> float:
	var s := 0.0
	if count() == 0:
		return s
	var i0 := clampi(int(floor((a_h - t0) / STEP_H)), 0, count())
	var i1 := clampi(int(ceil((b_h - t0) / STEP_H)), 0, count())
	for i in range(i0, i1):
		s += _gas[i]
	return s


## Which circuits are live in a sample: {circuit id: "utility" | "alternate"} (dead ones left out).
func live_circuits(smp: Dictionary) -> Dictionary:
	var out := {}
	var s := str(smp.get("src", ""))
	var cs: Array = spec["circuits"]
	for k in mini(s.length(), cs.size()):
		var ch := s[k]
		if ch == "u":
			out[str((cs[k] as Dictionary)["id"])] = "utility"
		elif ch == "a":
			out[str((cs[k] as Dictionary)["id"])] = "alternate"
	return out


## A digest of every sample, for "the same samples" checks.
func digest() -> String:
	var parts := PackedStringArray()
	for i in count():
		parts.append("%d|%.3f|%.3f|%.3f|%.1f|%.1f|%s|%s" % [_flags[i], _temp[i], _fuel[i], _soc[i], _util[i], _alt[i], _src[i], _open[i]])
	return "|".join(parts).sha256_text()
