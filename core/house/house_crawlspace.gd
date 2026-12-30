class_name HouseCrawlspace
extends RefCounted

## A crawlspace or part basement under PART of a house, behind its foundation
## skirt: a slab, block walls, a door through the foundation, and the furnace
## with its ducts under the floor. The building spec carries it as
## `crawlspace`:
##   {on, rect [x0, z0, x1, z1] (plan metres; one side on the foundation's face),
##    height_m (slab to the underside of the floor), door [x, z] (a point on the
##    foundation line), door_w, door_h, furnace [x, z] ([] = none)}
## Plan frame: y = 0 is storey 0's floor. The ground is opened over the rect by
## a pit (`pit`, StructureEarthworks) and the shell leaves the doorway out of
## its skirt (`door_element`). Look and walk-in only: nothing in the power or
## heat model reads it.

const KEY := "crawlspace"
const CEIL_Y := -0.36            ## the underside of the floor's framing
const H_MIN := 0.9
const H_MAX := 2.8
const WALL_T := 0.15
const SLAB_T := 0.12
const EL_TYPE := "crawl"         ## the shell's element type for the doorway
const DOOR_NEAR_M := 0.6

const BLOCK := Color(0.60, 0.59, 0.56)
const SLAB := Color(0.50, 0.49, 0.47)
const JOIST := Color(0.52, 0.40, 0.27)
const SUBFLOOR := Color(0.62, 0.50, 0.34)
const DUCT := Color(0.74, 0.76, 0.78)
const FURNACE := Color(0.80, 0.80, 0.78)
const PANEL := Color(0.42, 0.44, 0.46)
const GAS := Color(0.09, 0.09, 0.09)
const DOOR := Color(0.36, 0.26, 0.17)


static func of(spec: Dictionary) -> Dictionary:
	var c: Variant = spec.get(KEY)
	if not c is Dictionary or not bool((c as Dictionary).get("on", true)):
		return {}
	var d: Dictionary = c
	var r: Variant = d.get("rect")
	if not r is Array or (r as Array).size() < 4:
		return {}
	var x0 := minf(float(r[0]), float(r[2]))
	var x1 := maxf(float(r[0]), float(r[2]))
	var z0 := minf(float(r[1]), float(r[3]))
	var z1 := maxf(float(r[1]), float(r[3]))
	if x1 - x0 < 1.5 or z1 - z0 < 1.5:
		return {}
	var out := {"rect": [x0, z0, x1, z1],
		"height_m": clampf(float(d.get("height_m", 1.8)), H_MIN, H_MAX),
		"door_w": clampf(float(d.get("door_w", 0.9)), 0.6, 1.6),
		"door_h": float(d.get("door_h", 1.7)), "door": [], "furnace": []}
	out["door_h"] = clampf(float(out["door_h"]), 0.6, float(out["height_m"]) - 0.05)
	var dv: Variant = d.get("door")
	if dv is Array and (dv as Array).size() >= 2:
		out["door"] = [float(dv[0]), float(dv[1])]
	var fv: Variant = d.get("furnace")
	if fv is Array and (fv as Array).size() >= 2:
		out["furnace"] = [clampf(float(fv[0]), x0 + 0.6, x1 - 0.6), clampf(float(fv[1]), z0 + 0.6, z1 - 0.6)]
	return out


static func floor_y(c: Dictionary) -> float:
	return CEIL_Y - float(c["height_m"])


## The opening in the ground (house frame, y from the house's seat); {} = none.
static func pit(spec: Dictionary) -> Dictionary:
	var c := of(spec)
	if c.is_empty():
		return {}
	var r: Array = c["rect"]
	var lift := HouseInteriorBuilder.house_lift_m(spec)
	return {"poly": [[r[0], r[1]], [r[2], r[1]], [r[2], r[3]], [r[0], r[3]]],
		"floor_y": lift + floor_y(c) - SLAB_T, "roof_y": lift}


## Which side of the rect the door is in: "-z" | "+z" | "-x" | "+x", "" = no door.
static func door_side(c: Dictionary) -> String:
	if (c["door"] as Array).is_empty():
		return ""
	var r: Array = c["rect"]
	var p := Vector2(float(c["door"][0]), float(c["door"][1]))
	var best := ""
	var bd := DOOR_NEAR_M
	for pair: Array in [["-z", absf(p.y - float(r[1]))], ["+z", absf(p.y - float(r[3]))],
			["-x", absf(p.x - float(r[0]))], ["+x", absf(p.x - float(r[2]))]]:
		if float(pair[1]) < bd:
			bd = float(pair[1])
			best = str(pair[0])
	return best


