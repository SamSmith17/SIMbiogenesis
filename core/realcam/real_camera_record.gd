class_name RealCameraRecord
extends RefCounted

## One real camera of a world (F-052, plan §1.5). A plain Dictionary so it
## goes straight to JSON; this class owns its defaults, clamping and checks.
##
## RULES
##  * from_dict fills every missing key with its default (a dict with no
##    "version" is v0), clamps every value, replaces a non-finite number with
##    its default, and KEEPS unknown keys (ClimelapseExportOptions.normalize
##    style). to_dict always stamps the current VERSION.
##  * NO LOCAL PATHS. WorldStore copies, asset packs and the multiplayer guest
##    all iterate WorldPaths.KINDS, so a home path in the record would travel.
##    time.file_name is a bare name (any folder part is dropped), file_size and
##    file_sig (sha1 of the first 64 KB) identify the file; the machine's full
##    path lives in RealCameraStore's per-machine source pref.
##  * validate() returns stable message CODES (the workspace turns them into
##    I18n text; this file is autoload-free so it loads under --script).
##
## SHAPE (see the plan): id, name, pose {mode, site, geo, heading_deg,
## pitch_deg, roll_deg}, image {w, h}, lens {f_px, cx, cy, fisheye, k[4],
## near_m, far_m}, vignette {v[3]}, color {exposure_ev, wb_temp_k, wb_tint,
## saturation}, time {...}, solve {pairs, horizon, shadows, flags, last}.

const VERSION := 1
const SOURCES := ["photo", "video", "live"]
const POSE_MODES := ["site", "geo"]
const CURVE_MODES := ["F", "k12", "off"]
const MAX_SIDE := 16384
const MSG_CORNERS_PAST_MAX_THETA := "corners_past_max_theta"
const MSG_PRINCIPAL_OUTSIDE_IMAGE := "principal_point_outside_image"


static func defaults() -> Dictionary:
	return {
		"version": VERSION,
		"id": "",
		"name": "Camera",
		"pose": {
			"mode": "site",
			"site": [0.0, 0.0, 0.0],
			"geo": {"lat": 0.0, "lon": 0.0, "agl_m": 2.0},
			"heading_deg": 0.0, "pitch_deg": 0.0, "roll_deg": 0.0,
		},
		"image": {"w": 1920, "h": 1080},
		"lens": {
			"f_px": 1000.0, "cx": 959.5, "cy": 539.5, "fisheye": 0.0,
			"k": [0.0, 0.0, 0.0, 0.0], "near_m": 0.1, "far_m": 40000.0,
		},
		"vignette": {"v": [0.0, 0.0, 0.0]},
		"color": {"exposure_ev": 0.0, "wb_temp_k": 6500.0, "wb_tint": 0.0, "saturation": 1.0,
			"match_exposure": false, "ev_by_frame": {}},
		"time": {
			"source": "photo", "file_name": "", "file_size": 0, "file_sig": "",
			"start_utc_unix": 0.0, "start_is_local": false,
			"interval_s": 15.0, "fps": 25.0, "frame_count": 1,
			"photo_utc_offset_h": null, "clock_offset_s": 0.0,
		},
		"solve": {
			"pairs": [], "horizon": [], "shadows": [],
			"flags": {"position": false, "principal": false, "curve": "F"},
			"last": {"rms_px": 0.0, "n": 0, "at": "", "sigma": {}, "params": {}},
		},
	}


## "rc_" + 8 hex digits.
static func new_id() -> String:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return "rc_%08x" % rng.randi()


static func is_valid_id(id: String) -> bool:
	if id.length() != 11 or not id.begins_with("rc_"):
		return false
	for i in range(3, 11):
		var c := id.unicode_at(i)
		if not ((c >= 48 and c <= 57) or (c >= 97 and c <= 102)):
			return false
	return true


