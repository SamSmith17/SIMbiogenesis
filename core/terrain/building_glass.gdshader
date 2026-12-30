// A window pane on a building's outside wall (look pass 2026-12). Glass reflects the sky: more at a
// glancing angle (Schlick), and by day the room behind is dimmer than outside so the pane reads dark
// with the sky in it. After dark the reflection goes; `lit` (set by BuildingLightRig) makes it glow.
// The sky is the two colours the water uses (Main pushes them); no reflection probe is needed.
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, specular_schlick_ggx;

uniform vec4 tint : source_color = vec4(0.15, 0.18, 0.22, 0.35);
uniform vec3 lit_color : source_color = vec3(1.0, 0.72, 0.42);
uniform float lit = 0.0;
uniform float lit_energy = 2.2;
uniform float sky_reflect : hint_range(0.0, 2.0) = 1.0;
global uniform vec4 water_sky_zenith;
global uniform vec4 water_sky_horizon;
global uniform float npc_night;

void fragment() {
	vec3 n = normalize(NORMAL);
	vec3 vv = normalize(VIEW);
	float ndv = dot(n, vv);
	if (ndv < 0.0) {
		n = -n;
		ndv = -ndv;
	}
	float fres = 0.08 + 0.92 * pow(1.0 - clamp(ndv, 0.0, 1.0), 5.0);
	vec3 rw = (INV_VIEW_MATRIX * vec4(reflect(-vv, n), 0.0)).xyz;
	// Float glass is never quite flat, and each pane sits a little differently in its frame.
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 po = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float pane = fract(sin(dot(po, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
	rw.y += 0.045 * sin(wp.x * 1.7 + wp.z * 2.3 + wp.y * 0.9) + (pane - 0.5) * 0.10;
	float up = smoothstep(-0.12, 0.10, rw.y);
	vec3 sky = mix(water_sky_horizon.rgb, water_sky_zenith.rgb, pow(clamp(rw.y, 0.0, 1.0), 0.5));
	// Below the horizon the pane mirrors the land: darker, greener.
	vec3 land = water_sky_horizon.rgb * vec3(0.20, 0.26, 0.16);
	vec3 refl = mix(land, sky, up);
	float day = 1.0 - clamp(npc_night, 0.0, 1.0);
	float r_amt = clamp((fres * (0.6 + 0.4 * day) + 0.14 * day) * sky_reflect, 0.0, 1.0);
	float base_a = clamp(tint.a + 0.22 * day * min(sky_reflect, 1.0), 0.0, 0.92);
	float a = max(base_a, r_amt);
	float glow_on = 1.0;
	if (!FRONT_FACING) {
		// From the room you look out through it: nearly clear, and its glow is for the street only.
		r_amt *= 0.35;
		a = max(0.12, r_amt);
		glow_on = 0.0;
	}
	ALBEDO = tint.rgb * mix(1.0, 0.5, day);
	ALPHA = a;
	ROUGHNESS = 0.05;
	SPECULAR = 0.7;
	// Blending multiplies everything by ALPHA: divide so the reflection arrives whole.
	// A lit room is brightest toward its ceiling lamp and falls off to the sides and the sill.
	float glow = mix(0.62, 1.12, smoothstep(1.0, 0.15, UV.y)) * (1.0 - 0.28 * pow(abs(UV.x * 2.0 - 1.0), 2.0));
	EMISSION = refl * r_amt / max(a, 0.05) + lit_color * lit * lit_energy * glow * glow_on;
}
