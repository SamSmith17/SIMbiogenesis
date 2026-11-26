class_name NetPoe
extends RefCounted
## Power over Ethernet: the standards, what works with what, and what the
## cable costs (plans/NETWORK_DESIGNER_PLAN.md §2.3).
##
## Standards (PSE = the port that sends power, PD = the device it powers):
##   af   802.3af Type 1: 15.4 W at the PSE, 12.95 W at the PD, 44-57 V
##   at   802.3at Type 2: 30 W / 25.5 W, 50-57 V
##   bt3  802.3bt Type 3: 60 W / 51 W, 50-57 V
##   bt4  802.3bt Type 4: 90 W / 71.3 W, 52-57 V
##   passive24 / passive27 / passive48: a fixed voltage, ALWAYS ON (no
##        handshake); the brick's rating is the limit.
## An 802.3 PSE first checks the PD's signature before sending power, which
## is why it will not power a passive-only device.
##
## Pure and autoload-free.

const STD := {
	"af": {"label": "802.3af (PoE)", "pse_w": 15.4, "pd_w": 12.95, "v": [44.0, 57.0], "ieee": true, "rank": 1},
	"at": {"label": "802.3at (PoE+)", "pse_w": 30.0, "pd_w": 25.5, "v": [50.0, 57.0], "ieee": true, "rank": 2},
	"bt3": {"label": "802.3bt Type 3 (PoE++)", "pse_w": 60.0, "pd_w": 51.0, "v": [50.0, 57.0], "ieee": true, "rank": 3},
	"bt4": {"label": "802.3bt Type 4 (PoE++)", "pse_w": 90.0, "pd_w": 71.3, "v": [52.0, 57.0], "ieee": true, "rank": 4},
	"passive24": {"label": "24 V passive PoE", "v_nom": 24.0, "ieee": false},
	"passive27": {"label": "27 V passive PoE", "v_nom": 27.0, "ieee": false},
	"passive48": {"label": "48 V passive PoE", "v_nom": 48.0, "ieee": false},
}

## How much higher than its range a passive device takes before it is
## damaged (an estimate: most bricks and devices tolerate about 10 %).
const OVERVOLT_TOL := 1.1


static func label(std: String) -> String:
	return str((STD.get(std, {}) as Dictionary).get("label", std))


static func is_ieee(std: String) -> bool:
	return bool((STD.get(std, {}) as Dictionary).get("ieee", false))


## The best IEEE standard a list offers (by rank), or "".
static func best_ieee(stds: Array) -> String:
	var best := ""
	var rank := 0
	for s in stds:
		var r := int((STD.get(str(s), {}) as Dictionary).get("rank", 0))
		if r > rank:
			rank = r
			best = str(s)
	return best


## The lowest IEEE standard a PD accepts (what it needs at minimum).
static func min_ieee(stds: Array) -> String:
	var best := ""
	var rank := 99
	for s in stds:
		var r := int((STD.get(str(s), {}) as Dictionary).get("rank", 0))
		if r > 0 and r < rank:
			rank = r
			best = str(s)
	return best


static func passive_of(stds: Array) -> String:
	for s in stds:
		if str(s).begins_with("passive"):
			return str(s)
	return ""


## Watts a PSE port can send for `std` (the port's own max_w caps it).
static func pse_w(std: String, port_max_w: float = INF) -> float:
	var d: Dictionary = STD.get(std, {}) as Dictionary
	var w := float(d.get("pse_w", port_max_w))
	return minf(w, port_max_w)


## Watts a PD can draw on `std` (passive: the port's own limit).
static func pd_w(std: String, port_max_w: float = INF) -> float:
	var d: Dictionary = STD.get(std, {}) as Dictionary
	if d.has("pd_w"):
		return minf(float(d["pd_w"]), port_max_w)
	return port_max_w


static func volts(std: String) -> float:
	var d: Dictionary = STD.get(std, {}) as Dictionary
	if d.has("v_nom"):
		return float(d["v_nom"])
	var v: Array = d.get("v", [48.0, 48.0]) as Array
	return (float(v[0]) + float(v[1])) * 0.5


