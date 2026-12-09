#!/usr/bin/env python3
"""Builds core/storms/data/storm_index.dat: every US tornado since 1950 and every tropical storm
that reached 34 kt, as compact columns the game reads once (core/storms/storm_archive.gd).

Sources (all keyless, downloaded once into tools/storms/cache/, which is gitignored):
  * SPC tornado database      https://www.spc.noaa.gov/wcm/data/1950-2025_actual_tornadoes.csv
  * NHC HURDAT2 (Atlantic, NE + Central Pacific)   https://www.nhc.noaa.gov/data/hurdat/
  * IBTrACS v04r01 since1980 (the other basins: WP, NI, SI, SP, SA)
        https://www.ncei.noaa.gov/data/international-best-track-archive-for-climate-stewardship-ibtracs/v04r01/access/csv/

Wind is the 1-minute sustained wind in knots. HURDAT2 reports it. For IBTrACS the USA_WIND column
(JTWC / NHC, 1-minute, like HURDAT2) is used; where a storm has none, the WMO_WIND (10-minute for most
agencies) is multiplied by 1.12 (the WMO's own 10-min to 1-min ratio, Harper et al. 2010). That
fallback is an ESTIMATE and is counted in the header.

File format (gzip of): "SMS1", u32 meta length, meta JSON (utf-8), then int32 little-endian columns
in the order and with the lengths the meta says. Run:
    python tools/storms/build_storm_index.py            (download if missing, build)
    python tools/storms/build_storm_index.py --self-check
"""
import csv
import datetime as dt
import gzip
import io
import json
import os
import re
import struct
import sys
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
CACHE = os.path.join(HERE, "cache")
OUT = os.path.join(ROOT, "core", "storms", "data", "storm_index.dat")

SPC_URL = "https://www.spc.noaa.gov/wcm/data/1950-2025_actual_tornadoes.csv"
HURDAT_DIR = "https://www.nhc.noaa.gov/data/hurdat/"
IBTRACS_URL = ("https://www.ncei.noaa.gov/data/international-best-track-archive-for-climate-stewardship-"
	"ibtracs/v04r01/access/csv/ibtracs.since1980.list.v04r01.csv")
UA = "SIMbiogenesis-storm-index/1.0"

EPOCH = dt.datetime(1950, 1, 1, tzinfo=dt.timezone.utc)
EPOCH_UNIX = int(EPOCH.timestamp())
MIN_KT = 34
IBTRACS_BASINS = ("WP", "NI", "SI", "SP", "SA")
WMO_TO_1MIN = 1.12


def minutes(utc):
	return int(round((utc - EPOCH).total_seconds() / 60.0))


# --------------------------------------------------------------------------------- SPC tornadoes
def parse_tornado_rows(text):
	"""[{t, slat, slon, elat, elon, mag, len_km, wid_m, fat}] ; t = minutes since 1950-01-01 UTC.
	SPC: dur = end minus start in minutes (0 when the end time is blank or past 10 h). date + time are in tz code 3 = CST (UTC-6, the whole database is kept in CST), 9 = GMT;
	0 / unknown / anything else is read as CST. len is in miles, wid in yards; an end point of
	0, 0 = unknown (the start is used); mag -9 = unknown."""
	out = []
	for r in csv.DictReader(io.StringIO(text)):
		try:
			y, mo, d = (int(x) for x in r["date"].split("-"))
			hh, mm, ss = (int(x) for x in r["time"].split(":"))
			local = dt.datetime(y, mo, d, hh, mm, ss, tzinfo=dt.timezone.utc)
			off = 0 if r["tz"].strip() == "9" else 6
			utc = local + dt.timedelta(hours=off)
			slat, slon = float(r["slat"]), float(r["slon"])
			elat, elon = float(r["elat"]), float(r["elon"])
			if elat == 0.0 and elon == 0.0:
				elat, elon = slat, slon
			dur = 0
			try:
				e = dt.datetime.strptime(r["edat"] + " " + r["etime"], "%Y-%m-%d %H:%M:%S").replace(tzinfo=dt.timezone.utc)
				mins = int(round(((e + dt.timedelta(hours=off)) - utc).total_seconds() / 60.0))
				dur = mins if 0 < mins <= 600 else 0
			except (ValueError, KeyError):
				pass
			out.append({
				"t": minutes(utc), "slat": slat, "slon": slon, "elat": elat, "elon": elon, "dur": dur,
				"mag": int(r["mag"]), "len_km": float(r["len"]) * 1.609344,
				"wid_m": float(r["wid"]) * 0.9144, "fat": int(r["fat"]),
			})
		except (ValueError, KeyError):
			continue
	return out


