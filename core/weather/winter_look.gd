class_name WinterLook
extends RefCounted

## The LOOK of the winter and storm hazards (F-048 slice 1b): blizzard whiteout
## and drifting snow, hail, glaze ice, rime frost, diamond dust, and the storm
## sky. One pure, autoload-free class holds every rule; the pictures are drawn
## by PrecipitationVfx (flakes, stones, ice crystals), a GroundFogLayer (the
## drift), CloudSkyDriver (the deck) and core/weather/winter_look.gdshaderinc
## (snow cover, glaze, frost and hail on surfaces), which MIRRORS the surface
## constants below: edit both. core/weather/winter_look_selftest.gd parses them.
##
## LOOK ONLY. The fields here (HazardState `LOOK_KEYS`) are read by the
## renderers named above and by Main, and by nothing else: never energy, the
## bake, simkit, people, health, streams or the snowpack. The selftest scans
## the project for readers.
##
## IDENTITY. Every look is 0 (and the sun ceiling 1) in HazardState.blank();
## every function here returns its input or "nothing" at 0.
##
## A function of the hazard's severity and the clock only: nothing accumulates,
## so a scrub out of a blizzard takes the snow cover with it.
##
## Numbers. Cited where a source exists; the rest are ESTIMATES tuned to read
## like photographs (each is marked "estimate").

## The look-only HazardState fields this slice added (floats, max-combined
## unless noted in HazardState.combine).
const LOOK_KEYS := [
	"snow_look", "glaze_look", "frost_look", "hail_look", "drift_look",
	"snowfall_look_cmh", "rain_look_mmh", "sky_deck_look", "sky_deck_cover",
	"sun_look_ceiling", "sky_gain",
]

## --- surfaces (mirrored by winter_look.gdshaderinc) --------------------------
## A full snow look counts as this much pack on the ground (m): with the
## shaders' own cover rule that is a white, soft ground (estimate).
const SNOW_LOOK_DEPTH_M := 1.0
## Hail lies in clumps with the grass showing between: at full hail this share
## of up-facing ground is white (estimate), in clumps about 1 / HAIL_PATCH_PER_M
## metres across. Stones fall through a plant: it holds HAIL_PLANT_HOLD of that.
const HAIL_COVER_MAX := 0.48
const HAIL_PATCH_PER_M := 0.55
const HAIL_PLANT_HOLD := 0.02
## How far the patch threshold moves per unit of cover (the patch noise is
## bell-shaped round 0.5 with a spread of about 0.14: see patch_level).
const HAIL_SPREAD := 0.36
const HAIL_COLOR := Vector3(0.86, 0.88, 0.91)
## Rime on a plant or a wall: matte white, strongest on up-facing parts; a
## side face keeps this share, and silhouette edges gain FROST_EDGE (estimates).
const FROST_MAX := 0.72
const FROST_SIDE := 0.35
const FROST_EDGE := 0.3
## Rime on the GROUND lies in patches and lets the green through: at most this
## share of it is white, by the square of the frost (estimates).
const FROST_GROUND_MAX := 0.65
## Ground frost is a veil over ALL the grass, thin in the hollows and thick on
## the tips (these shares of the cover), not patches with edges: those read as
## melting snow.
const FROST_GROUND_LOW := 0.4
const FROST_GROUND_HIGH := 1.25
const FROST_COLOR := Vector3(0.9, 0.93, 0.97)
const FROST_ROUGH := 0.95
## Glaze: clear ice. It is glass, not paint: the colour under it stays and
## darkens like a wet surface, the surface turns smooth and shiny, and what
## turns pale is the SKY seen in it at grazing angles (Schlick, F0 drawn at
## 0.05 against ice's 0.018 so it reads through the game's lighting), plus
## many small glints (estimates).
const GLAZE_DARKEN := 0.72
const GLAZE_ROUGH := 0.08
const GLAZE_SPEC := 0.85
const GLAZE_F0 := 0.05
const GLAZE_REFLECT := 0.42
const GLAZE_SKY := Vector3(0.62, 0.67, 0.74)
## Glints (glaze and frost) are seen out to this distance: their cells double
## in size with every doubling of the distance past SPARKLE_GROW_FROM_M, so a
## glint stays a few pixels across.
const SPARKLE_FAR_M := 40.0
const SPARKLE_GAIN := 1.5
const SPARKLE_CELLS_PER_M := 30.0
const SPARKLE_GROW_FROM_M := 5.0
## The closed sky's soft light on a face that looks sideways, against one that
## looks up (estimate).
const FILL_SIDE := 0.6

