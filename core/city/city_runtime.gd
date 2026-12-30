class_name CityRuntime
extends Node

## A world's city (F-058), a TerrainLoader child (`TerrainLoader.city()`). Phase 1:
## the world's switches, the two map packs, and the mapped ramps laid into the
## roads. With "streets" off `merged` hands back what it was given, so nothing
## else in the game can tell this exists.

## The switches, the packs or their state moved (the settings block listens).
signal changed

const NODE_NAME := "City"
const KINDS := [CityOsmParse.STREETS, CityOsmParse.GRID]
## The world square is capped here for the grid pack.
const GRID_HALF_MAX_M := 30000.0

var layer := CityLayer.new()
var packs := {}     # {kind: pack}
## {kind: {state: "" | "asked" | "ready" | "failed", reason}}
var status := {}

var _loader: Node = null
var _lat := 0.0
var _lon := 0.0
var _half := {}
var _ramps: Array = []
var _rev := ""
var _streets: CityStreets = null
var _poles: CityPoles = null
var _towers: TransmissionRuntime = null
var _decks: CityDecks = null
var _grid: GridRuntime = null
var _plants: CityPlants = null
## What stands over the ground, null while there is no bridge (one read for a query).
var deck_set: DeckSet = null


func setup(loader: Node, lat: float, lon: float, osm_half: float, world_half: float) -> void:
	_loader = loader
	_lat = lat
	_lon = lon
	_half = {CityOsmParse.STREETS: osm_half, CityOsmParse.GRID: minf(world_half, GRID_HALF_MAX_M)}


func _ready() -> void:
	var s := _service()
	if s == null:
		return
	s.connect("pack_ready", _on_pack)
	s.connect("pack_failed", _on_failed)
	if streets_on():
		# Off the disk now, so the ramps are in before the roads are first drawn.
		_ask(CityOsmParse.STREETS, false, true)


func _service() -> Node:
	return get_node_or_null("/root/CityOsmService") if is_inside_tree() else null


func streets_on() -> bool:
	return layer.is_on(CityLayer.STREETS)


func set_streets(on: bool) -> void:
	if on == streets_on():
		return
	layer.set_on(CityLayer.STREETS, on)
	if on:
		fetch(false)
	if not _rev.is_empty():
		_roads_moved()
	if on:
		streets().request()
		poles().request()
		towers().request()
	else:
		if _towers != null and is_instance_valid(_towers):
			_towers.clear()
		if _poles != null and is_instance_valid(_poles):
			_poles.clear()
		if _grid != null and is_instance_valid(_grid):
			_grid.clear()
		streets().clear()
		if _decks != null and is_instance_valid(_decks):
			_decks.clear()
	changed.emit()


## The guessed poles and wires, or the guessed street lights (CityLayer.POLES / LIGHTS).
func set_derived(what: String, on: bool) -> void:
	if layer.is_on(what) == on:
		return
	layer.set_on(what, on)
	if streets_on():
		poles().request(true)
	changed.emit()


## Power poles, wires and street lights (slice 4a).
func poles() -> CityPoles:
	if _poles == null or not is_instance_valid(_poles):
		_poles = CityPoles.new()
		_poles.name = CityPoles.NODE_NAME
		_poles.setup(self, _loader)
		add_child(_poles)
		streets().changed.connect(func() -> void:
			if streets_on():
				poles().request())
	return _poles


func has_plants() -> bool:
	return _plants != null and is_instance_valid(_plants)


## What grows beside the streets: moved with the ground, and hidden on the roadway.
func plants() -> CityPlants:
	if _plants == null or not is_instance_valid(_plants):
		_plants = CityPlants.new()
		_plants.name = CityPlants.NODE_NAME
		_plants.setup(_loader, streets())
		add_child(_plants)
	return _plants


## The town's power by the hour and its feeders (slice 6).
func grid() -> GridRuntime:
	if _grid == null or not is_instance_valid(_grid):
		_grid = GridRuntime.new()
		_grid.name = GridRuntime.NODE_NAME
		_grid.setup(self, _loader)
		add_child(_grid)
	return _grid


## The high-voltage lines and their towers, over the whole world square (slice 4b).
func towers() -> TransmissionRuntime:
	if _towers == null or not is_instance_valid(_towers):
		_towers = TransmissionRuntime.new()
		_towers.name = TransmissionRuntime.NODE_NAME
		_towers.setup(self, _loader)
		add_child(_towers)
	return _towers


## The bridges' decks (slice 5a); `deck_set` is for asking.
func decks() -> CityDecks:
	if _decks == null or not is_instance_valid(_decks):
		_decks = CityDecks.new()
		_decks.name = CityDecks.NODE_NAME
		_decks.setup(self, _loader)
		add_child(_decks)
		_decks.changed.connect(func() -> void:
			deck_set = null if _decks.deck_set.is_empty() else _decks.deck_set
			if _loader != null and _loader.has_method("on_city_decks_changed"):
				_loader.call("on_city_decks_changed"))
		_decks.built.connect(func() -> void:
			if _loader != null and _loader.has_method("on_city_decks_built"):
				_loader.call("on_city_decks_built"))
	return _decks


## The land under the poles may have moved: their heights are read again.
func ground_changed() -> void:
	if _poles != null and is_instance_valid(_poles) and streets_on():
		_poles.ground_changed()
	if _towers != null and is_instance_valid(_towers) and streets_on():
		_towers.ground_changed()