# --------------------------------------------------------------------------------- HURDAT2
def _ll(tok):
	tok = tok.strip()
	v = float(tok[:-1])
	return -v if tok[-1] in "SW" else v


def parse_hurdat2(text, basin_of=None):
	"""[{id, name, basin, fixes: [(t, lat, lon, kt, mb, rmw_nmi, landfall 0/1)]}]. Header lines have 3 fields
	(ATCF id, name, number of rows), data lines 20 (older files) or 21 (with the radius of maximum wind
	in nautical miles as the last). -999 = missing. Records marked L (landfall) keep their off-hour."""
	out = []
	cur = None
	for raw in text.splitlines():
		line = raw.strip()
		if not line:
			continue
		f = [x.strip() for x in line.split(",")]
		if re.match(r"^[A-Z]{2}\d{6}$", f[0]):
			cur = {"id": f[0], "name": f[1].upper(), "basin": f[0][:2], "fixes": []}
			out.append(cur)
			continue
		if cur is None or len(f) < 8:
			continue
		try:
			utc = dt.datetime.strptime(f[0] + f[1], "%Y%m%d%H%M").replace(tzinfo=dt.timezone.utc)
			kt = int(f[6])
			mb = int(f[7])
			land = 1 if f[2] == "L" else 0
			rmw = int(f[20]) if len(f) > 20 and f[20] else -999
			cur["fixes"].append((minutes(utc), _ll(f[4]), _ll(f[5]), max(kt, 0) if kt > -99 else 0,
				mb if mb > 0 else 0, rmw if rmw > 0 else 0, land))
		except (ValueError, IndexError):
			continue
	return out


# --------------------------------------------------------------------------------- IBTrACS
def parse_ibtracs(lines):
	"""Storms of the basins IBTRACS_BASINS from an IBTrACS csv (an iterable of lines). The second line
	holds the units and is skipped. Rows kept: 6-hourly on the hour, and landfall records (USA_RECORD
	L). Returns (storms, stats) ; stats counts the storms whose wind came from the WMO fallback."""
	rd = csv.DictReader(lines)
	by = {}
	order = []
	for r in rd:
		sid = (r.get("SID") or "").strip()
		if not sid:
			continue  # the units row
		if (r.get("TRACK_TYPE") or "main") not in ("main", "PROVISIONAL", ""):
			continue
		basin = r["BASIN"].strip()
		if basin not in IBTRACS_BASINS:
			continue
		try:
			utc = dt.datetime.strptime(r["ISO_TIME"].strip(), "%Y-%m-%d %H:%M:%S").replace(tzinfo=dt.timezone.utc)
		except ValueError:
			continue
		if not ((utc.hour % 6 == 0 and utc.minute == 0) or (r.get("USA_RECORD") or "").strip() == "L"):
			continue
		try:
			lat, lon = float(r["LAT"]), float(r["LON"])
		except ValueError:
			continue
		kt, est = _ibt_wind(r)
		mb = _int(r.get("USA_PRES")) or _int(r.get("WMO_PRES")) or 0
		rmw = _int(r.get("USA_RMW")) or 0
		s = by.get(sid)
		if s is None:
			name = (r.get("NAME") or "").strip().upper()
			s = {"id": sid, "name": "" if name in ("", "NOT_NAMED", "UNNAMED") else name,
				"basin": basin, "fixes": [], "est": 0}
			by[sid] = s
			order.append(sid)
		land = 1 if (r.get("USA_RECORD") or "").strip() == "L" else 0
		s["fixes"].append((minutes(utc), lat, lon, kt, max(mb, 0), max(rmw, 0), land))
		s["est"] += 1 if est else 0
	return [by[k] for k in order], {"wmo_fallback_fixes": sum(by[k]["est"] for k in order)}


