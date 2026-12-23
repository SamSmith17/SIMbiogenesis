class_name StreetCovers
extends RefCounted

## The bed of a paved street with no kerb (F-058 phase 3b), pure and
## worker-safe: a strip of gravel as wide as the paved part, handed to the grass
## runtime as a ground cover that lies UNDER the player's own painted covers.
## It is hidden under the street itself (whose sloping edge strip is the
## shoulder you see, in the ground's own colour); what it does is keep the
## grass off the street's edges. Dirt and gravel roads get none: their edge
## blends into the ground.
## Look only.

## GroundCoverLayer.KINDS indices (the selftest checks them).
const KIND_GRAVEL := 1
const KIND_DIRT := 6
## How far past the paved edge the bed reaches (m): not at all, so it stays out of sight.
const SHOULDER_M := 0.0
## A piece is at most this long (m): the grass runtime fills pieces chunk by chunk.
const PIECE_M := 30.0
const STEP_M := 10.0
## SwardMesh.CHUNK_M and its apron (the selftest checks them).
const CHUNK_M := 48.0
const APRON_M := 2.0


## {chunk key: [{kind, poly}]} for every chain with no kerb.
static func build(net: StreetNet) -> Dictionary:
	var out := {}
	if net == null:
		return out
	for c: Dictionary in net.chains:
		if bool(c.get("dead", false)) or not c.has("hs"):
			continue
		var fwd := StreetLook.runs_with_way(net, c)
		var kerb_neg := bool(c.get("kerb_r" if fwd else "kerb_l", false))
		var kerb_pos := bool(c.get("kerb_l" if fwd else "kerb_r", false))
		if kerb_neg and kerb_pos:
			continue
		var surf := StreetLook.surface_code(c.get("tags", {}), str(c.get("cls", "")), bool(c.get("dirt", false)))
		# A dirt or gravel road's own edge already blends into the ground: no cover.
		if surf == StreetLook.SURF_DIRT or surf == StreetLook.SURF_GRAVEL:
			continue
		var kind := KIND_GRAVEL
		var half := float(c["w"]) + SHOULDER_M
		# A kerbed side gets no shoulder: there the strip ends under the road itself.
		var inside := maxf(float(c["w"]) - 0.5, 0.1)
		for piece: PackedVector2Array in pieces(c, inside if kerb_pos else half, inside if kerb_neg else half):
			_bucket(out, {"kind": kind, "poly": piece})
	return out


## The strip along a chain, `half_pos` wide to the left of the way its points run
## and `half_neg` to the right, cut into short outlines.
static func pieces(c: Dictionary, half_pos: float, half_neg: float) -> Array:
	var out: Array = []
	var s0 := float(c.get("ca", 0.0))
	var s1 := float(c["L"]) - float(c.get("cb", 0.0))
	if s1 - s0 < 0.5:
		return out
	var at := PackedFloat32Array()
	var n := maxi(1, ceili((s1 - s0) / STEP_M))
	for i in n + 1:
		at.append(lerpf(s0, s1, float(i) / float(n)))
	var cum: PackedFloat32Array = c["cum"]
	for k in range(1, cum.size() - 1):
		if cum[k] > s0 + 0.5 and cum[k] < s1 - 0.5:
			at.append(cum[k])
	at.sort()
	var left: Array = []
	var right: Array = []
	var start := s0
	for i in at.size():
		var s := at[i]
		var p := StreetNet.point_at(c, s)
		var nn := StreetNet.normal_at(c, minf(s, s1 - 0.01))
		left.append(p + nn * half_pos)
		right.append(p - nn * half_neg)
		if (s - start >= PIECE_M or i == at.size() - 1) and left.size() >= 2:
			var poly := PackedVector2Array()
			for q: Vector2 in left:
				poly.append(q)
			for j in range(right.size() - 1, -1, -1):
				poly.append(right[j])
			out.append(poly)
			left = [left[left.size() - 1]]
			right = [right[right.size() - 1]]
			start = s
	return out


static func _bucket(out: Dictionary, cv: Dictionary) -> void:
	var poly: PackedVector2Array = cv["poly"]
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	r = r.grow(APRON_M)
	for kz in range(floori(r.position.y / CHUNK_M), floori(r.end.y / CHUNK_M) + 1):
		for kx in range(floori(r.position.x / CHUNK_M), floori(r.end.x / CHUNK_M) + 1):
			var key := Vector2i(kx, kz)
			if not out.has(key):
				out[key] = []
			(out[key] as Array).append(cv)


## How many pieces a bucket table holds (a piece on a chunk edge counts once per chunk).
static func count(covers: Dictionary) -> int:
	var n := 0
	for k: Variant in covers:
		n += (covers[k] as Array).size()
	return n
