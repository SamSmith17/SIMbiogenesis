shader_type spatial;
// The mapped streets (F-058 phases 3a and 3b). ONE shader for every street:
// what a corner is (its part, its surface, its paint, its lanes, the stop line
// or crossing near it) rides the mesh as flags (StreetRibbon / StreetLook), and
// this shader draws the surface, its wear and its paint from them, then lays the
// same looks over it that the ground round it gets: a painted hard cover, ruins,
// rain, snow, the winter looks, a wildfire's mark, cloud shadows.
// With no rain, snow, ruin, fire or winter look every one of those steps leaves
// the dry street as it is. `street_plain` = 1 draws the plain phase 3a ribbon.
// Look only: nothing in the simulation reads a street.

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/env/cloud_shadow.gdshaderinc"
#include "res://core/weather/winter_look.gdshaderinc"
#include "res://core/snow/snow_band.gdshaderinc"
#include "res://core/wildfire/fire_ground.gdshaderinc"
#include "res://core/terrain/ground_cover.gdshaderinc"
#include "res://core/ruins/ruin_ground.gdshaderinc"
#include "res://core/city/street_marks.gdshaderinc"
#include "res://core/city/street_look.gdshaderinc"

uniform float roughness_base : hint_range( 0.0, 1.0 ) = 0.9;
// A little grain so a long street does not read as one flat colour (the plain ribbon).
uniform float street_grain : hint_range( 0.0, 0.3 ) = 0.06;
// 1 = the plain ribbon of phase 3a (checks compare against it).
uniform float street_plain : hint_range( 0.0, 1.0 ) = 0.0;
// ( how wet the road is, how full its puddles ), each 0..1: rain by the sim clock (StreetLookDriver).
uniform vec2 street_wet = vec2( 0.0 );
// How dusty the edges are in this place, 0..1.
uniform float street_dust : hint_range( 0.0, 1.0 ) = 0.3;
// The centre line's colour here: yellow in North America, white elsewhere.
uniform vec3 street_centre_color = vec3( 0.72, 0.72, 0.7 );
// The aerial photo's own colour of the paved and the dirt roads (a = known).
uniform vec4 street_tint_paved = vec4( 0.0 );
uniform vec4 street_tint_dirt = vec4( 0.0 );
// A small, smoothed copy of the aerial photo: the ground's colour beside a dirt
// road. ( min x, min z, side m, 1 = known ).
uniform sampler2D street_ground_tex : source_color, filter_linear, repeat_disable;
uniform vec4 street_ground_rect = vec4( 0.0 );
// 1 while the player has painted a hard cover somewhere (the only time the cover masks are read).
uniform float street_hard_covers : hint_range( 0.0, 1.0 ) = 0.0;
// The surface's noises, made once in code (StreetLook.noise_image), tiling, with
// mipmaps: r = mottle, g = grain, b = where a road's hollows are, a = broad tone.
// One read costs less than the hashes it replaces, and its mipmaps do the fading.
uniform sampler2D street_noise_tex : filter_linear_mipmap, repeat_enable;
// The site's snow, as every other surface gets it.
uniform float snow_amount : hint_range( 0.0, 1.0 ) = 0.0;
uniform float snow_depth_m : hint_range( 0.0, 3.0 ) = 0.0;
uniform vec3 snow_color : source_color = vec3( 0.90, 0.93, 0.98 );
uniform float sky_fill_gain : hint_range( 0.0, 2.0 ) = 1.0;

global uniform float veg_sky_fill;
global uniform vec4 water_sky_horizon;

const vec3 ST_WHITE_PAINT = vec3( 0.74, 0.74, 0.72 );
// How many metres one copy of the noise texture covers at each of its three uses (StreetLook.TILE_*).
const float ST_TILE_MID = 9.0;
const float ST_TILE_FINE = 1.9;
const float ST_TILE_FAR = 53.0;

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec2 v_along;      // ( metres along, metres across )
varying vec2 v_wide;       // ( half the paved width, where the nearest mark is )
varying flat vec4 v_flag_bytes;   // StreetLook's four bytes of flags, 0..255 each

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
	v_world_normal = normalize( ( MODEL_MATRIX * vec4( NORMAL, 0.0 ) ).xyz );
	v_along = UV;
	v_wide = UV2;
	v_flag_bytes = COLOR * 255.0;
}

