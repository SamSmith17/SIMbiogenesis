class_name DisplayRig
extends RefCounted

## F-032 Display Lab: a `display_rig`, a studio design of projectors round one
## sphere. Pure and autoload-free.
##
## Frame = GlobeMath's (+Y north, longitude 0 on +Z, 90 deg E on +X), with the
## sphere centre at (0, centre_y_m, 0). A projector's pose is where its LENS is:
## `azimuth_deg` (the longitude it sits over), `elevation_deg` (its latitude)
## and `distance_m` from the sphere CENTRE.
##   aim "auto"  turns the body so the image-centre ray passes through the
##               sphere centre (then yaw/pitch/roll trims).
##   aim "level" keeps the body level, forward = horizontal toward the centre;
##               the height is the player's (see level_mount_height).

const MAX_PROJECTORS := 4
const DEFAULT_CENTRE_Y := 1.2
## The map on the sphere (`globe`) and the edge blend (`blend`), Phase 4.
## The spin is degrees a second, positive = the map moves east (DisplayWarp).
const DEFAULT_SPIN_DEG_PER_S := 10.0
const MAX_SPIN_DEG_PER_S := 360.0
const DEFAULT_RAMP := 0.15
const DEFAULT_GRAZE_COS := 0.15


static func default_pose() -> Dictionary:
	return {"azimuth_deg": 0.0, "elevation_deg": 0.0, "distance_m": 1.5, "aim": "auto",
			"yaw_deg": 0.0, "pitch_deg": 0.0, "roll_deg": 0.0}


## One projector entry, poses over the defaults.
static func projector(spec: Dictionary, pose: Dictionary) -> Dictionary:
	var p := default_pose()
	for k in pose:
		p[k] = pose[k]
	return {"spec": spec, "pose": p}


## `count` projectors evenly round a ring at one elevation and distance.
static func ring(name: String, diameter_m: float, spec: Dictionary, count: int,
		elevation_deg: float, distance_m: float, aim: String = "auto") -> Dictionary:
	var ps: Array = []
	for i in count:
		ps.append(projector(spec, {"azimuth_deg": 360.0 * float(i) / float(count),
				"elevation_deg": elevation_deg, "distance_m": distance_m, "aim": aim}))
	return {"v": 1, "name": name, "sphere": {"diameter_m": diameter_m}, "projectors": ps}


## Four projectors at the corners of a tetrahedron.
static func tetrahedron(name: String, diameter_m: float, spec: Dictionary, distance_m: float) -> Dictionary:
	var ps: Array = []
	for v in [Vector3(1, 1, 1), Vector3(1, -1, -1), Vector3(-1, 1, -1), Vector3(-1, -1, 1)]:
		var ll := GlobeMath.to_latlon((v as Vector3).normalized())
		ps.append(projector(spec, {"azimuth_deg": ll[1], "elevation_deg": ll[0],
				"distance_m": distance_m, "aim": "auto"}))
	return {"v": 1, "name": name, "sphere": {"diameter_m": diameter_m}, "projectors": ps}


## The placeholder: a 1.0 m sphere and three generic UST lasers 120 deg apart,
## 15 deg above the equator (the dark spot lands at the bottom, on the stand),
## the lens 0.4 m off the surface. Aimed "auto": a UST's image starts well above
## its lens, so a level body at this height would throw everything over the
## sphere (see the Phase 0 report).
static func default_rig() -> Dictionary:
	var r := ring("Three-laser globe (placeholder)", 1.0, DisplaySpec.default_projector(), 3, 15.0, 0.9, "auto")
	return resolve(r)


