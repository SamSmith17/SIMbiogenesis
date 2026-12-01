extends SceneTree

## Offline selftest for the feature tour (core/tour/).
##
## Run: Godot.exe.exe --headless --path . --script core/tour/tour_selftest.gd
##
## The tour is only as good as its stops' metadata — the title card, the
## "How to open" line in docs/FEATURES.md and the README gallery all read it —
## so every stop file is loaded the way the director loads it and checked:
## it extends TourStop, has a unique id, a title / summary / how / blurb, a
## known chapter and world, a sane budget and hour, and an `action` that
## exists in project.godot's [input] (a renamed action would otherwise print
## "Press " on the card with no key). It also pins the catalogue's filters
## and the key-label formatting.
##
## Checks scale with the number of stops, so the expected total is
## FIXED_CHECKS + PER_STOP_CHECKS × stops: a runtime error that aborts a test
## function leaves the count short and fails the suite even though PASS lines
## printed (the trap EXPECTED_CHECKS exists for elsewhere).

const FIXED_CHECKS := 41
const PER_STOP_CHECKS := 11

var _checks := 0
var _fails := 0


func _initialize() -> void:
	var stops := _test_stops()
	_test_select(stops)
	_test_labels()
	_test_template()
	_test_path()
	_test_clear_views()
	var expected := FIXED_CHECKS + PER_STOP_CHECKS * stops.size()
	_check(_checks + 1 == expected, "check count %d == expected %d" % [_checks + 1, expected])
	print("tour_selftest: %d checks, %d failed — %s" % [_checks, _fails, "PASS" if _fails == 0 else "FAIL"])
	quit(0 if _fails == 0 else 1)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("  FAIL: %s" % what)


func _test_stops() -> Array:
	var paths := TourCatalog.stop_paths()
	_check(paths.size() >= 20, "at least 20 stops found (%d)" % paths.size())
	var sorted := paths.duplicate()
	sorted.sort()
	_check(sorted == paths, "stop paths come back in file order")
	var ids := {}
	var stops: Array = []
	for p in paths:
		var s := TourCatalog.load_stop(p)
		_check(s != null, "%s loads as a TourStop" % p)
		if s == null:
			# Keep the count honest for the per-stop checks this stop skips.
			for _i in PER_STOP_CHECKS - 1:
				_check(false, "%s skipped" % p)
			continue
		stops.append(s)
		var stem := p.get_file().get_basename()
		_check(stem.ends_with("_" + s.id), "%s: id '%s' matches the file name" % [p, s.id])
		_check(not ids.has(s.id), "%s: id '%s' is unique" % [p, s.id])
		ids[s.id] = true
		_check(not s.title.is_empty() and not s.summary.is_empty(), "%s: title and summary set" % s.id)
		_check(s.how.size() >= 1 and not s.how[0].is_empty(), "%s: at least one 'how' step" % s.id)
		_check(s.blurb.length() >= 60, "%s: a docs blurb (%d chars)" % [s.id, s.blurb.length()])
		_check(s.chapter in TourStop.CHAPTERS, "%s: chapter '%s' is known" % [s.id, s.chapter])
		_check(HarnessRegistry.WORLD_ALIASES.has(s.world), "%s: world '%s' is a harness world" % [s.id, s.world])
		_check(s.budget_s >= 10.0 and s.budget_s <= 180.0, "%s: budget %.0f s in range" % [s.id, s.budget_s])
		_check(_is_iso_date(s.added) and (s.updated.is_empty() or (_is_iso_date(s.updated) and s.updated >= s.added)),
			"%s: added '%s' / updated '%s' are ISO dates, updated not before added" % [s.id, s.added, s.updated])
		var action_ok := s.action.is_empty() or ProjectSettings.has_setting("input/" + s.action)
		var has_way := not s.action.is_empty() or not s.button.is_empty()
		_check(action_ok and has_way and (is_nan(s.hour) or (s.hour >= 0.0 and s.hour <= 24.0)),
			"%s: action '%s' exists in [input], an action or button is named, hour valid" % [s.id, s.action])
	# Chapters appear in TourStop.CHAPTERS order through the file order.
	var last := -1
	var ordered := true
	for s0 in stops:
		var ci := TourStop.CHAPTERS.find((s0 as TourStop).chapter)
		if ci < last:
			ordered = false
		last = maxi(last, ci)
	_check(ordered, "file order keeps chapters together in CHAPTERS order")
	return stops


