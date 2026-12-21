class_name TerrainCacheSettings
extends RefCounted

## Reads/writes terrain cache on/off from user://terrain_config.cfg
## ([terrain] cache_enabled). Helpers delete cached files for a site so the
## next fetch bypasses disk.

const CONFIG_PATH := "user://terrain_config.cfg"

const DEM_DIR := "user://terrain_cache/dem"
const IMG_DIR := "user://terrain_cache/imagery"
const OSM_DIR := "user://terrain_cache/osm_vectors"
const OSM_VEG_DIR := "user://terrain_cache/osm_vegetation"
const CITY_DIR := "user://terrain_cache/city"
## The snow hold maps (made from the DEM, so they go with it).
const SNOW_DIR := "user://terrain_cache/snow"


static func cache_enabled() -> bool:
	if not FileAccess.file_exists(CONFIG_PATH):
		return true
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		return true
	return bool(cfg.get_value("terrain", "cache_enabled", true))


static func set_cache_enabled(on: bool) -> void:
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(CONFIG_PATH):
		cfg.load(CONFIG_PATH)
	cfg.set_value("terrain", "cache_enabled", on)
	cfg.save(CONFIG_PATH)


## Stable substring shared by all cache keys for one map centre.
static func coord_token(lat: float, lon: float) -> String:
	return "%.4f_%.4f" % [lat, lon]


static func invalidate_dem(lat: float, lon: float) -> int:
	var tok := coord_token(lat, lon)
	TerrainFastCache.invalidate_token(tok, "dem__")
	return _delete_matching(DEM_DIR, tok, "dem_") + _delete_matching(SNOW_DIR, tok, "hold_")


static func save_meta_extents(lat: float, lon: float, half_m: float, detail_m: float, osm_m: float,
		osm_offset_east_m: float = 0.0, osm_offset_north_m: float = 0.0) -> void:
	var path := "user://terrain_cache/extents_%s.json" % coord_token(lat, lon)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://terrain_cache"))
	var data := {}
	if FileAccess.file_exists(path):
		var txt := FileAccess.get_file_as_string(path)
		var p = JSON.parse_string(txt)
		if p is Dictionary:
			data = p
	data["half_extent_m"] = half_m
	data["detail_half_extent_m"] = detail_m
	data["osm_half_extent_m"] = osm_m
	data["osm_offset_east_m"] = osm_offset_east_m
	data["osm_offset_north_m"] = osm_offset_north_m
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data))


static func get_meta_extents(lat: float, lon: float) -> Dictionary:
	var path := "user://terrain_cache/extents_%s.json" % coord_token(lat, lon)
	if FileAccess.file_exists(path):
		var txt := FileAccess.get_file_as_string(path)
		var p = JSON.parse_string(txt)
		if p is Dictionary:
			return p
	return {}


static func invalidate_imagery(lat: float, lon: float) -> int:
	return _delete_matching(IMG_DIR, coord_token(lat, lon), "img_")


static func invalidate_osm_vectors(lat: float, lon: float) -> int:
	var tok := coord_token(lat, lon)
	TerrainFastCache.invalidate_token(tok, "osm_vectors__")
	return _delete_matching(OSM_DIR, tok, "osm_")


static func invalidate_osm_vegetation(lat: float, lon: float) -> int:
	var tok := coord_token(lat, lon)
	TerrainFastCache.invalidate_token(tok, "osm_vegetation__")
	return _delete_matching(OSM_VEG_DIR, tok, "osmveg_")


## The saved drainage analysis follows the DEM and everything else that fed it.
static func invalidate_drainage(lat: float, lon: float) -> int:
	return DrainageCache.invalidate_site(lat, lon)


static func invalidate_all(lat: float, lon: float) -> int:
	var n := 0
	n += invalidate_dem(lat, lon)
	n += invalidate_drainage(lat, lon)
	n += invalidate_imagery(lat, lon)
	n += invalidate_osm_vectors(lat, lon)
	n += invalidate_osm_vegetation(lat, lon)
	n += _delete_matching(CITY_DIR, coord_token(lat, lon), "city_")
	return n


## Delete user-painted vegetation + style sidecars for one map site.
##
## Filenames use CoordToken.token() PER COMPONENT ("48p4321"/"n122p1234") —
## this function used to build them from the combined "%.4f_%.4f" cache token,
## so it matched NOTHING and "Reset site" silently deleted zero veg files (the
## reason clearing/redrawing never fixed stale styles). It also now covers the
## v3 style store plus the retired v2/v1 style files.
static func invalidate_user_vegetation_edits(lat: float, lon: float) -> int:
	var removed := 0
	var paths: Array[String] = [
		WorldPaths.site_file("vegetation", lat, lon),
		WorldPaths.site_file("auto_veg_edits", lat, lon),
		VegStyleStore.map_v2_path(lat, lon),
	]
	paths.append_array(VegStyleStore.legacy_style_paths(lat, lon))
	for path in paths:
		if FileAccess.file_exists(path):
			if DirAccess.remove_absolute(ProjectSettings.globalize_path(path)) == OK:
				removed += 1
	return removed


## True when base DEM + base imagery cache files exist for this site (warm reload).
static func has_warm_cache(lat: float, lon: float) -> bool:
	if not cache_enabled():
		return false
	var token := coord_token(lat, lon)
	return _dir_has_token(DEM_DIR, token, "dem_") and _dir_has_token(IMG_DIR, token, "img_")


## True when `token` ("48.4321_-122.1234") appears in `fn` as a WHOLE field —
## bounded by "_" on the left and "_" or "." on the right. A bare substring test
## matched a different site: the token for latitude 8.4321 is a substring of
## 48.4321's, so refetching one site deleted the other's DEM and imagery.
static func filename_has_token(fn: String, token: String) -> bool:
	if token.is_empty():
		return false
	var from := 0
	while true:
		var i := fn.find(token, from)
		if i < 0:
			return false
		var left_ok := i == 0 or fn[i - 1] == "_"
		var j := i + token.length()
		var right_ok := j >= fn.length() or fn[j] == "_" or fn[j] == "."
		if left_ok and right_ok:
			return true
		from = i + 1
	return false


static func _dir_has_token(dir_path: String, token: String, prefix: String) -> bool:
	if token.is_empty():
		return false
	var da := DirAccess.open(dir_path)
	if da == null:
		return false
	da.list_dir_begin()
	var fn := da.get_next()
	while fn != "":
		if not da.current_is_dir() and filename_has_token(fn, token) and fn.begins_with(prefix):
			da.list_dir_end()
			return true
		fn = da.get_next()
	da.list_dir_end()
	return false


static func _delete_matching(dir_path: String, token: String, prefix: String = "") -> int:
	if token.is_empty():
		return 0
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir_path))
	var da := DirAccess.open(dir_path)
	if da == null:
		return 0
	var removed := 0
	da.list_dir_begin()
	var fn := da.get_next()
	while fn != "":
		if not da.current_is_dir() and filename_has_token(fn, token):
			if prefix.is_empty() or fn.begins_with(prefix):
				var path := "%s/%s" % [dir_path, fn]
				if DirAccess.remove_absolute(ProjectSettings.globalize_path(path)) == OK:
					removed += 1
		fn = da.get_next()
	da.list_dir_end()
	return removed
