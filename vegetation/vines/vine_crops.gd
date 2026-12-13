class_name VineCrops
extends RefCounted

## Vining and spreading crops: how each one climbs, how long it grows, its
## leaves, flowers and fruit, and the trellis it is usually grown on. Pure data
## (autoload-free), read by VineGrower (the mesh), VineTrellis (the clock) and
## the selftest.
##
## Habit:
##   twine    the stem itself winds round a string or pole (hops, beans, kiwi)
##   tendril  the stem runs along a mesh and holds on with coiled tendrils
##            (grapes, peas, cucumbers, gourds, squash)
##   sprawl   runs over the ground (pumpkin)
## twist: the way a twiner winds seen from above, +1 clockwise, -1 anticlockwise.
##   Hops wind clockwise and Phaseolus beans anticlockwise (Darwin 1875, "The
##   Movements and Habits of Climbing Plants", ch. 1; reviewed in Isnard &
##   Silk 2009, Am. J. Bot. 96:1205). Kiwi (Actinidia) is a twiner; its
##   handedness here is an estimate.
## life:
##   annual   sown every cycle (cycle_days); nothing stays
##   crown    herbaceous perennial: dies to its crown each winter and grows the
##            whole bine again in spring (hops)
##   woody    woody perennial: trunk / cordon / canes stay all year; green
##            shoots, leaves and fruit come back each season (grapes, kiwi)
## Season shares (0..1 of the cycle or of the growing season):
##   mature    the vine has reached its full length (hops reach the top wire
##             about the summer solstice: Neve 1991, "Hops")
##   fruit_from fruit sets (flowers show a little before)
##   ripe_at   fruit colour has turned (veraison for grapes)
##   pick_at   fruit is picked (> 1 = stays on the vine until the end)
##   sen_from  leaves start to yellow; drop_at leaves fall (perennials)
## Perennial seasons by day of year (northern hemisphere; the southern one is
## shifted half a year): bud_doy and season_days. Grapes: budbreak mid-April,
## harvest late Sept, leaf fall early Nov (Jones & Davis 2000, Am. J. Enol.
## Vitic. 51:249, Bordeaux phenology means). Hops: shoots in April, harvest
## late Aug-mid Sept (Neve 1991). Kiwi: budbreak late March, harvest
## Oct-Nov (Ferguson 1984, Hort. Reviews 6:1). The rest of the numbers are
## estimates from growing guides and marked in `est`.

