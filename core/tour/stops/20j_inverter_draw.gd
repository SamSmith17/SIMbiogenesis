extends TourStop

## F-021 Phase 1: the inverter's own draw from the battery.


func _init() -> void:
	id = "inverter_draw"
	added = "2026-11-26"
	keep_ui = PackedStringArray(["hud", "timeline"])
	title = "What the inverter costs the battery"
	chapter = "Systems"
	summary = "The battery pays for AC divided by the inverter's efficiency, plus its idle draw."
	how = PackedStringArray(["Settings → Solar → Inverter (this world)",
		"Tick \"Count the inverter's own draw\"",
		"Untick \"Inverter on\" to save its idle draw when nothing needs AC"])
	button = "Settings → Solar"
	world = "mtvernon"
	budget_s = 40.0
	hour = 22.0
	blurb = ("An inverter takes more from the battery than it delivers: its idle draw " +
		"(tens of watts, around the clock while it is on) and a conversion loss that " +
		"grows with the load, fitted from each preset's data sheet. Solar that charges " +
		"the battery passes the charge controller, not the inverter. Switching the " +
		"inverter off at night saves its idle draw; worlds made before this keep the " +
		"older model until it is switched on.")


func run(ctx: TourContext) -> void:
	var su: Node = ctx.main.find_child("SolarUI", true, false)
	var tl: Node = ctx.main.find_child("TimelineUI", true, false)
	if not ctx.require(su != null and su.has_method("set_energy_dc_path") and tl != null, "SolarUI is up"):
		return
	ctx.caption("Settings → Solar: the inverter's own draw, for this world", 3.0)
	tl.call("_on_settings_pressed")
	var panel: Control = tl.get("_settings_panel")
	await ctx.wait(0.6)
	if not ctx.require(panel != null, "Settings opened"):
		return
	panel.call("open_page", "Solar")
	await ctx.wait(0.6)
	var chk: CheckBox = panel.get("_inv_dc_path")
	if chk != null and panel.has_method("reveal_control"):
		await panel.call("reveal_control", chk)
	if not ctx.require(chk != null, "the inverter box is on the Solar page"):
		return
	if not chk.button_pressed:
		await ctx.click_at(ctx.klass("HarnessInput").call("center_of", chk))
		await ctx.wait(0.6)
	ctx.require(bool(su.get("energy_dc_path")), "the DC path is on")
	ctx.caption("Its idle draw and conversion loss now come out of the battery", 4.0)
	await ctx.wait(1.5)
	await ctx.hero()


func teardown(ctx: TourContext) -> void:
	var su: Node = ctx.main.find_child("SolarUI", true, false)
	if su != null and su.has_method("set_energy_dc_path"):
		su.call("set_energy_dc_path", false)
		su.call("set_inverter_switched_on", true)
	var cc: Node = ctx.autoload("CursorController")
	while cc != null and bool(cc.call("has_blocking_modal")):
		if not bool(cc.call("pop_top_modal")):
			break
