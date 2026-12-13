class_name RealCamSky
extends RefCounted

## The sun / moon of a real camera's frames (F-052 slice 5, plans/REAL_CAMERA_MATCH_PLAN.md
## "Slice 5"). PURE: images, numbers and the project's one sun and moon models in,
## numbers out; no Node, autoload, process or world clock, so it loads under --script.
## The impure half (scan, frame cache, workers) is the workspace's.
##
## WHAT IT DOES
##   detect_sun    the brightest saturated round blob of a frame -> {ok, u, v, area, sat_frac}
##   detect_moon   the brightest compact blob (the sun is below -6 degrees)
##   body_dir      the body's unit WORLD direction at a unix time (SolarPosition /
##                 LunarPosition, never a second model) as a Vector3; body_dir64 is the
##                 same in float64, which the solver uses (a float32 direction is only
##                 good to ~1e-7 rad, and the clock-offset derivative is 7e-4 px per 0.01 s)
##   project_track where a body would be in the picture at a list of times
##   predict_in_frame  the indices of those times where it is inside the picture (+ margin)
##
## FRAMES. World +X east, +Y up, -Z north: the direction is
## (cos el sin az, sin el, -cos el cos az), exactly SolarPosition.direction_from_horizon.
## A frame's unix time is RealCamTime.frame_unix (it already carries the record's
## clock_offset_s); the solver's parameter 12 is a DELTA on top of that.
##
## PIXELS. Origin top-left, integer coordinates are pixel centres (OpenCV), as everywhere
## in core/realcam. A blob centroid of a W x H image lies in [0, W-1] x [0, H-1].
##
## CRESCENT BIAS (the moon). A crescent or gibbous moon is lit on one limb only, so the
## centroid of its bright blob is displaced from the DISC centre by up to about a quarter
## of the disc's diameter (0.25 D, towards the lit limb; zero at full moon). The detector
## does not try to undo it. The caller must give a moon item a LOWER weight than a sun
## item (the workspace uses MOON_WEIGHT) and a loose enough tolerance; the residual in
## RealCamResiduals is the same for both.

const SUN := "sun"
const MOON := "moon"
const KINDS := [SUN, MOON]

## Luma above which a pixel is "saturated" (0..1).
const SAT_LUMA := 0.98
## A blob must be at least this big (full-resolution pixels) ...
const MIN_AREA_PX := 6
const MIN_AREA_PX_MOON := 12
## ... and at most this share of the picture (a blown sky is not a sun).
const MAX_AREA_FRAC := 0.02
const MIN_ROUNDNESS := 0.6
const MIN_ROUNDNESS_MOON := 0.5
## A disc fills pi/4 = 0.785 of its bounding box. Above this a BIG blob is a rectangle (a
## white wall, a window), not a sun.
const MAX_FILL_BIG := 0.95
const BIG_AREA_PX := 40
## The moon is found at this share of the frame's brightest quarter-scale value.
const MOON_REL := 0.6
const MOON_MIN_LUMA := 0.12
const MOON_MAX_LUMA := 0.9
## A blob this close to the picture's border (px) counts as clipped.
const EDGE_PX := 1
## Where the sun stops being worth looking for in a frame, and where the moon starts.
const SUN_MIN_ELEV_DEG := -1.0
const MOON_SUN_MAX_ELEV_DEG := -6.0
## Scan margin: the predicted body is looked for this far outside the picture (degrees),
## because the record's pose is only as good as the user's nudge.
const DEFAULT_MARGIN_DEG := 20.0
## Weight of a moon item against a sun item (crescent bias, see above).
const MOON_WEIGHT := 0.5
const JD_UNIX_EPOCH := 2440587.5


# ---------------------------------------------------------------------------
# Where the sun and the moon are
# ---------------------------------------------------------------------------

static func jd_of_unix(unix: float) -> float:
	return unix / 86400.0 + JD_UNIX_EPOCH


## {az: deg (0 = north, 90 = east), el: deg (apparent, refracted for the sun)} of `kind`.
static func body_azel(kind: String, lat: float, lon: float, unix: float) -> Dictionary:
	var jd := jd_of_unix(unix)
	var pos: Dictionary = LunarPosition.get_position(lat, lon, jd) if kind == MOON \
		else SolarPosition.get_position(lat, lon, jd)
	return {"az": float(pos.get("azimuth_deg", 0.0)), "el": float(pos.get("elevation_deg", 0.0))}


## The body's unit direction in the world frame (float32, what the rest of the project
## draws with). SolarPosition.direction_from_horizon, for the moon too.
static func body_dir(kind: String, lat: float, lon: float, unix: float) -> Vector3:
	var a := body_azel(kind, lat, lon, unix)
	return SolarPosition.direction_from_horizon(float(a["az"]), float(a["el"]))


