extends Control

## Display Lab studio (F-032 Phase 1, plans/DISPLAY_LAB_PLAN.md): a rig of
## projectors round one sphere, with where each one's light lands, what no
## projector lights, and a flat-wall throw calculator. Every number comes from
## core/displaylab/ (DisplayCoverage.solve, DisplayThrow.image_on_wall); this
## file only draws and edits.
##
## Left:   designs (the catalog's rigs, then yours from the library file).
## Centre: Sphere (a StudioViewport: the sphere painted with the coverage map
##         of the last solve, each projector as a small body at its pose with
##         translucent frustum lines to where its four corner rays hit the
##         sphere, a marker at the dark spot), Flat wall (the selected
##         projector's image on a plain wall at a typed distance, side and
##         front elevation with the dimensions) or Display (Phase 2a: ONE
##         screen or projector from the catalog, built by DisplayBuilder and
##         lit exactly as a placed one is, in an evening studio with the
##         game's glow; a projector throws its picture on a preview wall).
## Right:  tiles (Uncovered, Overlap, Lux per cap, Pixels on sphere), plain-
##         word notes, the sphere's size, one folded card per projector (one
##         open at a time: the open one is the selected one).
## Footer: Save design, Export numbers, Place in world (the Display tab's
##         screen or projector, handed to the placement ghost), Close.
##
## Solving. One solve is ~13 ms at n = 4000 and ~19 ms at n = 20000, so it
## runs on the main thread. While a value is being dragged the studio solves
## at most every 150 ms with n = 4000 and a 128 x 64 coverage image; once
## nothing has changed for 350 ms it solves again at n = 20000 with a 256 x 128
## image (`solve_now` does that at once). The 3D picture of the projectors
## follows every edit immediately; only the coverage texture lags a solve.
##
## Phase 4, the Sphere tab's globe modes (chips over the studio; Coverage is
## the map above and the default): Audience = the sphere carrying a spinning
## equirect map; Through the lasers = what the projectors' frames add up to
## on the sphere (red where no usable light lands); Difference = the two
## subtracted. A row under the studio shows the frame each projector must
## show (display_sphere_warp.gdshader in a bare 384-wide SubViewport each),
## edge-blended so the overlaps add up to one. The maths is DisplayWarp's.
## The previews are UPDATE_DISABLED unless the Sphere tab shows a globe mode;
## then they redraw once when the rig, the map or the spin changed, at most
## 20 times a second (GPU work: no FramePacer turn, or the previews froze
## whenever the frame rate dropped).
##
## Opened by Main.open_displaylab({rig, spec, display, tab, prop_id,
## graph_item_id}). A placed display is the record key `display_spec` on model
## `displaylab_display` with ONE bound graph appliance (PlacedPropService
## .seed_display); opened on one, the footer's Apply writes both.

const MODAL_NAME := "displaylab"
const WANT := Vector2(1640, 980)
const UNDO_LIMIT := 60
const COALESCE_S := 0.6
const SOLVE_GAP_MS := 150
const SETTLE_MS := 350
const N_FAST := 4000
const N_HQ := 20000
const IMG_FAST := Vector2i(128, 64)
const IMG_HQ := Vector2i(256, 128)
const LIBRARY_PATH := "user://displaylab_library.json"
const DRAFT_PATH := "user://displaylab_draft.json"
const EXPORT_DIR := "user://displaylab_designs"
const PROJ_COLORS := [Color(0.35, 0.75, 1.0), Color(1.0, 0.55, 0.25), Color(0.6, 1.0, 0.45), Color(0.9, 0.5, 1.0)]

## [id, label, path (after "p<i>."), display scale, min, max, step, unit, tip]
const SPEC_FIELDS := [
	["throw", "Throw ratio", "spec.projector.throw_ratio", 1.0, 0.05, 3.0, 0.01, "",
		"Distance to the image ÷ the image's width. Small = short throw."],
	["offset_v", "Lens shift up", "spec.projector.offset_v", 100.0, -300.0, 300.0, 5.0, "%",
		"How far the image centre stands above the lens axis, in % of half the image height. 100 % puts the image's bottom edge on the axis; ultra-short-throw lenses shift 150 % or more."],
	["offset_h", "Lens shift across", "spec.projector.offset_h", 100.0, -300.0, 300.0, 5.0, "%",
		"The same sideways, in % of half the image width."],
	["lumens", "Light output", "spec.projector.lumens", 1.0, 0.0, 20000.0, 50.0, "lm",
		"ANSI lumens from the spec sheet."],
	["sheet_w", "Power (sheet)", "spec.sheet_w", 1.0, 0.0, 2000.0, 5.0, "W",
		"Watts from the spec sheet at full brightness."],
	["res_w", "Pixels across", "spec.res_w", 1.0, 16.0, 8192.0, 1.0, "px", "The projector's native width."],
	["res_h", "Pixels down", "spec.res_h", 1.0, 16.0, 8192.0, 1.0, "px", "The projector's native height."],
]
## [id, label, path, min, max, step, unit, tip]
const POSE_FIELDS := [
	["azimuth", "Azimuth", "pose.azimuth_deg", -180.0, 360.0, 1.0, "°", "Which way round the sphere the lens sits (its longitude)."],
	["distance", "Distance", "pose.distance_m", 0.1, 20.0, 0.05, "m", "From the sphere's centre to the lens."],
]

var _active := false
var _rig: Dictionary = {}
var _sel := 0
var _tab := 0
var _undo: Array = []
var _redo: Array = []
var _coalesce_key := ""
var _coalesce_until := 0.0
var _result: Dictionary = {}
var _dirty := true
var _hq := false
var _last_change_ms := 0
var _last_solve_ms := 0
var _wall_d := 2.0
var _entries: Array = []
var _card_guard := false
var _tex: ImageTexture = null
var _tex_size := Vector2i.ZERO

var _shell: DesignerShell
var _gallery: DesignGallery
var _studio: StudioViewport
var _stack: Control
var _wall_box: VBoxContainer
var _wall_view: WallView
var _wall_dist: FormRow
var _wall_width: FormRow
var _tab_btns: Array = []
var _sel_row: HBoxContainer
var _sel_btns: Array = []
var _status: Label
var _col: DesignerColumn
var _notes_box: VBoxContainer
var _note_labels: Array = []
var _sphere_rows: Dictionary = {}
var _cards_box: VBoxContainer
var _cards: Array = []
var _add_btn: Button
var _scene_root: Node3D
var _sphere_mi: MeshInstance3D
var _sphere_mat: StandardMaterial3D
var _proj_root: Node3D
var _lines_mi: MeshInstance3D
var _lines_mesh: ImmediateMesh
var _dark_mi: MeshInstance3D
var _dark_lbl: Label3D
# The Display tab (one screen or projector).
var _display: Dictionary = {}
var _display_wall_d := 0.6
var _display_night := true
var _display_on := true
var _display_state: Dictionary = {}
var _display_root: Node3D
var _display_model: Node3D
var _display_sec: Collapsible
var _display_rows: Dictionary = {}
var _display_pick: Dictionary = {}
var _display_note: Label
var _rig_secs: Array = []
var _place_btn: Button
var _apply_btn: Button
var _bound_prop_id := ""
var _bound_gid := ""
var _env_saved: Dictionary = {}
## The studio is one consumer of the feed bus (Phase 3).
const STUDIO_CONSUMER := "displaylab:studio"
const FEED_POLL_S := 0.5
var _feed_key := ""
var _feed_tex: Texture2D = null
var _feed_poll := 0.0

# Phase 4: the sphere's globe modes.
const SPHERE_MODES := ["coverage", "audience", "lasers", "difference"]
const SPHERE_MODE_SAYS := {
	"audience": "Audience: the map as it should look on the sphere.",
	"lasers": "Through the lasers: what the projectors' frames add up to on the sphere. Red = no usable light lands there.",
	"difference": "Difference: the audience view minus the lasers' picture. Black = they agree; red = no usable light.",
}
const SPHERE_CONSUMER := "displaylab:sphere"
const WARP_SHADER := preload("res://scenes/ui/displaylab/display_sphere_warp.gdshader")
const VIEW_SHADER := preload("res://scenes/ui/displaylab/display_sphere_view.gdshader")
const WARP_HZ := 20.0
const FRAME_ROW_H := 96.0
const FULL_FRAME_MAX := Vector2i(3840, 2160)
const CAMERA_CHECK_LAYER := 1 << 15
const WARP_USE_N := 2000
var _sphere_mode := "coverage"
## The map's turn in degrees, kept in 0..360 (float64).
var _spin_deg := 0.0
var _spin_playing := false
var _warp_dirty := true
var _warp_params_dirty := true
var _warp_acc := 0.0
var _warp_wait := 0
var _warp_frames := 0
var _warp_was_showing := false
## The process frame the previews were last asked to draw once (-1 = none
## pending). The node's update mode is put back to DISABLED the frame after.
var _warp_once_frame := -1
var _warp_root: Node
var _warp_vps: Array = []
var _warp_mats: Array = []
var _view_mat: ShaderMaterial
var _eq_tex: Texture2D = null
var _eq_override: Texture2D = null
var _sphere_feed_key := ""
var _view_spin_offset := 0.0
var _full_busy := false
var _warp_use: Dictionary = {}
var _warp_use_due_ms := 0
var _sphere_bar: HFlowContainer
var _mode_btns: Dictionary = {}
var _globe_ctl: Array = []
var _play_btn: Button
var _spin_box: SpinBox
var _layer_opt: OptionButton
var _full_btn: Button
var _frames_row: HBoxContainer
var _frame_cells: Array = []
var _blend_rows: Dictionary = {}


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	set_process(false)


# ---------------------------------------------------------------------------
# Open / close and the harness hooks
# ---------------------------------------------------------------------------

## opts: {rig, spec, display, tab, prop_id, graph_item_id, select}. With no
## rig: the last draft, else the catalog's placeholder rig. A projector `spec`
## replaces the selected projector's; a panel `spec` (or any `display`) is the
## Display tab's screen. `tab` 0 Sphere, 1 Flat wall, 2 Display.
func open(opts: Dictionary = {}) -> void:
	if _active:
		close()
	var rig: Dictionary = opts.get("rig", {}) as Dictionary
	var draft := _load_json(DRAFT_PATH)
	if rig.is_empty() and draft.get("rig") is Dictionary and not ((draft["rig"] as Dictionary).get("projectors", []) as Array).is_empty():
		rig = draft["rig"] as Dictionary
	if rig.is_empty():
		rig = DisplayRig.default_rig()
	_rig = DisplayRig.resolve(rig.duplicate(true))
	var from_draft: bool = opts.get("rig") == null
	_sel = clampi(int(opts.get("select", int(draft.get("sel", 0)) if from_draft else 0)), 0, maxi((_rig["projectors"] as Array).size() - 1, 0))
	_wall_d = maxf(float(draft.get("wall_d", 2.0)), 0.05)
	var sp: Dictionary = opts.get("spec", {}) as Dictionary
	_bind_placed(opts)
	var is_bound := not _bound_prop_id.is_empty() or not _bound_gid.is_empty()
	# A spec handed over with no rig (the library's Edit, a placed display) is
	# the Display tab's screen; with a rig, a projector spec joins that rig.
	var spec_is_display := not sp.is_empty() and opts.get("rig") == null
	if str(sp.get("kind", "")) == "projector" and not is_bound and not spec_is_display and not (_rig["projectors"] as Array).is_empty():
		((_rig["projectors"] as Array)[_sel] as Dictionary)["spec"] = DisplaySpec.resolve(sp.duplicate(true))
	var dsp: Dictionary = opts.get("display", {}) as Dictionary
	if dsp.is_empty() and (str(sp.get("kind", "")) == "panel" or spec_is_display):
		dsp = sp
	var bound_sp: Variant = _bound_spec_from_world()
	if bound_sp is Dictionary and not (bound_sp as Dictionary).is_empty():
		dsp = bound_sp as Dictionary
	if dsp.is_empty() and draft.get("display") is Dictionary:
		dsp = draft["display"] as Dictionary
	_display = DisplaySpec.resolve(dsp.duplicate(true)) if not dsp.is_empty() else DisplayCatalog.spec_of("panel_55_4k")
	_display_wall_d = clampf(float(draft.get("display_wall_d", 0.6)), 0.1, 30.0)
	_display_on = true
	_sync_bound_ui()
	_undo.clear()
	_redo.clear()
	_coalesce_key = ""
	_result = {}
	_active = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_process(true)
	_shell.open()
	_shell.scroll_top()
	_refresh_designs()
	_rebuild_cards()
	_rebuild_sel_buttons()
	_sync_all()
	_after_display_edit(false)
	_spin_deg = 0.0
	_view_spin_offset = 0.0
	_eq_override = null
	_warp_use.clear()
	set_sphere_mode("coverage")
	set_tab(int(opts.get("tab", 2 if is_bound or spec_is_display else 0)))
	_frame_studio()
	_mark_dirty()
	solve_now()


## Which placed display / graph node this lab edits (opts prop_id, graph_item_id).
func _bind_placed(opts: Dictionary) -> void:
	_bound_prop_id = str(opts.get("prop_id", ""))
	_bound_gid = str(opts.get("graph_item_id", ""))
	var main := get_tree().current_scene if get_tree() != null else null
	var rec := {}
	if main != null and not _bound_prop_id.is_empty():
		rec = PlacedPropService.get_prop_record(main, _bound_prop_id)
	if rec.is_empty():
		_bound_prop_id = ""
	elif _bound_gid.is_empty():
		_bound_gid = str(rec.get("graph_item_id", ""))
	if _bound_prop_id.is_empty() and not _bound_gid.is_empty():
		var item := _graph_item(_bound_gid)
		var bp := str((item.get("specs", {}) as Dictionary).get("bound_prop_id", ""))
		if not bp.is_empty() and main != null and not PlacedPropService.get_prop_record(main, bp).is_empty():
			_bound_prop_id = bp
	if not _bound_gid.is_empty() and _graph_item(_bound_gid).is_empty():
		_bound_gid = ""


func _graph_item(gid: String) -> Dictionary:
	var gv := ServiceLocator.graph()
	if gv == null or not is_instance_valid(gv) or gid.is_empty():
		return {}
	var model: Variant = gv.get("model")
	if model == null:
		return {}
	return model.call("get_item", gid)


## The bound record's display_spec, else the bound node's, else null.
func _bound_spec_from_world() -> Variant:
	var main := get_tree().current_scene if get_tree() != null else null
	if not _bound_prop_id.is_empty() and main != null:
		var rec := PlacedPropService.get_prop_record(main, _bound_prop_id)
		if rec.get("display_spec") is Dictionary:
			return rec["display_spec"]
	if not _bound_gid.is_empty():
		var sp: Dictionary = _graph_item(_bound_gid).get("specs", {}) as Dictionary
		if sp.get("display_spec") is Dictionary:
			return sp["display_spec"]
	return null


func _sync_bound_ui() -> void:
	var bound := not _bound_prop_id.is_empty() or not _bound_gid.is_empty()
	if _apply_btn != null:
		_apply_btn.visible = bound
	if _place_btn != null:
		_place_btn.text = "Place a copy" if not _bound_prop_id.is_empty() else "Place in world"


func bound_prop_id() -> String:
	return _bound_prop_id


func bound_graph_item_id() -> String:
	return _bound_gid


## Write the Display tab's screen to the placed display (its record, rebuilt)
## and re-rate its graph node: ONE graph undo step. With only a graph node (no
## prop yet) just the node.
func apply_placed() -> bool:
	var main := get_tree().current_scene if get_tree() != null else null
	if main == null or (_bound_prop_id.is_empty() and _bound_gid.is_empty()):
		_say("Nothing placed to apply to.")
		return false
	var spec := DisplaySpec.resolve(_display.duplicate(true))
	if not _bound_prop_id.is_empty():
		var rec := PlacedPropService.get_prop_record(main, _bound_prop_id)
		if rec.get("display_spec") is Dictionary and (rec["display_spec"] as Dictionary).has("on"):
			spec["on"] = (rec["display_spec"] as Dictionary)["on"]
		PlacedPropService.update_prop_record(main, _bound_prop_id, {"display_spec": spec}, true)
		PlacedPropService.seed_display(main, _bound_prop_id)
	else:
		var gv := ServiceLocator.graph()
		var model: Variant = gv.get("model") if gv != null else null
		var it := _graph_item(_bound_gid)
		if model == null or it.is_empty():
			return false
		var specs: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
		specs["name"] = str(spec.get("name", "Display"))
		specs["display_spec"] = spec
		specs["avg_watts"] = DisplaySpec.watts_at(spec, float(spec.get("brightness", 1.0)))
		specs["max_watts"] = DisplaySpec.watts_at(spec, 1.0)
		model.call("update_item", _bound_gid, {"specs": specs})
	_say("Applied: the placed display and its graph node follow (%s W)." % LocaleFormat.decimal(
		DisplaySpec.watts_at(spec, float(spec.get("brightness", 1.0))), 0))
	return true


