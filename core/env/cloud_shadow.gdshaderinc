// F-042 slices 6a / 6b (plans/CLOUD_TYPES_PLAN.md): the READER of the cloud shadow texture.
//
// core/env/cloud_shadow_map.gd draws, once in a while, a 256 x 256 map of where the cloud deck's
// shadow falls on the ground (R = the share of its light a spot loses to the clouds above it) and
// publishes it as three global shader uniforms. Every shader that wants the shadow includes this
// file and multiplies its ALBEDO by cloud_light_at( world position ). Declared in project.godot
// [shader_globals]; never add them at runtime.
//
// THE MAP MOVES LIGHT, IT DOES NOT REMOVE IT. The weather already dims the sun for the cloud
// cover as a whole (Main.weather_light_factor: the mean light under a broken deck). The map says
// WHERE that light falls: less in a shadow, more in the sun between the clouds. So the factor is
// ( 1 - strength x s ) x gain, with gain = 1 / ( 1 - strength x the deck's mean shadow ), and its
// mean over the ground is 1. Under a closed deck the map is one even grey and the factor is 1
// everywhere: nothing is dimmed twice.
//
// Rules this file keeps:
//   * strength 0 is the IDENTITY: cloud_light_at returns exactly 1.0 BEFORE it samples anything;
//   * outside the window the factor is exactly 1.0 (the mean), reached over the window's outer
//     edge, so there is no seam;
//   * the texture is read raw (no source_color hint): the map writes a linear amount, not a colour;
//   * a material drawn OUTSIDE the world (the impostor bake, the Tune-look preview: a private
//     world whose x / z mean nothing to the map) sets cloud_shadow_receive to 0. The globals
//     reach every world, so without it a cloud over the real world's origin would be baked into
//     the cached tree pictures.
//
// Every reader takes it on its ALBEDO, canopy and ground alike, so a forest and the field beside
// it darken by the same share. The simulation never reads any of this.
global uniform sampler2D cloud_shadow_tex;
// ( window centre x, window centre z, window extent in metres, strength 0..1 )
global uniform vec4 cloud_shadow_params;
// 1 / ( 1 - strength x the deck's mean shadow ), capped (CloudShadowMath.gain): 1 with no deck.
global uniform float cloud_shadow_gain;
// Per material (not per instance): 1 in the world, 0 in a studio or a bake.
uniform float cloud_shadow_receive : hint_range( 0.0, 1.0 ) = 1.0;

// Mirrors of CloudShadowMath (core/env/cloud_shadow_math.gd): pinned by cloud_shadow_selftest, which
// reads this file. Keep one constant a line, in this form.
// mirror of CloudShadowMath.EDGE_FADE_FROM / EDGE_FADE_TO: the window's outer 10 % fades out
const float CLOUD_SHADOW_EDGE0 = 0.45;
const float CLOUD_SHADOW_EDGE1 = 0.5;

// The share of its light a point in world space keeps (only x and z are read): under 1 in a
// cloud's shadow, over 1 in the sun between clouds, exactly 1 where the map does not apply.
float cloud_light_at( vec3 world_pos )
{
	float strength = cloud_shadow_params.w * cloud_shadow_receive;
	if( strength <= 0.0 || cloud_shadow_params.z <= 0.0 )
		return 1.0;
	vec2 uv = ( world_pos.xz - cloud_shadow_params.xy ) / cloud_shadow_params.z + vec2( 0.5 );
	float m = max( abs( uv.x - 0.5 ), abs( uv.y - 0.5 ) );
	float fade = 1.0 - smoothstep( CLOUD_SHADOW_EDGE0, CLOUD_SHADOW_EDGE1, m );
	if( fade <= 0.0 )
		return 1.0;
	float s = textureLod( cloud_shadow_tex, uv, 0.0 ).r;
	float lit = ( 1.0 - strength * s ) * max( cloud_shadow_gain, 1.0 );
	return mix( 1.0, lit, fade );
}
