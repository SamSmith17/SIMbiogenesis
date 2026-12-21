extends Control

## Live-preview vegetation tuning modal — studio SubViewport + right sidebar.

signal applied

const MODAL_NAME := "vegetation_preview"
const REBUILD_DEBOUNCE_S := 0.10
const PREVIEW_SEED := 4242
const STUDIO_SUN := Vector3(0.35, 0.88, 0.32)

const SliderSpinRowScript := preload("res://scenes/ui/slider_spin_row.gd")
## A trailing unit in a slider's table label becomes the value box's suffix
## ("Height m" → "Height" + "m"), so the label reads as a name.
const UNIT_SUFFIXES: Array = [[" (yr)", "yr"], [" (m)", "m"], [" cm", "cm"], [" m", "m"], [" %", "%"]]

const SPECIES_IDS: Array[String] = [
	"pine", "deciduous", "shrub", "mix", "grass_lawn", "grass_field",
]
const SPECIES_LABELS: Array[String] = [
	"Pine", "Deciduous", "Shrub", "Mixed woodland", "Lawn grass", "Field grass",
]

## Mixed-woodland composition weights (Type = "Mixed woodland"). Drive both the
## studio preview and, on Apply, any OSM kind bound to "Mixed (local blend)".
const MIX_KEYS: Array[String] = ["mix_pine", "mix_deciduous", "mix_shrub"]
const MIX_LABELS: Array[String] = ["Pine %", "Deciduous %", "Shrub %"]
## Named sub-species toggles added into style["local_mix"] for the mixed blend.
const LOCAL_MIX_CANDIDATES: Array[String] = [
	"spruce", "cedar", "fir", "redwood", "hemlock",
	"maple", "alder", "aspen", "birch", "apple",
	"cactus", "joshua_tree",
	"corn", "wheat", "lettuce",
]

const SPECIES_SHAPE_SLIDERS := {
	# v3 tree model (Vegetation Overhaul v2): real-world primary knobs + four
	# character macros; fine keys live in Advanced-ish sections until the P6
	# reorg. The archetype dropdown is built separately (not a slider).
	"deciduous": [
		{"key": "deciduous_height_m", "label": "Height m", "min": 2.0, "max": 60.0},
		{"key": "deciduous_crown_width_m", "label": "Crown m", "min": 1.5, "max": 40.0},
		{"key": "deciduous_trunk_diameter_cm", "label": "Trunk cm", "min": 5.0, "max": 250.0},
		{"key": "deciduous_crown_base_pct", "label": "Crown base %", "min": 0.0, "max": 90.0},
		{"key": "deciduous_variant_seed", "label": "Variant", "min": 0.0, "max": 9.0},
		{"key": "deciduous_branchiness", "label": "Branchiness", "min": 0.0, "max": 1.0},
		{"key": "deciduous_crookedness", "label": "Crookedness", "min": 0.0, "max": 1.0},
		{"key": "deciduous_droop", "label": "Droop", "min": 0.0, "max": 1.0},
		{"key": "deciduous_branch_thickness", "label": "Branch thickness", "min": 0.3, "max": 2.5},
		{"key": "deciduous_branch_forking", "label": "Forking", "min": 0.0, "max": 1.0},
		{"key": "deciduous_foliage_density", "label": "Foliage", "min": 0.0, "max": 1.0},
		{"key": "deciduous_growth_years", "label": "Maturity age (yr)", "min": 0.0, "max": 80.0},
		{"key": "deciduous_trunk_taper", "label": "Trunk taper", "min": 0.12, "max": 1.0},
		{"key": "deciduous_vertical_offset_m", "label": "Raise", "min": -8.0, "max": 8.0},
		{"key": "deciduous_cluster_count", "label": "Clumps", "min": 3.0, "max": 24.0},
		{"key": "deciduous_leaf_shell_count", "label": "Leaf shells", "min": 2.0, "max": 10.0},
		{"key": "deciduous_leaf_density", "label": "Leaf density", "min": 6.0, "max": 48.0},
		{"key": "deciduous_leaf_size", "label": "Leaf size", "min": 0.3, "max": 1.0},
		{"key": "deciduous_leaf_aspect", "label": "Leaf shape", "min": 1.0, "max": 3.5},
		{"key": "deciduous_leaf_gap", "label": "Leaf gaps", "min": 0.0, "max": 0.9},
		{"key": "deciduous_leaf_lump", "label": "Crown lump", "min": 0.0, "max": 0.6},
		{"key": "deciduous_shadow_proxy_visibility", "label": "Shadow proxy", "min": 0.0, "max": 0.25},
	],
	"pine": [
		{"key": "pine_height_m", "label": "Height m", "min": 2.0, "max": 60.0},
		{"key": "pine_crown_width_m", "label": "Crown m", "min": 1.0, "max": 25.0},
		{"key": "pine_trunk_diameter_cm", "label": "Trunk cm", "min": 5.0, "max": 250.0},
		{"key": "pine_crown_base_pct", "label": "Crown base %", "min": 0.0, "max": 90.0},
		{"key": "pine_variant_seed", "label": "Variant", "min": 0.0, "max": 9.0},
		{"key": "pine_branchiness", "label": "Branchiness", "min": 0.0, "max": 1.0},
		{"key": "pine_crookedness", "label": "Crookedness", "min": 0.0, "max": 1.0},
		{"key": "pine_droop", "label": "Droop", "min": 0.0, "max": 1.0},
		{"key": "pine_foliage_density", "label": "Foliage", "min": 0.0, "max": 1.0},
		{"key": "pine_growth_years", "label": "Maturity age (yr)", "min": 0.0, "max": 80.0},
		{"key": "pine_whorl_count", "label": "Whorls", "min": 3.0, "max": 14.0},
		{"key": "pine_bough_scale", "label": "Bough sz", "min": 0.5, "max": 1.6},
		{"key": "pine_whorl_spacing", "label": "Whorl gap", "min": 0.5, "max": 1.5},
		{"key": "pine_whorl_jitter", "label": "Whorl jitter", "min": 0.0, "max": 0.35},
		{"key": "pine_whorl_variation", "label": "Whorl spin", "min": 0.0, "max": 1.0},
		{"key": "pine_trunk_taper", "label": "Trunk taper", "min": 0.12, "max": 1.0},
		{"key": "pine_fur_strength", "label": "Fur detail", "min": 0.0, "max": 1.0},
		{"key": "pine_fur_cells", "label": "Fur density", "min": 6.0, "max": 40.0},
		{"key": "pine_fur_tuft_size", "label": "Tuft size", "min": 0.2, "max": 1.0},
		{"key": "pine_fur_gap", "label": "Fur gaps", "min": 0.0, "max": 0.85},
		{"key": "pine_vertical_offset_m", "label": "Raise", "min": -8.0, "max": 8.0},
	],
	"shrub": [
		{"key": "shrub_bulk_scale", "label": "Bulk×", "min": 0.5, "max": 6.0},
		{"key": "shrub_growth_years", "label": "Maturity age (yr)", "min": 0.0, "max": 40.0},
		{"key": "shrub_card_h", "label": "Height m", "min": 0.15, "max": 6.0},
		{"key": "shrub_card_w", "label": "Width m", "min": 0.2, "max": 6.0},
		{"key": "shrub_stems", "label": "Stems", "min": 0.2, "max": 3.0},
		{"key": "shrub_stem_thickness", "label": "Stem thickness", "min": 0.3, "max": 3.0},
		{"key": "shrub_arch", "label": "Arching", "min": -1.0, "max": 1.0},
		{"key": "shrub_bare_base", "label": "Bare below", "min": -0.5, "max": 0.8},
		{"key": "shrub_unevenness", "label": "Unevenness", "min": 0.0, "max": 3.0},
		{"key": "shrub_hedge_clip", "label": "Clipped", "min": -1.0, "max": 1.0},
		{"key": "shrub_leaf_size", "label": "Leaf size", "min": 0.4, "max": 2.5},
		{"key": "shrub_foliage", "label": "Leaves", "min": 0.2, "max": 2.2},
		{"key": "shrub_detail_distance_m", "label": "Detail distance m", "min": 15.0, "max": 200.0},
		{"key": "shrub_cluster_count", "label": "Clumps", "min": 3.0, "max": 10.0},
		{"key": "shrub_cluster_spread", "label": "Spread", "min": 0.4, "max": 1.5},
		{"key": "shrub_cluster_size", "label": "Clump sz", "min": 0.5, "max": 1.5},
		{"key": "shrub_vertical_offset_m", "label": "Raise", "min": -8.0, "max": 8.0},
	],
	"grass_lawn": [
		{"key": "lawn_mow_height_m", "label": "Mown height (m)", "min": 0.02, "max": 0.15},
		{"key": "lawn_mow_interval_d", "label": "Mow every (days)", "min": 5.0, "max": 21.0},
		{"key": "lawn_density", "label": "Density", "min": 0.3, "max": 2.0},
		{"key": "lawn_blade_width_mm", "label": "Blade width (mm)", "min": 3.0, "max": 14.0},
		{"key": "lawn_stripes", "label": "Mowing stripes", "min": 0.0, "max": 1.0},
		{"key": "lawn_shag", "label": "Shagginess", "min": 0.0, "max": 1.0},
		{"key": "lawn_color_var", "label": "Colour variation", "min": 0.0, "max": 1.0},
		{"key": "sward_summer_dry", "label": "Summer browning", "min": 0.0, "max": 1.0},
		{"key": "sward_blade_reach", "label": "Blade distance", "min": 0.5, "max": 2.5},
	],
	"grass_field": [
		{"key": "meadow_height_m", "label": "Full height (m)", "min": 0.3, "max": 1.6},
		{"key": "meadow_density", "label": "Density", "min": 0.3, "max": 2.0},
		{"key": "meadow_blade_width_mm", "label": "Blade width (mm)", "min": 5.0, "max": 20.0},
		{"key": "meadow_flowers", "label": "Wildflowers", "min": 0.0, "max": 1.0},
		{"key": "meadow_edge_m", "label": "Soft edge m", "min": 0.0, "max": 8.0},
		{"key": "meadow_color_var", "label": "Colour variation", "min": 0.0, "max": 1.0},
		{"key": "hay_cuts", "label": "Hay cuts a year", "min": 0.0, "max": 3.0},
		{"key": "sward_summer_dry", "label": "Summer browning", "min": 0.0, "max": 1.0},
		{"key": "sward_blade_reach", "label": "Blade distance", "min": 0.5, "max": 2.5},
	],
}

## Hover help per settings key — labels are terse to fit the row, so the
## tooltip carries the actual meaning. Keys without an entry get no tooltip.
const SLIDER_TIPS := {
	"shrub_card_h": "Height in metres: exact",
	"shrub_card_w": "Width in metres: exact. For a hedge, its thickness front to back",
	"shrub_stems": "How many stems come up from the ground (1 = the usual for this plant)",
	"shrub_stem_thickness": "Stem thickness (1 = the usual for this plant)",
	"shrub_arch": "Stems stand straighter (below 0) or arch over further (above 0)",
	"shrub_bare_base": "Bare stems at the bottom (above 0) or leaves nearer the ground (below 0)",
	"shrub_unevenness": "0 = an even, rounded outline; higher = lumpy and ragged",
	"shrub_hedge_clip": "Above 0 = clipped flat and dense; below 0 = left to grow out",
	"shrub_leaf_size": "Size of the leaves and the sprays they sit on",
	"shrub_foliage": "How many leaves: thin and see-through, or dense",
	"shrub_detail_distance_m": "How far out each shrub keeps all its leaves. Further costs more",
	"deciduous_height_m": "Total tree height in metres — exact: a 14 m tree IS 14 m",
	"deciduous_crown_width_m": "Crown width in metres — exact",
	"deciduous_trunk_diameter_cm": "Trunk diameter in centimetres",
	"deciduous_crown_base_pct": "Where the crown starts, as % of the tree's height",
	"deciduous_variant_seed": "Pick one of 10 branch-structure variants — same shape, different tree",
	"deciduous_branchiness": "How many limbs and twigs the tree grows",
	"deciduous_crookedness": "Straight poplar habit (0) → wandering gnarled oak (1)",
	"deciduous_branch_thickness": "How thick the limbs and twigs are: 1 is the built-in look; raise it when bare winter trees look scrawny",
	"deciduous_branch_forking": "How often a limb splits again: a few long limbs (0) → a fine fractal of forks (1). 0.5 is the built-in growth",
	"deciduous_droop": "Limb gravity: upright (0) → weeping (1)",
	"deciduous_foliage_density": "Sparse airy canopy (0) → dense solid foliage (1)",
	"deciduous_trunk_taper": "How much the trunk narrows toward the top (1 = cylinder)",
	"deciduous_growth_years": "Years a sapling takes to reach full size",
	"deciduous_vertical_offset_m": "Sink (-) or raise (+) every tree relative to the ground",
	"deciduous_cluster_count": "How much of the foliage bunches on the twig ends (leaf sprays) / number of foliage clumps (leaf shells)",
	"deciduous_leaf_shell_count": "Leaf layers in the crown: more = a fuller, costlier canopy",
	"deciduous_leaf_density": "How much leaf the crown carries — overrides the Foliage macro when set",
	"deciduous_leaf_size": "Leaf spray size (leaf sprays) / leaf size within its cell (leaf shells)",
	"deciduous_leaf_aspect": "Leaf length ÷ width (1 = round, 3 = willow blade)",
	"deciduous_leaf_gap": "Fraction of missing leaves — overrides the Foliage macro when set",
	"deciduous_leaf_lump": "Clump surface bumpiness",
	"deciduous_shadow_proxy_visibility": "Darkness of the cheap whole-crown shadow card",
	"pine_height_m": "Total tree height in metres — exact",
	"pine_crown_width_m": "Bottom bough spread in metres — exact",
	"pine_trunk_diameter_cm": "Trunk diameter in centimetres",
	"pine_crown_base_pct": "Bare trunk below the first boughs, as % of height",
	"pine_variant_seed": "Deterministic shape variant (0-9)",
	"pine_branchiness": "Sparse open whorls (0) → dense bough stack (1)",
	"pine_crookedness": "Trunk lean and branch irregularity",
	"pine_droop": "Bough droop (spruce skirts)",
	"pine_foliage_density": "Needle fill: airy narrow sprays (0) → full wide sprays (1)",
	"pine_whorl_count": "Branch tiers up the trunk — overrides Branchiness when set",
	"pine_bough_scale": "Branch length multiplier",
	"pine_whorl_spacing": "Spacing between branch tiers (more = farther apart)",
	"pine_whorl_jitter": "Random branch length and angle wobble",
	"pine_whorl_variation": "How irregularly branches are spaced round the trunk",
	"pine_trunk_taper": "How much the trunk narrows toward the top",
	"pine_fur_strength": "Needle fuzz intensity near the camera",
	"pine_fur_cells": "Needle fuzz density",
	"pine_fur_tuft_size": "Needle tuft size",
	"pine_fur_gap": "Gaps in the needle fuzz",
	"pine_growth_years": "Years a sapling takes to reach full size",
	"tree_detail_distance_m": "Distance where full 3D trees hand off to baked impostors",
	"tree_variants": "How many different trees are grown per species (1-4). Each is its own draw batch: fewer = faster, more = a less repetitive stand",
	"translucency_strength": "Sunlight glowing through leaves from behind",
	"canopy_roundness": "Fake ambient occlusion rounding of the canopy",
	"color_variation": "Per-tree colour differences across a forest",
	"foliage_roughness": "Leaf surface roughness (lower = glossier)",
	"ao_strength": "Self-shadowing inside the canopy",
	"subsurface_strength": "Soft light scattering through foliage",
	"bark_roughness": "Bark surface roughness",
	"bark_ao_strength": "Shadowing in bark crevices",
	"bark_color_jitter": "Per-tree bark colour variation",
	"wind_strength": "How far foliage sways",
	"wind_speed": "How fast foliage sways",
	"hue_jitter": "Random hue shift per plant",
	"auto_max_tree_instances": "Hard cap on auto-scattered trees for the whole map",
	"auto_detail_radius_m": "Radius around the site centre kept at full tree density",
	"auto_distant_density": "Tree density beyond the detail radius (0 = none)",
}

