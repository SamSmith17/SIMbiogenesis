class_name StormFieldHash
extends RefCounted
## A hash of everything StormEvent.field_at answers over a grid, for a record of each kind. The
## storm_event_selftest compares it with a frozen value: a change to a record with no `life` must
## leave every number the same bits (F-048 slice 10).

const H0 := 17758000.0


static func record(kind: String) -> Dictionary:
	var c := {"kind": kind, "arrives_abs_h": H0, "from_deg": 250.0, "miss_m": 3000.0, "lat": 30.0}
	var ev := StormPlan.make(c, Vector2(0.0, 0.0))
	return ev


static func value() -> int:
	var acc: Array = []
	for kind in ["windstorm", "squall_line", "tornado", "hurricane", "cloudburst"]:
		var ev := record(kind)
		if ev.is_empty():
			acc.append("none")
			continue
		var t0 := StormEvent.start_h(ev)
		var t1 := StormEvent.end_h(ev)
		for ti in 5:
			var t := lerpf(t0, t1, (float(ti) + 0.5) / 5.0)
			for xi in 5:
				for zi in 5:
					var f := StormEvent.field_at(ev, (float(xi) - 2.0) * 9000.0, (float(zi) - 2.0) * 9000.0, t)
					acc.append(var_to_str(f))
			for cell in StormEvent.cells_at(ev, t, Vector2(0.0, 0.0)):
				acc.append(var_to_str(cell))
	return hash("|".join(PackedStringArray(acc)))
