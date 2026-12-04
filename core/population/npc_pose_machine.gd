class_name NpcPoseMachine
extends RefCounted

## Decides what one NPC figure should be PLAYING, frame by frame.
##
## Pure logic: no scene access, no node references, no `randf()`. The avatar
## hands it inputs and reads back a clip; everything else about the animation
## system is actuation. That split is what lets the whole transition graph be
## fuzzed offline (see `_test_pose_machine`) — an `AnimationTree` only advances
## inside a live scene tree, so its behaviour could never be proven headless,
## and "a figure can never wedge" is exactly the guarantee worth proving.
##
## ## Why this class exists
##
## Animation used to be a one-line function of `moving` and `activity`, both
## sampled per frame. `NpcAgent` sets `activity` to the INTENT the moment travel
## begins, so someone walking to bed reported `activity == "sleep"` for the
## entire walk — and the clip chosen was the lying-down one. People lay down and
## slid across the site. Choosing a pose therefore has to be a function of
## *phase* (going / arriving / doing / leaving), not of intent alone, and phase
## needs memory. Hence a machine.
##
## ## Invariants
##
## - **No back-channel to the sim.** Animation never delays, blocks or
##   repositions an agent. The sim is authoritative; this class only reacts.
## - **Always interruptible.** Aborts are evaluated before any state logic, so
##   no transition can outlive the situation that started it.
## - **Bounded.** Every one-shot carries a timer, so a missed `finished` signal
##   degrades to "the transition ends slightly late", never to a stuck figure.

enum State { IDLE, WALK_START, WALK, WALK_STOP, ENTER, POSE, EXIT }

## Blend windows. Walk-ins are quicker than settling into a pose, because a
## slow blend into a gait reads as wading.
const BLEND_DEFAULT := 0.22
const BLEND_FAST := 0.12
const BLEND_CUT := 0.0

## Minimum dwell in any state. Guards against an input that oscillates the way
## the old `moving` flag did: even if something upstream chatters, what you see
## cannot.
const MIN_STATE_S := 0.15

## Hard ceiling on any one-shot, on top of its own timer.
const MAX_ONESHOT_S := 2.5

## A transition is only worth starting if there is time for the round trip.
## A 5-minute bathroom visit is 0.67 REAL seconds at 450x — shorter than one
## sit-down — so at high time scale everyone cuts straight to the pose, and at
## 1x everyone gets the full sit-down and stand-up. One comparison, no special
## cases per activity.
const ENTER_BUDGET_FRAC := 1.2

## Morale at or below which the figure switches to the dejected gait. This is
## NpcMorale's "Over It" band, chosen because it sits ABOVE the 0.12 quit
## threshold — the point is to see trouble coming, not to watch people leave.
const SAD_MORALE := 0.30
## Hysteresis, so a morale hovering on the boundary does not flicker gaits.
const SAD_HYSTERESIS := 0.03

## How long the figure may hold position while standing up, so the world does
## not slide out from under a stand-up animation. Capped hard: the sim has
## already moved on, and this is render lag against an authoritative position.
const ANCHOR_MAX_S := 1.2
const ANCHOR_MAX_M := 3.0

var _state: int = State.IDLE
var _clip: String = ""
var _backwards := false
var _blend := BLEND_DEFAULT
var _changed := false
var _state_age := 0.0
var _shot_left := 0.0
var _anchor_age := 0.0

var _activity := ""
var _space_type := ""
## The venue's pose hint for this person's slot (VenueCrowd: sit / lie in the
## front rows at the burn, dance or walk the circle, rave at a live set).
## An input, never derived here — the machine stays pure.
var _venue_pose := ""
var _sad := false
## Hauling a load this frame (Site Projects carry leg). Arrives as a step()
## INPUT — the machine has no back-channel to the sim — and only ever affects
## which GAIT plays: carrying is a property of travel, never of a pose.
var _carrying := false
## Leaving for the vehicles with a bag (F-041 P10). Like `_carrying`, an INPUT
## and a property of travel: it only picks the gait.
var _leaving := false
## Which WORK family the current chore is, classified by NpcWorkPose in the
## engine and forwarded on the dot. An INPUT, never internal state — the
## machine's purity contract means any per-agent or per-job variation has to
## arrive through step() rather than be drawn inside it.
var _work_pose := ""
## The seat the person took (NpcSeatPose kind, "" = none), its height, and
## the person (pose variety): the sitting rule reads all three.
var _seat := ""
var _seat_elev := 0.0
var _person := ""
## PEAK EXPERIENCE: this person is at FUCK YES!!! (an INPUT, from the dot's
## `peak_since`). Standing at a venue or a hang, they break into the peak
## dance instead of whatever the venue would have them do.
var _peaking := false
var _walk_variant: String = ""
## The pose currently occupied. Getting OUT of something is a property of what
## you are in, not of where you are going next — and by the time an abort runs,
## `_activity` already holds the NEW intent. Looking the exit up from that made
## waking skip the get-up entirely and walk straight out of bed.
var _current_pose: String = ""

