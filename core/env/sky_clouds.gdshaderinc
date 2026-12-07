// F-042 slice 3b (plans/CLOUD_TYPES_PLAN.md): the cloud deck drawn as LAYERS AT THEIR REAL HEIGHT.
//
// Included by core/env/sky.gdshader AFTER its noise functions and BEFORE sky(). Functions and
// constants only: every uniform read here (cloud_layers_a / _b, cloud_layer_drift_m, cloud_halo,
// cloud_ground_y, the globals cloud_ahead_* and cloud_evolve_km, the clouds_* palette, cirrus_*, horizon_height, hazard_haze, clouds_weight,
// storm_cloud_color, weather_air / weather_air_color) is declared in sky.gdshader, and the noise it calls (single_value_cubic,
// gen_cirrus_noise) is defined there, above the include line.
//
// sky() calls clouds_layered() only when cloud_detail >= 1 and never in the radiance cubemap
// pass: tier 0 and the cubemap run the old CIRRUS + CLOUDS blocks unchanged, so the light on
// the ground is the same at every tier. clouds_layered() does not read the convective cells: a
// TCu or Cb LAYER is drawn as heavy cumulus with a dark base. The cells are the TOWERS: see
// "The towers themselves" below (in the half-resolution pass: a traced surface at cloud detail
// 2 and 3, a flat slice at 0 and 1); clouds_layered() only puts them between its layers.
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
// blocks cost 11. A layer on its way from one type to another (cloud_layers_b.w) draws both for
// those seconds.

#include "res://core/env/sky_clouds_cover.gdshaderinc"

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
	float band = cl_nk( 53, base_km + wind_u * ( along_km * 0.5 ) + wind_v * cross_km + cl_evo( vec2( 2.0, 1.5 ) ), 0.11, foot_km ) / CL_NOISE_SD;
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
const float CL_TOWER_CB_BULGE = 1.3;
const float CL_TOWER_CB_BULGE_M0 = 0.35;
const float CL_TOWER_CB_BULGE_M1 = 0.9;
const float CL_TOWER_CB_BULGE_H0 = 0.55;
const float CL_TOWER_CB_BULGE_H1 = 0.88;
const float CL_TOWER_CB_BULGE_TOP = 0.94;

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

// ---- The towers themselves (F-042 slice 4b) -----------------------------------------------
// A convective cell is a body of revolution round a vertical axis: its radius at a height is
// radius x cl_tower_profile, pushed in and out by the billows of cloud_noise3d. A cumulonimbus
// also has an anvil: a lens CL_ANVIL_DEPTH_KM deep from its anvil base, thin at the rim,
// sitting a little downwind of the tower, and a rain shaft under it once it is mature.
// Kilometres throughout; x east, z south, y up, world axes. The Earth's curve only lowers a
// far cell (its drop, d^2 / 2R).
//
// Two ways to draw them, one shape ( cl_stem_field, cl_anvil_density, cl_rain_density ):
//   cl_towers_traced   cloud detail 2 and 3: the tower is a solid surface found by sphere
//                      tracing and lit by its facing, its creases and a light march toward the
//                      sun; the anvil is level slices of ice; the rain a soft shaft.
//   cl_towers_flat     cloud detail 0 and 1: the tower is the slice of its shape that faces the
//                      camera with a painted light, the anvil one sheet.
// Both run in the half-resolution pass.
// Both return ( colour, alpha ) BEFORE night, storm and haze: cl_tower_finish() takes it
// through those in the main pass, and clouds_layered() puts it between the layers by the
// height at which the ray meets the cell ( cl_tower_entry ).

// mirror of CloudDeck.CB_ANVIL_DEPTH_M, in kilometres
const float CL_ANVIL_DEPTH_KM = 2.5;
// The bounding cylinder over the profile's widest: the billows reach out this far.
const float CL_TW_PAD = 1.5;
// The anvil sits downwind of its tower by this share of its radius.
const float CL_TW_ANVIL_SHIFT = 0.3;
// The rain shaft's radius, as a share of the tower's.
const float CL_TW_SHAFT_R = 0.7;
// Cells further than this are not drawn.
const float CL_TW_FAR_KM = 110.0;
// The billows' noise tile is this many tower radii across (5 lumps a tile), kept between
// CL_TW_TILE_MIN and _MAX km.
const float CL_TW_TILE_R = 3.4;
const float CL_TW_TILE_MIN = 2.6;
const float CL_TW_TILE_MAX = 8.0;
// The drawn radius of a tower as a share of its cell's: a towering cumulus is taller than wide.
const float CL_TW_R_TCU = 0.62;
const float CL_TW_R_CB = 0.85;
// Extinction per km of cloud for the view ray, the light ray and rain.
const float CL_TW_SIGMA = 7.0;
const float CL_TW_SIGMA_L = 1.3;
// An anvil is ice: this share of a water cloud's extinction.
const float CL_TW_ICE = 0.3;
const float CL_TW_SIGMA_RAIN = 0.16;

// A ray against a vertical cylinder of radius r round c, between y0 and y1. False on a miss.
bool cl_cyl( vec3 ro, vec3 rd, vec2 c, float r, float y0, float y1, out float t0, out float t1 )
{
	t0 = 0.0;
	t1 = -1.0;
	vec2 oc = ro.xz - c;
	float a = dot( rd.xz, rd.xz );
	float ta = 0.0;
	float tb = 1.0e9;
	if( a > 1.0e-8 )
	{
		float b = dot( oc, rd.xz );
		float h = b * b - a * ( dot( oc, oc ) - r * r );
		if( h <= 0.0 )
			return false;
		h = sqrt( h );
		ta = ( -b - h ) / a;
		tb = ( -b + h ) / a;
	}
	else if( dot( oc, oc ) > r * r )
	{
		return false;
	}
	if( abs( rd.y ) > 1.0e-6 )
	{
		float s0 = ( y0 - ro.y ) / rd.y;
		float s1 = ( y1 - ro.y ) / rd.y;
		ta = max( ta, min( s0, s1 ) );
		tb = min( tb, max( s0, s1 ) );
	}
	else if( ro.y < y0 || ro.y > y1 )
	{
		return false;
	}
	ta = max( ta, 0.0 );
	if( tb <= ta )
		return false;
	t0 = ta;
	t1 = tb;
	return true;
}

// Where in the noise volume cell i's billows are: its own place (by the cell's seed, so a slot
// changing hands never changes a cloud), rising slowly so that a tower boils.
vec3 cl_cell_noff( int i )
{
	float seed = cloud_cells_c[i].y;
	return vec3( seed > 0.00001 ? seed * 37.0 : float( i ) * 5.3 ) - vec3( 0.0, cloud_evolve_km * 1.5, 0.0 );
}

// Cell i as the tower code wants it:
//   c   the tower's axis ( x, z )            ca  the anvil's centre ( x, z )
//   hv  ( base y, top y, anvil base y, ground y ), lowered by the Earth's curve
//   rv  ( radius, anvil radius, maturity, genus )
// False when the slot holds nothing to draw.
bool cl_cell( int i, vec3 ro, vec2 wind_u, out vec2 c, out vec2 ca, out vec4 hv, out vec4 rv )
{
	vec4 a = cloud_cells_a[i];
	vec4 b = cloud_cells_b[i];
	c = ( a.xy + cloud_ahead_cells ) * 0.001;
	float r = b.x * 0.001 * ( int( cloud_cells_c[i].x + 0.5 ) == CL_GENUS_CB ? CL_TW_R_CB : CL_TW_R_TCU );
	// An anvil base of exactly 0 means the cell has no anvil.
	float ar = abs( b.y ) > 0.001 ? b.z * 0.001 : 0.0;
	ca = c + wind_u * ( ar * CL_TW_ANVIL_SHIFT );
	vec2 off = c - ro.xz;
	float d2 = dot( off, off );
	float drop = d2 / ( 2.0 * CL_EARTH_R_KM );
	hv = vec4( a.z * 0.001 - drop, a.w * 0.001 - drop, b.y * 0.001 - drop, cloud_ground_y * 0.001 - drop );
	rv = vec4( r, ar, clamp( b.w, 0.0, 1.0 ), cloud_cells_c[i].x );
	if( d2 > CL_TW_FAR_KM * CL_TW_FAR_KM )
		return false;
	bool stem = r > 0.02 && hv.y > hv.x + 0.05;
	bool anvil = ar > 0.2;
	return stem || anvil;
}

