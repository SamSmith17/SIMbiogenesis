class_name HouseBackupCheck
extends RefCounted
## The rules for where a house's backup power gear may stand (F-061 P3a), pure. Each
## issue is {rule, level "bad" | "warn" | "info", text, why, src (a link, may be ""),
## ids (fixture ids or "generator" / "pad")}. Distances are horizontal, in the plan frame.
##
## `ctx`: ground_fn (Callable(p: Vector2) -> ground over the lower floor, NAN unknown),
## obstacles ([{id, label, poly, storey}] things standing on a floor: furniture, a water
## heater), svc (a service dict to judge instead of the doc's; for trying spots).

const PORTABLE_OPENING_M := 6.10    ## 20 ft, CDC
const STANDBY_OPENING_M := 1.52     ## 5 ft, NFPA 37 as quoted by Generac
const CPSC_OPENING_FT := 25.0       ## CPSC's own advice for portables, shown beside it
const STANDBY_WALL_M := 0.457       ## 18 in
const CLEAR_W_M := 0.762            ## 30 in wide
const CLEAR_D_M := 0.914            ## 36 in deep
const CLEAR_H_M := 1.981            ## 6.5 ft high
const PAD_LEVEL := 0.02             ## more than 2 % is not level [E]
const INLET_LOW_M := 0.6
const INLET_HIGH_M := 1.2
const METER_LOW_M := 1.2
const METER_HIGH_M := 1.8
const GARAGE_APRON_M := 6.0         ## the drive in front of a garage door kept clear [E]

const SRC_CDC := "https://www.cdc.gov/natural-disasters/psa-toolkit/use-a-generator-safely.html"
const SRC_CPSC := "https://www.cpsc.gov/Safety-Education/Safety-Education-Centers/Portable-Generators"
const SRC_NFPA37 := "https://www.generac.com/all-products/generators/home-backup-generators/"
const SRC_NEC_110_26 := "https://www.nfpa.org/codes-and-standards/nfpa-70-standard-development/70"

const RULES := ["openings", "inside", "roof", "wall", "panel_clear", "cord", "pad_level", "inlet_h",
	"meter_h", "garage_door", "no_inlet", "outlet"]


static func _issue(rule: String, level: String, text: String, why: String, src: String, ids: Array) -> Dictionary:
	return {"rule": rule, "level": level, "text": text, "why": why, "src": src, "ids": ids}


## Every issue, worst first.
static func run(doc: Dictionary, ctx: Dictionary = {}) -> Array:
	var out: Array = []
	var trial := ctx.get("svc") is Dictionary
	var svc: Dictionary = ctx["svc"] if trial else HouseBackupParts.of(doc)
	var gfn: Callable = ctx.get("ground_fn", Callable()) as Callable
	_panels(doc, ctx, out)
	_outside_heights(doc, gfn, out)
	var g: Dictionary = svc["generator"]
	if bool(g.get("placed", false)):
		_generator(doc, svc, gfn, out, trial)
	var rank := {"bad": 0, "warn": 1, "info": 2}
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(rank.get(str(a["level"]), 3)) < int(rank.get(str(b["level"]), 3)))
	return out


static func worst(issues: Array) -> String:
	for lv: String in ["bad", "warn", "info"]:
		for i: Dictionary in issues:
			if str(i["level"]) == lv:
				return lv
	return ""


# --- the panel's working space -------------------------------------------------------------------

## The floor space a panel needs in front of it (NEC 110.26): 30 in wide (centred on the
## panel, never narrower than it), 36 in out from its face. CCW plan polygon.
static func clear_space(doc: Dictionary, si: int, fx: Dictionary) -> PackedVector2Array:
	var ps := HouseFixtures.pose(doc, si, fx)
	if ps.is_empty():
		return PackedVector2Array()
	var pos: Vector3 = ps["pos"]
	var n3: Vector3 = ps["n"]
	var n := Vector2(n3.x, n3.z)
	var along := Vector2(-n.y, n.x)
	var c := Vector2(pos.x, pos.z)
	var hw := maxf(CLEAR_W_M, float((HouseFixtures.KINDS["panel"] as Dictionary)["w"])) * 0.5
	return PackedVector2Array([c - along * hw + n * 0.005, c + along * hw + n * 0.005,
		c + along * hw + n * CLEAR_D_M, c - along * hw + n * CLEAR_D_M])