def _int(v):
	try:
		x = float((v or "").strip())
		return int(round(x)) if x > 0 else 0
	except ValueError:
		return 0


def _ibt_wind(r):
	usa = _int(r.get("USA_WIND"))
	if usa > 0:
		return usa, False
	wmo = _int(r.get("WMO_WIND"))
	if wmo > 0:
		return int(round(wmo * WMO_TO_1MIN)), True
	return 0, False


# --------------------------------------------------------------------------------- build
def unwrap_lons(fixes):
	"""The fixes with the longitude made continuous (a track across the date line goes on past 180)."""
	out = []
	prev = None
	for t, lat, lon, kt, mb, rmw, land in fixes:
		if prev is not None:
			while lon - prev > 180.0:
				lon -= 360.0
			while lon - prev < -180.0:
				lon += 360.0
		prev = lon
		out.append((t, lat, lon, kt, mb, rmw, land))
	return out


def keep_storms(storms):
	out = []
	for s in storms:
		fx = sorted(set(s["fixes"]))
		# one fix per instant (a landfall row shares the hour with nothing, but a re-run might)
		seen = {}
		for f in fx:
			seen[f[0]] = f
		fx = [seen[k] for k in sorted(seen)]
		if len(fx) < 2 or max(f[3] for f in fx) < MIN_KT:
			continue
		s = dict(s)
		s["fixes"] = unwrap_lons(fx)
		out.append(s)
	return out


def e2(v):
	return int(round(v * 100.0))


def e4(v):
	return int(round(v * 10000.0))


def build(tornadoes, storms, sources):
	torn = sorted(tornadoes, key=lambda x: (x["t"], x["slat"], x["slon"]))
	# a tornado id is "tor:<minute>:<slat e4>:<slon e4>" ; the rare duplicate is dropped
	seen = set()
	tcols = {k: [] for k in ("t", "slat", "slon", "elat", "elon", "mag", "len", "wid", "fat", "dur")}
	for x in torn:
		key = (x["t"], e4(x["slat"]), e4(x["slon"]))
		if key in seen:
			continue
		seen.add(key)
		tcols["t"].append(x["t"])
		tcols["slat"].append(e4(x["slat"]))
		tcols["slon"].append(e4(x["slon"]))
		tcols["elat"].append(e4(x["elat"]))
		tcols["elon"].append(e4(x["elon"]))
		tcols["mag"].append(x["mag"])
		tcols["len"].append(int(round(x["len_km"] * 100.0)))
		tcols["wid"].append(int(round(x["wid_m"])))
		tcols["fat"].append(x["fat"])
		tcols["dur"].append(x["dur"])
	storms = sorted(storms, key=lambda s: (s["fixes"][0][0], s["id"]))
	scols = {k: [] for k in ("first", "n", "latmin", "latmax", "lonmin", "lonmax", "peak")}
	fcols = {k: [] for k in ("t", "lat", "lon", "kt", "mb", "rmw", "land")}
	ids, names, basins = [], [], []
	for s in storms:
		fx = s["fixes"]
		scols["first"].append(len(fcols["t"]))
		scols["n"].append(len(fx))
		scols["latmin"].append(e2(min(f[1] for f in fx)))
		scols["latmax"].append(e2(max(f[1] for f in fx)))
		scols["lonmin"].append(e2(min(f[2] for f in fx)))
		scols["lonmax"].append(e2(max(f[2] for f in fx)))
		scols["peak"].append(max(f[3] for f in fx))
		ids.append(s["id"])
		names.append(s["name"])
		basins.append(s["basin"])
		for f in fx:
			fcols["t"].append(f[0])
			fcols["lat"].append(e2(f[1]))
			fcols["lon"].append(e2(f[2]))
			fcols["kt"].append(f[3])
			fcols["mb"].append(f[4])
			fcols["rmw"].append(f[5])
			fcols["land"].append(f[6])
	meta = {
		"format": "SMS1", "built": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%d"),
		"epoch_unix": EPOCH_UNIX, "sources": sources,
		"units": {"t": "minutes since 1950-01-01T00:00Z", "tor_lat_lon": "1e-4 deg", "len": "0.01 km",
			"wid": "m", "mag": "EF / F, -9 unknown", "lat_lon": "0.01 deg (lon unwrapped, may pass 180)",
			"kt": "1-minute sustained wind, kt", "mb": "hPa, 0 unknown", "rmw": "nmi, 0 unknown", "land": "1 = a landfall record (L)", "dur": "minutes, 0 unknown",
			"peak": "kt"},
		"counts": {"tornadoes": len(tcols["t"]), "storms": len(ids), "fixes": len(fcols["t"])},
		"sections": [["tor_" + k, len(v)] for k, v in tcols.items()] + [["st_" + k, len(v)] for k, v in scols.items()]
			+ [["fx_" + k, len(v)] for k, v in fcols.items()],
		"storm_id": ids, "storm_name": names, "storm_basin": basins,
	}
	blob = json.dumps(meta, separators=(",", ":")).encode("utf-8")
	buf = io.BytesIO()
	buf.write(b"SMS1")
	buf.write(struct.pack("<I", len(blob)))
	buf.write(blob)
	for cols in (tcols, scols, fcols):
		for k, v in cols.items():
			buf.write(struct.pack("<%di" % len(v), *v))
	return gzip.compress(buf.getvalue(), 9, mtime=0), meta


