class_name ArenaPalette
extends RefCounted

## The six arena hues and the white center. Identity, not status: the rings
## never borrow ClosureMetrics.status_color. Numbers are a first match to the
## Earth-flag drawing; tune them here and nowhere else.

const WATER := Color(0.12, 0.40, 0.95)
const FOOD := Color(0.50, 0.60, 0.20)
const WASTE := Color(0.95, 0.48, 0.08)
const ENERGY := Color(0.75, 0.16, 0.14)
const STRUCTURE := Color(0.98, 0.84, 0.10)
const INFORMATION := Color(0.58, 0.28, 0.78)
const CENTER := Color(1.0, 1.0, 1.0)
## Station field. Dark enough that one hue reads as the only accent.
const FIELD := Color(0.04, 0.045, 0.055)

## Clockwise from upper-left, matching the drawing.
const PLACEMENT: Array[String] = [
	"waste", "structure", "food", "water", "information", "energy"]
## The four flows ClosureMetrics already scores.
const FLOWS: Array[String] = ["energy", "water", "food", "waste"]

const _HUE := {
	"water": WATER,
	"food": FOOD,
	"waste": WASTE,
	"energy": ENERGY,
	"structure": STRUCTURE,
	"information": INFORMATION,
	"center": CENTER,
}
const _NAME := {
	"water": "Water",
	"food": "Food",
	"waste": "Waste",
	"energy": "Energy",
	"structure": "Structure",
	"information": "Information",
}


static func hue(id: String) -> Color:
	return _HUE.get(id, CENTER)


static func display_name(id: String) -> String:
	return str(_NAME.get(id, id))
