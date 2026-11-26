extends SceneTree

## UISP shape probe (Network Designer Phase 5). RUN BY THE USER against
## their own UISP, never by the harness:
##   godot --headless --path . --script tools/diag/uisp_shape_probe.gd
##
## It reads the active profile from user://uisp_settings.cfg (saved by
## Settings → Network monitoring), asks UISP for /sites, /devices,
## /data-links, /nms/version and one device's /statistics, and writes only
## the KEY TREE and value TYPES of each reply to user://uisp_shape.json:
## no ids, names, MACs, IPs, coordinates or values (UispParse.shape). That
## file is what tells UispParse's candidate field paths whether they match
## this UISP version. Nothing is printed but counts and the file's path.

var _http: HTTPRequest
var _out := {}
var _base := ""
var _token := ""
var _first_dev := ""


func _init() -> void:
	_run()


func _run() -> void:
	await process_frame
	var p := UispProfiles.active()
	_base = UispProfiles.api_base(str(p.get("url", "")))
	_token = str(p.get("token", ""))
	if _base == "" or _token == "":
		print("uisp_shape_probe: no saved UISP (Settings → Network monitoring)")
		quit(1)
		return
	_http = HTTPRequest.new()
	_http.timeout = 30.0
	root.add_child(_http)
	if bool(p.get("allow_self_signed", false)):
		_http.set_tls_options(TLSOptions.client_unsafe())
	for path in ["/nms/version", "/sites", "/devices", "/data-links"]:
		await _fetch(path)
	if _first_dev != "":
		await _fetch("/devices/%s/statistics?interval=hour" % _first_dev.uri_encode(), "/devices/{id}/statistics")
	var f := FileAccess.open("user://uisp_shape.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(_out, "  ", true))
	f.close()
	print("uisp_shape_probe: wrote %s" % ProjectSettings.globalize_path("user://uisp_shape.json"))
	quit(0)


func _fetch(path: String, label: String = "") -> void:
	var err := _http.request(_base + path, PackedStringArray(["x-auth-token: " + _token, "Accept: application/json"]))
	if err != OK:
		_out[label if label != "" else path] = {"_error": "request not sent"}
		return
	var res: Array = await _http.request_completed
	var text := (res[3] as PackedByteArray).get_string_from_utf8()
	var reason := UispFailure.classify(int(res[0]), int(res[1]), text)
	var key := label if label != "" else path
	if reason != "":
		_out[key] = {"_error": UispFailure.describe(reason), "_http": int(res[1])}
		print("uisp_shape_probe: %s → %s" % [key, UispFailure.describe(reason)])
		return
	var j := JSON.new()
	if j.parse(text) != OK:
		_out[key] = {"_error": "not JSON"}
		return
	_out[key] = UispParse.shape(j.data)
	if path == "/devices" and j.data is Array and not (j.data as Array).is_empty():
		_first_dev = str(UispParse.first((j.data as Array)[0], UispParse.DEVICE_PATHS["id"]))
	print("uisp_shape_probe: %s ok" % key)
