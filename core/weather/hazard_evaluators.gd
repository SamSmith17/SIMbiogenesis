class_name HazardEvaluators
extends RefCounted

## How each hazard LOOKS and BEHAVES at a given severity.
##
## This is the file that keeps eleven hazards from becoming eleven subsystems:
## every hazard is one `_profile_*` function mapping severity 0..1 onto the
## shared HazardState contract, and everything downstream — atmosphere, VFX,
## irradiance, NPCs, health — reads that one shape.
##
## Severity ITSELF (data -> 0..1) is resolved by ExtremeWeather's ladder; this
## file answers the separate question "given that it is this bad, what is true?"
## Keeping the two apart is what lets an alert-driven event, a measured event
## and a forced preview all render identically.
##
## PHYSICS CONVENTION. Project rule is to cite sources and never invent
## constants. `aod` (aerosol optical depth) is the AUTHORITATIVE physical
## quantity here — SolarIrradiance consumes it directly through Beer-Lambert.
## `dni_factor` / `ghi_factor` are DERIVED SUMMARIES at a reference air mass,
## used for HUD readouts and for HazardState.combine's algebra; they must never
## be multiplied into the irradiance path on top of `aod`, or the attenuation
## is applied twice.

## Reference air mass for the derived display factors: air mass 1.5 is the
## standard AM1.5 spectrum condition (IEC 60904-3), i.e. sun ~42 degrees up.
const REFERENCE_AIR_MASS := 1.5

## Wind speed at which lifted dust starts to glow rather than merely darken.
## Saltation — the process that lifts dust at all — begins near 6-8 m/s at 10 m
## over loose dry soil (Bagnold 1941; Shao 2008, "Physics and Modelling of Wind
## Erosion"). Below this a dust hazard is haze; above it, it is a wall.
const DUST_EMISSIVE_WIND_MS := 15.0

## PM2.5 at severity 1.0, ug/m3. Severity 1.0 means the observed EXTREME TAIL,
## not merely the start of a bad band: the EPA "Hazardous" category begins at
## 225 ug/m3, but hourly monitors during the September 2020 Pacific Northwest
## fires read past 600, and Portland/Salem sat above 400 for days. Anchoring the
## top of the scale at the band boundary instead of the tail is what made an
## earlier draft of this curve render a hazardous day as light haze.
const SMOKE_PM25_MAX := 600.0

## Peak added aerosol optical depth at 550 nm. Dense wildfire smoke plumes are
## routinely measured at AOD 2-4 by AERONET; severe dust events run higher
## still, which is why dust darkens faster than smoke for the same severity.
const SMOKE_AOD_MAX := 2.6
const DUST_AOD_MAX := 3.4

## PM10 at severity 1.0, ug/m3. Dust storms carry mass in a range nothing else
## approaches: the 5 July 2011 Phoenix haboob drove PM10 monitors past
## 10,000 ug/m3, and Saharan and Gobi events are comparable. The superlinear
## exponent below is what makes mild dust read as haze and severe dust as a
## wall, instead of the near-linear ramp an earlier draft used — that one did
## nothing until 0.8 severity and then collapsed to 90 m in the last fifth.
const DUST_PM10_MAX := 15000.0
const DUST_PM10_EXPONENT := 2.2
## Fine fraction of airborne dust, for the AQI/health channel. Mineral dust is
## coarse-dominated; roughly 10-20% of PM10 mass falls in the PM2.5 range.
const DUST_FINE_FRACTION := 0.15


## Entry point used by the director. Unknown or unsimulated ids return blank(),
## so a catalog row without a profile degrades to "nothing happens" rather than
## to a crash.
static func state_for(id: String, severity: float, source: String = "weather") -> Dictionary:
	var sev := clampf(severity, 0.0, 1.0) if is_finite(severity) else 0.0
	if sev <= 0.005:
		return HazardState.blank()
	var s: Dictionary
	match id:
		"wildfire_smoke": s = _profile_wildfire_smoke(sev)
		"dust_storm": s = _profile_dust_storm(sev)
		"damaging_winds": s = _profile_damaging_winds(sev)
		"heatwave": s = _profile_heatwave(sev)
		"storm_surge": s = _profile_storm_surge(sev)
		"flooding": s = _profile_flooding(sev)
		"geomagnetic_storm", "blackout": s = HazardState.blank()
		"blizzard": s = _profile_blizzard(sev)
		"ice_storm": s = _profile_ice_storm(sev)
		"cold_snap": s = _profile_cold_snap(sev)
		"hailstorm": s = _profile_hailstorm(sev)
		"thunderstorm": s = _profile_thunderstorm(sev)
		_: return HazardState.blank()
	s["id"] = id
	s["label"] = HazardCatalog.display_name(id)
	s["severity"] = sev
	s["source"] = source
	s["take_cover"] = bool(s["shelter_required"]) and HazardCatalog.shelters_people(id)
	return HazardState.sanitize(s)


## --- severity from measured data ---------------------------------------------
##
## Each `evaluate_*` maps one SAMPLE dict onto a 0..1 severity. The sample is
## assembled by ExtremeWeather from AirQualityService + WeatherService, with
## keys: pm25, pm10, dust, aod, us_aqi, wind_ms, gust_ms, temp_c, rain_mmh,
## humidity_pct, heat_threshold_c, has_aq.
##
## Missing keys read as NAN and yield 0 severity — an offline site raises no
## hazards rather than false ones.

## Saltation threshold: the 10 m wind speed at which loose dry soil begins to
## move and lift dust at all. Bagnold (1941) and Shao (2008) put it near
## 6-8 m/s for erodible surfaces; below it, airborne dust is transported from
## elsewhere rather than raised locally.
const DUST_SALTATION_WIND_MS := 7.0
## Wind at which local dust lofting is fully developed.
const DUST_FULL_WIND_MS := 22.0

## Dust concentration (ug/m3) mapping to full severity. Matches DUST_PM10_MAX so
## the measured path and the forced/preview path agree at the top of the scale.
const DUST_CONC_FULL := 15000.0

## Recent rainfall that suppresses dust entirely — wet ground does not lift.
const DUST_RAIN_SUPPRESS_MMH := 0.4

## Fine-mode fraction (PM2.5 / PM10) separating smoke from dust. Biomass smoke
## is overwhelmingly fine (typically 0.7-0.9); mineral dust is coarse-dominated
## (0.15-0.4). This ratio is how a smoke evaluator avoids firing on a dust storm
## and vice versa, using data both events push in the same direction.
const FINE_FRACTION_SMOKE := 0.6
const FINE_FRACTION_DUST := 0.4

## Beaufort-scale wind bands. 17 m/s is Beaufort 8 ("gale", twigs break, walking
## impeded); 25 m/s is Beaufort 10 ("storm", structural damage). NWS High Wind
## Warning criteria sit in between (sustained 18 m/s or gusts 26 m/s).
const WIND_DAMAGE_ONSET_MS := 17.0
const WIND_DAMAGE_FULL_MS := 25.0
const GUST_DAMAGE_ONSET_MS := 22.0
const GUST_DAMAGE_FULL_MS := 33.0
## Severity over which a damaging-winds event's LOOK floor eases in (see
## _profile_damaging_winds; HazardState wind_look_floor_ms).
const LOOK_FLOOR_RAMP_SEV := 0.2

## Heat severity is measured against the SITE's own threshold, not an absolute:
## 38 C is a heatwave in Portland and an ordinary Tuesday in Phoenix. The
## director supplies `heat_threshold_c` from local climatology; this is the
## fallback when it has none.
const FLOOD_WET_M := 0.1
const FLOOD_NEAR_M := 200.0
const HEAT_THRESHOLD_DEFAULT_C := 35.0
const HEAT_FULL_OVERSHOOT_C := 12.0