func close() -> void:
	if not _active:
		return
	_save_json(DRAFT_PATH, {"rig": _rig, "sel": _sel, "tab": _tab, "wall_d": _wall_d,
		"display": _display, "display_wall_d": _display_wall_d})
	_active = false
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)
	_release_studio_feed()
	_warp_sleep()
	_warp_was_showing = false
	_release_sphere_feed()
	if _studio != null:
		_studio.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_shell.close()


func is_open() -> bool:
	return _active


func shell() -> DesignerShell:
	return _shell


func gallery() -> DesignGallery:
	return _gallery


func studio() -> StudioViewport:
	return _studio


func wall_view() -> Control:
	return _wall_view


func rig() -> Dictionary:
	return _rig


func result() -> Dictionary:
	return _result


func selected() -> int:
	return _sel


func tab() -> int:
	return _tab


func tiles() -> Array:
	return _col.tiles.values() if _col != null and _col.tiles != null else []


## The flat-wall labels as strings (the same ones the view draws).
func wall_labels() -> Dictionary:
	return _wall_view.labels() if _wall_view != null else {}


## The flat-wall numbers (DisplayThrow.image_on_wall) for the selected
## projector at the wall distance.
func wall_numbers() -> Dictionary:
	var spec := _selected_spec()
	return DisplayThrow.image_on_wall(spec, _wall_d) if not spec.is_empty() else {}


## Solve at full quality now (n = 20000, 256 x 128 image) and return it.
func solve_now() -> Dictionary:
	_solve(false)
	return _result


func set_tab(i: int) -> void:
	var was := _tab
	_tab = clampi(i, 0, 2)
	for k in _tab_btns.size():
		(_tab_btns[k] as Button).set_pressed_no_signal(k == _tab)
	_studio.visible = _tab != 1
	_wall_box.visible = _tab == 1
	_sel_row.visible = _tab != 2
	if _sphere_bar != null:
		_sphere_bar.visible = _tab == 0
		_frames_row.visible = _tab == 0 and _sphere_mode != "coverage"
		if _tab != 0:
			# The globe previews stop and the spin pauses with the tab.
			_warp_sleep()
			_warp_was_showing = false
		else:
			_warp_dirty = true
	if _scene_root != null:
		_scene_root.visible = _tab != 2
	if _display_root != null:
		_display_root.visible = _tab == 2
	for sec in _rig_secs:
		(sec as Control).visible = _tab != 2
	if _display_sec != null:
		_display_sec.visible = _tab == 2
	if _place_btn != null:
		_place_btn.disabled = _tab != 2
		_place_btn.tooltip_text = "Set this screen or projector down in the world" if _tab == 2 \
			else "Open the Display tab to place a screen or a projector"
	_apply_studio_mood()
	_refresh_wall()
	if _tab == 2:
		_refresh_display_tiles()
		if was != 2:
			_frame_studio()
	elif was == 2:
		# Back from the Display tab: the rig's tiles and its framing again.
		if not _result.is_empty():
			_apply_result()
		_frame_studio()
	_refresh_notes()
	_poll_studio_feed()


func select_projector(i: int) -> void:
	var n := (_rig["projectors"] as Array).size()
	if n == 0:
		return
	_sel = clampi(i, 0, n - 1)
	_card_guard = true
	for k in _cards.size():
		((_cards[k] as Dictionary)["sec"] as Collapsible).folded = k != _sel
	_card_guard = false
	for k in _sel_btns.size():
		(_sel_btns[k] as Button).set_pressed_no_signal(k == _sel)
	_sync_frames_row()
	_refresh_wall()
	_rebuild_scene()
	_refresh_notes()


# ---------------------------------------------------------------------------
# Editing
# ---------------------------------------------------------------------------

func _snap() -> Dictionary:
	return {"rig": _rig.duplicate(true), "display": _display.duplicate(true)}


func _push_undo() -> void:
	_undo.append(_snap())
	if _undo.size() > UNDO_LIMIT:
		_undo.pop_front()
	_redo.clear()
	_shell.set_undo_state(not _undo.is_empty(), not _redo.is_empty())


func undo() -> void:
	if _undo.is_empty():
		return
	_redo.append(_snap())
	_restore(_undo.pop_back())


func redo() -> void:
	if _redo.is_empty():
		return
	_undo.append(_snap())
	_restore(_redo.pop_back())


func _restore(snap: Dictionary) -> void:
	var r: Dictionary = snap["rig"]
	var disp: Dictionary = snap.get("display", {}) as Dictionary
	if not disp.is_empty() and DisplaySpec.key_of(disp) != DisplaySpec.key_of(_display):
		_display = DisplaySpec.resolve(disp)
		_after_display_edit(false)
	var same := (r["projectors"] as Array).size() == (_rig["projectors"] as Array).size()
	_rig = DisplayRig.resolve(r)
	_coalesce_key = ""
	_sel = clampi(_sel, 0, maxi((_rig["projectors"] as Array).size() - 1, 0))
	if not same:
		_rebuild_cards()
		_rebuild_sel_buttons()
	_sync_all()
	_rebuild_scene()
	_mark_dirty()
	_shell.set_undo_state(not _undo.is_empty(), not _redo.is_empty())


## Write one value. Paths: "name", "sphere.<key>", "globe.layer" /
## "globe.spin_deg_per_s", "blend.ramp" / "blend.graze_cos", "wall.distance_m" (the
## flat-wall distance, not part of the rig), "p<i>.preset" (a catalog
## projector id), "p<i>.pose.<key>", "p<i>.spec.<key>[.<key>]" and the virtual
## "p<i>.spec.res_w" / "res_h" (they keep the aspect in step). A spec edit marks
## that projector's numbers as yours (source "user"). `coalesce` joins edits of
## the same path inside 0.6 s into one undo step (the studio's own controls).
func set_field(path: String, value: Variant, coalesce: bool = false) -> bool:
	if path == "wall.distance_m":
		_wall_d = maxf(float(value), 0.05)
		_sync_wall_rows()
		_refresh_wall()
		return true
	var trial := _rig.duplicate(true)
	if not _apply_path(trial, path, value):
		return false
	var now := Time.get_ticks_msec() / 1000.0
	if not (coalesce and path == _coalesce_key and now < _coalesce_until):
		_push_undo()
	_coalesce_key = path
	_coalesce_until = now + COALESCE_S
	_rig = DisplayRig.resolve(trial)
	if path.begins_with("globe.") or path.begins_with("blend."):
		_after_globe_edit()
	else:
		_after_edit(path.ends_with("preset"))
	return true


func _after_edit(rebuild_cards: bool) -> void:
	if rebuild_cards:
		_rebuild_cards()
	_sync_all()
	_rebuild_scene()
	_mark_dirty()
	_refresh_wall()


func _apply_path(rig: Dictionary, path: String, value: Variant) -> bool:
	var parts := path.split(".")
	if parts[0] == "name" and parts.size() == 1:
		rig["name"] = str(value)
		return true
	if parts.size() < 2:
		return false
	if parts[0] == "sphere" or parts[0] == "globe" or parts[0] == "blend":
		if not (rig.get(parts[0]) is Dictionary) or parts.size() != 2:
			return false
		(rig[parts[0]] as Dictionary)[parts[1]] = value
		return true
	if not (parts[0].begins_with("p") and parts[0].substr(1).is_valid_int()):
		return false
	var i := int(parts[0].substr(1))
	var projs: Array = rig["projectors"]
	if i < 0 or i >= projs.size():
		return false
	var pr: Dictionary = projs[i]
	if parts[1] == "preset":
		var fresh := DisplayCatalog.spec_of(str(value))
		if fresh.is_empty() or str(fresh.get("kind", "")) != "projector":
			return false
		fresh["brightness"] = float((pr["spec"] as Dictionary).get("brightness", 1.0))
		pr["spec"] = fresh
		return true
	if parts[1] == "pose" and parts.size() == 3:
		(pr["pose"] as Dictionary)[parts[2]] = value
		return true
	if parts[1] != "spec" or parts.size() < 3:
		return false
	var spec: Dictionary = pr["spec"]
	if parts.size() == 3 and (parts[2] == "res_w" or parts[2] == "res_h"):
		var res: Array = (spec["res"] as Array).duplicate()
		res[0 if parts[2] == "res_w" else 1] = maxi(int(value), 1)
		spec["res"] = res
		var g := _gcd(int(res[0]), int(res[1]))
		spec["aspect"] = [int(res[0]) / g, int(res[1]) / g]
	elif parts.size() == 3:
		spec[parts[2]] = value
	elif parts.size() == 4 and spec.get(parts[2]) is Dictionary:
		(spec[parts[2]] as Dictionary)[parts[3]] = value
	else:
		return false
	spec["source"] = "user"
	spec["verify"] = false
	return true


static func _gcd(a: int, b: int) -> int:
	while b != 0:
		var t := b
		b = a % b
		a = t
	return maxi(absi(a), 1)


func add_projector() -> bool:
	var projs: Array = _rig["projectors"]
	if projs.size() >= DisplayRig.MAX_PROJECTORS or projs.is_empty():
		return false
	_push_undo()
	var proto: Dictionary = projs[clampi(_sel, 0, projs.size() - 1)]
	var np := {"spec": (proto["spec"] as Dictionary).duplicate(true), "pose": (proto["pose"] as Dictionary).duplicate(true)}
	projs.append(np)
	var n := projs.size()
	for k in n:
		((projs[k] as Dictionary)["pose"] as Dictionary)["azimuth_deg"] = 360.0 * float(k) / float(n)
	_rig = DisplayRig.resolve(_rig)
	_sel = n - 1
	_rebuild_cards()
	_rebuild_sel_buttons()
	_sync_all()
	_rebuild_scene()
	_mark_dirty()
	return true


func remove_projector(i: int) -> bool:
	var projs: Array = _rig["projectors"]
	if projs.size() <= 1 or i < 0 or i >= projs.size():
		return false
	_push_undo()
	projs.remove_at(i)
	_rig = DisplayRig.resolve(_rig)
	_sel = clampi(_sel, 0, projs.size() - 1)
	_rebuild_cards()
	_rebuild_sel_buttons()
	_sync_all()
	_rebuild_scene()
	_mark_dirty()
	return true


func _selected_spec() -> Dictionary:
	var projs: Array = _rig.get("projectors", [])
	if projs.is_empty():
		return {}
	return (projs[clampi(_sel, 0, projs.size() - 1)] as Dictionary)["spec"] as Dictionary


func _input(e: InputEvent) -> void:
	if not _active or not (e is InputEventKey):
		return
	var ke := e as InputEventKey
	if not ke.pressed or ke.echo:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or focus is SpinBox:
		return
	if not _shell.flyout_shown().is_empty():
		return
	var done := true
	if ke.keycode == KEY_Z and ke.ctrl_pressed and not ke.shift_pressed:
		undo()
	elif (ke.keycode == KEY_Y and ke.ctrl_pressed) or (ke.keycode == KEY_Z and ke.ctrl_pressed and ke.shift_pressed):
		redo()
	elif ke.keycode == KEY_F and not ke.ctrl_pressed:
		_frame_studio()
	else:
		done = false
	if done:
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------------------
# Layout
# ---------------------------------------------------------------------------

func _build_ui() -> void:
	_shell = DesignerShell.create("Display Lab", "projector", {
		"name_id": MODAL_NAME, "want": WANT, "name_edit": true, "undo": true,
		"left_label": "Designs", "left_w": 250.0, "right_w": 430.0})
	add_child(_shell)
	_shell.undo_requested.connect(undo)
	_shell.redo_requested.connect(redo)
	_shell.name_submitted.connect(func(t: String) -> void:
		if t.strip_edges().is_empty() or t.strip_edges() == str(_rig.get("name", "")):
			return
		set_field("name", t.strip_edges()))
	_shell.closed.connect(close)
	_build_left()
	_build_centre()
	_build_right()
	_shell.set_hint("Drag to orbit · wheel to zoom · click a projector to select it · F frames the rig · Ctrl+Z undoes · the flat wall shows the selected projector's image at the distance you type")
	var sv := _shell.add_button("Save design", DesignerShell.SECONDARY, func() -> void: save_design(),
		"Keep this rig in your library (every world)")
	sv.name = "save_design"
	var ex := _shell.add_button("Export numbers", DesignerShell.SECONDARY, func() -> void: export_files(),
		"Write the coverage numbers (JSON) and the coverage map (PNG)")
	ex.name = "export_numbers"
	_place_btn = _shell.add_button("Place in world", DesignerShell.PRIMARY, func() -> void: place_in_world(),
		"Set this screen or projector down in the world")
	_place_btn.name = "place_world"
	_apply_btn = _shell.add_button("Apply to placed display", DesignerShell.SECONDARY, func() -> void: apply_placed(),
		"Write this screen to the placed display and re-rate its graph node")
	_apply_btn.name = "apply_placed"
	_apply_btn.visible = false
	_shell.add_button("Close", DesignerShell.SECONDARY, close)


func _build_left() -> void:
	var box := _shell.left
	box.add_child(SectionHeader.make("Designs", "layout-grid"))
	_gallery = DesignGallery.make("displaylab")
	_gallery.item_selected.connect(_on_design_picked)
	box.add_child(_gallery)
	var forget := Button.new()
	forget.name = "forget"
	forget.text = "Forget"
	forget.tooltip_text = "Remove the selected saved design (★)"
	UITheme.style_button(forget)
	forget.pressed.connect(_on_forget)
	box.add_child(forget)
	var about := Label.new()
	about.text = "A sphere needs at least four projectors to be lit all over; with three, the studio shows where the dark spot lands. Every number is an estimate until you replace it from your spec sheets."
	about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	about.custom_minimum_size = Vector2(120, 0)
	about.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	about.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	box.add_child(about)