// The stretch of the ray inside the tower's own bounding cylinder ( pad = its radius over the
// profile's: CL_TW_PAD holds every billow ).
bool cl_body_span( vec3 ro, vec3 rd, vec2 c, vec4 hv, vec4 rv, float pad, out float t0, out float t1 )
{
	t0 = 1.0e9;
	t1 = -1.0;
	if( rv.x <= 0.02 || hv.y <= hv.x + 0.05 )
		return false;
	bool is_cb = int( rv.w + 0.5 ) == CL_GENUS_CB;
	float wide = is_cb ? max( 1.0, CL_TOWER_CB_BULGE * smoothstep( CL_TOWER_CB_BULGE_M0, CL_TOWER_CB_BULGE_M1, rv.z ) ) : 1.0;
	return cl_cyl( ro, rd, c, rv.x * wide * pad, hv.x, hv.y, t0, t1 );
}

// The stretch of the ray inside the tower's bounds (and its rain shaft's).
bool cl_stem_span( vec3 ro, vec3 rd, vec2 c, vec4 hv, vec4 rv, float pad, out float t0, out float t1 )
{
	t0 = 1.0e9;
	t1 = -1.0;
	if( rv.x <= 0.02 || hv.y <= hv.x + 0.05 )
		return false;
	bool hit = false;
	float s0;
	float s1;
	bool is_cb = int( rv.w + 0.5 ) == CL_GENUS_CB;
	float wide = is_cb ? max( 1.0, CL_TOWER_CB_BULGE * smoothstep( CL_TOWER_CB_BULGE_M0, CL_TOWER_CB_BULGE_M1, rv.z ) ) : 1.0;
	if( cl_cyl( ro, rd, c, rv.x * wide * pad, hv.x, hv.y, s0, s1 ) )
	{
		t0 = s0;
		t1 = s1;
		hit = true;
	}
	// The rain shaft under a mature cumulonimbus.
	if( is_cb && rv.z > 0.5 && cl_cyl( ro, rd, c, rv.x * CL_TW_SHAFT_R * 1.2, hv.w, hv.x, s0, s1 ) )
	{
		t0 = min( t0, s0 );
		t1 = max( t1, s1 );
		hit = true;
	}
	return hit;
}

// The stretch of the ray inside the anvil's slab.
bool cl_anvil_span( vec3 ro, vec3 rd, vec2 ca, vec4 hv, vec4 rv, out float t0, out float t1 )
{
	t0 = 1.0e9;
	t1 = -1.0;
	if( rv.y <= 0.2 )
		return false;
	return cl_cyl( ro, rd, ca, rv.y * 1.45, hv.z - 0.1, hv.z + CL_ANVIL_DEPTH_KM + 0.1, t0, t1 );
}

// The stretch of the ray inside the cell's bounds: the tower, its rain and the anvil. pad =
// the tower's bounding radius over its profile ( CL_TW_PAD holds every billow; 1 is the tower
// itself, which is what says whether a layer is in front of it ).
bool cl_cell_span( vec3 ro, vec3 rd, vec2 c, vec2 ca, vec4 hv, vec4 rv, float pad, out float t0, out float t1 )
{
	float a0;
	float a1;
	float b0;
	float b1;
	bool ha = cl_stem_span( ro, rd, c, hv, rv, pad, a0, a1 );
	bool hb = cl_anvil_span( ro, rd, ca, hv, rv, b0, b1 );
	t0 = min( a0, b0 );
	t1 = max( a1, b1 );
	return ha || hb;
}

// The tower's shape at p as a signed field: over 0 inside, under 0 outside, about 1 on the
// axis; -1 above its top and below its base. The billows of cloud_noise3d push the surface in
// and out by a share of the radius; `fine` 1 adds the turrets on them.
float cl_stem_field( vec3 p, vec2 c, vec4 hv, vec4 rv, vec3 noff, float fine )
{
	if( rv.x <= 0.02 || p.y <= hv.x || p.y >= hv.y )
		return -1.0;
	float hn = ( p.y - hv.x ) / ( hv.y - hv.x );
	float rs = rv.x * cl_tower_profile( int( rv.w + 0.5 ), hn, rv.z );
	vec3 q = vec3( p.x - c.x, p.y - hv.x, p.z - c.y ) + noff;
	float nf = 1.0 / clamp( rv.x * CL_TW_TILE_R, CL_TW_TILE_MIN, CL_TW_TILE_MAX );
	vec2 nz = textureLod( cloud_noise3d, q * nf, 0.0 ).rg;
	float s = 1.0 - length( p.xz - c ) / max( rs, 0.03 ) + ( nz.g - 0.45 ) * 0.75 + ( nz.r - 0.5 ) * 0.3;
	if( fine > 0.5 )
		s += ( textureLod( cloud_noise3d, q * ( nf * 2.7 ) + vec3( 0.37 ), 0.0 ).g - 0.5 ) * 0.3;
	// A flat base: the field falls to 0 over the lowest few percent of the height.
	return min( s, hn * 9.0 );
}

// The anvil's ice at p: 0 .. 0.8. A lens CL_ANVIL_DEPTH_KM deep with a flat top, an underside
// that rises toward the rim, and a rim frayed by the bulk noise stretched flat.
float cl_anvil_density( vec3 p, vec2 c, vec2 ca, vec4 hv, vec4 rv, vec3 noff )
{
	if( rv.y <= 0.2 )
		return 0.0;
	float top = hv.z + CL_ANVIL_DEPTH_KM;
	if( p.y <= hv.z - 0.2 || p.y >= top + 0.1 )
		return 0.0;
	vec3 q = vec3( p.x - c.x, p.y - hv.x, p.z - c.y ) + noff;
	vec2 fib = textureLod( cloud_noise3d, vec3( q.x * 0.04, q.y * 0.25, q.z * 0.04 ), 0.0 ).rg;
	float u = length( p.xz - ca ) / rv.y * ( 1.0 + ( fib.r - 0.5 ) * 0.9 );
	float under = hv.z + CL_ANVIL_DEPTH_KM * 0.88 * smoothstep( 0.08, 1.0, u );
	float sv = min( ( p.y - under ) / ( 0.35 * CL_ANVIL_DEPTH_KM ), ( top - p.y ) / ( 0.15 * CL_ANVIL_DEPTH_KM ) );
	float sa = min( sv, ( 1.0 - u ) * 2.0 ) + ( fib.g - 0.5 ) * 0.9;
	// Thick over the tower, thin and frayed toward the rim.
	return clamp( sa * 1.3, 0.0, 1.0 ) * mix( 0.8, 0.12, smoothstep( 0.15, 1.0, u ) );
}

// Rain under a mature cumulonimbus at p: streaks hanging from the base, fading toward the
// ground and the shaft's edge. 0 elsewhere.
float cl_rain_density( vec3 p, vec2 c, vec4 hv, vec4 rv, vec3 noff )
{
	if( int( rv.w + 0.5 ) != CL_GENUS_CB || rv.z <= 0.5 || p.y > hv.x || p.y <= hv.w )
		return 0.0;
	vec3 q = vec3( p.x - c.x, p.y - hv.x, p.z - c.y ) + noff;
	float sr = rv.x * CL_TW_SHAFT_R;
	float streak = 0.55 + 0.9 * textureLod( cloud_noise3d, vec3( q.x * 0.9, 0.37, q.z * 0.9 ), 0.0 ).r;
	float hr = ( p.y - hv.w ) / max( hv.x - hv.w, 0.05 );
	return ( 1.0 - smoothstep( 0.45 * sr, sr, length( p.xz - c ) ) ) * smoothstep( 0.5, 0.85, rv.z ) * streak
		* mix( 0.55, 1.0, hr );
}

// How much of the cell there is at p, for the light on its way to a surface: the tower with a
// soft edge, and the anvil's ice at its share.
float cl_cell_shade( vec3 p, vec2 c, vec2 ca, vec4 hv, vec4 rv, vec3 noff )
{
	return clamp( cl_stem_field( p, c, hv, rv, noff, 0.0 ) * 3.0, 0.0, 1.0 )
		+ cl_anvil_density( p, c, ca, hv, rv, noff ) * CL_TW_ICE;
}