static func evaluate(id: String, sample: Dictionary) -> float:
	match id:
		"wildfire_smoke": return evaluate_wildfire_smoke(sample)
		"dust_storm": return evaluate_dust_storm(sample)
		"damaging_winds": return evaluate_damaging_winds(sample)
		"heatwave": return evaluate_heatwave(sample)
		"storm_surge": return evaluate_storm_surge(sample)
		"flooding": return evaluate_flooding(sample)
		"geomagnetic_storm": return evaluate_geomagnetic_storm(sample)
		"blackout": return evaluate_blackout(sample)
		"blizzard": return evaluate_blizzard(sample)
		"ice_storm": return evaluate_ice_storm(sample)
		"cold_snap": return evaluate_cold_snap(sample)
		"hailstorm": return evaluate_hailstorm(sample)
		"thunderstorm": return evaluate_thunderstorm(sample)
	return 0.0


## Smoke severity from particulate load, gated on the aerosol actually being
## FINE-mode. Without that gate a haboob — which pushes PM2.5, PM10 and AOD up
## together — would raise a wildfire-smoke event too, and the player would see
## an orange sky with no fire anywhere.
static func evaluate_wildfire_smoke(sample: Dictionary) -> float:
	var pm25 := _num(sample, "pm25")
	if not is_finite(pm25) or pm25 <= 0.0:
		return _fire_smoke(sample)
	var sev := clampf(pm25 / SMOKE_PM25_MAX, 0.0, 1.0)
	# Undo the display curve so severity round-trips through _profile_wildfire_smoke.
	sev = pow(sev, 1.0 / 1.4)

	var fine := _fine_fraction(sample)
	if is_finite(fine):
		# Coarse-dominated aerosol is dust, not smoke: fade this hazard out
		# rather than switching it off abruptly, so a mixed event reads as both.
		sev *= clampf((fine - FINE_FRACTION_DUST)
			/ maxf(FINE_FRACTION_SMOKE - FINE_FRACTION_DUST, 0.001), 0.0, 1.0)

	# Optical depth corroborates: a PM2.5 spike with no AOD rise is a
	# ground-level inversion, not a plume overhead.
	var aod := _num(sample, "aod")
	if is_finite(aod) and aod >= 0.0:
		sev *= clampf(0.55 + aod / SMOKE_AOD_MAX, 0.0, 1.0)
	return maxf(clampf(sev, 0.0, 1.0), _fire_smoke(sample))


## The smoke of a wildfire worked out by WildfireSpread (`fire_smoke`, 0..1). A front within 1500 m
## (`fire_front_m`) is a hazard whichever way the smoke goes: from 0.1 there to 0.5 at 500 m.
## 0 with no fire: a sample without the keys is unchanged.
static func _fire_smoke(sample: Dictionary) -> float:
	var fs := _num(sample, "fire_smoke")
	if not is_finite(fs) or fs < 0.0:
		return 0.0
	var fm := _num(sample, "fire_front_m")
	if is_finite(fm) and fm < WildfirePlan.FRONT_NEAR_M:
		fs = maxf(fs, remap(clampf(fm, 500.0, WildfirePlan.FRONT_NEAR_M), 500.0, WildfirePlan.FRONT_NEAR_M, 0.5, 0.1))
	return clampf(fs, 0.0, 1.0)


## Dust severity: the WORSE of the measured dust (air-quality data, below) and
## dust raised by the local wind on dry ground (evaluate_wind_dust). The
## air-quality layer only covers CAMS's ~99-day window, so without the wind
## layer a windy desert site never got dusty at all.
static func evaluate_dust_storm(sample: Dictionary) -> float:
	return maxf(evaluate_measured_dust(sample), evaluate_wind_dust(sample))


## --- wind-blown dust ----------------------------------------------------------
##
## Dust raised LOCALLY by the wind, from nothing but the hourly weather: 10 m
## wind above a threshold, on ground that has not been rained on recently. The
## player's rule (2026-10-21): "when the windspeed is more than 10 mph it should
## start to get dusty, unless it has rained within 24 h". Both numbers are
## prefs (ExtremeWeatherPrefs) that the director copies into the sample.

## 10 mph in m/s (exact: 1 mph = 0.44704 m/s). Below the textbook saltation
## threshold for bare loose soil (6-8 m/s, Bagnold 1941), which is the point:
## a disturbed playa and a dirt road loft dust well before an undisturbed crust.
const WIND_DUST_THRESHOLD_MS := 4.4704
const MPH_TO_MS := 0.44704
## Wind at which the wind-blown layer is fully developed (~45 mph).
const WIND_DUST_FULL_MS := 20.0
## Hours of dry weather wind-blown dust needs, and the rain that resets it:
## 0.1 mm is the resolution of the hourly precipitation data, i.e. "any
## measurable rain".
const WIND_DUST_DRY_HOURS := 24.0
const WIND_DUST_RAIN_NOW_MMH := 0.5
const WIND_DUST_RAIN_TRACE_MM := 0.1
## Annual rainfall below which ground counts as fully dust-prone: 250 mm is the
## conventional desert threshold (the Koppen BW / UNESCO arid band). At
## DUST_WET_PRECIP_MM a damp, vegetated site raises a fifth as much.
const DUST_ARID_PRECIP_MM := 250.0
const DUST_WET_PRECIP_MM := 1000.0
const DUST_WET_GROUND_FACTOR := 0.2


## 0..1 severity of wind-blown dust. Sample keys: wind_ms, rain_prev_mm (rain
## summed over the dry window, current hour included), and optionally
## dust_wind_threshold_ms and dust_ground (0..1 erodibility, 1 = desert).
## Missing wind or a missing rain history reads as NO dust — an offline site
## must not invent a storm.
##
## Shape: vertical dust flux grows roughly with the CUBE of the wind above the
## threshold (Bagnold 1941; Gillette & Passi 1988: F ~ u^3 (1 - (ut/u)^2)).
## The flux, normalised at WIND_DUST_FULL_MS, stands in for the airborne
## concentration, and severity is that ratio through the inverse of the dust
## profile's PM10 curve — so the visibility the player sees follows the flux.
## Just past 10 mph that is a light haze (severity ~0.1); 30 mph is a real
## storm (~0.55); 45 mph and above is the full wall.
static func evaluate_wind_dust(sample: Dictionary) -> float:
	var wind := _num(sample, "wind_ms")
	var rain_prev := _num(sample, "rain_prev_mm")
	if not is_finite(wind) or not is_finite(rain_prev):
		return 0.0
	if rain_prev >= WIND_DUST_RAIN_TRACE_MM:
		return 0.0
	# The sum above is per whole hour: rain falling now wets the ground as well.
	if _num(sample, "rain_mmh") >= WIND_DUST_RAIN_NOW_MMH:
		return 0.0
	# A tornado is a whirl a few hundred metres wide, not dust over the whole site.
	if bool(sample.get("vortex", false)):
		return 0.0
	var ut := _num(sample, "dust_wind_threshold_ms")
	if not is_finite(ut) or ut <= 0.0:
		ut = WIND_DUST_THRESHOLD_MS
	if wind <= ut:
		return 0.0
	var ground := _num(sample, "dust_ground")
	if not is_finite(ground):
		ground = 1.0
	ground = clampf(ground, 0.0, 1.0)
	if ground <= 0.0:
		return 0.0
	var full := maxf(WIND_DUST_FULL_MS, ut + 1.0)
	var flux := _dust_flux(wind, ut) / maxf(_dust_flux(full, ut), 0.000001)
	flux = clampf(flux * ground, 0.0, 1.0)
	return clampf(pow(flux, 1.0 / DUST_PM10_EXPONENT), 0.0, 1.0)


static func _dust_flux(u: float, ut: float) -> float:
	if u <= ut:
		return 0.0
	return u * u * u * (1.0 - (ut * ut) / (u * u))