static func _panels(doc: Dictionary, ctx: Dictionary, out: Array) -> void:
	for e: Dictionary in HouseFixtures.of_kind(doc, "panel"):
		var si := int(e["storey"])
		var fx: Dictionary = e["fx"]
		var cs := clear_space(doc, si, fx)
		if cs.size() < 3:
			continue
		var hits: Array = []
		for o_v: Variant in ctx.get("obstacles", []):
			var o: Dictionary = o_v
			if int(o.get("storey", si)) != si:
				continue
			var op: PackedVector2Array = o.get("poly", PackedVector2Array())
			if op.size() >= 3 and not Geometry2D.intersect_polygons(cs, op).is_empty():
				hits.append(str(o.get("label", o.get("id", "something"))))
		var plan := HouseDoc.storey(doc, si)
		for wid: String in (plan.get("walls", {}) as Dictionary):
			if wid == str(fx.get("wall", "")):
				continue
			var w: Dictionary = plan["walls"][wid]
			var a := HousePlan.pos(plan, str(w["a"]))
			var b := HousePlan.pos(plan, str(w["b"]))
			var wp := HouseBackupParts.rect((a + b) * 0.5, a.distance_to(b), float(w["t"]),
				rad_to_deg((b - a).angle()))
			if not Geometry2D.intersect_polygons(cs, wp).is_empty():
				hits.append("a wall")
				break
		for oe: Dictionary in HouseFixtures.list(doc, si):
			var k := str(oe.get("kind", ""))
			if k in ["heater", "transfer_switch"] and str(oe.get("id", "")) != str(fx["id"]) \
					and Geometry2D.is_point_in_polygon(HouseFixtures.plan_point(doc, si, oe), cs) \
					and HouseFixtures.mount_of(k) != "wall":
				hits.append(HouseFixtures.label_of(k).to_lower())
		if not hits.is_empty():
			out.append(_issue("panel_clear", "warn",
				"Keep the space in front of the panel clear: %s is in it." % _list(hits),
				"An electrician needs 30 in across and 36 in out in front of a panel, 6.5 ft high, to work on it safely (NEC 110.26).",
				SRC_NEC_110_26, [str(fx["id"])]))


static func _list(words: Array) -> String:
	var u: Array = []
	for w: Variant in words:
		if not u.has(w):
			u.append(w)
	if u.size() <= 1:
		return str(u[0]) if not u.is_empty() else ""
	return ", ".join(u.slice(0, u.size() - 1)) + " and " + str(u[-1])


# --- meter and inlet -------------------------------------------------------------------------------

static func _outside_heights(doc: Dictionary, gfn: Callable, out: Array) -> void:
	for kind: String in ["gen_inlet", "meter"]:
		for e: Dictionary in HouseFixtures.of_kind(doc, kind):
			var fx: Dictionary = e["fx"]
			var h := HouseBackupParts.height_over_ground(doc, fx, gfn)
			if is_nan(h):
				continue
			var nm := HouseFixtures.label_of(kind).to_lower()
			if h < 0.1:
				out.append(_issue(kind + "_h" if kind == "meter" else "inlet_h", "bad",
					"The %s is %s the ground outside." % [nm, "under" if h < 0.0 else "on"],
					"It must stand clear of the ground: move it up the wall.", "", [str(fx["id"])]))
			elif kind == "gen_inlet" and (h < INLET_LOW_M or h > INLET_HIGH_M):
				out.append(_issue("inlet_h", "info",
					"The inlet is %.1f m over the ground: 0.6 to 1.2 m is easy to plug into." % h,
					"Low enough to reach, high enough to stay out of snow and splash [E].", "", [str(fx["id"])]))
			elif kind == "meter" and (h < METER_LOW_M or h > METER_HIGH_M):
				out.append(_issue("meter_h", "info",
					"The meter is %.1f m over the ground: utilities usually want 1.2 to 1.8 m." % h,
					"Ask the utility: each sets its own height for a meter socket [E].", "", [str(fx["id"])]))


# --- the generator ---------------------------------------------------------------------------------

