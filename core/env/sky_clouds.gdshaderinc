// F-042 slice 3b (plans/CLOUD_TYPES_PLAN.md): the cloud deck drawn as LAYERS AT THEIR REAL HEIGHT.
//
// Included by core/env/sky.gdshader AFTER its noise functions and BEFORE sky(). Functions and
// constants only: every uniform read here (cloud_layers_a / _b, cloud_layer_drift_m, cloud_halo,
// cloud_ground_y, the clouds_* palette, cirrus_*, horizon_height, hazard_haze, clouds_weight,
// storm_cloud_color) is declared in sky.gdshader, and the noise it calls (single_value_cubic,
// gen_cirrus_noise) is defined there, above the include line.
//
// sky() calls clouds_layered() only when cloud_detail >= 1 and never in the radiance cubemap
// pass: tier 0 and the cubemap run the old CIRRUS + CLOUDS blocks unchanged, so the light on
// the ground is the same at every tier. clouds_layered() does not read the convective cells: a
// TCu or Cb LAYER is drawn as heavy cumulus with a dark base. The cells are for the towers of
// the quarter-resolution pass, cl_towers_quarter() at the end of this file (slice 4a: plumbing
// and the tower profile only, it draws nothing yet; slice 4b fills it in).
//
// What it draws: each layer is a spherical shell at its base height round the Earth's centre.
// The view ray's hit point on the shell, in KILOMETRES, minus the layer's drift, is what the
// noise reads; so there is no zenith pinch, clouds shrink toward the horizon, a deck shifts
// when the camera moves and each height band drifts on its own wind. Layers are composited
// high to low. The fine octaves fade out as a pixel's footprint on the shell grows (a sky
// shader has no derivatives), and distant cloud blends into the sky behind it.
//
// Cost, in cubic-noise evaluations per pixel: St 2, Sc 4, Cu / TCu / Cb 6, Ns 3, Ac 3, Cc 3,
// As 2, Cs 2, Ci 3. Three layers: 13 at most (Cu + Sc + Ci), 9 to 12 as a rule. The old two
// blocks cost 11.

// ---- Mirrors of CloudDeck (core/env/cloud_deck.gd). Pinned by cloud_deck_selftest, which ----
// ---- reads this file: keep one constant a line, in this form.                            ----
// mirror of CloudDeck.Genus
const int CL_GENUS_NONE = 0;
const int CL_GENUS_ST = 1;
const int CL_GENUS_SC = 2;
const int CL_GENUS_CU = 3;
const int CL_GENUS_TCU = 4;
const int CL_GENUS_CB = 5;
const int CL_GENUS_NS = 6;
const int CL_GENUS_AC = 7;
const int CL_GENUS_AS = 8;
const int CL_GENUS_CS = 9;
const int CL_GENUS_CI = 10;
const int CL_GENUS_CC = 11;
// mirror of CloudDeck.Org
const int CL_ORG_SHEET = 0;
const int CL_ORG_CELLS = 1;
const int CL_ORG_ROLLS = 2;
const int CL_ORG_STREAKS = 3;
const int CL_ORG_TOWERS = 4;
// mirror of CloudDeck.EARTH_R_M, in kilometres
const float CL_EARTH_R_KM = 6371.0;
// mirror of CloudDeck.HALO_DEG: the 22 degree halo's inner edge (Greenler 1980; Tape 1994)
const float CL_HALO_DEG = 21.84;

// ---- Look constants ----------------------------------------------------------------------
// cloud_layer_drift_m is "metres" as Main accumulates it; this turns it into kilometres.
const float CL_DRIFT_KM = 0.001;
// Standard deviation of single_value_cubic (measured over 400,000 points: mean 0, sd 0.2318,
// close to Gaussian). The cover thresholds below are in units of it.
const float CL_NOISE_SD = 0.2318;
// Standard deviation of gen_cirrus_noise about its mean of 0.5: SD * sqrt( 1.25 ) / 3.
const float CL_CIRRUS_SD = 0.0864;
// One pixel, in radians (about 75 degrees over 1080 rows, with a little margin).
const float CL_PIXEL_RAD = 0.0015;

// mirror of CloudDeck.etage_of: 0 low, 1 mid, 2 high. The drift uniform is per etage.
int cl_etage( int genus )
{
	if( genus == CL_GENUS_AC || genus == CL_GENUS_AS ) return 1;
	if( genus == CL_GENUS_CS || genus == CL_GENUS_CI || genus == CL_GENUS_CC ) return 2;
	return 0;
}

// mirror of CloudDeck.sunlit_depression_deg: how far below the horizon the sun may be while a
// cloud h_km up is still lit, arccos( R / ( R + h ) ), written as an arctangent because the
// cosine form loses its digits in float32 (3.2 degrees at 10 km, 1.76 at 3 km).
float cl_sunlit_depression_deg( float h_km )
{
	float h = max( h_km, 0.0 );
	return degrees( atan( sqrt( h * ( 2.0 * CL_EARTH_R_KM + h ) ) / CL_EARTH_R_KM ) );
}

