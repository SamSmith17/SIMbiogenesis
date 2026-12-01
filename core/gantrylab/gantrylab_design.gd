class_name GantryLabDesign
extends RefCounted

## The ONE solved gantry design the modal, the builder, the runtime, the BOM
## and the config exports read, cached by the spec's key:
##
##   {spec, layout, bom, motors: [{label, key, steps_per_mm, mm_per_rev,
##     resolution_um, max_mm_s, accel_capable, force_n}], limits {max_feed_mm_s,
##     accel_mm_s2, junction_mm_s, axis_caps, motor_caps, steps_per_mm},
##     stats {…}, checks [{level, text}], delta (reach), graph_preset}
##
## Checks are the engineering a build guide would make you do: step rate vs
## the board, acceleration vs motor torque and moving mass, belt stretch,
## gantry sag, lead-screw whip and back-driving, delta reach, H-bot racking,
## driver count, supply voltage, resolution vs the tool.

static var _cache := {}
const CACHE_MAX := 12

## Cutting force the gantry must hold still against (N): a trim router in
## plywood pushes ~50 N (Bob Warfield, CNCCookbook feeds & speeds), a 2.2 kW
## spindle in aluminium ~120 N; a laser or pen nothing.
const CUT_FORCE_N := {"spindle_500w": 25.0, "router_1250w": 60.0, "spindle_2200w": 120.0}
## Sag tolerance (mm) the process can stand.
const SAG_TOL_MM := {"additive": 0.08, "subtractive": 0.1, "mark": 0.15}
## A Z lead screw never runs at the XY feed: 10 mm/s on a fine Tr8×2, 30 on the rest.
const Z_FEED_SCREW_FINE := 10.0
const Z_FEED_MM_S := 30.0


static func solve(spec: Dictionary) -> Dictionary:
	var s := GantryLabSpec.resolve(spec)
	var key := GantryLabSpec.key_of(s)
	if _cache.has(key):
		return _cache[key]
	var d := _solve(s)
	if _cache.size() >= CACHE_MAX:
		_cache.clear()
	_cache[key] = d
	return d


static func clear_cache() -> void:
	_cache.clear()