## --- falling snow -------------------------------------------------------------
## Fall speed of unrimed snow aggregates: v = 0.8 D^0.16 m/s, D the flake's
## diameter in mm (Locatelli & Hobbs 1974, J. Geophys. Res. 79:2185, aggregates
## of unrimed dendrites). About 1 m/s for every size you can see.
const SNOW_FALL_K := 0.8
const SNOW_FALL_EXP := 0.16
## Flake size (mm): big aggregates in calm air, broken to small crystals in a
## gale (estimates; aggregates of 5-15 mm are common near 0 C, blizzard
## crystals are 1-3 mm).
const SNOW_D_CALM_MM := 9.0
const SNOW_D_GALE_MM := 2.5
const SNOW_BREAK_FROM_MS := 3.0
const SNOW_BREAK_FULL_MS := 15.0
## Drawn size per mm (a 9 mm flake draws 3 cm: exaggerated like the rain's
## streak width, so a flake survives at screen resolution).
const SNOW_DRAW_M_PER_MM := 0.0034
## Wind at eye height from the 10 m wind (log law, z0 3 cm): the rain's factor.
const WIND_EYE_FACTOR := 0.72
## A flake draws as a streak the length it covers in this time (a camera
## shutter); in calm air that is shorter than the flake, so it stays round.
const SNOW_EXPOSURE_S := 0.022
## A flake is never drawn narrower than this angle from the eye (two to three
## pixels at 1080p, soft-edged), or a gale's small crystals vanish a few metres out.
const SNOW_MIN_ANGLE := 0.0028
## Flakes are lighter and darker than the air they fly in, each its own:
## between (1 - this) and (1 + this) of the air's colour (estimate).
const SNOW_BRIGHT_VAR := 0.45
## Flakes in the air against a heavy snowfall of this rate (cm/h of snow).
const SNOW_RATE_REF_CMH := 4.0
## Blowing snow adds flakes to the air with no snowfall at all (estimate).
const SNOW_BLOWING_SHARE := 0.6
## The particle system: every flake travels SNOW_PATH_M in SNOW_LIFE_S of its
## own time, and the emitter's speed_scale carries the real speed, so the
## flakes stay round the eye at any wind and the lifetime is never rewritten.
const SNOW_PATH_M := 10.0
const SNOW_LIFE_S := 10.0
const SNOW_BOX_HALF := Vector3(6.5, 4.2, 6.5)

## --- hail ---------------------------------------------------------------------
## Largest stones, mm, from the lightest hail to the heaviest (pea to golf
## ball / tennis ball; NWS calls 25 mm severe).
const HAIL_D_MIN_MM := 5.0
const HAIL_D_MAX_MM := 45.0
## Terminal speed: v = 11.45 sqrt(D) m/s, D in cm (Matson & Huggins 1980,
## J. Atmos. Sci. 37:1107, measured on natural hailstones). 11 m/s at 1 cm,
## 24 m/s at 4.5 cm.
const HAIL_VT_K := 11.45
## Hail is carried sideways by the wind far less than rain (estimate).
const HAIL_WIND_SHARE := 0.35
## Drawn size: the stone plus a little, so pea hail is still seen (estimate).
const HAIL_DRAW_GAIN := 1.0
const HAIL_DRAW_ADD_MM := 3.0
## A falling stone is streaked a little: the distance it covers in this time.
const HAIL_EXPOSURE_S := 0.0025
## A stone keeps this share of its speed off the ground (estimate; ice on
## soil and grass is a poor bouncer, 0.2-0.4).
const HAIL_BOUNCE := 0.28
const HAIL_LIFE_S := 2.4
const HAIL_SPAWN_UP_M := 9.0

## --- rain floors (mm/h) and snowfall floors (cm/h), by severity ---------------
## Estimates inside the AMS classes: freezing rain is light to moderate, a
## severe thunderstorm heavy to violent.
const ICE_RAIN_MMH := Vector2(0.6, 4.0)
const STORM_RAIN_MMH := Vector2(4.0, 40.0)
const HAIL_RAIN_MMH := Vector2(3.0, 15.0)
const BLIZZARD_SNOW_CMH := Vector2(0.5, 6.0)

## --- the drift layer (blowing snow near the ground) ---------------------------
## Drifting snow stays under about 2 m; blowing snow in a blizzard reaches tens
## of metres (AMS Glossary). Drawn from DRIFT_TOP_M.x to .y (estimate).
const DRIFT_TOP_M := Vector2(4.0, 22.0)
const DRIFT_FROM := 0.05
const DRIFT_SIGMA_MULT := 2.0
const DRIFT_SIGMA_MAX := 0.07
const DRIFT_COLOR := Color(0.93, 0.95, 0.98)
## The layer takes the colour of the AIR (the sky veil's), times this, so that
## far ground seen through it lands on the sky's own value: sky, horizon and
## distance are one colour in a whiteout (estimate, set against screenshots:
## the layer's own in-scattered light makes it brighter than its colour).
const DRIFT_MATCH := 0.74
## The layer is thinner within this distance of the eye, so the nearest trunks
## come and go while everything further is gone.
const DRIFT_NEAR_CLEAR_M := 15.0
## Gust bands this much finer than the dust layer's (a band passes in seconds).
const DRIFT_GUST_SCALE := 3.0