// mirror of CloudDeck.shell_distance_m (in km, and from a camera cam_h_km above the ground):
// the distance along a ray of sin( elevation ) = mu to the shell h_km above the ground.
// -1 when the camera is at or above the shell. Written so that nothing large is subtracted.
float cl_shell_t( float mu, float cam_h_km, float h_km )
{
	float dh = h_km - cam_h_km;
	if( dh <= 0.0 )
		return -1.0;
	float b = ( CL_EARTH_R_KM + cam_h_km ) * mu;
	float c = dh * ( 2.0 * CL_EARTH_R_KM + h_km + cam_h_km );
	float s = sqrt( b * b + c );
	return b >= 0.0 ? c / ( b + s ) : s - b;
}

// One octave of value noise, mean 0, sd CL_NOISE_SD.
float cl_n( int seed, vec2 p )
{
	return single_value_cubic( seed, p.x, p.y );
}

// One octave of BILLOW noise, 4 |n| - 1: rounded lumps with creases between them (the same
// fold as gen_fractal_ping_pong, which gave the old clouds their shape). Mean CL_BILLOW_MEAN,
// sd CL_BILLOW_SD (a folded normal of sd CL_NOISE_SD). `keep` fades the octave to its mean.
const float CL_BILLOW_MEAN = -0.2602;
const float CL_BILLOW_SD = 0.5589;
float cl_b( int seed, vec2 p, float keep )
{
	if( keep <= 0.001 )
		return CL_BILLOW_MEAN;
	return mix( CL_BILLOW_MEAN, 4.0 * abs( single_value_cubic( seed, p.x, p.y ) ) - 1.0, keep );
}

// cl_cut for a sum of billow octaves, whose distribution leans to the bright side (a fit to
// the quantiles of two million samples: 0.1 -> 1.37, 0.5 -> -0.14, 0.9 -> -1.17).
float cl_cut_billow( float cover )
{
	float c = clamp( cover, 0.03, 0.97 );
	float l = -log( c / ( 1.0 - c ) );
	return -0.135 + 0.567 * l + 0.045 * l * l;
}

// How much of an octave to keep: 1 while a pixel's footprint on the shell is well under the
// octave's lattice, 0 once it is as large (the octave would alias: it is replaced by its mean).
float cl_keep( float foot_km, float lattice_km )
{
	return 1.0 - smoothstep( 0.3 * lattice_km, 0.9 * lattice_km, foot_km );
}

// cl_n at `freq` lattices per km, faded to its mean (0) where a pixel's footprint nears the
// lattice: near the horizon even a 10 km octave would alias into hard streaks.
float cl_nk( int seed, vec2 p, float freq, float foot_km )
{
	float keep = cl_keep( foot_km, 1.0 / freq );
	if( keep <= 0.001 )
		return 0.0;
	return keep * single_value_cubic( seed, p.x * freq, p.y * freq );
}

// The threshold, in standard deviations, above which a share `cover` of a Gaussian field lies
// (a logistic fit to the measured quantiles of the noise: 0.1 -> 1.35, 0.5 -> 0, 0.9 -> -1.35).
float cl_cut( float cover )
{
	float c = clamp( cover, 0.03, 0.97 );
	return -log( c / ( 1.0 - c ) ) * 0.617;
}

// A continuous sheet: its opacity follows the cover, thinner and thicker in places while the
// cover is partial, closed at full cover. z is a unit-variance field.
float cl_veil( float cover, float z )
{
	return smoothstep( 0.0, 1.0, cover * 1.25 + z * 0.3 * ( 1.0 - cover ) );
}

// Pattern coordinates with the cross-wind axis scaled by `across` ( > 1 = streaks along the
// wind, < 1 = rolls across it ). The scaling pivots on the CAMERA's zenith (rel_km is the hit
// point relative to the camera), so a turning wind turns the pattern overhead instead of
// sweeping it round the world origin, and the along-wind axis is left alone, so the drift's
// speed on screen is exact. base_km = camera position - drift.
vec2 cl_aniso( vec2 rel_km, vec2 base_km, vec2 wind_u, float across )
{
	vec2 wind_v = vec2( -wind_u.y, wind_u.x );
	return base_km + wind_u * dot( rel_km, wind_u ) + wind_v * ( dot( rel_km, wind_v ) * across );
}

// Every recipe returns ( share of the pixel hidden 0..1, core 0 thin edge .. 1 thick middle,
// share of the visible cloud that is a sunlit side or top ).