// The colour of sunlight that has come along the ground to a cloud whose own sun stands alt_deg
// over ITS horizon: gold, then orange, then crimson as the last of it goes.
vec3 cl_low_sun_color( float alt_deg )
{
	vec3 c = mix( vec3( 1.0, 0.34, 0.10 ), vec3( 1.0, 0.70, 0.38 ), smoothstep( 1.6, 6.0, alt_deg ) );
	return mix( vec3( 0.90, 0.17, 0.13 ), c, smoothstep( 0.1, 1.7, alt_deg ) );
}

// The sun's light on cloud h_km above the ground: ( its colour, how much of it arrives ).
vec4 cl_tw_sun( float h_km, float sun_alt_deg )
{
	float alt_c = sun_alt_deg + cl_sunlit_depression_deg( h_km );
	float sunlit = smoothstep( 0.0, 3.0, alt_c );
	float red_c = 1.0 - smoothstep( 0.0, 16.0, alt_c );
	vec3 sun_col = mix( vec3( 1.0, 0.98, 0.95 ), vec3( 1.0, 0.60, 0.32 ), red_c );
	sun_col = mix( sun_col, vec3( 0.96, 0.38, 0.30 ), smoothstep( 0.75, 1.0, red_c ) );
	// Near sunrise and sunset, the light the layers get.
	sun_col = mix( cl_low_sun_color( alt_c ) * 1.5, sun_col, smoothstep( 4.0, 11.0, alt_c ) );
	return vec4( sun_col, sunlit );
}

// The colour of cloud at height share hg of its cell ( 0 base .. 1 top ): `direct` of the sun
// reaches it, `ice` of it is anvil, `open` is how much sky it sees ( 0 = deep in a crease ),
// `rim` is the shine of a thin edge seen toward the sun.
vec3 cl_tw_colour( vec4 sun, float direct, float hg, float ice, float open, float rim )
{
	// The base is dark, the flanks grey-blue, the anvil paler.
	float amb = mix( 0.34, 0.74, smoothstep( 0.0, 0.55, hg ) );
	amb = mix( amb, 0.84, ice * 0.7 ) * ( 0.68 + 0.32 * open );
	// Under a red sun the side in shadow is a dark slate blue.
	vec3 shade_col = clouds_bottom_color * amb * mix( vec3( 1.0 ), vec3( 0.42, 0.47, 0.62 ), smoothstep( 0.35, 1.0, sun.r - sun.b ) );
	vec3 lit_col = clouds_top_color * sun.rgb;
	vec3 col = mix( shade_col, lit_col, clamp( direct * sun.a, 0.0, 1.0 ) );
	col += sun.rgb * ( rim * sun.a * 0.5 );
	return col;
}

// Where the view ray first meets a cell's own bounds ( the tower, its rain, its anvil; no
// padding for the billows ): ( distance, height above the ground ), in km; distance -1 when
// it meets none. Cheap: no noise. clouds_layered uses the height to put the towers between
// the layers.
vec2 cl_tower_entry( vec3 eye, vec3 cam_pos )
{
	vec2 best = vec2( -1.0, 0.0 );
	if( eye.y <= horizon_height )
		return best;
	vec3 ro = cam_pos * 0.001;
	float wind_ang = cirrus_direction * TAU;
	vec2 wind_u = vec2( sin( wind_ang ), -cos( wind_ang ) );
	float t_min = 1.0e9;
	for( int i = 0; i < 8; i++ )
	{
		if( i >= cloud_cell_count )
			break;
		vec2 c;
		vec2 ca;
		vec4 hv;
		vec4 rv;
		if( !cl_cell( i, ro, wind_u, c, ca, hv, rv ) )
			continue;
		float t0;
		float t1;
		if( cl_cell_span( ro, eye, c, ca, hv, rv, 1.0, t0, t1 ) && t0 < t_min )
		{
			t_min = t0;
			best = vec2( t0, max( ro.y + eye.y * t0 - hv.w, 0.0 ) );
		}
	}
	return best;
}

// The tower's surface along the ray between a0 and a1: its distance, or -1 on a miss.
// Sphere tracing: each step is as long as the field says is safe ( times `relax` ), so the
// steps are short near the surface and the silhouette is sharp; then a bisection, turrets and
// all. `fine` 1 traces the turrets too ( cloud detail 3 ).
float cl_stem_hit( vec3 ro, vec3 eye, float a0, float a1, vec2 c, vec4 hv, vec4 rv, vec3 noff,
		int steps, float relax, float fine )
{
	float tile = clamp( rv.x * CL_TW_TILE_R, CL_TW_TILE_MIN, CL_TW_TILE_MAX );
	// The field changes by at most about this much a km ( the billows, the turrets, the radius ).
	float slope = ( fine > 0.5 ? 11.0 : 6.0 ) / tile + 1.7 / rv.x;
	float safe = relax / slope;
	float t = a0;
	float t_prev = a0;
	for( int k = 0; k < steps; k++ )
	{
		float f = cl_stem_field( ro + eye * t, c, hv, rv, noff, fine );
		if( f > 0.0 )
		{
			float t_out = t_prev;
			float t_in = t;
			for( int r = 0; r < 4; r++ )
			{
				float t_mid = 0.5 * ( t_out + t_in );
				if( cl_stem_field( ro + eye * t_mid, c, hv, rv, noff, 1.0 ) > 0.0 )
					t_in = t_mid;
				else
					t_out = t_mid;
			}
			return t_in;
		}
		t_prev = t;
		t += max( -f, 0.07 ) * safe;
		if( t > a1 )
			break;
	}
	return -1.0;
}

// The colour of the tower's surface at p ( from cl_stem_hit ). The slope of the field there is
// the surface's facing: toward the sun it is lit, away from it grey; a crease between two
// billows is darker than a crown; the light is marched toward the sun through the cell.
// lm = ( light steps, the first step km, its growth ).
vec3 cl_stem_colour( vec3 p, vec3 eye, vec3 ldir, vec2 c, vec2 ca, vec4 hv, vec4 rv, vec3 noff,
		vec3 lm, float sun_alt_deg, float forward, float cell_top )
{
	float tile = clamp( rv.x * CL_TW_TILE_R, CL_TW_TILE_MIN, CL_TW_TILE_MAX );
	float e = tile * 0.015;
	float f0 = cl_stem_field( p, c, hv, rv, noff, 1.0 );
	vec3 g = vec3(
		cl_stem_field( p + vec3( e, 0.0, 0.0 ), c, hv, rv, noff, 1.0 ) - f0,
		cl_stem_field( p + vec3( 0.0, e, 0.0 ), c, hv, rv, noff, 1.0 ) - f0,
		cl_stem_field( p + vec3( 0.0, 0.0, e ), c, hv, rv, noff, 1.0 ) - f0 );
	float gl = length( g );
	vec3 n = gl > 0.0005 ? -g / gl : -eye;
	float facing = smoothstep( -0.45, 0.55, dot( n, ldir ) );
	float open = 1.0;
	if( gl > 0.0005 )
	{
		// A point out along the normal is well outside a crown and still near cloud in a crease.
		float f_out = cl_stem_field( p + n * ( e * 2.5 ), c, hv, rv, noff, 1.0 );
		open = clamp( -f_out / ( 2.5 * gl ), 0.0, 1.0 );
	}
	float shade = 0.0;
	float ls = lm.y;
	vec3 lp = p + n * ( e * 1.5 );
	int lsteps = int( lm.x + 0.5 );
	for( int j = 0; j < lsteps; j++ )
	{
		lp += ldir * ls;
		shade += cl_cell_shade( lp, c, ca, hv, rv, noff ) * ls;
		ls *= lm.z;
	}
	float direct = mix( 0.3, 1.0, exp( -shade * CL_TW_SIGMA_L ) ) * mix( 0.12, 1.0, facing ) * mix( 0.7, 1.0, open ) * 1.12;
	float hg = clamp( ( p.y - hv.x ) / max( cell_top - hv.x, 0.1 ), 0.0, 1.0 );
	vec4 sun = cl_tw_sun( max( p.y - hv.w, 0.0 ), sun_alt_deg );
	float rim = forward * pow( 1.0 - abs( dot( n, eye ) ), 2.0 );
	// The sky lights what faces up more than what faces down.
	return cl_tw_colour( sun, direct, hg, 0.0, open * ( 0.72 + 0.28 * n.y ), rim );
}

