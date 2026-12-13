class_name PresetBalance
extends RefCounted

## Every library preset and builtin recipe judged by MassBalance with its
## own air mode and retained elements (resource composition plan Phase 3).
## Pure: the preset audit (tools/diag/preset_balance_audit.gd) formats it,
## preset_balance_selftest holds every row to a good verdict.
##
## One row: {group, label, verdict, mb, ins, outs, air}. `verdict` is
## MassBalance's (ok / estimate / unbalanced / unknown / source / sink) or
## "runtime" when the preset lists no rates (the engine sets them live).
## Processors and machines are judged at their listed hourly rates (one
## unit), habitats per person, plants per kg of crop (MassBalance.plant_io),
## recipes per batch.

## Presets the static check lets off, with the reason: their output kind
## shares one make-up with another machine's, and their feed does not fit
## it. With composition tracked (Phase 10, MakeUp.derive_outputs) each of
## them conserves every element; make_up_selftest holds them to that.
const EXCEPTIONS := {
	# Shares the liquid_fertilizer kind with the blackwater digester, but a
	# urine-diverting toilet's brownwater carries about a third of the N:
	# one static make-up per kind cannot show both digestates.
	"Brownwater Digester (3 m³)": "digestate weaker than the shared kind's make-up",
	# Shares the biochar kind with the crop-residue reactor, whose char holds
	# that feed's ash; char from clean timber has almost none (C, H, O close).
	"Biochar Kiln (scrap lumber)": "wood char has less ash than the shared kind's make-up",
	# Shredded card/paper leaves as the game's one biomass kind so compost
	# and the reactor take it; clean fibre carries almost no N while the
	# shared biomass kind's protein share says ~1.2 % (and their moistures
	# differ). Composition tracking (MakeUp.derive_outputs) still conserves.
	"Cardboard Shredder": "clean fibre shredded into the shared biomass kind's make-up",
	# The settler's P-depleted liquor stays the kind `urine` (so it chains into
	# Urine Nutrient Recovery), and that kind's static make-up still holds all
	# the feed's phosphorus, so the P taken into struvite looks made from
	# nothing. F-053 slice 1. (The digestate settler is under the P floor and
	# reads as an estimate, so it needs no entry.)
	"Struvite Settler (urine)": "liquor keeps the shared urine make-up, P already in the struvite",
	# F-053 slice 2. The leached char leaves as the shared `soil` kind (compost's
	# make-up: about a quarter of char's carbon), and `nutrients` has one fixed
	# N:P:K that the listed carrying rate overstates against the char's own N, P
	# and K. The derived make-up of a tracked tank conserves every element
	# (make_up_selftest).
	"Char Leach Barrel": "leached char leaves as the shared soil kind, with compost's make-up",
	# F-054 slice 4: four species-driven recipes; fruit drying loses water that
	# is not a resource kind; nominal I/O is the fruit case only — kcal is pinned
	# in food_selftest.
	"Crop Preserve": "four recipes by species; drying water is not stored; nominal I/O is fruit only",
	# F-054 slice 11: the bin writes food directly with the loss already in the ratio,
	# frass is the kind compost, water and CO2 are not stored; nominal I/O is BSFL only
	# (mealworm and cricket eat biomass, not food_waste).
	"Insect Bin": "food written directly with the loss in the ratio; frass is compost; water and CO2 not stored; nominal I/O is BSFL only",
	# F-054 slice 12a: fresh mushrooms carry water taken up in the cycle, so
	# mass out exceeds the dry inlet. That water is not a stored input. Nominal
	# I/O is one oyster flush; the five-day fall to biomass is runtime.
	"Mushroom Bed": "fresh flush carries water taken up in the cycle; spent substrate is compost; nominal I/O is one oyster flush; water is not a stored input",
}

const GROUP_MACHINES := "Processors and machines"
const GROUP_HABITATS := "Habitats (per person)"
const GROUP_PLANTS := "Plants (per kg of crop out)"
const GROUP_RECIPES := "Builtin process recipes (per batch)"