// Cu, TCu, Cb: billows with flat bases. Two taps of ONE billow field: p0 on the base shell and
// p1 on a shell part-way up. The ray meets the base first, so where the base tap is cloud the
// grey underside shows; where only the upper tap is cloud, a sunlit side shows. Toward the
// horizon the upper tap lands further out, which is what stands the clouds up. The two
// finest octaves are shared by both taps. 6 evaluations.
vec3 cl_cumulus( vec2 p0, vec2 p1, float cover, float foot_km, float heavy )
{
	// Lattices per km. A billow lump is about half a lattice across: fair-weather cumulus a
	// few hundred metres, heavy ones wider.
	float fq = mix( 1.3, 0.7, heavy );
	float k0 = cl_keep( foot_km, 1.0 / fq );
	float k1 = cl_keep( foot_km, 0.417 / fq );
	float k2 = cl_keep( foot_km, 0.174 / fq );
	float k3 = cl_keep( foot_km, 0.0725 / fq );
	vec2 q0 = p0 * fq;
	vec2 q1 = p1 * fq;
	float detail = 0.3 * cl_b( 13, q0 * 5.76 + vec2( -3.3, 9.1 ), k2 )
		+ 0.16 * cl_b( 14, q0 * 13.8 + vec2( 4.9, 1.7 ), k3 );
	float f0 = cl_b( 11, q0, k0 ) + 0.55 * cl_b( 12, q0 * 2.4 + vec2( 13.1, -7.7 ), k1 ) + detail;
	float f1 = cl_b( 11, q1, k0 ) + 0.55 * cl_b( 12, q1 * 2.4 + vec2( 13.1, -7.7 ), k1 ) + detail;
	float sd = max( CL_BILLOW_SD * sqrt( k0 * k0 + 0.3025 * k1 * k1 + 0.09 * k2 * k2 + 0.0256 * k3 * k3 ), 0.01 );
	// The upper tap adds cloud beside the base tap's, so the base field aims a little low.
	float cut = CL_BILLOW_MEAN * 2.01 + sd * cl_cut_billow( cover * 0.8 );
	float edge = sd * 0.10;
	float a0 = smoothstep( cut - edge, cut + edge, f0 );
	// Part-way up the cloud is narrower than its base.
	float cut_up = cut + sd * mix( 0.32, 0.14, heavy );
	float a1 = smoothstep( cut_up - edge, cut_up + edge, f1 );
	float hidden = max( a0, a1 );
	float core = smoothstep( cut + edge, cut + edge + sd * 1.3, f0 );
	float tops = a1 * ( 1.0 - a0 ) / max( hidden, 0.001 );
	// Far away the cells merge, and seen edge-on the gaps close.
	float merged = clamp( cover * ( 1.6 + 0.8 * heavy ), 0.0, 1.0 );
	return vec3( mix( merged, hidden, k0 ), mix( 0.5, core, k0 ), mix( 0.5, tops, k0 ) );
}

// Sc: a lumpy deck, its lumps drawn out into rolls across the wind (pa = cl_aniso
// coordinates). A broad octave makes thicker and thinner regions. 4 evaluations.
vec3 cl_stratocumulus( vec2 p, vec2 pa, float cover, float foot_km, float soft )
{
	float k0 = cl_keep( foot_km, 1.1 );
	float k1 = cl_keep( foot_km, 0.55 );
	float k2 = cl_keep( foot_km, 0.28 );
	float f = cl_b( 22, pa * 0.9, k0 ) + 0.5 * cl_b( 23, pa * 1.8 + vec2( 5.3, 2.9 ), k1 )
		+ 0.25 * cl_b( 24, p * 3.6 + vec2( -8.1, 4.4 ), k2 );
	float sd_b = CL_BILLOW_SD * sqrt( k0 * k0 + 0.25 * k1 * k1 + 0.0625 * k2 * k2 );
	// The broad octave, at 0.6 of the billows' full spread.
	float broad = 0.6 * CL_BILLOW_SD * 1.1456 * cl_nk( 21, p, 0.125, foot_km ) / CL_NOISE_SD;
	f += broad;
	float sd = max( sqrt( sd_b * sd_b + 0.148 ), 0.01 );
	float cut = CL_BILLOW_MEAN * 1.75 + sd * cl_cut_billow( cover );
	float edge = sd * mix( 0.14, 0.3, soft );
	float hidden = smoothstep( cut - edge, cut + edge, f );
	hidden = mix( hidden, 1.0, smoothstep( 0.93, 1.0, cover ) );
	// How thick the deck is here, above its edge: under a closed deck this is the only texture.
	float core = 1.0 - exp( -1.1 * max( f - cut, 0.0 ) / sd );
	return vec3( hidden, core, 0.0 );
}

// St: a low, featureless grey sheet. 2 evaluations.
vec3 cl_stratus( vec2 p, float cover, float foot_km )
{
	float f = cl_nk( 31, p, 0.09, foot_km ) + 0.5 * cl_nk( 32, p + vec2( 13.7, -22.6 ), 0.27, foot_km );
	float z = f / ( CL_NOISE_SD * 1.118 );
	return vec3( cl_veil( cover, z ), clamp( 0.55 + 0.25 * z, 0.0, 1.0 ), 0.0 );
}

