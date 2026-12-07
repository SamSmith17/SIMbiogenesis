// F-042 slice 6a: the per-genus COVER functions of the cloud deck, moved here byte for byte from
// core/env/sky_clouds.gdshaderinc so that the cloud shadow shader draws the same clouds as the sky.
// Functions and constants only; no uniform. Needs single_value_cubic (core/env/sky_noise_value.gdshaderinc)
// and the global cloud_evolve_km declared BEFORE it is included. Included by sky_clouds.gdshaderinc at the spot where the block stood and
// by core/env/cloud_shadow_map.gdshader.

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
const int CL_ORG_WAVES = 5;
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

// Smooth noise from four lattice values, about 0 with a spread of about 1: a quarter of the
// cost of cl_n, for a field too broad or too fine for its shape to be seen.
float cl_broad( int seed, vec2 p )
{
	vec2 c = floor( p );
	vec2 f = p - c;
	f = f * f * ( 3.0 - 2.0 * f );
	int x = int( c.x ) * PRIME_X;
	int y = int( c.y ) * PRIME_Y;
	return 2.6 * mix( mix( val_coord( seed, x, y ), val_coord( seed, x + PRIME_X, y ), f.x ),
		mix( val_coord( seed, x, y + PRIME_Y ), val_coord( seed, x + PRIME_X, y + PRIME_Y ), f.x ), f.y );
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

// ---- Clouds that change as they travel -----------------------------------------------------
// The fine octaves slide over the coarse one, each its own way, by cloud_evolve_km (Main's
// cosmetic clock): lumps grow, merge and dissolve while the deck drifts. No extra noise.
vec2 cl_evo( vec2 dir )
{
	return dir * cloud_evolve_km;
}

// mirror of CloudDeck.morph_covers: the covers of the old and the new type of a layer that is
// m of the way from one to the other. Together they close `cover` of the sky.
vec2 cl_morph_covers( float cover, float m )
{
	float c = clamp( cover, 0.0, 0.999 );
	float ca = c * ( 1.0 - clamp( m, 0.0, 1.0 ) );
	return vec2( ca, max( 1.0 - ( 1.0 - c ) / ( 1.0 - ca ), 0.0 ) );
}

// The cover thresholds stop at 3 %: below that a layer fades instead of popping in at 3 %.
float cl_faint( float cover )
{
	return smoothstep( 0.002, 0.045, cover );
}

// A broken TCu / Cb deck keeps this share of its cover once its towers are drawn as themselves.
const float CL_TW_FIELD_COVER = 0.25;

// mirror of HorizonModel.tower_field_share. The towers are drawn as themselves: the deck they
// grow from is the field of small cumulus between them. An overcast deck stays ( the towers are
// embedded in it ). `towers` 0..1 = how far it has got.
float cl_tower_field( float cover, float towers )
{
	float closed = smoothstep( 0.75, 1.0, cover );
	return mix( 1.0, mix( CL_TW_FIELD_COVER, 1.0, closed ), towers );
}

// 0 = fair-weather cumulus, 1 = the heavy congestus of a TCu / Cb deck without drawn towers.
float cl_heavy( int genus, int org, float cover, float towers )
{
	if( genus == CL_GENUS_CU )
		return org == CL_ORG_TOWERS ? 1.0 : 0.0;
	return mix( 1.0, smoothstep( 0.75, 1.0, cover ), towers );
}

// ---- Wave clouds (undulatus): Org.WAVES ------------------------------------------------------
// Air that slides over a stable layer ripples, and cloud forms in the crests. The waves stand
// over the ground (w_km = the point in the WORLD, not less the drift) and the cloud runs through
// them, so they only creep. Never a comb: the fronts bend, a crest is a lens with two ends, and
// the waves come in patches. Returns ( height -1 trough .. 1 crest, its slope along the wind,
// how strongly it waves here 0..1, finer ripples on it ). tune = ( strength, how close the
// crests stand ), both 1 as a rule. Three cl_broad.
const vec4 CL_NO_WAVE = vec4( 0.0 );
vec4 cl_wave( vec2 w_km, vec2 p, vec2 wind_u, float len_km, float foot_km, vec2 tune )
{
	float len = len_km / clamp( tune.y, 0.2, 5.0 );
	float keep = cl_keep( foot_km, len * 0.55 );
	if( keep <= 0.001 || tune.x <= 0.0 )
		return CL_NO_WAVE;
	vec2 u = w_km / len;
	vec2 wind_v = vec2( -wind_u.y, wind_u.x );
	float along = dot( u, wind_u );
	float cross_l = dot( u, wind_v );
	// Where it waves at all: patches a dozen crests across, which drift with the cloud.
	float on = smoothstep( -0.85, 0.15, cl_broad( 61, p * ( 0.075 / len ) ) + 0.35 * tune.x );
	if( on <= 0.001 )
		return CL_NO_WAVE;
	float bend = cl_broad( 62, u * 0.12 );
	bend = 0.85 * bend + 0.13 * sin( cross_l * 0.9 + 5.0 * bend + along * 0.4 );
	float ph = TAU * ( along + bend + cloud_evolve_km * 0.12 );
	// A crest is a lens: it swells and dies out along its front, and two fronts never alike.
	float lens = smoothstep( -1.15, 0.75, cl_broad( 64, vec2( along * 0.9 + bend * 0.9, cross_l * 0.16 ) ) );
	float amp = keep * on * mix( 0.25, 1.0, lens ) * min( tune.x, 1.5 );
	// Ripples a fifth as long, on the shallow parts.
	float fine = ( 1.0 - lens ) * sin( ph * 5.0 + 7.0 * bend ) * cl_keep( foot_km, len * 0.12 );
	// The crest is fuller than the trough.
	return vec4( cos( ph + 0.35 * sin( ph ) ), -sin( ph ), clamp( amp, 0.0, 1.0 ), fine );
}

// The crests' spacing by type, km.
float cl_wave_len( int genus )
{
	if( genus == CL_GENUS_SC ) return 1.2;
	if( genus == CL_GENUS_AS ) return 1.9;
	if( genus == CL_GENUS_CC ) return 0.5;
	return 1.15;
}

// Every recipe returns ( share of the pixel hidden 0..1, core 0 thin edge .. 1 thick middle,
// share of the visible cloud that is a sunlit side or top ).

// Cu, TCu, Cb: billows with flat bases. Two taps of ONE billow field: p0 on the base shell and
// p1 on a shell part-way up. The ray meets the base first, so where the base tap is cloud the
// grey underside shows; where only the upper tap is cloud, a sunlit side shows. Toward the
// horizon the upper tap lands further out, which is what stands the clouds up. The two
// finest octaves are shared by both taps. Two cheap octaves finer still fray the edge and
// mottle the underside of the clouds overhead. 6 evaluations and two quarters.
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
	vec2 e1 = vec2( 13.1, -7.7 ) + cl_evo( vec2( 0.8, 0.6 ) ) * ( fq * 2.4 );
	float detail = 0.3 * cl_b( 13, q0 * 5.76 + vec2( -3.3, 9.1 ) + cl_evo( vec2( -0.5, 0.7 ) ) * ( fq * 5.76 ), k2 )
		+ 0.16 * cl_b( 14, q0 * 13.8 + vec2( 4.9, 1.7 ) + cl_evo( vec2( 0.2, -0.6 ) ) * ( fq * 13.8 ), k3 );
	// 25 m and 10 m: only where a pixel is smaller than that.
	float k4 = cl_keep( foot_km, 0.032 / fq );
	if( k4 > 0.01 )
		detail += k4 * ( 0.085 * cl_broad( 15, q0 * 31.0 + cl_evo( vec2( 0.6, -0.4 ) ) * ( fq * 31.0 ) )
			+ 0.055 * cl_keep( foot_km, 0.013 / fq ) * cl_broad( 16, q0 * 77.0 ) );
	float f0 = cl_b( 11, q0, k0 ) + 0.55 * cl_b( 12, q0 * 2.4 + e1, k1 ) + detail;
	float f1 = cl_b( 11, q1, k0 ) + 0.55 * cl_b( 12, q1 * 2.4 + e1, k1 ) + detail;
	float sd = max( CL_BILLOW_SD * sqrt( k0 * k0 + 0.3025 * k1 * k1 + 0.09 * k2 * k2 + 0.0256 * k3 * k3 ), 0.01 );
	// The upper tap adds cloud beside the base tap's, so the base field aims a little low.
	float cut = CL_BILLOW_MEAN * 2.01 + sd * cl_cut_billow( cover * 0.8 );
	// Soft: a cumulus thins out into the air over some tens of metres.
	float edge = sd * 0.24;
	float a0 = smoothstep( cut - edge, cut + edge, f0 );
	// Part-way up the cloud is narrower than its base.
	float cut_up = cut + sd * mix( 0.32, 0.14, heavy );
	float a1 = smoothstep( cut_up - edge, cut_up + edge, f1 );
	float hidden = max( a0, a1 );
	// It never levels off: a base is mottled all over, not one smooth pad.
	float core = 1.0 - exp( -1.5 * max( f0 - cut, 0.0 ) / sd );
	// The base goes over into the side without a line.
	float tops = a1 * ( 1.0 - smoothstep( cut - edge, cut + edge * 3.0, f0 ) ) / max( hidden, 0.001 );
	// Far away the cells merge, and seen edge-on the gaps close.
	float merged = clamp( cover * ( 1.6 + 0.8 * heavy ), 0.0, 1.0 );
	return vec3( mix( merged, hidden, k0 ), mix( 0.5, core, k0 ), mix( 0.5, tops, k0 ) );
}