static func _generator(doc: Dictionary, svc: Dictionary, gfn: Callable, out: Array, trial: bool) -> void:
	var g: Dictionary = svc["generator"]
	var mount := str(g.get("mount", "portable"))
	var poly := HouseBackupParts.gen_poly(svc)
	var c := HouseBackupParts.gen_pos(svc)
	var ids: Array = ["generator"]
	# inside the house, a garage or under a roof
	var fp := HouseDoc.storey_footprint(doc, 0)
	var inside := false
	for q in poly:
		if fp.size() >= 3 and Geometry2D.is_point_in_polygon(q, fp):
			inside = true
	if fp.size() >= 3 and Geometry2D.is_point_in_polygon(c, fp):
		inside = true
	if inside:
		out.append(_issue("inside", "bad", "A generator never runs inside the house.",
			"Its exhaust is carbon monoxide: it kills in minutes indoors, even with doors and windows open (CPSC).",
			SRC_CPSC, ids))
	for o_v: Variant in HouseOutdoor.list(doc):
		var o: Dictionary = o_v
		var kind := str(o.get("kind", ""))
		var op := HouseOutdoor.poly_of(o)
		if op.size() < 3 or Geometry2D.intersect_polygons(poly, op).is_empty():
			continue
		if kind == "garage":
			out.append(_issue("inside", "bad", "A generator never runs in a garage, even with the door open.",
				"Carbon monoxide builds up in a garage and gets into the house (CPSC).", SRC_CPSC, ids))
		elif kind in ["porch", "pergola"]:
			out.append(_issue("roof", "bad", "A generator never runs under a %s roof." % kind,
				"The roof holds the exhaust against the house (CPSC).", SRC_CPSC, ids))
		elif kind == "deck":
			out.append(_issue("roof", "bad", "Move the generator off the deck: never run it on or under a deck.",
				"A deck is part of the house, and under it the exhaust is trapped: CPSC says never in partly enclosed spaces.",
				SRC_CPSC, ids))
	# doors, windows and vents
	var near_d := INF
	var near_kind := ""
	for op: Dictionary in HouseBackupParts.openings(doc):
		var d := HouseBackupParts.poly_seg_dist(poly, op["a"], op["b"])
		if d < near_d:
			near_d = d
			near_kind = str(op["kind"])
	for e: Dictionary in HouseFixtures.of_kind(doc, "vent"):
		var vp := HouseFixtures.plan_point(doc, int(e["storey"]), e["fx"])
		var d2 := HouseBackupParts.poly_point_dist(poly, vp)
		if d2 < near_d:
			near_d = d2
			near_kind = "vent"
	var word := {"door": "door", "window": "window", "vent": "vent"}.get(near_kind, "opening") as String
	if is_inf(near_d) and fp.size() >= 3:
		# no door, window or vent drawn in the plan: the house's own wall stands in for them
		for e3 in range(fp.size()):
			near_d = minf(near_d, HouseBackupParts.poly_seg_dist(poly, fp[e3], fp[(e3 + 1) % fp.size()]))
		word = "house (no doors or windows are drawn in its plan, so this is its wall)"
	if mount == "portable":
		if near_d < PORTABLE_OPENING_M:
			out.append(_issue("openings", "bad",
				"Move the generator away from the %s: it is %s from it, and it must be at least 20 ft (6.1 m) from any door, window or vent." % [word, _ft_m(near_d)],
				"Exhaust drifts in through openings (CDC 20 ft). CPSC says 25 ft from the house.",
				SRC_CDC, ids))
		else:
			out.append(_issue("openings", "info",
				"%s from the nearest %s (at least 20 ft; CPSC says %d ft)." % [_ft_m(near_d).capitalize(), word, int(CPSC_OPENING_FT)],
				"CDC: 20 ft from doors, windows and vents. CPSC: 25 ft from the house.", SRC_CDC, ids))
	else:
		if near_d < STANDBY_OPENING_M:
			out.append(_issue("openings", "warn",
				"A standby unit should stand 5 ft (1.5 m) from doors, windows and vents: this one is %s from a %s." % [_ft_m(near_d), word],
				"NFPA 37 as Generac quotes it; check the unit's manual and your local code.", SRC_NFPA37, ids))
		var wall_d := INF
		for e2 in range(fp.size()):
			var a := fp[e2]
			var b := fp[(e2 + 1) % fp.size()]
			wall_d = minf(wall_d, HouseBackupParts.poly_seg_dist(poly, a, b))
		if wall_d < STANDBY_WALL_M and not inside:
			out.append(_issue("wall", "info",
				"A standby unit usually stands 18 in (0.46 m) from the wall: this one is %s." % _ft_m(wall_d),
				"Room to service it and for air to the engine; check the unit's manual.", SRC_NFPA37, ids))
	# a garage door's drive
	for gd: Dictionary in _garage_aprons(doc):
		if not Geometry2D.intersect_polygons(poly, gd["poly"]).is_empty():
			out.append(_issue("garage_door", "warn", "The generator stands in front of the garage door.",
				"It blocks the door, and exhaust drifts into the garage when it opens.", SRC_CPSC, ids))
			break
	# the pad
	if bool((svc["pad"] as Dictionary).get("placed", false)):
		var sl := HouseBackupParts.pad_slope(svc, gfn)
		if not is_nan(sl) and sl > PAD_LEVEL:
			out.append(_issue("pad_level", "warn",
				"The pad is not level: the ground falls %.1f %% under it (2 %% at most)." % (sl * 100.0),
				"Level it, or build it up on the low side: a generator must stand level to run [E].", "", ["pad"]))
	# the cord
	if mount == "portable":
		var cd := _cord_for(doc, svc, gfn) if trial else HouseBackupParts.cord(doc, gfn)
		if not bool(cd.get("ok", false)):
			out.append(_issue("no_inlet", "info", "There is no inlet yet: the generator cannot be plugged in to the house.",
				"Put a generator inlet on an outside wall; a generator is never plugged into a house outlet.", "", ids))
		elif not bool(cd["reaches"]):
			out.append(_issue("cord", "bad",
				"The %s cord does not reach the inlet: %s more is needed." % [_ft_m(float(cd["have"])), _ft_m(float(cd["short"]))],
				"It needs about 15 %% more than the straight line. Plan on 30 ft or more: the generator must stand 20 ft from the house.",
				SRC_CDC, ids))