// Ns: a near-opaque dark base with ragged darker scud under it. 3 evaluations.
vec3 cl_nimbostratus( vec2 p, float cover, float foot_km )
{
	float z = cl_nk( 35, p, 0.07, foot_km ) / CL_NOISE_SD;
	float k0 = cl_keep( foot_km, 1.25 );
	float k1 = cl_keep( foot_km, 0.53 );
	float g = 0.0;
	if( k0 > 0.001 )
		g += k0 * cl_n( 36, p * 0.8 + vec2( 1.9, 7.3 ) );
	if( k1 > 0.001 )
		g += 0.5 * k1 * cl_n( 37, p * 1.9 + vec2( -4.2, 0.6 ) );
	float scud = smoothstep( -0.8, 1.8, g / ( CL_NOISE_SD * 1.118 ) );
	float hidden = cl_veil( min( cover * 1.15, 1.0 ), z );
	return vec3( hidden, clamp( 0.66 + 0.08 * z + 0.3 * scud, 0.0, 1.0 ), 0.0 );
}

// Ac and Cc: small rounded lumps that come in patches. cell_km is a lump's size (Cc finer);
// pa carries the ripple. Two billow octaves make the lumps, a broad octave says where the
// patches are. `lumpy` (castellanus) hardens the edges. 3 evaluations.
vec3 cl_cellular( vec2 p, vec2 pa, float cover, float foot_km, float cell_km, float lumpy )
{
	float k0 = cl_keep( foot_km, cell_km * 1.4 );
	float k1 = cl_keep( foot_km, cell_km * 0.7 );
	float b = cl_b( 42, pa * ( 0.5 / cell_km ), k0 ) + 0.5 * cl_b( 43, pa * ( 1.0 / cell_km ) + vec2( 6.1, -2.3 ), k1 );
	float sd_b = sqrt( k0 * k0 + 0.25 * k1 * k1 );
	float f = 0.8 * cl_nk( 41, p, 0.33, foot_km ) / CL_NOISE_SD + ( b - CL_BILLOW_MEAN * 1.5 ) / CL_BILLOW_SD;
	float sd = sqrt( 0.64 + sd_b * sd_b );
	float cut = sd * cl_cut( cover );
	float edge = sd * mix( 0.22, 0.14, lumpy );
	float hidden = smoothstep( cut - edge, cut + edge, f );
	float core = smoothstep( cut, cut + sd * 1.5, f );
	return vec3( hidden, core, 0.0 );
}

// As and Cs: a smooth veil. `fibre` (Cs) draws faint fibres along the wind through pa.
// 2 evaluations.
vec3 cl_veil_sheet( vec2 p, vec2 pa, float cover, float foot_km, float fibre )
{
	float f = cl_nk( 45, p, 0.05, foot_km );
	float w = mix( 0.4, 0.5, fibre ) * cl_keep( foot_km, mix( 6.0, 1.3, fibre ) );
	if( w > 0.001 )
		f += w * cl_n( 46, pa * mix( 0.16, 0.25, fibre ) + vec2( 8.8, -2.4 ) );
	float z = f / ( CL_NOISE_SD * sqrt( 1.0 + w * w ) );
	return vec3( cl_veil( cover, z ), clamp( 0.5 + 0.25 * z, 0.0, 1.0 ), 0.0 );
}

// Ci: today's wind-combed streaks (gen_cirrus_noise at today's scale, with cirrus_scale and
// half of cirrus_stretch), now on their shell. Unlike sample_cirrus_noise the stretch pivots
// on the camera's zenith, the drift is the high etage's and there is no mackerel wave (a
// regular comb at this scale; Cc is the rippled sky). 3 evaluations.
vec3 cl_cirrus( vec2 rel_km, vec2 base_km, vec2 wind_u, float cover, float foot_km )
{
	vec2 wind_v = vec2( -wind_u.y, wind_u.x );
	float along_km = dot( rel_km, wind_u );
	float cross_km = dot( rel_km, wind_v );
	// Cirrus comes in bands: a broad octave (drawn out a little along the wind) moves the
	// threshold, and bends the streaks that run through it, as fallstreaks hook.
	float band = cl_nk( 53, base_km + wind_u * ( along_km * 0.5 ) + wind_v * cross_km, 0.11, foot_km ) / CL_NOISE_SD;
	cross_km += band * 1.1;
	// Per km: today's streak scale as it looked overhead under a 9 km deck.
	float freq = max( cirrus_scale, 0.1 ) * 0.061;
	// Half the old stretch: on a shell at its real height the streaks end.
	float stretch = 1.0 + ( max( cirrus_stretch, 1.0 ) - 1.0 ) * 0.5;
	vec2 q = ( base_km + wind_u * along_km + wind_v * ( cross_km * stretch ) ) * freq;
	// The finest lattice across the streaks, in km.
	float keep = cl_keep( foot_km, 0.43 / ( freq * stretch ) );
	float z = 1.2 * band;
	if( keep > 0.001 )
		z += keep * ( gen_cirrus_noise( q ) - 0.5 ) / CL_CIRRUS_SD;
	float sd = sqrt( keep * keep + 1.44 );
	float cut = sd * cl_cut( cover );
	float hidden = smoothstep( cut - 0.35 * sd, cut + 1.3 * sd, z );
	return vec3( hidden, 0.0, 0.0 );
}