## clip -> {"len": float, "loops": bool}. Injected so the machine can be driven
## in tests with a synthetic catalog and no art installed.
var _catalog: Dictionary = {}

## Player-authored slot -> clip overrides (Routines panel, Animations tab).
## Slots are activity names, plus the enrichment SPACE types, so "what happens
## at the fire" is answerable separately from "what happens at the workshop".
var _anim_overrides: Dictionary = {}
## How fast clips are actually playing. A one-shot at 3x finishes in a third of
## its authored length, so the state timer has to divide by this or the machine
## holds a transition long after the animation ended.
var _playback_rate := 1.0
## The NpcBurnout band from the dot (-1 = none given: the morale rule).
var _burnout := -1
## Shouting with an angry friend (NpcBurnout.shout_side: 0 no, 1 / 2 the
## side). An INPUT the host works out from both people's dots.
var _shout := 0


func set_anim_overrides(overrides: Dictionary) -> void:
	_anim_overrides = overrides


## The slot name this person's current situation looks up. Enrichment resolves
## by space, everything else by activity.
func pose_slot() -> String:
	if _activity == "enrichment":
		return _space_type if not _space_type.is_empty() else "enrichment"
	return _activity if not _activity.is_empty() else "idle"


## Every slot the UI can bind a clip to, in the order it should be listed.
const SLOTS: Array = [
	"sleep", "hunger", "bladder", "hygiene", "thirst", "chore", "idle",
	"fire_circle", "movement", "quiet", "workshop_social",
	"stage", "temple", "center_camp", "art", "effigy", "gift",
]


func set_catalog(catalog: Dictionary) -> void:
	_catalog = catalog


## The gait this individual walks with (NpcRig.walk_variant_for). Purely
## cosmetic variety; falls back to the shared walk when unset.
func set_walk_variant(clip: String) -> void:
	_walk_variant = clip


# --- readers ----------------------------------------------------------------

func clip() -> String:
	return _clip


func backwards() -> bool:
	return _backwards


func blend_s() -> float:
	return _blend


## True on the step the clip or its direction changed, so the avatar only calls
## into the AnimationPlayer when something actually differs.
func changed() -> bool:
	return _changed


func state() -> int:
	return _state


func is_lying() -> bool:
	return _pose_is(NpcRig.CLIP_SLEEP)


func is_seated() -> bool:
	return _pose_is(NpcRig.CLIP_SIT) or _pose_is(NpcRig.CLIP_CLAP_SIT)


## Whether the figure should hold its ground this frame (standing up). Bounded
## by both time and accumulated distance; the caller supplies how far it has
## already lagged so the cap is enforced against reality, not just the clock.
func anchor(lag_m: float) -> bool:
	if _state != State.EXIT:
		return false
	return _anchor_age < ANCHOR_MAX_S and lag_m < ANCHOR_MAX_M


# --- the step ---------------------------------------------------------------

