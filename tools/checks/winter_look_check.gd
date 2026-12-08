extends RefCounted

## The LOOK of the winter and storm hazards (F-048 slice 1b, WinterLook) on a REAL world
## (sandbox, windowed):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/winter_look_check.gd -Label winter_look -Timeout 1800
## UI hidden, realistic style, the clock running at 1x. Each of blizzard, ice storm, cold
## snap, hail and thunderstorm is previewed (ExtremeWeather.force_hazard) at severity 0.4 and
## 1.0 at 14:00 and at 1.0 on a moonlit night, from eye level on open ground with a forest
## edge 50 m off and from over the canopy. It asserts:
##   - every shader the slice touched compiles;
##   - what Main publishes (the look, the light, the shadow ceiling) and what the particles do;
##   - blizzard: the sky is grey, not blue; the snow ground is the brightest ground of the
##     day; at full severity sky, horizon and distance are ONE value and nothing on the land
##     is lighter than the sky; at night the sky has no pattern and the snow is faintly lit;
##   - under a closed deck the sun's shadows are nearly gone, and come back after;
##   - a storm at 0.4 already has a closed, dark, not-blue sky;
##   - hail whitens the ground in patches and leaves the tree crowns as they were;
##   - snow and frost reach every crown (no tree stays in its autumn colours);
##   - frost lets the ground's green through;
##   - nothing moves while the sim is paused;
##   - a cold snap leaves the deck alone;
##   - after clearing, the frame is the frame before, within the scene's own noise;
##   - GPU ms, a full blizzard on against off, alternated six times.
## Prints one `winter-look` line per assertion. Shots under user://screenshots/winter_look/.
## It puts the clock, the style, the hazard, the wind and the camera back.
##
## A preview stands for 6 sim hours from when it is asked for: after a clock jump (day to
## night) it is asked for AGAIN, or the night is shot with no hazard at all.

const HAZARDS := ["blizzard", "ice_storm", "cold_snap", "hailstorm", "thunderstorm"]
const SHADERS := [
	"res://core/precip_particle.gdshader",
	"res://core/rain_streak.gdshader",
	"res://core/terrain/terrain_detail.gdshader",
	"res://core/terrain/building_roof.gdshader",
	"res://core/terrain/building_wall.gdshader",
	"res://vegetation/bark.gdshader",
	"res://vegetation/foliage.gdshader",
	"res://vegetation/leaf_canopy.gdshader",
	"res://vegetation/grass.gdshader",
	"res://vegetation/veg_impostor.gdshader",
	"res://core/env/ground_fog.gdshader",
	"res://core/env/sky.gdshader",
]
const GPU_PAIRS := 6
const GPU_BUDGET_MS := 1.0
## Seconds a preview needs to ease in (the director, the deck, the particles).
const SETTLE_S := 7.0
## The wind for every shot but the blizzard's (which blows its own).
const CALM_WIND := {"speed": 6.0, "gust": 8.0, "from_deg": 270.0}

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("winter-look %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _grab(main: Node) -> Image:
	return main.get_viewport().get_texture().get_image()


func _save(img: Image, name: String) -> void:
	if img == null:
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://screenshots/winter_look"))
	img.save_png("user://screenshots/winter_look/%s.png" % name)


func _place(cam: Camera3D, from: Vector3, to: Vector3) -> void:
	cam.global_transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)


func _small(img: Image) -> Image:
	var small := img.duplicate() as Image
	small.resize(96, 54, Image.INTERPOLATE_BILINEAR)
	return small


## Mean colour of a part of the frame (fractions of its size), 0..1 per channel.
func _mean(img: Image, x0: float, y0: float, x1: float, y1: float) -> Color:
	if img == null:
		return Color.BLACK
	var small := _small(img)
	var r := 0.0
	var g := 0.0
	var b := 0.0
	var n := 0
	for y in range(int(y0 * 54.0), int(y1 * 54.0)):
		for x in range(int(x0 * 96.0), int(x1 * 96.0)):
			var c := small.get_pixel(x, y)
			r += c.r
			g += c.g
			b += c.b
			n += 1
	n = maxi(n, 1)
	return Color(r / n, g / n, b / n)


