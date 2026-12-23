extends Control
## GraphCanvas — pan/zoom drawing area for the solar circuit graph.
##
## Renders all graph items and connections stored in the GraphModel.
## Interactions: pan (MMB/RMB), zoom (wheel),
## item selection/drag (LMB), wire drag-to-connect (port dot LMB).

# ResourceKinds — global class_name from system_graph/data/resource_kinds.gd

## Preloaded rather than reached through its global class name: this script is
## itself preloaded by offline selftests, where global class registration is not
## guaranteed to have happened yet (the "Identifier not found" trap).
const _UI_SFX := preload("res://core/ui_sfx.gd")

# ---------------------------------------------------------------------------
# Color constants. Chrome (bg/border/text) redirected to UITheme, single
# source of truth. C_AMBER/C_GREEN/C_RED/C_WIRE_DC are NOT chrome — they are
# the semantic "energy" wire colors matching PORT_COLORS below (distinct
# shades from the UITheme accent colors) and stay local.
# ---------------------------------------------------------------------------
const C_CANVAS_BG  := UITheme.C_BG
const C_PANEL_BG   := Color(UITheme.C_PANEL, 0.96)      # deeper panel
const C_BORDER     := UITheme.C_BORDER
const C_PRIMARY    := UITheme.C_PRIMARY
const C_AMBER      := Color(0.941, 0.678, 0.306, 1.0)   # --energy-amber
const C_GREEN      := Color(0.063, 0.722, 0.506, 1.0)   # --energy-green
const C_RED        := Color(0.847, 0.329, 0.329, 1.0)   # #d9534f DC+
const C_TEXT       := UITheme.C_TEXT
const C_TEXT_S     := UITheme.C_TEXT_S
const C_TEXT_M     := UITheme.C_TEXT_M
const C_WIRE_DC    := Color(0.847, 0.329, 0.329, 1.0)   # DC positive wire

# Port colours — matches webapp getWireStyle (~9705)
const PORT_COLORS := {
	"positive":     Color(0.847, 0.329, 0.329, 1.0),  # DC+ red
	"negative":     Color(0.333, 0.333, 0.333, 1.0),  # DC- dark
	"ac":           Color(0.941, 0.678, 0.306, 1.0),  # AC orange
	"ac_240":       Color(1.000, 0.420, 0.420, 1.0),  # 240V red-ish
	"load":         Color(0.941, 0.820, 0.282, 1.0),  # 120V load yellow
	"parallel":     Color(0.231, 0.510, 0.965, 1.0),  # parallel blue
	"smart_battery":Color(0.063, 0.722, 0.506, 1.0),  # smart green
	"resource":     Color(0.580, 0.639, 0.722, 1.0),  # resource grey-blue
	"pv":           Color(0.961, 0.620, 0.043, 1.0),  # PV amber
	"data":         Color(0.357, 0.827, 0.745, 1.0),  # network teal (ScadaNet)
}

# Node border colours by type
const NODE_BORDER_COLORS := {
	"panel":        Color(0.133, 0.827, 0.933, 1.0),  # cyan
	"battery":      Color(0.063, 0.722, 0.506, 1.0),  # green
	"controller":   Color(0.231, 0.510, 0.965, 1.0),  # blue
	"appliance":    Color(0.961, 0.620, 0.043, 1.0),  # amber
	"acload":       Color(0.961, 0.620, 0.043, 1.0),
	"breaker":      Color(0.937, 0.267, 0.267, 1.0),  # red
	"combiner":     Color(0.580, 0.639, 0.722, 1.0),  # grey-blue
	"solarcombiner":Color(0.133, 0.827, 0.933, 0.7),
	"acbreaker":    Color(0.937, 0.267, 0.267, 0.8),
	"acoutlet":     Color(0.941, 0.678, 0.306, 0.8),
	"smartbattery": Color(0.063, 0.722, 0.506, 1.0),
	"processor":    Color(0.580, 0.639, 0.722, 1.0),
	"resource":     Color(0.392, 0.447, 0.545, 1.0),
	"compound":     Color(0.565, 0.478, 0.902, 1.0),
	"shelly4pm":    Color(0.588, 0.322, 0.933, 1.0),  # violet — smart monitor
	"spiderbox":    Color(0.850, 0.450, 0.200, 1.0),  # amber — portable AC distro
	"breaker_panel":Color(0.820, 0.280, 0.280, 1.0),  # red — breaker panel
	"wind":         Color(0.360, 0.840, 0.780, 1.0),  # teal — wind turbine
	"hydro":        Color(0.250, 0.620, 0.950, 1.0),  # water blue — hydro turbine
	"catchment":    Color(0.200, 0.550, 0.900, 1.0),
	"plant":        Color(0.290, 0.720, 0.360, 1.0),  # leaf green — grow bed
	"structure":    Color(0.780, 0.660, 0.480, 1.0),  # timber — a designed structure
}
const C_SELECTED_BORDER := Color(0.133, 0.827, 0.933, 1.0)   # cyan ring (SolarUI primary)
const C_ACTIVE_LOAD_GLOW := Color(0.149, 0.902, 0.467, 0.22)   # soft green when load is ON

# Default node sizes by type  [width, height] — graph-space pixels
const NODE_SIZES := {
	"panel":         [210, 128],
	"battery":       [128, 172],
	"controller":    [190, 160],
	"appliance":     [200, 128],
	"acload":        [200, 128],
	"breaker":       [ 80, 100],
	"combiner":      [108, 128],
	"solarcombiner": [118, 128],
	"acbreaker":     [ 80,  90],
	"acoutlet":      [104,  90],
	"smartbattery":  [128, 172],
	"processor":     [180, 140],
	"resource":      [136, 136],
	"compound":      [228, 152],
	"shelly4pm":     [200, 160],
	"spiderbox":     [220, 168],
	"breaker_panel": [200, 170],
	"wind":          [160, 138],
	"hydro":         [160, 138],
	"catchment":     [140, 112],
	"plant":         [170, 140],
	"structure":     [190, 150],
}
const NODE_SIZE_DEFAULT := [158, 118]

# Handle definitions by type: Array of {id, polarity, rx, ry}
# rx/ry are fractional positions (0-1) relative to node width/height
# DC terminal convention: on every type that carries a +/− pair, POSITIVE sits
# on the LEFT (rx 0.25) and NEGATIVE on the right (0.75). Batteries and
# controllers were already laid out that way; generators used to be mirrored,
# which crossed both wires on the commonest link in the game (panel →
# controller). Pinned by graph_wire_routing_selftest.
const HANDLES := {
	"panel": [
		{"id": "positive", "polarity": "positive", "rx": 0.25, "ry": 1.0},
		{"id": "negative", "polarity": "negative", "rx": 0.75, "ry": 1.0},
		# Optional, non-blocking — sunlight reaches every panel in the SoI
		# ambiently (mirrors real life: nothing "pipes" sunlight). Drawing
		# this wire from the sun PBI is purely visual/documentary and is
		# NEVER required for the panel to produce; see solar_pbi_selftest.gd.
		{"id": "sunlight_in", "polarity": "resource", "resource_kind": "sunlight", "rx": 0.5, "ry": 0.0},
	],
	# Wind/hydro generators wire like panels: DC out the bottom into a
	# controller PV input or a combiner.
	"wind": [
		{"id": "positive", "polarity": "positive", "rx": 0.25, "ry": 1.0},
		{"id": "negative", "polarity": "negative", "rx": 0.75, "ry": 1.0},
		# Optional ambient atmosphere link from Wind PBI — turbines already
		# read WeatherService; this wire is documentary only.
		{"id": "wind_in", "polarity": "resource", "resource_kind": "wind", "rx": 0.5, "ry": 0.0},
	],
	"hydro": [
		{"id": "positive", "polarity": "positive", "rx": 0.25, "ry": 1.0},
		{"id": "negative", "polarity": "negative", "rx": 0.75, "ry": 1.0},
	],
	"battery": [
		{"id": "positive", "polarity": "positive", "rx": 0.25, "ry": 0.0},
		{"id": "negative", "polarity": "negative", "rx": 0.75, "ry": 0.0},
	],
	"smartbattery": [
		{"id": "positive", "polarity": "smart_battery", "rx": 0.25, "ry": 0.0},
		{"id": "negative", "polarity": "negative",      "rx": 0.75, "ry": 0.0},
	],
	"controller": [
		{"id": "pvPositive",       "polarity": "positive", "rx": 0.25, "ry": 0.0},
		{"id": "pvNegative",       "polarity": "negative", "rx": 0.75, "ry": 0.0},
		{"id": "batteryPositive",  "polarity": "positive", "rx": 0.25, "ry": 1.0},
		{"id": "batteryNegative",  "polarity": "negative", "rx": 0.75, "ry": 1.0},
		{"id": "acOutput",         "polarity": "ac",       "rx": 0.5,  "ry": 1.0},
		{"id": "acOutputLeft",     "polarity": "ac",       "rx": 0.0,  "ry": 0.5},
		{"id": "acOutputTop",      "polarity": "ac",       "rx": 0.5,  "ry": 0.0},
		{"id": "acOutputBottom",   "polarity": "ac",       "rx": 0.5,  "ry": 1.0},
		# A charge controller's load output / a DC-DC converter's output (F-021):
		# shown only on controllers that have one (GraphPortService).
		{"id": "loadPositive",     "polarity": "positive", "rx": 1.0,  "ry": 0.35},
		{"id": "loadNegative",     "polarity": "negative", "rx": 1.0,  "ry": 0.65},
	],
	"appliance": [
		{"id": "input",       "polarity": "load", "rx": 0.5, "ry": 0.0},
		{"id": "inputRight",  "polarity": "load", "rx": 1.0, "ry": 0.5},
		{"id": "inputTop",    "polarity": "load", "rx": 0.5, "ry": 0.0},
		{"id": "inputBottom", "polarity": "load", "rx": 0.5, "ry": 1.0},
	],
	"acload": [
		{"id": "input",       "polarity": "load", "rx": 0.5, "ry": 0.0},
		{"id": "inputRight",  "polarity": "load", "rx": 1.0, "ry": 0.5},
		{"id": "inputTop",    "polarity": "load", "rx": 0.5, "ry": 0.0},
		{"id": "inputBottom", "polarity": "load", "rx": 0.5, "ry": 1.0},
	],
	"breaker": [
		{"id": "input",  "polarity": "positive", "rx": 0.5, "ry": 0.0},
		{"id": "output", "polarity": "positive", "rx": 0.5, "ry": 1.0},
	],
	"combiner": [
		{"id": "input1",  "polarity": "positive", "rx": 0.2, "ry": 0.0},
		{"id": "input2",  "polarity": "positive", "rx": 0.5, "ry": 0.0},
		{"id": "input3",  "polarity": "positive", "rx": 0.8, "ry": 0.0},
		{"id": "output",  "polarity": "positive", "rx": 0.5, "ry": 1.0},
	],
	"acbreaker": [
		{"id": "input",  "polarity": "ac", "rx": 0.5, "ry": 0.0},
		{"id": "output", "polarity": "ac", "rx": 0.5, "ry": 1.0},
	],
	"acoutlet": [
		{"id": "input",  "polarity": "ac",   "rx": 0.5, "ry": 0.0},
		{"id": "output", "polarity": "load", "rx": 0.5, "ry": 1.0},
	],
	"processor": [
		{"id": "power_in",  "polarity": "ac",       "rx": 0.5, "ry": 0.0},
		{"id": "output",    "polarity": "resource", "rx": 0.5, "ry": 1.0},
	],
	"resource": [
		{"id": "input",  "polarity": "resource", "resource_kind": "water", "rx": 0.5, "ry": 0.0},
		{"id": "output", "polarity": "resource", "resource_kind": "water", "rx": 0.5, "ry": 1.0},
	],
	"catchment": [
		{"id": "input",  "polarity": "resource", "resource_kind": "water", "rx": 0.5, "ry": 0.0},
		{"id": "output", "polarity": "resource", "resource_kind": "water", "rx": 0.5, "ry": 1.0},
	],
	# Grow bed / plant: sunlight is optional+non-blocking (ambient SoI PAR);
	# water is required; nutrients optional (if wired, then depleting blocks);
	# biomass out to a resource tank.
	"plant": [
		{"id": "sunlight_in", "polarity": "resource", "resource_kind": "sunlight", "rx": 0.5, "ry": 0.0},
		{"id": "water_in", "polarity": "resource", "resource_kind": "water", "rx": 0.22, "ry": 0.0},
		{"id": "nutrients_in", "polarity": "resource", "resource_kind": "nutrients", "rx": 0.78, "ry": 0.0},
		{"id": "biomass_out", "polarity": "resource", "resource_kind": "biomass", "rx": 0.5, "ry": 1.0},
	],
	"compound": [
		{"id": "in_ac_1",   "polarity": "ac",       "rx": 0.35, "ry": 0.0},
		{"id": "in_dc_1",   "polarity": "positive", "rx": 0.65, "ry": 0.0},
		{"id": "out_ac_1",  "polarity": "ac",       "rx": 0.35, "ry": 1.0},
		{"id": "out_dc_1",  "polarity": "positive", "rx": 0.65, "ry": 1.0},
	],
	# Shelly Pro 4PM: 1 AC feed in (top-center), 4 circuit outputs (bottom, evenly spaced)
	"shelly4pm": [
		{"id": "ac_in",     "polarity": "ac", "rx": 0.5, "ry": 0.0},
		{"id": "circuit_0", "polarity": "ac", "rx": 0.2, "ry": 1.0},
		{"id": "circuit_1", "polarity": "ac", "rx": 0.4, "ry": 1.0},
		{"id": "circuit_2", "polarity": "ac", "rx": 0.6, "ry": 1.0},
		{"id": "circuit_3", "polarity": "ac", "rx": 0.8, "ry": 1.0},
	],
	# Spiderbox: AC in → 6 switched outlets
	"spiderbox": [
		{"id": "ac_in",     "polarity": "ac", "rx": 0.5, "ry": 0.0},
		{"id": "circuit_0", "polarity": "ac", "rx": 0.12, "ry": 1.0},
		{"id": "circuit_1", "polarity": "ac", "rx": 0.28, "ry": 1.0},
		{"id": "circuit_2", "polarity": "ac", "rx": 0.44, "ry": 1.0},
		{"id": "circuit_3", "polarity": "ac", "rx": 0.60, "ry": 1.0},
		{"id": "circuit_4", "polarity": "ac", "rx": 0.76, "ry": 1.0},
		{"id": "circuit_5", "polarity": "ac", "rx": 0.92, "ry": 1.0},
	],
	# Breaker panel: AC in → branch breakers (up to 8 positions)
	"breaker_panel": [
		{"id": "ac_in",     "polarity": "ac", "rx": 0.5, "ry": 0.0},
		{"id": "circuit_0", "polarity": "ac", "rx": 0.10, "ry": 1.0},
		{"id": "circuit_1", "polarity": "ac", "rx": 0.21, "ry": 1.0},
		{"id": "circuit_2", "polarity": "ac", "rx": 0.32, "ry": 1.0},
		{"id": "circuit_3", "polarity": "ac", "rx": 0.43, "ry": 1.0},
		{"id": "circuit_4", "polarity": "ac", "rx": 0.54, "ry": 1.0},
		{"id": "circuit_5", "polarity": "ac", "rx": 0.65, "ry": 1.0},
		{"id": "circuit_6", "polarity": "ac", "rx": 0.76, "ry": 1.0},
		{"id": "circuit_7", "polarity": "ac", "rx": 0.87, "ry": 1.0},
	],
}

# ---------------------------------------------------------------------------
# Pan / zoom
# ---------------------------------------------------------------------------
## Canvas zoom range — keep in sync with GraphLayout.ZOOM_* (effectively
## unbounded for Site Plan + freeform framing / centimetre footprints).
const ZOOM_MIN       := GraphLayout.ZOOM_MIN
const ZOOM_MAX       := GraphLayout.ZOOM_MAX
const VALUE_EPS      := 0.0005
const REDRAW_INTERVAL := 0.05
## At high sim speeds, full-canvas redraw + chase trails dominate CPU; drop to
## ~6–8 fps and force wire simplify so 1440×/Max stay interactive.
const REDRAW_INTERVAL_HIGH_SPEED := 0.1
## Sim speed (× real time, see tick()) from which the high-speed LOD applies.
const HIGH_SPEED_FLOW_MULT := 300.0
## A sim tick that changed what the cards show asks for a redraw
## (request_sim_redraw); it is drawn at most this often. Telemetry used to
## queue a full redraw on nearly every frame the clock ran (gv_draw 0.5
## calls a frame, ~7 ms each on Mount Vernon), on top of the flow cadence.
const SIM_REDRAW_INTERVAL := 0.1
## ~1 sim-hour per real-hour; used to scale flow-dot speed with simulation time_scale.
const REALTIME_SCALE_REF := 1.0 / 3600.0

## Wire chase + glow: peak reference power (W) for glow width scaling
const WIRE_GLOW_W_REF := 3500.0
## Minimum visible flow estimate for idle or unknown segments (W)
const WIRE_FLOW_FLOOR := 6.0
const WIRE_GLOW_MIN := 0.28
const WIRE_GLOW_MAX := 1.0
## Chase segments (bright dots) along the curve — base count; scaled up with power
const WIRE_CHASE_COUNT := 5
const WIRE_CHASE_SPACING := 0.09
## Chase segments threshold — below this actual-watt value the wire is considered dead
const WIRE_DEAD_W := 3.0
## Base wire body width (px); thickened at high power
const WIRE_BASE_W := 3.8

## Flow-rendering level-of-detail. The 5-pass glow halo + chase trail were
## tuned per-wire without regard to how many wires are on screen at once —
## fine with a handful of wires, wasteful with dozens. When many wires are
## visible, or the view is zoomed out enough that the extra detail isn't
## perceptible anyway, drop to a single glow pass and a single (bright-head)
## chase dot instead of a full trail — flow direction/activity stays legible,
## the decorative glow/trail depth does not. Recomputed once per
## _draw_connections() pass, read by the per-wire draw functions below.
const WIRE_LOD_HIGH_COUNT := 40
const WIRE_LOD_ZOOM_CUTOFF := 0.45
## Also simplify when zoomed WAY in (Elevation megapixel era) — width∝zoom
## otherwise floods fill-rate even with few wires.
const WIRE_LOD_ZOOM_HIGH := 4.0
## Screen-px caps so Elevation strokes/chips don't grow with zoom forever.
const ELEV_WIRE_MAX_PX := 8.0
const ELEV_STROKE_MAX_PX := 6.0
const ELEV_CHIP_MAX_PX := 96.0
const ELEV_CHIP_MIN_PX := 28.0
const ELEV_CHIP_MIN_H_PX := 16.0
## Compact elev pads (chips off): hit floors stay small so ports don't own the disc.
const ELEV_HIT_MIN_PX := 14.0
const ELEV_PORT_GRAB_MIN_PX := 5.0
## Site Plan port dot / grab radii (screen px) — see _draw_port_dot.
const SITE_PORT_DOT_MIN_PX := 3.5
const SITE_PORT_DOT_MAX_PX := 7.0
const SITE_PORT_GRAB_MIN_PX := 8.0
const SITE_PORT_GRAB_MAX_PX := 14.0
const ELEV_PORT_GRAB_MAX_PX := 9.0
## Faster wheel than freeform 1.08 — deep elev detail needs big steps.
const ELEV_WHEEL_ZOOM := 1.22
const PHYS_WIRE_CORNER_MAX_PX := 14.0
var _wire_lod_simplify: bool = false
## Set each tick when sim speed is high — forces wire simplify + thinner dashes.
var _high_speed_lod: bool = false
## Baked DEM section profile (invalidate on heading/offset/SoI/DEM — not pan/zoom).
var _elev_along: PackedFloat32Array = PackedFloat32Array()
var _elev_y: PackedFloat32Array = PackedFloat32Array()
var _elev_bake_key: String = ""
## Elevation deep-zoom: content is relative to this metre-space focus so
## `(along - anchor) * s` stays small (no float blow-up / pan discontinuity).
var _elev_anchor_along_m: float = 0.0
var _elev_anchor_elev_m: float = NAN
var _elev_anchor_inited: bool = false
## On-screen wire length (px) at which the reference segment counts below
## (28/34/24/28/30) apply at full strength; shorter/zoomed-out wires use
## proportionally fewer bezier segments down to a legibility floor.
const WIRE_SEG_REF_LEN := 260.0

var _pan:            Vector2 = Vector2.ZERO
var _zoom:           float   = 1.0
## Per-view camera slots, so no view can destroy another's framing. There is ONE
## live `_pan`/`_zoom` (every existing writer below keeps mutating it directly);
## `set_view_mode` captures the outgoing view's framing into its slot and restores
## the incoming one. Capturing at the SWITCH rather than guarding each of the ten
## `_zoom` write sites is deliberate — an eleventh writer added later cannot break
## the decoupling by forgetting to opt in.
## Slot shape: {zoom, pan, along_m, elev_m, anchor_inited} (the elev anchors are
## meaningful only for VIEW_ELEVATION, which folds its pan into them).
var _view_cam: Dictionary = {}
var _dragging:       bool    = false
var _last_drag_pos:  Vector2 = Vector2.ZERO
var _pan_button:     int     = -1
var pan_right_mouse: bool    = true
## Shift+LMB orbit while live SoI preview is showing behind the graph.
var _soi_orbit_dragging: bool = false
## Bottom-right (rect) or right-edge (circle) resize of the selected node.
var _resize_dragging: bool = false
var _resize_item_id: String = ""
var _resize_start_screen: Vector2 = Vector2.ZERO
var _resize_start_size: Vector2 = Vector2.ZERO  # freeform width/height or footprint_m
var _resize_circular: bool = false
const RESIZE_HANDLE_PX := 10.0
const RESIZE_HIT_PAD := 14.0

# ---------------------------------------------------------------------------
# Item drag
# ---------------------------------------------------------------------------
var _item_dragging:       bool    = false
var _item_drag_duplicated: bool    = false
## Modifiers of the last mouse-button event. Read from the EVENT, not the key
## table: Input.is_key_pressed misses a modifier carried only by the click (and
## goes stale when a release is lost to Alt+Tab).
var _press_ctrl: bool = false
var _press_shift: bool = false
## Ctrl-click toggles a node in/out of the selection. The decision waits for
## the release — Ctrl-DRAG still duplicates — so the press remembers whether
## the node was already selected.
var _item_press_toggle: bool = false
var _item_press_was_selected: bool = false
var _item_drag_id:        String  = ""
var _item_drag_start_px:  Vector2 = Vector2.ZERO
var _item_drag_start_pos: Vector2 = Vector2.ZERO
const DRAG_THRESHOLD := 4.0
const TOUCH_DRAG_THRESHOLD := 10.0
const TOUCH_PORT_GRAB_MIN := 28.0
const TOUCH_SNAP_RADIUS_MIN := 44.0
## Minimum pick radius (px) for waypoints and ortho/metro segments on touch.
const TOUCH_SEGMENT_PICK_MIN := 22.0
const TOUCH_BODY_INSET := 28.0
const TOUCH_LOAD_BODY_INSET_X := 40.0
const TOUCH_LOAD_BODY_INSET_Y := 36.0
const TOUCH_DOUBLE_TAP_SEC := 0.38
const TOUCH_DOUBLE_TAP_DIST := 28.0

# ---------------------------------------------------------------------------
# Touch / pointer (Sharp panels and other touchscreens)
# ---------------------------------------------------------------------------
var _touch_positions: Dictionary = {}   # index -> Vector2
var _touch_primary_index: int = -1
var _touch_pan_active: bool = false
var _touch_pan_last_mid: Vector2 = Vector2.ZERO
## Mean finger distance from the touch centroid at the last drag frame — pinch
## zoom compares the current spread against this to derive a zoom factor.
var _touch_pan_last_spread: float = 0.0
var _last_tap_time: float = 0.0
var _last_tap_pos: Vector2 = Vector2.ZERO
var _last_tap_item_id: String = ""
var _touch_interaction: String = ""   # "", "item", "wire", "marquee", "pan"

# ---------------------------------------------------------------------------
# Wire drag (create-connection by dragging from a port)
# ---------------------------------------------------------------------------
var _wire_dragging:      bool       = false
## Site Plan: the stream under a water wire drag ({fid, seg, name}) — drawn
## highlighted and taken as the drop target when no port is within reach.
var _wire_stream_hit: Dictionary = {}
const STREAM_DROP_PX := 16.0
var _wire_src_item_id:   String     = ""
var _wire_src_resource_kind: String = ""
## Set by SystemGraphView — supplies resource wire flow estimates.
var resource_flow_engine: RefCounted = null
## Set by SystemGraphView each tick from SolarUI:
## {battery_w: float (+charge / −discharge), valid: bool}. Wire animation
## prefers this real number over the |net| heuristic when valid.
var live_power_hint: Dictionary = {}


## The battery flow (W, + charging) for the system the open scope belongs to:
## the site's from live_power_hint, or a vehicle's / camp's own from its
## "islands" map (plans/GRAPH_SYSTEMS_UX_PLAN.md Phase 0).
func hint_battery_w(fallback: float = 0.0) -> float:
	if not bool(live_power_hint.get("valid", false)):
		return fallback
	if model != null:
		var island := str(GraphSystems.island_scopes(model).get(active_scope_id, ""))
		if not island.is_empty():
			return float((live_power_hint.get("islands", {}) as Dictionary).get(island, 0.0))
	return float(live_power_hint.get("battery_w", fallback))
## Set by SystemGraphView — GraphModelPreviewService for GLB card thumbnails.
var model_preview_service: Node = null
var _wire_src_handle_id: String     = ""
var _wire_src_polarity:  String     = ""
var _wire_src_pos:       Vector2    = Vector2.ZERO
var _wire_src_tangent:   Vector2    = Vector2.ZERO
var _wire_cursor_pos:    Vector2    = Vector2.ZERO
var _wire_snap:          Dictionary = {}    # nearest compatible/incompatible port
var _wire_snap_valid:    bool       = false
## Drop-to-body hub target while dragging a resource wire onto a tank circle.
var _wire_hub_drop:      Dictionary = {}    # {item_id, kind, angle_rad, role}
const SNAP_RADIUS_PX := 24.0

## Drag an existing hub port around the perimeter (Alt+drag or dedicated grab).
var _hub_port_dragging:  bool   = false
var _hub_port_item_id:   String = ""
var _hub_port_handle_id: String = ""

# ---------------------------------------------------------------------------
# Selection
# ---------------------------------------------------------------------------
var selected_item_id:       String = ""
var selected_item_ids:      Array[String] = []
var selected_connection_id: String = ""
var _item_drag_ids:         Array[String] = []
var _item_drag_start_map:   Dictionary = {}
## Elevation view: starting elevation_m per dragged item (manual vertical moves).
var _item_drag_start_elev:  Dictionary = {}
## Site view (orbited): world-ground site metres under the cursor at drag start,
## so camera-projected drags keep the per-item offset from the pointer.
var _item_drag_cursor_site_start: Vector2 = Vector2.ZERO
## Elevation view (orbited): section-plane hit under the cursor at drag start
## `{site_x_m, site_z_m, elevation_m}` so tilt-aware drags stay under the pointer.
var _item_drag_cursor_elev_start: Dictionary = {}
var _marquee_selecting:     bool = false
var _marquee_start:         Vector2 = Vector2.ZERO
var _marquee_end:           Vector2 = Vector2.ZERO
## Screen-space hit rects for destroyed-controller Reset buttons (cleared each draw).
var _controller_reset_rects: Dictionary = {}
## "<item_id>|<handle_id>" set of ambient documentary ports that carry a wire —
## see _refresh_ambient_wired_ports / is_ambient_doc_handle.
var _ambient_wired_ports: Dictionary = {}
## Short-lived smoke puffs when a controller is destroyed: {item_id, center, age}.
var _destroy_fx: Array = []
var _needs_continuous_redraw: bool = false
## Alert-state pulse: decoupled from _flow_phase so it animates in build/paused
## mode too (a faulted/starved node should still pulse when the sim is paused),
## but at a coarse ~10 fps cadence instead of forcing the 20 fps interactive loop.
## `_alert_nodes_present` is derived from the previous draw (`_alert_seen_this_draw`)
## so we never scan the model separately just to pick a redraw rate.
var _alert_phase: float = 0.0
var _alert_nodes_present: bool = false
var _alert_seen_this_draw: bool = false
const ALERT_REDRAW_INTERVAL := 0.1
## Shared pill-badge renderer for the unified node-state chip.
var _state_badge := GraphNodeRendererV2.new()

## 2D wire waypoint drag (graph-space coords stored on connection).
var _waypoint_dragging:  bool   = false
var _waypoint_drag_conn: String = ""
var _waypoint_drag_idx:  int    = -1

## Orthogonal segment drag (draw.io-style: shift H/V runs).
var _ortho_seg_dragging:     bool                = false
var _ortho_seg_drag_conn:    String              = ""
var _ortho_seg_drag_idx:     int                 = -1
var _ortho_seg_drag_horiz:   bool                = false
var _ortho_drag_poly_start:  PackedVector2Array  = PackedVector2Array()
var _ortho_drag_start_graph: Vector2             = Vector2.ZERO

signal item_selected(item_id: String)
signal item_double_tapped(item_id: String)
signal items_multi_selected(item_ids: Array)
## The Flows lens's "Group" chip (or its Ctrl+G): group the selection.
signal group_selection_requested()
signal connection_selected(conn_id: String)
signal compound_open_requested(item_id: String)
## Zoom-out past a floor while inside a sub-canvas — pop up to the parent scope.
signal scope_pop_requested()
signal layout_changed()
## A freeform drag moved nodes (emitted once, on release). The view records ONE
## undo step for it — drags were the only common edit Ctrl+Z could not undo.
signal items_moved(item_ids: Array)
## A world pin was dropped (Globe / Site Plan / Elevation pin drag). `vertical_set`
## = the drag set the height by hand (Elevation); otherwise the pin sits on the
## ground and the view may bury an outlet invert under it.
signal world_pin_moved(item_id: String, site: Vector2, elev_m: float, vertical_set: bool)
## Connect tool (Globe / Site Plan pins): a run from one node's port to
## another's, through ground waypoints (world points). The view makes the
## connection and routes it in 3D.
signal world_connect_requested(src_item: String, src_handle: String, dst_item: String,
		dst_handle: String, waypoints: Array)
signal connect_tool_cancelled()
## A 3D run's bends edited in the Globe / pin-mode Site Plan: `route` is the
## new `route_3d` (dicts {x, y, z}); the view locks it, rebuilds, re-measures.
signal world_route_edited(conn_id: String, route: Array)
## "Place it here" for a node with no 3D twin (world = the ground point).
signal world_place_requested(item_id: String, world: Vector3)
signal resource_containers_merged(target_id: String, absorbed_id: String, kind: String)
signal controller_reset_pressed(item_id: String)
## The "Watch" pill on a festival camp card: open the settlement view over
## that camp (the project panel's Watch, from the graph).
signal camp_watch_pressed(item_id: String)
## Phase 4 (graph <-> 3D): the node under the pointer changed ("" = none);
## a card's twin badge was clicked; a dot on the freeform site inset.
signal item_hovered(item_id: String)
signal twin_badge_pressed(item_id: String)
signal open_loops_badge_pressed(item_id: String)
signal inset_system_pressed(item_id: String)
var _camp_watch_rects: Dictionary = {}
## SoI live preview camera — Shift+drag orbit, Shift+wheel zoom.
signal soi_preview_orbit(relative: Vector2)
signal soi_preview_zoom(zoom_in: bool)
## Elevation: Shift+drag rotates the section heading (continuous).
signal elevation_heading_changed(heading_rad: float)
## Elevation CT: slice depth along the cross-axis (−R…+R metres).
signal elevation_section_offset_changed(offset_m: float)
## Site Plan empty-canvas click (world designate tools).
signal site_background_clicked(screen_pos: Vector2)
## Site Plan: a water wire pulled off a hydro turbine was dropped ON a stream
## (or on the outlet of one of its penstock / pipe runs). The view turns that
## reach into the turbine's penstock (SystemGraphView.tap_stream_for_turbine).
signal stream_tap_requested(feature_id: String, seg: int, turbine_id: String, handle_id: String)
## Designate tool mode: "" | "catchment" | "crop" (set by SystemGraphView).
var site_designate_mode: String = ""

# ---------------------------------------------------------------------------
# External references (set by SystemGraphView)
# ---------------------------------------------------------------------------
var model:        GraphModel = null
## True when inverter AC output is shed (low SOC / overload lockout).
var _ac_shed_active: bool = false
## "build" or "test" — set by SystemGraphView when mode toggle changes.
var current_mode: String     = "build"
## Layout projection: freeform | site | elevation.
var view_mode: String        = GraphSiteLayout.VIEW_FREEFORM
## Cross-section heading for elevation view (radians; 0 = +X / east).
var elevation_heading_rad: float = 0.0
## CT slice depth along the cross-axis (−SoI radius…+radius metres).
var elevation_section_offset_m: float = 0.0
## Vertical exaggeration for elevation profile (1 or 5).
## When Elev 3D section is on, draw/pan use 1× via `_elev_exaggeration_draw()`.
var elevation_exaggeration: float = 5.0
## Elevation overlay visibility (View options ▾). Defaults match Elev 3D on.
var elev_show_dem_overlay: bool = true
var elev_show_chips: bool = false
var elev_show_ports: bool = false
## Site Plan: show node port dots. Off = tidy (wires still draw — separate path).
var site_show_ports: bool = true
var elev_show_schematic_wires: bool = false
var elev_show_projected_pipes: bool = false
## Current visible graph scope. Root matches historical behavior.
var active_scope_id: String  = "root"
## System id -> board level ("ok" | "warn" | "crit" | "idle"), pushed by the
## view once a second: pins and the site inset colour systems by it.
var system_status: Dictionary = {}
## System id -> the board's first reason ("" when fine), for the camp card.
var system_reasons: Dictionary = {}
## The freeform corner map of every system (View ▾ → Site map inset).
var site_inset: bool = true
var _twin_badge_rects: Dictionary = {}
var _inset_rect := Rect2()
var _inset_dots: Array = []      # [[id, Vector2]] ("" = the site's own system)
var _hover_emit_id := ""
const SYSTEM_LEVEL_COLORS := GraphTheme.LEVELS
## System id -> [battery 0..1 (-1 none), net kW], pushed with system_status.
var system_live: Dictionary = {}


## Seconds of allowed status motion (the alert phase; frozen with the clock
## unless "animate flow when paused" is on).
func _status_t() -> float:
	return _alert_phase / 1.6


## Tell the view which node the pointer is over (change-gated).
func _set_hover_item(item_id: String) -> void:
	if item_id == _hover_emit_id:
		return
	_hover_emit_id = item_id
	item_hovered.emit(item_id)

## Global wire-style override (set by the toolbar "Wire style" control). Empty
## string = use each connection's own `line_style`; otherwise this value
## ("bezier" | "orthogonal" | "metro") is drawn for EVERY connection without
## mutating the model, so the choice is a live, reversible view preference. Use
## `_effective_line_style(conn)` everywhere a connection's style is read.
var wire_style_override: String = ""


## Resolve the drawn style for a connection: the global override wins when set,
## otherwise the connection's own persisted `line_style`.
func _effective_line_style(conn: Dictionary) -> String:
	# Site Plan metro overlay forces freeform-style metro ribbons.
	if view_mode == GraphSiteLayout.VIEW_SITE and site_wire_mode == "metro":
		return "metro"
	if not wire_style_override.is_empty():
		return wire_style_override
	return str(conn.get("line_style", "bezier"))


## True when Site Plan should draw 2D schematic wires (metro overlay).
func _site_draws_schematic_wires() -> bool:
	return view_mode == GraphSiteLayout.VIEW_SITE and site_wire_mode == "metro"


## Node body rendering for model-bearing nodes: "preview" = full-bleed GLB
## thumbnail (default); "card" = classic framed node card. View options ▾.
var node_display_mode: String = "preview"
## Layout ▾ → Show models. A node with a linked model is drawn AS that model:
## a picture from the default angle on the flat graph, the mesh itself in the
## 3D ring, and the placed model (no card frame) in Site Plan and Elevation.
var show_as_models: bool = false
var _model_stage: GraphModelStage = null
## Title band on full-bleed preview nodes (View options ▾ toggle).
var show_preview_labels: bool = true
## Freeform-only display scale for the SoI reference ring. Shift+scroll (with
## the SoI bubble preview OFF) resizes just the ring; plain scroll zooms both.
var soi_ring_scale: float = 1.0
## Site Plan radial layout: dragging a bound node auto-yaws its 3D twin
## tangential to the circle around the SoI center (radially planned sites —
## e.g. Burning Man — without hand-tuning every model's yaw).
var radial_layout_mode: bool = false
## Site Plan: show labels on magnifier rings (rings themselves always draw).
var site_show_chips: bool = true
## Site Plan wire overlay: none | metro | prefer_3d (default metro → 2D wires to rings).
var site_wire_mode: String = "metro"
## Optional: live-sync bound 3D twin while a Site Plan magnifier is dragged.
## Signature: (item_id: String, site_xz: Vector2) -> void
var site_drag_sync_prop: Callable = Callable()
## Hovered graph item id in Site Plan (magnifier glow).
var _site_hover_item_id: String = ""
## Working radius (m) for radial guides / array — independent of SoI R.
var site_working_radius_m: float = NAN
## Optional GraphSpatialEdit (SystemGraphView) for 3D prop pick/drag in Site/Elev.
var spatial_edit = null
## Array ghost previews from spatial_edit (site metres → drawn each frame).
var site_array_ghosts: Array = []

## When true, PBI (fundamental resource) nodes are drawn as a fixed screen-space
## bar pinned along the top of the canvas rather than floating in graph space.
## Set by SystemGraphView from the "Show PBI bar" toggle + save state.
var pbi_bar_pinned: bool = true

## Screen rects + resolved output-port info of the pinned PBI pills for the
## current draw, so hit-testing (wire-drop / click-select) works against the bar.
## item_id -> {rect: Rect2, port: Dictionary(handle info)}
var _pbi_pill_rects: Dictionary = {}


## True when PBI nodes should be pinned to the top bar instead of drawn in the
## graph. Only meaningful at the root scope (PBIs live at root).
func _pbi_pinned_active() -> bool:
	return pbi_bar_pinned and active_scope_id == "root"

var _flow_phase:   float = 0.0
var _redraw_accum: float = 0.0
## Set by request_sim_redraw (sim telemetry); cleared when tick() redraws.
var _sim_redraw_pending := false
## Benches only: when on, each card's draw time accumulates in draw_profile
## by "type/compound_kind" (µs, and "#n" draws).
var draw_profile_on := false
var draw_profile: Dictionary = {}

# ---------------------------------------------------------------------------
# Shared styleboxes
# ---------------------------------------------------------------------------
var _sb_node_base: StyleBoxFlat
## Reused for running/alert state halos (rounded to match node corner radius).
var _sb_state_highlight: StyleBoxFlat


func _ready() -> void:
	clip_contents = true
	mouse_filter  = Control.MOUSE_FILTER_STOP
	focus_mode    = Control.FOCUS_NONE

	_sb_node_base = StyleBoxFlat.new()
	_sb_node_base.bg_color = Color(0.09, 0.12, 0.21, 0.97)
	_sb_node_base.set_border_width_all(1)
	_sb_node_base.border_color = Color(0.28, 0.36, 0.52, 0.85)
	_sb_node_base.set_corner_radius_all(12)
	_sb_node_base.shadow_color = Color(0.0, 0.0, 0.0, 0.28)
	_sb_node_base.shadow_size = 3
	_sb_state_highlight = StyleBoxFlat.new()
	_sb_state_highlight.set_corner_radius_all(12)


# ---------------------------------------------------------------------------
# Frame tick — drives flow animation and periodic redraws
# ---------------------------------------------------------------------------

## Live simulation time-scale multiplier — 1.0 = real-time, >1 = fast-forward.
## Stored each tick so wire renderers can scale chase dot count/speed.
var _sim_flow_mult: float = 1.0
## Animate wire flow while the clock is paused or held (Display pref, default
## on). Flow used to animate only in "test" mode, i.e. while time_scale > 0 —
## so a paused graph never showed which way anything flowed, and the bootcamp's
## 24 h playback (which holds the clock at 0 while it scrubs the baked day)
## played back with every wire frozen. Paused flow runs at a calm fixed pace.
var flow_when_paused: bool = true
## Draw the SoI reference ring behind freeform cards (Display pref, default off).
var freeform_soi_ring: bool = false
## Watts/volts pills on live wires (Display pref, default on).
var wire_value_labels: bool = true
## Hover a freeform node: what feeds it and what it feeds stay lit, the rest
## dims (Display pref "path_highlight", default on). Item / connection id sets;
## empty = no focus.
var path_highlight: bool = true
var _path_focus_src := ""
var _path_items: Dictionary = {}
var _path_conns: Dictionary = {}
## Wire value pills placed this draw (collision list — see _draw_flow_label).
var _label_rects: Array[Rect2] = []
## Several wires on one port fan out of a short shared trunk (GraphWireBundles,
## Display pref "wire_bundling", default on). The plan is rebuilt every draw
## and kept for the hit test, so a click lands on the wire you see.
var wire_bundling: bool = true
var _bundle_plan: Dictionary = {}
## True when the last draw animated at least one wire. Only then does tick()
## hold the 20 Hz cadence: "animate flow when paused" made flow_live true all
## the time, so a graph with nothing flowing redrew 20× a second for nothing.
var _flowing_drawn := false
## The graph's flow style (GraphFlowStyle): how flow shows on every wire.
## Set by SystemGraphView from the save / prefs; Classic keeps the old look.
var flow_style: Dictionary = GraphFlowStyle.resolve({})
## Per scale key (resource kind or "electricity"): the eased biggest flow on
## screen, which the Sankey widths are measured against.
var _flow_refs: Dictionary = {}
## Per wire: the displayed (smoothed) value, for the style's averaging.
var _flow_smooth: Dictionary = {}
## Per draw: each visible wire's flow estimate, its scale key + value, and
## the ribbon width drawn (the hit test widens to it).
var _flow_est_cache: Dictionary = {}
var _ribbon_w_cache: Dictionary = {}
## Per draw: {scale key: {ref, color, unit, resource}} for the scale legend.
var _flow_legend_rows: Dictionary = {}
## The pattern clock (s): advances only while flow is shown moving.
var _flow_clock: float = 0.0
## Sim hours since the last draw (for the display averaging).
var _flow_sim_dt_h: float = 0.0
var _flow_last_draw_ms: int = 0
## The Flows lens (GraphFlowLens): the scope laid out as a loop Sankey.
var _flow_lens: GraphFlowLens = GraphFlowLens.new()
## FlowHistory, set by the view: the lens's 24 h / 7 day windows read it.
var flow_history: FlowHistory = null
## The sim hour "now" for the history windows (set by the view each tick).
var flow_now_abs_h: float = NAN
var _flows_drag := false
var _flows_drag_moved := false
var _flows_press_pos := Vector2.ZERO
var _flows_fitted := false
## Lens choices that survive a reload (the view saves them with the graph).
var flows_channel: String = ""
var flows_window: String = "now"
## "column" (a loop Sankey) or "torus" (the same flows as a field round a
## central energy axis: ToroidFlowLayout).
var flows_shape: String = "column"
## The lens input is rebuilt at most this often (it estimates every wire):
## it used to be rebuilt on every draw, 20 times a second while flow moved.
const FLOWS_INPUT_MS := 700
var _flows_inp: Array = []
var _flows_inp_key: String = ""
var _flows_inp_ms: int = -1000000
## A node being dragged in the lens: its id, where it was grabbed (graph
## units from its centre) and whether the pointer has moved yet.
var _flows_node_drag: String = ""
## Flows lens multi-select: the other selected nodes a drag carries along
## ({id: offset from the pointer}), the marquee (Shift / Ctrl + drag on the
## background), and pictures still being drawn (a redraw is due).
var _flows_group_grab: Dictionary = {}
var _flows_marquee := false
var _flows_marquee_from := Vector2.ZERO
var _flows_marquee_to := Vector2.ZERO
var _flows_marquee_add := false
var _flows_icon_wait := false
var _flows_node_grab := Vector2.ZERO
var _flows_node_moved := false
## Per-draw caches (valid while _draw_cache_active): each card asked for its
## resolved handles and scanned EVERY wire for its wired ports, several times
## a card — O(items × wires) per draw.
var _handles_cache: Dictionary = {}
var _hinfo_cache: Dictionary = {}
var _wired_cache: Dictionary = {}
var _wired_cache_ready := false
## Solar arrays' panels by layout index + live watts, per draw (the card's
## miniature tints each cell by its panel).
var _array_draw_cache: Dictionary = {}
static var _touchscreen := -1
## True while a pre-baked run plays back (the tutorial / challenge engines).
var flow_playback: bool = false
var _flow_live: bool = false

func tick(delta: float, sim_time_scale: float = -1.0) -> void:
	_refresh_ac_shed_state()
	if _v3.active() and _v3.advance(delta):
		queue_redraw()
	# Flow dots: only in test mode; speed tracks simulation time_scale; paused when scale <= 0.
	var flow_mult := 1.0
	if sim_time_scale >= 0.0:
		if sim_time_scale <= 0.0:
			flow_mult = 0.0
		else:
			flow_mult = clampf(sim_time_scale / REALTIME_SCALE_REF, 0.15, 80.0)
	var clock_running := flow_mult > 0.0
	if sim_time_scale > 0.0:
		_flow_sim_dt_h += delta * sim_time_scale
	if flow_mult <= 0.0 and (flow_when_paused or flow_playback):
		flow_mult = 1.0
	_flow_live = current_mode == "test" or flow_when_paused or flow_playback
	_sim_flow_mult = flow_mult
	# The LOD keys on the real speed: flow_mult is clamped to 80, so comparing
	# it with 300 never turned the LOD on at all.
	_high_speed_lod = sim_time_scale > 0.0 \
		and sim_time_scale / REALTIME_SCALE_REF >= HIGH_SPEED_FLOW_MULT
	if _flow_live and (flow_mult > 0.0 or _ac_shed_active):
		var vis_speed := 2.5 * clampf(pow(maxf(flow_mult, 0.2), 0.45), 0.15, 5.0)
		if _ac_shed_active and flow_mult <= 0.0:
			vis_speed = 6.0
		_flow_phase = fmod(_flow_phase + delta * vis_speed, TAU)
		# The ribbons' pattern clock: plain real seconds, never wrapped (the
		# pattern takes its own fposmod), so a cue never jumps. Its speed
		# along a wire comes from the flow, not from the sim speed.
		_flow_clock += delta
		if _flowing_drawn or _ac_shed_active:
			_needs_continuous_redraw = true
	if view_mode == GraphSiteLayout.VIEW_FLOWS:
		if _flow_lens.advance(delta):
			_needs_continuous_redraw = true
		if _flow_live and flow_mult > 0.0:
			_flowing_drawn = true
	# Automation flash pulse decay
	if not _item_flash.is_empty():
		for fid: Variant in _item_flash.keys():
			_item_flash[fid] = float(_item_flash[fid]) - delta
			if float(_item_flash[fid]) <= 0.0:
				_item_flash.erase(fid)
		_needs_continuous_redraw = true
	# Smoke / destroy FX decay
	var fx_alive := false
	var fx_hot := false
	for i in range(_destroy_fx.size() - 1, -1, -1):
		var fx: Dictionary = _destroy_fx[i]
		fx["age"] = float(fx.get("age", 0.0)) + delta
		if float(fx["age"]) > FX_LIFETIME:
			_destroy_fx.remove_at(i)
		else:
			fx_alive = true
			if float(fx["age"]) < FX_FULL_RATE_S:
				fx_hot = true
	# Alert pulse advances independently of test-mode flow so faulted/starved
	# nodes still breathe while paused — but only drives a coarse ~10 fps redraw,
	# not the 20 fps interactive loop.
	if _alert_nodes_present:
		_alert_phase = fmod(_alert_phase + delta * 1.6, TAU)
	_redraw_accum += delta
	var interval := 0.25
	if fx_hot:
		# An explosion at the normal 20 fps cadence reads as a slideshow.
		interval = 0.0
	elif (_flow_live and _flowing_drawn) or _needs_continuous_redraw or fx_alive:
		interval = REDRAW_INTERVAL_HIGH_SPEED if _high_speed_lod else REDRAW_INTERVAL
	elif _alert_nodes_present:
		interval = ALERT_REDRAW_INTERVAL
	if _sim_redraw_pending:
		interval = minf(interval, REDRAW_INTERVAL_HIGH_SPEED if _high_speed_lod else SIM_REDRAW_INTERVAL)
	# Site Plan dot motion: while people are on the plan and the sim is
	# running, hold the ~20 Hz cadence so the render-side dot interpolation
	# actually animates between 2-4 Hz population ticks. Paused
	# (flow_mult == 0) the lerp saturates and this driver stands down.
	if view_mode == GraphSiteLayout.VIEW_SITE and clock_running \
			and _npc_site_renderer != null \
			and bool(_npc_site_renderer.call("has_motion")):
		interval = minf(interval, REDRAW_INTERVAL)
	if _redraw_accum >= interval:
		_redraw_accum = 0.0
		_sim_redraw_pending = false
		queue_redraw()
		if not _flow_live and not fx_alive:
			_needs_continuous_redraw = false


# ---------------------------------------------------------------------------
# Input
# ---------------------------------------------------------------------------

## The sim changed something the cards show: redraw on the tick cadence
## (SIM_REDRAW_INTERVAL) rather than this frame. Player edits and view moves
## still queue_redraw() directly.
func request_sim_redraw() -> void:
	_sim_redraw_pending = true
	invalidate_flow_estimates()


func get_view_pan() -> Vector2:
	return _pan


func get_view_zoom() -> float:
	return _zoom


func get_elev_anchor_along_m() -> float:
	return _elev_anchor_along_m


func get_elev_anchor_elev_m() -> float:
	if is_nan(_elev_anchor_elev_m):
		return _elevation_datum_m()
	return _elev_anchor_elev_m


func has_elev_anchor() -> bool:
	return _elev_anchor_inited and not is_nan(_elev_anchor_elev_m)


## Keep SoI section camera locked to Elev metre anchors.
## Dirty-flag only — force_layout_sync every wheel notch re-crops the SubViewport
## and fights fast deep zoom (stutter + lost cursor focus).
func _notify_elev_soi_layout() -> void:
	if soi_preview_service == null or not is_instance_valid(soi_preview_service):
		return
	if soi_preview_service.has_method("mark_layout_dirty"):
		soi_preview_service.call("mark_layout_dirty")


## One-shot re-capture of the live 3D disc — used when a spatial-edit prop drag /
## hover mutates the shared World3D directly, so the change shows immediately
## instead of only on the next zoom (layout dirty).
func _refresh_soi_preview() -> void:
	if soi_preview_service != null and is_instance_valid(soi_preview_service) \
			and soi_preview_service.has_method("request_refresh"):
		soi_preview_service.call("request_refresh")


## Snapshot / restore Elevation CT pan+zoom (Siphon Lab save/restore).
func get_elev_view_state() -> Dictionary:
	_ensure_elev_anchor()
	return {
		"zoom": _zoom,
		"along_m": _elev_anchor_along_m,
		"elev_m": get_elev_anchor_elev_m(),
	}


func set_elev_view_state(state: Dictionary) -> void:
	if state.is_empty():
		return
	_zoom = clampf(float(state.get("zoom", _zoom)), ZOOM_MIN, ZOOM_MAX)
	_elev_anchor_along_m = float(state.get("along_m", _elev_anchor_along_m))
	_elev_anchor_elev_m = float(state.get("elev_m", get_elev_anchor_elev_m()))
	_elev_anchor_inited = true
	_pan = Vector2.ZERO
	queue_redraw()
	if soi_preview_service != null and is_instance_valid(soi_preview_service) \
			and soi_preview_service.has_method("mark_layout_dirty"):
		soi_preview_service.call("mark_layout_dirty")


## Fit an along/elev metre window into `viewport_size` (Lab CT slot or canvas).
func frame_elevation_window(along0: float, along1: float, y0: float, y1: float,
		viewport_size: Vector2, margin: float = 0.12) -> void:
	var a0 := minf(along0, along1)
	var a1 := maxf(along0, along1)
	var e0 := minf(y0, y1)
	var e1 := maxf(y0, y1)
	var along_span := maxf((a1 - a0) * (1.0 + 2.0 * margin), 2.0)
	var elev_span := maxf((e1 - e0) * (1.0 + 2.0 * margin), 2.0)
	var vw := maxf(viewport_size.x, 8.0)
	var vh := maxf(viewport_size.y, 8.0)
	var s := minf(vw / along_span, vh / elev_span)
	_zoom = clampf(s / GraphSiteLayout.SOI_PX_PER_M, ZOOM_MIN, ZOOM_MAX)
	_elev_anchor_along_m = (a0 + a1) * 0.5
	_elev_anchor_elev_m = (e0 + e1) * 0.5
	_elev_anchor_inited = true
	# Elev disc chrome is viewport-centred — leftover freeform pan draws a
	# second offset SoI ring (the "double circle" on first Elev enter).
	_pan = Vector2.ZERO
	queue_redraw()
	_notify_elev_soi_layout()


## ---- Per-view camera slots -------------------------------------------------
## Save the live camera into `mode`'s slot.
func _capture_view_cam(mode: String) -> void:
	if mode.is_empty():
		return
	_view_cam[mode] = {
		"zoom": _zoom,
		"pan": _pan,
		"along_m": _elev_anchor_along_m,
		"elev_m": _elev_anchor_elev_m,
		"anchor_inited": _elev_anchor_inited,
	}


## Load `mode`'s slot into the live camera. False when the view was never visited
## (caller leaves whatever framing is current, so a first entry still auto-fits).
func _restore_view_cam(mode: String) -> bool:
	var slot: Dictionary = _view_cam.get(mode, {}) as Dictionary
	if slot.is_empty():
		return false
	_zoom = clampf(float(slot.get("zoom", _zoom)), ZOOM_MIN, ZOOM_MAX)
	_pan = slot.get("pan", Vector2.ZERO) as Vector2
	_elev_anchor_along_m = float(slot.get("along_m", 0.0))
	_elev_anchor_elev_m = float(slot.get("elev_m", NAN))
	_elev_anchor_inited = bool(slot.get("anchor_inited", false))
	return true


## THE way `view_mode` changes. Freeform, Site Plan, Elevation and the Hydro Lab
## each keep their own zoom/pan: opening the Lab used to overwrite the freeform
## camera (it parked the canvas in VIEW_FREEFORM, then framed it), which is why
## returning from the Lab landed on an empty, absurdly-zoomed graph.
## The Process lens (system_graph/graph_process_lens.gd), made on first use.
var _process_lens: Control = null


func process_lens() -> Control:
	return _process_lens


## Show / hide the Process lens with the view mode. `view` = the graph view.
func sync_process_lens(view: Node) -> void:
	var on := view_mode == GraphSiteLayout.VIEW_PROCESS
	if on:
		ensure_process_lens(view)
	if _process_lens != null and bool(_process_lens.call("is_active")) != on:
		_process_lens.call("set_active", on)


## Build the Process lens without showing it, so another view can ask for a
## faceplate. Creating it does not change `view_mode` and does not activate it.
func ensure_process_lens(view: Node) -> Control:
	if _process_lens == null:
		_process_lens = Control.new()
		_process_lens.set_script(load("res://system_graph/graph_process_lens.gd"))
		add_child(_process_lens)
		_process_lens.call("setup", self, view)
		if not _process_pins_pending.is_empty():
			_process_lens.call("set_pins_data", _process_pins_pending)
			_process_pins_pending = {}
		if not _process_layers_pending.is_empty():
			_process_lens.call("set_layers_data", _process_layers_pending)
			_process_layers_pending = []
		if not _process_screens_pending.is_empty():
			_process_lens.call("set_screens_data", _process_screens_pending)
			_process_screens_pending = {}
		if not _process_icons_pending.is_empty():
			_process_lens.call("set_icons_data", _process_icons_pending)
			_process_icons_pending = {}
	return _process_lens


var _process_pins_pending: Dictionary = {}
var _process_layers_pending: Array = []
var _process_screens_pending: Dictionary = {}
var _process_icons_pending: Dictionary = {}


## How the Process lens draws equipment: {view, per: {node id: view}}.
func process_icons_data() -> Dictionary:
	return _process_lens.call("icons_data") if _process_lens != null else _process_icons_pending


func set_process_icons_data(data: Variant) -> void:
	if _process_lens != null:
		_process_lens.call("set_icons_data", data)
	elif data is Dictionary:
		_process_icons_pending = (data as Dictionary).duplicate(true)


## The Process lens's widgets and screens, per scope (MimicWidgets).
func process_screens_data() -> Dictionary:
	return _process_lens.call("screens_data") if _process_lens != null else _process_screens_pending


func set_process_screens_data(data: Variant) -> void:
	if _process_lens != null:
		_process_lens.call("set_screens_data", data)
	elif data is Dictionary:
		_process_screens_pending = (data as Dictionary).duplicate(true)


func process_layers_data() -> Array:
	return _process_lens.call("layers_data") if _process_lens != null else _process_layers_pending


func set_process_layers_data(data: Variant) -> void:
	if not (data is Array):
		return
	if _process_lens != null:
		_process_lens.call("set_layers_data", data)
	else:
		_process_layers_pending = (data as Array).duplicate()


func process_pins_data() -> Dictionary:
	return _process_lens.call("pins_data") if _process_lens != null else _process_pins_pending


func set_process_pins_data(data: Variant) -> void:
	if _process_lens != null:
		_process_lens.call("set_pins_data", data)
	elif data is Dictionary:
		_process_pins_pending = (data as Dictionary).duplicate(true)


func set_view_mode(mode: String) -> void:
	if mode.is_empty() or mode == view_mode:
		return
	_capture_view_cam(view_mode)
	view_mode = mode
	if _restore_view_cam(mode):
		queue_redraw()
		_notify_elev_soi_layout()


## Save-restore only: adopt `mode` WITHOUT capturing the outgoing view. The camera
## sitting live during a load is pre-restore leftovers, not a framing anyone chose
## — capturing it would stamp it into whichever view we happened to be in.
func adopt_view_mode_no_capture(mode: String) -> void:
	if mode.is_empty():
		return
	view_mode = mode
	if _restore_view_cam(mode):
		queue_redraw()


## Save/restore every slot (graph save state). The LIVE view is folded in so the
## current framing is not lost when it has never been switched away from.
func get_view_cam_state() -> Dictionary:
	_capture_view_cam(view_mode)
	var out := {}
	for mode: String in _view_cam.keys():
		var slot: Dictionary = _view_cam[mode] as Dictionary
		var pan: Vector2 = slot.get("pan", Vector2.ZERO) as Vector2
		out[mode] = {
			"zoom": float(slot.get("zoom", 1.0)),
			"pan_x": pan.x,
			"pan_y": pan.y,
			"along_m": float(slot.get("along_m", 0.0)),
			"elev_m": float(slot.get("elev_m", NAN)),
			"anchor_inited": bool(slot.get("anchor_inited", false)),
		}
	return out


func set_view_cam_state(state: Dictionary) -> void:
	if state.is_empty():
		return
	for mode: String in state.keys():
		var s: Dictionary = state[mode] as Dictionary
		if s.is_empty():
			continue
		# elev_m is NAN until the anchor is initialised, and JSON turns NAN
		# into null on the way to disk — float(null) is a runtime error that
		# aborted every autosave restore of this state.
		var ev: Variant = s.get("elev_m", NAN)
		_view_cam[mode] = {
			"zoom": clampf(_num(s.get("zoom", 1.0), 1.0), ZOOM_MIN, ZOOM_MAX),
			"pan": Vector2(_num(s.get("pan_x", 0.0), 0.0), _num(s.get("pan_y", 0.0), 0.0)),
			"along_m": _num(s.get("along_m", 0.0), 0.0),
			"elev_m": float(ev) if (ev is float or ev is int) else NAN,
			"anchor_inited": bool(s.get("anchor_inited", false)),
		}
	# The restored save may name the view we are already sitting in.
	if _restore_view_cam(view_mode):
		queue_redraw()


## JSON-safe float read: null (a serialised NAN/INF) or a non-number falls
## back instead of throwing inside float().
static func _num(v: Variant, fallback: float) -> float:
	if v is float or v is int:
		return float(v)
	return fallback


func _ensure_elev_anchor() -> void:
	if _elev_anchor_inited:
		return
	_elev_anchor_inited = true
	if is_nan(_elev_anchor_elev_m):
		_elev_anchor_elev_m = _elevation_datum_m()
	# Migrate legacy pixel pan → metre anchor (screen = vc + pan + along*s
	# matched vc + (along - anchor)*s ⇒ anchor = -pan.x/s for along=0).
	var s := GraphSiteLayout.px_per_m(_zoom)
	if s > 1e-6 and _pan.length_squared() > 1.0:
		_elev_anchor_along_m = -_pan.x / s
		var ex := _elev_exaggeration_draw()
		_elev_anchor_elev_m = _elevation_datum_m() + _pan.y / (s * ex)
		_pan = Vector2.ZERO


func _elev_pan_by_pixels(delta_px: Vector2) -> void:
	_ensure_elev_anchor()
	var s := GraphSiteLayout.px_per_m(_zoom)
	if s < 1e-6:
		return
	var ex := _elev_exaggeration_draw()
	_elev_anchor_along_m -= delta_px.x / s
	_elev_anchor_elev_m += delta_px.y / (s * ex)
	_notify_elev_soi_layout()


func _elev_zoom_at(factor: float, screen_pos: Vector2) -> void:
	_ensure_elev_anchor()
	var old_zoom := _zoom
	_zoom = clampf(_zoom * factor, ZOOM_MIN, ZOOM_MAX)
	if is_equal_approx(_zoom, old_zoom):
		return
	var vc := size * 0.5
	var s_old := GraphSiteLayout.px_per_m(old_zoom)
	var s_new := GraphSiteLayout.px_per_m(_zoom)
	var ex := _elev_exaggeration_draw()
	# Metre under cursor stays fixed.
	var along := _elev_anchor_along_m + (screen_pos.x - vc.x) / maxf(s_old, 1e-6)
	var elev := _elev_anchor_elev_m - (screen_pos.y - vc.y) / maxf(s_old * ex, 1e-6)
	_elev_anchor_along_m = along - (screen_pos.x - vc.x) / maxf(s_new, 1e-6)
	_elev_anchor_elev_m = elev + (screen_pos.y - vc.y) / maxf(s_new * ex, 1e-6)
	_pan = Vector2.ZERO
	_notify_elev_soi_layout()
	queue_redraw()


## Returns true when the event was consumed as SoI preview camera control.
func _handle_soi_preview_camera_input(event: InputEvent) -> bool:
	# Site Plan: scroll zoom is owned by the graph (2D+3D physically linked via
	# `_zoom`). Shift+wheel must NOT steal those events for orbit zoom.
	if view_mode == GraphSiteLayout.VIEW_SITE:
		if event is InputEventMouseButton:
			var mb_site := event as InputEventMouseButton
			if mb_site.button_index == MOUSE_BUTTON_WHEEL_UP \
					or mb_site.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				return false
	# Elevation: Shift+drag rotates the section heading continuously. Wheel stays
	# graph zoom. Do not steal events for freeform orbit zoom.
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		return _handle_elevation_heading_input(event)
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.shift_pressed:
			if not mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and _soi_orbit_dragging:
				_soi_orbit_dragging = false
				accept_event()
				return true
			return false
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			soi_preview_zoom.emit(true)
			accept_event()
			return true
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			soi_preview_zoom.emit(false)
			accept_event()
			return true
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_soi_orbit_dragging = mb.pressed
			accept_event()
			return true
		return false
	if event is InputEventMouseMotion:
		if not _soi_orbit_dragging:
			return false
		var mm := event as InputEventMouseMotion
		if not mm.shift_pressed:
			_soi_orbit_dragging = false
			return false
		soi_preview_orbit.emit(mm.relative)
		accept_event()
		return true
	return false


const _ELEV_HEADING_SENS := 0.006
const _ELEV_OFFSET_SENS := 0.35


func _handle_elevation_heading_input(event: InputEvent) -> bool:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		# Wheel (with or without Shift) is the ONE zoom: cursor-anchored graph
		# zoom, which the 3D section follows through GraphElevFrame. A separate
		# Shift+wheel "section zoom" used to exist, but the anchors overwrote it
		# and the 2D overlay never saw it — a dead control that could desync.
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP \
				or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			return false
		if not mb.shift_pressed:
			if not mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and _soi_orbit_dragging:
				_soi_orbit_dragging = false
				accept_event()
				return true
			return false
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_soi_orbit_dragging = mb.pressed
			accept_event()
			return true
		return false
	if event is InputEventMouseMotion:
		if not _soi_orbit_dragging:
			return false
		var mm := event as InputEventMouseMotion
		if not mm.shift_pressed:
			_soi_orbit_dragging = false
			return false
		elevation_heading_rad = fposmod(
				elevation_heading_rad - mm.relative.x * _ELEV_HEADING_SENS, TAU)
		elevation_heading_changed.emit(elevation_heading_rad)
		# Vertical drag scrubs CT slice depth (−R…+R), not camera pitch.
		if not is_equal_approx(mm.relative.y, 0.0):
			var r_m := 150.0
			var soi_svc := _cached_autoload("/root/SoiService")
			if soi_svc != null and soi_svc.has_method("radius_m"):
				r_m = float(soi_svc.call("radius_m"))
			elevation_section_offset_m = clampf(
					elevation_section_offset_m - mm.relative.y * _ELEV_OFFSET_SENS,
					-r_m, r_m)
			elevation_section_offset_changed.emit(elevation_section_offset_m)
		queue_redraw()
		accept_event()
		return true
	return false


## Site/Elev: pick & drag 3D props via GraphSpatialEdit before chip/orbit paths.
## Site Plan: magnifier rings win over 3D prop pick when a placed item is under
## the cursor; 3D drag remains the fallback for orphan props / empty space.
func _handle_spatial_edit_input(event: InputEvent) -> bool:
	if spatial_edit == null or not _is_physical_view():
		return false
	if not spatial_edit.has_method("is_dragging"):
		return false
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return false
		if mb.pressed:
			if view_mode == GraphSiteLayout.VIEW_SITE:
				var mag := _item_at_screen(mb.position)
				if not mag.is_empty() and GraphSiteLayout.has_site_coords(mag) \
						and not _is_watershed_item(mag):
					return false
			# Shift+empty = orbit (SoI handler). Prop under cursor = drag (+ Shift yaw).
			if spatial_edit.has_method("begin_prop_drag") \
					and bool(spatial_edit.call("begin_prop_drag", mb.position, mb.shift_pressed)):
				accept_event()
				queue_redraw()
				_refresh_soi_preview()
				return true
			# 3D conduit under cursor → select the graph connection (no 2D wire hit).
			if spatial_edit.has_method("pick_at_canvas"):
				var spat: Dictionary = spatial_edit.call("pick_at_canvas", mb.position) \
						as Dictionary
				if str(spat.get("kind", "")) == "conduit":
					var cid := str(spat.get("id", ""))
					if not cid.is_empty():
						_select_connection(cid)
						accept_event()
						queue_redraw()
						return true
			return false
		if bool(spatial_edit.call("is_dragging")):
			if spatial_edit.has_method("end_prop_drag"):
				spatial_edit.call("end_prop_drag")
			accept_event()
			layout_changed.emit()
			queue_redraw()
			_refresh_soi_preview()
			return true
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if bool(spatial_edit.call("is_dragging")):
			if spatial_edit.has_method("drag_to"):
				spatial_edit.call("drag_to", mm.position, mm.shift_pressed)
			accept_event()
			queue_redraw()
			# Re-capture the disc so the moved/rotated prop shows live (the move is
			# already applied to the real 3D node; without this it only appears on zoom).
			_refresh_soi_preview()
			return true
		if view_mode == GraphSiteLayout.VIEW_SITE:
			_update_site_hover(mm.position)
		if spatial_edit.has_method("update_hover"):
			spatial_edit.call("update_hover", mm.position)
	return false


func _update_site_hover(screen_pos: Vector2) -> void:
	var hit := _item_at_screen(screen_pos)
	var hid := str(hit.get("id", "")) if not hit.is_empty() \
			and GraphSiteLayout.has_site_coords(hit) else ""
	if hid == _site_hover_item_id:
		return
	_site_hover_item_id = hid
	queue_redraw()


func _is_watershed_item(item: Dictionary) -> bool:
	if item.is_empty():
		return false
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	return str(item.get("type", "")) == "catchment" \
			and str(specs.get("catchment_kind", "")) == "watershed"


## Pond import creates a surface catchment + storage tank (+ optional hillside
## watershed). In Site/Elev physical views those catchments are twins of the
## tank — hide them so one pond doesn't draw as two/three outlines.
func _is_pond_twin_hidden(item: Dictionary) -> bool:
	if item.is_empty() or model == null or not _is_physical_view():
		return false
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	if str(item.get("type", "")) != "catchment":
		return false
	var kind := str(specs.get("catchment_kind", ""))
	if kind != "pond" and kind != "watershed":
		return false
	var tag := str(specs.get("pond_tag", ""))
	if tag.is_empty():
		tag = str(specs.get("osm_water_tag", specs.get("osm_tag", "")))
	if tag.begins_with("watershed_"):
		tag = tag.trim_prefix("watershed_")
	if tag.is_empty():
		return false
	var pond_id := str(specs.get("pond_id", ""))
	for it in model.items:
		if not (it is Dictionary):
			continue
		var os: Dictionary = (it as Dictionary).get("specs", {}) as Dictionary
		if not bool(os.get("pond_storage", false)):
			continue
		if str(os.get("osm_water_tag", "")) == tag:
			return true
		if not pond_id.is_empty() and str(os.get("pond_id", "")) == pond_id:
			return true
	return false


func _gui_input(event: InputEvent) -> void:
	# The player's own hand stops a camera fly (a long one runs up to 0.9 s and
	# would otherwise pull the view back from under the wheel or a drag).
	if (event is InputEventMouseButton and (event as InputEventMouseButton).pressed) \
			or event is InputEventScreenTouch or event is InputEventMagnifyGesture \
			or event is InputEventPanGesture:
		stop_fly()
	# Native touch — Sharp / Windows touchscreens often omit drag motion in emulated mouse.
	if event is InputEventScreenTouch:
		_handle_screen_touch(event as InputEventScreenTouch)
		return
	if event is InputEventScreenDrag:
		_handle_screen_drag(event as InputEventScreenDrag)
		return
	if event is InputEventMagnifyGesture:
		var mg := event as InputEventMagnifyGesture
		_zoom_at(mg.factor, mg.position)
		accept_event()
		return

	if _should_ignore_emulated_mouse(event):
		accept_event()
		return
	if view_mode == GraphSiteLayout.VIEW_FLOWS:
		if _handle_flows_input(event):
			accept_event()
		return
	# The Process lens is its own child control: whatever reaches the canvas
	# underneath it is not the graph's to act on.
	if view_mode == GraphSiteLayout.VIEW_PROCESS:
		return

	# Elevation soil probe: track the pointer (the readout is drawn over the
	# live cut in _draw_elev_soil_probe). Redraw only on a real move.
	if view_mode == GraphSiteLayout.VIEW_ELEVATION and event is InputEventMouseMotion:
		var mpos := (event as InputEventMouseMotion).position
		if mpos.distance_to(_elev_probe_px) > 3.0:
			_elev_probe_px = mpos
			if soi_live_preview:
				queue_redraw()
	# Globe lens: orbit / zoom / pin pick only — it is an inspection view.
	if view_mode == GraphSiteLayout.VIEW_GLOBE:
		_handle_globe_input(event)
		accept_event()
		return

	# The site editor (Site Plan's ✎ Edit site): camps and NPC spaces under the
	# pointer are its; anything it does not take falls through to the lens.
	if view_mode == GraphSiteLayout.VIEW_SITE and site_editor != null and is_instance_valid(site_editor) \
			and bool(site_editor.get("active")) and bool(site_editor.call("handle_input", event)):
		accept_event()
		return

	# World pins (Site Plan / Elevation on the pin layer): a pin under the
	# pointer wins over the 3D prop pick and every chip path.
	if _pins_mode_active() and _handle_connect_tool_input(event):
		accept_event()
		return
	if _pins_mode_active() and _handle_run_edit_input(event):
		accept_event()
		return
	if _pins_mode_active() and _handle_pin_input(event):
		accept_event()
		return

	# Site/Elev 3D prop pick/drag (wins over chip hits + Shift+orbit while dragging).
	if _handle_spatial_edit_input(event):
		return

	# SoI live preview camera (Shift+drag orbit, Shift+wheel zoom).
	if soi_live_preview and _handle_soi_preview_camera_input(event):
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		_press_ctrl = mb.ctrl_pressed or mb.meta_pressed
		_press_shift = mb.shift_pressed
		if not touchscreen_available() and _touch_input_active():
			_clear_touch_state()
		# Pan start (MMB or RMB)
		var is_pan := mb.pressed and (
			mb.button_index == MOUSE_BUTTON_MIDDLE
			or (pan_right_mouse and mb.button_index == MOUSE_BUTTON_RIGHT)
		)
		if is_pan:
			_dragging      = true
			_pan_button    = mb.button_index
			_last_drag_pos = mb.position
			accept_event()
			return
		if not mb.pressed and _dragging and mb.button_index == _pan_button:
			_dragging   = false
			_pan_button = -1
			accept_event()
			return
		# Zoom. In plain freeform (no SoI bubble preview — that path consumed
		# Shift+wheel above), Shift+scroll resizes ONLY the SoI reference ring;
		# plain scroll zooms nodes + ring together.
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			if mb.shift_pressed and view_mode == GraphSiteLayout.VIEW_FREEFORM:
				soi_ring_scale = clampf(soi_ring_scale * 1.08, 0.25, 4.0)
				layout_changed.emit()
				queue_redraw();  accept_event();  return
			var zf := _wheel_zoom_factor()
			_zoom_at(zf, mb.position);  accept_event();  return
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			if mb.shift_pressed and view_mode == GraphSiteLayout.VIEW_FREEFORM:
				soi_ring_scale = clampf(soi_ring_scale / 1.08, 0.25, 4.0)
				layout_changed.emit()
				queue_redraw();  accept_event();  return
			var zf2 := _wheel_zoom_factor()
			_zoom_at(1.0 / zf2, mb.position);  accept_event();  return
		# Left click — begin possible wire/item drag or selection
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if mb.double_click:
					var conn_dbl := _connection_at_screen(mb.position)
					if not conn_dbl.is_empty():
						var cid: String = str(conn_dbl.get("id", ""))
						if cid == selected_connection_id:
							_add_waypoint_on_connection(cid, mb.position)
						else:
							_select_connection(cid)
						accept_event()
						return
					var dbl_hit := _item_at_screen(mb.position)
					if not dbl_hit.is_empty() and str(dbl_hit.get("type", "")) == "compound":
						compound_open_requested.emit(dbl_hit.get("id", "") as String)
						accept_event()
						return
					if not dbl_hit.is_empty():
						item_double_tapped.emit(dbl_hit.get("id", "") as String)
						accept_event()
						return
				_on_pointer_press(mb.position)
				accept_event()
			else:
				_on_pointer_release(mb.position)
				accept_event()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed and not pan_right_mouse:
			var wh := _waypoint_hit(mb.position)
			if not wh.is_empty():
				_remove_waypoint(str(wh.get("conn_id", "")), int(wh.get("index", -1)))
				accept_event()
				return

	elif event is InputEventKey and event.pressed and not event.echo:
		# BACKSPACE only, deliberately. Delete on a selected wire deletes the
		# WIRE: system_graph_view.gd handles KEY_DELETE in _input(), which runs
		# before _gui_input, so a KEY_DELETE branch here was unreachable dead
		# code that made the two keys silently do different things on the same
		# selection. Backspace = pop the last waypoint is the surviving,
		# intentional behaviour.
		if event.keycode == KEY_BACKSPACE and not selected_connection_id.is_empty():
			var conn := model.get_connection(selected_connection_id) if model != null else {}
			if not conn.is_empty():
				var wps: Array = _waypoints_graph(conn)
				if not wps.is_empty():
					wps.pop_back()
					_set_waypoints_graph(selected_connection_id, wps)
					accept_event()
					return

	elif event is InputEventMouseMotion:
		_on_pointer_move((event as InputEventMouseMotion).position)
		if _dragging or _wire_dragging or _item_dragging or _marquee_selecting \
				or _waypoint_dragging or _ortho_seg_dragging or _resize_dragging:
			accept_event()


## A wheel gesture holds ONE ground point under the cursor. Re-picking it
## from the screen on every notch let each notch's solver residual (a tenth
## of a pixel, always the same way) become the next notch's target, and over
## 20 notches the ground slid ~3 px. The point is reused while the cursor
## stays put, the gesture is recent and the point still projects under the
## cursor (a pan or orbit in between re-picks it).
const ZOOM_HOLD_STICKY_MS := 700
const ZOOM_HOLD_SAME_PX := 1.0
var _zoom_hold_w := Vector3.INF
var _zoom_hold_screen := Vector2.INF
var _zoom_hold_msec := 0


func _zoom_hold_point(screen_pos: Vector2) -> Vector3:
	var now := Time.get_ticks_msec()
	if is_finite(_zoom_hold_w.x) and now - _zoom_hold_msec <= ZOOM_HOLD_STICKY_MS \
			and screen_pos.distance_to(_zoom_hold_screen) <= ZOOM_HOLD_SAME_PX:
		var pv: Variant = soi_preview_service.call("world_to_canvas", _zoom_hold_w)
		if pv is Vector2 and (pv as Vector2).distance_to(screen_pos) <= ZOOM_HOLD_SAME_PX * 1.5:
			_zoom_hold_msec = now
			return _zoom_hold_w
	_zoom_hold_w = Vector3.INF
	var gh := _pin_ground_hit(screen_pos)
	if gh.is_empty():
		return Vector3.INF
	var c0 := _soi_world_center()
	var st: Vector2 = gh.get("site", Vector2.ZERO)
	_zoom_hold_w = Vector3(c0.x + st.x, float(gh.get("y", c0.y)), c0.z + st.y)
	_zoom_hold_screen = screen_pos
	_zoom_hold_msec = now
	return _zoom_hold_w


## Put `w` (a world point) back under `screen_pos` by moving the pan, with
## the live camera as the projection authority. The pan is in canvas px of
## site east / south; an ORBITED plan projects a pan step through its yaw and
## tilt, so a plain `pan += error` step spirals. The plan camera is a
## PERSPECTIVE camera focused on the ground under the view centre, so the
## response is not linear (the focus height follows the terrain): Newton
## steps on a two-probe Jacobian, until the point is within a twentieth of a
## pixel (one step leaves up to ~0.4 px on a slope).
func _hold_world_under_cursor(w: Vector3, screen_pos: Vector2) -> void:
	if soi_preview_service == null or not is_instance_valid(soi_preview_service):
		return
	for _pass in 4:
		var pv: Variant = soi_preview_service.call("world_to_canvas", w)
		if not (pv is Vector2):
			return
		var err := screen_pos - (pv as Vector2)
		if err.length() < 0.05:
			return
		var pan0 := _pan
		const D := 24.0
		_pan = pan0 + Vector2(D, 0.0)
		soi_preview_service.call("sync_camera_now")
		var px: Variant = soi_preview_service.call("world_to_canvas", w)
		_pan = pan0 + Vector2(0.0, D)
		soi_preview_service.call("sync_camera_now")
		var py: Variant = soi_preview_service.call("world_to_canvas", w)
		_pan = pan0
		if not (px is Vector2) or not (py is Vector2):
			soi_preview_service.call("sync_camera_now")
			return
		var jx := ((px as Vector2) - (pv as Vector2)) / D
		var jy := ((py as Vector2) - (pv as Vector2)) / D
		var det := jx.x * jy.y - jy.x * jx.y
		if absf(det) < 1e-6:
			soi_preview_service.call("sync_camera_now")
			return
		# Solve [jx jy] * delta = err.
		var delta := Vector2(
				(err.x * jy.y - jy.x * err.y) / det,
				(jx.x * err.y - err.x * jx.y) / det)
		_pan = pan0 + delta
		soi_preview_service.call("sync_camera_now")


func _touch_input_active() -> bool:
	return _touch_primary_index >= 0 or not _touch_positions.is_empty()


func _should_ignore_emulated_mouse(event: InputEvent) -> bool:
	if not _touch_input_active():
		return false
	# Wheel zoom must always work (hybrid touch + mouse devices).
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			return false
	# On non-touch devices, stale touch-emulation state would block all mouse input.
	if not touchscreen_available():
		_clear_touch_state()
		return false
	# Block all emulated mouse traffic during touch — some panels emit RMB/MMB
	# on drag which would otherwise steal single-finger node moves as canvas pan.
	if event is InputEventMouseButton or event is InputEventMouseMotion:
		return true
	return false


func _clear_touch_state() -> void:
	_touch_positions.clear()
	_touch_primary_index = -1
	_touch_pan_active = false
	_touch_interaction = ""


func _handle_screen_touch(st: InputEventScreenTouch) -> void:
	if st.pressed:
		# Clear any spurious mouse-emulation pan state before routing touch.
		_dragging = false
		_pan_button = -1
		_touch_positions[st.index] = st.position
		if _touch_positions.size() == 1:
			_touch_primary_index = st.index
			_touch_pan_active = false
			_touch_interaction = ""
			_on_pointer_press(st.position)
		elif _touch_positions.size() >= 2:
			_begin_touch_pan()
		accept_event()
	else:
		var was_two_finger := _touch_pan_active
		_touch_positions.erase(st.index)
		if st.index == _touch_primary_index:
			if not was_two_finger:
				_on_pointer_release(st.position)
			_touch_primary_index = -1
		if _touch_positions.size() < 2:
			_touch_pan_active = false
		elif _touch_pan_active:
			# Finger count changed but still pinching — re-baseline so the next
			# drag frame doesn't see a discontinuous centroid/spread jump.
			_touch_pan_last_mid = _touch_positions_midpoint()
			_touch_pan_last_spread = _touch_positions_spread()
		if _touch_positions.is_empty():
			_touch_interaction = ""
		accept_event()


func _handle_screen_drag(sd: InputEventScreenDrag) -> void:
	_touch_positions[sd.index] = sd.position
	if _touch_pan_active and _touch_interaction == "pan" and _touch_positions.size() >= 2:
		var mid := _touch_positions_midpoint()
		var spread := _touch_positions_spread()
		# Pan by centroid movement, then pinch-zoom anchored at the centroid so
		# the two gestures compose naturally (spread the fingers to zoom in while
		# sliding them to reposition the canvas).
		var dmid := mid - _touch_pan_last_mid
		if view_mode == GraphSiteLayout.VIEW_ELEVATION:
			_elev_pan_by_pixels(dmid)
		else:
			_site_pan_by_pixels(_touch_pan_last_mid, mid)
		if _touch_pan_last_spread > 4.0 and spread > 4.0:
			_zoom_at(spread / _touch_pan_last_spread, mid)
		_touch_pan_last_mid = mid
		_touch_pan_last_spread = spread
		queue_redraw()
		accept_event()
		return
	if sd.index != _touch_primary_index:
		return
	_on_pointer_move(sd.position)
	if _dragging or _wire_dragging or _item_dragging or _marquee_selecting:
		accept_event()


func _touch_positions_midpoint() -> Vector2:
	if _touch_positions.is_empty():
		return Vector2.ZERO
	var sum := Vector2.ZERO
	for pos: Vector2 in _touch_positions.values():
		sum += pos
	return sum / float(_touch_positions.size())


func _begin_touch_pan() -> void:
	_cancel_pointer_interaction()
	_touch_pan_active = true
	_touch_interaction = "pan"
	_touch_pan_last_mid = _touch_positions_midpoint()
	_touch_pan_last_spread = _touch_positions_spread()


## Mean distance of the active touch points from their centroid — a rotation-
## and translation-invariant proxy for pinch spread (works for 2+ fingers).
func _touch_positions_spread() -> float:
	if _touch_positions.size() < 2:
		return 0.0
	var mid := _touch_positions_midpoint()
	var d := 0.0
	for pos: Vector2 in _touch_positions.values():
		d += pos.distance_to(mid)
	return d / float(_touch_positions.size())


func _cancel_pointer_interaction() -> void:
	if _resize_dragging:
		_resize_dragging = false
		_resize_item_id = ""
	if _hub_port_dragging:
		_hub_port_dragging = false
		_hub_port_item_id = ""
		_hub_port_handle_id = ""
	if _wire_dragging:
		_wire_dragging = false
		_wire_snap = {}
		_wire_snap_valid = false
		_wire_hub_drop = {}
	if _item_dragging:
		_commit_drag_moves()
		_item_dragging = false
		_item_drag_id = ""
		_item_drag_ids.clear()
		_item_drag_start_map.clear()
	_marquee_selecting = false
	queue_redraw()


func _on_pointer_move(screen_pos: Vector2) -> void:
	if not _v3_drag_id.is_empty():
		if _v3_on():
			_v3_drag_move(screen_pos)
			return
		_v3_drag_id = ""
		_v3.end_drag()
	if _wire_dragging and view_mode == GraphSiteLayout.VIEW_SITE and _wire_drag_is_turbine_water():
		var hit := _site_stream_hit(screen_pos, STREAM_DROP_PX)
		if str(hit.get("fid", "")) != str(_wire_stream_hit.get("fid", "")) \
				or int(hit.get("seg", -1)) != int(_wire_stream_hit.get("seg", -1)):
			_wire_stream_hit = hit
			queue_redraw()
	if _resize_dragging:
		_on_resize_drag_move(screen_pos)
		return
	if _hub_port_dragging:
		_on_hub_port_drag_move(screen_pos)
		return
	if _ortho_seg_dragging and model != null and _ortho_seg_drag_idx >= 0:
		_apply_ortho_segment_drag(screen_pos)
		queue_redraw()
		return
	if _waypoint_dragging and model != null and _waypoint_drag_idx >= 0:
		var conn := model.get_connection(_waypoint_drag_conn)
		if not conn.is_empty():
			var wps: Array = _waypoints_graph(conn)
			if _waypoint_drag_idx < wps.size():
				var new_gpos := _screen_to_graph(screen_pos)
				if _effective_line_style(conn) == "metro":
					# Snap the dragged waypoint's angle relative to the previous point
					# If there is a previous waypoint, use it; otherwise use the source port pos.
					var prev_gpos: Vector2
					if _waypoint_drag_idx > 0:
						prev_gpos = wps[_waypoint_drag_idx - 1] as Vector2
					else:
						var center := size * 0.5
						var src_info := _get_handle_info(
							str(conn.get("source_item_id", "")),
							str(conn.get("source_handle_id", "")),
							center,
							str(conn.get("target_item_id", "")),
							str(conn.get("polarity", "positive"))
						)
						prev_gpos = _screen_to_graph(src_info.get("pos", screen_pos) as Vector2)
					
					var vec := new_gpos - prev_gpos
					var dist := vec.length()
					if dist > 0.1:
						var angle := vec.angle()
						var snap_angle := roundf(angle / (PI / 4.0)) * (PI / 4.0)
						new_gpos = prev_gpos + Vector2(cos(snap_angle), sin(snap_angle)) * dist

				wps[_waypoint_drag_idx] = new_gpos
				_set_waypoints_graph(_waypoint_drag_conn, wps)
				queue_redraw()
		return
	# Touch item/wire drags take priority over any stray mouse-emulation pan.
	if _touch_interaction == "hub_port" and _hub_port_dragging:
		_on_hub_port_drag_move(screen_pos)
		return
	if _touch_interaction == "item" and _item_dragging:
		_on_item_drag_move(screen_pos)
		return
	if _touch_interaction == "wire" and _wire_dragging:
		_on_wire_drag_move(screen_pos)
		return
	if _touch_interaction == "pan" and _touch_pan_active:
		return
	if _dragging:
		var dpan := screen_pos - _last_drag_pos
		var drag_from := _last_drag_pos
		_last_drag_pos = screen_pos
		if view_mode == GraphSiteLayout.VIEW_ELEVATION:
			_elev_pan_by_pixels(dpan)
		else:
			_site_pan_by_pixels(drag_from, screen_pos)
		queue_redraw()
	elif _wire_dragging:
		_on_wire_drag_move(screen_pos)
	elif _item_dragging:
		_on_item_drag_move(screen_pos)
	elif _marquee_selecting:
		_marquee_end = screen_pos
		queue_redraw()
	elif view_mode == GraphSiteLayout.VIEW_SITE:
		_update_site_hover(screen_pos)


func _on_pointer_press(screen_pos: Vector2) -> void:
	_on_lmb_press(screen_pos)


func _on_pointer_release(screen_pos: Vector2) -> void:
	_on_lmb_release(screen_pos)


func _effective_drag_threshold() -> float:
	if _touch_input_active() or touchscreen_available():
		return TOUCH_DRAG_THRESHOLD
	return DRAG_THRESHOLD


func _try_emit_touch_double_tap(screen_pos: Vector2, item_id: String) -> bool:
	if item_id.is_empty():
		_reset_tap_tracking()
		return false
	var now := Time.get_ticks_msec() / 1000.0
	if (now - _last_tap_time) <= TOUCH_DOUBLE_TAP_SEC \
			and item_id == _last_tap_item_id \
			and screen_pos.distance_to(_last_tap_pos) <= TOUCH_DOUBLE_TAP_DIST:
		# A double tap opens a super-node, as a double click does.
		var tapped := model.get_item(item_id) if model != null else {}
		if str(tapped.get("type", "")) == "compound":
			compound_open_requested.emit(item_id)
		else:
			item_double_tapped.emit(item_id)
		_reset_tap_tracking()
		return true
	_last_tap_time = now
	_last_tap_pos = screen_pos
	_last_tap_item_id = item_id
	return false


func _reset_tap_tracking() -> void:
	_last_tap_time = 0.0
	_last_tap_pos = Vector2.ZERO
	_last_tap_item_id = ""


## Drill-in / pop-out thresholds (fraction of viewport a super-node must cover).
## Pop-out (plans/GRAPH_SYSTEMS_UX_PLAN.md Phase 1): entry fits the content to
## ~68 % of the view, and at 42 % a couple of wheel notches threw the player
## back out. Now the content must be under 30 % of the view AND the
## wheel must keep pushing out POP_PUSH_NOTCHES more times (each within
## POP_PUSH_WINDOW_S of the last) — a resistance the hint at the bottom shows.
const ZOOM_DRILL_COVER := 0.82
const ZOOM_POP_COVER := 0.3
const POP_PUSH_NOTCHES := 3
const POP_PUSH_WINDOW_S := 0.8
var _pop_push := 0
var _pop_push_ms := 0
var _pop_hint: Label = null


func _zoom_at(factor: float, screen_pos: Vector2) -> void:
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		_elev_zoom_at(factor, screen_pos)
		return
	var center   := size * 0.5
	var old_zoom := _zoom
	# Site Plan on the live camera: remember the GROUND point under the cursor
	# before the zoom. The flat 2D rule below assumes a straight-down camera;
	# an orbited plan (tilted / yawed) projects that point somewhere else, and
	# the point under the wheel slid on every notch — the "zoom issue".
	var cam_site: bool = _phys_camera_projection_active() and view_mode == GraphSiteLayout.VIEW_SITE \
			and soi_preview_service.has_method("sync_camera_now") \
			and soi_preview_service.has_method("world_to_canvas")
	var hold_w := Vector3.INF
	if cam_site:
		hold_w = _zoom_hold_point(screen_pos)
	_zoom = clampf(_zoom * factor, ZOOM_MIN, ZOOM_MAX)
	if is_equal_approx(_zoom, old_zoom):
		# At the zoom floor the wheel still pushes against the pop-out.
		if factor < 1.0 and view_mode == GraphSiteLayout.VIEW_FREEFORM:
			_maybe_zoom_pop_out()
		return
	# Keep world point under the cursor stable. In Site Plan the SoI disc and
	# top-down SubViewport both scale with `_zoom` (4 px/m × zoom), so 2D and
	# 3D stay physically locked.
	var world := (screen_pos - center - _pan) / old_zoom
	_pan = screen_pos - center - world * _zoom
	queue_redraw()
	# Same-frame 3D camera sync while the preview camera is projection
	# authority: the service otherwise re-poses only on its NEXT _process, so
	# every wheel notch drew chips against a stale pose and then snapped.
	# sync_camera_now is camera-only (no re-crop — see the scar above about
	# force_layout_sync fighting fast deep zoom) except exactly at the crop
	# threshold, where it lands the one full re-crop in this same frame.
	if _phys_camera_projection_active() \
			and soi_preview_service.has_method("sync_camera_now"):
		soi_preview_service.call("sync_camera_now")
		if is_finite(hold_w.x):
			_hold_world_under_cursor(hold_w, screen_pos)
	# Seamless TouchDesigner-style scope navigation via zoom.
	# Site/Elev: zoom scales metres — never drill.
	# Freeform: always allow drill/pop, even with SoI bubble behind nodes
	# (soi_live_preview). Shift+wheel already owns 3D bubble orbit/zoom.
	if view_mode == GraphSiteLayout.VIEW_FREEFORM:
		if factor > 1.0:
			_reset_pop_push()
			_maybe_zoom_drill_in(screen_pos)
		elif factor < 1.0:
			_maybe_zoom_pop_out()
	# SoI preview polls disc radius_px (includes zoom) each frame — do not emit
	# layout_changed here (that path autosaves + resyncs 3D props).


## When a generic super-node under the cursor grows to nearly fill the viewport,
## enter it (its child canvas replaces the view). The view then fits the scope.
func _maybe_zoom_drill_in(screen_pos: Vector2) -> void:
	if model == null:
		return
	var hit := _item_at_screen(screen_pos)
	if hit.is_empty() or not GraphSolarArrays.zoom_enterable(model, hit):
		return
	var center := size * 0.5
	var tl := _item_screen_tl(hit, center)
	var sz := _item_screen_size(hit)
	if not Rect2(tl, sz).has_point(screen_pos):
		return
	if sz.x >= size.x * ZOOM_DRILL_COVER or sz.y >= size.y * ZOOM_DRILL_COVER:
		compound_open_requested.emit(str(hit.get("id", "")))


## Harness/tests: frame a compound to ≥ ZOOM_DRILL_COVER and fire zoom-drill.
## Returns true when cover threshold was met (emit fired; view enters async).
func prepare_and_try_zoom_drill(item_id: String) -> bool:
	if model == null or item_id.is_empty():
		return false
	if view_mode != GraphSiteLayout.VIEW_FREEFORM:
		return false
	var it := model.get_item(item_id)
	if it.is_empty() or not GraphSolarArrays.zoom_enterable(model, it):
		return false
	var gr := _card_graph_rect(it)
	var gw := maxf(gr.size.x, 8.0)
	var gh := maxf(gr.size.y, 8.0)
	var gc := gr.get_center()
	# Fill ~90% of the shorter viewport axis so cover clears ZOOM_DRILL_COVER.
	var cover := 0.90
	var z := maxf(size.x * cover / gw, size.y * cover / gh)
	_zoom = clampf(z, ZOOM_MIN, ZOOM_MAX)
	_pan = -gc * _zoom
	queue_redraw()
	var screen_pos := size * 0.5
	var sz2 := _item_screen_size(it)
	var covered := sz2.x >= size.x * ZOOM_DRILL_COVER \
			or sz2.y >= size.y * ZOOM_DRILL_COVER
	if covered:
		_maybe_zoom_drill_in(screen_pos)
	return covered


## When the whole active sub-canvas shrinks below a fraction of the viewport,
## pop up to the parent scope (mirrors drilling back out).
func _maybe_zoom_pop_out() -> void:
	if model == null or active_scope_id == "root":
		_reset_pop_push()
		return
	var bbox := _scope_content_screen_bbox(active_scope_id)
	if bbox.size == Vector2.ZERO:
		return
	if not (bbox.size.x <= size.x * ZOOM_POP_COVER and bbox.size.y <= size.y * ZOOM_POP_COVER):
		_reset_pop_push()
		return
	var now := Time.get_ticks_msec()
	if _pop_push > 0 and now - _pop_push_ms > int(POP_PUSH_WINDOW_S * 1000.0):
		_pop_push = 0
	_pop_push += 1
	_pop_push_ms = now
	if _pop_push > POP_PUSH_NOTCHES:
		_reset_pop_push()
		scope_pop_requested.emit()
		return
	_show_pop_hint(_pop_push)


## The pop-out resistance, shown: "Keep scrolling out to leave <scope>".
func _show_pop_hint(push: int) -> void:
	if _pop_hint == null:
		_pop_hint = Label.new()
		_pop_hint.name = "PopOutHint"
		_pop_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_pop_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_pop_hint.add_theme_font_size_override("font_size", 14)
		_pop_hint.add_theme_color_override("font_color", Color(0.92, 0.95, 1.0))
		_pop_hint.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
		_pop_hint.add_theme_constant_override("outline_size", 5)
		add_child(_pop_hint)
	var title := "this group"
	if model != null:
		var sc := model.get_scope(active_scope_id)
		title = str(sc.get("title", title))
		# The compound's own name ("Camp 1"), not its template's ("Mixed camp").
		var ow := model.get_item(str(sc.get("owner_compound_id", "")))
		var on := str((ow.get("specs", {}) as Dictionary).get("name", ""))
		if not on.is_empty():
			title = on
	var dots := ""
	for i in POP_PUSH_NOTCHES:
		dots += "●" if i < push else "○"
	_pop_hint.text = I18n.f("Keep scrolling out to leave {title}  {dots}", {"title": title, "dots": dots})
	_pop_hint.reset_size()
	# Above the bottom row of portal pills (the scope's output ports).
	_pop_hint.position = Vector2((size.x - _pop_hint.size.x) * 0.5, size.y - _pop_hint.size.y - 96.0)
	_pop_hint.modulate.a = 1.0
	_pop_hint.visible = true
	var tw := create_tween()
	tw.tween_interval(POP_PUSH_WINDOW_S)
	tw.tween_property(_pop_hint, "modulate:a", 0.0, 0.25)


func _reset_pop_push() -> void:
	_pop_push = 0
	if _pop_hint != null:
		_pop_hint.visible = false


## How far the wheel has pushed against the pop-out floor (harness / tests).
func pop_push_count() -> int:
	return _pop_push


## Screen-space bounding box of every item currently in `scope_id` (empty rect
## with zero size when the scope has no items).
func _scope_content_screen_bbox(scope_id: String) -> Rect2:
	if model == null:
		return Rect2()
	var kids: Array = model.get_items_in_scope(scope_id)
	if kids.is_empty():
		return Rect2()
	var center := size * 0.5
	var min_p := Vector2(1e20, 1e20)
	var max_p := Vector2(-1e20, -1e20)
	for k_v in kids:
		var k := k_v as Dictionary
		var tl := _item_screen_tl(k, center)
		var sz := _item_screen_size(k)
		min_p = min_p.min(tl)
		max_p = max_p.max(tl + sz)
	return Rect2(min_p, max_p - min_p)


## Graph-coord bounding box (Rect2) of every item in `scope_id`, or a zero-size
## rect when empty. Uses raw x/y/width/height (freeform-canvas coords).
func _scope_content_graph_bbox(scope_id: String) -> Rect2:
	if model == null:
		return Rect2()
	var kids: Array = model.get_items_in_scope(scope_id)
	if kids.is_empty():
		return Rect2()
	var min_p := Vector2(1e20, 1e20)
	var max_p := Vector2(-1e20, -1e20)
	for k_v in kids:
		var k := k_v as Dictionary
		var p := Vector2(float(k.get("x", 0.0)), float(k.get("y", 0.0)))
		var s := Vector2(float(k.get("width", 120.0)), float(k.get("height", 90.0)))
		min_p = min_p.min(p)
		max_p = max_p.max(p + s)
	return Rect2(min_p, max_p - min_p)


## Compute the {zoom, pan} that fits a scope's contents to the viewport with a
## uniform padding fraction, WITHOUT applying it. Returns {"ok": false} when the
## scope is empty / degenerate.
func _scope_fit_view(scope_id: String, pad_frac: float = 0.16) -> Dictionary:
	var gb := _scope_content_graph_bbox(scope_id)
	if gb.size.x <= 1.0 or gb.size.y <= 1.0:
		return {"ok": false}
	var avail := size * (1.0 - pad_frac * 2.0)
	var z := clampf(minf(avail.x / gb.size.x, avail.y / gb.size.y), ZOOM_MIN, ZOOM_MAX)
	var content_center := gb.position + gb.size * 0.5
	# screen(p) = center + _pan + p*_zoom; put content_center at viewport center.
	return {"ok": true, "zoom": z, "pan": -content_center * z}


## {zoom, pan} that maps a graph-space bbox onto a target SCREEN rect (uniform
## scale, centered). This is the trick that makes a super-node's child content
## first appear exactly where the collapsed body was, so drilling in reads as one
## continuous zoom instead of a hard swap.
func _view_for_bbox_in_rect(graph_bbox: Rect2, screen_rect: Rect2) -> Dictionary:
	if graph_bbox.size.x <= 1.0 or graph_bbox.size.y <= 1.0 \
			or screen_rect.size.x <= 1.0 or screen_rect.size.y <= 1.0:
		return {"ok": false}
	var center := size * 0.5
	var z := clampf(minf(screen_rect.size.x / graph_bbox.size.x,
			screen_rect.size.y / graph_bbox.size.y), ZOOM_MIN, ZOOM_MAX)
	var gc := graph_bbox.position + graph_bbox.size * 0.5
	var rc := screen_rect.position + screen_rect.size * 0.5
	return {"ok": true, "zoom": z, "pan": rc - center - gc * z}


## Site Plan framing (Phase 2): the map zoomed onto where `ids` stand (their
## site coords), at least `min_r_m` across. The freeform fits below map GRAPH
## coords into _zoom / _pan, which in a map lens threw the camera somewhere
## meaningless whenever a scope changed. False when nothing has a place.
func frame_site_items(ids: Array, min_r_m: float = 12.0) -> bool:
	if view_mode != GraphSiteLayout.VIEW_SITE or model == null:
		return false
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	var n := 0
	for id_v in ids:
		var it := model.get_item(str(id_v))
		if it.is_empty() or not GraphSiteLayout.has_site_coords(it):
			continue
		var p := GraphSiteLayout.site_xz(it)
		lo = lo.min(p)
		hi = hi.max(p)
		n += 1
	if n == 0:
		return false
	var mid := (lo + hi) * 0.5
	var r_m := maxf((hi - lo).length() * 0.5 + 6.0, min_r_m)
	var ppm := minf(size.x, size.y) * 0.42 / r_m
	var z := clampf(ppm / GraphSiteLayout.SOI_PX_PER_M, ZOOM_MIN, ZOOM_MAX)
	_animate_view(z, -mid * GraphSiteLayout.px_per_m(z), 0.3)
	return true


## Every item in a scope (frame_site_items over the scope).
func frame_site_scope(scope_id: String) -> bool:
	if model == null:
		return false
	var ids: Array = []
	for it in model.get_items_in_scope(scope_id):
		ids.append(str((it as Dictionary).get("id", "")))
	return frame_site_items(ids)


## Fit the active scope's contents to the viewport (used after a scope switch so
## the drill-in / pop-out lands on a comfortable, centered framing).
func fit_scope_to_view(pad_frac: float = 0.16) -> void:
	if view_mode != GraphSiteLayout.VIEW_FREEFORM:
		frame_site_scope(active_scope_id)
		return
	var fit := _scope_fit_view(active_scope_id, pad_frac)
	if not bool(fit.get("ok", false)):
		# Empty scope (e.g. hollow imported array) — neutral centered zoom.
		_zoom = clampf(1.0, ZOOM_MIN, ZOOM_MAX)
		_pan = Vector2.ZERO
		queue_redraw()
		return
	_animate_view(float(fit["zoom"]), fit["pan"] as Vector2)


## Center the view on one item at a moderate zoom (used popping back out onto the
## super-node the player just left).
func focus_on_item(item_id: String, target_zoom: float = 0.7) -> void:
	if model == null:
		return
	var it := model.get_item(item_id)
	if it.is_empty():
		return
	var c := _card_graph_rect(it).get_center()
	var tz := clampf(target_zoom, ZOOM_MIN, ZOOM_MAX)
	_animate_view(tz, -c * tz)


# ---------------------------------------------------------------------------
# Seamless scope transitions (continuous zoom-through). The VIEW still owns the
# scope swap (active_scope_id / _scope_trail); these helpers capture the framing
# on either side of the swap so the content grows out of / collapses into the
# super-node body rather than snapping.
# ---------------------------------------------------------------------------
var _view_tween: Tween = null
var _fade_tween: Tween = null
## Screen rect of the super-node body captured just before an enter swap.
var _enter_from_rect: Rect2 = Rect2()
## Screen bbox of the child content captured just before a pop swap.
var _pop_from_rect: Rect2 = Rect2()


## Per-scope camera (Phase 1): the camera the player had in a scope when they
## went DOWN out of it, keyed "<lens>|<scope>". Popping back out, or jumping
## up the breadcrumb, returns to that camera framed on the compound they
## left, instead of re-fitting the whole parent (a far zoom-out at festival
## scale). Only parents are remembered: a child's camera at the moment it is
## left is by definition zoomed out to the pop threshold.
var _scope_cam: Dictionary = {}


func remember_scope_cam(scope_id: String = "") -> void:
	var sid := scope_id if not scope_id.is_empty() else active_scope_id
	_scope_cam["%s|%s" % [view_mode, sid]] = {"zoom": _zoom, "pan": _pan}


func scope_cam(scope_id: String) -> Dictionary:
	return _scope_cam.get("%s|%s" % [view_mode, scope_id], {}) as Dictionary


## Animate to the remembered camera for the ACTIVE scope; when `focus_id` is
## given and would be off screen there, keep the zoom and centre on it.
## False when nothing is remembered (caller fits).
func restore_scope_cam(focus_id: String = "") -> bool:
	var cam := scope_cam(active_scope_id)
	if cam.is_empty():
		return false
	var z := float(cam["zoom"])
	var p: Vector2 = cam["pan"]
	if not focus_id.is_empty() and model != null and view_mode == GraphSiteLayout.VIEW_FREEFORM:
		var it := model.get_item(focus_id)
		if not it.is_empty():
			var r := _card_graph_rect(it)
			var sr := Rect2(size * 0.5 + p + r.position * z, r.size * z)
			if not Rect2(Vector2.ZERO, size).encloses(sr):
				p = -(r.position + r.size * 0.5) * z
	_animate_view(z, p, 0.26)
	return true


## Frame a set of items (F = frame selection). Empty or unknown ids: nothing.
func fit_items_to_view(ids: Array, pad_frac: float = 0.18) -> bool:
	if model == null or ids.is_empty():
		return false
	if view_mode == GraphSiteLayout.VIEW_FLOWS:
		flows_fit()
		return true
	if view_mode == GraphSiteLayout.VIEW_PROCESS:
		if _process_lens != null:
			_process_lens.call("fit")
		return true
	if view_mode != GraphSiteLayout.VIEW_FREEFORM:
		return frame_site_items(ids)
	if _v3_on() and not view_3d_mode().is_empty():
		return _v3_fit(ids, pad_frac)
	var min_p := Vector2(1e20, 1e20)
	var max_p := Vector2(-1e20, -1e20)
	var n := 0
	for id_v in ids:
		var it := model.get_item(str(id_v))
		if it.is_empty():
			continue
		var p := Vector2(float(it.get("x", 0.0)), float(it.get("y", 0.0)))
		var s := Vector2(float(it.get("width", 120.0)), float(it.get("height", 90.0)))
		min_p = min_p.min(p)
		max_p = max_p.max(p + s)
		n += 1
	if n == 0:
		return false
	var gb := Rect2(min_p, max_p - min_p)
	var avail := size * (1.0 - pad_frac * 2.0)
	# A single card is framed at a readable zoom, not blown up to the screen.
	var z := clampf(minf(avail.x / maxf(gb.size.x, 1.0), avail.y / maxf(gb.size.y, 1.0)),
		ZOOM_MIN, 1.6 if n == 1 else ZOOM_MAX)
	_animate_view(z, -(gb.position + gb.size * 0.5) * z)
	return true


## Public form of the scope-swap fade (the view's animated breadcrumb jumps).
func play_content_fade() -> void:
	_play_content_fade()


## Live peek (Phase 2): a big system card draws its real interior inside
## itself, mapped into this rect, and the scope swap starts the child canvas
## from EXACTLY that mapping, so the commit is not a jump. The rect is the
## card below its header (GraphCard.layout), inset by the card's padding.
func card_peek_rect(rect: Rect2) -> Rect2:
	var lay := GraphCard.layout(rect, _zoom)
	var header: Rect2 = lay["header"]
	var pad: float = lay["pad"]
	return Rect2(Vector2(rect.position.x + pad, header.end.y + pad * 0.5),
		Vector2(maxf(1.0, rect.size.x - pad * 2.0), maxf(1.0, rect.end.y - header.end.y - pad * 1.5)))


## Whether `item`, drawn at `screen_rect`, shows its live peek (the V2 canvas
## overrides; the base canvas has no peek).
func draws_peek(_item: Dictionary, _screen_rect: Rect2) -> bool:
	return false


## Called by the view BEFORE it swaps into `compound_id`'s child scope: remember
## where the collapsed body currently sits on screen.
func begin_enter_transition(compound_id: String) -> void:
	remember_scope_cam()
	_reset_pop_push()
	_enter_from_rect = Rect2()
	if model == null:
		return
	var it := model.get_item(compound_id)
	if it.is_empty():
		return
	var center := size * 0.5
	_enter_from_rect = Rect2(_item_screen_tl(it, center), _item_screen_size(it))
	if draws_peek(it, _enter_from_rect):
		_enter_from_rect = card_peek_rect(_enter_from_rect)


## Called by the view AFTER the swap: start the child content mapped onto the
## saved body rect, then tween to the comfortable fit. Falls back to a plain fit.
func finish_enter_transition() -> void:
	if view_mode != GraphSiteLayout.VIEW_FREEFORM:
		frame_site_scope(active_scope_id)
		_play_content_fade()
		return
	var fit := _scope_fit_view(active_scope_id)
	if not bool(fit.get("ok", false)):
		fit_scope_to_view()
		_play_content_fade()
		return
	var gb := _scope_content_graph_bbox(active_scope_id)
	var start := _view_for_bbox_in_rect(gb, _enter_from_rect)
	if bool(start.get("ok", false)):
		_zoom = float(start["zoom"])
		_pan = start["pan"] as Vector2
		queue_redraw()
	_fly_view(float(fit["zoom"]), fit["pan"] as Vector2, 0.26, true)
	_play_content_fade()


## Called by the view BEFORE it pops out of the active child scope: remember the
## child content's current on-screen bbox.
func begin_pop_transition() -> void:
	_reset_pop_push()
	_pop_from_rect = _scope_content_screen_bbox(active_scope_id)


## Called by the view AFTER popping to the parent scope, with the compound we just
## left. Start framed so that compound's body fills where the child content was,
## then tween to a comfortable parent framing.
func finish_pop_transition(owner_compound_id: String) -> void:
	if view_mode != GraphSiteLayout.VIEW_FREEFORM:
		# Back on the map: the remembered camera here, else framed on the
		# system just left.
		if not restore_scope_cam():
			frame_site_items([owner_compound_id], 30.0)
		_play_content_fade()
		return
	var target := _scope_fit_view(active_scope_id)
	# Back to the camera the player had here, framed on the compound they left.
	var cam := scope_cam(active_scope_id)
	if not cam.is_empty():
		target = {"ok": true, "zoom": float(cam["zoom"]), "pan": cam["pan"]}
		var ow := model.get_item(owner_compound_id) if model != null else {}
		if not ow.is_empty():
			var orr := _card_graph_rect(ow)
			var cz := float(cam["zoom"])
			var sr := Rect2(size * 0.5 + (cam["pan"] as Vector2) + orr.position * cz, orr.size * cz)
			if not Rect2(Vector2.ZERO, size).encloses(sr):
				target["pan"] = -(orr.position + orr.size * 0.5) * cz
	var owner := model.get_item(owner_compound_id) if model != null else {}
	if not owner.is_empty():
		var center := size * 0.5
		# Where would the owner sit at the comfortable target framing? Map its
		# graph rect through the target transform, then set the START frame so
		# that rect currently overlaps the child bbox we just left.
		var tz: float = float(target.get("zoom", _zoom)) if bool(target.get("ok", false)) else _zoom
		var tp: Vector2 = target.get("pan", _pan) as Vector2 if bool(target.get("ok", false)) else _pan
		var og := _card_graph_rect(owner)
		if _pop_from_rect.size.x > 1.0:
			var start := _view_for_bbox_in_rect(og, _pop_from_rect)
			if bool(start.get("ok", false)):
				_zoom = float(start["zoom"])
				_pan = start["pan"] as Vector2
				queue_redraw()
		if bool(target.get("ok", false)):
			_animate_view(tz, tp, 0.26)
		else:
			focus_on_item(owner_compound_id, clampf(_zoom, 0.5, 1.0))
	elif bool(target.get("ok", false)):
		_animate_view(float(target["zoom"]), target["pan"] as Vector2, 0.26)
	_play_content_fade()


## Subtle "materialize" fade on the whole canvas so the scope swap doesn't pop.
func _play_content_fade() -> void:
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	modulate.a = 0.55
	_fade_tween = create_tween()
	_fade_tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_fade_tween.tween_property(self, "modulate:a", 1.0, 0.16)


## Smoothly tween _zoom + _pan to the given targets (short, so scope changes feel
## like a continuous zoom rather than a jump).
func _animate_view(target_zoom: float, target_pan: Vector2, dur: float = 0.22) -> void:
	_fly_view(target_zoom, target_pan, dur, false)


## ONE camera path for every view move (Phase 5). A short move eases out as
## before. A long one (the target more than ~a screen away at the closer
## zoom) zooms out on the way and back in, so the eye keeps the context: the
## smooth-zoom path of van Wijk & Nuij (2003), simplified — the view centre
## moves in a straight line while the log-zoom dips by ln(distance / 0.6 screen)
## at the middle, the duration growing with that dip. `settle` ends with a
## small lens settle (1.5 % past the fit, then back), for scope commits.
## The centre is -pan / zoom in freeform and (scaled) in Site Plan, so the
## same path serves both lenses.
const FLY_SETTLE := 0.015


## Stop a camera move where it is (player input, or code that sets the view).
func stop_fly() -> void:
	if _view_tween != null and _view_tween.is_valid():
		_view_tween.kill()
var last_fly_dip := 0.0


func _fly_view(target_zoom: float, target_pan: Vector2, dur: float, settle: bool) -> void:
	if _view_tween != null and _view_tween.is_valid():
		_view_tween.kill()
	var z0 := maxf(_zoom, 1e-6)
	var z1 := maxf(target_zoom, 1e-6)
	var c0 := -_pan / z0
	var c1 := -target_pan / z1
	var span := maxf(minf(size.x, size.y), 1.0)
	var dist_px := c0.distance_to(c1) * minf(z0, z1)
	# Zoom out far enough that start and end share the middle of the move
	# (both within ~60 % of the screen).
	var dip := 0.0
	if dist_px > span * 0.6:
		dip = log(dist_px / (span * 0.6))
	last_fly_dip = dip
	var d := dur if dip <= 0.0 else clampf(dur + 0.2 * dip, dur, 0.9)
	var lz0 := log(z0)
	var lz1 := log(z1)
	var long_move := dip > 0.0
	_view_tween = create_tween()
	_view_tween.tween_method(func(u: float) -> void:
		var e := (u * u * (3.0 - 2.0 * u)) if long_move else (1.0 - pow(1.0 - u, 3.0))
		var lz := lerpf(lz0, lz1, e) - dip * sin(PI * e)
		if settle:
			lz += log(1.0 + FLY_SETTLE) * e
		var z := exp(lz)
		var c := c0.lerp(c1, e)
		_zoom = z
		_pan = -c * z
		queue_redraw(), 0.0, 1.0, d)
	if settle:
		var zs := z1 * (1.0 + FLY_SETTLE)
		_view_tween.tween_method(func(u: float) -> void:
			var e := 1.0 - pow(1.0 - u, 2.0)
			var z := lerpf(zs, z1, e)
			_zoom = z
			_pan = -c1 * z
			queue_redraw(), 0.0, 1.0, 0.18)


func _scope_of_item(item: Dictionary) -> String:
	return str(item.get("scope_id", "root"))


func _scope_of_conn(conn: Dictionary) -> String:
	return str(conn.get("scope_id", "root"))


## Per-draw cache: a single `_draw()` pass calls `_visible_items()` several times
## directly plus inside the solar/renewable/load helpers, and the model cannot
## change mid-draw. Computing the scoped list once and serving it for the whole
## pass turns ~6·N scans into 1·N. Only active between draw start and end; input
## hit-testing (outside draw) always computes fresh.
var _draw_cache_active: bool = false
var _cached_visible_items: Array = []
var _cached_visible_connections: Array = []
## Per-draw memo of bound_prop_id -> hidden_3d, so Site Plan can skip rings for
## twins hidden from 3D without a loader lookup per item per draw.
var _twin_hidden_cache: Dictionary = {}
## Per-draw memo of item_id -> world anchor (_phys_item_world_center). Resolving a
## prop-bound anchor walks PlacedPropRuntime and the model's port defs, and every
## elevation chip + wire endpoint asks for it, so it must not repeat per endpoint.
var _conn_anchor_cache: Dictionary = {}
var _draw_main_cached: Node = null


func _visible_items() -> Array:
	if _draw_cache_active:
		return _cached_visible_items
	return _v3_sorted(_compute_visible_items())


## Show-only view (GraphDomainFilter): the domains shown, empty = everything.
## Set by the view's "Show ▾" menu and saved with the graph.
var domain_filter: Dictionary = {}
## Colour by element (ElementLens id, "" = off): wires are coloured and
## sized by the element they carry; `element_air` is what each node gives to
## (+) or takes from (−) the air, per hour; `element_flux_max` the biggest
## flux in the scope (for widths). Pushed by the view once a second.
var element_lens := ""
var element_air: Dictionary = {}
var element_flux_max := 0.0


## Air stubs that carry words (the biggest by amount).
const ELEMENT_AIR_LABELS := 6

# --- The loop closer's ghosts (resource composition plan Phase 7) --------------

## The suggestion on show (GraphSuggestions.build), {} = none. Its cards are
## NOT in the model: drawn here faded with dashed wires, never hit-tested, so
## clicks go through to what is under them. Freeform only, in its own scope.
var suggestion: Dictionary = {}
## {compound id: open loops inside it} for the badge under the twin badge.
var open_loop_badges: Dictionary = {}
var _open_loop_badge_rects: Dictionary = {}
const SUGG_COLOR := Color(0.36, 0.86, 0.80)


func set_suggestion(s: Dictionary) -> void:
	suggestion = s
	queue_redraw()


func suggestion_shown() -> bool:
	return not suggestion.is_empty() and view_mode == GraphSiteLayout.VIEW_FREEFORM \
		and str(suggestion.get("scope", "")) == active_scope_id and not _v3_on()


## The ghost cards' screen rect (canvas-local), Rect2() when none is drawn.
func suggestion_screen_rect() -> Rect2:
	if not suggestion_shown():
		return Rect2()
	var bb: Rect2 = suggestion.get("bbox", Rect2())
	return Rect2(_graph_to_screen(bb.position, size * 0.5), bb.size * _zoom)


## Frame the ghost and what it joins, leaving `reserve_right` px free on the
## right for the chip.
func frame_suggestion(reserve_right: float = 0.0) -> void:
	var bb: Rect2 = suggestion.get("bbox", Rect2())
	if bb.size == Vector2.ZERO:
		return
	var anchor_id := str((suggestion.get("anchor", {}) as Dictionary).get("id", ""))
	var a_item := model.get_item(anchor_id) if model != null and not anchor_id.is_empty() else {}
	if not a_item.is_empty():
		bb = bb.merge(Rect2(float(a_item.get("x", 0.0)), float(a_item.get("y", 0.0)),
			float(a_item.get("width", 120.0)), float(a_item.get("height", 90.0))))
	var free_w := maxf(size.x - reserve_right, size.x * 0.35)
	var avail := Vector2(free_w * 0.8, size.y * 0.7)
	var z := clampf(minf(avail.x / maxf(bb.size.x, 1.0), avail.y / maxf(bb.size.y, 1.0)), ZOOM_MIN, 1.2)
	# The ghost's middle at the middle of the free part, not of the canvas.
	var shift := Vector2((free_w - size.x) * 0.5, 0.0)
	_animate_view(z, -(bb.position + bb.size * 0.5) * z + shift)


func _sugg_rect(it: Dictionary, c: Vector2) -> Rect2:
	return Rect2(_graph_to_screen(Vector2(float(it["x"]), float(it["y"])), c),
		Vector2(float(it["width"]), float(it["height"])) * _zoom)


## {pos, tangent} of a ghost card's port, or a real item's handle.
func _sugg_port(id: String, handle: String, is_input: bool, ghosts: Dictionary, c: Vector2) -> Dictionary:
	if ghosts.has(id):
		var g: Dictionary = ghosts[id]
		var r: Rect2 = g["rect"]
		if handle == "power_in":
			return {"pos": Vector2(r.position.x, r.position.y + r.size.y * 0.5), "tangent": Vector2(-1.0, 0.0)}
		var list: Array = ChainWiring.ports(str(g["item"]["type"]), g["item"]["specs"], is_input)
		var i := 0
		for k in list.size():
			if str(list[k][1]) == handle:
				i = k
		var x := r.position.x + r.size.x * float(i + 1) / float(list.size() + 1)
		return {"pos": Vector2(x, r.position.y if is_input else r.end.y),
			"tangent": Vector2(0.0, -1.0 if is_input else 1.0)}
	var info := _get_handle_info(id, handle, c)
	if not info.is_empty():
		return {"pos": info["pos"], "tangent": (info.get("tangent", Vector2(0.0, 1.0)) as Vector2).normalized()}
	var item := model.get_item(id) if model != null else {}
	if item.is_empty():
		return {}
	var tl := _item_screen_tl(item, c)
	var sz := _item_screen_size(item)
	return {"pos": tl + Vector2(sz.x * 0.5, 0.0 if is_input else sz.y),
		"tangent": Vector2(0.0, -1.0 if is_input else 1.0)}


func _draw_suggestion() -> void:
	if not suggestion_shown():
		return
	var c := size * 0.5
	var ghosts: Dictionary = {}
	for it in suggestion.get("items", []):
		var d: Dictionary = it
		ghosts[str(d["id"])] = {"item": d, "rect": _sugg_rect(d, c)}
	var lw := clampf(2.4 * _zoom, 1.4, 3.2)
	for cn in suggestion.get("conns", []):
		var cd: Dictionary = cn
		var a := _sugg_port(str(cd["source"]), str(cd["source_handle"]), false, ghosts, c)
		var b := _sugg_port(str(cd["target"]), str(cd["target_handle"]), true, ghosts, c)
		if a.is_empty() or b.is_empty():
			continue
		var pa: Vector2 = a["pos"]
		var pb: Vector2 = b["pos"]
		var bend := clampf(pa.distance_to(pb) * 0.4, 24.0 * _zoom, 160.0 * _zoom)
		var col := ResourceKinds.wire_color(str(cd["resource_type"]))
		col.a = 0.85
		_draw_bezier_stroke_dashed(pa, pa + (a["tangent"] as Vector2) * bend, pb + (b["tangent"] as Vector2) * bend,
			pb, 28, col, lw, 9.0, 6.0, -_flow_phase * 14.0)
	var fnt := UITheme.font("medium")
	for gid in ghosts.keys():
		var g: Dictionary = ghosts[gid]
		var r: Rect2 = g["rect"]
		var d2: Dictionary = g["item"]
		var ty := str(d2["type"])
		var gap := bool(d2.get("gap", false))
		var spec: Dictionary = {}
		if not gap and GraphCardSpecs.handles(ty):
			spec = GraphCardSpecs.for_item(d2, {})
		if spec.is_empty():
			spec = {"accent": GraphTheme.accent(ty), "icon": GraphTheme.icon(ty),
				"title": str(d2.get("label", "")), "chip": ""}
		spec["title"] = str(d2.get("label", ""))
		spec["footer"] = "no machine yet" if gap else "suggested"
		spec["dim"] = true
		GraphCard.draw(self, r, _zoom, spec)
		var radius := clampf(9.0 * _zoom, 4.0, 14.0)
		GraphFastDraw.rrect(self, r, radius, Color(0.03, 0.05, 0.08, 0.42))
		_draw_dashed_rect(r, Color(SUGG_COLOR if not gap else UITheme.C_WARN, 0.9), clampf(1.6 * _zoom, 1.2, 2.2))
		for is_in in [true, false]:
			var list: Array = ChainWiring.ports(ty, d2["specs"], is_in)
			for k in list.size():
				var x := r.position.x + r.size.x * float(k + 1) / float(list.size() + 1)
				var p := Vector2(x, r.position.y if is_in else r.end.y)
				GraphFastDraw.disc(self, p, clampf(4.0 * _zoom, 2.5, 5.0), Color(ResourceKinds.wire_color(str(list[k][0])), 0.9))
		if gap and r.size.x > 70.0:
			draw_string(fnt, r.position + Vector2(8.0, r.size.y - 8.0), I18n.t("a gap to design"),
				HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 16.0, UITheme.FONT_XS, UITheme.C_WARN)


func _draw_dashed_rect(r: Rect2, col: Color, w: float) -> void:
	var pts := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y), r.position]
	for i in 4:
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[i + 1]
		var L := a.distance_to(b)
		var t := 0.0
		while t < L:
			var t2 := minf(t + 8.0, L)
			draw_line(a.lerp(b, t / L), a.lerp(b, t2 / L), col, w)
			t += 13.0


## The open-loop badge (Phase 7's only passive cue): a count under the twin
## badge of a group card whose inside has open loops. A click opens them.
func _draw_open_loop_badge(item: Dictionary) -> void:
	if view_mode != GraphSiteLayout.VIEW_FREEFORM:
		return
	var iid := str(item.get("id", ""))
	var n := int(open_loop_badges.get(iid, 0))
	if n <= 0:
		return
	var sz := _item_screen_size(item)
	if sz.x < 120.0:
		return
	var tl := _item_screen_tl(item, size * 0.5)
	var r := Rect2(Vector2(tl.x + sz.x + 3.0, tl.y + 28.0), Vector2(20.0, 16.0))
	GraphFastDraw.rrect(self, r, 6.0, Color(0.04, 0.06, 0.10, 0.94))
	draw_rect(r, Color(UITheme.C_WARN, 0.8), false, 1.0)
	draw_string(UITheme.font("semibold"), r.position + Vector2(0.0, 12.5), str(mini(n, 9)),
		HORIZONTAL_ALIGNMENT_CENTER, r.size.x, UITheme.FONT_XS, UITheme.C_WARN)
	_open_loop_badge_rects[iid] = r




func set_element_lens(id: String, air: Dictionary, flux_max: float) -> void:
	element_lens = id
	element_air = air
	element_flux_max = flux_max
	queue_redraw()


func element_lens_on() -> bool:
	return not element_lens.is_empty()
## With a filter: also show nodes that merely HAVE a port in a shown domain.
var domain_include_unwired := true
var _domain_cache: Dictionary = {}
var _domain_cache_frame := -1


## The element lens's air side: a dotted stub on top of each card that
## trades the element with the air (up = given off, down = taken in), and a
## legend in the top-left corner. Freeform only.
func _draw_element_air() -> void:
	if not element_lens_on() or model == null or view_mode != GraphSiteLayout.VIEW_FREEFORM:
		return
	var lc := ElementLens.color(element_lens)
	var fnt := UITheme.font("medium", true)
	var fs := maxi(8, int(round(WIRE_LABEL_FONT_PX * _zoom)))
	# Words on the biggest few (and the selected node); the rest keep the
	# stub alone, or a ring of plant beds is a wall of labels.
	var ranked: Array = element_air.keys()
	ranked.sort_custom(func(a, b) -> bool: return absf(float(element_air[a])) > absf(float(element_air[b])))
	var worded: Dictionary = {}
	for k in ranked.slice(0, ELEMENT_AIR_LABELS):
		worded[str(k)] = true
	for it in _visible_items():
		var item: Dictionary = it
		var id := str(item.get("id", ""))
		if not element_air.has(id):
			continue
		var v := float(element_air[id])
		var tl := _item_screen_tl(item, size * 0.5)
		var sz := _item_screen_size(item)
		var base := Vector2(tl.x + sz.x * 0.78, tl.y - 2.0)
		var w := maxf(ElementLens.width_for(absf(v), element_flux_max), 1.5) * _zoom
		var top := base - Vector2(0.0, 34.0 * _zoom)
		draw_dashed_line(base, top, Color(lc, 0.85), w, 5.0 * _zoom, true)
		var head := top if v > 0.0 else base
		var dir := -1.0 if v > 0.0 else 1.0
		var hs := 5.0 * _zoom + w * 0.5
		draw_colored_polygon(PackedVector2Array([head + Vector2(0.0, dir * hs),
			head + Vector2(-hs, -dir * hs * 0.2), head + Vector2(hs, -dir * hs * 0.2)]), Color(lc, 0.9))
		if not worded.has(id) and id != selected_item_id:
			continue
		var txt := "%s %s" % ["to the air" if v > 0.0 else "from the air", ElementLens.fmt_rate(absf(v), element_lens)]
		var ts := fnt.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var at := top + Vector2(hs + 3.0, ts.y * 0.35)
		GraphFastDraw.rrect(self, Rect2(at - Vector2(3.0, ts.y * 0.85), ts + Vector2(6.0, 4.0)), 4.0,
			Color(0.04, 0.06, 0.10, 0.85))
		draw_string(fnt, at, I18n.t(txt), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(lc, 0.95))
	var leg := I18n.f("Colour: {element_lens} · wires sized by what they carry · dotted = the air", {"element_lens": ElementLens.label(element_lens)})
	var lf := UITheme.font("semibold")
	var lts := lf.get_string_size(leg, HORIZONTAL_ALIGNMENT_LEFT, -1, 13)
	var lr := Rect2(Vector2(12.0, size.y - 84.0), lts + Vector2(22.0, 10.0))
	GraphFastDraw.rrect(self, lr, 7.0, Color(0.04, 0.06, 0.10, 0.88))
	draw_rect(Rect2(lr.position + Vector2(6.0, 6.0), Vector2(4.0, lr.size.y - 12.0)), lc)
	draw_string(lf, lr.position + Vector2(16.0, 5.0 + lts.y * 0.8), I18n.t(leg), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.92, 0.94, 0.97))


func set_domain_filter(shown: Dictionary, include_unwired: bool = domain_include_unwired) -> void:
	domain_filter = shown.duplicate()
	domain_include_unwired = include_unwired
	_domain_cache.clear()
	if _path_focus_src != "":
		var src := _path_focus_src
		_path_focus_src = ""
		set_path_focus(src)
	queue_redraw()


func domain_filter_active() -> bool:
	return not GraphDomainFilter.is_all(domain_filter)


## Ids of the active scope's items the show-only filter keeps; {} when no
## filter is on (= every item). The layout driver lays out only these.
func domain_visible_ids() -> Dictionary:
	if not domain_filter_active():
		return {}
	var ids := {}
	for it: Dictionary in _compute_visible_items():
		ids[str(it.get("id", ""))] = true
	return ids


## How many items of the current scope the filter is hiding.
func domain_hidden_count() -> int:
	if model == null or not domain_filter_active():
		return 0
	var saved := domain_filter
	domain_filter = {}
	var all_n := _compute_visible_items().size()
	domain_filter = saved
	return maxi(0, all_n - _compute_visible_items().size())


## The port domains of an item; a compound adds every descendant's ports.
## Cached per frame (the filter runs inside every visible-items pass).
func _item_domains(item: Dictionary) -> Dictionary:
	var f := Engine.get_process_frames()
	if f != _domain_cache_frame:
		_domain_cache.clear()
		_domain_cache_frame = f
	var iid := str(item.get("id", ""))
	if _domain_cache.has(iid):
		return _domain_cache[iid]
	var out := GraphDomainFilter.handles_domains(_resolved_handles(item))
	if str(item.get("type", "")) == "compound" and model != null:
		var child_scope := str(item.get("child_scope_id", ""))
		if child_scope.is_empty():
			child_scope = "scope_%s" % iid
		for ch in GraphNesting.walk_items(model, child_scope):
			var cd: Dictionary = ch
			for d in GraphDomainFilter.handles_domains(GraphPortService.resolved_handles(cd, HANDLES)).keys():
				out[d] = true
	_domain_cache[iid] = out
	return out


func _compute_visible_items() -> Array:
	if model == null:
		return []
	var items: Array
	if model.has_method("get_items_in_scope"):
		items = model.get_items_in_scope(active_scope_id)
	else:
		items = []
		for item: Dictionary in model.items:
			if _scope_of_item(item) == active_scope_id:
				items.append(item)
	# Pinned PBIs are rendered in the fixed top bar, not in graph space.
	if _pbi_pinned_active():
		var filtered: Array = []
		for it: Dictionary in items:
			if str(it.get("type", "")) == "pbi":
				continue
			filtered.append(it)
		items = filtered
	if domain_filter_active():
		var scope_conns: Array = model.connections
		if model.has_method("get_connections_in_scope"):
			scope_conns = model.get_connections_in_scope(active_scope_id)
		items = GraphDomainFilter.filter_items(items, scope_conns, domain_filter,
			_item_domains, domain_include_unwired)
	# Site Plan draws only what is actually ON the site. Unplaced items used to
	# sit in a bottom tray; that bar is gone — anything still missing site
	# coords is auto-seeded by the view (on entry AND on add_item), so this
	# filter only ever hides a transient.
	if view_mode == GraphSiteLayout.VIEW_SITE:
		var placed: Array = []
		for it2: Dictionary in items:
			if GraphSiteLayout.has_site_coords(it2):
				placed.append(it2)
		return placed
	return items


func _visible_connections() -> Array:
	if _draw_cache_active:
		return _cached_visible_connections
	return _compute_visible_connections()


func _compute_visible_connections() -> Array:
	if model == null:
		return []
	var out: Array = []
	if model.has_method("get_connections_in_scope"):
		out = model.get_connections_in_scope(active_scope_id)
	else:
		for conn: Dictionary in model.connections:
			if _scope_of_conn(conn) == active_scope_id:
				out.append(conn)
	if domain_filter_active():
		var ids := {}
		var vis: Array = _cached_visible_items if _draw_cache_active else _compute_visible_items()
		for it: Dictionary in vis:
			ids[str(it.get("id", ""))] = true
		out = GraphDomainFilter.filter_connections(out, domain_filter, ids)
	return out


## Cache for resolved absolute-path autoloads (SimMode / SoiService / AcPowerBus)
## so hot per-tick / per-node-per-draw code doesn't re-walk the scene tree. These
## are autoloads and effectively never freed, but re-resolve defensively if so.
var _node_ref_cache: Dictionary = {}

func _cached_autoload(abs_path: String) -> Node:
	var n: Node = _node_ref_cache.get(abs_path)
	if n != null and is_instance_valid(n):
		return n
	n = get_node_or_null(abs_path)
	if n != null:
		_node_ref_cache[abs_path] = n
	return n


# --- Destroy FX ------------------------------------------------------------
# A destroyed controller/battery is the tutorial's most teachable moment, so the
# blast is staged rather than a single puff: flash → fireball → shockwave →
# embers/debris → smoke, with a short camera shake. All timing/easing lives in
# static helpers so the selftest can pin the envelope without a viewport.

## Total lifetime of one burst (smoke outlasts the fire).
const FX_LIFETIME := 4.2
## While a burst is younger than this, the canvas redraws EVERY frame. The
## normal cadence is 20 fps (REDRAW_INTERVAL) — an explosion at 20 fps reads as
## a slideshow no matter how good the particle math is.
const FX_FULL_RATE_S := 2.2
const FX_SHAKE_S := 0.5
const FX_SHAKE_PX := 20.0
const FX_EMBERS := 36
const FX_DEBRIS := 12
## A second, tighter arc-flash a beat after the main blast — real electrical
## faults re-strike as trapped energy discharges a second time; it also just
## reads as "more" without stretching the whole sequence out.
const FX_CRACK_AT := 0.55
const FX_CRACK_S := 0.18
const FX_CRACK_SHAKE_S := 0.22
const FX_CRACK_SHAKE_PX := 10.0


## Normalized progress through a stage that runs [t0, t1], eased out. 0 before
## the stage opens, 1 once it has closed.
static func fx_stage(age: float, t0: float, t1: float) -> float:
	if age <= t0:
		return 0.0
	if age >= t1:
		return 1.0
	return (age - t0) / maxf(t1 - t0, 1e-6)


## Decaying multi-frequency shake offset (same technique as the vehicle camera
## shake in player.gd). Returns Vector2.ZERO once the shake window has passed.
## Sums the primary blast shake with a smaller pulse timed to the second
## arc-flash (FX_CRACK_AT) — two distinct hits read as a bigger event than one
## long decay, and the crack pulse is a separate window so it still lands even
## though it starts after the primary shake has finished.
static func fx_shake_offset(age: float) -> Vector2:
	var out := Vector2.ZERO
	if age >= 0.0 and age < FX_SHAKE_S:
		var decay := 1.0 - age / FX_SHAKE_S
		var amp := FX_SHAKE_PX * decay * decay
		out += Vector2(
			sin(age * 97.0) * 0.6 + sin(age * 43.0) * 0.4,
			sin(age * 71.0) * 0.6 + sin(age * 31.0) * 0.4) * amp
	var cage := age - FX_CRACK_AT
	if cage >= 0.0 and cage < FX_CRACK_SHAKE_S:
		var cdecay := 1.0 - cage / FX_CRACK_SHAKE_S
		var camp := FX_CRACK_SHAKE_PX * cdecay * cdecay
		out += Vector2(
			sin(cage * 131.0) * 0.6 + sin(cage * 59.0) * 0.4,
			sin(cage * 89.0) * 0.6 + sin(cage * 47.0) * 0.4) * camp
	return out


## Fireball color ramp: white-hot core cooling through gold and amber to a deep
## ember red, then to smoke.
static func fx_fire_color(t: float) -> Color:
	var u := clampf(t, 0.0, 1.0)
	if u < 0.25:
		return Color(1.0, 1.0, 0.95).lerp(UITheme.C_GOLD, u / 0.25)
	if u < 0.55:
		return UITheme.C_GOLD.lerp(UITheme.C_AMBER, (u - 0.25) / 0.30)
	if u < 0.80:
		return UITheme.C_AMBER.lerp(UITheme.C_ERROR, (u - 0.55) / 0.25)
	return UITheme.C_ERROR.lerp(Color(0.22, 0.20, 0.21), (u - 0.80) / 0.20)


func play_controller_destroy_fx(item_id: String, screen_center: Vector2) -> void:
	_destroy_fx.append({
		"item_id": item_id,
		"center": screen_center,
		"age": 0.0,
		# Per-burst seed so particle angles/speeds stay stable across redraws
		# (the canvas redraws on an interval, not every frame).
		"seed": int(abs(hash(item_id))) % 100003,
	})
	_needs_continuous_redraw = true
	_play_destroy_boom()
	queue_redraw()


const BOOM_SAMPLE_RATE := 22050
const BOOM_SECONDS := 1.2

var _boom_player: AudioStreamPlayer = null


## Explosion SFX, synthesized rather than shipped as an asset (no binary in the
## repo, nothing for the credits ledger). The DSP now lives in UiSfx so the
## destroy FX and the DANGER feedback tier are literally the same sound; this
## stays as the named entry point the FX envelope selftest pins.
static func build_boom_stream() -> AudioStreamWAV:
	return _UI_SFX.build_danger_stream(BOOM_SAMPLE_RATE, BOOM_SECONDS)


func _play_destroy_boom() -> void:
	# Offline selftests preload this script with no SceneTree / audio server.
	if not is_inside_tree():
		return
	# Prefer the shared voice pool so a warn chirp landing on top of a blast
	# doesn't cut it off; fall back to a local player if the autoload is absent
	# (harness scenes, tool runs).
	var sfx := _cached_autoload("/root/UiSound")
	if sfx != null:
		sfx.call("play_ui", _UI_SFX.DANGER)
		return
	if _boom_player == null or not is_instance_valid(_boom_player):
		_boom_player = AudioStreamPlayer.new()
		_boom_player.name = "DestroyBoom"
		_boom_player.stream = build_boom_stream()
		_boom_player.volume_db = -6.0
		add_child(_boom_player)
	_boom_player.play()


## Tiered UI feedback from the canvas (see UiSfx). Resolved defensively — a
## bare autoload identifier would break offline selftests that preload this.
func _play_ui_sfx(kind: String, min_gap_ms: int = 0) -> void:
	if not is_inside_tree():
		return
	var sfx := _cached_autoload("/root/UiSound")
	if sfx != null:
		sfx.call("play_ui", kind, min_gap_ms)


func request_continuous_redraw() -> void:
	_needs_continuous_redraw = true
	queue_redraw()


# Left-button press: port hit → wire drag; item hit → item drag.
func _on_lmb_press(screen_pos: Vector2) -> void:
	if model == null:
		return
	for bid in _twin_badge_rects:
		if (_twin_badge_rects[bid] as Rect2).grow(3.0).has_point(screen_pos):
			_consume_press()
			twin_badge_pressed.emit(str(bid))
			return
	for lid in _open_loop_badge_rects:
		if (_open_loop_badge_rects[lid] as Rect2).grow(3.0).has_point(screen_pos):
			_consume_press()
			open_loops_badge_pressed.emit(str(lid))
			return
	if _inset_rect.has_area() and _inset_rect.has_point(screen_pos):
		var best := ""
		var best_d := 12.0
		var hit := false
		for d: Array in _inset_dots:
			var dd := (d[1] as Vector2).distance_to(screen_pos)
			if dd < best_d:
				best_d = dd
				best = str(d[0])
				hit = true
		_consume_press()
		if hit:
			inset_system_pressed.emit(best)
		return
	for wid in _camp_watch_rects:
		var wr: Rect2 = _camp_watch_rects[wid]
		if _touch_input_active():
			wr = wr.grow(10.0)
		if wr.has_point(screen_pos):
			camp_watch_pressed.emit(str(wid))
			return
	if _poi_place_press(screen_pos):
		return
	for rid in _controller_reset_rects:
		var item := model.get_item(str(rid))
		if item.is_empty():
			continue
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		if not bool(specs.get("destroyed", false)):
			continue
		var rr: Rect2 = _controller_reset_rects[rid]
		# Enlarge the tappable area on touch without growing the drawn button.
		if _touch_input_active():
			rr = rr.grow(10.0)
		if rr.has_point(screen_pos):
			controller_reset_pressed.emit(str(rid))
			return
	_marquee_selecting = false
	var wp_hit := _waypoint_hit(screen_pos)
	if not wp_hit.is_empty():
		var conn_id := str(wp_hit.get("conn_id", ""))
		var conn := model.get_connection(conn_id) if model != null else {}
		if not conn.is_empty() and (conn.get("waypoints", []) as Array).is_empty():
			var center := size * 0.5
			var eff_wps := _effective_waypoints_screen(conn, center)
			var wps_graph: Array = []
			for wp_s in eff_wps:
				wps_graph.append(_screen_to_graph(wp_s))
			_set_waypoints_graph(conn_id, wps_graph)
		_waypoint_dragging = true
		_waypoint_drag_conn = conn_id
		_waypoint_drag_idx = int(wp_hit.get("index", -1))
		_touch_interaction = "waypoint"
		return
	var ortho_hit := _ortho_segment_hit(screen_pos)
	if not ortho_hit.is_empty():
		_begin_ortho_segment_drag(ortho_hit, screen_pos)
		return

	# Pinned PBI bar: near the output dot → wire drag; elsewhere on the pill →
	# select the PBI (so the inspector shows it). Pills are fixed, never dragged.
	if _pbi_pinned_active():
		for iid in _pbi_pill_rects:
			var pill: Dictionary = _pbi_pill_rects[iid] as Dictionary
			var prect: Rect2 = pill.get("rect", Rect2()) as Rect2
			if not prect.has_point(screen_pos):
				continue
			var pport: Dictionary = pill.get("port", {}) as Dictionary
			var dot: Vector2 = pport.get("pos", Vector2.ZERO) as Vector2
			if screen_pos.distance_to(dot) <= _port_grab_radius():
				_start_wire_drag(pport)
				_touch_interaction = "wire"
			else:
				_select_item(str(iid))
			return

	# Resize handle on the currently selected item (BR corner or right edge).
	var resize_id := _resize_handle_item_at(screen_pos)
	if not resize_id.is_empty():
		_begin_resize_drag(resize_id, screen_pos)
		return

	var hit := _item_at_screen(screen_pos)
	var touch_rules := _touch_input_active() or touchscreen_available()

	# On touch, the node body interior wins over nearby port grab rings so
	# small load nodes remain draggable without accidentally starting wires.
	if touch_rules and not hit.is_empty() and _touch_point_in_item_body(screen_pos, hit):
		_begin_item_press(screen_pos, hit)
		return

	# Site / elevation: body wins over ports so tiny physical footprints stay
	# movable (ports still reachable via Alt+drag on hub, or near rim).
	if _is_physical_view() and not hit.is_empty():
		# Watershed catchments: select for inspector only — never drag the basin.
		if _is_watershed_item(hit):
			_select_item(str(hit.get("id", "")))
			return
		# Site Plan magnifiers are always interactive (drag / wire ports).
		# Elevation chips-off: don't chip-drag placed items (3D spatial edit owns them).
		if view_mode == GraphSiteLayout.VIEW_ELEVATION and not elev_show_chips \
				and GraphSiteLayout.has_site_coords(hit):
			# Prefer bound 3D prop drag when ray pick missed (section clip / tiny AABB).
			if _try_elev_bound_prop_drag(hit, screen_pos):
				return
			_select_item(str(hit.get("id", "")))
			return
		var port_phys := _port_at_screen(screen_pos, "", "", _port_grab_radius())
		# Elevation: ports are opt-in wiring (Alt) — never steal turbine/prop moves.
		if view_mode == GraphSiteLayout.VIEW_ELEVATION and not port_phys.is_empty() \
				and not (Input.is_key_pressed(KEY_ALT) or Input.is_key_pressed(KEY_META)):
			if _try_elev_bound_prop_drag(hit, screen_pos):
				return
			_begin_item_press(screen_pos, hit)
			return
		if not port_phys.is_empty() and bool(port_phys.get("hub", false)) and (
				Input.is_key_pressed(KEY_ALT) or Input.is_key_pressed(KEY_META)):
			_begin_hub_port_drag(port_phys)
			_touch_interaction = "hub_port"
			return
		if port_phys.is_empty() or _physical_prefer_body(screen_pos, hit):
			_begin_item_press(screen_pos, hit)
			return
		_start_wire_drag(port_phys)
		_touch_interaction = "wire"
		return

	var port := _port_at_screen(screen_pos, "", "", _port_grab_radius())
	# 3D view: cards overlap front to back; the card on top owns the press,
	# never a port of a card behind it.
	if _v3_on() and not port.is_empty() and not hit.is_empty() 			and str(port.get("item_id", "")) != str(hit.get("id", "")):
		port = {}
	if not port.is_empty():
		# Elevation: Alt = wire / hub rotate; plain click must not own the CT.
		if view_mode == GraphSiteLayout.VIEW_ELEVATION \
				and not (Input.is_key_pressed(KEY_ALT) or Input.is_key_pressed(KEY_META)):
			port = {}
	if not port.is_empty():
		# Alt+drag (or Shift+Alt) on a hub port rotates it around the perimeter.
		if bool(port.get("hub", false)) and (
				Input.is_key_pressed(KEY_ALT) or Input.is_key_pressed(KEY_META)):
			_begin_hub_port_drag(port)
			_touch_interaction = "hub_port"
			return
		_start_wire_drag(port)
		_touch_interaction = "wire"
		return

	if hit.is_empty():
		_marquee_selecting = true
		_marquee_start = screen_pos
		_marquee_end = screen_pos
		_touch_interaction = "marquee"
		return

	_begin_item_press(screen_pos, hit)


## Elevation chips-off: start a 3D prop drag from the graph item's bound twin
## when the section raycast missed (common for small hydroturbine AABBs).
func _try_elev_bound_prop_drag(item: Dictionary, screen_pos: Vector2) -> bool:
	if spatial_edit == null or item.is_empty():
		return false
	if view_mode != GraphSiteLayout.VIEW_ELEVATION:
		return false
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var prop_id := str(specs.get("bound_prop_id", ""))
	if prop_id.is_empty():
		return false
	# Must be near the item's elev projection so random clicks don't steal.
	var pad := _elev_port_pad_rect(item, Vector2.ZERO, Vector2.ZERO)
	var hit_r := maxf(pad.size.x, pad.size.y) * 0.5 + 28.0
	if pad.get_center().distance_to(screen_pos) > hit_r:
		return false
	if spatial_edit.has_method("begin_prop_drag_id") \
			and bool(spatial_edit.call("begin_prop_drag_id", prop_id, screen_pos)):
		_touch_interaction = "spatial"
		accept_event()
		queue_redraw()
		return true
	return false


## True when the click is closer to the body center than to the rim (ports).
func _physical_prefer_body(screen_pos: Vector2, item: Dictionary) -> bool:
	var hit := _item_hit_rect(item)
	# Array bus ports sit on the bottom edge — keep most of the footprint as
	# drag/resize so clicks aren't swallowed into wire-drag.
	var rim := maxf(4.0, minf(hit.size.x, hit.size.y) * 0.16)
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	if GraphSolarArrays.is_solar_array(item):
		rim = maxf(rim, minf(10.0, hit.size.y * 0.22))
	var body := hit.grow(-rim)
	if body.size.x < 8.0 or body.size.y < 8.0:
		return true
	return body.has_point(screen_pos)


func _begin_hub_port_drag(port: Dictionary) -> void:
	_hub_port_dragging = true
	_hub_port_item_id = str(port.get("item_id", ""))
	_hub_port_handle_id = str(port.get("handle_id", ""))
	# Ensure handles are persisted before rotating.
	if model == null:
		return
	var item := model.get_item(_hub_port_item_id)
	if item.is_empty():
		return
	var specs: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
	var kind := ""
	if str(item.get("type", "")) == "catchment":
		kind = PbiBiomass.catchment_output_kind(specs)
	else:
		ResourceKinds.new().migrate_resource_specs(specs)
		kind = str(specs.get("resource_kind", "water"))
	GraphHubPorts.ensure_hub_handles(item, kind)
	model.update_item(_hub_port_item_id, {"handles": item.get("handles", [])})
	queue_redraw()


func _on_hub_port_drag_move(screen_pos: Vector2) -> void:
	if model == null or _hub_port_item_id.is_empty():
		return
	var item := model.get_item(_hub_port_item_id)
	if item.is_empty():
		return
	var center := size * 0.5
	var tl := _item_screen_tl(item, center)
	var sz := _item_screen_size(item)
	var ang := GraphHubPorts.angle_from_center_to_point(
		GraphHubPorts.circle_center(tl, sz), screen_pos)
	if GraphHubPorts.set_handle_angle(item, _hub_port_handle_id, ang):
		model.update_item(_hub_port_item_id, {"handles": item.get("handles", [])})
		queue_redraw()


func _end_hub_port_drag() -> void:
	if _hub_port_dragging:
		layout_changed.emit()
	_hub_port_dragging = false
	_hub_port_item_id = ""
	_hub_port_handle_id = ""
	_touch_interaction = ""
	queue_redraw()


func _begin_item_press(screen_pos: Vector2, hit: Dictionary) -> void:
	_commit_drag_moves()
	var hit_id: String = hit.get("id", "") as String
	_item_press_toggle = _press_ctrl or Input.is_key_pressed(KEY_CTRL) \
			or Input.is_key_pressed(KEY_META)
	_item_press_was_selected = selected_item_ids.has(hit_id)
	if _press_shift or Input.is_key_pressed(KEY_SHIFT):
		if selected_item_ids.has(hit_id):
			selected_item_ids.erase(hit_id)
		else:
			selected_item_ids.append(hit_id)
		if selected_item_ids.size() == 1:
			_select_item(selected_item_ids[0])
		else:
			selected_item_id = ""
			selected_connection_id = ""
			items_multi_selected.emit(selected_item_ids.duplicate())
			queue_redraw()
		return
	# 3D view: a press selects; nothing is dragged (the cards' places are
	# the layout's, and x/y underneath stay the flat ring).
	if _v3_on():
		# The release belongs to this press (a release elsewhere must not
		# read as a click on the empty canvas and deselect).
		_press_consumed = true
		if _item_press_toggle:
			if selected_item_ids.has(hit_id):
				selected_item_ids.erase(hit_id)
			else:
				selected_item_ids.append(hit_id)
			selected_item_id = hit_id if selected_item_ids.size() == 1 else ""
			if selected_item_ids.size() == 1:
				_select_item(selected_item_ids[0])
			else:
				items_multi_selected.emit(selected_item_ids.duplicate())
				queue_redraw()
		else:
			_select_item(hit_id)
			if _v3.can_drag(hit_id):
				_v3_drag_id = hit_id
				_v3_drag_px = screen_pos
				_v3_drag_front = _v3.is_front(hit_id)
				_v3_drag_value = null
		return
	_item_dragging       = true
	_item_drag_duplicated = false
	_item_drag_id        = hit_id
	_item_drag_start_px  = screen_pos
	_item_drag_ids.clear()
	_item_drag_start_map.clear()
	_item_drag_start_elev.clear()
	if not selected_item_ids.has(hit_id):
		# Ctrl adds to the selection (a Ctrl-drag then duplicates them all);
		# a plain press starts a fresh selection.
		if not _item_press_toggle:
			selected_item_ids.clear()
		selected_item_ids.append(hit_id)
	_item_drag_ids = selected_item_ids.duplicate()
	for iid: String in _item_drag_ids:
		var it := model.get_item(iid)
		if it.is_empty():
			continue
		if _is_physical_view() and GraphSiteLayout.has_site_coords(it):
			_item_drag_start_map[iid] = GraphSiteLayout.site_xz(it)
			_item_drag_start_elev[iid] = _elevation_m_for_item(it)
		elif _is_physical_view():
			# Unplaced → start at null sentinel; first move assigns site coords.
			_item_drag_start_map[iid] = Vector2(NAN, NAN)
			_item_drag_start_elev[iid] = _elevation_datum_m()
		else:
			_item_drag_start_map[iid] = Vector2(float(it.get("x", 0.0)), float(it.get("y", 0.0)))
	_item_drag_start_pos = _item_drag_start_map.get(hit_id, Vector2(float(hit.get("x", 0.0)), float(hit.get("y", 0.0))))
	_item_drag_cursor_site_start = Vector2.ZERO
	_item_drag_cursor_elev_start = {}
	if _phys_camera_projection_active():
		if view_mode == GraphSiteLayout.VIEW_SITE \
				and soi_preview_service.has_method("canvas_to_site_ground"):
			var w0: Variant = soi_preview_service.call("canvas_to_site_ground", screen_pos)
			if w0 is Vector2:
				_item_drag_cursor_site_start = w0 as Vector2
		elif view_mode == GraphSiteLayout.VIEW_ELEVATION \
				and soi_preview_service.has_method("canvas_to_elevation_hit"):
			var e0: Variant = soi_preview_service.call(
					"canvas_to_elevation_hit", screen_pos, elevation_heading_rad)
			if e0 is Dictionary:
				_item_drag_cursor_elev_start = e0 as Dictionary
	_touch_interaction = "item"
	# A press inside a multi-selection (or a Ctrl-press growing one) keeps it:
	# _select_item collapses the selection to this one node, which used to
	# undo every Ctrl-click and every multi-node drag on the press.
	if selected_item_ids.size() <= 1:
		_select_item(hit_id)
	else:
		queue_redraw()


func _touch_point_in_item_body(screen_pos: Vector2, item: Dictionary) -> bool:
	var rect := _item_hit_rect(item)
	if not rect.has_point(screen_pos):
		return false
	var itype := str(item.get("type", ""))
	var inset_x := TOUCH_LOAD_BODY_INSET_X if itype in ["appliance", "acload"] else TOUCH_BODY_INSET
	var inset_y := TOUCH_LOAD_BODY_INSET_Y if itype in ["appliance", "acload"] else TOUCH_BODY_INSET
	inset_x = minf(inset_x, rect.size.x * 0.38)
	inset_y = minf(inset_y, rect.size.y * 0.38)
	var inner := Rect2(
		rect.position + Vector2(inset_x, inset_y),
		rect.size - Vector2(inset_x * 2.0, inset_y * 2.0)
	)
	if inner.size.x < 16.0 or inner.size.y < 16.0:
		return true
	return inner.has_point(screen_pos)


# Left-button release: finalise wire/item drag or treat as click.
## A press an overlay took (a twin badge, the site inset): clear any drag /
## marquee state an earlier press left (a lost release) and let the matching
## release do nothing, or it would act on that stale state and undo the click.
var _press_consumed := false


func _consume_press() -> void:
	_press_consumed = true
	_commit_drag_moves()
	_item_dragging = false
	_item_drag_id = ""
	_item_drag_ids.clear()
	_marquee_selecting = false


func _on_lmb_release(screen_pos: Vector2) -> void:
	if not _v3_drag_id.is_empty():
		_v3_drag_release()
	if _press_consumed:
		_press_consumed = false
		return
	if _resize_dragging:
		_end_resize_drag()
		return
	if _hub_port_dragging:
		_end_hub_port_drag()
		return
	if _ortho_seg_dragging:
		_ortho_seg_dragging = false
		_ortho_seg_drag_conn = ""
		_ortho_seg_drag_idx = -1
		_ortho_drag_poly_start = PackedVector2Array()
		_touch_interaction = ""
		queue_redraw()
		return
	if _waypoint_dragging:
		_waypoint_dragging = false
		_waypoint_drag_conn = ""
		_waypoint_drag_idx = -1
		_touch_interaction = ""
		queue_redraw()
		return
	if _wire_dragging:
		if (_wire_snap_valid and not _wire_snap.is_empty()) \
				or (_wire_snap_valid and not _wire_hub_drop.is_empty()):
			_finalize_connection()
		elif not _wire_stream_hit.is_empty() and _wire_drag_is_turbine_water():
			# Dropped on a stream: tap it for this turbine (no container spawned).
			stream_tap_requested.emit(str(_wire_stream_hit.get("fid", "")),
					int(_wire_stream_hit.get("seg", 0)), _wire_src_item_id, _wire_src_handle_id)
		elif _wire_src_polarity == "resource" and _wire_snap.is_empty() \
				and _wire_hub_drop.is_empty() \
				and screen_pos.distance_to(_wire_src_pos) >= _effective_drag_threshold():
			_spawn_container_from_port_drag(screen_pos)
		_wire_stream_hit = {}
		_wire_dragging   = false
		_wire_snap       = {}
		_wire_snap_valid = false
		_wire_hub_drop   = {}
		queue_redraw()
		return

	if _item_dragging:
		_commit_drag_moves()
		var dist := screen_pos.distance_to(_item_drag_start_px)
		var moved := dist >= _effective_drag_threshold()
		var drag_id := _item_drag_id
		var drag_ids := _item_drag_ids.duplicate()
		if not moved:
			if _item_press_toggle and not drag_id.is_empty():
				# Ctrl-click: toggle this node, keep the rest.
				if _item_press_was_selected:
					selected_item_ids.erase(drag_id)
				elif not selected_item_ids.has(drag_id):
					selected_item_ids.append(drag_id)
				if selected_item_ids.size() == 1:
					_select_item(selected_item_ids[0])
				elif selected_item_ids.is_empty():
					_select_item("")
				else:
					selected_item_id = ""
					selected_connection_id = ""
					items_multi_selected.emit(selected_item_ids.duplicate())
					queue_redraw()
			elif selected_item_ids.size() <= 1 and not drag_id.is_empty():
				if _touch_input_active():
					_try_emit_touch_double_tap(screen_pos, drag_id)
				else:
					_select_item(drag_id)
			elif not drag_id.is_empty():
				# A plain click (no drag) on one node of a multi-selection
				# narrows the selection to it — the press kept the group so a
				# drag could move them all.
				_select_item(drag_id)
		else:
			if drag_ids.size() == 1 and not drag_id.is_empty():
				_try_merge_resource_containers_on_drop(drag_id, screen_pos)
			layout_changed.emit()
			if view_mode == GraphSiteLayout.VIEW_FREEFORM and not drag_ids.is_empty():
				items_moved.emit(drag_ids)
		_item_dragging = false
		_item_drag_id  = ""
		_item_drag_ids.clear()
		_item_drag_start_map.clear()
		_pv_snap_guides = []
		_pv_snap_keys_for = ""
		return

	if _marquee_selecting:
		_marquee_selecting = false
		_marquee_end = screen_pos
		var rect := Rect2(_marquee_start, _marquee_end - _marquee_start).abs()
		if rect.size.length() < 6.0:
			queue_redraw()
			# Treat tiny marquee as a normal click for deselect behavior
		else:
			var hits: Array[String] = []
			for item: Dictionary in _visible_items():
				if rect.intersects(_item_hit_rect(item)):
					hits.append(item.get("id", "") as String)
			if Input.is_key_pressed(KEY_SHIFT):
				for hid: String in hits:
					if not selected_item_ids.has(hid):
						selected_item_ids.append(hid)
			else:
				selected_item_ids.clear()
				for hid2: String in hits:
					selected_item_ids.append(hid2)
			if selected_item_ids.size() == 1:
				_select_item(selected_item_ids[0])
			elif selected_item_ids.size() > 1:
				selected_item_id = ""
				selected_connection_id = ""
				items_multi_selected.emit(selected_item_ids.duplicate())
				queue_redraw()
			else:
				var center := size * 0.5
				var conn_hits: Array[String] = []
				for conn: Dictionary in _visible_connections():
					if _connection_intersects_rect(conn, rect, center):
						conn_hits.append(conn.get("id", "") as String)
				if conn_hits.size() > 0:
					_select_connection(conn_hits[0])
				else:
					_select_item("")
		return

	# Click on background — check wires, then deselect
	if _item_at_screen(screen_pos).is_empty():
		var conn := _connection_at_screen(screen_pos)
		if not conn.is_empty():
			_select_connection(conn.get("id", "") as String)
		else:
			if view_mode == GraphSiteLayout.VIEW_SITE:
				site_background_clicked.emit(screen_pos)
			_select_item("")


# Item drag move
func _on_item_drag_move(screen_pos: Vector2) -> void:
	if model == null or _item_drag_id.is_empty():
		return
	# Watershed basins are terrain-derived — never move with the chip.
	if model != null:
		var drag_it := model.get_item(_item_drag_id)
		if _is_watershed_item(drag_it):
			return
	if not _item_drag_duplicated and (_item_press_toggle or Input.is_key_pressed(KEY_CTRL) \
			or Input.is_key_pressed(KEY_META)):
		var delta_px := screen_pos - _item_drag_start_px
		if delta_px.length() >= _effective_drag_threshold():
			_item_drag_duplicated = true
			_duplicate_dragged_items()
			
	var delta_px  := screen_pos - _item_drag_start_px
	if view_mode == GraphSiteLayout.VIEW_SITE:
		_on_site_item_drag_move(screen_pos, delta_px)
		return
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		_on_elevation_item_drag_move(screen_pos, delta_px)
		return
	var delta_gr  := delta_px / _zoom
	delta_gr = _pv_snap_delta(delta_gr)
	# Moved IN PLACE while the button is held (the canvas and the Live layout
	# read positions straight off the item dicts) and committed as one edit on
	# release (_commit_drag_moves). An update_item per item per motion ran the
	# view's whole change cascade each time: 21 ms a motion on Walton.
	for iid: String in _item_drag_ids:
		var start_pos: Vector2 = _item_drag_start_map.get(iid, Vector2.ZERO) as Vector2
		var new_pos := start_pos + delta_gr
		var it := model.get_item(iid)
		if it.is_empty():
			continue
		it["x"] = new_pos.x
		it["y"] = new_pos.y
		_drag_moved[iid] = new_pos
	queue_redraw()


## Items a freeform drag has moved in place and not yet committed: {id: pos}.
var _drag_moved: Dictionary = {}


## The drag's moves as one model edit. Run when a drag ends however it ends
## (release, a cancelled pointer, a press an overlay took).
func _commit_drag_moves() -> void:
	if _drag_moved.is_empty():
		return
	var ids := _drag_moved.keys()
	_drag_moved = {}
	if model == null:
		return
	# Where the items are NOW (an undo between a lost release and this would
	# otherwise be overwritten by the drag's last positions).
	var moves := {}
	for iid in ids:
		var it := model.get_item(str(iid))
		if not it.is_empty():
			moves[iid] = Vector2(float(it.get("x", 0.0)), float(it.get("y", 0.0)))
	model.move_items(moves)


## Solar grid snap on the freeform canvas (PvGridSnap, the same rule the 3D
## racks use): dragging a panel or an array card lines it up edge to edge with
## the panels around it, its own array's panels first. Alt drags free. The
## whole dragged group moves by the same correction.
var pv_snap_enabled := true
var pv_snap_gap_px := 24.0
var pv_snap_radius_px := 28.0
var _pv_snap_keys: Dictionary = {}
var _pv_snap_keys_for := ""
var _pv_snap_guides: Array = []


static func _is_pv_card(it: Dictionary) -> bool:
	var t := str(it.get("type", ""))
	return t == "panel" or GraphSolarArrays.is_solar_array(it)


func _pv_snap_delta(delta_gr: Vector2) -> Vector2:
	_pv_snap_guides = []
	if not pv_snap_enabled or Input.is_key_pressed(KEY_ALT):
		return delta_gr
	var it := model.get_item(_item_drag_id)
	if it.is_empty() or not _is_pv_card(it):
		return delta_gr
	if _pv_snap_keys_for != _item_drag_id:
		_pv_snap_keys_for = _item_drag_id
		_pv_snap_keys = GraphPvWiring.array_keys(model, active_scope_id)
	var start: Vector2 = _item_drag_start_map.get(_item_drag_id, Vector2.ZERO) as Vector2
	var w := float(it.get("width", 120.0))
	var h := float(it.get("height", 90.0))
	var pos := start + delta_gr
	var moving := {"id": _item_drag_id, "key": str(_pv_snap_keys.get(_item_drag_id, "")),
		"x": pos.x + w * 0.5, "z": pos.y + h * 0.5, "yaw": 0.0, "w": w, "d": h}
	var dragged := {}
	for iid in _item_drag_ids:
		dragged[str(iid)] = true
	var nbs: Array = []
	for other in _visible_items():
		var od: Dictionary = other
		var oid := str(od.get("id", ""))
		if dragged.has(oid) or not _is_pv_card(od):
			continue
		var ow := float(od.get("width", 120.0))
		var oh := float(od.get("height", 90.0))
		nbs.append({"id": oid, "key": str(_pv_snap_keys.get(oid, "")),
			"x": float(od.get("x", 0.0)) + ow * 0.5, "z": float(od.get("y", 0.0)) + oh * 0.5,
			"yaw": 0.0, "w": ow, "d": oh})
	var res := PvGridSnap.snap(moving, nbs, {"radius": pv_snap_radius_px / maxf(_zoom, 0.05),
		"gap": pv_snap_gap_px, "row_pitch": -1.0})
	if not bool(res.get("snapped", false)):
		return delta_gr
	_pv_snap_guides = res.get("guides", [])
	return Vector2(float(res["x"]) - w * 0.5, float(res["z"]) - h * 0.5) - start


## Amber guide lines while a panel is snapped (graph space -> screen).
func _draw_pv_snap_guides() -> void:
	if _pv_snap_guides.is_empty() or not _item_dragging:
		return
	var center := size * 0.5
	for g in _pv_snap_guides:
		var a := _graph_to_screen(g[0] as Vector2, center)
		var b := _graph_to_screen(g[1] as Vector2, center)
		draw_dashed_line(a, b, Color(UITheme.C_AMBER, 0.9), 1.5, 6.0)


func _soi_radius_m() -> float:
	var disc := get_soi_disc_layout()
	return float(disc.get("radius_m", 150.0))


func _on_site_item_drag_move(screen_pos: Vector2, delta_px: Vector2) -> void:
	var s := GraphSiteLayout.px_per_m(_zoom)
	var delta_m := delta_px / s
	var r_m := _soi_radius_m()
	var disc_o := _disc_origin_screen()
	# Orbited Site: convert the pointer to a world point on the SoI ground plane
	# via the preview camera so nodes drop under the cursor at any tilt.
	var use_cam: bool = _phys_camera_projection_active() \
			and soi_preview_service != null \
			and soi_preview_service.has_method("canvas_to_site_ground")
	var cursor_site: Vector2 = Vector2.INF
	if use_cam:
		var w: Variant = soi_preview_service.call("canvas_to_site_ground", screen_pos)
		if w is Vector2:
			cursor_site = w as Vector2
	for iid: String in _item_drag_ids:
		var start_pos: Vector2 = _item_drag_start_map.get(iid, Vector2.ZERO) as Vector2
		var new_xz: Vector2
		if use_cam and cursor_site.x != INF:
			# Camera path: seat the pointer exactly, preserving per-item offset.
			var off := Vector2.ZERO
			if not is_nan(start_pos.x):
				off = start_pos - _item_drag_cursor_site_start
			new_xz = cursor_site + off
		elif is_nan(start_pos.x):
			# Dropping from unplaced tray onto the disc.
			new_xz = GraphSiteLayout.screen_to_site_m(screen_pos, disc_o, _zoom)
		else:
			new_xz = start_pos + delta_m
		new_xz = GraphSiteLayout.clamp_to_soi(new_xz, r_m)
		model.update_item(iid, {"site_x_m": new_xz.x, "site_z_m": new_xz.y})
		# Live-preview the bound 3D twin under the magnifier (release still heals).
		if site_drag_sync_prop.is_valid():
			site_drag_sync_prop.call(iid, new_xz)
	queue_redraw()


func _on_elevation_item_drag_move(screen_pos: Vector2, delta_px: Vector2) -> void:
	# Horizontal → along-section site metres; vertical → elevation_m (screen-up = +Y).
	# When the physical camera is the projection authority, ray-cast the pointer
	# onto the vertical section plane so an orbited view still tracks the cursor.
	var s := GraphSiteLayout.px_per_m(_zoom)
	var ex := _elev_exaggeration_draw()
	var r_m := _soi_radius_m()
	var disc_o := _disc_origin_screen()
	var use_cam: bool = _phys_camera_projection_active() \
			and soi_preview_service != null \
			and soi_preview_service.has_method("canvas_to_elevation_hit")
	var cursor_hit: Dictionary = {}
	if use_cam:
		var w: Variant = soi_preview_service.call(
				"canvas_to_elevation_hit", screen_pos, elevation_heading_rad)
		if w is Dictionary:
			cursor_hit = w as Dictionary
	for iid: String in _item_drag_ids:
		var start_xz: Vector2 = _item_drag_start_map.get(iid, Vector2.ZERO) as Vector2
		var site: Vector2
		var elev_m: float
		if use_cam and not cursor_hit.is_empty():
			var cur_site := Vector2(
					float(cursor_hit.get("site_x_m", 0.0)),
					float(cursor_hit.get("site_z_m", 0.0)))
			var cur_elev := float(cursor_hit.get("elevation_m", _elevation_datum_m()))
			if is_nan(start_xz.x) or _item_drag_cursor_elev_start.is_empty():
				site = cur_site
				elev_m = cur_elev
			else:
				var start_site0 := Vector2(
						float(_item_drag_cursor_elev_start.get("site_x_m", 0.0)),
						float(_item_drag_cursor_elev_start.get("site_z_m", 0.0)))
				var start_elev0 := float(_item_drag_cursor_elev_start.get(
						"elevation_m", _elevation_datum_m()))
				site = start_xz + (cur_site - start_site0)
				# Preserve the item's cross-section depth (ray hits the center plane).
				var proj_start := GraphSiteLayout.project_onto_section(
						start_xz, elevation_heading_rad)
				var proj_new := GraphSiteLayout.project_onto_section(
						site, elevation_heading_rad)
				site = GraphSiteLayout.section_to_site(
						proj_new.x, proj_start.y, elevation_heading_rad)
				var start_elev: float = float(
						_item_drag_start_elev.get(iid, _elevation_datum_m()))
				elev_m = start_elev + (cur_elev - start_elev0)
		elif is_nan(start_xz.x):
			# Dropping from unplaced tray — seat under the pointer (anchored flat).
			_ensure_elev_anchor()
			var vc := size * 0.5
			var along_m := _elev_anchor_along_m + (screen_pos.x - vc.x) / s
			elev_m = get_elev_anchor_elev_m() - (screen_pos.y - vc.y) / (s * ex)
			site = GraphSiteLayout.section_to_site(along_m, 0.0, elevation_heading_rad)
		else:
			var proj0 := GraphSiteLayout.project_onto_section(start_xz, elevation_heading_rad)
			var along2 := proj0.x + delta_px.x / s
			var start_elev2: float = float(
					_item_drag_start_elev.get(iid, _elevation_datum_m()))
			elev_m = start_elev2 - delta_px.y / (s * ex)
			site = GraphSiteLayout.section_to_site(along2, proj0.y, elevation_heading_rad)
		site = GraphSiteLayout.clamp_to_soi(site, r_m)
		model.update_item(iid, {
			"site_x_m": site.x,
			"site_z_m": site.y,
			"elevation_m": elev_m,
		})
	queue_redraw()


# ---------------------------------------------------------------------------
# Resize handles (freeform → width/height; site/elevation → footprint_*_m)
# ---------------------------------------------------------------------------

func _item_is_circular(item: Dictionary) -> bool:
	# Site Plan: all magnifiers are circular. Elevation keeps type-based shapes.
	if view_mode == GraphSiteLayout.VIEW_SITE:
		return true
	if _is_physical_view():
		return GraphSiteLayout.uses_circular_plan_chip(item, view_mode)
	return GraphSiteLayout.is_circular_node(str(item.get("type", "")))


func _resize_handle_center(item: Dictionary) -> Vector2:
	var center := size * 0.5
	var tl := _item_screen_tl(item, center)
	var sz := _item_screen_size(item)
	if _item_is_circular(item):
		# Invisible right-side handle at the equator of the circle / rect.
		return Vector2(tl.x + sz.x, tl.y + sz.y * 0.5)
	return tl + sz  # bottom-right corner


func _resize_handle_hit_rect(item: Dictionary) -> Rect2:
	var c := _resize_handle_center(item)
	var pad := RESIZE_HIT_PAD
	return Rect2(c - Vector2(pad, pad), Vector2(pad * 2.0, pad * 2.0))


func _resize_handle_item_at(screen_pos: Vector2) -> String:
	# 3D view: no resize handles are drawn, so none are hit.
	if _v3_on():
		return ""
	if model == null:
		return ""
	# Prefer the primary selected item, then any selected.
	var candidates: Array[String] = []
	if not selected_item_id.is_empty():
		candidates.append(selected_item_id)
	for iid: String in selected_item_ids:
		if not candidates.has(iid):
			candidates.append(iid)
	for iid2: String in candidates:
		var it := model.get_item(iid2)
		if _pins_mode_active() and GraphSiteLayout.has_site_coords(it):
			continue
		if it.is_empty():
			continue
		if _resize_handle_hit_rect(it).has_point(screen_pos):
			return iid2
	return ""


func _begin_resize_drag(item_id: String, screen_pos: Vector2) -> void:
	var item := model.get_item(item_id)
	if item.is_empty():
		return
	_resize_dragging = true
	_resize_item_id = item_id
	_resize_start_screen = screen_pos
	_resize_circular = _item_is_circular(item)
	_select_item(item_id)
	if _is_physical_view():
		_resize_start_size = GraphSiteLayout.physical_footprint_m(item)
	else:
		_resize_start_size = Vector2(
			float(item.get("width", default_width(str(item.get("type", ""))))),
			float(item.get("height", default_height(str(item.get("type", ""))))))
	_touch_interaction = "resize"
	queue_redraw()


func _on_resize_drag_move(screen_pos: Vector2) -> void:
	if model == null or _resize_item_id.is_empty():
		return
	var item := model.get_item(_resize_item_id)
	if item.is_empty():
		return
	var delta := screen_pos - _resize_start_screen
	if _is_physical_view():
		var s := GraphSiteLayout.px_per_m(_zoom)
		var d_m := delta / maxf(s, 0.001)
		var fp: Vector2
		if _resize_circular:
			# Uniform scale from right-edge pull (use X delta).
			var d := d_m.x
			var side := maxf(_resize_start_size.x + d, 0.5)
			fp = GraphSiteLayout.clamp_footprint_m(Vector2(side, side))
		else:
			fp = GraphSiteLayout.clamp_footprint_m(Vector2(
				_resize_start_size.x + d_m.x,
				_resize_start_size.y + d_m.y))
		var specs: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
		specs["footprint_w_m"] = fp.x
		specs["footprint_d_m"] = fp.y
		model.update_item(_resize_item_id, {"specs": specs})
	else:
		# Freeform: graph-space px; do NOT touch site footprint keys.
		var d_g := delta / maxf(_zoom, 0.001)
		var nw: float
		var nh: float
		if _resize_circular:
			nw = maxf(_resize_start_size.x + d_g.x, 48.0)
			nh = nw
		else:
			nw = maxf(_resize_start_size.x + d_g.x, 48.0)
			nh = maxf(_resize_start_size.y + d_g.y, 36.0)
		model.update_item(_resize_item_id, {"width": nw, "height": nh})
	queue_redraw()


func _end_resize_drag() -> void:
	if _resize_dragging:
		layout_changed.emit()
	_resize_dragging = false
	_resize_item_id = ""
	_touch_interaction = ""
	queue_redraw()


func _draw_resize_handle(item: Dictionary) -> void:
	var iid := str(item.get("id", ""))
	if iid.is_empty():
		return
	if iid != selected_item_id and not selected_item_ids.has(iid):
		return
	var c := _resize_handle_center(item)
	var hs := RESIZE_HANDLE_PX
	if _item_is_circular(item):
		# Subtle right-edge grip (mostly invisible until hover/select).
		var grip := Rect2(c.x - 2.0, c.y - hs, 4.0, hs * 2.0)
		draw_rect(grip, Color(0.85, 0.95, 1.0, 0.55), true)
		draw_rect(grip, Color(0.35, 0.75, 1.0, 0.9), false, 1.0)
	else:
		var r := Rect2(c - Vector2(hs, hs), Vector2(hs, hs))
		draw_rect(r, Color(0.2, 0.55, 0.95, 0.95), true)
		draw_rect(r, Color(1.0, 1.0, 1.0, 0.85), false, 1.0)
		# Corner accent lines
		draw_line(c + Vector2(-hs + 2.0, 0.0), c + Vector2(0.0, 0.0), Color(1, 1, 1, 0.7), 1.5)
		draw_line(c + Vector2(0.0, -hs + 2.0), c + Vector2(0.0, 0.0), Color(1, 1, 1, 0.7), 1.5)


func _duplicate_dragged_items() -> void:
	if model == null:
		return
		
	var new_drag_ids: Array[String] = []
	var new_drag_start_map := {}
	var new_drag_start_elev := {}
	var new_drag_id := ""
	
	# Mapping from old IDs to new IDs
	var old_to_new_id_map := {}
	
	for iid in _item_drag_ids:
		var orig := model.get_item(iid)
		if orig.is_empty():
			continue
		var copy := orig.duplicate(true)
		var new_id := model.generate_item_id()
		copy["id"] = new_id
		old_to_new_id_map[iid] = new_id
		
		# Suffix the name of the copied item if it exists
		var specs: Dictionary = copy.get("specs", {})
		if specs.has("name"):
			specs["name"] = str(specs["name"]) + " (Copy)"
			
		model.add_item(copy)
		
		new_drag_ids.append(new_id)
		new_drag_start_map[new_id] = _item_drag_start_map.get(iid, Vector2.ZERO)
		new_drag_start_elev[new_id] = _item_drag_start_elev.get(iid, _elevation_datum_m())
		
		if iid == _item_drag_id:
			new_drag_id = new_id
			
	# Find and duplicate connections between the dragged items
	var conns_to_add: Array[Dictionary] = []
	for conn in model.connections:
		var sid := str(conn.get("source_item_id", ""))
		var tid := str(conn.get("target_item_id", ""))
		if old_to_new_id_map.has(sid) and old_to_new_id_map.has(tid):
			var conn_copy: Dictionary = conn.duplicate(true) as Dictionary
			conn_copy["id"] = model.generate_connection_id()
			conn_copy["source_item_id"] = old_to_new_id_map[sid]
			conn_copy["target_item_id"] = old_to_new_id_map[tid]
			conns_to_add.append(conn_copy)
			
	for new_conn in conns_to_add:
		model.add_connection(new_conn)
			
	_item_drag_ids = new_drag_ids
	_item_drag_start_map = new_drag_start_map
	_item_drag_start_elev = new_drag_start_elev
	_item_drag_id = new_drag_id
	
	selected_item_ids = new_drag_ids.duplicate()
	if new_drag_ids.size() == 1:
		_select_item(new_drag_id)
	else:
		selected_item_id = ""
		selected_connection_id = ""
		items_multi_selected.emit(new_drag_ids.duplicate())


## Drop one resource tank onto another of the same kind → single merged container.
func _try_merge_resource_containers_on_drop(dragged_id: String, screen_pos: Vector2) -> bool:
	if model == null or dragged_id.is_empty():
		return false
	var dragged := model.get_item(dragged_id)
	if dragged.is_empty() or str(dragged.get("type", "")) != "resource":
		return false
	var target := _item_at_screen_excluding(screen_pos, dragged_id)
	if target.is_empty():
		return false
	if str(target.get("type", "")) != "resource":
		return false
	if str(dragged.get("scope_id", "root")) != str(target.get("scope_id", "root")):
		return false
	var d_specs: Dictionary = (dragged.get("specs", {}) as Dictionary).duplicate(true)
	var t_specs: Dictionary = (target.get("specs", {}) as Dictionary).duplicate(true)
	ResourceKinds.new().migrate_resource_specs(d_specs)
	ResourceKinds.new().migrate_resource_specs(t_specs)
	var d_kind := ResourceKinds.normalize_kind(str(d_specs.get("resource_kind", "")))
	var t_kind := ResourceKinds.normalize_kind(str(t_specs.get("resource_kind", "")))
	if d_kind.is_empty() or d_kind != t_kind:
		return false
	var d_cap := float(d_specs.get("capacity_qty", 0.0))
	var t_cap := float(t_specs.get("capacity_qty", 0.0))
	var d_unlim := bool(d_specs.get("unlimited_capacity", false))
	var t_unlim := bool(t_specs.get("unlimited_capacity", false))
	var d_neg := bool(d_specs.get("allow_negative", false))
	var t_neg := bool(t_specs.get("allow_negative", false))
	if d_cap <= 0.0 and t_cap <= 0.0 and not d_unlim and not t_unlim:
		return false
	var d_lvl_raw := float(d_specs.get("level", 0.0))
	var t_lvl_raw := float(t_specs.get("level", 0.0))
	var d_lvl := clampf(d_lvl_raw, 0.0, 1.0)
	var t_lvl := clampf(t_lvl_raw, 0.0, 1.0)
	var new_cap := d_cap + t_cap
	var new_lvl := (d_cap * d_lvl + t_cap * t_lvl) / new_cap if new_cap > 0.001 else 0.0
	var target_id := str(target.get("id", ""))
	var unit := str(t_specs.get("capacity_unit", ResourceKinds.default_unit(t_kind)))
	# Infinity / deficit flags OR across both parents — do not collapse an
	# unlimited tank into a finite sum of nominal capacity_qty alone.
	t_specs["unlimited_capacity"] = d_unlim or t_unlim
	t_specs["allow_negative"] = d_neg or t_neg
	if bool(t_specs["allow_negative"]):
		# Preserve absolute stock (may be negative) across the merge; capacity
		# is only a display/scale unit for deficit tanks.
		var d_stock := d_lvl_raw * maxf(d_cap, 0.001)
		var t_stock := t_lvl_raw * maxf(t_cap, 0.001)
		var scale_cap := maxf(new_cap, 0.001)
		if bool(t_specs["unlimited_capacity"]):
			scale_cap = maxf(maxf(d_cap, t_cap), 100.0)
		t_specs["capacity_qty"] = scale_cap
		t_specs["level"] = (d_stock + t_stock) / scale_cap
	elif bool(t_specs["unlimited_capacity"]):
		# Keep a display nominal; survivor stays conceptual.
		t_specs["capacity_qty"] = maxf(maxf(d_cap, t_cap), 100.0)
		t_specs["level"] = clampf(new_lvl, 0.0, 1.0) if new_cap > 0.001 else t_lvl
	else:
		t_specs["capacity_qty"] = new_cap
		t_specs["level"] = clampf(new_lvl, 0.0, 1.0)
	t_specs["capacity"] = "%.0f %s" % [float(t_specs["capacity_qty"]), unit] if unit in ["L", "kg"] else "%.1f %s" % [float(t_specs["capacity_qty"]), unit]
	# Preserve scale/JIT flags if either parent had them on.
	if d_specs.has("scale_with_fill") or t_specs.has("scale_with_fill"):
		t_specs["scale_with_fill"] = bool(d_specs.get("scale_with_fill", true)) \
				and bool(t_specs.get("scale_with_fill", true))
	if bool(d_specs.get("jit_outflow", false)) or bool(t_specs.get("jit_outflow", false)):
		t_specs["jit_outflow"] = true
	# Rewire connections from absorbed tank → survivor (remove/add for handle bookkeeping).
	var to_rewire: Array = model.connections_for_item(dragged_id)
	for conn_v: Variant in to_rewire:
		var conn: Dictionary = conn_v as Dictionary
		var cid := str(conn.get("id", ""))
		if cid.is_empty():
			continue
		var fresh: Dictionary = conn.duplicate(true)
		model.remove_connection(cid)
		if str(fresh.get("source_item_id", "")) == dragged_id:
			fresh["source_item_id"] = target_id
		if str(fresh.get("target_item_id", "")) == dragged_id:
			fresh["target_item_id"] = target_id
		fresh.erase("id")
		model.add_connection(fresh)
	model.update_item(target_id, {"specs": t_specs})
	model.remove_item(dragged_id)
	_select_item(target_id)
	resource_containers_merged.emit(target_id, dragged_id, d_kind)
	queue_redraw()
	return true


func _item_at_screen_excluding(screen_pos: Vector2, exclude_id: String) -> Dictionary:
	if model == null:
		return {}
	var vis := _visible_items()
	var pins := _pins_mode_active()
	for i in range(vis.size() - 1, -1, -1):
		var item: Dictionary = vis[i]
		if str(item.get("id", "")) == exclude_id:
			continue
		if pins and GraphSiteLayout.has_site_coords(item):
			continue
		if _item_hit_rect(item).has_point(screen_pos):
			return item
	return {}


func _select_item(item_id: String) -> void:
	selected_item_id       = item_id
	selected_connection_id = ""
	selected_item_ids.clear()
	if not item_id.is_empty():
		selected_item_ids.append(item_id)
	item_selected.emit(item_id)
	queue_redraw()


# Returns the topmost item whose rect contains screen_pos, or {}
func _item_at_screen(screen_pos: Vector2) -> Dictionary:
	if model == null:
		return {}
	# Elevation chips-off: skip placed items so picks fall through to 3D spatial
	# edit / terrain. Site Plan magnifiers are always pickable.
	var skip_placed := (view_mode == GraphSiteLayout.VIEW_ELEVATION and not elev_show_chips) \
			or _pins_mode_active()
	# Iterate in reverse so topmost (last drawn) is hit first
	var vis := _visible_items()
	for i in range(vis.size() - 1, -1, -1):
		var item: Dictionary = vis[i]
		if skip_placed and GraphSiteLayout.has_site_coords(item):
			continue
		if _item_hit_rect(item).has_point(screen_pos):
			return item
	return {}


func _select_connection(conn_id: String) -> void:
	selected_connection_id = conn_id
	selected_item_id       = ""
	selected_item_ids      = []
	connection_selected.emit(conn_id)
	queue_redraw()


# ---------------------------------------------------------------------------
# Wire drag — create connections by dragging from a port  (Phase 6)
# ---------------------------------------------------------------------------

func _port_grab_radius() -> float:
	# Elevation: match drawn port dots (screen-space cap). Uncapped 9×zoom
	# becomes invisible megapixel grabs that block node/terrain picks.
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		var s := GraphSiteLayout.px_per_m(_zoom)
		return clampf(0.35 * s, ELEV_PORT_GRAB_MIN_PX, ELEV_PORT_GRAB_MAX_PX)
	if view_mode == GraphSiteLayout.VIEW_SITE:
		# Matches the drawn dot (+ a little slack); uncapped 9×zoom grabs
		# blocked every node pick around a port.
		var s2 := GraphSiteLayout.px_per_m(_zoom)
		return clampf(0.45 * s2, SITE_PORT_GRAB_MIN_PX, SITE_PORT_GRAB_MAX_PX)
	var base := maxf(10.0, 9.0 * _zoom)
	if _touch_input_active() or touchscreen_available():
		return maxf(base, TOUCH_PORT_GRAB_MIN)
	return base


func _port_hit_radius() -> float:
	return _port_grab_radius()


func _wire_snap_radius() -> float:
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		return _port_grab_radius() + 4.0
	var base := maxf(SNAP_RADIUS_PX, _port_grab_radius() + 6.0)
	if _touch_input_active() or touchscreen_available():
		return maxf(base, TOUCH_SNAP_RADIUS_MIN)
	return base


func _wheel_zoom_factor() -> float:
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		return ELEV_WHEEL_ZOOM
	# Site Plan gets a snappier step (1.08 → 1.13): getting from SoI overview
	# down to person scale took ~24 notches, which read as "can't zoom in".
	if view_mode == GraphSiteLayout.VIEW_SITE:
		return 1.13
	return 1.08


## Flip a travel direction into the target endpoint's OUTWARD control tangent
## (the convention `_wire_bezier_controls` wants — see its header). Only for
## endpoints with no real port: a wire heading `dir` should have its far
## control point pulled back along `-dir`, toward the source. Real ports pass
## their own outward normal straight through and must NOT be routed here.
func _incoming_tangent(travel_dir: Vector2) -> Vector2:
	return -travel_dir


## True when a DC wire belongs to a COMPLETE circuit — a controller with both
## PV legs wired and a battery bank attached. `hint` is live_power_hint, filled
## by SystemGraphView._publish_live_circuits from the throttle tick's existing
## work, so this costs a dictionary lookup rather than a graph traversal.
##
## The old test was "is either endpoint a panel, and is the ARRAY producing?" —
## with array output computed from insolation, entirely independent of wiring.
## A single wire dangling off an unconnected panel therefore animated and
## reported the whole array's wattage. `legacy_ok` keeps the virtual
## solar_bridge chain (which has no real controller) animating as before.
static func dc_circuit_live(hint: Dictionary, src_id: String, tgt_id: String,
		legacy_ok: bool = false) -> bool:
	var circuits: Dictionary = hint.get("circuits", {}) as Dictionary
	if circuits.is_empty():
		# Nothing published yet (no real controller in the graph, or the first
		# frames after a load): fall back to the old permissive behaviour so
		# freeplay and the virtual chain are unchanged.
		return true
	if circuits.has(src_id) or circuits.has(tgt_id):
		return true
	var member_of: Dictionary = hint.get("circuit_of", {}) as Dictionary
	if member_of.has(src_id) or member_of.has(tgt_id):
		return true
	return legacy_ok


## Live voltage on a DC wire: the array's string Voc on the PV side of a
## controller, the bank's bus voltage on the battery side. 0 when unknown.
static func dc_circuit_volts(hint: Dictionary, src_id: String, tgt_id: String,
		pv_side: bool) -> float:
	var circuits: Dictionary = hint.get("circuits", {}) as Dictionary
	if circuits.is_empty():
		return 0.0
	var member_of: Dictionary = hint.get("circuit_of", {}) as Dictionary
	var cid := ""
	for candidate in [src_id, tgt_id]:
		if circuits.has(candidate):
			cid = str(candidate)
			break
		if member_of.has(candidate):
			cid = str(member_of[candidate])
			break
	if cid.is_empty() or not circuits.has(cid):
		return 0.0
	var c: Dictionary = circuits[cid]
	return float(c.get("array_voc", 0.0)) if pv_side else float(c.get("bus_v", 0.0))


func _wire_spread(from: Vector2, to: Vector2) -> float:
	var dist := from.distance_to(to)
	return clampf(dist * 0.48, 48.0 * _zoom, 200.0 * _zoom)


## Labelled system areas an arrangement laid out (GraphSchemaLayout regions:
## [{ids, title, domain}]), drawn under the cards in freeform. The box is
## measured from its members every draw, so it follows them when they move.
var layout_regions: Array = []
var layout_regions_visible := true
## The ring's guide circles while a ring arrangement is up ({} otherwise):
## {centre, r_outer, r_inner} in graph px.
var layout_ring: Dictionary = {}


func set_layout_regions(regions: Array, ring: Dictionary = {}) -> void:
	layout_regions = regions.duplicate(true)
	layout_ring = ring.duplicate()
	queue_redraw()


# ---------------------------------------------------------------------------
# 3D view of the ring (GraphView3D / GraphSchema3D): nested spheres or a
# torus. Freeform only. Every card's screen rect comes from _item_screen_tl /
# _item_screen_size, which ask the 3D view while it is up, so ports, picking,
# wire drags and selection all follow it. Ctrl+drag orbits (the V2 canvas).
# ---------------------------------------------------------------------------

var _v3: GraphView3D = GraphView3D.new()
## Layout spacing the 3D view uses (the view keeps it in step with Tidy's).
var view_3d_spacing := GraphSchemaLayout.DEFAULT_SPACING


func set_view_3d(mode: String, animate: bool = true) -> void:
	var entering := not _v3.active() and not mode.is_empty()
	if not _v3.set_mode(mode, animate, active_scope_id):
		return
	if entering or not mode.is_empty():
		_v3_ensure()
		var z := clampf(_v3.fit_zoom(size), ZOOM_MIN, ZOOM_MAX)
		stop_fly()
		if animate:
			_animate_view(z, -_v3.centre() * z, 0.55)
		else:
			_zoom = z
			_pan = -_v3.centre() * z
	queue_redraw()


func view_3d_mode() -> String:
	return str(_v3.state().get("mode", ""))


func view_3d_state() -> Dictionary:
	return _v3.state()


func apply_view_3d_state(d: Dictionary) -> void:
	_v3.apply_state(d)
	if _v3.active():
		_v3_ensure()
	queue_redraw()


## Ctrl+drag: turn the camera by a screen-pixel drag.
func view_3d_orbit(rel: Vector2, delta: float = 0.0) -> void:
	_v3.orbit_px(rel, delta)
	queue_redraw()


## The 3D view is drawing (or blending in / out) this frame. It belongs to
## the scope it was opened in: a group opened from it is flat inside.
func _v3_on() -> bool:
	return _v3.active() and view_mode == GraphSiteLayout.VIEW_FREEFORM 		and active_scope_id == _v3.scope_id


func _v3_ensure() -> void:
	if model != null:
		_v3.ensure(model, Callable(self, "_v3_port_side"), view_3d_spacing)


## A card's rect in graph units as it is DRAWN (3D or flat): what the scope
## transitions and the remembered-camera checks map through.
func _card_graph_rect(item: Dictionary) -> Rect2:
	var tl := Vector2(float(item.get("x", 0.0)), float(item.get("y", 0.0)))
	var sz := Vector2(float(item.get("width", 120.0)), float(item.get("height", 90.0)))
	if _v3_on() and _v3.has(str(item.get("id", ""))):
		_v3_ensure()
		return _v3.graph_rect(str(item.get("id", "")), tl, sz)
	return Rect2(tl, sz)


# Dragging a card over its shell (a plain drag in the 3D view). Shown live,
# written to the item's specs (GraphSchema3D.SPEC_KEY) on release as ONE
# undo step; x/y are never touched.
var _v3_drag_id := ""
var _v3_drag_px := Vector2.ZERO
var _v3_drag_front := true
var _v3_drag_value: Variant = null
## Cards the player placed on their shell, per mode (the harness reads it).
signal view_3d_card_placed(item_id: String)


func _v3_drag_move(screen_pos: Vector2) -> void:
	if screen_pos.distance_to(_v3_drag_px) < _effective_drag_threshold() and _v3_drag_value == null:
		return
	var v: Variant = _v3.shell_value_at(_v3_drag_id, _screen_to_graph(screen_pos), _v3_drag_front)
	if v == null:
		return
	_v3_drag_value = v
	_v3.set_drag_value(_v3_drag_id, v)
	queue_redraw()


func _v3_drag_release() -> void:
	var iid := _v3_drag_id
	var v: Variant = _v3_drag_value
	_v3_drag_id = ""
	_v3_drag_value = null
	_v3.end_drag()
	if v == null or model == null:
		queue_redraw()
		return
	var it := model.get_item(iid)
	if it.is_empty():
		return
	var sp: Dictionary = (it.get("specs", {}) as Dictionary).duplicate(true)
	var l3: Dictionary = (sp[GraphSchema3D.SPEC_KEY] as Dictionary).duplicate() 		if sp.has(GraphSchema3D.SPEC_KEY) and sp[GraphSchema3D.SPEC_KEY] is Dictionary else {}
	l3[view_3d_mode()] = GraphSchema3D.override_to_array(v)
	sp[GraphSchema3D.SPEC_KEY] = l3
	model.update_item(iid, {"specs": sp})
	layout_changed.emit()
	items_moved.emit([iid])
	view_3d_card_placed.emit(iid)
	queue_redraw()


## Layout ▾ → Reset 3D placements: every card in this scope back to where
## the 3D view puts it. One undo step. Returns how many moved.
func reset_view_3d_placements() -> int:
	if model == null or not _v3.active():
		return 0
	var m := view_3d_mode()
	var n := 0
	for it in model.get_items_in_scope(_v3.scope_id):
		var d: Dictionary = it
		var sp: Variant = d.get("specs", {})
		# has() first: get(k, {}) is a Dictionary for a MISSING key too.
		if not (sp is Dictionary) or not (sp as Dictionary).has(GraphSchema3D.SPEC_KEY) 				or not ((sp as Dictionary)[GraphSchema3D.SPEC_KEY] is Dictionary):
			continue
		var l3: Dictionary = ((sp as Dictionary)[GraphSchema3D.SPEC_KEY] as Dictionary).duplicate()
		if not l3.has(m):
			continue
		l3.erase(m)
		var sp2: Dictionary = (sp as Dictionary).duplicate(true)
		if l3.is_empty():
			sp2.erase(GraphSchema3D.SPEC_KEY)
		else:
			sp2[GraphSchema3D.SPEC_KEY] = l3
		model.update_item(str(d["id"]), {"specs": sp2})
		n += 1
	if n > 0:
		layout_changed.emit()
		items_moved.emit([])
	queue_redraw()
	return n


## Same rule as the view's layout port side: where a port sits on its card
## (0 top … 1 bottom) says which way a wire flows.
func _v3_port_side(item: Dictionary, handle_id: String) -> float:
	for h in _resolved_handles(item):
		var hd: Dictionary = h
		if str(hd.get("id", "")) != handle_id:
			continue
		if hd.has("ry"):
			return float(hd["ry"])
		if hd.has("angle_rad"):
			return 0.5 + 0.5 * sin(float(hd["angle_rad"]))
		if hd.has("y"):
			return float(hd["y"]) / maxf(1.0, float(item.get("height", 90.0)))
	return NAN


func _v3_rect(item: Dictionary, center: Vector2) -> Rect2:
	var flat_tl := center + _pan + Vector2(float(item.get("x", 0.0)), float(item.get("y", 0.0))) * _zoom
	var flat_sz := Vector2(float(item.get("width", 120.0)), float(item.get("height", 90.0))) * _zoom
	return _v3.rect_for(str(item.get("id", "")), flat_tl, flat_sz, center + _pan, _zoom)


## Far cards first, so the near side is drawn (and picked) on top.
func _v3_sorted(arr: Array) -> Array:
	if not _v3_on() or arr.size() < 2:
		return arr
	_v3_ensure()
	var keyed: Array = []
	for i in arr.size():
		var it: Dictionary = arr[i]
		keyed.append([_v3.depth_of(str(it.get("id", ""))), i, it])
	keyed.sort_custom(func(a: Array, b: Array) -> bool:
		return float(a[0]) < float(b[0]) if float(a[0]) != float(b[0]) else int(a[1]) < int(b[1]))
	var out: Array = []
	for k in keyed:
		out.append(k[2])
	return out


## Frame nodes as the 3D view draws them. Card rects scale with the zoom
## about the screen point of graph (0, 0), so one step solves it.
func _v3_fit(ids: Array, pad_frac: float) -> bool:
	_v3_ensure()
	var c := size * 0.5
	var box := Rect2()
	var n := 0
	for id_v in ids:
		var it := model.get_item(str(id_v))
		if it.is_empty() or not _v3.has(str(id_v)):
			continue
		var r := Rect2(_item_screen_tl(it, c), _item_screen_size(it))
		box = r if n == 0 else box.merge(r)
		n += 1
	if n == 0:
		return false
	var g := (box.get_center() - c - _pan) / maxf(_zoom, 0.001)
	var avail := size * (1.0 - pad_frac * 2.0)
	var z := clampf(_zoom * minf(avail.x / maxf(box.size.x, 1.0), avail.y / maxf(box.size.y, 1.0)),
		ZOOM_MIN, 1.6 if n == 1 else ZOOM_MAX)
	_animate_view(z, -g * z)
	return true


func _v3_draw_backdrop() -> void:
	_v3.draw_backdrop(self, size * 0.5 + _pan, _zoom, UITheme.font("semibold"))


func _v3_draw_connectors() -> void:
	var solar_w: float = _solar_array_output_w() + _renewable_output_w()
	var load_w: float = _sum_all_load_w()
	# The 3D view's connectors take the same Sankey width rule as the flat
	# ribbons (GraphFlowStyle): a wire as wide as its share of the biggest
	# flow of its resource on screen.
	var vis_conns := _visible_connections()
	_prepare_flow_values(vis_conns, solar_w, load_w)
	var sankey := _ribbons_on() and not element_lens_on()
	var info := func(conn: Dictionary) -> Dictionary:
		var pol := str(conn.get("polarity", "positive"))
		var est := _flow_est_for(conn, solar_w, load_w)
		var active := bool(est.get("active", true))
		var col := _wire_color_for_connection(conn, pol)
		if pol == "resource":
			col = ResourceKinds.wire_color(ResourceKinds.normalize_kind(
				str(est.get("resource_kind", conn.get("resource_type", "")))))
		if bool(conn.get("severed", false)) or bool(conn.get("reverse_polarity", false)):
			col = Color(0.85, 0.22, 0.2, 0.9)
			active = false
		if bool(est.get("shed", false)):
			active = false
		var w := (WIRE_BASE_W + _wire_glow_scale_from_watts(float(est.get("watts", 100.0))) * 2.0) * _zoom
		var w_max := 9.0
		if sankey:
			w = _ribbon_width(conn, est, false)
			w_max = 48.0
		if element_lens_on():
			var rk := ResourceKinds.normalize_kind(str(est.get("resource_kind", conn.get("resource_type", ""))))
			var flux := ElementLens.amount_of(rk, float(est.get("rate", 0.0)), element_lens) \
				if pol == "resource" else 0.0
			if flux > 0.0:
				col = ElementLens.color(element_lens)
				w = ElementLens.width_for(flux, element_flux_max) * _zoom
			else:
				col = Color(col.r, col.g, col.b, 0.10)
				w = 1.0
				active = false
		if str(conn.get("id", "")) == selected_connection_id:
			col = C_SELECTED_BORDER
			w *= 1.6
		if not _path_conns.is_empty() and not _path_conns.has(str(conn.get("id", ""))):
			col = Color(col.r, col.g, col.b, col.a * 0.18)
		return {"color": col, "width": clampf(w, 1.0, w_max),
			"flowing": _flow_live and active, "reverse": bool(est.get("reverse", false))}
	if _v3.draw_connectors(self, vis_conns, size * 0.5 + _pan, _zoom, info, _flow_phase):
		_flowing_drawn = true


## Fade a card on the far side of the shell toward the canvas colour.
func _v3_fog(item: Dictionary, center: Vector2) -> void:
	var f := _v3.fog_for(str(item.get("id", "")))
	if f <= 0.02:
		return
	var r := Rect2(_item_screen_tl(item, center), _item_screen_size(item))
	GraphFastDraw.rrect(self, r.grow(1.0), clampf(8.0 * _zoom, 3.0, 14.0),
		Color(C_CANVAS_BG.r, C_CANVAS_BG.g, C_CANVAS_BG.b, f))


## Top of the canvas while the 3D view is up: what it is and how to move it.
func _v3_draw_hint() -> void:
	if _v3.eased_blend() < 0.5:
		return
	var fnt := UITheme.font("medium")
	var fs := UITheme.FONT_XS + 1
	var label := str(GraphSchema3D.LABELS.get(view_3d_mode(), "3D"))
	var txt := I18n.f("{label}  ·  Ctrl+drag to orbit  ·  drag a card over its shell  ·  wheel to zoom  ·  Layout ▾ → Flat ring", {"label": label})
	var tw := fnt.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var ph := float(fs) + 12.0
	var plate := Rect2(Vector2(14.0, size.y - ph - 14.0), Vector2(tw + 20.0, ph))
	GraphFastDraw.rrect(self, plate, 8.0, Color(UITheme.C_PANEL.r, UITheme.C_PANEL.g, UITheme.C_PANEL.b, 0.90))
	draw_rect(plate, Color(UITheme.C_BORDER, 0.75), false, 1.0)
	draw_string(fnt, plate.position + Vector2(10.0, float(fs) + 3.0), I18n.t(txt),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, UITheme.C_TEXT_S.lightened(0.15))


func _draw_layout_regions() -> void:
	if not layout_regions_visible or view_mode != GraphSiteLayout.VIEW_FREEFORM or model == null:
		return
	if layout_regions.is_empty() and layout_ring.is_empty():
		return
	var center := size * 0.5
	var font := get_theme_default_font()
	if not layout_ring.is_empty():
		var c := _graph_to_screen(layout_ring.get("centre", Vector2.ZERO) as Vector2, center)
		for key in ["r_outer", "r_inner"]:
			var r := float(layout_ring.get(key, 0.0)) * _zoom
			if r > 4.0:
				draw_arc(c, r, 0.0, TAU, 128, Color(1, 1, 1, 0.06), maxf(2.0, 10.0 * _zoom), true)
	if not layout_ring.is_empty():
		_draw_ring_regions(center, font)
		return
	for reg in layout_regions:
		var rd: Dictionary = reg
		var box := Rect2()
		var first := true
		for iid in (rd.get("ids", []) as Array):
			var it := model.get_item(str(iid))
			if it.is_empty() or str(it.get("scope_id", "root")) != active_scope_id:
				continue
			var r2 := Rect2(Vector2(float(it.get("x", 0.0)), float(it.get("y", 0.0))),
				Vector2(float(it.get("width", 120.0)), float(it.get("height", 90.0))))
			box = r2 if first else box.merge(r2)
			first = false
		if first:
			continue
		var col: Color = GraphSchemaLayout.COLORS.get(str(rd.get("domain", "other")), Color(0.6, 0.6, 0.7))
		var pad := 28.0
		var tl := _graph_to_screen(box.position - Vector2(pad, pad + 26.0), center)
		var br := _graph_to_screen(box.end + Vector2(pad, pad), center)
		var sr := Rect2(tl, br - tl)
		if not sr.intersects(Rect2(Vector2.ZERO, size)):
			continue
		GraphFastDraw.rrect_box(self, sr, 14.0,
			Color(col.r, col.g, col.b, 0.07), Color(col.r, col.g, col.b, 0.35), 1)
		var fs := clampi(int(15.0 * _zoom), 9, 22)
		if font != null and sr.size.x > 40.0:
			draw_string(font, sr.position + Vector2(10.0, 6.0 + float(fs)), str(rd.get("title", "")),
				HORIZONTAL_ALIGNMENT_LEFT, sr.size.x - 20.0, fs, Color(col.r, col.g, col.b, 0.85))


## A ring's system areas: a coloured band along the outer ring under each
## system's arc of machines, its name outside it.
func _draw_ring_regions(center: Vector2, font: Font) -> void:
	var c_g: Vector2 = layout_ring.get("centre", Vector2.ZERO)
	var r_g := float(layout_ring.get("r_outer", 0.0))
	var c := _graph_to_screen(c_g, center)
	var r := r_g * _zoom
	if r < 8.0:
		return
	for reg in layout_regions:
		var rd: Dictionary = reg
		var angs: Array = []
		var band := 0.0
		for iid in (rd.get("ids", []) as Array):
			var it := model.get_item(str(iid))
			if it.is_empty() or str(it.get("scope_id", "root")) != active_scope_id:
				continue
			var sz := Vector2(float(it.get("width", 120.0)), float(it.get("height", 90.0)))
			var p := Vector2(float(it.get("x", 0.0)), float(it.get("y", 0.0))) + sz * 0.5
			if absf(p.distance_to(c_g) - r_g) > sz.length():
				continue   # moved off the ring (or the people in the middle)
			angs.append(fposmod((p - c_g).angle(), TAU))
			band = maxf(band, sz.length())
		if angs.is_empty():
			continue
		angs.sort()
		# The span is the circle minus the biggest gap between members.
		var start := float(angs[0])
		var span := 0.0
		if angs.size() > 1:
			var best_gap := TAU - (float(angs[angs.size() - 1]) - float(angs[0]))
			var best_i := 0
			for i in range(1, angs.size()):
				var g := float(angs[i]) - float(angs[i - 1])
				if g > best_gap:
					best_gap = g
					best_i = i
			start = float(angs[best_i])
			span = TAU - best_gap
		var pad_a := (band * 0.6) / maxf(r_g, 1.0)
		var col: Color = GraphSchemaLayout.COLORS.get(str(rd.get("domain", "other")), Color(0.6, 0.6, 0.7))
		draw_arc(c, r, start - pad_a, start + span + pad_a, maxi(8, int((span + pad_a * 2.0) * 32.0)),
			Color(col.r, col.g, col.b, 0.10), maxf(4.0, band * 1.15 * _zoom), true)
		var fs := clampi(int(15.0 * _zoom), 9, 22)
		if font != null:
			var mid := start + span * 0.5
			var lp := c + Vector2(cos(mid), sin(mid)) * (r + band * 0.75 * _zoom + float(fs))
			var title := str(rd.get("title", ""))
			var tw := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			draw_string(font, lp - Vector2(tw * 0.5, -float(fs) * 0.35), I18n.t(title),
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(col.r, col.g, col.b, 0.9))


func _screen_to_graph(screen_pos: Vector2) -> Vector2:
	var center := size * 0.5
	return (screen_pos - center - _pan) / maxf(_zoom, 0.001)


func _graph_to_screen(graph_pos: Vector2, center: Vector2) -> Vector2:
	return center + _pan + graph_pos * _zoom


## Label font size that scales with zoom (base/max are graph-space design px).
func _fit_font_size(inner: Rect2, lines: int = 1,
		base_graph_px: float = 11.0, max_graph_px: float = 13.0) -> int:
	return GraphNodeLabel.body_font_size(inner, lines, base_graph_px, max_graph_px, _zoom)


func _fit_stat_font_size(inner: Rect2, max_graph_px: float = 20.0) -> int:
	return GraphNodeLabel.stat_font_size(inner, max_graph_px, _zoom)


func _fit_title_font_size(band_h: float) -> int:
	return GraphNodeLabel.title_font_size(band_h, _zoom)


func _title_band_height(node_screen_h: float) -> float:
	return GraphNodeLabel.title_band_height(node_screen_h, _zoom)


func _draw_fitted_label(pos: Vector2, text: String, max_w: float, fsize: int, color: Color) -> void:
	var fnt := ThemeDB.fallback_font
	var shown := GraphNodeLabel.ellipsis(fnt, text, max_w, fsize)
	draw_string(fnt, pos, I18n.t(shown), HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, color)


## Cubic control points for a wire. BOTH tangents are "the direction from that
## endpoint toward its own control point", i.e. the port's OUTWARD normal —
## the wire then leaves and arrives through open canvas instead of cutting
## across the node body.
##
## `to_tang_out` used to be handed the port's INWARD normal (via
## `_incoming_tangent`), which parked c2 inside the target node: two ports on
## the same edge (series-wiring two panels side by side) drew a flat "~" that
## disappeared behind the nodes instead of the expected U looping below them.
## Direction-derived callers (no real port) pass `-(to - from).normalized()`,
## which is already outward-from-the-target in that sense.
func _wire_bezier_controls(from: Vector2, from_tang: Vector2,
		to: Vector2, to_tang_out: Vector2, curve_tension: float = 1.0) -> Dictionary:
	if from.is_equal_approx(to):
		return {"c1": from, "c2": to}

	var spread := _wire_spread(from, to) * curve_tension

	# The blend only nudges a control point back toward the far endpoint when the
	# port faces away from it, so a backwards layout eases instead of looping
	# wildly. Ports that already face each other (the common vertical case) are
	# left exactly as authored, and same-edge pairs keep most of their outward
	# throw — that throw IS the U.
	var dir1 := from.direction_to(to)
	var t1 := from_tang
	var dot1 := t1.dot(dir1)
	if dot1 < 0.3:
		var blend := clampf((0.3 - dot1) / 1.3, 0.0, 1.0)
		t1 = t1.lerp(dir1, blend).normalized()

	var dir2 := to.direction_to(from)
	var t2 := to_tang_out
	var dot2 := t2.dot(dir2)
	if dot2 < 0.3:
		var blend := clampf((0.3 - dot2) / 1.3, 0.0, 1.0)
		t2 = t2.lerp(dir2, blend).normalized()

	return {
		"c1": from + t1 * spread,
		"c2": to + t2 * spread,
	}


func _conn_curve_tension(conn: Dictionary) -> float:
	return clampf(float(conn.get("curve_tension", 1.0)), 0.15, 2.5)


func _conn_corner_radius_graph(conn: Dictionary) -> float:
	return clampf(float(conn.get("corner_radius", 28.0)), 4.0, 120.0)


## Screen-px corner radius for drawing. Physical views clamp so tiny close chips
## don't bloom into giant loops (Freeform keeps the full zoomed radius).
func _conn_corner_radius_px(conn: Dictionary, endpoint_dist_px: float = INF) -> float:
	var r := _conn_corner_radius_graph(conn) * _zoom
	if not _is_physical_view():
		return r
	var cap := PHYS_WIRE_CORNER_MAX_PX
	if is_finite(endpoint_dist_px) and endpoint_dist_px > 1.0:
		cap = minf(cap, endpoint_dist_px * 0.22)
	return clampf(r, 2.0, maxf(cap, 2.0))


func _waypoints_graph(conn: Dictionary) -> Array:
	var out: Array = []
	for wp: Variant in conn.get("waypoints", []) as Array:
		if wp is Vector2:
			out.append(wp)
		elif wp is Dictionary:
			out.append(Vector2(float(wp.get("x", 0.0)), float(wp.get("y", 0.0))))
	return out


func _set_waypoints_graph(conn_id: String, wps: Array) -> void:
	if model == null:
		return
	var stored: Array = []
	for wp: Variant in wps:
		if wp is Vector2:
			stored.append({"x": (wp as Vector2).x, "y": (wp as Vector2).y})
	model.update_connection(conn_id, {"waypoints": stored})


func _waypoints_screen(conn: Dictionary, center: Vector2) -> Array:
	var out: Array = []
	for wp: Variant in conn.get("waypoints", []) as Array:
		if wp is Vector2:
			out.append(_graph_to_screen(wp as Vector2, center))
		elif wp is Dictionary:
			out.append(_graph_to_screen(
				Vector2(float(wp.get("x", 0.0)), float(wp.get("y", 0.0))), center))
	return out


func _wire_color_for_connection(conn: Dictionary, polarity: String) -> Color:
	if polarity == "resource":
		return ResourceKinds.wire_color(str(conn.get("resource_type", "")))
	return PORT_COLORS.get(polarity, C_BORDER) as Color


func _wire_color_for_port(polarity: String, resource_kind: String = "") -> Color:
	if polarity == "resource":
		return ResourceKinds.wire_color(resource_kind)
	return PORT_COLORS.get(polarity, C_BORDER) as Color


## Dynamic port list from item specs (multi-I/O processors, typed resource tanks).
func _resolved_handles(item: Dictionary) -> Array:
	# Solar-array compounds draw ONE +/- bus pair on the bottom edge
	# (see _draw_array_compound_handles). Return the same handles here so that
	# hit-testing / wire-snapping / connection routing all agree with what's
	# drawn — otherwise the grabbable ports sit on the side edges (generic
	# compound AC/DC) and the visible bottom dots can't be grabbed.
	if GraphSolarArrays.is_solar_array(item) and (item.get("handles", []) as Array).is_empty():
		return GraphArrayLayout.default_handles()
	if _draw_cache_active:
		var iid := str(item.get("id", ""))
		var hit: Variant = _handles_cache.get(iid)
		if hit != null:
			return hit
		var hs := GraphPortService.resolved_handles(item, HANDLES)
		_handles_cache[iid] = hs
		return hs
	return GraphPortService.resolved_handles(item, HANDLES)


## Is a touchscreen present (an OS query — asked once, not per port dot).
static func touchscreen_available() -> bool:
	if _touchscreen < 0:
		_touchscreen = 1 if DisplayServer.is_touchscreen_available() else 0
	return _touchscreen == 1


func _handle_dict(item: Dictionary, handle_id: String) -> Dictionary:
	for h: Dictionary in _resolved_handles(item):
		if str(h.get("id", "")) == handle_id:
			return h
	return {}


func _resource_kind_for_port(item_id: String, handle_id: String) -> String:
	if model == null:
		return ""
	var item := model.get_item(item_id)
	if item.is_empty():
		return ""
	var h := _handle_dict(item, handle_id)
	return str(h.get("resource_kind", ""))


func _start_wire_drag(port: Dictionary) -> void:
	_wire_dragging      = true
	_wire_src_item_id   = port.get("item_id",   "") as String
	_wire_src_handle_id = port.get("handle_id", "") as String
	_wire_src_polarity  = port.get("polarity",  "positive") as String
	_wire_src_resource_kind = str(port.get("resource_kind", ""))
	_wire_src_pos       = port.get("pos",       Vector2.ZERO) as Vector2
	_wire_src_tangent   = port.get("tangent",   Vector2.RIGHT) as Vector2
	_wire_cursor_pos    = _wire_src_pos
	_wire_snap          = {}
	_wire_snap_valid    = false
	_wire_hub_drop      = {}


func _on_wire_drag_move(screen_pos: Vector2) -> void:
	_wire_cursor_pos = screen_pos
	_wire_snap = _port_at_screen(screen_pos,
		_wire_src_item_id, _wire_src_handle_id, _wire_snap_radius())
	_wire_snap_valid = (not _wire_snap.is_empty()) and \
		_polarity_compatible(
			_wire_src_polarity,
			_wire_snap.get("polarity", "") as String,
			_wire_src_resource_kind,
			str(_wire_snap.get("resource_kind", "")))
	_wire_hub_drop = {}
	# Drop-to-body: resource wire released inside a hub circle (no port hit).
	if not _wire_snap_valid and _wire_src_polarity == "resource":
		_wire_hub_drop = _hub_body_at_screen(screen_pos, _wire_src_item_id)
		if not _wire_hub_drop.is_empty():
			var drop_kind := str(_wire_hub_drop.get("kind", ""))
			if ResourceKinds.connection_allowed(_wire_src_resource_kind, drop_kind):
				_wire_snap_valid = true
			else:
				_wire_hub_drop = {}
	queue_redraw()


## Hub tank under cursor for drop-to-body connect. Returns {item_id, kind, angle_rad}.
func _hub_body_at_screen(screen_pos: Vector2, skip_item: String) -> Dictionary:
	if model == null:
		return {}
	var center := size * 0.5
	for item: Dictionary in _visible_items():
		var iid := str(item.get("id", ""))
		if iid == skip_item:
			continue
		if not GraphHubPorts.is_hub_type(str(item.get("type", ""))):
			continue
		# Drop-to-body on resource tanks and catchments (PBI → catchment).
		var ity := str(item.get("type", ""))
		if ity != "resource" and ity != "catchment":
			continue
		var tl := _item_screen_tl(item, center)
		var sz := _item_screen_size(item)
		if not GraphHubPorts.point_in_hub_body(tl, sz, screen_pos):
			continue
		var specs: Dictionary = (item.get("specs", {}) as Dictionary).duplicate(true)
		var kind := ""
		if ity == "catchment":
			kind = PbiBiomass.catchment_output_kind(specs)
		else:
			ResourceKinds.new().migrate_resource_specs(specs)
			kind = str(specs.get("resource_kind", "water"))
		var ang := GraphHubPorts.angle_from_center_to_point(
			GraphHubPorts.circle_center(tl, sz), screen_pos)
		return {"item_id": iid, "kind": kind, "angle_rad": ang}
	return {}


func _finalize_connection() -> void:
	if model == null:
		return
	# Drop-to-body hub connect (no discrete port snap).
	if not _wire_hub_drop.is_empty() and _wire_snap_valid:
		_finalize_hub_drop_connection()
		return
	if _wire_snap.is_empty() or not _wire_snap_valid:
		return
	var tgt_kind := str(_wire_snap.get("resource_kind", ""))
	var res_type := ""
	if _wire_src_polarity == "resource":
		res_type = ResourceKinds.normalize_kind(_wire_src_resource_kind)
	var type_mismatch := _wire_src_polarity == "resource" \
		and not ResourceKinds.kinds_compatible(_wire_src_resource_kind, tgt_kind)
	model.add_connection({
		"scope_id":         active_scope_id,
		"polarity":         _wire_src_polarity,
		"resource_type":    res_type if _wire_src_polarity == "resource" else "",
		"source_item_id":   _wire_src_item_id,
		"source_handle_id": _wire_src_handle_id,
		"target_item_id":   _wire_snap.get("item_id",   "") as String,
		"target_handle_id": _wire_snap.get("handle_id", "") as String,
		"waypoints":        [],
		"route_3d":         [],
		"conduit_type":     "",
		"route_length_m":   0.0,
		"line_style":       model.last_line_style,
		"curve_tension":    1.0,
		"corner_radius":    28.0,
		"voltage_mismatch": false,
		"type_mismatch":    type_mismatch,
	})
	# Per-action confirmation that the wire landed. Quiet + rate-limited so a
	# fast wiring session doesn't machine-gun; a mismatched-kind drop gets the
	# warn tier instead, since it connected but won't carry anything.
	_play_ui_sfx(_UI_SFX.WARN if type_mismatch else _UI_SFX.CONNECT, 90)


func _finalize_hub_drop_connection() -> void:
	var tgt_id := str(_wire_hub_drop.get("item_id", ""))
	var kind := ResourceKinds.normalize_kind(str(_wire_hub_drop.get("kind", "")))
	var ang := float(_wire_hub_drop.get("angle_rad", 0.0))
	if tgt_id.is_empty() or model == null:
		return
	var item := model.get_item(tgt_id)
	if item.is_empty():
		return
	# Wire ends on tank → "in" port; if somehow starting from tank body, "out".
	var role := GraphHubPorts.ROLE_IN
	var wired := _wired_handle_ids(tgt_id)
	var port := GraphHubPorts.acquire_hub_port(item, kind, ang, role, wired)
	# Persist handles on the item (acquire mutates item.handles).
	model.update_item(tgt_id, {"handles": item.get("handles", [])})
	var res_type := ResourceKinds.normalize_kind(_wire_src_resource_kind)
	model.add_connection({
		"scope_id":         active_scope_id,
		"polarity":         "resource",
		"resource_type":    res_type,
		"source_item_id":   _wire_src_item_id,
		"source_handle_id": _wire_src_handle_id,
		"target_item_id":   tgt_id,
		"target_handle_id": str(port.get("id", "")),
		"waypoints":        [],
		"route_3d":         [],
		"conduit_type":     "",
		"route_length_m":   0.0,
		"line_style":       model.last_line_style,
		"curve_tension":    1.0,
		"corner_radius":    28.0,
		"voltage_mismatch": false,
		"type_mismatch":    not ResourceKinds.kinds_compatible(_wire_src_resource_kind, kind),
	})
	_wire_hub_drop = {}
	layout_changed.emit()
	queue_redraw()


## True when a resource handle id is a consuming (input) port, as opposed to
## a producing (output) port — mirrors the id conventions used by static
## HANDLES, GraphPortService's dynamic res_in_/res_out_ ports, and hub ports.
func _resource_port_is_input(handle_id: String) -> bool:
	return handle_id == "input" \
		or handle_id.begins_with("res_in_") \
		or handle_id.begins_with("hub_in_")


## Releasing a resource wire on empty canvas space spawns a new container
## node pre-wired to the source port, instead of discarding the drag.
## Defaults to allow_negative (deficit-capable) so stock stays visible and
## downstream/upstream never hard-block — toggle ∞ capacity in the inspector
## if you want a conceptual unlimited tank instead.
func _spawn_container_from_port_drag(screen_pos: Vector2) -> void:
	if model == null or _wire_src_item_id.is_empty():
		return
	var kind := ResourceKinds.normalize_kind(_wire_src_resource_kind)
	if kind.is_empty():
		return
	var is_input := _resource_port_is_input(_wire_src_handle_id)
	var graph_pos := _screen_to_graph(screen_pos)
	var w := 110.0
	var h := 96.0
	var item_id := model.generate_item_id()
	var specs := {
		"name": "%s %s" % [ResourceKinds.display_name(kind), "Supply" if is_input else "Store"],
		"resource_kind": kind,
		"capacity_qty": 100.0,
		"capacity_unit": ResourceKinds.default_unit(kind),
		"level": 0.0,
		"unlimited_capacity": false,
		"allow_negative": true,
		"alert_threshold_pct": 95.0,
		"cost": 0.0,
	}
	model.add_item({
		"id":       item_id,
		"type":     "resource",
		"x":        graph_pos.x - w * 0.5,
		"y":        graph_pos.y - h * 0.5,
		"width":    w,
		"height":   h,
		"scope_id": active_scope_id,
		"specs":    specs,
	})
	var conn := {
		"scope_id":         active_scope_id,
		"polarity":         "resource",
		"resource_type":    kind,
		"waypoints":        [],
		"route_3d":         [],
		"conduit_type":     "",
		"route_length_m":   0.0,
		"line_style":       model.last_line_style,
		"curve_tension":    1.0,
		"corner_radius":    28.0,
		"voltage_mismatch": false,
		"type_mismatch":    false,
	}
	if is_input:
		conn["source_item_id"]   = item_id
		conn["source_handle_id"] = "output"
		conn["target_item_id"]   = _wire_src_item_id
		conn["target_handle_id"] = _wire_src_handle_id
	else:
		conn["source_item_id"]   = _wire_src_item_id
		conn["source_handle_id"] = _wire_src_handle_id
		conn["target_item_id"]   = item_id
		conn["target_handle_id"] = "input"
	model.add_connection(conn)
	layout_changed.emit()


## Returns info for all handles on an item as an Array of Dictionaries.
func _get_all_handle_infos(item: Dictionary, center: Vector2) -> Array:
	var result: Array = []
	var tl    := _item_screen_tl(item, center)
	var sz    := _item_screen_size(item)
	# Elev chips-off: hit positions must match compact port pads (drawn path).
	if view_mode == GraphSiteLayout.VIEW_ELEVATION and not elev_show_chips \
			and GraphSiteLayout.has_site_coords(item):
		var pad := _elev_port_pad_rect(item, tl, sz)
		tl = pad.position
		sz = pad.size
	var itype := item.get("type", "generic") as String
	var iw    := float(item.get("width",  120.0))
	var ih    := float(item.get("height",  90.0))
	var hub := GraphHubPorts.is_hub_type(itype)

	var handles: Array = _resolved_handles(item)

	for h: Dictionary in handles:
		var hid := str(h.get("id", ""))
		var pol := h.get("polarity", "positive") as String
		var rk := str(h.get("resource_kind", ""))
		if hub and h.has("angle_rad"):
			var ang := float(h.get("angle_rad", 0.0))
			result.append({
				"item_id":   item.get("id", "") as String,
				"handle_id": hid,
				"polarity":  pol,
				"resource_kind": rk,
				"pos":       GraphHubPorts.screen_pos_on_circle(tl, sz, ang),
				"tangent":   GraphHubPorts.outward_tangent(ang),
				"angle_rad": ang,
				"hub":       true,
			})
			continue
		var rx: float
		var ry: float
		if h.has("rx"):
			rx = float(h["rx"])
			ry = float(h["ry"])
		else:
			rx = float(h.get("x", 0.0)) / maxf(1.0, iw)
			ry = float(h.get("y", 0.0)) / maxf(1.0, ih)
		result.append({
			"item_id":   item.get("id",        "") as String,
			"handle_id": hid,
			"polarity":  pol,
			"resource_kind": rk,
			"pos":       tl + Vector2(sz.x * rx, sz.y * ry),
			"tangent":   _tangent_from_rx_ry(rx, ry),
			"hub":       false,
		})
	return result


## Handles that are visible and interactive — matches _draw_item_handles filtering.
func _get_interactive_handle_infos(item: Dictionary, center: Vector2) -> Array:
	# Pin mode draws no ports on placed items, so none are grabbable.
	if _pins_mode_active() and GraphSiteLayout.has_site_coords(item):
		return []
	# Ports that are not drawn (tiny Site Plan node) are not grabbable either.
	if view_mode == GraphSiteLayout.VIEW_SITE:
		var ssz := _item_screen_size(item)
		if minf(ssz.x, ssz.y) < SITE_PORTS_MIN_NODE_PX:
			return []
	var all := _get_all_handle_infos(item, center)
	var itype := item.get("type", "generic") as String
	# Hidden ambient documentary ports are not grabbable either — otherwise an
	# invisible dot in the middle of a panel's top edge hijacks the drag that
	# was meant to move the node.
	var visible_all: Array = []
	for h0: Dictionary in all:
		var hid0 := str(h0.get("handle_id", ""))
		if is_ambient_doc_handle(itype, hid0) and not _ambient_doc_handle_shown(item, hid0):
			continue
		visible_all.append(h0)
	all = visible_all
	# Array compounds expose exactly the two bus ports from _resolved_handles;
	# they must all stay interactive (the generic "compound" primary filter would
	# otherwise drop them since their ids are "positive"/"negative").
	if GraphSolarArrays.is_solar_array(item):
		return all
	# Generic super-node: all promoted ports are interactive (their ids like
	# "in_positive_1" are not in _PRIMARY_HANDLES, so the filter would wrongly
	# drop them). Mirror the draw path — every own handle is wireable.
	if itype == "compound" \
			and str((item.get("specs", {}) as Dictionary).get("compound_kind", "")) == "" \
			and not (item.get("handles", []) as Array).is_empty():
		return all
	var primary: Array = _PRIMARY_HANDLES.get(itype, []) as Array
	if primary.is_empty():
		return all
	var wired := _wired_handle_ids(item.get("id", "") as String)
	var out: Array = []
	for h: Dictionary in all:
		var hid := h.get("handle_id", "") as String
		if primary.has(hid) or wired.has(hid) or hid.begins_with("res_in_") or hid.begins_with("res_out_"):
			out.append(h)
	return out


## The port hit test's node cull (off = every node's ports are built, which
## the hover probe compares against).
var port_hit_cull := true
const PORT_CULL_SLACK_PX := 8.0


## Returns the nearest port within `radius` screen pixels, excluding one handle.
func _port_at_screen(screen_pos: Vector2,
		skip_item: String, skip_handle: String, radius: float) -> Dictionary:
	if model == null:
		return {}
	# Elevation: ports are opt-in via menu. Site Plan magnifiers always expose
	# rim ports so metro 2D wires can connect. Pin mode draws no ports at all.
	if _is_physical_view():
		if _pins_mode_active():
			return {}
		if view_mode == GraphSiteLayout.VIEW_ELEVATION and not elev_show_ports:
			return {}
		if view_mode == GraphSiteLayout.VIEW_SITE and not site_show_ports:
			return {}
	# Ambient-port visibility gates grabbability too — refresh once per query,
	# not once per node (see _refresh_ambient_wired_ports).
	_refresh_ambient_wired_ports()
	var center    := size * 0.5
	var best_dist := radius
	var best:       Dictionary = {}
	var water_drag := _wire_src_polarity == "resource" \
			and ResourceKinds.normalize_kind(_wire_src_resource_kind) == "water"
	# Freeform: a node whose card (grown by the grab radius and half its own
	# size, more than any port sits outside it) misses the pointer has no port
	# in reach, so its ports are not built. Building every visible node's
	# ports on each hover motion was 1.3 ms of a 1.4 ms motion on Walton.
	var cull := view_mode == GraphSiteLayout.VIEW_FREEFORM and port_hit_cull
	for item: Dictionary in _visible_items():
		if cull:
			var sz := _item_screen_size(item)
			var grow := radius + 0.5 * maxf(absf(sz.x), absf(sz.y)) + PORT_CULL_SLACK_PX
			if not Rect2(_item_screen_tl(item, center), sz).abs().grow(grow).has_point(screen_pos):
				continue
		for h: Dictionary in _get_interactive_handle_infos(item, center):
			if h["item_id"] == skip_item and h["handle_id"] == skip_handle:
				continue
			var d := (h["pos"] as Vector2).distance_to(screen_pos)
			# Prefer water resource ports over nearby DC +/- when dragging water.
			if water_drag:
				var hk := str(h.get("resource_kind", ""))
				var hp := str(h.get("polarity", ""))
				if hp == "resource" and (hk.is_empty() or hk == "water"):
					d *= 0.72
				elif hp in ["positive", "negative", "smart_battery"]:
					d += radius * 0.65
			if d < best_dist:
				best_dist = d
				best = h
	# Pinned PBI pills — their output port is wireable straight off the top bar.
	if _pbi_pinned_active():
		for iid in _pbi_pill_rects:
			var pill: Dictionary = _pbi_pill_rects[iid] as Dictionary
			var pport: Dictionary = pill.get("port", {}) as Dictionary
			if str(pport.get("item_id", "")) == skip_item \
					and str(pport.get("handle_id", "")) == skip_handle:
				continue
			var pd := (pport.get("pos", Vector2.ZERO) as Vector2).distance_to(screen_pos)
			# Grab if near the port dot OR anywhere over the pill rect.
			if (pill.get("rect", Rect2()) as Rect2).has_point(screen_pos):
				pd = minf(pd, radius * 0.5)
			if pd < best_dist:
				best_dist = pd
				best = pport
	return best


## True when src and tgt polarities form a valid connection. Resource↔resource
## ports also allow a user override when kinds mismatch but share the same
## fundamental unit of measure (mass/volume/energy/…) — see
## ResourceKinds.connection_allowed.
func _polarity_compatible(src: String, tgt: String,
		src_kind: String = "", tgt_kind: String = "") -> bool:
	if src == "resource" and tgt == "resource":
		return ResourceKinds.connection_allowed(src_kind, tgt_kind)
	if src == tgt:
		return true
	# Series PV / DC strings: panel+ → next panel− (and the reverse drag).
	if (src == "positive" and tgt == "negative") \
			or (src == "negative" and tgt == "positive"):
		return true
	# load ↔ ac (appliance into outlet)
	if src in ["load", "ac"] and tgt in ["load", "ac"]:
		return true
	# smart-battery ↔ DC positive (special controller input)
	if (src == "smart_battery" and tgt == "positive") \
			or (src == "positive" and tgt == "smart_battery"):
		return true
	return false


## True while the current wire-drag snap target is a resource port that only
## connects via the fundamental-unit override (kinds differ, dimension matches) —
## drives the amber "allowed but unusual" feedback instead of green/red.
func _wire_snap_is_kind_override() -> bool:
	if _wire_snap.is_empty() or not _wire_snap_valid or _wire_src_polarity != "resource":
		return false
	var tgt_kind := str(_wire_snap.get("resource_kind", ""))
	return not ResourceKinds.kinds_compatible(_wire_src_resource_kind, tgt_kind)


## Draws the dashed preview wire while a drag is in progress.
func _draw_temp_wire() -> void:
	if not _wire_dragging:
		return

	var col := _wire_color_for_port(_wire_src_polarity, _wire_src_resource_kind)
	var preview_width := 2.5
	if _wire_src_polarity == "resource":
		var stroke := ResourceEdgeVis.stroke_for(
			ResourceKinds.normalize_kind(_wire_src_resource_kind),
			0.0, false, false)
		col = stroke.get("color", col) as Color
		preview_width = float(stroke.get("width", 1.6))
	var snap_kind_override := _wire_snap_is_kind_override()
	if not _wire_snap.is_empty() and not _wire_snap_valid:
		col = C_RED
		preview_width = 2.0
	elif snap_kind_override:
		col = UITheme.C_WARN
		preview_width = 2.0

	var to_pos:  Vector2
	var to_tang_out: Vector2

	if not _wire_snap.is_empty():
		# Outward normal of the snapped port — the preview must curve in the way
		# the committed wire will (see _wire_bezier_controls).
		to_tang_out = _wire_snap.get("tangent", Vector2.RIGHT) as Vector2
		to_pos = _wire_snap.get("pos", Vector2.ZERO) as Vector2
	else:
		to_pos = _wire_cursor_pos
		to_tang_out = (_wire_src_pos - _wire_cursor_pos).normalized()

	var ctrl := _wire_bezier_controls(_wire_src_pos, _wire_src_tangent, to_pos, to_tang_out)
	var c1: Vector2 = ctrl["c1"]
	var c2: Vector2 = ctrl["c2"]

	if _wire_src_polarity == "resource":
		_draw_bezier_stroke(_wire_src_pos, c1, c2, to_pos, 28, col, preview_width)
		if not _wire_snap.is_empty() and _wire_snap_valid:
			ResourceEdgeVis.draw_bezier_flow_cues(
				self, _wire_src_pos, c1, c2, to_pos, col, preview_width, _flow_phase, false)
	else:
		# Dashed preview: draw only even-numbered segments
		var steps := 28
		var prev  := _wire_src_pos
		for i in range(1, steps + 1):
			var t := float(i) / float(steps)
			var p := _wire_src_pos.bezier_interpolate(c1, c2, to_pos, t)
			if i % 2 == 0:
				draw_line(prev, p, Color(col.r, col.g, col.b, 0.75), 2.5)
			prev = p

	# Source port pulse
	var pulse_r := 9.0 * _zoom
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		pulse_r = _port_grab_radius()
	draw_circle(_wire_src_pos, pulse_r, Color(col.r, col.g, col.b, 0.25))

	# Snap-target highlight
	if not _wire_snap.is_empty():
		var snap_pos := _wire_snap.get("pos", Vector2.ZERO) as Vector2
		var ring_col := C_RED
		if _wire_snap_valid:
			ring_col = UITheme.C_WARN if snap_kind_override else C_GREEN
		var snap_r := pulse_r
		draw_circle(snap_pos, snap_r + 1.0, Color(ring_col.r, ring_col.g, ring_col.b, 0.25))
		draw_circle(snap_pos, snap_r, ring_col, false)
		if (not _wire_snap_valid or snap_kind_override) and _wire_src_polarity == "resource":
			var msg := ResourceKinds.mismatch_message(
				_wire_src_resource_kind, str(_wire_snap.get("resource_kind", "")))
			var fnt := ThemeDB.fallback_font
			var msg_col := Color(0.98, 0.45, 0.42, 0.95) if not _wire_snap_valid else Color(0.98, 0.78, 0.35, 0.95)
			draw_string(fnt, snap_pos + Vector2(12.0, -8.0), I18n.t(msg),
				HORIZONTAL_ALIGNMENT_LEFT, -1, 11, msg_col)


# ---------------------------------------------------------------------------
# Wire rendering  (Phase 5)
# ---------------------------------------------------------------------------


## Sum of virtual appliance / ac load + baseline demand (W).
## True when a load item is actively drawing power (on and watts > threshold).
func _is_load_group_item(it: Dictionary) -> bool:
	if str(it.get("type", "")) != "compound":
		return false
	var sp: Dictionary = it.get("specs", {}) as Dictionary
	return str(sp.get("compound_kind", "")) == "load_group"


func _load_group_draw_w(it: Dictionary) -> float:
	if model == null:
		var sp: Dictionary = it.get("specs", {}) as Dictionary
		return float(sp.get("avg_watts", sp.get("max_watts", 0.0)))
	var tree := get_tree()
	if tree == null:
		var sp2: Dictionary = it.get("specs", {}) as Dictionary
		return float(sp2.get("avg_watts", sp2.get("max_watts", 0.0)))
	return GraphAcLoad.sum_load_group_watts(model, it, tree, _find_sim_load_host())


func _find_sim_load_host() -> Node:
	var sgv := get_tree().root.find_child("SystemGraphView", true, false) if get_tree() != null else null
	if sgv == null:
		return null
	return sgv.get_node_or_null("GraphSimLoadHost")


func _load_item_is_active(it: Dictionary) -> bool:
	if it.is_empty():
		return false
	if _is_load_group_item(it):
		if _ac_shed_active:
			return false
		return _load_group_draw_w(it) > WIRE_DEAD_W
	var ty: String = str(it.get("type", ""))
	if _ac_shed_active:
		if ty in ["appliance", "acload", "processor", "acoutlet", "acbreaker"]:
			return false
	# Authority = GraphAcLoad (processors draw only while RUNNING / batch > 0).
	var tree := get_tree()
	if tree != null and model != null:
		return GraphAcLoad.item_draw_watts(model, it, tree, _find_sim_load_host()) > WIRE_DEAD_W
	var sp: Dictionary = it.get("specs", {}) as Dictionary
	if ty == "processor":
		if it.has("batch_active_watts"):
			return float(it.get("batch_active_watts", 0.0)) > WIRE_DEAD_W
		return str(sp.get("node_state", "")) == GraphNodeState.RUNNING
	var st: String = str(sp.get("current_state", "")).to_lower()
	var is_on_v: Variant = it.get("is_on", null)
	if is_on_v != null and not bool(is_on_v):
		return false
	if st == "off":
		return false
	if st == "on":
		var w: float = float(sp.get("avg_watts", sp.get("watts", sp.get("max_watts", 0.0))))
		return w > WIRE_DEAD_W
	var req := str(sp.get("requested_state", "")).to_lower()
	if req == "off":
		return false
	if req == "on":
		var w2: float = float(sp.get("avg_watts", sp.get("watts", sp.get("max_watts", 0.0))))
		return w2 > WIRE_DEAD_W
	return false


func _sum_all_load_w() -> float:
	return _flow_sums().z


## Solar, wind / hydro and load watts for the wire pass, kept like the
## estimates (they walk every item and the AC bus).
func _flow_sums() -> Vector3:
	var now := Time.get_ticks_msec()
	var key := _flow_cache_key()
	if now - _sums_ms <= EST_TTL_MS and key == _sums_key:
		return _sums_cache
	_sums_ms = now
	_sums_key = key
	_sums_cache = Vector3(_solar_array_output_w_now(), _renewable_output_w_now(), _sum_all_load_w_now())
	return _sums_cache


func _sum_all_load_w_now() -> float:
	if model == null:
		return 0.0
	var tree := get_tree()
	if tree == null:
		return 0.0
	return GraphAcLoad.compute_watts(model, tree)


func _is_ac_sink_type(item_type: String) -> bool:
	return item_type in ["appliance", "acload", "processor", "acoutlet", "acbreaker"]


func _refresh_ac_shed_state() -> void:
	var apb := _cached_autoload("/root/AcPowerBus")
	if apb != null and "ac_output_enabled" in apb:
		_ac_shed_active = not bool(apb.ac_output_enabled)
	else:
		_ac_shed_active = false


func _connection_is_ac_power(
		conn: Dictionary,
		sitem: Dictionary,
		titem: Dictionary,
		pol: String) -> bool:
	var rt: String = str(conn.get("resource_type", ""))
	if rt == "power" or rt == "ac":
		return true
	if pol == "ac" or pol == "load":
		return true
	var st: String = str(sitem.get("type", ""))
	var tt: String = str(titem.get("type", ""))
	if st == "controller" and _is_ac_sink_type(tt):
		return true
	if tt == "controller" and _is_ac_sink_type(st):
		return true
	if _is_ac_sink_type(st) or _is_ac_sink_type(tt):
		return pol != "positive" and pol != "negative" and pol != "pvPositive" and pol != "pvNegative"
	return false


## Combined live output (W) of all wind/hydro generator items on the canvas.
func _renewable_output_w() -> float:
	return _flow_sums().y


func _renewable_output_w_now() -> float:
	if model == null:
		return 0.0
	var total := 0.0
	for it: Dictionary in _visible_items():
		var ty: String = it.get("type", "") as String
		if ty != "wind" and ty != "hydro":
			continue
		var sp: Dictionary = it.get("specs", {}) as Dictionary
		total += maxf(0.0, float(sp.get("current_output_kw", 0.0)) * 1000.0)
	return total


## Live PV output in watts — sum every panel / virtual array node.
func _solar_array_output_w() -> float:
	return _flow_sums().x


func _solar_array_output_w_now() -> float:
	if model == null:
		return 0.0
	var total := 0.0
	var found := false
	for it: Dictionary in _visible_items():
		var iid: String = it.get("id", "") as String
		if iid == "virtual_solar_array" or it.get("type", "") == "panel":
			var sp: Dictionary = it.get("specs", {}) as Dictionary
			total += maxf(0.0, float(sp.get("current_output_kw", 0.0)) * 1000.0)
			found = true
	return total if found else 0.0


## Flow estimates only change when the sim stamps telemetry, but the wires
## redraw ~20 times a second for the animation alone. Each estimate (an AC
## wire walks the bus with GraphAcLoad) is kept for EST_TTL_MS, or until the
## graph changes or new telemetry arrives (request_sim_redraw). Measured on
## the Closed Loop Ten world (227 wires): 29 ms of every redraw.
const EST_TTL_MS := 150
var _est_all: Dictionary = {}
var _est_key: Array = []
var _est_ms := -100000
var _sums_cache := Vector3.ZERO     # solar, renewables, load (W)
## GraphAcLoad.delivered_index for this refresh (built on first use).
var _ac_index: Dictionary = {}
var _sums_ms := -100000
var _sums_key: Array = []


func _flow_cache_key() -> Array:
	if model == null:
		return []
	return [model.struct_rev, model.user_rev, _ac_shed_active, active_scope_id]


## Forget every cached estimate and sum (new telemetry, a state change the
## revision counters do not see).
func invalidate_flow_estimates() -> void:
	_est_all.clear()
	_ac_index = {}
	_est_ms = -100000
	_sums_ms = -100000


## Estimated power (W), flow direction, and whether the wire is actively carrying power.
## Returns {watts: float, reverse: bool, active: bool, shed: bool}.
func _estimate_connection_flow(
		conn: Dictionary, solar_w: float, load_w: float) -> Dictionary:
	var cid := str(conn.get("id", ""))
	if model == null or cid == "":
		return _estimate_connection_flow_now(conn, solar_w, load_w)
	var now := Time.get_ticks_msec()
	var key := _flow_cache_key()
	if now - _est_ms > EST_TTL_MS or key != _est_key:
		_est_all.clear()
		_est_ms = now
		_est_key = key
		_ac_index = {}
	var e: Variant = _est_all.get(cid)
	if e == null:
		e = _estimate_connection_flow_now(conn, solar_w, load_w)
		_est_all[cid] = e
	return e as Dictionary


func _estimate_connection_flow_now(
		conn: Dictionary, solar_w: float, load_w: float) -> Dictionary:
	if model == null:
		return {"watts": 80.0, "reverse": false, "active": false, "shed": false}
	var sid: String = conn.get("source_item_id", "") as String
	var tid: String = conn.get("target_item_id", "") as String
	var pol: String = conn.get("polarity", "") as String
	var sitem: Dictionary = model.get_item(sid)
	var titem: Dictionary = model.get_item(tid)
	if sitem.is_empty() or titem.is_empty():
		return {"watts": WIRE_FLOW_FLOOR, "reverse": false, "active": false, "shed": false}
	# A hydro turbine's DC leads (+ / −) carry what it makes, whatever they
	# land on (a processor wired to a controller would otherwise read as an
	# AC load below).
	if pol == "positive" or pol == "negative":
		for gi: Dictionary in [sitem, titem]:
			var gsp0: Dictionary = gi.get("specs", {}) as Dictionary
			if str(gi.get("type", "")) == "processor" and (str(gsp0.get("role", "")) in ["siphon_hydro", "hydro"]
					or not str(gsp0.get("turbine_kind", "")).is_empty()):
				var gw0: float = maxf(0.0, float(gsp0.get("live_power_w", float(gsp0.get("current_output_kw", 0.0)) * 1000.0)))
				return {"watts": maxf(gw0, 5.0), "reverse": gi == titem, "active": gw0 > WIRE_DEAD_W}

	if _ac_shed_active and _connection_is_ac_power(conn, sitem, titem, pol):
		return {"watts": WIRE_FLOW_FLOOR, "reverse": false, "active": false, "shed": true}
	var st: String = sitem.get("type", "") as String
	var tt: String = titem.get("type", "") as String
	var net: float  = solar_w - load_w

	# Shelly Pro 4PM upstream wire: show sum of all metered circuit loads
	if tt == "shelly4pm" and pol == "ac":
		var tsp: Dictionary = titem.get("specs", {}) as Dictionary
		var shelly_total := 0.0
		for ci: int in 4:
			shelly_total += float(tsp.get("c%d_power_w" % ci, 0.0))
		shelly_total = maxf(WIRE_FLOW_FLOOR, shelly_total)
		return {"watts": shelly_total, "reverse": false, "active": shelly_total > WIRE_DEAD_W}

	# Inverter / AC bus → loads: thickness tracks ACTUAL draw (GraphAcLoad),
	# not nameplate watts. Blocked / idle / starved / off → floor + inactive.
	if pol == "ac" or pol == "load" or (st == "controller" and _is_ac_sink_type(tt)) \
			or (tt == "controller" and _is_ac_sink_type(st)):
		var tree := get_tree()
		var actual_w := 0.0
		if tree != null:
			if _ac_index.is_empty():
				_ac_index = GraphAcLoad.delivered_index(model, tree, _find_sim_load_host(), [], false, true)
			actual_w = GraphAcLoad.delivered_watts_indexed(model, _ac_index, conn)
		# Fallback when delivered-side BFS can't see a controller (island / hostless):
		# use the sink item's live draw if one endpoint is a load.
		if actual_w <= WIRE_DEAD_W:
			var load_item: Dictionary = {}
			if _is_ac_sink_type(tt) or _is_load_group_item(titem):
				load_item = titem
			elif _is_ac_sink_type(st) or _is_load_group_item(sitem):
				load_item = sitem
			if not load_item.is_empty():
				if tree != null:
					actual_w = GraphAcLoad.item_draw_watts(
							model, load_item, tree, _find_sim_load_host())
				elif _is_load_group_item(load_item):
					actual_w = _load_group_draw_w(load_item)
				elif load_item.has("batch_active_watts"):
					actual_w = float(load_item.get("batch_active_watts", 0.0))
				elif str((load_item.get("specs", {}) as Dictionary).get("node_state", "")) \
						== GraphNodeState.RUNNING:
					var lsp: Dictionary = load_item.get("specs", {}) as Dictionary
					actual_w = float(lsp.get("avg_watts", lsp.get("watts", 0.0)))
		if actual_w <= WIRE_DEAD_W:
			return {"watts": WIRE_FLOW_FLOOR, "reverse": false, "active": false}
		var reverse_ac: bool = (tt == "controller")
		return {"watts": maxf(WIRE_FLOW_FLOOR, actual_w), "reverse": reverse_ac, "active": true}

	# Wind/hydro generator wires: animate from that generator's own output
	if st == "wind" or st == "hydro" or tt == "wind" or tt == "hydro":
		var gen_item: Dictionary = sitem if (st == "wind" or st == "hydro") else titem
		var gsp: Dictionary = gen_item.get("specs", {}) as Dictionary
		var gw: float = maxf(0.0, float(gsp.get("current_output_kw", 0.0)) * 1000.0)
		return {"watts": maxf(gw, 5.0), "reverse": false, "active": gw > WIRE_DEAD_W}

	# DC-electricity generator wires (fuel processors with a dc_electricity
	# output, e.g. the Woodgas DC Generator): animate from its live
	# fuel-throughput-derived current_output_kw telemetry.
	if (st == "processor" and pol in ["positive", "negative"]) \
			or (tt == "processor" and pol in ["positive", "negative"]):
		var gen_item2: Dictionary = sitem if st == "processor" else titem
		var gsp2: Dictionary = gen_item2.get("specs", {}) as Dictionary
		var has_dc_out := false
		for dc_o: Variant in (gsp2.get("outputs", []) as Array):
			if dc_o is Dictionary and str((dc_o as Dictionary).get("kind", "")) == "dc_electricity":
				has_dc_out = true
				break
		# A hydro turbine's DC leads carry what it makes (`live_power_w`).
		var turbine := str(gsp2.get("role", "")) in ["siphon_hydro", "hydro"] or not str(gsp2.get("turbine_kind", "")).is_empty()
		if has_dc_out or turbine:
			var gw2: float = maxf(0.0, float(gsp2.get("live_power_w",
				float(gsp2.get("current_output_kw", 0.0)) * 1000.0)))
			return {"watts": maxf(gw2, 5.0), "reverse": false, "active": gw2 > WIRE_DEAD_W}

	# PV string → controller: only animate when panels are actually producing
	# AND this wire belongs to a completed circuit.
	if sid == "virtual_solar_array" or tid == "virtual_solar_array" or st == "panel" or tt == "panel":
		var producing: bool = solar_w > WIRE_DEAD_W and dc_circuit_live(
			live_power_hint, sid, tid, sid == "virtual_solar_array" or tid == "virtual_solar_array")
		# Each PV wire carries ITS string's power (the panels linked to it in
		# series), not the site's whole solar output: six parallel wires used
		# to all read "707 W", the controller's total.
		var string_w := -1.0
		if st == "panel" or tt == "panel":
			string_w = _panel_string_w(sid if st == "panel" else tid)
		var w_pv: float = maxf(string_w if string_w >= 0.0 else solar_w, 5.0)
		if w_pv < 20.0:
			w_pv = 5.0 + w_pv * 0.15
		if not producing:
			w_pv = 0.0
		return {"watts": w_pv, "reverse": false, "active": producing,
			"volts": dc_circuit_volts(live_power_hint, sid, tid, true)}

	# Controller ↔ battery (virtual or real StarShade / LinkageLab nodes)
	var bat_ctrl := (_is_battery_type(st) and tt == "controller") \
			or (st == "controller" and _is_battery_type(tt)) \
			or (sid == "virtual_controller" and tid == "virtual_battery") \
			or (sid == "virtual_battery" and tid == "virtual_controller")
	if bat_ctrl:
		# Prefer the real battery flow published by SolarUI (via SystemGraphView)
		# over the |net|*0.95 heuristic.
		var bat_w := hint_battery_w(net)
		var w_b: float  = minf(12000.0, maxf(WIRE_FLOW_FLOOR, absf(bat_w)))
		# Discharge runs battery → controller, charge the other way, whichever
		# end the wire was drawn from.
		var bat_is_src := _is_battery_type(st) or sid == "virtual_battery"
		var rev:  bool  = (bat_w < 0.0) != bat_is_src
		var virtual_pair := sid.begins_with("virtual_") or tid.begins_with("virtual_")
		var active_b: bool = ((w_b > WIRE_DEAD_W * 2.0) or solar_w > WIRE_DEAD_W) \
			and dc_circuit_live(live_power_hint, sid, tid, virtual_pair)
		if not active_b:
			w_b = 0.0
		return {"watts": w_b, "reverse": rev, "active": active_b,
			"volts": dc_circuit_volts(live_power_hint, sid, tid, false)}

	# Resource flow wires — Sankey width from ResourceFlowEngine throughput
	if pol == "resource":
		var kind: String = str(conn.get("resource_type", ""))
		if kind.is_empty():
			kind = _resource_kind_for_port(sid, conn.get("source_handle_id", "") as String)
		kind = ResourceKinds.normalize_kind(kind)
		var flow_rate: float = 0.0
		var active_r: bool = false
		if resource_flow_engine != null and resource_flow_engine.has_method("get_connection_flow"):
			var rf: Dictionary = resource_flow_engine.call(
				"get_connection_flow", str(conn.get("id", ""))) as Dictionary
			flow_rate = float(rf.get("rate", 0.0))
			active_r = bool(rf.get("active", false))
			if kind.is_empty() and rf.has("kind"):
				kind = ResourceKinds.normalize_kind(str(rf.get("kind", "")))
		if flow_rate <= ResourceEdgeVis.FLOW_DEAD_RATE and conn.get("flow_rate") != null:
			flow_rate = float(conn.get("flow_rate", 0.0))
		if not active_r and bool(conn.get("flow_active", false)):
			active_r = true
		return {
			"watts": flow_rate,
			"rate": flow_rate,
			"reverse": false,
			"active": active_r,
			"is_resource": true,
			"resource_kind": kind,
		}

	# Other DC: carry same net magnitude as a hint, consider active if net > threshold
	var w2: float = minf(8000.0, maxf(40.0, 0.5 * (solar_w + load_w) + 50.0))
	return {"watts": w2, "reverse": false, "active": (solar_w + load_w) > WIRE_DEAD_W * 4.0}


## Live watts of the series string a panel belongs to (panels joined panel to
## panel), cached per draw. -1 when the panel has no live output reading.
var _string_w_cache: Dictionary = {}

func _panel_string_w(panel_id: String) -> float:
	if _string_w_cache.has(panel_id):
		return float(_string_w_cache[panel_id])
	if model == null:
		return -1.0
	var seen := {panel_id: true}
	var queue: Array = [panel_id]
	var total := 0.0
	var any := false
	while not queue.is_empty():
		var pid := str(queue.pop_back())
		var it := model.get_item(pid)
		var sp: Dictionary = it.get("specs", {}) as Dictionary
		if sp.has("current_output_kw"):
			any = true
			total += maxf(0.0, float(sp.get("current_output_kw", 0.0)) * 1000.0)
		for c in model.connections:
			var cd: Dictionary = c
			var other := ""
			if str(cd.get("source_item_id", "")) == pid:
				other = str(cd.get("target_item_id", ""))
			elif str(cd.get("target_item_id", "")) == pid:
				other = str(cd.get("source_item_id", ""))
			if other.is_empty() or seen.has(other):
				continue
			if str(model.get_item(other).get("type", "")) != "panel":
				continue
			seen[other] = true
			queue.append(other)
	var w := total if any else -1.0
	for k in seen:
		_string_w_cache[k] = w
	return w


## Set the hovered node for the path highlight ("" clears). Upstream = follow
## wires against the flow (into a card's top inputs), downstream = with it;
## same-edge wires (a series string, a battery bank) count both ways so the
## whole string lights with any of its panels.
func set_path_focus(item_id: String) -> void:
	if not path_highlight or view_mode != GraphSiteLayout.VIEW_FREEFORM:
		item_id = ""
	if item_id == _path_focus_src:
		return
	_path_focus_src = item_id
	_path_items = {}
	_path_conns = {}
	if item_id.is_empty() or model == null:
		queue_redraw()
		return
	var fwd := {}
	var back := {}
	for c in _compute_visible_connections():
		var cd: Dictionary = c
		var a := str(cd.get("source_item_id", ""))
		var b := str(cd.get("target_item_id", ""))
		var cid := str(cd.get("id", ""))
		var dir := GraphForceLayout.edge_direction(
			_handle_ry(model.get_item(a), str(cd.get("source_handle_id", ""))),
			_handle_ry(model.get_item(b), str(cd.get("target_handle_id", ""))))
		var pairs: Array = []
		if dir > 0:
			pairs = [[a, b]]
		elif dir < 0:
			pairs = [[b, a]]
		else:
			pairs = [[a, b], [b, a]]
		for pr in pairs:
			if not fwd.has(pr[0]):
				fwd[pr[0]] = []
			(fwd[pr[0]] as Array).append([pr[1], cid])
			if not back.has(pr[1]):
				back[pr[1]] = []
			(back[pr[1]] as Array).append([pr[0], cid])
	for graph in [fwd, back]:
		var stack: Array = [item_id]
		var seen := {item_id: true}
		while not stack.is_empty():
			var cur := str(stack.pop_back())
			_path_items[cur] = true
			for step in (graph.get(cur, []) as Array):
				_path_conns[str(step[1])] = true
				var nxt := str(step[0])
				if not seen.has(nxt):
					seen[nxt] = true
					stack.append(nxt)
	queue_redraw()


func _handle_ry(item: Dictionary, handle_id: String) -> float:
	if item.is_empty():
		return NAN
	for h in _resolved_handles(item):
		var hd: Dictionary = h
		if str(hd.get("id", "")) == handle_id:
			if hd.has("ry"):
				return float(hd["ry"])
			if hd.has("angle_rad"):
				return 0.5 + 0.5 * sin(float(hd["angle_rad"]))
	return NAN


func _processor_is_active(item: Dictionary) -> bool:
	return _load_item_is_active(item)


func _wire_glow_scale_from_watts(watts: float) -> float:
	var t: float  = clampf(watts / WIRE_GLOW_W_REF, 0.0, 1.2)
	# Slight log curve for wide dynamic range
	var s: float  = pow(t, 0.65) as float
	return lerpf(WIRE_GLOW_MIN, WIRE_GLOW_MAX, s)


func _draw_connections() -> void:
	if model == null:
		return
	var center  := size * 0.5
	# Generation feeding the DC bus: solar array plus wind/hydro items.
	PerfSpan.begin("gv_w_sums")
	var solar_w: float  = _solar_array_output_w() + _renewable_output_w()
	var load_w: float   = _sum_all_load_w()
	var visible := _visible_connections()
	PerfSpan.end("gv_w_sums")
	_wire_lod_simplify = visible.size() > WIRE_LOD_HIGH_COUNT \
			or _zoom < WIRE_LOD_ZOOM_CUTOFF \
			or _zoom > WIRE_LOD_ZOOM_HIGH \
			or (view_mode == GraphSiteLayout.VIEW_ELEVATION and visible.size() > 24) \
			or _high_speed_lod
	PerfSpan.begin("gv_w_bundle")
	var bkey := _bundle_cache_key(visible)
	if bkey != _bundle_key:
		_bundle_plan = _build_bundle_plan(visible, center)
		_bundle_key = bkey
	PerfSpan.end("gv_w_bundle")
	_flowing_drawn = false
	PerfSpan.begin("gv_w_prep")
	_prepare_flow_values(visible, solar_w, load_w)
	PerfSpan.end("gv_w_prep")
	PerfSpan.begin("gv_w_trunk")
	var trunked := _plan_trunks(visible, center, solar_w, load_w)
	PerfSpan.end("gv_w_trunk")
	PerfSpan.begin("gv_w_render")
	for conn: Dictionary in visible:
		if trunked.has(str(conn.get("id", ""))):
			continue
		_render_connection(conn, center, solar_w, load_w)
	PerfSpan.end("gv_w_render")
	_draw_trunks()


## The bundle plan only depends on where the wires' ends are on screen: the
## view, the graph and the cards' positions (a drag or a live layout moves
## cards without a revision, so their positions are summed in). A redraw
## for the animation alone keeps the plan (5 ms on 227 wires).
var _bundle_key: Array = []
var _geom_key: Array = []


func _bundle_cache_key(visible: Array) -> Array:
	return _geom_key + [visible.size(), wire_bundling]


## Where every card is on screen: the view, the scope, the graph's revisions
## and a sum of the cards' positions and sizes (a drag or a live layout moves
## cards without a revision).
func _geometry_cache_key() -> Array:
	var ps := 0.0
	for it: Dictionary in _cached_visible_items:
		ps += float(it.get("x", 0.0)) * 1.618 + float(it.get("y", 0.0)) * 2.414 \
			+ float(it.get("width", 0.0)) * 0.7 + float(it.get("height", 0.0)) * 0.3 \
			+ (0.5 if bool(it.get("collapsed", false)) else 0.0)
	return [_zoom, _pan, size, ps, _cached_visible_items.size(), view_mode, active_scope_id,
		model.struct_rev if model != null else -1, model.user_rev if model != null else -1,
		_v3_on(), soi_live_preview, Time.get_ticks_msec() / 1000]


## Festival trunks (Phase 5, V2 canvas): wires the canvas draws as one
## trunk instead of one by one. {conn id: true}; the base draws every wire.
func _plan_trunks(_visible: Array, _center: Vector2, _solar_w: float, _load_w: float) -> Dictionary:
	return {}


func _draw_trunks() -> void:
	pass


## Ribbon wires (GraphFlowStyle, anything but Classic) — freeform and the
## Flows lens. The map lenses keep their own conduit drawing.
func _ribbons_on() -> bool:
	if GraphFlowStyle.is_classic(flow_style):
		return false
	return view_mode == GraphSiteLayout.VIEW_FREEFORM or view_mode == GraphSiteLayout.VIEW_FLOWS


## One pass over the visible wires before any is drawn: each wire's flow
## estimate (cached for the draw), its displayed value after the style's
## averaging, and per resource the biggest flow on screen, eased into the
## reference the Sankey widths measure against.
func _prepare_flow_values(visible: Array, solar_w: float, load_w: float) -> void:
	_flow_est_cache.clear()
	_ribbon_w_cache.clear()
	_flow_legend_rows.clear()
	_flow_look = GraphFlowStyle.look(flow_style)
	if _ribbon_geo.size() > maxi(visible.size() * 3, 300):
		_ribbon_geo.clear()
	var now_ms := Time.get_ticks_msec()
	var dt_s := clampf(float(now_ms - _flow_last_draw_ms) / 1000.0, 0.0, 1.0) \
			if _flow_last_draw_ms > 0 else 1.0
	_flow_last_draw_ms = now_ms
	var dt_h := _flow_sim_dt_h
	_flow_sim_dt_h = 0.0
	if not _ribbons_on():
		return
	var tau := float(flow_style.get("smoothing_h", 0.0))
	var maxes := {}
	var seen := {}
	for conn: Dictionary in visible:
		var cid := str(conn.get("id", ""))
		var est := _estimate_connection_flow(conn, solar_w, load_w)
		var fv := _flow_value_of(conn, est)
		var key := str(fv["key"])
		var raw := float(fv["value"])
		var disp := raw
		if tau > 0.0:
			disp = GraphFlowStyle.ease_rate(float(_flow_smooth.get(cid, NAN)), raw, dt_h, tau)
			if disp < 1e-6:
				disp = 0.0
		_flow_smooth[cid] = disp
		seen[cid] = true
		est["_flow_key"] = key
		est["_flow_value"] = disp
		est["_flow_resource"] = bool(fv["resource"])
		est["_flow_kind"] = str(fv["kind"])
		_flow_est_cache[cid] = est
		if disp > 0.0:
			maxes[key] = maxf(float(maxes.get(key, 0.0)), disp)
	# Forget wires that left the view (their averages restart when back).
	if _flow_smooth.size() > visible.size() * 2 + 32:
		for k in _flow_smooth.keys():
			if not seen.has(k):
				_flow_smooth.erase(k)
	var by_kind := str(flow_style.get("ref", GraphFlowStyle.REF_SCREEN)) == GraphFlowStyle.REF_KIND
	for key in maxes:
		var ref := 0.0
		if by_kind:
			ref = _flow_kind_ref(str(key))
		else:
			ref = GraphFlowStyle.ease_ref(float(_flow_refs.get(key, 0.0)), float(maxes[key]), dt_s)
		_flow_refs[key] = ref
		_flow_legend_rows[key] = {"ref": ref}
	if not by_kind and dt_s > 0.0:
		# Resources no longer flowing on screen let their reference decay, so
		# coming back later does not start from a stale peak.
		for key in _flow_refs.keys():
			if not maxes.has(key):
				_flow_refs[key] = float(_flow_refs[key]) * exp(-dt_s * 0.3)


## A wire's scale key, the value its width is measured by (0 when nothing
## moves), and whether that value is a resource rate or watts.
func _flow_value_of(conn: Dictionary, est: Dictionary, ignore_lens: bool = false) -> Dictionary:
	var is_res := bool(est.get("is_resource", false)) or str(conn.get("polarity", "")) == "resource"
	var kind := ResourceKinds.normalize_kind(str(est.get("resource_kind", conn.get("resource_type", "")))) \
			if is_res else ""
	var active := bool(est.get("active", false)) and not bool(est.get("shed", false)) \
			and not bool(conn.get("severed", false)) and not bool(conn.get("reverse_polarity", false))
	if element_lens_on() and not ignore_lens:
		var flux := ElementLens.amount_of(kind, float(est.get("rate", 0.0)), element_lens) \
				if is_res else 0.0
		return {"key": "element:" + element_lens, "value": flux if flux > 0.0 else 0.0,
			"resource": true, "kind": kind}
	var v := 0.0
	if active:
		v = float(est.get("rate", est.get("watts", 0.0))) if is_res else float(est.get("watts", 0.0))
		if is_res and v <= ResourceEdgeVis.FLOW_DEAD_RATE:
			v = 0.0
		if not is_res and v <= WIRE_DEAD_W:
			v = 0.0
	return {"key": GraphFlowStyle.scale_key(is_res, kind), "value": maxf(v, 0.0),
		"resource": is_res, "kind": kind}


## The fixed reference for the "fixed per resource" scale.
func _flow_kind_ref(key: String) -> float:
	if key == "electricity":
		return WIRE_GLOW_W_REF
	if key.begins_with("element:"):
		return maxf(element_flux_max, 1e-6)
	return ResourceKinds.flow_ref_rate(key)


## A visible wire's estimate: the cached one from this draw's pre-pass, else
## computed now.
func _flow_est_for(conn: Dictionary, solar_w: float, load_w: float) -> Dictionary:
	var cid := str(conn.get("id", ""))
	if _flow_est_cache.has(cid):
		return _flow_est_cache[cid] as Dictionary
	return _estimate_connection_flow(conn, solar_w, load_w)


## The ribbon width of a wire in screen px under the graph's flow style.
func _ribbon_width(conn: Dictionary, est: Dictionary, is_sel: bool) -> float:
	var key := str(est.get("_flow_key", "electricity"))
	var v := float(est.get("_flow_value", 0.0))
	var ref := float(_flow_refs.get(key, v))
	var w := GraphFlowStyle.width_px(flow_style, v, ref, v > 0.0, _zoom,
		GraphFlowStyle.wire_override(conn))
	var c_thick := float(conn.get("thickness_override", 0.0))
	if c_thick > 0.1:
		w = maxf(w, c_thick * _zoom)
	if is_sel:
		w += 2.0
	return w


## The polyline a wire is drawn along, in its own style.
func _wire_polyline(style: String, src_pos: Vector2, src_t: Vector2, tgt_pos: Vector2,
		tgt_t: Vector2, wps: Array, curve_t: float, conn: Dictionary) -> PackedVector2Array:
	if style == "metro":
		return _metro_polyline([src_pos] + wps + [tgt_pos], [src_t, tgt_t], conn)
	if style == "orthogonal":
		var poly := _build_orthogonal_polyline([src_pos] + wps + [tgt_pos], [src_t, tgt_t])
		var radius_px := float(conn.get("_draw_corner_px",
				_conn_corner_radius_graph(conn) * _zoom))
		return _round_polyline_corners(poly, maxf(6.0, radius_px))
	if wps.is_empty():
		var bc := _wire_bezier_controls(src_pos, src_t, tgt_pos, tgt_t, curve_t)
		var approx := src_pos.distance_to(bc["c1"]) + (bc["c1"] as Vector2).distance_to(bc["c2"]) \
				+ (bc["c2"] as Vector2).distance_to(tgt_pos)
		return _bezier_points(src_pos, bc["c1"], bc["c2"], tgt_pos, _adaptive_segments(approx, 40, 10))
	var pts := [src_pos] + wps + [tgt_pos]
	var n := clampi(16 * (pts.size() - 1), 16, 96)
	var out := PackedVector2Array()
	for i in n + 1:
		out.append(_sample_wire_path(pts, [src_t, tgt_t], float(i) / float(n), curve_t))
	return out


## The Sankey scale bar (top-left of the canvas): per resource on screen, a
## short ribbon as wide as a round value would be, labelled with that value.
## Each resource keeps its own scale, so each gets its own bar.
const FLOW_LEGEND_MAX_ROWS := 7

## `origin` = top-left, or (x, -bottom) to anchor the box's bottom edge;
## `mult` scales the widths (the Flows lens draws a little bolder).
func _draw_flow_scale_legend(origin: Vector2 = Vector2(12.0, 12.0), mult: float = 1.0) -> void:
	if not _ribbons_on() or not bool(flow_style.get("legend", true)) or _flow_legend_rows.is_empty():
		return
	var keys: Array = _flow_legend_rows.keys()
	keys.sort_custom(func(a, b) -> bool:
		if str(a) == "electricity":
			return true
		if str(b) == "electricity":
			return false
		return str(a) < str(b))
	var fnt := UITheme.font("medium", true)
	var fs := 12
	var rows: Array = []
	for k in keys.slice(0, FLOW_LEGEND_MAX_ROWS):
		var key := str(k)
		var ref := float((_flow_legend_rows[key] as Dictionary).get("ref", 0.0))
		if ref <= 0.0:
			continue
		var tick: Array = GraphFlowStyle.legend_tick(ref)
		var tv := float(tick[0])
		var w := GraphFlowStyle.width_px(flow_style, tv, ref, true, _zoom) * mult
		var col := Color(0.98, 0.74, 0.26)
		var name := "Electricity"
		var val := UiText.num(tv, "W")
		if key.begins_with("element:"):
			col = ElementLens.color(element_lens)
			name = ElementLens.label(element_lens)
			val = ElementLens.fmt_rate(tv, element_lens)
		elif key != "electricity":
			col = ResourceKinds.wire_color(key)
			name = ResourceKinds.display_name(key)
			val = "%s/h" % UiText.num(tv, ResourceKinds.default_unit(key))
		rows.append({"w": minf(w, 60.0), "col": col, "name": name, "val": val})
	if rows.is_empty():
		return
	var bar_len := 46.0
	var name_w := 0.0
	var val_w := 0.0
	var row_h := 0.0
	for r: Dictionary in rows:
		name_w = maxf(name_w, fnt.get_string_size(str(r["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
		val_w = maxf(val_w, fnt.get_string_size(str(r["val"]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	for r: Dictionary in rows:
		r["h"] = maxf(18.0, float(r["w"]) + 6.0)
		row_h += float(r["h"])
	var pad := 9.0
	var box_sz := Vector2(pad * 2.0 + bar_len + 10.0 + val_w + 10.0 + name_w, pad * 2.0 + row_h + 16.0)
	var box := Rect2(origin if origin.y >= 0.0 else Vector2(origin.x, -origin.y - box_sz.y), box_sz)
	GraphFastDraw.rrect(self, box, 8.0, Color(0.04, 0.06, 0.10, 0.82))
	draw_string(UITheme.font("semibold"), box.position + Vector2(pad, pad + 10.0),
		I18n.f("Flow width · {flow_style}", {"flow_style": GraphFlowStyle.label_of(flow_style)}), HORIZONTAL_ALIGNMENT_LEFT, -1, 11,
		Color(0.70, 0.76, 0.84))
	var y := box.position.y + pad + 16.0
	for r: Dictionary in rows:
		var h := float(r["h"])
		var cy := y + h * 0.5
		var x0 := box.position.x + pad
		var col: Color = r["col"]
		GraphFlowRibbons.draw(get_canvas_item(),
			PackedVector2Array([Vector2(x0, cy), Vector2(x0 + bar_len, cy)]),
			{"width": float(r["w"]), "color": col, "active": true, "anim": GraphFlowStyle.ANIM_NONE,
			"glow": 0.0})
		draw_string(fnt, Vector2(x0 + bar_len + 10.0, cy + fs * 0.36), str(r["val"]),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.94, 0.95, 0.97))
		draw_string(fnt, Vector2(x0 + bar_len + 20.0 + val_w, cy + fs * 0.36), str(r["name"]),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(col.r, col.g, col.b, 0.9))
		y += h


# ---------------------------------------------------------------------------
# The Flows lens (GraphFlowLens over LoopSankeyLayout)
# ---------------------------------------------------------------------------

## What every wire of the whole graph carries right now, in its own unit:
## {conn id: {key, value}} (the view records this into FlowHistory).
func flow_values_now() -> Dictionary:
	var out := {}
	if model == null:
		return out
	var solar_w: float = _solar_array_output_w() + _renewable_output_w()
	var load_w: float = _sum_all_load_w()
	for conn: Dictionary in model.connections:
		var est := _estimate_connection_flow(conn, solar_w, load_w)
		var fv := _flow_value_of(conn, est, true)
		if float(fv["value"]) > 0.0:
			out[str(conn.get("id", ""))] = {"key": str(fv["key"]), "value": float(fv["value"])}
	return out


## The Flows lens draws its ribbons this much bolder than the freeform wires.
const FLOWS_THICK_MULT := 1.4

## A display name for a node.
func _flow_node_name(item: Dictionary) -> String:
	var sp: Dictionary = item.get("specs", {}) as Dictionary
	var n := str(sp.get("name", item.get("name", "")))
	if n.is_empty():
		n = _type_title(str(item.get("type", "")), sp).capitalize()
	return n


## What one resource is called and how its amounts read, for the lens.
func _flow_key_name(key: String) -> String:
	if key == "electricity":
		return "Electricity"
	if key.begins_with("element:"):
		return ElementLens.label(element_lens)
	return ResourceKinds.display_name(key)


func _flow_key_color(key: String) -> Color:
	if key == "electricity":
		return Color(0.98, 0.74, 0.26)
	if key.begins_with("element:"):
		return ElementLens.color(element_lens)
	if key.is_empty():
		return UITheme.C_PRIMARY
	return ResourceKinds.wire_color(key)


func _flow_fmt(key: String, v: float) -> String:
	if key == "electricity":
		return UiText.num(v, "W")
	if key.begins_with("element:"):
		return ElementLens.fmt_rate(v, element_lens)
	return "%s/h" % UiText.num(v, ResourceKinds.default_unit(key))


## Is this node a store (tank, battery)? Its imbalance is a store filling
## or emptying, not something made or used.
func _flow_is_store(item: Dictionary) -> bool:
	var t := str(item.get("type", ""))
	return t == "resource" or _is_battery_type(t)


## The lens input for the current scope: nodes, flow edges (each in its own
## resource), the boundary flows (what a node makes / uses / stores, read
## off its imbalance per resource) and a signature that only moves when the
## topology or a flow changes by ~25 %.
func _flows_input() -> Array:
	var wire := wire_style_override if not wire_style_override.is_empty() else "bezier"
	var ckey := "%d|%d|%s|%s|%s|%s|%s|%s" % [model.struct_rev if model != null else 0,
		model.user_rev if model != null else 0, active_scope_id, flows_channel, flows_window,
		flows_shape, wire, str(flow_style.hash())]
	var now_ms := Time.get_ticks_msec()
	if not _flows_inp.is_empty() and ckey == _flows_inp_key and now_ms - _flows_inp_ms < FLOWS_INPUT_MS:
		return _flows_inp
	PerfSpan.begin("gv_flows_input")
	_flows_inp = _flows_input_build(wire)
	PerfSpan.end("gv_flows_input")
	_flows_inp_key = ckey
	_flows_inp_ms = now_ms
	return _flows_inp


func _flows_input_build(wire: String) -> Array:
	var items: Array = _compute_visible_items()
	var conns: Array = _compute_visible_connections()
	var solar_w: float = _solar_array_output_w() + _renewable_output_w()
	var load_w: float = _sum_all_load_w()
	var hist: Dictionary = {}
	var use_hist := flows_window != "now" and flow_history != null and not is_nan(flow_now_abs_h)
	if use_hist:
		var span := 24.0 if flows_window == "24h" else 168.0
		hist = flow_history.window(flow_now_abs_h - span, flow_now_abs_h)
	var by_id := {}
	for it0: Dictionary in items:
		by_id[str(it0.get("id", ""))] = it0
	var edges: Array = []
	var keys := {}
	var in_by := {}
	var out_by := {}
	var touched := {}
	var sig_parts: PackedStringArray = []
	var topo_parts: PackedStringArray = []
	# A DC pair (+ and −) carries ONE flow: the second wire between the same
	# two things joins the first edge instead of doubling it.
	var edge_of_pair := {}
	# What each converter gives out on its AC wires (its display number).
	var ac_out := {}
	var ac_wired := {}
	for conn: Dictionary in conns:
		var pol := str(conn.get("polarity", ""))
		if pol in ["ac", "load", "ac_240"]:
			for side in ["source_item_id", "target_item_id"]:
				var sid := str(conn.get(side, ""))
				if str((by_id.get(sid, {}) as Dictionary).get("type", "")) == "controller":
					ac_wired[sid] = true
	for conn: Dictionary in conns:
		var cid := str(conn.get("id", ""))
		var est := _estimate_connection_flow(conn, solar_w, load_w)
		var fv := _flow_value_of(conn, est)
		var key := str(fv["key"])
		var v := float(fv["value"])
		if use_hist:
			v = float((hist.get(cid, {}) as Dictionary).get("mean", 0.0))
			key = str((hist.get(cid, {}) as Dictionary).get("key", key))
		if v <= 0.0:
			continue
		keys[key] = true
		if flows_channel != "" and key != flows_channel:
			continue
		var a := str(conn.get("source_item_id", ""))
		var b := str(conn.get("target_item_id", ""))
		if bool(est.get("reverse", false)):
			var t := a
			a = b
			b = t
		if not bool(fv.get("resource", false)):
			var pk := "%s|%s|%s" % [a if a < b else b, b if a < b else a, key]
			if edge_of_pair.has(pk):
				((edges[int(edge_of_pair[pk])] as Dictionary)["conn_ids"] as Array).append(cid)
				continue
			edge_of_pair[pk] = edges.size()
		var pol2 := str(conn.get("polarity", ""))
		if pol2 in ["ac", "load", "ac_240"]:
			for end in [a, b]:
				if ac_wired.has(end):
					ac_out[end] = float(ac_out.get(end, 0.0)) + v
		edges.append({"id": cid, "a": a, "b": b, "key": key, "value": v, "conn_ids": [cid]})
		touched[a] = true
		touched[b] = true
		var ka := "%s|%s" % [a, key]
		var kb := "%s|%s" % [b, key]
		out_by[ka] = float(out_by.get(ka, 0.0)) + v
		in_by[kb] = float(in_by.get(kb, 0.0)) + v
		# WHAT flows (the topology) and, coarsely, HOW MUCH: the lens lays
		# itself out again soon after the first changes and rarely for the second.
		topo_parts.append("%s:%s:%s>%s" % [cid, key, a, b])
		sig_parts.append("%s:%d" % [cid, int(round(log(v) / log(1.6)))])
	var nodes: Array = []
	var idle: Array = []
	var labels := {}
	var types := {}
	var visuals := {}
	var info := {}
	for it: Dictionary in items:
		var iid := str(it.get("id", ""))
		if iid.is_empty():
			continue
		var it_type := str(it.get("type", ""))
		var it_sp: Dictionary = it.get("specs", {}) as Dictionary
		if it_type == "resource":
			visuals[iid] = {"kind": "store", "level": clampf(float(it_sp.get("level", 0.0)), 0.0, 1.0),
				"color": ResourceKinds.wire_color(str(it_sp.get("resource_kind", "water")))}
		elif _is_battery_type(it_type):
			var soc := clampf(float(it_sp.get("soc", 0.5)), 0.0, 1.0)
			visuals[iid] = {"kind": "battery", "level": soc,
				"color": GraphTheme.WARN if soc <= 0.2 else GraphTheme.OK}
		labels[iid] = _flow_node_name(it)
		types[iid] = _type_title(it_type, it_sp).capitalize()
		if not touched.has(iid):
			idle.append(iid)
			continue
		var nd := {"id": iid, "label": labels[iid]}
		var tier := _flows_tier(it)
		if tier >= 0:
			nd["tier"] = tier
		var inf := {}
		if flows_is_array(it):
			var asz := _flows_array_size(it)
			nd["w"] = asz.x
			nd["h"] = asz.y
			inf["media"] = "array"
			topo_parts.append("%s=%dx%d" % [iid, int(asz.x), int(asz.y)])
		elif it_type == "panel":
			# One panel: drawn as a module (its model seen side-on is a sliver).
			nd["w"] = FLOWS_ICON_W
			nd["h"] = FLOWS_ICON_H
			inf["media"] = "panel"
			topo_parts.append("%s=panel" % iid)
		elif not visuals.has(iid) and not str(_flows_model_of(it)[0]).is_empty():
			nd["w"] = FLOWS_ICON_W
			nd["h"] = FLOWS_ICON_H
			topo_parts.append("%s=pic" % iid)
		inf["value"] = _flows_value_text(it, iid, in_by, out_by, ac_out, ac_wired)
		info[iid] = inf
		nodes.append(nd)
	# Boundaries: per node and resource, what does not balance.
	var bin: Array = []
	var bout: Array = []
	var seen := {}
	for k in in_by.keys() + out_by.keys():
		if seen.has(k):
			continue
		seen[k] = true
		var parts := str(k).split("|")
		if parts.size() < 2 or not by_id.has(parts[0]):
			continue
		var nid := parts[0]
		var key2 := parts[1]
		var d := float(out_by.get(k, 0.0)) - float(in_by.get(k, 0.0))
		var scale := maxf(float(out_by.get(k, 0.0)), float(in_by.get(k, 0.0)))
		if absf(d) <= scale * 0.02:
			continue
		var bit: Dictionary = by_id[nid]
		var bt := str(bit.get("type", ""))
		var store := _flow_is_store(bit)
		var battery := _is_battery_type(bt)
		if d > 0.0:
			# Where it comes from: the sun, the wind, falling water; a store's
			# own stock is not drawn (its card says it is giving).
			var src := _flows_source_word(bit)
			var bd := {"node": nid, "key": key2, "value": d, "label": src if src != "" else "made"}
			if src == "sunlight":
				bd["sun"] = true
			if store:
				bd["label"] = "from its charge" if battery else "from its stock"
				bd["hide"] = true
			elif bt == "controller":
				bd["label"] = "from other sources"
			bin.append(bd)
		else:
			var bd2 := {"node": nid, "key": key2, "value": -d, "label": "used"}
			if store:
				bd2["label"] = "into its charge" if battery else "into its stock"
				bd2["hide"] = true
			elif bt == "controller":
				bd2["label"] = "losses"
			bout.append(bd2)
	sig_parts.sort()
	topo_parts.sort()
	var topo := "%s|%s|%s|%s|%s|%s|%d|%d|%d|%d" % [active_scope_id, flows_channel, flows_window,
		flows_shape, wire, ",".join(topo_parts), int(round(float(flow_style.get("thickness", 22.0)))),
		int(round(float(flow_style.get("lens_gap", 74.0)))), int(round(float(flow_style.get("lens_node_w", 170.0)))),
		int(round(float(flow_style.get("lens_return_gap", 46.0))))]
	var sig := topo + "#" + ",".join(sig_parts)
	var kl: Array = keys.keys()
	kl.sort_custom(func(x, y) -> bool:
		if str(x) == "electricity":
			return true
		if str(y) == "electricity":
			return false
		return str(x) < str(y))
	return [sig, {"nodes": nodes, "edges": edges, "bin": bin, "bout": bout, "idle": idle,
		"labels": labels, "types": types, "keys": kl, "topo": topo, "visuals": visuals, "info": info,
		"opts": {"style": flow_style, "thickness": float(flow_style.get("thickness", 22.0)) * FLOWS_THICK_MULT,
			"wire": wire, "ring_gap": float(flow_style.get("lens_return_gap", 46.0)) * 0.44,
			"layer_gap": float(flow_style.get("lens_gap", 74.0)), "node_h": FLOWS_NODE_H,
			"min_node_w": float(flow_style.get("lens_node_w", 170.0)),
			"return_gap": float(flow_style.get("lens_return_gap", 46.0))}}]


const FLOWS_NODE_H := 48.0
const FLOWS_ICON_H := 68.0
const FLOWS_ICON_W := 236.0


## The Flows lens's reading order (LoopSankeyLayout tiers): what makes
## electricity on top, the converters (controllers, inverters) under it, the
## batteries under those. -1 = no rule.
func _flows_tier(it: Dictionary) -> int:
	var t := str(it.get("type", ""))
	var sp: Dictionary = it.get("specs", {}) as Dictionary
	if _is_generator_type(t) or flows_is_array(it):
		return 0
	if t == "processor" and (str(sp.get("role", "")) in ["siphon_hydro", "hydro"]
			or not str(sp.get("turbine_kind", "")).is_empty()):
		return 0
	if t == "controller":
		return 1
	if _is_battery_type(t) or (t == "compound" and _compound_displays_as_battery(sp)):
		return 2
	return -1


## What a source takes its flow from, in words ("" = it simply makes it).
func _flows_source_word(it: Dictionary) -> String:
	var t := str(it.get("type", ""))
	var sp: Dictionary = it.get("specs", {}) as Dictionary
	if t == "panel" or flows_is_array(it):
		return "sunlight"
	if t == "pbi" and str(sp.get("pbi_kind", sp.get("resource_kind", ""))).contains("sun"):
		return "sunlight"
	if t == "wind":
		return "wind"
	if t == "hydro" or (t == "processor" and (str(sp.get("role", "")) in ["siphon_hydro", "hydro"]
			or not str(sp.get("turbine_kind", "")).is_empty())):
		return "falling water"
	return ""


## The number a Flows lens card shows: what the node is doing right now.
## A controller with AC wired shows its AC output (its DC charging is the
## battery's to show).
func _flows_value_text(it: Dictionary, iid: String, in_by: Dictionary, out_by: Dictionary,
		ac_out: Dictionary, ac_wired: Dictionary) -> String:
	var t := str(it.get("type", ""))
	var kk := ""
	for kx in ["electricity"] + in_by.keys().map(func(x): return str(x).get_slice("|", 1)) \
			+ out_by.keys().map(func(x): return str(x).get_slice("|", 1)):
		if in_by.has("%s|%s" % [iid, kx]) or out_by.has("%s|%s" % [iid, kx]):
			kk = str(kx)
			break
	var vi := float(in_by.get("%s|%s" % [iid, kk], 0.0))
	var vo := float(out_by.get("%s|%s" % [iid, kk], 0.0))
	if t == "controller" and ac_wired.has(iid):
		return I18n.f("AC out {iid}", {"iid": _flow_fmt("electricity", float(ac_out.get(iid, 0.0)))})
	if _is_battery_type(t) or (t == "compound" and _compound_displays_as_battery(it.get("specs", {}) as Dictionary)):
		if vi > vo + 1.0:
			return I18n.f("charging {vo}", {"vo": _flow_fmt(kk, vi - vo)})
		if vo > vi + 1.0:
			return I18n.f("giving {vi}", {"vi": _flow_fmt(kk, vo - vi)})
		return "holding"
	if t == "resource":
		if vi > vo:
			return I18n.f("filling {vo}", {"vo": _flow_fmt(kk, vi - vo)})
		if vo > vi:
			return I18n.f("emptying {vi}", {"vi": _flow_fmt(kk, vo - vi)})
		return "steady"
	if _flows_tier(it) == 0 or vi <= 0.0:
		return I18n.f("making {vo}", {"vo": _flow_fmt(kk, vo)}) if vo > 0.0 else ""
	if vo <= 0.0 or t in ["appliance", "acload"] or _is_load_group_item(it):
		return I18n.f("using {vi}", {"vi": _flow_fmt(kk, vi)})
	return I18n.f("{vi} in · {vo} out", {"vi": _flow_fmt(kk, vi), "vo": _flow_fmt(kk, vo)})


func _draw_flows_lens() -> void:
	_draw_cache_active = true
	_cached_visible_items = _compute_visible_items()
	_cached_visible_connections = _compute_visible_connections()
	_flow_lens.channel = flows_channel
	_flow_lens.window = flows_window
	_flow_lens.set_shape(flows_shape)
	var fill := Color(C_CANVAS_BG.r, C_CANVAS_BG.g, C_CANVAS_BG.b, C_CANVAS_BG.a * canvas_bg_alpha)
	draw_rect(Rect2(Vector2.ZERO, size), fill)
	_draw_dot_grid()
	var inp := _flows_input()
	_flow_lens.set_input(str(inp[0]), inp[1])
	if not _flow_lens.has_layout() or (_flow_lens.cur.get("nodes", {}) as Dictionary).is_empty():
		var f := UITheme.font("semibold")
		var msg := "Nothing is flowing in this scope right now." if flows_window == "now" \
			else "Nothing flowed in this window."
		draw_string(f, size * 0.5 - Vector2(220.0, 0.0), I18n.t(msg), HORIZONTAL_ALIGNMENT_CENTER, 440.0, 16,
			Color(0.70, 0.76, 0.84))
		_flow_lens.draw(self, size * 0.5, _pan, _zoom, _flows_draw_opts())
		_draw_cache_active = false
		return
	if not _flows_fitted:
		flows_fit()
	_flow_lens.draw(self, size * 0.5, _pan, _zoom, _flows_draw_opts())
	if _flows_marquee:
		var mr := Rect2(_flows_marquee_from, Vector2.ZERO).expand(_flows_marquee_to)
		draw_rect(mr, Color(UITheme.C_PRIMARY, 0.10))
		draw_rect(mr, Color(UITheme.C_PRIMARY, 0.85), false, 1.5)
	if _flows_icon_wait:
		_flows_icon_wait = false
		get_tree().create_timer(0.5).timeout.connect(queue_redraw, CONNECT_ONE_SHOT)
	# The Sankey scale bar, one row per resource on screen, under the header.
	_flow_legend_rows.clear()
	var refs: Dictionary = _flow_lens.cur.get("refs", {})
	for k in refs:
		_flow_legend_rows[k] = {"ref": float(refs[k])}
	_draw_flow_scale_legend(Vector2(12.0, -(size.y - 12.0)), FLOWS_THICK_MULT)
	_draw_cache_active = false


func _flows_draw_opts() -> Dictionary:
	return {
		"style": flow_style,
		"clock": _flow_clock,
		"flowing": _flow_live and _sim_flow_mult > 0.0,
		"blur": _high_speed_lod,
		"selected": selected_item_id,
		"selected_set": _flows_selected_set(),
		"icon_of": Callable(self, "_flows_icon_of"),
		"draw_media": Callable(self, "_flows_draw_media"),
		"font": UITheme.font("semibold"),
		"color_of": Callable(self, "_flow_key_color"),
		"name_of": Callable(self, "_flow_key_name"),
		"fmt": Callable(self, "_flow_fmt"),
		"node_color": Callable(self, "_flows_node_color"),
		"label_scale": float(flow_style.get("lens_label", 1.0)),
	}


## What a controller gives out on its AC wires (W); -1 when no AC wire
## touches it (a plain charge controller).
func controller_ac_out_w(item: Dictionary) -> float:
	if model == null:
		return -1.0
	var iid := str(item.get("id", ""))
	var any := false
	var w := 0.0
	var sums := _flow_sums()
	for c in model.connections:
		var cd: Dictionary = c
		if str(cd.get("source_item_id", "")) != iid and str(cd.get("target_item_id", "")) != iid:
			continue
		if not (str(cd.get("polarity", "")) in ["ac", "load", "ac_240"]):
			continue
		any = true
		var est := _estimate_connection_flow(cd, sums.x + sums.y, sums.z)
		if bool(est.get("active", false)) and not bool(est.get("shed", false)):
			w += maxf(0.0, float(est.get("watts", 0.0)))
	return w if any else -1.0


func _flows_selected_set() -> Dictionary:
	var d := {}
	for sid in selected_item_ids:
		d[str(sid)] = true
	if not selected_item_id.is_empty():
		d[selected_item_id] = true
	return d


## A node's picture in the Flows lens: the same stylized model picture the
## Process lens draws ([texture, true]), else a pictogram ([texture, false]),
## else []. A picture still being drawn asks for a redraw.
func _flows_icon_of(item_id: String) -> Array:
	var it := model.get_item(item_id) if model != null else {}
	if it.is_empty():
		return []
	var view := MimicIcons.VIEW_SIDE
	if _process_lens != null and is_instance_valid(_process_lens):
		view = str(_process_lens.call("icon_view_of", item_id))
	if view == MimicIcons.VIEW_BOXES:
		return []
	var m := _flows_model_of(it)
	if not str(m[0]).is_empty() and model_preview_service != null and is_instance_valid(model_preview_service) \
			and model_preview_service.has_method("get_icon"):
		var tex := model_preview_service.call("get_icon", str(m[0]), view, m[1]) as Texture2D
		if tex != null:
			_flows_last_pic[item_id] = tex
			return [tex, true]
		_flows_icon_wait = true
		if _flows_last_pic.has(item_id):
			return [_flows_last_pic[item_id], true]
	var g := MimicIcons.glyph_for(it)
	if not g.is_empty():
		return [UiIcons.icon(g, 96, 1.75), false]
	return []


var _flows_last_pic: Dictionary = {}
var _flows_prop_models: Dictionary = {}
var _flows_prop_models_rev := -1


## The catalog id of a node's linked model, or "" when it has none.
func _node_model_id(item: Dictionary) -> String:
	var pair: Array = _flows_model_of(item)
	return str(pair[0]) if not pair.is_empty() else ""


func _stage_model_of(item: Dictionary) -> Array:
	return _flows_model_of(item)


func _ensure_model_stage() -> GraphModelStage:
	if _model_stage != null and is_instance_valid(_model_stage):
		return _model_stage
	_model_stage = GraphModelStage.new()
	_model_stage.name = "GraphModelStage"
	add_child(_model_stage)
	return _model_stage


func _release_model_stage() -> void:
	if _model_stage != null and is_instance_valid(_model_stage):
		_model_stage.set_live(false)


func _model_stage_has(item_id: String) -> bool:
	return _model_stage != null and is_instance_valid(_model_stage) and _model_stage.has_model(item_id)


## The 3D ring's meshes, drawn where the cards are. The texture is shifted by
## the pan and the arrangement centre so a mesh centre lands on its card.
func _draw_model_stage() -> void:
	var stage := _ensure_model_stage()
	stage.set_live(true)
	var tex := stage.present(_v3, _visible_items(), Callable(self, "_stage_model_of"), size, _zoom)
	if tex == null:
		return
	var shift := _pan + _v3.centre() * _zoom
	draw_texture_rect(tex, Rect2(shift, size), false)


## Flat graph: the node IS the model's picture, from the preview camera
## (default angle unless the item set its own). Ports stay on the rect.
func _render_model_picture(item: Dictionary) -> void:
	var center := size * 0.5
	var rect := Rect2(_item_screen_tl(item, center), _item_screen_size(item))
	var iid := str(item.get("id", ""))
	var is_sel := iid == selected_item_id or selected_item_ids.has(iid)
	var accent: Color = NODE_BORDER_COLORS.get(str(item.get("type", "")), C_BORDER)
	if is_sel:
		accent = C_SELECTED_BORDER
	var specs: Dictionary = (item.get("specs", {}) as Dictionary).duplicate()
	specs["model_id"] = _node_model_id(item)
	if not _draw_model_fit(rect, specs):
		GraphFastDraw.rrect(self, rect, clampf(8.0 * _zoom, 3.0, 14.0),
			Color(accent.r, accent.g, accent.b, 0.16))
	if is_sel:
		draw_rect(rect.grow(maxf(1.0, 1.4 * _zoom)), Color(accent.r, accent.g, accent.b, 0.95),
			false, maxf(1.2, 1.6 * _zoom))
	if show_preview_labels:
		_draw_model_caption(rect, GraphPortLabels.node_name(item), accent)
	_draw_item_handles(item, rect.position, rect.size)


## 3D ring: the mesh is drawn by the stage. This pass is the ports, the name
## and the selection, with no card behind them.
func _render_model_anchor(item: Dictionary) -> void:
	var center := size * 0.5
	var rect := Rect2(_item_screen_tl(item, center), _item_screen_size(item))
	var iid := str(item.get("id", ""))
	var is_sel := iid == selected_item_id or selected_item_ids.has(iid)
	var accent: Color = NODE_BORDER_COLORS.get(str(item.get("type", "")), C_BORDER)
	if is_sel:
		accent = C_SELECTED_BORDER
		draw_rect(rect.grow(maxf(1.0, 1.4 * _zoom)), Color(accent.r, accent.g, accent.b, 0.95),
			false, maxf(1.2, 1.6 * _zoom))
	if show_preview_labels:
		_draw_model_caption(rect, GraphPortLabels.node_name(item), accent)
	_draw_item_handles(item, rect.position, rect.size)


func _draw_model_fit(rect: Rect2, specs: Dictionary) -> bool:
	if model_preview_service == null or not is_instance_valid(model_preview_service):
		return false
	if str(specs.get("model_id", "")).is_empty():
		return false
	if not model_preview_service.has_method("get_or_request"):
		return false
	var tex: ImageTexture = model_preview_service.call("get_or_request", specs) as ImageTexture
	if tex == null:
		return false
	var tex_sz := tex.get_size()
	if tex_sz.x < 1.0 or tex_sz.y < 1.0:
		return false
	var sc := minf(rect.size.x / tex_sz.x, rect.size.y / tex_sz.y)
	var draw_sz := tex_sz * sc
	draw_texture_rect(tex, Rect2(rect.position + (rect.size - draw_sz) * 0.5, draw_sz), false)
	return true


func _draw_model_caption(rect: Rect2, title: String, accent: Color) -> void:
	if title.is_empty() or rect.size.y < 28.0:
		return
	var band_h := clampf(16.0 * _zoom, 13.0, 22.0)
	var band := Rect2(Vector2(rect.position.x, rect.end.y - band_h), Vector2(rect.size.x, band_h))
	GraphFastDraw.rrect(self, band, 5.0, Color(0.04, 0.06, 0.11, 0.82))
	var fsize := int(clampf(band_h * 0.62, 10.0, 15.0))
	_draw_fitted_label(Vector2(band.position.x + 6.0, band.position.y + band_h * 0.5 + float(fsize) * 0.36),
		title, maxf(8.0, band.size.x - 12.0), fsize, accent.lerp(Color.WHITE, 0.35))


## True when Site Plan / Elevation should drop the card and leave the placed
## model as the node.
func _model_stands_in(item: Dictionary, specs: Dictionary) -> bool:
	if not show_as_models or not GraphSiteLayout.has_site_coords(item):
		return false
	if not str(specs.get("model_id", "")).is_empty():
		return true
	return not str(specs.get("bound_prop_id", item.get("bound_prop_id", ""))).is_empty()


## [model id, build extras] of a node: its own `model_id`, else its placed
## prop's; ["", {}] when it has none.
func _flows_model_of(it: Dictionary) -> Array:
	var sp: Dictionary = it.get("specs", {}) as Dictionary
	var mid := str(sp.get("model_id", ""))
	if not mid.is_empty():
		return [mid, {}]
	var pid := str(sp.get("bound_prop_id", it.get("bound_prop_id", "")))
	if pid.is_empty():
		return ["", {}]
	var rev := model.struct_rev if model != null else 0
	if rev != _flows_prop_models_rev:
		_flows_prop_models_rev = rev
		_flows_prop_models = {}
	if _flows_prop_models.has(pid):
		return _flows_prop_models[pid]
	var res := ["", {}]
	var gv: Node = ServiceLocator.graph()
	var main: Node = gv.call("_get_scene_main_node") if gv != null and gv.has_method("_get_scene_main_node") else null
	var loader: Node = gv.call("_find_terrain_loader", main) if main != null and gv.has_method("_find_terrain_loader") else null
	if loader != null and loader.has_method("get_prop_record"):
		var rec: Dictionary = loader.call("get_prop_record", pid)
		if not rec.is_empty() and not str(rec.get("model_id", "")).is_empty():
			res = [str(rec["model_id"]), PlacedPropRuntime.model_extras(rec)]
	_flows_prop_models[pid] = res
	return res


## An array's panels in the Flows lens (its card's picture zone).
func _flows_draw_media(item_id: String, zone: Rect2) -> void:
	var it := model.get_item(item_id) if model != null else {}
	if it.is_empty():
		return
	var sp: Dictionary = it.get("specs", {}) as Dictionary
	draw_array_cells(zone, sp, it, GraphTheme.accent("panel"), false)


## A solar array (an "array" or a Solar designer group) in the Flows lens.
static func flows_is_array(it: Dictionary) -> bool:
	if str(it.get("type", "")) != "compound":
		return false
	var ck := str((it.get("specs", {}) as Dictionary).get("compound_kind", ""))
	return ck == "array" or ck == "pv_design"


## The card an array gets in the Flows lens: wide enough to show every
## panel, as tall as its picture's shape needs, plus a name strip.
func _flows_array_size(it: Dictionary) -> Vector2:
	var sp: Dictionary = it.get("specs", {}) as Dictionary
	var cells: Dictionary = sp.get("array_cells", {}) if sp.get("array_cells") is Dictionary else {}
	if cells.is_empty():
		cells = GraphSolarArrays.cells_for_specs(sp)
	var w_m := float(cells.get("w_m", 0.0))
	var h_m := float(cells.get("h_m", 0.0))
	var n := (cells.get("cells", []) as Array).size()
	if w_m <= 0.0 or h_m <= 0.0:
		return Vector2(260.0, 120.0)
	var aspect := clampf(w_m / h_m, 0.25, 8.0)
	# More panels, a bigger card (each panel still a few units across).
	var area := clampf(2600.0 * sqrt(float(maxi(n, 1))), 22000.0, 160000.0)
	var ph := clampf(sqrt(area / aspect), 70.0, 300.0)
	var pw := clampf(ph * aspect, 200.0, 620.0)
	ph = clampf(pw / aspect, 60.0, 300.0)
	return Vector2(roundf(pw + 16.0), roundf(ph + FLOWS_CARD_HEAD + 10.0))


const FLOWS_CARD_HEAD := 30.0


func _flows_node_color(item_id: String) -> Color:
	var it := model.get_item(item_id) if model != null else {}
	if it.is_empty():
		return Color(0.6, 0.7, 0.9)
	return NODE_BORDER_COLORS.get(str(it.get("type", "")), Color(0.55, 0.65, 0.85)) as Color


## Frame the whole loop picture in the canvas.
func flows_fit() -> void:
	var f := _flow_lens.fit(size)
	if f.is_empty():
		return
	_zoom = float(f["zoom"])
	_pan = f["pan"] as Vector2
	_flows_fitted = true
	queue_redraw()


func flows_lens() -> GraphFlowLens:
	return _flow_lens


func set_flows_channel(key: String) -> void:
	flows_channel = key
	_flow_lens.force_next()
	_flows_fitted = false
	queue_redraw()


func set_flows_window(w: String) -> void:
	flows_window = w
	_flow_lens.force_next()
	_flows_fitted = false
	queue_redraw()


## "column" or "torus".
func set_flows_shape(sh: String) -> void:
	sh = "torus" if sh == "torus" else "column"
	if sh == flows_shape:
		return
	flows_shape = sh
	_flow_lens.set_shape(sh)
	_flows_fitted = false
	queue_redraw()


## Torus: swap the lobes (saved with the graph).
func set_flows_mirror(on: bool) -> void:
	_flow_lens.set_mirror(on)
	_flows_inp = []
	_flows_fitted = false
	queue_redraw()


func flows_mirror() -> bool:
	return _flow_lens.mirror


## Where the player moved nodes in the lens (saved with the graph).
func flows_pins_data() -> Dictionary:
	return _flow_lens.pins_to_data()


func set_flows_pins_data(data: Variant) -> void:
	_flow_lens.pins_from_data(data)
	queue_redraw()


## Canvas position → the lens's graph units.
func _flows_world(pos: Vector2) -> Vector2:
	return (pos - size * 0.5 - _pan) / maxf(_zoom, 1e-6)


## Pointer input in the Flows lens: wheel zoom, drag the background to pan,
## click a node to select it, DRAG a node to move it (its ribbons follow;
## right-click puts it back), double-click a group to go inside, click a
## chip to filter or to switch between the column and the torus. A moved
## node is the lens's own: the graph's x / y are never written.
func _handle_flows_input(event: InputEvent) -> bool:
	var center := size * 0.5
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_at(1.12, mb.position)
			return true
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_at(1.0 / 1.12, mb.position)
			return true
		if mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_MIDDLE \
				or mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				var chip := _flow_lens.pick_chip(mb.position)
				if not chip.is_empty() and mb.button_index == MOUSE_BUTTON_LEFT:
					match str(chip["kind"]):
						"channel":
							set_flows_channel(str(chip["value"]))
						"shape":
							set_flows_shape(str(chip["value"]))
						"reset":
							_flow_lens.clear_pins()
							queue_redraw()
						"swap":
							set_flows_mirror(not _flow_lens.mirror)
						"group":
							group_selection_requested.emit()
						_:
							set_flows_window(str(chip["value"]))
					layout_changed.emit()
					return true
				# Right-click a moved node: back to where the layout had it.
				if mb.button_index == MOUSE_BUTTON_RIGHT:
					var rid := _flow_lens.pick_node(mb.position, center, _pan, _zoom)
					if rid != "" and _flow_lens.pins().has(rid):
						_flow_lens.clear_pin(rid)
						layout_changed.emit()
						queue_redraw()
						return true
				var nid := _flow_lens.pick_node(mb.position, center, _pan, _zoom) \
					if mb.button_index == MOUSE_BUTTON_LEFT else ""
				var multi := mb.button_index == MOUSE_BUTTON_LEFT and (mb.shift_pressed or mb.ctrl_pressed or mb.meta_pressed)
				if nid != "" and multi and not mb.double_click:
					# Shift / Ctrl + click: add or take away one node.
					_flows_toggle_select(nid)
					return true
				if nid == "" and multi:
					# Shift / Ctrl + drag on the background: a selection box.
					_flows_marquee = true
					_flows_marquee_add = true
					_flows_marquee_from = mb.position
					_flows_marquee_to = mb.position
					return true
				if nid != "" and not mb.double_click:
					# A press on a node: a drag moves it, a click selects it.
					_flows_node_drag = nid
					_flow_lens.dragging = true
					_flows_node_moved = false
					_flows_node_grab = _flow_lens.node_center(nid) - _flows_world(mb.position)
					_flows_press_pos = mb.position
					# A node in a multi-selection carries the others with it.
					_flows_group_grab = {}
					if selected_item_ids.size() > 1 and selected_item_ids.has(nid):
						for sid in selected_item_ids:
							if str(sid) != nid and (_flow_lens.cur.get("nodes", {}) as Dictionary).has(str(sid)):
								_flows_group_grab[str(sid)] = _flow_lens.node_center(str(sid)) - _flows_world(mb.position)
					return true
				if nid != "":
					if mb.double_click:
						var it := model.get_item(nid) if model != null else {}
						if str(it.get("type", "")) == "compound":
							compound_open_requested.emit(nid)
							_flows_fitted = false
						else:
							item_double_tapped.emit(nid)
					else:
						_select_item(nid)
					return true
				_flows_drag = true
				_flows_drag_moved = false
				_flows_press_pos = mb.position
				return true
			else:
				if _flows_marquee and mb.button_index == MOUSE_BUTTON_LEFT:
					_flows_marquee = false
					_flows_finish_marquee()
					return true
				if _flows_node_drag != "" and mb.button_index == MOUSE_BUTTON_LEFT:
					if _flows_node_moved:
						layout_changed.emit()
					elif not _flows_group_grab.is_empty():
						pass   # a click on a node of the selection keeps the selection
					else:
						_select_item(_flows_node_drag)
					_flows_node_drag = ""
					_flows_group_grab = {}
					_flow_lens.dragging = false
					return true
				if _flows_drag and not _flows_drag_moved and mb.button_index == MOUSE_BUTTON_LEFT:
					var ri := _flow_lens.pick_ribbon(mb.position, center, _pan, _zoom)
					var rb := _flow_lens.ribbon(ri)
					var cids: Array = rb.get("conn_ids", [])
					if not cids.is_empty():
						_select_connection(str(cids[0]))
					else:
						_select_item("")
				_flows_drag = false
				return true
	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _flows_node_drag != "":
			if not _flows_node_moved and mm.position.distance_to(_flows_press_pos) > 4.0:
				_flows_node_moved = true
			if _flows_node_moved:
				var w := _flows_world(mm.position)
				var pins := {_flows_node_drag: w + _flows_node_grab}
				for sid in _flows_group_grab:
					pins[sid] = w + (_flows_group_grab[sid] as Vector2)
				_flow_lens.set_pins(pins)
				queue_redraw()
			return true
		if _flows_marquee:
			_flows_marquee_to = mm.position
			queue_redraw()
			return true
		if _flows_drag:
			if mm.position.distance_to(_flows_press_pos) > 3.0:
				_flows_drag_moved = true
			_pan += mm.relative
			queue_redraw()
			return true
		var hn := _flow_lens.pick_node(mm.position, center, _pan, _zoom)
		var hr := -1 if hn != "" else _flow_lens.pick_ribbon(mm.position, center, _pan, _zoom)
		var hl := int(_flow_lens.ribbon(hr).get("loop", -1)) if hr >= 0 else -1
		if hn != _flow_lens.hover_node or hr != _flow_lens.hover_ribbon or hl != _flow_lens.hover_loop:
			_flow_lens.hover_node = hn
			_flow_lens.hover_ribbon = hr
			_flow_lens.hover_loop = hl
			if hn != "":
				item_hovered.emit(hn)
			queue_redraw()
		return false
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and (k.keycode == KEY_F or k.keycode == KEY_A) \
				and not k.ctrl_pressed and not k.alt_pressed:
			flows_fit()
			return true
	return false


func _flows_toggle_select(nid: String) -> void:
	var ids: Array[String] = selected_item_ids.duplicate()
	if ids.is_empty() and not selected_item_id.is_empty():
		ids.append(selected_item_id)
	if ids.has(nid):
		ids.erase(nid)
	else:
		ids.append(nid)
	_flows_set_selection(ids)


func _flows_set_selection(ids: Array[String]) -> void:
	if ids.size() == 1:
		_select_item(ids[0])
		return
	if ids.is_empty():
		_select_item("")
		return
	selected_item_ids = ids
	selected_item_id = ""
	selected_connection_id = ""
	items_multi_selected.emit(ids.duplicate())
	queue_redraw()


## The Flows lens's selection box: every node it touches joins the selection.
func _flows_finish_marquee() -> void:
	var r := Rect2(_flows_marquee_from, Vector2.ZERO).expand(_flows_marquee_to)
	var ids: Array[String] = selected_item_ids.duplicate()
	if ids.is_empty() and not selected_item_id.is_empty():
		ids.append(selected_item_id)
	if r.size.length() > 4.0:
		for nid in (_flow_lens.cur.get("nodes", {}) as Dictionary):
			var nr := _flow_lens.node_rect(str(nid), size * 0.5, _pan, _zoom)
			if nr.intersects(r) and not ids.has(str(nid)):
				ids.append(str(nid))
	_flows_set_selection(ids)
	queue_redraw()


## Draw one wire as a flow ribbon (GraphFlowRibbons) under the graph's style.
func _draw_flow_ribbon(path: PackedVector2Array, col: Color, width: float,
		est: Dictionary, flowing: bool, reverse: bool) -> void:
	if path.size() < 2:
		return
	var key := str(est.get("_flow_key", "electricity"))
	var v := float(est.get("_flow_value", 0.0))
	if not flowing or v <= 0.0:
		# A wire carrying nothing is a plain thin line: no ribbon to build
		# (most wires of a big graph are idle at any instant).
		draw_polyline(path, Color(col.r * 0.8, col.g * 0.8, col.b * 0.85, col.a * 0.55), maxf(1.0, width))
		return
	var ref := float(_flow_refs.get(key, v))
	var anim := str(flow_style.get("anim", GraphFlowStyle.ANIM_STREAKS))
	var far := _zoom < WIRE_LOD_ZOOM_CUTOFF or _cached_visible_connections.size() > WIRE_LOD_HIGH_COUNT * 2
	if far and anim != GraphFlowStyle.ANIM_NONE:
		# Zoomed far out a moving stripe is a shimmer; a slow luminance wave
		# still says "this one is live" without strobing.
		anim = GraphFlowStyle.ANIM_PULSE
	GraphFlowRibbons.draw(get_canvas_item(), path, {
		"width": width,
		"color": col,
		"color_end": col.lightened(0.18),
		"active": flowing,
		"anim": anim,
		"t": _flow_clock,
		"speed": GraphFlowStyle.anim_speed_px(flow_style, v, ref),
		"reverse": reverse,
		"blur": _high_speed_lod,
		"look": _flow_look,
		"heat": clampf(GraphFlowStyle.norm(v, ref, GraphFlowStyle.SCALE_LINEAR), 0.0, 1.0),
		"intensity": clampf(GraphFlowStyle.norm(v, ref, GraphFlowStyle.SCALE_SQRT), 0.25, 1.0),
		"far": far,
		"geo": _ribbon_geometry(path, far),
	})


## ConduitKinds.is_direct_intake_connection, remembered with the wire's
## flow estimate (the same refresh).
func _is_direct_intake_cached(conn: Dictionary, est: Dictionary) -> bool:
	if not est.has("_direct_intake"):
		est["_direct_intake"] = ConduitKinds.is_direct_intake_connection(conn, model)
	return bool(est["_direct_intake"])


## Ribbon geometry per path, kept while the path does not move: an
## animation frame only recolours (GraphFlowRibbons.geometry).
var _ribbon_geo: Dictionary = {}
var _flow_look: Dictionary = GraphFlowStyle.look(GraphFlowStyle.resolve({}))


func _ribbon_geometry(path: PackedVector2Array, far: bool) -> Dictionary:
	var step := GraphFlowRibbons.STEP_PX_FAR if far else GraphFlowRibbons.STEP_PX
	var k := GraphFlowRibbons.geo_key(path, step)
	var g: Variant = _ribbon_geo.get(k)
	if g == null:
		g = GraphFlowRibbons.geometry(path, step)
		_ribbon_geo[k] = g
	return g as Dictionary


## GraphWireBundles input for the visible wires (bezier style, freeform only —
## Site Plan / Elevation route on the map; metro / orthogonal route their own
## way; round hub ports already spread their wires round the circle).
func _build_bundle_plan(visible: Array, center: Vector2) -> Dictionary:
	if not wire_bundling or _is_physical_view() or view_mode == GraphSiteLayout.VIEW_GLOBE \
			or visible.size() < 2:
		return {}
	var per_key := {}
	var wires: Array = []
	for conn: Dictionary in visible:
		var style := _effective_line_style(conn)
		if style == "metro" or style == "orthogonal":
			continue
		var sk := GraphWireBundles.endpoint_key(str(conn.get("source_item_id", "")),
			str(conn.get("source_handle_id", "")))
		var tk := GraphWireBundles.endpoint_key(str(conn.get("target_item_id", "")),
			str(conn.get("target_handle_id", "")))
		per_key[sk] = int(per_key.get(sk, 0)) + 1
		per_key[tk] = int(per_key.get(tk, 0)) + 1
		wires.append({"conn": conn, "sk": sk, "tk": tk})
	var input: Array = []
	for w: Dictionary in wires:
		if int(per_key[w["sk"]]) < 2 and int(per_key[w["tk"]]) < 2:
			continue
		var conn: Dictionary = w["conn"]
		var sid := str(conn.get("source_item_id", ""))
		var tid := str(conn.get("target_item_id", ""))
		var pol := str(conn.get("polarity", "positive"))
		var src := _get_handle_info(sid, str(conn.get("source_handle_id", "")), center, tid, pol)
		var tgt := _get_handle_info(tid, str(conn.get("target_handle_id", "")), center, sid, pol)
		if src.is_empty() or tgt.is_empty():
			continue
		input.append({
			"id": str(conn.get("id", "")), "src_key": w["sk"], "tgt_key": w["tk"],
			"src_pos": src["pos"], "tgt_pos": tgt["pos"],
			"src_tan": src.get("tangent", Vector2.DOWN), "tgt_tan": tgt.get("tangent", Vector2.UP),
			"src_skip": GraphHubPorts.is_hub_type(str(model.get_item(sid).get("type", ""))),
			"tgt_skip": GraphHubPorts.is_hub_type(str(model.get_item(tid).get("type", ""))),
		})
	if input.is_empty():
		return {}
	return GraphWireBundles.plan(input, _zoom)


## Port → trunk → fan tooth in the wire's own look (the dark under-stroke and
## the coloured core), so the comb reads as part of the wire.
func _draw_bundle_stub(end: Dictionary, col: Color, width: float) -> void:
	var pts := GraphWireBundles.stub_points(end)
	var w := maxf(2.0, width)
	draw_polyline(pts, Color(0.01, 0.01, 0.03, 0.32), w + 2.4, true)
	draw_polyline(pts, Color(col.r, col.g, col.b, maxf(0.72, col.a * 0.9)), w, true)


## Segment count for a bezier stroke of `base` reference segments (tuned for
## a ~260px on-screen wire), scaled down for shorter/zoomed-out wires so the
## fixed 24-34 segment counts don't spend draw_line calls a short span can't
## show anyway. `_draw_bezier_stroke` already skips sub-pixel segments, but
## computing fewer of them in the first place avoids the interpolation work.
func _adaptive_segments(pixel_len: float, base: int, floor_segs: int = 8) -> int:
	if base <= floor_segs:
		return base
	var frac := clampf(pixel_len / WIRE_SEG_REF_LEN, 0.0, 1.0)
	return maxi(floor_segs, int(round(lerpf(float(floor_segs), float(base), frac))))


## Viewport culling (Phase 6): a wire whose ends, bends and bezier bulge
## all lie off the canvas is not drawn. The pad covers the curve's bulge
## (a bezier never leaves the hull of its control points, which sit at most
## about half the span past the ends), the pill and the glow.
func _wire_on_screen(a: Vector2, b: Vector2, wps: Array) -> bool:
	var r := Rect2(a, Vector2.ZERO).expand(b)
	for w in wps:
		if w is Vector2:
			r = r.expand(w as Vector2)
	var pad := maxf(CULL_PAD_PX, a.distance_to(b) * 0.5)
	return r.grow(pad).intersects(Rect2(Vector2.ZERO, size))


## A card's screen rect overlaps the canvas (with room for its ports, port
## names, badges, tile names and captions drawn outside it).
func _item_on_screen(item: Dictionary, center: Vector2) -> bool:
	var tl := _item_screen_tl(item, center)
	var sz := _item_screen_size(item)
	return Rect2(tl, sz).grow(CULL_PAD_PX).intersects(Rect2(Vector2.ZERO, size))


const CULL_PAD_PX := 90.0


func _render_connection(
		conn: Dictionary, center: Vector2, solar_w: float, load_w: float) -> void:
	var sid: String = conn.get("source_item_id", "") as String
	var tid: String = conn.get("target_item_id", "") as String
	var pol: String = conn.get("polarity", "positive") as String
	# Physical views (Site Plan / Elevation): an unplaced endpoint sits in the
	# tray, so a full wire to it sweeps across the whole map as spaghetti.
	# Suppress those wires — spatial views show conduit routes between PLACED
	# gear; logical wiring lives in Freeform.
	if _is_physical_view():
		var s_it := model.get_item(sid)
		var t_it := model.get_item(tid)
		if (not s_it.is_empty() and not GraphSiteLayout.has_site_coords(s_it)) \
				or (not t_it.is_empty() and not GraphSiteLayout.has_site_coords(t_it)):
			return
	var src := _get_handle_info(
		sid, conn.get("source_handle_id", "") as String, center, tid, pol).duplicate()
	var tgt := _get_handle_info(
		tid, conn.get("target_handle_id", "") as String, center, sid, pol).duplicate()
	if src.is_empty() or tgt.is_empty():
		return

	var polarity    := conn.get("polarity", "positive") as String
	var is_sel:  bool = (conn.get("id", "") as String == selected_connection_id)
	var is_resource_wire: bool = polarity == "resource"
	var flow_est      := _flow_est_for(conn, solar_w, load_w)
	var flow_watts:   float  = float(flow_est.get("watts", 100.0))
	var reverse: bool = bool(flow_est.get("reverse", false))
	var flow_active:  bool   = bool(flow_est.get("active", true))
	var wire_shed: bool = bool(flow_est.get("shed", false))

	var base_col  := _wire_color_for_connection(conn, polarity)
	if is_resource_wire:
		var rk: String = str(flow_est.get("resource_kind", conn.get("resource_type", "")))
		base_col = ResourceKinds.wire_color(ResourceKinds.normalize_kind(rk))
	if bool(conn.get("voltage_mismatch", false)):
		base_col = Color(1.0, 0.15, 0.15, 0.95)
	if bool(conn.get("reverse_polarity", false)):
		# Backwards + to −: red, and never animated (it carries nothing).
		base_col = Color(1.0, 0.20, 0.20, 0.95)
		flow_active = false
	if bool(conn.get("needs_pump", false)):
		base_col = Color(1.0, 0.55, 0.12, 0.95)
	if bool(conn.get("severed", false)):
		# Wave 8 burnout: scorched charcoal wire, no flow animation.
		base_col = Color(0.16, 0.13, 0.11, 0.9)
		flow_active = false
	var col: Color = C_SELECTED_BORDER if is_sel else base_col
	if not _path_conns.is_empty() and not _path_conns.has(str(conn.get("id", ""))):
		col = Color(col.r, col.g, col.b, col.a * 0.18)
	if wire_shed:
		flow_active = false
		var flash: float = 0.62 + 0.38 * abs(sin(_flow_phase * 7.5))
		col = Color(col.r * 0.40 * flash, col.g * 0.40 * flash, col.b * 0.40 * flash, 0.45 + 0.25 * flash)

	var width: float
	var res_rate: float = 0.0
	var res_kind: String = ""
	if is_resource_wire:
		var rk2: String = ResourceKinds.normalize_kind(
			str(flow_est.get("resource_kind", conn.get("resource_type", ""))))
		res_kind = rk2
		res_rate = float(flow_est.get("rate", flow_watts))
		var stroke: Dictionary = ResourceEdgeVis.stroke_for(
			rk2, res_rate, flow_active, is_sel)
		col = stroke.get("color", col) as Color
		if bool(conn.get("type_mismatch", false)):
			col = UITheme.C_WARN.lerp(col, 0.35)
		# Wire body scales with zoom so ribbons stay proportional to the nodes.
		width = float(stroke.get("width", ResourceEdgeVis.WIDTH_IDLE)) * _zoom
	else:
		var gscale_w  := _wire_glow_scale_from_watts(flow_watts)
		width = (6.5 if is_sel else WIRE_BASE_W + gscale_w * 2.4) * _zoom
	if element_lens_on() and not bool(conn.get("severed", false)):
		var flux := ElementLens.amount_of(res_kind, res_rate, element_lens) if is_resource_wire else 0.0
		var lc := ElementLens.color(element_lens)
		if flux > 0.0:
			col = C_SELECTED_BORDER if is_sel else lc
			width = ElementLens.width_for(flux, element_flux_max) * _zoom
		else:
			col = Color(col.r, col.g, col.b, 0.10)
			width = 1.2 * _zoom
			flow_active = false

	# Wires animate while power actually flows — clock running, or paused with
	# the "flow when paused" pref, or during a baked-run playback.
	var flowing: bool = _flow_live and flow_active
	if flowing:
		_flowing_drawn = true

	var tgt_tang_out := (tgt.get("tangent", Vector2.RIGHT) as Vector2)
	var wps: Array = _waypoints_screen(conn, center)
	var style: String = _effective_line_style(conn)
	var curve_t := _conn_curve_tension(conn)
	var src_pos: Vector2 = src.get("pos", Vector2.ZERO) as Vector2
	var tgt_pos: Vector2 = tgt.get("pos", Vector2.ZERO) as Vector2
	if not _wire_on_screen(src_pos, tgt_pos, wps):
		return
	
	if bool(src.get("hub", false)):
		var next_pt: Vector2
		if wps.size() > 0:
			next_pt = wps[0]
		else:
			var t_item = model.get_item(tid)
			next_pt = _item_screen_tl(t_item, center) + _item_screen_size(t_item) * 0.5
			
		var s_item = model.get_item(sid)
		var s_center = _item_screen_tl(s_item, center) + _item_screen_size(s_item) * 0.5
		var ang = GraphHubPorts.angle_from_center_to_point(s_center, next_pt)
		src_pos = GraphHubPorts.screen_pos_on_circle(_item_screen_tl(s_item, center), _item_screen_size(s_item), ang)
		src["tangent"] = GraphHubPorts.outward_tangent(ang)
		src["pos"] = src_pos
		
	if bool(tgt.get("hub", false)):
		var prev_pt: Vector2
		if wps.size() > 0:
			prev_pt = wps[-1]
		else:
			var s_item = model.get_item(sid)
			prev_pt = _item_screen_tl(s_item, center) + _item_screen_size(s_item) * 0.5
			
		var t_item = model.get_item(tid)
		var t_center = _item_screen_tl(t_item, center) + _item_screen_size(t_item) * 0.5
		var ang = GraphHubPorts.angle_from_center_to_point(t_center, prev_pt)
		tgt_pos = GraphHubPorts.screen_pos_on_circle(_item_screen_tl(t_item, center), _item_screen_size(t_item), ang)
		tgt["tangent"] = GraphHubPorts.outward_tangent(ang)
		tgt["pos"] = tgt_pos

	var src_t: Vector2 = src.get("tangent", Vector2.RIGHT) as Vector2
	tgt_tang_out = (tgt.get("tangent", Vector2.RIGHT) as Vector2)

	# Connection style overrides
	var c_color = str(conn.get("color_override", ""))
	if not c_color.is_empty():
		col = Color(c_color)
	var c_thick = float(conn.get("thickness_override", 0.0))
	if c_thick > 0.1:
		width = c_thick * _zoom
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		width = minf(width, ELEV_WIRE_MAX_PX)
	# Physical views: shrink bezier/metro handles so close chips stay near-straight.
	if _is_physical_view():
		var link_len := src_pos.distance_to(tgt_pos)
		var max_tang := clampf(link_len * 0.18, 4.0, 28.0)
		if src_t.length() * 40.0 * _zoom > max_tang:
			src_t = src_t.normalized()
			src["tangent"] = src_t
		if tgt_tang_out.length() * 40.0 * _zoom > max_tang:
			tgt_tang_out = tgt_tang_out.normalized()
		# Stamp a transient draw-only corner clamp used by metro/ortho helpers.
		conn = conn.duplicate()
		conn["_draw_corner_px"] = _conn_corner_radius_px(conn, link_len)
	var sankey_scale = bool(conn.get("sankey_scale", true)) and not element_lens_on()
	# The graph's flow style (anything but Classic): one width rule for every
	# wire, Sankey-proportional inside each resource (GraphFlowStyle).
	var ribbon := _ribbons_on()
	if ribbon:
		width = _ribbon_width(conn, flow_est, is_sel)
		if element_lens_on() and float(flow_est.get("_flow_value", 0.0)) <= 0.0:
			width = maxf(1.0, 1.2 * _zoom)
		_ribbon_w_cache[str(conn.get("id", ""))] = width
	# Parallel-wire comb: a bundled end starts its curve at its fan tooth.
	var bundle: Dictionary = _bundle_plan.get(str(conn.get("id", "")), {}) as Dictionary
	if not bundle.is_empty() and style != "metro" and style != "orthogonal":
		if bundle.has("src"):
			_draw_bundle_stub(bundle["src"], col, width)
			src_pos = (bundle["src"] as Dictionary)["tooth"]
		if bundle.has("tgt"):
			_draw_bundle_stub(bundle["tgt"], col, width)
			tgt_pos = (bundle["tgt"] as Dictionary)["tooth"]

	if ribbon and not (is_resource_wire and (res_kind == "sunlight" or res_kind == "wind")) and not (is_resource_wire and _is_direct_intake_cached(conn, flow_est)):
		var path := _wire_polyline(style, src_pos, src_t, tgt_pos, tgt_tang_out, wps, curve_t, conn)
		_draw_flow_ribbon(path, col, width, flow_est, flowing, reverse)
		var mid := path[path.size() / 2] if path.size() > 0 else Vector2.INF
		if _zoom >= WIRE_LABEL_MIN_ZOOM:
			if is_resource_wire:
				if flowing or (element_lens_on() and flow_active):
					_draw_flow_label(src_pos, tgt_pos, wps, res_rate, true, res_kind, col, 0.0, mid)
			elif flowing:
				_draw_flow_label(src_pos, tgt_pos, wps, flow_watts, false, "", col,
					float(flow_est.get("volts", 0.0)), mid)
			elif bool(conn.get("not_in_use", false)):
				_draw_flow_label(src_pos, tgt_pos, wps, 0.0, false, "", col, 0.0, mid, 0.0, "not in use")
		_draw_connection_waypoint_handles(conn, center)
		return
	if is_resource_wire:
		# Radiant (sunlight) links are always dashed/glowing regardless of
		# line_style — they visualize an ambient, non-blocking connection
		# rather than a piped one (Phase 3 solar PBI).
		# Ambient radiant links (sunlight / wind) are always dashed/glowing
		# regardless of line_style — they visualize optional non-blocking
		# environment links (see atmosphere_pbi.gd / solar_pbi_selftest.gd).
		# Elevation CT: suppress radiant/schematic resource wires before they
		# paint gold diagonals across the slice (sunlight PBI looked like a streak).
		if view_mode == GraphSiteLayout.VIEW_ELEVATION and soi_live_preview \
				and not elev_show_schematic_wires:
			if ConduitKinds.is_direct_intake_connection(conn, model):
				_draw_direct_intake_stub(src_pos, tgt_pos, col, width, flowing, is_sel)
			elif elev_show_projected_pipes \
					and _try_draw_elev_conduit_projection(conn, col, width, flowing, res_rate, res_kind):
				pass
			return
		if res_kind == "sunlight" or res_kind == "wind":
			# Honor the selected wire style (Wire ▾): metro/orthogonal radiant
			# links route like every other wire; the dashed-glow bezier remains
			# the bezier-style look (ambient/optional semantics stay in color +
			# glow, not in a style exemption).
			if style == "metro":
				_draw_wire_metro_path([src_pos] + wps + [tgt_pos],
					[src_t, tgt_tang_out], col, width, flowing, res_rate, false, conn)
			elif style == "orthogonal":
				_draw_resource_wire_orthogonal_path(
					[src_pos] + wps + [tgt_pos], [src_t, tgt_tang_out],
					col, width, flowing, false, curve_t,
					res_rate, res_kind, sankey_scale)
			elif wps.is_empty():
				_draw_radiant_wire_bezier(
					src_pos, src_t, tgt_pos, tgt_tang_out, col, width, flowing, curve_t, res_rate, res_kind)
			else:
				_draw_radiant_wire_path(
					[src_pos] + wps + [tgt_pos], [src_t, tgt_tang_out],
					col, width, flowing, curve_t, res_rate, res_kind)
			# Always show the flux label when there's meaningful flux (educational),
			# even in Build mode — radiant links are documentary.
			if res_rate > ResourceEdgeVis.FLOW_DEAD_RATE and _zoom >= WIRE_LABEL_MIN_ZOOM:
				_draw_flow_label(src_pos, tgt_pos, wps, res_rate, true, res_kind, col)
			_draw_connection_waypoint_handles(conn, center)
			return
		# Site Plan: prefer_3d / none → rely on world conduits; metro → 2D overlay.
		if view_mode == GraphSiteLayout.VIEW_SITE and soi_live_preview \
				and not _site_draws_schematic_wires():
			return
		# Elevation 3D: prefer world conduits + flow glow; optional projected
		# polyline from ConduitManager samples (never freeform waypoints).
		if view_mode == GraphSiteLayout.VIEW_ELEVATION and soi_live_preview:
			if ConduitKinds.is_direct_intake_connection(conn, model):
				_draw_direct_intake_stub(src_pos, tgt_pos, col, width, flowing, is_sel)
				return
			if _try_draw_elev_conduit_projection(conn, col, width, flowing, res_rate, res_kind):
				return
			if not elev_show_schematic_wires:
				return
		# Elevation (2D-only or schematic on): culvert barrels as straight chords.
		if view_mode == GraphSiteLayout.VIEW_ELEVATION \
				and ConduitKinds.uses_culvert_kit(
					ConduitKinds.derive_type_for_connection(conn)):
			_draw_elevation_culvert_wire_straight(src_pos, tgt_pos, col, width, flowing, res_rate)
			if flowing and _zoom >= WIRE_LABEL_MIN_ZOOM:
				_draw_flow_label(src_pos, tgt_pos, [], res_rate, true, res_kind, col)
			return
		# Siphon direct intake: short stub at pond edge (no full conduit spaghetti).
		if ConduitKinds.is_direct_intake_connection(conn, model):
			_draw_direct_intake_stub(src_pos, tgt_pos, col, width, flowing, is_sel)
			_draw_connection_waypoint_handles(conn, center)
			return
		if style == "metro":
			var pts_r: Array = [src_pos] + wps + [tgt_pos]
			_draw_wire_metro_path(pts_r, [src_t, tgt_tang_out], col, width, flowing, res_rate, reverse, conn)
		elif style == "orthogonal":
			var pts_r: Array = [src_pos] + wps + [tgt_pos]
			_draw_resource_wire_orthogonal_path(
				pts_r, [src_t, tgt_tang_out], col, width, flowing, reverse, curve_t,
				res_rate, res_kind, sankey_scale)
		elif wps.is_empty():
			_draw_resource_wire_bezier(
				src_pos, src_t, tgt_pos, tgt_tang_out, col, width, flowing, reverse, curve_t,
				res_rate, res_kind, sankey_scale)
		else:
			_draw_resource_wire_path(
				[src_pos] + wps + [tgt_pos], [src_t, tgt_tang_out],
				col, width, flowing, reverse, curve_t, res_rate, res_kind, sankey_scale)
		if (flowing or (element_lens_on() and flow_active)) and _zoom >= WIRE_LABEL_MIN_ZOOM:
			_draw_flow_label(src_pos, tgt_pos, wps, res_rate, true, res_kind, col)
		_draw_connection_waypoint_handles(conn, center)
		return
	# Site Plan: prefer_3d / none → world conduits only (no schematic overlay).
	if view_mode == GraphSiteLayout.VIEW_SITE and soi_live_preview \
			and not _site_draws_schematic_wires():
		return
	# Elevation 3D: non-resource wires follow the same 3D / projected authority.
	if view_mode == GraphSiteLayout.VIEW_ELEVATION and soi_live_preview:
		if _try_draw_elev_conduit_projection(conn, col, width, flowing, flow_watts, ""):
			return
		if not elev_show_schematic_wires:
			return
	if style == "metro":
		var pts: Array = [src_pos] + wps + [tgt_pos]
		_draw_wire_metro_path(pts, [src_t, tgt_tang_out], col, width, flowing, flow_watts, reverse, conn)
	elif style == "orthogonal":
		var pts: Array = [src_pos] + wps + [tgt_pos]
		_draw_wire_orthogonal_path(
			pts, [src_t, tgt_tang_out], col, width, flowing, flow_watts, reverse, conn)
	elif wps.is_empty():
		_draw_wire_bezier(src_pos, src_t, tgt_pos, tgt_tang_out,
			col, width, flowing, flow_watts, reverse, curve_t)
	else:
		_draw_wire_path(
			[src_pos] + wps + [tgt_pos],
			[src_t, tgt_tang_out],
			col, width, flowing, flow_watts, reverse, curve_t)
	if flowing and _zoom >= WIRE_LABEL_MIN_ZOOM:
		# Anchor the pill ON the drawn curve (a bezier's midpoint is not the
		# chord's — on a looping wire the pill used to float in empty space).
		var anchor := Vector2.INF
		if style != "metro" and style != "orthogonal" and wps.is_empty():
			var bc := _wire_bezier_controls(src_pos, src_t, tgt_pos, tgt_tang_out, curve_t)
			anchor = src_pos.bezier_interpolate(bc["c1"], bc["c2"], tgt_pos, 0.5)
		_draw_flow_label(src_pos, tgt_pos, wps, flow_watts, false, "", col,
			float(flow_est.get("volts", 0.0)), anchor)
	elif bool(conn.get("not_in_use", false)) and _zoom >= WIRE_LABEL_MIN_ZOOM:
		# a site feed into a house with its own service: drawn, carrying nothing (F-061 P4b)
		_draw_flow_label(src_pos, tgt_pos, wps, 0.0, false, "", col, 0.0, Vector2.INF, 0.0, "not in use")
	_draw_connection_waypoint_handles(conn, center)


# Flow-rate labels on wires (Test mode only — callers gate on `flowing`).
const WIRE_LABEL_MIN_ZOOM := 0.8
const WIRE_LABEL_FONT_PX := 10.0   # graph-space design size (× _zoom on draw)

## A wire's value text: "512 W · 48 V" electrical, "6.3 L/h" a typed
## resource, "" when nothing flows.
func _wire_value_text(value: float, is_resource: bool, kind: String, volts: float = 0.0) -> String:
	if is_resource:
		if value <= ResourceEdgeVis.FLOW_DEAD_RATE:
			return ""
		if kind == "sunlight" or kind == "wind":
			# Instantaneous SoI flux (kW), not a per-hour accumulation like
			# rain — omit the "/h" so the readout stays dimensionally honest.
			return UiText.num(value * 1000.0, "W")
		return "%s/h" % UiText.num(value, ResourceKinds.default_unit(kind))
	if value < WIRE_DEAD_W:
		return ""
	var txt := UiText.num(value, "W")
	# Volts alongside watts: on a DC wire the voltage is the thing that
	# changes with series/parallel wiring, and it is what decides whether a
	# controller or battery can accept the string at all.
	if volts > 0.5:
		txt += " · " + UiText.num(volts, "V")
	return txt


## The value text plus a built run's measured length (lens pills): a run that
## carries nothing right now still says how long it is.
func _wire_pill_text(value: float, is_resource: bool, kind: String, volts: float,
		length_m: float) -> String:
	if element_lens_on():
		var flux := ElementLens.amount_of(ResourceKinds.normalize_kind(kind), value, element_lens) if is_resource else 0.0
		return ElementLens.fmt_rate(flux, element_lens) if flux > 0.0 else ""
	var txt := _wire_value_text(value, is_resource, kind, volts)
	if length_m > 0.0:
		txt += (" · " if not txt.is_empty() else "") + ConduitLength.format(length_m)
	return txt


## Small readout pill at the wire midpoint: "512 W" / "1.20 kW" for electrical,
## "6.3 L/h" for typed resources; `length_m` > 0 appends the run's length.
func _draw_flow_label(src_pos: Vector2, tgt_pos: Vector2, wps: Array,
		value: float, is_resource: bool, kind: String, wire_col: Color,
		volts: float = 0.0, anchor: Vector2 = Vector2.INF, length_m: float = 0.0, text_override: String = "") -> void:
	if not wire_value_labels:
		return
	var txt := text_override if text_override != "" else _wire_pill_text(value, is_resource, kind, volts, length_m)
	if txt.is_empty():
		return

	var mid := anchor
	if mid == Vector2.INF:
		# Midpoint of the middle segment of the (src + waypoints + tgt)
		# polyline — robust for orthogonal / metro styles.
		var pts: Array = [src_pos] + wps + [tgt_pos]
		@warning_ignore("integer_division")
		var mid_seg: int = (pts.size() - 1) / 2
		mid = ((pts[mid_seg] as Vector2) + (pts[mini(mid_seg + 1, pts.size() - 1)] as Vector2)) * 0.5

	var fnt := UITheme.font("medium", true)
	var fs := maxi(7, int(round(WIRE_LABEL_FONT_PX * _zoom)))
	var ts := fnt.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pad := Vector2(5.0, 2.5) * _zoom
	var rect := Rect2(mid - ts * 0.5 - pad, ts + pad * 2.0)
	# Never stack pills on each other or on a card: six parallel wires into
	# one port used to pile six pills into an unreadable block. A pill that
	# would collide is dropped — the wire still shows its flow.
	for r: Rect2 in _label_rects:
		if r.intersects(rect):
			return
	for it: Dictionary in _visible_items():
		if _item_hit_rect(it).intersects(rect.grow(-1.0)):
			return
	_label_rects.append(rect)
	GraphCard._sb(self, rect, Color(0.04, 0.06, 0.11, 0.9), int(rect.size.y * 0.5),
		Color(wire_col.r, wire_col.g, wire_col.b, 0.55), 1)
	var txt_col := Color(
		lerpf(wire_col.r, 1.0, 0.45),
		lerpf(wire_col.g, 1.0, 0.45),
		lerpf(wire_col.b, 1.0, 0.45), 0.97)
	draw_string(fnt, Vector2(rect.position.x + pad.x, rect.get_center().y + fs * 0.36),
		I18n.t(txt), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, txt_col)


func _bezier_pos(from: Vector2, c1: Vector2, c2: Vector2, to: Vector2, t: float) -> Vector2:
	return from.bezier_interpolate(c1, c2, to, t)


## Sankey-style typed resource wire — width/color from ResourceEdgeVis; glow + flow cues.
func _draw_resource_wire_bezier(from: Vector2, from_tang: Vector2,
		to: Vector2, to_tang_in: Vector2,
		col: Color, width: float, flow_active: bool,
		reverse_chase: bool, curve_tension: float = 1.0,
		flow_rate: float = 0.0, resource_kind: String = "", sankey_scale: bool = true) -> void:
	var ctrl := _wire_bezier_controls(from, from_tang, to, to_tang_in, curve_tension)
	var c1: Vector2 = ctrl["c1"]
	var c2: Vector2 = ctrl["c2"]
	var gscale := ResourceEdgeVis.glow_scale(resource_kind, flow_rate, flow_active)
	var body_w := width if not sankey_scale else ResourceEdgeVis.body_width(width, gscale)

	_draw_bezier_stroke(from, c1, c2, to, 24,
		Color(col.r, col.g, col.b, col.a * 0.18), maxf(1.4, width * 0.6))
	_draw_bezier_stroke(from, c1, c2, to, 26, Color(0.01, 0.01, 0.03, 0.28), body_w + 2.0)
	if flow_active and gscale > 0.01:
		var glow_a := 0.08 + 0.14 * gscale
		_draw_bezier_stroke(from, c1, c2, to, 28,
			Color(col.r, col.g, col.b, glow_a), body_w + 2.4 + 2.6 * gscale)
	var core := Color(
		lerpf(col.r, 1.0, 0.16 * gscale),
		lerpf(col.g, 1.0, 0.14 * gscale),
		lerpf(col.b, 1.0, 0.10 * gscale),
		0.68 + 0.28 * gscale if flow_active else col.a)
	_draw_bezier_stroke(from, c1, c2, to, 32, core, maxf(1.8, body_w))
	if flow_active and gscale > 0.01:
		_draw_bezier_stroke(from, c1, c2, to, 32,
			Color(1.0, 1.0, 1.0, 0.12 + 0.18 * gscale), maxf(1.0, body_w * 0.22))
		_draw_resource_flow_arrows_bezier(from, c1, c2, to, col, body_w, reverse_chase, gscale)


## Radiant (sunlight / wind) wire — always rendered dashed + soft-glowing, never
## solid, to signal it's an OPTIONAL/AMBIENT link. Dash speed and glow scale with
## SoI flux (`flow_rate` in kW).
func _draw_radiant_wire_bezier(from: Vector2, from_tang: Vector2,
		to: Vector2, to_tang_in: Vector2, col: Color, width: float,
		flow_active: bool, curve_tension: float = 1.0, flow_rate: float = 0.0,
		res_kind: String = "sunlight") -> void:
	var ctrl := _wire_bezier_controls(from, from_tang, to, to_tang_in, curve_tension)
	var c1: Vector2 = ctrl["c1"]
	var c2: Vector2 = ctrl["c2"]
	var pixel_len := from.distance_to(to)
	var segs := _adaptive_segments(pixel_len, 30)
	var gscale := ResourceEdgeVis.glow_scale(
			res_kind, flow_rate, flow_active or flow_rate > ResourceEdgeVis.FLOW_DEAD_RATE)
	var dash_len: float = maxf(6.0 * _zoom, 2.0)
	var gap_len: float = maxf(5.0 * _zoom, 2.0)
	# Marching speed scales with flux intensity (idle = static dashes).
	var speed: float = 10.0 + 50.0 * gscale
	var offset: float = -_flow_phase * speed if (flow_active or gscale > 0.01) else 0.0
	var body_w: float = maxf(1.2, width * (0.85 + 0.55 * gscale))
	# Soft under-glow proportional to flux.
	if gscale > 0.01 and not _wire_lod_simplify:
		_draw_bezier_stroke_dashed(from, c1, c2, to, segs,
			Color(col.r, col.g, col.b, 0.10 + 0.18 * gscale),
			body_w + (4.0 + 8.0 * gscale) * _zoom, dash_len, gap_len, offset)
	var alpha: float = lerpf(0.38, 0.95, gscale) if gscale > 0.01 else 0.38
	_draw_bezier_stroke_dashed(from, c1, c2, to, segs,
		Color(col.r, col.g, col.b, alpha), body_w, dash_len, gap_len, offset)


## Multi-segment version of `_draw_radiant_wire_bezier` for waypointed links.
func _draw_radiant_wire_path(points: Array, end_tangents: Array,
		col: Color, width: float, flow_active: bool, curve_tension: float = 1.0,
		flow_rate: float = 0.0, res_kind: String = "sunlight") -> void:
	if points.size() < 2:
		return
	for seg: int in range(points.size() - 1):
		var from: Vector2 = points[seg] as Vector2
		var to: Vector2 = points[seg + 1] as Vector2
		var from_t: Vector2
		var to_t_out: Vector2
		if seg == 0:
			from_t = end_tangents[0] as Vector2 if end_tangents.size() > 0 else (to - from).normalized()
		else:
			from_t = (to - from).normalized()
		if seg == points.size() - 2:
			to_t_out = end_tangents[1] as Vector2 if end_tangents.size() > 1 else _incoming_tangent((to - from).normalized())
		else:
			to_t_out = (from - to).normalized()
		_draw_radiant_wire_bezier(from, from_t, to, to_t_out, col, width, flow_active, curve_tension, flow_rate, res_kind)


func _draw_resource_wire_path(points: Array, end_tangents: Array,
		col: Color, width: float, flow_active: bool,
		reverse_chase: bool, curve_tension: float = 1.0,
		flow_rate: float = 0.0, resource_kind: String = "", sankey_scale: bool = true) -> void:
	if points.size() < 2:
		return
	for seg: int in range(points.size() - 1):
		var from: Vector2 = points[seg] as Vector2
		var to: Vector2 = points[seg + 1] as Vector2
		var from_t: Vector2
		var to_t_out: Vector2
		if seg == 0:
			from_t = end_tangents[0] as Vector2 if end_tangents.size() > 0 else (to - from).normalized()
		else:
			from_t = (to - from).normalized()
		if seg == points.size() - 2:
			to_t_out = end_tangents[1] as Vector2 if end_tangents.size() > 1 else _incoming_tangent((to - from).normalized())
		else:
			to_t_out = (from - to).normalized()
		_draw_resource_wire_bezier(from, from_t, to, to_t_out, col, width, false,
				reverse_chase, curve_tension, flow_rate, resource_kind, sankey_scale)
	if flow_active:
		var sample_fn := func(t: float) -> Vector2:
			return _sample_wire_path(points, end_tangents, t, curve_tension)
		var gscale := ResourceEdgeVis.glow_scale(resource_kind, flow_rate, true)
		var body_w := width if not sankey_scale else ResourceEdgeVis.body_width(width, gscale)
		_draw_resource_flow_arrows_on_sample(sample_fn, col, body_w, reverse_chase, gscale)


func _draw_resource_wire_orthogonal_path(points: Array, end_tangents: Array,
		col: Color, width: float, flow_active: bool,
		reverse_chase: bool, curve_tension: float = 1.0,
		flow_rate: float = 0.0, resource_kind: String = "", sankey_scale: bool = true) -> void:
	if points.size() < 2:
		return
	var gscale := ResourceEdgeVis.glow_scale(resource_kind, flow_rate, flow_active)
	var body_w := width if not sankey_scale else ResourceEdgeVis.body_width(width, gscale)
	for i in range(points.size() - 1):
		var a: Vector2 = points[i] as Vector2
		var b: Vector2 = points[i + 1] as Vector2
		draw_line(a, b, Color(col.r, col.g, col.b, col.a * 0.18), maxf(1.4, width * 0.6))
		if flow_active and gscale > 0.01:
			var glow_a := 0.08 + 0.14 * gscale
			draw_line(a, b, Color(col.r, col.g, col.b, glow_a), body_w + 1.8 + 2.0 * gscale)
		draw_line(a, b, col, maxf(1.8, body_w))
	if flow_active and points.size() >= 2:
		var total := 0.0
		var segs: Array = []
		for i in range(points.size() - 1):
			var a: Vector2 = points[i] as Vector2
			var b: Vector2 = points[i + 1] as Vector2
			total += a.distance_to(b)
			segs.append({"a": a, "b": b, "len": total})
		if total < 1.0:
			return
		var sample_fn := func(t: float) -> Vector2:
			var dist := t * total
			for seg: Dictionary in segs:
				if dist <= float(seg.get("len", 0.0)):
					var seg_a: Vector2 = seg.get("a", Vector2.ZERO)
					var seg_b: Vector2 = seg.get("b", Vector2.ZERO)
					var seg_start_len: float = float(seg.get("len", 0.0)) - seg_a.distance_to(seg_b)
					var seg_len: float = maxf(seg_a.distance_to(seg_b), 0.001)
					var u: float = (dist - seg_start_len) / seg_len
					return seg_a.lerp(seg_b, clampf(u, 0.0, 1.0))
			return points[points.size() - 1] as Vector2
		_draw_resource_flow_arrows_on_sample(sample_fn, col, body_w, reverse_chase, gscale)


## Glow underlay + main stroke + moving chase (source → target; `reverse` when battery discharges).
func _draw_wire_bezier(from: Vector2, from_tang: Vector2,
		to: Vector2, to_tang_in: Vector2,
		col: Color, width: float, flow_active: bool,
		flow_watts: float, reverse_chase: bool, curve_tension: float = 1.0) -> void:
	var ctrl := _wire_bezier_controls(from, from_tang, to, to_tang_in, curve_tension)
	var c1: Vector2 = ctrl["c1"]
	var c2: Vector2 = ctrl["c2"]
	var gscale := _wire_glow_scale_from_watts(flow_watts)
	var body_w := maxf(2.2, width + 0.6 + gscale * 1.3)
	# One sampling of the curve for all four strokes (each used to re-sample
	# it), with the segment count following the wire's on-screen length.
	var approx_len := from.distance_to(c1) + c1.distance_to(c2) + c2.distance_to(to)
	var pts := _bezier_points(from, c1, c2, to, _adaptive_segments(approx_len, 34))
	if pts.size() >= 2:
		# Base depth stroke
		draw_polyline(pts, Color(0.01, 0.01, 0.03, 0.32), body_w + 2.4)
		# Colored glow
		var glow_alpha := (0.12 + 0.20 * gscale) if flow_active else 0.08
		draw_polyline(pts, Color(col.r, col.g, col.b, glow_alpha), body_w + 3.0 + 3.2 * gscale)
		# Main stroke
		var core := Color(lerpf(col.r, 1.0, 0.20 * gscale), lerpf(col.g, 1.0, 0.18 * gscale), lerpf(col.b, 1.0, 0.12 * gscale), 0.72 + 0.26 * gscale)
		draw_polyline(pts, core, body_w)
		# Hot inner line
		draw_polyline(pts, Color(1.0, 1.0, 1.0, 0.18 + 0.28 * gscale), maxf(1.0, body_w * 0.24))

	if flow_active:
		# Number of arrows scales with power (1–6) so high-wattage wires feel more alive
		var gscale_v2 := _wire_glow_scale_from_watts(flow_watts)
		var arrow_count := 3 + int(gscale_v2 * 3.0)
		var arrow_gap   := maxf(0.12, 0.22 - gscale_v2 * 0.07)
		var arrow_t     := fposmod(_flow_phase * 0.27, 1.0)
		if reverse_chase:
			arrow_t = 1.0 - arrow_t
		for i in arrow_count:
			var t := fposmod(arrow_t + float(i) * arrow_gap, 1.0)
			ResourceEdgeVis.draw_bezier_flow_arrow(
					self, from, c1, c2, to, t, col, body_w, reverse_chase, gscale_v2)


func _wire_chase_count(gscale: float) -> int:
	# High-speed / wire LOD: one lead dot. Otherwise power-scale only (no
	# timescale bonus — that used to *increase* draw cost at Max).
	if _wire_lod_simplify or _high_speed_lod:
		return 1
	return WIRE_CHASE_COUNT + int(gscale * 3.0)


## Multi-segment wire through optional waypoints (each segment is a cubic bezier).
func _draw_wire_path(points: Array, end_tangents: Array,
		col: Color, width: float, flow_active: bool,
		flow_watts: float, reverse_chase: bool, curve_tension: float = 1.0) -> void:
	if points.size() < 2:
		return
	for seg: int in range(points.size() - 1):
		var from: Vector2 = points[seg] as Vector2
		var to: Vector2 = points[seg + 1] as Vector2
		var from_t: Vector2
		var to_t_out: Vector2
		if seg == 0:
			from_t = end_tangents[0] as Vector2 if end_tangents.size() > 0 else (to - from).normalized()
		else:
			from_t = (to - from).normalized()
		if seg == points.size() - 2:
			to_t_out = end_tangents[1] as Vector2 if end_tangents.size() > 1 else _incoming_tangent((to - from).normalized())
		else:
			to_t_out = (from - to).normalized()
		_draw_wire_bezier(from, from_t, to, to_t_out, col, width, false, flow_watts, reverse_chase, curve_tension)
	if flow_active:
		_draw_bezier_path_chase(points, end_tangents, col, width, flow_watts, reverse_chase, curve_tension)


func _draw_bezier_path_chase(points: Array, end_tangents: Array,
		col: Color, width: float, flow_watts: float, reverse_chase: bool,
		curve_tension: float = 1.0) -> void:
	if points.size() < 2:
		return
	const SAMPLES := 48
	var total_len := 0.0
	var lengths: Array = [0.0]
	for i: int in range(1, SAMPLES + 1):
		var t0: float = float(i - 1) / float(SAMPLES)
		var t1: float = float(i) / float(SAMPLES)
		var p0: Vector2 = _sample_wire_path(points, end_tangents, t0, curve_tension)
		var p1: Vector2 = _sample_wire_path(points, end_tangents, t1, curve_tension)
		total_len += p0.distance_to(p1)
		lengths.append(total_len)
	if total_len < 1.0:
		return
	var gscale: float = _wire_glow_scale_from_watts(flow_watts)
	var chase_count: int = _wire_chase_count(gscale)
	var spacing := maxf(0.055, WIRE_CHASE_SPACING - gscale * 0.02)
	var t_base: float = fmod(_flow_phase * 0.34, 1.0)
	for s in chase_count:
		var t: float = t_base - float(s) * spacing
		if reverse_chase:
			t = 1.0 - t
		t = fposmod(t, 1.0)
		var dist_along := t * total_len
		var acc := 0.0
		var p0 := Vector2.ZERO
		var p1 := Vector2.ZERO
		var found := false
		for i: int in range(SAMPLES):
			var seg_len: float = float(lengths[i + 1]) - float(lengths[i])
			if acc + seg_len >= dist_along:
				var lt := (dist_along - acc) / maxf(seg_len, 0.001)
				var ta: float = float(i) / float(SAMPLES)
				var tb: float = float(i + 1) / float(SAMPLES)
				p0 = _sample_wire_path(points, end_tangents, lerpf(ta, tb, maxf(0.0, lt - 0.04)), curve_tension)
				p1 = _sample_wire_path(points, end_tangents, lerpf(ta, tb, lt), curve_tension)
				found = true
				break
			acc += seg_len
		if not found:
			continue
		var tail_fade := 1.0 - float(s) / float(chase_count)
		# `width` already carries zoom (see _render_connection).
		var wch_outer := maxf(3.5, width * (1.2 + 1.8 * gscale) + _zoom)
		draw_line(p0, p1, Color(col.r, col.g, col.b, (0.18 + 0.24 * gscale) * tail_fade), wch_outer)
		var a_ch := (0.60 + 0.40 * gscale) * tail_fade
		var wch := maxf(2.0, width * (0.9 + 1.5 * gscale) + 0.5 * _zoom)
		draw_line(p0, p1, Color(1, 0.99, 0.94, a_ch), wch)
		if s == 0:
			draw_line(p0, p1, Color(1, 1, 1, a_ch * 0.65), wch * 0.38)


func _orthogonal_leg(a: Vector2, b: Vector2, horiz_first: bool) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.append(a)
	if a.distance_to(b) < 1.0:
		out.append(b)
		return out
	if absf(a.x - b.x) < 1.5 or absf(a.y - b.y) < 1.5:
		out.append(b)
		return out
	if horiz_first:
		out.append(Vector2(b.x, a.y))
	else:
		out.append(Vector2(a.x, b.y))
	out.append(b)
	return out


func _build_orthogonal_polyline(points: Array, end_tangents: Array) -> PackedVector2Array:
	if points.size() < 2:
		return PackedVector2Array()
	var poly := PackedVector2Array()
	for seg: int in range(points.size() - 1):
		var a: Vector2 = points[seg] as Vector2
		var b: Vector2 = points[seg + 1] as Vector2
		var horiz := true
		if seg == 0 and end_tangents.size() > 0:
			var ft: Vector2 = end_tangents[0] as Vector2
			horiz = absf(ft.x) >= absf(ft.y)
		elif seg == points.size() - 2 and end_tangents.size() > 1:
			var tt: Vector2 = end_tangents[1] as Vector2
			horiz = absf(tt.x) >= absf(tt.y)
		var leg := _orthogonal_leg(a, b, horiz)
		for i: int in range(leg.size()):
			if poly.is_empty() or poly[poly.size() - 1].distance_to(leg[i]) > 0.5:
				poly.append(leg[i])
	return poly


func _round_polyline_corners(poly: PackedVector2Array, radius: float, arc_segments: int = 10) -> PackedVector2Array:
	if poly.size() < 3 or radius <= 1.0:
		return poly
	var out := PackedVector2Array()
	out.append(poly[0])
	for i: int in range(1, poly.size() - 1):
		var prev: Vector2 = poly[i - 1]
		var cur: Vector2 = poly[i]
		var nxt: Vector2 = poly[i + 1]
		var d1: Vector2 = (cur - prev).normalized()
		var d2: Vector2 = (nxt - cur).normalized()
		if absf(d1.dot(d2)) > 0.98:
			out.append(cur)
			continue
		var r: float = minf(radius, minf(prev.distance_to(cur) * 0.48, cur.distance_to(nxt) * 0.48))
		out.append(cur - d1 * r)
		for s: int in range(1, arc_segments + 1):
			var t: float = float(s) / float(arc_segments)
			var p1: Vector2 = cur - d1 * r
			var p2: Vector2 = cur + d2 * r
			# Quadratic ease for a smoother fillet than linear lerp.
			var ease_t := t * t * (3.0 - 2.0 * t)
			out.append(p1.lerp(p2, ease_t))
		out.append(cur + d2 * r)
	out.append(poly[poly.size() - 1])
	return out


func _draw_polyline_stroke(poly: PackedVector2Array, col: Color, line_w: float, segments_per_span: int = 1) -> void:
	if poly.size() < 2:
		return
	for i: int in range(poly.size() - 1):
		draw_line(poly[i], poly[i + 1], col, line_w)


func _draw_wire_orthogonal_path(points: Array, end_tangents: Array,
		col: Color, width: float, flow_active: bool,
		flow_watts: float, reverse_chase: bool, conn: Dictionary) -> void:
	var poly := _build_orthogonal_polyline(points, end_tangents)
	var radius_px := float(conn.get("_draw_corner_px",
			_conn_corner_radius_graph(conn) * _zoom))
	poly = _round_polyline_corners(poly, maxf(6.0, radius_px))
	var gscale: float = _wire_glow_scale_from_watts(flow_watts)
	var body_alpha: float = 0.60 + 0.40 * gscale
	var core := Color(
		lerpf(col.r, 1.0, 0.18 * gscale),
		lerpf(col.g, 1.0, 0.15 * gscale),
		lerpf(col.b, 1.0, 0.12 * gscale),
		body_alpha)
	if flow_active and flow_watts > WIRE_FLOW_FLOOR * 0.5:
		_draw_polyline_stroke(poly, Color(col.r, col.g, col.b, 0.14 * gscale), width + 6.0 * gscale)
	_draw_polyline_stroke(poly, core, maxf(1.2, width))
	if flow_active and poly.size() >= 2:
		_draw_polyline_chase(poly, col, width, flow_watts, reverse_chase)


func _draw_polyline_chase(poly: PackedVector2Array, _col: Color, width: float,
		flow_watts: float, reverse_chase: bool) -> void:
	var total_len := 0.0
	for i: int in range(poly.size() - 1):
		total_len += poly[i].distance_to(poly[i + 1])
	if total_len < 1.0:
		return
	var gscale: float = _wire_glow_scale_from_watts(flow_watts)
	var chase_count: int
	if _wire_lod_simplify:
		chase_count = 1
	else:
		var extra_dots := int(gscale * 2.0) + int(clampf(log(_sim_flow_mult + 1.0), 0.0, 3.0))
		chase_count = WIRE_CHASE_COUNT + extra_dots
	var spacing := maxf(0.06, WIRE_CHASE_SPACING - gscale * 0.02)
	var t_base: float = fmod(_flow_phase * 0.34, 1.0)
	for s in chase_count:
		var t: float = t_base - float(s) * spacing
		if reverse_chase:
			t = 1.0 - t
		t = fposmod(t, 1.0)
		var dist_along := t * total_len
		var acc := 0.0
		var p0 := Vector2.ZERO
		var p1 := Vector2.ZERO
		for i: int in range(poly.size() - 1):
			var seg_len := poly[i].distance_to(poly[i + 1])
			if acc + seg_len >= dist_along:
				var lt := (dist_along - acc) / maxf(seg_len, 0.001)
				p1 = poly[i].lerp(poly[i + 1], lt)
				p0 = poly[i].lerp(poly[i + 1], maxf(0.0, lt - 0.05))
				break
			acc += seg_len
		var tail_fade := 1.0 - float(s) / float(chase_count)
		# `width` already carries zoom (see _render_connection).
		var wch := maxf(2.0, width * (0.9 + 1.4 * gscale) + 0.5 * _zoom)
		draw_line(p0, p1, Color(1, 0.99, 0.94, (0.55 + 0.35 * gscale) * tail_fade), wch)
		if s == 0:
			draw_line(p0, p1, Color(1, 1, 1, 0.55 * tail_fade), wch * 0.42)


func _effective_waypoints_screen(conn: Dictionary, center: Vector2) -> Array:
	var wps := _waypoints_screen(conn, center)
	if not wps.is_empty():
		return wps
	var style := _effective_line_style(conn)
	if style == "metro" or style == "orthogonal":
		var sid := str(conn.get("source_item_id", ""))
		var tid := str(conn.get("target_item_id", ""))
		var pol := str(conn.get("polarity", "positive"))
		var src := _get_handle_info(sid, str(conn.get("source_handle_id", "")), center, tid, pol)
		var tgt := _get_get_handle_info_or_empty(tid, str(conn.get("target_handle_id", "")), center, sid, pol)
		if src.is_empty():
			src = _get_handle_info(sid, str(conn.get("source_handle_id", "")), center, tid, pol)
		if not src.is_empty() and not tgt.is_empty():
			var src_pos: Vector2 = src.get("pos", Vector2.ZERO)
			var tgt_pos: Vector2 = tgt.get("pos", Vector2.ZERO)
			var mid_y := (src_pos.y + tgt_pos.y) * 0.5
			var w1 := Vector2(src_pos.x, mid_y)
			var w2 := Vector2(tgt_pos.x, mid_y)
			return [w1, w2]
	return []


func _get_get_handle_info_or_empty(iid: String, hid: String, center: Vector2, skip_item: String, polarity: String) -> Dictionary:
	return _get_handle_info(iid, hid, center, skip_item, polarity)


func _draw_connection_waypoint_handles(conn: Dictionary, center: Vector2) -> void:
	if str(conn.get("id", "")) != selected_connection_id:
		return
	var wps := _effective_waypoints_screen(conn, center)
	var is_default := (_waypoints_screen(conn, center)).is_empty()
	for wp: Vector2 in wps:
		var r := maxf(5.0, 6.0 * _zoom)
		if view_mode == GraphSiteLayout.VIEW_ELEVATION:
			r = clampf(GraphSiteLayout.px_per_m(_zoom) * 0.22, 3.0, 7.0)
		if is_default:
			# Draw default waypoints as white dot handles with subtle glow
			draw_circle(wp, r + 3.0, Color(1.0, 1.0, 1.0, 0.22))
			draw_circle(wp, r, Color.WHITE)
			draw_circle(wp, r * 0.45, Color(0.06, 0.09, 0.17, 0.9))
		else:
			draw_circle(wp, r + 3.0, Color(C_PRIMARY.r, C_PRIMARY.g, C_PRIMARY.b, 0.22))
			draw_circle(wp, r, C_PRIMARY)
			draw_circle(wp, r * 0.45, Color(0.06, 0.09, 0.17, 0.9))


func _waypoint_hit(screen_pos: Vector2) -> Dictionary:
	# 3D view: the flat wires (and their bends) are not drawn.
	if _v3_on():
		return {}
	if selected_connection_id.is_empty() or model == null:
		return {}
	var conn := model.get_connection(selected_connection_id)
	if conn.is_empty():
		return {}
	var center := size * 0.5
	var wps: Array = _effective_waypoints_screen(conn, center)
	var pick_r := maxf(10.0, 12.0 * _zoom)
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		pick_r = clampf(GraphSiteLayout.px_per_m(_zoom) * 0.35, 8.0, 14.0)
	elif _touch_input_active():
		pick_r = maxf(pick_r, TOUCH_SEGMENT_PICK_MIN)
	for i: int in range(wps.size()):
		if (wps[i] as Vector2).distance_to(screen_pos) < pick_r:
			return {"conn_id": selected_connection_id, "index": i}
	return {}


func _add_waypoint_on_connection(conn_id: String, screen_pos: Vector2) -> void:
	if model == null:
		return
	var conn := model.get_connection(conn_id)
	if conn.is_empty():
		return
	var wps: Array = _waypoints_graph(conn)
	wps.append(_screen_to_graph(screen_pos))
	_set_waypoints_graph(conn_id, wps)


func _remove_waypoint(conn_id: String, index: int) -> void:
	if model == null or index < 0:
		return
	var conn := model.get_connection(conn_id)
	if conn.is_empty():
		return
	var wps: Array = _waypoints_graph(conn)
	if index >= wps.size():
		return
	wps.remove_at(index)
	_set_waypoints_graph(conn_id, wps)


func _connection_polyline_graph(conn: Dictionary) -> PackedVector2Array:
	var center := size * 0.5
	var sid: String = conn.get("source_item_id", "") as String
	var tid: String = conn.get("target_item_id", "") as String
	var pol: String = conn.get("polarity", "positive") as String
	var src := _get_handle_info(
		sid, conn.get("source_handle_id", "") as String, center, tid, pol)
	var tgt := _get_handle_info(
		tid, conn.get("target_handle_id", "") as String, center, sid, pol)
	if src.is_empty() or tgt.is_empty():
		return PackedVector2Array()
	var wps: Array = _waypoints_graph(conn)
	var pts: Array = [_screen_to_graph(src.get("pos", Vector2.ZERO) as Vector2)]
	for wp: Variant in wps:
		pts.append(wp as Vector2)
	pts.append(_screen_to_graph(tgt.get("pos", Vector2.ZERO) as Vector2))
	var tgt_t_out := (tgt.get("tangent", Vector2.RIGHT) as Vector2)
	return _build_orthogonal_polyline(
		pts, [src.get("tangent", Vector2.RIGHT) as Vector2, tgt_t_out])


func _connection_polyline_screen(conn: Dictionary, center: Vector2, apply_rounding: bool) -> PackedVector2Array:
	var sid: String = conn.get("source_item_id", "") as String
	var tid: String = conn.get("target_item_id", "") as String
	var pol: String = conn.get("polarity", "positive") as String
	var src := _get_handle_info(
		sid, conn.get("source_handle_id", "") as String, center, tid, pol)
	var tgt := _get_handle_info(
		tid, conn.get("target_handle_id", "") as String, center, sid, pol)
	if src.is_empty() or tgt.is_empty():
		return PackedVector2Array()
	var wps: Array = _waypoints_screen(conn, center)
	var pts: Array = [src.get("pos", Vector2.ZERO)] + wps + [tgt.get("pos", Vector2.ZERO)]
	var tgt_t_out := (tgt.get("tangent", Vector2.RIGHT) as Vector2)
	var poly := _build_orthogonal_polyline(
		pts, [src.get("tangent", Vector2.RIGHT) as Vector2, tgt_t_out])
	if apply_rounding:
		var r_px := float(conn.get("_draw_corner_px",
				_conn_corner_radius_graph(conn) * _zoom))
		poly = _round_polyline_corners(poly, maxf(6.0, r_px))
	return poly


func _connection_intersects_rect(conn: Dictionary, rect: Rect2, center: Vector2) -> bool:
	var sid: String = conn.get("source_item_id", "") as String
	var tid: String = conn.get("target_item_id", "") as String
	var pol: String = conn.get("polarity", "positive") as String
	var src := _get_handle_info(
		sid, conn.get("source_handle_id", "") as String, center, tid, pol)
	var tgt := _get_handle_info(
		tid, conn.get("target_handle_id", "") as String, center, sid, pol)
	if src.is_empty() or tgt.is_empty():
		return false
	
	var from: Vector2 = src["pos"]
	var to: Vector2 = tgt["pos"]
	if rect.has_point(from) or rect.has_point(to):
		return true
		
	var wps: Array = _waypoints_screen(conn, center)
	for wp in wps:
		if rect.has_point(wp as Vector2):
			return true
			
	var style: String = _effective_line_style(conn)
	if style == "orthogonal":
		var poly := _connection_polyline_screen(conn, center, true)
		for i in range(poly.size() - 1):
			if _rect_intersects_segment(rect, poly[i], poly[i+1]):
				return true
	elif style == "metro":
		var poly := _connection_polyline_screen(conn, center, false)
		for i in range(poly.size() - 1):
			if _rect_intersects_segment(rect, poly[i], poly[i+1]):
				return true
	else:
		# fallback rough check for bezier
		if _rect_intersects_segment(rect, from, to):
			return true
	
	return false

func _rect_intersects_segment(rect: Rect2, p1: Vector2, p2: Vector2) -> bool:
	if rect.has_point(p1) or rect.has_point(p2):
		return true
	var min_x = min(p1.x, p2.x)
	var max_x = max(p1.x, p2.x)
	var min_y = min(p1.y, p2.y)
	var max_y = max(p1.y, p2.y)
	if min_x > rect.end.x or max_x < rect.position.x or min_y > rect.end.y or max_y < rect.position.y:
		return false
	return true


func _point_segment_distance(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len2 := ab.length_squared()
	if len2 < 0.01:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / len2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


func _segment_is_horizontal(a: Vector2, b: Vector2) -> bool:
	return absf(a.y - b.y) <= absf(a.x - b.x)


func _ortho_segment_hit(screen_pos: Vector2) -> Dictionary:
	# 3D view: the flat wires (and their bends) are not drawn.
	if _v3_on():
		return {}
	if selected_connection_id.is_empty() or model == null:
		return {}
	var conn := model.get_connection(selected_connection_id)
	if conn.is_empty():
		return {}
	var style := _effective_line_style(conn)
	if style != "orthogonal" and style != "metro":
		return {}
	var center := size * 0.5
	var poly := _connection_polyline_screen(conn, center, false)
	if poly.size() < 2:
		return {}
	var pick_dist := 10.0
	if _touch_input_active():
		pick_dist = maxf(pick_dist, TOUCH_SEGMENT_PICK_MIN)
	var best_idx := -1
	var best_dist := pick_dist
	for i: int in range(poly.size() - 1):
		var p0: Vector2 = poly[i]
		var p1: Vector2 = poly[i + 1]
		var d := _point_segment_distance(screen_pos, p0, p1)
		if d < best_dist:
			best_dist = d
			best_idx = i
	if best_idx < 0:
		return {}
	return {
		"conn_id": selected_connection_id,
		"seg_index": best_idx,
		"horizontal": _segment_is_horizontal(poly[best_idx], poly[best_idx + 1]),
	}


func _begin_ortho_segment_drag(hit: Dictionary, screen_pos: Vector2) -> void:
	var conn_id: String = str(hit.get("conn_id", ""))
	var conn := model.get_connection(conn_id) if model != null else {}
	if conn.is_empty():
		return
	_ortho_seg_dragging = true
	_ortho_seg_drag_conn = conn_id
	_ortho_seg_drag_idx = int(hit.get("seg_index", -1))
	_ortho_seg_drag_horiz = bool(hit.get("horizontal", true))
	_ortho_drag_poly_start = _connection_polyline_graph(conn)
	_ortho_drag_start_graph = _screen_to_graph(screen_pos)
	_touch_interaction = "ortho_seg"


func _apply_ortho_segment_drag(screen_pos: Vector2) -> void:
	if model == null or _ortho_seg_drag_idx < 0 or _ortho_drag_poly_start.size() < 2:
		return
	var conn := model.get_connection(_ortho_seg_drag_conn)
	if conn.is_empty():
		return
	var graph_pos := _screen_to_graph(screen_pos)
	var delta := graph_pos - _ortho_drag_start_graph
	var poly := _ortho_drag_poly_start.duplicate()
	var i := _ortho_seg_drag_idx
	if i >= poly.size() - 1:
		return
	if _ortho_seg_drag_horiz:
		var dy := delta.y
		poly[i].y = _ortho_drag_poly_start[i].y + dy
		poly[i + 1].y = _ortho_drag_poly_start[i + 1].y + dy
	else:
		var dx := delta.x
		poly[i].x = _ortho_drag_poly_start[i].x + dx
		poly[i + 1].x = _ortho_drag_poly_start[i + 1].x + dx
	_set_waypoints_graph(_ortho_seg_drag_conn, _extract_waypoints_from_poly(poly))


func _extract_waypoints_from_poly(poly: PackedVector2Array) -> Array:
	if poly.size() < 3:
		return []
	var wps: Array = []
	for i: int in range(1, poly.size() - 1):
		var prev: Vector2 = poly[i - 1]
		var cur: Vector2 = poly[i]
		var nxt: Vector2 = poly[i + 1]
		var d1: Vector2 = (cur - prev).normalized()
		var d2: Vector2 = (nxt - cur).normalized()
		if absf(d1.dot(d2)) < 0.98:
			wps.append(cur)
	return wps


func _sample_wire_path(points: Array, end_tangents: Array, t_global: float,
		curve_tension: float = 1.0) -> Vector2:
	if points.size() < 2:
		return points[0] as Vector2 if points.size() > 0 else Vector2.ZERO
	var segs := points.size() - 1
	var t_seg := t_global * float(segs)
	var seg := int(floor(t_seg))
	seg = clampi(seg, 0, segs - 1)
	var local_t := t_seg - float(seg)
	var from: Vector2 = points[seg] as Vector2
	var to: Vector2 = points[seg + 1] as Vector2
	var from_t: Vector2
	var to_t_out: Vector2
	if seg == 0:
		from_t = end_tangents[0] as Vector2 if end_tangents.size() > 0 else (to - from).normalized()
	else:
		from_t = (to - from).normalized()
	if seg == segs - 1:
		to_t_out = end_tangents[1] as Vector2 if end_tangents.size() > 1 else _incoming_tangent((to - from).normalized())
	else:
		to_t_out = (from - to).normalized()
	var ctrl := _wire_bezier_controls(from, from_t, to, to_t_out, curve_tension)
	return from.bezier_interpolate(ctrl["c1"], ctrl["c2"], to, local_t)


## Solid polyline along cubic bezier
func _draw_bezier_stroke(
		from: Vector2, c1: Vector2, c2: Vector2, to: Vector2, segments: int, col: Color, line_w: float) -> void:
	var pts := _bezier_points(from, c1, c2, to, segments)
	if pts.size() >= 2:
		draw_polyline(pts, col, line_w)


## The curve as a polyline (sub-pixel steps dropped). One draw_polyline per
## stroke instead of a draw_line per segment: a freeform wire is four strokes,
## and 76 wires at ~32 segments each was ~10 000 draw calls a frame.
func _bezier_points(from: Vector2, c1: Vector2, c2: Vector2, to: Vector2, segments: int) -> PackedVector2Array:
	var pts := PackedVector2Array()
	pts.resize(segments + 1)
	pts[0] = from
	var n := 1
	var prev := from
	for i in range(1, segments + 1):
		var p: Vector2 = from.bezier_interpolate(c1, c2, to, float(i) / float(segments))
		if prev.distance_squared_to(p) < 0.1 and i < segments:
			continue
		pts[n] = p
		n += 1
		prev = p
	pts.resize(n)
	return pts


## Dashed variant of `_draw_bezier_stroke` — walks cumulative screen-space
## distance along the curve so dash/gap length stay constant regardless of
## curve length or segment count. `offset` (px) shifts the pattern; feed a
## time-varying offset for a "marching" animation (used by radiant wires).
func _draw_bezier_stroke_dashed(from: Vector2, c1: Vector2, c2: Vector2, to: Vector2,
		segments: int, col: Color, line_w: float,
		dash_len: float, gap_len: float, offset: float = 0.0) -> void:
	var period := maxf(dash_len + gap_len, 0.001)
	var prev: Vector2 = from
	var dist_walked := offset
	for i in range(1, segments + 1):
		var t: float = float(i) / float(segments)
		var p: Vector2 = from.bezier_interpolate(c1, c2, to, t)
		var seg_len := prev.distance_to(p)
		if seg_len < 0.05:
			continue
		if fposmod(dist_walked, period) < dash_len:
			draw_line(prev, p, col, line_w)
		dist_walked += seg_len
		prev = p


func _array_compound_handle_override(item: Dictionary, handle_id: String) -> Dictionary:
	if item.is_empty() or str(item.get("type", "")) != "compound":
		return {}
	if not GraphSolarArrays.is_solar_array(item):
		return {}
	if handle_id in ["positive", "negative"]:
		return {}
	# Legacy multi-port handles collapse to one bus per polarity (+ left).
	if handle_id.contains("negative"):
		return {"rx": 0.67, "ry": 1.0}
	if handle_id.contains("positive") or handle_id.contains("pv"):
		return {"rx": 0.33, "ry": 1.0}
	return {}


const _HANDLE_ID_ALIASES := {
	"pv-positive": "pvPositive",
	"pv-negative": "pvNegative",
	"pv_positive": "pvPositive",
	"pv_negative": "pvNegative",
	"battery-positive": "batteryPositive",
	"battery-negative": "batteryNegative",
	"battery_positive": "batteryPositive",
	"battery_negative": "batteryNegative",
	"ac-output": "acOutput",
	"ac_output": "acOutput",
}


func _normalize_handle_id(handle_id: String) -> String:
	return str(_HANDLE_ID_ALIASES.get(handle_id, handle_id))


func _is_battery_type(itype: String) -> bool:
	return itype == "battery" or itype == "smartbattery"


func _is_generator_type(itype: String) -> bool:
	return itype == "panel" or itype == "wind" or itype == "hydro"


func _controller_handle_candidates(handle_id: String, peer_type: String,
		conn_polarity: String) -> Array:
	var out: Array = [_normalize_handle_id(handle_id)]
	if handle_id.is_empty():
		return out
	if _is_battery_type(peer_type):
		if handle_id in _CTRL_BAT_POS_KEYS or conn_polarity == "positive":
			out.append("batteryPositive")
		if handle_id in _CTRL_BAT_NEG_KEYS or conn_polarity == "negative":
			out.append("batteryNegative")
	elif _is_generator_type(peer_type):
		if handle_id in _CTRL_POS_KEYS or conn_polarity == "positive":
			out.append("pvPositive")
		if handle_id in _CTRL_NEG_KEYS or conn_polarity == "negative":
			out.append("pvNegative")
	return out


# Built once (they were four fresh arrays per wire end per draw).
const _CTRL_POS_KEYS := ["positive", "pv-positive", "pv_positive"]
const _CTRL_NEG_KEYS := ["negative", "pv-negative", "pv_negative"]
const _CTRL_BAT_POS_KEYS := ["positive", "pv-positive", "pv_positive", "battery-positive", "battery_positive"]
const _CTRL_BAT_NEG_KEYS := ["negative", "pv-negative", "pv_negative", "battery-negative", "battery_negative"]


func _lookup_handle_fraction(item: Dictionary, handle_id: String) -> Dictionary:
	for h: Dictionary in (item.get("handles", []) as Array):
		if h.get("id", "") == handle_id:
			if h.has("angle_rad"):
				GraphHubPorts.migrate_handle(h)
				return {
					"rx": float(h.get("rx", 0.5)),
					"ry": float(h.get("ry", 0.5)),
					"angle_rad": float(h.get("angle_rad", 0.0)),
					"hub": true,
				}
			if h.has("rx"):
				return {"rx": float(h["rx"]), "ry": float(h["ry"])}
			var iw := float(item.get("width", 120.0))
			var ih := float(item.get("height", 90.0))
			return {
				"rx": float(h.get("x", 0.0)) / maxf(1.0, iw),
				"ry": float(h.get("y", 0.0)) / maxf(1.0, ih),
			}
	for h: Dictionary in _resolved_handles(item):
		if h.get("id", "") == handle_id:
			if h.has("angle_rad"):
				return {
					"rx": float(h.get("rx", 0.5)),
					"ry": float(h.get("ry", 0.5)),
					"angle_rad": float(h.get("angle_rad", 0.0)),
					"hub": true,
				}
			return {"rx": float(h.get("rx", 0.5)), "ry": float(h.get("ry", 0.5))}
	return {}


## Returns {pos: Vector2, tangent: Vector2} for a named handle on an item,
## or {} if the item or handle cannot be found.
func _get_handle_info(item_id: String, handle_id: String,
		center: Vector2, peer_item_id: String = "",
		conn_polarity: String = "") -> Dictionary:
	if model == null or item_id.is_empty() or handle_id.is_empty():
		return {}
	# Per draw, each wire end is resolved once and shared by the bundle plan,
	# the wire draw and the labels. The dict is SHARED: a caller that adjusts
	# pos/tangent (hub ends, physical views in _render_connection) copies first.
	if _draw_cache_active:
		var key := "%s|%s|%s|%s" % [item_id, handle_id, peer_item_id, conn_polarity]
		var hit: Variant = _hinfo_cache.get(key)
		if hit == null:
			hit = _get_handle_info_uncached(item_id, handle_id, center, peer_item_id, conn_polarity)
			_hinfo_cache[key] = hit
		return hit
	return _get_handle_info_uncached(item_id, handle_id, center, peer_item_id, conn_polarity)


func _get_handle_info_uncached(item_id: String, handle_id: String,
		center: Vector2, peer_item_id: String = "",
		conn_polarity: String = "") -> Dictionary:
	var item := model.get_item(item_id)
	if item.is_empty():
		return {}

	# Pinned PBIs live on the fixed top bar — route their port to the pill tab so
	# connection wires anchor to the bar instead of a hidden graph-space node.
	if _pbi_pinned_active() and str(item.get("type", "")) == "pbi":
		var pill: Dictionary = _pbi_pill_rects.get(item_id, {}) as Dictionary
		if not pill.is_empty():
			var pport: Dictionary = pill.get("port", {}) as Dictionary
			return {
				"pos":     pport.get("pos", Vector2.ZERO) as Vector2,
				"tangent": pport.get("tangent", Vector2(0.0, 1.0)) as Vector2,
			}

	var tl    := _item_screen_tl(item, center)
	var sz    := _item_screen_size(item)
	var itype := item.get("type", "generic") as String
	var peer_type := ""
	if not peer_item_id.is_empty():
		peer_type = str(model.get_item(peer_item_id).get("type", ""))

	var candidates: Array = [handle_id]
	if itype == "controller" and not peer_type.is_empty():
		candidates = _controller_handle_candidates(handle_id, peer_type, conn_polarity)
	else:
		candidates = [_normalize_handle_id(handle_id)]

	var rx := 0.5
	var ry := 0.5
	var angle_rad := NAN
	var found := false
	for cand_v: Variant in candidates:
		var cand: String = _normalize_handle_id(str(cand_v))
		var frac: Dictionary = _lookup_handle_fraction(item, cand)
		if frac.is_empty():
			continue
		rx = float(frac.get("rx", 0.5))
		ry = float(frac.get("ry", 0.5))
		if frac.has("angle_rad"):
			angle_rad = float(frac.get("angle_rad", 0.0))
		found = true
		break

	if not found:
		return {}
	var arr_override := _array_compound_handle_override(item, handle_id)
	if not arr_override.is_empty():
		rx = float(arr_override.get("rx", rx))
		ry = float(arr_override.get("ry", ry))
		angle_rad = NAN

	if GraphHubPorts.is_hub_type(itype) and not is_nan(angle_rad):
		return {
			"pos":     GraphHubPorts.screen_pos_on_circle(tl, sz, angle_rad),
			"tangent": GraphHubPorts.outward_tangent(angle_rad),
		}

	return {
		"pos":     tl + Vector2(sz.x * rx, sz.y * ry),
		"tangent": _tangent_from_rx_ry(rx, ry),
	}


## Human-readable port hint for hover tooltips: "AC Power OUT", "Water IN",
## "PV DC + IN" — name + direction only, never raw item/handle ids.
func port_hover_text(item_id: String, handle_id: String, pol: String,
		rk: String) -> String:
	var itype := ""
	if model != null:
		itype = str(model.get_item(item_id).get("type", ""))
	var hid := handle_id.to_lower()
	var dir := ""
	if hid.find("out") != -1:
		dir = "OUT"
	elif hid.find("in") != -1:
		dir = "IN"
	var name := ""
	match pol:
		"resource":
			name = ResourceKinds.display_name(ResourceKinds.normalize_kind(rk)) \
				if not rk.is_empty() else "Resource"
		"ac":
			name = "AC Power"
			if dir.is_empty():
				dir = "OUT"
		"pv":
			name = "PV String"
		"positive", "smart_battery":
			name = "DC +"
		"negative":
			name = "DC −"
		_:
			name = handle_id.capitalize()
	# Context: a controller's pv* ports RECEIVE the string; its battery* ports
	# are the (bidirectional) bank terminals; generator DC terminals produce.
	if hid.begins_with("pv") and (pol == "positive" or pol == "negative"):
		name = "PV %s" % name
		if dir.is_empty():
			dir = "IN"
	elif hid.begins_with("battery"):
		name = "Battery %s" % name
	elif dir.is_empty() and (pol == "positive" or pol == "negative") \
			and itype in ["panel", "wind", "hydro", "csp"]:
		dir = "OUT"
	return ("%s %s" % [name, dir]).strip_edges()


## Infers the outgoing tangent direction from a handle's fractional position.
## Ambient "documentary" inputs: sunlight into a panel / grow bed, wind into a
## turbine. The sim NEVER requires these wires — the resource is ambient across
## the whole Sphere of Influence and reaches every receiver regardless (see
## solar_pbi_selftest) — so an always-on dot is pure clutter competing with the
## DC ports that DO carry the circuit. Hidden by default; revealed when the
## node is selected (so the wire stays drawable) or already wired.
static func is_ambient_doc_handle(itype: String, handle_id: String) -> bool:
	match itype:
		"panel", "plant":
			return handle_id == "sunlight_in"
		"wind":
			return handle_id == "wind_in"
	return false


## One pass over the connections instead of a per-node wired scan (that would
## be O(nodes x connections) every frame / every mouse move). Rebuilt at the
## top of _draw() and of _port_at_screen, so it is never more than one frame
## stale for either the visual or the hit-test path.
func _refresh_ambient_wired_ports() -> void:
	_ambient_wired_ports.clear()
	if model == null:
		return
	for conn: Dictionary in model.connections:
		if str(conn.get("polarity", "")) != "resource":
			continue
		var kind := ResourceKinds.normalize_kind(str(conn.get("resource_type", "")))
		if kind != "sunlight" and kind != "wind":
			continue
		_ambient_wired_ports["%s|%s" % [
			str(conn.get("source_item_id", "")), str(conn.get("source_handle_id", ""))]] = true
		_ambient_wired_ports["%s|%s" % [
			str(conn.get("target_item_id", "")), str(conn.get("target_handle_id", ""))]] = true


## True when an ambient documentary port should be drawn AND grabbable. The two
## must agree: an invisible-but-live port would silently steal the drag that was
## meant to move the node.
func _ambient_doc_handle_shown(item: Dictionary, handle_id: String) -> bool:
	var iid := str(item.get("id", ""))
	if iid == selected_item_id or selected_item_ids.has(iid):
		return true
	return _ambient_wired_ports.has("%s|%s" % [iid, handle_id])


func _tangent_from_rx_ry(rx: float, ry: float) -> Vector2:
	if rx <= 0.01:   return Vector2(-1.0,  0.0)  # left edge
	if rx >= 0.99:   return Vector2( 1.0,  0.0)  # right edge
	if ry <= 0.01:   return Vector2( 0.0, -1.0)  # top edge
	if ry >= 0.99:   return Vector2( 0.0,  1.0)  # bottom edge
	# Interior port (not on an edge): face the nearest edge rather than always
	# assuming RIGHT, so vertically-placed interior ports still route up/down.
	var d_left := rx
	var d_right := 1.0 - rx
	var d_top := ry
	var d_bottom := 1.0 - ry
	var m := minf(minf(d_left, d_right), minf(d_top, d_bottom))
	if m == d_top:      return Vector2( 0.0, -1.0)
	if m == d_bottom:   return Vector2( 0.0,  1.0)
	if m == d_left:     return Vector2(-1.0,  0.0)
	return Vector2(1.0, 0.0)


## Hit-tests connections by sampling each bezier. Returns the first connection
## whose curve passes within PICK_DIST pixels of screen_pos, or {}.
func _connection_at_screen(screen_pos: Vector2) -> Dictionary:
	if model == null:
		return {}
	# 3D view: the wires drawn are curves through the inside, not the
	# beziers this picks.
	if _v3_on():
		return {}
	# Pin mode: the 3D conduits in the picture are the wires (spatial pick).
	if _pins_mode_active():
		return {}
	# Site prefer_3d / none: schematic wires don't steal 3D conduit picks.
	if view_mode == GraphSiteLayout.VIEW_SITE and site_wire_mode != "metro":
		return {}
	# Elevation with live SoI CT: prefer world conduits over 2D bezier hits.
	if view_mode == GraphSiteLayout.VIEW_ELEVATION and soi_preview_service != null \
			and is_instance_valid(soi_preview_service) \
			and bool(soi_preview_service.get("active")):
		return {}
	var pick_base := 8.0
	var center := size * 0.5

	for conn: Dictionary in _visible_connections():
		var sid: String = conn.get("source_item_id", "") as String
		var tid: String = conn.get("target_item_id", "") as String
		var pol: String = conn.get("polarity", "positive") as String
		# A thick flow ribbon is picked across its whole width.
		var PICK_DIST := maxf(pick_base, float(_ribbon_w_cache.get(str(conn.get("id", "")), 0.0)) * 0.5 + 2.0)
		var src := _get_handle_info(
			sid, conn.get("source_handle_id", "") as String, center, tid, pol)
		var tgt := _get_handle_info(
			tid, conn.get("target_handle_id", "") as String, center, sid, pol)
		if src.is_empty() or tgt.is_empty():
			continue

		var from:  Vector2 = src["pos"]
		var to:    Vector2 = tgt["pos"]
		var tgt_t_out := (tgt.get("tangent", Vector2.RIGHT) as Vector2)
		var wps: Array = _waypoints_screen(conn, center)
		var style: String = _effective_line_style(conn)
		var curve_t := _conn_curve_tension(conn)
		var hit := false
		# Bundled ends: the curve starts at the fan tooth, as drawn; the comb
		# itself is picked as its own short polyline.
		var bundle: Dictionary = _bundle_plan.get(str(conn.get("id", "")), {}) as Dictionary
		if not bundle.is_empty() and style != "metro" and style != "orthogonal":
			for side: String in ["src", "tgt"]:
				if not bundle.has(side):
					continue
				var stub := GraphWireBundles.stub_points(bundle[side])
				for i: int in range(stub.size() - 1):
					if _point_segment_distance(screen_pos, stub[i], stub[i + 1]) < PICK_DIST * 0.6:
						hit = true
				if side == "src":
					from = (bundle[side] as Dictionary)["tooth"]
				else:
					to = (bundle[side] as Dictionary)["tooth"]
		if style == "orthogonal":
			var poly := _connection_polyline_screen(conn, center, true)
			for i: int in range(poly.size() - 1):
				for s: int in range(9):
					var t: float = float(s) / 8.0
					if _point_segment_distance(
							screen_pos, poly[i], poly[i].lerp(poly[i + 1], t)) < PICK_DIST:
						hit = true
						break
				if hit:
					break
		elif style == "metro":
			var poly := PackedVector2Array()
			if wps.size() == 0:
				var mid_y := (from.y + to.y) * 0.5
				poly.append(from)
				poly.append(Vector2(from.x, mid_y))
				poly.append(Vector2(to.x, mid_y))
				poly.append(to)
			else:
				poly.append(from)
				for wp in wps:
					poly.append(wp as Vector2)
				poly.append(to)
			for i: int in range(poly.size() - 1):
				for s: int in range(9):
					var t: float = float(s) / 8.0
					if _point_segment_distance(
							screen_pos, poly[i], poly[i].lerp(poly[i + 1], t)) < PICK_DIST:
						hit = true
						break
				if hit:
					break
		elif wps.is_empty():
			var ctrl := _wire_bezier_controls(
				from, src.get("tangent", Vector2.RIGHT) as Vector2, to, tgt_t_out, curve_t)
			for i in range(17):
				var t := float(i) / 16.0
				if from.bezier_interpolate(ctrl["c1"], ctrl["c2"], to, t).distance_to(screen_pos) < PICK_DIST:
					hit = true
					break
		else:
			var pts: Array = [from] + wps + [to]
			for i in range(33):
				var t := float(i) / 32.0
				if _sample_wire_path(pts, [src.get("tangent", Vector2.RIGHT), tgt_t_out], t, curve_t).distance_to(screen_pos) < PICK_DIST:
					hit = true
					break
		if hit:
			return conn
	return {}


# ---------------------------------------------------------------------------
# Drawing — top-level dispatch
# ---------------------------------------------------------------------------

## Alpha for the canvas background — driven by the graph view transparency
## slider historically; now also lowered when the live SoI preview is on.
var canvas_bg_alpha: float = 1.0
## When true, skip the filled SoI disc (live SubViewport shows through) and
## only draw the ring / elevation guide.
var soi_live_preview: bool = false
## Set by SystemGraphView when Elevation asks for the 3D section (before the
## first frame lands) — see _elev_exaggeration_draw.
var elev_3d_requested: bool = false

## Set by SystemGraphView after the SoI preview service is created. When the
## preview camera is orbited (tilted off the default top-down / side-on pose)
## in Site/Elevation, the camera becomes the projection authority so chips and
## wires track the orbit; otherwise the proven 2D disc projection is used.
var soi_preview_service = null

## Reveal fade after the SoI SubViewport's first rendered frame (started by
## graph_soi_preview_service._on_first_preview_frame): the backdrop cross-fades
## out over the fresh terrain instead of popping. One draw_circle per frame for
## a quarter second — removable polish, never load-bearing.
const SOI_REVEAL_MS := 250
var _soi_reveal_start_ms: int = -1


func begin_soi_reveal() -> void:
	_soi_reveal_start_ms = Time.get_ticks_msec()
	queue_redraw()


func _draw_soi_reveal_fade(fill: Color) -> void:
	if _soi_reveal_start_ms < 0:
		return
	var t := float(Time.get_ticks_msec() - _soi_reveal_start_ms) / float(SOI_REVEAL_MS)
	if t >= 1.0:
		_soi_reveal_start_ms = -1
		return
	var fade := Color(fill.r, fill.g, fill.b, fill.a * (1.0 - t))
	if view_mode == GraphSiteLayout.VIEW_ELEVATION \
			or (view_mode == GraphSiteLayout.VIEW_SITE and soi_live_preview):
		# The section / plan fills its panel — fade the whole window, not a disc.
		draw_rect(Rect2(Vector2.ZERO, size), fade)
		queue_redraw()
		return
	var disc := get_soi_disc_layout()
	var origin: Vector2 = disc.get("origin", size * 0.5)
	var r := maxf(float(disc.get("radius_px", 0.0)), 1.0)
	draw_circle(origin, r, fade)
	queue_redraw()


## Pan the canvas so the ground under the pointer follows it. On a north-up,
## straight-down plan that is the plain pixel delta; on a ROTATED or TILTED
## plan the camera's rays decide — both pointer positions are intersected with
## the focus plane and the view moves by the ground difference, so a drag
## always carries the map the way the hand moves (it used to move east/south
## in screen space whatever the plan's heading). Freeform keeps the delta.
func _site_pan_by_pixels(from_px: Vector2, to_px: Vector2) -> void:
	if view_mode == GraphSiteLayout.VIEW_SITE and _phys_camera_projection_active() \
			and soi_preview_service.has_method("is_phys_orbited") \
			and bool(soi_preview_service.call("is_phys_orbited")) \
			and soi_preview_service.has_method("canvas_to_world_on_plane"):
		var look: Vector3 = soi_preview_service.get("_cam_look") as Vector3
		var a: Variant = soi_preview_service.call("canvas_to_world_on_plane", from_px, look, Vector3.UP)
		var b: Variant = soi_preview_service.call("canvas_to_world_on_plane", to_px, look, Vector3.UP)
		if a is Vector3 and b is Vector3:
			var d := (b as Vector3) - (a as Vector3)
			var s := GraphSiteLayout.px_per_m(_zoom)
			# Clamp so a ray grazing the horizon can't fling the view.
			var step := Vector2(d.x, d.z) * s
			if step.length() < size.length() * 4.0:
				_pan += step
				if soi_preview_service.has_method("sync_camera_now"):
					soi_preview_service.call("sync_camera_now")
				return
	_pan += to_px - from_px


## True when the SoI preview camera should drive physical-view projection.
## Elevation section: always (locks 2D DEM/pond/ports to the CT camera).
## Site Plan: whenever the live top-down preview is active (orbited or not),
## so overlays track tilt instead of sticking to flat disc math.
func _phys_camera_projection_active() -> bool:
	if not _is_physical_view():
		return false
	if soi_preview_service == null or not is_instance_valid(soi_preview_service):
		return false
	if not soi_preview_service.has_method("is_projection_authority"):
		return false
	if not bool(soi_preview_service.call("is_projection_authority")):
		return false
	if view_mode == GraphSiteLayout.VIEW_ELEVATION \
			and soi_preview_service.has_method("is_section_mode") \
			and bool(soi_preview_service.call("is_section_mode")):
		return true
	if view_mode == GraphSiteLayout.VIEW_SITE and soi_live_preview:
		return true
	return bool(soi_preview_service.call("is_phys_orbited"))


## Vertical exaggeration used for flat (non-camera) elev mapping.
##
## Forced to 1× whenever a CAMERA is the projection authority — not merely when
## `soi_live_preview` is on. The whole premise of the cross-section is that the 2D
## overlay sits ON the 3D image, and the projected conduit polylines go through
## that camera at 1×; stretching the chips and schematic wires 5× against an
## unstretched backdrop can never register, which is one of the reasons a penstock
## drew in a different place in elevation than in 3D.
func _elev_exaggeration_draw() -> float:
	# `elev_3d_requested` (set by the view when it asks for the 3D section) and
	# not only "the first frame has landed": otherwise the overlay drew at 5×
	# through the soft-boot window and jumped to 1× when the image appeared,
	# and _ensure_elev_anchor's pan migration ran at the wrong scale.
	if view_mode == GraphSiteLayout.VIEW_ELEVATION \
			and (elev_3d_requested or soi_live_preview or _phys_camera_projection_active()):
		return 1.0
	return maxf(elevation_exaggeration, 0.001)


## World-space centre of a placed physical item.
##
## For a PROP-BOUND item this is the same anchor the 3D conduit builder terminates
## its pipes at (ConduitManager.anchor_global_for_item — port on the model, else a
## tagged conduit_anchor, else the mesh centre), so the 2D overlay and the 3D run
## agree BY CONSTRUCTION rather than by two code paths happening to match. Falls
## back to SoI centre + site metres + elevation_m for everything unbound.
func _phys_item_world_center(item: Dictionary) -> Vector3:
	var id := str(item.get("id", ""))
	if _draw_cache_active and _conn_anchor_cache.has(id):
		return _conn_anchor_cache[id] as Vector3
	# Across draws too (Site Plan redraws at 20 Hz; a bound item's anchor is
	# a conduit-manager lookup): kept until a person edits the model (a pin
	# drag writes every motion) or ANCHOR_TTL_MS passes (a driven vehicle).
	var now := Time.get_ticks_msec()
	var rev := 0
	if model != null:
		rev = hash([model.struct_rev, model.user_rev])
	if rev != _anchor_rev or now - _anchor_stamp_ms > ANCHOR_TTL_MS:
		_anchor_rev = rev
		_anchor_stamp_ms = now
		_anchor_cache.clear()
	var out: Vector3
	if _anchor_cache.has(id):
		out = _anchor_cache[id]
	else:
		out = _phys_item_world_center_uncached(item)
		if not id.is_empty():
			_anchor_cache[id] = out
	if _draw_cache_active and not id.is_empty():
		_conn_anchor_cache[id] = out
	return out


var _anchor_cache: Dictionary = {}
var _anchor_rev := 0
var _anchor_stamp_ms := 0
const ANCHOR_TTL_MS := 500


func _phys_item_world_center_uncached(item: Dictionary) -> Vector3:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	if not str(specs.get("bound_prop_id", "")).is_empty():
		var tree := get_tree()
		if tree != null:
			var anchor := ConduitManager.anchor_global_for_item(
					item, tree, "", _cached_scene_main())
			if is_finite(anchor.x) and is_finite(anchor.y) and is_finite(anchor.z):
				return anchor
	var site := GraphSiteLayout.site_xz(item)
	var elev := _elevation_m_for_item(item)
	var c := Vector3.ZERO
	var soi := _cached_autoload("/root/SoiService")
	if soi != null and soi.has_method("world_center"):
		c = soi.call("world_center")
	return Vector3(c.x + site.x, elev, c.z + site.y)


## Main scene node for anchor resolution — a PlacedPropRuntime lookup per item per
## draw is exactly the cost this file guards against elsewhere, so the walk up is
## memoized for the pass.
func _cached_scene_main() -> Node:
	if _draw_main_cached != null and is_instance_valid(_draw_main_cached):
		return _draw_main_cached
	var n: Node = self
	while n != null:
		if n.has_method("_get_scene_main_node"):
			_draw_main_cached = n.call("_get_scene_main_node") as Node
			if _draw_main_cached != null:
				return _draw_main_cached
			break
		n = n.get_parent()
	var tree := get_tree()
	_draw_main_cached = tree.current_scene if tree != null else null
	return _draw_main_cached


# ---------------------------------------------------------------------------
# Globe lens
# ---------------------------------------------------------------------------
## WORLD PINS — the 3D placement is the source of truth (2026-10-12).
##
## The Globe lens draws the SoI snowglobe (GraphSoiPreviewService, GLOBE)
## across the whole canvas and adds a PIN for every placed item: a dot on the
## item's world anchor (`_phys_item_world_center` — the prop's port for a
## bound item, SoI centre + site metres + elevation for the rest), a short
## stem, and its name on hover / selection. No schematic wires: the real 3D
## conduits are in the picture.
##
## The SAME layer now serves Site Plan and Elevation whenever the live
## preview camera is the projection authority (`phys_pins_mode`, View
## options → "World pins"). Those two views were built on the 2D graph's chip
## / magnifier / port overlay before the 3D existed; with pins the 3D anchors
## drive them and the chip passes and their hit-tests are skipped, so nothing
## invisible can be clicked. Off = the legacy chip overlay.
##
## Pins DRAG. Press on a pin starts a pin drag, never an orbit; empty canvas
## keeps orbit / pan / zoom; a click selects, a double-click opens the
## inspector. Globe + Site Plan drags cast the pointer's ray at the TERRAIN
## (physics ray along `canvas_ray`, refined onto the footing height) so the
## pin lands on the ground under the cursor; Elevation drags walk the pin
## along the slice and take the height from the section-plane hit, so a
## buried invert can be set by hand. Bound props move with their pin (the
## Site Plan drag's `site_drag_sync_prop`); on release `layout_changed` runs
## the usual prop heal and `world_pin_moved` lets the view route an OUTLET
## SINK through `move_siphon_outlet` so the culvert follows. Pins whose
## position belongs to something else (a pond tank follows its water body, a
## stream intake its reach, a scene-embodied device its node) are LOCKED.

var _globe_hover_id: String = ""
var _globe_drag_btn: int = -1
var _globe_press_pos: Vector2 = Vector2.ZERO
var _globe_drag_moved: bool = false
## Screen positions of the pin HEADS drawn in the last pass, for hit-testing.
var _globe_pin_px: Dictionary = {}
const GLOBE_PIN_R := 5.0
const GLOBE_PIN_STEM := 16.0
const GLOBE_PIN_HIT := 14.0
## Site Plan + Elevation on the pin layer (View options → World pins).
var phys_pins_mode: bool = true
var _pin_drag_id: String = ""
var _pin_press_pos: Vector2 = Vector2.ZERO
var _pin_drag_moved: bool = false
var _pin_drag_locked: bool = false
var _pin_drag_px_off: Vector2 = Vector2.ZERO
var _pin_drag_start_site: Vector2 = Vector2.ZERO
var _pin_drag_start_elev: float = NAN
var _pin_drag_hit0: Dictionary = {}
var _pin_drag_last_site: Vector2 = Vector2.ZERO
var _pin_drag_last_elev: float = NAN
var _pin_drag_vertical: bool = false


func _globe_preview_live() -> bool:
	return soi_live_preview and soi_preview_service != null \
			and is_instance_valid(soi_preview_service) \
			and soi_preview_service.has_method("is_globe") \
			and bool(soi_preview_service.call("is_globe"))


## True when the pin layer draws and picks instead of the chip overlay.
func _pins_mode_active() -> bool:
	if view_mode == GraphSiteLayout.VIEW_GLOBE:
		return _globe_preview_live()
	if not phys_pins_mode or not _is_physical_view():
		return false
	return _phys_camera_projection_active()


## A pin the player cannot drag: its position belongs to something else.
func _pin_locked(item: Dictionary) -> bool:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var itype := str(item.get("type", ""))
	if itype == "catchment" or itype == "pbi":
		return true
	if bool(specs.get("pond_storage", false)):
		return true
	if not str(specs.get("osm_water_tag", "")).is_empty() and itype == "resource":
		return true
	if bool(specs.get("stream_source", false)) or specs.has("water_feature_bind"):
		return true
	if not str(specs.get("scene_device_path", specs.get("device_path", ""))).is_empty():
		return true
	return false


func _draw_globe_lens() -> void:
	_globe_pin_px.clear()
	if not _globe_preview_live():
		# Soft boot / no SoI: a calm backdrop, never a black frame.
		draw_rect(Rect2(Vector2.ZERO, size),
				Color(C_CANVAS_BG.r, C_CANVAS_BG.g, C_CANVAS_BG.b, C_CANVAS_BG.a * canvas_bg_alpha))
		var fnt0 := ThemeDB.fallback_font
		var msg := "Globe · waiting for the Sphere of Influence…"
		var w0 := fnt0.get_string_size(msg, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
		draw_string(fnt0, size * 0.5 - Vector2(w0 * 0.5, 0.0), I18n.t(msg),
				HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.6, 0.78, 0.95, 0.75))
		return
	_draw_soi_reveal_fade(Color(C_CANVAS_BG.r, C_CANVAS_BG.g, C_CANVAS_BG.b, 1.0))
	# The main _draw clears these only on its chip path; the Globe returns
	# before it, and a stale anchor cache kept a dragged pin at its OLD spot.
	_conn_anchor_cache.clear()
	_twin_hidden_cache.clear()
	_draw_main_cached = null
	_draw_world_pins()


## The pin pass — shared by the Globe lens and the pin-mode Site Plan /
## Elevation. Projects every placed item's WORLD anchor through the live
## preview camera.
## Measured Wi-Fi signal of placed boards (NetObserved, Network Designer
## Phase 4), read from the SCADA hub at most once a second: {graph item id:
## colour key}. pin_signal_rings = what the last draw put round each pin.
var pin_signal_rings: Dictionary = {}
var _net_meas: Dictionary = {}
var _net_meas_ms := -100000


func _net_measured_keys() -> Dictionary:
	var now := Time.get_ticks_msec()
	if now - _net_meas_ms < 1000:
		return _net_meas
	_net_meas_ms = now
	_net_meas = {}
	var gv := ServiceLocator.graph()
	var hub: Node = gv.call("scada_hub") if gv != null and gv.has_method("scada_hub") else null
	if hub == null or not hub.has_method("net_observed"):
		return _net_meas
	var snap: Dictionary = hub.call("net_observed")
	for k: String in snap.keys():
		if k.begins_with("_"):
			continue
		var e: Dictionary = snap[k] as Dictionary
		if str(e.get("kind", "")) == "board" and str(e.get("band", "")) != "":
			_net_meas[k] = str(e.get("color_key", "off"))
	return _net_meas


func _draw_world_pins() -> void:
	_globe_pin_px.clear()
	pin_signal_rings.clear()
	var net_keys := _net_measured_keys()
	if model == null or soi_preview_service == null or not is_instance_valid(soi_preview_service):
		return
	var was_cached := _draw_cache_active
	if not was_cached:
		_cached_visible_items = _compute_visible_items()
		_draw_cache_active = true
	var fnt := ThemeDB.fallback_font
	var labels: Array = []
	var drag_anchor := Vector2.INF
	PerfSpan.begin("gv_d_runs")
	_draw_lens_runs()   # under the pins; their pills go on after the pins
	PerfSpan.end("gv_d_runs")
	for item: Dictionary in _cached_visible_items:
		if not GraphSiteLayout.has_site_coords(item):
			continue
		var iid := str(item.get("id", ""))
		var w := _phys_item_world_center(item)
		var proj: Variant = world_to_canvas_cached(w)
		if not (proj is Vector2):
			continue
		var p := proj as Vector2
		if p.x < -40.0 or p.y < -40.0 or p.x > size.x + 40.0 or p.y > size.y + 40.0:
			continue
		var itype := str(item.get("type", ""))
		var col: Color = NODE_BORDER_COLORS.get(itype, C_PRIMARY) as Color
		var state_col := _pin_state_color(item)
		if state_col.a > 0.0:
			col = state_col
		var is_system := system_status.has(iid)
		if is_system:
			col = SYSTEM_LEVEL_COLORS.get(str(system_status[iid]), col)
		var sel := iid == selected_item_id or selected_item_ids.has(iid)
		var hov := iid == _globe_hover_id
		var dragging := iid == _pin_drag_id and _pin_drag_moved
		var locked := _pin_locked(item)
		var head := p - Vector2(0.0, GLOBE_PIN_STEM)
		if dragging:
			drag_anchor = p
			# A ground ring under the pin while it moves.
			draw_arc(p, 9.0, 0.0, TAU, 24, Color(1.0, 1.0, 1.0, 0.85), 1.5, true)
			draw_arc(p, 14.0, 0.0, TAU, 32, Color(col.r, col.g, col.b, 0.55), 1.0, true)
		draw_line(p, head, Color(col.r, col.g, col.b, 0.75), 1.5, true)
		GraphFastDraw.disc(self, p, 2.0, Color(col.r, col.g, col.b, 0.9))
		var r := GLOBE_PIN_R * (1.35 if (sel or hov or dragging) else (1.2 if is_system else 1.0))
		GraphFastDraw.disc(self, head, r + 1.5, Color(0.02, 0.04, 0.08, 0.85))
		GraphFastDraw.disc(self, head, r, col)
		if locked:
			# A hollow centre: this pin follows something else.
			GraphFastDraw.disc(self, head, r * 0.45, Color(0.02, 0.04, 0.08, 0.9))
		if net_keys.has(iid):
			# A measured board: its Wi-Fi signal's colour round the head.
			var nk := str(net_keys[iid])
			GraphFastDraw.ring(self, head, r + 2.5, NetMeasure.color_of(nk), 2.0)
			pin_signal_rings[iid] = nk
		if sel:
			GraphFastDraw.ring(self, head, r + 4.0, Color(1.0, 1.0, 1.0, 0.9), 1.5)
		_globe_pin_px[iid] = head
		var text := str((item.get("specs", {}) as Dictionary).get("name", item.get("label", "")))
		if text.is_empty():
			text = _type_title(itype, item.get("specs", {}) as Dictionary)
		if sel or hov or dragging:
			text = str(item.get("label", text)) if text.is_empty() else text
			if locked and hov and not dragging:
				text += "  · follows its " + _pin_lock_reason(item)
			elif dragging:
				text += _pin_drag_readout(item)
			labels.append([head, text, col, 9])
		else:
			# Names at rest, decluttered below: systems first, then the big
			# machines, then the rest.
			var prio := 3 if is_system else (2 if itype in ["compound", "processor", "controller",
				"battery", "smartbattery", "hydro", "wind"] else 1)
			labels.append([head, text, col, prio])
	if not was_cached:
		_draw_cache_active = false
	_draw_lens_run_pills()
	_draw_connect_tool()
	_draw_pin_labels(labels, fnt)
	if _pin_drag_locked and _pin_drag_moved and not _pin_drag_id.is_empty():
		var it := model.get_item(_pin_drag_id)
		var hint := I18n.f("Locked — move its {it} in 3D", {"it": _pin_lock_reason(it)})
		var hw := fnt.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		var hp := _pin_press_pos + Vector2(14.0, 22.0)
		draw_rect(Rect2(hp - Vector2(6.0, 14.0), Vector2(hw + 12.0, 20.0)), Color(0.25, 0.08, 0.05, 0.9))
		draw_string(fnt, hp, I18n.t(hint), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.8, 0.7))


## Pin names (Phase 4): the selected / hovered / dragged pin's always, the
## rest at rest by priority (systems, big machines, everything else), each
## only where it lands on no other name or pin head; at most PIN_LABELS_MAX.
const PIN_LABELS_MAX := 60
var pin_labels_drawn := 0


func _draw_pin_labels(labels: Array, fnt: Font) -> void:
	labels.sort_custom(func(a: Array, b: Array) -> bool: return int(a[3]) > int(b[3]))
	var heads: Array[Rect2] = []
	for l in labels:
		heads.append(Rect2((l[0] as Vector2) - Vector2(GLOBE_PIN_R, GLOBE_PIN_R),
			Vector2(GLOBE_PIN_R, GLOBE_PIN_R) * 2.0))
	var placed: Array[Rect2] = []
	var view := Rect2(Vector2.ZERO, size)
	var shown := 0
	pin_labels_drawn = 0
	for l in labels:
		var at: Vector2 = l[0]
		var text: String = l[1]
		var prio := int(l[3])
		var big := prio >= 9
		var fs := 13 if big else 11
		if not big:
			if shown >= PIN_LABELS_MAX:
				continue
			text = UiText.fit(fnt, text, fs, 150.0, "pin name")
			if text.is_empty():
				continue
		var tw := fnt.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var box := Rect2(at + Vector2(10.0, -float(fs) + 2.0), Vector2(tw + 12.0, float(fs) + 7.0))
		if not big:
			if not view.encloses(box):
				continue
			var clash := false
			for p: Rect2 in placed:
				if p.intersects(box):
					clash = true
					break
			if not clash:
				for h: Rect2 in heads:
					if h.intersects(box) and not h.has_point(at):
						clash = true
						break
			if clash:
				continue
			shown += 1
		placed.append(box)
		pin_labels_drawn = placed.size()
		var c: Color = l[2]
		draw_rect(box, Color(0.03, 0.06, 0.11, 0.86 if big else 0.72))
		draw_rect(box, Color(c.r, c.g, c.b, 0.7 if big else 0.45), false, 1.0)
		draw_string(fnt, box.position + Vector2(6.0, float(fs) + 2.0), I18n.t(text),
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.92, 0.96, 1.0) if big else Color(0.82, 0.87, 0.94))


## Live telemetry colour for a pin head (a siphon / hydro turbine's regime);
## Color(0,0,0,0) = use the type colour.
func _pin_state_color(item: Dictionary) -> Color:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	if str(specs.get("role", "")) != "siphon_hydro":
		return Color(0, 0, 0, 0)
	var regime := str(specs.get("live_regime", specs.get("regime", "")))
	if regime.is_empty():
		return Color(0, 0, 0, 0)
	if regime in ["lift_exceeded", "broken", "cavitating"]:
		return Color(0.95, 0.30, 0.25)
	if float(specs.get("live_power_w", 0.0)) > 1.0:
		return Color(0.30, 0.90, 0.45)
	if bool(specs.get("siphon_primed", false)):
		return Color(0.95, 0.75, 0.25)
	return Color(0.55, 0.60, 0.66)


func _pin_lock_reason(item: Dictionary) -> String:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	if bool(specs.get("pond_storage", false)) or str(item.get("type", "")) == "catchment":
		return "water body"
	if bool(specs.get("stream_source", false)) or specs.has("water_feature_bind"):
		return "stream"
	return "3D node"


func _pin_drag_readout(item: Dictionary) -> String:
	var e := float(item.get("elevation_m", NAN))
	if is_nan(e):
		return ""
	var g := _pin_ground_y(GraphSiteLayout.site_xz(item))
	if is_nan(g) or absf(e - g) < 0.05:
		return "  · on the ground"
	return I18n.f("  · {g} m vs ground", {"g": "%+.2f" % ((e - g))})


func _globe_pin_at(pos: Vector2) -> String:
	var best := ""
	var best_d := GLOBE_PIN_HIT
	for iid in _globe_pin_px:
		var d := (_globe_pin_px[iid] as Vector2).distance_to(pos)
		if d < best_d:
			best_d = d
			best = str(iid)
	return best


## Ground height at a SITE position (metres from the SoI centre).
func _pin_ground_y(site: Vector2) -> float:
	var c := _soi_world_center()
	var soi := _cached_autoload("/root/SoiService")
	if soi != null and soi.has_method("ground_y_at"):
		return float(soi.call("ground_y_at", c.x + site.x, c.z + site.y))
	var main := _cached_scene_main()
	if main != null:
		return TerrainSurfaceQuery.ground_height_at(main, c.x + site.x, c.z + site.y)
	return NAN


## The pointer's ray cast at the terrain: `{site: Vector2, y: float}` or empty.
## Marched against the footing height (`ground_y_at`, the same surface the
## pins sit on) rather than a physics ray: the coarse collision is sunk under
## the hi-res patch and the snowglobe's shells have bodies of their own, so a
## slanted Globe ray's first physics hit was tens of metres off in plan and a
## few refinement steps on a hillside never converged. The march runs from
## where the ray enters a sphere a little larger than the SoI to where it
## leaves it, in ~R/240 steps, then bisects the first crossing. Falls back to
## the SoI centre plane when the ray never meets the ground (looking at sky).
func _pin_ground_hit(pos: Vector2) -> Dictionary:
	if soi_preview_service == null or not is_instance_valid(soi_preview_service) \
			or not soi_preview_service.has_method("canvas_ray"):
		return {}
	var ray: Variant = soi_preview_service.call("canvas_ray", pos)
	if not (ray is Dictionary):
		return {}
	var o: Vector3 = (ray as Dictionary).get("origin", Vector3.ZERO)
	var n: Vector3 = ((ray as Dictionary).get("normal", Vector3.DOWN) as Vector3).normalized()
	var c := _soi_world_center()
	var r_m := maxf(_soi_radius_m(), 10.0)
	# Ray vs the sphere (radius 1.25 R) — the span worth marching.
	var rr := r_m * 1.25
	var oc := o - c
	var b := oc.dot(n)
	var disc := b * b - (oc.length_squared() - rr * rr)
	var t0 := 0.0
	var t1 := 0.0
	if disc >= 0.0:
		var sq := sqrt(disc)
		t0 = maxf(-b - sq, 0.0)
		t1 = -b + sq
	else:
		# Outside the sphere's silhouette: just the nearest approach ± R.
		t0 = maxf(-b - rr, 0.0)
		t1 = -b + rr
	var hit_w := Vector3.INF
	if t1 > t0 and absf(n.y) > 1e-4:
		var step := maxf(rr / 120.0, 0.25)
		var t := t0
		var prev_t := t0
		var prev_above := true
		var first := true
		while t <= t1:
			var pt := o + n * t
			var g := _pin_ground_y(Vector2(pt.x - c.x, pt.z - c.z))
			if is_nan(g):
				break
			var above := pt.y >= g
			if not first and prev_above and not above:
				# Bisect the crossing.
				var lo := prev_t
				var hi := t
				for _k in 14:
					var mid := (lo + hi) * 0.5
					var pm := o + n * mid
					var gm := _pin_ground_y(Vector2(pm.x - c.x, pm.z - c.z))
					if pm.y >= gm:
						lo = mid
					else:
						hi = mid
				hit_w = o + n * ((lo + hi) * 0.5)
				break
			first = false
			prev_above = above
			prev_t = t
			t += step
	if not is_finite(hit_w.x):
		var pl: Variant = soi_preview_service.call("canvas_to_world_on_plane", pos, c, Vector3.UP)
		if not (pl is Vector3):
			return {}
		hit_w = pl as Vector3
	var site := Vector2(hit_w.x - c.x, hit_w.z - c.z)
	var gy := _pin_ground_y(site)
	return {"site": site, "y": gy if not is_nan(gy) else hit_w.y}


## Pin drag / pick for every lens on the pin layer. Returns true when the
## event was consumed (the caller accepts it and stops).
func _handle_pin_input(event: InputEvent) -> bool:
	if model == null:
		return false
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return false
		if mb.pressed:
			var hid := _globe_pin_at(mb.position)
			if hid.is_empty():
				return false
			if mb.double_click:
				_pin_drag_id = ""
				item_double_tapped.emit(hid)
				return true
			var it := model.get_item(hid)
			if it.is_empty():
				return false
			_pin_drag_id = hid
			_pin_press_pos = mb.position
			_pin_drag_moved = false
			_pin_drag_locked = _pin_locked(it)
			_pin_drag_px_off = (_globe_pin_px[hid] as Vector2) + Vector2(0.0, GLOBE_PIN_STEM) - mb.position
			_pin_drag_start_site = GraphSiteLayout.site_xz(it)
			_pin_drag_start_elev = float(it.get("elevation_m", NAN))
			_pin_drag_hit0 = {}
			_pin_drag_vertical = false
			if view_mode == GraphSiteLayout.VIEW_ELEVATION \
					and soi_preview_service.has_method("canvas_to_elevation_hit"):
				var h0: Variant = soi_preview_service.call("canvas_to_elevation_hit",
						mb.position, elevation_heading_rad)
				if h0 is Dictionary:
					_pin_drag_hit0 = h0 as Dictionary
			return true
		if _pin_drag_id.is_empty():
			return false
		var iid := _pin_drag_id
		_pin_drag_id = ""
		if _pin_drag_moved and not _pin_drag_locked:
			layout_changed.emit()
			world_pin_moved.emit(iid, _pin_drag_last_site, _pin_drag_last_elev, _pin_drag_vertical)
		elif not _pin_drag_moved:
			_select_item(iid)
		_pin_drag_locked = false
		_pin_drag_moved = false
		queue_redraw()
		return true
	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if not _pin_drag_id.is_empty():
			if not _pin_drag_moved and mm.position.distance_to(_pin_press_pos) > 3.0:
				_pin_drag_moved = true
			if _pin_drag_moved and not _pin_drag_locked:
				_pin_drag_to(mm.position)
			queue_redraw()
			return true
		var hid2 := _globe_pin_at(mm.position)
		if hid2 != _globe_hover_id:
			_globe_hover_id = hid2
			_set_hover_item(hid2)
			queue_redraw()
		return false
	return false


## Move the dragged pin's item under the pointer.
func _pin_drag_to(pos: Vector2) -> void:
	if _pin_drag_id.is_empty() or model == null:
		return
	var it := model.get_item(_pin_drag_id)
	if it.is_empty():
		return
	var specs: Dictionary = it.get("specs", {}) as Dictionary
	var bound := not str(specs.get("bound_prop_id", "")).is_empty()
	var r_m := _soi_radius_m()
	var site := Vector2.INF
	var elev := NAN
	var vertical := false
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		if soi_preview_service == null or not soi_preview_service.has_method("canvas_to_elevation_hit"):
			return
		var hv: Variant = soi_preview_service.call("canvas_to_elevation_hit", pos, elevation_heading_rad)
		if not (hv is Dictionary):
			return
		var hd := hv as Dictionary
		if _pin_drag_hit0.is_empty():
			_pin_drag_hit0 = hd
			return
		var cur_site := Vector2(float(hd.get("site_x_m", 0.0)), float(hd.get("site_z_m", 0.0)))
		var s0 := Vector2(float(_pin_drag_hit0.get("site_x_m", 0.0)), float(_pin_drag_hit0.get("site_z_m", 0.0)))
		var moved_site := _pin_drag_start_site + (cur_site - s0)
		# Walk ALONG the slice; keep the item's own cross-section depth.
		var proj0 := GraphSiteLayout.project_onto_section(_pin_drag_start_site, elevation_heading_rad)
		var proj1 := GraphSiteLayout.project_onto_section(moved_site, elevation_heading_rad)
		site = GraphSiteLayout.section_to_site(proj1.x, proj0.y, elevation_heading_rad)
		var e0 := float(_pin_drag_hit0.get("elevation_m", NAN))
		var e1 := float(hd.get("elevation_m", NAN))
		if is_nan(_pin_drag_start_elev) or is_nan(e0):
			elev = e1
		else:
			elev = _pin_drag_start_elev + (e1 - e0)
		vertical = true
		if not bound:
			# Never above the ground there (a pipe end daylights at or under it).
			var g := _pin_ground_y(site)
			if not is_nan(g) and not is_nan(elev):
				elev = minf(elev, g)
	else:
		var hit := _pin_ground_hit(pos + _pin_drag_px_off)
		if hit.is_empty():
			return
		site = hit.get("site", Vector2.INF)
		elev = float(hit.get("y", NAN))
	if not is_finite(site.x):
		return
	site = GraphSiteLayout.clamp_to_soi(site, r_m)
	var patch := {"site_x_m": site.x, "site_z_m": site.y}
	if not is_nan(elev):
		patch["elevation_m"] = elev
	model.update_item(_pin_drag_id, patch)
	_pin_drag_last_site = site
	_pin_drag_last_elev = elev
	_pin_drag_vertical = vertical
	if bound and site_drag_sync_prop.is_valid():
		site_drag_sync_prop.call(_pin_drag_id, site)


func _handle_globe_input(event: InputEvent) -> void:
	if event is InputEventMagnifyGesture:
		soi_preview_zoom.emit((event as InputEventMagnifyGesture).factor > 1.0)
		return
	# The connect tool owns LMB / RMB / keys while it is on.
	if _handle_connect_tool_input(event):
		return
	# A selected run's bend handles, then pins, then a press on a run's line.
	if _handle_run_edit_input(event):
		return
	# Pins first: a press on a pin is a pin drag, never an orbit.
	if _handle_pin_input(event):
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP \
				or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			soi_preview_zoom.emit(mb.button_index == MOUSE_BUTTON_WHEEL_UP)
			return
		if mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			if mb.pressed:
				if mb.double_click and mb.button_index == MOUSE_BUTTON_LEFT:
					if soi_preview_service != null and soi_preview_service.has_method("refit_globe"):
						soi_preview_service.call("refit_globe")
					return
				_globe_drag_btn = mb.button_index
				_globe_press_pos = mb.position
				_globe_drag_moved = false
			elif mb.button_index == _globe_drag_btn:
				if not _globe_drag_moved and mb.button_index == MOUSE_BUTTON_LEFT:
					_select_item("")
				_globe_drag_btn = -1
		return
	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _globe_drag_btn >= 0:
			if mm.position.distance_to(_globe_press_pos) > 3.0:
				_globe_drag_moved = true
			if _globe_drag_moved:
				soi_preview_orbit.emit(mm.relative)
			return


## ---- Elevation soil probe ---------------------------------------------------
## Hovering the live cut names the horizon under the pointer and its depth —
## "Iron-rich subsoil · 14 m down" — or the depth to / below the water table.
var _elev_probe_px: Vector2 = Vector2(-1e6, -1e6)


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT and not _path_focus_src.is_empty():
		set_path_focus("")
	if what == NOTIFICATION_MOUSE_EXIT and _elev_probe_px.x > -1e5:
		_elev_probe_px = Vector2(-1e6, -1e6)
		if view_mode == GraphSiteLayout.VIEW_ELEVATION:
			queue_redraw()


func _draw_elev_soil_probe_on_top() -> void:
	var disc := get_soi_disc_layout()
	var soi := _cached_autoload("/root/SoiService")
	if soi == null or not soi.has_method("world_center"):
		return
	_draw_elev_soil_probe(disc.get("origin", size * 0.5) as Vector2,
			float(disc.get("radius_px", 0.0)), float(disc.get("radius_m", 150.0)),
			soi.call("world_center") as Vector3,
			Vector2(cos(elevation_heading_rad), sin(elevation_heading_rad)))


func _draw_elev_soil_probe(origin: Vector2, r_px: float, r_m: float, center3: Vector3,
		along_dir: Vector2) -> void:
	if not soi_live_preview or _elev_probe_px.x < -1e5:
		return
	if _elev_probe_px.distance_to(origin) > r_px:
		return
	if soi_preview_service == null or not is_instance_valid(soi_preview_service):
		return
	var hit: Variant = soi_preview_service.call("canvas_to_elevation_hit",
			_elev_probe_px, elevation_heading_rad)
	if not (hit is Dictionary):
		return
	var h := hit as Dictionary
	var site := Vector2(float(h.get("site_x_m", 0.0)), float(h.get("site_z_m", 0.0)))
	var y := float(h.get("elevation_m", 0.0))
	var ground := _elev_profile_y_at(site.dot(along_dir))
	if is_nan(ground):
		return
	var key := GraphSoilLegend.horizon_at(y, ground, r_m, center3.y)
	if key.is_empty():
		return
	var depth := ground - y
	var water_y := center3.y - r_m * GraphSoilLegend.WATER_FRAC
	var text := ""
	if key == "water":
		text = I18n.f("Groundwater · {y} m below the water table", {"y": "%.0f" % (maxf(water_y - y, 0.0))})
	else:
		text = I18n.f("{key} · {depth} down · water table {water_y} m below", {
			"key": str(GraphSoilLegend.NAMES.get(key, key)),
			"depth": ("%.1f m" % depth) if depth < 10.0 else ("%.0f m" % depth),
			"water_y": "%.0f" % (maxf(y - water_y, 0.0)),
		})
	var p := _elev_probe_px
	var swatch: Color = GraphSoilLegend.COLORS.get(key, Color.WHITE) as Color
	draw_circle(p, 4.0, Color(0, 0, 0, 0.55))
	draw_circle(p, 2.5, Color(1, 1, 1, 0.95))
	var fnt := ThemeDB.fallback_font
	var tw := fnt.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	var box := Rect2(p + Vector2(14.0, -12.0), Vector2(tw + 30.0, 24.0))
	if box.end.x > size.x - 8.0:
		box.position.x = p.x - 14.0 - box.size.x
	draw_rect(box, Color(0.03, 0.05, 0.09, 0.88))
	draw_rect(box, Color(swatch.r, swatch.g, swatch.b, 0.9), false, 1.0)
	draw_rect(Rect2(box.position + Vector2(8.0, 7.0), Vector2(10.0, 10.0)), swatch)
	draw_string(fnt, box.position + Vector2(24.0, 16.5), I18n.t(text),
			HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.92, 0.95, 1.0))


## Project a placed item's centre to canvas-local pixels via the preview camera.
## Returns Vector2 or null (behind camera / projection unavailable).
func _phys_project_item_center(item: Dictionary) -> Variant:
	if not _phys_camera_projection_active():
		return null
	return soi_preview_service.call("world_to_canvas", _phys_item_world_center(item))

func _draw() -> void:
	# Dynamic lookup — autoload globals aren't available while this script is
	# compiled as a preload dependency of offline selftests (machine_selftest).
	var pm := get_node_or_null("/root/PerfMonitor")
	if pm != null:
		pm.begin("gv_draw")
	# Hydro Lab: the Lab panel covers this canvas completely and renders its own
	# cross-section, so draw only the background. This mode used to be faked by
	# parking the canvas in VIEW_FREEFORM, which cost the same and ALSO handed the
	# Lab the freeform camera to overwrite — the zoom-coupling bug.
	if view_mode == GraphSiteLayout.VIEW_SIPHON:
		draw_rect(Rect2(Vector2.ZERO, size),
				Color(C_CANVAS_BG.r, C_CANVAS_BG.g, C_CANVAS_BG.b,
					C_CANVAS_BG.a * canvas_bg_alpha))
		if pm != null:
			pm.end("gv_draw")
		return
	# Globe: the 3D snowglobe fills the canvas; this pass only adds pins.
	if view_mode == GraphSiteLayout.VIEW_GLOBE:
		_draw_globe_lens()
		if pm != null:
			pm.end("gv_draw")
		return
	# Flows: the scope as a loop Sankey (GraphFlowLens) — its own pass.
	if view_mode == GraphSiteLayout.VIEW_FLOWS:
		_draw_flows_lens()
		if pm != null:
			pm.end("gv_draw")
		return
	# Process: the picture is a child control (GraphProcessLens) over this.
	if view_mode == GraphSiteLayout.VIEW_PROCESS:
		draw_rect(Rect2(Vector2.ZERO, size), MimicSymbols.BG)
		if pm != null:
			pm.end("gv_draw")
		return
	_controller_reset_rects.clear()
	_camp_watch_rects.clear()
	_twin_badge_rects.clear()
	_open_loop_badge_rects.clear()
	_inset_rect = Rect2()
	_inset_dots.clear()
	_poi_heads.clear()
	_refresh_ambient_wired_ports()
	_alert_seen_this_draw = false
	# Destroy-FX camera shake. Purely visual — one canvas-item transform for the
	# whole pass (including the V2 subclass's additions); hit-testing works off
	# _pan/_zoom and is deliberately untouched, so input never desyncs.
	var _fx_shake := _fx_shake_now()
	if _fx_shake != Vector2.ZERO:
		draw_set_transform(_fx_shake, 0.0, Vector2.ONE)
	# Populate the per-draw visible-items/connections cache for this whole pass
	# (base + any V2 super._draw extension). Refreshed every draw so moves/adds
	# show up; the model is immutable within a single draw.
	if _v3_on():
		_v3_ensure()
	_cached_visible_items = _v3_sorted(_compute_visible_items())
	_cached_visible_connections = _compute_visible_connections()
	_twin_hidden_cache.clear()
	_conn_anchor_cache.clear()
	# Wire ends (resolved handles, their screen positions) only move when the
	# view, the graph or a card does: kept across draws on the same geometry
	# key (5 ms of every redraw on a 227-wire graph), and at most a second
	# (a card resized by what it shows). The 3D view's camera orbits, so it
	# never keeps them.
	var gk := _geometry_cache_key()
	if gk != _geom_key or _v3_on():
		_geom_key = gk
		_handles_cache.clear()
		_hinfo_cache.clear()
	_wired_cache.clear()
	_wired_cache_ready = false
	_array_draw_cache.clear()
	_label_rects.clear()
	_string_w_cache.clear()
	if not _path_focus_src.is_empty() and model != null and model.get_item(_path_focus_src).is_empty():
		_path_focus_src = ""
		_path_items = {}
		_path_conns = {}
	_draw_cache_active = true
	var fill := Color(C_CANVAS_BG.r, C_CANVAS_BG.g, C_CANVAS_BG.b, C_CANVAS_BG.a * canvas_bg_alpha)
	if soi_live_preview:
		_draw_canvas_fill_with_soi_hole(fill)
		_draw_soi_reveal_fade(fill)
	else:
		draw_rect(Rect2(Vector2.ZERO, size), fill)
	PerfSpan.begin("gv_d_bg")
	var v3 := _v3_on()
	if not (v3 and show_as_models):
		_release_model_stage()
	if v3:
		_v3_draw_backdrop()
	else:
		_draw_dot_grid()
	_draw_soi_background()
	if not v3:
		_draw_layout_regions()
	PerfSpan.end("gv_d_bg")
	# Site Plan lost its unplaced tray (nodes are auto-seated on entry and on
	# add — see _compute_visible_items); Elevation keeps it.
	if view_mode != GraphSiteLayout.VIEW_SITE:
		_draw_unplaced_tray()

	if model != null and _visible_items().size() > 0 and _pins_mode_active():
		# Pin mode: the 3D anchors ARE the nodes; only the unplaced tray items
		# still draw as chips (dropping one onto the ground seats it).
		for item: Dictionary in _visible_items():
			if not GraphSiteLayout.has_site_coords(item):
				_render_item(item)
	elif model != null and _visible_items().size() > 0:
		if pm != null:
			pm.begin("gv_wires")
		if v3:
			_v3_draw_connectors()
		else:
			_draw_connections()
		if v3 and show_as_models:
			_draw_model_stage()
		if pm != null:
			pm.end("gv_wires")
			pm.begin("gv_cards")
		# Cull off-screen cards (Phase 6): the visible-items cache stays whole
		# for hit-testing and the V2 passes; only drawing skips them.
		var on_screen: Array = []
		var cul_c := size * 0.5
		for item_c: Dictionary in _visible_items():
			if _item_on_screen(item_c, cul_c):
				on_screen.append(item_c)
		cards_drawn = on_screen.size()
		if draw_profile_on:
			# Benches: card draw time by type (and compound kind), in µs.
			for item_p: Dictionary in on_screen:
				var t0 := Time.get_ticks_usec()
				_render_item(item_p)
				var pk := str(item_p.get("type", "")) + "/" + str((item_p.get("specs", {}) as Dictionary).get("compound_kind", ""))
				draw_profile[pk] = int(draw_profile.get(pk, 0)) + (Time.get_ticks_usec() - t0)
				draw_profile[pk + "#n"] = int(draw_profile.get(pk + "#n", 0)) + 1
		elif v3:
			# Each card's overlays go on with it, then its fog: a card on
			# the far side must not draw its outline over the near side.
			for item: Dictionary in on_screen:
				_render_item(item)
				_draw_item_overlays(item)
				if not (show_as_models and _node_model_id(item) != ""):
					_v3_fog(item, cul_c)
		else:
			for item: Dictionary in on_screen:
				_render_item(item)
		if pm != null:
			pm.end("gv_cards")
		if not v3:
			for item: Dictionary in on_screen:
				_draw_item_overlays(item)
			for item2: Dictionary in on_screen:
				_draw_resize_handle(item2)
	elif model != null and not _is_physical_view() and not soi_live_preview:
		_draw_empty_state_prompt()
	# Derive alert presence from what we actually drew, so tick() can pick a
	# coarse animation cadence without a separate model scan. If the state just
	# appeared, kick one redraw so the pulse cadence engages immediately.
	if _alert_seen_this_draw and not _alert_nodes_present:
		queue_redraw()
	_alert_nodes_present = _alert_seen_this_draw
	# Cache stays populated on the instance; a V2 override re-enables it for its
	# extra passes (arrays are still valid — model can't change between passes).
	_draw_cache_active = false

	_draw_scope_portal_pills()       # promoted-port docks when inside a super-node
	_draw_pbi_bar()                  # fundamental-resource pills pinned to top edge
	# Site Plan: only the live Preview ghost (not designated hillside polys) —
	# designated watershed stays a freeform graph node, not a default map outline.
	if view_mode == GraphSiteLayout.VIEW_SITE:
		var npc_r := _npc_renderer()
		npc_r.set("center3", _soi_world_center())
		PerfSpan.begin("gv_d_desire")
		npc_r.call("draw_desire")     # worn-in paths beneath everything…
		PerfSpan.end("gv_d_desire")
		PerfSpan.begin("gv_d_water")
		_draw_watershed_overlays_site()
		_draw_water_network_site(npc_r)
		PerfSpan.end("gv_d_water")
		PerfSpan.begin("gv_d_spaces")
		npc_r.call("draw_spaces")     # …destinations above them…
		_draw_poi_site(npc_r)         # …the player's imported KML pins…
		npc_r.call("draw_crew_sites") # …active work sites (crews gather ON these)…
		PerfSpan.end("gv_d_spaces")
		PerfSpan.begin("gv_d_agents")
		npc_r.call("draw_agents")     # …and the people walking between them
		PerfSpan.end("gv_d_agents")
		_draw_prop_radial_preview()
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		_draw_elev_soil_probe_on_top()
	if _pins_mode_active():
		PerfSpan.begin("gv_d_pins")
		_draw_world_pins()
		PerfSpan.end("gv_d_pins")
	_draw_destroy_fx()
	if v3:
		_v3_draw_hint()
	_draw_temp_wire()                # always on top of everything
	if _marquee_selecting:
		var rect := Rect2(_marquee_start, _marquee_end - _marquee_start).abs()
		draw_rect(rect, Color(C_PRIMARY.r, C_PRIMARY.g, C_PRIMARY.b, 0.14), true)
		draw_rect(rect, Color(C_PRIMARY.r, C_PRIMARY.g, C_PRIMARY.b, 0.65), false, 1.6)
	if pm != null:
		pm.end("gv_draw")


## Screen rects of the portal pills drawn for the current scope, so hit-testing
## (wire drops onto a pill) can bind an internal port to a promoted port.
## handle_id -> {rect: Rect2, direction: String}
var _portal_pill_rects: Dictionary = {}


## When editing inside a super-node's child canvas, dock a pill for each of the
## owner compound's promoted ports along the viewport edges (inputs across the TOP,
## outputs across the BOTTOM — matching the graph's top-to-bottom flow) so the
## external interface is visible and wireable from within.
func _draw_scope_portal_pills() -> void:
	_portal_pill_rects.clear()
	if model == null or active_scope_id == "root" or _is_physical_view():
		return
	var sc: Dictionary = model.get_scope(active_scope_id)
	var owner := str(sc.get("owner_compound_id", ""))
	if owner.is_empty():
		return
	var comp := model.get_item(owner)
	if comp.is_empty():
		return
	var eps: Array = (comp.get("specs", {}) as Dictionary).get("exposed_ports", []) as Array
	if eps.is_empty():
		return
	var ins: Array = []
	var outs: Array = []
	for ep_v in eps:
		var ep := ep_v as Dictionary
		if str(ep.get("direction", "in")) == "out":
			outs.append(ep)
		else:
			ins.append(ep)
	_draw_portal_pill_row(ins, true)
	_draw_portal_pill_row(outs, false)


## PBI icon glyphs by resource kind — small, readable at pill scale.
const _PBI_GLYPHS := {
	"sunlight": "☀", "solar": "☀",
	"water": "🌧", "rain": "🌧",
	"wind": "🌬", "mechanical": "🌬", "atmosphere": "🌬", "air": "🌬",
}


## Draw the fundamental-resource (PBI) nodes as a fixed screen-space bar pinned
## across the TOP edge of the canvas. Each pill exposes its downward "output"
## port (tab + dot) so wires drop onto the bar; the pill rect is cached in
## `_pbi_pill_rects` for hit-testing (wire-drop + click-select). Mirrors the
## `_draw_portal_pill_row` visual language.
func _draw_pbi_bar() -> void:
	_pbi_pill_rects.clear()
	if not _pbi_pinned_active() or model == null:
		return
	# Type-bucket index instead of a full model scan (needs ALL pbi items, which
	# _visible_items() excludes while pinned — so items_of_type is the right set).
	var pbis: Array = model.items_of_type("pbi")
	if pbis.is_empty():
		return

	# Pills are sized from their own measured text (a fixed 138 × 30 put the
	# value line ON the bottom border and clipped longer names), two clear lines
	# inside a rounded body.
	var f_title := UITheme.font("semibold")
	var f_value := UITheme.font("regular", true)
	const PILL_PAD := 10.0
	const TITLE_PX := 12
	const VALUE_PX := 11
	var ph := 38.0
	var gap := 10.0
	var widths: Array = []
	var total := 0.0
	for item0 in pbis:
		var sp0: Dictionary = (item0 as Dictionary).get("specs", {}) as Dictionary
		var t0 := "%s %s" % [str(_PBI_GLYPHS.get(str(sp0.get("resource_kind", "")), "◆")),
			str(sp0.get("name", (item0 as Dictionary).get("id", "")))]
		var w0 := maxf(f_title.get_string_size(t0, HORIZONTAL_ALIGNMENT_LEFT, -1, TITLE_PX).x,
			f_value.get_string_size(str(sp0.get("display_value", "")), HORIZONTAL_ALIGNMENT_LEFT, -1, VALUE_PX).x)
		var pw0 := clampf(w0 + PILL_PAD * 2.0, 112.0, 230.0)
		widths.append(pw0)
		total += pw0
	total += (pbis.size() - 1) * gap
	var x := maxf(10.0, (size.x - total) * 0.5)
	var y := 8.0
	for i in pbis.size():
		var item: Dictionary = pbis[i]
		var iid := str(item.get("id", ""))
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		var kind := str(specs.get("resource_kind", ""))
		var col := _wire_color_for_port("resource", kind)
		var is_active := bool(specs.get("active", true))
		var pw: float = widths[i]
		var r := Rect2(Vector2(x, y), Vector2(pw, ph))
		x += pw + gap
		var is_sel := (iid == selected_item_id)

		# Body
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(col.r, col.g, col.b, 0.18 if is_active else 0.08)
		sb.border_color = Color(col.r, col.g, col.b, 0.95 if is_active else 0.5)
		sb.set_border_width_all(2 if is_sel else 1)
		sb.set_corner_radius_all(8)
		draw_style_box(sb, r)
		if is_sel:
			var ring := StyleBoxFlat.new()
			ring.draw_center = false
			ring.border_color = Color(C_PRIMARY.r, C_PRIMARY.g, C_PRIMARY.b, 0.9)
			ring.set_border_width_all(2)
			ring.set_corner_radius_all(10)
			draw_style_box(ring, r.grow(3.0))

		# Two lines: glyph + name, then the value — both inside the border.
		var glyph := str(_PBI_GLYPHS.get(kind, "◆"))
		var title := UiText.fit(f_title, "%s %s" % [glyph, str(specs.get("name", iid))],
			TITLE_PX, pw - PILL_PAD * 2.0, "pbi_pill")
		var value := str(specs.get("display_value", ""))
		draw_string(f_title, r.position + Vector2(PILL_PAD, 16.0), I18n.t(title),
			HORIZONTAL_ALIGNMENT_LEFT, -1, TITLE_PX, C_TEXT)
		if not value.is_empty():
			draw_string(f_value, r.position + Vector2(PILL_PAD, 31.0),
				UiText.fit(f_value, value, VALUE_PX, pw - PILL_PAD * 2.0, "pbi_pill"),
				HORIZONTAL_ALIGNMENT_LEFT, -1, VALUE_PX,
				Color(C_TEXT.r, C_TEXT.g, C_TEXT.b, 0.72))

		# Output port tab (points DOWN into the canvas) + connectable dot.
		var tab_c := Vector2(r.position.x + pw * 0.5, r.end.y)
		var tab := Rect2(tab_c - Vector2(9.0, 0.0), Vector2(18.0, 4.0))
		draw_rect(tab, Color(col.r, col.g, col.b, 0.95), true)
		draw_circle(tab_c, 4.0, Color(col.r, col.g, col.b, 0.95))

		_pbi_pill_rects[iid] = {
			"rect": r,
			"port": {
				"item_id":       iid,
				"handle_id":     "output",
				"polarity":      "resource",
				"resource_kind": kind,
				"pos":           tab_c,
				"tangent":       Vector2(0.0, 1.0),
				"hub":           false,
			},
		}


func _draw_portal_pill_row(ports: Array, is_input: bool) -> void:
	if ports.is_empty():
		return
	var fnt := ThemeDB.fallback_font
	var center := size * 0.5
	var pw := 118.0
	var ph := 24.0
	var gap := 12.0
	var total := ports.size() * pw + (ports.size() - 1) * gap
	var x0 := (size.x - total) * 0.5
	var y := 10.0 if is_input else size.y - ph - 10.0
	for i in ports.size():
		var ep := ports[i] as Dictionary
		var r := Rect2(Vector2(x0 + i * (pw + gap), y), Vector2(pw, ph))
		var col := PORT_COLORS.get(str(ep.get("polarity", "ac")), C_PRIMARY) as Color
		# A connectable stub tab pointing INTO the canvas (down for inputs on the
		# top edge, up for outputs on the bottom edge).
		var tab_c := Vector2(r.position.x + pw * 0.5, r.end.y if is_input else r.position.y)
		# Draw the connector wire from this portal port to the child node port it
		# fronts, so the external boundary stays visually linked to the interior.
		var child_info := _get_handle_info(str(ep.get("child_item_id", "")),
			str(ep.get("child_handle_id", "")), center)
		if not child_info.is_empty():
			var cpos: Vector2 = child_info.get("pos", Vector2.ZERO) as Vector2
			var from_pt := tab_c
			var to_pt := cpos
			if not is_input:
				from_pt = cpos
				to_pt = tab_c
			var wcol := Color(col.r, col.g, col.b, 0.5)
			# Follow the graph's selected wire style (Wire ▾) so portal
			# connectors read as part of the same circuit, not a thin overlay.
			var pstyle := _effective_line_style({})
			var pw_stroke := maxf(1.5, 2.2 * _zoom)
			if pstyle == "metro":
				_draw_wire_metro_path([from_pt, to_pt],
					[Vector2.DOWN, Vector2.DOWN], wcol, pw_stroke,
					false, 0.0, false, {"corner_radius": 14.0})
			elif pstyle == "orthogonal":
				_draw_wire_orthogonal_path([from_pt, to_pt],
					[Vector2.DOWN, Vector2.DOWN], wcol, pw_stroke,
					false, 0.0, false, {})
			else:
				var dy := absf(to_pt.y - from_pt.y) * 0.45 + 24.0
				var c1 := from_pt + Vector2(0.0, dy)
				var c2 := to_pt - Vector2(0.0, dy)
				var march := fmod(_flow_phase * 42.0, 16.0)
				_draw_bezier_stroke_dashed(from_pt, c1, c2, to_pt, 26, wcol,
					pw_stroke, 7.0, 6.0, march)
		draw_rect(r, Color(col.r, col.g, col.b, 0.16), true)
		draw_rect(r, Color(col.r, col.g, col.b, 0.9), false, 1.4)
		var label := str(ep.get("label", ""))
		if label.is_empty():
			label = str(ep.get("handle_id", ""))
		# Inputs flow down INTO the canvas (▾ leads); outputs flow down OUT (▾ trails).
		var glyph := "▾ " if is_input else ""
		var trail := " ▾" if not is_input else ""
		draw_string(fnt, r.position + Vector2(8.0, ph * 0.5 + 4.0),
			"%s%s%s" % [glyph, label, trail],
			HORIZONTAL_ALIGNMENT_LEFT, pw - 12.0, 12, C_TEXT)
		var tab := Rect2(tab_c - Vector2(9.0, 0.0) - Vector2(0.0, 0.0 if is_input else 4.0),
			Vector2(18.0, 4.0))
		draw_rect(tab, Color(col.r, col.g, col.b, 0.95), true)
		draw_circle(tab_c, maxf(3.0, 3.5 * _zoom), Color(col.r, col.g, col.b, 0.95))
		_portal_pill_rects[str(ep.get("handle_id", ""))] = {"rect": r, "direction": "in" if is_input else "out"}


# ---------------------------------------------------------------------------
# Model-driven item rendering
# ---------------------------------------------------------------------------

## Item id -> seconds remaining of automation-fire flash pulse.
var _item_flash: Dictionary = {}
const ITEM_FLASH_SECONDS := 0.8

## Pulse a node's border (called when an automation bound to it fires).
func flash_item(item_id: String) -> void:
	if item_id.is_empty():
		return
	_item_flash[item_id] = ITEM_FLASH_SECONDS
	_needs_continuous_redraw = true
	queue_redraw()


## Post-render overlay pass — runs for EVERY visible item regardless of which
## renderer (V1 base or V2 override) drew the body:
##   · ⚙ badge when the item has automation rules bound
##   · pulsing border while an automation fire flash is active
func _draw_item_overlays(item: Dictionary) -> void:
	var iid := str(item.get("id", ""))
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var center := size * 0.5
	var tl := _item_screen_tl(item, center)
	var sz := _item_screen_size(item)

	var autos: Array = specs.get("graph_automations", []) as Array
	if not autos.is_empty():
		var fnt := ThemeDB.fallback_font
		var fs_ideal := minf(12.0 * _zoom, minf(sz.x, sz.y) * 0.35)
		if fs_ideal >= 5.0:
			var fs := clampi(int(round(fs_ideal)), 5, 28)
			draw_string(fnt, tl + Vector2(3.0 * _zoom, float(fs) + 2.0 * _zoom),
				"⚙", HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
				Color(C_PRIMARY.r, C_PRIMARY.g, C_PRIMARY.b, 0.85))

	# Pinned for the force layout (Layout ▾ → Pin selected): a small lock on
	# the top-right corner, so a node that will not move says why.
	if bool(specs.get("layout_pinned", false)) and view_mode == GraphSiteLayout.VIEW_FREEFORM:
		var px := clampi(int(round(12.0 * _zoom)), 9, 22)
		var tex := UiIcons.icon("lock", px)
		if tex != null:
			var at := tl + Vector2(sz.x - float(px) - 3.0 * _zoom, -float(px) * 0.5)
			draw_circle(at + Vector2(px, px) * 0.5, float(px) * 0.72, Color(0.05, 0.08, 0.16, 0.92))
			draw_texture_rect(tex, Rect2(at, Vector2(px, px)), false, Color(0.95, 0.78, 0.35, 1.0))

	if _item_flash.has(iid):
		var t := clampf(float(_item_flash[iid]) / ITEM_FLASH_SECONDS, 0.0, 1.0)
		var pulse := 0.35 + 0.65 * absf(sin(t * PI * 3.0))
		draw_rect(Rect2(tl, sz).grow(3.0 * _zoom),
			Color(C_PRIMARY.r, C_PRIMARY.g, C_PRIMARY.b, 0.75 * t * pulse),
			false, maxf(1.5, 3.0 * _zoom))

	# Unified node-state feedback — runs for every node in BOTH V1 and V2 (V2's
	# _draw calls super._draw, which calls this). Draws the bold red/amber pulse,
	# a reason chip, and procedural smoke for faults.
	_draw_node_state_overlay(item, specs, Rect2(tl, sz))


## Bold, type-agnostic state overlay driven by specs["node_state"].
## RUNNING → green rounded highlight; READY/IDLE → no highlight; alerts →
## pulsing rounded red/amber halo + reason chip (+ smoke for faults).
func _draw_node_state_overlay(item: Dictionary, specs: Dictionary, rect: Rect2) -> void:
	var state := str(specs.get("node_state", ""))
	# Controllers flag faults via the legacy `destroyed` spec — treat that as
	# FAULT so they gain the chip + pulse without a separate view write.
	var destroyed := bool(specs.get("destroyed", false))
	if destroyed and not GraphNodeState.is_alert(state):
		state = GraphNodeState.FAULT
	# READY: no highlight (quiet — contrast with RUNNING's green halo).
	if GraphNodeState.is_ready(state):
		return
	if state == GraphNodeState.RUNNING:
		var gcol := GraphNodeState.C_RUNNING
		var grow_r := maxf(3.0, 5.0 * _zoom)
		_draw_rounded_state_highlight(rect.grow(grow_r * 0.55), gcol, 0.18, 0.0, 0)
		_draw_rounded_state_highlight(rect.grow(grow_r), gcol, 0.0, 0.92,
			maxf(2.0, 2.8 * _zoom))
		return
	if not GraphNodeState.is_alert(state):
		return
	# Flag that an alert node was drawn — tick() reads _alert_nodes_present to run
	# a coarse ~10 fps pulse cadence instead of the 20 fps interactive loop, so a
	# faulted node no longer pins the canvas at full redraw rate while paused.
	_alert_seen_this_draw = true
	var col := GraphNodeState.state_color(state)
	var pulse := 0.45 + 0.55 * absf(sin(_alert_phase * TAU))
	var grow := maxf(3.0, 5.0 * _zoom)
	_draw_rounded_state_highlight(rect.grow(grow * 0.6), col, 0.16 * pulse, 0.0, 0)
	_draw_rounded_state_highlight(rect.grow(grow), col, 0.0, 0.9 * pulse,
		maxf(2.0, 3.0 * _zoom))

	# The destroy burst renders its own smoke for a few seconds; once it has
	# aged out, a wreck keeps smouldering until RESET so the damage stays
	# legible long after the blast (and behind the education card).
	if state == GraphNodeState.FAULT and (not destroyed or not _has_live_destroy_fx()):
		_draw_fault_smoke(rect)

	var reason := str(specs.get("node_state_reason", ""))
	if destroyed and reason.is_empty():
		reason = GraphNodeState.REASON_OVERVOLTAGE
	var kinds: Array = specs.get("node_state_kinds", []) as Array
	var chip := (GraphNodeState.state_icon(state) + " "
			+ GraphNodeState.chip_text(state, reason, kinds)).strip_edges()
	if not chip.is_empty():
		_state_badge.draw_badge(self, rect, chip, col, _zoom)


## Soft rounded halo matching node corner radius (StyleBoxFlat, not sharp draw_rect).
func _draw_rounded_state_highlight(rect: Rect2, col: Color, fill_a: float,
		border_a: float, border_w: float) -> void:
	if _sb_state_highlight == null:
		_sb_state_highlight = StyleBoxFlat.new()
	var radius := maxi(6, int(round(12.0 + minf(rect.size.x, rect.size.y) * 0.02)))
	_sb_state_highlight.set_corner_radius_all(radius)
	_sb_state_highlight.bg_color = Color(col.r, col.g, col.b, fill_a)
	if border_w > 0.0 and border_a > 0.0:
		_sb_state_highlight.set_border_width_all(maxi(1, int(round(border_w))))
		_sb_state_highlight.border_color = Color(col.r, col.g, col.b, border_a)
	else:
		_sb_state_highlight.set_border_width_all(0)
		_sb_state_highlight.border_color = Color(0, 0, 0, 0)
	draw_style_box(_sb_state_highlight, rect)


## Continuous rising smoke plume above a faulted node. Purely procedural (no
## spawn/aging state), so it correctly follows pan and zoom each frame.
func _draw_fault_smoke(rect: Rect2) -> void:
	var base := Vector2(rect.position.x + rect.size.x * 0.5, rect.position.y)
	var puffs := 5
	for i in puffs:
		var ph := fmod(_alert_phase * 0.6 + float(i) / float(puffs), 1.0)
		var rise := (16.0 + 46.0 * ph) * _zoom
		var drift := sin((ph + float(i)) * 3.1) * 9.0 * _zoom
		var pos := base + Vector2(drift, -rise)
		var r := maxf(1.5, (3.5 + 9.0 * ph) * _zoom)
		var a := (1.0 - ph) * 0.45
		draw_circle(pos, r, Color(0.32, 0.31, 0.33, a))


func _render_item(item: Dictionary) -> void:
	# Site Plan: a ring is a highlight over a 3D twin. If the node's twin is hidden
	# from the 3D world (hidden_3d), draw nothing here — there's no model to mark.
	# (Freeform/Elevation still show it.)
	if view_mode == GraphSiteLayout.VIEW_SITE and _item_twin_is_hidden(item):
		return
	var itype   := item.get("type", "generic") as String
	var center  := size * 0.5
	var tl_orig := _item_screen_tl(item, center)
	var sz_orig := _item_screen_size(item)
	var tl      := tl_orig
	var sz      := sz_orig
	var iid: String = item.get("id", "") as String
	var is_sel: bool = (iid == selected_item_id) or selected_item_ids.has(iid)
	var specs   := item.get("specs", {}) as Dictionary

	# Site / elevation: always draw map-scaled footprints (never freeform cards —
	# those ignored physical metres and fought zoom). Unplaced → tray chips.
	if _is_physical_view():
		# Invisible ∞ culvert outlet — never drawn in Site/Elevation.
		if bool(specs.get("outlet_sink", false)):
			return
		# Elevation: pond body is the solid blue band — hide storage/catchment
		# chips (hydropower detail lives in Siphon Lab). Watershed hillside is
		# a twin of the pond (rain → tank), not a second bowl.
		if view_mode == GraphSiteLayout.VIEW_ELEVATION:
			if bool(specs.get("pond_storage", false)) \
					or (itype == "catchment" \
						and str(specs.get("catchment_kind", "")) in ["pond", "watershed"]) \
					or _is_pond_twin_hidden(item):
				return
			if not elev_show_chips:
				# Compact port pad (no inflated chip floors) so dots track metres.
				var port_rect := _elev_port_pad_rect(item, tl, sz)
				if is_sel:
					var border := C_SELECTED_BORDER
					draw_rect(port_rect, Color(border.r, border.g, border.b, 0.55),
							false, minf(1.25, ELEV_STROKE_MAX_PX))
				if elev_show_ports:
					_draw_item_handles(item, port_rect.position, port_rect.size)
				return
		# Pond surface catchment + hillside watershed share identity with the
		# pond_storage tank — draw only the tank chip (merged twin).
		if _is_pond_twin_hidden(item):
			return
		# Site Plan: circular transparent magnifier over the 3D twin (+ rim ports).
		if view_mode == GraphSiteLayout.VIEW_SITE:
			_draw_site_magnifier(item, Rect2(tl, sz), is_sel)
			_draw_item_handles(item, tl, sz)
			return
		_draw_site_plan_chip(item, Rect2(tl, sz), is_sel)
		if view_mode == GraphSiteLayout.VIEW_ELEVATION and elev_show_ports:
			_draw_item_handles(item, tl, sz)
		return

	# Storage used to SWELL up to 15 % with its fill level: the drawn card then
	# no longer matched its layout rect or hit rect, neighbours overlapped it,
	# and a layout could not keep cards apart. The fill shows inside the card.
	var rect    := Rect2(tl, sz)

	if itype in ["battery", "smartbattery", "resource"]:
		var level: float = clampf(float(specs.get("soc", specs.get("level", 0.0))), 0.0, 1.0)
		# Unlimited / conceptual tanks skip the near-full alert pulse.
		if itype == "resource" and bool(specs.get("unlimited_capacity", false)):
			pass
		else:
			# Near-full is a CAPACITY notice (more input will spill or be
			# curtailed), not a fault: one calm overflow-amber ripple. It was
			# three RED rings — the colour of a destroyed node — on a full,
			# perfectly healthy battery.
			var alert_threshold = float(specs.get("alert_threshold_pct", 95.0)) / 100.0
			if level >= alert_threshold:
				var wave_phase := fmod(_flow_phase * 0.8, 1.0)
				var wave_rect := rect.grow(maxf(3.0, 14.0 * _zoom) * wave_phase)
				var oc := GraphNodeState.C_OVERFLOW
				draw_rect(wave_rect, Color(oc.r, oc.g, oc.b, (1.0 - wave_phase) * 0.45), false,
					maxf(1.0, 1.5 * _zoom))

	# Blocked-family vibration (behind frame). RUNNING / alert outline halos are
	# drawn in the overlay pass so they stay rounded and consistent across V1/V2.
	var node_state := str(specs.get("node_state", ""))
	if GraphNodeState.is_blocked_family(node_state):
		# A slow deterministic shake: it used to re-roll randf on every redraw,
		# a nervous buzz that never settled.
		var ph := _flow_phase * TAU * 2.0 + float(absi(hash(iid)) % 97)
		var offset = Vector2(sin(ph * 3.1), cos(ph * 2.3)) * 1.5 * _zoom
		tl += offset
		rect.position += offset
		_draw_rounded_state_highlight(rect.grow(maxf(2.5, 3.0 * _zoom)),
			Color(0.9, 0.15, 0.2), 0.35, 0.0, 0)
	elif node_state.is_empty() and itype in ["appliance", "acload", "processor"]:
		# Legacy fallback for load nodes not yet writing node_state.
		var st := str(specs.get("current_state", "")).to_lower()
		var avg := float(specs.get("avg_watts", 0.0))
		if st == "on" or (st.is_empty() and avg > 0.5):
			_draw_rounded_state_highlight(rect.grow(maxf(2.5, 3.0 * _zoom)),
				GraphNodeState.C_RUNNING, 0.22, 0.0, 0)

	# Node background + border
	if itype == "pbi":
		_draw_pbi_body(rect, specs, item)
		_draw_item_handles(item, tl_orig, sz_orig)
		if is_sel:
			var center_pt = rect.position + rect.size * 0.5
			var rad = minf(rect.size.x, rect.size.y) * 0.5 + 4.0 * _zoom
			draw_arc(center_pt, rad, 0, TAU, 32, C_PRIMARY, 2.0 * _zoom)
		return

	# Node background + border
	var border_col := NODE_BORDER_COLORS.get(itype, C_BORDER) as Color

	if bool(item.get("is_ghost", false)):
		border_col = Color(border_col.r, border_col.g, border_col.b, 0.45)
	if is_sel:
		border_col = C_SELECTED_BORDER
	if itype in ["controller", "battery", "smartbattery"] and bool(specs.get("destroyed", false)):
		border_col = Color(0.95, 0.25, 0.25, 1.0)

	# Icon / GLB preview replaces the frame + title when requested (default on
	# for items that carry a model_id or icon glyph).
	if _icon_replaces_frame(specs):
		_draw_icon_as_node(rect, specs, border_col, is_sel)
		_draw_item_handles(item, tl_orig, sz_orig)
		if is_sel:
			draw_rect(rect.grow(maxf(1.0, 1.5 * _zoom)),
				Color(C_PRIMARY.r, C_PRIMARY.g, C_PRIMARY.b, 0.14), true)
			draw_rect(rect.grow(maxf(0.5, 1.0 * _zoom)),
				Color(C_PRIMARY.r, C_PRIMARY.g, C_PRIMARY.b, 0.9), false,
				maxf(1.0, 1.4 * _zoom))
		return

	_draw_node_frame(rect, border_col)

	# Title band
	var title_h := _title_band_height(sz.y)
	var title   := _type_title(itype, specs)
	_draw_title_band(rect, title_h, title, border_col)

	# Body content
	var body_rect := Rect2(tl + Vector2(0.0, title_h), sz - Vector2(0.0, title_h))
	match itype:
		"panel":
			_draw_panel_body(body_rect, specs)
		"wind":
			_draw_wind_body(body_rect, specs)
		"hydro":
			_draw_hydro_body(body_rect, specs)
		"battery", "smartbattery":
			_draw_battery_body(body_rect, specs, iid, rect)
		"controller":
			_draw_controller_body(body_rect, specs, iid, rect)
		"compound":
			_draw_compound_body(body_rect, specs, item)
		"appliance", "acload":
			_draw_load_body(body_rect, specs)
		"processor":
			_draw_processor_body(body_rect, specs)
		"resource":
			_draw_resource_body(body_rect, specs, item)
		"catchment":
			_draw_catchment_body(body_rect, specs)
		"plant":
			_draw_plant_body(body_rect, specs)
		"shelly4pm", "spiderbox", "breaker_panel":
			_draw_shelly4pm_body(body_rect, specs)
		_:
			_draw_generic_body(body_rect, specs)

	# Live / Sim data-source badge — shows whether the wattage / soc / state
	# currently displayed comes from real HA pushes or from the in-game
	# simulation.  Only meaningful for data-bearing node types.
	if itype in ["panel", "battery", "smartbattery", "controller",
			"appliance", "acload", "shelly4pm", "spiderbox", "breaker_panel"]:
		_draw_data_source_badge(rect, specs)

	# Port dots
	_draw_item_handles(item, tl_orig, sz_orig)

	# Selection glow (cyan tint)
	if is_sel:
		draw_rect(rect, Color(C_PRIMARY.r, C_PRIMARY.g, C_PRIMARY.b, 0.12))


## Right-edge of title-band badge that signals where the values currently
## drawn on this node are coming from:
##   📡 (green)  — LIVE HA push
##   🕒 (amber)  — HISTORICAL replay
##   💻 (muted)  — SIMULATOR / no HA link
##
## The badge sits in the title band's right-hand padding, so it never
## collides with the body content (wattages, SOC bars, circuit rows, …).
func _draw_data_source_badge(rect: Rect2, specs: Dictionary) -> void:
	var ha_live: Dictionary = (specs.get("ha_live", {}) as Dictionary)
	var fnt   := ThemeDB.fallback_font
	var sm := _cached_autoload("/root/SimMode")
	var icon_str: String = "💻"
	var icon_col: Color = C_TEXT_M
	if sm != null and not ha_live.is_empty():
		if bool(sm.call("is_live")):
			icon_str = "📡"
			icon_col = Color(0.27, 0.9, 0.42)
		elif bool(sm.call("is_historical")):
			icon_str = "🕒"
			icon_col = C_AMBER
	# Match the title band's vertical centring (see _draw_title_band) so the
	# badge sits on the same baseline as the type label.
	var band_h: float = _title_band_height(rect.size.y)
	var fsize_b := _fit_title_font_size(band_h)
	var cy: float = rect.position.y + band_h * 0.5 + fsize_b * 0.38
	var pos := Vector2(rect.position.x + rect.size.x - fsize_b - 8.0, cy)
	draw_string(fnt, pos, I18n.t(icon_str),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize_b, icon_col)


func _draw_node_frame(rect: Rect2, border_col: Color) -> void:
	# More sculpted rounded containers in V2.
	_draw_rounded_rect(Rect2(rect.position + Vector2(2.0, 3.0), rect.size), V2_NODE_SHADOW, 12)
	_draw_rounded_rect(rect, Color(0.07, 0.10, 0.19, 0.96), 12, Color(border_col.r * 0.55, border_col.g * 0.55, border_col.b * 0.55, 0.75), 1)
	_draw_rounded_rect(rect.grow(-1.5), Color(0, 0, 0, 0), 10, Color(border_col.r, border_col.g, border_col.b, 0.42), 1)


## True when the node should be drawn as a full-bleed icon/preview (no frame).
## Default ON when a GLB model_id is present; emoji-only nodes opt in via
## specs.icon_replaces_frame = true. The "card" display mode (View options ▾)
## forces classic framed cards for every node.
func _icon_replaces_frame(specs: Dictionary) -> bool:
	if node_display_mode == "card":
		return false
	var has_model := not str(specs.get("model_id", "")).is_empty()
	var has_icon := not str(specs.get("icon", "")).is_empty()
	if not has_model and not has_icon:
		return false
	if specs.has("icon_replaces_frame"):
		return bool(specs.get("icon_replaces_frame"))
	return has_model


## Full-node icon or GLB preview; ports + selection still drawn by the caller.
## The preview floats on the canvas (no dark plate behind it — the thumbnail
## texture is already alpha-transparent); an optional compact title band names
## the node (show_preview_labels).
func _draw_icon_as_node(rect: Rect2, specs: Dictionary, border_col: Color,
		is_sel: bool) -> void:
	var z := _zoom
	var pad := maxf(2.0, 3.0 * z)
	draw_rect(rect, Color(border_col.r, border_col.g, border_col.b,
		0.85 if is_sel else 0.30), false, maxf(1.0, 1.2 * z))
	var inner := rect.grow(-pad)
	if show_preview_labels:
		var band_h := clampf(15.0 * z, 9.0, 24.0)
		var title := str(specs.get("name", ""))
		if not title.is_empty() and rect.size.y > band_h * 2.0:
			_draw_title_band(rect, band_h, title, border_col)
			inner = Rect2(inner.position + Vector2(0.0, band_h),
				inner.size - Vector2(0.0, band_h))
	if _draw_model_preview_zone(inner, specs, 1.0):
		_draw_generator_caption(rect, specs)
		return
	var icon := str(specs.get("icon", ""))
	if icon.is_empty():
		icon = "⚙"
	var fnt := ThemeDB.fallback_font
	var fs := int(clampf(minf(inner.size.x, inner.size.y) * 0.62, 8.0, 240.0))
	var isz := fnt.get_string_size(icon, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pos := inner.position + (inner.size - isz) * 0.5 + Vector2(0.0, fs * 0.72)
	draw_string(fnt, pos, I18n.t(icon), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.95, 0.97, 1.0, 0.96))
	_draw_generator_caption(rect, specs)


## Live state strip under a generator's thumbnail: a model picture alone said
## nothing about whether the turbine was running (the 3D ring said RUNNING
## 288 W while the freeform node was a silent picture). Hydro reads the SAME
## state function as the 3D ring, so the two can never disagree.
func _draw_generator_caption(rect: Rect2, specs: Dictionary) -> void:
	var text := ""
	var col := Color(0.55, 0.60, 0.66)
	if str(specs.get("role", "")) == "siphon_hydro":
		var st: Dictionary = SiphonStateRing.state_for(specs)
		text = str(st.get("text", ""))
		col = SiphonStateRing.color_for(str(st.get("state", "")))
	elif specs.has("current_output_kw") and str(specs.get("model_id", "")) != "" \
			and (specs.has("rated_w") or specs.has("rotor_diameter_m")):
		var w := float(specs.get("current_output_kw", 0.0)) * 1000.0
		text = "%.0f W" % w
		col = SiphonStateRing.C_GEN if w > 1.0 else col
	if text.is_empty() or rect.size.y < 26.0:
		return
	var z := _zoom
	# Readable at the zooms freeform is actually used at (a 9 px floor was
	# legible only zoomed right in).
	var band_h := clampf(18.0 * z, 15.0, 26.0)
	var band := Rect2(Vector2(rect.position.x, rect.end.y - band_h), Vector2(rect.size.x, band_h))
	_draw_rounded_rect(band, Color(0.04, 0.06, 0.11, 0.86), 6)
	draw_rect(Rect2(band.position, Vector2(maxf(2.0, 3.0 * z), band.size.y)), col, true)
	draw_rect(rect, Color(col.r, col.g, col.b, 0.55), false, maxf(1.0, 1.4 * z))
	var fsize := int(clampf(band_h * 0.62, 10.0, 16.0))
	_draw_fitted_label(Vector2(band.position.x + maxf(4.0, 6.0 * z),
			band.position.y + band_h * 0.5 + fsize * 0.38), text,
			maxf(8.0, band.size.x - 10.0 * z), fsize, col.lerp(Color.WHITE, 0.25))


func _draw_title_band(rect: Rect2, band_h: float, title: String,
		accent: Color) -> void:
	var band := Rect2(rect.position, Vector2(rect.size.x, band_h))
	_draw_rounded_rect(band, Color(accent.r, accent.g, accent.b, 0.22), 11)
	_draw_rounded_rect(Rect2(band.position, Vector2(band.size.x, 2.0)), Color(V2_TITLE_GLOW.r, V2_TITLE_GLOW.g, V2_TITLE_GLOW.b, 0.72), 2)
	var fsize := _fit_title_font_size(band_h)
	var cy := rect.position.y + band_h * 0.5 + fsize * 0.38
	var pad_x := 10.0
	var max_w := maxf(8.0, rect.size.x - pad_x * 2.0)
	_draw_fitted_label(Vector2(rect.position.x + pad_x, cy), title, max_w, fsize, Color(0.93, 0.95, 0.99, 1.0))


func _draw_wind_body(rect: Rect2, specs: Dictionary) -> void:
	var fnt: Font = ThemeDB.fallback_font
	var inner: Rect2 = rect.grow(-4.0)
	var fsize: int = _fit_font_size(inner, 4, 9.0, 11.0)
	if inner.size.x < 4.0 or inner.size.y < 4.0:
		return
	var out_kw := float(specs.get("current_output_kw", 0.0))
	var producing := out_kw > 0.0001

	var used_preview := _draw_model_preview_zone(inner, specs, 0.48)
	if not used_preview:
		# Rotor glyph: hub + three blades, spun by the flow phase when producing.
		var hub := Vector2(inner.position.x + inner.size.x * 0.26,
			inner.position.y + inner.size.y * 0.40)
		var blade_len := minf(inner.size.y * 0.34, inner.size.x * 0.22)
		var col := NODE_BORDER_COLORS.get("wind", C_TEXT) as Color
		var spin := _flow_phase * 2.2 if producing else 0.0
		for b in 3:
			var ang := spin + float(b) * TAU / 3.0
			draw_line(hub, hub + Vector2(cos(ang), sin(ang)) * blade_len,
				Color(col.r, col.g, col.b, 0.9 if producing else 0.45), 2.0)
		draw_circle(hub, 3.0, col)
		# Tower
		draw_line(hub, Vector2(hub.x, inner.end.y - 2.0),
			Color(col.r, col.g, col.b, 0.5), 2.0)

	# Readouts at right
	var tx := inner.position.x + inner.size.x * 0.50
	var y := inner.position.y + fsize
	draw_string(fnt, Vector2(tx, y), I18n.f("Out {out_kw} W", {"out_kw": "%.0f" % ((out_kw * 1000.0))}),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize + 1, C_AMBER if producing else C_TEXT_M)
	y += fsize + 3.0
	draw_string(fnt, Vector2(tx, y), "⌀ %.1f m" % float(specs.get("rotor_diameter_m", 2.1)),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT)
	y += fsize + 2.0
	draw_string(fnt, Vector2(tx, y), I18n.f("hub {hub_height_m} m", {"hub_height_m": "%.0f" % (float(specs.get("hub_height_m", 10.0)))}),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT)
	y += fsize + 2.0
	draw_string(fnt, Vector2(tx, y), I18n.f("{rated_w} W max", {"rated_w": "%.0f" % (float(specs.get("rated_w", 1000.0)))}),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT_M)


func _draw_hydro_body(rect: Rect2, specs: Dictionary) -> void:
	var fnt: Font = ThemeDB.fallback_font
	var inner: Rect2 = rect.grow(-4.0)
	var fsize: int = _fit_font_size(inner, 4, 9.0, 11.0)
	if inner.size.x < 4.0 or inner.size.y < 4.0:
		return
	var out_kw := float(specs.get("current_output_kw", 0.0))
	var producing := out_kw > 0.0001
	var col := NODE_BORDER_COLORS.get("hydro", C_TEXT) as Color

	var used_preview := _draw_model_preview_zone(inner, specs, 0.48)
	if not used_preview:
		# Penstock glyph: sloped pipe into a runner wheel, ripple when producing.
		var top := Vector2(inner.position.x + 6.0, inner.position.y + 6.0)
		var wheel := Vector2(inner.position.x + inner.size.x * 0.26, inner.end.y - 12.0)
		draw_line(top, wheel, Color(col.r, col.g, col.b, 0.7), 3.0)
		draw_circle(wheel, 7.0, Color(col.r, col.g, col.b, 0.25))
		draw_circle(wheel, 7.0, col, false, 1.5)
		if producing:
			var ripple := 7.0 + 3.0 * (0.5 + 0.5 * sin(_flow_phase * 3.0))
			draw_circle(wheel, ripple, Color(col.r, col.g, col.b, 0.35), false, 1.0)

	# Readouts at right
	var tx := inner.position.x + inner.size.x * 0.50
	var y := inner.position.y + fsize
	draw_string(fnt, Vector2(tx, y), I18n.f("Out {out_kw} W", {"out_kw": "%.0f" % ((out_kw * 1000.0))}),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize + 1, C_AMBER if producing else C_TEXT_M)
	y += fsize + 3.0
	draw_string(fnt, Vector2(tx, y), I18n.f("head {gross_head_m} m", {"gross_head_m": "%.1f" % (float(specs.get("gross_head_m", 25.0)))}),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT)
	y += fsize + 2.0
	draw_string(fnt, Vector2(tx, y), "%.1f L/s" % float(specs.get("design_flow_lps", 3.0)),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT)
	y += fsize + 2.0
	var kind := str(specs.get("kind", "pelton")).replace("_", "-")
	draw_string(fnt, Vector2(tx, y), I18n.t(kind),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT_M)


func _draw_panel_body(rect: Rect2, specs: Dictionary) -> void:
	var fnt: Font     = ThemeDB.fallback_font
	var pad: float  = 4.0
	var inner: Rect2  = rect.grow(-pad)
	var fsize: int  = _fit_font_size(inner, 3, 9.0, 11.0)
	if inner.size.x < 4.0 or inner.size.y < 4.0:
		return
	# Visually “PV modules”: most of the body, stats on the right
	var split: float  = maxf(52.0, inner.size.x * 0.56)
	var grid_r: Rect2  = Rect2(
		inner.position, Vector2(minf(split, inner.size.x * 0.7), inner.size.y))
	_draw_solar_array_skin(grid_r)
	# Readouts at right
	var tx:  float  = grid_r.end.x + 6.0
	var y:  float  = inner.position.y + fsize
	var name_ := (specs.get("name", "Array") as String)
	if y + fsize * 3.0 > inner.end.y - 2.0:
		tx  = inner.position.x + 5.0
		y  = grid_r.end.y - fsize * 2.0 - 4.0
	draw_string(
		fnt, Vector2(tx, y), name_.substr(0, 22) if name_.length() > 22 else name_,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT)
	y  += fsize + 2.0
	var wmp:  float  = float(specs.get("wmp", 0.0))
	draw_string(fnt, Vector2(tx, y), "Σ %.0f W" % wmp,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize + 1, C_TEXT)
	y  += fsize + 2.0
	var out_kw: float  = float(specs.get("current_output_kw", 0.0))
	if out_kw > 0.0001 or wmp > 0.0:
		draw_string(fnt, Vector2(tx, y), I18n.f("Out {out_kw} W", {"out_kw": "%.0f" % ((out_kw * 1000.0))}),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_AMBER)
		y  += fsize + 2.0
	var voc:  float  = float(specs.get("voc", 0.0))
	var vmp:  float  = float(specs.get("vmp", 0.0))
	if voc > 0.0 and y < inner.end.y - 1.0:
		draw_string(fnt, Vector2(tx, y), I18n.f("Voc {voc}  Vmp {vmp}", {"voc": "%.0f" % voc, "vmp": "%.0f" % vmp}),
			HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, fsize - 1), C_TEXT_M)


## Grid of “cells” + bus bars to read as a small PV string.
func _draw_solar_array_skin(r: Rect2) -> void:
	var frame_c: Color  = Color(0.4, 0.48, 0.55, 0.95)
	var bg: Color  = Color(0.04, 0.09, 0.2)
	var cell := Color(0.1, 0.2, 0.38)
	var bus_pos := Color(0.9, 0.35, 0.25, 0.95)
	var bus_neg := Color(0.3, 0.32, 0.4, 0.9)
	# Chassis
	draw_rect(r, bg, true)
	draw_rect(r, frame_c, false)
	# 3×2 “modules”
	var gmar:  float  = 3.0
	var mod_r:  Rect2  = r.grow(-gmar)
	if mod_r.size.x < 8.0 or mod_r.size.y < 8.0:
		return
	var cols: int  = 3
	var rows:  int  = 2
	var cell_w: float  = (mod_r.size.x - 4.0) / float(cols)
	var cell_h: float  = (mod_r.size.y - 10.0) / float(rows) # leave bus strip
	for c in range(cols):
		for rr in range(rows):
			var cpos:  Vector2 = mod_r.position + Vector2(
				2.0 + float(c) * cell_w, 2.0 + float(rr) * cell_h)
			var cr:  Rect2  = Rect2(cpos, Vector2(maxf(2.0, cell_w - 1.0), maxf(2.0, cell_h - 1.0)))
			# Slight 3/4 “sun” sheen (top cell edge brighter)
			var hi: float  = 0.08 * float(1 - rr)
			var fill:  Color  = cell.lerp(Color(0.22, 0.42, 0.7), hi)
			draw_rect(cr, fill, true)
			# bus ribbon within cell (horizontal micro-lines)
			for k in 3:
				var ly: float  = cpos.y + 4.0 + float(k) * (cell_h * 0.2)
				draw_line(Vector2(cpos.x + 2, ly), Vector2(cpos.x + cr.size.x - 2, ly),
					Color(0.0, 0.0, 0.0, 0.25), 0.5)
			draw_rect(cr, Color(0.55, 0.65, 0.8, 0.35), false)
	# Bottom j-box / bus
	var bus_y:  float  = mod_r.end.y - 4.0
	var bus:  Rect2  = Rect2(Vector2(mod_r.position.x + 1.0, bus_y - 1.0),
		Vector2(mod_r.size.x - 2.0, 3.0))
	draw_rect(bus, bus_neg, true)
	var midx:  float  = bus.position.x + bus.size.x * 0.5
	draw_line(Vector2(bus.position.x + 1.0, bus_y), Vector2(midx - 3.0, bus_y), bus_pos, 1.2)
	draw_line(Vector2(midx + 3.0, bus_y), Vector2(bus.end.x - 1.0, bus_y), C_TEXT_S, 1.0)


func _draw_v_gradient_fill(r: Rect2, c_bot: Color, c_top: Color) -> void:
	if r.size.y < 0.5:
		return
	var n: int  = 12
	var hseg:  float  = r.size.y / float(n)
	for i in n:
		var t:  float  = float(i) / float(max(1, n - 1)) # i=0 bottom, i=n-1 top
		var c:  Color  = c_bot.lerp(c_top, t)
		# i=0: strip at bottom of rect
		var y0: float  = r.end.y - hseg * float(i + 1)
		var sh:  float  = hseg + 0.25
		draw_rect(Rect2(Vector2(r.position.x, y0), Vector2(r.size.x, sh)), c, true)


# --- V2 draw chrome (promoted from graph_canvas_v2 — single source of truth) ---
# graph_canvas_v2 is the only canvas instantiated at runtime, so these are the
# implementations that actually render. Kept here (not in the subclass) so there is
# one copy to edit. The consts + rounded-rect + flow-arrow helpers are shared by
# several node/wire draw methods below.
const V2_NODE_SHADOW := Color(0.0, 0.0, 0.0, 0.26)
const V2_TITLE_GLOW := Color(0.13, 0.83, 0.93, 0.14)
const V2_PORT_RING := Color(0.95, 0.97, 1.0, 0.75)


func _draw_rounded_rect(rect: Rect2, fill: Color, radius: int, border_col: Color = Color(0, 0, 0, 0), border_w: int = 0) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.set_corner_radius_all(radius)
	if border_w > 0 and border_col.a > 0.0:
		sb.set_border_width_all(border_w)
		sb.border_color = border_col
	draw_style_box(sb, rect)


func _draw_resource_flow_arrows_bezier(from: Vector2, c1: Vector2, c2: Vector2, to: Vector2,
		col: Color, body_w: float, reverse: bool, gscale: float) -> void:
	ResourceEdgeVis.draw_bezier_flow_arrows(
			self, from, c1, c2, to, col, body_w, _flow_phase, reverse, gscale)


func _draw_resource_flow_arrows_on_sample(sample_fn: Callable, col: Color, body_w: float,
		reverse: bool, gscale: float) -> void:
	ResourceEdgeVis.draw_sample_flow_arrows(
			self, sample_fn, col, body_w, _flow_phase, reverse, gscale)


func _draw_battery_body(rect: Rect2, specs: Dictionary, item_id: String = "",
		full_rect: Rect2 = Rect2()) -> void:
	var fnt := ThemeDB.fallback_font
	var fsize := _fit_font_size(rect, 3, 10.0, 12.0)
	# Destroyed (short circuit / overcharge): banner + reason + RESET button —
	# same contract as controllers; the press loop in _on_lmb_press is generic
	# over _controller_reset_rects, so registering here is all it takes.
	if bool(specs.get("destroyed", false)):
		var x0 := rect.position.x + 8.0
		var y0 := rect.position.y + fsize + 4.0
		draw_string(fnt, Vector2(x0, y0), "DESTROYED",
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(1.0, 0.35, 0.35))
		y0 += fsize + 4.0
		draw_string(fnt, Vector2(x0, y0), str(specs.get("destroyed_reason", "Electrical fault")),
			HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, fsize - 2), C_TEXT_M)
		var btn_w := minf(full_rect.size.x - 20.0, 88.0)
		var btn_h := 22.0
		var btn_rect := Rect2(
			full_rect.position.x + (full_rect.size.x - btn_w) * 0.5,
			full_rect.end.y - btn_h - 8.0, btn_w, btn_h)
		draw_rect(btn_rect, Color(0.15, 0.45, 0.22, 0.95), true)
		draw_rect(btn_rect, Color(0.35, 0.85, 0.45, 0.9), false, 1.5)
		draw_string(fnt, Vector2(btn_rect.position.x + 14.0, btn_rect.end.y - 6.0), "RESET",
			HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(9, fsize), Color(0.9, 1.0, 0.92))
		if not item_id.is_empty():
			_controller_reset_rects[item_id] = btn_rect
		return
	var soc := clampf(float(specs.get("soc", 0.5)), 0.0, 1.0)
	var x := rect.position.x + 8.0
	var y := rect.position.y + fsize + 4.0
	var kwh := float(specs.get("kwh", 0.0))
	draw_string(fnt, Vector2(x, y), I18n.f("{soc}%  {kwh}kWh", {"soc": "%.0f" % (soc * 100.0), "kwh": "%.1f" % kwh}), HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.94, 0.99, 0.95, 1.0))
	y += fsize + 4.0

	# Battery silhouette: rounded can + top terminal cap.
	var body := Rect2(Vector2(x, y), Vector2(rect.size.x - 16.0, rect.size.y - (y - rect.position.y) - 6.0))
	_draw_rounded_rect(body, Color(0.07, 0.15, 0.12, 0.97), 9, Color(0.35, 0.90, 0.62, 0.52), 1)
	var cap_w := maxf(14.0, body.size.x * 0.22)
	var cap_h := 4.0
	var cap := Rect2(Vector2(body.position.x + (body.size.x - cap_w) * 0.5, body.position.y - cap_h - 1.0), Vector2(cap_w, cap_h))
	_draw_rounded_rect(cap, Color(0.18, 0.27, 0.22, 0.96), 2, Color(0.52, 0.95, 0.72, 0.35), 1)

	# Full-body reservoir: charge fills entire battery interior from bottom.
	var reservoir := Rect2(body.position + Vector2(3.0, 3.0), body.size - Vector2(6.0, 6.0))
	_draw_rounded_rect(reservoir, Color(0.04, 0.08, 0.07, 0.98), 6, Color(0.26, 0.40, 0.33, 0.8), 1)
	var fill_h := maxf(2.0, (reservoir.size.y - 2.0) * soc)
	var fill_col := Color(0.25, 0.92, 0.56, 0.96) if soc > 0.28 else Color(0.95, 0.63, 0.22, 0.95)
	var reservoir_fill := Rect2(
		Vector2(reservoir.position.x + 1.0, reservoir.position.y + reservoir.size.y - 1.0 - fill_h),
		Vector2(reservoir.size.x - 2.0, fill_h)
	)
	_draw_rounded_rect(reservoir_fill, fill_col, 5)
	draw_rect(Rect2(Vector2(reservoir_fill.position.x, reservoir_fill.position.y), Vector2(reservoir_fill.size.x, minf(2.0, reservoir_fill.size.y))), Color(0.88, 1.0, 0.92, 0.32), true)

	# Overlay text + optional per-cell bars float above the reservoir fill.
	var info_x := reservoir.position.x + 7.0
	var info_y := body.position.y + fsize
	var _chem_tag := BatteryChemistry.label(BatteryChemistry.infer(specs))
	var _v_line := I18n.f("{voltage}V  {ah}Ah", {"voltage": "%.0f" % (float(specs.get("voltage", 12.0))), "ah": "%.0f" % (float(specs.get("ah", 0.0)))})
	if not _chem_tag.is_empty():
		_v_line += "  " + _chem_tag
	draw_string(fnt, Vector2(info_x, info_y), I18n.t(_v_line), HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, fsize - 1), Color(0.80, 0.95, 0.87, 0.96))
	info_y += maxi(9, fsize - 1) + 3.0
	draw_string(fnt, Vector2(info_x, info_y), I18n.f("Charge {soc}%", {"soc": "%.0f" % ((soc * 100.0))}), HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, fsize - 1), Color(0.66, 0.93, 0.77, 0.95))
	info_y += maxi(8, fsize - 2) + 5.0

	var cell_view_mode := bool(specs.get("cell_view_mode", false))
	var cell_gap := 2.0
	var cell_cols := 8 if cell_view_mode else 4
	var cell_area_w := maxf(22.0, reservoir.size.x - 14.0)
	var cw := (cell_area_w - float(cell_cols - 1) * cell_gap) / float(cell_cols)
	for i in range(cell_cols):
		var cp := Vector2(info_x + float(i) * (cw + cell_gap), info_y)
		var ch := maxf(9.0, reservoir.end.y - cp.y - 4.0)
		var crect := Rect2(cp, Vector2(cw, ch))
		_draw_rounded_rect(crect, Color(0.08, 0.21, 0.15, 0.52), 2, Color(0.46, 0.92, 0.69, 0.26), 1)
		var phase := _flow_phase + float(i) * 0.55
		var fill := clampf(soc + 0.07 * sin(phase), 0.06, 0.98)
		var fh := (crect.size.y - 2.0) * fill
		var cfill := Rect2(Vector2(crect.position.x + 1.0, crect.position.y + crect.size.y - 1.0 - fh), Vector2(crect.size.x - 2.0, fh))
		_draw_rounded_rect(cfill, Color(0.39, 0.90, 0.62, 0.78), 2)
	if cell_view_mode:
		draw_string(fnt, Vector2(info_x, rect.position.y + rect.size.y - 2.0), I18n.t("Cell detail mode"), HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, fsize - 2), Color(0.76, 0.96, 0.85, 0.92))


func _draw_controller_body(body_rect: Rect2, specs: Dictionary, item_id: String = "",
		full_rect: Rect2 = Rect2()) -> void:
	var fnt   := ThemeDB.fallback_font
	var fsize := _fit_font_size(body_rect, 1, 11.0)
	var x     := body_rect.position.x + 10.0
	var y     := body_rect.position.y + fsize + 6.0
	var name_ := specs.get("name", "MPPT Controller") as String
	var destroyed := bool(specs.get("destroyed", false))
	if destroyed:
		name_ = "DESTROYED"
	draw_string(fnt, Vector2(x, y), I18n.t(name_),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(1.0, 0.35, 0.35) if destroyed else C_TEXT)
	# Live current-limit readout (GraphDcElectrical throttle telemetry): amber
	# when the controller is clipping the array — the tutorial's core feedback.
	if not destroyed and bool(specs.get("dc_clipped", false)):
		y += fsize + 3.0
		draw_string(fnt, Vector2(x, y), I18n.f("⚡ {dc_delivered_w} W ({dc_bus_v} V × {max_charge_amps} A cap)", {"dc_delivered_w": "%.0f" % (float(specs.get("dc_delivered_w", 0.0))), "dc_bus_v": "%.0f" % (float(specs.get("dc_bus_v", 0.0))), "max_charge_amps": "%.0f" % (float(specs.get("max_charge_amps", 0.0)))}),
			HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, fsize - 2), Color(0.95, 0.72, 0.20))
	if destroyed:
		var reason := str(specs.get("destroyed_reason", "Over-voltage fault"))
		y += fsize + 4.0
		draw_string(fnt, Vector2(x, y), I18n.t(reason),
			HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, fsize - 2), C_TEXT_M)
		var btn_w := minf(full_rect.size.x - 20.0, 88.0)
		var btn_h := 22.0
		var btn_rect := Rect2(
			full_rect.position.x + (full_rect.size.x - btn_w) * 0.5,
			full_rect.end.y - btn_h - 8.0, btn_w, btn_h)
		draw_rect(btn_rect, Color(0.15, 0.45, 0.22, 0.95), true)
		draw_rect(btn_rect, Color(0.35, 0.85, 0.45, 0.9), false, 1.5)
		draw_string(fnt, Vector2(btn_rect.position.x + 14.0, btn_rect.end.y - 6.0), "RESET",
			HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(9, fsize), Color(0.9, 1.0, 0.92))
		if not item_id.is_empty():
			_controller_reset_rects[item_id] = btn_rect


## Deterministic per-particle noise in [0,1) — the canvas redraws on an interval
## rather than every frame, so particle angles/speeds must not be re-rolled.
static func _fx_rand(seed_v: int, idx: int, salt: int) -> float:
	var h: int = absi((seed_v * 73856093) ^ (idx * 19349663) ^ (salt * 83492791))
	return float(h % 1000003) / 1000003.0


## Ballistic particle position: radial launch with linear drag, plus gravity.
static func _fx_particle_pos(c: Vector2, ang: float, spd: float, t: float,
		scale_px: float) -> Vector2:
	var dist := spd * (1.0 - exp(-2.6 * t)) / 2.6
	return c + Vector2(cos(ang), sin(ang)) * dist \
		+ Vector2(0.0, 340.0 * scale_px * t * t * 0.5)


func _draw_destroy_fx() -> void:
	for fx_v in _destroy_fx:
		if not (fx_v is Dictionary):
			continue
		var fx: Dictionary = fx_v
		var age := float(fx.get("age", 0.0))
		var c: Vector2 = fx.get("center", Vector2.ZERO)
		var sd := int(fx.get("seed", 0))
		var s := maxf(_zoom, 0.35)

		# 1) Flash — the whole canvas blows out white for a couple of frames.
		var fl := fx_stage(age, 0.0, 0.08)
		if fl < 1.0:
			draw_rect(Rect2(Vector2.ZERO, size),
				Color(1.0, 0.96, 0.88, (1.0 - fl) * 0.55))

		# 1b) Second arc-flash a beat later — a re-strike, tighter and bluer
		# than the main blast, plus its own small shockwave so the burst reads
		# as two distinct hits rather than one long fade.
		var crack := fx_stage(age, FX_CRACK_AT, FX_CRACK_AT + FX_CRACK_S)
		if crack > 0.0 and crack < 1.0:
			draw_rect(Rect2(Vector2.ZERO, size),
				Color(0.85, 0.92, 1.0, (1.0 - crack) * 0.30))
			draw_circle(c, (10.0 + 46.0 * crack) * s,
				Color(0.80, 0.90, 1.0, (1.0 - crack) * 0.55))
			draw_arc(c, (16.0 + 90.0 * crack) * s, 0.0, TAU, 40,
				Color(0.85, 0.94, 1.0, (1.0 - crack) * 0.6),
				maxf(2.5 * (1.0 - crack), 0.6) * s, true)

		# 2) Fireball — nested shells cooling along the ember ramp.
		var fb := fx_stage(age, 0.0, 0.35)
		if fb < 1.0:
			var r := (14.0 + 62.0 * (1.0 - pow(1.0 - fb, 3.0))) * s
			for k in 5:
				var kt := float(k) / 4.0
				var col := fx_fire_color(kt * 0.7 + fb * 0.3)
				col.a = (1.0 - fb) * (1.0 - kt * 0.55)
				draw_circle(c, r * (1.0 - kt * 0.62), col)

		# 3) Shockwave rings.
		for w in 2:
			var w0 := 0.05 + float(w) * 0.12
			var sw := fx_stage(age, w0, w0 + 0.75)
			if sw > 0.0 and sw < 1.0:
				draw_arc(c, (10.0 + 150.0 * sw) * s, 0.0, TAU, 48,
					Color(1.0, 0.86, 0.62, (1.0 - sw) * 0.5),
					maxf(3.0 * (1.0 - sw), 0.6) * s, true)

		# 4) Embers — drawn as short motion streaks, not static dots.
		for i in FX_EMBERS:
			var life := 0.7 + _fx_rand(sd, i, 3) * 0.9
			if age > life:
				continue
			var ang := _fx_rand(sd, i, 1) * TAU
			var spd := (140.0 + _fx_rand(sd, i, 2) * 320.0) * s
			var u := age / life
			var col := fx_fire_color(u)
			col.a = (1.0 - u) * 0.95
			draw_line(_fx_particle_pos(c, ang, spd, maxf(age - 0.045, 0.0), s),
				_fx_particle_pos(c, ang, spd, age, s),
				col, maxf(2.4 * (1.0 - u), 0.7) * s, true)

		# 5) Debris — tumbling dark chunks.
		for i in FX_DEBRIS:
			var life := 0.8 + _fx_rand(sd, i, 13) * 0.6
			if age > life:
				continue
			var p := _fx_particle_pos(c, _fx_rand(sd, i, 11) * TAU,
				(90.0 + _fx_rand(sd, i, 12) * 190.0) * s, age, s)
			var spin := (_fx_rand(sd, i, 14) - 0.5) * 18.0 * age
			var half := (2.5 + _fx_rand(sd, i, 15) * 3.5) * s
			var quad := PackedVector2Array()
			for k in 4:
				var a2 := spin + float(k) * TAU * 0.25 + PI * 0.25
				quad.append(p + Vector2(cos(a2), sin(a2)) * half)
			draw_colored_polygon(quad,
				Color(0.16, 0.14, 0.15, clampf(1.0 - age / life, 0.0, 1.0)))

		# 6) Smoke — rises and spreads, outlasting the fire.
		var sm := fx_stage(age, 0.25, FX_LIFETIME)
		if sm > 0.0 and sm < 1.0:
			for i in 9:
				var p := c + Vector2(cos(_fx_rand(sd, i, 21) * TAU),
						sin(_fx_rand(sd, i, 21) * TAU)) \
						* (8.0 + _fx_rand(sd, i, 22) * 34.0) * s * (0.5 + sm) \
					- Vector2(0.0, (30.0 + _fx_rand(sd, i, 23) * 70.0) * s * sm)
				draw_circle(p,
					(7.0 + _fx_rand(sd, i, 24) * 9.0) * s * (0.6 + sm * 1.4),
					Color(0.30, 0.29, 0.31, (1.0 - sm) * 0.34))


func _has_live_destroy_fx() -> bool:
	return not _destroy_fx.is_empty()


## Summed shake offset from every live burst (zero once they age out).
func _fx_shake_now() -> Vector2:
	var out := Vector2.ZERO
	for fx_v in _destroy_fx:
		if fx_v is Dictionary:
			out += fx_shake_offset(float((fx_v as Dictionary).get("age", 0.0)))
	return out


func _draw_load_body(rect: Rect2, specs: Dictionary) -> void:
	var fnt   := ThemeDB.fallback_font
	var fsize := _fit_font_size(rect, 2, 11.0)
	var x     := rect.position.x + 10.0
	var y     := rect.position.y + fsize + 6.0
	var name_ := specs.get("name", "Load") as String
	draw_string(fnt, Vector2(x, y), I18n.t(name_),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT_S)
	y += fsize + 4.0
	# Use avg_watts (live) if present, fall back to watts or max_watts
	var avg_w := float(specs.get("avg_watts", specs.get("watts", specs.get("max_watts", 0.0))))
	var state := specs.get("current_state", "") as String
	# Dim the wattage label when device is off
	var w_color := C_TEXT
	if state == "off" or (state.is_empty() and avg_w <= 0.0 and specs.has("max_watts")):
		w_color = C_TEXT_M
	draw_string(fnt, Vector2(x, y), "%.0f W" % avg_w,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize + 2, w_color)
	# ON / OFF badge for virtual (bridge-managed) device nodes
	if not state.is_empty():
		var badge := "● ON" if state == "on" else "○ OFF"
		var bcol  := Color(0.27, 0.9, 0.42) if state == "on" else C_TEXT_M
		var bx    := rect.position.x + rect.size.x - 38.0
		draw_string(fnt, Vector2(bx, y), I18n.t(badge),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, bcol)


func _draw_generic_body(rect: Rect2, specs: Dictionary) -> void:
	var fnt   := ThemeDB.fallback_font
	var inner := rect.grow(-4.0)
	var fsize := _fit_font_size(inner, 1, 10.0)
	var used_preview := _draw_model_preview_zone(inner, specs, 0.42)
	var x := inner.position.x + (inner.size.x * 0.46 if used_preview else 8.0)
	var y := inner.position.y + fsize + 6.0
	var name_ := specs.get("name", "") as String
	if not name_.is_empty():
		draw_string(fnt, Vector2(x, y), I18n.t(name_),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT_S)


## True when a compound should render like a single battery (tall SOC fill)
## instead of a generic supernode miniature / bank grid. Covers Combine →
## Battery Bank (`compound_kind`), opt-in `display_as_battery`, and component
## defs whose id is a battery bank (e.g. StarShade's `starshade_battery_bank`).
func _compound_displays_as_battery(specs: Dictionary) -> bool:
	if bool(specs.get("display_as_battery", false)):
		return true
	if str(specs.get("compound_kind", "")) == "battery_bank":
		return true
	var def_id := str(specs.get("definition_id", "")).to_lower()
	return def_id.contains("battery_bank")


## Energy-weighted SOC of battery/smartbattery children inside a compound's
## child scope (parallel or series — energy weighting is correct for both when
## SolarUI keeps leaf SOCs in lock-step). Falls back to specs.soc when empty.
func _aggregate_child_battery_soc(compound: Dictionary) -> float:
	var specs: Dictionary = compound.get("specs", {}) as Dictionary
	var fallback := clampf(float(specs.get("soc", 0.5)), 0.0, 1.0)
	if model == null:
		return fallback
	var child_scope := str(compound.get("child_scope_id", ""))
	if child_scope.is_empty():
		return fallback
	var weighted := 0.0
	var total_kwh := 0.0
	var kids: Array = model.get_items_in_scope(child_scope) if model.has_method("get_items_in_scope") else []
	for kid_v: Variant in kids:
		if not (kid_v is Dictionary):
			continue
		var kid: Dictionary = kid_v as Dictionary
		var kt := str(kid.get("type", ""))
		if kt not in ["battery", "smartbattery"]:
			continue
		var ksp: Dictionary = kid.get("specs", {}) as Dictionary
		var kwh := float(ksp.get("kwh", 0.0))
		if kwh <= 0.0:
			kwh = 1.0
		weighted += kwh * clampf(float(ksp.get("soc", 0.5)), 0.0, 1.0)
		total_kwh += kwh
	if total_kwh <= 0.0:
		return fallback
	return weighted / total_kwh


func _draw_compound_body(rect: Rect2, specs: Dictionary, item: Dictionary = {}) -> void:
	# Optional banner: a super-node can present a 2D image of its real-world
	# subject (the StarShade GLB, etc.) in place of the child-graph miniature —
	# same GLB-thumbnail path processor cards use.
	if _draw_compound_banner(rect, specs):
		return
	# A festival CAMP reads as people + the loops it has not closed — never as
	# a miniature of its tanks (fifty of those per redraw is the one thing
	# that made the festival canvas crawl). `camp_open` / `camp_morale` are
	# stamped onto the compound by the view's 1 s ledger refresh.
	if specs.has("camp_lot_id"):
		_draw_camp_card(rect, specs, str(item.get("id", "")))
		return
	# When the super-node is drawn large enough on screen, show a live miniature
	# of its child canvas (TouchDesigner-style) instead of a plain text summary,
	# so a collapsed group still reads as "a system inside a node". LOD-gated on
	# the on-screen rect size so deep graphs stay cheap.
	if _draw_compound_miniature(rect, specs, item):
		return
	var fnt := ThemeDB.fallback_font
	var fsize := _fit_font_size(rect, 2, 10.0, 11.0)
	var x := rect.position.x + 8.0
	var y := rect.position.y + fsize + 4.0
	var summary: String = specs.get("summary", "Nested graph") as String
	draw_string(fnt, Vector2(x, y), I18n.t(summary),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT_S)
	y += fsize + 4.0
	var child_count: int = int(specs.get("child_count", 0))
	var port_in: int = int(specs.get("port_in_count", 0))
	var port_out: int = int(specs.get("port_out_count", 0))
	draw_string(fnt, Vector2(x, y), I18n.f("{child_count} inside", {"child_count": UiText.count(child_count, "node")}),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT)
	y += fsize + 3.0
	draw_string(fnt, Vector2(x, y), I18n.f("In {port_in}  Out {port_out}", {"port_in": "%d" % port_in, "port_out": "%d" % port_out}),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT_M)


## The camp card: headcount + morale band in the band's colour, then one line
## per open loop ("⚠ water in", "⚠ blackwater out"). Nothing here walks the
## model — the view precomputes `camp_open` and `camp_morale`.
func _draw_camp_card(rect: Rect2, specs: Dictionary, item_id: String = "") -> void:
	var fnt := ThemeDB.fallback_font
	var fsize := _fit_font_size(rect, 2, 10.0, 11.0)
	var x := rect.position.x + 8.0
	var y := rect.position.y + fsize + 4.0
	# "Watch" pill, bottom-right: the click-through from the card to the
	# settlement view over this camp. Registered for _on_lmb_press like the
	# controller's RESET; drawn only when the card has room for it.
	if not item_id.is_empty() and rect.size.x >= 90.0 and rect.size.y >= 34.0:
		var pw := 46.0 * clampf(_zoom, 0.75, 1.5)
		var ph := (fsize + 6.0)
		var pill := Rect2(rect.end - Vector2(pw + 5.0, ph + 4.0), Vector2(pw, ph))
		draw_rect(pill, Color(0.18, 0.32, 0.5, 0.9), true)
		draw_string(fnt, Vector2(pill.position.x + 7.0, pill.end.y - 5.0), "Watch",
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.92, 0.96, 1.0))
		_camp_watch_rects[item_id] = pill
	var n := int(specs.get("camp_headcount", 0))
	var present := int(specs.get("camp_present", n))
	var morale := float(specs.get("camp_morale", -1.0))
	var head := "👥 %d" % present
	if present != n:
		head += I18n.f(" of {value}", {"value": "%d" % n})
	var col := C_TEXT
	if morale >= 0.0:
		head += " · " + NpcMorale.label(morale)
		col = NpcMorale.color(morale)
	draw_string(fnt, Vector2(x, y), I18n.t(head), HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, col)
	y += fsize + 4.0
	# Power line (the simplified per-camp model): SOC, in, out, hours left.
	if specs.has("camp_soc"):
		var soc := float(specs.get("camp_soc", 0.0))
		var txt := I18n.f("⚡ {soc}% · {camp_pv_kw} kW in · {camp_load_kw} kW out", {"soc": "%d" % (int(round(soc * 100.0))), "camp_pv_kw": "%.1f" % (float(specs.get("camp_pv_kw", 0.0))), "camp_load_kw": "%.1f" % (float(specs.get("camp_load_kw", 0.0)))})
		var hl := float(specs.get("camp_hours_left", -1.0))
		if hl >= 0.0 and hl < 48.0:
			txt += " · %.0f h" % hl
		var pcol := C_TEXT_M if bool(specs.get("camp_ac", true)) else Color(0.95, 0.4, 0.4)
		draw_string(fnt, Vector2(x, y), I18n.t(txt), HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, pcol)
		y += fsize + 3.0
	var open: Array = specs.get("camp_open", [])
	if open.is_empty():
		draw_string(fnt, Vector2(x, y), I18n.t("all loops closed"), HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT_M)
		return
	var lines := 0
	for kind in open:
		if y > rect.end.y - 2.0:
			break
		var k := str(kind)
		var is_out := k == "greywater" or k == "blackwater" or k == "food_waste"
		draw_string(fnt, Vector2(x, y), "⚠ %s %s" % [k, "out" if is_out else "in"],
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.95, 0.75, 0.3))
		y += fsize + 2.0
		lines += 1


## Draw a super-node's 2D banner image (its `model_id` GLB thumbnail) filling the
## body, with a name header. Returns true when it drew. Opt-in via `node_banner`
## (or any generic compound that carries a `model_id`); an aerial/photo subject
## reads as "this node IS a real thing" rather than a graph-in-a-box.
func _draw_compound_banner(rect: Rect2, specs: Dictionary) -> bool:
	if not bool(specs.get("node_banner", false)):
		return false
	if str(specs.get("model_id", "")).is_empty():
		return false
	if rect.size.x < 24.0 or rect.size.y < 24.0:
		return false
	# The title band already shows the name — fill the whole body with the image.
	var img := rect.grow(-3.0)
	if img.size.x < 8.0 or img.size.y < 8.0:
		return true
	# width_frac 1.0 → fill the body zone with the aspect-fit GLB thumbnail.
	if not _draw_model_preview_zone(img, specs, 1.0):
		# No cached render yet (request is queued): show a soft placeholder so the
		# node doesn't fall back to the miniature and flicker when the image lands.
		draw_rect(img, Color(0.05, 0.08, 0.14, 0.85), true)
		var fnt := ThemeDB.fallback_font
		var glyph := str(specs.get("icon", "✨"))
		var fs := int(clampf(minf(img.size.x, img.size.y) * 0.5, 8.0, 120.0))
		var gsz := fnt.get_string_size(glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(fnt, img.position + Vector2(
			(img.size.x - gsz.x) * 0.5, (img.size.y + gsz.y * 0.55) * 0.5),
			I18n.t(glyph), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.6, 0.7, 0.95, 0.5))
	return true


## Minimum on-screen body size (px) before the child-canvas miniature draws.
const COMPOUND_MINI_MIN_PX := 66.0


## Live miniature of a generic super-node's child scope, fitted into `rect`.
## Returns true when it drew (caller then skips the text summary). Only generic
## compounds (kind == "") get this — arrays/banks/load-groups have bespoke bodies.
func _draw_compound_miniature(rect: Rect2, specs: Dictionary, item: Dictionary) -> bool:
	if str(specs.get("compound_kind", "")) != "":
		return false
	# Battery banks render as one tall SOC cell (V2 freeform), not a mini graph.
	if _compound_displays_as_battery(specs):
		return false
	if model == null or item.is_empty():
		return false
	if rect.size.x < COMPOUND_MINI_MIN_PX or rect.size.y < COMPOUND_MINI_MIN_PX:
		return false
	var child_scope := str(item.get("child_scope_id", ""))
	if child_scope.is_empty():
		return false
	var kids: Array = model.get_items_in_scope(child_scope)
	if kids.is_empty():
		return false
	# Child bounding box in graph coords.
	var min_x := 1e20
	var min_y := 1e20
	var max_x := -1e20
	var max_y := -1e20
	for k_v in kids:
		var k := k_v as Dictionary
		var kx := float(k.get("x", 0.0))
		var ky := float(k.get("y", 0.0))
		var kw := float(k.get("width", 120.0))
		var kh := float(k.get("height", 90.0))
		min_x = minf(min_x, kx); min_y = minf(min_y, ky)
		max_x = maxf(max_x, kx + kw); max_y = maxf(max_y, ky + kh)
	var span_x := maxf(max_x - min_x, 1.0)
	var span_y := maxf(max_y - min_y, 1.0)
	# Header strip for the name, remainder is the preview viewport.
	var header := clampf(rect.size.y * 0.22, 10.0, 20.0)
	var pad := 4.0
	var view := Rect2(rect.position + Vector2(pad, header),
		rect.size - Vector2(pad * 2.0, header + pad))
	if view.size.x <= 2.0 or view.size.y <= 2.0:
		return false
	var s := minf(view.size.x / span_x, view.size.y / span_y)
	var off := view.position + (view.size - Vector2(span_x, span_y) * s) * 0.5
	var to_mini := func(gx: float, gy: float) -> Vector2:
		return off + Vector2(gx - min_x, gy - min_y) * s
	# Name header.
	var fnt := ThemeDB.fallback_font
	var name_s := str(specs.get("name", "Super Node"))
	var hf := clampf(header - 4.0, 7.0, 13.0)
	draw_string(fnt, rect.position + Vector2(6.0, hf), I18n.t(name_s),
		HORIZONTAL_ALIGNMENT_LEFT, rect.size.x - 10.0, int(hf), C_TEXT_S)
	# Wires first (behind node chips).
	var centers: Dictionary = {}
	for k_v in kids:
		var k := k_v as Dictionary
		var cx := float(k.get("x", 0.0)) + float(k.get("width", 120.0)) * 0.5
		var cy := float(k.get("y", 0.0)) + float(k.get("height", 90.0)) * 0.5
		centers[str(k.get("id", ""))] = to_mini.call(cx, cy)
	for c_v in model.get_connections_in_scope(child_scope):
		var c := c_v as Dictionary
		var a: Variant = centers.get(str(c.get("source_item_id", "")))
		var b: Variant = centers.get(str(c.get("target_item_id", "")))
		if a is Vector2 and b is Vector2:
			var lit := bool(c.get("flow_active", false))
			draw_line(a, b, Color(C_PRIMARY.r, C_PRIMARY.g, C_PRIMARY.b, 0.7 if lit else 0.35),
				maxf(1.0, 1.2 * s if s > 0.0 else 1.0))
	# Node chips.
	for k_v in kids:
		var k := k_v as Dictionary
		var col := NODE_BORDER_COLORS.get(str(k.get("type", "")), C_BORDER) as Color
		var chip := Rect2(
			to_mini.call(float(k.get("x", 0.0)), float(k.get("y", 0.0))),
			Vector2(float(k.get("width", 120.0)), float(k.get("height", 90.0))) * s)
		chip = chip.grow(-maxf(0.0, 0.5))
		draw_rect(chip, Color(col.r, col.g, col.b, 0.35), true)
		draw_rect(chip, Color(col.r, col.g, col.b, 0.9), false, 1.0)
	return true


## Processor: converts energy + resources into outputs (pump, shredder, reactor…)
func _draw_processor_body(rect: Rect2, specs: Dictionary) -> void:
	var fnt   := ThemeDB.fallback_font
	var inner := rect.grow(-4.0)
	var fsize := _fit_font_size(inner, 3, 10.0, 12.0)
	var used_preview := _draw_model_preview_zone(inner, specs, 0.42)
	var x := inner.position.x + (inner.size.x * 0.46 if used_preview else 10.0)
	var y := inner.position.y + fsize + 5.0
	var name_ := specs.get("name", "Processor") as String
	draw_string(fnt, Vector2(x, y), I18n.t(name_),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT_S)
	y += fsize + 4.0
	var es: String = str(specs.get("energy_source", "ac"))
	if es.is_empty() and float(specs.get("watts", 0.0)) > 0.0:
		es = "ac"
	if es == "ac":
		draw_string(fnt, Vector2(x, y), I18n.t("⚡ AC in (top port)"),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 1, C_AMBER)
		y += fsize + 2.0
	var watts: float = float(specs.get("watts", specs.get("max_watts", 0.0)))
	if watts > 0.0:
		draw_string(fnt, Vector2(x, y), "%.0f W" % watts,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize + 2, C_TEXT)
		y += fsize + 4.0
	var rate_str: String = specs.get("output_rate", "") as String
	if not rate_str.is_empty():
		draw_string(fnt, Vector2(x, y), I18n.t(rate_str),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT_M)
	for dc_o: Variant in (specs.get("outputs", []) as Array):
		if dc_o is Dictionary and str((dc_o as Dictionary).get("kind", "")) == "dc_electricity":
			var dc_w: float = float(specs.get("current_output_kw", 0.0)) * 1000.0
			draw_string(fnt, Vector2(x, y), "⚡ %.0f W" % dc_w,
				HORIZONTAL_ALIGNMENT_LEFT, -1, fsize + 1,
				C_AMBER if dc_w > WIRE_DEAD_W else C_TEXT_M)
			y += fsize + 4.0
			break


## Draw a cached GLB card snapshot in the left zone of a node body.
## Returns true when a texture was drawn (caller should skip procedural glyph).
func _draw_model_preview_zone(inner: Rect2, specs: Dictionary, width_frac: float = 0.48) -> bool:
	if model_preview_service == null or not is_instance_valid(model_preview_service):
		return false
	if str(specs.get("model_id", "")).is_empty():
		return false
	if not model_preview_service.has_method("get_or_request"):
		return false
	var tex: ImageTexture = model_preview_service.call("get_or_request", specs) as ImageTexture
	if tex == null:
		return false
	var zone_w := maxf(24.0, inner.size.x * width_frac)
	var zone := Rect2(inner.position, Vector2(zone_w, inner.size.y))
	# Keep aspect: fit texture inside zone, centered.
	var tex_sz := tex.get_size()
	if tex_sz.x < 1.0 or tex_sz.y < 1.0:
		return false
	var scale := minf(zone.size.x / tex_sz.x, zone.size.y / tex_sz.y)
	var draw_sz := tex_sz * scale
	var draw_pos := zone.position + (zone.size - draw_sz) * 0.5
	draw_texture_rect(tex, Rect2(draw_pos, draw_sz), false)
	return true


## Shelly Pro 4PM: four metered 16 A AC circuits with on/off state and power readings.
func _draw_shelly4pm_body(rect: Rect2, specs: Dictionary) -> void:
	var fnt   := ThemeDB.fallback_font
	var pad   := 5.0
	var inner := rect.grow(-pad)
	var fsize := _fit_font_size(inner, 2, 9.0, 11.0)
	if inner.size.y < 16.0 or inner.size.x < 24.0:
		return

	# Total power header
	var total_w := 0.0
	for ci: int in 4:
		total_w += float(specs.get("c%d_power_w" % ci, 0.0))
	var y := inner.position.y + fsize + 1.0
	draw_string(fnt, Vector2(inner.position.x, y),
		I18n.f("Total  {total_w} W", {"total_w": "%.0f" % total_w}),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_AMBER)
	y += fsize + 5.0

	# Four circuit rows
	var rows_h   := inner.end.y - y
	var row_h    := maxf(14.0, rows_h / 4.0)
	var dot_r    := maxf(3.0, 3.5 * sqrt(_zoom))
	var accent   := Color(0.588, 0.322, 0.933, 1.0)   # matches shelly4pm border

	for ci: int in 4:
		var ci_name  := specs.get("c%d_name" % ci, "Ckt %d" % ci) as String
		var ci_power := float(specs.get("c%d_power_w" % ci, 0.0))
		var ci_on    := bool(specs.get("c%d_on" % ci, false))

		# Row background tint when circuit is live
		if ci_on and ci_power > 0.5:
			draw_rect(
				Rect2(Vector2(inner.position.x, y - fsize - 1.0),
					Vector2(inner.size.x, row_h)),
				Color(accent.r, accent.g, accent.b, 0.10))

		# ON / OFF indicator dot
		var dot_x := inner.position.x + dot_r + 2.0
		var dot_y := y - fsize * 0.25
		var dot_col := Color(0.27, 0.9, 0.42) if ci_on else C_TEXT_M
		draw_circle(Vector2(dot_x, dot_y), dot_r + 1.0,
			Color(dot_col.r, dot_col.g, dot_col.b, 0.30))
		draw_circle(Vector2(dot_x, dot_y), dot_r, dot_col)

		# Circuit name (truncated)
		var name_x := dot_x + dot_r + 5.0
		var name_short := ci_name if ci_name.length() <= 8 else ci_name.substr(0, 8)
		draw_string(fnt, Vector2(name_x, y), I18n.t(name_short),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT_S)

		# Power reading (right-aligned)
		var pw_str  := "%.0fW" % ci_power
		var pw_col  := C_AMBER if ci_on else C_TEXT_M
		var pw_x    := inner.end.x - fsize * pw_str.length() * 0.62
		draw_string(fnt, Vector2(pw_x, y), I18n.t(pw_str),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, pw_col)

		# Thin separator line
		var line_y := y + (row_h - fsize) * 0.5
		if ci < 3:
			draw_line(
				Vector2(inner.position.x + 2.0, line_y),
				Vector2(inner.end.x - 2.0, line_y),
				Color(accent.r, accent.g, accent.b, 0.18), 0.5)

		y += row_h


## Resource container: stores a non-electrical resource (water, fuel, heat…)
func _draw_resource_body(rect: Rect2, specs: Dictionary, item: Dictionary = {}) -> void:
	var fnt   := ThemeDB.fallback_font
	var fsize := _fit_font_size(rect, 1, 10.0)
	var pad   := 6.0
	var inner := rect.grow(-pad)
	if inner.size.y < 20.0:
		return

	ResourceKinds.new().migrate_resource_specs(specs)
	var kind: String = str(specs.get("resource_kind", "water"))
	var kind_col: Color = ResourceKinds.wire_color(kind)
	var is_ghost: bool = bool(item.get("is_ghost", false)) or bool(specs.get("is_ghost", false))

	var raw_level: float = float(specs.get("level", 0.5))
	var allow_negative: bool = bool(specs.get("allow_negative", false))
	var in_deficit: bool = allow_negative and raw_level < 0.0
	var level: float = clampf(raw_level, 0.0, 1.0)
	var bar_w: float = inner.size.x
	var bar_h: float = maxf(inner.size.y * 0.55, 12.0)
	var bar_pos := Vector2(inner.position.x, inner.end.y - bar_h)

	# Tank outline — red when running a deficit (drawing more than it has,
	# but never blocking the consumer — see allow_negative in resource_kinds.gd).
	var frame_col := (UITheme.C_WARN if in_deficit else kind_col)
	if is_ghost:
		frame_col = Color(frame_col.r, frame_col.g, frame_col.b, 0.35)
	draw_rect(Rect2(bar_pos, Vector2(bar_w, bar_h)), Color(0.10, 0.12, 0.20, 0.92))
	draw_rect(Rect2(bar_pos, Vector2(bar_w, bar_h)), frame_col, false, 1.2)

	# Bottom-up fill (battery-style)
	var h_fill: float = maxf(1.0, bar_h * level)
	var fill_r := Rect2(bar_pos.x, bar_pos.y + bar_h - h_fill, bar_w, h_fill)
	var c0 := Color(kind_col.r * 0.55, kind_col.g * 0.55, kind_col.b * 0.55, 0.85 if not is_ghost else 0.35)
	var c1 := Color(kind_col.r, kind_col.g, kind_col.b, 0.95 if not is_ghost else 0.40)
	_draw_v_gradient_fill(fill_r, c0, c1)

	var name_ := specs.get("name", ResourceKinds.display_name(kind)) as String
	draw_string(fnt, Vector2(inner.position.x, inner.position.y + fsize),
		I18n.t(name_), HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT_S if not is_ghost else C_TEXT_M)

	var unlimited: bool = bool(specs.get("unlimited_capacity", false))
	var is_outlet_sink: bool = bool(specs.get("outlet_sink", false))
	var stock_str := ResourceKinds.format_tank_stock(specs)
	var pct_col := UITheme.C_WARN if in_deficit else Color(1, 1, 1, 0.92 if not is_ghost else 0.5)
	# Prefer live stock over ∞ / % so flow is visible in deficit / unlimited modes.
	# Culvert ∞ outlet: always show cumulative_l (not empty % / level×1e12).
	var hub_lbl := stock_str
	if is_outlet_sink:
		hub_lbl = stock_str
	elif in_deficit:
		hub_lbl = ResourceKinds.format_qty(ResourceKinds.tank_stock_qty(specs))
	elif not unlimited and not allow_negative:
		hub_lbl = "%.0f%%" % (level * 100.0)
	draw_string(fnt, Vector2(bar_pos.x + 2.0, bar_pos.y + bar_h * 0.5 + fsize * 0.35),
		I18n.t(hub_lbl), HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, pct_col)

	var mode_lbl := ""
	if in_deficit:
		mode_lbl = "Deficit"
	elif allow_negative:
		mode_lbl = "Deficit OK"
	elif unlimited:
		mode_lbl = "∞ cap"
	if not mode_lbl.is_empty():
		draw_string(fnt, Vector2(inner.position.x, bar_pos.y - 3.0),
			"%s · %s" % [mode_lbl, stock_str], HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 1,
			UITheme.C_WARN if in_deficit else C_TEXT_M)
	elif not stock_str.is_empty():
		draw_string(fnt, Vector2(inner.position.x, bar_pos.y - 3.0),
			I18n.t(stock_str), HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 1, C_TEXT_M)

	var infl: float = float(specs.get("inflow_rate", 0.0))
	var outf: float = float(specs.get("outflow_rate", 0.0))
	if infl > 0.01 or outf > 0.01:
		draw_string(fnt, Vector2(inner.end.x - 80.0, inner.position.y + fsize),
			"+%.1f/−%.1f" % [infl, outf], HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 2, C_GREEN)

	_draw_tank_overflow_glyph(specs, Vector2(inner.end.x, bar_pos.y - 3.0))


## Shared ⚠ overflow badge for tank renderers (V1 body + V2 hub).
## Anchor = right-aligned baseline point; zoom-proportional per convention.
func _draw_tank_overflow_glyph(specs: Dictionary, anchor: Vector2) -> void:
	if not bool(specs.get("overflowing", false)):
		return
	var fnt := ThemeDB.fallback_font
	var wf := maxi(8, int(round(11.0 * _zoom)))
	var ts := fnt.get_string_size("⚠", HORIZONTAL_ALIGNMENT_LEFT, -1, wf)
	draw_string(fnt, Vector2(anchor.x - ts.x, anchor.y), "⚠",
		HORIZONTAL_ALIGNMENT_LEFT, -1, wf, UITheme.C_WARN)


func _draw_catchment_body(rect: Rect2, specs: Dictionary) -> void:
	var fnt   := ThemeDB.fallback_font
	var fsize := _fit_font_size(rect, 1, 10.0)
	var x     := rect.position.x + 8.0
	var y     := rect.position.y + fsize + 4.0
	draw_string(fnt, Vector2(x, y), specs.get("name", "Rain Catchment") as String,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT_S)
	y += fsize + 4.0
	var area_lbl := "%.0f m²" % float(specs.get("area_m2", 10.0))
	if bool(specs.get("use_soi_area", false)):
		area_lbl = "SoI area"
	draw_string(fnt, Vector2(x, y), I18n.t(area_lbl),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT)
	y += fsize + 3.0
	if str(specs.get("catchment_kind", "rain")) == "biomass":
		draw_string(fnt, Vector2(x, y), I18n.t("legacy · use Grow Bed"),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 1, C_TEXT_M)
	else:
		draw_string(fnt, Vector2(x, y), I18n.f("runoff {runoff_coeff}%", {"runoff_coeff": "%.0f" % ((float(specs.get("runoff_coeff", 0.85)) * 100.0))}),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fsize - 1, C_TEXT_M)


func _draw_plant_body(rect: Rect2, specs: Dictionary) -> void:
	var fnt := ThemeDB.fallback_font
	var fsize := _fit_font_size(rect, 1, 10.0)
	var x := rect.position.x + 8.0
	var y := rect.position.y + fsize + 4.0
	draw_string(fnt, Vector2(x, y), specs.get("name", "Grow Bed") as String,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT_S)
	y += fsize + 4.0
	var area_lbl := "%.0f m²" % float(specs.get("area_m2", 10.0))
	if bool(specs.get("use_soi_area", false)):
		area_lbl = "SoI area"
	draw_string(fnt, Vector2(x, y), I18n.t(area_lbl),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, C_TEXT)
	y += fsize + 3.0
	var rate := float(specs.get("biomass_kg_h", 0.0))
	var rate_col := C_AMBER if rate > 0.0001 else C_TEXT_M
	var rate_str: String
	if rate >= 0.01:
		rate_str = I18n.f("{rate} kg/h", {"rate": "%.2f" % rate})
	elif rate > 0.0001:
		rate_str = "%.1f g/h" % (rate * 1000.0)
	else:
		rate_str = "0 kg/h"
	draw_string(fnt, Vector2(x, y), I18n.t(rate_str),
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, rate_col)
	y += fsize + 2.0
	var sun_f := float(specs.get("sunlight_factor", 1.0))
	if sun_f < 0.995 and y < rect.end.y - 2.0:
		draw_string(fnt, Vector2(x, y), I18n.f("shade {sun_f}%", {"sun_f": "%.0f" % ((sun_f * 100.0))}),
			HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, fsize - 1), C_TEXT_M)


# ---------------------------------------------------------------------------
# Port (handle) dots
# ---------------------------------------------------------------------------

## Primary (canonical) handle IDs per type. These always show a port dot even
## when not wired, so the user knows where to grab.  All other handles are only
## shown when they are actually connected to a wire.
const _PRIMARY_HANDLES := {
	# A designed controller's extra terminals (Controller Lab) show too; a
	# plain controller has none of them.
	"controller":  ["pvPositive", "pvNegative", "batteryPositive", "batteryNegative", "acOutput",
		"pvPositive2", "pvNegative2", "pvPositive3", "pvNegative3", "pvPositive4", "pvNegative4",
		"acInput", "genInput", "loadPositive", "loadNegative", "dcInPositive", "dcInNegative", "data"],
	"appliance":   ["input", "dcPositive", "dcNegative"],
	"acload":      ["input", "dcPositive", "dcNegative"],
	"processor":   ["power_in", "energy_in"],
	"compound":    ["in_ac_1", "in_dc_1", "out_ac_1", "out_dc_1"],
	"shelly4pm":   ["ac_in", "circuit_0", "circuit_1", "circuit_2", "circuit_3"],
	"spiderbox":   ["ac_in", "circuit_0", "circuit_1", "circuit_2", "circuit_3", "circuit_4", "circuit_5"],
	"breaker_panel": ["ac_in", "circuit_0", "circuit_1", "circuit_2", "circuit_3"],
	"panel":       ["positive", "negative", "sunlight_in"],
	"plant":       ["sunlight_in", "water_in", "nutrients_in", "biomass_out", "residue_out", "fresh_out"],
	"wind":        ["positive", "negative", "wind_in"],
}

## Build a set of handle IDs that are actually used in at least one connection
## for the given item_id.
func _wired_handle_ids(item_id: String) -> Dictionary:
	var used: Dictionary = {}
	if model == null:
		return used
	if _draw_cache_active:
		if not _wired_cache_ready:
			_wired_cache_ready = true
			for c: Dictionary in _visible_connections():
				for side: String in ["source", "target"]:
					var iid := str(c.get(side + "_item_id", ""))
					if not _wired_cache.has(iid):
						_wired_cache[iid] = {}
					(_wired_cache[iid] as Dictionary)[c.get(side + "_handle_id", "")] = true
		return _wired_cache.get(item_id, used)
	for conn: Dictionary in _visible_connections():
		if conn.get("source_item_id", "") == item_id:
			used[conn.get("source_handle_id", "")] = true
		if conn.get("target_item_id", "") == item_id:
			used[conn.get("target_handle_id", "")] = true
	return used


## Site Plan nodes narrower than this draw no ports: chips floor at
## GraphSiteLayout.MIN_CHIP_PX (28), and four capped 7 px discs on a chip
## that small COVER it — the magnifier itself is the thing to click.
const SITE_PORTS_MIN_NODE_PX := 44.0


func _draw_item_handles(item: Dictionary, tl: Vector2, sz: Vector2) -> void:
	# Site Plan "Ports" toggle — one gate covers every call site; wires are a
	# separate path (site_wire_mode) so they still draw.
	if view_mode == GraphSiteLayout.VIEW_SITE and not site_show_ports:
		return
	if view_mode == GraphSiteLayout.VIEW_SITE and minf(sz.x, sz.y) < SITE_PORTS_MIN_NODE_PX:
		return
	var itype   := item.get("type", "generic") as String
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var compound_kind := str(specs.get("compound_kind", "")) if itype == "compound" else ""
	var handles := _resolved_handles(item)
	var hub := GraphHubPorts.is_hub_type(itype)

	# Solar arrays expose one consolidated +/- pair on the bottom edge.
	if compound_kind == "array" or compound_kind == GraphSolarArrays.KIND_DESIGN:
		_draw_array_compound_handles(tl, sz)
		return

	# Generic super-nodes: every promoted port (from specs.exposed_ports, stored
	# on item.handles) is a real, wireable interface — show them ALL, always, so
	# the collapsed node reads as a box with labelled I/O. An empty super-node
	# (no exposures yet) draws no dots rather than the misleading static defaults.
	if itype == "compound" and compound_kind == "":
		var own_handles: Array = item.get("handles", []) as Array
		if own_handles.is_empty():
			return
		for h2: Dictionary in own_handles:
			var pol2 := str(h2.get("polarity", "positive"))
			var rk2 := str(h2.get("resource_kind", ""))
			var rx2 := float(h2.get("rx", 0.0))
			var ry2 := float(h2.get("ry", 0.5))
			_draw_port_dot(tl + Vector2(sz.x * rx2, sz.y * ry2), pol2, rk2)
		return

	# For types that have "extra" symmetry handles, only render a dot for:
	#   a) primary/canonical handles, OR
	#   b) handles that are currently wired to something.
	# This prevents four dots cluttering every load/inverter node.
	var primary: Array = _PRIMARY_HANDLES.get(itype, []) as Array
	var filter_extras: bool = not primary.is_empty()
	var wired: Dictionary  = _wired_handle_ids(item.get("id", "") as String) if filter_extras else {}
	# Hub mode: hide unused static defaults once any hub_* port exists.
	var hub_wired := _wired_handle_ids(item.get("id", "") as String) if hub else {}
	var has_extra_hub := false
	if hub:
		for h0: Dictionary in handles:
			var id0 := str(h0.get("id", ""))
			if id0.begins_with("hub_in_") or id0.begins_with("hub_out_"):
				has_extra_hub = true
				break

	for h: Dictionary in handles:
		var hid := h.get("id", "") as String
		# Ambient sunlight/wind inputs are documentary — keep them out of the way
		# unless wired or the node is selected (mirrored in the interactive set).
		if is_ambient_doc_handle(itype, hid) and not _ambient_doc_handle_shown(item, hid):
			continue
		if filter_extras and not primary.has(hid) and not wired.has(hid):
			if not (hid.begins_with("res_in_") or hid.begins_with("res_out_")):
				continue
		# Once hub ports exist, hide unused default input/output dots.
		if hub and has_extra_hub and (hid == "input" or hid == "output") \
				and not hub_wired.has(hid):
			continue
		var pol := h.get("polarity", "positive") as String
		var rk := str(h.get("resource_kind", ""))
		var sp: Vector2
		if hub and h.has("angle_rad"):
			sp = GraphHubPorts.screen_pos_on_circle(tl, sz, float(h.get("angle_rad", 0.0)))
		else:
			var rx  := float(h.get("rx", h.get("x", 0.0) / maxf(1.0, float(item.get("width",  120.0)))))
			var ry  := float(h.get("ry", h.get("y", 0.0) / maxf(1.0, float(item.get("height",  90.0)))))
			var arr_override := _array_compound_handle_override(item, hid)
			if not arr_override.is_empty():
				rx = float(arr_override.get("rx", rx))
				ry = float(arr_override.get("ry", ry))
			sp  = tl + Vector2(sz.x * rx, sz.y * ry)
		_draw_port_dot(sp, pol, rk)


func _draw_array_compound_handles(tl: Vector2, sz: Vector2) -> void:
	for port: Dictionary in GraphArrayLayout.default_handles():
		var rx := float(port.get("rx", 0.5))
		var ry := float(port.get("ry", 1.0))
		var sp := tl + Vector2(sz.x * rx, sz.y * ry)
		_draw_port_dot(sp, str(port.get("polarity", "positive")))


# NOTE: graph_canvas_v2 intentionally OVERRIDES this for the freeform/site billboard
# and calls super() only for the Elevation view — a genuine live polymorphic split
# (both versions run), unlike the other draw methods whose base copies were dead and
# have been consolidated. Kept separate on purpose; edit the elevation path here.
func _draw_port_dot(screen_pos: Vector2, polarity: String, resource_kind: String = "") -> void:
	var touch := _touch_input_active() or touchscreen_available()
	var r   := maxf(5.0, 6.0 * _zoom)
	# Elevation CT: hard screen-space cap — uncapped 6×zoom becomes billboards
	# that drown the pond when zoomed in.
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		var s := GraphSiteLayout.px_per_m(_zoom)
		r = clampf(0.28 * s, 2.0, 5.0)
		touch = false
	elif view_mode == GraphSiteLayout.VIEW_SITE:
		# Site Plan: a port is a ~0.3 m fitting on the ground. Uncapped 6×zoom
		# drew ports the size of the node at a zoom where a PowerSpout is
		# 12 px across — four discs hid the turbine and each other.
		var s2 := GraphSiteLayout.px_per_m(_zoom)
		r = clampf(0.3 * s2, SITE_PORT_DOT_MIN_PX, SITE_PORT_DOT_MAX_PX)
		touch = false
	elif touch:
		r = maxf(r, 9.0)
	var col := _wire_color_for_port(polarity, resource_kind)
	var halo := 1.0 if view_mode == GraphSiteLayout.VIEW_ELEVATION else (3.5 if touch else 1.5)
	var dc := is_dc_polarity(polarity)
	draw_circle(screen_pos, r + halo, Color(col.r, col.g, col.b, 0.35))
	draw_circle(screen_pos, r, dc_port_fill(col, polarity) if dc else col)
	# DC ports read as SOLID discs carrying a + / − glyph; every other port keeps
	# the donut. Punching a background hole through a red and a near-black disc
	# left two thin rings that were hard to tell apart at low zoom.
	if not dc:
		draw_circle(screen_pos, r * 0.45, C_CANVAS_BG)
	draw_circle(screen_pos, r, Color(col.r * 1.15, col.g * 1.15, col.b * 1.15, 0.9), false)
	if dc:
		_draw_polarity_glyph(screen_pos, r, polarity)
	if touch:
		draw_circle(screen_pos, r + 6.0, Color(col.r, col.g, col.b, 0.12), false, 1.5)


static func is_dc_polarity(polarity: String) -> bool:
	return polarity == "positive" or polarity == "negative"


## Disc fill for a DC port. DC− is authored near-black for the WIRE (correct on
## a schematic), but as a filled dot on the dark canvas it vanished and read as
## the same muddy circle as DC+; lift it just enough to separate from the
## background while staying obviously "the black one".
static func dc_port_fill(col: Color, polarity: String) -> Color:
	if polarity == "negative":
		return col.lightened(0.22)
	return col


## The + / − mark inside a DC port dot. Drawn as bars rather than glyphs from a
## font so it stays crisp and centred at every zoom; skipped when the dot is too
## small for the mark to read (Elevation chips).
func _draw_polarity_glyph(center: Vector2, r: float, polarity: String) -> void:
	if r < 4.5:
		return
	var fill := dc_port_fill(_wire_color_for_port(polarity), polarity)
	# Contrast against the disc, not against the canvas.
	var lum := fill.r * 0.299 + fill.g * 0.587 + fill.b * 0.114
	var ink := Color(0.05, 0.06, 0.09, 0.96) if lum > 0.55 else Color(1.0, 1.0, 1.0, 0.94)
	var arm := r * 0.52
	var w := maxf(1.6, r * 0.26)
	draw_line(center - Vector2(arm, 0.0), center + Vector2(arm, 0.0), ink, w)
	if polarity == "positive":
		draw_line(center - Vector2(0.0, arm), center + Vector2(0.0, arm), ink, w)


## Compact pad for elev ports when chips are hidden (true footprint, no 28px floor).
func _elev_port_pad_rect(item: Dictionary, fallback_tl: Vector2, fallback_sz: Vector2) -> Rect2:
	var c := fallback_tl + fallback_sz * 0.5
	var proj: Variant = _phys_project_item_center(item)
	if proj is Vector2:
		c = proj as Vector2
	var fp := GraphSiteLayout.physical_footprint_m(item)
	var s := GraphSiteLayout.px_per_m(_zoom)
	# Keep pads small so they never own the Elevation CT around a turbine.
	var sz := Vector2(
			clampf(maxf(fp.x, fp.y) * s, 5.0, 22.0),
			clampf(maxf(fp.y, 0.6) * s * 0.35, 4.0, 14.0))
	return Rect2(c - sz * 0.5, sz)


# ---------------------------------------------------------------------------
# Fallback 3-node overlay (when model is empty)
# ---------------------------------------------------------------------------



# ---------------------------------------------------------------------------
# Dot grid
# ---------------------------------------------------------------------------

func _draw_dot_grid() -> void:
	# Floor the on-screen spacing: at low zoom `40*_zoom` shrinks toward a few
	# pixels, turning this into tens of thousands of draw_circle calls across the
	# viewport (quadratic in 1/zoom). The grid is decorative, so cap the density.
	var step  := maxf(40.0 * _zoom, 26.0)
	var off   := Vector2(fposmod(_pan.x, step), fposmod(_pan.y, step))
	var dot_c := Color(0.133, 0.827, 0.933, 0.07 * canvas_bg_alpha)
	var hole_r2 := 0.0
	var hole_o := Vector2.ZERO
	if soi_live_preview and (view_mode == GraphSiteLayout.VIEW_ELEVATION \
			or view_mode == GraphSiteLayout.VIEW_SITE):
		# The section / plan window covers the canvas; a dot grid over the
		# picture reads as a stray screen-door.
		return
	if soi_live_preview:
		var disc_g := get_soi_disc_layout()
		var r_px := float(disc_g.get("radius_px", 0.0))
		hole_r2 = r_px * r_px
		hole_o = disc_g.get("origin", size * 0.5) as Vector2
	# Draw each dot as a 2×2 rect, not draw_circle: a radius-1 circle is an
	# antialiased polygon that breaks the 2D batcher, so ~3000 of them each become
	# a separate draw call. Same-color rects batch into far fewer calls and skip the
	# per-dot polygon tessellation — the grid is decorative so the AA loss is nil.
	var dot_sz := Vector2(2.0, 2.0)
	var half   := Vector2(1.0, 1.0)
	var x     := off.x
	while x < size.x:
		var y := off.y
		while y < size.y:
			if hole_r2 <= 0.0 or Vector2(x, y).distance_squared_to(hole_o) > hole_r2:
				draw_rect(Rect2(Vector2(x, y) - half, dot_sz), dot_c)
			y += step
		x += step


## Friendly first-run hint when the graph scope has no nodes, so an empty canvas
## doesn't read as broken. Freeform views only (physical/lab/SoI have their own chrome).
func _draw_empty_state_prompt() -> void:
	var fnt := ThemeDB.fallback_font
	var title := "This canvas is empty"
	var sub := "Open the Library (left panel) and drag a component here to start building your system."
	var c := Vector2(size.x * 0.5, size.y * 0.5)
	var tw := fnt.get_string_size(title, HORIZONTAL_ALIGNMENT_CENTER, -1, 20).x
	var sw := fnt.get_string_size(sub, HORIZONTAL_ALIGNMENT_CENTER, -1, 13).x
	draw_string(fnt, c - Vector2(tw * 0.5, 6.0), I18n.t(title), HORIZONTAL_ALIGNMENT_LEFT, -1, 20,
			Color(0.62, 0.70, 0.82, 0.85))
	draw_string(fnt, c - Vector2(sw * 0.5, -18.0), I18n.t(sub), HORIZONTAL_ALIGNMENT_LEFT, -1, 13,
			Color(0.52, 0.60, 0.72, 0.7))


## Opaque canvas fill everywhere except the SoI disc (live SubViewport shows).
func _draw_canvas_fill_with_soi_hole(fill: Color) -> void:
	# Elevation AND Site Plan: the live lens fills the whole canvas (no disc
	# mask — see GraphSoiPreviewService._sync_layout), so there is nothing to
	# fill around; the disc material paints the air itself.
	if view_mode == GraphSiteLayout.VIEW_ELEVATION or view_mode == GraphSiteLayout.VIEW_SITE:
		return
	var disc_f := get_soi_disc_layout()
	var r_px := float(disc_f.get("radius_px", 0.0))
	var origin: Vector2 = disc_f.get("origin", size * 0.5) as Vector2
	# Zoomed in past the disc edge (the common Site Plan working state) the
	# circle covers the whole viewport — nothing to fill. This skips up to
	# 4 rects + 40 fan polygons EVERY draw at exactly the zoom levels where
	# the 20 Hz dot-motion cadence is also running.
	var far_corner := Vector2(maxf(origin.x, size.x - origin.x),
			maxf(origin.y, size.y - origin.y))
	if far_corner.length_squared() <= r_px * r_px:
		return
	var left := origin.x - r_px
	var right := origin.x + r_px
	var top := origin.y - r_px
	var bottom := origin.y + r_px
	# Four rectangles around the bounding square of the disc.
	if top > 0.0:
		draw_rect(Rect2(0.0, 0.0, size.x, clampf(top, 0.0, size.y)), fill)
	if bottom < size.y:
		draw_rect(Rect2(0.0, maxf(bottom, 0.0), size.x, size.y - maxf(bottom, 0.0)), fill)
	var mid_top := clampf(top, 0.0, size.y)
	var mid_h := clampf(bottom, 0.0, size.y) - mid_top
	if mid_h > 0.0:
		if left > 0.0:
			draw_rect(Rect2(0.0, mid_top, clampf(left, 0.0, size.x), mid_h), fill)
		if right < size.x:
			draw_rect(Rect2(maxf(right, 0.0), mid_top, size.x - maxf(right, 0.0), mid_h), fill)
	# Square corners outside the circle (four quadrant fans).
	var segs := 10
	var corners := [
		Vector2(origin.x + r_px, origin.y - r_px), # NE, arc -PI/2 → 0
		Vector2(origin.x + r_px, origin.y + r_px), # SE, arc 0 → PI/2
		Vector2(origin.x - r_px, origin.y + r_px), # SW, arc PI/2 → PI
		Vector2(origin.x - r_px, origin.y - r_px), # NW, arc PI → 3PI/2
	]
	var a0s := [-PI * 0.5, 0.0, PI * 0.5, PI]
	var viewport_rect := Rect2(Vector2.ZERO, size)
	for q in range(4):
		var corner: Vector2 = corners[q]
		# Each fan lives inside the quadrant square between disc centre and its
		# corner — skip quadrants that are entirely off-screen.
		var quad := Rect2(Vector2(minf(origin.x, corner.x), minf(origin.y, corner.y)),
				Vector2(r_px, r_px))
		if not viewport_rect.intersects(quad):
			continue
		var a0: float = a0s[q]
		for i in range(segs):
			var t0 := a0 + (PI * 0.5) * (float(i) / float(segs))
			var t1 := a0 + (PI * 0.5) * (float(i + 1) / float(segs))
			var p0 := origin + Vector2(cos(t0), sin(t0)) * r_px
			var p1 := origin + Vector2(cos(t1), sin(t1)) * r_px
			draw_colored_polygon(PackedVector2Array([corner, p0, p1]), fill)


func _draw_soi_background() -> void:
	var soi_svc := _cached_autoload("/root/SoiService")
	var r_m := 150.0
	if soi_svc != null and soi_svc.has_method("radius_m"):
		r_m = soi_svc.radius_m()
	
	# Disc chrome must match the live SubViewport exactly — both read
	# get_soi_disc_layout (Elevation: the GraphElevFrame silhouette).
	var disc_b := get_soi_disc_layout()
	var r_px := float(disc_b.get("radius_px", 0.0))
	var origin: Vector2 = disc_b.get("origin", size * 0.5) as Vector2

	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		_draw_elevation_section(origin, r_px, r_m, soi_svc)
		return
	
	# When live SoI preview is on, leave the disc clear so the SubViewport
	# shows through; keep a thin ring as a graph-coordinate reference.
	if soi_live_preview:
		var ring_col := Color(0.2, 0.75, 1.0, 0.55)
		# The ring and guides are draped on the GROUND and projected through
		# the lens camera whenever it is the projection authority, so they sit
		# on the 3D image at any orbit / tilt / zoom (they used to be flat
		# screen circles at the unrotated disc and slid off the terrain the
		# moment the plan was orbited).
		_draw_site_ring(origin, Vector2.ZERO, r_m, ring_col, maxf(2.0, 2.5 * _zoom), 96)
		if not _site_ring_projected():
			draw_line(Vector2(origin.x - r_px, origin.y), Vector2(origin.x + r_px, origin.y),
					Color(1.0, 1.0, 1.0, 0.12), 1.0)
		if view_mode == GraphSiteLayout.VIEW_SITE:
			# (The lens's name, state and controls live in the view's lens
			# strip — a label here collided with the PBI pills.)
			if radial_layout_mode or (not is_nan(site_working_radius_m) \
					and site_working_radius_m > 1.0):
				_draw_radial_guides(origin, r_px)
			_draw_site_array_ghosts(origin)
		return

	# Freeform: the ring is a reference marker, independently scalable via
	# Shift+scroll (soi_ring_scale). The old decorative terrain squiggle was a
	# placeholder superseded by the Elevation view — removed. Off by default
	# (Display → Background): around a circuit diagram it meant nothing and
	# changed size from level to level.
	if view_mode == GraphSiteLayout.VIEW_FREEFORM and not freeform_soi_ring:
		return
	var rr := r_px * (soi_ring_scale if view_mode == GraphSiteLayout.VIEW_FREEFORM else 1.0)
	var ring_col2 := Color(0.25, 0.65, 0.95, 0.45)
	draw_circle(origin, rr, Color(0.05, 0.1, 0.15, 0.2))
	draw_arc(origin, rr, 0.0, TAU, 96, ring_col2, maxf(3.0, 6.0 * _zoom), true)
	if view_mode == GraphSiteLayout.VIEW_SITE:
		if radial_layout_mode or (not is_nan(site_working_radius_m) \
				and site_working_radius_m > 1.0):
			_draw_radial_guides(origin, r_px)
		_draw_site_array_ghosts(origin)


## Faint concentric guide rings + bold working-radius ring (independent of SoI).
func _draw_radial_guides(origin: Vector2, r_px: float) -> void:
	var s := GraphSiteLayout.px_per_m(_zoom)
	var r_m := r_px / maxf(s, 1e-6)
	var gc := Color(0.5, 0.8, 1.0, 0.18)
	for f: float in [0.25, 0.5, 0.75]:
		_draw_site_ring(origin, Vector2.ZERO, r_m * f, gc, 1.5, 64)
	# Faint SoI rim reminder.
	_draw_site_ring(origin, Vector2.ZERO, r_m, Color(0.4, 0.7, 0.95, 0.22), 1.25, 96)
	var wr := site_working_radius_m
	if is_nan(wr) or wr < 1.0:
		wr = r_m
	if wr * s > 4.0:
		_draw_site_ring(origin, Vector2.ZERO, wr, Color(0.35, 0.95, 1.0, 0.75), 2.5, 96)
	var fnt := ThemeDB.fallback_font
	var msg := I18n.f("Radial · R={wr} m · Shift+drag prop = face tangent (SoI rim unchanged)", {"wr": "%.0f" % wr})
	if not radial_layout_mode:
		msg = I18n.f("Working R={wr} m · enable Radial for auto-yaw · Shift+drag = tangent", {"wr": "%.0f" % wr})
	# The caption sits under the ring's southern point — wherever the camera
	# puts it.
	var cap_at: Variant = _site_point_canvas(origin, Vector2(0.0, r_m))
	if cap_at is Vector2:
		draw_string(fnt, (cap_at as Vector2) + Vector2(-140.0, 16.0),
				I18n.t(msg), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.55, 0.9, 1.0, 0.85))
	var iid := _item_drag_id if _item_dragging else selected_item_id
	if iid.is_empty() or model == null:
		return
	var it := model.get_item(iid)
	if it.is_empty() or not GraphSiteLayout.has_site_coords(it):
		return
	var site_it := GraphSiteLayout.site_xz(it)
	if site_it.length() * s > 4.0:
		_draw_site_ring(origin, Vector2.ZERO, site_it.length(), Color(0.55, 0.9, 1.0, 0.45), 1.75, 96)
		# Radius line from the working center to the item (matches the prop preview).
		var c_cv: Variant = _site_point_canvas(origin, Vector2.ZERO)
		var i_cv: Variant = _site_point_canvas(origin, site_it)
		if c_cv is Vector2 and i_cv is Vector2:
			draw_line(c_cv, i_cv, Color(0.55, 0.9, 1.0, 0.55), 1.5, true)


## True when Site Plan overlays must go through the lens camera (the 3D image
## is perspective, possibly orbited): flat `origin + site * s` maths only holds
## for points on the focus plane of a straight-down camera.
func _site_ring_projected() -> bool:
	return view_mode == GraphSiteLayout.VIEW_SITE and _phys_camera_projection_active() \
			and soi_preview_service.has_method("world_to_canvas")


var _ring_y_cache: Dictionary = {}
var _ring_y_stamp_ms: int = 0


## Ground height for overlay draping, cached on a 0.5 m key for two seconds
## (a ring is ~100 samples per redraw, redrawn every frame while orbiting).
func _ring_ground_y(soi: Node, x: float, z: float) -> float:
	var now := Time.get_ticks_msec()
	if now - _ring_y_stamp_ms > 2000 or _ring_y_cache.size() > 8192:
		_ring_y_cache.clear()
		_ring_y_stamp_ms = now
	var key := Vector2i(roundi(x * 2.0), roundi(z * 2.0))
	if _ring_y_cache.has(key):
		return float(_ring_y_cache[key])
	var y := float(soi.call("ground_y_at", x, z))
	_ring_y_cache[key] = y
	return y


## The site editor (scenes/settlement/site_editor.gd) over Site Plan: set by
## the graph view; the canvas forwards input to it first while it is active.
var site_editor: Control = null


## World XZ -> canvas, for the site editor (both plan mappings).
func site_editor_to_canvas(world_xz: Vector2) -> Variant:
	var c := _soi_world_center()
	var origin: Vector2 = get_soi_disc_layout().get("origin", size * 0.5) as Vector2
	var v: Variant = _site_point_canvas(origin, Vector2(world_xz.x - c.x, world_xz.y - c.z))
	return v if v is Vector2 else Vector2.INF


## Canvas -> world XZ on the ground, for the site editor.
func site_editor_ground_at(pos: Vector2) -> Variant:
	var c := _soi_world_center()
	if _site_ring_projected():
		var hit := _pin_ground_hit(pos)
		if hit.is_empty():
			return Vector2.INF
		var site: Vector2 = hit["site"]
		return Vector2(c.x + site.x, c.z + site.y)
	var origin: Vector2 = get_soi_disc_layout().get("origin", size * 0.5) as Vector2
	var s := (pos - origin) / maxf(GraphSiteLayout.px_per_m(_zoom), 1e-6)
	return Vector2(c.x + s.x, c.z + s.y)


## A site point (metres from the SoI centre) on screen: through the lens camera
## on the ground when it is the authority, else the flat plan mapping.
## world_to_canvas through the preview camera, cached while the view holds
## still (GraphSoiPreviewService.projection_key): Site Plan projects the same
## static points (pins, space outlines, the SoI ring) on every 20 Hz redraw.
## Moving points may use it too; the cache empties when the view moves and
## past PROJ_CACHE_MAX entries.
var _proj_cache: Dictionary = {}
var _ring_runs_cache: Dictionary = {}
var _proj_key := 0
var _proj_key_frame := -1
const PROJ_CACHE_MAX := 20000


func world_to_canvas_cached(w: Vector3) -> Variant:
	if soi_preview_service == null or not is_instance_valid(soi_preview_service):
		return null
	var f := Engine.get_frames_drawn()
	if f != _proj_key_frame:
		_proj_key_frame = f
		var k := int(soi_preview_service.call("projection_key"))
		if k != _proj_key or _proj_cache.size() > PROJ_CACHE_MAX:
			_proj_key = k
			_proj_cache.clear()
	if _proj_key == 0:
		return soi_preview_service.call("world_to_canvas", w)
	if _proj_cache.has(w):
		return _proj_cache[w]
	var v: Variant = soi_preview_service.call("world_to_canvas", w)
	_proj_cache[w] = v
	return v


## A number that changes whenever the Site Plan / lens mapping from world to
## canvas would: the camera's projection key under a live lens, else the flat
## plan's zoom / pan / size. Caches of projected static geometry key on it.
func proj_view_key() -> int:
	if _phys_camera_projection_active() and soi_preview_service != null \
			and is_instance_valid(soi_preview_service):
		var f := Engine.get_frames_drawn()
		if f != _proj_key_frame:
			_proj_key_frame = f
			var k := int(soi_preview_service.call("projection_key"))
			if k != _proj_key or _proj_cache.size() > PROJ_CACHE_MAX:
				_proj_key = k
				_proj_cache.clear()
		return _proj_key
	return hash([_zoom, _pan, size, view_mode])


func _site_point_canvas(origin: Vector2, site: Vector2) -> Variant:
	if not _site_ring_projected():
		return origin + site * GraphSiteLayout.px_per_m(_zoom)
	var soi := _cached_autoload("/root/SoiService")
	if soi == null or not soi.has_method("world_center"):
		return null
	var c3: Vector3 = soi.call("world_center")
	var w := Vector3(c3.x + site.x, c3.y, c3.z + site.y)
	if soi.has_method("ground_y_at"):
		w.y = _ring_ground_y(soi, w.x, w.z)
	return world_to_canvas_cached(w)


## A ground circle around `centre_site`. Flat plan: a screen arc. Camera lens:
## sampled on the terrain and projected, split where a sample falls behind the
## camera, so it reads as the ellipse the 3D image shows.
func _draw_site_ring(origin: Vector2, centre_site: Vector2, radius_m: float,
		col: Color, width: float, segments: int) -> void:
	if radius_m <= 0.0:
		return
	if not _site_ring_projected():
		draw_arc(origin + centre_site * GraphSiteLayout.px_per_m(_zoom),
				radius_m * GraphSiteLayout.px_per_m(_zoom), 0.0, TAU, segments, col, width, true)
		return
	# The projected runs are cached while the view holds still (the ring is
	# re-drawn on every 20 Hz Site Plan redraw; each point is a ground lookup
	# and a camera projection).
	var ck := hash([proj_view_key(), origin, centre_site, radius_m, segments])
	var runs: Array = _ring_runs_cache.get(ck, [])
	if runs.is_empty():
		var run := PackedVector2Array()
		for i in range(segments + 1):
			var a := TAU * float(i) / float(segments)
			var cv: Variant = _site_point_canvas(origin,
					centre_site + Vector2(cos(a), sin(a)) * radius_m)
			if cv is Vector2:
				run.append(cv as Vector2)
			else:
				if run.size() >= 2:
					runs.append(run)
				run = PackedVector2Array()
		if run.size() >= 2:
			runs.append(run)
		if _ring_runs_cache.size() > 64:
			_ring_runs_cache.clear()
		_ring_runs_cache[ck] = runs
	for r in runs:
		draw_polyline(r as PackedVector2Array, col, width, true)


## Live radial-placement feedback while Shift+dragging a 3D prop in Site Plan: a
## circle centered on the working/radial center through the prop's radius + a radius
## line to the prop. Site Plan is camera-projected (the flat top-down guides don't
## apply once the live disc/orbit is active), so every point is projected through the
## preview camera (world_to_canvas) — the circle correctly reads as an ellipse when
## the view is tilted.
func _draw_prop_radial_preview() -> void:
	if spatial_edit == null or not spatial_edit.has_method("drag_shift_active"):
		return
	if not bool(spatial_edit.call("drag_shift_active")):
		return
	var soi := _cached_autoload("/root/SoiService")
	if soi == null or not soi.has_method("world_center"):
		return
	var center3: Vector3 = soi.call("world_center")
	var cen_site: Vector2 = spatial_edit.call("radial_center_site")
	var prop_site: Vector2 = spatial_edit.call("drag_prop_site")
	var radius := (prop_site - cen_site).length()
	if radius < 0.5:
		return
	var cen_cv = _radial_project_world(center3 + Vector3(cen_site.x, 0.0, cen_site.y))
	var prop_cv = _radial_project_world(center3 + Vector3(prop_site.x, 0.0, prop_site.y))
	if not (cen_cv is Vector2) or not (prop_cv is Vector2):
		return
	var col := Color(0.35, 0.95, 1.0, 0.9)
	# Projected circle (sample world ground points so tilt reads as an ellipse).
	var pts := PackedVector2Array()
	for i in range(73):
		var a := TAU * float(i) / 72.0
		var w := center3 + Vector3(cen_site.x + cos(a) * radius, 0.0, cen_site.y + sin(a) * radius)
		var cv = _radial_project_world(w)
		if cv is Vector2:
			pts.append(cv)
	if pts.size() >= 2:
		draw_polyline(pts, Color(col.r, col.g, col.b, 0.55), 1.75, true)
	draw_line(cen_cv, prop_cv, col, 2.0, true)
	draw_circle(prop_cv, 4.0, col)
	draw_string(ThemeDB.fallback_font, (cen_cv as Vector2) + Vector2(6.0, -6.0),
			I18n.f("Radial R={radius} m · tangent", {"radius": "%.0f" % radius}), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)


## Project a world point to canvas for the radial overlay: through the preview
## camera when it's the projection authority (Site Plan live disc / orbit), else the
## flat top-down mapping.
func _radial_project_world(world: Vector3) -> Variant:
	if _phys_camera_projection_active() and soi_preview_service != null \
			and is_instance_valid(soi_preview_service) \
			and soi_preview_service.has_method("world_to_canvas"):
		return soi_preview_service.call("world_to_canvas", world)
	var soi := _cached_autoload("/root/SoiService")
	if soi == null or not soi.has_method("world_center"):
		return null
	var c3: Vector3 = soi.call("world_center")
	var site := Vector2(world.x - c3.x, world.z - c3.z)
	return _disc_origin_screen() + site * GraphSiteLayout.px_per_m(_zoom)


func _draw_site_array_ghosts(origin: Vector2) -> void:
	if site_array_ghosts.is_empty():
		return
	for g in site_array_ghosts:
		if not (g is Dictionary):
			continue
		var site := Vector2(float((g as Dictionary).get("site_x_m", 0.0)),
				float((g as Dictionary).get("site_z_m", 0.0)))
		var pv: Variant = _site_point_canvas(origin, site)
		if not (pv is Vector2):
			continue
		var p: Vector2 = pv as Vector2
		var src := bool((g as Dictionary).get("is_source", false))
		var col := Color(1.0, 0.85, 0.25, 0.9) if src else Color(0.4, 0.95, 1.0, 0.75)
		draw_circle(p, 6.0 if src else 5.0, Color(col.r, col.g, col.b, 0.25))
		draw_circle(p, 6.0 if src else 5.0, col, false, 1.5)
		var yaw := deg_to_rad(float((g as Dictionary).get("yaw_deg", 0.0)))
		# Tick showing outward/tangent facing.
		var tip := p + Vector2(cos(yaw), sin(yaw)) * 12.0
		draw_line(p, tip, col, 1.5)


func _elev_stroke_px(base: float = 2.5) -> float:
	return minf(maxf(2.0, base * _zoom), ELEV_STROKE_MAX_PX)


func _ensure_elev_profile_bake(soi_svc: Node, center3: Vector3, r_m: float,
		r_px: float) -> void:
	var offset := clampf(elevation_section_offset_m, -r_m, r_m)
	# Soft TTL picks up terrain sculpt without forcing DEM every frame.
	var ttl_bucket := int(Time.get_ticks_msec() / 2000)
	var n := ElevationProfile.sample_count_for_r_px(r_px)
	var key := "%s|%d" % [
		ElevationProfile.cache_key(elevation_heading_rad, offset, r_m, n, center3.y),
		ttl_bucket]
	if key == _elev_bake_key and _elev_along.size() == n + 1:
		return
	_elev_bake_key = key
	ElevationProfile.bake(soi_svc, center3, elevation_heading_rad, offset, r_m, n,
			_elev_along, _elev_y)


func _draw_elevation_section(origin: Vector2, r_px: float, r_m: float, soi_svc: Node) -> void:
	# Contained in the SoI disc. When the 3D section backdrop is live, leave the
	# fill clear so sky / buildings show through. Do NOT draw a canvas ring on
	# top of the live SubViewport disc — that reads as a concentric double circle.
	if not soi_live_preview:
		draw_circle(origin, r_px, Color(0.04, 0.07, 0.12, 0.82))
		var ring_col := Color(0.2, 0.75, 1.0, 0.55)
		draw_arc(origin, r_px, 0.0, TAU, 96, ring_col, _elev_stroke_px(2.5), true)

	# Heading / slice / scale and the controls are shown by the view's lens
	# strip; the old label sat on the disc's top edge, over the PBI pills.

	var center3 := Vector3.ZERO
	if soi_svc != null and soi_svc.has_method("world_center"):
		center3 = soi_svc.call("world_center") as Vector3
	var datum := center3.y
	var s := GraphSiteLayout.px_per_m(_zoom)
	var along_dir := Vector2(cos(elevation_heading_rad), sin(elevation_heading_rad))
	var cross_dir := Vector2(-sin(elevation_heading_rad), cos(elevation_heading_rad))
	var offset := clampf(elevation_section_offset_m, -r_m, r_m)
	_ensure_elev_anchor()
	_ensure_elev_profile_bake(soi_svc, center3, r_m, r_px)
	var line_pts := PackedVector2Array()
	var n_pts := mini(_elev_along.size(), _elev_y.size())
	line_pts.resize(n_pts)
	# When orbited, the pond + nodes are placed by the 3D camera; project the
	# terrain profile through the same camera so the pond stays coupled to its
	# depression (otherwise the flat profile drifts off the projected pond).
	var use_proj := _phys_camera_projection_active()
	for i in range(n_pts):
		var along := _elev_along[i]
		var gy := _elev_y[i]
		var site_pt := along_dir * along + cross_dir * offset
		line_pts[i] = _elev_section_to_canvas(site_pt, gy, origin, datum, s,
				along_dir, center3, r_px, use_proj)

	# Horizontal datum chord through the anchored view centre.
	var vc := size * 0.5
	var a_elev := get_elev_anchor_elev_m()
	var datum_y := vc.y - (datum - a_elev) * s * _elev_exaggeration_draw()
	draw_line(Vector2(0.0, datum_y), Vector2(size.x, datum_y),
			Color(1.0, 1.0, 1.0, 0.18), 1.0)

	# Cut-plane cue only when zoomed out enough that the SoI disc fits — at
	# deep Elev CT zoom the old plan-space diameter became a full-screen
	# amber diagonal that looked like a stray PBI/god-ray streak.
	if not soi_live_preview and r_px * 2.0 <= maxf(size.x, size.y) * 1.05:
		var cut_a := origin + along_dir * r_px
		var cut_b := origin - along_dir * r_px
		var cut_mid := origin + cross_dir * (offset / maxf(r_m, 1.0)) * r_px * 0.35
		draw_line(cut_a, cut_b, Color(1.0, 0.85, 0.35, 0.55), _elev_stroke_px(2.0))
		draw_circle(cut_mid, minf(maxf(3.0, 3.5 * _zoom), 8.0),
				Color(1.0, 0.85, 0.35, 0.75))

	if elev_show_dem_overlay and line_pts.size() > 1:
		if not soi_live_preview:
			# Fill under the profile via shared drawer (Siphon Lab uses the same).
			var bl := origin + Vector2(-r_px, r_px)
			var br := origin + Vector2(r_px, r_px)
			ElevationCrossSection.draw_terrain(self, line_pts, bl, br, _elev_stroke_px(2.5))
		else:
			# Over the live 3D cut the profile must stop where the sphere does
			# (the DEM bake spans ±R along the cut, but at the rim the ground
			# is above or below the sphere's edge, so the line ran off the
			# disc). Draw only the runs inside the visible disc.
			var run := PackedVector2Array()
			var r2 := r_px * r_px
			for p in line_pts:
				if p.distance_squared_to(origin) <= r2:
					run.append(p)
				else:
					if run.size() > 1:
						_draw_polyline_stroke(run, ElevationCrossSection.C_TERRAIN_LINE,
								_elev_stroke_px(2.5))
					run = PackedVector2Array()
			if run.size() > 1:
				_draw_polyline_stroke(run, ElevationCrossSection.C_TERRAIN_LINE,
						_elev_stroke_px(2.5))

	if elev_show_dem_overlay:
		_draw_elevation_pond_water_lines(origin, r_px, r_m, datum, s, along_dir, cross_dir,
				offset, soi_svc, center3)
	_draw_elevation_culvert_inverts(origin, r_px, r_m, datum, s, along_dir, cross_dir,
			offset, center3)
	# Elev CT: watershed hill scrape is Site Plan / ground only — the teal wedge
	# fights the pond DEM fill and culvert read (Mt. Vernon audit).
	# (Intentionally not drawn here; `_draw_watershed_overlays_site` still runs.)


## Solid blue pond body on Elevation: DEM floor under level_m (matches the
## light-blue terrain contour). Spec floor_m is only a fallback when no bake.
func _draw_elevation_pond_water_lines(origin: Vector2, r_px: float, r_m: float,
		datum: float, s: float, along_dir: Vector2, cross_dir: Vector2,
		slice_offset: float, _soi_svc: Node = null, _center3: Vector3 = Vector3.ZERO) -> void:
	if model == null:
		return
	# Runs inside the _draw cache window (via _draw_soi_background) — _visible_items()
	# reuses the cached root-scope array instead of a fresh full model scan per redraw.
	for it in _visible_items():
		if not (it is Dictionary):
			continue
		var item: Dictionary = it
		var specs: Dictionary = item.get("specs", {}) as Dictionary
		if not bool(specs.get("pond_storage", false)):
			continue
		if not GraphSiteLayout.has_site_coords(item):
			continue
		var level_m := float(specs.get("level_m", NAN))
		var rim_m := float(specs.get("rim_m", NAN))
		var floor_m := float(specs.get("floor_m", NAN))
		if is_nan(level_m) and not is_nan(rim_m) and not is_nan(floor_m):
			var span := maxf(rim_m - floor_m, 0.05)
			level_m = floor_m + clampf(float(specs.get("level", 0.5)), 0.0, 1.0) * span
		if is_nan(level_m):
			continue
		if is_nan(floor_m):
			floor_m = level_m - maxf(float(specs.get("depth_m", 1.5)), 0.35)
		if floor_m >= level_m - 0.02:
			floor_m = level_m - 0.35
		var site := GraphSiteLayout.site_xz(item)
		var cross := site.dot(cross_dir)
		var cross_tol := maxf(r_m * 0.35, 8.0)
		if absf(cross - slice_offset) > cross_tol:
			continue
		var half_w := _elevation_pond_half_width_m(item, specs, along_dir)
		var pond_along := site.dot(along_dir)
		# Wider DEM bank search so the bowl reads even off the footprint.
		var search := maxf(half_w * 2.5, 60.0)
		search = minf(search, maxf(r_m * 0.95, half_w + 4.0))
		var a0 := pond_along - search
		var a1 := pond_along + search
		# Same projection path as the DEM profile so pond + terrain stay coupled
		# under pan/zoom (camera is synced to elev anchors every pan).
		var use_proj := _phys_camera_projection_active()
		var step_m := 0.75
		var samples := clampi(int(ceili((a1 - a0) / step_m)), 32, 200)
		var alongs := PackedFloat32Array()
		var elevs := PackedFloat32Array()
		alongs.resize(samples + 1)
		elevs.resize(samples + 1)
		for i in range(samples + 1):
			var along := lerpf(a0, a1, float(i) / float(samples))
			var gy := _elev_profile_y_at(along)
			if is_nan(gy):
				gy = floor_m
			alongs[i] = along
			elevs[i] = gy
		# Clamp to the DEM search span (full poly + bank), not footprint half_w —
		# truncating to ±half_w left half the basin dry on large OSM ponds.
		var wet := elev_contiguous_wet_interval(alongs, elevs, level_m, pond_along,
				search)
		var wet_min := wet.x
		var wet_max := wet.y
		if not is_finite(wet_min) or not is_finite(wet_max) or wet_max <= wet_min:
			wet_min = pond_along - half_w
			wet_max = pond_along + half_w
		var floor_pts := PackedVector2Array()
		var prev_along := NAN
		var prev_gy := NAN
		for i in range(samples + 1):
			var along2: float = alongs[i]
			if along2 < wet_min - 0.05 or along2 > wet_max + 0.05:
				prev_along = along2
				prev_gy = elevs[i]
				continue
			var gy2: float = elevs[i]
			if not is_nan(prev_gy) and ((prev_gy < level_m) != (gy2 < level_m)):
				var denom := gy2 - prev_gy
				var t := 0.5 if absf(denom) < 1e-6 \
						else clampf((level_m - prev_gy) / denom, 0.0, 1.0)
				var x_along := lerpf(prev_along, along2, t)
				if x_along >= wet_min - 0.05 and x_along <= wet_max + 0.05:
					var x_site := along_dir * x_along + cross_dir * slice_offset
					floor_pts.append(_elev_section_to_canvas(x_site, level_m,
							origin, datum, s, along_dir, _center3, r_px, use_proj))
			if gy2 < level_m - 0.005:
				var site_pt2 := along_dir * along2 + cross_dir * slice_offset
				floor_pts.append(_elev_section_to_canvas(site_pt2, gy2,
						origin, datum, s, along_dir, _center3, r_px, use_proj))
			prev_along = along2
			prev_gy = gy2
		# DEM miss / dry profile: still show a bowl from specs floor→level.
		if floor_pts.size() < 2:
			floor_pts.clear()
			var n_syn := 8
			for i in range(n_syn + 1):
				var along_s := lerpf(wet_min, wet_max, float(i) / float(n_syn))
				# Gentle U-bowl so banks meet the surface.
				var u := absf((along_s - pond_along) / maxf(half_w, 0.5))
				var gy_s := lerpf(floor_m, level_m - 0.02, clampf(u * u, 0.0, 1.0))
				var site_s := along_dir * along_s + cross_dir * slice_offset
				floor_pts.append(_elev_section_to_canvas(site_s, gy_s,
						origin, datum, s, along_dir, _center3, r_px, use_proj))
		var surf_l := _elev_section_to_canvas(
				along_dir * wet_min + cross_dir * slice_offset, level_m,
				origin, datum, s, along_dir, _center3, r_px, use_proj)
		var surf_r := _elev_section_to_canvas(
				along_dir * wet_max + cross_dir * slice_offset, level_m,
				origin, datum, s, along_dir, _center3, r_px, use_proj)
		var poly := PackedVector2Array()
		poly.append(surf_l)
		poly.append(surf_r)
		for i in range(floor_pts.size() - 1, -1, -1):
			poly.append(floor_pts[i])
		if poly.size() >= 3:
			draw_colored_polygon(poly, Color(0.22, 0.52, 0.92, 0.55))
		draw_line(surf_l, surf_r, Color(0.45, 0.85, 1.0, 0.95), _elev_stroke_px(2.5), true)
		if not is_nan(rim_m) and rim_m > level_m + 0.05:
			var rim_pad := maxf(half_w, (wet_max - wet_min) * 0.5) + 2.0
			var rim_l := _elev_section_to_canvas(
					along_dir * (pond_along - rim_pad) + cross_dir * slice_offset, rim_m,
					origin, datum, s, along_dir, _center3, r_px, use_proj)
			var rim_r := _elev_section_to_canvas(
					along_dir * (pond_along + rim_pad) + cross_dir * slice_offset, rim_m,
					origin, datum, s, along_dir, _center3, r_px, use_proj)
			draw_line(rim_l, rim_r, Color(1.0, 0.75, 0.35, 0.55), _elev_stroke_px(1.5))


## Contiguous wet interval containing `pond_along` (dry berms split runs).
## Returns Vector2(wet_min, wet_max) or (NAN,NAN).
## `clamp_half` bounds the dry-DEM fallback only — a real wet run is returned
## untruncated so full-basin poly spans paint both banks.
static func elev_contiguous_wet_interval(alongs: PackedFloat32Array,
		elevs: PackedFloat32Array, level_m: float, pond_along: float,
		clamp_half: float) -> Vector2:
	var n := mini(alongs.size(), elevs.size())
	if n < 2:
		return Vector2(NAN, NAN)
	var run_lo := NAN
	var best_lo := NAN
	var best_hi := NAN
	for i in n:
		var wet := elevs[i] < level_m - 0.005
		if wet:
			if is_nan(run_lo):
				run_lo = alongs[i]
			var run_hi: float = alongs[i]
			if pond_along >= run_lo - 0.25 and pond_along <= run_hi + 0.25:
				best_lo = run_lo
				best_hi = run_hi
		else:
			if not is_nan(run_lo):
				var run_hi2: float = alongs[maxi(i - 1, 0)]
				if pond_along >= run_lo - 0.25 and pond_along <= run_hi2 + 0.25:
					best_lo = run_lo
					best_hi = run_hi2
			run_lo = NAN
	if is_nan(best_lo) and not is_nan(run_lo):
		best_lo = run_lo
		best_hi = alongs[n - 1]
	if is_nan(best_lo) or is_nan(best_hi):
		# Footprint / search-span fallback when DEM never went below the waterline.
		return Vector2(pond_along - clamp_half, pond_along + clamp_half)
	if best_hi <= best_lo:
		return Vector2(pond_along - clamp_half, pond_along + clamp_half)
	return Vector2(best_lo, best_hi)


## Interpolate baked Elevation DEM profile at an along-metres coordinate.
func _elev_profile_y_at(along_m: float) -> float:
	var n := mini(_elev_along.size(), _elev_y.size())
	if n <= 0:
		return NAN
	if along_m <= _elev_along[0]:
		return _elev_y[0]
	if along_m >= _elev_along[n - 1]:
		return _elev_y[n - 1]
	var lo := 0
	var hi := n - 1
	while hi - lo > 1:
		var mid := (lo + hi) >> 1
		if _elev_along[mid] <= along_m:
			lo = mid
		else:
			hi = mid
	var a0 := _elev_along[lo]
	var a1 := _elev_along[hi]
	var t := 0.0 if is_equal_approx(a1, a0) else (along_m - a0) / (a1 - a0)
	return lerpf(_elev_y[lo], _elev_y[hi], t)


## Map a section point (site metres from SoI centre, absolute elevation) to a
## canvas pixel. Flat path uses metre-space anchors so deep zoom stays precise;
## orbited preview uses world_to_canvas. `origin`/`r_px` kept for API compat
## (disc clamp only when zoomed out enough that the full SoI fits).
func _elev_section_to_canvas(site_pt: Vector2, elev_m: float, origin: Vector2,
		datum: float, s: float, along_dir: Vector2, center3: Vector3,
		r_px: float, use_proj: bool) -> Vector2:
	if use_proj and soi_preview_service != null and is_instance_valid(soi_preview_service):
		var world := Vector3(center3.x + site_pt.x, elev_m, center3.z + site_pt.y)
		var proj: Variant = soi_preview_service.call("world_to_canvas", world)
		if proj is Vector2:
			return proj as Vector2
	_ensure_elev_anchor()
	var along := site_pt.dot(along_dir)
	var vc := size * 0.5
	var a_along := _elev_anchor_along_m
	var a_elev := get_elev_anchor_elev_m()
	var sx := vc.x + (along - a_along) * s
	var sy := vc.y - (elev_m - a_elev) * s * _elev_exaggeration_draw()
	# Soft disc clamp only when the SoI diameter fits on screen (zoomed out).
	if r_px * 2.0 <= maxf(size.x, size.y) * 1.05 and r_px > 8.0:
		sx = clampf(sx, origin.x - r_px, origin.x + r_px)
		sy = clampf(sy, origin.y - r_px, origin.y + r_px)
	return Vector2(sx, sy)


## Half-width along the elevation cut: project pond poly onto `along_dir`.
func _elevation_pond_half_width_m(tank_item: Dictionary, specs: Dictionary,
		along_dir: Vector2 = Vector2(1.0, 0.0)) -> float:
	var tag := str(specs.get("osm_water_tag", ""))
	var half := maxf(float(specs.get("footprint_w_m", 6.0)), 2.0) * 0.5
	half = maxf(half, maxf(float(specs.get("footprint_d_m", 0.0)), 2.0) * 0.5)
	var ad := along_dir
	if ad.length_squared() < 1e-8:
		ad = Vector2(1.0, 0.0)
	else:
		ad = ad.normalized()
	# Prefer live map footprint (world XZ → site) when available.
	var loader := _terrain_loader_node()
	if loader != null and not tag.is_empty() and loader.has_method("find_pond_idx_by_tag"):
		var idx: int = int(loader.call("find_pond_idx_by_tag", tag))
		if idx >= 0 and loader.has_method("get_pond_info"):
			var info: Dictionary = loader.call("get_pond_info", idx) as Dictionary
			var world_poly: PackedVector2Array = info.get("points", PackedVector2Array()) \
					as PackedVector2Array
			if world_poly.size() >= 3:
				var soi_svc := _cached_autoload("/root/SoiService")
				var center3 := Vector3.ZERO
				if soi_svc != null and soi_svc.has_method("world_center"):
					center3 = soi_svc.call("world_center") as Vector3
				var tank_site := GraphSiteLayout.site_xz(tank_item) \
						if GraphSiteLayout.has_site_coords(tank_item) else Vector2.ZERO
				var min_a := INF
				var max_a := -INF
				for wp in world_poly:
					var site_p := GraphSiteLayout.world_xz_to_site(wp, center3) - tank_site
					var a := site_p.dot(ad)
					min_a = minf(min_a, a)
					max_a = maxf(max_a, a)
				if is_finite(min_a) and max_a > min_a:
					half = maxf((max_a - min_a) * 0.5 + 1.0, half)
					return half
	if tag.is_empty() or model == null:
		return half
	for it in model.items:
		if not (it is Dictionary):
			continue
		var other: Dictionary = it
		if str(other.get("type", "")) != "catchment":
			continue
		var os: Dictionary = other.get("specs", {}) as Dictionary
		if str(os.get("osm_water_tag", os.get("osm_tag", ""))) != tag:
			continue
		var poly_v: Variant = os.get("osm_poly_site", null)
		var pts := _osm_poly_site_to_packed(poly_v)
		if pts.size() < 3:
			break
		var min_a2 := INF
		var max_a2 := -INF
		for p in pts:
			var a2 := p.dot(ad)
			min_a2 = minf(min_a2, a2)
			max_a2 = maxf(max_a2, a2)
		if is_finite(min_a2) and max_a2 > min_a2:
			half = maxf((max_a2 - min_a2) * 0.5 + 1.0, half)
		break
	return half


func _osm_poly_site_to_packed(poly_v: Variant) -> PackedVector2Array:
	var pts := PackedVector2Array()
	if poly_v is PackedVector2Array:
		return poly_v as PackedVector2Array
	if not (poly_v is Array):
		return pts
	for p in poly_v as Array:
		if p is Vector2:
			pts.append(p as Vector2)
		elif p is Array and (p as Array).size() >= 2:
			pts.append(Vector2(float((p as Array)[0]), float((p as Array)[1])))
	return pts


## True when this item's bound 3D twin exists and is hidden from the 3D world
## (record hidden_3d). Site Plan uses this to suppress the ring for a hidden twin.
## Per-draw memoized by bound_prop_id.
func _item_twin_is_hidden(item: Dictionary) -> bool:
	var pid := str((item.get("specs", {}) as Dictionary).get("bound_prop_id", ""))
	if pid.is_empty():
		return false
	if _twin_hidden_cache.has(pid):
		return bool(_twin_hidden_cache[pid])
	var hidden := false
	var loader := _terrain_loader_node()
	if loader != null and loader.has_method("get_prop_record"):
		var rec: Dictionary = loader.call("get_prop_record", pid) as Dictionary
		hidden = (not rec.is_empty()) and bool(rec.get("hidden_3d", false))
	_twin_hidden_cache[pid] = hidden
	return hidden


func _terrain_loader_node() -> Node:
	var tree := get_tree()
	if tree == null:
		return null
	var main := tree.get_first_node_in_group("main_scene")
	if main == null:
		# Resolve by path, not the bare autoload identifier — headless --script
		# selftests run without autoloads and must still compile this file.
		var services := _cached_autoload("/root/Services")
		if services != null:
			main = services.call("get_main") as Node
	if main == null:
		return null
	return main.get_node_or_null("TerrainLoader")


## Site Plan: preview / designated watershed outline (world XZ → disc).
func _draw_watershed_overlays_site() -> void:
	var polys: Array = _watershed_overlay_world_polys()
	if polys.is_empty():
		return
	var soi_svc := _cached_autoload("/root/SoiService")
	var center3 := Vector3.ZERO
	if soi_svc != null and soi_svc.has_method("world_center"):
		center3 = soi_svc.call("world_center") as Vector3
	var origin := size * 0.5 + _pan
	var col := Color(0.20, 0.85, 0.78, 0.90)
	var fill := Color(0.15, 0.65, 0.60, 0.16)
	for poly_v in polys:
		if not (poly_v is PackedVector2Array):
			continue
		var poly: PackedVector2Array = poly_v
		if poly.size() < 3:
			continue
		# Through the lens camera on the ground (orbited / perspective plan),
		# else the flat plan mapping — one rule, _site_point_canvas.
		var screen := PackedVector2Array()
		var whole := true
		for i in poly.size():
			var site := GraphSiteLayout.world_xz_to_site(poly[i], center3)
			var cv: Variant = _site_point_canvas(origin, site)
			if cv is Vector2:
				screen.append(cv as Vector2)
			else:
				whole = false
		if screen.size() < 3:
			continue
		# A projected outline can fold; only fill one that triangulates.
		if whole and not Geometry2D.triangulate_polygon(screen).is_empty():
			draw_colored_polygon(screen, fill)
		for i in screen.size():
			draw_line(screen[i], screen[(i + 1) % screen.size()], col, 1.75, true)


## True while the wire being dragged is a hydro turbine's water input — the
## only drag a stream can take.
func _wire_drag_is_turbine_water() -> bool:
	if model == null or _wire_src_polarity != "resource":
		return false
	var rk := ResourceKinds.normalize_kind(_wire_src_resource_kind)
	if not (rk.is_empty() or rk == "water"):
		return false
	var it := model.get_item(_wire_src_item_id)
	return str((it.get("specs", {}) as Dictionary).get("role", "")) == "siphon_hydro"


## The stream feature nearest a screen point (within `radius_px` of its
## projected line): {fid, seg, name} or {}. Derived drainage lines excluded.
func _site_stream_hit(screen_pos: Vector2, radius_px: float) -> Dictionary:
	var loader := _terrain_loader_node()
	if loader == null or not loader.has_method("water_network"):
		return {}
	var wn: Node = loader.call("water_network")
	if wn == null:
		return {}
	var npc_r := _npc_renderer()
	if npc_r == null:
		return {}
	npc_r.set("center3", _soi_world_center())
	var best := {}
	var best_d := radius_px
	for f_v in wn.call("features"):
		var f: Dictionary = f_v
		var fid := str(f.get("id", ""))
		if fid.begins_with("dc_"):
			continue
		var pts: PackedVector2Array = f.get("points", PackedVector2Array())
		var prev: Variant = null
		for i in pts.size():
			var sp: Variant = npc_r.call("project", pts[i])
			if prev is Vector2 and sp is Vector2:
				var q := Geometry2D.get_closest_point_to_segment(screen_pos, prev as Vector2, sp as Vector2)
				var d := q.distance_to(screen_pos)
				if d < best_d:
					best_d = d
					best = {"fid": fid, "seg": StreamNetwork.ctrl_span_of(f, i - 1), "name": str(f.get("name", ""))}
			prev = sp
	return best


## Site Plan: the map's streams (mapped + drawn; culvert / pipe spans in their
## own colours) and, when the drainage overlay is on, the derived drainage
## network — projected through the same helper as the NPC layers so they track
## an orbited / tilted preview.
func _draw_water_network_site(npc_r: Object) -> void:
	var loader := _terrain_loader_node()
	if loader == null or not loader.has_method("water_network"):
		return
	var wn: Node = loader.call("water_network")
	if wn == null:
		return
	var lay: WaterFeatureLayer = wn.get("layer")
	if lay != null and str(lay.setting("display_mode")) == "off":
		return
	if lay != null and (bool(lay.setting("show_drainage")) or str(lay.setting("display_mode")) == "flow"):
		for ch_v in wn.call("derived_channels"):
			var ch: Dictionary = ch_v
			var o := int(ch.get("order", 1))
			_draw_site_line(npc_r, ch["points"], [], Color(WaterLineMesh.order_color(o), 0.55),
				0.8 + 0.5 * float(o))
	var hint_fid := str(_wire_stream_hit.get("fid", "")) if _wire_dragging else ""
	for f_v in wn.call("features"):
		var f: Dictionary = f_v
		var col := Color(0.35, 0.80, 1.0, 0.95) if str(f.get("source", "")) == "osm" \
			else Color(0.40, 1.0, 0.65, 0.95)
		var w := 3.5 if str(f.get("kind", "")) == "river" else 2.2
		var is_hint := not hint_fid.is_empty() and str(f.get("id", "")) == hint_fid
		if is_hint:
			col = Color(1.0, 0.92, 0.35, 1.0)
			w += 2.5
		var modes: Array = f.get("modes", [])
		_draw_site_line(npc_r, f["points"], modes, col, w)
		# The OUTLET of every penstock / pipe run is a visible connection
		# target: a water wire pulled off a turbine can be dropped there.
		var pts: PackedVector2Array = f["points"]
		for i in modes.size():
			var m := str(modes[i])
			if not (m == "penstock" or m == "pipe"):
				continue
			var ends_run := i + 1 >= modes.size() or not (str(modes[i + 1]) == "penstock" or str(modes[i + 1]) == "pipe")
			if not ends_run or i + 1 >= pts.size():
				continue
			var sp: Variant = npc_r.call("project", pts[i + 1])
			if sp is Vector2:
				var rr := clampf(0.3 * GraphSiteLayout.px_per_m(_zoom), SITE_PORT_DOT_MIN_PX, SITE_PORT_DOT_MAX_PX)
				var oc := Color(0.30, 0.95, 0.95, 1.0) if not is_hint else Color(1.0, 0.92, 0.35, 1.0)
				draw_circle(sp as Vector2, rr + 1.5, Color(oc.r, oc.g, oc.b, 0.35))
				draw_circle(sp as Vector2, rr, oc)
				draw_circle(sp as Vector2, rr * 0.45, C_CANVAS_BG)
	if _wire_dragging and _wire_drag_is_turbine_water():
		var hint := "Drop on a stream to tap it for this turbine" if hint_fid.is_empty() \
			else I18n.f("Release: tap {name} as the penstock", {"name": (str(_wire_stream_hit.get("name", "")) if not str(_wire_stream_hit.get("name", "")).is_empty() else "this stream")})
		var font := ThemeDB.fallback_font
		var at := _wire_src_pos + Vector2(14.0, -14.0)
		draw_string(font, at, I18n.t(hint), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1.0, 0.92, 0.35, 0.95))


## Site Plan: the player's imported points of interest (core/poi/) — a pin
## glyph + name per point, the ribbon per line / polygon. Read straight off
## the loader like the water network; the canvas never writes the layer.
## The POI pin heads drawn this frame (Site Plan): {id, name, head: Vector2,
## r: px, xz: Vector2}. A click on one with a node selected that has no place
## in 3D offers "Place it here" — a Google Earth pin is where the player
## marked the real thing (the hydro inlet, the pond outlet).
var _poi_heads: Array = []


func _poi_head_at(screen_pos: Vector2) -> Dictionary:
	for h_v in _poi_heads:
		var hd: Dictionary = h_v
		if (hd.get("head", Vector2.INF) as Vector2).distance_to(screen_pos) <= float(hd.get("r", 8.0)):
			return hd
	return {}


## Site Plan press on a pin head: offer to place the selected 3D-less node
## there. Returns true when the press was taken.
func _poi_place_press(screen_pos: Vector2) -> bool:
	# Site Plan only: the heads are drawn there, and the Globe's draw returns
	# before the per-draw caches clear, so a stale head must never take a
	# Globe click (it ate the Connect tool's second pin). The Connect tool has
	# its own "Place it here".
	if _poi_heads.is_empty() or model == null or connect_tool_active \
			or view_mode != GraphSiteLayout.VIEW_SITE:
		return false
	var hd := _poi_head_at(screen_pos)
	if hd.is_empty():
		return false
	var sel: Array = selected_item_ids
	if sel.size() != 1:
		_ct_flash("Select one node with no place in 3D, then click a pin to place it there")
		return true
	var it := model.get_item(str(sel[0]))
	if it.is_empty() or model.item_has_3d_anchor(it):
		_ct_flash(I18n.f("{it} already has its place in 3D", {"it": GraphPortLabels.node_name(it)}))
		return true
	var loader := _terrain_loader_node()
	var world := Vector3.INF
	if loader != null and loader.has_method("poi_world_position"):
		world = loader.call("poi_world_position", str(hd.get("id", "")))
	if not is_finite(world.x):
		var xz: Vector2 = hd.get("xz", Vector2.ZERO)
		world = Vector3(xz.x, 0.0, xz.y)
	_ct_offer_place(str(sel[0]), world, screen_pos, false)
	return true


func _draw_poi_site(npc_r: Object) -> void:
	_poi_heads.clear()
	var loader := _terrain_loader_node()
	if loader == null or not loader.has_method("poi_markers"):
		return
	var marks: Variant = loader.call("poi_markers")
	if not (marks is Array) or (marks as Array).is_empty():
		return
	var font := ThemeDB.fallback_font
	var s := GraphSiteLayout.px_per_m(_zoom)
	var h := clampf(3.0 * s, 10.0, 24.0)
	var ink := Color(0.02, 0.04, 0.09, 0.85)
	for m_v in marks as Array:
		if not (m_v is Dictionary):
			continue
		var m: Dictionary = m_v
		var col: Color = m.get("color", Color.WHITE)
		var kind := str(m.get("kind", "point"))
		if kind != "point":
			var pts: PackedVector2Array = m.get("points", PackedVector2Array())
			if kind == "polygon" and pts.size() >= 3:
				var closed := PackedVector2Array(pts)
				closed.append(pts[0])
				pts = closed
			_draw_site_line(npc_r, pts, [], Color(col.r, col.g, col.b, 0.9), 2.4)
		var sp_v: Variant = npc_r.call("project", m.get("pos", Vector2.ZERO))
		if not (sp_v is Vector2):
			continue
		var sp: Vector2 = sp_v
		if sp.x < -80.0 or sp.y < -80.0 or sp.x > size.x + 80.0 or sp.y > size.y + 80.0:
			continue
		var top := sp + Vector2(0.0, -h)
		draw_circle(sp, 2.5, Color(col.r, col.g, col.b, 0.7))
		draw_line(sp, top, Color(0.95, 0.96, 0.98, 0.9), 1.6, true)
		draw_circle(top, h * 0.3 + 1.2, ink)
		draw_circle(top, h * 0.3, col)
		# The head is a click target: see _poi_head_at (place a node AT a pin).
		_poi_heads.append({"id": str(m.get("id", "")), "name": str(m.get("name", "")),
			"head": top, "r": h * 0.3 + 6.0, "xz": m.get("pos", Vector2.ZERO)})
		var label := str(m.get("name", ""))
		if label.is_empty():
			continue
		var at := top + Vector2(h * 0.3 + 5.0, 4.0)
		draw_string_outline(font, at, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, 4, ink)
		draw_string(font, at, I18n.t(label), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.95, 0.96, 0.98, 0.97))


func _draw_site_line(npc_r: Object, pts: PackedVector2Array, modes: Array, col: Color, w: float) -> void:
	# Projected once per view (streams run to hundreds of points and Site
	# Plan redraws at 20 Hz), drawn as one polyline per run of one mode.
	var ck := hash([proj_view_key(), pts, modes])
	var runs: Array = _site_line_cache.get(ck, [])
	if runs.is_empty() and not _site_line_cache.has(ck):
		var run := PackedVector2Array()
		var run_mode := ""
		var prev: Variant = null
		for i in pts.size():
			var sp: Variant = npc_r.call("project", pts[i])
			if prev is Vector2 and sp is Vector2:
				var m := str(modes[i - 1]) if i - 1 < modes.size() else ""
				if m != "culvert" and m != "pipe" and m != "penstock":
					m = ""
				if run.is_empty() or m != run_mode:
					if run.size() >= 2:
						runs.append([run, run_mode])
					run = PackedVector2Array([prev as Vector2])
					run_mode = m
				run.append(sp as Vector2)
			elif run.size() >= 2:
				runs.append([run, run_mode])
				run = PackedVector2Array()
			prev = sp
		if run.size() >= 2:
			runs.append([run, run_mode])
		if _site_line_cache.size() > 512:
			_site_line_cache.clear()
		_site_line_cache[ck] = runs
	for r_v in runs:
		var r: Array = r_v
		var c := col
		match str(r[1]):
			"culvert":
				c = Color(1.0, 0.62, 0.25, 0.95)
			"pipe":
				c = Color(0.95, 0.45, 0.95, 0.95)
			"penstock":
				c = Color(0.30, 0.95, 0.95, 0.95)
		draw_polyline(r[0] as PackedVector2Array, c, w, true)


var _site_line_cache: Dictionary = {}


## Site Plan: live NPC population dots. The view installs a provider Callable
## returning [{pos: Vector2 world XZ, color: Color, activity: String, state}]
## (NpcPopulationEngine.agent_dots); the canvas stays dumb about the sim.
var npc_agents_provider: Callable = Callable()
## Site Plan: player-tagged NPC spaces — [{pos, space_type, label, occupied,
## capacity}] from NpcPopulationBridge.space_markers.
var npc_spaces_provider: Callable = Callable()
## Cards drawn on the last pass (after culling), for checks and benches.
var cards_drawn := 0
## Site Plan active work sites (claimed chores with positions) — see
## NpcPopulationBridge.crew_site_markers.
var npc_crew_provider: Callable = Callable()


## Site Plan: the population's desire lines — a heat raster of where feet
## actually wear paths in. The view installs a provider returning
## {texture: ImageTexture, rect: Rect2 (world XZ), peak, window}.
## ONE draw call: the raster is ~16k cells and per-cell draw_rect would be
## unusable.
var npc_desire_provider: Callable = Callable()
var npc_trails_enabled := true

## The Site Plan NPC layers (desire raster, spaces, crew sites, agent dots +
## their render-side motion interpolation) live in their own renderer —
## extracted as a pure move so this file keeps only the providers above and
## the four call sites in _draw. Preloaded RefCounted, no class_name.
const _NPC_SITE_RENDERER := preload("res://system_graph/graph_npc_site_renderer.gd")
var _npc_site_renderer: RefCounted = null


func _npc_renderer() -> RefCounted:
	if _npc_site_renderer == null:
		_npc_site_renderer = _NPC_SITE_RENDERER.new(self)
	return _npc_site_renderer


func _soi_world_center() -> Vector3:
	var soi_svc := _cached_autoload("/root/SoiService")
	if soi_svc != null and soi_svc.has_method("world_center"):
		return soi_svc.call("world_center") as Vector3
	return Vector3.ZERO


## Centre the Site Plan on a WORLD position — the "watch the crew" handoff
## (Linkage Lab queue / deliveries). Bumps the zoom to a people-readable
## scale only when the current one is too far out to show agent dots.
func center_site_on(world_xz: Vector2) -> void:
	var soi_svc := _cached_autoload("/root/SoiService")
	var center3 := Vector3.ZERO
	if soi_svc != null and soi_svc.has_method("world_center"):
		center3 = soi_svc.call("world_center") as Vector3
	if GraphSiteLayout.px_per_m(_zoom) < 1.2:
		_zoom = clampf(2.2 / GraphSiteLayout.SOI_PX_PER_M, 0.2, 8.0)
	_pan = -GraphSiteLayout.world_xz_to_site(world_xz, center3) \
		* GraphSiteLayout.px_per_m(_zoom)
	queue_redraw()


## Elevation CT: sample the cut plane through watershed polys (outer-ring verts
## often miss the slice entirely — point-in-poly along the section is reliable).
func _draw_watershed_overlays_elev(origin: Vector2, r_px: float, r_m: float,
		datum: float, s: float, along_dir: Vector2, cross_dir: Vector2,
		slice_offset: float, center3: Vector3) -> void:
	var polys: Array = _watershed_overlay_world_polys()
	if polys.is_empty():
		return
	var use_proj := _phys_camera_projection_active()
	var col := Color(0.20, 0.85, 0.78, 0.95)
	var col_fill := Color(0.12, 0.70, 0.65, 0.28)
	var soi_svc := _cached_autoload("/root/SoiService")
	var step := maxf(r_m / 96.0, 1.5)
	var labeled := false
	for poly_v in polys:
		if not (poly_v is PackedVector2Array):
			continue
		var poly: PackedVector2Array = poly_v
		if poly.size() < 3:
			continue
		var run: PackedVector2Array = PackedVector2Array()
		var a := -r_m
		while a <= r_m + 0.01:
			var site := along_dir * a + cross_dir * slice_offset
			var world := GraphSiteLayout.site_to_world_xz(site, center3)
			var inside := Geometry2D.is_point_in_polygon(world, poly)
			if inside:
				var gy := datum
				if soi_svc != null and soi_svc.has_method("ground_y_at"):
					gy = float(soi_svc.call("ground_y_at", world.x, world.y))
				run.append(_elev_section_to_canvas(site, gy, origin, datum, s,
						along_dir, center3, r_px, use_proj))
			elif run.size() >= 2:
				_draw_polyline_stroke(run, col, _elev_stroke_px(2.8))
				# Soft band under the profile segment.
				for i in range(run.size() - 1):
					var mid := (run[i] + run[i + 1]) * 0.5
					draw_circle(mid, _elev_stroke_px(4.0), col_fill)
				if not labeled:
					var fnt := ThemeDB.fallback_font
					draw_string(fnt, run[0] + Vector2(4.0, -8.0), "Watershed",
							HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)
					labeled = true
				run = PackedVector2Array()
			else:
				run = PackedVector2Array()
			a += step
		if run.size() >= 2:
			_draw_polyline_stroke(run, col, _elev_stroke_px(2.8))
			if not labeled:
				var fnt2 := ThemeDB.fallback_font
				draw_string(fnt2, run[0] + Vector2(4.0, -8.0), "Watershed",
						HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)
				labeled = true


## Live TerrainLoader preview only. Designated hillside catchments stay on the
## freeform graph — drawing them here made Site Plan look like a second pond.
func _watershed_overlay_world_polys() -> Array:
	var out: Array = []
	var loader := _terrain_loader_node()
	if loader != null and loader.has_method("get_watershed_preview"):
		var prev: Dictionary = loader.call("get_watershed_preview") as Dictionary
		if bool(prev.get("valid", false)):
			var pw: Variant = prev.get("poly_world", null)
			if pw is PackedVector2Array and (pw as PackedVector2Array).size() >= 3:
				out.append(pw)
	return out


## Straight culvert body in Elevation (replaces sagging resource bezier).
func _draw_elevation_culvert_wire_straight(from: Vector2, to: Vector2, col: Color,
		width: float, flowing: bool, rate: float) -> void:
	var w := maxf(width, 2.0)
	draw_line(from, to, Color(col.r, col.g, col.b, 0.35), w + 3.0, true)
	draw_line(from, to, col, w, true)
	if flowing and rate > 0.01:
		var mid := (from + to) * 0.5
		draw_circle(mid, maxf(3.0, w * 0.6), Color(col.r, col.g, col.b, 0.9))


## Pond→siphon direct intake: short stub + tick at the pond edge (not a full wire).
## Elevation CT: project ConduitManager sample points through world_to_canvas.
## Returns true when the connection was handled (projected or intentionally
## suppressed because 3D pipes own the look).
func _try_draw_elev_conduit_projection(conn: Dictionary, col: Color, width: float,
		flowing: bool, rate: float, res_kind: String) -> bool:
	var want_proj := elev_show_projected_pipes
	if not want_proj and not elev_show_schematic_wires:
		# No schematic + no projected overlay → skip 2D (3D wires if on are
		# the look; if off, draw nothing — do NOT sample every conduit here,
		# that was a G-open hitch / TDR contributor).
		return true
	if not want_proj:
		return false
	var cid := str(conn.get("id", ""))
	if cid.is_empty():
		return false
	var mgr: Node = null
	var parent_v := get_parent()
	while parent_v != null:
		if parent_v.has_method("_get_conduit_manager"):
			mgr = parent_v.call("_get_conduit_manager") as Node
			break
		parent_v = parent_v.get_parent()
	if mgr == null:
		var main := get_tree().current_scene if get_tree() != null else null
		if main != null:
			mgr = main.get_node_or_null("ConduitManager")
	if mgr == null:
		return false
	var samples: PackedVector3Array = PackedVector3Array()
	if mgr.has_method("get_sample_points"):
		samples = mgr.call("get_sample_points", cid) as PackedVector3Array
	if samples.size() < 2 and mgr.has_method("ensure_preview_samples"):
		samples = mgr.call("ensure_preview_samples", conn) as PackedVector3Array
	if samples.size() < 2:
		return false
	if soi_preview_service == null or not is_instance_valid(soi_preview_service):
		return false
	var screen := PackedVector2Array()
	for i in samples.size():
		var proj: Variant = soi_preview_service.call("world_to_canvas", samples[i])
		if proj is Vector2:
			screen.append(proj as Vector2)
	if screen.size() < 2:
		return false
	_draw_polyline_stroke(screen, col, minf(width, ELEV_WIRE_MAX_PX))
	# The pill carries the run's measured length too, flowing or not.
	var run_len := float(conn.get("route_length_m", 0.0))
	var show_rate := flowing and rate > 0.01 and not res_kind.is_empty()
	if _zoom >= WIRE_LABEL_MIN_ZOOM and (show_rate or run_len > 0.0):
		_draw_flow_label(screen[0], screen[screen.size() - 1], [], rate if show_rate else 0.0,
			true, res_kind, col, 0.0, _polyline_mid(screen), run_len)
	return true


func _draw_direct_intake_stub(pond_pos: Vector2, siphon_pos: Vector2, col: Color,
		width: float, flowing: bool, is_sel: bool) -> void:
	var dir := siphon_pos - pond_pos
	var dist := dir.length()
	if dist < 1.0:
		dir = Vector2.RIGHT
		dist = 1.0
	else:
		dir /= dist
	var stub_len := clampf(dist * 0.22, 10.0, 28.0)
	var tip := pond_pos + dir * stub_len
	var w := minf(maxf(width, 2.0), 4.5)
	var stub_col := col if is_sel else Color(col.r, col.g, col.b, 0.85)
	# Dashed stub from pond toward module.
	var segs := 5
	for i in segs:
		if i % 2 == 1:
			continue
		var a := pond_pos.lerp(tip, float(i) / float(segs))
		var b := pond_pos.lerp(tip, float(i + 1) / float(segs))
		draw_line(a, b, stub_col, w, true)
	# Intake tick perpendicular at the pond edge.
	var perp := Vector2(-dir.y, dir.x) * maxf(5.0, w * 2.2)
	draw_line(pond_pos - perp, pond_pos + perp, stub_col, w + 0.5, true)
	draw_circle(pond_pos, maxf(2.5, w * 0.7), stub_col)
	if flowing:
		draw_circle(tip, maxf(2.0, w * 0.55), Color(stub_col.r, stub_col.g, stub_col.b, 0.9))
	draw_string(ThemeDB.fallback_font, tip + Vector2(4, -3), "intake",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10,
			Color(stub_col.r, stub_col.g, stub_col.b, 0.75))


## Culvert invert markers + barrel chord on the elevation section.
func _draw_elevation_culvert_inverts(origin: Vector2, r_px: float, r_m: float,
		datum: float, s: float, along_dir: Vector2, _cross_dir: Vector2,
		_slice_offset: float, center3: Vector3 = Vector3.ZERO) -> void:
	if model == null:
		return
	# Elev 3D owns the barrel look unless the 2D overlays are asked for.
	if soi_live_preview \
			and not elev_show_schematic_wires and not elev_show_projected_pipes:
		return
	var use_proj := _phys_camera_projection_active()
	# Inside the _draw cache window — reuse the cached visible-connections array.
	for conn in _visible_connections():
		if not (conn is Dictionary):
			continue
		var c: Dictionary = conn
		var type_id := ConduitKinds.derive_type_for_connection(c)
		if not ConduitKinds.uses_culvert_kit(type_id):
			continue
		var inv_in := float(c.get("invert_in_m", NAN))
		var inv_out := float(c.get("invert_out_m", NAN))
		if is_nan(inv_in) or is_nan(inv_out):
			continue
		var src := model.get_item(str(c.get("source_item_id", "")))
		var tgt := model.get_item(str(c.get("target_item_id", "")))
		var along0 := 0.0
		var along1 := r_m * 0.35
		if GraphSiteLayout.has_site_coords(src):
			along0 = GraphSiteLayout.site_xz(src).dot(along_dir)
		if GraphSiteLayout.has_site_coords(tgt):
			along1 = GraphSiteLayout.site_xz(tgt).dot(along_dir)
		var p0 := _elev_section_to_canvas(along_dir * along0, inv_in, origin, datum, s,
				along_dir, center3, r_px, use_proj)
		var p1 := _elev_section_to_canvas(along_dir * along1, inv_out, origin, datum, s,
				along_dir, center3, r_px, use_proj)
		var sel := str(c.get("id", "")) == selected_connection_id
		var col := Color(0.95, 0.7, 0.25, 0.95) if sel else Color(0.75, 0.55, 0.2, 0.7)
		draw_line(p0, p1, col, _elev_stroke_px(2.5))
		var mark_r := minf(maxf(4.0, 4.5 * _zoom), 10.0)
		draw_circle(p0, mark_r, col)
		draw_circle(p1, mark_r, col)
		var q := float(c.get("live_q_lps", 0.0))
		if q > 0.01:
			var mid := (p0 + p1) * 0.5
			draw_string(ThemeDB.fallback_font, mid + Vector2(4, -4),
					"%.1f L/s" % q, HORIZONTAL_ALIGNMENT_LEFT, -1, 10,
					Color(0.95, 0.85, 0.45, 0.9))
			_draw_elev_outlet_discharge(p0, p1, q)


func _draw_elev_outlet_discharge(p0: Vector2, p1: Vector2, q_lps: float) -> void:
	var dir := p1 - p0
	if dir.length_squared() < 1.0:
		dir = Vector2(12.0, 8.0)
	else:
		dir = dir.normalized()
	# Gravity bias on the jet.
	var jet := dir * (18.0 + clampf(q_lps * 2.0, 0.0, 24.0)) + Vector2(0.0, 10.0)
	var tip := p1 + jet
	var col := Color(0.45, 0.85, 1.0, 0.9)
	draw_line(p1, tip, col, _elev_stroke_px(2.8), true)
	# Splash ticks at tip.
	var n := Vector2(-jet.y, jet.x).normalized() * 6.0
	draw_line(tip - n, tip + n, col, _elev_stroke_px(1.6), true)
	draw_circle(tip, 3.5, Color(col.r, col.g, col.b, 0.75))
	draw_string(ThemeDB.fallback_font, tip + Vector2(6, 4), "outlet",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(col.r, col.g, col.b, 0.8))


# ---------------------------------------------------------------------------
# Metro Style Routing
# ---------------------------------------------------------------------------

## The metro track: rectilinear legs with 45° chamfers at the corners.
func _metro_polyline(pts: Array, tangents: Array, conn: Dictionary) -> PackedVector2Array:
	# Metro path consists of rectilinear segments and 45-degree chamfers.
	var draw_pts := PackedVector2Array()
	var src_p := pts[0] as Vector2
	var tgt_p := pts[-1] as Vector2
	
	if pts.size() == 2:
		# Auto-route honoring the actual port sides (tangents), so a metro track
		# exits/enters along the port stub instead of always assuming top/bottom
		# ports. src tangent points outward from the source port; tgt tangent is
		# the incoming travel direction at the target port.
		var src_t := Vector2(0.0, 1.0)
		var tgt_t_out := Vector2(0.0, 1.0)
		if tangents.size() > 0:
			src_t = tangents[0] as Vector2
		if tangents.size() > 1:
			tgt_t_out = tangents[1] as Vector2
		var src_horiz := absf(src_t.x) >= absf(src_t.y)
		var tgt_horiz := absf(tgt_t_out.x) >= absf(tgt_t_out.y)
		var mid_x := (src_p.x + tgt_p.x) * 0.5
		var mid_y := (src_p.y + tgt_p.y) * 0.5
		draw_pts.append(src_p)
		if src_horiz and tgt_horiz:
			# Both ports face sideways: Z with the cross-leg vertical at mid_x.
			draw_pts.append(Vector2(mid_x, src_p.y))
			draw_pts.append(Vector2(mid_x, tgt_p.y))
		elif not src_horiz and not tgt_horiz:
			# Both ports face up/down: Z with the cross-leg horizontal at mid_y.
			draw_pts.append(Vector2(src_p.x, mid_y))
			draw_pts.append(Vector2(tgt_p.x, mid_y))
		elif src_horiz:
			# L-route: horizontal stub out, then drop vertically into the target.
			draw_pts.append(Vector2(tgt_p.x, src_p.y))
		else:
			# L-route: vertical stub out, then across horizontally into the target.
			draw_pts.append(Vector2(src_p.x, tgt_p.y))
		draw_pts.append(tgt_p)
	else:
		for p in pts:
			draw_pts.append(p as Vector2)
	
	# Apply 45-degree corner break (chamfering) using corner radius
	var r := float(conn.get("_draw_corner_px",
			float(conn.get("corner_radius", 28.0)) * _zoom))
	var final_pts := PackedVector2Array()
	if draw_pts.size() >= 2:
		final_pts.append(draw_pts[0])
		for i in range(1, draw_pts.size() - 1):
			var prev := draw_pts[i-1]
			var cur := draw_pts[i]
			var nxt := draw_pts[i+1]
			var v1 := prev - cur
			var v2 := nxt - cur
			var len1 := v1.length()
			var len2 := v2.length()
			if len1 > 0.001 and len2 > 0.001:
				var limit := minf(len1 * 0.5, len2 * 0.5)
				var d := minf(r, limit)
				if d > 0.001:
					var c1 := cur + v1.normalized() * d
					var c2 := cur + v2.normalized() * d
					final_pts.append(c1)
					final_pts.append(c2)
				else:
					final_pts.append(cur)
			else:
				final_pts.append(cur)
		final_pts.append(draw_pts[-1])
	else:
		final_pts = draw_pts
	return final_pts


func _draw_wire_metro_path(pts: Array, tangents: Array, col: Color, width: float, flowing: bool, rate: float, reverse: bool, conn: Dictionary) -> void:
	var final_pts := _metro_polyline(pts, tangents, conn)
	# Draw the thick track
	var track_col := Color(col.r, col.g, col.b, 0.8)
	var base_w := 15.0 * _zoom
	var c_thick = float(conn.get("thickness_override", 0.0))
	if c_thick > 0.1:
		base_w = c_thick * _zoom
	var track_w := base_w
	
	# Apply Sankey scaling if configured
	if bool(conn.get("sankey_scale", true)):
		# Scale width based on flow rate, assuming `base_w` is a base/default
		var sankey_factor := clampf(rate / 500.0, 0.5, 4.0)
		track_w = base_w * sankey_factor

	# Draw segments
	for i in range(final_pts.size() - 1):
		var p1 := final_pts[i]
		var p2 := final_pts[i+1]
		draw_line(p1, p2, track_col, track_w)
		draw_circle(p2, track_w * 0.5, track_col)
	
	if final_pts.size() > 0:
		draw_circle(final_pts[0], track_w * 0.5, track_col)
	
	# Flow animation
	if flowing:
		var c2 := Color(1.0, 1.0, 1.0, 0.6)
		_draw_polyline_chase(final_pts, c2, maxf(2.0, track_w * 0.3), rate, reverse)
	
	# Draw stations (waypoints)
	if pts.size() > 2:
		for i in range(1, pts.size() - 1):
			var wp := pts[i] as Vector2
			draw_circle(wp, track_w * 0.8, Color.WHITE)
			draw_circle(wp, track_w * 0.5, track_col)


# ---------------------------------------------------------------------------
# Coordinate helpers
# ---------------------------------------------------------------------------

func _disc_origin_screen() -> Vector2:
	# Elevation: the disc sits where the SoI centre actually projects through the
	# metre anchors (GraphElevFrame). It used to be pinned to the canvas centre
	# while the 3D section and every overlay followed the anchors, so any pan or
	# cursor zoom slid the sphere out of its own circle.
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		return get_elev_frame()["soi_px"] as Vector2
	return size * 0.5 + _pan


## The Elevation frame (see GraphElevFrame) for the current camera — one source
## of truth for the disc mask, its label, the reveal fade, the preview container
## and the section camera.
func get_elev_frame() -> Dictionary:
	_ensure_elev_anchor()
	var r_m := 150.0
	var soi_svc := _cached_autoload("/root/SoiService")
	if soi_svc != null and soi_svc.has_method("radius_m"):
		r_m = float(soi_svc.call("radius_m"))
	return GraphElevFrame.make(size, GraphSiteLayout.px_per_m(_zoom),
			_elev_anchor_along_m, get_elev_anchor_elev_m(), _elev_exaggeration_draw(),
			_elevation_datum_m(), r_m, elevation_section_offset_m)


func _is_physical_view() -> bool:
	return view_mode == GraphSiteLayout.VIEW_SITE \
			or view_mode == GraphSiteLayout.VIEW_ELEVATION


func _item_screen_tl(item: Dictionary, center: Vector2) -> Vector2:
	if _v3_on() and _v3.has(str(item.get("id", ""))):
		return _v3_rect(item, center).position
	if _is_physical_view() and GraphSiteLayout.has_site_coords(item):
		var proj: Variant = _phys_project_item_center(item)
		if proj is Vector2:
			return (proj as Vector2) - _item_screen_size(item) * 0.5
	if view_mode == GraphSiteLayout.VIEW_SITE and GraphSiteLayout.has_site_coords(item):
		var c := GraphSiteLayout.site_item_center_screen(
				item, _disc_origin_screen(), _zoom)
		return c - _item_screen_size(item) * 0.5
	if view_mode == GraphSiteLayout.VIEW_ELEVATION and GraphSiteLayout.has_site_coords(item):
		return _elevation_item_screen_tl(item)
	if view_mode != GraphSiteLayout.VIEW_FREEFORM and not GraphSiteLayout.has_site_coords(item):
		# Unplaced items sit in the tray (handled by _unplaced_tray_rect).
		var idx := _unplaced_index(item)
		if idx >= 0:
			return _unplaced_slot_tl(idx)
	return center + _pan + Vector2(float(item.get("x", 0.0)),
		float(item.get("y", 0.0))) * _zoom


func _item_screen_size(item: Dictionary) -> Vector2:
	if _v3_on() and _v3.has(str(item.get("id", ""))):
		return _v3_rect(item, size * 0.5).size
	if view_mode == GraphSiteLayout.VIEW_SITE and GraphSiteLayout.has_site_coords(item):
		# Magnifiers are circular — square pad from the longer footprint axis.
		var raw := GraphSiteLayout.site_item_screen_size(item, _zoom)
		var side := maxf(raw.x, raw.y)
		return Vector2(side, side)
	if view_mode == GraphSiteLayout.VIEW_ELEVATION and GraphSiteLayout.has_site_coords(item):
		var fp := GraphSiteLayout.physical_footprint_m(item)
		var s := GraphSiteLayout.px_per_m(_zoom)
		# Floor keeps chips grabbable; cap avoids megapixel chrome at deep zoom.
		return Vector2(
			clampf(maxf(fp.x, fp.y) * s, ELEV_CHIP_MIN_PX, ELEV_CHIP_MAX_PX),
			clampf(maxf(fp.y, 1.0) * s * 0.35, ELEV_CHIP_MIN_H_PX, ELEV_CHIP_MAX_PX * 0.55))
	if view_mode != GraphSiteLayout.VIEW_FREEFORM and not GraphSiteLayout.has_site_coords(item):
		# Tray is screen-space UI — never scale with graph zoom.
		return Vector2(72.0, 36.0)
	return Vector2(float(item.get("width", 120.0)),
		float(item.get("height", 90.0))) * _zoom


## Hit/pick rect — physical views enlarge tiny footprints for usability.
func _item_hit_rect(item: Dictionary) -> Rect2:
	var center := size * 0.5
	# Elev chips-off: compact pad (must run before the generic phys-projection
	# path, which uses inflated chip floors and steals picks from the terrain).
	if view_mode == GraphSiteLayout.VIEW_ELEVATION and not elev_show_chips \
			and GraphSiteLayout.has_site_coords(item):
		var pad := _elev_port_pad_rect(item, Vector2.ZERO, Vector2.ZERO)
		var hit_sz := Vector2(
			maxf(pad.size.x, ELEV_HIT_MIN_PX),
			maxf(pad.size.y, ELEV_HIT_MIN_PX * 0.6))
		return Rect2(pad.get_center() - hit_sz * 0.5, hit_sz)
	if _is_physical_view() and GraphSiteLayout.has_site_coords(item):
		var proj: Variant = _phys_project_item_center(item)
		if proj is Vector2:
			var draw_sz := _item_screen_size(item)
			var hit_sz := Vector2(
				maxf(draw_sz.x, GraphSiteLayout.MIN_SITE_HIT_PX),
				maxf(draw_sz.y, GraphSiteLayout.MIN_SITE_HIT_PX * 0.55))
			return Rect2((proj as Vector2) - hit_sz * 0.5, hit_sz)
	if view_mode == GraphSiteLayout.VIEW_SITE and GraphSiteLayout.has_site_coords(item):
		# Square magnifier hit pad (matches _item_screen_size).
		var c_site := GraphSiteLayout.site_item_center_screen(
				item, _disc_origin_screen(), _zoom)
		var hit_sz := _item_screen_size(item)
		hit_sz = Vector2(
			maxf(hit_sz.x, GraphSiteLayout.MIN_SITE_HIT_PX),
			maxf(hit_sz.y, GraphSiteLayout.MIN_SITE_HIT_PX))
		return Rect2(c_site - hit_sz * 0.5, hit_sz)
	if view_mode == GraphSiteLayout.VIEW_ELEVATION and GraphSiteLayout.has_site_coords(item):
		var tl := _elevation_item_screen_tl(item)
		var draw_sz := _item_screen_size(item)
		var hit_sz := Vector2(
			maxf(draw_sz.x, GraphSiteLayout.MIN_SITE_HIT_PX),
			maxf(draw_sz.y, GraphSiteLayout.MIN_SITE_HIT_PX * 0.55))
		var c := tl + draw_sz * 0.5
		return Rect2(c - hit_sz * 0.5, hit_sz)
	var tl2 := _item_screen_tl(item, center)
	var sz2 := _item_screen_size(item)
	return Rect2(tl2, sz2)


func _elevation_item_screen_tl(item: Dictionary) -> Vector2:
	_ensure_elev_anchor()
	var s := GraphSiteLayout.px_per_m(_zoom)
	var site := GraphSiteLayout.site_xz(item)
	var along_dir := Vector2(cos(elevation_heading_rad), sin(elevation_heading_rad))
	var elev_m := _elevation_m_for_item(item)
	var datum := _elevation_datum_m()
	var origin := _disc_origin_screen()
	var r_px := _soi_radius_m() * s
	var center3 := Vector3(0.0, datum, 0.0)
	var soi := _cached_autoload("/root/SoiService")
	if soi != null and soi.has_method("world_center"):
		center3 = soi.call("world_center") as Vector3
	var use_proj := _phys_camera_projection_active()
	var c := _elev_section_to_canvas(site, elev_m, origin, datum, s, along_dir,
			center3, r_px, use_proj)
	var sz := _item_screen_size(item)
	return c - sz * 0.5


func _elevation_datum_m() -> float:
	var soi := _cached_autoload("/root/SoiService")
	if soi != null and soi.has_method("world_center"):
		return float((soi.call("world_center") as Vector3).y)
	return 0.0


func _elevation_m_for_item(item: Dictionary) -> float:
	if item.has("elevation_m"):
		return float(item.get("elevation_m", 0.0))
	# Fall back to SoI center Y until refreshed by the view.
	return _elevation_datum_m()


func _unplaced_items() -> Array:
	var out: Array = []
	if not _is_physical_view() or model == null:
		return out
	for item: Dictionary in _visible_items():
		if not GraphSiteLayout.has_site_coords(item):
			out.append(item)
	return out


func _unplaced_index(item: Dictionary) -> int:
	var iid := str(item.get("id", ""))
	var list := _unplaced_items()
	for i in list.size():
		if str((list[i] as Dictionary).get("id", "")) == iid:
			return i
	return -1


func _unplaced_tray_rect() -> Rect2:
	var h := 48.0
	return Rect2(8.0, size.y - h - 8.0, maxf(size.x - 16.0, 40.0), h)


func _unplaced_slot_tl(idx: int) -> Vector2:
	var tray := _unplaced_tray_rect()
	return Vector2(tray.position.x + 8.0 + float(idx) * 80.0, tray.position.y + 6.0)


func _draw_unplaced_tray() -> void:
	if not _is_physical_view():
		return
	var list := _unplaced_items()
	var tray := _unplaced_tray_rect()
	draw_rect(tray, Color(0.06, 0.09, 0.16, 0.92), true)
	draw_rect(tray, Color(0.25, 0.55, 0.85, 0.55), false, 1.5)
	var fnt := ThemeDB.fallback_font
	var label := I18n.f("Unplaced ({list}) — drop onto SoI disc (wires show once placed)", {"list": "%d" % list.size()}) \
		if list.size() > 0 else "Unplaced (0)"
	draw_string(fnt, tray.position + Vector2(10.0, -4.0), I18n.t(label),
			HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.7, 0.85, 1.0, 0.85))
	# Soft glow on the SoI disc when items wait to be placed.
	if list.size() > 0:
		var disc := get_soi_disc_layout()
		var origin: Vector2 = disc.get("origin", Vector2.ZERO)
		var r_px: float = float(disc.get("radius_px", 0.0))
		if r_px > 8.0:
			draw_arc(origin, r_px, 0.0, TAU, 64,
					Color(0.3, 0.7, 1.0, 0.28), 2.0, true)
		# Empty-site onboarding: nothing placed yet — say what this view is
		# for, centered on the disc where the eye lands first.
		var placed := 0
		for item: Dictionary in _visible_items():
			if GraphSiteLayout.has_site_coords(item):
				placed += 1
		if placed == 0:
			var hint1 := "Nothing is placed on the site yet"
			var hint2 := "Drag a chip from the tray below onto the disc — its position maps to the 3D world"
			var f2 := ThemeDB.fallback_font
			var w1 := f2.get_string_size(hint1, HORIZONTAL_ALIGNMENT_CENTER, -1, 15).x
			var w2 := f2.get_string_size(hint2, HORIZONTAL_ALIGNMENT_CENTER, -1, 12).x
			draw_string(f2, origin + Vector2(-w1 * 0.5, -6.0), I18n.t(hint1),
					HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.85, 0.93, 1.0, 0.9))
			draw_string(f2, origin + Vector2(-w2 * 0.5, 16.0), I18n.t(hint2),
					HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.6, 0.78, 0.95, 0.75))


## Graph-space disc matching `_draw_soi_background` (origin + radius_px). Every
## consumer (canvas holes, ring, reveal fade, the preview's container + mask)
## reads THIS, so they cannot disagree. In Elevation the radius is the cut
## sphere's silhouette (a cap smaller than R once the slice passes the centre
## away from the camera) and `chord_px` is the cut circle on the slice plane.
func get_soi_disc_layout() -> Dictionary:
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		var f := get_elev_frame()
		return {
			"origin": f["soi_px"] as Vector2,
			"radius_px": GraphElevFrame.sil_px(f),
			"chord_px": GraphElevFrame.chord_px(f),
			"radius_m": float(f["r_m"]),
		}
	var soi_svc := _cached_autoload("/root/SoiService")
	var r_m := 150.0
	if soi_svc != null and soi_svc.has_method("radius_m"):
		r_m = float(soi_svc.call("radius_m"))
	var r_px := r_m * GraphSiteLayout.SOI_PX_PER_M * _zoom
	return {
		"origin": size * 0.5 + _pan,
		"radius_px": r_px,
		"radius_m": r_m,
	}


## Site Plan magnifier: transparent circular ring over the 3D twin.
func _draw_site_magnifier(item: Dictionary, rect: Rect2, is_sel: bool) -> void:
	var itype := str(item.get("type", ""))
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var iid := str(item.get("id", ""))
	var is_hover := iid == _site_hover_item_id and not iid.is_empty()
	var is_drag := _item_dragging and (
			iid == _item_drag_id or _item_drag_ids.has(iid))
	var border := NODE_BORDER_COLORS.get(itype, C_BORDER) as Color
	if is_sel or is_drag:
		border = C_SELECTED_BORDER
	elif not str(specs.get("osm_tag", "")).is_empty():
		if itype == "catchment":
			if str(specs.get("catchment_kind", "")) == "watershed":
				border = Color(0.25, 0.82, 0.72, 1.0)
			else:
				border = Color(1.0, 0.72, 0.18, 1.0)
		elif itype == "plant":
			border = Color(0.35, 0.85, 0.42, 1.0)
	var c := rect.get_center()
	# Show models: the placed mesh is the node. Keep a name and a selection
	# halo, not the ring that reads as a card.
	if _model_stands_in(item, specs):
		if is_sel or is_hover or is_drag:
			var side_m := maxf(minf(rect.size.x, rect.size.y), GraphSiteLayout.MIN_SITE_HIT_PX)
			draw_arc(c, maxf(side_m * 0.5, 0.5) + 3.0, 0.0, TAU, 32,
				Color(border.r, border.g, border.b, 0.7), maxf(1.25, 1.6 * _zoom), true)
		if site_show_chips or is_sel or is_drag:
			_draw_site_plan_chip_label(rect, _site_plan_chip_title(item, specs, itype), is_sel or is_drag)
		return
	# True footprint / OSM poly under the ring (ground truth, not opaque chrome).
	_draw_true_footprint_outline(item, c, border)
	_draw_osm_site_poly(item, c, border, is_sel)
	var side := maxf(minf(rect.size.x, rect.size.y), GraphSiteLayout.MIN_SITE_HIT_PX)
	var r := maxf(side * 0.5, 0.5)
	# Keep the open aperture large — thin stroke so the 3D twin reads through.
	var stroke := clampf(r * 0.08, 1.25, maxf(1.75, 2.25 * _zoom))
	if is_sel or is_drag:
		stroke = maxf(stroke, 2.0)
	# Soft outer halo for hover / selection / drag feedback.
	if is_sel or is_hover or is_drag:
		var halo_a := 0.40 if (is_sel or is_drag) else 0.26
		var halo_r := r + stroke * 2.0
		draw_arc(c, halo_r, 0.0, TAU, 40,
				Color(border.r, border.g, border.b, halo_a), maxf(1.25, stroke * 0.9), true)
	# No opaque fill — aperture stays clear for the SoI 3D model.
	draw_arc(c, r, 0.0, TAU, 40, border, stroke, true)
	# Inner lip only when the ring is large enough to keep a clear center.
	if r >= 18.0:
		var inner_r := maxf(r - stroke * 1.4, r * 0.82)
		draw_arc(c, inner_r, 0.0, TAU, 36,
				Color(border.r, border.g, border.b, 0.30 if is_sel else 0.18),
				maxf(0.9, stroke * 0.4), true)
	# Labels: toggle + selected/drag, or large enough to not plug the aperture.
	if (site_show_chips and r >= 22.0) or is_sel or is_drag:
		var title := _site_plan_chip_title(item, specs, itype)
		_draw_site_plan_chip_label(rect, title, is_sel or is_drag)


func _draw_site_plan_chip(item: Dictionary, rect: Rect2, is_sel: bool) -> void:
	if view_mode == GraphSiteLayout.VIEW_ELEVATION and not elev_show_chips:
		return
	var itype := str(item.get("type", ""))
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var border := NODE_BORDER_COLORS.get(itype, C_BORDER) as Color
	if is_sel:
		border = C_SELECTED_BORDER
	if _model_stands_in(item, specs):
		if is_sel:
			draw_rect(rect, Color(border.r, border.g, border.b, 0.85), false, minf(1.5, ELEV_STROKE_MAX_PX))
		_draw_site_plan_chip_label(rect, _site_plan_chip_title(item, specs, itype), is_sel)
		return
	# OSM imports: amber roof / green field highlight matching world outlines.
	# Watershed hillside catchments use teal so they read apart from roof rain.
	if not str(specs.get("osm_tag", "")).is_empty():
		if itype == "catchment":
			if str(specs.get("catchment_kind", "")) == "watershed":
				border = Color(0.25, 0.82, 0.72, 1.0) if not is_sel else C_SELECTED_BORDER
			else:
				border = Color(1.0, 0.72, 0.18, 1.0) if not is_sel else C_SELECTED_BORDER
		elif itype == "plant":
			border = Color(0.35, 0.85, 0.42, 1.0) if not is_sel else C_SELECTED_BORDER
	# Physical-subject (has model_id): transparent chrome so the SoI 3D model shows.
	var see_through := not str(specs.get("model_id", "")).is_empty() \
			and GraphSiteLayout.has_site_coords(item)
	var fill := Color(0.09, 0.14, 0.22, 0.92)
	if see_through:
		fill = Color(0.09, 0.14, 0.22, 0.08 if is_sel else 0.0)
	var min_side := minf(rect.size.x, rect.size.y)
	# Stroke scales with footprint so a 2 px panel isn't buried under a 4 px border.
	var stroke := clampf(min_side * 0.12, 0.75, maxf(1.25, 2.0 * _zoom))
	if view_mode == GraphSiteLayout.VIEW_ELEVATION:
		stroke = minf(stroke, ELEV_STROKE_MAX_PX)
	var c := rect.get_center()
	# True physical outline (1 px) when chip is scaled up beyond footprint.
	_draw_true_footprint_outline(item, c, border)
	# OSM polygon is a plan footprint — never draw it in Elevation (confusing
	# floating outline). Site plan keeps the true poly chip.
	if view_mode != GraphSiteLayout.VIEW_ELEVATION \
			and _draw_osm_site_poly(item, c, border, is_sel):
		var title_osm := _site_plan_chip_title(item, specs, itype)
		_draw_site_plan_chip_label(rect, title_osm, is_sel)
		return
	# Locator ring when the true footprint is smaller than the pick pad — shows
	# where to click without inflating the filled area away from the map.
	if GraphSiteLayout.has_site_coords(item) and min_side < GraphSiteLayout.MIN_SITE_HIT_PX * 0.85:
		var loc_r := GraphSiteLayout.MIN_SITE_HIT_PX * 0.5
		var loc_a := 0.55 if is_sel else 0.28
		draw_arc(c, loc_r, 0.0, TAU, 28,
				Color(border.r, border.g, border.b, loc_a), 1.0, true)
	if GraphSiteLayout.uses_circular_plan_chip(item, view_mode):
		var r := maxf(min_side * 0.5, 0.5)
		if fill.a > 0.01:
			draw_circle(c, r, fill)
		draw_arc(c, r, 0.0, TAU, 32, border, stroke, true)
	else:
		if fill.a > 0.01:
			draw_rect(rect, fill, true)
		draw_rect(rect, border, false, stroke)
		# Solar-array packs: light module grid so the footprint reads as panels.
		if not see_through and GraphSolarArrays.is_solar_array(item) \
				and rect.size.x >= 10.0 and rect.size.y >= 8.0:
			_draw_site_array_grid(rect, specs, border, item)
	var title := _site_plan_chip_title(item, specs, itype)
	_draw_site_plan_chip_label(rect, title, is_sel)


## Translucent outline at physical size when map_display_scale / min chip inflate.
func _draw_true_footprint_outline(item: Dictionary, center: Vector2, border: Color) -> void:
	if not GraphSiteLayout.has_site_coords(item):
		return
	var true_sz := GraphSiteLayout.true_footprint_screen_size(item, _zoom)
	var chip_sz := GraphSiteLayout.site_item_screen_size(item, _zoom)
	if true_sz.x >= chip_sz.x * 0.92 and true_sz.y >= chip_sz.y * 0.92:
		return
	var true_rect := Rect2(center - true_sz * 0.5, true_sz)
	var col := Color(border.r, border.g, border.b, 0.45 if true_sz.x >= 4.0 else 0.3)
	if GraphSiteLayout.uses_circular_plan_chip(item, view_mode):
		var r := maxf(minf(true_sz.x, true_sz.y) * 0.5, 0.5)
		draw_arc(center, r, 0.0, TAU, 28, col, 1.0, true)
	else:
		draw_rect(true_rect, col, false, 1.0)


## Draw OSM polygon (site-relative metres) as outline chip; returns true if drawn.
func _draw_osm_site_poly(item: Dictionary, center: Vector2, border: Color, is_sel: bool) -> bool:
	var specs: Dictionary = item.get("specs", {}) as Dictionary
	var poly_v: Variant = specs.get("osm_poly_site", null)
	if not (poly_v is PackedVector2Array) and not (poly_v is Array):
		return false
	var pts := PackedVector2Array()
	if poly_v is PackedVector2Array:
		pts = poly_v as PackedVector2Array
	else:
		for p in poly_v as Array:
			if p is Vector2:
				pts.append(p as Vector2)
			elif p is Array and (p as Array).size() >= 2:
				pts.append(Vector2(float((p as Array)[0]), float((p as Array)[1])))
	if pts.size() < 3:
		return false
	var s := GraphSiteLayout.px_per_m(_zoom)
	var screen := PackedVector2Array()
	screen.resize(pts.size())
	for i in pts.size():
		screen[i] = center + pts[i] * s
	var fill := Color(border.r, border.g, border.b, 0.22 if is_sel else 0.14)
	draw_colored_polygon(screen, fill)
	for i in screen.size():
		var a := screen[i]
		var b := screen[(i + 1) % screen.size()]
		draw_line(a, b, border, 1.5 if is_sel else 1.0, true)
	return true


## Title inside (or floating beside) a site-plan footprint — sized from the chip
## metres×zoom; no fixed screen-px floor that fights the map when zooming.
func _draw_site_plan_chip_label(rect: Rect2, title: String, is_sel: bool) -> void:
	if title.is_empty():
		return
	var fnt := ThemeDB.fallback_font
	var min_side := minf(rect.size.x, rect.size.y)
	var c := rect.get_center()
	# Design ~11 graph-px × zoom, capped so it stays inside the footprint.
	var ideal := minf(11.0 * _zoom, min_side * 0.30)
	ideal = minf(ideal, rect.size.x * 0.14)
	var fsize := clampi(int(round(ideal)), 1, 36)
	var pad := maxf(1.0, 3.0 * _zoom)
	if fsize >= 5 and rect.size.x >= float(fsize) * 2.5:
		var shown := GraphNodeLabel.ellipsis(fnt, title, maxf(rect.size.x - pad * 2.0, 4.0), fsize)
		var ts := fnt.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize)
		# Centered in the chip so it stays locked when zooming.
		draw_string(fnt, Vector2(c.x - ts.x * 0.5, c.y + float(fsize) * 0.35),
				I18n.t(shown), HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.9, 0.95, 1.0, 0.95))
		return
	# Too small to fit inside — selected only: callout scaled with zoom.
	if not is_sel:
		return
	var call_ideal := maxf(8.0 * _zoom, ideal * 1.4)
	if call_ideal < 5.0:
		return
	var call_fs := clampi(int(round(call_ideal)), 5, 14)
	var z := maxf(_zoom, 0.05)
	var call_off := Vector2(
		maxf(rect.size.x * 0.5, 6.0 * z) + 4.0 * z,
		-6.0 * z)
	draw_string(fnt, c + call_off, I18n.t(title),
			HORIZONTAL_ALIGNMENT_LEFT, -1, call_fs, Color(0.95, 0.98, 1.0, 0.95))


func _site_plan_chip_title(item: Dictionary, specs: Dictionary, itype: String) -> String:
	if itype == "compound" and str(specs.get("compound_kind", "")) in ["array", "pv_design"]:
		var n := int(specs.get("array_panel_units", specs.get("panel_count", specs.get("child_count", 0))))
		if n > 0:
			return I18n.f("Array · {value}", {"value": "%d" % n})
		return "Solar Array"
	return str(specs.get("name", itype.capitalize()))


func _draw_site_array_grid(rect: Rect2, specs: Dictionary, accent: Color, item: Dictionary = {}) -> void:
	var pad := maxf(1.0, minf(rect.size.x, rect.size.y) * 0.06)
	draw_array_cells(rect.grow(-pad), specs, item, accent, false)


## The panels of a solar array as they sit on the rack (its `array_cells`),
## fitted into `zone` with their aspect kept: each cell tinted by what its
## panel makes right now, edged in its string's colour, the shared + / − bus
## under the grid. Used by the array card's picture and the Site Plan chip.
## Returns the fitted grid rect (empty when nothing was drawn).
func draw_array_cells(zone: Rect2, specs: Dictionary, item: Dictionary, accent: Color,
		bus: bool = true) -> Rect2:
	var cells: Dictionary = specs.get("array_cells", {}) if specs.get("array_cells") is Dictionary else {}
	if cells.is_empty():
		cells = GraphSolarArrays.cells_for_specs(specs)
	var bus_h := maxf(4.0, 5.0 * _zoom) if bus else 0.0
	var area := Rect2(zone.position, zone.size - Vector2(0.0, bus_h))
	var w_m := float(cells.get("w_m", 0.0))
	var h_m := float(cells.get("h_m", 0.0))
	if w_m <= 0.0 or h_m <= 0.0 or area.size.x <= 1.0 or area.size.y <= 1.0:
		return Rect2()
	# The cells straight off the snapshot (no per-cell dicts: this runs for
	# every array card on every redraw); fills one rect each, every string's
	# outlines batched into ONE multiline draw.
	var sc := minf(area.size.x / w_m, area.size.y / h_m)
	var origin := area.position + (area.size - Vector2(w_m, h_m) * sc) * 0.5
	var info := _array_info(item)
	var frac_of: Dictionary = info.get("frac_by_idx", {}) as Dictionary
	var whole := float(info.get("frac", -1.0))
	var list: Array = cells.get("cells", []) as Array
	var dense := list.size() > 400
	var edge_w := maxf(0.6, minf(1.4, 0.9 * _zoom))
	var base := Color(0.05, 0.14, 0.27, 0.96)
	var lit := Color(0.20, 0.52, 0.92, 0.98)
	var unknown := Color(0.08, 0.22, 0.40, 0.96)
	var edges: Dictionary = {}   # string -> PackedVector2Array of segment pairs
	var lines := PackedVector2Array()
	for c in list:
		var a: Array = c
		var r := Rect2(origin + Vector2(float(a[0]), float(a[1])) * sc, Vector2(float(a[2]), float(a[3])) * sc)
		if r.size.x < 0.6 or r.size.y < 0.6:
			continue
		var frac := float(frac_of.get(int(a[4]), whole))
		draw_rect(r, base.lerp(lit, sqrt(frac)) if frac >= 0.0 else unknown, true)
		if dense or r.size.x < 6.0 or r.size.y < 6.0:
			continue
		# A module's cell lines only once the cell is big enough that they
		# cannot be read as more modules.
		if r.size.x >= 40.0 and r.size.y >= 40.0:
			for k in range(1, 3):
				var x := r.position.x + r.size.x * float(k) / 3.0
				lines.append(Vector2(x, r.position.y + 1.0))
				lines.append(Vector2(x, r.end.y - 1.0))
			var y := r.position.y + r.size.y * 0.5
			lines.append(Vector2(r.position.x + 1.0, y))
			lines.append(Vector2(r.end.x - 1.0, y))
		var si := int(a[5])
		if not edges.has(si):
			edges[si] = PackedVector2Array()
		var e: PackedVector2Array = edges[si]
		var p0 := r.position
		var p1 := Vector2(r.end.x, r.position.y)
		var p2 := r.end
		var p3 := Vector2(r.position.x, r.end.y)
		e.append_array([p0, p1, p1, p2, p2, p3, p3, p0])
		edges[si] = e
	if not lines.is_empty():
		draw_multiline(lines, Color(0.62, 0.82, 0.98, 0.10), 1.0)
	for si2 in edges:
		var sc2 := GraphSolarArrays.string_color(int(si2))
		draw_multiline(edges[si2] as PackedVector2Array, Color(sc2.r, sc2.g, sc2.b, 0.75), edge_w)
	var fit := {"grid": Rect2(origin, Vector2(w_m, h_m) * sc)}
	var grid: Rect2 = fit["grid"]
	if bus:
		var bus_y := grid.end.y + bus_h * 0.6
		draw_line(Vector2(grid.position.x + 2.0, bus_y), Vector2(grid.end.x - 2.0, bus_y),
			Color(accent.r, accent.g, accent.b, 0.55), maxf(1.5, 2.0 * _zoom))
	return grid


## A solar array's panels by layout index, and what fraction of its peak the
## array makes when its panels carry no live reading (a hollow array).
## Cached per draw.
func _array_info(item: Dictionary) -> Dictionary:
	var iid := str(item.get("id", ""))
	if iid.is_empty() or model == null:
		return {}
	if _draw_cache_active and _array_draw_cache.has(iid):
		return _array_draw_cache[iid]
	var by_idx := {}
	if GraphSolarArrays.is_materialized(item):
		for it in model.get_items_in_scope(str(item.get("child_scope_id", ""))):
			var d: Dictionary = it
			if str(d.get("type", "")) != "panel":
				continue
			var sp: Dictionary = d.get("specs", {}) as Dictionary
			var members: Array = sp.get("proxy_panels", []) as Array
			if members.is_empty():
				members = [int(sp.get("array_panel", sp.get("pvlab_panel", -1)))]
			for m in members:
				by_idx[int(m)] = d
	var frac_by_idx := {}
	for ix in by_idx:
		var cs: Dictionary = (by_idx[ix] as Dictionary).get("specs", {}) as Dictionary
		if GraphSolarArrays.panel_off(cs):
			frac_by_idx[ix] = 0.0
		elif cs.has("current_output_kw"):
			frac_by_idx[ix] = clampf(float(cs.get("current_output_kw", 0.0)) * 1000.0
				/ maxf(float(cs.get("wmp", 1.0)), 1.0), 0.0, 1.0)
	var sum := GraphSolarArrays.live_summary(model, item)
	var peak := float(sum.get("peak_w", 0.0))
	var live := float(sum.get("live_w", -1.0))
	var out := {"by_idx": by_idx, "frac_by_idx": frac_by_idx, "frac": clampf(live / peak, 0.0, 1.0) if live >= 0.0 and peak > 0.0 else -1.0,
		"live_w": live, "peak_w": peak, "count": int(sum.get("count", 0))}
	if _draw_cache_active:
		_array_draw_cache[iid] = out
	return out


func _type_title(itype: String, specs: Dictionary) -> String:
	match itype:
		"panel":        return "SOLAR ARRAY"
		"wind":         return "WIND TURBINE"
		"hydro":        return "HYDRO TURBINE"
		"battery":      return "BATTERY"
		"smartbattery": return "SMART BATTERY"
		"controller":   return "CONTROLLER"
		"appliance", "acload": return "LOAD"
		"shelly4pm":    return "SHELLY PRO 4PM"
		"spiderbox":    return "SPIDERBOX"
		"structure":    return "STRUCTURE"
		"breaker_panel": return "BREAKER PANEL"
		"breaker":      return "BREAKER"
		"combiner":     return "COMBINER"
		"solarcombiner":return "SOLAR COMBINER"
		"acbreaker":    return "AC BREAKER"
		"acoutlet":     return "AC OUTLET"
		"processor":    return "PROCESSOR"
		"resource":     return "RESOURCE"
		"catchment":    return "CATCHMENT"
		"plant":        return "GROW BED"
		"compound":     return "COMPOUND"
	return itype.to_upper()


## Returns default width for a type.
static func default_width(itype: String) -> float:
	if NodeSizes.has(itype):
		return float(NodeSizes[itype][0])
	return float(NODE_SIZE_DEFAULT[0])


## Returns default height for a type.
static func default_height(itype: String) -> float:
	if NodeSizes.has(itype):
		return float(NodeSizes[itype][1])
	return float(NODE_SIZE_DEFAULT[1])


# Workaround: reference NODE_SIZES via a renamed alias so static funcs can use it
const NodeSizes := NODE_SIZES

func _draw_pbi_body(rect: Rect2, specs: Dictionary, _item: Dictionary) -> void:
	var kind: String = str(specs.get("resource_kind", ""))
	var is_active: bool = bool(specs.get("is_active", false))
	var pbi_val: String = str(specs.get("display_value", ""))
	var center: Vector2 = rect.position + rect.size * 0.5
	var r: float = minf(rect.size.x, rect.size.y) * 0.5
	var title := str(specs.get("name", kind.capitalize()))

	if kind == "solar" or kind == "sunlight" or kind == "thermal":
		_draw_sun_pbi_body(center, r, is_active, title, pbi_val)
		return
	if kind == "wind" or kind == "mechanical" or kind == "atmosphere" or kind == "air":
		_draw_wind_pbi_body(center, r, is_active, specs, title, pbi_val)
		return
	if kind == "water" or kind == "rain":
		_draw_rain_pbi_body(center, r, is_active, title, pbi_val)
		return

	var col := Color(0.45, 0.55, 0.5)
	if is_active:
		var glow_r = r + (10.0 * _zoom) * (0.8 + 0.2 * sin(_flow_phase * TAU * 2.0))
		draw_circle(center, glow_r, Color(col.r, col.g, col.b, 0.3))
	draw_circle(center, r, col)
	draw_arc(center, r, 0, TAU, 32, Color(1, 1, 1, 0.2), 2.0 * _zoom)
	_draw_pbi_labels(center, r * 0.85, title, pbi_val, Color.WHITE, Color(1, 1, 1, 0.9))


## Bold, oversized PBI title + value with dark outline for contrast on icons.
func _draw_pbi_labels(center: Vector2, max_w: float, title: String, value: String,
		title_col: Color, value_col: Color) -> void:
	var fnt := ThemeDB.fallback_font
	var fsize_title: int = maxi(12, int(round(max_w * 0.38 / maxf(_zoom, 0.01))))
	var fsize_val: int = maxi(10, int(round(max_w * 0.26 / maxf(_zoom, 0.01))))
	while fsize_title > 9:
		var tw := fnt.get_string_size(title, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize_title).x
		if tw <= max_w * 1.85:
			break
		fsize_title -= 1
	while fsize_val > 8 and not value.is_empty():
		var vw := fnt.get_string_size(value, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize_val).x
		if vw <= max_w * 1.95:
			break
		fsize_val -= 1
	var outline := Color(0.0, 0.0, 0.0, 0.72)
	var title_y: float = -4.0 * _zoom if value.is_empty() else -max_w * 0.22
	_draw_outlined_string(fnt, center + Vector2(0.0, title_y), title, fsize_title, title_col, outline)
	if not value.is_empty():
		_draw_outlined_string(fnt, center + Vector2(0.0, max_w * 0.32), value, fsize_val, value_col, outline)


func _draw_outlined_string(fnt: Font, center_baseline: Vector2, text: String,
		fsize: int, fill: Color, outline: Color) -> void:
	var ts := fnt.get_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize)
	var origin := center_baseline - Vector2(ts.x * 0.5, 0.0)
	# One outline pass (it was the string drawn eight times at offsets).
	var o := maxi(2, int(round(2.8 * _zoom)))
	draw_string_outline(fnt, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, o, outline)
	draw_string(fnt, origin, I18n.t(text), HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, fill)


## Weather-forecast sun: bright disc + triangular rays (pulse when active).
func _draw_sun_pbi_body(center: Vector2, outer_r: float, is_active: bool,
		title: String, pbi_val: String) -> void:
	var gold := Color(1.0, 0.82, 0.18)
	var amber := Color(1.0, 0.55, 0.08)
	var core := Color(1.0, 0.96, 0.55)
	var pulse: float = 1.0
	if is_active:
		pulse = 0.92 + 0.08 * sin(_flow_phase * TAU * 1.6)
	var halo_r: float = outer_r * (1.18 + 0.06 * pulse)
	draw_circle(center, halo_r, Color(gold.r, gold.g, gold.b, 0.18 if is_active else 0.08))
	if is_active:
		draw_circle(center, outer_r * (1.08 + 0.04 * pulse), Color(1.0, 0.9, 0.35, 0.22))
	var disc_r: float = outer_r * 0.48
	var ray_inner: float = disc_r * 1.08
	var ray_outer: float = outer_r * (0.96 + 0.04 * pulse)
	var ray_count := 12
	var half_w: float = TAU / float(ray_count) * 0.28
	var rot: float = _flow_phase * TAU * 0.04 if is_active else 0.0
	for i in ray_count:
		var a: float = rot + float(i) * TAU / float(ray_count)
		var tip := center + Vector2(cos(a), sin(a)) * ray_outer
		var b0 := center + Vector2(cos(a - half_w), sin(a - half_w)) * ray_inner
		var b1 := center + Vector2(cos(a + half_w), sin(a + half_w)) * ray_inner
		var ray_col := Color(gold.r, gold.g, gold.b, 0.95 if is_active else 0.55)
		if i % 2 == 1:
			ray_col = Color(amber.r, amber.g, amber.b, ray_col.a)
		draw_colored_polygon(PackedVector2Array([tip, b0, b1]), ray_col)
		draw_line(b0, tip, Color(1.0, 0.95, 0.6, 0.55), maxf(0.8, 1.1 * _zoom))
		draw_line(b1, tip, Color(1.0, 0.95, 0.6, 0.55), maxf(0.8, 1.1 * _zoom))
	draw_circle(center, disc_r, amber)
	draw_circle(center, disc_r * 0.88, gold)
	draw_circle(center, disc_r * 0.55, core)
	draw_arc(center, disc_r, 0.0, TAU, 48, Color(1.0, 1.0, 1.0, 0.35), maxf(1.2, 2.0 * _zoom))
	_draw_pbi_labels(center, disc_r * 0.95, title, pbi_val,
			Color(0.18, 0.08, 0.02, 1.0), Color(0.22, 0.10, 0.03, 0.95))


## Rain PBI: blue disc with droplet silhouette.
func _draw_rain_pbi_body(center: Vector2, outer_r: float, is_active: bool,
		title: String, pbi_val: String) -> void:
	var deep := Color(0.12, 0.35, 0.72)
	var mid := Color(0.22, 0.55, 0.92)
	var lite := Color(0.55, 0.82, 1.0)
	if is_active:
		var glow_r = outer_r * (1.12 + 0.05 * sin(_flow_phase * TAU * 2.0))
		draw_circle(center, glow_r, Color(mid.r, mid.g, mid.b, 0.28))
	draw_circle(center, outer_r * 0.92, deep)
	draw_circle(center, outer_r * 0.78, mid)
	var tip := center + Vector2(0.0, -outer_r * 0.42)
	var left := center + Vector2(-outer_r * 0.28, outer_r * 0.08)
	var right := center + Vector2(outer_r * 0.28, outer_r * 0.08)
	var bot := center + Vector2(0.0, outer_r * 0.38)
	draw_colored_polygon(PackedVector2Array([tip, left, bot, right]), lite)
	draw_circle(center + Vector2(0.0, outer_r * 0.12), outer_r * 0.22, lite)
	if is_active:
		for i in 3:
			var ox := (float(i) - 1.0) * outer_r * 0.22
			var ph := fposmod(_flow_phase * 1.8 + float(i) * 0.33, 1.0)
			var dy := lerpf(-outer_r * 0.15, outer_r * 0.55, ph)
			draw_line(center + Vector2(ox, dy), center + Vector2(ox, dy + 6.0 * _zoom),
					Color(1, 1, 1, 0.55), maxf(1.0, 1.5 * _zoom))
	_draw_pbi_labels(center, outer_r * 0.72, title, pbi_val, Color.WHITE, Color(0.9, 0.95, 1.0, 0.95))


## Dynamic weather cloud icon — changes with cloud_frac / rain (forecast style).
func _draw_wind_pbi_body(center: Vector2, outer_r: float, is_active: bool,
		specs: Dictionary, title: String, pbi_val: String) -> void:
	var cloud_frac := clampf(float(specs.get("cloud_frac", 0.0)), 0.0, 1.0)
	var rain_mmh := maxf(0.0, float(specs.get("rain_mmh", 0.0)))
	var wind_ms := maxf(0.0, float(specs.get("wind_ms", 0.0)))
	var wclass := int(specs.get("weather_class",
			AtmospherePbi.weather_visual_class(cloud_frac, rain_mmh)))
	var sky := Color(0.35, 0.62, 0.88)
	if wclass >= 3:
		sky = Color(0.32, 0.40, 0.52)
	elif wclass == 2:
		sky = Color(0.40, 0.55, 0.72)
	draw_circle(center, outer_r * 0.96, sky)
	if is_active:
		draw_circle(center, outer_r * (1.08 + 0.03 * sin(_flow_phase * TAU)),
				Color(sky.r, sky.g, sky.b, 0.22))
	if wclass <= 1:
		var sun_c := center + Vector2(-outer_r * 0.28, -outer_r * 0.22)
		draw_circle(sun_c, outer_r * 0.18, Color(1.0, 0.9, 0.35, 0.95))
	var puff_n := 2 + mini(3, wclass)
	var base_y := center.y + outer_r * 0.02
	var drift := sin(_flow_phase * TAU * 0.35) * outer_r * 0.04 * clampf(wind_ms / 12.0, 0.0, 1.0)
	var cloud_col := Color(0.92, 0.94, 0.97, 0.95)
	if wclass >= 3:
		cloud_col = Color(0.55, 0.58, 0.64, 0.96)
	elif wclass == 2:
		cloud_col = Color(0.78, 0.80, 0.85, 0.95)
	elif wclass == 4:
		cloud_col = Color(0.42, 0.45, 0.52, 0.97)
	var sizes: Array = [0.32, 0.26, 0.22, 0.20, 0.18]
	var offsets: Array = [-0.22, 0.05, 0.28, -0.08, 0.18]
	for i in puff_n:
		var ox: float = float(offsets[i]) * outer_r + drift
		var pr: float = float(sizes[i]) * outer_r * (1.0 + 0.12 * cloud_frac)
		var py: float = base_y + (0.0 if i < 3 else outer_r * 0.06)
		draw_circle(Vector2(center.x + ox, py), pr, cloud_col)
	draw_circle(Vector2(center.x + drift, base_y + outer_r * 0.08),
			outer_r * (0.38 + 0.08 * cloud_frac), cloud_col)
	if wclass >= 4 or rain_mmh > 0.05:
		var streak_n := 5
		for i in streak_n:
			var t := float(i) / float(maxi(streak_n - 1, 1))
			var sx := center.x + lerpf(-outer_r * 0.28, outer_r * 0.28, t) + drift * 0.5
			var ph := fposmod(_flow_phase * 2.2 + t * 0.4, 1.0)
			var sy0 := base_y + outer_r * 0.22 + ph * outer_r * 0.15
			draw_line(Vector2(sx, sy0), Vector2(sx - 2.0 * _zoom, sy0 + 10.0 * _zoom),
					Color(0.75, 0.85, 1.0, 0.7), maxf(1.0, 1.6 * _zoom))
	if wind_ms > 2.0:
		var ticks := 3 + int(clampf(wind_ms / 4.0, 0.0, 4.0))
		for i in ticks:
			var a := -0.35 + float(i) * 0.18 + _flow_phase * 0.5
			var p0 := center + Vector2(cos(a), sin(a)) * outer_r * 0.78
			var p1 := center + Vector2(cos(a), sin(a)) * outer_r * 0.92
			draw_line(p0, p1, Color(1, 1, 1, 0.45), maxf(1.0, 1.4 * _zoom))
	draw_arc(center, outer_r * 0.96, 0.0, TAU, 48, Color(1, 1, 1, 0.18), maxf(1.0, 1.5 * _zoom))
	_draw_pbi_labels(center, outer_r * 0.70, title, pbi_val,
			Color(1, 1, 1, 1.0), Color(0.95, 0.98, 1.0, 0.95))


# ---------------------------------------------------------------------------
# Connect tool — draw a 3D run between two nodes from the Globe / Site Plan
# ---------------------------------------------------------------------------
## Click a pin (its port: auto when only one fits, else a short menu), click
## ground to drop waypoints, click the other pin to connect. RMB takes back
## the last waypoint (or the start); Esc cancels. The view makes the
## connection, locks the waypoints as its route and builds the run — the same
## run first-person plugging makes, so its length is measured the same way.

var connect_tool_active := false
var _ct_src_item := ""
var _ct_src_handle := ""
var _ct_waypoints: Array = []     ## world Vector3
var _ct_cursor_world := Vector3.INF
var _ct_menu: PopupMenu = null


func set_connect_tool(on: bool) -> void:
	connect_tool_active = on
	_ct_reset()
	queue_redraw()


func _ct_reset() -> void:
	_ct_src_item = ""
	_ct_src_handle = ""
	_ct_waypoints = []
	_ct_cursor_world = Vector3.INF


## Ports a connection could use on `item` (ambient sun / wind ports left out).
## With `src_handle`, only those that can take a wire from it.
func _ct_ports(item: Dictionary, src_item: Dictionary = {}, src_handle: String = "") -> Array:
	var out: Array = []
	var sh: Dictionary = {}
	if not src_item.is_empty():
		sh = _handle_dict(src_item, src_handle)
	for h in _resolved_handles(item):
		var hd: Dictionary = h
		var kind := str(hd.get("resource_kind", ""))
		if kind == "sunlight" or kind == "wind":
			continue
		if not sh.is_empty():
			if not _polarity_compatible(str(sh.get("polarity", "")), str(hd.get("polarity", "")),
					str(sh.get("resource_kind", "")), kind):
				continue
		out.append(hd)
	return out


func _ct_world_of(item: Dictionary) -> Vector3:
	return _phys_item_world_center(item)


func _handle_connect_tool_input(event: InputEvent) -> bool:
	if not connect_tool_active or model == null:
		return false
	if event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		if ke.keycode == KEY_ESCAPE:
			if _ct_src_item.is_empty():
				set_connect_tool(false)
				connect_tool_cancelled.emit()
			else:
				_ct_reset()
				queue_redraw()
			return true
		return false
	if event is InputEventMouseMotion:
		if not _ct_src_item.is_empty():
			var hit := _pin_ground_hit((event as InputEventMouseMotion).position)
			if not hit.is_empty():
				var c := _soi_world_center()
				var site: Vector2 = hit["site"]
				_ct_cursor_world = Vector3(c.x + site.x, float(hit["y"]), c.z + site.y)
			queue_redraw()
		# Hover still lights pins; never start an orbit drag here.
		var hid := _globe_pin_at((event as InputEventMouseMotion).position)
		if hid != _globe_hover_id:
			_globe_hover_id = hid
			_set_hover_item(hid)
			queue_redraw()
		return false
	if not (event is InputEventMouseButton):
		return false
	var mb := event as InputEventMouseButton
	if not mb.pressed:
		return mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]
	if mb.button_index == MOUSE_BUTTON_RIGHT:
		if not _ct_waypoints.is_empty():
			_ct_waypoints.pop_back()
		elif not _ct_src_item.is_empty():
			_ct_reset()
		queue_redraw()
		return true
	if mb.button_index != MOUSE_BUTTON_LEFT:
		return false
	var pin := _globe_pin_at(mb.position)
	if _ct_src_item.is_empty():
		if pin.is_empty():
			# A selected node with no 3D twin yet (often one with no site at
			# all, so it has no pin): offer to put it HERE and start from it.
			var sel_it := model.get_item(selected_item_id) if not selected_item_id.is_empty() else {}
			if not sel_it.is_empty() and not model.item_has_3d_anchor(sel_it):
				var gh := _pin_ground_hit(mb.position)
				if not gh.is_empty():
					var cg := _soi_world_center()
					var sg: Vector2 = gh["site"]
					_ct_offer_place(selected_item_id, Vector3(cg.x + sg.x, float(gh["y"]), cg.z + sg.y),
							mb.position, true)
			return true   # nothing to start from — swallow, don't orbit-select
		if not model.item_has_3d_anchor(model.get_item(pin)):
			_ct_offer_place(pin, _ct_world_of(model.get_item(pin)), mb.position, true)
			return true
		_ct_pick_source(pin, mb.position)
		return true
	if not pin.is_empty() and pin != _ct_src_item:
		if not model.item_has_3d_anchor(model.get_item(pin)):
			_ct_offer_place(pin, _ct_world_of(model.get_item(pin)), mb.position, false)
			return true
		_ct_pick_target(pin, mb.position)
		return true
	# Ground: a waypoint.
	var hit2 := _pin_ground_hit(mb.position)
	if not hit2.is_empty():
		var c2 := _soi_world_center()
		var site2: Vector2 = hit2["site"]
		_ct_waypoints.append(Vector3(c2.x + site2.x, float(hit2["y"]) + 0.3, c2.z + site2.y))
		queue_redraw()
	return true


func _ct_pick_source(pin: String, at: Vector2) -> void:
	var ports := _ct_ports(model.get_item(pin))
	if ports.is_empty():
		_ct_flash("That node has no port a wire can start from")
		return
	if ports.size() == 1:
		_ct_set_source(pin, str((ports[0] as Dictionary).get("id", "")))
	else:
		_ct_choose(pin, ports, at, true)


func _ct_pick_target(pin: String, at: Vector2) -> void:
	var src_it := model.get_item(_ct_src_item)
	var tports := _ct_ports(model.get_item(pin), src_it, _ct_src_handle)
	if tports.is_empty():
		_ct_flash(I18n.f("No port on {pin} takes this wire", {"pin": GraphPortLabels.node_name(model.get_item(pin))}))
		return
	if tports.size() == 1:
		_ct_commit(pin, str((tports[0] as Dictionary).get("id", "")))
	else:
		_ct_choose(pin, tports, at, false)


## An end with no 3D twin can't anchor a run. Instead of refusing, offer to
## place its model (a grey box when it has none) at `world` — the view does it
## through the same commit the 3D ghost uses — and carry on from there.
func _ct_offer_place(item_id: String, world: Vector3, at: Vector2, as_source: bool) -> void:
	var it := model.get_item(item_id)
	if it.is_empty() or not is_finite(world.x):
		return
	if str(it.get("type", "")) == "pbi" or _pin_locked(it):
		_ct_flash(I18n.f("{it} has no place of its own in 3D — it follows its {it_2}", {"it": GraphPortLabels.node_name(it), "it_2": _pin_lock_reason(it)}))
		return
	var menu := _ct_menu_reset()
	menu.add_separator(I18n.f("{it} has no place in 3D yet", {"it": GraphPortLabels.node_name(it)}))
	menu.add_item("Place it here", 0)
	menu.add_item("Cancel", 1)
	menu.id_pressed.connect(func(i: int) -> void:
		if i != 0:
			return
		world_place_requested.emit(item_id, world)
		# The menu is still emitting; carry on once it has closed.
		_ct_after_place.call_deferred(item_id, at, as_source))
	_ct_menu_popup(menu, at)


func _ct_after_place(item_id: String, at: Vector2, as_source: bool) -> void:
	if not connect_tool_active or model == null:
		return
	if not model.item_has_3d_anchor(model.get_item(item_id)):
		_ct_flash(I18n.f("Could not place {item_id} there", {"item_id": GraphPortLabels.node_name(model.get_item(item_id))}))
		return
	if as_source:
		_ct_pick_source(item_id, at)
	elif not _ct_src_item.is_empty():
		_ct_pick_target(item_id, at)
	queue_redraw()


func _ct_menu_reset() -> PopupMenu:
	if _ct_menu == null or not is_instance_valid(_ct_menu):
		_ct_menu = PopupMenu.new()
		add_child(_ct_menu)
	for c in _ct_menu.id_pressed.get_connections():
		_ct_menu.id_pressed.disconnect(c["callable"])
	_ct_menu.clear()
	return _ct_menu


func _ct_menu_popup(menu: PopupMenu, at: Vector2) -> void:
	menu.position = Vector2i(get_screen_transform() * at)
	menu.reset_size()
	menu.popup()


func _ct_set_source(item_id: String, handle_id: String) -> void:
	_ct_src_item = item_id
	_ct_src_handle = handle_id
	_ct_waypoints = []
	queue_redraw()


func _ct_commit(dst_item: String, dst_handle: String) -> void:
	world_connect_requested.emit(_ct_src_item, _ct_src_handle, dst_item, dst_handle, _ct_waypoints.duplicate())
	_ct_reset()
	queue_redraw()


## Several ports fit: a short menu at the pointer, named like the port labels.
func _ct_choose(item_id: String, ports: Array, at: Vector2, as_source: bool) -> void:
	_ct_menu_reset()
	var it := model.get_item(item_id)
	_ct_menu.add_separator(("Start from" if as_source else "Connect to") + " — " + GraphPortLabels.node_name(it))
	var ids: Array = []
	for i in ports.size():
		var hd: Dictionary = ports[i]
		var hid := str(hd.get("id", ""))
		_ct_menu.add_item(GraphPortLabels.port_name(hid, str(hd.get("resource_kind", ""))), i)
		ids.append(hid)
	_ct_menu.id_pressed.connect(func(i: int) -> void:
		if i < 0 or i >= ids.size():
			return
		if as_source:
			_ct_set_source(item_id, str(ids[i]))
		else:
			_ct_commit(item_id, str(ids[i])))
	_ct_menu_popup(_ct_menu, at)


var _ct_flash_text := ""
var _ct_flash_until := 0


func _ct_flash(text: String) -> void:
	_ct_flash_text = text
	_ct_flash_until = Time.get_ticks_msec() + 2500
	queue_redraw()


## The run being drawn: source pin → waypoints → the pointer, projected
## through the live camera, with the straight-line length so far.
func _draw_connect_tool() -> void:
	if not connect_tool_active or soi_preview_service == null:
		return
	var fnt := ThemeDB.fallback_font
	var hint := "Connect: click a node to start"
	if not _ct_src_item.is_empty():
		var pts: Array = [_ct_world_of(model.get_item(_ct_src_item))]
		pts.append_array(_ct_waypoints)
		if is_finite(_ct_cursor_world.x):
			pts.append(_ct_cursor_world)
		var total := 0.0
		var prev2 := Vector2.INF
		for i in pts.size():
			var w: Vector3 = pts[i]
			if i > 0:
				total += (pts[i - 1] as Vector3).distance_to(w)
			var pr: Variant = soi_preview_service.call("world_to_canvas", w)
			if not (pr is Vector2):
				prev2 = Vector2.INF
				continue
			var p2 := pr as Vector2
			if prev2 != Vector2.INF:
				draw_dashed_line(prev2, p2, Color(UITheme.C_AMBER, 0.95), 2.0, 8.0, true)
			if i > 0 and i < pts.size() - (1 if is_finite(_ct_cursor_world.x) else 0):
				draw_circle(p2, 4.0, UITheme.C_AMBER)
			prev2 = p2
		var src_it := model.get_item(_ct_src_item)
		hint = I18n.f("From {ct_src_handle} · {total} — click ground for a bend, the other node to connect (RMB back · Esc)", {"ct_src_handle": GraphPortLabels.port_label(src_it, _ct_src_handle), "total": ConduitLength.format(total)})
	var hw := fnt.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	var box := Rect2(Vector2((size.x - hw) * 0.5 - 10.0, size.y - 46.0), Vector2(hw + 20.0, 26.0))
	draw_rect(box, Color(0.03, 0.06, 0.11, 0.9))
	draw_rect(box, Color(UITheme.C_AMBER, 0.7), false, 1.0)
	draw_string(fnt, box.position + Vector2(10.0, 18.0), I18n.t(hint), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.95, 0.92, 0.8))
	if Time.get_ticks_msec() < _ct_flash_until:
		var fw := fnt.get_string_size(_ct_flash_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
		var fb := Rect2(Vector2((size.x - fw) * 0.5 - 10.0, size.y - 78.0), Vector2(fw + 20.0, 26.0))
		draw_rect(fb, Color(0.25, 0.08, 0.05, 0.92))
		draw_string(fnt, fb.position + Vector2(10.0, 18.0), I18n.t(_ct_flash_text), HORIZONTAL_ALIGNMENT_LEFT, -1, 13,
			Color(1.0, 0.82, 0.72))


# ---------------------------------------------------------------------------
# Lens runs — the 3D runs in the Globe / pin-mode Site Plan: value + length
# pills, click to select, and the selected run's bends as handles
# ---------------------------------------------------------------------------
## A selected run's `route_3d` points draw as handles. Drag one over the
## ground to move it; press on the run's line and drag to insert a bend there;
## double-click a handle to remove it. Each gesture is ONE `world_route_edited`
## on release (one undo step); the view locks the route, rebuilds the run and
## re-measures it. While dragging, the edited path draws as a dashed preview
## with its straight-line length. Elevation keeps its own projection.

const RUN_PICK_PX := 7.0
const RUN_HANDLE_R := 5.5
const RUN_HANDLE_HIT := 11.0
const RUN_MAX_PROJ := 64
const RUN_BEND_LIFT_M := 0.3

## Projected run polylines this draw (conn id -> PackedVector2Array).
var _run_px: Dictionary = {}
## The selected run's handles this draw (index -> Vector2; INF off screen).
var _run_handle_px: Array = []
## Pills queued by the run pass, drawn after the pins (so they can avoid them).
var _run_pills: Array = []
var _rw_conn := ""
var _rw_idx := -1
var _rw_route: Array = []
var _rw_press := Vector2.ZERO
var _rw_moved := false
var _rw_insert := false
var _run_mgr: Node = null


func _run_edit_lens() -> bool:
	return _pins_mode_active() and view_mode != GraphSiteLayout.VIEW_ELEVATION


func _lens_conduit_mgr() -> Node:
	if _run_mgr != null and is_instance_valid(_run_mgr):
		return _run_mgr
	_run_mgr = null
	var pv := get_parent()
	while pv != null:
		if pv.has_method("_get_conduit_manager"):
			_run_mgr = pv.call("_get_conduit_manager") as Node
			break
		pv = pv.get_parent()
	if _run_mgr == null:
		var main := _cached_scene_main()
		if main != null:
			_run_mgr = main.get_node_or_null("ConduitManager")
	return _run_mgr


static func _route_entry_world(e: Variant) -> Vector3:
	if e is Vector3:
		return e as Vector3
	if e is Dictionary:
		var d := e as Dictionary
		if d.has("x") and d.has("z"):
			return Vector3(float(d["x"]), float(d.get("y", 0.0)), float(d["z"]))
	return Vector3.INF


## The bends the player can edit: the locked route, a solver run's own bend
## points, else none (an auto-routed run's shape belongs to the router until
## a bend is added).
func _run_route(conn: Dictionary) -> Array:
	if not bool(conn.get("route_locked", false)) and str(conn.get("route_solver", "")) != "v2":
		return []
	return (conn.get("route_3d", []) as Array).duplicate(true)


static func _polyline_mid(pts: PackedVector2Array) -> Vector2:
	if pts.is_empty():
		return Vector2.INF
	var total := 0.0
	for i in range(1, pts.size()):
		total += pts[i - 1].distance_to(pts[i])
	var half := total * 0.5
	var acc := 0.0
	for i in range(1, pts.size()):
		var d := pts[i - 1].distance_to(pts[i])
		if acc + d >= half and d > 0.0:
			return pts[i - 1].lerp(pts[i], (half - acc) / d)
		acc += d
	return pts[pts.size() - 1]


static func _polyline_dist(pts: PackedVector2Array, p: Vector2) -> float:
	var best := INF
	for i in range(1, pts.size()):
		var q := Geometry2D.get_closest_point_to_segment(p, pts[i - 1], pts[i])
		best = minf(best, q.distance_to(p))
	return best


func _proj(w: Vector3) -> Vector2:
	if not is_finite(w.x):
		return Vector2.INF
	var pr: Variant = soi_preview_service.call("world_to_canvas", w)
	return pr as Vector2 if pr is Vector2 else Vector2.INF


## Lines + handles + queued pills for every built run (before the pins).
func _draw_lens_runs() -> void:
	_run_px.clear()
	_run_handle_px = []
	_run_pills = []
	if model == null or not _run_edit_lens():
		return
	var mgr := _lens_conduit_mgr()
	if mgr == null or not mgr.has_method("get_sample_points"):
		return
	var solar_w := _solar_array_output_w() + _renewable_output_w()
	var load_w := _sum_all_load_w()
	for conn: Dictionary in _compute_visible_connections():
		var cid := str(conn.get("id", ""))
		var samples: PackedVector3Array = mgr.call("get_sample_points", cid) as PackedVector3Array
		if samples.size() < 2:
			continue
		@warning_ignore("integer_division")
		var step := maxi(1, samples.size() / RUN_MAX_PROJ)
		var px := PackedVector2Array()
		var i := 0
		while i < samples.size():
			var p := _proj(samples[i])
			if is_finite(p.x):
				px.append(p)
			if i == samples.size() - 1:
				break
			i = mini(i + step, samples.size() - 1)
		if px.size() < 2:
			continue
		_run_px[cid] = px
		var sel := cid == selected_connection_id
		var editing := cid == _rw_conn and _rw_moved
		var est := _estimate_connection_flow(conn, solar_w, load_w)
		var is_res := str(conn.get("polarity", "")) == "resource"
		var kind := ResourceKinds.normalize_kind(str(est.get("resource_kind", conn.get("resource_type", ""))))
		var col := ResourceKinds.wire_color(kind) if is_res else _wire_color_for_connection(conn, str(conn.get("polarity", "")))
		if sel:
			draw_polyline(px, Color(1.0, 1.0, 1.0, 0.35), 6.0, true)
			draw_polyline(px, Color(C_SELECTED_BORDER, 0.95), 2.0, true)
		var len_m := float(conn.get("route_length_m", 0.0))
		if editing:
			# The edited path: run ends + the working bends, straight segments.
			var ctrl: Array = [samples[0]]
			for e in _rw_route:
				ctrl.append(_route_entry_world(e))
			ctrl.append(samples[samples.size() - 1])
			var prev := Vector2.INF
			len_m = 0.0
			for k in ctrl.size():
				var w: Vector3 = ctrl[k]
				if k > 0:
					len_m += (ctrl[k - 1] as Vector3).distance_to(w)
				var p2 := _proj(w)
				if is_finite(p2.x) and is_finite(prev.x):
					draw_dashed_line(prev, p2, Color(UITheme.C_AMBER, 0.95), 2.0, 8.0, true)
				prev = p2
		if sel or editing:
			var route: Array = _rw_route if editing else _run_route(conn)
			for k in route.size():
				var hp := _proj(_route_entry_world(route[k]))
				_run_handle_px.append(hp)
				if not is_finite(hp.x):
					continue
				var hot := editing and k == _rw_idx
				draw_circle(hp, RUN_HANDLE_R + 2.0, Color(0.02, 0.04, 0.08, 0.85))
				draw_circle(hp, RUN_HANDLE_R * (1.3 if hot else 1.0),
						UITheme.C_AMBER if hot else Color(1.0, 1.0, 1.0, 0.95))
				draw_circle(hp, RUN_HANDLE_R * 0.4, Color(0.06, 0.09, 0.17, 0.9))
		if not wire_value_labels:
			continue
		var value := float(est.get("rate", est.get("watts", 0.0))) if is_res else float(est.get("watts", 0.0))
		if not (_flow_live and bool(est.get("active", true))):
			value = 0.0
		var txt := _wire_pill_text(value, is_res, kind, float(est.get("volts", 0.0)), len_m)
		if editing:
			txt = "~ " + ConduitLength.format(len_m)
		if not txt.is_empty():
			_run_pills.append([_polyline_mid(px), txt, col, sel or editing])


## The queued run pills, after the pins: never on a pin head or another pill
## (a selected / edited run's pill always draws).
func _draw_lens_run_pills() -> void:
	if _run_pills.is_empty():
		return
	var fnt := UITheme.font("medium", true)
	var fs := 11
	var placed: Array = []
	# Selected first so it wins the space.
	_run_pills.sort_custom(func(a: Array, b: Array) -> bool: return bool(a[3]) and not bool(b[3]))
	for pl: Array in _run_pills:
		var mid: Vector2 = pl[0]
		var txt: String = pl[1]
		var col: Color = pl[2]
		var must := bool(pl[3])
		var ts := fnt.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var pad := Vector2(6.0, 3.0)
		var rect := Rect2(mid - ts * 0.5 - pad, ts + pad * 2.0)
		if not must:
			var hit := false
			for r: Rect2 in placed:
				if r.intersects(rect):
					hit = true
					break
			if not hit:
				for hp in _globe_pin_px.values():
					if rect.grow(GLOBE_PIN_R + 2.0).has_point(hp as Vector2):
						hit = true
						break
			if hit:
				continue
		placed.append(rect)
		GraphCard._sb(self, rect, Color(0.04, 0.06, 0.11, 0.9), int(rect.size.y * 0.5),
			Color(col.r, col.g, col.b, 0.85 if must else 0.55), 1)
		draw_string(fnt, Vector2(rect.position.x + pad.x, rect.get_center().y + fs * 0.36),
			I18n.t(txt), HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
			Color(lerpf(col.r, 1.0, 0.45), lerpf(col.g, 1.0, 0.45), lerpf(col.b, 1.0, 0.45), 0.97))


func _run_handle_at(pos: Vector2) -> int:
	var best := -1
	var best_d := RUN_HANDLE_HIT
	for k in _run_handle_px.size():
		var hp: Vector2 = _run_handle_px[k]
		if not is_finite(hp.x):
			continue
		var d := hp.distance_to(pos)
		if d < best_d:
			best_d = d
			best = k
	return best


## The run whose drawn line passes under the pointer (selected run first).
func _run_at(pos: Vector2) -> String:
	if _run_px.has(selected_connection_id) \
			and _polyline_dist(_run_px[selected_connection_id] as PackedVector2Array, pos) <= RUN_PICK_PX:
		return selected_connection_id
	var best := ""
	var best_d := RUN_PICK_PX
	for cid in _run_px:
		var d := _polyline_dist(_run_px[cid] as PackedVector2Array, pos)
		if d <= best_d:
			best_d = d
			best = str(cid)
	return best


## Where a bend pressed onto the line at `pos` goes in `route`: the segment of
## run start → bends → run end nearest the pointer on screen.
func _run_insert_index(cid: String, route: Array, pos: Vector2) -> int:
	var px: PackedVector2Array = _run_px.get(cid, PackedVector2Array()) as PackedVector2Array
	if px.size() < 2:
		return route.size()
	var ctrl: Array = [px[0]]
	for e in route:
		ctrl.append(_proj(_route_entry_world(e)))
	ctrl.append(px[px.size() - 1])
	var best := route.size()
	var best_d := INF
	for k in range(1, ctrl.size()):
		var a: Vector2 = ctrl[k - 1]
		var b: Vector2 = ctrl[k]
		if not is_finite(a.x) or not is_finite(b.x):
			continue
		var d := Geometry2D.get_closest_point_to_segment(pos, a, b).distance_to(pos)
		if d < best_d:
			best_d = d
			best = k - 1
	return best


func _rw_reset() -> void:
	_rw_conn = ""
	_rw_idx = -1
	_rw_route = []
	_rw_moved = false
	_rw_insert = false


## Run picking + bend editing in the Globe / pin-mode Site Plan. Runs before
## the pin layer (handles win over a pin behind them) but yields to a pin
## for a press on the line. Returns true when consumed.
func _handle_run_edit_input(event: InputEvent) -> bool:
	if model == null or connect_tool_active or not _run_edit_lens():
		return false
	if event is InputEventKey and event.pressed and (event as InputEventKey).keycode == KEY_ESCAPE \
			and not _rw_conn.is_empty():
		_rw_reset()
		queue_redraw()
		return true
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return false
		if mb.pressed:
			var hi := _run_handle_at(mb.position)
			if hi >= 0 and not selected_connection_id.is_empty():
				var route := _run_route(model.get_connection(selected_connection_id))
				if mb.double_click:
					if hi < route.size():
						route.remove_at(hi)
						var cid0 := selected_connection_id
						_rw_reset()
						world_route_edited.emit(cid0, route)
					queue_redraw()
					return true
				_rw_conn = selected_connection_id
				_rw_route = route
				_rw_idx = hi
				_rw_insert = false
				_rw_press = mb.position
				_rw_moved = false
				return true
			if not _globe_pin_at(mb.position).is_empty():
				return false
			var cid := _run_at(mb.position)
			if cid.is_empty():
				return false
			if cid != selected_connection_id:
				_select_connection(cid)
			var conn := model.get_connection(cid)
			_rw_conn = cid
			_rw_route = _run_route(conn)
			_rw_idx = _run_insert_index(cid, _rw_route, mb.position)
			_rw_insert = true
			_rw_press = mb.position
			_rw_moved = false
			queue_redraw()
			return true
		if _rw_conn.is_empty():
			return false
		var cid2 := _rw_conn
		var moved := _rw_moved
		var route2 := _rw_route.duplicate(true)
		_rw_reset()
		if moved:
			world_route_edited.emit(cid2, route2)
		queue_redraw()
		return true
	if event is InputEventMouseMotion:
		if _rw_conn.is_empty():
			return false
		var mm := event as InputEventMouseMotion
		if _rw_moved or mm.position.distance_to(_rw_press) > 3.0:
			var hit := _pin_ground_hit(mm.position)
			if not hit.is_empty():
				var c := _soi_world_center()
				var site := GraphSiteLayout.clamp_to_soi(hit["site"] as Vector2, _soi_radius_m())
				var entry := {"x": c.x + site.x, "y": float(hit["y"]) + RUN_BEND_LIFT_M,
					"z": c.z + site.y}
				if _rw_insert:
					_rw_idx = clampi(_rw_idx, 0, _rw_route.size())
					_rw_route.insert(_rw_idx, entry)
					_rw_insert = false
				else:
					_rw_route[_rw_idx] = entry
				_rw_moved = true
		queue_redraw()
		return true
	return false
