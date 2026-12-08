class_name LightningVfx
extends Node3D
## Draws the storms' lightning (the rules are StormLightning's). The storms are the ones in the sky: the
## cumulonimbus cells CloudSkyDriver shows, with as much lightning as the weather gives them.
##   Inside a cloud: up to two lights at once, sent to the sky shader as GLOBAL uniforms (sky_flash_a / _b), so the
##   tower glows from within and its billows show. A far one at night is heat lightning: no bolt, no sound.
##   To the ground: a bolt from the storm's base to the land under it, at its real distance, with its strokes.
## Both light the land from their own side, and are heard when the sound has had time to come.
## Nothing happens with the clock held; a fast clock brings flashes a little faster, never a strobe.
## Main child "LightningVfx"; a video steps it frame by frame (video_frame).

## The exposure a near flash adds for an instant.
signal flash_triggered(boost: float)

const BOLT_SHADER := preload("res://core/lightning_bolt.gdshader")
const THUNDER_STREAM := preload("res://assets/audio/thunder_crack.wav")
const THUNDER_BUS := "Thunder"
const PLAYERS := 4
## The land is lit by flashes nearer than this; the light stands ready while a storm is.
const LIT_M := 26000.0
const CHECK_S := 0.25

## 0 none .. 1, the player's (Settings, Environment, Clouds).
var _amount := 1.0
var _cells: Array = []
var _ground_y := 0.0
var _cells_t := 0.0
var _fallback := false
var _fallback_level := 0.0

var _flashes: Array = []
var _wait := -1.0
var _rng := RandomNumberGenerator.new()
var _cam: Camera3D
var _sent_a := Vector4.ZERO
var _sent_b := Vector4.ZERO

var _bolts: Array = []
var _light: DirectionalLight3D
var _players: Array = []
var _claps: Array = []
var _lowpass: AudioEffectLowPassFilter
var _count := [0, 0]


func _ready() -> void:
	_rng.randomize()
	_light = DirectionalLight3D.new()
	_light.name = "FlashLight"
	_light.light_color = Color(0.76, 0.84, 1.0)
	_light.light_energy = 0.0
	_light.shadow_enabled = false
	_light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	_light.visible = false
	add_child(_light)


func _exit_tree() -> void:
	_send(Vector4.ZERO, Vector4.ZERO)


## SolarUI says whether heavy rain falls under a closed sky. Only used where the sky has no weather data to take its
## storms from (a hand-set or made-up sky): then that rain is a storm overhead.
func set_storm_active(active: bool, intensity: float) -> void:
	_fallback = active and intensity >= 0.15
	_fallback_level = clampf(intensity, 0.0, 1.0)


## {flashes, hz, cells, sent_a, sent_b, light, bolts, counts [cloud, ground], claps}.
func state() -> Dictionary:
	return {"flashes": _flashes.size(), "hz": StormLightning.rate_hz(_cells), "cells": _cells.size(),
		"sent_a": _sent_a, "sent_b": _sent_b, "light": _light.light_energy if _light.visible else 0.0,
		"bolts": _bolts.size(), "counts": _count.duplicate(), "claps": _claps.duplicate()}


func _process(delta: float) -> void:
	var main := get_parent()
	if main != null and bool(main.get("cloud_video")):
		return
	_cam = get_viewport().get_camera_3d()
	var paused := SimFxRate.is_paused(main)
	var speed := 0.0 if paused else SimFxRate.multiple(SimFxRate.time_scale_of(main))
	if not paused:
		_hear(delta)
	_advance(delta, speed, true)


## One frame of a video: `dt` video seconds since the last (under 0 = not the next frame, start over), the world
## running `hours_per_s`, seen by `cam`. No sound.
func video_frame(dt: float, hours_per_s: float, cam: Camera3D) -> void:
	_cam = cam
	if dt < 0.0:
		clear()
		return
	_advance(dt, SimFxRate.multiple(hours_per_s), false)