func _test_select(stops: Array) -> void:
	var all := TourCatalog.select(stops, PackedStringArray(), PackedStringArray(), "", false)
	var n_opt := stops.filter(func(s: TourStop) -> bool: return s.optional).size()
	_check(all.size() == stops.size() - n_opt, "default selection drops only optional stops")
	var with_opt := TourCatalog.select(stops, PackedStringArray(), PackedStringArray(), "", true)
	_check(with_opt.size() == stops.size(), "include_optional keeps everything")
	var first := stops[0] as TourStop
	var one := TourCatalog.select(stops, PackedStringArray([first.id.to_upper()]), PackedStringArray(), "", false)
	_check(one.size() == 1 and (one[0] as TourStop).id == first.id, "selecting by id (case-insensitive) picks one stop")
	var w := TourCatalog.select(stops, PackedStringArray(), PackedStringArray(), "walton", true)
	_check(w.all(func(s: TourStop) -> bool: return s.world == "walton"), "a world filter keeps that world only")
	var ch := TourCatalog.select(stops, PackedStringArray(), PackedStringArray(["systems"]), "", true)
	_check(not ch.is_empty() and ch.all(func(s: TourStop) -> bool: return s.chapter == "Systems"),
		"a chapter filter keeps that chapter only")
	var opt_named: Array = stops.filter(func(s: TourStop) -> bool: return s.optional)
	if opt_named.is_empty():
		_check(true, "no optional stop to name")
	else:
		var sel := TourCatalog.select(stops, PackedStringArray([(opt_named[0] as TourStop).id]), PackedStringArray(), "", false)
		_check(sel.size() == 1, "naming an optional stop selects it")
	# What's New: only stops dated on or after `since`.
	var probe: Array = []
	for d in ["2026-01-01", "2026-06-01", "2026-06-20"]:
		var p := TourStop.new()
		p.id = "p" + d
		p.added = d
		probe.append(p)
	probe[2].updated = "2026-09-01"
	var none := PackedStringArray()
	var recent := TourCatalog.select(probe, none, none, "", false, "2026-05-01")
	_check(recent.size() == 2, "since keeps stops added or updated on or after it (%d)" % recent.size())
	_check((recent[1] as TourStop).id == "p2026-06-20", "an `updated` date counts as new")
	var named := TourCatalog.select(probe, PackedStringArray(["p2026-01-01"]), none, "", false, "2026-05-01")
	_check(named.size() == 1, "naming an old stop selects it despite since")
	_check(TourCatalog.since_days("2026-11-27", 30) == "2026-10-28", "since_days counts back 30 days (%s)" % TourCatalog.since_days("2026-11-27", 30))
	var worlds := TourCatalog.worlds_of(stops)
	_check(worlds.size() >= 1 and worlds[0] == (stops[0] as TourStop).world, "worlds_of lists first-use order")


func _is_iso_date(d: String) -> bool:
	return d.length() == 10 and d[4] == "-" and d[7] == "-" and d.replace("-", "").is_valid_int()


func _test_labels() -> void:
	var k := InputEventKey.new()
	k.physical_keycode = KEY_G
	_check(HarnessInput.event_label(k) == "G", "a plain key reads 'G' (got '%s')" % HarnessInput.event_label(k))
	var ks := InputEventKey.new()
	ks.physical_keycode = KEY_T
	ks.shift_pressed = true
	_check(HarnessInput.event_label(ks) == "Shift+T", "a shifted key reads 'Shift+T'")
	var kf := InputEventKey.new()
	kf.keycode = KEY_F5
	_check(HarnessInput.event_label(kf) == "F5", "a keycode-only key still labels (F5)")
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_RIGHT
	_check(HarnessInput.event_label(mb) == "Right click", "a mouse button labels")
	var s := TourStop.new()
	s.action = ""
	s.button = "Site Report"
	var hints := TourContext.open_hints(s)
	_check(hints.size() == 1 and hints[0] == "Click Site Report", "a button-only stop hints 'Click Site Report'")
	_check(HarnessInput.action_label("definitely_not_an_action") == "", "an unknown action labels empty")


func _test_template() -> void:
	var t := load("%s/%s" % [TourCatalog.STOPS_DIR, TourCatalog.TEMPLATE_FILE]) as Script
	_check(t != null and t.new() is TourStop, "the template loads as a TourStop")
	var listed := false
	for p in TourCatalog.stop_paths():
		if p.get_file() == TourCatalog.TEMPLATE_FILE:
			listed = true
	_check(not listed, "the template is not a stop")