## Erodibility of the site's ground from its annual rainfall: 1.0 for a desert
## (Bombay Beach, ~70 mm), falling to DUST_WET_GROUND_FACTOR for a wet,
## vegetated site (Mount Vernon, ~900 mm) — the same wind lofts far less dust
## off grass and forest litter than off a dry playa. NAN (unknown) = 1.0.
static func dust_ground_factor(annual_precip_mm: float) -> float:
	if not is_finite(annual_precip_mm):
		return 1.0
	var t := clampf((annual_precip_mm - DUST_ARID_PRECIP_MM)
		/ (DUST_WET_PRECIP_MM - DUST_ARID_PRECIP_MM), 0.0, 1.0)
	return lerpf(1.0, DUST_WET_GROUND_FACTOR, t)


## Rain summed over the `hours` before (and including) `abs_hours`, from a
## callable (abs_hours -> mm/h). One sample per hour; pure in its inputs, so the
## dry-ground gate scrubs backwards like everything else. NAN when no sample in
## the window has data.
static func rain_in_window(rain_at: Callable, abs_hours: float, hours: float) -> float:
	var n := maxi(int(ceil(hours)), 1)
	var total := 0.0
	var any := false
	for k in n + 1:
		var r := float(rain_at.call(abs_hours - float(k)))
		if not is_finite(r):
			continue
		any = true
		total += maxf(r, 0.0)
	return total if any else NAN


## Measured dust needs BOTH airborne dust and wind to raise it — and dies on wet
## ground. Concentration alone would fire on transported Saharan dust aloft on a
## still day, which is a hazy sky, not a dust storm.
static func evaluate_measured_dust(sample: Dictionary) -> float:
	var dust := _num(sample, "dust")
	# `dust` is a global-model-only field; fall back to the coarse fraction of
	# PM10 where CAMS Europe does not supply it.
	if not is_finite(dust):
		var pm10 := _num(sample, "pm10")
		var pm25 := _num(sample, "pm25")
		if is_finite(pm10) and is_finite(pm25):
			dust = maxf(pm10 - pm25, 0.0)
	if not is_finite(dust) or dust <= 0.0:
		return 0.0

	var conc := clampf(dust / DUST_CONC_FULL, 0.0, 1.0)
	conc = pow(conc, 1.0 / DUST_PM10_EXPONENT)

	var wind := _num(sample, "wind_ms")
	var wind_gate := 1.0
	if is_finite(wind):
		wind_gate = clampf(
			(wind - DUST_SALTATION_WIND_MS)
				/ maxf(DUST_FULL_WIND_MS - DUST_SALTATION_WIND_MS, 0.001),
			0.0, 1.0)
		# Transported dust aloft still hazes the sky without local lofting, so
		# the gate floors rather than zeroes.
		wind_gate = lerpf(0.25, 1.0, wind_gate)

	var rain := _num(sample, "rain_mmh")
	var wet_gate := 1.0
	if is_finite(rain) and rain > 0.0:
		wet_gate = clampf(1.0 - rain / DUST_RAIN_SUPPRESS_MMH, 0.0, 1.0)

	# Coarse-mode check, the mirror of the smoke gate.
	var fine := _fine_fraction(sample)
	var coarse_gate := 1.0
	if is_finite(fine):
		coarse_gate = clampf((FINE_FRACTION_SMOKE - fine)
			/ maxf(FINE_FRACTION_SMOKE - FINE_FRACTION_DUST, 0.001), 0.0, 1.0)

	return clampf(conc * wind_gate * wet_gate * coarse_gate, 0.0, 1.0)


## Wind damage from the WORSE of sustained speed and gusts. Gusts are what
## actually break things, and they are the channel nothing in this project read
## until now.
## Storm surge from the Coast's total water level (`twl_m`, DEM datum) and
## the flood thresholds in the same datum (CoastSurge.severity: rising from
## 0.3 m under minor flooding to 0.35 at minor, 0.65 moderate, 1.0 major).
## 0 without a sea — the climatology layer never invents a surge.
static func evaluate_storm_surge(sample: Dictionary) -> float:
	if not sample.has("twl_m"):
		return 0.0
	return CoastSurge.severity(float(sample["twl_m"]), float(sample.get("flood_minor_m", NAN)),
		float(sample.get("flood_moderate_m", NAN)), float(sample.get("flood_major_m", NAN)))


## Flooding from the world's own flood water (F-048 slice 9): `flood_depth_m` over the site and
## `flood_near_m`, the distance to flooded ground (only given within 300 m). 0.35 at 0.1 m, 0.65 at
## 0.5 m, 1.0 at 1.5 m (knees of an ESTIMATE: ankle deep is a nuisance, a half metre moves a car, a
## metre and a half is a danger to a building); a dry site with water within 200 m reads 0.15 to 0.3.
## Never from an alert and never invented: no water, no hazard.
static func evaluate_flooding(sample: Dictionary) -> float:
	var depth := _num(sample, "flood_depth_m")
	if is_finite(depth) and depth > FLOOD_WET_M:
		if depth < 0.5:
			return lerpf(0.35, 0.65, (depth - FLOOD_WET_M) / (0.5 - FLOOD_WET_M))
		return lerpf(0.65, 1.0, clampf((depth - 0.5) / 1.0, 0.0, 1.0))
	var near := _num(sample, "flood_near_m")
	if is_finite(near) and near < FLOOD_NEAR_M:
		return lerpf(0.3, 0.15, clampf(near / FLOOD_NEAR_M, 0.0, 1.0))
	return 0.0


## A solar storm from the planetary Kp index (`kp`, with `kp_source`): SolarStormEvent.severity_of_kp
## (0 below Kp 4.5, 1.0 at Kp 9). An ASSUMED Kp (no data for that time) never makes a storm.
static func evaluate_geomagnetic_storm(sample: Dictionary) -> float:
	if str(sample.get("kp_source", "assumed")) == "assumed":
		return 0.0
	var kp := _num(sample, "kp")
	return SolarStormEvent.severity_of_kp(kp) if is_finite(kp) else 0.0


## The grid failure (`grid_down`, 0..1: the world's solar storm records).
static func evaluate_blackout(sample: Dictionary) -> float:
	var g := _num(sample, "grid_down")
	return clampf(g, 0.0, 1.0) if is_finite(g) else 0.0


static func evaluate_damaging_winds(sample: Dictionary) -> float:
	var wind := _num(sample, "wind_ms")
	var gust := _num(sample, "gust_ms")
	var s_wind := 0.0
	var s_gust := 0.0
	if is_finite(wind):
		s_wind = clampf((wind - WIND_DAMAGE_ONSET_MS)
			/ maxf(WIND_DAMAGE_FULL_MS - WIND_DAMAGE_ONSET_MS, 0.001), 0.0, 1.0)
	if is_finite(gust):
		s_gust = clampf((gust - GUST_DAMAGE_ONSET_MS)
			/ maxf(GUST_DAMAGE_FULL_MS - GUST_DAMAGE_ONSET_MS, 0.001), 0.0, 1.0)
	return maxf(s_wind, s_gust)


## Heat severity relative to the SITE's own climatology, so the same absolute
## temperature is an emergency in one place and unremarkable in another.
## Humidity raises it: the body sheds heat by evaporation, so humid heat is
## physiologically worse at equal temperature (the basis of the heat index,
## NWS/Rothfusz 1990).
static func evaluate_heatwave(sample: Dictionary) -> float:
	var t := _num(sample, "temp_c")
	if not is_finite(t):
		return 0.0
	var threshold := _num(sample, "heat_threshold_c")
	if not is_finite(threshold):
		threshold = HEAT_THRESHOLD_DEFAULT_C
	var sev := clampf((t - threshold) / HEAT_FULL_OVERSHOOT_C, 0.0, 1.0)
	if sev <= 0.0:
		return 0.0
	var rh := _num(sample, "humidity_pct")
	if is_finite(rh) and rh > 40.0:
		sev *= lerpf(1.0, 1.35, clampf((rh - 40.0) / 50.0, 0.0, 1.0))
	return clampf(sev, 0.0, 1.0)


