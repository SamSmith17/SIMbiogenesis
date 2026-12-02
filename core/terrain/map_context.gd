extends Node

## MapContext — a tiny transient hand-off for the location a generated map should
## build, set just before `change_scene_to_file()` (which cannot pass arguments).
## The map chooser / location picker writes here; the generated scene's
## TerrainLoader reads it on _ready and then clears it. Not persisted — saved
## games carry their own coordinates in the save payload.

var has_pending: bool = false
var latitude: float = 0.0
var longitude: float = 0.0
var label: String = ""
## Half-extent in metres (terrain is a square of side 2× this). 0 = use default.
var half_extent_m: float = 0.0
## Hi-res DEM patch half-extent (m). 0 = loader default.
var detail_half_extent_m: float = 0.0
## OSM / vegetation fetch half-extent (m). 0 = loader default.
var osm_half_extent_m: float = 0.0
## True when this hand-off is a save resume — the loader then leaves the player at
## the restored save position instead of re-seating at the terrain centre.
var from_resume: bool = false
## When true, Elevation/Imagery services bypass disk cache for this load.
var force_refetch: bool = false
## The world's imagery record ({"tier", "saved_tier", "mode"}, see
## TerrainImageryPlan / TerrainLoader "Per-world imagery"). {} = this computer's
## quality with no fallback. Set by WorldSession.launch after set_pending.
var terrain_imagery: Dictionary = {}
## "Start here (guided)" on the launch hub: once the map has loaded, seed the
## starter site (a habitat + tanks + the PBI nodes, PuzzleStarterGraphSeeder)
## and offer the first mission. Set by WorldSession.launch after set_pending.
var starter_kit: bool = false
## "Show me around": run the feature tour on this world once it has loaded.
var tour_on_load: bool = false
## "Start with the arrival" (F-041): once the map has loaded, run the first
## arrival (FirstArrival.begin) at `arrival_season`. Set by WorldSession.launch.
var arrival: bool = false
var arrival_season: String = "spring"
## True while GlobeLaunchTransition is covering the screen and driving its own
## descent/progress UI, so TerrainLoader skips its full-screen blocker card.
var from_globe_transition: bool = false


func set_pending(lat: float, lon: float, place_label: String,
		half_extent: float = 0.0, resume: bool = false,
		detail_half_extent: float = 0.0, osm_half_extent: float = 0.0,
		force_refetch_in: bool = false) -> void:
	latitude = lat
	longitude = lon
	label = place_label
	half_extent_m = half_extent
	detail_half_extent_m = detail_half_extent
	osm_half_extent_m = osm_half_extent
	from_resume = resume
	force_refetch = force_refetch_in
	terrain_imagery = {}
	starter_kit = false
	tour_on_load = false
	arrival = false
	from_globe_transition = false
	has_pending = true


func consume() -> Dictionary:
	var d := {
		"latitude": latitude,
		"longitude": longitude,
		"label": label,
		"half_extent_m": half_extent_m,
		"detail_half_extent_m": detail_half_extent_m,
		"osm_half_extent_m": osm_half_extent_m,
		"from_resume": from_resume,
		"force_refetch": force_refetch,
		"terrain_imagery": terrain_imagery.duplicate(),
		"starter_kit": starter_kit,
		"tour_on_load": tour_on_load,
		"arrival": arrival,
		"arrival_season": arrival_season,
		"from_globe_transition": from_globe_transition,
		"has_pending": has_pending,
	}
	has_pending = false
	from_resume = false
	starter_kit = false
	tour_on_load = false
	arrival = false
	from_globe_transition = false
	force_refetch = false
	terrain_imagery = {}
	return d
