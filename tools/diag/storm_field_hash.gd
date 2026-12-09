extends SceneTree
## Prints the hash of StormEvent.field_at over a grid for every kind (storm_event_selftest pins it).
func _initialize() -> void:
	print(StormFieldHash.value())
	quit(0)
