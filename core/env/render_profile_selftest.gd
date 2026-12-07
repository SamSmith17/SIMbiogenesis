extends SceneTree

## Offline deterministic selftest for RenderProfile (core/env/render_profile.gd).
##
## Run: Godot.exe.exe --headless --path . --script core/env/render_profile_selftest.gd
##
## These tables decide what the game actually renders with: project.godot only
## carries the HIGH baseline, and main.gd overrides atlas size, soft-shadow
## quality and TAA at runtime from whichever preset is selected. Pinning them
## here means a preset cannot silently drift, and the "which quality level is
## actually cheaper?" question has an offline answer.

var _fails := 0
var _checks := 0


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _initialize() -> void:
	_test_quality_names()
	_test_graphics_profiles()
	_test_graphics_monotonic()
	_test_cloud_detail()
	_test_water_quality()
	_test_shadow_profiles()
	_test_shadow_monotonic()
	_test_render_scale_roundtrip()
	_test_veg_profiles()
	_test_veg_monotonic()
	_test_npc_profiles()
	_test_sdfgi_profiles()
	if _fails == 0:
		print("RENDER PROFILE SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("RENDER PROFILE SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(1 if _fails > 0 else 0)


func _test_quality_names() -> void:
	_check("low name", RenderProfile.quality_name(RenderProfile.QUALITY_LOW) == "Low")
	_check("medium name", RenderProfile.quality_name(RenderProfile.QUALITY_MEDIUM) == "Medium")
	_check("high name", RenderProfile.quality_name(RenderProfile.QUALITY_HIGH) == "High")
	_check("unknown name falls back to High", RenderProfile.quality_name(99) == "High")


## Values pinned against what main.gd applied before the extraction, so the
## split is provably behaviour-preserving.
func _test_graphics_profiles() -> void:
	var lo := RenderProfile.graphics_profile(RenderProfile.QUALITY_LOW)
	_check("low atlas", int(lo["atlas_size"]) == 1024)
	_check("low soft", int(lo["soft_quality"]) == RenderingServer.SHADOW_QUALITY_SOFT_LOW)
	_check("low disables TAA", not bool(lo["taa"]))

	var mid := RenderProfile.graphics_profile(RenderProfile.QUALITY_MEDIUM)
	_check("medium atlas", int(mid["atlas_size"]) == 1536)
	_check("medium soft", int(mid["soft_quality"]) == RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM)
	_check("medium enables TAA", bool(mid["taa"]))

	var hi := RenderProfile.graphics_profile(RenderProfile.QUALITY_HIGH)
	_check("high atlas matches project.godot baseline", int(hi["atlas_size"]) == 2048)
	_check("high soft", int(hi["soft_quality"]) == RenderingServer.SHADOW_QUALITY_SOFT_HIGH)
	_check("high enables TAA", bool(hi["taa"]))
	# MSAA per preset: off / 2x / 4x / 8x, so the 12 ms of 8x is Ultra's alone.
	_check("low msaa off", int(lo["msaa"]) == 0)
	_check("medium msaa 2x", int(mid["msaa"]) == 1)
	_check("high msaa 2x", int(hi["msaa"]) == 1)
	_check("ultra msaa 8x", int(RenderProfile.graphics_profile(RenderProfile.QUALITY_ULTRA)["msaa"]) == 3)

	# A corrupt or future saved index must degrade to "looks right", not to an
	# empty dict that would leave every knob unset.
	var bad := RenderProfile.graphics_profile(99)
	_check("unknown level falls back to HIGH, not empty", bad == hi)
	_check("negative level falls back to HIGH",
		RenderProfile.graphics_profile(-1) == hi)


## The presets have to be ordered as advertised, or the quality dropdown is
## lying to the player.
func _test_graphics_monotonic() -> void:
	var lo := RenderProfile.graphics_profile(RenderProfile.QUALITY_LOW)
	var mid := RenderProfile.graphics_profile(RenderProfile.QUALITY_MEDIUM)
	var hi := RenderProfile.graphics_profile(RenderProfile.QUALITY_HIGH)
	_check("atlas size increases with quality",
		int(lo["atlas_size"]) < int(mid["atlas_size"])
			and int(mid["atlas_size"]) < int(hi["atlas_size"]))
	_check("soft-shadow quality increases with quality",
		int(lo["soft_quality"]) < int(mid["soft_quality"])
			and int(mid["soft_quality"]) <= int(hi["soft_quality"]))
	_check("msaa never drops with quality",
		int(lo["msaa"]) <= int(mid["msaa"]) and int(mid["msaa"]) <= int(hi["msaa"])
			and int(hi["msaa"]) < int(RenderProfile.graphics_profile(RenderProfile.QUALITY_ULTRA)["msaa"]))


## F-042 Phase 2: the cloud detail tier follows the preset, never drops as
## quality rises, falls back to High, and names every tier.
func _test_cloud_detail() -> void:
	var want: Array = [0, 1, 2, 3]
	var prev := -1
	for q in 4:
		var c := int(RenderProfile.graphics_profile(q)["clouds"])
		_check("clouds tier for preset %d is %d" % [q, int(want[q])], c == int(want[q]), "got %d" % c)
		_check("clouds tier never drops at preset %d" % q, c >= prev)
		prev = c
	var hi := RenderProfile.graphics_profile(RenderProfile.QUALITY_HIGH)
	_check("clouds unknown preset falls back to High",
		int(RenderProfile.graphics_profile(99)["clouds"]) == int(hi["clouds"]))
	_check("clouds negative preset falls back to High",
		int(RenderProfile.graphics_profile(-1)["clouds"]) == int(hi["clouds"]))
	_check("cloud_detail_name 0 is Flat", RenderProfile.cloud_detail_name(0) == "Flat")
	_check("cloud_detail_name 1 is Layered", RenderProfile.cloud_detail_name(1) == "Layered")
	_check("cloud_detail_name 2 is Towers", RenderProfile.cloud_detail_name(2) == "Towers")
	_check("cloud_detail_name 3 is Towers+", RenderProfile.cloud_detail_name(3) == "Towers+")
	_check("cloud_detail_name clamps both ways",
		RenderProfile.cloud_detail_name(-5) == "Flat" and RenderProfile.cloud_detail_name(9) == "Towers+")


## F-044 slice 5: the water tier follows the preset the same way, and every water
## shader reads the one global that project.godot declares.
func _test_water_quality() -> void:
	for q in 4:
		_check("water tier for preset %d is %d" % [q, q], int(RenderProfile.graphics_profile(q)["water"]) == q)
	_check("water unknown preset falls back to High", int(RenderProfile.graphics_profile(99)["water"]) == 2)
	var names: Array = ["Simple", "Clear", "Reflective", "Full"]
	for i in 4:
		_check("water_quality_name %d is %s" % [i, names[i]], RenderProfile.water_quality_name(i) == names[i])
	_check("water_quality_name clamps both ways",
		RenderProfile.water_quality_name(-5) == "Simple" and RenderProfile.water_quality_name(9) == "Full")
	var g: Variant = ProjectSettings.get_setting("shader_globals/water_quality", null)
	_check("project.godot declares the water_quality global as an int at High's tier",
		g is Dictionary and str((g as Dictionary).get("type", "")) == "int" and int((g as Dictionary).get("value", -1)) == 2)
	for path in ["res://core/terrain/terrain_water.gdshader", "res://core/terrain/terrain_river.gdshader",
			"res://core/water/stream_water.gdshader"]:
		_check("%s reads the global" % path.get_file(),
			FileAccess.get_file_as_string(path).contains("water_quality.gdshaderinc"))
	_check("the include declares the global",
		FileAccess.get_file_as_string("res://core/water/water_quality.gdshaderinc").contains("global uniform int water_quality;"))


func _test_shadow_profiles() -> void:
	for level in 4:
		var p := RenderProfile.shadow_profile(level)
		_check("shadow level %d is defined" % level, not p.is_empty())
		for key in ["mode", "max_distance", "blur", "bias", "normal_bias",
				"split_1", "split_2", "split_3", "pancake", "moon_distance_scale"]:
			_check("shadow level %d has %s" % [level, key], p.has(key))
		# Cascade splits are fractions of max_distance and must stay ordered, or
		# the cascades overlap and shadows band.
		_check("shadow level %d splits ascend" % level,
			float(p["split_1"]) < float(p["split_2"])
				and float(p["split_2"]) < float(p["split_3"]))
		_check("shadow level %d splits are fractions" % level,
			float(p["split_1"]) > 0.0 and float(p["split_3"]) < 1.0)

	# Unknown levels return {} on purpose: the caller applies onto LIVE lights,
	# so doing nothing beats forcing a preset nobody asked for. This is
	# deliberately different from graphics_profile's fallback.
	_check("unknown shadow level is empty", RenderProfile.shadow_profile(99).is_empty())
	_check("negative shadow level is empty", RenderProfile.shadow_profile(-1).is_empty())


func _test_shadow_monotonic() -> void:
	var prev_dist := -1.0
	var prev_blur := 1.0e9
	for level in 4:
		var p := RenderProfile.shadow_profile(level)
		var d := float(p["max_distance"])
		var b := float(p["blur"])
		_check("shadow distance grows at level %d" % level, d > prev_dist,
			"%.1f is not > %.1f" % [d, prev_dist])
		# Higher quality = sharper, so blur falls as the level rises.
		_check("shadow blur shrinks at level %d" % level, b < prev_blur,
			"%.3f is not < %.3f" % [b, prev_blur])
		prev_dist = d
		prev_blur = b
	# The two cheap levels use 2 cascades, the two expensive ones 4 — that split
	# is the main cost step in the table.
	_check("levels 0-1 use 2 splits",
		int(RenderProfile.shadow_profile(0)["mode"]) == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
			and int(RenderProfile.shadow_profile(1)["mode"]) == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS)
	_check("levels 2-3 use 4 splits",
		int(RenderProfile.shadow_profile(2)["mode"]) == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
			and int(RenderProfile.shadow_profile(3)["mode"]) == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)


## Round-trips through the REAL config file, then restores whatever was there —
## a selftest must not leave the player's render scale changed.
func _test_render_scale_roundtrip() -> void:
	var sentinel := -12345.0
	var original := RenderProfile.load_render_scale(sentinel)
	RenderProfile.save_render_scale(0.77)
	_check("render scale round-trips",
		is_equal_approx(RenderProfile.load_render_scale(1.0), 0.77))
	_check("fallback is ignored once a value exists",
		not is_equal_approx(RenderProfile.load_render_scale(0.25), 0.25))
	if is_equal_approx(original, sentinel):
		# Nothing was persisted before; put it back to the shipped default so the
		# test does not invent a setting the player never chose.
		RenderProfile.save_render_scale(1.0)
	else:
		RenderProfile.save_render_scale(original)
	_check("original render scale restored",
		is_equal_approx(RenderProfile.load_render_scale(1.0),
			1.0 if is_equal_approx(original, sentinel) else original))


## Veg overhaul Phase 4: every veg tier value pinned. HIGH must equal the
## pre-Phase-4 defaults exactly (an untouched install renders identically),
## and HIGH's large-map overrides must equal the old hardcoded thinning.
func _test_veg_profiles() -> void:
	_check("ultra name", RenderProfile.quality_name(RenderProfile.QUALITY_ULTRA) == "Ultra")
	var ug := RenderProfile.graphics_profile(RenderProfile.QUALITY_ULTRA)
	_check("ultra atlas", int(ug["atlas_size"]) == 4096)
	_check("ultra soft", int(ug["soft_quality"]) == RenderingServer.SHADOW_QUALITY_SOFT_ULTRA)
	_check("ultra enables TAA", bool(ug["taa"]))

	var hi := RenderProfile.veg_profile(RenderProfile.QUALITY_HIGH)
	var hs: Dictionary = hi["style"]
	var defaults := VegetationStyleConfig.defaults()
	for pair in [["tree_detail_distance_m", 220.0], ["tree_near_budget", 1500.0],
			["deciduous_leaf_shell_count", 4.0], ["grass_detail_radius_m", 500.0],
			["grass_visibility_end_m", 520.0], ["auto_visibility_end_m", 1200.0]]:
		_check("HIGH veg %s pinned" % pair[0],
			is_equal_approx(float(hs[pair[0]]), float(pair[1])))
		# Where a key exists in defaults() the HIGH tier must match it exactly
		# (an untouched install renders the shipped default look).
		_check("HIGH veg %s == style defaults (behaviour-preserving)" % pair[0],
			is_equal_approx(float(hs[pair[0]]),
				float(defaults.get(pair[0], pair[1]))))
	_check("HIGH tree cap pinned", int(hs["auto_max_tree_instances"]) == 24000)
	_check("HIGH grass cap pinned", int(hs["auto_max_grass_instances"]) == 120000)
	var hl: Dictionary = hi["style_large"]
	# Overhaul v2: force_far is GONE — large maps get a shorter detail distance
	# plus the VegLodPolicy budget shrink, never a card-only forest.
	_check("force_far is retired (no tier sets it)",
		not hl.has("auto_force_far_canopy"))
	_check("HIGH large detail distance shortened",
		is_equal_approx(float(hl["tree_detail_distance_m"]), 180.0))
	_check("HIGH large tree cap == old hardcode", int(hl["auto_max_tree_instances"]) == 4000)
	_check("HIGH large grass cap == old hardcode", int(hl["auto_max_grass_instances"]) == 24000)
	_check("HIGH large vis == old hardcode", is_equal_approx(float(hl["auto_visibility_end_m"]), 480.0))
	_check("HIGH large density == old hardcode", is_equal_approx(float(hl["auto_density_scale"]), 0.35))
	_check("HIGH no veg shadows", not bool(hi["veg_shadows"]))

	var ultra := RenderProfile.veg_profile(RenderProfile.QUALITY_ULTRA)
	_check("ULTRA veg shadows on", bool(ultra["veg_shadows"]))
	_check("ULTRA large detail reach",
		is_equal_approx(float((ultra["style_large"] as Dictionary)["tree_detail_distance_m"]), 300.0))
	var lo := RenderProfile.veg_profile(RenderProfile.QUALITY_LOW)
	_check("LOW shells pinned", is_equal_approx(float((lo["style"] as Dictionary)["deciduous_leaf_shell_count"]), 3.0))
	_check("LOW large detail shortened",
		is_equal_approx(float((lo["style_large"] as Dictionary)["tree_detail_distance_m"]), 100.0))

	_check("unknown veg level falls back to HIGH",
		RenderProfile.veg_profile(99) == hi)
	_check("negative veg level falls back to HIGH",
		RenderProfile.veg_profile(-1) == hi)


## Every scaling knob must be non-decreasing Low -> Medium -> High -> Ultra,
## and each tier's large-map budget must never exceed its normal budget.
func _test_veg_monotonic() -> void:
	var order := [RenderProfile.QUALITY_LOW, RenderProfile.QUALITY_MEDIUM,
		RenderProfile.QUALITY_HIGH, RenderProfile.QUALITY_ULTRA]
	var keys := ["tree_detail_distance_m", "tree_near_budget",
		"deciduous_leaf_shell_count",
		"auto_max_tree_instances", "auto_max_grass_instances",
		"grass_detail_radius_m", "grass_visibility_end_m", "auto_visibility_end_m"]
	for i in range(1, order.size()):
		var prev: Dictionary = RenderProfile.veg_profile(order[i - 1])["style"]
		var cur: Dictionary = RenderProfile.veg_profile(order[i])["style"]
		for k in keys:
			_check("%s non-decreasing at tier %d" % [k, i],
				float(cur[k]) >= float(prev[k]),
				"%s -> %s" % [str(prev[k]), str(cur[k])])
	for q in order:
		var p := RenderProfile.veg_profile(q)
		var s: Dictionary = p["style"]
		var l: Dictionary = p["style_large"]
		for k in ["auto_max_tree_instances", "auto_max_grass_instances",
				"auto_visibility_end_m", "grass_visibility_end_m",
				"tree_detail_distance_m"]:
			_check("large-map %s <= normal at q%d" % [k, q],
				float(l[k]) <= float(s[k]),
				"%s > %s" % [str(l[k]), str(s[k])])


func _test_npc_profiles() -> void:
	var tiers := [RenderProfile.QUALITY_LOW, RenderProfile.QUALITY_MEDIUM,
		RenderProfile.QUALITY_HIGH, RenderProfile.QUALITY_ULTRA]
	var prev: Dictionary = {}
	for q in tiers:
		var p := RenderProfile.npc_profile(q)
		for k in ["hero_max", "hero_dist_m", "figure_dist_m", "card_dist_m", "crowd_lod_m"]:
			_check("npc_profile(%d) has %s" % [q, k], p.has(k))
		if not prev.is_empty():
			_check("npc hero_max grows with quality (%d)" % q, int(p["hero_max"]) > int(prev["hero_max"]))
			_check("npc figure_dist grows with quality (%d)" % q, float(p["figure_dist_m"]) > float(prev["figure_dist_m"]))
		prev = p
	_check("npc_profile unknown falls back to High",
		RenderProfile.npc_profile(99) == RenderProfile.npc_profile(RenderProfile.QUALITY_HIGH))
	_check("High hero budget is 40 (the pinned default)",
		int(RenderProfile.npc_profile(RenderProfile.QUALITY_HIGH)["hero_max"]) == 40)


func _test_sdfgi_profiles() -> void:
	var tiers := [RenderProfile.QUALITY_LOW, RenderProfile.QUALITY_MEDIUM,
		RenderProfile.QUALITY_HIGH, RenderProfile.QUALITY_ULTRA]
	var prev_reach := 0.0
	var prev_cascades := 0
	var prev_cell := INF
	for q in tiers:
		var p := RenderProfile.sdfgi_profile(q)
		var reach := SdfgiPolicy.max_distance_m(p)
		var vert := SdfgiPolicy.vertical_half_extent_m(p)
		_check("sdfgi_profile(%d) cascades increase" % q, int(p["cascades"]) > prev_cascades)
		_check("sdfgi_profile(%d) reach increases (%.1f m)" % [q, reach], reach > prev_reach)
		_check("sdfgi_profile(%d) min_cell_size refines" % q, float(p["min_cell_size"]) < prev_cell)
		_check("sdfgi_profile(%d) suspend AGL below vertical half-extent (%.1f < %.1f)" % [
			q, float(p["suspend_agl_m"]), vert], float(p["suspend_agl_m"]) < vert)
		prev_reach = reach
		prev_cascades = int(p["cascades"])
		prev_cell = float(p["min_cell_size"])
	_check("sdfgi_profile unknown falls back to High",
		RenderProfile.sdfgi_profile(99) == RenderProfile.sdfgi_profile(RenderProfile.QUALITY_HIGH))

