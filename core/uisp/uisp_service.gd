class_name UispService
extends Node

## The connection to a UISP server (Network Designer Phase 5), on the
## HomeAssistant service's patterns. Owned by Main and registered with
## ServiceLocator as "uisp" (not an autoload); autoload-free itself so the
## selftest builds it under --script.
##
## States IDLE → CONNECTING → CONNECTED | FAILED (info.reason, a
## UispFailure code). The connection test is GET /sites; the version is asked
## only for the label (its path is unverified).
##
## HTTP: at most POOL requests in flight, each HTTPRequest carries its own
## job, so a reply always lands on the request that asked for it; a new
## request starts at most once every MIN_GAP_S. TLS: the default client
## options, or client_unsafe() only when the profile trusts a self-signed
## certificate.
##
## Polling runs on real-time accumulators (never per frame): sites, devices
## and data links every profile.poll_s (15-300 s, default 30); statistics for
## the devices a design binds every STATS_S and on demand. A failure backs
## off 2 s → 60 s; a refused token is never retried.
##
## Never logs a token or a header. Off under --capture / --run-script unless
## --uisp-autoconnect.

signal state_changed(state: int, info: Dictionary)
signal data_updated()

enum State { IDLE, CONNECTING, CONNECTED, FAILED }

const POOL := 2
const MIN_GAP_S := 1.0
const STATS_S := 300.0
const BACKOFF_MIN := 2.0
const BACKOFF_MAX := 60.0
const TIMEOUT_S := 15.0

var state: int = State.IDLE
var info: Dictionary = {}
var profiles_path := UispProfiles.PATH
## Seconds between request starts (tests shorten it).
var min_gap_s := MIN_GAP_S

var site_rows: Array = []
var device_rows: Array = []
var link_rows: Array = []
var stats: Dictionary = {}          # device id -> {key: [[t_unix, v]]}
var last_poll_unix := 0.0
var polls := 0

var _profile: Dictionary = {}
var _pool: Array = []               # HTTPRequest
var _busy: Dictionary = {}          # HTTPRequest instance id -> job
var _queue: Array = []              # [{path, kind, dev}]
var _gap_acc := 999.0
var _poll_acc := 0.0
var _stats_acc := 0.0
var _retry_in := -1.0
var _backoff := BACKOFF_MIN
var _bound: Array = []              # device ids to fetch statistics for
var _first_poll := true


static func find() -> UispService:
	return ServiceLocator.service(&"uisp") as UispService


func _ready() -> void:
	for i in POOL:
		var h := HTTPRequest.new()
		h.name = "UispHttp%d" % i
		h.timeout = TIMEOUT_S
		h.request_completed.connect(_on_done.bind(h))
		add_child(h)
		_pool.append(h)
	if _auto_allowed():
		var p := UispProfiles.active(profiles_path)
		if not p.is_empty() and int(p.get("last_ok_unix", 0)) > 0:
			connect_profile.call_deferred(p)


static func _auto_allowed() -> bool:
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a == "--uisp-autoconnect":
			return true
	for a in args:
		if str(a).begins_with("--capture") or str(a).begins_with("--run-script"):
			return false
	return true


func is_connected_uisp() -> bool:
	return state == State.CONNECTED


func profile() -> Dictionary:
	return _profile.duplicate()


## Connect with a profile ({url, token, allow_self_signed, site_id, poll_s,
## id?}). A profile with an id is marked ok on success.
func connect_profile(p: Dictionary, fresh: bool = true) -> void:
	_profile = UispProfiles.clean(p)
	_queue.clear()
	_retry_in = -1.0
	if fresh:
		_backoff = BACKOFF_MIN
	_first_poll = true
	if UispProfiles.api_base(str(_profile["url"])) == "":
		_fail(UispFailure.NO_ADDRESS)
		return
	if str(_profile["token"]) == "":
		_fail(UispFailure.NO_TOKEN)
		return
	_set_state(State.CONNECTING, {"reason": "", "text": "Connecting to UISP"})
	_enqueue("/sites", "test")


func disconnect_uisp() -> void:
	_queue.clear()
	for h in _pool:
		(h as HTTPRequest).cancel_request()
	_busy.clear()
	_retry_in = -1.0
	site_rows.clear()
	device_rows.clear()
	link_rows.clear()
	stats.clear()
	_set_state(State.IDLE, {"reason": "", "text": "Not connected"})


## The devices whose statistics are fetched (a design's bound devices).
func set_bound(ids: Array) -> void:
	_bound = ids.duplicate()


## Ask for one device's statistics now.
func fetch_statistics(dev_id: String, interval: String = "hour") -> void:
	if state == State.CONNECTED and dev_id != "":
		_enqueue("/devices/%s/statistics?interval=%s" % [dev_id.uri_encode(), interval], "stats", dev_id)