static func rows(tol: float = MassBalance.DEFAULT_TOL) -> Array:
	var out: Array = []
	_presets(out, GROUP_MACHINES, ComponentPresets.PROCESSORS + ComponentPresets.TOOLS
		+ ComponentPresets.CSP_CONCENTRATORS, tol)
	_presets(out, GROUP_HABITATS, ComponentPresets.HABITATS, tol)
	for p in ComponentPresets.PLANTS:
		var pd: Dictionary = p
		var specs: Dictionary = pd.get("specs", {})
		if specs.has("field_id"):
			# A flat field crop runs FieldCrop's own model (yield, water, labour,
			# straw), not the generic bed rates plant_io reads: runtime.
			out.append({"group": GROUP_PLANTS, "label": str(pd.get("label", "")), "verdict": "runtime",
				"mb": {}, "ins": [], "outs": [], "air": "grow"})
			continue
		var io := MassBalance.plant_io(specs)
		var air: Variant = specs.get("air", "grow")
		out.append(_row(GROUP_PLANTS, str(pd.get("label", "")), io[0], io[1], air,
			MassBalance.PLANT_RETAIN, tol))
	for r in ProcessRecipeCatalog.BUILTINS:
		var rd: Dictionary = r
		var outs: Array = []
		for o in rd.get("outputs", []):
			var od: Dictionary = (o as Dictionary).duplicate()
			if str(od.get("kind", "")) == "part":
				var pid := str(od.get("part_id", ""))
				if pid.begins_with("pp_sheet"):
					# A plastic_sheet unit is the 1 m² × 8 mm sheet; thicker
					# sheets name their thickness ("pp_sheet_15mm").
					od["kind"] = "plastic_sheet"
					od["qty"] = float(od.get("qty", 1.0)) * sheet_units(pid)
				else:
					od["kind"] = "finished_part"
			outs.append(od)
		out.append(_row(GROUP_RECIPES, "recipe: " + str(rd.get("label", rd.get("id", ""))),
			rd.get("inputs", []), outs, rd.get("air", ""), rd.get("retain", []), tol))
	return out


static func _presets(out: Array, group: String, presets: Array, tol: float) -> void:
	var seen: Dictionary = {}
	for p in presets:
		var pd: Dictionary = p
		var lbl := str(pd.get("label", ""))
		if seen.has(lbl):
			continue
		seen[lbl] = true
		var specs: Dictionary = pd.get("specs", {})
		var ins: Array = specs.get("inputs", [])
		var outs: Array = specs.get("outputs", [])
		if ins.is_empty() and outs.is_empty():
			continue
		var item := {"type": str(pd.get("type", "processor")), "specs": specs}
		out.append(_row(group, lbl, ins, outs, MassBalance.air_for(item), specs.get("retain", []), tol))


static func _row(group: String, label: String, ins: Array, outs: Array, air: Variant,
		retain: Variant, tol: float) -> Dictionary:
	var mb := MassBalance.check(ins, outs, [], [], tol, air, {"retain": retain})
	var verdict := str(mb["verdict"])
	var any := false
	for io in ins + outs:
		if float((io as Dictionary).get("rate", (io as Dictionary).get("qty", 0.0))) > 0.0:
			any = true
			break
	if verdict != "unknown" and (not any or (float((mb["in"] as Dictionary)["kg"]) <= MassBalance.FLOOR_KG
			and float((mb["out"] as Dictionary)["kg"]) <= MassBalance.FLOOR_KG)):
		verdict = "runtime"
	return {"group": group, "label": label, "verdict": verdict, "mb": mb, "ins": ins, "outs": outs, "air": air}


## plastic_sheet units in one sheet of this part (1.0 = 8 mm).
static func sheet_units(part_id: String) -> float:
	var re := RegEx.new()
	re.compile("(\\d+)\\s*mm")
	var m := re.search(part_id)
	return float(m.get_string(1)) / 8.0 if m != null else 1.0


## True for a verdict a shipped preset may carry.
static func acceptable(verdict: String) -> bool:
	return verdict in ["ok", "estimate", "source", "sink", "runtime"]