## --- the sky -------------------------------------------------------------------
## Deck kinds a hazard may ask for.
const DECK_SNOW := "snow"
const DECK_ICE := "ice"
const DECK_STORM := "storm"
## The sun's light on the ground under each look, as a share of a clear day
## (estimates: a thick overcast passes 10-25 %).
const SUN_FLOOR := 0.02
## Under a closed deck the ground is lit by the whole sky, not a beam: the
## sun's SHADOWS fade to this opacity (estimate).
const SHADOW_FLOOR := 0.15
## ...and the sky's own light is added to every surface as albedo x this, by
## deck (estimates, as a share of a head-on clear sun: fresh snow under a snow
## sky is the brightest thing in sight, a storm is dark but not night).
const FILL_SNOW := 0.6
const FILL_ICE := 0.36
const FILL_STORM := 0.24
const FILL_COLOR := Vector3(0.93, 0.96, 1.0)
## At night a deck still passes a trace (snow on the ground is faintly lighter
## than bare ground), as a share of the day's fill (estimate).
const FILL_NIGHT_FLOOR := 0.03
## The world's own ambient light, where the player has it on, already does
## part of this: with the ambient at 1 the fill keeps (1 - this) (estimate).
const FILL_AMBIENT_SHARE := 0.65
## How strongly each deck takes the sky shader's storm tint (`hazard_storm`).
const STORM_TINT_STORM := 1.0
const STORM_TINT_ICE := 0.3
## Rain, hail and snow in the air are lit by the scene: this share of their
## colour is kept under the darkest sky (estimate).
const AIR_LIGHT_FLOOR := 0.22

## --- diamond dust --------------------------------------------------------------
const DUST_FROM_FROST := 0.25
const DUST_BOX_HALF := Vector3(7.0, 3.5, 7.0)
const DUST_FALL_MS := 0.12
const DUST_WIND_CAP_MS := 2.0
const DUST_LIFE_S := 7.0


static func _c01(x: float) -> float:
	return clampf(x, 0.0, 1.0) if is_finite(x) else 0.0


static func _fin(x: float, fallback: float = 0.0) -> float:
	return x if is_finite(x) else fallback


## A look that eases in over the first fifth of the severity, so nothing
## switches on.
static func _ease_in(sev: float) -> float:
	return smoothstep(0.0, 0.2, _c01(sev))


# --- the five hazards: what each one asks of the picture ----------------------
# Each returns HazardState fields to lay over the hazard's profile. All look.

## Blizzard: the sky closed and white-grey, bright flat light by day, snow in
## the air and on everything, a white layer streaming over the ground.
static func blizzard(sev_in: float) -> Dictionary:
	var sev := _c01(sev_in)
	return {
		"snow_look": smoothstep(0.0, 0.5, sev),
		"snowfall_look_cmh": lerpf(BLIZZARD_SNOW_CMH.x, BLIZZARD_SNOW_CMH.y, sev) * _ease_in(sev),
		"drift_look": smoothstep(0.15, 0.7, sev),
		"sky_deck_look": DECK_SNOW,
		"sky_deck_cover": lerpf(0.8, 1.0, sev) * _ease_in(sev),
		"sun_look_ceiling": lerpf(1.0, 0.2, smoothstep(0.0, 0.6, sev)),
		# Optics: white air, the sky gone, bright and shadowless by day.
		"haze_color": Color(0.88, 0.90, 0.93),
		"haze_strength": clampf(sev * 1.25, 0.0, 1.0),
		"sky_tint_strength": clampf(sev * 1.4, 0.0, 1.0),
		"horizon_bias": lerpf(0.8, 0.05, smoothstep(0.15, 0.7, sev)),
		"sky_veil": smoothstep(0.2, 0.8, sev),
		"sky_gain": 1.0,
		"ambient_mult": lerpf(1.0, 1.6, sev),
		"exposure_offset": 0.08 * sev,
		"sun_tint": Color(1.0, 1.0, 1.0).lerp(Color(0.92, 0.95, 1.0), sev),
	}


## Ice storm: freezing rain under a closed grey sky, and clear ice on everything.
static func ice_storm(sev_in: float) -> Dictionary:
	var sev := _c01(sev_in)
	return {
		"glaze_look": smoothstep(0.0, 0.7, sev),
		"rain_look_mmh": lerpf(ICE_RAIN_MMH.x, ICE_RAIN_MMH.y, sev) * _ease_in(sev),
		"sky_deck_look": DECK_ICE,
		"sky_deck_cover": lerpf(0.85, 1.0, sev) * _ease_in(sev),
		"sun_look_ceiling": lerpf(1.0, 0.2, smoothstep(0.0, 0.5, sev)),
		"haze_color": Color(0.74, 0.77, 0.82),
		"haze_strength": clampf(sev * 0.7, 0.0, 1.0),
		"sky_tint_strength": clampf(sev * 1.3, 0.0, 1.0),
		"horizon_bias": lerpf(0.65, 0.2, sev),
		"sky_veil": 0.6 * smoothstep(0.1, 0.7, sev),
		"sky_gain": lerpf(1.0, 0.62, _ease_in(sev)),
		"sun_tint": Color(1.0, 1.0, 1.0).lerp(Color(0.9, 0.94, 1.0), sev),
	}


## Cold snap: the sky stays clear. Hoar frost, pale cold light, and (drawn by
## the particle system from the frost) diamond dust.
static func cold_snap(sev_in: float) -> Dictionary:
	var sev := _c01(sev_in)
	return {
		"frost_look": smoothstep(0.0, 0.6, sev),
		"sun_tint": Color(1.0, 1.0, 1.0).lerp(Color(0.93, 0.96, 1.0), sev),
		"exposure_offset": 0.03 * sev,
	}