## The same direction in float64: [x, y, z]. direction_from_horizon's own formula
## without the Vector3 rounding; the selftest pins it against body_dir.
static func body_dir64(kind: String, lat: float, lon: float, unix: float) -> PackedFloat64Array:
	var a := body_azel(kind, lat, lon, unix)
	var az := deg_to_rad(float(a["az"]))
	var el := deg_to_rad(float(a["el"]))
	var ce := cos(el)
	return PackedFloat64Array([ce * sin(az), sin(el), -ce * cos(az)])


## The elevation in degrees of a bodies' unit direction (test helper).
static func elevation_of(dir: PackedFloat64Array) -> float:
	return rad_to_deg(asin(clampf(dir[1], -1.0, 1.0)))


# ---------------------------------------------------------------------------
# Prediction
# ---------------------------------------------------------------------------

## Where the body would appear at each time of `unix_list` through the record's CURRENT
## pose and lens: [{i, u, v, ok, in_image, el}] (ok = the lens projects it; in_image = ok and
## inside the picture grown by opts.margin_deg). opts {kind, lat, lon, margin_deg 20,
## min_elev_deg}. A body below min_elev_deg (sun -1, moon -1 by default) is ok = false.
static func project_track(rec: Dictionary, unix_list, opts: Dictionary) -> Array:
	var r := RealCameraRecord.from_dict(rec)
	var lens := RealCameraRecord.lens_of(r)
	var pose: Dictionary = r["pose"]
	var cam_to_world := RealCamPose.basis_of(float(pose["heading_deg"]), float(pose["pitch_deg"]), float(pose["roll_deg"]))
	var to_cam := cam_to_world.transposed()
	var kind := str(opts.get("kind", SUN))
	var lat := float(opts.get("lat", 0.0))
	var lon := float(opts.get("lon", 0.0))
	var margin_px := lens.f * deg_to_rad(float(opts.get("margin_deg", DEFAULT_MARGIN_DEG)))
	var min_el := float(opts.get("min_elev_deg", SUN_MIN_ELEV_DEG))
	var out: Array = []
	for i in unix_list.size():
		var t := float(unix_list[i])
		var entry := {"i": i, "u": NAN, "v": NAN, "ok": false, "in_image": false, "el": NAN}
		if not is_finite(t):
			out.append(entry)
			continue
		var az_el := body_azel(kind, lat, lon, t)
		entry["el"] = float(az_el["el"])
		if float(az_el["el"]) < min_el:
			out.append(entry)
			continue
		var d := SolarPosition.direction_from_horizon(float(az_el["az"]), float(az_el["el"]))
		var p := to_cam * d
		if p.z >= 0.0:
			out.append(entry)  # at or behind the camera plane
			continue
		var q := lens.project_cam(p.x, p.y, p.z)
		if q[2] < 0.5:
			out.append(entry)
			continue
		entry["u"] = q[0]
		entry["v"] = q[1]
		entry["ok"] = true
		entry["in_image"] = q[0] >= -0.5 - margin_px and q[0] <= float(lens.w) - 0.5 + margin_px \
			and q[1] >= -0.5 - margin_px and q[1] <= float(lens.h) - 0.5 + margin_px
		out.append(entry)
	return out


## The indices (into `unix_list`) at which the body projects inside the picture, grown by
## opts.margin_deg (default 20 degrees; 0 = exactly the picture). Empty = the body never
## enters this camera's view (the workspace says so and hides the scan).
static func predict_in_frame(rec: Dictionary, unix_list, opts: Dictionary = {}) -> PackedInt32Array:
	var out := PackedInt32Array()
	for e in project_track(rec, unix_list, opts):
		if bool((e as Dictionary)["in_image"]):
			out.append(int((e as Dictionary)["i"]))
	return out


## Up to `max_n` of `indices`, evenly spread (the first and last kept), in order.
static func sample_evenly(indices: PackedInt32Array, max_n: int) -> PackedInt32Array:
	if max_n <= 0 or indices.is_empty():
		return PackedInt32Array()
	if indices.size() <= max_n:
		return indices.duplicate()
	var out := PackedInt32Array()
	if max_n == 1:
		out.append(indices[indices.size() / 2])
		return out
	var last := -1
	for k in max_n:
		var j := int(round(float(k) * float(indices.size() - 1) / float(max_n - 1)))
		if j != last:
			out.append(indices[j])
			last = j
	return out


# ---------------------------------------------------------------------------
# Detection
# ---------------------------------------------------------------------------

