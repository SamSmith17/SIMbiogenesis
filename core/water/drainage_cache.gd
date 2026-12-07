class_name DrainageCache
extends RefCounted

## The drainage analysis (FlowRouting.analyze: flood, D8, accumulation) is 3-5 s
## of worker time on every load, and the same ground gives the same grid. This
## keeps the result on disk, keyed on EVERYTHING the analysis reads, the way the
## channel tiles are kept. Pure statics; nothing here touches the scene tree, so
## the worker thread does all of it: hashing the inputs, reading, checking,
## writing.
##
## File: user://terrain_cache/drainage/dr_v<VERSION>_<lat>_<lon>_<key>.bin
##   "SMDR" | version u32 | key (32 ascii) | raw size u32 | md5 of raw (16)
##   | zstd(var_to_bytes({n, cell_m, half_m, filled, recv, acc, order}))
## The rank array is not stored (StreamRunoff.order_rank rebuilds it in ms).
##
## Bump VERSION when anything the analysis reads changes in a way the key does
## not see (the flood, the burn, the sampler's own height rule).

const VERSION := 1
const MAGIC := "SMDR"
const KEY_LEN := 32
const KEEP := 3
const DEFAULT_DIR := "user://terrain_cache/drainage"
## Never read back anything bigger than this once expanded (a damaged header).
const MAX_RAW_BYTES := 96 * 1024 * 1024

## A test points the cache at a temp folder.
static var dir_override := ""


static func dir() -> String:
	return dir_override if not dir_override.is_empty() else DEFAULT_DIR


## "48p4321_n122p1234": the site as it appears in every file name here.
static func site_token(lat: float, lon: float) -> String:
	return "%s_%s" % [CoordToken.token(lat), CoordToken.token(lon)]


static func file_name(token: String, key: String) -> String:
	return "dr_v%d_%s_%s.bin" % [VERSION, token, key]


static func path_for(token: String, key: String, folder: String = "") -> String:
	return "%s/%s" % [folder if not folder.is_empty() else dir(), file_name(token, key)]


# ---------------------------------------------------------------------------
# The key
# ---------------------------------------------------------------------------

## A hash of every input of FlowRouting.analyze for this job: the sampler's
## grids and scalars, the structure openings, each tile layer's data (tiles in
## sorted order), the burn lines, the half extent and the cell size. "" when the
## sampler is a function (no grids to hash): never cached.
static func key_for(sampler: WaterGroundSampler, half_m: float, cell_m: float, lines: Array) -> String:
	if sampler == null or sampler.height_fn.is_valid():
		return ""
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	_feed_scalars(ctx, "head", [VERSION, half_m, cell_m, FlowRouting.BURN_M, FlowRouting.EPS_M,
		FlowRouting.MAX_N])
	_feed_f32(ctx, "coarse", sampler.coarse)
	_feed_scalars(ctx, "coarse_s", [sampler.coarse_res, sampler.coarse_extent_m, sampler.center_elev])
	_feed_f32(ctx, "detail", sampler.detail)
	_feed_scalars(ctx, "detail_s", [sampler.detail_cols, sampler.detail_rows, sampler.detail_extent_m])
	_feed_f32(ctx, "fallback", sampler.fallback)
	_feed_scalars(ctx, "flat", [sampler.flat_y, sampler.patch_half_m])
	_feed_variant(ctx, "roofs", sampler.roofs)
	_feed_scalars(ctx, "layers", [sampler.layers.size()])
	for l_v in sampler.layers:
		var l := l_v as TerrainEditTiles
		if l == null:
			_feed_scalars(ctx, "layer_null", [0])
			continue
		_feed_scalars(ctx, "layer", [l.cell_m, l.tile_cells])
		var keys: Array = l.active_tiles()
		keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			return a.x < b.x or (a.x == b.x and a.y < b.y))
		_feed_scalars(ctx, "tiles", [keys.size()])
		for k_v in keys:
			var k: Vector2i = k_v
			_feed_scalars(ctx, "tile", [k.x, k.y])
			_feed_f32(ctx, "t", l.tile_data(k))
	_feed_scalars(ctx, "lines", [lines.size()])
	for ln_v in lines:
		if ln_v is PackedVector2Array:
			var ln: PackedVector2Array = ln_v
			ctx.update(("line:%d;" % ln.size()).to_utf8_buffer())
			ctx.update(ln.to_byte_array())
		else:
			ctx.update("line:none;".to_utf8_buffer())
	return ctx.finish().hex_encode().substr(0, KEY_LEN)


