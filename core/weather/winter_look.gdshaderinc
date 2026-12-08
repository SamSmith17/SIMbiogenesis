// Winter and storm LOOK on surfaces (F-048 slice 1b): a look-only snow cover,
// clear ice (glaze), rime frost, hail lying in patches, and the soft light
// under a closed sky. Included by the ground, the buildings and the plants.
// core/weather/winter_look.gd (WinterLook) holds the same constants and rules:
// edit both. Nothing headless compiles a shader, so
// core/weather/winter_look_selftest.gd checks this file as text.
//
// IDENTITY. `wx_look` is (0, 0, 0, 0) and `wx_light` (0, 0, 0, 1) unless an
// extreme-weather look stands: wxl_snow_amount / wxl_snow_depth then return
// what they were given, and wxl_surface returns before it reads or computes
// anything, with no emission and no cover.
//
// PRIVATE WORLDS (the impostor bake, the Tune-look studio, building previews)
// set wx_look_receive to 0: the globals reach every world, and a cached tree
// picture must not hold a blizzard.
//
// Every name here starts with wxl_ or WXL_ (a local or parameter named like a
// uniform of the including shader does not compile). No instance uniform.

// x snow cover, y glaze, z frost, w hail on the ground. Each 0..1. Declared in
// project.godot [shader_globals]; Main publishes it.
global uniform vec4 wx_look;
// rgb: the diffuse light under a closed sky (a storm, a snow sky), added as
// albedo x this. The player's world ambient can be 0, and an overcast day is
// lit by the whole sky, not by a beam. a: the share of the direct sun the look
// leaves, for surfaces that light themselves (the far tree cards). (0,0,0,1)
// with no look.
global uniform vec4 wx_light;
// a = daylight 0..1 (Main pushes it for the water): what glaze has to reflect.
global uniform vec4 water_sky_zenith;
uniform float wx_look_receive : hint_range( 0.0, 1.0 ) = 1.0;

const float WXL_SNOW_LOOK_DEPTH_M = 1.0;
const float WXL_HAIL_COVER_MAX = 0.48;
const float WXL_HAIL_PATCH_PER_M = 0.55;
const float WXL_HAIL_PLANT_HOLD = 0.02;
const float WXL_HAIL_SPREAD = 0.36;
const vec3 WXL_HAIL_COLOR = vec3(0.86, 0.88, 0.91);
const float WXL_FROST_MAX = 0.72;
const float WXL_FROST_SIDE = 0.35;
const float WXL_FROST_EDGE = 0.3;
const float WXL_FROST_GROUND_MAX = 0.65;
const float WXL_FROST_GROUND_LOW = 0.4;
const float WXL_FROST_GROUND_HIGH = 1.25;
const vec3 WXL_FROST_COLOR = vec3(0.9, 0.93, 0.97);
const float WXL_FROST_ROUGH = 0.95;
const float WXL_GLAZE_DARKEN = 0.72;
const float WXL_GLAZE_ROUGH = 0.08;
const float WXL_GLAZE_SPEC = 0.85;
const float WXL_GLAZE_F0 = 0.05;
const float WXL_GLAZE_REFLECT = 0.42;
const vec3 WXL_GLAZE_SKY = vec3(0.62, 0.67, 0.74);
const float WXL_SPARKLE_FAR_M = 40.0;
const float WXL_SPARKLE_GAIN = 1.5;
const float WXL_SPARKLE_CELLS_PER_M = 30.0;
const float WXL_SPARKLE_GROW_FROM_M = 5.0;
const float WXL_FILL_SIDE = 0.6;

// The snow cover a surface works from: its own, or the look's if that is more.
float wxl_snow_amount( float wxl_real )
{
	return max( wxl_real, wx_look.x * wx_look_receive );
}

// Likewise the pack depth in metres.
float wxl_snow_depth( float wxl_real_m )
{
	return max( wxl_real_m, wx_look.x * wx_look_receive * WXL_SNOW_LOOK_DEPTH_M );
}

// Sine-free hash (Hoskins) and one octave of value noise.
float wxl_hash( vec2 wxl_p )
{
	vec3 wxl_q = fract( vec3( wxl_p.xyx ) * 0.1031 );
	wxl_q += dot( wxl_q, wxl_q.yzx + 33.33 );
	return fract( ( wxl_q.x + wxl_q.y ) * wxl_q.z );
}

