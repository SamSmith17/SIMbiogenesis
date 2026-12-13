class_name RealCamOverscan
extends RefCounted

## Overscan sizing for a lens (F-052, plan §1.4). Pure, static.
##
## The sim is rendered as a wider rectilinear ("overscan") pinhole view and a
## shader remaps it through the lens. The overscan pinhole is symmetric about
## the lens axis (the principal point is handled by the remap), with focal
## f_o = f * s, so s = 1 keeps the centre as sharp as the output.
##
## The border is walked on the image's OUTER pixel edges (-0.5 and size-0.5),
## so the overscan covers every pixel's full footprint; this is what makes the
## plan's 150 degree equidistant numbers come out (960 px / 75 degrees).
##
## SLICE 7 (the cube render, RealCamCube). The plan also says WHEN the single
## overscan is not the way to draw this lens (use_cube) and how big a cube face
## would be. `needs_cube` and every old number are unchanged (needs_cube: a
## border ray at z <= Z_LIMIT; the sizes are then 0).

const CAP_INTERACTIVE := 4096
const CAP_EXPORT := 8192
## A border ray this close to (or past) the image plane needs the cube render.
const Z_LIMIT := 0.02
const BORDER_STEP := 8.0

## {f_o, wo, ho, fov_v_deg, centre_density, needs_cube, tx, ty,
##  wo_uncapped, ho_uncapped, capped,
##  use_cube, cube_reason, corner_theta_deg, back_face, n_faces, face_px,
##  face_f_o, face_density, face_capped, face_fov_deg, overlap_deg}.
## When needs_cube is true the overscan sizes are 0.
##
## use_cube is true when needs_cube is, or when the cap would draw the centre
## below RealCamCube.DENSITY_TRIGGER of the density asked for (centre_density /
## density, so a deliberate 0.5 preview is not a trigger). cube_reason is
## "" | "needs_cube" | "density". The face fields describe the cube whether or
## not it is used: face_px is the side of one square face, face_f_o its focal
## length at the requested density (capped at RealCamCube.CAP_FACE), and the
## output's f is at least face_f_o whenever the density is 1 or less.
static func plan(lens: CameraLens, cap_px: int = CAP_INTERACTIVE, density: float = 1.0) -> Dictionary:
	var s := clampf(density, 0.05, 4.0)
	var s_asked := s
	var tx := 0.0
	var ty := 0.0
	var needs_cube := false
	var us := _edge_samples(float(lens.w))
	var vs := _edge_samples(float(lens.h))
	var lo_u := -0.5
	var hi_u := float(lens.w) - 0.5
	var lo_v := -0.5
	var hi_v := float(lens.h) - 0.5
	var pts: Array = []
	for u in us:
		pts.append(Vector2(u, lo_v))
		pts.append(Vector2(u, hi_v))
	for v in vs:
		pts.append(Vector2(lo_u, v))
		pts.append(Vector2(hi_u, v))
	for p in pts:
		var r := lens.unproject(p.x, p.y)
		if r[3] < 0.5 or -r[2] <= Z_LIMIT:
			needs_cube = true
			break
		tx = maxf(tx, absf(r[0] / -r[2]))
		ty = maxf(ty, absf(r[1] / -r[2]))
	var corner_deg := _corner_theta_deg(lens)
	var out: Dictionary
	if needs_cube:
		out = {
			"f_o": lens.f * s, "wo": 0, "ho": 0, "fov_v_deg": 0.0,
			"centre_density": s, "needs_cube": true, "tx": tx, "ty": ty,
			"wo_uncapped": 0, "ho_uncapped": 0, "capped": false,
		}
		_add_cube_fields(out, lens, cap_px, s_asked, corner_deg, "needs_cube")
		return out
	var wo := _even_up(2.0 * lens.f * s * tx)
	var ho := _even_up(2.0 * lens.f * s * ty)
	var wo_raw := wo
	var ho_raw := ho
	var capped := false
	if maxi(wo, ho) > cap_px:
		s *= float(cap_px) / float(maxi(wo, ho))
		capped = true
		wo = _even_up(2.0 * lens.f * s * tx)
		ho = _even_up(2.0 * lens.f * s * ty)
	var f_o := lens.f * s
	out = {
		"f_o": f_o, "wo": wo, "ho": ho,
		"fov_v_deg": rad_to_deg(2.0 * atan(float(ho) / (2.0 * f_o))),
		"centre_density": s, "needs_cube": false, "tx": tx, "ty": ty,
		"wo_uncapped": wo_raw, "ho_uncapped": ho_raw, "capped": capped,
	}
	var reason := ""
	if s < RealCamCube.DENSITY_TRIGGER * s_asked:
		reason = "density"
	_add_cube_fields(out, lens, cap_px, s_asked, corner_deg, reason)
	return out


## The farthest image corner's angle off the axis, degrees; the lens's own limit
## when a corner is past the monotonic range.
static func _corner_theta_deg(lens: CameraLens) -> float:
	var t := lens.corner_theta()
	if is_nan(t):
		t = lens.max_theta()
	return rad_to_deg(t)


static func _add_cube_fields(out: Dictionary, lens: CameraLens, cap_px: int, s_asked: float,
		corner_deg: float, reason: String) -> void:
	var fp := RealCamCube.face_plan(lens.f, s_asked, cap_px)
	var back := RealCamCube.back_needed(corner_deg)
	out["use_cube"] = reason != ""
	out["cube_reason"] = reason
	out["corner_theta_deg"] = corner_deg
	out["back_face"] = back
	out["n_faces"] = RealCamCube.face_count(back)
	out["face_px"] = fp["face_px"]
	out["face_f_o"] = fp["face_f_o"]
	out["face_density"] = fp["face_density"]
	out["face_capped"] = fp["face_capped"]
	out["face_fov_deg"] = RealCamCube.face_fov_deg()
	out["overlap_deg"] = RealCamCube.OVERLAP_DEG


## Positions from the low edge to the high edge of a side, every BORDER_STEP.
static func _edge_samples(size_px: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	var lo := -0.5
	var hi := size_px - 0.5
	var p := lo
	while p < hi:
		out.append(p)
		p += BORDER_STEP
	out.append(hi)
	return out


## Round up to an even integer (the epsilon keeps 1920.0000001 at 1920).
static func _even_up(v: float) -> int:
	var n := int(ceil(v - 1.0e-6))
	if n % 2 != 0:
		n += 1
	return maxi(n, 2)
