class_name SolarAccessReport
extends RefCounted

## The last finished sun and shade study of a world, kept with the world (pure):
##   solar_access.json  what the Site Report shows: totals, the spread of light,
##                      small pictures of the three maps, the sunniest places;
##   solar_access.bin   the whole map, so the dock can put it back on the ground
##                      after the world is closed and opened again.
## Both carry the same `id`; a map whose id is not the report's is not used.
## No place on Earth is in either of them.

const KIND := "solar_access"
const VERSION := 1
const THUMB_PX := 320
## Packed map: no study is bigger than this, so a file that says so is not ours.
const RAW_MAX := SolarAccessPlan.GRID_MAX * SolarAccessPlan.GRID_MAX * 16 + 4000000
const COMPASS := ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]
const LAYER_WORDS := {"energy": "Sunlight", "hours": "Hours of sun", "access": "Share of open light"}
const LAYER_UNITS := {"energy": "kWh/m² a day", "hours": "h a day", "access": "%"}


## Where this world keeps it. `view` = the SystemGraphView, which knows the map.
static func path_for_view(view: Node, ext: String) -> String:
	if view == null or not view.has_method("_resolve_map_graph_key"):
		return ""
	var key := str(view.call("_resolve_map_graph_key"))
	return "" if key.is_empty() else WorldPaths.keyed_file(KIND, key.trim_prefix("map_"), ext)


# --------------------------------------------------------------------------
# The report
# --------------------------------------------------------------------------

## Call on a worker (a few tenths of a second). `patch` = {w, d, where}, what
## the places were looked for with.
static func make(r: SolarAccessResult, places: Array, patch: Dictionary, ramp: String) -> Dictionary:
	var maps := {}
	var tops := {}
	for l in SolarAccessResult.LAYERS:
		maps[l] = Marshalls.raw_to_base64(thumb(r, l).save_png_to_buffer())
		tops[l] = r.top_of(l)
	var now := Time.get_unix_time_from_system()
	var groups: Array = r.plan.get("groups", [])
	return {"v": VERSION, "id": "%d_%d" % [int(now), Time.get_ticks_usec()], "made_unix": int(now),
		"opts": r.opts.duplicate(), "first_day": groups[0] if not groups.is_empty() else [1, 1, 1],
		"real_share": float(r.plan.get("real_share", 0.0)), "points_a_side": r.n, "spacing_m": r.cell,
		"stats": r.stats.duplicate(true), "maps": maps, "tops": tops, "ramp": ramp,
		"places": places.duplicate(true), "patch": patch.duplicate()}


## One layer small: grey = share of the colours' hot end, alpha 0 = not measured.
static func thumb(r: SolarAccessResult, layer: String) -> Image:
	var px := mini(r.n, THUMB_PX)
	var bytes := PackedByteArray()
	bytes.resize(px * px * 2)
	var top := r.top_of(layer)
	var off: int = [0, 2, 1][SolarAccessResult.LAYERS.find(layer)]
	var per := float(r.n) / float(px)
	for y in px:
		for x in px:
			var s := 0.0
			var k := 0
			for q in 4:
				var c := mini(int((float(x) + 0.25 + 0.5 * float(q & 1)) * per), r.n - 1)
				var w := mini(int((float(y) + 0.25 + 0.5 * float(q >> 1)) * per), r.n - 1)
				var i := (w * r.n + c) * 4
				if r.data[i] >= 0.0:
					s += r.data[i + off]
					k += 1
			if k > 0:
				var b := (y * px + x) * 2
				bytes[b] = clampi(roundi(s / float(k) / top * 255.0), 0, 255)
				bytes[b + 1] = 255
	return Image.create_from_data(px, px, false, Image.FORMAT_LA8, bytes)


## A small map in the study's colours, null = none kept.
static func map_texture(rep: Dictionary, layer: String) -> ImageTexture:
	var maps: Variant = rep.get("maps", {})
	if not (maps is Dictionary) or not maps.has(layer):
		return null
	var im := Image.new()
	if im.load_png_from_buffer(Marshalls.base64_to_raw(str(maps[layer]))) != OK:
		return null
	im.convert(Image.FORMAT_LA8)
	var src := im.get_data()
	var lut := PackedInt32Array()
	for i in 256:
		lut.append(SolarAccessResult.ramp_color(str(rep.get("ramp", "heat")), float(i) / 255.0).to_abgr32())
	var out := PackedByteArray()
	out.resize(src.size() * 2)
	for i in src.size() / 2:
		if src[i * 2 + 1] > 0:
			out.encode_u32(i * 4, lut[src[i * 2]] & 0xffffffff)
	return ImageTexture.create_from_image(Image.create_from_data(im.get_width(), im.get_height(), false, Image.FORMAT_RGBA8, out))


# --------------------------------------------------------------------------
# Words (the dock and the Site Report say the same)
# --------------------------------------------------------------------------

static func period_words(opts: Dictionary, first_day: Array) -> String:
	match str(opts.get("period", "year")):
		"year":
			return I18n.t("the whole year")
		"month":
			return I18n.t(SolarAccessPlan.MONTHS[clampi(int(opts["month"]), 1, 12) - 1])
		"day":
			return "%d %s" % [int(first_day[1]), I18n.t(SolarAccessPlan.MONTHS[clampi(int(first_day[0]), 1, 12) - 1])]
	return I18n.t(str(opts["period"]))