## The doorway as a shell element on the footprint `loop` ({} = none): a hole
## in the foundation from the slab up.
static func door_element(spec: Dictionary, loop: PackedVector2Array) -> Dictionary:
	var c := of(spec)
	if c.is_empty() or door_side(c) == "" or loop.size() < 3:
		return {}
	var p := Vector2(float(c["door"][0]), float(c["door"][1]))
	var edge := -1
	var best := DOOR_NEAR_M
	var n := loop.size()
	for i in n:
		var d := p.distance_to(Geometry2D.get_closest_point_to_segment(p, loop[i], loop[(i + 1) % n]))
		if d < best:
			best = d
			edge = i
	if edge < 0:
		return {}
	var dir := (loop[(edge + 1) % n] - loop[edge]).normalized()
	return {"type": EL_TYPE, "id": "crawl_door", "edge": edge, "u_m": (p - loop[edge]).dot(dir),
		"w_m": float(c["door_w"]), "h_m": float(c["door_h"]), "v_m": floor_y(c), "from_plan": true}


## `elements` with the doorway added (the same array when there is none).
static func with_door(spec: Dictionary, loop: PackedVector2Array, elements: Array) -> Array:
	var el := door_element(spec, loop)
	if el.is_empty():
		return elements
	var out := elements.duplicate()
	out.append(el)
	return out


## Where the branch ducts come up through the floor: [[x, z]...] (plan).
static func registers(c: Dictionary) -> Array:
	var out: Array = []
	if (c["furnace"] as Array).is_empty():
		return out
	var r: Array = c["rect"]
	var fz := float(c["furnace"][1])
	var x := float(r[0]) + 0.9
	var k := 0
	while x < float(r[2]) - 0.6 and k < 8:
		var to_z := float(r[3]) - 0.6 if k % 2 == 0 else float(r[1]) + 0.6
		if absf(to_z - fz) > 0.5:
			out.append([x, to_z])
		x += 1.6
		k += 1
	return out


static func _mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	m.roughness = 0.85
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


