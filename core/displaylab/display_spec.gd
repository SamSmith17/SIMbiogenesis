class_name DisplaySpec
extends RefCounted

## F-032 Display Lab: the `display_spec` record (one screen or projector),
## its defaults, resolve, cache key and the few derived numbers every other
## Display Lab file reads. Pure and autoload-free (runs under --script).
## plans/DISPLAY_LAB_PLAN.md "Conventions" and "Data and save format".
##
## Conventions pinned by displaylab_selftest:
##   throw ratio TR = D / W; aspect a = res_w / res_h;
##   slopes (projector frame, forward -Z, up +Y): sx = 1 / (2 TR), sy = sx / a;
##   lens offset_v = (image centre above the axis) / (half image height).
## Every number a row carries is an ESTIMATE until the player replaces it from
## a spec sheet (`source` / `verify`).

const VERSION := 1
const KINDS := ["panel", "projector"]
const MOUNTS := ["stand", "wall", "ceiling", "floor"]
const MIN_TR := 0.05
const DEFAULT_FLOOR := 0.4
const INCH_M := 0.0254


static func default_panel() -> Dictionary:
	return {
		"v": VERSION, "kind": "panel", "name": "55\" 4K LED TV", "preset_id": "panel_55_4k",
		"source": "estimate", "verify": true,
		"res": [3840, 2160], "aspect": [16, 9],
		"panel": {"diag_in": 55.0, "nits": 350.0},
		"sheet_w": 80.0, "standby_w": 0.5, "brightness": 1.0, "floor": DEFAULT_FLOOR,
		"mount": "stand",
		"feed": {"kind": "pattern", "id": "bars", "opts": {}},
	}


## The generic ultra-short-throw laser: TR 0.25, the image centre 1.5 half
## heights above the lens, 2500 lm, 250 W, 1080p.
static func default_projector() -> Dictionary:
	return {
		"v": VERSION, "kind": "projector", "name": "Generic UST laser", "preset_id": "proj_ust_laser",
		"source": "estimate", "verify": true,
		"res": [1920, 1080], "aspect": [16, 9],
		"projector": {"throw_ratio": 0.25, "offset_v": 1.5, "offset_h": 0.0, "lumens": 2500.0},
		"sheet_w": 250.0, "standby_w": 2.0, "brightness": 1.0, "floor": DEFAULT_FLOOR,
		"mount": "stand",
		"feed": {"kind": "pattern", "id": "grid", "opts": {}},
	}


## A complete, clamped copy of `spec`: defaults for its kind laid under it
## (nested sections merged key by key), TR > 0.05, brightness and floor 0..1,
## sizes positive. Idempotent.
static func resolve(spec: Dictionary) -> Dictionary:
	var kind := str(spec.get("kind", "panel"))
	if not KINDS.has(kind):
		kind = "panel"
	var d: Dictionary = default_projector() if kind == "projector" else default_panel()
	for k in spec:
		var v: Variant = spec[k]
		if v is Dictionary and d.get(k) is Dictionary:
			var m: Dictionary = d[k]
			for kk in (v as Dictionary):
				m[kk] = (v as Dictionary)[kk]
		elif v is Array:
			d[k] = (v as Array).duplicate(true)
		elif v is Dictionary:
			d[k] = (v as Dictionary).duplicate(true)
		else:
			d[k] = v
	d["kind"] = kind
	# A live feed named without an id has none (the default's "bars" is the
	# test picture's id, not a camera name or a clip path).
	var fdict: Dictionary = d["feed"] if d.get("feed") is Dictionary else {}
	if str(fdict.get("kind", "pattern")) != "pattern" and not (spec.get("feed") is Dictionary and (spec["feed"] as Dictionary).has("id")):
		fdict["id"] = ""
	d["feed"] = fdict
	var res: Array = d["res"] if d.get("res") is Array and (d["res"] as Array).size() >= 2 else [1920, 1080]
	d["res"] = [maxi(int(res[0]), 1), maxi(int(res[1]), 1)]
	if not (spec.get("aspect") is Array and (spec["aspect"] as Array).size() >= 2) and spec.get("res") is Array:
		var g := _gcd(int(d["res"][0]), int(d["res"][1]))
		d["aspect"] = [int(d["res"][0]) / g, int(d["res"][1]) / g]
	var asp: Array = d["aspect"] if d.get("aspect") is Array and (d["aspect"] as Array).size() >= 2 else [16, 9]
	d["aspect"] = [_clean_num(maxf(float(asp[0]), 0.01)), _clean_num(maxf(float(asp[1]), 0.01))]
	d["brightness"] = clampf(float(d.get("brightness", 1.0)), 0.0, 1.0)
	d["floor"] = clampf(float(d.get("floor", DEFAULT_FLOOR)), 0.0, 1.0)
	d["sheet_w"] = maxf(float(d.get("sheet_w", 0.0)), 0.0)
	d["standby_w"] = maxf(float(d.get("standby_w", 0.0)), 0.0)
	if kind == "projector":
		var pj: Dictionary = d["projector"]
		pj["throw_ratio"] = maxf(float(pj.get("throw_ratio", 0.25)), MIN_TR)
		pj["offset_v"] = float(pj.get("offset_v", 0.0))
		pj["offset_h"] = float(pj.get("offset_h", 0.0))
		pj["lumens"] = maxf(float(pj.get("lumens", 0.0)), 0.0)
		d.erase("panel")
	else:
		var pn: Dictionary = d["panel"]
		pn["diag_in"] = maxf(float(pn.get("diag_in", 55.0)), 1.0)
		pn["nits"] = maxf(float(pn.get("nits", 0.0)), 0.0)
		d.erase("projector")
	if not MOUNTS.has(str(d.get("mount", "stand"))):
		d["mount"] = "stand"
	return d


