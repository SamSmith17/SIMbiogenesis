extends SceneTree
## Shed and clerestory roof pieces by the numbers (NOT a selftest): a house with
## a shallow bump gets a shed that carries the main slope down over it, and a
## clerestory strip stands `lift` over the slope it sits on.
##   Godot --headless --path . --script tools/diag/roof_lean_probe.gd


func _init() -> void:
	var poly := PackedVector2Array([Vector2(-6, -4), Vector2(6, -4), Vector2(6, 4), Vector2(2, 4),
		Vector2(2, 5), Vector2(-2, 5), Vector2(-2, 4), Vector2(-6, 4)])
	var roof := {"shape": "gabled", "angle_deg": 22.0, "orientation": "along", "direction_deg": NAN,
		"roof_height_m": 0.0}
	var ps := RoofPieces.auto_split(poly, roof, {"eave_m": 0.4, "pitch_deg": 22.0})
	for p: Dictionary in ps:
		print("piece ", p.get("id"), " kind ", p.get("kind"), " a ", p["a"], " b ", p["b"], " w ", p["w"],
			" follow ", p.get("follow", false), " ends ", p.get("ends"))
	ps.append({"id": "c1", "kind": "clerestory", "a": [-4.0, 2.0], "b": [4.0, 2.0], "w": [1.6, 0.0],
		"pitch": [22.0, 22.0], "eave_m": 0.2, "lift_m": 0.8})
	var m := RoofPieces.model(ps, {-1: 5.4}, 0.0)
	for z: float in [-4.0, -2.0, 0.0, 0.3, 0.5, 1.0, 1.9, 2.1, 3.0, 3.9, 4.1, 4.5, 5.0, 5.3]:
		print("x 0  z %5.2f  h %6.3f  piece %s  host %6.3f" % [z, RoofPieces.height_at(m, Vector2(0, z)),
			RoofPieces.piece_at(m, Vector2(0, z)), RoofPieces.host_height_at(m, Vector2(0, z))])
	print("x 5 z 4.5 (beside the bump) h ", RoofPieces.height_at(m, Vector2(5, 4.2)))
	var geo := RoofPieces.dormer_geometry(m)
	print("faces ", (geo["faces"] as Array).size(), " windows ", (geo["windows"] as Array).size())
	for w: Dictionary in geo["windows"]:
		print("  win at ", w["p"], " y ", w["y0"], "..", w["y1"], " u ", w["u0"], "..", w["u1"])
	print("check ", RoofPieces.check(ps, poly))
	print("creases ", RoofPieces.crease_segments(m).size())
	quit(0)
