// F-047 slice 4: sun rays, pass 2 of 2. The shade the clouds throw through the air, run outward from the sun.
//
// Hazy air between you and the sun glows; behind a cloud it does not. Parallel shafts seen from
// below open out from the sun, so a cloud's shadow is everything further out along its own spoke
// of this map. What is kept is the DIFFERENCE from the spokes beside it: a closed or an empty
// sky has no rays, and the sky's mean brightness does not move.
// R = 0.5 + half the difference ( under 0.5 = in shade, over = in the light ).
shader_type canvas_item;

uniform sampler2D cover_tex : repeat_enable, filter_linear;

// mirror of SkyRayMath.MAX_DEG
const float SRM_MAX_DEG = 62.0;
// How far a shadow carries on past its cloud, degrees of sky, and how soon it is full.
const float SRM_CARRY_DEG = 45.0;
const float SRM_FILL = 0.13;
// The difference is drawn this much larger: photographs show shafts a third darker than the light beside them.
const float SRM_GAIN = 1.9;
const int SRM_STEPS = 26;

float shade( vec2 uv )
{
	// Steps that stand still as the place moves out, the last one only partly in: no beads along a shaft.
	float dr = SRM_MAX_DEG / float( SRM_STEPS );
	float sum = 0.0;
	for( int i = 0; i < SRM_STEPS; i++ )
	{
		float f = ( float( i ) + 0.5 ) / float( SRM_STEPS );
		float part = clamp( uv.y * float( SRM_STEPS ) - float( i ), 0.0, 1.0 );
		if( part <= 0.0 )
			break;
		sum += part * textureLod( cover_tex, vec2( uv.x, f ), 0.0 ).r * exp( -max( uv.y - f, 0.0 ) * SRM_MAX_DEG / SRM_CARRY_DEG );
	}
	return 1.0 - exp( -sum * dr * SRM_FILL );
}

void fragment()
{
	// The spoke itself, about three degrees wide, and the ones to 27 degrees either side.
	float here = shade( UV ) * 0.4 + ( shade( UV + vec2( -0.005, 0.0 ) ) + shade( UV + vec2( 0.005, 0.0 ) ) ) * 0.3;
	float mean = here * 0.16;
	for( int i = 1; i <= 3; i++ )
	{
		float d = float( i ) * 0.025;
		mean += 0.14 * ( shade( UV + vec2( d, 0.0 ) ) + shade( UV - vec2( d, 0.0 ) ) );
	}
	COLOR = vec4( clamp( 0.5 + SRM_GAIN * 0.5 * ( mean - here ), 0.0, 1.0 ), here, 0.0, 1.0 );
}