const CROPS := {
	"hops": {"label": "Hops", "latin": "Humulus lupulus", "habit": "twine", "twist": 1,
		"life": "crown", "length_m": 5.8, "internode_m": 0.22, "stem_r": 0.005,
		"leaf": {"shape": "palmate", "lobes": 3, "size_m": 0.13, "phyllo": "opp",
			"color": Color(0.23, 0.42, 0.16), "depth": 0.48, "petiole_m": 0.07},
		"laterals": {"from": 0.35, "every": 2, "len_m": 0.6},
		"flower": {"color": Color(0.7, 0.78, 0.5)},
		"fruit": {"kind": "cone", "len_m": 0.045, "r_m": 0.016, "color": Color(0.72, 0.8, 0.42),
			"unripe": Color(0.42, 0.6, 0.3), "cluster": 3, "on": "laterals"},
		"bud_doy": 100.0, "season_days": 190.0, "mature": 0.38, "fruit_from": 0.52,
		"ripe_at": 0.7, "pick_at": 2.0, "sen_from": 0.8, "drop_at": 0.95,
		"autumn": Color(0.62, 0.55, 0.26), "default_form": "hop_yard", "spacing_m": 1.0,
		"forms": ["hop_yard", "panel", "teepee", "pergola", "climb"],
		"est": ["internode_m", "stem_r", "fruit_from", "ripe_at", "sen_from", "drop_at", "spacing_m"]},
	"grape": {"label": "Grapes", "latin": "Vitis vinifera", "habit": "tendril", "twist": 0,
		"life": "woody", "length_m": 1.25, "internode_m": 0.11, "stem_r": 0.006,
		"leaf": {"shape": "palmate", "lobes": 5, "size_m": 0.16, "phyllo": "alt",
			"color": Color(0.24, 0.44, 0.17), "depth": 0.42, "petiole_m": 0.09},
		"flower": {"color": Color(0.72, 0.76, 0.48)},
		"fruit": {"kind": "bunch", "len_m": 0.16, "r_m": 0.008, "color": Color(0.28, 0.13, 0.3),
			"unripe": Color(0.5, 0.66, 0.3), "cluster": 1, "on": "shoot_base"},
		"bud_doy": 105.0, "season_days": 205.0, "mature": 0.42, "fruit_from": 0.27,
		"ripe_at": 0.56, "pick_at": 0.8, "sen_from": 0.82, "drop_at": 0.97,
		"autumn": Color(0.72, 0.36, 0.14), "default_form": "vineyard", "spacing_m": 1.5,
		"forms": ["vineyard", "pergola", "panel", "tunnel", "climb"],
		"est": ["length_m", "internode_m", "stem_r", "pick_at", "sen_from"]},
	"kiwi": {"label": "Kiwifruit", "latin": "Actinidia deliciosa", "habit": "twine", "twist": -1,
		"life": "woody", "length_m": 1.4, "internode_m": 0.14, "stem_r": 0.006,
		"leaf": {"shape": "round", "lobes": 1, "size_m": 0.15, "phyllo": "alt",
			"color": Color(0.22, 0.4, 0.15), "petiole_m": 0.08},
		"flower": {"color": Color(0.96, 0.94, 0.84)},
		"fruit": {"kind": "egg", "len_m": 0.065, "r_m": 0.026, "color": Color(0.5, 0.38, 0.22),
			"unripe": Color(0.44, 0.42, 0.24), "cluster": 3, "on": "shoot_base"},
		"bud_doy": 85.0, "season_days": 240.0, "mature": 0.4, "fruit_from": 0.3,
		"ripe_at": 0.6, "pick_at": 0.9, "sen_from": 0.88, "drop_at": 0.97,
		"autumn": Color(0.68, 0.58, 0.22), "default_form": "pergola", "spacing_m": 5.0,
		"forms": ["pergola", "tunnel", "panel", "climb"],
		"est": ["twist", "length_m", "internode_m", "stem_r", "fruit_from", "ripe_at", "sen_from"]},
	"bottle_gourd": {"label": "Bottle gourd", "latin": "Lagenaria siceraria", "habit": "tendril", "twist": 0,
		"life": "annual", "length_m": 5.5, "internode_m": 0.16, "stem_r": 0.007,
		"leaf": {"shape": "round", "lobes": 1, "size_m": 0.22, "phyllo": "alt",
			"color": Color(0.26, 0.46, 0.18), "petiole_m": 0.14},
		"laterals": {"from": 0.15, "every": 4, "len_m": 1.6},
		"flower": {"color": Color(0.96, 0.96, 0.9)},
		"fruit": {"kind": "bottle", "len_m": 0.42, "r_m": 0.085, "color": Color(0.5, 0.62, 0.3),
			"unripe": Color(0.42, 0.58, 0.26), "every": 9},
		"cycle_days": 150.0, "mature": 0.55, "fruit_from": 0.42, "ripe_at": 0.7,
		"pick_at": 2.0, "sen_from": 0.88, "drop_at": 1.0,
		"autumn": Color(0.62, 0.56, 0.28), "default_form": "tunnel", "spacing_m": 1.2,
		"forms": ["tunnel", "a_frame", "pergola", "panel", "climb"],
		"est": ["length_m", "internode_m", "stem_r", "fruit_from", "ripe_at", "sen_from", "spacing_m"]},
	"luffa": {"label": "Luffa", "latin": "Luffa aegyptiaca", "habit": "tendril", "twist": 0,
		"life": "annual", "length_m": 5.0, "internode_m": 0.15, "stem_r": 0.006,
		"leaf": {"shape": "palmate", "lobes": 5, "size_m": 0.2, "phyllo": "alt",
			"color": Color(0.22, 0.42, 0.16), "depth": 0.42, "petiole_m": 0.11},
		"laterals": {"from": 0.15, "every": 4, "len_m": 1.4},
		"flower": {"color": Color(0.98, 0.86, 0.2)},
		"fruit": {"kind": "cylinder", "len_m": 0.4, "r_m": 0.04, "color": Color(0.24, 0.4, 0.18),
			"unripe": Color(0.3, 0.48, 0.2), "every": 8},
		"cycle_days": 150.0, "mature": 0.55, "fruit_from": 0.42, "ripe_at": 0.7,
		"pick_at": 2.0, "sen_from": 0.86, "drop_at": 1.0,
		"autumn": Color(0.6, 0.55, 0.28), "default_form": "tunnel", "spacing_m": 1.2,
		"forms": ["tunnel", "a_frame", "panel", "pergola", "climb"],
		"est": ["length_m", "internode_m", "stem_r", "fruit_from", "ripe_at", "sen_from", "spacing_m"]},
	"tromboncino": {"label": "Climbing zucchini (tromboncino)", "latin": "Cucurbita moschata",
		"habit": "tendril", "twist": 0, "life": "annual", "length_m": 4.2, "internode_m": 0.17,
		"stem_r": 0.008,
		"leaf": {"shape": "palmate", "lobes": 5, "size_m": 0.26, "phyllo": "alt",
			"color": Color(0.22, 0.42, 0.16), "depth": 0.28, "petiole_m": 0.16},
		"laterals": {"from": 0.2, "every": 5, "len_m": 1.2},
		"flower": {"color": Color(0.98, 0.72, 0.12)},
		"fruit": {"kind": "trombone", "len_m": 0.5, "r_m": 0.032, "color": Color(0.58, 0.66, 0.34),
			"unripe": Color(0.5, 0.62, 0.3), "every": 8},
		"cycle_days": 110.0, "mature": 0.5, "fruit_from": 0.4, "ripe_at": 0.6,
		"pick_at": 2.0, "sen_from": 0.86, "drop_at": 1.0,
		"autumn": Color(0.62, 0.58, 0.3), "default_form": "tunnel", "spacing_m": 1.0,
		"forms": ["tunnel", "a_frame", "panel", "climb"],
		"est": ["length_m", "internode_m", "stem_r", "fruit_from", "ripe_at", "sen_from", "spacing_m"]},
	"cucumber": {"label": "Cucumber", "latin": "Cucumis sativus", "habit": "tendril", "twist": 0,
		"life": "annual", "length_m": 2.0, "internode_m": 0.1, "stem_r": 0.005,
		"leaf": {"shape": "palmate", "lobes": 3, "size_m": 0.15, "phyllo": "alt",
			"color": Color(0.24, 0.45, 0.17), "depth": 0.22, "petiole_m": 0.09},
		"laterals": {"from": 0.25, "every": 4, "len_m": 0.6},
		"flower": {"color": Color(0.98, 0.84, 0.18)},
		"fruit": {"kind": "cylinder", "len_m": 0.2, "r_m": 0.022, "color": Color(0.16, 0.34, 0.14),
			"unripe": Color(0.28, 0.46, 0.2), "every": 5},
		"cycle_days": 90.0, "mature": 0.55, "fruit_from": 0.45, "ripe_at": 0.55,
		"pick_at": 2.0, "sen_from": 0.85, "drop_at": 1.0,
		"autumn": Color(0.62, 0.58, 0.28), "default_form": "a_frame", "spacing_m": 0.45,
		"forms": ["a_frame", "panel", "tunnel", "climb"],
		"est": ["length_m", "internode_m", "stem_r", "fruit_from", "ripe_at", "sen_from"]},
	"squash_vine": {"label": "Butternut squash (trellised)", "latin": "Cucurbita moschata",
		"habit": "tendril", "twist": 0, "life": "annual", "length_m": 3.6, "internode_m": 0.17,
		"stem_r": 0.008,
		"leaf": {"shape": "palmate", "lobes": 5, "size_m": 0.26, "phyllo": "alt",
			"color": Color(0.21, 0.4, 0.15), "depth": 0.28, "petiole_m": 0.17},
		"laterals": {"from": 0.25, "every": 5, "len_m": 1.0},
		"flower": {"color": Color(0.98, 0.7, 0.12)},
		"fruit": {"kind": "butternut", "len_m": 0.24, "r_m": 0.06, "color": Color(0.86, 0.66, 0.38),
			"unripe": Color(0.5, 0.6, 0.32), "every": 9},
		"cycle_days": 120.0, "mature": 0.5, "fruit_from": 0.42, "ripe_at": 0.72,
		"pick_at": 2.0, "sen_from": 0.86, "drop_at": 1.0,
		"autumn": Color(0.62, 0.58, 0.3), "default_form": "tunnel", "spacing_m": 1.0,
		"forms": ["tunnel", "a_frame", "ground", "climb"],
		"est": ["length_m", "internode_m", "stem_r", "fruit_from", "ripe_at", "sen_from", "spacing_m"]},
	"pumpkin": {"label": "Pumpkin", "latin": "Cucurbita maxima", "habit": "sprawl", "twist": 0,
		"life": "annual", "length_m": 5.0, "internode_m": 0.2, "stem_r": 0.011,
		"leaf": {"shape": "palmate", "lobes": 5, "size_m": 0.3, "phyllo": "alt",
			"color": Color(0.21, 0.4, 0.15), "depth": 0.28, "petiole_m": 0.3},
		"laterals": {"from": 0.2, "every": 5, "len_m": 1.8},
		"flower": {"color": Color(0.98, 0.7, 0.12)},
		"fruit": {"kind": "pumpkin", "len_m": 0.32, "r_m": 0.2, "color": Color(0.92, 0.48, 0.1),
			"unripe": Color(0.36, 0.5, 0.22), "every": 14},
		"cycle_days": 120.0, "mature": 0.5, "fruit_from": 0.38, "ripe_at": 0.75,
		"pick_at": 2.0, "sen_from": 0.85, "drop_at": 1.0,
		"autumn": Color(0.6, 0.56, 0.3), "default_form": "ground", "spacing_m": 2.0,
		"forms": ["ground"],
		"est": ["length_m", "internode_m", "stem_r", "fruit_from", "ripe_at", "sen_from"]},
	"pole_bean": {"label": "Pole beans", "latin": "Phaseolus vulgaris", "habit": "twine", "twist": -1,
		"life": "annual", "length_m": 2.4, "internode_m": 0.12, "stem_r": 0.003,
		"leaf": {"shape": "trifoliate", "lobes": 3, "size_m": 0.12, "phyllo": "alt",
			"color": Color(0.24, 0.46, 0.17), "petiole_m": 0.08},
		"flower": {"color": Color(0.88, 0.72, 0.92)},
		"fruit": {"kind": "pod", "len_m": 0.16, "r_m": 0.006, "color": Color(0.36, 0.6, 0.2),
			"unripe": Color(0.42, 0.62, 0.24), "every": 2, "cluster": 2},
		"cycle_days": 90.0, "mature": 0.55, "fruit_from": 0.5, "ripe_at": 0.56,
		"pick_at": 2.0, "sen_from": 0.85, "drop_at": 1.0,
		"autumn": Color(0.64, 0.6, 0.3), "default_form": "teepee", "spacing_m": 0.3,
		"forms": ["teepee", "panel", "a_frame", "tunnel", "climb"],
		"est": ["internode_m", "stem_r", "ripe_at", "sen_from"]},
	"pea": {"label": "Peas", "latin": "Pisum sativum", "habit": "tendril", "twist": 0,
		"life": "annual", "length_m": 1.5, "internode_m": 0.07, "stem_r": 0.003,
		"leaf": {"shape": "pinnate", "lobes": 4, "size_m": 0.06, "phyllo": "alt",
			"color": Color(0.3, 0.5, 0.36), "petiole_m": 0.05},
		# Peas branch from the lower nodes: a few side stems a plant.
		"laterals": {"from": 0.05, "every": 9, "len_m": 0.6},
		"flower": {"color": Color(0.97, 0.97, 0.94)},
		"fruit": {"kind": "pod", "len_m": 0.08, "r_m": 0.007, "color": Color(0.38, 0.6, 0.26),
			"unripe": Color(0.44, 0.64, 0.3), "every": 3, "cluster": 2},
		"cycle_days": 80.0, "mature": 0.65, "fruit_from": 0.6, "ripe_at": 0.66,
		"pick_at": 2.0, "sen_from": 0.85, "drop_at": 1.0,
		"autumn": Color(0.68, 0.62, 0.34), "default_form": "pea_fence", "spacing_m": 0.1,
		"forms": ["pea_fence", "panel", "a_frame", "climb"],
		"est": ["internode_m", "stem_r", "fruit_from", "ripe_at", "sen_from", "laterals"]},
}