## Normalise any camera dict (v0 = no "version"; missing keys, junk values,
## non-finite numbers) into a current-version record. Never raises.
static func from_dict(d: Dictionary) -> Dictionary:
	var out: Dictionary = d.duplicate(true)
	# v0 had no version key and the same shape, so migration is just "fill".
	out["version"] = VERSION
	var id := str(out.get("id", ""))
	out["id"] = id if is_valid_id(id) else new_id()
	out["name"] = str(out.get("name", "Camera")).strip_edges().left(80)
	if str(out["name"]).is_empty():
		out["name"] = "Camera"

	var img := _sub(out, "image")
	var wpx := _int(img, "w", 1920, 16, MAX_SIDE)
	var hpx := _int(img, "h", 1080, 16, MAX_SIDE)
	img["w"] = wpx
	img["h"] = hpx

	var pose := _sub(out, "pose")
	var mode := str(pose.get("mode", "site"))
	pose["mode"] = mode if POSE_MODES.has(mode) else "site"
	pose["site"] = _vec(pose, "site", 3, [0.0, 0.0, 0.0], -1.0e7, 1.0e7)
	var geo := _sub(pose, "geo")
	geo["lat"] = _num(geo, "lat", 0.0, -90.0, 90.0)
	geo["lon"] = _num(geo, "lon", 0.0, -180.0, 180.0)
	geo["agl_m"] = _num(geo, "agl_m", 2.0, -1000.0, 100000.0)
	pose["heading_deg"] = fposmod(_num(pose, "heading_deg", 0.0, -1.0e6, 1.0e6), 360.0)
	pose["pitch_deg"] = _num(pose, "pitch_deg", 0.0, -90.0, 90.0)
	var roll := wrapf(_num(pose, "roll_deg", 0.0, -1.0e6, 1.0e6), -180.0, 180.0)
	pose["roll_deg"] = roll

	var lens := _sub(out, "lens")
	lens["f_px"] = _num(lens, "f_px", 1000.0, 1.0, 100000.0)
	lens["cx"] = _num(lens, "cx", (float(wpx) - 1.0) * 0.5, -4.0 * float(wpx), 5.0 * float(wpx))
	lens["cy"] = _num(lens, "cy", (float(hpx) - 1.0) * 0.5, -4.0 * float(hpx), 5.0 * float(hpx))
	lens["fisheye"] = _num(lens, "fisheye", 0.0, 0.0, 1.0)
	lens["k"] = _vec(lens, "k", 4, [0.0, 0.0, 0.0, 0.0], -10.0, 10.0)
	var near_m := _num(lens, "near_m", 0.1, 0.001, 1000.0)
	lens["near_m"] = near_m
	lens["far_m"] = _num(lens, "far_m", 40000.0, near_m + 0.001, 1.0e7)

	var vig := _sub(out, "vignette")
	vig["v"] = _vec(vig, "v", 3, [0.0, 0.0, 0.0], -4.0, 4.0)

	var col := _sub(out, "color")
	col["exposure_ev"] = _num(col, "exposure_ev", 0.0, -8.0, 8.0)
	col["wb_temp_k"] = _num(col, "wb_temp_k", 6500.0, 1500.0, 40000.0)
	col["wb_tint"] = _num(col, "wb_tint", 0.0, -1.0, 1.0)
	col["saturation"] = _num(col, "saturation", 1.0, 0.0, 4.0)
	# "Match exposure to the frame" (slice 3, RealCamExposure): the option and the
	# per-frame EVs the workspace measured, ev_by_frame {"<frame>": ev}.
	col["match_exposure"] = bool(col.get("match_exposure", false))
	col["ev_by_frame"] = RealCamExposure.clean_table(col.get("ev_by_frame", {}))

	var tm := _sub(out, "time")
	var src := str(tm.get("source", "photo"))
	tm["source"] = src if SOURCES.has(src) else "photo"
	tm["file_name"] = str(tm.get("file_name", "")).replace("\\", "/").get_file().left(200)
	tm["file_size"] = _int(tm, "file_size", 0, 0, 1 << 50)
	tm["file_sig"] = str(tm.get("file_sig", "")).left(40)
	tm["start_utc_unix"] = _num(tm, "start_utc_unix", 0.0, -1.0e11, 1.0e11)
	tm["start_is_local"] = bool(tm.get("start_is_local", false))
	tm["interval_s"] = _num(tm, "interval_s", 15.0, 0.001, 3.2e7)
	tm["fps"] = _num(tm, "fps", 25.0, 0.1, 1000.0)
	tm["frame_count"] = _int(tm, "frame_count", 1, 0, 10000000)
	if tm.get("photo_utc_offset_h") == null:
		tm["photo_utc_offset_h"] = null
	else:
		var po = tm["photo_utc_offset_h"]
		if (po is float or po is int) and is_finite(float(po)):
			tm["photo_utc_offset_h"] = clampf(float(po), -14.0, 14.0)
		else:
			tm["photo_utc_offset_h"] = null
	tm["clock_offset_s"] = _num(tm, "clock_offset_s", 0.0, -1.0e7, 1.0e7)

	var solve := _sub(out, "solve")
	for key in ["pairs", "horizon", "shadows"]:
		if not (solve.get(key) is Array):
			solve[key] = []
	var flags := _sub(solve, "flags")
	flags["position"] = bool(flags.get("position", false))
	flags["principal"] = bool(flags.get("principal", false))
	var curve := str(flags.get("curve", "F"))
	flags["curve"] = curve if CURVE_MODES.has(curve) else "F"
	var last := _sub(solve, "last")
	last["rms_px"] = _num(last, "rms_px", 0.0, 0.0, 1.0e9)
	last["n"] = _int(last, "n", 0, 0, 1 << 30)
	last["at"] = str(last.get("at", ""))
	if not (last.get("sigma") is Dictionary):
		last["sigma"] = {}
	if not (last.get("params") is Dictionary):
		last["params"] = {}
	return out