// The deck over `col` (the sky with sun, moon, stars and aurora already in it), for a view ray
// `eye` from a camera at world `cam_pos`. The other arguments are sky()'s shared values: the
// sun's direction, the sky gradient colour, the warm sun tint, the reddening ramp, the sunset
// and night amounts, the bearing toward the sun, and the chord distance to the sun.
// The most a genus hides (1 = a closed cloud). The layer loop and the shade a layer casts on
// the ones below both read it.
float cl_opacity( int genus )
{
	if( genus == CL_GENUS_SC ) return 0.98;
	if( genus == CL_GENUS_ST ) return 0.97;
	if( genus == CL_GENUS_AS ) return 0.92;   // never quite closed: the sun stays a dimmed disc
	if( genus == CL_GENUS_AC ) return 0.9;
	if( genus == CL_GENUS_CC ) return 0.7;
	if( genus == CL_GENUS_CS ) return 0.45;
	if( genus == CL_GENUS_CU || genus == CL_GENUS_TCU || genus == CL_GENUS_CB || genus == CL_GENUS_NS ) return 1.0;
	return 0.58;                              // Ci, and any genus this file does not know
}

vec3 clouds_layered( vec3 col, vec3 eye, vec3 cam_pos, vec3 sun_dir, vec3 sky_color, vec3 sun_warm,
		float sun_redden, float sunset_amount, float night_amount, float toward_sun, float sun_dist )
{
	float mu = eye.y;
	float above = mu - horizon_height;
	if( above <= 0.0 )
		return col;
	// A layer fades out over the last degree above the horizon line.
	float low_fade = smoothstep( 0.0, 0.014, above );
	float cam_h = max( cam_pos.y - cloud_ground_y, 0.0 ) * 0.001;
	vec2 cam_km = cam_pos.xz * 0.001;
	// What distant cloud fades into: the sky behind it, without the sun's glare.
	vec3 airlight = min( col, vec3( 1.2 ) );
	float air_lum = dot( airlight, vec3( 0.299, 0.587, 0.114 ) );
	float sun_alt_deg = degrees( asin( clamp( sun_dir.y, -1.0, 1.0 ) ) );
	float sun_ang_deg = degrees( 2.0 * asin( clamp( sun_dist * 0.5, 0.0, 1.0 ) ) );
	// Downwind, in world x (east) and z (south), from the bearing the cirrus already uses.
	float wind_ang = cirrus_direction * TAU;
	vec2 wind_u = vec2( sin( wind_ang ), -cos( wind_ang ) );
	// Looking toward the sun: thin cloud whitens, and thin edges carry a bright lining.
	float forward = pow( 1.0 - clamp( sun_dist, 0.0, 1.0 ), 5.0 );
	float lining = pow( max( 0.0, 1.0 - sun_dist ), 3.0 );
	// The sunset palette of the old cloud block: warm toward the sun, indigo away from it,
	// the pink belt at mid height opposite the sun.
	vec3 sunset_pal = vec3( 1.0 );
	if( sunset_amount > 0.0 )
	{
		float ch = clamp( mu * 4.0, 0.0, 1.0 );
		vec3 pal_warm = mix( vec3( 0.95, 0.48, 0.14 ), vec3( 1.0, 0.80, 0.42 ), ch );
		vec3 pal_cool = mix( vec3( 0.34, 0.26, 0.56 ), vec3( 0.64, 0.67, 0.88 ), ch );
		float belt = ch * ( 1.0 - ch ) * 4.0 * ( 1.0 - toward_sun );
		sunset_pal = mix( pal_cool, pal_warm, toward_sun );
		sunset_pal = mix( sunset_pal, vec3( 0.90, 0.58, 0.72 ), clamp( belt * 0.55, 0.0, 1.0 ) );
	}
	// 1 once the sun is on or under the horizon: only then may a layer the sun still reaches
	// stay brighter than the night mix (by day that mix is the eclipse's, and stays whole).
	float after_sunset = 1.0 - smoothstep( 0.0, 0.1, sun_dir.y );
	// The sunlight each slot gets through the layers above it (slots are sorted by base,
	// lowest first).
	float lit_slot[3];
	lit_slot[2] = 1.0;
	for( int j = 2; j > 0; j-- )
	{
		float cj = clamp( cloud_layers_a[j].w, 0.0, 1.0 );
		lit_slot[j - 1] = lit_slot[j] * ( cj < 0.01 ? 1.0 : 1.0 - cj * cl_opacity( int( cloud_layers_a[j].x + 0.5 ) ) * 0.6 );
	}
	vec3 halo = vec3( 0.0 );
	vec3 acc = vec3( 0.0 );     // the cloud light gathered so far
	float seen = 1.0;           // how much of what lies behind still shows
	// From the lowest layer up, so that a pixel a low deck has closed skips the layers above
	// it (the same picture as drawing from the top down: "over" is associative).
	for( int slot = 0; slot < 3; slot++ )
	{
		float lit_above = lit_slot[slot];
		vec4 la = cloud_layers_a[slot];
		float cover = clamp( la.w, 0.0, 1.0 );
		if( cover < 0.01 )
			continue;
		int genus = int( la.x + 0.5 );
		int org = int( cloud_layers_b[slot].x + 0.5 );
		float h_base = ( la.y - cloud_ground_y ) * 0.001;
		float thick = max( ( la.z - la.y ) * 0.001, 0.05 );
		float dh = h_base - cam_h;
		// A camera inside or above a layer does not see it from below.
		float below_it = smoothstep( 0.02, 0.12, dh );
		if( below_it <= 0.0 )
			continue;
		float dist = cl_shell_t( mu, cam_h, h_base );
		if( dist <= 0.0 )
			continue;
		// The sine of the angle at which the ray meets the shell, and a pixel's footprint on it.
		float mu_s = sqrt( mu * mu + 2.0 * dh / CL_EARTH_R_KM );
		float foot = dist * CL_PIXEL_RAD / max( mu_s, 0.02 );
		int etage = cl_etage( genus );
		vec2 base_km = cam_km - cloud_layer_drift_m[etage] * CL_DRIFT_KM;
		vec2 rel_km = eye.xz * dist;
		vec2 p = base_km + rel_km;

		vec3 shape = vec3( 0.0 );
		float opacity = cl_opacity( genus );
		float grey = 0.7;      // how dark a thick underside gets, as a share of white
		float ice = 0.0;        // 1 = thin ice cloud, lit all the way through
		float cells = 0.0;      // 1 = separate clouds, each as thick as the layer
		float low = 0.0;        // 1 = takes the storm darkening
		float thin = 1.0;       // share of the layer's depth that shades its underside
		if( genus == CL_GENUS_CU || genus == CL_GENUS_TCU || genus == CL_GENUS_CB )
		{
			float heavy = ( genus == CL_GENUS_CU && org != CL_ORG_TOWERS ) ? 0.0 : 1.0;
			float lift = min( thick * 0.5, mix( 0.35, 1.2, heavy ) );
			float dist_up = cl_shell_t( mu, cam_h, h_base + lift );
			shape = cl_cumulus( p, base_km + eye.xz * dist_up, cover, foot, heavy );
			grey = mix( 0.76, 0.46, heavy );
			cells = 1.0;
			low = 1.0;
		}
		else if( genus == CL_GENUS_SC )
		{
			float across = org == CL_ORG_ROLLS ? 0.4 : ( org == CL_ORG_SHEET ? 0.65 : 0.8 );
			shape = cl_stratocumulus( p, cl_aniso( rel_km, base_km, wind_u, across ), cover, foot,
				org == CL_ORG_SHEET ? 1.0 : 0.3 );
			grey = 0.68;
			cells = 1.0;
			low = 1.0;
		}
		else if( genus == CL_GENUS_ST )
		{
			shape = cl_stratus( p, cover, foot );
			grey = 0.62;
			low = 1.0;
		}
		else if( genus == CL_GENUS_NS )
		{
			shape = cl_nimbostratus( p, cover, foot );
			grey = 0.36;
			low = 1.0;
		}
		else if( genus == CL_GENUS_AC )
		{
			float lumpy = org == CL_ORG_TOWERS ? 1.0 : 0.0;
			float across = ( org == CL_ORG_ROLLS || org == CL_ORG_STREAKS ) ? 0.45 : 1.0;
			shape = cl_cellular( p, cl_aniso( rel_km, base_km, wind_u, across ), cover, foot,
				mix( 0.2, 0.3, lumpy ), lumpy );
			grey = 0.82;
			cells = 1.0;
			thin = 0.4;
		}
		else if( genus == CL_GENUS_CC )
		{
			shape = cl_cellular( p, cl_aniso( rel_km, base_km, wind_u, 0.4 ), cover, foot, 0.09, 0.0 );
			ice = 1.0;
		}
		else if( genus == CL_GENUS_AS )
		{
			shape = cl_veil_sheet( p, p, cover, foot, 0.0 );
			grey = 0.66;
		}
		else if( genus == CL_GENUS_CS )
		{
			shape = cl_veil_sheet( p, cl_aniso( rel_km, base_km, wind_u, 3.0 ), cover, foot, 1.0 );
			ice = 1.0;
		}
		else
		{
			// Ci, and any genus this file does not know.
			shape = cl_cirrus( rel_km, base_km, wind_u, cover, foot );
			ice = 1.0;
		}

		// ---- Light --------------------------------------------------------------------------
		// The sun's altitude over THIS layer's own horizon: a high cloud is still lit after
		// the ground's sunset, and the low deck goes grey first.
		float alt_c = sun_alt_deg + cl_sunlit_depression_deg( h_base );
		float sunlit = smoothstep( 0.0, 3.0, alt_c );
		float direct = sunlit * lit_above;
		float red_c = 1.0 - smoothstep( 0.0, 16.0, alt_c );
		vec3 sun_col = mix( vec3( 1.0, 0.98, 0.95 ), vec3( 1.0, 0.60, 0.32 ), red_c );
		sun_col = mix( sun_col, vec3( 0.96, 0.38, 0.30 ), smoothstep( 0.75, 1.0, red_c ) );
		// The underside darkens with the optical thickness, and under an overcast above.
		float depth = thick * mix( cover, 0.5 + 0.5 * cover, cells ) * mix( 1.0, 0.25, ice ) * thin;
		float dark = 1.0 - exp( -2.0 * depth );
		float under = mix( 1.0, grey, dark * shape.y ) * ( 0.8 + 0.2 * lit_above );
		vec3 shade_col = clouds_bottom_color * under;
		vec3 lit_col = clouds_top_color * sun_col;
		// What share of the cloud in this pixel the sun reaches: all of an ice cloud, the
		// tops and thin edges of a water cloud; less of it when we look at its shaded side.
		float sunny = max( shape.z, ( 1.0 - shape.y ) * 0.8 * ( 1.0 - 0.5 * dark ) );
		sunny *= mix( 1.0, 0.6, toward_sun );
		sunny = mix( sunny, 1.0, ice );
		vec3 body = mix( shade_col, lit_col, clamp( sunny * direct, 0.0, 1.0 ) );
		if( sunset_amount > 0.0 )
		{
			// A layer the sun has left keeps little of the palette: it goes grey.
			float pal_w = clamp( sunset_amount * 1.15, 0.0, 1.0 ) * mix( 0.2, 0.85, sunlit );
			vec3 dusk_shade = shade_col * vec3( 0.80, 0.72, 0.90 );
			float dusk_lit = clamp( sunny * direct + 0.3 * ( 1.0 - shape.y ), 0.0, 1.0 );
			body = mix( body, mix( dusk_shade, sunset_pal, dusk_lit ), pal_w );
		}
		// Thin cloud in front of the sun whitens; a thin edge near it gets a warm lining.
		body = mix( body, sun_col, forward * direct * ( 1.0 - 0.7 * shape.y * ( 1.0 - ice ) ) * mix( 1.0, 0.1, dark * ( 1.0 - ice ) ) );
		body += sun_warm * lining * ( 1.0 - shape.y ) * shape.x * ( 0.6 + sun_redden * 1.4 ) * direct;
		if( genus == CL_GENUS_AS )
		{
			// The sun through altostratus: a wide smudge round the dimmed disc.
			body += sun_col * exp( -sun_ang_deg * sun_ang_deg / 64.0 ) * 0.55 * direct;
		}
		// Night: the cloud takes the sky's colour, as today, less so while the sun still
		// reaches the layer.
		body = mix( body, sky_color, clamp( night_amount, 0.0, 0.98 ) * ( 1.0 - 0.8 * sunlit * after_sunset ) );
		// Storm: today's blue-grey tint and darker middles, on the low decks.
		body = mix( body, storm_cloud_color, clouds_weight * 0.82 * low );
		body *= 1.0 - clouds_weight * 0.35 * shape.y * low;
		// Aerial perspective: distant cloud blends into the sky behind it (greyer under a
		// closed deck), and smoke or dust takes it sooner.
		float haze = 1.0 - exp( -dist / ( 70.0 + 14.0 * h_base ) );
		haze = max( haze * 0.9, hazard_haze * 0.7 );
		// Under a deck the air between is lit by the deck: grey-white, not the blue behind it.
		vec3 far_col = mix( airlight, mix( vec3( air_lum ), shade_col, 0.7 ), smoothstep( 0.3, 0.9, cover ) );
		body = mix( body, far_col, haze );

		float alpha = clamp( shape.x, 0.0, 1.0 ) * opacity * below_it * low_fade;
		acc += body * ( alpha * seen );

		// ---- The 22 degree halo: a high ice sheet only ---------------------------------------
		if( genus == CL_GENUS_CS && cloud_halo > 0.01 && sun_dir.y > -0.02 )
		{
			float off = sun_ang_deg - CL_HALO_DEG;
			if( off > -1.0 && off < 7.0 )
			{
				// A sharp reddish inner edge, a soft bluish-white fade outward, ~1.5 deg wide.
				float ring = smoothstep( -0.9, 0.3, off ) * exp( -max( off, 0.0 ) / 2.0 );
				vec3 ring_col = mix( vec3( 1.0, 0.70, 0.52 ), vec3( 0.90, 0.95, 1.0 ), smoothstep( -0.4, 0.9, off ) );
				float sheet_thin = 1.0 - smoothstep( 2.0, 5.0, thick );
				float veil = 0.35 + 0.65 * clamp( shape.x, 0.0, 1.0 );
				float day = smoothstep( -0.02, 0.06, sun_dir.y ) * ( 1.0 - night_amount );
				// The layers below hide it; its own veil does not.
				halo += ring_col * ( ring * cloud_halo * sheet_thin * veil * day * lit_above * below_it * low_fade * 0.18 * seen );
			}
		}
		seen *= 1.0 - alpha;
		if( seen < 0.025 )
			break;
	}
	return col * seen + acc + halo;
}