const SHADER_SLIDERS := [
	{"key": "translucency_strength", "label": "Translucency", "min": 0.0, "max": 1.0},
	{"key": "canopy_roundness", "label": "Roundness", "min": 0.0, "max": 1.0},
	{"key": "color_variation", "label": "Color var", "min": 0.0, "max": 0.25},
	{"key": "foliage_roughness", "label": "Foliage rough", "min": 0.5, "max": 1.0},
	{"key": "ao_strength", "label": "AO", "min": 0.0, "max": 1.0},
	{"key": "subsurface_strength", "label": "Subsurface", "min": 0.0, "max": 1.0},
	{"key": "bark_roughness", "label": "Bark rough", "min": 0.5, "max": 1.0},
	{"key": "bark_ao_strength", "label": "Bark AO", "min": 0.0, "max": 1.0},
	{"key": "bark_color_jitter", "label": "Bark jitter", "min": 0.0, "max": 0.2},
	{"key": "wind_strength", "label": "Wind", "min": 0.0, "max": 0.12},
	{"key": "wind_speed", "label": "Sway", "min": 0.2, "max": 2.0},
	{"key": "hue_jitter", "label": "Hue jitter", "min": 0.0, "max": 0.15},
	# Distance (m) where full 3D trees hand off to baked impostors (Overhaul v2
	# LOD; a per-quality-tier budget may shrink the effective range on dense maps).
	{"key": "tree_detail_distance_m", "label": "Tree detail dist (m)", "min": 60.0, "max": 600.0},
	# Distinct trees grown per species (each a batch of its own): 1 = every
	# maple identical and cheapest, 3 = the default mix, 4 = most varied.
	{"key": "tree_variants", "label": "Tree variants", "min": 1.0, "max": 4.0},
	# End of the photocard band when the LOD ladder runs mesh → photocard →
	# impostor (only meaningful for 3-step ladders; see the "LOD" dropdown).
	{"key": "tree_photocard_distance_m", "label": "Photocard dist (m)", "min": 100.0, "max": 2000.0},
	{"key": "auto_max_tree_instances", "label": "Max tree instances", "min": 2000.0, "max": 24000.0},
	{"key": "auto_detail_radius_m", "label": "Tree detail radius m", "min": 100.0, "max": 2000.0},
	{"key": "auto_distant_density", "label": "Distant tree density", "min": 0.0, "max": 1.0},
]

var _loader: Node = null
var _dock: Control = null
var _active := false
## The kit: the three-column shell (left = type / subspecies / presets,
## centre = the studio patch with the brush under it, right = colours,
## shape sections, shader, forest age, OSM), and the one studio.
var _shell: DesignerShell = null
var _studio_view: StudioViewport = null
## The footer's edit verbs (hidden in one-tree mode, where "Apply to" is a
## section of its own).
var _footer_btns: Array = []
## One-tree mode (the V toolbar's Select → click a tree): the TerrainLoader
## pick descriptor of that plant, {} otherwise. The sliders then edit that
## tree, and the footer offers three scopes — this tree, every one of its
## species in this world, every world (the species default).
var _instance: Dictionary = {}
## The tree's own look as it stands (unprefixed keys; {} = follows its species).
var _instance_base: Dictionary = {}
## Colour picks made in one-tree mode (albedo_tint / highlight_tint / bark_tint).
var _inst_colors: Dictionary = {}
## Map-scope species ids from the style (VegStyleStore.KEY_MAP_SPECIES), so the
## preview resolves a generic species the way the map does.
var _store_map_species: Array = []
var _general_nodes: Array = []
var _inst_bar: VBoxContainer = null
var _inst_header: Label = null
var _inst_this_btn: Button = null
var _inst_world_btn: Button = null
var _inst_all_btn: Button = null
var _inst_reset_btn: Button = null
var _top_rows: Array = []
var _btn_row: HBoxContainer = null
var _type_rows: Array = []
static var _last_species := "shrub"
var _species := "shrub"
var _density := 1.0
var _patch_diameter := 10.0
var _values: Dictionary = {}
var _baseline: Dictionary = {}
var _tints: Dictionary = {}
## Per-subspecies edits made this session (sid -> {family-flat key: value}).
## Editing a NAMED subspecies (Maple, Birch…) routes here instead of _values so
## Apply writes a per-species override — the old behaviour silently retuned the
## whole family, while the preview (which resolved SPECS variants) showed no
## change at all: the single worst preview-vs-apply gap.
var _species_edits: Dictionary = {}
## Store-backed per-species overrides at open (the loader style's
## _species_overrides side channel). Merged with _species_edits at preview time
## so the studio resolves settings EXACTLY like the map render path.
var _store_species_overrides: Dictionary = {}
## Baseline RESOLVED values per subspecies (diff/revert reference while a named
## subspecies is selected). Computed lazily on first visit, reset on Apply.
var _species_baselines: Dictionary = {}
## Quality-tier veg style overlay from the loader (RenderProfile). The map
## render path merges this wherever the player left a key at defaults
## (_veg_style_with_quality); the preview applies the identical rule.
var _quality_style: Dictionary = {}
var _height_label: Label = null
## Grass only: which time of year the preview shows (see GRASS_SEASONS).
var _grass_season_row: HBoxContainer = null
var _grass_season := 0
const GRASS_SEASONS := [["Early summer", 171], ["Today", -1], ["Spring", 110], ["Late summer", 236], ["Winter", 15]]
## Live seasonal uniforms snapshotted per rebuild (see _live_season_uniforms).
var _season_uniforms: Dictionary = {}

## Player OSM-kind → species override (e.g. {"wood": "pine"}). "auto" = biome.
var _osm_species_map: Dictionary = {}
var _osm_opts: Dictionary = {}
## Named species included in the Mixed woodland local blend (id → weight).
var _local_mix: Dictionary = {}
var _local_mix_checks: Dictionary = {}

var _panel: PanelContainer = null
var _viewport: SubViewport = null
var _studio: Node3D = null
var _veg_root: Node3D = null
var _camera: Camera3D = null
var _ground: MeshInstance3D = null
var _species_opt: OptionButton = null
var _subspecies_opt: OptionButton = null
var _preset_opt: OptionButton = null
var _preset_name_edit: LineEdit = null
var _species_section: VBoxContainer = null
var _tint_picker: ColorPickerButton = null
## Per-species highlight + bark tints (exact species keys only — a pick on
## Maple never silently restyles the family). Bark rides <family>_bark_tint /
## the species "bark_tint" override; highlight rides <sid>_highlight_tint.
var _hi_tints: Dictionary = {}
var _bark_tints: Dictionary = {}
var _hi_picker: ColorPickerButton = null
var _bark_picker: ColorPickerButton = null
var _bark_lbl: Label = null
var _density_slider: HSlider = null
var _density_spin: SpinBox = null
var _diameter_slider: HSlider = null
var _diameter_spin: SpinBox = null
var _size_var := 0.25
## The brush's plant scale (V toolbar "Plant scale"), previewed and pushed back.
var _plant_scale := 1.0
var _plant_scale_slider: HSlider = null
var _plant_scale_spin: SpinBox = null
## The Mixed-woodland page edits a VegMix (the SAME dict the Mix brush paints).
var _mix: Dictionary = {}
var _mix_choice_opt: OptionButton = null
var _mix_name_edit: LineEdit = null
var _mix_stats: Label = null
var _size_var_slider: HSlider = null
var _size_var_spin: SpinBox = null
var _shader_sliders: Dictionary = {}
## Forest age profile choices (Phase 9) — id, label.
const FOREST_AGE_OPTIONS: Array = [
	["mature", "Mature stand"],
	["mixed", "Mixed ages"],
	["young", "Young regrowth"],
]
var _forest_age_opt: OptionButton = null
## key -> {pair, label, revert, text} for every slider bound to a `_values` key
## (species shape, mix ratios, advanced shader). Rebuilt with the species
## section, so it is cleared there rather than accumulating freed rows.
var _keyed_sliders: Dictionary = {}
## True once this session has pushed a look to the map: the revert tooltip then
## reads "the last applied value", which is what the baseline actually is.
var _applied_once := false
var _apply_status: Label = null
var _apply_btn: Button = null
var _shader_advanced: VBoxContainer = null
var _rebuild_pending := false
var _rebuild_timer := 0.0
var _cam_dist_mult: float = 1.0
var _subject_r := 0.0
var _subject_fit := 0.0
var _subject_mid_y := 0.0


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	set_process(false)
	_build_ui()


func bind_loader(loader: Node, dock: Control = null) -> void:
	_loader = loader
	_dock = dock


func open(initial_preset: int = -1, species_id: String = "") -> void:
	if _active:
		return
	_species = _last_species
	_load_from_loader()
	if initial_preset >= 0:
		_set_species_from_preset(initial_preset)
	# The legacy dock's brush is only the DEFAULT: a caller that names a
	# preset or a species (the Fill drawer, the V toolbar, the library) gets
	# that one. The dock defaults to Shrub, so taking it unconditionally opened
	# every wood's Tune look on shrubs.
	elif species_id.is_empty() and _dock != null and _dock.has_method("get_paint_species"):
		var dock_sp := str(_dock.call("get_paint_species"))
		if VegSpeciesCatalog.is_paintable(dock_sp):
			_species = dock_sp
			_last_species = dock_sp
	# Explicit species id (library "Species: X" rows, veg-area modal) wins over
	# both the preset and the dock's current brush.
	if not species_id.is_empty() and VegSpeciesCatalog.is_paintable(species_id):
		_species = species_id
		_last_species = species_id
	if _dock != null and _dock.has_method("get_size_var"):
		_size_var = float(_dock.call("get_size_var"))
	# The V toolbar is the brush the player paints with: its density, size
	# variation and plant scale are what the preview must show.
	if _loader != null and _loader.has_method("get_veg_brush"):
		var brush: Dictionary = _loader.call("get_veg_brush")
		if not brush.is_empty():
			_density = float(brush.get("density", _density))
			_size_var = float(brush.get("size_var", _size_var))
			_plant_scale = float(brush.get("scale", _plant_scale))
	_load_mix()
	# A forest mix needs a stand to judge: a 10 m patch shows one tree.
	if _species == "mix" and _patch_diameter < 30.0:
		_patch_diameter = 35.0
	_sync_species_dropdown()
	_refresh_subspecies_dropdown()
	_rebuild_species_section()
	_refresh_preset_dropdown()
	_sync_tint_picker()
	_sync_top_sliders()
	_sync_osm_opts()
	_active = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_process(true)
	_update_ground_and_camera()
	_queue_rebuild(true)
	_shell.open()
	_shell.scroll_top()


func close() -> void:
	if not _active:
		return
	_active = false
	if not _instance.is_empty():
		_instance = {}
		_instance_base = {}
		_inst_colors = {}
		_set_instance_ui(false)
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rebuild_pending = false
	set_process(false)
	_shell.close()


func _process(delta: float) -> void:
	if not _active:
		return
	if _rebuild_pending:
		_rebuild_timer += delta
		if _rebuild_timer >= REBUILD_DEBOUNCE_S:
			_rebuild_pending = false
			_rebuild_preview()


func _queue_rebuild(immediate: bool = false) -> void:
	if immediate:
		_rebuild_pending = false
		_rebuild_preview()
	else:
		_rebuild_pending = true
		_rebuild_timer = 0.0


# ---------------------------------------------------------------------------
# UI
# ---------------------------------------------------------------------------










func _build_ui() -> void:
	_shell = DesignerShell.create("Tune look", "trees", {
		"name_id": MODAL_NAME, "want": Vector2(1500, 900),
		"left_label": "Type & presets", "left_w": 250.0, "right_w": 400.0})
	add_child(_shell)
	_panel = _shell.panel
	_shell.closed.connect(close)
	_build_left(_shell.left)
	_build_centre(_shell.centre)
	_build_right(_shell.right)
	_build_footer()
	_refresh_apply_state()


## Left: what is being tuned — the family, the named species, its presets.
func _build_left(col: VBoxContainer) -> void:
	var type_hdr := SectionHeader.make("Type", "trees")
	col.add_child(type_hdr)
	_species_opt = OptionButton.new()
	_species_opt.name = "veg_type"
	_species_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_species_opt.tooltip_text = "The plant family, or the mixed woodland the Mix brush paints"
	for i in SPECIES_LABELS.size():
		_species_opt.add_item(SPECIES_LABELS[i], i)
	_species_opt.item_selected.connect(_on_species_selected)
	col.add_child(_species_opt)
	var sub_hdr := SectionHeader.make("Subspecies")
	col.add_child(sub_hdr)
	_subspecies_opt = OptionButton.new()
	_subspecies_opt.name = "veg_subspecies"
	_subspecies_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_subspecies_opt.fit_to_longest_item = false
	_subspecies_opt.clip_text = true
	_subspecies_opt.tooltip_text = "A named species of the family, with its own shape and colours"
	_subspecies_opt.item_selected.connect(_on_subspecies_selected)
	col.add_child(_subspecies_opt)
	_type_rows.append_array([type_hdr, _species_opt, sub_hdr, _subspecies_opt])
	_build_preset_row(col)


## Centre: the studio patch, with the brush it is painted with under it.
func _build_centre(col: VBoxContainer) -> void:
	_studio_view = StudioViewport.create({"ground": false, "person": false, "ssao": false,
		"size": Vector2i(960, 640)})
	_studio_view.set_home(0.8, 0.35)
	_studio_view.pitch_min = 0.05
	col.add_child(_studio_view)
	_viewport = _studio_view.viewport
	_studio = _studio_view.world
	_camera = _studio_view.camera
	_studio_view.view_changed.connect(_on_studio_view_changed)
	_build_studio_world()
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UITheme.SPACE_LG)
	grid.add_theme_constant_override("v_separation", 0)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_studio_view.strip.add_child(grid)
	var dens := _labeled_slider(grid, "Density", 0.25, 3.0, _density,
		func(v: float) -> void:
			_density = v
			_queue_rebuild())
	_density_slider = dens.get("slider")
	_density_spin = dens.get("spin")
	var dia := _labeled_slider(grid, "Patch Ø m", 4.0, 60.0, _patch_diameter,
		func(v: float) -> void:
			_patch_diameter = v
			_update_ground_and_camera()
			_queue_rebuild())
	_diameter_slider = dia.get("slider")
	_diameter_spin = dia.get("spin")
	var svar := _labeled_slider(grid, "Size var %", 0.0, 50.0, _size_var * 100.0,
		func(v: float) -> void:
			_size_var = clampf(v / 100.0, 0.0, 0.5)
			_queue_rebuild(), 1.0)
	_size_var_slider = svar.get("slider")
	_size_var_spin = svar.get("spin")
	var psc := _labeled_slider(grid, "Plant scale", 0.25, 3.0, _plant_scale,
		func(v: float) -> void:
			_plant_scale = v
			_queue_rebuild(), 0.05)
	_plant_scale_slider = psc.get("slider")
	_plant_scale_spin = psc.get("spin")
	for pair in [dens, dia, svar, psc]:
		if (pair as Dictionary).get("row") is Control:
			_top_rows.append((pair as Dictionary)["row"])
	_grass_season_row = HBoxContainer.new()
	_grass_season_row.add_theme_constant_override("separation", 8)
	var season_lbl := Label.new()
	season_lbl.text = "Show it in"
	season_lbl.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	season_lbl.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_grass_season_row.add_child(season_lbl)
	var season_opt := OptionButton.new()
	season_opt.name = "grass_season"
	for entry: Array in GRASS_SEASONS:
		season_opt.add_item(str(entry[0]))
	season_opt.select(_grass_season)
	season_opt.tooltip_text = "Grass changes through the year. Pick the time of year to look at."
	season_opt.item_selected.connect(func(i: int) -> void:
		_grass_season = i
		_queue_rebuild(true))
	_grass_season_row.add_child(season_opt)
	_grass_season_row.visible = false
	col.add_child(_grass_season_row)
	_height_label = Label.new()
	_height_label.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_height_label.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_height_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_height_label)


