// Shared vegetation wind displacement — include from foliage/bark/canopy shaders.
uniform float wind_strength : hint_range(0.0, 0.3) = 0.03;
uniform float wind_speed_ms : hint_range(0.0, 40.0) = 2.0;
uniform float gust_intensity : hint_range(0.0, 1.0) = 0.0;
uniform vec2 wind_direction = vec2(0.0, 1.0);
uniform float sway_frequency : hint_range(0.2, 2.0) = 0.7;
// 0 = conifer, 1 = deciduous, 2 = shrub, 3 = grass (bark is 0.15 on every tree)
uniform float wind_profile = 0.0;

#include "res://vegetation/veg_wind_look.gdshaderinc"

// `model3` = mat3(MODEL_MATRIX). The wind is a WORLD direction and the vertex
// is in the instance's own frame (each instance has its own yaw and scale),
// so the direction is turned into that frame first. `vertex` is after growth.
// `sheen_out`: 0..1, the passing gust as a lighter band, for the fragment
// (vwl_sheen_lift). 0 in ordinary wind and at wind_strength 0.
vec3 apply_vegetation_wind(vec3 vertex, vec3 inst_pos, mat3 model3, float top_mask, float vert_phase, out float sheen_out) {
	vec2 wind_world = wind_direction;
	if (dot(wind_world, wind_world) < 1e-4) {
		wind_world = vec2(0.0, 1.0);
	} else {
		wind_world = normalize(wind_world);
	}
	// The same direction in the instance's frame (unit length: the sway below
	// keeps its old size in model units).
	vec2 downwind = vwl_to_local(model3, vec3(wind_world.x, 0.0, wind_world.y)).xz;
	float dw_len = length(downwind);
	if (dw_len > 1e-6) {
		downwind = downwind / dw_len;
	} else {
		downwind = wind_world;
	}
	vec2 crosswind = vec2(-downwind.y, downwind.x);

	// The wind THIS plant feels: the mean, or more or less of it as a gust or a
	// lull passes over (one value per instance, so trunk and crown agree).
	// wind_strength 0 (the impostor bake, a still studio) = no gust, no lean.
	float look_gate = clamp(wind_strength / VWL_STRENGTH_GATE, 0.0, 1.0);
	float local_ms = wind_speed_ms;
	sheen_out = 0.0;
	if (look_gate > 0.0) {
		vec2 gust_here = vwl_gust(wind_speed_ms, gust_intensity, inst_pos.xz, wind_world);
		local_ms = gust_here.x;
		sheen_out = gust_here.y * look_gate * vwl_sheen_amount(wind_profile);
	}
	// Height above the base in metres, taken before the sway moves the vertex.
	float height_m = vertex.y * length(model3[1]);

	float trunk_scale = mix(0.30, mix(1.0, 0.10, step(1.5, wind_profile)), step(0.5, wind_profile));
	float branch_scale = mix(1.20, mix(0.80, 0.60, step(1.5, wind_profile)), step(0.5, wind_profile));
	float leaf_scale = mix(0.20, mix(1.00, 1.20, step(1.5, wind_profile)), step(0.5, wind_profile));

	// Ceiling raised from 1.6 to 3.0 for extreme weather. The old cap saturated
	// near 19 m/s, so a 30 m/s damaging-wind event bent the canopy no harder
	// than an ordinary gusty afternoon — the hazard existed in the simulation
	// and was invisible in the trees. 3.0 saturates near 36 m/s (Beaufort 12),
	// and ordinary weather never reaches the new headroom, so every normal
	// scene is unchanged.
	float speed_t = clamp(local_ms / 12.0, 0.05, 3.0);
	float amp = wind_strength * (0.35 + speed_t * 0.85);
	float world_phase = inst_pos.x * 0.17 + inst_pos.z * 0.13;
	float t = TIME * sway_frequency;

	float trunk_sway = sin(t * 0.55 + world_phase) * amp * top_mask * top_mask * trunk_scale;
	float branch = sin(t * 1.85 + world_phase * 1.7 + vert_phase) * amp * 0.65 * top_mask * branch_scale;
	float flutter = sin(t * 9.5 + vert_phase * 3.1) * amp * 0.22 * top_mask * leaf_scale;

	float gust_n = sin(t * 2.3 + inst_pos.x * 0.05) * sin(t * 3.7 + inst_pos.z * 0.04);
	float gust = gust_n * gust_intensity * amp * 0.35 * top_mask;

	float disp = (trunk_sway + branch + flutter + gust) * speed_t;
	float cross = sin(t * 2.1 + world_phase * 2.3 + vert_phase) * amp * 0.18 * top_mask * branch_scale * speed_t;

	vertex.x += downwind.x * disp + crosswind.x * cross;
	vertex.z += downwind.y * disp + crosswind.y * cross;

	if (wind_profile > 0.5 && wind_profile < 1.5) {
		vertex.y += sin(t * 11.0 + vert_phase) * amp * 0.08 * top_mask * leaf_scale * speed_t;
	}

	// The steady LEAN the sway above whips about. A function of the height
	// above the base in METRES only (never of top_mask, which differs between
	// bark, cards and shells), so a crown stays on its trunk; 0 at the base.
	if (look_gate > 0.0 && local_ms > VWL_LEAN_CALM_MS) {
		float lean_max = VWL_LEAN_MAX_RAD;
		float lean_h0 = VWL_LEAN_H0_M;
		if (wind_profile > 2.5) {
			lean_max = VWL_GRASS_LEAN_MAX_RAD;
			lean_h0 = VWL_GRASS_LEAN_H0_M;
		}
		float theta = vwl_lean_rad(local_ms, lean_max) * look_gate;
		vec3 lean = vwl_lean_world(height_m, theta, lean_h0, wind_world);
		vertex += vwl_to_local(model3, lean);
	}

	return vertex;
}
