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

// ---- Convective towers (F-042 Phase 4, reshaped by F-047's storm pass) ----------------------
// A convective cell is a cluster of TURRETS: a main updraught and up to three shorter ones on one
// flank, each a column that swells into a domed head, joined smoothly and leaning downwind with
// height. Where they stand, how wide and how tall they are comes from the cell's own seed, so no
// two cells are the same cloud; each flank turret rises at its own time, so a storm builds by
// pushing up one head after another. The billows of cloud_noise3d push the surface in and out.
// A cumulonimbus flares out under the tropopause into its anvil: a lens of ice, thick over the
// tower, drawn out downwind into fibres, with the top of the updraught pushing a dome through it.
// An old cell is eaten away from its base up and leaves the anvil, which thins last.
// Every cell also has its own BUILD from its seed ( ClCell.shp, .anv ): a broad pile or a straighter column,
// coarse or fine billows, and its own anvil. A thunderstorm's flank turrets stand on its UPWIND side, and its
// anvil is a plume blown off the tower's head: near the tower upwind and beside it, far and fanned downwind
// ( cl_anvil_l ). A round cap on a thin stalk reads as a mushroom cloud; do not go back to one.
// The traced surface stands CL_TW_FUZZ outside the shape and its opacity is the cloud the ray crosses behind
// it, so the outline is see-through haze and not an edge.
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
// The anvil's bounding cylinder sits downwind of its tower by this share of its radius.
const float CL_TW_ANVIL_SHIFT = 0.45;
const float CL_TW_ANVIL_REACH = 1.25;
// The anvil's own reach, as shares of its radius: upwind, downwind, and across at its far end.
const float CL_ANVIL_UP = 0.62;
const float CL_ANVIL_DOWN = 1.45;
const float CL_ANVIL_ACROSS = 0.78;
// The rain shaft's radius, as a share of the tower's.
const float CL_TW_SHAFT_R = 0.7;
// Cells further than this are not drawn.
const float CL_TW_FAR_KM = 120.0;
// The billows' noise tile is this many tower radii across (5 lumps a tile), kept between
// CL_TW_TILE_MIN and _MAX km.
const float CL_TW_TILE_R = 2.9;
const float CL_TW_TILE_MIN = 2.6;
const float CL_TW_TILE_MAX = 8.0;
// The drawn radius of a tower as a share of its cell's: a towering cumulus is taller than wide.
const float CL_TW_R_TCU = 0.75;
const float CL_TW_R_CB = 0.85;
// The main turret's radius as a share of that, and how far the whole cluster can reach (with
// its billows, without its lean).
const float CL_TW_MAIN = 0.72;
const float CL_TW_PAD = 2.05;
// A cloud has no skin: the traced surface stands this far outside the shape (in main-turret radii), and what
// lies between is thin cloud, see-through where the ray only grazes it.
const float CL_TW_FUZZ = 0.12;
// How deep the big lobes cut into a tower, as a share of the cell's radius.
const float CL_TW_LOBE = 0.22;
// Extinction per km of cloud for the view ray, the light ray and rain.
const float CL_TW_SIGMA = 7.0;
const float CL_TW_SIGMA_L = 1.3;
// An anvil is ice: this share of a water cloud's extinction.
const float CL_TW_ICE = 0.3;
const float CL_TW_SIGMA_RAIN = 0.16;

struct ClCell
{
	vec2 c;       // the tower's axis at its base ( x, z )
	vec2 ca;      // the middle of the anvil's bounds
	vec4 hv;      // ( base y, top y, anvil base y, ground y ), lowered by the Earth's curve
	vec4 rv;      // ( radius, anvil radius, maturity, genus )
	vec3 noff;    // where in the noise volume its billows are
	mat4 tt;      // a turret a column: ( x, z from the axis, radius, height as a share of the tower's )
	vec2 lean;    // how far downwind its top stands from its base
	vec2 wind;    // downwind, a unit vector
	float erode;  // 0 a living tower .. 1 gone
	float thin;   // 1 a whole anvil .. 0 gone
	float nf;     // the billows' noise frequency, per km
	vec4 shp;     // its own build: ( foot width, waist width, how rough its billows are, how far it flares into the anvil )
	vec4 anv;     // its own anvil: ( reach upwind and beside the tower km, reach across far downwind as a share of its radius, lobes round the rim, their phase )
};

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

// One of a cell's own random numbers, 0..1, from its seed (16 bits).
float cl_cell_u( float seed, float k )
{
	return fract( seed * ( 61.7 + 37.31 * k ) + 0.6180340 * k );
}

// Cell i as the tower code wants it. False when the slot holds nothing to draw.
bool cl_cell( int i, vec3 ro, vec2 wind_u, out ClCell cc )
{
	vec4 a = cloud_cells_a[i];
	vec4 b = cloud_cells_b[i];
	vec4 g = cloud_cells_c[i];
	bool is_cb = int( g.x + 0.5 ) == CL_GENUS_CB;
	float seed = g.y > 0.00001 ? g.y : fract( float( i ) * 0.3819660 + 0.137 );
	cc.c = ( a.xy + cloud_ahead_cells ) * 0.001;
	cc.wind = wind_u;
	float r = b.x * 0.001 * ( is_cb ? CL_TW_R_CB : CL_TW_R_TCU );
	// An anvil base of exactly 0 means the cell has no anvil.
	float ar = abs( b.y ) > 0.001 ? b.z * 0.001 : 0.0;
	cc.ca = cc.c + wind_u * ( ar * CL_TW_ANVIL_SHIFT );
	vec2 off = cc.c - ro.xz;
	float d2 = dot( off, off );
	float drop = d2 / ( 2.0 * CL_EARTH_R_KM );
	cc.hv = vec4( a.z * 0.001 - drop, a.w * 0.001 - drop, b.y * 0.001 - drop, cloud_ground_y * 0.001 - drop );
	// A tall storm on a narrow foot ( the tropics: 15 km high, a few km wide ) would be a stalk under a
	// plate. It is drawn as the broader pile such a storm is, and opens wider into its anvil.
	float slim = is_cb ? smoothstep( 2.0, 4.5, ( cc.hv.y - cc.hv.x ) / max( r, 0.05 ) ) : 0.0;
	r *= 1.0 + 0.7 * slim;
	cc.rv = vec4( r, ar, clamp( b.w, 0.0, 1.0 ), g.x );
	cc.erode = clamp( g.z, 0.0, 1.0 );
	cc.thin = 1.0 - clamp( g.z - 1.0, 0.0, 1.0 );
	// The billows rise slowly, so a tower boils.
	cc.noff = vec3( seed * 37.0, seed * 11.0 - cloud_evolve_km * 1.5, seed * 23.0 );
	// No two storms are built alike: a broad pile or a straighter column, coarse or fine billows, a blunt
	// or a long anvil. All from the cell's own seed.
	cc.nf = mix( 0.78, 1.3, cl_cell_u( seed, 27.0 ) ) / clamp( r * CL_TW_TILE_R, CL_TW_TILE_MIN, CL_TW_TILE_MAX );
	cc.lean = wind_u * ( r * mix( 0.15, 1.25, cl_cell_u( seed, 1.0 ) ) );
	cc.shp = vec4( mix( 1.15, 1.6, cl_cell_u( seed, 20.0 ) ), mix( 0.74, 1.02, cl_cell_u( seed, 21.0 ) ),
		mix( 0.75, 1.2, cl_cell_u( seed, 22.0 ) ), mix( 0.45, 1.0, cl_cell_u( seed, 28.0 ) ) );
	// The anvil is blown off the tower's head: upwind it stands only a little way out from the tower
	// ( a few storms, in slack air, spread nearly round ), and it fans out downwind.
	float round_u = cl_cell_u( seed, 23.0 );
	float up_km = min( mix( r * mix( 1.7, 2.9, cl_cell_u( seed, 29.0 ) ), 0.5 * ar, round_u * round_u * round_u ), CL_ANVIL_UP * ar );
	cc.anv = vec4( max( up_km, 0.05 ), mix( 0.58, 0.95, cl_cell_u( seed, 24.0 ) ),
		2.0 + floor( cl_cell_u( seed, 26.0 ) * 3.0 ), cl_cell_u( seed, 25.0 ) * 6.28318530718 );
	if( d2 > CL_TW_FAR_KM * CL_TW_FAR_KM )
		return false;
	// The turrets. The flank ones stand in a rough line on one side, lower the further out, and
	// each comes up at its own time of the cell's growth (g.w).
	float grow = clamp( g.w, 0.0, 1.0 );
	cc.shp.w = mix( cc.shp.w, max( cc.shp.w, 1.25 ), slim );
	float main_r = r * CL_TW_MAIN * mix( 0.78, 1.2, cl_cell_u( seed, 2.0 ) );
	cc.tt[0] = vec4( 0.0, 0.0, main_r, 1.0 );
	// A thunderstorm feeds from its upwind flank: the younger turrets stand there in a rough line, each
	// lower than the last, so the storm is a stepped pile and not one column. A towering cumulus has
	// them on any side.
	float ang = is_cb ? atan( -wind_u.y, -wind_u.x ) + ( cl_cell_u( seed, 3.0 ) - 0.5 ) * 1.7 : cl_cell_u( seed, 3.0 ) * 6.28318530718;
	for( int k = 1; k < 4; k++ )
	{
		float fk = float( k );
		float a_k = ang + ( cl_cell_u( seed, 3.0 + fk ) - 0.5 ) * 2.2 + ( k == 3 ? 2.4 : 0.0 );
		float d_k = r * mix( 0.4, 0.7, cl_cell_u( seed, 6.0 + fk ) );
		float w_k = r * mix( 0.32, 0.52, cl_cell_u( seed, 9.0 + fk ) );
		float h_k = mix( 0.84, 0.38, ( fk - 1.0 ) * 0.5 ) * mix( 0.62, 1.1, cl_cell_u( seed, 12.0 + fk ) );
		float up = smoothstep( 0.1 * fk, 0.5 + 0.17 * fk, grow );
		cc.tt[k] = vec4( d_k * cos( a_k ), d_k * sin( a_k ), w_k * mix( 0.5, 1.0, up ), min( h_k, 0.92 ) * mix( 0.12, 1.0, up ) );
	}
	bool stem = r > 0.02 && cc.hv.y > cc.hv.x + 0.05 && cc.erode < 0.995;
	bool anvil = ar > 0.2 && cc.thin > 0.005;
	return stem || anvil;
}

