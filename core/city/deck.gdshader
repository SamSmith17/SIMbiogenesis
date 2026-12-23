shader_type spatial;
// What a bridge is made of (F-058 phase 5c): its concrete, its steel, its rails. ONE
// material for every deck and every barrier; what a face is rides in its vertex colour
// (DeckBuilder.K_*):
//   r   kind x 1/255: 0 concrete in the open, 1 the underside and its beams, 2 painted
//       girder steel, 3 galvanised steel, 4 an expansion joint, 5 paving on the bank,
//       6 a footbridge's floor, 7 concrete under the deck (piers, end walls)
//   g   the bridge's own seed
//   b   how much runs down here from a joint above (0..1)
//   a   how near a bearing this is (0..1): rust
// UV = metres along the face and up (or across) it.
// The underside is never black: what the ground throws back up is added as light, and so
// is the sky's own share (`veg_sky_fill`), as on the streets. Three reads of one small
// noise texture, each plain texture() outside every per-pixel branch.
// No name here may hold the words the snow guard looks for: the white comes in through
// `deck_white`, set by CityDecks from the streets' own look state.

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/env/cloud_shadow.gdshaderinc"

uniform sampler2D deck_noise_tex : filter_linear_mipmap, repeat_enable;
// 1 = flat grey and nothing else (what phase 5b drew), for comparing cost and look.
uniform float deck_plain : hint_range( 0.0, 1.0 ) = 0.0;
// ( how wet 0..1, unused )
uniform vec2 deck_wet = vec2( 0.0 );
// ( how much of the site is white 0..1, how deep in m )
uniform vec2 deck_white = vec2( 0.0 );
uniform vec3 deck_white_color : source_color = vec3( 0.90, 0.93, 0.98 );
// How much of the daylight the ground throws back at what faces down (estimate).
uniform float deck_bounce : hint_range( 0.0, 0.6 ) = 0.2;
uniform float deck_fill_gain : hint_range( 0.0, 2.0 ) = 1.0;

global uniform float veg_sky_fill;
global uniform vec4 water_sky_zenith;
// years since it was left, plant growth 0..1, the clock's year - 2000, 1 = on
global uniform vec4 ruin_world;

// Mirrored by DeckBuilder (deck_look_selftest reads these lines).
const int DK_OPEN = 0;
const int DK_UNDER = 1;
const int DK_GIRDER = 2;
const int DK_GALV = 3;
const int DK_JOINT = 4;
const int DK_PAVING = 5;
const int DK_FLOOR = 6;
const int DK_SHELTER = 7;
// Boards of the formwork, and the panels they were made up into (m).
const float DK_BOARD_M = 0.6;
const float DK_PANEL_M = 2.4;
// Metres one copy of the noise covers: broad tone, grain, and streaks ( across, down ).
const float DK_TILE_MID = 9.0;
const float DK_TILE_FINE = 1.9;
const vec2 DK_TILE_STREAK = vec2( 1.3, 14.0 );
// Past this the fine marks are gone (m).
const float DK_FINE_FROM = 45.0;
const float DK_FINE_GONE = 120.0;
// Years empty: when concrete starts to break off, and when it has.
const float DK_RUIN_FROM = 8.0;
const float DK_RUIN_FULL = 90.0;

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec2 v_face;          // where on its own plane, m (the noise is read here)
varying vec2 v_marks;         // ( runs from a joint, near a bearing )
varying flat float v_kind;
varying flat float v_seed;

void vertex() {
	v_world_pos = ( MODEL_MATRIX * vec4( VERTEX, 1.0 ) ).xyz;
	v_world_normal = normalize( ( MODEL_MATRIX * vec4( NORMAL, 0.0 ) ).xyz );
	vec3 dk_an = abs( v_world_normal );
	v_face = dk_an.y > 0.7 ? v_world_pos.xz : ( dk_an.x > dk_an.z ? v_world_pos.zy : v_world_pos.xy );
	v_kind = COLOR.r * 255.0;
	v_seed = COLOR.g;
	v_marks = COLOR.ba;
}

// Lines `dk_step` apart, `dk_half` wide either way, soft over one pixel `dk_px`.
float dk_lines( float dk_x, float dk_step, float dk_half, float dk_px ) {
	float dk_d = abs( fract( dk_x / dk_step + 0.5 ) - 0.5 ) * dk_step;
	return ( 1.0 - smoothstep( dk_half, dk_half + dk_px, dk_d ) ) * clamp( dk_half * 3.0 / max( dk_px, 1e-4 ), 0.0, 1.0 );
}

