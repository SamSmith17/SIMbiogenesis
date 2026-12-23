class_name RenderProfile
extends RefCounted

## Renderer and shadow quality presets, as PURE data.
##
## These tables were inline in main.gd, mixed in with the code that applies them
## to the live viewport and the sun/moon lights. Splitting them out draws the
## boundary where it is actually useful: the mapping `quality level -> settings`
## is a pure function with no engine state, so it can be pinned by an offline
## selftest (core/env/render_profile_selftest.gd), while the *application* stays
## on Main where the nodes being configured live.
##
## Why it matters that these are pinned: project.godot only supplies the HIGH
## baseline, and main.gd overrides atlas size, soft-shadow quality and TAA at
## runtime from whichever preset is selected. Reading project.godot alone
## therefore tells you almost nothing about what the game actually renders with
## — a real source of confusion when auditing performance.

## Graphics presets. Indices are persisted in user settings, so their MEANING
## must not be reordered — append instead.
const QUALITY_LOW := 0
const QUALITY_MEDIUM := 1
const QUALITY_HIGH := 2
## Appended for the veg overhaul (Phase 4): HIGH stays the default experience;
## ULTRA buys bigger detail rings, more leaf shells, veg shadows and a 4K
## shadow atlas for strong GPUs.
const QUALITY_ULTRA := 3

## Shared with PropRenderTuning's [props] section; ConfigFile preserves other
## sections on save.
const PERF_PREFS_CFG := "user://perf_prefs.cfg"


static func quality_name(quality: int) -> String:
	match quality:
		QUALITY_LOW: return "Low"
		QUALITY_MEDIUM: return "Medium"
		QUALITY_HIGH: return "High"
		QUALITY_ULTRA: return "Ultra"
	return "High"


## Global renderer knobs for a graphics preset:
##   atlas_size    directional shadow atlas resolution
##   soft_quality  RenderingServer.ShadowQuality for directional + positional
##   taa           temporal AA (real under Forward+; the project's desktop
##                 renderer, since project.godot only overrides
##                 rendering_method.mobile)
## Unknown levels fall back to HIGH rather than returning empty — a bad saved
## index should degrade to "looks right", not to "renders with nothing set".
## `msaa` is Main's msaa_level (0 off, 1 = 2x, 2 = 4x, 3 = 8x), followed while
## the player has not picked one themselves (Main.msaa_follows_preset).
## `clouds` is Main.cloud_detail (0 flat .. 3 towers+), followed the same way
## (Main.cloud_detail_follows_preset). Sky cost measured 2026-12-04 with
## tools/bench/sky_cost_bench.gd (Walton 1080p: whole sky 1.0-1.7 ms, clouds
## 0.9-1.4 ms of it).
## `water` is Main.water_quality (0 simple .. 3 full), followed the same way
## (Main.water_quality_follows_preset).
## MSAA 8x was measured at 12 of Mount Vernon's 23 GPU ms (gpu_toggle_bench,
## 2026-10-18); it is Ultra's, not High's. High is 2x (2026-11-18,
## tools/bench/msaa_trade_bench.gd, Mount Vernon at 1920x1080, realistic
## style, full scale, 13 views): 4x 20.9 ms GPU, 2x 19.0, off 17.0; the
## heaviest view 33.1 -> 28.6 ms. With TAA on, 4x and 2x shots of railings,
## wheel rims and leaf edges were the same at 3x zoom.
static func graphics_profile(quality: int) -> Dictionary:
	match quality:
		QUALITY_LOW:
			return {
				"atlas_size": 1024,
				"soft_quality": RenderingServer.SHADOW_QUALITY_SOFT_LOW,
				"taa": false,
				"msaa": 0,
				"clouds": 0,
				"water": 0,
			}
		QUALITY_MEDIUM:
			return {
				"atlas_size": 1536,
				"soft_quality": RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM,
				"taa": true,
				"msaa": 1,
				"clouds": 1,
				"water": 1,
			}
		QUALITY_ULTRA:
			return {
				"atlas_size": 4096,
				"soft_quality": RenderingServer.SHADOW_QUALITY_SOFT_ULTRA,
				"taa": true,
				"msaa": 3,
				"clouds": 3,
				"water": 3,
			}
	# HIGH, and the fallback: matches the project.godot baseline.
	return {
		"atlas_size": 2048,
		"soft_quality": RenderingServer.SHADOW_QUALITY_SOFT_HIGH,
		"taa": true,
		"msaa": 1,
		"clouds": 2,
		"water": 2,
	}


