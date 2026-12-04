class_name LinkageSeqHexes
extends Node3D
## The copies of a Linkage radial array drawn one builder each, posed from a
## LinkageDeploySequence state: where each hex is, how far open, and (being
## put together) how much of it is up. Used by a crew's deploy site
## (PalletRackBuildSite) and by the player's own Interact on a placed array
## (LinkageDeployRuntime). Its transform is the placed builder's (the
## sequence's frame is the ModelRoot's local frame).

var _nodes: Array = []
var _fold: Array = []
var _reveal: Array = []
var _fold_ms: Array = []


## One single-copy builder per hex of the plan `tl`, for the design `params`.
func setup(params: LinkageParams, tl: Dictionary) -> void:
	var one := LinkageDeploySequence.single_params(params)
	for hx in tl.get("hexes", []):
		var b := LinkageStructureBuilder.new()
		b.name = "Hex%d" % int((hx as Dictionary)["order"])
		b.centre_fixed = true
		b.set_params(one.duplicate_params())
		add_child(b)
		_nodes.append(b)
		_fold.append(b.get_fold_angle())
		_reveal.append(-1.0)
		_fold_ms.append(0)


## Pose every hex for a LinkageDeploySequence.state_at result. A heavy copy
## re-solves at most every few frames while it opens (the deploy runtime's
## rule); `land` (or a hex that is not opening) always lands its pose.
func apply(st: Dictionary, land: bool = false) -> void:
	var hs: Array = st.get("hexes", [])
	for i in mini(hs.size(), _nodes.size()):
		var n := _nodes[i] as LinkageStructureBuilder
		var h: Dictionary = hs[i]
		n.visible = bool(h["visible"])
		if not n.visible:
			continue
		n.transform = h["xf"]
		var f := float(h["fold"])
		if absf(float(_fold[i]) - f) > 1e-4:
			var gap_ms := int(minf(n.fold_cost_ms * LinkageDeployRuntime.FOLD_GAP_PER_MS,
				LinkageDeployRuntime.MAX_FOLD_GAP_S) * 1000.0) if n.fold_cost_ms > LinkageDeployRuntime.HEAVY_FOLD_MS else 0
			var landing := land or str(h["state"]) != "opening"
			if landing or Time.get_ticks_msec() - int(_fold_ms[i]) >= gap_ms:
				_fold_ms[i] = Time.get_ticks_msec()
				n.set_fold_angle(f)
				_fold[i] = f
		var r := float(h["reveal"])
		if absf(r - float(_reveal[i])) > 0.004:
			_reveal[i] = r
			if r < 0.0:
				n.set_build_progress({})
			else:
				n.set_build_progress({"beams": r, "brackets": r,
					"bolts": clampf((r - 0.3) / 0.7, 0.0, 1.0),
					"supports": clampf((r - 0.6) / 0.4, 0.0, 1.0),
					"panels": clampf((r - 0.85) / 0.15, 0.0, 1.0)})


func nodes() -> Array:
	return _nodes