static func _solve(s: Dictionary) -> Dictionary:
	var d := {"spec": s}
	var lay := GantryLabFrame.layout(s)
	d["layout"] = lay
	d["bom"] = GantryLabBom.compute(s, lay)
	var kin := str(s["kinematics"])
	var e: Dictionary = s["electronics"]
	var board := GantryLabParts.board(str(e["board"]))
	var max_hz := float(board["max_step_hz"])
	var tool := GantryLabParts.tool(str(s["tool"]["id"]))
	var moving: Dictionary = lay["moving_kg"]
	# --- Per-motor numbers ---------------------------------------------------
	var motors: Array = []
	var spm_arr := PackedFloat32Array()
	var caps_arr := PackedFloat32Array()
	for m in GantryLabSpec.motor_axes(kin):
		var k := str(m["key"])
		var a: Dictionary = s["axis"][k]
		var spm := GantryLabKinematics.steps_per_mm(a)
		var mx := GantryLabKinematics.max_speed_mm_s(a, max_hz)
		var dr := GantryLabParts.drive(str(a["drive"]))
		var screw_len := _screw_len_mm(kin, k, s, lay)
		var screw_cap := GantryLabKinematics.screw_max_speed_mm_s(dr, screw_len)
		var cap := minf(mx, screw_cap)
		var lift := 0.0
		if (k == "z" and kin != "corexz" and kin != "delta") or (kin == "corexz" and k != "y"):
			lift = 1.0 if k == "z" else 0.5
		var mass := float(moving.get(k if kin != "delta" else "z", 1.0))
		if kin == "corexy" or kin == "hbot":
			mass = float(moving["x"]) if k != "z" else float(moving["z"])
		var acc := GantryLabKinematics.accel_capable_mm_s2(a, mass, lift)
		motors.append({"label": str(m["label"]), "key": k, "steps_per_mm": spm, "mm_per_rev": GantryLabKinematics.mm_per_rev(a),
			"resolution_um": GantryLabKinematics.resolution_mm(a) * 1000.0, "max_mm_s": cap, "step_cap_mm_s": mx,
			"screw_cap_mm_s": screw_cap, "accel_capable": acc, "force_n": GantryLabKinematics.drive_force_n(a) * float(a["motors"]),
			"moving_kg": mass, "drive": str(dr["label"]), "motor": str(GantryLabParts.motor(str(a["motor"]))["label"])})
		spm_arr.append(spm)
		caps_arr.append(cap)
	d["motors"] = motors
	# Tool-axis caps for the planner: the slowest motor along each axis.
	var axis_caps := {}
	for k in ["x", "y", "z"]:
		var a: Dictionary = s["axis"][k]
		var spm := GantryLabKinematics.steps_per_mm(a)
		var cap := GantryLabKinematics.max_speed_mm_s(a, max_hz)
		var dr := GantryLabParts.drive(str(a["drive"]))
		cap = minf(cap, GantryLabKinematics.screw_max_speed_mm_s(dr, _screw_len_mm(kin, k, s, lay)))
		axis_caps[k] = cap
	d["limits"] = {"max_feed_mm_s": float(e["max_feed_mm_s"]), "accel_mm_s2": float(e["accel_mm_s2"]),
		"junction_mm_s": float(e["junction_mm_s"]), "axis_caps": axis_caps, "motor_caps": caps_arr, "steps_per_mm": spm_arr, "spec": s}
	# --- Stats ---------------------------------------------------------------
	var v: Dictionary = s["volume"]
	var vx := float(v["x_mm"])
	var vy := float(v["y_mm"])
	var vz := float(v["z_mm"])
	var dims: Vector3 = lay["dims"]
	var vol_l := vx * vy * vz * 1e-6 * (0.785 if kin == "delta" else 1.0)
	var x_drive := GantryLabParts.drive(str(s["axis"]["x"]["drive"]))
	var span_x := float(lay["spans"].get("x_beam_m", 0.3))
	var f_hz := GantryLabKinematics.natural_hz(x_drive, float(moving["x"]), maxf(span_x, 0.1)) if str(x_drive["kind"]) == "belt" else 0.0
	var reach := GantryLabKinematics.delta_reach(s) if kin == "delta" else {}
	var stats := {
		"dims_m": dims, "volume_l": vol_l, "mass_kg": float(d["bom"]["kg"]), "frame_kg": float(d["bom"]["frame_kg"]),
		"usd": float(d["bom"]["usd"]), "watts": float(d["bom"]["watts"]), "moving_kg": moving,
		"extrusion_m": float(d["bom"]["extrusion_m"]), "ringing_hz": f_hz, "delta": reach,
		"accel_mm_s2": float(e["accel_mm_s2"]), "max_feed_mm_s": float(e["max_feed_mm_s"]),
	}
	d["stats"] = stats
	d["checks"] = _checks(s, d)
	d["graph_preset"] = graph_preset(s, d)
	return d


static func _screw_len_mm(kin: String, k: String, s: Dictionary, lay: Dictionary) -> float:
	var spans: Dictionary = lay["spans"]
	var v: Dictionary = s["volume"]
	match k:
		"x":
			return float(spans.get("x_beam_m", 0.3)) * 1000.0
		"y":
			return float(spans.get("y_rail_m", 0.3)) * 1000.0
		"z":
			if kin == "router":
				return float(spans.get("z_plate_m", 0.2)) * 1000.0
			return float(spans.get("z_col_m", float(v["z_mm"]) * 0.001 + 0.15)) * 1000.0
	return 300.0


# ---------------------------------------------------------------------------
# Checks
# ---------------------------------------------------------------------------