## Hail: a dark storm sky, rain with stones in it, white patches on the ground.
static func hailstorm(sev_in: float) -> Dictionary:
	var sev := _c01(sev_in)
	var d := _storm_sky(sev)
	d["hail_look"] = sev
	d["rain_look_mmh"] = lerpf(HAIL_RAIN_MMH.x, HAIL_RAIN_MMH.y, sev) * _ease_in(sev)
	return d


## Severe thunderstorm: a dark deck with storm cells, heavy rain.
static func thunderstorm(sev_in: float) -> Dictionary:
	var sev := _c01(sev_in)
	var d := _storm_sky(sev)
	d["rain_look_mmh"] = lerpf(STORM_RAIN_MMH.x, STORM_RAIN_MMH.y, sev) * _ease_in(sev)
	return d


static func _storm_sky(sev: float) -> Dictionary:
	return {
		"sky_deck_look": DECK_STORM,
		# Closed from the first: a storm that leaves blue sky is a shower.
		"sky_deck_cover": lerpf(0.9, 1.0, sev) * _ease_in(sev),
		"sun_look_ceiling": lerpf(1.0, 0.16, smoothstep(0.0, 0.4, sev)),
		# Slate: dark blue-grey air under the deck.
		"haze_color": Color(0.30, 0.33, 0.38),
		"haze_strength": clampf(sev * 0.55, 0.0, 1.0),
		"sky_tint_strength": clampf(sev * 1.6, 0.0, 1.0),
		"horizon_bias": lerpf(0.65, 0.3, sev),
		# Only a trace of veil: the deck's own shapes and its lightning must show.
		"sky_veil": 0.12 * smoothstep(0.1, 0.7, sev),
		"sky_gain": lerpf(1.0, 0.45, _ease_in(sev)),
		"sun_tint": Color(1.0, 1.0, 1.0).lerp(Color(0.86, 0.9, 0.97), sev),
	}


# --- reading a hazard state ----------------------------------------------------

## The look carried by a (combined) hazard state, every number finite and in
## range. `{}`-safe: a state without the keys gives the blank look.
static func of(hz: Dictionary) -> Dictionary:
	var deck := str(hz.get("sky_deck_look", ""))
	var cover := _c01(float(hz.get("sky_deck_cover", 0.0)))
	var closed := smoothstep(0.25, 0.85, cover)
	var fill := 0.0
	var storm := 0.0
	match deck:
		DECK_SNOW:
			fill = FILL_SNOW
		DECK_ICE:
			fill = FILL_ICE
			storm = STORM_TINT_ICE
		DECK_STORM:
			fill = FILL_STORM
			storm = STORM_TINT_STORM
	# The colour of the air by day: the sky veil's own (AtmosphereApplier).
	var air: Color = AtmosphereApplier.sky_haze_for(hz, 0.0)["veil_color"]
	if not (is_finite(air.r) and is_finite(air.g) and is_finite(air.b)):
		air = DRIFT_COLOR
	return {
		"snow": _c01(float(hz.get("snow_look", 0.0))),
		"glaze": _c01(float(hz.get("glaze_look", 0.0))),
		"frost": _c01(float(hz.get("frost_look", 0.0))),
		"hail": _c01(float(hz.get("hail_look", 0.0))),
		"drift": _c01(float(hz.get("drift_look", 0.0))),
		"snowfall_cmh": clampf(_fin(float(hz.get("snowfall_look_cmh", 0.0))), 0.0, 20.0),
		"rain_mmh": clampf(_fin(float(hz.get("rain_look_mmh", 0.0))), 0.0, 100.0),
		"deck": deck,
		"deck_cover": cover,
		"sun_ceiling": clampf(_fin(float(hz.get("sun_look_ceiling", 1.0)), 1.0), SUN_FLOOR, 1.0),
		"visibility_m": maxf(_fin(float(hz.get("visibility_m", 100000.0)), 100000.0), 1.0),
		# Derived (no field of their own): the closed sky's soft light, the storm
		# tint on the deck, the air's colour, the wind the look is drawn in.
		"fill": fill * closed,
		"storm": storm * smoothstep(0.2, 0.8, cover),
		"air_color": Color(air.r, air.g, air.b),
		"wind_floor_ms": clampf(_fin(float(hz.get("wind_look_floor_ms", 0.0))), 0.0, 60.0),
	}


static func blank_look() -> Dictionary:
	return of({})


## True when a look draws nothing at all.
static func is_blank(look: Dictionary) -> bool:
	return float(look.get("snow", 0.0)) <= 0.0005 and float(look.get("glaze", 0.0)) <= 0.0005 \
		and float(look.get("frost", 0.0)) <= 0.0005 and float(look.get("hail", 0.0)) <= 0.0005 \
		and float(look.get("drift", 0.0)) <= 0.0005 and float(look.get("snowfall_cmh", 0.0)) <= 0.0005 \
		and float(look.get("rain_mmh", 0.0)) <= 0.0005 and float(look.get("deck_cover", 0.0)) <= 0.0005 \
		and float(look.get("sun_ceiling", 1.0)) >= 0.9995


## The `wx_look` shader global: (snow cover, glaze, frost, hail on the ground).
static func shader_vec(look: Dictionary) -> Vector4:
	return Vector4(_c01(float(look.get("snow", 0.0))), _c01(float(look.get("glaze", 0.0))),
		_c01(float(look.get("frost", 0.0))), _c01(float(look.get("hail", 0.0))))


