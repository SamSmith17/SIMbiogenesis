class_name RealCamCube
extends RefCounted

## The cube render's pure half (F-052 slice 7, plan "Slice 7"). Static, float64,
## no Node, no viewport: the selftest loads it under --script, and
## scenes/ui/realcam/realcam_remap_cube.gdshader is its GPU twin (the selftest
## PARSES the shader's face ids, overlap and face tangents as text and pins them
## to the numbers here: edit both).
##
## WHY A CUBE. A lens whose border rays reach z <= 0.02 (about 150 degrees and
## wider) has no rectilinear overscan, and one whose overscan would have to be
## drawn below 0.6 of the requested centre density (the cap) wastes its centre.
## The world is then drawn onto 5 square faces (6 past BACK_FACE_THETA_DEG) that
## all look out of the SAME point, and the cube shader picks the face for each
## output ray.
##
## FRAME. Directions here are in the VIEW frame: x right, y UP, z forward (the
## lens frame of CameraLens.project_cv has y DOWN: view = (x, -y, z); the Godot
## camera frame has forward -Z: godot = (x, y, -z)). A face is
## {fw, rt, up}, three unit vectors in the view frame; the face's own camera
## basis in Godot is (rt, up, -fw) mapped to the Godot frame (face_basis()).
##
## FACE UV. A face is a pinhole of half-angle 45 + OVERLAP_DEG, so its image
## spans a = (d . rt) / (d . fw) and b = (d . up) / (d . fw) from -T to +T,
## T = tan(45 + overlap) (tan_outer()). uv.x = 0.5 + 0.5 a / T and
## uv.y = 0.5 - 0.5 b / T, whatever the face's pixel size (a face N px wide has
## f_face = (N / 2) / T). The face's CORE (the 90 degrees that belong to it) is
## |a|, |b| <= 1.
##
## WEIGHTS. A ray inside the overlap band is seen by 2 to 4 faces. Each face
## gives it a feather weight that is 1 while e = max(|a|, |b|) <= T_in
## (tan(45 - overlap), well inside the core) and falls to 0 at T (smoothstep
## on e); the weights are then divided by their sum, so the faces that cover
## a ray ALWAYS sum to 1, and the face the ray is dominant in is never zero.

const OVERLAP_DEG := 5.0
const FACE_FRONT := 0
const FACE_LEFT := 1
const FACE_RIGHT := 2
const FACE_UP := 3
const FACE_DOWN := 4
const FACE_BACK := 5
const FACE_COUNT := 6
const FACE_NAMES := ["front", "left", "right", "up", "down", "back"]
## The back face is added when the lens sees past this angle off its axis. The
## plan said 135 degrees, but five faces of 100 degrees stop covering the
## diagonals at 130.11 degrees (a ray at azimuth 45 and theta 131 sits outside the
## right and the up face's overlap alike), so the threshold is the measured limit
## rounded down.
const BACK_FACE_THETA_DEG := 130.0
## The single-camera overscan is replaced by the cube when the cap would draw the
## centre below this fraction of the density that was asked for.
const DENSITY_TRIGGER := 0.6
## A face is never larger than this (5 of them live in video memory at once).
const CAP_FACE := 4096
const MIN_FACE := 64

## [fw, rt, up] per face, 3 floats each, VIEW frame (x right, y up, z forward).
const AXES := [
	[0.0, 0.0, 1.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0],      # front
	[-1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 1.0, 0.0],     # left
	[1.0, 0.0, 0.0, 0.0, 0.0, -1.0, 0.0, 1.0, 0.0],     # right
	[0.0, 1.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, -1.0],     # up
	[0.0, -1.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0],     # down
	[0.0, 0.0, -1.0, -1.0, 0.0, 0.0, 0.0, 1.0, 0.0],    # back
]


## tan of a face's half field of view (45 degrees plus the overlap).
static func tan_outer() -> float:
	return tan(deg_to_rad(45.0 + OVERLAP_DEG))


## tan of where the feather starts (45 degrees minus the overlap).
static func tan_inner() -> float:
	return tan(deg_to_rad(45.0 - OVERLAP_DEG))


## A face camera's vertical (and horizontal) field of view, degrees.
static func face_fov_deg() -> float:
	return 2.0 * (45.0 + OVERLAP_DEG)


## Faces in use: 5, or 6 with the back.
static func face_count(back: bool) -> int:
	return 6 if back else 5


## true when a lens whose farthest border ray is `corner_theta_deg` off its axis
## needs the back face.
static func back_needed(corner_theta_deg: float) -> bool:
	return corner_theta_deg > BACK_FACE_THETA_DEG


# -- Faces and directions ------------------------------------------------------------

static func _dot(a: Array, i: int, d: PackedFloat64Array) -> float:
	return float(a[i]) * d[0] + float(a[i + 1]) * d[1] + float(a[i + 2]) * d[2]


## The face a view-frame direction is DOMINANT in (largest absolute component;
## a tie goes z, then x, then y). The shader's dominant_face() is this.
static func face_of(d: PackedFloat64Array) -> int:
	var ax := absf(d[0])
	var ay := absf(d[1])
	var az := absf(d[2])
	if az >= ax and az >= ay:
		return FACE_FRONT if d[2] >= 0.0 else FACE_BACK
	if ax >= ay:
		return FACE_RIGHT if d[0] >= 0.0 else FACE_LEFT
	return FACE_UP if d[1] >= 0.0 else FACE_DOWN


