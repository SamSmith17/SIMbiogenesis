// Glass inside a house with a plan (F-043): a pane in a partition. It goes
// with its wall in a cutaway (see house_surface.gdshaderinc).
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never;

#include "res://core/house/house_surface.gdshaderinc"

void vertex() {
	v_c0 = CUSTOM0;
	v_c1 = CUSTOM1;
	v_nlocal = NORMAL;
	VERTEX = house_cut_vertex(VERTEX, CUSTOM0, CUSTOM1);
	v_local = VERTEX;
}

// Look pass 2026-12: a pane reflects the sky. By day the room behind is dimmer than outside, so the
// glass reads dark with the sky in it, more at a glancing angle (Schlick, two faces); after dark the
// reflection goes and a lit room shows through. The sky is the two colours the water uses.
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
	// Faint waviness of float glass, so a row of panes does not reflect as one sheet.
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	rw.y += 0.05 * sin(wp.x * 1.7 + wp.z * 2.3 + wp.y * 0.9);
	float up = smoothstep(-0.12, 0.10, rw.y);
	vec3 sky = mix(water_sky_horizon.rgb, water_sky_zenith.rgb, pow(clamp(rw.y, 0.0, 1.0), 0.5));
	// Below the horizon the pane mirrors the land: darker, greener.
	vec3 land = water_sky_horizon.rgb * vec3(0.20, 0.26, 0.16);
	vec3 refl = mix(land, sky, up);
	float day = 1.0 - clamp(npc_night, 0.0, 1.0);
	float r_amt = clamp(fres * (0.55 + 0.45 * day) + 0.10 * day, 0.0, 1.0) * sky_reflect;
	r_amt = clamp(r_amt, 0.0, 1.0);
	// The pane's own darkness by day (the unlit room behind it).
	float base_a = clamp(COLOR.a + 0.30 * day * sky_reflect, 0.0, 0.92);
	float a = max(base_a, r_amt);
	ALBEDO = pow(COLOR.rgb, vec3(2.2)) * mix(1.0, 0.45, day * min(sky_reflect, 1.0));
	ALPHA = a;
	ROUGHNESS = 0.06;
	SPECULAR = 0.7;
	// Blending multiplies everything by ALPHA: divide so the reflection arrives whole.
	EMISSION = refl * r_amt / max(a, 0.05);
}
