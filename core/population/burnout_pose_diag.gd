extends SceneTree

## WINDOWED look check for the burnout bands (F-041 P17b; not a selftest — it
## needs a GPU and a pair of eyes): each band standing and walking, and an
## angry pair having it out, drawn by the crowd shader (top two rows) and by
## the stick figure (bottom two), from the SIDE and from three-quarters front.
## Columns: fine, tired, angry, burnt out (standing), the shouting pair, then
## the same four walking. Writes user://burnout_pose_grid.png — run with
## APPDATA at a scratch folder so user:// is not the player's.
##   godot --path . --windowed --resolution 1280x720 --script core/population/burnout_pose_diag.gd
##   (-- --t=<s> sets the shared clock: which side of the pair is speaking.)

const B := NpcBurnout.Band
## [label, crowd pose, band, kind] — kind "stand" | "walk" | "pair".
const COLS := [
	["fine", 0, 0, "stand"], ["tired", 0, 1, "stand"], ["angry", 0, 2, "stand"], ["burnt out", 0, 3, "stand"],
	["shouting pair", 21, 2, "pair"],
	["walk fine", 1, 0, "walk"], ["walk tired", 1, 1, "walk"], ["walk angry", 1, 2, "walk"], ["walk burnt", 1, 3, "walk"],
]
const STICK := [NpcRig.CLIP_IDLE, NpcRig.CLIP_IDLE_SAD, NpcRig.CLIP_IDLE_ANGRY, NpcRig.CLIP_IDLE_BURNT,
	NpcRig.CLIP_SHOUT, NpcRig.CLIP_WALK, NpcRig.CLIP_WALK_SAD, NpcRig.CLIP_WALK_ANGRY, NpcRig.CLIP_WALK_BURNT]
const PAIR_GAP := 0.75


func _initialize() -> void:
	_run()


func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % name):
			return a.substr(name.length() + 3)
	return def


