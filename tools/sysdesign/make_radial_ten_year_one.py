"""Radial Ten, Year One (F-056): v13's site as a camp that arrives with the basics
and builds the rest over its first year, steered by a charter.

Run from the repo root: python tools/sysdesign/make_radial_ten_year_one.py
Writes core/simkit/designs/bombay_ten_v14.json. Prices: VillagePrices keys
(core/village/village_prices.gd) unless a project gives its own `usd`.
"""
import json, copy

SRC = "core/simkit/designs/bombay_ten_v13.json"
DST = "core/simkit/designs/bombay_ten_v14.json"

d = json.load(open(SRC, encoding="utf-8"))
d["name"] = "Bombay Beach ten v14: Radial Ten, Year One (arrive, house, power, greenhouses)"

charter = {
    "name": "Radial Ten",
    "vision": "Ten people on the Salton Sea shore growing most of their own food, on the sun and the rain.",
    "values": ["food from the land", "no water trucks", "everyone housed", "build with our own hands"],
    "goals": [
        {"id": "housed", "label": "Everyone has a house", "metric": "housed_pct", "target": 100,
         "by_day": 120, "priority": 3},
        {"id": "power", "label": "Power all the time", "metric": "power_ok_pct", "target": 98,
         "by_day": 60, "priority": 1.5},
        {"id": "food", "label": "Half our food grown here", "metric": "food_from_site_pct", "target": 50,
         "by_day": 365, "priority": 2},
        {"id": "water", "label": "No water trucks", "metric": "truck_water_m3", "target": 0,
         "by_day": 365, "mode": "always", "priority": 1},
    ],
    # The fund after the opening purchases; dues and running costs a month.
    "budget": {"start_usd": 180000, "dues_usd_person_month": 400, "fixed_usd_month": 650,
               "reserve_months": 2},
    "events": [
        {"day": 150, "kind": "grant", "usd": 25000, "label": "A regenerative farming grant came through"},
        {"day": 200, "kind": "join", "k": 2, "label": "A couple from Slab City"},
        {"day": 300, "kind": "note", "label": "First open day for the town"},
    ],
    "crews": 2,
}

projects = [
    {"id": "power2", "label": "Second solar array and battery bank", "nodes": ["pv_b", "ctl_b", "bat_b"],
     "metric": "power_ok_pct", "hours": 60, "crew_min": 2, "crew_max": 4, "usd": 11600, "lead_days": 14},
]
# Houses: StarShade tiny houses, two for couples (VillagePrices tiny_house*).
for i in range(1, 9):
    couple = i <= 2
    projects.append({"id": "house_%d" % i, "label": "House %d%s" % (i, " (a couple's)" if couple else ""),
                     "kind": "house", "beds": 2 if couple else 1, "metric": "housed_pct",
                     "hours": 240 if couple else 180, "crew_min": 1, "crew_max": 3,
                     "price_key": "tiny_house_couple" if couple else "tiny_house"})
