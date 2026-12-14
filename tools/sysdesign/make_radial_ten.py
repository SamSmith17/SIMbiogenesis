import json, math, copy, sys
SRC = "core/simkit/designs/bombay_ten_v12.json"
DST = "core/simkit/designs/bombay_ten_v13.json"
d = json.load(open(SRC, encoding="utf-8"))
d["name"] = ("Bombay Beach ten v13: six-fold radial plan; struvite banks the urine's phosphorus, "
             "Salicornia eats the brine, mushrooms and mealworms from spare biomass, vines, calorie-tracked")

def node(i):
    for n in d["nodes"]:
        if n["id"] == i:
            return n
    raise KeyError(i)

def on_off(alias_on, ent_on, above, alias_off, ent_off, below, extra_cond=None):
    a_on = {"alias": alias_on, "triggers": [{"kind": "numeric", "entity_id": ent_on, "above": above}],
            "actions": [{"kind": "scene_node", "command": "turn_on"}]}
    if extra_cond:
        a_on["conditions"] = extra_cond
    a_off = {"alias": alias_off, "triggers": [{"kind": "numeric", "entity_id": ent_off, "below": below}],
             "actions": [{"kind": "scene_node", "command": "turn_off"}]}
    return [a_on, a_off]

# --- Six-fold radial: twelve domes, two rings of six -------------------------
node("ghb")["count"] = 12
nodes = d["nodes"]
# The urine is split: P settles out first, the lean liquor goes to nutrient recovery.
idx = nodes.index(node("unr"))
new = [
    {"id": "struv", "preset": "Struvite Settler (urine)", "set": {}},
    {"id": "urine2", "preset": "Urine Storage Tank (1000 L)", "set": {"name": "P-depleted urine", "level": 0.0}},
    {"id": "mag", "preset": "Magnesia Sacks (25 kg)", "set": {"level": 1.0}},
    {"id": "magdel", "preset": "Magnesia Delivery", "set": {}},
    {"id": "struvstore", "preset": "Struvite Store", "set": {"level": 0.0}},
    {"id": "dissolve", "preset": "Struvite Dissolver", "set": {}},
    {"id": "sali", "preset": "Salicornia Bed (50 m², brine + reclaimed water)", "set": {}},
    {"id": "mush", "preset": "Mushroom Bed",
     "set": {"inputs": [{"kind": "biomass", "rate": 0.15, "unit": "kg/h"}],
             "outputs": [{"kind": "fresh_crop", "rate": 0.105, "unit": "kg/h"},
                         {"kind": "compost", "rate": 0.06, "unit": "kg/h"}]}},
    {"id": "worms", "preset": "Insect Bin",
     "set": {"name": "Mealworm Bin", "recipe": "mealworm",
             "inputs": [{"kind": "biomass", "rate": 0.05, "unit": "kg/h"}],
             "outputs": [{"kind": "food", "rate": 0.0125, "unit": "kg/h"},
                         {"kind": "compost", "rate": 0.02, "unit": "kg/h"}]}},
    {"id": "fresh", "preset": "Fresh Crop Store (50 kg)", "set": {"capacity": "300 kg", "capacity_qty": 300.0}},
    {"id": "preserve", "preset": "Crop Preserve", "set": {}},
    {"id": "compost", "preset": "Biomass Store",
     "set": {"name": "Frass & Spent Substrate", "resource_kind": "compost",
             "capacity": "1500 kg", "capacity_qty": 1500.0, "level": 0.0}},
    {"id": "blend", "preset": "Soil Blender", "set": {}},
    {"id": "soil", "preset": "Biomass Store",
     "set": {"name": "Growing Medium (char + compost)", "resource_kind": "soil",
             "capacity": "20000 kg", "capacity_qty": 20000.0, "level": 0.0}},
    {"id": "grape", "preset": "Grape Row", "count": 6, "set": {"planted_abs_h": "@start"}},
    {"id": "beans", "preset": "Bean Teepee", "count": 6, "set": {"planted_abs_h": "@start"}},
]
for k, n in enumerate(new):
    nodes.insert(idx + 1 + k, n)

for i, sets in [("unr", None)]:
    pass

# UNR now reads the lean tank
unr = node("unr")
s = json.dumps(unr.get("automations", []))
unr["automations"] = json.loads(s.replace("tank.urine.level", "tank.urine2.level"))
node("struv")["automations"] = on_off(
    "Settle the phosphorus once urine has collected", "tank.urine.level", 6.0,
    "Stop when the urine tank is nearly empty", "tank.urine.level", 1.5)
node("magdel")["automations"] = on_off(
    "Order magnesia when the sacks run low", "tank.mag.level", -1.0,
    "Stop the order once the sacks are full", "tank.mag.level", 101.0)