func _build_centre() -> void:
	var col := _shell.centre
	var top := HBoxContainer.new()
	top.name = "displaylab_tabs"
	top.add_theme_constant_override("separation", UITheme.SPACE_SM)
	col.add_child(top)
	var grp := ButtonGroup.new()
	for t in [["tab_sphere", "Sphere", "globe", "The sphere, the projectors and what they light"],
			["tab_wall", "Flat wall", "ruler", "The selected projector's image on a plain wall"],
			["tab_display", "Display", "monitor", "One screen or projector, lit, ready to place in the world"]]:
		var b := Button.new()
		b.name = str(t[0])
		b.text = str(t[1])
		b.toggle_mode = true
		b.button_group = grp
		b.focus_mode = Control.FOCUS_NONE
		UiIcons.apply(b, str(t[2]), str(t[3]))
		UITheme.style_button(b)
		var idx := _tab_btns.size()
		b.pressed.connect(func() -> void: set_tab(idx))
		top.add_child(b)
		_tab_btns.append(b)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(gap)
	_sel_row = HBoxContainer.new()
	_sel_row.name = "sel_row"
	_sel_row.add_theme_constant_override("separation", UITheme.SPACE_XS)
	top.add_child(_sel_row)
	var fit := Button.new()
	fit.name = "fit"
	fit.text = "Fit"
	fit.focus_mode = Control.FOCUS_NONE
	UiIcons.apply(fit, "scan", "Frame the rig (F)")
	UITheme.style_button(fit)
	fit.pressed.connect(_frame_studio)
	top.add_child(fit)
	_build_sphere_bar(col)
	_stack = Control.new()
	_stack.name = "displaylab_stack"
	_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stack.clip_contents = true
	col.add_child(_stack)
	_studio = StudioViewport.create({"ground": true, "person": true, "far": 60.0})
	_studio.name = "displaylab_studio"
	_studio.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_studio.set_home(0.8, 0.3)
	_studio.dist_max = 30.0
	_studio.clicked.connect(_on_studio_click)
	_stack.add_child(_studio)
	_build_scene()
	_wall_box = VBoxContainer.new()
	_wall_box.name = "displaylab_wall"
	_wall_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_wall_box.add_theme_constant_override("separation", UITheme.SPACE_SM)
	_stack.add_child(_wall_box)
	_wall_view = WallView.new()
	_wall_view.name = "wall_view"
	_wall_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_wall_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wall_view.custom_minimum_size = Vector2(240, 200)
	_wall_box.add_child(_wall_view)
	var wrow := HBoxContainer.new()
	wrow.add_theme_constant_override("separation", UITheme.SPACE_MD)
	_wall_box.add_child(wrow)
	_wall_dist = FormRow.spin("Lens to wall", 0.05, 30.0, 0.01, "m", func(v: float) -> void:
		set_field("wall.distance_m", v), "How far the lens is from the wall, along the axis", "wall_distance")
	wrow.add_child(_wall_dist)
	_wall_width = FormRow.spin("Image width", 0.05, 30.0, 0.01, "m", func(v: float) -> void:
		var spec := _selected_spec()
		if not spec.is_empty():
			set_field("wall.distance_m", DisplayThrow.distance_for_width(spec, v)), "Type the width you want: the distance follows from the throw ratio", "wall_width")
	wrow.add_child(_wall_width)
	_build_frames_row(col)
	_status = Label.new()
	_status.name = "displaylab_status"
	_status.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_status.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(_status)


func _build_right() -> void:
	var box := _shell.right
	_build_display_section(box)
	var notes := Collapsible.make("Notes", true)
	_notes_box = notes.body
	box.add_child(notes)
	var sph := Collapsible.make("Sphere", true)
	box.add_child(sph)
	for r in [["sphere_diameter", "Diameter", "sphere.diameter_m", 0.1, 10.0, 0.05, "m", "Across the whole sphere"],
			["sphere_centre_y", "Centre height", "sphere.centre_y_m", -2.0, 10.0, 0.05, "m", "Height of the sphere's centre above the floor"]]:
		var path := str(r[2])
		var row := FormRow.spin(str(r[1]), float(r[3]), float(r[4]), float(r[5]), str(r[6]), func(v: float) -> void:
			set_field(path, v, true), str(r[7]), str(r[0]))
		sph.body.add_child(row)
		_sphere_rows[path] = row
	var pj := Collapsible.make("Projectors", true)
	box.add_child(pj)
	_cards_box = VBoxContainer.new()
	_cards_box.name = "cards"
	_cards_box.add_theme_constant_override("separation", UITheme.SPACE_XS)
	pj.body.add_child(_cards_box)
	_add_btn = Button.new()
	_add_btn.name = "add_projector"
	_add_btn.text = "Add a projector"
	UiIcons.apply(_add_btn, "plus", "Another projector like the selected one (four at most)")
	UITheme.style_button(_add_btn)
	_add_btn.pressed.connect(func() -> void: add_projector(), CONNECT_DEFERRED)
	pj.body.add_child(_add_btn)
	var bl := _build_blend_section(box)
	_rig_secs = [notes, sph, pj, bl]
	_col = DesignerColumn.setup(box, MODAL_NAME, {"open": ["display", "notes", "sphere", "projectors"], "finder": false, "tile_cols": 2})
	_display_sec.visible = false


func _rebuild_sel_buttons() -> void:
	for c in _sel_row.get_children():
		_sel_row.remove_child(c)
		c.queue_free()
	_sel_btns.clear()
	var n := (_rig["projectors"] as Array).size()
	for i in n:
		var b := Button.new()
		b.name = "sel_p%d" % i
		b.text = "P%d" % (i + 1)
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		UiIcons.apply(b, "projector", "Select projector %d" % (i + 1))
		UITheme.style_button(b)
		b.add_theme_color_override("font_color", PROJ_COLORS[i % PROJ_COLORS.size()])
		b.set_pressed_no_signal(i == _sel)
		b.pressed.connect(func() -> void: select_projector(i))
		_sel_row.add_child(b)
		_sel_btns.append(b)
	_sync_frames_row()


# ---------------------------------------------------------------------------
# Projector cards
# ---------------------------------------------------------------------------

func _rebuild_cards() -> void:
	for c in _cards_box.get_children():
		_cards_box.remove_child(c)
		c.queue_free()
	_cards.clear()
	var n := (_rig["projectors"] as Array).size()
	_sel = clampi(_sel, 0, maxi(n - 1, 0))
	for i in n:
		_cards.append(_build_card(i))
	_add_btn.disabled = n >= DisplayRig.MAX_PROJECTORS


func _build_card(i: int) -> Dictionary:
	var sec := Collapsible.make(_card_title(i), i == _sel)
	sec.name = "p%d_card" % i
	_cards_box.add_child(sec)
	sec.folding_changed.connect(func(is_folded: bool) -> void:
		if not is_folded and not _card_guard:
			select_projector(i))
	var rows := {}
	var presets: Array = [["", "Custom"]]
	for r in DisplayCatalog.all():
		if str((r as Dictionary)["kind"]) == "projector":
			presets.append([str((r as Dictionary)["id"]), str((r as Dictionary)["name"])])
	var pre := FormRow.option("Model", presets, func(meta: Variant) -> void:
		if str(meta) != "":
			set_field("p%d.preset" % i, str(meta)), "Start from a catalog projector (estimated numbers)", "p%d_preset" % i)
	sec.body.add_child(pre)
	rows["preset"] = pre
	for f in SPEC_FIELDS:
		var fd: Array = f
		var path := "p%d.%s" % [i, str(fd[2])]
		var sc := float(fd[3])
		var row := FormRow.spin(str(fd[1]), float(fd[4]), float(fd[5]), float(fd[6]), str(fd[7]), func(v: float) -> void:
			set_field(path, v / sc, true), str(fd[8]), "p%d_%s" % [i, str(fd[0])])
		sec.body.add_child(row)
		rows[str(fd[0])] = row
	var az := POSE_FIELDS[0] as Array
	var az_path := "p%d.%s" % [i, str(az[2])]
	var azr := FormRow.spin(str(az[1]), float(az[3]), float(az[4]), float(az[5]), str(az[6]), func(v: float) -> void:
		set_field(az_path, v, true), str(az[7]), "p%d_%s" % [i, str(az[0])])
	sec.body.add_child(azr)
	rows["azimuth"] = azr
	var el_path := "p%d.pose.elevation_deg" % i
	var el := FormRow.slider("Elevation", -90.0, 90.0, 0.0, 1.0, "°", func(v: float) -> void:
		set_field(el_path, v, true), "Which way up or down the sphere the lens sits (its latitude)", "p%d_elevation" % i)
	sec.body.add_child(el)
	rows["elevation"] = el
	var ds := POSE_FIELDS[1] as Array
	var ds_path := "p%d.%s" % [i, str(ds[2])]
	var dsr := FormRow.spin(str(ds[1]), float(ds[3]), float(ds[4]), float(ds[5]), str(ds[6]), func(v: float) -> void:
		set_field(ds_path, v, true), str(ds[7]), "p%d_%s" % [i, str(ds[0])])
	sec.body.add_child(dsr)
	rows["distance"] = dsr
	var aim := FormRow.option("Aim", [["auto", "At the centre"], ["level", "Level"]], func(meta: Variant) -> void:
		set_field("p%d.pose.aim" % i, str(meta)), "At the centre turns the body so the image's middle ray crosses the sphere's centre; Level keeps the body level (its height then follows the lens shift)", "p%d_aim" % i)
	sec.body.add_child(aim)
	rows["aim"] = aim
	var rm := Button.new()
	rm.name = "p%d_remove" % i
	rm.text = "Remove this projector"
	UiIcons.apply(rm, "trash-2", "Take this projector out of the rig")
	UITheme.style_button(rm)
	rm.pressed.connect(func() -> void: remove_projector(i), CONNECT_DEFERRED)
	sec.body.add_child(rm)
	return {"sec": sec, "rows": rows, "remove": rm}


func _card_title(i: int) -> String:
	var spec := ((_rig["projectors"] as Array)[i] as Dictionary)["spec"] as Dictionary
	return "Projector %d · %s" % [i + 1, str(spec.get("name", ""))]


# ---------------------------------------------------------------------------
# Syncing the controls from the rig (no signals)
# ---------------------------------------------------------------------------

func _sync_all() -> void:
	if (_rig["sphere"] as Dictionary).is_empty():
		return
	for path in _sphere_rows:
		var key := str(path).get_slice(".", 1)
		(_sphere_rows[path] as FormRow).set_value(float((_rig["sphere"] as Dictionary)[key]))
	if _shell != null and _shell.name_edit != null and not _shell.name_edit.has_focus():
		_shell.name_edit.text = str(_rig.get("name", ""))
	var projs: Array = _rig["projectors"]
	for i in mini(_cards.size(), projs.size()):
		var card: Dictionary = _cards[i]
		var rows: Dictionary = card["rows"]
		var pr: Dictionary = projs[i]
		var spec: Dictionary = pr["spec"]
		var pose: Dictionary = pr["pose"]
		var pj: Dictionary = spec.get("projector", {}) as Dictionary
		(card["sec"] as Collapsible).title = _card_title(i)
		var pid := str(spec.get("preset_id", ""))
		var known := DisplayCatalog.row(pid).is_empty() == false and str(spec.get("source", "")) != "user"
		(rows["preset"] as FormRow).set_value(pid if known else "")
		(rows["throw"] as FormRow).set_value(float(pj.get("throw_ratio", 0.25)))
		(rows["offset_v"] as FormRow).set_value(float(pj.get("offset_v", 0.0)) * 100.0)
		(rows["offset_h"] as FormRow).set_value(float(pj.get("offset_h", 0.0)) * 100.0)
		(rows["lumens"] as FormRow).set_value(float(pj.get("lumens", 0.0)))
		(rows["sheet_w"] as FormRow).set_value(float(spec.get("sheet_w", 0.0)))
		(rows["res_w"] as FormRow).set_value(float((spec["res"] as Array)[0]))
		(rows["res_h"] as FormRow).set_value(float((spec["res"] as Array)[1]))
		(rows["azimuth"] as FormRow).set_value(float(pose.get("azimuth_deg", 0.0)))
		(rows["elevation"] as FormRow).set_value(float(pose.get("elevation_deg", 0.0)))
		(rows["distance"] as FormRow).set_value(float(pose.get("distance_m", 1.0)))
		(rows["aim"] as FormRow).set_value(str(pose.get("aim", "auto")))
		(card["remove"] as Button).disabled = projs.size() <= 1
	_sync_wall_rows()
	_sync_globe_rows()


func _sync_wall_rows() -> void:
	if _wall_dist == null:
		return
	_wall_dist.set_value(_wall_d)
	var spec := _selected_spec()
	if not spec.is_empty():
		_wall_width.set_value(_wall_d / float(DisplayThrow.lens_of(spec)["tr"]))


# ---------------------------------------------------------------------------
# Solving and what it shows
# ---------------------------------------------------------------------------

func _mark_dirty() -> void:
	_dirty = true
	_hq = false
	_last_change_ms = Time.get_ticks_msec()
	_warp_params_dirty = true
	_warp_dirty = true
	_refresh_notes()


func _process(delta: float) -> void:
	if not _active:
		return
	_feed_poll -= delta
	if _feed_poll <= 0.0:
		_feed_poll = FEED_POLL_S
		_poll_studio_feed()
		# The map can arrive late (the solar atlas is painted on a worker).
		if _tab == 0 and _sphere_mode != "coverage":
			_sync_sphere_feed()
	_warp_tick(delta)
	var now := Time.get_ticks_msec()
	if _warp_use_due_ms > 0 and now >= _warp_use_due_ms:
		_warp_use_due_ms = 0
		if _tab == 0 and _sphere_mode != "coverage":
			warp_unused_frac()
			_refresh_notes()
	if _dirty:
		if now - _last_solve_ms >= SOLVE_GAP_MS:
			_solve(now - _last_change_ms < SETTLE_MS)
	elif not _hq and now - _last_change_ms >= SETTLE_MS:
		_solve(false)


func _solve(fast: bool) -> void:
	var n := N_FAST if fast else N_HQ
	var sz := IMG_FAST if fast else IMG_HQ
	_result = DisplayCoverage.solve(_rig, n)
	var img := DisplayCoverage.coverage_image(_rig, sz.x, sz.y)
	if _tex == null or _tex_size != sz:
		_tex = ImageTexture.create_from_image(img)
		_tex_size = sz
		_sphere_mat.albedo_texture = _tex
	else:
		_tex.update(img)
	_dirty = false
	_hq = not fast
	_last_solve_ms = Time.get_ticks_msec()
	_apply_result()


func _apply_result() -> void:
	var caps: Array = _result.get("caps", []) as Array
	var lux_sum := 0.0
	var px_sum := 0.0
	var parts := PackedStringArray()
	for c in caps:
		lux_sum += float((c as Dictionary)["lux_mean"])
		px_sum += float((c as Dictionary)["px_on_sphere_frac"])
		parts.append("P%d %s lx" % [int((c as Dictionary)["index"]) + 1, UiText.thousands(roundi(float((c as Dictionary)["lux_mean"])))])
	var nc := maxi(caps.size(), 1)
	var unc := float(_result.get("uncovered_frac", 0.0))
	if _tab != 2:
		_col.set_tiles([
			{"caption": "Uncovered", "value": UiText.pct(unc, 1), "level": "ok" if unc <= 0.0 else "warn",
				"tip": "Share of the sphere's surface no projector lights (%s m²)" % LocaleFormat.decimal(float(_result.get("uncovered_area_m2", 0.0)), 2)},
			{"caption": "Overlap", "value": UiText.pct(float(_result.get("overlap_frac", 0.0)), 1),
				"tip": "Lit by two or more projectors (%s by three)" % UiText.pct(float(_result.get("triple_frac", 0.0)), 1)},
			{"caption": "Lux per cap", "value": "%s lx" % UiText.thousands(roundi(lux_sum / float(nc))),
				"tip": "Mean light on each projector's lit patch (a cap), averaged: %s. Simplified: no hotspot, no room light." % ", ".join(parts)},
			{"caption": "Pixels on sphere", "value": UiText.pct(px_sum / float(nc), 0),
				"tip": "Share of each projector's pixels that land on the sphere (the rest spill past it), averaged"},
		])
	var has_dark := bool(_result.get("has_dark", false))
	_sync_dark_marker()
	if _hq and _tab == 0 and _sphere_mode != "coverage":
		warp_unused_frac()
	if has_dark:
		var c := DisplayRig.sphere_centre(_rig)
		var r := DisplayRig.sphere_radius(_rig)
		var dd: Vector3 = _result["dark_dir"]
		_dark_mi.position = c + dd * r * 1.01
		_dark_lbl.position = c + dd * r * 1.12
	_refresh_notes()
	_refresh_wall()


