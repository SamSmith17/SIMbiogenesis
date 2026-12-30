extends RefCounted

## The stars and the Milky Way are dimmed apart (WINDOWED, sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/star_layers_check.gd -Label star_layers
## Looks at the Milky Way in Cygnus on a new-moon night with each brightness
## turned alone. The glow is the 70th percentile pixel (the band fills half the
## frame, the stars under 1 %); the stars are what stands above it, read where
## the band is off or nearly so. Shots: screenshots\star_layers\.

const DIR := "user://screenshots/star_layers"
const LOOK := {
	"star_trails": 0.0, "stars_twinkle": 0.0, "stars_point_size": 0.0, "stars_saturation": 1.5,
	"stars_wash": 0.05, "stars_background_cut": 0.015, "stars_contrast": 1.0, "stars_glow": 0.0,
}

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("star-layers %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _measure(img: Image) -> Dictionary:
	img.convert(Image.FORMAT_RGB8)
	var px := img.get_data()
	var hist := PackedInt32Array()
	hist.resize(766)
	for i in range(0, px.size(), 3):
		hist[px[i] + px[i + 1] + px[i + 2]] += 1
	var n := px.size() / 3
	var seen := 0
	var med := -1
	for v in hist.size():
		seen += hist[v]
		if med < 0 and seen * 10 >= n * 7:
			med = v
	var light := 0.0
	var lit := 0
	for v in range(med + 45, hist.size()):
		light += hist[v] * (v - med)
		lit += hist[v]
	return {"glow": med / 3.0, "stars": light / 3.0 / n, "lit": lit}


func run(main: Node, harness: Node) -> Dictionary:
	var ss: Node = main.call("get_star_system")
	var tree := main.get_tree()
	DirAccess.make_dir_recursive_absolute(DIR)
	for c in tree.root.find_children("*", "CanvasLayer", true, false):
		(c as CanvasLayer).visible = false
	for k in LOOK:
		ss.set(k, LOOK[k])
	harness.call("_star_cap_set_night", main, 2026, 7, 14, 23.9)
	var cam := Camera3D.new()
	cam.fov = 55.0
	cam.far = 40000.0
	main.add_child(cam)
	cam.global_position = main.get_viewport().get_camera_3d().global_position + Vector3.UP * 80.0
	cam.make_current()
	await harness.call("_star_cap_settle", main)
	var basis := StarSkyMath.equatorial_to_world_basis(float(ss.get("current_lst")), float(main.get("latitude")))
	harness.call("_star_cap_aim", cam, basis * StarSkyMath.equatorial_vector(305.0, 40.0))
	var got := {}
	# name: [star brightness, Milky Way brightness]
	var cases := {"none": [0.0, 0.0], "stars": [1.0, 0.0], "stars_up": [4.0, 0.0],
		"mw": [0.0, 1.5], "mw_up": [0.0, 4.0], "stars_up_mw": [4.0, 1.5], "stars_up_mw_faint": [4.0, 0.1]}
	for id in cases:
		ss.set("stars_brightness", cases[id][0])
		ss.set("milkyway_gain", cases[id][1])
		await harness.call("_star_cap_settle", main)
		var img := cam.get_viewport().get_texture().get_image()
		img.save_png("%s/%s.png" % [DIR, id])
		got[id] = _measure(img)
		print("star-layers %-18s stars x%.1f, Milky Way x%.1f -> glow %.1f, starlight %.3f, %d lit pixels" % [
			id, cases[id][0], cases[id][1], got[id].glow, got[id].stars, got[id].lit])
	_ok(got.stars.lit > 200, "stars are drawn with the Milky Way at 0")
	_ok(got.stars_up.stars > got.stars.stars * 1.3, "brighter stars are brighter")
	_ok(absf(got.stars_up.glow - got.none.glow) <= 1.0, "4x the star brightness leaves the glow where it was")
	_ok(got.mw.glow > got.none.glow + 3.0, "the Milky Way is drawn with the stars at 0")
	_ok(got.mw_up.glow > got.mw.glow + 3.0, "a brighter Milky Way is brighter")
	_ok(absf(got.stars_up_mw.glow - got.mw.glow) <= 2.0, "the same Milky Way under no stars and under bright ones")
	_ok(got.stars_up_mw_faint.stars > got.stars_up.stars * 0.85, "bright stars stay bright over an almost invisible Milky Way")
	# A high full moon must not light the god rays' haze into a patch on the sky.
	main.set("god_rays_enabled", true)
	main.set("fog_amount", 0.0)
	ss.set("stars_brightness", 0.0)
	ss.set("milkyway_gain", 0.0)
	harness.call("_star_cap_set_night", main, 2026, 12, 24, 0.0)
	await harness.call("_star_cap_settle", main)
	var to_moon: Vector3 = (main.get("moon") as Node3D).global_basis.z
	harness.call("_star_cap_aim", cam, to_moon.rotated(to_moon.cross(Vector3.RIGHT).normalized(), deg_to_rad(12.0)))
	var env: Environment = main.get("environment").environment
	var glow := []
	for how in ["on", "lit_by_moon", "off"]:  # the middle one is the old fault, made on purpose
		if how == "lit_by_moon":
			main.set_process(false)
			(main.get("moon") as Light3D).light_volumetric_fog_energy = 1.0
		elif how == "off":
			main.set_process(true)
			main.set("god_rays_enabled", false)
			main.set("volumetric_fog_user_enabled", false)
		await harness.call("_star_cap_settle", main)
		await tree.create_timer(0.5).timeout
		var img := cam.get_viewport().get_texture().get_image()
		img.save_png("%s/moon_god_rays_%s.png" % [DIR, how])
		glow.append(_measure(img).glow)
		print("star-layers moon up %.2f, god rays %s (fog %s) -> glow %.1f" % [to_moon.y, how, env.volumetric_fog_enabled, glow[-1]])
	_ok(to_moon.y > 0.5, "the moon is high for the god rays test")
	_ok(glow[1] > glow[2] + 4.0, "the test sees a patch when the moon does light the haze")
	_ok(glow[0] <= glow[2] + 1.0, "god rays leave no patch of light on the night sky by the moon")
	cam.queue_free()
	return {"ok": _fails.is_empty(), "fails": _fails, "measured": got}
