// F-042 slices 6a / 6b (plans/CLOUD_TYPES_PLAN.md): where the cloud deck's shadow falls on the ground.
//
// Drawn by core/env/cloud_shadow_map.gd into a 256 x 256 SubViewport (a ColorRect with this
// shader), once in a while: R = the share of its light a spot loses to the clouds above it, 0 (in
// the sun) to about 0.9 (under a thick cloud). A texel is a spot on the ground in an 8 km window
// round the camera; the cloud that shades it is where the sun's ray meets the layer:
// xz + L.xz / L.y * height.
//
// It draws the SAME clouds as the sky: the per-genus cover functions are the sky's own
// (core/env/sky_clouds_cover.gdshaderinc, on the same noise, core/env/sky_noise_value.gdshaderinc),
// given the layer's point on its shell minus the layer's drift, exactly as clouds_layered() does
// in sky_clouds.gdshaderinc. Low and mid layers and the convective cells only: ice cloud casts
// no shadow. Layers combine as 1 - prod( 1 - a ).
//
// The look (6b):
//   * SOFT EDGES THAT GROW WITH HEIGHT. The sun is a disc 0.53 degrees across, so a cloud edge at
//     height h casts a penumbra h x 0.0093 / sin( altitude ) wide (9 m from 1 km, 60 m from 4 km at
//     a 40 degree sun). Each layer is the mean of four taps a penumbra apart, and its fine octaves
//     fade at that size. A low cumulus keeps a crisp edge, altocumulus a soft one.
//   * HOW DARK. A thin cloud lets most of the light through as diffuse light; a thick one little.
//     cls_block() is that share by depth and type (mirrored by CloudShadowMath.block).
//   * ONE CUMULUS SHADOW. The sky draws a cumulus from two taps (its base, and a narrower outline
//     part-way up). Projected along a low sun from their own heights they landed apart and one
//     cloud cast two shadows; here both are taken at one height, half-way between.
//   * A TOWER'S WHOLE HEIGHT. A convective cell shades every spot whose sun ray passes its column
//     anywhere between its base and its top, so a low sun gives a long shadow.
//
// The cross-wind scaling of Sc / Ac pivots on the camera in the sky; here on the window's centre,
// which is within one texel (31 m) of it.
//
// The output is written raw (no colour conversion: the viewport is not HDR and the readers sample
// it with no source_color hint), so R is a plain linear amount.
shader_type canvas_item;

// The deck, exactly the uniforms CloudSkyDriver pushes to the sky material.
uniform vec4 cloud_layers_a[3];     // ( genus id, base y, top y, cover ); y = world metres
uniform vec4 cloud_layers_b[3];     // ( organisation id, towers 0..1, second type, morph toward it 0..1 )
uniform vec4 cloud_cells_a[8];      // ( x, z, base y, top y ), world metres
uniform vec4 cloud_cells_b[8];      // ( radius, anvil base y, anvil radius, maturity )
uniform vec4 cloud_cells_c[8];      // ( genus id, seed 0..1, 0, 0 )
uniform int cloud_cell_count = 0;
uniform vec2 cloud_wave_tune = vec2( 1.0, 1.0 ); // wave clouds: strength, closeness
uniform vec2 cloud_layer_drift_m[3]; // accumulated drift, metres ( x east, z south ), per etage
uniform float cloud_ground_y = 0.0;
uniform float cirrus_direction = 0.2; // the wind's bearing, as the sky reads it
global uniform float cloud_evolve_km;  // the shapes' own clock, as the sky reads it
// The window and the sun.
uniform vec2 win_centre = vec2( 0.0 );  // world x, z of the window's middle, metres
uniform float win_extent = 8000.0;      // the window's side, metres
uniform vec3 sun_dir = vec3( 0.0, 1.0, 0.0 ); // toward the sun, world

// Mirrors, pinned by cloud_shadow_selftest, which reads this file and the ones it mirrors.
// mirror of CloudShadowMath.TEX_PX
const float CLS_TEX_PX = 256.0;
// mirror of CloudShadowMath.MIN_SUN_Y: the sun's height is never taken lower than this
const float CLS_MIN_SUN_Y = 0.03;
// mirror of CL_TW_R_TCU and CL_TW_R_CB: the drawn radius of a tower as a share of its cell's
const float CLS_R_TCU = 0.62;
const float CLS_R_CB = 0.85;
// mirror of CL_TW_ANVIL_SHIFT: the anvil sits downwind of its tower by this share of its radius
const float CLS_ANVIL_SHIFT = 0.3;
// mirror of CloudShadowMath.BLOCK_K / _MIN / _MAX: light lost under a cloud, by its depth in km
const float CLS_BLOCK_K = 1.6;
const float CLS_BLOCK_MIN = 0.35;
const float CLS_BLOCK_MAX = 0.9;
// mirror of CloudShadowMath.BLOCK_AS / _AC / _ST: sheets that pass more light than their depth says
const float CLS_BLOCK_AS = 0.65;
const float CLS_BLOCK_AC = 0.75;
const float CLS_BLOCK_ST = 0.8;
// mirror of CloudShadowMath.BLOCK_TOWER / _ANVIL: a convective column, and its ice anvil
const float CLS_BLOCK_TOWER = 0.9;
const float CLS_BLOCK_ANVIL = 0.6;
// mirror of CloudShadowMath.SUN_RAD: the sun's angular diameter, radians
const float CLS_SUN_RAD = 0.0093;
// mirror of CloudShadowMath.PEN_GAIN / PEN_MAX_M / PEN_MIN_SUN_Y: the penumbra's width
const float CLS_PEN_GAIN = 2.0;
const float CLS_PEN_MAX_M = 400.0;
const float CLS_PEN_MIN_SUN_Y = 0.1;
const float CLS_TAU = 6.28318530718;

