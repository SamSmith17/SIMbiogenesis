class_name MushroomBed
extends RefCounted

## F-054 slice 12a: one mushroom bed. Straw or spent crop (kind biomass) goes in.
## A flush of fresh oyster mushrooms is held on the node, then picked into a
## Fresh Crop Store. Spent substrate leaves as compost. An unpicked flush becomes
## biomass after five days. Not a plant, no light-use efficiency, no mushroom
## mesh. The close flush is slice 12b.
##
## Pure: no Node, no autoload, no randomness (two calls with the same numbers
## match). The 21-day cycle is a label. The engine converts as biomass arrives.
## One flush (FLUSHES = 1). The five-day fall is the only clock, and it is not a
## spoilage sim for other foods.
##
## Mass: 0.70 kg fresh + 0.40 kg compost is more than 1 kg of dry substrate.
## Fresh mushrooms are mostly water taken up during the cycle. That water is not
## a stored input and not a new kind. water_kg reports it.
##
## Biological efficiency 0.70 is est, inside the 50–100 % fresh-weight band for
## oyster mushrooms on straw (Stamets, Growing Gourmet and Medicinal Mushrooms).
## Compost 0.40 per kg dry input is est. Fresh kcal is 330 per kg: USDA FoodData
## Central, oyster mushroom raw, about 33 kcal/100 g.

const SPECIES := "oyster"
const KIND_BIOMASS := "biomass"
const KIND_COMPOST := "compost"

## kg fresh mushroom per kg dry substrate (est).
const BE := 0.70
## kg spent substrate per kg dry input (est).
const COMPOST_FRAC := 0.40
## Days to a first flush. A label only; production is not delayed by this.
const CYCLE_DAYS := 21.0
## Further flushes are a later multiplier. This phase runs one.
const FLUSHES := 1.0
## Fresh oyster, kcal per kg.
const KCAL_PER_KG := 330.0
## Unharvested flush falls after this many hours (5 days).
const HOLD_H := 120.0
const EPS := 1.0e-9
const KCAL_PER_MJ := 1000.0 / 4.184


## Biomass only. Food waste is not this bed's feed.
static func accepts(kind: String) -> bool:
	return ResourceKinds.normalize_kind(kind.strip_edges()) == KIND_BIOMASS


## What `inlet_kg` of dry substrate becomes, capped by compost room.
## The whole conversion scales down together: a full compost outlet stops the
## bed (no flush, nothing consumed). Returns {ok, flush_kg, compost_kg,
## water_kg, consumed_kg}. water_kg is uptake, not a stored flow.
static func step(inlet_kg: float, compost_room_kg: float) -> Dictionary:
	var out := {"ok": false, "flush_kg": 0.0, "compost_kg": 0.0, "water_kg": 0.0,
		"consumed_kg": 0.0}
	if inlet_kg <= EPS:
		return out
	var scale := 1.0
	scale = minf(scale, maxf(compost_room_kg, 0.0) / (inlet_kg * COMPOST_FRAC))
	scale = clampf(scale, 0.0, 1.0)
	if scale <= EPS:
		return out
	var consumed := inlet_kg * scale
	var flush := consumed * BE * FLUSHES
	var compost := consumed * COMPOST_FRAC
	out["ok"] = true
	out["consumed_kg"] = consumed
	out["flush_kg"] = flush
	out["compost_kg"] = compost
	out["water_kg"] = maxf(flush + compost - consumed, 0.0)
	return out


## Move a hold into a store. Delegates to FreshCrop.credit: only kind fresh_crop
## takes any, and a full store leaves the rest held. progress 1 picks all that fits.
static func pick(held_kg: float, progress: float, headroom_kg: float, dest_kind: String) -> Dictionary:
	return FreshCrop.credit(held_kg, progress, headroom_kg, dest_kind)