# --- surfaces: the GDScript mirror of winter_look.gdshaderinc -------------------

## The snow cover a surface shader works from: the real one, or the look's if
## that is more (wxl_snow_amount).
static func snow_amount_look(real: float, snow_look: float, receive: float = 1.0) -> float:
	return maxf(_fin(real), _c01(snow_look) * _c01(receive))


## Likewise the pack depth in metres (wxl_snow_depth).
static func snow_depth_look(real_m: float, snow_look: float, receive: float = 1.0) -> float:
	return maxf(_fin(real_m), _c01(snow_look) * _c01(receive) * SNOW_LOOK_DEPTH_M)


## The noise level above which a patchy deposit lies, so that about `cover` of
## the surface is covered (wxl_patch_level).
static func patch_level(cover: float, spread: float) -> float:
	return 0.5 - (_fin(cover) - 0.5) * _fin(spread)


## Share of a surface point whitened by hail (wxl_surface's hail term):
## `noise` 0..1 is the patch field, `up` the surface normal's height, `kind`
## 0 a plant, 1 the ground, 2 a built surface.
static func hail_cover(hail: float, noise: float, up: float, kind: int = 1) -> float:
	var h := _c01(hail)
	if h <= 0.0005:
		return 0.0
	var lv := patch_level(h * HAIL_COVER_MAX, HAIL_SPREAD)
	return smoothstep(lv - 0.14, lv + 0.14, _c01(noise)) * 0.92 * smoothstep(0.55, 0.9, _c01(up)) \
		* (HAIL_PLANT_HOLD if kind == 0 else 1.0)


## Share of the GROUND a frost covers, 0..FROST_GROUND_MAX: the green shows
## through the rest.
static func frost_ground_cover(frost: float) -> float:
	var f := _c01(frost)
	return FROST_GROUND_MAX * f * f * f


## Share of a surface point turned to rime (wxl_surface's frost term).
static func frost_mask(frost: float, noise: float, up: float, fresnel: float, kind: int = 0) -> float:
	var f := _c01(frost)
	if f <= 0.0005:
		return 0.0
	if kind == 1:
		return clampf(frost_ground_cover(f)
			* lerpf(FROST_GROUND_LOW, FROST_GROUND_HIGH, smoothstep(0.3, 0.7, _c01(noise))), 0.0, 1.0)
	var m := f * FROST_MAX * (FROST_SIDE + (1.0 - FROST_SIDE) * _c01(up)) * lerpf(0.55, 1.0, _c01(noise))
	m += f * FROST_EDGE * _c01(fresnel)
	return clampf(m, 0.0, 1.0)


## What glaze does to a surface: {albedo_mult, reflect (the share of the sky's
## colour added), roughness, specular} for a surface whose own roughness and
## specular are given (wxl_surface's glaze term). `fresnel` = 1 - |N.V|.
static func glaze_surface(glaze: float, fresnel: float, rough: float, spec: float) -> Dictionary:
	var g := _c01(glaze)
	var fr := _c01(fresnel)
	var f2 := fr * fr
	return {
		"albedo_mult": lerpf(1.0, GLAZE_DARKEN, g),
		"reflect": (GLAZE_F0 + (1.0 - GLAZE_F0) * f2 * f2 * fr) * GLAZE_REFLECT * g,
		"roughness": lerpf(_fin(rough, 0.8), GLAZE_ROUGH, g),
		"specular": lerpf(_fin(spec, 0.5), GLAZE_SPEC, g),
	}


## Glint cells per metre at a distance (wxl_sparkle): halved with each doubling
## of the distance past SPARKLE_GROW_FROM_M.
static func sparkle_cells_per_m(dist_m: float) -> float:
	var d := maxf(_fin(dist_m, 0.0), 0.0)
	var octave := floorf(log(maxf(d / SPARKLE_GROW_FROM_M, 1.0)) / log(2.0))
	return SPARKLE_CELLS_PER_M / pow(2.0, octave)


# --- falling snow ----------------------------------------------------------------

## Flake diameter (mm) at an eye-height wind: aggregates in calm, broken small
## in a gale.
static func snow_flake_mm(wind_eye_ms: float) -> float:
	var w := maxf(_fin(wind_eye_ms), 0.0)
	return lerpf(SNOW_D_CALM_MM, SNOW_D_GALE_MM, smoothstep(SNOW_BREAK_FROM_MS, SNOW_BREAK_FULL_MS, w))


## Fall speed (m/s) of a flake of diameter d_mm. Locatelli & Hobbs 1974.
static func snow_fall_ms(d_mm: float) -> float:
	var d := clampf(_fin(d_mm, 1.0), 0.2, 30.0)
	return SNOW_FALL_K * pow(d, SNOW_FALL_EXP)


## Flakes in the air, 0..1 of the emitter: by the snowfall rate (cm/h), plus
## what the wind lifts off the ground in a blizzard (`drift` 0..1).
static func snow_density(rate_cmh: float, drift: float = 0.0) -> float:
	var r := maxf(_fin(rate_cmh), 0.0)
	var fall := 0.0
	if r > 0.005:
		fall = clampf(sqrt(r / SNOW_RATE_REF_CMH), 0.06, 1.0)
	return clampf(fall + SNOW_BLOWING_SHARE * _c01(drift), 0.0, 1.0)


