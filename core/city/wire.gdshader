shader_type spatial;
// Overhead wires (F-058 slice 4a): a ribbon turned to the camera, never thinner than about a
// pixel, fainter instead. NORMAL = along the wire, UV = (side, half width),
// UV2.y = feeder + seed (0..1).
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never, blend_mix;
#include "res://core/soi/shaders/soi_clip.gdshaderinc"

global uniform vec4 water_sky_zenith;   // a = daylight
global uniform vec4 ruin_world;

uniform vec3 wire_color : source_color = vec3(0.10, 0.10, 0.11);
uniform vec2 fade_m = vec2(500.0, 900.0);
// The least of it drawn, however thin; 0 = as thin as it is. Transmission lines are drawn
// with some, or they could not be seen from the next tower.
uniform float faintest : hint_range(0.0, 1.0) = 0.0;
// 0 = part of a tower: it does not come down with the wires.
uniform float falls : hint_range(0.0, 1.0) = 1.0;

varying vec3 v_pos;
varying float v_alpha;
varying vec2 v_px;    // across the wire and its half width, in pixels

void vertex() {
	float seed = fract(UV2.y);
	vec3 p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 to_cam = CAMERA_POSITION_WORLD - p;
	float dist = max(length(to_cam), 0.05);
	float px = 2.0 * dist / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	// Wide enough for the soft edge the fragment stage draws: a hard edge a pixel wide breaks
	// up into dashes as it steps from row to row.
	float hw = UV.y / px;
	float want_px = max(hw, 0.5) + 1.0;
	float want = want_px * px;
	vec3 side = cross(normalize(NORMAL), to_cam / dist);
	float sl = length(side);
	side = sl > 0.001 ? side / sl : vec3(0.0);
	v_px = vec2(UV.x * want_px, max(hw, 0.5));
	v_alpha = clamp(hw * 3.0, faintest, 1.0) * (1.0 - smoothstep(fade_m.x, fade_m.y, dist));
	// In a place left alone the wires come down one by one, between 8 and 30 years.
	if (falls > 0.5 && ruin_world.x > 8.0 + 22.0 * seed) {
		v_alpha = 0.0;
		want = 0.0;
	}
	p += side * (UV.x * want);
	v_pos = p;
	POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(p, 1.0));
}

void fragment() {
	soi_clip_fragment(v_pos);
	if (v_alpha < 0.01) {
		discard;
	}
	ALBEDO = wire_color * (0.02 + 0.98 * clamp(water_sky_zenith.a, 0.0, 1.0));
	ALPHA = v_alpha * clamp(v_px.y + 0.5 - abs(v_px.x), 0.0, 1.0);
}