// The rain shaft of one cell in front of t_max, added to ( acc, trans ): six steps of a soft
// grey, darker than the base it hangs from.
void cl_rain_over( vec3 ro, vec3 eye, float t_max, vec2 c, vec4 hv, vec4 rv, vec3 noff,
		float sun_alt_deg, inout vec3 acc, inout float trans )
{
	if( int( rv.w + 0.5 ) != CL_GENUS_CB || rv.z <= 0.5 )
		return;
	float t0;
	float t1;
	if( !cl_cyl( ro, eye, c, rv.x * CL_TW_SHAFT_R, hv.w, hv.x, t0, t1 ) )
		return;
	t1 = min( t1, t_max );
	if( t1 <= t0 )
		return;
	float dt = ( t1 - t0 ) / 6.0;
	float od = 0.0;
	for( int k = 0; k < 6; k++ )
		od += cl_rain_density( ro + eye * ( t0 + ( float( k ) + 0.5 ) * dt ), c, hv, rv, noff ) * dt;
	float a = 1.0 - exp( -od * CL_TW_SIGMA_RAIN );
	vec4 sun = cl_tw_sun( 0.5, sun_alt_deg );
	vec3 col = clouds_bottom_color * mix( 0.3, 0.5, sun.a );
	acc += col * ( a * trans );
	trans *= 1.0 - a;
}

// The light the sun puts on anvil ice of density av with `above` km of anvil over it. A high
// sun comes down through the ice; a low one reaches the underside from the side.
float cl_anvil_direct( float av, float above, vec3 ldir, float sun_alt_deg )
{
	float through = exp( -av * above * CL_TW_ICE * CL_TW_SIGMA_L / max( ldir.y, 0.2 ) );
	return mix( 0.8, through, smoothstep( 3.0, 16.0, sun_alt_deg ) );
}

// One cell's anvil in front of t_max, added to ( acc, trans ): n level slices from its
// underside to its top. The slices stand at fixed heights, so nothing swims as the view turns.
void cl_anvil_over( int n, vec3 ro, vec3 eye, float t_max, vec3 ldir, vec2 c, vec2 ca, vec4 hv, vec4 rv,
		vec3 noff, float sun_alt_deg, float forward, inout vec3 acc, inout float trans )
{
	if( rv.y <= 0.2 || eye.y <= 0.004 )
		return;
	float top = hv.z + CL_ANVIL_DEPTH_KM;
	float dz = CL_ANVIL_DEPTH_KM / float( n );
	float path = dz / max( eye.y, 0.1 );
	float reach = rv.y * 1.45;
	for( int j = 0; j < n; j++ )
	{
		float y = hv.z + ( float( j ) + 0.5 ) * dz;
		float t = ( y - ro.y ) / eye.y;
		if( t <= 0.0 )
			continue;
		if( t >= t_max || trans < 0.03 )
			break;
		vec3 p = ro + eye * t;
		vec2 d = p.xz - ca;
		if( dot( d, d ) > reach * reach )
			continue;
		float av = cl_anvil_density( p, c, ca, hv, rv, noff );
		if( av <= 0.004 )
			continue;
		float a = 1.0 - exp( -av * CL_TW_SIGMA * CL_TW_ICE * path );
		float direct = cl_anvil_direct( av, top - y, ldir, sun_alt_deg );
		float hg = clamp( ( y - hv.x ) / max( top - hv.x, 0.1 ), 0.0, 1.0 );
		vec4 sun = cl_tw_sun( max( y - hv.w, 0.0 ), sun_alt_deg );
		vec3 col = cl_tw_colour( sun, direct, hg, 1.0, 1.0 - av, forward * ( 1.0 - av ) );
		acc += col * ( a * trans );
		trans *= 1.0 - a;
	}
}

// The towers of cloud detail 2 and 3, in the half-resolution pass: called by sky() only when
// the pass is not the radiance cubemap and there is at least one convective cell.
// eye = EYEDIR, cam_pos = POSITION (world), sun_dir = LIGHT0_DIRECTION, sun_dist = the distance
// between eye and sun_dir (as clouds_layered gets it).
vec4 cl_towers_traced( vec3 eye, vec3 cam_pos, vec3 sun_dir, float sun_dist )
{
	if( eye.y <= horizon_height )
		return vec4( 0.0 );
	vec3 ro = cam_pos * 0.001;
	float wind_ang = cirrus_direction * TAU;
	vec2 wind_u = vec2( sin( wind_ang ), -cos( wind_ang ) );
	// Trace steps and how far each may overreach; light steps, their first length and growth
	// ( the light march reaches about 2 km at detail 2 and 3 km at detail 3 ); anvil slices.
	bool best_tier = cloud_detail >= 3;
	int steps = best_tier ? 48 : 24;
	float relax = best_tier ? 1.0 : 1.35;
	float fine = best_tier ? 1.0 : 0.0;
	vec3 lm = best_tier ? vec3( 6.0, 0.12, 1.6 ) : vec3( 3.0, 0.25, 2.2 );
	int slices = best_tier ? 8 : 4;
	float sun_alt_deg = degrees( asin( clamp( sun_dir.y, -1.0, 1.0 ) ) );
	// The light comes from the sun; after sunset, from where it went down.
	vec3 ldir = normalize( vec3( sun_dir.x, max( sun_dir.y, 0.03 ), sun_dir.z ) );
	float forward = pow( max( 0.0, 1.0 - sun_dist ), 3.0 );
	// 1. The nearest tower surface on the ray.
	float t_hit = 1.0e9;
	int hit = -1;
	for( int i = 0; i < 8; i++ )
	{
		if( i >= cloud_cell_count )
			break;
		vec2 c;
		vec2 ca;
		vec4 hv;
		vec4 rv;
		if( !cl_cell( i, ro, wind_u, c, ca, hv, rv ) )
			continue;
		float a0;
		float a1;
		if( !cl_body_span( ro, eye, c, hv, rv, CL_TW_PAD, a0, a1 ) || a0 >= t_hit )
			continue;
		vec3 noff = cl_cell_noff( i );
		float t = cl_stem_hit( ro, eye, a0, a1, c, hv, rv, noff, steps, relax, fine );
		if( t >= 0.0 && t < t_hit )
		{
			t_hit = t;
			hit = i;
		}
	}
	// 2. Rain and anvils in front of it ( rain is below every anvil, so it goes first ).
	vec3 acc = vec3( 0.0 );
	float trans = 1.0;
	for( int pass = 0; pass < 2; pass++ )
	{
		for( int i = 0; i < 8; i++ )
		{
			if( i >= cloud_cell_count || trans < 0.03 )
				break;
			vec2 c;
			vec2 ca;
			vec4 hv;
			vec4 rv;
			if( !cl_cell( i, ro, wind_u, c, ca, hv, rv ) )
				continue;
			vec3 noff = cl_cell_noff( i );
			if( pass == 0 )
				cl_rain_over( ro, eye, t_hit, c, hv, rv, noff, sun_alt_deg, acc, trans );
			else
				cl_anvil_over( slices, ro, eye, t_hit, ldir, c, ca, hv, rv, noff, sun_alt_deg, forward, acc, trans );
		}
	}
	// 3. The surface itself.
	if( hit >= 0 && trans >= 0.03 )
	{
		vec2 c;
		vec2 ca;
		vec4 hv;
		vec4 rv;
		cl_cell( hit, ro, wind_u, c, ca, hv, rv );
		vec3 noff = cl_cell_noff( hit );
		float cell_top = max( hv.y, rv.y > 0.2 ? hv.z + CL_ANVIL_DEPTH_KM : hv.y );
		vec3 col = cl_stem_colour( ro + eye * t_hit, eye, ldir, c, ca, hv, rv, noff, lm, sun_alt_deg, forward, cell_top );
		// A cloud has no skin. A ray that only grazes the tower passes through little of it, so the
		// outline fades and frays instead of being cut out of the sky.
		float skin = smoothstep( 0.0, 0.16, cl_stem_field( ro + eye * ( t_hit + 0.2 * rv.x ), c, hv, rv, noff, 1.0 ) );
		// Only the outline: a ray that goes on into the tower's body meets more cloud behind a gap.
		float ta = dot( c - ro.xz, eye.xz ) / max( dot( eye.xz, eye.xz ), 1.0e-6 );
		vec3 pa = ro + eye * max( ta, 0.0 );
		float ra = rv.x * cl_tower_profile( int( rv.w + 0.5 ), clamp( ( pa.y - hv.x ) / ( hv.y - hv.x ), 0.0, 0.97 ), rv.z );
		skin = max( skin, smoothstep( 1.02, 0.72, length( pa.xz - c ) / max( ra, 0.03 ) ) * step( pa.y, hv.y ) );
		acc += col * ( skin * trans );
		trans *= 1.0 - skin;
		// Through the frayed edge the anvil behind shows, not the sky.
		if( trans > 0.03 )
		{
			for( int i = 0; i < 8; i++ )
			{
				if( i >= cloud_cell_count || trans < 0.03 )
					break;
				if( !cl_cell( i, ro, wind_u, c, ca, hv, rv ) )
					continue;
				cl_anvil_over( slices, ro, eye, 1.0e9, ldir, c, ca, hv, rv, cl_cell_noff( i ), sun_alt_deg, forward, acc, trans );
			}
		}
	}
	float alpha = 1.0 - trans;
	if( alpha < 0.004 )
		return vec4( 0.0 );
	return vec4( acc / alpha, alpha );
}

