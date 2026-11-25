class_name CoastRecord
extends RefCounted

## The world's coast settings, saved in world.json `terrain_imagery.coast`
## (through TerrainLoader.world_imagery_record, like the shoreline history).
##   on            — absent = automatic (on wherever the ocean mask finds sea)
##   source        — "auto" | "coops" | "openmeteo" | "none" (no tide: MSL)
##   station_id    — a CO-OPS station picked by hand ("" = the nearest)
##   calibration_m — the player's offset on top of the model (m)
##   seabed        — true (default): a seabed under a DEM's flat sea
##   surge         — true (default): storm surge on the sea (NOAA observed, else air pressure)
##   waves         — true (default): the sea state as waves near the camera
##   trend         — true (default): the gauge's measured sea-level trend
##   slr           — "" (default) | "noaa:<name>" | "ar6:<ssp>": a future scenario
##   slr_year      — 0 (default) = the clock's year; else the year the sea is shown at

const SOURCES := ["auto", "coops", "openmeteo", "none"]


static func normalize(rec: Variant) -> Dictionary:
	var d: Dictionary = rec if rec is Dictionary else {}
	var src := str(d.get("source", "auto"))
	var out := {
		"source": src if src in SOURCES else "auto",
		"station_id": str(d.get("station_id", "")),
		"calibration_m": clampf(float(d.get("calibration_m", 0.0)), -5.0, 5.0),
		"seabed": bool(d.get("seabed", true)),
		"surge": bool(d.get("surge", true)),
		"waves": bool(d.get("waves", true)),
		"trend": bool(d.get("trend", true)),
		"slr": str(d.get("slr", "")),
		"slr_year": clampi(int(d.get("slr_year", 0)), 0, 2150),
	}
	if int(out["slr_year"]) != 0 and int(out["slr_year"]) < 1900:
		out["slr_year"] = 1900
	if d.has("on"):
		out["on"] = bool(d["on"])
	return out


## Only what differs from the defaults, so an untouched world saves nothing.
static func sparse(rec: Dictionary) -> Dictionary:
	var n := normalize(rec)
	var out := {}
	if n.has("on"):
		out["on"] = n["on"]
	if str(n["source"]) != "auto":
		out["source"] = n["source"]
	if not str(n["station_id"]).is_empty():
		out["station_id"] = n["station_id"]
	if absf(float(n["calibration_m"])) > 1e-6:
		out["calibration_m"] = n["calibration_m"]
	if not bool(n["seabed"]):
		out["seabed"] = false
	if not bool(n["surge"]):
		out["surge"] = false
	if not bool(n["waves"]):
		out["waves"] = false
	if not bool(n["trend"]):
		out["trend"] = false
	if not str(n["slr"]).is_empty():
		out["slr"] = n["slr"]
	if int(n["slr_year"]) != 0:
		out["slr_year"] = n["slr_year"]
	return out
