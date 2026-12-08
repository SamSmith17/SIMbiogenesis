shader_type spatial;
// Leaves, needle sprigs and twigs blown past the camera (VegWindDebris).
// One quad a particle; the shape comes from a small atlas
// (VegWindLook.debris_atlas_image: oval leaf, lobed leaf, sprig, twig).
// Only the particle's PLACE is taken from the particle system: its size,
// shape, colour and tumble are worked out here from its number, so a leaf
// turns in three dimensions and goes edge-on.
// Every name here starts with debris_ (a local named like a uniform of an
// included file does not compile).
render_mode cull_disabled, skip_vertex_transform, depth_draw_opaque;

uniform sampler2D debris_atlas : source_color, filter_linear_mipmap, repeat_disable;
// Width over length, and the shortest / longest length (m), per atlas cell.
uniform vec4 debris_aspect = vec4(0.5, 0.95, 0.45, 0.3);
uniform vec4 debris_len_min = vec4(0.04, 0.05, 0.06, 0.12);
uniform vec4 debris_len_max = vec4(0.09, 0.09, 0.12, 0.30);
uniform float debris_twig_share = 0.18;
// Share of broad leaves among the trees near (the rest shed sprigs).
uniform float debris_broadleaf = 0.5;
uniform vec3 debris_leaf_color : source_color = vec3(0.30, 0.42, 0.14);
uniform vec3 debris_needle_color : source_color = vec3(0.20, 0.29, 0.13);
uniform vec3 debris_twig_color : source_color = vec3(0.36, 0.26, 0.15);
// World direction the wind blows toward (unit, level) and its speed here.
uniform vec3 debris_wind = vec3(0.0, 0.0, 1.0);
uniform float debris_speed = 0.0;
uniform float debris_lifetime = 1.6;
// Nothing is drawn nearer the eye than debris_near_m; full size from debris_near_full_m.
uniform float debris_near_m = 1.5;
uniform float debris_near_full_m = 2.6;
// A leaf in shade keeps this share of its colour as its own light by day.
uniform float debris_light_floor = 0.22;
// Smallest size on screen, as an angle (radians): a far leaf stays a speck.
uniform float debris_min_angle = 0.0024;

// rgb the sky overhead, a = daylight 0..1 (Main pushes it for the water).
global uniform vec4 water_sky_zenith;

varying vec3 debris_tint;
varying float debris_cell;

float debris_hash(float debris_n) {
	float debris_p = fract(debris_n * 0.1031);
	debris_p *= debris_p + 33.33;
	debris_p *= debris_p + debris_p;
	return fract(debris_p);
}

float debris_pick(vec4 debris_set, int debris_i) {
	if (debris_i == 0) {
		return debris_set.x;
	}
	if (debris_i == 1) {
		return debris_set.y;
	}
	if (debris_i == 2) {
		return debris_set.z;
	}
	return debris_set.w;
}

vec3 debris_turn(vec3 debris_v, vec3 debris_axis, float debris_ang) {
	float debris_c = cos(debris_ang);
	float debris_s = sin(debris_ang);
	return debris_v * debris_c + cross(debris_axis, debris_v) * debris_s
			+ debris_axis * dot(debris_axis, debris_v) * (1.0 - debris_c);
}

