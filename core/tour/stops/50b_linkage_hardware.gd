extends TourStop

## The Linkage Lab's two deep tools: Hardware Detail (every joint's real
## stack of brackets, bolts, washers and spacers, seated on the frame) and the
## build-step player (cut, drill, place, fasten, played on the design itself).

const PRESET := "res://core/linkage/presets/ll_starshade_v1_soak_2026.json"

var _hw: Control = null


func _init() -> void:
	id = "linkage_hardware"
	added = "2026-11-28"
	title = "Joints and build steps"
	chapter = "Labs"
	summary = "Every joint's real hardware, then the build played step by step: cut, drill, place, fasten."
	how = PackedStringArray(["In the Linkage Lab, 🔩 opens Hardware Detail: tabs per joint, explode, click a part",
		"🎬 Steps opens the build sequence: play it, or click a step",
		"Save to design keeps the sequence with the structure"])
	button = "Linkage Lab → 🔩 / 🎬 Steps"
	world = "burningman"
	budget_s = 55.0
	hour = 14.0
	blurb = ("Hardware Detail shows each joint as it is built: the bracket, the bolt, the " +
		"washers and spacers in their real order, seated on every joint of the frame, " +
		"exploded to read the stack, each part editable along its own axis. The step " +
		"player runs the design's build sequence on the structure itself: beams cut at " +
		"the bench with the saw out, holes drilled where the bolts go, parts brought in " +
		"and fastened joint by joint.")


func run(ctx: TourContext) -> void:
	var f := FileAccess.open(PRESET, FileAccess.READ)
	var cfg: Variant = JSON.parse_string(f.get_as_text()) if f != null else null
	if not ctx.require(cfg is Dictionary, "the SOAK StarShade preset loads"):
		return
	ctx.main.call("open_linkage_lab", cfg)
	await ctx.wait(1.5)
	var lab: Control = ctx.main.get("linkage_lab_ui")
	if not ctx.require(lab != null and lab.visible, "the Linkage Lab opened"):
		return
	# --- the build steps ---
	var steps_btn := HarnessInput.find_button(lab, "Steps", true)
	if steps_btn != null:
		await ctx.click_at(HarnessInput.center_of(steps_btn))
	else:
		ctx.note("no Steps button found; opened through the Lab")
		lab.call("steps_panel").call("open")
	await ctx.wait(0.6)
	var panel: Control = lab.call("steps_panel")
	var player: Variant = panel.call("player") if panel != null else null
	if not ctx.require(player != null and bool(player.get("active")), "the step player is running"):
		return
	var steps: Array = player.get("steps")
	for kind in ["cut", "drill", "place", "fasten"]:
		var i := _first(steps, kind)
		if i < 0:
			continue
		player.call("go_to", i)
		player.call("scrub", 0.45)
		ctx.caption(_say(kind), 2.6)
		await ctx.wait(2.6)
	var play_btn := panel.get("_play_btn") as Button
	if play_btn != null:
		await ctx.click_at(HarnessInput.center_of(play_btn))
		ctx.caption("Play runs the whole sequence", 2.5)
		await ctx.wait(3.0)
		await ctx.click_at(HarnessInput.center_of(play_btn))
	# --- Hardware Detail ---
	var p: Variant = lab.get("params")
	var lp: Object = null
	if p is Object and (p as Object).has_method("duplicate_params"):
		lp = (p as Object).call("duplicate_params")
	else:
		lp = ctx.klass("LinkageParams").new()
	var hw_klass := ctx.klass("LinkageHardware")
	lp.set("hardware_assemblies", hw_klass.call("ensure", lp.get("hardware_assemblies")))
	lp.set("show_hardware_full_detail", true)
	_hw = ctx.main.call("open_linkage_hardware_editor", lp)
	if not ctx.require(_hw != null, "Hardware Detail opened"):
		return
	await ctx.wait(1.0)
	ctx.caption("Every joint as it is built, seated on the frame", 3.0)
	await ctx.wait(3.0)
	for v in [0.25, 0.5, 0.75, 1.0]:
		_hw.call("_on_explode_changed", v)
		await ctx.wait(0.25)
	ctx.caption("Exploded: the stack's real order", 2.5)
	await ctx.wait(1.5)
	await ctx.hero()
	var asm: Dictionary = hw_klass.call("assembly", lp.get("hardware_assemblies"), "outerVBeam")
	for part in asm.get("parts", []):
		var d := part as Dictionary
		if str(d.get("type", "")) != "bracket":
			_hw.call("_select", str(d.get("id", "")), 0)
			break
	ctx.caption("Click a part: it slides along its own axis", 3.0)
	await ctx.wait(3.0)
	_hw.call("_on_explode_changed", 0.0)
	await ctx.wait(0.8)


func _first(steps: Array, kind: String) -> int:
	for i in steps.size():
		if str((steps[i] as Dictionary).get("kind", "")) == kind:
			return i
	return -1


func _say(kind: String) -> String:
	match kind:
		"cut":
			return "Cut: each beam to length at the bench"
		"drill":
			return "Drill: the holes go where the bolts will"
		"place":
			return "Place: parts brought in to their seats"
		_:
			return "Fasten: joint by joint"


func teardown(ctx: TourContext) -> void:
	if _hw != null and is_instance_valid(_hw) and _hw.has_method("close"):
		_hw.call("close")
	var lab: Variant = ctx.main.get("linkage_lab_ui")
	if lab != null and is_instance_valid(lab):
		var panel: Variant = (lab as Node).call("steps_panel")
		if panel is Node and (panel as Node).has_method("close"):
			(panel as Node).call("close")
		lab.call("close")