func _refresh_notes() -> void:
	var lines: Array = []
	var projs: Array = _rig.get("projectors", []) as Array
	var estimate := false
	for pr in projs:
		if str(((pr as Dictionary)["spec"] as Dictionary).get("source", "")) == "estimate":
			estimate = true
	if _tab == 2:
		estimate = str(_display.get("source", "")) == "estimate"
	if not _result.is_empty():
		var np := projs.size()
		if bool(_result.get("has_dark", false)):
			var ll: PackedFloat64Array = _result["dark_latlon"]
			var lat := float(ll[0])
			var where := I18n.t("at the bottom (on the stand)") if lat < -45.0 else (I18n.t("at the top") if lat > 45.0 else I18n.t("on the side"))
			var head := ""
			if np == 3:
				head = I18n.t("Three projectors always leave a dark region")
			elif np < 3:
				head = I18n.f("{n} cannot light a whole sphere", {"n": UiText.count(np, "projector")})
			else:
				head = I18n.t("Part of the sphere is still dark")
			lines.append(["warn", I18n.f("{head}: the biggest is {where}, near {lat}° {ns}, {lon}° {ew}; {share} of the surface is unlit.", {
				"head": head, "where": where, "lat": LocaleFormat.decimal(absf(lat), 0), "ns": "N" if lat >= 0.0 else "S",
				"lon": LocaleFormat.decimal(absf(float(ll[1])), 0), "ew": "E" if float(ll[1]) >= 0.0 else "W",
				"share": UiText.pct(float(_result["uncovered_frac"]), 1)})])
			var dp: Dictionary = _result.get("dark_poles", {}) as Dictionary
			if bool(dp.get("north", false)) and bool(dp.get("south", false)):
				lines.append(["info", I18n.t("Both poles are dark.")])
			elif bool(dp.get("north", false)):
				lines.append(["info", I18n.t("The north pole is dark.")])
			elif bool(dp.get("south", false)):
				lines.append(["info", I18n.t("The south pole is dark.")])
		else:
			lines.append(["ok", I18n.t("Every point of the sphere is lit by at least one projector.")])
		for c in _result.get("caps", []) as Array:
			var cd := c as Dictionary
			if float(cd["spill_frac"]) > 0.05:
				lines.append(["info", I18n.f("Projector {n}: {share} of its pixels miss the sphere.", {
					"n": int(cd["index"]) + 1, "share": UiText.pct(float(cd["spill_frac"]), 0)})])
		var cs: Array = _result.get("caps", []) as Array
		if _sel < cs.size():
			var sc: Dictionary = cs[_sel]
			lines.append(["info", I18n.f("Projector {n}: a pixel is {a} mm across at the middle of its lit patch and up to {b} mm at the edge.", {
				"n": _sel + 1, "a": LocaleFormat.decimal(float(sc["mm_per_px_centre"]), 1), "b": LocaleFormat.decimal(float(sc["mm_per_px_edge"]), 1)})])
		if _tab == 0 and _sphere_mode != "coverage" and str(_warp_use.get("key", "")) == DisplayRig.key_of(_rig):
			var unused := float(_warp_use["frac"])
			var flat := maxf(unused - float(_result.get("uncovered_frac", 0.0)), 0.0)
			if unused < 0.0005:
				lines.append(["ok", I18n.t("The edge blend uses the whole sphere.")])
			else:
				lines.append(["warn", I18n.f("The edge blend uses {used} of the sphere. {flat} is lit, but too flat or too near a frame's edge to carry a picture: it shows red through the lasers.", {
					"used": UiText.pct(1.0 - unused, 1), "flat": UiText.pct(flat, 1)})])
			lines.append(["info", I18n.t("Through the lasers is drawn from the 384-pixel previews, so a lens that spills most of its pixels looks soft here. Render full frame gives a projector's real picture.")])
	lines.append(["info", I18n.t("Lux is simplified: no hotspot, no room light.")])
	if estimate:
		lines.append(["warn", I18n.t("Estimated numbers — replace with your spec sheets.")])
		_shell.set_badge(I18n.t("Estimated numbers"), "warn", DisplayCatalog.NOTE)
	else:
		_shell.set_badge("")
	while _note_labels.size() < lines.size():
		var l := Label.new()
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(120, 0)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		_notes_box.add_child(l)
		_note_labels.append(l)
	for k in _note_labels.size():
		var lb := _note_labels[k] as Label
		lb.visible = k < lines.size()
		if k < lines.size():
			var ln: Array = lines[k]
			lb.name = "note_%d" % k
			lb.text = str(ln[1])
			var col := UITheme.C_TEXT_S
			if str(ln[0]) == "warn":
				col = UITheme.C_WARN
			elif str(ln[0]) == "ok":
				col = UITheme.C_OK
			lb.add_theme_color_override("font_color", col)


func _refresh_wall() -> void:
	if _wall_view == null:
		return
	var projs: Array = _rig.get("projectors", []) as Array
	var title := ""
	if not projs.is_empty():
		title = _card_title(clampi(_sel, 0, projs.size() - 1))
	_wall_view.set_data(_selected_spec(), _wall_d, title)
	_sync_wall_rows()


# ---------------------------------------------------------------------------
# The 3D scene
# ---------------------------------------------------------------------------

func _build_scene() -> void:
	_scene_root = Node3D.new()
	_scene_root.name = "DisplayRig"
	_sphere_mi = MeshInstance3D.new()
	_sphere_mi.name = "Sphere"
	var sm := SphereMesh.new()
	sm.radial_segments = 96
	sm.rings = 48
	_sphere_mi.mesh = sm
	_sphere_mat = StandardMaterial3D.new()
	_sphere_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# SphereMesh's u runs 0..1 from longitude 0 (+Z) toward +X (east) and v
	# from the north pole down, so u = lon / 360; the coverage image starts at
	# longitude -180, hence the half-turn offset (verified in the selftest).
	_sphere_mat.uv1_offset = Vector3(0.5, 0.0, 0.0)
	_sphere_mat.texture_repeat = true
	_sphere_mi.material_override = _sphere_mat
	_scene_root.add_child(_sphere_mi)
	_proj_root = Node3D.new()
	_proj_root.name = "Projectors"
	_scene_root.add_child(_proj_root)
	_lines_mesh = ImmediateMesh.new()
	_lines_mi = MeshInstance3D.new()
	_lines_mi.name = "Frustums"
	_lines_mi.mesh = _lines_mesh
	var lm := StandardMaterial3D.new()
	lm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lm.vertex_color_use_as_albedo = true
	lm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	lm.no_depth_test = false
	_lines_mi.material_override = lm
	_lines_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_scene_root.add_child(_lines_mi)
	_dark_mi = MeshInstance3D.new()
	_dark_mi.name = "DarkSpot"
	var dm := SphereMesh.new()
	dm.radius = 0.04
	dm.height = 0.08
	_dark_mi.mesh = dm
	var dmat := StandardMaterial3D.new()
	dmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dmat.albedo_color = Color(1.0, 0.1, 0.75)
	_dark_mi.material_override = dmat
	_dark_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_dark_mi.visible = false
	_scene_root.add_child(_dark_mi)
	_dark_lbl = Label3D.new()
	_dark_lbl.name = "DarkLabel"
	_dark_lbl.text = "dark spot"
	_dark_lbl.font_size = 40
	_dark_lbl.pixel_size = 0.0014
	_dark_lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_dark_lbl.no_depth_test = true
	_dark_lbl.modulate = Color(1.0, 0.35, 0.85)
	_dark_lbl.outline_size = 10
	_dark_lbl.visible = false
	_scene_root.add_child(_dark_lbl)
	_studio.show_node(_scene_root)
	_display_root = Node3D.new()
	_display_root.name = "DisplayOne"
	_display_root.visible = false
	_studio.holder.add_child(_display_root)


## Body size grows with the sphere (a 1 m sphere -> a 0.3 m projector).
func _body_scale() -> float:
	return clampf(DisplayRig.sphere_radius(_rig) / 0.5, 0.5, 4.0)


func _rebuild_scene() -> void:
	if _scene_root == null or (_rig.get("projectors", []) as Array).is_empty():
		return
	var c := DisplayRig.sphere_centre(_rig)
	var r := DisplayRig.sphere_radius(_rig)
	_sphere_mi.position = c
	var sm := _sphere_mi.mesh as SphereMesh
	sm.radius = r
	sm.height = 2.0 * r
	for ch in _proj_root.get_children():
		_proj_root.remove_child(ch)
		ch.queue_free()
	_lines_mesh.clear_surfaces()
	var projs: Array = _rig["projectors"]
	var k := _body_scale()
	_lines_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in projs.size():
		var spec: Dictionary = (projs[i] as Dictionary)["spec"]
		var xf := DisplayRig.projector_xform(_rig, i)
		var col: Color = PROJ_COLORS[i % PROJ_COLORS.size()]
		var is_sel := i == _sel
		_add_body(i, xf, col, is_sel, k)
		_add_frustum(spec, xf, c, r, Color(col.r, col.g, col.b, 0.95 if is_sel else 0.5))
	_lines_mesh.surface_end()


func _add_body(i: int, xf: Transform3D, col: Color, is_sel: bool, k: float) -> void:
	var holder := Node3D.new()
	holder.name = "P%d" % (i + 1)
	holder.transform = xf
	_proj_root.add_child(holder)
	var body := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.30, 0.14, 0.34) * k
	body.mesh = bm
	body.position = Vector3(0.0, 0.0, bm.size.z * 0.5)
	var bmat := StandardMaterial3D.new()
	bmat.albedo_color = col.lerp(Color(0.12, 0.13, 0.15), 0.35 if is_sel else 0.75)
	bmat.roughness = 0.6
	if is_sel:
		bmat.emission_enabled = true
		bmat.emission = col
		bmat.emission_energy_multiplier = 0.5
	body.material_override = bmat
	holder.add_child(body)
	var lens := MeshInstance3D.new()
	var lmesh := SphereMesh.new()
	lmesh.radius = 0.025 * k
	lmesh.height = 0.05 * k
	lens.mesh = lmesh
	var lmat := StandardMaterial3D.new()
	lmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lmat.albedo_color = Color(1, 1, 0.9)
	lens.material_override = lmat
	lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(lens)
	var lab := Label3D.new()
	lab.text = "P%d" % (i + 1)
	lab.font_size = 48
	lab.pixel_size = 0.0012 * k
	lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lab.no_depth_test = true
	lab.modulate = col
	lab.outline_size = 10
	holder.add_child(lab)
	# The label billboards, so only its position follows the body: straight
	# above the lens in WORLD space, whatever way the body is turned.
	lab.position = xf.basis.inverse() * Vector3(0.0, 0.18 * k, 0.0)
	if xf.origin.y > 0.08:
		var pole := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.012 * k
		cm.bottom_radius = 0.012 * k
		cm.height = xf.origin.y
		pole.mesh = cm
		var pmat := StandardMaterial3D.new()
		pmat.albedo_color = Color(0.2, 0.2, 0.22)
		pole.material_override = pmat
		_proj_root.add_child(pole)
		pole.position = Vector3(xf.origin.x, xf.origin.y * 0.5, xf.origin.z)