## Poll now (the settings page's Refresh).
func poll_now() -> void:
	if state == State.CONNECTED:
		_poll_acc = 0.0
		_queue_poll()


func device(id: String) -> Dictionary:
	for d in device_rows:
		if str(d["id"]) == id:
			return d
	return {}


func _queue_poll() -> void:
	var site := str(_profile.get("site_id", ""))
	var q := ("?siteId=" + site.uri_encode()) if site != "" else ""
	_enqueue("/devices" + q, "devices")
	_enqueue("/data-links" + q, "links")


func _enqueue(path: String, kind: String, dev: String = "") -> void:
	for j in _queue:
		if str(j["path"]) == path:
			return
	_queue.append({"path": path, "kind": kind, "dev": dev})


func _process(delta: float) -> void:
	_gap_acc += delta
	if _retry_in >= 0.0:
		_retry_in -= delta
		if _retry_in < 0.0:
			connect_profile(_profile, false)
	if state == State.CONNECTED:
		_poll_acc += delta
		if _poll_acc >= float(_profile.get("poll_s", UispProfiles.POLL_DEFAULT)):
			_poll_acc = 0.0
			_queue_poll()
		_stats_acc += delta
		if _stats_acc >= STATS_S:
			_stats_acc = 0.0
			for id in _bound:
				fetch_statistics(str(id))
	if _queue.is_empty() or _gap_acc < min_gap_s:
		return
	for h in _pool:
		var hr := h as HTTPRequest
		if _busy.has(hr.get_instance_id()):
			continue
		var job: Dictionary = _queue.pop_front()
		_start(hr, job)
		_gap_acc = 0.0
		return


func _start(h: HTTPRequest, job: Dictionary) -> void:
	var url := UispProfiles.api_base(str(_profile["url"])) + str(job["path"])
	h.set_tls_options(TLSOptions.client_unsafe() if bool(_profile.get("allow_self_signed", false)) else TLSOptions.client())
	var headers := PackedStringArray(["x-auth-token: " + str(_profile["token"]), "Accept: application/json"])
	_busy[h.get_instance_id()] = job
	var err := h.request(url, headers, HTTPClient.METHOD_GET)
	if err != OK:
		_busy.erase(h.get_instance_id())
		_fail(UispFailure.CANT_CONNECT)


func _on_done(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, h: HTTPRequest) -> void:
	var job: Dictionary = _busy.get(h.get_instance_id(), {})
	_busy.erase(h.get_instance_id())
	if job.is_empty():
		return
	var text := body.get_string_from_utf8()
	var reason := UispFailure.classify(result, code, text)
	var data: Variant = null
	if reason == "":
		var j := JSON.new()
		if j.parse(text) != OK:
			reason = UispFailure.JSON_BAD
		else:
			data = j.data
	var kind := str(job["kind"])
	if reason != "":
		if kind == "version" or kind == "stats":
			return  # optional calls never fail the connection
		if reason == UispFailure.RATE_LIMITED and state == State.CONNECTED:
			_poll_acc = -_backoff
			_backoff = minf(_backoff * 2.0, BACKOFF_MAX)
			return
		_fail(reason)
		return
	match kind:
		"test":
			site_rows = UispParse.sites(data)
			_backoff = BACKOFF_MIN
			_set_state(State.CONNECTED, {"reason": "", "text": "Connected", "sites": site_rows.size()})
			if str(_profile.get("id", "")) != "":
				UispProfiles.mark_ok(str(_profile["id"]), "", profiles_path)
			_enqueue("/nms/version", "version")
			_queue_poll()
		"version":
			if data is Dictionary:
				info["version"] = str((data as Dictionary).get("version", ""))
				state_changed.emit(state, info)
		"devices":
			device_rows = UispParse.devices(data)
			_after_poll()
		"links":
			var by_id := {}
			for d in device_rows:
				by_id[str(d["id"])] = d
			link_rows = UispParse.links(data, by_id)
			_after_poll()
		"stats":
			stats[str(job["dev"])] = UispParse.series(data)
			data_updated.emit()


func _after_poll() -> void:
	last_poll_unix = Time.get_unix_time_from_system()
	polls += 1
	data_updated.emit()


func _fail(reason: String) -> void:
	_queue.clear()
	var retry := UispFailure.retryable(reason)
	_set_state(State.FAILED, {"reason": reason, "text": UispFailure.describe(reason),
		"fix": UispFailure.fix(reason), "retry_s": _backoff if retry else -1.0})
	if retry:
		_retry_in = _backoff
		_backoff = minf(_backoff * 2.0, BACKOFF_MAX)
	else:
		_retry_in = -1.0
	# Never the token, never a header.
	print("[UISP] %s" % UispFailure.describe(reason))


func _set_state(s: int, inf: Dictionary) -> void:
	state = s
	info = inf
	state_changed.emit(state, info)
