class_name PasserbySlots
extends RefCounted

## Which renderer slot each live passer-by holds, and which slots need
## rewriting this tick (F-041 P11). Pure: CrowdRenderer applies the result.
##
## A slot holds ONE motion segment (the GPU interpolates along it from the sim
## clock), so a slot is rewritten only when its walker reaches the end of
## that segment (or the clock jumped outside it). A walker who arrives takes
## no more writes; the slot is hidden and goes back to the free list.

const SLACK := 16

var capacity := PasserbyRates.MAX_LIVE + SLACK
var _slot: Dictionary = {}     # ref (Vector2i) -> {slot, t0, t1}
var _free: Array = []


func _init(cap: int = PasserbyRates.MAX_LIVE + SLACK) -> void:
	capacity = cap
	reset()


func reset() -> void:
	_slot = {}
	_free = []
	for k in range(capacity - 1, -1, -1):
		_free.append(k)


func live_count() -> int:
	return _slot.size()


func slot_of(ref: Vector2i) -> int:
	return int((_slot[ref] as Dictionary)["slot"]) if _slot.has(ref) else -1


## `refs`: stream.walkers_at(t). Returns {writes: [{slot, ref, seg}],
## hides: PackedInt32Array of slots just freed}.
func update(stream: PasserbyStream, refs: Array, t_h: float) -> Dictionary:
	var writes: Array = []
	var hides := PackedInt32Array()
	var now: Dictionary = {}
	for r in refs:
		now[r] = true
	for r in _slot.keys():
		if not now.has(r):
			var rec: Dictionary = _slot[r]
			hides.append(int(rec["slot"]))
			_free.append(int(rec["slot"]))
			_slot.erase(r)
	for r in refs:
		var ref: Vector2i = r
		var rec2: Variant = _slot.get(ref)
		if rec2 is Dictionary:
			var d: Dictionary = rec2
			if t_h >= float(d["t0"]) and t_h < float(d["t1"]):
				continue
			var seg := stream.segment_of(ref, t_h)
			d["t0"] = seg["t0"]
			d["t1"] = seg["t1"]
			writes.append({"slot": int(d["slot"]), "ref": ref, "seg": seg})
			continue
		if _free.is_empty():
			continue
		var s: int = _free.pop_back()
		var seg2 := stream.segment_of(ref, t_h)
		_slot[ref] = {"slot": s, "t0": seg2["t0"], "t1": seg2["t1"]}
		writes.append({"slot": s, "ref": ref, "seg": seg2})
	return {"writes": writes, "hides": hides}