## The wind chill only `share` of these hours are colder than (NAN for none).
static func cold_site_threshold(chills: PackedFloat32Array, share: float = COLD_SITE_SHARE) -> float:
	if chills.is_empty():
		return NAN
	var c := chills.duplicate()
	c.sort()
	return c[clampi(int(floorf(share * c.size())), 0, c.size() - 1)]


## --- winter and convective hazards (F-048 slice 1a) ---------------------------
##
## Rules and consequences only: the whiteout, hail and glaze LOOK is slice 1b.
## Every function here is pure in its sample, with no state, no timer and no
## randomness, so each scrubs backwards. A missing driver reads NAN and gives 0:
## nothing is invented. Sample keys added to the ones listed at the top of this
## file: snow_cm_h, snow_depth_m, ice_mm (see ice_accretion_mm), cold_threshold_c,
## wcode, cape, li, fzl_m, showers_mmh, dew_c, cloud_low, doy, lat_deg,
## local_hour, severe_alert (an SV alert covers this instant).

## NWS blizzard: sustained wind or FREQUENT gusts of 35 mph (15.6 m/s) or more,
## with considerable falling or blowing snow reducing visibility to under a
## quarter mile (400 m) for 3 hours or more (NWS Directive 10-513). Open-Meteo
## gives an hourly mean wind and the hour's PEAK gust, so a gust counts at
## BLIZZARD_GUST_WEIGHT of itself (estimate).
const BLIZZARD_WIND_NWS_MS := 15.6
## Wind at which snow starts to blow at all. Li & Pomeroy (1997) put the
## 10 m threshold for dry snow near 7-8 m/s. Not a data-sheet value for any
## one site: an estimate for the start of the ramp.
const BLIZZARD_WIND_ONSET_MS := 8.0
## Wind at which the wind term is full (estimate; ~49 mph).
const BLIZZARD_WIND_FULL_MS := 22.0
## Wind term at the NWS criterion: a warning-level blizzard (estimate).
const BLIZZARD_AT_NWS := 0.7
const BLIZZARD_GUST_WEIGHT := 0.8
## Fresh snow, cm/h, that is a full supply of falling snow (estimate; NWS
## calls 1 in/h = 2.5 cm/h heavy snow; blowing snow supplies the rest).
const BLIZZARD_SNOW_FULL_CM_H := 1.5
## Ground blizzard: settled snow at least 10 cm deep and air at or below -3 C
## (dry snow, estimate) can blow with no snow falling, but only part as thick.
const BLOWING_SNOW_MIN_DEPTH_M := 0.10
const BLOWING_SNOW_MAX_TEMP_C := -3.0
const BLOWING_SNOW_CAP := 0.6
## Visibility at warning level: a quarter mile (NWS blizzard definition).
const BLIZZARD_VIS_WARN_M := 400.0
const BLIZZARD_VIS_FULL_M := 100.0

## Open-Meteo: "7 cm of snow = 10 mm of water", i.e. 0.7 cm of snowfall per mm.
const SNOW_CM_PER_MM_WATER := 0.7

## Ice storm. The NWS Ice Storm Warning criterion is ice accretion of 1/4 inch
## (6.35 mm) or more; the Sperry-Piltz Ice Accumulation index calls 1/2 inch
## widespread damage. Accretion is a pure function of the previous
## ICE_WINDOW_H hours (ice_accretion_mm), never a stored total.
const ICE_WINDOW_H := 36
## Ice as a share of the freezing liquid precipitation (estimate: a horizontal
## surface keeps nearly all of it, a wire or branch well under half; Jones 1998).
const ICE_ACCRETION_FRACTION := 0.5
## Ice lost per degree-hour above freezing, mm (estimate).
const ICE_MELT_MM_PER_C_H := 0.25
## Freezing rain needs air at or below this, C (estimate: a degree above the
## wet-bulb test, as the surface can be colder than the 2 m air). Below
## ICE_MIN_AIR_C the precipitation is overwhelmingly snow or ice pellets.
const ICE_MAX_AIR_C := 1.5
const ICE_MIN_AIR_C := -10.0
## A model that says freezing rain/drizzle (WMO 56, 57, 66, 67) is believed up
## to this air temperature, C.
const ICE_CODE_MAX_AIR_C := 3.0
const ICE_ONSET_MM := 0.5
const ICE_WARNING_MM := 6.35
const ICE_FULL_MM := 12.7
## Severity at the NWS warning amount (estimate).
const ICE_AT_WARNING := 0.65

## Cold snap, judged against the SITE's winters (a mirror of the heatwave's
## site threshold) and against absolute frostbite danger. Wind chill is the
## NWS / Environment Canada 2001 formula (valid at or below 10 C and above
## 4.8 km/h). The site threshold is the wind chill only COLD_SITE_SHARE of the
## site's year is colder than (the director supplies it). A percentile, not the
## year's coldest hour: measured from the coldest hour, every year peaked at the
## same severity and Houston's February 2021 read like a frosty night in Portugal.
const COLD_SITE_SHARE := 0.02
const COLD_THRESHOLD_DEFAULT_C := -20.0
const COLD_FULL_UNDERSHOOT_C := 15.0
## Cold only counts below freezing: a tropical site's coolest night is not a
## cold snap, however unusual for it.
const COLD_REL_MAX_C := 0.0
## Environment Canada: frostbite risk in 30 minutes starts near a wind chill of
## -28 C; -48 C is frostbite in about 2 minutes.
const COLD_FROSTBITE_C := -28.0
const COLD_EXTREME_C := -48.0
## However unusual the cold is for the site, it is only as bad as the cold itself:
## the cap climbs from this at a wind chill of 0 C to 1 at the frostbite line
## (estimate). A first frost in the desert is a light cold snap, not a deadly one.
const COLD_CAP_AT_FREEZING := 0.15

## Thunderstorm. Evidence only: weather code 95/96/99 (forecast window), or the
## CloudDeck convective call (CAPE and lifted index when they exist, else its
## cautious rain-rate proxy on an archive day). Severity by evidence (estimates):
const THUNDER_CODE_SEV := {95: 0.5, 96: 0.7, 99: 0.9}
const THUNDER_CAPE_SCALE := 0.8
## An archive day has no CAPE or code, so a proxy storm is only ever modest.
const THUNDER_PROXY_CAP := 0.35
## The NWS Severe Thunderstorm criterion: gusts of 58 mph (25.9 m/s).
const THUNDER_SEVERE_GUST_MS := 25.9
const THUNDER_GUST_ONSET_MS := 15.0

## Hail. SV warnings never raise it (they are the thunderstorm). Measured
## evidence: weather code 96 (hail) or 99 (heavy hail), or CAPE of at least
## HAIL_CAPE_ONSET_J with convective rain. Large hail needs strong instability
## (about 2000 J/kg and more; Johnson & Sugden 2014 reviews it); the numbers are
## estimates. An SV warning in force eases the CAPE onset.
const HAIL_CODE_SEV := {96: 0.45, 99: 0.8}
const HAIL_CAPE_ONSET_J := 1500.0
const HAIL_CAPE_ONSET_ALERT_J := 1000.0
const HAIL_CAPE_SPAN_J := 3000.0
const HAIL_CAPE_MAX_SEV := 0.8
## Freezing level (Open-Meteo gives it above SEA level): above this, hail has a
## long warm layer to melt in and counts for less (estimate).
const HAIL_FZL_FULL_M := 3500.0
const HAIL_FZL_SPAN_M := 3000.0
const HAIL_FZL_MIN_FACTOR := 0.3
## Rain that makes CAPE a storm and not a quiet unstable day, mm/h (estimate).
const HAIL_RAIN_MIN_MMH := 1.0