## The sorted lumas of a part of the frame at 96 x 54 (flakes and drops average out).
func _lumas(img: Image, x0: float, y0: float, x1: float, y1: float) -> Array:
	var out: Array = []
	if img == null:
		return out
	var small := _small(img)
	for y in range(int(y0 * 54.0), int(y1 * 54.0)):
		for x in range(int(x0 * 96.0), int(x1 * 96.0)):
			out.append(_luma(small.get_pixel(x, y)))
	out.sort()
	return out


func _pct(sorted: Array, q: float) -> float:
	if sorted.is_empty():
		return 0.0
	return float(sorted[clampi(int(q * float(sorted.size() - 1)), 0, sorted.size() - 1)])


## Spread of the luma in a part of the frame (standard deviation).
func _spread(img: Image, x0: float, y0: float, x1: float, y1: float) -> float:
	var v := _lumas(img, x0, y0, x1, y1)
	if v.is_empty():
		return 0.0
	var m := 0.0
	for x: float in v:
		m += x
	m /= float(v.size())
	var s := 0.0
	for x: float in v:
		s += (x - m) * (x - m)
	return sqrt(s / float(v.size()))


## The most colourful of nx x ny cells of a part of the frame: its saturation.
func _max_cell_sat(img: Image, x0: float, y0: float, x1: float, y1: float, nx: int, ny: int) -> float:
	var best := 0.0
	for j in ny:
		for i in nx:
			var cx0 := lerpf(x0, x1, float(i) / float(nx))
			var cx1 := lerpf(x0, x1, float(i + 1) / float(nx))
			var cy0 := lerpf(y0, y1, float(j) / float(ny))
			var cy1 := lerpf(y0, y1, float(j + 1) / float(ny))
			var c := _mean(img, cx0, cy0, cx1, cy1)
			# A dark cell's colour is noise.
			if _luma(c) > 0.06:
				best = maxf(best, _sat(c))
	return best


func _luma(c: Color) -> float:
	return c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722


## How colourful: (max - min) / max.
func _sat(c: Color) -> float:
	var mx := maxf(c.r, maxf(c.g, c.b))
	return (mx - minf(c.r, minf(c.g, c.b))) / maxf(mx, 0.001)


## Mean difference between two frames, 0..255.
func _diff(a: Image, b: Image) -> float:
	if a == null or b == null:
		return 255.0
	var ia := a.duplicate() as Image
	var ib := b.duplicate() as Image
	ia.resize(240, 135, Image.INTERPOLATE_BILINEAR)
	ib.resize(240, 135, Image.INTERPOLATE_BILINEAR)
	ia.convert(Image.FORMAT_L8)
	ib.convert(Image.FORMAT_L8)
	var da := ia.get_data()
	var db := ib.get_data()
	var total := 0
	for i in da.size():
		total += absi(int(da[i]) - int(db[i]))
	return float(total) / float(maxi(da.size(), 1))


## Open ground looking at a stand of trees 50 m off (wind_look_check's rule, simplified).
func _open_view(loader: Node, p: Vector3) -> Dictionary:
	var best := {}
	var best_score := 0.0
	for ix in range(-8, 9):
		for iz in range(-8, 9):
			var x := p.x + ix * 25.0
			var z := p.z + iz * 25.0
			if int(loader.call("forest_trees_within", x, z, 12.0)) > 0:
				continue
			var near := int(loader.call("forest_trees_within", x, z, 35.0))
			if near > 3:
				continue
			var eye := Vector3(x, float(loader.call("ground_height_at", x, z)) + 1.7, z)
			for k in 12:
				var ang := TAU * float(k) / 12.0
				var t := Vector2(x, z) + Vector2(cos(ang), sin(ang)) * 50.0
				var trees := int(loader.call("forest_trees_within", t.x, t.y, 22.0))
				if trees < 6:
					continue
				var score := float(mini(trees, 40)) - float(near) * 2.0 - Vector2(ix, iz).length() * 0.3
				if score > best_score:
					best_score = score
					best = {"eye": eye, "target": t, "trees": trees, "near": near}
	return best


func _gpu_ms(tree: SceneTree, rid: RID, frames: int) -> float:
	var v: Array = []
	for i in frames:
		await tree.process_frame
		v.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	v.sort()
	return float(v[v.size() / 2])


func _deck_cover(sky: Node) -> float:
	if sky == null:
		return -1.0
	# The deck ON SCREEN, not the one the weather asks for: eased, it lagged the
	# target by 45 minutes of the clock and the first check passed on the target.
	var st: Dictionary = sky.call("state")
	var deck: Dictionary = st.get("deck", {})
	return float(deck.get("total_cover", -1.0))


