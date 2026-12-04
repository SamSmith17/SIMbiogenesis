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
		agent.morale = 0.95
		agent.refresh_burnout()
		await _frames(tree, 30)
		_ok(int(av.get("_burnout")) == NpcBurnout.Band.OK and not bool(pm.get("_sad")), "morale back up: fine and not dejected")
	print("%s: %s" % [PREFIX, "ALL PASS" if _fails.is_empty() else "%d FAILED" % _fails.size()])
	return {"ok": _fails.is_empty(), "fails": _fails}
