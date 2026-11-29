class_name ScaleFigure
extends Node3D

## The "person for scale" every designer's studio stands beside its subject: an NPC body
## (NpcSimpleFigure, the same stick figure the crowd uses) in a relaxed idle, not a
## capsule. Callers keep the capsule's contract: the node's position is the centre of a
## 1.75 m person (y 0.875 = feet on the floor), named "ScalePerson".

const HEIGHT_M := 1.75

var _figure: NpcSimpleFigure = null


static func make(seed_key: String = "scale_person", tint: Color = Color(0.45, 0.48, 0.55)) -> ScaleFigure:
	var sf := ScaleFigure.new()
	sf.name = "ScalePerson"
	sf.position = Vector3(0.0, HEIGHT_M * 0.5, 0.0)
	var fig := NpcSimpleFigure.new()
	fig.name = "Figure"
	# The figure's origin is at its feet; the wrapper's origin is the person's centre.
	fig.position = Vector3(0.0, -HEIGHT_M * 0.5, 0.0)
	# The figure is built facing +Z, like the crowd's; turn it to face the camera's usual side.
	fig.setup(seed_key, tint)
	sf.add_child(fig)
	sf._figure = fig
	return sf


func _process(delta: float) -> void:
	if _figure != null and visible:
		_figure.pose("idle", 1.0, delta)