## The five-day fall. ready_h is when this hold started (-1 if there is none).
## At now_h - ready_h >= HOLD_H the whole hold becomes biomass and the clock
## clears. A later delivery starts a new clock; this function does not.
## Returns {held_kg, biomass_kg, ready_h}. No food key.
static func fall(held_kg: float, ready_h: float, now_h: float) -> Dictionary:
	var held := maxf(held_kg, 0.0)
	if held <= EPS:
		return {"held_kg": 0.0, "biomass_kg": 0.0, "ready_h": -1.0}
	if ready_h < 0.0 or now_h - ready_h < HOLD_H:
		return {"held_kg": held, "biomass_kg": 0.0, "ready_h": ready_h}
	return {"held_kg": 0.0, "biomass_kg": held, "ready_h": -1.0}


## Kcal in one kg of dry biomass, from its lhv_mj_kg.
static func substrate_kcal_per_kg() -> float:
	var row: Dictionary = CompositionData.KINDS.get(KIND_BIOMASS, {})
	return float(row.get("lhv_mj_kg", 0.0)) * KCAL_PER_MJ


## Substrate level the shader's fill reads: held over capacity, 0..1.
static func fill_of(held_kg: float, capacity_kg: float) -> float:
	if capacity_kg <= EPS:
		return 0.0
	return clampf(held_kg / capacity_kg, 0.0, 1.0)