bool cl_has_stem( ClCell cc )
{
	return cc.rv.x > 0.02 && cc.hv.y > cc.hv.x + 0.05 && cc.erode < 0.995;
}

// The stretch of the ray inside the tower's own bounding cylinder ( pad = its radius over the
// cell's: CL_TW_PAD holds every billow ).
bool cl_body_span( vec3 ro, vec3 rd, ClCell cc, float pad, out float t0, out float t1 )
{
	t0 = 1.0e9;
	t1 = -1.0;
	if( !cl_has_stem( cc ) )
		return false;
	return cl_cyl( ro, rd, cc.c + cc.lean * 0.5, cc.rv.x * pad + length( cc.lean ) * 0.5, cc.hv.x, cc.hv.y, t0, t1 );
}

// Rain falls from a mature cumulonimbus, and stops as the tower goes.
float cl_rain_on( ClCell cc )
{
	return int( cc.rv.w + 0.5 ) == CL_GENUS_CB ? smoothstep( 0.5, 0.85, cc.rv.z ) * ( 1.0 - cc.erode ) : 0.0;
}

// The stretch of the ray inside the tower's bounds (and its rain shaft's).
bool cl_stem_span( vec3 ro, vec3 rd, ClCell cc, float pad, out float t0, out float t1 )
{
	bool hit = cl_body_span( ro, rd, cc, pad, t0, t1 );
	float s0;
	float s1;
	if( cl_rain_on( cc ) > 0.01 && cl_cyl( ro, rd, cc.c, cc.rv.x * CL_TW_SHAFT_R * 1.2, cc.hv.w, cc.hv.x, s0, s1 ) )
	{
		t0 = min( t0, s0 );
		t1 = max( t1, s1 );
		hit = true;
	}
	return hit;
}

// The stretch of the ray inside the anvil's slab.
bool cl_anvil_span( vec3 ro, vec3 rd, ClCell cc, out float t0, out float t1 )
{
	t0 = 1.0e9;
	t1 = -1.0;
	if( cc.rv.y <= 0.2 || cc.thin <= 0.005 )
		return false;
	return cl_cyl( ro, rd, cc.ca, cc.rv.y * CL_TW_ANVIL_REACH, cc.hv.z - 0.1, cc.hv.z + CL_ANVIL_DEPTH_KM + 0.1, t0, t1 );
}

// The stretch of the ray inside the cell's bounds: the tower, its rain and the anvil. pad =
// the tower's bounding radius over its cell's ( CL_TW_PAD holds every billow; 1 is the tower
// itself, which is what says whether a layer is in front of it ).
bool cl_cell_span( vec3 ro, vec3 rd, ClCell cc, float pad, out float t0, out float t1 )
{
	float a0;
	float a1;
	float b0;
	float b1;
	bool ha = cl_stem_span( ro, rd, cc, pad, a0, a1 );
	bool hb = cl_anvil_span( ro, rd, cc, b0, b1 );
	t0 = min( a0, b0 );
	t1 = max( a1, b1 );
	return ha || hb;
}

// A turret's radius at the share hk of its own height: a spread foot, a waist, a head swollen by
// `head` that closes in a dome from `dome` up.
float cl_turret_rp( float hk, float dome, float head, float foot, float waist )
{
	float r = mix( foot, waist, smoothstep( 0.0, 0.55, hk ) ) + head * smoothstep( 0.4, 0.75, hk );
	float t = clamp( ( hk - dome ) / ( 1.0 - dome ), 0.0, 1.0 );
	return r * sqrt( 1.0 - t * t );
}
float cl_turret_r( float hk, float dome, float head )
{
	return cl_turret_rp( hk, dome, head, 1.3, 0.84 );
}

// The cluster's shape at p without its billows: in main-turret radii, over 0 inside, about 1 on
// the main axis; -1 above its top and below its base.
float cl_stem_body( vec3 p, ClCell cc )
{
	if( cc.rv.x <= 0.02 || p.y <= cc.hv.x || p.y >= cc.hv.y )
		return -1.0;
	float hn = ( p.y - cc.hv.x ) / ( cc.hv.y - cc.hv.x );
	vec2 q = p.xz - cc.c - cc.lean * ( hn * hn );
	// The main turret. With an anvil it flares out into it, and only its dome goes on above.
	float dome = 0.7;
	float flare = 1.0;
	float head = 0.2;
	if( cc.rv.y > 0.2 )
	{
		float an = smoothstep( 0.2, 3.5, cc.rv.y );
		float h_top = ( cc.hv.z + CL_ANVIL_DEPTH_KM * 0.55 - cc.hv.x ) / ( cc.hv.y - cc.hv.x );
		dome = mix( dome, clamp( h_top, 0.5, 0.95 ), an );
		// A trumpet, not a ball: the sides keep turning outward until they are the anvil's underside.
		float up = clamp( ( p.y - cc.hv.z + 5.0 ) / 6.0, 0.0, 1.0 );
		flare += an * cc.shp.w * up * up;
		head *= 1.0 - an;
		// Over the anvil's flat top only the updraught's own dome stands.
		flare *= 1.0 - an * 0.62 * smoothstep( cc.hv.z + 0.9, cc.hv.z + CL_ANVIL_DEPTH_KM, p.y );
	}
	float d = cc.tt[0].z * flare * cl_turret_rp( hn, dome, head, cc.shp.x, cc.shp.y ) - length( q );
	// Big lobes, a good part of the tower's width across and each storm's own: bays cut into the pile,
	// never bulges out of it ( a bulge past the cell's bounds is cut off straight ), so the outline is a heap of cloud and never a straight-sided column.
	// ( No noise read: this is the shape the trace steps through. On the main turret only: cut into the
	// thin flank turrets too, they opened holes right through the pile. )
	// Only near the surface: far outside a cut changes nothing the trace needs, deep inside nothing shows.
	if( d > -0.4 * cc.rv.x && d < 0.45 * cc.rv.x )
	{
		vec3 lq = vec3( q.x, p.y - cc.hv.x, q.y ) * ( 3.4 / cc.rv.x );
		float ph = cc.anv.w;
		float lob = 0.5 * ( sin( lq.x + ph ) * cos( lq.y * 0.8 + 2.0 * ph ) + sin( lq.z * 1.13 + 3.0 * ph ) * cos( lq.y * 0.8 + ph + 1.9 ) );
		d += cc.rv.x * CL_TW_LOBE * min( lob - 0.25, 0.0 ) * 1.3 * smoothstep( 0.03, 0.25, hn );
	}
	float soft = cc.rv.x * 0.11;
	for( int k = 1; k < 4; k++ )
	{
		vec4 t = cc.tt[k];
		float hk = hn / max( t.w, 0.02 );
		if( hk >= 1.0 )
			continue;
		// The flank turrets lean in toward the main one as they rise.
		float dk = t.z * cl_turret_rp( hk, 0.66, 0.2, min( cc.shp.x, 1.3 ), 0.84 ) - length( q - t.xy * ( 1.0 - 0.22 * hk ) );
		// A smooth union: the creases between turrets are valleys, not cuts.
		float m = clamp( 0.5 + 0.5 * ( dk - d ) / soft, 0.0, 1.0 );
		d = mix( d, dk, m ) + soft * m * ( 1.0 - m );
	}
	return d / max( cc.tt[0].z, 0.02 );
}

