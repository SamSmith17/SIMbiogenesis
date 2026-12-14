class_name VillagePrices
extends RefCounted

## What things cost and how long they take to arrive (F-056 Year One).
##
## Order of trust: a price written on the project itself, then the presets'
## own `cost` (component_presets.gd), then this table, then a flat estimate.
## Every row says where its number comes from; "estimate" means nobody has
## checked it against a quote. 2024–2025 US dollars, delivered to a rural
## Southern California site.

const SOURCE_PROJECT := "project"
const SOURCE_PRESET := "preset"
const SOURCE_TABLE := "table"
const SOURCE_ESTIMATE := "estimate"

## price key -> {usd, lead_days, unit, source, note}
const TABLE := {
	# A 20 m (66 ft) 6V dome of 1" EMT glazed with 8 mm twin-wall polycarbonate:
	# ~630 m² of sheet at ~$30/m² (twin-wall sells near $2.5–4 / ft²), ~1 km of
	# EMT (~$1/ft), hubs, fasteners, a ring footing, doors and vents. Kit domes
	# of 26–33 ft from Growing Spaces list at $30–50k, so a 66 ft owner-built
	# dome near $28k is plausible. Estimate.
	"greenhouse_dome": {"usd": 28000.0, "lead_days": 35, "unit": "dome", "source": SOURCE_ESTIMATE,
		"note": "polycarbonate, EMT, hubs, footing, door (owner-built)"},
	# Five galvanised keyhole rings, soil and compost fill, drip lines. Estimate.
	"keyhole_beds": {"usd": 3500.0, "lead_days": 14, "unit": "set", "source": SOURCE_ESTIMATE,
		"note": "galvanised ring beds, fill, drip"},
	# FarmBot Genesis XL v1.7 lists near $4,300 (farm.bot, 2024); the radial arm
	# for a keyhole dome is a custom build, priced like an XL. Estimate.
	"farmbot": {"usd": 4500.0, "lead_days": 21, "unit": "robot", "source": SOURCE_TABLE,
		"note": "FarmBot Genesis XL class"},
	# A StarShade tiny house: lumber frame, plywood walls, deck, door, roofing,
	# hardware (LinkageBom on the Hex preset prices the frame near $3–4k; walls,
	# deck and door add the rest). Estimate.
	"tiny_house": {"usd": 7500.0, "lead_days": 10, "unit": "house", "source": SOURCE_ESTIMATE,
		"note": "StarShade Hex frame, plywood walls, deck, door"},
	"tiny_house_couple": {"usd": 10500.0, "lead_days": 10, "unit": "house", "source": SOURCE_ESTIMATE,
		"note": "one size up"},
	# 20 × JA 380 W (preset $160 each) + ground racking ~$0.15/W + wire, combiner.
	"pv_row": {"usd": 5000.0, "lead_days": 14, "unit": "7.6 kWp row", "source": SOURCE_ESTIMATE,
		"note": "panels, racking, wiring"},
	# EG4 LL-S 5.12 kWh near $1,100 (2024) × 4, plus a rack and cables.
	"battery_bank": {"usd": 5200.0, "lead_days": 14, "unit": "20.8 kWh", "source": SOURCE_TABLE,
		"note": "4 × EG4 LL-S 5.12 kWh"},
	"inverter": {"usd": 1400.0, "lead_days": 14, "unit": "EG4 6000XP", "source": SOURCE_TABLE,
		"note": "EG4 6000XP street price"},
	"garden_plot": {"usd": 350.0, "lead_days": 5, "unit": "50 m²", "source": SOURCE_ESTIMATE,
		"note": "amendments, drip, shade cloth"},
	"vine_row": {"usd": 220.0, "lead_days": 7, "unit": "row", "source": SOURCE_ESTIMATE,
		"note": "posts, wire, plants"},
	"catchment": {"usd": 2400.0, "lead_days": 10, "unit": "200 m² apron", "source": SOURCE_ESTIMATE,
		"note": "EPDM / pond liner, grading, gutters"},
	"compost_bays": {"usd": 250.0, "lead_days": 3, "unit": "bays", "source": SOURCE_ESTIMATE,
		"note": "pallets, screws, tarp"},
	"biogas": {"usd": 1100.0, "lead_days": 21, "unit": "HomeBiogas 2", "source": SOURCE_TABLE,
		"note": "HomeBiogas 2 list price"},
	"digester": {"usd": 700.0, "lead_days": 10, "unit": "IBC digester", "source": SOURCE_ESTIMATE,
		"note": "IBC totes, fittings"},
	"biochar": {"usd": 3500.0, "lead_days": 21, "unit": "reactor", "source": SOURCE_ESTIMATE,
		"note": "tri-clamp retort, condenser, burner"},
	"recycling": {"usd": 2600.0, "lead_days": 28, "unit": "machine", "source": SOURCE_ESTIMATE,
		"note": "Precious Plastic class machine"},
	"small_machine": {"usd": 600.0, "lead_days": 10, "unit": "machine", "source": SOURCE_ESTIMATE,
		"note": "crusher, shredder, settler, rack"},
	"culture": {"usd": 900.0, "lead_days": 10, "unit": "bed", "source": SOURCE_ESTIMATE,
		"note": "liner, frame, pump"},
	# Restocking.
	# Bulk dry staples (rice, beans, oats, flour, oil) delivered: ~$3–5/kg. Estimate.
	"supplies_kg": {"usd": 4.0, "lead_days": 5, "unit": "kg", "source": SOURCE_ESTIMATE,
		"note": "bulk staples, delivered"},
	# Potable water hauled in a 4,000 gal (15 m³) tanker: rural California
	# haulers quote roughly $400–700 a load. Estimate.
	"water_truck_m3": {"usd": 36.0, "lead_days": 2, "unit": "m³", "source": SOURCE_ESTIMATE,
		"note": "a 15 m³ potable water load ≈ $550"},
	# A pickup load to the county transfer station: gate fee (rural Imperial
	# County sites charge a minimum near $20–30) plus fuel and a half day. Estimate.
	"dump_run": {"usd": 45.0, "lead_days": 0, "unit": "run", "source": SOURCE_ESTIMATE,
		"note": "a pickup load to the transfer station"},
	"diesel_l": {"usd": 1.35, "lead_days": 2, "unit": "L", "source": SOURCE_ESTIMATE,
		"note": "about $5.10 / gal (California, 2024)"},
}