## The brightest saturated round blob. opts {sat_luma 0.98, min_area 6, max_area_frac 0.02,
## min_roundness 0.6, edge_px 1}. {ok, u, v, area, sat_frac, roundness, why}. `why` is ""
## when ok, else "none" (no blob), "clipped" (the best candidate touches the frame edge),
## "shape" (every candidate failed the area / roundness test) or "empty" (no picture).
## sat_frac = the share of ALL pixels above the threshold (a blown sky reads high).
## The (u, v) is the centroid of the blob's saturated pixels refined at FULL scale: a
## symmetric clipped disc has no bias, and a sun cut by the frame edge is refused instead.
static func detect_sun(img: Image, opts: Dictionary = {}) -> Dictionary:
	var lum := _luma(img)
	if lum.is_empty():
		return _fail("empty")
	var thr := int(ceil(float(opts.get("sat_luma", SAT_LUMA)) * 255.0 - 1.0e-6))
	var found := _find_blobs(lum, thr, opts, MIN_AREA_PX, MIN_ROUNDNESS)
	return _pick(found, false)


## The brightest compact blob (for night frames, when the sun is below -6 degrees).
## The threshold follows the frame: MOON_REL of its brightest quarter-scale value,
## clamped to [MOON_MIN_LUMA, MOON_MAX_LUMA]. opts as detect_sun, plus min_luma. Brightest
## = largest summed luma. CRESCENT BIAS: see the file header (up to 0.25 of the diameter).
static func detect_moon(img: Image, opts: Dictionary = {}) -> Dictionary:
	var lum := _luma(img)
	if lum.is_empty():
		return _fail("empty")
	var w := int(lum["w"])
	var h := int(lum["h"])
	var small := Image.create_from_data(w, h, false, Image.FORMAT_L8, lum["d"] as PackedByteArray)
	small.resize(maxi(w / 4, 1), maxi(h / 4, 1), Image.INTERPOLATE_BILINEAR)
	var peak := 0
	for b in small.get_data():
		if b > peak:
			peak = b
	var lo := float(opts.get("min_luma", MOON_MIN_LUMA))
	var thr_f := clampf(float(peak) / 255.0 * MOON_REL, lo, MOON_MAX_LUMA)
	var thr := int(ceil(thr_f * 255.0))
	var found := _find_blobs(lum, thr, opts, MIN_AREA_PX_MOON, MIN_ROUNDNESS_MOON)
	return _pick(found, true)


static func _fail(why: String) -> Dictionary:
	return {"ok": false, "u": NAN, "v": NAN, "area": 0, "sat_frac": 0.0, "roundness": 0.0, "why": why}


## {w, h, d: PackedByteArray L8} of any picture, via Godot's own conversion (a copy; the
## caller's image is not touched, so a worker may read it while the UI draws it).
static func _luma(img: Image) -> Dictionary:
	if img == null or img.is_empty():
		return {}
	var im := img.duplicate() as Image
	if im.is_compressed():
		if im.decompress() != OK:
			return {}
	im.convert(Image.FORMAT_L8)
	return {"w": im.get_width(), "h": im.get_height(), "d": im.get_data()}


