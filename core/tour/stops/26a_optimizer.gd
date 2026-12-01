extends TourStop


func _init() -> void:
	id = "optimizer"
	added = "2026-11-26"
	keep_ui = PackedStringArray(["hud"])
	title = "Optimizer"
	chapter = "Systems"
	summary = "Tries changes to your automations over the next days and keeps the ones that beat things as they are."
	how = PackedStringArray(["Click Optimizer on the timeline", "Press Start", "Keep in game, Decline or Test again"])
	action = ""
	button = "Optimizer"
	world = "mtvernon"
	budget_s = 80.0
	hour = 14.0
	blurb = ("The optimizer simulates the next days of the site as it is, finds the weak spots " +
		"(outages, wasted sun, blocked machines) and tries changed automations against them — " +
		"retuning your rules and testing new ones — in copies of the world. An idea is kept only if " +
		"it beats things as they are on average, is no worse in any test, and holds on last week's " +
		"weather too. Nothing changes in your world until you keep it, and that is one undo step.")


func run(ctx: TourContext) -> void:
	var loop: Node = ctx.main.call("optimizer") if ctx.main != null and ctx.main.has_method("optimizer") else null
	if not ctx.require(loop != null, "the optimizer exists"):
		return
	var dock: Variant = ctx.main.call("open_optimizer")
	if not ctx.require(dock != null, "the optimizer dock opened"):
		return
	var g: Dictionary = ctx.klass("OptimizerGoals").call("defaults")
	g["days"] = 1.0
	loop.call("set_goals", g)
	# The dream budget, as when the window is in the background.
	loop.set("gate_override", {"enabled": true, "frame_ms": 16.0, "modal_open": false,
		"focused": false, "player_idle_s": 999.0, "world_taken": ""})
	ctx.caption("Simulating the next day as it is, then trying changes", 3.5)
	loop.call("start")
	var waited := 0.0
	while waited < 45.0 and not ctx.cancelled and (loop.call("ideas_waiting") as Array).is_empty() \
			and str(loop.get("stage")) != "done":
		await ctx.wait(0.5)
		waited += 0.5
	ctx.caption("Weak spots, what it is trying, ideas waiting for you", 3.0)
	await ctx.wait(1.5)
	await ctx.hero()


func teardown(ctx: TourContext) -> void:
	var loop: Node = ctx.main.call("optimizer") if ctx.main != null and ctx.main.has_method("optimizer") else null
	if loop != null:
		loop.call("stop")
		loop.set("gate_override", null)
	var dock: Variant = ctx.main.get("_optimizer_dock") if ctx.main != null else null
	if dock != null and is_instance_valid(dock):
		(dock as Node).call("close")
