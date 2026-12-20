class_name ShapeGestureController
extends RefCounted

## Region-selection gesture state machine for the unified edit toolbar:
## circle drag, three-click rectangle, freehand lasso, click-to-place polygon
## (plus "brush" and "point", which are no-ops here: the brush tools stroke
## directly and "point" sets one thing down per click).
##
## The rectangle is drawn with THREE clicks so it can lie at any angle: the
## first two set one side, the third pulls that side out into a rectangle.
##
## Pure logic over WORLD-XZ coordinates: it never picks rays, reads a viewport
## or touches a Node, so the whole gesture ladder is assertable headless. The
## caller does screen->world picking and hands the result in. Screen positions
## are carried only for the lasso, whose preview is drawn in screen space
## (projecting a freehand trail back through the terrain every frame is both
## slower and jitterier than keeping the pixels it was sampled at).
##
## Deliberately built fresh for the toolbar rather than extracted from the two
## legacy docks: they are being retired, and refactoring 1,500-line files
## mid-transition is risk without payoff.

const MAX_RADIUS_M := 150.0
const MAX_AREA_M2 := 90000.0
## A festival road longer than this is almost certainly a misclick chain.
const MAX_PATH_LEN_M := 2000.0
## Minimum pointer travel between lasso samples. Sampling every motion event
## makes a polygon with thousands of near-duplicate vertices.
const LASSO_SAMPLE_PX := 8.0

## begin() outcomes — the caller reacts differently to each.
enum { NONE, DRAG_STARTED, POLY_POINT, POLY_CLOSED, RECT_POINT, RECT_DONE }

## Shortest side a three-click rectangle may have.
const RECT_MIN_SIDE_M := 0.3

var mode: String = "brush"

var _dragging := false
var _anchor := Vector2.ZERO
## Rubber-band preview while a circle/rect drag is live (world XZ).
var _preview := PackedVector2Array()
var _lasso_world := PackedVector2Array()
var _lasso_screen := PackedVector2Array()
var _last_lasso_px := Vector2(-1e9, -1e9)
var _poly_points := PackedVector2Array()
## Corners clicked so far for a three-click rectangle (0, 1 or 2).
var _rect_pts := PackedVector2Array()


func set_mode(m: String) -> void:
	if mode == m:
		return
	mode = m
	reset()


## Drop every transient gesture (a tool switch or a completed lock).
func reset() -> void:
	_dragging = false
	_preview = PackedVector2Array()
	_lasso_world = PackedVector2Array()
	_lasso_screen = PackedVector2Array()
	_last_lasso_px = Vector2(-1e9, -1e9)
	_poly_points = PackedVector2Array()
	_rect_pts = PackedVector2Array()


func is_dragging() -> bool:
	return _dragging


## True when something is mid-gesture — what Esc peels before closing the UI.
func has_pending() -> bool:
	return _dragging or _poly_points.size() > 0 or _rect_pts.size() > 0


func is_region_mode() -> bool:
	return mode != "brush" and mode != "point" and not mode.is_empty()


## LMB press. `close_tol_m` is how near the first vertex a polygon click has to
## land to close the ring instead of adding another point.
func begin(world: Vector2, screen: Vector2, close_tol_m: float = 3.0) -> int:
	match mode:
		"circle":
			_dragging = true
			_anchor = world
			_preview = PackedVector2Array()
			return DRAG_STARTED
		"rect":
			if _rect_pts.size() == 0:
				_rect_pts.append(world)
				_preview = PackedVector2Array()
				return RECT_POINT
			if _rect_pts.size() == 1:
				var b := _clamp_side(_rect_pts[0], world)
				if b.distance_to(_rect_pts[0]) < RECT_MIN_SIDE_M:
					return NONE
				_rect_pts.append(b)
				_preview = PackedVector2Array([_rect_pts[0], b])
				return RECT_POINT
			var out := rect_from(_rect_pts[0], _rect_pts[1], world)
			if out.is_empty():
				return NONE
			_preview = out
			return RECT_DONE
		"lasso":
			_dragging = true
			_lasso_world = PackedVector2Array([world])
			_lasso_screen = PackedVector2Array([screen])
			_last_lasso_px = screen
			return DRAG_STARTED
		"polygon":
			if _poly_points.size() >= 3 \
					and world.distance_to(_poly_points[0]) < maxf(close_tol_m, 1.0):
				return POLY_CLOSED
			_poly_points.append(world)
			return POLY_POINT
		"path":
			# An OPEN polyline (a festival road): every click is a bend, it never
			# closes on its first vertex, and Enter finishes it (finish_polygon).
			_poly_points.append(world)
			return POLY_POINT
	return NONE


## Pointer motion. Returns true when the lasso actually took a sample, so the
## caller only redraws on a real change.
func motion(world: Vector2, screen: Vector2) -> bool:
	if not _dragging or mode != "lasso":
		return false
	if screen.distance_to(_last_lasso_px) < LASSO_SAMPLE_PX:
		return false
	_last_lasso_px = screen
	_lasso_world.append(world)
	_lasso_screen.append(screen)
	return true


