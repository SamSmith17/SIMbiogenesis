// F-047 slice 5: how much of a low sun's light gets to each cloud layer, on a small map round the camera.
//
// x = km toward the sun, y = km to the right of that (SPM_HALF_KM each way); R, G, B = the three layers of
// the deck, 1 = all of it. The light is followed back toward the sun over a round Earth, past the clouds the
// weather has out there and the mountains. core/env/sun_path_math.gd is the same in GDScript and its selftest
// reads the constants here. Drawn by core/env/sun_path.gd, read by clouds_layered.
shader_type canvas_item;
render_mode blend_disabled;

uniform vec4 layer_h = vec4( 1.0, 3.0, 8.0, 0.0 );   // the layers' bases over the site's ground, km
uniform float sun_alt_deg = 0.0;
uniform vec2 sun_u = vec2( 0.0, 1.0 );               // toward the sun over the ground ( east, south )
uniform vec4 way[4];                                 // ( km off, low, mid, high cover 0..1 )
uniform float way_known = 0.0;
uniform sampler2D far_tex : repeat_disable, filter_linear;  // the ground's height above the sea, km
uniform float far_half_km = 0.0;                     // 0 = none
uniform float ground_km = 0.0;                       // the site's ground above the sea
uniform vec2 cam_km = vec2( 0.0 );

// mirrors of SunPathMath
const float SPM_R_KM = 6371.0;
const float SPM_HALF_KM = 200.0;
const float SPM_STEP_KM = 6.0;
const int SPM_STEPS = 64;
const vec2 SPM_LOW = vec2( -99.0, 2.4 );
const vec2 SPM_MID = vec2( 3.0, 6.0 );
const vec2 SPM_HIGH = vec2( 7.5, 11.0 );
const float SPM_BAND_SOFT_KM = 0.4;
const float SPM_REACH_LOW_KM = 14.0;
const float SPM_REACH_MID_KM = 22.0;
const float SPM_REACH_HIGH_KM = 170.0;
const vec2 SPM_NEAR_KM = vec2( 25.0, 75.0 );
const float SPM_SUN_HALF_RAD = 0.00465;
const float SPM_EDGE_KM = 0.12;

vec3 band( vec3 z, vec2 b )
{
	return smoothstep( vec3( b.x - SPM_BAND_SOFT_KM ), vec3( b.x + SPM_BAND_SOFT_KM ), z )
		* ( vec3( 1.0 ) - smoothstep( vec3( b.y - SPM_BAND_SOFT_KM ), vec3( b.y + SPM_BAND_SOFT_KM ), z ) );
}

vec3 cover_at( float d )
{
	if( d <= SPM_NEAR_KM.x )
		return vec3( 0.0 );
	vec3 c = way[0].yzw;
	for( int i = 1; i < 4; i++ )
		c = mix( c, way[i].yzw, smoothstep( 0.0, 1.0, ( d - way[i - 1].x ) / max( way[i].x - way[i - 1].x, 1.0 ) ) );
	return c * smoothstep( SPM_NEAR_KM.x, SPM_NEAR_KM.y, d );
}

void fragment()
{
	vec2 at = ( UV - 0.5 ) * 2.0 * SPM_HALF_KM;
	vec2 right = vec2( -sun_u.y, sun_u.x );
	float slope = tan( radians( sun_alt_deg + degrees( at.x / SPM_R_KM ) ) );
	vec3 tau = vec3( 0.0 );
	vec3 open = vec3( 1.0 );
	for( int i = 0; i < SPM_STEPS; i++ )
	{
		float d = ( float( i ) + 0.5 ) * SPM_STEP_KM;
		vec3 z = layer_h.xyz + d * slope + d * d / ( 2.0 * SPM_R_KM );
		if( way_known > 0.0 )
		{
			vec3 c = cover_at( at.x + d );
			vec3 k = c / ( ( vec3( 1.15 ) - c ) * 4.0 * vec3( SPM_REACH_LOW_KM, SPM_REACH_MID_KM, SPM_REACH_HIGH_KM ) );
			tau += ( band( z, SPM_LOW ) * k.x + band( z, SPM_MID ) * k.y + band( z, SPM_HIGH ) * k.z ) * SPM_STEP_KM;
		}
		if( far_half_km > 0.0 )
		{
			vec2 p = cam_km + sun_u * ( at.x + d ) + right * at.y;
			vec2 uv = p / ( 2.0 * far_half_km ) + 0.5;
			if( all( greaterThan( uv, vec2( 0.0 ) ) ) && all( lessThan( uv, vec2( 1.0 ) ) ) )
			{
				float g = textureLod( far_tex, uv, 0.0 ).r - ground_km;
				if( g > 0.0 )
				{
					float w = d * SPM_SUN_HALF_RAD + SPM_EDGE_KM;
					open = min( open, smoothstep( vec3( -w ), vec3( w ), z - g ) );
				}
			}
		}
	}
	COLOR = vec4( mix( vec3( 1.0 ), exp( -tau ), way_known ) * open, 1.0 );
}