## Stull (2011), "Wet-Bulb Temperature from Relative Humidity and Air
## Temperature", J. Appl. Meteor. Climatol. 50: within 0.3 C for RH 5-99 % and
## T -20..50 C at sea-level pressure. T in C, RH in percent.
static func wet_bulb_c(t_c: float, rh_pct: float) -> float:
	if not is_finite(t_c) or not is_finite(rh_pct):
		return NAN
	var rh := clampf(rh_pct, 5.0, 99.0)
	return t_c * atan(0.151977 * sqrt(rh + 8.313659)) + atan(t_c + rh) \
		- atan(rh - 1.676331) + 0.00391838 * pow(rh, 1.5) * atan(0.023101 * rh) - 4.686035


## NWS / Environment Canada wind chill (2001): 13.12 + 0.6215 T - 11.37 V^0.16
## + 0.3965 T V^0.16, T in C, V in km/h at 10 m. Only defined for T <= 10 C and
## V > 4.8 km/h; elsewhere the air temperature itself. NAN wind = calm.
static func wind_chill_c(t_c: float, wind_ms: float) -> float:
	if not is_finite(t_c):
		return NAN
	var v := wind_ms * 3.6 if is_finite(wind_ms) else 0.0
	if t_c > 10.0 or v <= 4.8:
		return t_c
	var vp := pow(v, 0.16)
	return 13.12 + 0.6215 * t_c - 11.37 * vp + 0.3965 * t_c * vp


## Blizzard = a wind term times a snow term. A windless snowfall is not a
## blizzard (term 0), and neither is wind with nothing to blow.
static func evaluate_blizzard(sample: Dictionary) -> float:
	var wind := _num(sample, "wind_ms")
	if not is_finite(wind):
		return 0.0
	var gust := _num(sample, "gust_ms")
	var eff := wind
	if is_finite(gust):
		eff = maxf(wind, gust * BLIZZARD_GUST_WEIGHT)
	var wterm := 0.0
	if eff > BLIZZARD_WIND_ONSET_MS:
		if eff <= BLIZZARD_WIND_NWS_MS:
			wterm = BLIZZARD_AT_NWS * (eff - BLIZZARD_WIND_ONSET_MS) \
				/ (BLIZZARD_WIND_NWS_MS - BLIZZARD_WIND_ONSET_MS)
		else:
			wterm = lerpf(BLIZZARD_AT_NWS, 1.0, clampf((eff - BLIZZARD_WIND_NWS_MS)
				/ (BLIZZARD_WIND_FULL_MS - BLIZZARD_WIND_NWS_MS), 0.0, 1.0))
	if wterm <= 0.0:
		return 0.0
	var snow := 0.0
	var falling := _num(sample, "snow_cm_h")
	if is_finite(falling) and falling > 0.0:
		snow = clampf(falling / BLIZZARD_SNOW_FULL_CM_H, 0.0, 1.0)
	var depth := _num(sample, "snow_depth_m")
	var t := _num(sample, "temp_c")
	if is_finite(depth) and is_finite(t) and depth >= BLOWING_SNOW_MIN_DEPTH_M \
			and t <= BLOWING_SNOW_MAX_TEMP_C:
		snow = maxf(snow, BLOWING_SNOW_CAP)
	return clampf(wterm * snow, 0.0, 1.0)


## Is liquid precipitation freezing on contact at this hour? A model's own
## freezing rain / drizzle code is believed to ICE_CODE_MAX_AIR_C; otherwise the
## wet-bulb (air temperature when humidity is missing) must be at or below 0 C
## while the air is within [ICE_MIN_AIR_C, ICE_MAX_AIR_C].
static func freezing_hour(t_c: float, rh_pct: float, zr_code: bool) -> bool:
	if not is_finite(t_c):
		return false
	if zr_code:
		return t_c <= ICE_CODE_MAX_AIR_C
	if t_c < ICE_MIN_AIR_C or t_c > ICE_MAX_AIR_C:
		return false
	var tw := wet_bulb_c(t_c, rh_pct)
	if not is_finite(tw):
		tw = t_c
	return tw <= 0.0


## One hour's contribution to ice: Vector2(ice added mm, degrees above 0 C).
## Liquid precipitation = total precipitation less the water in the snowfall
## (snowfall cm / 0.7). With no snowfall reading and no freezing-rain code the
## liquid is unknown and counts as none: NOTHING is invented from a total.
static func ice_hour_terms(precip_mm: float, snow_cm: float, t_c: float,
		rh_pct: float, wcode: float) -> Vector2:
	if not is_finite(t_c):
		return Vector2.ZERO
	var melt := maxf(t_c, 0.0)
	if not is_finite(precip_mm) or precip_mm <= 0.0:
		return Vector2(0.0, melt)
	var code := int(wcode) if is_finite(wcode) else -1
	var zr := code == 56 or code == 57 or code == 66 or code == 67
	var liquid := 0.0
	if zr:
		liquid = precip_mm
	elif is_finite(snow_cm):
		liquid = maxf(precip_mm - maxf(snow_cm, 0.0) / SNOW_CM_PER_MM_WATER, 0.0)
	if liquid <= 0.0 or not freezing_hour(t_c, rh_pct, zr):
		return Vector2(0.0, melt)
	return Vector2(liquid * ICE_ACCRETION_FRACTION, melt)


## Ice on the surfaces now, mm, from the hourly terms OLDEST FIRST (the director
## supplies the last ICE_WINDOW_H + 1 hours, the current one last). Melt is
## taken before an hour's ice is added; the total never goes under 0.
static func ice_accretion_mm(terms: Array) -> float:
	var ice := 0.0
	for tv: Variant in terms:
		var v: Vector2 = tv if tv is Vector2 else Vector2.ZERO
		ice = maxf(ice - v.y * ICE_MELT_MM_PER_C_H, 0.0) + maxf(v.x, 0.0)
	return ice


## Ice storm severity from the accretion `ice_mm`: 0 under ICE_ONSET_MM, 0.65 at
## the NWS warning amount (1/4 in), 1.0 at 1/2 in. A missing amount is 0.
static func evaluate_ice_storm(sample: Dictionary) -> float:
	var ice := _num(sample, "ice_mm")
	if not is_finite(ice) or ice <= ICE_ONSET_MM:
		return 0.0
	if ice <= ICE_WARNING_MM:
		return ICE_AT_WARNING * (ice - ICE_ONSET_MM) / (ICE_WARNING_MM - ICE_ONSET_MM)
	return lerpf(ICE_AT_WARNING, 1.0,
		clampf((ice - ICE_WARNING_MM) / (ICE_FULL_MM - ICE_WARNING_MM), 0.0, 1.0))


## Cold snap: the wind chill against the site's own cold threshold, and only
## below freezing; absolute frostbite danger lifts it (never lowers it).
static func evaluate_cold_snap(sample: Dictionary) -> float:
	var t := _num(sample, "temp_c")
	if not is_finite(t):
		return 0.0
	var chill := wind_chill_c(t, _num(sample, "wind_ms"))
	if not is_finite(chill) or chill > COLD_REL_MAX_C:
		return 0.0
	var thr := _num(sample, "cold_threshold_c")
	if not is_finite(thr):
		thr = COLD_THRESHOLD_DEFAULT_C
	thr = minf(thr, COLD_REL_MAX_C)
	var rel := clampf((thr - chill) / COLD_FULL_UNDERSHOOT_C, 0.0, 1.0)
	if rel <= 0.0:
		return 0.0
	rel = minf(rel, lerpf(COLD_CAP_AT_FREEZING, 1.0, clampf(chill / COLD_FROSTBITE_C, 0.0, 1.0)))
	var danger := clampf((COLD_FROSTBITE_C - chill) / (COLD_FROSTBITE_C - COLD_EXTREME_C), 0.0, 1.0)
	return maxf(rel, danger)