## Everything the snow draws at a snowfall rate (cm/h) and a 10 m wind (m/s)
## blowing toward `wind_dir_xz`: flake size, fall speed, the flake's velocity,
## its drawn size and streak, how many and how much they flutter. Pure.
static func snow_look(rate_cmh: float, wind10_ms: float, wind_dir_xz: Vector2, drift: float = 0.0) -> Dictionary:
	var w := maxf(_fin(wind10_ms), 0.0) * WIND_EYE_FACTOR
	var dir := Vector2.ZERO
	if is_finite(wind_dir_xz.x) and is_finite(wind_dir_xz.y) and wind_dir_xz.length() > 0.001:
		dir = wind_dir_xz.normalized()
	else:
		w = 0.0
	var d := snow_flake_mm(w)
	var fall := snow_fall_ms(d)
	var vel := Vector3(dir.x * w, -fall, dir.y * w)
	var speed := vel.length()
	var size := d * SNOW_DRAW_M_PER_MM
	var windy := smoothstep(SNOW_BREAK_FROM_MS, SNOW_BREAK_FULL_MS, w)
	return {
		"diameter_mm": d,
		"fall_ms": fall,
		"wind_eye_ms": w,
		"velocity": vel,
		"speed_ms": speed,
		"slant_deg": rad_to_deg(atan2(w, fall)),
		"size_m": size,
		# Never shorter than the flake: in calm air it stays round.
		"length_m": maxf(size, speed * SNOW_EXPOSURE_S),
		"density": snow_density(rate_cmh, drift),
		# Big calm flakes wander; a gale carries them straight.
		"flutter": 1.0 - windy,
		"alpha": lerpf(0.9, 0.95, windy),
		"min_angle": SNOW_MIN_ANGLE,
		"bright_var": SNOW_BRIGHT_VAR,
	}


## How the flake emitter is set for a flake velocity: {direction (unit),
## set_speed_ms (what the particle material carries, always SNOW_PATH_M /
## SNOW_LIFE_S), speed_scale (the emitter's clock, which carries the real
## speed), offset (where the spawn box sits against the eye: half a path
## upwind and up, so the flakes pass the eye in the middle of their lives)}.
static func snow_emitter(velocity: Vector3) -> Dictionary:
	var v := velocity if (is_finite(velocity.x) and is_finite(velocity.y) and is_finite(velocity.z)) \
		else Vector3(0.0, -1.0, 0.0)
	var speed := v.length()
	if speed < 0.05:
		v = Vector3(0.0, -1.0, 0.0)
		speed = 0.05
	var dir := v / v.length()
	var set_speed := SNOW_PATH_M / SNOW_LIFE_S
	return {
		"direction": dir,
		"set_speed_ms": set_speed,
		"speed_scale": speed / set_speed,
		"offset": -dir * (SNOW_PATH_M * 0.5),
	}


# --- hail ---------------------------------------------------------------------------

## Largest stone (mm) at a hail look 0..1.
static func hail_diameter_mm(hail: float) -> float:
	return lerpf(HAIL_D_MIN_MM, HAIL_D_MAX_MM, _c01(hail))


## Terminal speed (m/s) of a stone of diameter d_mm. Matson & Huggins 1980.
static func hail_terminal_ms(d_mm: float) -> float:
	var d_cm := clampf(_fin(d_mm, 10.0), 1.0, 150.0) * 0.1
	return HAIL_VT_K * sqrt(d_cm)


## Stones in the air, 0..1 of the emitter.
static func hail_density(hail: float) -> float:
	var h := _c01(hail)
	if h <= 0.0005:
		return 0.0
	return lerpf(0.25, 1.0, smoothstep(0.0, 0.6, h))


## Everything the hail draws at a look 0..1 and a 10 m wind.
static func hail_look(hail: float, wind10_ms: float, wind_dir_xz: Vector2) -> Dictionary:
	var d := hail_diameter_mm(hail)
	var vt := hail_terminal_ms(d)
	var w := maxf(_fin(wind10_ms), 0.0) * WIND_EYE_FACTOR * HAIL_WIND_SHARE
	var dir := Vector2.ZERO
	if is_finite(wind_dir_xz.x) and is_finite(wind_dir_xz.y) and wind_dir_xz.length() > 0.001:
		dir = wind_dir_xz.normalized()
	else:
		w = 0.0
	var vel := Vector3(dir.x * w, -vt, dir.y * w)
	var size := (d * HAIL_DRAW_GAIN + HAIL_DRAW_ADD_MM) * 0.001
	return {
		"diameter_mm": d,
		"fall_ms": vt,
		"velocity": vel,
		"speed_ms": vel.length(),
		"size_m": size,
		# A little longer than wide along its fall.
		"length_m": size + vel.length() * HAIL_EXPOSURE_S,
		"density": hail_density(hail),
		"bounce": HAIL_BOUNCE,
	}


# --- diamond dust ----------------------------------------------------------------------

## Ice crystals glinting in the air: only in frost, in daylight, with nothing
## else falling. 0..1 of the emitter.
static func diamond_dust(frost: float, daylight: float, falling: bool) -> float:
	if falling:
		return 0.0
	return smoothstep(DUST_FROM_FROST, 0.9, _c01(frost)) * smoothstep(0.15, 0.6, _c01(daylight))


