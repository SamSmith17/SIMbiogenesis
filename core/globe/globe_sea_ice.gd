class_name GlobeSeaIce
extends RefCounted

## Sea ice on the globe (F-050): the data and its decoder (slice 2a), and
## (slice 2b) what the plain shader layer needs: `month_pair` (the two months
## either side of a date and the weight between them), `pair_image` (one R8
## texture per pole in the NATIVE grid, uploaded once per pair, never per
## frame), `image_sample` (a GDScript twin of the shader's read of it, for
## tests) and `hover_text`. Pure static. The shader is core/globe/sea_ice.gdshaderinc
## (it mirrors the SI_* constants' numbers; globe_selftest reads them back);
## the toggle and the hover line are in scenes/ui/globe/globe_mode.gd. The
## look (soft edge, leads, colour, coast) is slice 3.
##
## The DATA is core/globe/data/sea_ice/, built offline by
## tools/globe/sea_ice_build.py from the NOAA / NSIDC Sea Ice Index (G02135 v4,
## monthly concentration, January 1979 to the newest complete month). It is
## kept on NSIDC's own 25 km polar stereographic grids (north 304 x 448,
## EPSG:3411; south 316 x 332, EPSG:3412): `project` / `unproject` map a
## latitude / longitude onto them, so nothing was resampled at build time.
## Per pole:
##   <pole>_mask.bin      ocean 0 / coast 1 / land 2 per cell
##   <pole>_<YYYY>.bin    that year's months (a month NSIDC lacks is absent)
##   <pole>_early.bin     the median of 1979..1988, per month
##   <pole>_recent.bin    the median of the last 10 complete years, per month
## and index.json (which years / months exist). The pole hole is already
## filled. A date takes its own month when the record has it; otherwise the
## "early" climatology before 2003 (before the record, and the 1987-88 gap)
## and the "recent" one from 2003 on (and past the record's end), because the
## 1981-2010 median would put too much ice into recent and future months.
##
## File layout (little endian), 20-byte header then a zlib stream:
##   0 "SICE"  4 version  5 pole (0 north, 1 south)  6 kind (0 mask, 1 year,
##   2 climatology)  7 step (percent per stored unit)  8 year_a u16
##   10 months_mask u16 (bit m-1 = month m stored)  12 width u16  14 height u16
##   16 year_b u16  18 reserved.
## The stream is one width x height plane per stored month, in month order,
## each cell = round(concentration % / step).

const DATA_DIR := "res://core/globe/data/sea_ice"
const MAGIC := "SICE"
const VERSION := 1
const HEADER_BYTES := 20
const KIND_MASK := 0
const KIND_YEAR := 1
const KIND_CLIM := 2
const POLE_NORTH := 0
const POLE_SOUTH := 1
const POLE_NAMES := ["north", "south"]
const CELL_OCEAN := 0
const CELL_COAST := 1
const CELL_LAND := 2
## From this year a date the record lacks takes "recent", before it "early".
const RECENT_FROM_YEAR := 2003
const ATTRIBUTION := "Sea ice: NOAA / NSIDC Sea Ice Index v4 (Fetterer et al.)"
const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
## How many decoded year files stay in memory (a year is ~1.6 MB north).
const CACHE_MAX := 6
## A coast cell has no value of its own: a point there reads the nearest ocean
## cell within this many cells.
const NEAREST_CELLS := 3
## Under this concentration (0..1) nothing is drawn and the hover stays quiet.
const ICE_MIN := 0.15
## The layer's camera distance (globe radii): gone below FADE_NEAR, whole from
## FADE_FAR out (a 25 km cell says nothing a photo does not, close in).
const FADE_FAR := 0.03
const FADE_NEAR := 0.012
## pair_image's panels, left to right, each one grid wide: the first month's
## cells, the second month's, and the mask (0 ocean, 1 coast, 2 land).
const PANEL_A := 0
const PANEL_B := 1
const PANEL_MASK := 2
## The drawn ice fades out as the ocean share of the four cells round a point
## falls under this (the shader's SI_SHORE): no saw teeth along coasts.
const SHORE_SHARE := 0.35
## The hover says nothing about ice closer to the equator than this many degrees.
const HOVER_MIN_LAT := 30.0