## The record as it is written to disk (normalised, VERSION stamped).
static func to_dict(rec: Dictionary) -> Dictionary:
	return from_dict(rec)


## The paths of every non-finite number in `d` (NaN / inf), for diagnostics.
static func find_nonfinite(d, path: String = "") -> PackedStringArray:
	var out := PackedStringArray()
	if d is float:
		if not is_finite(d):
			out.append(path)
	elif d is Dictionary:
		for key in d.keys():
			out.append_array(find_nonfinite(d[key], "%s/%s" % [path, str(key)]))
	elif d is Array:
		for i in d.size():
			out.append_array(find_nonfinite(d[i], "%s[%d]" % [path, i]))
	return out


static func lens_of(rec: Dictionary) -> CameraLens:
	var norm := from_dict(rec)
	var img: Dictionary = norm["image"]
	var ld: Dictionary = (norm["lens"] as Dictionary).duplicate()
	ld["w"] = img["w"]
	ld["h"] = img["h"]
	return CameraLens.from_dict(ld)


## Problems the workspace must show (message codes; empty = fine).
static func validate(rec: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var lens := lens_of(rec)
	if not lens.corners_in_range():
		out.append(MSG_CORNERS_PAST_MAX_THETA)
	if lens.cx < 0.0 or lens.cx > float(lens.w) or lens.cy < 0.0 or lens.cy > float(lens.h):
		out.append(MSG_PRINCIPAL_OUTSIDE_IMAGE)
	return out


# -- Readers -----------------------------------------------------------------------------

## The sub-dictionary `key` of `d`, created (in place) when missing or not a dict.
static func _sub(d: Dictionary, key: String) -> Dictionary:
	var v = d.get(key)
	if v is Dictionary:
		return v
	var n := {}
	d[key] = n
	return n


static func _is_num(v) -> bool:
	return (v is float or v is int) and is_finite(float(v))


static func _num(d: Dictionary, key: String, def: float, lo: float, hi: float) -> float:
	var v = d.get(key)
	if not _is_num(v):
		return clampf(def, lo, hi)
	return clampf(float(v), lo, hi)


static func _int(d: Dictionary, key: String, def: int, lo: int, hi: int) -> int:
	var v = d.get(key)
	if not _is_num(v):
		return clampi(def, lo, hi)
	return clampi(int(round(float(v))), lo, hi)


static func _vec(d: Dictionary, key: String, n: int, def: Array, lo: float, hi: float) -> Array:
	var src = d.get(key)
	var out: Array = []
	for i in n:
		var v = null
		if src is Array and i < src.size():
			v = src[i]
		elif src is PackedFloat64Array and i < src.size():
			v = src[i]
		out.append(clampf(float(v), lo, hi) if _is_num(v) else clampf(float(def[i]), lo, hi))
	return out