// The tower's shape at p as a signed field, billows and all: over 0 inside, under 0 outside.
// `fine` 1 adds the small heads on the big ones.
float cl_stem_field( vec3 p, ClCell cc, float fine )
{
	float s = cl_stem_body( p, cc );
	if( s <= -1.0 && ( p.y <= cc.hv.x || p.y >= cc.hv.y ) )
		return -1.0;
	// Well outside the cluster the billows add nothing ( `rough` below is 0 ) and everything else only
	// takes away: no noise is read, which is most of what a ray that misses the tower costs.
	if( s < -0.55 )
		return s;
	float hn = ( p.y - cc.hv.x ) / ( cc.hv.y - cc.hv.x );
	vec3 q = vec3( p.x - cc.c.x, p.y - cc.hv.x, p.z - cc.c.y ) + cc.noff;
	vec2 nz = textureLod( cloud_noise3d, q * cc.nf, 0.0 ).rg;
	// No crumbs adrift beside the tower; and toward the anvil the water freezes, the hard
	// cauliflower heads melt into smooth ice.
	float ice = cc.rv.y > 0.2 ? smoothstep( cc.hv.z - 3.4, cc.hv.z + 0.2, p.y ) * smoothstep( 0.5, 5.0, cc.rv.y ) : 0.0;
	float rough = smoothstep( -0.5, -0.05, s ) * ( 1.0 - 0.72 * ice ) * cc.shp.z;
	// Hard cauliflower heads only where the cloud is still rising: the crowns. Lower down, and on a
	// tower that is dying, the cloud is older and its billows are broad and soft.
	float crisp = mix( 0.62, 1.0, smoothstep( 0.15, 0.6, hn ) ) * ( 1.0 - 0.6 * cc.erode );
	s += ( ( nz.g - 0.45 ) * 0.72 * crisp + ( nz.r - 0.5 ) * 0.58 ) * rough;
	if( fine > 0.5 )
		s += ( textureLod( cloud_noise3d, q * ( cc.nf * 2.7 ) + vec3( 0.37 ), 0.0 ).g - 0.5 ) * 0.3 * rough * crisp;
	// An old tower is eaten away, its base first.
	s -= 2.1 * clamp( cc.erode * 1.7 - hn * 0.7, 0.0, 1.0 );
	// The condensation level: a flat base, a little ragged.
	return min( s, ( p.y - cc.hv.x ) * 3.0 - 0.75 * nz.r + 0.15 );
}

// Where d ( km from the top of the tower's axis ) lies in the anvil's plan: ( along the wind, across it ),
// each 1 at the rim. Upwind and beside the tower the rim is near; downwind it runs far and fans out.
vec2 cl_anvil_l( vec2 d, ClCell cc )
{
	float along = dot( d, cc.wind );
	float across = dot( d, vec2( -cc.wind.y, cc.wind.x ) );
	float la = along / ( along < 0.0 ? cc.anv.x : cc.rv.y * CL_ANVIL_DOWN );
	return vec2( la, across / mix( cc.anv.x * 1.08, cc.rv.y * cc.anv.y, smoothstep( -0.1, 0.75, la ) ) );
}

// The anvil's ice at p: 0 .. 0.8. A lens CL_ANVIL_DEPTH_KM deep with a flat top, an underside
// that rises toward the rim; short upwind, drawn out and fanned downwind, its rim frayed into
// fibres that lie along the wind.
float cl_anvil_density( vec3 p, ClCell cc )
{
	if( cc.rv.y <= 0.2 )
		return 0.0;
	float top = cc.hv.z + CL_ANVIL_DEPTH_KM;
	if( p.y <= cc.hv.z - 0.2 || p.y >= top + 0.1 )
		return 0.0;
	vec2 d = p.xz - cc.c - cc.lean;
	float along = dot( d, cc.wind );
	float across = dot( d, vec2( -cc.wind.y, cc.wind.x ) );
	vec2 fib = textureLod( cloud_noise3d, vec3( along * 0.022, ( p.y - cc.hv.x ) * 0.22, across * 0.085 ) + cc.noff, 0.0 ).rg;
	// Each storm's own anvil: how far it backs upwind, how wide it fans, and a few broad lobes round its
	// rim, so it is a wedge blown off the tower's head and never a round cap on a stalk.
	vec2 l = cl_anvil_l( d, cc );
	float la = l.x;
	float lc = l.y;
	float lobe = 1.0 + 0.16 * sin( atan( lc, la ) * cc.anv.z + cc.anv.w ) * smoothstep( 0.0, 0.5, la );
	float u = length( l ) * lobe * ( 1.0 + ( fib.r - 0.5 ) * 1.2 );
	// Blunt and deep on the upwind side, thinning to a sheet far downwind.
	float down = smoothstep( -0.6, 0.9, la );
	float under = cc.hv.z + CL_ANVIL_DEPTH_KM * mix( 0.45, 0.9, down ) * smoothstep( 0.3, 1.0, u ) + max( fib.g - 0.5, 0.0 ) * 0.6;
	float sv = min( ( p.y - under ) / ( 0.45 * CL_ANVIL_DEPTH_KM ), ( top - p.y ) / ( 0.16 * CL_ANVIL_DEPTH_KM ) );
	float sa = min( sv, ( 1.0 - u ) * mix( 2.2, 1.1, down ) ) + ( fib.g - 0.5 ) * 0.8;
	// Thick over the tower, thin and frayed toward the rim.
	// It never ends at the edge of its bounds.
	vec2 db = ( p.xz - cc.ca ) / ( cc.rv.y * CL_TW_ANVIL_REACH );
	float inb = 1.0 - smoothstep( 0.6, 0.98, dot( db, db ) );
	return clamp( sa * 1.3, 0.0, 1.0 ) * mix( 0.85, 0.1, smoothstep( 0.15, 1.0, u ) ) * cc.thin * inb;
}

// Rain under a mature cumulonimbus at p: streaks hanging from the base, fading toward the
// ground and the shaft's edge. 0 elsewhere.
float cl_rain_density( vec3 p, ClCell cc )
{
	float on = cl_rain_on( cc );
	if( on <= 0.01 || p.y > cc.hv.x || p.y <= cc.hv.w )
		return 0.0;
	vec3 q = vec3( p.x - cc.c.x, p.y - cc.hv.x, p.z - cc.c.y ) + cc.noff;
	float sr = cc.rv.x * CL_TW_SHAFT_R;
	float streak = 0.55 + 0.9 * textureLod( cloud_noise3d, vec3( q.x * 0.9, 0.37, q.z * 0.9 ), 0.0 ).r;
	float hr = ( p.y - cc.hv.w ) / max( cc.hv.x - cc.hv.w, 0.05 );
	return ( 1.0 - smoothstep( 0.45 * sr, sr, length( p.xz - cc.c ) ) ) * on * streak * mix( 0.55, 1.0, hr );
}

// How much of the cell there is at p, for the light on its way to a surface: the tower with a
// soft edge.
float cl_cell_shade( vec3 p, ClCell cc )
{
	// ( The anvil's own shadow is cl_stem_colour's: a few long steps into its slab drew lines across the tower. )
	return clamp( cl_stem_field( p, cc, 0.0 ) * 3.0, 0.0, 1.0 );
}

// The colour of sunlight that has come along the ground to a cloud whose own sun stands alt_deg
// over ITS horizon: gold, then orange, then crimson as the last of it goes.
vec3 cl_low_sun_color( float alt_deg )
{
	vec3 c = mix( vec3( 1.0, 0.34, 0.10 ), vec3( 1.0, 0.70, 0.38 ), smoothstep( 1.6, 6.0, alt_deg ) );
	return mix( vec3( 0.90, 0.17, 0.13 ), c, smoothstep( 0.1, 1.7, alt_deg ) );
}

// How much of a low sun's light gets to layer `slot` of the deck at rel_km from the camera, past the clouds
// and mountains far off toward the sun ( SunPath, F-047 slice 5 ).
float cl_sun_way( int slot, vec2 rel_km )
{
	// mirror of SunPathMath.MAP_HALF_KM
	vec2 at = vec2( dot( rel_km, sun_way.xy ), dot( rel_km, vec2( -sun_way.y, sun_way.x ) ) ) / 400.0 + 0.5;
	return mix( 1.0, textureLod( sun_way_tex, clamp( at, 0.01, 0.99 ), 0.0 )[slot], sun_way.z );
}

// The same over the site, by height ( the towers ).
float cl_sun_way_h( float h_km )
{
	// mirror of SunPathMath.TOWER_H
	float w = mix( sun_way_h.x, sun_way_h.y, smoothstep( 1.0, 3.5, h_km ) );
	w = mix( w, sun_way_h.z, smoothstep( 3.5, 7.0, h_km ) );
	return mix( 1.0, mix( w, sun_way_h.w, smoothstep( 7.0, 11.0, h_km ) ), sun_way.z );
}

// The sun's light on cloud h_km above the ground: ( its colour, how much of it arrives ).
vec4 cl_tw_sun( float h_km, float sun_alt_deg )
{
	float alt_c = sun_alt_deg + cl_sunlit_depression_deg( h_km );
	float sunlit = smoothstep( 0.0, 3.0, alt_c ) * cl_sun_way_h( h_km );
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
	amb = mix( amb, 0.84, ice * 0.7 ) * ( 0.78 + 0.22 * open );
	// Under a red sun the side in shadow is a dark slate blue.
	vec3 shade_col = clouds_bottom_color * amb * mix( vec3( 1.0 ), vec3( 0.42, 0.47, 0.62 ), smoothstep( 0.35, 1.0, sun.r - sun.b ) );
	vec3 lit_col = clouds_top_color * sun.rgb;
	vec3 col = mix( shade_col, lit_col, clamp( direct * sun.a, 0.0, 1.0 ) );
	col += sun.rgb * ( rim * sun.a * 0.5 );
	return col;
}

