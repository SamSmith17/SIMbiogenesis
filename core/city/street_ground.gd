class_name StreetGround
extends RefCounted

## The land the streets are laid over (F-058 phase 3a), worker-safe: plain grids
## and cloned tile layers, never a node. Base ground + the player's edits + the
## channels where they RAISE the ground (a street crosses a carved stream level,
## it does not dip into it). The city layer itself is never in here.

var sampler: WaterGroundSampler = null
var edit: TerrainEditTiles = null
var channel: TerrainEditTiles = null


static func make(s: WaterGroundSampler, edit_tiles: TerrainEditTiles, channel_tiles: TerrainEditTiles) -> StreetGround:
	var g := StreetGround.new()
	g.sampler = s
	g.edit = edit_tiles
	g.channel = channel_tiles
	return g


## A flat or shaped test ground: `fn(x, z) -> height`.
static func from_fn(fn: Callable) -> StreetGround:
	var g := StreetGround.new()
	g.sampler = WaterGroundSampler.from_fn(fn)
	return g


func base(x: float, z: float) -> float:
	return sampler.base_at(x, z)


## What the streets are measured against.
func at(x: float, z: float) -> float:
	var h := sampler.base_at(x, z)
	if edit != null:
		h += edit.sample_delta(x, z)
	if channel != null:
		h += maxf(channel.sample_delta(x, z), 0.0)
	return h


## Base + edits + channels as they are (both signs): what the ground is under the
## city layer, which the city deltas are written against.
func under(x: float, z: float) -> float:
	var h := sampler.base_at(x, z)
	if edit != null:
		h += edit.sample_delta(x, z)
	if channel != null:
		h += channel.sample_delta(x, z)
	return h


## Same at a tile sample (global indices `gi`, `gj`), read straight from the tiles.
func under_sample(gi: int, gj: int, x: float, z: float) -> float:
	var h := sampler.base_at(x, z)
	if edit != null:
		h += edit.get_delta_sample(gi, gj)
	if channel != null:
		h += channel.get_delta_sample(gi, gj)
	return h