// Sc: a lumpy deck, its lumps drawn out into rolls across the wind (pa = cl_aniso
// coordinates). A broad octave makes thicker and thinner regions. 4 evaluations.
vec3 cl_stratocumulus( vec2 p, vec2 pa, float cover, float foot_km, float soft, vec4 wv )
{
	float k0 = cl_keep( foot_km, 1.1 );
	float k1 = cl_keep( foot_km, 0.55 );
	float k2 = cl_keep( foot_km, 0.28 );
	float f = cl_b( 22, pa * 0.9, k0 ) + 0.5 * cl_b( 23, pa * 1.8 + vec2( 5.3, 2.9 ) + cl_evo( vec2( 0.8, 0.6 ) ) * 1.8, k1 )
		+ 0.25 * cl_b( 24, p * 3.6 + vec2( -8.1, 4.4 ) + cl_evo( vec2( -0.5, 0.7 ) ) * 3.6, k2 );
	float sd_b = CL_BILLOW_SD * sqrt( k0 * k0 + 0.25 * k1 * k1 + 0.0625 * k2 * k2 );
	// The broad octave, at 0.6 of the billows' full spread.
	float broad = 0.6 * CL_BILLOW_SD * 1.1456 * cl_nk( 21, p, 0.125, foot_km ) / CL_NOISE_SD;
	// In waves the lumps flatten into long rolls.
	float mean = CL_BILLOW_MEAN * 1.75;
	float lumps = 1.0 - 0.5 * wv.z;
	f = mean + ( f - mean ) * lumps + broad + wv.z * ( 0.75 * wv.x + 0.12 * wv.w );
	// 110 m and 45 m: frayed edges and a mottled base, overhead.
	float k3 = cl_keep( foot_km, 0.11 );
	if( k3 > 0.01 )
		f += k3 * ( 0.1 * cl_broad( 25, p * 9.0 + cl_evo( vec2( 0.6, -0.4 ) ) * 9.0 )
			+ 0.065 * cl_keep( foot_km, 0.045 ) * cl_broad( 26, p * 22.0 ) );
	sd_b *= lumps;
	float sd = max( sqrt( sd_b * sd_b + 0.148 + 0.28 * wv.z * wv.z ), 0.01 );
	float cut = mean + sd * cl_cut_billow( cover );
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
	float f = cl_nk( 31, p, 0.09, foot_km ) + 0.5 * cl_nk( 32, p + vec2( 13.7, -22.6 ) + cl_evo( vec2( 1.2, 0.9 ) ), 0.27, foot_km );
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
		g += 0.5 * k1 * cl_n( 37, p * 1.9 + vec2( -4.2, 0.6 ) + cl_evo( vec2( 0.8, 0.6 ) ) * 1.9 );
	float scud = smoothstep( -0.8, 1.8, g / ( CL_NOISE_SD * 1.118 ) );
	float hidden = cl_veil( min( cover * 1.15, 1.0 ), z );
	return vec3( hidden, clamp( 0.66 + 0.08 * z + 0.3 * scud, 0.0, 1.0 ), 0.0 );
}

