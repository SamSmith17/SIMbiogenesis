class_name RoadRules
extends RefCounted

## What OSM's road tags mean for a vehicle (F-041 P7). Pure.
##
## Class speeds are typical urban figures (a box truck in town, not the
## legal limit on an open road); a mapped `maxspeed` lowers them, never
## raises them. Penalties make the route prefer bigger roads, as a driver
## with directions would. All of these are estimates.

## km/h by highway class.
const CLASS_KMH := {
	"motorway": 90.0, "motorway_link": 50.0,
	"trunk": 70.0, "trunk_link": 40.0,
	"primary": 50.0, "primary_link": 40.0,
	"secondary": 50.0, "secondary_link": 35.0,
	"tertiary": 40.0, "tertiary_link": 30.0,
	"unclassified": 30.0, "residential": 30.0, "road": 30.0,
	"living_street": 7.0, "service": 15.0, "track": 15.0,
	"busway": 30.0, "festival": 15.0,
}

## How "big" a class is (the road a vehicle would come in on).
const CLASS_RANK := {
	"motorway": 9, "trunk": 8, "primary": 7, "secondary": 6, "tertiary": 5,
	"motorway_link": 5, "trunk_link": 5, "primary_link": 5, "secondary_link": 4,
	"tertiary_link": 4, "unclassified": 3, "residential": 3, "road": 3,
	"busway": 2, "living_street": 2, "service": 2, "track": 1, "festival": 1,
}

## Travel-time multiplier per class (a driver avoids small roads).
const CLASS_PENALTY := {
	"residential": 1.2, "unclassified": 1.2, "road": 1.3, "service": 1.6,
	"track": 2.0, "living_street": 2.5, "busway": 3.0, "festival": 1.5,
}

## Never driven.
const NOT_FOR_CARS := ["footway", "path", "pedestrian", "steps", "cycleway", "bridleway",
	"corridor", "construction", "proposed", "platform", "elevator", "escape",
	"raceway", "bus_stop", "via_ferrata", "abandoned", "disused", "razed"]

## Not walked (P11's walkers share the graph in "foot" mode).
const NOT_FOR_FEET := ["motorway", "motorway_link", "trunk_link", "primary_link", "secondary_link",
	"tertiary_link", "construction", "proposed",
	"raceway", "abandoned", "disused", "razed"]

const DESTINATION_COST := 3.0

## Countries that drive on the left, as [lat_min, lat_max, lon_min, lon_max].
## A small table: the boxes are rough, and an overlap with a right-hand
## neighbour is decided by the first box that holds the point.
const LEFT_HAND := [
	[49.8, 61.0, -8.7, 1.8],     # Great Britain
	[51.3, 55.5, -10.7, -5.4],   # Ireland, Northern Ireland
	[24.0, 46.0, 122.9, 146.0],  # Japan
	[-44.0, -9.0, 112.0, 154.0], # Australia
	[-47.5, -34.0, 166.0, 179.0],# New Zealand
	[6.0, 36.0, 68.0, 97.5],     # India, Nepal, Bangladesh, Sri Lanka
	[-35.0, -22.0, 16.0, 33.0],  # South Africa, Lesotho, Eswatini, Botswana
	[-22.5, -15.5, 25.0, 33.1],  # Zimbabwe
	[-5.0, 5.0, 29.0, 42.0],     # Kenya, Uganda, Tanzania (north)
	[5.5, 20.5, 97.5, 105.7],    # Thailand
	[-1.5, 7.5, 99.5, 119.5],    # Malaysia, Singapore, Brunei
	[-11.0, 6.0, 95.0, 141.0],   # Indonesia
	[22.1, 22.6, 113.8, 114.5],  # Hong Kong, Macau
	[17.6, 18.6, -78.4, -76.1],  # Jamaica
	[34.5, 35.8, 32.2, 34.7],    # Cyprus
	[35.7, 36.1, 14.1, 14.6],    # Malta
]


static func highway_of(tags: Dictionary, fallback: String = "residential") -> String:
	return str(tags.get("highway", fallback))


## Whether a vehicle may drive this way at all (mode "car") or a person may
## walk it ("foot").
static func allowed(tags: Dictionary, mode: String = "car") -> bool:
	var hw := highway_of(tags)
	if mode == "foot":
		if NOT_FOR_FEET.has(hw):
			return false
		var fa := str(tags.get("foot", tags.get("access", ""))).to_lower()
		return not (fa == "no" or fa == "private")
	if NOT_FOR_CARS.has(hw):
		return false
	if is_tunnel(tags):
		return false
	var mv := _vehicle_access(tags)
	return mv != "no" and mv != "private" and mv != "agricultural" and mv != "forestry"


## A tunnel is left out: its line crosses the ground above it.
static func is_tunnel(tags: Dictionary) -> bool:
	var t := str(tags.get("tunnel", "no")).to_lower()
	return t != "no" and t != "" and t != "false"


