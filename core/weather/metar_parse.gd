class_name MetarParse
extends RefCounted

## The cloud part of a METAR, and the IEM ASOS archive's CSV (F-042 slice 5,
## plans/CLOUD_TYPES_PLAN.md Phase 5). Pure, static, autoload-free.
##
## `parse(raw)` never throws and never returns a non-finite number: a garbage
## line gives {layers: [], vv_m: -1, ...}. Heights are hundreds of feet above
## ground (the station's), turned into metres.
##
## Cover codes in oktas, one representative value per code (the code spans a
## range): FEW 1-2 (-> 2), SCT 3-4 (-> 4), BKN 5-7 (-> 6), OVC 8.
##
## Automated stations (ASOS / AWOS) report nothing above 12,000 ft (FAA ASOS
## User's Guide), so `auto` matters: a CLR from one says "nothing below 12,000
## ft", not "no cirrus".

const FT_M := 0.3048
## What an automated station cannot see above.
const AUTO_CEILING_M := 3657.6

const OKTAS := {"FEW": 2, "SCT": 4, "BKN": 6, "OVC": 8}

## The IEM tool's CSV columns are station,valid,metar.


## {auto: bool, layers: [{cover_oktas, base_m, cb, tcu}], vv_m: float (-1 none),
##  clear: bool (a clear-sky code was reported), wx: [String]}
static func parse(raw: String) -> Dictionary:
	var out := {"auto": false, "layers": [], "vv_m": -1.0, "clear": false, "wx": []}
	var text := raw.strip_edges().to_upper()
	if text.is_empty():
		return out
	# The remarks follow RMK; the AO1 / AO2 marks there say "automated station".
	var body := text
	var rmk := text.find(" RMK ")
	if rmk >= 0:
		body = text.substr(0, rmk)
		var rem := text.substr(rmk)
		if rem.contains(" AO1") or rem.contains(" AO2"):
			out["auto"] = true
	var layers: Array = out["layers"]
	var wx: Array = out["wx"]
	for tok_v in body.split(" ", false):
		var tok := str(tok_v)
		if tok == "AUTO":
			out["auto"] = true
		elif tok == "SKC" or tok == "CLR" or tok == "NSC" or tok == "NCD" or tok == "CAVOK":
			out["clear"] = true
		elif tok.begins_with("VV"):
			var h := tok.substr(2, 3)
			if h.length() == 3 and h.is_valid_int():
				out["vv_m"] = float(h.to_int()) * 100.0 * FT_M
			elif h == "///":
				out["vv_m"] = 0.0
		elif tok.length() >= 6 and tok.length() <= 9 and OKTAS.has(tok.substr(0, 3)):
			var hh := tok.substr(3, 3)
			if hh.is_valid_int():
				var cb := tok.ends_with("CB")
				var tcu := tok.ends_with("TCU")
				layers.append({
					"cover_oktas": int(OKTAS[tok.substr(0, 3)]),
					"base_m": float(hh.to_int()) * 100.0 * FT_M,
					"cb": cb, "tcu": tcu,
				})
			# FEW/// (height unknown) is not a layer we can place: dropped.
		elif _is_wx(tok):
			wx.append(tok)
	layers.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["base_m"]) < float(b["base_m"]))
	return out


## A present-weather group: optional intensity, then 2-letter codes ("-RA",
## "TSRA", "+SHRA", "BR", "FG").
static func _is_wx(tok: String) -> bool:
	var t := tok
	if t.begins_with("-") or t.begins_with("+"):
		t = t.substr(1)
	if t.length() < 2 or t.length() > 8 or t.length() % 2 != 0:
		return false
	for i in range(0, t.length(), 2):
		if not (t.substr(i, 2) in ["VC", "MI", "PR", "BC", "DR", "BL", "SH", "TS", "FZ",
				"DZ", "RA", "SN", "SG", "IC", "PL", "GR", "GS", "UP", "BR", "FG", "FU",
				"VA", "DU", "SA", "HZ", "PY", "PO", "SQ", "FC", "SS", "DS"]):
			return false
	return true


