// F-042 slice 6a (plans/CLOUD_TYPES_PLAN.md): where the cloud deck's shadow falls on the ground.
//
// Drawn by core/env/cloud_shadow_map.gd into a 256 x 256 SubViewport (a ColorRect with this
// shader), once in a while: R = how much of the sun the clouds above that spot take, 0 (lit) to 1
// (a closed cloud). A texel is a spot on the ground in an 8 km window round the camera; the cloud
// that shades it is where the sun's ray meets the layer: xz + L.xz / L.y * height.
//
// It draws the SAME clouds as the sky: the per-genus cover functions are the sky's own
// (core/env/sky_clouds_cover.gdshaderinc, on the same noise, core/env/sky_noise_value.gdshaderinc),
// given the layer's point on its shell minus the layer's drift, exactly as clouds_layered() does
// in sky_clouds.gdshaderinc. Low and mid layers and the convective cells only: ice cloud casts
// no shadow in this slice. Layers combine as 1 - prod( 1 - a ).
//
// The cross-wind scaling of Sc / Ac pivots on the camera in the sky; here on the window's centre,
// which is within one texel (31 m) of it.
//
// The output is written raw (no colour conversion: the viewport is not HDR and the readers sample
// it with no source_color hint), so R is a plain linear amount.
shader_type canvas_item;

// The deck, exactly the uniforms CloudSkyDriver pushes to the sky material.
uniform vec4 cloud_layers_a[3];     // ( genus id, base y, top y, cover ); y = world metres
uniform vec4 cloud_layers_b[3];     // ( organisation id, seed 0..1, 0, 0 )
uniform vec4 cloud_cells_a[8];      // ( x, z, base y, top y ), world metres
uniform vec4 cloud_cells_b[8];      // ( radius, anvil base y, anvil radius, maturity )
uniform vec4 cloud_cells_c[8];      // ( genus id, seed 0..1, 0, 0 )
uniform int cloud_cell_count = 0;
uniform vec2 cloud_layer_drift_m[3]; // accumulated drift, metres ( x east, z south ), per etage
uniform float cloud_ground_y = 0.0;
uniform float cirrus_direction = 0.2; // the wind's bearing, as the sky reads it
// The window and the sun.
uniform vec2 win_centre = vec2( 0.0 );  // world x, z of the window's middle, metres
uniform float win_extent = 8000.0;      // the window's side, metres
uniform vec3 sun_dir = vec3( 0.0, 1.0, 0.0 ); // toward the sun, world

// Mirrors, pinned by cloud_shadow_selftest, which reads this file and the ones it mirrors.
// mirror of CloudShadowMath.TEX_PX
const float CLS_TEX_PX = 256.0;
// mirror of CloudShadowMath.MIN_SUN_Y: the sun's height is never taken lower than this
const float CLS_MIN_SUN_Y = 0.03;
// mirror of CL_TW_FIELD_COVER in sky_clouds.gdshaderinc: a broken TCu / Cb deck keeps this share
const float CLS_FIELD_COVER = 0.25;
// mirror of CL_TW_R_TCU and CL_TW_R_CB: the drawn radius of a tower as a share of its cell's
const float CLS_R_TCU = 0.62;
const float CLS_R_CB = 0.85;
// mirror of CL_TW_ANVIL_SHIFT: the anvil sits downwind of its tower by this share of its radius
const float CLS_ANVIL_SHIFT = 0.3;
const float CLS_TAU = 6.28318530718;

#include "res://core/env/sky_noise_value.gdshaderinc"
#include "res://core/env/sky_clouds_cover.gdshaderinc"

