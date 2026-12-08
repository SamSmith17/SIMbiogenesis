// The polar map round the sun that the sun rays are drawn in (F-047 slice 4): the two ways between a
// direction in the sky and a place on the map. Read by sky_ray_cover.gdshader (map -> direction)
// and sky.gdshader (direction -> map). core/env/sky_ray_math.gd is the same in GDScript, and its
// selftest reads the constants here.

// mirror of SkyRayMath.MAX_DEG: how far out from the sun the map reaches
const float SRY_MAX_DEG = 62.0;

// The map's frame at the sun: `up` = the way to the zenith across the sky, `side` = a quarter turn from it.
void sry_frame( vec3 sun, out vec3 up, out vec3 side )
{
	up = normalize( vec3( 0.0, 1.0, 0.0 ) - sun * sun.y + vec3( 0.0, 0.0, 1e-5 ) );
	side = cross( sun, up );
}

vec3 sry_dir( vec2 uv, vec3 sun )
{
	vec3 up;
	vec3 side;
	sry_frame( sun, up, side );
	float a = uv.x * 6.28318530718;
	float r = radians( uv.y * SRY_MAX_DEG );
	return normalize( sun * cos( r ) + ( up * cos( a ) + side * sin( a ) ) * sin( r ) );
}

vec2 sry_uv( vec3 eye, vec3 sun )
{
	vec3 up;
	vec3 side;
	sry_frame( sun, up, side );
	float a = atan( dot( eye, side ), dot( eye, up ) ) / 6.28318530718;
	return vec2( a < 0.0 ? a + 1.0 : a, degrees( acos( clamp( dot( eye, sun ), -1.0, 1.0 ) ) ) / SRY_MAX_DEG );
}