## `inp`: {in_transit: bool, activity: String, space_type: String,
##         morale: float, dwell_left_s: float, teleported: bool,
##         finished: bool, carrying: bool}
func step(dt: float, inp: Dictionary) -> void:
	_changed = false
	dt = maxf(dt, 0.0)
	_state_age += dt
	if _state == State.EXIT:
		_anchor_age += dt
	else:
		_anchor_age = 0.0

	var in_transit := bool(inp.get("in_transit", false))
	var activity := str(inp.get("activity", ""))
	var space_type := str(inp.get("space_type", ""))
	var teleported := bool(inp.get("teleported", false))
	var dwell := float(inp.get("dwell_left_s", 0.0))
	_carrying = bool(inp.get("carrying", false))
	_leaving = bool(inp.get("leaving", false))
	_work_pose = str(inp.get("work_pose", ""))
	_seat = str(inp.get("seat", ""))
	_seat_elev = float(inp.get("elev", 0.0))
	_person = str(inp.get("agent_id", _person))
	var venue_pose := str(inp.get("venue_pose", ""))
	var peaking := bool(inp.get("peaking", false))
	_burnout = int(inp.get("burnout", -1))
	_shout = int(inp.get("shout", 0))
	_update_mood(float(inp.get("morale", 1.0)))
	_playback_rate = maxf(float(inp.get("playback_rate", 1.0)), 0.05)

	# A venue pose change (the front row stands up when the pile lands) is a
	# change of activity as far as the figure is concerned.
	var activity_changed := activity != _activity or space_type != _space_type \
		or venue_pose != _venue_pose or peaking != _peaking
	_peaking = peaking
	_activity = activity
	_space_type = space_type
	_venue_pose = venue_pose

	# --- aborts, before any state logic -----------------------------------
	# The sim jumped (high time scale, catch-up, or a >25 m snap). Whatever the
	# figure was doing is meaningless now; cut, do not blend.
	if teleported:
		_hard_cut(_settled_clip(in_transit), BLEND_CUT)
		return

	# Something started moving mid-transition. Nothing a transition expresses
	# survives the body relocating, so drop it immediately.
	if in_transit and (_state == State.IDLE or _state == State.WALK_STOP):
		_begin_walk(activity)
		return
	if in_transit and (_state == State.ENTER or _state == State.POSE):
		if _state_age >= MIN_STATE_S:
			_begin_walk(activity)
			return
		if _state == State.POSE:
			# Settled less than MIN_STATE_S ago — hold one beat rather than
			# snapping straight back into a stride. Must RETURN: falling
			# through reaches the steady-state match whose POSE arm calls
			# _begin_walk anyway, which un-does the gate.
			return

	# The destination changed while settling in. Re-derive from scratch.
	if activity_changed and (_state == State.ENTER or _state == State.POSE):
		_enter_activity(dwell)
		return

	# --- one-shot progress -------------------------------------------------
	# The timer is authoritative and `finished` only accelerates it: the signal
	# is missed when speed_scale changes after play(), when the figure is culled,
	# and always in headless tests.
	if _is_oneshot_state():
		_shot_left -= dt
		if bool(inp.get("finished", false)):
			_shot_left = minf(_shot_left, 0.0)
		if _shot_left > 0.0 and _state_age < MAX_ONESHOT_S:
			return
		_on_oneshot_done(in_transit, dwell)
		return

	# --- steady states ------------------------------------------------------
	match _state:
		State.IDLE:
			if in_transit:
				_begin_walk(activity)
			elif not _pose_clip().is_empty() and _pose_clip() != NpcRig.CLIP_IDLE:
				_enter_activity(dwell)
			else:
				_want(_idle_clip(), false, BLEND_DEFAULT)
		State.WALK:
			if not in_transit:
				_begin_stop()
			else:
				_want(_walk_clip(), false, BLEND_DEFAULT)
		State.POSE:
			if in_transit:
				_begin_walk(activity)
			else:
				_want(_pose_clip(), false, BLEND_DEFAULT)
		_:
			_want(_settled_clip(in_transit), false, BLEND_DEFAULT)


## Jump straight to the settled look for a situation, with no transition. Used
## when a figure enters the rigged LOD — acquiring one mid-transition and then
## aborting it would pop a half-lying body into view.
func snap_to_settled(activity: String, space_type: String, in_transit: bool) -> void:
	_activity = activity
	_space_type = space_type
	_hard_cut(_settled_clip(in_transit), BLEND_CUT)


# --- internals --------------------------------------------------------------

func _update_mood(morale: float) -> void:
	# The burnout band (NpcBurnout, both tiers, its own hysteresis) wins when
	# the dot carries one: dejected from tired on.
	if _burnout >= 0:
		_sad = NpcBurnout.is_sad(_burnout)
		return
	# Asymmetric thresholds: once dejected, morale must climb clear of the band
	# before the gait brightens again.
	if _sad:
		_sad = morale < SAD_MORALE + SAD_HYSTERESIS
	else:
		_sad = morale < SAD_MORALE


func _pose_is(want: String) -> bool:
	return _current_pose == want and (_state == State.POSE or _state == State.ENTER)