// ---- Convective towers (F-042 Phase 4) ----------------------------------------------------
// mirror of the TOWER_* constants of CloudDeck: pinned by cloud_deck_selftest, which reads this
// file. Keep one constant a line, in this form.
const float CL_TOWER_TCU_BASE = 0.8;
const float CL_TOWER_TCU_WIDE_AT = 0.33;
const float CL_TOWER_TCU_NECK = 0.9;
const float CL_TOWER_TCU_DOME_YOUNG = 0.5;
const float CL_TOWER_TCU_DOME_OLD = 0.75;
const float CL_TOWER_TCU_SLIM_YOUNG = 0.65;
const float CL_TOWER_CB_BASE = 0.75;
const float CL_TOWER_CB_WIDE_AT = 0.3;
const float CL_TOWER_CB_NECK = 0.78;
const float CL_TOWER_CB_DOME_YOUNG = 0.5;
const float CL_TOWER_CB_DOME_OLD = 0.97;
const float CL_TOWER_CB_SLIM_YOUNG = 0.6;
const float CL_TOWER_CB_BULGE = 1.65;
const float CL_TOWER_CB_BULGE_M0 = 0.35;
const float CL_TOWER_CB_BULGE_M1 = 0.9;
const float CL_TOWER_CB_BULGE_H0 = 0.62;
const float CL_TOWER_CB_BULGE_H1 = 0.84;
const float CL_TOWER_CB_BULGE_TOP = 0.9;

