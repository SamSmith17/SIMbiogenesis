class_name UispFakeServer
extends Node

## A stand-in UISP for tests (Network Designer Phase 5): plain HTTP on
## 127.0.0.1 through a TCPServer, polled in _process. It serves fixture JSON
## for /nms/api/v2.1/sites, /devices, /data-links, /devices/{id}/statistics
## and /nms/version. Nothing in a test ever reaches a real UISP.
##
## Modes: `token` (anything else → 401), `html_login` (a login page with 200),
## `delay_s` (answers late), `rate_limit_n` (the next n requests → 429).

const BASE := "/nms/api/v2.1"

var token := ""
var html_login := false
var delay_s := 0.0
var rate_limit_n := 0
var version := "2.4.0-fake"

var sites: Array = []
var devices: Array = []
var data_links: Array = []
var statistics: Dictionary = {}     # device id -> stats JSON

var port := 0
var requests: Array = []            # [{path, authed, t_ms}]

var _tcp: TCPServer = null
var _conns: Array = []              # [{peer, buf, due_ms, reply}]


func start(from_port: int = 39500) -> int:
	_tcp = TCPServer.new()
	for p in range(from_port, from_port + 40):
		if _tcp.listen(p, "127.0.0.1") == OK:
			port = p
			return p
	port = 0
	return 0


func stop() -> void:
	for c in _conns:
		(c["peer"] as StreamPeerTCP).disconnect_from_host()
	_conns.clear()
	if _tcp != null:
		_tcp.stop()
	_tcp = null


func url() -> String:
	return "http://127.0.0.1:%d" % port


func _exit_tree() -> void:
	stop()


func _process(_delta: float) -> void:
	if _tcp == null:
		return
	while _tcp.is_connection_available():
		var peer := _tcp.take_connection()
		_conns.append({"peer": peer, "buf": PackedByteArray(), "due_ms": -1, "reply": PackedByteArray()})
	var keep: Array = []
	for c in _conns:
		var peer := c["peer"] as StreamPeerTCP
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			continue
		if int(c["due_ms"]) < 0:
			var n := peer.get_available_bytes()
			if n > 0:
				var got: Array = peer.get_partial_data(n)
				if int(got[0]) == OK:
					var buf: PackedByteArray = c["buf"]
					buf.append_array(got[1])
					c["buf"] = buf
			var text := (c["buf"] as PackedByteArray).get_string_from_utf8()
			if text.contains("\r\n\r\n"):
				c["reply"] = _answer(text)
				c["due_ms"] = Time.get_ticks_msec() + int(delay_s * 1000.0)
		if int(c["due_ms"]) >= 0 and Time.get_ticks_msec() >= int(c["due_ms"]):
			peer.put_data(c["reply"])
			peer.disconnect_from_host()
			continue
		keep.append(c)
	_conns = keep


func _answer(req: String) -> PackedByteArray:
	var line := req.get_slice("\r\n", 0)
	var path := line.get_slice(" ", 1)
	var authed := false
	for h in req.split("\r\n"):
		if h.to_lower().begins_with("x-auth-token:"):
			authed = h.substr(13).strip_edges() == token
	requests.append({"path": path, "authed": authed, "t_ms": Time.get_ticks_msec()})
	if rate_limit_n > 0:
		rate_limit_n -= 1
		return _http(429, "Too Many Requests", "application/json", "{\"message\":\"slow down\"}")
	if html_login:
		return _http(200, "OK", "text/html", "<!DOCTYPE html><html><body>Login</body></html>")
	if not authed:
		return _http(401, "Unauthorized", "application/json", "{\"message\":\"Unauthorized\"}")
	var p := path.get_slice("?", 0)
	if not p.begins_with(BASE):
		return _http(404, "Not Found", "application/json", "{}")
	p = p.substr(BASE.length())
	var body: Variant = null
	if p == "/sites":
		body = sites
	elif p == "/devices":
		body = devices
	elif p == "/data-links":
		body = data_links
	elif p == "/nms/version":
		body = {"version": version}
	elif p.begins_with("/devices/") and p.ends_with("/statistics"):
		body = statistics.get(p.get_slice("/", 2), {})
	if body == null:
		return _http(404, "Not Found", "application/json", "{}")
	return _http(200, "OK", "application/json", JSON.stringify(body))