#include "res://core/env/sky_noise_value.gdshaderinc"
#include "res://core/env/sky_clouds_cover.gdshaderinc"

// The share of its light the ground loses under a closed cloud of this type and depth.
float cls_block( int genus, float thick_km )
{
	float b = clamp( 1.0 - exp( -CLS_BLOCK_K * thick_km ), CLS_BLOCK_MIN, CLS_BLOCK_MAX );
	if( genus == CL_GENUS_AS ) b *= CLS_BLOCK_AS;
	if( genus == CL_GENUS_AC ) b *= CLS_BLOCK_AC;
	if( genus == CL_GENUS_ST ) b *= CLS_BLOCK_ST;
	return b;
}

// The penumbra a cloud edge at this height casts, metres.
float cls_penumbra_m( float h_m )
{
	return clamp( h_m * CLS_SUN_RAD * CLS_PEN_GAIN / max( sun_dir.y, CLS_PEN_MIN_SUN_Y ), 0.0, CLS_PEN_MAX_M );
}

// How much of the sky layer `slot` closes over the ground spot `xz` ( 0..1, its opacity in it ).
// h_m = the height the sun's ray is met at; foot = the footprint the fine octaves fade by, km.
float cls_layer( int genus, int org, float cover, float towers, vec2 xz, vec2 slope, float h_m,
		float foot, vec2 drift_km, vec2 centre_km, vec2 wind_u )
{
	// Where the sun's ray through this spot meets the layer, in km, less the drift: the sky's
	// p = base_km + rel_km for the same point of the shell.
	vec2 w_km = ( xz + slope * h_m ) * 0.001;
	vec2 p = w_km - drift_km;
	vec2 base_km = centre_km - drift_km;
	vec2 rel_km = w_km - centre_km;
	vec3 shape = vec3( 0.0 );
	vec4 wv = CL_NO_WAVE;
	if( org == CL_ORG_WAVES )
		wv = cl_wave( w_km, p, wind_u, cl_wave_len( genus ), foot, cloud_wave_tune );
	if( genus == CL_GENUS_CU || genus == CL_GENUS_TCU || genus == CL_GENUS_CB )
	{
		float heavy = cl_heavy( genus, org, cover, towers );
		float field_cover = genus == CL_GENUS_CU ? cover : cover * cl_tower_field( cover, towers );
		// Both of the sky's taps at ONE height (see the header): one cloud, one shadow.
		shape = cl_cumulus( p, p, field_cover, foot, heavy );
	}
	else if( genus == CL_GENUS_SC )
	{
		float across = org == CL_ORG_ROLLS ? 0.4 : ( org == CL_ORG_SHEET ? 0.65 : 0.8 );
		shape = cl_stratocumulus( p, cl_aniso( rel_km, base_km, wind_u, across ), cover, foot,
			org == CL_ORG_SHEET ? 1.0 : 0.3, wv );
	}
	else if( genus == CL_GENUS_ST )
	{
		shape = cl_stratus( p, cover, foot );
	}
	else if( genus == CL_GENUS_NS )
	{
		shape = cl_nimbostratus( p, cover, foot );
	}
	else if( genus == CL_GENUS_AC )
	{
		float lumpy = org == CL_ORG_TOWERS ? 1.0 : 0.0;
		float across = ( org == CL_ORG_ROLLS || org == CL_ORG_STREAKS ) ? 0.45 : 1.0;
		shape = cl_cellular( p, cl_aniso( rel_km, base_km, wind_u, across ), cover, foot,
			mix( 0.2, 0.3, lumpy ), lumpy, wv );
	}
	else if( genus == CL_GENUS_AS )
	{
		shape = cl_veil_sheet( p, p, cover, foot, 0.0, wv );
	}
	return clamp( shape.x, 0.0, 1.0 ) * cl_opacity( genus ) * cl_faint( cover );
}

