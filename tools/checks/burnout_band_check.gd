extends RefCounted

## The burnout band reaches both tiers' bodies (F-041 P17a, sandbox):
##   tools\harness.ps1 -World walton -RunScript res://tools/checks/burnout_band_check.gd -Label burnout_band -Timeout 900
## Festival mode (light-tier camps + a full-tier camp), then morale pushed
## down by hand on four light-tier people and on full-tier agents:
## - the light tier's band lands in each one's crowd slot (origin.y unpacked
##   the way the shaders do), and a happy person's slot reads fine;
## - the full tier's band rides the dot to the avatar, whose pose machine goes
##   dejected and whose walk cadence takes the band's gait;
## - morale back up lifts the band (past the margin) in both tiers.
## Display only: no tank, position or roster is compared (the pins do that).
## P17b, the look:
## - an angry pair of friends standing together in a light-tier camp gets the
##   two shout pose codes in their slots, each facing the other;
## - a full-tier person's pose machine picks the band's own idle and walk
##   (arms crossed and a stomp when angry, the slump and drag when burnt out);
## - shots of one camp before and after it is worn down (a third tired, a
##   third angry, a third burnt out, by friend group): camp_before.png,
##   camp_dejected.png, camp_dejected_close.png under screenshots/<label>/.

const PREFIX := "burnout"

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("%s %s: %s" % [PREFIX, "PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _frames(tree: SceneTree, n: int) -> void:
	for i in n:
		await tree.process_frame


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	await _frames(tree, 60)
	var sgv: Node = ServiceLocator.graph()
	# The world's own ARRIVE / LEAVE events keep camps away; this check wants
	# everyone home.
	var sd: Object = sgv.call("site_deploy")
	if sd != null and sd.has_method("clear"):
		sd.call("clear")
	var loader: Node = main.find_child("TerrainLoader", true, false)
	if loader != null and loader.has_method("clear_vehicle_arrivals"):
		loader.call("clear_vehicle_arrivals")
	main.set("time_scale", 0.01)
	# Afternoon: a festival camp is out hanging round together (standing,
	# talking) — where a worn-down camp shows.
	main.set("day_time", 15.5)
	_clear_fog(main)
	main.call("open_festival_mode")
	for _i in 900:
		await tree.process_frame
		if bool(main.call("festival_mode_active")):
			break
	var bridge: Object = null
	var rend: Node = null
	for _j in 1800:
		await tree.process_frame
		bridge = sgv.call("npc_population_bridge")
		rend = sgv.call("crowd_renderer")
		if bridge != null and rend != null and not (bridge.call("light_cohorts") as Dictionary).is_empty() \
				and not (rend.get("_base") as Dictionary).is_empty():
			break
	print("%s: bridge %s, renderer %s, npcs %s, festival %s, active %s, engines %d, light %d, clock x%.0f" % [PREFIX,
		str(bridge != null), str(rend != null), str(sgv.call("npcs_enabled")), str(main.call("festival_mode_active")),
		str(bridge.call("active")) if bridge != null else "?",
		(bridge.get("_engines") as Dictionary).size() if bridge != null else -1,
		(bridge.call("light_cohorts") as Dictionary).size() if bridge != null else -1,
		float(main.get("time_scale")) * 3600.0])
	if bridge != null and bridge.has_method("away_camps"):
		print("%s: away camps %s" % [PREFIX, str(bridge.call("away_camps")).left(200)])
	_ok(bridge != null and rend != null, "a population bridge and a crowd renderer")
	if bridge == null or rend == null:
		return {"ok": false, "fails": _fails}

	# ---- the light tier -------------------------------------------------------
	var cohorts: Dictionary = bridge.call("light_cohorts")
	var iid := ""
	var c: CrowdCohort = null
	for k in cohorts:
		var cc: CrowdCohort = cohorts[k]
		if cc != null and cc.alive_count() >= 5 and (rend.get("_base") as Dictionary).has(k):
			iid = str(k)
			c = cc
			break
	_ok(c != null, "a light-tier camp with a crowd slot block (%s)" % iid)
	if c != null:
		var want := {0: [0.85, NpcBurnout.Band.OK], 1: [0.45, NpcBurnout.Band.TIRED],
			2: [0.25, NpcBurnout.Band.ANGRY], 3: [0.05, NpcBurnout.Band.BURNT]}
		var idx: Array = []
		for i in c.ids.size():
			if c.alive[i] != 0:
				idx.append(i)
			if idx.size() == 4:
				break
		for n in 4:
			var i: int = idx[n]
			c.morale[i] = float(want[n][0])
			c.needs[i * 6 + NpcAgent.NEEDS.find("sleep")] = 0.1
			c.blocked[i] = 0
			c.refresh_burnout(i)
		await _frames(tree, 20)
		var mm: MultiMesh = rend.get("_mm_fig")
		var base := int((rend.get("_base") as Dictionary)[iid])
		var all_ok := true
		var line := ""
		for n in 4:
			var i2: int = idx[n]
			var xf := mm.get_instance_transform(base + i2)
			var u := NpcBurnout.unpack_seed(xf.origin.y)
			line += " %s→%d" % [NpcBurnout.name_of(int(want[n][1])), int(u["band"])]
			if int(u["band"]) != int(want[n][1]) or absf(float(u["seed"]) - NpcHash.unit01(c.ids[i2], "pose")) > 1e-4:
				all_ok = false
		_ok(all_ok, "each light-tier person's slot carries their band and seed (%s)" % line)
		var i3: int = idx[2]
		c.morale[i3] = 0.9
		c.refresh_burnout(i3)
		await _frames(tree, 20)
		var u2 := NpcBurnout.unpack_seed(mm.get_instance_transform(base + i3).origin.y)
		_ok(int(u2["band"]) == NpcBurnout.Band.OK, "morale back up lifts the band in the slot")
		await _shout_pair(tree, main, c, mm, base)

	# ---- the full tier --------------------------------------------------------
	var host: Node = sgv.get("_npc_host")
	var avatars: Dictionary = host.get("_avatars") if host != null else {}
	var engines: Dictionary = bridge.get("_engines")
	var agent: NpcAgent = null
	var av: Node = null
	for k2 in engines:
		var eng: NpcPopulationEngine = engines[k2]
		if eng == null:
			continue
		for a in eng.agents:
			var ag: NpcAgent = a
			if avatars.has(ag.id) and is_instance_valid(avatars[ag.id]):
				agent = ag
				av = avatars[ag.id]
				break
		if agent != null:
			break
	_ok(agent != null, "a full-tier person with an avatar")
	if agent != null:
		agent.morale = 0.2
		agent.needs["sleep"] = 0.1
		agent.refresh_burnout()
		await _frames(tree, 30)
		var dot_band := -1
		for d in (bridge.call("agent_dots") as Array):
			if str((d as Dictionary).get("id", "")) == agent.id:
				dot_band = int((d as Dictionary).get("burnout", -1))
		_ok(dot_band == NpcBurnout.Band.ANGRY, "the dot carries the agent's band (%d)" % dot_band)
		_ok(int(av.get("_burnout")) == NpcBurnout.Band.ANGRY, "the avatar has the band (%s)" % str(av.get("_burnout")))
		var pm: NpcPoseMachine = av.get("_machine")
		_ok(pm != null and bool(pm.get("_sad")), "the avatar's pose machine is dejected")
		_ok(pm != null and str(pm.call("_idle_clip")) == NpcRig.CLIP_IDLE_ANGRY
			and (str(pm.call("_walk_clip")) == NpcRig.CLIP_WALK_ANGRY or bool(pm.get("_carrying")) or bool(pm.get("_leaving"))),
			"angry: arms crossed standing, a stomp walking (%s, %s)" % [str(pm.call("_idle_clip")), str(pm.call("_walk_clip"))])
		agent.morale = 0.05
		agent.refresh_burnout()
		await _frames(tree, 30)
		_ok(pm != null and str(pm.call("_idle_clip")) == NpcRig.CLIP_IDLE_BURNT
			and (str(pm.call("_walk_clip")) == NpcRig.CLIP_WALK_BURNT or bool(pm.get("_carrying")) or bool(pm.get("_leaving"))),
			"burnt out: the slump standing, the drag walking (%s, %s)" % [str(pm.call("_idle_clip")), str(pm.call("_walk_clip"))])
		agent.morale = 0.95
		agent.refresh_burnout()
		await _frames(tree, 30)
		_ok(int(av.get("_burnout")) == NpcBurnout.Band.OK and not bool(pm.get("_sad")), "morale back up: fine and not dejected")
	await _dejected_shots(tree, main, _harness, rend, bridge)
	print("%s: %s" % [PREFIX, "ALL PASS" if _fails.is_empty() else "%d FAILED" % _fails.size()])
	return {"ok": _fails.is_empty(), "fails": _fails}


## An angry pair of friends standing together in the light camp: the two
## shout codes in their slots, each facing the other.
func _shout_pair(tree: SceneTree, main: Node, c: CrowdCohort, mm: MultiMesh, base: int) -> void:
	var i := -1
	var j := -1
	for k in c.ids.size():
		if c.alive[k] == 0:
			continue
		var pk := int(c.call("_shout_partner", k))
		if pk > k and NpcBurnout.pair_shouts(c.ids[k], c.ids[pk]):
			i = k
			j = pk
			break
	_ok(i >= 0, "a light-tier pair of friends that would argue")
	if i < 0:
		return
	var now_h := float(main.call("get_absolute_hours"))
	var p := Vector2(c.bx[i], c.bz[i])
	for n in 2:
		var k2 := i if n == 0 else j
		var at := p + (Vector2(0.0, 0.0) if n == 0 else Vector2(1.6, 0.4))
		c.ax[k2] = at.x
		c.az[k2] = at.y
		c.bx[k2] = at.x
		c.bz[k2] = at.y
		c.state[k2] = CrowdCohort.S_DOING
		c.act[k2] = CrowdCohort.A_MINGLE
		c.vpose[k2] = CrowdCohort.VPOSE_STAND
		c.end_h[k2] = now_h + 5.0
		c.next_h[k2] = now_h + 5.0
		c.morale[k2] = 0.22
		c.needs[k2 * 6 + NpcAgent.NEEDS.find("sleep")] = 0.1
		c.blocked[k2] = 0
		c.refresh_burnout(k2)
		c._dirty[k2] = true
	await _frames(tree, 20)
	var codes: Array = []
	var yaws_ok := true
	for n in 2:
		var k3 := i if n == 0 else j
		var o := j if n == 0 else i
		var xf := mm.get_instance_transform(base + k3)
		codes.append(int(round(xf.origin.x)))
		var yaw := xf.basis.z.z
		if yaw > 500.0:
			yaw -= 1000.0
		var want := atan2(c.bx[o] - c.bx[k3], c.bz[o] - c.bz[k3])
		if absf(angle_difference(yaw, want)) > 0.05:
			yaws_ok = false
	_ok(codes.has(CrowdCohort.POSE_SHOUT) and codes.has(CrowdCohort.POSE_SHOUT_B),
		"the pair's slots carry the two shout codes (%s)" % str(codes))
	_ok(yaws_ok, "each of the pair faces the other")
	# One calming down ends it (the partner's slot is redrawn too).
	c.morale[j] = 0.9
	c.refresh_burnout(j)
	await _frames(tree, 20)
	var after := int(round(mm.get_instance_transform(base + i).origin.x))
	_ok(after != CrowdCohort.POSE_SHOUT and after != CrowdCohort.POSE_SHOUT_B,
		"the partner calming down ends the shout in BOTH slots (%d)" % after)


## The busiest spot of standing light-tier people, before and after their
## camps are worn down (friend group by friend group: tired, angry, burnt
## out in turn), from a check camera.
func _dejected_shots(tree: SceneTree, main: Node, harness: Node, rend: Node, bridge: Object) -> void:
	var cohorts: Dictionary = bridge.call("light_cohorts")
	var cells: Dictionary = {}   # Vector2i -> count of standing people
	for k in cohorts:
		var c: CrowdCohort = cohorts[k]
		if c == null:
			continue
		for i in c.ids.size():
			var pc := int(c.call("_pose_code_base", i))
			# Hanging out (not a queue): where a worn-down camp shows.
			if c.alive[i] != 0 and (pc == CrowdCohort.POSE_STAND or pc == CrowdCohort.POSE_TALK):
				var cell := Vector2i(floori(c.bx[i] / 10.0), floori(c.bz[i] / 10.0))
				cells[cell] = int(cells.get(cell, 0)) + 1
	var best := Vector2i.ZERO
	var best_n := -1
	for cell in cells:
		if int(cells[cell]) > best_n:
			best_n = int(cells[cell])
			best = cell
	_ok(best_n >= 4, "a spot with people standing together to shoot (%d)" % best_n)
	if best_n < 1:
		return
	var mid := Vector2((best.x + 0.5) * 10.0, (best.y + 0.5) * 10.0)
	var gy := TerrainSurfaceQuery.ground_height_at(main, mid.x, mid.y)
	var target := Vector3(mid.x, gy + 0.9, mid.y)
	var cam := Camera3D.new()
	cam.fov = 50.0
	main.add_child(cam)
	main.call("push_camera_claim", "burnout_check", {"camera_id": cam.get_instance_id()})
	cam.global_transform = ArrivalCamera.look(target + Vector3(11.0, 4.5, 11.0), target)
	await _frames(tree, 40)
	await _shoot(main, harness, "camp_before")
	var counts := [0, 0, 0, 0]
	var touched: Array = []
	for k in cohorts:
		var c: CrowdCohort = cohorts[k]
		if c == null:
			continue
		var near := false
		for i in c.ids.size():
			if c.alive[i] != 0 and Vector2(c.bx[i], c.bz[i]).distance_to(mid) < 40.0:
				near = true
				break
		if not near:
			continue
		touched.append(c)
		for i in c.ids.size():
			if c.alive[i] == 0:
				continue
			var g := int(NpcFriends.group_of(c.ids[i]).get("g", 0))
			var m: float = [0.42, 0.22, 0.06][g % 3]
			c.morale[i] = float(m)
			c.needs[i * 6 + NpcAgent.NEEDS.find("sleep")] = 0.1
			c.blocked[i] = 0
			counts[c.refresh_burnout(i)] += 1
			c._dirty[i] = true
	await _frames(tree, 40)
	var shouting := 0
	for c in touched:
		for i in (c as CrowdCohort).ids.size():
			if (c as CrowdCohort).alive[i] != 0 and (c as CrowdCohort).shout_side(i) > 0:
				shouting += 1
	print("%s: %d camps near the spot worn down: fine %d, tired %d, angry %d, burnt %d; %d shouting" % [PREFIX,
		touched.size(), counts[0], counts[1], counts[2], counts[3], shouting])
	await _shoot(main, harness, "camp_dejected")
	cam.global_transform = ArrivalCamera.look(target + Vector3(5.5, 2.2, 5.5), target - Vector3(0, 0.2, 0))
	await _frames(tree, 30)
	await _shoot(main, harness, "camp_dejected_close")
	cam.global_transform = ArrivalCamera.look(target + Vector3(-5.5, 2.2, 5.5), target - Vector3(0, 0.2, 0))
	await _frames(tree, 30)
	await _shoot(main, harness, "camp_dejected_close2")
	# The nearest shouting pair, side on.
	var pair_at := Vector2.INF
	var pair_dir := Vector2.ZERO
	var best_d := 1e9
	for c in touched:
		var cc := c as CrowdCohort
		for i in cc.ids.size():
			if cc.alive[i] == 0 or cc.shout_side(i) != 1:
				continue
			var j := int(cc.call("_shout_partner", i))
			var a := Vector2(cc.bx[i], cc.bz[i])
			var b := Vector2(cc.bx[j], cc.bz[j])
			var d := (a + b).distance_to(mid * 2.0) * 0.5
			if d < best_d:
				best_d = d
				pair_at = (a + b) * 0.5
				pair_dir = (b - a).normalized()
	_ok(pair_at.is_finite(), "a shouting pair to shoot")
	if pair_at.is_finite():
		var side := Vector2(-pair_dir.y, pair_dir.x)
		var py := TerrainSurfaceQuery.ground_height_at(main, pair_at.x, pair_at.y)
		var pt := Vector3(pair_at.x, py + 1.0, pair_at.y)
		cam.global_transform = ArrivalCamera.look(pt + Vector3(side.x * 4.5, 0.7, side.y * 4.5), pt)
		await _frames(tree, 30)
		await _shoot(main, harness, "shouting_pair")
	main.call("pop_camera_claim", "burnout_check")
	cam.queue_free()


func _shoot(main: Node, harness: Node, name: String) -> void:
	var shots := "user://screenshots/%s" % str(harness.get("_shots_label"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(shots))
	var hidden: Array = []
	for n in main.get_tree().root.find_children("*", "CanvasLayer", true, false):
		var cl := n as CanvasLayer
		if cl.visible:
			cl.visible = false
			hidden.append(cl)
	await main.get_tree().process_frame
	await main.get_tree().process_frame
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [shots, name])
	print("%s: shot %s" % [PREFIX, ProjectSettings.globalize_path("%s/%s.png" % [shots, name])])
	for cl in hidden:
		if is_instance_valid(cl):
			(cl as CanvasLayer).visible = true


func _clear_fog(main: Node) -> void:
	var mc := main.get_node_or_null("/root/Microclimate")
	if mc != null and mc.has_method("set_enabled"):
		mc.call("set_enabled", false)
	if main.has_method("set_fog_amount"):
		main.call("set_fog_amount", 0.0)
	if main.has_method("set_volumetric_fog_enabled"):
		main.call("set_volumetric_fog_enabled", false)
	if main.has_method("_apply_advanced_rendering_toggles"):
		main.call("_apply_advanced_rendering_toggles")
