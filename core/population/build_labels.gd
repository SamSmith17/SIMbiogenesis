class_name BuildLabels
extends RefCounted

## F-041 P1: what is written over a crew's build site. One compact ring with a
## percentage ("% only", the default), the long progress line ("Full") or
## nothing ("Off"). While any build site is drawing, the NPC overhead tags drop
## to aim-only unless the player chose an overhead mode themselves.
## Pure and static, so the selftest feeds it directly.

const MODE_FULL := "full"
const MODE_PCT := "pct"
const MODE_OFF := "off"
const DEFAULT_MODE := MODE_PCT

## Live build sites (instance id -> true), kept by the sites themselves.
static var _active: Dictionary = {}
static var _generation := 0


static func modes() -> Array:
	return [MODE_FULL, MODE_PCT, MODE_OFF]


static func mode_label(m: String) -> String:
	match m:
		MODE_FULL:
			return "Full"
		MODE_OFF:
			return "Off"
	return "% only"


## "43 %" for a build, "↓ 43 %" for a take-down.
static func badge_text(progress: float, action: String) -> String:
	var pct := roundi(clampf(progress, 0.0, 1.0) * 100.0)
	var down := action == "packup" or action == "breakdown" or action == "pack_up"
	return ("↓ %d %%" if down else "%d %%") % pct


static func effective_overhead(saved_mode: String, any_build_active: bool, explicit: bool) -> String:
	if any_build_active and not explicit:
		return "aim"
	return saved_mode


## A build site says it is drawing (or has stopped).
static func set_active(site_id: int, on: bool) -> void:
	var was := _active.has(site_id)
	if on == was:
		return
	if on:
		_active[site_id] = true
	else:
		_active.erase(site_id)
	_generation += 1


static func any_active() -> bool:
	return not _active.is_empty()


static func generation() -> int:
	return _generation


static func reset() -> void:
	_active.clear()
	_generation += 1


## The ring as triangle data in a flat disc (x right, y up, z 0): a dim track
## and, on top of it, the filled arc from the top clockwise to `frac`.
## {verts, colors, indices}; the site rebuilds it only when the whole % moves.
static func ring_arrays(frac: float, r_out: float, r_in: float, track: Color, fill: Color, segs: int = 40,
		disc: Color = Color(0, 0, 0, 0)) -> Dictionary:
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	var f := clampf(frac, 0.0, 1.0)
	# A dark disc inside the ring, behind the % text (alpha 0 = none).
	if disc.a > 0.0:
		var c0 := verts.size()
		verts.append(Vector3(0.0, 0.0, -0.0005))
		cols.append(disc)
		for k in segs + 1:
			var a := TAU * float(k) / float(segs)
			verts.append(Vector3(sin(a) * r_in, cos(a) * r_in, -0.0005))
			cols.append(disc)
		for k in segs:
			idx.append_array(PackedInt32Array([c0, c0 + 1 + k, c0 + 2 + k]))
	for pass_i in 2:
		var span := TAU if pass_i == 0 else TAU * f
		if span <= 0.0:
			continue
		var n := maxi(1, ceili(float(segs) * span / TAU))
		var col := track if pass_i == 0 else fill
		var z := 0.0 if pass_i == 0 else 0.0005
		for k in n:
			var a0 := span * float(k) / float(n)
			var a1 := span * float(k + 1) / float(n)
			var b := verts.size()
			verts.append(Vector3(sin(a0) * r_out, cos(a0) * r_out, z))
			verts.append(Vector3(sin(a1) * r_out, cos(a1) * r_out, z))
			verts.append(Vector3(sin(a1) * r_in, cos(a1) * r_in, z))
			verts.append(Vector3(sin(a0) * r_in, cos(a0) * r_in, z))
			for _i in 4:
				cols.append(col)
			idx.append_array(PackedInt32Array([b, b + 1, b + 2, b, b + 2, b + 3]))
	return {"verts": verts, "colors": cols, "indices": idx}