static func _feed_scalars(ctx: HashingContext, tag: String, values: Array) -> void:
	ctx.update(("%s:" % tag).to_utf8_buffer())
	ctx.update(var_to_bytes(values))


static func _feed_f32(ctx: HashingContext, tag: String, a: PackedFloat32Array) -> void:
	ctx.update(("%s:%d;" % [tag, a.size()]).to_utf8_buffer())
	if a.size() > 0:
		ctx.update(a.to_byte_array())


## Any Variant as bytes that do not depend on Dictionary insertion order.
static func _feed_variant(ctx: HashingContext, tag: String, v: Variant) -> void:
	ctx.update(("%s:" % tag).to_utf8_buffer())
	_feed_value(ctx, v)


static func _feed_value(ctx: HashingContext, v: Variant) -> void:
	if v is Dictionary:
		var d: Dictionary = v
		var keys: Array = d.keys()
		keys.sort_custom(func(a: Variant, b: Variant) -> bool: return str(a) < str(b))
		ctx.update(("{%d" % keys.size()).to_utf8_buffer())
		for k in keys:
			ctx.update(("k:%s=" % str(k)).to_utf8_buffer())
			_feed_value(ctx, d[k])
		ctx.update("}".to_utf8_buffer())
	elif v is Array:
		var a: Array = v
		ctx.update(("[%d" % a.size()).to_utf8_buffer())
		for x in a:
			_feed_value(ctx, x)
		ctx.update("]".to_utf8_buffer())
	elif v is PackedVector2Array:
		ctx.update(("v2:%d;" % (v as PackedVector2Array).size()).to_utf8_buffer())
		ctx.update((v as PackedVector2Array).to_byte_array())
	elif v is PackedFloat32Array:
		_feed_f32(ctx, "f32", v)
	else:
		ctx.update(var_to_bytes(v))


# ---------------------------------------------------------------------------
# The file
# ---------------------------------------------------------------------------

## The grid as file bytes.
static func encode(key: String, grid: Dictionary) -> PackedByteArray:
	var body := {"n": int(grid["n"]), "cell_m": float(grid["cell_m"]), "half_m": float(grid["half_m"]),
		"filled": grid["filled"], "recv": grid["recv"], "acc": grid["acc"], "order": grid["order"]}
	var raw := var_to_bytes(body)
	var comp := raw.compress(FileAccess.COMPRESSION_ZSTD)
	var md5 := HashingContext.new()
	md5.start(HashingContext.HASH_MD5)
	md5.update(raw)
	var sp := StreamPeerBuffer.new()
	sp.put_data(MAGIC.to_ascii_buffer())
	sp.put_u32(VERSION)
	sp.put_data(key.to_ascii_buffer())
	sp.put_u32(raw.size())
	sp.put_data(md5.finish())
	sp.put_data(comp)
	return sp.data_array


## The grid in file bytes for `key`, or {} for anything wrong with them: a
## different file, key or version, a bad size, a damaged payload.
static func decode(bytes: PackedByteArray, key: String) -> Dictionary:
	var head_len := 4 + 4 + KEY_LEN + 4 + 16
	if key.length() != KEY_LEN or bytes.size() <= head_len:
		return {}
	var sp := StreamPeerBuffer.new()
	sp.data_array = bytes
	if sp.get_data(4)[1].get_string_from_ascii() != MAGIC:
		return {}
	if sp.get_u32() != VERSION:
		return {}
	if (sp.get_data(KEY_LEN)[1] as PackedByteArray).get_string_from_ascii() != key:
		return {}
	var raw_size := sp.get_u32()
	if raw_size <= 0 or raw_size > MAX_RAW_BYTES:
		return {}
	var md5: PackedByteArray = sp.get_data(16)[1]
	var comp := bytes.slice(head_len)
	var raw := comp.decompress(raw_size, FileAccess.COMPRESSION_ZSTD)
	if raw.size() != raw_size:
		return {}
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_MD5)
	hc.update(raw)
	if hc.finish() != md5:
		return {}
	var v: Variant = bytes_to_var(raw)
	if not (v is Dictionary):
		return {}
	var d: Dictionary = v
	if not _grid_ok(d):
		return {}
	return d


