class_name ArrivalMilestones
extends RefCounted

## When a first-arrival world takes a checkpoint (F-041 P5), pure.
##
## Timed milestones, from the world's first_arrival record:
##   dawn_1 .. dawn_7   each morning of the first week, at the ARRIVE hour + a
##                      day each (dawn_1 is the convoy still on its way: a clean
##                      start)
##   arrived            the last vehicle parks (`last_park`)
## Event milestones (no hour known ahead; the runtime takes them when they
## happen): "powered" (the power goal first ticks) and "collapse" (the crew's
## collapse risk first reaches COLLAPSE_RISK).

const DAYS := 7
const COLLAPSE_RISK := 0.5


static func milestone_hours(state: Dictionary) -> Array:
	var out: Array = []
	var dawn := float(state.get("arrive_h", NAN))
	if not is_nan(dawn):
		for k in DAYS:
			out.append({"key": "dawn_%d" % (k + 1), "kind": "dawn",
				"label": "Day %d, dawn" % (k + 1), "at_h": dawn + 24.0 * k})
	var park := float(state.get("last_park", NAN))
	if not is_nan(park):
		out.append({"key": "arrived", "kind": "arrived", "label": "Arrived", "at_h": park})
	return out


static func event_milestone(key: String, at_h: float) -> Dictionary:
	match key:
		"powered":
			return {"key": "powered", "kind": "powered", "label": "Power on", "at_h": at_h}
		"collapse":
			return {"key": "collapse", "kind": "collapse", "label": "Collapse warning", "at_h": at_h}
	return {}
