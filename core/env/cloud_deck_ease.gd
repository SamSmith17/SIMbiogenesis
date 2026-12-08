class_name CloudDeckEase
extends RefCounted

## The cloud deck you SEE, following the deck the weather asks for (F-042, the motion pass).
##
## CloudDeck answers "what is up there at this hour"; played at an hour a second that answer
## jumps: a deck climbs 800 m while it drifts 100 m, cumulus is stratocumulus one frame later,
## towers stand and are gone. This class keeps at most three TRACKS (a track = one layer on
## screen) and the convective cells, and moves them toward the target at a pace the eye accepts,
## in REAL (or video) seconds:
##
##   height   A rising shell pulls its whole pattern toward the zenith, so height follows only as
##            fast as the layer's own drift hides it (CLIMB_PER_DRIFT of its speed over the
##            ground on screen), and always at least CLIMB_MIN_FRAC of its height a second. A
##            layer asked for far from where a track stands (FAR_RATIO) is not dragged there: a new
##            track fades in at the new height while the old one fades out.
##   type     Genus and organisation change by a MORPH: the old type thins by its own cover rule
##            while the new one grows between it (CloudDeck.morph_covers), over MORPH_MIN_S or
##            MORPH_H of the clock, whichever is longer. One morph at a time; a change back runs
##            it backwards.
##   cover    Eases with COVER_TAU_S.
##   cells    Appear and leave by an eased amount that scales their size; they MOVE at the
##            cosmetic rate the decks drift at (a true storm at an hour a second crosses the sky
##            in one).
##
## Pure and autoload-free: no node, no clock, no random. Pinned by cloud_deck_ease_selftest.
## `step` with a dt of 0 changes nothing; `snap` shows the target as it is.

## Seconds for cover, depth and the towers' share to close 63 % of the gap.
const COVER_TAU_S := 0.7
const THICK_TAU_S := 2.5
const TOWER_TAU_S := 2.5
const BASE_TAU_S := 2.5
## A fade-out hurries when another layer waits for its slot.
const WAIT_TAU_S := 0.4
const CLIMB_PER_DRIFT := 0.06
const CLIMB_MIN_FRAC := 0.004
## A layer thinner than this may jump in height: nobody sees it.
const UNSEEN_COVER := 0.03
## Under this a fading track is gone.
const GONE_COVER := 0.004
const FAR_RATIO := 1.7
const FAR_MIN_M := 500.0
const MORPH_MIN_S := 3.0
const MORPH_H := 0.75
const CELL_TAU_S := 2.2
## A cell's own size (the weather's instability changes it at the half hour).
const CELL_SIZE_TAU_S := 1.0
const CELL_GONE := 0.03

var _tracks: Array = []      # {etage, genus, org, genus_b, org_b, m, base, thick, cover, towers, seed}
var _cells: Dictionary = {}  # key -> {c: the last target cell, x, z, base, deep, rad, anv, mat, amt, live}
var _shown: Dictionary = {}
var _cell_vel := Vector2.ZERO


## The deck on screen. After `snap` it is the target itself.
func shown() -> Dictionary:
	return _shown


## The wind the cells on screen move with, scene x, z in true m/s (0 with none).
func cell_velocity() -> Vector2:
	return _cell_vel


## Nothing on screen is still changing but what the target itself changes slowly.
func arrived(target: Dictionary) -> bool:
	var want: Array = target.get("layers", [])
	if want.size() != _tracks.size():
		return false
	for t in _tracks:
		var td: Dictionary = t
		if float(td["m"]) > 0.0:
			return false
		var ok := false
		for w in want:
			var wd: Dictionary = w
			if int(wd["genus"]) == int(td["genus"]) and absf(float(wd["cover"]) - float(td["cover"])) < 0.01 \
					and absf(float(wd["base_m"]) - float(td["base"])) < 0.01 * float(td["base"]) + 5.0:
				ok = true
		if not ok:
			return false
	return (target.get("cells", []) as Array).size() == _cells.size()


func is_empty() -> bool:
	return _shown.is_empty()