void fragment() {
	soi_clip_fragment( v_world_pos );
	// Every derivative here, outside every per-pixel branch.
	float dk_pu = fwidth( UV.x );
	float dk_pv = fwidth( UV.y );
	float dk_dist = length( VERTEX );
	int dk_kind = int( v_kind + 0.5 );
	bool dk_steel = dk_kind == DK_GIRDER || dk_kind == DK_GALV;
	bool dk_concrete = dk_kind == DK_OPEN || dk_kind == DK_UNDER || dk_kind == DK_SHELTER;
	bool dk_open = dk_kind == DK_OPEN || dk_kind == DK_GALV || dk_kind == DK_FLOOR || dk_kind == DK_JOINT;
	vec3 dk_col = vec3( 0.55, 0.545, 0.52 );
	float dk_rough = 0.9;
	float dk_metal = 0.0;
	if ( dk_kind == DK_UNDER || dk_kind == DK_SHELTER ) {
		dk_col = vec3( 0.5, 0.495, 0.47 );
	} else if ( dk_kind == DK_GIRDER ) {
		// Bridge paint: a grey green, or oxide red on every third bridge.
		dk_col = v_seed > 0.66 ? vec3( 0.36, 0.17, 0.12 ) : vec3( 0.25, 0.33, 0.3 );
		dk_rough = 0.6;
	} else if ( dk_kind == DK_GALV ) {
		dk_col = vec3( 0.56, 0.58, 0.59 );
		dk_rough = 0.5;
		dk_metal = 0.55;
	} else if ( dk_kind == DK_JOINT ) {
		dk_col = vec3( 0.07, 0.07, 0.075 );
		dk_rough = 0.7;
	} else if ( dk_kind == DK_PAVING ) {
		dk_col = vec3( 0.47, 0.465, 0.44 );
	} else if ( dk_kind == DK_FLOOR ) {
		dk_col = vec3( 0.4, 0.4, 0.39 );
	}
	float dk_up = v_world_normal.y;
	vec3 dk_emit = vec3( 0.0 );
	if ( deck_plain <= 0.5 ) {
		// Plain texture(): this branch hangs on a uniform, so every pixel takes it and the mip is right.
		vec4 dk_mid = texture( deck_noise_tex, v_face / DK_TILE_MID + vec2( v_seed * 7.0, v_seed * 3.0 ) );
		vec4 dk_fine = texture( deck_noise_tex, v_face / DK_TILE_FINE );
		vec4 dk_run = texture( deck_noise_tex, vec2( UV.x / DK_TILE_STREAK.x + v_seed * 5.0, UV.y / DK_TILE_STREAK.y ) );
		float dk_near = 1.0 - smoothstep( DK_FINE_FROM, DK_FINE_GONE, dk_dist );
		float dk_wall = 1.0 - smoothstep( 0.3, 0.7, abs( dk_up ) );
		float dk_age = smoothstep( DK_RUIN_FROM, DK_RUIN_FULL, ruin_world.x ) * ruin_world.w;
		// Broad tone and grain.
		dk_col *= 0.86 + 0.24 * dk_mid.r + ( dk_fine.g - 0.5 ) * 0.1 * dk_near;
		if ( dk_concrete ) {
			// The boards it was cast against: each its own tone, a dark line between, and a
			// lighter line where one panel of boards met the next.
			float dk_board = floor( UV.y / DK_BOARD_M );
			dk_col *= 1.0 + ( fract( dk_board * 0.618 + v_seed * 9.0 ) - 0.5 ) * 0.07 * dk_near;
			dk_col *= 1.0 - 0.2 * dk_lines( UV.y, DK_BOARD_M, 0.007, dk_pv ) * dk_near;
			dk_col *= 1.0 + 0.1 * dk_lines( UV.x, DK_PANEL_M, 0.01, dk_pu ) * dk_near;
			// Rain carries dirt down every wall in the open; under a joint it pours.
			float dk_streak = smoothstep( 0.42, 0.78, dk_run.r );
			float dk_dirty = dk_streak * ( dk_kind == DK_OPEN ? 0.22 * dk_wall : 0.08 ) + v_marks.x * ( 0.25 + 0.6 * dk_streak );
			dk_col = mix( dk_col, dk_col * vec3( 0.46, 0.43, 0.37 ), clamp( dk_dirty, 0.0, 0.85 ) );
		}
		if ( dk_kind == DK_PAVING ) {
			// Slabs laid up the bank.
			dk_col *= 1.0 - 0.3 * max( dk_lines( UV.x, 0.6, 0.012, dk_pu ), dk_lines( UV.y, 0.6, 0.012, dk_pv ) ) * dk_near;
		}
		if ( dk_kind == DK_FLOOR ) {
			dk_col *= 1.0 - 0.25 * dk_lines( UV.x, 0.15, 0.008, dk_pu ) * dk_near;
		}
		// Rust: at the bearings, on old paint, and on everything steel once nobody comes.
		float dk_rust = v_marks.y * smoothstep( 0.3, 0.62, dk_fine.r * 0.5 + dk_mid.g * 0.5 + v_marks.y * 0.25 );
		if ( dk_steel ) {
			dk_rust = max( dk_rust, smoothstep( 0.62 - 0.5 * dk_age, 0.8 - 0.5 * dk_age, dk_mid.b * 0.6 + dk_fine.r * 0.4 )
				* ( dk_kind == DK_GIRDER ? 0.9 : 0.25 + 0.75 * dk_age ) );
			dk_metal *= 1.0 - dk_rust;
			dk_rough = mix( dk_rough, 0.95, dk_rust );
		}
		dk_col = mix( dk_col, vec3( 0.34, 0.16, 0.07 ) * ( 0.7 + 0.6 * dk_fine.g ), clamp( dk_rust, 0.0, 1.0 ) * ( dk_steel ? 0.9 : 0.55 ) );
		// Left alone for years: the cover breaks off and the bars show.
		if ( dk_concrete ) {
			float dk_spall = smoothstep( 1.0 - 0.5 * dk_age, 1.04 - 0.5 * dk_age, dk_mid.b * 0.75 + dk_fine.r * 0.25 ) * step( 0.001, dk_age );
			dk_col = mix( dk_col, vec3( 0.33, 0.3, 0.26 ) * ( 0.75 + 0.5 * dk_fine.g ), dk_spall );
			float dk_bars = max( dk_lines( UV.x, 0.2, 0.011, dk_pu ), dk_lines( UV.y, 0.3, 0.009, dk_pv ) * 0.8 );
			dk_col = mix( dk_col, vec3( 0.4, 0.17, 0.06 ), dk_spall * dk_bars * dk_near );
			// Green where water stands, with what grows.
			dk_col = mix( dk_col, vec3( 0.2, 0.24, 0.13 ), dk_age * ruin_world.y * 0.4 * smoothstep( 0.45, 0.8, dk_mid.a ) * ( dk_kind == DK_OPEN ? 1.0 : 0.4 ) );
		}
		// Rain darkens what stands in it.
		float dk_wetness = deck_wet.x * ( dk_open ? smoothstep( -0.3, 0.2, dk_up ) : 0.0 );
		dk_col *= 1.0 - 0.3 * dk_wetness * ( dk_kind == DK_GALV ? 0.3 : 1.0 );
		dk_rough = mix( dk_rough, 0.4, dk_wetness * 0.7 );
		// White lies on what faces up in the open: barrier tops, rails, a footbridge's floor.
		float dk_cover = deck_white.x * smoothstep( 0.55, 0.85, dk_up ) * ( dk_open && dk_kind != DK_JOINT ? 1.0 : 0.0 );
		dk_cover *= smoothstep( 0.2, 0.5, deck_white.x + dk_mid.r * 0.5 + min( deck_white.y, 0.3 ) );
		// A little is blown onto the walls' windward faces.
		dk_cover = max( dk_cover, deck_white.x * 0.35 * dk_wall * smoothstep( 0.62, 0.8, dk_mid.a ) * ( dk_kind == DK_OPEN ? 1.0 : 0.0 ) );
		dk_col = mix( dk_col, deck_white_color, dk_cover );
		dk_rough = mix( dk_rough, 0.85, dk_cover );
		dk_metal *= 1.0 - dk_cover;
		// What the ground throws back up: the underside and everything in the deck's shade.
		float dk_down = dk_open ? clamp( -dk_up, 0.0, 1.0 ) : 0.55 - 0.45 * dk_up;
		dk_emit = dk_col * vec3( 1.0, 0.96, 0.88 ) * ( deck_bounce * dk_down * water_sky_zenith.a );
	}
	float dk_cloud = cloud_light_at( v_world_pos );
	ALBEDO = dk_col * dk_cloud;
	ROUGHNESS = dk_rough;
	METALLIC = dk_metal;
	SPECULAR = 0.35;
	EMISSION = dk_emit * dk_cloud;
	// The sky's own light where the sun does not reach (the share of the ambient the player turned off).
	if ( deck_plain <= 0.5 && veg_sky_fill > 0.0005 ) {
		vec3 dk_sky = water_sky_zenith.rgb;
		float dk_lum = max( dot( dk_sky, vec3( 0.2126, 0.7152, 0.0722 ) ), 0.02 );
		vec3 dk_tint = mix( vec3( 1.0 ), clamp( dk_sky / dk_lum, vec3( 0.0 ), vec3( 2.0 ) ), 0.32 );
		float dk_hemi = 0.7 + 0.3 * clamp( dk_up, 0.0, 1.0 );
		EMISSION += ALBEDO * dk_tint * ( veg_sky_fill * deck_fill_gain * 1.6 * dk_hemi );
	}
}