# --- what falls: the weather's own precipitation raised toward the look ------------------

## The kind and rates PrecipitationVfx draws. The weather's own are kept and
## only RAISED to the look's floors, never added to: real heavy snow in a
## blizzard is drawn once. A snow floor turns rain into snow; a rain floor
## never turns real snow into rain.
static func precip_for(kind: String, rate_mmh: float, snow_cmh: float, look: Dictionary) -> Dictionary:
	var out := {"kind": kind, "rate_mmh": _fin(rate_mmh), "snow_cmh": _fin(snow_cmh)}
	var snow_floor := float(look.get("snowfall_cmh", 0.0))
	var rain_floor := float(look.get("rain_mmh", 0.0))
	var drift := float(look.get("drift", 0.0))
	if snow_floor > 0.005 or drift > DRIFT_FROM:
		out["kind"] = "snow"
		out["snow_cmh"] = maxf(float(out["snow_cmh"]) if kind == "snow" else 0.0, snow_floor)
	elif rain_floor > 0.005 and kind != "snow":
		out["kind"] = "rain"
		out["rate_mmh"] = maxf(float(out["rate_mmh"]) if kind == "rain" else 0.0, rain_floor)
	return out


# --- the drift layer ------------------------------------------------------------------------

## The blowing-snow layer for GroundFogLayer.update_from: {} when there is
## none. Its extinction follows the hazard's own visibility (Koschmieder).
static func drift_layer(look: Dictionary) -> Dictionary:
	var drift := _c01(float(look.get("drift", 0.0)))
	if drift <= DRIFT_FROM:
		return {}
	var vis := maxf(_fin(float(look.get("visibility_m", 100000.0)), 100000.0), 1.0)
	var sigma := minf(3.912 / vis * DRIFT_SIGMA_MULT, DRIFT_SIGMA_MAX) * smoothstep(DRIFT_FROM, 0.4, drift)
	if sigma <= 1e-5:
		return {}
	var air: Color = look.get("air_color", DRIFT_COLOR)
	return {
		"sigma": sigma,
		"top_m": lerpf(DRIFT_TOP_M.x, DRIFT_TOP_M.y, drift),
		# The air's own colour, so the distance and the sky are one value.
		"color": Color(air.r * DRIFT_MATCH, air.g * DRIFT_MATCH, air.b * DRIFT_MATCH),
		"streak": lerpf(0.5, 0.9, drift),
		"gust": lerpf(0.6, 1.0, drift),
		"gust_scale": DRIFT_GUST_SCALE,
		"near_clear_m": DRIFT_NEAR_CLEAR_M,
		"noise_amount": lerpf(0.45, 0.75, drift),
		"noise_scale": 0.05,
		"drift_cap_ms": 25.0,
		"drift_frac": 0.9,
	}


## AtmosphereApplier.volumetric_for's result with the drift layer's needs laid
## in: the layer is a FogVolume, so the volumetric pass must run. A dust wall
## already forcing it keeps every setting of its own.
static func volumetric_with_drift(vol: Dictionary, layer: Dictionary) -> Dictionary:
	if layer.is_empty():
		return vol
	var out := vol.duplicate(true)
	if out.is_empty():
		out = AtmosphereApplier.volumetric_for({})
	out["drift_sigma"] = float(layer.get("sigma", 0.0))
	out["drift_top_m"] = float(layer.get("top_m", DRIFT_TOP_M.x))
	if not bool(out.get("vol_force", false)):
		out["vol_force"] = true
		out["vol_sun_energy"] = 1.0
		out["vol_albedo"] = layer.get("color", DRIFT_COLOR)
		# The layer is shallow: it must not paint the sky.
		out["vol_sky_affect"] = 0.3
	return out


# --- the light ----------------------------------------------------------------------------------

## The extra factor on the sun's light so the ground is no brighter than the
## look's ceiling, GIVEN what the weather already dims it to. Under a real
## overcast (weather_light already low) this is 1: never dimmed twice.
static func sun_factor(ceiling: float, weather_light: float) -> float:
	var c := clampf(_fin(ceiling, 1.0), SUN_FLOOR, 1.0)
	if c >= 0.9995:
		return 1.0
	var w := maxf(_fin(weather_light, 1.0), 0.02)
	return clampf(c / w, 0.0, 1.0)


## The sun's SHADOW opacity may be at most this under the look's sky: 1 with no
## deck, SHADOW_FLOOR under a closed one.
static func shadow_ceiling(look: Dictionary) -> float:
	var cover := _c01(float(look.get("deck_cover", 0.0)))
	return lerpf(1.0, SHADOW_FLOOR, smoothstep(0.25, 0.85, cover))


## The `wx_light` shader global: rgb = the closed sky's soft light (added to
## every surface as albedo x this), a = the share of the direct sun the look
## leaves (for surfaces that light themselves). (0, 0, 0, 1) with no look.
## `sky_light` is DaylightModel's 0..1, `ambient_mult` the player's ambient.
static func light_vec(look: Dictionary, sky_light: float, ambient_mult: float) -> Vector4:
	var fill := _c01(float(look.get("fill", 0.0)))
	var sun := clampf(_fin(float(look.get("sun_ceiling", 1.0)), 1.0), SUN_FLOOR, 1.0)
	if fill <= 0.0005:
		return Vector4(0.0, 0.0, 0.0, sun)
	var day := maxf(_c01(sky_light), FILL_NIGHT_FLOOR)
	var f := fill * day * (1.0 - FILL_AMBIENT_SHARE * _c01(ambient_mult))
	return Vector4(FILL_COLOR.x * f, FILL_COLOR.y * f, FILL_COLOR.z * f, sun)