## Put every flash out.
func clear() -> void:
	_flashes.clear()
	for b in _bolts:
		(b["node"] as Node).queue_free()
	_bolts.clear()
	_claps.clear()
	_wait = -1.0
	_light.light_energy = 0.0
	_send(Vector4.ZERO, Vector4.ZERO)


## A flash now, for a check or a picture: `kind` StormLightning.Kind, from cell `i` (under 0 = any), with its
## `seed`. False with no storm.
func strike_now(kind: int, i: int = -1, seed: int = 1) -> bool:
	_read_cells()
	if i < 0:
		i = StormLightning.pick_cell(_cells, 0.5)
	if i < 0 or i >= _cells.size():
		return false
	_start(StormLightning.make_flash(_cells[i], _ground_y, seed, kind), true)
	return true


## Hold every flash at `t` seconds after its start (a picture); draws it at once.
func hold_at(t: float) -> void:
	for f in _flashes:
		f["t"] = t
	_draw(0.0)


# ---------------------------------------------------------------------------

func _advance(dt: float, speed: float, sound: bool) -> void:
	_cells_t -= dt
	if _cells_t <= 0.0:
		_cells_t = CHECK_S
		_read_cells()
	if _amount > 0.0 and speed > 0.0 and not _cells.is_empty():
		var hz := StormLightning.rate_hz(_cells)
		if hz <= 0.0:
			_wait = -1.0
		else:
			if _wait < 0.0:
				_wait = StormLightning.next_wait_s(hz, _rng.randf(), speed)
			_wait -= dt
			if _wait <= 0.0:
				_wait = -1.0
				var i := StormLightning.pick_cell(_cells, _rng.randf())
				if i >= 0:
					_start(StormLightning.make_flash(_cells[i], _ground_y, int(_rng.randi())), sound)
	if _flashes.is_empty():
		return
	for f in _flashes:
		f["t"] = float(f["t"]) + dt
	_draw(dt)
	for k in range(_flashes.size() - 1, -1, -1):
		if float(_flashes[k]["t"]) > float(_flashes[k]["dur"]):
			_flashes.remove_at(k)
	if _flashes.is_empty():
		_draw(0.0)


## The cells in the sky, every CHECK_S.
func _read_cells() -> void:
	var main := get_parent()
	_cells = []
	if main == null:
		return
	var amt: Variant = main.get("lightning_amount")
	_amount = float(amt) if amt != null else 1.0
	var drv := main.get_node_or_null("CloudSky")
	if drv != null:
		var st: Dictionary = drv.call("state")
		_ground_y = float(st.get("ground_y", 0.0))
		var deck: Dictionary = st.get("deck", {})
		for c in deck.get("cells", []):
			if StormLightning.cell_strength(c) > 0.0:
				_cells.append(c)
		if _cells.is_empty() and _fallback and str(st.get("source", "")) == "total_only":
			_cells.append(_storm_overhead(main))
	var near := INF
	var eye := _eye()
	for c in _cells:
		near = minf(near, Vector2(float(c["x_m"]) - eye.x, float(c["z_m"]) - eye.z).length())
	# Switched on with the storm, not with each flash: another light in the world is another set of pipelines.
	var ready := _amount > 0.0 and near < LIT_M
	if _light.visible != ready:
		_light.visible = ready


func _storm_overhead(main: Node) -> Dictionary:
	var h := float(main.call("get_absolute_hours")) if main.has_method("get_absolute_hours") else 0.0
	var ang := TAU * NpcHash.unit01("storm", str(floori(h * 2.0)))
	var eye := _eye()
	return {"genus": CloudDeck.Genus.CB, "x_m": eye.x + 2500.0 * cos(ang), "z_m": eye.z + 2500.0 * sin(ang),
		"base_m": 1200.0, "top_m": 10000.0, "radius_m": 4000.0, "anvil_base_m": 8000.0, "anvil_radius_m": 9000.0,
		"maturity": 1.0, "growth": 1.0, "decay": 0.0, "thunder": _fallback_level, "id": 1}


func _eye() -> Vector3:
	return _cam.global_position if is_instance_valid(_cam) and _cam.is_inside_tree() else Vector3.ZERO


