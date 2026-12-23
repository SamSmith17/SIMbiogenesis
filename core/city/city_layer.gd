class_name CityLayer
extends RefCounted

## What a world has chosen about its city (F-058): one JSON file, WorldPaths kind
## "city". Only choices the player made are written; no geometry and no latitude
## or longitude. A world made since F-058 starts with everything on (its record's
## `city_default`); any other world starts with everything off.

const VERSION := 1
const STREETS := "streets"
## Power poles and wires, and street lights, guessed where none are mapped (slice 4a).
const POLES := "derived_poles"
const LIGHTS := "derived_lights"
const SWITCHES := [STREETS, POLES, LIGHTS]

var path := ""
var defaults_on := false
var _chosen := {}   # {switch: bool}, chosen ones only
var _extra := {}    # keys this build does not know, kept


static func path_for(lat: float, lon: float) -> String:
	return WorldPaths.site_file("city", lat, lon)


func load_from(p: String) -> void:
	path = p
	_chosen = {}
	_extra = {}
	if p.is_empty() or not FileAccess.file_exists(p):
		return
	var j := JSON.new()
	if j.parse(FileAccess.get_file_as_string(p)) != OK or not (j.data is Dictionary):
		push_warning("CityLayer: %s cannot be read; using the defaults" % p.get_file())
		return
	for k: String in j.data:
		if SWITCHES.has(k) and j.data[k] is bool:
			_chosen[k] = j.data[k]
		elif k != "v":
			_extra[k] = j.data[k]


func is_on(name: String) -> bool:
	return bool(_chosen.get(name, defaults_on))


func set_on(name: String, on: bool) -> void:
	if not SWITCHES.has(name) or (_chosen.has(name) and bool(_chosen[name]) == on):
		return
	_chosen[name] = on
	save()


## A value this build keeps beside the switches (CityStreets: the last tiles' hash).
func get_extra(key: String, fallback: Variant = null) -> Variant:
	return _extra.get(key, fallback)


func set_extra(key: String, value: Variant) -> void:
	if _extra.get(key) == value:
		return
	_extra[key] = value
	save()


func serialize() -> Dictionary:
	var d := _extra.duplicate(true)
	d.merge(_chosen, true)
	d["v"] = VERSION
	return d


func save() -> void:
	if path.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("CityLayer: cannot write %s" % path.get_file())
		return
	f.store_string(JSON.stringify(serialize(), "\t"))