## Fresh harvest per vine per season, kg (hops: dried cones per bine). Every
## figure is an ESTIMATE from common garden and grower ranges, not a
## measurement; the drawn fruit is a token share of the real crop (a hop bine
## carries thousands of cones), so the harvest is not counted from it.
##   hops          0.25 kg dry cones a bine (1-2 lb a hill of two to four bines)
##   grape         4 kg a vine (VSP wine rows, about 2-6 kg)
##   kiwi          25 kg a vine (a mature pergola vine, 20-50 kg)
##   bottle_gourd  6 kg (4-8 gourds of about 1 kg)
##   luffa         3 kg picked young
##   tromboncino   8 kg picked young
##   cucumber      4 kg
##   squash_vine   5 kg (winter squash)
##   pumpkin       8 kg
##   pole_bean     0.5 kg of pods
##   pea           0.12 kg of pods
const YIELD_KG := {"hops": 0.25, "grape": 4.0, "kiwi": 25.0, "bottle_gourd": 6.0, "luffa": 3.0,
	"tromboncino": 8.0, "cucumber": 4.0, "squash_vine": 5.0, "pumpkin": 8.0, "pole_bean": 0.5,
	"pea": 0.12}


static func yield_kg_per_vine(id: String) -> float:
	return float(YIELD_KG.get(id, 1.0))


