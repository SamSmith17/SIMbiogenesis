extends RefCounted

## Wanders a kitchen at random with the Forward action held, without and with jumps, and
## counts how often the feet end up on something and the body inside something (sandbox):
##   tools\harness.ps1 -World <furnished house> -RunScript res://tools/diag/kitchen_wander_probe.gd -Label kitchen_wander -Timeout 300

const TRIALS := 16
const TICKS := 72


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var p := main.get_node("Player") as CharacterBody3D
	main.set("time_scale", 0.0)
	if bool(p.get("is_fpv_drone_mode")):
		p.call("toggle_remote_drone_view")
	for _i in 20:
		await tree.process_frame
	var hid := ""
	var best := 0
	for r: Dictionary in (main.get_node("TerrainLoader").call("placed_prop_records") as Array):
		if str(r.get("model_id", "")) == "parametric_building":
			var n := HouseSpaces.items(main, str(r["id"]), HouseSpaces.house_doc(main, str(r["id"]))).size()
			if n > best:
				best = n
				hid = str(r["id"])
	var doc := HouseSpaces.house_doc(main, hid)
	var xf := HouseSpaces.house_frame(main, PlacedPropService.get_prop_record(main, hid))
	var fy := HouseDoc.storey_y(doc, 0)
	var spots: Array = []
	for i in 80:
		for k in 80:
			var q := Vector2(-6.0 + 0.2 * i, -8.0 + 0.2 * k)
			if str(HouseRooms.room_at(doc, 0, q).get("type", "")) == "kitchen" and bool(p.call("_body_fits", xf * Vector3(q.x, fy + 0.05, q.y))):
				spots.append(q)
	print("wander: %d free kitchen spots" % spots.size())
	if spots.is_empty():
		return {"ok": false}
	var rng := RandomNumberGenerator.new()
	for jumps: bool in [false, true]:
		rng.seed = 7
		var up := 0
		var stuck := 0
		var top := 0.0
		for _t in TRIALS:
			var q: Vector2 = spots[rng.randi() % spots.size()]
			p.velocity = Vector3.ZERO
			p.global_position = xf * Vector3(q.x, fy + 0.05, q.y)
			Input.action_press("move_forward")
			for i in TICKS:
				if i % 18 == 0:
					p.rotation.y = rng.randf() * TAU
				if jumps and i % 24 == 6:
					Input.action_press("jump")
				elif jumps and i % 24 == 8:
					Input.action_release("jump")
				await tree.physics_frame
				top = maxf(top, (xf.affine_inverse() * p.global_position).y - fy)
			Input.action_release("move_forward")
			Input.action_release("jump")
			for _i in 30:
				await tree.physics_frame
			if (xf.affine_inverse() * p.global_position).y - fy > 0.5:
				up += 1
			if not bool(p.call("_body_fits", p.global_position)):
				var was := p.global_position   # really stuck: no way out in any direction
				Input.action_press("move_forward")
				for d in 4:
					p.rotation.y = TAU * 0.25 * d
					for _i in 45:
						await tree.physics_frame
				Input.action_release("move_forward")
				if p.global_position.distance_to(was) < 0.4:
					stuck += 1
				print("wander: inside something at %s, then %.2f m away" % [str(xf.affine_inverse() * was), p.global_position.distance_to(was)])
		print("wander %s: of %d, %d ended up on something, %d stuck inside something, highest %.2f m" % [
			"with jumps" if jumps else "walking", TRIALS, up, stuck, top])
	return {"ok": true}
