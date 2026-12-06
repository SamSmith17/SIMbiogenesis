extends RefCounted

## The cloud shadow map (F-042 slices 6a / 6b) on a REAL world (sandbox, windowed):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/cloud_shadow_check.gd -Label cloud_shadow -Timeout 900
## It reads the map's texture back and checks, with forced decks (CloudDeck.preset): the map's mean
## against the deck's own mean shadow (cover x opacity x how much light its depth takes, +-0.1) with
## the sun overhead and under the real sun (6b: one cloud casts one shadow, so a lower sun no longer
## swells it), that the pattern moves by the drift (500 m = 16 texels),
## that a blank deck gives an all-clear map, that the globals carry a window and a strength at cloud
## detail 1 by day and strength 0 at cloud detail 0, under clear_sky_override and at night, and that
## Main's own dimmer stands down while the map applies; and IN THE WORLD, from a camera straight
## above, that the ground under one cell's shadow is darker with the map on than off while the
## three mirrored spots (which a flipped axis would darken) are not; and under fair cumulus that the
## map MOVES light (the picture's mean brightness stays, its light and dark spread apart and its
## bright tenth brightens). Prints one `cloud-shadow` line
## per assertion. Shots under user://screenshots/cloud_shadow/.
## It puts the clock, the cloud detail, the override and the forced deck back.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("cloud-shadow %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


## The map's R channel as a flat array of 0..1 (256 x 256), row 0 = north.
func _read(csm: CloudShadowMap) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var img := csm.viewport().get_texture().get_image()
	if img == null or img.is_empty():
		return out
	if img.is_compressed():
		img.decompress()
	var n := CloudShadowMath.TEX_PX
	out.resize(n * n)
	for z in n:
		for x in n:
			out[z * n + x] = img.get_pixel(x, z).r
	return out


func _mean(a: PackedFloat32Array) -> float:
	if a.is_empty():
		return NAN
	var s := 0.0
	for v in a:
		s += v
	return s / float(a.size())


## Mean |a(x + shift) - b(x)| over the columns both have.
func _diff(a: PackedFloat32Array, b: PackedFloat32Array, shift_x: int) -> float:
	var n := CloudShadowMath.TEX_PX
	var s := 0.0
	var cnt := 0
	for z in n:
		for x in n:
			var xa := x + shift_x
			if xa < 0 or xa >= n:
				continue
			s += absf(a[z * n + xa] - b[z * n + x])
			cnt += 1
	return s / float(maxi(cnt, 1))


func _shot(main: Node, name: String) -> Image:
	var img := main.get_viewport().get_texture().get_image()
	if img != null:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://screenshots/cloud_shadow"))
		img.save_png("user://screenshots/cloud_shadow/%s.png" % name)
	return img


## Mean LINEAR luminance of a box round a world point as the camera sees it (-1 when off screen).
func _lum_at(img: Image, cam: Camera3D, vp_size: Vector2, world: Vector3, half: int) -> float:
	if img == null or cam.is_position_behind(world):
		return -1.0
	var sp := cam.unproject_position(world) * Vector2(float(img.get_width()) / vp_size.x, float(img.get_height()) / vp_size.y)
	var cx := int(sp.x)
	var cy := int(sp.y)
	if cx - half < 0 or cy - half < 0 or cx + half >= img.get_width() or cy + half >= img.get_height():
		return -1.0
	var s := 0.0
	var n := 0
	for y in range(cy - half, cy + half + 1):
		for x in range(cx - half, cx + half + 1):
			s += img.get_pixel(x, y).srgb_to_linear().get_luminance()
			n += 1
	return s / float(n)


