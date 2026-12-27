class_name ClimelapseZoomStage
extends Node

## Draws a video's opening zoom (ClimelapseZoom has the path): the globe and
## the world in 3D under ONE camera move, the world fading in over the globe
## once its map fills the frame. Shared by the export, which waits for every
## frame to be sharp (`settled()`), and the preview, which does not.
##
##   mix viewport (2D) ─┬─ GlobeView, full size, its camera set each frame
##                      ├─ the world viewport (the export's own)
##                      └─ a picture of the world viewport, alpha = its share
##
## A camera ten kilometres up needs things the game sets for eye level: a far
## plane past the map, thin haze, shadows and props drawn further out, the far
## trees drawn to the horizon. The last two and the far plane stay for the whole
## video, or the distance would pop the moment the zoom lands. `end()` puts
## everything back, on every way out.

const CLAIM := "climelapse_zoom"
## Finer tiles than the interactive globe, and room for them.
const TILE_SPLIT := 0.85
const TILE_BUDGET := 520
## The world starts rendering a little before it shows.
const WORLD_LEAD := 1.35
const PROP_REACH_M := 6000.0
const TREE_REACH_M := 9000.0
const TREE_FADE_M := 2200.0
const SHADOW_MAX_M := 9000.0
## The most haze (optical depth) the air under the camera may add, near the
## ground and from high up (a clear look down through the whole air).
const HAZE_DEPTH := 0.25
const HAZE_DEPTH_HIGH := 0.03
## A tree band that reaches at least this far is its last one.
const FAR_CARD_MIN_M := 400.0
## Distance left at which the sky's path lines are whole, and gone.
const SKY_PATHS_FULL_M := 150.0
const SKY_PATHS_GONE_M := 1200.0
## The world's wide ground photo is tens of metres a pixel: fine from the
## ground, a blur from ten kilometres. While filming it wears sharper ones, the
## whole map and a ring round the site.
const IMAGERY_TAG := "zoom_"
const GROUND_PX := 8192
const WIDE_ZOOM := 14
const MID_ZOOM := 16
const MID_HALF_M := 6000.0

var path: Dictionary = {}

var _main: Node
var _loader: Node
var _rig: ClimelapseCameraRig
var _mix: SubViewport
var _globe: GlobeView
var _shot: TextureRect
var _world: SubViewport
var _cam: Camera3D
var _own_world := false
var _env_src: Environment
var _env: Environment
var _env_props: PackedStringArray = []
var _lat := 0.0
var _lon := 0.0
var _above_m := 0.0
var _far_m := 4000.0
var _dist := ClimelapseZoom.START_DIST_M
var _sun: DirectionalLight3D
var _shadow_base := 0.0
var _approach: Dictionary = {}
var _trees: Array = []
var _ground_want: Dictionary = {}
var _ground_tex: Dictionary = {}
var _ground_old: Array = []
var _edge: MeshInstance3D = null
var _first_h := 0.0
var _arrive_h := 0.0
var _rate := 0.0
var _fps := 30
var _zoom_frames := 0
var _glide_frames := 0
var _landed := false
var _ended := false