static func _gcd(a: int, b: int) -> int:
	while b != 0:
		var t := b
		b = a % b
		a = t
	return maxi(absi(a), 1)


static func _clean_num(f: float) -> Variant:
	return int(f) if f == floorf(f) and absf(f) < 1e9 else f


## Stable key of the RESOLVED spec: floats rounded to 6 places, integral ones
## written as ints (JSON hands every number back as a float), keys sorted.
static func key_of(spec: Dictionary) -> String:
	return JSON.stringify(_norm(resolve(spec)), "", true)


static func _norm(v: Variant) -> Variant:
	if v is float:
		var f: float = snappedf(v, 1e-6)
		return int(f) if f == floorf(f) and absf(f) < 1e15 else f
	if v is Dictionary:
		var o := {}
		for k in (v as Dictionary):
			o[k] = _norm((v as Dictionary)[k])
		return o
	if v is Array:
		var a: Array = []
		for e in (v as Array):
			a.append(_norm(e))
		return a
	return v


## Pixel aspect a = res_w / res_h (also the projector's image aspect).
static func aspect(spec: Dictionary) -> float:
	var res: Array = spec.get("res", [1920, 1080])
	if res.size() < 2:
		return 16.0 / 9.0
	return maxf(float(res[0]), 1.0) / maxf(float(res[1]), 1.0)


## (sx, sy): the half-width and half-height of the image at 1 m, in the
## projector frame. A panel has no lens: it answers with the default's TR.
static func slopes(spec: Dictionary) -> Vector2:
	var pj: Variant = spec.get("projector")
	var tr := 0.25
	if pj is Dictionary:
		tr = float((pj as Dictionary).get("throw_ratio", 0.25))
	tr = maxf(tr, MIN_TR)
	var sx := 0.5 / tr
	return Vector2(sx, sx / aspect(spec))


## Physical panel size in metres (width, height) from its diagonal and aspect.
static func panel_size_m(spec: Dictionary) -> Vector2:
	var pn: Variant = spec.get("panel")
	var diag := 55.0
	if pn is Dictionary:
		diag = float((pn as Dictionary).get("diag_in", 55.0))
	var asp: Array = spec.get("aspect", [16, 9])
	var aw := float(asp[0]) if asp.size() >= 2 else 16.0
	var ah := float(asp[1]) if asp.size() >= 2 else 9.0
	return WindowWallLayout.monitor_size_m(diag, aw, ah)


## Wall power at brightness b (0..1): sheet_w x (floor + (1 - floor) b);
## switched off = standby_w. An ESTIMATE, labelled so in the UI.
static func watts_at(spec: Dictionary, b: float, on: bool = true) -> float:
	if not on:
		return maxf(float(spec.get("standby_w", 0.0)), 0.0)
	var fl := clampf(float(spec.get("floor", DEFAULT_FLOOR)), 0.0, 1.0)
	return maxf(float(spec.get("sheet_w", 0.0)), 0.0) * (fl + (1.0 - fl) * clampf(b, 0.0, 1.0))


## Projector light output at brightness b: lumens x b.
static func lumens_at(spec: Dictionary, b: float) -> float:
	var pj: Variant = spec.get("projector")
	var lm := 0.0
	if pj is Dictionary:
		lm = float((pj as Dictionary).get("lumens", 0.0))
	return maxf(lm, 0.0) * clampf(b, 0.0, 1.0)


## A panel's luminous flux: pi x luminance x area (Lambertian), x b.
static func panel_lumens(spec: Dictionary, b: float) -> float:
	var pn: Variant = spec.get("panel")
	var nits := 0.0
	if pn is Dictionary:
		nits = float((pn as Dictionary).get("nits", 0.0))
	var s := panel_size_m(spec)
	return PI * maxf(nits, 0.0) * clampf(b, 0.0, 1.0) * s.x * s.y


## Plain JSON types only: non-finite floats become null, vectors arrays.
static func to_json_safe(v: Variant) -> Variant:
	if v is float:
		return null if is_inf(v) or is_nan(v) else v
	if v is Vector2:
		return [to_json_safe(v.x), to_json_safe(v.y)]
	if v is Vector3:
		return [to_json_safe(v.x), to_json_safe(v.y), to_json_safe(v.z)]
	if v is PackedFloat64Array or v is PackedFloat32Array or v is PackedInt32Array:
		var out: Array = []
		for e in v:
			out.append(to_json_safe(e))
		return out
	if v is Dictionary:
		var o := {}
		for k in (v as Dictionary):
			o[str(k)] = to_json_safe((v as Dictionary)[k])
		return o
	if v is Array:
		var a: Array = []
		for e in (v as Array):
			a.append(to_json_safe(e))
		return a
	return v