def fetch(url, path):
	if os.path.exists(path):
		return
	os.makedirs(os.path.dirname(path), exist_ok=True)
	print("downloading", url)
	req = urllib.request.Request(url, headers={"User-Agent": UA})
	with urllib.request.urlopen(req, timeout=300) as r, open(path + ".part", "wb") as f:
		while True:
			chunk = r.read(1 << 20)
			if not chunk:
				break
			f.write(chunk)
	os.replace(path + ".part", path)


def newest_hurdat(listing, kind):
	pat = r"hurdat2-1851-\d{4}-\d{6}\.txt" if kind == "atl" else r"hurdat2-nepac-1949-\d{4}-\d{6}\.txt"
	best = None
	for m in set(re.findall(pat, listing)):
		d = m[:-4].split("-")[-1]  # MMDDYY
		key = (int(d[4:6]), int(d[0:2]), int(d[2:4]))
		if best is None or key > best[0]:
			best = (key, m)
	return best[1] if best else None


def main():
	if "--self-check" in sys.argv:
		return self_check()
	req = urllib.request.Request(HURDAT_DIR, headers={"User-Agent": UA})
	listing = urllib.request.urlopen(req, timeout=60).read().decode("utf-8", "replace")
	atl, nep = newest_hurdat(listing, "atl"), newest_hurdat(listing, "nepac")
	fetch(SPC_URL, os.path.join(CACHE, "torn.csv"))
	fetch(HURDAT_DIR + atl, os.path.join(CACHE, "hurdat_atl.txt"))
	fetch(HURDAT_DIR + nep, os.path.join(CACHE, "hurdat_nepac.txt"))
	fetch(IBTRACS_URL, os.path.join(CACHE, "ibtracs.csv"))
	read = lambda n: open(os.path.join(CACHE, n), encoding="utf-8", newline="").read()
	tornadoes = parse_tornado_rows(read("torn.csv"))
	hur = parse_hurdat2(read("hurdat_atl.txt")) + parse_hurdat2(read("hurdat_nepac.txt"))
	with open(os.path.join(CACHE, "ibtracs.csv"), encoding="utf-8", newline="") as f:
		ibt, st = parse_ibtracs(f)
	storms = keep_storms(hur) + keep_storms(ibt)
	sources = {
		"spc_tornadoes": {"url": SPC_URL, "note": "tz 3 = CST (UTC-6), 9 = GMT"},
		"hurdat2": {"files": [atl, nep], "wind": "1-minute, kt"},
		"ibtracs": {"url": IBTRACS_URL, "basins": list(IBTRACS_BASINS), "wind": "USA_WIND (1-minute), else WMO_WIND x 1.12 (estimate)",
			"wmo_fallback_fixes": st["wmo_fallback_fixes"]},
		"kept": "tropical storms whose wind reached %d kt" % MIN_KT,
	}
	data, meta = build(tornadoes, storms, sources)
	os.makedirs(os.path.dirname(OUT), exist_ok=True)
	with open(OUT, "wb") as f:
		f.write(data)
	print("wrote", OUT, len(data), "bytes", meta["counts"])
	by = {}
	for s in storms:
		by[s["basin"]] = by.get(s["basin"], 0) + 1
	print("storms by basin", by)
	return 0