## `first` = the video's first camera pose {xform, fov}. `world_vp` / `cam` = the
## export's viewport and camera; null makes the stage its own (the preview).
func setup(main: Node, loader: Node, rig: ClimelapseCameraRig, first: Dictionary, size: Vector2i,
		opts: Dictionary, world_vp: SubViewport = null, cam: Camera3D = null) -> bool:
	if main == null or loader == null or not main.is_inside_tree():
		return false
	_main = main
	_loader = loader
	_rig = rig
	process_priority = 1000   # after Main has written this frame's fog
	var end_xf: Transform3D = first.get("xform", rig.global_xform)
	var p := end_xf.origin
	var half := float(loader.get("_half_extent"))
	var ll := GeoMath.local_m_to_lonlat(p.x, p.z, float(loader.get("_lat")), float(loader.get("_lon")))
	_lon = ll.x
	_lat = ll.y
	var ground := Callable(loader, "surface_height_at")
	_above_m = clampf(p.y - float(ground.call(p.x, p.z)), 0.0, 20000.0)
	_approach = ClimelapseZoom.choose_approach(end_xf, ground, Callable(self, "_blocked"))
	path = ClimelapseZoom.make_path(end_xf, float(first.get("fov", rig.fov)), {
		"half_m": maxf(half - maxf(absf(p.x), absf(p.z)), 1000.0),
		"aspect": float(size.x) / float(maxi(size.y, 1)),
		"approach": _approach,
	})
	print("ClimelapseZoomStage: in from %.0f degrees up, heading %.0f (%s); world over globe %.1f to %.1f km" % [
		float(path["el"]), float(path["heading"]), "clear" if bool(_approach.get("clear", false)) else "through leaves",
		float(path["blend_start"]) / 1000.0, float(path["blend_end"]) / 1000.0])
	_far_m = maxf(rig.far_plane, half * 2.3)

	_mix = SubViewport.new()
	_mix.name = "ZoomMix"
	_mix.size = size
	_mix.disable_3d = true
	_mix.transparent_bg = false
	_mix.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_mix)
	_globe = GlobeView.new()
	_globe.name = "ZoomGlobe"
	_globe.labels_on = false
	_globe.tile_budget = TILE_BUDGET
	_globe.size = Vector2(size)
	_globe.time_provider = func() -> float:
		var clock: Object = main.get("clock") if is_instance_valid(main) else null
		return float(clock.call("get_julian_day_utc")) if clock != null else 2451545.0
	_globe.sun_continuous = true
	_mix.add_child(_globe)
	_globe.size = Vector2(size)
	_globe.set_caption_size(maxi(11, int(round(float(size.y) * 0.0125))))
	# The sea as water, by Globe mode's own Ocean setting. The wind stays at
	# the flat 7 m/s, so a video never waits on the network.
	_globe.set_ocean(GlobeOcean.pref_on())

	_world = world_vp
	_cam = cam
	if _world == null:
		_own_world = true
		_world = SubViewport.new()
		_world.name = "ZoomWorld"
		_world.size = size
		ClimelapseCapture.copy_render_settings(main.get_tree().root.get_viewport(), _world, opts)
		_mix.add_child(_world)
		_cam = rig.spawn_lock_camera(_world)
	elif _world.get_parent() != _mix:
		# A viewport inside another is drawn before it: the picture of the world
		# is never a frame behind.
		if _world.get_parent() != null:
			_world.get_parent().remove_child(_world)
		_mix.add_child(_world)
	_shot = TextureRect.new()
	_shot.name = "ZoomWorldPicture"
	_shot.texture = _world.get_texture()
	_shot.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_shot.stretch_mode = TextureRect.STRETCH_SCALE
	_shot.size = Vector2(size)
	_shot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mix.add_child(_shot)

	var we := main.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we == null:
		we = main.get("environment") as WorldEnvironment
	_env_src = rig.environment if rig.environment != null else (we.environment if we != null else null)
	if _env_src != null:
		_env = _env_src.duplicate() as Environment
		for pd in _env_src.get_property_list():
			if int(pd["usage"]) & PROPERTY_USAGE_STORAGE and not str(pd["name"]).begins_with("resource_") \
					and str(pd["name"]) != "script":
				_env_props.append(str(pd["name"]))
	if main.has_method("push_camera_claim"):
		main.call("push_camera_claim", CLAIM, {"prop_cull_scale_m": PROP_REACH_M})
	_sun = main.get("sun") as DirectionalLight3D
	if _sun != null:
		_shadow_base = _sun.directional_shadow_max_distance
	_reach_trees()
	_close_patch_edge()
	_sharpen_ground()
	return true


# --- the clock ----------------------------------------------------------------

## The sun's altitude over the world's site, as Callable(abs_h) -> degrees.
static func sun_altitude_fn(main: Node) -> Callable:
	var clock: Object = main.get("clock") if main != null else null
	if clock == null or not clock.has_method("abs_hours_to_julian_day_utc"):
		return Callable()
	var lat := float(clock.get("latitude"))
	var lon := float(clock.get("longitude"))
	return func(h: float) -> float:
		return GlobeMath.solar_elevation_deg(lat, lon, float(clock.call("abs_hours_to_julian_day_utc", h)))