## Four lens-to-corner lines, and the image's outline where it lands on the
## sphere (only the stretches where both ends land on it).
func _add_frustum(spec: Dictionary, xf: Transform3D, c: Vector3, r: float, col: Color) -> void:
	var o := xf.origin
	var corners := [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
	var far_t := (o - c).length() + r
	for uv in corners:
		var p := _ray_point(spec, xf, o, c, r, uv, far_t)
		_line(o, p[0], col)
	var m := 24
	for e in 4:
		var a: Vector2 = corners[e]
		var b: Vector2 = corners[(e + 1) % 4]
		var prev: Array = []
		for s in range(m + 1):
			var cur := _ray_point(spec, xf, o, c, r, a.lerp(b, float(s) / float(m)), far_t)
			if s > 0 and bool(prev[1]) and bool(cur[1]):
				_line(prev[0], cur[0], col)
			prev = cur


## [point, hit_the_sphere] for pixel uv.
func _ray_point(spec: Dictionary, xf: Transform3D, o: Vector3, c: Vector3, r: float, uv: Vector2, far_t: float) -> Array:
	var dw := xf.basis * DisplayThrow.ray_dir(spec, uv)
	var t := GlobeMath.ray_sphere(o - c, dw, r)
	if t > 0.0:
		return [o + dw * t, true]
	return [o + dw * far_t, false]


func _line(a: Vector3, b: Vector3, col: Color) -> void:
	_lines_mesh.surface_set_color(col)
	_lines_mesh.surface_add_vertex(a)
	_lines_mesh.surface_set_color(col)
	_lines_mesh.surface_add_vertex(b)


func _frame_studio() -> void:
	if _tab == 2:
		_frame_display()
		return
	if _studio == null or (_rig.get("projectors", []) as Array).is_empty():
		return
	var c := DisplayRig.sphere_centre(_rig)
	var extent := DisplayRig.sphere_radius(_rig)
	for pr in _rig["projectors"]:
		extent = maxf(extent, float(((pr as Dictionary)["pose"] as Dictionary)["distance_m"]) + 0.3)
	_studio.frame_sphere(c, extent, 1.25)
	if _studio.person != null:
		_studio.person.position = Vector3(extent + 0.6, 0.875, 0.4)


func _on_studio_click(pos: Vector2, button: int) -> void:
	if button != MOUSE_BUTTON_LEFT or _scene_root == null or _tab != 0:
		return
	var ray := _studio.pick_ray_local(_scene_root, pos)
	if ray.is_empty():
		return
	var best := -1
	var best_t := INF
	var k := _body_scale()
	var projs: Array = _rig["projectors"]
	for i in projs.size():
		var xf := DisplayRig.projector_xform(_rig, i)
		var centre := xf.origin + xf.basis.z * (0.17 * k)
		var t := GlobeMath.ray_sphere((ray["origin"] as Vector3) - centre, ray["dir"] as Vector3, 0.2 * k)
		if t > 0.0 and t < best_t:
			best_t = t
			best = i
	if best >= 0:
		select_projector(best)


# ---------------------------------------------------------------------------
# Designs, save, export
# ---------------------------------------------------------------------------

func _refresh_designs() -> void:
	_entries.clear()
	for r in DisplayCatalog.rigs():
		var rd := r as Dictionary
		_entries.append({"name": str(rd["name"]), "kind": "builtin", "rig": rd["rig"], "note": str(rd.get("subtitle", ""))})
	var lib := _load_json(LIBRARY_PATH)
	for e in lib.get("designs", []) as Array:
		if e is Dictionary and str((e as Dictionary).get("kind", "")) == "rig" and (e as Dictionary).get("spec") is Dictionary:
			_entries.append({"name": "★ " + str(e.get("name", "")), "kind": "yours", "rig": e["spec"], "note": ""})
	_gallery.clear()
	for e in _entries:
		var i := _gallery.add_item(str(e["name"]), false)
		var n := ((e["rig"] as Dictionary).get("projectors", []) as Array).size()
		var note := str(e.get("note", ""))
		_gallery.set_item_subtitle(i, note if note != "" else UiText.count(n, "projector"))
		if note != "":
			_gallery.set_item_tooltip(i, note)


func _on_design_picked(i: int) -> void:
	if i < 0 or i >= _entries.size():
		return
	if _tab == 2:
		set_tab(0)
	_push_undo()
	_rig = DisplayRig.resolve((_entries[i]["rig"] as Dictionary).duplicate(true))
	_sel = 0
	_coalesce_key = ""
	_rebuild_cards()
	_rebuild_sel_buttons()
	_sync_all()
	_rebuild_scene()
	_frame_studio()
	_mark_dirty()
	_refresh_wall()


func _on_forget() -> void:
	var sel := _gallery.get_selected_items()
	if sel.is_empty():
		return
	var e: Dictionary = _entries[sel[0]]
	if str(e["kind"]) != "yours":
		_say("Only your own designs (★) can be forgotten.")
		return
	var nm := str(e["name"]).trim_prefix("★ ")
	var lib := _load_json(LIBRARY_PATH)
	var kept: Array = []
	for d in lib.get("designs", []) as Array:
		if not (d is Dictionary and str(d.get("kind", "")) == "rig" and str(d.get("name", "")) == nm):
			kept.append(d)
	lib["designs"] = kept
	_save_json(LIBRARY_PATH, lib)
	_refresh_designs()


func save_design() -> void:
	var lib := _load_json(LIBRARY_PATH)
	lib["v"] = 1
	if _tab == 2 and not _display.is_empty():
		var dn := str(_display.get("name", "Display")).strip_edges()
		var dkept: Array = []
		for e in lib.get("designs", []) as Array:
			if not (e is Dictionary and str(e.get("kind", "")) == "display" and str(e.get("name", "")) == dn):
				dkept.append(e)
		dkept.append({"id": _slug(dn), "name": dn, "kind": "display", "spec": DisplaySpec.resolve(_display.duplicate(true))})
		lib["designs"] = dkept
		_save_json(LIBRARY_PATH, lib)
		_say("Saved \"%s\" in your library (Library > Screens and projectors)." % dn)
		return
	var nm := str(_rig.get("name", "Display rig")).strip_edges()
	var kept: Array = []
	for e in lib.get("designs", []) as Array:
		if not (e is Dictionary and str(e.get("kind", "")) == "rig" and str(e.get("name", "")) == nm):
			kept.append(e)
	kept.append({"id": _slug(nm), "name": nm, "kind": "rig", "spec": DisplayRig.resolve(_rig)})
	lib["designs"] = kept
	_save_json(LIBRARY_PATH, lib)
	_refresh_designs()
	_say("Saved \"%s\" in your library." % nm)


## The coverage numbers (JSON) and the coverage map (PNG) under
## user://displaylab_designs/<name>/. Returns the folder.
func export_files() -> String:
	var res := solve_now()
	var dir := EXPORT_DIR + "/" + _slug(str(_rig.get("name", "rig")))
	DirAccess.make_dir_recursive_absolute(dir)
	var doc := {
		"name": str(_rig.get("name", "")), "rig": DisplaySpec.to_json_safe(_rig),
		"coverage": DisplaySpec.to_json_safe(res), "note": DisplayCatalog.NOTE,
	}
	var f := FileAccess.open(dir + "/coverage.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(doc, "\t"))
	DisplayCoverage.coverage_image(_rig, 512, 256).save_png(dir + "/coverage.png")
	_say("Wrote the coverage numbers and map to %s" % ProjectSettings.globalize_path(dir))
	return dir


func _say(t: String) -> void:
	if _status != null:
		_status.text = t
		_status.tooltip_text = t


static func _slug(s: String) -> String:
	var out := s.to_lower().strip_edges().replace(" ", "_").validate_filename()
	return out if out != "" else "rig"


static func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var v: Variant = JSON.parse_string(f.get_as_text())
	return v as Dictionary if v is Dictionary else {}


static func _save_json(path: String, data: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "\t"))


# ---------------------------------------------------------------------------
# The Display tab: one screen or projector, lit, and Place in world
# ---------------------------------------------------------------------------

## The display the Display tab shows (a resolved display_spec).
func display() -> Dictionary:
	return _display


## The model drawn on the Display tab (DisplayBuilder's root).
func display_node() -> Node3D:
	return _display_model


## {screen_energy, light_energy} of the studio's display now.
func display_state() -> Dictionary:
	return _display_state


## Start the display from a catalog row (a screen or a projector).
func set_display_preset(id: String) -> bool:
	var fresh := DisplayCatalog.spec_of(id)
	if fresh.is_empty():
		return false
	_push_undo()
	_coalesce_key = ""
	_display = fresh
	if DisplayBuilder.is_projector(fresh):
		# A preview wall where the picture is about two metres wide.
		_display_wall_d = clampf(DisplayThrow.distance_for_width(fresh, 2.0), 0.1, 30.0)
	_after_display_edit(true)
	return true


## Write one value of the display. Paths are the display_spec's own
## ("panel.diag_in", "panel.nits", "projector.throw_ratio",
## "projector.offset_v", "projector.lumens", "sheet_w", "mount", "feed.id")
## plus the studio's own, which are not part of the spec: "preview.wall_m"
## (how far the preview wall stands from a projector's lens), "preview.night"
## and "preview.on". A spec edit marks the numbers as yours.
func set_display_field(path: String, value: Variant, coalesce: bool = false) -> bool:
	if path == "preview.wall_m":
		_display_wall_d = clampf(float(value), 0.1, 30.0)
		_after_display_edit(false)
		return true
	if path == "preview.night":
		_display_night = bool(value)
		_apply_studio_mood()
		_after_display_edit(false)
		return true
	if path == "preview.on":
		_display_on = bool(value)
		_after_display_edit(false)
		return true
	var trial := _display.duplicate(true)
	var parts := path.split(".")
	if parts.size() == 1:
		trial[parts[0]] = value
	elif parts.size() == 2:
		if not (trial.get(parts[0]) is Dictionary):
			trial[parts[0]] = {}
		(trial[parts[0]] as Dictionary)[parts[1]] = value
		if parts[0] == "feed" and parts[1] == "id":
			# The picture picker: a built-in test picture.
			(trial["feed"] as Dictionary)["kind"] = "pattern"
	else:
		return false
	if not path.begins_with("feed") and path != "mount" and path != "brightness":
		trial["source"] = "user"
		trial["verify"] = false
	var key := "display." + path
	var now := Time.get_ticks_msec() / 1000.0
	if not (coalesce and key == _coalesce_key and now < _coalesce_until):
		_push_undo()
	_coalesce_key = key
	_coalesce_until = now + COALESCE_S
	_display = DisplaySpec.resolve(trial)
	_after_display_edit(false)
	return true


## Hand the display to the world: the placement ghost follows the crosshair
## and a click sets it down (the record carries `display_spec`).
func place_in_world() -> bool:
	var main := get_tree().current_scene
	if main == null or not main.has_method("open_displaylab"):
		_say("Placing needs a world.")
		return false
	var spec := DisplaySpec.resolve(_display.duplicate(true))
	var r: Dictionary = PlacedPropService.begin_placement(main, DisplayBuilder.MODEL_ID,
		{"record_extra": {"display_spec": spec, "collision_enabled": true}})
	if not bool(r.get("ok", true)):
		_say(str(r.get("error", "Could not start placing.")))
		return false
	close()
	return true


## Choose what the screen shows (DisplayFeed.KINDS). A new kind starts with its
## default id; `id` / `opts` name a clip file, a map layer, a snapshot, a fixed
## sim-camera view. The built-in picture is picked with the Picture row.
func set_display_feed(kind: String, id: String = "", opts: Dictionary = {}) -> bool:
	if not DisplayFeed.KINDS.has(kind):
		return false
	var fid := id
	if fid == "":
		match kind:
			"pattern":
				fid = DisplayBuilder.pattern_of(_display)
			"globe":
				fid = "grid"
			"snapshot":
				fid = _snapshot_stem()
	var trial := _display.duplicate(true)
	trial["feed"] = DisplayFeed.parse({"kind": kind, "id": fid, "opts": opts})
	_push_undo()
	_coalesce_key = ""
	_display = DisplaySpec.resolve(trial)
	_after_display_edit(false)
	return true


func _snapshot_stem() -> String:
	return _bound_prop_id if not _bound_prop_id.is_empty() else "design"


## One picture of the graph view for a Snapshot feed: saved under
## user://displaylab_snapshots/ (the placed display's id, else "design") and
## shown as a still. The Lab steps out of the way for the few frames it takes;
## the graph is opened if it is shut and shut again. Await it.
func snapshot_graph() -> String:
	var bus := DisplayFeedBus.find()
	if bus == null:
		_say("Snapshots need a world (the feed bus is part of it).")
		return ""
	var stem := _snapshot_stem()
	_say("Taking a snapshot of the graph...")
	var hide: Array = []
	if get_parent() is CanvasLayer:
		hide.append(get_parent())
	var path: String = await bus.capture_graph_snapshot(stem, hide)
	if path == "":
		_say("There was no graph to take a snapshot of.")
		return ""
	var feed := {"kind": "snapshot", "id": stem}
	if DisplayFeed.parse(_display.get("feed"))["kind"] != "snapshot" or str(DisplayFeed.parse(_display.get("feed"))["id"]) != stem:
		set_display_feed("snapshot", stem)
	bus.reload(feed)
	_poll_studio_feed()
	_say("Saved the snapshot: %s" % ProjectSettings.globalize_path(path))
	return path


## A line about the feed's state for the Display tab's notes.
func _feed_note(f: Dictionary) -> String:
	match str(f["kind"]):
		"webcam":
			if CameraFeedPick.feeds().is_empty():
				return I18n.t("No camera was found: it shows a dark card until one is connected (an OBS virtual camera is picked first).")
			return I18n.t("Shows the OBS virtual camera if there is one, else the first camera.")
		"clip":
			var p := str(f["id"])
			if p == "":
				return I18n.t("Type the path of a Theora .ogv file.")
			if not FileAccess.file_exists(p):
				return I18n.t("That file was not found.")
			return I18n.t("Plays only while you are near the screen; silent.")
		"simcam":
			return I18n.t("Looks out from 2 m in front of the screen (a placed copy keeps its own view). Updates only while you are near it and facing it.")
		"status":
			return I18n.t("Battery, solar, load, clock and open alarms, read once a second while it is watched.")
		"snapshot":
			if not FileAccess.file_exists("%s/%s.png" % [DisplayFeed.SNAPSHOT_DIR, _snapshot_stem()]):
				return I18n.t("No snapshot yet: press the button to take one.")
	return ""


# ---------------------------------------------------------------------------
# The studio as a consumer of the feed bus
# ---------------------------------------------------------------------------

## Acquire / switch / release the studio's feed and tell the bus how it is
## watched (the Display tab open and visible = near and on screen). Returns the
## texture to draw (null for a built-in pattern).
func _sync_studio_feed() -> Texture2D:
	var f := DisplayFeed.parse(_display.get("feed"))
	var kind := str(f["kind"])
	var bus := DisplayFeedBus.find()
	if kind == "pattern" or bus == null or _display.is_empty():
		_release_studio_feed()
		return null
	var key := DisplayFeed.key_of(f)
	if key != _feed_key:
		bus.release(STUDIO_CONSUMER)
		_feed_tex = bus.acquire(f, STUDIO_CONSUMER)
		_feed_key = key
	else:
		_feed_tex = bus.texture_of(STUDIO_CONSUMER)
	var watching := _active and _tab == 2 and is_visible_in_tree()
	bus.set_demand(STUDIO_CONSUMER, DisplayFeed.rate_hz(kind, _display_on, true, 0.0, watching))
	return _feed_tex


func _release_studio_feed() -> void:
	if _feed_key != "":
		var bus := DisplayFeedBus.find()
		if bus != null:
			bus.release(STUDIO_CONSUMER)
	_feed_key = ""
	_feed_tex = null


## Twice a second: keep the studio's demand current and pick up a texture the
## bus swapped (a clip starting, a camera coming back from a still).
func _poll_studio_feed() -> void:
	if _display_model == null or not _active:
		return
	var before := _feed_tex
	var tex := _sync_studio_feed()
	if tex != before:
		_apply_studio_tex(tex)


func _apply_studio_tex(tex: Texture2D) -> void:
	if _display_model == null:
		return
	var shown: Texture2D = tex if tex != null else DisplayPatterns.texture(DisplayBuilder.pattern_of(_display))
	var screen := _display_model.get_node_or_null(DisplayBuilder.SCREEN_NODE) as MeshInstance3D
	if screen != null and screen.material_override is ShaderMaterial:
		(screen.material_override as ShaderMaterial).set_shader_parameter("tex", shown)
	if _display_root != null:
		var patch := _display_root.get_node_or_null("Patch") as MeshInstance3D
		if patch != null and patch.material_override is ShaderMaterial:
			(patch.material_override as ShaderMaterial).set_shader_parameter("tex", shown)


## The texture the studio's screen is drawing now (checks).
func studio_feed_texture() -> Texture2D:
	return _feed_tex


func _after_display_edit(frame: bool) -> void:
	_sync_display_rows()
	_rebuild_display()
	_refresh_display_tiles()
	_refresh_notes()
	if frame and _tab == 2:
		_frame_studio()
	if _shell != null:
		_shell.set_undo_state(not _undo.is_empty(), not _redo.is_empty())


func _build_display_section(box: VBoxContainer) -> void:
	_display_sec = Collapsible.make("Display", true)
	_display_sec.name = "display_section"
	box.add_child(_display_sec)
	var body := _display_sec.body
	var pick_lbl := Label.new()
	pick_lbl.text = "Pick a screen or a projector"
	pick_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	pick_lbl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	body.add_child(pick_lbl)
	var list := VBoxContainer.new()
	list.name = "d_pick"
	list.add_theme_constant_override("separation", 2)
	body.add_child(list)
	for r in DisplayCatalog.all():
		var rd := r as Dictionary
		var id := str(rd["id"])
		if id == "proj_ref_030":
			continue
		var b := Button.new()
		b.name = "d_pick_%s" % id
		b.text = str(rd["name"])
		b.toggle_mode = true
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.focus_mode = Control.FOCUS_NONE
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.clip_text = true
		var sp := rd["spec"] as Dictionary
		var tip := ""
		if str(rd["kind"]) == "projector":
			tip = "%s lm, throw ratio %s, %s W (estimated)" % [UiText.thousands(roundi(float((sp["projector"] as Dictionary)["lumens"]))),
				LocaleFormat.decimal(float((sp["projector"] as Dictionary)["throw_ratio"]), 2), UiText.thousands(roundi(float(sp["sheet_w"])))]
		else:
			tip = "%s nits, %s W (estimated)" % [UiText.thousands(roundi(float((sp["panel"] as Dictionary)["nits"]))), UiText.thousands(roundi(float(sp["sheet_w"])))]
		UiIcons.apply(b, "projector" if str(rd["kind"]) == "projector" else "monitor", tip)
		UITheme.style_button(b)
		b.pressed.connect(func() -> void: set_display_preset(id))
		list.add_child(b)
		_display_pick[id] = b
	var rows := _display_rows
	rows["diag"] = FormRow.spin("Diagonal", 3.0, 300.0, 0.5, "in", func(v: float) -> void:
		set_display_field("panel.diag_in", v, true), "Corner to corner across the lit screen", "d_diag")
	rows["brightness"] = FormRow.slider("Brightness", 0.0, 100.0, 100.0, 1.0, "%", func(v: float) -> void:
		set_display_field("brightness", v / 100.0, true),
		"How bright it is run: the picture and the watts it draws follow (power is a floor plus this share of the sheet watts)", "d_brightness")
	rows["nits"] = FormRow.spin("Peak luminance", 20.0, 6000.0, 10.0, "nits", func(v: float) -> void:
		set_display_field("panel.nits", v, true), "Full-white luminance from the spec sheet (candela per square metre)", "d_nits")
	rows["throw"] = FormRow.spin("Throw ratio", 0.05, 3.0, 0.01, "", func(v: float) -> void:
		set_display_field("projector.throw_ratio", v, true), "Distance to the picture ÷ the picture's width. Small = short throw.", "d_throw")
	rows["offset_v"] = FormRow.spin("Lens shift up", -300.0, 300.0, 5.0, "%", func(v: float) -> void:
		set_display_field("projector.offset_v", v / 100.0, true), "How far the picture's centre stands above the lens axis, in % of half its height", "d_offset_v")
	rows["lumens"] = FormRow.spin("Light output", 0.0, 20000.0, 50.0, "lm", func(v: float) -> void:
		set_display_field("projector.lumens", v, true), "ANSI lumens from the spec sheet", "d_lumens")
	rows["sheet_w"] = FormRow.spin("Power (sheet)", 0.0, 3000.0, 1.0, "W", func(v: float) -> void:
		set_display_field("sheet_w", v, true), "Watts from the spec sheet at full brightness", "d_sheet_w")
	rows["mount"] = FormRow.option("Mount", [["stand", "On its stand"], ["wall", "Wall bracket"], ["ceiling", "Ceiling pole"]], func(meta: Variant) -> void:
		set_display_field("mount", str(meta)), "A wall or ceiling mount stands on the ground when placed: raise it with the prop editor", "d_mount")
	var feed_items: Array = []
	for fk in DisplayFeed.KINDS:
		feed_items.append([fk, str(DisplayFeed.LABELS[fk])])
	rows["feed"] = FormRow.option("Shows", feed_items, func(meta: Variant) -> void:
		set_display_feed(str(meta)),
		"What the screen shows. Live ones (camera, clip, sim camera, status board) only run while you are near it and it is on screen.", "d_feed")
	rows["pattern"] = FormRow.option("Picture", [["bars", "Colour bars"], ["grid", "Alignment grid"], ["logo", "Sunrise card"]], func(meta: Variant) -> void:
		set_display_field("feed.id", str(meta)), "The built-in test picture", "d_pattern")
	rows["clip"] = FormRow.text_edit("Clip file", "user://clip.ogv", Callable(),
		"A Theora video (.ogv). Type or paste a res:// or user:// path and press Enter.", "d_clip")
	var clip_edit := (rows["clip"] as FormRow).control as LineEdit
	clip_edit.text_submitted.connect(func(t: String) -> void: set_display_feed("clip", t.strip_edges()))
	rows["globe"] = FormRow.option("Map layer", [["grid", str(DisplayFeed.GLOBE_LABELS["grid"])], ["pvout", str(DisplayFeed.GLOBE_LABELS["pvout"])],
		["ghi", str(DisplayFeed.GLOBE_LABELS["ghi"])]], func(meta: Variant) -> void:
		set_display_feed("globe", str(meta)), "The Earth as a flat map. The sphere warp comes later; the grid marks the equator (amber), 0 (green) and 90 E (magenta).", "d_globe")
	var snap_btn := Button.new()
	snap_btn.text = "Take a snapshot of the graph"
	snap_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(snap_btn)
	snap_btn.pressed.connect(func() -> void: snapshot_graph())
	rows["snapshot"] = FormRow.make("Graph", snap_btn, "Saves one picture of the graph view; the screen shows that still, never the live graph.", "", "d_snapshot")
	rows["wall"] = FormRow.spin("Preview wall", 0.1, 30.0, 0.05, "m", func(v: float) -> void:
		set_display_field("preview.wall_m", v, true), "How far the studio's wall stands from the lens. In the world the picture lands on whatever the projector faces.", "d_wall")
	rows["night"] = FormRow.check("Studio", "At night", func(on: bool) -> void:
		set_display_field("preview.night", on), "By day a screen reads dimmer and a projected picture washes out", "d_night")
	rows["on"] = FormRow.check("Power", "Switched on", func(on: bool) -> void:
		set_display_field("preview.on", on), "See it switched off (the studio only: it is placed switched on)", "d_on")
	for k in ["brightness", "diag", "nits", "throw", "offset_v", "lumens", "sheet_w", "mount", "feed", "pattern", "clip", "globe", "snapshot", "wall", "night", "on"]:
		body.add_child(rows[k] as FormRow)
	_display_note = Label.new()
	_display_note.name = "d_note"
	_display_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_display_note.custom_minimum_size = Vector2(120, 0)
	_display_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_display_note.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_display_note.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	body.add_child(_display_note)


func _sync_display_rows() -> void:
	if _display_rows.is_empty() or _display.is_empty():
		return
	var proj := DisplayBuilder.is_projector(_display)
	var rows := _display_rows
	for k in ["diag", "nits"]:
		(rows[k] as FormRow).visible = not proj
	for k in ["throw", "offset_v", "lumens", "wall"]:
		(rows[k] as FormRow).visible = proj
	if proj:
		var pj: Dictionary = _display["projector"]
		(rows["throw"] as FormRow).set_value(float(pj["throw_ratio"]))
		(rows["offset_v"] as FormRow).set_value(float(pj["offset_v"]) * 100.0)
		(rows["lumens"] as FormRow).set_value(float(pj["lumens"]))
		(rows["wall"] as FormRow).set_value(_display_wall_d)
	else:
		var pn: Dictionary = _display["panel"]
		(rows["diag"] as FormRow).set_value(float(pn["diag_in"]))
		(rows["nits"] as FormRow).set_value(float(pn["nits"]))
	(rows["sheet_w"] as FormRow).set_value(float(_display.get("sheet_w", 0.0)))
	(rows["brightness"] as FormRow).set_value(roundf(float(_display.get("brightness", 1.0)) * 100.0))
	var mount := str(_display.get("mount", "stand"))
	(rows["mount"] as FormRow).set_value(mount if mount != "floor" else "stand")
	var fd := DisplayFeed.parse(_display.get("feed"))
	var fkind := str(fd["kind"])
	(rows["feed"] as FormRow).set_value(fkind)
	(rows["pattern"] as FormRow).set_value(DisplayBuilder.pattern_of(_display))
	(rows["pattern"] as FormRow).visible = fkind == "pattern"
	(rows["clip"] as FormRow).visible = fkind == "clip"
	(rows["clip"] as FormRow).set_value(str(fd["id"]) if fkind == "clip" else "")
	(rows["globe"] as FormRow).visible = fkind == "globe"
	if fkind == "globe":
		(rows["globe"] as FormRow).set_value(str(fd["id"]))
	(rows["snapshot"] as FormRow).visible = fkind == "snapshot"
	(rows["night"] as FormRow).set_value(_display_night)
	(rows["on"] as FormRow).set_value(_display_on)
	var pid := str(_display.get("preset_id", ""))
	var stock := str(_display.get("source", "")) != "user"
	for id in _display_pick:
		(_display_pick[id] as Button).set_pressed_no_signal(stock and str(id) == pid)
	if _display_sec != null:
		_display_sec.title = "Display · %s" % str(_display.get("name", ""))
	if _display_note != null:
		var lines := PackedStringArray()
		if str(_display.get("source", "")) == "estimate":
			lines.append(I18n.t("Estimated numbers — replace with your spec sheets."))
		lines.append(I18n.t("The glow and the light it throws into the room are a look, not a measurement: the game's lights are not in lumens."))
		if proj:
			lines.append(I18n.t("Placed in the world, the picture lands on the first flat thing the lens faces: a container, a screen, a placed wall. Buildings from the map have nothing for it to land on yet."))
		var fnote := _feed_note(fd)
		if fnote != "":
			lines.append(fnote)
		_display_note.text = "\n".join(lines)


func _refresh_display_tiles() -> void:
	if _tab != 2 or _col == null or _display.is_empty():
		return
	var s := _display
	var watts := DisplaySpec.watts_at(s, float(s.get("brightness", 1.0)))
	var power := {"caption": "Power", "value": UiText.num(watts, "W"),
		"tip": "Wall watts at this brightness (an estimate from the sheet watts); %s W on standby" % LocaleFormat.decimal(float(s.get("standby_w", 0.0)), 1)}
	if DisplayBuilder.is_projector(s):
		var im := DisplayThrow.image_on_wall(s, _display_wall_d)
		_col.set_tiles([
			{"caption": "Picture", "value": "%s\"" % LocaleFormat.decimal(float(im["diag_in"]), 1),
				"tip": "Diagonal of the picture on a wall %s m from the lens (%s × %s m)" % [LocaleFormat.decimal(_display_wall_d, 2),
					LocaleFormat.decimal(float(im["w_m"]), 2), LocaleFormat.decimal(float(im["h_m"]), 2)]},
			{"caption": "On the wall", "value": "%s lx" % UiText.thousands(roundi(float(im["lux"]))),
				"tip": "Mean light on that wall. Simplified: a matte wall, no hotspot, no room light."},
			{"caption": "Light output", "value": "%s lm" % UiText.thousands(roundi(DisplaySpec.lumens_at(s, float(s.get("brightness", 1.0))))),
				"tip": "ANSI lumens at this brightness"},
			power])
	else:
		var sz := DisplaySpec.panel_size_m(s)
		_col.set_tiles([
			{"caption": "Screen", "value": "%s\"" % LocaleFormat.decimal(float((s["panel"] as Dictionary)["diag_in"]), 1),
				"tip": "%s × %s m of lit screen" % [LocaleFormat.decimal(sz.x, 3), LocaleFormat.decimal(sz.y, 3)]},
			{"caption": "Brightness", "value": "%s nits" % UiText.thousands(roundi(float((s["panel"] as Dictionary)["nits"]))),
				"tip": "Full-white luminance"},
			{"caption": "Light", "value": "%s lm" % UiText.thousands(roundi(DisplaySpec.panel_lumens(s, float(s.get("brightness", 1.0))))),
				"tip": "What a full-white screen sends into the room (π × nits × area)"},
			power])


## The Display tab's scene: the model with its light, lit as a placed one is
## (DisplayBuilder.apply_state), a wall behind a screen, and for a projector a
## wall at the preview distance with its picture on it (the same patch maths
## as the placed projector's).
func _rebuild_display() -> void:
	if _display_root == null or _display.is_empty():
		return
	for c in _display_root.get_children():
		_display_root.remove_child(c)
		c.queue_free()
	var s := _display
	_display_model = DisplayBuilder.build_node(s, "Display")
	_display_root.add_child(_display_model)
	_display_model.add_child(DisplayBuilder.make_light(s))
	var night := 1.0 if _display_night else 0.0
	var ftex := _sync_studio_feed()
	_display_state = DisplayBuilder.apply_state(_display_model, s, _display_on, night, ftex)
	var wall_mat := StandardMaterial3D.new()
	wall_mat.albedo_color = Color(0.80, 0.79, 0.76)
	wall_mat.roughness = 0.95
	var wall := MeshInstance3D.new()
	wall.name = "PreviewWall"
	var bm := BoxMesh.new()
	wall.mesh = bm
	wall.material_override = wall_mat
	_display_root.add_child(wall)
	if DisplayBuilder.is_projector(s):
		var lens := DisplayBuilder.lens_local(s)
		var im := DisplayThrow.image_on_wall(s, _display_wall_d)
		var wz := lens.z - _display_wall_d
		var top := maxf(lens.y + float(im["top_m"]) + 0.4, 1.6)
		bm.size = Vector3(maxf(float(im["w_m"]) + 1.0, 2.0), top, 0.06)
		wall.position = Vector3(float(im["centre_right_m"]), top * 0.5, wz - 0.03)
		var grid := DisplayBuilder.patch_grid_on_plane(Transform3D(Basis.IDENTITY, lens), s, Plane(Vector3(0, 0, 1), Vector3(0, 0, wz)))
		if not grid.is_empty():
			var patch := MeshInstance3D.new()
			patch.name = "Patch"
			patch.mesh = DisplayBuilder.patch_mesh(grid, Vector3.ZERO)
			var pm := DisplayBuilder.patch_material(DisplayBuilder.pattern_of(s))
			pm.set_shader_parameter("gain", DisplayPhoto.patch_exposure(night) if _display_on else 0.0)
			if ftex != null:
				pm.set_shader_parameter("tex", ftex)
			patch.material_override = pm
			patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_display_root.add_child(patch)
	else:
		var d := DisplayBuilder.panel_dims(s)
		var c: Vector3 = d["centre"]
		var top2 := maxf(c.y + float(d["h"]) * 0.5 + 0.7, 1.6)
		bm.size = Vector3(float(d["w"]) + 1.8, top2, 0.06)
		wall.position = Vector3(0.0, top2 * 0.5, -float(d["thick"]) * 0.5 - 0.33)


func _frame_display() -> void:
	if _studio == null or _display.is_empty():
		return
	var s := _display
	var centre := Vector3.ZERO
	var extent := 1.0
	if DisplayBuilder.is_projector(s):
		var lens := DisplayBuilder.lens_local(s)
		var im := DisplayThrow.image_on_wall(s, _display_wall_d)
		var top := lens.y + float(im["top_m"])
		centre = Vector3(float(im["centre_right_m"]) * 0.5, maxf(top, 0.6) * 0.5, lens.z - _display_wall_d * 0.5)
		extent = maxf(maxf(float(im["w_m"]), top) * 0.6, _display_wall_d * 0.7) + 0.3
	else:
		var d := DisplayBuilder.panel_dims(s)
		centre = d["centre"] as Vector3
		extent = maxf(float(d["w"]), float(d["h"])) * 0.62 + 0.3
	_studio.frame_sphere(centre, extent, 1.25)
	if _studio.person != null:
		# Beside the screen on the far side from the home camera (which looks
		# from the front right): on the near side the figure stood next to the
		# lens and filled the edge of the view as a black blob.
		_studio.person.position = Vector3(centre.x - extent - 0.3, 0.875, centre.z - 0.2)


## The studio by tab: the showroom for the rig, and for the Display tab an
## evening room with the game's own glow settings (Main's night numbers: only
## pixels brighter than the threshold bloom), so the screen reads as lit.
func _apply_studio_mood() -> void:
	if _studio == null or _studio.environment == null:
		return
	var e := _studio.environment
	if _env_saved.is_empty():
		_env_saved = {"ambient": e.ambient_light_energy, "bg": e.background_energy_multiplier, "fog": e.fog_enabled,
			"key": _studio.key_light.light_energy, "fill": _studio.fill_light.light_energy}
	var on_tab := _tab == 2
	var dark := on_tab and _display_night
	e.glow_enabled = on_tab
	e.glow_bloom = 0.0
	e.glow_strength = 0.85
	e.glow_hdr_scale = 2.0
	e.glow_hdr_luminance_cap = 8.0
	e.glow_intensity = 1.4 if dark else 0.3
	e.glow_hdr_threshold = 0.6 if dark else 1.5
	e.ambient_light_energy = 0.12 if dark else float(_env_saved["ambient"])
	e.background_energy_multiplier = 0.05 if dark else float(_env_saved["bg"])
	e.fog_enabled = false if dark else bool(_env_saved["fog"])
	_studio.key_light.light_energy = 0.08 if dark else float(_env_saved["key"])
	_studio.fill_light.light_energy = 0.03 if dark else float(_env_saved["fill"])
	_studio.update_camera()


# ---------------------------------------------------------------------------
# The sphere's globe modes (Phase 4): the spinning map, each projector's
# frame, and what the frames add up to. Every number is DisplayWarp's.
# ---------------------------------------------------------------------------

func _build_sphere_bar(col: Control) -> void:
	_sphere_bar = HFlowContainer.new()
	_sphere_bar.name = "sphere_bar"
	_sphere_bar.add_theme_constant_override("h_separation", UITheme.SPACE_SM)
	_sphere_bar.add_theme_constant_override("v_separation", UITheme.SPACE_XS)
	col.add_child(_sphere_bar)
	var grp := ButtonGroup.new()
	for m in [["coverage", "Coverage", "How many projectors light each point: red none, white one, amber two, green three or more"],
			["audience", "Audience", "The map as the audience should see it on the sphere"],
			["lasers", "Through the lasers", "What the projectors' frames add up to on the sphere; red where no usable light lands"],
			["difference", "Difference", "Audience minus lasers: black where they agree, red where no usable light lands"]]:
		var b := Button.new()
		var id := str(m[0])
		b.name = "sphere_mode_%s" % id
		b.text = str(m[1])
		b.tooltip_text = str(m[2])
		b.toggle_mode = true
		b.button_group = grp
		b.focus_mode = Control.FOCUS_NONE
		UITheme.style_button(b)
		b.set_pressed_no_signal(id == "coverage")
		b.pressed.connect(func() -> void: set_sphere_mode(id))
		_sphere_bar.add_child(b)
		_mode_btns[id] = b
	_play_btn = Button.new()
	_play_btn.name = "sphere_play"
	_play_btn.text = "Play"
	_play_btn.focus_mode = Control.FOCUS_NONE
	UiIcons.apply(_play_btn, "play", "Spin the map (or stop it)")
	UITheme.style_button(_play_btn)
	_play_btn.pressed.connect(func() -> void: set_spin_playing(not _spin_playing))
	_sphere_bar.add_child(_play_btn)
	var spin_lbl := Label.new()
	spin_lbl.text = "Spin"
	spin_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	spin_lbl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_sphere_bar.add_child(spin_lbl)
	_spin_box = SpinBox.new()
	_spin_box.name = "sphere_spin"
	_spin_box.min_value = -DisplayRig.MAX_SPIN_DEG_PER_S
	_spin_box.max_value = DisplayRig.MAX_SPIN_DEG_PER_S
	_spin_box.step = 0.5
	_spin_box.suffix = "°/s"
	_spin_box.select_all_on_focus = true
	_spin_box.tooltip_text = "How fast the map turns, in degrees a second. Positive turns it east, the way the Earth turns."
	_spin_box.value_changed.connect(func(v: float) -> void: set_field("globe.spin_deg_per_s", v, true))
	_sphere_bar.add_child(_spin_box)
	_layer_opt = OptionButton.new()
	_layer_opt.name = "sphere_layer"
	_layer_opt.tooltip_text = "The map on the sphere"
	for i in DisplayFeed.GLOBE_LAYERS.size():
		var lid := str(DisplayFeed.GLOBE_LAYERS[i])
		_layer_opt.add_item(str(DisplayFeed.GLOBE_LABELS.get(lid, lid)), i)
		_layer_opt.set_item_metadata(i, lid)
	_layer_opt.item_selected.connect(func(idx: int) -> void: set_field("globe.layer", str(_layer_opt.get_item_metadata(idx))))
	_sphere_bar.add_child(_layer_opt)
	_full_btn = Button.new()
	_full_btn.name = "sphere_full_frame"
	_full_btn.text = "Render full frame"
	_full_btn.focus_mode = Control.FOCUS_NONE
	UiIcons.apply(_full_btn, "download", "Render the selected projector's frame at its full resolution and save it as a PNG")
	UITheme.style_button(_full_btn)
	_full_btn.pressed.connect(func() -> void: render_full_frame(_sel))
	_sphere_bar.add_child(_full_btn)
	_globe_ctl = [_play_btn, spin_lbl, _spin_box, _layer_opt, _full_btn]
	for c in _globe_ctl:
		(c as Control).visible = false


## The row of frames under the studio: what each projector must show.
func _build_frames_row(col: Control) -> void:
	_frames_row = HBoxContainer.new()
	_frames_row.name = "laser_frames"
	_frames_row.add_theme_constant_override("separation", UITheme.SPACE_SM)
	_frames_row.visible = false
	col.add_child(_frames_row)
	for i in DisplayWarp.MAX_PROJ:
		var cell := VBoxContainer.new()
		cell.name = "laser_cell_%d" % i
		cell.add_theme_constant_override("separation", 2)
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_frames_row.add_child(cell)
		var tr := TextureRect.new()
		tr.name = "laser_frame_%d" % i
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.custom_minimum_size = Vector2(120, FRAME_ROW_H)
		tr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tr.mouse_filter = Control.MOUSE_FILTER_STOP
		tr.tooltip_text = "The frame projector %d must show (click to select it)" % (i + 1)
		tr.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and (e as InputEventMouseButton).pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
				select_projector(i))
		cell.add_child(tr)
		var lb := Label.new()
		lb.name = "laser_label_%d" % i
		lb.text = "P%d" % (i + 1)
		lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lb.add_theme_font_size_override("font_size", UITheme.FONT_XS)
		lb.add_theme_color_override("font_color", PROJ_COLORS[i % PROJ_COLORS.size()])
		cell.add_child(lb)
		_frame_cells.append({"cell": cell, "tr": tr, "label": lb})