func _start(flash: Dictionary, sound: bool) -> void:
	flash["t"] = 0.0
	flash["boosted"] = false
	var kind := int(flash["kind"])
	_count[kind] += 1
	var eye := _eye()
	if kind == StormLightning.Kind.GROUND:
		var foot: Vector3 = flash["foot"]
		var flat := Vector2(foot.x - eye.x, foot.z - eye.z)
		# Never on top of the camera.
		if flat.length() < 450.0:
			flat = (flat.normalized() if flat.length() > 1.0 else Vector2.RIGHT) * 450.0
			foot.x = eye.x + flat.x
			foot.z = eye.z + flat.y
		foot.y = _ground_at(foot, flat.length())
		flash["foot"] = foot
		if flat.length() < StormLightning.BOLT_MAX_M:
			_add_bolt(flash)
	if sound:
		var src: Vector3 = flash.get("foot", flash["pos"])
		var th := StormLightning.thunder(eye.distance_to(src), kind, float(flash["power"]))
		for i in int(th.get("claps", 0)):
			_claps.append({"in": float(th["delay_s"]) + float(i) * _rng.randf_range(0.5, 1.4), "pos": src,
				"db": float(th["db"]) - 3.0 * float(i), "pitch": float(th["pitch"]) * _rng.randf_range(0.92, 1.05), "hz": float(th["cutoff_hz"])})
	_flashes.append(flash)


func _ground_at(p: Vector3, dist: float) -> float:
	var loader := get_parent().get_node_or_null("TerrainLoader")
	if dist < 14000.0 and loader != null and loader.has_method("_ground_height_at"):
		var y := float(loader.call("_ground_height_at", p.x, p.z))
		if is_finite(y):
			return y
	return _ground_y


## Light the sky, the bolts and the land for this frame.
func _draw(dt: float) -> void:
	var eye := _eye()
	var best: Array = []
	var land := 0.0
	var land_dir := Vector3.DOWN
	for f in _flashes:
		var t := float(f["t"])
		var lvl := StormLightning.level_over(f, t, dt) * _amount
		var p := StormLightning.light_pos(f, t)
		var d := Vector2(p.x - eye.x, p.z - eye.z).length()
		var shown := p - Vector3(0.0, StormLightning.drop_m(d), 0.0)
		var ground := int(f["kind"]) == StormLightning.Kind.GROUND
		best.append(Vector4(shown.x * 0.001, shown.y * 0.001, shown.z * 0.001, lvl * (1.0 if ground else 1.7)))
		var src: Vector3 = p if not ground else (f["foot"] as Vector3).lerp(p, 0.5)
		var e := StormLightning.ground_energy(eye.distance_to(src), lvl) * (1.0 if ground else 0.45)
		if e > land:
			land = e
			land_dir = eye - src
		if not bool(f["boosted"]) and lvl > 0.2:
			f["boosted"] = true
			if e > 0.15:
				flash_triggered.emit(minf(e * 0.22, 0.5))
	best.sort_custom(func(a: Vector4, b: Vector4) -> bool: return a.w > b.w)
	_send(best[0] if best.size() > 0 else Vector4.ZERO, best[1] if best.size() > 1 else Vector4.ZERO)
	_light.light_energy = land
	if land > 0.001 and land_dir.length_squared() > 1.0:
		var dir := land_dir.normalized()
		if absf(dir.y) < 0.999:
			_light.look_at_from_position(Vector3.ZERO, dir, Vector3.UP)
	for k in range(_bolts.size() - 1, -1, -1):
		var b: Dictionary = _bolts[k]
		var f: Dictionary = b["flash"]
		var t := float(f["t"])
		if not _flashes.has(f) or t > float(f["dur"]):
			(b["node"] as Node).queue_free()
			_bolts.remove_at(k)
			continue
		var mat: ShaderMaterial = b["mat"]
		var lead := clampf(t / StormLightning.LEADER_S, 0.0, 1.0)
		var lvl := StormLightning.level_over(f, t, dt) * _amount
		mat.set_shader_parameter("reveal", lead if lead < 1.0 else 1.0)
		mat.set_shader_parameter("strength", maxf(lvl, 0.12 * _amount if lead < 1.0 else 0.0))