# Quick food first: bean teepees and grape rows, then the greenhouses (dome +
# keyhole beds + FarmBot: ~1,000 person-hours, ~$36k each).
projects += [
    {"id": "beans", "label": "Bean teepee {n}", "nodes": ["beans"], "each": True,
     "metric": "food_from_site_pct", "hours": 6, "crew_min": 1, "crew_max": 2, "price_key": "vine_row"},
    {"id": "grape", "label": "Grape row {n}", "nodes": ["grape"], "each": True,
     "metric": "food_from_site_pct", "hours": 10, "crew_min": 1, "crew_max": 2, "price_key": "vine_row"},
    {"id": "gh", "label": "Greenhouse {n}", "nodes": ["ghb"], "each": True, "metric": "food_from_site_pct",
     "hours": 1000, "crew_min": 3, "crew_max": 6, "usd": 36000, "lead_days": 35,
     "price_note": "dome $28k + keyhole beds $3.5k + FarmBot $4.5k"},
    {"id": "mush", "label": "Mushroom room", "nodes": ["mush"], "metric": "food_from_site_pct",
     "hours": 24, "crew_min": 1, "crew_max": 2, "price_key": "small_machine"},
    {"id": "worms", "label": "Mealworm racks", "nodes": ["worms"], "metric": "food_from_site_pct",
     "hours": 12, "crew_min": 1, "crew_max": 2, "price_key": "small_machine"},
    {"id": "sali", "label": "Salicornia bed", "nodes": ["sali"], "metric": "food_from_site_pct",
     "hours": 40, "crew_min": 2, "crew_max": 3, "price_key": "culture"},
    {"id": "preserve", "label": "Crop drying and preserving", "nodes": ["preserve"], "metric": "",
     "hours": 16, "crew_min": 1, "crew_max": 2, "price_key": "small_machine", "after": ["gh_1"]},
    # Loops the camp builds once its goals are on track (auto).
    {"id": "compost", "label": "Hot compost bays", "nodes": ["compost_bays"], "metric": "",
     "hours": 30, "crew_min": 2, "crew_max": 3, "price_key": "compost_bays"},
    {"id": "plots", "label": "Biomass plots", "nodes": ["plot_water", "plot_black", "plot_fert", "plotpump"],
     "metric": "", "hours": 120, "crew_min": 2, "crew_max": 4, "price_key": "garden_plot", "qty": 17},
    {"id": "biochar", "label": "Biochar reactor and woodgas generator", "nodes": ["reactor", "genset"],
     "metric": "", "hours": 80, "crew_min": 2, "crew_max": 4, "price_key": "biochar", "after": ["plots"]},
    {"id": "acid", "label": "Wood vinegar concentrator and acid digester", "nodes": ["fconc", "acidig"],
     "metric": "", "hours": 40, "crew_min": 2, "crew_max": 3, "price_key": "small_machine", "qty": 2,
     "after": ["biochar"]},
    {"id": "struvite", "label": "Struvite recovery from urine", "nodes": ["unr", "struv", "dissolve"],
     "metric": "", "hours": 40, "crew_min": 2, "crew_max": 3, "price_key": "small_machine", "qty": 3},
    {"id": "blend", "label": "Soil blender", "nodes": ["blend"], "metric": "", "hours": 12,
     "crew_min": 1, "crew_max": 2, "price_key": "small_machine", "after": ["compost"]},
    {"id": "biogas", "label": "HomeBiogas digester", "nodes": ["biogas"], "metric": "", "hours": 16,
     "crew_min": 2, "crew_max": 3, "price_key": "biogas"},
    {"id": "plastic", "label": "Plastic shredder and injection molder", "nodes": ["shredder", "molder"],
     "metric": "", "hours": 30, "crew_min": 2, "crew_max": 3, "price_key": "recycling", "qty": 2},
    {"id": "crushers", "label": "Can crusher, glass crusher and cardboard shredder",
     "nodes": ["crusher", "glasscrusher", "cardshred"], "metric": "", "hours": 20, "crew_min": 1,
     "crew_max": 2, "price_key": "small_machine", "qty": 3},
]

d["charter"] = charter
d["development"] = {
    "habitat": "hab", "supplies": "supplies", "water": "cistern",
    # Vehicles, the container, the kitchen, water and sanitation basics,
    # tanks and stores: the presets price some; this covers the rest (the
    # vehicles alone ~$45k used). Estimate.
    "opening_extra_usd": 95000,
    "projects": projects,
    # Until the machine that empties a bin is built, a full bin goes to the dump.
    "dump_bins": [
        {"bin": "glassbin", "until": "crushers"}, {"bin": "cansbin", "until": "crushers"},
        {"bin": "cardbin", "until": "crushers"}, {"bin": "pack", "until": "crushers"},
        {"bin": "plasticbin", "until": "plastic"}, {"bin": "fwaste", "until": "compost"},
    ],
}

ids = {n["id"] for n in d["nodes"]} | {s["id"] for s in d.get("solar", [])}
for p in projects:
    for nid in p.get("nodes", []):
        assert nid in ids, nid

json.dump(d, open(DST, "w", encoding="utf-8", newline=""), indent=1, ensure_ascii=False)
print("wrote", DST, len(projects), "project rows")
