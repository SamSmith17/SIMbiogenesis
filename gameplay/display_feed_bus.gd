class_name DisplayFeedBus
extends Node

## F-032 Display Lab Phase 3: the ONE place that runs what screens and
## projectors show. A Main child named "DisplayFeeds" (ServiceLocator key
## `display_feeds`), NOT an autoload. Pure rules (kinds, keys, the rate table)
## are DisplayFeed's.
##
## A consumer (a placed display's runtime, the Lab's studio) `acquire`s a feed
## and gets a texture back, tells the bus how hard it is being watched with
## `set_demand(id, DisplayFeed.rate_hz(...))` (twice a second is plenty) and
## `release`s it when done. ONE source per feed key, shared by every consumer:
## two TVs on the same camera view cost one camera.
##
## NOTHING RUNS UNWATCHED. A source's rate is the highest demand of its
## consumers; at 0 its viewport is UPDATE_DISABLED, a clip is paused and a
## camera feed is switched off after PAUSE_GRACE_S, and a source with no
## demand for FREE_AFTER_S gives its viewport / player back (a sim camera or
## status board keeps its last frame as a still image; it is rebuilt when
## someone looks again). With demand, a viewport source renders UPDATE_ONCE at
## its rate, each tick asking FramePacer ("display_feeds") so it never shares
## a frame with another heavy job.
##
## Sources:
##   pattern / globe / snapshot  a plain texture, no viewport
##   webcam   a CameraTexture on the feed projection_canvas would pick
##            (CameraFeedPick: the OBS virtual camera first)
##   clip     a hidden, muted VideoStreamPlayer (Theora .ogv) used through its
##            own video texture: no viewport. Loops.
##   simcam   a Camera3D in a bare SubViewport sharing the root World3D
##            (never under a SubViewportContainer: nothing re-asserts its mode)
##   status   DisplayStatusView in a 2D SubViewport
## At most MAX_SIMCAMS cameras are live at once, each SIMCAM_SIZE; a third
## shows its last frame (it renders once so it is not blank).
##
## Autoload-free (selftests load the runtime that names this class).

const SERVICE_KEY := &"display_feeds"
const MAX_SIMCAMS := 2
const SIMCAM_SIZE := Vector2i(480, 270)
const STATUS_SIZE := Vector2i(512, 288)
const PAUSE_GRACE_S := 5.0
const FREE_AFTER_S := 60.0
const WEBCAM_RETRY_S := 2.0
const SIMCAM_FOV := 70.0
const PVOUT_PATH := "res://core/globe/data/gsa_pvout.png"
## GlobeGhiOverlay.CACHE / MAX_GHI, written here as plain values so this file
## never loads the GHI service (an autoload) under --script.
const GHI_CACHE := "user://globe_cache/ghi_overlay_v4.png"
const STATUS_VIEW := preload("res://scenes/ui/displaylab/display_status_view.gd")
const MAP_W := 1024
const MAP_H := 512

static var _stills: Dictionary = {}
static var _no_signal_tex: Texture2D = null

var _src: Dictionary = {}
var _cons: Dictionary = {}
var _order := 0
var _map_tasks: Dictionary = {}


class Src extends RefCounted:
	var key := ""
	var feed: Dictionary = {}
	var kind := ""
	var tex: Texture2D = null
	var vp: SubViewport = null
	var cam: Camera3D = null
	var view: Control = null
	var player: VideoStreamPlayer = null
	var cam_tex: CameraTexture = null
	var cam_feed: Variant = null
	var activated_cam := false
	var consumers: Dictionary = {}
	var rate := 0.0
	var idle_s := 0.0
	var frames := 0
	var due := 0.0
	var waited := 0
	var paused := false
	var freed := false
	var retry := 0.0
	var order := 0


## The bus of the running game (null where there is none).
static func find() -> DisplayFeedBus:
	var n := ServiceLocator.service(SERVICE_KEY)
	return n as DisplayFeedBus if n is DisplayFeedBus else null


func _ready() -> void:
	ServiceLocator.provide(SERVICE_KEY, self)


func _exit_tree() -> void:
	for id in _map_tasks.keys():
		var tid := int((_map_tasks[id] as Dictionary)["task"])
		if tid >= 0:
			WorkerThreadPool.wait_for_task_completion(tid)
	_map_tasks.clear()
	for k in _src.keys():
		_destroy(_src[k] as Src)
	_src.clear()
	_cons.clear()


# ---------------------------------------------------------------------------
# The consumer's side
# ---------------------------------------------------------------------------

