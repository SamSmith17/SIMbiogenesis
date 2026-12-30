extends Node3D

## TerrainLoader — lives under the generated map scene (a Main shell with no baked
## terrain). On _ready it resolves the target location (from MapContext, or the
## scene's current/persisted coords as a fallback), routes it through
## Main.apply_location() so weather/sun/solar follow, then fetches elevation +
## imagery and builds the walkable terrain (ROADMAP Pillar 1).
##
## A temporary flat floor holds the player up while the async fetch runs; it is
## removed and the player re-seated once the real terrain exists. The world always
## loads even offline — failed fetches fall back to a flat grid / neutral drape.

signal options_status_changed(message: String, kind: String)
signal vegetation_operation_progress(message: String, fraction: float)
## Emitted once per full load sequence (base terrain + all post-terrain phases).
## `load_completed` latches true at the same moment for late subscribers
## (PlaytestHarness capture waits on this).
signal map_load_complete
## Fired when auto-veg MultiMeshes finish (or veg is disabled). Harness world
## captures wait on this so progressive large-map loads still get a full plate.
signal auto_vegetation_ready
signal climelapse_state_changed

# Sizes are HALF-extents (centre to edge); TerrainExtents owns the rules.
const HALF_EXTENT_DEFAULT := TerrainExtents.WORLD_HALF_DEFAULT     # 30 km square
const DETAIL_HALF_EXTENT_DEFAULT := TerrainExtents.DETAIL_HALF_DEFAULT
const OSM_HALF_EXTENT_DEFAULT := TerrainExtents.OSM_HALF_DEFAULT
# Centre drape resolution. pick_zoom() picks the highest ESRI zoom whose stitched
# width stays <= DETAIL_TARGET_PX, so this is the real lever on sharpness: 2048 px
# only reaches z17 (~1.5 m/px) on the 3 km patch, while 4096 px reaches z18
# (~0.8 m/px) — roughly 2× sharper for the centre the player actually inspects.
# The 4096² RGB8 drape is ~48 MB VRAM (+mips); imagery uploads on its own settle
# frame (step 5), separate from the mesh/collider/building spike, so it does not
# stack onto the load-phase GPU peak. ESRI serves this source up to z19–23 globally;
# push DETAIL_TARGET_PX to 8192 (z19, ~0.4 m/px) only if VRAM/stitch RAM allows.
const DETAIL_TARGET_PX := 4096
## Capped at z19 — ESRI z20+ is metro-only and returns placeholder tiles elsewhere
## (same guard as HYPER_MAX_ZOOM); a failed detail layer leaves the centre blurry.
const DETAIL_MAX_ZOOM := 19
## "Hyper" ortho patch: a third imagery layer over the central ~1 km townsite at
## high ESRI zoom — the texture source for ortho-projected building roofs.
## CAPPED AT z19 (~0.24 m/px at lat 33): ESRI serves z20+ only in select metros
## and returns HTTP-200 "Map data not yet available" PLACEHOLDER tiles
## elsewhere — a z20 fetch at Bombay Beach cached an all-grey 8k mosaic and
## every roof sampled blank grey (ImageryService now also rejects near-uniform
## mosaics as a general guard). z19 over 1 km ≈ 230 tiles ≈ ~30 s first fetch,
## then PNG-cached. Override `[terrain] hyper_target_px=2048` in
## user://terrain_config.cfg for low-VRAM machines (z18, ~0.5 m/px). Fetched
## AFTER the detail layer, never gating load — it pops in like the detail drape.
const HYPER_HALF_EXTENT := 500.0
const HYPER_TARGET_PX_DEFAULT := 8192
const HYPER_MAX_ZOOM := 19

## User-configurable terrain imagery quality tiers (index 0..3). Higher tiers fetch
## higher-zoom ESRI tiles for the detail drape AND stretch the sharpest "hyper"
## layer over a larger walkable radius — sharper foot-level terrain (the sculpt
## tiles walk at 1.5 m/vertex, which exposes the drape's true m/px), at the cost of
## more VRAM and a longer first download (then PNG-cached). Only imagery changes;
## the sculpt mesh/collider density is untouched, so sculpt perf is unaffected.
## Persisted as [terrain] quality_tier in terrain_config.cfg; default = Medium (1),
## which matches the previous hard-coded 4096 detail / 500 m hyper behaviour.
const QUALITY_TIER_COUNT := TerrainImageryPlan.TIER_COUNT
const QUALITY_TIER_DEFAULT := TerrainImageryPlan.TIER_DEFAULT
const QUALITY_TIER_NAMES := TerrainImageryPlan.TIER_NAMES
## Detail-drape stitch target (px) per tier — the real lever on centre sharpness.
const QUALITY_DETAIL_TARGET_PX := TerrainImageryPlan.DETAIL_TARGET_PX
## Hyper (sharpest) layer half-extent (m) per tier — how far the crispest imagery
## reaches from the site centre across the walkable zone.
const QUALITY_HYPER_HALF_EXTENT := TerrainImageryPlan.HYPER_HALF_EXTENT
## Hyper stitch target (px) per tier (an explicit [terrain] hyper_target_px still wins).
const QUALITY_HYPER_TARGET_PX := TerrainImageryPlan.HYPER_TARGET_PX
## "Site" patch half-extent (m) per tier: the property at the best source's
## NATIVE resolution (ImagerySources — a county orthophoto where one is
## listed, else ESRI z19), BC7-compressed, over hyper. 0 = off. Hyper alone
## on High/Ultra spreads one 8192 px texture over 2–3 km (0.25–0.37 m/px),
## coarser than the source; this patch keeps the walkable core native.
## Shrunk automatically to what fits SITE_TARGET_PX at the native zoom.
## Override `[terrain] site_half_extent_m` (0 disables).
const QUALITY_SITE_HALF_EXTENT := TerrainImageryPlan.SITE_HALF_EXTENT
const SITE_TARGET_PX := TerrainImageryPlan.SITE_TARGET_PX

## AI "hero" patch: an opt-in Gemini-enhanced ground drape over a small square
## centred on the map origin, overlaid on top of hyper where the player spawns.
## One 2K image per site, cached, so it is a one-time API cost. Default OFF.
## Half-extent (m) — 50 m ⇒ 100 m square ⇒ ~0.05 m/px at 2K (≈5× sharper than hyper).
const AI_HERO_HALF_EXTENT_DEFAULT := 50.0
const AI_IMAGE_SIZE_DEFAULT := "2K"

## A resumed player saved this far above the ground (or any amount below it)
## is in another frame — the world was rebuilt at another size — and is
## reseated. Generous, so someone saved on a roof or a hill-top deck stays put.
const RESUME_MAX_ABOVE_GROUND_M := 40.0
const MESH_RES := TerrainBuilder.DEFAULT_MESH_RES
# The detail DEM is fetched at 512² but its real source resolution is only ~30–90 m
# (SRTM / Copernicus, or ~10 m USGS), so a 512² visual mesh + 512² HeightMapShape3D
# collider (262 k verts/cells over a 3 km patch = ~5.9 m spacing) is heavily
# oversampled — pure GPU/physics/RAM cost for no real fidelity, and the single
# biggest load-phase spike (overshooting it can exit the process with no error via a
# Windows GPU TDR / OOM on a fresh uncached load). The DEM is resampled to this
# resolution AS SOON AS IT ARRIVES (see _on_elevation_ready), so the mesh, the
# collider, AND footing queries (vegetation + building grounding) all share ONE
# surface — trees and buildings sit exactly on the ground the player sees and walks.
const DETAIL_MESH_RES := 256
const FPV_DRONE_SCENE := preload("res://scenes/gameplay/fpv_drone.tscn")
const _IMAGERY_SERVICE := preload("res://core/terrain/imagery_service.gd")
const DRONE_SPAWN_CLEARANCE_M := 0.1
const DRONE_SPAWN_OFFSET := Vector3(5.0, 0.0, 5.0)

# Spawn-clearing: when the map centre falls inside an OSM building footprint
# (e.g. the picked address is a rooftop), walk outward on a widening ring until
# an open-ground point is found so the player doesn't start trapped in the mesh.
const SPAWN_CLEAR_RING_STEP_M := 5.0
const SPAWN_CLEAR_MAX_RADIUS_M := 150.0
const SPAWN_CLEAR_ANGLE_STEPS := 16
# Extra push (m) past the first clear point so the player lands clearly outside
# the wall rather than flush against it.
const SPAWN_CLEAR_MARGIN_M := 3.0

const TERRAIN_EDIT_UI_SCRIPT := preload("res://scenes/ui/terrain_edit_ui.gd")
const EDIT_TOOLBAR_UI_SCRIPT := preload("res://scenes/ui/toolbar/edit_toolbar_ui.gd")
const TERRAIN_OPTIONS_UI_SCRIPT := preload("res://scenes/ui/terrain_options_ui.gd")
const VEGETATION_EDIT_UI_SCRIPT := preload("res://scenes/ui/vegetation_edit_ui.gd")
const VEGETATION_PREVIEW_EDITOR_SCRIPT := preload("res://scenes/ui/vegetation_preview_editor.gd")
const CAMP_SCATTER_UI_SCRIPT := preload("res://scenes/ui/camp_scatter_ui.gd")
const SPACE_EDIT_UI_SCRIPT := preload("res://scenes/ui/space_edit_ui.gd")
const PLACED_PROPS_UI_SCRIPT := preload("res://scenes/ui/placed_props_ui.gd")
const PLACED_PROP_EDIT_UI_SCRIPT: GDScript = preload("res://scenes/ui/placed_prop_edit_ui.gd")
const POND_EDIT_MODAL_SCRIPT := preload("res://scenes/ui/pond_edit_ui.gd")
const VEG_AREA_FILL_UI_SCRIPT := preload("res://scenes/ui/veg_area_fill_ui.gd")
const STARSHADE_EDIT_MODAL_SCRIPT := preload("res://scenes/ui/starshade_edit_modal.gd")
const PALLET_RACK_BUILDER_MODAL_SCRIPT := preload("res://scenes/ui/pallet_rack_builder_modal.gd")
const FLATPACK_DESIGNER_MODAL_SCRIPT := preload("res://scenes/ui/flatpack_designer_modal.gd")
const DOMELAB_MODAL_SCRIPT := preload("res://scenes/ui/domelab_modal.gd")
const VEHICLELAB_MODAL_SCRIPT := preload("res://scenes/ui/vehiclelab_modal.gd")
const TOROIDLAB_MODAL_SCRIPT := preload("res://scenes/ui/toroidlab_modal.gd")
const PVLAB_MODAL_SCRIPT := preload("res://scenes/ui/pvlab_modal.gd")
const GANTRYLAB_MODAL_SCRIPT := preload("res://scenes/ui/gantrylab_modal.gd")
const BUNDLE_IMPORTER_SCRIPT := preload("res://core/linkagelab/bundle_importer.gd")
const PLACED_PROP_SERVICE_SCRIPT := preload("res://core/placed_models/placed_prop_service.gd")
const CONFIG_PATH := "user://terrain_config.cfg"
## Set true to print TerrainLoader[mem] breadcrumbs during load.
const DEBUG_LOAD := false
## Idle frames between heavy GPU apply steps (mesh upload, shader compile, scatter).
const SETTLE_FRAMES := 3

var _main: Node = null
## True once the full load sequence has finished at least once (see map_load_complete).
var load_completed := false
## True once auto-veg scatter finished (or was skipped). Independent of load_completed
## on large maps where scatter runs in the background after walkable.
var auto_veg_ready := false
var _lat := 0.0
var _lon := 0.0
## Points of interest (core/poi/): KML pins imported from Google Earth, one
## layer per site through WorldPaths, drawn by a PoiRuntime under Terrain.
var pois: PoiLayer = null
var _pois_path := ""
var _poi_runtime: PoiRuntime = null
var _show_pois := true
var _map_label := ""
var _half_extent := HALF_EXTENT_DEFAULT
var _detail_half_extent := DETAIL_HALF_EXTENT_DEFAULT
var _osm_half_extent := OSM_HALF_EXTENT_DEFAULT
var _seam_feather_m := TerrainBuilder.DEFAULT_FEATHER_M
var _detail_vertical_offset := 0.0
## Slide OSM geometry onto imagery (m): +east / +north. Raw Overpass/cache stays
## unoffset in _osm_vectors_raw / _auto_veg_data_raw; applied copies feed attach.
var _osm_offset_east_m := 0.0
var _osm_offset_north_m := 0.0
## True after the player nudges or locks an auto-seed (don't re-overwrite).
var _osm_offset_user_set := false
var _osm_vectors_raw: Dictionary = {}
var _auto_veg_data_raw: Dictionary = {}
var _from_resume := false
var _force_refetch := false
## True when this launch skipped loading user:// placed props / building styles
## (fresh / no-cache). Prevents reground from wiping the on-disk prop file.
var _user_overlays_ephemeral := false
## Terrain UI: show/hide DEM+OSM world geometry (does NOT control cache loading —
## map-select "Load from cache" / _force_refetch is the source of truth for that).
var _cached_geometry_visible := true

var _elev_grid := PackedFloat32Array()
var _elev_cols := 0
var _elev_rows := 0
var _elev_done := false
var _drape: Texture2D = null
var _img_done := false
var _detail_drape: Texture2D = null
var _hyper_drape: Texture2D = null
## Native-resolution site patch drape + the half-extent it was fetched at.
var _site_drape: Texture2D = null
var _site_half_m := 0.0
## Hyper patch half-extent the CURRENT hyper drape was requested at (0 = none):
## the tier or the hi-res patch can change between request and arrival.
var _hyper_half_m := 0.0
## The half-extents of the hyper / site drapes actually ON SCREEN (the two
## above are the latest request's): a request that fails with nothing to fall
## back to restores these, so the layer still showing keeps its own size.
var _hyper_drape_half := 0.0
var _site_drape_half := 0.0
## Per-world imagery (see "Per-world imagery"): the world's mode, its imported
## imagery tier, the tier a failed download falls back to, the tier each layer
## was last asked for at, and the layers that fell back this session.
var _imagery_mode := "local"
var _imagery_saved_tier := -1
var _imagery_fallback_tier := -1
## The world's sharp-layer source: ImagerySources.SHARP_SHARPEST | SHARP_NEWEST.
var _imagery_sharp := ImagerySources.SHARP_SHARPEST
## "Shoreline over time" (ShorelineHistory, a child made on first use): the
## world's record (world.json terrain_imagery.history) and whether an archived
## capture that was not cached yet waits for the load to finish.
var _history_rec: Dictionary = {}
var _shoreline: ShorelineHistory = null
var _history_deferred := false
## The sea (SeaLevelService, a child "Coast" made on first use) and the
## world's record (world.json terrain_imagery.coast). The coarse grid's
## ocean + the seabed under a DEM's flat sea are worked out in compose.
var _coast_rec: Dictionary = {}
var _coast: SeaLevelService = null
var _coast_coarse: Dictionary = {}
var _seabed_key := ""
var _seabed_base := PackedFloat32Array()
var _seabed_detail_key := ""
var _seabed_detail := PackedFloat32Array()
var _imagery_tag_tier := {}
var _imagery_tag_shown := {}
## The cache key each layer was last asked for. A result with another key is
## an earlier request finishing late (a mode switch while it downloaded) and is
## dropped — it would otherwise put the previous mode's layer back on screen.
var _imagery_tag_key := {}
var _imagery_fell_back := {}
## A base / detail DEM that landed after its load phase had given up waiting
## (the world went on flat or without the hi-res patch): applied once the load
## sequence finishes instead of being dropped on the floor.
var _late_base_dem := false
var _late_detail_dem := false
## Why the base DEM failed this load (ElevationService's reason). The phase
## await only reports true/false, so a refused fetch used to be reported as
## "timed out waiting for elevation" — which hid the Open-Meteo quota answer.
var _base_elev_fail_reason := ""
## Gemini-enhanced hero patch drape + its geo bbox (null until generated/cached).
var _ai_drape: Texture2D = null
var _ai_bbox: Dictionary = {}
var _ai_request_active := false
var _built := false
var _spawn_ground_y := 0.0
var _built_grid := PackedFloat32Array()
var _built_collision_grid := PackedFloat32Array()
var _built_center_elev := 0.0
var _built_extent := 0.0
var _explore_drone: FPVDrone = null
var _buildings_root: Node3D = null
var _buildings_data: Array = []
var _water_root: Node3D = null
var _water_data: Array = []
var _flow_w := 1.0
var _flow_level := 0.0
var _flow_speed := 1.0
var _flow_churn := 1.0
var _flow_alpha := 0.88
var _camps_root: Node3D = null
var _camp_profiles: Dictionary = {}
var _camp_scatter_ui: Control = null
## Player-painted camp areas (core/camps/). Separate from the street-following
## `_camps_root` above: these are saved per map and survive every regenerate.
var camp_areas: CampAreaLayer = null
var _camp_areas_path := ""
var _camp_area_runtime: CampAreaRuntime = null
var _camp_excl_index: RefCounted = null
var _camp_undo: Array = []
var _camp_highlight: MeshInstance3D = null
var _camp_style_modal: Control = null
var _camp_focus_id := ""
const CAMP_UNDO_MAX := 24
var _base_dem_grid := PackedFloat32Array()
var _detail_elev_grid := PackedFloat32Array()
var _detail_elev_cols := 0
var _detail_elev_rows := 0
var _detail_elev_done := false
var _detail_elev_resolved := false
var _osm_vectors: Dictionary = {}
var _terrain_edits: TerrainEditGrid = null
var _terrain_edit_ui: Control = null
## The unified edit toolbar (scenes/ui/toolbar/) — coexists with the legacy
## T/V docks (now on Shift+T / Shift+V) until it fully replaces them.
var _edit_toolbar_ui: Control = null
var _space_edit_ui: Control = null
var _terrain_options_ui: Control = null
var _vegetation_layer: VegetationLayer = null
var _vegetation_edit_ui: Control = null
var _vegetation_preview_ui: Control = null
var _auto_veg_layer: AutoVegetationLayer = null
var _auto_veg_data: Dictionary = {}
var _auto_veg_generated := false
var _auto_veg_edits: AutoVegetationEdits = null
var _veg_style: Dictionary = {}
## Re-entrancy guard for the async auto-veg GPU rebuild: overlapping rebuilds
## clear + re-add the same MultiMesh children concurrently (a native crash / GPU
## spike risk), so a rebuild requested while one is running just marks it dirty
## and the in-flight rebuild re-runs once with the latest state when it finishes.
var _auto_rebuild_active := false
var _auto_rebuild_dirty := false
var _veg_undo := VegetationUndo.new()
## F-054 phase 2: plant ids the last Plant on each stand tag appended (its undo).
var _food_plant_undo: Dictionary = {}
## Vegetation growth is a PURE FUNCTION of the calendar (VegGrowthModel): each
## plant's birth year rides its MultiMesh instance data and the shaders evaluate
## its size from one `growth_year` uniform. The loader's whole job is to say what
## year it is (_push_growth_year) and to stamp a birth year on painted plants.
## There is no growth clock, no tick and no kill-and-reseed pass any more.
var _growth_year_pushed := NAN
var _growth_frozen_pushed := false
## Fruit on food trees (F-054 slice 5a): the last day + holds signature handed to
## VegetationEnvironmentSync.set_fruit, and the msec of the last graph walk.
var _fruit_sig_pushed := "-"
var _fruit_walk_msec := -100000
## Climelapse pre-bake (Phase 3–4): calendar keyframes + per-instance scale snapshots.
const CLIMELAPSE_ROOT := "user://climelapses"
var _export_render_start := NAN
var _export_render_end := NAN
var _export_time_scale := 1.0
var _clim_play_target_kf := -1
const CLIM_PLAY_SCALE_BUDGET := 12000
var _climelapse_capture: ClimelapseCapture = null
var _export_mp4_path := ""
var _export_camera: ClimelapseCameraRig = null
var _export_pending := false
var _export_fps := 30
## Camera keyframes for the hyperlapse export, each pinned to a timeline
## moment (ClimelapseKeyframes). Saved per world (WorldPaths kind
## "climelapse_keys"), loaded lazily on first use.
var _clim_keys: ClimelapseKeyframes = null
## This world's real cameras (F-052; RealCameraStore document, WorldPaths kind
## "real_cameras"), loaded lazily on first use by real_cameras_doc().
var _real_cams_doc: Dictionary = {}
var _real_cams_loaded := false
var _clim_preview: ClimelapsePreview = null
var _clim_path_editor: Control = null
var _placed_prop_layer: PlacedPropLayer = null
## Linkage fold-to-pack sweeps currently animating (prop_id → true) — a
## second Pack press mid-fold must not double-toggle the sweep.
var _pack_anim_in_flight: Dictionary = {}
## The longest a Linkage frame's stow sweep is waited for before it is packed
## anyway (frames; the sweep itself is LinkageDeployRuntime.FULL_CYCLE_S).
const PACK_SWEEP_MAX_FRAMES := 1800
var _placed_props_ui: Control = null
var _placed_prop_edit_ui: Control = null
## Click-to-move from PlacedPropEditUI Move button (see begin_prop_reposition).
var _reposition_prop: PlacedProp = null
## Ctrl+Z / Ctrl+Y for placed-prop moves (F-049 slice 2).
var _prop_moves := PropMoveHistory.new()
var _reposition_valid := false
var _reposition_cam_follow := true
const REPOSITION_FOLLOW_LERP := 4.0
var _building_focus_idx: int = -1
## Per-building style overrides (Building Builder). Styled buildings are
## excluded from the merged Buildings mesh and rebuilt as individual children
## of the BuildingsCustom node ("B_<tag>").
var _building_style_layer: BuildingStyleLayer = null
## Player-tagged NPC spaces (restroom/kitchen/sleep/water point) for this map.
var npc_spaces: SpaceRegistry = null
var _custom_buildings_root: Node3D = null
var _starshade_edit_ui: Control = null
var _pond_edit_ui: Control = null
## The player's MAX FILL LEVEL per still-water body (tag -> world Y): a dam
## above the basin's natural rim. The spill height becomes max(basin rim,
## this), so inflow can raise the pond past the rim, capacity grows as a
## vertical wall over the footprint (area x extra depth) and the graph tank's
## rim follows. Persisted in the user_water file; map ponds carry it too.
var _pond_max_levels: Dictionary = {}
## tag -> PondLevelHandle (the grabbable surface in the world).
var _pond_level_handles: Dictionary = {}
var _veg_area_fill_ui: Control = null
var _pallet_rack_builder_ui: Control = null
var _flatpack_designer_ui: Control = null
var _domelab_ui: Control = null
var _vehiclelab_ui: Control = null
var _toroidlab_ui: Control = null
var _pvlab_ui: Control = null
var _gantrylab_ui: Control = null
var _building_highlight: MeshInstance3D = null
## OSM solar arrays built in-world but NOT auto-added to the graph. Each record:
## {name, poly, panel_count, watts, base_y, tilt, azimuth, tag, added}. The player
## targets one via the crosshair (see pick_solar_array_at_world) and confirms to add
## it to the system graph — nothing is added automatically on load.
var _solar_arrays: Array = []
var _solar_focus_idx: int = -1
var _solar_highlight: MeshInstance3D = null
var _solar_graph_highlight_idx: int = -1
var _scene_graph_highlight: Node3D = null
## Persist which arrays the player already added across in-session terrain rebuilds
## (tag -> {count, watts}); drives the accumulated SolarUI generation total.
var _added_solar_tags: Dictionary = {}
## OSM / sculpted still-water pond focus (crosshair → Add pond to graph).
var _water_focus_idx: int = -1
var _water_highlight: MeshInstance3D = null
var _added_pond_tags: Dictionary = {}
## Cached D8 watershed on the composed walkable heightfield (optional overlay).
var _watershed_analysis = null
## Transient Site Plan / Elev preview for pond watershed designate (world XZ poly).
var _watershed_preview: Dictionary = {}
## Teal ground outline while watershed preview / designate is active.
var _watershed_highlight: MeshInstance3D = null
var _veg_highlight: MeshInstance3D = null
## Separate mesh for the crosshair-focused OSM area outline (Phase 8) — it and
## the paint selection used to fight over one node.
var _veg_area_highlight: MeshInstance3D = null
## Crosshair-focused OSM vegetation area (index into _auto_veg_data["polygons"]).
## Highlighted like buildings; Interact / the O action opens the Tune look modal
## seeded to that area's veg type (see pick_veg_area_at_world / open_veg_area_modal).
var _veg_focus_idx: int = -1
var _veg_focus_area: Dictionary = {}
var _footing_grid := PackedFloat32Array()
var _detail_surface_grid := PackedFloat32Array()
var _detail_collision_active := false
const DRONE_GROUND_CLEARANCE_M := 1.5
var _selection_highlight: MeshInstance3D = null
var _last_selection_rect := Rect2(-99999.0, -99999.0, 0.0, 0.0)
var _last_veg_poly_hash := 0
var _last_veg_highlight_color_hash := 0
var _locked_yaw := 0.0
## Player-designated ponds (sculpted basins filled with water). Each: {points, kind,
## tag, user}. Merged into _water_data so they drape with the OSM water shader and
## survive reloads via user://maps/user_water_<lat>_<lon>.json.
var _user_water_data: Array = []
## Per-map fabricated-part inventory (CNC/printer output) for the crafting
## mechanic. Persisted via user://maps/inventory_<lat>_<lon>.json.
var _part_inventory: PartInventory = null
## Persistent mud/clay/concrete prints that dried in place on the map.
## Persisted via user://maps/printed_objects_<lat>_<lon>.json.
var _printed_objects: Array = []
## ---------------------------------------------------------------------------
## Undo snapshots (water bodies + region-scoped tile edits), capped.
const SCULPT_UNDO_MAX := 16
var _sculpt_undo_stack: Array = []
## True while the terrain sculpt dock is open (drives the drone edit-camera meta).
var _sculpt_session := false
## Legacy earthworks records, loaded only so _migrate_legacy_edits_to_tiles() can
## bake them into the high-res tile layer and then clear them. No longer created.
var _earthworks: Array = []
var _sculpt_highlight: MeshInstance3D = null

## High-resolution edit layer (ROADMAP terrain-builder reimagining). The tile
## store is the persistent data + region-scoped undo; TerrainHeightField renders
## each edited tile as its own hi-res mesh + collider on top of the base terrain,
## while the DetailGround mesh/collider are SUNK beneath active tiles so cut
## bowls are neither occluded visually nor bridged by the coarser collider.
var _edit_tiles: TerrainEditTiles = null
## The DELTA STACK. `_edit_tiles` above is the PLAYER layer (sculpt tools,
## undo, saved to terrain_tiles_*.bin). `_channel_tiles` is PROCEDURAL — the
## waterway channels the WaterNetwork carves, regenerated from the stream
## features and never in player undo. `_composed_tiles` = channel + player,
## summed per touched tile; it is what the HeightField renders and the
## DetailGround sink reads. Ground queries sum the two layers directly
## (`_edit_tile_delta`), so they are exact even before a recompose.
var _channel_tiles: TerrainEditTiles = null
var _composed_tiles: TerrainEditTiles = null
## The composed tiles that hold an edit (keys of _composed_tiles), kept as tiles are
## composed; null = build it again. _composed_sig_parts is its sorted string.
var _composed_edit_keys: Variant = null
var _composed_sig_parts := ""
## A copy of the composed tiles for the sink's worker, brought up to date only
## for the tiles composed since the last job (copying all 600 took ~10 ms).
var _sink_snap: TerrainEditTiles = null
var _sink_snap_stale := {}
## Earthworks round placed structures (core/earthworks/): berms, cuts, ramps
## and the hidden interior of a sunken room. Re-derived from prop records by
## the Earthworks child; never in player undo, never saved.
var _structure_tiles: TerrainEditTiles = null
## Terraced fields (core/terrace/): stepped floors cut into the hillside,
## re-derived from the terrace records by the Terraces child. Part of the
## GROUND (a structure stands on a terrace), never in player undo.
var _terrace_tiles: TerrainEditTiles = null
## The mapped streets (core/city/, F-058 phase 3a): the ground graded to every
## street within the city's reach. Between the channels and the terraces (D6),
## re-derived by CityStreets, never in player undo, never in the save.
var _city_tiles: TerrainEditTiles = null
var _height_field: TerrainHeightField = null
## Signature of the sink currently baked into the DetailGround mesh/collider —
## skips the (relatively) heavy detail-patch rebuild when nothing changed.
var _detail_sink_sig := ""

var _load_overlay: TerrainLoadOverlay = null
var _load_progress: TerrainLoadProgress = null
var _load_ui_active := false
var _load_hint := ""
var _load_fast_path := false
var _from_globe_transition := false
var _osm_prefetched_for_build := false
var _footing_rev := 0
var _buildings_built_sig := ""
var _detail_img_resolved := false
var _detail_img_retry_zoom := -1
var _refresh_pending: Dictionary = {}
var _auto_veg_generate_queued := false
var _auto_veg_scatter_pending := false
var _auto_veg_scatter_regen := false
var _manual_veg_pending := false
## Phase 3a: SoI centre the veg detail rings were last built around, and the
## debounce flag for re-ringing after the player relocates the pin.
## Phase 3b: in-process impostor baker (windowed only) + rebuild debounce so
## a burst of bake completions triggers ONE veg rebuild.
var _impostor_baker: VegImpostorBaker = null
var _impostor_rebuild_pending := false
## Far-tier reach the current veg build was made with (_impostor_reach_m).
var _impostor_reach_built_m := 0.0
var _impostor_reach_rebuild_pending := false
## Globe lens / snowglobe orbit cap (graph_soi_preview_service + 
## soi_snowglobe_camera MAX_ORBIT_MULT) and the 256 m chunk half-diagonal.
const IMPOSTOR_GLOBE_ORBIT_MULT := 4.5
const IMPOSTOR_CHUNK_HALF_DIAG_M := 182.0
const IMPOSTOR_REACH_MAX_M := 8000.0

## True while _run_load_sequence() owns the pipeline (callbacks must not kick off
## parallel fetches or GPU-heavy side effects).
var _load_sequence_active := false
var _phase_waiting := false
var _phase_key := ""
var _phase_ok := false


func _ready() -> void:
	PlacedPropRuntime.earthworks_grade_fn = Callable(self, "ground_without_structures")
	ServiceLocator.provide(ServiceLocator.TERRAIN_LOADER, self)
	add_to_group(WorldSession.PERSIST_GROUP)
	_main = get_parent()
	# Deferred: Main is still "busy setting up children" during our _ready, so
	# add_child() on it would fail. By the deferred call Main is fully ready.
	_begin.call_deferred()


## Push the current weather-driven ground snow cover to the terrain shader(s).
## Cheap (two shader-param sets); runs only once terrain is built.
func _process(delta: float) -> void:
	if _water_job != null or not _water_old_jobs.is_empty():
		_poll_water_jobs()
	if Engine.is_editor_hint() or not _built or _main == null:
		return
	# Hydro Lab suspends world CPU — skip snow/growth/water uniform storm.
	if _main.has_method("is_world_suspended_for_lab") \
			and bool(_main.call("is_world_suspended_for_lab")):
		return
	if _reposition_prop != null:
		_tick_prop_reposition(delta)
	_tick_vehicle_logistics(delta)
	_tick_sward(delta)
	_recheck_roof_solar(delta)
	PerfMonitor.begin("terrain_tick")
	if _veg_hidden:
		_veg_hide_poll -= delta
		if _veg_hide_poll <= 0.0:
			_veg_hide_poll = 0.5
			_apply_vegetation_visibility()
	_push_growth_year()
	_push_fruit_uniforms()
	_apply_water_flow(delta)
	PerfMonitor.end("terrain_tick")
	PerfMonitor.begin("terrain_season")
	_tick_season_uniforms()
	PerfMonitor.end("terrain_season")


## The snow / leaf-litter / floor-moss uniforms on the ground and building
## materials. Litter is change-gated on the season; snow is pushed whenever the
## amount or depth moved since the last push.
func _tick_season_uniforms() -> void:
	if not _main.has_method("get_snow_amount"):
		return
	var snow := clampf(float(_main.call("get_snow_amount")), 0.0, 1.0)
	var depth_m := 0.0
	if _main.has_method("get_snow_depth_m"):
		depth_m = clampf(float(_main.call("get_snow_depth_m")), 0.0, SeasonModel.SNOW_DEPTH_MAX_M)
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	var litter := 0.0
	if _litter_tex != null and _main.has_method("get_season_signals"):
		var sig: Variant = _main.call("get_season_signals")
		if sig is Dictionary:
			litter = VegLitterMask.strength_for_season(sig as Dictionary, snow)
	# Litter moves only with the season, so a settled date pushes nothing.
	var litter_due := absf(litter - _litter_pushed) > 0.001
	if litter_due:
		_litter_pushed = litter
	# Snow likewise: pushed when the amount or depth moved, and otherwise on a
	# slow poll so a drape swap or a building rebuild (a fresh material that
	# never saw the value) catches up within SNOW_REPUSH_S. It used to walk
	# every ground and building material every frame.
	var snow_key := Vector2(snappedf(snow, 0.002), snappedf(depth_m, 0.005))
	var now_ms := Time.get_ticks_msec()
	var snow_due := snow_key != _snow_pushed_key or _street_materials_swapped(terrain) \
			or now_ms - _snow_pushed_at_ms > int(SNOW_REPUSH_S * 1000.0)
	if snow_due:
		_snow_pushed_key = snow_key
		_snow_pushed_at_ms = now_ms
	for node_name in ["Ground", "DetailGround"]:
		var mi := terrain.get_node_or_null(node_name) as MeshInstance3D
		if mi == null:
			continue
		if snow_due:
			_push_snow_to_mesh(mi, snow, depth_m)
		if litter_due:
			_push_litter_to_mesh(mi, litter)
		# A drape swap replaces the material: re-push the moss when it lost it.
		if not _floor_moss.is_empty():
			var msm := mi.material_override as ShaderMaterial
			# An unset uniform reads back null (float(null) is a runtime error).
			var moss_now: Variant = msm.get_shader_parameter("moss_strength") \
					if msm != null else null
			if msm != null and (moss_now == null or float(moss_now) != _floor_moss_effective()):
				_push_floor_moss()
		if not _forest_floor.is_empty():
			var fsm := mi.material_override as ShaderMaterial
			var ffl_now: Variant = fsm.get_shader_parameter("ffl_strength") if fsm != null else null
			if fsm != null and (ffl_now == null or float(ffl_now) != _forest_floor_effective()):
				_push_floor_moss()
		var ew2 := _earthworks_or_null()
		if ew2 != null and not ew2.mask_current_on(mi.material_override as ShaderMaterial):
			ew2.push_mask()
	if snow_due:
		_apply_snow_to_buildings(terrain, snow, depth_m)


## The snow value last pushed to the ground / building materials and when.
const SNOW_REPUSH_S := 2.0
var _snow_pushed_key := Vector2.INF
var _snow_pushed_at_ms := -100000


func _apply_water_flow(delta: float) -> void:
	if _water_root == null or _main == null or not _main.has_method("get_water_flow"):
		return
	var target: Dictionary = _main.call("get_water_flow")
	var k := clampf(delta * 3.0, 0.0, 1.0)
	_flow_w = lerpf(_flow_w, float(target.get("width_scale", 1.0)), k)
	_flow_level = lerpf(_flow_level, float(target.get("level_m", 0.0)), k)
	_flow_speed = lerpf(_flow_speed, float(target.get("speed_scale", 1.0)), k)
	_flow_churn = lerpf(_flow_churn, float(target.get("churn", 1.0)), k)
	_flow_alpha = lerpf(_flow_alpha, float(target.get("water_alpha", 0.88)), k)
	# The eased values settle and then stop moving: skip the eight uniform
	# writes when nothing moved by a visible amount. Re-sent every
	# FLOW_REPUSH_S anyway, so rebuilt water materials pick the values up.
	var vals := PackedFloat32Array([_flow_w, _flow_level, _flow_speed, _flow_churn, _flow_alpha])
	_flow_repush_s -= delta
	if _flow_repush_s > 0.0 and _flow_pushed.size() == vals.size():
		var moved := false
		for i in vals.size():
			if absf(vals[i] - _flow_pushed[i]) > 1e-4:
				moved = true
				break
		if not moved:
			return
	_flow_pushed = vals
	_flow_repush_s = FLOW_REPUSH_S
	WaterBuilder.apply_flow_visuals(_water_root, _flow_w, _flow_level,
		_flow_speed, _flow_churn, _flow_alpha)


## _apply_water_flow's last push (see there).
const FLOW_REPUSH_S := 2.0
var _flow_pushed := PackedFloat32Array()
var _flow_repush_s := 0.0


func _push_snow_to_mesh(mi: MeshInstance3D, snow: float, depth_m: float) -> void:
	if mi == null:
		return
	var mats: Array[ShaderMaterial] = []
	if mi.material_override is ShaderMaterial:
		mats.append(mi.material_override as ShaderMaterial)
	if mi.mesh != null:
		for si in mi.mesh.get_surface_count():
			var sm := mi.get_surface_override_material(si)
			if sm is ShaderMaterial and not mats.has(sm):
				mats.append(sm as ShaderMaterial)
	for sm in mats:
		if sm.shader == null:
			continue
		if not (TerrainBuilder.is_terrain_detail_shader(sm)
				or BuildingBuilder.is_building_shader(sm.shader)):
			continue
		sm.set_shader_parameter("snow_amount", snow)
		sm.set_shader_parameter("snow_depth_m", depth_m)
		# World buildings take the weather look (F-048 1b); a studio's copy of
		# the same shader keeps its 0 (BuildingBuilder.make_*_material).
		if not TerrainBuilder.is_terrain_detail_shader(sm):
			sm.set_shader_parameter("wx_look_receive", 1.0)
			sm.set_shader_parameter("snow_map_receive", 1.0)


## Phase 6 leaf litter: the coverage mask (built once per scatter) plus the live
## seasonal strength. Only the terrain shader carries these uniforms.
var _litter_tex: ImageTexture = null
var _litter_extent_m := 0.0
## The strength last written, so a settled season skips the per-frame push (the
## same "did it move?" discipline VegetationEnvironmentSync uses).
var _litter_pushed := -1.0


func _push_litter_to_mesh(mi: MeshInstance3D, strength: float) -> void:
	if mi == null:
		return
	var sm := mi.material_override as ShaderMaterial
	if not TerrainBuilder.is_terrain_detail_shader(sm):
		return
	if _litter_tex == null:
		sm.set_shader_parameter("litter_extent_m", 0.0)
		return
	sm.set_shader_parameter("litter_tex", _litter_tex)
	sm.set_shader_parameter("litter_extent_m", _litter_extent_m)
	sm.set_shader_parameter("litter_strength", 0.0 if _veg_hidden else strength)


## Rasterise the deciduous instances into the ground litter mask. Called once
## per scatter; null (no broadleaf trees on this map) disables the layer.
func _rebuild_litter_mask() -> void:
	_litter_tex = null
	_litter_extent_m = 0.0
	_litter_pushed = -1.0
	if _auto_veg_layer == null:
		return
	var extent := maxf(_built_extent, _half_extent * 2.0)
	if extent <= 0.0:
		return
	_litter_tex = VegLitterMask.build(_auto_veg_layer.bulk, extent)
	if _litter_tex != null:
		_litter_extent_m = extent


## The street's roof material the last snow push went to (its instance id).
var _snow_street_mat_id := 0


## One block of the merged street, or null. Every block shares the same wall and
## roof material, so what is set on one block's is set on the whole street.
func _street_block(terrain: Node3D) -> MeshInstance3D:
	var root := terrain.get_node_or_null("Buildings")
	if root == null:
		return null
	for c in root.get_children():
		if c is MeshInstance3D and str(c.name).begins_with(BuildingBuilder.BLOCK_PREFIX) \
				and (c as MeshInstance3D).mesh != null:
			return c as MeshInstance3D
	return null


func _street_material_id(block: MeshInstance3D) -> int:
	if block == null or block.mesh.get_surface_count() < 2:
		return 0
	var m := block.get_surface_override_material(1)
	return m.get_instance_id() if m != null else 0


## True when a photo drape or a rebuild gave the street new materials since the
## last push: they start with no snow and no weather look.
func _street_materials_swapped(terrain: Node3D) -> bool:
	return _street_material_id(_street_block(terrain)) != _snow_street_mat_id


func _apply_snow_to_buildings(terrain: Node3D, snow: float, depth_m: float) -> void:
	var block := _street_block(terrain)
	_push_snow_to_mesh(block, snow, depth_m)
	_snow_street_mat_id = _street_material_id(block)
	var custom := terrain.get_node_or_null("BuildingsCustom")
	if custom == null:
		return
	for child in custom.get_children():
		if child is MeshInstance3D:
			_push_snow_to_mesh(child as MeshInstance3D, snow, depth_m)


func _begin() -> void:
	_resolve_location()

	if _main != null and _main.has_method("apply_location"):
		_main.apply_location(_lat, _lon, _map_label, true)

	_add_temp_floor()
	_begin_load_ui()
	_connect_load_services()
	_run_load_sequence()


func _connect_load_services() -> void:
	var es := get_node_or_null("/root/ElevationService")
	if es != null:
		if not es.elevation_ready.is_connected(_on_elevation_ready):
			es.elevation_ready.connect(_on_elevation_ready)
		if not es.elevation_failed.is_connected(_on_elevation_failed):
			es.elevation_failed.connect(_on_elevation_failed)
		if not es.elevation_progress.is_connected(_on_elevation_progress):
			es.elevation_progress.connect(_on_elevation_progress)
	var img := get_node_or_null("/root/ImageryService")
	if img != null:
		if not img.imagery_ready.is_connected(_on_imagery_ready):
			img.imagery_ready.connect(_on_imagery_ready)
		if not img.imagery_failed.is_connected(_on_imagery_failed):
			img.imagery_failed.connect(_on_imagery_failed)
		if not img.imagery_progress.is_connected(_on_imagery_progress):
			img.imagery_progress.connect(_on_imagery_progress)
	var ai := get_node_or_null("/root/AiImageryService")
	if ai != null:
		if not ai.ai_imagery_ready.is_connected(_on_ai_ready):
			ai.ai_imagery_ready.connect(_on_ai_ready)
		if not ai.ai_imagery_failed.is_connected(_on_ai_failed):
			ai.ai_imagery_failed.connect(_on_ai_failed)
	var bs := get_node_or_null("/root/BuildingService")
	if bs != null:
		if not bs.buildings_failed.is_connected(_on_buildings_failed):
			bs.buildings_failed.connect(_on_buildings_failed)
		if not bs.osm_vectors_ready.is_connected(_on_osm_vectors_ready):
			bs.osm_vectors_ready.connect(_on_osm_vectors_ready)
		if not bs.buildings_progress.is_connected(_on_buildings_progress):
			bs.buildings_progress.connect(_on_buildings_progress)
	var vs := get_node_or_null("/root/VegetationService")
	if vs != null:
		if not vs.vegetation_osm_ready.is_connected(_on_vegetation_osm_ready):
			vs.vegetation_osm_ready.connect(_on_vegetation_osm_ready)
		if not vs.vegetation_osm_failed.is_connected(_on_vegetation_osm_failed):
			vs.vegetation_osm_failed.connect(_on_vegetation_osm_failed)
		if not vs.vegetation_progress.is_connected(_on_vegetation_progress):
			vs.vegetation_progress.connect(_on_vegetation_progress)


## Drop all autoload-signal connections so a map switch (which frees this loader)
## can't deliver callbacks into freed nodes. The terrain data services are
## persistent autoloads, so their connections outlive this scene unless cleared.
func _exit_tree() -> void:
	_wait_water_jobs()
	_wait_road_graph_task()
	var es := get_node_or_null("/root/ElevationService")
	if es != null:
		if es.elevation_ready.is_connected(_on_elevation_ready):
			es.elevation_ready.disconnect(_on_elevation_ready)
		if es.elevation_failed.is_connected(_on_elevation_failed):
			es.elevation_failed.disconnect(_on_elevation_failed)
		if es.elevation_progress.is_connected(_on_elevation_progress):
			es.elevation_progress.disconnect(_on_elevation_progress)
	var img := get_node_or_null("/root/ImageryService")
	if img != null:
		if img.imagery_ready.is_connected(_on_imagery_ready):
			img.imagery_ready.disconnect(_on_imagery_ready)
		if img.imagery_failed.is_connected(_on_imagery_failed):
			img.imagery_failed.disconnect(_on_imagery_failed)
		if img.imagery_progress.is_connected(_on_imagery_progress):
			img.imagery_progress.disconnect(_on_imagery_progress)
	var ai := get_node_or_null("/root/AiImageryService")
	if ai != null:
		if ai.ai_imagery_ready.is_connected(_on_ai_ready):
			ai.ai_imagery_ready.disconnect(_on_ai_ready)
		if ai.ai_imagery_failed.is_connected(_on_ai_failed):
			ai.ai_imagery_failed.disconnect(_on_ai_failed)
	var bs := get_node_or_null("/root/BuildingService")
	if bs != null:
		if bs.buildings_failed.is_connected(_on_buildings_failed):
			bs.buildings_failed.disconnect(_on_buildings_failed)
		if bs.osm_vectors_ready.is_connected(_on_osm_vectors_ready):
			bs.osm_vectors_ready.disconnect(_on_osm_vectors_ready)
		if bs.buildings_progress.is_connected(_on_buildings_progress):
			bs.buildings_progress.disconnect(_on_buildings_progress)
	var vs := get_node_or_null("/root/VegetationService")
	if vs != null:
		if vs.vegetation_osm_ready.is_connected(_on_vegetation_osm_ready):
			vs.vegetation_osm_ready.disconnect(_on_vegetation_osm_ready)
		if vs.vegetation_osm_failed.is_connected(_on_vegetation_osm_failed):
			vs.vegetation_osm_failed.disconnect(_on_vegetation_osm_failed)
		if vs.vegetation_progress.is_connected(_on_vegetation_progress):
			vs.vegetation_progress.disconnect(_on_vegetation_progress)


func _unhandled_input(event: InputEvent) -> void:
	if not _built:
		return
	# The dock shortcuts below (V / Y / C / M / B / T) are plain letters, and
	# every branch calls set_input_as_handled() -- so without this guard, typing
	# a coordinate or a site name into any LineEdit opened an edit dock and ate
	# the character. Mouse events still pass through for prop repositioning.
	if event is InputEventKey and InputGuard.blocked(get_viewport()):
		return
	if _reposition_prop != null:
		if event.is_action_pressed("ui_cancel"):
			_cancel_prop_reposition()
			get_viewport().set_input_as_handled()
			return
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
				_confirm_prop_reposition()
				get_viewport().set_input_as_handled()
				return
	if event is InputEventKey and _try_prop_move_undo(event):
		get_viewport().set_input_as_handled()
		return
	# Legacy docks live on Shift+T / Shift+V while the unified toolbar proves
	# out. These branches MUST run before the plain-key ones: is_action_pressed
	# without exact_match also matches the shifted chord, so the plain branches
	# below pass exact_match=true and the legacy checks come first.
	if event.is_action_pressed("terrain_edit_legacy") and _terrain_edit_ui != null:
		_close_edit_toolbar()
		if _vegetation_edit_ui != null and _vegetation_edit_ui.visible:
			_vegetation_edit_ui.call("_exit_mode")
		if _placed_props_ui != null and _placed_props_ui.has_method("is_panel_open") \
				and bool(_placed_props_ui.call("is_panel_open")):
			_placed_props_ui.call("_exit_mode")
		if _camp_scatter_ui != null and _camp_scatter_ui.visible:
			_camp_scatter_ui.call("_exit_mode")
		_terrain_edit_ui.toggle_mode()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("vegetation_edit_legacy") and _vegetation_edit_ui != null:
		_close_edit_toolbar()
		if _terrain_edit_ui != null and _terrain_edit_ui.visible:
			_terrain_edit_ui.call("_exit_mode")
		if _placed_props_ui != null and _placed_props_ui.has_method("is_panel_open") \
				and bool(_placed_props_ui.call("is_panel_open")):
			_placed_props_ui.call("_exit_mode")
		if _camp_scatter_ui != null and _camp_scatter_ui.visible:
			_camp_scatter_ui.call("_exit_mode")
		_vegetation_edit_ui.toggle_mode()
		get_viewport().set_input_as_handled()
		return
	# Plain V = the unified toolbar, vegetation section (Shift+V keeps the
	# legacy dock). Like T, the dispatch stays live while the toolbar is open
	# because the tool overlay is not a blocking modal.
	if event.is_action_pressed("vegetation_edit", false, true) and _edit_toolbar_ui != null:
		if _terrain_edit_ui != null and _terrain_edit_ui.visible:
			_terrain_edit_ui.call("_exit_mode")
		if _vegetation_edit_ui != null and _vegetation_edit_ui.visible:
			_vegetation_edit_ui.call("_exit_mode")
		if _placed_props_ui != null and _placed_props_ui.has_method("is_panel_open") \
				and bool(_placed_props_ui.call("is_panel_open")):
			_placed_props_ui.call("_exit_mode")
		if _camp_scatter_ui != null and _camp_scatter_ui.visible:
			_camp_scatter_ui.call("_exit_mode")
		_edit_toolbar_ui.call("toggle_section", "veg")
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("space_edit", false, true) and _space_edit_ui != null:
		# Exact: Ctrl+Y (redo) must not open the space dock (F-049).
		_close_edit_toolbar()
		if _terrain_edit_ui != null and _terrain_edit_ui.visible:
			_terrain_edit_ui.call("_exit_mode")
		if _vegetation_edit_ui != null and _vegetation_edit_ui.visible:
			_vegetation_edit_ui.call("_exit_mode")
		if _camp_scatter_ui != null and _camp_scatter_ui.visible:
			_camp_scatter_ui.call("_exit_mode")
		_space_edit_ui.call("toggle_mode")
		get_viewport().set_input_as_handled()
		return
	# Shift+C = the legacy street-following camp dock. Like the other legacy
	# branches it must be tested BEFORE plain C (which passes exact_match).
	if event.is_action_pressed("camp_scatter_legacy") and _camp_scatter_ui != null:
		_close_edit_toolbar()
		if _terrain_edit_ui != null and _terrain_edit_ui.visible:
			_terrain_edit_ui.call("_exit_mode")
		if _vegetation_edit_ui != null and _vegetation_edit_ui.visible:
			_vegetation_edit_ui.call("_exit_mode")
		if _placed_props_ui != null and _placed_props_ui.has_method("is_panel_open") \
				and bool(_placed_props_ui.call("is_panel_open")):
			_placed_props_ui.call("_exit_mode")
		_camp_scatter_ui.toggle_mode()
		get_viewport().set_input_as_handled()
		return
	# Plain C = the unified toolbar, camps section.
	if event.is_action_pressed("camp_scatter", false, true) and _edit_toolbar_ui != null:
		# C is shared with `charge`. At a usable charging station the charge
		# wins: yield the event (do NOT consume) so the player's event-driven
		# handler takes it — deterministic in either _unhandled_input order,
		# unlike the old polling which fired BOTH.
		if _main != null:
			var plr := _main.get_node_or_null("Player")
			if plr != null and plr.has_method("charge_available") \
					and bool(plr.call("charge_available")):
				return
		if _terrain_edit_ui != null and _terrain_edit_ui.visible:
			_terrain_edit_ui.call("_exit_mode")
		if _vegetation_edit_ui != null and _vegetation_edit_ui.visible:
			_vegetation_edit_ui.call("_exit_mode")
		if _placed_props_ui != null and _placed_props_ui.has_method("is_panel_open") \
				and bool(_placed_props_ui.call("is_panel_open")):
			_placed_props_ui.call("_exit_mode")
		if _camp_scatter_ui != null and _camp_scatter_ui.visible:
			_camp_scatter_ui.call("_exit_mode")
		_edit_toolbar_ui.call("toggle_section", "camps")
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("placed_props_edit") and _placed_props_ui != null:
		_close_edit_toolbar()
		if _terrain_edit_ui != null and _terrain_edit_ui.visible:
			_terrain_edit_ui.call("_exit_mode")
		if _vegetation_edit_ui != null and _vegetation_edit_ui.visible:
			_vegetation_edit_ui.call("_exit_mode")
		_placed_props_ui.toggle_mode()
		get_viewport().set_input_as_handled()
		return
	# Plain T = the unified toolbar (terrain section). The toolbar runs in the
	# non-blocking tool overlay, so this dispatch stays live while it is open
	# and T toggles it closed — unlike the legacy docks, whose modal claim
	# makes InputGuard eat their own hotkey.
	if event.is_action_pressed("terrain_edit", false, true) and _edit_toolbar_ui != null:
		if _vegetation_edit_ui != null and _vegetation_edit_ui.visible:
			_vegetation_edit_ui.call("_exit_mode")
		if _terrain_edit_ui != null and _terrain_edit_ui.visible:
			_terrain_edit_ui.call("_exit_mode")
		if _placed_props_ui != null and _placed_props_ui.has_method("is_panel_open") \
				and bool(_placed_props_ui.call("is_panel_open")):
			_placed_props_ui.call("_exit_mode")
		if _camp_scatter_ui != null and _camp_scatter_ui.visible:
			_camp_scatter_ui.call("_exit_mode")
		_edit_toolbar_ui.call("toggle_section", "terrain")
		get_viewport().set_input_as_handled()
	# Shift+H = the unified toolbar's WATER section (streams, culverts, the
	# flow view). It had no key: every other section has one, and the only
	# way in was T then a click on the strip. Same switch-or-close rule as T.
	if event.is_action_pressed("water_edit", false, true) and _edit_toolbar_ui != null:
		if _vegetation_edit_ui != null and _vegetation_edit_ui.visible:
			_vegetation_edit_ui.call("_exit_mode")
		if _terrain_edit_ui != null and _terrain_edit_ui.visible:
			_terrain_edit_ui.call("_exit_mode")
		_edit_toolbar_ui.call("toggle_section", "water")
		get_viewport().set_input_as_handled()
	# Shift+R = the toolbar's ROUTE section: 3D runs of pipe and cable
	# between machines (Connect / Bend / Height / Along wall / Style).
	if event.is_action_pressed("route_edit", false, true) and _edit_toolbar_ui != null:
		if _vegetation_edit_ui != null and _vegetation_edit_ui.visible:
			_vegetation_edit_ui.call("_exit_mode")
		if _terrain_edit_ui != null and _terrain_edit_ui.visible:
			_terrain_edit_ui.call("_exit_mode")
		_edit_toolbar_ui.call("toggle_section", "route")
		get_viewport().set_input_as_handled()


func _resolve_location() -> void:
	# Extent priority: MapContext (this launch) → per-site meta → global config
	# → code defaults. Never seed from global config first — the last map's
	# 60 km world half-extent would otherwise pollute every other site.
	_half_extent = HALF_EXTENT_DEFAULT
	_detail_half_extent = DETAIL_HALF_EXTENT_DEFAULT
	_osm_half_extent = OSM_HALF_EXTENT_DEFAULT
	_osm_offset_east_m = 0.0
	_osm_offset_north_m = 0.0
	_osm_offset_user_set = false
	_imagery_mode = "local"
	_imagery_saved_tier = -1
	_imagery_fallback_tier = -1
	_imagery_sharp = ImagerySources.SHARP_SHARPEST
	_from_globe_transition = false
	_history_rec = {}
	_history_deferred = false
	if _shoreline != null and is_instance_valid(_shoreline):
		_shoreline.queue_free()
	_shoreline = null
	_coast_rec = {}
	if _coast != null and is_instance_valid(_coast):
		_coast.queue_free()
	_coast = null
	_coast_coarse = {}
	_seabed_key = ""
	_seabed_detail_key = ""
	_imagery_tag_tier.clear()
	_imagery_tag_shown.clear()
	_imagery_tag_key.clear()
	_imagery_fell_back.clear()
	var ctx := get_node_or_null("/root/MapContext")
	if ctx != null and ctx.has_pending:
		var d: Dictionary = ctx.consume()
		_lat = float(d["latitude"])
		_lon = float(d["longitude"])
		_starter_kit_pending = bool(d.get("starter_kit", false)) and not bool(d.get("from_resume", false))
		_tour_pending = bool(d.get("tour_on_load", false))
		_arrival_pending = bool(d.get("arrival", false)) and not bool(d.get("from_resume", false))
		_arrival_season = str(d.get("arrival_season", "spring"))
		_arrival_resume = bool(d.get("from_resume", false))
		_from_globe_transition = bool(d.get("from_globe_transition", false))
		var ti: Dictionary = d.get("terrain_imagery", {})
		_imagery_saved_tier = clampi(int(ti.get("saved_tier", -1)), -1, QUALITY_TIER_COUNT - 1)
		_imagery_mode = "saved" if str(ti.get("mode", "local")) == "saved" and _imagery_saved_tier >= 0 else "local"
		_imagery_sharp = ImagerySources.sharp_preference(ti.get("sharp", ""))
		_history_rec = ti.get("history", {}) if ti.get("history", {}) is Dictionary else {}
		_coast_rec = ti.get("coast", {}) if ti.get("coast", {}) is Dictionary else {}
		# A download that fails falls back to the imported imagery, else to the
		# tier this world was last shown at (still on disk from that visit).
		_imagery_fallback_tier = _imagery_saved_tier if _imagery_saved_tier >= 0 \
			else clampi(int(ti.get("tier", -1)), -1, QUALITY_TIER_COUNT - 1)
		_map_label = str(d.get("label", ""))
		var he := float(d["half_extent_m"])
		var dhe := float(d.get("detail_half_extent_m", 0.0))
		var ohe := float(d.get("osm_half_extent_m", 0.0))
		if he > 0.0:
			_half_extent = he
		if dhe > 0.0:
			_detail_half_extent = dhe
		if ohe > 0.0:
			_osm_half_extent = ohe
		_from_resume = bool(d.get("from_resume", false))
		_force_refetch = bool(d.get("force_refetch", false))
		_fill_extent_gaps(he <= 0.0, dhe <= 0.0, ohe <= 0.0)
		_sanitize_extents()
		# Map-select "Load from cache" is the sole source of truth for this session.
		TerrainCacheSettings.set_cache_enabled(not _force_refetch)
		_load_osm_offset_prefs()
		return
	# Fallback: the scene's current coordinates (set by save-load / location prefs).
	if _main != null:
		var la: Variant = _main.get("latitude")
		var lo: Variant = _main.get("longitude")
		if la != null and lo != null:
			_lat = float(la)
			_lon = float(lo)
	_fill_extent_gaps(true, true, true)
	_sanitize_extents()
	TerrainCacheSettings.set_cache_enabled(not _force_refetch)
	_load_osm_offset_prefs()


## Clamp the three sizes into range and keep the hi-res patch and the OSM
## square inside the world (TerrainExtents.sanitize). A saved 180 km world with
## a 10 km hi-res patch stays as it is; a hand-edited 0 or a patch bigger than
## the world does not reach a fetch.
func _sanitize_extents() -> void:
	var s := TerrainExtents.sanitize(_half_extent, _detail_half_extent, _osm_half_extent)
	_half_extent = float(s["world_half_m"])
	_detail_half_extent = float(s["detail_half_m"])
	_osm_half_extent = float(s["osm_half_m"])


## Fill unset extent fields: per-site meta first, then global config. Meta wins
## over config so a prior visit to this site isn't overwritten by another map.
func _fill_extent_gaps(fill_world: bool, fill_detail: bool, fill_osm: bool) -> void:
	if not fill_world and not fill_detail and not fill_osm:
		return
	var meta := TerrainCacheSettings.get_meta_extents(_lat, _lon)
	var cfg := ConfigFile.new()
	var has_cfg := FileAccess.file_exists(CONFIG_PATH) and cfg.load(CONFIG_PATH) == OK
	if fill_world:
		var he := float(meta.get("half_extent_m", 0.0))
		if he <= 0.0 and has_cfg:
			he = float(cfg.get_value("terrain", "world_half_extent_m", 0.0))
		if he > 0.0:
			_half_extent = he
	if fill_detail:
		var dhe := float(meta.get("detail_half_extent_m", 0.0))
		if dhe <= 0.0 and has_cfg:
			dhe = float(cfg.get_value("terrain", "detail_half_extent_m", 0.0))
		if dhe > 0.0:
			_detail_half_extent = dhe
	if fill_osm:
		var ohe := float(meta.get("osm_half_extent_m", 0.0))
		if ohe <= 0.0 and has_cfg:
			ohe = float(cfg.get_value("terrain", "osm_half_extent_m", 0.0))
		if ohe > 0.0:
			_osm_half_extent = ohe


func _detail_extent_m() -> float:
	return _detail_half_extent * 2.0


func get_terrain_extents() -> Dictionary:
	return {
		"half_extent_m": _half_extent,
		"detail_half_extent_m": _detail_half_extent,
		"osm_half_extent_m": _osm_half_extent,
		"seam_feather_m": _seam_feather_m,
		"osm_offset_east_m": _osm_offset_east_m,
		"osm_offset_north_m": _osm_offset_north_m,
	}


## Load persisted OSM↔imagery offset from map .tres / site meta (if any).
func _load_osm_offset_prefs() -> void:
	var path := "user://maps/loc_%s_%s.tres" % [
		CoordToken.token(_lat), CoordToken.token(_lon)]
	if FileAccess.file_exists(path):
		var md := load(path) as MapDefinition
		if md != null and (absf(md.osm_offset_east_m) > 0.01 \
				or absf(md.osm_offset_north_m) > 0.01):
			_osm_offset_east_m = md.osm_offset_east_m
			_osm_offset_north_m = md.osm_offset_north_m
			_osm_offset_user_set = true
			return
	var meta := TerrainCacheSettings.get_meta_extents(_lat, _lon)
	var ee := float(meta.get("osm_offset_east_m", 0.0))
	var nn := float(meta.get("osm_offset_north_m", 0.0))
	if absf(ee) > 0.01 or absf(nn) > 0.01:
		_osm_offset_east_m = ee
		_osm_offset_north_m = nn
		_osm_offset_user_set = true


func _persist_osm_offset() -> void:
	TerrainCacheSettings.save_meta_extents(
		_lat, _lon, _half_extent, _detail_half_extent, _osm_half_extent,
		_osm_offset_east_m, _osm_offset_north_m)
	var path := "user://maps/loc_%s_%s.tres" % [
		CoordToken.token(_lat), CoordToken.token(_lon)]
	if not FileAccess.file_exists(path):
		return
	var md := load(path) as MapDefinition
	if md == null:
		return
	md.osm_offset_east_m = _osm_offset_east_m
	md.osm_offset_north_m = _osm_offset_north_m
	ResourceSaver.save(md, path)


## Rebind working OSM / veg arrays from raw payloads + current offset, then
## re-attach overlays when the world is already built.
func _rebind_osm_registration(reattach: bool = true) -> void:
	if not _osm_vectors_raw.is_empty():
		_osm_vectors = OsmRegistration.offset_payload(
			city().merged(_osm_vectors_raw), _osm_offset_east_m, _osm_offset_north_m)
		_buildings_data = _osm_vectors.get("buildings", []) as Array
		_reconcile_osm_prop_idx()
		_refresh_water_data()
	if not _auto_veg_data_raw.is_empty():
		_auto_veg_data = OsmRegistration.offset_payload(
			_auto_veg_data_raw, _osm_offset_east_m, _osm_offset_north_m)
	if not reattach or not _built or _load_sequence_active:
		return
	_apply_osm_vectors_after_fetch()
	if not _auto_veg_data.is_empty():
		_queue_auto_veg_generate(_auto_veg_generated)


func _maybe_autoseed_brc_osm_offset() -> void:
	if _osm_offset_user_set:
		return
	if absf(_osm_offset_east_m) > 0.01 or absf(_osm_offset_north_m) > 0.01:
		return
	if _osm_vectors_raw.is_empty():
		return
	var suggested := OsmRegistration.suggest_brc_offset_m(
		_lat, _lon, _osm_vectors_raw)
	if suggested.length() < 80.0:
		return
	_osm_offset_east_m = suggested.x
	_osm_offset_north_m = suggested.y
	_osm_offset_user_set = true
	_persist_osm_offset()
	print("TerrainLoader: auto OSM↔imagery offset %+0.f m E, %+0.f m N (BRC year mismatch)" % [
		_osm_offset_east_m, _osm_offset_north_m])
	_toast(I18n.f("Aligned OSM to aerial scars ({osm_offset_east_m} m E, {osm_offset_north_m} m N). Nudge in Terrain options if needed.", {"osm_offset_east_m": "%+.0f" % _osm_offset_east_m, "osm_offset_north_m": "%+.0f" % _osm_offset_north_m}), ToastUI.Level.INFO)


## Player / UI: set absolute OSM registration offset (metres east / north).
func set_osm_imagery_offset(east_m: float, north_m: float, reattach: bool = true) -> void:
	_osm_offset_east_m = east_m
	_osm_offset_north_m = north_m
	_osm_offset_user_set = true
	_persist_osm_offset()
	_rebind_osm_registration(reattach)
	_notify_options_status(I18n.f("OSM offset {osm_offset_east_m} m E, {osm_offset_north_m} m N", {"osm_offset_east_m": "%+.0f" % _osm_offset_east_m, "osm_offset_north_m": "%+.0f" % _osm_offset_north_m}), "ok")


func nudge_osm_imagery_offset(east_delta_m: float, north_delta_m: float) -> void:
	set_osm_imagery_offset(
		_osm_offset_east_m + east_delta_m,
		_osm_offset_north_m + north_delta_m)


func auto_align_osm_to_imagery() -> void:
	if _osm_vectors_raw.is_empty():
		_notify_options_status("No OSM data yet — wait for map load", "warn")
		return
	_osm_offset_user_set = false
	_osm_offset_east_m = 0.0
	_osm_offset_north_m = 0.0
	var suggested := OsmRegistration.suggest_brc_offset_m(
		_lat, _lon, _osm_vectors_raw)
	if suggested.length() < 80.0:
		_notify_options_status("No BRC year mismatch detected at this site", "info")
		_rebind_osm_registration(true)
		return
	set_osm_imagery_offset(suggested.x, suggested.y)


func clear_osm_imagery_offset() -> void:
	set_osm_imagery_offset(0.0, 0.0)


## ---------------------------------------------------------------------------
## Sequential load pipeline (one fetch + apply phase at a time)
## ---------------------------------------------------------------------------

## How long a load waits for each of the two map-data requests. The public
## server is often busy for minutes; what arrives later is added then.
const OSM_WAIT_S := 75.0
## Map data that landed after its wait ran out (applied when the load ends).
var _late_osm_vectors := false
## True once the player stands on this map's ground (WorldSession.is_loading).
var actors_seated := false


func _phase_begin(key: String) -> void:
	_phase_key = key
	_phase_waiting = true
	_phase_ok = false


func _phase_resolve(key: String, ok: bool) -> void:
	if _phase_key != key or not _phase_waiting:
		return
	_phase_ok = ok
	_phase_waiting = false


func _phase_await(timeout_s: float = 0.0) -> bool:
	var deadline_ms := Time.get_ticks_msec() + int(timeout_s * 1000.0) if timeout_s > 0.0 else -1
	while _phase_waiting:
		if deadline_ms >= 0 and Time.get_ticks_msec() >= deadline_ms:
			push_warning("TerrainLoader: phase '%s' timed out after %.0fs" % [_phase_key, timeout_s])
			_phase_waiting = false
			_phase_ok = false
			return false
		await get_tree().process_frame
	return _phase_ok


func _settle_gpu(frames: int = SETTLE_FRAMES) -> void:
	var tree := get_tree()
	if tree == null:
		return
	var count := 1 if (_load_fast_path or GlobeLaunchTransition.is_active()) else frames
	for _i in maxi(count, 1):
		await tree.process_frame


func _run_load_sequence() -> void:
	_load_sequence_active = true
	_osm_water_settled = false
	auto_veg_ready = false
	_detail_img_retry_zoom = -1
	# Seed the near-field detail choice BEFORE anything builds a terrain material,
	# or the first build of the session takes the shader default instead of the
	# player's saved setting.
	TerrainBuilder.near_detail_enabled = bool(
		_terrain_config().get("near_field_detail", true))
	_veg_hidden = not bool(_terrain_config().get("show_vegetation", true))
	if _load_progress != null:
		_load_progress.configure_for_extents(_half_extent, _detail_half_extent)
	var es := get_node_or_null("/root/ElevationService")
	if es != null and es.has_method("reset_session"):
		es.reset_session()
	# The imagery queue outlives the scene too: the previous load's hyper /
	# site / detail jobs would otherwise download ahead of this load's base
	# drape, and their results be taken as this load's (TerrainExtents).
	var img_svc := get_node_or_null("/root/ImageryService")
	if img_svc != null and img_svc.has_method("reset_session"):
		img_svc.reset_session()
	_kickoff_parallel_cache_prewarm()
	_hyper_half_m = 0.0
	_site_half_m = 0.0
	_hyper_drape_half = 0.0
	_site_drape_half = 0.0
	_late_base_dem = false
	_late_detail_dem = false
	_base_elev_fail_reason = ""

	# Fresh launch: bypass DEM/imagery AND wipe OSM caches so BuildingService
	# cannot serve a stale vector file while Elevation/Imagery refetch.
	if _force_refetch or not TerrainCacheSettings.cache_enabled():
		var n := TerrainCacheSettings.invalidate_osm_vectors(_lat, _lon)
		n += TerrainCacheSettings.invalidate_osm_vegetation(_lat, _lon)
		if _force_refetch:
			n += TerrainCacheSettings.invalidate_dem(_lat, _lon)
			n += TerrainCacheSettings.invalidate_imagery(_lat, _lon)
		print("TerrainLoader: fresh load — cleared %d site cache file(s)%s" % [n,
			"" if WorldPaths.has_active_world() else "; skipping placed props"])

	# 1. Base DEM
	if es != null:
		_phase_begin("elev:base")
		if _force_refetch or not TerrainCacheSettings.cache_enabled():
			_update_load_ui("Elevation — downloading (cache bypassed) …")
		else:
			_update_load_ui("Elevation — checking cache / fetching …")
		if _load_progress != null:
			_load_progress.set_partial("base_dem", 0.02)
			_update_load_ui()
		var bypass := _force_refetch or not TerrainCacheSettings.cache_enabled()
		es.request_elevation(_lat, _lon, _half_extent,
			ElevationService.base_grid_n_for_extent(_half_extent), "base", bypass)
		if not await _phase_await(_elev_phase_timeout_s()):
			_apply_elevation_fallback("base", _base_elev_fail_reason
				if not _base_elev_fail_reason.is_empty() else "timed out waiting for elevation")
		await _settle_gpu()
	else:
		_apply_elevation_fallback("base")

	# 2. Detail DEM (before walkable terrain — composed heightfield is mandatory).
	await _fetch_detail_dem_phase(es)
	await _settle_gpu()

	# 3. Base imagery
	var img := get_node_or_null("/root/ImageryService")
	if img != null:
		_phase_begin("img:base")
		var bypass_img := _force_refetch or not TerrainCacheSettings.cache_enabled()
		img.request_imagery(_lat, _lon, _half_extent, _base_imagery_target_px(),
			"base", 17, bypass_img)
		if not await _phase_await(_imagery_phase_timeout_s()):
			_apply_imagery_fallback("base")
		await _settle_gpu()
	else:
		_apply_imagery_fallback("base")

	# 3b. When OSM vectors are already cached on disk, pull them BEFORE
	# _build_terrain() so road/landuse flattening is baked into the initial
	# heightfield + 164+ edit-tile meshes once, instead of rebuilding the entire
	# world heightfield, colliders and placed props a second time in step 6.
	_osm_prefetched_for_build = false
	var bs_early := get_node_or_null("/root/BuildingService")
	var bypass_osm := _force_refetch or not TerrainCacheSettings.cache_enabled()
	if bs_early != null and not bypass_osm:
		var cfg_early := _terrain_config()
		var osm_key := BuildingService._cache_key(_lat, _lon, _osm_half_extent, bool(cfg_early.flatten_landuse))
		var osm_path := "%s/%s.json" % [BuildingService.CACHE_DIR, osm_key]
		if FileAccess.file_exists(osm_path):
			_phase_begin("osm_map")
			bs_early.request_osm_vectors(_lat, _lon, _osm_half_extent, bool(cfg_early.flatten_landuse), false)
			_osm_prefetched_for_build = await _phase_await(15.0)

	# 4. Build terrain from composed base+detail heightfield.
	_update_load_ui("Merging elevation layers …")
	_build_terrain()
	await _settle_gpu()

	# 5–7 + camps: seat the player as soon as DEM/buildings land. Vegetation
	# still runs before map_load_complete (harness waits on that), but the
	# player can walk while MultiMeshes scatter (compact load overlay already
	# entered at walkable).
	await _run_post_terrain_sequence(false)

	# Final seating pass: props/buildings/camps on the composed heightfield
	# before first-person control (stored ground_y can be stale after mean-elev
	# or DEM changes; OSM/camps already use live footing on attach).
	_seat_world_content_for_play()

	if not _from_resume:
		_finalize_spawn_actors()
	else:
		_finalize_resume_actors()
	actors_seated = true

	TerrainCacheSettings.save_meta_extents(
		_lat, _lon, _half_extent, _detail_half_extent, _osm_half_extent,
		_osm_offset_east_m, _osm_offset_north_m)

	var soi := get_node_or_null("/root/SoiService")
	if soi != null:
		soi.load_for_site(_lat, _lon)
		soi.bind_terrain(self)
		# Phase 3a: veg detail rings are anchored on the SoI centre — re-ring
		# (debounced) when the player relocates the pin.
		var ring_cb := Callable(self, "_on_soi_changed_for_veg")
		if soi.has_signal("soi_changed") and not soi.is_connected("soi_changed", ring_cb):
			soi.connect("soi_changed", ring_cb)
	call_deferred("_try_seed_starshade_graph")
	call_deferred("_notify_graph_map_ready")

	# 8. Vegetation — large maps background the scatter (see phase helper).
	await _run_vegetation_load_phase()

	_load_sequence_active = false
	_settle_osm_water()
	_apply_late_dems()
	if _late_osm_vectors:
		_late_osm_vectors = false
		print("TerrainLoader: map data arrived after the load went on without it — adding it now")
		call_deferred("_apply_osm_vectors_after_fetch")
	_check_load_complete()
	_maybe_opentopo_hint()
	var mly := get_node_or_null("/root/MapillaryService")
	if mly != null and bool(mly.is_configured()):
		mly.request_photo_index(_lat, _lon, _osm_half_extent, "site")
	load_completed = true
	_ensure_leaf_fall()
	_resolve_graph_site_elevations()
	_register_food_stand_provider()
	aquatic()
	snow()
	map_load_complete.emit()
	city().on_map_loaded(_force_refetch)
	_on_shoreline_changed_for_veg.call_deferred()
	if _starter_kit_pending:
		_starter_kit_pending = false
		call_deferred("_run_starter_after_transition")
	if _tour_pending:
		_tour_pending = false
		call_deferred("_run_tour_after_transition")
	call_deferred("_run_arrival_after_transition")


## Start worker-thread decode/deserialization of cached layers concurrently so
## non-Globe launches (2D picker, harness, reload) also avoid serial disk/decode waits.
func _kickoff_parallel_cache_prewarm() -> void:
	if _force_refetch or not TerrainCacheSettings.cache_enabled():
		return
	var es := get_node_or_null("/root/ElevationService")
	if es != null and es.has_method("prewarm_elevation"):
		es.prewarm_elevation(_lat, _lon, _half_extent,
			ElevationService.base_grid_n_for_extent(_half_extent), "base")
		es.prewarm_elevation(_lat, _lon, _detail_half_extent,
			ElevationService.DETAIL_GRID_N, "detail")
	var img := get_node_or_null("/root/ImageryService")
	if img != null and img.has_method("prewarm_imagery"):
		img.prewarm_imagery(_lat, _lon, _half_extent, _base_imagery_target_px(), "base", 17)
		var dtier := _tier_for_tag("detail")
		img.prewarm_imagery(_lat, _lon, _detail_half_extent, _detail_target_px(dtier),
			"detail", DETAIL_MAX_ZOOM)
		var htier := _tier_for_tag("hyper")
		var chain := ImagerySources.chain_for(_lat, _lon, _imagery_sharp)
		img.prewarm_imagery(_lat, _lon, _hyper_half_extent(htier), _hyper_target_px(htier),
			"hyper", HYPER_MAX_ZOOM, chain, false)
		var stier := _tier_for_tag("site")
		var shalf := _site_half_extent(stier)
		if shalf > 0.0:
			var sz := ImagerySources.native_zoom(chain, _lat)
			img.prewarm_imagery(_lat, _lon, shalf, SITE_TARGET_PX, "site", sz, chain, true)
	var cfg := _terrain_config()
	var bs := get_node_or_null("/root/BuildingService")
	if bs != null and bs.has_method("prewarm_osm_vectors"):
		bs.prewarm_osm_vectors(_lat, _lon, _osm_half_extent, bool(cfg.flatten_landuse))
	if bool(cfg.show_auto_vegetation):
		var vs := get_node_or_null("/root/VegetationService")
		if vs != null and vs.has_method("prewarm_vegetation"):
			vs.prewarm_vegetation(_lat, _lon, _osm_half_extent)


func _run_starter_after_transition() -> void:
	while is_inside_tree() and GlobeLaunchTransition.is_active():
		await get_tree().process_frame
	if is_inside_tree():
		_seed_starter_site()


## F-041 P3: the world's rules (real or not), then the arrival the player asked
## for on the picker, or the offer on an empty world.
var _arrival_pending := false
var _arrival_season := "spring"
var _arrival_resume := false


func _run_arrival_after_transition() -> void:
	while is_inside_tree() and GlobeLaunchTransition.is_active():
		await get_tree().process_frame
	if not is_inside_tree() or get_tree() == null:
		return
	var main_a := get_tree().current_scene
	if main_a == null:
		return
	var pending := {"arrival": _arrival_pending, "season": _arrival_season, "resume": _arrival_resume}
	_arrival_pending = false
	FirstArrival.on_world_loaded(main_a, pending)


func _run_tour_after_transition() -> void:
	while is_inside_tree() and GlobeLaunchTransition.is_active():
		await get_tree().process_frame
	if not is_inside_tree() or get_tree() == null:
		return
	var main_t := get_tree().current_scene
	if main_t != null and main_t.has_method("start_feature_tour"):
		main_t.call_deferred("start_feature_tour")


## "Start here (guided)": the starter site on the graph (a habitat, its tanks,
## the PBI nodes — the same seed the challenges use, idempotent) and the first
## mission offered once the loading overlay and the first-run help are gone.
var _starter_kit_pending := false
var _tour_pending := false


func _seed_starter_site() -> void:
	var gv := ServiceLocator.graph()
	if gv == null or not gv.has_method("try_seed_puzzle_starter"):
		return
	var seeded := bool(gv.call("try_seed_puzzle_starter", 1))
	var main_s := get_tree().current_scene
	if main_s != null and main_s.has_method("offer_first_mission"):
		main_s.call("offer_first_mission", seeded)


## A DEM that arrived after its phase timed out (see _late_base_dem).
func _apply_late_dems() -> void:
	if not _built:
		return
	if _late_base_dem:
		_late_base_dem = false
		_late_detail_dem = false
		print("TerrainLoader: base DEM arrived after the load gave up — rebuilding the terrain")
		_apply_base_dem_refresh()
		_toast("Elevation arrived late — terrain updated.", ToastUI.Level.INFO)
	elif _late_detail_dem:
		_late_detail_dem = false
		print("TerrainLoader: hi-res DEM arrived after the load gave up — rebuilding the centre")
		_rebuild_heightfield_staggered(false)


## Resolve every placed graph item's `elevation_m` now that the terrain exists.
##
## Item elevations used to be recomputed ONLY on entry to Site / Elevation / the
## Hydro Lab, so a freshly loaded map ran with whatever the save carried — and an
## UNBOUND item (a culvert outlet sink has no prop) whose saved elevation was 0
## anchored its conduit at world Y ≈ 0 while the machine sat 80 m below. The
## culvert therefore shot several hundred feet into the sky at an angle until the
## player happened to open the graph, which is exactly what "it fixes itself after
## I press G" was describing.
##
## Deferred so the placed props are all in the tree first (prop-bound items
## resolve against their real connection ports), and it re-syncs the conduits
## afterwards so anything already built at the wrong height is re-routed.
func _resolve_graph_site_elevations() -> void:
	var sgv := _find_system_graph_view()
	if sgv == null or not sgv.has_method("_refresh_item_elevations"):
		return
	sgv.call_deferred("resolve_site_elevations_after_load")


func _fetch_detail_dem_phase(es: Node) -> void:
	# A keyless detail patch comes from Terrarium tiles first, so a spent
	# Open-Meteo quota no longer means "skip the hi-res centre" — only that its
	# own last-resort rung fails fast (ElevationService._begin_rung).
	var skip_detail := false
	if es != null and not skip_detail:
		var has_key: bool = es.has_method("has_opentopo_key") and es.has_opentopo_key()
		if not has_key:
			_update_load_ui("Loading hi-res centre elevation (first visit only — cached after) …")
		_phase_begin("elev:detail")
		var bypass := _force_refetch or not TerrainCacheSettings.cache_enabled()
		es.request_elevation(_lat, _lon, _detail_half_extent,
			ElevationService.DETAIL_GRID_N, "detail", bypass)
		if not await _phase_await(300.0):
			if not _recover_detail_dem_from_cache():
				_skip_detail_dem()
	elif skip_detail:
		push_warning("TerrainLoader: skipping detail DEM — Open-Meteo daily quota exhausted")
		_toast("Elevation quota reached — skipping hi-res detail terrain for now.", ToastUI.Level.WARN)
		if not _recover_detail_dem_from_cache():
			_skip_detail_dem()
	else:
		_skip_detail_dem()


## Post-terrain phases. When `include_vegetation` is false, OSM veg is deferred
## so the player can walk as soon as DEM + buildings land (large-map progressive).
func _run_post_terrain_sequence(include_vegetation: bool = true) -> void:
	# Detail DEM already fetched in _run_load_sequence before terrain build.
	var bypass := _force_refetch or not TerrainCacheSettings.cache_enabled()

	# 5. Hi-res centre imagery + detail-drape shader.
	var img := get_node_or_null("/root/ImageryService")
	if img != null:
		_phase_begin("img:detail")
		_request_detail_imagery()
		if not await _phase_await(180.0):
			push_warning("TerrainLoader: detail imagery phase timed out — applying if ready")
			if _detail_drape != null:
				_apply_detail()
		_resolve_detail_imagery()
		_request_hyper_imagery()
	else:
		_resolve_detail_imagery()
	await _settle_gpu()

	# 6–7. OSM vectors -> buildings, then water.
	var bs := get_node_or_null("/root/BuildingService")
	if _osm_prefetched_for_build:
		await _apply_osm_overlays(true)
	elif bs != null:
		_phase_begin("osm_map")
		var cfg := _terrain_config()
		bs.request_osm_vectors(_lat, _lon, _osm_half_extent, cfg.flatten_landuse, bypass)
		if await _phase_await(OSM_WAIT_S):
			await _apply_osm_overlays(false)
		else:
			_load_progress_mark_done("osm_map")
	else:
		_load_progress_mark_done("osm_map")
	await _settle_gpu()

	# 9. Camp generation (deterministic, optional) — before veg so spawn is early.
	_attach_camps()
	_attach_camp_areas()
	_attach_pois()
	await _settle_gpu()

	if include_vegetation:
		await _run_vegetation_load_phase()
		_apply_large_map_veg_runtime_lod()


func _run_vegetation_load_phase() -> void:
	if not _terrain_config().show_auto_vegetation:
		# Same explicit feedback as _request_auto_vegetation: a silently skipped
		# fetch on a forested site reads as "auto-veg is broken".
		_toast("Auto vegetation is OFF (Terrain options → Auto vegetation).", ToastUI.Level.INFO)
		_load_progress_mark_done("osm_veg")
		_mark_auto_veg_ready()
		return
	var vs := get_node_or_null("/root/VegetationService")
	if vs == null:
		_load_progress_mark_done("osm_veg")
		_mark_auto_veg_ready()
		return
	var bypass := _force_refetch or not TerrainCacheSettings.cache_enabled()
	# World half-extent (not OSM) — Mt. Vernon is 30 km world with a smaller OSM
	# window, but MultiMesh cost still kills FPS.
	var large := _is_large_world_map()
	_phase_begin("osm_veg")
	_update_load_ui("Vegetation — fetching …" if large else "Vegetation — scattering …")
	vs.request_vegetation(_lat, _lon, _osm_half_extent, bypass)
	if not await _phase_await(OSM_WAIT_S):
		_load_progress_mark_done("osm_veg")
		_mark_auto_veg_ready()
		return
	# Large maps: fetch unblocks load; scatter continues in background so the
	# player can walk sooner. Smaller maps keep the prior await-scatter behavior.
	if large:
		_load_progress_mark_done("osm_veg")
		_queue_auto_veg_generate(false)
		print("TerrainLoader: large-map progressive — veg scatter backgrounded (world half=%.0f m)" % _half_extent)
	else:
		await _auto_veg_scatter_async(false)
		_load_progress_mark_done("osm_veg")
		await _settle_gpu()
		_apply_large_map_veg_runtime_lod()
		_mark_auto_veg_ready()


func _mark_auto_veg_ready() -> void:
	if auto_veg_ready:
		return
	auto_veg_ready = true
	auto_vegetation_ready.emit()


func _is_large_world_map() -> bool:
	return _half_extent >= 8000.0 or _osm_half_extent >= 8000.0


## Tighten MultiMesh cull distances on large maps without a full re-scatter
## (helps already-built Mt. Vernon MultiMeshes immediately).
func _apply_large_map_veg_runtime_lod() -> void:
	if not _is_large_world_map() or _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	_apply_large_map_shadow_budget(terrain)
	var tree_end := 480.0
	var grass_end := 260.0
	var style_end := float(_veg_style.get("auto_visibility_end_m", 1200.0))
	if style_end < 1199.0:
		tree_end = minf(tree_end, style_end)
	var style_grass := float(_veg_style.get("grass_visibility_end_m", 520.0))
	if style_grass < 519.0:
		grass_end = minf(grass_end, style_grass)
	var n := 0
	for root_name in ["AutoVegetation", "Vegetation"]:
		var root := terrain.get_node_or_null(root_name)
		if root == null:
			continue
		for child in root.get_children():
			if not (child is MultiMeshInstance3D):
				continue
			var mi := child as MultiMeshInstance3D
			var nm := str(mi.name).to_lower()
			var want := grass_end if nm.contains("grass") or nm.contains("lawn") \
					or nm.contains("field") or nm.contains("wheat") else tree_end
			if mi.visibility_range_end > want + 1.0:
				mi.visibility_range_end = want
				n += 1
	if n > 0:
		print("TerrainLoader: large-map veg LOD — tightened %d MultiMesh cull ranges" % n)


## 30 km Ground plates in 4-split sun shadows were the Mt. Vernon 6M-prim bomb
## (mesh audit ~640k tris; render counter ×~10 via cascades). Cap cascade count
## for the session and ensure terrain plates do not cast.
func _apply_large_map_shadow_budget(terrain: Node3D) -> void:
	for plate_name in ["Ground", "DetailGround", "GeneratedTerrain/Ground"]:
		var plate := terrain.get_node_or_null(plate_name) as MeshInstance3D
		if plate == null and plate_name.contains("/"):
			plate = terrain.get_node_or_null(plate_name.get_file()) as MeshInstance3D
		if plate != null:
			plate.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var gen := terrain.get_node_or_null("GeneratedTerrain") as Node3D
	if gen != null:
		var g := gen.get_node_or_null("Ground") as MeshInstance3D
		if g != null:
			g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Soft session override — do not persist below the player's saved preset.
	if _main != null and int(_main.get("shadow_quality")) >= 2:
		_main.set("shadow_quality", 1)
		print("TerrainLoader: large-map shadow budget — quality→1, terrain cast off")


func _apply_elevation_fallback(tag: String, reason: String = "") -> void:
	if tag == "detail":
		_skip_detail_dem()
		return
	# Fresh / no-cache launches must not silently revive a deleted DEM.
	if not _force_refetch and TerrainCacheSettings.cache_enabled():
		var recovered := ElevationService.find_usable_cached_dem(
			_lat, _lon, "base", _half_extent)
		if recovered.is_empty():
			recovered = ElevationService.find_usable_cached_dem(
				_lat, _lon, "", _half_extent)
		if not recovered.is_empty():
			push_warning("TerrainLoader: live elevation failed — using recovered cached DEM")
			_elev_grid = recovered["grid"]
			_elev_cols = int(recovered["cols"])
			_elev_rows = int(recovered["rows"])
			_elev_done = true
			_load_progress_mark_done("base_dem")
			var msg := "Elevation fetch failed — using last cached terrain"
			if not reason.is_empty():
				msg += " (%s)" % _short_fetch_error(reason)
			_notify_options_status(msg, "warn")
			_toast(msg, ToastUI.Level.WARN)
			return
	push_warning("TerrainLoader: elevation fetch failed — using flat fallback (%s)" % reason)
	var es := get_node_or_null("/root/ElevationService")
	var has_key: bool = es != null and es.has_method("has_opentopo_key") and bool(es.has_opentopo_key())
	var detail := _short_fetch_error(reason) if not reason.is_empty() else "network or API error"
	if has_key:
		_notify_options_status(I18n.f("Elevation unavailable (flat terrain) — {detail}", {"detail": detail}), "warn")
	else:
		_notify_options_status(
			I18n.f("Elevation unavailable (flat terrain) — {detail}; add OpenTopography key or reduce world radius", {"detail": detail}),
			"warn")
	_toast("Elevation unavailable — using flat terrain.", ToastUI.Level.WARN)
	_elev_grid = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	_elev_cols = 2
	_elev_rows = 2
	_elev_done = true
	_load_progress_mark_done("base_dem")


func _apply_imagery_fallback(tag: String) -> void:
	if tag == "detail":
		_resolve_detail_imagery()
		return
	push_warning("TerrainLoader: imagery fetch failed — using neutral drape")
	_toast("Satellite imagery unavailable — using a neutral ground drape.", ToastUI.Level.WARN)
	_drape = null
	_img_done = true
	_load_progress_mark_done("base_img")


func _skip_detail_dem() -> void:
	_detail_elev_resolved = true
	_load_progress_mark_done("detail_dem")


## Load a usable hi-res centre DEM from disk when the live detail fetch can't run
## (quota/offline). Returns true and seats _detail_elev_* so the heightfield rebuild
## picks up local relief; false when no cached detail DEM exists for this site.
func _recover_detail_dem_from_cache() -> bool:
	if _force_refetch or not TerrainCacheSettings.cache_enabled():
		return false
	var recovered := ElevationService.find_usable_cached_dem(
		_lat, _lon, "detail", _detail_half_extent)
	if recovered.is_empty():
		return false
	var grid: PackedFloat32Array = recovered["grid"]
	var cols := int(recovered["cols"])
	var rows := int(recovered["rows"])
	_hand_detail_to_snow(grid, cols, rows)
	if cols > DETAIL_MESH_RES or rows > DETAIL_MESH_RES:
		grid = TerrainBuilder.resample(grid, cols, rows, DETAIL_MESH_RES)
		cols = DETAIL_MESH_RES
		rows = DETAIL_MESH_RES
	_detail_elev_grid = grid
	_detail_elev_cols = cols
	_detail_elev_rows = rows
	_detail_elev_done = true
	_detail_elev_resolved = true
	_load_progress_mark_done("detail_dem")
	push_warning("TerrainLoader: recovered hi-res centre DEM from cache (live fetch unavailable)")
	return true


## Attach buildings + water after OSM vectors arrive (sequential load phase 6–7).
func _apply_osm_overlays(already_in_heightfield: bool = false) -> void:
	if not _built:
		return
	var cfg := _terrain_config()
	if not already_in_heightfield and (cfg.flatten_roads or cfg.flatten_landuse):
		await _rebuild_heightfield_staggered(false)
	else:
		_attach_buildings(false)
		await _settle_gpu(2)
		_attach_water()
	_apply_solar_arrays()
	_load_progress_mark_done("osm_map")
	_start_road_graph_build()


## Build OSM rooftop/ground PV arrays in-world so the player can SEE them, and record
## each array's footprint + sizing for crosshair selection. Nothing is fed into the
## system graph or SolarUI automatically — the player targets an array (crosshair
## raycast → red highlight) and confirms to add it (see add_solar_array_to_graph).
## Idempotent: rebuilds the world node + records each call, preserving the set of
## arrays the player already added this session (_added_solar_tags).
func _apply_solar_arrays() -> void:
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	var existing := terrain.get_node_or_null("SolarArrays")
	if existing != null:
		existing.queue_free()
	_clear_solar_highlight()
	_solar_focus_idx = -1
	_solar_arrays.clear()
	var arrays: Array = _osm_vectors.get("solar", []) as Array
	if arrays.is_empty():
		return
	var azimuth := SolarArrayBuilder.default_azimuth_deg(_lat)
	var panel_spec := SolarArrayBuilder.default_panel_spec()
	_load_solar_overrides()
	_solar_house_roofs = _placed_house_roofs()
	_solar_houses_sig = _solar_house_signature()
	_solar_index_buildings()
	var container := Node3D.new()
	container.name = "SolarArrays"
	terrain.add_child(container)
	var anchor_new := false
	var total := 0
	var idx := 0
	for rec in arrays:
		if not (rec is Dictionary):
			continue
		var tags: Dictionary = (rec as Dictionary).get("tags", {})
		var poly: PackedVector2Array = (rec as Dictionary).get("points", PackedVector2Array())
		if poly.size() < 3:
			continue
		var mount_style := SolarArrayBuilder.infer_mount_style(tags)
		var mount_defs := SolarArrayBuilder.mount_defaults(mount_style, _lat)
		var tilt := float(mount_defs["tilt_deg"])
		var row_spec := panel_spec.duplicate(true)
		row_spec["row_gap_m"] = float(panel_spec["row_gap_m"]) * float(mount_defs.get("row_gap_scale", 1.0))
		var tag := _solar_array_tag(poly)
		var ov: Dictionary = _solar_overrides.get(tag, {})
		# an array that lies on a placed house goes where the house goes: its mapped
		# outline and its groups are carried by the house's move since it was anchored
		var carry := _solar_carry_for(ov)
		if not carry.is_empty():
			poly = _solar_carried(poly, carry)
		var want := int(ov.get("count", 0))
		var watts_each := float(ov.get("watts", panel_spec["panel_watts"]))
		# an array over a roof lies ON it: rows across the slope, each panel at
		# the roof's own height and tilt
		# (only the roofs near this array are asked: a city has tens of thousands)
		var on_roof: Dictionary = {}
		if _solar_roofs_near(poly):
			# groups the player set apart (a few modules on another roof plane, a row with
			# a gap in it) are laid first, each inside its own outline; the rest goes in the
			# mapped outline
			var grouped: Array = []
			var left := want
			for part: Variant in ov.get("parts", []):
				var pp := _solar_part_poly(part)
				if not carry.is_empty():
					pp = _solar_carried(pp, carry)
				var pc := int((part as Dictionary).get("count", 0)) if part is Dictionary else 0
				if pp.size() < 3 or pc <= 0:
					continue
				var pr := SolarArrayBuilder.plan_on_surface(pp, _solar_roof_at, panel_spec, pc)
				if pr.is_empty():
					continue
				if on_roof.is_empty():
					on_roof = pr.duplicate()
				grouped.append_array(pr["xforms"])
				left -= (pr["xforms"] as Array).size()
			if grouped.is_empty():
				on_roof = SolarArrayBuilder.plan_on_surface(poly, _solar_roof_at, panel_spec, want)
			else:
				if left > 0:
					var rest := SolarArrayBuilder.plan_on_surface(poly, _solar_roof_at, panel_spec, left)
					if not rest.is_empty():
						grouped.append_array(rest["xforms"])
				on_roof["xforms"] = grouped
		var panels: Array = []
		var base_y := 0.0
		var node: Node3D
		if not on_roof.is_empty():
			panels = on_roof["xforms"]
			tilt = float(on_roof["tilt_deg"])
			base_y = ((panels[0] as Transform3D).origin).y
			node = SolarArrayBuilder.build_surface_node("Array_%d" % idx, panels, panel_spec)
			mount_style = SolarArrayBuilder.MOUNT_ROOF
		else:
			panels = SolarArrayBuilder.plan_panels(poly, tilt, row_spec)
			if panels.is_empty():
				continue
			if want > 0 and panels.size() > want:
				panels.resize(want)
			base_y = _solar_array_base_y(poly, tags)
			node = SolarArrayBuilder.build_array_node(
				"Array_%d" % idx, panels, base_y, tilt, row_spec, mount_style)
		container.add_child(node)
		if not on_roof.is_empty() and not ov.has("anchor"):
			anchor_new = _solar_anchor_now(tag, poly) or anchor_new
		_solar_arrays.append({
			"name": "Array_%d" % idx,
			"poly": poly,
			"panel_count": want if want > 0 else panels.size(),
			"drawn_count": panels.size(),
			"count_set": want > 0,
			"on_roof": not on_roof.is_empty(),
			"roof_azimuth": float(on_roof.get("azimuth_deg", azimuth)),
			"watts": watts_each,
			"panel_w_m": float(panel_spec["panel_w_m"]),
			"panel_h_m": float(panel_spec["panel_h_m"]),
			"gap_x_m": float(panel_spec["gap_x_m"]),
			"row_gap_m": float(row_spec["row_gap_m"]),
			"voc": float(panel_spec["voc"]),
			"base_y": base_y,
			"tilt": tilt,
			"azimuth": float(on_roof.get("azimuth_deg", azimuth)),
			"mount_style": mount_style,
			"tag": tag,
			"added": _added_solar_tags.has(tag),
		})
		total += want if want > 0 else panels.size()
		idx += 1
	if anchor_new:
		_save_solar_overrides()
	if _solar_arrays.is_empty():
		container.queue_free()
		return
	var kw := float(total) * float(panel_spec["panel_watts"]) / 1000.0
	print("TerrainLoader: built %d OSM solar array(s), %d panel(s) (%.2f kW) — aim the crosshair at one and press Interact to add it to the system graph" % [
		_solar_arrays.size(), total, kw])
	_notify_options_status(I18n.f("Found {solar_arrays} — look at one and press Interact to add it", {"solar_arrays": UiText.count(_solar_arrays.size(), "OSM solar array")}), "info")
	# Re-apply the accumulated total for any arrays the player added before a rebuild.
	_refresh_added_solar_total()


# --- roof solar: the roof under an array, and the player's own numbers -----------

var _solar_house_roofs: Array = []       ## [{inv, xf, model, reach}] placed houses with a roof model
var _solar_houses_sig := 0
var _solar_overrides: Dictionary = {}    ## tag -> {count, watts}: what the player says is there
var _solar_overrides_path := ""
var _solar_recheck_t := 0.0


func solar_arrays_path() -> String:
	return WorldPaths.site_file("solar_arrays", _lat, _lon)


func _load_solar_overrides() -> void:
	var path := solar_arrays_path()
	if path == _solar_overrides_path:
		return
	_solar_overrides_path = path
	_solar_overrides = {}
	if not FileAccess.file_exists(path):
		return
	var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if v is Dictionary and (v as Dictionary).get("arrays") is Dictionary:
		for k: Variant in ((v as Dictionary)["arrays"] as Dictionary):
			var e: Variant = (v["arrays"] as Dictionary)[k]
			if e is Dictionary:
				_solar_overrides[str(k)] = {"count": maxi(int((e as Dictionary).get("count", 0)), 0),
					"watts": clampf(float((e as Dictionary).get("watts", SolarArrayBuilder.PANEL_WATTS)), 10.0, 1000.0)}
				if (e as Dictionary).get("parts") is Array and not ((e as Dictionary)["parts"] as Array).is_empty():
					_solar_overrides[str(k)]["parts"] = ((e as Dictionary)["parts"] as Array).duplicate(true)
				if (e as Dictionary).get("anchor") is Dictionary:
					_solar_overrides[str(k)]["anchor"] = ((e as Dictionary)["anchor"] as Dictionary).duplicate()


func _save_solar_overrides() -> void:
	var f := FileAccess.open(solar_arrays_path(), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"v": 1, "arrays": _solar_overrides}, "\t"))
		f.close()


## How an anchored array has moved: {} = not at all (no anchor, the house is gone or
## packed, or it stands where it stood). Else {ax, az, ayaw, x, z, yaw}: the house's
## place when the array was anchored to it, and now.
func _solar_carry_for(ov: Dictionary) -> Dictionary:
	var a: Variant = ov.get("anchor")
	if not a is Dictionary:
		return {}
	for h: Dictionary in _solar_house_roofs:
		if str(h.get("id", "")) != str((a as Dictionary).get("prop", "")):
			continue
		var out := {"ax": float(a.get("x", 0.0)), "az": float(a.get("z", 0.0)), "ayaw": float(a.get("yaw", 0.0)),
			"x": float(h["x"]), "z": float(h["z"]), "yaw": float(h["yaw"])}
		if absf(out["ax"] - out["x"]) < 0.005 and absf(out["az"] - out["z"]) < 0.005 \
				and absf(wrapf(out["ayaw"] - out["yaw"], -180.0, 180.0)) < 0.01:
			return {}
		return out
	return {}


static func _solar_carried(poly: PackedVector2Array, c: Dictionary) -> PackedVector2Array:
	var out := PackedVector2Array()
	var a0 := Vector2(float(c["ax"]), float(c["az"]))
	var o1 := Vector2(float(c["x"]), float(c["z"]))
	for q in poly:
		var l := Vector3(q.x - a0.x, 0.0, q.y - a0.y).rotated(Vector3.UP, -deg_to_rad(float(c["ayaw"])))
		out.append(StructureEarthworks.to_world(Vector2(l.x, l.z), o1, float(c["yaw"])))
	return out


## Ties an array that lies on a placed house's roof to that house as it stands now
## (once): from then on it is carried with the house. True when an anchor was set.
func _solar_anchor_now(tag: String, poly: PackedVector2Array) -> bool:
	if poly.is_empty():
		return false
	var c := Vector2.ZERO
	for q in poly:
		c += q
	c /= float(poly.size())
	for h: Dictionary in _solar_house_roofs:
		var lp3: Vector3 = (h["inv"] as Transform3D) * Vector3(c.x, (h["xf"] as Transform3D).origin.y, c.y)
		if not RoofPieces.is_covered(h["model"], Vector2(lp3.x, lp3.z)):
			continue
		var e: Dictionary = _solar_overrides.get(tag, {"count": 0, "watts": SolarArrayBuilder.PANEL_WATTS})
		e["anchor"] = {"prop": str(h["id"]), "x": float(h["x"]), "z": float(h["z"]), "yaw": float(h["yaw"])}
		_solar_overrides[tag] = e
		return true
	return false


## What the player says an array really is: how many panels, how many watts
## each (count 0 = as many as fit). Saved with the world; the array is drawn
## again, and an array already on the graph is put there again with the numbers.
##
## `parts` (null = keep what is saved, [] = none): groups of the same array that
## stand apart, each `{poly: [[x, z], ...] in world metres, count}`. They are
## laid first, each inside its own outline on the roof under it; what is left of
## `count` goes in the mapped outline.
func set_solar_array_override(idx: int, count: int, watts: float, parts: Variant = null) -> bool:
	if idx < 0 or idx >= _solar_arrays.size():
		return false
	var tag := str(_solar_arrays[idx].get("tag", ""))
	var was_added := bool(_solar_arrays[idx].get("added", false))
	_load_solar_overrides()
	var prev: Dictionary = _solar_overrides.get(tag, {})
	var keep: Variant = prev.get("parts") if parts == null else parts
	_solar_overrides[tag] = {"count": clampi(count, 0, 5000), "watts": clampf(watts, 10.0, 1000.0)}
	if keep is Array and not (keep as Array).is_empty():
		_solar_overrides[tag]["parts"] = (keep as Array).duplicate(true)
	if prev.get("anchor") is Dictionary:
		_solar_overrides[tag]["anchor"] = (prev["anchor"] as Dictionary).duplicate()
	_save_solar_overrides()
	_apply_solar_arrays()
	if was_added:
		for i in _solar_arrays.size():
			if str(_solar_arrays[i].get("tag", "")) == tag:
				_solar_arrays[i]["added"] = false
				add_solar_array_to_graph(i, {"show_picker": false})
	return true


static func _solar_part_poly(part: Variant) -> PackedVector2Array:
	var out := PackedVector2Array()
	if part is Dictionary and (part as Dictionary).get("poly") is Array:
		for q: Variant in (part as Dictionary)["poly"]:
			if q is Array and (q as Array).size() >= 2:
				out.append(Vector2(float(q[0]), float(q[1])))
	return out


func get_solar_array_override(idx: int) -> Dictionary:
	if idx < 0 or idx >= _solar_arrays.size():
		return {}
	return (_solar_overrides.get(str(_solar_arrays[idx].get("tag", "")), {}) as Dictionary).duplicate()


## Placed houses with a pitched roof, as roof models in their own frames.
func _placed_house_roofs() -> Array:
	var out: Array = []
	if _main == null:
		return out
	for rec: Variant in placed_prop_records():
		if not rec is Dictionary or str((rec as Dictionary).get("model_id", "")) != "parametric_building":
			continue
		if bool((rec as Dictionary).get("packed", false)):
			continue
		var bs: Variant = (rec as Dictionary).get("building_spec")
		if not bs is Dictionary or not (bs as Dictionary).get("plan") is Dictionary:
			continue
		var doc: Dictionary = (bs as Dictionary)["plan"]
		var model := HouseVault.model_of(doc, HouseVault.pieces_for(bs))
		if model.is_empty():
			continue
		var xf := HouseSpaces.house_frame(_main, rec)
		var reach := 4.0
		for q in HouseDoc.footprint(doc):
			reach = maxf(reach, q.length() + 2.0)
		out.append({"xf": xf, "inv": xf.affine_inverse(), "model": model, "reach": reach,
			"id": str((rec as Dictionary).get("id", "")), "x": float((rec as Dictionary).get("x", 0.0)),
			"z": float((rec as Dictionary).get("z", 0.0)), "yaw": float((rec as Dictionary).get("yaw", 0.0))})
	return out


## The mapped solar arrays that lie on a placed house's roof, as indices for
## get_solar_array_info / add_solar_array_to_graph / open_solar_array_window.
func solar_arrays_on_house(prop_id: String) -> Array:
	var out: Array = []
	for h: Dictionary in _solar_house_roofs:
		if str(h.get("id", "")) != prop_id:
			continue
		var inv: Transform3D = h["inv"]
		for i in _solar_arrays.size():
			var poly: PackedVector2Array = (_solar_arrays[i] as Dictionary).get("poly", PackedVector2Array())
			if poly.is_empty():
				continue
			var c := Vector2.ZERO
			for q in poly:
				c += q
			c /= float(poly.size())
			var lp3 := inv * Vector3(c.x, (h["xf"] as Transform3D).origin.y, c.y)
			if RoofPieces.is_covered(h["model"], Vector2(lp3.x, lp3.z)):
				out.append(i)
	return out


func _solar_house_signature() -> int:
	var parts: Array = []
	for rec: Variant in placed_prop_records():
		if rec is Dictionary and str((rec as Dictionary).get("model_id", "")) == "parametric_building":
			var r: Dictionary = rec
			parts.append([r.get("id", ""), r.get("x", 0.0), r.get("z", 0.0), r.get("yaw", 0.0), r.get("y_offset", 0.0),
				r.get("packed", false), hash(r.get("building_spec", {}))])
	return hash(parts)


## Arrays on a house's roof follow the house: drawn again when a placed house
## was changed, moved or removed. Called a few times a second by the tick.
func _recheck_roof_solar(delta: float) -> void:
	var arrays: Variant = _osm_vectors.get("solar", [])
	if not arrays is Array or (arrays as Array).is_empty():
		return
	_solar_recheck_t += delta
	if _solar_recheck_t < 1.5:
		return
	_solar_recheck_t = 0.0
	if _solar_house_signature() != _solar_houses_sig:
		_apply_solar_arrays()


## The roof over world (x, z) for a solar array: a placed house's first, else
## the map's own building there. {ok, y, normal}.
func _solar_roof_at(p: Vector2) -> Dictionary:
	for h: Dictionary in _solar_house_roofs:
		var xf: Transform3D = h["xf"]
		if Vector2(p.x - xf.origin.x, p.y - xf.origin.z).length() > float(h["reach"]):
			continue
		var lp3: Vector3 = (h["inv"] as Transform3D) * Vector3(p.x, xf.origin.y, p.y)
		var lp := Vector2(lp3.x, lp3.z)
		var m: Dictionary = h["model"]
		if not RoofPieces.is_covered(m, lp):
			continue
		var y := RoofPieces.height_at(m, lp)
		var e := 0.12
		var gx := (RoofPieces.height_at(m, lp + Vector2(e, 0)) - RoofPieces.height_at(m, lp - Vector2(e, 0))) / (2.0 * e)
		var gz := (RoofPieces.height_at(m, lp + Vector2(0, e)) - RoofPieces.height_at(m, lp - Vector2(0, e))) / (2.0 * e)
		# across a ridge or a step the two-sided slope means nothing: take one side
		if absf(gx) > 3.0 or absf(gz) > 3.0:
			gx = clampf(gx, -3.0, 3.0)
			gz = clampf(gz, -3.0, 3.0)
		var n := (xf.basis * Vector3(-gx, 1.0, -gz)).normalized()
		return {"ok": true, "y": (xf * Vector3(lp.x, y, lp.y)).y, "normal": n}
	for c: Dictionary in _solar_cands:
		if not (c["rect"] as Rect2).has_point(p):
			continue
		if not c.has("poly"):
			_solar_resolve_cand(c)
		var cp: PackedVector2Array = c["poly"]
		if cp.size() < 3 or not Geometry2D.is_point_in_polygon(p, cp):
			continue
		var rp := BuildingBuilder.roof_plane_at(cp, c["roof"], float(c["h"]), float(c["base"]), p)
		if not rp.is_empty():
			return {"ok": true, "y": float(rp["y"]), "normal": rp["normal"]}
	return {"ok": false}


const SOLAR_CELL_M := 96.0
var _solar_bgrid: Dictionary = {}        ## Vector2i cell -> [candidate]: map buildings by where they stand
var _solar_cands: Array = []             ## the candidates near the array being laid out


## Every map building's bounds, in a grid, once per build of the arrays. A
## building a placed house stands in for is left out (its roof is the house's).
func _solar_index_buildings() -> void:
	_solar_bgrid = {}
	_solar_cands = []
	var replaced := {}
	for rec: Variant in placed_prop_records():
		if rec is Dictionary and str((rec as Dictionary).get("type", "")) == "osm":
			replaced[int((rec as Dictionary).get("building_idx", -1))] = true
	for i in _buildings_data.size():
		var d: Variant = _buildings_data[i]
		if not (d is Dictionary):
			continue
		var pts: Variant = (d as Dictionary).get("points", PackedVector2Array())
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
			continue
		if replaced.has(int((d as Dictionary).get("idx", i))):
			continue
		var r := Rect2((pts as PackedVector2Array)[0], Vector2.ZERO)
		for q in (pts as PackedVector2Array):
			r = r.expand(q)
		var cand := {"rect": r.grow(0.8), "rec": d}
		var c0 := Vector2i((r.position / SOLAR_CELL_M).floor())
		var c1 := Vector2i((r.end / SOLAR_CELL_M).floor())
		if (c1.x - c0.x) * (c1.y - c0.y) > 400:
			continue
		for cx in range(c0.x, c1.x + 1):
			for cz in range(c0.y, c1.y + 1):
				var key := Vector2i(cx, cz)
				if not _solar_bgrid.has(key):
					_solar_bgrid[key] = []
				(_solar_bgrid[key] as Array).append(cand)


## Sets the roofs _solar_roof_at will ask for this outline. False = there is
## no roof near it (a ground array): nothing needs asking.
func _solar_roofs_near(poly: PackedVector2Array) -> bool:
	var r := Rect2(poly[0], Vector2.ZERO)
	for q in poly:
		r = r.expand(q)
	r = r.grow(2.0)
	_solar_cands = []
	var seen := {}
	var c0 := Vector2i((r.position / SOLAR_CELL_M).floor())
	var c1 := Vector2i((r.end / SOLAR_CELL_M).floor())
	for cx in range(c0.x, c1.x + 1):
		for cz in range(c0.y, c1.y + 1):
			for c: Dictionary in _solar_bgrid.get(Vector2i(cx, cz), []):
				if (c["rect"] as Rect2).intersects(r) and not seen.has(hash(c["rect"])):
					seen[hash(c["rect"])] = true
					_solar_cands.append(c)
	if not _solar_cands.is_empty():
		return true
	var mid := r.get_center()
	for h: Dictionary in _solar_house_roofs:
		var xf: Transform3D = h["xf"]
		if Vector2(mid.x - xf.origin.x, mid.y - xf.origin.z).length() <= float(h["reach"]) + r.size.length() * 0.5:
			return true
	return false


func _solar_resolve_cand(c: Dictionary) -> void:
	var d: Dictionary = c["rec"]
	var params := BuildingBuilder.resolve_building_params(d, get_building_style_for(d))
	var poly: PackedVector2Array = params["poly"]
	c["poly"] = poly
	if poly.size() < 3:
		return
	var base_y := -INF
	for q in poly:
		base_y = maxf(base_y, _ground_height_at(q.x, q.y))
	c["roof"] = params["roof"]
	c["h"] = float(params["height_m"])
	c["base"] = base_y + float(params.get("base_offset_m", 0.0))


## True when a placed house stands in for this map building (the map's own is hidden).
func _osm_building_replaced(bidx: int) -> bool:
	if bidx < 0:
		return false
	for rec: Variant in placed_prop_records():
		if rec is Dictionary and int((rec as Dictionary).get("building_idx", -1)) == bidx \
				and str((rec as Dictionary).get("type", "")) == "osm":
			return true
	return false


## Stable per-site key for an array from its footprint centroid (local metres, rounded).
## Lets the added-set survive terrain rebuilds without duplicating panels in the graph.
func _solar_array_tag(poly: PackedVector2Array) -> String:
	var c := SolarArrayBuilder.centroid(poly)
	return "osm_solar_%d_%d" % [roundi(c.x), roundi(c.y)]


## Roof-top Y for a PV footprint: ground at its centroid plus the host building
## height when the array is roof-mounted; ground level otherwise.
func _solar_array_base_y(poly: PackedVector2Array, tags: Dictionary) -> float:
	var c := SolarArrayBuilder.centroid(poly)
	var gy := _ground_height_at(c.x, c.y)
	var on_roof := str(tags.get("location", "")) == "roof"
	if not on_roof:
		return gy
	var host_h := 0.0
	for b in _buildings_data:
		if not (b is Dictionary):
			continue
		var bp: PackedVector2Array = (b as Dictionary).get("points", PackedVector2Array())
		if bp.size() >= 3 and Geometry2D.is_point_in_polygon(c, bp):
			host_h = maxf(host_h, float((b as Dictionary).get("height_m", BuildingBuilder.DEFAULT_HEIGHT_M)))
	if host_h <= 0.0:
		host_h = 5.5  # plausible single-storey house roof when no building height is known
	return gy + host_h


func _feed_solar_ui(panel_count: int, watts: float, tilt_deg: float, azimuth_deg: float) -> void:
	if _main == null:
		return
	var solar_ui := _main.get_node_or_null("UILayer/SolarUI")
	if solar_ui == null:
		solar_ui = get_tree().root.find_child("SolarUI", true, false)
	if solar_ui != null and solar_ui.has_method("apply_imported_solar"):
		solar_ui.call("apply_imported_solar", panel_count, watts, tilt_deg, azimuth_deg, -1.0)


func _feed_solar_graph(panel_count: int, watts: float, label: String = "OSM Solar",
		array_tag: String = "", opts: Dictionary = {}) -> void:
	if _main == null:
		return
	var sgv := ServiceLocator.graph()
	if sgv == null:
		sgv = get_tree().root.find_child("SystemGraphView", true, false)
	if sgv != null and sgv.has_method("add_imported_solar_panels"):
		sgv.call("add_imported_solar_panels", panel_count, watts, label, array_tag, opts)


## ---------------------------------------------------------------------------
## OSM solar array crosshair selection (player targets an array → adds to graph)
## ---------------------------------------------------------------------------


## Which built array footprint contains the world XZ point (topmost / smallest wins
## when nested). Returns {valid, array_idx}.
func get_solar_array_tag(idx: int) -> String:
	if idx < 0 or idx >= _solar_arrays.size():
		return ""
	return str(_solar_arrays[idx].get("tag", ""))


func find_solar_array_index_by_tag(tag: String) -> int:
	if tag.is_empty():
		return -1
	for i in _solar_arrays.size():
		if str(_solar_arrays[i].get("tag", "")) == tag:
			return i
	return -1


## Graph-driven highlight — works even after the array is added to the graph.
func highlight_solar_by_tag(tag: String) -> bool:
	var idx := find_solar_array_index_by_tag(tag)
	if idx < 0:
		return false
	_solar_graph_highlight_idx = idx
	_draw_solar_highlight(idx, Color(0.1, 0.85, 1.0, 0.45))
	return true


func clear_graph_solar_highlight() -> void:
	_solar_graph_highlight_idx = -1
	if _solar_focus_idx >= 0:
		_draw_solar_highlight(_solar_focus_idx)
	else:
		_clear_solar_highlight()


## Import OSM roof footprint as a rain catchment on the system graph.
func add_building_catchment_to_graph(idx: int) -> bool:
	var info := BuildingPicker.footprint_info(_buildings_data, idx)
	if not bool(info.get("valid", false)):
		return false
	var tag := get_building_tag(idx)
	if tag.is_empty():
		return false
	var poly: PackedVector2Array = info.get("points", PackedVector2Array())
	var centroid: Vector2 = info.get("centroid", Vector2.ZERO)
	var area := float(info.get("area_m2", BuildingBuilder.footprint_area_m2(poly)))
	var graph := _find_system_graph_view()
	if graph == null or not graph.has_method("add_imported_catchment"):
		_notify_options_status("System graph unavailable for catchment import", "warn")
		return false
	var ok: bool = bool(graph.call("add_imported_catchment", {
		"osm_tag": tag,
		"label": "Roof Catchment",
		"area_m2": maxf(area, 1.0),
		"runoff_coeff": 0.85,
		"centroid": centroid,
		"width_m": float(info.get("width_m", 5.0)),
		"depth_m": float(info.get("depth_m", 5.0)),
		"points": poly,
	}))
	if ok:
		_notify_options_status(
				I18n.f("Added roof catchment: {area} m² → system graph", {"area": "%.0f" % area}), "ok")
		print("TerrainLoader: added OSM building catchment '%s' (%.0f m²) to the system graph" % [tag, area])
	return ok


## Stable identity for a still-water body (metre-rounded centroid).
func _water_body_tag(poly: PackedVector2Array) -> String:
	var c := SolarArrayBuilder.centroid(poly)
	return "osm_water_%d_%d" % [roundi(c.x), roundi(c.y)]


## Genuinely stable per-pond identity, assigned ONCE at creation and preserved
## across re-carves/resizes/reshapes forever — unlike `tag` (osm_water_tag),
## which is DERIVED from the polygon (centroid + vertex count + bbox, see
## EarthworksBuilder.basin_tag_from_poly) and therefore changes whenever the
## player edits an existing pond's shape, silently orphaning the old record +
## its graph tank (the very fragility `heal_pond_tags_from_map` patches around).
static func _new_pond_id() -> String:
	return "pond_%d_%d" % [Time.get_ticks_usec(), randi() % 1000000]


## Existing USER pond whose centroid lies within `radius_m` of `poly`'s centroid
## — "the same basin the player just re-carved", even though re-deriving the tag
## from the edited polygon would produce a different string. −1 if none.
func _find_user_pond_index_near_poly(poly: PackedVector2Array, radius_m: float) -> int:
	var c := SolarArrayBuilder.centroid(poly)
	var best_i := -1
	var best_d := radius_m
	for i in _user_water_data.size():
		var item: Variant = _user_water_data[i]
		if not (item is Dictionary):
			continue
		var pts: PackedVector2Array = (item as Dictionary).get("points", PackedVector2Array())
		if pts.size() < 3:
			continue
		var d := SolarArrayBuilder.centroid(pts).distance_to(c)
		if d <= best_d:
			best_d = d
			best_i = i
	return best_i


## Mean pond depth heuristic (m) from surface area — shallow farm ponds → deeper basins.
static func _pond_mean_depth_m(area_m2: float) -> float:
	return clampf(0.8 + sqrt(maxf(area_m2, 1.0)) / 40.0, 0.8, 3.5)


## ---------------------------------------------------------------------------
## Pond query + graph wiring (selection modal is the single control surface)
## ---------------------------------------------------------------------------

## True if a pond with this tag (or, preferably, this stable pond_id — robust to
## tag drift from a re-carve) is currently represented on the system graph.
func _pond_tag_on_graph(tag: String, pond_id: String = "") -> bool:
	if tag.is_empty() and pond_id.is_empty():
		return false
	var graph := _find_system_graph_view()
	if graph != null and graph.has_method("has_pond_with_tag"):
		return bool(graph.call("has_pond_with_tag", tag, pond_id))
	return _added_pond_tags.has(tag)


## Build the add_imported_pond payload for a water record, honoring Auto bathymetry
## or Manual capacity / fill modes.
func _pond_payload_for(rec: Dictionary) -> Dictionary:
	_recompute_pond_volume_rec(rec, false)
	var poly: PackedVector2Array = rec.get("points", PackedVector2Array())
	var area := BuildingBuilder.footprint_area_m2(poly)
	var c := SolarArrayBuilder.centroid(poly)
	var capacity_l := maxf(float(rec.get("capacity_l", 100.0)), 1.0)
	var depth := _pond_mean_depth_m(area)
	if area > 0.01:
		depth = maxf(capacity_l / (area * 1000.0), 0.1)
	var rim := float(rec.get("spill_m", sample_pond_basin_elevations(poly).get("rim_m", pond_rim_height(poly))))
	var floor_y := float(rec.get("floor_m", sample_pond_basin_elevations(poly).get("floor_m", rim - depth)))
	var level := TerrainBuilder.variant_to_float(rec.get("level_m", NAN), NAN)
	if is_nan(level):
		level = rim - clampf((rim - floor_y) * 0.15, 0.05, 0.5)
	var stock_l := float(rec.get("stock_l", 0.0))
	var fill_frac := PondBathymetry.fill_frac(stock_l, capacity_l)
	if str(rec.get("fill_mode", "auto")) == "manual" and rec.has("level"):
		fill_frac = clampf(float(rec["level"]), 0.0, 1.0)
	var min_v := poly[0]
	var max_v := poly[0]
	for p in poly:
		min_v.x = minf(min_v.x, p.x)
		min_v.y = minf(min_v.y, p.y)
		max_v.x = maxf(max_v.x, p.x)
		max_v.y = maxf(max_v.y, p.y)
	return {
		"osm_water_tag": str(rec.get("tag", _water_body_tag(poly))),
		"pond_id": str(rec.get("pond_id", "")),
		"label": str(rec.get("label", "Pond")),
		"area_m2": area,
		"mean_depth_m": depth,
		"capacity_l": capacity_l,
		"stock_l": stock_l,
		"capacity_mode": str(rec.get("capacity_mode", "auto")),
		"fill_mode": str(rec.get("fill_mode", "auto")),
		"runoff_coeff": 1.0,
		"centroid": c,
		"width_m": maxf(max_v.x - min_v.x, 1.0),
		"depth_m": maxf(max_v.y - min_v.y, 1.0),
		"points": poly,
		"rim_m": rim,
		"floor_m": floor_y,
		"level_m": level,
		"level": fill_frac,
	}


## Re-push a pond's graph node from its current record (used after a value edit
## while the pond is already on the graph). add_imported_pond is idempotent per tag.
func _sync_pond_graph_node(tag: String) -> void:
	var rec := _water_rec_for_tag(tag)
	if rec.is_empty():
		return
	_sync_pond_graph_from_rec(rec)


## Prefer a light mesh→twin sync when the pond is already on the graph; fall back
## to full re-import when needed.
func _sync_pond_graph_from_rec(rec: Dictionary) -> void:
	var tag := str(rec.get("tag", ""))
	if tag.is_empty():
		return
	var payload := _pond_payload_for(rec)
	var pond_id := str(payload.get("pond_id", ""))
	var graph := _find_system_graph_view()
	if graph == null:
		return
	if graph.has_method("sync_pond_level_from_mesh") and _pond_tag_on_graph(tag, pond_id):
		graph.call("sync_pond_level_from_mesh", tag,
				float(payload.get("level_m", 0.0)),
				float(payload.get("rim_m", 0.0)),
				float(payload.get("floor_m", 0.0)),
				float(payload.get("capacity_l", 0.0)),
				{
					"stock_l": float(payload.get("stock_l", 0.0)),
					"capacity_mode": str(payload.get("capacity_mode", "auto")),
					"fill_mode": str(payload.get("fill_mode", "auto")),
					"level": float(payload.get("level", 0.0)),
					"pond_id": pond_id,
				})
		return
	if graph.has_method("add_imported_pond"):
		graph.call("add_imported_pond", payload)


## Find the _water_data record (OSM or user) carrying this tag.
func _water_rec_for_tag(tag: String) -> Dictionary:
	for item in _water_data:
		if not (item is Dictionary):
			continue
		var poly: PackedVector2Array = (item as Dictionary).get("points", PackedVector2Array())
		var t := str((item as Dictionary).get("tag", _water_body_tag(poly)))
		if t == tag:
			return item
	return {}


## Add the still-water body at _water_data[idx] to the system graph (catchment +
## storage tank). Uses the record's capacity override when present. Idempotent.
func add_pond_to_graph(idx: int) -> bool:
	if idx < 0 or idx >= _water_data.size():
		return false
	var item: Variant = _water_data[idx]
	if not (item is Dictionary):
		return false
	var rec: Dictionary = item
	var kind := str(rec.get("kind", "water"))
	if kind in WaterBuilder.FLOWING_KINDS:
		_notify_options_status("Flowing waterway — pick a pond/lake body", "warn")
		return false
	var poly: PackedVector2Array = rec.get("points", PackedVector2Array())
	if poly.size() < 3:
		return false
	# OSM ponds carry no tag/label on their record — synthesize both.
	if str(rec.get("tag", "")).is_empty():
		rec["tag"] = _water_body_tag(poly)
	if str(rec.get("label", "")).is_empty():
		var area_lbl := BuildingBuilder.footprint_area_m2(poly)
		if bool(rec.get("user", false)):
			rec["label"] = "Sculpted Pond"
		elif kind == "pond" or kind == "water" or kind == "lake" or kind == "reservoir":
			rec["label"] = I18n.f("Map pond · {area} m²", {"area": "%.0f" % area_lbl})
		else:
			rec["label"] = "%s · %.0f m²" % [kind.capitalize(), area_lbl]
	var tag := str(rec["tag"])
	var graph := _find_system_graph_view()
	if graph == null or not graph.has_method("add_imported_pond"):
		_notify_options_status("System graph unavailable for pond import", "warn")
		return false
	var payload := _pond_payload_for(rec)
	var ok: bool = bool(graph.call("add_imported_pond", payload))
	if ok:
		_added_pond_tags[tag] = true
		_notify_options_status(I18n.f("Added pond to graph: {area_m2} m² / {capacity_l} L", {"area_m2": "%.0f" % float(payload["area_m2"]), "capacity_l": "%.0f" % float(payload["capacity_l"])}), "ok")
	return ok


## Remove the pond at _water_data[idx] from the system graph (leaves the water body).
func remove_pond_from_graph(idx: int) -> bool:
	if idx < 0 or idx >= _water_data.size():
		return false
	var item: Variant = _water_data[idx]
	if not (item is Dictionary):
		return false
	var poly: PackedVector2Array = (item as Dictionary).get("points", PackedVector2Array())
	var tag := str((item as Dictionary).get("tag", _water_body_tag(poly)))
	var graph := _find_system_graph_view()
	var ok := false
	if graph != null and graph.has_method("remove_imported_pond"):
		ok = bool(graph.call("remove_imported_pond", tag))
	_added_pond_tags.erase(tag)
	if ok:
		_notify_options_status("Removed pond from graph", "ok")
	return ok


## Structured pond state for the settings modal.
func get_pond_info(idx: int) -> Dictionary:
	if idx < 0 or idx >= _water_data.size():
		return {"valid": false}
	var item: Variant = _water_data[idx]
	if not (item is Dictionary):
		return {"valid": false}
	var rec: Dictionary = item
	var kind := str(rec.get("kind", "water"))
	if kind in WaterBuilder.FLOWING_KINDS:
		return {"valid": false}
	var poly: PackedVector2Array = rec.get("points", PackedVector2Array())
	if poly.size() < 3:
		return {"valid": false}
	var area := BuildingBuilder.footprint_area_m2(poly)
	var tag := str(rec.get("tag", _water_body_tag(poly)))
	if bool(rec.get("user", false)):
		_recompute_pond_volume_rec(rec, false)
	var bounds := sample_pond_basin_elevations(poly)
	var rim := float(rec.get("spill_m", bounds.get("rim_m", pond_rim_height(poly))))
	var floor_y := float(rec.get("floor_m", bounds.get("floor_m", rim)))
	var depth := _pond_mean_depth_m(area)
	var terrain_cap := float(rec.get("terrain_capacity_l", area * depth * 1000.0))
	var capacity_l := float(rec.get("capacity_l", terrain_cap))
	var stock_l := float(rec.get("stock_l", 0.0))
	var level := TerrainBuilder.variant_to_float(rec.get("level_m", NAN), NAN)
	if is_nan(level):
		level = rim - clampf((rim - floor_y) * 0.1, 0.05, 0.5)
	var cap_mode := str(rec.get("capacity_mode", "auto"))
	var fill_mode := str(rec.get("fill_mode", "auto"))
	var pond_id := str(rec.get("pond_id", ""))
	return {
		"valid": true,
		"water_idx": idx,
		"tag": tag,
		"pond_id": pond_id,
		"kind": kind,
		"user": bool(rec.get("user", false)),
		"label": str(rec.get("label", "Pond")),
		"area_m2": area,
		"points": poly,
		"rim_m": rim,
		"basin_rim_m": float(rec.get("basin_rim_m", bounds.get("rim_m", rim))),
		"max_level_m": pond_max_level_for_tag(tag),
		"floor_m": floor_y,
		"level_m": level,
		"default_capacity_l": terrain_cap,
		"terrain_capacity_l": terrain_cap,
		"capacity_l": capacity_l,
		"stock_l": stock_l,
		"fill_frac": PondBathymetry.fill_frac(stock_l, capacity_l),
		"capacity_mode": cap_mode,
		"fill_mode": fill_mode,
		"has_capacity_override": cap_mode == "manual",
		"on_graph": _pond_tag_on_graph(tag, pond_id),
	}


## Override the visible water surface level (world Y). Live-updates the water mesh
## and mirrors absolute + fractional level onto the graph pond tank twin.
## `from_graph` skips the mesh→graph mirror (avoids feedback loops).
func set_pond_fill_level(idx: int, level_m: float, from_graph: bool = false) -> bool:
	var rec := _user_rec_at_water_idx(idx)
	if rec.is_empty():
		rec = _map_pond_rec_at_water_idx(idx)
	if rec.is_empty():
		return false
	rec["level_m"] = level_m
	if from_graph:
		# Graph Manual fill pushed an absolute surface — keep fill_mode manual.
		if str(rec.get("fill_mode", "auto")) != "manual":
			rec["fill_mode"] = "auto"
	else:
		# Modal / Rain / Drain drive the surface → Auto fill from level.
		rec["fill_mode"] = "auto"
	_recompute_pond_volume_rec(rec, true)
	_refresh_water_data()
	# Graph twin sync can fire many times/sec — never rebuild all water meshes
	# or rewrite user_water JSON on that path (was Mt. Vernon's ~400 ms/frame).
	if from_graph:
		return true
	_save_user_water()
	_attach_water()
	var tag := str(rec.get("tag", ""))
	if not tag.is_empty() and _pond_tag_on_graph(tag):
		_sync_pond_graph_from_rec(rec)
	return true


## The player's max fill level for a pond tag (NAN = none: the basin rim).
func pond_max_level_for_tag(tag: String) -> float:
	if tag.is_empty() or not _pond_max_levels.has(tag):
		return NAN
	return float(_pond_max_levels[tag])


## Set (or clear, with NAN / at-or-below the basin rim) the MAX FILL LEVEL of
## the still-water body at `idx` — map ponds included: the override lives on
## the loader, keyed by tag, and persists in the user_water file. Raises the
## spill, recomputes Auto capacity over the footprint up to it (a vertical
## wall above the basin — a dam), rebuilds the water, syncs the graph tank's
## rim / capacity and re-seats the PondLevelHandle.
func set_pond_max_level(idx: int, max_y: float) -> bool:
	if idx < 0 or idx >= _water_data.size():
		return false
	var item: Variant = _water_data[idx]
	if not (item is Dictionary):
		return false
	var rec: Dictionary = item
	var poly: PackedVector2Array = rec.get("points", PackedVector2Array())
	if poly.size() < 3 or rec.has("centerline"):
		return false
	var tag := str(rec.get("tag", _water_body_tag(poly)))
	rec["tag"] = tag
	var bounds := sample_pond_basin_elevations(poly)
	var basin_rim := float(bounds.get("rim_m", 0.0))
	if is_nan(max_y) or max_y <= basin_rim + 0.005:
		_pond_max_levels.erase(tag)
	else:
		_pond_max_levels[tag] = max_y
	# Auto capacity re-integrates to the new spill; a Manual capacity is the
	# player's number and stays.
	if str(rec.get("capacity_mode", "auto")) == "auto":
		rec.erase("capacity_l")
	_recompute_pond_volume_rec(rec, true)
	_refresh_water_data()
	_save_user_water()
	_attach_water()
	if _pond_tag_on_graph(tag, str(rec.get("pond_id", ""))):
		_sync_pond_graph_from_rec(rec)
	_refresh_pond_level_handles()
	return true


func set_pond_max_level_by_tag(tag: String, max_y: float) -> bool:
	var idx := find_pond_idx_by_tag(tag)
	if idx < 0:
		return false
	return set_pond_max_level(idx, max_y)


## One PondLevelHandle per still-water body, seated at its max fill height
## over the centroid, its pick slab spanning the water surface up to that
## height. Called after every water rebuild.
func _refresh_pond_level_handles() -> void:
	if _main == null:
		return
	var seen := {}
	for i in _water_data.size():
		var item: Variant = _water_data[i]
		if not (item is Dictionary):
			continue
		var rec: Dictionary = item
		if rec.has("centerline"):
			continue
		if str(rec.get("kind", "water")) in WaterBuilder.FLOWING_KINDS:
			continue
		var poly: PackedVector2Array = rec.get("points", PackedVector2Array())
		if poly.size() < 3:
			continue
		var tag := str(rec.get("tag", _water_body_tag(poly)))
		seen[tag] = true
		var h: Variant = _pond_level_handles.get(tag, null)
		if h == null or not is_instance_valid(h):
			h = PondLevelHandle.new()
			(h as Node).name = "PondLevel_%s" % tag.validate_node_name()
			_main.add_child(h)
			_pond_level_handles[tag] = h
		(h as PondLevelHandle).configure(self, i, tag)
		var basin_rim := float(rec.get("basin_rim_m", NAN))
		if is_nan(basin_rim):
			basin_rim = pond_rim_height(poly)
			rec["basin_rim_m"] = basin_rim
		var mx := pond_max_level_for_tag(tag)
		var top := basin_rim if is_nan(mx) else maxf(mx, basin_rim)
		var lvl := TerrainBuilder.variant_to_float(rec.get("level_m", NAN), NAN)
		var c := SolarArrayBuilder.centroid(poly)
		var r2 := Rect2(poly[0], Vector2.ZERO)
		for k in range(1, poly.size()):
			r2 = r2.expand(poly[k])
		(h as PondLevelHandle).set_geometry(c, r2, basin_rim, top,
				BuildingBuilder.footprint_area_m2(poly), lvl)
	for t in _pond_level_handles.keys():
		if not seen.has(t):
			var old: Variant = _pond_level_handles[t]
			if old != null and is_instance_valid(old):
				(old as Node).queue_free()
			_pond_level_handles.erase(t)


## The pond level handle for a tag (null = none).
func pond_level_handle_for_tag(tag: String) -> PondLevelHandle:
	var h: Variant = _pond_level_handles.get(tag, null)
	return h if (h != null and is_instance_valid(h)) else null


## Set fill level by pond tag (graph → mesh twin). Returns false if no user pond.
func set_pond_fill_level_by_tag(tag: String, level_m: float) -> bool:
	if tag.is_empty():
		return false
	for i in _water_data.size():
		var item: Variant = _water_data[i]
		if not (item is Dictionary):
			continue
		var poly: PackedVector2Array = (item as Dictionary).get("points", PackedVector2Array())
		var t := str((item as Dictionary).get("tag", _water_body_tag(poly)))
		if t == tag:
			return set_pond_fill_level(i, level_m, true)
	return false


## Override the pond's storage volume (litres). Marks capacity Manual and freezes
## Auto overwrites until Reset to Auto. Updates the graph tank if present.
func set_pond_capacity(idx: int, capacity_l: float) -> bool:
	var rec := _user_rec_at_water_idx(idx)
	if rec.is_empty():
		return false
	rec["capacity_l"] = maxf(capacity_l, 1.0)
	rec["capacity_mode"] = "manual"
	_recompute_pond_volume_rec(rec, false)
	_save_user_water()
	_refresh_water_data()
	if _pond_tag_on_graph(str(rec.get("tag", ""))):
		_sync_pond_graph_from_rec(rec)
	return true


## Capacity mode: "auto" (terrain bathymetry) or "manual" (player litres).
func set_pond_capacity_mode(idx: int, mode: String) -> bool:
	var rec := _user_rec_at_water_idx(idx)
	if rec.is_empty():
		return false
	var m := mode.strip_edges().to_lower()
	if m != "auto" and m != "manual":
		return false
	rec["capacity_mode"] = m
	_recompute_pond_volume_rec(rec, true)
	_save_user_water()
	_refresh_water_data()
	if _pond_tag_on_graph(str(rec.get("tag", ""))):
		_sync_pond_graph_from_rec(rec)
	return true


## Fill mode: "auto" (from water surface) or "manual" (locked stock/frac).
func set_pond_fill_mode(idx: int, mode: String) -> bool:
	var rec := _user_rec_at_water_idx(idx)
	if rec.is_empty():
		return false
	var m := mode.strip_edges().to_lower()
	if m != "auto" and m != "manual":
		return false
	rec["fill_mode"] = m
	if m == "auto":
		_recompute_pond_volume_rec(rec, true)
	_save_user_water()
	_refresh_water_data()
	if _pond_tag_on_graph(str(rec.get("tag", ""))):
		_sync_pond_graph_from_rec(rec)
	return true


## Manual fill: set stock litres (and push mesh level via inverse bathymetry).
func set_pond_stock_l(idx: int, stock_l: float, from_graph: bool = false) -> bool:
	var rec := _user_rec_at_water_idx(idx)
	if rec.is_empty():
		rec = _map_pond_rec_at_water_idx(idx)
	if rec.is_empty():
		return false
	# Manual scrub from UI forces Manual fill; graph Auto twin keeps Auto.
	if not from_graph:
		rec["fill_mode"] = "manual"
	rec["stock_l"] = maxf(stock_l, 0.0)
	var poly: PackedVector2Array = rec.get("points", PackedVector2Array())
	var bounds := sample_pond_basin_elevations(poly)
	var floor_y := float(rec.get("floor_m", bounds.get("floor_m", 0.0)))
	var spill := float(rec.get("spill_m", bounds.get("rim_m", floor_y + 1.0)))
	var cell := PondBathymetry.suggested_cell_m(BuildingBuilder.footprint_area_m2(poly))
	rec["level_m"] = PondBathymetry.level_for_volume_from_samples(
		_basin_samples_for(poly, cell), cell, float(rec["stock_l"]), floor_y, spill)
	var cap := maxf(float(rec.get("capacity_l", 1.0)), 1.0)
	rec["level"] = PondBathymetry.fill_frac(float(rec["stock_l"]), cap)
	_refresh_water_data()
	# Ambient graph twin: update records only. Caller rebuilds mesh when the
	# player needs to see it (Lab drag, teardown, Rain/Drain UI).
	if from_graph:
		return true
	_save_user_water()
	_attach_water()
	if _pond_tag_on_graph(str(rec.get("tag", ""))):
		_sync_pond_graph_from_rec(rec)
	return true


## Rebuild the Water node from current `_water_data` (after twin sync / Lab exit).
func refresh_pond_water_mesh() -> void:
	_attach_water()


## Graph → mesh: bathymetric stock → surface (Auto fill twin).
func set_pond_stock_l_by_tag(tag: String, stock_l: float) -> bool:
	if tag.is_empty():
		return false
	var idx := find_pond_idx_by_tag(tag)
	if idx < 0:
		return false
	return set_pond_stock_l(idx, stock_l, true)


## Stage–storage curve of a pond basin: `n` rows of [stock_l, level_m] from the
## floor to the fill ceiling (spill − freeboard), integrated off the SAME
## edited ground and cell size `set_pond_stock_l` inverts with — so a graph
## tank that reads its level off this curve stands exactly where the 3D water
## does. Before this the engine wrote a LINEAR floor→rim level and the mesh
## push wrote the bathymetric one, ~0.5 m apart on Mt Vernon, alternating.
## Cached per (tag, floor, ceiling, outline); [] when the pond is unknown.
var _stage_curve_cache: Dictionary = {}

func pond_stage_curve(tag: String, n: int = 24) -> Array:
	var idx := find_pond_idx_by_tag(tag)
	if idx < 0:
		return []
	var info := get_pond_info(idx)
	if not bool(info.get("valid", false)):
		return []
	var poly: PackedVector2Array = info.get("points", PackedVector2Array())
	var floor_y := float(info.get("floor_m", NAN))
	var spill := float(info.get("rim_m", NAN))
	if poly.size() < 3 or is_nan(floor_y) or is_nan(spill) or spill <= floor_y + 0.06:
		return []
	var hi := spill - PondBathymetry.FREEBOARD_DEFAULT_M
	var key := "%s|%.3f|%.3f|%d|%.3f" % [tag, floor_y, hi, poly.size(), _basin_ground_fingerprint(poly)]
	if _stage_curve_cache.has(key):
		return _stage_curve_cache[key]
	var cell := PondBathymetry.suggested_cell_m(float(info.get("area_m2", 0.0)))
	var samples := _basin_samples_for(poly, cell)
	var out: Array = []
	var rows := maxi(n, 2)
	for i in rows:
		var lv := lerpf(floor_y, hi, float(i) / float(rows - 1))
		out.append([PondBathymetry.volume_from_samples(samples, cell, lv, spill), lv])
	if _stage_curve_cache.size() > 32:
		_stage_curve_cache.clear()
	_stage_curve_cache[key] = out
	return out


## Cheap change detector for a basin's ground (a sculpt edit inside the
## outline moves it): summed ground height at a handful of interior points.
func _basin_ground_fingerprint(poly: PackedVector2Array) -> float:
	var c := Vector2.ZERO
	for p in poly:
		c += p
	c /= float(maxi(poly.size(), 1))
	var acc := ground_height_at(c.x, c.y)
	var step := maxi(poly.size() / 6, 1)
	for i in range(0, poly.size(), step):
		var q := c.lerp(poly[i], 0.5)
		acc += ground_height_at(q.x, q.y)
	return acc


## Move ONE pond's 3D water plane to `level_m` without rebuilding the Water
## node. Still water is a flat plane over a fixed outline, so translating it is
## exact; WaterBuilder builds every level-driven pond as its own mesh for this.
func set_pond_surface_level_by_tag(tag: String, level_m: float) -> bool:
	if _water_root == null or not is_instance_valid(_water_root) or is_nan(level_m):
		return false
	for c in _water_root.get_children():
		if c is Node3D and str((c as Node3D).get_meta("pond_tag", "")) == tag:
			var built := float((c as Node3D).get_meta("built_level_m", level_m))
			(c as Node3D).position.y = level_m - built
			return true
	return false


## Recompute Auto volume fields for a pond by tag or water-data index.
func recompute_pond_volume(tag_or_idx: Variant) -> Dictionary:
	var rec := {}
	if tag_or_idx is int:
		rec = _user_rec_at_water_idx(int(tag_or_idx))
	else:
		var tag := str(tag_or_idx)
		for uw in _user_water_data:
			if uw is Dictionary and str((uw as Dictionary).get("tag", "")) == tag:
				rec = uw
				break
	if rec.is_empty():
		return {"ok": false, "reason": "not_found"}
	_recompute_pond_volume_rec(rec, true)
	_save_user_water()
	_refresh_water_data()
	if _pond_tag_on_graph(str(rec.get("tag", ""))):
		_sync_pond_graph_from_rec(rec)
	return {
		"ok": true,
		"capacity_l": float(rec.get("capacity_l", 0.0)),
		"stock_l": float(rec.get("stock_l", 0.0)),
		"terrain_capacity_l": float(rec.get("terrain_capacity_l", 0.0)),
		"capacity_mode": str(rec.get("capacity_mode", "auto")),
		"fill_mode": str(rec.get("fill_mode", "auto")),
	}


## Delete a user pond entirely: water body + any graph node. OSM ponds are only
## removed from the graph (their water is map data, not player-owned).
func delete_pond(idx: int) -> bool:
	if idx < 0 or idx >= _water_data.size():
		return false
	var item: Variant = _water_data[idx]
	if not (item is Dictionary):
		return false
	var poly: PackedVector2Array = (item as Dictionary).get("points", PackedVector2Array())
	var tag := str((item as Dictionary).get("tag", _water_body_tag(poly)))
	var graph := _find_system_graph_view()
	if graph != null and graph.has_method("remove_imported_pond"):
		graph.call("remove_imported_pond", tag)
	_added_pond_tags.erase(tag)
	if not bool((item as Dictionary).get("user", false)):
		_notify_options_status("Removed OSM pond from graph", "ok")
		set_water_focus_idx(-1)
		return true
	# Remove the user water record by tag.
	for i in range(_user_water_data.size() - 1, -1, -1):
		var uw: Variant = _user_water_data[i]
		if uw is Dictionary and str((uw as Dictionary).get("tag", "")) == tag:
			_user_water_data.remove_at(i)
	_save_user_water()
	_refresh_water_data()
	_attach_water()
	set_water_focus_idx(-1)
	_notify_options_status("Pond deleted", "ok")
	return true


## The mutable _user_water_data record backing _water_data[idx], or {} for OSM water.
func _user_rec_at_water_idx(idx: int) -> Dictionary:
	if idx < 0 or idx >= _water_data.size():
		return {}
	var item: Variant = _water_data[idx]
	if not (item is Dictionary) or not bool((item as Dictionary).get("user", false)):
		return {}
	var tag := str((item as Dictionary).get("tag", ""))
	for uw in _user_water_data:
		if uw is Dictionary and str((uw as Dictionary).get("tag", "")) == tag:
			return uw
	return {}


## A MAP (OSM) still-water record by water-data index — the live dict shared
## with `_osm_vectors.water`, so level / stock writes stick for the session
## (the graph tank is what persists them). Empty for user ponds and streams.
func _map_pond_rec_at_water_idx(idx: int) -> Dictionary:
	if idx < 0 or idx >= _water_data.size():
		return {}
	var item: Variant = _water_data[idx]
	if not (item is Dictionary) or bool((item as Dictionary).get("user", false)):
		return {}
	var rec: Dictionary = item
	if rec.has("centerline") or str(rec.get("kind", "water")) in WaterBuilder.FLOWING_KINDS:
		return {}
	if (rec.get("points", PackedVector2Array()) as PackedVector2Array).size() < 3:
		return {}
	if not rec.has("tag"):
		rec["tag"] = _water_body_tag(rec.get("points", PackedVector2Array()))
	return rec


## Open the pond settings modal for the water body at idx (Ctrl-click target).
func open_pond_editor(idx: int) -> void:
	if _pond_edit_ui == null:
		return
	var info := get_pond_info(idx)
	if not bool(info.get("valid", false)):
		return
	if _pond_edit_ui.has_method("open_for_pond"):
		_pond_edit_ui.call("open_for_pond", idx)


## Fill a sculpted basin with water. Does NOT touch the system graph — the player
## adds it to the graph explicitly via the Pond settings modal (Ctrl-click the
## pond → Add to graph), so cleared/deleted ponds never leave stale graph nodes.
func designate_sculpted_pond(poly: PackedVector2Array, label: String = "Sculpted Pond",
		level_m: float = NAN, basin_tag: String = "") -> bool:
	if poly.size() < 3:
		return false
	var area := BuildingBuilder.footprint_area_m2(poly)
	if area < WaterBuilder.MIN_AREA_M2:
		_notify_options_status(I18n.f("Pond too small (min ~{min_area_m2} m²) — widen the area", {"min_area_m2": "%.0f" % WaterBuilder.MIN_AREA_M2}), "warn")
		return false
	var tag := basin_tag if not basin_tag.is_empty() else EarthworksBuilder.basin_tag_from_poly(poly)
	var rec := {
		"points": poly, "kind": "pond", "tag": tag, "user": true, "label": label,
		"capacity_mode": "auto", "fill_mode": "auto",
	}
	if not is_nan(level_m):
		rec["level_m"] = level_m
	# Find the existing record for this SAME basin: exact tag match first (fast
	# path — untouched pond, e.g. a Rain/Drain level nudge), else the nearest
	# existing user pond within a tight radius (the tag drifted because the
	# player just resized/reshaped it — still the same pond). Carries forward
	# player value overrides + the stable pond_id from the old record.
	var replace_i := -1
	for i in _user_water_data.size():
		var item: Variant = _user_water_data[i]
		if item is Dictionary and str((item as Dictionary).get("tag", "")) == tag:
			replace_i = i
			break
	if replace_i < 0:
		replace_i = _find_user_pond_index_near_poly(poly, 15.0)
	var replaced := false
	if replace_i >= 0:
		var prev: Dictionary = _user_water_data[replace_i]
		if str(prev.get("capacity_mode", "auto")) == "manual" and prev.has("capacity_l"):
			rec["capacity_l"] = float(prev["capacity_l"])
			rec["capacity_mode"] = "manual"
		if prev.has("label"):
			rec["label"] = str(prev["label"])
		if prev.has("fill_mode"):
			rec["fill_mode"] = str(prev["fill_mode"])
		rec["pond_id"] = str(prev.get("pond_id", _new_pond_id()))
		_user_water_data[replace_i] = rec
		replaced = true
	if not replaced:
		rec["pond_id"] = _new_pond_id()
		_user_water_data.append(rec)
	_recompute_pond_volume_rec(rec)
	_save_user_water()
	_refresh_water_data()
	_attach_water()
	# If this pond was already on the graph (re-carve of an added pond, even
	# under a now-stale tag — pond_id is what actually identifies it), keep it
	# in sync rather than importing a duplicate twin.
	if _pond_tag_on_graph(tag, str(rec.get("pond_id", ""))):
		_sync_pond_graph_from_rec(rec)
	_notify_options_status(I18n.f("Pond water ready ({area} m²) — hold Rain to fill", {"area": "%.0f" % area}), "ok")
	return true


## _water_data = OSM water (fresh copy) + the player's designated ponds.
func _refresh_water_data() -> void:
	var combined: Array = []
	for item in (_osm_vectors.get("water", []) as Array):
		combined.append(item)
	for item in _user_water_data:
		combined.append(item)
	_water_data = combined


func _user_water_path() -> String:
	return WorldPaths.site_file("user_water", _lat, _lon)


func _load_part_inventory() -> void:
	_part_inventory = PartInventory.create_empty()
	_part_inventory.load_for_map(_lat, _lon)


## The per-map fabricated-part inventory (auto-created if the load sequence
## hasn't run yet). Consumed by the inventory/crafting UI + machine completion.
func get_part_inventory() -> PartInventory:
	if _part_inventory == null:
		_part_inventory = PartInventory.create_empty()
	return _part_inventory


## Credit a fabricated part to the inventory and persist. Called by
## SystemGraphView when a machine job completes.
func credit_part(part_id: String, count: int, meta: Dictionary) -> void:
	get_part_inventory().add_part(part_id, count, meta)
	save_part_inventory()


func save_part_inventory() -> void:
	if _part_inventory != null:
		_part_inventory.save(_lat, _lon)


var _chore_ledger: ChoreLedger = null


func _load_chore_ledger() -> void:
	_chore_ledger = ChoreLedger.create_default()
	# A LOADED ledger keeps exactly the setting it was saved with, so no
	# existing site silently stops producing when the crew-gated path landed.
	# Only a map that has never had one takes the new default.
	if not _chore_ledger.load_for_map(_lat, _lon):
		_chore_ledger.infinite_labor = ChoreLedger.DEFAULT_INFINITE_FOR_NEW_MAPS


## Per-map chore-hours ledger (hybrid auto-debit / confirm gates for recipes).
func get_chore_ledger() -> ChoreLedger:
	if _chore_ledger == null:
		_chore_ledger = ChoreLedger.create_default()
	return _chore_ledger


func save_chore_ledger() -> void:
	if _chore_ledger != null:
		_chore_ledger.save(_lat, _lon)


# ---------------------------------------------------------------------------
# Persistent printed objects. A completed mud/clay print dries in place and
# stays on the map; a finished bed print (Trash Printer, a designed FDM
# gantry) is credited to the parts inventory by the graph AND left on its
# bed as one of these (`on_bed`, `machine_item`): the player can pick it up
# and set it anywhere, and the next print on that machine clears whatever is
# still on the bed. Records store the source STL path + world transform +
# colour, keyed by job_id so re-completion/reload never dupes.
# ---------------------------------------------------------------------------
func _printed_objects_path() -> String:
	return WorldPaths.site_file("printed_objects", _lat, _lon)


func _load_printed_objects() -> void:
	_printed_objects = []
	var path := _printed_objects_path()
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		if f != null:
			var parsed: Variant = JSON.parse_string(f.get_as_text())
			if parsed is Array:
				_printed_objects = parsed as Array
	for rec in _printed_objects:
		if rec is Dictionary:
			_spawn_printed_object(rec as Dictionary)


func _save_printed_objects() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://maps"))
	var f := FileAccess.open(_printed_objects_path(), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_printed_objects))


## Register + spawn a completed mud print. `rec` from CncMachineRuntime carries
## job_id, mesh_path (user:// STL), xform (Transform3D), dry_color ([r,g,b]),
## and optionally a live `mesh` (ArrayMesh) so the handoff matches the reveal.
## Idempotent per job_id so live completion + save reload never double-place it.
func register_printed_object(rec: Dictionary) -> void:
	var job_id := str(rec.get("job_id", ""))
	for existing in _printed_objects:
		if existing is Dictionary and str((existing as Dictionary).get("job_id", "")) == job_id:
			return
	var xf: Transform3D = rec.get("xform", Transform3D.IDENTITY)
	var b := xf.basis
	var stored := {
		"job_id": job_id,
		"mesh_path": str(rec.get("mesh_path", "")),
		"dry_color": rec.get("dry_color", [0.68, 0.56, 0.42]),
		"source": str(rec.get("source", "")),
		"basis": [b.x.x, b.x.y, b.x.z, b.y.x, b.y.y, b.y.z, b.z.x, b.z.y, b.z.z],
		"origin": [xf.origin.x, xf.origin.y, xf.origin.z],
		# A part left on its printer's bed: the next print on that machine
		# clears it from the world (the part stays in the inventory).
		"on_bed": bool(rec.get("on_bed", false)),
		"machine_item": str(rec.get("machine_item", "")),
		"label": str(rec.get("label", "")),
	}
	_printed_objects.append(stored)
	_save_printed_objects()
	var live_mesh: ArrayMesh = null
	if rec.get("mesh") is ArrayMesh:
		live_mesh = rec.get("mesh") as ArrayMesh
	_spawn_printed_object(stored, live_mesh)


func _printed_objects_root() -> Node3D:
	if _main == null:
		return null
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return null
	var root := terrain.get_node_or_null("PrintedObjects") as Node3D
	if root == null:
		root = Node3D.new()
		root.name = "PrintedObjects"
		terrain.add_child(root)
	return root


## Spawn a persisted print as a PlacedProp so it's crosshair-selectable and can
## be click-dragged to a new spot like any other placed model (GrabController).
## The stored world transform (rotation + print scale) rides ModelRoot; the
## translation rides the prop, so grab-move (which nudges only global_position)
## and the pick AABB / collision all behave.
func _spawn_printed_object(rec: Dictionary, live_mesh: ArrayMesh = null) -> void:
	var root := _printed_objects_root()
	if root == null:
		return
	var mesh: ArrayMesh = live_mesh
	if mesh == null:
		mesh = StlLoader.build_mesh(str(rec.get("mesh_path", "")))
	if mesh == null:
		return
	var job_id := str(rec.get("job_id", "x"))
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = mesh
	# No physical wall — inspect layers by walking through; select via pick area.
	mi.set_meta("skip_prop_collision", true)
	var dc: Array = rec.get("dry_color", [0.68, 0.56, 0.42]) as Array
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(float(dc[0]), float(dc[1]), float(dc[2]))
	mat.roughness = 0.92
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	var ba: Array = rec.get("basis", []) as Array
	var oa: Array = rec.get("origin", [0, 0, 0]) as Array
	var bas := Basis.IDENTITY
	if ba.size() >= 9:
		bas = Basis(
			Vector3(float(ba[0]), float(ba[1]), float(ba[2])),
			Vector3(float(ba[3]), float(ba[4]), float(ba[5])),
			Vector3(float(ba[6]), float(ba[7]), float(ba[8])))
	var origin := Vector3.ZERO
	if oa.size() >= 3:
		origin = Vector3(float(oa[0]), float(oa[1]), float(oa[2]))
	var model_root := Node3D.new()
	model_root.name = "ModelRoot"
	model_root.transform = Transform3D(bas, Vector3.ZERO)
	model_root.add_child(mi)
	var prop := PlacedProp.new()
	prop.name = "Print_%s" % job_id
	prop.prop_id = "print_%s" % job_id
	# Distinct from the printer machine so selection / grab treat this as an
	# independent placed model once the print has handed off.
	prop.model_id = "printed_part" if bool(rec.get("on_bed", false)) or not str(rec.get("machine_item", "")).is_empty() else "mud_print"
	prop.set_meta("printed_job_id", job_id)
	prop.set_meta("independent_print", true)
	prop.add_child(model_root)
	root.add_child(prop)   # PlacedProp._ready runs here (sets a default prompt)
	var label := str(rec.get("label", ""))
	prop.prompt = (I18n.f("{label} · Move (drag)", {"label": label})) if not label.is_empty() else "Inspect · Move (drag)"
	prop.max_distance = 40.0
	prop.global_position = origin
	# Walk-through inspect: no solid wall, but a pick Area3D so the crosshair
	# ray hits the print even when nested inside the printer's collision hull.
	prop.setup_collision()
	_ensure_printed_pick_area(prop)
	# Finished prints accumulate as full-density STL meshes; give them the same
	# size-scaled distance culling + shadow policy as placed props so a yard full
	# of prints doesn't each render + shadow-cast at full cost from any distance.
	PropRenderTuning.apply_to_prop(prop, prop.get_local_pick_radius())


## Area3D proxy so InteractionFocus's physics ray (collide_with_areas) can hit a
## finished print that opted out of solid collision. Layer 2 keeps it off the
## player's walk collision (layer 1) while still ray-selectable.
func _ensure_printed_pick_area(prop: PlacedProp) -> void:
	if prop == null:
		return
	if prop.get_node_or_null("PrintPickArea") != null:
		return
	var aabb := prop.get_world_pick_aabb()
	if aabb.size.length_squared() < 0.0001:
		return
	# Convert world AABB into prop-local box.
	var inv := prop.global_transform.affine_inverse()
	var local_aabb := inv * aabb
	var area := Area3D.new()
	area.name = "PrintPickArea"
	area.collision_layer = 2
	area.collision_mask = 0
	area.monitorable = true
	area.monitoring = false
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(
		maxf(local_aabb.size.x, 0.2),
		maxf(local_aabb.size.y, 0.2),
		maxf(local_aabb.size.z, 0.2))
	cs.shape = box
	cs.position = local_aabb.get_center()
	area.add_child(cs)
	prop.add_child(area)


## Rewrite a printed object's stored world transform (after a grab-move commit)
## and persist. The live node has already moved; this only updates the sidecar so
## the new spot survives a reload.
func update_printed_object_transform(job_id: String, xf: Transform3D) -> void:
	if job_id.is_empty():
		return
	for i in _printed_objects.size():
		var rec: Variant = _printed_objects[i]
		if rec is Dictionary and str((rec as Dictionary).get("job_id", "")) == job_id:
			var b := xf.basis
			(rec as Dictionary)["basis"] = [b.x.x, b.x.y, b.x.z, b.y.x, b.y.y, b.y.z, b.z.x, b.z.y, b.z.z]
			(rec as Dictionary)["origin"] = [xf.origin.x, xf.origin.y, xf.origin.z]
			# Taken off the bed: it is the player's now, and the next print on
			# that machine leaves it where it stands.
			(rec as Dictionary)["on_bed"] = false
			_printed_objects[i] = rec
			_save_printed_objects()
			return


## True when a finished print with this job id is in the world (a reload must
## not lay the same print on the bed a second time).
func has_printed_object(job_id: String) -> bool:
	if job_id.is_empty():
		return false
	for rec in _printed_objects:
		if rec is Dictionary and str((rec as Dictionary).get("job_id", "")) == job_id:
			return true
	return false


## A new print is starting on `machine_item`: take every finished part still
## on its bed out of the world. The inventory keeps them (credited when each
## print finished). Returns how many were cleared.
func clear_printed_objects_on_bed(machine_item: String) -> int:
	if machine_item.is_empty():
		return 0
	var gone: Array = []
	var kept: Array = []
	for rec in _printed_objects:
		if rec is Dictionary and bool((rec as Dictionary).get("on_bed", false)) \
				and str((rec as Dictionary).get("machine_item", "")) == machine_item:
			gone.append(str((rec as Dictionary).get("job_id", "")))
		else:
			kept.append(rec)
	if gone.is_empty():
		return 0
	_printed_objects = kept
	_save_printed_objects()
	var root := _printed_objects_root()
	if root != null:
		for c in root.get_children():
			if c.has_meta("printed_job_id") and gone.has(str(c.get_meta("printed_job_id"))):
				root.remove_child(c)
				c.queue_free()
	return gone.size()


## Free + respawn every printed object from the sidecar — used to snap a
## cancelled/invalid grab-move back to its saved transform.
func reload_printed_objects() -> void:
	var root := _printed_objects_root()
	if root != null:
		for c in root.get_children():
			root.remove_child(c)
			c.queue_free()
	for rec in _printed_objects:
		if rec is Dictionary:
			_spawn_printed_object(rec as Dictionary)


func _load_user_water() -> void:
	_user_water_data = []
	_pond_max_levels = {}
	var path := _user_water_path()
	if not FileAccess.file_exists(path):
		return
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if not (parsed is Dictionary):
		return
	var mls: Variant = (parsed as Dictionary).get("pond_max_levels", {})
	if mls is Dictionary:
		for k in (mls as Dictionary):
			var v := TerrainBuilder.variant_to_float((mls as Dictionary)[k], NAN)
			if not is_nan(v):
				_pond_max_levels[str(k)] = v
	var migrated := false
	for entry in ((parsed as Dictionary).get("ponds", []) as Array):
		if not (entry is Dictionary):
			continue
		var pts := PackedVector2Array()
		for pv in ((entry as Dictionary).get("points", []) as Array):
			if pv is Array and (pv as Array).size() >= 2:
				pts.append(Vector2(float(pv[0]), float(pv[1])))
		if pts.size() < 3:
			continue
		var rec := {"points": pts, "kind": "pond", "user": true,
			"tag": str((entry as Dictionary).get("tag", ""))}
		var lvl := TerrainBuilder.variant_to_float((entry as Dictionary).get("level_m", NAN), NAN)
		if not is_nan(lvl):
			rec["level_m"] = lvl
		var cap := TerrainBuilder.variant_to_float((entry as Dictionary).get("capacity_l", NAN), NAN)
		if not is_nan(cap):
			rec["capacity_l"] = cap
		var stock := TerrainBuilder.variant_to_float((entry as Dictionary).get("stock_l", NAN), NAN)
		if not is_nan(stock):
			rec["stock_l"] = stock
		if (entry as Dictionary).has("capacity_mode"):
			rec["capacity_mode"] = str((entry as Dictionary)["capacity_mode"])
		if (entry as Dictionary).has("fill_mode"):
			rec["fill_mode"] = str((entry as Dictionary)["fill_mode"])
		if (entry as Dictionary).has("label"):
			rec["label"] = str((entry as Dictionary)["label"])
		# Auto-migrate: ponds saved before the stable-id feature get one assigned
		# now (persisted below), so identity stops depending on the shape-derived
		# tag from this point on.
		var pid := str((entry as Dictionary).get("pond_id", ""))
		if pid.is_empty():
			pid = _new_pond_id()
			migrated = true
		rec["pond_id"] = pid
		_user_water_data.append(rec)
	if migrated:
		_save_user_water()


func _save_user_water() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://maps"))
	var ponds: Array = []
	for rec in _user_water_data:
		if not (rec is Dictionary):
			continue
		var pts: PackedVector2Array = (rec as Dictionary).get("points", PackedVector2Array())
		var arr: Array = []
		for p in pts:
			arr.append([p.x, p.y])
		var out := {"tag": str((rec as Dictionary).get("tag", "")), "points": arr,
			"pond_id": str((rec as Dictionary).get("pond_id", ""))}
		if (rec as Dictionary).has("level_m"):
			out["level_m"] = float((rec as Dictionary)["level_m"])
		if (rec as Dictionary).has("capacity_l"):
			out["capacity_l"] = float((rec as Dictionary)["capacity_l"])
		if (rec as Dictionary).has("stock_l"):
			out["stock_l"] = float((rec as Dictionary)["stock_l"])
		if (rec as Dictionary).has("capacity_mode"):
			out["capacity_mode"] = str((rec as Dictionary)["capacity_mode"])
		if (rec as Dictionary).has("fill_mode"):
			out["fill_mode"] = str((rec as Dictionary)["fill_mode"])
		if (rec as Dictionary).has("label"):
			out["label"] = str((rec as Dictionary)["label"])
		ponds.append(out)
	var f := FileAccess.open(_user_water_path(), FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({"version": 2, "ponds": ponds,
			"pond_max_levels": _pond_max_levels.duplicate()}))


func pick_water_at_world(x: float, z: float) -> Dictionary:
	var p := Vector2(x, z)
	var best_idx := -1
	var best_area := INF
	for i in _water_data.size():
		var item: Variant = _water_data[i]
		if not (item is Dictionary):
			continue
		var kind := str((item as Dictionary).get("kind", "water"))
		if kind in WaterBuilder.FLOWING_KINDS:
			continue
		var poly: PackedVector2Array = (item as Dictionary).get("points", PackedVector2Array())
		if poly.size() < 3 or not Geometry2D.is_point_in_polygon(p, poly):
			continue
		var area := BuildingBuilder.footprint_area_m2(poly)
		# Prefer the smallest containing body (pond over lake containing it).
		if area < best_area:
			best_area = area
			best_idx = i
	if best_idx < 0:
		return {"valid": false}
	var rec: Dictionary = _water_data[best_idx]
	var poly2: PackedVector2Array = rec.get("points", PackedVector2Array())
	var tag := str(rec.get("tag", _water_body_tag(poly2)))
	return {
		"valid": true,
		"water_idx": best_idx,
		"kind": str(rec.get("kind", "water")),
		"area_m2": BuildingBuilder.footprint_area_m2(poly2),
		"tag": tag,
		"user": bool(rec.get("user", false)),
		"added": _pond_tag_on_graph(tag),
	}


func get_water_focus_idx() -> int:
	return _water_focus_idx


func set_water_focus_idx(idx: int) -> void:
	if idx == _water_focus_idx:
		return
	_water_focus_idx = idx
	if idx < 0:
		_clear_water_highlight()
		return
	_draw_water_highlight(idx)


func _draw_water_highlight(idx: int, tint: Color = Color(0.15, 0.55, 1.0, 0.45)) -> void:
	if _main == null or idx < 0 or idx >= _water_data.size():
		return
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null:
		return
	var rec: Dictionary = _water_data[idx]
	var poly: PackedVector2Array = rec.get("points", PackedVector2Array())
	if poly.size() < 3:
		return
	if _water_highlight == null:
		_water_highlight = MeshInstance3D.new()
		_water_highlight.name = "WaterPondHighlight"
		terrain.add_child(_water_highlight)
	var mat := _water_highlight.material_override as StandardMaterial3D
	if mat == null:
		mat = StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_water_highlight.material_override = mat
	mat.albedo_color = tint
	var footing := _highlight_footing_grid(false)
	_water_highlight.mesh = TerrainBuilder.build_polygon_highlight(
		poly, footing["grid"], footing["res"], footing["extent"], _built_center_elev, 0.35)
	_water_highlight.visible = true


func _clear_water_highlight() -> void:
	if _water_highlight != null:
		_water_highlight.visible = false


## Refresh D8 watershed on the composed heightfield (call after major rebuilds).
func refresh_watershed_analysis() -> void:
	if _built_grid.is_empty() or _built_extent <= 0.0:
		_watershed_analysis = null
		return
	_watershed_analysis = Watershed.analyze(_built_grid, MESH_RES, _built_extent)


func get_watershed_analysis():
	if _watershed_analysis == null and not _built_grid.is_empty():
		refresh_watershed_analysis()
	return _watershed_analysis


## Local-window D8 for the hillside that drains into a pond.
## `tag_or_idx`: pond tag string, or water_data index (int).
## Returns `{valid, area_m2, cell_count, pour_xz, poly_world, poly_site, runoff_default,
## pond_tag, centroid, reason}`.
func analyze_pond_watershed(tag_or_idx: Variant, half_extent_m: float = 750.0,
		res: int = 128) -> Dictionary:
	var empty := {
		"valid": false, "reason": "not_found",
		"area_m2": 0.0, "cell_count": 0,
		"pour_xz": Vector2.ZERO, "poly_world": PackedVector2Array(),
		"poly_site": [], "runoff_default": 0.35,
		"pond_tag": "", "centroid": Vector2.ZERO,
	}
	var poly := PackedVector2Array()
	var tag := ""
	if tag_or_idx is int:
		var info := get_pond_info(int(tag_or_idx))
		if not bool(info.get("valid", false)):
			return empty
		tag = str(info.get("tag", ""))
		var item: Variant = _water_data[int(tag_or_idx)] if int(tag_or_idx) < _water_data.size() \
				else {}
		if item is Dictionary:
			poly = (item as Dictionary).get("points", PackedVector2Array()) as PackedVector2Array
	elif tag_or_idx is String:
		tag = str(tag_or_idx)
		for w in _water_data:
			if not (w is Dictionary):
				continue
			var rec: Dictionary = w
			var t := str(rec.get("tag", ""))
			if t == tag:
				poly = rec.get("points", PackedVector2Array()) as PackedVector2Array
				break
	if poly.size() < 3 or tag.is_empty():
		empty["reason"] = "no_pond"
		return empty
	var centroid := Vector2.ZERO
	for p in poly:
		centroid += p
	centroid /= float(maxi(poly.size(), 1))
	var half := clampf(half_extent_m, 80.0, 2000.0)
	# Prefer detail footprint when the pond sits inside the hi-res patch.
	if absf(centroid.x) <= _detail_half_extent and absf(centroid.y) <= _detail_half_extent:
		half = minf(half, maxf(_detail_half_extent * 0.9, 120.0))
	var height_at := func(x: float, z: float) -> float:
		return _ground_height_at(x, z)
	var analysis: Watershed.Analysis = Watershed.analyze_local(
			height_at, centroid, half, clampi(res, 48, 192))
	if analysis.res <= 0:
		empty["reason"] = "no_dem"
		return empty
	# Every DEM cell inside the pond is a pour sink (union of their upstream).
	var seeds := PackedInt32Array()
	var pour_c := -1
	var pour_r := -1
	var best_h := INF
	for r in analysis.res:
		for c in analysis.res:
			var w := Watershed.cell_to_world(analysis, c, r)
			if not Geometry2D.is_point_in_polygon(w, poly):
				continue
			seeds.append(r * analysis.res + c)
			var h := _ground_height_at(w.x, w.y)
			if h < best_h:
				best_h = h
				pour_c = c
				pour_r = r
	if seeds.is_empty():
		# Pond poly may be smaller than a cell — use centroid cell.
		var cell := Watershed.world_to_cell(analysis, centroid.x, centroid.y)
		pour_c = cell.x
		pour_r = cell.y
		seeds.append(pour_r * analysis.res + pour_c)
	var cells := Watershed.upstream_cells_multi(analysis, seeds)
	if cells.is_empty():
		empty["reason"] = "no_upstream"
		empty["pond_tag"] = tag
		empty["centroid"] = centroid
		return empty
	var poly_world := Watershed.upstream_polygon_world(analysis, cells)
	if poly_world.size() < 3:
		# Fallback: axis-aligned bbox of upstream cells.
		var mn := Vector2(INF, INF)
		var mx := Vector2(-INF, -INF)
		for idx_v in cells:
			var idx: int = int(idx_v)
			var cc: int = idx % analysis.res
			var rr: int = idx / analysis.res
			var w2 := Watershed.cell_to_world(analysis, cc, rr)
			mn.x = minf(mn.x, w2.x)
			mn.y = minf(mn.y, w2.y)
			mx.x = maxf(mx.x, w2.x)
			mx.y = maxf(mx.y, w2.y)
		poly_world = PackedVector2Array([
			Vector2(mn.x, mn.y), Vector2(mx.x, mn.y),
			Vector2(mx.x, mx.y), Vector2(mn.x, mx.y),
		])
	var area := float(cells.size()) * analysis.cell_area_m2
	var pour_xz := Watershed.cell_to_world(analysis, pour_c, pour_r)
	var poly_site: Array = []
	for p in poly_world:
		poly_site.append([p.x - centroid.x, p.y - centroid.y])
	return {
		"valid": true,
		"reason": "",
		"area_m2": area,
		"cell_count": cells.size(),
		"pour_xz": pour_xz,
		"poly_world": poly_world,
		"poly_site": poly_site,
		"runoff_default": 0.35,
		"pond_tag": tag,
		"centroid": centroid,
		"half_extent_m": half,
		"analysis_res": analysis.res,
	}


func set_watershed_preview(payload: Dictionary) -> void:
	_watershed_preview = payload.duplicate(true) if not payload.is_empty() else {}
	_update_watershed_highlight()
	_queue_graph_watershed_redraw()


func clear_watershed_preview() -> void:
	_watershed_preview.clear()
	_clear_watershed_highlight()
	_queue_graph_watershed_redraw()


func get_watershed_preview() -> Dictionary:
	return _watershed_preview


func _update_watershed_highlight() -> void:
	if not bool(_watershed_preview.get("valid", false)):
		_clear_watershed_highlight()
		return
	var poly: PackedVector2Array = _watershed_preview.get("poly_world", PackedVector2Array()) \
			as PackedVector2Array
	if poly.size() < 3 or _main == null:
		_clear_watershed_highlight()
		return
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null:
		return
	if _watershed_highlight == null:
		_watershed_highlight = MeshInstance3D.new()
		_watershed_highlight.name = "WatershedPreviewHighlight"
		terrain.add_child(_watershed_highlight)
	var mat := _watershed_highlight.material_override as StandardMaterial3D
	if mat == null:
		mat = StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_watershed_highlight.material_override = mat
	mat.albedo_color = Color(0.12, 0.82, 0.72, 0.42)
	var footing := _highlight_footing_grid(false)
	_watershed_highlight.mesh = TerrainBuilder.build_polygon_highlight(
		poly, footing["grid"], footing["res"], footing["extent"], _built_center_elev, 0.45)
	_watershed_highlight.visible = true


func _clear_watershed_highlight() -> void:
	if _watershed_highlight != null:
		_watershed_highlight.visible = false


func _queue_graph_watershed_redraw() -> void:
	var graph := _find_system_graph_view()
	if graph == null:
		return
	if graph.has_method("queue_canvas_redraw"):
		graph.call("queue_canvas_redraw")
		return
	var c: Node = graph.get("_graph_canvas") as Node
	if c != null and c.has_method("queue_redraw"):
		c.call("queue_redraw")


## Analyze + stash preview overlay for a pond (does not touch the graph).
func preview_pond_watershed(idx: int) -> Dictionary:
	var result := analyze_pond_watershed(idx)
	if bool(result.get("valid", false)):
		set_watershed_preview(result)
	else:
		clear_watershed_preview()
		_notify_options_status(I18n.f("Watershed: {reason}", {"reason": str(result.get("reason", "failed"))}), "warn")
	return result


## Ensure pond is on the graph, then create/update hillside catchment → tank.
func designate_pond_watershed(idx: int) -> bool:
	var info := get_pond_info(idx)
	if not bool(info.get("valid", false)):
		return false
	if not bool(info.get("on_graph", false)):
		if not add_pond_to_graph(idx):
			return false
	var result := analyze_pond_watershed(idx)
	if not bool(result.get("valid", false)):
		_notify_options_status(I18n.f("Watershed: {reason}", {"reason": str(result.get("reason", "failed"))}), "warn")
		return false
	result["label"] = I18n.f("{label} Hillslope", {"label": str(info.get("label", "Pond"))})
	var graph := _find_system_graph_view()
	if graph == null or not graph.has_method("add_imported_watershed_catchment"):
		_notify_options_status("System graph unavailable for watershed", "warn")
		return false
	var ok: bool = bool(graph.call("add_imported_watershed_catchment", result))
	if ok:
		set_watershed_preview(result)
		_notify_options_status(I18n.f("Watershed catchment: {area_m2} ha", {"area_m2": "%.1f" % (( float(result.get("area_m2", 0.0)) / 10000.0))}), "ok")
	return ok


func remove_pond_watershed(idx: int) -> bool:
	var info := get_pond_info(idx)
	if not bool(info.get("valid", false)):
		return false
	var tag := str(info.get("tag", ""))
	var graph := _find_system_graph_view()
	if graph == null or not graph.has_method("remove_imported_watershed_catchment"):
		return false
	var ok: bool = bool(graph.call("remove_imported_watershed_catchment", tag))
	clear_watershed_preview()
	if ok:
		_notify_options_status("Removed watershed catchment", "ok")
	return ok


func pond_has_watershed_catchment(idx: int) -> bool:
	var info := get_pond_info(idx)
	if not bool(info.get("valid", false)):
		return false
	var graph := _find_system_graph_view()
	if graph == null or not graph.has_method("has_watershed_catchment_for_pond"):
		return false
	return bool(graph.call("has_watershed_catchment_for_pond", str(info.get("tag", ""))))


## Resolve `_water_data` index for a pond tag (−1 if missing).
func find_pond_idx_by_tag(tag: String) -> int:
	if tag.is_empty():
		return -1
	for i in _water_data.size():
		var item: Variant = _water_data[i]
		if not (item is Dictionary):
			continue
		var poly: PackedVector2Array = (item as Dictionary).get("points", PackedVector2Array())
		var t := str((item as Dictionary).get("tag", _water_body_tag(poly)))
		if t == tag:
			return i
	return -1


## Exact match on the stable pond_id — robust to the tag drifting from a
## re-carve/resize. Prefer this over find_pond_idx_by_tag wherever a caller
## already knows a pond_id.
func find_pond_idx_by_id(pond_id: String) -> int:
	if pond_id.is_empty():
		return -1
	for i in _water_data.size():
		var item: Variant = _water_data[i]
		if not (item is Dictionary):
			continue
		if str((item as Dictionary).get("pond_id", "")) == pond_id:
			return i
	return -1


## Tags of still-water bodies currently on the map (OSM + sculpted).
func live_pond_tags() -> PackedStringArray:
	var out := PackedStringArray()
	for i in _water_data.size():
		var item: Variant = _water_data[i]
		if not (item is Dictionary):
			continue
		var rec: Dictionary = item
		var kind := str(rec.get("kind", "water"))
		if kind in WaterBuilder.FLOWING_KINDS:
			continue
		var poly: PackedVector2Array = rec.get("points", PackedVector2Array())
		if poly.size() < 3:
			continue
		var t := str(rec.get("tag", _water_body_tag(poly)))
		if not t.is_empty():
			out.append(t)
	return out


## Nearest still-water body to a world XZ point (within max_m). −1 if none.
func find_pond_idx_near_world_xz(world_xz: Vector2, max_m: float = 120.0) -> int:
	var best_i := -1
	var best_d := max_m
	for i in _water_data.size():
		var item: Variant = _water_data[i]
		if not (item is Dictionary):
			continue
		var rec: Dictionary = item
		var kind := str(rec.get("kind", "water"))
		if kind in WaterBuilder.FLOWING_KINDS:
			continue
		var poly: PackedVector2Array = rec.get("points", PackedVector2Array())
		if poly.size() < 3:
			continue
		var c := SolarArrayBuilder.centroid(poly)
		var d := c.distance_to(world_xz)
		# Inside the footprint counts as zero distance.
		if Geometry2D.is_point_in_polygon(world_xz, poly):
			d = 0.0
		if d <= best_d:
			best_d = d
			best_i = i
	return best_i


## Resolve a graph pond tank → live `_water_data` index.
## pond_id match first (exact, robust to any tag drift) — else tag match — else
## nearest map pond to the tank's site (heals stale tags AND backfills pond_id
## for legacy tanks that predate it, so the next resolve is the fast exact path).
## Returns `{idx, tag, pond_id, label, healed, live}` (idx −1 when unresolved).
func resolve_pond_idx_for_graph_tank(tank: Dictionary) -> Dictionary:
	var empty := {"idx": -1, "tag": "", "pond_id": "", "label": "", "healed": false, "live": false}
	if tank.is_empty():
		return empty
	var specs: Dictionary = tank.get("specs", {}) as Dictionary
	var tag := str(specs.get("osm_water_tag", ""))
	var pond_id := str(specs.get("pond_id", ""))
	var label := str(specs.get("name", "Pond"))
	var idx := find_pond_idx_by_id(pond_id)
	if idx >= 0:
		var info_id := get_pond_info(idx)
		var live_tag_id := str(info_id.get("tag", tag))
		return {
			"idx": idx,
			"tag": live_tag_id,
			"pond_id": pond_id,
			"label": str(info_id.get("label", label)),
			"healed": live_tag_id != tag and not tag.is_empty(),
			"live": true,
		}
	idx = find_pond_idx_by_tag(tag)
	if idx >= 0:
		var info := get_pond_info(idx)
		return {
			"idx": idx,
			"tag": str(info.get("tag", tag)),
			"pond_id": str(info.get("pond_id", "")),
			"label": str(info.get("label", label)),
			"healed": false,
			"live": true,
		}
	# Fallback: nearest live body to tank site / poly centroid.
	var world := Vector2.ZERO
	var have_world := false
	var soi := get_node_or_null("/root/SoiService")
	if GraphSiteLayout.has_site_coords(tank) and soi != null and soi.has_method("world_center"):
		var center: Vector3 = soi.call("world_center") as Vector3
		world = GraphSiteLayout.site_to_world_xz(GraphSiteLayout.site_xz(tank), center)
		have_world = true
	if not have_world:
		# Catchment twin on the same tag may still carry osm_poly_site — skip.
		return empty
	idx = find_pond_idx_near_world_xz(world, 150.0)
	if idx < 0:
		return empty
	var info2 := get_pond_info(idx)
	var live_tag := str(info2.get("tag", ""))
	return {
		"idx": idx,
		"tag": live_tag,
		"pond_id": str(info2.get("pond_id", "")),
		"label": str(info2.get("label", label)),
		"healed": live_tag != tag and not live_tag.is_empty(),
		"live": true,
	}


## Drop graph pond tanks/catchments whose tags are no longer on the map.
## Heals stale tags first when a tank still sits on a live water body.
## Keeps siphon-wired tanks unless `force`.
func prune_orphan_ponds_from_graph(force: bool = false) -> int:
	var graph := _find_system_graph_view()
	if graph == null:
		return 0
	if graph.has_method("heal_pond_tags_from_map"):
		graph.call("heal_pond_tags_from_map", self)
	if not graph.has_method("prune_orphan_pond_items"):
		return 0
	var live: Dictionary = {}
	for t in live_pond_tags():
		live[t] = true
	var n: int = int(graph.call("prune_orphan_pond_items", live, force))
	if n > 0:
		_notify_options_status(I18n.f("Removed {value}", {"value": UiText.count(n, "stale pond graph node")}), "ok")
	return n


## Import OSM vegetation polygon as a plant/crop bed on the system graph.
## Prefer grass_field / orchard / vineyard; other kinds still allowed if caller asks.
func add_veg_area_plant_to_graph(idx: int) -> bool:
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if not (polys is Array):
		return false
	var info := VegAreaPicker.area_info(polys as Array, idx)
	if not bool(info.get("valid", false)):
		return false
	var kind := str(info.get("kind", ""))
	var area_tag := str(info.get("tag", ""))
	# Grass the player marked (or a mapped lawn) is a lawn / meadow node: it
	# grows, is mown or cut, and gives clippings or hay as biomass.
	var sward_kind := ""
	if _auto_veg_edits != null and _auto_veg_edits.swards.has(area_tag):
		sward_kind = str(_auto_veg_edits.swards[area_tag])
	elif kind == "grass_lawn":
		sward_kind = "lawn"
	# F-054 phase 6: designating a MEADOW as a crop makes it a farmland polygon
	# (the same kind OSM's landuse=farmland gets) and drops its grass.
	if kind == "grass_field" and sward_kind.is_empty():
		_designate_farmland(polys as Array, info)
		kind = "farmland"
		info["kind"] = kind
		info["kind_label"] = VegAreaPicker.kind_label(kind)
	var preferred := kind in ["grass_field", "farmland", "orchard", "vineyard", "park", "grass_lawn"]
	if not preferred and not kind.is_empty():
		# Still allow forest/scrub as canopy beds — label reflects kind.
		pass
	var tag := str(info.get("tag", ""))
	if tag.is_empty():
		return false
	var poly: PackedVector2Array = info.get("points", PackedVector2Array())
	var centroid: Vector2 = info.get("centroid", Vector2.ZERO)
	var area := float(info.get("area_m2", 0.0))
	if area <= 0.0 and poly.size() >= 3:
		area = BuildingBuilder.footprint_area_m2(poly)
	var min_v := poly[0]
	var max_v := poly[0]
	for p in poly:
		min_v.x = minf(min_v.x, p.x)
		min_v.y = minf(min_v.y, p.y)
		max_v.x = maxf(max_v.x, p.x)
		max_v.y = maxf(max_v.y, p.y)
	var graph := _find_system_graph_view()
	if graph == null or not graph.has_method("add_imported_plant"):
		_notify_options_status("System graph unavailable for plant import", "warn")
		return false
	var label := I18n.f("OSM {kind}", {"kind": str(info.get("kind_label", "field")).capitalize()})
	# Phase 10: if the trees standing in this outline are food species, the bed
	# becomes a FOOD FOREST node — a rain-fed perennial crop delivered in a
	# harvest window — instead of the generic annual-crop plant model.
	# F-054 phase 2: FoodStand builds the node's food keys (also for Mark / Plant).
	var food := _food_stand_payload(poly, tag, label) if kind != "farmland" and sward_kind.is_empty() else {}
	_register_food_stand_provider()
	var payload := {
		"osm_tag": tag,
		"label": label,
		"area_m2": maxf(area, 1.0),
		"centroid": centroid,
		"width_m": maxf(max_v.x - min_v.x, 1.0),
		"depth_m": maxf(max_v.y - min_v.y, 1.0),
		"points": poly,
		"veg_kind": kind,
	}
	if not sward_kind.is_empty():
		payload["label"] = GrassSward.node_label(sward_kind)
		payload["sward_specs"] = GrassSward.node_specs(sward_kind, tag, _lat, _veg_style)
	elif kind == "farmland":
		# F-054 phase 6: the ONE registration call for a flat crop field. It
		# supplies the node's label and its field_* specs (add_imported_plant
		# merges them); the crop is the polygon's OSM `crop` tag, else fallow.
		var rec: Variant = (polys as Array)[int(info.get("area_idx", -1))]
		var tg: Variant = (rec as Dictionary).get("tags", {}) if rec is Dictionary else {}
		if _auto_veg_edits != null and _auto_veg_edits.field_crops.has(tag):
			tg = (tg as Dictionary).duplicate() if tg is Dictionary else {}
			(tg as Dictionary)["crop"] = str(_auto_veg_edits.field_crops[tag])
		payload.merge(FieldCrop.payload(info, tg as Dictionary if tg is Dictionary else {},
				{"latitude": _lat, "winter_min_c": _site_winter_min_c()}), true)
	if FoodStand.has_stand(food):
		payload["food_specs"] = food
		payload["label"] = I18n.f("{kind} Food Forest", {"kind": str(info.get("kind_label", "area")).capitalize()})
	var ok: bool = bool(graph.call("add_imported_plant", payload))
	if ok:
		if payload.has("food_specs"):
			_notify_options_status("Added food forest: %s, %.0f kg/yr → system graph"
				% [UiText.count(int(food.get("food_trees", 0)), "tree"), float(food.get("food_kg_per_year", 0.0))], "ok")
			print("TerrainLoader: added food forest '%s' — %d trees, %.0f kg/yr (%.0f kcal/yr), harvest doy %d–%d" % [
				tag, int(food.get("food_trees", 0)), float(food.get("food_kg_per_year", 0.0)),
				float(food.get("food_kcal_per_year", 0.0)),
				int(food.get("harvest_start_doy", 1)), int(food.get("harvest_end_doy", 365))])
		else:
			_notify_options_status(
					I18n.f("Added crop area: {area} m² ({kind}) → system graph", {"area": "%.0f" % area, "kind": kind}), "ok")
			print("TerrainLoader: added OSM veg plant '%s' (%.0f m², %s) to the system graph" % [tag, area, kind])
	return ok


## F-054 phase 6: the player designated this MEADOW as a crop field. Its kind
## becomes farmland now (the live polygon list), the choice is remembered by the
## polygon's centroid tag so an OSM re-fetch relabels it again
## (AutoVegetationGenerator.apply_farmland_designations), and the grass_field
## bulk inside it is deleted. Only grass_field instances INSIDE this one outline
## go: other meadows keep their grass.
func _designate_farmland(polys: Array, info: Dictionary) -> void:
	var idx := int(info.get("area_idx", -1))
	if idx < 0 or idx >= polys.size() or not (polys[idx] is Dictionary):
		return
	var rec: Dictionary = polys[idx]
	rec["kind"] = "farmland"
	if _auto_veg_edits == null:
		_auto_veg_edits = AutoVegetationEdits.create_empty()
	_auto_veg_edits.add_farmland_tag(str(info.get("tag", "")))
	_auto_veg_edits.save(_lat, _lon)
	if _auto_veg_layer == null or not _auto_veg_generated:
		return
	if AutoVegetationGenerator.drop_grass_in_farmland(_auto_veg_layer, [rec]) > 0:
		_rebuild_litter_mask()
		if not _rebuild_auto_vegetation_chunks(info.get("points", PackedVector2Array())):
			_rebuild_auto_vegetation()
	_refresh_field_rows()


# ---------------------------------------------------------------------------
# Lawns and meadows (SwardRuntime + GrassSward)
# ---------------------------------------------------------------------------

var _sward: SwardRuntime = null
var _sward_sig_t := 0.0
var _sward_sig := 0


func sward() -> SwardRuntime:
	return _sward if is_instance_valid(_sward) else null


## Makes the grass renderer (once) under Terrain and retires the old shell
## mats. Style key `grass_renderer: "mats"` keeps the old look.
func _ensure_sward() -> void:
	var old_look := str(_veg_style.get("grass_renderer", "sward")) == "mats"
	VegetationRuntime.sward_draws_grass = not old_look
	# With the old mats the runtime still draws the painted ground covers.
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	if not is_instance_valid(_sward):
		_sward = SwardRuntime.new()
		_sward.name = "Sward"
		terrain.add_child(_sward)
		_sward.setup(Callable(self, "ground_height_at"), Callable(self, "_sward_sources"),
			Callable(self, "_abs_hours_now"))
		_sward.visible = not _veg_hidden
		_sward.set_reach(float(_terrain_config().get("ground_detail_reach", 1.0)))
	_sward_sig = _sward_signature()


## Polled once a second: anything that changes where grass is (painting, a
## marked area, a placed or moved thing, the look) rebuilds it.
func _tick_sward(delta: float) -> void:
	if not is_instance_valid(_sward):
		return
	_sward_sig_t -= delta
	if _sward_sig_t > 0.0:
		return
	_sward_sig_t = 1.0
	var sig := _sward_signature()
	if sig != _sward_sig:
		_sward_sig = sig
		_sward.invalidate()


func _grass_records(species: String) -> Array:
	var out: Array = []
	if _vegetation_layer != null and _vegetation_layer.bulk.get(species) is Array:
		out.append_array(_vegetation_layer.bulk[species])
	if _auto_veg_layer != null and _auto_veg_generated and _terrain_config().show_auto_vegetation \
			and _auto_veg_layer.bulk.get(species) is Array:
		out.append_array(_auto_veg_layer.bulk[species])
	return out


func _sward_signature() -> int:
	var h := 17
	for species in ["grass_lawn", "grass_field"]:
		if _vegetation_layer != null and _vegetation_layer.bulk.get(species) is Array:
			h = h * 31 + (_vegetation_layer.bulk[species] as Array).size()
		if _auto_veg_layer != null and _auto_veg_generated and _auto_veg_layer.bulk.get(species) is Array:
			h = h * 31 + (_auto_veg_layer.bulk[species] as Array).size()
	if _auto_veg_edits != null:
		h = h * 31 + hash(_auto_veg_edits.swards)
	for k in GrassSward.DEFAULTS.keys():
		if _veg_style.has(k):
			h = h * 31 + hash(_veg_style[k])
	h = h * 31 + _buildings_data.size()
	var area_polys: Variant = _auto_veg_data.get("polygons", [])
	if area_polys is Array:
		h = h * 31 + (area_polys as Array).size()
	if _placed_prop_layer != null:
		for item in _placed_prop_layer.props:
			if item is Dictionary:
				var rec: Dictionary = item
				h = h * 31 + hash(Vector3i(roundi(float(rec.get("x", 0.0)) * 4.0), roundi(float(rec.get("z", 0.0)) * 4.0),
					roundi(float(rec.get("yaw", 0.0)) * 10.0) + (1000 if bool(rec.get("packed", false)) else 0)))
	return h & 0x7FFFFFFF


## Areas the player marked as lawn / meadow / hay: [{kind, poly, tag}].
func sward_areas() -> Array:
	var out: Array = []
	if _auto_veg_edits == null or _auto_veg_edits.swards.is_empty():
		return out
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if not (polys is Array):
		return out
	for rec in (polys as Array):
		if not (rec is Dictionary):
			continue
		var pts: Variant = (rec as Dictionary).get("points", PackedVector2Array())
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
			continue
		var tag := AutoVegetationEdits.centroid_tag(pts as PackedVector2Array)
		if _auto_veg_edits.swards.has(tag):
			out.append({"kind": str(_auto_veg_edits.swards[tag]), "poly": pts, "tag": tag})
	return out


## Where grass never grows: buildings, roads, water, placed things.
func _sward_holes() -> Array:
	var roads: Array = (_osm_vectors.get("roads", []) as Array).duplicate()
	roads.append_array(get_festival_roads())
	var holes: Array = VegExclusionBuilder.build_all(_buildings_data, roads, _water_data,
		0.35, 0.25, 0.3, true, true)
	holes.append_array(nav_solid_footprints())
	for hs in house_nav_houses():
		var xf: Transform3D = hs["xf"]
		var doc: Dictionary = hs["doc"]
		var rings: Array = [HouseDoc.footprint(doc)]
		for o in (doc.get("outdoor", []) as Array):
			if o is Dictionary and not (str((o as Dictionary).get("kind", "")) in ["deck"]):
				rings.append(HouseOutdoor.poly_of(o))
		for ring in rings:
			var r: PackedVector2Array = ring
			if r.size() < 3:
				continue
			var world := PackedVector2Array()
			for q in r:
				var w3 := xf * Vector3(q.x, 0.0, q.y)
				world.append(Vector2(w3.x, w3.z))
			holes.append(world)
	return holes


func _sward_sources() -> Dictionary:
	var mats := str(_veg_style.get("grass_renderer", "sward")) == "mats"
	return {
		"records": {} if mats else {"lawn": _grass_records("grass_lawn"), "meadow": _grass_records("grass_field")},
		"areas": [] if mats else sward_areas(),
		"holes": _sward_holes(),
		"covers": ground_covers().sources(),
		"covers_under": _street_covers(),
		"settings": _veg_style,
		"lat": _lat,
	}


# ---------------------------------------------------------------------------
# Painted ground covers (GroundCoverLayer; drawn by the terrain shader from
# SwardRuntime's masks)
# ---------------------------------------------------------------------------

var _ground_cover_layer: GroundCoverLayer = null


func ground_covers() -> GroundCoverLayer:
	if _ground_cover_layer == null:
		_ground_cover_layer = GroundCoverLayer.new()
		_ground_cover_layer.load_from(GroundCoverLayer.path_for(_lat, _lon))
	return _ground_cover_layer


## Lays a ground cover ("gravel", "asphalt" ... GroundCoverLayer.KINDS; "none"
## takes covers away) over an outline in world metres. One undo step.
func paint_ground_cover(poly: PackedVector2Array, kind: String) -> bool:
	if not ground_covers().paint(poly, kind):
		return false
	_ensure_sward()
	if is_instance_valid(_sward):
		var box := Rect2(poly[0], Vector2.ZERO)
		for p in poly:
			box = box.expand(p)
		_sward.invalidate_area(box)
	return true


## Paints (or, with "none", erases) a condition over an outline (the toolbar's
## Condition tool). RuinLayer does the rest: the street and the ground follow.
func paint_ruin_region(poly: PackedVector2Array, preset_id: String) -> bool:
	return ruins().layer.paint_region(poly, RuinModel.region_rec(preset_id))


func can_undo_ruin_region() -> bool:
	return ruins().layer.can_undo_region()


func undo_ruin_region() -> bool:
	return ruins().layer.undo_region()


func can_undo_ground_cover() -> bool:
	return ground_covers().can_undo()


func undo_ground_cover() -> bool:
	if not ground_covers().undo():
		return false
	if is_instance_valid(_sward):
		_sward.invalidate()
	return true


## The painted cover under a point ("" = none).
func ground_cover_at(x: float, z: float) -> String:
	return ground_covers().kind_at(Vector2(x, z))


## How far the grass's and the covers' ground detail reaches before the aerial
## photo takes over (1 = the defaults; SwardRuntime.set_reach).
func ground_detail_reach() -> float:
	return float(_terrain_config().get("ground_detail_reach", 1.0))


func set_ground_detail_reach(v: float) -> void:
	v = clampf(v, 0.4, 2.5)
	_save_terrain_config_value("ground_detail_reach", v)
	if is_instance_valid(_sward):
		_sward.set_reach(v)


## "Snow depth drawn" (Settings -> Terrain): how much of the snow's depth stands on the ground, on roofs and
## on props near the camera, 0 (colour only) to 1. A look; the snow itself is not changed.
func snow_depth_scale() -> float:
	return clampf(float(_terrain_config().get("snow_depth_scale", 1.0)), 0.0, 1.0)


func set_snow_depth_scale(v: float) -> void:
	v = clampf(v, 0.0, 1.0)
	_save_terrain_config_value("snow_depth_scale", v)
	if _snow != null and is_instance_valid(_snow):
		_snow.set_depth_scale(v)


## What covers an OSM vegetation area now: "lawn" | "meadow" | "hay" (grass
## drawn by SwardRuntime), "fallow" or a crop id (a farmed field), "" (as
## mapped).
func area_cover(idx: int) -> String:
	var info := get_veg_area_info(idx)
	if not bool(info.get("valid", false)):
		return ""
	var tag := str(info.get("tag", ""))
	if _auto_veg_edits != null and _auto_veg_edits.swards.has(tag):
		return str(_auto_veg_edits.swards[tag])
	if str(info.get("kind", "")) == "farmland":
		for r in _field_row_records(false):
			if str((r as Dictionary).get("tag", "")) == tag:
				return str((r as Dictionary).get("crop", FieldCrop.FALLOW))
		return FieldCrop.FALLOW
	return ""


## Everything the cover picker offers: [[id, label], ...].
func area_cover_choices() -> Array:
	var out: Array = [["", "As mapped"]]
	for k in GrassSward.KINDS:
		out.append([k, GrassSward.LABELS[k]])
	out.append([FieldCrop.FALLOW, "Fallow field"])
	for id in TerraceField.CROPS.keys():
		if FieldCrop.is_crop(str(id)) and str(id) != FieldCrop.FALLOW:
			out.append([str(id), TerraceField.crop_label(str(id))])
	return out


## Sets what grows on an OSM vegetation area. Grass kinds are drawn by the
## sward renderer; a crop (or fallow) makes the area a farmed field drawn by
## the field rows. A graph node already made for the area follows.
func set_area_cover(idx: int, cover: String) -> bool:
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if not (polys is Array):
		return false
	var info := VegAreaPicker.area_info(polys as Array, idx)
	if not bool(info.get("valid", false)):
		return false
	var tag := str(info.get("tag", ""))
	if tag.is_empty():
		return false
	if _auto_veg_edits == null:
		_auto_veg_edits = AutoVegetationEdits.create_empty()
	var rec: Dictionary = (polys as Array)[idx]
	var is_grass := GrassSward.KINDS.has(cover)
	if is_grass or cover.is_empty():
		if is_grass:
			_auto_veg_edits.swards[tag] = cover
		else:
			_auto_veg_edits.swards.erase(tag)
		_auto_veg_edits.field_crops.erase(tag)
		# A meadow the player had turned into a field goes back to grass.
		if _auto_veg_edits.farmland_tags.has(tag):
			_auto_veg_edits.remove_farmland_tag(tag)
			rec["kind"] = "grass_field"
		_auto_veg_edits.save(_lat, _lon)
	else:
		_auto_veg_edits.swards.erase(tag)
		_auto_veg_edits.field_crops[tag] = cover
		if str(rec.get("kind", "")) != "farmland":
			_designate_farmland(polys as Array, info)
		else:
			_auto_veg_edits.save(_lat, _lon)
	_refresh_field_rows()
	_ensure_sward()
	if is_instance_valid(_sward):
		_sward.invalidate()
	# A node made for this area earlier is made again as what it is now.
	var graph := _find_system_graph_view()
	var model: Variant = graph.get("model") if graph != null else null
	if model != null and model.get("items") is Array:
		for it in model.get("items"):
			if it is Dictionary and str(((it as Dictionary).get("specs", {}) as Dictionary).get("osm_tag", "")) == tag:
				add_veg_area_plant_to_graph(idx)
				break
	return true


## Painted grass as one graph node per kind ("lawn" | "meadow"): its area is
## what the painted records cover. Returns false when there is none.
func add_painted_grass_to_graph(kind: String) -> bool:
	var area := painted_grass_area_m2(kind)
	if area < 1.0:
		return false
	var graph := _find_system_graph_view()
	if graph == null or not graph.has_method("add_imported_plant"):
		return false
	var species := "grass_lawn" if kind == "lawn" else "grass_field"
	var c := Vector2.ZERO
	var n := 0
	if _vegetation_layer != null and _vegetation_layer.bulk.get(species) is Array:
		for r in (_vegetation_layer.bulk[species] as Array):
			c += Vector2(float(r.get("x", 0.0)), float(r.get("z", 0.0)))
			n += 1
	if n > 0:
		c /= float(n)
	var tag := "painted_%s" % kind
	var side := sqrt(area)
	return bool(graph.call("add_imported_plant", {
		"osm_tag": tag, "label": GrassSward.node_label(kind), "area_m2": area, "centroid": c,
		"width_m": side, "depth_m": side, "points": PackedVector2Array(), "veg_kind": species,
		"sward_specs": GrassSward.node_specs(kind, tag, _lat, _veg_style),
	}))


func _graph_has_osm_tag(tag: String) -> bool:
	var graph := _find_system_graph_view()
	var model: Variant = graph.get("model") if graph != null else null
	if model == null or not (model.get("items") is Array):
		return false
	for it in model.get("items"):
		if it is Dictionary and str(((it as Dictionary).get("specs", {}) as Dictionary).get("osm_tag", "")) == tag:
			return true
	return false


## Grass in the world that has no graph node yet (the graph's "In the world"
## drawer): [{id, name, area_m2, pos, kind, idx}]; idx -1 = painted grass.
func grass_not_on_graph() -> Array:
	var out: Array = []
	for kind in ["lawn", "meadow"]:
		var area := painted_grass_area_m2(kind)
		if area >= 4.0 and not _graph_has_osm_tag("painted_%s" % kind):
			out.append({"id": "grass:painted_%s" % kind, "name": "Painted %s" % GrassSward.LABELS[kind].to_lower(),
				"area_m2": area, "pos": Vector2.ZERO, "kind": kind, "idx": -1})
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if _auto_veg_edits != null and polys is Array and not _auto_veg_edits.swards.is_empty():
		for i in (polys as Array).size():
			var info := VegAreaPicker.area_info(polys as Array, i)
			if not bool(info.get("valid", false)):
				continue
			var tag := str(info.get("tag", ""))
			if not _auto_veg_edits.swards.has(tag) or _graph_has_osm_tag(tag):
				continue
			var k := str(_auto_veg_edits.swards[tag])
			out.append({"id": "grass:%s" % tag, "name": str(GrassSward.LABELS.get(k, "Grass")),
				"area_m2": float(info.get("area_m2", 0.0)), "pos": info.get("centroid", Vector2.ZERO),
				"kind": k, "idx": i})
	return out


func add_grass_to_graph(kind: String, idx: int) -> bool:
	return add_painted_grass_to_graph(kind) if idx < 0 else add_veg_area_plant_to_graph(idx)


func painted_grass_area_m2(kind: String) -> float:
	var species := "grass_lawn" if kind == "lawn" else "grass_field"
	if _vegetation_layer == null or not (_vegetation_layer.bulk.get(species) is Array):
		return 0.0
	# Records were laid on a hex grid one mat apart.
	var mat_w := float(_veg_style.get(species + "_card_w", 0.8 if kind == "lawn" else 0.55)) \
		* float(_veg_style.get(species + "_bulk_scale", 1.0))
	var area := 0.0
	for r in (_vegetation_layer.bulk[species] as Array):
		var sc := float(r.get("scale", 1.0))
		area += 0.866 * mat_w * mat_w * sc * sc
	return area


# ---------------------------------------------------------------------------
# Grass patches (V toolbar Select: click a lawn or a meadow)
# ---------------------------------------------------------------------------

## Painted grass records closer than this belong to one patch.
const GRASS_PATCH_LINK_M := 2.4
var _grass_highlight: MeshInstance3D = null


## The painted grass records of one species joined to the one nearest (x, z):
## their indices in the layer's list.
func _grass_patch_indices(species: String, x: float, z: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	if _vegetation_layer == null or not (_vegetation_layer.bulk.get(species) is Array):
		return out
	var arr: Array = _vegetation_layer.bulk[species]
	var cell := GRASS_PATCH_LINK_M
	var grid: Dictionary = {}
	var best := -1
	var best_d := 2.0 * 2.0
	for i in arr.size():
		var r: Dictionary = arr[i]
		var rx := float(r.get("x", 0.0))
		var rz := float(r.get("z", 0.0))
		var key := Vector2i(floori(rx / cell), floori(rz / cell))
		if not grid.has(key):
			grid[key] = PackedInt32Array()
		var bucket: PackedInt32Array = grid[key]
		bucket.append(i)
		grid[key] = bucket
		var d := (rx - x) * (rx - x) + (rz - z) * (rz - z)
		if d < best_d:
			best_d = d
			best = i
	if best < 0:
		return out
	var seen: Dictionary = {best: true}
	var todo := PackedInt32Array([best])
	var link2 := GRASS_PATCH_LINK_M * GRASS_PATCH_LINK_M
	while not todo.is_empty():
		var i := todo[todo.size() - 1]
		todo.remove_at(todo.size() - 1)
		out.append(i)
		var r: Dictionary = arr[i]
		var rx := float(r.get("x", 0.0))
		var rz := float(r.get("z", 0.0))
		var k := Vector2i(floori(rx / cell), floori(rz / cell))
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var kk := Vector2i(k.x + dx, k.y + dz)
				if not grid.has(kk):
					continue
				for j in (grid[kk] as PackedInt32Array):
					if seen.has(j):
						continue
					var q: Dictionary = arr[j]
					var qx := float(q.get("x", 0.0)) - rx
					var qz := float(q.get("z", 0.0)) - rz
					if qx * qx + qz * qz <= link2:
						seen[j] = true
						todo.append(j)
	return out


## The grass under a point: a painted patch ({source "painted", kind, species,
## x, z, count, area_m2, cx, cz}) or a mapped area set to grass ({source
## "area", kind, idx, tag, area_m2, cx, cz}); {} where there is none.
func grass_patch_at(x: float, z: float) -> Dictionary:
	var best: Dictionary = {}
	for pair in [["lawn", "grass_lawn"], ["meadow", "grass_field"]]:
		var species: String = pair[1]
		var idx := _grass_patch_indices(species, x, z)
		if idx.is_empty():
			continue
		var arr: Array = _vegetation_layer.bulk[species]
		var mat_w := float(_veg_style.get(species + "_card_w", 0.8 if pair[0] == "lawn" else 0.55)) \
			* float(_veg_style.get(species + "_bulk_scale", 1.0))
		var area := 0.0
		var c := Vector2.ZERO
		var near := INF
		for i in idx:
			var r: Dictionary = arr[i]
			var sc := float(r.get("scale", 1.0))
			area += 0.866 * mat_w * mat_w * sc * sc
			var rp := Vector2(float(r.get("x", 0.0)), float(r.get("z", 0.0)))
			c += rp
			near = minf(near, rp.distance_to(Vector2(x, z)))
		c /= float(idx.size())
		if best.is_empty() or near < float(best["_near"]):
			best = {"source": "painted", "kind": pair[0], "species": species, "x": x, "z": z,
				"count": idx.size(), "area_m2": area, "cx": c.x, "cz": c.y, "_near": near}
	if not best.is_empty():
		best.erase("_near")
		return best
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if polys is Array and _auto_veg_edits != null:
		for i in (polys as Array).size():
			var rec: Variant = (polys as Array)[i]
			if not (rec is Dictionary):
				continue
			var pts: Variant = (rec as Dictionary).get("points", PackedVector2Array())
			if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
				continue
			if not Geometry2D.is_point_in_polygon(Vector2(x, z), pts):
				continue
			var tag := AutoVegetationEdits.centroid_tag(pts as PackedVector2Array)
			if not _auto_veg_edits.swards.has(tag):
				continue
			var c2 := Vector2.ZERO
			for q in (pts as PackedVector2Array):
				c2 += q
			c2 /= float((pts as PackedVector2Array).size())
			return {"source": "area", "kind": str(_auto_veg_edits.swards[tag]), "idx": i, "tag": tag,
				"x": x, "z": z, "area_m2": VegetationPaint.polygon_area(pts), "cx": c2.x, "cz": c2.y}
	return {}


## What a selected patch may become.
func grass_patch_kinds(desc: Dictionary) -> Array:
	if str(desc.get("source", "")) == "area":
		return GrassSward.KINDS.duplicate()
	return ["lawn", "meadow"]


func _grass_changed() -> void:
	_veg_pick_rev += 1
	if _vegetation_layer != null:
		_vegetation_layer.save(_lat, _lon)
	_ensure_sward()
	if is_instance_valid(_sward):
		_sward.invalidate()


## Makes a selected patch another kind of grass. Returns the patch as it is
## now ({} = nothing changed).
func set_grass_patch_kind(desc: Dictionary, kind: String) -> Dictionary:
	if desc.is_empty() or str(desc.get("kind", "")) == kind or not (kind in grass_patch_kinds(desc)):
		return {}
	if str(desc.get("source", "")) == "area":
		if not set_area_cover(int(desc["idx"]), kind):
			return {}
		return grass_patch_at(float(desc["x"]), float(desc["z"]))
	var from_sp := str(desc["species"])
	var to_sp := "grass_lawn" if kind == "lawn" else "grass_field"
	var idx := _grass_patch_indices(from_sp, float(desc["x"]), float(desc["z"]))
	if idx.is_empty():
		return {}
	var take: Dictionary = {}
	for i in idx:
		take[i] = true
	var arr: Array = _vegetation_layer.bulk[from_sp]
	var kept: Array = []
	var moved: Array = []
	for i in arr.size():
		if take.has(i):
			moved.append(arr[i])
		else:
			kept.append(arr[i])
	_vegetation_layer.bulk[from_sp] = kept
	if not (_vegetation_layer.bulk.get(to_sp) is Array):
		_vegetation_layer.bulk[to_sp] = []
	(_vegetation_layer.bulk[to_sp] as Array).append_array(moved)
	_grass_changed()
	return grass_patch_at(float(desc["x"]), float(desc["z"]))


## Takes a selected patch away (a mapped area goes back to "as mapped").
func delete_grass_patch(desc: Dictionary) -> bool:
	if desc.is_empty():
		return false
	if str(desc.get("source", "")) == "area":
		return set_area_cover(int(desc["idx"]), "")
	var species := str(desc["species"])
	var idx := _grass_patch_indices(species, float(desc["x"]), float(desc["z"]))
	if idx.is_empty():
		return false
	var take: Dictionary = {}
	for i in idx:
		take[i] = true
	var arr: Array = _vegetation_layer.bulk[species]
	var kept: Array = []
	for i in arr.size():
		if not take.has(i):
			kept.append(arr[i])
	_vegetation_layer.bulk[species] = kept
	_grass_changed()
	return true


## Slides a painted patch over the ground. Returns the patch where it is now.
func move_grass_patch(desc: Dictionary, dx: float, dz: float) -> Dictionary:
	if desc.is_empty() or str(desc.get("source", "")) != "painted":
		return {}
	var species := str(desc["species"])
	var idx := _grass_patch_indices(species, float(desc["x"]), float(desc["z"]))
	if idx.is_empty():
		return {}
	var arr: Array = _vegetation_layer.bulk[species]
	for i in idx:
		var r: Dictionary = arr[i]
		r["x"] = float(r.get("x", 0.0)) + dx
		r["z"] = float(r.get("z", 0.0)) + dz
	_grass_changed()
	return grass_patch_at(float(desc["x"]) + dx, float(desc["z"]) + dz)


## The points a patch's outline is drawn from: its edge records, or the
## mapped area's outline walked a metre at a time.
func _grass_patch_outline(desc: Dictionary) -> PackedVector2Array:
	var out := PackedVector2Array()
	if str(desc.get("source", "")) == "area":
		var polys: Variant = _auto_veg_data.get("polygons", [])
		var i := int(desc.get("idx", -1))
		if not (polys is Array) or i < 0 or i >= (polys as Array).size():
			return out
		var pts: PackedVector2Array = ((polys as Array)[i] as Dictionary).get("points", PackedVector2Array())
		for k in pts.size():
			var a := pts[k]
			var b := pts[(k + 1) % pts.size()]
			var n := maxi(1, int(a.distance_to(b) / 1.0))
			for j in n:
				out.append(a.lerp(b, float(j) / float(n)))
		return out
	var species := str(desc.get("species", ""))
	var idx := _grass_patch_indices(species, float(desc["x"]), float(desc["z"]))
	if idx.is_empty():
		return out
	var arr: Array = _vegetation_layer.bulk[species]
	# An edge record has open ground on some side: eight directions are tried.
	var cell := 1.0
	var grid: Dictionary = {}
	for i in idx:
		var r: Dictionary = arr[i]
		grid[Vector2i(floori(float(r.get("x", 0.0)) / cell), floori(float(r.get("z", 0.0)) / cell))] = true
	for i in idx:
		var r: Dictionary = arr[i]
		var p := Vector2(float(r.get("x", 0.0)), float(r.get("z", 0.0)))
		var open := false
		for d in 8:
			var q := p + Vector2.RIGHT.rotated(float(d) * TAU / 8.0) * 1.7
			var k := Vector2i(floori(q.x / cell), floori(q.y / cell))
			var found := false
			for oz in range(-1, 2):
				for ox in range(-1, 2):
					if grid.has(Vector2i(k.x + ox, k.y + oz)):
						found = true
			if not found:
				open = true
				break
		if open:
			out.append(p)
	return out


## Marks a selected patch on the ground (a dotted amber outline). `shift`
## slides the marks (a drag being previewed). {} hides it.
func set_grass_highlight(desc: Dictionary, shift: Vector2 = Vector2.ZERO) -> void:
	if desc.is_empty():
		clear_grass_highlight()
		return
	var pts := _grass_patch_outline(desc)
	if pts.is_empty():
		clear_grass_highlight()
		return
	if _grass_highlight == null or not is_instance_valid(_grass_highlight):
		var terrain := _main.get_node_or_null("Terrain") if _main != null else null
		if terrain == null:
			return
		_grass_highlight = MeshInstance3D.new()
		_grass_highlight.name = "GrassPatchHighlight"
		_grass_highlight.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color(1.0, 0.78, 0.2, 0.95)
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.no_depth_test = true
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		_grass_highlight.material_override = m
		terrain.add_child(_grass_highlight)
	var verts := PackedVector3Array()
	var half := 0.16
	for p0 in pts:
		var p := p0 + shift
		var y := _ground_height_at(p.x, p.y) + 0.14
		var a := Vector3(p.x - half, y, p.y - half)
		var b := Vector3(p.x + half, y, p.y - half)
		var c := Vector3(p.x + half, y, p.y + half)
		var d := Vector3(p.x - half, y, p.y + half)
		verts.append_array(PackedVector3Array([a, b, c, a, c, d]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_grass_highlight.mesh = mesh
	_grass_highlight.global_transform = Transform3D.IDENTITY
	_grass_highlight.visible = true


func clear_grass_highlight() -> void:
	if _grass_highlight != null and is_instance_valid(_grass_highlight):
		_grass_highlight.visible = false


const _FIELD_ROW_RUNTIME := preload("res://core/terrace/field_row_runtime.gd")


## Stalks or haulms for every farmland polygon, plus canopy sheets; wheat,
## barley and rye are clumps in a cereal shader carpet. Fallow draws nothing. Called when the map finishes
## loading and when a meadow is designated a field.
func _refresh_field_rows() -> void:
	if not is_inside_tree():
		return
	var node := get_node_or_null("FieldRows")
	if node == null:
		node = _FIELD_ROW_RUNTIME.new()
		node.name = "FieldRows"
		add_child(node)
	if node.has_method("rebuild"):
		node.call("rebuild", self)


## One record per farmland polygon: the crop on its graph node when that node
## exists, otherwise the polygon's OSM crop tag (fallow when it names nothing).
## `with_ground` false skips the ground heights (FieldRowRuntime's once-a-second
## look only compares crops and counts).
func _field_row_records(with_ground: bool = true) -> Array:
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if not (polys is Array):
		return []
	var by_tag := {}
	var graph := _find_system_graph_view()
	var model: Variant = graph.get("model") if graph != null else null
	if model != null and model.get("items") is Array:
		for it in model.get("items"):
			if not (it is Dictionary):
				continue
			var sp: Dictionary = (it as Dictionary).get("specs", {}) as Dictionary
			if not sp.has("field_id"):
				continue
			var tag := str(sp.get("osm_tag", ""))
			if tag.is_empty():
				continue
			by_tag[tag] = {
				"crop": FieldCrop.crop_of(sp),
				"crop_pct": float(sp.get("crop_pct", -1.0)),
				"field_stage": str(sp.get("field_stage", "")),
			}
	var out: Array = []
	for i in (polys as Array).size():
		var info := VegAreaPicker.area_info(polys as Array, i)
		if not bool(info.get("valid", false)) or str(info.get("kind", "")) != "farmland":
			continue
		var tag := str(info.get("tag", ""))
		var rec: Variant = (polys as Array)[i]
		var tags: Dictionary = (rec as Dictionary).get("tags", {}) if rec is Dictionary else {}
		if _auto_veg_edits != null and _auto_veg_edits.swards.has(tag):
			continue
		var crop := str((by_tag.get(tag, {}) as Dictionary).get("crop", ""))
		if crop.is_empty() and _auto_veg_edits != null and _auto_veg_edits.field_crops.has(tag):
			crop = str(_auto_veg_edits.field_crops[tag])
		if crop.is_empty():
			crop = FieldCrop.crop_for_tags(tags)
		var pct := float((by_tag.get(tag, {}) as Dictionary).get("crop_pct", -1.0))
		var stage := str((by_tag.get(tag, {}) as Dictionary).get("field_stage", ""))
		var poly: PackedVector2Array = info["points"]
		var plan := FieldRowVisual.layout(float(info.get("area_m2", 0.0)), crop)
		var seed := FieldRowVisual.seed_of(tag)
		var pts := FieldRowVisual.scatter(poly, plan, seed)
		var placed: Array = []
		var ground_y := 0.0
		var c: Vector2 = info["centroid"]
		if has_method("ground_height_at"):
			ground_y = float(call("ground_height_at", c.x, c.y))
		if with_ground:
			for p in pts:
				var gy := ground_y
				if has_method("ground_height_at"):
					gy = float(call("ground_height_at", p.x, p.y))
				placed.append({"x": p.x, "y": gy, "z": p.y})
		out.append({
			"tag": tag, "crop": crop, "crop_pct": pct, "field_stage": stage, "n": pts.size(),
			"points": poly, "plan": plan, "seed": seed, "placed": placed,
			"ground_y": ground_y,
		})
	return out


## Food yield of every food-bearing plant inside a polygon, across BOTH veg
## layers — an area fill lands in the auto layer, hand-painted trees in the
## manual one, and the player sees one orchard either way.
func _area_food_summary(poly: PackedVector2Array) -> Dictionary:
	var st := _growth_style()
	var total := VegFoodYield.summarize(
		_auto_veg_layer.bulk if _auto_veg_layer != null else {}, poly, st)
	if _vegetation_layer == null:
		return total
	var manual := VegFoodYield.summarize(_vegetation_layer.bulk, poly, st)
	# Masses add, the dominant species (and so the harvest window) is whichever
	# layer contributes more; `ages` and the litter merge with them.
	return VegFoodYield.merge(total, manual)


## F-054 phase 2: the food-forest keys for the trees standing in `poly` now
## (both veg layers), through FoodStand, the one builder import, Mark and Plant
## share. No food trees: no `food_forest` key, so no node.
func _food_stand_payload(poly: PackedVector2Array, tag: String, label: String) -> Dictionary:
	return FoodStand.payload_from_summary(_area_food_summary(poly), label, tag)


## F-054 phase 2: write the stand's node to the graph (the phase 1 path: the
## same `add_imported_plant` the OSM import calls, so a second call with the
## same tag replaces the node). `planted` / `unplanted` are the plant ids a
## Plant action appended / an undo took away. Returns {ok, trees, kg, planted}.
func _commit_food_stand(info: Dictionary, planted: Array = [], unplanted: Array = []) -> Dictionary:
	var out := {"ok": false, "trees": 0, "kg": 0.0, "reason": ""}
	var kind := str(info.get("kind", ""))
	var tag := str(info.get("tag", ""))
	if kind == "farmland":
		# FieldCrop stays the authority on a flat crop field.
		out["reason"] = "farmland"
		return out
	if tag.is_empty():
		out["reason"] = "no_tag"
		return out
	var poly: PackedVector2Array = info.get("points", PackedVector2Array())
	var fp := _food_stand_payload(poly, tag, I18n.f("{kind} Food Forest",
			{"kind": str(info.get("kind_label", "area")).capitalize()}))
	out["trees"] = int(fp.get("food_trees", 0))
	out["kg"] = float(fp.get("food_kg_per_year", 0.0))
	var graph := _find_system_graph_view()
	if not FoodStand.has_stand(fp):
		# Nothing to settle: no node. An undone Plant also drops its own node.
		if not unplanted.is_empty() and graph != null and graph.has_method("remove_imported_food_stand"):
			graph.call("remove_imported_food_stand", tag)
		out["reason"] = "no_food_trees"
		return out
	if graph == null or not graph.has_method("add_imported_plant"):
		out["reason"] = "no_graph"
		return out
	var area := float(info.get("area_m2", 0.0))
	if area <= 0.0 and poly.size() >= 3:
		area = BuildingBuilder.footprint_area_m2(poly)
	var lo := poly[0]
	var hi := poly[0]
	for p in poly:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	_register_food_stand_provider()
	var payload := {
		"osm_tag": tag,
		"label": str(fp.get("label", "")),
		"area_m2": maxf(area, 1.0),
		"centroid": info.get("centroid", Vector2.ZERO),
		"width_m": maxf(hi.x - lo.x, 1.0),
		"depth_m": maxf(hi.y - lo.y, 1.0),
		"points": poly,
		"veg_kind": kind,
		"food_specs": fp,
		"planted_ids": planted,
		"unplanted_ids": unplanted,
	}
	out["ok"] = bool(graph.call("add_imported_plant", payload))
	return out


## F-054 phase 2, Mark: the trees standing in this area now (both layers) become
## the phase 1 food-forest node. Zero food trees makes no node.
## Returns {ok, trees, kg, reason}.
func mark_food_stand(area_idx: int) -> Dictionary:
	var info := get_veg_area_info(area_idx)
	if not bool(info.get("valid", false)):
		return {"ok": false, "trees": 0, "kg": 0.0, "reason": "invalid"}
	return _commit_food_stand(info)


## Both veg layers' trees within `poly`'s bounds (grass skipped), padded, for the
## Plant action's spacing check.
func _existing_tree_points(poly: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	if poly.size() < 3:
		return out
	var lo := poly[0]
	var hi := poly[0]
	for p in poly:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	var box := Rect2(lo, hi - lo).grow(FoodStand.MIN_GAP_M)
	var bulks: Array = []
	if _vegetation_layer != null:
		bulks.append(_vegetation_layer.bulk)
	if _auto_veg_layer != null and _auto_veg_generated:
		bulks.append(_auto_veg_layer.bulk)
	for bulk in bulks:
		for slot in (bulk as Dictionary):
			if str(slot).begins_with("grass"):
				continue
			var recs: Variant = (bulk as Dictionary)[slot]
			if not (recs is Array):
				continue
			for r in recs as Array:
				if r is Dictionary:
					var pt := Vector2(float((r as Dictionary).get("x", 0.0)), float((r as Dictionary).get("z", 0.0)))
					if box.has_point(pt):
						out.append(pt)
	return out


## True when `species` suits this site's climate envelope. Planting is never
## refused on it; the drawer only warns.
func food_species_allowed_here(species: String) -> bool:
	return VegSpeciesRegistry.species_allowed_at(species, _lat, _site_winter_min_c())


## F-054 phase 2, Plant: seedlings of the catalog food species `species` at
## orchard spacing inside the area (the hand-painted layer, so they persist as
## ordinary records stamped `born_y`), then the same node as Mark. Not gated on
## climate (`climate_ok` says whether to warn). The ids appended are kept on the
## node as `planted_ids` and remembered for undo_food_stand_plant.
## Returns {ok, planted, trees, kg, climate_ok, reason}.
func plant_food_stand(area_idx: int, species: String) -> Dictionary:
	var out := {"ok": false, "planted": 0, "trees": 0, "kg": 0.0, "climate_ok": true, "reason": ""}
	var info := get_veg_area_info(area_idx)
	if not bool(info.get("valid", false)):
		out["reason"] = "invalid"
		return out
	if str(info.get("kind", "")) == "farmland":
		out["reason"] = "farmland"
		return out
	if not VegSpeciesRegistry.is_food_species(species) or _vegetation_layer == null:
		out["reason"] = "not_food"
		return out
	out["climate_ok"] = food_species_allowed_here(species)
	var tag := str(info.get("tag", ""))
	var poly: PackedVector2Array = info.get("points", PackedVector2Array())
	var recs := FoodStand.seedling_records(poly, species, float(_growth_style()[VegetationGrowth.KEY_NOW]),
			tag, _existing_tree_points(poly), _vegetation_layer.remaining_bulk_capacity())
	_vegetation_layer.ensure_species_keys()
	if recs.is_empty() or not _vegetation_layer.ensure_species_key(species):
		out["reason"] = "no_room"
		return out
	var ids: Array = []
	var arr: Array = _vegetation_layer.bulk[species]
	var cap := VegetationLayer.max_bulk_for_species(VegSpeciesCatalog.mesh_family(species))
	for rec in recs:
		if arr.size() >= cap:
			break
		arr.append(rec)
		ids.append(str((rec as Dictionary)["plant_id"]))
	if ids.is_empty():
		out["reason"] = "no_room"
		return out
	_vegetation_layer.save(_lat, _lon)
	_rebuild_vegetation()
	_food_plant_undo[tag] = ids.duplicate()
	var res := _commit_food_stand(info, ids)
	out["ok"] = bool(res["ok"])
	out["planted"] = ids.size()
	out["trees"] = int(res["trees"])
	out["kg"] = float(res["kg"])
	return out


## True when the last Plant on this area can still be undone.
func can_undo_food_stand_plant(area_idx: int) -> bool:
	var tag := str(get_veg_area_info(area_idx).get("tag", ""))
	return not tag.is_empty() and _food_plant_undo.has(tag)


## Undo the last Plant on this area: removes ONLY the records that action
## appended (by plant id; pre-existing trees stay), then re-settles the node
## (dropped when no food trees are left). Returns {ok, removed}.
func undo_food_stand_plant(area_idx: int) -> Dictionary:
	var info := get_veg_area_info(area_idx)
	var tag := str(info.get("tag", ""))
	if not bool(info.get("valid", false)) or not _food_plant_undo.has(tag) or _vegetation_layer == null:
		return {"ok": false, "removed": 0}
	var ids: Array = _food_plant_undo[tag]
	_food_plant_undo.erase(tag)
	var removed := FoodStand.remove_planted(_vegetation_layer.bulk, ids)
	if removed > 0:
		_vegetation_layer.save(_lat, _lon)
		_rebuild_vegetation()
	_commit_food_stand(info, [], ids)
	return {"ok": true, "removed": removed}


## F-054 phase 1: the ONE Callable the flow engine reads at a growth-year
## boundary, `stand_summary(osm_tag) -> Dictionary`: the trees standing inside
## the tagged OSM vegetation area now (the _area_food_summary shape, which
## carries `ages` and `litter_kg_per_year`). {} when the tag is not in this
## map, so a node from another map keeps its stamped figures.
func _food_stand_summary(osm_tag: String) -> Dictionary:
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if osm_tag.is_empty() or not (polys is Array):
		return {}
	for i in (polys as Array).size():
		var info := VegAreaPicker.area_info(polys as Array, i)
		if bool(info.get("valid", false)) and str(info.get("tag", "")) == osm_tag:
			return _area_food_summary(info.get("points", PackedVector2Array()))
	return {}


## Hand the engine the stand provider (idempotent: it replaces the one it has).
func _register_food_stand_provider() -> void:
	var sgv := _find_system_graph_view()
	if sgv == null or not sgv.has_method("resource_flow_engine"):
		return
	var eng: Object = sgv.call("resource_flow_engine")
	if eng != null and eng.has_method("register_food_stand_provider"):
		eng.call("register_food_stand_provider", Callable(self, "_food_stand_summary"))
	if eng != null and eng.has_method("register_fresh_pick_provider"):
		eng.call("register_fresh_pick_provider", Callable(self, "_fresh_pick_progress"))
	if eng != null and eng.has_method("register_crop_preserve_provider"):
		eng.call("register_crop_preserve_provider", Callable(self, "_crop_preserve_progress"))


## F-054 phase 3: the OSM vegetation polygon (world metres) carrying `tag`.
func _veg_area_points(tag: String) -> PackedVector2Array:
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if tag.is_empty() or not (polys is Array):
		return PackedVector2Array()
	for i in (polys as Array).size():
		var info := VegAreaPicker.area_info(polys as Array, i)
		if bool(info.get("valid", false)) and str(info.get("tag", "")) == tag:
			return info.get("points", PackedVector2Array())
	return PackedVector2Array()


## graph node id -> the camp whose crew picks for it (F-054 phase 3).
var _fresh_pick_crew: Dictionary = {}


## F-054 phase 3: THE ONE place the harvest chore meets the chore board (the
## `register_fresh_pick_provider` Callable; FoodHarvest has the pure half). One
## outdoor chore per food forest / field, keyed `fresh|<node id>`, worked in a
## line down the polygon (NpcRowWork), the TerraceRuntime._service_farm pattern.
## `req.want` false takes it off the board. Returns the chore's progress, or -1
## when no camp with people can take it.
func _fresh_pick_progress(req: Dictionary) -> float:
	var nid := str(req.get("iid", ""))
	var key := FoodHarvest.chore_key(nid)
	var sgv := _find_system_graph_view()
	var bridge: Object = sgv.call("npc_population_bridge") \
			if sgv != null and sgv.has_method("npc_population_bridge") else null
	var camp := str(_fresh_pick_crew.get(nid, ""))
	var board: Object = bridge.call("chore_board_for", camp) if bridge != null and not camp.is_empty() else null
	if not bool(req.get("want", false)):
		var gone: Dictionary = board.call("find_by_key", key) if board != null else {}
		if not gone.is_empty():
			board.call("remove_chore", str(gone["id"]))
		if bridge != null and not camp.is_empty():
			bridge.call("pin_for_work", camp, key, false)
		_fresh_pick_crew.erase(nid)
		return -1.0
	var poly := _veg_area_points(str(req.get("tag", "")))
	if bridge == null or poly.size() < 3:
		return -1.0
	var line := FoodHarvest.spine_for(poly)
	if board == null:
		camp = str(bridge.call("nearest_crew_habitat", (line["spine"] as Array)[0]))
		board = bridge.call("chore_board_for", camp) if not camp.is_empty() else null
		if board == null:
			return -1.0
		_fresh_pick_crew[nid] = camp
	var base := float(req.get("base_kg", 0.0))
	var chore: Dictionary = board.call("find_by_key", key)
	if not chore.is_empty() and FoodHarvest.chore_is_stale(chore, base):
		board.call("remove_chore", str(chore["id"]))
		chore = {}
	if chore.is_empty():
		var mid: Vector2 = NpcRowWork.along(line["spine"], 0.5)["pos"]
		var cid := str(board.call("add_chore", FoodHarvest.chore_label(str(req.get("what", ""))),
			float(req.get("hours", FoodHarvest.MIN_HOURS)), {"repeat": "once",
			"window": {"start_h": 6.5, "end_h": 18.5}, "exposure": NpcWeatherGate.EXPOSURE_OUTDOOR,
			"target": {"kind": "pos", "x": mid.x, "z": mid.y}, "chore_key": key}))
		if cid.is_empty():
			return -1.0
		board.call("update_chore", cid, {"row_spine": line["spine"], "row_half_w": float(line["half_w"]),
			"pose": "dig", "fresh_base": base})
		bridge.call("pin_for_work", camp, key, bool(bridge.call("needs_pin_to_work", camp)))
		chore = board.call("find", cid)
	return FoodHarvest.chore_progress(chore)


## graph node id -> camp posting a preserve chore (F-054 slice 4).
var _crop_preserve_crew: Dictionary = {}


## F-054 slice 4: THE ONE place the preserve chore meets the board
## (`register_crop_preserve_progress` Callable). One outdoor chore per Crop
## Preserve node at its site plan position.
func _crop_preserve_progress(req: Dictionary) -> float:
	var nid := str(req.get("iid", ""))
	var key := FoodPreserve.chore_key(nid)
	var sgv := _find_system_graph_view()
	var bridge: Object = sgv.call("npc_population_bridge") \
			if sgv != null and sgv.has_method("npc_population_bridge") else null
	var camp := str(_crop_preserve_crew.get(nid, ""))
	var board: Object = bridge.call("chore_board_for", camp) if bridge != null and not camp.is_empty() else null
	if not bool(req.get("want", false)):
		var gone: Dictionary = board.call("find_by_key", key) if board != null else {}
		if not gone.is_empty():
			board.call("remove_chore", str(gone["id"]))
		if bridge != null and not camp.is_empty():
			bridge.call("pin_for_work", camp, key, false)
		_crop_preserve_crew.erase(nid)
		return -1.0
	var item: Dictionary = {}
	if sgv != null and sgv.get("model") != null:
		var model: Variant = sgv.get("model")
		if model != null and model.has_method("get_item"):
			item = model.call("get_item", nid)
	var wx := 0.0
	var wz := 0.0
	var soi := get_node_or_null("/root/SoiService")
	if not item.is_empty() and GraphSiteLayout.has_site_coords(item) and soi != null \
			and soi.has_method("world_center"):
		var center: Vector3 = soi.call("world_center") as Vector3
		var world := GraphSiteLayout.site_to_world_xz(GraphSiteLayout.site_xz(item), center)
		wx = world.x
		wz = world.y
	if bridge == null:
		return -1.0
	if board == null:
		camp = str(bridge.call("nearest_crew_habitat", Vector2(wx, wz)))
		board = bridge.call("chore_board_for", camp) if not camp.is_empty() else null
		if board == null:
			return -1.0
		_crop_preserve_crew[nid] = camp
	var species := str(req.get("species", ""))
	var base := float(req.get("base_kg", 0.0))
	var lot_rows: Array = req.get("lots", []) as Array
	var chore: Dictionary = board.call("find_by_key", key)
	if not chore.is_empty():
		if FoodPreserve.chore_lot_gone(chore, lot_rows, species):
			board.call("remove_chore", str(chore["id"]))
			chore = {}
		elif absf(float(chore.get("preserve_base", -1.0)) - base) > 1.0e-6:
			board.call("remove_chore", str(chore["id"]))
			chore = {}
	if chore.is_empty():
		var cid := str(board.call("add_chore", FoodPreserve.chore_label(str(req.get("what", ""))),
			float(req.get("hours", FoodPreserve.MIN_HOURS)), {"repeat": "once",
			"window": {"start_h": 6.5, "end_h": 18.5}, "exposure": NpcWeatherGate.EXPOSURE_OUTDOOR,
			"target": {"kind": "pos", "x": wx, "z": wz}, "chore_key": key}))
		if cid.is_empty():
			return -1.0
		board.call("update_chore", cid, {"pose": "dig", "preserve_base": base,
			"preserve_species": species})
		bridge.call("pin_for_work", camp, key, bool(bridge.call("needs_pin_to_work", camp)))
		chore = board.call("find", cid)
	return FoodHarvest.chore_progress(chore)


## Highlight roof / veg by osm_tag for graph ↔ world selection sync.
func highlight_building_by_tag(tag: String) -> bool:
	if tag.is_empty():
		return false
	for i in _buildings_data.size():
		if not (_buildings_data[i] is Dictionary):
			continue
		var pts: Variant = (_buildings_data[i] as Dictionary).get("points", PackedVector2Array())
		if not (pts is PackedVector2Array):
			continue
		if BuildingBuilder.building_tag(pts) == tag:
			var idx := int((_buildings_data[i] as Dictionary).get("idx", i))
			set_building_focus_idx(idx)
			return true
	return false


func highlight_veg_by_tag(tag: String) -> bool:
	if tag.is_empty():
		return false
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if not (polys is Array):
		return false
	for i in (polys as Array).size():
		var info := VegAreaPicker.area_info(polys as Array, i)
		if str(info.get("tag", "")) == tag:
			set_veg_focus_idx(i)
			return true
	return false


func clear_graph_osm_area_highlight() -> void:
	set_building_focus_idx(-1)
	set_veg_focus_idx(-1)


func _find_system_graph_view() -> Node:
	if _main == null:
		return null
	var sgv := ServiceLocator.graph()
	if sgv == null:
		sgv = get_tree().root.find_child("SystemGraphView", true, false)
	return sgv


## All placed-prop records (the layer's live array — treat as read-only).
## Used by CampManifest's packing sweep (PACKING_PLAN.md Phase 2).
## The living vehicles standing in each painted camp: {camp area id:
## {count, usd (their running cost: SiteCost), names}}.
func vehicles_by_camp() -> Dictionary:
	var out := {}
	if not _camp_layer_ready():
		return out
	for r in placed_prop_records():
		var rec: Dictionary = r
		if not VehicleBuilder.handles(str(rec.get("model_id", ""))):
			continue
		var cid := camp_area_at(Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0))))
		if cid.is_empty():
			continue
		var e: Dictionary = out.get(cid, {"count": 0, "usd": 0.0, "names": [], "ids": [], "pos": []})
		e["count"] = int(e["count"]) + 1
		e["usd"] = float(e["usd"]) + float(SiteCost.running_for_record(rec).get("usd", 0.0))
		(e["names"] as Array).append(str(VehicleBuilder.spec_for_record(rec).get("name", "vehicle")))
		(e["ids"] as Array).append(str(rec.get("id", "")))
		(e["pos"] as Array).append(Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0))))
		out[cid] = e
	return out


## The painted camp a festival lot key points at ("camp:<id>" or a lot id).
func camp_area_for_lot(lot_id: String) -> String:
	if lot_id.begins_with("camp:"):
		return lot_id.substr(5)
	if not _placement_ready():
		return ""
	for raw in placement.lots:
		if str((raw as Dictionary).get("lot_id", "")) == lot_id:
			return str((raw as Dictionary).get("camp_area_id", ""))
	return ""


func placed_prop_records() -> Array:
	if _placed_prop_layer == null:
		return []
	return _placed_prop_layer.props


func clear_graph_scene_highlight() -> void:
	if _scene_graph_highlight != null and is_instance_valid(_scene_graph_highlight):
		if _scene_graph_highlight.has_method("set_graph_highlight"):
			_scene_graph_highlight.call("set_graph_highlight", false)
	_scene_graph_highlight = null


func highlight_scene_node_for_graph(node: Node) -> void:
	clear_graph_scene_highlight()
	if node == null:
		return
	if node is PlacedProp:
		_scene_graph_highlight = node as Node3D
		(node as PlacedProp).set_graph_highlight(true)
		return
	var cur: Node = node
	while cur != null:
		if cur is PlacedProp:
			_scene_graph_highlight = cur as Node3D
			(cur as PlacedProp).set_graph_highlight(true)
			return
		cur = cur.get_parent()


func pick_solar_array_at_world(x: float, z: float) -> Dictionary:
	var p := Vector2(x, z)
	var best := -1
	var best_area := INF
	for i in _solar_arrays.size():
		var poly: PackedVector2Array = _solar_arrays[i].get("poly", PackedVector2Array())
		if poly.size() < 3 or not Geometry2D.is_point_in_polygon(p, poly):
			continue
		var area := _poly_area(poly)
		if area < best_area:
			best_area = area
			best = i
	if best < 0:
		return {"valid": false}
	return {"valid": true, "array_idx": best}


func _poly_area(poly: PackedVector2Array) -> float:
	var a := 0.0
	var n := poly.size()
	for i in n:
		var p0 := poly[i]
		var p1 := poly[(i + 1) % n]
		a += p0.x * p1.y - p1.x * p0.y
	return absf(a) * 0.5


func get_solar_array_focus_idx() -> int:
	return _solar_focus_idx


## Set (or clear with -1) the crosshair-focused array. Draws a red footprint overlay
## for arrays not yet added; clears it otherwise.
func set_solar_array_focus_idx(idx: int) -> void:
	if idx == _solar_focus_idx:
		return
	_solar_focus_idx = idx
	if idx < 0 or idx >= _solar_arrays.size() or bool(_solar_arrays[idx].get("added", false)):
		_clear_solar_highlight()
		return
	_draw_solar_highlight(idx)


func is_solar_array_added(idx: int) -> bool:
	if idx < 0 or idx >= _solar_arrays.size():
		return false
	return bool(_solar_arrays[idx].get("added", false))


## UI-facing summary for the crosshair prompt.
func get_solar_array_info(idx: int) -> Dictionary:
	if idx < 0 or idx >= _solar_arrays.size():
		return {}
	var rec: Dictionary = _solar_arrays[idx]
	var count := int(rec.get("panel_count", 0))
	return {
		"panel_count": count,
		"capacity_kw": float(count) * float(rec.get("watts", SolarArrayBuilder.PANEL_WATTS)) / 1000.0,
		"added": bool(rec.get("added", false)),
		"watts": float(rec.get("watts", SolarArrayBuilder.PANEL_WATTS)),
		"drawn_count": int(rec.get("drawn_count", count)),
		"on_roof": bool(rec.get("on_roof", false)),
		"tilt": float(rec.get("tilt", 0.0)),
		"azimuth": float(rec.get("azimuth", 180.0)),
		"tag": str(rec.get("tag", "")),
	}


func solar_array_index_of_tag(tag: String) -> int:
	for i in _solar_arrays.size():
		if str(_solar_arrays[i].get("tag", "")) == tag:
			return i
	return -1


## The window for an array's real numbers (panels, watts each), and the way
## onto the system graph. Null on a scene with no main.
func open_solar_array_window(idx: int) -> Node:
	if _main == null or idx < 0 or idx >= _solar_arrays.size():
		return null
	var host := _main.get_node_or_null("UILayer")
	return (load("res://scenes/ui/solar_array_window.gd") as GDScript).call("open", host if host != null else _main, self, idx)


## Add the targeted array to the system graph as one compound array node and fold
## its capacity into SolarUI. Idempotent per array (keyed by tag). Recomputes
## panel count from the footprint + configured module dimensions before import.
func add_solar_array_to_graph(idx: int, opts: Dictionary = {}) -> bool:
	if idx < 0 or idx >= _solar_arrays.size():
		return false
	var rec: Dictionary = _solar_arrays[idx]
	if bool(rec.get("added", false)):
		return false
	var poly: PackedVector2Array = rec.get("poly", PackedVector2Array())
	var tilt := float(rec.get("tilt", SolarArrayBuilder.default_tilt_deg(_lat)))
	var panel_spec := SolarArrayBuilder.resolve_panel_spec({
		"panel_w_m": float(opts.get("panel_w_m", rec.get("panel_w_m", SolarArrayBuilder.PANEL_W))),
		"panel_h_m": float(opts.get("panel_h_m", rec.get("panel_h_m", SolarArrayBuilder.PANEL_H))),
		"panel_watts": float(opts.get("watts", rec.get("watts", SolarArrayBuilder.PANEL_WATTS))),
		"gap_x_m": float(opts.get("gap_x_m", rec.get("gap_x_m", SolarArrayBuilder.GAP_X))),
		"row_gap_m": float(opts.get("row_gap_m", rec.get("row_gap_m", SolarArrayBuilder.ROW_GAP))),
		"voc": float(opts.get("voc", rec.get("voc", SolarArrayBuilder.PANEL_VOC))),
	})
	var count := int(rec.get("panel_count", 0))
	if poly.size() >= 3 and not bool(rec.get("on_roof", false)) and not bool(rec.get("count_set", false)):
		count = SolarArrayBuilder.count_panels_for_footprint(poly, tilt, panel_spec)
		rec["panel_count"] = count
		rec["watts"] = float(panel_spec["panel_watts"])
		rec["panel_w_m"] = float(panel_spec["panel_w_m"])
		rec["panel_h_m"] = float(panel_spec["panel_h_m"])
	if count <= 0:
		return false
	var watts := float(panel_spec["panel_watts"])
	var tag := str(rec.get("tag", ""))
	rec["added"] = true
	_added_solar_tags[tag] = {"count": count, "watts": watts}
	var feed_opts := {
		"panel_w_m": float(panel_spec["panel_w_m"]),
		"panel_h_m": float(panel_spec["panel_h_m"]),
		"gap_x_m": float(panel_spec["gap_x_m"]),
		"row_gap_m": float(panel_spec["row_gap_m"]),
		"voc": float(panel_spec["voc"]),
		"vmp": float(panel_spec["vmp"]),
		"isc": float(panel_spec["isc"]),
		"imp": float(panel_spec["imp"]),
		"tilt_deg": tilt,
		"mount_style": str(opts.get("mount_style", rec.get("mount_style", SolarArrayBuilder.MOUNT_ROOF))),
		"footprint_xz": poly,
		"auto_wire": bool(opts.get("auto_wire", true)),
		"show_picker": bool(opts.get("show_picker", true)),
	}
	if opts.has("controller_id"):
		feed_opts["controller_id"] = str(opts["controller_id"])
	if bool(rec.get("on_roof", false)):
		# the roof it lies on decides where it faces
		feed_opts["azimuth_deg"] = float(rec.get("roof_azimuth", 180.0))
	_feed_solar_graph(count, watts, "OSM Solar", tag, feed_opts)
	_refresh_added_solar_total()
	if idx == _solar_focus_idx:
		_clear_solar_highlight()
	var kw := float(count) * watts / 1000.0
	_notify_options_status(I18n.f("Added solar array: {value}, {kw} kW → system graph", {"value": UiText.count(count, "panel"), "kw": "%.2f" % kw}), "ok")
	print("TerrainLoader: added OSM solar array '%s' (%d panels, %.2f kW) to the system graph" % [tag, count, kw])
	return true


## Arrays whose centroid lies inside the current SoI and are not yet graph-imported.
## Returns [{idx, tag, panel_count, watts, centroid}].
func list_soi_solar_arrays_pending() -> Array:
	var out: Array = []
	var soi := get_node_or_null("/root/SoiService")
	for i in _solar_arrays.size():
		var rec: Dictionary = _solar_arrays[i]
		if bool(rec.get("added", false)):
			continue
		var poly: PackedVector2Array = rec.get("poly", PackedVector2Array())
		if poly.size() < 3:
			continue
		var c := SolarArrayBuilder.centroid(poly)
		if soi != null and soi.has_method("contains_xz") \
				and not bool(soi.call("contains_xz", c.x, c.y)):
			continue
		out.append({
			"idx": i,
			"tag": str(rec.get("tag", "")),
			"panel_count": int(rec.get("panel_count", 0)),
			"watts": float(rec.get("watts", SolarArrayBuilder.PANEL_WATTS)),
			"centroid": c,
		})
	return out


## Import every pending SoI solar array into the graph. Returns how many arrays added.
## Bulk import auto-wires without a per-array picker dialog.
func add_all_soi_solar_arrays_to_graph() -> int:
	var pending := list_soi_solar_arrays_pending()
	var n := 0
	for entry in pending:
		if add_solar_array_to_graph(int(entry.get("idx", -1)), {
			"show_picker": false,
			"auto_wire": true,
		}):
			n += 1
	if n > 0:
		_notify_options_status(I18n.f("Added {value} inside the SoI to the system graph", {"value": UiText.count(n, "OSM solar array")}), "ok")
	return n


## Feed SolarUI the accumulated panel total across every array the player has added.
func _refresh_added_solar_total() -> void:
	var total := 0
	var tilt := SolarArrayBuilder.default_tilt_deg(_lat)
	var azimuth := SolarArrayBuilder.default_azimuth_deg(_lat)
	for tag in _added_solar_tags:
		total += int((_added_solar_tags[tag] as Dictionary).get("count", 0))
	if total <= 0:
		return
	_feed_solar_ui(total, SolarArrayBuilder.PANEL_WATTS, tilt, azimuth)


func _draw_solar_highlight(idx: int, tint: Color = Color(1.0, 0.12, 0.12, 0.5)) -> void:
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null:
		return
	var rec: Dictionary = _solar_arrays[idx]
	var poly: PackedVector2Array = rec.get("poly", PackedVector2Array())
	if poly.size() < 3:
		return
	if _solar_highlight == null:
		_solar_highlight = MeshInstance3D.new()
		_solar_highlight.name = "SolarArrayHighlight"
		terrain.add_child(_solar_highlight)
	var mat := _solar_highlight.material_override as StandardMaterial3D
	if mat == null:
		mat = StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_solar_highlight.material_override = mat
	mat.albedo_color = tint
	# Sit the red overlay just above the panels (roof arrays float above the ground).
	var c := SolarArrayBuilder.centroid(poly)
	var ground := _ground_height_at(c.x, c.y)
	var lift := maxf(float(rec.get("base_y", ground)) - ground, 0.0) + 0.6
	var footing := _highlight_footing_grid(false)
	_solar_highlight.mesh = TerrainBuilder.build_polygon_highlight(
		poly, footing["grid"], footing["res"], footing["extent"], _built_center_elev, lift)
	_solar_highlight.visible = true


func _clear_solar_highlight() -> void:
	if _solar_highlight != null:
		_solar_highlight.visible = false


## ---------------------------------------------------------------------------
## Service callbacks
## ---------------------------------------------------------------------------

func _on_elevation_ready(key: String, grid: PackedFloat32Array, cols: int, rows: int,
		tag: String = "base") -> void:
	if not _result_is_current(key, _detail_half_extent if tag == "detail" else _half_extent, tag + " DEM"):
		return
	if tag == "detail":
		_hand_detail_to_snow(grid, cols, rows)
		# Resample the detail DEM to the mesh/collision resolution UP FRONT so that
		# footing queries (vegetation + building grounding) sample the EXACT surface
		# the player sees and collides with. The visible DetailGround mesh and its
		# HeightMapShape3D collider are built at DETAIL_MESH_RES (256²); sampling a
		# finer 512² DEM for footing left trees/buildings floating above (or sunk
		# below) that mesh on any slope. One source grid → one surface everywhere.
		if cols > DETAIL_MESH_RES or rows > DETAIL_MESH_RES:
			grid = TerrainBuilder.resample(grid, cols, rows, DETAIL_MESH_RES)
			cols = DETAIL_MESH_RES
			rows = DETAIL_MESH_RES
		_detail_elev_grid = grid
		_detail_elev_cols = cols
		_detail_elev_rows = rows
		_detail_elev_done = true
		_detail_elev_resolved = true
		_load_progress_mark_done("detail_dem")
		print("TerrainLoader: detail DEM ready (%d×%d, %.0f m square)" % [
			_detail_elev_cols, _detail_elev_rows, _detail_extent_m()])
		_log_load_mem("detail DEM ready")
		if _load_sequence_active:
			if _phase_waiting and _phase_key == "elev:detail":
				_phase_resolve("elev:detail", true)
			elif _built:
				_late_detail_dem = true
			return
		_rebuild_heightfield_staggered(false)
		_queue_auto_veg_generate(false)
		_check_load_complete()
		if _built:
			_finish_refresh("dem")
		return
	_elev_grid = grid
	_elev_cols = cols
	_elev_rows = rows
	_elev_done = true
	_load_progress_mark_done("base_dem")
	if _load_sequence_active:
		if _phase_waiting and _phase_key == "elev:base":
			_phase_resolve("elev:base", true)
		elif _built:
			_late_base_dem = true
		return
	if _built:
		_apply_base_dem_refresh()
		if _refresh_pending.has("dem"):
			var es_svc := get_node_or_null("/root/ElevationService")
			if es_svc != null:
				_request_detail_dem(es_svc, true)
		return
	_try_build()


func _on_elevation_failed(reason: String, tag: String = "base") -> void:
	if tag == "detail":
		push_warning("TerrainLoader: detail elevation failed (%s) — keeping base DEM" % reason)
		_detail_elev_resolved = true
		_load_progress_mark_done("detail_dem")
		if _load_sequence_active:
			_phase_resolve("elev:detail", false)
			return
		_queue_auto_veg_generate(false)
		_check_load_complete()
		if _built:
			_abort_refresh("dem", reason)
		return
	if _load_sequence_active:
		_base_elev_fail_reason = reason
		_phase_resolve("elev:base", false)
		return
	if _built:
		_abort_refresh("dem", reason)
		return
	push_warning("TerrainLoader: elevation fetch failed (%s) — using flat fallback" % reason)
	_apply_elevation_fallback("base", reason)
	_try_build()


func _on_elevation_progress(done: int, total: int) -> void:
	if not _load_ui_active or _load_progress == null:
		return
	var ratio := float(done) / float(maxi(total, 1))
	if not _elev_done:
		_load_progress.set_partial("base_dem", ratio)
	elif not _detail_elev_resolved:
		_load_progress.set_partial("detail_dem", ratio)
	_update_load_ui(I18n.f("Elevation {done}/{total}", {"done": "%d" % done, "total": "%d" % total}))
	if done == 1 or done == total or done % 8 == 0:
		_log_load_mem(I18n.f("dem {done}/{total}", {"done": "%d" % done, "total": "%d" % total}))


## True when a fetch result is for THIS load's site and square. ImageryService
## and ElevationService are autoloads: a result requested by the previous load
## (another size, another map) used to be taken as this load's own, draping an
## old-size photo over the new terrain — the hi-res patch "not lining up".
func _result_is_current(key: String, half_m: float, what: String) -> bool:
	if TerrainExtents.key_matches(key, _lat, _lon, half_m):
		return true
	print("TerrainLoader: ignoring a stale %s result (%s) — not this load's %s square" % [
		what, key, TerrainExtents.format_side(TerrainExtents.side_from_half(half_m))])
	return false


func _imagery_half_for_tag(tag: String) -> float:
	match tag:
		"hyper":
			return _hyper_half_m
		"site":
			return _site_half_m
		"detail":
			return _detail_half_extent
	return _half_extent


func _on_imagery_ready(key: String, texture: ImageTexture, tag: String) -> void:
	if tag.begins_with(ClimelapseZoomStage.IMAGERY_TAG):
		return   # a video's opening zoom asked for its own ground photos
	if not _result_is_current(key, _imagery_half_for_tag(tag), tag + " imagery"):
		return
	if _imagery_tag_key.has(tag) and str(_imagery_tag_key[tag]) != key:
		print("TerrainLoader: ignoring a late %s imagery result (%s) — %s was asked for since" % [
			tag, key, str(_imagery_tag_key[tag]) if not str(_imagery_tag_key[tag]).is_empty() else "no layer"])
		return
	if tag == "hyper":
		_hyper_drape = texture
		_hyper_drape_half = _hyper_half_m
		_imagery_tag_shown["hyper"] = _imagery_tag_tier.get("hyper", -1)
		_log_load_mem("hyper img ready")
		print("TerrainLoader: hyper roof ortho ready (%.0f m square)" % (_hyper_half_m * 2.0))
		_apply_building_textures()
		_apply_hyper_to_terrain()
		_maybe_request_ai_hero()
		_request_site_imagery()
		return
	if tag == "site":
		_site_drape = texture
		_site_drape_half = _site_half_m
		_imagery_tag_shown["site"] = _imagery_tag_tier.get("site", -1)
		_log_load_mem("site img ready")
		var svc := get_node_or_null("/root/ImageryService")
		print("TerrainLoader: site patch ready (%.0f m square) — %s" % [_site_half_m * 2.0,
			str(svc.call("attribution_for", "site")) if svc != null else ""])
		_apply_site_to_terrain()
		return
	if tag == "detail":
		_log_load_mem("detail img ready")
		_detail_drape = texture
		_imagery_tag_shown["detail"] = _imagery_tag_tier.get("detail", -1)
		if _load_sequence_active:
			_phase_resolve("img:detail", true)
			if _built:
				_apply_detail()
			return
		_resolve_detail_imagery()
		_apply_detail()
		_log_load_mem("detail applied")
		_request_hyper_imagery()
		if _built:
			_finish_refresh("imagery")
		return
	_drape = texture
	_img_done = true
	_load_progress_mark_done("base_img")
	if _load_sequence_active:
		_phase_resolve("img:base", true)
		return
	if _built:
		_apply_drape_materials()
		if _refresh_pending.has("imagery"):
			var img_svc := get_node_or_null("/root/ImageryService")
			if img_svc != null:
				_request_detail_imagery(-1, true)
		return
	_img_done = true
	_try_build()


func _on_imagery_failed(reason: String, tag: String) -> void:
	if tag.begins_with(ClimelapseZoomStage.IMAGERY_TAG):
		return
	if tag in ["detail", "hyper", "site"] and _imagery_saved_fallback(tag):
		return
	if tag == "hyper":
		_hyper_half_m = _hyper_drape_half
		push_warning("TerrainLoader: hyper roof ortho failed (%s) — roofs use detail/procedural" % reason)
		_request_site_imagery()
		return
	if tag == "site":
		_site_half_m = _site_drape_half
		push_warning("TerrainLoader: native site patch failed (%s) — hyper drape only" % reason)
		return
	if tag == "detail":
		if _detail_img_retry_zoom < 0:
			_detail_img_retry_zoom = DETAIL_MAX_ZOOM - 1
			var img_retry := get_node_or_null("/root/ImageryService")
			if img_retry != null and _detail_img_retry_zoom >= 15:
				push_warning("TerrainLoader: detail imagery failed (%s) — retrying at z%d" % [
					reason, _detail_img_retry_zoom])
				var hist_r := _history_chain()
				_imagery_tag_key["detail"] = _IMAGERY_SERVICE.layer_key(_lat, _lon, _detail_half_extent,
					_detail_target_px(), _detail_img_retry_zoom, hist_r)
				img_retry.request_imagery(_lat, _lon, _detail_half_extent,
					_detail_target_px(), "detail", _detail_img_retry_zoom, false, hist_r)
				return
		push_warning("TerrainLoader: detail imagery failed (%s) — base drape only" % reason)
		if _load_sequence_active:
			_phase_resolve("img:detail", false)
			return
		_resolve_detail_imagery()
		_check_load_complete()
		if _built:
			_abort_refresh("imagery", reason)
		return
	if _load_sequence_active:
		_phase_resolve("img:base", false)
		return
	push_warning("TerrainLoader: imagery fetch failed (%s) — using neutral drape" % reason)
	_apply_imagery_fallback("base")
	_try_build()


func _on_imagery_progress(done: int, total: int) -> void:
	if not _load_ui_active or _load_progress == null:
		return
	var ratio := float(done) / float(maxi(total, 1))
	if not _img_done:
		_load_progress.set_partial("base_img", ratio)
	elif not _detail_img_resolved:
		_load_progress.set_partial("detail_img", ratio)
	_update_load_ui(I18n.f("Imagery tiles {done}/{total}", {"done": "%d" % done, "total": "%d" % total}))
	if done == 1 or done == total or done % 8 == 0:
		_log_load_mem(I18n.f("img tile {done}/{total}", {"done": "%d" % done, "total": "%d" % total}))


func _on_buildings_progress(message: String) -> void:
	_load_hint = message
	_update_load_ui()


func _on_vegetation_progress(message: String) -> void:
	_load_hint = message
	_update_load_ui()


## Queue the hyper roof-ortho fetch (rides ImageryService's serialized queue, so
## it never races the base/detail layers; result lands in _on_imagery_ready).
func _request_hyper_imagery(tier: int = -1) -> void:
	var img := get_node_or_null("/root/ImageryService")
	if img == null:
		return
	var t := tier if tier >= 0 else _tier_for_tag("hyper")
	_imagery_tag_tier["hyper"] = t
	var bypass := (_force_refetch or not TerrainCacheSettings.cache_enabled()) and tier < 0
	_hyper_half_m = _hyper_half_extent(t)
	var chain := ImagerySources.chain_for(_lat, _lon, _imagery_sharp)
	var hist := _history_chain()
	if not hist.is_empty():
		chain = hist
	_imagery_tag_key["hyper"] = _IMAGERY_SERVICE.layer_key(_lat, _lon, _hyper_half_m,
		_hyper_target_px(t), HYPER_MAX_ZOOM, chain)
	img.request_imagery(_lat, _lon, _hyper_half_m, _hyper_target_px(t),
		"hyper", HYPER_MAX_ZOOM, bypass, chain)


## Half-extent (m) the site patch is fetched at: the tier's (or the config
## override), shrunk so the native zoom fits SITE_TARGET_PX. 0 = off.
func _site_half_extent(tier: int = -1) -> float:
	var l := TerrainImageryPlan.layer("site", tier if tier >= 0 else _imagery_tier(), _lat, _lon,
		_detail_half_extent, _imagery_overrides())
	return 0.0 if l.is_empty() else float(l["half"])


## The plan overrides for this world: the config file's plus its sharp source.
func _imagery_overrides() -> Dictionary:
	return TerrainImageryPlan.with_sharp(TerrainImageryPlan.config_overrides(), _imagery_sharp)


## Queue the native-resolution site patch (after hyper, so it never delays
## the walkable drape). BC7 on a worker thread; the layer pops in when done.
func _request_site_imagery(tier: int = -1) -> void:
	var img := get_node_or_null("/root/ImageryService")
	if img == null:
		return
	var t := tier if tier >= 0 else _tier_for_tag("site")
	# An archived capture (ShorelineHistory) is shown on detail + hyper only.
	var half := _site_half_extent(t) if _history_chain().is_empty() else 0.0
	if half <= 0.0:
		_imagery_tag_tier["site"] = t
		_imagery_tag_key["site"] = ""
		_site_half_m = 0.0
		if _site_drape != null:
			# This tier has no site patch (a live switch to Low imagery).
			_site_drape = null
			_site_half_m = 0.0
			_site_drape_half = 0.0
			_imagery_tag_shown.erase("site")
			_set_site_patch_off()
		return
	_imagery_tag_tier["site"] = t
	var chain := ImagerySources.chain_for(_lat, _lon, _imagery_sharp)
	var z := ImagerySources.native_zoom(chain, _lat)
	var bypass := (_force_refetch or not TerrainCacheSettings.cache_enabled()) and tier < 0
	_site_half_m = half
	print("TerrainLoader: site patch %.0f m square at z%d from %s (%.2f m/px)" % [
		half * 2.0, z, " -> ".join(PackedStringArray(chain)),
		ImagerySources.metres_per_px(z, _lat)])
	_imagery_tag_key["site"] = _IMAGERY_SERVICE.layer_key(_lat, _lon, half, SITE_TARGET_PX, z, chain)
	img.request_imagery(_lat, _lon, half, SITE_TARGET_PX, "site", z, bypass, chain, true)


func _set_site_patch_off() -> void:
	var terrain := _main.get_node_or_null("Terrain") as Node3D if _main != null else null
	if terrain == null:
		return
	for child_name in ["Ground", "DetailGround"]:
		var mi := terrain.get_node_or_null(child_name) as MeshInstance3D
		if mi != null and mi.material_override is ShaderMaterial:
			(mi.material_override as ShaderMaterial).set_shader_parameter("use_site", false)


## Stamp the site patch onto the terrain drape shaders (over hyper).
func _apply_site_to_terrain(terrain: Node3D = null) -> void:
	if _site_drape == null or _site_half_m <= 0.0:
		return
	if terrain == null and _main != null:
		terrain = _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	var site_extent := _site_half_m * 2.0
	var site_vec := TerrainBuilder.bbox_to_shader_vec4(GeoMath.bbox_for(_lat, _lon, _site_half_m))
	var site_feather_uv := TerrainBuilder.feather_uv_from_metres(
		minf(_seam_feather_m, _site_half_m * 0.15), site_extent)
	for child_name in ["Ground", "DetailGround"]:
		var mi := terrain.get_node_or_null(child_name) as MeshInstance3D
		if mi == null or not (mi.material_override is ShaderMaterial):
			continue
		var sm := mi.material_override as ShaderMaterial
		var span := _detail_extent_m() if child_name == "DetailGround" else _built_extent
		sm.set_shader_parameter("site_tex", _site_drape)
		sm.set_shader_parameter("use_site", true)
		sm.set_shader_parameter("site_ratio", span / site_extent)
		sm.set_shader_parameter("site_bbox", site_vec)
		sm.set_shader_parameter("correct_site_mercator", true)
		sm.set_shader_parameter("site_feather", site_feather_uv)


func _hyper_target_px(tier: int = -1) -> int:
	# An explicit manual override (low-VRAM machines) always wins; otherwise the
	# selected quality tier drives it.
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) == OK and cfg.has_section_key("terrain", "hyper_target_px"):
		return int(cfg.get_value("terrain", "hyper_target_px", HYPER_TARGET_PX_DEFAULT))
	return int(QUALITY_HYPER_TARGET_PX[tier if tier >= 0 else _imagery_tier()])


## This COMPUTER's terrain imagery quality tier (0..QUALITY_TIER_COUNT-1),
## from config — the Terrain options slider. What this world shows can differ:
## see _imagery_tier().
func _quality_tier() -> int:
	return TerrainImageryPlan.local_tier()


## Detail-drape stitch target (px) for `tier` (default: the tier this world shows).
func _detail_target_px(tier: int = -1) -> int:
	return int(QUALITY_DETAIL_TARGET_PX[tier if tier >= 0 else _imagery_tier()])


## Hyper (sharpest) layer half-extent (m) for `tier`, never past the hi-res
## patch (TerrainExtents.overlay_half): on High / Ultra the 1–1.5 km hyper
## square used to reach beyond a smaller hi-res patch, so the sharpest photo
## lay on the coarse world mesh and its edge cut across the hi-res terrain's.
func _hyper_half_extent(tier: int = -1) -> float:
	return TerrainExtents.overlay_half(
		float(QUALITY_HYPER_HALF_EXTENT[tier if tier >= 0 else _imagery_tier()]), _detail_half_extent)


# -- Per-world imagery ------------------------------------------------------------
#
# A shared world arrives with its author's imagery cached at the AUTHOR's tier,
# while the quality setting is this computer's. MapContext hands the loader the
# world's record ({"tier": author's tier, "mode": "saved" | "local"}):
#   saved — each layer of the author's tier that is on disk loads from it, as
#           the author saw it (a layer it lacks falls back to this computer's
#           tier). The default for an imported world.
#   local — this computer's tier, downloaded if not cached. A layer that fails
#           (offline, server error) loads the saved tier's copy from disk
#           instead (_imagery_saved_fallback), so it never goes blurry.
# Nothing is ever deleted; switching back is instant.

## The tier this world shows: the saved tier in "saved" mode, else this computer's.
func _imagery_tier() -> int:
	if _imagery_mode == "saved" and _imagery_saved_tier >= 0:
		return _imagery_saved_tier
	return _quality_tier()


## The tier to ask for for one layer: in "saved" mode the saved tier when that
## layer is on disk (no surprise download of the author's bigger layers) or
## when the saved tier has no such layer at all (Low has no site patch: it
## stays off, as it was saved); otherwise this computer's.
func _tier_for_tag(tag: String) -> int:
	if _imagery_mode == "saved" and _imagery_saved_tier >= 0 and _imagery_saved_tier != _quality_tier():
		var l := TerrainImageryPlan.layer(tag, _imagery_saved_tier, _lat, _lon, _detail_half_extent,
			_imagery_overrides())
		if l.is_empty() or TerrainImageryPlan.is_cached(l):
			return _imagery_saved_tier
	return _quality_tier()


## A layer failed. If the saved tier has that layer on disk and it is not what
## just failed, load it instead. True when a fallback was queued.
func _imagery_saved_fallback(tag: String) -> bool:
	var saved := _imagery_fallback_tier
	if saved < 0 or int(_imagery_tag_tier.get(tag, -1)) == saved:
		return false
	var l := TerrainImageryPlan.layer(tag, saved, _lat, _lon, _detail_half_extent,
		_imagery_overrides())
	if not TerrainImageryPlan.is_cached(l):
		return false
	push_warning("TerrainLoader: %s imagery could not be downloaded — using the saved %s copy" % [
		tag, TerrainImageryPlan.tier_name(saved)])
	_imagery_fell_back[tag] = true
	match tag:
		"detail":
			_request_detail_imagery(saved)
		"hyper":
			_request_hyper_imagery(saved)
		"site":
			_request_site_imagery(saved)
	return true


## Queue the detail drape at `tier` (default: per _tier_for_tag).
func _request_detail_imagery(tier: int = -1, force: bool = false) -> void:
	var img := get_node_or_null("/root/ImageryService")
	if img == null:
		return
	var t := tier if tier >= 0 else _tier_for_tag("detail")
	_imagery_tag_tier["detail"] = t
	var bypass := force or ((_force_refetch or not TerrainCacheSettings.cache_enabled()) and tier < 0)
	var hist := _history_chain()
	if not hist.is_empty() and _load_sequence_active and _IMAGERY_SERVICE.cached_file_for_key(
			_IMAGERY_SERVICE.layer_key(_lat, _lon, _detail_half_extent, _detail_target_px(t),
				DETAIL_MAX_ZOOM, hist)).is_empty():
		# Not downloaded yet: load today's drape, fetch the capture after the load.
		_history_deferred = true
		hist = []
	_imagery_tag_key["detail"] = _IMAGERY_SERVICE.layer_key(_lat, _lon, _detail_half_extent,
		_detail_target_px(t), DETAIL_MAX_ZOOM, hist)
	img.request_imagery(_lat, _lon, _detail_half_extent, _detail_target_px(t), "detail",
		DETAIL_MAX_ZOOM, bypass, hist)


## What this world's imagery is doing, for the world panel and Terrain options.
## {mode, saved_tier, local_tier, shown {tag: tier ON SCREEN},
##  requested {tag: tier last asked for}, fell_back [tags],
##  saved_cached Vector2i(on disk, layers), vram_saved, vram_local}
func get_world_imagery() -> Dictionary:
	var ov := _imagery_overrides()
	var local := _quality_tier()
	var out := {"mode": _imagery_mode, "saved_tier": _imagery_saved_tier, "local_tier": local,
		"sharp": _imagery_sharp,
		"shown": _imagery_tag_shown.duplicate(), "requested": _imagery_tag_tier.duplicate(),
		"fell_back": _imagery_fell_back.keys(),
		"vram_local": TerrainImageryPlan.vram_bytes(local, _lat, _lon, _detail_half_extent, ov)}
	if _imagery_saved_tier >= 0:
		out["vram_saved"] = TerrainImageryPlan.vram_bytes(_imagery_saved_tier, _lat, _lon, _detail_half_extent, ov)
		out["saved_cached"] = TerrainImageryPlan.cached_count(_imagery_saved_tier, _lat, _lon, _detail_half_extent, ov)
	return out


## Switch this world between its saved imagery and this computer's quality,
## live: the detail drape is re-requested (from disk when it is there) and
## chains on to hyper and the site patch, each falling back to the saved copy
## if a download fails. The world's record is written on the next save
## (world_extras "terrain_imagery").
func set_world_imagery_mode(mode: String) -> void:
	var m := "saved" if mode == "saved" else "local"
	if m == _imagery_mode:
		return
	_imagery_mode = m
	_imagery_fell_back.clear()
	if not _built or _load_sequence_active:
		return
	_begin_refresh("imagery")
	_detail_img_retry_zoom = -1
	_request_detail_imagery()
	print("TerrainLoader: world imagery → %s (%s) — reloading the drape" % [m,
		TerrainImageryPlan.tier_name(_imagery_tier())])


## For the world record (WorldSession folds it into world.json on every save):
##   tier       — what this world is shown at now. The next person it is
##                shared with gets this as their "saved" imagery, and a later
##                load here falls back to it if a download fails.
##   saved_tier — the imported imagery's tier (-1 for a world made here).
##   mode       — "saved" | "local".
func world_imagery_record() -> Dictionary:
	var out := {"tier": _imagery_tier(), "saved_tier": _imagery_saved_tier, "mode": _imagery_mode,
		"sharp": _imagery_sharp}
	var hist := _shoreline.record() if _shoreline != null and is_instance_valid(_shoreline) else _history_rec
	if not hist.is_empty():
		out["history"] = hist
	var coast_rec := _coast.record() if _coast != null and is_instance_valid(_coast) else CoastRecord.sparse(_coast_rec)
	if not coast_rec.is_empty():
		out["coast"] = coast_rec
	return out


## "Shoreline over time" (core/terrain/shoreline/): the archived-capture drape
## and the gauged lake level, both following the clock. Made on first ask.
func shoreline_history() -> ShorelineHistory:
	if _shoreline == null or not is_instance_valid(_shoreline):
		_shoreline = ShorelineHistory.new()
		_shoreline.name = "ShorelineHistory"
		_shoreline.setup(self, _lat, _lon, _history_rec)
		add_child(_shoreline)
		_shoreline.changed.connect(_on_shoreline_changed_for_veg)
	return _shoreline


## The sea at a coastal world (core/coast/): the tide-following plane, its
## reach mask, the queries (wet_at, flood_depth_at, in_intertidal). Made on
## first ask.
func coast() -> SeaLevelService:
	if _coast == null or not is_instance_valid(_coast):
		_coast = SeaLevelService.new()
		_coast.name = "Coast"
		_coast.setup(self, _lat, _lon, _coast_rec)
		add_child(_coast)
		_coast.changed.connect(_on_shoreline_changed_for_veg)
		if not _coast_coarse.is_empty():
			_coast.set_coarse(_coast_coarse)
	return _coast


## The ocean mask's answer for the hazard profile: true / false once the
## coarse grid is built, null before.
func coast_is_coastal() -> Variant:
	if _coast_coarse.is_empty():
		return null
	return bool(_coast_coarse.get("sea", false))


## Whether the seabed goes under a DEM's flat sea (the world's coast record).
func _seabed_wanted() -> bool:
	var r := CoastRecord.normalize(_coast.record() if _coast != null and is_instance_valid(_coast) else _coast_rec)
	if r.has("on") and not bool(r["on"]):
		return false
	return bool(r.get("seabed", true))


## The coarse base grid with a seabed under its flat sea (OceanMask.seabed,
## blended into the cached Terrarium depths), and what it found about the sea
## for the coast service. Cached on the grid's contents.
func _base_with_seabed(grid: PackedFloat32Array) -> PackedFloat32Array:
	var want := _seabed_wanted()
	var key := "%d|%d|%s" % [hash(grid), grid.size(), str(want)]
	if key == _seabed_key:
		return _seabed_base.duplicate()
	var half := _built_extent * 0.5 if _built_extent > 0.0 else _half_extent
	var res: Dictionary
	if want:
		res = OceanMask.seabed(grid, MESH_RES, MESH_RES, half, 0.0,
			SeaLevelService.cached_bathy(_lat, _lon, _half_extent))
	else:
		var an := OceanMask.analyse(grid, MESH_RES, MESH_RES, 0.0)
		res = {"grid": grid, "changed": 0, "sea": an["sea"], "flat": an["flat"], "seeds": an["seeds"],
			"tier": "none", "bathy_used": false}
	_seabed_key = key
	_seabed_base = res["grid"]
	_coast_coarse = {"seeds": OceanMask.mask_bytes(res["seeds"]), "n": MESH_RES, "half": half,
		"sea": bool(res["sea"]), "flat": bool(res["flat"]), "seabed": int(res["changed"]) > 0,
		"seabed_tier": str(res["tier"]), "bathy_used": bool(res["bathy_used"])}
	if int(res["changed"]) > 0:
		print("TerrainLoader: seabed under the DEM's flat sea - %d coarse cells (%s%s)" % [
			int(res["changed"]), str(res["tier"]), ", Terrarium offshore" if bool(res["bathy_used"]) else ""])
	if _coast != null and is_instance_valid(_coast):
		_coast.call_deferred("set_coarse", _coast_coarse)
	elif bool(res["sea"]):
		call_deferred("coast")
	return _seabed_base.duplicate()


## The raw hi-res DEM with a seabed under its flat sea, blended into the
## coarse seabed offshore so the two meet at the patch's edge.
func _detail_with_seabed(grid: PackedFloat32Array) -> PackedFloat32Array:
	if not _seabed_wanted() or not bool(_coast_coarse.get("flat", false)):
		return grid.duplicate()
	var key := "%d|%d|%s" % [hash(grid), grid.size(), _seabed_key]
	if key == _seabed_detail_key:
		return _seabed_detail.duplicate()
	var res := OceanMask.seabed(grid, _detail_elev_cols, _detail_elev_rows, _detail_half_extent, 0.0,
		{"grid": _seabed_base, "n": MESH_RES, "half": _built_extent * 0.5 if _built_extent > 0.0 else _half_extent})
	_seabed_detail_key = key
	_seabed_detail = res["grid"]
	if int(res["changed"]) > 0:
		print("TerrainLoader: seabed under the hi-res DEM's flat sea - %d cells" % int(res["changed"]))
	return _seabed_detail.duplicate()


## The lake's shore band (ShorelineHistory.in_shore) as an extra vegetation
## exclusion, (x, z) -> bool; an invalid Callable when there is none yet.
## Records what the scatter used, so a mask that lands later can rescatter.
var _veg_shore_sig := ""


func _veg_shore_fn() -> Callable:
	var sh: ShorelineHistory = null
	if _shoreline != null and is_instance_valid(_shoreline) and _shoreline.shore_ready():
		sh = _shoreline
	var co: SeaLevelService = null
	if _coast != null and is_instance_valid(_coast) and not _coast.shore_signature().is_empty():
		co = _coast
	if sh == null and co == null:
		return Callable()
	return func(x: float, z: float) -> bool:
		if sh != null and is_instance_valid(sh) and sh.in_shore(x, z):
			return true
		return co != null and is_instance_valid(co) and co.in_intertidal(x, z)


## The lake's shore band and the sea's intertidal band, as one string.
func _veg_shore_signature() -> String:
	var a := _shoreline.shore_signature() if _shoreline != null and is_instance_valid(_shoreline) else ""
	var b := _coast.shore_signature() if _coast != null and is_instance_valid(_coast) else ""
	return "" if a.is_empty() and b.is_empty() else a + "#" + b


## The reach mask is built over several frames after the water, so the forest
## may already be scattered without it: scatter again once, when the band
## first appears or changes (never when it goes away).
func _on_shoreline_changed_for_veg() -> void:
	var sig := _veg_shore_signature()
	if sig.is_empty() or sig == _veg_shore_sig:
		return
	if not _auto_veg_generated or _load_sequence_active or not _built:
		return
	print("TerrainLoader: lake shore band ready — scattering vegetation again without it")
	_full_regenerate_auto_vegetation()


## The source chain of an archived capture for detail + hyper; [] = today's.
func _history_chain() -> Array:
	if _history_deferred:
		return []
	return shoreline_history().drape_chain()


## Reload detail → hyper (→ site) at the capture ShorelineHistory now wants.
func refresh_history_drape() -> void:
	_history_deferred = false
	_imagery_fell_back.clear()
	if not _built or _load_sequence_active:
		return
	# The previous capture's downloads (a hyper square is ~600 tiles) must not
	# hold up the one asked for now.
	var img := get_node_or_null("/root/ImageryService")
	if img != null and img.has_method("cancel_tags"):
		img.call("cancel_tags", ["detail", "hyper", "site"])
	_begin_refresh("imagery")
	_detail_img_retry_zoom = -1
	_request_detail_imagery()
	var c := shoreline_history().shown_capture()
	print("TerrainLoader: drape → %s — reloading" % (
		"today's imagery" if c.is_empty() else "Wayback capture " + WaybackCatalog.capture_label(c)))


## This world's sharp-layer source (ImagerySources.SHARP_*).
func get_world_imagery_sharp() -> String:
	return _imagery_sharp


## Switch the sharp layers (hyper + site patch) between the sharpest capture
## and the newest one (the detail drape's), live: the detail drape reloads from
## disk and chains on to hyper and the site patch at the new source. The
## world's record is written on the next save (world_imagery_record "sharp").
func set_world_imagery_sharp(pref: String) -> void:
	var p := ImagerySources.sharp_preference(pref)
	if p == _imagery_sharp:
		return
	_imagery_sharp = p
	_imagery_fell_back.clear()
	if not _built or _load_sequence_active:
		return
	_begin_refresh("imagery")
	_detail_img_retry_zoom = -1
	_request_detail_imagery()
	print("TerrainLoader: sharp imagery → %s (%s) — reloading the drape" % [p,
		" -> ".join(PackedStringArray(ImagerySources.chain_for(_lat, _lon, p)))])


## --- Terrain imagery quality (public API for the settings UI) ---------------

## Current quality tier index (0..QUALITY_TIER_COUNT-1).
func get_terrain_quality() -> int:
	return _quality_tier()


## Human-readable label + cost hint for a tier (used by the settings slider).
func terrain_quality_label(tier: int) -> String:
	var t := clampi(tier, 0, QUALITY_TIER_COUNT - 1)
	var name: String = QUALITY_TIER_NAMES[t]
	var detail_px: int = int(QUALITY_DETAIL_TARGET_PX[t])
	var hyper_m: float = float(QUALITY_HYPER_HALF_EXTENT[t])
	return I18n.f("{name} — detail {detail_px}px, sharp to {hyper_m} m", {"name": name, "detail_px": "%d" % detail_px, "hyper_m": "%.0f" % hyper_m})


## Set the imagery quality tier, persist it, and re-fetch the detail + hyper
## drapes at the new resolution/coverage (base drape is tier-independent, so it is
## NOT re-downloaded). No-op if unchanged or if a full load is in progress. Only
## imagery changes — the sculpt tile mesh/collider density stays the same.
func set_terrain_quality(tier: int) -> void:
	var t := clampi(tier, 0, QUALITY_TIER_COUNT - 1)
	if t == _quality_tier():
		return
	_save_terrain_config_value("quality_tier", t)
	if not _built or _load_sequence_active:
		return
	if _imagery_mode == "saved":
		# This world shows its saved imagery; the slider applies to it once
		# the world panel switches it to this computer's quality.
		print("TerrainLoader: terrain quality → %s; this world keeps its saved %s imagery" % [
			QUALITY_TIER_NAMES[t], TerrainImageryPlan.tier_name(_imagery_saved_tier)])
		return
	_begin_refresh("imagery")
	_begin_detail_imagery_refetch()
	print("TerrainLoader: terrain quality → %s (detail %d px, hyper %.0f m @ %d px) — re-fetching drape …" % [
		QUALITY_TIER_NAMES[t], _detail_target_px(), _hyper_half_extent(), _hyper_target_px()])


## Scale base drape resolution with world radius so large sites stay readable at distance.
func _base_imagery_target_px() -> int:
	var side_km := _half_extent * 2.0 / 1000.0
	return clampi(int(side_km * 32.0), 2048, 8192)


func _base_drape_bbox() -> Dictionary:
	return GeoMath.bbox_for(_lat, _lon, _half_extent)


func _detail_drape_bbox() -> Dictionary:
	return GeoMath.bbox_for(_lat, _lon, _detail_half_extent)


## Stamp Mercator-correction bboxes onto Ground / DetailGround shader materials
## so mesh UV (lon/lat-linear) samples ESRI drapes at the matching WGS84 point.
func _stamp_drape_mercator_bboxes(terrain: Node3D = null) -> void:
	if terrain == null and _main != null:
		terrain = _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	var base_bb := _base_drape_bbox()
	var detail_bb := _detail_drape_bbox()
	for child_name in ["Ground", "DetailGround"]:
		var mi := terrain.get_node_or_null(child_name) as MeshInstance3D
		if mi == null or not (mi.material_override is ShaderMaterial):
			continue
		TerrainBuilder.apply_drape_bboxes(
			mi.material_override as ShaderMaterial, base_bb, detail_bb)
	_apply_hyper_to_terrain(terrain)
	_apply_site_to_terrain(terrain)
	_apply_ai_to_terrain(terrain)


## Stamp the hyper ortho patch (sharpest ESRI zoom over the central ~1 km) onto
## the terrain drape shaders so the core high-res area shows the highest-res
## imagery by default — not just building roofs / berms.
func _apply_hyper_to_terrain(terrain: Node3D = null) -> void:
	if _hyper_drape == null:
		return
	if terrain == null and _main != null:
		terrain = _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	var hyper_half := _hyper_half_m if _hyper_half_m > 0.0 else _hyper_half_extent()
	var hyper_extent := hyper_half * 2.0
	var hyper_vec := TerrainBuilder.bbox_to_shader_vec4(
		GeoMath.bbox_for(_lat, _lon, hyper_half))
	var hyper_feather_uv := TerrainBuilder.feather_uv_from_metres(
		_seam_feather_m, hyper_extent)
	for child_name in ["Ground", "DetailGround"]:
		var mi := terrain.get_node_or_null(child_name) as MeshInstance3D
		if mi == null or not (mi.material_override is ShaderMaterial):
			continue
		var sm := mi.material_override as ShaderMaterial
		var span := _detail_extent_m() if child_name == "DetailGround" else _built_extent
		sm.set_shader_parameter("hyper_tex", _hyper_drape)
		sm.set_shader_parameter("use_hyper", true)
		sm.set_shader_parameter("hyper_ratio", span / hyper_extent)
		sm.set_shader_parameter("hyper_bbox", hyper_vec)
		sm.set_shader_parameter("correct_hyper_mercator", true)
		sm.set_shader_parameter("hyper_feather", hyper_feather_uv)


## --- AI hero patch (Gemini-enhanced spawn-area ground) ----------------------

## True when the AI hero patch is enabled in config ([gemini] ai_hero_enabled).
func _ai_hero_enabled() -> bool:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) == OK:
		return bool(cfg.get_value("gemini", "ai_hero_enabled", false))
	return false


## Hero patch half-extent (m), configurable via [gemini] ai_hero_half_extent_m.
func _ai_hero_half_extent() -> float:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) == OK:
		return maxf(10.0, float(cfg.get_value("gemini", "ai_hero_half_extent_m",
			AI_HERO_HALF_EXTENT_DEFAULT)))
	return AI_HERO_HALF_EXTENT_DEFAULT


## Requested Gemini image size ("1K" or "2K"), via [gemini] ai_image_size.
func _ai_image_size() -> String:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) == OK:
		var s := str(cfg.get_value("gemini", "ai_image_size", AI_IMAGE_SIZE_DEFAULT))
		return "1K" if s == "1K" else "2K"
	return AI_IMAGE_SIZE_DEFAULT


## Stable cache key for this site + hero radius (a radius change regenerates).
func _ai_cache_key() -> String:
	return "%s_%s_r%d" % [String.num(_lat, 5), String.num(_lon, 5),
		int(round(_ai_hero_half_extent()))]


## Crop the central hero square out of the hyper drape image. The hyper drape is
## Mercator-linear across the hyper bbox (row 0 = north), so the sub-window is
## located via longitude-linear x and Mercator-y interpolation — the same mapping
## the shader uses. Returns null if the drape isn't available / too small.
func _crop_hero_from_hyper() -> Image:
	if _hyper_drape == null:
		return null
	var src := _hyper_drape.get_image()
	if src == null or src.is_empty():
		return null
	var hyper_bb := GeoMath.bbox_for(_lat, _lon, _hyper_half_extent())
	var hero_bb := GeoMath.bbox_for(_lat, _lon, _ai_hero_half_extent())
	var w := src.get_width()
	var h := src.get_height()
	# Longitude is linear in the drape's x axis.
	var lon_span: float = float(hyper_bb["east"]) - float(hyper_bb["west"])
	var x0 := int(floor((float(hero_bb["west"]) - float(hyper_bb["west"])) / lon_span * float(w)))
	var x1 := int(ceil((float(hero_bb["east"]) - float(hyper_bb["west"])) / lon_span * float(w)))
	# Latitude maps through Mercator-y (asinh(tan)) into the drape's y axis.
	var my_n := GeoMath.asinh(tan(deg_to_rad(clampf(float(hyper_bb["north"]), -85.05, 85.05))))
	var my_s := GeoMath.asinh(tan(deg_to_rad(clampf(float(hyper_bb["south"]), -85.05, 85.05))))
	var my_hero_n := GeoMath.asinh(tan(deg_to_rad(clampf(float(hero_bb["north"]), -85.05, 85.05))))
	var my_hero_s := GeoMath.asinh(tan(deg_to_rad(clampf(float(hero_bb["south"]), -85.05, 85.05))))
	var my_span: float = my_n - my_s
	var y0 := int(floor((my_n - my_hero_n) / my_span * float(h)))
	var y1 := int(ceil((my_n - my_hero_s) / my_span * float(h)))
	x0 = clampi(x0, 0, w - 1)
	x1 = clampi(x1, x0 + 1, w)
	y0 = clampi(y0, 0, h - 1)
	y1 = clampi(y1, y0 + 1, h)
	if (x1 - x0) < 8 or (y1 - y0) < 8:
		return null
	var region := Rect2i(x0, y0, x1 - x0, y1 - y0)
	var crop := src.get_region(region)
	# The crop is Mercator-linear over the hero bbox — that's what _ai_bbox +
	# correct_ai_mercator expect, so no reprojection is needed.
	return crop


## Fire the AI hero request after hyper lands, if enabled + keyed + not already
## in flight. Never gates load (post-hyper, like hyper itself). A cached result
## returns immediately with no API call.
func _maybe_request_ai_hero() -> void:
	if _ai_request_active:
		return
	if not _ai_hero_enabled():
		return
	var ai := get_node_or_null("/root/AiImageryService")
	if ai == null or not ai.has_key():
		return
	if _hyper_drape == null:
		return
	var crop := _crop_hero_from_hyper()
	if crop == null:
		push_warning("TerrainLoader: AI hero skipped — could not crop hero square from hyper drape")
		return
	var hero_bb := GeoMath.bbox_for(_lat, _lon, _ai_hero_half_extent())
	_ai_request_active = true
	_notify_options_status("AI: enhancing spawn-area ground…")
	ai.enhance(crop, hero_bb, _ai_cache_key(), _ai_image_size(), _force_refetch)


func _on_ai_ready(key: String, texture: ImageTexture, bbox: Dictionary) -> void:
	if key != _ai_cache_key():
		return  # stale (site/radius changed since the request)
	_ai_request_active = false
	_ai_drape = texture
	_ai_bbox = bbox
	_log_load_mem("ai hero ready")
	print("TerrainLoader: AI hero patch ready (%.0f m square)" % (_ai_hero_half_extent() * 2.0))
	_apply_ai_to_terrain()
	_notify_options_status("AI: spawn-area ground enhanced")


func _on_ai_failed(reason: String) -> void:
	_ai_request_active = false
	push_warning("TerrainLoader: AI hero patch failed (%s) — keeping hyper drape" % reason)
	_notify_options_status(I18n.f("AI enhance failed: {reason}", {"reason": reason}), "warn")


## Stamp the AI hero patch onto the terrain drape shaders, overlaid on top of the
## hyper layer within the central hero square. Mirrors _apply_hyper_to_terrain.
func _apply_ai_to_terrain(terrain: Node3D = null) -> void:
	if _ai_drape == null:
		return
	if terrain == null and _main != null:
		terrain = _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	var ai_extent := _ai_hero_half_extent() * 2.0
	var ai_bb: Dictionary = _ai_bbox if not _ai_bbox.is_empty() \
		else GeoMath.bbox_for(_lat, _lon, _ai_hero_half_extent())
	var ai_vec := TerrainBuilder.bbox_to_shader_vec4(ai_bb)
	var ai_feather_uv := TerrainBuilder.feather_uv_from_metres(_seam_feather_m, ai_extent)
	for child_name in ["Ground", "DetailGround"]:
		var mi := terrain.get_node_or_null(child_name) as MeshInstance3D
		if mi == null or not (mi.material_override is ShaderMaterial):
			continue
		var sm := mi.material_override as ShaderMaterial
		var span := _detail_extent_m() if child_name == "DetailGround" else _built_extent
		sm.set_shader_parameter("ai_tex", _ai_drape)
		sm.set_shader_parameter("use_ai", true)
		sm.set_shader_parameter("ai_ratio", span / ai_extent)
		sm.set_shader_parameter("ai_bbox", ai_vec)
		sm.set_shader_parameter("correct_ai_mercator", true)
		sm.set_shader_parameter("ai_feather", ai_feather_uv)


## Delete the cached AI hero PNG and re-request (wired to the UI Regenerate
## button). If disabled, just clears the current AI overlay.
func refresh_ai_hero() -> void:
	var ai := get_node_or_null("/root/AiImageryService")
	if not _ai_hero_enabled():
		_clear_ai_overlay()
		_notify_options_status("AI enhance is off")
		return
	if ai == null or not ai.has_key():
		_notify_options_status("No Gemini key — add [gemini] api_key= to terrain_config.cfg", "warn")
		return
	# Force a fresh generation regardless of cache.
	_ai_request_active = false
	var crop := _crop_hero_from_hyper()
	if crop == null:
		_notify_options_status("AI enhance needs the hyper drape — try again after it loads", "warn")
		return
	var hero_bb := GeoMath.bbox_for(_lat, _lon, _ai_hero_half_extent())
	_ai_request_active = true
	_notify_options_status("AI: regenerating spawn-area ground…")
	ai.enhance(crop, hero_bb, _ai_cache_key(), _ai_image_size(), true)


## Turn off the AI overlay on the terrain materials (leaves hyper untouched).
func _clear_ai_overlay() -> void:
	_ai_drape = null
	_ai_bbox = {}
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	for child_name in ["Ground", "DetailGround"]:
		var mi := terrain.get_node_or_null(child_name) as MeshInstance3D
		if mi != null and mi.material_override is ShaderMaterial:
			(mi.material_override as ShaderMaterial).set_shader_parameter("use_ai", false)


## Swap the Ground material to the high-res-centre shader once the detail patch
## arrives. If the terrain isn't built yet, _try_build() will pick up _detail_drape.
func _apply_detail() -> void:
	if not _built or _main == null or _detail_drape == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	var detail_ground := terrain.get_node_or_null("DetailGround") as MeshInstance3D
	if detail_ground != null:
		var feather_uv := TerrainBuilder.feather_uv_from_metres(
			_seam_feather_m, _detail_extent_m())
		detail_ground.material_override = TerrainBuilder.make_terrain_material(
			_drape, _detail_drape, _built_extent, _detail_extent_m(),
			true, false, false, feather_uv, _base_drape_bbox(), _detail_drape_bbox())
		if detail_ground.material_override != null:
			detail_ground.material_override.render_priority = TerrainBuilder.DETAIL_GROUND_RENDER_PRIORITY
	TerrainBuilder.sync_coarse_ground_hide(
		terrain, _drape, _detail_drape, _built_extent, _detail_extent_m(), _seam_feather_m)
	_stamp_drape_mercator_bboxes(terrain)
	# Edit-tile meshes shade with DetailGround's material — hand them the new one.
	if _height_field != null and is_instance_valid(_height_field):
		_height_field.set_material(_detail_ground_material(terrain))
	print("TerrainLoader: applied high-res centre drape (%.0f m square)" % (_detail_extent_m()))
	_apply_building_textures()
	_queue_auto_veg_generate(_auto_veg_generated)


func _apply_base_dem_refresh() -> void:
	var grid := TerrainBuilder.resample(_elev_grid, _elev_cols, _elev_rows, MESH_RES)
	_base_dem_grid = grid
	_built_center_elev = TerrainBuilder.mean_elevation(grid)
	_spawn_ground_y = TerrainBuilder.height_at_world_xz(
		grid, MESH_RES, _built_extent, _built_center_elev, 0.0, 0.0)
	_rebuild_heightfield()
	_sync_actors_to_ground(true)
	print("TerrainLoader: base DEM refreshed")


func _apply_drape_materials() -> void:
	if not _built or _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	_rebuild_coarse_surface(terrain)
	_rebuild_detail_patch(terrain)
	# The rebuilt detail patch made a fresh drape material: the edit tiles shade with it (as in
	# _refresh_detail_sink), or they keep drawing with the old one.
	if _height_field != null and is_instance_valid(_height_field):
		_height_field.set_material(_detail_ground_material(terrain))
	_stamp_drape_mercator_bboxes(terrain)
	_apply_building_textures()
	_queue_auto_veg_generate(_auto_veg_generated)
	print("TerrainLoader: imagery drape refreshed")


func _on_osm_vectors_ready(_key: String, payload: Dictionary) -> void:
	_osm_vectors_raw = payload
	_maybe_autoseed_brc_osm_offset()
	_rebind_osm_registration(false)
	_settle_osm_water()
	if _load_sequence_active:
		if _phase_key == "osm_map" and _phase_waiting:
			_phase_resolve("osm_map", true)
		else:
			_late_osm_vectors = true   # the load went on without it
		return
	_load_progress_mark_done("osm_map")
	_check_load_complete()
	if _built:
		call_deferred("_apply_osm_vectors_after_fetch")


func _apply_osm_vectors_after_fetch() -> void:
	if not _built:
		return
	var cfg := _terrain_config()
	if cfg.flatten_roads or cfg.flatten_landuse:
		_rebuild_heightfield()
	else:
		_attach_buildings()
		_attach_water()
	_apply_solar_arrays()
	_start_road_graph_build()
	_queue_auto_veg_generate(_auto_veg_generated)
	call_deferred("_attach_camps")
	call_deferred("_attach_camp_areas")
	_finish_refresh("osm_map")


func _on_buildings_failed(reason: String) -> void:
	push_warning("TerrainLoader: OSM buildings unavailable (%s)" % reason)
	_settle_osm_water()
	_toast("OSM building/water data unavailable — map will load without them.", ToastUI.Level.WARN)
	if _load_sequence_active:
		_phase_resolve("osm_map", false)
		return
	_load_progress_mark_done("osm_map")
	if _built:
		_finish_refresh("osm_map")
	_check_load_complete()


func set_building_shadows(enabled: bool) -> void:
	if _buildings_root != null:
		_set_shadows_recursive(_buildings_root, enabled)
	if _main != null:
		var terrain = _main.get_node_or_null("Terrain")
		if terrain != null:
			for c in terrain.get_children():
				if c is GeometryInstance3D and c.name.begins_with("Bldg_"):
					c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if enabled else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _set_shadows_recursive(node: Node, enabled: bool) -> void:
	if node is GeometryInstance3D:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if enabled else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for child in node.get_children():
		_set_shadows_recursive(child, enabled)

func _attach_buildings(enable_shadows: bool = true) -> void:
	if _main != null and _main.has_method("get_building_shadows_enabled"):
		enable_shadows = _main.get_building_shadows_enabled()
	if _main == null or _buildings_data.is_empty():
		return
	var cfg := _terrain_config()
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null:
		return
	if not cfg.show_buildings:
		_clear_building_nodes(terrain)
		return
	if _built_grid.is_empty():
		var grids := _compose_terrain_grids()
		_footing_grid = grids["footing"]
		_built_grid = grids["built"]
		_built_collision_grid = grids.get("collision_coarse", _built_grid)
		_detail_surface_grid = grids["detail_surface"]
	_clear_building_nodes(terrain)
	var detail_cols := _detail_elev_cols if not _detail_surface_grid.is_empty() else 0
	var detail_rows := _detail_elev_rows if not _detail_surface_grid.is_empty() else 0
	var excluded: Array = []
	if _placed_prop_layer != null:
		excluded = _placed_prop_layer.get_replaced_building_indices()
	# Styled buildings leave the merged mesh and get individual instances.
	var styled := _styled_building_indices()
	for idx in styled:
		excluded.append(idx)
	var t0 := Time.get_ticks_msec()
	var visible_buildings := _features_intersecting_square(_buildings_data, _detail_half_extent)
	var node := BuildingBuilder.build_buildings_node(
		visible_buildings, _built_grid, MESH_RES, _built_extent, _built_center_elev,
		_drape, _detail_drape, _detail_extent_m(), _built_extent,
		_detail_surface_grid, detail_cols, detail_rows, excluded, enable_shadows,
		get_street_style(), ruins().own_callable())
	if node != null:
		terrain.add_child(node)
		_buildings_root = node
	_attach_custom_buildings(terrain, styled, enable_shadows)
	# Ortho roof uniforms: the hyper/detail drape may have landed BEFORE the
	# buildings existed (cached imagery resolves early), so re-apply here too.
	_apply_building_textures()
	print("TerrainLoader: extruded %d OSM buildings (%d styled) in %d ms (hi-res drape=%s)" % [
		visible_buildings.size(), styled.size(), Time.get_ticks_msec() - t0,
		"yes" if _detail_drape != null else "base only"])
	_buildings_built_sig = _buildings_attach_signature(enable_shadows)
	_apply_cached_geometry_visibility()


func _buildings_attach_signature(enable_shadows: bool = false) -> String:
	if _main != null and _main.has_method("get_building_shadows_enabled"):
		enable_shadows = _main.get_building_shadows_enabled()
	var excl: Array = _placed_prop_layer.get_replaced_building_indices().duplicate() if _placed_prop_layer != null else []
	excl.sort()
	var styled_keys: Array = _styled_building_indices().keys()
	styled_keys.sort()
	var d_id := _drape.get_instance_id() if _drape != null else 0
	var dd_id := _detail_drape.get_instance_id() if _detail_drape != null else 0
	return "%d|%s|%s|%s|%d|%d|%d|%d|%s|%s" % [
		_footing_rev, _sink_signature(), str(excl), str(styled_keys),
		d_id, dd_id, int(enable_shadows), _buildings_data.size(), get_street_style(),
		ruins().layer.bake_sig()
	]


## Ruins and reclamation (core/ruins/, F-045): how the world's houses have
## aged, been damaged and grown over. Made with the saved overlays (and on
## first ask).
func ruins() -> RuinRuntime:
	if _ruins == null or not is_instance_valid(_ruins):
		_ruins = RuinRuntime.new()
		_ruins.name = RuinRuntime.NODE_NAME
		_ruins.setup(self, _main, RuinLayer.path_for(_lat, _lon), _should_load_user_map_overlays())
		add_child(_ruins)
	return _ruins


var _ruins: RuinRuntime = null


## The mapped city (core/city/, F-058): its switches, the packs of ramps, lamps,
## courts and power lines, and the ramps among the roads. Made with the saved
## overlays (and on first ask).
func city() -> CityRuntime:
	if _city == null or not is_instance_valid(_city):
		_city = CityRuntime.new()
		_city.name = CityRuntime.NODE_NAME
		_city.setup(self, _lat, _lon, _osm_half_extent, _half_extent)
		_city.layer.defaults_on = bool(WorldStore.get_world(WorldPaths.active_world_id()).get("city_default", false))
		_city.layer.load_from(CityLayer.path_for(_lat, _lon) if _should_load_user_map_overlays() else "")
		add_child(_city)
		CityStreets.warm_material()   # the shader compile lands behind the loading screen
		CityPoles.materials()
		TransmissionRuntime.materials()
	return _city


var _city: CityRuntime = null


## The dusty shoulders of the drawn streets, for the grass runtime: {chunk key:
## [{kind, poly}]}, laid under the player's own painted covers. {} with streets off.
func _street_covers() -> Dictionary:
	if _city == null or not is_instance_valid(_city) or not _city.streets_on():
		return {}
	return _city.streets().covers()


## CityStreets: the shoulders came, went or changed.
func on_street_covers_changed() -> void:
	if _sward != null and is_instance_valid(_sward):
		_sward.invalidate()


## The aerial photo the streets take their colour from: {path, half (m)}; path "" = none saved yet.
func city_street_photo() -> Dictionary:
	var key := str(_imagery_tag_key.get("detail", ""))
	if key.is_empty():
		return {"path": "", "half": 0.0}
	return {"path": _IMAGERY_SERVICE.cached_file_for_key(key), "half": _detail_half_extent}


## The ramps came, went or changed (CityRuntime). Only the road list and the road
## graph follow at once: a full `_rebind_osm_registration(true)` builds the ground,
## every house, the water and the forest again (11 s at a town of 700 houses), and
## none of those has moved. Plants and camps keep clear of ramps from the next load.
func on_city_roads_changed() -> void:
	if _osm_vectors_raw.is_empty() or _osm_vectors.is_empty():
		return
	_osm_vectors = _osm_vectors.duplicate(false)
	_osm_vectors["roads"] = OsmRegistration.offset_payload(
		{"roads": city().merged(_osm_vectors_raw).get("roads", [])}, _osm_offset_east_m, _osm_offset_north_m)["roads"]
	_camp_excl_index = null
	if _sward != null and is_instance_valid(_sward):
		_sward.invalidate()   # the grass keeps off the roads it was given
	var wn := get_node_or_null("WaterNetwork") as WaterNetwork
	if wn != null:
		wn.request_rebuild()   # the beds under bridges
	if _built:   # also while the load goes on: its own build may already have the old roads
		_start_road_graph_build()


## Names what the roads carry beyond the v6 vectors; "" = nothing.
func roads_rev() -> String:
	return _city.roads_rev() if _city != null and is_instance_valid(_city) else ""


## True while this world draws its mapped streets (F-058 phase 3a).
func city_streets_drawn() -> bool:
	return _city != null and is_instance_valid(_city) and _city.streets_on()


# --- The second surface: bridges' decks (F-058 slice 5a). ground_height_at stays the ground, always. ---

## The decks to ask, or null while the world has none.
func city_deck_set() -> DeckSet:
	return _city.deck_set if _city != null and is_instance_valid(_city) else null


## The ground, then every deck over the spot, upward.
func surfaces_at(x: float, z: float) -> PackedFloat32Array:
	var out := PackedFloat32Array([_ground_height_at(x, z)])
	var s := city_deck_set()
	if s != null:
		out.append_array(s.tops(x, z))
	return out


## The highest surface at or below y + step_up: the deck you stand on, else the ground.
func surface_near(x: float, z: float, y: float, step_up := DeckSet.STEP_UP) -> float:
	var g := _ground_height_at(x, z)
	var s := city_deck_set()
	return g if s == null else s.surface_near(g, x, z, y, step_up)


## The deck a body at y is on, {} when none (DeckSet.deck_at).
func deck_at(x: float, z: float, y: float) -> Dictionary:
	var s := city_deck_set()
	return {} if s == null else s.deck_at(x, z, y)


## Where the city's decks hang: beside the ground they stand over.
func city_terrain_root() -> Node:
	return _main.get_node_or_null("Terrain") if _main != null else null


## Outlines of the mapped water, for what a bridge must clear.
func city_water_outlines() -> Array:
	var out: Array = []
	if not _drawn_water_areas.is_empty():
		for a: Dictionary in _drawn_water_areas:
			out.append({"pts": a["points"], "area": {"ys": a.get("ys", PackedFloat32Array()), "grid": a.get("grid", {})}})
		return out
	for w: Variant in _water_data:
		if w is Dictionary and (w as Dictionary).get("points") is PackedVector2Array \
				and not (w as Dictionary).has("centerline") and (w["points"] as PackedVector2Array).size() >= 3:
			out.append({"pts": w["points"]})
	return out


## With streets drawn, mapped bridges stand on their own (phase 5b): what the carver
## needs to leave them out of the ground it keeps over a bed. {} = keep them all.
func bridge_rule_for_beds() -> Dictionary:
	if not city_streets_drawn():
		return {}
	return {"centre": SiteCentre.xz(self), "max_m": CityStreets.MAX_REACH_M,
		"max_tiles": CityStreets.max_tiles_for(_city.streets()._quality())}


## The carved streams a street may cross: [{pts, w (bank to bank, m), bed (m)}].
func city_stream_lines() -> Array:
	var out: Array = []
	var net := water_network()
	if net == null or not bool(net.layer.setting("carve_enabled")):
		return out
	for f: Dictionary in net.features():
		if not bool(f.get("carve", true)) or bool(f.get("covered", false)):
			continue
		var pts: Variant = f.get("points")
		var sec: Dictionary = f.get("section", {})
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 2:
			continue
		var modes: Array = f.get("modes", [])
		var bed := maxf(float(sec.get("bed_w", 2.0)), 0.4)
		var w := bed + 2.0 * float(sec.get("depth", 0.6)) * maxf(float(sec.get("bank_slope", 1.5)), 0.05)
		# Only the open stretches: a span that is a culvert or pipe already is under the ground.
		var run := PackedVector2Array()
		for i in (pts as PackedVector2Array).size():
			run.append(pts[i])
			var open := i < modes.size() and str(modes[i]) == "surface" if not modes.is_empty() else true
			if not open or i == (pts as PackedVector2Array).size() - 1:
				if run.size() >= 2:
					out.append({"pts": run, "w": w, "bed": bed})
				run = PackedVector2Array()
	return out


## Decks came or went: the map people walk by is made again.
func on_city_decks_changed() -> void:
	var b := _npc_bridge_cached()
	if b != null and b.has_method("notify_world_changed"):
		b.call("notify_world_changed")


## Where a resumed player stood when that was well above the ground.
var _resumed_up := Vector3.INF


## The decks are solid: who was saved on one, and fell to the road below because it
## was not there yet, is put back. Once, and only if they have not walked off.
func on_city_decks_built() -> void:
	var was := _resumed_up
	_resumed_up = Vector3.INF
	if was == Vector3.INF or _main == null:
		return
	var player := _main.get_node_or_null("Player") as CharacterBody3D
	var dk := deck_at(was.x, was.z, was.y)
	if player == null or dk.is_empty() or bool(player.get("is_riding")) \
			or Vector2(player.global_position.x - was.x, player.global_position.z - was.z).length() > 4.0 \
			or player.global_position.y > float(dk["y"]) - 0.5:
		return
	player.global_position = Vector3(was.x, float(dk["y"]) + 0.1, was.z)
	player.velocity = Vector3.ZERO
	if "fall_start_height" in player:
		player.set("fall_start_height", dk["y"])
		player.set("highest_point_during_fall", dk["y"])
	if "void_reference_y" in player:
		player.set("void_reference_y", dk["y"])


## What CityStreets grades the streets from, as plain data a worker may read:
## {} until the terrain and the roads are in.
func city_streets_inputs() -> Dictionary:
	if not _built or _main == null or _osm_vectors.is_empty():
		return {}
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null or _detail_surface_grid.is_empty() or water_areas_busy():
		return {}   # bridges need the water's level
	_ensure_tile_stack()
	if _height_field == null or not is_instance_valid(_height_field):
		_ensure_height_field(terrain)
	var ext := _detail_extent_m()
	return {"roads": get_osm_roads(), "buildings": _buildings_data, "centre": SiteCentre.xz(self),
		"sampler": make_water_ground_sampler(), "edit": _edit_tiles.clone(), "channel": _channel_tiles.clone(),
		"structure": _structure_tiles.clone(), "terrace": _terrace_tiles.clone(),
		"uv": _height_field.uv_params() if _height_field != null else Vector2(1.0 / maxf(ext, 1.0), 0.5),
		"detail_half": ext * 0.5}


## A video's camera for the street lights near it (null hands them back).
func street_lights_camera(cam: Camera3D) -> void:
	if not city_streets_drawn():
		return
	var l := _city.poles().lights()
	l.set_camera(cam)
	if cam != null:
		l.redraw_now()


## What CityPoles plans from (plain data for a worker); {} until the roads are in.
func city_pole_inputs() -> Dictionary:
	if not _built or _main == null or _osm_vectors.is_empty():
		return {}
	var gone: Array = _placed_prop_layer.get_replaced_building_indices() if _placed_prop_layer != null else []
	# A city has tens of thousands: copied in one go, the replaced ones left empty.
	var blds: Array = _buildings_data.duplicate()
	for i: Variant in gone:
		if int(i) >= 0 and int(i) < blds.size():
			blds[int(i)] = {}
	var water := []
	for w: Variant in _water_data:
		if w is Dictionary and (w as Dictionary).get("points") is PackedVector2Array:
			water.append(w["points"])
	return {"roads": get_osm_roads(), "buildings": blds, "centre": SiteCentre.xz(self), "water": water,
		"solids": _road_block_footprints(), "lat": _lat, "lon": _lon,
		"offset": Vector2(_osm_offset_east_m, -_osm_offset_north_m)}


## What TransmissionRuntime plans from (plain data for a worker): the far ground as it is
## drawn, and how far the detailed square reaches. {} until the ground is built.
func city_tower_inputs() -> Dictionary:
	if not _built or _main == null or _built_grid.is_empty() or _built_extent <= 0.0:
		return {}
	var ext := _detail_extent_m() if not _detail_surface_grid.is_empty() else 0.0
	return {"grid": _built_grid, "res": MESH_RES, "extent_m": _built_extent, "center": _built_center_elev,
		"detail_half": ext * 0.5, "half": minf(_built_extent * 0.5, CityRuntime.GRID_HALF_MAX_M),
		"offset": Vector2(_osm_offset_east_m, -_osm_offset_north_m)}


## Hand over street tiles graded off the main thread: each item {key, delta, md, src}
## (`md` / `src`: the tile's mesh built from `src`, the composed data it expected,
## or absent). Writes the city layer, composes, installs the meshes that still
## match and queues the rest. Returns how many meshes were taken as built.
func land_city_tiles(items: Array) -> int:
	_ensure_tile_stack()
	var t0 := Time.get_ticks_usec()
	var plants := city().plants()
	for it: Dictionary in items:
		plants.note(it["key"], _city_tiles.tile_data(it["key"]), it["delta"])
		_city_tiles.set_tile_data(it["key"], it["delta"])
	_sync_composed_tiles()
	var t1 := Time.get_ticks_usec()
	var taken := 0
	if _height_field != null and is_instance_valid(_height_field):
		for it: Dictionary in items:
			var ti := Time.get_ticks_usec()
			if it.has("md") and _height_field.install_built(it["key"], it["md"], it["src"]):
				taken += 1
			var tms := float(Time.get_ticks_usec() - ti) / 1000.0
			if tms > 3.0 and (city_commit_ms.get_or_add("slow_installs", []) as Array).size() < 8:
				(city_commit_ms["slow_installs"] as Array).append(
					"%s %.1f ms (#%d)" % [it["key"], tms, int(city_commit_ms.get("installs", 0))])
			city_commit_ms["installs"] = int(city_commit_ms.get("installs", 0)) + 1
		var t2 := Time.get_ticks_usec()
		_height_field.queue_dirty()
		_land_max("land_sync_ms", t1 - t0)
		_land_max("land_install_ms", t2 - t1)
		_land_max("land_dirty_ms", Time.get_ticks_usec() - t2)
	return taken


func _land_max(k: String, us: int) -> void:
	city_commit_ms[k] = maxf(float(city_commit_ms.get(k, 0.0)), snappedf(float(us) / 1000.0, 0.01))


## The streets moved the ground on `keys`: what stands there follows (props,
## the player, water, people), as an earthworks commit does. The broad ground is
## sunk separately, off the main thread (CityStreets: `detail_sink_job`).
var city_commit_ms := {}

## The parts of taking street tiles in, one a frame (CityStreets calls them in
## order): 0 actors and the basin memos, 1 props (a few ms a frame until done),
## 2 props on hosts, 3 the tile listeners, 4 the grass, 5 vehicles and people.
## Time per part is in city_commit_ms.
const CITY_COMMIT_PARTS := 6
const CITY_COMMIT_PROP_BUDGET_US := 2000
var _city_commit_prop_i := 0


func commit_city_tiles(keys: Array, fresh: bool) -> void:
	for part in CITY_COMMIT_PARTS:
		while commit_city_part(keys, fresh, part):
			pass


## One part; true while that part has more to do (call it again next frame).
func commit_city_part(keys: Array, fresh: bool, part: int) -> bool:
	if keys.is_empty():
		return false
	var t0 := Time.get_ticks_usec()
	var more := false
	match part:
		0:
			_city_commit_prop_i = 0
			if fresh:
				_reseat_actors_after_edit(keys)
			else:
				_invalidate_basin_caches()
		1:
			if _placed_prop_layer != null and _main != null:
				var gfn := Callable(self, "_ground_height_at")
				var props: Array = _placed_prop_layer.props
				while _city_commit_prop_i < props.size():
					var item: Variant = props[_city_commit_prop_i]
					_city_commit_prop_i += 1
					if not (item is Dictionary):
						continue
					var d: Dictionary = item
					if StructureEarthworks.is_on(d):
						continue
					var xz := Vector2(float(d.get("x", 0.0)), float(d.get("z", 0.0)))
					if not _xz_in_touched_tiles(xz, keys):
						continue
					var gy := _ground_height_at(xz.x, xz.y)
					var old_gy := float(d.get("ground_y", gy))
					if absf(gy - old_gy) > 0.01:
						d["ground_y"] = gy
						var tp := Time.get_ticks_usec()
						var node := PlacedPropRuntime.find_by_prop_id(_main, str(d.get("id", "")))
						if node != null and not (node.has_method("shift_height") and bool(node.call("shift_height", gy - old_gy))):
							PlacedPropRuntime.apply_record_to_prop(node, d, gfn)
						var pms := float(Time.get_ticks_usec() - tp) / 1000.0
						if pms > float(city_commit_ms.get("prop_ms", 0.0)):
							city_commit_ms["prop_ms"] = snappedf(pms, 0.01)
							city_commit_ms["prop"] = str(d.get("model_id", ""))
					if Time.get_ticks_usec() - t0 > CITY_COMMIT_PROP_BUDGET_US:
						more = _city_commit_prop_i < props.size()
						break
		2:
			if _placed_prop_layer != null and _main != null:
				PlacedPropHosts.settle(_main, _placed_prop_layer)
		3:
			_on_terrain_tiles_changed(keys)
		4:
			if _sward != null and is_instance_valid(_sward) and _city_tiles != null:
				for k: Vector2i in keys:
					_sward.invalidate_area(_city_tiles.tile_world_rect(k))
		5:
			if is_inside_tree():
				get_tree().call_group("vehicle_drive_runtimes", "forget_ground")
				city_commit_ms["vehicles_ms"] = snappedf(float(Time.get_ticks_usec() - t0) / 1000.0, 0.01)
				var bridge: Object = _npc_bridge_cached()
				if bridge != null and bridge.has_method("notify_world_changed"):
					bridge.call("notify_world_changed")
	var ms := snappedf(float(Time.get_ticks_usec() - t0) / 1000.0, 0.01)
	city_commit_ms[part] = maxf(float(city_commit_ms.get(part, 0.0)), ms)
	return more


## The NPC bridge is a RefCounted owned by the graph view, not a node in the tree.
func _npc_bridge_cached() -> Object:
	var sgv := _find_system_graph_view()
	return sgv.call("npc_population_bridge") if sgv != null and sgv.has_method("npc_population_bridge") else null


## Plain data to sink the broad ground on a worker ({} = nothing to do).
func detail_sink_job() -> Dictionary:
	var sig := _sink_signature()
	if sig == _detail_sink_sig or _detail_surface_grid.is_empty():
		return {}
	var grid := _detail_surface_grid
	var res := _detail_elev_cols
	return {"sig": sig, "grid": grid, "cols": _detail_elev_cols, "rows": _detail_elev_rows, "res": res,
		"ext": _detail_extent_m(), "ce": _built_center_elev, "composed": _sink_snapshot(),
		"headroom": TILE_SINK_HEADROOM_M, "mesh_res": DETAIL_MESH_RES}


func _sink_snapshot() -> TerrainEditTiles:
	_sink_snapshot_step(-1)
	return _sink_snap


## Brings the sink's own copy of the composed tiles up to date, for at most
## `budget_usec` (under 0 = until done). True once it is. The copy is filled tile
## by tile, the first time too, so a city's hundreds of tiles never land in one frame.
func _sink_snapshot_step(budget_usec: int) -> bool:
	var t0 := Time.get_ticks_usec()
	if _sink_snap == null:
		_sink_snap = TerrainEditTiles.new()
		_sink_snap.cell_m = _composed_tiles.cell_m
		_sink_snap.tile_cells = _composed_tiles.tile_cells
		_sink_snap_stale.clear()
		for k: Vector2i in _composed_tiles._tiles.keys():
			_sink_snap_stale[k] = true
	var n := 0
	for k: Vector2i in _sink_snap_stale.keys():
		var a := _composed_tiles.tile_data(k)
		if a.is_empty():
			_sink_snap._tiles.erase(k)
		else:
			_sink_snap._tiles[k] = a.duplicate()
		_sink_snap_stale.erase(k)
		n += 1
		if budget_usec >= 0 and n % 8 == 0 and int(Time.get_ticks_usec() - t0) >= budget_usec:
			break
	return _sink_snap_stale.is_empty()


## CityStreets: true once `detail_sink_job()` can be asked without a long step
## (its copy of the tiles is up to date, or there is nothing to do).
func detail_sink_ready(budget_usec: int) -> bool:
	if _detail_surface_grid.is_empty() or _sink_signature() == _detail_sink_sig:
		return true
	return _sink_snapshot_step(budget_usec)


## Main thread: put a finished sink job in place. False when the ground moved
## meanwhile (the next job does it again).
func apply_detail_sink_job(job: Dictionary) -> bool:
	if _main == null or str(job.get("sig", "")) != _sink_signature():
		return false
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	var dg := terrain.get_node_or_null("DetailGround") as MeshInstance3D if terrain != null else null
	var cs := terrain.get_node_or_null("DetailCollision/CollisionShape3D") as CollisionShape3D if terrain != null else null
	if dg == null or cs == null:
		return false
	var t0 := Time.get_ticks_usec()
	dg.mesh = job["mesh"]
	var t1 := Time.get_ticks_usec()
	cs.shape = job["shape"]
	city_commit_ms["sink_mesh_ms"] = snappedf(float(t1 - t0) / 1000.0, 0.01)
	city_commit_ms["sink_shape_ms"] = snappedf(float(Time.get_ticks_usec() - t1) / 1000.0, 0.01)
	_detail_sink_sig = str(job["sig"])
	_detail_drawn_grid = job["sunk"]
	_detail_drawn_res = int(job["res"])
	_drawn_ground_rev += 1
	return true


## The streets' drop under the drawn tile mesh (D5); TerrainHeightField.mesh_drop_fn.
func _city_mesh_drop(key: Vector2i) -> PackedFloat32Array:
	if _city == null or not is_instance_valid(_city):
		return PackedFloat32Array()
	return _city.streets().drop_for(key)


## Where snow can lie (F-051 Phase 1): the hold maps for the terrain shader. A child made on first ask;
## it does nothing until snow lies and the map has loaded.
func snow() -> SnowRuntime:
	if _snow == null or not is_instance_valid(_snow):
		_snow = SnowRuntime.new()
		_snow.name = SnowRuntime.NODE_NAME
		_snow.setup(self, _main)
		add_child(_snow)
	return _snow


var _snow: SnowRuntime = null


## The detail DEM as it came, before it is resampled down to the mesh's 256 x 256 (the near hold map wants
## every one of its vertices). A square grid only; anything else says nothing.
func _hand_detail_to_snow(grid: PackedFloat32Array, cols: int, rows: int) -> void:
	if cols != rows or cols < 8 or grid.size() != cols * rows:
		return
	snow().set_grids({}, {"grid": grid, "res": cols, "half_m": _detail_half_extent})


## The hi-res patch's grid as its mesh was last built: resampled, and SUNK under edited tiles.
var _detail_drawn_grid := PackedFloat32Array()
var _detail_drawn_res := 0
## Moves whenever the ground on screen may have changed (a grid recomposed, a tile edited, a new sink).
var _drawn_ground_rev := 0
var _snow_tile_rev := -1
var _snow_tile_edited: Dictionary = {}


func drawn_ground_rev() -> int:
	return _drawn_ground_rev


## The ground as drawn, for the snow skin's window at `origin` (SnowGround's `inp`, the terrain half): the
## grids by reference, and the composed deltas of the edited tiles the window touches. Read-only on a worker.
func snow_ground_inputs(origin: Vector2) -> Dictionary:
	_sync_composed_tiles()
	var tiles := {}
	if _composed_tiles != null:
		# Which tiles are drawn is asked once per change of the ground (a whole tile is read to answer).
		if _snow_tile_rev != _drawn_ground_rev:
			_snow_tile_rev = _drawn_ground_rev
			_snow_tile_edited.clear()
		for key: Vector2i in SnowGround.tile_keys(origin):
			if not _composed_tiles.has_tile(key):
				continue
			if not _snow_tile_edited.has(key):
				_snow_tile_edited[key] = _composed_tiles.tile_has_edits(key)
			if bool(_snow_tile_edited[key]):
				tiles[key] = _composed_tiles.tile_data(key)
	var out := {"center": _built_center_elev, "tiles": tiles,
		"coarse": {"grid": _built_grid, "res": MESH_RES, "extent_m": _built_extent}}
	if _detail_drawn_res > 1 and _detail_drawn_grid.size() == _detail_drawn_res * _detail_drawn_res \
			and not _detail_surface_grid.is_empty():
		out["detail"] = {"grid": _detail_drawn_grid, "res": _detail_drawn_res, "extent_m": _detail_extent_m()}
	if not tiles.is_empty():
		var sampler := make_water_ground_sampler()
		out["base"] = Callable(sampler, "base_at")
		out["sampler"] = sampler
	return out


## A number that moves when what `snow_sources` would return may have (cheap: asked twice a second).
func snow_sources_sig() -> int:
	var wn := get_node_or_null("WaterNetwork")
	var ew := _earthworks_or_null()
	var parts: Array = [_buildings_data.size(), get_osm_roads().size(), _water_data.size(),
		_drawn_water_areas.size(), ground_covers().rev, _veg_pick_rev,
		_vegetation_layer.get_instance_id() if _vegetation_layer != null else 0,
		_auto_veg_layer.get_instance_id() if _auto_veg_layer != null and _auto_veg_generated else 0,
		int(wn.get("_rev")) if wn != null and wn.get("_rev") != null else 0,
		ew.holes.size() if ew != null else 0, ew.sink_rev if ew != null else 0,
		placement.road_dicts().size() if placement != null else 0]
	if _placed_prop_layer != null:
		parts.append(_placed_prop_layer.props.size())
		for item in _placed_prop_layer.props:
			if item is Dictionary and (item as Dictionary).get("building_spec") is Dictionary:
				var d: Dictionary = item
				parts.append([d.get("x", 0.0), d.get("z", 0.0), d.get("yaw", 0.0), d.get("packed", false)])
	return hash(parts)


## What keeps the snow skin off the ground (F-051 Phase 3), as outlines in world metres:
##   blocked   no skin: mapped houses, drawn houses and what stands round them, water, streams, openings
##   ploughed  a thin skin: roads, and painted asphalt, concrete and pavers
##   crowns    (x, z, radius) of every conifer: less snow reaches the ground under one
## Look only. Props and camps are left to the cover map (what stands under a roof has no snow).
func snow_sources() -> Dictionary:
	var blocked: Array = []
	var ploughed: Array = []
	for b in _buildings_data:
		if not (b is Dictionary):
			continue
		var pts: Variant = (b as Dictionary).get("points")
		if pts is PackedVector2Array and (pts as PackedVector2Array).size() >= 3 \
				and not is_building_replaced(int((b as Dictionary).get("idx", -1))):
			blocked.append(pts)
	for w in _water_data:
		if w is Dictionary:
			var wp: Variant = (w as Dictionary).get("points")
			if wp is PackedVector2Array and (wp as PackedVector2Array).size() >= 3:
				blocked.append(wp)
	for a in _drawn_water_areas:
		if a is Dictionary:
			var ap: Variant = (a as Dictionary).get("poly")
			if ap is PackedVector2Array and (ap as PackedVector2Array).size() >= 3:
				blocked.append(ap)
	var wn := get_node_or_null("WaterNetwork")
	if wn != null and wn.has_method("features"):
		for f in (wn.call("features") as Array):
			if not (f is Dictionary):
				continue
			var fp: Variant = (f as Dictionary).get("points")
			var sec: Variant = (f as Dictionary).get("section")
			if fp is PackedVector2Array and (fp as PackedVector2Array).size() >= 2:
				var half := 1.0
				if sec is Dictionary:
					half = maxf(float((sec as Dictionary).get("bed_w", 2.0)) * 0.5, 0.75)
				var strip := TerrainRoadFlatten.road_corridor_polygon(fp, half)
				if strip.size() >= 3:
					blocked.append(strip)
	var ew := _earthworks_or_null()
	if ew != null:
		for h in ew.holes:
			if h is Dictionary and (h as Dictionary).get("poly") is PackedVector2Array:
				blocked.append((h as Dictionary)["poly"])
	for hs in house_nav_houses():
		var xf: Transform3D = hs["xf"]
		var doc: Dictionary = hs["doc"]
		var rings: Array = [HouseDoc.footprint(doc)]
		for o in (doc.get("outdoor", []) as Array):
			if o is Dictionary:
				rings.append(HouseOutdoor.poly_of(o))
		for ring in rings:
			var r: PackedVector2Array = ring
			if r.size() < 3:
				continue
			var world := PackedVector2Array()
			for q in r:
				var w3 := xf * Vector3(q.x, 0.0, q.y)
				world.append(Vector2(w3.x, w3.z))
			blocked.append(world)
	var roads: Array = get_osm_roads().duplicate()
	roads.append_array(get_festival_roads())
	for rd in roads:
		if rd is Dictionary:
			var rp: PackedVector2Array = (rd as Dictionary).get("points", PackedVector2Array())
			var strip2 := TerrainRoadFlatten.road_corridor_polygon(rp, float((rd as Dictionary).get("half_width_m", 4.0)))
			if strip2.size() >= 3:
				ploughed.append(strip2)
	for c in ground_covers().sources():
		var kind := GroundCoverLayer.KINDS[clampi(int((c as Dictionary)["kind"]), 0, GroundCoverLayer.KINDS.size() - 1)]
		if kind in ["asphalt", "concrete", "pavers"]:
			ploughed.append((c as Dictionary)["poly"])
	var crowns := PackedFloat32Array()
	var bulks: Array = []
	if _vegetation_layer != null:
		bulks.append(["painted", _vegetation_layer.bulk])
	if _auto_veg_layer != null and _auto_veg_generated and _terrain_config().show_auto_vegetation:
		bulks.append(["auto", _auto_veg_layer.bulk])
	for pair: Array in bulks:
		var bulk: Dictionary = pair[1]
		for slot in bulk:
			var species := _veg_species_of(str(pair[0]), str(slot))
			if VegSpeciesCatalog.mesh_family(species) != "pine":
				continue
			var recs: Variant = bulk[slot]
			if not (recs is Array):
				continue
			var nominal := _veg_nominal(species)
			var nominal_h := maxf(float(nominal["height_m"]), 0.1)
			for rec in (recs as Array):
				if not (rec is Dictionary):
					continue
				var grow := _veg_plant_height(str(slot), rec) / nominal_h
				crowns.append(float((rec as Dictionary).get("x", 0.0)))
				crowns.append(float((rec as Dictionary).get("z", 0.0)))
				crowns.append(clampf(float(nominal["crown_m"]) * 0.5 * grow, 0.8, 9.0))
	return {"blocked": blocked, "ploughed": ploughed, "crowns": crowns}


## House records changed (RuinRuntime): only the blocks those houses stand in
## are built again, on the street's own materials. `all` (a painted region)
## builds the street afresh.
func rebuild_street_for_ruins(tags: PackedStringArray, all: bool) -> void:
	if _main == null or _buildings_data.is_empty() or _buildings_root == null \
			or not is_instance_valid(_buildings_root):
		return   # no street drawn; the next one is built with the records
	if not all and tags.is_empty():
		return   # nothing named: building every block here would draw the street twice
	var styled := _styled_building_indices()
	if all or not _buildings_root.has_meta("visited"):
		_attach_buildings()
		return
	for idx in styled:
		if tags.has(styled[idx]):
			_rebuild_custom_building(int(idx), styled[idx])
	var keys := RuinRuntime.blocks_of_tags(tags)
	var excluded: Array = _placed_prop_layer.get_replaced_building_indices().duplicate() \
		if _placed_prop_layer != null else []
	excluded.append_array(styled.keys())
	var shadows := true
	if _main.has_method("get_building_shadows_enabled"):
		shadows = _main.get_building_shadows_enabled()
	var has_detail := not _detail_surface_grid.is_empty()
	var fresh := BuildingBuilder.build_buildings_node(
		_features_intersecting_square(_buildings_data, _detail_half_extent), _built_grid,
		MESH_RES, _built_extent, _built_center_elev, _drape, _detail_drape,
		_detail_extent_m(), _built_extent, _detail_surface_grid,
		_detail_elev_cols if has_detail else 0, _detail_elev_rows if has_detail else 0,
		excluded, shadows, get_street_style(), ruins().own_callable(), keys,
		int(_buildings_root.get_meta("visited")))
	var mats: Array = []
	for mi in BuildingBuilder.block_meshes(_buildings_root):
		if mats.is_empty():
			mats = [mi.get_surface_override_material(0), mi.get_surface_override_material(1)]
		for key: Vector2i in keys:
			if mi.name == BuildingBuilder.block_name(key):
				_buildings_root.remove_child(mi)
				mi.free()
				break
	if fresh != null:
		for mi in BuildingBuilder.block_meshes(fresh):
			fresh.remove_child(mi)
			_buildings_root.add_child(mi)
			for i in mats.size():
				mi.set_surface_override_material(i, mats[i])
		fresh.free()
	_buildings_built_sig = _buildings_attach_signature()
	_apply_cached_geometry_visibility()


## The world's street style (BuildingStylePacks id) for every merged OSM house.
func get_street_style() -> String:
	if _building_style_layer == null:
		return BuildingStylePacks.DEFAULT_ID
	return _building_style_layer.street_style


## Set the street style, save it with the building styles, rebuild the merged
## mesh. Styled hero buildings keep their own look.
func set_street_style(id: String) -> bool:
	if _building_style_layer == null or not BuildingStylePacks.has(id):
		return false
	if _building_style_layer.street_style == id:
		return true
	_building_style_layer.street_style = id
	_building_style_layer.save(_lat, _lon)
	_attach_buildings()
	return true


## idx -> stable tag for every building carrying a style override. Prop-replaced
## buildings stay with the prop (the model wins over a style record).
## The height the merged street seats a footprint at (BuildingBuilder's own
## rule on the grids the street was built from). The hero ruins stand on it.
func street_base_y(poly: PackedVector2Array) -> float:
	if _built_grid.is_empty():
		var y := -INF
		for q in poly:
			y = maxf(y, _ground_height_at(q.x, q.y))
		return y if y != -INF else 0.0
	var detail_cols := _detail_elev_cols if not _detail_surface_grid.is_empty() else 0
	var detail_rows := _detail_elev_rows if not _detail_surface_grid.is_empty() else 0
	return BuildingBuilder.footprint_base_y(poly, _built_grid, MESH_RES, _built_extent, _built_center_elev,
		_detail_surface_grid, detail_cols, detail_rows,
		_detail_extent_m() if not _detail_surface_grid.is_empty() else 0.0)


## Map houses that are NOT on the merged street: {building idx: true} (a placed
## prop stands in for it, or it has a style of its own).
func street_excluded_indices() -> Dictionary:
	var out := {}
	if _placed_prop_layer != null:
		for i in _placed_prop_layer.get_replaced_building_indices():
			out[int(i)] = true
	for i in _styled_building_indices():
		out[int(i)] = true
	return out


func _styled_building_indices() -> Dictionary:
	var out: Dictionary = {}
	if _building_style_layer == null or _building_style_layer.styles.is_empty():
		return out
	for item in _buildings_data:
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var pts: Variant = d.get("points", PackedVector2Array())
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
			continue
		var tag := BuildingBuilder.building_tag(pts)
		if not _building_style_layer.has_style(tag):
			continue
		var idx := int(d.get("idx", -1))
		if _placed_prop_layer != null and _placed_prop_layer.is_building_replaced(idx):
			continue
		out[idx] = tag
	return out


func _attach_custom_buildings(terrain: Node, styled: Dictionary,
		enable_shadows: bool = true) -> void:
	if styled.is_empty():
		return
	var detail_cols := _detail_elev_cols if not _detail_surface_grid.is_empty() else 0
	var detail_rows := _detail_elev_rows if not _detail_surface_grid.is_empty() else 0
	var root := Node3D.new()
	root.name = "BuildingsCustom"
	for idx in styled:
		var d := _find_building_record(int(idx))
		if d.is_empty():
			continue
		var tag: String = styled[idx]
		var style: Dictionary = _building_style_layer.get_style(tag)
		var mi := BuildingBuilder.build_single_building(
			d, style,
			_built_grid, MESH_RES, _built_extent, _built_center_elev,
			_detail_surface_grid, detail_cols, detail_rows,
			_detail_extent_m(), enable_shadows, get_street_style(), _ruin_color(d, tag))
		if mi != null:
			mi.name = "B_%s" % tag
			_apply_styled_wall_material(mi, style)
			root.add_child(mi)
	if root.get_child_count() == 0:
		root.free()
		return
	terrain.add_child(root)
	_custom_buildings_root = root


## A styled house's own ruin record, packed (all zeros = none).
func _ruin_color(d: Dictionary, tag: String) -> Color:
	var poly: PackedVector2Array = d.get("points", PackedVector2Array())
	return ruins().own_color(tag, BuildingBuilder.poly_centroid(poly))


## Facade textures for styled hero buildings: PNG/JPG dropped by the user (or
## tools/generate_facades.py) into user://maps/facade_textures/, referenced by
## file name in style["wall_texture"] with real-world tile size
## style["wall_tex_w_m"]/["wall_tex_h_m"]. Missing/unreadable → warn once,
## procedural wall (the style's wall_mode) stays.
const FACADE_TEX_DIR := "user://maps/facade_textures"
var _facade_tex_cache: Dictionary = {}   # file -> Texture2D or null (negative-cached)


func _apply_styled_wall_material(mi: MeshInstance3D, style: Dictionary) -> void:
	var file := str(style.get("wall_texture", ""))
	if file.is_empty():
		return
	var tex := _facade_texture(file)
	if tex == null:
		return
	var size := Vector2(
		clampf(TerrainBuilder.dict_float(style, "wall_tex_w_m", 4.0), 0.5, 50.0),
		clampf(TerrainBuilder.dict_float(style, "wall_tex_h_m", 3.0), 0.5, 50.0))
	mi.set_surface_override_material(0, BuildingBuilder.make_wall_material(tex, size))


func _facade_texture(file: String) -> Texture2D:
	if _facade_tex_cache.has(file):
		return _facade_tex_cache[file]
	var path := "%s/%s" % [FACADE_TEX_DIR, file.get_file()]
	var tex: Texture2D = null
	if FileAccess.file_exists(path):
		var img := Image.new()
		if img.load(path) == OK:
			img.generate_mipmaps()
			tex = ImageTexture.create_from_image(img)
	if tex == null:
		push_warning("TerrainLoader: facade texture missing/unreadable: %s" % path)
	_facade_tex_cache[file] = tex
	return tex


static func list_facade_textures() -> PackedStringArray:
	var out := PackedStringArray()
	var dir := DirAccess.open(FACADE_TEX_DIR)
	if dir == null:
		return out
	for f in dir.get_files():
		var ext := f.get_extension().to_lower()
		if ext == "png" or ext == "jpg" or ext == "jpeg":
			out.append(f)
		if out.size() >= 64:
			break
	return out


func _find_building_record(building_idx: int) -> Dictionary:
	for item in _buildings_data:
		if item is Dictionary and int((item as Dictionary).get("idx", -1)) == building_idx:
			return item
	return {}


func _attach_water() -> void:
	if _main == null:
		return
	_retire_water_job()
	var cfg := _terrain_config()
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null:
		return
	var old := terrain.get_node_or_null("Water")
	if old != null:
		# Detach synchronously: queue_free() alone is deferred to frame end, and
		# water is re-draped once per load layer (10 call sites), so the old and
		# the new surfaces would otherwise be drawn over each other for a frame.
		old.name = "WaterOld"
		terrain.remove_child(old)
		old.queue_free()
	_water_root = null
	if not cfg.show_water or _water_data.is_empty():
		_set_drawn_water_areas([])
		_request_water_network_rebuild()
		return
	if _footing_grid.is_empty():
		_footing_grid = _compose_terrain_grids()["footing"]
	var detail_res := _detail_elev_cols if not _detail_surface_grid.is_empty() else 0
	var coarse_elev := _built_grid if not _built_grid.is_empty() else _footing_grid
	# Lakes drape onto the EDITED surface (player sculpt + carved channels), not
	# the edit-free grids — a pond bank or river reach that was cut used to float.
	WaterBuilder.ground_delta_fn = Callable(self, "_edit_tile_delta")
	# A still body's level is read off its banks WITHOUT the channel layer: that
	# layer holds the bed and banks carved to the level (ChannelCarver beds).
	WaterBuilder.level_delta_fn = Callable(self, "player_ground_delta_at")
	# Waterway LINES (anything with a centreline) are drawn by the WaterNetwork
	# as level surfaces in their carved channels; WaterBuilder keeps the still
	# water (lakes, ponds, riverbank polygons). The lines still tell a river
	# area where it drains (they are drawn downstream).
	var still_only: Array = []
	var water_lines: Array = []
	var strip_lines: Array = []
	for item in _water_data:
		if item is Dictionary and (item as Dictionary).has("centerline"):
			var cl: Variant = (item as Dictionary)["centerline"]
			if cl is PackedVector2Array:
				water_lines.append(cl)
				if not bool((item as Dictionary).get("covered", false)) \
						and not bool((item as Dictionary).get("culvert", false)):
					strip_lines.append(cl)
			continue
		still_only.append(item)
	# A gauged lake is drawn by ShorelineHistory's level plane instead.
	still_only = shoreline_history().filter_still(still_only)
	# Bays and estuaries are the sea's while the tide-following plane stands.
	if bool(_coast_coarse.get("sea", false)):
		still_only = coast().filter_still(still_only)
	# The grids are solved on a worker (WaterBuilder.AreaJob): lakes show the
	# flat outline until they land, rivers appear when they do. The worker's
	# ground is the base DEM plus the player's edits, terraces and structures,
	# WITHOUT the carved channels (they run through the river; the water must
	# not sink into them).
	_ensure_tile_stack()
	var node := WaterBuilder.build_water_node(
		still_only, coarse_elev, MESH_RES, _built_extent, _built_center_elev,
		_detail_surface_grid, detail_res, _detail_extent_m(), _seam_feather_m, SiteCentre.xz(self),
		{"async": true, "lines": water_lines, "strip_lines": strip_lines,
			"mouth_bed_fn": Callable(self, "_stream_bed_near"),
			"bed_half_m": _water_bed_half_m(),
			"layers": [_edit_tiles.clone(), _structure_tiles.clone(), _terrace_tiles.clone()]})
	WaterBuilder.ground_delta_fn = Callable()
	WaterBuilder.level_delta_fn = Callable()
	_set_drawn_water_areas(WaterBuilder.last_drawn_areas if node != null else [])
	if node == null:
		_request_water_network_rebuild()
		return
	terrain.add_child(node)
	_water_root = node
	if node.has_meta("area_job"):
		_water_job = node.get_meta("area_job") as WaterBuilder.AreaJob
	print("TerrainLoader: draped %d OSM water polygons" % _water_data.size())
	_request_water_network_rebuild()
	_refresh_pond_level_handles()


## Half the side of the square in which the water network shapes the beds and
## banks of mapped water (0 = it does not).
func _water_bed_half_m() -> float:
	var wn := get_node_or_null("WaterNetwork") as WaterNetwork
	if wn == null or wn.layer == null or _detail_surface_grid.is_empty():
		return 0.0
	if not bool(wn.layer.setting("carve_enabled")) or not bool(wn.layer.setting("shape_water_beds")):
		return 0.0
	return maxf(_detail_extent_m() * 0.5 - ChannelCarver.PATCH_MARGIN_M, 0.0)


## Bed height of the carved stream channel at `p` (NAN where none runs).
func _stream_bed_near(p: Vector2) -> float:
	var wn := get_node_or_null("WaterNetwork") as WaterNetwork
	return NAN if wn == null else wn.stream_bed_near(p)


## The water areas still being solved (WaterBuilder.AreaJob), or null.
var _water_job: WaterBuilder.AreaJob = null
## Jobs a newer attach replaced: cancelled, and waited for before they go.
var _water_old_jobs: Array = []


## True while the water's grids are still being solved on the worker.
func water_areas_busy() -> bool:
	return _water_job != null


## A new attach (or the end of the scene) drops the running job: it is told to
## stop and kept to be waited for, never freed under its worker.
func _retire_water_job() -> void:
	if _water_job != null:
		_water_job.cancel()
		_water_old_jobs.append(_water_job)
		_water_job = null


func _wait_water_jobs() -> void:
	_retire_water_job()
	for j in _water_old_jobs:
		(j as WaterBuilder.AreaJob).wait()
	_water_old_jobs.clear()


## Every frame: lands a finished solve and reaps the cancelled ones.
func _poll_water_jobs() -> void:
	if not _water_old_jobs.is_empty():
		var keep: Array = []
		for j in _water_old_jobs:
			var oj := j as WaterBuilder.AreaJob
			if oj.is_done():
				oj.wait()
			else:
				keep.append(oj)
		_water_old_jobs = keep
	if _water_job == null or not _water_job.is_done():
		return
	var job := _water_job
	_water_job = null
	if _water_root == null or not is_instance_valid(_water_root) or job.root != _water_root:
		job.wait()
		return
	# The grids are in: real lakes replace the flat ones, the rivers appear, and
	# the stream strip yields to them (the areas it left out are new).
	var areas := WaterBuilder.finish_job(_water_root, job)
	_flow_pushed = PackedFloat32Array()
	_set_drawn_water_areas(areas)
	print("TerrainLoader: water areas solved in %.0f ms (%d drawn)" % [job.ms, areas.size()])
	_request_water_network_rebuild()


## The open-water areas WaterBuilder drew last (see WaterBuilder.last_drawn_areas).
## The stream network leaves its strip out inside them.
var _drawn_water_areas: Array = []


func drawn_water_areas() -> Array:
	return _drawn_water_areas


func _set_drawn_water_areas(areas: Array) -> void:
	_drawn_water_areas = areas
	var wn := get_node_or_null("WaterNetwork") as WaterNetwork
	if wn != null:
		wn.on_drawn_areas_changed()


## Procedurally populate the empty street blocks of a dense city grid (Black Rock
## City and the like) with camp structures + coloured night lights. Gated on
## street density + the generate_camps option, deterministic by lat/lon so saves
## and resumes reproduce the same city. Mirrors _attach_buildings/_attach_water.
func _attach_camps() -> void:
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null:
		print("TerrainLoader._attach_camps: no Terrain node")
		return
	_remove_existing_camps()
	var cfg := _terrain_config()
	if not cfg.generate_camps:
		print("TerrainLoader._attach_camps: generate_camps disabled in config")
		return
	var all_roads: Array = _osm_vectors.get("roads", []) as Array
	# Core annular streets only — Gate Road / airport / service spurs seed no camps.
	var roads: Array = BrcCampGenerator.filter_camp_streets(all_roads)
	if BrcCampGenerator.count_road_points(roads) < BrcCampGenerator.MIN_ROAD_SEGMENTS:
		roads = all_roads
	var road_pts := BrcCampGenerator.count_road_points(roads)
	print("TerrainLoader._attach_camps: roads=%d city_streets=%d road_pts=%d (need>=%d)" % [
		all_roads.size(), roads.size(), road_pts, BrcCampGenerator.MIN_ROAD_SEGMENTS])
	if road_pts < BrcCampGenerator.MIN_ROAD_SEGMENTS:
		print("TerrainLoader._attach_camps: not enough road points — skipping auto-generate")
		print("  Tip: open camp scatter UI (C key) and use BRC Auto or draw a selection")
		return
	if _footing_grid.is_empty():
		_footing_grid = _compose_terrain_grids()["footing"]
	# Prefer the hi-res detail grid for camp height inside the 3 km patch.
	var height_grid := _footing_grid
	var height_res := MESH_RES
	var height_extent := _built_extent
	if not _detail_surface_grid.is_empty() and _detail_elev_cols > 1:
		height_grid = _detail_surface_grid
		height_res = _detail_elev_cols
		height_extent = _detail_extent_m()
	var seed := _camp_seed()
	# Scatter only where OSM road/building data was actually fetched — using
	# _detail_half_extent alone (which the player can now size independently of
	# _osm_half_extent) either wastes the outer ring on guaranteed-empty cells or,
	# if OSM's extent is the smaller of the two, silently clips real roads out of
	# the mask, both of which read as camps not matching the real city layout.
	var camp_area_half := minf(_detail_half_extent, _osm_half_extent)
	# Clip to the city-street hull so camps stop at the outer ring (not Gate /
	# airport roads that survive inside the OSM fetch radius).
	var city_clip := BrcCampGenerator.compute_city_area(roads)
	print("TerrainLoader._attach_camps: generating (seed=%d, height_grid_size=%d, extent=%.0f, area_half=%.0f, clip_pts=%d)" % [
		seed, height_grid.size(), height_extent, camp_area_half, city_clip.size()])
	var node := BrcCampGenerator.build_camps_node(
		roads, _buildings_data, height_grid, height_res, height_extent,
		_built_center_elev, camp_area_half, seed, _load_camp_profiles(), _main,
		city_clip, BrcCampGenerator.FILL_PROBABILITY, 0.0, 0.9, 1.18, 1.0,
		cfg.camp_exclusion_r)
	if node == null:
		print("TerrainLoader._attach_camps: build_camps_node returned null")
		return
	terrain.add_child(node)
	_camps_root = node
	_apply_cached_geometry_visibility()
	var stats: Dictionary = node.get_meta("stats", {})
	print("TerrainLoader._attach_camps: done — %s" % str(stats))


## Deterministic per-site seed so a reload/resume rebuilds the same camp layout.
func _camp_seed() -> int:
	return hash("%.5f,%.5f" % [_lat, _lon])


## camp_profile_*.tres keyed by class_id; reused for component sizes + GLB art.
func _load_camp_profiles() -> Dictionary:
	if not _camp_profiles.is_empty():
		return _camp_profiles
	var paths := [
		"res://vegetation/camp_profile_shade_structure.tres",
		"res://vegetation/camp_profile_rv.tres",
		"res://vegetation/camp_profile_car.tres",
		"res://vegetation/camp_profile_popup_tent.tres",
		"res://vegetation/camp_profile_camping_tent.tres",
	]
	for p in paths:
		var prof := load(p) as CampScatterProfile
		if prof != null:
			_camp_profiles[String(prof.class_id)] = prof
	return _camp_profiles


func set_camp_exclusion_r(metres: float) -> void:
	_save_terrain_config_value("camp_exclusion_r", metres)


func set_generate_camps(on: bool) -> void:
	_save_terrain_config_value("generate_camps", on)
	if not _built:
		return
	if on:
		_notify_options_status("Generating camps …", "busy")
		_attach_camps()
		_notify_options_status("Camps generated", "ok")
	else:
		_remove_existing_camps()
		_notify_options_status("Camps removed", "ok")


## Return the OSM road array for the current map (for the camp scatter UI).
func get_osm_roads() -> Array:
	return _osm_vectors.get("roads", []) as Array


## Loaded building footprints: [{idx, points (world XZ metres), height_m,
## tags, roof}]. Mirrors get_osm_roads for consumers that need real geometry
## rather than the idx/tag summaries (NPC navigation obstacle stamping).
func get_osm_buildings() -> Array:
	return _buildings_data


## Still-water bodies as world-XZ polygons (ponds/lakes — NOT rivers, which
## are fordable). Used as navigation obstacles.
func get_still_water_polygons() -> Array:
	var out: Array = []
	for item in _water_data:
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		# WaterBuilder._is_flowing is private; FLOWING_KINDS is the public form.
		if str(d.get("kind", "")) in WaterBuilder.FLOWING_KINDS:
			continue
		var pts: Variant = d.get("points", PackedVector2Array())
		if pts is PackedVector2Array and (pts as PackedVector2Array).size() >= 3:
			out.append(pts)
	return out


## Convex hull of core city streets — the camp scatter UI's "BRC Auto" area.
## For BRC this is an annular-sector outline (not a radial-percentile hull).
func get_brc_city_area() -> PackedVector2Array:
	var roads := get_osm_roads()
	if roads.is_empty():
		return PackedVector2Array()
	return BrcCampGenerator.compute_city_area(roads)


## Generate camps within the given local-metre polygon with custom parameters.
## Returns number of structures placed (0 on failure).
## Replaces any existing Camps node.
func generate_camps_in_polygon(poly: PackedVector2Array, params: Dictionary) -> int:
	if not _built or _main == null:
		return 0
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null:
		return 0
	_remove_existing_camps()

	var all_roads: Array = _osm_vectors.get("roads", []) as Array
	var roads: Array = BrcCampGenerator.filter_camp_streets(all_roads)
	if BrcCampGenerator.count_road_points(roads) < 40:
		roads = all_roads
	var density := float(params.get("density", BrcCampGenerator.FILL_PROBABILITY))
	var mix_bias := float(params.get("mix_bias", 0.0))
	var scale_min := float(params.get("scale_min", 0.9))
	var scale_max := float(params.get("scale_max", 1.18))
	var light_density := float(params.get("light_density", 1.0))
	var use_seed := int(params.get("seed", _camp_seed()))
	var excl_r := float(params.get("exclusion_radius_m", _terrain_config().camp_exclusion_r))
	var plot_depth := float(params.get("plot_depth_m", BrcCampGenerator.PLOT_DEPTH_M))
	var scatter_step := float(params.get("scatter_step_m", BrcCampGenerator.SCATTER_STEP_M))
	var light_lod := float(params.get("light_lod_m", -1.0))
	var max_lights := int(params.get("max_pool_lights", -1))

	if _footing_grid.is_empty():
		_footing_grid = _compose_terrain_grids()["footing"]
	var height_grid := _footing_grid
	var height_res := MESH_RES
	var height_extent := _built_extent
	if not _detail_surface_grid.is_empty() and _detail_elev_cols > 1:
		height_grid = _detail_surface_grid
		height_res = _detail_elev_cols
		height_extent = _detail_extent_m()

	var node := BrcCampGenerator.build_camps_node(
		roads, _buildings_data, height_grid, height_res, height_extent,
		_built_center_elev, minf(_detail_half_extent, _osm_half_extent), use_seed,
		_load_camp_profiles(), _main,
		poly, density, mix_bias, scale_min, scale_max, light_density, excl_r,
		plot_depth, scatter_step, light_lod, max_lights)
	if node == null:
		return 0
	terrain.add_child(node)
	_camps_root = node
	_apply_cached_geometry_visibility()
	var stats: Dictionary = node.get_meta("stats", {})
	return int(stats.get("structures", 0))


## Toggle the camp scatter UI panel (called from terrain_options "Edit camps" button).
func toggle_camp_scatter_ui() -> void:
	if _camp_scatter_ui != null:
		_camp_scatter_ui.toggle_mode()


## Remove the current camp city node.
func clear_camps() -> void:
	_remove_existing_camps()


## Free every camp node under Terrain, not just the one named exactly "Camps".
## Because queue_free() is deferred, regenerating before the old node is gone
## makes Godot rename the new node "Camps2"/"Camps3"…; a name-only lookup then
## leaves those strays behind (the "cached camps persist after Clear" bug). We
## detach immediately (remove_child frees the name) and also drop the tracked
## reference, so a regen right after never collides and Clear removes everything.
func _remove_existing_camps() -> void:
	var terrain := _main.get_node_or_null("Terrain") if _main != null else null
	if terrain != null:
		var doomed: Array = []
		for child in terrain.get_children():
			if String(child.name).begins_with("Camps"):
				doomed.append(child)
		for child in doomed:
			terrain.remove_child(child)
			child.queue_free()
	if is_instance_valid(_camps_root):
		var parent := _camps_root.get_parent()
		if parent != null:
			parent.remove_child(_camps_root)
		_camps_root.queue_free()
	_camps_root = null


## ---------------------------------------------------------------------------
## Painted camp areas (core/camps/) — the unified toolbar's Camps section.
##
## Unlike the street-following generator above, these need no roads, are saved
## per map (user://maps/camp_areas_*.json) and are rebuilt one camp at a time.
## ---------------------------------------------------------------------------

## Load this map's camp areas (once) and (re)build them under Terrain. Safe to
## call again after a terrain rebuild or an OSM refresh: the layer is the
## authority, the nodes are disposable.
func _attach_camp_areas() -> void:
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	var path := CampAreaLayer.save_path_for_map(_lat, _lon)
	if camp_areas == null or _camp_areas_path != path:
		camp_areas = CampAreaLayer.create_empty()
		camp_areas.load_from(path)
		_camp_areas_path = path
		_camp_undo.clear()
	_attach_placement()
	# Roads / buildings / water may have changed under us (OSM refresh).
	_camp_excl_index = null
	# The player's tuned styles + added models (global, like veg styles).
	CampStyleStore.load_and_apply()
	var rt := _ensure_camp_area_runtime()
	if rt == null:
		return
	rt.sync(camp_areas, _camp_ctx())
	_apply_cached_geometry_visibility()
	if not camp_areas.areas.is_empty():
		print("TerrainLoader._attach_camp_areas: %d camps, %d structures" % [
			camp_areas.areas.size(), rt.structure_count()])


func _ensure_camp_area_runtime() -> CampAreaRuntime:
	if _main == null:
		return null
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return null
	if is_instance_valid(_camp_area_runtime) and _camp_area_runtime.get_parent() == terrain:
		return _camp_area_runtime
	var stale := terrain.get_node_or_null(CampAreaRuntime.NODE_NAME)
	if stale != null:
		terrain.remove_child(stale)
		stale.queue_free()
	_camp_area_runtime = CampAreaRuntime.new()
	# Headless runs (selftests, boot smoke) never load the imported camp art.
	_camp_area_runtime.setup(_main, DisplayServer.get_name() != "headless")
	terrain.add_child(_camp_area_runtime)
	return _camp_area_runtime


## What CampLayoutGenerator needs from the world. The exclusion index is built
## lazily and kept until the next attach — rebuilding it per brush stroke would
## re-buffer every building on the map.
func _camp_ctx() -> Dictionary:
	if _camp_excl_index == null:
		var roads: Array = (_osm_vectors.get("roads", []) as Array).duplicate()
		# Festival roads are corridors too: their dicts carry the same
		# points/half_width_m keys, so they buffer exactly like OSM roads.
		roads.append_array(get_festival_roads())
		_camp_excl_index = VegExclusionBuilder.build_index(
			VegExclusionBuilder.build_all(_buildings_data, roads, _water_data,
				1.0, 1.0, 1.5, true, true),
			maxf(_osm_half_extent, 500.0))
	var heading_roads: Array = get_festival_roads()
	heading_roads.append_array(get_osm_roads())
	return {
		"ground_y_at": Callable(self, "_ground_height_at"),
		"roads": heading_roads,
		"is_excluded": Callable(_camp_excl_index, "is_excluded"),
		"map_styles": camp_areas.map_styles if camp_areas != null else {},
	}


## The same world context for the Tune-look studio: real exclusions and slope
## tests (so the preview shows what the map will show) drawn on flat ground.
func camp_preview_ctx() -> Dictionary:
	var ctx := _camp_ctx()
	ctx["flatten"] = true
	return ctx


## Re-seat every painted camp on the current ground (after sculpting).
func reground_camp_areas() -> void:
	_reground_camp_areas()


func _reground_camp_areas() -> void:
	if camp_areas == null or camp_areas.areas.is_empty():
		return
	var rt := _ensure_camp_area_runtime()
	if rt != null:
		rt.sync(camp_areas, _camp_ctx())


func _apply_camp_changes(changed: Array, removed: Array) -> void:
	var rt := _ensure_camp_area_runtime()
	if rt != null:
		var ctx := _camp_ctx()
		for id in removed:
			rt.remove_area(str(id))
		for id in changed:
			var rec := camp_areas.get_area(str(id))
			if not rec.is_empty():
				rt.rebuild_area(rec, ctx)
	camp_areas.save_to(_camp_areas_path)


func _camp_layer_ready() -> bool:
	if not _built or _main == null:
		return false
	if camp_areas == null:
		_attach_camp_areas()
	return camp_areas != null


## Paint a camp. Overlapping a camp of the same style GROWS it (nothing already
## standing moves); otherwise a new camp is created. params: style, density,
## heading_deg (< 0 = auto: nearest road, else the outline's longest edge),
## align_jitter_deg, light_density, seed, name. Returns the camp id ("" = refused).
func paint_camp_area(poly: PackedVector2Array, params: Dictionary = {}) -> String:
	if not _camp_layer_ready() or poly.size() < 3:
		return ""
	var p := params.duplicate()
	var auto := float(p.get("heading_deg", -1.0)) < 0.0
	p["heading_auto"] = auto
	if auto:
		# Resolved ONCE and stored, so brushing the camp bigger later cannot
		# swing its heading (and with it every tent) to a new longest edge.
		p["heading_deg"] = _resolve_camp_heading(poly)
	var res := camp_areas.paint(poly, p)
	_apply_camp_changes(res["changed"], res["removed"])
	return str(res["id"])


## Remove camp ground inside the polygon. Returns how many camps were touched.
func erase_camps_in_polygon(poly: PackedVector2Array) -> int:
	if not _camp_layer_ready() or poly.size() < 3:
		return 0
	var res := camp_areas.erase(poly)
	_apply_camp_changes(res["changed"], res["removed"])
	return (res["changed"] as Array).size() + (res["removed"] as Array).size()


## Split a zone into plots with lanes; every plot becomes its own camp.
## params: plot_w_m, plot_d_m, lane_w_m, heading_deg (< 0 = auto), style
## (CampStyles.VARIED = a seeded style per plot), density, align_jitter_deg,
## light_density. Returns the new camp ids.
func subdivide_camp_zone(poly: PackedVector2Array, params: Dictionary = {}) -> Array:
	var ids: Array = []
	if not _camp_layer_ready() or poly.size() < 3:
		return ids
	var heading := float(params.get("heading_deg", -1.0))
	var auto := heading < 0.0
	if auto:
		heading = _resolve_camp_heading(poly)
	var plots := CampSubdivider.subdivide(poly, heading,
		float(params.get("plot_w_m", 30.0)), float(params.get("plot_d_m", 22.0)),
		float(params.get("lane_w_m", 6.0)))
	if plots.is_empty():
		return ids
	# The zone replaces whatever camps stood on that ground.
	var cleared := camp_areas.erase(poly)
	var style_id := str(params.get("style", CampStyles.DEFAULT_STYLE))
	var group_id := "zone_%d" % (Time.get_ticks_usec() & 0x7fffffff)
	var base_seed := int(params.get("seed", CampAreaLayer._poly_seed(poly)))
	for i in plots.size():
		var plot: Dictionary = plots[i]
		var plot_seed := hash(Vector2i(base_seed & 0x7fffffff, i)) & 0x7fffffff
		var plot_style := style_id
		if style_id == CampStyles.VARIED:
			plot_style = str(CampStyles.VARIED_POOL[plot_seed % CampStyles.VARIED_POOL.size()])
		var id := camp_areas.add(plot["polygon"], {
			"name": str(plot["name"]), "style": plot_style, "seed": plot_seed,
			"density": params.get("density", 0.8), "heading_deg": heading,
			"heading_auto": auto,
			"align_jitter_deg": params.get("align_jitter_deg", 5.0),
			"light_density": params.get("light_density", 1.0), "group_id": group_id})
		if not id.is_empty():
			ids.append(id)
	var changed: Array = cleared["changed"]
	changed.append_array(ids)
	_apply_camp_changes(changed, cleared["removed"])
	return ids


## Edit one camp's settings (name, style, density, heading_deg, seed, ...).
func update_camp_area(id: String, patch: Dictionary) -> bool:
	if not _camp_layer_ready() or camp_areas.index_of(id) < 0:
		return false
	var p := patch.duplicate()
	# Hand edits are keyed by lattice cell. Anything that re-deals the lattice
	# (a reseed, another style or layout) makes them point at different
	# households, so they go unless the caller is setting them explicitly.
	if not p.has("edits"):
		var before := camp_areas.get_area(id)
		for k in ["seed", "style", "variant"]:
			if p.has(k) and str(p[k]) != str(before.get(k, "")):
				p["edits"] = {}
				break
	if p.has("heading_deg"):
		var auto := float(p["heading_deg"]) < 0.0
		p["heading_auto"] = auto
		if auto:
			p["heading_deg"] = _resolve_camp_heading(
				camp_areas.get_area(id).get("polygon", PackedVector2Array()))
	# A typed headcount is exact (the population target leaves it alone);
	# 0 = scenery / auto again.
	if p.has("headcount") and not p.has("headcount_locked"):
		p["headcount_locked"] = int(p["headcount"]) > 0
	var moved_from: PackedVector2Array = camp_areas.get_area(id).get("polygon", PackedVector2Array())
	camp_areas.update(id, p)
	_write_edit_to_lot(id, p)
	_apply_camp_changes([id], [])
	if p.has("polygon"):
		_camp_moved(id, moved_from)
	# Name, style, headcount and outline are graph facts (the camp compound,
	# its habitat, its stores and its people's home), so they go to the graph
	# the way festival mode's do.
	for k in ["headcount", "name", "style", "polygon"]:
		if p.has(k):
			_push_camps_to_graph()
			break
	return true


## A camp cut from a placement lot draws its outline, name and style from the
## LOT (_sync_lot_camps mirrors them back on every sync), so an edit to the
## camp is written to the lot too. A moved or reshaped outline also LOCKS the
## lot: a zone re-cut keeps locked lots, so the player's edit survives it.
func _write_edit_to_lot(camp_id: String, p: Dictionary) -> void:
	if not _placement_ready():
		return
	var lot := {}
	for raw in placement.lots:
		if str((raw as Dictionary).get("camp_area_id", "")) == camp_id:
			lot = raw
			break
	if lot.is_empty():
		return
	var lot_patch := {}
	if p.has("polygon"):
		lot_patch["polygon"] = p["polygon"]
		lot_patch["locked"] = true
	var ac: Dictionary = (lot.get("assigned_camp", {}) as Dictionary).duplicate(true)
	var touched := false
	for k in ["name", "style", "headcount"]:
		if p.has(k):
			ac[k] = p[k]
			touched = true
	if touched:
		ac["manual"] = true
		ac.erase("festival_seeded")
		lot_patch["assigned_camp"] = ac
	if not lot_patch.is_empty():
		placement.update_lot(str(lot["lot_id"]), lot_patch)
		_save_placement()


## Emitted when a camp's outline changed (moved or reshaped): its linked NPC
## spaces (the beds and kitchen seeded for it) follow.
signal camp_outline_changed(camp_id: String, old_poly: PackedVector2Array, new_poly: PackedVector2Array)


func _camp_moved(id: String, old_poly: PackedVector2Array) -> void:
	var new_poly: PackedVector2Array = camp_areas.get_area(id).get("polygon", PackedVector2Array())
	if npc_spaces != null and new_poly.size() >= 3:
		if FestivalSeedLayout.follow_camp(npc_spaces, FestivalSeedLayout.lot_id_for_camp(id), new_poly) > 0:
			save_npc_spaces()
	camp_outline_changed.emit(id, old_poly, new_poly)


func delete_camp_area(id: String) -> bool:
	if not _camp_layer_ready() or not camp_areas.remove(id):
		return false
	_apply_camp_changes([], [id])
	# The beds and kitchen seeded FOR this camp go with it.
	if npc_spaces != null:
		var key := FestivalSeedLayout.lot_id_for_camp(id)
		var gone := 0
		for rec in npc_spaces.spaces.duplicate():
			if str((rec as Dictionary).get("camp_id", "")) == key and npc_spaces.remove_space(str((rec as Dictionary)["id"])):
				gone += 1
		if gone > 0:
			save_npc_spaces()
	_push_camps_to_graph()
	return true


## Topmost camp under a world XZ point, or "".
func camp_area_at(xz: Vector2) -> String:
	return camp_areas.area_at(xz) if _camp_layer_ready() else ""


## How much of a painted camp stands (the site deployment schedule: its
## crews pitch and strike camps). `frac` 0..1 is pushed to the runtime
## (household reveal, lights, beds / shade / obstacles); with `persist` the
## ends (0 / 1) are written to the record's `built` flag and saved, so a
## reload stands the camp as the crew left it. Never rebuilds the camp.
func set_camp_built(id: String, frac: float, persist: bool = false) -> bool:
	if not _camp_layer_ready() or camp_areas.index_of(id) < 0:
		return false
	var rt := _ensure_camp_area_runtime()
	if rt != null:
		rt.set_built_fraction(id, frac)
	if persist and (frac <= 0.0 or frac >= 1.0):
		var built := frac >= 1.0
		if bool(camp_areas.get_area(id).get("built", true)) != built:
			camp_areas.update(id, {"built": built})
			camp_areas.save_to(_camp_areas_path)
	return true


## The record's standing flag (a camp mid-pitch still reads its last end).
func camp_built(id: String) -> bool:
	if not _camp_layer_ready():
		return true
	var rec := camp_areas.get_area(id)
	return bool(rec.get("built", true)) if not rec.is_empty() else true


## Live structure count of ONE painted camp (0 while over budget; an unbuilt
## camp still reports its count — the crew has that much to pitch).
func camp_area_structure_count(id: String) -> int:
	return _camp_area_runtime.area_structure_count(id) if is_instance_valid(_camp_area_runtime) else 0


## The site deployment schedule's file for this world (SiteDeployDirector).
## The site blueprints added to this world (F-041 P15).
func site_blueprints_path() -> String:
	return SiteBlueprint.path_for(_lat, _lon)


func deploy_schedule_path() -> String:
	return WorldPaths.site_file("deploy_schedule", _lat, _lon)


## Record + live counts for the options bar / harness. {} when unknown.
func camp_area_info(id: String) -> Dictionary:
	if not _camp_layer_ready():
		return {}
	var rec := camp_areas.get_area(id)
	if rec.is_empty():
		return {}
	var info := rec.duplicate()
	info["area_m2"] = CampAreaLayer.record_area(rec)
	info["structures"] = 0
	info["stats"] = {}
	if is_instance_valid(_camp_area_runtime):
		info["structures"] = _camp_area_runtime.area_structure_count(id)
		info["stats"] = _camp_area_runtime.area_stats(id)
	return info


## {areas, structures, budget} across every painted camp.
func camp_areas_summary() -> Dictionary:
	var n := 0
	if is_instance_valid(_camp_area_runtime):
		n = _camp_area_runtime.structure_count()
	return {"areas": camp_areas.areas.size() if camp_areas != null else 0,
		"structures": n, "budget": CampAreaRuntime.MAX_TOTAL_STRUCTURES}


## Persist a tuned style set (CampStyleStore data) and rebuild every camp with it.
func apply_camp_styles(data: Dictionary) -> void:
	CampStyleStore.save_data(data)
	CampStyleStore.apply(data)
	CampMeshLibrary.clear_cache()
	if camp_areas != null:
		var rt := _ensure_camp_area_runtime()
		if rt != null:
			rt.sync(camp_areas, _camp_ctx())


## Save this MAP's edit to a style ("all camps of this type on this map") and
## rebuild the camps it touches. An empty entry removes the map-level edit.
func save_map_camp_style(style_id: String, entry: Dictionary) -> void:
	if not _camp_layer_ready() or not CampStyles.is_valid(style_id):
		return
	var clean := CampStyleStore.normalize_entry(entry)
	if clean.is_empty():
		camp_areas.map_styles.erase(style_id)
	else:
		camp_areas.map_styles[style_id] = clean
	var changed: Array = []
	for rec: Dictionary in camp_areas.areas:
		if str(rec["style"]) == style_id:
			changed.append(str(rec["id"]))
	_apply_camp_changes(changed, [])


func map_camp_style(style_id: String) -> Dictionary:
	if camp_areas == null:
		return {}
	return (camp_areas.map_styles.get(style_id, {}) as Dictionary).duplicate(true)


## Crosshair pick: the camp under a world XZ point. {valid, id, name, style}.
func pick_camp_at_world(x: float, z: float) -> Dictionary:
	if camp_areas == null or camp_areas.areas.is_empty():
		return {"valid": false}
	var id := camp_areas.area_at(Vector2(x, z))
	if id.is_empty():
		return {"valid": false}
	var rec := camp_areas.get_area(id)
	return {"valid": true, "id": id, "name": str(rec.get("name", "Camp")),
		"style": str(rec.get("style", ""))}


## Crosshair focus highlight, change-gated (it is called every physics frame).
func set_camp_focus(id: String) -> void:
	if id == _camp_focus_id:
		return
	_camp_focus_id = id
	if id.is_empty():
		clear_camp_highlight()
	else:
		update_camp_highlight(id)


## Open the Tune-look modal on ONE placed camp (its real outline and elements).
func open_camp_tune_for_camp(camp_id: String) -> void:
	if camp_areas == null or camp_areas.index_of(camp_id) < 0:
		return
	open_camp_style_modal(str(camp_areas.get_area(camp_id).get("style", "")), camp_id)


## The camp Tune-look modal (preview + mix + models for one style).
func open_camp_style_modal(style_id: String = "", camp_id: String = "") -> void:
	if _main == null:
		return
	if _camp_style_modal == null or not is_instance_valid(_camp_style_modal):
		var ui_layer := _main.get_node_or_null("UILayer")
		if ui_layer == null:
			return
		var layer := CanvasLayer.new()
		layer.name = "CampStyleModalLayer"
		layer.layer = UITheme.LAYER_MODAL
		ui_layer.add_child(layer)
		var modal := Control.new()
		modal.name = "CampStyleModal"
		modal.set_script(load("res://scenes/ui/camp_style_modal.gd"))
		layer.add_child(modal)
		modal.call("bind_loader", self)
		_camp_style_modal = modal
	_camp_style_modal.call("open", style_id, camp_id)


func push_camp_undo() -> void:
	if not _camp_layer_ready():
		return
	_camp_undo.append(camp_areas.snapshot())
	while _camp_undo.size() > CAMP_UNDO_MAX:
		_camp_undo.pop_front()


func can_undo_camps() -> bool:
	return not _camp_undo.is_empty()


func undo_camps() -> bool:
	if _camp_undo.is_empty() or camp_areas == null:
		return false
	camp_areas.restore(_camp_undo.pop_back())
	var rt := _ensure_camp_area_runtime()
	if rt != null:
		rt.sync(camp_areas, _camp_ctx())
	camp_areas.save_to(_camp_areas_path)
	clear_camp_highlight()
	# A populated camp brought back (or taken away) is a graph camp too.
	_push_camps_to_graph()
	return true


## Outline one camp on the ground (the Camp Select tool).
func update_camp_highlight(id: String) -> void:
	var rec := camp_areas.get_area(id) if camp_areas != null else {}
	var poly: PackedVector2Array = rec.get("polygon", PackedVector2Array())
	if _main == null or poly.size() < 3:
		clear_camp_highlight()
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	if _camp_highlight == null or not is_instance_valid(_camp_highlight):
		_camp_highlight = MeshInstance3D.new()
		_camp_highlight.name = "CampAreaHighlight"
		terrain.add_child(_camp_highlight)
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.albedo_color = Color(1.0, 0.72, 0.2, 0.35)
		_camp_highlight.material_override = mat
	var footing := _highlight_footing_grid(true)
	_camp_highlight.mesh = TerrainBuilder.build_polygon_highlight(
		poly, footing["grid"], footing["res"], footing["extent"], _built_center_elev)
	_camp_highlight.visible = true


func clear_camp_highlight() -> void:
	# The crosshair focus is change-gated on _camp_focus_id; a highlight cleared
	# by any other path (the toolbar's Edit tool, an undo) must reset it, or the
	# gate and what is drawn disagree and an outline outlives its focus.
	_camp_focus_id = ""
	if _camp_highlight != null and is_instance_valid(_camp_highlight):
		_camp_highlight.visible = false
		_camp_highlight.mesh = null


## ---------------------------------------------------------------------------
## Festival placement (core/camps/festival_*) — the toolbar's PLACEMENT section.
##
## Roads the placement team draws, the zones it allocates along them, the lots
## those zones are cut into (equal USABLE area on real ground) and the roster of
## camps that want a lot. Lots are mirrored into CampAreaLayer one record each
## (group_id = the zone) so the painted-camp generator fills them unchanged;
## `camp_area_id` on the lot is the link. Saved per map next to the camps file.
## ---------------------------------------------------------------------------

var placement: FestivalPlacementLayer = null
var _placement_path := ""
var _placement_undo: Array = []
var _placement_highlight: MeshInstance3D = null
## A festival road wins the camp heading at this reach; OSM roads at 40 m.
const FESTIVAL_ROAD_ALIGN_DIST_M := 60.0
const PLACEMENT_UNDO_MAX := 24
const FESTIVAL_ROAD_FEATHER_M := 3.0


func _attach_placement() -> void:
	var path := FestivalPlacementLayer.save_path_for_map(_lat, _lon)
	if placement == null or _placement_path != path:
		placement = FestivalPlacementLayer.create_empty()
		placement.load_from(path)
		_placement_path = path
		_placement_undo.clear()
		if not placement.is_empty():
			print("TerrainLoader._attach_placement: %d roads, %d zones, %d lots" % [
				placement.roads.size(), placement.zones.size(), placement.lots.size()])
	_push_camps_to_graph()


## Every assigned lot is a camp super-node on the systems graph
## (SystemGraphView.sync_camps_from_placement, idempotent by lot id). Called
## after every placement change; a no-op before the graph view exists.
func _push_camps_to_graph() -> void:
	if placement == null:
		return
	var graph: Node = ServiceLocator.graph()
	if graph == null or not graph.has_method("sync_camps_from_placement"):
		return
	# Each lot carries its zone's provisioning preset (how many days the
	# camp's stores last), falling back to the global testing default.
	var lots: Array = placement.lots.duplicate(true)
	var zones := placement.zones_by_id()
	for l in lots:
		var zone: Dictionary = zones.get(str((l as Dictionary).get("zone_id", "")), {})
		var spec: Dictionary = zone.get("spec", {})
		(l as Dictionary)["provision"] = str(spec.get("provision", PopTestPrefs.provision_preset()))
	# Painted camps the player POPULATED (festival mode's one button, or a
	# headcount set by hand) ride the SAME sync as lot-shaped records keyed
	# "camp:<id>" — so a free-painted camp is a camp on the graph too, not
	# scenery. A live lot's own camp record is skipped here: its headcount is
	# the lot assignment above.
	if camp_areas != null:
		var painted := FestivalSeedLayout.camp_lots(camp_areas.areas, zones)
		for l in painted:
			(l as Dictionary)["provision"] = PopTestPrefs.provision_preset()
		lots.append_array(painted)
	_apply_population_target(lots)
	graph.call_deferred("sync_camps_from_placement", lots)


## The festival population target (PopTestPrefs, 0 = natural): scale the
## assigned headcounts of these lot records IN THE COPY handed to the graph,
## never in the saved layers, so the natural split is kept and 0 restores it.
## Returns {natural, people}.
func _apply_population_target(lots: Array) -> Dictionary:
	var counts: Array = []
	var holders: Array = []
	# Hand-set headcounts (the setup card, a typed People value) are EXACT: the
	# target only scales the rest, into what the locked camps leave of it.
	var locked_n := 0
	for l in lots:
		var ac: Dictionary = (l as Dictionary).get("assigned_camp", {})
		if ac.is_empty() or int(ac.get("headcount", 0)) <= 0:
			continue
		if bool(ac.get("locked", false)):
			locked_n += int(ac["headcount"])
			continue
		counts.append(int(ac["headcount"]))
		holders.append(ac)
	var natural := locked_n
	for c in counts:
		natural += int(c)
	var target := PopTestPrefs.festival_target_people()
	if target > 0:
		target = maxi(target - locked_n, 1)
	var scaled := FestivalSeedLayout.scale_headcounts(counts, target)
	var people := locked_n
	for i in holders.size():
		(holders[i] as Dictionary)["headcount"] = int(scaled[i])
		people += int(scaled[i])
	return {"natural": natural, "people": people}


## Re-push the camps after the festival population target changed: rosters
## resize IN PLACE on the next population tick (NpcPopulationBridge).
func apply_festival_population_target() -> Dictionary:
	_push_camps_to_graph()
	return camp_population_summary()


# --- Festival mode: populated painted camps -----------------------------------

## Give every painted camp that has no headcount one — derived from its area
## and style at the placement tool's own density — so it becomes a camp
## compound on the graph (the graph sync runs deferred). Returns
## {"camps": n populated in total, "people": their summed headcount,
## "changed": n given a headcount by this call}. Camps that already carry a
## headcount keep it; a live lot's camp is never touched (see camp_lots).
func populate_camp_areas() -> Dictionary:
	var out := {"camps": 0, "people": 0, "changed": 0}
	if not _camp_layer_ready():
		return out
	var zones: Dictionary = placement.zones_by_id() if placement != null else {}
	var changed := 0
	for raw in camp_areas.areas.duplicate():
		var rec: Dictionary = raw
		if not FestivalSeedLayout.is_populatable(rec, zones):
			continue
		var n := int(rec.get("headcount", 0))
		if n <= 0:
			n = FestivalSeedLayout.camp_headcount(rec)
			if n <= 0:
				continue
			camp_areas.update(str(rec["id"]), {"headcount": n})
			changed += 1
		out["camps"] = int(out["camps"]) + 1
		out["people"] = int(out["people"]) + n
	out["changed"] = changed
	if changed > 0:
		camp_areas.save_to(_camp_areas_path)
	_push_camps_to_graph()
	return out


## The reverse: every populated painted camp back to scenery (headcount 0);
## their compounds leave the graph on the deferred sync. A headcount the
## player locked on a camp of their own is kept. Returns how many.
func depopulate_camp_areas() -> int:
	if not _camp_layer_ready():
		return 0
	var zones: Dictionary = placement.zones_by_id() if placement != null else {}
	var n := 0
	for raw in camp_areas.areas.duplicate():
		var rec: Dictionary = raw
		# A headcount the player typed (locked, on a camp festival mode did not
		# seed) is theirs: Clear and Set up leave it alone.
		if bool(rec.get("headcount_locked", false)) and not bool(rec.get("festival_seeded", false)):
			continue
		if int(rec.get("headcount", 0)) > 0 and FestivalSeedLayout.is_populatable(rec, zones):
			camp_areas.update(str(rec["id"]), {"headcount": 0})
			n += 1
	if n > 0:
		camp_areas.save_to(_camp_areas_path)
	_push_camps_to_graph()
	return n


## Add one festival camp exactly as given (the setup card): a NEW record —
## never grown into a same-style neighbour, as painting would — carrying its
## exact headcount (locked) and the festival_seeded flag. Returns the id.
func add_festival_camp(poly: PackedVector2Array, params: Dictionary) -> String:
	if not _camp_layer_ready() or poly.size() < 3:
		return ""
	var p := params.duplicate()
	p["festival_seeded"] = true
	p["headcount_locked"] = int(p.get("headcount", 0)) > 0
	if float(p.get("heading_deg", -1.0)) < 0.0:
		p["heading_deg"] = _resolve_camp_heading(poly)
	p["heading_auto"] = false
	var id := camp_areas.add(poly, p)
	if id.is_empty():
		return ""
	_apply_camp_changes([id], [])
	_push_camps_to_graph()
	return id


## Remove every camp festival mode laid out itself (the setup card's camps,
## record flag `festival_seeded`). Returns how many.
func delete_seeded_camp_areas() -> int:
	if not _camp_layer_ready():
		return 0
	var removed: Array = []
	for raw in camp_areas.areas.duplicate():
		var rec: Dictionary = raw
		if bool(rec.get("festival_seeded", false)) and camp_areas.remove(str(rec["id"])):
			removed.append(str(rec["id"]))
	if removed.is_empty():
		return 0
	_apply_camp_changes([], removed)
	_push_camps_to_graph()
	return removed.size()


## Headcounts the graph sync will stamp: {"camps", "people"} over assigned
## placement lots + populated painted camps.
func camp_population_summary() -> Dictionary:
	var out := {"camps": 0, "people": 0}
	if camp_areas == null and placement == null:
		return out
	var zones: Dictionary = placement.zones_by_id() if placement != null else {}
	if placement != null:
		for l in placement.lots:
			var ac: Dictionary = (l as Dictionary).get("assigned_camp", {})
			if not ac.is_empty() and int(ac.get("headcount", 0)) > 0:
				out["camps"] = int(out["camps"]) + 1
				out["people"] = int(out["people"]) + int(ac["headcount"])
	var lots: Array = []
	if placement != null:
		for l in placement.lots:
			var ac0: Dictionary = (l as Dictionary).get("assigned_camp", {})
			if not ac0.is_empty() and int(ac0.get("headcount", 0)) > 0:
				lots.append({"assigned_camp": ac0.duplicate()})
	if camp_areas != null:
		for l in FestivalSeedLayout.camp_lots(camp_areas.areas, zones):
			out["camps"] = int(out["camps"]) + 1
			lots.append(l)
	# What the graph actually gets: the target-scaled total, and the natural
	# one it came from (the HUD shows both).
	var r := _apply_population_target(lots)
	out["people"] = int(r["people"])
	out["natural"] = int(r["natural"])
	return out


## Move the whole festival layout by `delta` (world metres): every festival
## road, zone and lot, every camp in a zone, and every POPULATED free-painted
## camp (scenery camps stay — they are not the festival). One placement undo
## entry. The caller moves the area spaces (SpaceRegistry.translate_areas).
## Returns {"roads", "zones", "lots", "camps"} moved.
func translate_festival_layout(delta: Vector2) -> Dictionary:
	var out := {"roads": 0, "zones": 0, "lots": 0, "camps": 0}
	if not _placement_ready() or delta.length() < 0.01:
		return out
	push_placement_undo()
	for r: Dictionary in placement.roads.duplicate():
		placement.update_road(str(r["id"]), {"points": _shift_points(r["points"], delta)})
		out["roads"] = int(out["roads"]) + 1
	for z: Dictionary in placement.zones.duplicate():
		var holes: Array = []
		for h in z.get("holes", []):
			holes.append(_shift_points(h, delta))
		placement.update_zone(str(z["id"]), {"polygon": _shift_points(z["polygon"], delta), "holes": holes})
		out["zones"] = int(out["zones"]) + 1
	for l: Dictionary in placement.lots.duplicate():
		placement.update_lot(str(l["lot_id"]), {"polygon": _shift_points(l["polygon"], delta)})
		out["lots"] = int(out["lots"]) + 1
	_camp_excl_index = null
	# Free-painted camps that are part of the festival (they carry people).
	var zones := placement.zones_by_id()
	var changed: Array = []
	for rec: Dictionary in camp_areas.areas.duplicate():
		if not FestivalSeedLayout.is_populatable(rec, zones) or int(rec.get("headcount", 0)) <= 0:
			continue
		var holes2: Array = []
		for h2 in rec.get("holes", []):
			holes2.append(_shift_points(h2, delta))
		camp_areas.update(str(rec["id"]), {"polygon": _shift_points(rec["polygon"], delta), "holes": holes2})
		changed.append(str(rec["id"]))
	out["camps"] = changed.size()
	_apply_camp_changes(changed, [])
	# Lot camps follow their lots.
	for z2: Dictionary in placement.zones:
		_sync_lot_camps(str(z2["id"]))
		out["camps"] = int(out["camps"]) + placement.lots_for_zone(str(z2["id"])).size()
	_save_placement()
	_push_camps_to_graph()
	return out


static func _shift_points(pts: PackedVector2Array, delta: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(pts.size())
	for i in pts.size():
		out[i] = pts[i] + delta
	return out


## The world outline behind a camp compound's `camp_lot_id`: a placement lot's
## polygon, or the painted camp's for a "camp:<id>" key. Empty when unknown.
func camp_lot_polygon(lot_id: String) -> PackedVector2Array:
	var cid := FestivalSeedLayout.camp_id_for_lot(lot_id)
	if not cid.is_empty():
		if camp_areas == null:
			return PackedVector2Array()
		return camp_areas.get_area(cid).get("polygon", PackedVector2Array())
	if placement != null:
		return placement.get_lot(lot_id).get("polygon", PackedVector2Array())
	return PackedVector2Array()


## Where people can SLEEP inside a polygon (a camp's sleep area): the camp
## generator's shelters (tents, pods, yurts, vans, RVs) plus shiftpod props,
## as [{pos: Vector2, yaw (radians), sleeps}]. Empty when nothing is there —
## the caller falls back to the ground.
func camp_shelters_in_polygon(poly: PackedVector2Array) -> Array:
	var out: Array = []
	# Living vehicles first: a camp's people sleep in their own vehicles before
	# its tents (bed k goes to person k in the light tier).
	var veh: Array = []
	if poly.size() < 3:
		return out
	if is_instance_valid(_camp_area_runtime):
		for s in _camp_area_runtime.all_shelters():
			var sd: Dictionary = s
			if Geometry2D.is_point_in_polygon(sd["pos"], poly):
				out.append({"pos": sd["pos"], "yaw": float(sd.get("yaw", 0.0)),
					"sleeps": int(sd.get("sleeps", 2)), "cls": str(sd.get("cls", "")),
					"size": sd.get("size", Vector3.ONE)})
	for r in placed_prop_records():
		var rec: Dictionary = r
		var mid := str(rec.get("model_id", ""))
		# A living vehicle brings its own beds, each with its height and the
		# way a sleeper lies on it (VehicleDesign.beds, in world space).
		if VehicleBuilder.handles(mid):
			var vp := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
			if bool(rec.get("packed", false)) or not Geometry2D.is_point_in_polygon(vp, poly):
				continue
			var vbeds := vehicle_beds_world(rec)
			if not vbeds.is_empty():
				veh.append({"pos": vp, "yaw": deg_to_rad(float(rec.get("yaw", 0.0))),
					"sleeps": vbeds.size(), "beds": vbeds})
			continue
		var sleeps := int(CampStyles.SHELTER_SLEEPS.get(mid, 0))
		if sleeps <= 0 and mid == "shiftpod":
			sleeps = 2
		if sleeps <= 0 or bool(rec.get("packed", false)):
			continue
		var p := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
		if Geometry2D.is_point_in_polygon(p, poly):
			out.append({"pos": p, "yaw": deg_to_rad(float(rec.get("yaw", 0.0))), "sleeps": sleeps})
	veh.append_array(out)
	return veh


## A placed living vehicle's beds in world space: one {pos (XZ), yaw (the
## lying direction, NPC convention), elev (mattress top over the ground)} per
## sleeper, from its record (position, yaw, scale) and its design.
static func vehicle_beds_world(rec: Dictionary) -> Array:
	var out: Array = []
	var d := VehicleDesign.solve(VehicleBuilder.spec_for_record(rec))
	var yaw := deg_to_rad(float(rec.get("yaw", 0.0)))
	var sc := float(rec.get("scale", 1.0))
	var o := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
	for b in d.get("beds", []):
		var bd: Dictionary = b
		var lp: Vector3 = bd["pos"]
		var w := Vector3(lp.x, 0.0, lp.z).rotated(Vector3.UP, yaw) * sc
		out.append({"pos": o + Vector2(w.x, w.z), "yaw": float(bd["yaw"]) + yaw, "elev": lp.y * sc})
	return out


## Shade people can stand under (NpcComfort): every camp's canopies, tarps
## and shade arrays, plus placed props that ARE shade — a StarShade, a
## deployed linkage canopy, an EZ-up or carport — as {pos, yaw, size: Vector3
## (x length, z width)}. Placed props use their live pick AABB (yaw 0).
func shade_footprints() -> Array:
	var out: Array = []
	if is_instance_valid(_camp_area_runtime):
		for s in _camp_area_runtime.all_shades():
			var sd: Dictionary = s
			out.append({"pos": sd["pos"], "yaw": float(sd.get("yaw", 0.0)),
				"size": sd.get("size", Vector3(3.0, 2.5, 3.0))})
	# Rooms in the ground (an Earthship, a basement): the coolest place on a
	# hot day (EarthTemperature), and people walk down onto the floor.
	var ew := _earthworks_or_null()
	var earth_ids := {}
	if ew != null:
		for h in ew.holes:
			if float(h.get("grade", 0.0)) - float(h.get("floor", 0.0)) < 0.8:
				continue
			var r: Rect2 = h.get("rect", Rect2())
			if r.size.x < 1.5 or r.size.y < 1.5:
				continue
			earth_ids[str(h.get("id", ""))] = true
			out.append({"pos": SolarArrayBuilder.centroid(h["poly"]), "yaw": 0.0,
				"size": Vector3(r.size.x, 2.4, r.size.y), "earth": true})
	var terrain := _main.get_node_or_null("Terrain") if _main != null else null
	var root := terrain.get_node_or_null("PlacedProps") if terrain != null else null
	if root == null:
		return out
	for child in root.get_children():
		if not (child is PlacedProp):
			continue
		var prop := child as PlacedProp
		if earth_ids.has(str(prop.prop_id)):
			continue
		var mid := str(prop.model_id)
		var shade := ModelCatalog.is_starshade_model(mid) or mid == "ez_up" or mid == "carport" \
			or mid == LinkageStructureBuilder.MODEL_ID or mid == DomeLabBuilder.MODEL_ID \
			or mid == ToroidLabBuilder.MODEL_ID
		if not shade:
			continue
		var rec := get_prop_record(prop.prop_id)
		if bool(rec.get("packed", false)) or (mid == LinkageStructureBuilder.MODEL_ID \
				and not bool(rec.get("linkage_deployed", true))):
			continue
		var bb: AABB = prop.get_world_pick_aabb()
		if bb.size.x < 1.5 or bb.size.z < 1.5:
			continue
		var c := bb.get_center()
		out.append({"pos": Vector2(c.x, c.z), "yaw": 0.0, "size": Vector3(bb.size.x, bb.size.y, bb.size.z)})
	return out


## Footprints people cannot walk THROUGH, for the nav grid: every camp's
## vehicles and every placed prop over a metre across (PackedSpec dims),
## as oriented rectangles. Props tagged as a space people must ENTER
## (`enterable` ids) are left out — the registry's goal snapping puts them
## beside it anyway.
func nav_solid_footprints(enterable: Dictionary = {}) -> Array:
	var out: Array = []
	if is_instance_valid(_camp_area_runtime):
		for s in _camp_area_runtime.all_solids():
			var sd: Dictionary = s
			var size: Vector3 = sd.get("size", Vector3.ONE)
			out.append(_oriented_rect(sd["pos"], float(sd.get("yaw", 0.0)), size.x, size.z))
	# Placed props by their LIVE pick AABB (PackedSpec dims are the shipping
	# size — a shiftpod packs to 1.3 m and stands 3.6 m). World-aligned
	# boxes; good enough for a walk-round.
	var terrain := _main.get_node_or_null("Terrain") if _main != null else null
	var root := terrain.get_node_or_null("PlacedProps") if terrain != null else null
	if root != null:
		for child in root.get_children():
			if not (child is PlacedProp):
				continue
			var prop := child as PlacedProp
			if enterable.has(prop.prop_id):
				continue
			var rec := get_prop_record(prop.prop_id)
			if bool(rec.get("packed", false)):
				continue
			# A structure people walk into (a greenhouse dome, the keyhole beds
			# inside it) is not a wall to walk round.
			if bool(rec.get("walk_in", false)):
				continue
			# A toilet bank's stalls are walked into through their doors
			# (the agents route door -> seat themselves).
			if str(rec.get("model_id", "")) in [ToiletBankBuilder.MODEL_ID, ShowerHouseBuilder.MODEL_ID]:
				continue
			# A house with a drawn plan: its walls, doorways and floors come
			# from house_nav_houses (HouseNav), not a solid block.
			if rec.get("building_spec") is Dictionary and HouseSync.has_plan(rec["building_spec"]):
				continue
			# A structure with an opening in the ground: its walls and door
			# come from earthworks_nav_entries instead.
			if StructureEarthworks.is_on(rec) and bool(StructureEarthworks.resolve(
					StructureEarthworks.spec_for_record(rec)).get("hole", false)):
				continue
			var bb: AABB = prop.get_world_pick_aabb()
			if bb.size.x < 1.0 or bb.size.z < 1.0 or bb.size.x > 60.0 or bb.size.z > 60.0:
				continue
			out.append(PackedVector2Array([Vector2(bb.position.x, bb.position.z),
				Vector2(bb.end.x, bb.position.z), Vector2(bb.end.x, bb.end.z),
				Vector2(bb.position.x, bb.end.z)]))
	return out


static func _oriented_rect(c: Vector2, yaw: float, len_x: float, len_z: float) -> PackedVector2Array:
	# Camp items: X is the long axis in the item's local frame; the world
	# yaw rotates about +Y (Basis(Vector3.UP, yaw)), which on the XZ plane
	# carries local +X to (cos yaw, -sin yaw).
	var ux := Vector2(cos(yaw), -sin(yaw)) * (len_x * 0.5)
	var uz := Vector2(sin(yaw), cos(yaw)) * (len_z * 0.5)
	return PackedVector2Array([c - ux - uz, c + ux - uz, c + ux + uz, c - ux + uz])


## How many camp structures stand right now — folded into the nav grid's
## fingerprint so a repainted camp re-bakes the grid.
func camp_structure_count() -> int:
	return _camp_area_runtime.structure_count() if is_instance_valid(_camp_area_runtime) else 0


## The world's veto for festival mode's venue search: a square footprint is
## free when neither its centre nor its corners sit on a building, road or
## water (the camp generator's own exclusion index).
func festival_ground_free(centre: Vector2, half: float) -> bool:
	if not _camp_layer_ready():
		return true
	var ctx := _camp_ctx()
	var excl: Callable = ctx.get("is_excluded", Callable())
	if not excl.is_valid():
		return true
	for p in FestivalSeedLayout.square(centre, half):
		if bool(excl.call(p)):
			return false
	return not bool(excl.call(centre))


func _placement_ready() -> bool:
	if not _camp_layer_ready():
		return false
	if placement == null:
		_attach_placement()
	return placement != null


func _save_placement() -> void:
	if placement != null and not _placement_path.is_empty():
		placement.save_to(_placement_path)


## Festival road dicts, OSM-shaped ({points, half_width_m, tags, …}).
func get_festival_roads() -> Array:
	if placement == null:
		return []
	return placement.road_dicts()


## Camp heading: festival road within 60 m → OSM road within 40 m → the
## outline's longest edge.
func _resolve_camp_heading(poly: PackedVector2Array) -> float:
	var d := CampLayoutGenerator.nearest_road_dir(poly, get_festival_roads(), FESTIVAL_ROAD_ALIGN_DIST_M)
	if d == Vector2.ZERO:
		d = CampLayoutGenerator.nearest_road_dir(poly, get_osm_roads(), CampLayoutGenerator.ROAD_ALIGN_DIST_M)
	if d == Vector2.ZERO:
		return CampLayoutGenerator.resolve_heading(poly, [])
	return CampLayoutGenerator.direction_to_heading(d)


# --- Roads -------------------------------------------------------------------

## params: name, width_m, surface, flatten (bool). Returns the road id or "".
func add_festival_road(points: PackedVector2Array, params: Dictionary = {}) -> String:
	if not _placement_ready() or points.size() < 2:
		return ""
	var id := placement.add_road(points, params)
	if id.is_empty():
		return ""
	_camp_excl_index = null   # the corridor is now an exclusion
	_save_placement()
	if bool(params.get("flatten", false)):
		flatten_festival_road(id)
	else:
		_reground_camp_areas()
	return id


func update_festival_road(id: String, patch: Dictionary) -> bool:
	if not _placement_ready() or not placement.update_road(id, patch):
		return false
	_camp_excl_index = null
	_save_placement()
	_reground_camp_areas()
	return true


func delete_festival_road(id: String) -> bool:
	if not _placement_ready() or not placement.remove_road(id):
		return false
	_camp_excl_index = null
	_save_placement()
	_reground_camp_areas()
	return true


## Grade the road's corridor to its own smoothed profile on the edit layer —
## ONE terrain undo entry (the Terrain section's Undo takes it back).
func flatten_festival_road(id: String) -> bool:
	if not _placement_ready():
		return false
	var road := placement.get_road(id)
	if road.is_empty() or not can_sculpt_detail():
		return false
	_ensure_edit_tiles()
	if _edit_tiles == null:
		return false
	begin_terrain_tile_edit()
	TerrainSculptOps.level_polyline(_edit_tiles, road["points"], float(road["half_width_m"]),
		FESTIVAL_ROAD_FEATHER_M, Callable(self, "_height_field_base"))
	end_terrain_tile_edit()
	placement.update_road(id, {"flattened": true})
	_save_placement()
	_reground_camp_areas()
	return true


## Roads whose corridor comes within `depth_m` of the outline, nearest first.
func _zone_roads_auto(poly: PackedVector2Array, depth_m: float) -> Array:
	var scored: Array = []
	for r: Dictionary in get_festival_roads():
		var pts: PackedVector2Array = r["points"]
		var best := INF
		for p in poly:
			for i in range(pts.size() - 1):
				best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, pts[i], pts[i + 1])))
		# Also the road passing THROUGH the zone.
		for q in pts:
			if Geometry2D.is_point_in_polygon(q, poly):
				best = 0.0
		if best <= float(r["half_width_m"]) + depth_m:
			scored.append([best, str(r["id"])])
	scored.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	var out: Array = []
	for s in scored:
		out.append(s[1])
	return out


# --- Zones -------------------------------------------------------------------

## params: name, spec (FestivalPlacementLayer spec keys), road_ids (default:
## every festival road within the spec's depth, nearest first), features,
## subdivide (default true). Returns the zone id or "".
func add_placement_zone(poly: PackedVector2Array, params: Dictionary = {}) -> String:
	if not _placement_ready() or poly.size() < 3:
		return ""
	var spec := FestivalPlacementLayer.normalize_spec(params.get("spec", {}))
	var road_ids: Array = params.get("road_ids", [])
	if road_ids.is_empty():
		road_ids = _zone_roads_auto(poly, float(spec["depth_m"]))
	var id := placement.add_zone(poly, {
		"name": params.get("name", "Zone %s" % CampSubdivider.row_letters(placement.zones.size())),
		"spec": spec, "road_ids": road_ids, "features": params.get("features", []),
		"holes": params.get("holes", []),
	})
	if id.is_empty():
		return ""
	# The zone replaces whatever free-painted camps stood on that ground.
	var cleared := camp_areas.erase(poly)
	_apply_camp_changes(cleared["changed"], cleared["removed"])
	_save_placement()
	if bool(params.get("subdivide", true)):
		subdivide_placement_zone(id)
	return id


func update_placement_zone(id: String, patch: Dictionary, resubdivide: bool = false) -> bool:
	if not _placement_ready() or not placement.update_zone(id, patch):
		return false
	_save_placement()
	if resubdivide:
		subdivide_placement_zone(id)
	return true


func delete_placement_zone(id: String) -> bool:
	if not _placement_ready() or placement.get_zone(id).is_empty():
		return false
	var camp_ids := placement.remove_zone(id)
	var removed: Array = []
	for cid in camp_ids:
		if camp_areas.remove(str(cid)):
			removed.append(str(cid))
	_apply_camp_changes([], removed)
	_save_placement()
	_push_camps_to_graph()
	return true


## Cut (or re-cut) one zone into lots and mirror them into camp records.
## Returns the partition result ({lots, stats, warnings, lot_ids}); {} when refused.
func subdivide_placement_zone(id: String) -> Dictionary:
	if not _placement_ready():
		return {}
	var zone := placement.get_zone(id)
	if zone.is_empty():
		return {}
	var res := FestivalLotPartition.partition(zone, get_festival_roads(), _placement_ctx(id))
	var lot_ids := placement.apply_partition(id, res)
	_sync_lot_camps(id)
	_save_placement()
	res["lot_ids"] = lot_ids
	return res


func subdivide_all_placement_zones() -> Dictionary:
	var out := {"zones": 0, "lots": 0}
	if not _placement_ready():
		return out
	for z in placement.zones.duplicate():
		var res := subdivide_placement_zone(str((z as Dictionary)["id"]))
		out["zones"] = int(out["zones"]) + 1
		out["lots"] = int(out["lots"]) + (res.get("lot_ids", []) as Array).size()
	return out


## What the partition needs from the world: the edit-aware ground, the camp
## exclusion index (buildings / water / OSM roads / festival corridors), the
## zone's locked lots and its previous lots for id inheritance.
func _placement_ctx(zone_id: String) -> Dictionary:
	var ctx := _camp_ctx()
	return {
		"ground_y_at": ctx["ground_y_at"],
		"is_excluded": ctx["is_excluded"],
		"locked_lots": placement.locked_lots_for_zone(zone_id),
		"prior_lots": placement.lots_for_zone(zone_id),
	}


## One camp record per lot, byte-stable where the lot did not change. Camp
## records of this zone that no lot points at any more are removed.
func _sync_lot_camps(zone_id: String) -> void:
	var zone := placement.get_zone(zone_id)
	var spec: Dictionary = zone.get("spec", FestivalPlacementLayer.default_spec())
	var styles: Array = spec.get("styles", [CampStyles.DEFAULT_STYLE])
	var style0 := str(styles[0]) if not styles.is_empty() else CampStyles.DEFAULT_STYLE
	var referenced: Dictionary = {}
	var changed: Array = []
	for lot in placement.lots_for_zone(zone_id):
		var l: Dictionary = lot
		var ac: Dictionary = l.get("assigned_camp", {})
		var style := str(ac.get("style", style0)) if not ac.is_empty() else style0
		var name := str(ac.get("name", "")) if not ac.is_empty() else ""
		if name.is_empty():
			name = str(l.get("name", "Lot"))
		var seed := hash(Vector2i(int(zone.get("seed", 0)) & 0x7fffffff,
			int(str(l["lot_id"]).trim_prefix("lot_")))) & 0x7fffffff
		var patch := {
			"polygon": l["polygon"], "name": name, "style": style, "seed": seed,
			"heading_deg": float(l.get("heading_deg", 0.0)), "heading_auto": false,
			"density": float(spec.get("density", 0.8)),
			"align_jitter_deg": float(spec.get("align_jitter_deg", 5.0)),
			"light_density": float(spec.get("light_density", 1.0)), "group_id": zone_id,
		}
		var cid := str(l.get("camp_area_id", ""))
		var rec := camp_areas.get_area(cid) if not cid.is_empty() else {}
		if rec.is_empty():
			cid = camp_areas.add(l["polygon"], patch)
			if cid.is_empty():
				continue
			placement.update_lot(str(l["lot_id"]), {"camp_area_id": cid})
			changed.append(cid)
		else:
			# Only touch the record when something it draws from moved.
			var same_poly: bool = (rec.get("polygon", PackedVector2Array()) as PackedVector2Array) == (l["polygon"] as PackedVector2Array)
			var differs := not same_poly \
				or str(rec.get("style", "")) != style or str(rec.get("name", "")) != name \
				or absf(float(rec.get("heading_deg", 0.0)) - float(patch["heading_deg"])) > 0.01 \
				or absf(float(rec.get("density", 0.8)) - float(patch["density"])) > 0.001
			if differs:
				if str(rec.get("style", "")) != style:
					patch["edits"] = {}
				camp_areas.update(cid, patch)
				changed.append(cid)
		referenced[cid] = true
	var removed: Array = []
	for rec: Dictionary in camp_areas.areas.duplicate():
		if str(rec.get("group_id", "")) == zone_id and not referenced.has(str(rec["id"])):
			camp_areas.remove(str(rec["id"]))
			removed.append(str(rec["id"]))
	_apply_camp_changes(changed, removed)
	_push_camps_to_graph()


# --- Assignment ----------------------------------------------------------------

## Auto-assign the roster (largest-first best-fit) over every zone, or one.
func assign_placement(zone_id: String = "") -> Dictionary:
	if not _placement_ready():
		return {}
	var lots: Array = placement.lots if zone_id.is_empty() else placement.lots_for_zone(zone_id)
	var res := FestivalAssigner.assign(lots, placement.roster, placement.zones_by_id())
	var touched: Dictionary = {}
	for lid in (res["assignments"] as Dictionary).keys():
		placement.update_lot(str(lid), {"assigned_camp": res["assignments"][lid]})
		touched[str(placement.get_lot(str(lid)).get("zone_id", ""))] = true
	for zid in touched.keys():
		_sync_lot_camps(str(zid))
	_save_placement()
	return res


func assign_lot(lot_id: String, roster_id: String) -> bool:
	if not _placement_ready():
		return false
	var lot := placement.get_lot(lot_id)
	var entry := placement.get_roster_entry(roster_id)
	if lot.is_empty() or entry.is_empty():
		return false
	# One lot per camp: clear it off any other lot first.
	for other: Dictionary in placement.lots:
		if str((other.get("assigned_camp", {}) as Dictionary).get("roster_id", "")) == roster_id \
				and str(other["lot_id"]) != lot_id:
			placement.update_lot(str(other["lot_id"]), {"assigned_camp": {}})
	var hc := int(entry.get("headcount", 0))
	if hc <= 0:
		hc = FestivalAssigner.default_headcount(float(lot.get("usable_m2", 0.0)), str(entry["style"]))
	placement.update_lot(lot_id, {"assigned_camp": {
		"roster_id": roster_id, "name": str(entry["name"]), "style": str(entry["style"]),
		"headcount": hc, "requirements": (entry["requirements"] as Array).duplicate(),
		"manual": true}})
	_sync_lot_camps(str(lot.get("zone_id", "")))
	_save_placement()
	return true


func clear_lot_assignment(lot_id: String) -> bool:
	if not _placement_ready() or placement.get_lot(lot_id).is_empty():
		return false
	placement.update_lot(lot_id, {"assigned_camp": {}})
	_sync_lot_camps(str(placement.get_lot(lot_id).get("zone_id", "")))
	_save_placement()
	return true


## Edit a lot's camp by hand: style, headcount, name (keeps/creates a manual
## assignment with no roster entry).
func update_lot_camp(lot_id: String, patch: Dictionary) -> bool:
	if not _placement_ready():
		return false
	var lot := placement.get_lot(lot_id)
	if lot.is_empty():
		return false
	var ac: Dictionary = (lot.get("assigned_camp", {}) as Dictionary).duplicate(true)
	if ac.is_empty():
		var zone := placement.get_zone(str(lot.get("zone_id", "")))
		var styles: Array = (zone.get("spec", {}) as Dictionary).get("styles", ["mixed"])
		ac = {"roster_id": "", "name": str(lot.get("name", "")), "style": str(styles[0]),
			"headcount": FestivalAssigner.default_headcount(float(lot.get("usable_m2", 0.0)), str(styles[0])),
			"requirements": [], "manual": true}
	for k in ["style", "headcount", "name", "requirements"]:
		if patch.has(k):
			ac[k] = patch[k]
	ac["manual"] = true
	# An edit makes the camp the player's: festival mode's Clear keeps it.
	ac.erase("festival_seeded")
	placement.update_lot(lot_id, {"assigned_camp": ac})
	_sync_lot_camps(str(lot.get("zone_id", "")))
	_save_placement()
	return true


## Festival mode: give every lot with no camp a default one (the same camp
## update_lot_camp would make), marked festival_seeded. One sync per zone
## and one save, however many lots. Returns how many lots were filled.
func assign_default_lot_camps() -> int:
	if not _placement_ready():
		return 0
	var zones := {}
	var n := 0
	for raw in placement.lots.duplicate():
		var lot: Dictionary = raw
		if not (lot.get("assigned_camp", {}) as Dictionary).is_empty():
			continue
		var zone := placement.get_zone(str(lot.get("zone_id", "")))
		var styles: Array = (zone.get("spec", {}) as Dictionary).get("styles", ["mixed"])
		var style := str(styles[0]) if not styles.is_empty() else "mixed"
		placement.update_lot(str(lot["lot_id"]), {"assigned_camp": {"roster_id": "",
			"name": str(lot.get("name", "")), "style": style,
			"headcount": FestivalAssigner.default_headcount(float(lot.get("usable_m2", 0.0)), style),
			"requirements": [], "manual": true, "festival_seeded": true}})
		zones[str(lot.get("zone_id", ""))] = true
		n += 1
	for zid in zones.keys():
		_sync_lot_camps(str(zid))
	if n > 0:
		_save_placement()
	return n


## Take back the camps assign_default_lot_camps gave; the player's own lot
## assignments stay. Returns how many lots were emptied.
func clear_seeded_lot_camps() -> int:
	if not _placement_ready():
		return 0
	var zones := {}
	var n := 0
	for raw in placement.lots.duplicate():
		var lot: Dictionary = raw
		if bool((lot.get("assigned_camp", {}) as Dictionary).get("festival_seeded", false)):
			placement.update_lot(str(lot["lot_id"]), {"assigned_camp": {}})
			zones[str(lot.get("zone_id", ""))] = true
			n += 1
	for zid in zones.keys():
		_sync_lot_camps(str(zid))
	if n > 0:
		_save_placement()
	return n


func set_lot_locked(lot_id: String, on: bool) -> bool:
	if not _placement_ready() or placement.get_lot(lot_id).is_empty():
		return false
	placement.update_lot(lot_id, {"locked": on})
	_save_placement()
	return true


# --- Picking / info ------------------------------------------------------------

## {kind: "lot"|"zone"|"road"|"", id} under a world XZ point — lot first (the
## most specific thing), then zone, then road corridor.
func placement_pick_at(xz: Vector2) -> Dictionary:
	if not _placement_ready():
		return {"kind": "", "id": ""}
	var lid := placement.lot_at(xz)
	if not lid.is_empty():
		return {"kind": "lot", "id": lid}
	var zid := placement.zone_at(xz)
	if not zid.is_empty():
		return {"kind": "zone", "id": zid}
	var rid := placement.road_at(xz, 1.0)
	if not rid.is_empty():
		return {"kind": "road", "id": rid}
	return {"kind": "", "id": ""}


## Record + live numbers for the options bar / harness. {} when unknown.
func placement_info(kind: String, id: String) -> Dictionary:
	if not _placement_ready():
		return {}
	match kind:
		"lot":
			var lot := placement.get_lot(id)
			if lot.is_empty():
				return {}
			var info := lot.duplicate(true)
			info["structures"] = 0
			var cid := str(lot.get("camp_area_id", ""))
			if not cid.is_empty() and is_instance_valid(_camp_area_runtime):
				info["structures"] = _camp_area_runtime.area_structure_count(cid)
			info["orphan"] = not cid.is_empty() and camp_areas.get_area(cid).is_empty()
			info["size_class"] = FestivalAssigner.size_class(float(lot.get("usable_m2", 0.0)))
			return info
		"zone":
			var zone := placement.get_zone(id)
			if zone.is_empty():
				return {}
			var info := zone.duplicate(true)
			info["lots"] = placement.lots_for_zone(id).size()
			info["area_m2"] = CampAreaLayer.record_area(zone)
			return info
		"road":
			var road := placement.get_road(id)
			if road.is_empty():
				return {}
			var info := road.duplicate(true)
			var pts: PackedVector2Array = road["points"]
			var l := 0.0
			for i in range(pts.size() - 1):
				l += pts[i].distance_to(pts[i + 1])
			info["length_m"] = l
			info["width_m"] = float(road["half_width_m"]) * 2.0
			return info
	return {}


## Whole-site (or one zone's) readout for the options bar.
func placement_summary(zone_id: String = "") -> Dictionary:
	if not _placement_ready():
		return {}
	var lots: Array = placement.lots if zone_id.is_empty() else placement.lots_for_zone(zone_id)
	var people := 0
	var assigned := 0
	var usable := 0.0
	for l: Dictionary in lots:
		usable += float(l.get("usable_m2", 0.0))
		var ac: Dictionary = l.get("assigned_camp", {})
		if not ac.is_empty():
			people += int(ac.get("headcount", 0))
			if not str(ac.get("roster_id", "")).is_empty():
				assigned += 1
	var unplaced := 0
	var placed_ids: Dictionary = {}
	for l: Dictionary in placement.lots:
		placed_ids[str((l.get("assigned_camp", {}) as Dictionary).get("roster_id", ""))] = true
	for e: Dictionary in placement.roster:
		if not placed_ids.has(str(e["id"])):
			unplaced += 1
	return {"roads": placement.roads.size(), "zones": placement.zones.size(),
		"lots": lots.size(), "usable_m2": usable, "people": people,
		"assigned": assigned, "roster": placement.roster.size(), "unplaced": unplaced}


# --- Road helpers --------------------------------------------------------------

## A road along edge `edge_i` of a zone, inset by `inset_m`; the zone fronts it.
func road_from_zone_edge(zone_id: String, edge_i: int, inset_m: float = 6.0,
		params: Dictionary = {}) -> String:
	if not _placement_ready():
		return ""
	var zone := placement.get_zone(zone_id)
	if zone.is_empty():
		return ""
	var pts := FestivalPlacementLayer.road_from_zone_edge(zone["polygon"], edge_i, inset_m, inset_m)
	var rid := add_festival_road(pts, params)
	if not rid.is_empty():
		var ids: Array = (zone.get("road_ids", []) as Array).duplicate()
		ids.push_front(rid)
		update_placement_zone(zone_id, {"road_ids": ids})
	return rid


func road_from_zone_spine(zone_id: String, params: Dictionary = {}) -> String:
	if not _placement_ready():
		return ""
	var zone := placement.get_zone(zone_id)
	if zone.is_empty():
		return ""
	var pts := FestivalPlacementLayer.road_from_zone_spine(zone["polygon"])
	var rid := add_festival_road(pts, params)
	if not rid.is_empty():
		var ids: Array = (zone.get("road_ids", []) as Array).duplicate()
		ids.push_front(rid)
		update_placement_zone(zone_id, {"road_ids": ids})
	return rid


# --- Undo (both layers at once) ------------------------------------------------

func push_placement_undo() -> void:
	if not _placement_ready():
		return
	_placement_undo.append({"placement": placement.snapshot(), "camps": camp_areas.snapshot()})
	while _placement_undo.size() > PLACEMENT_UNDO_MAX:
		_placement_undo.pop_front()


func can_undo_placement() -> bool:
	return not _placement_undo.is_empty()


func undo_placement() -> bool:
	if _placement_undo.is_empty() or placement == null or camp_areas == null:
		return false
	var snap: Dictionary = _placement_undo.pop_back()
	placement.restore(snap["placement"])
	camp_areas.restore(snap["camps"])
	_camp_excl_index = null
	var rt := _ensure_camp_area_runtime()
	if rt != null:
		rt.sync(camp_areas, _camp_ctx())
	camp_areas.save_to(_camp_areas_path)
	_save_placement()
	clear_placement_highlight()
	return true


# --- Highlight -----------------------------------------------------------------

## Drape an outline on the ground (the picked road / zone / lot).
func update_placement_highlight(poly: PackedVector2Array, color: Color = Color(0.9, 0.55, 0.95, 0.35)) -> void:
	if _main == null or poly.size() < 3:
		clear_placement_highlight()
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	if _placement_highlight == null or not is_instance_valid(_placement_highlight):
		_placement_highlight = MeshInstance3D.new()
		_placement_highlight.name = "PlacementHighlight"
		terrain.add_child(_placement_highlight)
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_placement_highlight.material_override = mat
	(_placement_highlight.material_override as StandardMaterial3D).albedo_color = color
	var footing := _highlight_footing_grid(true)
	_placement_highlight.mesh = TerrainBuilder.build_polygon_highlight(
		poly, footing["grid"], footing["res"], footing["extent"], _built_center_elev)
	_placement_highlight.visible = true


func clear_placement_highlight() -> void:
	if _placement_highlight != null and is_instance_valid(_placement_highlight):
		_placement_highlight.visible = false
		_placement_highlight.mesh = null


func _apply_building_textures() -> void:
	var roof_mat := _make_world_roof_material()
	var blocks := BuildingBuilder.block_meshes(_buildings_root)
	if not blocks.is_empty():
		var wall_mat := BuildingBuilder.make_wall_material()
		for mi in blocks:
			mi.material_override = null
			mi.set_surface_override_material(0, wall_mat)
			mi.set_surface_override_material(1, roof_mat)
		var uv2_ok := ((blocks[0].mesh as ArrayMesh).surface_get_format(1) & Mesh.ARRAY_FORMAT_TEX_UV2) != 0
		print("TerrainLoader: roof ortho=%s (hyper=%s detail=%s uv2=%s) on %d blocks" % [
			str((roof_mat as ShaderMaterial).get_shader_parameter("use_ortho")),
			str(_hyper_drape != null), str(_detail_drape != null), str(uv2_ok), blocks.size()])
	# Styled buildings are separate MeshInstance3D children; their roofs share the
	# same world material so a styled house still matches its merged neighbours.
	if _custom_buildings_root != null and is_instance_valid(_custom_buildings_root):
		for child in _custom_buildings_root.get_children():
			var cmi := child as MeshInstance3D
			if cmi == null or cmi.mesh == null:
				continue
			if cmi.mesh.get_surface_count() > 1:
				cmi.set_surface_override_material(1, roof_mat)
	# New materials start on the plain shaders.
	ruins().apply_to_street()


## Roof material for buildings placed in WORLD coordinates: ortho projection from
## the hyper patch when it has arrived, else the 3 km detail drape (UV2 remapped
## by the extent ratio), else plain procedural. The modal's studio preview keeps
## BuildingBuilder.make_roof_material() — studio coordinates are not world coords.
func _make_world_roof_material() -> Material:
	var mat := BuildingBuilder.make_roof_material()
	var ortho: Texture2D = _hyper_drape if _hyper_drape != null else _detail_drape
	if ortho == null or not (mat is ShaderMaterial):
		return mat
	var sm := mat as ShaderMaterial
	sm.set_shader_parameter("use_ortho", true)
	sm.set_shader_parameter("ortho_tex", ortho)
	var ortho_half := _detail_half_extent if _hyper_drape == null \
		else (_hyper_half_m if _hyper_half_m > 0.0 else _hyper_half_extent())
	var scale := BuildingBuilder.roof_ortho_uv_scale(ortho_half)
	sm.set_shader_parameter("ortho_uv_scale", scale)
	# Ortho texture covers this half-extent; UV2 is ORTHO_HALF-normalized then
	# scaled — Mercator-correct samples into that coverage square.
	var bb := GeoMath.bbox_for(_lat, _lon, ortho_half)
	sm.set_shader_parameter("ortho_bbox", TerrainBuilder.bbox_to_shader_vec4(bb))
	sm.set_shader_parameter("correct_ortho_mercator", true)
	return mat


## ---------------------------------------------------------------------------
## Build
## ---------------------------------------------------------------------------

func _build_terrain() -> void:
	if _built:
		return
	_built = true

	var grid := TerrainBuilder.resample(_elev_grid, _elev_cols, _elev_rows, MESH_RES)
	var center_elev := TerrainBuilder.mean_elevation(grid)
	var extent := _half_extent * 2.0
	_base_dem_grid = grid
	_built_center_elev = center_elev
	_built_extent = extent
	_terrain_edits = TerrainEditGrid.create_empty(MESH_RES)
	_terrain_edits.load_for_map(_lat, _lon)
	_load_edit_tiles()
	_load_user_water()
	_load_part_inventory()
	_load_chore_ledger()
	_load_printed_objects()
	_load_earthworks()
	_refresh_water_data()

	var grids := _compose_terrain_grids(false)
	_built_grid = grids["built"]
	_built_collision_grid = grids.get("collision_coarse", _built_grid)
	_footing_grid = grids["footing"]
	_detail_surface_grid = grids["detail_surface"]
	_detail_collision_active = not _detail_surface_grid.is_empty()

	if not _detail_surface_grid.is_empty():
		_spawn_ground_y = TerrainBuilder.height_at_world_xz_rect(
			_detail_surface_grid, _detail_elev_cols, _detail_elev_rows,
			_detail_extent_m(), center_elev, 0.0, 0.0)
	else:
		_spawn_ground_y = TerrainBuilder.height_at_world_xz(
			_built_grid, MESH_RES, extent, center_elev, 0.0, 0.0)

	var terrain := TerrainBuilder.build_terrain_node(
		_built_grid, MESH_RES, extent, center_elev, _drape, null, _detail_extent_m())
	terrain.name = "Terrain"
	if _main != null:
		_main.add_child(terrain)

	_migrate_legacy_edits_to_tiles()
	if not _detail_surface_grid.is_empty():
		_rebuild_detail_patch(terrain)
	if _built_collision_grid.size() == _built_grid.size():
		TerrainBuilder.update_terrain_collision(
			terrain, _built_collision_grid, MESH_RES, extent, center_elev)
	_stamp_drape_mercator_bboxes(terrain)
	_ensure_height_field(terrain)
	# No-op when _rebuild_detail_patch above already baked the current sink.
	_refresh_detail_sink()

	# Temp floor stays until _finalize_spawn_actors seats the player on composed ground.
	_setup_terrain_edit_ui()
	_setup_edit_toolbar()
	_setup_terrain_options_ui()
	_setup_vegetation()
	_setup_placed_props()
	_setup_auto_vegetation()
	_load_progress_mark_done("walkable")
	if _load_overlay != null:
		_load_overlay.enter_compact_mode()
	_load_hint = ""
	_update_load_ui()
	var lo := INF
	var hi := -INF
	for v in grid:
		if not is_nan(v):
			lo = minf(lo, v)
			hi = maxf(hi, v)
	var ground := terrain.get_node_or_null("Ground") as MeshInstance3D
	var aabb := ground.get_aabb() if ground != null else AABB()
	print("TerrainLoader: built terrain at %.4f,%.4f (%.0f km square, drape=%s) elev %.0f..%.0f m, aabb size=%s, spawn ground y=%.1f" % [
		_lat, _lon, extent / 1000.0, "yes" if _drape != null else "no", lo, hi, str(aabb.size), _spawn_ground_y])


## Legacy entry for in-game refresh paths that still gate on elev+img flags.
func _try_build() -> void:
	if _built or not _elev_done or not _img_done:
		return
	_build_terrain()


func _reseat_player() -> void:
	if _main == null:
		return
	var player := _main.get_node_or_null("Player")
	if player == null:
		return
	var xz := _spawn_xz()
	var gy := _spawn_ground_y
	if xz != Vector2.ZERO:
		gy = _ground_height_at(xz.x, xz.y)
	var spawn := Vector3(xz.x, gy + TerrainBuilder.PLAYER_SPAWN_CLEARANCE_M, xz.y)
	player.global_position = spawn
	if player is CharacterBody3D:
		(player as CharacterBody3D).velocity = Vector3.ZERO
	if "player_spawn_position" in _main:
		_main.player_spawn_position = spawn
	if "fall_start_height" in player:
		player.fall_start_height = spawn.y
		player.highest_point_during_fall = spawn.y


## Where a fresh (non-resume) load puts the player: the site's location marker
## (the Sphere-of-Influence centre the player drags around), so moving the marker
## moves the spawn. Read straight from the per-map SoiConfig because SoiService
## is only bound to this map AFTER the spawn pass. A map whose marker was never
## moved has it at the origin, which is the old behaviour.
func _spawn_xz() -> Vector2:
	var cfg := SoiConfig.load_for_map(_lat, _lon)
	var xz := Vector2(cfg.center_x, cfg.center_z)
	# A marker dragged off the built terrain would spawn the player in the void.
	var limit := maxf(_half_extent - 50.0, 0.0)
	if not (is_finite(xz.x) and is_finite(xz.y)) or absf(xz.x) > limit or absf(xz.y) > limit:
		return Vector2.ZERO
	return xz


## True once the terrain is built, i.e. ground_height_at answers in world Y.
## Before that it samples grids that are not centred yet (and the actors stand
## on the temporary load floor), so nothing may treat its heights as ground.
func is_terrain_ready() -> bool:
	return _built


## Make sure the map has a survey drone (a save resume skips the spawn pass, and
## an older save may not carry one). Used by the remote drone-view hotkey.
func ensure_explore_drone() -> Node3D:
	if _main == null:
		return null
	var drone := _main.get_node_or_null("FPVDrone") as FPVDrone
	if drone == null:
		drone = FPV_DRONE_SCENE.instantiate() as FPVDrone
		if drone == null:
			return null
		drone.name = "FPVDrone"
		_main.add_child(drone)
	_explore_drone = drone
	return drone


## Re-seat player + explore drone once the final hi-res footing is in place.## Re-seat player + explore drone once the final hi-res footing is in place.
func _finalize_spawn_actors() -> void:
	if _main == null:
		return
	_remove_temp_floor()
	if not _from_resume:
		_reseat_player()
	_relocate_player_off_buildings()
	_sync_actors_to_ground(true)
	var player := _main.get_node_or_null("Player")
	if player != null:
		_spawn_explore_drone(player.global_position)
	# Terrain colliders (detail HeightMapShape3D + edit-tile shapes) may not be
	# registered with the physics server in this frame; the height-math seat above
	# is correct but the CharacterBody3D can otherwise fall onto the lower coarse
	# collider before the real surface exists. Wait for the physics server, then
	# reseat on the true topmost surface via raycast.
	await get_tree().physics_frame
	await get_tree().physics_frame
	if not _from_resume:
		_raycast_reseat_player()


## A save RESUME keeps the saved position, but the temporary load floor (an
## infinite WorldBoundary plane at y = 0, _add_temp_floor) must still go. On a
## site whose ground lies below zero (Walton's is ~-95 m) the restored body
## was pushed up onto that plane during the load and left standing on it at
## y = 0 for good — every resume there came back in mid-air. Removes the
## floor, waits for the real colliders, then puts the player back exactly
## where they were saved, with the fall tracker reset so the move is not a fall.
func _finalize_resume_actors() -> void:
	if _main == null:
		return
	_remove_temp_floor()
	var player := _main.get_node_or_null("Player") as Node3D
	if player == null:
		return
	var saved: Variant = _main.get("player_spawn_position")
	await get_tree().physics_frame
	await get_tree().physics_frame
	if not is_instance_valid(player) or not (saved is Vector3):
		return
	var pos: Vector3 = saved
	# A vehicle carries its rider; leave them be. The survey drone does NOT:
	# a world saved mid-flight parks the body here, and skipping it left the
	# body on the vanished load floor (y 0, ~73 m over Mount Vernon's ground).
	if bool(player.get("is_riding")) and not bool(player.get("is_fpv_drone_mode")):
		return
	# A world reloaded at a different size (Terrain options → Apply & reload)
	# is centred on a different mean elevation, so the saved Y belongs to the
	# old frame — hundreds of metres off on a big world — and a smaller world
	# can leave the saved spot past its edge. Keep the spot, fix the height.
	var limit := maxf(_half_extent - 50.0, 0.0)
	pos.x = clampf(pos.x, -limit, limit)
	pos.z = clampf(pos.z, -limit, limit)
	player.global_position = pos + Vector3(0.0, 0.05, 0.0)
	if player is CharacterBody3D:
		(player as CharacterBody3D).velocity = Vector3.ZERO
	if "fall_start_height" in player:
		player.fall_start_height = pos.y
		player.highest_point_during_fall = pos.y
	if "void_reference_y" in player:
		player.void_reference_y = pos.y
	var footing := _ground_height_at(pos.x, pos.z)
	# Up in the air: it may be a bridge that stands only seconds from now.
	_resumed_up = pos if is_finite(footing) and pos.y > footing + 1.5 else Vector3.INF
	if is_finite(footing) and (pos.y < footing - 0.5 or pos.y > footing + RESUME_MAX_ABOVE_GROUND_M):
		print("TerrainLoader: resumed player %.1f m off the ground — reseating" % (pos.y - footing))
		_raycast_reseat_player()


## Lift the player to just above the true collision surface (topmost raycast hit),
## guarding against props/buildings by ignoring hits far above the DEM footing.
func _raycast_reseat_player() -> void:
	if _main == null:
		return
	var player := _main.get_node_or_null("Player") as CharacterBody3D
	if player == null:
		return
	var pos := player.global_position
	# On a bridge the footing is its deck: the road below is not where they stood.
	var footing := surface_near(pos.x, pos.z, pos.y)
	var ry := _raycast_ground_y(pos.x, pos.z)
	var surface := footing
	# Prefer the raycast when it agrees with the DEM footing to within a few
	# metres (a prop/building hit would sit much higher — fall back to footing).
	if is_finite(ry) and ry >= footing - 0.5 and ry <= footing + 6.0:
		surface = maxf(footing, ry)
	var over := city_deck_set()
	if over != null and over.near(pos.x, pos.z):
		surface = footing   # the ray stops on the bridge above someone standing under it
	var target_y := surface + TerrainBuilder.PLAYER_SPAWN_CLEARANCE_M
	if absf(pos.y - target_y) < 0.05:
		return
	pos.y = target_y
	player.global_position = pos
	player.velocity = Vector3.ZERO
	if "fall_start_height" in player:
		player.fall_start_height = pos.y
		player.highest_point_during_fall = pos.y
	if "void_reference_y" in player:
		player.void_reference_y = pos.y
	_raycast_reseat_drone()


## Lift the explore drone onto the true collision surface (same physics-frame race
## as the player — it is seated before the terrain colliders register).
func _raycast_reseat_drone() -> void:
	if _main == null:
		return
	var drone := _main.get_node_or_null("FPVDrone") as Node3D
	if drone == null:
		return
	var pos := drone.global_position
	var footing := _ground_height_at(pos.x, pos.z)
	var ry := _raycast_ground_y(pos.x, pos.z)
	var surface := footing
	if is_finite(ry) and ry >= footing - 0.5 and ry <= footing + 6.0:
		surface = maxf(footing, ry)
	var target_y := surface + DRONE_GROUND_CLEARANCE_M
	if pos.y >= target_y - 0.05:
		return
	pos.y = target_y
	drone.global_position = pos
	if "drone_spawn_position" in drone:
		drone.drone_spawn_position = pos


## If the spawn XZ sits inside an OSM building footprint, move the player to the
## nearest open ground. No-op when the centre is already clear or when there are
## no buildings (also skipped entirely on save resume via _finalize_spawn_actors).
func _relocate_player_off_buildings() -> void:
	if _buildings_data.is_empty():
		return
	var player := _main.get_node_or_null("Player") as Node3D
	if player == null:
		return
	var origin := Vector2(player.global_position.x, player.global_position.z)
	if not _xz_inside_building(origin.x, origin.y):
		return
	var clear: Variant = _search_clear_xz(origin)
	if clear == null:
		# Fully built-up within the search radius — leave the player where it was.
		return
	var target: Vector2 = clear
	var pos := player.global_position
	pos.x = target.x
	pos.z = target.y
	player.global_position = pos
	if player is CharacterBody3D:
		(player as CharacterBody3D).velocity = Vector3.ZERO
	if "player_spawn_position" in _main:
		_main.player_spawn_position = pos


func _xz_inside_building(x: float, z: float) -> bool:
	return bool(BuildingPicker.pick_at_xz(_buildings_data, x, z).get("valid", false))


## Widening-ring search for the nearest XZ not inside any building footprint.
## Returns a Vector2 (with a small outward margin) or null if none found.
func _search_clear_xz(origin: Vector2) -> Variant:
	var radius := SPAWN_CLEAR_RING_STEP_M
	while radius <= SPAWN_CLEAR_MAX_RADIUS_M:
		for i in SPAWN_CLEAR_ANGLE_STEPS:
			var ang := TAU * float(i) / float(SPAWN_CLEAR_ANGLE_STEPS)
			var dir := Vector2(cos(ang), sin(ang))
			var cand := origin + dir * radius
			if not _xz_inside_building(cand.x, cand.y):
				# Push a little further along the same bearing so we clear the wall.
				var pushed := cand + dir * SPAWN_CLEAR_MARGIN_M
				if not _xz_inside_building(pushed.x, pushed.y):
					return pushed
				return cand
		radius += SPAWN_CLEAR_RING_STEP_M
	return null


func _terrain_height_at(x: float, z: float) -> float:
	return _ground_height_at(x, z)


## Public footing sampler for PlacedPropService / TerrainSurfaceQuery.
func ground_height_at(x: float, z: float) -> float:
	return _ground_height_at(x, z)


func has_detail_footing() -> bool:
	return not _detail_footing_grid().is_empty()


func _detail_footing_grid() -> PackedFloat32Array:
	if not _detail_surface_grid.is_empty():
		return _detail_surface_grid
	if _detail_elev_done and not _detail_elev_grid.is_empty():
		_detail_surface_grid = _compose_detail_surface(true)
		return _detail_surface_grid
	return PackedFloat32Array()


## The ground at (x, z): the FLOOR inside a structure's opening (a sunken
## room, a basement), else the edited terrain surface. Every system that
## seats something reads this, so props, vegetation, people and the player's
## reseat all land on the floor of a basement rather than on the soil that
## used to fill it.
func _ground_height_at(x: float, z: float) -> float:
	var ew := _earthworks_or_null()
	if ew != null and not ew.holes.is_empty():
		var h := StructureEarthworks.hole_at(ew.holes, Vector2(x, z))
		if not h.is_empty():
			return float(h["floor"])
	return _surface_height_raw(x, z, true)


## What water sees: the drawn surface, but a structure's ROOF inside its
## opening (rain runs off a basement / Earthship, never ponds in it).
func water_height_at(x: float, z: float) -> float:
	var ew := _earthworks_or_null()
	if ew != null and not ew.holes.is_empty():
		var h := StructureEarthworks.hole_at(ew.holes, Vector2(x, z))
		if not h.is_empty():
			return maxf(float(h.get("roof", h["floor"])), _surface_height_raw(x, z, true))
	return _surface_height_raw(x, z, true)


## Inside vs outside (°C) for a structure with earthworks, right now:
## [inside, outside], or [] without weather data (EarthTemperature).
func structure_temperature_c(rec: Dictionary) -> Array:
	var ws := get_node_or_null("/root/WeatherService")
	if ws == null or _main == null or not ws.has_method("monthly_mean_temp_c"):
		return []
	var monthly: Array = ws.call("monthly_mean_temp_c")
	var wave := EarthTemperature.annual_wave(monthly)
	if wave.is_empty():
		return []
	var month := int(_main.get("month"))
	var day := int(_main.get("day"))
	var air := float(ws.call("temperature_c", month, day, float(_main.get("day_time"))))
	if not is_finite(air):
		return []
	var doy := float(ws.call("day_of_year0", month, day, false))
	var inside := EarthTemperature.for_spec(StructureEarthworks.spec_for_record(rec), wave, doy,
		air, float(monthly[clampi(month - 1, 0, 11)]))
	return [inside, air]


## The drawn terrain surface (all three tile layers), ignoring openings.
func surface_height_at(x: float, z: float) -> float:
	return _surface_height_raw(x, z, true)


## The ground with no structure earthworks on it: what a structure's absolute
## targets (floor, berm top) are measured against, and its grade.
func ground_without_structures(x: float, z: float) -> float:
	return _surface_height_raw(x, z, false)


## The ground under a terrace field before it was cut: what its level floors
## are measured against (no terraces, no structures).
func ground_without_terraces(x: float, z: float) -> float:
	return _surface_height_raw(x, z, false, false)


## The Terraces child (created on first use).
## Algae and water plants on this world's water (core/aquatic/): what each
## pond or lake holds, painted into the map every water shader reads. Made at
## the end of the load (and on first ask).
func aquatic() -> AquaticRuntime:
	var ar := get_node_or_null(AquaticRuntime.NODE_NAME) as AquaticRuntime
	if ar == null:
		ar = AquaticRuntime.new()
		ar.name = AquaticRuntime.NODE_NAME
		ar.setup(self, _lat, _lon)
		add_child(ar)
	return ar


func terraces() -> TerraceRuntime:
	var tr := get_node_or_null("Terraces") as TerraceRuntime
	if tr == null:
		tr = TerraceRuntime.new()
		tr.name = "Terraces"
		tr.loader = self
		add_child(tr)
	return tr


func _terraces_or_null() -> TerraceRuntime:
	return get_node_or_null("Terraces") as TerraceRuntime


## The edit toolbar's Terrace tool, opened on a field (the crosshair's
## Interact on a terrace field).
func open_terrace_editor(field_id: String) -> void:
	if _edit_toolbar_ui == null or field_id.is_empty():
		return
	_edit_toolbar_ui.call("open_with_section", "terrain")
	_edit_toolbar_ui.call("_set_active_tool", "terrace")
	var tt: Variant = _edit_toolbar_ui.get("_terrace_tools")
	if tt != null:
		tt.call("select", field_id)


## The terrace tile layer the Terraces child writes into.
func terrace_tile_layer() -> TerrainEditTiles:
	_ensure_tile_stack()
	return _terrace_tiles


## Push the terrace layer into the rendered terrain (the structure path: props
## on the touched tiles follow, the water re-derives, people re-bake their nav).
func commit_terrace_tiles(touched_keys: Array) -> void:
	commit_structure_tiles(touched_keys)


func _surface_height_raw(x: float, z: float, with_structures: bool, with_terraces: bool = true) -> float:
	var detail := _detail_footing_grid()
	var in_detail := absf(x) <= _detail_half_extent and absf(z) <= _detail_half_extent
	var fallback := PackedFloat32Array()
	if in_detail and detail.is_empty() and _detail_elev_resolved:
		fallback = _compose_base_footing_grid(true)
	var y := TerrainBuilder.sample_footing_height(
		x, z, _built_grid, MESH_RES, _built_extent, _built_center_elev,
		detail, _detail_elev_cols, _detail_elev_rows, _detail_extent_m(),
		fallback)
	if _built_grid.is_empty() and detail.is_empty():
		return _spawn_ground_y + _edit_tile_delta(x, z, with_structures, with_terraces)
	# High-resolution edit layer sits on top of the composed DEM footing (this is
	# the EXACT edited surface at 1.5 m resolution — the grids stay edit-free).
	return y + _edit_tile_delta(x, z, with_structures, with_terraces)


func _edit_tile_delta(x: float, z: float, with_structures: bool = true, with_terraces: bool = true) -> float:
	var d := 0.0 if _edit_tiles == null else _edit_tiles.sample_delta(x, z)
	if _channel_tiles != null:
		d += _channel_tiles.sample_delta(x, z)
	if _city_tiles != null:
		d += _city_tiles.sample_delta(x, z)
	if with_terraces and _terrace_tiles != null:
		d += _terrace_tiles.sample_delta(x, z)
	if with_structures and _structure_tiles != null:
		d += _structure_tiles.sample_delta(x, z)
	return d


## The Earthworks child (created on first use).
func _structure_works() -> EarthworksRuntime:
	var ew := get_node_or_null("Earthworks") as EarthworksRuntime
	if ew == null:
		ew = EarthworksRuntime.new()
		ew.name = "Earthworks"
		ew.loader = self
		add_child(ew)
	return ew


func _earthworks_or_null() -> EarthworksRuntime:
	return get_node_or_null("Earthworks") as EarthworksRuntime


## Public: the earthworks runtime (probes, the prop editor's readout).
func structure_earthworks() -> EarthworksRuntime:
	return _structure_works()


## The structure tile layer the Earthworks child writes into.
func structure_tile_layer() -> TerrainEditTiles:
	_ensure_tile_stack()
	return _structure_tiles


## Openings for water: {poly, roof} — rain on a roof runs off it, never into
## the room below.
## Walls + doors of every structure's opening, for the people's nav grid.
## Placed houses with a drawn plan, for the NPC nav grid (HouseNav):
## [{id, xf, doc, bounds, osm_idx}]. Empty on a world with none.
func house_nav_houses() -> Array:
	var out: Array = []
	if _placed_prop_layer == null or _main == null:
		return out
	for item in _placed_prop_layer.props:
		if not (item is Dictionary):
			continue
		var rec: Dictionary = item
		var bs: Variant = rec.get("building_spec")
		if not (bs is Dictionary) or not HouseSync.has_plan(bs as Dictionary):
			continue
		if bool(rec.get("packed", false)):
			continue
		var node := PlacedPropRuntime.find_by_prop_id(_main, str(rec.get("id", "")))
		if node == null:
			continue
		var doc := HouseDoc.normalize(((bs as Dictionary)["plan"] as Dictionary).duplicate(true))
		var xf := HouseInteriorBuilder.plan_xf(node.global_transform, bs as Dictionary)
		out.append({"id": str(rec.get("id", "")), "xf": xf, "doc": doc,
			"bounds": HouseNav.bounds(doc, xf),
			"osm_idx": int(rec.get("building_idx", -1)) if str(rec.get("type", "")) == "osm" else -1,
			"rev": hash(doc) ^ hash(Vector3i(roundi(xf.origin.x * 20.0), roundi(xf.origin.y * 20.0), roundi(xf.origin.z * 20.0))) ^ roundi(xf.basis.get_euler().y * 100.0)})
	return out


func earthworks_nav_entries() -> Array:
	var ew := _earthworks_or_null()
	return [] if ew == null else ew.nav_entries()


func earthworks_roofs() -> Array:
	var ew := _earthworks_or_null()
	return [] if ew == null else ew.holes.duplicate()


## Push the structure layer into the rendered terrain, then everything that
## sits on or flows over the ground follows (as a channel carve does), plus
## what a carve never needed: the water's own re-derive and the people's nav.
func commit_structure_tiles(touched_keys: Array) -> void:
	commit_channel_tiles(touched_keys)
	# Props standing on the touched tiles follow the ground, one by one (the
	# channel path's light reground rebuilds EVERY prop when one moves: ~5 s
	# on Bombay Beach). A structure seats on its own grade and is skipped.
	if _placed_prop_layer != null and _main != null:
		var gfn := Callable(self, "_ground_height_at")
		for item in _placed_prop_layer.props:
			if not (item is Dictionary):
				continue
			var d: Dictionary = item
			if StructureEarthworks.is_on(d):
				continue
			var xz := Vector2(float(d.get("x", 0.0)), float(d.get("z", 0.0)))
			if not _xz_in_touched_tiles(xz, touched_keys):
				continue
			var gy := _ground_height_at(xz.x, xz.y)
			if absf(gy - float(d.get("ground_y", gy))) <= 0.01:
				continue
			d["ground_y"] = gy
			var node := PlacedPropRuntime.find_by_prop_id(_main, str(d.get("id", "")))
			if node != null:
				PlacedPropRuntime.apply_record_to_prop(node, d, gfn)
		PlacedPropHosts.settle(_main, _placed_prop_layer)
	_on_terrain_tiles_changed(touched_keys)
	if not is_inside_tree():
		return
	var bridge: Object = _npc_bridge_cached()
	if bridge != null and bridge.has_method("notify_world_changed"):
		bridge.call("notify_world_changed")


## HeightField collider hook: inside an opening (grown by one cell, since a
## collider quad is 1.5 m and the drawn cut is exact) the collider drops
## under the floor, so nothing invisible stands in the room. The Earthworks
## collar collider carries the ground outside the wall instead.
func _structure_collider_hook(key: Vector2i, hm: PackedFloat32Array) -> PackedFloat32Array:
	var ew := _earthworks_or_null()
	if ew == null or ew.holes.is_empty() or _composed_tiles == null:
		return hm
	var rect := _composed_tiles.tile_world_rect(key)
	var cell := _composed_tiles.cell_m
	var e := _composed_tiles.tile_cells + 1
	for h in ew.holes:
		var hr: Rect2 = h["rect"]
		if not hr.grow(cell * 2.0).intersects(rect):
			continue
		var poly: PackedVector2Array = h["poly"]
		var low := float(h["floor"]) - StructureEarthworks.INTERIOR_SINK_M
		for lj in e:
			for li in e:
				var p := rect.position + Vector2(float(li) * cell, float(lj) * cell)
				if not hr.grow(cell * 1.6).has_point(p):
					continue
				if Geometry2D.is_point_in_polygon(p, poly) or StructureEarthworks.poly_edge_dist(p, poly) <= cell * 1.5:
					var i := lj * e + li
					hm[i] = minf(hm[i], low)
	return hm


## Ensure the channel + composed stores exist (same grid as the player layer).
func _ensure_tile_stack() -> void:
	if _edit_tiles == null:
		_edit_tiles = TerrainEditTiles.new()
	if _channel_tiles == null:
		_channel_tiles = TerrainEditTiles.new()
	if _composed_tiles == null:
		_composed_tiles = TerrainEditTiles.new()
		_composed_edit_keys = null
		_sink_snap = null
	if _structure_tiles == null:
		_structure_tiles = TerrainEditTiles.new()
	if _terrace_tiles == null:
		_terrace_tiles = TerrainEditTiles.new()
	if _city_tiles == null:
		_city_tiles = TerrainEditTiles.new()


## Fold every tile either layer dirtied since the last call into the composed
## store (which marks those composed tiles dirty for the HeightField). Bound as
## the HeightField's `pre_consume`, so every queue/reconcile site stays as is.
func _sync_composed_tiles() -> void:
	_ensure_tile_stack()
	var keys := {}
	for k in _edit_tiles.consume_dirty():
		keys[k] = true
	for k in _channel_tiles.consume_dirty():
		keys[k] = true
	# Ground under the streets changed: the street tiles there are graded again.
	if not keys.is_empty() and _city != null and is_instance_valid(_city):
		_city.streets().ground_changed(keys.keys())
		_city.ground_changed()
	for k in _city_tiles.consume_dirty():
		keys[k] = true
	# Ground under a terrace changed (a sculpt, a re-carve): its floors are
	# absolute, so its deltas are measured again.
	var tr := _terraces_or_null()
	if tr != null:
		for k in keys.keys():
			if tr.covers_tile(k):
				tr.ground_rev += 1
				break
	for k in _terrace_tiles.consume_dirty():
		keys[k] = true
	# Ground under a structure changed (a sculpt, a channel re-carve): its
	# floor and berm tops are absolute, so its deltas are measured again.
	var ew := _earthworks_or_null()
	if ew != null:
		for k in keys.keys():
			if ew.covers_tile(k):
				ew.ground_rev += 1
				break
	for k in _structure_tiles.consume_dirty():
		keys[k] = true
	if keys.is_empty():
		return
	_composed_tiles.compose_from(composed_layers(), keys.keys())
	if _composed_edit_keys != null:
		for k: Vector2i in keys:
			if _composed_tiles.tile_has_edits(k):
				_composed_edit_keys[k] = true
			else:
				_composed_edit_keys.erase(k)
		_composed_sig_parts = ""
	for k: Vector2i in keys:
		_sink_snap_stale[k] = true
	_drawn_ground_rev += 1


## Deep copies of the player + channel layers for a worker thread (drainage
## analysis samples the EDITED surface off the main thread).
func tile_layers_snapshot() -> Array:
	_ensure_tile_stack()
	return [_edit_tiles.clone(), _channel_tiles.clone(), _city_tiles.clone(), _structure_tiles.clone(), _terrace_tiles.clone()]


## The layers the HeightField draws, in the order they are summed (the order
## matters to the last bit: CityStreets composes its tiles the same way off the
## main thread and hands them over only if they match).
func composed_layers() -> Array:
	_ensure_tile_stack()
	return [_channel_tiles, _edit_tiles, _city_tiles, _structure_tiles, _terrace_tiles]


func city_tile_layer() -> TerrainEditTiles:
	_ensure_tile_stack()
	return _city_tiles


func edit_tile_layer() -> TerrainEditTiles:
	_ensure_tile_stack()
	return _edit_tiles


## The procedural channel layer the WaterNetwork carves into.
func channel_tile_layer() -> TerrainEditTiles:
	_ensure_tile_stack()
	return _channel_tiles


## Push freshly-carved channel tiles into the rendered terrain. Tiles under the
## player reconcile immediately (so nobody stands over a sunk DetailGround);
## the rest go through the HeightField's per-frame budget.
func commit_channel_tiles(touched_keys: Array) -> void:
	_ensure_edit_tiles()
	if _height_field != null and is_instance_valid(_height_field):
		_height_field.queue_dirty()
		var player := _main.get_node_or_null("Player") as Node3D if _main != null else null
		if player != null and _xz_in_touched_tiles(
				Vector2(player.global_position.x, player.global_position.z), touched_keys):
			_height_field.reconcile_dirty_now()
	_refresh_detail_sink()
	_reseat_actors_after_edit(touched_keys)


## What people have done to the ground at a world XZ (m): sculpting, terraces and
## structures, WITHOUT the procedural stream channels (terrain_edit_delta_at has
## those too, so on a carved stream it is never 0).
func player_ground_delta_at(x: float, z: float) -> float:
	var d := _edit_tile_delta(x, z)
	if _channel_tiles != null:
		d -= _channel_tiles.sample_delta(x, z)
	if _city_tiles != null:
		d -= _city_tiles.sample_delta(x, z)
	return d


## Public: net player edit (m) at a world XZ — the dock's live cursor readout.
func terrain_edit_delta_at(x: float, z: float) -> float:
	return _edit_tile_delta(x, z)


## Cut/fill volume estimate for the whole edit layer (m³) for the dock readout.
func edit_volume_estimate() -> Dictionary:
	if _edit_tiles == null:
		return {"cut_m3": 0.0, "fill_m3": 0.0, "net_m3": 0.0}
	return _edit_tiles.volume_estimate()


## True surface Y at (x, z) from a downward physics raycast against the live
## terrain collision — the topmost hit, so it never reports the lower (sunk)
## coarse collider that underlies the hi-res detail patch. Returns NAN when the
## physics space isn't ready or nothing is hit.
func _raycast_ground_y(x: float, z: float) -> float:
	if _main == null or not _main.is_inside_tree():
		return NAN
	var main3d := _main as Node3D
	if main3d == null:
		return NAN
	var world: World3D = main3d.get_world_3d()
	if world == null:
		return NAN
	var space: PhysicsDirectSpaceState3D = world.direct_space_state
	if space == null:
		return NAN
	var top := _built_center_elev + 4000.0
	var params := PhysicsRayQueryParameters3D.create(
		Vector3(x, top, z), Vector3(x, top - 9000.0, z))
	params.collide_with_areas = false
	params.collide_with_bodies = true
	var hit: Dictionary = space.intersect_ray(params)
	if hit.is_empty():
		return NAN
	return (hit.get("position") as Vector3).y


# ---------------------------------------------------------------------------
# High-resolution edit layer (TerrainEditTiles baked into the detail surface)
# ---------------------------------------------------------------------------

func _edit_tiles_path() -> String:
	return WorldPaths.site_file("terrain_tiles", _lat, _lon, "bin")


func _load_edit_tiles() -> void:
	_edit_tiles = TerrainEditTiles.new()
	var path := _edit_tiles_path()
	if FileAccess.file_exists(path):
		_edit_tiles.load_from_file(path)
	# Fresh stack for this map: the channel layer comes back from the water
	# network's cache (so a returning site renders its channels from frame
	# one) and is then re-carved incrementally once OSM water is known.
	_channel_tiles = TerrainEditTiles.new()
	_composed_tiles = TerrainEditTiles.new()
	_composed_edit_keys = null
	_sink_snap = null
	# The structure layer is re-derived from the prop records once the map is
	# built (the Earthworks child polls them).
	_structure_tiles = TerrainEditTiles.new()
	_terrace_tiles = TerrainEditTiles.new()
	_city_tiles = TerrainEditTiles.new()
	var tr := terraces()
	tr.bind_map(_lat, _lon)
	var ew := _structure_works()
	ew.ground_rev += 1
	var wn := _water_network()
	if wn != null:
		wn.bind_map(_lat, _lon)
		wn.load_cache_into(_channel_tiles)


# ---------------------------------------------------------------------------
# Water network (core/water/) — carved channels, streams, drainage
# ---------------------------------------------------------------------------

## The WaterNetwork child, created on first use.
func _water_network() -> WaterNetwork:
	var wn := get_node_or_null("WaterNetwork") as WaterNetwork
	if wn == null:
		wn = WaterNetwork.new()
		wn.name = "WaterNetwork"
		wn.loader = self
		add_child(wn)
	return wn


func water_network() -> WaterNetwork:
	return _water_network()


## Terrain options' "show water" — the network hides its stream surfaces too.
## Kept: the stream network asks on every change of flow, and reading the
## settings file took ~0.5 ms each time.
var _water_shown := -1


func water_visible() -> bool:
	if _water_shown < 0:
		_water_shown = 1 if bool(_terrain_config().show_water) else 0
	return _water_shown == 1


func _request_water_network_rebuild(force: bool = false) -> void:
	if not _built:
		return
	var wn := _water_network()
	if wn != null:
		wn.request_rebuild(force)


## False from a load's start until its OSM fetch answers (or fails, or the
## load ends). Until then the water network holds its carves: resolving would
## find no mapped streams and wipe the channels loaded from the cache, and
## the next carve would cut them all again (425 tiles on Walton: two carves
## and ~6 s of 15 ms tile rebuilds after every load).
var _osm_water_settled := true


func osm_water_pending() -> bool:
	return not _osm_water_settled


func _settle_osm_water() -> void:
	_osm_water_settled = true


## OSM water items only (the network resolves lines from their centrelines;
## the player's ponds are not flowing water).
func osm_water_items() -> Array:
	return _osm_vectors.get("water", []) as Array


## A frozen, thread-safe copy of the BASE ground (no edit tiles) — exactly
## what `_height_field_base` / `_dem_height_without_earthworks` sample.
func make_water_ground_sampler() -> WaterGroundSampler:
	var s := WaterGroundSampler.new()
	var detail := _detail_footing_grid()
	s.coarse = _built_grid
	s.coarse_res = MESH_RES
	s.coarse_extent_m = _built_extent
	s.center_elev = _built_center_elev
	s.detail = detail
	s.detail_cols = _detail_elev_cols
	s.detail_rows = _detail_elev_rows
	s.detail_extent_m = _detail_extent_m()
	if detail.is_empty() and _detail_elev_resolved:
		s.fallback = _compose_base_footing_grid(true)
	s.flat_y = _spawn_ground_y
	s.roofs = earthworks_roofs()
	return s


## A carve landed on `touched` tiles: things seated on the ground there follow
## it down (vegetation, camps, props) and the water surfaces re-drape.
## `light` = an erosion re-carve: the beds dropped a few cm inside the
## channels, where nothing stands — only placed props (an intake on the bank)
## are re-seated; the forest, camps and still water are left as they are.
func on_channels_carved(touched: Array, light: bool = false) -> void:
	if touched.is_empty():
		return
	if light:
		# Only a prop standing on a touched tile can have moved, and only
		# a move of a centimetre or more is worth rebuilding the props for.
		var moved := false
		if _placed_prop_layer != null:
			for item in _placed_prop_layer.props:
				if not (item is Dictionary):
					continue
				var d: Dictionary = item
				var xz := Vector2(float(d.get("x", 0.0)), float(d.get("z", 0.0)))
				if not _xz_in_touched_tiles(xz, touched):
					continue
				var gy := _ground_height_at(xz.x, xz.y)
				if absf(gy - float(d.get("ground_y", gy))) > 0.01:
					d["ground_y"] = gy
					moved = true
		if moved:
			_rebuild_placed_props()
			if not _user_overlays_ephemeral:
				_placed_prop_layer.save(_lat, _lon)
		return
	_reground_vegetation()
	if _auto_veg_generated:
		_reground_auto_vegetation()
	_reground_camp_areas()
	_reground_placed_props()
	_queue_water_redrape()


## One-time migration of the retired systems (coarse/detail delta grids +
## earthworks meshes) into the unified tile layer, then clear + persist the old
## data so nothing is applied twice. Runs during _build_terrain after the base
## detail surface is composed (edit-free) and before the height field is created.
## Idempotent: it clears the legacy stores after baking, so a second pass finds
## nothing to migrate.
func _migrate_legacy_edits_to_tiles() -> void:
	if _edit_tiles == null:
		return
	var migrated := false
	# 1) Legacy detail_delta grid (hi-res centre edits).
	if _terrain_edits != null and _terrain_edits.has_detail_edits():
		_edit_tiles.bake_delta_grid(_terrain_edits.detail_delta,
			_terrain_edits.detail_res, _terrain_edits.detail_extent_m)
		migrated = true
	# 2) Legacy coarse delta grid.
	if _terrain_edits != null and not _terrain_edits.delta.is_empty():
		for v in _terrain_edits.delta:
			if absf(v) > 1e-4:
				_edit_tiles.bake_delta_grid(_terrain_edits.delta, MESH_RES, _built_extent)
				migrated = true
				break
	# 3) Earthworks (raise / cut) meshes → delta over their footprint.
	for rec_v in _earthworks:
		if not (rec_v is Dictionary):
			continue
		var rec: Dictionary = rec_v
		var pts: PackedVector2Array = (rec as Dictionary).get("points", PackedVector2Array())
		if pts.size() < 3:
			continue
		var kind := str((rec as Dictionary).get("kind", ""))
		var fn := func(x: float, z: float) -> float:
			var base := _height_field_base(x, z)
			if kind == "raise":
				var hy := EarthworksBuilder.height_at_raise(rec, x, z)
				return (hy - base) if not is_nan(hy) else 0.0
			elif kind == "cut":
				var fy := EarthworksBuilder.height_at_cut(rec, x, z)
				return (fy - base) if not is_nan(fy) else 0.0
			return 0.0
		_edit_tiles.bake_delta_fn(_poly_bounds(pts), fn)
		migrated = true
	if not migrated:
		return
	if _terrain_edits != null:
		_terrain_edits.detail_delta = PackedFloat32Array()
		if not _terrain_edits.delta.is_empty():
			_terrain_edits.delta.fill(0.0)
		_terrain_edits.save(_lat, _lon)
	if not _earthworks.is_empty():
		_earthworks.clear()
		_save_earthworks()
	_save_edit_tiles()
	print("TerrainLoader: migrated legacy terrain edits into %d tiles" % _edit_tiles.active_tiles().size())


func _poly_bounds(poly: PackedVector2Array) -> Rect2:
	if poly.is_empty():
		return Rect2()
	var r := Rect2(poly[0], Vector2.ZERO)
	for i in range(1, poly.size()):
		r = r.expand(poly[i])
	return r


func _save_edit_tiles() -> void:
	if _edit_tiles == null:
		return
	_edit_tiles.prune_flat_tiles()
	_edit_tiles.save_to_file(_edit_tiles_path())


## Base (pre-edit-layer) AMSL height the tiles layer over — the composed detail
## DEM footing WITHOUT earthworks or tiles (so no double counting).
func _height_field_base(x: float, z: float) -> float:
	return _dem_height_without_earthworks(x, z)


func _detail_ground_material(terrain: Node3D) -> Material:
	if terrain == null:
		return null
	var dg := terrain.get_node_or_null("DetailGround") as MeshInstance3D
	if dg != null and dg.material_override != null:
		return dg.material_override
	var g := terrain.get_node_or_null("Ground") as MeshInstance3D
	return g.material_override if g != null else null


## Create/refresh the HeightField node under Terrain and re-layer all edit tiles
## onto the current composed base surface. base_fn returns WORLD Y (footing math
## already mean-centres), so the node is configured without a second centring.
func _ensure_height_field(terrain: Node3D) -> void:
	if terrain == null:
		return
	_ensure_tile_stack()
	var hf := terrain.get_node_or_null("HeightField") as TerrainHeightField
	if hf == null:
		hf = TerrainHeightField.new()
		hf.name = "HeightField"
		terrain.add_child(hf)
	_height_field = hf
	hf.pre_consume = Callable(self, "_sync_composed_tiles")
	hf.collider_fn = Callable(self, "_structure_collider_hook")
	hf.mesh_drop_fn = Callable(self, "_city_mesh_drop")
	hf.configure(_composed_tiles, Callable(self, "_height_field_base"),
		_detail_extent_m(), _detail_ground_material(terrain))
	_sync_height_field_shadows(terrain)
	hf.rebuild_all_now()


## Edit tiles cast shadows exactly when the DetailGround around them does. A
## large patch (≥ 3 km) turns the ground's shadows off; tiles that still cast
## then spill a shadow-map texel (15–20 m at that range) off every edge onto
## ground that throws none back, which under a low sun draws a dark staircase
## along each tile and makes it read as a raised slab.
func _sync_height_field_shadows(terrain: Node3D) -> void:
	if _height_field == null or not is_instance_valid(_height_field) or terrain == null:
		return
	var dg := terrain.get_node_or_null("DetailGround") as MeshInstance3D
	if dg != null:
		_height_field.set_cast_shadow(dg.cast_shadow)


## How far the DetailGround surface drops beneath the interior of active edit
## tiles. Deep on purpose: the coarse grid (~12–47 m/vertex) linearly chords
## between samples, so a shallow graded sink could still cut above a hi-res pond
## floor near its banks. A deep drop makes that geometrically impossible, and
## the chasm is always roofed by the opaque tile meshes.
const TILE_SINK_HEADROOM_M := 60.0


## Signature of the active edited-tile set — the sink only depends on WHICH
## tiles exist, so an unchanged set skips the detail-patch rebuild.
func _sink_signature() -> String:
	if _composed_tiles == null:
		return ""
	_sync_composed_tiles()
	if _composed_edit_keys == null:   # built once, then kept up as tiles are composed
		_composed_edit_keys = {}
		for key in _composed_tiles.active_tiles():
			if _composed_tiles.tile_has_edits(key):
				_composed_edit_keys[key] = true
		_composed_sig_parts = ""
	if _composed_sig_parts.is_empty():
		var keys: Array = _composed_edit_keys.keys()
		keys.sort()
		var ks := PackedStringArray()
		for k in keys:
			ks.append(str(k))
		_composed_sig_parts = ";".join(ks) + "|"
	var parts := PackedStringArray([_composed_sig_parts])
	# The DetailGround's boundary-ring samples follow the composed delta, so
	# a structure dug into tiles that were already edited (most of a lived-in
	# site) must still re-sink it: fold the structure layer's shape in.
	var ew := _earthworks_or_null()
	if ew != null:
		parts.append("ew%d" % ew.sink_rev)
	var tr := _terraces_or_null()
	if tr != null:
		parts.append("tr%d" % tr.sink_rev)
	return ";".join(parts)


## The grid the DetailGround mesh + DetailCollision are actually built from:
## the edit-free detail surface, pushed DOWN beneath active edit tiles so the
## hi-res tile meshes/colliders own those areas (cuts stay visible + walkable).
## Only samples strictly INTERIOR to the tile union get the full headroom sink —
## samples on the union's boundary ring stay at (or follow the cut just below)
## the base surface, so no depression trench leaks outside the tile meshes.
func _detail_mesh_grid_with_sink(grid: PackedFloat32Array, res: int) -> PackedFloat32Array:
	if _composed_tiles == null:
		return grid
	_sync_composed_tiles()
	return TerrainSink.sink_grid(grid, res, _detail_extent_m(), _composed_tiles, TILE_SINK_HEADROOM_M)


## Tile-key membership of a world XZ (the tile whose rect holds the point).
static func _in_tile_keyset(keyset: Dictionary, span: float, p: Vector2) -> bool:
	return keyset.has(Vector2i(floori(p.x / span), floori(p.y / span)))


static func _in_rect_union(rects: Array, p: Vector2) -> bool:
	for rect in rects:
		if (rect as Rect2).has_point(p):
			return true
	return false


## Rebuild the DetailGround mesh + collider when the set of sunk tiles changed —
## called after each committed edit / undo / clear.
func _refresh_detail_sink(force: bool = false) -> void:
	var sig := _sink_signature()
	if not force and sig == _detail_sink_sig:
		return
	_detail_sink_sig = sig
	var terrain := _main.get_node_or_null("Terrain") as Node3D if _main != null else null
	if terrain != null and not _detail_surface_grid.is_empty():
		_rebuild_detail_patch(terrain)
		# upsert_detail_patch made a fresh drape material — tiles must follow it.
		if _height_field != null and is_instance_valid(_height_field):
			_height_field.set_material(_detail_ground_material(terrain))


## After a committed sculpt edit: if the ground under the player/drone was
## RAISED above them (buried), lift them onto the new surface. Lowered ground is
## left to gravity — the actor just falls/steps down naturally.
##
## Scoped to `touched_keys` (the edit-tile keys the commit actually changed):
## an actor standing outside every touched tile cannot have been buried by the
## edit, so it is never moved. The burial test is against the actor's FEET —
## the Player origin sits at the capsule bottom, so a grounded player has
## pos.y ≈ gy and `pos.y < gy + 0.1` was true on EVERY commit, teleporting them
## to gy + 2.0 to fall back down (the "player pops on brush release" bug).
func _reseat_actors_after_edit(touched_keys: Array = []) -> void:
	# Every sculpt commit and undo lands here: the ground under a pond may have
	# moved, so the basin memos go (the fingerprint check is the backstop) —
	# and so does any pre-rendered simulation that integrated the old basin.
	_invalidate_basin_caches()
	var graph := _find_system_graph_view()
	if graph != null and graph.has_method("invalidate_sim_render_all"):
		graph.call("invalidate_sim_render_all")
	if _main == null or touched_keys.is_empty():
		return
	var player := _main.get_node_or_null("Player") as CharacterBody3D
	if player != null:
		var pos := player.global_position
		if _xz_in_touched_tiles(Vector2(pos.x, pos.z), touched_keys):
			var gy := _ground_height_at(pos.x, pos.z)
			if pos.y < gy - 0.05:
				pos.y = gy + 0.1
				player.global_position = pos
				player.velocity = Vector3(player.velocity.x, 0.0, player.velocity.z)
				if "fall_start_height" in player:
					player.fall_start_height = pos.y
					player.highest_point_during_fall = pos.y
				if "void_reference_y" in player:
					player.void_reference_y = pos.y
	var drone := _main.get_node_or_null("FPVDrone") as FPVDrone
	if drone != null:
		var dpos := drone.global_position
		if _xz_in_touched_tiles(Vector2(dpos.x, dpos.z), touched_keys):
			var dgy := _ground_height_at(dpos.x, dpos.z)
			if dpos.y < dgy + 0.25:
				dpos.y = dgy + DRONE_GROUND_CLEARANCE_M
				drone.global_position = dpos


## True when the XZ point lies inside (or within one cell of) any touched
## edit-tile's world rect — the grow covers an actor straddling a tile edge
## whose height came from the neighbouring tile's edited corner samples.
func _xz_in_touched_tiles(p: Vector2, keys: Array) -> bool:
	if _edit_tiles == null:
		return false
	if keys.size() <= 8:
		for k: Variant in keys:
			if k is Vector2i and _edit_tiles.tile_world_rect(k).grow(_edit_tiles.cell_m).has_point(p):
				return true
		return false
	# Many keys (a whole town of street tiles): look up the tiles round the point.
	var set := _touched_set_for(keys)
	var span := _edit_tiles.cell_m * float(TerrainEditTiles.TILE_CELLS)
	var c := _edit_tiles.cell_m
	for dx in [-c, 0.0, c]:
		for dz in [-c, 0.0, c]:
			if set.has(Vector2i(floori((p.x + dx) / span), floori((p.y + dz) / span))):
				return true
	return false


var _touched_set_src: Array = []
var _touched_set: Dictionary = {}


func _touched_set_for(keys: Array) -> Dictionary:
	if not is_same(keys, _touched_set_src):
		_touched_set = {}
		for k: Variant in keys:
			if k is Vector2i:
				_touched_set[k] = true
		_touched_set_src = keys
	return _touched_set


func _sync_actors_to_ground(force: bool = false) -> void:
	if _main == null:
		return
	var player := _main.get_node_or_null("Player") as CharacterBody3D
	if player != null:
		var pos := player.global_position
		var gy := surface_near(pos.x, pos.z, pos.y)
		var target_y := gy + TerrainBuilder.PLAYER_SPAWN_CLEARANCE_M
		var threshold := 0.05 if force else 0.35
		if force or absf(pos.y - target_y) > threshold:
			pos.y = target_y
			player.global_position = pos
			player.velocity = Vector3.ZERO
			if "fall_start_height" in player:
				player.fall_start_height = pos.y
				player.highest_point_during_fall = pos.y
			if "void_reference_y" in player:
				player.void_reference_y = pos.y
	var drone := _main.get_node_or_null("FPVDrone") as FPVDrone
	if drone != null:
		var dpos := drone.global_position
		var dgy := _ground_height_at(dpos.x, dpos.z)
		var dtarget := dgy + DRONE_GROUND_CLEARANCE_M
		if force or absf(dpos.y - dtarget) > (0.05 if force else 0.35):
			dpos.y = dtarget
			drone.global_position = dpos
			drone.drone_spawn_position = dpos


func _spawn_explore_drone(near_player: Vector3) -> void:
	if _main == null or _from_resume:
		return
	var drone := _main.get_node_or_null("FPVDrone") as FPVDrone
	if drone == null:
		drone = FPV_DRONE_SCENE.instantiate() as FPVDrone
		if drone == null:
			return
		drone.name = "FPVDrone"
		_main.add_child(drone)
	_explore_drone = drone
	var pos := Vector3(
		near_player.x + DRONE_SPAWN_OFFSET.x,
		_ground_height_at(near_player.x + DRONE_SPAWN_OFFSET.x, near_player.z + DRONE_SPAWN_OFFSET.z) + DRONE_GROUND_CLEARANCE_M,
		near_player.z + DRONE_SPAWN_OFFSET.z,
	)
	drone.global_position = pos
	drone.drone_spawn_position = pos
	drone.rotation = Vector3.ZERO
	print("TerrainLoader: explore FPV drone at %s (%.1f m above ground)" % [str(pos), DRONE_GROUND_CLEARANCE_M])


## Request the hi-res detail DEM. OpenTopography (30 m / 10 m, key) returns a
## single 512² AAIGrid; without a key we still fetch via Open-Meteo, which the
## ElevationService caps to OPENMETEO_DETAIL_N (64²) — the centre ~3 km grid
## (~47 m spacing) is far finer than the ~1.9 km base grid, at a bounded ~40-
## request cost. Either way the DEM caches, so a site is fetched once and every
## reload is instant.
func _request_detail_dem(es: Object, force: bool = false) -> void:
	es.request_elevation(_lat, _lon, _detail_half_extent,
		ElevationService.DETAIL_GRID_N, "detail", force)


## Mark the detail-DEM stage resolved without fetching (no key / no service).
func _resolve_detail_dem_skipped() -> void:
	_skip_detail_dem()
	if _load_sequence_active:
		return
	_queue_auto_veg_generate(false)
	_check_load_complete()


func _terrain_config() -> Dictionary:
	var flatten_roads := false
	var flatten_landuse := false
	var show_buildings := true
	var show_water := true
	var show_auto_vegetation := true
	var show_vegetation := true
	var generate_camps := true
	var near_field_detail := true
	var ground_detail_reach := 1.0
	var snow_depth_scale_v := 1.0
	var show_pois := true
	var cache_enabled := TerrainCacheSettings.cache_enabled()
	var camp_exclusion_r := 804.672   # 0.5 miles default
	if FileAccess.file_exists(CONFIG_PATH):
		var cfg := ConfigFile.new()
		if cfg.load(CONFIG_PATH) == OK:
			flatten_roads = bool(cfg.get_value("terrain", "flatten_roads", false))
			flatten_landuse = bool(cfg.get_value("terrain", "flatten_landuse", false))
			show_buildings = bool(cfg.get_value("terrain", "show_buildings", true))
			show_water = bool(cfg.get_value("terrain", "show_water", true))
			show_auto_vegetation = bool(cfg.get_value("terrain", "show_auto_vegetation", true))
			show_vegetation = bool(cfg.get_value("terrain", "show_vegetation", true))
			generate_camps = bool(cfg.get_value("terrain", "generate_camps", true))
			near_field_detail = bool(cfg.get_value("terrain", "near_field_detail", true))
			ground_detail_reach = float(cfg.get_value("terrain", "ground_detail_reach", 1.0))
			snow_depth_scale_v = float(cfg.get_value("terrain", "snow_depth_scale", 1.0))
			show_pois = bool(cfg.get_value("terrain", "show_pois", true))
			cache_enabled = bool(cfg.get_value("terrain", "cache_enabled", true))
			camp_exclusion_r = float(cfg.get_value("terrain", "camp_exclusion_r", 804.672))
	return {
		"flatten_roads": flatten_roads,
		"flatten_landuse": flatten_landuse,
		"show_buildings": show_buildings,
		"show_water": show_water,
		"show_auto_vegetation": show_auto_vegetation,
		"show_vegetation": show_vegetation,
		"generate_camps": generate_camps,
		"near_field_detail": near_field_detail,
		"ground_detail_reach": ground_detail_reach,
		"snow_depth_scale": snow_depth_scale_v,
		"show_pois": show_pois,
		"cache_enabled": cache_enabled,
		"camp_exclusion_r": camp_exclusion_r,
	}


## ---------------------------------------------------------------------------
## Points of interest (core/poi/): pins imported from a Google Earth KML so a
## real place on the property — a culvert inlet, the pond outlet, a clearing —
## can be found in the world instead of guessed at. One PoiLayer per site
## (WorldPaths kind "poi"), rendered by a PoiRuntime under Terrain, listed in
## Terrain options with a Go button, drawn on the Site Plan.
## ---------------------------------------------------------------------------

func _attach_pois() -> void:
	if _main == null:
		return
	var path := PoiLayer.save_path_for_map(_lat, _lon)
	if pois == null or _pois_path != path:
		pois = PoiLayer.create_empty()
		pois.load_from(path)
		_pois_path = path
	_show_pois = bool(_terrain_config().get("show_pois", true))
	_sync_pois()
	if pois.count() > 0:
		print("TerrainLoader._attach_pois: %d points of interest" % pois.count())


func _ensure_poi_runtime() -> PoiRuntime:
	if _main == null:
		return null
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return null
	if is_instance_valid(_poi_runtime) and _poi_runtime.get_parent() == terrain:
		return _poi_runtime
	var stale := terrain.get_node_or_null(PoiRuntime.NODE_NAME)
	if stale != null:
		terrain.remove_child(stale)
		stale.queue_free()
	_poi_runtime = PoiRuntime.new()
	_poi_runtime.name = PoiRuntime.NODE_NAME
	terrain.add_child(_poi_runtime)
	return _poi_runtime


func _sync_pois() -> void:
	var rt := _ensure_poi_runtime()
	if rt == null or pois == null:
		return
	rt.set_shown(_show_pois)
	rt.sync(pois, _lat, _lon, Callable(self, "_ground_height_at"))


func _save_pois() -> void:
	if pois == null or _pois_path.is_empty():
		return
	pois.save_to(_pois_path)


## Import a Google Earth KML / KMZ: every placemark becomes a pin (a line or
## polygon a draped ribbon) at its real coordinates. Importing the same file
## again REPLACES its pins. Returns {ok, added, replaced, off_map, error,
## warnings}.
func import_kml_file(path: String) -> Dictionary:
	if pois == null:
		_attach_pois()
	if pois == null:
		return {"ok": false, "error": "No site loaded", "added": 0, "replaced": 0, "off_map": 0, "warnings": []}
	var parsed := KmlPoiParser.parse_file(path)
	if not bool(parsed.get("ok", false)):
		_toast(I18n.f("KML import failed: {error}", {"error": str(parsed.get("error", ""))}), ToastUI.Level.ERROR)
		return {"ok": false, "error": str(parsed.get("error", "")), "added": 0, "replaced": 0, "off_map": 0, "warnings": []}
	var res := pois.import_kml(parsed, path.get_file())
	_save_pois()
	_sync_pois()
	var n := int(res.get("added", 0))
	var off := _poi_count_off_map(path.get_file())
	var msg := I18n.f("Imported {value} point{value_2} of interest from {file}", {"value": "%d" % n, "value_2": "" if n == 1 else "s", "file": path.get_file()})
	if off > 0:
		msg += I18n.f(" — {off} outside this map", {"off": "%d" % off})
	if n == 0:
		msg = I18n.f("No placemarks found in {file}", {"file": path.get_file()})
	_toast(msg, ToastUI.Level.WARN if (off > 0 or n == 0) else ToastUI.Level.OK)
	return {"ok": true, "added": n, "replaced": int(res.get("replaced", 0)), "off_map": off,
		"error": "", "warnings": parsed.get("warnings", [])}


func _poi_count_off_map(source: String) -> int:
	if pois == null:
		return 0
	var n := 0
	for rec in pois.records:
		if str(rec.get("source", "")) != source:
			continue
		var xz := PoiLayer.world_xz(rec, _lat, _lon)
		if absf(xz.x) > _half_extent or absf(xz.y) > _half_extent:
			n += 1
	return n


## Copies of the site's POI records (for the options list / harnesses).
func poi_records() -> Array:
	return pois.records.duplicate(true) if pois != null else []


## Site Plan markers: [{id, name, kind, pos: Vector2 (site xz), color: Color,
## points: PackedVector2Array (lines / polygons)}]. Empty while pins are hidden.
func poi_markers() -> Array:
	var out: Array = []
	if pois == null or not _show_pois:
		return out
	for rec in pois.records:
		var kind := str(rec.get("kind", "point"))
		out.append({
			"id": str(rec.get("id", "")),
			"name": str(rec.get("name", "")),
			"kind": kind,
			"pos": PoiLayer.world_xz(rec, _lat, _lon),
			"color": PoiLayer.color_of(rec),
			"points": PoiLayer.points_world_xz(rec, _lat, _lon) if kind != "point" else PackedVector2Array(),
		})
	return out


## World position of a pin's foot (on the edit-aware ground), or Vector3.INF.
func poi_world_position(id: String) -> Vector3:
	if pois == null:
		return Vector3.INF
	var rec := pois.get_record(id)
	if rec.is_empty():
		return Vector3.INF
	var xz := PoiLayer.world_xz(rec, _lat, _lon)
	return Vector3(xz.x, _ground_height_at(xz.x, xz.y), xz.y)


func remove_poi(id: String) -> bool:
	if pois == null or not pois.remove(id):
		return false
	_save_pois()
	_sync_pois()
	return true


func remove_poi_source(source: String) -> int:
	if pois == null:
		return 0
	var n := pois.remove_source(source)
	if n > 0:
		_save_pois()
		_sync_pois()
	return n


func clear_pois() -> void:
	if pois == null:
		return
	pois.clear()
	_save_pois()
	_sync_pois()


func show_pois() -> bool:
	return _show_pois


func set_show_pois(on: bool) -> void:
	_show_pois = on
	_save_terrain_config_value("show_pois", on)
	if is_instance_valid(_poi_runtime):
		_poi_runtime.set_shown(on)


## Put the player a step south of the pin, on the ground, so the pin stands
## right in front of them. A save resume still restores the saved position.
func teleport_to_poi(id: String) -> bool:
	var at := poi_world_position(id)
	if at == Vector3.INF or _main == null:
		return false
	var player := _main.get_node_or_null("Player")
	if player == null:
		return false
	var pos := Vector3(at.x, 0.0, at.z + 2.5)
	pos.y = _ground_height_at(pos.x, pos.z) + TerrainBuilder.PLAYER_SPAWN_CLEARANCE_M
	player.global_position = pos
	if player is CharacterBody3D:
		(player as CharacterBody3D).velocity = Vector3.ZERO
	if "fall_start_height" in player:
		player.fall_start_height = pos.y
		player.highest_point_during_fall = pos.y
	var rec := pois.get_record(id)
	_toast(I18n.f("At {name}", {"name": str(rec.get("name", "the pin"))}), ToastUI.Level.INFO)
	return true


func _save_terrain_config_value(key: String, value: Variant) -> void:
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(CONFIG_PATH):
		cfg.load(CONFIG_PATH)
	cfg.set_value("terrain", key, value)
	cfg.save(CONFIG_PATH)


func get_terrain_options() -> Dictionary:
	var opts := _terrain_config()
	opts["half_extent_m"] = _half_extent
	opts["detail_half_extent_m"] = _detail_half_extent
	opts["osm_half_extent_m"] = _osm_half_extent
	opts["osm_offset_east_m"] = _osm_offset_east_m
	opts["osm_offset_north_m"] = _osm_offset_north_m
	# Terrain UI "geometry" toggle — not the map-select cache load flag.
	opts["cached_geometry_visible"] = _cached_geometry_visible
	opts["load_from_cache"] = not _force_refetch
	return opts


## Ground truth for the terrain-options "which DEM is actually loaded" hint.
## Reads the ACTUAL cached file for the current site/extent (filename-only, no
## multi-hundred-MB JSON decode — see ElevationService.cached_dem_source), not
## a prediction from the extent alone: eligible-by-size and actually-loaded are
## different questions once OpenTopography's own access tier is in play (a
## non-academic key gets HTTP 401 on USGS1m regardless of coverage — see
## ElevationService.USGS1M_MAX_SIDE_M).
func get_detail_dem_status() -> Dictionary:
	var source := ElevationService.cached_dem_source(_lat, _lon, "detail", _detail_half_extent)
	var miss_reason := ElevationService.usgs1m_miss_reason(_lat, _lon)
	var label := "not loaded yet"
	var is_best := false
	match source:
		"":
			label = "not loaded yet"
		"opentopo_usgs1":
			label = "1 m USGS lidar"
			is_best = true
		"opentopo_usgs10":
			label = "10 m USGS"
		"openmeteo":
			label = "Open-Meteo (~90 m)"
		"terrarium":
			label = "Terrain tiles (no key)"
		_:
			if source.begins_with("opentopo_"):
				label = I18n.f("OpenTopography {trim_prefix}", {"trim_prefix": source.trim_prefix("opentopo_")})
			else:
				label = source
	return {
		"source": source,
		"label": label,
		"is_best": is_best,
		"miss_reason": miss_reason,
	}


## Rebuild this map at new sizes. All three are HALF-extents (centre to edge);
## the Terrain options panel converts from the side lengths it shows. A value
## <= 0 keeps the current size.
func apply_terrain_extents(world_half_m: float, detail_half_m: float, osm_half_m: float) -> void:
	var s := TerrainExtents.sanitize(
		world_half_m if world_half_m > 0.0 else _half_extent,
		detail_half_m if detail_half_m > 0.0 else _detail_half_extent,
		osm_half_m if osm_half_m > 0.0 else _osm_half_extent)
	_half_extent = float(s["world_half_m"])
	_detail_half_extent = float(s["detail_half_m"])
	_osm_half_extent = float(s["osm_half_m"])
	_save_terrain_config_value("world_half_extent_m", _half_extent)
	_save_terrain_config_value("detail_half_extent_m", _detail_half_extent)
	_save_terrain_config_value("osm_half_extent_m", _osm_half_extent)
	TerrainCacheSettings.save_meta_extents(
		_lat, _lon, _half_extent, _detail_half_extent, _osm_half_extent,
		_osm_offset_east_m, _osm_offset_north_m)
	_persist_active_map_definition_extents()
	if not _built:
		return
	if _load_sequence_active:
		_notify_options_status("Still loading — wait for the map to finish", "warn")
		return
	# The terrain mesh's size (_built_extent, set once in _build_terrain()) and
	# MESH_RES are never touched by the in-place refresh paths (reset_site_to_fresh /
	# refresh_all_cached_layers just re-fetch DEM/imagery/OSM data and resample it
	# onto the EXISTING mesh footprint) — so a bigger world/detail/OSM extent never
	# actually became visible, and _attach_camps()/_setup_placed_props() (which only
	# run inside _build_terrain()'s one-shot path) kept using stale height data until
	# the whole map was reloaded from scratch. Route extent changes through a genuine
	# scene reload (same mechanism as picking the map from the map chooser) so
	# _build_terrain() runs fresh and everything derived from it — mesh size, camp
	# placement, placed props — rebuilds consistently the first time.
	var n_edits := TerrainCacheSettings.invalidate_user_vegetation_edits(_lat, _lon)
	_notify_options_status(
		I18n.f("Extents changed — reloading map to rebuild the terrain (cleared {n_edits}) …", {"n_edits": UiText.count(n_edits, "user veg file")}),
		"busy")
	# Inside a world, reload THROUGH the world: record the new sizes on its
	# map block, save the snapshot (which now carries them, with the player,
	# clock and battery), and play it again. The old direct scene change left
	# the snapshot holding the OLD sizes — WorldSession.launch prefers the
	# snapshot's — so the next time the world was played from the list it
	# came back at the size it had before; it also skipped the WorldPaths
	# seal and reset the clock and battery.
	if WorldPaths.has_active_world() and _relaunch_world_at_current_extents():
		return
	var ctx := get_node_or_null("/root/MapContext")
	if ctx == null or get_tree() == null:
		push_warning("TerrainLoader: MapContext unavailable — falling back to in-place refresh (terrain size will not update until the map is fully reloaded)")
		reset_site_to_fresh()
		return
	ctx.set_pending(_lat, _lon, _map_label, _half_extent, false, _detail_half_extent, _osm_half_extent)
	WorldSession.switch_scene(MapDefinition.GENERATED_SCENE, {}, "")


func _relaunch_world_at_current_extents() -> bool:
	var rec := WorldSession.active_record()
	if rec.is_empty():
		return false
	var map: Dictionary = rec.get("map", {}) if rec.get("map", {}) is Dictionary else {}
	map["half_extent_m"] = _half_extent
	map["detail_half_extent_m"] = _detail_half_extent
	map["osm_half_extent_m"] = _osm_half_extent
	rec["map"] = map
	WorldStore.save_record(rec)
	if not WorldSession.save_now(_main, false, false):
		push_warning("TerrainLoader: world save before the resize failed")
	# launch() takes the snapshot's sizes over the map block's: make sure the
	# snapshot on disk says the new ones even if the save above did not run.
	var id := str(rec.get("id", ""))
	var snap := WorldStore.read_snapshot(id)
	if not snap.is_empty():
		snap["half_extent_m"] = _half_extent
		snap["detail_half_extent_m"] = _detail_half_extent
		snap["osm_half_extent_m"] = _osm_half_extent
		WorldStore.write_snapshot(id, snap)
	var err := WorldSession.launch(WorldSession.active_record())
	if err != OK:
		push_warning("TerrainLoader: world relaunch failed (%s) — reloading the map directly" % error_string(err))
		return false
	return true


func _persist_active_map_definition_extents() -> void:
	var path := "user://maps/loc_%s_%s.tres" % [
		CoordToken.token(_lat),
		CoordToken.token(_lon),
	]
	if not FileAccess.file_exists(path):
		return
	var md := load(path) as MapDefinition
	if md == null:
		return
	md.half_extent_m = _half_extent
	md.detail_half_extent_m = _detail_half_extent
	md.osm_half_extent_m = _osm_half_extent
	md.osm_offset_east_m = _osm_offset_east_m
	md.osm_offset_north_m = _osm_offset_north_m
	ResourceSaver.save(md, path)


func set_flatten_roads(on: bool) -> void:
	_save_terrain_config_value("flatten_roads", on)
	if _built:
		_notify_options_status("Rebuilding terrain …", "busy")
		_rebuild_heightfield()
		_notify_options_status("Terrain updated", "ok")


func set_flatten_landuse(on: bool) -> void:
	_save_terrain_config_value("flatten_landuse", on)
	if _built:
		_notify_options_status("Rebuilding terrain …", "busy")
		_rebuild_heightfield()
		_notify_options_status("Terrain updated", "ok")


func set_show_buildings(on: bool) -> void:
	_save_terrain_config_value("show_buildings", on)
	if not _built:
		return
	if on:
		_attach_buildings()
	else:
		var terrain := _main.get_node_or_null("Terrain") if _main != null else null
		if terrain != null:
			_clear_building_nodes(terrain)


func set_show_water(on: bool) -> void:
	_save_terrain_config_value("show_water", on)
	_water_shown = -1
	if not _built:
		return
	_attach_water()


## Near-field ground detail: the tiling dirt albedo/normal (or its procedural
## fallback) that terrain_detail.gdshader blends over the aerial photo within
## ~30 m of the camera. Reads well on bare ground, fights grass/forest.
##
## Applied in TWO places on purpose: the static on TerrainBuilder so any material
## built LATER (terrain rebuild, refresh, new hi-res tile) is stamped with the
## choice, and a live push onto the materials already on screen so the toggle is
## instant. Neither alone is sufficient — the shader's own default is true, so a
## rebuild without the static would silently switch it back on.
func set_near_field_detail(on: bool) -> void:
	_save_terrain_config_value("near_field_detail", on)
	TerrainBuilder.near_detail_enabled = on
	_push_near_field_detail(on)


func _push_near_field_detail(on: bool) -> void:
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	_push_near_field_detail_recursive(terrain, on)


## Walks the whole Terrain subtree rather than the named Ground/DetailGround pair
## the snow push uses: the HeightField sculpt tiles, and any future draped mesh,
## carry this same shader, and a tile left on the old setting is a visible seam.
## (Tiles share DetailGround's material INSTANCE, so most writes here are
## redundant — harmless for a one-shot toggle, and it cannot miss anything.)
func _push_near_field_detail_recursive(node: Node, on: bool) -> void:
	var mi := node as MeshInstance3D
	if mi != null:
		var sm := mi.material_override as ShaderMaterial
		if TerrainBuilder.is_terrain_detail_shader(sm):
			sm.set_shader_parameter("near_detail_enabled", on)
	for child in node.get_children():
		_push_near_field_detail_recursive(child, on)


## Settings → Lighting → "SDFGI on terrain": swaps existing Ground / DetailGround /
## sculpt-tile ShaderMaterials between `terrain_detail.gdshader` and
## `terrain_detail_no_sdfgi.gdshader` while preserving every bound drape texture
## and uniform (both shaders share `terrain_detail_body.gdshaderinc`).
func set_sdfgi_on_terrain(on: bool) -> void:
	TerrainBuilder.sdfgi_on_terrain = on
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	_push_sdfgi_on_terrain_recursive(terrain, TerrainBuilder.active_detail_shader())


func _push_sdfgi_on_terrain_recursive(node: Node, want_shader: Shader) -> void:
	var mi := node as MeshInstance3D
	if mi != null:
		var sm := mi.material_override as ShaderMaterial
		if TerrainBuilder.is_terrain_detail_shader(sm) and sm.shader != want_shader:
			sm.shader = want_shader
	for child in node.get_children():
		_push_sdfgi_on_terrain_recursive(child, want_shader)


## Show/hide DEM + OSM world geometry (Ground, buildings, water, camps, veg).
## Does not affect placed props/lights or whether the next load uses disk cache.
func set_cached_geometry_visible(on: bool) -> void:
	_cached_geometry_visible = on
	_apply_cached_geometry_visibility()


func _apply_cached_geometry_visibility() -> void:
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	var on := _cached_geometry_visible
	for child_name in ["Ground", "DetailGround", "Buildings", "BuildingsCustom",
			"Water", "Camps", CampAreaRuntime.NODE_NAME, "AutoVegetation", "Vegetation",
			"SolarArrays"]:
		var n := terrain.get_node_or_null(child_name) as Node3D
		if n != null:
			n.visible = on
	# Named roots may differ slightly — also toggle known loader handles.
	if _buildings_root != null and is_instance_valid(_buildings_root):
		_buildings_root.visible = on
	if _custom_buildings_root != null and is_instance_valid(_custom_buildings_root):
		_custom_buildings_root.visible = on
	if _water_root != null and is_instance_valid(_water_root):
		_water_root.visible = on
	if _camps_root != null and is_instance_valid(_camps_root):
		_camps_root.visible = on


## Delete cached files for this map and re-fetch elevation (base + detail).
func refresh_dem() -> void:
	if not _built:
		return
	if _load_sequence_active:
		_notify_options_status("Still loading — wait for the map to finish", "warn")
		return
	var es := get_node_or_null("/root/ElevationService")
	if es != null and es.has_method("is_openmeteo_daily_exhausted") \
			and es.is_openmeteo_daily_exhausted() and not es.has_opentopo_key():
		_notify_options_status(
			"Open-Meteo daily limit — cannot refresh without OpenTopography key or cached DEM",
			"warn")
		return
	_begin_refresh("dem")
	_begin_dem_refetch(true)
	print("TerrainLoader: refreshing DEM (force re-fetch, keeping cache backup) …")


## Delete cached imagery and re-fetch base + centre drape.
func refresh_imagery() -> void:
	if not _built:
		return
	_begin_refresh("imagery")
	_begin_imagery_refetch(true)
	print("TerrainLoader: refreshing imagery (force re-fetch, keeping cache backup) …")


## Delete cached OSM vectors (buildings, roads, water) and re-fetch.
func refresh_osm_vectors() -> void:
	if not _built:
		return
	_begin_refresh("osm_map")
	var n := TerrainCacheSettings.invalidate_osm_vectors(_lat, _lon)
	_begin_osm_vectors_refetch()
	city().on_map_loaded(true)
	print("TerrainLoader: refreshing OSM map data (%d cache file(s) cleared) …" % n)


## Delete cached OSM vegetation and re-fetch (regenerates auto-veg when ready).
func refresh_osm_vegetation() -> void:
	if not _built:
		return
	_begin_refresh("osm_veg")
	var n := TerrainCacheSettings.invalidate_osm_vegetation(_lat, _lon)
	_begin_osm_vegetation_refetch()
	print("TerrainLoader: refreshing OSM vegetation (%d cache file(s) cleared) …" % n)


func refresh_all_cached_layers() -> void:
	if not _built:
		return
	if _load_sequence_active:
		_notify_options_status("Still loading — wait for the map to finish", "warn")
		return
	var es := get_node_or_null("/root/ElevationService")
	if es != null and es.has_method("is_openmeteo_daily_exhausted") \
			and es.is_openmeteo_daily_exhausted() and not es.has_opentopo_key():
		_notify_options_status(
			"Open-Meteo daily limit — cannot reload fresh without OpenTopography key",
			"warn")
		return
	# The snow hold maps are made from the DEM: made again from the fresh one.
	# Stopped first, or a job still running writes the old one back.
	snow().invalidate()
	SnowHoldService.delete_for_site(_lat, _lon)
	_begin_refresh("dem")
	_begin_refresh("imagery")
	_begin_refresh("osm_map")
	_begin_refresh("osm_veg")
	var n := TerrainCacheSettings.invalidate_osm_vectors(_lat, _lon)
	n += TerrainCacheSettings.invalidate_osm_vegetation(_lat, _lon)
	# Invalidate the AI hero cache too so it regenerates from the fresh imagery
	# (only if enabled — otherwise no cost). The post-hyper hook re-requests it.
	if _ai_hero_enabled():
		var ai := get_node_or_null("/root/AiImageryService")
		if ai != null:
			ai.clear_cache(_ai_cache_key())
	_begin_dem_refetch(true)
	_begin_imagery_refetch(true)
	_begin_osm_vectors_refetch()
	_begin_osm_vegetation_refetch()
	city().on_map_loaded(true)
	print("TerrainLoader: refreshing all terrain layers (%d OSM cache file(s) cleared) …" % n)


## Wipe painted vegetation sidecars + in-memory edits, then re-fetch all terrain layers live.
func reset_site_to_fresh() -> void:
	if not _built:
		return
	# Inside a WORLD this is "Re-download map data": the MAP layers (DEM,
	# imagery, OSM) refetch and the world's own painted vegetation, props and
	# sculpting are kept. A clean slate is a NEW world (World panel / picker).
	if WorldPaths.has_active_world():
		_notify_options_status("Re-downloading this map's terrain, imagery and OSM — your world is kept …", "busy")
		refresh_all_cached_layers()
		return
	var n_edits := TerrainCacheSettings.invalidate_user_vegetation_edits(_lat, _lon)
	_vegetation_layer = VegetationLayer.create_empty()
	_auto_veg_edits = AutoVegetationEdits.create_empty()
	_veg_style = VegetationStyleConfig.load_merged(_lat, _lon)
	_rebuild_vegetation()
	_clear_auto_vegetation()
	_auto_veg_generated = false
	_auto_veg_data = {}
	_notify_options_status(I18n.f("Resetting site — cleared {n_edits} …", {"n_edits": UiText.count(n_edits, "user veg file")}), "busy")
	refresh_all_cached_layers()


func needs_opentopo_hint() -> bool:
	var es := get_node_or_null("/root/ElevationService")
	return es != null and not es.has_opentopo_key()


func _notify_options_status(msg: String, kind: String = "info") -> void:
	options_status_changed.emit(msg, kind)


## Surfaces a curated fallback/failure notice to the global HUD toast stack
## (the settings-panel status line via _notify_options_status is a separate,
## quieter channel meant for busy/progress states — this is for the handful
## of moments a player should actually notice: quota exhaustion, flat-terrain
## fallback, neutral-drape fallback, and OSM data unavailable).
func _toast(text: String, level: ToastUI.Level) -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var toast := ui_layer.get_node_or_null("ToastUI")
	if toast == null or not toast.has_method("show_toast"):
		return
	toast.show_toast(text, level)


func _begin_refresh(layer: String) -> void:
	_refresh_pending[layer] = true
	_emit_refresh_status()


func _finish_refresh(layer: String) -> void:
	if not _refresh_pending.has(layer):
		return
	_refresh_pending.erase(layer)
	if _refresh_pending.is_empty():
		_notify_options_status("Refresh complete", "ok")
	else:
		_emit_refresh_status()


func _abort_refresh(layer: String, reason: String) -> void:
	if _refresh_pending.has(layer):
		_refresh_pending.erase(layer)
	var label: String = str({
		"dem": "Elevation",
		"imagery": "Imagery",
		"osm_map": "Map data",
		"osm_veg": "Vegetation",
	}.get(layer, layer))
	_notify_options_status(I18n.f("{label} refresh failed: {reason}", {"label": label, "reason": _short_fetch_error(reason)}), "warn")
	if not _refresh_pending.is_empty():
		_emit_refresh_status()


func _short_fetch_error(reason: String) -> String:
	var r := reason.strip_edges()
	if r.length() > 120:
		r = r.substr(0, 117) + "…"
	return r


## How long the base elevation phase waits. A big world goes up as several
## OpenTopography tiles with retries and a fallback ladder (ElevationService),
## so it gets up to 10 minutes; a DEM that still lands later is applied then
## (_late_base_dem) rather than thrown away.
func _elev_phase_timeout_s() -> float:
	return clampf(_half_extent / 25000.0 * 150.0, 150.0, 600.0)


func _imagery_phase_timeout_s() -> float:
	return clampf(_half_extent / 25000.0 * 180.0, 180.0, 480.0)


func _emit_refresh_status() -> void:
	if _refresh_pending.is_empty():
		return
	var labels := {
		"dem": "elevation",
		"imagery": "imagery",
		"osm_map": "map data",
		"osm_veg": "vegetation",
	}
	var parts: PackedStringArray = PackedStringArray()
	for key in _refresh_pending:
		parts.append(labels.get(key, key))
	_notify_options_status("Refreshing %s …" % ", ".join(parts), "busy")


func _begin_dem_refetch(force: bool = false) -> void:
	_detail_elev_grid = PackedFloat32Array()
	_detail_elev_cols = 0
	_detail_elev_rows = 0
	_detail_elev_done = false
	_detail_elev_resolved = false
	_detail_surface_grid = PackedFloat32Array()
	var es := get_node_or_null("/root/ElevationService")
	if es == null:
		push_warning("TerrainLoader: ElevationService unavailable")
		return
	es.request_elevation(_lat, _lon, _half_extent,
		ElevationService.base_grid_n_for_extent(_half_extent), "base", force)
	# Detail DEM is requested after base completes (_on_elevation_ready refresh path).


func _begin_imagery_refetch(force: bool = false) -> void:
	_detail_img_retry_zoom = -1
	var img := get_node_or_null("/root/ImageryService")
	if img == null:
		push_warning("TerrainLoader: ImageryService unavailable")
		return
	img.request_imagery(_lat, _lon, _half_extent, _base_imagery_target_px(), "base", 17, force)
	# Detail imagery is applied after base in _on_imagery_ready refresh path.


## Re-fetch ONLY the detail drape (which then chains to hyper via _on_imagery_ready,
## the same tail as the base-ready refresh path). Used by set_terrain_quality so a
## tier change doesn't re-download the tier-independent base drape.
func _begin_detail_imagery_refetch() -> void:
	_detail_img_retry_zoom = -1
	if get_node_or_null("/root/ImageryService") == null:
		push_warning("TerrainLoader: ImageryService unavailable")
		return
	_request_detail_imagery(-1, true)


func _begin_osm_vectors_refetch() -> void:
	var bs := get_node_or_null("/root/BuildingService")
	if bs == null:
		push_warning("TerrainLoader: BuildingService unavailable")
		return
	var cfg := _terrain_config()
	bs.request_osm_vectors(_lat, _lon, _osm_half_extent, cfg.flatten_landuse)


func _begin_osm_vegetation_refetch() -> void:
	_auto_veg_data = {}
	_auto_veg_generated = false
	var vs := get_node_or_null("/root/VegetationService")
	if vs == null:
		push_warning("TerrainLoader: VegetationService unavailable")
		return
	if not _terrain_config().show_auto_vegetation:
		_clear_auto_vegetation()
		return
	vs.request_vegetation(_lat, _lon, _osm_half_extent)


## Natural DEM + user sculpt edits — no road/site flatten.
func _compose_base_footing_grid(apply_user_edits: bool = true, seabed: bool = true) -> PackedFloat32Array:
	var grid := _base_with_seabed(_base_dem_grid) if seabed else _base_dem_grid.duplicate()
	if apply_user_edits and _terrain_edits != null:
		grid = _terrain_edits.apply_to(grid)
	return grid


## Walkable hi-res centre surface (detail DEM + edge feather + optional flatten + edits).
func _compose_detail_surface(apply_user_edits: bool = true) -> PackedFloat32Array:
	if not _detail_elev_done or _detail_elev_grid.is_empty():
		return PackedFloat32Array()
	var res := _detail_elev_cols
	var extent := _detail_extent_m()
	if _terrain_edits != null:
		_terrain_edits.ensure_detail(res, extent)
	var grid := TerrainBuilder.apply_detail_vertical_offset(
		_detail_with_seabed(_detail_elev_grid), _detail_vertical_offset)
	var coarse := _compose_base_footing_grid(false)
	grid = TerrainBuilder.feather_detail_to_coarse(
		grid, res, extent, coarse, MESH_RES, _built_extent, _built_center_elev, _seam_feather_m)
	var cfg := _terrain_config()
	# D7: the streets grade their own ground; the old corridor flattening would fight them.
	if cfg.flatten_roads and not _osm_vectors.is_empty() and not city_streets_drawn():
		grid = TerrainRoadFlatten.apply_road_corridors(
			grid, res, extent, CityRules.without_ramps(_osm_vectors.get("roads", [])))
	if cfg.flatten_landuse and not _osm_vectors.is_empty():
		grid = TerrainRoadFlatten.apply_polygon_flattens(
			grid, res, extent, _osm_vectors.get("landuse", []))
	if apply_user_edits and _terrain_edits != null:
		grid = _apply_edits_to_detail(grid, res, extent)
		grid = _terrain_edits.apply_detail_to(grid, res, extent)
	return grid


func _compose_terrain_grids(apply_user_edits: bool = true) -> Dictionary:
	_footing_rev += 1
	var coarse_foot := _compose_base_footing_grid(apply_user_edits)
	_detail_vertical_offset = 0.0
	_seam_feather_m = TerrainBuilder.DEFAULT_FEATHER_M
	if _detail_elev_done and not _detail_elev_grid.is_empty():
		# Measured against the coarse grid WITHOUT its seabed: both DEMs' seas
		# sit at 0 there, so the seabed (deeper on one grid than the other near
		# the patch edge) never moves the alignment of the land.
		var coarse_raw := _compose_base_footing_grid(apply_user_edits, false)
		_detail_vertical_offset = TerrainBuilder.compute_detail_vertical_offset(
			_detail_elev_grid, _detail_elev_cols, _detail_extent_m(),
			coarse_raw, MESH_RES, _built_extent, _built_center_elev)
		if absf(_detail_vertical_offset) > 20.0:
			push_warning("TerrainLoader: detail vertical offset %.1f m — verify DEM cache/sources" \
				% _detail_vertical_offset)
		var aligned := TerrainBuilder.apply_detail_vertical_offset(
			_detail_elev_grid, _detail_vertical_offset)
		_seam_feather_m = TerrainBuilder.compute_adaptive_feather_m(
			aligned, _detail_elev_cols, _detail_extent_m(),
			coarse_raw, MESH_RES, _built_extent, _built_center_elev)
	var detail_surf := _compose_detail_surface(apply_user_edits)
	var built_visual := coarse_foot
	var built_collision := coarse_foot
	if not detail_surf.is_empty():
		built_visual = TerrainBuilder.patch_centre_heights(
			coarse_foot, MESH_RES, detail_surf, _detail_elev_cols,
			_built_extent, _detail_extent_m(), _seam_feather_m)
		built_visual = TerrainBuilder.feather_coarse_exterior_ring(
			built_visual, MESH_RES, _built_extent, _built_center_elev,
			detail_surf, _detail_elev_cols, _detail_extent_m())
		built_collision = built_visual.duplicate()
		var sink_depth := TerrainBuilder.compute_sink_depth_m(detail_surf)
		# Sink below the LOWEST ground in the patch, not below the map's mean
		# elevation: on a wide map the site can sit far under the mean (Walton:
		# ~100 m on a 120 km world), and a floor at "mean - 80" then hangs
		# metres ABOVE the real terrain as an invisible walkable sheet.
		TerrainBuilder.sink_coarse_centre_for_detail(
			built_collision, MESH_RES, _built_extent, _detail_extent_m(),
			TerrainBuilder.sink_reference_elev(detail_surf, _built_center_elev),
			sink_depth, _seam_feather_m * 0.75)
		var seam := TerrainSeamDiag.measure_boundary_delta(
			detail_surf, _detail_elev_cols, _detail_extent_m(),
			built_visual, MESH_RES, _built_extent, _built_center_elev)
		print("TerrainLoader: seam max_delta=%.2f m rms=%.2f m (feather=%.0f m, v_offset=%.2f m)" % [
			float(seam.get("max_delta_m", 0.0)), float(seam.get("rms_delta_m", 0.0)),
			_seam_feather_m, _detail_vertical_offset])
	return {
		"footing": built_visual,
		"built": built_visual,
		"collision_coarse": built_collision,
		"detail_surface": detail_surf,
	}


func _apply_edits_to_detail(detail: PackedFloat32Array, res: int, extent_m: float) -> PackedFloat32Array:
	var out := detail.duplicate()
	if _terrain_edits == null or _terrain_edits.delta.is_empty():
		return out
	var half := extent_m * 0.5
	for r in res:
		var z := float(r) / float(maxi(res - 1, 1)) * extent_m - half
		for c in res:
			var x := float(c) / float(maxi(res - 1, 1)) * extent_m - half
			var u := clampf((x + _built_extent * 0.5) / _built_extent, 0.0, 1.0)
			var v := clampf((z + _built_extent * 0.5) / _built_extent, 0.0, 1.0)
			var du := u * float(MESH_RES - 1)
			var dv := v * float(MESH_RES - 1)
			var c0 := int(floor(du))
			var r0 := int(floor(dv))
			var c1 := mini(c0 + 1, MESH_RES - 1)
			var r1 := mini(r0 + 1, MESH_RES - 1)
			var tx := du - float(c0)
			var ty := dv - float(r0)
			var d00 := _terrain_edits.delta[r0 * MESH_RES + c0]
			var d10 := _terrain_edits.delta[r0 * MESH_RES + c1]
			var d01 := _terrain_edits.delta[r1 * MESH_RES + c0]
			var d11 := _terrain_edits.delta[r1 * MESH_RES + c1]
			var delta := lerpf(lerpf(d00, d10, tx), lerpf(d01, d11, tx), ty)
			out[r * res + c] += delta
	return out


func _rebuild_heightfield(skip_overlays: bool = false, reseat_actors: bool = true) -> void:
	if not _built or _base_dem_grid.is_empty():
		return
	var had_detail := _detail_collision_active
	var terrain := _begin_heightfield_rebuild()
	if terrain != null:
		_rebuild_coarse_surface(terrain)
		_rebuild_detail_patch(terrain)
	if not skip_overlays:
		_attach_buildings()
		_attach_water()
	_finish_heightfield_rebuild(had_detail, reseat_actors)
	_watershed_analysis = null  # lazy recompute via get_watershed_analysis()


## Same rebuild as _rebuild_heightfield, but spreads the heavy node construction
## across separate idle frames. Used on the FIRST detail-DEM arrival (uncached
## load): doing the 512² detail mesh (262 k verts) + its HeightMapShape3D collider
## + every building mesh/collider + the detail-drape texture upload all on a single
## frame slams the GPU/physics server hard enough to trip a Windows GPU TDR — the
## process then exits with no error. State other code reads synchronously
## (_built_grid, _detail_surface_grid, _footing_grid, _spawn_ground_y) is still set
## up front in _begin_heightfield_rebuild(); only the GPU/physics uploads stagger.
func _rebuild_heightfield_staggered(skip_overlays: bool = false) -> void:
	if not _built or _base_dem_grid.is_empty():
		return
	var had_detail := _detail_collision_active
	var terrain := _begin_heightfield_rebuild()
	if terrain == null:
		return
	var tree := get_tree()
	_log_load_mem("rebuild: begin")
	_rebuild_coarse_surface(terrain)
	_log_load_mem("rebuild: coarse")
	if tree != null:
		await tree.process_frame
	if not is_instance_valid(terrain):
		return
	_rebuild_detail_patch(terrain)
	_log_load_mem("rebuild: detail patch")
	if tree != null:
		await tree.process_frame
	if not is_instance_valid(terrain):
		return
	if not skip_overlays:
		_attach_buildings(false)
		_log_load_mem("rebuild: buildings")
		if tree != null:
			await tree.process_frame
		if not is_instance_valid(terrain):
			return
		_attach_water()
		if tree != null:
			await tree.process_frame
		if not is_instance_valid(terrain):
			return
	_finish_heightfield_rebuild(had_detail)
	_watershed_analysis = null


## Recompose the terrain grids and refresh the synchronous footing state every
## consumer reads. Returns the Terrain node (or null when not ready).
func _begin_heightfield_rebuild() -> Node3D:
	if not _built or _base_dem_grid.is_empty():
		return null
	var grids := _compose_terrain_grids()
	_footing_grid = grids["footing"]
	_built_grid = grids["built"]
	_built_collision_grid = grids.get("collision_coarse", _built_grid)
	_detail_surface_grid = grids["detail_surface"]
	_drawn_ground_rev += 1
	if _detail_surface_grid.is_empty():
		_detail_drawn_grid = PackedFloat32Array()
		_detail_drawn_res = 0
	_spawn_ground_y = TerrainBuilder.height_at_world_xz(
		_built_grid, MESH_RES, _built_extent, _built_center_elev, 0.0, 0.0)
	if not _detail_surface_grid.is_empty():
		_spawn_ground_y = TerrainBuilder.height_at_world_xz_rect(
			_detail_surface_grid, _detail_elev_cols, _detail_elev_rows,
			_detail_extent_m(), _built_center_elev, 0.0, 0.0)
	return _main.get_node_or_null("Terrain") if _main != null else null


## Coarse Ground mesh + collider (and drop any detail patch when detail is gone).
func _rebuild_coarse_surface(terrain: Node3D) -> void:
	if not _detail_surface_grid.is_empty():
		TerrainBuilder.rebuild_terrain_surfaces(
			terrain, _built_grid, MESH_RES, _built_extent, _built_center_elev,
			_drape, _detail_drape, _detail_extent_m(), false, _seam_feather_m,
			_built_collision_grid)
	else:
		TerrainBuilder.remove_detail_patch(terrain)
		TerrainBuilder.rebuild_terrain_surfaces(
			terrain, _built_grid, MESH_RES, _built_extent, _built_center_elev,
			_drape, _detail_drape, _detail_extent_m(), false, _seam_feather_m,
			_built_collision_grid)
	_stamp_drape_mercator_bboxes(terrain)


## Hi-res centre patch: visual mesh + HeightMapShape3D collider (the big spike).
## The detail DEM is already resampled to DETAIL_MESH_RES on arrival, so the mesh,
## collider, and footing all share the one _detail_surface_grid (no float/sink).
func _rebuild_detail_patch(terrain: Node3D) -> void:
	if _detail_surface_grid.is_empty():
		return
	var mesh_grid := _detail_surface_grid
	var mesh_res := _detail_elev_cols
	if _detail_elev_cols > DETAIL_MESH_RES or _detail_elev_rows > DETAIL_MESH_RES:
		mesh_grid = TerrainBuilder.resample(
			_detail_surface_grid, _detail_elev_cols, _detail_elev_rows, DETAIL_MESH_RES)
		mesh_res = DETAIL_MESH_RES
	# Sink the coarse detail surface under active edit tiles (hi-res tile meshes
	# own those areas); keeps cut bowls visible and their colliders authoritative.
	# Normals still come from the UNSUNK grid, or every vertex on a tile's edge
	# leans toward the hidden 60 m drop and shades the ground beside the tiles.
	var shade_grid := mesh_grid
	mesh_grid = _detail_mesh_grid_with_sink(mesh_grid, mesh_res)
	_detail_sink_sig = _sink_signature()
	# The snow skin stands on the ground AS DRAWN (SnowGround.drawn_height).
	_detail_drawn_grid = mesh_grid
	_detail_drawn_res = mesh_res
	_drawn_ground_rev += 1
	TerrainBuilder.upsert_detail_patch(
		terrain, mesh_grid, mesh_res, _detail_extent_m(),
		_built_center_elev, _drape, _detail_drape, _built_extent, _seam_feather_m,
		shade_grid)
	_sync_height_field_shadows(terrain)
	_stamp_drape_mercator_bboxes(terrain)
	print("TerrainLoader: hi-res centre mesh %d×%d (%.0f m, ~%.1f m/vertex)" % [
		mesh_res, mesh_res, _detail_extent_m(),
		(_detail_extent_m()) / float(maxi(mesh_res - 1, 1))])


## Re-ground dynamic content and re-seat actors after a heightfield change.
func _finish_heightfield_rebuild(had_detail: bool, reseat_actors: bool = true) -> void:
	_reground_vegetation()
	_reground_placed_props()
	if _auto_veg_generated:
		_reground_auto_vegetation()
	_reground_camp_areas()
	var terrain_node := _main.get_node_or_null("Terrain") if _main != null else null
	if terrain_node != null:
		_ensure_height_field(terrain_node)
	_detail_collision_active = not _detail_surface_grid.is_empty()
	if reseat_actors and _detail_collision_active and (not had_detail or _actors_off_ground()):
		_sync_actors_to_ground(not had_detail)
		# Detail collider just changed; reseat on the true surface once physics
		# has registered it (avoids landing on the lower coarse collider).
		if not had_detail and not _from_resume:
			_deferred_raycast_reseat()
	var soi := get_node_or_null("/root/SoiService")
	if soi != null and soi.has_method("refresh_footing"):
		soi.refresh_footing()


## Reseat the player on the true collision surface after the next couple of
## physics frames (so freshly-added terrain colliders are live).
func _deferred_raycast_reseat() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	_raycast_reseat_player()


## Seat props (and refresh building footing) on the final composed heightfield
## before the player takes control. Camps are left alone — `_attach_camps` would
## wipe manually scattered BRC camps when generate_camps is off.
func _seat_world_content_for_play() -> void:
	if not _built:
		return
	_reground_placed_props()
	# Re-extrude OSM only when buildings haven't been built yet or when footing /
	# drapes / prop-replaced building indices changed since _apply_osm_overlays().
	if not _buildings_data.is_empty():
		var need_buildings := _buildings_root == null or not is_instance_valid(_buildings_root) \
			or _buildings_built_sig != _buildings_attach_signature(false)
		if need_buildings:
			_attach_buildings(false)


func _actors_off_ground() -> bool:
	if _main == null:
		return false
	var player := _main.get_node_or_null("Player") as CharacterBody3D
	if player != null:
		var gy := _ground_height_at(player.global_position.x, player.global_position.z)
		var target := gy + TerrainBuilder.PLAYER_SPAWN_CLEARANCE_M
		if absf(player.global_position.y - target) > 0.35:
			return true
	var drone := _main.get_node_or_null("FPVDrone") as FPVDrone
	if drone != null:
		var dgy := _ground_height_at(drone.global_position.x, drone.global_position.z)
		var dpos := drone.global_position
		if dpos.y < dgy + 0.25 or dpos.y > dgy + 80.0:
			return true
	return false


func _maybe_opentopo_hint() -> void:
	var es := get_node_or_null("/root/ElevationService")
	if es == null:
		return
	if es.has_opentopo_key():
		return
	if es.has_method("is_openmeteo_daily_exhausted") and es.is_openmeteo_daily_exhausted():
		_notify_options_status(
			"Open-Meteo elevation quota used up today — add OpenTopography key (see docs/LOCAL_CONFIG.md) or reload tomorrow",
			"warn")
	print("TerrainLoader: add an OpenTopography API key to user://terrain_config.cfg for 30 m / 10 m DEM (see docs/LOCAL_CONFIG.md)")


func _setup_terrain_options_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	# The options are a Settings page (Settings → Terrain), not a HUD panel:
	# made here, parked hidden under the UI layer, and adopted by the
	# settings panel (now if it exists, else the next time Settings opens).
	var opts_ui := VBoxContainer.new()
	opts_ui.name = "TerrainOptionsUI"
	opts_ui.set_script(TERRAIN_OPTIONS_UI_SCRIPT)
	opts_ui.visible = false
	ui_layer.add_child(opts_ui)
	opts_ui.bind_loader(self)
	_terrain_options_ui = opts_ui
	var tl := ui_layer.get_node_or_null("TimelineUI")
	var settings: Variant = tl.get("_settings_panel") if tl != null else null
	if settings is Node and is_instance_valid(settings) and (settings as Node).has_method("adopt_terrain_options"):
		(settings as Node).call("adopt_terrain_options", opts_ui)


func _setup_vegetation_edit_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	# Phase 8: the dock and the Tune-look modal used to SHARE one ad-hoc layer
	# (25), so which one drew on top came down to sibling order. They are
	# different bands — a dock and a modal — and now say so via UITheme.
	var layer := CanvasLayer.new()
	layer.name = "VegetationEditLayer"
	layer.layer = UITheme.LAYER_PANEL
	ui_layer.add_child(layer)
	var edit_ui := Control.new()
	edit_ui.name = "VegetationEditUI"
	edit_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	edit_ui.set_script(VEGETATION_EDIT_UI_SCRIPT)
	layer.add_child(edit_ui)
	edit_ui.bind_loader(self)
	_vegetation_edit_ui = edit_ui
	var modal_layer := CanvasLayer.new()
	modal_layer.name = "VegetationPreviewLayer"
	modal_layer.layer = UITheme.LAYER_MODAL
	ui_layer.add_child(modal_layer)
	var preview_ui := Control.new()
	preview_ui.name = "VegetationPreviewEditor"
	preview_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	preview_ui.set_script(VEGETATION_PREVIEW_EDITOR_SCRIPT)
	modal_layer.add_child(preview_ui)
	preview_ui.bind_loader(self, edit_ui)
	_vegetation_preview_ui = preview_ui


func open_vegetation_preview_editor(initial_preset: int = -1, species_id: String = "") -> void:
	if _vegetation_preview_ui != null and _vegetation_preview_ui.has_method("open"):
		_vegetation_preview_ui.call("open", initial_preset, species_id)


## Tune look on ONE plant (V toolbar Select → click): the modal's one-tree
## mode, with "this tree / this world / every world" scopes.
func open_vegetation_instance_editor(desc: Dictionary) -> bool:
	if _vegetation_preview_ui == null or not _vegetation_preview_ui.has_method("open_for_instance"):
		return false
	_vegetation_preview_ui.call("open_for_instance", desc)
	return bool(_vegetation_preview_ui.call("is_instance_mode"))


func _setup_camp_scatter_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var layer := CanvasLayer.new()
	layer.name = "CampScatterLayer"
	layer.layer = 24
	ui_layer.add_child(layer)
	var ui := Control.new()
	ui.name = "CampScatterUI"
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.set_script(CAMP_SCATTER_UI_SCRIPT)
	layer.add_child(ui)
	ui.bind_loader(self)
	_camp_scatter_ui = ui
	# NPC Spaces dock (Y): areas are the one space target with no object to
	# open, so they need a place of their own to be drawn.
	var space_ui := Control.new()
	space_ui.name = "SpaceEditUI"
	space_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	space_ui.set_script(SPACE_EDIT_UI_SCRIPT)
	layer.add_child(space_ui)
	space_ui.bind_loader(self)
	_space_edit_ui = space_ui


func _setup_vegetation() -> void:
	_vegetation_layer = VegetationLayer.create_empty()
	# Phase 2: no global-shape seeding. The layer only carries SPARSE user
	# deltas now (VegetationLayer v2) and the render path merges those over the
	# style store — seeding would turn global style values into per-map layer
	# deltas that shadow later global tunes.
	_vegetation_layer.load_for_map(_lat, _lon)
	# Phase 3b: impostor baker (windowed only — headless stays deterministic
	# on the FAR-card fallback). Bakes come in bursts on first load of a look;
	# debounce them into one rebuild.
	if DisplayServer.get_name() != "headless" and _impostor_baker == null:
		_impostor_baker = VegImpostorBaker.new()
		_impostor_baker.name = "VegImpostorBaker"
		add_child(_impostor_baker)
		_impostor_baker.bake_completed.connect(_on_impostor_bake_completed)
	# The growth maths reads <species>_growth_years off the style, so it must be
	# loaded BEFORE the painted records are migrated (_setup_auto_vegetation
	# loads it again; it used to be the only load).
	_veg_style = VegetationStyleConfig.load_merged(_lat, _lon)
	_growth_migrate_manual()
	_setup_vegetation_edit_ui()
	_setup_camp_scatter_ui()
	_manual_veg_pending = true
	if not _load_ui_active or _load_progress == null or _load_progress.is_complete():
		call_deferred("_start_manual_veg_rebuild")


func _start_manual_veg_rebuild() -> void:
	if not _manual_veg_pending:
		return
	_manual_veg_pending = false
	_rebuild_vegetation()


func _rebuild_vegetation() -> void:
	if not _built or _vegetation_layer == null or _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	var settings := _auto_veg_runtime_settings()
	if not _auto_veg_generated:
		_note_impostor_reach_built()
	_ensure_sward()
	VegetationRuntime.rebuild(terrain, _vegetation_layer, Callable(self, "_ground_height_at"),
		false, settings)
	_rebuild_deadwood(settings)
	_apply_vegetation_visibility()


## Stumps and fallen logs among the standing trees (VegDeadwood). Derived from
## the painted AND generated records, so it runs after either layer rebuilds;
## off unless the style sets deadwood_per_100_trees.
func _rebuild_deadwood(settings: Dictionary = {}) -> void:
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	if settings.is_empty():
		settings = _auto_veg_runtime_settings()
	var bulks: Array = []
	if _vegetation_layer != null:
		bulks.append(_vegetation_layer.bulk)
	if _auto_veg_layer != null and _terrain_config().show_auto_vegetation:
		bulks.append(_auto_veg_layer.bulk)
	_rebuild_floor_moss(settings, bulks)
	if not VegDeadwood.enabled(settings):
		VegDeadwood.clear(terrain)
		return
	VegDeadwood.rebuild(terrain, bulks, Callable(self, "_ground_height_at"), settings,
		veg_point_excluded_callable())


## Forest-floor moss (VegFloorMoss): rebuild the mask with the vegetation and
## push it onto the terrain materials (the per-tick push keeps it on a
## material that was swapped when imagery landed).
var _floor_moss: Dictionary = {}
var _floor_moss_strength := 0.0
var _floor_moss_color := VegFloorMoss.DEFAULT_COLOR
## The year-round leaf litter under the trees (VegForestFloor), pushed with it.
var _forest_floor: Dictionary = {}
var _forest_floor_strength := 0.0


func _forest_floor_effective() -> float:
	return 0.0 if _veg_hidden else _forest_floor_strength


func _rebuild_floor_moss(settings: Dictionary, bulks: Array) -> void:
	_floor_moss_strength = VegFloorMoss.strength(settings)
	var c: Variant = settings.get(VegFloorMoss.KEY_COLOR, VegFloorMoss.DEFAULT_COLOR)
	_floor_moss_color = c if c is Color else VegFloorMoss.DEFAULT_COLOR
	_floor_moss = VegFloorMoss.build(bulks) if _floor_moss_strength > 0.0 else {}
	_forest_floor_strength = VegForestFloor.strength(settings)
	_forest_floor = VegForestFloor.build(bulks) if _forest_floor_strength > 0.0 else {}
	_push_floor_moss()


func _push_floor_moss() -> void:
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	for node_name in ["Ground", "DetailGround"]:
		var mi := terrain.get_node_or_null(node_name) as MeshInstance3D
		if mi == null:
			continue
		var sm := mi.material_override as ShaderMaterial
		if not TerrainBuilder.is_terrain_detail_shader(sm):
			continue
		if _forest_floor.is_empty():
			sm.set_shader_parameter("ffl_strength", 0.0)
		else:
			sm.set_shader_parameter("ffl_mask", _forest_floor["tex"])
			sm.set_shader_parameter("ffl_rect", _forest_floor["rect"])
			sm.set_shader_parameter("ffl_strength", _forest_floor_effective())
		if _floor_moss.is_empty():
			sm.set_shader_parameter("moss_strength", 0.0)
			continue
		sm.set_shader_parameter("moss_tex", _floor_moss["tex"])
		sm.set_shader_parameter("moss_rect", _floor_moss["rect"])
		sm.set_shader_parameter("moss_strength", _floor_moss_effective())
		sm.set_shader_parameter("moss_color", _floor_moss_color)


func _floor_moss_effective() -> float:
	return 0.0 if _veg_hidden else _floor_moss_strength


## Terrain options -> "Show vegetation": hides EVERY plant layer (painted,
## OSM-generated, hero trees, stumps and logs, falling leaves) and the ground
## moss / leaf litter they paint. Visibility only: nothing is deleted or
## regenerated, so switching it back on is instant. The tick re-applies it
## while hidden, because the auto-veg rebuild replaces its root node.
var _veg_hidden := false
var _veg_hide_poll := 0.0
const VEG_ROOT_NAMES: Array[String] = ["Vegetation", "AutoVegetation", "Sward",
	RuinSuccession.ROOT_NAME, RuinSuccession.RUBBLE_ROOT, RuinHero.PLANT_ROOT, VegDeadwood.ROOT_NAME, "VegLeafFall", "VegWindDebris"]


func show_vegetation() -> bool:
	return not _veg_hidden


func set_show_vegetation(on: bool) -> void:
	_save_terrain_config_value("show_vegetation", on)
	_veg_hidden = not on
	_litter_pushed = -1.0
	_apply_vegetation_visibility()
	_push_floor_moss()
	_refresh_lens_after_veg_rebuild()


func _apply_vegetation_visibility() -> void:
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	for nm in VEG_ROOT_NAMES:
		var n := terrain.get_node_or_null(nm) as Node3D
		if n != null and n.visible == _veg_hidden:
			n.visible = not _veg_hidden
	# Plants the player placed as MODELS (a tree, a stump, hanging vines from
	# the model library) are props, not vegetation records — hide those too.
	# Only nodes hidden HERE are shown again (a prop can be hidden for its
	# own reasons).
	for holder in [terrain.get_node_or_null("PlacedProps"), _main]:
		if holder == null:
			continue
		for ch in (holder as Node).get_children():
			if not (ch is PlacedProp):
				continue
			var pp := ch as PlacedProp
			if _veg_hidden:
				if pp.visible and prop_is_plant(pp.model_id):
					pp.visible = false
					pp.set_meta(&"veg_hidden", true)
			elif pp.has_meta(&"veg_hidden"):
				pp.visible = true
				pp.remove_meta(&"veg_hidden")


## Words that make a placed model a plant for "Show vegetation" (its catalog
## category, label or id, whole words; plurals too).
const PLANT_WORDS: Array[String] = ["tree", "cedar", "maple", "fir", "pine", "spruce",
	"hemlock", "alder", "oak", "birch", "aspen", "willow", "stump", "log", "vine", "vines",
	"ivy", "fern", "shrub", "bush", "hedge", "plant", "palm", "cactus", "flower", "grass",
	"moss", "bamboo", "leaf", "leaves", "foliage", "vegetation", "trees", "plants"]
static var _plant_cache := {}


static func prop_is_plant(model_id: String) -> bool:
	if _plant_cache.has(model_id):
		return bool(_plant_cache[model_id])
	var e := ModelCatalog.find(model_id)
	var text := "%s %s %s" % [str(e.get("category", "")), str(e.get("label", "")), model_id]
	var hit := false
	var rx := RegEx.create_from_string("[a-z]+")
	for m in rx.search_all(text.to_lower()):
		var w := m.get_string()
		if w in PLANT_WORDS or w.trim_suffix("s") in PLANT_WORDS:
			hit = true
			break
	_plant_cache[model_id] = hit
	return hit


## Roads / buildings / water as a point test (Vector2 site metres -> bool) for
## anything scattered off the standing vegetation (deadwood, understory) that
## must not land on a road. Built FRESH each call: the camp tool's cached index
## can predate the OSM load and would then exclude nothing.
func veg_point_excluded_callable() -> Callable:
	var roads: Array = (_osm_vectors.get("roads", []) as Array).duplicate()
	roads.append_array(get_festival_roads())
	var idx := VegExclusionBuilder.build_index(
		VegExclusionBuilder.build_all(_buildings_data, roads, _water_data,
			1.5, 1.0, 1.0, true, true),
		maxf(_osm_half_extent, 500.0), _veg_shore_fn())
	# A lambda, not Callable(idx, ...): a Callable does not keep a RefCounted
	# alive, the captured variable does.
	return func(p: Vector2) -> bool: return idx.is_excluded(p)


## How many TREES (pine / deciduous families — never grass, shrubs or
## crops) stand within `radius_m` of a site point, over the painted layer,
## the generated forest (when it is shown) and the hero GLBs. The ambient
## bed's birdsong reads it (AmbientMix.forest_density); a bounding-box test
## first, so a 30 m query over a 20 000-record forest is one cheap pass.
func forest_trees_within(x: float, z: float, radius_m: float) -> int:
	var r2 := radius_m * radius_m
	var n := 0
	var bulks: Array = []
	if _vegetation_layer != null:
		bulks.append(_vegetation_layer.bulk)
	if _auto_veg_layer != null and _terrain_config().show_auto_vegetation:
		bulks.append(_auto_veg_layer.bulk)
	for b in bulks:
		for species in (b as Dictionary):
			if not VegSpeciesCatalog.is_tree_family(str(species)):
				continue
			var recs: Variant = (b as Dictionary)[species]
			if not (recs is Array):
				continue
			for rec in (recs as Array):
				if not (rec is Dictionary):
					continue
				var dx := float((rec as Dictionary).get("x", 0.0)) - x
				if dx > radius_m or dx < -radius_m:
					continue
				var dz := float((rec as Dictionary).get("z", 0.0)) - z
				if dz > radius_m or dz < -radius_m:
					continue
				if dx * dx + dz * dz <= r2:
					n += 1
	if _vegetation_layer != null:
		for h in _vegetation_layer.hero:
			if h is Dictionary:
				var dx := float((h as Dictionary).get("x", 0.0)) - x
				var dz := float((h as Dictionary).get("z", 0.0)) - z
				if dx * dx + dz * dz <= r2:
					n += 1
	return n


## Trees within `radius_m` by kind: {trees, broadleaf, conifer} (trees also
## counts hero trees, whose kind is not known). For the wind debris
## (VegWindDebris): what is in the air depends on what grows here. The same
## bbox pass as forest_trees_within; asked every couple of seconds at most.
func forest_census_within(x: float, z: float, radius_m: float) -> Dictionary:
	var r2 := radius_m * radius_m
	var broad := 0
	var conifer := 0
	var bulks: Array = []
	if _vegetation_layer != null:
		bulks.append(_vegetation_layer.bulk)
	if _auto_veg_layer != null and _terrain_config().show_auto_vegetation:
		bulks.append(_auto_veg_layer.bulk)
	for b in bulks:
		for species in (b as Dictionary):
			var fam := VegSpeciesCatalog.mesh_family(str(species))
			if fam != "pine" and fam != "deciduous":
				continue
			var recs: Variant = (b as Dictionary)[species]
			if not (recs is Array):
				continue
			var n := 0
			for rec in (recs as Array):
				if not (rec is Dictionary):
					continue
				var dx := float((rec as Dictionary).get("x", 0.0)) - x
				if dx > radius_m or dx < -radius_m:
					continue
				var dz := float((rec as Dictionary).get("z", 0.0)) - z
				if dz > radius_m or dz < -radius_m:
					continue
				if dx * dx + dz * dz <= r2:
					n += 1
			if fam == "pine":
				conifer += n
			else:
				broad += n
	var hero := 0
	if _vegetation_layer != null:
		for h in _vegetation_layer.hero:
			if h is Dictionary:
				var dx := float((h as Dictionary).get("x", 0.0)) - x
				var dz := float((h as Dictionary).get("z", 0.0)) - z
				if dx * dx + dz * dz <= r2:
					hero += 1
	return {"trees": broad + conifer + hero, "broadleaf": broad, "conifer": conifer}



func push_vegetation_undo(label: String = "") -> void:
	if _vegetation_layer == null:
		return
	_veg_undo.push_combined(_vegetation_layer.bulk, _auto_veg_edits, label, _vegetation_layer.hero)


func can_undo_vegetation() -> bool:
	return _veg_undo.can_undo()


func undo_vegetation() -> bool:
	if not _veg_undo.can_undo() or _vegetation_layer == null:
		return false
	var snap := _veg_undo.pop()
	VegetationUndo.restore_manual_bulk(_vegetation_layer, snap)
	_veg_pick_rev += 1
	_vegetation_layer.save(_lat, _lon)
	if snap.has("auto_edits") and _auto_veg_edits != null:
		_auto_veg_edits.deserialize(snap["auto_edits"])
		_auto_veg_edits.save(_lat, _lon)
		if _auto_veg_generated:
			call_deferred("_full_regenerate_auto_vegetation")
	VegetationCardFactory.clear_foot_cache()
	_rebuild_vegetation()
	# Grass that only moved keeps its count: say so to the grass renderer.
	if is_instance_valid(_sward):
		_sward.invalidate()
	return true


## Phase 2: returns the layer's SPARSE user deltas (matches what the render
## path now merges over the style store). Callers wanting the full fallback
## dict should read the style store via get_vegetation_style().
func get_vegetation_settings() -> Dictionary:
	if _vegetation_layer == null:
		return {}
	return _vegetation_layer.user_settings()


func set_vegetation_settings(patch: Dictionary, rebuild: bool = true, persist: bool = true) -> void:
	if _vegetation_layer == null:
		return
	# Phase 2: shape lives in the style store; the layer keeps only deltas the
	# player has NOT re-expressed at style level (see apply_vegetation_look).
	_vegetation_layer.erase_settings_keys(patch.keys())
	_veg_style.merge(patch, true)
	if persist:
		_vegetation_layer.save(_lat, _lon)
		VegetationStyleConfig.save_map(_lat, _lon, _veg_style)
	if rebuild:
		VegetationCardFactory.clear_foot_cache()
		call_deferred("_rebuild_all_vegetation")


func _rebuild_all_vegetation() -> void:
	_rebuild_vegetation()
	if _auto_veg_generated:
		_rebuild_auto_vegetation_async()
	_ensure_leaf_fall()
	_refresh_lens_after_veg_rebuild()


## The graph's 3D lenses capture ON DEMAND and do not notice node changes, so
## a capture taken while the veg batches were being freed and rebuilt kept
## whole species missing until the next orbit — another source of "trees
## popping" in the Globe. Re-capture a moment after a rebuild lands.
func _refresh_lens_after_veg_rebuild() -> void:
	if not is_inside_tree():
		return
	var t := get_tree().create_timer(0.25)
	t.timeout.connect(func() -> void:
		if _auto_rebuild_active:
			return
		var sgv: Node = ServiceLocator.graph()
		if sgv == null or not is_instance_valid(sgv) or not (sgv is CanvasItem):
			return
		if not (sgv as CanvasItem).is_visible_in_tree():
			return
		var pv: Variant = sgv.get("_soi_preview")
		if pv is Node and is_instance_valid(pv) and (pv as Node).has_method("request_refresh"):
			(pv as Node).call("request_refresh")
	, CONNECT_ONE_SHOT)


## Phase 6: the falling-leaf emitter host. One node per map, created after the
## first load and kept across veg rebuilds (it scans the built batches rather
## than living inside them — see VegLeafFall's header). Enable state follows the
## graphics preset's veg tier, so re-selecting a quality level turns it on/off
## without a rebuild.
var _leaf_fall: VegLeafFall = null


func _ensure_leaf_fall() -> void:
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	if _leaf_fall == null or not is_instance_valid(_leaf_fall):
		_leaf_fall = VegLeafFall.new()
		_leaf_fall.name = "VegLeafFall"
		terrain.add_child(_leaf_fall)
	_leaf_fall.bind_terrain(terrain)
	var vq := RenderProfile.QUALITY_HIGH
	if _main.get("graphics_quality") != null:
		vq = int(_main.get("graphics_quality"))
	_leaf_fall.set_enabled(bool(RenderProfile.veg_profile(vq).get("leaf_fall", false)))
	_ensure_wind_debris(terrain, vq)


## F-048 slice 4: leaves and twigs in the air in strong wind. One node per map
## beside the leaf fall, under Terrain so "Show vegetation" hides it too; the
## graphics tier gates it (RenderProfile.veg_profile "wind_debris").
var _wind_debris: VegWindDebris = null


func _ensure_wind_debris(terrain: Node3D, quality: int) -> void:
	if _wind_debris == null or not is_instance_valid(_wind_debris):
		_wind_debris = VegWindDebris.new()
		_wind_debris.name = "VegWindDebris"
		terrain.add_child(_wind_debris)
		_wind_debris.visible = not _veg_hidden
	_wind_debris.bind_loader(self)
	_wind_debris.set_enabled(bool(RenderProfile.veg_profile(quality).get("wind_debris", false)))


func wind_debris() -> VegWindDebris:
	return _wind_debris


## Phase 4: graphics preset changed. Re-scatter when the tier moved a
## generator-read key (density, caps — _forest_params_changed decides), else
## just rebuild so ring radii / shells / cull distances re-apply. No-ops on a
## re-select of the current level.
var _veg_quality_applied := -999
var _veg_quality_prev_eff: Dictionary = {}


func on_graphics_quality_changed(level: int) -> void:
	if not _built:
		_veg_quality_applied = level
		return
	if level == _veg_quality_applied:
		return
	_veg_quality_applied = level
	var new_eff := _veg_style_with_quality()
	var scatter_changed := true
	if not _veg_quality_prev_eff.is_empty():
		scatter_changed = _forest_params_changed(_veg_quality_prev_eff, new_eff)
	_veg_quality_prev_eff = new_eff
	_toast(I18n.f("Vegetation tier: {level}", {"level": RenderProfile.quality_name(level)}), ToastUI.Level.INFO)
	VegetationCardFactory.clear_foot_cache()
	_ensure_leaf_fall()
	if _auto_veg_generated and scatter_changed:
		call_deferred("_rebuild_vegetation")
		call_deferred("_full_regenerate_auto_vegetation_async")
	else:
		call_deferred("_rebuild_all_vegetation")


## One debounced rebuild after a burst of impostor bakes completes, so OUTER
## rings swap from the FAR-card fallback to the fresh impostor quads.
func _on_impostor_bake_completed(_key: String) -> void:
	if not _built or _impostor_rebuild_pending:
		return
	_impostor_rebuild_pending = true
	var t := get_tree().create_timer(1.5)
	t.timeout.connect(func() -> void:
		_impostor_rebuild_pending = false
		if not _built:
			return
		_rebuild_all_vegetation()
	, CONNECT_ONE_SHOT)


## Overhaul v2: tree LOD is camera-distance based, so moving the SoI pin no
## longer changes which trees are detailed. What the SoI RADIUS does decide is
## how far the impostor tier must reach for the Globe lens / snowglobe to see
## the whole sphere (`_impostor_reach_m`); ranges are build-time only, so a
## radius change that moves that reach debounces ONE rebuild.
## The impostor reach the forest was last FULLY built with.
func _note_impostor_reach_built() -> void:
	_impostor_reach_built_m = _impostor_reach_m()


func _on_soi_changed_for_veg() -> void:
	if not _built or _impostor_reach_rebuild_pending:
		return
	var want := _impostor_reach_m()
	if absf(want - _impostor_reach_built_m) < 25.0:
		return
	_impostor_reach_rebuild_pending = true
	var t := get_tree().create_timer(1.0)
	t.timeout.connect(func() -> void:
		_impostor_reach_rebuild_pending = false
		if _built and absf(_impostor_reach_m() - _impostor_reach_built_m) >= 25.0:
			_rebuild_all_vegetation()
	, CONNECT_ONE_SHOT)


## How far the far (impostor / photocard) tree tier must draw so the Globe lens
## and the full-screen snowglobe never cut whole 256 m chunks out of the
## sphere. Visibility range is measured from the camera to each CHUNK'S AABB
## centre, the orbit camera stands up to MAX_ORBIT_MULT x R from the SoI
## centre, the sphere's far rim is another R beyond that, and a tree can sit a
## chunk half-diagonal nearer than its chunk centre. Measured on Mount Vernon
## (R 200 m, large map): the plain 480 m cull end lost the back third of the
## globe and blocks blinked in and out as the camera orbited.
func _impostor_reach_m() -> float:
	var r := SoiConfig.DEFAULT_RADIUS_M
	var soi := get_node_or_null("/root/SoiService")
	if soi != null and soi.has_method("radius_m"):
		r = float(soi.call("radius_m"))
	return clampf(r * (IMPOSTOR_GLOBE_ORBIT_MULT + 1.0) + IMPOSTOR_CHUNK_HALF_DIAG_M
		+ 40.0, 0.0, IMPOSTOR_REACH_MAX_M)


## A terrace or a structure measured its ground again (its levels are absolute, so a
## street under it moves its layer the other way): the plants there follow that too.
## Only once streets have moved ground this session.
func note_plant_ground(key: Vector2i, before: PackedFloat32Array, after: PackedFloat32Array) -> void:
	if _city != null and is_instance_valid(_city) and _city.has_plants():
		_city.plants().note(key, before, after)


## The parent of everything planted (CityPlants).
func city_plant_terrain() -> Node:
	return _main.get_node_or_null("Terrain") if _main != null else null


## The detailed trees were moved with the ground: a rebuild stands them on it too.
func sync_hero_ground() -> void:
	for layer: Object in [_vegetation_layer, _auto_veg_layer]:
		if layer == null:
			continue
		for d: Variant in layer.get("hero"):
			if d is Dictionary:
				d["ground_y"] = _ground_height_at(float(d.get("x", 0.0)), float(d.get("z", 0.0)))


func _reground_vegetation() -> void:
	if _vegetation_layer == null or _main == null:
		return
	for item in _vegetation_layer.hero:
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		d["ground_y"] = _ground_height_at(float(d.get("x", 0.0)), float(d.get("z", 0.0)))
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	VegetationRuntime.reground(terrain, _vegetation_layer, Callable(self, "_ground_height_at"),
		_auto_veg_runtime_settings())


## ---------------------------------------------------------------------------
## Auto-vegetation (generated, non-persisted; ROADMAP Pillar 8)
## ---------------------------------------------------------------------------

func _setup_auto_vegetation() -> void:
	_auto_veg_layer = AutoVegetationLayer.create_empty()
	_auto_veg_generated = false
	_auto_veg_edits = AutoVegetationEdits.create_empty()
	_auto_veg_edits.load_for_map(_lat, _lon)
	_veg_style = VegetationStyleConfig.load_merged(_lat, _lon)
	# Phase 4: seed the quality-change tracker with the level this load builds
	# at, so the first preset switch compares against the right baseline.
	if _main != null and _main.get("graphics_quality") != null:
		_veg_quality_applied = int(_main.get("graphics_quality"))
	_veg_quality_prev_eff = _veg_style_with_quality()
	if not _terrain_config().show_auto_vegetation:
		_load_progress_mark_done("osm_veg")
		if not _load_sequence_active:
			_check_load_complete()


## Kicks off the async OSM-vegetation fetch, AFTER terrain + buildings exist so it
## never gates map display. The wider (~3 km) fetch runs on its own
## VegetationService HTTPRequest, independent of the buildings request.
func _request_auto_vegetation() -> void:
	if not _terrain_config().show_auto_vegetation:
		# Disabled is a valid choice, but a SILENT one reads as "auto-veg is
		# broken" on a forested site — say why the forest is missing and where
		# the switch lives.
		_toast("Auto vegetation is OFF (Terrain options → Auto vegetation).", ToastUI.Level.INFO)
		_clear_auto_vegetation()
		return
	var vs := get_node_or_null("/root/VegetationService")
	if vs == null:
		push_warning("TerrainLoader: VegetationService unavailable")
		_load_progress_mark_done("osm_veg")
		_check_load_complete()
		return
	vs.request_vegetation(_lat, _lon, _osm_half_extent)


func _on_vegetation_osm_ready(key: String, payload: Dictionary) -> void:
	var vs := get_node_or_null("/root/VegetationService")
	# The service runs one job with a single-slot pending queue and delivers
	# whatever finished — the key is the only thing saying WHICH site it was
	# for. Without this check a site switch mid-flight applied the previous
	# site's forests to this map.
	if vs != null and key != "" and not vs.matches_site(key, _lat, _lon, _osm_half_extent):
		push_warning("TerrainLoader: dropped OSM vegetation for stale request %s" % key)
		return
	# Belt-and-suspenders: VegetationService caps on parse/cache, but callers
	# (refresh paths) may still hand us an uncapped dict.
	_auto_veg_data_raw = vs.cap_polygons(payload) if vs != null else payload
	_auto_veg_data = OsmRegistration.offset_payload(
		_auto_veg_data_raw, _osm_offset_east_m, _osm_offset_north_m)
	if _load_sequence_active and _phase_key == "osm_veg" and _phase_waiting:
		_phase_resolve("osm_veg", true)
		return
	# Late arrival: Overpass retries (up to ~384 s worst case) can outlast the
	# 180 s phase budget, so the reply may land after the phase timed out or the
	# whole sequence finished. Still record + queue the scatter — the old
	# unconditional early-return while _load_sequence_active stored the payload
	# and never scattered it. _queue_auto_veg_generate self-defers while the
	# load UI is up (flushed on load complete via _auto_veg_scatter_pending).
	_finish_osm_veg_fetch_stage()
	_queue_auto_veg_generate(false)


func _on_vegetation_osm_failed(reason: String) -> void:
	push_warning("TerrainLoader: OSM vegetation unavailable (%s)" % reason)
	_toast("Vegetation data unavailable — map will load without auto-vegetation.", ToastUI.Level.WARN)
	if _load_sequence_active:
		_phase_resolve("osm_veg", false)
		return
	_finish_osm_veg_fetch_stage()
	if _built:
		_finish_refresh("osm_veg")


## OSM veg fetch complete — unblocks load UI. Scatter is background-only.
func _finish_osm_veg_fetch_stage() -> void:
	if _load_progress == null or _load_progress.is_done("osm_veg"):
		return
	if not _terrain_config().show_auto_vegetation:
		_load_progress_mark_done("osm_veg")
		_check_load_complete()
		return
	_load_progress_mark_done("osm_veg")
	_check_load_complete()


## Queue scatter after detail DEM + OSM payload are ready (never gates map display).
func _queue_auto_veg_generate(regen_for_exclusions: bool = false) -> void:
	if not _built or _auto_veg_data.is_empty():
		return
	if not _auto_veg_ground_ready():
		return
	if not _terrain_config().show_auto_vegetation:
		_clear_auto_vegetation()
		return
	if _auto_veg_generated and not regen_for_exclusions:
		return
	# Never block the load pipeline — HTTP callbacks need the main thread.
	if _load_ui_active and _load_progress != null and not _load_progress.is_complete():
		_auto_veg_scatter_pending = true
		_auto_veg_scatter_regen = regen_for_exclusions
		return
	if _auto_veg_generate_queued:
		return
	_auto_veg_generate_queued = true
	call_deferred("_run_auto_veg_generate", regen_for_exclusions)


func _run_auto_veg_generate(regen_for_exclusions: bool) -> void:
	_auto_veg_scatter_async(regen_for_exclusions)


const SCATTER_BATCH_POLYS := 5


func _auto_veg_scatter_async(regen_for_exclusions: bool) -> void:
	_auto_veg_generate_queued = false
	if not _built or _auto_veg_data.is_empty() or not _auto_veg_ground_ready():
		_mark_auto_veg_ready()
		return
	if not _terrain_config().show_auto_vegetation:
		_mark_auto_veg_ready()
		return
	if _auto_veg_generated and not regen_for_exclusions:
		_apply_large_map_veg_runtime_lod()
		_mark_auto_veg_ready()
		return
	await get_tree().process_frame
	if not _built:
		_mark_auto_veg_ready()
		return
	print("TerrainLoader: scattering vegetation from OSM (background) …")
	var ctx := _auto_veg_ctx()
	var state := AutoVegetationGenerator.prepare_context(_auto_veg_data, ctx)
	var slice_start_us := Time.get_ticks_usec()
	while AutoVegetationGenerator.scatter_batch(state, SCATTER_BATCH_POLYS):
		# While GlobeLaunchTransition covers the view, allow up to ~5.5 ms per
		# frame before yielding so small/medium maps finish 4x faster while
		# keeping the Globe animation locked at 60 fps.
		if GlobeLaunchTransition.is_active() and Time.get_ticks_usec() - slice_start_us < 5500:
			continue
		var ratio := state.progress_ratio()
		var pct := int(round(ratio * 100.0))
		_load_hint = I18n.f("Scattering vegetation… {pct}%", {"pct": "%d" % pct})
		# Advance the load bar through the osm_veg stage so the scatter reads as
		# progress rather than a frozen bar (the pipeline UI is otherwise only
		# repainted by the elevation/imagery fetch callbacks).
		if _load_ui_active and _load_progress != null:
			_load_progress.set_partial("osm_veg", ratio)
			_update_load_ui()
		await get_tree().process_frame
		slice_start_us = Time.get_ticks_usec()
		if not _built:
			_mark_auto_veg_ready()
			return
	_auto_veg_layer = state.layer
	_auto_veg_poly_stats = state.poly_stats
	_print_auto_veg_diag(state)
	_apply_auto_veg_edits()
	_rebuild_litter_mask()
	_auto_veg_generated = true
	await get_tree().process_frame
	if not _built:
		_mark_auto_veg_ready()
		return
	await _rebuild_auto_vegetation_async()
	_apply_large_map_veg_runtime_lod()
	var total := _auto_veg_layer.total_bulk() + _auto_veg_layer.hero.size()
	var near_200 := _auto_veg_layer.count_within_radius(0.0, 0.0, 200.0)
	var near_500 := _auto_veg_layer.count_within_radius(0.0, 0.0, 500.0)
	var nearest := _auto_veg_layer.nearest_distance(0.0, 0.0)
	print("TerrainLoader: auto-vegetation %d instances (%d polys, %d points, %d rows); spawn vicinities: %d within 200 m, %d within 500 m, nearest %.0f m" % [
		total,
		(_auto_veg_data.get("polygons", []) as Array).size(),
		(_auto_veg_data.get("tree_points", []) as Array).size(),
		(_auto_veg_data.get("tree_rows", []) as Array).size(),
		near_200, near_500, nearest])
	if _built:
		_finish_refresh("osm_veg")
	_mark_auto_veg_ready()
	# A lake shore band that landed while this scattered (or before the load
	# finished) rescatters once now.
	_on_shoreline_changed_for_veg.call_deferred()


## Per-polygon scatter diagnostics from the last generator run (see
## GeneratorState.poly_stats). Also feeds the veg-area inspector UI.
var _auto_veg_poly_stats: Array = []


## Per-kind scatter summary: why polygons did/didn't populate (budget, slope,
## exclusion buffers, open-area veto). One table per generator run.
func _print_auto_veg_diag(state: AutoVegetationGenerator.GeneratorState) -> void:
	if state.poly_stats.is_empty():
		return
	var by_kind: Dictionary = {}
	for stat in state.poly_stats:
		var s: Dictionary = stat
		var kind := str(s.get("kind", "?"))
		if kind not in by_kind:
			by_kind[kind] = {"polys": 0, "area": 0.0, "candidates": 0, "placed": 0,
				"rej_excluded": 0, "rej_slope": 0, "rej_open": 0, "rej_edge": 0,
				"rej_budget": 0, "rej_distant": 0, "empty": 0}
		var agg: Dictionary = by_kind[kind]
		agg["polys"] += 1
		agg["area"] += float(s.get("area_m2", 0.0))
		for key in ["candidates", "placed", "rej_excluded", "rej_slope", "rej_open",
				"rej_edge", "rej_budget", "rej_distant"]:
			agg[key] += int(s.get(key, 0))
		if int(s.get("placed", 0)) == 0:
			agg["empty"] += 1
	print("TerrainLoader: OSM veg scatter by kind (polys/empty · area · placed | rejected: excl/slope/open/edge/budget/distant)")
	for kind in by_kind:
		var a: Dictionary = by_kind[kind]
		print("  %-12s %3d/%-3d · %7.1f ha · %6d | %d/%d/%d/%d/%d/%d" % [
			kind, a["polys"], a["empty"], float(a["area"]) / 10000.0, a["placed"],
			a["rej_excluded"], a["rej_slope"], a["rej_open"], a["rej_edge"],
			a["rej_budget"], a["rej_distant"]])
	var fs: Dictionary = state.feature_stats
	if not fs.is_empty():
		print("  mapped features: %d tree points, %d row trees, %d hedge shrubs (budget-rejected: %d/%d/%d)" % [
			int(fs.get("points_placed", 0)), int(fs.get("rows_placed", 0)),
			int(fs.get("hedges_placed", 0)), int(fs.get("points_rej_budget", 0)),
			int(fs.get("rows_rej_budget", 0)), int(fs.get("hedges_rej_budget", 0))])
	# Report against the layer's LIVE caps (apply_instance_caps / large-map
	# thinning), not the class constants — printing 4000/24000 as if 20k of
	# headroom remained hid the large-map clamp entirely.
	print("  budgets: trees %d/%d, grass %d/%d, heroes %d/%d%s" % [
		state.layer.tree_bulk_count(), state.layer.max_tree_bulk,
		state.layer.grass_bulk_count(), state.layer.max_grass_bulk,
		state.layer.hero.size(), AutoVegetationLayer.MAX_HERO,
		I18n.f(" · DENSE site (per-poly cap {dense_poly_scatter_cap}, gap fill off)", {"dense_poly_scatter_cap": "%d" % AutoVegetationGenerator.DENSE_POLY_SCATTER_CAP}) if state.dense else ""])
	if state.layer.max_tree_bulk < AutoVegetationLayer.MAX_TREE_BULK_TOTAL:
		print("  NOTE: large-map thinning active — tree cap %d (of %d), see auto_max_tree_instances" % [
			state.layer.max_tree_bulk, AutoVegetationLayer.MAX_TREE_BULK_TOTAL])


## True once stage-2 detail elevation has succeeded or failed (never while pending).
func _auto_veg_ground_ready() -> bool:
	return _detail_elev_resolved


func _auto_veg_ctx() -> Dictionary:
	var gate: LandcoverImageryGate = null
	if _drape != null and _built_extent > 0.0:
		var detail_ext := _detail_extent_m() if _detail_drape != null else 0.0
		gate = LandcoverImageryGate.from_texture_downsampled(
			_drape, _built_extent, 512, _detail_drape, detail_ext, 512)
	# Pass the larger of world/OSM so large-map thinning triggers even when the
	# OSM fetch window is smaller than the 30 km terrain shell.
	var thin_half := maxf(_osm_half_extent, _half_extent)
	var shore_fn := _veg_shore_fn()
	_veg_shore_sig = _veg_shore_signature() if shore_fn.is_valid() else ""
	return {
		# A gauged lake's shore band: everything its record ever covered.
		"exclude_fn": shore_fn,
		"latitude": _lat,
		"half_extent_m": thin_half,
		"winter_min_c": _site_winter_min_c(),
		# Phase 7: player per-area fills scatter inside the generator (FILLS
		# phase) so they obey the same budgets/exclusions as OSM polygons.
		"fills": _auto_veg_edits.fills.duplicate(true) if _auto_veg_edits != null else [],
		# F-054 phase 6: meadows the player designated as crop fields.
		"farmland_tags": _auto_veg_edits.farmland_tags.duplicate() if _auto_veg_edits != null else [],
		"seed": int(_lat * 10000.0) ^ int(_lon * 10000.0),
		"exclusions": _auto_veg_exclusions(),
		"ground_y_at": Callable(self, "_ground_height_at"),
		"gate": gate,
		# Phase 4: the generator sees the SAME quality-tier baseline as the
		# runtimes, so scatter caps/density and render rings always agree.
		"style": _veg_style_with_quality(),
	}


## Phase 6: the site's estimated winter minimum temperature, feeding the
## species climate envelope's cold-hardiness gate. NAN whenever the weather
## service has nothing for this location (offline, uncovered, still fetching) —
## the gate then falls back to latitude alone rather than guessing.
## Cached because a scatter can re-run several times per load and the estimate
## only moves when the site does; `_veg_winter_min_site` records which.
var _veg_winter_min_c := NAN
var _veg_winter_min_site := Vector2(NAN, NAN)


func _site_winter_min_c() -> float:
	var site := Vector2(_lat, _lon)
	if is_finite(_veg_winter_min_c) and _veg_winter_min_site.is_equal_approx(site):
		return _veg_winter_min_c
	var ws := get_node_or_null("/root/WeatherService")
	if ws == null or not ws.has_method("covers") or not bool(ws.call("covers", _lat, _lon)):
		return NAN
	_veg_winter_min_c = SeasonModel.estimate_winter_min_c(ws, _lat)
	_veg_winter_min_site = site
	return _veg_winter_min_c


## Phase 4: _veg_style + the RenderProfile veg tier baseline. The graphics
## preset supplies ring radii, leaf-shell count, instance caps, cull distances
## and (large maps) scatter density — replacing the old silent hardcoded
## thinning with a visible, selectable tier. A key the player explicitly tuned
## (merged value differs from VegetationStyleConfig.defaults(), the same
## provenance rule the style store uses) always wins over the tier. Both the
## scatter ctx and the render settings build on this, so generator and
## runtimes never disagree.
## The RenderProfile veg-tier style overlay for the current quality level,
## exposed publicly so the Tune-look preview can apply the SAME
## only-fills-defaults rule the render path uses below (WYSIWYG).
func veg_quality_tier_style() -> Dictionary:
	var vq := RenderProfile.QUALITY_HIGH
	if _main != null and _main.get("graphics_quality") != null:
		vq = int(_main.get("graphics_quality"))
	var prof := RenderProfile.veg_profile(vq)
	var tier_style: Dictionary = (prof["style"] as Dictionary).duplicate()
	if _is_large_world_map():
		tier_style.merge(prof["style_large"] as Dictionary, true)
	return tier_style


func _veg_style_with_quality() -> Dictionary:
	var tier_style := veg_quality_tier_style()
	var out := _veg_style.duplicate(true)
	var veg_defaults: Dictionary = VegetationStyleConfig.defaults()
	for k in tier_style:
		if not out.has(k):
			out[k] = tier_style[k]
		elif veg_defaults.has(k) and VegStyleStore.values_equal(out[k], veg_defaults[k]):
			out[k] = tier_style[k]
		# else: explicit player/style value — the tier never overrides it.
	# Tells AutoVegetationGenerator.prepare_context its legacy large-map
	# fallback rewrite is superseded (the tier values are authoritative).
	out["veg_quality_managed"] = true
	return out


func _auto_veg_runtime_settings() -> Dictionary:
	var seasonal := Color.WHITE
	if _veg_style.get("seasonal_strength", 0.0) > 0.0 and _main != null:
		var month := int(_main.get("month")) if _main.get("month") != null else 6
		var autumn_t := clampf(absf(float(month) - 10.0) / 3.0, 0.0, 1.0)
		seasonal = Color(1.0, 0.92 - autumn_t * 0.2, 0.75 - autumn_t * 0.15)
	var s := VegetationStyleConfig.runtime_settings(
		_veg_style_with_quality(), _drape, _built_extent, seasonal)
	if _veg_style.get("haze_sync", true) and _drape != null:
		# Haze colour is just an average tint — decode a 512 px downsample, not the
		# full 2048² drape (a full-res Image decode every rebuild is a needless RAM
		# spike during the load-completion build burst).
		var detail_ext := _detail_extent_m() if _detail_drape != null else 0.0
		var gate := LandcoverImageryGate.from_texture_downsampled(
			_drape, _built_extent, 512, _detail_drape, detail_ext, 512)
		if gate != null and gate.is_valid():
			s["haze_color"] = gate.compute_haze_color()
	# Phase 2: merge only the layer's SPARSE user deltas — get_settings()
	# (defaults + deltas) is a complete dict and shadowed every style-store
	# value ("Tune-look doesn't apply" cause #3).
	s.merge(_vegetation_layer.user_settings() if _vegetation_layer != null else {}, true)
	# Growth: only the STATIC inputs go in here (the site epoch the derived
	# births hang off). The current year must NOT — mesh/material caches and
	# batch partitioning hash this dict, and a value that moves with the clock
	# would miss the cache on every rebuild. The year reaches the shaders as a
	# uniform instead (_push_growth_year).
	s[VegetationGrowth.KEY_EPOCH] = _growth_epoch_y()
	# Overhaul v2 LOD: budget-shrunk effective tree detail distance. The user's
	# tree_detail_distance_m is honoured wherever affordable; on dense maps the
	# worst-case near-set of full 3D trees is capped by the quality tier's
	# budget (VegLodPolicy shrinks the range, never flattens the forest).
	# Measured over the trees the distance controls (species drawn as full
	# meshes at every distance are outside it); the generated layer's slots
	# are aliases, resolved as its runtime resolves them.
	var bulks: Array = []
	var resolvers: Array = []
	if _vegetation_layer != null:
		bulks.append(_vegetation_layer.bulk)
		resolvers.append(null)
	if _auto_veg_layer != null:
		bulks.append(_auto_veg_layer.bulk)
		resolvers.append(Callable(AutoVegetationRuntime, "_resolve_species"))
	var requested := float(s.get("tree_detail_distance_m", 220.0))
	var budget := int(s.get("tree_near_budget", 1500))
	s["tree_detail_eff_m"] = VegLodPolicy.measured_detail_distance(
		VegLodPolicy.detail_grid(VegLodPolicy.detail_points(bulks, s, resolvers)),
		requested, budget)
	# Far tier reach for the Globe lens / snowglobe (see _impostor_reach_m).
	# Never SHORTER than the style's own cull end.
	# Only the FULL rebuilds record the reach as built (see
	# _note_impostor_reach_built): a painted-only or chunk rebuild must not
	# make the SoI-radius debounce skip the generated forest.
	s[VegLodPolicy.KEY_FAR_TIER_END] = maxf(_impostor_reach_m(),
		float(s.get("auto_visibility_end_m", 0.0)))
	return s


# ==================== VEGETATION GROWTH ====================

## The growth-year right now: whole years tick with the calendar, the fraction
## follows the growing season (VegGrowthModel.growth_year).
func _growth_year_now() -> float:
	if _main == null:
		return VegGrowthModel.BASE_YEAR
	var y: Variant = _main.get("year")
	var doy: Variant = _main.get("day_of_year")
	var hour: Variant = _main.get("day_time")
	if y == null or doy == null:
		return VegGrowthModel.BASE_YEAR
	return VegGrowthModel.growth_year(int(y),
		float(doy) + (float(hour) / 24.0 if hour != null else 0.0), _lat)


## Site epoch the `mixed` / `young` forest-age profiles count from. Stamped once
## per map (and saved) the first time one of those profiles is in use; the
## default `mature` profile is stationary and never reads it.
func _growth_epoch_y() -> float:
	if _vegetation_layer == null:
		return VegGrowthModel.BASE_YEAR
	if is_nan(_vegetation_layer.growth_epoch_y):
		if VegetationGrowth.forest_age_profile(_veg_style) == VegetationGrowth.FOREST_AGE_MATURE:
			return VegGrowthModel.BASE_YEAR
		_vegetation_layer.growth_epoch_y = _growth_year_now()
		_vegetation_layer.save(_lat, _lon)
	return _vegetation_layer.growth_epoch_y


## Settings for CPU-side growth queries (food yield, readouts, stamping): the
## span keys off the style + what year it is. NOT for the render path — see the
## cache note in _auto_veg_runtime_settings.
func _growth_style() -> Dictionary:
	var s := {
		VegetationGrowth.KEY_NOW: _growth_year_now(),
		VegetationGrowth.KEY_EPOCH: _growth_epoch_y(),
		VegetationGrowth.KEY_FROZEN: not _growth_any_enabled(),
		"forest_age": str(_veg_style.get("forest_age",
			VegetationGrowth.FOREST_AGE_MATURE)),
	}
	for k in _veg_style:
		var ks := str(k)
		if ks.ends_with("_growth_years") or ks.ends_with("_growth_days") \
				or ks.ends_with("_lifespan_years"):
			s[ks] = _veg_style[k]
	return s


## Cheap per-frame check (reads _veg_style directly, no dict build).
func _growth_any_enabled() -> bool:
	if _main != null and _main.get("plant_growth_enabled") == false:
		return false
	for sp in VegetationLayer.ALL_SPECIES:
		if float(_veg_style.get("%s_growth_years" % sp, 0.0)) > 0.0:
			return true
	return false


## Tell the vegetation shaders what year it is. This is ALL that happens as time
## passes: no transform is rewritten and nothing is rebuilt. Change-gated, so a
## paused clock costs one float compare per frame.
func _push_growth_year() -> void:
	var frozen := not _growth_any_enabled()
	var now := _growth_year_now()
	if frozen == _growth_frozen_pushed and not is_nan(_growth_year_pushed) \
			and absf(now - _growth_year_pushed) < 1.0e-5:
		return
	var tree := get_tree()
	if tree == null:
		return
	var env := tree.root.get_node_or_null("VegetationEnvironmentSync")
	if env == null or not env.has_method("set_growth"):
		return
	env.call("set_growth", now - VegGrowthModel.BASE_YEAR, frozen)
	_growth_year_pushed = now
	_growth_frozen_pushed = frozen


## F-054 slice 5a: tell the vegetation shaders which food trees show fruit. The
## day of year is the main clock's `day_of_year` (the same read as
## _growth_year_now and the food forest's own ResourceFlowEngine._sim_doy). The
## crop held and the year's fruit are summed per dominant species over the
## graph's food-forest plant nodes (no vegetation instance is walked). Separate
## from _push_growth_year: that one returns early on a still growth year. The
## graph walk is throttled to twice a second; a push happens only when the day
## or a species' held share (1 % steps) changed.
func _push_fruit_uniforms() -> void:
	if _main == null:
		return
	var doy_v: Variant = _main.get("day_of_year")
	if doy_v == null:
		return
	var doy := int(doy_v)
	var now_ms := Time.get_ticks_msec()
	if _fruit_sig_pushed != "-" and now_ms - _fruit_walk_msec < 500 \
			and _fruit_sig_pushed.begins_with("%d|" % doy):
		return
	_fruit_walk_msec = now_ms
	var sums: Dictionary = {}
	var graph := _find_system_graph_view()
	var model: Variant = graph.get("model") if graph != null else null
	if model != null and model.get("items") is Array:
		for it in model.get("items"):
			if not (it is Dictionary) or str((it as Dictionary).get("type", "")) != "plant":
				continue
			var sp: Dictionary = (it as Dictionary).get("specs", {}) as Dictionary
			if not bool(sp.get("food_forest", false)):
				continue
			var dom := str(sp.get("food_dominant", ""))
			if dom.is_empty():
				continue
			var e: Dictionary = sums.get(dom, {"held": 0.0, "kg": 0.0}) as Dictionary
			e["held"] = float(e["held"]) + maxf(float(sp.get("crop_held_kg", 0.0)), 0.0)
			e["kg"] = float(e["kg"]) + maxf(float(sp.get("food_kg_per_year", 0.0)), 0.0)
			sums[dom] = e
	var keys := sums.keys()
	keys.sort()
	var sig := "%d|" % doy
	for k in keys:
		var e2: Dictionary = sums[k]
		var kg := float(e2["kg"])
		var ratio := 1.0 if kg <= 0.0 else clampf(float(e2["held"]) / kg, 0.0, 1.0)
		sig += "%s:%d:%d;" % [str(k), roundi(ratio * 100.0), int(kg > 0.0)]
	if sig == _fruit_sig_pushed:
		return
	var tree := get_tree()
	if tree == null:
		return
	var env := tree.root.get_node_or_null("VegetationEnvironmentSync")
	if env == null or not env.has_method("set_fruit"):
		return
	env.call("set_fruit", doy, sums)
	_fruit_sig_pushed = sig


## Upgrade painted records to calendar birth years right after the manual layer
## loads (legacy files carry `birth_h` on a dead per-session clock, or nothing).
## Not saved here — the next ordinary save persists it, so merely LOADING a map
## never rewrites the player's vegetation file.
func _growth_migrate_manual() -> void:
	if _vegetation_layer == null:
		return
	var st := _growth_style()
	var n := VegetationGrowth.migrate_records(_vegetation_layer.bulk, st,
		float(st[VegetationGrowth.KEY_NOW]))
	if n > 0:
		print("TerrainLoader: migrated %d painted plant(s) to calendar birth years" % n)


# ==================== CLIMELAPSE BAKE / PLAYBACK ====================

func _ensure_climelapse_capture() -> void:
	if is_instance_valid(_climelapse_capture) and not (_climelapse_capture is SiteFilmCapture):
		return
	if is_instance_valid(_climelapse_capture):
		_climelapse_capture.queue_free()
	_climelapse_capture = ClimelapseCapture.new()
	_climelapse_capture.name = "ClimelapseCapture"
	add_child(_climelapse_capture)
	_climelapse_capture.capture_progress.connect(_on_climelapse_progress)
	_climelapse_capture.capture_complete.connect(_on_climelapse_capture_complete)


## Export a video. `opts` is a ClimelapseExportOptions dictionary (range,
## speed, size, fps, folder + file name, render settings). The camera follows
## the timeline keyframes when there are any; with none it stays locked on the
## current view. (The drone used to make up a sweep of its own with no keys —
## a half-orbit pan nobody asked for; with no keys the shot is now still.)
func start_climelapse_export_with(opts: Dictionary) -> bool:
	if str(opts.get("preset", "")) == SiteFilm.PRESET:
		return start_site_film(opts)
	var o := resolve_climelapse_zoom(ClimelapseExportOptions.normalize(opts))
	if str(o.get("folder", "")).is_empty():
		return _refuse_export("No output folder chosen.")
	if float(o["end_abs"]) <= float(o["start_abs"]):
		return _refuse_export("Export range is empty — the end time must be after the start.")
	var tree := get_tree()
	if tree == null:
		return _refuse_export("No scene tree.")
	stop_climelapse_preview()
	var rig := ClimelapseCameraRig.snapshot_from_tree(tree)
	if not rig.is_valid():
		return _refuse_export("No active 3D camera — switch to player or drone view first.")
	var keys := climelapse_keys()
	if not keys.is_empty():
		rig.keys = keys.duplicate_keys()
		rig.mode = "keys"
		rig.key_timing = ClimelapseExportOptions.key_timing(o, rig.keys)

	_export_render_start = float(o["start_abs"])
	_export_render_end = float(o["end_abs"])
	_export_time_scale = float(o["hours_per_second"])
	_export_mp4_path = ClimelapseExportOptions.output_path(o)
	_export_camera = rig
	_export_fps = int(o["fps"])
	_export_pending = true
	_export_status_message = ""
	_export_last_result = ""

	if _main != null and _main.has_method("set_absolute_hours"):
		_main.call("set_absolute_hours", _export_render_start)

	_ensure_climelapse_capture()
	_climelapse_capture.start_capture(self, o, rig)
	climelapse_state_changed.emit()
	return true


## The site report film (core/sitefilm/): a preset of the video export. Same progress, preview,
## cancel and finish as any export.
func start_site_film(opts: Dictionary) -> bool:
	var o := ClimelapseExportOptions.normalize(opts)
	if str(o.get("folder", "")).is_empty():
		return _refuse_export("No output folder chosen.")
	stop_climelapse_preview()
	var rig := ClimelapseCameraRig.snapshot_from_tree(get_tree())
	if not rig.is_valid():
		return _refuse_export("No active 3D camera — switch to player or drone view first.")
	_export_mp4_path = ClimelapseExportOptions.output_path(o)
	_export_camera = rig
	_export_fps = int(o["fps"])
	_export_pending = true
	_export_status_message = ""
	_export_last_result = ""
	if is_instance_valid(_climelapse_capture):
		_climelapse_capture.queue_free()
	_climelapse_capture = SiteFilmCapture.new()
	_climelapse_capture.name = "SiteFilmCapture"
	add_child(_climelapse_capture)
	_climelapse_capture.capture_progress.connect(_on_climelapse_progress)
	_climelapse_capture.capture_complete.connect(_on_climelapse_capture_complete)
	_climelapse_capture.start_capture(self, o, rig)
	climelapse_state_changed.emit()
	return true


## A video that opens with the zoom from the globe arrives in daylight (or at
## the hour asked for): its range moves to start then, keeping its length.
func resolve_climelapse_zoom(o: Dictionary) -> Dictionary:
	return ClimelapseZoom.resolve(o, ClimelapseZoomStage.sun_altitude_fn(_main))


## Older entry point (range + world speed + full path), kept for scripts.
func start_climelapse_export(start_abs: float, end_abs: float, time_scale: float, output_mp4: String, fps: int = 30) -> bool:
	if output_mp4.is_empty():
		return _refuse_export("No output path chosen.")
	var o := ClimelapseExportOptions.load_prefs()
	o["start_abs"] = start_abs
	o["end_abs"] = end_abs
	o["hours_per_second"] = time_scale
	o["fps"] = fps
	o["folder"] = output_mp4.replace("\\", "/").get_base_dir()
	o["file_name"] = output_mp4.get_file()
	return start_climelapse_export_with(o)


func _refuse_export(reason: String) -> bool:
	_export_pending = false
	_export_status_message = reason
	_export_last_result = "fail"
	push_warning("Climelapse export: %s" % reason)
	climelapse_state_changed.emit()
	return false


# --- camera keyframes ---------------------------------------------------------

func _clim_keys_path() -> String:
	return WorldPaths.site_file("climelapse_keys", _lat, _lon)


func climelapse_keys() -> ClimelapseKeyframes:
	if _clim_keys == null:
		_clim_keys = ClimelapseKeyframes.load_json(_clim_keys_path())
	return _clim_keys


func _save_climelapse_keys() -> void:
	var keys := climelapse_keys()
	var path := _clim_keys_path()
	if keys.is_empty():
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	else:
		keys.save_json(path)
	climelapse_state_changed.emit()


# --- real cameras (F-052) -----------------------------------------------------

func _real_cams_path() -> String:
	return RealCameraStore.path_for_site(_lat, _lon)


## The world's real cameras: {version, active_id, cameras: [record, ...]}. The
## live document (edit it, then save_real_cameras()).
func real_cameras_doc() -> Dictionary:
	if not _real_cams_loaded:
		_real_cams_doc = RealCameraStore.load_from(_real_cams_path())
		_real_cams_loaded = true
	return _real_cams_doc


func save_real_cameras() -> bool:
	return RealCameraStore.save_to(_real_cams_path(), real_cameras_doc())


func _active_camera() -> Camera3D:
	var tree := get_tree()
	if tree == null or tree.root.get_viewport() == null:
		return null
	return tree.root.get_viewport().get_camera_3d()


## Key the current view at absolute hour `t` (replaces a key already at that
## moment). Returns the key's index, or -1 without a camera.
func set_climelapse_key_at(t: float) -> int:
	var cam := _active_camera()
	if cam == null:
		push_warning("Climelapse keyframe: no active Camera3D.")
		return -1
	var i := climelapse_keys().set_key(t, cam.global_transform, cam.fov)
	_save_climelapse_keys()
	return i


func move_climelapse_key(i: int, t: float) -> int:
	var j := climelapse_keys().move_key(i, t)
	_save_climelapse_keys()
	return j


## Give key i the current view, keeping its time.
func repose_climelapse_key(i: int) -> void:
	var cam := _active_camera()
	if cam == null:
		return
	climelapse_keys().repose_key(i, cam.global_transform, cam.fov)
	_save_climelapse_keys()


func remove_climelapse_key(i: int) -> void:
	climelapse_keys().remove_key(i)
	_save_climelapse_keys()


## Set key i's pose (the camera-path editor). `save` false while a gizmo drag
## is under way; the release saves.
func set_climelapse_key_pose(i: int, pos: Vector3, yaw: float, pitch: float, fov: float, save: bool = true) -> void:
	climelapse_keys().set_pose(i, pos, yaw, pitch, fov)
	if save:
		_save_climelapse_keys()


## Put the keys back as they were (the editor's Revert).
func restore_climelapse_keys(kf: ClimelapseKeyframes) -> void:
	if kf == null:
		return
	_clim_keys = kf.duplicate_keys()
	_save_climelapse_keys()


## The camera-path editor: the keyframes drawn as a path in the world with
## each one's view, a gizmo for pan / tilt / position, and the numbers.
## `key_index` -1 = the key nearest the playhead. `opts` = the export's
## options for its Preview (empty = the remembered ones).
func open_climelapse_path_editor(key_index: int = -1, opts: Dictionary = {}) -> bool:
	if is_climelapse_exporting():
		return false
	stop_climelapse_preview()
	if not is_instance_valid(_clim_path_editor):
		if _main == null:
			return false
		var ui_layer := _main.get_node_or_null("UILayer")
		if ui_layer == null:
			return false
		_clim_path_editor = PanelContainer.new()
		_clim_path_editor.name = "ClimelapsePathEditor"
		_clim_path_editor.set_script(load("res://scenes/ui/climelapse_path_editor.gd"))
		ui_layer.add_child(_clim_path_editor)
		_clim_path_editor.call("bind_loader", self)
	return bool(_clim_path_editor.call("open", key_index, opts))


func is_climelapse_path_editing() -> bool:
	return is_instance_valid(_clim_path_editor) and bool(_clim_path_editor.call("is_open"))


func close_climelapse_path_editor() -> void:
	if is_instance_valid(_clim_path_editor):
		_clim_path_editor.call("close")


func set_climelapse_keys_smooth(on: bool) -> void:
	climelapse_keys().smooth = on
	_save_climelapse_keys()


## 📍: key the current view at the playhead.
func add_climelapse_path_waypoint() -> bool:
	var t := float(_main.call("get_absolute_hours")) if _main != null and _main.has_method("get_absolute_hours") else 0.0
	return set_climelapse_key_at(t) >= 0


func clear_climelapse_path() -> void:
	climelapse_keys().clear()
	_save_climelapse_keys()


func get_climelapse_path_count() -> int:
	return climelapse_keys().size()


# --- preview ------------------------------------------------------------------

## Play the shot in the game window before exporting: the clock walks the range
## at the export's speed in real time and the camera follows the keyframes.
## `from_abs` NAN = the range start. Esc or stop_climelapse_preview ends it.
func start_climelapse_preview(opts: Dictionary, from_abs: float = NAN, paused: bool = false) -> bool:
	if is_climelapse_exporting():
		return false
	stop_climelapse_preview()
	var rig := ClimelapseCameraRig.snapshot_from_tree(get_tree())
	if not rig.is_valid():
		return false
	var keys := climelapse_keys()
	var o := resolve_climelapse_zoom(ClimelapseExportOptions.normalize(opts))
	if not keys.is_empty():
		rig.keys = keys.duplicate_keys()
		rig.mode = "keys"
		rig.key_timing = ClimelapseExportOptions.key_timing(o, rig.keys)
	_clim_preview = ClimelapsePreview.new()
	_clim_preview.name = "ClimelapsePreview"
	add_child(_clim_preview)
	_clim_preview.finished.connect(func() -> void:
		_clim_preview = null
		climelapse_state_changed.emit())
	var real_rec: Dictionary = {}
	if not str(o.get("real_camera_id", "")).is_empty():
		real_rec = RealCameraStore.find(real_cameras_doc(), str(o["real_camera_id"])).duplicate(true)
	var ok := _clim_preview.begin(_main, o, rig, from_abs, paused, real_rec)
	if not ok:
		_clim_preview.queue_free()
		_clim_preview = null
	climelapse_state_changed.emit()
	return ok


func stop_climelapse_preview() -> void:
	if is_instance_valid(_clim_preview):
		_clim_preview.end()
	_clim_preview = null


func is_climelapse_previewing() -> bool:
	return is_instance_valid(_clim_preview) and _clim_preview.is_running()


func get_climelapse_preview_hours() -> float:
	return _clim_preview.current_hours() if is_climelapse_previewing() else NAN


func get_climelapse_export_preview_texture() -> Texture2D:
	return _climelapse_capture.get_preview_texture() if _climelapse_capture != null else null


func cancel_climelapse_render() -> void:
	if _climelapse_capture != null and _climelapse_capture.is_active():
		_climelapse_capture.cancel()
	_export_pending = false
	_export_mp4_path = ""
	_export_camera = null
	_export_status_message = "Render cancelled."
	climelapse_state_changed.emit()


func is_climelapse_exporting() -> bool:
	return _climelapse_capture != null and _climelapse_capture.is_active()


var _export_status_message := ""
var _export_cull_saved: Array = []
## Result of the LAST finished export: "" while none has run, else "ok"/"fail".
var _export_last_result := ""


## Live export state for the timeline's progress dialog:
## {active, phase ("capture"/"encode"), done, total, progress, message, result}.
func get_climelapse_export_stats() -> Dictionary:
	var active := is_climelapse_exporting()
	return {
		"active": active,
		"phase": _climelapse_capture.get_phase() if active else "",
		"done": _climelapse_capture.get_frames_done() if _climelapse_capture != null else 0,
		"total": _climelapse_capture.get_frames_total() if _climelapse_capture != null else 0,
		"progress": _climelapse_capture.get_progress() if active else -1.0,
		"message": _export_status_message,
		"result": _export_last_result,
	}


func is_climelapse_rendering() -> bool:
	return is_climelapse_exporting()


func get_climelapse_progress() -> float:
	if is_climelapse_exporting():
		return _climelapse_capture.get_progress()
	return -1.0


## A pair of absolute hours is a PackedFloat64Array, never a Vector2: its
## float32 components hold ~1.8e7 h only to the nearest 2 h.
func get_climelapse_range_abs() -> PackedFloat64Array:
	return PackedFloat64Array([_export_render_start, _export_render_end])


func _on_climelapse_progress(_frac: float) -> void:
	climelapse_state_changed.emit()


func _on_climelapse_capture_complete(success: bool, path: String, message: String) -> void:
	_export_pending = false
	_export_mp4_path = ""
	_export_camera = null
	_export_status_message = message
	_export_last_result = "ok" if success else "fail"
	if success:
		print("Climelapse export: %s" % message)
	else:
		push_warning("Climelapse export: %s" % message)
	climelapse_state_changed.emit()


## Tighten draw distance + enable frustum-only scale updates for MP4 capture.
func begin_climelapse_export_cull(export_cam: Camera3D) -> void:
	_export_cull_saved.clear()
	if export_cam == null or _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	var end_m := _export_visibility_end_m(export_cam)
	for root_name in ["Vegetation", "AutoVegetation"]:
		var veg_root := terrain.get_node_or_null(root_name)
		if veg_root != null:
			_save_tighten_visibility(veg_root, end_m)


func end_climelapse_export_cull() -> void:
	for item in _export_cull_saved:
		if not (item is Dictionary):
			continue
		var node: Variant = (item as Dictionary).get("node")
		# Validity first: a vegetation rebuild during the export frees batches,
		# and `is` on a freed instance is a runtime error.
		if is_instance_valid(node) and node is MultiMeshInstance3D:
			var mi := node as MultiMeshInstance3D
			mi.visibility_range_begin = float((item as Dictionary).get("begin", 0.0))
			mi.visibility_range_end = float((item as Dictionary).get("end", 0.0))
	_export_cull_saved.clear()


func _export_visibility_end_m(cam: Camera3D) -> float:
	var half_fov := deg_to_rad(cam.fov * 0.5)
	var reach := cam.far * tan(half_fov) * 1.4
	return clampf(reach, 150.0, minf(cam.far, 2800.0))


func _save_tighten_visibility(node: Node, end_m: float) -> void:
	if node is MultiMeshInstance3D:
		var mi := node as MultiMeshInstance3D
		_export_cull_saved.append({
			"node": mi,
			"begin": mi.visibility_range_begin,
			"end": mi.visibility_range_end,
		})
		var prev_end := mi.visibility_range_end
		if prev_end <= 0.0:
			mi.visibility_range_end = end_m
		else:
			mi.visibility_range_end = minf(prev_end, end_m)
	for child in node.get_children():
		_save_tighten_visibility(child, end_m)



## Building / water / road polygons the generator must avoid scattering onto.
func _auto_veg_exclusions() -> Array:
	var building_m := float(_veg_style.get("building_exclusion_m", 0.0))
	var road_m := float(_veg_style.get("road_exclusion_m", 0.0))
	var water_m := float(_veg_style.get("water_exclusion_m", 0.0))
	var building_on := bool(_veg_style.get("building_exclusion_enabled", true))
	var road_on := bool(_veg_style.get("road_exclusion_enabled", true))
	var roads: Array = _osm_vectors.get("roads", []) as Array
	return VegExclusionBuilder.build_all(_buildings_data, roads, _water_data,
		building_m, road_m, water_m, building_on, road_on)


func _apply_auto_veg_edits() -> void:
	if _auto_veg_edits != null and _auto_veg_layer != null:
		_auto_veg_edits.apply_to_layer(_auto_veg_layer)


## Persist a cleared zone and remove matching auto-veg instances immediately.
func clear_auto_vegetation_in_polygon(poly: PackedVector2Array) -> int:
	if poly.size() < 3:
		return 0
	if _auto_veg_edits == null:
		_auto_veg_edits = AutoVegetationEdits.create_empty()
	_auto_veg_edits.add_cleared_polygon(poly)
	_auto_veg_edits.save(_lat, _lon)
	var removed := 0
	if _auto_veg_layer != null and _auto_veg_generated:
		removed = _auto_veg_layer.remove_in_polygon(poly)
		_rebuild_auto_vegetation()
	return removed


func apply_auto_vegetation_patch(poly: PackedVector2Array, params: Dictionary,
		bulk_only: bool = false) -> int:
	if poly.size() < 3:
		return 0
	if _auto_veg_edits == null:
		_auto_veg_edits = AutoVegetationEdits.create_empty()
	_auto_veg_edits.add_patch(poly, params)
	_auto_veg_edits.save(_lat, _lon)
	var n := 0
	if _auto_veg_layer != null and _auto_veg_generated:
		n = _auto_veg_layer.apply_patch_in_polygon(poly, params, bulk_only)
		_rebuild_auto_vegetation()
	return n


## ---------------------------------------------------------------------------
## Per-area fill (veg overhaul Phase 7)
## ---------------------------------------------------------------------------

## Fill one OSM vegetation area with a chosen species. Records the fill (keyed by
## the area's stable centroid tag, so it survives an OSM re-fetch), applies it to
## the LIVE layer immediately, and rebuilds. The same fill replays through the
## generator's FILLS phase on the next load and produces the identical forest —
## AutoVegetationGenerator.apply_fill is the one implementation, seeded per fill
## rather than from the run.
##
## `params`: {species, density, height_m, replace}. Returns {placed, removed}.
func apply_area_fill(area_idx: int, params: Dictionary) -> Dictionary:
	var out := {"placed": 0, "removed": 0, "ok": false}
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if not (polys is Array):
		return out
	var info := VegAreaPicker.area_info(polys as Array, area_idx)
	if not bool(info.get("valid", false)):
		return out
	var poly: PackedVector2Array = info.get("points", PackedVector2Array())
	var tag := str(info.get("tag", ""))
	if _auto_veg_edits == null:
		_auto_veg_edits = AutoVegetationEdits.create_empty()
	_auto_veg_edits.add_fill(tag, poly, params)
	_auto_veg_edits.save(_lat, _lon)
	if _auto_veg_layer == null or not _auto_veg_generated:
		# Nothing scattered yet (fill drawn mid-load): the record is saved and the
		# generator's FILLS phase will place it.
		out["ok"] = true
		return out
	var at := _auto_veg_edits.fill_index_for_tag(tag)
	var fill: Dictionary = _auto_veg_edits.fills[at]
	var res := AutoVegetationGenerator.apply_fill(_auto_veg_layer, fill,
		_auto_veg_biome(), VegExclusionBuilder.build_index(_auto_veg_exclusions(),
			maxf(_osm_half_extent, _half_extent)), _auto_veg_ctx())
	out["placed"] = int(res.get("placed", 0))
	out["removed"] = int(res.get("removed", 0))
	out["ok"] = true
	_rebuild_litter_mask()
	# Incremental: a fill touches a handful of 256 m chunks, so only those are
	# re-meshed. The full rebuild is kept as the fallback for the paths that
	# genuinely change everything (style/quality/ring changes).
	if not _rebuild_auto_vegetation_chunks(poly):
		_rebuild_auto_vegetation()
	return out


## Re-mesh only the chunks a polygon touches. False when the incremental path
## isn't usable (no terrain / auto veg not built / auto veg hidden), so the
## caller can fall back to the whole-layer rebuild.
func _rebuild_auto_vegetation_chunks(poly: PackedVector2Array) -> bool:
	if not _built or _auto_veg_layer == null or _main == null or poly.size() < 3:
		return false
	if not _auto_veg_generated or not _terrain_config().show_auto_vegetation:
		return false
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return false
	var keys := VegetationRuntime.chunk_keys_for_polygon(poly)
	if keys.is_empty():
		return false
	var n := AutoVegetationRuntime.rebuild_chunks(terrain, _auto_veg_layer,
		Callable(self, "_ground_height_at"), _auto_veg_runtime_settings(), keys)
	print("TerrainLoader: incremental veg rebuild — %d chunk batches over %d chunks"
		% [n, keys.size()])
	return true


## Drop an area's fill record. The trees it placed stay until the next full
## re-scatter (they are ordinary layer instances by then) unless `clear_now`,
## which strips everything inside the outline — the honest "undo the fill".
func clear_area_fill(area_idx: int, clear_now: bool = true) -> bool:
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if not (polys is Array):
		return false
	var info := VegAreaPicker.area_info(polys as Array, area_idx)
	if not bool(info.get("valid", false)) or _auto_veg_edits == null:
		return false
	var tag := str(info.get("tag", ""))
	var had := _auto_veg_edits.remove_fill_for_tag(tag)
	if clear_now:
		var poly: PackedVector2Array = info.get("points", PackedVector2Array())
		_auto_veg_edits.add_cleared_polygon(poly)
		if _auto_veg_layer != null:
			_auto_veg_layer.remove_in_polygon(poly)
	_auto_veg_edits.save(_lat, _lon)
	if _auto_veg_layer != null and _auto_veg_generated:
		_rebuild_litter_mask()
		# Clearing an area is the same shape of edit as filling it, so it takes
		# the same incremental path.
		var cleared_poly: PackedVector2Array = info.get("points", PackedVector2Array())
		if not clear_now or not _rebuild_auto_vegetation_chunks(cleared_poly):
			_rebuild_auto_vegetation()
	return had or clear_now


## The fill recorded for an area, or {} — lets the UI open showing what is
## already there instead of defaults.
func area_fill_params(area_idx: int) -> Dictionary:
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if not (polys is Array) or _auto_veg_edits == null:
		return {}
	var info := VegAreaPicker.area_info(polys as Array, area_idx)
	if not bool(info.get("valid", false)):
		return {}
	var at := _auto_veg_edits.fill_index_for_tag(str(info.get("tag", "")))
	if at < 0:
		return {}
	return (_auto_veg_edits.fills[at] as Dictionary).duplicate(true)


## The biome table the generator would use for this site, climate-gated the same
## way prepare_context gates it — so a live fill can't offer species the next
## re-scatter would refuse.
func _auto_veg_biome() -> Dictionary:
	var biome := BiomePalette.for_location(_lat)
	var bw: Variant = biome.get("weights", {})
	if bw is Dictionary:
		biome["weights"] = VegSpeciesRegistry.filter_weights_by_climate(
			bw as Dictionary, _lat, _site_winter_min_c())
	return biome


func _rebuild_auto_vegetation() -> void:
	if not _built or _auto_veg_layer == null or _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	if not _terrain_config().show_auto_vegetation:
		AutoVegetationRuntime.clear(terrain)
		return
	# Never stomp an in-flight async rebuild (they'd both mutate the same
	# MultiMesh children across frames → native crash); let the async one re-run.
	if _auto_rebuild_active:
		_auto_rebuild_dirty = true
		return
	var settings := _auto_veg_runtime_settings()
	_note_impostor_reach_built()
	var exclusions := _auto_veg_exclusions()
	_ensure_sward()
	AutoVegetationRuntime.rebuild(terrain, _auto_veg_layer,
		Callable(self, "_ground_height_at"), settings, exclusions)



## Frame-chunked variant of _rebuild_auto_vegetation for the initial load, so the
## whole vegetation layer doesn't upload to the GPU on a single frame.
func _rebuild_auto_vegetation_async() -> void:
	if not _built or _auto_veg_layer == null or _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	if not _terrain_config().show_auto_vegetation:
		AutoVegetationRuntime.clear(terrain)
		return
	if _auto_rebuild_active:
		_auto_rebuild_dirty = true
		return
	_auto_rebuild_active = true
	var settings := _auto_veg_runtime_settings()
	_note_impostor_reach_built()
	var exclusions := _auto_veg_exclusions()
	_ensure_sward()
	await AutoVegetationRuntime.rebuild_async(terrain, _auto_veg_layer,
		Callable(self, "_ground_height_at"), settings, exclusions)
	_auto_rebuild_active = false
	_apply_vegetation_visibility()
	_rebuild_deadwood(settings)
	_refresh_lens_after_veg_rebuild()

	if _auto_rebuild_dirty:
		_auto_rebuild_dirty = false
		await _rebuild_auto_vegetation_async()


## Async sibling of _full_regenerate_auto_vegetation: regenerates the layer, then
## uploads to the GPU via the frame-chunked rebuild so runtime edits (e.g. "Apply
## to map") don't dump the whole vegetation set on one frame.
func _full_regenerate_auto_vegetation_async() -> void:
	if not _auto_veg_generated or _auto_veg_data.is_empty():
		await _rebuild_auto_vegetation_async()
		return
	var state := AutoVegetationGenerator.prepare_context(_auto_veg_data, _auto_veg_ctx())
	while AutoVegetationGenerator.scatter_batch(state, SCATTER_BATCH_POLYS):
		await get_tree().process_frame
		if not _built:
			return
	_auto_veg_layer = state.layer
	_auto_veg_poly_stats = state.poly_stats
	_print_auto_veg_diag(state)
	_apply_auto_veg_edits()
	_rebuild_litter_mask()
	await _rebuild_auto_vegetation_async()


## Single coalesced entry point for the "Tune look… → Apply to map" action.
## Applies BOTH the shape settings (layer + style, so the render's layer-wins
## merge stays consistent) and the style/shader/tint/density in one shot, persists
## once, and schedules exactly ONE rebuild path — instead of the old cascade where
## set_vegetation_settings + set_vegetation_style each queued their own synchronous
## manual + auto rebuilds (~4 full GPU uploads in a frame → spike / silent crash).
func apply_vegetation_look(shape: Dictionary, style: Dictionary) -> void:
	if _vegetation_layer == null:
		return
	var prev := _veg_style.duplicate(true)
	# "Apply to map" restyles EVERY tree of each type. Painted trees can carry a
	# per-instance card_settings override ("Apply to brush") that otherwise wins over
	# the global look forever (it persists to disk), so drop those overrides here so
	# the whole map adopts the new look. Per-brush trees are a paint-time choice; a
	# deliberate global apply is authoritative.
	_vegetation_layer.clear_card_overrides()
	if _auto_veg_layer != null:
		_auto_veg_layer.clear_card_overrides()
	# Phase 2: the style store is the ONE authority for shape — do not write
	# shape into the layer (that created "user deltas" out of unchanged values
	# which then shadowed every later style tune). Erase any stale layer
	# deltas for the keys this apply covers so the new style actually lands.
	_vegetation_layer.erase_settings_keys(shape.keys())
	_veg_style.merge(shape, true)
	_veg_style = VegetationStyleConfig.apply_patch(_veg_style, style)
	_vegetation_layer.save(_lat, _lon)
	VegetationStyleConfig.save_map(_lat, _lon, _veg_style)
	# Re-read the store so the side channels (_user_family_keys /
	# _species_overrides) match what was just persisted. Without this the
	# in-session render path kept the side channels from load time: a key
	# freshly edited away from defaults wasn't flagged as a user family edit,
	# so SPECS variants kept shadowing it until the NEXT session — "the map
	# only matches the preview after I restart".
	_veg_style.merge(VegStyleStore.flat_merged(_lat, _lon), true)
	VegetationCardFactory.clear_foot_cache()
	call_deferred("_rebuild_vegetation")
	if _auto_veg_generated and (_forest_params_changed(prev, _veg_style) \
			or _exclusion_buffers_loosened(prev, _veg_style)):
		call_deferred("_full_regenerate_auto_vegetation_async")
	elif _auto_veg_generated and _exclusion_buffers_changed(prev, _veg_style):
		call_deferred("_prune_auto_veg_by_exclusions")
	else:
		call_deferred("_rebuild_auto_vegetation_async")


## Overhaul v2: a reset that actually works. Deletes THIS map's veg style
## store (+ retired v2/v1 sidecars), drops the layer's settings deltas and
## every per-record card snapshot, reloads the merged style (global + defaults
## remain) and rebuilds. Painted tree positions survive.
func reset_map_veg_style() -> void:
	for path in [VegStyleStore.map_v2_path(_lat, _lon)]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	for path in VegStyleStore.legacy_style_paths(_lat, _lon):
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if _vegetation_layer != null:
		_vegetation_layer.settings = {}
		_vegetation_layer.clear_card_overrides()
		_vegetation_layer.save(_lat, _lon)
	VegStyleStore.invalidate_cache()
	_veg_style = VegetationStyleConfig.load_merged(_lat, _lon)
	VegetationCardFactory.clear_foot_cache()
	call_deferred("_rebuild_all_vegetation")
	_toast("Map vegetation style reset", ToastUI.Level.INFO)


## --- Vegetation look backups (VegLookBackup) ---------------------------------

## Snapshot this world's vegetation look (style store, painted plants, area
## edits). Returns the snapshot folder, "" on failure.
func snapshot_veg_look(label: String) -> String:
	if _vegetation_layer != null:
		_vegetation_layer.save(_lat, _lon)
	return VegLookBackup.snapshot(_lat, _lon, label)


## [{dir, label, stamp, unix}] newest first.
func veg_look_backups() -> Array:
	return VegLookBackup.list(_lat, _lon)


## Put an earlier look back and rebuild everything from it. The look as it
## stands is snapshotted first ("Before restore"), so a restore is undoable.
func restore_veg_look(dir: String) -> bool:
	snapshot_veg_look("Before restore")
	if not VegLookBackup.restore(_lat, _lon, dir):
		_toast("Could not restore that vegetation look", ToastUI.Level.WARN)
		return false
	VegStyleStore.invalidate_cache()
	_veg_style = VegetationStyleConfig.load_merged(_lat, _lon)
	if _vegetation_layer != null:
		_vegetation_layer.bulk = {}
		_vegetation_layer.hero = []
		_vegetation_layer.settings = {}
		_vegetation_layer.ensure_species_keys()
		_vegetation_layer.load_for_map(_lat, _lon)
	if _auto_veg_edits != null:
		_auto_veg_edits = AutoVegetationEdits.create_empty()
		_auto_veg_edits.load_for_map(_lat, _lon)
	VegetationCardFactory.clear_foot_cache()
	if _auto_veg_generated:
		call_deferred("_full_regenerate_auto_vegetation")
	call_deferred("_rebuild_all_vegetation")
	_toast("Vegetation look restored", ToastUI.Level.INFO)
	return true


## Nukes the GLOBAL veg style store too (every map falls back to shipped
## defaults unless it has its own per-map store). Destructive: confirmed by
## the Terrain-options dialog before calling.
func reset_all_veg_styles() -> void:
	VegetationStyleConfig.clear_global()
	reset_map_veg_style()
	_toast("ALL vegetation styles reset to defaults", ToastUI.Level.WARN)


func get_vegetation_style() -> Dictionary:
	return _veg_style.duplicate(true)


func set_vegetation_style(patch: Dictionary, regen_auto: bool = true, persist: bool = true) -> void:
	var prev := _veg_style.duplicate(true)
	if _is_tint_only_patch(patch):
		_veg_style = VegetationStyleConfig.apply_patch(_veg_style, patch)
		if persist:
			VegetationStyleConfig.save_map(_lat, _lon, _veg_style)
		apply_vegetation_tints_live({})
		return
	_veg_style = VegetationStyleConfig.apply_patch(_veg_style, patch)
	if persist:
		VegetationStyleConfig.save_map(_lat, _lon, _veg_style)
	if regen_auto and _auto_veg_generated:
		if _forest_params_changed(prev, _veg_style) or _exclusion_buffers_loosened(prev, _veg_style):
			call_deferred("_full_regenerate_auto_vegetation_async")
		elif _exclusion_buffers_changed(prev, _veg_style):
			call_deferred("_prune_auto_veg_by_exclusions")
		else:
			call_deferred("_rebuild_auto_vegetation_async")
	else:
		call_deferred("_rebuild_auto_vegetation_async")
	if _vegetation_layer != null:
		call_deferred("_rebuild_vegetation")


func _is_tint_only_patch(patch: Dictionary) -> bool:
	if patch.is_empty():
		return false
	for key in patch:
		if not (str(key).ends_with("_albedo_tint") or str(key).ends_with("_highlight_tint")):
			return false
	return true


func _exclusion_buffers_loosened(prev: Dictionary, next: Dictionary) -> bool:
	if bool(prev.get("building_exclusion_enabled", true)) and not bool(next.get("building_exclusion_enabled", true)):
		return true
	if bool(prev.get("road_exclusion_enabled", true)) and not bool(next.get("road_exclusion_enabled", true)):
		return true
	if float(next.get("building_exclusion_m", 0.0)) < float(prev.get("building_exclusion_m", 0.0)) - 0.01:
		return true
	if float(next.get("road_exclusion_m", 0.0)) < float(prev.get("road_exclusion_m", 0.0)) - 0.01:
		return true
	if float(next.get("water_exclusion_m", 0.0)) < float(prev.get("water_exclusion_m", 0.0)) - 0.01:
		return true
	return false


func _exclusion_buffers_changed(prev: Dictionary, next: Dictionary) -> bool:
	for key in ["building_exclusion_m", "road_exclusion_m", "water_exclusion_m",
			"building_exclusion_enabled", "road_exclusion_enabled"]:
		if key.ends_with("_enabled"):
			if bool(next.get(key, true)) != bool(prev.get(key, true)):
				return true
		elif absf(float(next.get(key, 0.0)) - float(prev.get(key, 0.0))) > 0.01:
			return true
	return false


## Every style key the GENERATOR reads at scatter time. A key listed here forces
## a full re-scatter when it changes; a key the generator reads but NOT listed
## here silently persists without visible effect ("Tune-look doesn't apply").
## Keep in sync with AutoVegetationGenerator.prepare_context/_scatter_* readers.
const _GENERATOR_FLOAT_KEYS: Array[String] = [
	"forest_auto_min_area_m2", "forest_trunk_spacing_m", "forest_canopy_height_m",
	"auto_density_scale", "auto_detail_radius_m", "auto_distant_density",
	"auto_max_tree_instances", "auto_max_grass_instances",
	"forest_edge_feather_m", "slope_max_deg",
	"grass_detail_radius_m", "grass_lawn_card_w",
	"grass_lawn_bulk_scale", "grass_field_bulk_scale",
	"mix_pine", "mix_deciduous", "mix_shrub",
	# v3: auto records bake scale = osm_height / resolved_height at SCATTER, so
	# an authored-height change must re-scatter or every stored scale encodes
	# the old resolved height.
	"deciduous_height_m", "pine_height_m",
]
const _GENERATOR_BOOL_KEYS: Array[String] = [
	"open_areas_exclude_trees", "scatter_lawn_field",
]


func _forest_params_changed(prev: Dictionary, next: Dictionary) -> bool:
	for key in _GENERATOR_FLOAT_KEYS:
		if absf(float(next.get(key, 0.0)) - float(prev.get(key, 0.0))) > 0.01:
			return true
	for key in _GENERATOR_BOOL_KEYS:
		if bool(next.get(key, true)) != bool(prev.get(key, true)):
			return true
	if _local_mix_changed(prev, next):
		return true
	if _osm_species_map_changed(prev, next):
		return true
	return false


## local_mix (per-species weights for the "mixed" fill) is read at scatter time
## via BiomePalette.mix_weights_from_style — same contract as osm_species_map.
func _local_mix_changed(prev: Dictionary, next: Dictionary) -> bool:
	var a: Dictionary = prev.get("local_mix", {})
	var b: Dictionary = next.get("local_mix", {})
	if a.size() != b.size():
		return true
	for k in b:
		if absf(float(a.get(k, 0.0)) - float(b.get(k, 0.0))) > 0.001:
			return true
	return false


## OSM→species bindings drive which species get scattered per polygon, so any
## change requires a full re-run of the generator (not just a rebuild).
func _osm_species_map_changed(prev: Dictionary, next: Dictionary) -> bool:
	var a: Dictionary = prev.get("osm_species_map", {})
	var b: Dictionary = next.get("osm_species_map", {})
	if a.size() != b.size():
		return true
	for k in b:
		if str(a.get(k, "auto")) != str(b.get(k, "auto")):
			return true
	for k in a:
		if not b.has(k):
			return true
	return false


func _full_regenerate_auto_vegetation() -> void:
	if not _auto_veg_generated or _auto_veg_data.is_empty():
		_rebuild_auto_vegetation()
		return
	var state := AutoVegetationGenerator.prepare_context(_auto_veg_data, _auto_veg_ctx())
	while AutoVegetationGenerator.scatter_batch(state, SCATTER_BATCH_POLYS):
		await get_tree().process_frame
		if not _built:
			return
	_auto_veg_layer = state.layer
	_auto_veg_poly_stats = state.poly_stats
	_print_auto_veg_diag(state)
	_apply_auto_veg_edits()
	_rebuild_litter_mask()
	_rebuild_auto_vegetation()


func _prune_auto_veg_by_exclusions() -> void:
	if _auto_veg_layer == null:
		return
	var excl := _auto_veg_exclusions()
	if excl.is_empty():
		_rebuild_auto_vegetation()
		return
	_prune_layer_by_exclusions(_auto_veg_layer, excl)
	_rebuild_auto_vegetation()


static func _prune_layer_by_exclusions(layer: AutoVegetationLayer, exclusions: Array) -> void:
	for slot in layer.bulk.keys():
		var kept: Array = []
		for item in layer.bulk.get(slot, []):
			if not (item is Dictionary):
				continue
			var d: Dictionary = item
			var pt := Vector2(float(d.get("x", 0.0)), float(d.get("z", 0.0)))
			if not VegExclusionBuilder.point_excluded(pt, exclusions):
				kept.append(d)
		layer.bulk[slot] = kept
	var hero_kept: Array = []
	for item in layer.hero:
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var pt := Vector2(float(d.get("x", 0.0)), float(d.get("z", 0.0)))
		if not VegExclusionBuilder.point_excluded(pt, exclusions):
			hero_kept.append(d)
	layer.hero = hero_kept


func _clear_auto_vegetation() -> void:
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain != null:
		AutoVegetationRuntime.clear(terrain)


## Re-sample all vegetation (manual + auto) against the current hi-res footing grid.
func reground_all_vegetation() -> void:
	_reground_vegetation()
	if _auto_veg_generated:
		_reground_auto_vegetation()


func _reground_auto_vegetation() -> void:
	if _auto_veg_layer == null or _main == null:
		return
	for item in _auto_veg_layer.hero:
		if item is Dictionary:
			var d: Dictionary = item
			d["ground_y"] = _ground_height_at(float(d.get("x", 0.0)), float(d.get("z", 0.0)))
	_rebuild_auto_vegetation()


func set_show_auto_vegetation(on: bool) -> void:
	_save_terrain_config_value("show_auto_vegetation", on)
	if not _built:
		return
	if not on:
		_auto_veg_generated = false
		_clear_auto_vegetation()
	elif not _auto_veg_data.is_empty():
		_queue_auto_veg_generate(false)
	else:
		_request_auto_vegetation()


func populate_vegetation(poly: PackedVector2Array, params: Dictionary) -> int:
	if _vegetation_layer == null or poly.size() < 3:
		return 0
	_vegetation_layer.ensure_species_keys()
	if VegetationPaint.polygon_area(poly) < 4.0:
		return 0
	if params.get("mix") is Dictionary and not (params["mix"] as Dictionary).is_empty():
		return _populate_mix(poly, params["mix"] as Dictionary, params)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(params.get("seed", 1337)) ^ int(_lat * 10000.0) ^ int(_lon * 10000.0)
	var preset: int = int(params.get("preset", VegetationPaint.Preset.SHRUB))
	var preset_enum := preset as VegetationPaint.Preset
	var spacing := maxf(float(params.get("spacing_m", VegetationPaint.default_spacing_for_preset(preset_enum))), 0.35)
	var scale_min := float(params.get("scale_min", 0.85))
	var scale_max := float(params.get("scale_max", 1.25))
	if preset_enum == VegetationPaint.Preset.GRASS_LAWN or preset_enum == VegetationPaint.Preset.GRASS_FIELD:
		scale_min = float(params.get("scale_min", 0.75))
		scale_max = float(params.get("scale_max", 1.15))
	var existing := _vegetation_layer.all_placement_points()
	var area := VegetationPaint.polygon_area(poly)
	var fill_cap := VegetationPaint.fill_cap_for_preset(preset_enum)
	var cap := mini(_vegetation_layer.remaining_bulk_capacity(), fill_cap)
	if cap <= 0:
		return 0
	var spots: Array[Dictionary]
	if preset_enum == VegetationPaint.Preset.GRASS_LAWN:
		var mat_w := float(_veg_style.get("grass_lawn_card_w", 0.45))
		var est := VegetationPaint.estimate_square_fill_count(poly, mat_w, fill_cap)
		cap = mini(cap, est)
		spots = VegetationPaint.square_grid_fill(poly, mat_w, existing, cap)
		scale_min = 1.0
		scale_max = 1.0
	else:
		var est_slots := int(area / (spacing * spacing * 0.866)) + 8
		cap = mini(mini(est_slots, fill_cap), cap)
		spots = VegetationPaint.poisson_fill(poly, spacing, rng, existing, cap)
	# Optional per-brush look snapshot ("Apply to brush"): stamped onto every new
	# instance so these trees keep their custom look regardless of later map edits.
	var brush_card: Dictionary = params.get("card_settings", {}) if params.get("card_settings") is Dictionary else {}
	var forced_species := str(params.get("species", ""))
	var use_forced := not forced_species.is_empty() and VegSpeciesCatalog.is_paintable(forced_species)
	# Painted plants appear MATURE, exactly as previewed: each is stamped with a
	# birth year that puts it somewhere on its full-size plateau (seed-chosen,
	# so one brush stroke dies decades-to-centuries apart). "Plant young" stamps
	# the birth as NOW instead — a seedling that grows year on year.
	var plant_young := bool(params.get("plant_young", false))
	var growth_st := _growth_style()
	var growth_now := float(growth_st[VegetationGrowth.KEY_NOW])
	var added := 0
	for spot in spots:
		var species := forced_species if use_forced else VegetationPaint.pick_species(
			preset_enum,
			float(params.get("mix_pine", 0.3)),
			float(params.get("mix_deciduous", 0.3)),
			float(params.get("mix_shrub", 0.2)), rng,
			float(params.get("mix_grass_lawn", 0.1)),
			float(params.get("mix_grass_field", 0.1)))
		var yaw := 0.0 if preset_enum == VegetationPaint.Preset.GRASS_LAWN \
			else rng.randf() * TAU
		var scale := 1.0 if preset_enum == VegetationPaint.Preset.GRASS_LAWN \
			else lerpf(scale_min, scale_max, rng.randf())
		if _vegetation_layer.add_bulk(species, float(spot["x"]), float(spot["z"]), yaw, scale, brush_card):
			added += 1
			var rec: Dictionary = (_vegetation_layer.bulk[species] as Array).back()
			if plant_young:
				VegetationGrowth.stamp_young(rec, growth_now)
			else:
				VegetationGrowth.stamp_established(rec, species, growth_st, growth_now)
	if added > 0:
		_vegetation_layer.save(_lat, _lon)
		_rebuild_vegetation()
	return added


## Paint a MIX (VegMix): the same scatter the Tune-look preview runs, so what
## was previewed is what lands — canopy, young trees, understory — and the
## mix's site look (floor moss, trunk moss, deadwood) is raised on the map to
## the mix's values (never lowered: another mix painted earlier keeps its).
func _populate_mix(poly: PackedVector2Array, mix_in: Dictionary, params: Dictionary) -> int:
	var mix := VegMix.normalized(mix_in)
	var cap := mini(_vegetation_layer.remaining_bulk_capacity(), VegMix.MAX_SCATTER)
	if cap <= 0:
		return 0
	var c := VegetationPaint.polygon_aabb(poly)
	var seed := int(params.get("seed", 1337)) ^ int(_lat * 10000.0) ^ int(_lon * 10000.0) \
		^ int(c.position.x * 13.0) ^ int(c.position.y * 7.0)
	var items := VegMix.scatter(poly, mix, seed, {
		"density": float(params.get("density", 1.0)),
		"size_var": float(params.get("size_var", 0.25)),
		"scale": float(params.get("scale", 1.0)),
		"cap": cap,
		"existing": _vegetation_layer.all_placement_points(),
	})
	var plant_young := bool(params.get("plant_young", false))
	var growth_st := _growth_style()
	var growth_now := float(growth_st[VegetationGrowth.KEY_NOW])
	var added := 0
	for it in items:
		var d: Dictionary = it
		var sid := str(d["species"])
		if not _vegetation_layer.ensure_species_key(sid) and not _vegetation_layer.bulk.has(sid):
			continue
		if _vegetation_layer.add_bulk(sid, float(d["x"]), float(d["z"]), float(d["yaw"]),
				float(d["scale"])):
			added += 1
			var rec: Dictionary = (_vegetation_layer.bulk[sid] as Array).back()
			if plant_young:
				VegetationGrowth.stamp_young(rec, growth_now)
			else:
				VegetationGrowth.stamp_established(rec, sid, growth_st, growth_now)
	if added > 0:
		_vegetation_layer.save(_lat, _lon)
		var raise := {}
		var extras := VegMix.style_extras(mix)
		for k in extras:
			if float(extras[k]) > float(_veg_style.get(k, 0.0)) + 0.001:
				raise[k] = extras[k]
		if not raise.is_empty():
			set_vegetation_style(raise, false, true)
		else:
			_rebuild_vegetation()
	return added


## The V toolbar's paint brush (density / size_var / scale / mix), for the
## Tune-look modal to preview and hand back.
func get_veg_brush() -> Dictionary:
	if _edit_toolbar_ui != null and _edit_toolbar_ui.has_method("get_veg_brush"):
		return _edit_toolbar_ui.call("get_veg_brush")
	return {}


func set_veg_brush(b: Dictionary) -> void:
	if _edit_toolbar_ui != null and _edit_toolbar_ui.has_method("set_veg_brush"):
		_edit_toolbar_ui.call("set_veg_brush", b)


## The map's own mix (style `paint_mix`); without one, the legacy mix weights
## (mix_pine / mix_deciduous / local_mix) as a mix, shrubs as understory.
func get_paint_mix() -> Dictionary:
	var m: Variant = _veg_style.get(VegMix.KEY_STYLE, {})
	if m is Dictionary and not (m as Dictionary).is_empty():
		return VegMix.normalized(m as Dictionary)
	var w := BiomePalette.mix_weights_from_style(_veg_style)
	var shrub := float(w.get("shrub", 0.0))
	w.erase("shrub")
	if w.is_empty():
		return VegMix.preset("mixed_woodland")
	var mix := VegMix.normalized({"label": "This map's mix", "trees": w})
	if shrub > 0.0:
		mix["understory"] = {"shrub": shrub * 2.0}
	return mix


## Save the map's mix. With `apply_site_look` its floor moss / trunk moss /
## deadwood are written as the map's values too (the Tune-look Apply).
func set_paint_mix(mix: Dictionary, apply_site_look: bool = true) -> void:
	var m := VegMix.normalized(mix)
	var patch := {VegMix.KEY_STYLE: m}
	if apply_site_look:
		patch.merge(VegMix.style_extras(m), true)
	# The generated forest's "Mixed (local blend)" follows the same canopy.
	patch["local_mix"] = m["trees"]
	patch["mix_pine"] = 0.0
	patch["mix_deciduous"] = 0.0
	patch["mix_shrub"] = 0.0
	set_vegetation_style(patch, true, true)


## Drop a SINGLE bulk instance of `species` at (x, z) — the paint dock's
## single-click (no-drag) placement. Scale/yaw come from the same params as a
## scatter so a solo tree matches the brush; an optional card_settings snapshot
## ("Apply to brush") is carried through. Returns true if placed.
func place_single_vegetation(species: String, x: float, z: float, params: Dictionary = {}) -> bool:
	if _vegetation_layer == null:
		return false
	_vegetation_layer.ensure_species_keys()
	if species.is_empty() or not VegSpeciesCatalog.is_paintable(species):
		return false
	var rng := RandomNumberGenerator.new()
	rng.seed = int(params.get("seed", 1337)) ^ int(x * 131.0) ^ int(z * 977.0)
	var is_lawn := species == "grass_lawn"
	var scale_min := float(params.get("scale_min", 0.85))
	var scale_max := float(params.get("scale_max", 1.25))
	var yaw := 0.0 if is_lawn else rng.randf() * TAU
	var scale := 1.0 if is_lawn else lerpf(scale_min, scale_max, rng.randf())
	var brush_card: Dictionary = params.get("card_settings", {}) if params.get("card_settings") is Dictionary else {}
	if not _vegetation_layer.add_bulk(species, x, z, yaw, scale, brush_card):
		return false
	# Overhaul v2: single drops match the preview too — mature by default.
	# "Plant young" (dock toggle) plants a seedling to watch grow. The old
	# always-seedling single click (a 0.14× sprout) read as "my tree shrank".
	var growth_st := _growth_style()
	var placed: Dictionary = (_vegetation_layer.bulk[species] as Array).back()
	if bool(params.get("plant_young", false)):
		VegetationGrowth.stamp_young(placed, float(growth_st[VegetationGrowth.KEY_NOW]))
	else:
		VegetationGrowth.stamp_established(placed, species, growth_st,
			float(growth_st[VegetationGrowth.KEY_NOW]))
	_vegetation_layer.save(_lat, _lon)
	_rebuild_vegetation()
	return true


## A hedge along `pts` (world x, z), or round them when `closed`: one painted
## record per VegShrubBuilder.HEDGE_SECTION_M, each turned along the line.
## params.height_m / width_m under 0.1 = the hedge's own size. Returns how many
## sections were planted.
func plant_hedge(pts: PackedVector2Array, closed: bool, species: String, params: Dictionary = {}) -> int:
	if _vegetation_layer == null or not VegSpeciesCatalog.is_hedge(species):
		return 0
	_vegetation_layer.ensure_species_keys()
	var look := {}
	if float(params.get("height_m", 0.0)) >= 0.1:
		look["card_h"] = float(params["height_m"])
	if float(params.get("width_m", 0.0)) >= 0.1:
		look["card_w"] = float(params["width_m"])
	var card := {} if look.is_empty() else {VegSpeciesCatalog.KEY_INSTANCE_OVERRIDE: look}
	var growth_st := _growth_style()
	var n := 0
	for sec: Dictionary in VegHedge.sections(pts, closed):
		if not _vegetation_layer.add_bulk(species, float(sec["x"]), float(sec["z"]),
				float(sec["yaw"]), 1.0, card):
			break
		var rec: Dictionary = (_vegetation_layer.bulk[species] as Array).back()
		rec["sx"] = float(sec["sx"])
		VegetationGrowth.stamp_established(rec, species, growth_st,
			float(growth_st[VegetationGrowth.KEY_NOW]))
		n += 1
	if n > 0:
		_vegetation_layer.save(_lat, _lon)
		_rebuild_vegetation()
	return n


func clear_vegetation_in_polygon(poly: PackedVector2Array) -> void:
	if _vegetation_layer == null or poly.size() < 3:
		return
	_vegetation_layer.remove_bulk_in_polygon(poly)
	_vegetation_layer.save(_lat, _lon)
	_rebuild_vegetation()


func count_manual_bulk_in_polygon(poly: PackedVector2Array) -> int:
	if _vegetation_layer == null:
		return 0
	return _vegetation_layer.count_bulk_in_polygon(poly)


func count_all_bulk_in_polygon(poly: PackedVector2Array) -> int:
	var n := count_manual_bulk_in_polygon(poly)
	if _auto_veg_layer != null and _auto_veg_generated:
		n += _auto_veg_layer.count_bulk_in_polygon(poly)
	return n


## Replace species/mix inside a locked selection: clear bulk (manual + auto) and re-scatter.
func respecies_selection(poly: PackedVector2Array, params: Dictionary) -> int:
	if _vegetation_layer == null or poly.size() < 3:
		return 0
	var prior := count_all_bulk_in_polygon(poly)
	var area := VegetationPaint.polygon_area(poly)
	var spacing := float(params.get("spacing_m", 4.0))
	if prior > 0 and area > 4.0:
		var derived := sqrt(area / (float(prior) * 0.866))
		spacing = clampf(derived, 0.4, 16.0)
		params = params.duplicate(true)
		params["spacing_m"] = spacing
	clear_vegetation_in_polygon(poly)
	clear_auto_vegetation_in_polygon(poly)
	return populate_vegetation(poly, params)


## Frame-chunked respecies for large selections (yields between clear and scatter).
func respecies_selection_async(poly: PackedVector2Array, params: Dictionary) -> int:
	if _vegetation_layer == null or poly.size() < 3:
		return 0
	vegetation_operation_progress.emit("Preparing re-scatter…", 0.05)
	var prior := count_all_bulk_in_polygon(poly)
	var area := VegetationPaint.polygon_area(poly)
	var scatter_params := params.duplicate(true)
	var spacing := float(scatter_params.get("spacing_m", 4.0))
	if prior > 0 and area > 4.0:
		var derived := sqrt(area / (float(prior) * 0.866))
		spacing = clampf(derived, 0.4, 16.0)
		scatter_params["spacing_m"] = spacing
	vegetation_operation_progress.emit("Clearing existing vegetation…", 0.2)
	clear_vegetation_in_polygon(poly)
	clear_auto_vegetation_in_polygon(poly)
	await get_tree().process_frame
	vegetation_operation_progress.emit("Scattering new vegetation…", 0.5)
	var added := populate_vegetation(poly, scatter_params)
	vegetation_operation_progress.emit(I18n.f("Done — {added}", {"added": UiText.count(added, "instance")}), 1.0)
	return added


func apply_vegetation_tints_live(patch: Dictionary) -> void:
	if not patch.is_empty():
		_veg_style = VegetationStyleConfig.apply_patch(_veg_style, patch)
	var tree := get_tree()
	if tree == null:
		return
	var env := tree.root.get_node_or_null("VegetationEnvironmentSync")
	if env == null or not env.has_method("apply_species_tints"):
		call_deferred("_rebuild_vegetation")
		call_deferred("_rebuild_auto_vegetation")
		return
	for species in VegetationLayer.ALL_SPECIES:
		var albedo_key := "%s_albedo_tint" % species
		var hi_key := "%s_highlight_tint" % species
		var albedo: Color = _veg_style.get(albedo_key, Color.WHITE)
		var hi: Color = _veg_style.get(hi_key, Color.WHITE)
		env.call("apply_species_tints", species, albedo, hi)


func place_hero_tree(preset: String, x: float, z: float, scale: float,
		ground_y: float = NAN) -> bool:
	if _vegetation_layer == null:
		return false
	if not HeroTreeCatalog.is_installed(preset):
		_toast("That hero tree model is not installed", ToastUI.Level.WARN)
		return false
	var rng := RandomNumberGenerator.new()
	var yaw := rng.randf() * TAU
	var gy := ground_y
	if is_nan(gy):
		gy = _ground_height_at(x, z)
	if not _vegetation_layer.add_hero(preset, x, z, yaw, scale, gy):
		return false
	_vegetation_layer.save(_lat, _lon)
	call_deferred("_rebuild_vegetation")
	return true


## ---------------------------------------------------------------------------
## Per-tree Select (veg overhaul Phase 8)
## ---------------------------------------------------------------------------

## Describe the single plant nearest a world point, for the Select tool's
## readout. {} when nothing is close enough. Manual layer only — auto-scattered
## OSM vegetation is regenerated every load, so a per-instance edit there would
## not survive (clear/fill are the tools for that).
func pick_plant_at(world_xz: Vector2, radius_m: float = 6.0) -> Dictionary:
	if _vegetation_layer == null:
		return {}
	return _vegetation_layer.nearest_plant(world_xz, radius_m)


func delete_plant_at(world_xz: Vector2, radius_m: float = 6.0) -> Dictionary:
	if _vegetation_layer == null:
		return {}
	var desc := _vegetation_layer.nearest_plant(world_xz, radius_m)
	if desc.is_empty() or not _vegetation_layer.remove_plant(desc):
		return {}
	_vegetation_layer.save(_lat, _lon)
	_rebuild_vegetation()
	return desc


func scale_plant_at(world_xz: Vector2, factor: float, radius_m: float = 6.0) -> Dictionary:
	if _vegetation_layer == null:
		return {}
	var desc := _vegetation_layer.nearest_plant(world_xz, radius_m)
	if desc.is_empty() or not _vegetation_layer.scale_plant(desc, factor):
		return {}
	_vegetation_layer.save(_lat, _lon)
	_rebuild_vegetation()
	return desc


## Promote the picked bulk plant to a hero GLB tree at the same spot, sized to
## match the card it replaces. The card species picks the model, so a pine
## becomes a pine — the dock's currently-selected hero preset is irrelevant to
## a plant that is already standing there.
##
## Returns {} when nothing was picked or the plant is already a hero.
func convert_plant_to_hero_at(world_xz: Vector2, radius_m: float = 6.0) -> Dictionary:
	if _vegetation_layer == null:
		return {}
	var desc := _vegetation_layer.nearest_plant(world_xz, radius_m)
	if desc.is_empty() or str(desc.get("kind", "")) == "hero":
		return {}
	var species := str(desc.get("species", ""))
	var preset := HeroTreeCatalog.preset_for_species(species)
	# Without the hero model (a release ships none) the plant would be swapped
	# for a hero that never draws: keep the plant.
	if not HeroTreeCatalog.is_installed(preset):
		_toast("Hero tree models are not installed", ToastUI.Level.WARN)
		return {}
	# Match the apparent height of the card being replaced: its draw scale times
	# the species' nominal card height (the same table the generator sizes
	# scattered trees with), expressed as a hero user-scale.
	var card_h := float(AutoVegetationGenerator.NOMINAL_CARD_H.get(species, 8.0))
	var target_h := maxf(card_h * float(desc.get("scale", 1.0)), 0.5)
	var hero_scale := HeroTreeCatalog.user_scale_for_target_height(preset, target_h)
	var x := float(desc.get("x", 0.0))
	var z := float(desc.get("z", 0.0))
	var gy := _ground_height_at(x, z)
	var rng := RandomNumberGenerator.new()
	if not _vegetation_layer.add_hero(preset, x, z, rng.randf() * TAU, hero_scale, gy):
		return {}
	# Only remove the card AFTER the hero is placed, so a hero-cap refusal
	# leaves the plant standing rather than deleting it into nothing.
	_vegetation_layer.remove_plant(desc)
	_vegetation_layer.save(_lat, _lon)
	_rebuild_vegetation()
	return {
		"species": species, "preset": preset, "height_m": target_h,
		"x": x, "z": z,
	}


## ---------------------------------------------------------------------------
## Select across BOTH layers: hover, the species glow, per-tree looks.
##
## The painted layer and the OSM-generated forest used to be two worlds: the
## Select tool only saw painted plants, Tune look only edited whole families,
## and nothing said what species a tree was. Here one pick (VegTreePick, a ray
## through the crowns) answers for either layer, and every edit lands where
## it persists for that layer — a painted plant's record, or a pinned patch in
## the OSM edits file that a reload replays onto the regenerated scatter.
## ---------------------------------------------------------------------------

var _veg_pick := VegTreePick.new()
## Bumped by edits that change a plant's size without changing a count (the
## pick index caches heights).
var _veg_pick_rev := 0
var _veg_hover_marker: VegHoverMarker = null
var _veg_glow_species := ""
var _veg_glow_nodes: Array = []
var _veg_glow_materials: Array = []
var _veg_glow_walked_ms := 0
var _veg_nominal_cache: Dictionary = {}


func _veg_pick_sources() -> Array:
	var out: Array = []
	if _vegetation_layer != null:
		out.append({"source": "painted", "bulk": _vegetation_layer.bulk,
			"hero": _vegetation_layer.hero, "rev": _veg_pick_rev})
	if _auto_veg_layer != null and _auto_veg_generated and _terrain_config().show_auto_vegetation:
		out.append({"source": "auto", "bulk": _auto_veg_layer.bulk,
			"hero": _auto_veg_layer.hero,
			"rev": _auto_veg_layer.get_instance_id() + _veg_pick_rev})
	return out


## The species a layer slot draws as (an OSM slot can be an alias: conifer →
## pine). Painted slots ARE species ids.
func _veg_species_of(source: String, slot: String) -> String:
	if source == "auto":
		return AutoVegetationRuntime._resolve_species(slot)
	return slot


## Resolved species dims, cached per species until the look changes.
func _veg_nominal(species: String) -> Dictionary:
	if _veg_nominal_cache.has(species):
		return _veg_nominal_cache[species]
	var fam := VegSpeciesCatalog.mesh_family(species)
	var s := VegSpeciesCatalog.settings_with_variant(species, _veg_style,
		VegetationCardFactory.SPECS)
	var h := 0.0
	var crown := 0.0
	if fam == "pine" or fam == "deciduous":
		h = float(s.get("%s_height_m" % fam, 0.0))
		crown = float(s.get("%s_crown_width_m" % fam, 0.0))
	else:
		h = float(s.get("%s_card_h" % fam, 0.0))
		crown = float(s.get("%s_card_w" % fam, 0.0))
	if h <= 0.05:
		h = float(AutoVegetationGenerator.NOMINAL_CARD_H.get(species, 6.0))
	if crown <= 0.05:
		crown = clampf(h * 0.55, 0.8, 18.0)
	var out := {"height_m": h, "crown_m": crown}
	_veg_nominal_cache[species] = out
	return out


func _veg_plant_height(slot: String, rec: Dictionary) -> float:
	var hm := float(rec.get("height_m", 0.0))
	if hm > 0.1:
		return hm
	if rec.has("preset"):
		return 12.0 * float(rec.get("scale", 1.0))
	var species := AutoVegetationRuntime._resolve_species(slot) \
		if not VegSpeciesCatalog.is_paintable(slot) else slot
	return float(_veg_nominal(species)["height_m"]) * float(rec.get("scale", 1.0))


## The plant under a screen point (ray through the crowns), else {}. The
## descriptor is good until the next edit: {source: painted|auto, kind:
## bulk|hero, slot, species, index, x, z, height_m, crown_m, label, …}.
func veg_pick_at_screen(screen_pos: Vector2) -> Dictionary:
	var cam := get_viewport().get_camera_3d()
	if cam == null or _main == null:
		return {}
	var origin := cam.project_ray_origin(screen_pos)
	var dir := cam.project_ray_normal(screen_pos)
	var terrain_t := INF
	var ground: Variant = terrain_pick_ray(screen_pos)
	if ground is Vector3:
		terrain_t = origin.distance_to(ground as Vector3)
	_veg_pick.rebuild_if_changed(_veg_pick_sources(), Callable(self, "_veg_plant_height"))
	var hit := _veg_pick.pick(origin, dir, terrain_t, Callable(self, "_ground_height_at"))
	if hit.is_empty():
		return {}
	return _veg_describe(str(hit["source"]), str(hit["kind"]), str(hit["slot"]),
		int(hit["index"]), float(hit["x"]), float(hit["z"]), float(hit["h"]), float(hit["r"]))


## Nearest plant to a ground point over both layers (the click fallback when
## the ray passes between crowns).
func veg_pick_near(world_xz: Vector2, radius_m: float = 6.0) -> Dictionary:
	var best := {}
	if _vegetation_layer != null:
		var d := _vegetation_layer.nearest_plant(world_xz, radius_m)
		if not d.is_empty():
			best = d
			best["source"] = "painted"
	if _auto_veg_layer != null and _auto_veg_generated and _terrain_config().show_auto_vegetation:
		var a := _auto_veg_layer.nearest_plant(world_xz, radius_m)
		if not a.is_empty() and (best.is_empty() \
				or float(a["dist_m"]) < float(best.get("dist_m", INF))):
			best = a
			best["source"] = "auto"
	if best.is_empty():
		return {}
	var src := str(best["source"])
	var slot := str(best["species"])
	var rec: Dictionary = (_vegetation_layer.record_for(best) if src == "painted"
		else _auto_veg_layer.record_for(best))
	var h := _veg_plant_height(slot, rec)
	return _veg_describe(src, str(best.get("kind", "bulk")), slot, int(best["index"]),
		float(best["x"]), float(best["z"]), h, clampf(h * 0.28, 0.5, 9.0))


## Framing a shot (the feature tour): the first plant the segment from -> to passes
## through, {} when nothing visible stands in the way. {t, x, z, h, r, label...}.
## Plants are the pick cylinders (ground to full height, crown radius), so a
## ray under a high canopy reads as blocked: conservative on purpose. A plant
## wholly beyond the end point does not count. Nothing blocks while the
## vegetation is hidden.
func veg_block_between(from: Vector3, to: Vector3) -> Dictionary:
	var seg := to - from
	var seg_len := seg.length()
	if _veg_hidden or seg_len < 0.05 or _main == null:
		return {}
	_veg_pick.rebuild_if_changed(_veg_pick_sources(), Callable(self, "_veg_plant_height"))
	if _veg_pick.count() == 0:
		return {}
	# terrain_t = the segment's length: the picker drops plants beyond it.
	var hit := _veg_pick.pick(from, seg / seg_len, seg_len, Callable(self, "_ground_height_at"))
	if hit.is_empty() or float(hit["t"]) >= seg_len:
		return {}
	return hit


## Hide or show the vegetation WITHOUT saving the choice (a tour shot that
## cannot be framed clear of trees). `restore_vegetation_visibility` puts the
## saved preference back.
func set_vegetation_hidden_transient(hidden: bool) -> void:
	_veg_hidden = hidden
	_litter_pushed = -1.0
	_apply_vegetation_visibility()
	_push_floor_moss()


func restore_vegetation_visibility() -> void:
	var want_hidden := not bool(_terrain_config().get("show_vegetation", true))
	if _veg_hidden != want_hidden:
		set_vegetation_hidden_transient(want_hidden)


func _veg_describe(source: String, kind: String, slot: String, index: int,
		x: float, z: float, h: float, r: float) -> Dictionary:
	var species := slot if kind == "hero" else _veg_species_of(source, slot)
	var label := ""
	if kind == "hero":
		label = I18n.f("{slot} (hero model)", {"slot": slot.capitalize()})
	else:
		label = VegSpeciesCatalog.label_for(species)
	var rec: Dictionary = {}
	var layer: Variant = _vegetation_layer if source == "painted" else _auto_veg_layer
	var desc := {"source": source, "kind": kind, "slot": slot, "species": species,
		"index": index, "x": x, "z": z, "height_m": h, "crown_m": r * 2.0,
		"label": label,
		"source_label": "painted" if source == "painted" else "OSM forest"}
	if layer != null:
		rec = layer.record_for(desc)
	desc["scale"] = float(rec.get("scale", 1.0))
	var card: Variant = rec.get("card_settings", {})
	desc["custom_look"] = card is Dictionary and (card as Dictionary).has(
		VegSpeciesCatalog.KEY_INSTANCE_OVERRIDE)
	return desc


## How many plants of `species` stand in this world, both layers.
func veg_species_count(species: String) -> int:
	var n := 0
	if _vegetation_layer != null and _vegetation_layer.bulk.get(species) is Array:
		n += (_vegetation_layer.bulk[species] as Array).size()
	if _auto_veg_layer != null and _auto_veg_generated:
		for slot in _auto_veg_layer.bulk.keys():
			if _veg_species_of("auto", str(slot)) == species:
				n += (_auto_veg_layer.bulk[slot] as Array).size()
	return n


## Show the hover ring + label on one plant, and glow its whole species.
func set_veg_hover(desc: Dictionary) -> void:
	if desc.is_empty():
		clear_veg_hover()
		return
	if _veg_hover_marker == null or not is_instance_valid(_veg_hover_marker):
		var terrain := _main.get_node_or_null("Terrain") if _main != null else null
		if terrain == null:
			return
		_veg_hover_marker = VegHoverMarker.new()
		_veg_hover_marker.name = "VegHoverMarker"
		terrain.add_child(_veg_hover_marker)
	var x := float(desc["x"])
	var z := float(desc["z"])
	var gy := _ground_height_at(x, z)
	var species := str(desc["species"])
	var n := veg_species_count(species) if str(desc.get("kind", "")) != "hero" else 0
	var line2 := "%s · %.0f m" % [str(desc.get("source_label", "")), float(desc["height_m"])]
	if n > 1:
		line2 += I18n.f(" · {thousands} in this world", {"thousands": UiText.thousands(n)})
	if bool(desc.get("custom_look", false)):
		line2 += " · own look"
	_veg_hover_marker.show_at(Vector3(x, gy, z), float(desc["height_m"]),
		float(desc["crown_m"]) * 0.5, "%s\n%s" % [str(desc["label"]), line2])
	set_veg_species_glow("" if str(desc.get("kind", "")) == "hero" else species)


func clear_veg_hover() -> void:
	if _veg_hover_marker != null and is_instance_valid(_veg_hover_marker):
		_veg_hover_marker.hide_marker()
	set_veg_species_glow("")


## Light every batch of one species (material uniform `veg_hl`, see
## veg_lighting.gdshaderinc); "" turns it off. Batches carry their species
## as meta "veg_species" (VegetationRuntime / AutoVegetationRuntime); the
## glow is written on THEIR MATERIALS (shared per species look by
## VegAssetCache), never per instance — see the shader for why. The walk is
## redone at most twice a second while a species is lit, so chunks rebuilt
## under the pointer pick it up.
func set_veg_species_glow(species: String) -> void:
	var now := Time.get_ticks_msec()
	var stale := not _veg_glow_nodes.is_empty() and not is_instance_valid(_veg_glow_nodes[0])
	if species == _veg_glow_species and not stale \
			and (species.is_empty() or now - _veg_glow_walked_ms < 500):
		return
	for m in _veg_glow_materials:
		if is_instance_valid(m):
			(m as ShaderMaterial).set_shader_parameter(&"veg_hl", 0.0)
	_veg_glow_materials = []
	_veg_glow_nodes = []
	_veg_glow_species = species
	_veg_glow_walked_ms = now
	if species.is_empty() or _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null:
		return
	for root_name in ["Vegetation", AutoVegetationRuntime.ROOT_NAME]:
		var root := terrain.get_node_or_null(NodePath(root_name))
		if root == null:
			continue
		for node in root.find_children("*", "GeometryInstance3D", true, false):
			if str(node.get_meta(&"veg_species", "")) == species:
				_veg_glow_nodes.append(node)
				for m in veg_glow_materials_of(node as GeometryInstance3D):
					if not _veg_glow_materials.has(m):
						m.set_shader_parameter(&"veg_hl", 1.0)
						_veg_glow_materials.append(m)


## The vegetation ShaderMaterials a batch draws with (override, overlay and
## per-surface), those whose shader has the `veg_hl` uniform.
static func veg_glow_materials_of(gi: GeometryInstance3D) -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	var mats: Array = [gi.material_override, gi.material_overlay]
	var mesh: Mesh = null
	if gi is MeshInstance3D:
		mesh = (gi as MeshInstance3D).mesh
		for i in (gi as MeshInstance3D).get_surface_override_material_count():
			mats.append((gi as MeshInstance3D).get_surface_override_material(i))
	elif gi is MultiMeshInstance3D and (gi as MultiMeshInstance3D).multimesh != null:
		mesh = (gi as MultiMeshInstance3D).multimesh.mesh
	if mesh != null:
		for i in mesh.get_surface_count():
			mats.append(mesh.surface_get_material(i))
	for m in mats:
		var sm := m as ShaderMaterial
		if sm != null and sm.shader != null and not out.has(sm) and _shader_has_veg_hl(sm.shader):
			out.append(sm)
	return out


static var _veg_hl_shaders := {}


static func _shader_has_veg_hl(sh: Shader) -> bool:
	var key := sh.get_instance_id()
	if not _veg_hl_shaders.has(key):
		var found := false
		for u in sh.get_shader_uniform_list(true):
			if str((u as Dictionary).get("name", "")) == "veg_hl":
				found = true
				break
		_veg_hl_shaders[key] = found
	return bool(_veg_hl_shaders[key])


## The per-tree look on one plant ({} = it follows its species).
func veg_instance_look(desc: Dictionary) -> Dictionary:
	if str(desc.get("source", "")) == "auto":
		return _auto_veg_layer.instance_look(desc) if _auto_veg_layer != null else {}
	return _vegetation_layer.instance_look(desc) if _vegetation_layer != null else {}


## Give ONE plant its own look (Tune look → "This tree"). `look` holds
## unprefixed species-override keys (height_m, archetype, albedo_tint, …);
## {} returns the plant to its species. Painted: on the record. OSM: a pinned
## single-tree patch, replayed after every regeneration.
func apply_veg_instance_look(desc: Dictionary, look: Dictionary) -> bool:
	var x := float(desc.get("x", 0.0))
	var z := float(desc.get("z", 0.0))
	if str(desc.get("source", "")) == "auto":
		if _auto_veg_layer == null:
			return false
		if _auto_veg_edits == null:
			_auto_veg_edits = AutoVegetationEdits.create_empty()
		var slot := str(desc.get("slot", ""))
		var key := VegSpeciesCatalog.KEY_INSTANCE_OVERRIDE
		_auto_veg_edits.remove_tree_patches(slot, key, Vector2(x, z))
		var rec := _auto_veg_layer.record_for(desc)
		if look.is_empty():
			if rec.get("card_settings") is Dictionary:
				(rec["card_settings"] as Dictionary).erase(key)
		else:
			_auto_veg_edits.add_tree_patch(x, z, slot, {key: look})
			var card: Dictionary = rec.get("card_settings", {}) if rec.get("card_settings") is Dictionary else {}
			card = card.duplicate()
			card[key] = look.duplicate(true)
			rec["card_settings"] = card
		_auto_veg_edits.save(_lat, _lon)
		if not _rebuild_auto_vegetation_chunks(AutoVegetationEdits.tree_pin(x, z)):
			_rebuild_auto_vegetation()
		return true
	if _vegetation_layer == null or not _vegetation_layer.set_instance_look(desc, look):
		return false
	_vegetation_layer.save(_lat, _lon)
	_rebuild_vegetation()
	return true


## Every plant of `species`, in this world ("world") or every world ("all"):
## the species override at that scope, with the per-tree looks of that
## species in THIS world dropped so all of them follow. "all" also removes
## the same keys from this map's own species entry, or they would keep
## shadowing the new default right here.
func apply_veg_species_look(species: String, values: Dictionary, scope: String) -> int:
	if species.is_empty() or values.is_empty():
		return 0
	if scope == "world":
		VegStyleStore.save_species_override_map(_lat, _lon, species, values)
	else:
		VegStyleStore.save_species_override(species, values)
		VegStyleStore.remove_species_override_keys_map(_lat, _lon, species, values.keys())
	var cleared := 0
	if _vegetation_layer != null:
		cleared += _vegetation_layer.clear_species_looks(species)
		_vegetation_layer.save(_lat, _lon)
	if _auto_veg_layer != null:
		for slot in _auto_veg_layer.bulk.keys():
			if _veg_species_of("auto", str(slot)) != species:
				continue
			cleared += _auto_veg_layer.clear_species_looks(str(slot))
			if _auto_veg_edits != null:
				_auto_veg_edits.remove_tree_patches(str(slot),
					VegSpeciesCatalog.KEY_INSTANCE_OVERRIDE)
		if _auto_veg_edits != null:
			_auto_veg_edits.save(_lat, _lon)
	VegStyleStore.invalidate_cache()
	_veg_style.merge(VegStyleStore.flat_merged(_lat, _lon), true)
	_veg_nominal_cache.clear()
	_veg_pick_rev += 1
	VegetationCardFactory.clear_foot_cache()
	call_deferred("_rebuild_vegetation")
	call_deferred("_rebuild_auto_vegetation_async")
	return cleared


## Delete one plant from either layer. An OSM tree is cleared through a
## pinned clear polygon, so it stays gone after a reload.
func delete_veg_plant(desc: Dictionary) -> bool:
	if str(desc.get("source", "")) != "auto":
		return not delete_plant_at(Vector2(float(desc["x"]), float(desc["z"])), 0.5).is_empty()
	if _auto_veg_layer == null:
		return false
	var pin := AutoVegetationEdits.tree_pin(float(desc["x"]), float(desc["z"]))
	if _auto_veg_edits == null:
		_auto_veg_edits = AutoVegetationEdits.create_empty()
	_auto_veg_edits.add_cleared_polygon(pin)
	_auto_veg_edits.save(_lat, _lon)
	var n := _auto_veg_layer.remove_in_polygon(pin)
	if not _rebuild_auto_vegetation_chunks(pin):
		_rebuild_auto_vegetation()
	return n > 0


## Resize one plant from either layer (OSM: a pinned scale patch, which
## stacks with earlier resizes the way repeated [ / ] does).
func scale_veg_plant(desc: Dictionary, factor: float) -> bool:
	_veg_pick_rev += 1
	if str(desc.get("source", "")) != "auto":
		return not scale_plant_at(Vector2(float(desc["x"]), float(desc["z"])), factor, 0.5).is_empty()
	if _auto_veg_layer == null:
		return false
	var x := float(desc["x"])
	var z := float(desc["z"])
	var slot := str(desc.get("slot", ""))
	var params := {"scale_mul": factor}
	if _auto_veg_edits == null:
		_auto_veg_edits = AutoVegetationEdits.create_empty()
	_auto_veg_edits.add_tree_patch(x, z, slot, params)
	_auto_veg_edits.save(_lat, _lon)
	var live := params.duplicate()
	live["patch_species"] = slot
	var n := _auto_veg_layer.apply_patch_in_polygon(AutoVegetationEdits.tree_pin(x, z), live, true)
	if not _rebuild_auto_vegetation_chunks(AutoVegetationEdits.tree_pin(x, z)):
		_rebuild_auto_vegetation()
	return n > 0


## Move one plant to a new spot (Select tool: drag). A painted plant or hero
## keeps its record; an OSM forest tree is cleared where it stood (a pinned
## clear, so it stays gone) and planted again as a painted plant of the same
## species and size. Returns the plant's new descriptor, {} on failure.
func move_veg_plant(desc: Dictionary, x: float, z: float) -> Dictionary:
	if desc.is_empty() or _vegetation_layer == null:
		return {}
	_veg_pick_rev += 1
	if str(desc.get("source", "")) != "auto":
		var rec := _vegetation_layer.record_for(desc)
		if rec.is_empty():
			return {}
		rec["x"] = x
		rec["z"] = z
		if rec.has("ground_y"):
			rec["ground_y"] = _ground_height_at(x, z)
		_vegetation_layer.save(_lat, _lon)
		_rebuild_vegetation()
		return veg_pick_near(Vector2(x, z), 0.5)
	if _auto_veg_layer == null:
		return {}
	var species := str(desc.get("species", ""))
	if not VegSpeciesCatalog.is_paintable(species):
		return {}
	var old := _auto_veg_layer.record_for(desc)
	var card: Dictionary = old.get("card_settings", {}) if old.get("card_settings") is Dictionary else {}
	_vegetation_layer.ensure_species_keys()
	if not _vegetation_layer.add_bulk(species, x, z, float(old.get("yaw", 0.0)),
			float(old.get("scale", desc.get("scale", 1.0))), card):
		return {}
	var placed: Dictionary = (_vegetation_layer.bulk[species] as Array).back()
	var growth_st := _growth_style()
	VegetationGrowth.stamp_established(placed, species, growth_st, float(growth_st[VegetationGrowth.KEY_NOW]))
	_vegetation_layer.save(_lat, _lon)
	delete_veg_plant(desc)
	_rebuild_vegetation()
	return veg_pick_near(Vector2(x, z), 0.5)


## The Select tool's drag preview: the hover ring at a new spot.
func preview_veg_move(desc: Dictionary, x: float, z: float) -> void:
	if desc.is_empty():
		return
	var d := desc.duplicate()
	d["x"] = x
	d["z"] = z
	set_veg_hover(d)


## ---------------------------------------------------------------------------
## Detect plants from the satellite photo (VegColorDetect; the V toolbar's
## Detect tool). The SOAK scene's editor bake, available on every map.
## ---------------------------------------------------------------------------

## Longest side of the CPU copy kept of each drape for detection. A 1 km site
## patch at 3072 px is still 0.33 m a pixel — finer than any crown.
const VEG_DETECT_MAX_PX := 3072

var _veg_detect: VegColorDetect = null
var _veg_detect_sig := ""
var _veg_detect_overlay: MeshInstance3D = null
var _veg_detect_last: Dictionary = {}
var _veg_detect_last_key := 0


## The drapes as CPU images, finest first. Rebuilt only when a drape changed;
## release_veg_detect_cache() frees them when the tool is put down.
func _veg_detect_layers() -> VegColorDetect:
	var hyper_half := _hyper_half_m if _hyper_half_m > 0.0 else _hyper_half_extent()
	var layers := [
		[_site_drape, _site_half_m], [_hyper_drape, hyper_half],
		[_detail_drape, _detail_half_extent], [_drape, _half_extent],
	]
	var sig := ""
	for l in layers:
		sig += "%d:%.1f|" % [(l[0] as Object).get_instance_id() if l[0] != null else 0, float(l[1])]
	if _veg_detect != null and sig == _veg_detect_sig:
		return _veg_detect
	var d := VegColorDetect.new()
	for l in layers:
		var tex: Texture2D = l[0]
		var half := float(l[1])
		if tex == null or half <= 0.0:
			continue
		var img := tex.get_image()
		if img == null or img.is_empty():
			continue
		if img.is_compressed() and img.decompress() != OK:
			continue
		if img.get_format() != Image.FORMAT_RGB8 and img.get_format() != Image.FORMAT_RGBA8:
			img.convert(Image.FORMAT_RGBA8)
		var longest := maxi(img.get_width(), img.get_height())
		if longest > VEG_DETECT_MAX_PX:
			var k := float(VEG_DETECT_MAX_PX) / float(longest)
			img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)),
				Image.INTERPOLATE_BILINEAR)
		var bb := GeoMath.bbox_for(_lat, _lon, half)
		d.add_layer(img, half, float(bb["north"]), float(bb["south"]))
	_veg_detect = d
	_veg_detect_sig = sig
	return d


func release_veg_detect_cache() -> void:
	_veg_detect = null
	_veg_detect_sig = ""
	_veg_detect_last = {}
	clear_veg_detect_preview()


## The square the sharpest photo covers — "Whole area" for the Detect tool:
## the place where individual plants can actually be seen.
func veg_detect_whole_area() -> PackedVector2Array:
	var d := _veg_detect_layers()
	var half := d.finest_half_m() * 0.995
	if half <= 0.0:
		return PackedVector2Array()
	return PackedVector2Array([Vector2(-half, -half), Vector2(half, -half),
		Vector2(half, half), Vector2(-half, half)])


func _veg_detect_run(poly: PackedVector2Array, params: Dictionary) -> Dictionary:
	var key := hash([poly, params])
	if key == _veg_detect_last_key and not _veg_detect_last.is_empty():
		return _veg_detect_last
	var d := _veg_detect_layers()
	if not d.has_layers():
		return {}
	var p := params.duplicate()
	p["spacing_m"] = _veg_detect_spacing(params)
	var res := d.detect(poly, p)
	_veg_detect_last = res
	_veg_detect_last_key = key
	return res


## Canopy fill spacing: the planted species' crown, closed up a little (crowns
## overlap in a stand), divided by the brush density.
func _veg_detect_spacing(params: Dictionary) -> float:
	var crowns: Array = []
	var mix: Variant = params.get("mix")
	if mix is Dictionary and (mix as Dictionary).get("trees") is Dictionary:
		for sid in ((mix as Dictionary)["trees"] as Dictionary):
			crowns.append(float(_veg_nominal(str(sid))["crown_m"]))
	elif VegSpeciesCatalog.is_paintable(str(params.get("species", ""))):
		crowns.append(float(_veg_nominal(str(params["species"]))["crown_m"]))
	var c := 6.0
	if not crowns.is_empty():
		c = 0.0
		for v in crowns:
			c += float(v)
		c /= float(crowns.size())
	return clampf(c * 0.8 / maxf(float(params.get("density", 1.0)), 0.25), 1.0, 30.0)


## Classify the region and show what was found (green over the ground) without
## planting anything. Returns the stats line's numbers.
func preview_veg_detect(poly: PackedVector2Array, params: Dictionary) -> Dictionary:
	var res := _veg_detect_run(poly, params)
	if res.is_empty():
		clear_veg_detect_preview()
		return {"error": "No imagery loaded yet"}
	_draw_veg_detect_overlay(res.get("mask", {}))
	return _veg_detect_stats(res)


static func _veg_detect_stats(res: Dictionary) -> Dictionary:
	var plants: Array = res.get("plants", [])
	var canopy := 0
	for p in plants:
		if bool((p as Dictionary).get("canopy", false)):
			canopy += 1
	return {"plants": plants.size(), "canopy": canopy, "patches": int(res.get("patches", 0)),
		"green_m2": float(res.get("green_m2", 0.0)), "area_m2": float(res.get("area_m2", 0.0)),
		"cut": float(res.get("cut", NAN)), "auto": bool(res.get("auto", true)),
		"separability": float(res.get("separability", 0.0)),
		"auto_split": bool(res.get("auto_split", false)),
		"mpp": float(res.get("mpp", INF)), "cell_m": float(res.get("cell_m", 0.0))}


## Plant what detection found as PAINTED plants (editable, clearable and
## undoable like anything painted). A patch narrower than `shrub_below_m`
## becomes a shrub; the rest take the brush species / mix, sized from the
## patch (single plants) or the fill spacing (canopy). Plants are skipped on
## roads / buildings / water and where a plant already stands.
func place_detected_vegetation(poly: PackedVector2Array, params: Dictionary) -> Dictionary:
	var res := _veg_detect_run(poly, params)
	if res.is_empty() or _vegetation_layer == null:
		return {"added": 0, "error": "No imagery loaded yet"}
	_vegetation_layer.ensure_species_keys()
	var excluded := veg_point_excluded_callable()
	var existing := _veg_point_grid(3.0)
	var rng := RandomNumberGenerator.new()
	var growth_st := _growth_style()
	var growth_now := float(growth_st[VegetationGrowth.KEY_NOW])
	var forced := str(params.get("species", ""))
	var use_forced := VegSpeciesCatalog.is_paintable(forced)
	var mix: Dictionary = params["mix"] if params.get("mix") is Dictionary else {}
	var shrub_below := float(params.get("shrub_below_m", 0.0))
	var shrub_sp := _veg_detect_shrub_species(forced, mix)
	var plant_scale := clampf(float(params.get("scale", 1.0)), 0.1, 5.0)
	var size_var := clampf(float(params.get("size_var", 0.25)), 0.0, 0.5)
	var added := 0
	var skipped := 0
	var by_species := {}
	for item in res.get("plants", []):
		var pl: Dictionary = item
		var x := float(pl["x"])
		var z := float(pl["z"])
		var dm := float(pl["d_m"])
		rng.seed = hash(Vector2i(int(round(x * 10.0)), int(round(z * 10.0))))
		if bool(excluded.call(Vector2(x, z))) or _veg_point_taken(existing, x, z, maxf(0.9, dm * 0.35)):
			skipped += 1
			continue
		var species := ""
		if shrub_below > 0.0 and not bool(pl["canopy"]) and dm < shrub_below:
			species = shrub_sp
		elif use_forced:
			species = forced
		elif not mix.is_empty():
			species = BiomePalette.pick_species(mix.get("trees", {"deciduous": 1.0}), rng)
		else:
			species = "shrub"
		if not _vegetation_layer.ensure_species_key(species):
			skipped += 1
			continue
		var fam := VegSpeciesCatalog.mesh_family(species)
		var scale := 1.0
		if not fam.begins_with("grass_"):
			scale = clampf(dm / maxf(float(_veg_nominal(species)["crown_m"]), 0.3), 0.3, 2.5)
			scale *= plant_scale * (1.0 + (rng.randf() * 2.0 - 1.0) * size_var)
		if not _vegetation_layer.add_bulk(species, x, z, rng.randf() * TAU, scale):
			skipped += 1
			continue
		var rec: Dictionary = (_vegetation_layer.bulk[species] as Array).back()
		VegetationGrowth.stamp_established(rec, species, growth_st, growth_now)
		_veg_point_mark(existing, x, z)
		added += 1
		by_species[species] = int(by_species.get(species, 0)) + 1
	if added > 0:
		_vegetation_layer.save(_lat, _lon)
		_rebuild_vegetation()
	clear_veg_detect_preview()
	var out := _veg_detect_stats(res)
	out["added"] = added
	out["skipped"] = skipped
	out["by_species"] = by_species
	return out


func _veg_detect_shrub_species(forced: String, mix: Dictionary) -> String:
	if VegSpeciesCatalog.mesh_family(forced) == "shrub":
		return forced
	if mix.get("understory") is Dictionary:
		for sid in (mix["understory"] as Dictionary):
			if VegSpeciesCatalog.mesh_family(str(sid)) == "shrub" \
					and VegSpeciesCatalog.is_paintable(str(sid)):
				return str(sid)
	return "shrub"


## Every standing plant (both layers) in a coarse hash grid, for the
## "something already grows here" test.
func _veg_point_grid(cell: float) -> Dictionary:
	var g := {"cell": cell, "cells": {}}
	var pts: Array = []
	if _vegetation_layer != null:
		pts.append_array(_vegetation_layer.all_placement_points())
	if _auto_veg_layer != null and _auto_veg_generated:
		pts.append_array(_auto_veg_layer.all_points())
	for p in pts:
		_veg_point_mark(g, (p as Vector2).x, (p as Vector2).y)
	return g


static func _veg_point_mark(g: Dictionary, x: float, z: float) -> void:
	var c := float(g["cell"])
	var k := Vector2i(floori(x / c), floori(z / c))
	var cells: Dictionary = g["cells"]
	if not cells.has(k):
		cells[k] = []
	(cells[k] as Array).append(Vector2(x, z))


static func _veg_point_taken(g: Dictionary, x: float, z: float, r: float) -> bool:
	var c := float(g["cell"])
	var cells: Dictionary = g["cells"]
	var k := Vector2i(floori(x / c), floori(z / c))
	var reach := int(ceil(r / c))
	for dz in range(-reach, reach + 1):
		for dx in range(-reach, reach + 1):
			for p in cells.get(Vector2i(k.x + dx, k.y + dz), []):
				if (p as Vector2).distance_squared_to(Vector2(x, z)) < r * r:
					return true
	return false


## The detection mask laid on the ground: a terrain-following grid (one
## ground sample per vertex, so it hugs slopes) textured with the mask.
func _draw_veg_detect_overlay(mask: Dictionary) -> void:
	var img := VegColorDetect.mask_image(mask)
	if img == null or _main == null:
		clear_veg_detect_preview()
		return
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null:
		return
	if _veg_detect_overlay == null or not is_instance_valid(_veg_detect_overlay):
		_veg_detect_overlay = MeshInstance3D.new()
		_veg_detect_overlay.name = "VegDetectPreview"
		_veg_detect_overlay.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		mat.render_priority = 5
		_veg_detect_overlay.material_override = mat
		terrain.add_child(_veg_detect_overlay)
	var origin: Vector2 = mask["origin"]
	var cell := float(mask["cell"])
	var size := Vector2(float(mask["w"]), float(mask["h"])) * cell
	var segs_x := clampi(int(size.x / 4.0), 2, 96)
	var segs_z := clampi(int(size.y / 4.0), 2, 96)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for iz in segs_z:
		for ix in segs_x:
			var quad: Array = []
			for c in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]:
				var u := float(ix + (c as Vector2i).x) / float(segs_x)
				var v := float(iz + (c as Vector2i).y) / float(segs_z)
				var wx := origin.x + u * size.x
				var wz := origin.y + v * size.y
				quad.append([Vector3(wx, _ground_height_at(wx, wz) + 0.25, wz), Vector2(u, v)])
			for t in [0, 1, 2, 0, 2, 3]:
				st.set_uv(quad[t][1])
				st.add_vertex(quad[t][0])
	_veg_detect_overlay.mesh = st.commit()
	(_veg_detect_overlay.material_override as StandardMaterial3D).albedo_texture = \
		ImageTexture.create_from_image(img)
	_veg_detect_overlay.visible = true


func clear_veg_detect_preview() -> void:
	if _veg_detect_overlay != null and is_instance_valid(_veg_detect_overlay):
		_veg_detect_overlay.visible = false


func update_vegetation_highlight(poly: PackedVector2Array,
		color: Color = Color(0.2, 0.9, 0.4, 0.42), fast_preview: bool = false) -> void:
	if _main == null or poly.size() < 3:
		_clear_veg_highlight()
		return
	var poly_hash := _poly_hash(poly)
	var color_hash := int(color.r * 1000.0) + int(color.g * 1000.0) + int(color.b * 1000.0)
	# Live drag previews must rebuild every frame — hash dedup left a stuck min-radius mesh.
	if not fast_preview and poly_hash == _last_veg_poly_hash \
			and color_hash == _last_veg_highlight_color_hash \
			and _veg_highlight != null and _veg_highlight.visible:
		return
	_last_veg_poly_hash = poly_hash
	_last_veg_highlight_color_hash = color_hash
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null:
		return
	if _veg_highlight == null:
		_veg_highlight = _make_highlight_mesh(terrain, "VegetationSelectionHighlight")
	_draw_highlight_mesh(_veg_highlight, poly, color, fast_preview)


## Shared drape-and-draw for the ground outline meshes. Both the paint
## selection and the OSM area focus use it, but they own SEPARATE meshes —
## sharing one was a live bug: aiming at an area cleared the paint highlight
## mid-drag, and painting erased the focus outline the prompt was referring to.
func _make_highlight_mesh(terrain: Node, node_name: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	terrain.add_child(mi)
	return mi


func _draw_highlight_mesh(mi: MeshInstance3D, poly: PackedVector2Array,
		color: Color, fast_preview: bool) -> void:
	if mi == null:
		return
	var hl_mat := mi.material_override as StandardMaterial3D
	if hl_mat != null:
		hl_mat.albedo_color = color
	var footing := _highlight_footing_grid(fast_preview)
	mi.mesh = TerrainBuilder.build_polygon_highlight(
		poly, footing["grid"], footing["res"], footing["extent"], _built_center_elev)
	mi.visible = true


## Crosshair-focused OSM vegetation area outline — its own mesh, independent of
## the paint selection highlight (see _make_highlight_mesh).
func update_veg_area_outline(poly: PackedVector2Array, color: Color) -> void:
	if _main == null or poly.size() < 3:
		clear_veg_area_outline()
		return
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null:
		return
	if _veg_area_highlight == null or not is_instance_valid(_veg_area_highlight):
		_veg_area_highlight = _make_highlight_mesh(terrain, "VegetationAreaFocusHighlight")
	_draw_highlight_mesh(_veg_area_highlight, poly, color, false)


func clear_veg_area_outline() -> void:
	if _veg_area_highlight != null and is_instance_valid(_veg_area_highlight):
		_veg_area_highlight.visible = false


## Cached detail-surface grid for fast highlight draping (no per-tick recompose).
func _ensure_detail_surface_cache(apply_user_edits: bool = true) -> void:
	if _detail_surface_grid.is_empty() and _detail_elev_done and not _detail_elev_grid.is_empty():
		_detail_surface_grid = _compose_detail_surface(apply_user_edits)


func _highlight_footing_grid(fast_preview: bool) -> Dictionary:
	var use_grid := _built_grid
	var use_res := MESH_RES
	var use_extent := _built_extent
	if fast_preview:
		_ensure_detail_surface_cache(true)
		if not _detail_surface_grid.is_empty():
			use_grid = _detail_surface_grid
			use_res = _detail_elev_cols
			use_extent = _detail_extent_m()
	else:
		var detail := _compose_detail_surface(false)
		if not detail.is_empty():
			_detail_surface_grid = detail
			use_grid = detail
			use_res = _detail_elev_cols
			use_extent = _detail_extent_m()
	return {"grid": use_grid, "res": use_res, "extent": use_extent}


func _poly_hash(poly: PackedVector2Array) -> int:
	var h := poly.size()
	for i in poly.size():
		h = h * 31 + int(snappedf(poly[i].x, 0.01) * 100.0)
		h = h * 31 + int(snappedf(poly[i].y, 0.01) * 100.0)
	return h


func clear_vegetation_highlight() -> void:
	_clear_veg_highlight()


func reset_vegetation_highlight_cache() -> void:
	_last_veg_poly_hash = 0
	_last_veg_highlight_color_hash = 0


func _clear_veg_highlight() -> void:
	_last_veg_poly_hash = 0
	_last_veg_highlight_color_hash = 0
	if _veg_highlight != null:
		_veg_highlight.visible = false


func _setup_terrain_edit_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var edit_ui := Control.new()
	edit_ui.name = "TerrainEditUI"
	edit_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	edit_ui.set_script(TERRAIN_EDIT_UI_SCRIPT)
	ui_layer.add_child(edit_ui)
	edit_ui.bind_loader(self)
	_terrain_edit_ui = edit_ui


## The unified toolbar gets its own CanvasLayer at the panel band — unlike the
## legacy terrain dock, which sits on bare UILayer (layer 1) and predates the
## UITheme.LAYER_* convention.
func _setup_edit_toolbar() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var layer := CanvasLayer.new()
	layer.name = "EditToolbarLayer"
	layer.layer = UITheme.LAYER_PANEL
	ui_layer.add_child(layer)
	var toolbar := Control.new()
	toolbar.name = "EditToolbarUI"
	toolbar.set_script(EDIT_TOOLBAR_UI_SCRIPT)
	layer.add_child(toolbar)
	toolbar.bind_loader(self)
	_edit_toolbar_ui = toolbar


## The stream (mapped / drawn / traced, never a derived drainage line) within
## `max_m` of a ground point: {valid, id, name, kind, dist_m, seg, tapped}.
## The crosshair's stream rung — aimed at a creek, the player used to get the
## forest polygon it runs through ("Fill forest") and nothing about the water.
## `max_m` is the floor of the pick reach: a CARVED stream reaches to its
## bank tops (half the bed + the bank's run + 1 m), because the crosshair's
## ground point on a creek is the BANK — a ray from eye height into a 0.7 m
## trench lands on the slope, up to ~3.5 m off the centreline on a 3.5 m
## stream — and a click on the bank is a click on the creek. With a flat
## 3 m reach the stream rung lost to the forest polygon round it
## (Mount Vernon's Stream 2, --capture=penstock).
func pick_stream_at_world(x: float, z: float, max_m: float = 3.0) -> Dictionary:
	var wn := water_network()
	if wn == null:
		return {"valid": false}
	var p := Vector2(x, z)
	var best := {"valid": false}
	var best_d := INF
	for f_v in wn.features():
		var f: Dictionary = f_v
		var fid := str(f.get("id", ""))
		if fid.begins_with("dc_"):
			continue
		var sec: Dictionary = f.get("section", {}) if f.get("section", {}) is Dictionary else {}
		var reach := maxf(max_m, 0.5 * float(sec.get("bed_w", 0.0))
				+ float(sec.get("bank_slope", 0.0)) * float(sec.get("depth", 0.0)) + 1.0)
		var near := StreamNetwork.nearest_on_line(f["points"], p)
		var d := float(near.get("dist", INF))
		if d < reach and d < best_d:
			best_d = d
			var tapped := false
			for m in f.get("modes", []):
				if str(m) == WaterFeatureLayer.MODE_PENSTOCK:
					tapped = true
			best = {"valid": true, "id": fid, "name": str(f.get("name", "")),
				"kind": str(f.get("kind", "stream")), "dist_m": d,
				"seg": int(near.get("seg", 0)), "tapped": tapped}
	return best


## Interact on a focused stream: the WATER toolbar on its Edit tool with this
## stream picked (name, section, base flow, span modes, Penstock chip).
func open_water_tools_on(feature_id: String) -> void:
	if _edit_toolbar_ui == null or feature_id.is_empty():
		return
	if _edit_toolbar_ui.has_method("open_with_section"):
		_edit_toolbar_ui.call("open_with_section", "water")
	if _edit_toolbar_ui.has_method("_set_active_tool"):
		_edit_toolbar_ui.call("_set_active_tool", "water_edit")
	var wt: Variant = _edit_toolbar_ui.get("_water_tools")
	if wt != null and wt.has_method("pick_feature"):
		wt.call("pick_feature", feature_id)


## The edit toolbar on its ROUTE section with a run picked (Graph → "Show in
## 3D", the Process lens's pipe card). `tool` = which Route tool.
func open_route_tools_on(conn_id: String, tool: String = "route_bend") -> void:
	if _edit_toolbar_ui == null:
		return
	if _edit_toolbar_ui.has_method("open_with_section"):
		_edit_toolbar_ui.call("open_with_section", "route")
	if _edit_toolbar_ui.has_method("_set_active_tool"):
		_edit_toolbar_ui.call("_set_active_tool", tool)
	var rt: Variant = _edit_toolbar_ui.call("route_tools") if _edit_toolbar_ui.has_method("route_tools") else null
	if rt != null and not conn_id.is_empty():
		rt.call("_pick_run", conn_id)


## The edit toolbar, for harness checks.
func edit_toolbar() -> Control:
	return _edit_toolbar_ui


func _close_edit_toolbar() -> void:
	if _edit_toolbar_ui != null and _edit_toolbar_ui.has_method("is_panel_open") \
			and bool(_edit_toolbar_ui.call("is_panel_open")):
		_edit_toolbar_ui.call("_exit_mode")


func terrain_pick_ray(screen_pos: Vector2) -> Variant:
	var cam := get_viewport().get_camera_3d()
	if cam == null or _main == null:
		return null
	var hit := TerrainSurfaceQuery.raycast_ground_at_camera(_main, cam, screen_pos)
	if hit.is_empty():
		return null
	return hit["position"]


## ---------------------------------------------------------------------------
## Live brush/shape sculpt (terrain_edit_ui). Precision detail-patch layer.
## ---------------------------------------------------------------------------

## True when the detail patch exists — sculpting authors the hi-res detail delta.
func can_sculpt_detail() -> bool:
	return not _detail_surface_grid.is_empty() and _detail_elev_cols >= 2 \
		and _terrain_edits != null


## Snapshot the user water bodies for undo (Rain/Drain / designated ponds). The
## high-res terrain layer has its own region-scoped tile-undo entries.
func _push_sculpt_undo() -> void:
	_sculpt_undo_stack.append({"user_water": _user_water_data.duplicate(true)})
	while _sculpt_undo_stack.size() > SCULPT_UNDO_MAX:
		_sculpt_undo_stack.pop_front()


## Public entry for the terrain dock (Rain/Drain undo, etc.).
func push_sculpt_undo() -> void:
	_push_sculpt_undo()


## Begin a high-res tile edit (brush stroke, level, pond carve). Pairs with
## end_terrain_tile_edit(); everything written to the tile layer in between is one
## undo step.
func begin_terrain_tile_edit() -> void:
	_ensure_edit_tiles()
	_edit_tiles.begin_session()


## Close the current tile edit, push it as a single (region-scoped) undo entry,
## re-mesh the touched tiles, and autosave.
func end_terrain_tile_edit() -> void:
	if _edit_tiles == null:
		return
	var snap := _edit_tiles.end_session()
	if not snap.is_empty():
		_sculpt_undo_stack.append({"tiles": snap})
		while _sculpt_undo_stack.size() > SCULPT_UNDO_MAX:
			_sculpt_undo_stack.pop_front()
	# Commit: tile meshes + colliders must be live BEFORE the DetailGround
	# collider sinks beneath them, or an actor in the area has nothing to
	# stand on for a frame.
	if _height_field != null:
		_height_field.reconcile_dirty_now()
	_refresh_detail_sink()
	_save_edit_tiles()
	_reseat_actors_after_edit(snap.keys())
	_on_terrain_tiles_changed(snap.keys())


# ---------------------------------------------------------------------------
# High-res sculpt commands (Phase 2 tools call these). Brush stamps run inside a
# stroke session (UI calls begin/end around the drag); one-shot region ops manage
# their own session.
# ---------------------------------------------------------------------------

## Terrain under these edit tiles changed (a committed sculpt, an undo, a
## channel carve). Anything draped on the ground that a tile overlaps is
## re-draped once, debounced — today that is the water surfaces; the
## WaterNetwork also hears it so derived drainage goes stale.
func _on_terrain_tiles_changed(keys: Array) -> void:
	if keys.is_empty():
		return
	var span := TerrainEditTiles.CELL_M * float(TerrainEditTiles.TILE_CELLS)
	var hit := false
	for item in _water_data:
		if not (item is Dictionary):
			continue
		var pts: Variant = (item as Dictionary).get("points", PackedVector2Array())
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 2:
			continue
		var r := _poly_bounds(pts as PackedVector2Array)
		for k: Variant in keys:
			if not (k is Vector2i):
				continue
			var kv: Vector2i = k
			if r.grow(2.0).intersects(Rect2(float(kv.x) * span, float(kv.y) * span, span, span)):
				hit = true
				break
		if hit:
			break
	if hit:
		_queue_water_redrape()
	var wn := get_node_or_null("WaterNetwork")
	if wn != null and wn.has_method("on_terrain_tiles_changed"):
		wn.call("on_terrain_tiles_changed", keys)
	if _coast != null and is_instance_valid(_coast):
		_coast.terrain_changed()


var _water_redrape_pending := false


## Debounced `_attach_water` — a burst of commits (or a whole-feature carve)
## re-drapes once.
func _queue_water_redrape() -> void:
	if _water_redrape_pending or not is_inside_tree():
		return
	_water_redrape_pending = true
	get_tree().create_timer(0.35).timeout.connect(func() -> void:
		_water_redrape_pending = false
		_attach_water())


func _ensure_edit_tiles() -> void:
	_ensure_tile_stack()
	if _height_field == null or not is_instance_valid(_height_field):
		var terrain := _main.get_node_or_null("Terrain") as Node3D if _main != null else null
		if terrain != null:
			_ensure_height_field(terrain)


## One brush stamp (called each stroke frame between begin/end_terrain_tile_edit).
func brush_stamp(mode: String, world: Vector3, radius: float, amount: float,
		hardness: float, target_y: float = NAN) -> void:
	_ensure_edit_tiles()
	if _edit_tiles == null:
		return
	var c := Vector2(world.x, world.z)
	var base_fn := Callable(self, "_height_field_base")
	match mode:
		"raise":
			TerrainSculptOps.raise_lower_brush(_edit_tiles, c, radius, absf(amount), hardness)
		"lower":
			TerrainSculptOps.raise_lower_brush(_edit_tiles, c, radius, -absf(amount), hardness)
		"smooth":
			TerrainSculptOps.smooth_brush(_edit_tiles, c, radius, amount, base_fn, hardness)
		"flatten":
			var ty := target_y if is_finite(target_y) else _height_field_base(world.x, world.z)
			TerrainSculptOps.flatten_brush(_edit_tiles, c, radius, ty, amount, base_fn, hardness)
	# Live feedback: only the touched tiles re-mesh (same frame, bounded budget).
	if _height_field != null:
		_height_field.queue_dirty()
	# When the stroke spills into a NEW tile, sink the DetailGround under it right
	# away — otherwise a Lower/Pond cut stays hidden under the coarse mesh until
	# mouse-up. No-op while the tile set is unchanged (signature short-circuit).
	_refresh_detail_sink()


## Level a polygon to an absolute Y (one undo step).
func level_region_command(poly: PackedVector2Array, target_y: float,
		feather_m: float) -> void:
	_ensure_edit_tiles()
	if _edit_tiles == null or poly.size() < 3:
		return
	begin_terrain_tile_edit()
	TerrainSculptOps.level_polygon(_edit_tiles, poly, target_y, feather_m,
		Callable(self, "_height_field_base"))
	end_terrain_tile_edit()


## Grade a ramp between two world points (endpoints snap to current surface).
## Grade a straight strip from a to b (TerrainSculptOps.ramp): `width_m` flat
## top, `height_m` above (berm) or below (channel) the line between the two
## clicked ground heights, sides at `side_run`:1 down / up to the ground.
func ramp_command(a: Vector3, b: Vector3, width_m: float, height_m: float = 0.0,
		side_run: float = TerrainSculptOps.DEFAULT_RAMP_SIDE_RUN) -> void:
	_ensure_edit_tiles()
	if _edit_tiles == null:
		return
	var ya := ground_height_at(a.x, a.z)
	var yb := ground_height_at(b.x, b.z)
	begin_terrain_tile_edit()
	TerrainSculptOps.ramp(_edit_tiles, Vector2(a.x, a.z), Vector2(b.x, b.z),
		ya, yb, width_m, Callable(self, "_height_field_base"), height_m, side_run)
	end_terrain_tile_edit()


## Lasso a pond: carve a bowl `depth` m deep. Optionally seeds a thin puddle
## (`seed_puddle`); use Rain tool to fill. Carve + optional water share one undo.
func pond_command(poly: PackedVector2Array, depth: float,
		label: String = "Sculpted Pond", _fill_frac: float = 0.85,
		seed_puddle: bool = true) -> bool:
	_ensure_edit_tiles()
	if _edit_tiles == null or poly.size() < 3:
		return false
	# Check the water-body minimum BEFORE carving, so a too-small lasso doesn't
	# dig a dry hole that then fails to fill.
	if BuildingBuilder.footprint_area_m2(poly) < WaterBuilder.MIN_AREA_M2:
		_notify_options_status(
			I18n.f("Pond too small (min ~{min_area_m2} m²) — draw a larger outline", {"min_area_m2": "%.0f" % WaterBuilder.MIN_AREA_M2}),
			"warn")
		return false
	var water_before: Array = _user_water_data.duplicate(true)
	begin_terrain_tile_edit()
	var rim := TerrainSculptOps.carve_basin(_edit_tiles, poly, depth, 2.0,
		Callable(self, "_height_field_base"))
	end_terrain_tile_edit()
	if is_nan(rim):
		return false
	var floor_y := rim - maxf(depth, 0.1)
	var tag := EarthworksBuilder.basin_tag_from_poly(poly)
	if seed_puddle:
		var level := floor_y + 0.05
		if not designate_sculpted_pond(poly, label, level, tag):
			# Carve still succeeded — leave dry basin.
			pass
	# Fold the pre-pond water state into the carve's undo entry so ONE Undo
	# reverts both the bowl and its water.
	if not _sculpt_undo_stack.is_empty():
		var last: Variant = _sculpt_undo_stack.back()
		if last is Dictionary and (last as Dictionary).has("tiles"):
			(last as Dictionary)["user_water"] = water_before
	return true


func can_undo_terrain_sculpt() -> bool:
	return not _sculpt_undo_stack.is_empty()


func undo_terrain_sculpt() -> bool:
	if _sculpt_undo_stack.is_empty():
		return false
	var snap: Variant = _sculpt_undo_stack.pop_back()
	var handled := false
	if snap is Dictionary and (snap as Dictionary).has("tiles"):
		# Region-scoped tile-layer undo (the high-res editor). Cheap: only the
		# touched tiles are restored + re-meshed. Reconcile immediately so the
		# tile colliders match before the DetailGround sink refresh + reseat.
		if _edit_tiles != null:
			var tile_snap: Dictionary = (snap as Dictionary)["tiles"]
			_edit_tiles.apply_snapshot(tile_snap)
			_edit_tiles.prune_flat_tiles()
			if _height_field != null:
				_height_field.reconcile_dirty_now()
			_refresh_detail_sink()
			_save_edit_tiles()
			_reseat_actors_after_edit(tile_snap.keys())
			_on_terrain_tiles_changed(tile_snap.keys())
		handled = true
	if snap is Dictionary and (snap as Dictionary).has("user_water"):
		# Water-body undo (Rain/Drain / pond — may ride the same entry as tiles
		# so one Undo reverts a pond's carve AND its water together).
		_user_water_data = ((snap as Dictionary).get("user_water", []) as Array).duplicate(true)
		_save_user_water()
		_refresh_water_data()
		_attach_water()
		handled = true
	return handled


## Open a sculpt session (drone edit-camera meta on). The high-res tile layer is
## live and self-persisting; there's no legacy preview to prime anymore.
func begin_sculpt_session() -> void:
	_sculpt_session = true
	_set_drone_sculpt_session_meta(true)


## Close the sculpt session: drop the selection highlight and persist the tiles.
func end_sculpt_session() -> void:
	_sculpt_session = false
	_set_drone_sculpt_session_meta(false)
	clear_sculpt_selection_highlight()
	_save_edit_tiles()


func _set_drone_sculpt_session_meta(on: bool) -> void:
	if _main == null:
		return
	var drone := _main.get_node_or_null("FPVDrone")
	if drone != null:
		drone.set_meta("terrain_sculpt_session", on)


## ---------------------------------------------------------------------------
## Selection highlight (used by Level / Pond / Rain / Drain) + clear-all
## ---------------------------------------------------------------------------

func update_sculpt_selection_highlight(poly: PackedVector2Array) -> void:
	if _main == null or poly.size() < 3:
		clear_sculpt_selection_highlight()
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	if _sculpt_highlight == null or not is_instance_valid(_sculpt_highlight):
		_sculpt_highlight = MeshInstance3D.new()
		_sculpt_highlight.name = "SculptSelectionHighlight"
		terrain.add_child(_sculpt_highlight)
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.albedo_color = Color(0.35, 0.85, 1.0, 0.45)
		_sculpt_highlight.material_override = mat
	var footing := _highlight_footing_grid(true)
	_sculpt_highlight.mesh = TerrainBuilder.build_polygon_highlight(
		poly, footing["grid"], footing["res"], footing["extent"], _built_center_elev)
	_sculpt_highlight.visible = true


func clear_sculpt_selection_highlight() -> void:
	if _sculpt_highlight != null and is_instance_valid(_sculpt_highlight):
		_sculpt_highlight.visible = false
		_sculpt_highlight.mesh = null


## Samples the composed DEM footing (base for the high-res tile layer).
## Composed base surface height (world Y) WITHOUT the high-res tile edits — the
## surface that tool deltas are measured against (so applying a delta never double
## counts prior edits).
func _dem_height_without_earthworks(x: float, z: float) -> float:
	var detail := _detail_footing_grid()
	var in_detail := absf(x) <= _detail_half_extent and absf(z) <= _detail_half_extent
	var fallback := PackedFloat32Array()
	if in_detail and detail.is_empty() and _detail_elev_resolved:
		fallback = _compose_base_footing_grid(true)
	var y := TerrainBuilder.sample_footing_height(
		x, z, _built_grid, MESH_RES, _built_extent, _built_center_elev,
		detail, _detail_elev_cols, _detail_elev_rows, _detail_extent_m(),
		fallback)
	if _built_grid.is_empty() and detail.is_empty():
		return _spawn_ground_y
	return y


func _earthworks_path() -> String:
	return WorldPaths.site_file("earthworks", _lat, _lon)


func _load_earthworks() -> void:
	_earthworks = []
	var path := _earthworks_path()
	if not FileAccess.file_exists(path):
		return
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if not (parsed is Dictionary):
		return
	for entry in ((parsed as Dictionary).get("items", []) as Array):
		if not (entry is Dictionary):
			continue
		var e: Dictionary = entry
		var pts := PackedVector2Array()
		for pv in (e.get("points", []) as Array):
			if pv is Array and (pv as Array).size() >= 2:
				pts.append(Vector2(float(pv[0]), float(pv[1])))
		if pts.size() < 3:
			continue
		_earthworks.append({
			"tag": str(e.get("tag", "")),
			"kind": str(e.get("kind", "raise")),
			"points": pts,
			"height_m": float(e.get("height_m", 1.0)),
			"slope": float(e.get("slope", 0.0)),
			"round": float(e.get("round", 1.0)),
			"top_y": float(e.get("top_y", 0.0)),
			"floor_y": float(e.get("floor_y", 0.0)),
			"rim_y": float(e.get("rim_y", 0.0)),
		})


func _save_earthworks() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://maps"))
	var items: Array = []
	for rec_v in _earthworks:
		if not (rec_v is Dictionary):
			continue
		var rec: Dictionary = rec_v
		var pts: PackedVector2Array = rec.get("points", PackedVector2Array())
		var arr: Array = []
		for p in pts:
			arr.append([p.x, p.y])
		items.append({
			"tag": str(rec.get("tag", "")),
			"kind": str(rec.get("kind", "raise")),
			"points": arr,
			"height_m": float(rec.get("height_m", 1.0)),
			"slope": float(rec.get("slope", 0.0)),
			"round": float(rec.get("round", 1.0)),
			"top_y": float(rec.get("top_y", 0.0)),
			"floor_y": float(rec.get("floor_y", 0.0)),
			"rim_y": float(rec.get("rim_y", 0.0)),
		})
	var f := FileAccess.open(_earthworks_path(), FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({"version": 1, "items": items}))


## Wipe all user terrain adjustments (high-res tile edits + legacy delta grids +
## sculpted/gravity ponds).
func clear_all_terrain_edits() -> void:
	if _terrain_edits != null:
		_terrain_edits.delta.fill(0.0)
		if not _terrain_edits.detail_delta.is_empty():
			_terrain_edits.detail_delta.fill(0.0)
		_terrain_edits.save(_lat, _lon)
	if _edit_tiles != null:
		_edit_tiles.clear()
		_save_edit_tiles()
	if _height_field != null:
		_height_field.clear_all()
	_detail_sink_sig = ""
	_earthworks.clear()
	_free_all_earthwork_nodes()
	_save_earthworks()
	# Remove any pond graph nodes the player added before clearing the water bodies,
	# so cleared ponds never leave orphaned catchment/tank items behind.
	var graph := _find_system_graph_view()
	if graph != null and graph.has_method("remove_imported_pond"):
		for uw in _user_water_data:
			if uw is Dictionary:
				var utag := str((uw as Dictionary).get("tag", ""))
				if not utag.is_empty():
					graph.call("remove_imported_pond", utag)
	_added_pond_tags.clear()
	_user_water_data.clear()
	_save_user_water()
	_refresh_water_data()
	_sculpt_undo_stack.clear()
	clear_sculpt_selection_highlight()
	_rebuild_heightfield(false, false)
	_notify_options_status("Cleared all terrain edits", "ok")


## Free any leftover legacy "Earthworks" node (created by the retired push/pull
## tool); nothing creates it anymore, but old scenes may still carry one.
func _free_all_earthwork_nodes() -> void:
	var terrain := _main.get_node_or_null("Terrain") if _main != null else null
	if terrain == null:
		return
	var root := terrain.get_node_or_null("Earthworks")
	if root != null:
		root.queue_free()


## Pond spill rim (world Y) — lowest outline elevation (matches carve_basin).
func pond_rim_height(poly: PackedVector2Array) -> float:
	if poly.is_empty():
		return 0.0
	var rim := INF
	for p in poly:
		rim = minf(rim, ground_height_at(p.x, p.y))
	return rim if is_finite(rim) else 0.0


## Sample DEM+tiles inside the footprint: floor = min interior, rim = lowest
## outline (spill). Used by the pond modal so carved bowls aren't clamped wrong.
## Basin geometry memos. Everything a pond push needs is a pure function of
## the outline and the ground inside it: the bounds sweep below, and the grid
## of ground samples PondBathymetry integrates volumes over. Both are keyed on
## the outline's hash plus `_basin_ground_fingerprint` (a handful of ground
## queries, re-read on every lookup, so a sculpt edit inside the basin misses
## the memo) and cleared outright on a sculpt commit / undo. Before this a
## pond push re-ran the ~1k-sample sweep three times and a 19-sweep bisection
## per pond every 0.25 s: gv_pond_push averaged 36 ms a frame (215 ms peaks)
## on Mount Vernon with ONE pond — the first-person stall, measured.
var _basin_samples_cache: Dictionary = {}
var _basin_bounds_cache: Dictionary = {}


func _basin_samples_for(poly: PackedVector2Array, cell: float) -> PackedFloat64Array:
	if poly.size() < 3:
		return PackedFloat64Array()
	var key := "%d|%.4f" % [hash(poly), cell]
	var fp := _basin_ground_fingerprint(poly)
	var hit: Variant = _basin_samples_cache.get(key)
	if hit is Dictionary and float((hit as Dictionary).get("fp", NAN)) == fp:
		return (hit as Dictionary)["samples"]
	var samples := PondBathymetry.basin_samples(poly, Callable(self, "ground_height_at"), cell)
	if _basin_samples_cache.size() > 64:
		_basin_samples_cache.clear()
	_basin_samples_cache[key] = {"fp": fp, "samples": samples}
	return samples


## Drop every basin memo (and the stage curves built from them): the ground
## under a pond may have moved. Called from the sculpt commit / undo paths.
func _invalidate_basin_caches() -> void:
	_basin_samples_cache.clear()
	_basin_bounds_cache.clear()
	_stage_curve_cache.clear()


func sample_pond_basin_elevations(poly: PackedVector2Array) -> Dictionary:
	if poly.size() < 3:
		return {"rim_m": 0.0, "floor_m": 0.0}
	var key := "%d" % hash(poly)
	var fp := _basin_ground_fingerprint(poly)
	var hit: Variant = _basin_bounds_cache.get(key)
	if hit is Dictionary and float((hit as Dictionary).get("fp", NAN)) == fp:
		return ((hit as Dictionary)["bounds"] as Dictionary).duplicate()
	var bounds := _sample_pond_basin_elevations_uncached(poly)
	if _basin_bounds_cache.size() > 64:
		_basin_bounds_cache.clear()
	_basin_bounds_cache[key] = {"fp": fp, "bounds": bounds.duplicate()}
	return bounds


func _sample_pond_basin_elevations_uncached(poly: PackedVector2Array) -> Dictionary:
	var out := {"rim_m": 0.0, "floor_m": 0.0}
	if poly.size() < 3:
		return out
	var rim := pond_rim_height(poly)
	var floor_y := rim
	var aabb := Rect2(poly[0], Vector2.ZERO)
	for i in range(1, poly.size()):
		aabb = aabb.expand(poly[i])
	var cell := clampf(sqrt(maxf(aabb.size.x * aabb.size.y, 1.0)) / 32.0, 1.0, 4.0)
	var x := aabb.position.x
	while x <= aabb.end.x + 1e-4:
		var z := aabb.position.y
		while z <= aabb.end.y + 1e-4:
			var p := Vector2(x, z)
			if Geometry2D.is_point_in_polygon(p, poly):
				floor_y = minf(floor_y, ground_height_at(p.x, p.y))
			z += cell
		x += cell
	# Also consider outline verts (bank tops / floors near edge).
	for p in poly:
		floor_y = minf(floor_y, ground_height_at(p.x, p.y))
	if floor_y > rim - 0.05:
		floor_y = rim - 0.05
	out["rim_m"] = rim
	out["floor_m"] = floor_y
	return out


## Gravity-fill closed depressions inside a selection polygon (circle/rect/lasso…).
## Water finds natural spill elevations per pit — like rain ponding in a basin.
## Returns the number of water bodies created.
func fill_selection_depressions(poly: PackedVector2Array, fill_frac: float = 0.85) -> int:
	if poly.size() < 3:
		return 0
	var area := BuildingBuilder.footprint_area_m2(poly)
	# Same gate as WaterBuilder / designate — avoid "found then fail to mesh".
	if area < WaterBuilder.MIN_AREA_M2:
		_notify_options_status(
			I18n.f("Selection too small to flood (min ~{min_area_m2} m²)", {"min_area_m2": "%.0f" % WaterBuilder.MIN_AREA_M2}), "warn")
		return 0
	# Cell size scales with selection so large circles stay interactive.
	var cell := clampf(sqrt(area) / 48.0, 1.25, 4.0)
	# Water sees a structure's roof, so a basement is never a "depression".
	var height_at := Callable(self, "water_height_at")
	var bodies: Array = Watershed.fill_depressions_in_polygon(
		poly, height_at, fill_frac, cell, 0.10, WaterBuilder.MIN_AREA_M2)
	if bodies.is_empty():
		_notify_options_status(
			"No closed depressions in selection — dig a basin (Pond) or pick a lower area",
			"warn")
		return 0
	var added := 0
	for i in bodies.size():
		var body: Dictionary = bodies[i]
		var pts: PackedVector2Array = body.get("points", PackedVector2Array())
		var level := float(body.get("level_m", NAN))
		var tag := "grav_pond_%d_%d_%d" % [
			roundi(SolarArrayBuilder.centroid(pts).x),
			roundi(SolarArrayBuilder.centroid(pts).y),
			i]
		var label := "Pond" if bodies.size() == 1 else I18n.f("Pond {value}", {"value": "%d" % ((i + 1))})
		if designate_sculpted_pond(pts, label, level, tag):
			added += 1
	if added > 0:
		_notify_options_status(
			I18n.f("Filled {added} depression{added_2} — Ctrl-click pond → Add to graph", {"added": "%d" % added, "added_2": "" if added == 1 else "s"}),
			"ok")
	return added


## Analyze the primary closed basin under a selection (no mesh mutation).
## Returns `{valid, reason, floor_m, spill_m, area_m2, capacity_l, stock_l,
## level_m, fill_frac, tag?, water_idx?, points}`.
func analyze_selection_basin(poly: PackedVector2Array) -> Dictionary:
	var out := {
		"valid": false, "reason": "no_closed_basin",
		"floor_m": 0.0, "spill_m": 0.0, "area_m2": 0.0,
		"capacity_l": 0.0, "stock_l": 0.0, "level_m": 0.0, "fill_frac": 0.0,
		"tag": "", "water_idx": -1, "points": PackedVector2Array(),
	}
	if poly.size() < 3:
		out["reason"] = "too_small"
		return out
	var sel_area := BuildingBuilder.footprint_area_m2(poly)
	if sel_area < WaterBuilder.MIN_AREA_M2:
		out["reason"] = "too_small"
		out["area_m2"] = sel_area
		return out
	# Prefer an existing user pond whose centroid lies in the selection.
	var existing := _find_user_pond_in_selection(poly)
	if not existing.is_empty():
		var rec: Dictionary = existing["rec"]
		_recompute_pond_volume_rec(rec, false)
		var epoly: PackedVector2Array = rec.get("points", PackedVector2Array())
		out["valid"] = true
		out["reason"] = ""
		out["floor_m"] = float(rec.get("floor_m", 0.0))
		out["spill_m"] = float(rec.get("spill_m", 0.0))
		out["area_m2"] = BuildingBuilder.footprint_area_m2(epoly)
		out["capacity_l"] = float(rec.get("capacity_l", 0.0))
		out["stock_l"] = float(rec.get("stock_l", 0.0))
		out["level_m"] = float(rec.get("level_m", out["floor_m"]))
		out["fill_frac"] = PondBathymetry.fill_frac(
			float(out["stock_l"]), float(out["capacity_l"]))
		out["tag"] = str(rec.get("tag", ""))
		out["water_idx"] = int(existing.get("water_idx", -1))
		out["points"] = epoly
		return out
	var cell := PondBathymetry.suggested_cell_m(sel_area)
	var diag := Watershed.analyze_primary_basin(
		poly, Callable(self, "ground_height_at"), cell, 0.10, WaterBuilder.MIN_AREA_M2)
	if not bool(diag.get("valid", false)):
		out["reason"] = str(diag.get("reason", "no_closed_basin"))
		out["floor_m"] = float(diag.get("floor_m", 0.0))
		out["spill_m"] = float(diag.get("spill_m", 0.0))
		out["area_m2"] = float(diag.get("area_m2", sel_area))
		out["depth_m"] = float(diag.get("depth_m", 0.0))
		return out
	var basin_poly: PackedVector2Array = diag.get("points", PackedVector2Array())
	if basin_poly.size() < 3:
		basin_poly = poly
	var floor_m := float(diag.get("floor_m", 0.0))
	var spill_m := float(diag.get("spill_m", floor_m))
	var height_at := Callable(self, "ground_height_at")
	var cap := PondBathymetry.capacity_l(basin_poly, height_at, spill_m)
	out["valid"] = true
	out["reason"] = ""
	out["floor_m"] = floor_m
	out["spill_m"] = spill_m
	out["area_m2"] = float(diag.get("area_m2", BuildingBuilder.footprint_area_m2(basin_poly)))
	out["capacity_l"] = cap
	out["stock_l"] = 0.0
	out["level_m"] = floor_m
	out["fill_frac"] = 0.0
	out["points"] = basin_poly
	out["depth_m"] = spill_m - floor_m
	return out


## Raise water in the primary basin under `poly` by `delta_m` (surface rise).
## Creates a user pond at floor+ε if none exists. Clamps to spill − freeboard.
func rain_selection(poly: PackedVector2Array, delta_m: float) -> Dictionary:
	var analysis := analyze_selection_basin(poly)
	if not bool(analysis.get("valid", false)):
		return {"ok": false, "reason": str(analysis.get("reason", "no_closed_basin")),
			"depth_m": float(analysis.get("depth_m", 0.0)),
			"area_m2": float(analysis.get("area_m2", 0.0))}
	var floor_m := float(analysis.get("floor_m", 0.0))
	var spill_m := float(analysis.get("spill_m", floor_m + 1.0))
	var freeboard := PondBathymetry.FREEBOARD_DEFAULT_M
	var max_level := spill_m - freeboard
	var tag := str(analysis.get("tag", ""))
	var water_idx := int(analysis.get("water_idx", -1))
	var basin_poly: PackedVector2Array = analysis.get("points", poly)
	var level := float(analysis.get("level_m", floor_m))
	var stock_before := float(analysis.get("stock_l", 0.0))
	if tag.is_empty() or water_idx < 0:
		# Seed a thin puddle, then raise by delta.
		level = floor_m + 0.05
		tag = "grav_pond_%d_%d" % [
			roundi(SolarArrayBuilder.centroid(basin_poly).x),
			roundi(SolarArrayBuilder.centroid(basin_poly).y)]
		if not designate_sculpted_pond(basin_poly, "Pond", level, tag):
			return {"ok": false, "reason": "too_small"}
		_refresh_water_data()
		water_idx = _water_idx_for_tag(tag)
		stock_before = 0.0
	level = clampf(level + maxf(delta_m, 0.0), floor_m + 0.02, max_level)
	if water_idx < 0:
		return {"ok": false, "reason": "no_pond"}
	set_pond_fill_level(water_idx, level, false)
	var info := get_pond_info(water_idx)
	return {
		"ok": true, "reason": "",
		"level_m": float(info.get("level_m", level)),
		"spill_m": spill_m, "floor_m": floor_m,
		"stock_l": float(info.get("stock_l", 0.0)),
		"capacity_l": float(info.get("capacity_l", 0.0)),
		"fill_frac": float(info.get("fill_frac", 0.0)),
		"delta_stock_l": float(info.get("stock_l", 0.0)) - stock_before,
		"tag": str(info.get("tag", tag)),
		"at_spill": float(info.get("level_m", level)) >= max_level - 0.01,
	}


## Lower / remove a user pond under the selection. Near floor → delete water body.
func drain_selection(poly: PackedVector2Array, delta_m: float) -> Dictionary:
	var existing := _find_user_pond_in_selection(poly)
	if existing.is_empty():
		return {"ok": false, "reason": "no_pond"}
	var rec: Dictionary = existing["rec"]
	var water_idx := int(existing.get("water_idx", -1))
	_recompute_pond_volume_rec(rec, false)
	var floor_m := float(rec.get("floor_m", 0.0))
	var spill_m := float(rec.get("spill_m", floor_m + 1.0))
	var level := float(rec.get("level_m", floor_m))
	var stock_before := float(rec.get("stock_l", 0.0))
	level = level - maxf(delta_m, 0.0)
	if level <= floor_m + 0.04:
		if water_idx >= 0:
			delete_pond(water_idx)
		return {
			"ok": true, "reason": "", "removed": true,
			"level_m": floor_m, "stock_l": 0.0, "capacity_l": 0.0,
			"fill_frac": 0.0, "delta_stock_l": -stock_before,
			"spill_m": spill_m, "floor_m": floor_m,
		}
	if water_idx >= 0:
		set_pond_fill_level(water_idx, level, false)
	var info := get_pond_info(water_idx) if water_idx >= 0 else {}
	return {
		"ok": true, "reason": "", "removed": false,
		"level_m": float(info.get("level_m", level)),
		"spill_m": spill_m, "floor_m": floor_m,
		"stock_l": float(info.get("stock_l", 0.0)),
		"capacity_l": float(info.get("capacity_l", 0.0)),
		"fill_frac": float(info.get("fill_frac", 0.0)),
		"delta_stock_l": float(info.get("stock_l", 0.0)) - stock_before,
		"tag": str(rec.get("tag", "")),
	}


## Human-readable status for Rain/Drain analyze failures.
func basin_failure_message(result: Dictionary) -> String:
	var reason := str(result.get("reason", "no_closed_basin"))
	match reason:
		"too_small":
			return I18n.f("Selection too small (min ~{min_area_m2} m²) — enlarge the area", {"min_area_m2": "%.0f" % WaterBuilder.MIN_AREA_M2})
		"too_shallow":
			var d := float(result.get("depth_m", 0.0)) * 100.0
			return I18n.f("Basin only {d} cm deep — deepen with Lower/Pond or enlarge selection", {"d": "%.0f" % d})
		"open_edge":
			return "Selection edge is open — expand to enclose the rim, or dig a closed bowl"
		"no_pond":
			return "No user pond here — hold Rain first, or select an existing pond"
		_:
			return "No closed depression — dig with Pond/Lower, then select over the hole"


## Update Auto bathymetry fields on a user-water record. When `overwrite_auto`
## is true, Auto capacity is rewritten from terrain; Manual capacity is kept.
func _recompute_pond_volume_rec(rec: Dictionary, overwrite_auto: bool = true) -> void:
	if rec.is_empty():
		return
	var poly: PackedVector2Array = rec.get("points", PackedVector2Array())
	if poly.size() < 3:
		return
	var bounds := sample_pond_basin_elevations(poly)
	var floor_y := float(bounds.get("floor_m", 0.0))
	var basin_rim := float(bounds.get("rim_m", floor_y + 1.0))
	# The spill is the basin's natural rim — or the player's max fill level
	# above it (a dam). Everything downstream (capacity, level-for-volume,
	# the graph rim) reads `spill_m`, so the override lands everywhere at once.
	var spill := basin_rim
	var mx := pond_max_level_for_tag(str(rec.get("tag", _water_body_tag(poly))))
	if not is_nan(mx) and mx > basin_rim + 0.005:
		spill = mx
	rec["floor_m"] = floor_y
	rec["basin_rim_m"] = basin_rim
	rec["spill_m"] = spill
	var cell := PondBathymetry.suggested_cell_m(BuildingBuilder.footprint_area_m2(poly))
	var samples := _basin_samples_for(poly, cell)
	var terrain_cap := PondBathymetry.capacity_from_samples(samples, cell, spill,
		PondBathymetry.FREEBOARD_DEFAULT_M)
	rec["terrain_capacity_l"] = terrain_cap
	if not rec.has("capacity_mode"):
		rec["capacity_mode"] = "auto"
	if not rec.has("fill_mode"):
		rec["fill_mode"] = "auto"
	if str(rec.get("capacity_mode", "auto")) == "auto" and overwrite_auto:
		rec["capacity_l"] = maxf(terrain_cap, 1.0)
	elif not rec.has("capacity_l"):
		rec["capacity_l"] = maxf(terrain_cap, 1.0)
	var level := TerrainBuilder.variant_to_float(rec.get("level_m", NAN), NAN)
	if is_nan(level):
		level = floor_y + 0.05
		rec["level_m"] = level
	if str(rec.get("fill_mode", "auto")) == "auto" or not rec.has("stock_l"):
		rec["stock_l"] = PondBathymetry.volume_from_samples(samples, cell, level, spill)
	var cap := maxf(float(rec.get("capacity_l", 1.0)), 1.0)
	rec["level"] = PondBathymetry.fill_frac(float(rec.get("stock_l", 0.0)), cap)


func _find_user_pond_in_selection(poly: PackedVector2Array) -> Dictionary:
	if poly.size() < 3:
		return {}
	var best := {}
	var best_area := -1.0
	for i in _water_data.size():
		var item: Variant = _water_data[i]
		if not (item is Dictionary):
			continue
		var rec: Dictionary = item
		if not bool(rec.get("user", false)):
			continue
		var kind := str(rec.get("kind", "pond"))
		if kind in WaterBuilder.FLOWING_KINDS:
			continue
		var pts: PackedVector2Array = rec.get("points", PackedVector2Array())
		if pts.size() < 3:
			continue
		var c := SolarArrayBuilder.centroid(pts)
		if not Geometry2D.is_point_in_polygon(c, poly):
			# Also accept selection centroid inside the pond.
			var sc := SolarArrayBuilder.centroid(poly)
			if not Geometry2D.is_point_in_polygon(sc, pts):
				continue
		var a := BuildingBuilder.footprint_area_m2(pts)
		if a > best_area:
			best_area = a
			best = {"rec": rec, "water_idx": i, "tag": str(rec.get("tag", ""))}
	return best


func _water_idx_for_tag(tag: String) -> int:
	if tag.is_empty():
		return -1
	for i in _water_data.size():
		var item: Variant = _water_data[i]
		if not (item is Dictionary):
			continue
		var poly: PackedVector2Array = (item as Dictionary).get("points", PackedVector2Array())
		var t := str((item as Dictionary).get("tag", _water_body_tag(poly)))
		if t == tag:
			return i
	return -1

func get_sculpt_locked_yaw() -> float:
	return _locked_yaw


func set_sculpt_locked_yaw(yaw: float) -> void:
	_locked_yaw = yaw


func update_selection_highlight(world_min: Vector2, world_max: Vector2) -> void:
	if _main == null or world_max.x - world_min.x < 0.5 or world_max.y - world_min.y < 0.5:
		_clear_selection_highlight()
		return
	var rect := Rect2(world_min, world_max - world_min).abs()
	if rect == _last_selection_rect and _selection_highlight != null and _selection_highlight.visible:
		return
	_last_selection_rect = rect
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null:
		return
	if _selection_highlight == null:
		_selection_highlight = MeshInstance3D.new()
		_selection_highlight.name = "SelectionHighlight"
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(1.0, 0.82, 0.1, 0.42)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.no_depth_test = false
		_selection_highlight.material_override = mat
		terrain.add_child(_selection_highlight)
	var detail := _compose_detail_surface(false)
	var use_grid := detail if not detail.is_empty() else _built_grid
	var use_res := _detail_elev_cols if not detail.is_empty() else MESH_RES
	var use_extent := _detail_extent_m() if not detail.is_empty() else _built_extent
	_selection_highlight.mesh = TerrainBuilder.build_selection_highlight(
		world_min, world_max, use_grid, use_res, use_extent, _built_center_elev)
	_selection_highlight.visible = true


func _clear_selection_highlight() -> void:
	_last_selection_rect = Rect2(-99999.0, -99999.0, 0.0, 0.0)
	if _selection_highlight != null:
		_selection_highlight.visible = false


## ---------------------------------------------------------------------------
## Placed props (user GLB + OSM replacement)
## ---------------------------------------------------------------------------

func _should_load_user_map_overlays() -> bool:
	## Inside a WORLD, re-downloading the map (_force_refetch) refreshes only the
	## MAP layers (DEM, imagery, OSM); the world's own props, styles and spaces
	## always load — a fresh start is a NEW world, not a refetch. Without a world
	## (a harness, a direct scene boot) the old "refetch = clean session"
	## behaviour is kept.
	if WorldPaths.has_active_world():
		return true
	return not _force_refetch


func _setup_placed_props() -> void:
	_placed_prop_layer = PlacedPropLayer.create_empty()
	_building_style_layer = BuildingStyleLayer.create_empty()
	_user_overlays_ephemeral = not _should_load_user_map_overlays()
	if _user_overlays_ephemeral:
		print("TerrainLoader: fresh/no-cache load — not loading placed props or building styles")
	else:
		_placed_prop_layer.load_for_map(_lat, _lon)
		_building_style_layer.load_for_map(_lat, _lon)
	npc_spaces = SpaceRegistry.create_empty()
	if not _user_overlays_ephemeral:
		npc_spaces.load_for_map(_lat, _lon)
	ruins()   # reads the world's ruin records
	city()    # and what it chose about its streets
	_setup_placed_props_ui()
	_setup_placed_prop_edit_ui()
	_setup_starshade_edit_ui()
	_setup_pond_edit_ui()
	_setup_pallet_rack_builder_ui()
	_setup_flatpack_designer_ui()
	_setup_domelab_ui()
	_setup_vehiclelab_ui()
	_setup_toroidlab_ui()
	_setup_pvlab_ui()
	_setup_gantrylab_ui()
	# During _run_load_sequence(), _seat_world_content_for_play() runs
	# _reground_placed_props() -> _rebuild_placed_props() once on the final
	# composed footing; skipping the early deferred build avoids building and
	# tearing down every placed prop + placed light twice on load.
	if not _load_sequence_active:
		call_deferred("_rebuild_placed_props")
	call_deferred("_consume_design_context")


func _consume_design_context() -> void:
	var dc := get_node_or_null("/root/DesignContext")
	if dc == null or not bool(dc.get("has_pending")):
		return
	if not _built:
		call_deferred("_consume_design_context")
		return
	if not _detail_elev_resolved:
		call_deferred("_consume_design_context")
		return
	var d: Dictionary = dc.consume()
	if d.is_empty():
		return
	var model_id := str(d.get("model_id", ""))
	if not model_id.is_empty() and _main != null:
		PLACED_PROP_SERVICE_SCRIPT.place_model(_main, model_id, false)
		call_deferred("_attach_imported_ibc", model_id, d.get("ibc", {}))
	_apply_imported_graph(d.get("graph_save_state", {}) as Dictionary)
	_apply_imported_solar(d.get("solar", {}) as Dictionary)
	call_deferred("_seed_starshade_after_import", model_id, d)
	_sync_actors_to_ground(true)


func _seed_starshade_after_import(model_id: String, design: Dictionary) -> void:
	if _main == null or not ModelCatalog.is_starshade_model(model_id):
		return
	var sgv := ServiceLocator.graph()
	if sgv != null and sgv.has_method("has_starshade_graph_content"):
		if bool(sgv.call("has_starshade_graph_content")):
			return
		if sgv.has_method("seed_starshade_system"):
			var solar: Dictionary = design.get("solar", {}) as Dictionary
			var n := int(solar.get("panelCount", StarShadeGraphSeeder.DEFAULT_PANEL_COUNT))
			var w := float(solar.get("panelWatts", StarShadeGraphSeeder.DEFAULT_PANEL_WATTS))
			if bool(sgv.call("seed_starshade_system", n, w, "linkagelab_import")):
				if sgv.has_method("_sync_solar_ui_from_graph"):
					sgv.call("_sync_solar_ui_from_graph")
				if sgv.has_method("_schedule_graph_autosave"):
					sgv.call("_schedule_graph_autosave")
				return
	StarShadeGraphSeeder.try_seed_from_main(_main, self)


func _attach_imported_ibc(model_id: String, ibc_info: Variant) -> void:
	if not (ibc_info is Dictionary):
		return
	BUNDLE_IMPORTER_SCRIPT.attach_ibc_to_imported_canopy(get_tree(), model_id, ibc_info as Dictionary)


func _apply_imported_graph(graph_state: Dictionary) -> void:
	if graph_state.is_empty() or _main == null:
		return
	# Skip empty circuits — CircuitMapper always returns a populated wrapper, so
	# an items=[] payload would wipe the map's graph (incl. PBIs) before seeding.
	var graph_d: Dictionary = graph_state.get("graph", {}) as Dictionary
	if (graph_d.get("items", []) as Array).is_empty():
		return
	var sgv := ServiceLocator.graph()
	if sgv == null:
		sgv = get_tree().root.find_child("SystemGraphView", true, false)
	if sgv == null or not sgv.has_method("apply_save_state"):
		return
	var opts := {}
	if sgv.has_method("has_user_graph_layout") and bool(sgv.call("has_user_graph_layout")):
		opts["preserve_positions"] = true
	sgv.call("apply_save_state", graph_state, opts)


func _apply_imported_solar(solar: Dictionary) -> void:
	if solar.is_empty() or _main == null:
		return
	var solar_ui := _main.get_node_or_null("UILayer/SolarUI")
	if solar_ui == null:
		solar_ui = get_tree().root.find_child("SolarUI", true, false)
	if solar_ui != null and solar_ui.has_method("apply_imported_solar"):
		solar_ui.call("apply_imported_solar",
			int(solar.get("panelCount", 0)),
			float(solar.get("panelWatts", 0.0)),
			float(solar.get("tiltDeg", 0.0)),
			float(solar.get("azimuthDeg", 180.0)),
			float(solar.get("batteryKwh", -1.0)))


func _setup_placed_props_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var edit_ui := ui_layer.get_node_or_null("PlacedPropsUI")
	if edit_ui == null:
		edit_ui = Control.new()
		edit_ui.name = "PlacedPropsUI"
		edit_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		edit_ui.set_script(PLACED_PROPS_UI_SCRIPT)
		ui_layer.add_child(edit_ui)
	edit_ui.bind_loader(self)
	_placed_props_ui = edit_ui


func _setup_placed_prop_edit_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var edit_ui := ui_layer.get_node_or_null("PlacedPropEditUI")
	if edit_ui == null:
		edit_ui = PanelContainer.new()
		edit_ui.name = "PlacedPropEditUI"
		edit_ui.set_script(PLACED_PROP_EDIT_UI_SCRIPT)
		ui_layer.add_child(edit_ui)
	edit_ui.bind_loader(self)
	_placed_prop_edit_ui = edit_ui


func _rebuild_placed_props() -> void:
	if not _built or _placed_prop_layer == null or _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	# What stands on another prop (a house's furniture) back on its floor.
	PlacedPropHosts.settle(_main, _placed_prop_layer, false)
	# Drop crosshair/grab refs before queue_free — otherwise the next `is PlacedProp`
	# check hits a freed instance ("Left operand of 'is' is a previously freed instance").
	_clear_placed_prop_focus()
	PlacedPropRuntime.rebuild(terrain, _placed_prop_layer, Callable(self, "_ground_height_at"))
	call_deferred("_try_seed_starshade_graph")
	# Saved fires come back at the right moment of their life; the FireNodes
	# that outlived a rebuild rebind to the new prop nodes on their own.
	call_deferred("_sync_prop_fires")
	
	# Placed lights (J Light Studio) — keyed by this site, so rebuild now
	# that the site is known; they live under Main, not Terrain.
	PlacedLightService.rebuild_all(_main)
	PropModelLights.ensure_world_props_seeded(_main)


## Rebuild just these props from their records, as _rebuild_placed_props does
## for all of them. Every build or pack-up a crew finishes lands here: building
## the whole site's props again froze a 60-prop camp for over 3 s each time.
func _rebuild_prop_nodes(ids: Array) -> void:
	if not _built or _placed_prop_layer == null or _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	for pid in ids:
		if str(_placed_prop_layer.find_by_id(str(pid)).get("type", "")) == "osm":
			_rebuild_placed_props()   # it stands in for a map building
			return
	var done := {}
	for pid in ids:
		var id := str(pid)
		if id.is_empty() or done.has(id):
			continue
		done[id] = true
		PlacedPropService._mp_free_node(_main, id)
		PlacedPropRuntime.add_one(terrain, _placed_prop_layer.find_by_id(id),
			Callable(self, "_ground_height_at"))
	call_deferred("_sync_prop_fires")


func _try_seed_starshade_graph() -> void:
	if _main == null:
		return
	StarShadeGraphSeeder.try_seed_from_main(_main, self)


func _sync_prop_fires() -> void:
	if _main != null:
		FireNode.sync_prop_fires(_main, self)


## Tell the graph view this map's world/OSM data is ready (per-map key + OSM btn).
func _notify_graph_map_ready() -> void:
	if _main == null:
		return
	var sgv := ServiceLocator.graph()
	if sgv == null:
		sgv = get_tree().root.find_child("SystemGraphView", true, false)
	if sgv == null:
		return
	if sgv.has_method("_on_map_world_ready"):
		sgv.call("_on_map_world_ready")
	elif sgv.has_method("_refresh_osm_solar_btn"):
		sgv.call("_refresh_osm_solar_btn")


func _clear_placed_prop_focus() -> void:
	if _main == null:
		return
	var player := _main.get_node_or_null("Player")
	if player == null:
		return
	var focus := player.get_node_or_null("InteractionFocus")
	if focus != null and focus.has_method("clear_focus"):
		focus.call("clear_focus")
	var grab := player.get_node_or_null("GrabController")
	if grab != null and grab.has_method("release_prop_refs"):
		grab.call("release_prop_refs")


func rebuild_placed_props() -> void:
	call_deferred("_rebuild_placed_props")


func _reground_placed_props() -> void:
	if _placed_prop_layer == null or _main == null:
		return
	var any_moved := false
	for item in _placed_prop_layer.props:
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var gy := _ground_height_at(float(d.get("x", 0.0)), float(d.get("z", 0.0)))
		if not d.has("ground_y") or absf(float(d.get("ground_y", NAN)) - gy) > 1e-4:
			any_moved = true
		d["ground_y"] = gy
	_rebuild_placed_props()
	# Never overwrite the user's saved props after a fresh/no-cache launch that
	# intentionally left the in-memory layer empty, and skip disk I/O when every
	# prop's ground_y already matched.
	if not _user_overlays_ephemeral and any_moved:
		_placed_prop_layer.save(_lat, _lon)


## Remove every Buildings overlay under Terrain (sync). queue_free() alone leaves
## duplicates when _attach_buildings runs more than once per frame — get_node only
## finds the first child and later copies stack at different footing heights.
func _clear_building_nodes(terrain: Node) -> void:
	_buildings_built_sig = ""
	if terrain == null:
		_buildings_root = null
		_custom_buildings_root = null
		return
	for i in range(terrain.get_child_count() - 1, -1, -1):
		var child := terrain.get_child(i)
		if child.name == "Buildings" or child.name == "BuildingsCustom":
			terrain.remove_child(child)
			child.free()
	_buildings_root = null
	_custom_buildings_root = null


func is_building_replaced(building_idx: int) -> bool:
	if _placed_prop_layer == null:
		return false
	return _placed_prop_layer.is_building_replaced(building_idx)


func get_building_focus_idx() -> int:
	return _building_focus_idx


## Set (or clear with -1) the crosshair-focused building. Draws an amber
## footprint outline lifted above the roof (solar arrays own red).
func set_building_focus_idx(idx: int) -> void:
	if idx == _building_focus_idx:
		return
	_building_focus_idx = idx
	if idx < 0:
		_clear_building_highlight()
		return
	_draw_building_highlight(idx)


func _draw_building_highlight(idx: int) -> void:
	if _main == null:
		return
	var terrain := _main.get_node_or_null("Terrain")
	if terrain == null:
		return
	var rec := _find_building_record(idx)
	var poly: PackedVector2Array = rec.get("points", PackedVector2Array())
	if poly.size() < 3:
		return
	if _building_highlight == null or not is_instance_valid(_building_highlight) \
			or _building_highlight.get_parent() != terrain:
		_building_highlight = MeshInstance3D.new()
		_building_highlight.name = "BuildingFocusHighlight"
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(1.0, 0.75, 0.15, 0.4)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_building_highlight.material_override = mat
		terrain.add_child(_building_highlight)
	# Float the outline just above the roof so it reads from street level
	# (a ground-level drape would hide inside the walls).
	var lift := TerrainBuilder.dict_float(rec, "height_m", BuildingBuilder.DEFAULT_HEIGHT_M) + 0.8
	var footing := _highlight_footing_grid(true)
	_building_highlight.mesh = TerrainBuilder.build_polygon_highlight(
		poly, footing["grid"], footing["res"], footing["extent"], _built_center_elev, lift)
	_building_highlight.visible = true


func _clear_building_highlight() -> void:
	if _building_highlight != null and is_instance_valid(_building_highlight):
		_building_highlight.visible = false


func pick_building_at_world(x: float, z: float) -> Dictionary:
	return BuildingPicker.pick_at_xz(_buildings_data, x, z)


## The OSM roof over world (x, z): {ok, y, normal, tag, building_idx, flat}
## (ok false off every footprint). Seated as the mesh is: on the footprint's
## highest corner plus the style's base offset. Buildings have no collider,
## so placement on a roof asks this instead of the physics.
func roof_surface_at(x: float, z: float) -> Dictionary:
	var info := pick_building_at_world(x, z)
	if not bool(info.get("valid", false)):
		return {"ok": false}
	var bidx := int(info.get("building_idx", -1))
	var d := _find_building_record(bidx)
	if d.is_empty():
		return {"ok": false}
	var params := BuildingBuilder.resolve_building_params(d, get_building_style(bidx))
	var poly: PackedVector2Array = params["poly"]
	if poly.size() < 3:
		return {"ok": false}
	var base_y := -INF
	for p in poly:
		base_y = maxf(base_y, _ground_height_at(p.x, p.y))
	base_y += float(params.get("base_offset_m", 0.0))
	var rp := BuildingBuilder.roof_plane_at(poly, params["roof"], float(params["height_m"]), base_y, Vector2(x, z))
	if rp.is_empty():
		return {"ok": false}
	return {"ok": true, "y": float(rp["y"]), "normal": rp["normal"], "flat": bool(rp["flat"]),
		"building_idx": bidx, "tag": BuildingBuilder.building_tag(poly)}


## Shelter's ruin test (F-045 phase 7): does the mapped house roof_surface_at
## answered for (`rs`) keep no rain off any more? False unless the world turned
## "Ruined roofs let the rain in" on. The facts are the street's own (wall
## material, wall seed, roof class), so the answer matches the drawn house.
func ruin_roof_gone(rs: Dictionary) -> bool:
	if _ruins == null or not is_instance_valid(_ruins) or not _ruins.layer.consequence_on("shelter"):
		return false
	var bidx := int(rs.get("building_idx", -1))
	var d := _find_building_record(bidx)
	if d.is_empty():
		return false
	var params := BuildingBuilder.resolve_building_params(d, get_building_style(bidx), get_street_style())
	var poly: PackedVector2Array = params["poly"]
	if poly.size() < 3:
		return false
	var roof: Dictionary = params["roof"]
	var flat := str(roof.get("shape", "flat")) in ["flat", ""]
	var facts := {"mat": RuinModel.wall_mat(int(params.get("wall_mode", 0))),
		"seed": float(params.get("wall_seed", 0.0)),
		"roof_class": RuinModel.RoofClass.FLAT if flat else RuinModel.roof_class(
			float(BuildingStylePacks.ROOF_MAT_ALPHA.get(str(params.get("roof_material", "shingle")), 1.0)))}
	return _ruins.roof_gone(str(rs.get("tag", BuildingBuilder.building_tag(poly))), BuildingBuilder.poly_centroid(poly), facts)


var _building_aabbs: Array = []
var _building_aabbs_n := -1


## Where a ray first meets an OSM roof within max_t: {ok, t, position, normal,
## flat, building_idx, tag}. Buildings have no collider; this marches the ray
## in 0.4 m steps over the footprints whose bounds the ray crosses, then
## bisects onto the roof surface (BuildingBuilder.roof_plane_at).
func roof_ray(origin: Vector3, dir: Vector3, max_t: float) -> Dictionary:
	if _building_aabbs_n != _buildings_data.size():
		_building_aabbs.clear()
		for i in _buildings_data.size():
			var d: Variant = _buildings_data[i]
			if not (d is Dictionary):
				continue
			var pts: Variant = (d as Dictionary).get("points", PackedVector2Array())
			if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
				continue
			var r := Rect2((pts as PackedVector2Array)[0], Vector2.ZERO)
			for p in (pts as PackedVector2Array):
				r = r.expand(p)
			_building_aabbs.append({"rect": r, "idx": int((d as Dictionary).get("idx", i))})
		_building_aabbs_n = _buildings_data.size()
	var end := origin + dir * max_t
	var seg := Rect2(Vector2(origin.x, origin.z), Vector2.ZERO).expand(Vector2(end.x, end.z)).grow(0.5)
	var cands: Array = []
	for e in _building_aabbs:
		if (e["rect"] as Rect2).intersects(seg):
			var d2 := _find_building_record(int(e["idx"]))
			var params := BuildingBuilder.resolve_building_params(d2, get_building_style(int(e["idx"])))
			var poly: PackedVector2Array = params["poly"]
			if poly.size() < 3:
				continue
			var base_y := -INF
			for p in poly:
				base_y = maxf(base_y, _ground_height_at(p.x, p.y))
			cands.append({"idx": int(e["idx"]), "poly": poly, "roof": params["roof"],
				"h": float(params["height_m"]), "base": base_y + float(params.get("base_offset_m", 0.0))})
	if cands.is_empty():
		return {"ok": false}
	var below := func(t: float) -> Dictionary:
		var q := origin + dir * t
		var p2 := Vector2(q.x, q.z)
		for c in cands:
			if Geometry2D.is_point_in_polygon(p2, c["poly"]):
				var rp := BuildingBuilder.roof_plane_at(c["poly"], c["roof"], float(c["h"]), float(c["base"]), p2)
				if not rp.is_empty() and q.y <= float(rp["y"]):
					return {"c": c, "rp": rp}
		return {}
	var step := 0.4
	var t := 0.0
	var prev := 0.0
	while t <= max_t:
		var hit: Dictionary = below.call(t)
		if not hit.is_empty():
			var lo := prev
			var hi := t
			for _i in 12:
				var mid := (lo + hi) * 0.5
				if (below.call(mid) as Dictionary).is_empty():
					lo = mid
				else:
					hi = mid
			var fin: Dictionary = below.call(hi)
			if fin.is_empty():
				fin = hit
			var q2 := origin + dir * hi
			var rp2: Dictionary = fin["rp"]
			q2.y = float(rp2["y"])
			return {"ok": true, "t": hi, "position": q2, "normal": rp2["normal"], "flat": bool(rp2["flat"]),
				"building_idx": int(fin["c"]["idx"]), "tag": BuildingBuilder.building_tag(fin["c"]["poly"])}
		prev = t
		t += step
	return {"ok": false}


func pick_building_at_screen(screen_pos: Vector2) -> Dictionary:
	var hit: Variant = terrain_pick_ray(screen_pos)
	if hit == null:
		return {"valid": false}
	var p: Vector3 = hit as Vector3
	return pick_building_at_world(p.x, p.z)


## ---------------------------------------------------------------------------
## Crosshair focus on OSM vegetation areas (lawn / field / forest polygons)
## ---------------------------------------------------------------------------

## True only while the vegetation paint dock (V) is open — gates the crosshair
## OSM-vegetation highlight/prompt so it doesn't light up every OSM tree patch
## the player merely walks past outside of veg-editing.
func is_vegetation_edit_active() -> bool:
	return _vegetation_edit_ui != null and is_instance_valid(_vegetation_edit_ui) \
		and bool(_vegetation_edit_ui.visible)

func pick_veg_area_at_world(x: float, z: float) -> Dictionary:
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if not (polys is Array):
		return {"valid": false}
	return VegAreaPicker.pick_at_xz(polys as Array, x, z)


func get_veg_focus_idx() -> int:
	return _veg_focus_idx


## Set (or clear with -1) the crosshair-focused OSM veg area. Draws an amber
## ground-draped outline over the polygon (reusing the paint highlight mesh), the
## same "focused, interactable" affordance buildings use.
func set_veg_focus_idx(idx: int) -> void:
	if idx == _veg_focus_idx:
		return
	_veg_focus_idx = idx
	if idx < 0:
		_veg_focus_area = {}
		clear_veg_area_outline()
		return
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if not (polys is Array):
		return
	var info := VegAreaPicker.area_info(polys as Array, idx)
	if not bool(info.get("valid", false)):
		clear_veg_area_outline()
		return
	_veg_focus_area = info
	var poly: PackedVector2Array = info.get("points", PackedVector2Array())
	update_veg_area_outline(poly, Color(1.0, 0.75, 0.15, 0.4))


## Interact / O on a focused veg area → the per-area Fill drawer (Phase 7). It
## carries a "Tune look…" button through to open_veg_area_tune for the
## all-of-type edit, which is what this used to do on its own.
func open_veg_area_modal(area_idx: int) -> void:
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if not (polys is Array) or area_idx < 0 or area_idx >= (polys as Array).size():
		return
	if _veg_area_fill_ui == null or not is_instance_valid(_veg_area_fill_ui):
		_setup_veg_area_fill_ui()
	if _veg_area_fill_ui != null and _veg_area_fill_ui.has_method("open_for_area"):
		_veg_area_fill_ui.call("open_for_area", area_idx)
		return
	open_veg_area_tune(area_idx)


## Open the Tune look modal seeded to this area's veg type — an ALL-OF-TYPE
## edit (how every wood on the map looks), as distinct from filling this one
## outline.
func open_veg_area_tune(area_idx: int) -> void:
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if not (polys is Array) or area_idx < 0 or area_idx >= (polys as Array).size():
		return
	var d: Variant = (polys as Array)[area_idx]
	if not (d is Dictionary):
		return
	var kind := str((d as Dictionary).get("kind", "grass_field"))
	var cover := area_cover(area_idx)
	if cover == "lawn":
		kind = "grass_lawn"
	elif cover == "meadow" or cover == "hay":
		kind = "grass_field"
	open_vegetation_preview_editor(_preset_for_veg_kind(kind))


## Area header for the Fill drawer (kind label, size, stable tag).
func get_veg_area_info(area_idx: int) -> Dictionary:
	var polys: Variant = _auto_veg_data.get("polygons", [])
	if not (polys is Array):
		return {"valid": false}
	return VegAreaPicker.area_info(polys as Array, area_idx)


## OSM area kind → VegetationPaint.Preset for seeding the modal. Honors an explicit
## player osm_species_map binding first, else a per-kind heuristic.
func _preset_for_veg_kind(kind: String) -> int:
	var osm_map: Variant = _veg_style.get("osm_species_map", {})
	if osm_map is Dictionary:
		match str((osm_map as Dictionary).get(kind, "auto")):
			"pine":
				return VegetationPaint.Preset.PINE
			"deciduous":
				return VegetationPaint.Preset.DECIDUOUS
			"shrub":
				return VegetationPaint.Preset.SHRUB
			"mixed":
				return VegetationPaint.Preset.MIX
	match kind:
		"grass_lawn":
			return VegetationPaint.Preset.GRASS_LAWN
		"grass_field", "wetland", "farmland":
			return VegetationPaint.Preset.GRASS_FIELD
		"scrub", "vineyard":
			return VegetationPaint.Preset.SHRUB
		"park", "cemetery":
			return VegetationPaint.Preset.MIX
		_:
			# wood / forest / orchard and any unknown tree area.
			return VegetationPaint.Preset.DECIDUOUS


## ---------------------------------------------------------------------------
## Per-building styles (the House designer's street-house target)
## ---------------------------------------------------------------------------

## Per-area vegetation Fill drawer (Phase 7). Created lazily on first use — an
## area fill is an occasional action, and the drawer costs nothing until then.
func _setup_veg_area_fill_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var layer := CanvasLayer.new()
	layer.name = "VegAreaFillLayer"
	layer.layer = 26
	ui_layer.add_child(layer)
	# A plain full-rect host: the script builds a Drawer inside it (a
	# PanelContainer host would draw a panel over the whole screen).
	var ui := Control.new()
	ui.name = "VegAreaFillModal"
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.set_script(VEG_AREA_FILL_UI_SCRIPT)
	layer.add_child(ui)
	ui.call("bind_loader", self)
	_veg_area_fill_ui = ui


func _setup_pond_edit_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var layer := CanvasLayer.new()
	layer.name = "PondEditLayer"
	layer.layer = 26
	ui_layer.add_child(layer)
	var ui := Control.new()
	ui.name = "PondEditModal"
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.set_script(POND_EDIT_MODAL_SCRIPT)
	layer.add_child(ui)
	ui.call("bind_loader", self)
	_pond_edit_ui = ui


func _setup_starshade_edit_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var layer := CanvasLayer.new()
	layer.name = "StarShadeEditLayer"
	layer.layer = 27
	ui_layer.add_child(layer)
	var ui := Control.new()
	ui.name = "StarShadeEditModal"
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.set_script(STARSHADE_EDIT_MODAL_SCRIPT)
	layer.add_child(ui)
	ui.bind_loader(self)
	_starshade_edit_ui = ui


func _setup_pallet_rack_builder_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var layer := CanvasLayer.new()
	layer.name = "PalletRackBuilderLayer"
	layer.layer = 27
	ui_layer.add_child(layer)
	var ui := Control.new()
	ui.name = "PalletRackBuilderModal"
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.set_script(PALLET_RACK_BUILDER_MODAL_SCRIPT)
	layer.add_child(ui)
	ui.bind_loader(self)
	_pallet_rack_builder_ui = ui


## The flat-pack furniture designer, on its own CanvasLayer like the rack
## builder (scenes/ui/flatpack_designer_modal.gd).
func _setup_flatpack_designer_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var layer := CanvasLayer.new()
	layer.name = "FlatpackDesignerLayer"
	layer.layer = 27
	ui_layer.add_child(layer)
	var ui := Control.new()
	ui.name = "FlatpackDesignerModal"
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.set_script(FLATPACK_DESIGNER_MODAL_SCRIPT)
	layer.add_child(ui)
	ui.bind_loader(self)
	_flatpack_designer_ui = ui


func open_flatpack_designer(spec: Dictionary = {}) -> void:
	if _flatpack_designer_ui != null and _flatpack_designer_ui.has_method("open"):
		_flatpack_designer_ui.call("open", spec)


## The designer bound to a placed piece ("Apply to placed furniture").
func open_flatpack_designer_for_prop(prop_id: String) -> void:
	if _flatpack_designer_ui != null and _flatpack_designer_ui.has_method("open_for_prop"):
		_flatpack_designer_ui.call("open_for_prop", prop_id)


func flatpack_designer() -> Control:
	return _flatpack_designer_ui


func begin_flatpack_placement(flatpack_spec: Dictionary) -> bool:
	if _main == null:
		return false
	var r: Dictionary = PlacedPropService.begin_placement(_main, FlatpackBuilder.MODEL_ID, {
		"record_extra": {"flatpack_spec": FlatpackSpec.to_json_safe(flatpack_spec),
			"collision_enabled": true},
	})
	if not bool(r.get("ok", false)):
		return false
	if _placed_props_ui != null and _placed_props_ui.has_method("notify_bundle_imported"):
		_placed_props_ui.call("notify_bundle_imported", r)
	return true


## The dome & zome designer (scenes/ui/domelab_modal.gd), on its own
## CanvasLayer like the flat-pack designer.
func _setup_domelab_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var layer := CanvasLayer.new()
	layer.name = "DomeLabLayer"
	layer.layer = 27
	ui_layer.add_child(layer)
	var ui := Control.new()
	ui.name = "DomeLabModal"
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.set_script(DOMELAB_MODAL_SCRIPT)
	layer.add_child(ui)
	ui.bind_loader(self)
	_domelab_ui = ui


func open_domelab(spec: Dictionary = {}) -> void:
	if _domelab_ui != null and _domelab_ui.has_method("open"):
		_domelab_ui.call("open", spec)


## The designer bound to a placed dome ("Apply to placed structure").
func open_domelab_for_prop(prop_id: String) -> void:
	if _domelab_ui != null and _domelab_ui.has_method("open_for_prop"):
		_domelab_ui.call("open_for_prop", prop_id)


func domelab_designer() -> Control:
	return _domelab_ui


func begin_domelab_placement(domelab_spec: Dictionary) -> bool:
	if _main == null:
		return false
	var r: Dictionary = PlacedPropService.begin_placement(_main, DomeLabBuilder.MODEL_ID, {
		"record_extra": {"domelab_spec": DomeLabSpec.to_json_safe(domelab_spec),
			"collision_enabled": true},
	})
	if not bool(r.get("ok", false)):
		return false
	if _placed_props_ui != null and _placed_props_ui.has_method("notify_bundle_imported"):
		_placed_props_ui.call("notify_bundle_imported", r)
	return true


## The living-vehicle designer (scenes/ui/vehiclelab_modal.gd), on its own
## CanvasLayer like the dome designer.
func _setup_vehiclelab_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var layer := CanvasLayer.new()
	layer.name = "VehicleLabLayer"
	layer.layer = 27
	ui_layer.add_child(layer)
	var ui := Control.new()
	ui.name = "VehicleLabModal"
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.set_script(VEHICLELAB_MODAL_SCRIPT)
	layer.add_child(ui)
	ui.bind_loader(self)
	_vehiclelab_ui = ui


func open_vehiclelab(spec: Dictionary = {}) -> void:
	if _vehiclelab_ui != null and _vehiclelab_ui.has_method("open"):
		_vehiclelab_ui.call("open", spec)


## The designer bound to a placed living vehicle ("Apply to placed vehicle").
func open_vehiclelab_for_prop(prop_id: String) -> void:
	if _vehiclelab_ui != null and _vehiclelab_ui.has_method("open_for_prop"):
		_vehiclelab_ui.call("open_for_prop", prop_id)


func vehiclelab_designer() -> Control:
	return _vehiclelab_ui


func begin_vehiclelab_placement(vehicle_spec: Dictionary) -> bool:
	if _main == null:
		return false
	var r: Dictionary = PlacedPropService.begin_placement(_main, VehicleBuilder.MODEL_ID, {
		"record_extra": {"vehicle_spec": VehicleSpec.to_json_safe(vehicle_spec), "collision_enabled": true},
	})
	if not bool(r.get("ok", false)):
		return false
	if _placed_props_ui != null and _placed_props_ui.has_method("notify_bundle_imported"):
		_placed_props_ui.call("notify_bundle_imported", r)
	return true


## The toroid designer (scenes/ui/toroidlab_modal.gd), on its own
## CanvasLayer like the dome designer.
func _setup_toroidlab_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var layer := CanvasLayer.new()
	layer.name = "ToroidLabLayer"
	layer.layer = 27
	ui_layer.add_child(layer)
	var ui := Control.new()
	ui.name = "ToroidLabModal"
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.set_script(TOROIDLAB_MODAL_SCRIPT)
	layer.add_child(ui)
	ui.bind_loader(self)
	_toroidlab_ui = ui


## The Solar designer (scenes/ui/pvlab_modal.gd), on its own CanvasLayer like
## the other designers.
func _setup_pvlab_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var layer := CanvasLayer.new()
	layer.name = "PvLabLayer"
	layer.layer = 27
	ui_layer.add_child(layer)
	var ui := Control.new()
	ui.name = "PvLabModal"
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.set_script(PVLAB_MODAL_SCRIPT)
	layer.add_child(ui)
	ui.bind_loader(self)
	_pvlab_ui = ui


func open_pvlab(spec: Dictionary = {}) -> void:
	if _pvlab_ui != null and _pvlab_ui.has_method("open"):
		_pvlab_ui.call("open", spec)


## The designer bound to a placed array ("Apply to placed array").
func open_pvlab_for_prop(prop_id: String) -> void:
	if _pvlab_ui != null and _pvlab_ui.has_method("open_for_prop"):
		_pvlab_ui.call("open_for_prop", prop_id)


func pvlab_designer() -> Control:
	return _pvlab_ui


func begin_pvlab_placement(pvlab_spec: Dictionary) -> bool:
	if _main == null:
		return false
	var r: Dictionary = PlacedPropService.begin_placement(_main, PvLabBuilder.MODEL_ID, {
		"record_extra": {"pvlab_spec": PvLabSpec.to_json_safe(pvlab_spec), "collision_enabled": true},
	})
	if not bool(r.get("ok", false)):
		return false
	if _placed_props_ui != null and _placed_props_ui.has_method("notify_bundle_imported"):
		_placed_props_ui.call("notify_bundle_imported", r)
	return true


func open_toroidlab(spec: Dictionary = {}) -> void:
	if _toroidlab_ui != null and _toroidlab_ui.has_method("open"):
		_toroidlab_ui.call("open", spec)


## The designer bound to a placed toroid ("Apply to placed structure").
func open_toroidlab_for_prop(prop_id: String) -> void:
	if _toroidlab_ui != null and _toroidlab_ui.has_method("open_for_prop"):
		_toroidlab_ui.call("open_for_prop", prop_id)


func toroidlab_designer() -> Control:
	return _toroidlab_ui


func begin_toroidlab_placement(toroid_spec: Dictionary) -> bool:
	if _main == null:
		return false
	var r: Dictionary = PlacedPropService.begin_placement(_main, ToroidLabBuilder.MODEL_ID, {
		"record_extra": {"toroid_spec": ToroidLabSpec.to_json_safe(toroid_spec),
			"collision_enabled": true},
	})
	if not bool(r.get("ok", false)):
		return false
	if _placed_props_ui != null and _placed_props_ui.has_method("notify_bundle_imported"):
		_placed_props_ui.call("notify_bundle_imported", r)
	return true


## The CNC gantry designer (scenes/ui/gantrylab_modal.gd), on its own
## CanvasLayer like the dome designer.
func _setup_gantrylab_ui() -> void:
	if _main == null:
		return
	var ui_layer := _main.get_node_or_null("UILayer")
	if ui_layer == null:
		return
	var layer := CanvasLayer.new()
	layer.name = "GantryLabLayer"
	layer.layer = 27
	ui_layer.add_child(layer)
	var ui := Control.new()
	ui.name = "GantryLabModal"
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.set_script(GANTRYLAB_MODAL_SCRIPT)
	layer.add_child(ui)
	ui.bind_loader(self)
	_gantrylab_ui = ui


func open_gantrylab(spec: Dictionary = {}) -> void:
	if _gantrylab_ui != null and _gantrylab_ui.has_method("open"):
		_gantrylab_ui.call("open", spec)


func open_gantrylab_for_prop(prop_id: String) -> void:
	if _gantrylab_ui != null and _gantrylab_ui.has_method("open_for_prop"):
		_gantrylab_ui.call("open_for_prop", prop_id)


func gantrylab_designer() -> Control:
	return _gantrylab_ui


## Place a designed gantry: the record carries the spec and the kind
## "gantry_machine" (NOT "cartesian_machine", whose runtime would stretch the
## path over the GLB axis window); the graph node is seeded on placement.
func begin_gantrylab_placement(gantry_spec: Dictionary) -> bool:
	if _main == null:
		return false
	var r: Dictionary = PlacedPropService.begin_placement(_main, GantryLabBuilder.MODEL_ID, {
		"record_extra": {"gantry_spec": GantryLabSpec.to_json_safe(gantry_spec),
			"kind": "gantry_machine", "collision_enabled": true},
	})
	if not bool(r.get("ok", false)):
		return false
	if _placed_props_ui != null and _placed_props_ui.has_method("notify_bundle_imported"):
		_placed_props_ui.call("notify_bundle_imported", r)
	return true


func open_starshade_editor(prop_id: String) -> void:
	if _starshade_edit_ui != null and _starshade_edit_ui.has_method("open_for_prop"):
		_starshade_edit_ui.call("open_for_prop", prop_id)


func open_pallet_rack_builder() -> void:
	if _pallet_rack_builder_ui != null and _pallet_rack_builder_ui.has_method("open"):
		_pallet_rack_builder_ui.call("open")


## Open the pallet rack builder bound to an already-placed rack for editing
## (Ctrl-click a placed pallet_rack prop → edit, then "Apply changes").
func open_pallet_rack_builder_for_prop(prop_id: String) -> void:
	if _pallet_rack_builder_ui != null and _pallet_rack_builder_ui.has_method("open_for_prop"):
		_pallet_rack_builder_ui.call("open_for_prop", prop_id)


func open_unified_library(tab: String = "") -> void:
	# Prefer Main's always-available modal (works on soak / mars too).
	if _main != null and _main.has_method("open_unified_library"):
		_main.call("open_unified_library", tab)
		return
	push_warning("TerrainLoader: Main.open_unified_library unavailable")


func begin_pallet_rack_placement(rack_spec: Dictionary, collision_enabled: bool = true) -> bool:
	if _main == null:
		return false
	var spec := PalletRackBuilder.resolve_spec(rack_spec)
	var r: Dictionary = PlacedPropService.begin_placement(_main, PalletRackBuilder.MODEL_ID, {
		"record_extra": {"rack_spec": spec, "collision_enabled": collision_enabled},
	})
	if not bool(r.get("ok", false)):
		return false
	if _placed_props_ui != null and _placed_props_ui.has_method("notify_bundle_imported"):
		_placed_props_ui.call("notify_bundle_imported", r)
	return true


## The one entry to the House designer (F-057). `target` is {kind: "osm",
## building_idx}, {kind: "prop", prop_id} or {kind: "new", spec?}.
func open_house_designer(target: Dictionary) -> Control:
	return HomeDesignerModal.open_for(get_tree(), {"target": target, "loader": self})


## Old name, kept for its callers (the crosshair, the Library, the timeline):
## a street house, or a new design when `building_idx` < 0. A street house that
## has been turned into a placed house with a plan opens as that house.
func open_building_builder(building_idx: int) -> void:
	if building_idx < 0:
		open_house_designer({"kind": "new"})
		return
	var pid := extract_house_prop_of(building_idx)
	if pid != "" and _placed_prop_layer != null \
			and (_placed_prop_layer.find_by_id(pid).get("building_spec", {}) as Dictionary).has("plan"):
		open_house_designer({"kind": "prop", "prop_id": pid})
	else:
		open_house_designer({"kind": "osm", "building_idx": building_idx})


## Old name: a placed house.
func open_building_builder_for_prop(prop_id: String) -> void:
	if not prop_id.is_empty():
		open_house_designer({"kind": "prop", "prop_id": prop_id})


func begin_building_placement(building_spec: Dictionary) -> bool:
	if _main == null:
		return false
	var spec := building_spec.duplicate(true)
	var r: Dictionary = PlacedPropService.begin_placement(_main, BuildingFeatures.MODEL_ID, {
		"record_extra": {"building_spec": spec},
	})
	if not bool(r.get("ok", false)):
		return false
	if _placed_props_ui != null and _placed_props_ui.has_method("notify_bundle_imported"):
		_placed_props_ui.call("notify_bundle_imported", r)
	return true


func get_building_record(building_idx: int) -> Dictionary:
	return _find_building_record(building_idx).duplicate(true)


## Start the ghost-placement flow for a library structure (the placed-props UI
## drives per-frame aim + click-confirm once notified).
func begin_structure_placement(model_id: String) -> bool:
	if _main == null or model_id.is_empty():
		return false
	var r: Dictionary = PlacedPropService.begin_placement(_main, model_id)
	if not bool(r.get("ok", false)):
		return false
	if _placed_props_ui != null and _placed_props_ui.has_method("notify_bundle_imported"):
		_placed_props_ui.call("notify_bundle_imported", r)
	return true


## Hand an already-started PlacedPropService placement (e.g. begun by the system
## graph's "Place Model" button) to the placed-props UI so its per-frame aim +
## click-to-confirm loop drives the ghost. `result` is the begin_placement return.
func notify_external_placement_started(result: Dictionary) -> void:
	if _placed_props_ui != null and _placed_props_ui.has_method("notify_bundle_imported"):
		_placed_props_ui.call("notify_bundle_imported", result)


func get_building_tag(building_idx: int) -> String:
	var d := _find_building_record(building_idx)
	var pts: Variant = d.get("points", PackedVector2Array())
	if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
		return ""
	return BuildingBuilder.building_tag(pts)


## World-XZ footprint centroid of the building carrying `tag`, or null when no
## loaded building matches (SpaceRegistry uses null to skip dangling targets).
func building_centroid_by_tag(tag: String) -> Variant:
	if tag.is_empty():
		return null
	for item in _buildings_data:
		if not (item is Dictionary):
			continue
		var pts: Variant = (item as Dictionary).get("points", PackedVector2Array())
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
			continue
		var poly: PackedVector2Array = pts
		if BuildingBuilder.building_tag(poly) != tag:
			continue
		var c := Vector2.ZERO
		for p in poly:
			c += p
		return c / float(poly.size())
	return null


## Persist the NPC space registry (lazy-prunes tags whose target vanished).
func save_npc_spaces() -> void:
	if npc_spaces == null:
		return
	if _built:  # never prune mid-load, before props/buildings have streamed in
		npc_spaces.prune_dangling(_main)
	npc_spaces.save(_lat, _lon)


## Building records within radius_m of (x, z) whose footprint area falls in
## [min_area_m2, max_area_m2], nearest first: [{idx, tag, dist_m, area_m2}].
## Used to pick "hero" buildings (near spawn, house-sized) for facade texture
## assignment — house-sized excludes both sheds and outliers like the church.
func list_buildings_near(x: float, z: float, radius_m: float,
		min_area_m2: float = 20.0, max_area_m2: float = 250.0) -> Array:
	var out: Array = []
	for item in _buildings_data:
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var pts: Variant = d.get("points", PackedVector2Array())
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
			continue
		var poly: PackedVector2Array = pts
		var area := BuildingBuilder.footprint_area_m2(poly)
		if area < min_area_m2 or area > max_area_m2:
			continue
		var cx := 0.0
		var cz := 0.0
		for p in poly:
			cx += p.x
			cz += p.y
		cx /= float(poly.size())
		cz /= float(poly.size())
		var dist := Vector2(cx - x, cz - z).length()
		if dist > radius_m:
			continue
		out.append({
			"idx": int(d.get("idx", -1)),
			"tag": BuildingBuilder.building_tag(poly),
			"dist_m": dist,
			"area_m2": area,
		})
	out.sort_custom(func(a: Variant, b: Variant) -> bool:
		return float((a as Dictionary)["dist_m"]) < float((b as Dictionary)["dist_m"]))
	return out


## Every building currently carrying a style override: [{idx, tag, x, z, area_m2}].
## Used by playtest tooling to photograph exactly the buildings a session just
## customized (e.g. after assigning facade textures), regardless of location.
func list_styled_buildings() -> Array:
	var out: Array = []
	if _building_style_layer == null:
		return out
	for item in _buildings_data:
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var pts: Variant = d.get("points", PackedVector2Array())
		if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
			continue
		var poly: PackedVector2Array = pts
		var tag := BuildingBuilder.building_tag(poly)
		if not _building_style_layer.has_style(tag):
			continue
		var cx := 0.0
		var cz := 0.0
		for p in poly:
			cx += p.x
			cz += p.y
		cx /= float(poly.size())
		cz /= float(poly.size())
		out.append({
			"idx": int(d.get("idx", -1)), "tag": tag, "x": cx, "z": cz,
			"area_m2": BuildingBuilder.footprint_area_m2(poly),
		})
	return out


func get_building_style(building_idx: int) -> Dictionary:
	if _building_style_layer == null:
		return {}
	return _building_style_layer.get_style(get_building_tag(building_idx))


## The style of a building RECORD you already hold (get_osm_buildings' items):
## no index lookup. get_building_style(idx) walks every building to find the
## record, ~1.5 ms each on a city map.
func get_building_style_for(rec: Dictionary) -> Dictionary:
	if _building_style_layer == null:
		return {}
	var pts: Variant = rec.get("points", PackedVector2Array())
	if not (pts is PackedVector2Array) or (pts as PackedVector2Array).size() < 3:
		return {}
	return _building_style_layer.get_style(BuildingBuilder.building_tag(pts))


## Persist a style and rebuild only what changed: a re-style of an already
## customized building swaps its one BuildingsCustom child; a NEW style changes
## the styled set, so the merged mesh must be rebuilt to exclude it.
func apply_building_style(building_idx: int, style: Dictionary) -> bool:
	if _building_style_layer == null:
		return false
	var tag := get_building_tag(building_idx)
	if tag.is_empty():
		return false
	var was_styled := _building_style_layer.has_style(tag)
	if not _building_style_layer.set_style(tag, style):
		return false
	_building_style_layer.save(_lat, _lon)
	if was_styled:
		_rebuild_custom_building(building_idx, tag)
	else:
		_attach_buildings()
	return true


func clear_building_style(building_idx: int) -> void:
	if _building_style_layer == null:
		return
	var tag := get_building_tag(building_idx)
	if tag.is_empty() or not _building_style_layer.remove_style(tag):
		return
	_building_style_layer.save(_lat, _lon)
	_attach_buildings()


func _rebuild_custom_building(building_idx: int, tag: String) -> void:
	if _custom_buildings_root == null or not is_instance_valid(_custom_buildings_root):
		_attach_buildings()
		return
	var old := _custom_buildings_root.get_node_or_null("B_%s" % tag)
	if old != null:
		_custom_buildings_root.remove_child(old)
		old.free()
	var d := _find_building_record(building_idx)
	if d.is_empty():
		return
	var detail_cols := _detail_elev_cols if not _detail_surface_grid.is_empty() else 0
	var detail_rows := _detail_elev_rows if not _detail_surface_grid.is_empty() else 0
	var style: Dictionary = _building_style_layer.get_style(tag)
	var mi := BuildingBuilder.build_single_building(
		d, style,
		_built_grid, MESH_RES, _built_extent, _built_center_elev,
		_detail_surface_grid, detail_cols, detail_rows,
		_detail_extent_m(), true, get_street_style(), _ruin_color(d, tag))
	if mi != null:
		mi.name = "B_%s" % tag
		_apply_styled_wall_material(mi, style)
		_custom_buildings_root.add_child(mi)
		# Late rebuilds must also re-pick up the ortho roof uniforms.
		if mi.mesh != null and mi.mesh.get_surface_count() > 1:
			mi.set_surface_override_material(1, _make_world_roof_material())
		ruins().apply_to_street()


func place_prop_from_screen(screen_pos: Vector2, model_id: String) -> bool:
	if _placed_prop_layer == null or model_id.is_empty():
		return false
	var hit: Variant = terrain_pick_ray(screen_pos)
	if hit == null:
		return false
	var p: Vector3 = hit as Vector3
	return _place_free_prop(model_id, p.x, p.z)


func place_prop_at_site_origin(model_id: String) -> bool:
	return _place_free_prop(model_id, 0.0, 0.0)


func _place_free_prop(model_id: String, x: float, z: float) -> bool:
	if _placed_prop_layer == null or model_id.is_empty():
		return false
	var gy := _ground_height_at(x, z)
	var prop_id := _placed_prop_layer.add_free_prop(
		model_id, x, 0.0, z, 0.0, 0.0, 0.0, 1.0, gy)
	if prop_id.is_empty():
		return false
	_save_props_and_share()
	call_deferred("_rebuild_prop_nodes", [prop_id])
	return true


func replace_osm_building_at_screen(screen_pos: Vector2, model_id: String) -> bool:
	if _placed_prop_layer == null or model_id.is_empty():
		return false
	var pick := pick_building_at_screen(screen_pos)
	if not bool(pick.get("valid", false)):
		return false
	return _replace_osm_from_pick(pick, model_id)


func replace_osm_building(building_idx: int, model_id: String) -> bool:
	var pick := BuildingPicker.footprint_info(_buildings_data, building_idx)
	if not bool(pick.get("valid", false)):
		return false
	return _replace_osm_from_pick(pick, model_id)


func _replace_osm_from_pick(pick: Dictionary, model_id: String) -> bool:
	var centroid: Vector2 = pick.get("centroid", Vector2.ZERO)
	var width_m := float(pick.get("width_m", 1.0))
	var depth_m := float(pick.get("depth_m", 1.0))
	var height_m := float(pick.get("height_m", BuildingBuilder.DEFAULT_HEIGHT_M))
	var fit_scale := ModelCatalog.scale_to_footprint(model_id, width_m, depth_m, height_m, 1.0)
	var gy := _ground_height_at(centroid.x, centroid.y)
	var prop_id := _placed_prop_layer.add_osm_prop(
		int(pick.get("building_idx", -1)), model_id,
		centroid.x, 0.0, centroid.y, 0.0, 0.0, 0.0, fit_scale, gy)
	if prop_id.is_empty():
		return false
	_save_props_and_share()
	_attach_buildings()
	_rebuild_placed_props()
	return true


# --- Home designer: a map house becomes an editable house (F-043 Phase 5) -------------

## The prop id of the plan house that stands in for building `idx`, or "".
func extract_house_prop_of(building_idx: int) -> String:
	if _placed_prop_layer == null:
		return ""
	for rec in _placed_prop_layer.props:
		if rec is Dictionary and str(rec.get("type", "")) == "osm" \
				and int(rec.get("building_idx", -1)) == building_idx:
			return str(rec.get("id", ""))
	return ""


## Turns a map building into a placed `parametric_building` with the same look and a
## one-storey plan on its footprint. Returns the prop id, or "" (with a toast).
func extract_house(building_idx: int) -> String:
	if _placed_prop_layer == null:
		return ""
	var again := extract_house_prop_of(building_idx)
	if again != "":
		var prec := _placed_prop_layer.find_by_id(again)
		if (prec.get("building_spec", {}) as Dictionary).has("plan"):
			return again
		_toast("This building was replaced by a model, so it has no rooms to draw",
			ToastUI.Level.WARN)
		return ""
	var d := _find_building_record(building_idx)
	if d.is_empty():
		_toast("That building is not on the map any more", ToastUI.Level.WARN)
		return ""
	var raw: PackedVector2Array = d.get("points", PackedVector2Array())
	if raw.size() < 3:
		return ""
	var lo := INF
	var hi := -INF
	var cen := Vector2.ZERO
	for p in raw:
		var gh := _ground_height_at(p.x, p.y)
		lo = minf(lo, gh)
		hi = maxf(hi, gh)
		cen += p
	cen /= float(raw.size())
	var skirt := clampf(hi - lo + BuildingBuilder.FOUNDATION_SKIRT_M,
		BuildingBuilder.FOUNDATION_SKIRT_M, BuildingBuilder.MAX_FOUNDATION_STEP_M)
	var attract := Vector2.ZERO
	var rp: Variant = NpcBuildingNav.nearest_road_point(get_osm_roads(), cen)
	if rp is Vector2:
		attract = rp
	var raw_tag := BuildingBuilder.building_tag(raw)
	var res := HouseExtract.extract(d, get_building_style(building_idx), {
		"street_style": get_street_style(), "attract": attract, "skirt_m": skirt,
		"idx": building_idx, "raw_tag": raw_tag})
	if not bool(res.get("ok", false)):
		_toast(str(res.get("error", "This house could not be turned into rooms")), ToastUI.Level.WARN)
		return ""
	var c: Vector2 = res["centroid"]
	var gy := _ground_height_at(c.x, c.y)
	var prop_id := _placed_prop_layer.add_osm_prop(building_idx, BuildingFeatures.MODEL_ID,
		c.x, hi - gy, c.y, float(res["yaw_deg"]), 0.0, 0.0, 1.0, gy)
	if prop_id.is_empty():
		return ""
	_placed_prop_layer.update_prop(prop_id, {"building_spec": res["spec"], "osm_tag": raw_tag})
	_retarget_building_spaces(raw_tag, {"kind": "prop", "prop_id": prop_id})
	_save_props_and_share()
	_attach_buildings()
	_rebuild_placed_props()
	# The prop stands on its lowest point (the footing skirt), so its floor is
	# higher than `hi` by the skirt's depth: lower it until the floor is at the
	# street mesh's level.
	var prop := PlacedPropRuntime.find_by_prop_id(_main, prop_id) if _main != null else null
	if prop != null:
		var dy := hi - prop.global_position.y
		if absf(dy) > 0.02:
			var r2 := _placed_prop_layer.find_by_id(prop_id)
			_placed_prop_layer.update_prop(prop_id, {"y_offset": float(r2.get("y_offset", 0.0)) + dy})
			_save_props_and_share()
			_rebuild_placed_props()
	return prop_id


## Puts the map's house back: its NPC space returns to the building, the prop goes.
func restore_osm_house(prop_id: String) -> bool:
	if _placed_prop_layer == null:
		return false
	var rec := _placed_prop_layer.find_by_id(prop_id)
	if rec.is_empty() or str(rec.get("type", "")) != "osm":
		return false
	var tag := str(rec.get("osm_tag", ""))
	if tag != "":
		_retarget_building_spaces(tag, {"kind": "building", "building_tag": tag}, prop_id)
	return delete_prop_by_id(prop_id)


func _retarget_building_spaces(tag: String, target: Dictionary, from_prop: String = "") -> void:
	if npc_spaces == null:
		return
	var changed := false
	for sp in npc_spaces.spaces:
		if not (sp is Dictionary):
			continue
		var t: Dictionary = (sp as Dictionary).get("target", {})
		var hit := false
		if from_prop == "":
			hit = str(t.get("kind", "")) == "building" and str(t.get("building_tag", "")) == tag
		else:
			hit = str(t.get("kind", "")) == "prop" and str(t.get("prop_id", "")) == from_prop
		if hit and npc_spaces.set_space_target(str((sp as Dictionary).get("id", "")), target):
			changed = true
	if changed:
		save_npc_spaces()


## A reload can renumber the map's buildings: find each extracted house's building
## again by the tag it was taken from.
func _reconcile_osm_prop_idx() -> void:
	if _placed_prop_layer == null or _buildings_data.is_empty():
		return
	var moved := false
	var by_tag := {}
	for rec in _placed_prop_layer.props:
		if not (rec is Dictionary) or str(rec.get("type", "")) != "osm" or str(rec.get("osm_tag", "")) == "":
			continue
		if by_tag.is_empty():
			for item in _buildings_data:
				if item is Dictionary:
					var pts: Variant = (item as Dictionary).get("points", PackedVector2Array())
					if pts is PackedVector2Array and (pts as PackedVector2Array).size() >= 3:
						by_tag[BuildingBuilder.building_tag(pts)] = int((item as Dictionary).get("idx", -1))
		var want: int = int(by_tag.get(str(rec["osm_tag"]), -1))
		if want >= 0 and want != int(rec.get("building_idx", -1)):
			print("[house] building idx ", rec.get("building_idx"), " -> ", want, " for ", rec.get("id"))
			rec["building_idx"] = want
			moved = true
	if moved:
		_save_props_and_share()


## The aerial photo round a plan house, cropped north-up, as an underlay record.
## Returns {ok, file, xf, size} or {ok: false, error}.
func house_aerial_underlay(prop_id: String) -> Dictionary:
	var rec := _placed_prop_layer.find_by_id(prop_id) if _placed_prop_layer != null else {}
	var spec: Dictionary = rec.get("building_spec", {}) if not rec.is_empty() else {}
	if not spec.has("footprint"):
		return {"ok": false, "error": "This house has no outline"}
	var yaw := float(rec.get("yaw", 0.0))
	var c := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
	var world := PackedVector2Array()
	for pr: Variant in spec["footprint"]:
		if pr is Array and (pr as Array).size() >= 2:
			world.append(c + Vector2(float(pr[0]), float(pr[1])).rotated(-deg_to_rad(yaw)))
	var cands := [[_site_drape, _site_drape_half], [_hyper_drape, _hyper_drape_half],
		[_detail_drape, _detail_half_extent], [_drape, _half_extent]]
	for cd in cands:
		var tex: Texture2D = cd[0]
		var half := float(cd[1])
		if tex == null or half <= 0.0:
			continue
		var inside := true
		for p in world:
			if absf(p.x) > half - 4.0 or absf(p.y) > half - 4.0:
				inside = false
		if not inside:
			continue
		var img := tex.get_image()
		if img == null or img.is_empty():
			continue
		if img.is_compressed():
			img.decompress()
		var reg := HouseExtract.aerial_region(world, half, img.get_width(), img.get_height())
		if reg.size.x < 2 or reg.size.y < 2:
			continue
		var crop := img.get_region(reg)
		crop.convert(Image.FORMAT_RGB8)
		DirAccess.make_dir_recursive_absolute(HouseDoc.UNDERLAY_DIR)
		var fname := "aerial_%s_%d.png" % [prop_id, hash(str(reg))]
		crop.save_png(HouseDoc.UNDERLAY_DIR.path_join(fname))
		return {"ok": true, "file": fname, "size": crop.get_size(),
			"xf": HouseExtract.aerial_xf(c, yaw, half, img.get_width(), reg)}
	return {"ok": false, "error": "The aerial photo has not loaded here yet"}


func delete_prop_by_id(prop_id: String, rebuild: bool = true) -> bool:
	if _placed_prop_layer == null:
		return false
	# What is PART of it (a greenhouse's beds, mount_host.owned) goes with it,
	# first, with one rebuild at the end.
	for cid in PlacedPropHosts.owned_children(_placed_prop_layer, prop_id):
		delete_prop_by_id(str(cid), false)
	# A live-foldable linkage structure owns a per-prop graph solar array —
	# drop it so deleting the structure doesn't orphan its power contribution.
	var rec := _placed_prop_layer.find_by_id(prop_id)
	if str(rec.get("model_id", "")) == LinkageStructureBuilder.MODEL_ID and _main != null:
		PlacedPropService.remove_linkage_graph(_main, prop_id)
	elif str(rec.get("model_id", "")) == PalletRackBuilder.MODEL_ID and _main != null:
		PlacedPropService.remove_pallet_rack_graph(_main, prop_id)
	elif str(rec.get("model_id", "")) == ToroidLabBuilder.MODEL_ID and _main != null:
		PlacedPropService.remove_toroid_graph(_main, prop_id)
	elif str(rec.get("model_id", "")) == PvLabBuilder.MODEL_ID and _main != null:
		PlacedPropService.remove_pvlab_graph(_main, prop_id)
	elif str(rec.get("model_id", "")) == EarthshipBuilder.MODEL_ID and _main != null:
		PlacedPropService.remove_earthship_graph(_main, prop_id)
	# Anything mounted on this prop (a solar array on its roof) comes down.
	if _main != null:
		PlacedPropService.release_hosted(_main, prop_id)
		PlacedLightService.release_prop(_main, prop_id)
	# Crates in its bay are set down at its door, a hitch is undone, a
	# forklift's load is let go of.
	_release_vehicle_ties(rec)
	if not _placed_prop_layer.remove_prop(prop_id):
		return false
	# 2D/3D twin consistency: a graph node bound to this prop is the same object
	# in another view — never leave a dead node behind. No-op for graph-initiated
	# deletes (the node is already gone when this runs).
	if _main != null:
		var sgv := ServiceLocator.graph()
		if sgv != null and sgv.has_method("remove_items_bound_to_prop"):
			sgv.call("remove_items_bound_to_prop", prop_id)
	PlacedPropHosts.invalidate()
	if not rebuild:
		return true
	_save_props_and_share()
	_attach_buildings()
	_rebuild_placed_props()
	return true


func get_prop_record(prop_id: String) -> Dictionary:
	if _placed_prop_layer == null:
		return {}
	return _placed_prop_layer.find_by_id(prop_id)


## PACKED ⇄ DEPLOYED (PACKING_PLAN.md Phase 5): flip a prop's pack state,
## persist, rebuild, and keep the graph honest — a packed linkage array is
## stowed (node + wiring survive, zero contribution), and unpacking restores
## the fold-state truth rather than blindly un-stowing a still-folded frame.
## Linkage structures ANIMATE the transition: packing folds the live frame
## first (the stow sweep IS the packing) and only then swaps in the crate;
## unpacking swaps the crate for the stowed frame and plays the deploy
## sweep — so pack/unpack reads as one continuous motion, never a teleport.
func set_prop_packed(prop_id: String, packed: bool, rebuild: bool = true) -> void:
	if _placed_prop_layer == null or prop_id.is_empty():
		return
	if _pack_anim_in_flight.has(prop_id):
		return
	var rec := _placed_prop_layer.find_by_id(prop_id)
	if rec.is_empty():
		return
	if packed and PlacedPropRuntime.packed_spec_for_record(rec).is_empty():
		return  # non-packable — nothing to collapse into
	# You cannot erect a shiftpod inside a shipping container. A stowed crate
	# is riding the stack at height with its collision off; deploying it in
	# place would put the model through the container walls, floating at stack
	# height. The crew hauling it out is what clears `stowed_in`.
	if not packed and not str(rec.get("stowed_in", "")).is_empty():
		var sgv0: Node = ServiceLocator.graph()
		if sgv0 != null and sgv0.has_method("_show_toast"):
			sgv0.call("_show_toast",
				"📦 Stowed in the container — unload the delivery first")
		return
	var main := get_tree().current_scene
	var is_linkage := str(rec.get("model_id", "")) == LinkageStructureBuilder.MODEL_ID
	if packed and is_linkage and main != null:
		var prop := PlacedPropRuntime.find_by_prop_id(main, prop_id)
		var deploy: Node = prop.get_node_or_null("LinkageDeployRuntime") \
			if prop != null else null
		var b_arr := prop.get_node_or_null("ModelRoot") as LinkageStructureBuilder if prop != null else null
		var arr_up := deploy != null and (bool(deploy.call("is_deployed")) or bool(deploy.call("is_animating")))
		if arr_up and b_arr != null and LinkageDeploySequence.is_array(b_arr.params):
			# An array folds at once: it is a crate the same moment, and the
			# hex-by-hex Interact show would hold the packing ~20 s per copy run.
			deploy.call("snap_to", maxf(b_arr.min_fold_angle(), LinkageKinematics.MIN_FOLD_ANGLE))
			rec = _placed_prop_layer.find_by_id(prop_id)
		elif deploy != null and (bool(deploy.call("is_deployed"))
				or bool(deploy.call("is_animating"))):
			_pack_anim_in_flight[prop_id] = true
			if not bool(deploy.call("is_animating")):
				deploy.call("toggle_deploy")            # start the stow sweep
			elif float(deploy.get("_rate")) > 0.0:
				deploy.call("toggle_deploy")            # reverse a deploy mid-flight
			# Wait for the sweep frame by frame, not on the settle signal: a
			# prop rebuild in the meantime (packing the crates beside it
			# rebuilds props) frees this runtime mid-sweep, its signal never
			# came, and the prop stayed "in flight" for good, so every later
			# pack of it was ignored. A rebuilt runtime restores the unfolded
			# pose: the sweep starts again on it.
			var restarts := 0
			for _f in PACK_SWEEP_MAX_FRAMES:
				await get_tree().process_frame
				if _placed_prop_layer == null or not is_inside_tree():
					_pack_anim_in_flight.erase(prop_id)
					return
				prop = PlacedPropRuntime.find_by_prop_id(main, prop_id)
				deploy = prop.get_node_or_null("LinkageDeployRuntime") if prop != null else null
				if deploy == null or bool(deploy.call("is_animating")):
					continue
				if bool(deploy.call("is_deployed")) and restarts < 3:
					restarts += 1
					deploy.call("toggle_deploy")
					continue
				break
			_pack_anim_in_flight.erase(prop_id)
			if _placed_prop_layer == null or not is_inside_tree():
				return
			# Re-read: the settle persisted the stowed fold pose + graph stow.
			rec = _placed_prop_layer.find_by_id(prop_id)
			if rec.is_empty():
				return
	if not _placed_prop_layer.update_prop(prop_id, {"packed": packed}):
		return
	var changed: Array = [prop_id]
	# Its parts (mount_host.owned) pack and unpack with it, before the one
	# rebuild below. A linkage part animates and rebuilds on its own.
	for cid in PlacedPropHosts.owned_children(_placed_prop_layer, prop_id):
		var crec := _placed_prop_layer.find_by_id(str(cid))
		if bool(crec.get("packed", false)) != packed:
			changed.append(str(cid))
			changed.append_array(PlacedPropHosts.owned_children(_placed_prop_layer, str(cid)))
			set_prop_packed(str(cid), packed,
				str(crec.get("model_id", "")) == LinkageStructureBuilder.MODEL_ID)
	if rebuild or is_linkage:
		_save_props_and_share()
		_rebuild_prop_nodes(changed)
	var sgv: Node = ServiceLocator.graph()
	if is_linkage:
		if sgv != null and sgv.has_method("set_imported_array_stowed"):
			var stowed := packed or not bool(rec.get("linkage_deployed", false))
			sgv.call("set_imported_array_stowed", "linkage_%s" % prop_id, stowed)
	# Every other per-prop graph array follows the crate: a packed rack,
	# toroid, placed rack or designed array makes no power.
	if sgv != null and sgv.has_method("set_imported_array_stowed"):
		for pair in [["rack_spec", "rack_%s"], ["toroid_spec", "toroid_%s"]]:
			if rec.get(pair[0]) is Dictionary:
				sgv.call("set_imported_array_stowed", (pair[1] as String) % prop_id, packed)
		if str(rec.get("model_id", "")) == PvArrayBuilder.MODEL_ID:
			sgv.call("set_imported_array_stowed", "pv_%s" % prop_id, packed)
		if rec.get("pvlab_spec") is Dictionary and sgv.has_method("set_designed_array_stowed"):
			sgv.call("set_designed_array_stowed", PlacedPropService.pvlab_array_tag(prop_id), packed)
	# Any prop bound to a graph item: flag/unflag the twin so every producer
	# gate (renewables/CSP/heliostat ticks, flow-engine processors) sees it.
	var gid := str(rec.get("graph_item_id", ""))
	if not gid.is_empty() and sgv != null and sgv.has_method("set_item_packed_3d"):
		sgv.call("set_item_packed_3d", gid, packed)
	# UNPACKING a linkage: the crate just swapped for the STOWED frame — now
	# play the deploy sweep so it visibly unfolds (its settle re-arms the
	# graph array and persists the deployed pose through the normal path).
	if not packed and is_linkage and main != null:
		await get_tree().process_frame
		var prop2 := PlacedPropRuntime.find_by_prop_id(main, prop_id)
		var deploy2: Node = prop2.get_node_or_null("LinkageDeployRuntime") \
			if prop2 != null else null
		if deploy2 != null and not bool(deploy2.call("is_animating")):
			var b2: Node = prop2.get_node_or_null("ModelRoot")
			if PalletRackBuildSite.is_seq_record(rec) and b2 is LinkageStructureBuilder:
				# Opened copy by copy by the crew (LinkageDeploySequence): it
				# already stands open; no sweep, just the pose written down.
				var lb2 := b2 as LinkageStructureBuilder
				lb2.set_fold_angle(lb2.closed_angle())
				deploy2.call_deferred("persist_state")
				return
			if rec.get(PalletRackBuildSite.RECORD_KEY) is Dictionary and b2 is LinkageStructureBuilder:
				# A crew built it part-open (the build site's pieces stood at
				# the crew pose): it opens from there.
				(b2 as LinkageStructureBuilder).set_fold_angle(
					LinkageStructureBuilder.crew_pose_angle((b2 as LinkageStructureBuilder).params))
			elif bool(deploy2.call("is_deployed")):
				# The crate's DESIGN was saved at the deployed fold (the common
				# case — the Lab shows designs deployed), so from here there is
				# no sweep to play and _settle would never run: linkage_deployed
				# never gets persisted and set_imported_array_stowed(9645) reads
				# `not linkage_deployed` = true — the graph array stays STOWED
				# forever on a visibly standing structure. Snap to the stowed
				# pose and raise from it: the deploy sweep IS the honest visual
				# (and the Site Projects raise), and its settle persists truth.
				var b: Node = prop2.get_node_or_null("ModelRoot")
				if b != null and b.has_method("set_fold_angle"):
					b.call("set_fold_angle", maxf(float(b.call("min_fold_angle")),
						LinkageKinematics.MIN_FOLD_ANGLE))
			deploy2.call("toggle_deploy")


## Spawn an UnpackScenario delivery (container + packed crates) at a world
## position — PACKING_PLAN.md Phase 6. Returns the spawn result (or {}).
func deliver_packed_kit(scenario_id: String, at_x: float, at_z: float,
		yaw_deg: float = 0.0) -> Dictionary:
	if _placed_prop_layer == null:
		return {}
	var main_now := get_tree().current_scene
	var abs_h := float(main_now.call("get_absolute_hours")) \
		if main_now != null and main_now.has_method("get_absolute_hours") else 0.0
	var res := UnpackScenario.spawn(_placed_prop_layer, scenario_id, at_x, at_z,
		yaw_deg, abs_h)
	if res.is_empty():
		return {}
	_save_props_and_share()
	# Only what arrived is built (the container and its crates): a full
	# rebuild of every placed prop per delivery was the cost of a camp.
	var new_ids: Array = [str(res.get("container_prop_id", ""))]
	new_ids.append_array(res.get("crate_ids", []))
	_show_props(new_ids)
	res["project_id"] = _request_unload(str(res.get("container_prop_id", "")))
	return res


## Build (or re-place) just these props' nodes from their records.
func _show_props(ids: Array) -> void:
	if _main == null or _placed_prop_layer == null:
		return
	for pid in ids:
		if not str(pid).is_empty():
			PlacedPropService._reposition_scene_prop(_main, _placed_prop_layer, str(pid))


## Mark a host's delivery for unloading and try at once (_service_unload:
## queued when the host stands in its spot, retried while the board is full).
## The project id when it was queued now, else "".
func _request_unload(host_id: String) -> String:
	if host_id.is_empty():
		return ""
	_patch_delivery(host_id, {"unload_pending": true, "unload_project": ""})
	_unload_retry.erase(host_id)
	var hrec := _placed_prop_layer.find_by_id(host_id)
	var dv: Variant = hrec.get("delivery")
	if dv is Dictionary:
		_service_unload(hrec, dv as Dictionary, _abs_hours_now())
	return str((_placed_prop_layer.find_by_id(host_id).get("delivery", {}) as Dictionary).get("unload_project", ""))


# --- roads for vehicles (F-041 P7) --------------------------------------------

## The drive region's half size: the OSM square, at most this.
const ROAD_REGION_MAX_M := 1200.0

var _road_osm: RoadGraph = null
var _road_full: RoadGraph = null
var _road_key := ""
var _road_fest_sig := ""
var _road_task := -1
var _road_task_out: Dictionary = {}
var _road_task_key := ""
var _yield_rec: DriveYieldRecorder = null
## The last build's numbers (checks print them): {nodes, edges, ms, from_cache}.
var road_graph_stats: Dictionary = {}


func _road_region_half() -> float:
	return minf(_osm_half_extent, ROAD_REGION_MAX_M)


func _road_cache_path() -> String:
	var path := RoadGraphCache.path_for(_lat, _lon, _osm_half_extent, _road_region_half(), SiteCentre.xz(self))
	var rev := roads_rev()
	return path if rev.is_empty() else "%s_city%s.json" % [path.trim_suffix(".json"), rev]


## Build (or read from disk) the road graph on a worker once the OSM roads are in.
func _start_road_graph_build() -> void:
	if _road_task >= 0:
		if _road_task_key == _road_cache_path():
			return
		_wait_road_graph_task()   # the roads changed under it: take it, then build the right one
	var roads := get_osm_roads()
	if roads.is_empty():
		return
	var path := _road_cache_path()
	if path == _road_key and _road_osm != null:
		return
	var opts := {"centre": SiteCentre.xz(self), "half": _road_region_half(), "mode": "car"}
	var out := {}
	_road_task_out = out
	_road_task_key = path
	_road_task = WorkerThreadPool.add_task(func() -> void:
		out.merge(RoadGraphCache.build_cached(path, roads, opts)), false, "road graph")


func _wait_road_graph_task() -> void:
	if _road_task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_road_task)
	_road_task = -1
	var g: Variant = _road_task_out.get("graph")
	if g is RoadGraph:
		_take_road_graph(g, _road_task_key, _road_task_out)


func _take_road_graph(g: RoadGraph, key: String, info: Dictionary) -> void:
	_road_osm = g
	_road_key = key
	_road_full = null
	road_graph_stats = {"nodes": g.node_count(), "edges": g.edge_count(),
		"ms": float(info.get("ms", 0.0)), "from_cache": bool(info.get("from_cache", false))}
	print("[roads] graph: %d nodes, %d edges (%s, %.0f ms)" % [g.node_count(), g.edge_count(),
		"from disk" if bool(info.get("from_cache", false)) else "built", float(info.get("ms", 0.0))])


## The road graph with the festival roads joined, or null when the map has
## no roads. `wait`: finish a build still running (a schedule needs it);
## else a graph still building reads as none.
func road_graph(wait: bool = true) -> RoadGraph:
	if _road_task >= 0:
		if not wait and not WorkerThreadPool.is_task_completed(_road_task):
			return null
		_wait_road_graph_task()
	if _road_osm == null or _road_key != _road_cache_path():
		var roads := get_osm_roads()
		if roads.is_empty() or not wait:
			return null
		var info := RoadGraphCache.build_cached(_road_cache_path(), roads,
			{"centre": SiteCentre.xz(self), "half": _road_region_half(), "mode": "car"})
		_take_road_graph(info["graph"], _road_cache_path(), info)
	var fest := get_festival_roads()
	var fs := RoadGraph.payload_signature(fest)
	if _road_full == null or fs != _road_fest_sig:
		_road_full = _road_osm.with_festival(fest)
		_road_fest_sig = fs
	return _road_full


## Placed things standing on a road (a route goes round them): footprints of
## every placed prop but vehicles, the gate and stowed crates.
func _road_block_footprints() -> Array:
	var out: Array = []
	var terrain := _main.get_node_or_null("Terrain") if _main != null else null
	var root := terrain.get_node_or_null("PlacedProps") if terrain != null else null
	if root == null:
		return out
	for child in root.get_children():
		if not (child is PlacedProp):
			continue
		var prop := child as PlacedProp
		var rec := get_prop_record(prop.prop_id)
		var mid := str(rec.get("model_id", ""))
		if VehicleBuilder.handles(mid) or mid == SiteGateBuilder.MODEL_ID:
			continue
		if not str(rec.get("stowed_in", "")).is_empty() or bool(rec.get("hidden_3d", false)):
			continue
		if not prop.visible:
			continue
		var bb: AABB = prop.get_world_pick_aabb()
		if bb.size.x < 0.2 or bb.size.z < 0.2 or bb.size.x > 60.0 or bb.size.z > 60.0:
			continue
		out.append(PackedVector2Array([Vector2(bb.position.x, bb.position.z),
			Vector2(bb.end.x, bb.position.z), Vector2(bb.end.x, bb.end.z),
			Vector2(bb.position.x, bb.end.z)]))
	return out


## What RoadRoutes needs for this site: {gate, left, salt, visible, blocked}.
func _road_opts(g: RoadGraph, gate: Dictionary) -> Dictionary:
	var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
	var visible := Callable()
	if cam != null:
		visible = func(p: Vector2) -> bool:
			var gy := TerrainSurfaceQuery.ground_height_at(_main, p.x, p.y)
			var q := Vector3(p.x, (gy if not is_nan(gy) else 0.0) + 1.5, p.y)
			return cam.global_position.distance_to(q) < 600.0 and cam.is_position_in_frustum(q)
	return {"gate": gate, "left": RoadRules.drives_left(_lat, _lon),
		"salt": "%.4f,%.4f" % [_lat, _lon], "visible": visible,
		"blocked": g.edges_touching(_road_block_footprints()) if g != null else {}}


## A vehicle's drive leg written back by the yield recorder (in memory; the
## prop file is saved a moment later only when a stop changed).
func set_drive_leg(id: String, key: String, leg: Dictionary) -> void:
	if _placed_prop_layer == null:
		return
	var rec := _placed_prop_layer.find_by_id(id)
	if rec.is_empty():
		return
	var old: Variant = rec.get(key)
	var stops_changed: bool = not (old is Dictionary) \
		or (old as Dictionary).get("yields", []) != leg.get("yields", []) \
		or (old as Dictionary).get("dropoff", []) != leg.get("dropoff", [])
	_placed_prop_layer.update_prop(id, {key: leg})
	_arrivals_at_ms = -100000
	if stops_changed:
		_schedule_prop_layer_save()


func _ensure_yield_recorder() -> void:
	if is_instance_valid(_yield_rec):
		return
	_yield_rec = DriveYieldRecorder.new()
	_yield_rec.name = DriveYieldRecorder.NODE_NAME
	add_child(_yield_rec)


func drive_yield_recorder() -> DriveYieldRecorder:
	_ensure_yield_recorder()
	return _yield_rec


## Where the camp's vehicles come in: a placed site gate ({pos, yaw_deg,
## entry, placed: true}), else the end of a festival road farthest from the
## site's centre (heading in toward the centre), else 180 m south of it.
func site_gate() -> Dictionary:
	if _placed_prop_layer != null:
		for r in _placed_prop_layer.props:
			var rec: Dictionary = r
			if str(rec.get("model_id", "")) == SiteGateBuilder.MODEL_ID:
				var p := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
				var yd := float(rec.get("yaw", 0.0))
				return {"pos": p, "yaw_deg": yd, "entry": SiteGateBuilder.approach_xz(p, yd),
					"placed": true, "id": str(rec.get("id", ""))}
	var centre := SiteCentre.xz(self)
	var roads: Array = placement.road_dicts() if _placement_ready() else []
	var g := VehicleDrive.default_gate(centre, roads)
	var into := (centre - g)
	var yd2 := rad_to_deg(VehicleDrive.yaw_for(into)) if into.length() > 0.1 else 0.0
	return {"pos": g, "yaw_deg": yd2, "entry": SiteGateBuilder.approach_xz(g, yd2), "placed": false}


## Every living vehicle that can drive itself in (not a trailer on its own),
## nearest the gate first: [record].
func _arriving_vehicles(gate: Vector2) -> Array:
	var out: Array = []
	if _placed_prop_layer == null:
		return out
	for r in _placed_prop_layer.props:
		var rec: Dictionary = r
		if not VehicleBuilder.handles(str(rec.get("model_id", ""))):
			continue
		if not str(rec.get("hitched_to", "")).is_empty():
			continue  # a towed trailer comes in behind its vehicle
		if PlacedVehicle.living_profile(rec).is_empty():
			continue  # a trailer standing on its own has no driver
		if _vehicle_mounted(str(rec.get("id", ""))):
			continue  # somebody is driving it
		out.append(rec)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return gate.distance_to(Vector2(float(a.get("x", 0.0)), float(a.get("z", 0.0)))) \
			< gate.distance_to(Vector2(float(b.get("x", 0.0)), float(b.get("z", 0.0)))))
	return out


## Every living vehicle on site drives in through the gate, one every
## `spacing_h` from `start_h` (records get `arrival`; VehicleDriveRuntime
## draws it, the population bridge keeps each camp's people away until its
## first vehicle parks). Returns how many. `only_ids` (non-empty) schedules
## just those vehicles and leaves every other drive as it is (a growth
## arrival, F-041 P14).
func schedule_vehicle_arrivals(start_h: float, spacing_h: float = VehicleDrive.DEFAULT_SPACING_H,
		only_ids: Array = []) -> int:
	if _placed_prop_layer == null:
		return 0
	var gate := site_gate()
	var gp: Vector2 = gate["pos"]
	var roads: Array = placement.road_dicts() if _placement_ready() else []
	var list := _arriving_vehicles(gp)
	if not only_ids.is_empty():
		list = list.filter(func(r: Dictionary) -> bool: return only_ids.has(str(r.get("id", ""))))
	# Along the real roads where there are any (the whole convoy appears at
	# one place a few blocks away); the old way in through the gate where not.
	PerfSpan.begin("road_route")
	var g := road_graph()
	var ropts := _road_opts(g, gate) if g != null else {}
	if g != null and not list.is_empty():
		var r0: Dictionary = list[0]
		var acc := RoadRoutes.access_node(g, Vector2(float(r0.get("x", 0.0)), float(r0.get("z", 0.0))),
			float(r0.get("yaw", 0.0)), gate)
		if acc >= 0:
			ropts["start"] = RoadRoutes.convoy_start(g, acc, str(ropts["salt"]), ropts["visible"],
				ropts["blocked"])
	# Street parking (F-041 P8): in a city, or where a spot cannot be reached
	# from the road, the vehicle stops at the kerb nearest the site, the crew
	# carries the load in, and it drives on to a legal slot.
	var street := _street_plan(g, list, ropts) if g != null else {}
	var n := 0
	for rec in list:
		var vid := str(rec.get("id", ""))
		var park := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
		var at := start_h + spacing_h * float(n)
		if street.has(vid):
			var sp: Dictionary = street[vid]
			var sarr := _street_arrival(g, rec, sp, at, ropts)
			if not sarr.is_empty():
				var camp := camp_of_vehicle(rec)
				_move_vehicle_to(vid, sp["slot"] as Dictionary, rec)
				sarr["park_kind"] = str((sp["slot"] as Dictionary).get("kind", "street"))
				sarr["slot_id"] = str((sp["slot"] as Dictionary).get("run", ""))
				_placed_prop_layer.update_prop(vid, {"arrival": sarr, "camp_id": camp})
				n += 1
				continue
		var arr := {}
		if g != null:
			arr = RoadRoutes.arrival(g, park, float(rec.get("yaw", 0.0)), at, ropts)
			if arr.is_empty() and int(ropts.get("start", -1)) >= 0:
				var own := ropts.duplicate()
				own.erase("start")
				arr = RoadRoutes.arrival(g, park, float(rec.get("yaw", 0.0)), at, own)
		if arr.is_empty():
			arr = VehicleDrive.make(gp, park, float(rec.get("yaw", 0.0)), at, roads, gate["entry"])
		_placed_prop_layer.update_prop(str(rec.get("id", "")), {"arrival": arr,
			"camp_id": camp_of_vehicle(rec)})
		n += 1
	PerfSpan.end("road_route")
	if n > 0:
		_save_props_and_share()
	_wake_drive_runtimes()
	return n


## A drop-off is held at least this long when it is planned; the yield
## recorder holds it on while the crew is still carrying crates out.
const DROPOFF_MIN_H := 4.0 / 60.0
## A drop-off is never held longer than this (the crates left in go along).
const DROPOFF_MAX_H := 2.0
## A slot this close (walking) to the site needs no drop-off first.
const DROPOFF_SKIP_M := 60.0
## A slot this close to the drop-off point is the drop-off.
const DROPOFF_NEAR_M := 40.0


## Which vehicles park on the street: {id: {slot: {pos, yaw_deg, run, kind,
## walk_m}, drop: {pos, yaw_deg} | {}}}. Empty when the whole convoy parks on
## site (open country, spots the road reaches).
func _street_plan(g: RoadGraph, list: Array, ropts: Dictionary) -> Dictionary:
	var out := {}
	if g == null or list.is_empty():
		return out
	var site := SiteCentre.xz(self)
	var blds: Array = []
	for b in get_osm_buildings():
		var poly: PackedVector2Array = (b as Dictionary).get("points", PackedVector2Array())
		if poly.size() >= 3 and poly[0].distance_to(site) < 900.0:
			blds.append(poly)
	var props := _road_block_footprints()
	var fps: Array = blds.duplicate()
	fps.append_array(props)
	var urban := ArrivalWorldRules.is_urban(site, blds)
	var needs: Array = []
	for r in list:
		var rec: Dictionary = r
		if not str(rec.get("towing", "")).is_empty():
			continue   # a vehicle with a trailer keeps to the site
		var d := VehicleDesign.solve(VehicleBuilder.spec_for_record(rec))
		var ln := float(d.get("length_m", 6.0))
		var wd := float(d.get("width_m", 2.4))
		# Judged from its own spot on site, not from a street slot an earlier
		# plan moved it to: planning again gives the same answer.
		var spot: Array = rec.get("site_spot", [rec.get("x", 0.0), rec.get("z", 0.0), rec.get("yaw", 0.0)])
		var park := Vector2(float(spot[0]), float(spot[1]))
		if not urban and StreetParking.site_reachable(g, park, float(spot[2]), fps, ln, wd):
			continue
		needs.append({"id": str(rec.get("id", "")), "len": ln, "w": wd})
	if needs.is_empty():
		return out
	# Every other living vehicle stands where its record says (a slot an
	# earlier plan handed out, or its spot): no slot goes on top of one.
	var planned := {}
	for nd0 in needs:
		planned[str((nd0 as Dictionary)["id"])] = true
	for o in _placed_prop_layer.props:
		var orec: Dictionary = o
		if planned.has(str(orec.get("id", ""))) or not VehicleBuilder.handles(str(orec.get("model_id", ""))):
			continue
		var od := VehicleDesign.solve(VehicleBuilder.spec_for_record(orec))
		fps.append(StreetParking.rect(Vector2(float(orec.get("x", 0.0)), float(orec.get("z", 0.0))),
			VehicleDrive.forward(deg_to_rad(float(orec.get("yaw", 0.0)))),
			float(od.get("length_m", 6.0)) + StreetParking.GAP_M, float(od.get("width_m", 2.4)) + 0.5))
	var walk := _walk_metres_fn(site)
	var runs := StreetParking.runs(g, site, StreetParking.MAX_WALK_M + 50.0,
		{"left": bool(ropts.get("left", false)), "veh_w": 2.6})
	var slots := StreetParking.allocate(runs, needs, walk, fps)
	var lengths: Array = []
	for nd in needs:
		lengths.append(float((nd as Dictionary)["len"]))
	var drops := StreetParking.dropoff_points(g, site, lengths, {"left": bool(ropts.get("left", false))})
	for i in needs.size():
		var nd2: Dictionary = needs[i]
		var id := str(nd2["id"])
		var drop: Dictionary = drops[i] if i < drops.size() else {}
		var slot: Dictionary = slots.get(id, {})
		if slot.is_empty():
			if drop.is_empty():
				continue
			# No legal slot in reach: it stays at the kerb where it stopped.
			var dp: Vector2 = drop["pos"]
			slot = {"pos": [dp.x, dp.y], "yaw_deg": float(drop["yaw_deg"]), "run": "kerb",
				"kind": "kerb", "walk_m": -1.0}
			drop = {}
		elif float(slot.get("walk_m", 0.0)) <= DROPOFF_SKIP_M or (not drop.is_empty()
				and (drop["pos"] as Vector2).distance_to(Vector2(float(slot["pos"][0]), float(slot["pos"][1])))
				< DROPOFF_NEAR_M):
			# A slot by the site, or at the very kerb it would drop off at:
			# it parks there and is unloaded in its slot.
			drop = {}
		out[id] = {"slot": slot, "drop": drop}
	print("street parking: %s, %d of %d vehicles on the street, %d runs, slots %s" % [
		"urban" if urban else "open", out.size(), list.size(), runs.size(), str(slots.keys())])
	return out


## The arrival of a street-parked vehicle: to the kerb (drop-off) and on to
## its slot, or straight to the slot. {} when no road route was found.
func _street_arrival(g: RoadGraph, rec: Dictionary, sp: Dictionary, at: float, ropts: Dictionary) -> Dictionary:
	var slot: Dictionary = sp["slot"]
	var sxz := Vector2(float(slot["pos"][0]), float(slot["pos"][1]))
	var syaw := float(slot["yaw_deg"])
	var opts := ropts.duplicate()
	opts["gate"] = {}
	var drop: Dictionary = sp.get("drop", {})
	if drop.is_empty():
		var a0 := RoadRoutes.arrival(g, sxz, syaw, at, opts)
		if a0.is_empty() and opts.has("start"):
			opts.erase("start")
			a0 = RoadRoutes.arrival(g, sxz, syaw, at, opts)
		return a0
	var dxz: Vector2 = drop["pos"]
	var dyaw := float(drop["yaw_deg"])
	var first := RoadRoutes.arrival(g, dxz, dyaw, at, opts)
	if first.is_empty() and opts.has("start"):
		opts.erase("start")
		first = RoadRoutes.arrival(g, dxz, dyaw, at, opts)
	if first.is_empty():
		return {}
	var on := RoadRoutes.onward(g, dxz, dyaw, sxz, syaw, opts)
	var stowed := VehicleCargo.stowed_in(_placed_prop_layer.props, str(rec.get("id", ""))).size()
	var hold := clampf(float(stowed) * 1.5 / 60.0, DROPOFF_MIN_H, DROPOFF_MAX_H)
	return RoadRoutes.with_dropoff(first, on, sxz, syaw, hold)


## Moves a vehicle's record and model to its street slot; its stowed crates
## and hosted lights follow (PlacedPropService re-seats them). The spot it
## had on site is kept as `site_spot`.
func _move_vehicle_to(vid: String, slot: Dictionary, rec: Dictionary) -> void:
	var x := float(slot["pos"][0])
	var z := float(slot["pos"][1])
	var patch := {"x": x, "z": z, "yaw": float(slot["yaw_deg"]),
		"ground_y": TerrainSurfaceQuery.ground_height_at(_main, x, z) if _main != null else 0.0}
	if not rec.has("site_spot"):
		patch["site_spot"] = [float(rec.get("x", 0.0)), float(rec.get("z", 0.0)), float(rec.get("yaw", 0.0))]
	PlacedPropService.update_prop_record(_main, vid, patch, true)


## Walking metres from a point to the site, along the streets and paths
## (Dijkstra on a foot graph of every way near the site, cached until the
## site or the roads change); straight × 1.4 off the paths.
func _walk_metres_fn(site: Vector2) -> Callable:
	var key := "%.1f,%.1f,%d" % [site.x, site.y, get_osm_roads().size()]
	if key != _walk_key:
		_walk_key = key
		_walk_g = RoadGraph.build(get_osm_roads(), {"centre": site, "half": 700.0, "mode": "foot"})
		_walk_from = _walk_g.nearest_node(site, 150.0)
		_walk_m = RoadRouter.driving_metres(_walk_g, _walk_from, false, 1500.0) if _walk_from >= 0 \
			else PackedFloat64Array()
	var wg := _walk_g
	var wm := _walk_m
	var w0 := _walk_from
	return func(p: Vector2) -> float:
		var straight := p.distance_to(site) * 1.4
		if w0 < 0 or wg == null:
			return straight
		var nn := wg.nearest_node(p, 60.0)
		if nn < 0 or nn >= wm.size() or wm[nn] == INF:
			return straight
		return minf(straight, wm[nn] + wg.nodes[nn].distance_to(p) + wg.nodes[w0].distance_to(site))


var _walk_key := ""
var _walk_g: RoadGraph = null
var _walk_m := PackedFloat64Array()
var _walk_from := -1


## Whether a vehicle standing at its drop-off is still being unloaded: a
## crate is still stowed in it.
func dropoff_busy(vid: String) -> bool:
	if _placed_prop_layer == null:
		return false
	return not VehicleCargo.stowed_in(_placed_prop_layer.props, vid).is_empty()


## The drive runtimes sleep while nothing is scheduled; a schedule or a clear
## wakes them to read their records again.
func _wake_drive_runtimes() -> void:
	_arrivals_at_ms = -100000
	if is_inside_tree():
		get_tree().call_group(VehicleDriveRuntime.GROUP, "wake")


## The player's "drive in from the gate": from the next DEPLOY event on the
## timeline when one is ahead (the camp arrives for its build), else from a
## couple of minutes from now. {count, start_h}.
func schedule_vehicle_arrivals_auto() -> Dictionary:
	var main_now := get_tree().current_scene
	var now := float(main_now.call("get_absolute_hours")) \
		if main_now != null and main_now.has_method("get_absolute_hours") else 0.0
	var start := now + 2.0 / 60.0
	var sgv := ServiceLocator.graph()
	var dep: Variant = sgv.call("site_deploy") if sgv != null and sgv.has_method("site_deploy") else null
	if dep != null:
		var best := INF
		for e in dep.call("events"):
			var ed := e as Dictionary
			var at := float(ed.get("at_h", 0.0))
			if str(ed.get("action", "")) == SiteDeploySchedule.ACTION_DEPLOY and at > now and at < best:
				best = at
		if best < INF:
			start = best
	return {"count": schedule_vehicle_arrivals(start), "start_h": start}


## The vehicles are simply here again (arrivals forgotten).
func clear_vehicle_arrivals() -> int:
	if _placed_prop_layer == null:
		return 0
	var n := 0
	for r in _placed_prop_layer.props:
		var rec: Dictionary = r
		if rec.has("arrival"):
			_placed_prop_layer.update_prop(str(rec.get("id", "")), {"arrival": null})
			n += 1
	if n > 0:
		_save_props_and_share()
	_wake_drive_runtimes()
	return n


## Every scheduled drive (an arrival, a departure, or both): [{id, x, z
## (parked), start_h (the arrival's, NAN without), park_h (-INF without an
## arrival: here from the start), leave_h / gone_h (INF without a
## departure), camp_id}]. A towed trailer is not listed (it follows).
func vehicle_arrivals() -> Array:
	# The population bridge asks every tick: the answer is kept half a second
	# (and dropped by every schedule / clear).
	var now_ms := Time.get_ticks_msec()
	if now_ms - _arrivals_at_ms < 500:
		return _arrivals_cache
	_arrivals_at_ms = now_ms
	_arrivals_cache = _vehicle_arrivals_uncached()
	if not _arrivals_cache.is_empty():
		_ensure_yield_recorder()
	return _arrivals_cache


var _arrivals_cache: Array = []
var _arrivals_at_ms := -100000


func _vehicle_arrivals_uncached() -> Array:
	var out: Array = []
	if _placed_prop_layer == null:
		return out
	for r in _placed_prop_layer.props:
		var rec: Dictionary = r
		if not str(rec.get("hitched_to", "")).is_empty():
			continue
		var arr: Variant = rec.get("arrival", null)
		var has_arr := arr is Dictionary and not (arr as Dictionary).is_empty()
		var leave := VehicleDrive.leave_h(rec)
		if not has_arr and leave == INF:
			continue
		out.append({"id": str(rec.get("id", "")), "x": float(rec.get("x", 0.0)),
			"z": float(rec.get("z", 0.0)),
			"start_h": float((arr as Dictionary).get("start_h", 0.0)) if has_arr else NAN,
			"park_h": VehicleDrive.park_h(arr) if has_arr else -INF,
			"here_h": VehicleDrive.here_h(arr) if has_arr else -INF,
			"leave_h": leave, "gone_h": VehicleDrive.gone_h(rec),
			"camp_id": str(rec.get("camp_id", ""))})
	return out


# --- leaving through the gate (transport polish Phase 3) -------------------------

## Every living vehicle that can drive itself drives OUT through the gate, one
## every `spacing_h` from `start_h`, the one nearest the gate last (it would
## be in the others' way). A vehicle still arriving leaves no sooner than it
## parks. `by` tags who scheduled it (a pack-up event id, "manual"), so that
## caller can take its departures back. Returns how many.
func schedule_vehicle_departures(start_h: float, spacing_h: float = VehicleDrive.DEFAULT_SPACING_H,
		by: String = "") -> int:
	if _placed_prop_layer == null:
		return 0
	var gate := site_gate()
	var gp: Vector2 = gate["pos"]
	var roads: Array = placement.road_dicts() if _placement_ready() else []
	var list := _arriving_vehicles(gp)
	list.reverse()
	PerfSpan.begin("road_route")
	var g := road_graph()
	var ropts := _road_opts(g, gate) if g != null else {}
	if g != null and not list.is_empty():
		var r0: Dictionary = list[list.size() - 1]
		var p0 := Vector2(float(r0.get("x", 0.0)), float(r0.get("z", 0.0)))
		var from_pt: Vector2 = gate.get("entry", gp) if bool(gate.get("placed", false)) \
			else VehicleDrive.exit_point(p0, float(r0.get("yaw", 0.0)))
		var acc := g.nearest_node(from_pt, RoadRoutes.ACCESS_M)
		if acc >= 0:
			ropts["end"] = RoadRouter.pick_end(g, acc, str(ropts["salt"]), ropts["visible"],
				RoadRouter.MIN_M, RoadRouter.MAX_M, ropts["blocked"])
	var n := 0
	for rec in list:
		var park := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
		var at := start_h + spacing_h * float(n)
		var arr: Variant = rec.get("arrival")
		if arr is Dictionary and not (arr as Dictionary).is_empty():
			at = maxf(at, VehicleDrive.park_h(arr) + 1.0 / 60.0)
		var dep := {}
		var dopts := ropts
		var aa: Variant = rec.get("arrival")
		if aa is Dictionary and str((aa as Dictionary).get("park_kind", "site")) != "site":
			dopts = ropts.duplicate()
			dopts["gate"] = {}
		if g != null:
			dep = RoadRoutes.departure(g, park, float(rec.get("yaw", 0.0)), at, dopts)
			if dep.is_empty() and int(ropts.get("end", -1)) >= 0:
				var own := dopts.duplicate()
				own.erase("end")
				dep = RoadRoutes.departure(g, park, float(rec.get("yaw", 0.0)), at, own)
		if dep.is_empty():
			dep = VehicleDrive.make_out(gp, park, float(rec.get("yaw", 0.0)), at, roads, gate["entry"])
		if not by.is_empty():
			dep["by"] = by
		_placed_prop_layer.update_prop(str(rec.get("id", "")), {"departure": dep,
			"camp_id": camp_of_vehicle(rec)})
		n += 1
	PerfSpan.end("road_route")
	if n > 0:
		_save_props_and_share()
	_wake_drive_runtimes()
	return n


## The player's "drive out": a couple of minutes from now. {count, start_h}.
func schedule_vehicle_departures_auto() -> Dictionary:
	var main_now := get_tree().current_scene
	var now := float(main_now.call("get_absolute_hours")) \
		if main_now != null and main_now.has_method("get_absolute_hours") else 0.0
	var start := now + 2.0 / 60.0
	return {"count": schedule_vehicle_departures(start, VehicleDrive.DEFAULT_SPACING_H, "manual"),
		"start_h": start}


## Forget departures (all, or only those `by` scheduled): the vehicles stay.
func clear_vehicle_departures(by: String = "") -> int:
	if _placed_prop_layer == null:
		return 0
	var n := 0
	for r in _placed_prop_layer.props:
		var rec: Dictionary = r
		var dp: Variant = rec.get("departure")
		if not (dp is Dictionary):
			continue
		if not by.is_empty() and str((dp as Dictionary).get("by", "")) != by:
			continue
		_placed_prop_layer.update_prop(str(rec.get("id", "")), {"departure": null})
		n += 1
	if n > 0:
		_save_props_and_share()
	_wake_drive_runtimes()
	return n


## THE camp a vehicle belongs to: the painted camp it stands in, else the
## nearest camp whose middle is within ARRIVAL_CAMP_M ("" none).
const ARRIVAL_CAMP_M := 300.0

func camp_of_vehicle(rec: Dictionary) -> String:
	var at := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
	var cid := camp_area_at(at)
	if not cid.is_empty() or not _camp_layer_ready():
		return cid
	var best_d := ARRIVAL_CAMP_M
	for a in camp_areas.areas:
		var ad: Dictionary = a
		var poly: PackedVector2Array = ad.get("polygon", PackedVector2Array())
		if poly.is_empty():
			continue
		var c := Vector2.ZERO
		for p in poly:
			c += p
		c /= float(poly.size())
		var d := c.distance_to(at)
		if d < best_d:
			best_d = d
			cid = str(ad.get("id", ""))
	return cid


## The middle of a painted camp (INF when unknown).
func _camp_middle(cid: String) -> Vector2:
	if cid.is_empty() or not _camp_layer_ready():
		return Vector2.INF
	var poly: PackedVector2Array = camp_areas.get_area(cid).get("polygon", PackedVector2Array())
	if poly.is_empty():
		return Vector2.INF
	var c := Vector2.ZERO
	for p in poly:
		c += p
	return c / float(poly.size())


func _vehicle_mounted(pid: String) -> bool:
	if _main == null:
		return false
	var node := PlacedPropRuntime.find_by_prop_id(_main, pid)
	var pv := node.get_node_or_null("PlacedVehicle") if node != null else null
	return pv != null and bool(pv.get("is_mounted"))


# --- stowing, unload gating -------------------------------------------------------

## Stow a crate in a host's bay (a pack-up's load-out): the whole load is
## packed again with it (VehicleCargo.restow_patches). False, crate left
## where it stands, when the host is gone, away or the bay is full.
func stow_prop_in(pid: String, host_id: String) -> bool:
	if _placed_prop_layer == null or _main == null:
		return false
	var hrec := _placed_prop_layer.find_by_id(host_id)
	if hrec.is_empty() or not VehicleCargo.host_ready(hrec, _abs_hours_now(), _drive_rec(hrec)):
		return false
	var entries: Array = []
	for crec in VehicleCargo.stowed_in(_placed_prop_layer.props, host_id):
		if str((crec as Dictionary).get("id", "")) != pid:
			entries.append({"id": str((crec as Dictionary).get("id", "")),
				"spec": PlacedPropRuntime.packed_spec_for_record(crec)})
	var me := _placed_prop_layer.find_by_id(pid)
	if me.is_empty():
		return false
	entries.append({"id": pid, "spec": PlacedPropRuntime.packed_spec_for_record(me)})
	var res := VehicleCargo.restow_patches(hrec, entries)
	if (res["left"] as Array).has(pid):
		return false
	var pt: Dictionary = res["patches"]
	for cid in pt:
		var patch: Dictionary = (pt[cid] as Dictionary).duplicate()
		patch["ground_y"] = TerrainSurfaceQuery.ground_height_at(_main, float(patch["x"]), float(patch["z"]))
		PlacedPropService.update_prop_record(_main, str(cid), patch, true)
	# The crate is the deploy schedule's now, not a delivery's: taken off
	# every host's `delivery.crate_ids` (a vehicle that delivered it would
	# otherwise UNLOAD it to a staging slot on its next arrival, and the next
	# deploy built the structure there instead of at its home).
	_forget_delivery_crate(pid)
	return true


## Remove a crate from every host's delivery blob (an empty blob is erased).
func _forget_delivery_crate(pid: String) -> void:
	if _placed_prop_layer == null or pid.is_empty():
		return
	for r in _placed_prop_layer.props:
		var hrec: Dictionary = r
		var dv: Variant = hrec.get("delivery")
		if not (dv is Dictionary):
			continue
		var ids: Array = (dv as Dictionary).get("crate_ids", [])
		if not ids.has(pid):
			continue
		var d := (dv as Dictionary).duplicate(true)
		(d["crate_ids"] as Array).erase(pid)
		var hid := str(hrec.get("id", ""))
		if (d["crate_ids"] as Array).is_empty():
			_placed_prop_layer.update_prop(hid, {"delivery": null})
		else:
			_placed_prop_layer.update_prop(hid, {"delivery": d})
		_schedule_prop_layer_save()


## Self-driving vehicles the drive events have not reached yet (the
## director re-applies them when any is missing): {no_arrival, no_departure,
## arrivals, departures} over the vehicles that drive themselves in.
func drive_schedule_gap() -> Dictionary:
	var out := {"no_arrival": 0, "no_departure": 0, "arrivals": 0, "departures": 0}
	if _placed_prop_layer == null:
		return out
	var gate := site_gate()
	for rec in _arriving_vehicles(gate["pos"]):
		var arr: Variant = rec.get("arrival")
		if arr is Dictionary and not (arr as Dictionary).is_empty():
			out["arrivals"] = int(out["arrivals"]) + 1
		else:
			out["no_arrival"] = int(out["no_arrival"]) + 1
		var dep: Variant = rec.get("departure")
		if dep is Dictionary and not (dep as Dictionary).is_empty():
			out["departures"] = int(out["departures"]) + 1
		else:
			out["no_departure"] = int(out["no_departure"]) + 1
	return out


## Put THE site gate here, facing `yaw_deg` (the way the vehicles drive
## through it, into the site): the placed gate is moved, or one is placed.
## Every scheduled drive is re-routed through it. Returns the gate record's
## id ("" when there is no world to place it in).
func set_site_gate_here(x: float, z: float, yaw_deg: float) -> String:
	if _placed_prop_layer == null or _main == null:
		return ""
	var gid := ""
	for r in _placed_prop_layer.props:
		var rec: Dictionary = r
		if str(rec.get("model_id", "")) == SiteGateBuilder.MODEL_ID:
			gid = str(rec.get("id", ""))
			break
	var yaw := fposmod(yaw_deg, 360.0)
	if gid.is_empty():
		gid = PlacedPropService.place_prepped_at(_main, SiteGateBuilder.MODEL_ID, {}, x, z, yaw)
	else:
		PlacedPropService.update_prop_record(_main, gid, {"x": x, "z": z, "yaw": yaw,
			"ground_y": TerrainSurfaceQuery.ground_height_at(_main, x, z)}, true)
	if gid.is_empty():
		return ""
	var sgv: Node = ServiceLocator.graph()
	if sgv != null and sgv.has_method("site_deploy"):
		(sgv.call("site_deploy") as SiteDeployDirector).apply_drive_events(true)
	return gid


func _abs_hours_now() -> float:
	return float(_main.call("get_absolute_hours")) if _main != null and _main.has_method("get_absolute_hours") else 0.0


## The habitat that took the last queued unload ("" none).
var _last_unload_iid := ""
var _logistics_accum := 0.0
## Host id -> real seconds until an unload refused by a full board is tried
## again.
var _unload_retry: Dictionary = {}
const UNLOAD_RETRY_S := 5.0
const LOGISTICS_POLL_S := 1.0


## A delivery is unloaded when its host stands in its spot: a vehicle that is
## still on the road (or not here yet) holds its crates until it parks, and a
## board too full to take the work is asked again every few seconds. A clock
## scrubbed back past a vehicle's arrival cancels its unload and puts the
## crates back in it.
func _tick_vehicle_logistics(delta: float) -> void:
	_logistics_accum += delta
	for k in _unload_retry.keys():
		_unload_retry[k] = float(_unload_retry[k]) - delta
	if _logistics_accum < LOGISTICS_POLL_S or _placed_prop_layer == null:
		return
	_logistics_accum = 0.0
	var now := _abs_hours_now()
	var open_now: Dictionary = {}
	for r in _placed_prop_layer.props:
		var hrec: Dictionary = r
		var dv: Variant = hrec.get("delivery")
		if not (dv is Dictionary) or (dv as Dictionary).is_empty():
			continue
		_service_unload(hrec, dv as Dictionary, now)
		if _unload_active(dv as Dictionary):
			open_now[str(hrec.get("id", ""))] = true
	_seat_dropoff_cargo(now, open_now)
	_sync_cargo_doors(open_now)


## A vehicle standing at its drop-off (F-041 P8): its stowed crates' records
## are where it stands (so the crew walks to the kerb for them) and its door
## is open while any are left. Back at its slot they follow it there.
func _seat_dropoff_cargo(now: float, open_now: Dictionary) -> void:
	for r in _placed_prop_layer.props:
		var rec: Dictionary = r
		var arr: Variant = rec.get("arrival")
		if not (arr is Dictionary) or (not (arr as Dictionary).has("dropoff")
				and str((arr as Dictionary).get("park_kind", "site")) == "site"):
			continue
		var vid := str(rec.get("id", ""))
		var stowed := VehicleCargo.stowed_in(_placed_prop_layer.props, vid)
		if stowed.is_empty():
			continue
		var at_drop := VehicleDrive.at_dropoff(arr as Dictionary, now)
		var parked := VehicleDrive.parked_at(rec, now)
		if not at_drop and not parked:
			continue   # on the road: the drive runtime carries them
		var frame := VehicleCargo.posed(rec, now) if at_drop else rec
		var moved: Array = []
		for c in stowed:
			var crec: Dictionary = c
			var pt := VehicleCargo.place_stowed(frame, crec)
			if pt.is_empty():
				continue
			if Vector2(float(pt["x"]), float(pt["z"])).distance_to(
					Vector2(float(crec.get("x", 0.0)), float(crec.get("z", 0.0)))) < 0.1:
				continue
			pt["ground_y"] = TerrainSurfaceQuery.ground_height_at(_main, float(pt["x"]), float(pt["z"])) \
				if _main != null else 0.0
			_placed_prop_layer.update_prop(str(crec.get("id", "")), pt)
			moved.append(str(crec.get("id", "")))
		if not moved.is_empty() and parked:
			_show_props(moved)
		open_now[vid] = true


## Hosts whose cargo door stands open (an unload project at work).
var _doors_open: Dictionary = {}


func _unload_active(dl: Dictionary) -> bool:
	var proj := str(dl.get("unload_project", ""))
	if proj.is_empty():
		return false
	var sgv: Node = ServiceLocator.graph()
	var bridge: Variant = sgv.call("npc_population_bridge") \
		if sgv != null and sgv.has_method("npc_population_bridge") else null
	if bridge == null:
		return false
	var iid := str(dl.get("unload_iid", ""))
	if iid.is_empty():
		return true
	var p: Dictionary = (bridge.call("project_store_for", iid) as SiteProjectStore).find(proj)
	return not p.is_empty() and str(p.get("state", "")) == "active"


## Open the door of every host being unloaded, shut the rest. Re-asserted
## each poll, so a prop rebuilt mid-unload gets its open door back.
func _sync_cargo_doors(open_now: Dictionary) -> void:
	for hid: String in _doors_open.keys():
		if not open_now.has(hid):
			CargoDoors.set_open(PlacedPropRuntime.find_by_prop_id(_main, hid), {}, false)
	for hid: String in open_now.keys():
		CargoDoors.set_open(PlacedPropRuntime.find_by_prop_id(_main, hid),
			_placed_prop_layer.find_by_id(hid), true)
	_doors_open = open_now


## The record whose drive moves a host: its tow vehicle's for a hitched
## trailer, else its own.
func _drive_rec(hrec: Dictionary) -> Dictionary:
	var tow := str(hrec.get("hitched_to", ""))
	if tow.is_empty():
		return hrec
	var t := _placed_prop_layer.find_by_id(tow)
	return t if not t.is_empty() else hrec


func _service_unload(hrec: Dictionary, dl: Dictionary, now: float) -> void:
	var hid := str(hrec.get("id", ""))
	var drive := _drive_rec(hrec)
	var arr: Variant = drive.get("arrival")
	var before_arrival := arr is Dictionary and not (arr as Dictionary).is_empty() \
		and now < VehicleDrive.here_h(arr)
	var proj := str(dl.get("unload_project", ""))
	if before_arrival:
		if not proj.is_empty() or _delivery_out_crates(dl, hid).size() > 0:
			_rewind_unload(hrec, dl)
		return
	if not bool(dl.get("unload_pending", false)) or not proj.is_empty():
		return
	if not VehicleCargo.host_ready(hrec, now, drive) or float(_unload_retry.get(hid, 0.0)) > 0.0:
		return
	var res := {"scenario_id": str(dl.get("scenario_id", "")), "container_prop_id": hid,
		"crate_ids": []}
	for cid in dl.get("crate_ids", []):
		var crec := _placed_prop_layer.find_by_id(str(cid))
		# A crate a pack-up stowed back in here belongs to the deploy
		# schedule (it carries its home); the unload must not drop it at a
		# staging slot — that is how a redeployed structure went up in the
		# wrong place.
		if str(crec.get("stowed_in", "")) == hid and not (crec.get("deploy_home") is Dictionary):
			(res["crate_ids"] as Array).append(str(cid))
	if (res["crate_ids"] as Array).is_empty():
		_patch_delivery(hid, {"unload_pending": false})
		return
	var door := VehicleCargo.door_xz(VehicleCargo.posed(hrec, now, drive))
	var vehicle := not VehicleCargo.is_container(hrec)
	var crew_at := Vector2(float(door.get("x", hrec.get("x", 0.0))), float(door.get("z", hrec.get("z", 0.0))))
	if vehicle:
		var mid := _camp_middle(str(hrec.get("camp_id", camp_of_vehicle(hrec))))
		if mid.is_finite():
			crew_at = mid
	_last_unload_iid = ""
	var pid := _queue_unload_chore(res, float(door.get("x", 0.0)), float(door.get("z", 0.0)),
		vehicle, crew_at)
	if pid.is_empty():
		_unload_retry[hid] = UNLOAD_RETRY_S
		return
	_unload_retry.erase(hid)
	_patch_delivery(hid, {"unload_pending": false, "unload_project": pid,
		"unload_iid": _last_unload_iid})


## Crates of this delivery standing outside, still packed (carried out).
func _delivery_out_crates(dl: Dictionary, hid: String) -> Array:
	var out: Array = []
	for cid in dl.get("crate_ids", []):
		var crec := _placed_prop_layer.find_by_id(str(cid))
		if crec.is_empty() or not bool(crec.get("packed", false)):
			continue
		if crec.get("deploy_home") is Dictionary:
			continue   # the deploy schedule's kit, not this delivery's any more
		if str(crec.get("stowed_in", "")) != hid:
			out.append(crec)
	return out


## Scrubbed back before the vehicle came: the unload is called off and every
## crate that is still a crate goes back in the bay.
func _rewind_unload(hrec: Dictionary, dl: Dictionary) -> void:
	var hid := str(hrec.get("id", ""))
	var proj := str(dl.get("unload_project", ""))
	if not proj.is_empty():
		var sgv: Node = ServiceLocator.graph()
		var bridge: Variant = sgv.call("npc_population_bridge") \
			if sgv != null and sgv.has_method("npc_population_bridge") else null
		if bridge != null and bridge.has_method("cancel_project"):
			bridge.call("cancel_project", str(dl.get("unload_iid", "")), proj, _main)
	var entries: Array = []
	for crec in VehicleCargo.stowed_in(_placed_prop_layer.props, hid):
		entries.append({"id": str((crec as Dictionary).get("id", "")),
			"spec": PlacedPropRuntime.packed_spec_for_record(crec)})
	for crec2 in _delivery_out_crates(dl, hid):
		entries.append({"id": str((crec2 as Dictionary).get("id", "")),
			"spec": PlacedPropRuntime.packed_spec_for_record(crec2)})
	var res := VehicleCargo.restow_patches(hrec, entries)
	var pt: Dictionary = res["patches"]
	for cid in pt:
		var patch: Dictionary = (pt[cid] as Dictionary).duplicate()
		patch["ground_y"] = TerrainSurfaceQuery.ground_height_at(_main, float(patch["x"]), float(patch["z"])) \
			if _main != null else 0.0
		_placed_prop_layer.update_prop(str(cid), patch)
	_patch_delivery(hid, {"unload_pending": true, "unload_project": "", "unload_iid": ""})
	_save_props_and_share()
	_show_props(pt.keys())


func _patch_delivery(hid: String, patch: Dictionary) -> void:
	var hrec := _placed_prop_layer.find_by_id(hid)
	var dv: Variant = hrec.get("delivery")
	if not (dv is Dictionary):
		return
	var d := (dv as Dictionary).duplicate(true)
	d.merge(patch, true)
	_placed_prop_layer.update_prop(hid, {"delivery": d})
	_schedule_prop_layer_save()


## Deleting a cargo host or a vehicle: its crates are set down at its door
## (un-stowed, collision back on), a hitched partner is unhitched, a
## forklift's load is let go of. Runs before the record is removed.
func _release_vehicle_ties(rec: Dictionary) -> void:
	if _main == null or rec.is_empty():
		return
	var pid := str(rec.get("id", ""))
	if not str(rec.get("towing", "")).is_empty() or not str(rec.get("hitched_to", "")).is_empty():
		PlacedVehicle.unhitch_prop(_main, pid)
	if VehicleCargo.is_host(rec):
		var door := VehicleCargo.door_xz(rec)
		var k := 0
		var span := Vector2(1.2, 1.2)
		for crec in VehicleCargo.stowed_in(_placed_prop_layer.props, pid):
			var at := VehicleCargo.overflow_xz(door, k, span) if not door.is_empty() \
				else Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
			k += 1
			var cid := str((crec as Dictionary).get("id", ""))
			_placed_prop_layer.update_prop(cid, {"x": at.x, "z": at.y, "y_offset": 0.0,
				"ground_y": TerrainSurfaceQuery.ground_height_at(_main, at.x, at.y),
				"stowed_in": null, "stow_local": null, "collision_enabled": true})
	var load_id := str(rec.get("fork_load_id", ""))
	if not load_id.is_empty():
		var lrec := _placed_prop_layer.find_by_id(load_id)
		if not lrec.is_empty():
			_placed_prop_layer.update_prop(load_id, {"y_offset": 0.0, "collision_enabled": true})
	for r2 in _placed_prop_layer.props:
		var other: Dictionary = r2
		if str(other.get("fork_load_id", "")) == pid:
			_placed_prop_layer.update_prop(str(other.get("id", "")), {"fork_load_id": null,
				"fork_load_off": null, "fork_lift_m": 0.0})


## Deliver a kit STOWED in a placed living vehicle's cargo bay (VehicleCargo):
## the crates ride in it until the crew unloads them out of its door. {} when
## the vehicle has no bay.
func deliver_kit_in_vehicle(scenario_id: String, vehicle_id: String) -> Dictionary:
	if _placed_prop_layer == null:
		return {}
	var main_now := get_tree().current_scene
	var abs_h := float(main_now.call("get_absolute_hours")) \
		if main_now != null and main_now.has_method("get_absolute_hours") else 0.0
	var res := VehicleCargo.spawn_in_vehicle(_placed_prop_layer, scenario_id, vehicle_id, abs_h)
	if res.is_empty():
		return {}
	_placed_prop_layer.update_prop(vehicle_id, {"camp_id": camp_of_vehicle(_placed_prop_layer.find_by_id(vehicle_id))})
	_save_props_and_share()
	_show_props(res.get("crate_ids", []))
	# Unloaded once it stands in its spot (now, or when it has driven in).
	res["project_id"] = _request_unload(vehicle_id)
	return res


## A delivery is WORK: queue ONE HAUL CHORE PER CRATE (target = the crate
## prop, carry_to = its stamped staging slot, effect = the move_prop that
## actually relocates the record on completion) plus a zero-effect "Delivery
## unloaded" gate depending on all of them — the hook later project phases
## (or a player-authored chore) can depend on. Crates spawn stacked at the
## container door (UnpackScenario v2), so the haul is real: the crew streams
## between the door and the staging rows, visibly carrying. Total labour is
## priced by NpcHaulModel over the real route and split per crate. Silent
## no-op with no population — the player just unpacks by hand.
## `nearest_crew`: the camp nearest the door unloads it and is pinned ALL
## HANDS until it is done (a vehicle arriving at its camp); otherwise the first
## camp with a crew, on its routine (the classic container delivery).
func _queue_unload_chore(spawn_res: Dictionary, cx: float, cz: float,
		nearest_crew: bool = false, crew_at: Vector2 = Vector2.INF) -> String:
	var sgv: Node = ServiceLocator.graph()
	if sgv == null or not sgv.has_method("npc_population_bridge"):
		return ""
	var bridge: Variant = sgv.call("npc_population_bridge")
	if bridge == null:
		return ""
	var crew_pos := crew_at if crew_at.is_finite() else Vector2(cx, cz)
	# The camp nearest the work unloads it (it falls back to the first camp
	# with a crew). A vehicle's crew is always pinned ALL HANDS; any other camp
	# only when it would not work the board on its own (create_site_project).
	var iid := str(bridge.call("nearest_crew_habitat", crew_pos)) \
		if bridge.has_method("nearest_crew_habitat") else str(bridge.call("first_crewable_habitat"))
	if iid.is_empty():
		return ""
	var board: Variant = bridge.call("chore_board_for", iid)
	if board == null:
		return ""
	var crate_ids: Array = spawn_res.get("crate_ids", [])
	if crate_ids.is_empty():
		return ""
	var from := Vector2(cx, cz)
	var roster := maxi(int(bridge.call("roster_size_for", iid)), 1)
	# A vehicle's bay is reached only through its door (SiteProject
	# .fork_fits_door / the slide-to-the-door row).
	var hrec0 := _placed_prop_layer.find_by_id(str(spawn_res.get("container_prop_id", "")))
	var in_vehicle := not hrec0.is_empty() and not VehicleCargo.is_container(hrec0)
	var door_w := float((VehicleCargo.host_bay(hrec0).get("door", {}) as Dictionary).get("w_m", INF)) \
		if in_vehicle else INF
	var crates: Array = []
	for pid in crate_ids:
		var rec := _placed_prop_layer.find_by_id(str(pid))
		var at := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
		var st: Dictionary = rec.get("staging", {})
		var entry := ModelCatalog.find(str(rec.get("model_id", "")))
		# Honest shipping mass + longest dimension drive the TEAM-LIFT crew
		# size per crate (NpcHaulModel.carriers_for via unload_spec_rows).
		var pspec := PlacedPropRuntime.packed_spec_for_record(rec)
		var long_m := maxf(float(pspec.get("w_m", 0.0)),
			maxf(float(pspec.get("d_m", 0.0)), float(pspec.get("h_m", 0.0))))
		crates.append({"pid": str(pid),
			"stage": Vector2(float(st.get("x", at.x)), float(st.get("z", at.y))),
			"rank": int(rec.get("unload_rank", rec.get("delivery_slot", 0))),
			"mass_kg": float(pspec.get("mass_kg", -1.0)),
			"long_m": long_m,
			"handling": str(pspec.get("handling", "")),
			"lift_m": float(rec.get("y_offset", 0.0)),
			"label": str(entry.get("label", rec.get("model_id", "crate")))})
		if in_vehicle:
			(crates[crates.size() - 1] as Dictionary).merge({"pull_to": from, "door_w_m": door_w,
				"load_w_m": minf(float(pspec.get("w_m", 0.0)), float(pspec.get("d_m", 0.0)))})
	# LIFO. This ONE sort serves both strategies: the brigade's stage effects
	# fire in list order, and the round-trip rows take an ascending priority
	# from it — so nobody pulls a crate out from under the one stacked on it.
	crates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("rank", 0)) < int(b.get("rank", 0)))
	# Strategy + rows are pure (SiteProject.unload_spec_rows): round trips =
	# one carry chore per crate; bucket brigade = ONE crew chore with the
	# crates flowing through as stage effects along the relay line.
	var built: Dictionary = SiteProject.unload_spec_rows(crates, from, roster,
		"", nearest_forklift_id(from))
	var rows: Array = built.get("rows", [])
	var centre: Vector2 = built.get("centre", from)
	var project_id := ""
	if bridge.has_method("create_site_project"):
		project_id = str(bridge.call("create_site_project", iid,
			"delivery_unload", I18n.f("Unload delivery ({strategy})", {"strategy": str(built.get("strategy", "")).replace("_", " ")}),
			str(spawn_res.get("container_prop_id", "")), centre, rows,
			{"start_h": 7.0, "end_h": 19.0},
			{"kind": "pos", "x": centre.x, "z": centre.y}, {}))
	if project_id.is_empty():
		push_warning("Delivery unload plan refused — chore board full; asking again shortly")
	else:
		_last_unload_iid = iid
	if not project_id.is_empty() and nearest_crew and bridge.has_method("pin_crew_until_done"):
		bridge.call("pin_crew_until_done", iid, project_id)
	return project_id


## The placed forklift nearest `at` within `max_m`, "" when there is none.
func nearest_forklift_id(at: Vector2, max_m: float = 150.0) -> String:
	if _placed_prop_layer == null:
		return ""
	var best := ""
	var best_d := max_m
	for r in _placed_prop_layer.props:
		if not (r is Dictionary):
			continue
		var rec: Dictionary = r
		if str(rec.get("model_id", "")) != ForkliftBuilder.MODEL_ID:
			continue
		var d := at.distance_to(Vector2(float(rec.get("x", 0.0)),
			float(rec.get("z", 0.0))))
		if d < best_d:
			best_d = d
			best = str(rec.get("id", ""))
	return best


func is_prop_packed(prop_id: String) -> bool:
	if _placed_prop_layer == null:
		return false
	return bool(_placed_prop_layer.find_by_id(prop_id).get("packed", false))


func update_prop_record(prop_id: String, patch: Dictionary) -> void:
	if _placed_prop_layer == null:
		return
	var light_from: Dictionary = {}
	if LightHosts.patch_moves(patch):
		light_from = _placed_prop_layer.find_by_id(prop_id).duplicate(true)
	if not _placed_prop_layer.update_prop(prop_id, patch):
		return
	if patch.has(PlacedPropHosts.KEY):
		PlacedPropHosts.invalidate()
	elif _main != null and PlacedPropHosts.patch_moves(patch):
		PlacedPropHosts.relink(_main, prop_id)
	if not light_from.is_empty() and _main != null:
		PlacedLightService.follow_prop(_main, prop_id, light_from, _placed_prop_layer.find_by_id(prop_id))
	# What stands on it comes along; every node is rebuilt below.
	if _main != null and PlacedPropHosts.patch_moves(patch):
		PlacedPropHosts.follow(_main, prop_id, 0, PlacedPropHosts.NODES_NONE)
	_save_props_and_share()
	_attach_buildings()
	_rebuild_placed_props()


## --- fire: the burn record rides the prop ------------------------------------
## Written by FireNode (ignition, extinguisher holds, going out) and the prop
## editor (durations). QUIET: no prop rebuild — a rebuild frees every prop
## node, and spraying writes this once a second. The save is debounced.
## A gift station's open record (F-041 P13): [[from_h, to_h]] and the latest
## hour it covers. Quiet, like the burn record.
func set_prop_gift_record(prop_id: String, open: Array, until_h: float) -> void:
	if _placed_prop_layer == null or prop_id.is_empty():
		return
	if not _placed_prop_layer.update_prop(prop_id, {"gift_open": open.duplicate(true), "gift_open_until": until_h}):
		return
	_schedule_prop_layer_save()


func set_prop_burn_record(prop_id: String, burn: Dictionary) -> void:
	if _placed_prop_layer == null or prop_id.is_empty():
		return
	if not _placed_prop_layer.update_prop(prop_id, {"burn": burn.duplicate(true)}):
		return
	_schedule_prop_layer_save()


## The player's chosen durations for a fire that has NOT started yet
## ({climb_h, bonfire_h, ember_h}, any subset); {} clears it. FireNode reads
## it over the geometry estimate at ignition. Quiet, like the burn record.
func set_prop_fire_plan(prop_id: String, plan: Dictionary) -> void:
	if _placed_prop_layer == null or prop_id.is_empty():
		return
	var rec := _placed_prop_layer.find_by_id(prop_id)
	if rec.is_empty():
		return
	if plan.is_empty():
		rec.erase("fire_plan")
	else:
		rec["fire_plan"] = plan.duplicate(true)
	_schedule_prop_layer_save()


## A copy of a prop record (already offset by the caller) as a new free prop.
## Returns the new id, "" when the layer is full.
func duplicate_prop_record(copy: Dictionary, rebuild: bool = true) -> String:
	if _placed_prop_layer == null or copy.is_empty():
		return ""
	var source_id := _duplicate_source_id(copy)
	var mid := str(copy.get("model_id", ""))
	var new_id := _placed_prop_layer.add_free_prop(mid, float(copy.get("x", 0.0)),
		float(copy.get("y_offset", 0.0)), float(copy.get("z", 0.0)),
		float(copy.get("yaw", 0.0)), float(copy.get("pitch", 0.0)),
		float(copy.get("roll", 0.0)), float(copy.get("scale", 1.0)))
	if new_id.is_empty():
		return ""
	var patch := copy.duplicate(true)
	for k in ["id", "type", "model_id", "x", "y_offset", "z", "yaw", "pitch", "roll", "scale",
			"y", "ground_y", "building_idx",
			# A copy is its own thing: no delivery, hitch, schedule or load.
			"delivery", "towing", "hitched_to", "arrival", "departure", "fork_load_id",
			"stowed_in", "stow_local", "unload_rank", "delivery_id", "delivery_slot", "camp_id",
			"dup_of",
			# Nor does it serve the restroom / shower area its source was
			# placed for (it is tagged a space of its own).
			"restroom_for", "showers_for"]:
		patch.erase(k)
	if not patch.is_empty():
		_placed_prop_layer.update_prop(new_id, patch)
	if _main != null:
		_duplicate_hosted(source_id, new_id, copy)
	if rebuild:
		_save_props_and_share()
		_rebuild_placed_props()
	return new_id


## The record a duplicate was copied from: its "dup_of" (or "id"), else the
## nearest record of the same model with parts on it whose other keys match
## the copy (the prop editor erases the id before handing the copy over).
## "" = none.
func _duplicate_source_id(copy: Dictionary) -> String:
	for k in ["dup_of", "id"]:
		var sid := str(copy.get(k, ""))
		if not sid.is_empty() and not _placed_prop_layer.find_by_id(sid).is_empty():
			return sid
	var skip := ["id", "x", "y", "z", "y_offset", "yaw", "pitch", "roll", "scale", "ground_y",
		"burn", "graph_item_id", "stowed_in", "stow_local", "packed", "build_state", "build_run",
		"delivery", "camp_id", "dup_of"]
	var mid := str(copy.get("model_id", ""))
	var at := Vector2(float(copy.get("x", 0.0)), float(copy.get("z", 0.0)))
	var best := ""
	var best_d := INF
	for rec in _placed_prop_layer.props:
		if not (rec is Dictionary) or str((rec as Dictionary).get("model_id", "")) != mid:
			continue
		var r := rec as Dictionary
		if PlacedPropHosts.owned_children(_placed_prop_layer, str(r.get("id", ""))).is_empty():
			continue
		var same := true
		for k in copy:
			if not (k in skip) and str(r.get(k)) != str(copy[k]):
				same = false
				break
		if not same:
			continue
		var d := at.distance_to(Vector2(float(r.get("x", 0.0)), float(r.get("z", 0.0))))
		if d < best_d:
			best_d = d
			best = str(r.get("id", ""))
	return best


## A duplicate's host links: a copied child keeps its host, at its own new
## spot; the source's own parts (owned children) are copied onto the copy at
## the same place in its frame.
func _duplicate_hosted(source_id: String, new_id: String, copy: Dictionary) -> void:
	var host := PlacedPropHosts.host_of(copy)
	if not host.is_empty():
		PlacedPropHosts.attach(_main, new_id, host, PlacedPropHosts.is_owned(copy))
	if source_id.is_empty() or source_id == new_id:
		return
	var new_xf := PlacedPropHosts.record_frame(_main, _placed_prop_layer.find_by_id(new_id))
	for cid in PlacedPropHosts.owned_children(_placed_prop_layer, source_id):
		var crec := _placed_prop_layer.find_by_id(str(cid))
		var link := PlacedPropHosts.link_of(crec)
		if crec.is_empty() or not (link.get("local") is Array):
			continue
		var ccopy := crec.duplicate(true)
		for k in ["burn", "graph_item_id", "build_state", "build_run"]:
			ccopy.erase(k)
		ccopy.merge(PlacedPropHosts.child_patch(_main, crec,
			PlacedPropHosts.carried(PlacedPropHosts.in_host(new_xf, _placed_prop_layer.find_by_id(new_id), crec), link["local"])), true)
		ccopy["dup_of"] = str(cid)
		ccopy[PlacedPropHosts.KEY] = {"kind": "prop", "id": new_id,
			"local": (link["local"] as Array).duplicate(), "owned": true}
		duplicate_prop_record(ccopy, false)
	PropModelLights.duplicate_for_prop(_main, source_id, new_id)


## Restore / "forget the fire": the FireNode disposes itself on its next frame.
func clear_prop_burn_record(prop_id: String) -> void:
	if _placed_prop_layer == null or prop_id.is_empty():
		return
	var rec := _placed_prop_layer.find_by_id(prop_id)
	if rec.is_empty() or not rec.has("burn"):
		return
	rec.erase("burn")
	_schedule_prop_layer_save()


## --- scheduled burns ---------------------------------------------------------
## A burn record with an ignition hour in the future IS a scheduled burn: the
## FireNode draws "nothing yet" until the clock crosses it, then the whole fire
## plays, and scrubbing back un-burns the structure. These keep that record
## and give the timeline its flags.

## Burn flags for the timeline: [{id "burn:<prop>", prop_id, at_h, label}].
func scheduled_burns() -> Array:
	var out: Array = []
	if _placed_prop_layer == null:
		return out
	for rec in placed_prop_records():
		if not (rec is Dictionary) or not FireTimeline.is_record((rec as Dictionary).get("burn", null)):
			continue
		var pid := str((rec as Dictionary).get("id", ""))
		var entry := ModelCatalog.find(str((rec as Dictionary).get("model_id", "")))
		out.append({"id": "burn:%s" % pid, "prop_id": pid,
			"at_h": float(((rec as Dictionary)["burn"] as Dictionary).get("ignited_h", 0.0)),
			"label": str(entry.get("label", "structure"))})
	return out


## Schedule (or retime) a prop's burn to start at abs sim hour `at_h`. A new
## burn takes the player's fire plan over the geometry estimate; a retimed one
## keeps its durations but forgets extinguisher holds and being put out.
func schedule_prop_burn(prop_id: String, at_h: float) -> bool:
	if _placed_prop_layer == null or prop_id.is_empty():
		return false
	var rec := _placed_prop_layer.find_by_id(prop_id)
	if rec.is_empty():
		return false
	var burn: Dictionary
	if FireTimeline.is_record(rec.get("burn", null)):
		burn = (rec["burn"] as Dictionary).duplicate(true)
		burn["ignited_h"] = at_h
		burn["holds"] = []
		burn["out_h"] = -1.0
		burn.erase("ignite_pos")
	else:
		var est: Dictionary = {}
		var prop := _find_placed_prop_node(prop_id) as PlacedProp
		if prop != null:
			est = FireNode.estimate_for_prop(prop, rec)
		var plan: Dictionary = rec["fire_plan"] if rec.get("fire_plan") is Dictionary else {}
		est = FireNode._with_plan(est, plan)
		burn = FireTimeline.make(at_h, est, est.get("auto_est", est))
	_placed_prop_layer.update_prop(prop_id, {"burn": burn})
	_schedule_prop_layer_save()
	_sync_prop_fires()
	return true


## Take a scheduled / running burn away and stand the structure back up.
func cancel_prop_burn(prop_id: String) -> void:
	var prop := _find_placed_prop_node(prop_id) as PlacedProp
	if prop != null:
		prop.restore_after_burn()
	clear_prop_burn_record(prop_id)


var _prop_layer_save_pending := false
## Persist the prop layer AND tell a multiplayer session a person changed it
## (deletes, duplicates, editor commits, pack / unpack used to reach the other
## players only on the 12 s full resync). The session ignores calls made while
## it is applying a change it received, so this cannot echo.
func _save_props_and_share() -> void:
	_placed_prop_layer.save(_lat, _lon)
	PlacedPropService._notify_mp_props_edited()


func _schedule_prop_layer_save() -> void:
	if _prop_layer_save_pending:
		return
	_prop_layer_save_pending = true
	var tree := get_tree()
	if tree == null:
		_flush_prop_layer_save()
		return
	tree.create_timer(1.0).timeout.connect(_flush_prop_layer_save)


func _flush_prop_layer_save() -> void:
	_prop_layer_save_pending = false
	if _placed_prop_layer != null:
		_placed_prop_layer.save(_lat, _lon)


## World save / exit (WorldSession): write anything still waiting on a
## debounce timer — a timer created on the SceneTree dies with a scene change,
## so a pending save would otherwise be lost on "Exit to menu".
func flush_world_state() -> void:
	if not _built:
		return
	if _prop_layer_save_pending:
		_flush_prop_layer_save()
	if _ruins != null and is_instance_valid(_ruins):
		_ruins.flush()


## Bulk hide/show every generic placeholder twin (generic_box / generic_tank) from
## the 3D world — the "conceptual storage not ready for 3D" case. Returns the count
## affected. One save + rebuild for the whole batch.
func set_placeholder_twins_hidden(hidden: bool) -> int:
	if _placed_prop_layer == null:
		return 0
	var n := 0
	for rec in _placed_prop_layer.props:
		if not (rec is Dictionary):
			continue
		var mid := str((rec as Dictionary).get("model_id", ""))
		if mid == ModelCatalog.GENERIC_BOX_ID or mid == ModelCatalog.GENERIC_TANK_ID:
			if _placed_prop_layer.update_prop(str((rec as Dictionary).get("id", "")),
					{"hidden_3d": hidden}):
				n += 1
	if n > 0:
		_placed_prop_layer.save(_lat, _lon)
		_rebuild_placed_props()
	return n


func preview_prop(prop_id: String, patch: Dictionary) -> void:
	if _main == null or _placed_prop_layer == null:
		return
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return
	var root := terrain.get_node_or_null("PlacedProps")
	if root == null:
		return
	for child in root.get_children():
		if child is PlacedProp and str((child as PlacedProp).prop_id) == prop_id:
			var saved := _placed_prop_layer.find_by_id(prop_id)
			var rec := saved.duplicate(true)
			rec.merge(patch, true)
			PlacedPropRuntime.apply_record_to_prop(child as PlacedProp, rec, Callable(self, "_ground_height_at"))
			# The lights on it follow the preview (their records move on commit).
			PlacedLightService.follow_prop(_main, prop_id, saved, rec, false)
			# So do the props standing on it (nodes only; records on commit).
			PlacedPropHosts.preview(_main, prop_id, PlacedPropHosts.record_frame(_main, rec))
			return


func save_prop_from_node(prop: PlacedProp) -> void:
	if _placed_prop_layer == null or prop == null:
		return
	var patch := prop.get_record_patch_from_node(Callable(self, "_ground_height_at"))
	var cur := _placed_prop_layer.find_by_id(prop.prop_id)
	if StructureEarthworks.is_on(cur):
		# A structure that shapes the ground seats at its own grade (minus its
		# sink) wherever it is dragged: a drag moves it, never re-heights it
		# off the floor of its own opening.
		patch["y_offset"] = float(cur.get("y_offset", 0.0))
	var light_from := _placed_prop_layer.find_by_id(prop.prop_id).duplicate(true)
	_placed_prop_layer.update_prop(prop.prop_id, patch)
	if _main != null:
		PlacedPropHosts.relink(_main, prop.prop_id)
		PlacedLightService.follow_prop(_main, prop.prop_id, light_from, _placed_prop_layer.find_by_id(prop.prop_id))
		# The props standing on it are carried to where it was dropped.
		PlacedPropHosts.follow(_main, prop.prop_id)
	# One undo entry per finished drag (grab and Move both end here).
	record_prop_move(prop.prop_id, PropMoveHistory.pose_of(light_from),
		PropMoveHistory.pose_of(_placed_prop_layer.find_by_id(prop.prop_id)), light_from)
	_save_props_and_share()


## Push a finished move onto the session undo stack (no-op when nothing changed).
func record_prop_move(prop_id: String, before: Dictionary, after: Dictionary, rec: Dictionary = {}) -> void:
	if rec.is_empty() and _placed_prop_layer != null:
		rec = _placed_prop_layer.find_by_id(prop_id)
	_prop_moves.push(prop_id, before, after, _prop_label(rec))


## The same for a change kept in a record key (a counter moved in its kitchen).
func record_prop_patch(prop_id: String, before: Dictionary, after: Dictionary, label: String) -> void:
	_prop_moves.push_patch(prop_id, before, after, label)


static func _prop_label(rec: Dictionary) -> String:
	var s := str(rec.get("label", ""))
	if s.is_empty():
		s = str(rec.get("model_id", "")).replace("_", " ")
	return s if not s.is_empty() else "prop"


func _prop_move_alive(prop_id: String) -> bool:
	return _placed_prop_layer != null and not _placed_prop_layer.find_by_id(prop_id).is_empty()


## Ctrl+Z / Ctrl+Y (also Ctrl+Shift+Z) for prop moves. Answers only when no
## tool that owns its own undo is open. True when the key was ours.
func _try_prop_move_undo(event: InputEvent) -> bool:
	if not (event is InputEventKey):
		return false
	var k := event as InputEventKey
	if not k.pressed or k.echo or not k.is_command_or_control_pressed() or k.alt_pressed:
		return false
	var code := k.physical_keycode if k.physical_keycode != 0 else k.keycode
	var redo := false
	if code == KEY_Y and not k.shift_pressed:
		redo = true
	elif code == KEY_Z:
		redo = k.shift_pressed
	else:
		return false
	if _reposition_prop != null or _main == null or _placed_prop_layer == null:
		return false
	# Tools with their own Ctrl+Z keep it.
	var ov: String = CursorController.tool_overlay_name()
	if ov != "" and ov != "placed_prop_edit":
		return false
	for ui in [_terrain_edit_ui, _vegetation_edit_ui, _camp_scatter_ui]:
		if ui != null and is_instance_valid(ui) and ui.visible:
			return false
	if _placed_props_ui != null and _placed_props_ui.has_method("is_panel_open") \
			and bool(_placed_props_ui.call("is_panel_open")):
		return false
	var sgv := _find_system_graph_view()
	if sgv != null and sgv is CanvasItem and (sgv as CanvasItem).visible:
		return false
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		return false
	apply_prop_move_history(redo)
	return true


## Undo (or redo) the newest move. Applies the pose through the ordinary move
## path, so lights, hosted props, cargo, earthworks and the graph node follow.
func apply_prop_move_history(redo: bool) -> bool:
	var alive := Callable(self, "_prop_move_alive")
	var e: Dictionary = _prop_moves.redo(alive) if redo else _prop_moves.undo(alive)
	if e.is_empty():
		if _main != null and _main.has_method("show_toast"):
			_main.call("show_toast", "Nothing to redo" if redo else "Nothing to undo")
		return false
	var pid := str(e["id"])
	var pose: Dictionary = (e["after"] if redo else e["before"]).duplicate(true)
	if str(_placed_prop_layer.find_by_id(pid).get("type", "")) == "osm":
		update_prop_record(pid, pose)
	else:
		PlacedPropService.update_prop_record(_main, pid, pose, true)
		var host: Variant = _placed_prop_layer.find_by_id(pid).get("mount_host")
		if host is Dictionary:
			HouseServices.touch(_main, str((host as Dictionary).get("id", "")))
	if _main != null and _main.has_method("show_toast"):
		_main.call("show_toast", "%s: %s" % ["Move redone" if redo else "Move undone", str(e["label"])])
	return true


# ---------------------------------------------------------------------------
# .esim site-layer collect / apply (portable design package — Phases 0–1)
# ---------------------------------------------------------------------------

## Snapshot shareable per-site layers (no DEM/imagery/sculpt binaries).
func collect_esim_site_layers() -> Dictionary:
	var soi_blob: Dictionary = {}
	var soi := get_node_or_null("/root/SoiService")
	if soi == null:
		var tree := get_tree()
		if tree != null:
			soi = tree.root.get_node_or_null("SoiService")
	if soi != null and soi.has_method("collect_save_state"):
		soi_blob = soi.call("collect_save_state")

	var props_blob := {"version": 1, "props": []}
	if _placed_prop_layer != null:
		props_blob = _placed_prop_layer.serialize()

	var styles_blob := {"version": 1, "styles": {}}
	if _building_style_layer != null:
		styles_blob = _building_style_layer.serialize()

	var veg_blob: Dictionary = {}
	if _vegetation_layer != null:
		veg_blob = _vegetation_layer.serialize()

	var veg_style_blob: Dictionary = {}
	if not _veg_style.is_empty():
		veg_style_blob = VegetationStyleConfig.to_serializable(_veg_style)

	var auto_edits_blob: Dictionary = {}
	if _auto_veg_edits != null:
		auto_edits_blob = _auto_veg_edits.serialize()

	return {
		"soi": soi_blob,
		"placed_props": props_blob,
		"building_styles": styles_blob,
		"ruins": ruins().layer.serialize(),
		"city": {CityLayer.STREETS: city().streets_on()},
		"vegetation": veg_blob,
		"vegetation_style": veg_style_blob,
		"auto_veg_edits": auto_edits_blob,
		"user_water": _serialize_user_water(),
		"water_features": _water_network().layer.serialize() if _water_network() != null else {},
	}


## Apply .esim sidecars onto the current map and optionally rebuild world meshes.
func apply_esim_site_layers(layers: Dictionary, options: Dictionary = {}) -> Dictionary:
	if layers.is_empty():
		return {"ok": false, "error": "Empty site layers"}
	var rebuild := bool(options.get("rebuild", true))
	var applied: Array = []

	var soi_blob: Dictionary = layers.get("soi", {}) as Dictionary
	if not soi_blob.is_empty():
		var soi := get_tree().root.get_node_or_null("SoiService") if get_tree() != null else null
		if soi != null and soi.has_method("apply_save_state"):
			soi.call("apply_save_state", soi_blob)
			applied.append("soi")

	var props_blob: Dictionary = layers.get("placed_props", {}) as Dictionary
	if not props_blob.is_empty():
		if _placed_prop_layer == null:
			_placed_prop_layer = PlacedPropLayer.create_empty()
		_placed_prop_layer.deserialize(props_blob)
		_placed_prop_layer.save(_lat, _lon)
		applied.append("placed_props")

	var styles_blob: Dictionary = layers.get("building_styles", {}) as Dictionary
	if not styles_blob.is_empty():
		if _building_style_layer == null:
			_building_style_layer = BuildingStyleLayer.create_empty()
		_building_style_layer.deserialize(styles_blob)
		_building_style_layer.save(_lat, _lon)
		applied.append("building_styles")

	var ruins_blob: Dictionary = layers.get("ruins", {}) as Dictionary
	if not ruins_blob.is_empty():
		ruins().layer.replace_with(ruins_blob)
		applied.append("ruins")

	var city_blob: Dictionary = layers.get("city", {}) as Dictionary
	if city_blob.has(CityLayer.STREETS):
		city().set_streets(bool(city_blob[CityLayer.STREETS]))
		applied.append("city")

	var veg_blob: Dictionary = layers.get("vegetation", {}) as Dictionary
	if not veg_blob.is_empty():
		if _vegetation_layer == null:
			_vegetation_layer = VegetationLayer.create_empty()
		_vegetation_layer.deserialize(veg_blob)
		_vegetation_layer.save(_lat, _lon)
		applied.append("vegetation")

	var veg_style_blob: Dictionary = layers.get("vegetation_style", {}) as Dictionary
	if not veg_style_blob.is_empty():
		var style := VegetationStyleConfig.from_serializable(veg_style_blob)
		_veg_style = VegetationStyleConfig.apply_patch(
			VegetationStyleConfig.load_merged(_lat, _lon), style)
		VegetationStyleConfig.save_map(_lat, _lon, _veg_style)
		applied.append("vegetation_style")

	var auto_blob: Dictionary = layers.get("auto_veg_edits", {}) as Dictionary
	if not auto_blob.is_empty():
		if _auto_veg_edits == null:
			_auto_veg_edits = AutoVegetationEdits.create_empty()
		_auto_veg_edits.deserialize(auto_blob)
		_auto_veg_edits.save(_lat, _lon)
		applied.append("auto_veg_edits")

	var water_blob: Dictionary = layers.get("user_water", {}) as Dictionary
	if not water_blob.is_empty():
		_deserialize_user_water(water_blob)
		_save_user_water()
		_refresh_water_data()
		applied.append("user_water")

	# Streams, OSM overrides and water settings — the carve regenerates from
	# them, so the channel tiles never travel in the package.
	var wf_blob: Dictionary = layers.get("water_features", {}) as Dictionary
	if not wf_blob.is_empty() and _water_network() != null:
		var wn := _water_network()
		wn.layer.deserialize(wf_blob)
		wn.save_layer()
		wn.invalidate_cache()
		applied.append("water_features")

	if rebuild and _built:
		if "building_styles" in applied or "placed_props" in applied:
			_attach_buildings()
		if "placed_props" in applied:
			_rebuild_placed_props()
		if "vegetation" in applied or "vegetation_style" in applied \
				or "auto_veg_edits" in applied:
			call_deferred("_rebuild_vegetation")
			if _auto_veg_generated:
				call_deferred("_full_regenerate_auto_vegetation_async")
		if "user_water" in applied or "water_features" in applied:
			call_deferred("_attach_water")
		if "water_features" in applied:
			_request_water_network_rebuild(true)

	return {"ok": true, "applied": applied}


func _serialize_user_water() -> Dictionary:
	var ponds: Array = []
	for rec in _user_water_data:
		if not (rec is Dictionary):
			continue
		var pts: PackedVector2Array = (rec as Dictionary).get("points", PackedVector2Array())
		var arr: Array = []
		for p in pts:
			arr.append([p.x, p.y])
		var out := {"tag": str((rec as Dictionary).get("tag", "")), "points": arr}
		if (rec as Dictionary).has("level_m"):
			out["level_m"] = float((rec as Dictionary)["level_m"])
		if (rec as Dictionary).has("capacity_l"):
			out["capacity_l"] = float((rec as Dictionary)["capacity_l"])
		if (rec as Dictionary).has("label"):
			out["label"] = str((rec as Dictionary)["label"])
		ponds.append(out)
	return {"version": 1, "ponds": ponds}


func _deserialize_user_water(data: Dictionary) -> void:
	_user_water_data = []
	for raw in data.get("ponds", []) as Array:
		if not (raw is Dictionary):
			continue
		var d: Dictionary = raw as Dictionary
		var pts := PackedVector2Array()
		for p in d.get("points", []) as Array:
			if p is Array and (p as Array).size() >= 2:
				pts.append(Vector2(float(p[0]), float(p[1])))
			elif p is Vector2:
				pts.append(p)
		if pts.size() < 3:
			continue
		var rec := {
			"points": pts,
			"kind": "pond",
			"tag": str(d.get("tag", "")),
			"user": true,
		}
		if d.has("level_m"):
			rec["level_m"] = float(d["level_m"])
		if d.has("capacity_l"):
			rec["capacity_l"] = float(d["capacity_l"])
		if d.has("label"):
			rec["label"] = str(d["label"])
		_user_water_data.append(rec)


## Enter click-to-move for a placed prop (edit-UI Move button). The real node
## follows the crosshair terrain hit; LMB confirms, Esc cancels. Camera XZ
## lerps toward the prop while active (drone or player).
func begin_prop_reposition(prop_id: String) -> void:
	if prop_id.is_empty() or _main == null:
		return
	_cancel_prop_reposition()
	var prop := _find_placed_prop_node(prop_id)
	if prop == null:
		return
	_reposition_prop = prop
	_reposition_valid = false
	_reposition_cam_follow = true
	prop.set_collision_enabled(false)
	if prop.has_method("on_focus_exit"):
		var player := _main.get_node_or_null("Player")
		prop.on_focus_exit(player)
	_clear_placed_prop_focus()
	if _placed_prop_edit_ui != null and _placed_prop_edit_ui.has_method("close"):
		_placed_prop_edit_ui.call("close")
	CursorController.request_modal("prop_reposition", Callable(self, "_cancel_prop_reposition"))


func _find_placed_prop_node(prop_id: String) -> PlacedProp:
	if _main == null or prop_id.is_empty():
		return null
	var terrain := _main.get_node_or_null("Terrain") as Node3D
	if terrain == null:
		return null
	var root := terrain.get_node_or_null("PlacedProps")
	if root == null:
		return null
	for child in root.get_children():
		if child is PlacedProp and str((child as PlacedProp).prop_id) == prop_id:
			return child as PlacedProp
	return null


func _tick_prop_reposition(delta: float) -> void:
	if _reposition_prop == null or not is_instance_valid(_reposition_prop):
		_reposition_prop = null
		CursorController.release_modal("prop_reposition")
		return
	var cam := _active_world_camera()
	if cam == null:
		return
	var hit := TerrainSurfaceQuery.raycast_ground_at_camera(_main, cam)
	if hit.is_empty():
		_reposition_valid = false
	else:
		var pos: Vector3 = hit["position"] as Vector3
		var model := _reposition_prop.get_node_or_null("ModelRoot") as Node3D
		var foot_y := ModelCatalog.foot_local_y(_reposition_prop.model_id)
		var ws := model.scale.x if model != null else 1.0
		_reposition_prop.global_position = Vector3(pos.x, pos.y - foot_y * ws, pos.z)
		_reposition_valid = true
	if _reposition_cam_follow:
		_follow_camera_toward_prop(delta, _reposition_prop.global_position)


func _active_world_camera() -> Camera3D:
	if _main == null:
		return null
	var vp_cam := get_viewport().get_camera_3d() if get_viewport() != null else null
	if vp_cam != null:
		return vp_cam
	var player := _main.get_node_or_null("Player")
	if player != null:
		var pc := player.get_node_or_null("CameraArm/Camera3D") as Camera3D
		if pc != null:
			return pc
	return null


func _follow_camera_toward_prop(delta: float, target: Vector3) -> void:
	if _main == null:
		return
	var t := clampf(delta * REPOSITION_FOLLOW_LERP, 0.0, 1.0)
	var drone := _main.get_node_or_null("FPVDrone") as Node3D
	var player := _main.get_node_or_null("Player") as Node3D
	var body: Node3D = null
	if drone != null and bool(drone.get("is_mounted")):
		body = drone
	elif player != null:
		body = player
	if body == null:
		return
	var gp := body.global_position
	body.global_position = Vector3(
		lerpf(gp.x, target.x, t),
		gp.y,
		lerpf(gp.z, target.z, t))


func _confirm_prop_reposition() -> void:
	var prop := _reposition_prop
	_reposition_prop = null
	CursorController.release_modal("prop_reposition")
	if prop == null or not is_instance_valid(prop):
		return
	if _reposition_valid:
		save_prop_from_node(prop)
		# Keep any bound 2D graph node's site/elevation coords in sync (D).
		var pid := str(prop.prop_id)
		var sgv := _find_system_graph_view()
		if sgv != null and pid != "" and sgv.has_method("sync_site_from_prop"):
			sgv.call_deferred("sync_site_from_prop", pid)
	rebuild_placed_props()


func _cancel_prop_reposition() -> void:
	if _reposition_prop == null:
		CursorController.release_modal("prop_reposition")
		return
	_reposition_prop = null
	_reposition_valid = false
	CursorController.release_modal("prop_reposition")
	rebuild_placed_props()


## Keep only OSM footprints that touch the hi-res centre square (building meshes).
static func _features_intersecting_square(features: Array, half_m: float) -> Array:
	var out: Array = []
	for item in features:
		if not (item is Dictionary):
			continue
		var pts: PackedVector2Array = (item as Dictionary).get("points", PackedVector2Array())
		if _polygon_intersects_square(pts, half_m):
			out.append(item)
	return out


static func _polygon_intersects_square(poly: PackedVector2Array, half_m: float) -> bool:
	if poly.is_empty():
		return false
	for p in poly:
		if absf(p.x) <= half_m and absf(p.y) <= half_m:
			return true
	var cx := 0.0
	var cz := 0.0
	for p in poly:
		cx += p.x
		cz += p.y
	cx /= float(poly.size())
	cz /= float(poly.size())
	return absf(cx) <= half_m and absf(cz) <= half_m


## ---------------------------------------------------------------------------
## Temporary floor + loading overlay (Phase 5 multi-stage progress)
## ---------------------------------------------------------------------------

func _begin_load_ui() -> void:
	_load_ui_active = true
	_load_hint = ""
	_load_fast_path = TerrainCacheSettings.has_warm_cache(_lat, _lon)
	_detail_img_resolved = false
	_load_progress = TerrainLoadProgress.new()
	_load_overlay = TerrainLoadOverlay.new()
	var ui_layer := _main.get_node_or_null("UILayer") if _main != null else null
	var host: Node = ui_layer if ui_layer != null else self
	host.add_child(_load_overlay)
	var title := I18n.f("Loading {map}", {"map": SitePrivacy.place(_map_label, "map")}) if not _map_label.is_empty() else "Loading map"
	_load_overlay.setup(title)
	_load_overlay.dismissed.connect(_on_load_overlay_dismissed)
	if _from_globe_transition or GlobeLaunchTransition.is_active():
		_load_overlay.enter_compact_mode()
		_load_overlay.visible = false
	if _load_fast_path:
		_load_overlay.set_progress(0.0, "Loading from cache", "Previously fetched data on this PC")
	_update_load_ui()


## Live progress snapshot for GlobeLaunchTransition's unified descent HUD.
func load_progress_state() -> Dictionary:
	return {
		"fraction": _load_progress.fraction() if _load_progress != null else (1.0 if load_completed else 0.0),
		"stage": _load_progress.active_label() if _load_progress != null else ("Ready" if load_completed else ""),
		"hint": _load_hint,
		"built": _built,
		"load_completed": load_completed,
		"auto_veg_ready": auto_veg_ready,
	}


func on_globe_transition_finished() -> void:
	_from_globe_transition = false
	if _load_overlay != null and is_instance_valid(_load_overlay):
		if not _load_ui_active:
			_load_overlay.dismiss_now()
		else:
			_load_overlay.enter_compact_mode()
			_load_overlay.visible = true


func _on_load_overlay_dismissed() -> void:
	_load_overlay = null
	_load_progress = null


func _load_progress_mark_done(stage: String) -> void:
	if _load_progress != null:
		_load_progress.mark_done(stage)


func _resolve_detail_imagery() -> void:
	if _detail_img_resolved:
		return
	_detail_img_resolved = true
	_load_progress_mark_done("detail_img")
	_check_load_complete()


## Load-phase memory/VRAM trace. Silent exits during load are almost always a GPU
## TDR or VRAM/RAM exhaustion; this prints the resident footprint at each stage so
## a crashing run leaves a breadcrumb of where the budget blew up. Look for the
## last line printed before the process disappears.
func _log_load_mem(tag: String) -> void:
	if not DEBUG_LOAD:
		return
	var vram := float(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)) / 1048576.0
	var tex := float(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)) / 1048576.0
	print("TerrainLoader[mem] %-22s vram=%.1f MB tex=%.1f MB static=%.1f MB" % [
		tag, vram, tex, OS.get_static_memory_usage() / 1048576.0])


func _update_load_ui(hint: String = "") -> void:
	if not _load_ui_active or _load_overlay == null or _load_progress == null:
		return
	if not hint.is_empty():
		_load_hint = hint
	_load_overlay.set_progress(
		_load_progress.fraction(), _load_progress.active_label(), _load_hint)


func _check_load_complete() -> void:
	if _load_sequence_active:
		return
	if not _load_ui_active or _load_overlay == null or _load_progress == null:
		return
	_update_load_ui()
	if _load_progress.is_complete():
		_load_ui_active = false
		if _from_globe_transition or GlobeLaunchTransition.is_active():
			_load_overlay.dismiss_now()
		else:
			_load_overlay.show_map_loaded(_load_fast_path)
		print("TerrainLoader: map loaded")
		_log_load_mem("map loaded")
		if _auto_veg_scatter_pending:
			_auto_veg_scatter_pending = false
			var regen := _auto_veg_scatter_regen
			call_deferred("_run_auto_veg_generate", regen)
		if _manual_veg_pending:
			call_deferred("_start_manual_veg_rebuild")
		call_deferred("_refresh_field_rows")
		call_deferred("_maybe_schedule_fps_autodrop")


## Phase 4: one-shot performance safety net. If the settled post-load frame
## rate averages under 45 fps, drop the graphics preset ONE level and remember
## having done so (perf_prefs.cfg) — never fight the player more than once.
## Skipped headless and under the playtest harness (frozen-clock captures
## would give meaningless readings and mutate the player's preset).
const _VEG_AUTODROP_FLAG := "veg_auto_dropped"
const _VEG_AUTODROP_MIN_FPS := 45.0


func _maybe_schedule_fps_autodrop() -> void:
	if DisplayServer.get_name() == "headless" or _main == null:
		return
	var ph := get_node_or_null("/root/PlaytestHarness")
	if ph != null and bool(ph.get("_active")):
		return
	var cfg := ConfigFile.new()
	cfg.load(RenderProfile.PERF_PREFS_CFG)
	if bool(cfg.get_value("render", _VEG_AUTODROP_FLAG, false)):
		return
	var q := 2
	if _main.get("graphics_quality") != null:
		q = int(_main.get("graphics_quality"))
	if q <= RenderProfile.QUALITY_LOW:
		return
	# Let the load burst settle, then average real frames for 5 s.
	await get_tree().create_timer(20.0).timeout
	if not _built:
		return
	var sum := 0.0
	var n := 0
	for _i in 5:
		await get_tree().create_timer(1.0).timeout
		if not _built:
			return
		sum += Performance.get_monitor(Performance.TIME_FPS)
		n += 1
	if n == 0 or sum / float(n) >= _VEG_AUTODROP_MIN_FPS:
		return
	var new_q := q - 1
	if _main.has_method("set_graphics_quality_level"):
		_main.call("set_graphics_quality_level", new_q)
	# A hand-picked MSAA above the new preset's comes down with it: 8x alone
	# was 12 ms of Mount Vernon's frame.
	var msaa_note := ""
	var preset_msaa := int(RenderProfile.graphics_profile(new_q).get("msaa", 0))
	if _main.get("msaa_level") != null and int(_main.get("msaa_level")) > preset_msaa \
			and _main.has_method("set_msaa_level"):
		_main.call("set_msaa_level", preset_msaa)
		msaa_note = I18n.f(" and MSAA to {off}", {"off": ["off", "2x", "4x", "8x"][clampi(preset_msaa, 0, 3)]})
	cfg.set_value("render", _VEG_AUTODROP_FLAG, true)
	cfg.save(RenderProfile.PERF_PREFS_CFG)
	_toast(I18n.f("Frame rate under {veg_autodrop_min_fps} fps — graphics preset lowered to {q}{msaa_note} (Settings → Lighting to change back).", {"veg_autodrop_min_fps": "%d" % int(_VEG_AUTODROP_MIN_FPS), "q": RenderProfile.quality_name(new_q), "msaa_note": msaa_note}), ToastUI.Level.WARN)
	print("TerrainLoader: FPS auto-drop -> %s (avg %.0f fps)" % [
		RenderProfile.quality_name(new_q), sum / float(n)])


func _add_temp_floor() -> void:
	if _main == null:
		return
	var body := StaticBody3D.new()
	body.name = "TerrainLoaderTempFloor"
	var cs := CollisionShape3D.new()
	var shape := WorldBoundaryShape3D.new()  # infinite plane at y=0
	cs.shape = shape
	body.add_child(cs)
	_main.add_child(body)


func _remove_temp_floor() -> void:
	if _main == null:
		return
	var f := _main.get_node_or_null("TerrainLoaderTempFloor")
	if f != null:
		f.queue_free()