## The crawlspace as a node (plan frame): "CrawlSolid" (slab and walls: it
## collides), "CrawlFit" (ceiling, joists, door, furnace, ducts) and a light.
static func build(spec: Dictionary) -> Node3D:
	var c := of(spec)
	if c.is_empty():
		return null
	var r: Array = c["rect"]
	var x0 := float(r[0])
	var z0 := float(r[1])
	var x1 := float(r[2])
	var z1 := float(r[3])
	var yc := CEIL_Y
	var yf := floor_y(c)
	var side := door_side(c)
	var dw := float(c["door_w"])
	var dh := float(c["door_h"])
	var root := Node3D.new()
	root.name = "Crawlspace"
	var solid := HouseMesh.new()
	solid.box("a", Vector3((x0 + x1) * 0.5, yf - SLAB_T * 0.5, (z0 + z1) * 0.5), Vector3(x1 - x0, SLAB_T, z1 - z0), SLAB)
	# the four walls, inside the rect; the door's wall in two parts and a lintel
	for s: String in ["-z", "+z", "-x", "+x"]:
		var along_x := s.ends_with("z")
		var a0 := x0 if along_x else z0
		var a1 := x1 if along_x else z1
		var fixed := (z0 + WALL_T * 0.5 if s == "-z" else z1 - WALL_T * 0.5) if along_x \
			else (x0 + WALL_T * 0.5 if s == "-x" else x1 - WALL_T * 0.5)
		var spans: Array = [[a0, a1, yf, yc]]
		if s == side:
			var at := float(c["door"][0]) if along_x else float(c["door"][1])
			at = clampf(at, a0 + dw * 0.5 + 0.1, a1 - dw * 0.5 - 0.1)
			spans = [[a0, at - dw * 0.5, yf, yc], [at + dw * 0.5, a1, yf, yc], [at - dw * 0.5, at + dw * 0.5, yf + dh, yc]]
		for sp: Array in spans:
			var ln := float(sp[1]) - float(sp[0])
			var ht := float(sp[3]) - float(sp[2])
			if ln < 0.02 or ht < 0.02:
				continue
			var mid := (float(sp[0]) + float(sp[1])) * 0.5
			var ym := (float(sp[2]) + float(sp[3])) * 0.5
			if along_x:
				solid.box("a", Vector3(mid, ym, fixed), Vector3(ln, ht, WALL_T), BLOCK)
			else:
				solid.box("a", Vector3(fixed, ym, mid), Vector3(WALL_T, ht, ln), BLOCK)
	var sm := MeshInstance3D.new()
	sm.name = "CrawlSolid"
	sm.mesh = solid.to_mesh(["a"])
	sm.material_override = _mat()
	root.add_child(sm)

	var fit := HouseMesh.new()
	# the floor above, seen from below, and its joists
	fit.box("a", Vector3((x0 + x1) * 0.5, yc + 0.01, (z0 + z1) * 0.5), Vector3(x1 - x0, 0.02, z1 - z0), SUBFLOOR)
	var jx := x0 + 0.3
	while jx < x1 - 0.1:
		fit.bar("a", Vector3(jx, yc - 0.09, z0 + WALL_T), Vector3(jx, yc - 0.09, z1 - WALL_T), 0.045, 0.18, JOIST)
		jx += 0.6
	# the door: a frame outside the foundation and a plank leaf standing open
	if side != "":
		var along := side.ends_with("z")
		var sgn := -1.0 if side.begins_with("-") else 1.0
		var a0d := x0 if along else z0
		var a1d := x1 if along else z1
		var atd := clampf(float(c["door"][0]) if along else float(c["door"][1]), a0d + dw * 0.5 + 0.1, a1d - dw * 0.5 - 0.1)
		var face := (z0 if side == "-z" else z1) if along else (x0 if side == "-x" else x1)
		var out_n := Vector3(0.0, 0.0, sgn) if along else Vector3(sgn, 0.0, 0.0)
		var run := Vector3(1.0, 0.0, 0.0) if along else Vector3(0.0, 0.0, 1.0)
		var o := (Vector3(atd, 0.0, face) if along else Vector3(face, 0.0, atd)) + out_n * 0.04
		for e: float in [-1.0, 1.0]:
			fit.bar("a", o + run * (e * (dw * 0.5 + 0.04)) + Vector3(0, yf, 0),
				o + run * (e * (dw * 0.5 + 0.04)) + Vector3(0, yf + dh + 0.08, 0), 0.08, 0.08, DOOR.darkened(0.3))
		fit.bar("a", o + run * (-dw * 0.5 - 0.08) + Vector3(0, yf + dh + 0.04, 0),
			o + run * (dw * 0.5 + 0.08) + Vector3(0, yf + dh + 0.04, 0), 0.08, 0.08, DOOR.darkened(0.3))
		var hinge := o + run * (-dw * 0.5)
		var open := (run * -0.26 + out_n * 0.966).normalized()
		fit.bar("a", hinge + Vector3(0, yf + dh * 0.5, 0), hinge + open * dw + Vector3(0, yf + dh * 0.5, 0), 0.04, dh - 0.04, DOOR)
	# the furnace, its plenum, the trunk duct and the branches up to the floor
	if not (c["furnace"] as Array).is_empty():
		var fx := float(c["furnace"][0])
		var fz := float(c["furnace"][1])
		var fh := minf(1.1, float(c["height_m"]) - 0.5)
		fit.box("a", Vector3(fx, yf + fh * 0.5, fz), Vector3(0.56, fh, 0.74), FURNACE)
		fit.box("a", Vector3(fx, yf + fh * 0.62, fz - 0.375), Vector3(0.46, fh * 0.5, 0.02), PANEL)
		var ty := yc - 0.33
		fit.box("a", Vector3(fx, (yf + fh + ty) * 0.5, fz), Vector3(0.44, maxf(ty - yf - fh, 0.05) + 0.2, 0.5), DUCT)
		fit.bar("a", Vector3(x0 + 0.45, ty, fz), Vector3(x1 - 0.45, ty, fz), 0.42, 0.22, DUCT)
		# the return air: a second, flatter duct beside the trunk back to the furnace's foot
		fit.bar("a", Vector3(fx + 0.5, yf + 0.3, fz), Vector3(minf(fx + 2.6, x1 - 0.4), yf + 0.3, fz), 0.5, 0.25, DUCT.darkened(0.08))
		fit.bar("a", Vector3(minf(fx + 2.6, x1 - 0.4), yf + 0.3, fz), Vector3(minf(fx + 2.6, x1 - 0.4), yc, fz), 0.5, 0.25, DUCT.darkened(0.08))
		for rg: Array in registers(c):
			var rx := float(rg[0])
			var rz := float(rg[1])
			fit.bar("a", Vector3(rx, ty, fz), Vector3(rx, ty, rz), 0.16, 0.16, DUCT)
			fit.bar("a", Vector3(rx, ty, rz), Vector3(rx, yc, rz), 0.26, 0.12, DUCT)
		# the flue up through the floor, and the gas line along the slab to the nearest wall
		fit.bar("a", Vector3(fx - 0.15, yf + fh, fz + 0.2), Vector3(fx - 0.15, yc, fz + 0.2), 0.12, 0.12, PANEL.lightened(0.25))
		fit.bar("a", Vector3(fx, yf + 0.25, fz - 0.37), Vector3(fx, yf + 0.25, z0 + WALL_T), 0.03, 0.03, GAS)
	var fm := MeshInstance3D.new()
	fm.name = "CrawlFit"
	fm.mesh = fit.to_mesh(["a"])
	fm.material_override = _mat()
	fm.set_meta("skip_prop_collision", true)
	root.add_child(fm)
	var lamp := OmniLight3D.new()
	lamp.name = "CrawlLight"
	lamp.position = Vector3((x0 + x1) * 0.5, yc - 0.3, (z0 + z1) * 0.5)
	lamp.omni_range = maxf(x1 - x0, z1 - z0) * 0.8
	lamp.light_energy = 0.9
	lamp.light_color = Color(1.0, 0.9, 0.75)
	lamp.shadow_enabled = false
	lamp.distance_fade_enabled = true
	lamp.distance_fade_begin = 25.0
	lamp.distance_fade_length = 10.0
	root.add_child(lamp)
	return root
