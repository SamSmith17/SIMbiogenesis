class_name NetMeasure
extends RefCounted

## Measured radio signal, in words (Network Designer Phase 4). Pure: no
## Home Assistant, no scene. A reading is a dBm number (NAN = the entity
## said "unavailable", i.e. the board dropped off Wi-Fi).
##
## The bands are RULES OF THUMB, not guarantees (every UI that shows a band
## says so in its tooltip):
##  - Wi-Fi client (an ESP board, a laptop): -67 dBm is the line vendor Wi-Fi
##    design guides draw for reliable streaming / VoIP; ESPHome boards stay
##    connected into the -80s but start missing updates.
##  - airMAX / point-to-point 5 GHz (UISP's signal): Ubiquiti's guidance is
##    roughly -50 to -60 ideal; stronger than -40 saturates the receiver
##    (the radios are too close or aimed too hot).
##  - 60 GHz (airFiber 60, Wave): dBm bands differ by product, so a 60 GHz
##    link is judged by the capacity / link score UISP reports (Phase 5).
##
## The colour is the MEDIAN of the last 5 readings, and a band only changes
## when the reading is HYST_DB past the edge, so one noisy sample never flips
## the colour back and forth.

const KIND_WIFI := "wifi"
const KIND_AIRMAX := "airmax"
const KIND_60GHZ := "60ghz"

const B_TOO_STRONG := "too_strong"
const B_GOOD := "good"
const B_FAIR := "fair"
const B_POOR := "poor"
const B_LOST := "lost"
const B_OFFLINE := "offline"

## Best first. TOO_STRONG sits above GOOD on airMAX only.
const RANK := {B_TOO_STRONG: -1, B_GOOD: 0, B_FAIR: 1, B_POOR: 2, B_LOST: 3, B_OFFLINE: 4}

## Lower edge (dBm) of each band, best first. A reading at the edge is in
## the better band (-67 is "good" on Wi-Fi).
const EDGES := {
	KIND_WIFI: [[B_GOOD, -67.0], [B_FAIR, -75.0], [B_POOR, -85.0]],
	KIND_AIRMAX: [[B_GOOD, -65.0], [B_FAIR, -72.0], [B_POOR, -90.0]],
}
## Stronger than this saturates the receiver (airMAX only).
const TOO_STRONG_DBM := {KIND_AIRMAX: -40.0}

const HYST_DB := 2.0
const MEDIAN_OF := 5
const STALE_S := 600.0
## A reading below this is no signal at all, whatever the kind.
const FLOOR_DBM := -110.0

const WORDS := {
	B_TOO_STRONG: "Too strong: the radios are too close or aimed too hot",
	B_GOOD: "Strong",
	B_FAIR: "Good",
	B_POOR: "Weak: it may drop readings",
	B_LOST: "Too weak",
	B_OFFLINE: "Offline",
}
## One word for a small badge.
const SHORT := {
	B_TOO_STRONG: "Too strong", B_GOOD: "Strong", B_FAIR: "Good",
	B_POOR: "Weak", B_LOST: "Too weak", B_OFFLINE: "Offline",
}
## UITheme status colour each band is drawn in.
const COLOR_KEY := {
	B_TOO_STRONG: "warn", B_GOOD: "ok", B_FAIR: "ok",
	B_POOR: "warn", B_LOST: "error", B_OFFLINE: "off",
}

const TIP := "Signal bands are a rule of thumb, not a guarantee."

## The twin id an ESP board's measured signal is kept under in its spec's
## `real` map (the same map the ESP designer's Compare uses).
const TWIN_KEY := "diag.wifi_signal"


## The median of the last MEDIAN_OF numbers (NAN entries skipped); NAN with
## none.
static func median(samples: Array) -> float:
	var vals: Array = []
	var n := samples.size()
	for i in range(maxi(0, n - MEDIAN_OF), n):
		var v := float(samples[i])
		if not is_nan(v):
			vals.append(v)
	if vals.is_empty():
		return NAN
	vals.sort()
	var m := vals.size()
	if m % 2 == 1:
		return float(vals[m / 2])
	return (float(vals[m / 2 - 1]) + float(vals[m / 2])) * 0.5