## Right: colours, the species' shape sections, the map-wide knobs.
func _build_right(col: VBoxContainer) -> void:
	_apply_status = Label.new()
	_apply_status.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_apply_status.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_apply_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_apply_status)
	var colours := HBoxContainer.new()
	colours.add_theme_constant_override("separation", UITheme.SPACE_SM)
	_tint_picker = ColorPickerButton.new()
	_tint_picker.custom_minimum_size = Vector2(44, 24)
	_tint_picker.tooltip_text = "Overall foliage colour for this species"
	_tint_picker.color_changed.connect(_on_tint_changed)
	colours.add_child(_tint_picker)
	colours.add_child(_mini_label("Highlight"))
	_hi_picker = ColorPickerButton.new()
	_hi_picker.custom_minimum_size = Vector2(44, 24)
	_hi_picker.tooltip_text = "Sun-lit leaf accent colour (maple's orange, olive's silver…)"
	_hi_picker.color_changed.connect(func(c: Color) -> void:
		if not _instance.is_empty():
			_inst_colors["highlight_tint"] = c
		_hi_tints[_species] = c
		_queue_rebuild())
	colours.add_child(_hi_picker)
	_bark_lbl = _mini_label("Bark")
	colours.add_child(_bark_lbl)
	_bark_picker = ColorPickerButton.new()
	_bark_picker.custom_minimum_size = Vector2(44, 24)
	_bark_picker.tooltip_text = "Trunk + limb bark colour (birch white, redwood rust…)"
	_bark_picker.color_changed.connect(func(c: Color) -> void:
		if not _instance.is_empty():
			_inst_colors["bark_tint"] = c
		_bark_tints[_species] = c
		_queue_rebuild())
	colours.add_child(_bark_picker)
	col.add_child(FormRow.make("Colours", colours, "Foliage tint · sun-lit highlight · bark"))

	_species_section = VBoxContainer.new()
	_species_section.add_theme_constant_override("separation", UITheme.SPACE_XS)
	col.add_child(_species_section)

	var general_from := col.get_child_count()
	var shader_sec := Collapsible.make("Advanced shader", false,
		"Lighting and surface knobs shared by every plant on the map")
	_shader_advanced = shader_sec.body
	_shader_advanced.add_theme_constant_override("separation", 2)
	col.add_child(shader_sec)
	for spec in SHADER_SLIDERS:
		var sd: Dictionary = spec
		var key := str(sd["key"])
		var sl := _keyed_slider(_shader_advanced, key, str(sd["label"]), float(sd["min"]),
			float(sd["max"]),
			float(_values.get(key, VegetationStyleConfig.defaults().get(key, 0.0))))
		_shader_sliders[key] = sl
	_build_forest_age_section(col)
	_build_osm_section(col)
	# Everything from the shader section down is MAP-wide (shader, forest
	# age, OSM binding): hidden while one tree is being tuned.
	for i in range(general_from, col.get_child_count()):
		_general_nodes.append(col.get_child(i))
	_build_instance_bar(col)


func _build_footer() -> void:
	_shell.set_hint("Drag to orbit · wheel to zoom · move a slider and the patch rebuilds · Esc closes")
	_apply_btn = _shell.add_button("Apply to map", DesignerShell.PRIMARY, _apply_to_map,
		"Push this look to the map — the editor stays open so you can keep iterating")
	var brush_btn := _shell.add_button("Apply to brush", DesignerShell.SECONDARY, _apply_to_brush,
		"Paint the next plants with this look only (map unchanged)")
	var default_btn := _shell.add_button("Save as species default", DesignerShell.SECONDARY,
		_save_species_default, "Persist this look as the default for this subspecies")
	var reset_btn := _shell.add_button("Reset", DesignerShell.SECONDARY, _reset_values,
		"Back to the map's current look")
	_footer_btns = [_apply_btn, brush_btn, default_btn, reset_btn]
	_shell.add_button("Close", DesignerShell.SECONDARY, close)


func _mini_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	l.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return l


## A table label's trailing unit → [label, unit].
static func split_unit(label: String) -> Array:
	for su in UNIT_SUFFIXES:
		if label.ends_with(str(su[0])):
			return [label.trim_suffix(str(su[0])), str(su[1])]
	return [label, ""]


func _labeled_slider(parent: Control, label: String, min_v: float, max_v: float,
		start: float, handler: Callable, step: float = -1.0) -> Dictionary:
	var lu := split_unit(label)
	var r := FormRow.slider(str(lu[0]), min_v, max_v, start, step, str(lu[1]), handler)
	parent.add_child(r)
	return {"row": r, "slider": r.control, "spin": r.spin_box, "form": r}


## A slider bound to a `_values` KEY: a FormRow with a per-slider revert
## (shown while the value differs from the baseline) and an amber label.
##
## Phase 8: the modal dumps ~32 sliders per species with no way to tell which
## ones you have actually moved, and "Reset" was all-or-nothing — so a single
## bad experiment cost the whole session's tuning.
func _keyed_slider(parent: Control, key: String, label: String, min_v: float,
		max_v: float, start: float, step: float = -1.0) -> Dictionary:
	var pair := _labeled_slider(parent, label, min_v, max_v, start,
		func(v: float) -> void:
			_record_slider_edit(key, v)
			_refresh_slider_diff(key)
			_refresh_apply_state()
			_queue_rebuild(),
		step)
	var row: FormRow = pair["form"]
	# Hover help: the terse row label can't explain itself.
	if SLIDER_TIPS.has(key):
		row.tooltip_text = str(SLIDER_TIPS[key])
		row.mouse_filter = Control.MOUSE_FILTER_PASS
		row.label.tooltip_text = str(SLIDER_TIPS[key])
	row.with_revert(_revert_key.bind(key), I18n.f("Revert this one slider to {applied_once}", {"applied_once": ( "the last applied value" if _applied_once else "the map's current value")}))
	_keyed_sliders[key] = {
		"pair": pair,
		"label": row.label,
		"revert": row.revert_btn,
		"text": row.label.text,
		"form": row,
	}
	_refresh_slider_diff(key)
	return pair


## Family-prefixed edits on a NAMED subspecies scope to that species (Apply
## writes a per-species override); everything else edits the family/global look.
func _record_slider_edit(key: String, v: float) -> void:
	if _is_named_variant() and _family_prefixed(key):
		var d: Dictionary = _species_edits.get(_species, {})
		d[key] = v / _inst_dim_scale(key)
		_species_edits[_species] = d
	else:
		_values[key] = v


func _revert_key(key: String) -> void:
	if _is_named_variant() and _family_prefixed(key):
		var edits: Dictionary = _species_edits.get(_species, {})
		edits.erase(key)
		var base: Dictionary = _species_baselines.get(_species, {})
		var entry_s: Dictionary = _keyed_sliders.get(key, {})
		if not entry_s.is_empty() and base.has(key):
			SliderSpinRowScript.set_values(entry_s.get("pair", {}),
				float(base[key]) * _inst_dim_scale(key))
		_refresh_slider_diff(key)
		_refresh_apply_state()
		_queue_rebuild(true)
		return
	if not _baseline.has(key):
		return
	_values[key] = _baseline[key]
	var entry: Dictionary = _keyed_sliders.get(key, {})
	if not entry.is_empty():
		SliderSpinRowScript.set_values(entry.get("pair", {}), float(_baseline[key]))
	_refresh_slider_diff(key)
	_refresh_apply_state()
	_queue_rebuild(true)


## Amber label + a live revert button while this key differs from the baseline.
func _refresh_slider_diff(key: String) -> void:
	var entry: Dictionary = _keyed_sliders.get(key, {})
	if entry.is_empty():
		return
	var changed := _key_differs(key)
	var form: FormRow = entry.get("form")
	if form == null or not is_instance_valid(form):
		return
	form.set_dirty(changed)
	form.set_label(("• " + str(entry.get("text", ""))) if changed else str(entry.get("text", "")))


func _key_differs(key: String) -> bool:
	if _is_named_variant() and _family_prefixed(key):
		var edits: Dictionary = _species_edits.get(_species, {})
		if not edits.has(key):
			return false
		var base: Dictionary = _species_baselines.get(_species, {})
		if not base.has(key):
			return true
		return absf(float(edits[key]) - float(base[key])) > 1.0e-4
	if not _baseline.has(key) or not _values.has(key):
		return false
	var a: Variant = _values[key]
	var b: Variant = _baseline[key]
	if a is float or a is int:
		return absf(float(a) - float(b)) > 1.0e-4
	return a != b


func _refresh_all_slider_diffs() -> void:
	for key in _keyed_sliders.keys():
		_refresh_slider_diff(str(key))


## How many keys the player has moved since the last apply — drives the
## Apply button's affordance so "did that take?" is answerable at a glance.
func pending_change_count() -> int:
	var n := 0
	for key in _keyed_sliders.keys():
		if _key_differs(str(key)):
			n += 1
	return n


func _shape_family() -> String:
	if _species == "mix":
		return "mix"
	return VegSpeciesCatalog.mesh_family(_species)


func _rebuild_species_section() -> void:
	if _species_section == null:
		return
	for child in _species_section.get_children():
		# The rows own the keyed-slider entries; drop them together or the diff
		# refresh walks freed Labels.
		child.queue_free()
	for key in _keyed_sliders.keys():
		if not _shader_sliders.has(key):
			_keyed_sliders.erase(key)
	if _shell != null:
		_shell.set_subtitle("Mixed woodland" if _species == "mix" else VegSpeciesCatalog.label_for(_species))
	if _species == "mix":
		_build_mix_section()
		return
	var fam := _shape_family()
	var specs: Array = SPECIES_SHAPE_SLIDERS.get(fam, [])
	if specs.is_empty():
		return
	_species_section.add_child(SectionHeader.make(VegSpeciesCatalog.label_for(_species)))
	if _is_named_variant():
		_ensure_species_baseline()
		var scope_hint := Label.new()
		scope_hint.text = "Edits apply to %s only (pick the family type to restyle all)" \
			% VegSpeciesCatalog.label_for(_species)
		if not _instance.is_empty():
			scope_hint.text = "Edits preview on this tree — choose below where they apply"
		scope_hint.add_theme_font_size_override("font_size", UITheme.FONT_XS)
		scope_hint.add_theme_color_override("font_color", UITheme.C_TEXT_S)
		scope_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_species_section.add_child(scope_hint)
	# Shape archetype dropdown (tree families): the single strongest shape
	# choice, above every slider.
	if fam == "pine" or fam == "deciduous":
		var arch_opt := OptionButton.new()
		var arch_tip := "Overall growth habit — round oak, spreading chestnut, columnar poplar, vase elm, weeping willow, conical fir"
		var arch_key := "%s_archetype" % fam
		var current := str(_resolved_active().get(arch_key, "round"))
		for i in VegTreeArchetypes.IDS.size():
			var aid: String = VegTreeArchetypes.IDS[i]
			arch_opt.add_item(VegTreeArchetypes.label_for(aid), i)
			arch_opt.set_item_metadata(i, aid)
			if aid == current:
				arch_opt.select(i)
		arch_opt.item_selected.connect(func(idx: int) -> void:
			var aid := str(arch_opt.get_item_metadata(idx))
			if _is_named_variant():
				var d: Dictionary = _species_edits.get(_species, {})
				d[arch_key] = aid
				_species_edits[_species] = d
			else:
				_values[arch_key] = aid
			_refresh_apply_state()
			_queue_rebuild())
		_species_section.add_child(FormRow.make("Shape", arch_opt, arch_tip, "", "archetype"))
		# The leaf / branch builder is how a whole FAMILY is built — not a
		# per-tree choice, so one-tree mode leaves it out.
		if _instance.is_empty():
			if fam == "deciduous":
				_build_leaf_builder_row()
			else:
				_build_branch_builder_row()
		_build_lod_chain_row(fam)
	elif VegSpeciesCatalog.is_hedge(_species):
		_build_hedge_shape_row()
	# Sliders display the RESOLVED value for the active species — selecting
	# Birch shows Birch's real dims (SPECS variant / species override), not the
	# family numbers it doesn't render with.
	var resolved := _resolved_active()
	var session_edits: Dictionary = _species_edits.get(_species, {})
	# Grouped, not a flat dump: a deciduous tree has ~32 shape sliders and
	# finding "leaf size" among them meant reading every label. Sections are
	# derived from the key so a new slider files itself.
	var grouped := {}
	for spec in specs:
		var sd: Dictionary = spec
		var sect := slider_section(str(sd["key"]))
		if not grouped.has(sect):
			grouped[sect] = []
		(grouped[sect] as Array).append(sd)
	var hidden := builder_hidden_keys(fam, _values, _species)
	for sect in SECTION_ORDER:
		if not grouped.has(sect):
			continue
		var visible_specs: Array = []
		for spec_v in grouped[sect]:
			if str((spec_v as Dictionary)["key"]) not in hidden:
				visible_specs.append(spec_v)
		if visible_specs.is_empty():
			continue
		var body := _add_collapsible_section(_species_section, str(sect))
		for spec2 in visible_specs:
			var sd2: Dictionary = spec2
			var key := str(sd2["key"])
			var start := float(resolved.get(key, _values.get(key, 0.0)))
			if _is_named_variant() and session_edits.has(key):
				start = float(session_edits[key])
			# One-tree mode: size rows read THIS tree's metres (the record's
			# own scale × the species mesh), not the species mesh.
			var dim_k := _inst_dim_scale(key)
			_keyed_slider(body, key, str(sd2["label"]), float(sd2["min"]) * minf(dim_k, 1.0),
				float(sd2["max"]) * maxf(dim_k, 1.0), start * dim_k)


## Hedges: the outline it is cut to (VegShrubBuilder.HEDGE_SHAPES).
func _build_hedge_shape_row() -> void:
	var opt := OptionButton.new()
	var now := str(_resolved_active().get("shrub_hedge_shape", ""))
	var edits0: Dictionary = _species_edits.get(_species, {})
	now = str(edits0.get("shrub_hedge_shape", now))
	var i := 0
	for spec: Array in [["", "As this hedge grows"], ["box", "Square"],
			["taper", "Wider at the foot"], ["round", "Rounded top"], ["natural", "Left to grow"]]:
		opt.add_item(str(spec[1]), i)
		opt.set_item_metadata(i, str(spec[0]))
		if str(spec[0]) == now:
			opt.select(i)
		i += 1
	opt.item_selected.connect(func(idx: int) -> void:
		var edits: Dictionary = _species_edits.get(_species, {})
		edits["shrub_hedge_shape"] = str(opt.get_item_metadata(idx))
		_species_edits[_species] = edits
		_refresh_apply_state()
		_queue_rebuild())
	_species_section.add_child(FormRow.make("Cut", opt,
		"The shape the hedge is cut to", "", "hedge_shape"))


## Broadleaf foliage: leaf sprays on the twigs (each species' own leaves) or
## the older leaf-shell crowns. Family-wide — it is how every broadleaf is
## built, not a per-species look.
func _build_leaf_builder_row() -> void:
	var opt := OptionButton.new()
	var tip := "Leaf sprays: twigs carrying each species' own leaves, with " \
		+ "gaps and visible limbs. Leaf shells: the older rounded leaf crowns. " \
		+ "Applies to every broadleaf species."
	opt.add_item("Leaf sprays (by species)", 0)
	opt.set_item_metadata(0, "sprays")
	opt.add_item("Leaf shells (older)", 1)
	opt.set_item_metadata(1, "shells")
	var key := VegetationCardFactory.KEY_LEAF_BUILDER
	opt.select(1 if str(_values.get(key, "sprays")) == "shells" else 0)
	opt.item_selected.connect(func(idx: int) -> void:
		_values[key] = str(opt.get_item_metadata(idx))
		_refresh_apply_state()
		# The slider set depends on the builder (shells-only sliders hide).
		_rebuild_species_section.call_deferred()
		_queue_rebuild())
	_species_section.add_child(FormRow.make("Leaves", opt, tip, "", "leaf_builder"))