// The towers of cloud detail 0 and 1, in the half-resolution pass: no march. Each tower is the
// slice of its shape that faces the camera ( one sample where the ray passes nearest its
// axis ) with a painted light; each anvil is one sheet; the rain is one sample.
vec4 cl_towers_flat( vec3 eye, vec3 cam_pos, vec3 sun_dir, float sun_dist )
{
	if( eye.y <= horizon_height )
		return vec4( 0.0 );
	vec3 ro = cam_pos * 0.001;
	float wind_ang = cirrus_direction * TAU;
	vec2 wind_u = vec2( sin( wind_ang ), -cos( wind_ang ) );
	float sun_alt_deg = degrees( asin( clamp( sun_dir.y, -1.0, 1.0 ) ) );
	vec3 ldir = normalize( vec3( sun_dir.x, max( sun_dir.y, 0.03 ), sun_dir.z ) );
	float forward = pow( max( 0.0, 1.0 - sun_dist ), 3.0 );
	float eh2 = max( dot( eye.xz, eye.xz ), 1.0e-6 );
	vec2 toward = -eye.xz / sqrt( eh2 );
	// The nearest tower slice, then what is in front of it.
	float t_hit = 1.0e9;
	vec4 stem = vec4( 0.0 );
	for( int i = 0; i < 8; i++ )
	{
		if( i >= cloud_cell_count )
			break;
		vec2 c;
		vec2 ca;
		vec4 hv;
		vec4 rv;
		if( !cl_cell( i, ro, wind_u, c, ca, hv, rv ) )
			continue;
		float t0;
		float t1;
		if( !cl_body_span( ro, eye, c, hv, rv, CL_TW_PAD, t0, t1 ) )
			continue;
		// Where the ray passes nearest the tower's axis ( not held inside the bounds: the
		// slice's top is the shape's own, not the cylinder's lid ).
		float ta = dot( c - ro.xz, eye.xz ) / eh2;
		if( ta <= 0.0 || ta >= t_hit )
			continue;
		vec3 noff = cl_cell_noff( i );
		vec3 p = ro + eye * ta;
		float f = cl_stem_field( p, c, hv, rv, noff, 1.0 );
		float a = smoothstep( 0.0, 0.17, f );
		// Under an anvil the tower's top goes into the ice: it fades into the sheet.
		if( rv.y > 0.2 )
			a *= 1.0 - smoothstep( hv.z + 0.25 * CL_ANVIL_DEPTH_KM, hv.z + 0.85 * CL_ANVIL_DEPTH_KM, p.y );
		if( a < 0.004 )
			continue;
		// A painted light: the side of the tower that faces the sun is lit, the base is dark,
		// and each billow has a bright and a dull side.
		vec2 lat = ( p.xz - c ) / max( rv.x, 0.05 );
		float latl = min( length( lat ), 1.0 );
		float bulge = sqrt( 1.0 - latl * latl );
		vec3 nrm = normalize( vec3( lat.x + toward.x * bulge, 0.5, lat.y + toward.y * bulge ) );
		float cell_top = max( hv.y, rv.y > 0.2 ? hv.z + CL_ANVIL_DEPTH_KM : hv.y );
		float hg = clamp( ( p.y - hv.x ) / max( cell_top - hv.x, 0.1 ), 0.0, 1.0 );
		vec3 q = vec3( p.x - c.x, p.y - hv.x, p.z - c.y ) + noff;
		float nf = 1.0 / clamp( rv.x * CL_TW_TILE_R, CL_TW_TILE_MIN, CL_TW_TILE_MAX );
		float bump = textureLod( cloud_noise3d, ( q + ldir * 0.5 ) * nf, 0.0 ).g
			- textureLod( cloud_noise3d, q * nf, 0.0 ).g;
		float direct = clamp( dot( nrm, ldir ) * 0.6 + 0.4 - bump * 1.8, 0.0, 1.0 );
		direct *= mix( 0.35, 1.0, smoothstep( 0.0, 0.4, hg ) );
		vec4 sun = cl_tw_sun( max( p.y - hv.w, 0.0 ), sun_alt_deg );
		float open = clamp( 0.75 - bump * 2.0, 0.0, 1.0 );
		stem = vec4( cl_tw_colour( sun, direct, hg, 0.0, open, forward * ( 1.0 - smoothstep( 0.0, 0.5, f ) ) ), a );
		t_hit = ta;
	}
	// What stands in front of that slice, and what stands behind it.
	vec3 acc = vec3( 0.0 );
	float trans = 1.0;
	vec3 acc_b = vec3( 0.0 );
	float trans_b = 1.0;
	for( int i = 0; i < 8; i++ )
	{
		if( i >= cloud_cell_count )
			break;
		vec2 c;
		vec2 ca;
		vec4 hv;
		vec4 rv;
		if( !cl_cell( i, ro, wind_u, c, ca, hv, rv ) )
			continue;
		vec3 noff = cl_cell_noff( i );
		// Rain: the chord through the shaft and one sample at its middle.
		float t0;
		float t1;
		if( int( rv.w + 0.5 ) == CL_GENUS_CB && rv.z > 0.5
				&& cl_cyl( ro, eye, c, rv.x * CL_TW_SHAFT_R, hv.w, hv.x, t0, t1 ) )
		{
			float od = cl_rain_density( ro + eye * ( 0.5 * ( t0 + t1 ) ), c, hv, rv, noff ) * ( t1 - t0 );
			float a = 1.0 - exp( -od * CL_TW_SIGMA_RAIN );
			vec4 sun = cl_tw_sun( 0.5, sun_alt_deg );
			vec3 col = clouds_bottom_color * mix( 0.3, 0.5, sun.a );
			if( t0 < t_hit )
			{
				acc += col * ( a * trans );
				trans *= 1.0 - a;
			}
			else
			{
				acc_b += col * ( a * trans_b );
				trans_b *= 1.0 - a;
			}
		}
		// The anvil: one sheet near its top, as thick as the lens is there.
		if( rv.y > 0.2 && eye.y > 0.004 )
		{
			float y = hv.z + CL_ANVIL_DEPTH_KM * 0.85;
			float t = ( y - ro.y ) / eye.y;
			if( t > 0.0 )
			{
				vec3 p = ro + eye * t;
				vec2 d = p.xz - ca;
				if( dot( d, d ) < rv.y * rv.y * 2.1 )
				{
					float av = cl_anvil_density( p, c, ca, hv, rv, noff );
					float u = length( d ) / rv.y;
					float thick = CL_ANVIL_DEPTH_KM * ( 1.0 - 0.88 * smoothstep( 0.08, 1.0, u ) );
					float a = 1.0 - exp( -av * CL_TW_SIGMA * CL_TW_ICE * thick / max( eye.y, 0.1 ) );
					if( a > 0.004 )
					{
						float direct = cl_anvil_direct( av, thick * 0.6, ldir, sun_alt_deg );
						float hg = clamp( ( y - hv.x ) / max( y + 0.4 - hv.x, 0.1 ), 0.0, 1.0 );
						vec4 sun = cl_tw_sun( max( y - hv.w, 0.0 ), sun_alt_deg );
						vec3 col = cl_tw_colour( sun, direct, hg, 1.0, 1.0 - av, forward * ( 1.0 - av ) );
						if( t < t_hit )
						{
							acc += col * ( a * trans );
							trans *= 1.0 - a;
						}
						else
						{
							acc_b += col * ( a * trans_b );
							trans_b *= 1.0 - a;
						}
					}
				}
			}
		}
	}
	acc += stem.rgb * ( stem.a * trans );
	trans *= 1.0 - stem.a;
	acc += acc_b * trans;
	trans *= trans_b;
	float alpha = 1.0 - trans;
	if( alpha < 0.004 )
		return vec4( 0.0 );
	return vec4( acc / alpha, alpha );
}