func _sync_frames_row() -> void:
	if _frames_row == null:
		return
	var n := (_rig.get("projectors", []) as Array).size()
	for i in _frame_cells.size():
		var fc: Dictionary = _frame_cells[i]
		(fc["cell"] as Control).visible = i < n
		(fc["label"] as Label).text = ("P%d (selected)" if i == _sel else "P%d") % (i + 1)
		(fc["tr"] as Control).modulate = Color(1, 1, 1) if i == _sel else Color(0.82, 0.82, 0.82)


func _build_blend_section(box: Control) -> Collapsible:
	var sec := Collapsible.make("Edge blend", false)
	sec.name = "blend_section"
	box.add_child(sec)
	var on_ramp := func(v: float) -> void: set_field("blend.ramp", v / 100.0, true)
	var ramp := FormRow.spin("Edge ramp", 1.0, 90.0, 1.0, "%", on_ramp,
		"How far in from a frame's edge a projector fades out, as a share of half its image. Wider hides seams better and wastes more pixels.", "blend_ramp")
	sec.body.add_child(ramp)
	_blend_rows["ramp"] = ramp
	var on_graze := func(v: float) -> void: set_field("blend.graze_cos", cos(deg_to_rad(v)), true)
	var graze := FormRow.spin("Flattest angle", 32.0, 90.0, 0.5, "°", on_graze,
		"Light that meets the surface flatter than this many degrees from head on is not used: it is stretched too thin to carry a picture.", "blend_graze")
	sec.body.add_child(graze)
	_blend_rows["graze"] = graze
	return sec


