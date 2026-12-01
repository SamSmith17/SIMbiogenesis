class_name UispProfiles
extends RefCounted

## Saved UISP instances (Network Designer Phase 5). Pure file I/O: every
## function takes its path, so the selftest runs on a TEMP file.
##
## user://uisp_settings.cfg is SECRET (AssetPackFormat.SECRET_FILES): it holds
## API tokens. It is never written into a world, a pack or a share code, and
## nothing here logs a token.
##
## Format: [profile_<id>] name, url, token, allow_self_signed, site_id, poll_s,
## last_ok_unix, version; [active] id. The parked client's [uisp] url / token
## keys become one profile, once.

const PATH := "user://uisp_settings.cfg"
const POLL_DEFAULT := 30.0
const POLL_MIN := 15.0
const POLL_MAX := 300.0
const KEYS := ["name", "url", "token", "allow_self_signed", "site_id", "poll_s", "last_ok_unix", "version"]


static func blank(id: String = "") -> Dictionary:
	return {"id": id, "name": "UISP", "url": "", "token": "", "allow_self_signed": false,
		"site_id": "", "poll_s": POLL_DEFAULT, "last_ok_unix": 0, "version": ""}


static func clean(p: Dictionary) -> Dictionary:
	var out := blank(str(p.get("id", "")))
	for k in KEYS:
		if p.has(k):
			out[k] = p[k]
	out["name"] = str(out["name"]).strip_edges() if str(out["name"]).strip_edges() != "" else "UISP"
	out["url"] = str(out["url"]).strip_edges()
	out["token"] = str(out["token"]).strip_edges()
	out["allow_self_signed"] = bool(out["allow_self_signed"])
	out["site_id"] = str(out["site_id"])
	out["poll_s"] = clampf(float(out["poll_s"]), POLL_MIN, POLL_MAX)
	out["last_ok_unix"] = int(out["last_ok_unix"])
	out["version"] = str(out["version"])
	return out


static func _load_cfg(path: String) -> ConfigFile:
	var cfg := ConfigFile.new()
	cfg.load(path)
	# The parked client's single address + token, once.
	if cfg.has_section("uisp"):
		var url := str(cfg.get_value("uisp", "url", "")).strip_edges()
		var tok := str(cfg.get_value("uisp", "token", "")).strip_edges()
		if url != "" or tok != "":
			var p := blank("p1")
			p["url"] = url
			p["token"] = tok
			_write_profile(cfg, p)
			if not cfg.has_section_key("active", "id"):
				cfg.set_value("active", "id", "p1")
		cfg.erase_section("uisp")
		cfg.save(path)
	return cfg


static func _write_profile(cfg: ConfigFile, p: Dictionary) -> void:
	var c := clean(p)
	var sec := "profile_" + str(c["id"])
	for k in KEYS:
		cfg.set_value(sec, k, c[k])


static func list(path: String = PATH) -> Array:
	var cfg := _load_cfg(path)
	var out: Array = []
	for sec in cfg.get_sections():
		if not sec.begins_with("profile_"):
			continue
		var p := {"id": sec.trim_prefix("profile_")}
		for k in KEYS:
			if cfg.has_section_key(sec, k):
				p[k] = cfg.get_value(sec, k)
		out.append(clean(p))
	out.sort_custom(func(a, b): return str(a["id"]) < str(b["id"]))
	return out


static func get_profile(id: String, path: String = PATH) -> Dictionary:
	for p in list(path):
		if str(p["id"]) == id:
			return p
	return {}


static func active_id(path: String = PATH) -> String:
	var cfg := _load_cfg(path)
	var id := str(cfg.get_value("active", "id", ""))
	if id != "" and cfg.has_section("profile_" + id):
		return id
	var all := list(path)
	return str(all[0]["id"]) if not all.is_empty() else ""


static func active(path: String = PATH) -> Dictionary:
	var id := active_id(path)
	return get_profile(id, path) if id != "" else {}


## Save a profile (a new one gets the next id). Returns the id.
static func save(p: Dictionary, path: String = PATH, make_active: bool = true) -> String:
	var cfg := _load_cfg(path)
	var id := str(p.get("id", ""))
	if id == "":
		var n := 1
		while cfg.has_section("profile_p%d" % n):
			n += 1
		id = "p%d" % n
	var c := p.duplicate()
	c["id"] = id
	_write_profile(cfg, c)
	if make_active:
		cfg.set_value("active", "id", id)
	cfg.save(path)
	return id


static func remove(id: String, path: String = PATH) -> void:
	var cfg := _load_cfg(path)
	if cfg.has_section("profile_" + id):
		cfg.erase_section("profile_" + id)
	if str(cfg.get_value("active", "id", "")) == id:
		cfg.erase_section("active")
	cfg.save(path)


## Mark a profile as having worked (auto-connect only reconnects these).
static func mark_ok(id: String, version: String, path: String = PATH) -> void:
	var p := get_profile(id, path)
	if p.is_empty():
		return
	p["last_ok_unix"] = int(Time.get_unix_time_from_system())
	if version != "":
		p["version"] = version
	save(p, path, false)


# ------------------------------------------------------------- addresses

## A lenient address → the base URL ("https://host[:port]", no trailing
## slash, no /nms path); "" when it cannot be read. A bare host gets https.
static func normalize_url(raw: String) -> String:
	var s := raw.strip_edges()
	if s == "":
		return ""
	if not s.contains("://"):
		s = "https://" + s
	var scheme := s.get_slice("://", 0).to_lower()
	if scheme != "http" and scheme != "https":
		return ""
	var rest := s.get_slice("://", 1)
	var host := rest.get_slice("/", 0)
	if host == "" or host.contains(" "):
		return ""
	return "%s://%s" % [scheme, host]


## The API's base: <url>/nms/api/v2.1.
static func api_base(url: String) -> String:
	var u := normalize_url(url)
	return "" if u == "" else u + "/nms/api/v2.1"


## A token's shape in words ("" = looks fine). UISP API tokens are long
## opaque strings (a UUID-like value); the check only catches the obvious.
static func token_problem(tok: String) -> String:
	var t := tok.strip_edges()
	if t == "":
		return "Paste the API token from UISP"
	if t.contains(" "):
		return "The token has a space in it: copy it again"
	if t.length() < 16:
		return "That looks too short for a UISP API token"
	return ""