# Magnesia: on below 20 %, off above 90 % (written out, the helper is above/below only)
node("magdel")["automations"] = [
    {"alias": "Order a sack when the magnesia runs low",
     "triggers": [{"kind": "numeric", "entity_id": "tank.mag.level", "below": 20.0}],
     "actions": [{"kind": "scene_node", "command": "turn_on"}]},
    {"alias": "Stop once the sacks are full",
     "triggers": [{"kind": "numeric", "entity_id": "tank.mag.level", "above": 90.0}],
     "actions": [{"kind": "scene_node", "command": "turn_off"}]}]
node("dissolve")["automations"] = [
    {"alias": "Dissolve struvite when the nutrient store runs low",
     "triggers": [{"kind": "numeric", "entity_id": "tank.nutr.level", "below": 35.0}],
     "conditions": [{"kind": "numeric", "entity_id": "tank.struvstore.level", "above": 1.0}],
     "actions": [{"kind": "scene_node", "command": "turn_on"}]},
    {"alias": "Stop once the nutrient store is stocked",
     "triggers": [{"kind": "numeric", "entity_id": "tank.nutr.level", "above": 60.0}],
     "actions": [{"kind": "scene_node", "command": "turn_off"}]}]
node("mush")["automations"] = on_off(
    "Spawn mushrooms on spare biomass", "tank.biomass.level", 15.0,
    "Leave the last of the biomass", "tank.biomass.level", 9.0)
node("worms")["automations"] = on_off(
    "Feed the mealworms on spare biomass", "tank.biomass.level", 20.0,
    "Leave the last of the biomass", "tank.biomass.level", 12.0)
node("blend")["automations"] = [
    {"alias": "Blend growing medium from spare char and compost",
     "triggers": [{"kind": "numeric", "entity_id": "tank.compost.level", "above": 30.0},
                  {"kind": "numeric", "entity_id": "tank.char.level", "above": 10.0}],
     "conditions": [{"kind": "numeric", "entity_id": "tank.compost.level", "above": 30.0},
                    {"kind": "numeric", "entity_id": "tank.char.level", "above": 10.0}],
     "actions": [{"kind": "scene_node", "command": "turn_on"}]},
    {"alias": "Stop when the compost is used up",
     "triggers": [{"kind": "numeric", "entity_id": "tank.compost.level", "below": 3.0}],
     "actions": [{"kind": "scene_node", "command": "turn_off"}]},
    {"alias": "Keep a char reserve for the acid digester",
     "triggers": [{"kind": "numeric", "entity_id": "tank.char.level", "below": 5.0}],
     "actions": [{"kind": "scene_node", "command": "turn_off"}]}]

# Compost only while the nutrient store wants it: the bays used to eat the
# biomass the mushrooms, mealworms and reactor could use, into a full store.
node("compost_bays")["automations"] = [
    {"alias": "Compost while the nutrient store wants it",
     "triggers": [{"kind": "numeric", "entity_id": "tank.nutr.level", "below": 55.0},
                  {"kind": "numeric", "entity_id": "tank.biomass.level", "above": 8.0}],
     "conditions": [{"kind": "numeric", "entity_id": "tank.nutr.level", "below": 55.0},
                    {"kind": "numeric", "entity_id": "tank.biomass.level", "above": 8.0}],
     "actions": [{"kind": "scene_node", "command": "turn_on"}]},
    {"alias": "Rest the bays once the nutrient store is stocked",
     "triggers": [{"kind": "numeric", "entity_id": "tank.nutr.level", "above": 75.0}],
     "actions": [{"kind": "scene_node", "command": "turn_off"}]},
    {"alias": "Pause when biomass is nearly gone",
     "triggers": [{"kind": "numeric", "entity_id": "tank.biomass.level", "below": 4.0}],
     "actions": [{"kind": "scene_node", "command": "turn_off"}]}]
# Twelve domes cover less roof than fifteen.
node("domerain")["set"]["area_m2"] = 3000.0

# --- Wires --------------------------------------------------------------------
w = d["wires"]
w.remove(["urine", "unr", "urine"])
w += [
    ["urine", "struv", "urine"], ["mag", "struv", "magnesia"], ["magdel", "mag", "magnesia"],
    ["struv", "struvstore", "struvite"], ["struv", "urine2", "urine"], ["urine2", "unr", "urine"],
    ["struvstore", "dissolve", "struvite"], ["reclaim", "dissolve", "irrigation_water"],
    ["dissolve", "nutr", "nutrients"], ["dissolve", "reclaim", "irrigation_water"],
    ["saltpan", "sali", "brine"], ["reclaim", "sali", "irrigation_water"],
    ["sali", "food", "food"], ["sali", "biomass", "biomass"], ["sali", "saltpan", "brine"],
    ["biomass", "mush", "biomass"], ["mush", "fresh", "fresh_crop"], ["mush", "compost", "compost"],
    ["fresh", "preserve", "fresh_crop"], ["preserve", "food", "food"], ["preserve", "biomass", "biomass"],
    ["biomass", "worms", "biomass"], ["worms", "food", "food"], ["worms", "compost", "compost"],
    ["compost", "blend", "compost"], ["char", "blend", "biochar"], ["blend", "soil", "soil"],
    ["reclaim", "grape", "irrigation_water>water"], ["nutr", "grape", "nutrients"],
    ["grape", "food", "food"], ["grape", "biomass", "biomass"],
    ["reclaim", "beans", "irrigation_water>water"], ["nutr", "beans", "nutrients"],
    ["beans", "food", "food"], ["beans", "biomass", "biomass"],
]

