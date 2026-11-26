extends VBoxContainer

## Settings → Network monitoring: the UISP connection (Network Designer
## Phase 5). Built into its page by timeline_settings_panel._build_uisp_tab,
## in a world only (the UispService is Main's).
##
## Pick or add a saved UISP, type its address the way a browser shows it,
## paste an API token, press Connect. The status card shows each step and,
## when something fails, what went wrong and what to do. Tokens live only in
## user://uisp_settings.cfg (a secret file); nothing here prints one.

const C_TEXT_S := UITheme.C_TEXT_S
const C_TEXT_M := UITheme.C_TEXT_M
const ROW_LABEL_W := 120
const ADD_NEW := "+ Add a UISP…"
const TOKEN_HELP := "In UISP: Settings → Users → API tokens → Create. Copy it right away; it is shown once. (Menu names may differ by UISP version.)"

var profiles_path := UispProfiles.PATH
var _editing := ""
var _ids: Array = []
var _profile_opt: OptionButton
var _name_ed: LineEdit
var _url_ed: LineEdit
var _url_preview: Label
var _token_ed: LineEdit
var _token_note: Label
var _trust: CheckBox
var _poll: SpinBox
var _connect_btn: Button
var _disconnect_btn: Button
var _refresh_btn: Button
var _banner: AlertBanner
var _steps: Array = []
var _detail: Label
var _site_row: HBoxContainer
var _site_opt: OptionButton
var _site_ids: Array = []
var _tick := 0.0


func _svc() -> UispService:
	return UispService.find()


func _ready() -> void:
	add_theme_constant_override("separation", 8)
	_build()
	var s := _svc()
	if s != null:
		s.state_changed.connect(func(_st: int, _i: Dictionary) -> void: _refresh_status())
		s.data_updated.connect(_refresh_status)
	_load_profiles()
	_refresh_status()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_tick += delta
	if _tick >= 1.0:
		_tick = 0.0
		_refresh_status()


func _build() -> void:
	add_child(SectionHeader.make("UISP server", "network"))
	var hint := _note("Monitor your real Ubiquiti radios and switches: UISP's devices and links come into the Network Designer, where you can import them or bind your design to them.")
	hint.visible = true
	var prow := HBoxContainer.new()
	prow.add_theme_constant_override("separation", 6)
	add_child(prow)
	_profile_opt = OptionButton.new()
	_profile_opt.name = "uisp_profile"
	_profile_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_profile_opt.fit_to_longest_item = false
	_profile_opt.item_selected.connect(_on_profile_picked)
	prow.add_child(_profile_opt)
	var del := Button.new()
	del.name = "uisp_forget"
	UiIcons.apply(del, "trash-2", "Forget this UISP (its token too)")
	UITheme.style_button(del)
	del.pressed.connect(_on_forget)
	prow.add_child(del)
	_name_ed = _line_row("Name", "Camp UISP", false, "uisp_name")
	_url_ed = _line_row("Address", "https://uisp.local", false, "uisp_url")
	_url_ed.text_changed.connect(func(_t: String) -> void: _refresh_preview())
	_url_preview = _note("")
	_token_ed = _line_row("API token", "paste the token", true, "uisp_token")
	_token_ed.text_changed.connect(func(_t: String) -> void: _refresh_preview())
	_token_note = _note("")
	var help := _note(TOKEN_HELP)
	help.visible = true
	_trust = CheckBox.new()
	_trust.name = "uisp_trust"
	_trust.text = "Trust this server's certificate (self-signed)"
	_trust.tooltip_text = "A UISP on your own network often has a self-signed certificate. Only turn this on for a server you run."
	add_child(_trust)
	var pr := HBoxContainer.new()
	add_child(pr)
	var pl := Label.new()
	pl.text = "Check every"
	pl.custom_minimum_size.x = ROW_LABEL_W
	pl.add_theme_color_override("font_color", C_TEXT_S)
	pr.add_child(pl)
	_poll = SpinBox.new()
	_poll.name = "uisp_poll"
	_poll.min_value = UispProfiles.POLL_MIN
	_poll.max_value = UispProfiles.POLL_MAX
	_poll.step = 5
	_poll.suffix = "s"
	_poll.value = UispProfiles.POLL_DEFAULT
	pr.add_child(_poll)
	var brow := HBoxContainer.new()
	brow.add_theme_constant_override("separation", 6)
	add_child(brow)
	_connect_btn = Button.new()
	_connect_btn.name = "uisp_connect"
	_connect_btn.text = "Save and connect"
	UiIcons.apply(_connect_btn, "plug", "Save these settings and connect")
	UITheme.style_button(_connect_btn)
	_connect_btn.pressed.connect(_on_connect)
	brow.add_child(_connect_btn)
	_disconnect_btn = Button.new()
	_disconnect_btn.name = "uisp_disconnect"
	_disconnect_btn.text = "Disconnect"
	UITheme.style_button(_disconnect_btn)
	_disconnect_btn.pressed.connect(func() -> void:
		var s := _svc()
		if s != null:
			s.disconnect_uisp())
	brow.add_child(_disconnect_btn)
	_refresh_btn = Button.new()
	_refresh_btn.name = "uisp_refresh"
	_refresh_btn.text = "Check now"
	UiIcons.apply(_refresh_btn, "refresh-cw", "Ask UISP for its devices and links now")
	UITheme.style_button(_refresh_btn)
	_refresh_btn.pressed.connect(func() -> void:
		var s := _svc()
		if s != null:
			s.poll_now())
	brow.add_child(_refresh_btn)

	add_child(SectionHeader.make("Status", "wifi"))
	_banner = AlertBanner.new()
	_banner.name = "uisp_status"
	add_child(_banner)
	for t in ["Address", "UISP answers", "Token accepted", "Devices and links"]:
		var l := Label.new()
		l.text = t
		l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		add_child(l)
		_steps.append(l)
	_detail = _note("")
	_site_row = HBoxContainer.new()
	add_child(_site_row)
	var sl := Label.new()
	sl.text = "Site"
	sl.custom_minimum_size.x = ROW_LABEL_W
	sl.add_theme_color_override("font_color", C_TEXT_S)
	_site_row.add_child(sl)
	_site_opt = OptionButton.new()
	_site_opt.name = "uisp_site"
	_site_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_site_opt.fit_to_longest_item = false
	_site_opt.tooltip_text = "Only this site's devices (UISP's siteId); all sites when none is picked."
	_site_opt.item_selected.connect(_on_site_picked)
	_site_row.add_child(_site_opt)