## The sample as CloudDeck's convective rule wants it (so thunderstorms and the
## storm clouds in the sky are one decision).
static func _convective_input(sample: Dictionary) -> Dictionary:
	return {
		"t_c": _num(sample, "temp_c"), "td_c": _num(sample, "dew_c"),
		"precip_mmh": _num(sample, "rain_mmh"), "showers_mmh": _num(sample, "showers_mmh"),
		"cc_low": _num(sample, "cloud_low"), "cape": _num(sample, "cape"),
		"li": _num(sample, "li"), "wcode": _num(sample, "wcode"),
		"doy": _num(sample, "doy"), "lat_deg": _num(sample, "lat_deg"),
		"local_hour": _num(sample, "local_hour"),
	}


## Thunderstorm severity from evidence: the weather code, else CloudDeck's
## convective call (CAPE / lifted index, or the rain-rate proxy capped at
## THUNDER_PROXY_CAP). Strong gusts inside it lift it toward the NWS severe
## criterion (58 mph). No evidence = 0, however windy.
static func evaluate_thunderstorm(sample: Dictionary) -> float:
	var call := CloudDeck.convective_call(_convective_input(sample))
	if not bool(call.get("cb", false)):
		return 0.0
	var wc := _num(sample, "wcode")
	var code := int(wc) if is_finite(wc) else -1
	var sev := 0.0
	if THUNDER_CODE_SEV.has(code):
		sev = float(THUNDER_CODE_SEV[code])
	elif bool(call.get("model_conv", false)):
		sev = float(call.get("level", 0.0)) * THUNDER_CAPE_SCALE
	else:
		sev = minf(float(call.get("level", 0.0)) * THUNDER_CAPE_SCALE, THUNDER_PROXY_CAP)
	if sev <= 0.0:
		return 0.0
	var gust := _num(sample, "gust_ms")
	if is_finite(gust) and gust > THUNDER_GUST_ONSET_MS:
		var g := clampf((gust - THUNDER_GUST_ONSET_MS) / (THUNDER_SEVERE_GUST_MS - THUNDER_GUST_ONSET_MS), 0.0, 1.0)
		sev = maxf(sev, lerpf(0.3, 0.8, g))
	return clampf(sev, 0.0, 1.0)


## Hail severity from measured evidence only (see the constants). A warning
## alone never gets here: the catalog gives hail no VTEC codes.
static func evaluate_hailstorm(sample: Dictionary) -> float:
	var sev := 0.0
	var wc := _num(sample, "wcode")
	var code := int(wc) if is_finite(wc) else -1
	if HAIL_CODE_SEV.has(code):
		sev = float(HAIL_CODE_SEV[code])
	var cape := _num(sample, "cape")
	if is_finite(cape):
		var rain := maxf(_num(sample, "rain_mmh") if is_finite(_num(sample, "rain_mmh")) else 0.0, 0.0)
		var showers := maxf(_num(sample, "showers_mmh") if is_finite(_num(sample, "showers_mmh")) else 0.0, 0.0)
		if rain >= HAIL_RAIN_MIN_MMH or showers > 0.0:
			var onset := HAIL_CAPE_ONSET_ALERT_J if bool(sample.get("severe_alert", false)) \
				else HAIL_CAPE_ONSET_J
			if cape >= onset:
				var s := clampf((cape - onset) / HAIL_CAPE_SPAN_J, 0.0, 1.0) * HAIL_CAPE_MAX_SEV
				s = maxf(s, 0.15)
				var fzl := _num(sample, "fzl_m")
				if is_finite(fzl):
					s *= clampf(1.0 - (fzl - HAIL_FZL_FULL_M) / HAIL_FZL_SPAN_M,
						HAIL_FZL_MIN_FACTOR, 1.0)
				sev = maxf(sev, s)
	return clampf(sev, 0.0, 1.0)


## PM2.5 / PM10 — the fine-mode fraction that tells smoke from dust. NAN when
## either is missing or PM10 is zero.
static func _fine_fraction(sample: Dictionary) -> float:
	var pm25 := _num(sample, "pm25")
	var pm10 := _num(sample, "pm10")
	if not is_finite(pm25) or not is_finite(pm10) or pm10 <= 0.1:
		return NAN
	return clampf(pm25 / pm10, 0.0, 1.0)


static func _num(sample: Dictionary, key: String) -> float:
	var v := float(sample.get(key, NAN))
	return v if is_finite(v) else NAN


## --- profiles ----------------------------------------------------------------

## Wildfire smoke. The signature look: the sun becomes a dim red disc, the sky
## loses its blue entirely, and the far distance simply stops existing — while
## the scene stays deceptively BRIGHT, because smoke scatters rather than
## absorbs. That last part is why a smoky day feels survivable and PV output
## still collapses.
static func _profile_wildfire_smoke(sev: float) -> Dictionary:
	var s := HazardState.blank()
	var pm25 := SMOKE_PM25_MAX * pow(sev, 1.4)   # slow start, brutal top end
	var aod := SMOKE_AOD_MAX * sev

	s["pm25_ugm3"] = pm25
	s["aqi"] = us_aqi_from_pm25(pm25)
	s["aod"] = aod
	# Smoke-specific extinction efficiency, not the generic dry-fine default —
	# see HazardState.MEE_SMOKE.
	s["visibility_m"] = HazardState.visibility_from_pm25(
		pm25, 1.0, HazardState.MEE_SMOKE)

	# THE LOOK (swapped with dust's on 2026-10-21 — the old smoke colours and
	# low sky tint read as a dust storm, the old dust ones as wildfire). Smoke
	# is a deep layer ALOFT: it takes over the whole dome (low horizon bias,
	# high sky tint) in a grey-brown that browns as it thickens, and the sun
	# becomes a dim red disc. Not a ground layer — haze_layer_m stays 0.
	s["haze_color"] = Color(0.56, 0.48, 0.40).lerp(Color(0.44, 0.32, 0.22), sev)
	s["haze_strength"] = clampf(sev * 1.05, 0.0, 1.0)
	s["sky_tint_strength"] = clampf(sev * 1.25, 0.0, 1.0)
	s["horizon_bias"] = 0.25
	# The disc reddens hard and dims: short wavelengths scatter out of the beam
	# first, which is the whole reason a smoke sun is orange.
	s["sun_tint"] = Color(1.0, 1.0, 1.0).lerp(Color(1.0, 0.34, 0.12), sev)
	s["sun_energy_mult"] = lerpf(1.0, 0.30, sev)
	# A diffused sun is a large soft source, so it blooms MORE even while
	# delivering less energy.
	s["glow_boost"] = sev * 0.9
	s["exposure_offset"] = -0.16 * sev

	s["dni_factor"] = beer_lambert(aod)
	s["ghi_factor"] = lerpf(1.0, 0.55, sev)
	# Forward-scattered light: direct beam collapses into diffuse rather than
	# vanishing, so DHI climbs as DNI falls.
	s["dhi_boost"] = 0.55 * sev

	# No particle system: a drifting-ash emitter reads as sparks at night (or
	# wherever the emissive bloom picks up the grains), which is the wrong
	# image for smoke that is mostly just thick, hazy air — the fog/haze the
	# atmosphere applier already produces carries the whole effect. Leaving
	# particle_kind/particle_density at HazardState.blank()'s "" / 0.0 default
	# is itself the decision, not an oversight.
	# Derived from SEVERITY, not from the AQI. The US index is defined to
	# truncate at 500, which smoke reaches by about 0.6 severity — deriving the
	# gameplay channel from it would make every event from 0.6 upward feel
	# identical to the player and to the NPC work gate. The displayed `aqi`
	# stays truncated because that is what the real index does; this does not.
	s["breath_hazard"] = clampf((sev - 0.15) / 0.85, 0.0, 1.0)
	s["shelter_required"] = sev >= 0.55
	return s