# --------------------------------------------------------------------------------- self check
# Shaped exactly like the live files (copied from them).
_TOR = ("om,yr,mo,dy,date,time,tz,st,stf,stn,mag,inj,fat,loss,closs,slat,slon,elat,elon,len,wid,ns,sn,sg,f1,f2,f3,f4,fc,edat,etime\n"
	"192,1950,10,01,1950-10-01,21:00:00,3,OK,40,23,1,0,0,4.0,0.0,36.73,-102.52,36.88,-102.3,15.8,10,1,1,1,25,0,0,0,0,,\n"
	"193,1950,10,09,1950-10-09,02:15:00,3,NC,37,9,3,3,0,5.0,0.0,34.17,-78.6,0.0,0.0,2.0,880,1,1,1,47,0,0,0,0,,\n"
	"1105221634-01,2011,05,22,2011-05-22,16:34:00,3,MO,29,0,5,1150,158,2800102000,0,37.0524,-94.5932,36.9838,-94.2213,21.6200,1600,1,1,1,145,97,145,0,0,2011-05-22,17:20:00\n")
_HUR = ("AL142018,            MICHAEL,     38,\n"
	"20181010, 1700,  , HU, 29.9N,  85.4W, 140,  921,  100,   90,   70,   80,   50,   50,   40,   40,   25,   25,   20,   20,   10\n"
	"20181010, 1730, L, HU, 30.0N,  85.5W, 140,  919,  100,   90,   70,   80,   50,   50,   40,   40,   25,   25,   20,   20,   10\n"
	"20181010, 1800,  , HU, 30.1N,  85.6W, 135,  920,  100,   90,   70,   80,   50,   50,   40,   40,   25,   25,   20,   20,   10\n"
	"AL122005,            KATRINA,     34,\n"
	"20050823, 1800,  , TD, 23.1N,  75.1W,  30, 1008,    0,    0,    0,    0,    0,    0,    0,    0,    0,    0,    0,    0, -999\n"
	"20050824, 0000,  , TS, 23.4N,  75.7W,  40, 1007,    0,    0,    0,    0,    0,    0,    0,    0,    0,    0,    0,    0, -999\n")
_IBT = [
	'SID,SEASON,NUMBER,BASIN,SUBBASIN,NAME,ISO_TIME,NATURE,LAT,LON,WMO_WIND,WMO_PRES,WMO_AGENCY,TRACK_TYPE,DIST2LAND,LANDFALL,IFLAG,USA_AGENCY,USA_ATCF_ID,USA_LAT,USA_LON,USA_RECORD,USA_STATUS,USA_WIND,USA_PRES,USA_SSHS,USA_R34_NE,USA_R34_SE,USA_R34_SW,USA_R34_NW,USA_R50_NE,USA_R50_SE,USA_R50_SW,USA_R50_NW,USA_R64_NE,USA_R64_SE,USA_R64_SW,USA_R64_NW,USA_POCI,USA_ROCI,USA_RMW,USA_EYE',
	' ,Year, , , , , , ,degrees_north,degrees_east,kts,mb, , ,km,km, , , ,degrees_north,degrees_east, , ,kts,mb,1,nmile,nmile,nmile,nmile,nmile,nmile,nmile,nmile,nmile,nmile,nmile,nmile,mb,nmile,nmile,nmile',
	'2013306N07162,2013,89,WP,MM,HAIYAN,2013-11-08 00:00:00,TS,11.0,124.8,110,910,tokyo,main,0,0,OOOO___________,jtwc_wp,WP312013,11.0,124.7, ,ST,165,899,5,130,115,120,130,65,60,60,70,50,45,40,50,1000,220,15,20',
	'2013306N07162,2013,89,WP,MM,HAIYAN,2013-11-08 03:00:00,TS,11.2,123.7, , , ,main,21,0,PPPP___________, ,WP312013,11.2,123.6, ,ST,155,907,5,130,115,120,130,65,60,60,70,50,45,40,50,1001,210,13, ',
	'2013306N07162,2013,89,WP,MM,HAIYAN,2013-11-08 06:00:00,TS,11.4,122.6,90,940,tokyo,main,0,0,OOOO___________,jtwc_wp,WP312013,11.4,122.5, ,ST,145,914,5,130,115,120,130,65,60,60,70,50,45,40,50,1002,200,10,10',
	# a row with no USA wind at all (the WMO wind is the fallback) and one of a basin HURDAT2 covers
	'2013306N07162,2013,89,WP,MM,HAIYAN,2013-11-08 12:00:00,TS,11.6,121.6,80,950,tokyo,main,0,0,OOOO___________,jtwc_wp,WP312013,11.6,121.5, ,ST, , ,5,130,115,120,130,65,60,60,70,50,45,40,50,1002,200,10,10',
	'2012296N14283,2012,79,NA,NA,SANDY,2012-10-29 00:00:00,TS,33.9,-71.0,70,950,hurdat_atl,main,461,455,O______________,hurdat_atl,AL182012,33.9,-71.0, ,HU,70,950,1,450,300,400,270,150,150,200,200,0,0,150,0,1004,500,120, ',
]