void fragment() {
	soi_clip_fragment( v_world_pos );
	// Every derivative is taken here, outside every per-pixel branch.
	float st_px = length( fwidth( v_world_pos.xz ) );
	float st_fs = fwidth( v_along.x );
	float st_fl = fwidth( v_along.y );
	float st_dist = length( VERTEX );
	ivec4 v_flags = ivec4( v_flag_bytes + vec4( 0.5 ) );
	bool st_full = street_plain <= 0.5;
	int st_part = v_flags.r % 8;
	int st_surf = v_flags.r / 8;
	int st_lanes = v_flags.b % 16;
	int st_ow = ( v_flags.b / 16 ) % 4;
	vec3 st_col;
	float st_rough = roughness_base;
	float st_spec = 0.3;
	vec3 st_emit = vec3( 0.0 );
	if ( !st_full ) {
		float n = st_noise( v_world_pos.xz * 1.7 ) * ( 1.0 - smoothstep( 0.3, 1.2, st_px ) ) * 0.5
			+ st_noise( v_world_pos.xz * 0.23 ) * 0.5;
		st_col = stl_plain( st_part, st_surf ) * ( 1.0 + street_grain * ( n - 0.5 ) * 2.0 );
	} else {
		float st_low;
		// The noise texture at three sizes: 9 m (mottle), 1.9 m (grain), 53 m (hollows and broad tone).
		// Plain texture(): this branch hangs on a uniform, so every pixel takes it and the mip is right (textureGrad is slow).
		vec4 st_na = texture( street_noise_tex, v_world_pos.xz / ST_TILE_MID );
		vec4 st_nb = texture( street_noise_tex, v_world_pos.xz / ST_TILE_FINE );
		vec4 st_nc = texture( street_noise_tex, v_world_pos.zx / ST_TILE_FAR );
		// Two sizes mixed: no tile's repeat shows from above.
		float st_mid = 0.65 * st_na.r + 0.35 * st_nc.r;
		float st_ndv = clamp( dot( normalize( NORMAL ), normalize( VIEW ) ), 0.0, 1.0 );
		// A dirt road takes the colour of the ground beside it, where the photo is known.
		vec4 st_gnd = street_tint_dirt;
		if ( street_ground_rect.w > 0.5 && ( st_surf >= STL_SURF_DIRT || st_part == STL_PART_SOFT ) ) {
			vec2 st_guv = ( v_world_pos.xz - street_ground_rect.xy ) / street_ground_rect.z;
			if ( st_guv.x > 0.01 && st_guv.y > 0.01 && st_guv.x < 0.99 && st_guv.y < 0.99 ) {
				st_gnd = vec4( textureLod( street_ground_tex, st_guv, 0.0 ).rgb, 1.0 );
			}
		}
		stl_surface( st_part, st_surf, st_lanes, v_world_pos.xz, v_along.x, v_along.y, v_wide.x, st_px, st_fs, st_fl,
			st_mid, st_nb.g, st_nc.a, street_tint_paved, st_gnd, street_dust, st_col, st_rough, st_low );
		// Paint, worn a little where wheels cross it.
		if ( st_part == STL_PART_ROAD && ( v_flags.g != 0 || v_flags.a % 4 != 0 ) ) {
			vec2 st_paint = stm_paint( v_along.x, v_along.y, v_wide.x, v_flags.g, st_lanes, st_ow, v_flags.a, v_wide.y, st_fs, st_fl );
			if ( st_paint.x + st_paint.y > 0.002 ) {
				float st_worn = 1.0 - 0.3 * st_low - 0.3 * ( st_mid - 0.25 );
				st_col = mix( st_col, ST_WHITE_PAINT, st_paint.x * st_worn );
				st_col = mix( st_col, street_centre_color, st_paint.y * st_worn );
				st_rough = mix( st_rough, 0.7, max( st_paint.x, st_paint.y ) );
			}
		}
		// A hard cover the player painted (asphalt, concrete, pavers) wins over the street, where the ground draws it.
		if ( street_hard_covers > 0.5 && ground_cover_rect.w > 0.5 && ground_cover_receive > 0.5 && st_dist < ground_cover_fade.y ) {
			vec2 st_uv = ( v_world_pos.xz - ground_cover_rect.xy ) / ground_cover_rect.z;
			float st_alt = 1.0 - smoothstep( sward_ground_d.z, max( sward_ground_d.w, sward_ground_d.z + 0.1 ), CAMERA_POSITION_WORLD.y - v_world_pos.y );
			float st_cf = ( 1.0 - smoothstep( ground_cover_fade.x, ground_cover_fade.y, st_dist ) ) * st_alt;
			if ( st_cf > 0.001 && st_uv.x > 0.004 && st_uv.y > 0.004 && st_uv.x < 0.996 && st_uv.y < 0.996 ) {
				float st_ca = textureLod( ground_cover_tex, st_uv, 0.0 ).a;
				if ( st_ca > 0.02 ) {
					int st_kind = gcv_kind_at( st_uv );
					if ( st_kind == GCV_ASPHALT || st_kind == GCV_CONCRETE || st_kind == GCV_PAVERS ) {
						vec3 st_mc;
						vec2 st_ms;
						float st_mr;
						float st_ml;
						gcv_material( st_kind, v_world_pos.xz, st_dist, st_mc, st_ms, st_mr, st_ml );
						float st_cw = smoothstep( 0.44, 0.56, st_ca ) * st_cf;
						st_col = mix( st_col, st_mc, st_cw );
						st_rough = mix( st_rough, st_mr, st_cw );
						// One flat sheet of paving: the street's sloping edges under it must not shade as edges.
						NORMAL = normalize( mix( NORMAL, ( VIEW_MATRIX * vec4( 0.0, 1.0, 0.0, 0.0 ) ).xyz, st_cw ) );
					}
				}
			}
		}
		// Ruins: the ground's own cracks, weeds and rubble, at the same places.
		rg_apply( st_col, st_rough, v_world_pos, CAMERA_POSITION_WORLD, st_px );
		// Rain: a darker, greyer, smoother road, and here and there a puddle. From above a puddle is
		// dark clear water; the sky shows in it only at a low angle, and softly.
		float st_pool = stl_wet( st_part, st_surf, v_along.y, v_wide.x, st_px, street_wet.x,
			street_wet.y, st_low, st_na.r, st_nc.b, st_col, st_rough, st_spec );
		float st_f = pow( 1.0 - st_ndv, 4.0 );
		vec3 st_sky = mix( water_sky_zenith.rgb, water_sky_horizon.rgb, st_f );
		st_sky = mix( st_sky, vec3( dot( st_sky, vec3( 0.2126, 0.7152, 0.0722 ) ) ), 0.5 );
		st_emit += st_sky * ( 0.3 * st_f * st_pool * water_sky_zenith.a );
	}
	// The site's snow, raised to a previewed blizzard's (look only; 0 = the real cover).
	float wxl_sa = wxl_snow_amount(snow_amount);
	float wxl_sd = wxl_snow_depth(snow_depth_m);
	// This height's snow, and the slope's.
	snm_local(v_world_pos, v_world_normal, wxl_sa, wxl_sd);
	if (wxl_sa > 0.001 || wxl_sd > 0.001) {
		if ( st_full ) {
			float st_depth_t = clamp( wxl_sd / 1.5, 0.0, 1.0 );
			float st_mid = st_noise( v_world_pos.xz * 0.9 );
			float st_wheel = st_part == STL_PART_ROAD ? stl_wheels( v_along.y, v_wide.x, st_lanes, st_fl ) : 0.0;
			float st_share = stl_snow_share( st_part, v_along.y, v_wide.x, st_wheel, st_mid );
			// A bank and an unploughed sidewalk lie deep: they hide the paint under them.
			float st_deep = 1.0 + 2.0 * smoothstep( 0.5, 0.95, st_share );
			float st_cov = clamp( ( wxl_sa * 0.45 + st_depth_t * 0.85 ) * st_share * st_deep, 0.0, 1.0 ) * smoothstep( 0.2, 0.8, v_world_normal.y );
			// Driven snow is grey slush, the banks are white.
			vec3 st_snow = mix( snow_color * vec3( 0.62, 0.62, 0.64 ), mix( snow_color, vec3( 0.97, 0.99, 1.0 ), st_depth_t * 0.4 ), smoothstep( 0.2, 0.9, st_share ) );
			st_col = mix( st_col, st_snow, st_cov );
			st_rough = mix( st_rough, 0.9, st_cov );
		}
	}
	// Hail, rime and glaze, and the closed sky's soft light (nothing at 0).
	vec3 wxl_em = vec3( 0.0 );
	if ( st_full ) {
		float wxl_cv;
		wxl_surface( v_world_pos, clamp( v_world_normal.y, 0.0, 1.0 ), 1.0 - abs( dot( normalize( NORMAL ), normalize( VIEW ) ) ), st_dist, 2.0,
			st_col, st_rough, st_spec, wxl_em, wxl_cv );
		// A wildfire's mark: a road does not burn, it is sooted.
		vec3 st_fire_e;
		float st_fire_a;
		vec3 st_burnt = fire_ground_mark( st_col, v_world_pos, 0.0, cloud_shadow_receive, st_fire_e, st_fire_a );
		st_col = mix( st_col, st_burnt, 0.4 * step( 0.0005, st_fire_a ) );
	}
	ALBEDO = st_col * cloud_light_at( v_world_pos );
	ROUGHNESS = st_rough;
	SPECULAR = st_spec;
	EMISSION = st_emit + wxl_em;
	// The sky's own light where the sun does not reach (the share of the ambient the player turned off).
	if ( st_full && veg_sky_fill > 0.0005 ) {
		vec3 sf_c = water_sky_zenith.rgb;
		float sf_l = max( dot( sf_c, vec3( 0.2126, 0.7152, 0.0722 ) ), 0.02 );
		// The ground's own rule (terrain_detail_body): the sky's colour a third of the way from white.
		vec3 sf_tint = mix( vec3( 1.0 ), clamp( sf_c / sf_l, vec3( 0.0 ), vec3( 2.0 ) ), 0.32 );
		float sf_hemi = 0.75 + 0.25 * clamp( v_world_normal.y, 0.0, 1.0 );
		EMISSION += ALBEDO * sf_tint * ( veg_sky_fill * sky_fill_gain * 1.6 * sf_hemi );
	}
}
