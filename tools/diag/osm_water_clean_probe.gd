extends SceneTree

## What OsmWaterClean makes of saved OSM caches (read only): per file, the
## water items as saved, after the copies are dropped, after the islands are
## dropped, and what the builder's draw list keeps. A file with no copies must
## come out with the same count.
## Run (point APPDATA at a scratch folder so the engine writes its logs there):
##   Godot --headless --path . --script tools/diag/osm_water_clean_probe.gd -- --dir=<osm_vectors folder> [--only=<substring>]

const BuildingServiceScript := preload("res://core/terrain/building_service.gd")


func _initialize() -> void:
	var dir_path := ""
	var only := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--dir="):
			dir_path = a.substr(6)
		elif a.begins_with("--only="):
			only = a.substr(7)
	var da := DirAccess.open(dir_path)
	if da == null:
		print("osm_water_clean_probe: cannot open '%s'" % dir_path)
		quit(1)
		return
	var names: Array = []
	for f in da.get_files():
		if f.begins_with("osm_v6_") and f.ends_with(".json") and (only.is_empty() or f.contains(only)):
			names.append(f)
	names.sort()
	print("file                                         raw  copies-gone  islands-gone  drawn(cap 200)  ms")
	for n in names:
		var text := FileAccess.get_file_as_string(dir_path.path_join(n))
		var parsed: Variant = JSON.parse_string(text)
		if not (parsed is Dictionary):
			continue
		var raw_water: Array = (parsed as Dictionary).get("water", [])
		if raw_water.is_empty():
			continue
		var t0 := Time.get_ticks_usec()
		var no_copies := OsmWaterClean.drop_copies_raw(raw_water)
		var pay := BuildingServiceScript.deserialize_payload(parsed as Dictionary)
		var water: Array = pay["water"]
		var t1 := Time.get_ticks_usec()
		var drawn := OsmWaterClean.draw_list(_without_lines(water), Vector2.ZERO, 200)
		var t2 := Time.get_ticks_usec()
		print("%-40s %6d  %8d  %10d  %10d   %d + %d" % [n, raw_water.size(), no_copies.size(),
			water.size(), drawn.size(), (t1 - t0) / 1000, (t2 - t1) / 1000])
	quit(0)


## What the loader hands the builder: no waterway lines.
func _without_lines(items: Array) -> Array:
	var out: Array = []
	for it in items:
		if it is Dictionary and not (it as Dictionary).has("centerline"):
			out.append(it)
	return out
