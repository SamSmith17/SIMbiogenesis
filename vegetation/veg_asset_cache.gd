class_name VegAssetCache
extends RefCounted

## Process-wide memo for procedurally BUILT vegetation assets (ArrayMesh /
## ShaderMaterial), keyed by content — conventionally
## "<kind>|<species>|<tier>|<hash(settings)>". Before this cache existed the
## runtimes regenerated an identical mesh + procedural FastNoise texture PER
## 256 m CHUNK PER LOD TIER: a large auto map rebuilt ~288 deciduous meshes and
## ~576 procedural textures on every load/rebuild, none shared. Sharing one
## mesh/material per distinct settings dict also collapses
## VegetationEnvironmentSync's per-material seasonal/wind uniform pushes.
##
## Trusting hash(settings) for identity matches the runtimes' own batch
## partitioning (_batch_settings_key): identical dicts share, distinct dicts
## fork. Bounded: past MAX_ENTRIES the half used longest ago goes (a Dictionary
## keeps insertion order, and a hit moves its entry to the end).
##
## A mixed wood needs about five assets per species and variant: a New England
## forest over a mapped one is some 300. At the old cap of 128, cleared whole,
## every redraw built every tree again (12 s a planted shrub).

const MAX_ENTRIES := 640

static var _cache: Dictionary = {}
static var _hits := 0
static var _misses := 0


static func fetch(key: String) -> Variant:
	var v: Variant = _cache.get(key)
	if v != null:
		_hits += 1
		_cache.erase(key)
		_cache[key] = v
	return v


static func store(key: String, asset: Variant) -> Variant:
	_misses += 1
	if _cache.size() >= MAX_ENTRIES:
		for old: Variant in _cache.keys().slice(0, MAX_ENTRIES / 2):
			_cache.erase(old)
	_cache[key] = asset
	return asset


## Call whenever a style/settings change could produce a DIFFERENT asset for
## the SAME key — i.e. anything that mutates dicts in place rather than
## producing a new settings dict (apply_vegetation_look does this).
static func clear() -> void:
	_cache.clear()


static func stats() -> Dictionary:
	return {"entries": _cache.size(), "hits": _hits, "misses": _misses}
