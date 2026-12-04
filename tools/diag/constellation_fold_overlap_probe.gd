extends SceneTree
## Constellation: how far each hex's middle sits from its slot, and whether
## any two hexes overlap in plan, at the stowed, crew and deployed poses,
## with and without centre_fixed. Not a selftest.

func _initialize() -> void:
	var cfg: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://core/linkage/presets/ll_constellation.json"))
	for cf in [false, true]:
		var b := LinkageStructureBuilder.new()
		b.centre_fixed = cf
		var p := LinkageParams.new()
		p.from_config(cfg as Dictionary)
		b.set_params(p)
		var poses := {"stowed": maxf(LinkageKinematics.effective_min_fold_angle(p), LinkageKinematics.MIN_FOLD_ANGLE),
			"crew": LinkageStructureBuilder.crew_pose_angle(p), "deployed": b.closed_angle()}
		for name in ["stowed", "crew", "deployed"]:
			b.set_fold_angle(float(poses[name]))
			var fr: Dictionary = b._last_frame
			var boxes := {}
			for bm in fr.get("beams", []):
				var slot := int(bm.get("array_index", 0))
				var r: Rect2 = boxes.get(slot, Rect2())
				for c in bm["corners"]:
					var v := Vector2((c as Vector3).x, (c as Vector3).z) * 0.0254
					r = Rect2(v, Vector2.ZERO) if not boxes.has(slot) and r.size == Vector2.ZERO and r.position == Vector2.ZERO else r.expand(v)
				boxes[slot] = r
			var keys := boxes.keys()
			var worst := 0.0
			for i in keys.size():
				for j in range(i + 1, keys.size()):
					var a: Rect2 = boxes[keys[i]]
					var c2: Rect2 = boxes[keys[j]]
					# Overlap measured with inscribed circles (hexes): radius = min half side.
					var ra := minf(a.size.x, a.size.y) * 0.5
					var rb := minf(c2.size.x, c2.size.y) * 0.5
					var d := a.get_center().distance_to(c2.get_center())
					worst = maxf(worst, ra + rb - d)
			var mids := []
			for k in keys:
				mids.append("%s" % [(boxes[k] as Rect2).get_center().snapped(Vector2(0.01, 0.01))])
			print("centre_fixed=%s %s: %d copies, worst overlap of inscribed circles %.2f m, middles %s" % [cf, name, keys.size(), worst, " ".join(mids)])
		b.free()
	quit()