## When each moment of the opening is. `first_h` = the instant of the video's
## first timelapse frame. A timelapse's clock stands a little before it and runs
## up to the video's speed as the zoom lands. An analemma that starts in the
## dark (or away from the hour asked for) is reached by a short glide of the
## clock after landing. Call it before setup(): the zoom ends on the view the
## shot has at `landing_hour()`.
func set_clock(main: Node, opts: Dictionary, first_h: float) -> void:
	_first_h = first_h
	_arrive_h = first_h
	_fps = maxi(int(opts.get("fps", 30)), 1)
	_zoom_frames = ClimelapseZoom.frames(opts)
	_glide_frames = 0
	_rate = float(opts.get("hours_per_second", 1.0))
	if int(opts.get("analemma", 0)) > 0:
		_rate = 0.0
		_arrive_h = ClimelapseZoom.arrival_for(first_h, str(opts.get("zoom_arrive", ClimelapseZoom.ARRIVE_DAY)),
			float(opts.get("zoom_hour", 12.0)), sun_altitude_fn(main))
		if _arrive_h - first_h > 12.0 and _arrive_h - first_h <= 24.0:
			_arrive_h -= 24.0
		if absf(_arrive_h - first_h) > 0.02:
			_glide_frames = int(round(ClimelapseZoom.GLIDE_S * float(_fps)))


func first_hour() -> float:
	return _first_h


func landing_hour() -> float:
	return _arrive_h


## Frames before the timelapse: the zoom, and the glide when there is one.
func intro_frames() -> int:
	return _zoom_frames + _glide_frames


func intro_seconds() -> float:
	return float(intro_frames()) / float(_fps)


## The world's instant `sec` seconds into the video.
func hour_at(sec: float) -> float:
	var zoom_s := float(_zoom_frames) / float(_fps)
	if _glide_frames > 0:
		var u := clampf((sec - zoom_s) / (float(_glide_frames) / float(_fps)), 0.0, 1.0)
		return lerpf(_arrive_h, _first_h, u * u * (3.0 - 2.0 * u))
	return _first_h - ClimelapseZoom.run_up_h(zoom_s - sec, _rate)


## The zoom's own progress (0..1) `sec` seconds into the video; 1 = landed.
func progress_at(sec: float) -> float:
	return clampf(sec * float(_fps) / float(maxi(_zoom_frames, 1)), 0.0, 1.0)


# --- frames -------------------------------------------------------------------

## Put both cameras at time t (0..1) of the zoom.
func pose(t: float) -> void:
	_landed = false
	var ps := ClimelapseZoom.pose_at(path, t)
	_dist = float(ps["dist"])
	var w := ClimelapseZoom.world_weight(path, _dist)
	_mix.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_globe.visible = w < 0.9995
	if _globe.visible:
		_globe.set_film_pose(ClimelapseZoom.globe_transform(ps, _lat, _lon, _above_m), float(ps["fov"]), TILE_SPLIT)
	_shot.modulate.a = w
	_shot.visible = w > 0.0
	var draw_world := _dist < float(path["blend_start"]) * WORLD_LEAD
	_world.render_target_update_mode = SubViewport.UPDATE_ALWAYS if draw_world else SubViewport.UPDATE_DISABLED
	if draw_world:
		_cam.transform = Transform3D(ps["basis"], ps["pos"])
		_cam.fov = float(ps["fov"])
		_cam.near = clampf(_dist * 0.004, _rig.near_plane, 8.0)
		_cam.far = maxf(_far_m, _dist * 1.6 + _far_m)
		_cam.environment = _env
	_fade_sky_paths(smoothstep(SKY_PATHS_FULL_M, SKY_PATHS_GONE_M, _dist))
	if _sun != null:
		_sun.directional_shadow_max_distance = clampf(_dist * 1.7, _shadow_base, maxf(SHADOW_MAX_M, _shadow_base))


## The sun, moon and planet path lines stand on a dome round the site: from outside
## they would lie over the ground as loops, so they fade in on the way down.
func _fade_sky_paths(hide: float) -> void:
	for c in _main.get_children():
		var n := str(c.name)
		if not (n == "SunAnalemmaPath" or n == "MoonAnalemmaPath" or n == "MoonGhostsContainer" \
				or n.begins_with("PlanetAnalemmaPath_")):
			continue
		if c is GeometryInstance3D:
			(c as GeometryInstance3D).transparency = hide
		for g in c.get_children():
			if g is GeometryInstance3D:
				(g as GeometryInstance3D).transparency = hide