void fragment()
{
	// The ground spot of this texel ( the rect's UV runs 0..1, y down = +z, south ).
	vec2 xz = win_centre + ( UV - vec2( 0.5 ) ) * win_extent;
	vec2 slope = sun_dir.xz / max( sun_dir.y, CLS_MIN_SUN_Y );
	float texel_m = win_extent / CLS_TEX_PX;
	vec2 centre_km = win_centre * 0.001;
	float wind_ang = cirrus_direction * CLS_TAU;
	vec2 wind_u = vec2( sin( wind_ang ), -cos( wind_ang ) );

	float open = 1.0;       // the share of the light that gets through every layer so far
	for( int slot = 0; slot < 3; slot++ )
	{
		vec4 la = cloud_layers_a[slot];
		vec4 lb = cloud_layers_b[slot];
		if( la.w < 0.003 )
			continue;
		float thick = max( ( la.z - la.y ) * 0.001, 0.05 );
		// A layer on its way to another type holds both: the second one's turn comes with the
		// morph, each at its own cover.
		float morph = clamp( lb.w, 0.0, 1.0 );
		int zb = int( lb.z + 0.5 );
		vec2 cv = morph > 0.003 ? cl_morph_covers( la.w, morph ) : vec2( clamp( la.w, 0.0, 1.0 ), 0.0 );
		for( int k = 0; k < ( morph > 0.003 ? 2 : 1 ); k++ )
		{
			int genus = k == 0 ? int( la.x + 0.5 ) : zb % 16;
			int org = k == 0 ? int( lb.x + 0.5 ) : zb / 16;
			float cover = k == 0 ? cv.x : cv.y;
			int etage = cl_etage( genus );
			if( etage > 1 || genus == 0 || cover < 0.003 )
				continue;
			float h_m = max( la.y - cloud_ground_y, 0.0 );
			vec2 drift_km = cloud_layer_drift_m[etage] * CL_DRIFT_KM;
			if( genus == CL_GENUS_CU || genus == CL_GENUS_TCU || genus == CL_GENUS_CB )
			{
				// Half-way between the sky's two taps (its `lift`, in cl_look).
				h_m += min( thick * 0.5, mix( 0.35, 1.2, cl_heavy( genus, org, cover, lb.y ) ) ) * 500.0;
			}
			// The penumbra: four taps half of it out (never under half a texel, which smooths the
			// texel grid too), and the octaves finer than it faded.
			float pen = cls_penumbra_m( h_m );
			float r = max( pen, texel_m ) * 0.5;
			float foot = max( pen, texel_m ) * 0.001;
			float a = 0.0;
			a += cls_layer( genus, org, cover, lb.y, xz + r * vec2( 0.92, 0.38 ), slope, h_m, foot, drift_km, centre_km, wind_u );
			a += cls_layer( genus, org, cover, lb.y, xz + r * vec2( -0.38, 0.92 ), slope, h_m, foot, drift_km, centre_km, wind_u );
			a += cls_layer( genus, org, cover, lb.y, xz + r * vec2( -0.92, -0.38 ), slope, h_m, foot, drift_km, centre_km, wind_u );
			a += cls_layer( genus, org, cover, lb.y, xz + r * vec2( 0.38, -0.92 ), slope, h_m, foot, drift_km, centre_km, wind_u );
			open *= 1.0 - 0.25 * a * cls_block( genus, thick );
		}
	}

	// The convective cells. A spot is shaded when its sun ray passes the tower's column anywhere
	// between its base and its top: the nearest the ray comes to the axis over that span.
	float sl2 = dot( slope, slope );
	for( int i = 0; i < 8; i++ )
	{
		if( i >= cloud_cell_count )
			break;
		vec4 a = cloud_cells_a[i];
		vec4 b = cloud_cells_b[i];
		int genus = int( cloud_cells_c[i].x + 0.5 );
		float r = b.x * ( genus == CL_GENUS_CB ? CLS_R_CB : CLS_R_TCU );
		float hb = max( a.z - cloud_ground_y, 0.0 );
		float ht = max( a.w - cloud_ground_y, hb );
		if( r > 20.0 && ht > hb + 50.0 )
		{
			vec2 q = xz - a.xy;
			float h_near = sl2 > 1e-6 ? clamp( -dot( q, slope ) / sl2, hb, ht ) : hb;
			float d = length( q + slope * h_near );
			// A cumulus tower narrows toward its top; its edge is as soft as its height makes it.
			float up = ( h_near - hb ) / ( ht - hb );
			float rr = r * ( genus == CL_GENUS_CB ? 1.0 : mix( 1.0, 0.7, up ) );
			float soft = max( 0.2 * rr, cls_penumbra_m( h_near ) );
			float al = 1.0 - smoothstep( rr - soft, rr, d );
			open *= 1.0 - CLS_BLOCK_TOWER * al;
		}
		if( abs( b.y ) > 0.001 && b.z > 200.0 )
		{
			vec2 ca = a.xy + wind_u * ( b.z * CLS_ANVIL_SHIFT );
			float ha = max( b.y - cloud_ground_y, 0.0 );
			vec2 w2 = xz + slope * ha;
			float soft2 = max( 0.3 * b.z, cls_penumbra_m( ha ) );
			float aa = 1.0 - smoothstep( b.z - soft2, b.z, length( w2 - ca ) );
			open *= 1.0 - CLS_BLOCK_ANVIL * aa;
		}
	}

	COLOR = vec4( clamp( 1.0 - open, 0.0, 1.0 ), 0.0, 0.0, 1.0 );
}
