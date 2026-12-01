extends TourStop

## Languages: the whole interface switches live, right to left included.
## Uses I18n.apply (never writes the player's ui_prefs.cfg) and always hands
## back the language the run started in.

const LANGS := [
	["es", "Español"],
	["zh_Hans", "简体中文"],
	["ar", "العربية — right to left"],
	["hi", "हिन्दी"],
]

var _start_locale := "en"
var _tl: Node = null


func _init() -> void:
	id = "languages"
	added = "2026-11-28"
	title = "Languages"
	chapter = "Labs"
	summary = "The interface in Spanish, Chinese, Arabic (right to left) or Hindi, switched live."
	how = PackedStringArray(["Settings → Interface → Language",
		"Auto follows the computer's language",
		"Switching is live: nothing restarts"])
	button = "Settings → Interface → Language"
	world = "burningman"
	budget_s = 45.0
	hour = 12.0
	blurb = ("Every label the game draws goes through one translation layer with English " +
		"as the key. Spanish, Simplified Chinese, Arabic and Hindi are in, with layouts " +
		"mirrored for right-to-left; each translation was made by a local open model " +
		"and checked by translating it back. Switching is live.")


func run(ctx: TourContext) -> void:
	var i18n := ctx.klass("I18n")
	if not ctx.require(i18n != null, "the translation layer loads"):
		return
	_start_locale = str(i18n.call("locale"))
	_tl = ctx.main.get_node_or_null("UILayer/TimelineUI")
	if not ctx.require(_tl != null and _tl.has_method("open_settings_page"), "the timeline's Settings"):
		return
	_tl.call("open_settings_page", "Interface")
	await ctx.wait(1.0)
	var picker := ctx.tree().root.find_child("language_picker", true, false) as Control
	if picker != null:
		var sc := picker.get_parent()
		while sc != null and not (sc is ScrollContainer):
			sc = sc.get_parent()
		if sc != null:
			(sc as ScrollContainer).ensure_control_visible(picker)
		await ctx.frames(3)
		await ctx.pointer_to(HarnessInput.center_of(picker))
	ctx.caption("Settings → Interface → Language", 2.5)
	await ctx.wait(2.5)
	var shown := 0
	for pair in LANGS:
		var code := str(pair[0])
		if not bool(i18n.call("has_file", code)):
			ctx.note("no translation file for %s" % code)
			continue
		i18n.call("apply", code)
		ctx.caption(str(pair[1]), 2.6)
		await ctx.wait(2.6)
		shown += 1
		if code == "ar":
			await ctx.hero()
	ctx.require(shown > 0, "at least one language was shown")
	i18n.call("apply", _start_locale)
	ctx.caption("And back to English", 2.0)
	await ctx.wait(2.0)


func teardown(ctx: TourContext) -> void:
	var i18n := ctx.klass("I18n")
	if i18n != null and str(i18n.call("locale")) != _start_locale:
		i18n.call("apply", _start_locale)
	if _tl != null and is_instance_valid(_tl):
		var panel: Variant = _tl.get("_settings_panel")
		if panel is Node and (panel as Node).has_method("close"):
			(panel as Node).call("close")
