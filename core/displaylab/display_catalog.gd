class_name DisplayCatalog
extends RefCounted

## F-032 Display Lab: the default screens, projectors and reference rigs. Every
## row is `source: "estimate", verify: true` (category figures, not data
## sheets): the modal says "Estimated numbers - replace with your spec sheets".
## Follows NetCatalog (`source`, `verify` per row). Pure, autoload-free.

const NOTE := "Estimated numbers - replace with your spec sheets"


static func _panel(id: String, name: String, diag: float, res: Array, aspect: Array, nits: float,
		watts: float, standby: float, mount: String, alias: String = "") -> Dictionary:
	var spec := {
		"kind": "panel", "name": name, "preset_id": id, "res": res, "aspect": aspect,
		"panel": {"diag_in": diag, "nits": nits},
		"sheet_w": watts, "standby_w": standby, "mount": mount,
	}
	var row := {"id": id, "kind": "panel", "name": name, "group": "Screens", "source": "estimate", "verify": true, "spec": spec}
	if alias != "":
		row["alias"] = alias
	return row


static func _proj(id: String, name: String, tr: float, ov: float, lumens: float, watts: float,
		res: Array = [1920, 1080], oh: float = 0.0) -> Dictionary:
	var spec := {
		"kind": "projector", "name": name, "preset_id": id, "res": res,
		"projector": {"throw_ratio": tr, "offset_v": ov, "offset_h": oh, "lumens": lumens},
		"sheet_w": watts, "standby_w": 2.0, "mount": "stand",
	}
	return {"id": id, "kind": "projector", "name": name, "group": "Projectors", "source": "estimate", "verify": true, "spec": spec}


## Every screen and projector row.
static func all() -> Array:
	return [
		_panel("panel_7_pi", "7\" Pi touch status panel", 7.0, [800, 480], [5, 3], 400.0, 4.0, 0.3, "wall"),
		_panel("panel_24_1080", "24\" 1080p monitor", 24.0, [1920, 1080], [16, 9], 250.0, 20.0, 0.5, "stand"),
		_panel("panel_27_1440", "27\" 1440p monitor", 27.0, [2560, 1440], [16, 9], 350.0, 30.0, 0.5, "stand"),
		_panel("panel_55_4k", "55\" 4K LED TV", 55.0, [3840, 2160], [16, 9], 350.0, 80.0, 0.5, "stand", "TV (LED 55\")"),
		_panel("panel_65_4k", "65\" 4K TV", 65.0, [3840, 2160], [16, 9], 400.0, 110.0, 0.5, "stand"),
		_panel("panel_43_signage", "43\" high-brightness signage", 43.0, [1920, 1080], [16, 9], 700.0, 150.0, 1.0, "wall"),
		_panel("panel_55_outdoor", "55\" sunlight-readable outdoor", 55.0, [1920, 1080], [16, 9], 2500.0, 400.0, 2.0, "wall"),
		_proj("proj_ust_laser", "Generic UST laser", 0.25, 1.5, 2500.0, 250.0),
		_proj("proj_short_throw", "Generic short-throw projector", 0.5, 1.1, 3200.0, 300.0),
		_proj("proj_standard_lamp", "Generic standard lamp projector", 1.5, 1.0, 3500.0, 280.0),
		_proj("proj_pico_led", "Pico LED projector", 1.2, 1.0, 500.0, 45.0, [1280, 720]),
		_proj("proj_ref_030", "Reference lens (TR 0.3, no offset)", 0.3, 0.0, 2500.0, 250.0),
	]


static func row(id: String) -> Dictionary:
	for r in all():
		var d := r as Dictionary
		if str(d["id"]) == id or str(d.get("alias", "")) == id:
			return d
	return {}


## The resolved spec of a row ({} when unknown).
static func spec_of(id: String) -> Dictionary:
	var r := row(id)
	if r.is_empty():
		return {}
	return DisplaySpec.resolve(r["spec"] as Dictionary)


## Built-in rigs: {id, name, subtitle, source, verify, rig}.
static func rigs() -> Array:
	var ust := spec_of("proj_ust_laser")
	var ref := spec_of("proj_ref_030")
	var out: Array = []
	out.append({
		"id": "rig_three_laser_placeholder", "name": "Three-laser globe (placeholder)",
		"subtitle": "Placeholder until you bring the sphere diameter and your three projector sheets",
		"source": "estimate", "verify": true, "rig": DisplayRig.default_rig(),
	})
	out.append({
		"id": "rig_four_tetra", "name": "Four-projector sphere (tetrahedral)",
		"subtitle": "Four lasers at the corners of a tetrahedron, 4 radii out: covers the whole sphere",
		"source": "estimate", "verify": true,
		"rig": DisplayRig.resolve(DisplayRig.tetrahedron("Four-projector sphere (tetrahedral)", 1.0, ref, 2.0)),
	})
	out.append({
		"id": "rig_three_2r", "name": "Three on the equator, 2 radii out",
		"subtitle": "Reference rig: each sees a quarter of the sphere, the caps just touch",
		"source": "estimate", "verify": true,
		"rig": DisplayRig.resolve(DisplayRig.ring("Three on the equator, 2 radii out", 1.0, ref, 3, 0.0, 1.0)),
	})
	out.append({
		"id": "rig_three_4r", "name": "Three on the equator, 4 radii out",
		"subtitle": "Reference rig: three overlapping caps, both poles left dark",
		"source": "estimate", "verify": true,
		"rig": DisplayRig.resolve(DisplayRig.ring("Three on the equator, 4 radii out", 1.0, ref, 3, 0.0, 2.0)),
	})
	return out