func _send(a: Vector4, b: Vector4) -> void:
	if a != _sent_a:
		RenderingServer.global_shader_parameter_set("sky_flash_a", a)
		_sent_a = a
	if b != _sent_b:
		RenderingServer.global_shader_parameter_set("sky_flash_b", b)
		_sent_b = b


func _add_bolt(flash: Dictionary) -> void:
	var eye := _eye()
	var foot: Vector3 = flash["foot"]
	var top: Vector3 = flash["pos"]
	var dist := Vector2(foot.x - eye.x, foot.z - eye.z).length()
	var down := Vector3(0.0, StormLightning.drop_m(dist), 0.0)
	var mi := MeshInstance3D.new()
	mi.name = "Bolt"
	mi.mesh = bolt_mesh(StormLightning.bolt(top - down, foot - down, int(flash["seed"])))
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# It stands past the far plane as often as not: never culled.
	mi.custom_aabb = AABB(Vector3(-2e5, -2e5, -2e5), Vector3(4e5, 4e5, 4e5))
	var mat := ShaderMaterial.new()
	mat.shader = BOLT_SHADER
	mat.set_shader_parameter("haze", exp(-dist / 26000.0))
	mat.set_shader_parameter("strength", 0.0)
	mi.material_override = mat
	add_child(mi)
	mi.top_level = true
	mi.global_transform = Transform3D.IDENTITY
	_bolts.append({"node": mi, "mat": mat, "flash": flash})


## A quad a segment (see lightning_bolt.gdshader for what each vertex carries).
static func bolt_mesh(segs: Array) -> ArrayMesh:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var idx := PackedInt32Array()
	for s in segs:
		var a: Vector3 = s[0]
		var b: Vector3 = s[1]
		var d := (b - a).normalized()
		var c := Color(float(s[2]), float(s[3]), float(s[4]), 1.0)
		var i := v.size()
		v.append_array([a, a, b, b])
		n.append_array([d, d, d, d])
		uv.append_array([Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)])
		col.append_array([c, c, c, c])
		idx.append_array([i, i + 1, i + 2, i + 1, i + 3, i + 2])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = n
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


# ---------------------------------------------------------------------------
# Thunder

func _hear(delta: float) -> void:
	for k in range(_claps.size() - 1, -1, -1):
		var c: Dictionary = _claps[k]
		c["in"] = float(c["in"]) - delta
		if float(c["in"]) > 0.0:
			continue
		_claps.remove_at(k)
		_play(c)


func _play(c: Dictionary) -> void:
	if _players.is_empty():
		_make_players()
	var pl: AudioStreamPlayer3D = null
	for p: AudioStreamPlayer3D in _players:
		if not p.playing:
			pl = p
			break
	if pl == null:
		return
	_lowpass.cutoff_hz = float(c["hz"])
	pl.global_position = c["pos"]
	pl.volume_db = float(c["db"])
	pl.pitch_scale = float(c["pitch"])
	pl.play()


## One bus of its own, so that far thunder keeps only its low end; it goes out through the sound effects' bus, which
## the player's mute works on.
func _make_players() -> void:
	var i := AudioServer.get_bus_index(THUNDER_BUS)
	if i < 0:
		i = AudioServer.bus_count
		AudioServer.add_bus(i)
		AudioServer.set_bus_name(i, THUNDER_BUS)
		AudioServer.add_bus_effect(i, AudioEffectLowPassFilter.new())
	AudioServer.set_bus_send(i, UiSfx.sfx_bus())
	_lowpass = AudioServer.get_bus_effect(i, 0) as AudioEffectLowPassFilter
	for k in PLAYERS:
		var p := AudioStreamPlayer3D.new()
		p.name = "Thunder%d" % k
		p.stream = THUNDER_STREAM
		# How loud is StormLightning's to say; only the direction is the engine's.
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
		p.max_distance = 0.0
		p.bus = THUNDER_BUS
		add_child(p)
		_players.append(p)
