class_name OptimizerGate
extends RefCounted

## May the optimizer work this frame, and how hard? (F-008, budgets from
## Phase 0: plans/perf_logs/optimizer_phase0.md.)
##
## Input: {enabled, frame_ms (smoothed), modal_open, focused, player_idle_s,
## world_taken (words or ""), paused_by_player}. Output: {run, budget_ms,
## dreaming, reason (words, "" when running)}.
##   - the player paused it, a modal is open, or a sandbox / fork edit /
##     render / guest copy has the world → no work;
##   - awake (focused and the player active): BUDGET_AWAKE_MS, and nothing
##     while frames are already slower than SLOW_FRAME_MS;
##   - dreaming (window unfocused, or idle ≥ IDLE_S): BUDGET_DREAM_MS.
## Pure; no allocation beyond the result.

const BUDGET_AWAKE_MS := 4.0
const BUDGET_DREAM_MS := 20.0
const IDLE_S := 120.0
## 30 fps: below it the player's own frames come first.
const SLOW_FRAME_MS := 33.3


static func decide(inp: Dictionary) -> Dictionary:
	if not bool(inp.get("enabled", true)) or bool(inp.get("paused_by_player", false)):
		return {"run": false, "budget_ms": 0.0, "dreaming": false, "reason": I18n.t("Paused")}
	var taken := str(inp.get("world_taken", ""))
	if not taken.is_empty():
		return {"run": false, "budget_ms": 0.0, "dreaming": false,
			"reason": I18n.f("Waiting: {why}", {"why": I18n.t(taken)})}
	if bool(inp.get("modal_open", false)):
		return {"run": false, "budget_ms": 0.0, "dreaming": false, "reason": I18n.t("Waiting while a window is open")}
	var dreaming := not bool(inp.get("focused", true)) or float(inp.get("player_idle_s", 0.0)) >= IDLE_S
	if dreaming:
		return {"run": true, "budget_ms": BUDGET_DREAM_MS, "dreaming": true, "reason": ""}
	if float(inp.get("frame_ms", 16.7)) > SLOW_FRAME_MS:
		return {"run": false, "budget_ms": 0.0, "dreaming": false,
			"reason": I18n.t("Waiting: the game is running slowly")}
	return {"run": true, "budget_ms": BUDGET_AWAKE_MS, "dreaming": false, "reason": ""}