## Hughes 1980 ellipsoid, as NSIDC's grids use it.
const ELL_A := 6378273.0
const ELL_E2 := 0.006693883
## The grids: width, height, left edge x (m), top edge y (m), cell (m), true
## scale latitude, central meridian, hemisphere sign.
const GRIDS := [
	{"w": 304, "h": 448, "x0": -3850000.0, "y0": 5850000.0, "cell": 25000.0,
		"lat_ts": 70.0, "lon0": -45.0, "sign": 1.0},
	{"w": 316, "h": 332, "x0": -3950000.0, "y0": 4350000.0, "cell": 25000.0,
		"lat_ts": 70.0, "lon0": 0.0, "sign": -1.0},
]

static var _index: Dictionary
static var _masks := {}          # pole -> parsed mask file
static var _files := {}          # file name -> parsed file (newest last)
static var _order: Array[String] = []


# -- the projection -----------------------------------------------------------

static func _t_of(phi: float) -> float:
	var e := sqrt(ELL_E2)
	var s := sin(phi)
	return tan(PI / 4.0 - phi / 2.0) / pow((1.0 - e * s) / (1.0 + e * s), e / 2.0)


static func _m_of(phi: float) -> float:
	var s := sin(phi)
	return cos(phi) / sqrt(1.0 - ELL_E2 * s * s)


## (x, y) metres on the pole's polar stereographic plane (origin at the pole).
static func project(pole: int, lat: float, lon: float) -> Vector2:
	var g: Dictionary = GRIDS[pole]
	var sg: float = g.sign
	var phi := deg_to_rad(lat) * sg          # the south is the north mirrored
	var phic := deg_to_rad(float(g.lat_ts))
	var rho := ELL_A * _m_of(phic) * _t_of(phi) / _t_of(phic)
	var dl := deg_to_rad(lon - float(g.lon0))
	return Vector2(rho * sin(dl), -sg * rho * cos(dl))


## The inverse: (latitude, longitude) in degrees, longitude in -180..180.
static func unproject(pole: int, x: float, y: float) -> Vector2:
	var g: Dictionary = GRIDS[pole]
	var sg: float = g.sign
	var phic := deg_to_rad(float(g.lat_ts))
	var rho := sqrt(x * x + y * y)
	var t := rho * _t_of(phic) / (ELL_A * _m_of(phic))
	var chi := PI / 2.0 - 2.0 * atan(t)
	var e2 := ELL_E2
	var e4 := e2 * e2
	var e6 := e4 * e2
	var e8 := e4 * e4
	var phi := chi + (e2 / 2.0 + 5.0 * e4 / 24.0 + e6 / 12.0 + 13.0 * e8 / 360.0) * sin(2.0 * chi) \
		+ (7.0 * e4 / 48.0 + 29.0 * e6 / 240.0 + 811.0 * e8 / 11520.0) * sin(4.0 * chi) \
		+ (7.0 * e6 / 120.0 + 81.0 * e8 / 1120.0) * sin(6.0 * chi) \
		+ (4279.0 * e8 / 161280.0) * sin(8.0 * chi)
	var lon := float(g.lon0) + rad_to_deg(atan2(x, -sg * y))
	return Vector2(rad_to_deg(phi) * sg, wrapf(lon, -180.0, 180.0))


## Fractional grid coordinates (column, row) of a point: cell centres sit at
## integer + 0.5, so cell (i, j) covers [i, i + 1) x [j, j + 1).
static func grid_pos(pole: int, lat: float, lon: float) -> Vector2:
	var g: Dictionary = GRIDS[pole]
	var p := project(pole, lat, lon)
	return Vector2((p.x - float(g.x0)) / float(g.cell), (float(g.y0) - p.y) / float(g.cell))


## The pole whose grid a latitude belongs to (the equator's north side is the north).
static func pole_of(lat: float) -> int:
	return POLE_NORTH if lat >= 0.0 else POLE_SOUTH


# -- files --------------------------------------------------------------------