## A low box, 1.2 x 0.6 x 0.22 m, base on y = 0. UV.y runs 0 at the base to 1
## at the rim, which is what mushroom_bed.gdshader raises `fill` against.
static func mesh() -> ArrayMesh:
	var hx := 0.6
	var hz := 0.3
	var h := 0.22
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	var faces := [
		[Vector3(0, 0, 1), Vector3(-hx, 0, hz), Vector3(hx, 0, hz), Vector3(hx, h, hz), Vector3(-hx, h, hz)],
		[Vector3(0, 0, -1), Vector3(hx, 0, -hz), Vector3(-hx, 0, -hz), Vector3(-hx, h, -hz), Vector3(hx, h, -hz)],
		[Vector3(1, 0, 0), Vector3(hx, 0, hz), Vector3(hx, 0, -hz), Vector3(hx, h, -hz), Vector3(hx, h, hz)],
		[Vector3(-1, 0, 0), Vector3(-hx, 0, -hz), Vector3(-hx, 0, hz), Vector3(-hx, h, hz), Vector3(-hx, h, -hz)],
		[Vector3(0, 1, 0), Vector3(-hx, h, hz), Vector3(hx, h, hz), Vector3(hx, h, -hz), Vector3(-hx, h, -hz)],
		[Vector3(0, -1, 0), Vector3(-hx, 0, -hz), Vector3(hx, 0, -hz), Vector3(hx, 0, hz), Vector3(-hx, 0, hz)],
	]
	for fc in faces:
		var base := v.size()
		for i in 4:
			v.append(fc[i + 1])
			n.append(fc[0])
		var up: bool = (fc[0] as Vector3).y != 0.0
		var y_lo := 1.0 if up and (fc[0] as Vector3).y > 0.0 else 0.0
		uv.append_array(PackedVector2Array([Vector2(0, y_lo), Vector2(1, y_lo),
			Vector2(1, 1.0 if not up else y_lo), Vector2(0, 1.0 if not up else y_lo)]))
		idx.append_array(PackedInt32Array([base, base + 2, base + 1, base, base + 3, base + 2]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = n
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m


## The close flush hides past this many metres. Farther away only the bed's fill shows.
const CLUSTER_M := 6.0

const _CAP := Color(0.90, 0.86, 0.76)
const _GILL := Color(0.96, 0.91, 0.80)
const _STEM := Color(0.84, 0.74, 0.56)


## One oyster cluster (overlapping fans), not a mushroom per kilogram. Sits on
## the bed top. Vertex colors are the cap, the gills and the stem.
static func cluster_mesh() -> ArrayMesh:
	var v := PackedVector3Array()
	var nrm := PackedVector3Array()
	var col := PackedColorArray()
	var idx := PackedInt32Array()
	# x, z on the bed top, yaw, radius, span, stem height. One bouquet.
	# Open toward -X, where the close camera stands. Bigger shelves, not a flat scribble.
	var fans: Array = [
		[0.00, 0.00, 3.4, 0.20, 2.2, 0.11],
		[-0.08, 0.06, 2.7, 0.16, 1.9, 0.09],
		[0.10, -0.05, 4.0, 0.17, 2.0, 0.10],
		[-0.04, -0.08, 2.2, 0.14, 1.8, 0.08],
		[0.12, 0.07, 3.8, 0.13, 1.7, 0.07],
		[-0.12, 0.01, 2.9, 0.12, 1.6, 0.06],
	]
	for f in fans:
		_oyster(v, nrm, col, idx, Vector3(float(f[0]), 0.22, float(f[1])),
			float(f[2]), float(f[3]), float(f[4]), float(f[5]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = nrm
	arrays[Mesh.ARRAY_COLOR] = col
	arrays[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m


static func _tri(v: PackedVector3Array, nrm: PackedVector3Array, col: PackedColorArray,
		idx: PackedInt32Array, a: Vector3, b: Vector3, c: Vector3, normal: Vector3, color: Color) -> void:
	var base := v.size()
	v.append(a)
	v.append(b)
	v.append(c)
	for _i in 3:
		nrm.append(normal)
		col.append(color)
	idx.append_array(PackedInt32Array([base, base + 1, base + 2]))


## One fan: a short stem and a shelf cap, top and gill side.
static func _oyster(v: PackedVector3Array, nrm: PackedVector3Array, col: PackedColorArray,
		idx: PackedInt32Array, origin: Vector3, yaw: float, radius: float, span: float, lift: float) -> void:
	var stem_top := origin + Vector3(sin(yaw) * 0.025, lift, cos(yaw) * 0.025)
	var side := Vector3(cos(yaw), 0.0, -sin(yaw)) * 0.012
	var sn := Vector3(cos(yaw), 0.2, -sin(yaw)).normalized()
	_tri(v, nrm, col, idx, origin - side, origin + side, stem_top, sn, _STEM)
	_tri(v, nrm, col, idx, origin + side, origin - side, stem_top, -sn, _STEM)
	var center := stem_top + Vector3(0.0, 0.012, 0.0)
	var n_rim := 7
	var rim: Array = []
	for i in n_rim:
		var t := -span * 0.5 + span * float(i) / float(n_rim - 1)
		var dir := Vector3(sin(yaw + t), 0.0, cos(yaw + t))
		var droop := 0.012 * (1.0 - cos(t))
		rim.append(center + dir * radius + Vector3(0.0, -droop, 0.0))
	var under := Vector3(0.0, -0.008, 0.0)
	for i in n_rim - 1:
		_tri(v, nrm, col, idx, center, rim[i], rim[i + 1], Vector3.UP, _CAP)
		_tri(v, nrm, col, idx, center + under, rim[i + 1] + under, rim[i] + under, Vector3.DOWN, _GILL)


## The bed box plus one flush cluster. `fill` is the substrate uniform. The
## cluster is drawn only while `flush_kg` > 0, and only inside CLUSTER_M.
static func attach(parent: Node3D, fill: float, flush_kg: float) -> Node3D:
	var root := Node3D.new()
	root.name = "MushroomBed"
	parent.add_child(root)
	var bed := MeshInstance3D.new()
	bed.name = "Bed"
	bed.mesh = mesh()
	var mat := ShaderMaterial.new()
	mat.shader = load("res://core/food/mushroom_bed.gdshader")
	mat.set_shader_parameter("fill", clampf(fill, 0.0, 1.0))
	bed.material_override = mat
	root.add_child(bed)
	var flush := MeshInstance3D.new()
	flush.name = "Flush"
	flush.mesh = cluster_mesh()
	var skin := StandardMaterial3D.new()
	skin.vertex_color_use_as_albedo = true
	skin.roughness = 0.72
	skin.cull_mode = BaseMaterial3D.CULL_DISABLED
	skin.emission_enabled = true
	skin.emission = Color(0.45, 0.40, 0.30)
	skin.emission_energy_multiplier = 0.22
	flush.material_override = skin
	flush.visibility_range_end = CLUSTER_M
	flush.visibility_range_end_margin = 1.0
	flush.visible = flush_kg > EPS
	flush.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(flush)
	return root
