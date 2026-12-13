class_name RealCamDrag
extends RefCounted

## The overlay workspace's pointer maths (F-052, plan slice 3). PURE and
## static, so the selftest pins what a mouse does without a window.
##
## POSITION-BASED. Every drag is a function of where the pointer started and
## where it is NOW (plus the record as it was when the drag began), never an
## accumulation of per-event deltas, so a slow drag and a fast one land in the
## same place and nothing drifts.
##
##   aim        the world direction under the pointer at the press stays under
##              the pointer: solve heading and pitch (roll kept) so that the
##              ray of pixel p1 points where the ray of pixel p0 did.
##   roll       Shift-drag: the angle swept round the principal point; the
##              picture turns with the pointer (positive roll turns the horizon
##              counter-clockwise, so the sign flips).
##   principal  Alt-drag: (cx, cy) follow the pointer pixel for pixel.
##   wheel      f_px x WHEEL_STEP^notches, and the aim is solved again with the
##              NEW lens so the pixel under the cursor does not move.
##
## The view maths (the image on screen: a zoom in screen px per image px and the
## image point at the view's centre) is here too: Fit, 1:1, view_to_image and
## image_to_view, which are exact inverses.

const WHEEL_STEP := 1.03
const F_MIN := 1.0
const F_MAX := 100000.0
const PITCH_LIMIT := 89.9
const ZOOM_MIN := 0.02
const ZOOM_MAX := 32.0
const NEWTON_ITER := 14
const FD_DEG := 1.0e-3


# -- The camera under the pointer ---------------------------------------------------------

## [heading_deg, pitch_deg] that keep the world direction under pixel `p0` (seen by
## `lens0` at heading `h0` / pitch `pitch0` / roll `roll`) under pixel `p1` of `lens1`.
## `lens1` is `lens0` for a plain drag and the NEW lens after a wheel step. A pixel the
## lens cannot unproject, or no solution, leaves the aim as it was.
static func aim_to_keep(lens0: CameraLens, lens1: CameraLens, h0: float, pitch0: float, roll: float,
		p0: Vector2, p1: Vector2) -> PackedFloat64Array:
	var keep := PackedFloat64Array([h0, pitch0])
	var c0 := lens0.unproject(p0.x, p0.y)
	var c1 := lens1.unproject(p1.x, p1.y)
	if c0[3] < 0.5 or c1[3] < 0.5:
		return keep
	var d := RealCamPose.cam_to_world(Transform3D(RealCamPose.basis_of(h0, pitch0, roll), Vector3.ZERO),
		[c0[0], c0[1], c0[2]])
	var h := h0
	var p := pitch0
	for _i in NEWTON_ITER:
		var e := _err(h, p, roll, c1, d)
		var eh := _scaled_diff(_err(h + FD_DEG, p, roll, c1, d), e)
		var ep := _scaled_diff(_err(h, p + FD_DEG, roll, c1, d), e)
		var a11 := _dot(eh, eh)
		var a12 := _dot(eh, ep)
		var a22 := _dot(ep, ep)
		var b1 := -_dot(eh, e)
		var b2 := -_dot(ep, e)
		var det := a11 * a22 - a12 * a12
		if absf(det) < 1.0e-18:
			break
		var dh := (b1 * a22 - b2 * a12) / det
		var dp := (a11 * b2 - a12 * b1) / det
		h += dh
		p = clampf(p + dp, -PITCH_LIMIT, PITCH_LIMIT)
		if absf(dh) + absf(dp) < 1.0e-9:
			break
	if not is_finite(h) or not is_finite(p):
		return keep
	return PackedFloat64Array([h, p])


## The residual: the world direction of camera ray `c` at (h, p, roll) minus `d`.
static func _err(h: float, p: float, roll: float, c: PackedFloat64Array, d: PackedFloat64Array) -> PackedFloat64Array:
	var w := RealCamPose.cam_to_world(Transform3D(RealCamPose.basis_of(h, p, roll), Vector3.ZERO),
		[c[0], c[1], c[2]])
	return PackedFloat64Array([w[0] - d[0], w[1] - d[1], w[2] - d[2]])


static func _scaled_diff(a: PackedFloat64Array, b: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array([(a[0] - b[0]) / FD_DEG, (a[1] - b[1]) / FD_DEG, (a[2] - b[2]) / FD_DEG])


static func _dot(a: PackedFloat64Array, b: PackedFloat64Array) -> float:
	return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


## Degrees to ADD to the roll when the pointer sweeps from `p0` to `p1` round `centre`
## (image pixels, y down). Clockwise on screen turns the picture clockwise, which a
## positive roll (the horizon turning counter-clockwise) does the opposite of.
static func roll_delta_deg(centre: Vector2, p0: Vector2, p1: Vector2) -> float:
	var a0 := atan2(p0.y - centre.y, p0.x - centre.x)
	var a1 := atan2(p1.y - centre.y, p1.x - centre.x)
	return -rad_to_deg(wrapf(a1 - a0, -PI, PI))


## f_px after `notches` wheel notches (positive = zoom in).
static func wheel_f(f: float, notches: float) -> float:
	return clampf(f * pow(WHEEL_STEP, notches), F_MIN, F_MAX)


# -- The image on screen ----------------------------------------------------------------------

## {zoom, centre}: the whole image (w x h, pixel centres at integers, the outer edge at
## -0.5 and w - 0.5) inside a view of `view` pixels with `margin` px spare each side.
static func fit(view: Vector2, img: Vector2, margin: float = 8.0) -> Dictionary:
	var avail := Vector2(maxf(view.x - 2.0 * margin, 1.0), maxf(view.y - 2.0 * margin, 1.0))
	var z := clampf(minf(avail.x / maxf(img.x, 1.0), avail.y / maxf(img.y, 1.0)), ZOOM_MIN, ZOOM_MAX)
	return {"zoom": z, "centre": Vector2((img.x - 1.0) * 0.5, (img.y - 1.0) * 0.5)}


## A view point (px from its top-left) -> image pixel coordinates (fractional).
static func view_to_image(p: Vector2, view: Vector2, zoom: float, centre: Vector2) -> Vector2:
	return centre + (p - view * 0.5) / zoom


static func image_to_view(q: Vector2, view: Vector2, zoom: float, centre: Vector2) -> Vector2:
	return view * 0.5 + (q - centre) * zoom


## The rectangle the picture covers in the view: its outer edges (-0.5, -0.5) to (w - 0.5, h - 0.5).
static func image_rect(img: Vector2, view: Vector2, zoom: float, centre: Vector2) -> Rect2:
	var tl := image_to_view(Vector2(-0.5, -0.5), view, zoom, centre)
	return Rect2(tl, img * zoom)


## The centre that keeps image point `q` under view point `p` at zoom `z2`
## (a view zoom about the cursor).
static func centre_keeping(q: Vector2, p: Vector2, view: Vector2, z2: float) -> Vector2:
	return q - (p - view * 0.5) / z2