## Dust storm. Optically thicker and far more abrupt than smoke, and — above
## the saltation wind threshold — genuinely self-luminous: sunlight scattered
## inside the dust volume is what makes a haboob glow from within rather than
## reading as brown fog.
static func _profile_dust_storm(sev: float) -> Dictionary:
	var s := HazardState.blank()
	var aod := DUST_AOD_MAX * sev
	# Visibility comes from the same extinction law as smoke, differing only in
	# the aerosol's mass and efficiency — so the two hazards are comparable by
	# construction rather than by two independently tuned curves.
	var pm10 := DUST_PM10_MAX * pow(sev, DUST_PM10_EXPONENT)
	var pm25 := pm10 * DUST_FINE_FRACTION

	s["aod"] = aod
	s["visibility_m"] = HazardState.visibility_from_pm25(
		pm10, 1.0, HazardState.MEE_DUST_COARSE)
	s["pm25_ugm3"] = pm25
	s["aqi"] = us_aqi_from_pm25(pm25)

	# THE LOOK. Swapped with smoke's on 2026-10-21, then rebuilt to the
	# player's whiteout photo: pale grey-beige air that is BRIGHT (diffuse,
	# shadowless light), near objects just visible, and at full strength the
	# sky simply gone. Light dust is a shallow layer hugging the ground (high
	# horizon bias, the sky above still blue); as it thickens the layer deepens
	# and the veil climbs over the whole dome, sun and clouds included. Coarse
	# grains scatter all wavelengths nearly alike, so the sun goes PALE and
	# dim, never red (the smoke signature). No particle system: the player
	# asked for none, and grains read as confetti against a whiteout.
	# Colour, thickness, sky, height and wind streaks are the player's
	# (ExtremeWeatherPrefs dust look) and touch no physics channel.
	ExtremeWeatherPrefs.ensure_loaded()
	var base_col := ExtremeWeatherPrefs.dust_color
	var sky_pref := ExtremeWeatherPrefs.dust_sky
	# A touch darker and warmer as it thickens, never orange.
	s["haze_color"] = base_col.lerp(base_col * Color(0.93, 0.91, 0.88), sev * 0.6)
	s["haze_strength"] = clampf(sev * 1.25, 0.0, 1.0)
	s["sky_tint_strength"] = clampf(sev * 1.3, 0.0, 1.0) * lerpf(0.5, 1.0, sky_pref)
	var climb := smoothstep(0.25, 0.9, sev) * sky_pref
	s["horizon_bias"] = lerpf(0.92, 0.05, climb)
	s["sky_veil"] = smoothstep(0.35, 0.95, sev) * sky_pref
	s["optical_mult"] = ExtremeWeatherPrefs.dust_thickness
	# A haboob front stands ~0.5-1.5 km tall (Phoenix 2011 ~1.5 km); ordinary
	# blowing dust stays in the lowest tens of metres.
	s["haze_layer_m"] = lerpf(30.0, 350.0, sev) * ExtremeWeatherPrefs.dust_height
	s["sun_tint"] = Color(1.0, 1.0, 1.0).lerp(Color(1.0, 0.93, 0.84), sev)
	s["sun_energy_mult"] = lerpf(1.0, 0.16, sev)
	# Bright and flat: the light the beam loses comes back as diffuse.
	s["ambient_mult"] = lerpf(1.0, 1.7, sev)
	s["glow_boost"] = sev * 0.35
	s["exposure_offset"] = 0.12 * sev

	s["dni_factor"] = beer_lambert(aod)
	s["ghi_factor"] = lerpf(1.0, 0.42, sev)
	s["dhi_boost"] = 0.35 * sev

	s["wind_mult"] = lerpf(1.0, 2.0, sev)
	s["gust_mult"] = lerpf(1.0, 2.2, sev)
	s["turbulence"] = sev
	# particle_kind stays "" (no grains, see THE LOOK above); the ground layer
	# (haze_layer_m) is what marks this as dust for the applier.
	s["breath_hazard"] = clampf(sev * 1.1, 0.0, 1.0)
	s["shelter_required"] = sev >= 0.6
	return s


## Damaging winds. Deliberately almost invisible in the atmosphere — wind is not
## a haze — so it reads through motion, turbine shutdown and work stoppage
## instead. The one optical touch is a slight loss of clarity from lofted debris.
static func _profile_damaging_winds(sev: float) -> Dictionary:
	var s := HazardState.blank()
	s["wind_mult"] = lerpf(1.0, 2.6, sev)
	s["gust_mult"] = lerpf(1.0, 3.0, sev)
	s["turbulence"] = sev
	# The LOOK floor (trees and flying leaves only): the wind and gust this
	# severity MEANS by the evaluator's own thresholds, eased in over the first
	# LOOK_FLOOR_RAMP_SEV of severity so it never switches on.
	var look := smoothstep(0.0, LOOK_FLOOR_RAMP_SEV, sev)
	s["wind_look_floor_ms"] = lerpf(WIND_DAMAGE_ONSET_MS, WIND_DAMAGE_FULL_MS, sev) * look
	s["gust_look_floor_ms"] = lerpf(GUST_DAMAGE_ONSET_MS, GUST_DAMAGE_FULL_MS, sev) * look
	s["visibility_m"] = lerpf(HazardState.CLEAR_VISIBILITY_M, 9000.0, sev)
	s["haze_strength"] = 0.12 * sev
	s["haze_color"] = Color(0.60, 0.62, 0.66)
	# Turbines feather and shut down rather than degrade gracefully; the derate
	# is near-total once the hazard is severe.
	s["wind_derate"] = clampf((sev - 0.4) / 0.6, 0.0, 1.0)
	s["shelter_required"] = sev >= 0.7
	return s


## Flooding: the water itself is the FloodSurface and the people stop walking in it; what this adds is
## shelter once it is half a metre deep. NO look fields: the air is clear.
static func _profile_flooding(sev: float) -> Dictionary:
	var s := HazardState.blank()
	s["shelter_required"] = sev >= 0.65
	return s


## Storm surge. The water itself is the Coast's sea plane (the surge is in
## its level); what this adds is the storm round it: blown spray greying the
## distance, stronger wind, and shelter once it is a major flood.
static func _profile_storm_surge(sev: float) -> Dictionary:
	var s := HazardState.blank()
	s["wind_mult"] = lerpf(1.0, 1.6, sev)
	s["gust_mult"] = lerpf(1.0, 1.9, sev)
	s["visibility_m"] = lerpf(HazardState.CLEAR_VISIBILITY_M, 6000.0, sev)
	s["haze_strength"] = 0.22 * sev
	s["haze_color"] = Color(0.70, 0.74, 0.78)
	s["shelter_required"] = sev >= 0.85
	return s


## Visibility through falling and blowing snow, m: 400 m (a quarter mile, the
## NWS blizzard definition) at severity BLIZZARD_AT_NWS, 100 m at 1.0, and a
## smooth log-linear fall from clear air below it. Optics only, kept sober: the
## drifting-snow look is slice 1b.
static func _whiteout_visibility(sev: float) -> float:
	var clear := HazardState.CLEAR_VISIBILITY_M
	if sev <= 0.0:
		return clear
	if sev < BLIZZARD_AT_NWS:
		return clear * pow(BLIZZARD_VIS_WARN_M / clear, sev / BLIZZARD_AT_NWS)
	return BLIZZARD_VIS_WARN_M * pow(BLIZZARD_VIS_FULL_M / BLIZZARD_VIS_WARN_M,
		(sev - BLIZZARD_AT_NWS) / (1.0 - BLIZZARD_AT_NWS))