## How brightly rain, hail and snow in the air are drawn, as a share of their
## own colour: 1 with no look, AIR_LIGHT_FLOOR under the darkest sky.
static func air_light(look: Dictionary) -> float:
	var sun := clampf(_fin(float(look.get("sun_ceiling", 1.0)), 1.0), SUN_FLOOR, 1.0)
	return lerpf(AIR_LIGHT_FLOOR, 1.0, _c01((sun - SUN_FLOOR) / (1.0 - SUN_FLOOR)))


# --- the sky deck -------------------------------------------------------------------------------

## The layer a deck kind asks for at a cover 0..1 ({} for an unknown kind).
static func deck_layer(kind: String, cover: float) -> Dictionary:
	var c := _c01(cover)
	match kind:
		DECK_SNOW:
			return CloudDeck._layer(CloudDeck.Genus.NS, 400.0, 4500.0, c, CloudDeck.Org.SHEET, 9001)
		DECK_ICE:
			return CloudDeck._layer(CloudDeck.Genus.NS, 600.0, 3500.0, c, CloudDeck.Org.SHEET, 9002)
		DECK_STORM:
			# A closed nimbostratus sheet under the storm's towers (the cells
			# raise_deck adds). A cumulonimbus LAYER is thinned to a quarter by
			# the sky wherever cells stand, which left blue sky under a storm.
			return CloudDeck._layer(CloudDeck.Genus.NS, 900.0, 4000.0, c, CloudDeck.Org.SHEET, 9003)
	return {}


## Storm cells a storm deck brings when the weather's own sky has none: world
## metres round the site, as CloudDeck.preset's are.
static func storm_cells(cover: float) -> Array:
	var m := _c01(cover)
	return [
		CloudDeck._cell(CloudDeck.Genus.CB, 2500.0, -7000.0, 1100.0, 11800.0, 5000.0, 8500.0, 22000.0, m),
		CloudDeck._cell(CloudDeck.Genus.CB, -9000.0, 3500.0, 1100.0, 10800.0, 4200.0, 8000.0, 17000.0, m * 0.8),
		CloudDeck._cell(CloudDeck.Genus.TCU, 7000.0, 8000.0, 1100.0, 5500.0, 2400.0, 0.0, 0.0, m * 0.7),
	]


## The weather's deck RAISED toward a hazard's sky. Cover 0 or an unknown kind
## returns `deck` itself (the identity). A layer of the look's own type is
## kept and only made at least as covering; other low cloud gives way to it
## (so the band is never filled twice; a storm's own cumulonimbus layer too:
## its towers are the cells); middle and high cloud is left alone.
## Storm cells are added only when the sky has no cumulonimbus of its own.
static func raise_deck(deck: Dictionary, kind: String, cover: float) -> Dictionary:
	var c := _c01(cover)
	var want := deck_layer(kind, c)
	if c <= 0.005 or want.is_empty():
		return deck
	var out := deck.duplicate(true)
	var layers: Array = []
	var used := false
	var want_genus := int(want["genus"])
	var want_etage := CloudDeck.etage_of(want_genus)
	for l in out.get("layers", []):
		var layer: Dictionary = (l as Dictionary).duplicate()
		var g := int(layer.get("genus", 0))
		if g == want_genus and not used:
			used = true
			layer["cover"] = maxf(float(layer.get("cover", 0.0)), c)
			layer["top_m"] = maxf(float(layer.get("top_m", 0.0)), float(want["top_m"]))
		elif CloudDeck.etage_of(g) == want_etage:
			layer["cover"] = float(layer.get("cover", 0.0)) * (1.0 - c)
		if float(layer.get("cover", 0.0)) >= 0.005:
			layers.append(layer)
	if not used:
		layers.append(want)
	layers.sort_custom(func(p: Dictionary, q: Dictionary) -> bool:
		return float(p["cover"]) > float(q["cover"]))
	while layers.size() > CloudDeck.MAX_LAYERS:
		layers.pop_back()
	layers.sort_custom(func(p: Dictionary, q: Dictionary) -> bool:
		return float(p["base_m"]) < float(q["base_m"]))
	var covers: Array = []
	for l2 in layers:
		covers.append(float((l2 as Dictionary)["cover"]))
	out["layers"] = layers
	out["total_cover"] = CloudDeck._overlap(covers)
	if kind == DECK_STORM:
		var has_cb := false
		for cell in out.get("cells", []):
			if int((cell as Dictionary).get("genus", 0)) == CloudDeck.Genus.CB:
				has_cb = true
				break
		if not has_cb:
			var cells: Array = (out.get("cells", []) as Array).duplicate(true)
			for sc in storm_cells(c):
				if cells.size() < CloudDeck.MAX_CELLS:
					cells.append(sc)
			out["cells"] = cells
	return out