const DEFAULT_USD := 500.0
const DEFAULT_LEAD_DAYS := 14


static func row(key: String) -> Dictionary:
	return TABLE.get(key, {}) as Dictionary


## {usd, lead_days, source, note} for a project. `project` may carry `usd`,
## `lead_days`, `price_key`, `qty`; `preset_cost` is the summed `cost` of the
## project's presets (0 when none is priced).
static func price_of(project: Dictionary, preset_cost: float = 0.0) -> Dictionary:
	var qty := maxf(float(project.get("qty", 1.0)), 0.0)
	var key := str(project.get("price_key", ""))
	var r := row(key)
	var lead := int(project.get("lead_days", r.get("lead_days", DEFAULT_LEAD_DAYS)))
	if project.has("usd"):
		return {"usd": maxf(float(project["usd"]), 0.0), "lead_days": lead,
			"source": SOURCE_PROJECT, "note": str(project.get("price_note", ""))}
	if not r.is_empty():
		return {"usd": float(r["usd"]) * qty, "lead_days": lead, "source": str(r["source"]),
			"note": str(r["note"])}
	if preset_cost > 0.0:
		return {"usd": preset_cost, "lead_days": lead, "source": SOURCE_PRESET, "note": "the presets' own prices"}
	return {"usd": DEFAULT_USD * qty, "lead_days": lead, "source": SOURCE_ESTIMATE, "note": "no price known"}


## A restock purchase of `qty` units of `key` (supplies_kg, water_truck_m3, diesel_l).
static func restock(key: String, qty: float) -> Dictionary:
	var r := row(key)
	if r.is_empty():
		return {"usd": 0.0, "lead_days": 0, "source": SOURCE_ESTIMATE, "note": ""}
	return {"usd": float(r["usd"]) * maxf(qty, 0.0), "lead_days": int(r["lead_days"]),
		"source": str(r["source"]), "note": str(r["note"])}
