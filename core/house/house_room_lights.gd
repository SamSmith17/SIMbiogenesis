class_name HouseRoomLights
extends Node

## Switches a planned house's room lights with the day (look pass 2026-12). They used to burn all
## day, so at noon every window glowed like a lantern. Now each room has its own habits, hashed from
## the house and the room, so in a timelapse the windows come on one by one through dusk and go out
## one by one toward bedtime:
##   - on when the night signal (DaylightModel.night_amount, raised a little on a dark overcast
##     day) passes the room's own threshold, DUSK_LO..DUSK_HI;
##   - off at the room's bedtime, BED_FROM_H..BED_TO_H, except one room in NIGHT_LIGHT_ONE_IN
##     that stays lit;
##   - on again from the room's waking hour until it is light.
## A pure rule (`wanted`) plus a node that eases each lamp's energy. With no Main above it (the
## designer's studio, selftests) every lamp stays on, as before. Autoload-free.

const DUSK_LO := 0.16
const DUSK_HI := 0.62
const BED_FROM_H := 21.5
const BED_TO_H := 25.0
const WAKE_FROM_H := 5.2
const WAKE_TO_H := 7.0
const NIGHT_LIGHT_ONE_IN := 6
## How much a dark sky (weather light under 1) counts toward "it is getting dark".
const GLOOM_SHARE := 0.22
## Seconds a lamp takes to come up or go out.
const EASE_S := 0.6

var _lamps: Array = []
var _base: PackedFloat32Array = PackedFloat32Array()
var _want: PackedFloat32Array = PackedFloat32Array()
var _seed := 0
var _acc := 1.0
var _main: Node = null
var _searched := false


## 0..1 hashes of a lamp: [dusk, bed, wake, night light].
static func habits(house_seed: int, index: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for k in 4:
		var h := hash(Vector3i(house_seed, index, k * 7919 + 13))
		out.append(float(h & 0xFFFF) / 65535.0)
	return out


## Whether a room's lamp is wanted on. `night` is DaylightModel.night_amount, `hour` the site's
## clock hour 0..24, `weather_light` Main's weather light factor (1 = clear).
static func wanted(hab: PackedFloat32Array, night: float, hour: float, weather_light: float = 1.0) -> bool:
	var dark := clampf(night + GLOOM_SHARE * (1.0 - clampf(weather_light, 0.0, 1.0)) * (1.0 - night), 0.0, 1.0)
	if dark < lerpf(DUSK_LO, DUSK_HI, hab[0]):
		return false
	if int(hab[3] * float(NIGHT_LIGHT_ONE_IN)) == 0:
		return true
	var bed := lerpf(BED_FROM_H, BED_TO_H, hab[1])
	var wake := lerpf(WAKE_FROM_H, WAKE_TO_H, hab[2])
	# hours past noon, so one evening and the small hours after it are one run
	var h := fposmod(hour - 12.0, 24.0) + 12.0
	return h < bed or h >= wake + 24.0


func _ready() -> void:
	var host := get_parent()
	if host == null:
		return
	for c in host.get_children():
		if c is OmniLight3D and (c.has_meta("room_light") or str(c.name).begins_with("RoomLight")):
			_lamps.append(c)
			_base.append((c as OmniLight3D).light_energy)
			_want.append(1.0)
	var p := host as Node3D
	_seed = hash(Vector3i(roundi(p.global_position.x * 10.0), roundi(p.global_position.z * 10.0), _lamps.size())) if p != null and p.is_inside_tree() else 0
	set_process(not _lamps.is_empty())


func _find_main() -> Node:
	if _searched:
		return _main if is_instance_valid(_main) else null
	_searched = true
	var n: Node = get_parent()
	while n != null:
		if n.get("sun") is DirectionalLight3D and n.get("day_time") != null:
			_main = n
			break
		n = n.get_parent()
	return _main


## For checks: how many lamps are wanted on now.
func lit_count() -> int:
	var n := 0
	for w in _want:
		if w > 0.5:
			n += 1
	return n


func lamp_count() -> int:
	return _lamps.size()


func _process(delta: float) -> void:
	_acc += delta
	if _acc >= 0.25:
		_acc = 0.0
		var main := _find_main()
		if main != null:
			var sun := main.get("sun") as DirectionalLight3D
			var night := DaylightModel.night_amount(sun.global_basis.z.y) if sun != null else 0.0
			var hour := float(main.get("day_time"))
			var wl := float(main.get("weather_light_factor")) if main.get("weather_light_factor") != null else 1.0
			var dark := BuildingLightRig.power_dark(self)
			for i in _lamps.size():
				_want[i] = 1.0 if not dark and wanted(habits(_seed, i), night, hour, wl) else 0.0
	var step := delta / EASE_S
	for i in _lamps.size():
		var lamp := _lamps[i] as OmniLight3D
		if not is_instance_valid(lamp):
			continue
		var target := _base[i] * _want[i]
		# Only the energy: the cutaway views own `visible` (HouseView hides other storeys' lamps).
		if is_equal_approx(lamp.light_energy, target):
			continue
		lamp.light_energy = move_toward(lamp.light_energy, target, _base[i] * step)