## Blizzard. Cold, windy and nearly opaque with snow. Consequences: cold
## (thermal_stress < 0), shelter, a little extra wind (the measured wind is
## already high), the look-only wind floors, and a modest turbine derate for
## rime. NO energy factors: measured sunshine already holds the cloud and snow.
static func _profile_blizzard(sev: float) -> Dictionary:
	var s := HazardState.blank()
	s["thermal_stress"] = -0.6 * sev
	s["visibility_m"] = _whiteout_visibility(sev)
	# THE LOOK (slice 1b, WinterLook): white air, the sky closed, snow in the
	# air and on everything, a drift streaming over the ground. Look only.
	s.merge(WinterLook.blizzard(sev), true)
	s["wind_mult"] = lerpf(1.0, 1.15, sev)
	s["gust_mult"] = lerpf(1.0, 1.3, sev)
	s["turbulence"] = 0.5 * sev
	var look := smoothstep(0.0, LOOK_FLOOR_RAMP_SEV, sev)
	s["wind_look_floor_ms"] = lerpf(BLIZZARD_WIND_ONSET_MS, BLIZZARD_WIND_FULL_MS, sev) * look
	s["gust_look_floor_ms"] = lerpf(BLIZZARD_WIND_ONSET_MS * 1.5, BLIZZARD_WIND_FULL_MS * 1.4, sev) * look
	s["wind_derate"] = clampf((sev - 0.6) / 0.4, 0.0, 1.0) * 0.5
	s["shelter_required"] = sev >= 0.5
	return s


## Ice storm. Glazed, still and hushed: a thin grey haze, a little cold, and the
## one effect that stops a turbine, ice on the blades. Nothing breaks.
static func _profile_ice_storm(sev: float) -> Dictionary:
	var s := HazardState.blank()
	s["thermal_stress"] = -0.35 * sev
	s["visibility_m"] = lerpf(HazardState.CLEAR_VISIBILITY_M, 8000.0, sev)
	# THE LOOK: freezing rain under a closed grey sky, and glaze. Look only.
	s.merge(WinterLook.ice_storm(sev), true)
	s["wind_mult"] = lerpf(1.0, 1.1, sev)
	s["wind_derate"] = clampf((sev - 0.1) / 0.5, 0.0, 1.0)
	s["shelter_required"] = sev >= 0.5
	return s


## Cold snap. Lives in the thermal channel; the only optical touch is a faint
## clear-cold haze (ice fog and diamond dust).
static func _profile_cold_snap(sev: float) -> Dictionary:
	var s := HazardState.blank()
	s["thermal_stress"] = -sev
	s["visibility_m"] = lerpf(HazardState.CLEAR_VISIBILITY_M, 30000.0, sev)
	s["haze_strength"] = 0.1 * sev
	s["haze_color"] = Color(0.80, 0.85, 0.92)
	# THE LOOK: hoar frost and pale cold light under a clear sky. Look only.
	s.merge(WinterLook.cold_snap(sev), true)
	s["shelter_required"] = sev >= 0.6
	return s


## Hail. A short dark spell inside a thunderstorm: reduced sight, strong gusts,
## people under cover. Nothing in the world is damaged (the user's rule).
static func _profile_hailstorm(sev: float) -> Dictionary:
	var s := HazardState.blank()
	s["visibility_m"] = lerpf(HazardState.CLEAR_VISIBILITY_M, 5000.0, sev)
	# THE LOOK: a dark storm sky, stones among the rain, white patches. Look only.
	s.merge(WinterLook.hailstorm(sev), true)
	s["wind_mult"] = lerpf(1.0, 1.25, sev)
	s["gust_mult"] = lerpf(1.0, 1.5, sev)
	s["turbulence"] = 0.6 * sev
	s["shelter_required"] = sev >= 0.4
	return s


## Severe thunderstorm: a rain curtain, strong gusts, cover. The look-only wind
## floors ease in like damaging winds, so a calm archive hour still sways the trees.
static func _profile_thunderstorm(sev: float) -> Dictionary:
	var s := HazardState.blank()
	s["visibility_m"] = lerpf(HazardState.CLEAR_VISIBILITY_M, 4000.0, sev)
	# THE LOOK: a dark deck with storm cells and heavy rain. Look only.
	s.merge(WinterLook.thunderstorm(sev), true)
	s["wind_mult"] = lerpf(1.0, 1.5, sev)
	s["gust_mult"] = lerpf(1.0, 2.0, sev)
	s["turbulence"] = sev
	var look := smoothstep(0.0, LOOK_FLOOR_RAMP_SEV, sev)
	s["wind_look_floor_ms"] = lerpf(8.0, 20.0, sev) * look
	s["gust_look_floor_ms"] = lerpf(THUNDER_GUST_ONSET_MS - 3.0, THUNDER_SEVERE_GUST_MS + 4.0, sev) * look
	s["wind_derate"] = clampf((sev - 0.7) / 0.3, 0.0, 1.0) * 0.5
	s["shelter_required"] = sev >= 0.45
	return s


## Heatwave. No optical signature worth faking (heat shimmer is a near-field
## effect the renderer has no path for), so this hazard lives entirely in the
## thermal and energy channels — PV derating and human limits.
static func _profile_heatwave(sev: float) -> Dictionary:
	var s := HazardState.blank()
	s["thermal_stress"] = sev
	# Cloudless heatwave skies are slightly whitened by haze trapped under the
	# inversion that causes them.
	s["haze_strength"] = 0.18 * sev
	s["haze_color"] = Color(0.80, 0.78, 0.70)
	s["visibility_m"] = lerpf(HazardState.CLEAR_VISIBILITY_M, 18000.0, sev)
	s["exposure_offset"] = 0.05 * sev
	s["shelter_required"] = sev >= 0.75
	return s


## --- shared physics ----------------------------------------------------------

## Beer-Lambert transmittance of the direct beam through an added aerosol layer:
##   T = exp(-tau * m)
## with tau the added optical depth and m the air mass. This is the same law
## SolarIrradiance's tau_a term already implements; using it here keeps the
## display factor consistent with the physics rather than a second guess at it.
static func beer_lambert(aod: float, air_mass: float = REFERENCE_AIR_MASS) -> float:
	if not is_finite(aod) or aod <= 0.0:
		return 1.0
	var m := clampf(air_mass, 1.0, 38.0) if is_finite(air_mass) else REFERENCE_AIR_MASS
	return clampf(exp(-aod * m), 0.0, 1.0)


## US EPA AQI for PM2.5, from the official piecewise-linear breakpoints
## (40 CFR Part 58 Appendix G; EPA 454/B-18-007 Table 4). Returned as a float so
## it interpolates smoothly for display rather than stepping between bands.
const AQI_BREAKPOINTS: Array = [
	# [conc_lo, conc_hi, aqi_lo, aqi_hi]
	[0.0, 9.0, 0.0, 50.0],
	[9.1, 35.4, 51.0, 100.0],
	[35.5, 55.4, 101.0, 150.0],
	[55.5, 125.4, 151.0, 200.0],
	[125.5, 225.4, 201.0, 300.0],
	[225.5, 325.4, 301.0, 500.0],
]


static func us_aqi_from_pm25(pm25: float) -> float:
	if not is_finite(pm25) or pm25 <= 0.0:
		return 0.0
	for bp: Array in AQI_BREAKPOINTS:
		var c_lo := float(bp[0])
		var c_hi := float(bp[1])
		if pm25 <= c_hi:
			var a_lo := float(bp[2])
			var a_hi := float(bp[3])
			if c_hi <= c_lo:
				return a_lo
			return a_lo + (a_hi - a_lo) * (pm25 - c_lo) / (c_hi - c_lo)
	return 500.0


## The EPA category name for an AQI value — used verbatim in the HUD and the
## NPC weather description, so players see the same words as a real air-quality
## report.
static func aqi_category(aqi: float) -> String:
	if not is_finite(aqi) or aqi <= 50.0:
		return "Good"
	if aqi <= 100.0:
		return "Moderate"
	if aqi <= 150.0:
		return "Unhealthy for Sensitive Groups"
	if aqi <= 200.0:
		return "Unhealthy"
	if aqi <= 300.0:
		return "Very Unhealthy"
	return "Hazardous"