void vertex() {
	vec3 debris_origin = MODEL_MATRIX[3].xyz;
	float debris_id = float(INSTANCE_ID);
	float debris_r0 = debris_hash(debris_id + 0.5);
	float debris_r1 = debris_hash(debris_id * 1.37 + 11.0);
	float debris_r2 = debris_hash(debris_id * 2.11 + 23.0);
	float debris_r3 = debris_hash(debris_id * 3.07 + 37.0);
	float debris_r4 = debris_hash(debris_id * 4.19 + 53.0);
	float debris_r5 = debris_hash(debris_id * 5.23 + 71.0);
	float debris_r6 = debris_hash(debris_id * 6.31 + 89.0);

	// Which shape: a twig, else a leaf or a sprig by the trees near.
	int debris_k = 3;
	if (debris_r0 >= debris_twig_share) {
		if (debris_r1 < debris_broadleaf) {
			debris_k = debris_r2 < 0.55 ? 0 : 1;
		} else {
			debris_k = 2;
		}
	}
	debris_cell = float(debris_k);
	float debris_len = mix(debris_pick(debris_len_min, debris_k), debris_pick(debris_len_max, debris_k), debris_r3);
	float debris_wid = debris_len * debris_pick(debris_aspect, debris_k);

	// Colour: its kind's, a little lighter or darker and warmer or cooler each.
	vec3 debris_base = debris_k == 3 ? debris_twig_color
			: (debris_k == 2 ? debris_needle_color : debris_leaf_color);
	debris_tint = debris_base * mix(0.7, 1.2, debris_r4)
			* vec3(1.0 + (debris_r5 - 0.5) * 0.24, 1.0, 1.0 - (debris_r5 - 0.5) * 0.2);

	// Tumble: a fixed random pose, then a spin about its own random axis.
	float debris_age = INSTANCE_CUSTOM.y;
	vec3 debris_axis0 = normalize(vec3(debris_r1 - 0.5, debris_r2 - 0.5, debris_r3 - 0.5) + vec3(0.0001, 0.0, 0.0));
	vec3 debris_axis1 = normalize(vec3(debris_r4 - 0.5, debris_r5 - 0.5, debris_r6 - 0.5) + vec3(0.0, 0.0001, 0.0));
	float debris_spin = debris_r6 * 6.2832 + debris_age * debris_lifetime * mix(5.0, 20.0, debris_r0)
			* (debris_r2 < 0.5 ? 1.0 : -1.0);
	vec3 debris_e1 = debris_turn(debris_turn(vec3(1.0, 0.0, 0.0), debris_axis0, debris_r5 * 6.2832), debris_axis1, debris_spin);
	vec3 debris_e2 = debris_turn(debris_turn(vec3(0.0, 1.0, 0.0), debris_axis0, debris_r5 * 6.2832), debris_axis1, debris_spin);

	// Grow in, shrink out; nothing against the eye; never smaller than a speck.
	float debris_dist = distance(debris_origin, CAMERA_POSITION_WORLD);
	float debris_show = smoothstep(0.0, 0.08, debris_age) * (1.0 - smoothstep(0.9, 1.0, debris_age))
			* smoothstep(debris_near_m, debris_near_full_m, debris_dist);
	float debris_grow = max(1.0, debris_dist * debris_min_angle / max(debris_wid, 0.001));
	debris_grow = min(debris_grow, 3.0);

	vec3 debris_off = (debris_e1 * VERTEX.x * debris_len + debris_e2 * VERTEX.y * debris_wid)
			* debris_show * debris_grow;
	// A little longer along the wind in a storm (the eye's own blur).
	float debris_stretch = 0.7 * smoothstep(18.0, 34.0, debris_speed);
	debris_off += debris_wind * dot(debris_off, debris_wind) * debris_stretch;

	vec3 debris_world = debris_origin + debris_off;
	VERTEX = (VIEW_MATRIX * vec4(debris_world, 1.0)).xyz;
	NORMAL = normalize((VIEW_MATRIX * vec4(cross(debris_e1, debris_e2), 0.0)).xyz);
}

void fragment() {
	vec2 debris_uv = vec2((floor(debris_cell + 0.5) + clamp(UV.x, 0.0, 1.0)) * 0.25, UV.y);
	vec4 debris_tex = texture(debris_atlas, debris_uv);
	vec3 debris_albedo = debris_tint * debris_tex.rgb;
	ALBEDO = debris_albedo;
	ROUGHNESS = 0.85;
	SPECULAR = 0.25;
	BACKLIGHT = debris_albedo * 0.5;
	// A floor on its light: a leaf in shade is dark, not black (the world's
	// ambient may be set to nothing), and nothing glows at night.
	EMISSION = debris_albedo * debris_light_floor * clamp(water_sky_zenith.a, 0.0, 1.0);
	ALPHA = debris_tex.a;
	ALPHA_SCISSOR_THRESHOLD = 0.4;
}
