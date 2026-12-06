class_name HouseCut
extends RefCounted

## Which walls a view mode cuts down (F-043 Phase 4). Pure.
##
## The rule lives in the shader (core/house/house_surface.gdshaderinc reads the
## per-wall data the interior builder writes into CUSTOM0); this file is its
## line-for-line mirror, so the selftest and the harness can ask "is this wall
## cut" without a renderer. Edit both.
##
## Modes:
##   UP    every wall at full height (the house as built);
##   CUT   the Sims cutaway: walls that stand between the camera and the rooms
##         drop to knee height. An OUTER wall is cut when its outward normal
##         points back at the camera; a PARTITION when it stands across the
##         view (either face). Walls that run along the view, and the far outer
##         walls, stay up;
##   DOWN  every wall at knee height;
##   XRAY  walls ghosted (nothing is cut).
## The view is the horizontal direction the camera LOOKS, in the house's own
## plan frame, snapped to 8 sectors so the cut set never flickers while the
## camera orbits.

enum {UP, CUT, DOWN, XRAY}

const MODE_IDS := ["up", "cut", "down", "xray"]
const MODE_LABELS := ["Walls up", "Cutaway", "Walls down", "X-ray"]

## Height a cut wall keeps above its storey's floor.
const KNEE_M := 0.9
## A wall is cut when |normal . view| is over this (60 degrees either side).
const COS_CUT := 0.5
const SECTORS := 8

## Per-wall kinds written in CUSTOM0.z.
const KIND_NONE := 0
const KIND_PARTITION := 1
const KIND_OUTER := 2
## Roles written in CUSTOM0.w.
const ROLE_WALL := 0          ## wall geometry: its top drops to the knee
const ROLE_WITH_WALL := 1     ## hidden when its wall is cut (door leaf, glass, a switch)
const ROLE_CEILING := 2       ## hidden whenever the storey is opened from above
const ROLE_JOINT := 3         ## where walls meet, inside them: drawn only in an opened storey, then cut like its wall

## Shader `cut_mode` values (what a storey's material is told).
const SH_NONE := 0            ## as built
const SH_OPEN := 1            ## ceiling off, walls up
const SH_CUT := 2
const SH_DOWN := 3


## The 8-way sector of a yaw (radians; any convention, as long as `sector_dir`
## is asked with the same).
static func sector_of(dir: Vector2) -> int:
	if dir.length_squared() < 1e-9:
		return 0
	return posmod(roundi(atan2(dir.y, dir.x) / (TAU / float(SECTORS))), SECTORS)


static func sector_dir(s: int) -> Vector2:
	var a := float(s) * TAU / float(SECTORS)
	return Vector2(cos(a), sin(a))


## A view direction snapped to its sector.
static func snap_view(dir: Vector2) -> Vector2:
	return sector_dir(sector_of(dir))


## Is a wall of `kind` with reference normal `n` (outer walls: the OUTWARD
## normal) cut under shader mode `sh_mode` looking along `view`?
static func wall_cut(kind: int, n: Vector2, view: Vector2, sh_mode: int) -> bool:
	if kind == KIND_NONE:
		return false
	if sh_mode == SH_DOWN:
		return true
	if sh_mode != SH_CUT:
		return false
	var d := n.dot(view)
	if kind == KIND_OUTER:
		return d < -COS_CUT
	return absf(d) > COS_CUT


## The shader mode of storey `si` when `shown` is the storey looked into.
## Storeys above the shown one are hidden altogether (-1).
static func storey_mode(mode: int, si: int, shown: int, top: int) -> int:
	if si > shown:
		return -1
	if mode == XRAY:
		return SH_NONE
	if si < shown:
		return SH_NONE
	match mode:
		CUT:
			return SH_CUT
		DOWN:
			return SH_DOWN
	return SH_NONE if shown >= top else SH_OPEN


## Is the outside shell (walls and roof as built) drawn?
static func shell_shown(mode: int, shown: int, top: int) -> bool:
	return mode == XRAY or (mode == UP and shown >= top)


## A wall's kind and reference normal on a plan: {kind, n}. `outer_ids` =
## HousePlan.outer_walls(plan), `outer` = HousePlan.outer_poly(plan).
static func wall_info(plan: Dictionary, wid: String, outer_ids: Array, outer: PackedVector2Array) -> Dictionary:
	var w: Dictionary = plan["walls"][wid]
	var a := HousePlan.pos(plan, str(w["a"]))
	var b := HousePlan.pos(plan, str(w["b"]))
	var d := b - a
	if d.length() < 1e-6:
		return {"kind": KIND_NONE, "n": Vector2.ZERO}
	d = d.normalized()
	var nl := Vector2(-d.y, d.x)
	if not outer_ids.has(wid):
		return {"kind": KIND_PARTITION, "n": nl}
	var mid := (a + b) * 0.5
	var probe := mid + nl * (float(w["t"]) * 0.5 + 0.06)
	var left_inside := outer.size() >= 3 and Geometry2D.is_point_in_polygon(probe, outer)
	return {"kind": KIND_OUTER, "n": -nl if left_inside else nl}


## The ids of the walls of storey `si` that are cut, sorted.
static func walls_to_cut(doc: Dictionary, si: int, view: Vector2, mode: int) -> Array:
	var out: Array = []
	var sh := SH_CUT if mode == CUT else (SH_DOWN if mode == DOWN else SH_NONE)
	if sh == SH_NONE:
		return out
	var plan := HouseDoc.storey(doc, si)
	if plan.is_empty():
		return out
	var outer_ids := HousePlan.outer_walls(plan)
	var outer := HousePlan.outer_poly(plan)
	var v := snap_view(view)
	var wids: Array = (plan["walls"] as Dictionary).keys()
	wids.sort()
	for wid: String in wids:
		var info := wall_info(plan, wid, outer_ids, outer)
		if wall_cut(int(info["kind"]), info["n"], v, sh):
			out.append(wid)
	return out


## The view direction in a house's plan frame from a camera's world forward and
## the house's world transform (plan x = local x, plan y = local z).
static func view_in_house(house_xf: Transform3D, cam_forward: Vector3) -> Vector2:
	var l := house_xf.basis.orthonormalized().inverse() * cam_forward
	var v := Vector2(l.x, l.z)
	return v.normalized() if v.length_squared() > 1e-9 else Vector2(0, -1)
