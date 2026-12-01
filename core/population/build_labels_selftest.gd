extends SceneTree

## F-041 P1: build labels (BuildLabels) and their NpcDisplayPrefs keys.
##   Godot --headless --path . --script core/population/build_labels_selftest.gd
## Carries EXPECTED_CHECKS (a runtime error aborts a test function while PASS
## still prints).

const EXPECTED_CHECKS := 24

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_test_text()
	_test_overhead_rule()
	_test_registry()
	_test_ring()
	_test_prefs()
	if _checks != EXPECTED_CHECKS:
		_failures += 1
		print("  FAIL: ran %d checks, expected %d (a test function aborted?)" % [_checks, EXPECTED_CHECKS])
	if _failures == 0:
		print("BUILD LABELS SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("BUILD LABELS SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
	quit(1 if _failures > 0 else 0)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


func _test_text() -> void:
	_check("build badge", BuildLabels.badge_text(0.43, "deploy") == "43 %")
	_check("take-down badge", BuildLabels.badge_text(0.43, "packup") == "↓ 43 %")
	_check("breakdown is a take-down", BuildLabels.badge_text(0.5, "breakdown") == "↓ 50 %")
	_check("rounds to a whole percent", BuildLabels.badge_text(0.436, "build") == "44 %")
	_check("clamps high", BuildLabels.badge_text(1.7, "build") == "100 %")
	_check("clamps low", BuildLabels.badge_text(-0.2, "packup") == "↓ 0 %")
	_check("three modes", BuildLabels.modes() == ["full", "pct", "off"])
	_check("default is % only", BuildLabels.DEFAULT_MODE == "pct")
	_check("mode labels", BuildLabels.mode_label("full") == "Full" and BuildLabels.mode_label("pct") == "% only" and BuildLabels.mode_label("off") == "Off")


func _test_overhead_rule() -> void:
	_check("aim while a build is on", BuildLabels.effective_overhead("always", true, false) == "aim")
	_check("explicit choice kept during a build", BuildLabels.effective_overhead("always", true, true) == "always")
	_check("saved mode with no build", BuildLabels.effective_overhead("always", false, false) == "always")
	_check("explicit off stays off", BuildLabels.effective_overhead("off", true, true) == "off")


func _test_registry() -> void:
	BuildLabels.reset()
	_check("none active at first", not BuildLabels.any_active())
	var g0 := BuildLabels.generation()
	BuildLabels.set_active(7, true)
	BuildLabels.set_active(7, true)
	_check("a site registers once", BuildLabels.any_active() and BuildLabels.generation() == g0 + 1)
	BuildLabels.set_active(8, true)
	BuildLabels.set_active(7, false)
	_check("still active with one left", BuildLabels.any_active())
	BuildLabels.set_active(8, false)
	_check("none after both stop", not BuildLabels.any_active())


func _test_ring() -> void:
	var c := Color.WHITE
	var full := BuildLabels.ring_arrays(1.0, 0.014, 0.01, c, c, 40)
	var half := BuildLabels.ring_arrays(0.5, 0.014, 0.01, c, c, 40)
	var none := BuildLabels.ring_arrays(0.0, 0.014, 0.01, c, c, 40)
	_check("track only at 0 %", (none["verts"] as PackedVector3Array).size() == 160)
	_check("fill adds segments", (half["verts"] as PackedVector3Array).size() > 160 and (full["verts"] as PackedVector3Array).size() > (half["verts"] as PackedVector3Array).size())


func _test_prefs() -> void:
	var tmp := OS.get_temp_dir().path_join("build_labels_selftest_%d.cfg" % Time.get_ticks_usec())
	NpcDisplayPrefs.path_override = tmp
	NpcDisplayPrefs.reset_cache()
	_check("defaults: pct, not explicit", NpcDisplayPrefs.build_labels() == "pct" and not NpcDisplayPrefs.overhead_explicit())
	NpcDisplayPrefs.set_build_labels("full")
	NpcDisplayPrefs.set_overhead_explicit(true)
	NpcDisplayPrefs.reset_cache()
	_check("round trip", NpcDisplayPrefs.build_labels() == "full" and NpcDisplayPrefs.overhead_explicit())
	NpcDisplayPrefs.set_build_labels("bogus")
	_check("unknown mode falls back", NpcDisplayPrefs.build_labels() == "pct")
	NpcDisplayPrefs.set_overhead_explicit(false)
	NpcDisplayPrefs.set_overhead_mode("always")
	BuildLabels.reset()
	BuildLabels.set_active(1, true)
	_check("effective overhead is aim during a build", NpcDisplayPrefs.effective_overhead() == "aim")
	NpcDisplayPrefs.set_overhead_explicit(true)
	_check("explicit overhead wins", NpcDisplayPrefs.effective_overhead() == "always")
	BuildLabels.reset()
	NpcDisplayPrefs.path_override = ""
	NpcDisplayPrefs.reset_cache()
	DirAccess.remove_absolute(tmp)
