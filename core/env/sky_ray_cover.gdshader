// F-047 slice 4: sun rays, pass 1 of 2. How closed the sky is in each direction round the sun.
//
// The picture is polar: x = the angle round the sun (0..1 = a whole turn, 0 = straight up from it),
// y = the angular distance from it (0 at the sun, 1 = SRY_MAX_DEG out). core/env/sky_rays.gd draws
// it into a small SubViewport with the deck the sky holds; sky_ray_map.gdshader then runs the
// shade outward from the sun. The clouds are the sky's own (cloud_layer_alpha.gdshaderinc).
shader_type canvas_item;

uniform vec4 cloud_layers_a[3];
uniform vec4 cloud_layers_b[3];
uniform vec4 cloud_cells_a[8];
uniform vec4 cloud_cells_b[8];
uniform vec4 cloud_cells_c[8];
uniform int cloud_cell_count = 0;
uniform vec2 cloud_wave_tune = vec2( 1.0, 1.0 );
uniform vec2 cloud_layer_drift_m[3];
uniform float cloud_ground_y = 0.0;
uniform float cirrus_direction = 0.2;
global uniform float cloud_evolve_km;
uniform vec3 cam_pos = vec3( 0.0 );
uniform vec3 sun_dir = vec3( 0.0, 1.0, 0.0 );
// The skyline: its height over level in degrees, by bearing from north ( FarTerrain ); ridge = how much it counts.
uniform sampler2D skyline_tex : repeat_enable, filter_linear;
uniform float ridge = 0.0;

#include "res://core/env/sky_noise_value.gdshaderinc"
#include "res://core/env/sky_clouds_cover.gdshaderinc"
#include "res://core/env/cloud_layer_alpha.gdshaderinc"
#include "res://core/env/sky_ray_polar.gdshaderinc"

// A texel of this picture, radians: the clouds' fine octaves fade by it.
const float SRC_TEXEL_RAD = 0.009;
// Clouds past the horizon still stand in the way of a sun that has set: what lies a degree under
// the horizon is taken this far off, km.
const float SRC_BEYOND_KM = 120.0;
const float SRC_BEYOND_KM_PER_DEG = 70.0;

void fragment()
{
	vec3 eye = sry_dir( UV, sun_dir );
	float mu = eye.y;
	vec2 cam_km = cam_pos.xz * 0.001;
	float cam_h = max( ( cam_pos.y - cloud_ground_y ) * 0.001, 0.0 );
	float wind_ang = cirrus_direction * 6.28318530718;
	vec2 wind_u = vec2( sin( wind_ang ), -cos( wind_ang ) );
	float alt_deg = degrees( asin( clamp( sun_dir.y, -1.0, 1.0 ) ) );
	float el_deg = degrees( asin( clamp( mu, -1.0, 1.0 ) ) );
	// Under the horizon: the clouds past it while the sun is down there too, else the horizon's own.
	float past = el_deg < 0.0 ? 1.0 - smoothstep( -1.0, 0.5, alt_deg ) : 0.0;

	float open = 1.0;
	for( int slot = 0; slot < 3; slot++ )
	{
		vec4 la = cloud_layers_a[slot];
		vec4 lb = cloud_layers_b[slot];
		if( la.w < 0.003 )
			continue;
		float h = ( la.y - cloud_ground_y ) * 0.001;
		float dh = h - cam_h;
		if( dh <= 0.02 )
			continue;
		float t = el_deg < 0.0 ? cl_shell_t( 0.0, cam_h, h ) : cl_shell_t( mu, cam_h, h );
		float mu_s = sqrt( max( mu, 0.0 ) * max( mu, 0.0 ) + 2.0 * dh / CL_EARTH_R_KM );
		if( el_deg < 0.0 )
			t = mix( t, max( t, SRC_BEYOND_KM ) - max( el_deg, -6.0 ) * SRC_BEYOND_KM_PER_DEG, past );
		vec2 rel_km = eye.xz / max( length( eye.xz ), 0.001 ) * t * sqrt( max( 1.0 - mu * mu, 0.0 ) );
		// Softer than a true footprint: a far row of clouds must still throw its separate shafts.
		float foot = t * SRC_TEXEL_RAD / max( mu_s, 0.12 ) * 0.5;
		float morph = clamp( lb.w, 0.0, 1.0 );
		int zb = int( lb.z + 0.5 );
		vec2 cv = morph > 0.003 ? cl_morph_covers( la.w, morph ) : vec2( clamp( la.w, 0.0, 1.0 ), 0.0 );
		float thick = max( ( la.z - la.y ) * 0.001, 0.05 );
		for( int k = 0; k < ( morph > 0.003 ? 2 : 1 ); k++ )
		{
			int genus = k == 0 ? int( la.x + 0.5 ) : zb % 16;
			int org = k == 0 ? int( lb.x + 0.5 ) : zb / 16;
			float cover = k == 0 ? cv.x : cv.y;
			int etage = cl_etage( genus );
			// Ice cloud lets the sun through.
			if( etage > 1 || genus == 0 || cover < 0.003 )
				continue;
			float a = cloud_layer_alpha( genus, org, cover, lb.y, cam_km + rel_km, foot,
				cloud_layer_drift_m[etage] * CL_DRIFT_KM, cam_km, wind_u, cloud_wave_tune );
			open *= 1.0 - a * clamp( 1.0 - exp( -1.6 * thick ), 0.45, 0.95 );
		}
	}

	// The convective cells, as columns (and their anvils as discs).
	float hz = length( eye.xz );
	if( hz > 0.02 && el_deg > 0.0 )
	{
		vec2 u = eye.xz / hz;
		for( int i = 0; i < 8; i++ )
		{
			if( i >= cloud_cell_count )
				break;
			vec4 a = cloud_cells_a[i];
			vec4 b = cloud_cells_b[i];
			float r = b.x * 0.75;
			float life = cloud_cells_c[i].z;
			vec2 q = a.xy - cam_pos.xz;
			float along = dot( q, u );
			if( r > 20.0 && along > r )
			{
				float off = abs( dot( q, vec2( -u.y, u.x ) ) );
				float y = cam_pos.y + along * mu / hz;
				float in_h = smoothstep( a.z - 200.0, a.z + 200.0, y ) * ( 1.0 - smoothstep( a.w - 900.0, a.w, y ) );
				open *= 1.0 - 0.95 * in_h * ( 1.0 - smoothstep( 0.7 * r, r, off ) ) * ( 1.0 - clamp( life, 0.0, 1.0 ) );
			}
			if( abs( b.y ) > 0.001 && b.z > 200.0 && b.y > cam_pos.y )
			{
				vec2 at = u * ( ( b.y - cam_pos.y ) * hz / max( mu, 0.005 ) );
				float d = length( at - q - wind_u * b.z * 0.45 );
				open *= 1.0 - 0.6 * ( 1.0 - smoothstep( 0.6 * b.z, b.z, d ) ) * ( 2.0 - clamp( life, 1.0, 2.0 ) );
			}
		}
	}
	// Mountains stand in the light too: every way that ends on one.
	if( ridge > 0.0 )
	{
		float sky_deg = textureLod( skyline_tex, vec2( atan( eye.x, -eye.z ) / 6.28318530718 + 0.001953, 0.5 ), 0.0 ).r;
		open *= 1.0 - ridge * ( 1.0 - smoothstep( -0.3, 0.3, el_deg - sky_deg ) ) * smoothstep( 0.1, 0.8, sky_deg );
	}
	COLOR = vec4( clamp( 1.0 - open, 0.0, 1.0 ), 0.0, 0.0, 1.0 );
}