## Start showing `feed` for consumer `cid` and get its texture. A consumer
## that is already on this feed just gets the texture again; one that changed
## feed is moved. The texture can CHANGE later (a clip's video texture appears
## when it starts, a freed camera becomes a still): ask `texture_of(cid)`.
func acquire(feed: Variant, cid: String) -> Texture2D:
	var f := DisplayFeed.parse(feed)
	var key := DisplayFeed.key_of(f)
	if _cons.has(cid):
		if str((_cons[cid] as Dictionary)["key"]) == key:
			return texture_of(cid)
		release(cid)
	var s: Src = _src.get(key)
	if s == null:
		s = _make(key, f)
		_src[key] = s
	s.consumers[cid] = true
	s.idle_s = 0.0
	_cons[cid] = {"key": key, "rate": 0.0}
	return s.tex


## How hard `cid` is being watched, in Hz (DisplayFeed.rate_hz).
func set_demand(cid: String, rate_hz: float) -> void:
	if not _cons.has(cid):
		return
	(_cons[cid] as Dictionary)["rate"] = maxf(rate_hz, 0.0)
	var s: Src = _src.get(str((_cons[cid] as Dictionary)["key"]))
	if s != null:
		_recompute(s)


func release(cid: String) -> void:
	if not _cons.has(cid):
		return
	var key := str((_cons[cid] as Dictionary)["key"])
	_cons.erase(cid)
	var s: Src = _src.get(key)
	if s == null:
		return
	s.consumers.erase(cid)
	if s.consumers.is_empty():
		_src.erase(key)
		_destroy(s)
	else:
		_recompute(s)


## The texture consumer `cid` should draw now (null when it holds nothing).
func texture_of(cid: String) -> Texture2D:
	if not _cons.has(cid):
		return null
	var s: Src = _src.get(str((_cons[cid] as Dictionary)["key"]))
	return s.tex if s != null else null


## The texture of a feed key (null when no consumer has it).
func texture(key: String) -> Texture2D:
	var s: Src = _src.get(key)
	return s.tex if s != null else null


func key_of_consumer(cid: String) -> String:
	return str((_cons[cid] as Dictionary)["key"]) if _cons.has(cid) else ""


## The viewport a source draws in (null for a source with none, or one that was
## given back). For checks and the harness.
func viewport_of(key: String) -> SubViewport:
	var s: Src = _src.get(key)
	return s.vp if s != null and s.vp != null and is_instance_valid(s.vp) else null


func view_of(key: String) -> Control:
	var s: Src = _src.get(key)
	return s.view if s != null and s.view != null and is_instance_valid(s.view) else null


func frames_of(key: String) -> int:
	var s: Src = _src.get(key)
	return s.frames if s != null else 0


func rate_of(key: String) -> float:
	var s: Src = _src.get(key)
	return s.rate if s != null else 0.0


## {live_viewports (sources with a viewport that someone is watching),
## viewports (all that exist), sources, consumers, per_source {key: {kind,
## frames, rate, consumers, live, paused, freed}}}.
func stats() -> Dictionary:
	var live := 0
	var vps := 0
	var per := {}
	var cams := _live_cams()
	for k in _src:
		var s := _src[k] as Src
		var has_vp := s.vp != null and is_instance_valid(s.vp)
		# A sim camera over the cap holds its last frame: not live.
		var is_live := has_vp and s.rate > 0.0 and not s.paused and (s.kind != "simcam" or cams.has(k))
		if has_vp:
			vps += 1
		if is_live:
			live += 1
		per[k] = {"kind": s.kind, "frames": s.frames, "rate": s.rate, "consumers": s.consumers.size(),
			"live": is_live, "paused": s.paused, "freed": s.freed}
	return {"live_viewports": live, "viewports": vps, "sources": _src.size(), "consumers": _cons.size(), "per_source": per}


## Read a feed's file again (a new snapshot, an edited clip path).
func reload(feed: Variant) -> void:
	var f := DisplayFeed.parse(feed)
	var s: Src = _src.get(DisplayFeed.key_of(f))
	if s == null:
		return
	if s.kind == "snapshot":
		s.tex = _snapshot_texture(str(f["id"]))


# ---------------------------------------------------------------------------
# Making a source
# ---------------------------------------------------------------------------