// About where the view ray meets the storms in this pixel: ( distance, height above the ground ),
// in km; distance -1 below the horizon. Cheap: no noise. cl_tower_finish hazes by the distance and
// clouds_layered uses the height to put the towers between the layers.
vec2 cl_tower_entry( vec3 eye, vec3 cam_pos )
{
	if( eye.y <= horizon_height )
		return vec2( -1.0, 0.0 );
	vec3 ro = cam_pos * 0.001;
	float wind_ang = cirrus_direction * TAU;
	vec2 wind_u = vec2( sin( wind_ang ), -cos( wind_ang ) );
	// A weighted mean over the cells, each by about how much of the pixel it fills, the nearer a little
	// more. Never "the first bounds the ray enters": under one storm's anvil, looking at another storm,
	// that made the haze jump along the edge of the near anvil's bounds ( a hard arc across the sky ).
	// Every weight falls to nothing where its cloud does, so nothing jumps.
	float sw = 1.0e-5;
	float sd = sw * 12.0;
	float sh = sw * 3.0;
	float e2 = max( dot( eye.xz, eye.xz ), 1.0e-6 );
	for( int i = 0; i < 8; i++ )
	{
		if( i >= cloud_cell_count )
			break;
		ClCell cc;
		if( !cl_cell( i, ro, wind_u, cc ) )
			continue;
		if( cl_has_stem( cc ) )
		{
			// Where the ray passes the tower's axis.
			vec2 ax = cc.c + cc.lean * 0.4 - ro.xz;
			// ( Held at the eye: beside or inside a tower, a ray that points away from its axis still
			// looks at it. )
			float ta = max( dot( ax, eye.xz ) / e2, 0.0 );
			{
				float y = ro.y + eye.y * ta;
				float w = ( 1.0 - smoothstep( 0.7, CL_TW_PAD, length( ax - eye.xz * ta ) / cc.rv.x ) )
					* ( 1.0 - smoothstep( cc.hv.y, cc.hv.y + 1.0, y ) ) / ( ta + 4.0 );
				sw += w;
				sd += w * ta;
				sh += w * clamp( y - cc.hv.w, 0.0, cc.hv.y - cc.hv.w );
			}
		}
		if( cc.rv.y > 0.2 && cc.thin > 0.005 && eye.y > 0.004 )
		{
			// Where it crosses the middle of the anvil.
			float ya = cc.hv.z + 0.5 * CL_ANVIL_DEPTH_KM;
			float t = ( ya - ro.y ) / eye.y;
			if( t > 0.0 )
			{
				float u = length( cl_anvil_l( ro.xz + eye.xz * t - cc.c - cc.lean, cc ) );
				float w = ( 1.0 - smoothstep( 0.4, 1.0, u ) ) * cc.thin / ( t + 4.0 );
				sw += w;
				sd += w * t;
				sh += w * max( ya - cc.hv.w, 0.0 );
			}
		}
	}
	return vec2( sd / sw, sh / sw );
}

// The tower's surface along the ray between a0 and a1: its distance, or -1 on a miss.
// Sphere tracing: each step is as long as the field says is safe ( times `relax` ), so the
// steps are short near the surface and the silhouette is sharp; then a bisection, turrets and
// all. `fine` 1 traces the turrets too ( cloud detail 3 ).
float cl_stem_hit( vec3 ro, vec3 eye, float a0, float a1, ClCell cc,
		int steps, float relax, float fine )
{
	float tile = clamp( cc.rv.x * CL_TW_TILE_R, CL_TW_TILE_MIN, CL_TW_TILE_MAX );
	// The field changes by at most about this much a km ( the billows, the turrets, the radius ).
	float slope = ( fine > 0.5 ? 11.0 : 6.0 ) / tile + 2.5 / cc.rv.x;
	float safe = relax / slope;
	float t = a0;
	float t_prev = a0;
	for( int k = 0; k < steps; k++ )
	{
		float f = cl_stem_field( ro + eye * t, cc, fine ) + CL_TW_FUZZ;
		if( f > 0.0 )
		{
			float t_out = t_prev;
			float t_in = t;
			for( int r = 0; r < 4; r++ )
			{
				float t_mid = 0.5 * ( t_out + t_in );
				if( cl_stem_field( ro + eye * t_mid, cc, 1.0 ) + CL_TW_FUZZ > 0.0 )
					t_in = t_mid;
				else
					t_out = t_mid;
			}
			return t_in;
		}
		t_prev = t;
		t += max( -f, 0.07 ) * safe;
		if( t > a1 )
			return -1.0;
	}
	// Out of steps, in the frayed air beside a billow, with the ray not through yet: without this the
	// sky showed through holes in the middle of a tower. The rest of the way in six coarse strides
	// against the shape, then halved.
	// Not from inside the storm's own bounds: there the strides are km long and drew a hard wedge.
	if( a0 < 0.05 )
		return -1.0;
	float stride = ( a1 - t ) / 6.0;
	for( int k = 0; k < 6; k++ )
	{
		t += stride;
		// The solid shape only, no billows: a stride that lands on a crumb of noise is a speck.
		if( cl_stem_body( ro + eye * t, cc ) > 0.12 )
		{
			float t_out = t - stride;
			float t_in = t;
			for( int r = 0; r < 4; r++ )
			{
				float t_mid = 0.5 * ( t_out + t_in );
				if( cl_stem_body( ro + eye * t_mid, cc ) > 0.12 )
					t_in = t_mid;
				else
					t_out = t_mid;
			}
			return t_in;
		}
	}
	return -1.0;
}

// The colour of the tower's surface at p ( from cl_stem_hit ). The slope of the field there is
// the surface's facing: toward the sun it is lit, away from it grey; a crease between two
// billows is darker than a crown; the light is marched toward the sun through the cell.
// lm = ( light steps, the first step km, its growth ).
vec3 cl_stem_colour( vec3 p, vec3 eye, vec3 ldir, ClCell cc,
		vec3 lm, float sun_alt_deg, float forward, float cell_top )
{
	float tile = clamp( cc.rv.x * CL_TW_TILE_R, CL_TW_TILE_MIN, CL_TW_TILE_MAX );
	float e = tile * 0.015;
	float f0 = cl_stem_field( p, cc, 1.0 );
	vec3 g = vec3(
		cl_stem_field( p + vec3( e, 0.0, 0.0 ), cc, 1.0 ) - f0,
		cl_stem_field( p + vec3( 0.0, e, 0.0 ), cc, 1.0 ) - f0,
		cl_stem_field( p + vec3( 0.0, 0.0, e ), cc, 1.0 ) - f0 );
	float gl = length( g );
	vec3 n = gl > 0.0005 ? -g / gl : -eye;
	// Light soaks into a cloud and comes out all over it: the side away from the sun is dimmer, not dark.
	// The big form as well as the billows: the side of the whole pile that is turned from the sun is in
	// shade, which is what makes it a body and not a white cut-out.
	float eb = cc.rv.x * 0.2;
	float b0 = cl_stem_body( p, cc );
	vec3 gb = vec3( cl_stem_body( p + vec3( eb, 0.0, 0.0 ), cc ) - b0, cl_stem_body( p + vec3( 0.0, eb, 0.0 ), cc ) - b0,
		cl_stem_body( p + vec3( 0.0, 0.0, eb ), cc ) - b0 );
	float gbl = length( gb );
	vec3 nb = gbl > 0.0005 && b0 > -0.9 ? -gb / gbl : n;
	float facing = smoothstep( -0.7, 0.7, dot( normalize( mix( n, nb, 0.35 ) ), ldir ) );
	float open = 1.0;
	if( gl > 0.0005 )
	{
		// A point out along the normal is well outside a crown and still near cloud in a crease.
		float f_out = cl_stem_field( p + n * ( e * 2.5 ), cc, 1.0 );
		open = clamp( -f_out / ( 2.5 * gl ), 0.0, 1.0 );
	}
	float shade = 0.0;
	float ls = lm.y;
	vec3 lp = p + n * ( e * 1.5 );
	int lsteps = int( lm.x + 0.5 );
	for( int j = 0; j < lsteps; j++ )
	{
		lp += ldir * ls;
		shade += cl_cell_shade( lp, cc ) * ls;
		ls *= lm.z;
	}
	float direct = mix( 0.42, 1.0, exp( -shade * CL_TW_SIGMA_L ) ) * mix( 0.2, 1.0, facing ) * mix( 0.8, 1.0, open ) * 1.12;
	// The anvil's shadow on the tower under it: where the sun's ray to this point comes through the ice.
	if( cc.rv.y > 0.2 )
	{
		float ya = cc.hv.z + 0.5 * CL_ANVIL_DEPTH_KM;
		if( p.y < ya )
		{
			// Its plan alone, no fibres: a shadow's edge is wide by the time it has fallen a few km.
			vec3 pa = p + ldir * ( ( ya - p.y ) / ldir.y );
			direct *= 1.0 - 0.6 * cc.thin * ( 1.0 - smoothstep( 0.35, 1.15, length( cl_anvil_l( pa.xz - cc.c - cc.lean, cc ) ) ) ) * smoothstep( 0.0, 1.2, ya - p.y );
		}
	}
	float hg = clamp( ( p.y - cc.hv.x ) / max( cell_top - cc.hv.x, 0.1 ), 0.0, 1.0 );
	vec4 sun = cl_tw_sun( max( p.y - cc.hv.w, 0.0 ), sun_alt_deg );
	float rim = forward * pow( 1.0 - abs( dot( n, eye ) ), 2.0 );
	// The sky lights what faces up more than what faces down.
	vec3 col = cl_tw_colour( sun, direct, hg, 0.0, mix( 1.0, open, 0.6 ) * ( 0.72 + 0.28 * n.y ), rim );
	// A grown storm is deep: its lower third is heavy and blue-grey, whatever the sun does.
	// A towering cumulus has a shaded foot too, less of one.
	float foot_shade = 1.0 - smoothstep( 0.0, 0.45, hg );
	col *= mix( vec3( 1.0 ), vec3( 0.6, 0.64, 0.7 ), foot_shade * ( int( cc.rv.w + 0.5 ) == CL_GENUS_CB ? cc.rv.z : 0.45 ) );
	// While it flashes after dark: the billows' relief, for cl_tower_finish to light from within.
	if( sky_flash_a.w + sky_flash_b.w > 0.0005 && sun_alt_deg < -4.0 )
	{
		float relief = max( dot( n, normalize( vec3( -eye.x, 0.5, -eye.z ) ) ), 0.0 );
		col = mix( col, vec3( ( 0.35 + 0.6 * open ) * ( 0.38 + 0.6 * relief ) ), smoothstep( -4.0, -9.0, sun_alt_deg ) );
	}
	return col;
}