// mirror of CloudDeck._tower_column: rises from base to 1 at wide_at, narrows to neck at dome,
// then closes in a rounded dome to 0 at h = 1; times slim.
float cl_tower_column( float h, float base, float wide_at, float neck, float dome, float slim )
{
	float r = 0.0;
	if( h < wide_at )
	{
		r = mix( base, 1.0, smoothstep( 0.0, 1.0, h / wide_at ) );
	}
	else if( h < dome )
	{
		r = mix( 1.0, neck, ( h - wide_at ) / ( dome - wide_at ) );
	}
	else
	{
		float t = ( h - dome ) / ( 1.0 - dome );
		r = neck * sqrt( max( 1.0 - t * t, 0.0 ) );
	}
	return r * slim;
}

// mirror of CloudDeck.tower_profile: the relative horizontal fill of a convective cell at the
// normalised height h_norm (0 = its base, 1 = its top; 1.0 = the cell's radius). 0 outside
// [0, 1) and for any genus but TCu and Cb.
float cl_tower_profile( int genus, float h_norm, float maturity )
{
	if( h_norm < 0.0 || h_norm >= 1.0 )
		return 0.0;
	float m = clamp( maturity, 0.0, 1.0 );
	if( genus == CL_GENUS_TCU )
	{
		return cl_tower_column( h_norm, CL_TOWER_TCU_BASE, CL_TOWER_TCU_WIDE_AT, CL_TOWER_TCU_NECK,
			mix( CL_TOWER_TCU_DOME_YOUNG, CL_TOWER_TCU_DOME_OLD, m ), mix( CL_TOWER_TCU_SLIM_YOUNG, 1.0, m ) );
	}
	if( genus == CL_GENUS_CB )
	{
		float col = cl_tower_column( h_norm, CL_TOWER_CB_BASE, CL_TOWER_CB_WIDE_AT, CL_TOWER_CB_NECK,
			mix( CL_TOWER_CB_DOME_YOUNG, CL_TOWER_CB_DOME_OLD, m ), mix( CL_TOWER_CB_SLIM_YOUNG, 1.0, m ) );
		float k = smoothstep( CL_TOWER_CB_BULGE_M0, CL_TOWER_CB_BULGE_M1, m );
		float anvil = CL_TOWER_CB_BULGE * k * smoothstep( CL_TOWER_CB_BULGE_H0, CL_TOWER_CB_BULGE_H1, h_norm );
		anvil *= 1.0 - smoothstep( CL_TOWER_CB_BULGE_TOP, 1.0, h_norm );
		return max( col, anvil );
	}
	return 0.0;
}

// The towers of the quarter-resolution pass: called by sky() only when the pass is not the
// radiance cubemap, cloud_detail is 2 or more and there is at least one convective cell.
// Returns (rgb, alpha) for the main pass to composite over the sky (alpha 0 = nothing).
// eye = EYEDIR, cam_pos = POSITION (world), sun_dir = LIGHT0_DIRECTION, sun_dist = the distance
// between eye and sun_dir (as clouds_layered gets it).
// SLICE 4A: a stub, it draws nothing. Slice 4b walks the cells here (the uniform arrays named
// cloud_cells_a, _b and _c, and their count), reads cloud_noise3d and calls cl_tower_profile.
vec4 cl_towers_quarter( vec3 eye, vec3 cam_pos, vec3 sun_dir, float sun_dist )
{
	return vec4( 0.0 );
}
