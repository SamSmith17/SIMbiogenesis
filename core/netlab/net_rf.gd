class_name NetRf
extends RefCounted
## Radio coverage: NOT MODELLED YET (plans/NETWORK_DESIGNER_PLAN.md Phase 8,
## optional and low priority). Measured signal from real devices (Phases 4-6)
## comes first. Callers ask here so the answer can improve later without
## changing them.
##
## Pure and autoload-free.


static func predict(_a: Dictionary, _b: Dictionary) -> Dictionary:
	return {"modelled": false, "rssi_dbm": NAN,
		"why": "Radio coverage is not modelled yet; measured signal is shown where you have it."}