func _idle_clip() -> String:
	# The burnout looks past tired (F-041 P17b): angry stands with its arms
	# crossed (or has it out with an angry friend), burnt out hangs its head.
	if _burnout == NpcBurnout.Band.ANGRY:
		if _shout > 0 and _has(NpcRig.CLIP_SHOUT):
			return NpcRig.CLIP_SHOUT
		if _has(NpcRig.CLIP_IDLE_ANGRY):
			return NpcRig.CLIP_IDLE_ANGRY
	elif _burnout == NpcBurnout.Band.BURNT and _has(NpcRig.CLIP_IDLE_BURNT):
		return NpcRig.CLIP_IDLE_BURNT
	return NpcRig.CLIP_IDLE_SAD if _sad and _has(NpcRig.CLIP_IDLE_SAD) else NpcRig.CLIP_IDLE


func _walk_clip() -> String:
	# Carrying wins over mood and variant: a dejected hauler still hauls, and
	# the load is the read that matters at silhouette distance.
	if _carrying and _has(NpcRig.CLIP_CARRY):
		return NpcRig.CLIP_CARRY
	# Walking out: the bag is the read, whatever the mood.
	if _leaving and _has(NpcRig.CLIP_WALK_BAG):
		return NpcRig.CLIP_WALK_BAG
	if _burnout == NpcBurnout.Band.ANGRY and _has(NpcRig.CLIP_WALK_ANGRY):
		return NpcRig.CLIP_WALK_ANGRY
	if _burnout == NpcBurnout.Band.BURNT and _has(NpcRig.CLIP_WALK_BURNT):
		return NpcRig.CLIP_WALK_BURNT
	if _sad and _has(NpcRig.CLIP_WALK_SAD):
		return NpcRig.CLIP_WALK_SAD
	if not _walk_variant.is_empty() and _has(_walk_variant):
		return _walk_variant
	return NpcRig.CLIP_WALK


## What this person does once they have arrived and settled.
func _pose_clip() -> String:
	var base := _base_pose_clip()
	# FUCK YES!!!: anyone peaking on their feet at a venue or a hang dances
	# the peak dance (the DJ keeps the decks; sitters and sleepers stay put,
	# and a shared cheer still throws the arms up).
	if _peaking and (_activity == "enrichment" or _activity == NpcSocial.ACTIVITY) \
			and base != NpcRig.CLIP_SIT and base != NpcRig.CLIP_SLEEP and base != NpcRig.CLIP_CLAP_SIT \
			and not NpcRig.GROUND_CLIPS.has(base) \
			and _venue_pose != VenueCrowd.POSE_CHEER:
		return NpcRig.CLIP_PEAK_DANCE if _has(NpcRig.CLIP_PEAK_DANCE) else NpcRig.CLIP_DANCE
	return base


