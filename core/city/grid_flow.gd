class_name GridFlow
extends RefCounted
## Which way power runs along a town's wires (F-058 slice 6, pure): out from where each
## feeder is fed. `orient` gives every pole its metres of wire from there and every span
## the way it is walked, so pulses drawn on the wires all run outward.

## Transmission lines are numbered from here, town feeders from 1 (0 = none known).
const LINE_BASE := 2048
const TEX_W := 256
const TEX_H := 16


## `nodes` [{pos, feeder}], `spans` [{a, b}] (node numbers). Writes nodes' "along" (m from
## the feed) and spans' "s0" (m at end a) and "dir" (+1 = a to b, -1 = b to a).
## `source`: where the grid comes from, Vector2.INF when nobody knows.
static func orient(nodes: Array, spans: Array, source: Vector2) -> void:
	var links: Array = []
	for n: Dictionary in nodes:
		links.append(PackedInt32Array())
		n["along"] = -1.0
	for si in spans.size():
		for e: String in ["a", "b"]:
			var l: PackedInt32Array = links[int(spans[si][e])]
			l.append(si)
			links[int(spans[si][e])] = l
	var first := {}   # {feeder: the node it is fed at}
	for i in nodes.size():
		var f := int(nodes[i]["feeder"])
		if (links[i] as PackedInt32Array).is_empty():
			nodes[i]["along"] = 0.0
			continue
		if not first.has(f) or _rank(nodes[i], links[i], source) < _rank(nodes[first[f]], links[first[f]], source):
			first[f] = i
	for f: int in first:
		_walk(nodes, spans, links, first[f])
	for i in nodes.size():   # a feeder number shared by two pieces: the second from its first node
		if float(nodes[i]["along"]) < 0.0:
			_walk(nodes, spans, links, i)
	for s: Dictionary in spans:
		var sa := float(nodes[s["a"]]["along"])
		var sb := float(nodes[s["b"]]["along"])
		s["s0"] = sa
		s["dir"] = 1.0 if sb >= sa else -1.0


## Fed at the end nearest the source; with no source, at an end of the line.
static func _rank(n: Dictionary, links: PackedInt32Array, source: Vector2) -> float:
	var p: Vector2 = n["pos"]
	if source.is_finite():
		return p.distance_squared_to(source)
	return (0.0 if links.size() == 1 else 1e9) + p.x + p.y * 1e-3


## Shortest way along the wires, a heap being overkill for a few hundred poles a feeder.
static func _walk(nodes: Array, spans: Array, links: Array, from: int) -> void:
	nodes[from]["along"] = 0.0
	var ring := PackedInt32Array([from])
	while not ring.is_empty():
		var next := PackedInt32Array()
		for i in ring:
			var at := float(nodes[i]["along"])
			for si in links[i] as PackedInt32Array:
				var s: Dictionary = spans[si]
				var j := int(s["b"]) if int(s["a"]) == i else int(s["a"])
				var d := at + (nodes[i]["pos"] as Vector2).distance_to(nodes[j]["pos"])
				if float(nodes[j]["along"]) < 0.0 or d < float(nodes[j]["along"]) - 0.01:
					nodes[j]["along"] = d
					next.append(j)
		ring = next


## The picture every wire, lamp and pole reads: R = has power, G = how loaded (0..1).
static func image(feeders: Dictionary) -> Image:
	var data := PackedByteArray()
	data.resize(TEX_W * TEX_H * 2)
	for i in TEX_W * TEX_H:
		data[i * 2] = 255
	for f: int in feeders:
		if f < 0 or f >= TEX_W * TEX_H:
			continue
		data[f * 2] = 255 if bool(feeders[f].get("on", true)) else 0
		data[f * 2 + 1] = clampi(roundi(float(feeders[f].get("load", 0.0)) * 255.0), 0, 255)
	return Image.create_from_data(TEX_W, TEX_H, false, Image.FORMAT_RG8, data)