## Something in the city was edited near `rect` (metres).
func rebuild_near(rect: Rect2) -> void:
	if streets_on():
		poles().rebuild_near(rect)


## Both packs, from disk or the network (`force`: from the network). One after the
## other; what is already here stays until its replacement has arrived.
func fetch(force: bool) -> void:
	for kind: String in KINDS:
		if force or not packs.has(kind):
			_ask(kind, force, false)


## The load has finished: get what is still missing, if this world uses it.
func on_map_loaded(force: bool) -> void:
	if streets_on():
		fetch(force)
		streets().request()
		poles().request()
		towers().request()


func _ask(kind: String, force: bool, saved_only: bool) -> void:
	var s := _service()
	if s == null:
		return
	status[kind] = {"state": "asked", "reason": ""}
	s.call("request_pack", kind, _lat, _lon, float(_half[kind]), force, saved_only)
	changed.emit()


func _is_mine(kind: String, key: String) -> bool:
	var s := _service()
	return _half.has(kind) and s != null and key == str(s.call("key_for", kind, _lat, _lon, float(_half[kind])))


func _on_pack(kind: String, key: String, pack: Dictionary) -> void:
	if not _is_mine(kind, key):
		return
	packs[kind] = pack
	status[kind] = {"state": "ready", "reason": ""}
	if kind == CityOsmParse.STREETS:
		var before := roads_rev()
		_ramps = CityRules.ramp_roads(pack["links"])
		_rev = CityRules.ramps_rev(_ramps)
		if roads_rev() != before:
			_roads_moved()
		elif streets_on() and _streets != null and is_instance_valid(_streets):
			_streets.request()   # the mapped stop lines and crossings came in (a saved copy answers if nothing moved)
		if streets_on() and _poles != null and is_instance_valid(_poles):
			_poles.request()
	elif streets_on():
		if _towers != null and is_instance_valid(_towers):
			_towers.request()
		if _poles != null and is_instance_valid(_poles) and _poles.state != "off":
			_poles.request()     # where the town's power comes in
	changed.emit()


func _on_failed(kind: String, key: String, reason: String) -> void:
	if not _is_mine(kind, key):
		return
	status[kind] = {"state": "" if reason == "none" else "failed", "reason": reason}
	changed.emit()


func _roads_moved() -> void:
	if _loader != null and _loader.has_method("on_city_roads_changed"):
		_loader.call("on_city_roads_changed")
	if streets_on():
		streets().request()


## The streets drawn in the world and the ground graded to them (phase 3a).
func streets() -> CityStreets:
	if _streets == null or not is_instance_valid(_streets):
		_streets = CityStreets.new()
		_streets.name = CityStreets.NODE_NAME
		_streets.setup(self, _loader)
		add_child(_streets)
	return _streets


## The hash of the tiles last landed (so a reload that lands the same ones does
## not throw away pre-rendered simulation).
func tiles_hash() -> String:
	return str(layer.get_extra("tiles_hash", ""))


func set_tiles_hash(h: String) -> void:
	layer.set_extra("tiles_hash", h)


## BuildingService's payload with this world's ramps, or the payload itself.
func merged(raw: Dictionary) -> Dictionary:
	return CityRules.with_ramps(raw, _ramps) if streets_on() else raw


## Names what `merged` adds; "" = nothing.
func roads_rev() -> String:
	return _rev if streets_on() else ""


## The state of a pack in words, for the settings block.
func status_text(kind: String) -> String:
	var st: Dictionary = status.get(kind, {})
	var have := packs.has(kind)
	var what := ""
	if have:
		var p: Dictionary = packs[kind]
		if kind == CityOsmParse.GRID:
			what = "%s, %s, %s" % [UiText.count(CityOsmParse.count(p, "lines"), "power line"),
				UiText.count(CityOsmParse.count(p, "towers"), "tower"),
				UiText.count(CityOsmParse.count(p, "substations"), "substation")]
		else:
			what = "%s, %s, %s, %s" % [UiText.count(CityOsmParse.count(p, "links"), "ramp"),
				UiText.count(CityOsmParse.count(p, "pitches"), "court"),
				UiText.count(CityOsmParse.count(p, "poles"), "pole"),
				UiText.count(CityOsmParse.count(p, "lamps"), "street light")]
	match str(st.get("state", "")):
		"asked":
			return I18n.t("Downloading…")
		"failed":
			var why := reason_text(str(st.get("reason", "")))
			if have:
				return I18n.f("{what}. Not updated: {why}.", {"what": what, "why": why})
			return I18n.f("Not downloaded: {why}.", {"why": why})
	if not have:
		return I18n.t("Not downloaded yet")
	return I18n.f("{what} (from {date})", {"what": what, "date": _date(int(packs[kind].get("unix", 0)))})


static func reason_text(reason: String) -> String:
	match reason:
		"busy":
			return I18n.t("the map server is busy, try again later")
		"network":
			return I18n.t("no answer from the map server")
		"timeout":
			return I18n.t("the map server ran out of time")
		"offline":
			return I18n.t("downloads are off")
	return I18n.t("the map server sent something unreadable")


static func _date(unix: int) -> String:
	var d := Time.get_datetime_dict_from_unix_time(unix)
	return "%d %s %d" % [d["day"], ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct",
		"Nov", "Dec"][int(d["month"]) - 1], d["year"]]