func _make(key: String, f: Dictionary) -> Src:
	var s := Src.new()
	s.key = key
	s.feed = f
	s.kind = str(f["kind"])
	_order += 1
	s.order = _order
	match s.kind:
		"pattern":
			s.tex = DisplayPatterns.texture(str(f["id"]))
		"globe":
			s.tex = _globe_texture(str(f["id"]))
		"snapshot":
			s.tex = _snapshot_texture(str(f["id"]))
		"webcam":
			_setup_webcam(s)
		"clip":
			_setup_clip(s)
		"simcam":
			_setup_viewport(s)
		"status":
			_setup_viewport(s)
	if s.tex == null:
		s.tex = _no_signal()
	return s


static func _no_signal() -> Texture2D:
	if _no_signal_tex == null:
		_no_signal_tex = ImageTexture.create_from_image(DisplayFeed.no_signal_image())
	return _no_signal_tex


## Is this the dark "nothing to show" card (no camera, no file)?
static func is_no_signal(tex: Texture2D) -> bool:
	return tex != null and tex == _no_signal_tex


static func _snapshot_texture(stem: String) -> Texture2D:
	var path := "%s/%s.png" % [DisplayFeed.SNAPSHOT_DIR, stem.validate_filename()]
	if stem == "" or not FileAccess.file_exists(path):
		return _no_signal()
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	if img == null or img.is_empty():
		return _no_signal()
	return ImageTexture.create_from_image(img)


func _globe_texture(layer: String) -> Texture2D:
	if layer == "grid" or not DisplayFeed.GLOBE_LAYERS.has(layer):
		return _still("grid")
	if _stills.has(layer):
		return _stills[layer] as Texture2D
	if layer == "ghi":
		if not FileAccess.file_exists(GHI_CACHE):
			return _still("grid")
		var gi := Image.load_from_file(ProjectSettings.globalize_path(GHI_CACHE))
		if gi == null or gi.is_empty():
			return _still("grid")
		gi.convert(Image.FORMAT_RGBA8)
		var painted := DisplayFeed.colorize_layer(gi)
		painted.resize(MAP_W, MAP_H, Image.INTERPOLATE_BILINEAR)
		_stills["ghi"] = ImageTexture.create_from_image(painted)
		return _stills["ghi"] as Texture2D
	# pvout: 7200 x 3600, loaded only now, downscaled and painted off the main
	# thread; the grid stands in until it is ready.
	if not _map_tasks.has(layer):
		var t := load(PVOUT_PATH) as Texture2D
		var img := t.get_image() if t != null else null
		if img == null or img.is_empty():
			return _still("grid")
		img.convert(Image.FORMAT_RGBA8)
		var box := {"task": -1, "image": null}
		_map_tasks[layer] = box
		box["task"] = WorkerThreadPool.add_task(func() -> void:
			img.resize(MAP_W, MAP_H, Image.INTERPOLATE_LANCZOS)
			box["image"] = DisplayFeed.colorize_layer(img))
	return _still("grid")


func _still(id: String) -> Texture2D:
	if id == "grid" and not _stills.has("grid"):
		_stills["grid"] = ImageTexture.create_from_image(DisplayFeed.equirect_grid(MAP_W, MAP_H))
	return _stills[id] as Texture2D


func _poll_map_tasks() -> void:
	for layer in _map_tasks.keys():
		var e := _map_tasks[layer] as Dictionary
		if int(e["task"]) < 0 or not WorkerThreadPool.is_task_completed(int(e["task"])):
			continue
		WorkerThreadPool.wait_for_task_completion(int(e["task"]))
		var done: Variant = e["image"]
		_map_tasks.erase(layer)
		if not (done is Image):
			continue
		_stills[layer] = ImageTexture.create_from_image(done as Image)
		for k in _src:
			var s := _src[k] as Src
			if s.kind == "globe" and str(s.feed["id"]) == layer:
				s.tex = _stills[layer] as Texture2D


func _setup_webcam(s: Src) -> void:
	CameraServer.monitoring_feeds = true
	var feeds := CameraFeedPick.feeds()
	var fid := CameraFeedPick.pick(feeds, -1, str(s.feed["id"]))
	if fid < 0:
		s.cam_tex = null
		s.cam_feed = null
		s.tex = _no_signal()
		s.retry = WEBCAM_RETRY_S
		return
	s.cam_feed = CameraFeedPick.find_by_id(feeds, fid)
	s.cam_tex = CameraTexture.new()
	s.cam_tex.camera_feed_id = fid
	s.tex = s.cam_tex


func _setup_clip(s: Src) -> void:
	var path := str(s.feed["id"])
	if path == "" or not FileAccess.file_exists(path):
		s.tex = _no_signal()
		return
	var vs := VideoStreamTheora.new()
	vs.file = path
	var pl := VideoStreamPlayer.new()
	pl.name = "Clip"
	pl.stream = vs
	pl.visible = false
	pl.volume_db = -80.0
	pl.finished.connect(func() -> void:
		if is_instance_valid(pl) and not pl.paused:
			pl.play())
	add_child(pl)
	s.player = pl
	s.tex = _no_signal()