void fragment()
{
	// The ground spot of this texel ( the rect's UV runs 0..1, y down = +z, south ).
	vec2 xz = win_centre + ( UV - vec2( 0.5 ) ) * win_extent;
	vec2 slope = sun_dir.xz / max( sun_dir.y, CLS_MIN_SUN_Y );
	// One texel in km: the footprint the octaves fade by.
	float foot = win_extent / ( CLS_TEX_PX * 1000.0 );
	vec2 centre_km = win_centre * 0.001;
	float wind_ang = cirrus_direction * CLS_TAU;
	vec2 wind_u = vec2( sin( wind_ang ), -cos( wind_ang ) );

	float open = 1.0;       // the share of the sun that gets through every layer so far
	for( int slot = 0; slot < 3; slot++ )
	{
		vec4 la = cloud_layers_a[slot];
		float cover = clamp( la.w, 0.0, 1.0 );
		if( cover < 0.01 )
			continue;
		int genus = int( la.x + 0.5 );
		int etage = cl_etage( genus );
		if( etage > 1 )
			continue;
		int org = int( cloud_layers_b[slot].x + 0.5 );
		float h_m = max( la.y - cloud_ground_y, 0.0 );
		float thick = max( ( la.z - la.y ) * 0.001, 0.05 );
		vec2 drift_km = cloud_layer_drift_m[etage] * CL_DRIFT_KM;
		// Where the sun's ray through this spot meets the layer's base, in km, less the drift:
		// the sky's p = base_km + rel_km for the same point of the shell.
		vec2 w_km = ( xz + slope * h_m ) * 0.001;
		vec2 p = w_km - drift_km;
		vec2 base_km = centre_km - drift_km;
		vec2 rel_km = w_km - centre_km;

		vec3 shape = vec3( 0.0 );
		if( genus == CL_GENUS_CU || genus == CL_GENUS_TCU || genus == CL_GENUS_CB )
		{
			float heavy = ( genus == CL_GENUS_CU && org != CL_ORG_TOWERS ) ? 0.0 : 1.0;
			float field_cover = cover;
			if( genus != CL_GENUS_CU && cloud_cell_count > 0 )
			{
				float closed = smoothstep( 0.75, 1.0, cover );
				heavy = closed;
				field_cover = cover * mix( CLS_FIELD_COVER, 1.0, closed );
			}
			float lift = min( thick * 0.5, mix( 0.35, 1.2, heavy ) );
			vec2 p1 = ( xz + slope * ( h_m + lift * 1000.0 ) ) * 0.001 - drift_km;
			shape = cl_cumulus( p, p1, field_cover, foot, heavy );
		}
		else if( genus == CL_GENUS_SC )
		{
			float across = org == CL_ORG_ROLLS ? 0.4 : ( org == CL_ORG_SHEET ? 0.65 : 0.8 );
			shape = cl_stratocumulus( p, cl_aniso( rel_km, base_km, wind_u, across ), cover, foot,
				org == CL_ORG_SHEET ? 1.0 : 0.3 );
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
				mix( 0.2, 0.3, lumpy ), lumpy );
		}
		else if( genus == CL_GENUS_AS )
		{
			shape = cl_veil_sheet( p, p, cover, foot, 0.0 );
		}
		else
		{
			continue;
		}
		open *= 1.0 - clamp( shape.x, 0.0, 1.0 ) * cl_opacity( genus );
	}

	// The convective cells: a soft disc each (the tower, and its anvil when it has one), seen
	// along the sun's ray at the height they stand at.
	for( int i = 0; i < 8; i++ )
	{
		if( i >= cloud_cell_count )
			break;
		vec4 a = cloud_cells_a[i];
		vec4 b = cloud_cells_b[i];
		int genus = int( cloud_cells_c[i].x + 0.5 );
		float r = b.x * ( genus == CL_GENUS_CB ? CLS_R_CB : CLS_R_TCU );
		if( r > 20.0 && a.w > a.z + 50.0 )
		{
			vec2 w = xz + slope * max( a.z - cloud_ground_y, 0.0 );
			float al = 0.9 * ( 1.0 - smoothstep( 0.8 * r, r, length( w - a.xy ) ) );
			open *= 1.0 - al;
		}
		if( abs( b.y ) > 0.001 && b.z > 200.0 )
		{
			vec2 ca = a.xy + wind_u * ( b.z * CLS_ANVIL_SHIFT );
			vec2 w2 = xz + slope * max( b.y - cloud_ground_y, 0.0 );
			float aa = 0.75 * ( 1.0 - smoothstep( 0.7 * b.z, b.z, length( w2 - ca ) ) );
			open *= 1.0 - aa;
		}
	}

	COLOR = vec4( clamp( 1.0 - open, 0.0, 1.0 ), 0.0, 0.0, 1.0 );
}