// A tower's raw ( colour, alpha ) taken through night, storm and haze, as a layer is.
// th = cl_tower_entry's ( distance, height ), km; airlight = the sky behind, without glare.
vec4 cl_tower_finish( vec4 tw, vec2 th, float mu, vec3 sun_dir, vec3 sky_color, vec3 airlight, float night_amount )
{
	if( tw.a < 0.004 )
		return vec4( 0.0 );
	float dist = th.x > 0.0 ? th.x : 12.0;
	float h = th.x > 0.0 ? th.y : 3.0;
	vec3 body = tw.rgb;
	float sun_alt_deg = degrees( asin( clamp( sun_dir.y, -1.0, 1.0 ) ) );
	// A tall cloud keeps the sun after the ground has lost it.
	float sunlit = smoothstep( 0.0, 3.0, sun_alt_deg + cl_sunlit_depression_deg( h + 3.0 ) );
	float after_sunset = 1.0 - smoothstep( 0.0, 0.1, sun_dir.y );
	body = mix( body, sky_color, clamp( night_amount, 0.0, 0.98 ) * ( 1.0 - 0.8 * sunlit * after_sunset ) );
	body = mix( body, storm_cloud_color, clouds_weight * 0.25 );
	float haze = 1.0 - exp( -dist / ( 70.0 + 14.0 * h ) );
	haze = max( haze * 0.9, hazard_haze * 0.7 );
	body = mix( body, airlight, haze );
	float low_fade = smoothstep( 0.0, 0.014, mu - horizon_height );
	return vec4( body, tw.a * low_fade );
}

// What one TYPE of cloud looks like in this pixel.
struct ClLook
{
	vec3 shape;      // ( share hidden, core, sunlit share ), as the recipes return it
	float opacity;
	float grey;      // how dark a thick underside gets, as a share of white
	float ice;       // 1 = thin ice cloud, lit all the way through
	float cells;     // 1 = separate clouds, each as thick as the layer
	float low;       // 1 = takes the storm darkening
	float thin;      // share of the layer's depth that shades its underside
	float smudge;    // 1 = altostratus: the sun is a wide smudge through it
	float ring;      // 1 = cirrostratus: carries the halo
};

// wv = cl_wave for this type and spot (CL_NO_WAVE unless its organisation is waves).
ClLook cl_look( int genus, int org, float cover, float towers, vec4 wv, vec2 rel_km, vec2 base_km, vec2 wind_u,
		vec3 eye, float mu, float cam_h, float h_base, float thick, float foot )
{
	vec2 p = base_km + rel_km;
	vec3 shape = vec3( 0.0 );
	float grey = 0.7;
	float ice = 0.0;
	float cells = 0.0;
	float low = 0.0;
	float thin = 1.0;
	float smudge = 0.0;
	float ring = 0.0;
	if( genus == CL_GENUS_CU || genus == CL_GENUS_TCU || genus == CL_GENUS_CB )
	{
		float heavy = cl_heavy( genus, org, cover, towers );
		float field_cover = genus == CL_GENUS_CU ? cover : cover * cl_tower_field( cover, towers );
		float lift = min( thick * 0.5, mix( 0.35, 1.2, heavy ) );
		float dist_up = cl_shell_t( mu, cam_h, h_base + lift );
		shape = cl_cumulus( p, base_km + eye.xz * dist_up, field_cover, foot, heavy );
		grey = mix( 0.76, 0.46, heavy );
		cells = 1.0;
		low = 1.0;
	}
	else if( genus == CL_GENUS_SC )
	{
		float across = org == CL_ORG_ROLLS ? 0.4 : ( org == CL_ORG_SHEET ? 0.65 : 0.8 );
		shape = cl_stratocumulus( p, cl_aniso( rel_km, base_km, wind_u, across ), cover, foot,
			org == CL_ORG_SHEET ? 1.0 : 0.3, wv );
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
			mix( 0.2, 0.3, lumpy ), lumpy, wv );
		grey = 0.82;
		cells = 1.0;
		thin = 0.4;
	}
	else if( genus == CL_GENUS_CC )
	{
		shape = cl_cellular( p, cl_aniso( rel_km, base_km, wind_u, 0.4 ), cover, foot, 0.09, 0.0, wv );
		ice = 1.0;
	}
	else if( genus == CL_GENUS_AS )
	{
		shape = cl_veil_sheet( p, p, cover, foot, 0.0, wv );
		grey = 0.66;
		smudge = 1.0;
	}
	else if( genus == CL_GENUS_CS )
	{
		shape = cl_veil_sheet( p, cl_aniso( rel_km, base_km, wind_u, 3.0 ), cover, foot, 1.0, wv );
		ice = 1.0;
		ring = 1.0;
	}
	else
	{
		// Ci, and any genus this file does not know.
		shape = cl_cirrus( rel_km, base_km, wind_u, cover, foot );
		ice = 1.0;
	}
	shape.x = clamp( shape.x, 0.0, 1.0 ) * cl_faint( cover );
	return ClLook( shape, cl_opacity( genus ), grey, ice, cells, low, thin, smudge, ring );
}

// Two types of one layer in one pixel: what each hides adds up, and the cloud's character is
// that of whichever of them is there. `m` is the morph, for a pixel that holds neither.
ClLook cl_look_mix( ClLook a, ClLook b, float m )
{
	float wa = a.shape.x * a.opacity;
	float wb = b.shape.x * b.opacity;
	float t = wa + wb > 0.0005 ? wb / ( wa + wb ) : m;
	return ClLook( vec3( 1.0 - ( 1.0 - wa ) * ( 1.0 - wb ), mix( a.shape.yz, b.shape.yz, t ) ), 1.0,
		mix( a.grey, b.grey, t ), mix( a.ice, b.ice, t ), mix( a.cells, b.cells, t ), mix( a.low, b.low, t ),
		mix( a.thin, b.thin, t ), mix( a.smudge, b.smudge, t ), mix( a.ring, b.ring, m ) );
}

// The drift of an etage since the last push of cloud_layer_drift_m, metres (Main, every frame).
vec2 cl_ahead_m( int etage )
{
	return etage == 0 ? cloud_ahead_lm.xy : ( etage == 1 ? cloud_ahead_lm.zw : cloud_ahead_h );
}

// The 22 degree ring at `ang_deg` from the sun or moon: a sharp reddish inner edge, a soft
// bluish-white fade outward, ~1.5 deg wide.
vec3 cl_halo_ring( float ang_deg )
{
	float off = ang_deg - CL_HALO_DEG;
	if( off < -1.0 || off > 7.0 )
		return vec3( 0.0 );
	float ring = smoothstep( -0.9, 0.3, off ) * exp( -max( off, 0.0 ) / 2.0 );
	return mix( vec3( 1.0, 0.70, 0.52 ), vec3( 0.90, 0.95, 1.0 ), smoothstep( -0.4, 0.9, off ) ) * ring;
}

// How much of a ring shows with the sun or moon this high ( sine of its altitude ): nothing
// under 8 degrees, all of it from 35. A low one shines through a long way of uneven cloud and
// haze, which washes the ring out.
float cl_halo_up( float sin_alt )
{
	return smoothstep( 0.139, 0.574, sin_alt );
}

// The deck over `col` (the sky with sun, moon, stars and aurora already in it), for a view ray
// `eye` from a camera at world `cam_pos`. The other arguments are sky()'s shared values: the
// sun's direction, the sky gradient colour, the warm sun tint, the reddening ramp, the sunset
// and night amounts, the bearing toward the sun, and the chord distance to the sun. `moon` is
// the moon's direction and how bright it is ( 0 = not up, or less than about half lit ).

// ---- A low sun: light from below (F-047) -------------------------------------------------------
// At sunrise and sunset the sun's light comes along the ground and strikes the clouds' undersides.
// Real skies then have three things a flat tint has not: a bright orange to crimson side on every
// lump that faces the sun, undersides in shadow that are a dark slate blue, and whole stretches of
// deck in one or the other, because other cloud and land far away stand in the light.