## Conifers: needle sprays (each species' own habit) or the older whorl
## cards. Family-wide, like Leaves.
func _build_branch_builder_row() -> void:
	var opt := OptionButton.new()
	var tip := "Needle sprays: a real trunk with each species' branches and " \
		+ "foliage. Whorl cards: the older stacked cards (the only look the fur " \
		+ "sliders change). Applies to every conifer species."
	opt.add_item("Needle sprays (by species)", 0)
	opt.set_item_metadata(0, "spray")
	opt.add_item("Whorl cards (older)", 1)
	opt.set_item_metadata(1, "whorl")
	opt.select(1 if str(_values.get("pine_builder", "spray")) == "whorl" else 0)
	opt.item_selected.connect(func(idx: int) -> void:
		_values["pine_builder"] = str(opt.get_item_metadata(idx))
		_refresh_apply_state()
		_rebuild_species_section.call_deferred()
		_queue_rebuild())
	_species_section.add_child(FormRow.make("Branches", opt, tip, "", "pine_builder"))


## Shape sliders the family's CURRENT builder does not read — hidden so every
## slider on the page changes the tree. Leaf sprays ignore the leaf-shell
## look (leaf shape, gaps, lump, shadow proxy); needle sprays ignore the
## whorl cards' fur. Pure, so the liveness selftest can use it.
static func builder_hidden_keys(fam: String, values: Dictionary, species: String = "") -> Array:
	match fam:
		"shrub":
			if str(values.get("shrub_builder", "stems")) == "cards":
				return ["shrub_stems", "shrub_stem_thickness", "shrub_arch", "shrub_bare_base",
					"shrub_unevenness", "shrub_hedge_clip", "shrub_leaf_size",
					"shrub_foliage", "shrub_detail_distance_m"]
			var out := ["shrub_bulk_scale", "shrub_cluster_count", "shrub_cluster_spread",
				"shrub_cluster_size"]
			if VegSpeciesCatalog.is_hedge(species):
				out.append_array(["shrub_stems", "shrub_stem_thickness", "shrub_arch",
					"shrub_bare_base"])
			else:
				out.append("shrub_hedge_clip")
			return out
		"deciduous":
			if str(values.get(VegetationCardFactory.KEY_LEAF_BUILDER, "sprays")) != "shells":
				return ["deciduous_leaf_aspect", "deciduous_leaf_gap", "deciduous_leaf_lump",
					"deciduous_shadow_proxy_visibility"]
		"pine":
			if str(values.get("pine_builder", "spray")) != "whorl":
				return ["pine_fur_strength", "pine_fur_cells", "pine_fur_tuft_size",
					"pine_fur_gap"]
	return []


## Mixed-woodland ratio sliders. Per-species SHAPE (canopy size, etc.) is edited
## on each species' own Type page; here the player tunes only the blend.
## The Mixed-woodland page: a VegMix — the same dict the V toolbar's Mix brush
## paints, scattered by the same VegMix.scatter in the preview. Presets
## (PNW lowland forest …) load a whole forest recipe; every slider edits it.
func _build_mix_section() -> void:
	_species_section.add_child(SectionHeader.make("Forest mix"))
	var prow := HBoxContainer.new()
	prow.add_theme_constant_override("separation", 4)
	_species_section.add_child(prow)
	_mix_choice_opt = OptionButton.new()
	_mix_choice_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mix_choice_opt.fit_to_longest_item = false
	_mix_choice_opt.clip_text = true
	_mix_choice_opt.add_item("— load a preset —")
	_mix_choice_opt.set_item_metadata(0, "")
	var i := 1
	for c in VegMix.choices():
		_mix_choice_opt.add_item(str(c[1]))
		_mix_choice_opt.set_item_metadata(i, str(c[0]))
		i += 1
	_mix_choice_opt.item_selected.connect(func(idx: int) -> void:
		var id := str(_mix_choice_opt.get_item_metadata(idx))
		if id.is_empty():
			return
		var m := VegMix.preset(id)
		if not m.is_empty():
			_mix = m
			_rebuild_species_section()
			_queue_rebuild())
	prow.add_child(_mix_choice_opt)
	var srow := HBoxContainer.new()
	srow.add_theme_constant_override("separation", 4)
	_species_section.add_child(srow)
	_mix_name_edit = LineEdit.new()
	_mix_name_edit.placeholder_text = "Save this mix as…"
	_mix_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	srow.add_child(_mix_name_edit)
	var save := Button.new()
	save.text = "Save"
	save.tooltip_text = "Keep this mix in your library (every map's mix list)"
	save.pressed.connect(func() -> void:
		var nm := _mix_name_edit.text.strip_edges()
		if nm.is_empty():
			return
		VegMix.save_user_mix(nm, _mix)
		_mix_name_edit.text = ""
		_refresh_apply_state(I18n.f("Saved mix \"{nm}\"", {"nm": nm}))
		_rebuild_species_section())
	srow.add_child(save)
	_mix_stats = Label.new()
	_mix_stats.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	_mix_stats.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_mix_stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_species_section.add_child(_mix_stats)

	# Canopy.
	_species_section.add_child(SectionHeader.make("Canopy trees", "", "share of the stand"))
	var trees: Dictionary = _mix.get("trees", {})
	var ids := trees.keys()
	ids.sort()
	for sid in ids:
		_mix_weight_row(str(sid), "trees", 0.0, 1.0, 0.01)
	var add_row := HBoxContainer.new()
	_species_section.add_child(add_row)
	var add_opt := OptionButton.new()
	add_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_opt.add_item("+ Add a tree…")
	add_opt.set_item_metadata(0, "")
	var k := 1
	var cands: Array = VegSpeciesCatalog.CONIFER_IDS.duplicate()
	cands.append_array(VegSpeciesCatalog.DECIDUOUS_IDS)
	for sid in cands:
		if trees.has(sid):
			continue
		add_opt.add_item(VegSpeciesCatalog.label_for(str(sid)))
		add_opt.set_item_metadata(k, str(sid))
		k += 1
	add_opt.item_selected.connect(func(idx: int) -> void:
		var sid := str(add_opt.get_item_metadata(idx))
		if sid.is_empty():
			return
		(_mix["trees"] as Dictionary)[sid] = 0.15
		_rebuild_species_section()
		_queue_rebuild())
	add_row.add_child(add_opt)

	# Understory.
	_species_section.add_child(SectionHeader.make("Understory", "", "plants per tree"))
	var under: Dictionary = _mix.get("understory", {})
	var under_ids := under.keys()
	under_ids.sort()
	for sid: Variant in under_ids:
		_mix_weight_row(str(sid), "understory", 0.0, 4.0, 0.01)
	var uadd := OptionButton.new()
	uadd.name = "mix_add_understory"
	uadd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	uadd.add_item("+ Add a fern or shrub…")
	uadd.set_item_metadata(0, "")
	var ucands: Array = VegSpeciesCatalog.UNDERSTORY_IDS.duplicate()
	ucands.append_array(VegSpeciesCatalog.SHRUB_IDS)
	ucands.append("shrub")
	for sid: Variant in ucands:
		if under.has(sid):
			continue
		uadd.add_item(VegSpeciesCatalog.label_for(str(sid)))
		uadd.set_item_metadata(uadd.item_count - 1, str(sid))
	uadd.item_selected.connect(func(idx: int) -> void:
		var usid := str(uadd.get_item_metadata(idx))
		if usid.is_empty():
			return
		(_mix["understory"] as Dictionary)[usid] = 0.2
		_rebuild_species_section()
		_queue_rebuild())
	_species_section.add_child(uadd)
	_mix_value_row("under_patchy", "In colonies", 0.0, 1.0, 0.01,
		"0 = spread evenly under the trees · 1 = in patches, bare floor between")

	# Stand.
	_species_section.add_child(SectionHeader.make("Stand"))
	_mix_value_row("spacing_m", "Tree spacing m", 2.5, 16.0, 0.1,
		"Canopy spacing at brush density 1 (density divides it)")
	_mix_value_row("patchiness", "Patchiness", 0.0, 1.0, 0.01,
		"0 = species mixed evenly · 1 = each species in its own patches")
	_mix_value_row("patch_m", "Patch size m", 10.0, 150.0, 1.0,
		"How big a single-species patch grows")
	_mix_value_row("young_share", "Young trees", 0.0, 0.7, 0.01,
		"Share of new growth (35–70 % size) among the old")

	# Site look.
	_species_section.add_child(SectionHeader.make("Forest floor & bark", "", "the whole map"))
	_mix_value_row("litter", "Leaf litter", 0.0, 1.0, 0.01,
		"Dead leaves and needles on the ground, all year")
	_mix_value_row("rocks", "Rocks", 0.0, 30.0, 0.5,
		"Granite boulders per 100 trees")
	_mix_value_row("floor_moss", "Floor moss", 0.0, 1.0, 0.01,
		"Moss on the ground under the trees")
	_mix_value_row("bark_moss", "Trunk moss", 0.0, 1.0, 0.01,
		"Moss on trunks and limbs (bigleaf maple most, pine least)")
	_mix_value_row("deadwood", "Stumps & logs", 0.0, 20.0, 0.5,
		"Pieces of deadwood per 100 trees (Terrain: deadwood models)")
	var hint := Label.new()
	hint.text = "The preview is the brush: Mix in the V toolbar paints exactly this. " \
		+ "Edit each tree's shape on its own Type page."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	hint.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_species_section.add_child(hint)


## One species weight in the mix (`group` = trees / understory), with remove.
func _mix_weight_row(sid: String, group: String, lo: float, hi: float, step: float) -> void:
	var g: Dictionary = _mix.get(group, {})
	var pair := _labeled_slider(_species_section, VegSpeciesCatalog.label_for(sid), lo, hi,
		float(g.get(sid, 0.0)),
		func(v: float) -> void:
			var gg: Dictionary = _mix.get(group, {})
			gg[sid] = v
			_mix[group] = gg
			_queue_rebuild(), step)
	var row: HBoxContainer = pair.get("row")
	if row != null:
		var rm := IconButton.make("x", I18n.f("Remove {sid} from the mix", {"sid": VegSpeciesCatalog.label_for(sid)}),
			func() -> void:
				(_mix[group] as Dictionary).erase(sid)
				_rebuild_species_section()
				_queue_rebuild())
		row.add_child(rm)


func _mix_value_row(key: String, label: String, lo: float, hi: float, step: float,
		tip: String) -> void:
	var pair := _labeled_slider(_species_section, label, lo, hi, float(_mix.get(key, 0.0)),
		func(v: float) -> void:
			_mix[key] = v
			_queue_rebuild(), step)
	var row: HBoxContainer = pair.get("row")
	if row != null:
		row.tooltip_text = tip
		row.mouse_filter = Control.MOUSE_FILTER_PASS


## The map's mix (or the V toolbar's chosen preset) into `_mix`.
func _load_mix() -> void:
	_mix = {}
	if _loader != null and _loader.has_method("get_veg_brush"):
		var b: Dictionary = _loader.call("get_veg_brush")
		var mid := str(b.get("mix_id", "map"))
		if mid != "map":
			_mix = VegMix.preset(mid)
	if _mix.is_empty() and _loader != null and _loader.has_method("get_paint_mix"):
		_mix = _loader.call("get_paint_mix")
	if _mix.is_empty():
		_mix = VegMix.preset("pnw_lowland")


func _legacy_build_mix_section() -> void:
	_species_section.add_child(SectionHeader.make("Mixed woodland blend"))
	for i in MIX_KEYS.size():
		var key := MIX_KEYS[i]
		_keyed_slider(_species_section, key, MIX_LABELS[i], 0.0, 1.0,
			float(_values.get(key, 0.0)))
	_species_section.add_child(SectionHeader.make("Local-mix species"))
	var local_hint := Label.new()
	local_hint.text = "Include named sub-types / crops in the mixed blend."
	local_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	local_hint.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	local_hint.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_species_section.add_child(local_hint)
	_local_mix_checks.clear()
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 2)
	_species_section.add_child(grid)
	for sid in LOCAL_MIX_CANDIDATES:
		var cb := CheckBox.new()
		cb.text = VegSpeciesCatalog.label_for(sid)
		cb.button_pressed = float(_local_mix.get(sid, 0.0)) > 0.0
		var captured := sid
		cb.toggled.connect(func(on: bool) -> void:
			if on:
				_local_mix[captured] = 1.0
			else:
				_local_mix.erase(captured)
			_queue_rebuild())
		grid.add_child(cb)
		_local_mix_checks[sid] = cb
	var hint := Label.new()
	hint.text = "Edit each tree's shape on its own Type page."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 11)
	_species_section.add_child(hint)


# ---------------------------------------------------------------------------
# Per-species look presets
# ---------------------------------------------------------------------------

func _build_preset_row(sidebar: VBoxContainer) -> void:
	var hdr := SectionHeader.make("Presets", "", "this species' saved looks")
	sidebar.add_child(hdr)
	_preset_opt = OptionButton.new()
	_preset_opt.name = "veg_preset"
	_preset_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preset_opt.fit_to_longest_item = false
	_preset_opt.clip_text = true
	_preset_opt.tooltip_text = "Load a saved look for this species"
	_preset_opt.item_selected.connect(_on_preset_selected)
	sidebar.add_child(_preset_opt)
	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", UITheme.SPACE_XS)
	sidebar.add_child(row2)
	_preset_name_edit = LineEdit.new()
	_preset_name_edit.placeholder_text = "Save this look as…"
	_preset_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preset_name_edit.text_submitted.connect(func(_t: String) -> void: _on_preset_save())
	row2.add_child(_preset_name_edit)
	row2.add_child(IconButton.make("save", "Save the current look as a named preset", _on_preset_save))
	row2.add_child(IconButton.make("trash-2", "Delete the selected preset", _on_preset_delete))
	_type_rows.append_array([hdr, _preset_opt, row2])


## Refresh the preset dropdown for the current species. Item 0 is a placeholder.
func _refresh_preset_dropdown() -> void:
	if _preset_opt == null:
		return
	_preset_opt.clear()
	_preset_opt.add_item("— presets —", 0)
	_preset_opt.set_item_disabled(0, true)
	for preset_name in VegetationStyleConfig.list_presets(_species):
		_preset_opt.add_item(str(preset_name))
	_preset_opt.select(0)


## Shape sliders + tint for the current subspecies — the unit a preset captures.
## Uses the RESOLVED values (what the active species actually renders with),
## not the family numbers, so a Birch preset saves Birch.
func _species_preset_values() -> Dictionary:
	var out := {}
	var resolved := _resolved_active()
	var session_edits: Dictionary = _species_edits.get(_species, {})
	for spec in SPECIES_SHAPE_SLIDERS.get(_shape_family(), []):
		var key := str((spec as Dictionary)["key"])
		if session_edits.has(key):
			out[key] = session_edits[key]
		elif resolved.has(key):
			out[key] = resolved[key]
		elif _values.has(key):
			out[key] = _values[key]
	out["%s_albedo_tint" % _species] = _tints.get(_species,
		_tints.get(_shape_family(), Color.WHITE))
	return out


func _apply_preset_values(values: Dictionary) -> void:
	for k in values:
		var ks := str(k)
		if ks.ends_with("_albedo_tint"):
			var sid := ks.trim_suffix("_albedo_tint")
			_tints[sid] = values[k]
			if sid == _species or sid == _shape_family():
				_tints[_species] = values[k]
		else:
			_values[k] = values[k]
	_rebuild_species_section()
	_sync_tint_picker()
	_sync_top_sliders()
	_queue_rebuild(true)


func _save_species_default() -> void:
	if _species == "mix" or _species.is_empty():
		return
	VegetationStyleConfig.save_species_default(_species, _species_preset_values())
	if _preset_name_edit != null:
		_preset_name_edit.placeholder_text = I18n.f("Saved {species} default", {"species": VegSpeciesCatalog.label_for(_species)})


func _on_preset_selected(idx: int) -> void:
	if idx <= 0 or _preset_opt == null:
		return
	var preset_name := _preset_opt.get_item_text(idx)
	var values := VegetationStyleConfig.load_preset(_species, preset_name)
	if values.is_empty():
		return
	if _preset_name_edit != null:
		_preset_name_edit.text = preset_name
	_apply_preset_values(values)


func _on_preset_save() -> void:
	if _preset_name_edit == null:
		return
	var preset_name := _preset_name_edit.text.strip_edges()
	if preset_name.is_empty():
		_preset_name_edit.placeholder_text = "Type a name first…"
		return
	VegetationStyleConfig.save_preset(_species, preset_name, _species_preset_values())
	_refresh_preset_dropdown()
	for i in _preset_opt.item_count:
		if _preset_opt.get_item_text(i) == preset_name:
			_preset_opt.select(i)
			break


