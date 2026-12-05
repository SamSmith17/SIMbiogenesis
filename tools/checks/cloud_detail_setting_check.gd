extends RefCounted

## Settings -> Lighting -> Cloud detail on a REAL world (sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/cloud_detail_setting_check.gd
## The tier follows the graphics preset the way MSAA does, an explicit tier
## survives preset changes, the sky material's cloud_detail uniform carries the
## tier, and a persist -> reload round trip keeps the choice. It restores the
## graphics quality, the tier and the follow flag it found.

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("cloud-check %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _settle(tree: SceneTree, frames: int) -> void:
	for _i in frames:
		await tree.process_frame


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var ssc: Node = main.get_node_or_null("/root/SimSettingsController")
	_ok(ssc != null, "SimSettingsController is up")
	if ssc == null:
		return {"ok": false}
	var q0: int = int(main.call("get_graphics_quality_level"))
	var det0: int = int(main.call("get_cloud_detail"))
	var follow0: bool = bool(main.call("get_cloud_detail_follows_preset"))
	await _settle(tree, 4)

	# 0. As loaded: the sky already carries the tier (pushed at load, not only
	# on the first preset change).
	var we0 = main.get("environment")
	var mat0: ShaderMaterial = null
	if we0 is WorldEnvironment and (we0 as WorldEnvironment).environment != null \
			and (we0 as WorldEnvironment).environment.sky != null:
		mat0 = (we0 as WorldEnvironment).environment.sky.sky_material as ShaderMaterial
	var loaded = mat0.get_shader_parameter("cloud_detail") if mat0 != null else null
	_ok(loaded != null and int(loaded) == det0,
		"as loaded: sky uniform %s == tier %d" % [str(loaded), det0])

	# 1. Follow: each preset moves the tier to that preset's value.
	ssc.call("apply_cloud_detail_follows_preset", true)
	for q in 4:
		ssc.call("apply_graphics_quality", float(q))
		await _settle(tree, 2)
		var want: int = int(RenderProfile.graphics_profile(q)["clouds"])
		_ok(int(main.call("get_cloud_detail")) == want, "follow: preset %d gives tier %d" % [q, want])

	# 2. Explicit tier: switching presets leaves it, and follow turns off.
	ssc.call("apply_cloud_detail", 1)
	for q in [0, 3]:
		ssc.call("apply_graphics_quality", float(q))
		await _settle(tree, 2)
		_ok(int(main.call("get_cloud_detail")) == 1, "explicit: preset %d leaves tier 1" % q)
	_ok(not bool(main.call("get_cloud_detail_follows_preset")), "explicit: follow is off")

	# 3. Follow again: the tier tracks the preset.
	ssc.call("apply_cloud_detail_follows_preset", true)
	ssc.call("apply_graphics_quality", 3.0)
	await _settle(tree, 2)
	_ok(int(main.call("get_cloud_detail")) == 3, "re-follow: Ultra gives tier 3")
	ssc.call("apply_graphics_quality", 0.0)
	await _settle(tree, 2)
	_ok(int(main.call("get_cloud_detail")) == 0, "re-follow: Low gives tier 0")

	# 4. The sky material carries the tier.
	ssc.call("apply_cloud_detail", 2)
	await _settle(tree, 2)
	var we = main.get("environment")
	var env: Environment = (we as WorldEnvironment).environment if we is WorldEnvironment else null
	var mat: ShaderMaterial = null
	if env != null and env.sky != null:
		mat = env.sky.sky_material as ShaderMaterial
	_ok(mat != null, "sky material exists")
	if mat != null:
		_ok(int(mat.get_shader_parameter("cloud_detail")) == 2,
			"sky material cloud_detail uniform == 2 (tier set to 2)")

	# 5. Persist and reload keep an explicit choice.
	ssc.call("apply_cloud_detail", 3)
	ssc.call("persist_settings")
	var cfg := ConfigFile.new()
	cfg.load("user://sim_settings.cfg")
	_ok(cfg.has_section_key("rendering_adv", "cloud_detail")
		and not bool(cfg.get_value("rendering_adv", "cloud_detail_follows_preset", true)),
		"saved: tier 3 with follow off")
	ssc.call("apply_cloud_detail_follows_preset", true)
	ssc.call("_load_persisted_settings")
	await _settle(tree, 2)
	_ok(int(main.call("get_cloud_detail")) == 3 and not bool(main.call("get_cloud_detail_follows_preset")),
		"reload keeps tier 3 explicit")

	# 6. The row on the Lighting page: on screen once its section is opened,
	# five choices, and picking one drives the tier.
	var tl: Control = main.get_node_or_null("UILayer/TimelineUI")
	var panel: Control = null
	if tl != null:
		tl.call("_on_settings_pressed")
		panel = tl.get("_settings_panel")
	await _settle(tree, 8)
	_ok(panel != null and panel.visible, "Settings opens")
	if panel != null and panel.visible:
		panel.call("open_page", "Lighting")
		await _settle(tree, 6)
		var row: OptionButton = panel.get("_cloud_detail")
		_ok(row != null and row.item_count == 5, "the Cloud detail row has five choices")
		if row != null:
			await panel.call("reveal_control", row)
			await _settle(tree, 6)
			var vr := Rect2(Vector2.ZERO, main.get_viewport().get_visible_rect().size)
			_ok(row.is_visible_in_tree() and vr.encloses(row.get_global_rect()),
				"the row is on screen (%s)" % str(row.get_global_rect()))
			_ok(row.selected == 3, "it shows the explicit tier (selected %d, want 3 = Towers+)" % row.selected)
			row.select(1)
			row.item_selected.emit(1)
			await _settle(tree, 2)
			_ok(int(main.call("get_cloud_detail")) == 1 and not bool(main.call("get_cloud_detail_follows_preset")),
				"picking Layered sets tier 1")
			row.select(4)
			row.item_selected.emit(4)
			await _settle(tree, 2)
			_ok(bool(main.call("get_cloud_detail_follows_preset")), "picking Preset's follows the preset again")
			var audit: Dictionary = UiAudit.run(main.get_viewport())
			_ok(int(audit.get("errors", 0)) == 0, "UiAudit on the opened section: %d errors" % int(audit.get("errors", 0)))
			DirAccess.make_dir_recursive_absolute("user://screenshots/cloud_detail")
			main.get_viewport().get_texture().get_image().save_png("user://screenshots/cloud_detail/lighting_cloud_detail.png")
		panel.call("close")
		await _settle(tree, 4)

	# Put back what was there.
	ssc.call("apply_graphics_quality", float(q0))
	if follow0:
		ssc.call("apply_cloud_detail_follows_preset", true)
	else:
		ssc.call("apply_cloud_detail", det0)
	await _settle(tree, 2)
	ssc.call("persist_settings")
	print("cloud-check: %d failure(s)" % _fails.size())
	return {"ok": _fails.is_empty(), "fails": _fails}