## {mean, sd, p10, p90} of a picture's LINEAR luminance (on a 96 x 54 copy).
func _stats(img: Image) -> Dictionary:
	if img == null or img.is_empty():
		return {}
	var small: Image = img.duplicate()
	small.resize(96, 54, Image.INTERPOLATE_BILINEAR)
	var v := PackedFloat32Array()
	for y in small.get_height():
		for x in small.get_width():
			v.append(small.get_pixel(x, y).srgb_to_linear().get_luminance())
	v.sort()
	var s := 0.0
	for f in v:
		s += f
	var mean := s / float(v.size())
	var q := 0.0
	for f in v:
		q += (f - mean) * (f - mean)
	return {"mean": mean, "sd": sqrt(q / float(v.size())), "p10": v[int(v.size() * 0.1)], "p90": v[int(v.size() * 0.9)]}


func _draw_deck(tree: SceneTree, csm: CloudShadowMap, drv: Node, deck: Dictionary) -> PackedFloat32Array:
	drv.call("force_deck", deck)
	await _frames(tree, 2)
	csm.redraw_now()
	await _frames(tree, 4)
	return _read(csm)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var csm := main.get_node_or_null("CloudShadowMap") as CloudShadowMap
	var drv: Node = main.get_node_or_null("CloudSky")
	_ok(csm != null and csm.viewport() != null, "CloudShadowMap exists under Main and has its viewport")
	_ok(drv != null and drv.has_method("pushed_uniforms"), "CloudSky hands out pushed_uniforms()")
	if csm == null or csm.viewport() == null or drv == null:
		return {"ok": false}

	var ts0 := float(main.get("time_scale"))
	var h0 := float(main.call("get_absolute_hours"))
	var clear0 := bool(main.get("clear_sky_override"))
	var det0 := int(main.get("cloud_detail"))
	var follow0 := bool(main.get("cloud_detail_follows_preset"))
	var en0 := bool(main.get("cloud_shadows_enabled"))
	var drift0: PackedVector2Array = (main.get("_cloud_drift_m") as PackedVector2Array).duplicate()
	main.set("time_scale", 0.0)
	main.set("clear_sky_override", false)
	main.set("cloud_shadows_enabled", true)
	main.call("set_cloud_detail", 1)
	main.set("day_time", 13.0)
	await _secs(tree, 0.6)
	var clock := main.get("clock") as CelestialClock
	var alt := rad_to_deg(asin(clampf(clock.get_sun_direction().y, -1.0, 1.0)))
	_ok(alt >= 8.0, "the sun is %.1f degrees up at 13:00 here (need 8 or more for the checks)" % alt)

	# 1. Active, with a window and a strength: the globals' content.
	await _secs(tree, 0.4)
	var st := csm.state()
	var par: Vector4 = st["params"]
	_ok(csm.is_active() and float(st["strength"]) > 0.0, "cloud detail 1 by day: active, strength %.2f" % float(st["strength"]))
	_ok(is_equal_approx(par.z, CloudShadowMath.WINDOW_M) and par.w > 0.0 and par.w <= 1.0,
		"cloud_shadow_params carries the %.0f m window and a strength: %s" % [CloudShadowMath.WINDOW_M, str(par)])
	_ok(float(main.call("_compute_cloud_shadow_factor")) == 1.0, "Main's own dimmer stands down (factor == 1.0) while the map is active")
	var tex := csm.texture()
	_ok(tex != null and tex.get_width() == CloudShadowMath.TEX_PX and tex.get_height() == CloudShadowMath.TEX_PX,
		"the map is %d x %d" % [CloudShadowMath.TEX_PX, CloudShadowMath.TEX_PX])

	# 2. The shadowed share follows the cover, for a few decks, with the sun overhead.
	csm.set_sun_override(Vector3.UP)
	await _secs(tree, 0.3)
	var means := {}
	for nm in ["fair_cu", "sc_overcast", "ns_rain"]:
		var deck := CloudDeck.preset(nm)
		# What the deck takes on average: cover x opacity x the light its depth blocks.
		var want := CloudShadowMath.mean_shadow(CloudDeck.to_uniforms(deck, 0.0))
		var img := await _draw_deck(tree, csm, drv, deck)
		var m := _mean(img)
		means[nm] = m
		_ok(not img.is_empty() and absf(m - want) <= 0.1, "%s: the map's mean %.3f vs the deck's mean shadow %.3f (+-0.1)" % [nm, m, want])
		var stn := csm.state()
		_ok(absf(float(stn["mean"]) - want) < 0.02 and float(stn["gain"]) >= 1.0 and float(stn["gain"]) <= CloudShadowMath.GAIN_MAX + 1e-4
			and absf(float(stn["gain"]) * (1.0 - float(stn["strength"]) * float(stn["mean"])) - 1.0) < 0.02,
			"%s: the readers' gain balances the mean (strength %.2f, mean %.2f, gain %.2f)" % [nm, float(stn["strength"]), float(stn["mean"]), float(stn["gain"])])
	_ok(float(means["ns_rain"]) > float(means["fair_cu"]) + 0.3, "a rain deck takes much more light than fair cumulus")
	# The real sun (lower): one cloud casts one shadow, so the share does not swell (6a: 0.38 -> 0.50).
	csm.set_sun_override(Vector3.ZERO)
	await _secs(tree, 0.3)
	var low := _mean(await _draw_deck(tree, csm, drv, CloudDeck.preset("fair_cu")))
	_ok(absf(low - float(means["fair_cu"])) < 0.06,
		"fair_cu under the real sun (%.0f degrees up): mean %.3f, as with the sun overhead (%.3f)" % [alt, low, float(means["fair_cu"])])

	# 3. A deck with towers: the discs of the cells show.
	var cb := await _draw_deck(tree, csm, drv, CloudDeck.preset("cb_anvil"))
	_ok(not cb.is_empty() and _mean(cb) > 0.01, "cb_anvil: the map holds shadow (mean %.3f)" % _mean(cb))

	# 4. The pattern moves by the drift: +500 m on the low etage = 16 texels east.
	var a := await _draw_deck(tree, csm, drv, CloudDeck.preset("fair_cu"))
	var dr: PackedVector2Array = (main.get("_cloud_drift_m") as PackedVector2Array).duplicate()
	dr[0] += Vector2(500.0, 0.0)
	main.set("_cloud_drift_m", dr)
	csm.redraw_now()
	await _frames(tree, 4)
	var b := _read(csm)
	var d_shift := _diff(b, a, 16)
	var d_stay := _diff(b, a, 0)
	_ok(d_shift < 0.02, "drift +500 m east: the new map at x + 16 texels equals the old at x (diff %.4f)" % d_shift)
	_ok(d_stay > 0.05 and d_stay > d_shift * 4.0, "...and the map did move (unshifted diff %.4f)" % d_stay)
	main.set("_cloud_drift_m", drift0)

	# 5. A blank deck is an all-clear map.
	drv.call("force_clear")
	await _frames(tree, 2)
	csm.redraw_now()
	await _frames(tree, 4)
	var clear_img := _read(csm)
	_ok(not clear_img.is_empty() and _mean(clear_img) == 0.0 and float(csm.state()["strength"]) > 0.0,
		"force_clear: the map is all clear (mean %.4f) while the strength stays up" % _mean(clear_img))
	drv.call("clear_forced")

	# 6. Strength 0 where the map does not apply.
	main.set("clear_sky_override", true)
	await _secs(tree, 0.5)
	_ok(not csm.is_active() and (csm.state()["params"] as Vector4).w == 0.0, "clear_sky_override: strength 0 and not active")
	main.set("clear_sky_override", false)
	await _secs(tree, 0.5)
	_ok(csm.is_active() and (csm.state()["params"] as Vector4).w > 0.0, "...and back again")
	main.call("set_cloud_detail", 0)
	await _secs(tree, 0.5)
	_ok(not csm.is_active() and (csm.state()["params"] as Vector4).w == 0.0, "cloud detail 0: strength 0 and not active (the old single dimmer stands)")
	main.call("set_cloud_detail", 1)
	await _secs(tree, 0.5)
	main.set("cloud_shadows_enabled", false)
	await _secs(tree, 0.5)
	_ok(not csm.is_active() and (csm.state()["params"] as Vector4).w == 0.0, "the player's cloud shadows off: strength 0")
	main.set("cloud_shadows_enabled", true)
	main.set("day_time", 1.0)
	await _secs(tree, 0.6)
	_ok((csm.state()["params"] as Vector4).w == 0.0, "at night: strength 0")
	main.set("day_time", 13.0)
	await _secs(tree, 0.6)
	_ok((csm.state()["params"] as Vector4).w > 0.0, "13:00 again: strength back")

	# 7. set_suspended (the GPU bench's cloud_shadow_off).
	csm.set_suspended(true)
	await _secs(tree, 0.4)
	_ok((csm.state()["params"] as Vector4).w == 0.0, "set_suspended(true): strength 0")
	csm.set_suspended(false)
	await _secs(tree, 0.4)
	_ok((csm.state()["params"] as Vector4).w > 0.0, "set_suspended(false): strength back")

	# 8. In the world: the ground darkens under a cell's shadow, and only there.
	await _world_test(main, tree, csm, drv)

	# Put back what was there.
	csm.set_sun_override(Vector3.ZERO)
	drv.call("clear_forced")
	main.set("clear_sky_override", clear0)
	main.set("cloud_shadows_enabled", en0)
	main.set("cloud_detail", det0)
	main.set("cloud_detail_follows_preset", follow0)
	main.call("_apply_cloud_detail")
	main.set("_cloud_drift_m", drift0)
	main.call("set_absolute_hours", h0)
	main.set("time_scale", ts0)
	await _frames(tree, 3)
	print("cloud-shadow: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}


## One convective cell 150 m east and 100 m south of the camera, the sun overhead for the map
## (so the shadow lies straight under the cell), seen from 300 m straight above. The spot under the
## cell must be darker with the map on than off; the spots mirrored in x, in z and in both must not
## (a reader that flips an axis would darken one of those).
func _world_test(main: Node, tree: SceneTree, csm: CloudShadowMap, drv: Node) -> void:
	var player := main.get_node_or_null("Player") as Node3D
	var p := player.global_position if player != null else Vector3.ZERO
	# The player's visual style flattens light and shade: measure under the realistic one.
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	var cam := Camera3D.new()
	cam.far = 6000.0
	cam.fov = 75.0
	main.add_child(cam)
	cam.global_transform = Transform3D(Basis.looking_at(Vector3.DOWN, Vector3.FORWARD), p + Vector3(0.0, 300.0, 0.0))
	main.call("push_camera_claim", "cloud_shadow_check", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	var deck := CloudDeck.blank()
	deck["cells"] = [{"x_m": p.x + 150.0, "z_m": p.z + 100.0, "base_m": 1500.0, "top_m": 5200.0, "radius_m": 160.0,
		"anvil_base_m": 0.0, "anvil_radius_m": 0.0, "maturity": 0.9, "genus": CloudDeck.Genus.TCU, "id": 1}]
	csm.set_sun_override(Vector3.UP)
	csm.set_suspended(false)
	drv.call("force_deck", deck)
	await _secs(tree, 0.5)
	csm.redraw_now()
	await _secs(tree, 1.5)
	var vp_size := main.get_viewport().get_visible_rect().size
	var on := _shot(main, "world_cell_on")
	csm.set_suspended(true)
	await _secs(tree, 1.5)
	var off := _shot(main, "world_cell_off")
	csm.set_suspended(false)
	var spots := {
		"under the cell": Vector3(p.x + 150.0, p.y, p.z + 100.0),
		"mirrored in x": Vector3(p.x - 150.0, p.y, p.z + 100.0),
		"mirrored in z": Vector3(p.x + 150.0, p.y, p.z - 100.0),
		"mirrored in both": Vector3(p.x - 150.0, p.y, p.z - 100.0),
	}
	var ratios := {}
	for nm in spots:
		# A wide box (about 70 m of ground): the patch is judged as a whole.
		var a := _lum_at(on, cam, vp_size, spots[nm], 80)
		var b := _lum_at(off, cam, vp_size, spots[nm], 80)
		if a < 0.0 or b <= 0.0001:
			_ok(false, "world: the spot %s is on screen (on %.3f, off %.3f)" % [nm, a, b])
			continue
		ratios[nm] = a / b
	var worst_other := 1.0
	for nm in ratios:
		if nm != "under the cell":
			worst_other = minf(worst_other, float(ratios[nm]))
			_ok(absf(float(ratios[nm]) - 1.0) < 0.015, "world: the spot %s is not shaded (%.3f of its brightness with the map off)" % [nm, float(ratios[nm])])
	# How MUCH it darkens depends on the ground: open ground and lit crowns by a fifth, a dark
	# conifer forest under haze by a few percent (the foliage shader dims its direct light only).
	# What is asserted is that it darkens, there and nowhere else.
	if ratios.has("under the cell"):
		var r := float(ratios["under the cell"])
		_ok(r < worst_other - 0.02, "world: the ground under the cell is darker with the map on (%.3f of its brightness with it off; the other spots %.3f)" % [r, worst_other])
	# Fair cumulus under the real sun, from the same camera, on and off: the map MOVES light.
	csm.set_sun_override(Vector3.ZERO)
	drv.call("force_deck", CloudDeck.preset("fair_cu"))
	await _secs(tree, 0.5)
	csm.redraw_now()
	await _secs(tree, 1.5)
	var cu_on := _shot(main, "world_fair_cu_on")
	var mimg := csm.viewport().get_texture().get_image()
	if mimg != null:
		mimg.save_png("user://screenshots/cloud_shadow/map_fair_cu.png")
	csm.set_suspended(true)
	await _secs(tree, 1.5)
	var cu_off := _shot(main, "world_fair_cu_off")
	csm.set_suspended(false)
	var s_on := _stats(cu_on)
	var s_off := _stats(cu_off)
	if not s_on.is_empty() and not s_off.is_empty():
		var mean_r := float(s_on["mean"]) / maxf(float(s_off["mean"]), 1e-5)
		_ok(mean_r > 0.8 and mean_r < 1.2, "fair cumulus: the picture's mean brightness stays (%.2f of it with the map off)" % mean_r)
		_ok(float(s_on["sd"]) > float(s_off["sd"]) * 1.08, "...its light and dark spread apart (spread %.4f against %.4f)" % [float(s_on["sd"]), float(s_off["sd"])])
		_ok(float(s_on["p90"]) > float(s_off["p90"]) * 1.03, "...and its bright tenth brightens (%.4f against %.4f)" % [float(s_on["p90"]), float(s_off["p90"])])
	# The plan's shot: the same day from a drone 300 m up, looking down the sun's way at 25 degrees.
	await _secs(tree, 0.5)
	var sd := (main.get("clock") as CelestialClock).get_sun_direction()
	var away := Vector3(-sd.x, 0.0, -sd.z).normalized() if Vector2(sd.x, sd.z).length() > 0.01 else Vector3.FORWARD
	var look_dir := (away * cos(deg_to_rad(25.0)) + Vector3.DOWN * sin(deg_to_rad(25.0))).normalized()
	cam.global_transform = Transform3D(Basis.looking_at(look_dir, Vector3.UP), p + Vector3(0.0, 300.0, 0.0))
	await _secs(tree, 1.5)
	_shot(main, "drone_fair_cu_on")
	csm.set_suspended(true)
	await _secs(tree, 1.5)
	_shot(main, "drone_fair_cu_off")
	csm.set_suspended(false)
	for nm in ["ac", "tcu", "cb_anvil"]:
		drv.call("force_deck", CloudDeck.preset(nm))
		await _secs(tree, 0.5)
		csm.redraw_now()
		await _secs(tree, 1.5)
		_shot(main, "drone_%s_on" % nm)
		var mi := csm.viewport().get_texture().get_image()
		if mi != null:
			mi.save_png("user://screenshots/cloud_shadow/map_%s.png" % nm)
	main.call("pop_camera_claim", "cloud_shadow_check")
	cam.queue_free()
	RenderStylePrefs.set_style(style0)
	for n in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	await _frames(tree, 3)