## What the light was worked out from, and what was left out.
static func facts(opts: Dictionary, real: float) -> String:
	var out: Array = []
	if not opts["clouds"]:
		out.append(I18n.t("A clear sky every day."))
	elif real > 0.95:
		out.append(I18n.t("Weather: this place's hourly record."))
	elif real > 0.02:
		out.append(I18n.f("Weather: recorded for {share} of the hours, a clear sky for the rest.", {"share": UiText.pct(real)}))
	else:
		out.append(I18n.t("No weather record was loaded, so this is a clear sky every day."))
	var left: Array = []
	for k in [["buildings", "buildings"], ["trees", "trees"], ["structures", "structures"], ["terrain", "hills"]]:
		if not opts[k[0]]:
			left.append(I18n.t(k[1]))
	if not left.is_empty():
		out.append(I18n.f("Not counted as shade: {things}.", {"things": ", ".join(left)}))
	return " ".join(out)


static func place_words(p: Dictionary) -> String:
	var w: Array = []
	w.append(I18n.f("{h} m up", {"h": "%.1f" % p["over_m"]}) if p["on_top"] else I18n.t("On the ground"))
	if float(p["slope_deg"]) < 3.0:
		w.append(I18n.t("level"))
	else:
		w.append(I18n.f("faces {way}, {deg}° slope", {"way": I18n.t(COMPASS[roundi(float(p["bearing"]) / 45.0) % 8]),
			"deg": str(roundi(p["slope_deg"]))}))
	w.append(I18n.f("{h} h of sun", {"h": "%.1f" % p["hours"]}))
	return ", ".join(w)


# --------------------------------------------------------------------------
# Files
# --------------------------------------------------------------------------

static func write(path: String, rep: Dictionary) -> bool:
	return _put(path, JSON.stringify(rep).to_utf8_buffer())


## The kept report, {} = none (or not one).
static func read(path: String) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		return {}
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (d is Dictionary) or int(d.get("v", 0)) != VERSION:
		return {}
	for k in ["opts", "stats", "maps", "tops", "patch"]:
		if not (d.get(k) is Dictionary):
			return {}
	if not (d.get("places") is Array) or not (d.get("first_day") is Array) or (d["first_day"] as Array).size() < 2:
		return {}
	for k in ["open_level", "mean", "sunny_share", "shaded_share"]:
		if not (d["stats"] as Dictionary).has(k):
			return {}
	# Numbers come back from JSON as floats; the options know their own kinds.
	d["opts"] = SolarAccessPlan.resolve(d["opts"])
	return d


## The whole map, packed. Call on a worker.
static func write_map(path: String, r: SolarAccessResult, id: String) -> bool:
	var raw := var_to_bytes({"id": id, "n": r.n, "cell": r.cell, "centre": r.centre, "opts": r.opts, "plan": r.plan,
		"data": r.data, "ground": r.ground, "blocked": r.blocked, "ground_n": r.ground_n, "stats": r.stats,
		"receiver": r.receiver})
	var head := PackedByteArray()
	head.resize(12)
	head.encode_u32(0, VERSION)
	head.encode_u64(4, raw.size())
	head.append_array(raw.compress(FileAccess.COMPRESSION_ZSTD))
	return _put(path, head)


## The map that belongs to report `id`, null = not there or damaged.
static func read_map(path: String, id: String) -> SolarAccessResult:
	if path.is_empty() or not FileAccess.file_exists(path):
		return null
	var f := FileAccess.get_file_as_bytes(path)
	if f.size() < 16 or f.decode_u32(0) != VERSION:
		return null
	var size := f.decode_u64(4)
	if size <= 0 or size > RAW_MAX:
		return null
	var raw := f.slice(12).decompress(size, FileAccess.COMPRESSION_ZSTD)
	if raw.size() != size:
		return null
	var v: Variant = bytes_to_var(raw)
	if not (v is Dictionary):
		return null
	var d: Dictionary = v
	if str(d.get("id", "")) != id or not (d.get("data") is PackedFloat32Array) or not (d.get("ground") is PackedFloat32Array) \
			or not (d.get("blocked") is PackedByteArray) or not (d.get("centre") is Vector3) or not (d.get("opts") is Dictionary) \
			or not (d.get("plan") is Dictionary) or not (d.get("stats") is Dictionary):
		return null
	var groups: Variant = d["plan"].get("groups")
	if not (groups is Array) or groups.is_empty() or not (groups[0] is Array):
		return null
	var r := SolarAccessResult.new()
	r.n = int(d.get("n", 0))
	r.cell = float(d.get("cell", 0.0))
	r.ground_n = int(d.get("ground_n", 0))
	r.data = d["data"]
	r.ground = d["ground"]
	r.blocked = d["blocked"]
	if r.n < 3 or r.n > SolarAccessPlan.GRID_MAX or r.cell <= 0.0 or r.data.size() != r.n * r.n * 4 \
			or r.ground.size() != r.ground_n * r.ground_n:
		return null
	r.centre = d["centre"]
	r.opts = SolarAccessPlan.resolve(d["opts"])
	r.plan = d["plan"]
	r.stats = d["stats"]
	r.receiver = d.get("receiver", Vector3.ZERO)
	return r


## Beside it first, then in its place: a crash half way leaves the old one.
static func _put(path: String, bytes: PackedByteArray) -> bool:
	if path.is_empty():
		return false
	var f := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(bytes)
	var ok := f.get_error() == OK
	f.close()
	return ok and DirAccess.rename_absolute(path + ".tmp", path) == OK