## Edible kcal per kg of what is picked, fresh (the yields above are fresh
## fruit or pods). est: USDA FoodData Central typical raw values, rounded;
## squash_vine is a winter squash, pole_bean green pods, pea snap-pea pods.
## Hop cones are a flavouring, not food: 0.
const KCAL_PER_KG := {"hops": 0.0, "grape": 690.0, "kiwi": 610.0, "bottle_gourd": 140.0,
	"luffa": 200.0, "tromboncino": 170.0, "cucumber": 150.0, "squash_vine": 450.0,
	"pumpkin": 260.0, "pole_bean": 310.0, "pea": 420.0}


## Kcal per kg of a vine crop's harvest; -1 when the crop has no row.
static func kcal_per_kg(id: String) -> float:
	return float(KCAL_PER_KG.get(id, -1.0))


## The share of a season over which the crop is picked: from when the first
## fruit is ripe to when picking ends (the leaves turning for crops left on
## the vine). [start, end] as season shares.
static func harvest_window(id: String) -> Vector2:
	var c := info(id)
	var a := float(c["ripe_at"])
	var b := minf(minf(float(c["pick_at"]), 1.0), maxf(float(c["sen_from"]) + 0.08, a + 0.05))
	if float(c["pick_at"]) <= 1.0:
		b = float(c["pick_at"])
	return Vector2(a, maxf(b, a + 0.02))


