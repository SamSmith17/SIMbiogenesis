// F-042 slice 6a (plans/CLOUD_TYPES_PLAN.md): the READER of the cloud shadow texture.
//
// core/env/cloud_shadow_map.gd draws, once in a while, a 256 x 256 map of where the cloud deck's
// shadow falls on the ground (R = how much of the sun the clouds above that spot take, 0..1) and
// publishes it as two global shader uniforms. Every shader that wants the shadow includes this
// file and calls cloud_shadow_at( world position ). Declared in project.godot [shader_globals];
// never add them at runtime.
//
// Rules this file keeps:
//   * strength 0 is the IDENTITY: cloud_shadow_at returns exactly 0.0 BEFORE it samples anything,
//     so a reader that multiplies by ( 1.0 - K * s ) renders exactly as before;
//   * outside the window the shadow fades to exactly 0.0 over its outer edge, so there is no seam;
//   * the texture is read raw (no source_color hint): the map writes a linear amount, not a colour;
//   * a material drawn OUTSIDE the world (the impostor bake, the Tune-look preview: a private
//     world whose x / z mean nothing to the map) sets cloud_shadow_receive to 0. The globals
//     reach every world, so without it a cloud over the real world's origin would be baked into
//     the cached tree pictures.
//
// A reader darkens the DIRECT light only where it has its own light() function (foliage), else its
// ALBEDO by ( 1.0 - CLOUD_SHADOW_K * s ). The simulation never reads any of this.
global uniform sampler2D cloud_shadow_tex;
// ( window centre x, window centre z, window extent in metres, strength 0..1 )
global uniform vec4 cloud_shadow_params;
// Per material (not per instance): 1 in the world, 0 in a studio or a bake.
uniform float cloud_shadow_receive : hint_range( 0.0, 1.0 ) = 1.0;

// Mirrors of CloudShadowMath (core/env/cloud_shadow_math.gd): pinned by cloud_shadow_selftest, which
// reads this file. Keep one constant a line, in this form.
// mirror of CloudShadowMath.EDGE_FADE_FROM / EDGE_FADE_TO: the window's outer 10 % fades out
const float CLOUD_SHADOW_EDGE0 = 0.45;
const float CLOUD_SHADOW_EDGE1 = 0.5;
// How much of its own light a fully shadowed spot loses (slice 6b tunes the look).
const float CLOUD_SHADOW_K = 0.55;

// 0 = lit .. 1 x strength = shadowed, for a point in world space (only x and z are read).
float cloud_shadow_at( vec3 world_pos )
{
	float strength = cloud_shadow_params.w * cloud_shadow_receive;
	if( strength <= 0.0 || cloud_shadow_params.z <= 0.0 )
		return 0.0;
	vec2 uv = ( world_pos.xz - cloud_shadow_params.xy ) / cloud_shadow_params.z + vec2( 0.5 );
	float m = max( abs( uv.x - 0.5 ), abs( uv.y - 0.5 ) );
	float fade = 1.0 - smoothstep( CLOUD_SHADOW_EDGE0, CLOUD_SHADOW_EDGE1, m );
	if( fade <= 0.0 )
		return 0.0;
	return textureLod( cloud_shadow_tex, uv, 0.0 ).r * fade * strength;
}
