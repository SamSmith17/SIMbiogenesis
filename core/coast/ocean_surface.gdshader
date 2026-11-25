shader_type spatial;

// The sea (SeaLevelService): one flat plane at the tide's level over the whole
// map. Where it may stand is decided by two masks:
//   - inside spill_rect, the reach mask (LakeSpill over the edited ground:
//     water only where a path from the ocean stays under the level, so the
//     town behind a dike or a jetty stays dry);
//   - outside it, the coarse ocean mask (the base grid's own sea, never
//     level-dependent: 235 m cells must not flood lowland 13 km away).
// The look is terrain_water's with a little more swell, a depth-tinted
// shallow band and foam where the water meets the ground.
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_lambert, specular_schlick_ggx;

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/terrain/water_spill.gdshaderinc"

uniform vec4 deep_color : source_color = vec4(0.02, 0.09, 0.15, 1.0);
uniform vec4 shallow_color : source_color = vec4(0.10, 0.30, 0.33, 1.0);
uniform vec4 foam_color : source_color = vec4(0.86, 0.90, 0.90, 1.0);
uniform float water_alpha : hint_range(0.4, 1.0) = 0.94;
uniform float wave_speed = 0.35;
uniform float wave_scale = 0.022;
uniform float ripple_strength : hint_range(0.0, 0.6) = 0.16;
uniform float base_roughness : hint_range(0.0, 0.25) = 0.05;
uniform float gloss_roughness : hint_range(0.0, 0.15) = 0.02;
uniform float base_specular : hint_range(0.0, 1.0) = 0.45;
uniform float gloss_specular : hint_range(0.0, 1.0) = 0.9;
// Metres of water column over which the shallow tint fades to deep.
uniform float shallow_depth_m = 3.0;
// Metres of water column at the shoreline that carry foam.
uniform float foam_depth_m = 0.35;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear, repeat_disable;

uniform bool use_coarse = false;
uniform sampler2D coarse_tex : filter_linear, repeat_disable;
uniform vec4 coarse_rect = vec4(0.0, 0.0, 1.0, 1.0);

varying vec3 v_world_pos;

vec3 wave_normal(vec2 p, float t) {
	vec2 a = p * wave_scale + vec2(0.021, 0.013) * t;
	vec2 b = p * wave_scale * 2.31 + vec2(-0.017, 0.026) * t;
	vec2 c = p * wave_scale * 5.7 + vec2(0.031, -0.011) * t;
	float dx = (cos(a.x * 6.2831 + a.y * 2.0) + 0.6 * cos(b.x * 6.2831) + 0.3 * cos(c.x * 6.2831)) * ripple_strength;
	float dz = (cos(a.y * 6.2831 + a.x * 1.3) + 0.6 * cos(b.y * 6.2831) + 0.3 * cos(c.y * 6.2831)) * ripple_strength;
	return normalize(vec3(dx, 1.0, dz));
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	soi_clip_fragment(v_world_pos);
	vec2 xz = v_world_pos.xz;
	if (spill_inside(xz)) {
		if (spill_dry(xz)) {
			discard;
		}
	} else if (use_coarse) {
		vec2 cuv = (xz - coarse_rect.xy) * coarse_rect.zw;
		if (cuv.x < 0.0 || cuv.y < 0.0 || cuv.x > 1.0 || cuv.y > 1.0 || texture(coarse_tex, cuv).r < 0.5) {
			discard;
		}
	}
	float t = TIME * wave_speed;
	vec3 n_world = wave_normal(xz, t);
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	// Water column under this pixel from the depth buffer.
	float raw = texture(depth_tex, SCREEN_UV).r;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
	vec4 vpos = INV_PROJECTION_MATRIX * ndc;
	vpos.xyz /= vpos.w;
	vec3 behind = (INV_VIEW_MATRIX * vec4(vpos.xyz, 1.0)).xyz;
	float column = max(0.0, v_world_pos.y - behind.y);
	float shallow = 1.0 - smoothstep(0.0, shallow_depth_m, column);
	float foam = 1.0 - smoothstep(0.0, foam_depth_m, column);
	foam *= 0.55 + 0.45 * sin(xz.x * 0.9 + xz.y * 0.7 + TIME * 1.3);

	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fres = pow(1.0 - ndv, 3.5);
	float horizon_fade = smoothstep(0.0, 0.12, ndv);
	vec3 col = mix(deep_color.rgb, shallow_color.rgb, max(shallow * 0.8, fres * 0.35));
	col = mix(col, foam_color.rgb, clamp(foam, 0.0, 1.0) * 0.8);
	ALBEDO = col;
	ROUGHNESS = mix(base_roughness, gloss_roughness, fres);
	SPECULAR = mix(base_specular, gloss_specular, fres) * horizon_fade * (1.0 - foam * 0.7);
	METALLIC = 0.0;
	ALPHA = clamp(water_alpha * mix(1.0, 0.55, shallow * (1.0 - foam)), 0.0, 1.0);
}
