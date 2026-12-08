shader_type spatial;
// One snowflake, hailstone or ice crystal (PrecipitationVfx; rules in
// WinterLook). Only the particle's PLACE and velocity axis come from the
// particle system: its size, flutter, fade and glint are worked out here from
// its number and its age, so they stand still when the emitter's clock does.
//
// A flake is a soft round dot facing the eye. In wind it is drawn as a streak
// along its own velocity (the particle system aligns each particle's Y axis to
// its velocity), as long as it travels in a camera shutter's time. A stone is
// a hard-edged ball. An ice crystal shows only while it glints.
//
// Unshaded, lit by the day itself (water_sky_zenith.a, the daylight Main
// already publishes) down to a small floor, so snow is dark at night.
// Every name here starts with pp_ (a local named like a uniform of an
// included file does not compile). No TIME, no sine hash, no instance uniform.
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, fog_disabled;

// Metres across, and along its velocity (a streak when longer than across).
uniform float pp_size = 0.03;
uniform float pp_length = 0.03;
// Each particle is between (1 - pp_size_var) and 1 of the size.
uniform float pp_size_var = 0.5;
// true: drawn along the particle's velocity. false: a plain dot facing the eye.
uniform bool pp_streak = true;
// 1 a soft flake, 0 a hard-edged stone.
uniform float pp_soft = 1.0;
uniform vec4 pp_color : source_color = vec4(0.95, 0.97, 1.0, 0.9);
// Share of its colour kept in the dark.
uniform float pp_light_floor = 0.06;
// 1 = an ice crystal: invisible but for its glints.
uniform float pp_sparkle = 0.0;
// How far (m) a flake wanders sideways as it falls.
uniform float pp_flutter = 0.0;
// Nothing is drawn nearer the eye than this; full from 2.5 times it.
uniform float pp_near_m = 0.5;
// Never narrower than this angle from the eye (radians; 0 = its real size):
// a gale's small crystals stay about a pixel wide instead of vanishing.
uniform float pp_min_angle = 0.0;
// Each particle is between (1 - this) and (1 + this) of the colour: flakes
// lighter and darker than the air they fly in, at every depth.
uniform float pp_bright_var = 0.0;
// The scene's light under a storm or snow sky (1 = an open sky).
uniform float pp_scene_light = 1.0;

// rgb the sky overhead, a = daylight 0..1 (Main pushes it for the water).
global uniform vec4 water_sky_zenith;

varying vec2 pp_uv;
varying float pp_show;
varying float pp_light;

float pp_hash(float pp_n) {
	float pp_p = fract(pp_n * 0.1031);
	pp_p *= pp_p + 33.33;
	pp_p *= pp_p + pp_p;
	return fract(pp_p);
}