## The cord with the trial service `svc` laid over the doc.
static func _cord_for(doc: Dictionary, svc: Dictionary, gfn: Callable) -> Dictionary:
	var old: Variant = doc.get(HouseBackupParts.KEY)
	doc[HouseBackupParts.KEY] = svc
	var cd := HouseBackupParts.cord(doc, gfn)
	if old == null:
		doc.erase(HouseBackupParts.KEY)
	else:
		doc[HouseBackupParts.KEY] = old
	return cd


## The ground kept clear in front of each garage door: [{id, poly}].
static func _garage_aprons(doc: Dictionary) -> Array:
	var out: Array = []
	for d: Dictionary in HouseGarage.plan_doors(doc):
		var xf: Transform3D = d["xf"]
		var c := Vector2(xf.origin.x, xf.origin.z)
		var along := Vector2(xf.basis.x.x, xf.basis.x.z)
		var outv := -Vector2(xf.basis.z.x, xf.basis.z.z)
		var hw := float(d.get("door_w", 2.4)) * 0.5 + 0.3
		out.append({"id": str(d["id"]), "poly": PackedVector2Array([c - along * hw, c + along * hw,
			c + along * hw + outv * GARAGE_APRON_M, c - along * hw + outv * GARAGE_APRON_M])})
	for o: Dictionary in HouseGarage.garages(doc):
		var fr := HouseGarage.frame(o)
		if fr.is_empty():
			continue
		var sp := HouseGarage.door_span(o)
		var d: Vector2 = fr["d"]
		var p0: Vector2 = fr["p0"]
		var ov: Vector2 = fr["out"]
		var a := p0 + d * (float(sp[0]) - 0.3)
		var b := p0 + d * (float(sp[1]) + 0.3)
		out.append({"id": str(o.get("id", "")), "poly": PackedVector2Array([a, b, b + ov * GARAGE_APRON_M, a + ov * GARAGE_APRON_M])})
	return out


static func _ft_m(m: float) -> String:
	if m == INF:
		return "far"
	return "%d ft (%.1f m)" % [int(round(m / 0.3048)), m]
