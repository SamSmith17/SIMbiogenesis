extends SceneTree
## ProjectionWarp (offline): the corner-pin homography (unit square corners
## land on the quad's corners, an interior point round-trips through the
## inverse, a parallelogram is affine, a perspective quad's centre is NOT the
## average of its corners), the layouts, quad validity, and the config: a v2
## round trip and a v1 file (absolute pixels, TL/TR/BL/BR) migrated to
## fractions — all against TEMP paths. F-049: Ctrl+Z / Ctrl+Y never match the
## plain-key shortcuts (POV warp on Z, the space dock on Y), Esc leaves a POV
## warp (first from calibrating, then the warp itself), and the source pins that
## keep those rules (exact matches in Main, no player look while flying the drone).
##   Godot --headless --path . --script scenes/ui/projection/projection_warp_selftest.gd

const EXPECTED_CHECKS := 33

var _checks := 0
var _fails := 0


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("  FAIL: ", what)


func _near(a: Vector2, b: Vector2, eps: float = 1e-4) -> bool:
	return a.distance_to(b) <= eps


func _key(code: Key, ctrl: bool = false) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.ctrl_pressed = ctrl
	e.pressed = true
	return e


## F-049: the plain-key shortcuts match exactly, so undo / redo never fire them.
func _test_f049_keys() -> void:
	_check(InputMap.has_action("toggle_pov_warp") and InputMap.has_action("space_edit"),
		"the POV warp and space dock actions exist")
	_check(_key(KEY_Z).is_action_pressed("toggle_pov_warp", false, true), "plain Z still toggles the POV warp")
	_check(not _key(KEY_Z, true).is_action_pressed("toggle_pov_warp", false, true), "Ctrl+Z does not match the POV warp exactly")
	_check(_key(KEY_Z, true).is_action_pressed("toggle_pov_warp"), "a loose match DOES take Ctrl+Z (why exact matters)")
	_check(not _key(KEY_Y, true).is_action_pressed("space_edit", false, true), "Ctrl+Y does not match the space dock exactly")
	var main_src := FileAccess.get_file_as_string("res://scenes/maps/main.gd")
	var a := main_src.find("func _unhandled_input( e : InputEvent ) -> void :")
	var b := main_src.find("func _setup_save_load_ui()", a)
	var body := main_src.substr(a, b - a) if a >= 0 and b > a else ""
	var re := RegEx.create_from_string("e\\.is_action_pressed\\( \"[a-z_]+\" \\)")
	_check(body != "" and re.search(body) == null, "every shortcut in Main._unhandled_input matches exactly")
	var tl_src := FileAccess.get_file_as_string("res://core/terrain/terrain_loader.gd")
	_check(tl_src.contains("is_action_pressed(\"space_edit\", false, true)"), "the space dock's Y matches exactly")
	var pl_src := FileAccess.get_file_as_string("res://scenes/gameplay/player.gd")
	var m := pl_src.find("func _handle_mouse_look(")
	var head := pl_src.substr(m, 400) if m >= 0 else ""
	_check(head.contains("if is_fpv_drone_mode:"), "the player's mouse look stands down while the drone flies")
	var ov_src := FileAccess.get_file_as_string("res://scenes/ui/projection/pov_warp_overlay.gd")
	_check(ov_src.contains("frame_pre_draw") and ov_src.contains("esc_leaves = true"),
		"the POV warp copies its camera just before drawing and leaves on Esc")


