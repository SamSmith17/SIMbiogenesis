class_name NetLook
extends RefCounted
## How a Network Designer device LOOKS: one description both the 3D builder
## (NetBuilder) and the 2D icons (scenes/ui/netlab_icon_draw.gd) draw from, so
## a switch reads as the same switch in the studio, the world and the diagram.
##
## of(row) → {
##   shape   desk | rack | cube | puck | tall_puck | dish | panel | sector |
##           starlink | starlink_mini | modem | ont | brick | sbc | minipc |
##           nas | tower | laptop | tablet | board | camera | cam_cube | flex,
##   body, face, trim: Color   (shell, front panel, accents)
##   led: Color                (status light when it is up)
##   led_ring: bool            (a light ring, UniFi APs)
##   antennas: int             (dipole rods on a router / modem)
##   dish_mm: float            (reflector diameter, dish shape)
##   screen: bool              (a small front screen: UCG, UDR, UDM Pro)
##   vents: bool, bays: int    (vent slots on top, drive bays on the front)
##   text: String              (the model as printed on the case)
## }
## A row's own `look` keys win over everything inferred here.
##
## Pure and autoload-free.

const SHAPES := ["desk", "rack", "cube", "puck", "tall_puck", "dish", "panel", "sector", "starlink",
	"starlink_mini", "modem", "ont", "brick", "sbc", "minipc", "nas", "tower", "laptop", "tablet",
	"board", "camera", "cam_cube", "flex"]

const BODY := {
	"white": Color(0.93, 0.93, 0.92), "black": Color(0.11, 0.115, 0.125), "dark": Color(0.2, 0.21, 0.23),
	"grey": Color(0.56, 0.58, 0.61), "silver": Color(0.74, 0.76, 0.78), "red": Color(0.78, 0.12, 0.16),
	"green": Color(0.08, 0.36, 0.18), "yellow": Color(0.95, 0.78, 0.18), "pcb": Color(0.05, 0.32, 0.16), "blue_pcb": Color(0.08, 0.2, 0.45),
}
const LED_UNIFI := Color(0.35, 0.68, 1.0)
const LED_GREEN := Color(0.3, 1.0, 0.45)
const LED_WHITE := Color(0.95, 0.97, 1.0)
const LED_AMBER := Color(1.0, 0.7, 0.2)
const LED_OFF := Color(0.22, 0.24, 0.26)
const LED_ERR := Color(1.0, 0.25, 0.2)


static func of(row: Dictionary) -> Dictionary:
	var look: Dictionary = row.get("look", {}) as Dictionary
	var cls := str(row.get("class", ""))
	var id := str(row.get("id", ""))
	var line := str(row.get("line", ""))
	var ant := str(look.get("antenna", ""))
	var mount: Array = row.get("mount", []) as Array
	var out := {"shape": _shape(row, look, cls, id, ant, mount), "antennas": 0, "dish_mm": 0.0,
		"screen": false, "vents": false, "bays": 0, "led_ring": false,
		"text": str(row.get("model", ""))}
	var body_key := str(look.get("body", "white"))
	var body: Color = BODY.get(body_key, BODY["white"])
	out["body"] = body
	var light := body.get_luminance() > 0.5
	out["face"] = body.darkened(0.08) if light else body.lightened(0.06)
	out["trim"] = Color(0.18, 0.19, 0.21) if light else Color(0.32, 0.33, 0.36)
	out["led"] = LED_UNIFI if line == "UniFi" else (LED_WHITE if line == "Starlink" else LED_GREEN)
	match str(out["shape"]):
		"puck", "tall_puck":
			out["led_ring"] = line == "UniFi"
		"modem":
			out["antennas"] = 2
		"rack", "desk", "flex", "minipc", "tower", "nas":
			out["vents"] = true
		"dish":
			out["dish_mm"] = 400.0
	if cls == "server" and str(out["shape"]) == "rack":
		out["bays"] = 4
	if str(out["shape"]) == "nas":
		out["bays"] = 2
	for k in look:
		if k in ["antenna", "body"]:
			continue
		out[k] = look[k]
	if look.has("body"):
		out["body"] = body
	return out


static func _shape(row: Dictionary, look: Dictionary, cls: String, id: String, ant: String, mount: Array) -> String:
	if look.has("shape") and str(look["shape"]) in SHAPES:
		return str(look["shape"])
	match ant:
		"dish":
			return "dish"
		"panel":
			return "panel"
		"sector":
			return "sector"
		"starlink":
			return "starlink_mini" if id.contains("mini") else "starlink"
	var rack := "rack_19" in mount and float((row.get("size_mm", [0]) as Array)[0]) >= 400.0
	match cls:
		"ap", "mesh_ap":
			return "tall_puck" if cls == "mesh_ap" and bool(row.get("outdoor", false)) else "puck"
		"injector", "poe_adapter", "splitter":
			return "brick"
		"server":
			if rack:
				return "rack"
			if id.contains("rpi"):
				return "sbc"
			return "minipc"
		"computer":
			if id.contains("desktop"):
				return "tower"
			return "laptop"
		"board":
			return "board"
		"camera":
			return "camera"
		"modem":
			return "ont"
		"uplink":
			return "modem" if (row.get("wifi_bands", []) as Array).size() > 0 else "ont"
		"router", "gateway":
			if rack:
				return "rack"
			return "modem" if (row.get("wifi_bands", []) as Array).size() > 0 else "desk"
		"switch":
			if rack:
				return "rack"
			return "flex" if bool(row.get("outdoor", false)) else "desk"
		"station", "ptp_radio", "ptmp_ap":
			return "panel"
	return "desk"


## The colour a status light shows: lit when up, red on a fault, dark when off.
static func led_for(look: Dictionary, state: String) -> Color:
	match state:
		"ok":
			return look.get("led", LED_GREEN)
		"warn":
			return LED_AMBER
		"error":
			return LED_ERR
	return LED_OFF