## [a, b, ok]: the face's tangent-plane coordinates of a direction. ok = 0 when
## the direction is not in the face's forward half space.
static func face_ab(face: int, d: PackedFloat64Array) -> PackedFloat64Array:
	var ax: Array = AXES[face]
	var fw := _dot(ax, 0, d)
	if fw <= 1.0e-12:
		return PackedFloat64Array([0.0, 0.0, 0.0])
	return PackedFloat64Array([_dot(ax, 3, d) / fw, _dot(ax, 6, d) / fw, 1.0])


## [u, v, ok]: the texture coordinate (0..1, y down) of a direction on a face.
## ok = 1 when the direction is in front of the face (u and v may lie outside
## 0..1: the face's picture ends at the overlap's outer edge).
static func face_uv(face: int, d: PackedFloat64Array) -> PackedFloat64Array:
	var ab := face_ab(face, d)
	if ab[2] < 0.5:
		return PackedFloat64Array([0.0, 0.0, 0.0])
	var t := tan_outer()
	return PackedFloat64Array([0.5 + 0.5 * ab[0] / t, 0.5 - 0.5 * ab[1] / t, 1.0])


## The unit direction (view frame) of a face texture coordinate.
static func face_dir(face: int, u: float, v: float) -> PackedFloat64Array:
	var t := tan_outer()
	var a := (u - 0.5) * 2.0 * t
	var b := (0.5 - v) * 2.0 * t
	var ax: Array = AXES[face]
	var x := float(ax[0]) + a * float(ax[3]) + b * float(ax[6])
	var y := float(ax[1]) + a * float(ax[4]) + b * float(ax[7])
	var z := float(ax[2]) + a * float(ax[5]) + b * float(ax[8])
	var n := sqrt(x * x + y * y + z * z)
	return PackedFloat64Array([x / n, y / n, z / n])


## The face's camera basis in the GODOT frame (columns right, up, back), relative
## to the camera that carries the whole rig: the front face is the identity.
static func face_basis(face: int) -> Basis:
	var ax: Array = AXES[face]
	var rt := Vector3(float(ax[3]), float(ax[4]), -float(ax[5]))
	var up := Vector3(float(ax[6]), float(ax[7]), -float(ax[8]))
	var back := Vector3(-float(ax[0]), -float(ax[1]), float(ax[2]))
	return Basis(rt, up, back)


# -- Weights ---------------------------------------------------------------------------

static func _smooth(t: float) -> float:
	var c := clampf(t, 0.0, 1.0)
	return c * c * (3.0 - 2.0 * c)


## The un-normalised feather weight of one face for a direction (0 outside the
## face's picture).
static func raw_weight(face: int, d: PackedFloat64Array) -> float:
	var ab := face_ab(face, d)
	if ab[2] < 0.5:
		return 0.0
	var e := maxf(absf(ab[0]), absf(ab[1]))
	var t_out := tan_outer()
	var t_in := tan_inner()
	return _smooth((t_out - e) / (t_out - t_in))


## Six weights (index = face id) that sum to 1 where the faces in use cover the
## direction, and all 0 where they do not. Without the back face its weight is 0.
static func weights(d: PackedFloat64Array, back: bool) -> PackedFloat64Array:
	var w := PackedFloat64Array()
	w.resize(FACE_COUNT)
	var total := 0.0
	for f in face_count(back):
		w[f] = raw_weight(f, d)
		total += w[f]
	if total <= 1.0e-12:
		w.fill(0.0)
		return w
	for f in FACE_COUNT:
		w[f] /= total
	return w


## true when the faces in use cover the direction.
static func covered(d: PackedFloat64Array, back: bool) -> bool:
	for f in face_count(back):
		if raw_weight(f, d) > 1.0e-12:
			return true
	return false


## The unit view-frame direction of an angle off the axis and an azimuth about it
## (azimuth 0 = right, 90 = up), both in degrees.
static func dir_of_angles(theta_deg: float, azimuth_deg: float) -> PackedFloat64Array:
	var th := deg_to_rad(theta_deg)
	var az := deg_to_rad(azimuth_deg)
	return PackedFloat64Array([sin(th) * cos(az), sin(th) * sin(az), cos(th)])


# -- Sizing ------------------------------------------------------------------------------

## The face size for a lens focal length (output pixels) at a centre density:
## {face_px, face_f_o, face_density, face_capped}. face_px is rounded DOWN to an
## even number, so face_f_o (the face's own focal length in pixels) is at most
## f * density (and within 1 / tan_outer() px of it): the output's f is at least
## the face's f_o whenever density <= 1, and the cap can only lower it further.
static func face_plan(lens_f: float, density: float, cap_px: int = CAP_FACE) -> Dictionary:
	var s := clampf(density, 0.05, 4.0)
	var t := tan_outer()
	var n := _even_down(2.0 * lens_f * s * t)
	var cap := clampi(mini(cap_px, CAP_FACE), MIN_FACE, CAP_FACE)
	var capped := false
	if n > cap:
		n = cap if cap % 2 == 0 else cap - 1
		capped = true
	n = maxi(n, MIN_FACE)
	var f_o := 0.5 * float(n) / t
	return {"face_px": n, "face_f_o": f_o, "face_density": f_o / maxf(lens_f, 1.0e-9),
		"face_capped": capped}


static func _even_down(v: float) -> int:
	var n := int(floor(v + 1.0e-6))
	if n % 2 != 0:
		n -= 1
	return maxi(n, 2)