func _base_pose_clip() -> String:
	# A player-authored choice wins over the built-in default, provided the clip
	# is actually installed — an override naming a missing clip must degrade to
	# the default rather than freezing the figure on nothing.
	var slot := pose_slot()
	if _anim_overrides.has(slot):
		var want := str(_anim_overrides[slot])
		if not want.is_empty() and _has(want):
			return want
	# Sitting is ONE rule (NpcSeatPose): a chair pose only ON a seat (a bench,
	# a vehicle seat, a toilet), the ground poses everywhere else.
	var seat_word := NpcSeatPose.for_activity(_activity, _venue_pose, _seat, _seat_elev,
		_person, _space_type)
	if not seat_word.is_empty():
		if seat_word == NpcSeatPose.STAND:
			return _idle_clip()
		var seat_clip := NpcSeatPose.clip_for(seat_word)
		if _has(seat_clip):
			return seat_clip
	match _activity:
		"sleep":
			return NpcRig.CLIP_SLEEP
		"perform":
			# A burn role, or the DJ at the decks (the stick figure plays its
			# "dj" flavour).
			match _venue_pose:
				VenueCrowd.POSE_FIREFLOW:
					return NpcRig.CLIP_FIREFLOW
				VenueCrowd.POSE_KNEEL:
					return NpcRig.CLIP_KNEEL
				VenueCrowd.POSE_REDIRECT:
					return NpcRig.CLIP_REDIRECT
			return NpcRig.CLIP_DANCE
		"mingle":
			# A comfort stint sits or lies in the shade / by the fire / in the
			# tent; an ordinary chat or a wander stands.
			match _venue_pose:
				VenueCrowd.POSE_SIT:
					return NpcRig.CLIP_SIT_CROSS
				VenueCrowd.POSE_LOUNGE:
					return NpcRig.CLIP_LOUNGE
				VenueCrowd.POSE_LIE:
					return NpcRig.CLIP_SLEEP
		"hunger":
			# A meal on the ground, cross-legged (a chair-height sit read as an
			# invisible chair).
			return NpcRig.CLIP_SIT_CROSS
		"bladder":
			# The portapotty IS a seat.
			return NpcRig.CLIP_SIT
		"chore":
			# WHICH work, not just "work". NpcWorkPose.HAUL_HOLD subsumes the
			# old carrying special case (a DOING agent flagged carrying IS the
			# brigade station worker), so this is one rule where it was two.
			# The families alias onto CLIP_WORK for the rigged body, so this
			# changes nothing there and everything on the stick figure.
			var fam := _work_pose if not _work_pose.is_empty() else NpcWorkPose.DIG
			if _carrying and _has(NpcRig.CLIP_CARRY_IDLE):
				return NpcRig.CLIP_CARRY_IDLE
			var want := NpcWorkPose.clip_for(fam)
			return want if _has(want) else NpcRig.CLIP_WORK
		"enrichment":
			# The venue's hint for this slot wins over the per-type default:
			# the same effigy seats its front row and stands its back rows.
			match _venue_pose:
				VenueCrowd.POSE_LIE, VenueCrowd.POSE_LOUNGE:
					# Nobody lies flat at a venue: propped up on the arms.
					return NpcRig.CLIP_LOUNGE
				VenueCrowd.POSE_SIT:
					return NpcRig.CLIP_SIT_CROSS
				VenueCrowd.POSE_GAZE:
					return NpcRig.CLIP_GAZE
				VenueCrowd.POSE_CLAP:
					return NpcRig.CLIP_CLAP if _has(NpcRig.CLIP_CLAP) else _idle_clip()
				VenueCrowd.POSE_DANCE, VenueCrowd.POSE_RAVE, VenueCrowd.POSE_CHEER, VenueCrowd.POSE_SWAY:
					# Cheering: the rigged body has no arms-up clip, so it
					# dances; the stick figure throws its arms up (flavour).
					# The SWAY is the same clip on the rigged body and a light
					# on-the-spot dance on the stick figure (flavour "sway").
					return NpcRig.CLIP_DANCE
				VenueCrowd.POSE_STAND, VenueCrowd.POSE_WALK, VenueCrowd.POSE_TALK:
					# Talking is standing: the stick figure's idle takes turns
					# gesturing (flavour "talk"). Without this a fire circle's
					# talkers fell through to the per-type DANCE below while
					# the light tier drew the same people talking.
					return _idle_clip()
			match _space_type:
				"effigy":
					return NpcRig.CLIP_CLAP if _has(NpcRig.CLIP_CLAP) else _idle_clip()
				"movement":
					return NpcRig.CLIP_EXERCISE
				"fire_circle":
					# Dancing round the fire, not sitting clapping at it — the
					# gathering is the point, and the seated version read as a
					# much duller camp.
					return NpcRig.CLIP_DANCE
				"workshop_social":
					return NpcRig.CLIP_CLAP
				"quiet", "temple":
					return NpcRig.CLIP_SIT_CROSS
				"stage":
					return NpcRig.CLIP_DANCE
				"center_camp", "art":
					return NpcRig.CLIP_CLAP
				"gift":
					# Round the urn: standing and talking.
					return _idle_clip()
			return NpcRig.CLIP_DANCE
	return _idle_clip()


## The enter/exit pair for a pose, or ["", ""] when it is entered by standing
## there. Sleep has a measured matched pair; sitting reuses the stand-up clip
## played backwards.
func _transitions_for(pose: String) -> Array:
	match pose:
		NpcRig.CLIP_SLEEP:
			return [NpcRig.CLIP_SLEEP_ENTER, NpcRig.CLIP_SLEEP_EXIT]
		NpcRig.CLIP_SIT, NpcRig.CLIP_CLAP_SIT, NpcRig.CLIP_SIT_CROSS, NpcRig.CLIP_LOUNGE, NpcRig.CLIP_KNEEL:
			return [NpcRig.CLIP_SIT_ENTER, NpcRig.CLIP_SIT_EXIT]
	# Work gets a squaring-up and a straightening-up. The EXIT is the one that
	# pays: without it a worker snaps out of a deep stoop directly into a
	# stride. Chores report `dwell_left_s = INF`, so _budget_allows always
	# grants — acceptable rather than sloppy, because the one-shot length is
	# divided by the playback rate (a 0.45 s exit is 0.04 s at 12x) and an
	# abort leaves at most a MIN_STATE_S stub.
	if NpcWorkPose.is_work_clip(pose):
		return [NpcWorkPose.CLIP_WORK_ENTER, NpcWorkPose.CLIP_WORK_EXIT]
	return ["", ""]