## TourPath: the camera's fly (ends exact, through every waypoint, even speed
## in the cruise, no overshoot past a sharp corner, the ease curve's shape).
func _test_path() -> void:
	var pts := PackedVector3Array([Vector3(0, 0, 0), Vector3(10, 0, 0), Vector3(10, 0, 2), Vector3(30, 5, 2)])
	_check(TourPath.at(pts, 0.0).is_equal_approx(pts[0]) and TourPath.at(pts, 3.0).is_equal_approx(pts[3]),
		"the path starts and ends on its end points")
	var through := true
	for i in pts.size():
		through = through and TourPath.at(pts, float(i)).distance_to(pts[i]) < 1e-4
	_check(through, "the path passes through every waypoint")
	# Centripetal: a short hop between long legs never loops past the corner.
	var max_x := -INF
	for k in 101:
		max_x = maxf(max_x, TourPath.at(pts, 1.0 + k / 100.0).x)
	_check(max_x < 10.6, "no overshoot round the tight corner (max x %.2f)" % max_x)
	var table := TourPath.arc_table(pts)
	var dd: PackedFloat64Array = table["d"]
	var total := dd[dd.size() - 1]
	_check(total > 32.0 and total < 40.0, "arc length is the path's length (%.1f m)" % total)
	# Even speed in the cruise: equal time steps cover equal distances.
	var steps := PackedFloat64Array()
	var prev := TourPath.at(pts, TourPath.param_at(table, total * TourPath.ease_trapezoid(0.3)))
	for k in range(1, 9):
		var u := 0.3 + 0.05 * k
		var p := TourPath.at(pts, TourPath.param_at(table, total * TourPath.ease_trapezoid(u)))
		steps.append(p.distance_to(prev))
		prev = p
	var lo := 1e9
	var hi := 0.0
	for d in steps:
		lo = minf(lo, d)
		hi = maxf(hi, d)
	_check(hi / maxf(lo, 1e-6) < 1.15, "constant speed in the cruise (step ratio %.2f)" % (hi / maxf(lo, 1e-6)))
	_check(is_zero_approx(TourPath.ease_trapezoid(0.0)) and is_equal_approx(TourPath.ease_trapezoid(1.0), 1.0),
		"the ease runs 0 → 1")
	_check(is_equal_approx(TourPath.ease_trapezoid(0.5), 0.5) and is_equal_approx(TourPath.ease_trapezoid(0.5, 0.5), 0.5),
		"the ease is symmetric")
	var mono := true
	var last := 0.0
	for k in 101:
		var e := TourPath.ease_trapezoid(k / 100.0, 0.25)
		mono = mono and e >= last - 1e-9
		last = e
	_check(mono and TourPath.ease_trapezoid(0.05) < 0.05, "the ease never goes back and starts slow")


## A stand-in for TerrainLoader: one tree (a vertical cylinder) and the calls the
## clear-view code makes. `everywhere` makes the whole map a wall of trees.
class FakeLoader extends Node:
	var tree_xz := Vector2(0.0, -10.0)
	var tree_r := 2.0
	var tree_h := 30.0
	var everywhere := false
	var hidden := false

	func veg_block_between(from: Vector3, to: Vector3) -> Dictionary:
		if hidden:
			return {}
		var n := 200
		var seg_len := from.distance_to(to)
		for i in n + 1:
			var p := from.lerp(to, float(i) / float(n))
			if everywhere or (Vector2(p.x, p.z).distance_to(tree_xz) < tree_r and p.y < tree_h):
				return {"t": seg_len * float(i) / float(n)}
		return {}

	func ground_height_at(_x: float, _z: float) -> float:
		return 0.0

	func set_vegetation_hidden_transient(h: bool) -> void:
		hidden = h


func _test_clear_views() -> void:
	var fl := FakeLoader.new()
	var ctx := TourContext.new()
	ctx.loader = fl
	var eye := Vector3(0.0, 2.0, 0.0)
	var look := Vector3(0.0, 2.0, -40.0)
	_check(not ctx.view_blocker(eye, look).is_empty(), "a tree on the line blocks the view")
	var off := ctx.clear_offset(eye, look)
	_check(off != Vector3.ZERO and ctx.view_blocker(eye + off, look).is_empty(),
		"clear_offset finds a position with a clear view (moved %.1f m)" % off.length())
	_check(ctx.clear_offset(Vector3(30.0, 2.0, 0.0), Vector3(30.0, 2.0, -40.0)) == Vector3.ZERO,
		"a view with no tree on it is not moved")
	fl.everywhere = true
	var none := ctx.clear_offset(eye, look)
	_check(none == Vector3.ZERO and not fl.hidden, "when nothing clears the view it is left alone by default")
	var st := TourStop.new()
	st.hide_trees_if_blocked = true
	ctx.stop = st
	ctx.clear_offset(eye, look)
	_check(fl.hidden and ctx.veg_hidden_by_tour, "a stop that asks gets the vegetation hidden")
	fl.everywhere = false
	fl.hidden = false
	ctx.veg_hidden_by_tour = false
	ctx.stop = null
	# Trees in the last stretch before the subject are its surroundings, not a blocker.
	fl.tree_xz = Vector2(0.0, -37.0)
	_check(ctx.view_blocker(eye, look).is_empty(), "a tree right at the subject does not count as foreground")
	fl.tree_xz = Vector2(0.0, -10.0)
	var offs := ctx.path_offsets(func(u: float) -> Array:
		return [Vector3(lerpf(-20.0, 20.0, u), 2.0, 0.0), Vector3(lerpf(-20.0, 20.0, u), 2.0, -40.0)], 20)
	_check(offs.size() == 21, "path_offsets samples n+1 points (%d)" % offs.size())
	_check(offs[10].length() > 0.0 and offs[0] == Vector3.ZERO, "only the blocked stretch of a path is moved")
	_check(TourContext.offset_at(offs, 0.5) == offs[10], "offset_at reads the sampled offset")
	_check(TourContext.offset_at(PackedVector3Array(), 0.5) == Vector3.ZERO, "no offsets means no move")
	fl.free()