## A complete, clamped copy. Idempotent.
static func resolve(rig: Dictionary) -> Dictionary:
	var sph := {"diameter_m": 1.0, "centre_y_m": DEFAULT_CENTRE_Y, "gain": 1.0, "tilt_deg": 0.0}
	var sin_: Variant = rig.get("sphere")
	if sin_ is Dictionary:
		for k in (sin_ as Dictionary):
			sph[k] = (sin_ as Dictionary)[k]
	sph["diameter_m"] = maxf(float(sph["diameter_m"]), 0.05)
	sph["centre_y_m"] = float(sph["centre_y_m"])
	sph["gain"] = maxf(float(sph["gain"]), 0.0)
	sph["tilt_deg"] = float(sph["tilt_deg"])
	var r := float(sph["diameter_m"]) * 0.5
	var projs: Array = []
	var pin: Variant = rig.get("projectors")
	if pin is Array:
		for e in (pin as Array):
			if projs.size() >= MAX_PROJECTORS:
				break
			if not (e is Dictionary):
				continue
			var pose := default_pose()
			var po: Variant = (e as Dictionary).get("pose")
			if po is Dictionary:
				for k in (po as Dictionary):
					pose[k] = (po as Dictionary)[k]
			for k in ["azimuth_deg", "elevation_deg", "distance_m", "yaw_deg", "pitch_deg", "roll_deg"]:
				pose[k] = float(pose[k])
			pose["elevation_deg"] = clampf(float(pose["elevation_deg"]), -90.0, 90.0)
			pose["distance_m"] = maxf(float(pose["distance_m"]), r * 1.01)
			if str(pose["aim"]) != "level":
				pose["aim"] = "auto"
			var sp: Dictionary = (e as Dictionary).get("spec", {}) if (e as Dictionary).get("spec") is Dictionary else {}
			sp = sp.duplicate(true)
			sp["kind"] = "projector"
			projs.append({"spec": DisplaySpec.resolve(sp), "pose": pose})
	var globe := {"layer": "grid", "spin_deg_per_s": DEFAULT_SPIN_DEG_PER_S}
	var blend := {"ramp": DEFAULT_RAMP, "graze_cos": DEFAULT_GRAZE_COS}
	for pair in [["globe", globe], ["blend", blend]]:
		var src: Variant = rig.get(pair[0])
		if src is Dictionary:
			for k in (src as Dictionary):
				(pair[1] as Dictionary)[k] = (src as Dictionary)[k]
	# Phase 4 (DisplayWarp): the map on the sphere and the edge blend.
	if not DisplayFeed.GLOBE_LAYERS.has(str(globe["layer"])):
		globe["layer"] = "grid"
	globe["layer"] = str(globe["layer"])
	globe["spin_deg_per_s"] = clampf(float(globe["spin_deg_per_s"]), -MAX_SPIN_DEG_PER_S, MAX_SPIN_DEG_PER_S)
	blend["ramp"] = clampf(float(blend["ramp"]), 0.01, 0.9)
	blend["graze_cos"] = clampf(float(blend["graze_cos"]), 0.0, 0.85)
	return {"v": 1, "name": str(rig.get("name", "Rig")), "sphere": sph,
			"projectors": projs, "globe": globe, "blend": blend}


## Stable key of the resolved rig (floats rounded, keys sorted).
static func key_of(rig: Dictionary) -> String:
	return JSON.stringify(DisplaySpec._norm(resolve(rig)), "", true)


static func sphere_centre(rig: Dictionary) -> Vector3:
	var sph: Variant = rig.get("sphere")
	var cy := DEFAULT_CENTRE_Y
	if sph is Dictionary:
		cy = float((sph as Dictionary).get("centre_y_m", DEFAULT_CENTRE_Y))
	return Vector3(0.0, cy, 0.0)


static func sphere_radius(rig: Dictionary) -> float:
	var sph: Variant = rig.get("sphere")
	var d := 1.0
	if sph is Dictionary:
		d = float((sph as Dictionary).get("diameter_m", 1.0))
	return maxf(d, 0.05) * 0.5


## Where projector i's lens is, and how its body is turned.
static func projector_xform(rig: Dictionary, i: int) -> Transform3D:
	var projs: Array = rig.get("projectors", [])
	if i < 0 or i >= projs.size():
		return Transform3D.IDENTITY
	var pr: Dictionary = projs[i]
	var pose: Dictionary = pr.get("pose", {})
	var spec: Dictionary = pr.get("spec", {})
	var c := sphere_centre(rig)
	var az := float(pose.get("azimuth_deg", 0.0))
	var el := float(pose.get("elevation_deg", 0.0))
	var dist := float(pose.get("distance_m", 1.5))
	var p := c + GlobeMath.to_unit(el, az) * dist
	var b: Basis
	if str(pose.get("aim", "auto")) == "level":
		var h := Vector3(c.x - p.x, 0.0, c.z - p.z)
		if h.length() < 1e-6:
			h = Vector3(0.0, 0.0, -1.0)
		b = Basis.looking_at(h.normalized(), Vector3.UP)
	else:
		var t := c - p
		if t.length() < 1e-9:
			t = Vector3(0.0, 0.0, -1.0)
		t = t.normalized()
		var up := Vector3.UP if absf(t.y) < 0.999 else Vector3(0.0, 0.0, -1.0)
		var b0 := Basis.looking_at(t, up)
		var l := DisplayThrow.lens_of(spec)
		var cl := Vector3(float(l["sx"]) * float(l["oh"]), float(l["sy"]) * float(l["ov"]), -1.0).normalized()
		# Q turns the image-centre ray onto -Z, so B0 * Q sends it along t.
		b = b0 * Basis(Quaternion(cl, Vector3(0.0, 0.0, -1.0)))
	var yaw := float(pose.get("yaw_deg", 0.0))
	var pitch := float(pose.get("pitch_deg", 0.0))
	var roll := float(pose.get("roll_deg", 0.0))
	if yaw != 0.0 or pitch != 0.0 or roll != 0.0:
		b = b * Basis.from_euler(Vector3(deg_to_rad(pitch), deg_to_rad(yaw), deg_to_rad(roll)))
	return Transform3D(b, p)


## The height a level projector must stand at so its image-centre ray reaches
## the sphere centre: c_y - sy * offset_v * d_centre, with d_centre the
## HORIZONTAL distance from the lens to the centre. (A UST stands far BELOW the
## target; this goes negative for a short run.)
static func level_mount_height(spec: Dictionary, d_centre: float, c_y: float) -> float:
	var l := DisplayThrow.lens_of(spec)
	return c_y - float(l["sy"]) * float(l["ov"]) * d_centre