## Cloud detail tier names (Settings -> Lighting, Main.cloud_detail). An out of
## range tier clamps to the nearest name.
static func cloud_detail_name(i: int) -> String:
	var names: Array = ["Flat", "Layered", "Towers", "Towers+"]
	return str(names[clampi(i, 0, 3)])


## Water tier names (Settings -> Lighting, Main.water_quality). An out of range
## tier clamps to the nearest name.
const WATER_QUALITY_NAMES: Array = ["Simple", "Clear", "Reflective", "Full"]


static func water_quality_name(i: int) -> String:
	return str(WATER_QUALITY_NAMES[clampi(i, 0, 3)])


## Directional-light shadow profile for a shadow-quality level (0..3).
##
## `moon_distance_scale` exists because the moon reuses the sun's profile at a
## reduced shadow distance — moonlight shadows are softer and much dimmer, so
## paying full cascade distance for them is waste.
##
## Returns {} for an unknown level, and callers treat empty as "leave the
## lights alone" — that is deliberate and different from graphics_profile's
## fallback: shadow settings are applied onto live lights, so doing nothing is
## safer than forcing a preset the caller did not ask for.
static func shadow_profile(shadow_quality: int) -> Dictionary:
	match shadow_quality:
		0:
			return {
				"mode": DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS,
				"max_distance": 90.0,
				"blur": 2.0,
				"bias": 0.085,
				"normal_bias": 3.4,
				"split_1": 0.15,
				"split_2": 0.4,
				"split_3": 0.7,
				"pancake": 24.0,
				"moon_distance_scale": 0.7,
			}
		1:
			return {
				"mode": DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS,
				"max_distance": 150.0,
				"blur": 1.2,
				"bias": 0.055,
				"normal_bias": 2.2,
				"split_1": 0.12,
				"split_2": 0.38,
				"split_3": 0.68,
				"pancake": 30.0,
				"moon_distance_scale": 0.9,
			}
		2:
			return {
				"mode": DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS,
				"max_distance": 230.0,
				"blur": 0.55,
				"bias": 0.03,
				"normal_bias": 1.0,
				"split_1": 0.08,
				"split_2": 0.25,
				"split_3": 0.58,
				"pancake": 40.0,
				"moon_distance_scale": 1.0,
			}
		3:
			return {
				"mode": DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS,
				"max_distance": 320.0,
				"blur": 0.22,
				"bias": 0.018,
				"normal_bias": 0.55,
				"split_1": 0.06,
				"split_2": 0.2,
				"split_3": 0.52,
				"pancake": 50.0,
				"moon_distance_scale": 1.15,
			}
	return {}