## F-049: Esc first ends calibrating, then turns a POV-style warp off.
func _test_f049_esc() -> ProjectionWarp:
	var w5 := ProjectionWarp.new()
	w5.config_path = OS.get_user_data_dir().path_join("pw_f049_missing.cfg")
	w5.quad_count = 4
	w5.toggle_key = false
	w5.esc_leaves = true
	w5.key_gate = func() -> bool: return w5.active
	get_root().add_child(w5)
	w5.setup(null)
	w5.set_active(true)
	_check(w5.active and w5.calibrating, "with nothing saved the warp opens on its handles")
	w5._unhandled_input(_key(KEY_ESCAPE))
	_check(w5.active and not w5.calibrating, "the first Esc ends calibrating")
	w5._unhandled_input(_key(KEY_ESCAPE))
	_check(not w5.active, "the second Esc turns the warp off")
	return w5


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var unit := PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
	# A projector keystone: wide at the top, narrow at the bottom.
	var keystone := PackedVector2Array([Vector2(100, 50), Vector2(1800, 80), Vector2(1500, 1000), Vector2(350, 980)])
	var h := ProjectionWarp.homography(keystone)
	var corners_ok := true
	for i in 4:
		corners_ok = corners_ok and _near(ProjectionWarp.apply(h, unit[i]), keystone[i], 1e-3)
	_check(corners_ok, "unit-square corners land on the keystone's corners")
	var inv := h.inverse()
	var p := Vector2(0.3, 0.7)
	_check(_near(ProjectionWarp.apply(inv, ProjectionWarp.apply(h, p)), p), "a point round-trips through the inverse")
	var centre := ProjectionWarp.apply(h, Vector2(0.5, 0.5))
	var avg := (keystone[0] + keystone[1] + keystone[2] + keystone[3]) * 0.25
	_check(centre.distance_to(avg) > 5.0, "perspective: the centre is not the corners' average (%.1f px off)" % centre.distance_to(avg))
	# The centre of a perspective quad IS where its diagonals cross.
	var cross: Variant = Geometry2D.line_intersects_line(keystone[0], keystone[2] - keystone[0], keystone[1], keystone[3] - keystone[1])
	_check(cross != null and _near(centre, cross as Vector2, 1e-2), "the centre is where the diagonals cross")
	var para := PackedVector2Array([Vector2(10, 10), Vector2(210, 30), Vector2(230, 130), Vector2(30, 110)])
	var hp := ProjectionWarp.homography(para)
	_check(is_zero_approx(hp.x.z) and is_zero_approx(hp.y.z), "a parallelogram is affine (no perspective terms)")
	_check(_near(ProjectionWarp.apply(hp, Vector2(0.5, 0.5)), Vector2(120, 70)), "affine centre is the average")
	var flat := PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(2, 0), Vector2(3, 0)])
	_check(is_zero_approx(ProjectionWarp.homography(flat).determinant()), "a collapsed quad has no homography")
	# The shader's product: a Basis is column-major like a GLSL mat3.
	var col := Basis(Vector3(1, 2, 3), Vector3(4, 5, 6), Vector3(7, 8, 9))
	_check(col * Vector3(1, 0, 0) == Vector3(1, 2, 3), "Basis * v takes the columns (the GLSL mat3 convention)")

	_check(ProjectionWarp.is_valid_quad(keystone), "the keystone is a valid quad")
	var bowtie := PackedVector2Array([Vector2(0, 0), Vector2(1, 1), Vector2(1, 0), Vector2(0, 1)])
	_check(not ProjectionWarp.is_valid_quad(bowtie), "a bow-tie is refused")
	_check(ProjectionWarp.source_region(2, 1) == Rect2(0.5, 0.0, 0.5, 1.0), "two quads: the right half")
	_check(ProjectionWarp.source_region(4, 2) == Rect2(0.0, 0.5, 0.5, 0.5), "four quads: bottom-left")
	var d4 := ProjectionWarp.default_quads(4)
	_check(d4.size() == 4 and (d4[3] as PackedVector2Array)[2] == Vector2(1, 1), "the default 2x2 layout ends at the corner")

	# Config: v2 round trip and the v1 migration.
	var tmp := OS.get_temp_dir().path_join("simbio_warp_selftest")
	DirAccess.make_dir_recursive_absolute(tmp)
	var w := ProjectionWarp.new()
	w.config_path = tmp.path_join("v2.cfg")
	w.quad_count = 2
	get_root().add_child(w)
	w.setup(null)
	_check(not w.has_saved(), "no file, nothing saved")
	w.set_corner(1, 2, Vector2(0.9, 0.8))
	w.set_corner(0, 0, Vector2(-3, 9))
	_check((w.quads()[0] as PackedVector2Array)[0] == Vector2(-0.5, 1.5), "a corner is clamped to half a screen past the edge")
	w.save_config()
	_check(w.has_saved(), "saved")
	var w2 := ProjectionWarp.new()
	w2.config_path = w.config_path
	w2.quad_count = 2
	get_root().add_child(w2)
	w2.setup(null)
	_check(_near((w2.quads()[1] as PackedVector2Array)[2], Vector2(0.9, 0.8)), "v2 round trip keeps the corner")
	var w3 := ProjectionWarp.new()
	w3.config_path = w.config_path
	w3.quad_count = 4
	get_root().add_child(w3)
	w3.setup(null)
	_check(not w3.has_saved(), "a file for another quad count is not applied")

	var v1 := ConfigFile.new()
	v1.set_value("warp", "version", 1)
	v1.set_value("warp", "canvas_size", Vector2(1920, 1080))
	v1.set_value("warp", "TL", PackedVector2Array([Vector2(10, 10), Vector2(954, 10), Vector2(954, 534), Vector2(10, 534)]))
	v1.set_value("warp", "TR", PackedVector2Array([Vector2(966, 20), Vector2(1910, 10), Vector2(1880, 534), Vector2(966, 534)]))
	var v1_path := tmp.path_join("v1.cfg")
	v1.save(v1_path)
	var w4 := ProjectionWarp.new()
	w4.config_path = tmp.path_join("missing.cfg")
	w4.quad_count = 2
	get_root().add_child(w4)
	w4.setup(null)
	w4.load_config(v1_path)
	_check(w4.has_saved(), "a v1 file is read through the legacy path")
	_check(_near((w4.quads()[1] as PackedVector2Array)[0], Vector2(966.0 / 1920.0, 20.0 / 1080.0)), "v1 pixels become fractions of the size they were saved at")
	w4.save_config()
	var back := ConfigFile.new()
	_check(back.load(w4.config_path) == OK and int(back.get_value("warp", "version", 0)) == 2, "saving writes the new file as v2")

	_test_f049_keys()
	var w5 := _test_f049_esc()

	for n in [w, w2, w3, w4, w5]:
		n.free()
	for f in ["v1.cfg", "v2.cfg", "missing.cfg"]:
		DirAccess.remove_absolute(tmp.path_join(f))
	DirAccess.remove_absolute(tmp)

	if _checks != EXPECTED_CHECKS:
		_fails += 1
		print("  FAIL: ran %d checks, expected %d" % [_checks, EXPECTED_CHECKS])
	print("projection_warp_selftest: %s (%d checks, %d failed)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	quit(0 if _fails == 0 else 1)