func _sync_globe_rows() -> void:
	if _spin_box == null or not (_rig.get("globe") is Dictionary):
		return
	var g: Dictionary = _rig["globe"]
	var b: Dictionary = _rig["blend"]
	_spin_box.set_value_no_signal(float(g["spin_deg_per_s"]))
	for i in _layer_opt.item_count:
		if str(_layer_opt.get_item_metadata(i)) == str(g["layer"]):
			_layer_opt.select(i)
	if _blend_rows.has("ramp"):
		(_blend_rows["ramp"] as FormRow).set_value(float(b["ramp"]) * 100.0)
		(_blend_rows["graze"] as FormRow).set_value(rad_to_deg(acos(clampf(float(b["graze_cos"]), -1.0, 1.0))))


## After a `globe.*` / `blend.*` edit: the coverage does not change, only the
## warp (so no solve).
func _after_globe_edit() -> void:
	_sync_globe_rows()
	_warp_params_dirty = true
	_warp_dirty = true
	_warp_use.clear()
	if _sphere_mode != "coverage":
		_sync_sphere_feed()
		_refresh_notes()
		# The "uses N % of the sphere" note follows once the value settles.
		_warp_use_due_ms = Time.get_ticks_msec() + SETTLE_MS


func sphere_mode() -> String:
	return _sphere_mode


## "coverage" (the lit-by-how-many map, the default), "audience", "lasers" or
## "difference".
func set_sphere_mode(mode: String) -> void:
	if not SPHERE_MODES.has(mode) or _sphere_bar == null:
		return
	_sphere_mode = mode
	for k in _mode_btns:
		(_mode_btns[k] as Button).set_pressed_no_signal(str(k) == mode)
	var globe := mode != "coverage"
	for c in _globe_ctl:
		(c as Control).visible = globe
	_frames_row.visible = globe and _tab == 0
	if globe:
		_ensure_view_mat()
		_view_mat.set_shader_parameter("mode", maxi(SPHERE_MODES.find(mode) - 1, 0))
		_sphere_mi.material_override = _view_mat
		_sync_sphere_feed()
		_sync_frames_row()
		_warp_params_dirty = true
		_warp_dirty = true
		if _hq:
			warp_unused_frac()
		# Frames and sphere on one spin at once (not a tick later).
		if _warp_showing() and _warp_vps.size() >= (_rig["projectors"] as Array).size() and not _warp_vps.is_empty():
			_redraw_frames()
		_say(I18n.t(str(SPHERE_MODE_SAYS[mode])))
	else:
		_sphere_mi.material_override = _sphere_mat
		set_spin_playing(false)
		_warp_sleep()
		_release_sphere_feed()
	_sync_dark_marker()
	_refresh_notes()


func spin_playing() -> bool:
	return _spin_playing


func spin_deg() -> float:
	return _spin_deg


## Start / stop the map turning. With a speed of 0, Play picks the default.
func set_spin_playing(on: bool) -> void:
	if on and _sphere_mode == "coverage":
		on = false
	if on and absf(float((_rig["globe"] as Dictionary)["spin_deg_per_s"])) < 1e-6:
		set_field("globe.spin_deg_per_s", DisplayRig.DEFAULT_SPIN_DEG_PER_S)
	_spin_playing = on
	if _play_btn != null:
		_play_btn.text = "Pause" if on else "Play"
		UiIcons.apply(_play_btn, "pause" if on else "play")


## Put the map at an angle (degrees; kept in 0..360).
func set_spin_deg(deg: float) -> void:
	_spin_deg = DisplayWarp.wrap_deg(deg)
	_warp_dirty = true
	if _view_mat != null:
		_view_mat.set_shader_parameter("spin_rad", deg_to_rad(_spin_deg))


func set_sphere_layer(layer: String) -> bool:
	return set_field("globe.layer", layer)


func _sync_dark_marker() -> void:
	if _dark_mi == null:
		return
	var show := bool(_result.get("has_dark", false)) and _sphere_mode != "audience"
	_dark_mi.visible = show
	_dark_lbl.visible = show


func _ensure_view_mat() -> void:
	if _view_mat != null:
		return
	_view_mat = ShaderMaterial.new()
	_view_mat.shader = VIEW_SHADER
	_view_mat.set_shader_parameter("mode", 0)


func _warp_materials() -> Array:
	var out: Array = _warp_mats.duplicate()
	if _view_mat != null:
		out.append(_view_mat)
	return out


## One bare SubViewport per projector (never under a SubViewportContainer,
## which would force it to render every frame): 384 wide at the projector's
## aspect, 2D only, UPDATE_DISABLED until a frame is asked for. They are
## children of the studio's viewport, so the engine draws them BEFORE the
## studio in the same frame (a viewport's children come first) and the sphere
## never samples a frame one tick older than its own spin.
func _ensure_warp_vp(i: int) -> void:
	if _warp_root == null:
		_warp_root = Node.new()
		_warp_root.name = "LaserFrames"
		_studio.viewport.add_child(_warp_root)
	while _warp_vps.size() <= i:
		var k := _warp_vps.size()
		var made := _make_warp_viewport(DisplayWarp.preview_size(_rig, k))
		var vp: SubViewport = made[0]
		vp.name = "LaserFrame%d" % k
		_warp_root.add_child(vp)
		_warp_vps.append(vp)
		_warp_mats.append(made[1])
		((_frame_cells[k] as Dictionary)["tr"] as TextureRect).texture = vp.get_texture()
		_ensure_view_mat()
		_view_mat.set_shader_parameter("frame%d" % k, vp.get_texture())


## [SubViewport, ShaderMaterial]: a 2D-only viewport filled by one ColorRect
## running the warp shader. Not in the tree yet.
func _make_warp_viewport(size: Vector2i) -> Array:
	var vp := SubViewport.new()
	vp.set_meta(&"studio_no_site", true)
	vp.size = size
	vp.disable_3d = true
	vp.transparent_bg = false
	vp.gui_disable_input = true
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var rect := ColorRect.new()
	rect.name = "Warp"
	rect.color = Color.BLACK
	rect.position = Vector2.ZERO
	rect.size = Vector2(size)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = WARP_SHADER
	rect.material = mat
	vp.add_child(rect)
	return [vp, mat]


func _set_warp_params(mat: ShaderMaterial, params: Dictionary, which: int, blend: bool) -> void:
	for k in params:
		mat.set_shader_parameter(str(k), params[k])
	mat.set_shader_parameter("which", which)
	mat.set_shader_parameter("use_blend", blend)
	mat.set_shader_parameter("eq_tex", _eq_tex)
	mat.set_shader_parameter("spin_rad", deg_to_rad(_spin_deg))


## The rig's uniforms (when it changed) and the spin, to every warp material.
func _push_warp() -> void:
	if _warp_params_dirty:
		_warp_params_dirty = false
		var params := DisplayWarp.shader_params(_rig)
		for i in _warp_vps.size():
			var vp: SubViewport = _warp_vps[i]
			var want := DisplayWarp.preview_size(_rig, i)
			if vp.size != want:
				vp.size = want
				(vp.get_child(0) as ColorRect).size = Vector2(want)
			_set_warp_params(_warp_mats[i], params, i, true)
		if _view_mat != null:
			for k in params:
				_view_mat.set_shader_parameter(str(k), params[k])
			_view_mat.set_shader_parameter("eq_tex", _eq_tex)
	var spin := deg_to_rad(_spin_deg)
	for m in _warp_mats:
		(m as ShaderMaterial).set_shader_parameter("spin_rad", spin)
	if _view_mat != null:
		_view_mat.set_shader_parameter("spin_rad", spin)
		_view_mat.set_shader_parameter("audience_offset_rad", deg_to_rad(_view_spin_offset))