## Vegetation quality knobs per graphics preset (veg overhaul Phase 4) —
## pinned pure data like the tables above, applied by
## terrain_loader._auto_veg_runtime_settings on every veg rebuild.
##
##   style        style-key overrides applied as the TIER BASELINE. A key the
##                player explicitly tuned (its merged value differs from
##                VegetationStyleConfig.defaults()) always wins over the tier.
##   style_large  extra overrides merged on top for ≥8 km world maps — this
##                REPLACES the old silent hardcoded thinning with a visible,
##                selectable tier (the scatter diag prints the live caps).
##   veg_shadows  whether canopy shadow casting is enabled with this preset
##                (VegetationShadowPolicy; ULTRA only — leaf shadows are the
##                single most expensive veg toggle).
##   leaf_fall    whether falling-leaf particles run during the autumn drop
##                (Phase 6; High/Ultra — one emitter per NEAR-ring deciduous
##                chunk, and only while the canopy is actually shedding).
##   wind_debris  whether leaves and twigs fly past the camera in strong wind
##                (F-048 slice 4, VegWindDebris; off at Low. One bounded
##                emitter, idle below about 14 m/s).
##
## Overhaul v2 LOD keys: tree_detail_distance_m = how far the real 3D tree
## mesh renders before handing off to the baked impostor (camera-based);
## tree_near_budget caps the worst-case full-mesh tree count around any
## viewpoint (VegLodPolicy shrinks the effective distance on dense maps —
## the old force_far flattening is gone). Unknown levels fall back to HIGH.
static func veg_profile(quality: int) -> Dictionary:
	match quality:
		QUALITY_LOW:
			return {
				"style": {
					"tree_detail_distance_m": 120.0,
					"tree_near_budget": 400,
					"deciduous_leaf_shell_count": 3.0,
					"auto_max_tree_instances": 8000,
					"auto_max_grass_instances": 40000,
					"grass_detail_radius_m": 150.0,
					"grass_visibility_end_m": 260.0,
					"auto_visibility_end_m": 700.0,
				},
				"style_large": {
					"tree_detail_distance_m": 100.0,
					"auto_max_tree_instances": 2000,
					"auto_max_grass_instances": 12000,
					"auto_visibility_end_m": 480.0,
					"grass_visibility_end_m": 200.0,
					"auto_density_scale": 0.25,
					"auto_distant_density": 0.03,
					"auto_detail_radius_m": 250.0,
					"grass_detail_radius_m": 150.0,
				},
				"veg_shadows": false,
				"leaf_fall": false,
				"wind_debris": false,
			}
		QUALITY_MEDIUM:
			return {
				"style": {
					"tree_detail_distance_m": 160.0,
					"tree_near_budget": 800,
					"deciduous_leaf_shell_count": 4.0,
					"auto_max_tree_instances": 16000,
					"auto_max_grass_instances": 80000,
					"grass_detail_radius_m": 300.0,
					"grass_visibility_end_m": 400.0,
					"auto_visibility_end_m": 1000.0,
				},
				"style_large": {
					"tree_detail_distance_m": 140.0,
					"auto_max_tree_instances": 4000,
					"auto_max_grass_instances": 24000,
					"auto_visibility_end_m": 480.0,
					"grass_visibility_end_m": 260.0,
					"auto_density_scale": 0.35,
					"auto_distant_density": 0.05,
					"auto_detail_radius_m": 350.0,
					"grass_detail_radius_m": 220.0,
				},
				"veg_shadows": false,
				"leaf_fall": false,
				"wind_debris": true,
			}
		QUALITY_ULTRA:
			return {
				"style": {
					"tree_detail_distance_m": 400.0,
					"tree_near_budget": 4000,
					"deciduous_leaf_shell_count": 6.0,
					"auto_max_tree_instances": 24000,
					"auto_max_grass_instances": 120000,
					"grass_detail_radius_m": 700.0,
					"grass_visibility_end_m": 700.0,
					"auto_visibility_end_m": 1800.0,
				},
				"style_large": {
					"tree_detail_distance_m": 300.0,
					"auto_max_tree_instances": 12000,
					"auto_max_grass_instances": 48000,
					"auto_visibility_end_m": 1200.0,
					"grass_visibility_end_m": 520.0,
					"auto_density_scale": 0.6,
					"auto_distant_density": 0.15,
					"auto_detail_radius_m": 600.0,
					"grass_detail_radius_m": 400.0,
				},
				"veg_shadows": true,
				"leaf_fall": true,
				"wind_debris": true,
			}
	# HIGH, and the fallback: matches the pre-Phase-4 defaults exactly, so an
	# untouched install renders identically to before quality wiring existed.
	return {
		"style": {
			"tree_detail_distance_m": 220.0,
			"tree_near_budget": 1500,
			"deciduous_leaf_shell_count": 4.0,
			"auto_max_tree_instances": 24000,
			"auto_max_grass_instances": 120000,
			"grass_detail_radius_m": 500.0,
			"grass_visibility_end_m": 520.0,
			"auto_visibility_end_m": 1200.0,
		},
		"style_large": {
			"tree_detail_distance_m": 180.0,
			"auto_max_tree_instances": 4000,
			"auto_max_grass_instances": 24000,
			"auto_visibility_end_m": 480.0,
			"grass_visibility_end_m": 260.0,
			"auto_density_scale": 0.35,
			"auto_distant_density": 0.05,
			"auto_detail_radius_m": 350.0,
			"grass_detail_radius_m": 220.0,
		},
		"veg_shadows": false,
		"leaf_fall": true,
		"wind_debris": true,
	}


## The winter and storm look per quality tier (F-048 slice 1b, WinterLook):
##   particles  share of the snowflakes / hailstones drawn
##   hail       whether hailstones are drawn at all
##   ice_dust   whether a cold snap's diamond dust is drawn
##   drift      whether the blowing-snow layer over the ground is drawn (it
##              needs the volumetric fog pass)
## The surface looks (snow cover, glaze, frost) cost a branch and are on at
## every tier. Unknown levels fall back to HIGH.
static func weather_look_profile(quality: int) -> Dictionary:
	match quality:
		QUALITY_LOW:
			return {"particles": 0.45, "hail": true, "ice_dust": false, "drift": false}
		QUALITY_MEDIUM:
			return {"particles": 0.7, "hail": true, "ice_dust": true, "drift": true}
	return {"particles": 1.0, "hail": true, "ice_dust": true, "drift": true}