## Destination-only traffic (the convoy is destination traffic: allowed, but
## a route through avoids it).
static func destination_only(tags: Dictionary) -> bool:
	var mv := _vehicle_access(tags)
	return mv == "destination" or mv == "delivery" or mv == "customers"


## The most specific access tag for a motor vehicle.
static func _vehicle_access(tags: Dictionary) -> String:
	for k in ["motorcar", "motor_vehicle", "vehicle", "access"]:
		if tags.has(k):
			return str(tags[k]).to_lower().strip_edges()
	return ""


## 1 = only along the way's direction, -1 = only against it, 0 = both.
static func oneway(tags: Dictionary) -> int:
	var o := str(tags.get("oneway", "")).to_lower().strip_edges()
	if o == "yes" or o == "true" or o == "1":
		return 1
	if o == "-1" or o == "reverse":
		return -1
	if o == "no" or o == "false" or o == "0" or o == "alternating" or o == "reversible":
		return 0
	var j := str(tags.get("junction", "")).to_lower()
	if j == "roundabout" or j == "circular":
		return 1
	var hw := highway_of(tags)
	if hw == "motorway" or hw == "motorway_link":
		return 1
	return 0


## A mapped speed limit in m/s, NAN when none (or "none": no limit).
static func maxspeed_ms(tags: Dictionary) -> float:
	if not tags.has("maxspeed"):
		return NAN
	return parse_maxspeed(str(tags["maxspeed"]))


static func parse_maxspeed(raw: String) -> float:
	var s := raw.strip_edges().to_lower()
	if s.contains(";"):
		s = s.get_slice(";", 0).strip_edges()
	if s.is_empty() or s == "none" or s == "signals" or s == "variable":
		return NAN
	if s == "walk" or s.ends_with(":walk") or s.ends_with("living_street"):
		return 7.0 / 3.6
	# "DE:zone20", "DE:zone:30", "zone30".
	var zi := s.find("zone")
	if zi >= 0:
		var tail := s.substr(zi + 4).trim_prefix(":")
		var zv := tail.to_float()
		if zv > 0.0:
			return zv / 3.6
	# Country implicit limits ("DE:urban", "GB:nsl_single" …).
	if s.contains(":"):
		var kind := s.get_slice(":", 1)
		if kind.begins_with("urban"):
			return 50.0 / 3.6
		if kind.begins_with("rural"):
			return 100.0 / 3.6
		if kind.begins_with("motorway"):
			return 130.0 / 3.6
		if kind.begins_with("nsl_single"):
			return 60.0 * 1.609344 / 3.6
		if kind.begins_with("nsl_dual"):
			return 70.0 * 1.609344 / 3.6
		return NAN
	var mph := s.contains("mph")
	var knots := s.contains("knot")
	var v := s.replace("mph", "").replace("km/h", "").replace("kmh", "").replace("knots", "") \
		.strip_edges().to_float()
	if v <= 0.0:
		return NAN
	if mph:
		return v * 1.609344 / 3.6
	if knots:
		return v * 1.852 / 3.6
	return v / 3.6


## The speed a vehicle drives this way at (m/s): the class's, lowered by a
## mapped limit.
static func speed_ms(tags: Dictionary, cls: String = "") -> float:
	var c := cls if not cls.is_empty() else highway_of(tags)
	var v := float(CLASS_KMH.get(c, 30.0)) / 3.6
	var m := maxspeed_ms(tags)
	if not is_nan(m):
		v = minf(v, m)
	return maxf(v, 1.0)


static func rank(cls: String) -> int:
	return int(CLASS_RANK.get(cls, 2))


static func penalty(cls: String) -> float:
	return float(CLASS_PENALTY.get(cls, 1.0))


## Lanes in the vehicle's direction.
static func lanes_per_direction(tags: Dictionary, ow: int) -> int:
	var hw := highway_of(tags)
	if ow != 0:
		for k in ["lanes:forward", "lanes"]:
			if tags.has(k):
				return maxi(1, str(tags[k]).to_int())
		return 1 if hw != "motorway" else 2
	if tags.has("lanes:forward"):
		return maxi(1, str(tags["lanes:forward"]).to_int())
	if tags.has("lanes"):
		return maxi(1, str(tags["lanes"]).to_int() / 2)
	return 1


## Whether traffic keeps to the left at this place.
static func drives_left(lat: float, lon: float) -> bool:
	for b in LEFT_HAND:
		var r: Array = b
		if lat >= float(r[0]) and lat <= float(r[1]) and lon >= float(r[2]) and lon <= float(r[3]):
			return true
	return false


## The street-parking tags kept on an edge for P8 (`parking:*`).
static func parking_tags(tags: Dictionary) -> Dictionary:
	var out := {}
	for k in tags:
		var ks := str(k)
		if ks.begins_with("parking:") or ks == "parking" or ks == "restriction":
			out[ks] = str(tags[k])
	return out
