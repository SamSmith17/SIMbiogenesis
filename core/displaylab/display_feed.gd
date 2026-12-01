class_name DisplayFeed
extends RefCounted

## F-032 Display Lab Phase 3: what a screen or projector SHOWS. A feed is
## {kind, id, opts} on `display_spec.feed`; this file holds the pure rules
## (parse, share key, the demand-rate table, the equirect test grid). The bus
## that runs the sources is gameplay/display_feed_bus.gd. Pure and
## autoload-free: it runs under --script.
##
##   pattern   the built-in test picture (id = bars | grid | logo)
##   webcam    a camera feed (id "" = the OBS virtual camera, else the first;
##             a name picks that camera)
##   clip      a Theora video (.ogv), id = res:// or user:// path
##   simcam    a camera looking at the world; opts.xf = 12 floats (a fixed
##             view) or absent = "this prop's front" (2 m ahead of the screen)
##   globe     an equirect of the Earth, id = grid | pvout | ghi
##   status    a small board: battery, PV, load, clock, open alarms
##   snapshot  one image of the graph view, id = a file stem under
##             user://displaylab_snapshots/
##
## DEMAND. A live source updates only while a powered display showing it is
## near the active camera and on screen (`rate_hz`): nothing watching = 0.

const KINDS := ["pattern", "webcam", "clip", "simcam", "globe", "status", "snapshot"]
const LABELS := {
	"pattern": "Test picture", "webcam": "Webcam / OBS camera", "clip": "Video clip",
	"simcam": "Sim camera", "globe": "Globe map", "status": "Status board",
	"snapshot": "Graph snapshot",
}
const GLOBE_LAYERS := ["grid", "pvout", "ghi"]
const GLOBE_LABELS := {"grid": "Latitude / longitude grid", "pvout": "Solar atlas (PV output)", "ghi": "Solar zones (GHI)"}

## Inside NEAR_M a simcam updates at its full rate, out to FAR_M at a slow one,
## beyond that not at all.
const NEAR_M := 8.0
const FAR_M := 25.0
const SIMCAM_NEAR_HZ := 10.0
const SIMCAM_FAR_HZ := 2.0
const STATUS_HZ := 1.0
## "Run at the source's own rate": a webcam / clip has no rate of its own to
## ask for, so a demand of NATIVE_HZ means "keep it running".
const NATIVE_HZ := 1000.0

const SNAPSHOT_DIR := "user://displaylab_snapshots"


## The kinds that need a viewport of their own on the bus.
static func has_viewport(kind: String) -> bool:
	return kind == "simcam" or kind == "status"


## The kinds whose picture moves (everything else draws once).
static func is_live(kind: String) -> bool:
	return kind == "webcam" or kind == "clip" or kind == "simcam" or kind == "status"


## A clean feed: a known kind (anything else is "pattern"), a string id, a
## JSON-safe opts dictionary. Idempotent.
static func parse(feed: Variant) -> Dictionary:
	var f: Dictionary = feed as Dictionary if feed is Dictionary else {}
	var kind := str(f.get("kind", "pattern"))
	if not KINDS.has(kind):
		kind = "pattern"
	var id := str(f.get("id", ""))
	if kind == "pattern" and id == "":
		id = "bars"
	if kind == "globe" and not GLOBE_LAYERS.has(id):
		id = "grid"
	if kind == "status" or kind == "simcam":
		id = ""
	var opts: Dictionary = {}
	if f.get("opts") is Dictionary:
		opts = (f["opts"] as Dictionary).duplicate(true)
	if kind == "simcam" and opts.has("xf") and xf_from_array(opts["xf"]) == null:
		opts.erase("xf")
	return {"kind": kind, "id": id, "opts": opts}