static func file_path(pole: int, name: String) -> String:
	return "%s/%s_%s.bin" % [DATA_DIR, POLE_NAMES[pole], name]


## One file's bytes as {ok, error, pole, kind, step, year_a, year_b,
## months_mask, w, h, planes} (planes: 12 PackedByteArrays, month m at m - 1,
## empty where the file has no such month). Pure; tests feed hand-made bytes.
static func parse_file(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < HEADER_BYTES or bytes.slice(0, 4).get_string_from_ascii() != MAGIC:
		return {"ok": false, "error": "not a sea-ice file"}
	if bytes[4] != VERSION:
		return {"ok": false, "error": "sea-ice file version %d" % bytes[4]}
	var r := {"ok": true, "pole": bytes[5], "kind": bytes[6], "step": maxi(bytes[7], 1),
		"year_a": bytes.decode_u16(8), "months_mask": bytes.decode_u16(10),
		"w": bytes.decode_u16(12), "h": bytes.decode_u16(14), "year_b": bytes.decode_u16(16)}
	var n := 0
	for m in 12:
		if (int(r.months_mask) >> m) & 1:
			n += 1
	var plane_size := int(r.w) * int(r.h)
	var planes: Array = []
	planes.resize(12)
	for m in 12:
		planes[m] = PackedByteArray()
	if n > 0:
		var raw := bytes.slice(HEADER_BYTES).decompress(n * plane_size, FileAccess.COMPRESSION_DEFLATE)
		if raw.size() != n * plane_size:
			return {"ok": false, "error": "sea-ice file damaged (%d of %d bytes)" % [raw.size(), n * plane_size]}
		var at := 0
		for m in 12:
			if (int(r.months_mask) >> m) & 1:
				planes[m] = raw.slice(at, at + plane_size)
				at += plane_size
	r["planes"] = planes
	return r


static func _load(pole: int, name: String) -> Dictionary:
	var p := file_path(pole, name)
	if _files.has(p):
		return _files[p]
	if not FileAccess.file_exists(p):
		return {"ok": false, "error": "missing " + p}
	var f := parse_file(FileAccess.get_file_as_bytes(p))
	if bool(f.ok):
		_files[p] = f
		_order.append(p)
		while _order.size() > CACHE_MAX:
			_files.erase(_order.pop_front())
	return f


## The pole's land / coast / ocean cells (kind 0 file, plane at month 1).
static func mask(pole: int) -> Dictionary:
	if not _masks.has(pole):
		var f := _load(pole, "mask")
		if not bool(f.ok):
			return f
		_masks[pole] = {"ok": true, "w": f.w, "h": f.h, "cells": (f.planes as Array)[0]}
	return _masks[pole]


## index.json: {north: {years: {"1979": months_mask, ...}, early, recent, grid},
## south: {...}, step_percent, built, source}. Empty when the data is missing.
static func index() -> Dictionary:
	if _index.is_empty():
		var p := DATA_DIR + "/index.json"
		if FileAccess.file_exists(p):
			var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
			if d is Dictionary:
				_index = d
	return _index


static func has_data() -> bool:
	return not index().is_empty()


## The months the record holds for a year, as a bit mask (bit m-1 = month m).
static func record_mask(pole: int, year: int) -> int:
	var d: Dictionary = (index().get(POLE_NAMES[pole], {}) as Dictionary).get("years", {})
	return int(d.get(str(year), 0))


## First and last year of the record for a pole ([0, 0] with no data).
static func record_span(pole: int) -> Vector2i:
	var d: Dictionary = (index().get(POLE_NAMES[pole], {}) as Dictionary).get("years", {})
	var lo := 0
	var hi := 0
	for k in d.keys():
		var y := int(k)
		if lo == 0 or y < lo:
			lo = y
		hi = maxi(hi, y)
	return Vector2i(lo, hi)


# -- which data a date uses ---------------------------------------------------

## {year, month} of a unix time (UTC).
static func month_of_unix(unix: float) -> Vector2i:
	var d := Time.get_datetime_dict_from_unix_time(int(floorf(unix)))
	return Vector2i(int(d.year), int(d.month))


## {year, month} of a Julian date (what GlobeView.current_jd() returns).
static func month_of_jd(jd: float) -> Vector2i:
	return month_of_unix(GlobeWeather.unix_from_jd(jd))


## What one month's picture is built from, given the record's months for that
## year (a bit mask): {kind: "record" | "early" | "recent", year}. Pure.
static func source_for(year: int, month: int, record_months: int) -> Dictionary:
	if month >= 1 and month <= 12 and (record_months >> (month - 1)) & 1:
		return {"kind": "record", "year": year}
	return {"kind": "early" if year < RECENT_FROM_YEAR else "recent", "year": year}


## The month's plane for a pole and date: {ok, kind, year, month, w, h, step,
## cells, label}. `cells` = one byte per cell, concentration % = byte x step.
static func month_plane(pole: int, year: int, month: int) -> Dictionary:
	if month < 1 or month > 12 or not has_data():
		return {"ok": false, "error": "no sea-ice data"}
	var src := source_for(year, month, record_mask(pole, year))
	var f: Dictionary
	if src.kind == "record":
		f = _load(pole, str(year))
	else:
		f = _load(pole, str(src.kind))
	if not bool(f.ok):
		return f
	var cells: PackedByteArray = (f.planes as Array)[month - 1]
	if cells.is_empty():
		return {"ok": false, "error": "no %s plane for month %d" % [src.kind, month]}
	var lbl := ""
	if src.kind == "record":
		lbl = "%s %d" % [MONTHS[month - 1], year]
	else:
		lbl = I18n.f("typical {month}, {a}–{b} (no record for this date)",
			{"month": MONTHS[month - 1], "a": "%d" % int(f.year_a), "b": "%d" % int(f.year_b)})
	return {"ok": true, "kind": src.kind, "year": year, "month": month, "w": f.w, "h": f.h,
		"step": f.step, "cells": cells, "label": lbl, "year_a": f.year_a, "year_b": f.year_b}


# -- reading a point ----------------------------------------------------------

## Concentration 0..1 at a point from one plane (`plane` as month_plane / a
## test builds it, `mk` = mask(pole)). Bilinear over the ocean cells only;
## a point whose four cells are all coast / land takes the nearest ocean cell
## within NEAREST_CELLS. NAN off the grid or where no ocean is near.
static func sample(pole: int, plane: Dictionary, mk: Dictionary, lat: float, lon: float) -> float:
	var w := int(plane.w)
	var h := int(plane.h)
	var g := grid_pos(pole, lat, lon)
	if g.x < 0.0 or g.y < 0.0 or g.x >= w or g.y >= h:
		return NAN
	var cells: PackedByteArray = plane.cells
	var mc: PackedByteArray = mk.cells
	var step := float(plane.step)
	var fx := g.x - 0.5
	var fy := g.y - 0.5
	var i0 := floori(fx)
	var j0 := floori(fy)
	var tx := fx - i0
	var ty := fy - j0
	var sum := 0.0
	var wsum := 0.0
	for dj in 2:
		for di in 2:
			var i := i0 + di
			var j := j0 + dj
			if i < 0 or j < 0 or i >= w or j >= h or mc[j * w + i] != CELL_OCEAN:
				continue
			var wt := (tx if di == 1 else 1.0 - tx) * (ty if dj == 1 else 1.0 - ty)
			sum += wt * float(cells[j * w + i])
			wsum += wt
	if wsum > 1e-6:
		return clampf(sum / wsum * step / 100.0, 0.0, 1.0)
	var ci := clampi(floori(g.x), 0, w - 1)
	var cj := clampi(floori(g.y), 0, h - 1)
	var best := -1
	var best_d := 1e9
	for dj in range(-NEAREST_CELLS, NEAREST_CELLS + 1):
		for di in range(-NEAREST_CELLS, NEAREST_CELLS + 1):
			var i := ci + di
			var j := cj + dj
			if i < 0 or j < 0 or i >= w or j >= h or mc[j * w + i] != CELL_OCEAN:
				continue
			var d := Vector2(i + 0.5, j + 0.5).distance_squared_to(g)
			if d < best_d:
				best_d = d
				best = j * w + i
	if best < 0:
		return NAN
	return clampf(float(cells[best]) * step / 100.0, 0.0, 1.0)


## Concentration 0..1 at a point on a date (the pole follows the latitude's
## sign). NAN where the data has none (off the polar grids, land, no data).
static func concentration(lat: float, lon: float, year: int, month: int) -> float:
	var pole := pole_of(lat)
	var plane := month_plane(pole, year, month)
	if not bool(plane.ok):
		return NAN
	var mk := mask(pole)
	if not bool(mk.ok):
		return NAN
	return sample(pole, plane, mk, lat, lon)


## A polar cap as an equirect image for a shader to draw: north up,
## longitude -180 at the left, `res` degrees a pixel, from `lat_edge` to the
## pole (a north pole image runs lat_edge..90, a south one -90..-lat_edge;
## lat_edge is positive either way). FORMAT_R8, value = concentration; cells
## with no value (land, off the grid) read 0.
static func equirect_image(pole: int, plane: Dictionary, mk: Dictionary, lat_edge: float, res: float) -> Image:
	var w := int(roundf(360.0 / res))
	var h := int(roundf((90.0 - lat_edge) / res))
	var img := Image.create(w, h, false, Image.FORMAT_R8)
	var data := PackedByteArray()
	data.resize(w * h)
	for y in h:
		var lat := (90.0 - (y + 0.5) * res) if pole == POLE_NORTH else (-lat_edge - (y + 0.5) * res)
		for x in w:
			var v := sample(pole, plane, mk, lat, -180.0 + (x + 0.5) * res)
			data[y * w + x] = 0 if is_nan(v) else clampi(roundi(v * 255.0), 0, 255)
	img.set_data(w, h, false, Image.FORMAT_R8, data)
	return img


# -- the shader layer (F-050 slice 2b) ---------------------------------------

static func _add_month(y: int, m: int, d: int) -> Vector2i:
	var k := y * 12 + (m - 1) + d
	return Vector2i(int(floorf(float(k) / 12.0)), posmod(k, 12) + 1)


static func _month_start(y: int, m: int) -> float:
	return float(Time.get_unix_time_from_datetime_dict(
		{"year": y, "month": m, "day": 1, "hour": 0, "minute": 0, "second": 0}))


## Where the middle of a month falls (unix seconds).
static func month_centre(y: int, m: int) -> float:
	var nx := _add_month(y, m, 1)
	return 0.5 * (_month_start(y, m) + _month_start(nx.x, nx.y))


## The two months either side of a Julian date and the weight between them:
## {ay, am, by, bm, w, key}. A month's picture is true at its middle, so a date
## before the middle takes the month before (A) and this one (B), a date after
## it this one (A) and the next (B); w is 0 at A's middle, 1 at B's. `key`
## names the pair ("2012-02|2012-03"): a texture is rebuilt only when it changes.
static func month_pair(jd: float) -> Dictionary:
	var u := GlobeWeather.unix_from_jd(jd)
	var ym := month_of_unix(u)
	var c := month_centre(ym.x, ym.y)
	var a := ym
	var b := ym
	if u < c:
		a = _add_month(ym.x, ym.y, -1)
	else:
		b = _add_month(ym.x, ym.y, 1)
	var ca := month_centre(a.x, a.y)
	var cb := month_centre(b.x, b.y)
	return {"ay": a.x, "am": a.y, "by": b.x, "bm": b.y,
		"w": clampf((u - ca) / (cb - ca), 0.0, 1.0),
		"key": "%04d-%02d|%04d-%02d" % [a.x, a.y, b.x, b.y]}


## What the shader reads for one pole and a month_pair: {image, step} or {}.
## One FORMAT_R8 image, three grids wide (PANEL_A, PANEL_B, PANEL_MASK), each
## panel the pole's native grid, the cells as the file holds them (concentration
## % = byte x step; the mask 0 ocean / 1 coast / 2 land). Nothing is resampled
## and nothing is decoded per pixel, only whole rows are joined, so a rebuild is
## cheap enough for the frame a month changes. A month the data lacks reads as
## the other one (both missing: {}).
static func pair_image(pole: int, pair: Dictionary) -> Dictionary:
	var mk := mask(pole)
	if not bool(mk.ok):
		return {}
	var pa := month_plane(pole, int(pair.ay), int(pair.am))
	var pb := month_plane(pole, int(pair.by), int(pair.bm))
	if not bool(pa.ok) and not bool(pb.ok):
		return {}
	if not bool(pa.ok):
		pa = pb
	elif not bool(pb.ok):
		pb = pa
	var w := int(pa.w)
	var h := int(pa.h)
	var ca: PackedByteArray = pa.cells
	var cb: PackedByteArray = pb.cells
	var cm: PackedByteArray = mk.cells
	var out := PackedByteArray()
	for j in h:
		out.append_array(ca.slice(j * w, (j + 1) * w))
		out.append_array(cb.slice(j * w, (j + 1) * w))
		out.append_array(cm.slice(j * w, (j + 1) * w))
	return {"image": Image.create_from_data(3 * w, h, false, Image.FORMAT_R8, out), "step": float(pa.step)}


## The shader's read of a pair_image, line for line (the bilinear over ocean
## cells only, the two months mixed by `mix_w`): concentration 0..1, or NAN
## where the shader draws nothing (off the grid, land, no ocean cell near).
## The coast fallback of `sample` is NOT here: the shader has none (slice 3).
static func image_sample(pole: int, img: Image, step: float, lat: float, lon: float, mix_w: float) -> float:
	var g: Dictionary = GRIDS[pole]
	var w := int(g.w)
	var h := int(g.h)
	var gp := grid_pos(pole, lat, lon)
	if gp.x < 0.0 or gp.y < 0.0 or gp.x >= w or gp.y >= h:
		return NAN
	var fx := gp.x - 0.5
	var fy := gp.y - 0.5
	var i0 := floori(fx)
	var j0 := floori(fy)
	var tx := fx - i0
	var ty := fy - j0
	var sum := 0.0
	var wsum := 0.0
	for dj in 2:
		for di in 2:
			var i := i0 + di
			var j := j0 + dj
			if i < 0 or j < 0 or i >= w or j >= h:
				continue
			if roundi(img.get_pixel(i + PANEL_MASK * w, j).r * 255.0) != CELL_OCEAN:
				continue
			var a := float(roundi(img.get_pixel(i + PANEL_A * w, j).r * 255.0))
			var b := float(roundi(img.get_pixel(i + PANEL_B * w, j).r * 255.0))
			var wt := (tx if di == 1 else 1.0 - tx) * (ty if dj == 1 else 1.0 - ty)
			sum += wt * lerpf(a, b, mix_w)
			wsum += wt
	if wsum <= 1e-4:
		return NAN
	return clampf(sum / wsum * step / 100.0, 0.0, 1.0) * smoothstep(0.0, SHORE_SHARE, wsum)


## The hover words for a point in a calendar month, or "" when there is nothing
## to say (land, open water, under 15 %, nearer the equator than 30 degrees, no
## data). A real month: " · sea ice 85% (Mar 2012)"; a typical month (the record
## lacks the date): " · sea ice 85% · typical Mar, 2016–2025 (no record for this date)".
## The globe's hover line calls this; so does globe_selftest.
static func hover_text(lat: float, lon: float, year: int, month: int) -> String:
	if absf(lat) < HOVER_MIN_LAT:
		return ""
	var c := concentration(lat, lon, year, month)
	if is_nan(c):
		return ""
	var pct := roundi(c * 100.0)
	if pct < roundi(ICE_MIN * 100.0):
		return ""
	var pl := month_plane(pole_of(lat), year, month)
	if not bool(pl.ok):
		return ""
	if pl.kind == "record":
		return I18n.f(" · sea ice {pct}% ({label})", {"pct": "%d" % pct, "label": str(pl.label)})
	return I18n.f(" · sea ice {pct}% · {label}", {"pct": "%d" % pct, "label": str(pl.label)})