## Live rubber band for the circle, driven from the hovered ground point.
func update_drag(world: Vector2) -> void:
	if not _dragging:
		return
	if mode == "circle":
		var radius := clampf(maxf(1.0, _anchor.distance_to(world)), 1.0, MAX_RADIUS_M)
		_preview = VegetationPaint.circle_polygon(_anchor, radius)


## Live preview of a three-click rectangle between clicks: the first side as
## a line, then the rectangle pulled out to the pointer.
func update_hover(world: Vector2) -> void:
	if mode != "rect" or _rect_pts.is_empty():
		return
	if _rect_pts.size() == 1:
		_preview = PackedVector2Array([_rect_pts[0], _clamp_side(_rect_pts[0], world)])
	else:
		var r := rect_from(_rect_pts[0], _rect_pts[1], world)
		_preview = r if not r.is_empty() else PackedVector2Array([_rect_pts[0], _rect_pts[1]])


## The finished rectangle after begin() returned RECT_DONE.
func finish_rect() -> PackedVector2Array:
	var out := _preview.duplicate() if _preview.size() == 4 else PackedVector2Array()
	_preview = PackedVector2Array()
	_rect_pts = PackedVector2Array()
	return out


func rect_points() -> PackedVector2Array:
	return _rect_pts


static func _clamp_side(a: Vector2, b: Vector2) -> Vector2:
	var d := b - a
	if d.length() > MAX_RADIUS_M * 2.0:
		return a + d.normalized() * MAX_RADIUS_M * 2.0
	return b


## The rectangle with side a -> b pulled out sideways as far as `c` lies from
## that side's line. Empty when it would be thinner than RECT_MIN_SIDE_M.
## Always wound the same way, whichever side of the line `c` is on.
static func rect_from(a: Vector2, b: Vector2, c: Vector2) -> PackedVector2Array:
	var side := b - a
	if side.length() < RECT_MIN_SIDE_M:
		return PackedVector2Array()
	var n := Vector2(-side.y, side.x).normalized()
	var d := clampf((c - a).dot(n), -MAX_RADIUS_M * 2.0, MAX_RADIUS_M * 2.0)
	if absf(d) < RECT_MIN_SIDE_M:
		return PackedVector2Array()
	var out := PackedVector2Array([a, b, b + n * d, a + n * d])
	if Geometry2D.is_polygon_clockwise(out):
		out.reverse()
	return out


## LMB release — returns the finished outline, or empty when the gesture does
## not complete on release (polygon needs an explicit close).
func release() -> PackedVector2Array:
	if not _dragging:
		return PackedVector2Array()
	_dragging = false
	var out := PackedVector2Array()
	if mode == "circle":
		out = _preview.duplicate()
		_preview = PackedVector2Array()
	elif mode == "lasso":
		out = _lasso_world.duplicate()
		_lasso_world = PackedVector2Array()
		_lasso_screen = PackedVector2Array()
	return out


## Enter / RMB / click-on-first-vertex closes a polygon.
func finish_polygon() -> PackedVector2Array:
	var out := _poly_points.duplicate()
	_poly_points = PackedVector2Array()
	return out


## Peel ONE gesture layer (Esc). True when something was actually cancelled.
func cancel() -> bool:
	if _dragging:
		_dragging = false
		_preview = PackedVector2Array()
		_lasso_world = PackedVector2Array()
		_lasso_screen = PackedVector2Array()
		return true
	if _poly_points.size() > 0:
		_poly_points = PackedVector2Array()
		return true
	if _rect_pts.size() > 0:
		# One corner back per press.
		_rect_pts.remove_at(_rect_pts.size() - 1)
		_preview = PackedVector2Array()
		return true
	return false


func preview_world() -> PackedVector2Array:
	return _preview


func lasso_screen() -> PackedVector2Array:
	return _lasso_screen


func poly_points() -> PackedVector2Array:
	return _poly_points


## Why an outline cannot be used, or "" when it is fine. Returning the REASON
## (not a bool) is what lets the toolbar say something useful in the status bar
## instead of silently ignoring a drawn shape.
static func rejection_reason(poly: PackedVector2Array) -> String:
	if poly.size() < 3:
		return "Selection too small — draw again"
	if VegetationPaint.polygon_area(poly) > MAX_AREA_M2:
		return "Area too large — shrink the selection"
	return ""


## Same for an open path (the "path" mode): "" when it can be a road.
static func path_rejection_reason(pts: PackedVector2Array) -> String:
	if pts.size() < 2:
		return "Road needs two points — click the far end"
	var total := 0.0
	for i in range(pts.size() - 1):
		total += pts[i].distance_to(pts[i + 1])
	if total > MAX_PATH_LEN_M:
		return "Road too long — split it into two"
	return ""