## The key two displays share when they show the same thing: one source on the
## bus per key. A simcam with no fixed view is "this prop's front", which
## differs per display: the runtime fills `opts.xf` in (see `with_front`) before
## it asks, so two such displays get different keys and two displays that name
## the same `xf` get one.
static func key_of(feed: Variant) -> String:
	var f := parse(feed)
	return "%s|%s|%s" % [f["kind"], f["id"], JSON.stringify(_norm(f["opts"]), "", true)]


static func _norm(v: Variant) -> Variant:
	if v is float:
		var x: float = snappedf(v, 1e-3)
		return int(x) if x == floorf(x) and absf(x) < 1e12 else x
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


static func label(feed: Variant) -> String:
	var f := parse(feed)
	var kind := str(f["kind"])
	var base := str(LABELS.get(kind, kind))
	match kind:
		"pattern":
			return "%s: %s" % [base, str(f["id"])]
		"clip":
			var p := str(f["id"])
			return "%s: %s" % [base, p.get_file() if p != "" else "none chosen"]
		"globe":
			return "%s: %s" % [base, str(GLOBE_LABELS.get(str(f["id"]), f["id"]))]
		"simcam":
			return "%s (%s)" % [base, "fixed view" if (f["opts"] as Dictionary).has("xf") else "in front of the display"]
		"webcam":
			return "%s%s" % [base, ": " + str(f["id"]) if str(f["id"]) != "" else ""]
	return base


## How often a source should update for ONE consumer, in Hz (0 = not at all,
## NATIVE_HZ = keep it running). Everything is 0 unless the display is
## powered, switched on and on screen, and within FAR_M of the camera.
static func rate_hz(kind: String, powered: bool, on: bool, dist_m: float, on_screen: bool) -> float:
	if not (powered and on and on_screen):
		return 0.0
	if not is_live(kind):
		return 0.0
	if dist_m > FAR_M:
		return 0.0
	match kind:
		"simcam":
			return SIMCAM_NEAR_HZ if dist_m <= NEAR_M else SIMCAM_FAR_HZ
		"status":
			return STATUS_HZ
		"webcam", "clip":
			return NATIVE_HZ
	return 0.0


# ---------------------------------------------------------------------------
# A simcam's view, JSON-safe
# ---------------------------------------------------------------------------

## A transform as 12 floats: the basis columns x, y, z, then the origin
## (rounded to a millimetre: a feed key must not wobble).
static func xf_to_array(xf: Transform3D) -> Array:
	var b := xf.basis
	var out: Array = []
	for v in [b.x, b.y, b.z, xf.origin]:
		for c in 3:
			out.append(snappedf(v[c], 0.001))
	return out


## The transform of 12 floats, or null when it is not one.
static func xf_from_array(a: Variant) -> Variant:
	if not (a is Array) or (a as Array).size() != 12:
		return null
	var v: Array = []
	for e in (a as Array):
		if not (e is float or e is int):
			return null
		v.append(float(e))
	var b := Basis(Vector3(v[0], v[1], v[2]), Vector3(v[3], v[4], v[5]), Vector3(v[6], v[7], v[8]))
	return Transform3D(b.orthonormalized(), Vector3(v[9], v[10], v[11]))


## "This prop's front": `dist_m` ahead of a screen (its +Z) at its middle,
## looking away from it, level.
static func front_xf(screen_xf: Transform3D, dist_m: float = 2.0) -> Transform3D:
	var fwd := screen_xf.basis.z.normalized()
	var flat := Vector3(fwd.x, 0.0, fwd.z)
	if flat.length() > 0.001:
		fwd = flat.normalized()
	var origin := screen_xf.origin + fwd * dist_m
	return Transform3D(Basis.looking_at(fwd, Vector3.UP), origin)


## The feed with a simcam's missing view filled in from the screen's pose.
static func with_front(feed: Variant, screen_xf: Transform3D) -> Dictionary:
	var f := parse(feed)
	if str(f["kind"]) == "simcam" and not (f["opts"] as Dictionary).has("xf"):
		(f["opts"] as Dictionary)["xf"] = xf_to_array(front_xf(screen_xf))
	return f