## Metres left to go at the pose last set.
func distance_m() -> float:
	return _dist


func world_showing() -> bool:
	return _dist < float(path.get("blend_start", 0.0)) * WORLD_LEAD


func world_camera() -> Camera3D:
	return _cam


func far_plane() -> float:
	return _far_m


func globe() -> GlobeView:
	return _globe


## The picture: the mix on the way down, the world alone once landed.
func texture() -> Texture2D:
	if _landed and is_instance_valid(_world):
		return _world.get_texture()
	return _mix.get_texture() if is_instance_valid(_mix) else null


## Everything this frame asks for is on screen.
func settled() -> bool:
	if ground_loading():
		return false
	return not _globe.visible or _globe.film_ready()


## The sharper ground photos are still on their way.
func ground_loading() -> bool:
	return not _ground_want.is_empty()


## The zoom is over: from here the caller poses the camera itself.
func land() -> void:
	if _landed:
		return
	_landed = true
	_dist = 0.0
	_globe.visible = false
	_mix.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_world.render_target_update_mode = SubViewport.UPDATE_ALWAYS if not _own_world else SubViewport.UPDATE_DISABLED
	_cam.near = _rig.near_plane
	_cam.far = _far_m
	_cam.environment = _rig.environment
	_fade_sky_paths(0.0)
	if _sun != null:
		_sun.directional_shadow_max_distance = _shadow_base


## Put the world back. Safe to call twice. The caller frees this node.
func end() -> void:
	if _ended:
		return
	_ended = true
	_restore_ground()
	if _edge != null and is_instance_valid(_edge):
		_edge.queue_free()
	_edge = null
	for t: Dictionary in _trees:
		var mi: Variant = t["node"]
		if is_instance_valid(mi):
			(mi as GeometryInstance3D).visibility_range_end = float(t["end"])
			(mi as GeometryInstance3D).visibility_range_end_margin = float(t["margin"])
	_trees.clear()
	if is_instance_valid(_main):
		_fade_sky_paths(0.0)
	if is_instance_valid(_sun) and _shadow_base > 0.0:
		_sun.directional_shadow_max_distance = _shadow_base
	if is_instance_valid(_main) and _main.has_method("pop_camera_claim"):
		_main.call("pop_camera_claim", CLAIM)


func _exit_tree() -> void:
	end()


func _process(_dt: float) -> void:
	if not _landed and world_showing():
		_sync_env()


## The world's own sky, light and haze, thinned for the height: at eye level it
## is exactly the world's, from far up the ground under the camera stays clear.
func _sync_env() -> void:
	if _env == null or _env_src == null:
		return
	for n in _env_props:
		var v: Variant = _env_src.get(n)
		if _env.get(n) != v:
			_env.set(n, v)
	var fog := _env_src.fog_density
	var most := lerpf(HAZE_DEPTH, HAZE_DEPTH_HIGH, smoothstep(100.0, 1500.0, _dist))
	_env.fog_density = fog / (1.0 + fog * _dist / most)
	_env.volumetric_fog_density = _env_src.volumetric_fog_density / (1.0 + _dist / 250.0 + pow(_dist / 400.0, 2.0))


## Draw the far trees to the horizon, once, for the whole video (a range is
## never swept while it is drawn: AMD's driver has crashed on that).
func _reach_trees() -> void:
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null or not _loader.has_method("_impostor_reach_m"):
		return
	var far_tier := float(_loader.call("_impostor_reach_m")) - 30.0
	for root_name in ["Vegetation", "AutoVegetation"]:
		var root := terrain.get_node_or_null(root_name)
		if root == null:
			continue
		for n in root.find_children("*", "MultiMeshInstance3D", true, false):
			var mi := n as MultiMeshInstance3D
			# The far cards only (a tree's last band, which begins where its mesh
			# ends): full trees drawn to the horizon would cost millions of triangles.
			if not str(mi.name).begins_with("Bulk_") or mi.visibility_range_begin <= 0.0 \
					or mi.visibility_range_end < minf(far_tier, FAR_CARD_MIN_M) \
					or mi.visibility_range_end >= TREE_REACH_M:
				continue
			_trees.append({"node": mi, "end": mi.visibility_range_end, "margin": mi.visibility_range_end_margin})
			mi.visibility_range_end = TREE_REACH_M
			mi.visibility_range_end_margin = TREE_FADE_M