func _run() -> void:
	await process_frame
	var t0 := float(_arg("t", "2.9"))
	var out := _arg("out", "user://burnout_pose_grid.png")
	var root3d := Node3D.new()
	root.add_child(root3d)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.6, 0.68, 0.8)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(1, 1, 1)
	e.ambient_light_energy = 1.0
	env.environment = e
	root3d.add_child(env)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.45, 0.4, 0.33)
	ground.material_override = gm
	root3d.add_child(ground)
	RenderingServer.global_shader_parameter_set("npc_night", 0.0)
	# Crowd figures at z = 0, stick figures at z = 40, 20 m apart, facing +Z.
	var slots: Array = []   # [pos a, pos b, pose, band, yaw_hint]
	for k in COLS.size():
		var x := float(k) * 20.0
		var band := int(COLS[k][2])
		match str(COLS[k][3]):
			"walk":
				slots.append([Vector3(x, 0, -1.0), Vector3(x, 0, 1.0), int(COLS[k][1]), band, 0.0])
			"pair":
				# Face to face along Z: one facing +Z, the other -Z.
				slots.append([Vector3(x, 0, -PAIR_GAP), Vector3(x, 0, -PAIR_GAP), CrowdCohort.POSE_SHOUT, band, 0.0])
				slots.append([Vector3(x, 0, PAIR_GAP), Vector3(x, 0, PAIR_GAP), CrowdCohort.POSE_SHOUT_B, band, PI])
			_:
				slots.append([Vector3(x, 0, 0), Vector3(x, 0, 0), int(COLS[k][1]), band, 0.0])
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = CrowdFigureMesh.mesh()
	mm.instance_count = slots.size()
	for k in slots.size():
		var sl: Array = slots[k]
		var seed := NpcBurnout.pack_seed(0.37 + 0.11 * float(k % 3), int(sl[3]))
		# t0 = -1 h, t1 = +1 h around t_rel 0: a walker is mid-segment.
		mm.set_instance_transform(k, Transform3D(sl[0], sl[1], Vector3(-1.0, 1.0, float(sl[4])),
			Vector3(float(sl[2]), seed, 0.0)))
		mm.set_instance_color(k, Color(Color.from_hsv(float(k) / 8.0, 0.45, 0.95), NpcPeak.pack_mood(0.2, NAN, 0.0)))
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	var fm := ShaderMaterial.new()
	fm.shader = load("res://core/population/crowd_figure.gdshader")
	fm.set_shader_parameter("t_rel", 0.0)
	mi.material_override = fm
	mi.custom_aabb = AABB(Vector3(-50, -5, -50), Vector3(300, 20, 200))
	root3d.add_child(mi)
	# Stick figures: [figure, clip, rate, flavor].
	var figs: Array = []
	for k in COLS.size():
		var x := float(k) * 20.0
		var band := int(COLS[k][2])
		var rate := NpcBurnout.gait(band) if str(COLS[k][3]) == "walk" else 1.0
		if str(COLS[k][3]) == "pair":
			for side in [1, 2]:
				var f := NpcSimpleFigure.new()
				root3d.add_child(f)
				f.setup("burn_diag_%d_%d" % [k, side], Color.from_hsv(float(k) / 8.0, 0.5, 0.95))
				f.position = Vector3(x, 0.0, 40.0 + (-PAIR_GAP if side == 1 else PAIR_GAP))
				f.rotation.y = 0.0 if side == 1 else PI
				figs.append([f, str(STICK[k]), rate, "shout" if side == 1 else "shout_b"])
		else:
			var f2 := NpcSimpleFigure.new()
			root3d.add_child(f2)
			f2.setup("burn_diag_%d" % k, Color.from_hsv(float(k) / 8.0, 0.5, 0.95))
			f2.position = Vector3(x, 0.0, 40.0)
			figs.append([f2, str(STICK[k]), rate, ""])
	var cam := Camera3D.new()
	root3d.add_child(cam)
	cam.fov = 40.0
	cam.make_current()
	var t := t0 - 2.0
	for i in 120:
		t += 1.0 / 60.0
		_step(figs, t)
		await process_frame
	var CW := int(_arg("cw", "220"))
	var CH := int(_arg("ch", "300"))
	var grid := Image.create(CW * COLS.size(), CH * 4, false, Image.FORMAT_RGBA8)
	var rows := [[0.0, Vector3(4.4, 0.9, 0.0)], [0.0, Vector3(2.6, 1.6, 3.4)],
		[40.0, Vector3(4.4, 0.9, 0.0)], [40.0, Vector3(2.6, 1.6, 3.4)]]
	for r in rows.size():
		for k in COLS.size():
			var target := Vector3(float(k) * 20.0, 0.8, float(rows[r][0]))
			cam.global_position = target + (rows[r][1] as Vector3)
			cam.look_at(target, Vector3.UP)
			for i in 3:
				t += 1.0 / 60.0
				_step(figs, t)
				await process_frame
			var img := root.get_texture().get_image()
			var w := img.get_width()
			var h := img.get_height()
			var cw := int(h * 0.73)
			var cell := img.get_region(Rect2i((w - cw) / 2, 0, cw, h))
			cell.resize(CW, CH)
			cell.convert(Image.FORMAT_RGBA8)
			grid.blit_rect(cell, Rect2i(0, 0, CW, CH), Vector2i(k * CW, r * CH))
	grid.save_png(out)
	var labels := PackedStringArray()
	for c in COLS:
		labels.append(str(c[0]))
	print("BurnoutPoseDiag: wrote %s — columns: %s; rows: crowd side, crowd 3/4, stick side, stick 3/4; shared clock t=%.2f (side 1 speaking %.2f, side 2 %.2f)"
		% [ProjectSettings.globalize_path(out), ", ".join(labels), t,
		NpcBurnout.shout_turn(t, 1), NpcBurnout.shout_turn(t, 2)])
	quit(0)


func _step(figs: Array, t: float) -> void:
	RenderingServer.global_shader_parameter_set("fx_time_npc", t)
	SimFxRate.reset(t)
	for e in figs:
		(e[0] as NpcSimpleFigure).pose(str(e[1]), float(e[2]), 1.0 / 60.0, str(e[3]))
