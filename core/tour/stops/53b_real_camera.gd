extends TourStop

## Real camera match (F-052 slice 3): the overlay workspace. The "photo" is the sim's own
## render of a hidden truth record (the camera turned a few degrees from where the
## workspace starts), written to a temporary PNG and loaded as the photo source, so the
## stop needs no real footage and no network. It shows Swipe (the wipe line sweeps across
## the two pictures), then Difference (black where they agree), then nudges the heading
## and pitch back by the hidden offset and the difference goes dark. Nothing is kept:
## Revert, then Close, and the temporary picture is deleted.

const PHOTO := "user://realcam_tour_photo.png"
## The hidden truth: how far the "photo" camera is turned from the workspace's start.
const TRUTH_DHEADING := 4.5
const TRUTH_DPITCH := 0.8

var _ws: Control = null


func _init() -> void:
	id = "real_camera"
	added = "2026-12-11"
	title = "Real camera match"
	chapter = "Labs"
	summary = "Lay a real photo over the sim and line the two cameras up."
	button = "Match a real camera…"
	how = PackedStringArray(["Open the timelapse export (or the camera path editor) and choose Match a real camera",
		"Pick a photo, a video or a live camera, then drag the picture to aim, Shift-drag to roll, wheel to zoom",
		"Swipe, Difference and Edges show what still disagrees"])
	world = "burningman"
	budget_s = 60.0
	hour = 14.0
	blurb = ("The overlay workspace puts a real photo, a video frame or a live webcam over the " +
		"sim's own picture of the same place, through the same lens. Swipe and Difference " +
		"show where the two cameras still disagree; dragging the picture turns the sim " +
		"camera, so the pixel under the pointer stays under it, until the horizon and the " +
		"landmarks line up. The clock follows the frame's own time, so the sun is where it was.")


func run(ctx: TourContext) -> void:
	var opened: Variant = ctx.main.call("open_realcam", {}) if ctx.main.has_method("open_realcam") else null
	_ws = opened as Control
	if not ctx.require(_ws != null and bool(_ws.call("is_open")), "the real camera workspace opened"):
		return
	await ctx.wait(1.2)
	var rc: Variant = _ws.call("renderer")
	if not ctx.require(rc != null and rc.call("texture") != null, "the workspace has a sim picture"):
		return
	var start: Dictionary = (_ws.call("record") as Dictionary).duplicate(true)
	# The photo: the sim from a camera turned by the hidden offset.
	var truth := start.duplicate(true)
	truth["pose"]["heading_deg"] = float(truth["pose"]["heading_deg"]) + TRUTH_DHEADING
	truth["pose"]["pitch_deg"] = float(truth["pose"]["pitch_deg"]) + TRUTH_DPITCH
	rc.call("set_record", truth)
	await ctx.frames(8)
	var tex: Texture2D = rc.call("texture")
	var img: Image = tex.get_image() if tex != null else null
	rc.call("set_record", start)
	if not ctx.require(img != null and not img.is_empty() and img.save_png(PHOTO) == OK, "the stand-in photo was written"):
		return
	_ws.call("set_source_kind", "photo")
	_ws.call("set_source_path", PHOTO)
	await ctx.wait(1.0)
	var view: Variant = _ws.call("view")
	if not ctx.require(view != null, "the overlay view exists"):
		return
	ctx.caption("A photo over the sim: the camera is a few degrees off", 3.0)
	_ws.call("set_blend_mode", 4)
	await ctx.wait(0.8)
	for s in 40:
		view.call("set_swipe", lerpf(0.1, 0.9, float(s) / 39.0))
		await ctx.frames(2)
	view.call("set_swipe", 0.5)
	ctx.caption("Swipe: sim on the left, the photo on the right", 3.0)
	await ctx.wait(2.0)
	await ctx.hero()
	_ws.call("set_blend_mode", 1)
	ctx.caption("Difference: black where the two agree", 3.0)
	await ctx.wait(2.5)
	# Nudge the heading and pitch back by the hidden offset: the difference goes dark.
	var head := _ws.call("control", "heading") as SpinBox
	var pitch := _ws.call("control", "pitch") as SpinBox
	if head != null and pitch != null:
		var h0 := float(start["pose"]["heading_deg"])
		var p0 := float(start["pose"]["pitch_deg"])
		ctx.caption("Nudge the heading and pitch: the difference fades", 3.5)
		for s in 30:
			var u := float(s + 1) / 30.0
			head.value = h0 + TRUTH_DHEADING * u
			pitch.value = p0 + TRUTH_DPITCH * u
			await ctx.frames(2)
		await ctx.wait(1.5)
		await ctx.hero()
	_ws.call("set_blend_mode", 0)
	await ctx.wait(0.5)


func teardown(_ctx: TourContext) -> void:
	if _ws != null and is_instance_valid(_ws):
		if bool(_ws.call("is_open")):
			_ws.call("revert")
			_ws.call("close")
	_ws = null
	if FileAccess.file_exists(PHOTO):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PHOTO))