## What happens when a PSE port offering `pse` (a list of standards) feeds
## a device whose PoE input is `pd_in` ({std: [..], v: [min, max]}, or {} for
## a device with no PoE input). `need_w` = the device's max draw.
## → {ok, powered, level "" | info | warn | error, code, std, why}
##   powered = the device gets power from this port.
static func compat(pse: Array, pd_in: Dictionary, need_w: float = 0.0, port_max_w: float = INF) -> Dictionary:
	var pse_passive := passive_of(pse)
	var pse_ieee := best_ieee(pse)
	if pd_in.is_empty():
		if pse_passive != "" and pse_ieee == "":
			return _r(false, false, "error", "poe_passive_into_plain", pse_passive,
				"Passive PoE is always on; a device not made for it can be damaged.")
		return _r(true, false, "", "", "", "")
	var pd: Array = pd_in.get("std", []) as Array
	var v: Array = pd_in.get("v", [0.0, 0.0]) as Array
	# IEEE on both sides.
	var pd_min := min_ieee(pd)
	if pse_ieee != "" and pd_min != "":
		var pr := int((STD[pse_ieee] as Dictionary)["rank"])
		var best_pd := best_ieee(pd)
		var use := pse_ieee if int((STD[pse_ieee] as Dictionary)["rank"]) <= int((STD[best_pd] as Dictionary)["rank"]) else best_pd
		var avail := pd_w(use, port_max_w)
		if pr < int((STD[pd_min] as Dictionary)["rank"]):
			return _r(false, false, "error", "poe_port_max", use,
				"This port gives %s; the device needs %s." % [label(pse_ieee), label(pd_min)])
		if need_w > avail + 0.01:
			return _r(false, false, "error", "poe_port_max", use,
				"This port gives up to %s; the device can draw %s." % [UiText.num(avail, "W"), UiText.num(need_w, "W")])
		return _r(true, true, "", "", use, "")
	# Passive on both sides.
	var pd_passive := passive_of(pd)
	if pse_passive != "" and (pd_passive != "" or pd_min == ""):
		var pv := volts(pse_passive)
		var vmin := float(v[0]) if v.size() > 0 else volts(pd_passive)
		var vmax := float(v[1]) if v.size() > 1 else vmin
		if pd_passive == "" and pd_min == "":
			return _r(false, false, "error", "poe_passive_into_plain", pse_passive,
				"Passive PoE is always on; a device not made for it can be damaged.")
		if pv > vmax * OVERVOLT_TOL:
			return _r(false, false, "error", "poe_overvolt", pse_passive,
				"%s into a device made for %s will damage it." % [label(pse_passive), UiText.num(vmax, "V")])
		if pv < vmin * 0.9:
			return _r(false, false, "error", "poe_std_mismatch", pse_passive,
				"%s is too low for this device (it needs %s)." % [label(pse_passive), UiText.num(vmin, "V")])
		if need_w > port_max_w + 0.01:
			return _r(false, false, "error", "poe_port_max", pse_passive,
				"This port gives up to %s; the device can draw %s." % [UiText.num(port_max_w, "W"), UiText.num(need_w, "W")])
		return _r(true, true, "", "", pse_passive, "")
	# IEEE PSE, passive-only PD: the handshake fails, no power.
	if pse_ieee != "" and pd_min == "" and pd_passive != "":
		return _r(false, false, "error", "poe_std_mismatch", pse_ieee,
			"This device takes %s; this port only speaks %s, so it will not turn on. Use an Instant 802.3af adapter or a %s injector." % [label(pd_passive), label(pse_ieee), label(pd_passive)])
	# Passive PSE, IEEE-only PD.
	if pse_passive != "" and pd_min != "":
		var lowv := volts(pse_passive) < 44.0
		return _r(false, false, "error", "poe_std_mismatch", pse_passive,
			("%s is below the 802.3 range; the device will not power up (or will power up and drop out)." if lowv
				else "%s into an 802.3 device: it skips the handshake and may damage it.") % label(pse_passive))
	return _r(true, false, "", "", "", "")


static func _r(ok: bool, powered: bool, level: String, code: String, std: String, why: String) -> Dictionary:
	return {"ok": ok, "powered": powered, "level": level, "code": code, "std": std, "why": why}


## Watts lost in the cable carrying `pd_w` to the device on `std` over
## `length_m`: I = P / V at the device, loss = I² R, R = r_loop_per_m × L
## (two pairs, see NetCatalog.CABLES).
static func cable_loss_w(std: String, pd_w_draw: float, length_m: float, r_loop_per_m: float = 0.084) -> float:
	if pd_w_draw <= 0.0 or length_m <= 0.0:
		return 0.0
	var vv := volts(std)
	var i := pd_w_draw / maxf(vv, 1.0)
	return i * i * r_loop_per_m * length_m