## Candidate blobs at threshold `thr` (0..255): connected components (8-way) of a quarter-scale
## mask (a cell is hot when any of its 4 x 4 pixels is), each then measured at FULL scale in
## a window around it. [{area, u, v, roundness, fill, clipped, ok}] plus the saturated share.
static func _find_blobs(lum: Dictionary, thr: int, opts: Dictionary, min_area_def: int, min_round_def: float) -> Dictionary:
	var w := int(lum["w"])
	var h := int(lum["h"])
	var d: PackedByteArray = lum["d"]
	var qw := (w + 3) >> 2
	var qh := (h + 3) >> 2
	var q := PackedByteArray()
	q.resize(qw * qh)
	q.fill(0)
	var hot := 0
	var i := 0
	for y in h:
		var qrow := (y >> 2) * qw
		for x in w:
			if d[i] >= thr:
				q[qrow + (x >> 2)] = 1
				hot += 1
			i += 1
	var out := {"blobs": [], "sat_frac": float(hot) / float(maxi(w * h, 1))}
	if hot == 0:
		return out
	var min_area := int(opts.get("min_area", min_area_def))
	var max_area := int(float(opts.get("max_area_frac", MAX_AREA_FRAC)) * float(w * h))
	var min_round := float(opts.get("min_roundness", min_round_def))
	var edge := int(opts.get("edge_px", EDGE_PX))
	var label := PackedByteArray()
	label.resize(qw * qh)
	label.fill(0)
	var stack := PackedInt32Array()
	var blobs: Array = []
	for cell in qw * qh:
		if q[cell] == 0 or label[cell] != 0:
			continue
		# Flood the component; keep its quarter-scale box.
		var qx0 := qw
		var qy0 := qh
		var qx1 := -1
		var qy1 := -1
		stack.clear()
		stack.append(cell)
		label[cell] = 1
		while not stack.is_empty():
			var c := stack[stack.size() - 1]
			stack.resize(stack.size() - 1)
			var cx := c % qw
			var cy := c / qw
			qx0 = mini(qx0, cx)
			qx1 = maxi(qx1, cx)
			qy0 = mini(qy0, cy)
			qy1 = maxi(qy1, cy)
			for dy in range(-1, 2):
				var ny := cy + dy
				if ny < 0 or ny >= qh:
					continue
				for dx in range(-1, 2):
					var nx := cx + dx
					if nx < 0 or nx >= qw:
						continue
					var n := ny * qw + nx
					if q[n] != 0 and label[n] == 0:
						label[n] = 1
						stack.append(n)
		# Full-scale measure: the hot pixels of the window (the component's box + 1 cell,
		# so a blob's own saturated halo is whole, but a far-off one is not pulled in).
		var x0 := maxi((qx0 - 1) * 4, 0)
		var y0 := maxi((qy0 - 1) * 4, 0)
		var x1 := mini((qx1 + 2) * 4 - 1, w - 1)
		var y1 := mini((qy1 + 2) * 4 - 1, h - 1)
		var n_px := 0
		var sx := 0.0
		var sy := 0.0
		var sxx := 0.0
		var syy := 0.0
		var sxy := 0.0
		var bx0 := w
		var by0 := h
		var bx1 := -1
		var by1 := -1
		var luma_sum := 0.0
		for yy in range(y0, y1 + 1):
			var row := yy * w
			for xx in range(x0, x1 + 1):
				var v := d[row + xx]
				if v < thr:
					continue
				n_px += 1
				luma_sum += float(v)
				var fx := float(xx)
				var fy := float(yy)
				sx += fx
				sy += fy
				sxx += fx * fx
				syy += fy * fy
				sxy += fx * fy
				bx0 = mini(bx0, xx)
				bx1 = maxi(bx1, xx)
				by0 = mini(by0, yy)
				by1 = maxi(by1, yy)
		if n_px == 0:
			continue
		var fn := float(n_px)
		var mx := sx / fn
		var my := sy / fn
		# Covariance of the pixel centres, each pixel adding its own 1/12 of extent.
		var cxx := sxx / fn - mx * mx + 1.0 / 12.0
		var cyy := syy / fn - my * my + 1.0 / 12.0
		var cxy := sxy / fn - mx * my
		var tr := cxx + cyy
		var det := cxx * cyy - cxy * cxy
		var disc := sqrt(maxf(tr * tr * 0.25 - det, 0.0))
		var l1 := tr * 0.5 + disc
		var l2 := maxf(tr * 0.5 - disc, 0.0)
		var roundness := sqrt(l2 / l1) if l1 > 0.0 else 0.0
		var bw := bx1 - bx0 + 1
		var bh := by1 - by0 + 1
		var fill := fn / float(bw * bh)
		var clipped := bx0 <= edge or by0 <= edge or bx1 >= w - 1 - edge or by1 >= h - 1 - edge
		var shape_ok := n_px >= min_area and n_px <= max_area and roundness > min_round \
			and not (n_px >= BIG_AREA_PX and fill > MAX_FILL_BIG)
		blobs.append({"area": n_px, "u": mx, "v": my, "roundness": roundness, "fill": fill,
			"clipped": clipped, "shape_ok": shape_ok, "luma_sum": luma_sum})
	out["blobs"] = blobs
	return out


## The best blob: shape-valid and unclipped; the sun = largest, the moon = largest summed luma.
static func _pick(found: Dictionary, by_luma: bool) -> Dictionary:
	var best := {}
	var best_score := -1.0
	var clipped_seen := false
	var shape_seen := false
	for b in found["blobs"]:
		var bd: Dictionary = b
		if not bool(bd["shape_ok"]):
			continue
		shape_seen = true
		if bool(bd["clipped"]):
			clipped_seen = true
			continue
		var score := float(bd["luma_sum"]) if by_luma else float(bd["area"])
		if score > best_score:
			best_score = score
			best = bd
	if best.is_empty():
		var why := "clipped" if clipped_seen else ("shape" if (shape_seen or not (found["blobs"] as Array).is_empty()) else "none")
		var f := _fail(why)
		f["sat_frac"] = float(found["sat_frac"])
		return f
	return {"ok": true, "u": float(best["u"]), "v": float(best["v"]), "area": int(best["area"]),
		"sat_frac": float(found["sat_frac"]), "roundness": float(best["roundness"]), "why": ""}