## Season length in hours (an annual's cycle, a perennial's bud-to-fall).
static func season_hours(id: String) -> float:
	var c := info(id)
	if str(c["life"]) == "annual":
		return maxf(float(c.get("cycle_days", 100.0)), 1.0) * 24.0
	return maxf(float(c.get("season_days", 200.0)), 1.0) * 24.0


## The harvest rate now, kg per hour, for a trellis whose season yield is
## `yield_kg`: spread evenly over the picking window, 0 outside it.
static func harvest_kg_h(id: String, yield_kg: float, planted_age_days: float, doy: float,
		lat_deg: float) -> float:
	var f := season_f(id, planted_age_days, doy, lat_deg)
	if f < 0.0 or f > 1.0 or yield_kg <= 0.0:
		return 0.0
	var w := harvest_window(id)
	if f < w.x or f > w.y:
		return 0.0
	return yield_kg / ((w.y - w.x) * season_hours(id))


## A word for a trellis's node outside its picking window.
static func harvest_note(id: String, f: float) -> String:
	if f < 0.0:
		return "not planted"
	if f > 1.0:
		return "dormant"
	if f < harvest_window(id).x:
		return "growing"
	return "picked"


static func ids() -> Array:
	var out := CROPS.keys()
	out.sort()
	return out


static func has(id: String) -> bool:
	return CROPS.has(id)


static func info(id: String) -> Dictionary:
	return CROPS.get(id, CROPS["bottle_gourd"])


static func label(id: String) -> String:
	return str(info(id)["label"])


static func is_perennial(id: String) -> bool:
	return str(info(id)["life"]) != "annual"


## Where in its season a crop stands, 0..1; > 1 (or < 0) = dormant / not
## planted. Annuals count cycle by cycle from the hour they were planted;
## perennials follow the calendar (day of year, the southern hemisphere half a
## year on).
static func season_f(id: String, planted_age_days: float, doy: float, lat_deg: float) -> float:
	var c := info(id)
	if planted_age_days < 0.0:
		return -1.0
	if str(c["life"]) == "annual":
		var cyc := maxf(float(c.get("cycle_days", 100.0)), 1.0)
		return fposmod(planted_age_days, cyc) / cyc
	var d := doy
	if lat_deg < 0.0:
		d = fposmod(doy + 182.5, 365.0)
	var f := (d - float(c.get("bud_doy", 100.0))) / maxf(float(c.get("season_days", 200.0)), 1.0)
	if f < 0.0:
		return 1.5   # still dormant this year
	return f if f <= 1.0 else 1.5