## Cover of the nimbostratus sheet in the deck on screen (0 with none).
func _sheet_cover(sky: Node) -> float:
	if sky == null:
		return 0.0
	var st: Dictionary = sky.call("state")
	var deck: Dictionary = st.get("deck", {})
	var best := 0.0
	for l in deck.get("layers", []):
		if int((l as Dictionary).get("genus", 0)) == CloudDeck.Genus.NS:
			best = maxf(best, float((l as Dictionary).get("cover", 0.0)))
	return best


## Read after the frame is drawn: SolarUI writes it every frame and Main lowers it
## just before drawing, so mid-frame it still holds SolarUI's value.
func _shadow_opacity(main: Node) -> float:
	await RenderingServer.frame_post_draw
	var sun: Variant = main.get("sun")
	if sun is DirectionalLight3D:
		return (sun as DirectionalLight3D).shadow_opacity
	return -1.0


## A night within a month of `day_h` (an absolute hour at 14:00) with the sun well down
## and a bright moon high: the clock's own sun and moon say which. Moves the clock.
func _moon_night(main: Node, day_h: float) -> Dictionary:
	var clock: Variant = main.get("clock")
	var best := {"h": day_h + 9.0, "score": -1.0, "moon_alt": -90.0, "bright": 0.0}
	if clock == null:
		return best
	for d in 30:
		for off: float in [7.0, 9.0, 11.0]:
			var h := day_h + float(d) * 24.0 + off
			main.call("set_absolute_hours", h)
			var sun_y := float((clock.call("get_sun_direction") as Vector3).y)
			var moon_y := float((clock.call("get_moon_direction") as Vector3).y)
			var bright := float(clock.call("get_lunar_phase_brightness"))
			if sun_y > -0.3 or moon_y < 0.35:
				continue
			# The nearest such night wins unless a later one is much brighter.
			var score := moon_y * bright - 0.008 * float(d)
			if score > float(best["score"]):
				best = {"h": h, "score": score, "moon_alt": rad_to_deg(asin(clampf(moon_y, -1.0, 1.0))),
					"bright": bright, "days_on": d}
	main.call("set_absolute_hours", day_h)
	return best


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var xw: Node = main.get_node_or_null("/root/ExtremeWeather")
	var drv: Node = main.get_node_or_null("/root/VegetationWindDriver")
	var loader: Node = main.get_node_or_null("TerrainLoader")
	var sky: Node = main.get_node_or_null("CloudSky")
	var pv: Node = main.get_node_or_null("PrecipitationVfx")
	_ok(xw != null and xw.has_method("force_hazard"), "the hazard director can preview a hazard")
	_ok(main.has_method("winter_look_state"), "Main publishes the winter look")
	_ok(pv != null and pv.has_method("state"), "the precipitation node has a read-back")
	_ok(loader != null, "this is a TerrainLoader map")
	if xw == null or pv == null or loader == null or not main.has_method("winter_look_state"):
		return {"ok": false, "fails": _fails}

	# A shader that does not compile draws nothing and raises no script error.
	for path: String in SHADERS:
		var s := load(path) as Shader
		var n_par := RenderingServer.get_shader_parameter_list(s.get_rid()).size() if s != null else 0
		_ok(n_par > 3, "%s compiles (%d parameters)" % [path.get_file(), n_par])

	var ts0 := float(main.get("time_scale"))
	var h0 := float(main.call("get_absolute_hours"))
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	xw.call("clear_forced")
	if sky != null:
		sky.call("clear_forced")
	main.set("day_time", 14.0)
	main.set("time_scale", 1.0 / 3600.0)
	var day_h := float(main.call("get_absolute_hours"))
	var moon := _moon_night(main, day_h)
	var night_h := float(moon["h"])
	print("winter-look   the night shots: %.0f days on, moon %.0f degrees up, brightness %.2f" % [
		float(moon.get("days_on", 0)), float(moon["moon_alt"]), float(moon["bright"])])
	_ok(float(moon["score"]) > 0.0, "a moonlit night was found within a month")
	var can_wind := drv != null and drv.has_method("set_override")
	if can_wind:
		drv.call("set_override", CALM_WIND)

	var player := main.get_node_or_null("Player") as Node3D
	var p := player.global_position if player != null else Vector3.ZERO
	var view := _open_view(loader, p)
	_ok(not view.is_empty(), "an open spot looking at a forest edge was found near the player")
	var eye := p + Vector3(0.0, 1.7, 0.0)
	var target := Vector2(p.x, p.z - 50.0)
	if not view.is_empty():
		eye = view["eye"]
		target = view["target"]
	var centre := Vector3(target.x, float(loader.call("ground_height_at", target.x, target.y)), target.y)
	var eye_to := centre + Vector3(0.0, 9.0, 0.0)
	var drone := centre + Vector3(0.0, 45.0, 70.0)
	var drone_to := centre + Vector3(0.0, 6.0, -20.0)

	var cam := Camera3D.new()
	cam.far = 6000.0
	cam.fov = 60.0
	main.add_child(cam)
	main.call("push_camera_claim", "winter_look_check", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var vp_rid := main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp_rid, true)

	# The clear day before anything: twice, for the scene's own frame-to-frame noise.
	_place(cam, eye, eye_to)
	await _secs(tree, 3.0)
	var clear_a := _grab(main)
	await _secs(tree, 1.5)
	var clear_b := _grab(main)
	var noise := _diff(clear_a, clear_b)
	_save(clear_a, "clear_eye_day")
	var look0: Dictionary = main.call("winter_look_state")
	_ok(WinterLook.is_blank(look0), "with no hazard the look is blank (%s)" % str(look0))
	_ok(WinterLook.light_vec(look0, 1.0, 0.0) == Vector4(0.0, 0.0, 0.0, 1.0) and WinterLook.shadow_ceiling(look0) == 1.0,
		"with no hazard there is no extra light and no shadow ceiling")
	var st0: Dictionary = pv.call("state")
	_ok(not bool((st0["hail"] as Dictionary)["emitting"]) and not bool((st0["dust"] as Dictionary)["emitting"]),
		"with no hazard there is no hail and no diamond dust")
	var cover0 := _deck_cover(sky)
	var shadow0: float = await _shadow_opacity(main)
	var sky0 := _mean(clear_a, 0.2, 0.02, 0.8, 0.2)
	var ground0 := _mean(clear_a, 0.2, 0.78, 0.8, 0.98)
	var ground_spread0 := _spread(clear_a, 0.1, 0.72, 0.9, 0.98)
	print("winter-look   clear day: sky %s (sat %.2f), ground %s (luma %.3f, sat %.2f, spread %.3f), deck cover %.2f, shadow opacity %.2f, frame noise %.2f" % [
		str(sky0), _sat(sky0), str(ground0), _luma(ground0), _sat(ground0), ground_spread0, cover0, shadow0, noise])
	_place(cam, drone, drone_to)
	await _secs(tree, 1.0)
	var clear_canopy := _grab(main)
	_save(clear_canopy, "clear_canopy_day")
	var crown0 := _mean(clear_canopy, 0.25, 0.3, 0.75, 0.8)
	var crown_sat0 := _max_cell_sat(clear_canopy, 0.1, 0.2, 0.9, 0.9, 8, 6)
	print("winter-look   clear canopy: crowns %s (luma %.3f), most colourful part sat %.2f" % [
		str(crown0), _luma(crown0), crown_sat0])

	# The clear night, with the moon up: what a night looks like with no hazard.
	main.call("set_absolute_hours", night_h)
	_place(cam, eye, eye_to)
	await _secs(tree, 5.0)
	var clear_night := _grab(main)
	_save(clear_night, "clear_eye_night")
	var night_ground0 := _luma(_mean(clear_night, 0.2, 0.78, 0.8, 0.98))
	var night_sky_spread0 := _spread(clear_night, 0.02, 0.02, 0.2, 0.25)
	print("winter-look   clear night: ground luma %.4f, sky spread %.4f" % [night_ground0, night_sky_spread0])
	_place(cam, drone, drone_to)
	await _secs(tree, 1.0)
	_save(_grab(main), "clear_canopy_night")
	main.call("set_absolute_hours", day_h)
	await _secs(tree, 3.0)

	var canopy_by_tag := {}
	for id: String in HAZARDS:
		# A blizzard blows its own wind (the hazard's look floor); the rest share one.
		if can_wind:
			drv.call("set_override", {} if id == "blizzard" else CALM_WIND)
		for sev: float in [0.4, 1.0]:
			xw.call("force_hazard", id, sev, 6.0)
			_place(cam, eye, eye_to)
			await _secs(tree, SETTLE_S)
			var tag := "%s_%02d" % [id, int(sev * 10.0)]
			var look: Dictionary = main.call("winter_look_state")
			var st: Dictionary = pv.call("state")
			var img := _grab(main)
			_save(img, "%s_eye_day" % tag)
			var sky_c := _mean(img, 0.2, 0.02, 0.8, 0.2)
			var ground_c := _mean(img, 0.2, 0.78, 0.8, 0.98)
			var shadow_now: float = await _shadow_opacity(main)
			print("winter-look   %s: look %s" % [tag, str(look)])
			print("winter-look   %s: sky %s (sat %.2f, luma %.3f), ground %s (luma %.3f, sat %.2f, spread %.3f), deck cover %.2f, shadow opacity %.2f, particles %s" % [
				tag, str(sky_c), _sat(sky_c), _luma(sky_c), str(ground_c), _luma(ground_c), _sat(ground_c),
				_spread(img, 0.1, 0.72, 0.9, 0.98), _deck_cover(sky), shadow_now,
				str({"kind": st["kind"], "snow": (st["snow"] as Dictionary)["ratio"],
					"hail": (st["hail"] as Dictionary)["ratio"], "dust": (st["dust"] as Dictionary)["ratio"]})])
			_ok(not WinterLook.is_blank(look), "%s: the look reaches Main" % tag)
			if id != "cold_snap":
				# Under a closed deck the land is lit by the sky: no hard sun shadows.
				_ok(shadow_now >= 0.0 and shadow_now <= 0.25,
					"%s: the sun's shadows are nearly gone (opacity %.2f, %.2f before)" % [tag, shadow_now, shadow0])
				_ok(float(look.get("fill", 0.0)) > 0.1, "%s: the closed sky lights the land (fill %.2f)" % [
					tag, float(look.get("fill", 0.0))])
				_ok(_deck_cover(sky) > 0.8, "%s: the cloud deck on screen is closed already (%.2f)" % [tag, _deck_cover(sky)])
				_ok(sky == null or _sheet_cover(sky) > 0.8,
					"%s: it is a closed sheet on screen, not the day's own cloud type (%.2f)" % [tag, _sheet_cover(sky)])
			match id:
				"blizzard":
					_ok(float(look["snow"]) > 0.2 and bool((st["snow"] as Dictionary)["emitting"])
						and str(st["kind"]) == "snow", "%s: snow is falling and lying" % tag)
					_ok(bool((st["snow"] as Dictionary)["local_coords"]) == false,
						"%s: the flakes live in the world, not on the camera" % tag)
					var sl: Dictionary = (st["snow"] as Dictionary)["look"]
					_ok(float(sl.get("wind_eye_ms", 0.0)) > 5.0 and float(sl.get("slant_deg", 0.0)) > 75.0,
						"%s: the snow flies in the blizzard's wind (%.1f m/s at the eye, %.0f degrees off the vertical)" % [
							tag, float(sl.get("wind_eye_ms", 0.0)), float(sl.get("slant_deg", 0.0))])
					_ok(_luma(ground_c) > _luma(ground0) + 0.1 and _luma(ground_c) > 0.5,
						"%s: the snow ground is bright (%.3f against %.3f clear)" % [tag, _luma(ground_c), _luma(ground0)])
					_ok(_sat(sky_c) < 0.12, "%s: the sky is grey, not blue (sat %.2f)" % [tag, _sat(sky_c)])
					if sev < 1.0:
						_ok(_spread(img, 0.1, 0.72, 0.9, 0.98) < maxf(ground_spread0, 0.03) * 1.2,
							"%s: no hard shadows on the snow (spread %.3f against %.3f clear)" % [
								tag, _spread(img, 0.1, 0.72, 0.9, 0.98), ground_spread0])
					else:
						# A whiteout: the sky, the horizon and the distance are ONE value.
						var horizon := _luma(_mean(img, 0.1, 0.38, 0.9, 0.5))
						var land := _lumas(img, 0.0, 0.4, 1.0, 1.0)
						print("winter-look   %s: sky %.3f, horizon band %.3f, land 5 %% / 50 %% / 95 %% %.3f / %.3f / %.3f" % [
							tag, _luma(sky_c), horizon, _pct(land, 0.05), _pct(land, 0.5), _pct(land, 0.95)])
						_ok(_luma(sky_c) > 0.45, "%s: the sky is bright (luma %.3f)" % [tag, _luma(sky_c)])
						_ok(absf(horizon - _luma(sky_c)) < 0.04,
							"%s: the horizon is the sky's own value (%.3f against %.3f)" % [tag, horizon, _luma(sky_c)])
						_ok(_pct(land, 0.95) < _luma(sky_c) + 0.04,
							"%s: nothing on the land is lighter than the sky (%.3f against %.3f)" % [
								tag, _pct(land, 0.95), _luma(sky_c)])
						if int(view.get("near", 0)) > 0:
							_ok(_pct(land, 0.02) < _luma(sky_c) - 0.03,
								"%s: the nearest things are darker than the air (%.3f against %.3f)" % [
									tag, _pct(land, 0.02), _luma(sky_c)])
						_ok(main.get_node_or_null("SnowDrift") != null, "%s: the drift layer exists" % tag)
				"ice_storm":
					_ok(float(look["glaze"]) > 0.2 and str(st["kind"]) == "rain"
						and bool((st["rain"] as Dictionary)["emitting"]), "%s: freezing rain falls and glazes" % tag)
					_ok(float(look["snow"]) == 0.0 and _luma(ground_c) < _luma(ground0) + 0.12,
						"%s: glaze is not white paint (ground luma %.3f against %.3f)" % [tag, _luma(ground_c), _luma(ground0)])
					_ok(_luma(ground_c) > 0.06, "%s: the ground can be read (luma %.3f)" % [tag, _luma(ground_c)])
					if sev >= 1.0:
						# From eye height the ice mirrors a grey sky; the green still has to show.
						_ok(_sat(ground_c) > _sat(ground0) * 0.3,
							"%s: the ground keeps its colour under the ice (sat %.2f against %.2f)" % [
								tag, _sat(ground_c), _sat(ground0)])
				"cold_snap":
					_ok(float(look["frost"]) > 0.2 and str(look["deck"]) == "", "%s: frost under the day's own sky" % tag)
					_ok(absf(_deck_cover(sky) - cover0) < 0.05, "%s: the deck is the weather's (%.2f against %.2f)" % [
						tag, _deck_cover(sky), cover0])
					_ok(str(st["kind"]) == "none" or float(look["rain_mmh"]) == 0.0, "%s: nothing falls because of it" % tag)
					_ok(absf(shadow_now - shadow0) < 0.1, "%s: the sun's shadows are the day's (%.2f against %.2f)" % [
						tag, shadow_now, shadow0])
					# Frost on the ground is a veil over the grass: paler everywhere, still green.
					_ok(_luma(ground_c) > _luma(ground0) + 0.02, "%s: the ground is frosted (%.3f against %.3f)" % [
						tag, _luma(ground_c), _luma(ground0)])
					_ok(_sat(ground_c) > _sat(ground0) * (0.25 if sev < 1.0 else 0.15),
						"%s: the green shows through the frost (sat %.2f against %.2f)" % [tag, _sat(ground_c), _sat(ground0)])
				"hailstorm":
					_ok(float(look["hail"]) > 0.2 and bool((st["hail"] as Dictionary)["emitting"]),
						"%s: hailstones are falling (%s)" % [tag, str(st["hail"])])
					_ok(str(st["kind"]) == "rain", "%s: among rain" % tag)
				"thunderstorm":
					_ok(str(st["kind"]) == "rain" and bool((st["rain"] as Dictionary)["emitting"]), "%s: it rains" % tag)
			if id == "hailstorm" or id == "thunderstorm":
				# From the first: a closed, dark deck, not blue sky with fair-weather cloud.
				_ok(_sat(sky_c) < 0.22 and sky_c.b - sky_c.r < 0.1,
					"%s: the sky is not blue (sat %.2f, blue over red %.3f)" % [tag, _sat(sky_c), sky_c.b - sky_c.r])
				_ok(_luma(sky_c) < _luma(sky0) * 0.8 and _luma(sky_c) < 0.5,
					"%s: the sky is a dark deck (luma %.3f against %.3f clear)" % [tag, _luma(sky_c), _luma(sky0)])
				# Hail whitens its patches: the mean may reach the clear day's.
				_ok(_luma(ground_c) < _luma(ground0) * (1.15 if id == "hailstorm" else 1.0) and _luma(ground_c) > 0.035,
					"%s: the land is darker than a clear day and not night (%.3f against %.3f)" % [
						tag, _luma(ground_c), _luma(ground0)])
				if sev >= 1.0:
					_ok(_spread(img, 0.1, 0.02, 0.9, 0.3) > 0.006,
						"%s: the deck has shapes, it is not one flat tone (spread %.4f)" % [tag, _spread(img, 0.1, 0.02, 0.9, 0.3)])
			_place(cam, drone, drone_to)
			await _secs(tree, 1.2)
			var canopy := _grab(main)
			_save(canopy, "%s_canopy_day" % tag)
			var crown := _mean(canopy, 0.25, 0.3, 0.75, 0.8)
			var crown_sat := _max_cell_sat(canopy, 0.1, 0.2, 0.9, 0.9, 8, 6)
			# "top": a part of the frame with crowns and no ground between them.
			canopy_by_tag[tag] = {"crown": crown, "sat": crown_sat, "top": _mean(canopy, 0.52, 0.1, 0.72, 0.5)}
			print("winter-look   %s canopy: crowns %s (luma %.3f), most colourful part sat %.2f" % [
				tag, str(crown), _luma(crown), crown_sat])
			if id == "blizzard" and sev < 1.0:
				# Every crown takes snow: none stays in its autumn colours.
				_ok(crown_sat < maxf(crown_sat0 * 0.6, 0.12),
					"%s: every crown is under snow (most colourful part sat %.2f against %.2f clear)" % [
						tag, crown_sat, crown_sat0])
				_ok(_luma(crown) > _luma(crown0), "%s: the crowns are whiter (%.3f against %.3f)" % [
					tag, _luma(crown), _luma(crown0)])
			if id == "cold_snap" and sev >= 1.0:
				_ok(crown_sat < crown_sat0 * 0.85,
					"%s: every crown is frosted (most colourful part sat %.2f against %.2f clear)" % [
						tag, crown_sat, crown_sat0])

		# Paused: nothing moves (full severity is still on).
		if id == "blizzard" or id == "hailstorm":
			_place(cam, eye, eye_to)
			await _secs(tree, 1.0)
			main.set("time_scale", 0.0)
			await _secs(tree, 0.6)
			var ps: Dictionary = pv.call("state")
			var key := "snow" if id == "blizzard" else "hail"
			_ok(bool(ps["paused"]) and float((ps[key] as Dictionary)["speed_scale"]) == 0.0
				and float((ps["rain"] as Dictionary)["speed_scale"]) == 0.0,
				"%s paused: the particles' clocks stand still" % id)
			var f1 := _grab(main)
			await _secs(tree, 0.8)
			var f2 := _grab(main)
			main.set("time_scale", 1.0 / 3600.0)
			await _secs(tree, 0.8)
			var f3 := _grab(main)
			await _secs(tree, 0.8)
			var f4 := _grab(main)
			_ok(_diff(f1, f2) < _diff(f3, f4), "%s paused: the picture changes less than while running (%.2f against %.2f)" % [
				id, _diff(f1, f2), _diff(f3, f4)])

		# Night at full severity. The preview is asked for AGAIN after the clock jump:
		# it stands for 6 sim hours from when it was asked for.
		main.call("set_absolute_hours", night_h)
		xw.call("force_hazard", id, 1.0, 6.0)
		_place(cam, eye, eye_to)
		await _secs(tree, SETTLE_S)
		var night := _grab(main)
		_save(night, "%s_10_eye_night" % id)
		var night_look: Dictionary = main.call("winter_look_state")
		var whole := _mean(night, 0.0, 0.0, 1.0, 1.0)
		var night_ground := _luma(_mean(night, 0.2, 0.78, 0.8, 0.98))
		var night_sky_spread := _spread(night, 0.02, 0.02, 0.2, 0.25)
		print("winter-look   %s night: frame luma %.4f, ground luma %.4f (%.4f clear), sky spread %.4f (%.4f clear)" % [
			id, _luma(whole), night_ground, night_ground0, night_sky_spread, night_sky_spread0])
		_ok(not WinterLook.is_blank(night_look), "%s night: the hazard still stands at night" % id)
		if id == "blizzard":
			_ok(_luma(whole) < 0.22, "blizzard at night: the snow and the sky are dark (frame luma %.3f)" % _luma(whole))
			_ok(night_sky_spread < 0.012, "blizzard at night: the sky has no cloud pattern (spread %.4f)" % night_sky_spread)
			_ok(night_ground > night_ground0, "blizzard at night: the snow is lighter than bare ground (%.4f against %.4f)" % [
				night_ground, night_ground0])
			var ns: Dictionary = pv.call("state")
			_ok(bool((ns["snow"] as Dictionary)["emitting"]), "blizzard at night: the flakes still fly")
		_place(cam, drone, drone_to)
		await _secs(tree, 1.0)
		_save(_grab(main), "%s_10_canopy_night" % id)
		main.call("set_absolute_hours", day_h)
		xw.call("clear_forced")
		await _secs(tree, SETTLE_S)

	# Hail falls through a crown: against the same storm without hail the crowns are the same.
	if canopy_by_tag.has("hailstorm_10") and canopy_by_tag.has("thunderstorm_10"):
		var ch: Color = (canopy_by_tag["hailstorm_10"] as Dictionary)["top"]
		var ct: Color = (canopy_by_tag["thunderstorm_10"] as Dictionary)["top"]
		var rel := absf(_luma(ch) - _luma(ct)) / maxf(_luma(ct), 0.01)
		_ok(rel < 0.08, "hail leaves the tree crowns as they were (%.3f with hail, %.3f in the same storm without: %.0f %%)" % [
			_luma(ch), _luma(ct), rel * 100.0])

	# Cleared: the frame is the clear frame again, within the scene's own noise.
	if can_wind:
		drv.call("set_override", CALM_WIND)
	_place(cam, eye, eye_to)
	await _secs(tree, 4.0)
	var after := _grab(main)
	_save(after, "clear_eye_day_after")
	var back := _diff(clear_a, after)
	_ok(back < maxf(noise * 3.0, 2.5), "after clearing, the frame is the one before (%.2f against a noise of %.2f)" % [back, noise])
	var look_end: Dictionary = main.call("winter_look_state")
	var st_end: Dictionary = pv.call("state")
	_ok(WinterLook.is_blank(look_end) and not bool((st_end["hail"] as Dictionary)["emitting"]),
		"after clearing, the look is blank and no hail falls")
	_ok(sky == null or absf(_deck_cover(sky) - cover0) < 0.05, "after clearing, the deck is the weather's again")
	var shadow_end: float = await _shadow_opacity(main)
	_ok(absf(shadow_end - shadow0) < 0.1, "after clearing, the sun's shadows are back (%.2f against %.2f)" % [
		shadow_end, shadow0])

	# GPU: a full blizzard on against off from the eye view, alternated.
	var diffs: Array = []
	var on_ms: Array = []
	var off_ms: Array = []
	for k in GPU_PAIRS:
		xw.call("clear_forced")
		await _secs(tree, SETTLE_S)
		var a: float = await _gpu_ms(tree, vp_rid, 45)
		xw.call("force_hazard", "blizzard", 1.0, 6.0)
		await _secs(tree, SETTLE_S)
		var b: float = await _gpu_ms(tree, vp_rid, 45)
		off_ms.append(a)
		on_ms.append(b)
		diffs.append(b - a)
	xw.call("clear_forced")
	var sorted_d := diffs.duplicate()
	sorted_d.sort()
	on_ms.sort()
	off_ms.sort()
	var med := (float(sorted_d[GPU_PAIRS / 2 - 1]) + float(sorted_d[GPU_PAIRS / 2])) * 0.5
	_ok(med < GPU_BUDGET_MS, "GPU: a full blizzard costs %.2f ms (median of %d pairs; %.2f on against %.2f off; pairs %s)" % [
		med, GPU_PAIRS, float(on_ms[GPU_PAIRS / 2]), float(off_ms[GPU_PAIRS / 2]), str(diffs)])

	# Put back what was there.
	if can_wind:
		drv.call("set_override", {})
	RenderingServer.viewport_set_measure_render_time(vp_rid, false)
	main.call("pop_camera_claim", "winter_look_check")
	cam.queue_free()
	main.call("set_absolute_hours", h0)
	main.set("time_scale", ts0)
	RenderStylePrefs.set_style(style0)
	for n in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	await _secs(tree, SETTLE_S)
	_ok(WinterLook.is_blank(main.call("winter_look_state") as Dictionary), "everything handed back")
	print("winter-look: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
