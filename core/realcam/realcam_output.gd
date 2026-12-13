class_name RealCamOutput
extends RefCounted

## A real camera's lens as it is drawn at an OUTPUT size (F-052, plan §1.4).
## Pure, static, autoload-free: the renderer, the climelapse export and its
## dialog all ask the same questions, and the selftest pins the answers.

## The record's lens at out_w x out_h. The same aspect (within 0.5 %) is
## CameraLens.scaled (the principal point keeps its place on the sensor); a
## different aspect FITS THE WIDTH (the horizontal field of view is kept, the
## picture is cropped or extended top and bottom about the sensor centre).
static func lens_for(rec: Dictionary, out_w: int, out_h: int) -> CameraLens:
	var lens := RealCameraRecord.lens_of(rec)
	var same := lens.scaled(out_w, out_h)
	if same != null:
		return same
	var sx := float(out_w) / float(maxi(lens.w, 1))
	var o := CameraLens.new()
	o.w = out_w
	o.h = out_h
	o.f = lens.f * sx
	o.cx = (lens.cx + 0.5) * sx - 0.5
	o.cy = (lens.cy + 0.5) * sx - 0.5 + (float(out_h) - float(lens.h) * sx) * 0.5
	o.fisheye = lens.fisheye
	o.k = lens.k.duplicate()
	o.near = lens.near
	o.far = lens.far
	return o


## true when the output has the record's own aspect (within 0.5 %).
static func aspect_matches(rec: Dictionary, out_w: int, out_h: int) -> bool:
	return RealCameraRecord.lens_of(rec).scaled(out_w, out_h) != null


## RealCamOverscan.plan for the record at an output size.
static func plan_for(rec: Dictionary, out_w: int, out_h: int, cap_px: int, density: float = 1.0) -> Dictionary:
	return RealCamOverscan.plan(lens_for(rec, out_w, out_h), cap_px, density)


## true when the record's vignette and colour are all at their neutral values.
static func is_neutral_look(rec: Dictionary) -> bool:
	var norm := RealCameraRecord.from_dict(rec)
	for v in (norm["vignette"] as Dictionary)["v"]:
		if absf(float(v)) > 1.0e-9:
			return false
	var col: Dictionary = norm["color"]
	return absf(float(col["exposure_ev"])) <= 1.0e-9 \
		and absf(float(col["wb_temp_k"]) - RealCamColor.REF_TEMP_K) <= 1.0e-6 \
		and absf(float(col["wb_tint"])) <= 1.0e-9 \
		and absf(float(col["saturation"]) - 1.0) <= 1.0e-9


## Whether the renderer needs the remap shader: any lens curve (F > 0), or a
## pinhole whose vignette or colour is set. A pinhole with a neutral look is
## the fast path: one viewport and a KEEP_WIDTH frustum camera, no shader.
static func uses_remap(rec: Dictionary) -> bool:
	if not RealCameraRecord.lens_of(rec).is_pinhole():
		return true
	# "Match exposure to the frame" moves the EV every frame: the shader has to be there.
	if RealCamExposure.enabled(rec):
		return true
	return not is_neutral_look(rec)