## The fine patch round the site and the coarse ground beyond it do not meet
## exactly: from above, the sky shows through the crack. A strip hung between
## the two edges closes it while filming.
func _close_patch_edge() -> void:
	var terrain := _main.get_node_or_null("Terrain")
	var patch := terrain.get_node_or_null("DetailGround") as MeshInstance3D if terrain != null else null
	var ground := terrain.get_node_or_null("Ground") as MeshInstance3D if terrain != null else null
	if patch == null or patch.mesh == null or patch.mesh.get_surface_count() == 0 \
			or ground == null or ground.mesh == null or ground.mesh.get_surface_count() == 0:
		return
	# Heights as they are DRAWN. The vertices are not stored row by row.
	var v := _by_row(patch.mesh)
	var gv := _by_row(ground.mesh)
	var res := int(round(sqrt(float(v.size()))))
	var far_res := int(round(sqrt(float(gv.size()))))
	if res < 2 or far_res < 2:
		return
	var far_grid := PackedFloat32Array()
	far_grid.resize(gv.size())
	for i in gv.size():
		far_grid[i] = gv[i].y
	var extent := ground.mesh.get_aabb().size.x
	var half := patch.mesh.get_aabb().size.x * 0.5
	var ring := PackedInt32Array()
	for c in res:
		ring.append(c)
	for r in range(1, res):
		ring.append(r * res + res - 1)
	for c in range(res - 2, -1, -1):
		ring.append((res - 1) * res + c)
	for r in range(res - 2, -1, -1):
		ring.append(r * res)
	var sv := PackedVector3Array()
	var suv := PackedVector2Array()
	var sn := PackedVector3Array()
	var idx := PackedInt32Array()
	for k in ring.size():
		var p := v[ring[k]]
		var far_y := WaterBuilder.mesh_height(far_grid, far_res, extent, 0.0, p.x, p.z)
		for y: float in [maxf(p.y, far_y), minf(p.y, far_y) - 3.0]:
			sv.append(Vector3(p.x, y, p.z))
			suv.append(Vector2(p.x, p.z) / (half * 2.0) + Vector2(0.5, 0.5))
			sn.append(Vector3.UP)
		if k > 0:
			var a := (k - 1) * 2
			idx.append_array([a, a + 1, a + 2, a + 2, a + 1, a + 3, a, a + 2, a + 1, a + 2, a + 3, a + 1])
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = sv
	out[Mesh.ARRAY_TEX_UV] = suv
	out[Mesh.ARRAY_NORMAL] = sn
	out[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
	_edge = MeshInstance3D.new()
	_edge.name = "ZoomPatchEdge"
	_edge.mesh = mesh
	_edge.material_override = patch.material_override
	_edge.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	patch.add_child(_edge)


## A square terrain mesh's vertices in rows (z, then x); empty if it is not one.
static func _by_row(mesh: Mesh) -> PackedVector3Array:
	var raw: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var res := int(round(sqrt(float(raw.size()))))
	var box := mesh.get_aabb()
	var out := PackedVector3Array()
	if res < 2 or res * res != raw.size() or box.size.x <= 0.0 or box.size.z <= 0.0:
		return out
	out.resize(raw.size())
	for q in raw:
		var c := int(round((q.x - box.position.x) / box.size.x * float(res - 1)))
		var r := int(round((q.z - box.position.z) / box.size.z * float(res - 1)))
		out[r * res + c] = q
	return out


func far_tree_batches() -> int:
	return _trees.size()


## Does the straight way in from `from` to `to` go through a tree, a map
## building's roof, or something placed?
func _blocked(from: Vector3, to: Vector3) -> bool:
	if _loader.has_method("veg_block_between") and not (_loader.call("veg_block_between", from, to) as Dictionary).is_empty():
		return true
	var seg := to - from
	if _loader.has_method("roof_ray"):
		var hit: Dictionary = _loader.call("roof_ray", from, seg.normalized(), seg.length())
		if bool(hit.get("ok", false)):
			return true
	var world := (_main as Node3D).get_world_3d() if _main is Node3D else null
	if world == null or world.direct_space_state == null:
		return false
	var q := PhysicsRayQueryParameters3D.create(from, to)
	var player := _main.get_tree().get_first_node_in_group("player")
	if player is CollisionObject3D:
		q.exclude = [(player as CollisionObject3D).get_rid()]
	return not world.direct_space_state.intersect_ray(q).is_empty()


## Ask for the sharper ground photos (cached like any other; the first time
## they download, and `settled()` waits for them).
func _sharpen_ground() -> void:
	var svc := get_node_or_null("/root/ImageryService")
	if svc == null:
		return
	svc.connect("imagery_ready", _on_ground_photo)
	svc.connect("imagery_failed", _on_ground_photo_failed)
	var half := float(_loader.get("_half_extent"))
	var asks := [["wide", half, WIDE_ZOOM]]
	if half > MID_HALF_M * 1.2:
		asks.append(["mid", MID_HALF_M, MID_ZOOM])
	for a: Array in asks:
		_ground_want[IMAGERY_TAG + str(a[0])] = float(a[1])
	for a: Array in asks:
		svc.call("request_imagery", _site_lat(), _site_lon(), float(a[1]), GROUND_PX, IMAGERY_TAG + str(a[0]), int(a[2]))


func _on_ground_photo(_key: String, tex: ImageTexture, tag: String) -> void:
	if _ended or not _ground_want.has(tag):
		return
	_ground_tex[tag] = {"tex": tex, "half": float(_ground_want[tag])}
	_ground_want.erase(tag)
	if _ground_want.is_empty():
		_dress_ground()


func _on_ground_photo_failed(reason: String, tag: String) -> void:
	if not _ground_want.has(tag):
		return
	push_warning("ClimelapseZoomStage: no sharper ground photo (%s: %s)" % [tag, reason])
	_ground_want.erase(tag)
	if _ground_want.is_empty():
		_dress_ground()


func _dress_ground() -> void:
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null or _ground_tex.is_empty():
		return
	var wide: Dictionary = _ground_tex.get(IMAGERY_TAG + "wide", {})
	var mid: Dictionary = _ground_tex.get(IMAGERY_TAG + "mid", {})
	var half := float(_loader.get("_half_extent"))
	var patch := float(_loader.get("_detail_half_extent"))
	for n in ["Ground", "DetailGround"]:
		var mi := terrain.get_node_or_null(n) as MeshInstance3D
		var sm := (mi.material_override as ShaderMaterial) if mi != null else null
		if sm == null:
			continue
		var set_to := {}
		if not wide.is_empty():
			set_to["base_tex"] = wide["tex"]
		if not mid.is_empty():
			var bb := TerrainBuilder.bbox_to_shader_vec4(GeoMath.bbox_for(_site_lat(), _site_lon(), float(mid["half"])))
			if n == "Ground":
				set_to["hyper_tex"] = mid["tex"]
				set_to["use_hyper"] = true
				set_to["hyper_ratio"] = half / float(mid["half"])
				set_to["hyper_bbox"] = bb
				set_to["correct_hyper_mercator"] = true
			elif patch < float(mid["half"]):
				# The fine patch fades into what lies round it.
				set_to["base_tex"] = mid["tex"]
				set_to["extent_ratio"] = float(mid["half"]) / patch
				set_to["base_bbox"] = bb
		var old := {}
		for k: String in set_to:
			old[k] = sm.get_shader_parameter(k)
			sm.set_shader_parameter(k, set_to[k])
		_ground_old.append({"mat": sm, "old": old})


func _restore_ground() -> void:
	var svc := get_node_or_null("/root/ImageryService") if is_inside_tree() else null
	if svc != null:
		if not _ground_want.is_empty():
			svc.call("cancel_tags", _ground_want.keys())
		if svc.is_connected("imagery_ready", _on_ground_photo):
			svc.disconnect("imagery_ready", _on_ground_photo)
			svc.disconnect("imagery_failed", _on_ground_photo_failed)
	_ground_want.clear()
	for g: Dictionary in _ground_old:
		for k: String in g["old"]:
			(g["mat"] as ShaderMaterial).set_shader_parameter(k, g["old"][k])
	_ground_old.clear()
	_ground_tex.clear()


func _site_lat() -> float:
	return float(_loader.get("_lat"))


func _site_lon() -> float:
	return float(_loader.get("_lon"))