## Show `target` as it is, at once: the first deck, a scrub, a forced sky.
func snap(target: Dictionary) -> Dictionary:
	_tracks.clear()
	_cells.clear()
	_cell_vel = Vector2.ZERO
	var has_cells := not (target.get("cells", []) as Array).is_empty()
	for l in target.get("layers", []):
		var ld: Dictionary = l
		_tracks.append(_new_track(ld, float(ld.get("cover", 0.0)), 1.0 if has_cells else 0.0))
	for c in target.get("cells", []):
		var cd: Dictionary = c
		_cells[_cell_key(cd)] = _new_cell(cd, 1.0)
		_cell_vel = Vector2(float(cd.get("vx_ms", 0.0)), float(cd.get("vz_ms", 0.0)))
	_shown = target
	return _shown


## One step of `dt_s` seconds toward `target`.
##   hours_per_s  the clock's speed (sign ignored): sets how long a change of type takes
##   drift_ms     each étage's speed on screen, m/s (wind x the cosmetic rate): hides a climb
##   cell_rate    the cosmetic rate the cells travel at (x their true wind)
func step(target: Dictionary, dt_s: float, hours_per_s: float, drift_ms: Vector3, cell_rate: float) -> Dictionary:
	if _shown.is_empty():
		return snap(target)
	var dt := dt_s if is_finite(dt_s) else 0.0
	if dt <= 0.0:
		return _shown
	var want: Array = target.get("layers", [])
	var has_cells := not (target.get("cells", []) as Array).is_empty()
	var pair := _match(want)
	var waiting := bool(pair["waiting"])
	var morph_step := dt / maxf(MORPH_MIN_S, MORPH_H / maxf(absf(hours_per_s), 1e-6))
	var got: Array = pair["of"]
	for i in _tracks.size():
		var t: Dictionary = _tracks[i]
		var w: Dictionary = want[got[i]] if int(got[i]) >= 0 else {}
		if w.is_empty():
			t["cover"] = float(t["cover"]) * exp(-dt / (WAIT_TAU_S if waiting else COVER_TAU_S))
			# What it was turning into, it goes on turning into.
			_morph(t, int(t["genus_b"]), int(t["org_b"]), morph_step if float(t["m"]) > 0.0 else 0.0)
			continue
		_follow(t, w, dt, has_cells, drift_ms)
		_morph(t, int(w.get("genus", 0)), int(w.get("org", 0)), morph_step)
	_tracks = _tracks.filter(func(t: Dictionary) -> bool: return float(t["cover"]) >= GONE_COVER or bool(t["wanted"]))
	for j in pair["fresh"]:
		if _tracks.size() < CloudDeck.MAX_LAYERS:
			var nt := _new_track(want[int(j)], 0.0, 1.0 if has_cells else 0.0)
			_follow(nt, want[int(j)], dt, has_cells, drift_ms)
			_tracks.append(nt)
	_step_cells(target.get("cells", []), dt, drift_ms.x, cell_rate)
	_shown = _compose(target)
	return _shown


# ---------------------------------------------------------------------------

static func _new_track(l: Dictionary, cover: float, towers: float) -> Dictionary:
	var g := int(l.get("genus", 0))
	var base := float(l.get("base_m", 0.0))
	return {"etage": CloudDeck.etage_of(g), "genus": g, "org": int(l.get("org", 0)),
		"genus_b": g, "org_b": int(l.get("org", 0)), "m": 0.0,
		"base": base, "thick": maxf(float(l.get("top_m", base)) - base, 1.0),
		"cover": cover, "towers": towers, "seed": int(l.get("seed", 0)), "ice": float(l.get("ice", 1.0)), "wanted": true}


## Which wanted layer each track follows: {of: [index or -1 per track], fresh: [wanted layers
## that start a new track], waiting: one of them has no slot yet}.
func _match(want: Array) -> Dictionary:
	var of: Array = []
	for t in _tracks:
		of.append(-1)
		(t as Dictionary)["wanted"] = false
	var order: Array = range(want.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		return float((want[a] as Dictionary)["cover"]) > float((want[b] as Dictionary)["cover"]))
	var left: Array = []
	# First the near ones: the same height band, not far apart in height.
	for j in order:
		var best := _nearest(want[j], of, true)
		if best >= 0:
			of[best] = j
			(_tracks[best] as Dictionary)["wanted"] = true
		else:
			left.append(j)
	# The rest fade in as new tracks while there is room; with none, a far track of the same
	# band carries them after all.
	var fresh: Array = []
	var waiting := false
	for j in left:
		if _tracks.size() + fresh.size() < CloudDeck.MAX_LAYERS:
			fresh.append(j)
			continue
		var any := _nearest(want[j], of, false)
		if any >= 0:
			of[any] = j
			(_tracks[any] as Dictionary)["wanted"] = true
		else:
			waiting = true
	return {"of": of, "fresh": fresh, "waiting": waiting}