static func _checks(s: Dictionary, d: Dictionary) -> Array:
	var out: Array = []
	var kin := str(s["kinematics"])
	var e: Dictionary = s["electronics"]
	var board := GantryLabParts.board(str(e["board"]))
	var tool := GantryLabParts.tool(str(s["tool"]["id"]))
	var lay: Dictionary = d["layout"]
	var moving: Dictionary = lay["moving_kg"]
	var v: Dictionary = s["volume"]
	var vx := float(v["x_mm"])
	var vy := float(v["y_mm"])
	var vz := float(v["z_mm"])
	var max_feed := float(e["max_feed_mm_s"])
	var accel := float(e["accel_mm_s2"])
	var process := str(tool["process"])
	# Step rate at the max feed, worst direction (a shared belt's motor sees
	# √2 × the feed on a diagonal).
	var worst_hz := 0.0
	var worst := ""
	for m in d["motors"]:
		var md: Dictionary = m
		var fac := sqrt(2.0) if (kin == "corexy" or kin == "hbot" or kin == "corexz") and str(md["key"]) != "y" and str(md["key"]) != "z" else 1.0
		if kin == "corexz" and str(md["key"]) == "z":
			fac = sqrt(2.0)
		if kin == "delta":
			fac = 1.3
		var hz := max_feed * fac * float(md["steps_per_mm"])
		if str(md["key"]) == "z" and kin != "delta" and kin != "corexz":
			hz = minf(max_feed, z_feed_mm_s(s)) * float(md["steps_per_mm"])
		if hz > worst_hz:
			worst_hz = hz
			worst = str(md["label"])
	var max_hz := float(board["max_step_hz"])
	if worst_hz > max_hz:
		out.append({"level": "error", "text": I18n.f("{worst} needs {worst_hz} steps/s at {max_feed} mm/s; the {label} manages {max_hz}. Lower the microsteps, use a bigger pulley or a 32-bit board.", {"worst": worst, "worst_hz": _khz(worst_hz), "max_feed": "%.0f" % max_feed, "label": str(board["label"]), "max_hz": _khz(max_hz)})})
	elif worst_hz > max_hz * 0.6:
		out.append({"level": "warn", "text": I18n.f("{worst} runs at {worst_hz} steps/s at full feed, {max_hz} % of what the {label} can do.", {"worst": worst, "worst_hz": _khz(worst_hz), "max_hz": "%.0f" % (100.0 * worst_hz / max_hz), "label": str(board["label"])})})
	else:
		out.append({"level": "ok", "text": I18n.f("Step rate: {worst_hz} at most on {worst}, the {label} can do {max_hz}.", {"worst_hz": _khz(worst_hz), "worst": worst, "label": str(board["label"]), "max_hz": _khz(max_hz)})})
	# Acceleration vs torque, per moving mass.
	for m in d["motors"]:
		var md: Dictionary = m
		var k := str(md["key"])
		if k == "z" and kin != "delta" and kin != "corexz":
			continue
		var acc := float(md["accel_capable"])
		if acc < accel:
			out.append({"level": "warn" if acc > accel * 0.5 else "error", "text": I18n.f("{label} can give {moving_kg} kg about {acc} mm/s², below the {accel} mm/s² asked for: a lighter head, a bigger motor, or a smaller pulley.", {"label": str(md["label"]), "moving_kg": "%.1f" % float(md["moving_kg"]), "acc": "%.0f" % acc, "accel": "%.0f" % accel})})
	# Z lifting its load.
	for m in d["motors"]:
		var md: Dictionary = m
		if str(md["key"]) == "z" and kin != "delta" and kin != "corexz":
			var zmass := float(moving["z"])
			var force := float(md["force_n"])
			if force < zmass * 9.81 * 1.5:
				out.append({"level": "error" if force < zmass * 9.81 else "warn", "text": I18n.f("Z lifts {zmass} kg ({zmass_2} N) with {force} N of usable force: it will skip steps. A finer lead, a bigger motor or more Z motors.", {"zmass": "%.1f" % zmass, "zmass_2": "%.0f" % (zmass * 9.81), "force": "%.0f" % force})})
			else:
				out.append({"level": "ok", "text": I18n.f("Z lifts {zmass} kg with {force} N in hand ({zmass_2} N needed).", {"zmass": "%.1f" % zmass, "force": "%.0f" % force, "zmass_2": "%.0f" % (zmass * 9.81)})})
			var z_dr := GantryLabParts.drive(str(s["axis"]["z"]["drive"]))
			if str(s["axis"]["z"]["drive"]) == "leadscrew_t8_8" and zmass > 4.0:
				out.append({"level": "warn", "text": I18n.f("A 4-start Tr8×8 screw back-drives: the {zmass} kg {kin} sinks when the motors are off. Tr8×2, a worm, or a brake.", {"zmass": "%.1f" % zmass, "kin": "bed" if kin != "bedslinger" else "X beam"})})
			if str(z_dr["kind"]) == "belt" and kin != "corexz":
				out.append({"level": "warn", "text": I18n.f("A belt-driven Z holds the {zmass} kg {value} on the motors alone; they drop it when powered down.", {"zmass": "%.1f" % zmass, "value": "bed"})})
	# Belt stretch under the acceleration force on the moving mass.
	var x_dr := GantryLabParts.drive(str(s["axis"]["x"]["drive"]))
	if str(x_dr["kind"]) == "belt":
		var f_n := float(moving["x"]) * accel * 0.001
		if kin == "corexy" or kin == "hbot":
			f_n = float(moving["y"]) * accel * 0.001
		var span_m := (vx + vy + 240.0) * 0.001 if (kin == "corexy" or kin == "hbot") else (vx + 120.0) * 0.001
		var stretch := GantryLabKinematics.belt_stretch_mm(x_dr, f_n, span_m)
		var tol := sag_tol_mm(s)
		if stretch > tol:
			out.append({"level": "warn", "text": I18n.f("The {label} stretches {stretch} mm under {f_n} N of acceleration over {span_m} m of belt: ringing and corner bulge. A wider belt, less acceleration, or input shaping.", {"label": str(x_dr["label"]), "stretch": "%.2f" % stretch, "f_n": "%.0f" % f_n, "span_m": "%.1f" % span_m})})
		else:
			var stretch_txt := ("%.0f µm" % (stretch * 1000.0)) if stretch < 0.1 else (I18n.f("{stretch} mm", {"stretch": "%.2f" % stretch}))
			out.append({"level": "ok", "text": I18n.f("Belt stretch {stretch} under {f_n} N on {span_m} m of {label}.", {"stretch": stretch_txt, "f_n": "%.0f" % f_n, "span_m": "%.1f" % span_m, "label": str(x_dr["label"])})})
		var hz := float(d["stats"]["ringing_hz"])
		if hz > 0.0:
			out.append({"level": "ok", "text": I18n.f("The toolhead rings at about {hz} Hz on its belts — the frequency input shaping is tuned to.", {"hz": "%.0f" % hz})})
	# Gantry sag: the X beam simply supported, carriage weight + cutting force at mid-span.
	var cut_n := float(CUT_FORCE_N.get(str(s["tool"]["id"]), 0.0))
	var span_x := float(lay["spans"].get("x_beam_m", 0.0))
	if span_x > 0.0:
		var gf := str(s["frame"]["gantry_profile"])
		var strong := kin == "router"  # the router beam stands on its height
		var i_m4 := GantryLabParts.profile_i_m4(gf, strong)
		var f_n := float(moving["x"]) * 9.81 + cut_n
		var sag := GantryLabKinematics.beam_sag_m(f_n, span_x, i_m4) * 1000.0
		var tol := sag_tol_mm(s)
		if sag > tol:
			out.append({"level": "warn" if sag < tol * 4.0 else "error", "text": I18n.f("The {span_x} m {label} X beam sags {sag} mm under {f_n} N at mid-span (tolerance {tol} mm): a deeper profile (2060, C-Beam) or a shorter span.", {"span_x": "%.2f" % span_x, "label": str(GantryLabParts.profile(gf)["label"]), "sag": "%.2f" % sag, "f_n": "%.0f" % f_n, "tol": "%.2f" % tol})})
		else:
			var sag_txt := ("%.0f µm" % (sag * 1000.0)) if sag < 0.1 else (I18n.f("{sag} mm", {"sag": "%.2f" % sag}))
			out.append({"level": "ok", "text": I18n.f("X beam sag {sag} under {f_n} N over {span_x} m of {label}.", {"sag": sag_txt, "f_n": "%.0f" % f_n, "span_x": "%.2f" % span_x, "label": str(GantryLabParts.profile(gf)["label"])})})
	if kin == "router":
		var pf := str(s["frame"]["profile"])
		var span_y := float(lay["spans"].get("y_rail_m", 0.0))
		var f_n := float(moving["y"]) * 9.81 * 0.5 + cut_n * 0.5
		var sag := GantryLabKinematics.beam_sag_m(f_n, span_y, GantryLabParts.profile_i_m4(pf, true)) * 1000.0
		if sag > 0.05:
			out.append({"level": "warn", "text": I18n.f("Each {span_y} m {label} Y rail sags {sag} mm under half the gantry: add a mid-span leg or use C-Beam.", {"span_y": "%.2f" % span_y, "label": str(GantryLabParts.profile(pf)["label"]), "sag": "%.2f" % sag})})
		var z_col := float(lay["spans"].get("z_col_m", 0.3))
		var gf := str(s["frame"]["gantry_profile"])
		var tip := GantryLabKinematics.cantilever_sag_m(cut_n, z_col, GantryLabParts.profile_i_m4(gf, false)) * 1000.0
		if tip > 0.05:
			out.append({"level": "warn", "text": I18n.f("The gantry uprights flex {tip} mm at the cutter under {cut_n} N of cutting force: brace them, or shorten the Z ({vz} mm of clearance is generous).", {"tip": "%.2f" % tip, "cut_n": "%.0f" % cut_n, "vz": "%.0f" % vz})})
		if str(s["axis"]["x"]["guide"]) == "v_wheel" and cut_n >= 100.0:
			out.append({"level": "warn", "text": I18n.f("A {label} on V-wheels chatters: linear rails (HGR15) for aluminium.", {"label": str(tool["label"])})})
	# Lead-screw whip.
	for m in d["motors"]:
		var md: Dictionary = m
		var sc := float(md["screw_cap_mm_s"])
		if is_finite(sc):
			var want := max_feed if str(md["key"]) != "z" or kin == "router" else minf(max_feed, z_feed_mm_s(s))
			if kin == "router" and str(md["key"]) == "z":
				want = minf(max_feed, z_feed_mm_s(s))
			if sc < want:
				out.append({"level": "warn", "text": I18n.f("{label}'s {drive} whips past {sc} mm/s (critical speed); you asked for {want}. A bigger screw, a shorter axis or a belt.", {"label": str(md["label"]), "drive": str(md["drive"]), "sc": "%.0f" % sc, "want": "%.0f" % want})})
	# Resolution vs the tool.
	var res_worst := 0.0
	for m in d["motors"]:
		res_worst = maxf(res_worst, float((m as Dictionary)["resolution_um"]))
	var nozzle_um := float(tool["nozzle_mm"]) * 1000.0
	if res_worst > nozzle_um * 0.25:
		out.append({"level": "warn", "text": I18n.f("Coarsest motor step {res_worst} µm against a {nozzle_um} µm line: more microsteps or a finer drive.", {"res_worst": "%.0f" % res_worst, "nozzle_um": "%.0f" % nozzle_um})})
	else:
		out.append({"level": "ok", "text": I18n.f("Finest commandable move {res_worst} µm; the line is {nozzle_um} µm wide.", {"res_worst": "%.1f" % res_worst, "nozzle_um": "%.0f" % nozzle_um})})
	# Delta geometry.
	if kin == "delta":
		var r: Dictionary = d["stats"]["delta"]
		var need := vx * 0.5
		if float(r["reach_mm"]) < need:
			out.append({"level": "error", "text": I18n.f("The arms reach {reach_mm} mm from the centre with every arm ≥ {delta_min_arm_deg}° above horizontal; the bed asks for {need}. Longer arms or a smaller delta radius.", {"reach_mm": "%.0f" % float(r["reach_mm"]), "delta_min_arm_deg": "%.0f" % GantryLabKinematics.DELTA_MIN_ARM_DEG, "need": "%.0f" % need})})
		else:
			out.append({"level": "ok", "text": I18n.f("Arms reach {reach_mm} mm (bed radius {need}), {centre_arm_deg}° at the centre; the arms cost {arm_lost_mm} mm of tower height.", {"reach_mm": "%.0f" % float(r["reach_mm"]), "need": "%.0f" % need, "centre_arm_deg": "%.0f" % float(r["centre_arm_deg"]), "arm_lost_mm": "%.0f" % float(r["arm_lost_mm"])})})
		var ratio := float(s["delta"]["arm_mm"]) / maxf(float(r["delta_radius_mm"]), 1.0)
		if ratio < 1.4 or ratio > 2.4:
			out.append({"level": "warn", "text": I18n.f("Arm length is {ratio} × the delta radius; 1.5–2.0 keeps the effector stiff across the bed.", {"ratio": "%.2f" % ratio})})
	# H-bot racking.
	if kin == "hbot":
		var f_n := float(moving["y"]) * accel * 0.001
		var nm := GantryLabKinematics.hbot_racking_nm(f_n, vx * 0.001 + 0.2)
		if nm > 1.5:
			out.append({"level": "warn", "text": I18n.f("An X move twists the H-bot gantry with {nm} N·m: either stiff Y rails (MGN12 on both sides) or CoreXY, whose two belts cancel it.", {"nm": "%.1f" % nm})})
		else:
			out.append({"level": "ok", "text": I18n.f("H-bot racking {nm} N·m: fine at this size and acceleration.", {"nm": "%.2f" % nm})})
	# Driver count.
	var need_drivers := int(d["bom"]["motors"])
	if need_drivers > int(board["drivers"]):
		out.append({"level": "error", "text": I18n.f("{need_drivers} motors on a board with {drivers} driver slots ({label}).", {"need_drivers": "%d" % need_drivers, "drivers": "%d" % int(board["drivers"]), "label": str(board["label"])})})
	# Voltage.
	if int(e["volts"]) == 12 and max_feed > 120.0:
		out.append({"level": "warn", "text": I18n.f("12 V runs out of torque above ~120 mm/s (the motor's inductance limits the current rise); 24 V for {max_feed} mm/s.", {"max_feed": "%.0f" % max_feed})})
	# Bed slinger inertia.
	if kin == "bedslinger" and vy > 300.0:
		out.append({"level": "warn", "text": I18n.f("A {vy} mm bed-slinger throws {y} kg of bed on every Y move; past 300 mm the inertia wins — consider CoreXY.", {"vy": "%.0f" % vy, "y": "%.1f" % float(moving["y"])})})
	# Frame profile vs size.
	var pf := str(s["frame"]["profile"])
	if pf == "2020" and maxf(vx, vy) > 350.0:
		out.append({"level": "warn", "text": I18n.f("2020 over {vy} mm twists; 2040 on the long edges, or 4040.", {"vy": "%.0f" % maxf(vx, vy)})})
	# Tool feed.
	if max_feed > float(tool["max_feed_mm_s"]):
		out.append({"level": "ok", "text": I18n.f("The {label} itself tops out near {max_feed_mm_s} mm/s; the machine's {max_feed} mm/s is for travel moves.", {"label": str(tool["label"]), "max_feed_mm_s": "%.0f" % float(tool["max_feed_mm_s"]), "max_feed": "%.0f" % max_feed})})
	# Power.
	out.append({"level": "ok", "text": I18n.f("Draws {watts} W flat out: motors {motor_watts} W, {label} {watts_2} W, bed {bed_watts} W.", {"watts": "%.0f" % float(d["bom"]["watts"]), "motor_watts": "%.0f" % float(d["bom"]["motor_watts"]), "label": str(tool["label"]), "watts_2": "%.0f" % float(tool["watts"]), "bed_watts": "%.0f" % float(d["bom"]["bed_watts"])})})
	# The assembly: mates that do not hold, parts that collide through the
	# travel, belts that cross or run through parts.
	if lay.has("assembly"):
		var asm_issues: Array = []
		asm_issues.append_array(lay.get("issues", []))
		asm_issues.append_array(GantryLabClash.check(s, lay))
		var faults := 0
		for iv in asm_issues:
			if not bool((iv as Dictionary).get("note", false)):
				faults += 1
		if faults == 0:
			out.append({"level": "ok", "text": "Every part fastens where it sits; nothing collides from home to the far corners of travel; every belt runs clear and flat."})
		out.append_array(asm_issues)
	return out


