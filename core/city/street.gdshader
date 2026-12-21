shader_type spatial;
// The mapped streets (F-058 phase 3a): asphalt, kerbs and dirt as vertex colours (StreetRibbon),
// lit like the ground round them. Plain on purpose: markings, wear and wet roads are phase 3b's.

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/env/cloud_shadow.gdshaderinc"

uniform float roughness_base : hint_range( 0.0, 1.0 ) = 0.9;
// A little grain so a long street does not read as one flat colour.
uniform float grain : hint_range( 0.0, 0.3 ) = 0.06;

varying vec3 v_world_pos;
varying vec3 v_col;

float st_hash( vec2 p ) {
	vec3 p3 = fract( vec3( p.xyx ) * 0.1031 );
	p3 += dot( p3, p3.yzx + 33.33 );
	return fract( ( p3.x + p3.y ) * p3.z );
}

float st_noise( vec2 p ) {
	vec2 i = floor( p );
	vec2 f = fract( p );
	vec2 u = f * f * ( 3.0 - 2.0 * f );
	return mix( mix( st_hash( i ), st_hash( i + vec2( 1.0, 0.0 ) ), u.x ),
		mix( st_hash( i + vec2( 0.0, 1.0 ) ), st_hash( i + vec2( 1.0, 1.0 ) ), u.x ), u.y );
}

void vertex() {
	v_world_pos = ( MODEL_MATRIX * vec4( VERTEX, 1.0 ) ).xyz;
	v_col = COLOR.rgb;
}

void fragment() {
	soi_clip_fragment( v_world_pos );
	vec2 p = v_world_pos.xz;
	// Two octaves, faded with the pixel's footprint so far streets do not shimmer.
	float fw = length( fwidth( p ) );
	float n = st_noise( p * 1.7 ) * ( 1.0 - smoothstep( 0.3, 1.2, fw ) ) * 0.5
		+ st_noise( p * 0.23 ) * 0.5;
	vec3 c = v_col * ( 1.0 + grain * ( n - 0.5 ) * 2.0 );
	ALBEDO = c * cloud_light_at( v_world_pos );
	ROUGHNESS = roughness_base;
	SPECULAR = 0.3;
}
