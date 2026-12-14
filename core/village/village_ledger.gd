class_name VillageLedger
extends RefCounted

## The village's money, day by day (F-056 Year One). Pure.
##
## Every change of cash is an entry {day, usd (+ in, − out), kind, label}.
## Kinds: start, dues, running, purchase, restock, grant, income, expense.

var cash := 0.0
var entries: Array = []
var min_cash := INF
var min_cash_day := -1
var _by_kind := {}


func add(day: int, usd: float, kind: String, label: String) -> void:
	if absf(usd) < 1e-9:
		return
	cash += usd
	entries.append({"day": day, "usd": usd, "kind": kind, "label": label})
	_by_kind[kind] = float(_by_kind.get(kind, 0.0)) + usd
	if cash < min_cash:
		min_cash = cash
		min_cash_day = day


func total(kind: String) -> float:
	return float(_by_kind.get(kind, 0.0))


## {kind: usd} over the whole ledger.
func by_kind() -> Dictionary:
	return _by_kind.duplicate()


## Month (0-based, 30-day months) -> {in, out, end_cash}.
func months() -> Array:
	var out: Array = []
	var bal := 0.0
	var m := 0
	var cur := {"month": 0, "in": 0.0, "out": 0.0, "end_cash": 0.0}
	for e: Dictionary in entries:
		var em := int(e["day"]) / 30
		while em > m:
			cur["end_cash"] = bal
			out.append(cur)
			m += 1
			cur = {"month": m, "in": 0.0, "out": 0.0, "end_cash": 0.0}
		bal += float(e["usd"])
		if float(e["usd"]) >= 0.0:
			cur["in"] = float(cur["in"]) + float(e["usd"])
		else:
			cur["out"] = float(cur["out"]) - float(e["usd"])
	cur["end_cash"] = bal
	out.append(cur)
	return out


func to_dict() -> Dictionary:
	return {"cash": cash, "min_cash": min_cash if is_finite(min_cash) else cash,
		"min_cash_day": min_cash_day, "by_kind": by_kind(), "months": months()}


func to_state() -> Array:
	return entries.duplicate(true)


func from_state(a: Array) -> void:
	cash = 0.0
	entries = []
	min_cash = INF
	min_cash_day = -1
	_by_kind = {}
	for e in a:
		if e is Dictionary:
			add(int(e.get("day", 0)), float(e.get("usd", 0.0)), str(e.get("kind", "")), str(e.get("label", "")))
