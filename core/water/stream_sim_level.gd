class_name StreamSimLevel
extends RefCounted

## How much of the stream simulation each stream gets (F-044 slice 2). Pure.
##
## "Live" is everything the network can do: rain with its travel time down each
## channel, Rain-tool storms, basins the water has to fill, erosion. It costs
## main-thread time every time the weather moves, so in normal play most streams
## run at the "mapped" level instead:
##
##   discharge at a station = base flow + C·i·A, with i the weather's rain
##   EASED over the last hour (no per-station time of concentration, no travel
##   time, no storms, no basins).
##
## The eased rain is a mean over the same rain history the live level reads, so
## it is a pure function of the clock and scrubs both ways.
##
## The world setting is "auto" (default), "mapped" or "live". Auto is mapped,
## except for the streams that are in use:
##   * everything, while a Water tool is open, the Flow view is shown or floods
##     are allowed to cut the beds;
##   * a stream a flowing Rain-tool storm reaches (all its basins too);
##   * a stream that crosses a hollow the PLAYER shaped (a bowl, a dam, a berm):
##     that stream keeps only its player-shaped basins, so the bowl fills by
##     itself while natural hollows the player never touched stay mapped.

const AUTO := "auto"
const MAPPED := "mapped"
const LIVE := "live"
const LEVELS := ["auto", "mapped", "live"]

## What one stream is simulated as (the values of a live set).
const SIM_NONE := 0      # mapped
const SIM_BASINS := 1    # live, with only the basins the player shaped
const SIM_FULL := 2      # live, everything

## The rain the mapped level reads is the mean of the last hour (h).
const MAPPED_EASE_H := 1.0
## A mapped stream's surface follows its flow only when that has moved by more
## than this share (or run dry / wet). A change is a texture write, so the step
## is small enough not to show.
const MAPPED_Q_CHANGE := 0.15
## A hollow counts as player shaped when the player's terrain edit is at least
## this big (m) somewhere from one station before it to one after it.
const PLAYER_EDIT_M := 0.1


## The level a saved setting means: anything unknown reads as "auto".
static func normalize(v: Variant) -> String:
	var s := str(v)
	return s if s in LEVELS else AUTO


static func label_of(level: String) -> String:
	match level:
		MAPPED:
			return "Simple"
		LIVE:
			return "Full"
	return "Auto"


## Which features are simulated, and how: {feature id -> SIM_BASINS | SIM_FULL};
## a feature that is not in the result is mapped.
## `ctx`: {in_use, flow_view, erosion: bool, storm_reach: {fid -> true},
## player_basin: {fid -> true}}.
static func live_set(level: String, fids: Array, ctx: Dictionary) -> Dictionary:
	var out := {}
	var lv := normalize(level)
	if lv == MAPPED:
		return out
	var all := lv == LIVE or bool(ctx.get("in_use", false)) or bool(ctx.get("flow_view", false)) \
		or bool(ctx.get("erosion", false))
	var reach: Dictionary = ctx.get("storm_reach", {})
	var player: Dictionary = ctx.get("player_basin", {})
	for fid in fids:
		if all or reach.has(fid):
			out[fid] = SIM_FULL
		elif player.has(fid):
			out[fid] = SIM_BASINS
	return out


## True when a live set keeps this basin: everything for SIM_FULL, only the
## player's for SIM_BASINS.
static func wants_basin(mode: int, player_shaped: bool) -> bool:
	if mode >= SIM_FULL:
		return true
	return mode == SIM_BASINS and player_shaped


## The clock is inside a storm's window: from its start until its water has
## had time to run down the longest channel (and an hour more).
static func storm_active(start_h: float, end_h: float, now_h: float) -> bool:
	return is_finite(now_h) and now_h >= start_h and now_h <= end_h + StreamRunoff.TC_MAX_H + 1.0


## A storm's per-station areas reach the stream when any station has some.
static func storm_reaches(areas: Variant) -> bool:
	if not (areas is PackedFloat32Array):
		return false
	for a in (areas as PackedFloat32Array):
		if a > 0.0:
			return true
	return false


## The mapped level's discharge (L/s) at a station: base flow plus the rational
## method on the catchment, at the rain eased over the last hour.
static func mapped_q_lps(base_lps: float, area_m2: float, eased_rain_mmh: float) -> float:
	return StreamHydraulics.discharge_lps(base_lps, area_m2, eased_rain_mmh)


## The eased rain (mm/h) from a rain history prefix (StreamRunoff.history_prefix).
static func eased_rain_mmh(prefix: PackedFloat32Array) -> float:
	return StreamRunoff.window_mean(prefix, MAPPED_EASE_H)


## The mapped flow along a whole feature, one value per station: `areas` is the
## catchment at each station (empty = base flow only).
static func mapped_qs(base_lps: float, areas: PackedFloat32Array, n: int,
		eased_rain_mmh_: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n)
	var na := areas.size()
	for i in n:
		out[i] = mapped_q_lps(base_lps, areas[mini(i, na - 1)] if na > 0 else 0.0, eased_rain_mmh_)
	return out


## True when a station's flow has moved far enough from what was last meshed
## (`prev` < 0 = never meshed): a wet / dry change, or `change` of the old value.
static func flow_moved(prev: float, q: float, change: float, wet_lps: float) -> bool:
	if prev < 0.0:
		return true
	if (q >= wet_lps) != (prev >= wet_lps):
		return true
	return absf(q - prev) > change * maxf(prev, 1.0)


## True when the largest player terrain edit among `deltas` (m) makes a hollow
## the player's.
static func player_shaped(deltas: PackedFloat32Array) -> bool:
	for d in deltas:
		if absf(d) >= PLAYER_EDIT_M:
			return true
	return false