// The rain shaft of one cell in front of t_max, added to ( acc, trans ): six steps of a soft
// grey, darker than the base it hangs from.
void cl_rain_over( vec3 ro, vec3 eye, float t_max, ClCell cc,
		float sun_alt_deg, inout vec3 acc, inout float trans )
{
	if( cl_rain_on( cc ) <= 0.01 )
		return;
	float t0;
	float t1;
	if( !cl_cyl( ro, eye, cc.c, cc.rv.x * CL_TW_SHAFT_R, cc.hv.w, cc.hv.x, t0, t1 ) )
		return;
	t1 = min( t1, t_max );
	if( t1 <= t0 )
		return;
	float dt = ( t1 - t0 ) / 6.0;
	float od = 0.0;
	for( int k = 0; k < 6; k++ )
		od += cl_rain_density( ro + eye * ( t0 + ( float( k ) + 0.5 ) * dt ), cc ) * dt;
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

// One cell's anvil between t_min and t_max, added to ( acc, trans ): n level slices from its
// underside to its top. The slices stand at fixed heights, so nothing swims as the view turns.
void cl_anvil_over( int n, vec3 ro, vec3 eye, float t_min, float t_max, vec3 ldir, ClCell cc, float sun_alt_deg, float forward, inout vec3 acc, inout float trans )
{
	if( cc.rv.y <= 0.2 || cc.thin <= 0.005 || eye.y <= 0.004 )
		return;
	float top = cc.hv.z + CL_ANVIL_DEPTH_KM;
	float dz = CL_ANVIL_DEPTH_KM / float( n );
	float path = dz / max( eye.y, 0.1 );
	float reach = cc.rv.y * CL_TW_ANVIL_REACH;
	for( int j = 0; j < n; j++ )
	{
		float y = cc.hv.z + ( float( j ) + 0.5 ) * dz;
		float t = ( y - ro.y ) / eye.y;
		// How much of this slice's slab the ray crosses between t_min and t_max: a slice comes in
		// gradually where the tower stands in it, with no line across the tower at its height.
		float y_lo = max( y - 0.5 * dz, ro.y + eye.y * t_min );
		float y_hi = min( y + 0.5 * dz, ro.y + eye.y * min( t_max, 1.0e5 ) );
		float part = ( y_hi - y_lo ) / dz;
		if( part <= 0.0 )
			continue;
		if( trans < 0.03 )
			break;
		vec3 p = ro + eye * ( ( 0.5 * ( y_lo + y_hi ) - ro.y ) / eye.y );
		vec2 d = p.xz - cc.ca;
		if( dot( d, d ) > reach * reach )
			continue;
		float av = cl_anvil_density( p, cc );
		if( av <= 0.004 )
			continue;
		float a = 1.0 - exp( -av * CL_TW_SIGMA * CL_TW_ICE * path * part );
		float direct = cl_anvil_direct( av, top - y, ldir, sun_alt_deg );
		float hg = clamp( ( y - cc.hv.x ) / max( top - cc.hv.x, 0.1 ), 0.0, 1.0 );
		vec4 sun = cl_tw_sun( max( y - cc.hv.w, 0.0 ), sun_alt_deg );
		vec3 col = cl_tw_colour( sun, direct, hg, 1.0, 1.0 - av, forward * ( 1.0 - av ) );
		if( sky_flash_a.w + sky_flash_b.w > 0.0005 )
			col = mix( col, vec3( 0.78 - 0.25 * av ), smoothstep( -4.0, -9.0, sun_alt_deg ) );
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
		ClCell cc;
		if( !cl_cell( i, ro, wind_u, cc ) )
			continue;
		float a0;
		float a1;
		if( !cl_body_span( ro, eye, cc, CL_TW_PAD, a0, a1 ) || a0 >= t_hit )
			continue;
		float t = cl_stem_hit( ro, eye, a0, a1, cc, steps, relax, fine );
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
			ClCell cc;
			if( !cl_cell( i, ro, wind_u, cc ) )
				continue;
			if( pass == 0 )
				cl_rain_over( ro, eye, t_hit, cc, sun_alt_deg, acc, trans );
			else
				cl_anvil_over( slices, ro, eye, 0.0, t_hit, ldir, cc, sun_alt_deg, forward, acc, trans );
		}
	}
	// 3. The surface itself.
	if( hit >= 0 && trans >= 0.03 )
	{
		ClCell cc;
		cl_cell( hit, ro, wind_u, cc );
		float cell_top = max( cc.hv.y, cc.rv.y > 0.2 ? cc.hv.z + CL_ANVIL_DEPTH_KM : cc.hv.y );
		vec3 col = cl_stem_colour( ro + eye * t_hit, eye, ldir, cc, lm, sun_alt_deg, forward, cell_top );
		// A cloud has no skin. A ray that only grazes the tower passes through little of it, so the
		// outline fades and frays instead of being cut out of the sky.
		// How much cloud the ray goes through behind the surface: samples of the shape ( three at cloud
		// detail 3, two at detail 2 ), thin in its outer haze and full inside.
		float depth = 0.0;
		int skin_n = best_tier ? 3 : 2;
		for( int j = 0; j < skin_n; j++ )
			depth += smoothstep( -CL_TW_FUZZ, 0.22, cl_stem_field( ro + eye * ( t_hit + ( 0.04 + 0.34 / float( skin_n - 1 ) * float( j ) ) * cc.rv.x ), cc, fine ) );
		depth *= 3.0 / float( skin_n );
		float skin = 1.0 - exp( -depth * depth * 1.3 );
		// Only the outline: a ray that goes on into the tower's body meets more cloud behind a gap.
		float ta = dot( cc.c + cc.lean * 0.4 - ro.xz, eye.xz ) / max( dot( eye.xz, eye.xz ), 1.0e-6 );
		vec3 pa = ro + eye * max( ta, 0.0 );
		skin = max( skin, smoothstep( 0.0, 0.3, cl_stem_body( pa, cc ) ) );
		// An old tower being eaten away is see-through.
		skin *= 1.0 - 0.6 * cc.erode;
		// Where the tower turns into the anvil there is no surface any more, only ice: it fades, and
		// the anvil behind takes over. Only the dome over the flat top has an edge again.
		if( cc.rv.y > 0.2 )
		{
			float hy = ro.y + eye.y * t_hit;
			float melt = smoothstep( cc.hv.z - 1.0, cc.hv.z + 0.6, hy ) * ( 1.0 - smoothstep( cc.hv.z + CL_ANVIL_DEPTH_KM * 0.85, cc.hv.z + CL_ANVIL_DEPTH_KM, hy ) );
			skin *= 1.0 - melt * smoothstep( 3.0, 9.0, cc.rv.y );
		}
		acc += col * ( skin * trans );
		trans *= 1.0 - skin;
		// Through the frayed edge the anvil behind shows, not the sky.
		if( trans > 0.03 )
		{
			for( int i = 0; i < 8; i++ )
			{
				if( i >= cloud_cell_count || trans < 0.03 )
					break;
				if( !cl_cell( i, ro, wind_u, cc ) )
					continue;
				cl_anvil_over( slices, ro, eye, t_hit, 1.0e9, ldir, cc, sun_alt_deg, forward, acc, trans );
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
		ClCell cc;
		if( !cl_cell( i, ro, wind_u, cc ) )
			continue;
		float t0;
		float t1;
		if( !cl_body_span( ro, eye, cc, CL_TW_PAD, t0, t1 ) )
			continue;
		// Where the ray passes nearest the tower's axis ( not held inside the bounds: the
		// slice's top is the shape's own, not the cylinder's lid ).
		float ta = dot( cc.c + cc.lean * 0.4 - ro.xz, eye.xz ) / eh2;
		if( ta <= 0.0 || ta >= t_hit )
			continue;
		vec3 p = ro + eye * ta;
		float f = cl_stem_field( p, cc, 1.0 );
		float a = smoothstep( -CL_TW_FUZZ, 0.3, f );
		a *= a;
		// Under an anvil the tower's top goes into the ice: it fades into the sheet.
		if( cc.rv.y > 0.2 )
			a *= 1.0 - smoothstep( cc.hv.z + 0.25 * CL_ANVIL_DEPTH_KM, cc.hv.z + 0.85 * CL_ANVIL_DEPTH_KM, p.y );
		if( a < 0.004 )
			continue;
		// A painted light: the side of the tower that faces the sun is lit, the base is dark,
		// and each billow has a bright and a dull side.
		vec2 lat = ( p.xz - cc.c ) / max( cc.rv.x, 0.05 );
		float latl = min( length( lat ), 1.0 );
		float bulge = sqrt( 1.0 - latl * latl );
		vec3 nrm = normalize( vec3( lat.x + toward.x * bulge, 0.5, lat.y + toward.y * bulge ) );
		float cell_top = max( cc.hv.y, cc.rv.y > 0.2 ? cc.hv.z + CL_ANVIL_DEPTH_KM : cc.hv.y );
		float hg = clamp( ( p.y - cc.hv.x ) / max( cell_top - cc.hv.x, 0.1 ), 0.0, 1.0 );
		vec3 q = vec3( p.x - cc.c.x, p.y - cc.hv.x, p.z - cc.c.y ) + cc.noff;
		float bump = textureLod( cloud_noise3d, ( q + ldir * 0.5 ) * cc.nf, 0.0 ).g
			- textureLod( cloud_noise3d, q * cc.nf, 0.0 ).g;
		float direct = clamp( dot( nrm, ldir ) * 0.6 + 0.4 - bump * 1.8, 0.0, 1.0 );
		direct *= mix( 0.35, 1.0, smoothstep( 0.0, 0.4, hg ) );
		vec4 sun = cl_tw_sun( max( p.y - cc.hv.w, 0.0 ), sun_alt_deg );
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
		ClCell cc;
		if( !cl_cell( i, ro, wind_u, cc ) )
			continue;
		// Rain: the chord through the shaft and one sample at its middle.
		float t0;
		float t1;
		if( cl_rain_on( cc ) > 0.01
				&& cl_cyl( ro, eye, cc.c, cc.rv.x * CL_TW_SHAFT_R, cc.hv.w, cc.hv.x, t0, t1 ) )
		{
			float od = cl_rain_density( ro + eye * ( 0.5 * ( t0 + t1 ) ), cc ) * ( t1 - t0 );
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
		if( cc.rv.y > 0.2 && eye.y > 0.004 )
		{
			float y = cc.hv.z + CL_ANVIL_DEPTH_KM * 0.85;
			float t = ( y - ro.y ) / eye.y;
			if( t > 0.0 )
			{
				vec3 p = ro + eye * t;
				vec2 d = p.xz - cc.ca;
				if( dot( d, d ) < cc.rv.y * cc.rv.y * CL_TW_ANVIL_REACH * CL_TW_ANVIL_REACH )
				{
					float av = cl_anvil_density( p, cc );
					float u = length( d ) / cc.rv.y;
					float thick = CL_ANVIL_DEPTH_KM * ( 1.0 - 0.88 * smoothstep( 0.08, 1.0, u ) );
					float a = 1.0 - exp( -av * CL_TW_SIGMA * CL_TW_ICE * thick / max( eye.y, 0.1 ) );
					if( a > 0.004 )
					{
						float direct = cl_anvil_direct( av, thick * 0.6, ldir, sun_alt_deg );
						float hg = clamp( ( y - cc.hv.x ) / max( y + 0.4 - cc.hv.x, 0.1 ), 0.0, 1.0 );
						vec4 sun = cl_tw_sun( max( y - cc.hv.w, 0.0 ), sun_alt_deg );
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

// The light of lightning inside the clouds on the cloud along the ray: 0 with none. reach = how far (km) it
// soaks through the cloud, tight round the channel and faint far out.
float cl_flash( vec3 cam_pos, vec3 eye, float reach )
{
	float o = 0.0;
	for( int i = 0; i < 2; i++ )
	{
		vec4 f = i == 0 ? sky_flash_a : sky_flash_b;
		if( f.w <= 0.0005 )
			continue;
		vec3 v = f.xyz - cam_pos * 0.001;
		float t = max( dot( v, eye ), 0.0 );
		vec3 d = v - eye * t;
		// Far off a pixel is wide: a flash never shrinks to a dot.
		float r = reach + 0.02 * t;
		float k = length( d ) / r;
		o += f.w * ( exp( -k * k ) + 0.13 * exp( -k * 0.8 ) );
	}
	return o;
}
const vec3 CL_FLASH_COLOR = vec3( 0.70, 0.78, 1.0 );

// A tower's raw ( colour, alpha ) taken through night, storm and haze, as a layer is.
// th = cl_tower_entry's ( distance, height ), km; airlight = the sky behind, without glare.
// flash = cl_flash's light here: it shows the billows, which is why it goes with the raw colour.
vec4 cl_tower_finish( vec4 tw, vec2 th, float mu, vec3 sun_dir, vec3 sky_color, vec3 airlight, float night_amount, float flash )
{
	if( tw.a < 0.004 )
		return vec4( 0.0 );
	float dist = th.x > 0.0 ? th.x : 12.0;
	float h = th.x > 0.0 ? th.y : 3.0;
	vec3 body = tw.rgb;
	float sun_alt_deg = degrees( asin( clamp( sun_dir.y, -1.0, 1.0 ) ) );
	// A tall cloud keeps the sun after the ground has lost it.
	float sunlit = smoothstep( 0.0, 3.0, sun_alt_deg + cl_sunlit_depression_deg( h + 3.0 ) ) * cl_sun_way_h( h + 3.0 );
	float after_sunset = 1.0 - smoothstep( 0.0, 0.1, sun_dir.y );
	body = mix( body, sky_color, clamp( night_amount, 0.0, 0.98 ) * ( 1.0 - 0.8 * sunlit * after_sunset ) );
	body = mix( body, storm_cloud_color, max( clouds_weight, hazard_storm ) * 0.25 );
	float haze = 1.0 - exp( -dist / ( 70.0 + 14.0 * h ) );
	haze = max( haze * 0.9, hazard_haze * 0.7 );
	body = mix( body, airlight, haze );
	if( flash > 0.0 )
	{
		float raw = clamp( dot( tw.rgb, vec3( 0.299, 0.587, 0.114 ) ) * 1.25, 0.0, 1.2 );
		body += CL_FLASH_COLOR * ( flash * ( 0.1 + 1.7 * raw * raw ) * ( 1.0 - 0.6 * haze ) * mix( 0.12, 1.0, night_amount ) );
	}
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

// ---- The storm's dark base (F-048) ---------------------------------------------------------
// The low, heavy ceiling a supercell's wall cloud and tornado hang from, and the one behind a
// squall line's leading edge: a footprint on the ground that travels with the storm
// (core/storms/storm_base.gd; CloudSkyDriver publishes it as the storm_base_* globals), drawn
// on a shell at the storm's cloud base in front of every layer and tower, with the rain under
// it. Strength 0 = none: nothing here runs.
// mirrors of StormBase's constants (the storm selftest parses them):
const float CL_SB_BOW = 0.25;
const float CL_SB_LEAD_KM = 1.0;
const float CL_SB_REAR_SOFT = 0.3;
const float CL_SB_EDGE_KM = 2.5;
// A squall line's cloud stands about this high over the ground along its front (its towers go higher).
const float CL_SB_WALL_KM = 6.0;
// How much of the sky's light the ground loses right under it (the radiance pass).
const float CL_SB_GROUND_DIM = 0.35;

// mirror of StormBase.inside_m and rain_at, in km: how far inside the footprint p is ( < 0
// outside ), the rain under it there ( 0..1 ), and q = p in the storm's own frame ( along its
// motion, across ).
float cl_sb_inside( vec2 p_km, out float rain, out vec2 q )
{
	vec2 c = ( storm_base_a.xy + cloud_ahead_cells ) * 0.001;
	vec2 u = storm_base_a.zw;
	vec2 d = p_km - c;
	q = vec2( dot( d, u ), dot( d, vec2( -u.y, u.x ) ) );
	float ha = storm_base_b.x * 0.001;
	float hc = storm_base_b.y * 0.001;
	float rr = storm_base_c.z * 0.001;
	if( storm_base_c.w < 0.5 )
	{
		vec2 rc = ( storm_base_c.xy + cloud_ahead_cells ) * 0.001;
		rain = 1.0 - smoothstep( 0.45 * rr, rr, length( p_km - rc ) );
		return ( 1.0 - length( q / vec2( ha, hc ) ) ) * min( ha, hc );
	}
	float uu = q.y / hc;
	float b = -CL_SB_BOW * hc * uu * uu - q.x;
	rain = smoothstep( 0.5, 2.5, b ) * ( 1.0 - smoothstep( 0.6 * rr, rr, b ) ) * ( 1.0 - smoothstep( 0.85, 1.0, abs( uu ) ) );
	return min( min( b + CL_SB_LEAD_KM, ( ha - b ) * CL_SB_REAR_SOFT ), ( 1.0 - abs( uu ) ) * hc * 0.5 );
}

// How much of the base stands over the camera, 0..1 (the smooth shape).
float cl_sb_over( vec3 cam_pos )
{
	float rain;
	vec2 q;
	return smoothstep( 0.0, CL_SB_EDGE_KM, cl_sb_inside( cam_pos.xz * 0.001, rain, q ) ) * clamp( storm_base_b.w, 0.0, 1.0 );
}

// The base and its rain in this pixel: ( colour, alpha ). airlight = the sky behind, without
// glare; flash = cl_flash's light here.
vec4 cl_storm_base( vec3 eye, vec3 cam_pos, vec3 sun_dir, vec3 sky_color, vec3 airlight, float night_amount, float flash )
{
	float k = clamp( storm_base_b.w, 0.0, 1.0 );
	float mu = eye.y;
	float above = mu - horizon_height;
	float cam_h = max( cam_pos.y - cloud_ground_y, 0.0 ) * 0.001;
	float h = storm_base_b.z * 0.001;
	float dh = h - cam_h;
	if( above <= 0.0 || dh <= 0.02 || k <= 0.001 )
		return vec4( 0.0 );
	float dist = cl_shell_t( mu, cam_h, h );
	if( dist <= 0.0 )
		return vec4( 0.0 );
	vec2 cam_km = cam_pos.xz * 0.001;
	const vec3 LUM = vec3( 0.299, 0.587, 0.114 );
	float sun_alt_deg = degrees( asin( clamp( sun_dir.y, -1.0, 1.0 ) ) );
	float dusk = 1.0 - smoothstep( 5.0, 12.0, sun_alt_deg );
	float sky_lum = dot( sky_color, LUM );
	float air_lum = dot( airlight, LUM );
	vec2 sun_u = sun_dir.xz / max( length( sun_dir.xz ), 0.001 );
	// The storm's own slate: the cloud underside's colour, cooled.
	vec3 slate = clouds_bottom_color * vec3( 0.84, 0.92, 1.12 );
	// What far cloud fades into: one air for the base, the rain and the decks round it.
	vec3 far_col = mix( airlight, vec3( air_lum ), 0.5 );
	far_col = mix( far_col, mix( weather_air_color, sky_color, clamp( night_amount, 0.0, 1.0 ) * 0.9 ), weather_air );
	float ev = cloud_evolve_km * 0.012;

	// ---- The rain under it, in front of the base: a dark hazy curtain to the ground ------------
	float tau = 0.0;
	float rain_d = 0.0;      // how far off the rain is, for its haze
	float wall_a = 0.0;      // a line's own cloud over its base, seen from ahead
	float wall_tone = 0.1;
	float wall_d = 0.0;
	float s_end = min( dist, 70.0 );
	if( storm_base_c.w < 0.5 )
	{
		// A round core: the ray's chord through it, between the ground and the base.
		float rr = storm_base_c.z * 0.001 * 0.85;
		vec2 rc = ( storm_base_c.xy + cloud_ahead_cells ) * 0.001;
		float t0;
		float t1;
		if( cl_cyl( vec3( cam_km.x, cam_h, cam_km.y ), eye, rc, rr, -1.0, h, t0, t1 ) )
		{
			t1 = min( t1, s_end );
			float chord = max( t1 - t0, 0.0 );
			// Thin at its rim, heavy in its middle.
			tau = chord * smoothstep( 0.0, 1.3, chord / rr ) * 0.3;
			rain_d = t0;
			float u0;
			float u1;
			if( cl_cyl( vec3( cam_km.x, cam_h, cam_km.y ), eye, rc, rr * 0.5, -1.0, h, u0, u1 ) )
				tau += max( min( u1, s_end ) - u0, 0.0 ) * 0.45;
			if( tau > 0.01 )
			{
				// Streaks: shafts of heavier and lighter rain, hanging straight down.
				vec2 pm = cam_km + eye.xz * ( 0.5 * ( t0 + t1 ) ) - rc;
				tau *= 0.62 + 0.76 * textureLod( cloud_noise3d, vec3( pm / 5.5, 0.43 + ev ), 0.0 ).r;
			}
		}
	}
	else
	{
		// A line: the rain along the ray, sampled over the stretch that lies in its band (found
		// with the front taken as straight here; the samples use the bowed one).
		float rr = storm_base_c.z * 0.001;
		float rn0;
		vec2 q0;
		cl_sb_inside( cam_km, rn0, q0 );
		float uu0 = q0.y / ( storm_base_b.y * 0.001 );
		float b0 = -CL_SB_BOW * storm_base_b.y * 0.001 * uu0 * uu0 - q0.x;
		float db = -dot( eye.xz, storm_base_a.zw );
		float sa = 0.0;
		float sb = min( s_end, 60.0 );
		if( abs( db ) > 1.0e-4 )
		{
			float x0 = ( -1.0 - b0 ) / db;
			float x1 = ( rr + 1.0 - b0 ) / db;
			sa = max( sa, min( x0, x1 ) );
			sb = min( sb, max( x0, x1 ) );
		}
		float ds = max( sb - sa, 0.0 ) / 6.0;
		float first = -1.0;
		for( int i = 0; i < 6; i++ )
		{
			float s = sa + ( float( i ) + 0.5 ) * ds;
			float rn;
			vec2 qq;
			float e = cl_sb_inside( cam_km + eye.xz * s, rn, qq );
			float d = rn * smoothstep( -1.0, 1.0, e );
			tau += d * ds * 0.5;
			if( first < 0.0 && d > 0.05 )
				first = s;
		}
		rain_d = max( first, 0.0 );
		// Seen from ahead of it, the line's own cloud stands over its base as a dark wall,
		// lighter and lumpy toward its top: the ray meets it where it crosses the front.
		if( b0 < -CL_SB_LEAD_KM && db > 0.02 )
		{
			float sw = ( -CL_SB_LEAD_KM - b0 ) / db;
			float hw = cam_h + mu * sw - sw * sw / ( 2.0 * CL_EARTH_R_KM );
			// ( from a little under the base: a lip along the leading edge )
			if( hw > h - 0.22 && sw < 140.0 )
			{
				float rnw;
				vec2 qw;
				float ew = cl_sb_inside( cam_km + eye.xz * sw, rnw, qw );
				float along = qw.y;
				vec2 nw = textureLod( cloud_noise3d, vec3( along / 19.0, hw / 9.0, 0.31 + ev ), 0.0 ).rg;
				float kw = cl_keep( sw * CL_PIXEL_RAD, 0.3 );
				vec2 nx = mix( vec2( 0.5 ), textureLod( cloud_noise3d, vec3( along / 5.3, hw / 3.1, 0.77 + ev * 2.0 ), 0.0 ).rg, kw );
				float top = CL_SB_WALL_KM + ( nw.r - 0.5 ) * 5.0 + ( nx.r - 0.5 ) * 1.4;
				float up = clamp( ( hw - h ) / max( top - h, 0.5 ), 0.0, 1.0 );
				wall_a = ( 1.0 - smoothstep( 0.72, 1.0, up + 0.25 * ( 0.5 - nx.g ) ) ) * smoothstep( -3.0, -0.5, ew ) * k;
				wall_tone = mix( 0.045, 0.26, up * up ) * ( 0.75 + 0.5 * nx.g ) * mix( 0.8, 1.2, nw.g );
				wall_d = sw;
			}
		}
	}
	float rain_a = ( 1.0 - exp( -0.42 * tau ) ) * 0.94 * k * smoothstep( 0.0, 0.014, above );

	// ---- The base itself ------------------------------------------------------------------------
	float base_a = 0.0;
	float tone = 0.1;
	float warm = 0.0;
	if( dist < 140.0 )
	{
		vec2 p = cam_km + eye.xz * dist;
		float rain;
		vec2 q;
		float e = cl_sb_inside( p, rain, q );
		if( e > -6.5 )
		{
			float mu_s = sqrt( mu * mu + 2.0 * dh / CL_EARTH_R_KM );
			float foot = dist * CL_PIXEL_RAD / max( mu_s, 0.02 );
			// Two scales of the towers' noise volume, anchored to the storm: r = bulk, g = pouches
			// ( 1 in a pouch's middle, 0 in the creases between ).
			vec2 na = textureLod( cloud_noise3d, vec3( q / 17.0, 0.23 + ev ), 0.0 ).rg;
			float kb = cl_keep( foot, 0.5 );
			vec2 nb = mix( vec2( 0.5 ), textureLod( cloud_noise3d, vec3( q / 4.7 + vec2( 0.37, 0.11 ), 0.61 + ev * 2.0 ), 0.0 ).rg, kb );
			// A ragged, lobed edge.
			float edge = e + ( na.r - 0.5 ) * 5.0 + ( nb.r - 0.5 ) * 2.0;
			// A line's leading edge is abrupt (its wall stands on it); every other edge frays out.
			bool lead = storm_base_c.w > 0.5 && e < 3.0 && -CL_SB_BOW * q.y * q.y / ( storm_base_b.y * 0.001 ) - q.x < 4.0;
			if( lead )
				edge = e + ( nb.r - 0.5 ) * 0.6;
			base_a = lead ? smoothstep( -0.25, 0.05, edge ) : smoothstep( 0.0, CL_SB_EDGE_KM, edge );
			if( base_a > 0.002 )
			{
				// Its underside as a height field: pouches hang, creases are high.
				float hang = 0.6 * na.g + 0.4 * nb.g;
				float fine = 0.5;
				if( cloud_detail >= 2 )
				{
					float kc = cl_keep( foot, 0.12 );
					if( kc > 0.01 )
					{
						vec2 nc = textureLod( cloud_noise3d, vec3( q / 1.15 + vec2( 0.71, 0.29 ), 0.17 + ev * 4.0 ), 0.0 ).rg;
						fine = mix( 0.5, nc.r, kc );
						hang = mix( hang, 0.5 * na.g + 0.32 * nb.g + 0.18 * nc.g, kc );
					}
				}
				// Light comes in under it from the open sky round its edge: what hangs catches it,
				// the creases stay dark, and broad patches are heavier or thinner.
				tone = mix( 0.03, 0.125, smoothstep( 0.25, 0.8, hang ) );
				tone *= mix( 0.6, 1.45, smoothstep( 0.25, 0.75, na.r ) ) * ( 0.84 + 0.32 * fine );
				if( cloud_detail >= 2 )
				{
					// The side of each pouch that faces the nearest open sky is lighter.
					vec2 out_u = storm_base_c.w < 0.5 ? normalize( q / vec2( storm_base_b.x, storm_base_b.y ) + vec2( 1.0e-4, 0.0 ) ) : vec2( 1.0, 0.0 );
					vec2 q2 = q + out_u * 0.3;
					float hang2 = 0.6 * textureLod( cloud_noise3d, vec3( q2 / 17.0, 0.23 + ev ), 0.0 ).g
						+ 0.4 * mix( 0.5, textureLod( cloud_noise3d, vec3( q2 / 4.7 + vec2( 0.37, 0.11 ), 0.61 + ev * 2.0 ), 0.0 ).g, kb );
					tone *= 1.0 + clamp( ( hang - hang2 ) * 7.0, -0.5, 0.9 );
				}
				if( cloud_detail >= 3 )
				{
					// Mammatus: small pouches under the thick parts.
					float km = cl_keep( foot, 0.2 );
					if( km > 0.01 )
					{
						float mm = textureLod( cloud_noise3d, vec3( q / 2.1 + vec2( 0.13, 0.57 ), 0.83 + ev * 3.0 ), 0.0 ).g;
						tone *= 1.0 + km * 0.5 * ( smoothstep( 0.3, 0.75, mm ) - 0.5 ) * smoothstep( 2.0, 6.0, edge );
					}
				}
				// The rain core: darker, and smooth with the rain in the way.
				tone = mix( tone, 0.03 + 0.02 * na.r, rain * 0.75 );
				// Darkest round the updraught, where the wall cloud hangs: opposite the rain.
				if( storm_base_c.w < 0.5 )
				{
					vec2 qr = vec2( dot( storm_base_c.xy - storm_base_a.xy, storm_base_a.zw ), dot( storm_base_c.xy - storm_base_a.xy, vec2( -storm_base_a.w, storm_base_a.z ) ) ) * 0.001;
					tone *= mix( 0.7, 1.0, smoothstep( 1.0, 4.5, length( q - vec2( -qr.x, -qr.y * 0.54 ) ) ) );
				}
				// Toward its edge the cloud thins: lighter, and ragged scud under it. A line's
				// leading edge is its darkest part and stays so.
				float thin = lead ? 0.0 : 1.0 - smoothstep( 0.0, 3.5, edge );
				if( lead )
					tone *= mix( 0.55, 1.0, smoothstep( 0.0, 4.0, e ) );
				tone = mix( tone, 0.15 + 0.14 * nb.r, thin * 0.8 );
				// A low sun reaches under the edge on its own side.
				warm = dusk * smoothstep( -1.0, 1.5, sun_alt_deg ) * thin * smoothstep( 0.0, 0.8, dot( eye.xz, sun_u ) * 0.5 + 0.5 );
				base_a *= k * smoothstep( 0.02, 0.12, dh ) * smoothstep( 0.0, 0.014, above );
			}
		}
	}
	if( wall_a > 0.002 )
	{
		// The wall carries on where the base's shell ends: one cloud.
		tone = mix( wall_tone, tone, base_a );
		base_a = max( base_a, wall_a * smoothstep( 0.0, 0.014, above ) );
	}
	if( rain_a + base_a < 0.002 )
		return vec4( 0.0 );

	vec3 body = slate * tone;
	vec3 rain_col = slate * 0.085 * vec3( 0.96, 1.0, 1.06 );
	// Dusk: slate blue against the sky it hangs in; night: the sky's own colour, darker.
	body = mix( body, sky_lum * vec3( 0.14, 0.17, 0.255 ) * ( 0.22 + 4.5 * tone ), dusk );
	rain_col = mix( rain_col, sky_lum * vec3( 0.14, 0.17, 0.255 ) * 0.9, dusk );
	body = mix( body, cl_low_sun_color( sun_alt_deg + 1.0 ) * 0.8, clamp( warm, 0.0, 1.0 ) * 0.7 );
	float nightk = clamp( night_amount, 0.0, 0.98 );
	body = mix( body, sky_color * ( 0.35 + 2.2 * tone ), nightk );
	rain_col = mix( rain_col, sky_color * 0.55, nightk );
	if( flash > 0.0 )
		body += CL_FLASH_COLOR * ( flash * ( 0.25 + 2.5 * tone ) * mix( 0.12, 1.0, night_amount ) );
	// Aerial perspective, as the layers take it; the rain is hazier than cloud at its distance.
	float haze = 1.0 - exp( -( wall_a > 0.002 ? min( dist, wall_d ) : dist ) / ( 70.0 + 14.0 * h ) );
	haze = max( haze * 0.9, hazard_haze * 0.7 );
	body = mix( body, far_col, haze );
	float rhaze = 1.0 - exp( -( rain_d + 4.0 ) / 55.0 );
	rain_col = mix( rain_col, far_col, max( rhaze, hazard_haze * 0.7 ) );
	float a = rain_a + base_a * ( 1.0 - rain_a );
	return vec4( ( rain_col * rain_a + body * ( base_a * ( 1.0 - rain_a ) ) ) / max( a, 1.0e-4 ), a );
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
	bool flashing = sky_flash_a.w + sky_flash_b.w > 0.0005;
	vec4 tower = cl_tower_finish( tower_raw, tower_th, mu, sun_dir, sky_color, airlight, night_amount, flashing ? cl_flash( cam_pos, eye, 2.8 ) : 0.0 );
	bool tower_due = tower.a > 0.003;
	float tower_done = 0.0;     // the share of the tower already drawn, in front of the layers so far
	float tower_h = tower_th.x > 0.0 ? tower_th.y : 3.0;
	// The storm's dark base hangs in front of every layer and tower.
	if( storm_base_b.w > 0.001 )
	{
		vec4 sb = cl_storm_base( eye, cam_pos, sun_dir, sky_color, airlight, night_amount, flashing ? cl_flash( cam_pos, eye, 3.6 ) : 0.0 );
		acc += sb.rgb * sb.a;
		seen *= 1.0 - sb.a;
	}
	// From the lowest layer up, so that a pixel a low deck has closed skips the layers above
	// it (the same picture as drawing from the top down: "over" is associative).
	for( int slot = 0; slot < 3; slot++ )
	{
		if( seen < 0.025 )
			break;
		float lit_above = lit_slot[slot];
		vec4 la = cloud_layers_a[slot];
		float cover = clamp( la.w, 0.0, 1.0 );
		if( cover < 0.003 )
			continue;
		vec4 lb = cloud_layers_b[slot];
		int genus = int( la.x + 0.5 );
		int org = int( lb.x + 0.5 );
		float h_base = ( la.y - cloud_ground_y ) * 0.001;
		if( tower_due )
		{
			// The tower stands in front of every layer above where the ray meets it. Over a kilometre
			// either side of a layer it goes from behind to in front by shares: a veil of anvil that is
			// in front of a deck here and behind it there must not show a line where it changes.
			float front = 1.0 - smoothstep( h_base - 1.0, h_base + 1.0, tower_h );
			if( front > tower_done + 0.004 )
			{
				float ta = tower.a * ( front - tower_done ) / max( 1.0 - tower.a * tower_done, 0.05 );
				acc += tower.rgb * ( ta * seen );
				seen *= 1.0 - ta;
				tower_done = front;
				tower_due = front < 0.996;
				if( seen < 0.025 )
					break;
			}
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
		float way = sun_way.z > 0.001 ? cl_sun_way( slot, rel_km ) : 1.0;
		float sunlit = smoothstep( 0.0, 3.0, alt_c ) * way;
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
			float lit_low = smoothstep( 0.0, 0.9, alt_c ) * way;
			if( lit_low > 0.0 && shape.x * opacity * seen > 0.03 )
			{
				// Stretches of light and shadow, drawn out along the light.
				vec2 pw = base_km + rel_km;
				vec2 pl = vec2( dot( pw, sun_u ) * 0.035, dot( pw, vec2( -sun_u.y, sun_u.x ) ) * 0.16 );
				// A closed deck is lit from its open edge, and that the weather toward the sun knows.
				float open = open_below * mix( 1.0, mix( 0.45, 0.9 * way, sun_way.w * sun_way.z ), smoothstep( 0.8, 1.0, cover ) );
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
		body = mix( body, storm_cloud_color, max( clouds_weight, hazard_storm ) * 0.82 * low );
		body *= 1.0 - max( clouds_weight, hazard_storm ) * 0.35 * shape.y * low;
		// A storm look: the whole underside darker still (slate, not lilac).
		body *= 1.0 - hazard_storm * 0.4 * low;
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
		// Lightning lights the decks round the storm too: their thin parts most.
		if( flashing )
			body += CL_FLASH_COLOR * ( cl_flash( cam_pos, eye, 3.6 ) * mix( 0.5, 0.2, shape.y ) * ( 1.0 - 0.7 * ice ) * ( 1.0 - 0.6 * haze ) * mix( 0.12, 1.0, night_amount ) );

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
		float ta = tower.a * ( 1.0 - tower_done ) / max( 1.0 - tower.a * tower_done, 0.05 );
		acc += tower.rgb * ( ta * seen );
		seen *= 1.0 - ta;
	}
	return col * seen + acc + halo;
}