func _on_preset_delete() -> void:
	if _preset_opt == null:
		return
	var idx := _preset_opt.selected
	if idx <= 0:
		return
	var preset_name := _preset_opt.get_item_text(idx)
	VegetationStyleConfig.delete_preset(_species, preset_name)
	if _preset_name_edit != null:
		_preset_name_edit.text = ""
	_refresh_preset_dropdown()


# ---------------------------------------------------------------------------
# OSM → species picker
# ---------------------------------------------------------------------------

## Slider sections, in the order they are shown (Overhaul v2): the real-unit
## primary knobs first, the four character macros next, everything finer
## collapsed under Foliage detail / Advanced.
const SECTION_SIZE := "Size"
const SECTION_CHARACTER := "Character"
const SECTION_FOLIAGE := "Foliage detail"
const SECTION_GROWTH := "Growth"
const SECTION_DETAIL := "Advanced"
const SECTION_ORDER: Array = [SECTION_SIZE, SECTION_CHARACTER, SECTION_FOLIAGE,
	SECTION_GROWTH, SECTION_DETAIL]
## Sections that start collapsed (per session; the toggle state is remembered in
## _section_open while the modal lives).
const SECTIONS_COLLAPSED_BY_DEFAULT: Array = [SECTION_FOLIAGE, SECTION_DETAIL]

var _section_open: Dictionary = {}


## The sensible LOD ladders — every non-empty subset of the three
## representations in near→far order (an expensive mesh BEYOND a cheap card
## is never what anyone wants, so reversed orders are not offered; the
## underlying `<fam>_detail_chain` string accepts any order for hand edits).
const LOD_CHAIN_PRESETS: Array = [
	["mesh,impostor", "Full 3D → Impostor (default)"],
	["mesh,photocard,impostor", "Full 3D → Photo card → Impostor"],
	["mesh,photocard", "Full 3D → Photo card"],
	["photocard,impostor", "Photo card → Impostor"],
	["photocard", "Photo card only (all distances)"],
	["mesh", "Full 3D only (no LOD)"],
	["impostor", "Impostor only"],
]


## LOD-ladder dropdown for tree families (Overhaul v2.1): which
## representations render, in what order — including "Photo card only", the
## texture-based tree style that Overhaul v2 had orphaned in the never-built
## FAR tier. Same override routing as the archetype dropdown (named
## subspecies → per-species override, family → _values).
func _build_lod_chain_row(fam: String) -> void:
	var opt := OptionButton.new()
	var has_photo := VegSpeciesRegistry.photocard_texture(_species) != null \
			or VegSpeciesRegistry.photocard_texture(fam) != null
	var tip := ("Which tree representations render, near → far. " +
		"Distances: the Tree detail / Photocard sliders under Advanced. " +
		"Photo card needs a texture at assets/vegetation/photocards/<id>.png " +
		"or user://veg_photocards/<id>.png." +
		("" if has_photo else "  (No photocard found for this species — " +
		"photo-card steps will be skipped until one is dropped in.)"))
	var chain_key := "%s_detail_chain" % fam
	var current := ",".join(VegLodPolicy.parse_chain(
		str(_resolved_active().get(chain_key, VegLodPolicy.DEFAULT_CHAIN))))
	var found := false
	for i in LOD_CHAIN_PRESETS.size():
		var preset: Array = LOD_CHAIN_PRESETS[i]
		opt.add_item(str(preset[1]), i)
		opt.set_item_metadata(i, str(preset[0]))
		if str(preset[0]) == current:
			opt.select(i)
			found = true
	if not found:
		# Hand-edited chain outside the preset set: show it verbatim.
		var ci := LOD_CHAIN_PRESETS.size()
		opt.add_item(I18n.f("Custom ({current})", {"current": current}), ci)
		opt.set_item_metadata(ci, current)
		opt.select(ci)
	opt.item_selected.connect(func(idx: int) -> void:
		var chain := str(opt.get_item_metadata(idx))
		if _is_named_variant():
			var d: Dictionary = _species_edits.get(_species, {})
			d[chain_key] = chain
			_species_edits[_species] = d
		else:
			_values[chain_key] = chain
		_refresh_apply_state()
		_queue_rebuild())
	_species_section.add_child(FormRow.make("Detail ladder", opt, tip, "", "lod_chain"))


## Which section a shape-slider key belongs to. Derived from the key so adding a
## slider to SPECIES_SHAPE_SLIDERS files it automatically — a per-entry
## "section" field on ~60 specs would drift the first time someone forgot one.
static func slider_section(key: String) -> String:
	for frag in ["branchiness", "crookedness", "_droop", "foliage_density", "branch_thickness",
			"branch_forking"]:
		if frag in key:
			return SECTION_CHARACTER
	if key.ends_with("_growth_years") or key.ends_with("_senescence_years"):
		return SECTION_GROWTH
	for frag in ["_lod_", "billboard", "shadow_proxy", "vertical_offset",
			"trunk_taper", "tree_detail", "photocard", "detail_chain"]:
		if frag in key:
			return SECTION_DETAIL
	for frag in ["_leaf", "_fur", "_whorl", "_bough", "cells_per_side", "blade",
			"hue_jitter", "_cluster", "_clump"]:
		if frag in key:
			return SECTION_FOLIAGE
	return SECTION_SIZE


## A Collapsible section; returns its body. The open state is remembered per
## title in `_section_open`.
func _add_collapsible_section(parent: Control, title: String) -> VBoxContainer:
	var open := bool(_section_open.get(title,
		not SECTIONS_COLLAPSED_BY_DEFAULT.has(title)))
	var sec := Collapsible.make(title, open)
	sec.body.add_theme_constant_override("separation", 2)
	sec.folding_changed.connect(func(is_folded: bool) -> void:
		_section_open[title] = not is_folded)
	parent.add_child(sec)
	return sec.body


## Forest age profile (veg overhaul Phase 9). The maturity-age sliders above say
## how LONG a plant takes to grow; this says where in that span a freshly seeded
## stand starts — the difference between dropping a mature forest and dropping a
## clear-cut that grows back while you watch.
func _build_forest_age_section(sidebar: VBoxContainer) -> void:
	sidebar.add_child(SectionHeader.make("Forest age", "", "generated forest only"))
	_forest_age_opt = OptionButton.new()
	for spec in FOREST_AGE_OPTIONS:
		_forest_age_opt.add_item(str(spec[1]))
		_forest_age_opt.set_item_metadata(_forest_age_opt.item_count - 1, str(spec[0]))
	_forest_age_opt.item_selected.connect(_on_forest_age_selected)
	sidebar.add_child(FormRow.make("Stand age", _forest_age_opt,
		"Where in its life a freshly seeded stand starts: a mature forest, or a " +
		"clear-cut that grows back while you watch", "", "forest_age"))
	_sync_forest_age_opt()


func _sync_forest_age_opt() -> void:
	if _forest_age_opt == null:
		return
	var cur := str(_values.get("forest_age", VegetationGrowth.FOREST_AGE_MATURE))
	for i in _forest_age_opt.item_count:
		if str(_forest_age_opt.get_item_metadata(i)) == cur:
			_forest_age_opt.select(i)
			return
	_forest_age_opt.select(0)


func _on_forest_age_selected(idx: int) -> void:
	if _forest_age_opt == null:
		return
	_values["forest_age"] = str(_forest_age_opt.get_item_metadata(idx))
	_refresh_apply_state()


func _build_osm_section(sidebar: VBoxContainer) -> void:
	var sec := Collapsible.make("OSM → tree type", false,
		"Which plant type fills each OpenStreetMap area")
	sec.body.add_theme_constant_override("separation", 2)
	sidebar.add_child(sec)
	for entry in BiomePalette.MAPPABLE_KINDS:
		var kind := str((entry as Array)[0])
		var label := str((entry as Array)[1])
		var opt := OptionButton.new()
		var opts := BiomePalette.override_options()
		var labels := BiomePalette.override_labels()
		for i in opts.size():
			opt.add_item(str(labels[i]), i)
		opt.item_selected.connect(func(idx: int) -> void:
			_osm_species_map[kind] = str(BiomePalette.override_options()[idx]))
		sec.body.add_child(FormRow.make(label, opt, "", "", "osm_" + kind))
		_osm_opts[kind] = opt


func _sync_osm_opts() -> void:
	for kind in _osm_opts:
		var opt := _osm_opts[kind] as OptionButton
		if opt == null:
			continue
		var choice := str(_osm_species_map.get(kind, "auto"))
		var idx := BiomePalette.override_options().find(choice)
		opt.select(idx if idx >= 0 else 0)


# ---------------------------------------------------------------------------
# Studio world
# ---------------------------------------------------------------------------

func _build_studio_world() -> void:
	_ground = MeshInstance3D.new()
	_ground.name = "Ground"
	var ground_mat := StandardMaterial3D.new()
	ground_mat.albedo_color = Color(0.22, 0.28, 0.18)
	ground_mat.roughness = 0.95
	_ground.material_override = ground_mat
	_studio.add_child(_ground)
	_veg_root = Node3D.new()
	_veg_root.name = "Vegetation"
	_studio_view.show_node(_veg_root)
	_update_ground_and_camera()


func _update_ground_and_camera() -> void:
	if _ground == null or _studio_view == null:
		return
	var cyl := CylinderMesh.new()
	var r := _patch_diameter * 0.55
	cyl.top_radius = r
	cyl.bottom_radius = r
	cyl.height = 0.06
	_ground.mesh = cyl
	_ground.position.y = -0.03
	_studio_view.target = Vector3(0.0, maxf(_patch_diameter * 0.12, _subject_mid_y), 0.0)
	_studio_view.set_orbit(_studio_view.yaw, _studio_view.pitch,
		_frame_base() * _cam_dist_mult)


## The wheel zoom is kept as a multiple of the patch, so a resized patch is
## framed the way the player left it.
func _on_studio_view_changed() -> void:
	var base := _frame_base()
	if base > 0.0 and _studio_view != null:
		_cam_dist_mult = clampf(_studio_view.dist / base, 0.1, 5.0)





# ---------------------------------------------------------------------------
# Preview scatter + rebuild
# ---------------------------------------------------------------------------

## The flat settings dict the RENDER path would see after Apply: user family
## keys diffed against defaults (exactly what the stores persist), per-species
## overrides (stored + this session's subspecies edits), and the quality-tier
## overlay under the same only-fills-defaults rule as _veg_style_with_quality.
## This single source is what makes the preview WYSIWYG — it used to drop the
## VegStyleStore side channels entirely, so subspecies resolved differently in
## the studio than on the map.
func _merged_settings() -> Dictionary:
	var out := _values.duplicate(true)
	var defaults: Dictionary = VegetationStyleConfig.defaults()
	# User family keys BEFORE the tier overlay (tier values are not user edits).
	var fam_keys: Array = []
	for k in out:
		var ks := str(k)
		if ks.begins_with("_"):
			continue
		if str(VegStyleStore.split_flat_key(ks)[0]).is_empty():
			continue
		if not defaults.has(ks) or not VegStyleStore.values_equal(out[ks], defaults[ks]):
			fam_keys.append(ks)
	fam_keys.sort()
	for k in _quality_style:
		if not out.has(k):
			out[k] = _quality_style[k]
		elif defaults.has(k) and VegStyleStore.values_equal(out[k], defaults[k]):
			out[k] = _quality_style[k]
	out[VegStyleStore.KEY_USER_FAMILY] = fam_keys
	out[VegStyleStore.KEY_SPECIES_OVERRIDES] = _overrides_with_edits()
	if not _store_map_species.is_empty():
		out[VegStyleStore.KEY_MAP_SPECIES] = _store_map_species.duplicate()
	if not _instance.is_empty():
		var look := _instance_look_now()
		if not look.is_empty():
			out[VegSpeciesCatalog.KEY_INSTANCE_OVERRIDE] = look
	var fam := _shape_family()
	var tint: Color = _tints.get(_species, _tints.get(fam, Color.WHITE))
	out["%s_albedo_tint" % _species] = tint
	if fam != _species and fam != "mix":
		out["%s_albedo_tint" % fam] = tint
	var hi: Variant = _hi_tints.get(_species)
	if hi is Color:
		out["%s_highlight_tint" % _species] = hi
		if fam != _species and fam != "mix":
			out["%s_highlight_tint" % fam] = hi
	elif _hi_tints.get(fam) is Color and fam != "mix":
		out["%s_highlight_tint" % fam] = _hi_tints[fam]
	var bark: Variant = _bark_tints.get(_species)
	if not (bark is Color) and fam != "mix":
		bark = _bark_tints.get(fam)
		if bark is Color:
			out["%s_bark_tint" % fam] = bark
			bark = null
	if bark is Color:
		if _is_named_variant():
			# Species-scoped: ride the override channel as the unprefixed
			# "bark_tint" key, exactly how Apply persists it.
			var ov: Dictionary = out[VegStyleStore.KEY_SPECIES_OVERRIDES]
			var d: Dictionary = ov.get(_species, {}) if ov.get(_species) is Dictionary else {}
			d["bark_tint"] = bark
			ov[_species] = d
		else:
			out["%s_bark_tint" % fam] = bark
	out["use_drape"] = false
	return out


## Stored per-species overrides + this session's not-yet-applied subspecies
## edits, in the unprefixed form settings_with_variant consumes.
func _overrides_with_edits() -> Dictionary:
	var out := _store_species_overrides.duplicate(true)
	for sid in _species_edits:
		var fam := VegSpeciesCatalog.mesh_family(str(sid))
		var cur: Dictionary = out.get(sid, {}) if out.get(sid) is Dictionary else {}
		var edits: Dictionary = _species_edits[sid]
		for k in edits:
			var key := str(k)
			var unpref := key.substr(fam.length() + 1) if key.begins_with(fam + "_") else key
			cur[unpref] = edits[k]
		out[sid] = cur
	return out


## True while the active selection is a NAMED subspecies (Maple, Spruce…) rather
## than the generic family — the case where edits scope per-species.
func _is_named_variant() -> bool:
	# One-tree mode scopes like a named subspecies: every shape edit is that
	# tree's, never a family-wide value.
	return _species != "mix" and (_species != _shape_family() or not _instance.is_empty())


func _family_prefixed(key: String) -> bool:
	return key.begins_with(_shape_family() + "_")


## The fully resolved flat dict for the ACTIVE species — what its mesh builder
## sees. Sliders display these values, so selecting Birch shows Birch's real
## dims instead of the family numbers it doesn't use.
func _resolved_active() -> Dictionary:
	if _species == "mix":
		return _values
	return VegSpeciesCatalog.settings_with_variant(_species, _merged_settings(),
		VegetationCardFactory.SPECS)


## Snapshot the resolved per-species state before any session edits — the
## reference the per-slider diff/revert compares against for a named variant.
func _ensure_species_baseline() -> void:
	if _species == "mix" or _species_baselines.has(_species):
		return
	var stash: Variant = _species_edits.get(_species)
	_species_edits.erase(_species)
	_species_baselines[_species] = VegSpeciesCatalog.settings_with_variant(
		_species, _merged_settings(), VegetationCardFactory.SPECS)
	if stash is Dictionary:
		_species_edits[_species] = stash