void vertex() {
	vec3 pp_center = MODEL_MATRIX[3].xyz;
	vec3 pp_axis = MODEL_MATRIX[1].xyz;
	float pp_axis_len = length(pp_axis);
	pp_axis = pp_axis_len > 0.00001 ? pp_axis / pp_axis_len : vec3(0.0, -1.0, 0.0);
	float pp_id = float(INSTANCE_ID);
	float pp_r0 = pp_hash(pp_id + 0.5);
	float pp_r1 = pp_hash(pp_id * 1.37 + 11.0);
	float pp_r2 = pp_hash(pp_id * 2.11 + 23.0);
	float pp_age = clamp(INSTANCE_CUSTOM.y, 0.0, 1.0);

	// A calm flake wanders: two slow swings across its fall, its own each.
	if (pp_flutter > 0.0001) {
		vec3 pp_s0 = cross(pp_axis, vec3(0.31, 0.2, 0.93));
		float pp_s0_len = length(pp_s0);
		pp_s0 = pp_s0_len > 0.001 ? pp_s0 / pp_s0_len : vec3(1.0, 0.0, 0.0);
		vec3 pp_s1 = cross(pp_axis, pp_s0);
		pp_center += (pp_s0 * sin(pp_age * (9.0 + 14.0 * pp_r1) + pp_r0 * 6.2832)
				+ pp_s1 * sin(pp_age * (7.0 + 11.0 * pp_r2) + pp_r1 * 6.2832)) * pp_flutter;
	}

	vec3 pp_cam = INV_VIEW_MATRIX[3].xyz;
	vec3 pp_to_cam = pp_cam - pp_center;
	float pp_dist = length(pp_to_cam);
	pp_to_cam = pp_dist > 0.00001 ? pp_to_cam / pp_dist : vec3(0.0, 0.0, 1.0);

	float pp_sz = pp_size * mix(1.0 - clamp(pp_size_var, 0.0, 0.95), 1.0, pp_r2);
	float pp_wide = max(pp_sz, pp_dist * pp_min_angle);
	vec3 pp_side = INV_VIEW_MATRIX[0].xyz;
	vec3 pp_along = INV_VIEW_MATRIX[1].xyz;
	float pp_len = pp_sz;
	if (pp_streak) {
		// The velocity as the eye sees it: a flake coming straight at the eye
		// is a dot, one crossing the view a streak.
		vec3 pp_flat = pp_axis - pp_to_cam * dot(pp_axis, pp_to_cam);
		float pp_flat_len = length(pp_flat);
		if (pp_flat_len > 0.02) {
			pp_along = pp_flat / pp_flat_len;
			pp_side = cross(pp_along, pp_to_cam);
			pp_len = max(pp_sz, pp_length * (pp_sz / max(pp_size, 0.0001)) * pp_flat_len);
		}
	}

	// Grow in, fade out, and nothing against the eye.
	pp_show = smoothstep(0.0, 0.04, pp_age) * (1.0 - smoothstep(0.93, 1.0, pp_age))
			* smoothstep(pp_near_m, pp_near_m * 2.5, pp_dist);
	if (pp_sparkle > 0.5) {
		// A crystal turns as it falls and flashes when a face catches the sun.
		float pp_turn = sin(pp_age * (40.0 + 60.0 * pp_r1) + pp_r0 * 6.2832);
		float pp_glint = clamp((pp_turn - 0.93) / 0.07, 0.0, 1.0);
		pp_show *= pp_glint * water_sky_zenith.a;
	}
	// Pushed toward both ends, so few flakes are exactly the colour of the air.
	float pp_bright = pp_r0 * 2.0 - 1.0;
	pp_bright = sign(pp_bright) * sqrt(abs(pp_bright));
	pp_light = mix(pp_light_floor, 1.0, clamp(water_sky_zenith.a, 0.0, 1.0)) * pp_scene_light
			* (1.0 + pp_bright_var * pp_bright);

	// QuadMesh of size 1: VERTEX.xy in [-0.5, 0.5].
	vec3 pp_world = pp_center + pp_side * VERTEX.x * pp_wide + pp_along * VERTEX.y * max(pp_len, pp_wide);
	pp_uv = VERTEX.xy * 2.0;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(pp_world, 1.0);
}

void fragment() {
	float pp_d = clamp(length(pp_uv), 0.0, 1.5);
	float pp_soft_a = 1.0 - smoothstep(0.1, 1.0, pp_d);
	float pp_hard_a = 1.0 - smoothstep(0.82, 0.98, pp_d);
	float pp_a = mix(pp_hard_a, pp_soft_a, clamp(pp_soft, 0.0, 1.0));
	// A stone is a ball: lighter above, darker toward its rim.
	float pp_ball = mix(0.72 + 0.28 * clamp(pp_uv.y * 0.5 + 0.5, 0.0, 1.0) - 0.18 * pp_d * pp_d, 1.0,
			clamp(pp_soft, 0.0, 1.0));
	ALBEDO = pp_color.rgb * pp_light * pp_ball;
	ALPHA = pp_color.a * pp_a * pp_show;
}