// cubic_lerp and its slope in t, in one go.
vec2 cl_cubic_slope( vec4 v, float t )
{
	float p = v.w - v.z - ( v.x - v.y );
	float q = v.x - v.y - p;
	float m = v.z - v.x;
	return vec2( ( ( p * t + q ) * t + m ) * t + v.y, ( 3.0 * p * t + 2.0 * q ) * t + m );
}

// How fast single_value_cubic changes along `dir` at p, and its value: ( value, slope ). One
// evaluation where two taps of the noise would be two.
vec2 cl_n_slope( int seed, vec2 p, vec2 dir )
{
	vec2 c = floor( p );
	vec2 f = p - c;
	int x1 = int( c.x ) * PRIME_X;
	int x0 = x1 - PRIME_X;
	int x2 = x1 + PRIME_X;
	int x3 = x1 + ( PRIME_X << 1 );
	int y1 = int( c.y ) * PRIME_Y;
	int y0 = y1 - PRIME_Y;
	int y2 = y1 + PRIME_Y;
	int y3 = y1 + ( PRIME_Y << 1 );
	// Written out: a loop that indexes a vector is slow on some GPUs.
	vec2 r0 = cl_cubic_slope( vec4( val_coord( seed, x0, y0 ), val_coord( seed, x1, y0 ), val_coord( seed, x2, y0 ), val_coord( seed, x3, y0 ) ), f.x );
	vec2 r1 = cl_cubic_slope( vec4( val_coord( seed, x0, y1 ), val_coord( seed, x1, y1 ), val_coord( seed, x2, y1 ), val_coord( seed, x3, y1 ) ), f.x );
	vec2 r2 = cl_cubic_slope( vec4( val_coord( seed, x0, y2 ), val_coord( seed, x1, y2 ), val_coord( seed, x2, y2 ), val_coord( seed, x3, y2 ) ), f.x );
	vec2 r3 = cl_cubic_slope( vec4( val_coord( seed, x0, y3 ), val_coord( seed, x1, y3 ), val_coord( seed, x2, y3 ), val_coord( seed, x3, y3 ) ), f.x );
	vec4 val = vec4( r0.x, r1.x, r2.x, r3.x );
	vec4 slope = vec4( r0.y, r1.y, r2.y, r3.y );
	vec2 v = cl_cubic_slope( val, f.y );
	return vec2( v.x, cl_cubic_slope( slope, f.y ).x * dir.x + v.y * dir.y ) / 2.25;
}

// The share of an underside that faces the low sun, 0..1. A lump hangs lower where the cloud is
// thicker, so its sunward flank is where the cloud gets thinner toward the sun: the slope, along
// the sun's bearing, of the octave that makes the genus's lumps. One evaluation.
float cl_sunward( int genus, int org, float cover, float towers, vec4 wv, vec2 rel_km, vec2 base_km, vec2 wind_u,
		vec2 sun_u, float foot_km )
{
	int seed = 48;              // the sheets (St, Ns, As): a shallow swell
	float fq = 0.8;
	float across = 1.0;
	float bulge = 0.35;
	vec2 shift = vec2( 0.0 );
	if( genus == CL_GENUS_AC || genus == CL_GENUS_CC )
	{
		seed = 42;
		fq = genus == CL_GENUS_CC ? 5.56 : ( org == CL_ORG_TOWERS ? 1.67 : 2.5 );
		across = genus == CL_GENUS_CC ? 0.4 : ( ( org == CL_ORG_ROLLS || org == CL_ORG_STREAKS ) ? 0.45 : 1.0 );
		bulge = 1.0;
	}
	else if( genus == CL_GENUS_SC )
	{
		seed = 23;
		fq = 1.8;
		across = org == CL_ORG_ROLLS ? 0.4 : ( org == CL_ORG_SHEET ? 0.65 : 0.8 );
		shift = vec2( 5.3, 2.9 ) + cl_evo( vec2( 0.8, 0.6 ) ) * 1.8;
		bulge = 0.5;
	}
	else if( genus == CL_GENUS_CU || genus == CL_GENUS_TCU || genus == CL_GENUS_CB )
	{
		seed = 12;
		fq = mix( 1.3, 0.7, cl_heavy( genus, org, cover, towers ) ) * 2.4;
		shift = vec2( 13.1, -7.7 ) + cl_evo( vec2( 0.8, 0.6 ) ) * fq;
		bulge = 0.7;
	}
	// A wave is lit like a lump: on the flank that faces the sun.
	float wave_face = 0.5;
	if( wv.z > 0.0 )
	{
		float g = dot( wind_u, sun_u );
		// The fronts bend, so even a sun along them finds some flank.
		g = ( g < 0.0 ? -1.0 : 1.0 ) * max( abs( g ), 0.45 );
		wave_face = clamp( 0.5 - 0.62 * g * wv.y - 0.12 * wv.x, 0.0, 1.0 );
	}
	float keep = cl_keep( foot_km, 1.0 / fq );
	if( keep <= 0.001 )
		return mix( 0.5, wave_face, wv.z );
	vec2 n = cl_n_slope( seed, cl_aniso( rel_km, base_km, wind_u, across ) * fq + shift, cl_aniso( sun_u, vec2( 0.0 ), wind_u, across ) );
	// The billow fold, its crease rounded off.
	float d = -n.y * n.x / sqrt( n.x * n.x + 0.012 ) * ( 4.5 * bulge * keep );
	return mix( clamp( 0.5 + 0.62 * d / ( 1.0 + abs( d ) ), 0.0, 1.0 ), wave_face, 0.75 * wv.z );
}

