class_name NpcBurnout
extends RefCounted

## How worn down a person looks (F-041 P17a): fine, tired, angry or burnt
## out. Pure and DISPLAY ONLY: it changes how a body is drawn (the sad idle and
## walk, a slower or harder gait), never what anyone does, where they go or
## how fast they travel, so the light / full tier equivalence and the spacing
## pins are untouched.
##
## Both tiers feed it the same three things: morale (0..1), the sleep need
## (0..1) and whether any CRITICAL need is blocked. A band gets worse at once
## and better only once its inputs clear the edge by a margin, so a person
## hovering on a line does not flicker between gaits.

enum Band { OK, TIRED, ANGRY, BURNT }
const NAMES := ["ok", "tired", "angry", "burnt"]
const LABELS := ["Fine", "Tired", "Angry", "Burnt out"]

## The edges, on NpcMorale's scale: burnt out is the walking-out band
## (FUCK THIS!!!, under the quit threshold); angry is "Fuck You", or "Fuck It"
## with a need nobody can meet; tired is "Fuck Me", or just short of sleep.
const BURNT_BELOW := 0.12          # NpcMorale.QUIT_THRESHOLD
const ANGRY_BELOW := 0.30
const ANGRY_BLOCKED_BELOW := 0.50
const TIRED_BELOW := 0.50
const SLEEPY_AT := 0.85
## How far the inputs must come back before a band lifts.
const MORALE_HYST := 0.05
const SLEEP_HYST := 0.10

## The display gait per band (multiplies a walk's cadence; travel speed is
## unchanged): tired and burnt drag, angry stomps. Mirrored in
## crowd_figure.gdshader (BURN_GAIT_*): the selftest parses them.
const GAIT := [1.0, 0.82, 1.08, 0.68]

## The crowd slot carries the band in its seed channel: origin.y = seed +
## SEED_STRIDE * band, seed in [0, 1]. The shaders take it back with floor().
const SEED_STRIDE := 2.0


## The band for these inputs, with no history.
static func band_at(morale: float, sleep: float, blocked: bool) -> int:
	if morale < BURNT_BELOW:
		return Band.BURNT
	if morale < ANGRY_BELOW or (blocked and morale < ANGRY_BLOCKED_BELOW):
		return Band.ANGRY
	if morale < TIRED_BELOW or sleep >= SLEEPY_AT:
		return Band.TIRED
	return Band.OK


## The band, given the one shown before (-1 = none): worse at once, better
## only when the band of slightly worse inputs is better too.
static func band(morale: float, sleep: float, blocked: bool, prev: int = -1) -> int:
	var now := band_at(morale, sleep, blocked)
	if prev < 0 or now >= prev:
		return now
	var held := band_at(morale - MORALE_HYST, sleep + SLEEP_HYST, blocked)
	return clampi(held, now, prev)


## Any of the four critical needs blocked, from a {need: bool} dict (the full
## tier's NpcAgent.blocked).
static func blocked_critical(blocked: Dictionary) -> bool:
	for n in NpcMorale.CRITICAL_NEEDS:
		if bool(blocked.get(n, false)):
			return true
	return false


## The same from the light tier's bitmask over NpcAgent.NEEDS.
static func blocked_critical_mask(mask: int) -> bool:
	for n in NpcMorale.CRITICAL_NEEDS:
		var k := NpcAgent.NEEDS.find(n)
		if k >= 0 and (mask & (1 << k)) != 0:
			return true
	return false


static func gait(band_i: int) -> float:
	return float(GAIT[clampi(band_i, 0, GAIT.size() - 1)])


static func name_of(band_i: int) -> String:
	return str(NAMES[clampi(band_i, 0, NAMES.size() - 1)])


## A body looks dejected (the sad idle and walk) from tired on.
static func is_sad(band_i: int) -> bool:
	return band_i >= Band.TIRED


## The crowd slot's seed channel with the band in it, and back.
static func pack_seed(seed: float, band_i: int) -> float:
	return clampf(seed, 0.0, 1.0) + SEED_STRIDE * float(clampi(band_i, 0, Band.BURNT))


static func unpack_seed(v: float) -> Dictionary:
	var b := clampi(int(floor(v / SEED_STRIDE)), 0, Band.BURNT)
	return {"seed": v - SEED_STRIDE * float(b), "band": b}
