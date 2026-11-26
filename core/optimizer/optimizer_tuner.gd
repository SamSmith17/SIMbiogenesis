class_name OptimizerTuner
extends RefCounted

## Tunes a rule's numbers (times, thresholds, hold times) by a seeded
## coordinate + random search: numbers by code, ideas by the model (F-008).
##
##   var st := OptimizerTuner.start(tunables, seed_key)
##   while not st["done"]:
##       var batch := OptimizerTuner.propose(st, tunables, 4)   # [values]
##       … simulate each, score J (lower is better) …
##       OptimizerTuner.report(st, [{values, j}, …])
##
## Round 0 tries the numbers as they are (so a tuned rule is always compared
## with itself), then each coordinate a few steps either way and a random
## jump on one or two others. No gain shrinks the step; three rounds with no
## gain at the smallest step, or MAX_ROUNDS, stop it. The random part is
## seeded from (seed_key, round), never randf(): the same world and rule
## tune the same way every time. Pure.

const MAX_ROUNDS := 12
const START_MULT := 4
const STALL_ROUNDS := 3
## A gain smaller than this share of |best| is no gain.
const TOL := 0.002


static func start(tunables: Array, seed_key: String) -> Dictionary:
	var vals := {}
	for t in tunables:
		vals[str(t["key"])] = float(t["value"])
	return {"values": vals, "best_j": INF, "mult": START_MULT, "stall": 0, "round": 0,
		"coord": 0, "done": tunables.is_empty(), "seed": seed_key, "tried": {}}


static func propose(st: Dictionary, tunables: Array, k: int) -> Array:
	var out: Array = []
	if bool(st["done"]) or tunables.is_empty():
		return out
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%s|%d" % [str(st["seed"]), int(st["round"])])
	var base: Dictionary = st["values"]
	var tried: Dictionary = st["tried"]
	var add := func(v: Dictionary) -> void:
		var key := _key(v)
		if tried.has(key) or out.size() >= k:
			return
		tried[key] = true
		out.append(v)
	if int(st["round"]) == 0:
		add.call(base.duplicate())
	var n := tunables.size()
	var guard := 0
	while out.size() < k and guard < 8 * k:
		guard += 1
		var c := int(st["coord"]) % n
		st["coord"] = int(st["coord"]) + 1
		var t: Dictionary = tunables[c]
		var step := float(t["step"]) * float(st["mult"])
		for sgn in [1.0, -1.0]:
			var v := base.duplicate()
			v[str(t["key"])] = _snap(t, float(base[str(t["key"])]) + sgn * step)
			add.call(v)
		if out.size() < k:
			var v2 := base.duplicate()
			var m := 1 if n == 1 else rng.randi_range(1, 2)
			for _j in m:
				var tj: Dictionary = tunables[rng.randi_range(0, n - 1)]
				var span := float(tj["step"]) * float(st["mult"]) * 2.0
				v2[str(tj["key"])] = _snap(tj, float(base[str(tj["key"])]) + rng.randf_range(-span, span))
			add.call(v2)
	return out


## results: [{values, j}]. Moves to the best, shrinks the step on no gain.
static func report(st: Dictionary, results: Array) -> void:
	st["round"] = int(st["round"]) + 1
	var best: Dictionary = {}
	for r in results:
		if is_nan(float(r.get("j", NAN))):
			continue
		if best.is_empty() or float(r["j"]) < float(best["j"]):
			best = r
	var bj := float(st["best_j"])
	var gain := not best.is_empty() and (is_inf(bj) or float(best["j"]) < bj - TOL * maxf(absf(bj), 1.0))
	if gain:
		st["best_j"] = float(best["j"])
		st["values"] = (best["values"] as Dictionary).duplicate()
		st["stall"] = 0
	else:
		st["stall"] = int(st["stall"]) + 1
		if int(st["mult"]) > 1:
			st["mult"] = maxi(1, int(st["mult"]) / 2)
			st["stall"] = 0
	if (int(st["mult"]) == 1 and int(st["stall"]) >= STALL_ROUNDS) or int(st["round"]) >= MAX_ROUNDS:
		st["done"] = true


static func _snap(t: Dictionary, v: float) -> float:
	var lo := float(t["lo"])
	var hi := float(t["hi"])
	var st := float(t["step"])
	return clampf(lo + roundf((clampf(v, lo, hi) - lo) / st) * st, lo, hi)


static func _key(v: Dictionary) -> String:
	var ks := v.keys()
	ks.sort()
	var parts: Array = []
	for k in ks:
		parts.append("%s=%.4f" % [k, float(v[k])])
	return ",".join(PackedStringArray(parts))