static func _http(code: int, reason: String, ctype: String, body: String) -> PackedByteArray:
	var b := body.to_utf8_buffer()
	var head := "HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % [code, reason, ctype, b.size()]
	var out := head.to_utf8_buffer()
	out.append_array(b)
	return out


## Requests whose path starts with `prefix` (after the base).
func count(prefix: String) -> int:
	var n := 0
	for r in requests:
		if str(r["path"]).begins_with(BASE + prefix):
			n += 1
	return n


## A small camp's network as UISP would describe it: a router, a switch, a
## PtP pair, an AP and an ESP-sized client; 4 links. Names are fixture names.
func load_fixture() -> void:
	sites = [{"id": "site-1", "identification": {"name": "Test camp"},
		"description": {"location": {"latitude": 40.0, "longitude": -119.0}}}]
	devices = [
		_dev("dev-er", "Edge router", "ER-X", "EdgeRouter X", "aa:00:00:00:00:01", "erouter", "router", ""),
		_dev("dev-sw", "Core switch", "USW-Lite-8-PoE", "Switch Lite 8 PoE", "aa:00:00:00:00:02", "uswitch", "switch", ""),
		_dev("dev-ptp-a", "Link home", "LBE-5AC-Gen2", "LiteBeam 5AC Gen2", "aa:00:00:00:00:03", "airmax", "station", "-58"),
		_dev("dev-ptp-b", "Link far", "LBE-5AC-Gen2", "LiteBeam 5AC Gen2", "aa:00:00:00:00:04", "airmax", "ap", "-61"),
		_dev("dev-ap", "Camp AP", "U6-Lite", "U6 Lite", "aa:00:00:00:00:05", "uap", "ap", ""),
		_dev("dev-x", "Mystery box", "XYZ-1000", "Unknown gadget", "aa:00:00:00:00:06", "other", "", ""),
	]
	data_links = [
		_link("link-1", "dev-er", "eth1", "dev-sw", "eth1", "ethernet", "", 1000e6),
		_link("link-2", "dev-sw", "eth2", "dev-ptp-a", "eth0", "ethernet", "", 1000e6),
		_link("link-3", "dev-ptp-a", "ath0", "dev-ptp-b", "ath0", "wireless", "-59", 450e6),
		_link("link-4", "dev-sw", "eth3", "dev-ap", "eth0", "ethernet", "", 1000e6),
	]
	statistics = {"dev-ptp-a": {"signal": [{"x": 1700000000000, "y": -58}, {"x": 1700000060000, "y": -59}],
		"downlinkCapacity": [{"x": 1700000000000, "y": 450000000}]}}


static func _dev(id: String, name: String, model: String, model_name: String, mac: String,
		dtype: String, role: String, sig: String) -> Dictionary:
	var ov := {"status": "active", "uptime": 86400, "downlinkCapacity": 450000000 if sig != "" else null,
		"firmwareVersion": "1.0.0"}
	if sig != "":
		ov["signal"] = int(sig)
		ov["frequency"] = 5745
	return {"identification": {"id": id, "name": name, "model": model, "modelName": model_name, "mac": mac,
		"type": dtype, "role": role, "site": {"id": "site-1"}}, "overview": ov,
		"interfaces": [{"identification": {"name": "eth0"}, "statistics": {"signal": int(sig) if sig != "" else 0}}]}


static func _link(id: String, a: String, aif: String, b: String, bif: String, ltype: String, sig: String, cap: float) -> Dictionary:
	var st := {"linkCapacity": cap, "txRate": cap * 0.2, "rxRate": cap * 0.1}
	if sig != "":
		st["signal"] = int(sig)
	return {"id": id, "type": ltype, "state": "active",
		"from": {"device": {"identification": {"id": a}}, "interface": {"identification": {"name": aif}, "statistics": st}},
		"to": {"device": {"identification": {"id": b}}, "interface": {"identification": {"name": bif}, "statistics": st}}}
