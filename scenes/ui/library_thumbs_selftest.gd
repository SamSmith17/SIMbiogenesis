extends SceneTree

## Each U-menu designer picture builds a node with something to frame, and the
## ones with a chosen subject actually carry that subject. Headless: no pixels.
## EXPECTED_CHECKS because a runtime error aborts the function while PASS prints.

const EXPECTED_CHECKS := 24
const Thumbs := preload("res://scenes/ui/library_thumbs.gd")

var checks := 0
var failed := 0


func _initialize() -> void:
	_run()
	print("library_thumbs_selftest: %d checks, %d failed — %s" % [
		checks, failed, "PASS" if failed == 0 and checks == EXPECTED_CHECKS else "FAIL"])
	quit(0 if failed == 0 and checks == EXPECTED_CHECKS else 1)


func _run() -> void:
	var built := {}
	for kind in Thumbs.KINDS:
		var node := Thumbs.build(kind)
		built[kind] = node
		var size := 0.0
		if node is Node3D:
			size = DesignGallery.model_aabb(node).size.length()
		_check(node is Node3D and size > 0.05, "%s draws (aabb %.2f)" % [kind, size])
	var house: Node3D = built["building_designer"]
	_check(DesignGallery.model_aabb(house).size.length() > 4.0, "the house is a house, not an icon")
	var wind: Node3D = built["windlab"]
	_check(wind.has_meta("thumb_center") and (wind.get_meta("thumb_center") as Vector3).y > 5.0
		and is_equal_approx(float(wind.get_meta("thumb_radius")), 0.95),
		"wind frames the Air30 rotor, not the mast")
	var pelton: Node3D = built["peltonlab"]
	_check(is_equal_approx(float(pelton.get_meta("thumb_yaw")), 258.0)
		and (pelton as PeltonLabBuilder).runner() != null,
		"pelton frames the wheel face, housing out of the way")
	var bed: Node = built["farmbotlab"]
	_check(_now_d(bed) >= 200.0, "GrowBots bed is mature (now_d %.0f)" % _now_d(bed))
	var router: Node = built["netlab"]
	_check(_find(router, "WifiMark") != null and _find(router, "Antenna") != null,
		"router has antennas and a wifi mark between them")
	var cube: Node3D = built["materials"]
	_check(_mesh_count(cube) == 6 and is_equal_approx(float(cube.get_meta("thumb_yaw")), 45.0),
		"materials cube has six faces, seen on the corner")
	var mud: Node = built["mud_building"]
	_check(_find(mud, "Walls") != null and _find(mud, "Printer") != null,
		"mud picture has the printed room and the gantry")
	var shade: Node = built["linkage_lab"]
	_check(str(shade.get_meta("thumb_label", "")).contains("SOAK 2026"),
		"linkage picture is the soak 2026 StarShade (%s)" % str(shade.get_meta("thumb_label", "")))
	var esp: Node = built["esplab"]
	_check(_find(esp, "Pinout") != null and _find(esp, "PinoutView") != null
		and _find(esp, "Stake") == null,
		"ESP picture is the pinout board, not the stake")
	for kind in built:
		var n: Variant = built[kind]
		if n is Node:
			(n as Node).free()


func _check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		print("FAIL ", msg)
	else:
		print("ok ", msg)


func _find(n: Node, want: String) -> Node:
	if str(n.name) == want:
		return n
	for c in n.get_children():
		var hit := _find(c, want)
		if hit != null:
			return hit
	return null


func _mesh_count(n: Node) -> int:
	var k := 1 if n is MeshInstance3D else 0
	for c in n.get_children():
		k += _mesh_count(c)
	return k


func _now_d(n: Node) -> float:
	if n is GeometryInstance3D:
		var mat := (n as GeometryInstance3D).material_override
		if mat is ShaderMaterial:
			var v: Variant = (mat as ShaderMaterial).get_shader_parameter("now_d")
			if v != null:
				return float(v)
	for c in n.get_children():
		var d := _now_d(c)
		if d >= 0.0:
			return d
	return -1.0