## The band a reading is in, with no memory.
static func band_raw(kind: String, dbm: float) -> String:
	if is_nan(dbm) or dbm <= FLOOR_DBM:
		return B_LOST
	if TOO_STRONG_DBM.has(kind) and dbm > float(TOO_STRONG_DBM[kind]):
		return B_TOO_STRONG
	for e in EDGES.get(kind, EDGES[KIND_WIFI]):
		if dbm >= float(e[1]):
			return str(e[0])
	return B_LOST


## The band with hysteresis: a reading that crossed into another band is
## only taken once it is HYST_DB past the edge; otherwise `prev` stays.
static func band(kind: String, dbm: float, prev: String = "") -> String:
	var cand := band_raw(kind, dbm)
	if prev == "" or prev == B_OFFLINE or cand == prev or not RANK.has(prev):
		return cand
	var worse := int(RANK[cand]) > int(RANK[prev])
	var test := band_raw(kind, dbm + (HYST_DB if worse else -HYST_DB))
	return prev if test == prev else cand


## {band, word, short, dbm, color_key, stale, offline, age_s} from the
## readings so far (oldest first; NAN = unavailable). The LAST reading being
## NAN means the board is offline now, whatever came before.
static func health(kind: String, samples: Array, prev_band: String = "",
		t_unix: float = NAN, now_unix: float = NAN) -> Dictionary:
	var age := (now_unix - t_unix) if not (is_nan(t_unix) or is_nan(now_unix)) else NAN
	var stale := not is_nan(age) and age > STALE_S
	var out := {"dbm": NAN, "stale": stale, "age_s": age, "offline": false}
	if samples.is_empty():
		out["band"] = ""
		out["word"] = "No reading yet"
		out["short"] = "No reading"
		out["color_key"] = "off"
		return out
	if is_nan(float(samples[samples.size() - 1])):
		out["offline"] = true
		out["band"] = B_OFFLINE
	else:
		var m := median(samples)
		out["dbm"] = m
		out["band"] = band(kind, m, prev_band)
	var b := str(out["band"])
	out["word"] = str(WORDS[b])
	out["short"] = str(SHORT[b])
	out["color_key"] = "off" if stale else str(COLOR_KEY[b])
	return out


## "measured just now" / "measured 3 min ago" / "measured 2 h ago".
static func age_words(age_s: float) -> String:
	if is_nan(age_s):
		return ""
	if age_s < 60.0:
		return "measured just now"
	if age_s < 3600.0:
		return "measured %d min ago" % int(age_s / 60.0)
	if age_s < 86400.0:
		return "measured %d h ago" % int(age_s / 3600.0)
	return "measured %d days ago" % int(age_s / 86400.0)


## A badge's text: "-71 dBm · Weak" (or "Offline").
static func badge_text(h: Dictionary) -> String:
	if bool(h.get("offline", false)):
		return "Offline"
	var d := float(h.get("dbm", NAN))
	if is_nan(d):
		return str(h.get("short", ""))
	return "%d dBm · %s" % [roundi(d), str(h.get("short", ""))]


# ------------------------------------------------------------- the entity

## The entity id an ESP design's Wi-Fi signal sensor gets in Home Assistant
## (EspEntityNames, through the design's own diagnostics rows); "" when the
## design has diagnostics off.
static func predicted_entity(design: Dictionary) -> String:
	for e in design.get("entities", []):
		if e is Dictionary and str(e.get("src", "")) == TWIN_KEY:
			return str(e.get("entity_id", ""))
	return ""


## Which real entity is this board's signal: the one saved in its spec's
## `real` map, else the predicted id if Home Assistant has it, else the one
## sensor ending in "_wifi_signal" whose id starts with the node's name (a
## renamed friendly name keeps the node), else the predicted id (it may
## appear once the board is on). `catalog` = HA's rows ({entity_id, …}).
static func find_entity(design: Dictionary, real: Dictionary, catalog: Array) -> String:
	var kept := str(real.get(TWIN_KEY, ""))
	var ids := {}
	for row in catalog:
		if row is Dictionary:
			ids[str(row.get("entity_id", ""))] = true
	if kept != "" and (ids.is_empty() or ids.has(kept)):
		return kept
	var pred := predicted_entity(design)
	if pred != "" and ids.has(pred):
		return pred
	var node := EspEntityNames.ha_slug(str(design.get("node", "")))
	if node != "":
		var hits: Array = []
		for id: String in ids.keys():
			if id.begins_with("sensor." + node) and id.ends_with("_wifi_signal"):
				hits.append(id)
		if hits.size() == 1:
			return str(hits[0])
	return pred if pred != "" else kept


