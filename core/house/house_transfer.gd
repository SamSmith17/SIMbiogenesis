class_name HouseTransfer
extends RefCounted
## Which source feeds which circuit of a house (F-061 P4a, plans/HOME_BACKUP_POWER_PLAN.md
## section 3.2). Pure. One call answers one circuit, so a circuit can never have two
## sources: the return value is one of SRC_UTILITY, SRC_ALTERNATE, SRC_NONE.
##
## Kinds:
##   none          no way in for a backup source: the utility or nothing.
##   interlock     a slide plate on the panel: the whole panel is on the utility (main on),
##                 off, or on the alternate (main off, the generator's back-fed breaker on).
##   manual        a transfer switch. Scope "whole" is the interlock; scope "circuits"
##                 moves only the circuits marked `backup`, the rest stay on the utility.
##   automatic     as manual for its scope; the model moves `pos` itself.
##   backup_panel  a battery's backup sub-panel: the circuits marked `backup` move, the rest
##                 stay on the utility.
##
## After a manual transfer the utility coming back changes nothing until the player moves
## the switch (`pos` is the player's). Only `automatic` and `backup_panel` move it.

const SRC_UTILITY := &"utility"
const SRC_ALTERNATE := &"alternate"
const SRC_NONE := &"none"

const KINDS := ["none", "interlock", "manual", "automatic", "backup_panel"]
const SCOPES := ["whole", "circuits"]
const POSITIONS := ["utility", "off", "alternate"]


static func source_for(kind: String, scope: String, pos: String, utility_up: bool, alt_ready: bool,
		in_backup: bool) -> StringName:
	if not KINDS.has(kind) or kind == "none":
		return SRC_UTILITY if utility_up else SRC_NONE
	var whole := kind == "interlock" or (scope == "whole" and (kind == "manual" or kind == "automatic"))
	if not whole and not in_backup:
		return SRC_UTILITY if utility_up else SRC_NONE
	match pos:
		"utility":
			return SRC_UTILITY if utility_up else SRC_NONE
		"alternate":
			return SRC_ALTERNATE if alt_ready else SRC_NONE
	return SRC_NONE


## Whether this kind moves only the circuits marked `backup`.
static func moves_some(kind: String, scope: String) -> bool:
	return kind == "backup_panel" or ((kind == "manual" or kind == "automatic") and scope == "circuits")


## Whether the switch moves by itself (detect, start, transfer, return).
static func is_automatic(kind: String) -> bool:
	return kind == "automatic" or kind == "backup_panel"


## Whether the panel's main breaker is shown open (an interlock on the alternate).
static func main_open(kind: String, scope: String, pos: String) -> bool:
	if kind == "interlock" or ((kind == "manual" or kind == "automatic") and scope == "whole"):
		return pos != "utility"
	return false


static func clean_pos(pos: String) -> String:
	return pos if POSITIONS.has(pos) else "utility"
