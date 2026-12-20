class_name VegForestFloor
extends RefCounted

## The leaf litter under a forest, all year round (2026-12-19): last autumn's
## brown leaves under broadleaf trees, needles under conifers. The terrain
## shader draws it (core/terrain/forest_floor.gdshaderinc): single leaves near
## the eye, their average colour further off.
##
## Not the seasonal litter (VegLitterMask): that one is a soft autumn tint
## over the whole map for the generated forest, and nothing in summer.
##
## Style key: forest_floor_litter, 0 (off, the default) to 1.

const KEY := "forest_floor_litter"
const TEXEL_M := 2.0
const MAX_PX := 1024
const PAD_M := 12.0
const HALF_M := 1500.0
## Leaves fall and blow further than the trunk stands: radius of the litter
## under a full-size tree, m.
const BROADLEAF_R_M := 8.5
const CONIFER_R_M := 6.0


static func strength(settings: Dictionary) -> float:
	return clampf(float(settings.get(KEY, 0.0)), 0.0, 1.0)


## {tex, rect: Vector4(x0, z0, size_m, 0)}: R = broadleaf litter, G = needles.
## {} with no trees.
static func build(bulks: Array) -> Dictionary:
	var xs := PackedFloat32Array()
	var zs := PackedFloat32Array()
	var rs := PackedFloat32Array()
	var needle := PackedByteArray()
	for bulk: Variant in bulks:
		if not (bulk is Dictionary):
			continue
		for slot: Variant in (bulk as Dictionary):
			var fam := VegSpeciesCatalog.mesh_family(str(slot))
			if fam != "pine" and fam != "deciduous":
				continue
			var r0 := CONIFER_R_M if fam == "pine" else BROADLEAF_R_M
			for item: Variant in (bulk as Dictionary)[slot]:
				if not (item is Dictionary):
					continue
				var d: Dictionary = item
				var x := float(d.get("x", 0.0))
				var z := float(d.get("z", 0.0))
				if absf(x) > HALF_M or absf(z) > HALF_M:
					continue
				xs.append(x)
				zs.append(z)
				rs.append(r0 * clampf(float(d.get("scale", 1.0)), 0.4, 1.6))
				needle.append(1 if fam == "pine" else 0)
	if xs.is_empty():
		return {}
	var x0 := xs[0]
	var x1 := xs[0]
	var z0 := zs[0]
	var z1 := zs[0]
	for i in xs.size():
		x0 = minf(x0, xs[i])
		x1 = maxf(x1, xs[i])
		z0 = minf(z0, zs[i])
		z1 = maxf(z1, zs[i])
	var size_m := maxf(x1 - x0, z1 - z0) + PAD_M * 2.0
	x0 -= PAD_M
	z0 -= PAD_M
	var px := clampi(ceili(size_m / TEXEL_M), 16, MAX_PX)
	var texel := size_m / float(px)
	# What is left bare after each tree, so overlapping crowns close the floor.
	var bare := PackedFloat32Array()
	bare.resize(px * px * 2)
	bare.fill(1.0)
	for t in xs.size():
		var cx := (xs[t] - x0) / texel
		var cz := (zs[t] - z0) / texel
		var rr := maxf(rs[t] / texel, 0.75)
		var ch := int(needle[t])
		for j in range(maxi(int(cz - rr), 0), mini(int(cz + rr) + 1, px - 1) + 1):
			for i in range(maxi(int(cx - rr), 0), mini(int(cx + rr) + 1, px - 1) + 1):
				var dx := (float(i) + 0.5 - cx) / rr
				var dz := (float(j) + 0.5 - cz) / rr
				var q := dx * dx + dz * dz
				if q < 1.0:
					var k := (j * px + i) * 2 + ch
					bare[k] = bare[k] * (1.0 - 0.85 * (1.0 - q * q))
	var data := PackedByteArray()
	data.resize(px * px * 2)
	for k in bare.size():
		data[k] = int((1.0 - bare[k]) * 255.0 + 0.5)
	var img := Image.create_from_data(px, px, false, Image.FORMAT_RG8, data)
	return {"tex": ImageTexture.create_from_image(img), "rect": Vector4(x0, z0, size_m, 0.0)}