// Ac and Cc: small rounded lumps that come in patches. cell_km is a lump's size (Cc finer);
// pa carries the ripple. Two billow octaves make the lumps, a broad octave says where the
// patches are. `lumpy` (castellanus) hardens the edges. 3 evaluations.
vec3 cl_cellular( vec2 p, vec2 pa, float cover, float foot_km, float cell_km, float lumpy, vec4 wv )
{
	float k0 = cl_keep( foot_km, cell_km * 1.4 );
	float k1 = cl_keep( foot_km, cell_km * 0.7 );
	float b = cl_b( 42, pa * ( 0.5 / cell_km ), k0 ) + 0.5 * cl_b( 43, pa * ( 1.0 / cell_km ) + vec2( 6.1, -2.3 ) + cl_evo( vec2( 0.3, 0.2 ) ) * ( 1.0 / cell_km ), k1 );
	float sd_b = sqrt( k0 * k0 + 0.25 * k1 * k1 );
	// In waves the lumps give way to long smooth crests.
	float lumps = 1.0 - 0.62 * wv.z;
	float f = 0.8 * cl_nk( 41, p, 0.33, foot_km ) / CL_NOISE_SD + lumps * ( b - CL_BILLOW_MEAN * 1.5 ) / CL_BILLOW_SD
		+ wv.z * ( 1.15 * wv.x + 0.3 * wv.w );
	// A fifth of a lump: its outline is frayed, not drawn.
	float k2 = cl_keep( foot_km, cell_km * 0.28 );
	if( k2 > 0.01 )
		f += 0.2 * k2 * cl_broad( 44, p * ( 3.6 / cell_km ) + cl_evo( vec2( -0.4, 0.5 ) ) * ( 3.6 / cell_km ) );
	float sd = sqrt( 0.64 + lumps * lumps * sd_b * sd_b + 0.66 * wv.z * wv.z );
	float cut = sd * cl_cut( cover );
	// Far off, where the lumps have merged, a patch fades out instead of ending at a line.
	float edge = sd * mix( 1.0, mix( mix( 0.28, 0.14, lumpy ), 0.5, wv.z ), k0 );
	float hidden = smoothstep( cut - edge, cut + edge, f );
	// Between two crests the sheet is thin rather than gone.
	float core = 1.0 - exp( -1.1 * max( f + 0.9 * wv.z * wv.x - cut, 0.0 ) / sd );
	return vec3( hidden, core, 0.0 );
}

// As and Cs: a smooth veil. `fibre` (Cs) draws faint fibres along the wind through pa.
// 2 evaluations.
vec3 cl_veil_sheet( vec2 p, vec2 pa, float cover, float foot_km, float fibre, vec4 wv )
{
	float f = cl_nk( 45, p, 0.05, foot_km );
	float w = mix( 0.4, 0.5, fibre ) * cl_keep( foot_km, mix( 6.0, 1.3, fibre ) );
	if( w > 0.001 )
		f += w * cl_n( 46, pa * mix( 0.16, 0.25, fibre ) + vec2( 8.8, -2.4 ) + cl_evo( vec2( 1.2, 0.9 ) ) * 0.2 );
	float z = f / ( CL_NOISE_SD * sqrt( 1.0 + w * w ) ) + wv.z * ( 1.1 * wv.x + 0.2 * wv.w );
	return vec3( cl_veil( cover, z ), clamp( 0.5 + 0.25 * z, 0.0, 1.0 ), 0.0 );
}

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
