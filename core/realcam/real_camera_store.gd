class_name RealCameraStore
extends RefCounted

## A world's real cameras on disk (F-052, plan §1.5). Pure; the file path goes
## through WorldPaths (kind "real_cameras"), so a dir world, a legacy world and
## no world at all all behave like every other per-site file, and no
## "user://maps/" literal lives here.
##
## The document is {version, active_id, cameras: [record, ...]}. A record is a
## RealCameraRecord dict. The MACHINE-LOCAL part (where a video / photo lives
## on this computer) is a separate pref, `user://realcam_sources.cfg`
## ([sources] <camera id> = <path>), never part of the world.

const KIND := "real_cameras"
const SOURCES_CFG := "user://realcam_sources.cfg"


static func path_for_site(lat: float, lon: float) -> String:
	return WorldPaths.site_file(KIND, lat, lon)


static func path_for_scene(scene_key: String) -> String:
	return WorldPaths.scene_file(KIND, scene_key)


static func empty_doc() -> Dictionary:
	return {"version": RealCameraRecord.VERSION, "active_id": "", "cameras": []}


## Load `path`. A missing, empty or damaged file gives an empty document; every
## camera is normalised (a v0 file migrates here).
static func load_from(path: String) -> Dictionary:
	var doc := empty_doc()
	if not FileAccess.file_exists(path):
		return doc
	var txt := FileAccess.get_file_as_string(path)
	if txt.is_empty():
		return doc
	var json := JSON.new()
	if json.parse(txt) != OK or not (json.data is Dictionary):
		return doc
	var parsed: Dictionary = json.data
	var cams = parsed.get("cameras", [])
	if cams is Array:
		for c in cams:
			if c is Dictionary:
				doc["cameras"].append(RealCameraRecord.from_dict(c))
	var act := str(parsed.get("active_id", ""))
	doc["active_id"] = act if not find(doc, act).is_empty() else ""
	return doc


## Write `doc` to `path` (the folder is made). false when the file cannot be written.
static func save_to(path: String, doc: Dictionary) -> bool:
	var cams: Array = []
	for c in doc.get("cameras", []):
		cams.append(RealCameraRecord.to_dict(c))
	var out := {
		"version": RealCameraRecord.VERSION,
		"active_id": str(doc.get("active_id", "")),
		"cameras": cams,
	}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var fa := FileAccess.open(path, FileAccess.WRITE)
	if fa == null:
		return false
	fa.store_string(JSON.stringify(out, "\t"))
	fa.close()
	return true


## The stored camera `id` ({} when absent). The live dict, not a copy.
static func find(doc: Dictionary, id: String) -> Dictionary:
	for c in doc.get("cameras", []):
		if str(c.get("id", "")) == id:
			return c
	return {}


## Add or replace a camera (matched by id). Returns the normalised record
## actually stored.
static func upsert(doc: Dictionary, rec: Dictionary) -> Dictionary:
	var norm := RealCameraRecord.from_dict(rec)
	var cams: Array = doc["cameras"]
	for i in cams.size():
		if str(cams[i].get("id", "")) == str(norm["id"]):
			cams[i] = norm
			return norm
	cams.append(norm)
	return norm


static func remove(doc: Dictionary, id: String) -> bool:
	var cams: Array = doc.get("cameras", [])
	for i in cams.size():
		if str(cams[i].get("id", "")) == id:
			cams.remove_at(i)
			if str(doc.get("active_id", "")) == id:
				doc["active_id"] = ""
			return true
	return false


## The camera last opened (the first one when none was).
static func active(doc: Dictionary) -> Dictionary:
	var a := find(doc, str(doc.get("active_id", "")))
	if not a.is_empty():
		return a
	var cams: Array = doc.get("cameras", [])
	return cams[0] if not cams.is_empty() else {}


static func set_active(doc: Dictionary, id: String) -> bool:
	if find(doc, id).is_empty():
		return false
	doc["active_id"] = id
	return true


# -- Per-machine source files ----------------------------------------------------------------

## Where camera `id`'s video / photo is on THIS computer ("" when unknown).
static func source_path(id: String, cfg_path: String = SOURCES_CFG) -> String:
	var cfg := ConfigFile.new()
	if cfg.load(cfg_path) != OK:
		return ""
	return str(cfg.get_value("sources", id, ""))


## Remember (or, with an empty `path`, forget) where camera `id`'s file is.
static func set_source_path(id: String, path: String, cfg_path: String = SOURCES_CFG) -> bool:
	if id.is_empty():
		return false
	var cfg := ConfigFile.new()
	cfg.load(cfg_path)
	if path.is_empty():
		if cfg.has_section_key("sources", id):
			cfg.erase_section_key("sources", id)
	else:
		cfg.set_value("sources", id, path)
	return cfg.save(cfg_path) == OK
