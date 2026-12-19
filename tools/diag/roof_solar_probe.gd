extends SceneTree
## Panels laid on a roof by the numbers (NOT a selftest): a 22 degree slope
## facing +Z (south), an outline on it, the count wanted against what fits.
##   Godot --headless --path . --script tools/diag/roof_solar_probe.gd


func _init() -> void:
	var sl := tan(deg_to_rad(22.0))
	var surf := func(p: Vector2) -> Dictionary:
		if absf(p.x) > 12.0 or p.y < -1.0 or p.y > 8.0:
			return {"ok": false}
		return {"ok": true, "y": 6.0 - sl * p.y, "normal": Vector3(0.0, 1.0, sl).normalized()}
	var poly := PackedVector2Array([Vector2(-10, 0.5), Vector2(10, 0.5), Vector2(10, 6.5), Vector2(-10, 6.5)])
	for want: int in [0, 43, 12]:
		var r := SolarArrayBuilder.plan_on_surface(poly, surf, {}, want)
		var xs: Array = r.get("xforms", [])
		print("want %d -> %d panels (fit %d) landscape %s tilt %.1f az %.0f" % [want, xs.size(), int(r.get("fit", 0)),
			str(r.get("landscape", false)), float(r.get("tilt_deg", 0.0)), float(r.get("azimuth_deg", 0.0))])
		if not xs.is_empty():
			var t: Transform3D = xs[0]
			print("  first at ", t.origin, " up ", t.basis.y, " det ", t.basis.determinant())
	print("off any roof: ", SolarArrayBuilder.plan_on_surface(poly, func(_p: Vector2) -> Dictionary: return {"ok": false}))
	quit(0)