func _line_row(label: String, placeholder: String, secret: bool, node_name: String) -> LineEdit:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	add_child(row)
	var lbl := Label.new()
	lbl.text = label
	lbl.custom_minimum_size.x = ROW_LABEL_W
	lbl.add_theme_color_override("font_color", C_TEXT_S)
	lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	row.add_child(lbl)
	var ed := LineEdit.new()
	ed.name = node_name
	ed.placeholder_text = placeholder
	ed.secret = secret
	ed.max_length = 1024
	ed.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(ed)
	if secret:
		var b := Button.new()
		b.text = "Show"
		b.toggle_mode = true
		UITheme.style_button(b)
		b.toggled.connect(func(on: bool) -> void:
			ed.secret = not on
			b.text = "Hide" if on else "Show")
		row.add_child(b)
	return ed


func _note(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.visible = not text.is_empty()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 360
	l.add_theme_color_override("font_color", C_TEXT_M)
	l.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	add_child(l)
	return l


# ---------------------------------------------------------------- profiles

func _load_profiles() -> void:
	_profile_opt.clear()
	_ids.clear()
	for p in UispProfiles.list(profiles_path):
		_profile_opt.add_item(str(p["name"]))
		_ids.append(str(p["id"]))
	_profile_opt.add_item(ADD_NEW)
	_ids.append("")
	var act := UispProfiles.active_id(profiles_path)
	var i := maxi(0, _ids.find(act)) if act != "" else _ids.size() - 1
	_profile_opt.select(i)
	_show_profile(str(_ids[i]))


func _show_profile(id: String) -> void:
	_editing = id
	var p := UispProfiles.get_profile(id, profiles_path) if id != "" else UispProfiles.blank()
	_name_ed.text = str(p.get("name", "UISP"))
	_url_ed.text = str(p.get("url", ""))
	_token_ed.text = str(p.get("token", ""))
	_trust.button_pressed = bool(p.get("allow_self_signed", false))
	_poll.value = float(p.get("poll_s", UispProfiles.POLL_DEFAULT))
	_refresh_preview()


func _on_profile_picked(i: int) -> void:
	_show_profile(str(_ids[i]) if i >= 0 and i < _ids.size() else "")


func _on_forget() -> void:
	if _editing == "":
		return
	var s := _svc()
	if s != null and str(s.profile().get("id", "")) == _editing:
		s.disconnect_uisp()
	UispProfiles.remove(_editing, profiles_path)
	_load_profiles()


func _form() -> Dictionary:
	return {"id": _editing, "name": _name_ed.text, "url": UispProfiles.normalize_url(_url_ed.text),
		"token": _token_ed.text.strip_edges(), "allow_self_signed": _trust.button_pressed, "poll_s": _poll.value,
		"site_id": str(UispProfiles.get_profile(_editing, profiles_path).get("site_id", "")) if _editing != "" else ""}


func _on_connect() -> void:
	var f := _form()
	var prob := UispProfiles.token_problem(str(f["token"]))
	if str(f["url"]) == "" or prob != "":
		_refresh_preview()
		return
	var id := UispProfiles.save(f, profiles_path)
	f["id"] = id
	_load_profiles()
	var s := _svc()
	if s != null:
		s.profiles_path = profiles_path
		s.connect_profile(UispProfiles.get_profile(id, profiles_path))
	_refresh_status()


func _on_site_picked(i: int) -> void:
	var s := _svc()
	if s == null or i < 0 or i >= _site_ids.size():
		return
	var p := s.profile()
	p["site_id"] = str(_site_ids[i])
	if str(p.get("id", "")) != "":
		UispProfiles.save(p, profiles_path, false)
	s.connect_profile(p)


func _refresh_preview() -> void:
	var base := UispProfiles.api_base(_url_ed.text)
	_url_preview.text = ("Will connect to " + base) if base != "" else ("That address can't be read" if _url_ed.text.strip_edges() != "" else "")
	_url_preview.visible = _url_preview.text != ""
	var prob := UispProfiles.token_problem(_token_ed.text) if _token_ed.text != "" else ""
	_token_note.text = prob
	_token_note.visible = prob != ""
	_connect_btn.disabled = base == "" or UispProfiles.token_problem(_token_ed.text) != ""


# ------------------------------------------------------------------ status

func _refresh_status() -> void:
	var s := _svc()
	if s == null:
		_banner.show_alert(AlertBanner.WARN, "Open a world to connect to UISP")
		_connect_btn.disabled = true
		return
	var st := s.state
	var inf := s.info
	var reason := str(inf.get("reason", ""))
	match st:
		UispService.State.IDLE:
			_banner.show_alert(AlertBanner.INFO, "Not connected")
		UispService.State.CONNECTING:
			_banner.show_alert(AlertBanner.INFO, "Connecting…")
		UispService.State.CONNECTED:
			_banner.show_alert(AlertBanner.OK, "Connected: %s, %s" % [UiText.count(s.device_rows.size(), "device"),
				UiText.count(s.link_rows.size(), "link")])
		UispService.State.FAILED:
			var retry := float(inf.get("retry_s", -1.0))
			_banner.show_alert(AlertBanner.ERROR, str(inf.get("text", "Failed")) + (" · trying again" if retry > 0.0 else ""))
	var marks := [false, false, false, false]
	if st == UispService.State.CONNECTED:
		marks = [true, true, true, s.polls > 0]
	elif st == UispService.State.FAILED:
		marks[0] = reason != UispFailure.NO_ADDRESS and reason != UispFailure.CANT_RESOLVE
		marks[1] = reason in [UispFailure.HTTP_401, UispFailure.HTML_LOGIN, UispFailure.JSON_BAD, UispFailure.RATE_LIMITED]
	for i in _steps.size():
		var l := _steps[i] as Label
		var base_t: String = ["Address", "UISP answers", "Token accepted", "Devices and links"][i]
		l.text = ("✓ " if marks[i] else "· ") + base_t
		l.add_theme_color_override("font_color", UITheme.C_OK if marks[i] else C_TEXT_M)
	_detail.text = UispFailure.fix(reason) if st == UispService.State.FAILED else ""
	if st == UispService.State.CONNECTED and str(inf.get("version", "")) != "":
		_detail.text = "UISP " + str(inf["version"])
	_detail.visible = _detail.text != ""
	_disconnect_btn.disabled = st == UispService.State.IDLE
	_refresh_btn.disabled = st != UispService.State.CONNECTED
	_site_row.visible = st == UispService.State.CONNECTED and s.site_rows.size() > 1
	if _site_row.visible and _site_ids.size() != s.site_rows.size() + 1:
		_site_opt.clear()
		_site_ids = [""]
		_site_opt.add_item("All sites")
		for r in s.site_rows:
			_site_opt.add_item(str(r["name"]) if str(r["name"]) != "" else str(r["id"]))
			_site_ids.append(str(r["id"]))
		_site_opt.select(maxi(0, _site_ids.find(str(s.profile().get("site_id", "")))))