## The sag / stretch a process can stand: a tenth of the line it lays down,
## never under the process floor (a 0.4 mm nozzle wants 0.08 mm; an 8 mm
## clay bead forgives 0.8).
static func sag_tol_mm(s: Dictionary) -> float:
	var tool := GantryLabParts.tool(str(s["tool"]["id"]))
	return maxf(float(SAG_TOL_MM.get(str(tool["process"]), 0.1)), float(tool["nozzle_mm"]) * 0.1)


static func z_feed_mm_s(s: Dictionary) -> float:
	var dr := str(s["axis"]["z"]["drive"])
	if dr == "leadscrew_t8_2":
		return Z_FEED_SCREW_FINE
	# Threaded rod in a brass nut: ~150 rpm before it chatters and heats.
	var drive := GantryLabParts.drive(dr)
	if str(drive.get("kind", "")) == "screw" and float(drive.get("lead_mm", 8.0)) < 2.0:
		return float(drive["lead_mm"]) * 2.5
	if dr.begins_with("leadscrew") or dr.begins_with("ballscrew"):
		return Z_FEED_MM_S
	return 100.0


static func _khz(hz: float) -> String:
	if hz >= 1000.0:
		return "%.0f k" % (hz / 1000.0)
	return "%.0f" % hz


## The graph node this machine becomes: a cartesian_machine processor (the
## Trash Printer / CNC Router preset shape), its inputs by the tool's
## feedstock, work volume and watts from the design.
static func graph_preset(s: Dictionary, d: Dictionary) -> Dictionary:
	var tool := GantryLabParts.tool(str(s["tool"]["id"]))
	var additive := str(tool["process"]) == "additive"
	var v: Dictionary = s["volume"]
	var inputs: Array = []
	var mat := str(tool["material"])
	if not mat.is_empty():
		inputs.append({"kind": mat, "rate": 0.0, "unit": str(tool["material_unit"])})
	var specs := {
		"name": str(s["name"]), "role": "cartesian_machine", "kind": "gantry_machine",
		"machine_role": "fdm_printer" if additive else "cnc_router", "machine_kind": "gantry",
		"print_persist": str(s["tool"]["id"]) == "clay_extruder", "bed_lowering": false,
		"cost": float(d["bom"]["usd"]), "energy_source": "ac", "efficiency": 1.0, "energy_wh_per_unit": 0.0,
		"watts": float(d["bom"]["watts"]), "speed_factor": 1.0,
		"filament_diameter_mm": float(tool["filament_mm"]), "line_width_mm": float(tool["nozzle_mm"]),
		"layer_height_mm": float(tool["layer_mm"]), "print_speed_mm_s": float(tool["feed_mm_s"]),
		"nozzle_diameter_mm": float(tool["nozzle_mm"]), "print_mode": "solid",
		"flake_density_g_cm3": float(tool["density_g_cm3"]),
		"work_x_mm": float(v["x_mm"]), "work_y_mm": float(v["y_mm"]), "work_z_mm": float(v["z_mm"]),
		"wet_color": [0.85, 0.55, 0.20] if mat != "mud" else [0.36, 0.26, 0.17],
		"dry_color": [0.35, 0.55, 0.65] if mat != "mud" else [0.68, 0.56, 0.42],
		"job_active": false, "job_completed": false, "job_name": "", "job_id": "",
		"job_start_abs_hours": 0.0, "job_duration_hr": 0.0, "job_material_kind": mat,
		"job_material_qty": 0.0, "job_energy_kwh": 0.0, "job_progress": 0.0,
		"job_part_id": "", "job_part_label": "", "job_part_count": 1,
		"print_mesh_path": "", "print_offset_x": 0.0, "print_offset_z": 0.0, "print_scale": 1.0,
		"daily_note": I18n.f("{describe}. Designed in the gantry lab; load G-code here or send a job from the lab's Simulate tab.", {"describe": GantryLabSpec.describe(s)}),
		"inputs": inputs,
		"outputs": [{"kind": "finished_part", "rate": 0.0, "unit": "units/h"}],
		"model_id": "gantry_machine",
		"gantry_spec": GantryLabSpec.to_json_safe(s),
	}
	return {"type": "processor", "label": str(s["name"]), "icon": "🖨" if additive else "🔩",
		"width": 150.0, "height": 130.0, "specs": specs}