func _apply_studio(mat: ShaderMaterial, species: String = "") -> void:
	if mat == null:
		return
	mat.set_shader_parameter("use_drape", false)
	# The studio is a private world: the map's cloud shadows do not fall here.
	mat.set_shader_parameter("cloud_shadow_receive", 0.0)
	# Nor the weather look (snow cover, glaze, frost) of a hazard standing outside.
	mat.set_shader_parameter("wx_look_receive", 0.0)
	# Nor the map's snow by height.
	mat.set_shader_parameter("snow_map_receive", 0.0)
	mat.set_shader_parameter("sun_direction", STUDIO_SUN)
	mat.set_shader_parameter("night_factor", 0.0)
	mat.set_shader_parameter("haze_strength", 0.12)
	mat.set_shader_parameter("drape_match_strength", 0.0)
	# WYSIWYG seasonal state: on the map VegetationEnvironmentSync continuously
	# drives these from the live clock (autumn tint, leaf drop, snow, spring bud).
	# The studio is an isolated viewport with no env-sync, so without this it would
	# always show a peak-summer full-green tree — which is why a tree tuned here
	# looked nothing like the same tree placed under the map's current season.
	# Fixed daylight (night_factor 0, STUDIO_SUN) is kept so the tuned look stays
	# lit regardless of the in-world time of day.
	mat.set_shader_parameter("autumn", float(_season_uniforms.get("autumn", 0.0)))
	mat.set_shader_parameter("leaf_coverage", float(_season_uniforms.get("leaf_coverage", 1.0)))
	mat.set_shader_parameter("spring_bud", float(_season_uniforms.get("spring_bud", 0.0)))
	mat.set_shader_parameter("winter", float(_season_uniforms.get("winter", 0.0)))
	mat.set_shader_parameter("summer", float(_season_uniforms.get("summer", 1.0)))
	mat.set_shader_parameter("snow_amount", float(_season_uniforms.get("snow_amount", 0.0)))
	mat.set_shader_parameter("snow_depth_m", float(_season_uniforms.get("snow_depth_m", 0.0)))
	# Grass shader reads seasonal growth as "growth".
	mat.set_shader_parameter("growth", float(_season_uniforms.get("grass_growth", 1.0)))
	if not species.is_empty():
		mat.set_shader_parameter("deciduousness", _deciduousness_for(species))


## Delegates to the ONE shared resolution (registry phenology first) so the
## preview shows exactly what the map's env-sync will render. This used to be
## a hand-rolled copy that never consulted VegSpeciesRegistry: spruce / fir /
## cedar / redwood previewed at 0.8 deciduousness (evergreen conifers, 0.0)
## and palm at 1.0 — so painting a pine from a preview that had just shown it
## dropping needles looked like a paint bug, not a preview bug.
func _deciduousness_for(species: String) -> float:
	return VegSpeciesRegistry.deciduousness_for(species)


## Live seasonal/snow signals from the running map (group "main_scene"), matching
## the uniforms VegetationEnvironmentSync pushes. Peak-summer defaults when no map
## is running yet (e.g. the modal opened before a location loads).
func _live_season_uniforms() -> Dictionary:
	var out := {
		"autumn": 0.0, "leaf_coverage": 1.0, "spring_bud": 0.0,
		"winter": 0.0, "summer": 1.0, "snow_amount": 0.0, "snow_depth_m": 0.0,
		"grass_growth": 1.0,
	}
	if not is_inside_tree():
		return out
	var main := get_tree().get_first_node_in_group("main_scene")
	if main == null:
		return out
	if main.has_method("get_season_signals"):
		var s: Dictionary = main.call("get_season_signals")
		out["autumn"] = float(s.get("autumn", 0.0))
		out["leaf_coverage"] = float(s.get("leaf_coverage", 1.0))
		out["spring_bud"] = float(s.get("bud", 0.0))
		out["winter"] = float(s.get("winter", 0.0))
		out["summer"] = float(s.get("summer", 1.0))
		out["grass_growth"] = float(s.get("grass_growth", 1.0))
	if main.has_method("get_snow_amount"):
		out["snow_amount"] = clampf(float(main.call("get_snow_amount")), 0.0, 1.0)
	if main.has_method("get_snow_depth_m"):
		out["snow_depth_m"] = float(main.call("get_snow_depth_m"))
	return out


func _base_spacing() -> float:
	match _shape_family():
		"grass_lawn":
			return 0.75
		"grass_field":
			return 1.1
		"shrub":
			return maxf(0.4, float(_resolved_active().get("shrub_card_w", 1.4)) * 1.5)
		"pine":
			return 6.0
		"deciduous":
			return 8.0
		"mix":
			return 6.5
		_:
			return 4.0


func _effective_spacing() -> float:
	return maxf(0.35, _base_spacing() / maxf(_density, 0.25))


func _scatter_spots() -> Array:
	# A hedge is shown the way it stands: a run of sections.
	if VegSpeciesCatalog.is_hedge(_species):
		return VegHedge.sections(PackedVector2Array([
			Vector2(-_patch_diameter * 0.35, 0.0), Vector2(_patch_diameter * 0.1, 0.0),
			Vector2(_patch_diameter * 0.35, _patch_diameter * 0.2)]), false, _plant_scale)
	# One-tree mode: that one tree, at its own scale, in the middle.
	if not _instance.is_empty():
		return [{"x": 0.0, "z": 0.0, "scale": _plant_scale}]
	var radius := _patch_diameter * 0.5
	var poly := VegetationPaint.circle_polygon(Vector2.ZERO, radius, 28)
	var rng := RandomNumberGenerator.new()
	rng.seed = PREVIEW_SEED
	var fam := _shape_family()
	var max_count := 500 if fam.begins_with("grass_") else 64
	var spots := VegetationPaint.poisson_fill(poly, _effective_spacing(), rng, [], max_count)
	var scales := VegetationStyleConfig.scales_from_size_var(_size_var)
	for item in spots:
		if item is Dictionary:
			(item as Dictionary)["scale"] = lerpf(scales.x, scales.y, rng.randf())
	return spots


func _rebuild_preview() -> void:
	if _veg_root == null:
		return
	# The old plants are freed at the end of the frame: hide them now so the
	# framing below measures only the new ones.
	for old_child in _veg_root.get_children():
		if old_child is Node3D:
			(old_child as Node3D).visible = false
	_rebuild_preview_inner()
	_fit_camera_to_plants()


## Tall plants on a small patch (10 m shrubs on a 10 m patch) used to open
## cropped: the camera was set from the patch alone. The distance is now the
## larger of the patch's and what shows the plants whole; the wheel zoom is
## still kept as a multiple of it.
func _fit_camera_to_plants() -> void:
	if _studio_view == null or _veg_root == null:
		return
	var bb := _studio_view.subject_aabb(_veg_root)
	var r := bb.size.length() * 0.5
	var was := _subject_r
	_subject_r = r
	_subject_fit = _studio_view.fit_distance(bb, 0.85) if r > 0.001 else 0.0
	_subject_mid_y = bb.get_center().y if r > 0.001 else 0.0
	if absf(was - r) > maxf(0.25, was * 0.08):
		_update_ground_and_camera()


func _frame_base() -> float:
	var base := _patch_diameter * 1.2
	return maxf(base, _subject_fit)


func _rebuild_preview_inner() -> void:
	if _veg_root == null:
		return
	for child in _veg_root.get_children():
		child.queue_free()
	if _height_label != null:
		_height_label.text = ""
	_season_uniforms = _live_season_uniforms()
	var settings := _merged_settings()
	if _grass_season_row != null:
		_grass_season_row.visible = _shape_family() in VegetationLayer.GRASS_SPECIES
	var spots: Array = _scatter_spots()
	if spots.is_empty():
		return
	var fam := _shape_family()
	if fam in VegetationLayer.GRASS_SPECIES:
		_build_grass_preview(spots, settings)
	elif _species == "mix":
		_build_vegmix_preview(settings)
	else:
		_build_species_cards(_species, spots, settings)


## Studio preview of a mixed woodland: each spot is assigned by mix ratio +
## local-mix named species, then drawn as one MultiMesh per constituent.
func _build_mix_preview(spots: Array, settings: Dictionary) -> void:
	var weights := _mix_weight_dict()
	if weights.is_empty():
		weights = {"pine": 0.5, "deciduous": 0.5}
	var rng := RandomNumberGenerator.new()
	rng.seed = PREVIEW_SEED + 17
	var by_species: Dictionary = {}
	for item in spots:
		if not (item is Dictionary):
			continue
		var sp := BiomePalette.pick_species(weights, rng)
		if not by_species.has(sp):
			by_species[sp] = []
		(by_species[sp] as Array).append(item)
	for sp in by_species:
		if not (by_species[sp] as Array).is_empty():
			_build_species_cards(str(sp), by_species[sp], settings)


## The Mixed-woodland preview: VegMix.scatter over the patch — the brush's own
## scatter — drawn per species AND per instance variant (the meshes the world
## draws), with the mix's deadwood, trunk moss and a moss tint on the floor.
func _build_vegmix_preview(settings: Dictionary) -> void:
	var poly := VegetationPaint.circle_polygon(Vector2.ZERO, _patch_diameter * 0.5, 40)
	var items := VegMix.scatter(poly, _mix, PREVIEW_SEED, {"density": _density,
		"size_var": _size_var, "scale": _plant_scale, "cap": 900})
	var n_var := clampi(int(round(float(settings.get(VegetationRuntime.KEY_TREE_VARIANTS,
		VegetationRuntime.DEFAULT_TREE_VARIANTS)))), 1, 4)
	var groups := {}
	var bulk := {}
	var n_trees := 0
	var n_under := 0
	for it in items:
		var d: Dictionary = it
		var sid := str(d["species"])
		var fam := VegSpeciesCatalog.mesh_family(sid)
		var is_tree := fam == "pine" or fam == "deciduous"
		var k := VegetationRuntime.variant_index(d, n_var) if is_tree else 0
		var key := "%s|%d" % [sid, k]
		if not groups.has(key):
			groups[key] = {"species": sid, "fam": fam, "k": k, "tree": is_tree, "recs": []}
		(groups[key]["recs"] as Array).append(d)
		if is_tree:
			n_trees += 1
			if not bulk.has(sid):
				bulk[sid] = []
			(bulk[sid] as Array).append(d)
		else:
			n_under += 1
	var s := settings.duplicate()
	s["bark_moss"] = float(_mix.get("bark_moss", 0.0))
	for key in groups:
		var g: Dictionary = groups[key]
		var sk := s
		if bool(g["tree"]):
			sk = s.duplicate()
			sk["%s_variant_index" % str(g["fam"])] = int(g["k"])
		_build_species_cards(str(g["species"]), g["recs"], sk)
	var dw := s.duplicate()
	dw.merge(VegMix.style_extras(_mix), true)
	if _loader != null and _loader.has_method("get_vegetation_style"):
		var st: Dictionary = _loader.call("get_vegetation_style")
		dw[VegDeadwood.KEY_MODELS] = st.get(VegDeadwood.KEY_MODELS, "")
	VegDeadwood.rebuild(_veg_root, [bulk], func(_x: float, _z: float) -> float: return 0.0, dw)
	if _ground != null and _ground.material_override is StandardMaterial3D:
		var gm := _ground.material_override as StandardMaterial3D
		gm.albedo_color = Color(0.22, 0.28, 0.18).lerp(VegFloorMoss.DEFAULT_COLOR * 0.75,
			clampf(float(_mix.get("floor_moss", 0.0)), 0.0, 1.0) * 0.8)
		gm.albedo_color = gm.albedo_color.lerp(Color(0.36, 0.27, 0.19),
			clampf(float(_mix.get("litter", 0.0)), 0.0, 1.0) * 0.92)
	if _mix_stats != null:
		var area_ha := PI * pow(_patch_diameter * 0.5, 2.0) / 10000.0
		_mix_stats.text = I18n.f("Preview: {n_trees} and {n_under} on {area_ha} ha (≈ {area_ha_2} trees / ha)", {
			"n_trees": UiText.count(n_trees, "tree"),
			"n_under": UiText.count(n_under, "understory plant"),
			"area_ha": "%.2f" % area_ha,
			"area_ha_2": "%d" % (int(round(float(n_trees) / maxf(area_ha, 0.0001)))),
		})


func _build_card_preview(spots: Array, settings: Dictionary) -> void:
	_build_species_cards(_species, spots, settings)


func _build_species_cards(species: String, spots: Array, settings: Dictionary) -> void:
	# Shrubs and hedges draw a few different plants, as the world does.
	if VegSpeciesCatalog.mesh_family(species) == "shrub" \
			and VegetationCardFactory.shrub_builder_on(settings) \
			and not settings.has("shrub_variant_index"):
		for k in VegetationRuntime.SHRUB_VARIANTS:
			var own: Array = []
			for item in spots:
				if item is Dictionary and VegetationRuntime.variant_index(item,
						VegetationRuntime.SHRUB_VARIANTS) == k:
					own.append(item)
			if own.is_empty():
				continue
			var sk := settings.duplicate()
			sk["shrub_variant_index"] = k
			_build_species_cards(species, own, sk)
		return
	VegetationCardFactory.clear_foot_cache()
	var mesh: ArrayMesh
	if VegetationCardFactory.canopy_lod_enabled(species, settings):
		mesh = VegetationCardFactory.mesh_for_canopy_lod(species, settings, VegetationCardFactory.CanopyLodTier.NEAR)
	else:
		mesh = VegetationCardFactory.mesh_for_species(species, settings)
	
	var use_surface := VegetationCardFactory.mesh_has_surface_materials(species)
	var mat: ShaderMaterial = null
	if not use_surface:
		mat = VegetationCardFactory.material_for_species(species, settings)
		_apply_studio(mat, species)
	else:
		for surf_i in mesh.get_surface_count():
			var sm := mesh.surface_get_material(surf_i) as ShaderMaterial
			_apply_studio(sm, species)
	var species_scale := VegetationCardFactory.species_bulk_scale(species, settings)
	var foot_y := VegetationCardFactory.foot_local_y(species, settings)
	var family := VegetationCardFactory.mesh_family(species)
	var vert_off := VegetationLayer.vertical_offset_for(family, settings)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = spots.size()
	var i := 0
	for item in spots:
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var x := float(d.get("x", 0.0))
		var z := float(d.get("z", 0.0))
		var yaw := float(d.get("yaw", 0.0))
		var sc := float(d.get("scale", 1.0)) * species_scale
		if VegSpeciesCatalog.is_hedge(species):
			mm.set_instance_transform(i, VegetationRuntime.hedge_transform(d,
				func(_x: float, _z: float) -> float: return 0.0, sc, vert_off))
			i += 1
			continue
		mm.set_instance_transform(i, VegetationPaint.build_transform(
			x, 0.0, z, yaw, sc, false, Vector3.UP, vert_off, foot_y))
		i += 1
	mm.instance_count = i
	if i == 0:
		return
	var mi := MultiMeshInstance3D.new()
	mi.name = "PreviewBulk_%s" % species
	mi.multimesh = mm
	if not use_surface:
		mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_veg_root.add_child(mi)
	# Height gauge for the ACTIVE species: painted trees render at exactly this
	# size; auto-scattered forests scale every tree to its own OSM/species
	# target height instead — the honest explanation for why the two differ.
	if species == _species and _height_label != null and mesh != null:
		var h := mesh.get_aabb().size.y * species_scale
		_height_label.text = ("Painted %s ≈ %.1f m tall · auto forests scale each " +
			"tree to its OSM/species height") % [VegSpeciesCatalog.label_for(species), h]


## Current mix ratios as a species-weight dict (drops zero weights).
func _mix_weight_dict() -> Dictionary:
	var style := {"local_mix": _local_mix.duplicate(true)}
	for i in MIX_KEYS.size():
		style[MIX_KEYS[i]] = float(_values.get(MIX_KEYS[i], 0.0))
	return BiomePalette.mix_weights_from_style(style)


