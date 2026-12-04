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


# --- the look (F-041 P17b) ----------------------------------------------------

## SHOUTING IN PAIRS: two ANGRY friends (one NpcFriends group, paired 0-1,
## 2-3 ...; an odd last member has no partner) both standing within
## SHOUT_RANGE_M face each other and argue. Which pairs do is a hash of the
## pair (SHOUT_SHARE of them), so both tiers draw the same pairs. Display only:
## nobody moves, nothing is decided by it.
const SHOUT_RANGE_M := 4.5
const SHOUT_SHARE := 0.7
## The crowd pose codes that count as standing (CrowdCohort POSE_STAND,
## POSE_QUEUE, POSE_TALK): a shout replaces these and nothing else.
const STAND_POSES := [0, 6, 8]


## The id of the person this one would argue with ("" = none).
static func partner_id(agent_id: String) -> String:
	var g := NpcFriends.group_of(agent_id)
	var k := int(g.get("k", 0))
	var size := int(g.get("size", 1))
	var pk := k ^ 1
	if pk >= size:
		return ""
	var cut := agent_id.rfind("_npc_")
	if cut <= 0:
		return ""
	var idx := int(agent_id.substr(cut + 5))
	return "%s_npc_%d" % [agent_id.substr(0, cut), idx - k + pk]


## Which side of a shouting pair this person is: 1 the one who starts, 2 the
## one who answers (their turns are half a cycle apart).
static func shout_side_of(agent_id: String) -> int:
	return 1 if (int(NpcFriends.group_of(agent_id).get("k", 0)) & 1) == 0 else 2


## Does this pair argue at all (a hash of the pair, the same both ways)?
static func pair_shouts(id_a: String, id_b: String) -> bool:
	var key := (id_a + "|" + id_b) if id_a < id_b else (id_b + "|" + id_a)
	return NpcHash.unit01(key, "shout") < SHOUT_SHARE


static func stands(crowd_pose: int) -> bool:
	return STAND_POSES.has(crowd_pose)


## The whole rule, from both people's band, crowd pose and position:
## 0 = not shouting, else this person's side (shout_side_of).
static func shout_side(id_a: String, band_a: int, pose_a: int, pos_a: Vector2,
		id_b: String, band_b: int, pose_b: int, pos_b: Vector2) -> int:
	if band_a != Band.ANGRY or band_b != Band.ANGRY:
		return 0
	if id_b.is_empty() or partner_id(id_a) != id_b:
		return 0
	if not stands(pose_a) or not stands(pose_b):
		return 0
	if pos_a.distance_to(pos_b) > SHOUT_RANGE_M:
		return 0
	if not pair_shouts(id_a, id_b):
		return 0
	return shout_side_of(id_a)


## Shouting partners take turns: speaking while sin(t * SHOUT_TURN_RATE +
## phase) is high, the answering side half a cycle behind, on the shared NPC
## cosmetic clock (SimFxRate SYS_NPC = the shader's fx_time_npc), so a pair
## stays in turn whatever body draws each of them. Mirrored in
## crowd_figure.gdshader (BURN_SHOUT_RATE; selftest-pinned).
const SHOUT_TURN_RATE := 0.55


## How much this side is speaking right now (0 listening .. 1 shouting).
static func shout_turn(t: float, side: int) -> float:
	var ph := t * SHOUT_TURN_RATE + (PI if side == 2 else 0.0)
	return smoothstep(-0.25, 0.25, sin(ph))


## The arguing pairs among people given as [{id, pose (crowd code), pos}]
## (all ANGRY): id -> [side, the partner's position]. The full tier's host
## feeds it its dots; the light tier asks shout_side person by person.
static func shout_pairs(angry: Array) -> Dictionary:
	var by_id: Dictionary = {}
	for e in angry:
		by_id[str((e as Dictionary).get("id", ""))] = e
	var out: Dictionary = {}
	for id in by_id:
		var pid := partner_id(str(id))
		if not by_id.has(pid):
			continue
		var a: Dictionary = by_id[id]
		var b: Dictionary = by_id[pid]
		var side := shout_side(str(id), Band.ANGRY, int(a.get("pose", 0)), a.get("pos", Vector2.ZERO),
			pid, Band.ANGRY, int(b.get("pose", 0)), b.get("pos", Vector2.ZERO))
		if side > 0:
			out[id] = [side, b.get("pos", Vector2.ZERO)]
	return out