## `sit_enter` is not a file — it is `sit_exit` reversed. `carry`/`carry_idle`
## are not files either — the rigged body plays the plain walk / idle under
## the attached box.
static func _clip_file_for(clip: String) -> String:
	if clip == NpcRig.CLIP_SIT_ENTER:
		return NpcRig.CLIP_SIT_EXIT
	# The peak dance is LOGICAL too until the Samba export is installed: the
	# stick figure draws its own samba, the rigged body plays the plain dance.
	if clip == NpcRig.CLIP_PEAK_DANCE and not NpcRig.has_clip(NpcRig.CLIP_PEAK_DANCE):
		return NpcRig.CLIP_DANCE
	# The ground poses and the burn roles: the rigged body's nearest clip.
	if NpcRig.GROUND_CLIPS.has(clip):
		return NpcRig.CLIP_SIT
	if clip == NpcRig.CLIP_REDIRECT or clip == NpcRig.CLIP_GAZE:
		return NpcRig.CLIP_IDLE
	if clip == NpcRig.CLIP_SQUAT:
		return NpcRig.CLIP_WORK
	if clip == NpcRig.CLIP_FIREFLOW:
		return NpcRig.CLIP_DANCE
	if clip == NpcRig.CLIP_CARRY or clip == NpcRig.CLIP_WALK_BAG:
		return NpcRig.CLIP_WALK
	if clip == NpcRig.CLIP_CARRY_IDLE:
		return NpcRig.CLIP_IDLE
	# The burnout looks (F-041 P17b): the rigged body's sad or plain clip.
	if clip == NpcRig.CLIP_IDLE_ANGRY or clip == NpcRig.CLIP_SHOUT:
		return NpcRig.CLIP_IDLE
	if clip == NpcRig.CLIP_WALK_ANGRY:
		return NpcRig.CLIP_WALK
	if clip == NpcRig.CLIP_IDLE_BURNT or clip == NpcRig.CLIP_IDLE_SAD:
		return NpcRig.CLIP_IDLE_SAD if NpcRig.has_clip(NpcRig.CLIP_IDLE_SAD) else NpcRig.CLIP_IDLE
	if clip == NpcRig.CLIP_WALK_BURNT or clip == NpcRig.CLIP_WALK_SAD:
		return NpcRig.CLIP_WALK_SAD if NpcRig.has_clip(NpcRig.CLIP_WALK_SAD) else NpcRig.CLIP_WALK
	# Every work FAMILY is the rigged body's one work clip. The stick figure
	# matches the logical name before this mapping runs and draws the family.
	if NpcWorkPose.is_work_clip(clip):
		return NpcRig.CLIP_WORK
	if clip == NpcWorkPose.CLIP_WORK_ENTER or clip == NpcWorkPose.CLIP_WORK_EXIT:
		return NpcRig.CLIP_WORK
	return clip


static func _is_reversed(clip: String) -> bool:
	return clip == NpcRig.CLIP_SIT_ENTER


## Identity first, alias second. Today `carry`/`carry_idle` have no file of
## their own and fall through to walk/idle; the day a real carry FBX is
## installed the catalog carries the logical name directly and this picks it
## up with no further edit — the alias retires itself.
func _has(clip: String) -> bool:
	return _catalog.has(clip) or _catalog.has(_clip_file_for(clip))


func _len_of(clip: String) -> float:
	var e: Dictionary = _catalog.get(clip, _catalog.get(_clip_file_for(clip), {}))
	return float(e.get("len", 0.0))


func _settled_clip(in_transit: bool) -> String:
	return _walk_clip() if in_transit else _pose_clip()


func _is_oneshot_state() -> bool:
	return _state == State.WALK_START or _state == State.WALK_STOP \
		or _state == State.ENTER or _state == State.EXIT


func _want(clip: String, backwards: bool, blend: float) -> void:
	if clip == _clip and backwards == _backwards:
		return
	_clip = clip
	_backwards = backwards
	_blend = blend
	_changed = true