func _build_grass_preview(_spots: Array, settings: Dictionary) -> void:
	# The world's own renderer (SwardRuntime) on a round patch: real blades
	# near the camera, the ground carpet under them, wildflowers in a meadow,
	# at the height and colour the calendar gives them today.
	var kind := "lawn" if _shape_family() == "grass_lawn" else "meadow"
	var poly := VegetationPaint.circle_polygon(Vector2.ZERO, _patch_diameter * 0.5, 40)
	var now_h := 0.0
	var lat := 45.0
	if is_inside_tree():
		var main := get_tree().get_first_node_in_group("main_scene")
		if main != null and main.has_method("get_absolute_hours"):
			now_h = float(main.call("get_absolute_hours"))
		if main != null and main.get("latitude") != null:
			lat = float(main.get("latitude"))
	var today_h := now_h
	var doy := int((GRASS_SEASONS[clampi(_grass_season, 0, GRASS_SEASONS.size() - 1)] as Array)[1])
	if doy >= 0:
		# The same season in the south is half a year on.
		if lat < 0.0:
			doy = (doy + 182) % 365
		var year_start := GrassSward.days_before_year(GrassSward.year_of_abs_day(GrassSward.sward_day(now_h)))
		now_h = float(year_start + doy) * 24.0 + 14.0
	var rt := SwardRuntime.new()
	rt.name = "PreviewGrass"
	rt.external_env = true
	rt.fade_scale = 4.0
	rt.hour_override = now_h
	rt.on_material = func(m: ShaderMaterial) -> void: _apply_studio(m, _species)
	var src := {"records": {}, "areas": [{"kind": kind, "poly": poly}], "holes": [],
		"settings": settings, "lat": lat}
	_veg_root.add_child(rt)
	rt.setup(func(_x: float, _z: float) -> float: return 0.0,
		func() -> Dictionary: return src, func() -> float: return now_h)
	var look := SwardRuntime.look_for(kind, settings, lat, now_h)
	if _height_label != null:
		var days := float(look.get("since_cut_d", 0.0))
		var txt := I18n.f("{h} cm tall", {"h": "%.0f" % (float(look["height_m"]) * 100.0)})
		if kind == "lawn" and days < 60.0:
			txt += " · " + I18n.f("mown {d} ago", {"d": UiText.count(int(round(days)), "day")})
		if doy >= 0:
			var real := SwardRuntime.look_for(kind, settings, lat, today_h)
			txt += " · " + I18n.f("today in the world: {h} cm", {"h": "%.0f" % (float(real["height_m"]) * 100.0)})
		_height_label.text = txt


# ---------------------------------------------------------------------------
# Data load / apply
# ---------------------------------------------------------------------------

func _load_from_loader() -> void:
	var shape := {}
	var style := VegetationStyleConfig.defaults()
	if _loader != null:
		if _loader.has_method("get_vegetation_settings"):
			shape = _loader.call("get_vegetation_settings")
		if _loader.has_method("get_vegetation_style"):
			style = _loader.call("get_vegetation_style")
	_load_from_state(shape, style)


## Pure-data state load, split from the loader fetch so the WYSIWYG parity
## selftest can feed the modal the exact style dict the render path uses and
## assert both resolve to the identical mesh.
func _load_from_state(shape: Dictionary, style: Dictionary) -> void:
	# Precedence MUST match the render path (Phase 2): the style store is the
	# authority and the layer contributes only SPARSE user deltas
	# (user_settings()), merged on top. get_vegetation_settings() returns
	# exactly those deltas now — an empty dict on an untouched map.
	_values = {}
	for k in style:
		if k.ends_with("_albedo_tint") or k.ends_with("_highlight_tint"):
			continue
		if typeof(style[k]) in [TYPE_FLOAT, TYPE_INT, TYPE_BOOL]:
			_values[k] = style[k]
		elif (str(k).ends_with("_archetype")
				or k == VegetationCardFactory.KEY_LEAF_BUILDER or k == "pine_builder"
				or k == "shrub_builder") \
				and style[k] is String:
			# v3 shape archetype + the leaf builder (string enums) ride the
			# value model too.
			_values[k] = style[k]
	for k in shape:
		_values[k] = shape[k]
	# WYSIWYG side channels: per-species overrides ride the style dict as
	# VegStyleStore's _species_overrides (a Dictionary, so the typed copy above
	# skipped it — and with it, every subspecies resolved differently in the
	# studio than on the map). The quality-tier overlay lives on the loader.
	_store_species_overrides = {}
	var raw_over: Variant = style.get(VegStyleStore.KEY_SPECIES_OVERRIDES, {})
	if raw_over is Dictionary:
		_store_species_overrides = (raw_over as Dictionary).duplicate(true)
	_store_map_species = []
	var raw_ms: Variant = style.get(VegStyleStore.KEY_MAP_SPECIES, [])
	if raw_ms is Array:
		_store_map_species = (raw_ms as Array).duplicate()
	_quality_style = {}
	if _loader != null and _loader.has_method("veg_quality_tier_style"):
		_quality_style = _loader.call("veg_quality_tier_style")
	_species_edits = {}
	_species_baselines = {}
	# Seed highlight/bark from the map's stored FAMILY-level colours: they are
	# Colors, so the typed float copy above drops them, and without seeding the
	# preview would render family defaults while the map keeps the stored look
	# (species-level entries need no seeding — they resolve through the
	# override side channel). Session picks then overwrite these entries.
	_hi_tints = {}
	_bark_tints = {}
	for k in style:
		var ks := str(k)
		if ks.ends_with("_highlight_tint") and style[k] is Color:
			var sid := ks.trim_suffix("_highlight_tint")
			if sid in VegSpeciesCatalog.BASE_FAMILIES:
				_hi_tints[sid] = style[k]
		elif ks.ends_with("_bark_tint") and style[k] is Color:
			var sidb := ks.trim_suffix("_bark_tint")
			if sidb in VegSpeciesCatalog.BASE_FAMILIES:
				_bark_tints[sidb] = style[k]
	_tints = {
		"pine": style.get("pine_albedo_tint", Color.WHITE),
		"deciduous": style.get("deciduous_albedo_tint", Color.WHITE),
		"shrub": style.get("shrub_albedo_tint", Color.WHITE),
		# "mix" has no tint of its own — its trees use their own species tints;
		# present only so the SPECIES_IDS-keyed baseline/apply loops don't miss it.
		"mix": Color.WHITE,
		"grass_lawn": style.get("grass_lawn_albedo_tint", Color.WHITE),
		"grass_field": style.get("grass_field_albedo_tint", Color.WHITE),
	}
	for sid in VegSpeciesCatalog.all_selectable_ids():
		var tk := "%s_albedo_tint" % sid
		if style.has(tk):
			_tints[sid] = style[tk]
		var saved := VegetationStyleConfig.load_species_default(sid)
		if saved.has(tk):
			_tints[sid] = saved[tk]
		for k in saved:
			if not str(k).ends_with("_albedo_tint") and not str(k).ends_with("_highlight_tint"):
				if typeof(saved[k]) in [TYPE_FLOAT, TYPE_INT, TYPE_BOOL] and not _values.has(k):
					_values[k] = saved[k]
	var raw_map: Dictionary = style.get("osm_species_map", {})
	_osm_species_map = {}
	for k in raw_map:
		_osm_species_map[str(k)] = str(raw_map[k])
	_local_mix = {}
	var raw_local: Variant = style.get("local_mix", {})
	if raw_local is Dictionary:
		for k in raw_local:
			var w := maxf(float(raw_local[k]), 0.0)
			if w > 0.0:
				_local_mix[str(k)] = w
	_baseline = _values.duplicate(true)
	for species in SPECIES_IDS:
		_baseline["%s_albedo_tint" % species] = _tints[species]
	_baseline["osm_species_map"] = _osm_species_map.duplicate(true)
	_baseline["local_mix"] = _local_mix.duplicate(true)
	# Density slider drives the auto-forest density (auto_density_scale) and the
	# brush; reflect the map's stored value so it matches what's on the ground.
	if style.has("auto_density_scale"):
		_density = clampf(float(style.get("auto_density_scale", 1.0)), 0.25, 3.0)
	elif _dock != null and _dock.has_method("get_paint_density"):
		_density = float(_dock.call("get_paint_density"))


func _sync_top_sliders() -> void:
	SliderSpinRowScript.set_values({"slider": _density_slider, "spin": _density_spin}, _density)
	SliderSpinRowScript.set_values({"slider": _diameter_slider, "spin": _diameter_spin}, _patch_diameter)
	if _size_var_slider != null:
		SliderSpinRowScript.set_values({"slider": _size_var_slider, "spin": _size_var_spin}, _size_var * 100.0)
	if _plant_scale_slider != null:
		SliderSpinRowScript.set_values({"slider": _plant_scale_slider, "spin": _plant_scale_spin}, _plant_scale)
	for key in _shader_sliders:
		if _values.has(key):
			SliderSpinRowScript.set_values(_shader_sliders[key], float(_values[key]))


func _shape_dict() -> Dictionary:
	var out := {}
	var shape_keys: Array[String] = []
	for species in SPECIES_IDS:
		for spec in SPECIES_SHAPE_SLIDERS.get(species, []):
			shape_keys.append(str((spec as Dictionary)["key"]))
	shape_keys.append("vertical_offset_m")
	# v3 archetype enums (dropdown, not a slider).
	shape_keys.append("deciduous_archetype")
	shape_keys.append("pine_archetype")
	shape_keys.append(VegetationCardFactory.KEY_LEAF_BUILDER)
	shape_keys.append("pine_builder")
	shape_keys.append("shrub_builder")
	for k in shape_keys:
		if _values.has(k):
			out[k] = _values[k]
	return out


func _style_dict() -> Dictionary:
	var out := {}
	for spec in SHADER_SLIDERS:
		var key := str((spec as Dictionary)["key"])
		if _values.has(key):
			out[key] = _values[key]
	for species in SPECIES_IDS:
		var tk := "%s_albedo_tint" % species
		out[tk] = _tints.get(species, Color.WHITE)
	# Persist the active subspecies tint so paint/rebuild can prefer it.
	if _species != "mix" and not _species.is_empty():
		out["%s_albedo_tint" % _species] = _tints.get(_species,
			_tints.get(_shape_family(), Color.WHITE))
	# Highlight tints: the store routes named-subspecies keys to the species
	# layer and family keys to the family layer on its own.
	for sid in _hi_tints:
		out["%s_highlight_tint" % sid] = _hi_tints[sid]
	# Bark: family-level entries only — named-subspecies bark is persisted as a
	# species override in _apply_to_map.
	for sid in _bark_tints:
		if str(sid) == VegSpeciesCatalog.mesh_family(str(sid)):
			out["%s_bark_tint" % sid] = _bark_tints[sid]
	out["osm_species_map"] = _osm_species_map.duplicate(true)
	out["local_mix"] = _local_mix.duplicate(true)
	for key in MIX_KEYS:
		if _values.has(key):
			out[key] = _values[key]
	# Density drives the auto (OSM) forest scatter density on Apply to map.
	out["auto_density_scale"] = _density
	out["forest_age"] = str(_values.get("forest_age", VegetationGrowth.FOREST_AGE_MATURE))
	return out


## Full per-instance look snapshot (shape + shader + tint) for "Apply to brush":
## stamped as card_settings onto trees the player paints next, so they keep this
## look independent of later "Apply to map" changes.
func _brush_card() -> Dictionary:
	var out := _shape_dict()
	# A named subspecies paints with ITS resolved look, not the family's.
	if _is_named_variant():
		var resolved := _resolved_active()
		for spec in SPECIES_SHAPE_SLIDERS.get(_shape_family(), []):
			var key := str((spec as Dictionary)["key"])
			if resolved.has(key):
				out[key] = resolved[key]
	for sid in _hi_tints:
		out["%s_highlight_tint" % sid] = _hi_tints[sid]
	var brush_bark: Variant = _bark_tints.get(_species, _bark_tints.get(_shape_family()))
	if brush_bark is Color:
		out["%s_bark_tint" % _shape_family()] = brush_bark
	for spec in SHADER_SLIDERS:
		var key := str((spec as Dictionary)["key"])
		if _values.has(key):
			out[key] = _values[key]
	for species in SPECIES_IDS:
		out["%s_albedo_tint" % species] = _tints.get(species, Color.WHITE)
	if _species != "mix" and not _species.is_empty():
		out["%s_albedo_tint" % _species] = _tints.get(_species,
			_tints.get(_shape_family(), Color.WHITE))
	return out


func _apply_to_map() -> void:
	if _loader == null:
		return
	# The plain shrub tuned with the new builder: drop the old cards' "Bulk x" and
	# the sinking that went with it, which VegSpeciesCatalog ignores until then.
	if _species == "shrub" and VegetationCardFactory.shrub_builder_on(_values) \
			and float(_values.get("shrub_bulk_scale", 1.0)) != 1.0:
		if float(_values.get("shrub_vertical_offset_m", 0.0)) == float(_baseline.get("shrub_vertical_offset_m", 0.0)):
			_values["shrub_vertical_offset_m"] = 0.0
		_values["shrub_bulk_scale"] = 1.0
	# Subspecies edits land as per-species overrides FIRST, so the loader's
	# post-apply side-channel refresh (apply_vegetation_look re-reads the store)
	# picks them up in the same rebuild.
	for sid in _species_edits:
		var edits: Dictionary = _species_edits[sid]
		if not edits.is_empty():
			VegetationStyleConfig.save_species_default(str(sid), edits)
	# Named-subspecies bark picks are species overrides too (unprefixed key).
	for sid in _bark_tints:
		if str(sid) != VegSpeciesCatalog.mesh_family(str(sid)):
			VegetationStyleConfig.save_species_default(str(sid),
				{"bark_tint": _bark_tints[sid]})
	var shape := _shape_dict()
	var style := _style_dict()
	# Persist this look as the GLOBAL default so future maps inherit it (per-map
	# saves still override) — BEFORE the loader apply, whose side-channel
	# refresh re-reads the stores. The store prunes values equal to defaults()
	# so untouched sliders never become "user edits" that shadow SPECS variants.
	var global_look := shape.duplicate(true)
	global_look.merge(style, true)
	VegetationStyleConfig.save_global(global_look)
	# One coalesced apply (shape + style together, single rebuild) avoids the old
	# set_vegetation_settings + set_vegetation_style double-cascade of rebuilds.
	if _loader.has_method("apply_vegetation_look"):
		_loader.call("apply_vegetation_look", shape, style)
	else:
		if _loader.has_method("set_vegetation_settings"):
			_loader.call("set_vegetation_settings", shape, true, true)
		if _loader.has_method("set_vegetation_style"):
			_loader.call("set_vegetation_style", style, true, true)
	if _species == "mix" and _loader.has_method("set_paint_mix"):
		_loader.call("set_paint_mix", _mix, true)
	_push_brush(true)
	if _dock != null and _dock.has_method("set_paint_density"):
		_dock.call("set_paint_density", _density)
	if _dock != null and _dock.has_method("set_size_var"):
		_dock.call("set_size_var", _size_var)
	if _dock != null and _dock.has_method("set_paint_species") and _species != "mix":
		_dock.call("set_paint_species", _species)
	# Apply to map = one authoritative global look. Clear the brush override so
	# future painting matches the map; the loader also strips per-instance
	# card_settings from already-placed trees (apply_vegetation_look) so EVERY tree
	# of each type adopts this look, not just newly painted ones.
	if _dock != null and _dock.has_method("set_brush_style"):
		_dock.call("set_brush_style", {})
	applied.emit()
	# Phase 8: the editor STAYS OPEN. Closing on apply made tuning a look a
	# guess-and-reopen loop — you could never see your change on the real map
	# next to the sliders that made it. The baseline moves to what the map now
	# has, so the per-slider revert buttons mean "undo this since the last
	# apply" rather than "since the modal opened".
	_baseline = _values.duplicate(true)
	for species in SPECIES_IDS:
		_baseline["%s_albedo_tint" % species] = _tints[species]
	_baseline["osm_species_map"] = _osm_species_map.duplicate(true)
	_baseline["local_mix"] = _local_mix.duplicate(true)
	# Session subspecies edits are persisted now — fold them into the stored
	# overrides so the preview keeps resolving them, and re-baseline so the
	# per-slider diffs read "since the last apply".
	_store_species_overrides = _overrides_with_edits()
	_species_edits = {}
	_species_baselines = {}
	_applied_once = true
	_refresh_all_slider_diffs()
	_refresh_apply_state("Applied to the map — keep tuning, or Close when it looks right")


## Push the current look to the paint brush only — future painted trees carry it
## as a per-instance override; the map's existing trees are untouched.
func _apply_to_brush() -> void:
	_push_brush()
	if _dock != null and _dock.has_method("set_brush_style"):
		_dock.call("set_brush_style", _brush_card())
	if _dock != null and _dock.has_method("set_paint_density"):
		_dock.call("set_paint_density", _density)
	if _dock != null and _dock.has_method("set_size_var"):
		_dock.call("set_size_var", _size_var)
	if _dock != null and _dock.has_method("set_paint_species") and _species != "mix":
		_dock.call("set_paint_species", _species)
	close()