# --- World: the six-fold radial plan -----------------------------------------
# Metres east / south of the marker; the gate road comes in from the south
# (+z) between the 330° and 30° spokes.
def pol(r, deg):
    a = math.radians(deg)
    return [round(r * math.sin(a), 1), round(r * math.cos(a), 1)]

spokes = [30, 90, 150, 210, 270, 330]
dome_pos = [pol(40, a) for a in spokes] + [pol(64, a) for a in spokes]
wd = d["world"]
tw = wd["twins"]
for t in tw:
    if t["node"] == "ghb":
        t["positions"] = dome_pos
    elif t["node"] == "plot_black":
        # Willow on the 60° sector, an arc of five (with the coppice plot)
        t.pop("at", None); t.pop("step", None); t.pop("cols", None)
        t["positions"] = [pol(48, 52), pol(48, 68), pol(58, 46), pol(58, 60)]
    elif t["node"] == "plot_fert":
        t.pop("at", None)
        t["positions"] = [pol(58, 74)]
    elif t["node"] == "plot_water":
        t.pop("at", None); t.pop("step", None); t.pop("cols", None)
        t["positions"] = ([pol(46, a) for a in (106, 120, 134)] + [pol(55, a) for a in (104, 116, 128, 140)]
                          + [pol(66, a) for a in (106, 116, 126, 136)] + [pol(76, 121)])
    elif t["node"] == "reactor":
        t["at"] = pol(46, 236); t["yaw"] = 146
    elif t["node"] == "retort":
        t["at"] = pol(54, 246); t["yaw"] = 156
    elif t["node"] == "biogas":
        t["at"] = pol(38, 244); t["yaw"] = 154
    elif t["node"] == "shredder":
        t["at"] = pol(56, 230); t["yaw"] = 140
tw.append({"node": "grape", "positions": [pol(50, a) for a in (290, 300, 310)] + [pol(58, a) for a in (292, 302, 312)],
           "face_centre": True})
tw.append({"node": "beans", "positions": [pol(42, a) for a in (293, 300, 307)] + [pol(70, a) for a in (296, 303, 310)]})
# Power north, past the outer ring (the domes stand south of it, a long way off).
for p in wd["pv"]:
    p["at"] = [-12, -84] if p["solar"] == "pv_a" else [12, -84]
wd["container"] = {"at": pol(30, 300), "yaw": 30}
for pr in wd["props"]:
    if pr["model"] == "carport":
        pr["at"] = pol(30, 240); pr["yaw"] = 150
wd["chores"] += [
    {"label": "Pick the Salicornia tips", "node": "sali", "hours": 0.5, "repeat": "weekly",
     "start_h": 7.0, "end_h": 11.0},
    {"label": "Mist and pick the mushroom bags", "node": "mush", "hours": 0.3, "start_h": 8.0, "end_h": 12.0},
    {"label": "Sieve the mealworms", "node": "worms", "hours": 0.5, "repeat": "weekly",
     "start_h": 14.0, "end_h": 18.0},
    {"label": "Tie in and pick vine {n}", "node": "grape", "each": True, "hours": 0.3, "repeat": "weekly",
     "start_h": 7.0, "end_h": 11.0},
]
# People: two water points, showers for six, a fire circle for evenings
# (one water point for four and showers for four left a person parched and
# unwashed through April's dust storm).
for s in d["spaces"]:
    if s["type"] == "shower":
        s["capacity"] = 6; s["size"] = [7, 3]
d["spaces"] += [
    {"type": "water_point", "at": [14, 9], "size": [3, 3], "capacity": 4, "label": "Kitchen water point"},
    {"type": "fire_circle", "at": [-16, 20], "size": [8, 8], "capacity": 0, "label": "Fire circle"},
]
json.dump(d, open(DST, "w", encoding="utf-8", newline="\n"), ensure_ascii=False, indent=1)
print("nodes", len(d["nodes"]), "wires", len(d["wires"]))
print("domes", dome_pos)
