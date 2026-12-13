class_name RealCamPose
extends RefCounted

## Camera pose conventions for a real camera (F-052, plan §1.1). Pure, static.
##
## World: +X east, +Y up, -Z north. Compass heading 0 = north, 90 = east, and
## yaw = -heading (the path editor's heading_deg = -yaw). The camera looks down
## its own -Z, right is +X, up is +Y.
##
##   basis = Basis.from_euler(Vector3(pitch, -heading, -roll), YXZ)   (radians)
##
## pitch is positive upward; roll is positive clockwise seen from behind the
## camera (the right side dips, so the horizon turns counter-clockwise).
## Godot's Basis is float32; `world_to_cam` / `cam_to_world` do their dot
## products in float64 scalars from its columns.


static func basis_of(heading_deg: float, pitch_deg: float, roll_deg: float) -> Basis:
	return Basis.from_euler(
		Vector3(deg_to_rad(pitch_deg), deg_to_rad(-heading_deg), deg_to_rad(-roll_deg)),
		EULER_ORDER_YXZ)


## [heading_deg in [0, 360), pitch_deg, roll_deg in (-180, 180]] of a basis.
## Pitch is exact for |pitch| < 90 (gimbal lock at +-90).
static func angles_of(b: Basis) -> PackedFloat64Array:
	var e := b.orthonormalized().get_euler(EULER_ORDER_YXZ)
	var heading := fposmod(-rad_to_deg(e.y), 360.0)
	return PackedFloat64Array([heading, rad_to_deg(e.x), -rad_to_deg(e.z)])


## The camera's transform in site metres. `rec_pose` is a record's "pose"
## dict (heading_deg, pitch_deg, roll_deg); `site_xyz` is the resolved site
## position (the record's "site" array, or the resolver's answer for "geo").
static func xform_of(rec_pose: Dictionary, site_xyz) -> Transform3D:
	var b := basis_of(
		float(rec_pose.get("heading_deg", 0.0)),
		float(rec_pose.get("pitch_deg", 0.0)),
		float(rec_pose.get("roll_deg", 0.0)))
	var o := Vector3.ZERO
	if site_xyz is Vector3:
		o = site_xyz
	elif (site_xyz is Array or site_xyz is PackedFloat64Array) and site_xyz.size() >= 3:
		o = Vector3(float(site_xyz[0]), float(site_xyz[1]), float(site_xyz[2]))
	return Transform3D(b, o)


## World point (site metres) -> Godot camera frame, as [x, y, z] float64.
static func world_to_cam(xf: Transform3D, p) -> PackedFloat64Array:
	var dx := float(p[0]) - float(xf.origin.x)
	var dy := float(p[1]) - float(xf.origin.y)
	var dz := float(p[2]) - float(xf.origin.z)
	var bx := xf.basis.x
	var by := xf.basis.y
	var bz := xf.basis.z
	return PackedFloat64Array([
		dx * bx.x + dy * bx.y + dz * bx.z,
		dx * by.x + dy * by.y + dz * by.z,
		dx * bz.x + dy * bz.y + dz * bz.z])


## Camera-frame DIRECTION -> world direction (no translation), [x, y, z].
static func cam_to_world(xf: Transform3D, d) -> PackedFloat64Array:
	var a := float(d[0])
	var b := float(d[1])
	var c := float(d[2])
	var bx := xf.basis.x
	var by := xf.basis.y
	var bz := xf.basis.z
	return PackedFloat64Array([
		a * bx.x + b * by.x + c * bz.x,
		a * bx.y + b * by.y + c * bz.y,
		a * bx.z + b * by.z + c * bz.z])
