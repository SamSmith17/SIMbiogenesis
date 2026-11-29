extends SceneTree

## Offline: ArenaPalette hues and ArenaBoard over a hand-built closure dict.
## Idle does not block, warn does not block, critical does, an empty site
## stays dark, and every ring stays a full circle — Structure and Information
## included — whether or not a flow is closed.
##
## Run: Godot.exe.exe --headless --path . --script core/arenas/arena_board_selftest.gd

const EXPECTED_CHECKS := 40

var _fails := 0
var _checks := 0


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _flow(active: bool, closure: float, days: float, starved: bool = false) -> Dictionary:
	return {
		"active": active,
		"starved": starved,
		"autonomy_days": days,
		"closure_pct": closure,
	}


func _closure(energy: Dictionary, water: Dictionary, food: Dictionary, waste: Dictionary) -> Dictionary:
	return {"channels": {
		"energy": energy, "water": water, "food": food, "waste": waste,
	}}


func _ring(board: Dictionary, id: String) -> Dictionary:
	return (board.get("rings", {}) as Dictionary).get(id, {}) as Dictionary


func _initialize() -> void:
	_test_palette()
	_test_center()
	_test_full_rings()
	_test_worst()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: ran %d checks, expected %d (a runtime error aborted a test?)"
				% [_checks, EXPECTED_CHECKS])
	if _fails == 0:
		print("ARENA BOARD SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("ARENA BOARD SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(1 if _fails > 0 else 0)


func _test_palette() -> void:
	_check("information is the palette purple",
			ArenaPalette.hue("information") == ArenaPalette.INFORMATION)
	_check("energy is the palette red",
			ArenaPalette.hue("energy") == ArenaPalette.ENERGY)
	_check("water is the palette blue", ArenaPalette.hue("water") == ArenaPalette.WATER)
	_check("food is the palette green", ArenaPalette.hue("food") == ArenaPalette.FOOD)
	_check("waste is the palette orange", ArenaPalette.hue("waste") == ArenaPalette.WASTE)
	_check("structure is the palette yellow",
			ArenaPalette.hue("structure") == ArenaPalette.STRUCTURE)
	_check("center is white", ArenaPalette.hue("center") == ArenaPalette.CENTER)
	_check("six placed rings", ArenaPalette.PLACEMENT.size() == 6)


func _test_center() -> void:
	var ok := _flow(true, 0.9, 5.0)
	var idle := _flow(false, 0.0, 0.0, true)
	var warn := _flow(true, 0.4, 5.0)
	var crit := _flow(true, 0.1, 5.0)
	var mixed := ArenaBoard.evaluate(_closure(ok, idle, ok, ok))
	_check("idle channel stays idle",
			str(_ring(mixed, "water").get("status", "")) == "idle")
	_check("idle does not block the center", bool(mixed.get("center_lit", false)))
	var blocked := ArenaBoard.evaluate(_closure(crit, ok, ok, ok))
	_check("one critical flow blocks the center", not bool(blocked.get("center_lit", true)))
	var warned := ArenaBoard.evaluate(_closure(warn, ok, ok, ok))
	_check("a warning does not block the center", bool(warned.get("center_lit", false)))
	var empty := ArenaBoard.evaluate(_closure(idle, idle, idle, idle))
	_check("all idle keeps the center dark", not bool(empty.get("center_lit", true)))
	var decoy := ArenaBoard.evaluate(_closure(ok, ok, ok, ok), {
		"structure": {"active": true, "starved": true, "closure_pct": 0.0, "autonomy_days": 0.0},
		"phase": 0.25,
	})
	_check("an unscored structure payload does not block",
			bool(decoy.get("center_lit", false)))
	var later := ArenaBoard.evaluate(_closure(ok, ok, ok, ok), {"phase": 2.5})
	_check("animation phase does not change the center",
			bool(later.get("center_lit", false)) == bool(decoy.get("center_lit", true)))


func _test_full_rings() -> void:
	var crit := _flow(true, 0.0, 0.1, true)
	var board := ArenaBoard.evaluate(_closure(crit, _flow(true, 0.9, 5.0),
			_flow(false, 0.0, 0.0), _flow(true, 0.9, 5.0)))
	var structure := _ring(board, "structure")
	var info := _ring(board, "information")
	var energy := _ring(board, "energy")
	_check("structure is present", bool(structure.get("present", false)))
	_check("structure is not closed", not bool(structure.get("scored", true)))
	_check("information is present", bool(info.get("present", false)))
	_check("information is not closed", not bool(info.get("scored", true)))
	_check("structure is a full ring", is_equal_approx(float(structure.get("arc", 0.0)), 1.0))
	_check("information is a full ring", is_equal_approx(float(info.get("arc", 0.0)), 1.0))
	_check("a critical flow stays a full ring", is_equal_approx(float(energy.get("arc", 0.0)), 1.0))
	_check("a critical flow is not faded out", is_equal_approx(float(energy.get("alpha", 0.0)), 1.0))
	_check("a critical arrow stalls", bool(energy.get("stall", false)))
	_check("an ok arrow does not stall", not bool(_ring(board, "water").get("stall", true)))
	_check("ring hue is the palette, not status green",
			energy.get("hue") == ArenaPalette.ENERGY
			and energy.get("hue") != ClosureMetrics.status_color("critical"))
	_check("structure hue is its own", structure.get("hue") == ArenaPalette.STRUCTURE)
	_check("information hue is its own", info.get("hue") == ArenaPalette.INFORMATION)


func _test_worst() -> void:
	var items: Array = [
		{"id": "hab", "type": "processor", "specs": {
			"role": "habitat", "name": "Bunk", "starved_kinds": ["water"]}},
		{"id": "tank_lo", "type": "resource", "specs": {
			"resource_kind": "water", "name": "Low cistern", "level": 0.1}},
		{"id": "tank_hi", "type": "resource", "specs": {
			"resource_kind": "water", "name": "High cistern", "level": 0.8}},
		{"id": "food_lo", "type": "resource", "specs": {
			"resource_kind": "food", "name": "Bin", "level": 0.2}},
		{"id": "food_hi", "type": "resource", "specs": {
			"resource_kind": "food", "name": "Larder", "level": 0.7}},
		{"id": "grey_lo", "type": "resource", "specs": {
			"resource_kind": "greywater", "name": "Grey", "level": 0.3}},
		{"id": "black_hi", "type": "resource", "specs": {
			"resource_kind": "blackwater", "name": "Black", "level": 0.9}},
		{"id": "bat_lo", "type": "battery", "specs": {"name": "Small", "soc": 0.2}},
		{"id": "bat_hi", "type": "smartbattery", "specs": {"name": "Rack", "soc": 0.8}},
		{"id": "diesel", "type": "resource", "specs": {
			"resource_kind": "diesel", "name": "Drum", "level": 0.4}},
	]
	_check("a thirsty habitat beats a low tank",
			str(ArenaBoard.worst("water", items).get("id", "")) == "hab")
	_check("food picks the lowest tank",
			str(ArenaBoard.worst("food", items).get("id", "")) == "food_lo")
	_check("waste picks the fullest tank",
			str(ArenaBoard.worst("waste", items).get("id", "")) == "black_hi")
	_check("energy picks the lowest battery",
			str(ArenaBoard.worst("energy", items).get("id", "")) == "bat_lo")
	var no_bat: Array = [
		{"id": "diesel", "type": "resource", "specs": {
			"resource_kind": "diesel", "name": "Drum", "level": 0.4}},
		{"id": "propane", "type": "resource", "specs": {
			"resource_kind": "propane", "name": "Bottle", "level": 0.2}},
	]
	_check("energy falls through to the lowest fuel tank",
			str(ArenaBoard.worst("energy", no_bat).get("id", "")) == "propane")
	_check("an empty domain names nothing", ArenaBoard.worst("water", []).is_empty())
	_check("structure names nothing", ArenaBoard.worst("structure", items).is_empty())
	_check("a thirsty habitat is marked short",
			str(ArenaBoard.worst("water", items).get("why", "")) == "short")
	_check("the lowest food tank is marked a store",
			str(ArenaBoard.worst("food", items).get("why", "")) == "store")
	_check("the fullest waste tank is marked full",
			str(ArenaBoard.worst("waste", items).get("why", "")) == "full")
	_check("the lowest battery is marked by charge",
			str(ArenaBoard.worst("energy", items).get("why", "")) == "charge")
	_check("the fuel fallback is marked fuel",
			str(ArenaBoard.worst("energy", no_bat).get("why", "")) == "fuel")
