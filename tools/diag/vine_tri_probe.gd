extends SceneTree
## Triangles per crop and form, near and far mesh (VineGrower detail).
func _init() -> void:
	for crop in VineCrops.ids():
		for form in (VineCrops.info(crop)["forms"] as Array):
			var spec := {"crop": crop, "form": form, "seed": 3}
			var t0 := Time.get_ticks_msec()
			var near := VineGrower.build(spec)
			var far := VineGrower.build(spec, VineTrellis.FAR_DETAIL)
			var st: Dictionary = near["stats"]
			var fs: Dictionary = far["stats"]
			print("%-13s %-10s near %6d far %6d (%3d%%)  leaves %4d/%4d fruit %d  %d ms" % [crop, form,
				int(st["tris"]), int(fs["tris"]), int(100.0 * float(fs["tris"]) / maxf(float(st["tris"]), 1.0)),
				int(st["leaves"]), int(fs["leaves"]), int(st["fruits"]), Time.get_ticks_msec() - t0])
	quit()
