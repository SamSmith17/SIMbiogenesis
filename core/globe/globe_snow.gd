class_name GlobeSnow
extends RefCounted

## Snow on land on the globe: how much of each half degree lay under snow, a
## month at a time since March 2000 (NASA MODIS, baked by
## tools/globe/snow_build.py into core/globe/data/snow/). Pure static.
##
## The two months either side of the date are handed to the ground shader
## (core/globe/globe_snow.gdshaderinc) with the weight between them
## (GlobeSeaIce.month_pair), so the snow line moves with the clock, and each
## winter is that winter's own. A month the record lacks (before 2000, after
## its end, and months the satellite was down) is the mean of that month over
## the whole record.

const DIR := "res://core/globe/data/snow/"
const W := 720
const H := 300
const HEADER := 16
const KIND_LAND := 0
const KIND_YEAR := 1
const KIND_MEAN := 2
## Rows run from the pole to this latitude; Antarctica is left to the photo.
const LAT_BOTTOM := -60.0
const ATTRIBUTION := "Snow: NASA MODIS/Terra MOD10CM (NSIDC DAAC), via NASA GIBS"
## Camera distance (radii): gone below, whole from.
const FADE_NEAR := 0.030
const FADE_FAR := 0.150
const HOVER_MIN := 0.10

static var _files := {}     # name -> parse()


static func has_data() -> bool:
	return FileAccess.file_exists(DIR + "mean.bin") and FileAccess.file_exists(DIR + "land.bin")


## A file's bytes: {kind, step, year, months, raw} or {}. raw = one byte a cell,
## a W x H plane a stored month; percent = byte * step.
static func parse(b: PackedByteArray) -> Dictionary:
	if b.size() <= HEADER or b.slice(0, 4).get_string_from_ascii() != "SNOW" or b[4] != 1:
		return {}
	var months := []
	for m in 12:
		if b.decode_u16(10) & (1 << m):
			months.append(m + 1)
	if b.decode_u16(12) != W or b.decode_u16(14) != H or months.is_empty() or b[6] == 0:
		return {}
	var raw := b.slice(HEADER).decompress(W * H * months.size(), FileAccess.COMPRESSION_DEFLATE)
	if raw.size() != W * H * months.size():
		return {}
	return {"kind": int(b[5]), "step": int(b[6]), "year": b.decode_u16(8), "months": months, "raw": raw}


static func _load(name: String) -> Dictionary:
	if not _files.has(name):
		var p := DIR + name + ".bin"
		# Four files are enough for a pair of months, the mean and the land.
		if _files.size() > 5:
			for k in _files.keys():
				if k != "mean" and k != "land":
					_files.erase(k)
		_files[name] = parse(FileAccess.get_file_as_bytes(p)) if FileAccess.file_exists(p) else {}
	return _files[name]


## A month's cells: {raw (W x H bytes), step, record}. record false = the mean.
static func plane(year: int, month: int) -> Dictionary:
	for name in [str(year), "mean"]:
		var f := _load(name)
		if f.is_empty():
			continue
		var i := (f.months as Array).find(month)
		if i >= 0:
			return {"raw": (f.raw as PackedByteArray).slice(i * W * H, (i + 1) * W * H), "step": int(f.step),
				"record": int(f.kind) == KIND_YEAR}
	return {}


static func plane_image(year: int, month: int) -> Image:
	var p := plane(year, month)
	return null if p.is_empty() else Image.create_from_data(W, H, false, Image.FORMAT_R8, p.raw)


static func land_image() -> Image:
	var f := _load("land")
	return null if f.is_empty() else Image.create_from_data(W, H, false, Image.FORMAT_R8, f.raw)


static func step() -> int:
	return int(_load("mean").get("step", 5))


## Share of the ground under snow at a place, 0..1, the nearest cell; NAN over
## the sea, south of the data, or with none.
static func cover(lat: float, lon: float, year: int, month: int) -> float:
	if lat <= LAT_BOTTOM:
		return NAN
	var x := posmod(int(floorf((lon + 180.0) * 2.0)), W)
	var y := clampi(int(floorf((90.0 - lat) * 2.0)), 0, H - 1)
	var land := _load("land")
	if land.is_empty() or int(land.raw[y * W + x]) * int(land.step) < 30:
		return NAN
	var p := plane(year, month)
	return NAN if p.is_empty() else float(int(p.raw[y * W + x]) * int(p.step)) / 100.0


static func hover_text(lat: float, lon: float, year: int, month: int) -> String:
	var c := cover(lat, lon, year, month)
	if is_nan(c) or c < HOVER_MIN:
		return ""
	var mon := str(GlobeSeaIce.MONTHS[month - 1])
	var label := "%s %d" % [mon, year] if bool(plane(year, month).get("record", false)) \
		else I18n.f("typical {month}", {"month": mon})
	return I18n.f(" · snow {pct}% ({label})", {"pct": "%d" % roundi(c * 100.0), "label": label})