# --------------------------------------------------------- tags and alarms

## SCADA tag rows from a NetObserved snapshot (keyed by graph item id):
## net.<item>.signal_dbm and net.<item>.online per measured board, and
## net.<item>.online for a Home Assistant server.
## Without Home Assistant they read nothing, with the reason as their text.
static func tag_rows(snapshot: Dictionary) -> Array:
	var out: Array = []
	var connected := bool(snapshot.get("_ha_connected", false))
	for k: String in snapshot.keys():
		if k.begins_with("_"):
			continue
		var r: Dictionary = snapshot[k] as Dictionary
		var name := str(r.get("name", k))
		var text := "" if connected else "live readings need Home Assistant connected"
		var dbm := float(r.get("dbm", NAN)) if connected else NAN
		var online := NAN
		if connected:
			online = 0.0 if bool(r.get("offline", false)) else 1.0
		if str(r.get("kind", "")) == "server":
			out.append({"id": "net.%s.online" % k, "label": "%s online" % name, "unit": "", "binary": true,
				"value": online, "text": text, "group": "Network: %s" % name, "item": str(r.get("gid", "")),
				"kind_hint": "server"})
			continue
		out.append({"id": "net.%s.signal_dbm" % k, "label": "%s signal" % name, "unit": "dBm", "binary": false,
			"value": dbm, "text": text if text != "" else str(r.get("word", "")),
			"group": "Network: %s" % name, "item": str(r.get("gid", ""))})
		out.append({"id": "net.%s.online" % k, "label": "%s online" % name, "unit": "", "binary": true,
			"value": online, "text": text, "group": "Network: %s" % name, "item": str(r.get("gid", ""))})
	out.sort_custom(func(a, b): return str(a["id"]) < str(b["id"]))
	return out


## Alarm rules worth having for the measured network: a board's signal at or
## below -80 dBm for 10 min (medium), the Home Assistant server offline
## (high). `have` = existing rules (a tag + op already covered is skipped);
## `make_rule(id, name, tag, op, limit, priority)` builds one (ScadaAlarms.make).
static func suggest_alarms(tag_rows_in: Array, have: Array, next_id: Callable, make_rule: Callable) -> Array:
	var covered := {}
	for r in have:
		if r is Dictionary:
			covered["%s|%s" % [str(r.get("tag", "")), str(r.get("op", ""))]] = true
	var out: Array = []
	for t in tag_rows_in:
		if not (t is Dictionary):
			continue
		var id := str(t.get("id", ""))
		if not id.begins_with("net."):
			continue
		var grp := str(t.get("group", "")).trim_prefix("Network: ")
		if id.ends_with(".signal_dbm") and not covered.has(id + "|<="):
			var r: Dictionary = make_rule.call(str(next_id.call()), "%s signal weak" % grp, id, "<=", -80.0, "medium")
			r["deadband"] = 3.0
			r["delay_s"] = 600.0
			out.append(r)
			covered[id + "|<="] = true
		elif id.ends_with(".online") and str(t.get("kind_hint", "")) == "server" and not covered.has(id + "|off"):
			var s: Dictionary = make_rule.call(str(next_id.call()), "%s offline" % grp, id, "off", 0.5, "high")
			s["delay_s"] = 60.0
			out.append(s)
			covered[id + "|off"] = true
	return out


## The colour a band's colour key is drawn in.
static func color_of(key: String) -> Color:
	match key:
		"ok":
			return UITheme.C_OK
		"warn":
			return UITheme.C_WARN
		"error":
			return UITheme.C_ERROR
	return UITheme.C_TEXT_M