## Parses IEM's `format=onlycomma` CSV (header + rows `station,valid,metar`, the
## valid time "YYYY-MM-DD HH:MM" in UTC) into two parallel arrays sorted by time:
## {t: PackedFloat64Array (unix seconds), obs: Array of parse() dicts, n_bad: int}.
## A metar text may itself hold commas (remarks): everything after the second comma.
static func parse_csv(text: String, first_line: int = 0, last_line: int = -1) -> Dictionary:
	var lines := text.split("\n", false)
	var hi := lines.size() if last_line < 0 else mini(last_line, lines.size())
	var times := PackedFloat64Array()
	var obs: Array = []
	var bad := 0
	for i in range(maxi(first_line, 0), hi):
		var ln := str(lines[i]).strip_edges()
		if ln.begins_with("station,") or ln.begins_with("#"):
			continue
		var rec := parse_csv_line(ln)
		if rec.is_empty():
			bad += 1
			continue
		times.append(float(rec["t"]))
		obs.append(rec["obs"])
	return sort_records({"t": times, "obs": obs, "n_bad": bad})


## One CSV line -> {t, obs, station} or {} for a header, a comment or garbage.
static func parse_csv_line(line: String) -> Dictionary:
	var l := line.strip_edges()
	if l.is_empty() or l.begins_with("#") or l.begins_with("station,"):
		return {}
	var c1 := l.find(",")
	if c1 < 0:
		return {}
	var c2 := l.find(",", c1 + 1)
	if c2 < 0:
		return {}
	var t := unix_of(l.substr(c1 + 1, c2 - c1 - 1))
	if not is_finite(t):
		return {}
	var o := parse(l.substr(c2 + 1))
	o["t"] = t
	return {"t": t, "obs": o, "station": l.substr(0, c1)}


## "2024-07-01 00:15" (UTC) -> unix seconds; NAN when it is not a date.
static func unix_of(s: String) -> float:
	var p := s.strip_edges().split(" ", false)
	if p.size() != 2:
		return NAN
	var d := p[0].split("-")
	var h := p[1].split(":")
	if d.size() != 3 or h.size() < 2:
		return NAN
	for x in d:
		if not str(x).is_valid_int():
			return NAN
	for x in h:
		if not str(x).is_valid_int():
			return NAN
	var yy := int(d[0])
	var mo := int(d[1])
	var dd := int(d[2])
	if yy < 1900 or yy > 2200 or mo < 1 or mo > 12 or dd < 1 or dd > 31:
		return NAN
	return float(Time.get_unix_time_from_datetime_dict({
		"year": yy, "month": mo, "day": dd, "hour": int(h[0]), "minute": int(h[1]), "second": 0}))


static func sort_records(rec: Dictionary) -> Dictionary:
	var times: PackedFloat64Array = rec["t"]
	var obs: Array = rec["obs"]
	var idx: Array = range(times.size())
	idx.sort_custom(func(a: int, b: int) -> bool: return times[a] < times[b])
	var t2 := PackedFloat64Array()
	var o2: Array = []
	for i in idx:
		t2.append(times[i])
		o2.append(obs[i])
	rec["t"] = t2
	rec["obs"] = o2
	return rec


# ---------------------------------------------------------------------------
# Time lookup
# ---------------------------------------------------------------------------

## The report to use at unix time `t`. Reports within `max_h` (1.5 h) on either
## side are blended by time; one side only is used with a weight that is 1 within
## `FULL_H` and fades to 0 at `max_h`. {} when nothing is in reach.
## Result: the parse() dict plus {w_time: 0..1, obs_unix: the nearer report's time}.
const FULL_H := 1.0
const MAX_H := 1.5

static func at_time(times: PackedFloat64Array, obs: Array, t: float) -> Dictionary:
	if times.is_empty() or not is_finite(t):
		return {}
	# Last index with times[i] <= t.
	var lo := 0
	var hi := times.size()
	while lo < hi:
		var mid := (lo + hi) >> 1
		if times[mid] <= t:
			lo = mid + 1
		else:
			hi = mid
	var ia := lo - 1
	var ib := lo
	var a_ok := ia >= 0 and (t - times[ia]) <= MAX_H * 3600.0
	var b_ok := ib < times.size() and (times[ib] - t) <= MAX_H * 3600.0
	if a_ok and b_ok:
		var span := times[ib] - times[ia]
		var f := 0.0 if span <= 0.0 else (t - times[ia]) / span
		var out := blend_obs(obs[ia], obs[ib], f)
		out["w_time"] = 1.0
		out["obs_unix"] = times[ia] if f < 0.5 else times[ib]
		return out
	var i := -1
	if a_ok:
		i = ia
	elif b_ok:
		i = ib
	if i < 0:
		return {}
	var dh := absf(times[i] - t) / 3600.0
	var out2: Dictionary = (obs[i] as Dictionary).duplicate(true)
	out2["w_time"] = clampf((MAX_H - dh) / (MAX_H - FULL_H), 0.0, 1.0)
	out2["obs_unix"] = times[i]
	return out2