## The SubViewport of a sim camera or a status board (UPDATE_DISABLED until
## someone watches).
func _setup_viewport(s: Src) -> void:
	var vp := SubViewport.new()
	vp.name = "Feed_%d" % s.order
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	vp.transparent_bg = false
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.use_taa = false
	if s.kind == "simcam":
		vp.size = SIMCAM_SIZE
		vp.own_world_3d = false
		vp.world_3d = get_viewport().world_3d
		var cam := Camera3D.new()
		cam.name = "Cam"
		cam.fov = SIMCAM_FOV
		cam.near = 0.1
		cam.far = 600.0
		var active := get_viewport().get_camera_3d()
		if active != null:
			cam.environment = active.environment
			cam.attributes = active.attributes
			cam.cull_mask = active.cull_mask
		vp.add_child(cam)
		add_child(vp)
		var xa: Variant = DisplayFeed.xf_from_array((s.feed["opts"] as Dictionary).get("xf"))
		if xa is Transform3D:
			cam.global_transform = xa as Transform3D
		elif active != null:
			cam.global_transform = active.global_transform
		cam.current = true
		s.cam = cam
	else:
		vp.size = STATUS_SIZE
		vp.disable_3d = true
		vp.gui_disable_input = true
		var v := STATUS_VIEW.new() as Control
		v.name = "Status"
		vp.add_child(v)
		add_child(vp)
		s.view = v
	s.vp = vp
	s.tex = vp.get_texture()
	s.freed = false


# ---------------------------------------------------------------------------
# Running, pausing, giving back
# ---------------------------------------------------------------------------

func _recompute(s: Src) -> void:
	var r := 0.0
	for cid in s.consumers:
		if _cons.has(cid):
			r = maxf(r, float((_cons[cid] as Dictionary)["rate"]))
	s.rate = r
	if r <= 0.0 and s.vp != null and is_instance_valid(s.vp):
		s.vp.render_target_update_mode = SubViewport.UPDATE_DISABLED


## The sim cameras that may render now: the MAX_SIMCAMS most demanded.
func _live_cams() -> Dictionary:
	var cams: Array = []
	for k in _src:
		var s := _src[k] as Src
		if s.kind == "simcam" and s.rate > 0.0:
			cams.append(s)
	cams.sort_custom(func(a: Src, b: Src) -> bool:
		return a.rate > b.rate if a.rate != b.rate else a.order < b.order)
	var out := {}
	for i in mini(cams.size(), MAX_SIMCAMS):
		out[(cams[i] as Src).key] = true
	return out


func _process(delta: float) -> void:
	if not _map_tasks.is_empty():
		_poll_map_tasks()
	if _src.is_empty():
		return
	var live := _live_cams()
	for k in _src.keys():
		_tick(_src[k] as Src, delta, live)


func _tick(s: Src, delta: float, live: Dictionary) -> void:
	if not DisplayFeed.is_live(s.kind):
		return
	if s.rate <= 0.0:
		s.idle_s += delta
		if s.idle_s >= PAUSE_GRACE_S and not s.paused:
			_pause(s)
		if s.idle_s >= FREE_AFTER_S and not s.freed:
			_give_back(s)
		return
	s.idle_s = 0.0
	if s.freed:
		if DisplayFeed.has_viewport(s.kind):
			_setup_viewport(s)
		else:
			s.freed = false
	if s.paused:
		_resume(s)
	match s.kind:
		"simcam", "status":
			_tick_viewport(s, delta, live)
		"clip":
			if s.player != null and is_instance_valid(s.player):
				if not s.player.is_playing():
					s.player.play()
				var vt := s.player.get_video_texture()
				if vt != null and s.tex != vt:
					s.tex = vt
		"webcam":
			if s.cam_tex == null:
				s.retry -= delta
				if s.retry <= 0.0:
					_setup_webcam(s)
			if s.cam_feed != null and not s.activated_cam:
				s.cam_feed.set_active(true)
				s.activated_cam = true