func _nearest(w: Dictionary, of: Array, near_only: bool) -> int:
	var best := -1
	var best_d := INF
	var e := CloudDeck.etage_of(int(w.get("genus", 0)))
	var base := maxf(float(w.get("base_m", 0.0)), 50.0)
	for i in _tracks.size():
		var t: Dictionary = _tracks[i]
		if int(of[i]) >= 0 or int(t["etage"]) != e:
			continue
		var tb := maxf(float(t["base"]), 50.0)
		var ratio := maxf(tb, base) / minf(tb, base)
		if near_only and ratio > FAR_RATIO and absf(tb - base) > FAR_MIN_M and float(t["cover"]) > UNSEEN_COVER:
			continue
		if ratio < best_d:
			best_d = ratio
			best = i
	return best


func _follow(t: Dictionary, w: Dictionary, dt: float, has_cells: bool, drift_ms: Vector3) -> void:
	t["wanted"] = true
	var cover := float(t["cover"])
	var want_base := float(w.get("base_m", 0.0))
	var want_thick := maxf(float(w.get("top_m", want_base)) - want_base, 1.0)
	if cover < UNSEEN_COVER:
		t["base"] = want_base
		t["thick"] = want_thick
	else:
		var base := float(t["base"])
		var lim := climb_limit_ms(base, drift_ms[int(t["etage"])]) * dt
		t["base"] = base + clampf((want_base - base) * (1.0 - exp(-dt / BASE_TAU_S)), -lim, lim)
		t["thick"] = lerpf(float(t["thick"]), want_thick, 1.0 - exp(-dt / THICK_TAU_S))
	t["cover"] = _ease(cover, clampf(float(w.get("cover", 0.0)), 0.0, 1.0), dt, COVER_TAU_S, 0.001)
	t["towers"] = _ease(float(t["towers"]), 1.0 if has_cells else 0.0, dt, TOWER_TAU_S, 0.004)
	t["ice"] = _ease(float(t["ice"]), float(w.get("ice", 1.0)), dt, THICK_TAU_S, 0.004)
	t["seed"] = int(w.get("seed", 0))


## How fast a layer may climb or sink, m/s, when it passes overhead at `drift_ms`.
static func climb_limit_ms(base_m: float, drift_ms: float) -> float:
	return maxf(CLIMB_PER_DRIFT * absf(drift_ms), CLIMB_MIN_FRAC * maxf(base_m, 200.0))


static func _morph(t: Dictionary, genus: int, org: int, amount: float) -> void:
	var is_a := genus == int(t["genus"]) and org == int(t["org"])
	var m := float(t["m"])
	if m <= 0.0:
		if is_a or amount <= 0.0:
			return
		t["genus_b"] = genus
		t["org_b"] = org
	m += -amount if is_a else amount
	if m >= 1.0:
		t["genus"] = int(t["genus_b"])
		t["org"] = int(t["org_b"])
		m = 0.0
	t["m"] = maxf(m, 0.0)


static func _ease(v: float, to: float, dt: float, tau: float, done: float) -> float:
	var out := lerpf(v, to, 1.0 - exp(-dt / tau))
	return to if absf(out - to) < done else out


# ---------------------------------------------------------------------------

static func _cell_key(c: Dictionary) -> int:
	return int(c.get("id", 0)) * 2 + (1 if int(c.get("genus", 0)) == CloudDeck.Genus.CB else 0)


static func _new_cell(cd: Dictionary, amt: float) -> Dictionary:
	var base := float(cd.get("base_m", 0.0))
	return {"c": cd, "x": float(cd.get("x_m", 0.0)), "z": float(cd.get("z_m", 0.0)), "base": base,
		"deep": maxf(float(cd.get("top_m", base)) - base, 0.0), "rad": float(cd.get("radius_m", 0.0)),
		"anv": float(cd.get("anvil_radius_m", 0.0)), "mat": float(cd.get("maturity", 0.0)),
		"gro": float(cd.get("growth", 1.0)), "dec": float(cd.get("decay", 0.0)),
		"amt": amt, "live": true}