float wxl_noise( vec2 wxl_p )
{
	vec2 wxl_i = floor( wxl_p );
	vec2 wxl_f = fract( wxl_p );
	wxl_f = wxl_f * wxl_f * ( 3.0 - 2.0 * wxl_f );
	float wxl_a = wxl_hash( wxl_i );
	float wxl_b = wxl_hash( wxl_i + vec2( 1.0, 0.0 ) );
	float wxl_c = wxl_hash( wxl_i + vec2( 0.0, 1.0 ) );
	float wxl_d = wxl_hash( wxl_i + vec2( 1.0, 1.0 ) );
	return mix( mix( wxl_a, wxl_b, wxl_f.x ), mix( wxl_c, wxl_d, wxl_f.x ), wxl_f.y );
}

// The noise level above which a patchy deposit lies, so that about
// `wxl_cover` of the surface is covered (the noise is bell-shaped round 0.5).
float wxl_patch_level( float wxl_cover, float wxl_spread )
{
	return 0.5 - ( wxl_cover - 0.5 ) * wxl_spread;
}

// Glints: bright points that come and go with the view. Their cells double in
// size with each doubling of the distance past WXL_SPARKLE_GROW_FROM_M, so a
// glint stays a few pixels across out to WXL_SPARKLE_FAR_M.
float wxl_sparkle( vec3 wxl_pos, float wxl_fres, float wxl_dist )
{
	float wxl_near = 1.0 - smoothstep( WXL_SPARKLE_FAR_M * 0.6, WXL_SPARKLE_FAR_M, wxl_dist );
	if ( wxl_near <= 0.0 ) {
		return 0.0;
	}
	float wxl_oct = floor( log2( max( wxl_dist / WXL_SPARKLE_GROW_FROM_M, 1.0 ) ) );
	float wxl_per_m = WXL_SPARKLE_CELLS_PER_M / exp2( wxl_oct );
	vec2 wxl_cell = floor( ( wxl_pos.xz + wxl_pos.y * vec2( 0.71, 0.37 ) ) * wxl_per_m );
	float wxl_r = wxl_hash( wxl_cell + wxl_oct * 7.0 );
	// Which glints show turns with the viewing angle, in steps.
	float wxl_turn = wxl_hash( wxl_cell + floor( wxl_fres * 11.0 ) * 17.0 );
	return step( 0.986, wxl_r ) * step( 0.4, wxl_turn ) * wxl_near;
}

