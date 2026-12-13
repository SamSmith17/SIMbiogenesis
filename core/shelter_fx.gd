class_name ShelterFx
extends Node3D

## The shelter at the camera, kept for everything that is not stopped per drop
## (F-007). A Main child ("ShelterFx"): probes `Shelter.probe` at the active
## camera a few times a second, eases the answer, and clears the fog inside
## the room the camera is in with a negative-density FogVolume (the ground
## fog layer, the dust layer and the volumetric haze all stop at the walls).
## Readers: AmbientBed (rain / wind heard indoors), main.gd's dust grains.

const PROBE_S := 0.2
const EASE_TAU_S := 0.35
## Enough negative density to cancel the thickest dust wall (~0.1 /m).
const CLEAR_DENSITY := -40.0
## The clearing box is grown into the walls so fog does not hang at the edges.
const BOX_PAD_M := 0.3

var _acc := 0.0
var _raw := {"covered": 0.0, "enclosed": 0.0, "source": "", "box": {}}
var _covered := 0.0
var _enclosed := 0.0
var _clear: FogVolume
var _clear_mat: FogMaterial
## Tests: force an answer instead of probing (keys covered / enclosed / box).
var override := {}


static func find(from: Node) -> ShelterFx:
	if from == null or not from.is_inside_tree():
		return null
	var n := from.get_tree().get_first_node_in_group("shelter_fx")
	return n as ShelterFx


func _ready() -> void:
	add_to_group("shelter_fx")
	_clear = FogVolume.new()
	_clear.name = "IndoorClear"
	_clear.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
	_clear.top_level = true
	_clear.visible = false
	_clear_mat = FogMaterial.new()
	_clear_mat.density = 0.0
	_clear_mat.albedo = Color.BLACK
	_clear_mat.emission = Color.BLACK
	_clear_mat.edge_fade = 0.12
	_clear.material = _clear_mat
	add_child(_clear)


func _process(delta: float) -> void:
	_acc += delta
	if _acc >= PROBE_S:
		_acc = 0.0
		_raw = _probe_now()
	var k := 1.0 - exp(-delta / EASE_TAU_S)
	_covered = lerpf(_covered, float(_raw.get("covered", 0.0)), k)
	_enclosed = lerpf(_enclosed, float(_raw.get("enclosed", 0.0)), k)
	_update_clear()


func _probe_now() -> Dictionary:
	if not override.is_empty():
		var o := override.duplicate()
		if not o.has("class"):
			o["class"] = Shelter.class_from_probe(o)
		return o
	var vp := get_viewport()
	var cam := vp.get_camera_3d() if vp != null else null
	if cam == null:
		return {"covered": 0.0, "enclosed": 0.0, "source": "", "box": {}, "class": Shelter.CLASS_OPEN}
	var exclude: Array = []
	var main := get_parent()
	var player: Node = main.get_node_or_null("Player") if main != null else null
	if player is CollisionObject3D:
		exclude.append((player as CollisionObject3D).get_rid())
	# One probe serves the sound/fog readers and the class (no second set of rays).
	var p := Shelter.probe(self, cam.global_position, exclude)
	p["class"] = str(Shelter.at_probed(self, cam.global_position, p)["class"])
	return p


func _update_clear() -> void:
	var box: Dictionary = _raw.get("box", {})
	if _enclosed < 0.05 or box.is_empty():
		if _clear.visible:
			_clear.visible = false
		return
	var size: Vector3 = box["size"]
	_clear.size = size + Vector3.ONE * (2.0 * BOX_PAD_M)
	_clear.global_transform = Transform3D(box.get("basis", Basis.IDENTITY), box["centre"])
	_clear_mat.density = CLEAR_DENSITY * _enclosed
	_clear.visible = true


## The eased shelter at the camera: {covered, enclosed, source}.
func state() -> Dictionary:
	return {"covered": _covered, "enclosed": _enclosed, "source": str(_raw.get("source", ""))}


## The protection class at the camera (open / covered / enclosed / ...) and
## its seven factors + ground_coupled, from the last probe (Shelter.protection).
## Not eased: a class is a state, not a blend. Readers that want a word for the
## player (open / covered / indoors) map this id.
func protection() -> Dictionary:
	return Shelter.protection(str(_raw.get("class", Shelter.CLASS_OPEN)))


## What passes at the camera right now (Shelter.gains of the eased state).
func gains() -> Dictionary:
	return Shelter.gains(_covered, _enclosed)


## The raw last probe (box included), for checks.
func last_probe() -> Dictionary:
	return _raw