def self_check():
	n = 0

	def ok(c, what):
		nonlocal n
		n += 1
		if not c:
			print("FAIL", what)
			sys.exit(1)

	t = parse_tornado_rows(_TOR)
	ok(len(t) == 3, "three tornadoes")
	ok(t[2]["mag"] == 5 and abs(t[2]["len_km"] - 21.62 * 1.609344) < 1e-6, "Joplin rating and length")
	# 16:34 CST = 22:34 UTC
	ok(t[2]["t"] == minutes(dt.datetime(2011, 5, 22, 22, 34, tzinfo=dt.timezone.utc)), "tz 3 is CST")
	ok(t[1]["elat"] == t[1]["slat"], "unknown end point uses the start")
	ok(t[2]["dur"] == 46 and t[0]["dur"] == 0, "duration from the end date and time, 0 when blank")
	h = parse_hurdat2(_HUR)
	ok(len(h) == 2 and h[0]["name"] == "MICHAEL" and len(h[0]["fixes"]) == 3, "hurdat headers and rows")
	land = h[0]["fixes"][1]
	ok(land[3] == 140 and abs(land[1] - 30.0) < 1e-9 and abs(land[2] + 85.5) < 1e-9, "landfall fix")
	ok(land[0] == minutes(dt.datetime(2018, 10, 10, 17, 30, tzinfo=dt.timezone.utc)), "landfall time")
	ok(land[5] == 10 and land[6] == 1 and h[0]["fixes"][0][6] == 0, "rmw read from the 21st column, L record flagged")
	ok(h[1]["fixes"][0][5] == 0, "missing rmw is 0")
	s, st = parse_ibtracs(_IBT)
	ok(len(s) == 1 and s[0]["name"] == "HAIYAN" and s[0]["basin"] == "WP", "ibtracs: one WP storm, the NA one left to HURDAT")
	fx = s[0]["fixes"]
	ok(len(fx) == 3, "the 03:00 row is dropped, 00 / 06 / 12 kept")
	ok(fx[0][3] == 165 and fx[0][5] == 15, "USA_WIND and USA_RMW used")
	ok(fx[2][3] == int(round(80 * WMO_TO_1MIN)) and st["wmo_fallback_fixes"] == 1, "WMO wind fallback")
	ok(fx[0][4] == 899, "USA_PRES used")
	kept = keep_storms(s + h)
	ok(len(kept) == 3, "Michael, Katrina (40 kt) and Haiyan kept")
	data, meta = build(t, kept, {})
	raw = gzip.decompress(data)
	ok(raw[:4] == b"SMS1", "magic")
	ok(meta["counts"]["tornadoes"] == 3 and meta["counts"]["storms"] == 3, "counts")
	print("self-check ok,", n, "checks")
	return 0


if __name__ == "__main__":
	sys.exit(main())
