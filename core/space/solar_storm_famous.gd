class_name SolarStormFamous
extends RefCounted
## Well-known real geomagnetic storms (F-048 slice 13). Where the Kp archive (GFZ Potsdam, since 1932)
## holds the storm, "On its real day" only moves the clock there and the archive drives the aurora and the
## grid; "Here, in N h" lays a storm with the same shape over the world. A storm older than the archive
## (1859, 1921) is a HAND record: its Kp, durations and failure are estimates read from the accounts, and
## it says so.
##
## {key, name, y, m, d, ut (hour of the day, UTC, of the storm's sudden commencement), peak_kp, rise_h,
##  hold_h, fall_h, archive (true = the Kp archive holds it), blackout_h (hours the grid failed, 0 = the rule
##  decides), blackout_at_h (hours after the start it failed; only with blackout_h), source, blurb}.
## Every shape number is an ESTIMATE from the cited record; only the dates and peaks are the accounts'.

const LIST := [
	{"key": "gannon_2024", "name": "Gannon storm, May 2024", "y": 2024, "m": 5, "d": 10, "ut": 17.0,
		"peak_kp": 9.0, "rise_h": 6.0, "hold_h": 12.0, "fall_h": 24.0, "archive": true,
		"source": "NOAA SWPC: the first G5 since 2003; sudden commencement 10 May 2024 about 17:05 UT, Kp 9 that night.",
		"blurb": "10 and 11 May 2024. Auroras to the tropics; no grid failed."},
	{"key": "halloween_2003", "name": "Halloween storms, 2003", "y": 2003, "m": 10, "d": 29, "ut": 6.0,
		"peak_kp": 9.0, "rise_h": 12.0, "hold_h": 36.0, "fall_h": 36.0, "archive": true,
		"blackout_h": 1.0, "blackout_at_h": 30.0,
		"source": "NOAA and GFZ: sudden commencement 29 October 2003 about 06:11 UT, Kp 9 on the 29th and 30th. A Swedish grid (Malmo) lost power for about an hour.",
		"blurb": "29 to 31 October 2003. Satellites lost; a power cut in southern Sweden."},
	{"key": "quebec_1989", "name": "The Quebec blackout, 1989", "y": 1989, "m": 3, "d": 13, "ut": 1.5,
		"peak_kp": 9.0, "rise_h": 6.0, "hold_h": 12.0, "fall_h": 24.0, "archive": true,
		"blackout_h": 9.0, "blackout_at_h": 6.2,
		"source": "GFZ archive (Kp 9); Hydro-Quebec's grid collapsed at 07:44 UT on 13 March 1989 and was down about 9 hours.",
		"blurb": "13 March 1989. Six million people without power."},
	{"key": "carrington_1859", "name": "The Carrington event, 1859", "y": 1859, "m": 9, "d": 2, "ut": 4.8,
		"peak_kp": 9.5, "rise_h": 3.0, "hold_h": 8.0, "fall_h": 36.0, "archive": false,
		"blackout_h": 12.0, "blackout_at_h": 3.0,
		"source": "ESTIMATE from the accounts: flare seen on 1 September 1859 at 11:18 UT, the Kew magnetometers went off the scale about 17 hours later; telegraphs failed and sparked. Before the Kp archive: Kp 9.5 is beyond the scale.",
		"blurb": "1 and 2 September 1859. The largest on record: telegraph offices on fire."},
	{"key": "railroad_1921", "name": "The New York Railroad storm, 1921", "y": 1921, "m": 5, "d": 13, "ut": 12.0,
		"peak_kp": 9.5, "rise_h": 10.0, "hold_h": 14.0, "fall_h": 30.0, "archive": false,
		"blackout_h": 10.0, "blackout_at_h": 14.0,
		"source": "ESTIMATE from the accounts (Silverman and Cliver 2001): 13 to 15 May 1921, signals and telegraphs failed across the US; a fire at the Central New York railroad's control tower. Before the Kp archive: Kp 9.5 is beyond the scale.",
		"blurb": "13 to 15 May 1921. Railway signals failed across the eastern United States."},
]


static func get_row(key: String) -> Dictionary:
	for r: Dictionary in LIST:
		if str(r["key"]) == key:
			return r
	return {}


static func keys() -> Array:
	var out: Array = []
	for r: Dictionary in LIST:
		out.append(str(r["key"]))
	return out


## The storm's start on the SITE clock (absolute hours), from its UTC date and hour.
static func start_h(row: Dictionary, clock: CelestialClock) -> float:
	var utc := StormGenerator.abs_hours(clock, int(row["y"]), int(row["m"]), int(row["d"]), float(row["ut"]))
	return utc + SiteTime.offset_at_utc(clock, utc)


## The record of a famous storm that starts at `start_h`: its own shape; the failure it had if the
## account gives one (else the rule decides).
static func record(row: Dictionary, start: float, source: String) -> Dictionary:
	if row.is_empty():
		return {}
	var rec := {"start_h": start, "peak_kp": float(row["peak_kp"]), "rise_h": float(row["rise_h"]),
		"hold_h": float(row["hold_h"]), "fall_h": float(row["fall_h"]), "source": source,
		"seed": int(NpcHash.mix("famous|%s" % str(row["key"])) & 0x7fffffff), "id": "solar_" + str(row["key"]),
		"label": str(row["name"]), "note": str(row["source"]).left(160)}
	if float(row.get("blackout_h", 0.0)) > 0.0:
		var a := start + float(row["blackout_at_h"])
		rec["blackout"] = {"on": true, "from_h": a, "to_h": a + float(row["blackout_h"])}
	return SolarStormEvent.clean(rec)