## What the machine ships as: every cut extrusion as a stick, the motors,
## boards, tool and plates as pieces, fasteners loose (PackKitter kits them).
static func parts_for_packing(d: Dictionary) -> Array:
	var out: Array = []
	var bom: Dictionary = d.get("bom", {})
	for c in bom.get("cut_list", []):
		var pf: Dictionary = GantryLabParts.profile(str(c.get("profile", "")))
		var l := float(c.get("len_mm", 0.0)) * 0.001
		var q := int(c.get("qty", 0))
		if l <= 0.0 or q <= 0:
			continue
		var w := maxf(float(pf.get("w_mm", 20.0)) * 0.001, 0.01)
		var h := maxf(float(pf.get("h_mm", 20.0)) * 0.001, 0.01)
		out.append(PackKitter.part(I18n.f("{label} × {len_mm} mm", {"label": str(pf.get("label", "Extrusion")), "len_mm": "%d" % int(c["len_mm"])}),
			"stick", l, w, h, float(pf.get("kg_m", 0.5)) * l, q, {"group": "extrusion"}))
	for r in bom.get("rows", []):
		var cat := str(r.get("cat", ""))
		var kg := float(r.get("kg", 0.0))
		var q := int(maxf(float(r.get("qty", 1)), 1.0))
		var item := str(r.get("item", ""))
		if cat == "Frame" and str(r.get("unit", "")) == "pc" and item.ends_with(" m"):
			continue
		if kg <= 0.0:
			continue
		if cat == "Fasteners" or kg < 0.05:
			out.append(PackKitter.part(item, "loose", 0.05, 0.03, 0.02, kg, q, {}))
			continue
		var side := clampf(pow(kg / 1500.0, 1.0 / 3.0), 0.05, 0.6)
		out.append(PackKitter.part(item, "piece", side * 1.4, side, side * 0.8, kg, q,
			{"fragile": cat == "Electronics"}))
	return out


## The shipping spec: the kit's units, else the old single bundle.
static func packed_spec(d: Dictionary) -> Dictionary:
	var env := PackKitter.envelope(PackKitter.kit(parts_for_packing(d)), "bundle")
	if not env.is_empty():
		return env
	return _legacy_packed_spec(d)


static func _legacy_packed_spec(d: Dictionary) -> Dictionary:
	var bom: Dictionary = d["bom"]
	var longest := 0.0
	var n := 0
	for c in bom["cut_list"]:
		longest = maxf(longest, float(c["len_mm"]) * 0.001)
		n += int(c["qty"])
	var side := 0.02 * sqrt(float(maxi(n, 1))) + 0.06
	return {"w_m": maxf(longest, 0.6), "d_m": maxf(side, 0.3), "h_m": maxf(side * 0.8, 0.25),
		"mass_kg": float(bom["kg"]), "form": "bundle", "source": "computed", "count": 1}