# ---------------------------------------------------------------------------
# The equirect test grid
# ---------------------------------------------------------------------------

const GRID_BG := Color(0.05, 0.08, 0.13)
const GRID_LINE := Color(0.42, 0.52, 0.68)
const GRID_EQUATOR := Color(1.0, 0.75, 0.15)
const GRID_LON0 := Color(0.2, 0.9, 0.3)
const GRID_LON90 := Color(0.95, 0.25, 0.85)
const GRID_STEP_DEG := 30


## Where a longitude / latitude lands in an equirect image, as uv. The
## convention of scenes/ui/globe/globe_eq.gdshaderinc (globe_eq_uv): lon 0 at
## u 0.5, +lon (east) to the right, row 0 = 90 N. The selftest parses the
## shader's formula and pins this against it.
static func uv_of_lonlat(lon_deg: float, lat_deg: float) -> Vector2:
	return Vector2(lon_deg / 360.0 + 0.5, 0.5 - lat_deg / 180.0)


## A latitude / longitude test image: a line every 30 degrees, the equator
## amber, the 0 meridian green, the 90 E meridian magenta (a swapped
## hemisphere or a mirrored map is obvious at a glance). Equator beats
## meridians where they cross.
static func equirect_grid(w: int, h: int) -> Image:
	w = maxi(w, 8)
	h = maxi(h, 4)
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(GRID_BG)
	var hw := maxf(0.75, float(w) / 1024.0)
	# Columns: which line (if any) is within half a line of x, and its colour.
	var col_c: Array = []
	for x in w:
		var px := float(x) + 0.5
		var c: Variant = null
		for lon in range(-180, 181, GRID_STEP_DEG):
			var xl := (float(lon) + 180.0) / 360.0 * float(w)
			if absf(px - xl) <= hw:
				c = GRID_LON0 if lon == 0 else (GRID_LON90 if lon == 90 else GRID_LINE)
				break
		col_c.append(c)
	for y in h:
		var py := float(y) + 0.5
		var row_c: Variant = null
		for lat in range(-90, 91, GRID_STEP_DEG):
			var yl := (90.0 - float(lat)) / 180.0 * float(h)
			if absf(py - yl) <= hw:
				row_c = GRID_EQUATOR if lat == 0 else GRID_LINE
				break
		for x in w:
			var c: Variant = row_c
			if c == null:
				c = col_c[x]
			if c != null:
				img.set_pixel(x, y, c as Color)
	return img


## A dark card with a cross: "nothing to show" (no camera, no file).
static func no_signal_image(w: int = 160, h: int = 90) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color(0.03, 0.03, 0.04))
	var c := Color(0.22, 0.22, 0.26)
	for i in range(0, h):
		var x := int(float(i) / float(h) * float(w))
		for t in 2:
			if x + t < w:
				img.set_pixel(x + t, i, c)
			if w - 1 - x - t >= 0:
				img.set_pixel(w - 1 - x - t, i, c)
	return img


## A raw data layer (R = value / max, G = 255 where there is data: the Solar
## Atlas and GHI overlays) painted as a colour map: dark blue where there is
## no data, then a dark-to-bright ramp. Returns a new RGB8 image.
static func colorize_layer(src: Image) -> Image:
	var w := src.get_width()
	var h := src.get_height()
	var out := Image.create(w, h, false, Image.FORMAT_RGB8)
	for y in h:
		for x in w:
			var p := src.get_pixel(x, y)
			if p.g < 0.5:
				out.set_pixel(x, y, Color(0.04, 0.07, 0.16))
				continue
			var t := clampf(p.r, 0.0, 1.0)
			out.set_pixel(x, y, Color(0.10 + 0.9 * t, 0.12 + 0.8 * t * t, 0.30 * (1.0 - t) + 0.05))
	return out
