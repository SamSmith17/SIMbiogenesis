// Wind you can see (F-048 slice 4): the steady lean of plants in strong wind
// and the gust field that travels downwind. The line-for-line MIRROR of
// vegetation/veg_wind_look.gd (VegWindLook): edit both. The selftest
// vegetation/veg_wind_look_selftest.gd parses the constants below.
// Included by wind_vertex.gdshaderinc (bark, foliage, leaf canopy, grass) and
// by veg_impostor.gdshader, so near meshes and far cards lean alike.
// Vertex work, plus one multiply-add in the fragment for the sheen. No
// instance uniforms. Parameters carry a vwl_ prefix: a parameter named like a
// uniform of an including shader does not compile.
#ifndef VEG_WIND_LOOK_INC
#define VEG_WIND_LOOK_INC

// Where the gust field has travelled to (m, wrapped to its period). Pushed
// every frame by VegetationWindDriver; declared in project.godot.
global uniform vec2 veg_gust_drift;

const float VWL_LEAN_CALM_MS = 3.0;
const float VWL_LEAN_REF_MS = 20.0;
const float VWL_LEAN_MAX_RAD = 0.55;
const float VWL_LEAN_H0_M = 6.0;
const float VWL_GRASS_LEAN_MAX_RAD = 0.9;
const float VWL_GRASS_LEAN_H0_M = 0.12;
const float VWL_STRENGTH_GATE = 0.0005;
const float VWL_GUST_PERIOD_M = 360.0;
const float VWL_GUST_KA = 3.0;
const float VWL_GUST_KB = 5.0;
const float VWL_GUST_CROSS_M = 400.0;
const float VWL_GUST_BEND_A = 0.7;
const float VWL_GUST_BEND_B = 0.9;
const float VWL_GUST_B_SHARE = 0.8;
const float VWL_GUST_GAIN = 0.36;
const float VWL_GUST_FROM_MS = 6.0;
const float VWL_GUST_FULL_MS = 14.0;
const float VWL_GUST_LULL = 0.5;
const float VWL_SHEEN_GUST_FULL = 0.4;
const float VWL_SHEEN_CONIFER = 0.22;
const float VWL_SHEEN_BROADLEAF = 0.5;
const float VWL_SHEEN_SHRUB = 0.4;
const float VWL_SHEEN_GRASS = 0.55;
const float VWL_SHEEN_GAIN = 0.6;
const vec3 VWL_SHEEN_PALE = vec3(0.04, 0.05, 0.035);

// Lean angle (radians) far above the base: 0 in calm, rising, never past max_rad.
float vwl_lean_rad(float speed_ms, float max_rad) {
	float u = max(speed_ms - VWL_LEAN_CALM_MS, 0.0) / VWL_LEAN_REF_MS;
	float u2 = u * u;
	return max_rad * u2 / (1.0 + u2);
}

// The lean as a world offset for a point h_m above the base: downwind by an
// amount that is 0 at the base, and down a little so the trunk keeps its length.
vec3 vwl_lean_world(float h_m, float theta, float h0, vec2 downwind) {
	float h = max(h_m, 0.0);
	float d = theta * h * h / (h + h0);
	float drop = 0.5 * d * d / max(h, 0.001);
	return vec3(downwind.x * d, -drop, downwind.y * d);
}

// A world vector in an instance's own frame (the basis may turn and scale).
vec3 vwl_to_local(mat3 m, vec3 w) {
	return vec3(
		dot(w, m[0]) / max(dot(m[0], m[0]), 1e-8),
		dot(w, m[1]) / max(dot(m[1], m[1]), 1e-8),
		dot(w, m[2]) / max(dot(m[2], m[2]), 1e-8));
}

// The gust field at a world spot: 0 (lull) .. 1 (gust). Fronts across the
// wind, bent along their length; veg_gust_drift.x is how far it has travelled
// along the wind. vwl_dir is the unit downwind direction.
float vwl_gust_field(vec2 vwl_xz, vec2 vwl_dir) {
	float s = (dot(vwl_xz, vwl_dir) - veg_gust_drift.x) * (6.283185307 / VWL_GUST_PERIOD_M);
	float c = dot(vwl_xz, vec2(-vwl_dir.y, vwl_dir.x)) * (6.283185307 / VWL_GUST_CROSS_M);
	float f = sin(VWL_GUST_KA * s + VWL_GUST_BEND_A * sin(c))
		+ VWL_GUST_B_SHARE * sin(VWL_GUST_KB * s + VWL_GUST_BEND_B * sin(2.0 * c + 1.0));
	return clamp(0.5 + f * VWL_GUST_GAIN, 0.0, 1.0);
}

// The gust at a plant: x = the wind it feels, y = the sheen 0..1 (the passing
// gust as a lighter band). In ordinary wind (under VWL_GUST_FROM_MS) this
// returns (mean, 0) without evaluating the field.
vec2 vwl_gust(float vwl_speed, float vwl_gust01, vec2 vwl_xz, vec2 vwl_dir) {
	float gw = smoothstep(VWL_GUST_FROM_MS, VWL_GUST_FULL_MS, vwl_speed);
	float w = gw * vwl_gust01;
	if (w <= 0.0) {
		return vec2(vwl_speed, 0.0);
	}
	float f = vwl_gust_field(vwl_xz, vwl_dir);
	return vec2(vwl_speed * (1.0 + w * ((1.0 + VWL_GUST_LULL) * f - VWL_GUST_LULL)),
		gw * min(vwl_gust01 / VWL_SHEEN_GUST_FULL, 1.0) * f);
}

// How strongly a kind of plant shows the sheen (wind_profile: 0 conifer,
// 1 broadleaf, 2 shrub, 3 grass).
float vwl_sheen_amount(float vwl_profile) {
	if (vwl_profile < 0.5) {
		return VWL_SHEEN_CONIFER;
	}
	if (vwl_profile < 1.5) {
		return VWL_SHEEN_BROADLEAF;
	}
	if (vwl_profile < 2.5) {
		return VWL_SHEEN_SHRUB;
	}
	return VWL_SHEEN_GRASS;
}

// The sheen on a colour (fragment): lighter and a little paler. 0 = unchanged.
vec3 vwl_sheen_lift(vec3 vwl_albedo, float vwl_sheen) {
	return vwl_albedo * (1.0 + VWL_SHEEN_GAIN * vwl_sheen) + VWL_SHEEN_PALE * vwl_sheen;
}

#endif