## The sizes a grid must have; a file that fails this is not used.
static func _grid_ok(d: Dictionary) -> bool:
	for k in ["n", "cell_m", "half_m", "filled", "recv", "acc", "order"]:
		if not d.has(k):
			return false
	if not (d["n"] is int) or not (d["filled"] is PackedFloat32Array) \
			or not (d["recv"] is PackedInt32Array) or not (d["acc"] is PackedFloat32Array) \
			or not (d["order"] is PackedInt32Array):
		return false
	var n := int(d["n"])
	if n < 3 or n > FlowRouting.MAX_N:
		return false
	var cells := n * n
	if (d["filled"] as PackedFloat32Array).size() != cells or (d["recv"] as PackedInt32Array).size() != cells \
			or (d["acc"] as PackedFloat32Array).size() != cells:
		return false
	var order: PackedInt32Array = d["order"]
	if order.size() <= 0 or order.size() > cells:
		return false
	return float(d["cell_m"]) > 0.0 and float(d["half_m"]) > 0.0


## Read the cached grid for a site and key. {} when there is none or it is bad.
static func read(token: String, key: String, folder: String = "") -> Dictionary:
	if key.is_empty():
		return {}
	var path := path_for(token, key, folder)
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var bytes := f.get_buffer(f.get_length())
	f.close()
	var grid := decode(bytes, key)
	if grid.is_empty():
		return {}
	grid["rank"] = StreamRunoff.order_rank(grid["order"])
	return grid


## Write the grid under a temp name and rename it into place, then keep only
## this site's newest KEEP files. True when the file is there.
static func write(token: String, key: String, grid: Dictionary, folder: String = "") -> bool:
	if key.is_empty():
		return false
	var d := folder if not folder.is_empty() else dir()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(d))
	var path := path_for(token, key, folder)
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(encode(key, grid))
	f.close()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path)) != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return false
	prune(token, key, KEEP, folder)
	return true


## This site's files: [{name, path, time}], newest first. Other sites' files
## (any token that is not exactly this one) are never listed.
static func site_files(token: String, folder: String = "") -> Array:
	var out: Array = []
	var d := folder if not folder.is_empty() else dir()
	var da := DirAccess.open(d)
	if da == null:
		return out
	var re := RegEx.new()
	re.compile("^dr_v\\d+_%s_[0-9a-f]{%d}\\.bin(\\.tmp)?$" % [token, KEY_LEN])
	da.list_dir_begin()
	var fn := da.get_next()
	while fn != "":
		if not da.current_is_dir() and re.search(fn) != null:
			var p := "%s/%s" % [d, fn]
			out.append({"name": fn, "path": p, "time": FileAccess.get_modified_time(p)})
		fn = da.get_next()
	da.list_dir_end()
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["time"]) != int(b["time"]):
			return int(a["time"]) > int(b["time"])
		return str(a["name"]) > str(b["name"]))
	return out


## Keep `keep` files of this site: `newest_key`'s file first, then the newest by
## time; leftover temp files go too. Returns how many were deleted.
static func prune(token: String, newest_key: String, keep: int = KEEP, folder: String = "") -> int:
	var files := site_files(token, folder)
	var keep_names := {}
	var protect := file_name(token, newest_key)
	for f_v in files:
		if str((f_v as Dictionary)["name"]) == protect:
			keep_names[protect] = true
	for f_v in files:
		if keep_names.size() >= keep:
			break
		var nm := str((f_v as Dictionary)["name"])
		if not nm.ends_with(".tmp"):
			keep_names[nm] = true
	var removed := 0
	for f_v in files:
		var f: Dictionary = f_v
		if keep_names.has(str(f["name"])):
			continue
		if DirAccess.remove_absolute(ProjectSettings.globalize_path(str(f["path"]))) == OK:
			removed += 1
	return removed


## Delete every file of one site (the Terrain options' cache reset).
static func invalidate_site(lat: float, lon: float, folder: String = "") -> int:
	var n := 0
	for f_v in site_files(site_token(lat, lon), folder):
		if DirAccess.remove_absolute(ProjectSettings.globalize_path(str((f_v as Dictionary)["path"]))) == OK:
			n += 1
	return n