func _hard_cut(clip: String, blend: float) -> void:
	_current_pose = "" if _clip_is_walk(clip) else clip
	_go(State.POSE if not _clip_is_walk(clip) else State.WALK)
	_want(clip, _is_reversed(clip), blend)
	_blend = blend


func _clip_is_walk(clip: String) -> bool:
	return clip == NpcRig.CLIP_WALK or clip == NpcRig.CLIP_WALK_SAD \
		or clip == NpcRig.CLIP_WALK_ALT or clip == NpcRig.CLIP_WALK_ALT2 \
		or clip == NpcRig.CLIP_CARRY or clip == NpcRig.CLIP_WALK_BAG \
		or clip == NpcRig.CLIP_WALK_ANGRY or clip == NpcRig.CLIP_WALK_BURNT


func _go(new_state: int) -> void:
	_state = new_state
	_state_age = 0.0


func _begin_oneshot(new_state: int, clip: String, blend: float) -> void:
	_go(new_state)
	_shot_left = minf(maxf(_len_of(clip) / _playback_rate, 0.05), MAX_ONESHOT_S)
	_want(clip, _is_reversed(clip), blend)


## Start walking. Uses the wind-up clip when one exists and there is a real
## journey ahead; a stride that begins from a standstill without it reads as a
## snap.
func _begin_walk(_activity: String) -> void:
	# Leaving a seated or lying pose gets its stand-up first.
	var pair := _transitions_for(_current_pose)
	if (_state == State.POSE or _state == State.ENTER) \
			and not String(pair[1]).is_empty() and _has(String(pair[1])):
		_begin_oneshot(State.EXIT, String(pair[1]), BLEND_FAST)
		return
	_current_pose = ""
	if _has(NpcRig.CLIP_WALK_START) and _state != State.WALK:
		_begin_oneshot(State.WALK_START, NpcRig.CLIP_WALK_START, BLEND_FAST)
		return
	_go(State.WALK)
	_want(_walk_clip(), false, BLEND_FAST)


func _begin_stop() -> void:
	if _has(NpcRig.CLIP_WALK_STOP):
		_begin_oneshot(State.WALK_STOP, NpcRig.CLIP_WALK_STOP, BLEND_FAST)
		return
	_settle_or_enter()


## Arrived and stopped: either settle into the pose, or play the way into it.
func _settle_or_enter(dwell_left_s: float = 0.0) -> void:
	_enter_activity(dwell_left_s)


func _enter_activity(dwell_left_s: float) -> void:
	var pose := _pose_clip()
	var pair := _transitions_for(pose)
	var enter := String(pair[0])
	var exit_clip := String(pair[1])
	# Remember what is being occupied. The way OUT is looked up from this, not
	# from `_activity`, which by then holds wherever the person is headed next.
	_current_pose = pose
	if not enter.is_empty() and _has(enter) \
			and _budget_allows(enter, exit_clip, dwell_left_s):
		_begin_oneshot(State.ENTER, enter, BLEND_DEFAULT)
		return
	_go(State.POSE)
	_want(pose, false, BLEND_DEFAULT)


## Is there time to get into the pose AND back out of it before the activity
## ends? If not, cutting straight to the pose is the honest answer — half a
## sit-down that gets aborted looks worse than no sit-down at all.
func _budget_allows(enter: String, exit_clip: String, dwell_left_s: float) -> bool:
	if dwell_left_s == INF:
		return true
	var need := (_len_of(enter) + _len_of(exit_clip)) * ENTER_BUDGET_FRAC
	return dwell_left_s > need


func _on_oneshot_done(in_transit: bool, dwell_left_s: float) -> void:
	match _state:
		State.WALK_START:
			_go(State.WALK)
			_want(_walk_clip(), false, BLEND_FAST)
		State.WALK_STOP:
			_enter_activity(dwell_left_s)
		State.ENTER:
			_go(State.POSE)
			_want(_pose_clip(), false, BLEND_DEFAULT)
		State.EXIT:
			_current_pose = ""
			if in_transit:
				_go(State.WALK)
				_want(_walk_clip(), false, BLEND_FAST)
			else:
				_go(State.IDLE)
				_want(_idle_clip(), false, BLEND_DEFAULT)
		_:
			_go(State.IDLE)
			_want(_idle_clip(), false, BLEND_DEFAULT)