## Snow that stands on things (F-051 Phase 4b, SnowCaps):
##   caps_max      most snow caps on roofs and props at once
##   caps_reach_m  how far from the camera a roof or a prop gets one
## None at Low and Medium (their snow on roofs is colour only). Unknown levels
## fall back to HIGH.
static func snow_profile(quality: int) -> Dictionary:
	match quality:
		QUALITY_LOW, QUALITY_MEDIUM:
			return {"caps_max": 0, "caps_reach_m": 0.0}
		QUALITY_ULTRA:
			return {"caps_max": 120, "caps_reach_m": 120.0}
	return {"caps_max": 80, "caps_reach_m": 80.0}


## The mapped streets (F-058 phase 3a): how far a street block is drawn (m), and
## the most graded street tiles (each about 0.45 MB of meshes and colliders; Berlin
## at 861 tiles added 395 MB). Past the draw distance the ground shows its own
## picture, 6 cm under where the street would be; past the tiles' reach the street
## is the aerial photo again.
static func city_profile(quality: int) -> Dictionary:
	match quality:
		QUALITY_LOW:
			return {"draw_m": 600.0, "max_tiles": 300, "lights": 0}
		QUALITY_MEDIUM:
			return {"draw_m": 900.0, "max_tiles": 450, "lights": 6}
		QUALITY_ULTRA:
			return {"draw_m": 2400.0, "max_tiles": 900, "lights": 24}
	return {"draw_m": 1500.0, "max_tiles": 650, "lights": 12}


## Plants and rubble on a ruined street (F-045 Phase 4b, RuinSuccession):
##   woody   most trees and shrubs drawn   grass   most grass tufts drawn
##   rubble  most rubble clumps drawn      radius_m  how far from the site
## Low draws a quarter of High's and no grass; Medium half. Separate from the
## generated forest's caps. Unknown levels fall back to HIGH.
static func ruin_profile(quality: int) -> Dictionary:
	match quality:
		QUALITY_LOW:
			return {"woody": 1500, "grass": 0, "rubble": 1000, "radius_m": 300.0, "heroes": 0}
		QUALITY_MEDIUM:
			return {"woody": 3000, "grass": 10000, "rubble": 2000, "radius_m": 380.0, "heroes": 6}
		QUALITY_ULTRA:
			return {"woody": 9000, "grass": 30000, "rubble": 6000, "radius_m": 500.0, "heroes": 12}
	return {"woody": 6000, "grass": 20000, "rubble": 4000, "radius_m": 450.0, "heroes": 12}


## Persisted 3D render scale. Kept here with the other render settings so there
## is one place that knows the config path and section.
static func load_render_scale(fallback: float) -> float:
	var cfg := ConfigFile.new()
	if cfg.load(PERF_PREFS_CFG) == OK:
		return float(cfg.get_value("render", "scale_3d", fallback))
	return fallback


static func save_render_scale(value: float) -> void:
	var cfg := ConfigFile.new()
	cfg.load(PERF_PREFS_CFG)  # keep [props] and any other sections
	cfg.set_value("render", "scale_3d", value)
	cfg.save(PERF_PREFS_CFG)


## NPC figure budgets per quality tier (festival plan Phase 4): `hero_max`
## full-tier people nearest the viewer get a real NpcAvatar (the HERO pool);
## everyone else — the light tier and the rest of the full tier — is drawn
## by CrowdRenderer. A roster at or under the budget is all heroes, so every
## single-camp map renders exactly as before. figure/card distances are the
## crowd shader's LOD handover; crowd_lod_m is the "lod" draw pref's default.
static func npc_profile(quality: int) -> Dictionary:
	match quality:
		QUALITY_LOW:
			return {"hero_max": 16, "hero_dist_m": 45.0, "figure_dist_m": 120.0,
				"card_dist_m": 2000.0, "crowd_lod_m": 300.0}
		QUALITY_MEDIUM:
			return {"hero_max": 24, "hero_dist_m": 60.0, "figure_dist_m": 160.0,
				"card_dist_m": 3000.0, "crowd_lod_m": 400.0}
		QUALITY_ULTRA:
			return {"hero_max": 64, "hero_dist_m": 90.0, "figure_dist_m": 300.0,
				"card_dist_m": 5000.0, "crowd_lod_m": 800.0}
		_:
			return {"hero_max": 40, "hero_dist_m": 60.0, "figure_dist_m": 220.0,
				"card_dist_m": 4000.0, "crowd_lod_m": 500.0}


## Outdoor SDFGI cascade + aerial-fade profile per graphics quality tier.
static func sdfgi_profile(quality: int) -> Dictionary:
	return SdfgiPolicy.cascade_profile(quality)