## Redraw every projector's preview once (UPDATE_ONCE: the engine puts each
## back to UPDATE_DISABLED after the draw).
func _redraw_frames() -> void:
	_push_warp()
	var n := mini((_rig["projectors"] as Array).size(), _warp_vps.size())
	for i in n:
		(_warp_vps[i] as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE
	_warp_frames += 1
	_warp_dirty = false
	_warp_acc = 0.0
	_warp_wait = 0
	_warp_once_frame = Engine.get_process_frames()


## Redraw the frames now, past the 20 Hz gate and the frame pacer (checks, and
## right after a mode change). False while the globe modes are not showing.
func redraw_frames_now() -> bool:
	if not _warp_showing():
		return false
	var n := (_rig["projectors"] as Array).size()
	if n > 0:
		_ensure_warp_vp(n - 1)
	_warp_params_dirty = true
	_sync_sphere_feed()
	_redraw_frames()
	return true


func _warp_showing() -> bool:
	return _active and _tab == 0 and _sphere_mode != "coverage" and is_visible_in_tree() and _studio != null


## Every preview viewport off, the spin stopped.
func _warp_sleep() -> void:
	_warp_off()
	if _spin_playing:
		set_spin_playing(false)


func _warp_off() -> void:
	_warp_once_frame = -1
	for vp in _warp_vps:
		(vp as SubViewport).render_target_update_mode = SubViewport.UPDATE_DISABLED


## Each frame while the lab is open. The previews render only while the Sphere
## tab shows a globe mode: when the rig, the map or the spin changed, once, at
## most 20 times a second, and only on a frame no other heavy job took.
func _warp_tick(delta: float) -> void:
	# A frame after an UPDATE_ONCE the draw is done: back to DISABLED (the
	# node's own property is not relied on to fall back by itself).
	if _warp_once_frame >= 0 and Engine.get_process_frames() > _warp_once_frame:
		_warp_off()
	if not _warp_showing():
		if _warp_was_showing:
			_warp_was_showing = false
			_warp_sleep()
		return
	_warp_was_showing = true
	if _spin_playing:
		var speed := float((_rig["globe"] as Dictionary)["spin_deg_per_s"])
		if speed != 0.0:
			_spin_deg = DisplayWarp.wrap_deg(_spin_deg + speed * delta)
			_warp_dirty = true
			# The audience sphere needs no frames: it turns every frame. The
			# other modes step with the frames they are drawn from.
			if _sphere_mode == "audience" and _view_mat != null:
				_view_mat.set_shader_parameter("spin_rad", deg_to_rad(_spin_deg))
	var n := (_rig["projectors"] as Array).size()
	if _warp_vps.size() < n:
		# One new viewport a frame.
		_ensure_warp_vp(_warp_vps.size())
		_warp_params_dirty = true
		_warp_dirty = true
		return
	_warp_acc += delta
	if not _warp_dirty or _warp_acc < 1.0 / WARP_HZ:
		return
	# No FramePacer turn: a redraw only pushes a few uniforms and asks each
	# preview for one render (GPU work, held to 20 Hz above). Through the
	# pacer the previews froze for the length of its wait whenever the frame
	# rate dropped (the studio on site, over the real world).
	_redraw_frames()


## What the previews are doing (checks): {frames (redraws so far), live (how
## many viewports are not UPDATE_DISABLED), viewports, mode, playing, spin_deg}.
func warp_stats() -> Dictionary:
	var live := 0
	for vp in _warp_vps:
		if (vp as SubViewport).render_target_update_mode != SubViewport.UPDATE_DISABLED:
			live += 1
	return {"frames": _warp_frames, "live": live, "viewports": _warp_vps.size(), "mode": _sphere_mode,
		"playing": _spin_playing, "spin_deg": _spin_deg, "full_busy": _full_busy}


func laser_viewport(i: int) -> SubViewport:
	return _warp_vps[i] as SubViewport if i >= 0 and i < _warp_vps.size() else null


## Projector i's preview frame as it was last drawn (null with no renderer).
func laser_frame_image(i: int) -> Image:
	var vp := laser_viewport(i)
	if vp == null or vp.get_texture() == null:
		return null
	return vp.get_texture().get_image()


# --- the map

static var _grid_fallback: ImageTexture = null


## The equirect for the rig's layer: from the feed bus (the studio is a
## globe-feed consumer while a globe mode shows), else the built-in grid.
func _sync_sphere_feed() -> void:
	var tex: Texture2D = _eq_override
	if tex == null:
		var bus := DisplayFeedBus.find()
		if bus != null:
			var feed := {"kind": "globe", "id": str((_rig["globe"] as Dictionary)["layer"])}
			var key := DisplayFeed.key_of(feed)
			if key != _sphere_feed_key:
				bus.release(SPHERE_CONSUMER)
				tex = bus.acquire(feed, SPHERE_CONSUMER)
				bus.set_demand(SPHERE_CONSUMER, 0.0)
				_sphere_feed_key = key
			else:
				tex = bus.texture_of(SPHERE_CONSUMER)
		if tex == null:
			if _grid_fallback == null:
				_grid_fallback = ImageTexture.create_from_image(DisplayFeed.equirect_grid(1024, 512))
			tex = _grid_fallback
	if tex != _eq_tex:
		_eq_tex = tex
		for m in _warp_materials():
			(m as ShaderMaterial).set_shader_parameter("eq_tex", _eq_tex)
		_warp_dirty = true


func _release_sphere_feed() -> void:
	if _sphere_feed_key != "":
		var bus := DisplayFeedBus.find()
		if bus != null:
			bus.release(SPHERE_CONSUMER)
	_sphere_feed_key = ""


## The map on the sphere now, as an image (the CPU mirror samples the same one).
func sphere_equirect_image() -> Image:
	if _eq_tex == null:
		_sync_sphere_feed()
	return _eq_tex.get_image() if _eq_tex != null else null


## Checks: show this image on the sphere instead of the rig's layer (null puts
## the layer back).
func debug_set_equirect(img: Image) -> void:
	_eq_override = ImageTexture.create_from_image(img) if img != null else null
	_sync_sphere_feed()
	_warp_dirty = true


## Checks: turn the AUDIENCE side of the sphere shader by this many degrees
## more than the frames (0 in use), to prove Difference sees a disagreement.
func debug_set_view_spin_offset(deg: float) -> void:
	_view_spin_offset = deg
	if _view_mat != null:
		_view_mat.set_shader_parameter("audience_offset_rad", deg_to_rad(deg))


## The rig-frame point of the sphere under a pixel of the STUDIO's viewport
## (Vector3.INF where the pixel is off the sphere).
func sphere_point_at_pixel(px: Vector2) -> Vector3:
	if _studio == null or _studio.camera == null or _scene_root == null or not _scene_root.is_inside_tree():
		return Vector3.INF
	var inv := _scene_root.global_transform.affine_inverse()
	var o := inv * _studio.camera.project_ray_origin(px)
	var d := (inv.basis * _studio.camera.project_ray_normal(px)).normalized()
	var c := DisplayRig.sphere_centre(_rig)
	var t := GlobeMath.ray_sphere(o - c, d, DisplayRig.sphere_radius(_rig))
	return o + d * t if t > 0.0 else Vector3.INF


## The share of the sphere the warp leaves dark (lit too flat, on a frame's
## edge, or not lit at all), cached per rig.
func warp_unused_frac() -> float:
	var key := DisplayRig.key_of(_rig)
	if str(_warp_use.get("key", "")) == key:
		return float(_warp_use["frac"])
	var p := DisplayWarp.prep(_rig)
	var c: Vector3 = p["c"]
	var r := float(p["r"])
	var pts := DisplayCoverage.fibonacci_points(WARP_USE_N)
	var dark := 0
	for nv in pts:
		if not DisplayWarp.covered(p, c + nv * r):
			dark += 1
	_warp_use = {"key": key, "frac": float(dark) / float(pts.size())}
	return float(_warp_use["frac"])


# --- one-off renders

## One frame of the warp shader for projector i at `size`, rendered in a
## throw-away viewport and returned once drawn (null with no renderer).
func _render_ray_frame(i: int, size: Vector2i, blend: bool) -> Image:
	_sync_sphere_feed()
	var made := _make_warp_viewport(size)
	var vp: SubViewport = made[0]
	vp.name = "LaserOneOff"
	_set_warp_params(made[1], DisplayWarp.shader_params(_rig), i, blend)
	add_child(vp)
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var tex := vp.get_texture()
	var img: Image = tex.get_image() if tex != null else null
	vp.queue_free()
	return img


## Projector i's frame at its own resolution (1920 x 1080 for the catalog's
## lasers), saved as user://displaylab_designs/<name>/laser_<n>.png (n counts
## from 1, like the P buttons). One at a time: a second call while one is
## being made returns "". Returns the file's path ("" when it could not be made).
func render_full_frame(i: int = -1) -> String:
	var projs: Array = _rig.get("projectors", []) as Array
	if i < 0:
		i = _sel
	if _full_busy or i < 0 or i >= projs.size() or not is_inside_tree():
		return ""
	_full_busy = true
	if _full_btn != null:
		_full_btn.disabled = true
	var res: Array = ((projs[i] as Dictionary)["spec"] as Dictionary).get("res", [1920, 1080])
	var size := Vector2i(clampi(int(res[0]), 16, FULL_FRAME_MAX.x), clampi(int(res[1]), 16, FULL_FRAME_MAX.y))
	var img: Image = await _render_ray_frame(i, size, true)
	_full_busy = false
	if _full_btn != null:
		_full_btn.disabled = false
	if img == null or img.is_empty():
		_say(I18n.t("The frame could not be rendered."))
		return ""
	var dir := EXPORT_DIR + "/" + _slug(str(_rig.get("name", "rig")))
	DirAccess.make_dir_recursive_absolute(dir)
	var path := "%s/laser_%d.png" % [dir, i + 1]
	img.save_png(path)
	_say(I18n.f("Projector {n}'s frame ({w} x {h}, map at {deg}°) is in {path}", {"n": i + 1, "w": size.x, "h": size.y,
		"deg": LocaleFormat.decimal(_spin_deg, 1), "path": ProjectSettings.globalize_path(path)}))
	return path


## Checks: the warp shader's frame for projector i at its preview size, with
## or without the edge blend.
func debug_ray_frame(i: int, blend: bool = true) -> Image:
	return await _render_ray_frame(i, DisplayWarp.preview_size(_rig, i), blend)


## Checks: the SECOND, independent way to get a projector's picture. A
## Camera3D stands at the lens with the projector's frustum (DisplayThrow
## .frustum: size = near / TR, offset = near (sx off_h, sy off_v), KEEP_WIDTH)
## and looks at an unshaded globe mesh carrying the same map, tilted and
## turned by the same spin, alone in its own world. No warp shader is
## involved, and there is no edge blend: compare with debug_ray_frame(i, false).
func debug_camera_frame(i: int) -> Image:
	var projs: Array = _rig.get("projectors", []) as Array
	if i < 0 or i >= projs.size() or not is_inside_tree():
		return null
	_sync_sphere_feed()
	var spec: Dictionary = (projs[i] as Dictionary)["spec"]
	var vp := SubViewport.new()
	vp.name = "LaserCameraCheck"
	vp.set_meta(&"studio_no_site", true)
	vp.size = DisplayWarp.preview_size(_rig, i)
	vp.own_world_3d = true
	vp.transparent_bg = false
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.gui_disable_input = true
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.BLACK
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	we.environment = env
	vp.add_child(we)
	var c := DisplayRig.sphere_centre(_rig)
	var r := DisplayRig.sphere_radius(_rig)
	var globe := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radial_segments = 256
	sm.rings = 128
	sm.radius = r
	sm.height = 2.0 * r
	globe.mesh = sm
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = _eq_tex
	# SphereMesh: u = lon / 360 from +Z; the map starts at longitude -180.
	mat.uv1_offset = Vector3(0.5, 0.0, 0.0)
	mat.texture_repeat = true
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	mat.disable_fog = true
	globe.material_override = mat
	globe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	globe.layers = CAMERA_CHECK_LAYER
	globe.transform = Transform3D(DisplayWarp.globe_basis(_rig, _spin_deg), c)
	vp.add_child(globe)
	var cam := Camera3D.new()
	var xf := DisplayRig.projector_xform(_rig, i)
	var near := 0.05
	var fr := DisplayThrow.frustum(spec, near)
	cam.keep_aspect = Camera3D.KEEP_WIDTH
	cam.set_frustum(float(fr["size"]), fr["offset"] as Vector2, near, (xf.origin - c).length() + 2.0 * r + 1.0)
	cam.cull_mask = CAMERA_CHECK_LAYER
	cam.transform = xf
	vp.add_child(cam)
	add_child(vp)
	cam.current = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var tex := vp.get_texture()
	var img: Image = tex.get_image() if tex != null else null
	vp.queue_free()
	return img


# ---------------------------------------------------------------------------
# The flat wall: side and front elevation of one projector's image
# ---------------------------------------------------------------------------

class WallView extends Control:
	var spec: Dictionary = {}
	var dist := 2.0
	var title := ""
	var info: Dictionary = {}

	func set_data(s: Dictionary, d: float, t: String) -> void:
		spec = s
		dist = d
		title = t
		info = DisplayThrow.image_on_wall(s, d) if not s.is_empty() else {}
		queue_redraw()

	## The value strings the view draws (the harness reads them too).
	func labels() -> Dictionary:
		if info.is_empty():
			return {}
		return {
			"width": "%.3f m" % float(info["w_m"]), "height": "%.3f m" % float(info["h_m"]),
			"diag": "%.1f\"" % float(info["diag_in"]),
			"bottom": "%.3f m" % float(info["bottom_m"]), "top": "%.3f m" % float(info["top_m"]),
			"area": "%.2f m²" % float(info["area_m2"]),
			"lux": "%d lx" % roundi(float(info["lux"])), "nits": "%d nits" % roundi(float(info["nits"])),
			"distance": "%.3f m" % dist,
		}

	func _txt(font: Font, at: Vector2, text: String, fs: int, col: Color, align: int = HORIZONTAL_ALIGNMENT_LEFT, w: float = -1.0) -> void:
		draw_string(font, at, text, align, w, fs, col)

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.09, 0.10, 0.13))
		var font := UITheme.font("regular")
		var fb := UITheme.font("semibold", true)
		var dim := Color(0.62, 0.68, 0.78)
		if info.is_empty():
			_txt(font, Vector2(16, 28), I18n.t("Pick a projector to see its image on a wall."), 14, dim)
			return
		var lb := labels()
		_txt(fb, Vector2(16, 24), title, 14, Color(0.9, 0.93, 1.0))
		_txt(font, Vector2(16, size.y - 10), I18n.t("Simplified: a matte wall, no hotspot, no room light. Estimated numbers."), 12, dim)
		var body := Rect2(16.0, 38.0, size.x - 32.0, size.y - 38.0 - 30.0)
		var gap := 24.0
		var half := (body.size.x - gap) * 0.5
		var front := Rect2(body.position, Vector2(half, body.size.y))
		var side := Rect2(body.position + Vector2(half + gap, 0.0), Vector2(half, body.size.y))
		var vmin := minf(float(info["bottom_m"]), 0.0)
		var vmax := maxf(float(info["top_m"]), 0.0)
		var vspan := maxf(vmax - vmin, 0.01)
		_draw_front(front, font, fb, dim, lb, vmax, vspan)
		_draw_side(side, font, dim, lb, vmax, vspan)

	func _draw_front(area: Rect2, font: Font, fb: Font, dim: Color, lb: Dictionary, vmax: float, vspan: float) -> void:
		draw_rect(area, Color(0.15, 0.17, 0.21))
		_txt(font, area.position + Vector2(8, 18), I18n.t("Front"), 12, dim)
		var w := float(info["w_m"])
		var cr := float(info["centre_right_m"])
		var hmin := minf(cr - w * 0.5, 0.0)
		var hmax := maxf(cr + w * 0.5, 0.0)
		# Room for the side labels, measured so they never run off the view.
		var t_top := I18n.f("top {v} above the lens", {"v": lb["top"]})
		var t_bot := I18n.f("bottom {v} above the lens", {"v": lb["bottom"]})
		var t_high := I18n.f("{h} high", {"h": lb["height"]})
		var right_w := maxf(font.get_string_size(t_top, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x, font.get_string_size(t_bot, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x) + 18.0
		var left_w := font.get_string_size(t_high, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 18.0
		var inner := Rect2(area.position + Vector2(left_w, 34), area.size - Vector2(left_w + right_w, 70))
		inner.size.x = maxf(inner.size.x, 40.0)
		var s := minf(inner.size.x / maxf(hmax - hmin, 0.01), inner.size.y / vspan)
		var left := inner.position.x + (inner.size.x - (hmax - hmin) * s) * 0.5
		var top := inner.position.y + (inner.size.y - vspan * s) * 0.5
		var ox := left - hmin * s
		var img := Rect2(ox + (cr - w * 0.5) * s, top + (vmax - float(info["top_m"])) * s, w * s, float(info["h_m"]) * s)
		draw_rect(img, Color(0.95, 0.93, 0.8, 0.95))
		draw_rect(img, Color(1, 1, 1), false, 2.0)
		var ay := top + vmax * s
		var axis := Color(1.0, 0.55, 0.2)
		draw_line(Vector2(ox - 12, ay), Vector2(ox + 12, ay), axis, 2.0)
		draw_line(Vector2(ox, ay - 12), Vector2(ox, ay + 12), axis, 2.0)
		_txt(font, Vector2(ox + 14, ay + 4), I18n.t("lens axis"), 12, axis)
		var ink := Color(0.1, 0.1, 0.12)
		_txt(fb, Vector2(img.position.x, img.get_center().y - 2), I18n.f("{d} diagonal", {"d": lb["diag"]}), 20, ink, HORIZONTAL_ALIGNMENT_CENTER, img.size.x)
		_txt(font, Vector2(img.position.x, img.get_center().y + 20), "%s · %s" % [lb["lux"], lb["nits"]], 13, ink, HORIZONTAL_ALIGNMENT_CENTER, img.size.x)
		_txt(font, Vector2(img.position.x, img.position.y - 8), I18n.f("{w} wide", {"w": lb["width"]}), 13, Color(0.9, 0.93, 1.0), HORIZONTAL_ALIGNMENT_CENTER, img.size.x)
		_txt(font, Vector2(img.position.x - left_w, img.get_center().y), t_high, 13, Color(0.9, 0.93, 1.0), HORIZONTAL_ALIGNMENT_RIGHT, left_w - 8.0)
		_txt(font, Vector2(img.end.x + 8, img.position.y + 12), t_top, 12, dim)
		_txt(font, Vector2(img.end.x + 8, img.end.y - 2), t_bot, 12, dim)

	func _draw_side(area: Rect2, font: Font, dim: Color, lb: Dictionary, vmax: float, vspan: float) -> void:
		draw_rect(area, Color(0.15, 0.17, 0.21))
		_txt(font, area.position + Vector2(8, 18), I18n.t("Side"), 12, dim)
		var inner := Rect2(area.position + Vector2(40, 34), area.size - Vector2(80, 70))
		var s := minf(inner.size.x / maxf(dist, 0.01), inner.size.y / vspan)
		var left := inner.position.x + (inner.size.x - dist * s) * 0.5
		var top := inner.position.y + (inner.size.y - vspan * s) * 0.5
		var ly := top + vmax * s
		var lx := left
		var wx := left + dist * s
		var y_top := top + (vmax - float(info["top_m"])) * s
		var y_bot := top + (vmax - float(info["bottom_m"])) * s
		draw_line(Vector2(wx, top - 10), Vector2(wx, top + vspan * s + 10), Color(0.55, 0.6, 0.68), 3.0)
		draw_line(Vector2(wx, y_top), Vector2(wx, y_bot), Color(0.95, 0.93, 0.8), 6.0)
		draw_line(Vector2(lx, ly), Vector2(wx, y_top), Color(1.0, 0.9, 0.5, 0.7), 1.5)
		draw_line(Vector2(lx, ly), Vector2(wx, y_bot), Color(1.0, 0.9, 0.5, 0.7), 1.5)
		draw_dashed_line(Vector2(lx, ly), Vector2(wx, ly), Color(1.0, 0.55, 0.2), 1.5, 6.0)
		draw_rect(Rect2(lx - 14, ly - 7, 14, 14), Color(0.8, 0.82, 0.88))
		draw_circle(Vector2(lx, ly), 3.0, Color(1.0, 0.55, 0.2))
		var yy := top + vspan * s + 16.0
		draw_line(Vector2(lx, yy), Vector2(wx, yy), dim, 1.0)
		_txt(font, Vector2(lx, yy + 15), I18n.f("lens to wall {d}", {"d": lb["distance"]}), 12, dim, HORIZONTAL_ALIGNMENT_CENTER, maxf(wx - lx, 120.0))
		_txt(font, Vector2(wx + 8, y_top + 4), I18n.f("top {v}", {"v": lb["top"]}), 12, dim)
		_txt(font, Vector2(wx + 8, y_bot + 4), I18n.f("bottom {v}", {"v": lb["bottom"]}), 12, dim)