## Two reports blended by f (0 = a, 1 = b): layers matched in order of base,
## cover and base lerped, an unmatched layer's cover scaled by its own weight;
## CB / TCU and the vertical visibility follow the nearer report.
static func blend_obs(a: Dictionary, b: Dictionary, f: float) -> Dictionary:
	var t := clampf(f if is_finite(f) else 0.0, 0.0, 1.0)
	var near: Dictionary = a if t < 0.5 else b
	var la: Array = a.get("layers", [])
	var lb: Array = b.get("layers", [])
	var layers: Array = []
	var n := maxi(la.size(), lb.size())
	for i in n:
		if i < la.size() and i < lb.size():
			var x: Dictionary = la[i]
			var y: Dictionary = lb[i]
			layers.append({
				"cover_oktas": lerpf(float(x["cover_oktas"]), float(y["cover_oktas"]), t),
				"base_m": lerpf(float(x["base_m"]), float(y["base_m"]), t),
				"cb": bool(x["cb"]) if t < 0.5 else bool(y["cb"]),
				"tcu": bool(x["tcu"]) if t < 0.5 else bool(y["tcu"]),
			})
		elif i < la.size():
			var x2: Dictionary = (la[i] as Dictionary).duplicate()
			x2["cover_oktas"] = float(x2["cover_oktas"]) * (1.0 - t)
			layers.append(x2)
		else:
			var y2: Dictionary = (lb[i] as Dictionary).duplicate()
			y2["cover_oktas"] = float(y2["cover_oktas"]) * t
			layers.append(y2)
	return {
		"auto": bool(a.get("auto", false)) and bool(b.get("auto", false)),
		"layers": layers,
		"vv_m": float(near.get("vv_m", -1.0)),
		"clear": bool(near.get("clear", false)),
		"wx": (near.get("wx", []) as Array).duplicate(),
	}


# ---------------------------------------------------------------------------
# The cache rule
# ---------------------------------------------------------------------------

## May a cached month file still be used? A past month never changes (its file is
## kept); the current month is refetched at most once an hour. `mtime` and `now`
## are unix seconds.
static func cache_is_stale(year: int, month: int, now_year: int, now_month: int,
		mtime: float, now: float) -> bool:
	if year < now_year or (year == now_year and month < now_month):
		return false
	return now - mtime >= 3600.0


static func cache_path(icao: String, year: int, month: int) -> String:
	return "user://weather_cache/metar/%s_%04d_%02d_v1.csv" % [icao.to_upper(), year, month]


## The IEM request URL for one month; the end is the first of the next month,
## cut to tomorrow (UTC) so a request never asks for the future. Carries only the
## station and the dates.
static func request_url(iem_id: String, year: int, month: int, now_unix: float) -> String:
	var ny := year
	var nm := month + 1
	if nm > 12:
		nm = 1
		ny += 1
	var end_t := float(Time.get_unix_time_from_datetime_dict({"year": ny, "month": nm, "day": 1,
		"hour": 0, "minute": 0, "second": 0}))
	var tomorrow := now_unix + 86400.0
	if tomorrow < end_t:
		end_t = tomorrow
	var e := Time.get_datetime_dict_from_unix_time(int(end_t))
	return ("https://mesonet.agron.iastate.edu/cgi-bin/request/asos.py?station=%s&data=metar"
		+ "&year1=%d&month1=%d&day1=1&year2=%d&month2=%d&day2=%d&tz=Etc/UTC&format=onlycomma"
		+ "&report_type=3&report_type=4") % [iem_id.to_upper(), year, month,
		int(e["year"]), int(e["month"]), int(e["day"])]