func _step_cells(want: Array, dt: float, drift_ms: float, rate: float) -> void:
	for k in _cells:
		(_cells[k] as Dictionary)["live"] = false
	for c in want:
		var cd: Dictionary = c
		var k := _cell_key(cd)
		if _cells.has(k):
			var e: Dictionary = _cells[k]
			e["c"] = cd
			e["live"] = true
		elif _cells.size() < CloudDeck.MAX_CELLS:
			_cells[k] = _new_cell(cd, 0.0)
	var gone: Array = []
	_cell_vel = Vector2.ZERO
	for k in _cells:
		var e: Dictionary = _cells[k]
		var cd: Dictionary = e["c"]
		var v := Vector2(float(cd.get("vx_ms", 0.0)), float(cd.get("vz_ms", 0.0)))
		_cell_vel = v
		e["x"] = float(e["x"]) + v.x * rate * dt
		e["z"] = float(e["z"]) + v.y * rate * dt
		var lim := climb_limit_ms(float(e["base"]), drift_ms) * dt
		e["base"] = float(e["base"]) + clampf((float(cd.get("base_m", 0.0)) - float(e["base"])) * (1.0 - exp(-dt / BASE_TAU_S)), -lim, lim)
		var want_base := float(cd.get("base_m", 0.0))
		e["deep"] = _ease(float(e["deep"]), maxf(float(cd.get("top_m", want_base)) - want_base, 0.0), dt, CELL_SIZE_TAU_S, 0.5)
		e["rad"] = _ease(float(e["rad"]), float(cd.get("radius_m", 0.0)), dt, CELL_SIZE_TAU_S, 0.5)
		e["anv"] = _ease(float(e["anv"]), float(cd.get("anvil_radius_m", 0.0)), dt, CELL_SIZE_TAU_S, 0.5)
		e["mat"] = _ease(float(e["mat"]), float(cd.get("maturity", 0.0)), dt, CELL_SIZE_TAU_S, 0.0005)
		e["gro"] = _ease(float(e["gro"]), float(cd.get("growth", 1.0)), dt, CELL_SIZE_TAU_S, 0.0005)
		e["dec"] = _ease(float(e["dec"]), float(cd.get("decay", 0.0)), dt, CELL_SIZE_TAU_S, 0.0005)
		e["amt"] = _ease(float(e["amt"]), 1.0 if bool(e["live"]) else 0.0, dt, CELL_TAU_S, 0.004)
		if not bool(e["live"]) and float(e["amt"]) < CELL_GONE:
			gone.append(k)
	for k in gone:
		_cells.erase(k)


# ---------------------------------------------------------------------------

func _compose(target: Dictionary) -> Dictionary:
	var layers: Array = []
	var covers: Array = []
	for t in _tracks:
		var td: Dictionary = t
		layers.append({
			"genus": int(td["genus"]), "base_m": float(td["base"]), "top_m": float(td["base"]) + float(td["thick"]),
			"cover": float(td["cover"]), "org": int(td["org"]), "seed": int(td["seed"]),
			"genus_b": int(td["genus_b"]), "org_b": int(td["org_b"]),
			"morph": smoothstep(0.0, 1.0, float(td["m"])), "towers": float(td["towers"]),
			"ice": float(td["ice"]),
		})
		covers.append(float(td["cover"]))
	layers.sort_custom(func(p: Dictionary, q: Dictionary) -> bool: return float(p["base_m"]) < float(q["base_m"]))
	var cells: Array = []
	for k in _cells:
		var e: Dictionary = _cells[k]
		var a := smoothstep(0.0, 1.0, float(e["amt"]))
		if a <= 0.0:
			continue
		var c: Dictionary = (e["c"] as Dictionary).duplicate()
		var base := float(e["base"])
		c["x_m"] = float(e["x"])
		c["z_m"] = float(e["z"])
		c["base_m"] = base
		c["top_m"] = base + float(e["deep"]) * a
		c["radius_m"] = float(e["rad"]) * (0.3 + 0.7 * a)
		c["anvil_radius_m"] = float(e["anv"]) * a
		c["maturity"] = float(e["mat"]) * a
		c["growth"] = float(e["gro"]) * a
		c["decay"] = float(e["dec"])
		cells.append(c)
	var out := target.duplicate()
	out["layers"] = layers
	out["cells"] = cells
	out["total_cover"] = CloudDeck._overlap(covers)
	return out
