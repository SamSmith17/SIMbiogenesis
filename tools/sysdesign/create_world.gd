extends SceneTree

## Make a NEW, empty world on the map of an existing world (headless):
##
##   Godot --headless --path . --script tools/sysdesign/create_world.gd -- \
##       --from=<world id> --name="<name>" [--copy=soi,water_features,channel_tiles]
##
## Or a world on a NEW map at a coordinate:
##
##   ... create_world.gd -- --lat=44.6254 --lon=-124.0449 --name="Newport Coast" ##       [--label="Newport, Oregon"] [--half=30000] [--detail=3000] [--osm=3000]
##
## Only adds a folder under user://worlds; no existing world is touched.
## Prints `sysdesign world: <id>`. A world of that name on that map is reused.


func _initialize() -> void:
	var from := ""
	var world_name := "New world"
	var copy := PackedStringArray(["soi.json", "water_features.json"])
	var lat := NAN
	var lon := NAN
	var label := ""
	var half := 30000.0
	var detail := 3000.0
	var osm := 3000.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--from="):
			from = a.trim_prefix("--from=")
		elif a.begins_with("--name="):
			world_name = a.trim_prefix("--name=")
		elif a.begins_with("--copy="):
			copy = a.trim_prefix("--copy=").split(",", false)
		elif a.begins_with("--lat="):
			lat = float(a.trim_prefix("--lat="))
		elif a.begins_with("--lon="):
			lon = float(a.trim_prefix("--lon="))
		elif a.begins_with("--label="):
			label = a.trim_prefix("--label=")
		elif a.begins_with("--half="):
			half = float(a.trim_prefix("--half="))
		elif a.begins_with("--detail="):
			detail = float(a.trim_prefix("--detail="))
		elif a.begins_with("--osm="):
			osm = float(a.trim_prefix("--osm="))
	if not is_nan(lat) and not is_nan(lon):
		for w: Dictionary in WorldStore.list():
			if str(w.get("name", "")) == world_name:
				print("sysdesign world: %s (already there)" % str(w.get("id", "")))
				quit(0)
				return
		var map := MapRegistry.ensure_generated({
			"lat": lat, "lon": lon,
			"label": label if not label.is_empty() else world_name,
			"half_extent_m": half, "detail_half_extent_m": detail,
			"osm_half_extent_m": osm,
		}, true)
		var nrec := WorldStore.create(map, world_name)
		print("sysdesign world: %s" % str(nrec["id"]))
		quit(0)
		return
	var src := WorldStore.get_world(from)
	if src.is_empty():
		print("sysdesign world: no source world '%s'" % from)
		quit(1)
		return
	for w: Dictionary in WorldStore.list():
		if str(w.get("name", "")) == world_name:
			print("sysdesign world: %s (already there)" % str(w.get("id", "")))
			quit(0)
			return
	var rec := WorldStore.create(src.get("map", {}) as Dictionary, world_name)
	var sd := WorldStore.world_dir(str(src["id"]))
	var dd := WorldStore.world_dir(str(rec["id"]))
	for f in copy:
		if FileAccess.file_exists(sd.path_join(f)):
			DirAccess.copy_absolute(sd.path_join(f), dd.path_join(f))
			print("  copied ", f)
	print("sysdesign world: %s" % str(rec["id"]))
	quit(0)