// Hail, frost, glaze and the closed sky's soft light on a surface.
//   wxl_pos    world position (m)
//   wxl_up     the world normal's height, 0..1
//   wxl_fres   1 - |N.V| (0 facing the eye, 1 at a grazing angle)
//   wxl_dist   distance from the eye (m)
//   wxl_kind   0 a plant, 1 the ground (and grass), 2 a built surface
//   wxl_emit   light to ADD (EMISSION): the sky in the ice, glints, the fill
//   wxl_cover  how much of the surface a deposit hides, 0..1
void wxl_surface( vec3 wxl_pos, float wxl_up, float wxl_fres, float wxl_dist, float wxl_kind,
		inout vec3 wxl_albedo, inout float wxl_rough, inout float wxl_spec,
		out vec3 wxl_emit, out float wxl_cover )
{
	wxl_emit = vec3( 0.0 );
	wxl_cover = 0.0;
	vec3 wxl_k = wx_look.yzw * wx_look_receive;
	vec3 wxl_fill = wx_light.rgb * wx_look_receive;
	if ( wxl_k.x + wxl_k.y + wxl_k.z + wxl_fill.r + wxl_fill.g + wxl_fill.b <= 0.0005 ) {
		return;
	}
	float wxl_u = clamp( wxl_up, 0.0, 1.0 );
	float wxl_fr = clamp( wxl_fres, 0.0, 1.0 );
	float wxl_day = clamp( water_sky_zenith.a, 0.0, 1.0 );
	vec2 wxl_xz = wxl_pos.xz + wxl_pos.y * vec2( 0.71, 0.37 );

	// Hail: clumps of white on up-facing ground with the grass showing between,
	// never a sheet. Stones fall through a plant: it holds almost none.
	if ( wxl_k.z > 0.0005 ) {
		// Broad clumps broken up by single stones near the eye.
		float wxl_stones = mix( wxl_noise( wxl_xz * 18.0 ), 0.5, smoothstep( 10.0, 30.0, wxl_dist ) );
		float wxl_n = wxl_noise( wxl_xz * WXL_HAIL_PATCH_PER_M ) * 0.45 + wxl_noise( wxl_xz * 3.0 ) * 0.25
				+ wxl_stones * 0.3;
		float wxl_lv = wxl_patch_level( wxl_k.z * WXL_HAIL_COVER_MAX, WXL_HAIL_SPREAD );
		float wxl_m = smoothstep( wxl_lv - 0.14, wxl_lv + 0.14, wxl_n ) * 0.92
				* smoothstep( 0.55, 0.9, wxl_u ) * ( wxl_kind < 0.5 ? WXL_HAIL_PLANT_HOLD : 1.0 );
		wxl_albedo = mix( wxl_albedo, WXL_HAIL_COLOR, wxl_m );
		wxl_rough = mix( wxl_rough, 0.6, wxl_m );
		wxl_cover = max( wxl_cover, wxl_m );
	}

	// Rime: matte white crystals.
	if ( wxl_k.y > 0.0005 ) {
		float wxl_m;
		if ( wxl_kind > 0.5 && wxl_kind < 1.5 ) {
			// The ground: a veil over all the grass, thick on tips, thin in hollows.
			float wxl_n = wxl_noise( wxl_xz * 0.35 ) * 0.5 + wxl_noise( wxl_xz * 2.6 ) * 0.3
					+ wxl_noise( wxl_xz * 15.0 ) * 0.2;
			wxl_m = WXL_FROST_GROUND_MAX * wxl_k.y * wxl_k.y * wxl_k.y
					* mix( WXL_FROST_GROUND_LOW, WXL_FROST_GROUND_HIGH, smoothstep( 0.3, 0.7, wxl_n ) );
		} else {
			// A plant, a wall: most on what faces up, and on edges.
			float wxl_n = wxl_noise( wxl_xz * 2.6 ) * 0.6 + wxl_noise( wxl_xz * 15.0 ) * 0.4;
			wxl_m = wxl_k.y * WXL_FROST_MAX * ( WXL_FROST_SIDE + ( 1.0 - WXL_FROST_SIDE ) * wxl_u )
					* mix( 0.55, 1.0, wxl_n );
			wxl_m += wxl_k.y * WXL_FROST_EDGE * wxl_fr;
		}
		wxl_m = clamp( wxl_m, 0.0, 1.0 );
		wxl_albedo = mix( wxl_albedo, WXL_FROST_COLOR, wxl_m );
		wxl_rough = mix( wxl_rough, WXL_FROST_ROUGH, wxl_m );
		wxl_cover = max( wxl_cover, wxl_m );
		wxl_emit += WXL_FROST_COLOR * ( wxl_sparkle( wxl_pos, wxl_fr, wxl_dist ) * WXL_SPARKLE_GAIN * 0.5
				* wxl_m * wxl_day );
	}

	// Glaze: clear ice. It is glass, not paint: the colour under it stays and
	// darkens like a wet surface; what turns pale is the SKY seen in it, at
	// grazing angles, and the many small highlights.
	if ( wxl_k.x > 0.0005 ) {
		float wxl_g = wxl_k.x;
		wxl_albedo *= mix( 1.0, WXL_GLAZE_DARKEN, wxl_g );
		wxl_rough = mix( wxl_rough, WXL_GLAZE_ROUGH, wxl_g );
		wxl_spec = mix( wxl_spec, WXL_GLAZE_SPEC, wxl_g );
		float wxl_f2 = wxl_fr * wxl_fr;
		float wxl_refl = WXL_GLAZE_F0 + ( 1.0 - WXL_GLAZE_F0 ) * wxl_f2 * wxl_f2 * wxl_fr;
		wxl_emit += WXL_GLAZE_SKY * ( wxl_refl * WXL_GLAZE_REFLECT * wxl_g * wxl_day );
		wxl_emit += WXL_GLAZE_SKY * ( wxl_sparkle( wxl_pos + vec3( 3.1 ), wxl_fr, wxl_dist ) * WXL_SPARKLE_GAIN
				* wxl_g * wxl_day );
	}

	// The closed sky's own light: from above, a little less on what faces sideways.
	wxl_emit += wxl_albedo * wxl_fill * mix( WXL_FILL_SIDE, 1.0, wxl_u );
}