func _tick_viewport(s: Src, delta: float, live: Dictionary) -> void:
	if s.vp == null or not is_instance_valid(s.vp):
		return
	# Over the cap: one frame so it is not blank, then it holds that frame.
	if s.kind == "simcam" and not live.has(s.key) and s.frames > 0:
		s.vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		return
	s.due -= delta
	if s.due > 0.0 and s.frames > 0:
		return
	# Only the status board takes a turn through FramePacer: its refresh is
	# script work (a Control redrawn). A sim camera's UPDATE_ONCE is GPU work
	# in the render phase, kept in check by its own caps (rate, 480x270, two
	# live); through the pacer it lost nearly every frame and ran at a quarter
	# of the asked rate.
	if s.kind == "status" and not FramePacer.claim("display_feeds", s.waited):
		s.waited += 1
		return
	s.waited = 0
	s.due = maxf(s.due, -1.0 / s.rate) + 1.0 / s.rate
	if s.view != null and is_instance_valid(s.view):
		s.view.call("refresh")
	s.vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	s.frames += 1


func _pause(s: Src) -> void:
	s.paused = true
	match s.kind:
		"clip":
			if s.player != null and is_instance_valid(s.player):
				s.player.paused = true
		"webcam":
			if s.cam_feed != null and s.activated_cam:
				s.cam_feed.set_active(false)
				s.activated_cam = false
		"simcam", "status":
			if s.vp != null and is_instance_valid(s.vp):
				s.vp.render_target_update_mode = SubViewport.UPDATE_DISABLED


func _resume(s: Src) -> void:
	s.paused = false
	if s.kind == "clip" and s.player != null and is_instance_valid(s.player):
		s.player.paused = false


## A source nobody has watched for FREE_AFTER_S gives back what it holds. A
## sim camera or status board keeps its last frame as a still image.
func _give_back(s: Src) -> void:
	s.freed = true
	match s.kind:
		"simcam", "status":
			var still: Texture2D = _no_signal()
			if s.vp != null and is_instance_valid(s.vp) and s.frames > 0 and DisplayServer.get_name() != "headless":
				var img := s.vp.get_texture().get_image()
				if img != null and not img.is_empty():
					still = ImageTexture.create_from_image(img)
			if s.vp != null and is_instance_valid(s.vp):
				s.vp.queue_free()
			s.vp = null
			s.cam = null
			s.view = null
			s.tex = still
		"clip":
			if s.player != null and is_instance_valid(s.player):
				s.player.stop()
			s.paused = true


func _destroy(s: Src) -> void:
	if s.vp != null and is_instance_valid(s.vp):
		s.vp.queue_free()
	if s.player != null and is_instance_valid(s.player):
		s.player.stop()
		s.player.queue_free()
	if s.cam_feed != null and s.activated_cam:
		s.cam_feed.set_active(false)
	s.vp = null
	s.player = null
	s.cam = null
	s.view = null


# ---------------------------------------------------------------------------
# One picture of the graph
# ---------------------------------------------------------------------------

## Save one image of the graph view to user://displaylab_snapshots/<stem>.png
## and return the path ("" when there is no graph). Opens the graph if it is
## shut (and shuts it again), hides `hide` (nodes with a `visible`, e.g. the
## Lab's layer) for the frame it is read, crops to the graph's own rectangle.
## Awaits a few frames: call it with `await`. Never keeps a live link to the
## graph: what a display shows is this still image.
func capture_graph_snapshot(stem: String, hide: Array = []) -> String:
	var gv := ServiceLocator.graph()
	if gv == null or not is_instance_valid(gv) or not gv.has_method("open_graph_view") or not (gv is Control):
		return ""
	var was_open := bool(gv.get("visible"))
	var hidden: Array = []
	for n in hide:
		if n != null and is_instance_valid(n) and n.get("visible") == true:
			n.set("visible", false)
			hidden.append(n)
	if not was_open:
		gv.call("open_graph_view")
	for i in 4:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if not was_open and is_instance_valid(gv):
		gv.call("close_graph_view")
	for n in hidden:
		if is_instance_valid(n):
			n.set("visible", true)
	if img == null or img.is_empty():
		return ""
	var r := get_viewport().get_final_transform() * (gv as Control).get_global_rect()
	r = r.intersection(Rect2(0, 0, img.get_width(), img.get_height()))
	if r.size.x >= 64.0 and r.size.y >= 64.0:
		img = img.get_region(Rect2i(r))
	if img.get_width() > 1280:
		img.resize(1280, maxi(roundi(1280.0 * float(img.get_height()) / float(img.get_width())), 1), Image.INTERPOLATE_BILINEAR)
	DirAccess.make_dir_recursive_absolute(DisplayFeed.SNAPSHOT_DIR)
	var path := "%s/%s.png" % [DisplayFeed.SNAPSHOT_DIR, stem.validate_filename()]
	if img.save_png(path) != OK:
		return ""
	return path