## Hand density / size variation / plant scale (and, on the mix page, the
## mix) to the V toolbar's brush — the brush paints what was previewed.
## `mix_saved`: the map's mix was just saved (Apply to map), so the brush
## switches to it. Otherwise the brush keeps the mix it already had — sending
## "map" there threw a chosen preset away for the map's OLD mix.
func _push_brush(mix_saved: bool = false) -> void:
	if _loader == null or not _loader.has_method("set_veg_brush"):
		return
	var b := {"density": _density, "size_var": _size_var, "scale": _plant_scale}
	if _species == "mix":
		var cur := "map"
		if not mix_saved and _loader.has_method("get_veg_brush"):
			cur = str((_loader.call("get_veg_brush") as Dictionary).get("mix_id", "map"))
		b["mix_id"] = cur
	elif VegSpeciesCatalog.is_paintable(_species):
		b["species"] = _species
	_loader.call("set_veg_brush", b)


## Footer line + Apply emphasis. With no pending edits the Apply button is a
## normal button; with edits it says how many sliders are waiting.
func _refresh_apply_state(message: String = "") -> void:
	var pending := pending_change_count()
	if _apply_btn != null:
		_apply_btn.text = I18n.f("Apply to map ({pending})", {"pending": "%d" % pending}) if pending > 0 else "Apply to map"
	if _apply_status == null:
		return
	if not message.is_empty():
		_apply_status.text = message
		_apply_status.add_theme_color_override("font_color", UITheme.C_OK)
		return
	_apply_status.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	if pending > 0:
		_apply_status.text = I18n.f("{pending} slider{pending_2} changed since the last apply", {
			"pending": "%d" % pending,
			"pending_2": "" if pending == 1 else "s",
		})
	elif _applied_once:
		_apply_status.text = "Map matches this preview"
	else:
		_apply_status.text = "Preview only — nothing on the map has changed yet"


func _reset_values() -> void:
	_values = _baseline.duplicate(true)
	_species_edits = {}
	_hi_tints = {}
	_bark_tints = {}
	for species in SPECIES_IDS:
		var tk := "%s_albedo_tint" % species
		if _baseline.has(tk):
			_tints[species] = _baseline[tk]
	_osm_species_map = (_baseline.get("osm_species_map", {}) as Dictionary).duplicate(true)
	_local_mix = (_baseline.get("local_mix", {}) as Dictionary).duplicate(true)
	_rebuild_species_section()
	_sync_tint_picker()
	_sync_top_sliders()
	_sync_osm_opts()
	_sync_forest_age_opt()
	_refresh_all_slider_diffs()
	_refresh_apply_state()
	_queue_rebuild(true)


func _on_species_selected(idx: int) -> void:
	var fam: String = SPECIES_IDS[idx]
	if fam == "mix":
		_species = "mix"
		_last_species = "mix"
		_refresh_subspecies_dropdown()
		_sync_tint_picker()
		_rebuild_species_section()
		_refresh_preset_dropdown()
		_queue_rebuild(true)
		return
	# Keep subspecies when still in the same family; otherwise pick family default.
	if VegSpeciesCatalog.mesh_family(_species) != fam:
		_species = fam
	_last_species = _species
	_refresh_subspecies_dropdown()
	_sync_tint_picker()
	_rebuild_species_section()
	_refresh_preset_dropdown()
	if _preset_name_edit != null:
		_preset_name_edit.text = ""
	_queue_rebuild(true)


func _refresh_subspecies_dropdown() -> void:
	if _subspecies_opt == null:
		return
	_subspecies_opt.clear()
	if _species == "mix":
		_subspecies_opt.add_item("—")
		_subspecies_opt.disabled = true
		return
	_subspecies_opt.disabled = false
	var fam := _shape_family() if _species != "mix" else "pine"
	# Type dropdown may have just switched family while _species still old — use Type.
	if _species_opt != null and _species_opt.selected >= 0:
		var type_fam := SPECIES_IDS[_species_opt.selected]
		if type_fam != "mix":
			fam = type_fam
	var ids := VegSpeciesCatalog.subspecies_for_family(fam)
	var select_idx := 0
	for i in ids.size():
		var sid: String = ids[i]
		_subspecies_opt.add_item(VegSpeciesCatalog.label_for(sid))
		_subspecies_opt.set_item_metadata(i, sid)
		if sid == _species:
			select_idx = i
	_subspecies_opt.select(select_idx)
	_species = str(_subspecies_opt.get_item_metadata(select_idx))
	_last_species = _species


func _on_subspecies_selected(idx: int) -> void:
	if _subspecies_opt == null or _subspecies_opt.disabled:
		return
	var sid := str(_subspecies_opt.get_item_metadata(idx))
	if sid.is_empty() or sid == _species:
		return
	_species = sid
	_last_species = sid
	# No _maybe_apply_species_default here: saved per-species overrides now
	# arrive through the store side channel and resolve in _merged_settings —
	# copying them into the FAMILY _values was exactly how one subspecies'
	# saved look leaked onto every tree of the family.
	_sync_tint_picker()
	_rebuild_species_section()
	_refresh_preset_dropdown()
	if _preset_name_edit != null:
		_preset_name_edit.text = ""
	_queue_rebuild(true)


func _on_tint_changed(c: Color) -> void:
	if not _instance.is_empty():
		_inst_colors["albedo_tint"] = c
	_tints[_species] = c
	var fam := _shape_family()
	if fam != _species and fam != "mix":
		_tints[fam] = c
	_queue_rebuild()


func _sync_species_dropdown() -> void:
	if _species_opt == null:
		return
	var fam := "mix" if _species == "mix" else VegSpeciesCatalog.mesh_family(_species)
	var idx := SPECIES_IDS.find(fam)
	if idx >= 0:
		_species_opt.select(idx)


func _sync_tint_picker() -> void:
	if _tint_picker != null:
		_tint_picker.color = _tints.get(_species, _tints.get(_shape_family(), Color.WHITE))
	# Highlight + bark display the RESOLVED colour for the active species
	# (species override > user family edit > SPECS variant), so picking Birch
	# shows its white bark rather than the family brown.
	var fam := _shape_family()
	var is_tree := fam in ["pine", "deciduous", "palm"]
	if _bark_picker != null:
		_bark_picker.visible = is_tree
		if _bark_lbl != null:
			_bark_lbl.visible = is_tree
	if _species == "mix":
		return
	var resolved := _resolved_active()
	if _hi_picker != null:
		var hi: Variant = resolved.get("%s_highlight_tint" % fam)
		_hi_picker.color = hi if hi is Color else Color(0.42, 0.52, 0.16)
	if _bark_picker != null and is_tree:
		var bark: Variant = resolved.get("%s_bark_tint" % fam,
			resolved.get("bark_albedo_tint"))
		if not (bark is Color):
			var spec: Dictionary = VegetationCardFactory.SPECS.get(_species,
				VegetationCardFactory.SPECS.get(fam, {}))
			bark = spec.get("bark", Color(0.18, 0.12, 0.07))
		_bark_picker.color = bark


func _set_species_from_preset(preset: int) -> void:
	match preset:
		VegetationPaint.Preset.PINE:
			_species = "pine"
		VegetationPaint.Preset.DECIDUOUS:
			_species = "deciduous"
		VegetationPaint.Preset.GRASS_LAWN:
			_species = "grass_lawn"
		VegetationPaint.Preset.GRASS_FIELD:
			_species = "grass_field"
		VegetationPaint.Preset.MIX:
			_species = "mix"
		_:
			_species = "shrub"


# --- One-tree mode (V toolbar Select → click a tree) -------------------------

## Tune ONE plant: `desc` is a TerrainLoader pick descriptor (veg_pick_at_screen
## / veg_pick_near). The preview shows that species with this tree's own look;
## the footer applies the edits to this tree, to every one of its species in
## this world, or to every world.
func open_for_instance(desc: Dictionary) -> void:
	if desc.is_empty() or str(desc.get("kind", "")) == "hero":
		return
	var species := str(desc.get("species", ""))
	if not VegSpeciesCatalog.is_paintable(species):
		return
	if _active:
		close()
	_instance = desc.duplicate(true)
	_instance_base = {}
	if _loader != null and _loader.has_method("veg_instance_look"):
		_instance_base = _loader.call("veg_instance_look", desc)
	_inst_colors = {}
	open(-1, species)
	if not _active:
		_instance = {}
		return
	# One tree at the size it stands, with room round it.
	_patch_diameter = clampf(float(desc.get("crown_m", 6.0)) * 1.8, 6.0, 40.0)
	_density = 0.25
	_size_var = 0.0
	_plant_scale = float(desc.get("scale", 1.0))
	_species_edits.erase(_species)
	_species_baselines.erase(_species)
	_set_instance_ui(true)
	_rebuild_species_section()
	_sync_tint_picker()
	_sync_instance_pickers()
	_sync_top_sliders()
	_update_ground_and_camera()
	_queue_rebuild(true)


## Size keys a plant's record scale multiplies (the mesh is built to them,
## then scaled per tree): in one-tree mode their rows show the tree's real
## size, and edits are stored divided by that scale.
const INST_LINEAR_DIMS := ["height_m", "crown_width_m", "trunk_diameter_cm", "card_w", "card_h"]


func _inst_dim_scale(key: String) -> float:
	if _instance.is_empty():
		return 1.0
	var fam := _shape_family()
	if not key.begins_with(fam + "_") or key.substr(fam.length() + 1) not in INST_LINEAR_DIMS:
		return 1.0
	return maxf(float(_instance.get("scale", 1.0)), 0.05)


## True while the modal is tuning one tree.
func is_instance_mode() -> bool:
	return not _instance.is_empty()


## This tree's look as edited now: what it had + this session's shape edits
## (unprefixed, the species-override form) + colour picks.
func _instance_look_now() -> Dictionary:
	var look := _instance_base.duplicate(true)
	var fam := _shape_family()
	var edits: Dictionary = _species_edits.get(_species, {})
	for k in edits:
		var key := str(k)
		var unpref := key.substr(fam.length() + 1) if key.begins_with(fam + "_") else key
		look[unpref] = edits[k]
	for k in _inst_colors:
		look[k] = _inst_colors[k]
	return look


func _build_instance_bar(sidebar: VBoxContainer) -> void:
	_inst_bar = VBoxContainer.new()
	_inst_bar.add_theme_constant_override("separation", UITheme.SPACE_XS)
	_inst_bar.visible = false
	sidebar.add_child(_inst_bar)
	_inst_bar.add_child(SectionHeader.make("Apply to", "", "where this tree's edits land"))
	_inst_this_btn = Button.new()
	_inst_this_btn.text = "This tree only"
	_inst_this_btn.tooltip_text = "Give just this tree its own look. Others of its species are unchanged."
	UITheme.style_button(_inst_this_btn)
	_inst_this_btn.pressed.connect(_apply_instance_scope.bind("tree"))
	_inst_bar.add_child(_inst_this_btn)
	_inst_world_btn = Button.new()
	_inst_world_btn.tooltip_text = "Every tree of this species in this world, painted and OSM forest alike. Other worlds are unchanged."
	UITheme.style_button(_inst_world_btn)
	_inst_world_btn.pressed.connect(_apply_instance_scope.bind("world"))
	_inst_bar.add_child(_inst_world_btn)
	_inst_all_btn = Button.new()
	_inst_all_btn.tooltip_text = "Save as this species' default: every world that has not tuned it itself."
	UITheme.style_button(_inst_all_btn)
	_inst_all_btn.pressed.connect(_apply_instance_scope.bind("all"))
	_inst_bar.add_child(_inst_all_btn)
	_inst_reset_btn = Button.new()
	_inst_reset_btn.text = "Give back to species"
	_inst_reset_btn.tooltip_text = "Remove this tree's own look so it follows its species again"
	UITheme.style_button(_inst_reset_btn)
	_inst_reset_btn.pressed.connect(_apply_instance_scope.bind("reset"))
	_inst_bar.add_child(_inst_reset_btn)


func _set_instance_ui(on: bool) -> void:
	for n in _general_nodes + _top_rows + _type_rows:
		if n is Control and is_instance_valid(n):
			(n as Control).visible = not on
	for b in _footer_btns:
		if b is Control and is_instance_valid(b):
			(b as Control).visible = not on
	if _inst_bar != null:
		_inst_bar.visible = on
	if _inst_header == null and _species_section != null:
		_inst_header = Label.new()
		_inst_header.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_inst_header.add_theme_font_size_override("font_size", UITheme.FONT_SM)
		_inst_header.add_theme_color_override("font_color", UITheme.C_AMBER)
		var parent := _species_section.get_parent()
		parent.add_child(_inst_header)
		parent.move_child(_inst_header, 0)
	if _inst_header != null:
		_inst_header.visible = on
	if _shell != null:
		_shell.set_mode("One tree · edits preview here · pick where they apply under \"Apply to\"" if on else "")
	if on:
		_refresh_instance_labels()


func _refresh_instance_labels() -> void:
	if _instance.is_empty():
		return
	var label := VegSpeciesCatalog.label_for(_species)
	var n := 0
	if _loader != null and _loader.has_method("veg_species_count"):
		n = int(_loader.call("veg_species_count", _species))
	var src := str(_instance.get("source_label", ""))
	if _inst_header != null:
		_inst_header.text = I18n.f("One {label} · {src} · {height_m} m tall{is_empty}", {
			"label": label,
			"src": src,
			"height_m": "%.0f" % (float(_instance.get("height_m", 0.0))),
			"is_empty": " · has its own look" if not _instance_base.is_empty() else "",
		})
	if _inst_world_btn != null:
		_inst_world_btn.text = I18n.f("All {label} in this world ({thousands})", {
			"label": UiText.plural_of(label.to_lower()) if n != 1 else label.to_lower(),
			"thousands": UiText.thousands(n),
		})
	if _inst_all_btn != null:
		_inst_all_btn.text = I18n.f("All {label} in every world (species default)", {"label": UiText.plural_of(label.to_lower())})
	if _inst_reset_btn != null:
		_inst_reset_btn.visible = not _instance_base.is_empty()


## The tree's own colours win over the species palette in the pickers too.
func _sync_instance_pickers() -> void:
	if _instance.is_empty():
		return
	if _instance_base.get("albedo_tint") is Color and _tint_picker != null:
		_tint_picker.color = _instance_base["albedo_tint"]
	if _instance_base.get("highlight_tint") is Color and _hi_picker != null:
		_hi_picker.color = _instance_base["highlight_tint"]
	if _instance_base.get("bark_tint") is Color and _bark_picker != null:
		_bark_picker.color = _instance_base["bark_tint"]


func _apply_instance_scope(scope: String) -> void:
	if _instance.is_empty() or _loader == null:
		return
	var look := _instance_look_now()
	var label := VegSpeciesCatalog.label_for(_species)
	var msg := ""
	match scope:
		"tree":
			if look.is_empty():
				_refresh_apply_state("Nothing changed yet — move a slider or pick a colour")
				return
			_loader.call("apply_veg_instance_look", _instance, look)
			_instance_base = look
			msg = I18n.f("This {label} now has its own look", {"label": label.to_lower()})
		"reset":
			_loader.call("apply_veg_instance_look", _instance, {})
			_instance_base = {}
			msg = I18n.f("This {label} follows its species again", {"label": label.to_lower()})
		"world", "all":
			if look.is_empty():
				_refresh_apply_state("Nothing changed yet — move a slider or pick a colour")
				return
			_loader.call("apply_veg_species_look", _species, look, scope)
			# The store now carries the look; this tree's own copy was dropped.
			var cur: Dictionary = _store_species_overrides.get(_species, {}) \
				if _store_species_overrides.get(_species) is Dictionary else {}
			cur = cur.duplicate()
			cur.merge(look, true)
			_store_species_overrides[_species] = cur
			if scope == "world" and _species not in _store_map_species:
				_store_map_species.append(_species)
			_instance_base = {}
			msg = ("Every %s in this world now looks like this" if scope == "world"
				else "Saved as the %s default for every world") % label.to_lower()
	_species_edits.erase(_species)
	_species_baselines.erase(_species)
	_inst_colors = {}
	_rebuild_species_section()
	_refresh_all_slider_diffs()
	_refresh_instance_labels()
	_queue_rebuild(true)
	_refresh_apply_state(msg)