// The convective towers of this pixel ( tower_raw, from cl_towers_traced or cl_towers_flat,
// alpha 0 = none ) go in between the layers: tower_th is ( distance, height ) of where the ray
// meets the cell, and every layer whose base is below that height is in front of it.
vec3 clouds_layered( vec3 col, vec3 eye, vec3 cam_pos, vec3 sun_dir, vec3 sky_color, vec3 sun_warm,
		float sun_redden, float sunset_amount, float night_amount, float toward_sun, float sun_dist,
		vec4 tower_raw, vec2 tower_th, vec4 moon )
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
		float oj = mix( cl_opacity( int( cloud_layers_a[j].x + 0.5 ) ), cl_opacity( int( cloud_layers_b[j].z + 0.5 ) % 16 ), cloud_layers_b[j].w );
		lit_slot[j - 1] = lit_slot[j] * ( 1.0 - cj * oj * 0.6 );
	}
	// A low sun: where it stands over the ground, and how much the low-sun light rules (0 by day).
	vec2 sun_u = sun_dir.xz / max( length( sun_dir.xz ), 0.001 );
	float dusk = 1.0 - smoothstep( 5.0, 12.0, sun_alt_deg );
	float from_below = 1.0 - smoothstep( 0.0, 5.0, sun_alt_deg );
	// How far the view is turned toward the sun, without toward_sun's jump at the zenith.
	float sun_side = dot( eye.xz, sun_u ) * 0.5 + 0.5;
	float sky_lum = dot( sky_color, vec3( 0.299, 0.587, 0.114 ) );
	float open_below = 1.0;     // the sky share left open by the layers under this one
	vec3 halo = vec3( 0.0 );
	vec3 acc = vec3( 0.0 );     // the cloud light gathered so far
	float seen = 1.0;           // how much of what lies behind still shows
	vec4 tower = cl_tower_finish( tower_raw, tower_th, mu, sun_dir, sky_color, airlight, night_amount );
	bool tower_due = tower.a > 0.003;
	float tower_h = tower_th.x > 0.0 ? tower_th.y : 3.0;
	// From the lowest layer up, so that a pixel a low deck has closed skips the layers above
	// it (the same picture as drawing from the top down: "over" is associative).
	for( int slot = 0; slot < 3; slot++ )
	{
		float lit_above = lit_slot[slot];
		vec4 la = cloud_layers_a[slot];
		float cover = clamp( la.w, 0.0, 1.0 );
		if( cover < 0.003 )
			continue;
		vec4 lb = cloud_layers_b[slot];
		int genus = int( la.x + 0.5 );
		int org = int( lb.x + 0.5 );
		float h_base = ( la.y - cloud_ground_y ) * 0.001;
		if( tower_due && h_base >= tower_h )
		{
			// Every layer from here up is behind the tower.
			acc += tower.rgb * ( tower.a * seen );
			seen *= 1.0 - tower.a;
			tower_due = false;
			if( seen < 0.025 )
				break;
		}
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
		vec2 base_km = cam_km - ( cloud_layer_drift_m[etage] + cl_ahead_m( etage ) ) * CL_DRIFT_KM;
		vec2 rel_km = eye.xz * dist;

		int zb = int( lb.z + 0.5 );
		float morph = clamp( lb.w, 0.0, 1.0 );
		vec2 cv = vec2( cover, 0.0 );
		if( morph > 0.003 )
			cv = cl_morph_covers( cover, morph );
		vec4 wv = CL_NO_WAVE;
		vec4 wv_b = CL_NO_WAVE;
		if( org == CL_ORG_WAVES )
			wv = cl_wave( cam_km + rel_km, base_km + rel_km, wind_u, cl_wave_len( genus ), foot, cloud_wave_tune );
		if( morph > 0.003 && zb / 16 == CL_ORG_WAVES )
			wv_b = cl_wave( cam_km + rel_km, base_km + rel_km, wind_u, cl_wave_len( zb % 16 ), foot, cloud_wave_tune );
		ClLook k = cl_look( genus, org, cv.x, lb.y, wv, rel_km, base_km, wind_u, eye, mu, cam_h, h_base, thick, foot );
		if( morph > 0.003 )
			k = cl_look_mix( k, cl_look( zb % 16, zb / 16, cv.y, lb.y, wv_b, rel_km, base_km, wind_u, eye, mu, cam_h, h_base, thick, foot ), morph );
		vec3 shape = k.shape;
		float opacity = k.opacity;
		float grey = k.grey;
		float ice = k.ice;
		float cells = k.cells;
		float low = k.low;
		float thin = k.thin;

		// ---- Light --------------------------------------------------------------------------
		// The sun's altitude over THIS layer's own horizon: a high cloud is still lit after
		// the ground's sunset, and the low deck goes grey first.
		// Cloud further toward the sun still has it when cloud overhead has lost it (a degree
		// every 111 km), so the light leaves the sky from the far side.
		float alt_c = sun_alt_deg + cl_sunlit_depression_deg( h_base ) + dot( rel_km, sun_u ) / 111.2;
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
		if( dusk > 0.0 )
		{
			// The shaded underside: a dark slate blue against the sky it hangs in.
			vec3 slate = sky_lum * mix( vec3( 0.34, 0.39, 0.52 ), vec3( 0.14, 0.17, 0.255 ), clamp( shape.y * 0.7 + dark * 0.5, 0.0, 1.0 ) );
			slate += cl_low_sun_color( alt_c ) * ( 0.04 * sun_side * sunlit );
			float lit_low = smoothstep( 0.0, 0.9, alt_c );
			if( lit_low > 0.0 && shape.x * opacity * seen > 0.03 )
			{
				// Stretches of light and shadow, drawn out along the light.
				vec2 pw = base_km + rel_km;
				vec2 pl = vec2( dot( pw, sun_u ) * 0.035, dot( pw, vec2( -sun_u.y, sun_u.x ) ) * 0.16 );
				float open = open_below * mix( 1.0, 0.45, smoothstep( 0.8, 1.0, cover ) );
				float z = cl_broad( 49, pl );
				// Thick cloud hangs in the shadow of its neighbours first; thin cloud glows.
				float reach = smoothstep( -0.55, 0.8, z + 2.0 * ( open - 0.55 ) + 1.5 * ( 0.45 - shape.y ) * ( 1.0 - ice ) );
				// What faces the sun: the sunward flank of each lump from below, the side and
				// top while it still stands over them.
				float face = 1.0;
				if( ice < 0.5 && reach > 0.01 )
				{
					// Lump by lump from cloud detail 2 up; at detail 1 the bands alone.
					face = 0.55;
					if( cloud_detail >= 2 )
						face = cl_sunward( genus, org, cv.x, lb.y, wv, rel_km, base_km, wind_u, sun_u, foot );
					if( cloud_detail >= 2 && morph > 0.003 )
						face = mix( face, cl_sunward( zb % 16, zb / 16, cv.y, lb.y, wv_b, rel_km, base_km, wind_u, sun_u, foot ), morph );
					float edge_lit = clamp( sunny + 0.35 * ( 1.0 - shape.y ), 0.0, 1.0 );
					face = mix( edge_lit, max( face, edge_lit * 0.5 ), from_below );
				}
				vec3 low_sun = cl_low_sun_color( alt_c );
				low_sun = mix( mix( low_sun, vec3( 0.92, 0.42, 0.40 ), 0.5 ) * 0.95, low_sun * 1.95, smoothstep( 0.2, 0.85, sun_side ) );
				lit_low *= face * reach * mix( lit_above, 1.0, from_below );
				slate = mix( slate, low_sun, clamp( lit_low, 0.0, 1.0 ) );
			}
			body = mix( body, slate, dusk );
		}
		open_below *= 1.0 - cover * opacity * 0.8;
		// Thin cloud in front of the sun whitens; a thin edge near it gets a warm lining.
		body = mix( body, sun_col, forward * direct * ( 1.0 - 0.7 * shape.y * ( 1.0 - ice ) ) * mix( 1.0, 0.1, dark * ( 1.0 - ice ) ) );
		body += sun_warm * lining * ( 1.0 - shape.y ) * shape.x * ( 0.6 + sun_redden * 1.4 ) * direct;
		// The sun through altostratus: a wide smudge round the dimmed disc.
		if( k.smudge > 0.0 )
			body += sun_col * exp( -sun_ang_deg * sun_ang_deg / 64.0 ) * 0.55 * direct * k.smudge;
		// Night: the cloud takes the sky's colour, as today, less so while the sun still
		// reaches the layer.
		// In twilight a cloud the sun has left is darker than the sky behind it.
		float gone = mix( 1.0, mix( 0.5, 1.0, smoothstep( 0.85, 1.0, night_amount ) ), dusk * ( 1.0 - ice ) );
		body = mix( body, sky_color * gone, clamp( night_amount, 0.0, 0.98 ) * ( 1.0 - 0.8 * sunlit * after_sunset ) );
		// Storm: today's blue-grey tint and darker middles, on the low decks.
		body = mix( body, storm_cloud_color, clouds_weight * 0.82 * low );
		body *= 1.0 - clouds_weight * 0.35 * shape.y * low;
		// Aerial perspective: distant cloud blends into the sky behind it (greyer under a
		// closed deck), and smoke or dust takes it sooner.
		float haze = 1.0 - exp( -dist / ( 70.0 + 14.0 * h_base ) );
		haze = max( haze * 0.9, hazard_haze * 0.7 );
		// Under a deck the air between is lit by the deck: grey-white, not the blue behind it.
		vec3 far_col = mix( airlight, mix( vec3( air_lum ), shade_col, 0.7 ), smoothstep( 0.3, 0.9, cover ) );
		// ...and that air has ONE colour, the weather's airlight, which the horizon band and
		// the distance fog also take: far cloud, the horizon and far ground meet in it.
		far_col = mix( far_col, mix( weather_air_color, sky_color, clamp( night_amount, 0.0, 1.0 ) * 0.9 ), weather_air );
		body = mix( body, far_col, haze );

		float alpha = clamp( shape.x, 0.0, 1.0 ) * opacity * below_it * low_fade;
		acc += body * ( alpha * seen );

		// ---- The 22 degree halo: a high ice sheet only ---------------------------------------
		if( k.ring > 0.0 && cloud_halo > 0.01 )
		{
			// Round the sun by day, round a bright moon by night.
			vec3 rings = cl_halo_ring( sun_ang_deg ) * ( 0.18 * cl_halo_up( sun_dir.y ) * ( 1.0 - night_amount ) );
			if( moon.w > 0.0 )
				rings += cl_halo_ring( degrees( 2.0 * asin( clamp( distance( eye, moon.xyz ) * 0.5, 0.0, 1.0 ) ) ) )
					* ( 0.035 * cl_halo_up( moon.y ) * moon.w * night_amount );
			float sheet_thin = 1.0 - smoothstep( 2.0, 5.0, thick );
			float veil = 0.35 + 0.65 * clamp( shape.x, 0.0, 1.0 );
			// The layers below hide it; its own veil does not.
			halo += rings * ( k.ring * cloud_halo * sheet_thin * veil * lit_above * below_it * low_fade * seen );
		}
		seen *= 1.0 - alpha;
		if( seen < 0.025 )
			break;
	}
	if( tower_due )
	{
		acc += tower.rgb * ( tower.a * seen );
		seen *= 1.0 - tower.a;
	}
	return col * seen + acc + halo;
}
