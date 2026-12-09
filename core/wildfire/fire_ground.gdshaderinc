// F-048 slice 8c: a wildfire's mark on the ground and the plants, read from ONE shader-global map.
//
// WildfireGround (core/wildfire/wildfire_ground.gd) publishes the arrival map of the fire in play as
// a float texture (R arrival hours since ignition x mask, G mask, B fuel class x mask, A flaming +
// smouldering hours x mask) and two vec4 globals, declared in project.godot [shader_globals] (never
// added at runtime). Behind the front the ground is charred (black, ash grey in patches) and plants
// go dark; the burning edge glows; at night the smouldering ground glows in specks for some hours,
// fading. Ahead of the front nothing.
//
// Rules this file keeps:
//   * with no fire (fire_ground.w = 0) every function returns its input or zero BEFORE it samples:
//     the shaders that include it draw exactly as before;
//   * a material drawn outside the world (the impostor bake, a studio) passes receive 0 (the readers
//     pass cloud_shadow_receive, which such materials already set to 0);
//   * the clock is hours since ignition (fire_ground_b.x), small enough for float32.
// Every name here is fg_ / FG_ or fire_: an include's names must not collide with its includer's.
global uniform sampler2D fire_ground_tex;
// ( texel-edge x, texel-edge z, size in metres, on 0 / 1 )
global uniform vec4 fire_ground;
// ( now in hours since ignition, night 0..1, ember gain, char strength )
global uniform vec4 fire_ground_b;

// mirror of WildfireSpread.FLAME_H (grass, shrub, broadleaf, conifer), hours
const float FG_FLAME_GRASS = 0.05;
const float FG_FLAME_SHRUB = 0.2;
const float FG_FLAME_TREE = 0.7;

float fg_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float fg_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = fg_hash(i);
	float b = fg_hash(i + vec2(1.0, 0.0));
	float c = fg_hash(i + vec2(0.0, 1.0));
	float d = fg_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// ( char 0..1, embers 0..1, flaming 0..1, mask 0..1 ) at a world point. All zero with no fire.
vec4 fire_ground_state(vec3 wp, float receive) {
	if (fire_ground.w < 0.5 || receive <= 0.0 || fire_ground.z <= 0.0) {
		return vec4(0.0);
	}
	vec2 uv = (wp.xz - fire_ground.xy) / fire_ground.z;
	if (uv.x <= 0.0 || uv.y <= 0.0 || uv.x >= 1.0 || uv.y >= 1.0) {
		return vec4(0.0);
	}
	vec4 s = textureLod(fire_ground_tex, uv, 0.0);
	if (s.g < 0.02) {
		return vec4(0.0);
	}
	float a = s.r / s.g;
	float fuel = s.b / s.g;
	float life = s.a / s.g;
	// The edge of the burn wanders a little within a cell.
	float wob = (fg_noise(wp.xz * 0.09) - 0.5) * 0.16;
	float t = fire_ground_b.x - a + wob;
	float mask = smoothstep(0.25, 0.75, s.g + wob * 2.0) * receive;
	if (t < 0.0 || mask <= 0.0) {
		return vec4(0.0);
	}
	float flame_h = fuel >= 2.5 ? FG_FLAME_TREE : (fuel >= 1.5 ? FG_FLAME_SHRUB : FG_FLAME_GRASS);
	float ch = smoothstep(0.0, flame_h * 0.5 + 0.02, t);
	float ember = (1.0 - smoothstep(flame_h * 0.5, max(life, flame_h + 0.1), t));
	float fl = 1.0 - smoothstep(0.0, flame_h, t);
	return vec4(ch, ember, fl, mask);
}

// The fire's whole mark in one go (the state is read once): returns the albedo of ground (kind 0) or
// a plant (kind 1) after the fire; `emission` the light the ground gives off (the burning edge and,
// mostly at night, embers in spots); `amount` how far the point is burnt, 0..1.
// Burnt ground is charcoal with patches of grey ash, at three grains (from the air, from a roof, at
// your feet); here and there the fire went round an island or only scorched it.
vec3 fire_ground_mark(vec3 albedo, vec3 wp, float kind, float receive, out vec3 emission, out float amount) {
	emission = vec3(0.0);
	amount = 0.0;
	if (fire_ground.w < 0.5) {
		return albedo;
	}
	vec4 st = fire_ground_state(wp, receive);
	if (st.w <= 0.0) {
		return albedo;
	}
	// Metres a pixel: a grain finer than the pixel is left out (it would only sparkle).
	float px = length(fwidth(wp.xz));
	// Two turned copies a grain: a value noise alone shows its square cells from the air.
	vec2 pr = vec2(wp.x * 0.8 - wp.z * 0.6, wp.x * 0.6 + wp.z * 0.8);
	float big = 0.5 * (fg_noise(wp.xz * 0.015 + vec2(3.7, 9.1)) + fg_noise(pr * 0.023 + vec2(11.3, 2.2)));
	float huge = fg_noise(pr * 0.0052 + vec2(1.3, 5.7));
	float mid = mix(0.5, fg_noise(pr * 0.13 + vec2(7.3, 1.9)), smoothstep(9.0, 3.0, px));
	float fine = kind > 0.5 ? 0.5 : mix(0.5, fg_noise(wp.xz * 1.1), smoothstep(1.2, 0.4, px));
	float island = smoothstep(0.6, 0.7, big * 0.62 + huge * 0.3 + mid * 0.08);
	float ch = st.x * st.w * fire_ground_b.w * (1.0 - 0.85 * island);
	// Ash lies in drifts (where the fuel was heavy) with a finer mottle in them.
	float ash = smoothstep(0.3, 0.72, (1.0 - big) * 0.5 + huge * 0.22 + mid * 0.2 + fine * 0.08);
	vec3 coal = vec3(0.026, 0.023, 0.021) * (0.7 + 0.6 * fine) * (0.8 + 0.4 * mid);
	vec3 ashc = mix(vec3(0.13, 0.125, 0.12), vec3(0.3, 0.29, 0.275), fine * 0.5 + mid * 0.5);
	vec3 burnt = mix(coal, ashc, ash * (1.0 - kind) * 0.75);
	// Scorch browns before it blackens (and is all an island gets).
	vec3 scorch = albedo * vec3(0.5, 0.34, 0.2);
	amount = ch;
	if (kind < 0.5 && (st.y > 0.0 || st.z > 0.0)) {
		float night = fire_ground_b.y;
		// Embers in spots: logs and stumps a few metres across, with smaller sparks in them up close.
		float speck = smoothstep(0.6, 0.82, mid * 0.6 + fine * 0.25 + big * 0.15);
		float pulse = 0.7 + 0.3 * fg_hash(floor(wp.xz * 0.5));
		vec3 e = vec3(1.0, 0.28, 0.05) * st.y * st.y * speck * pulse * (0.05 + 3.2 * night);
		e += vec3(1.0, 0.45, 0.12) * st.z * (0.45 + 0.75 * mid) * (1.3 + 2.6 * night);
		emission = e * st.w * fire_ground_b.z * (1.0 - 0.8 * island);
	}
	return mix(albedo, mix(scorch, burnt, smoothstep(0.35, 1.0, ch)), ch);
}

// The albedo of ground (kind 0) or a plant (kind 1) after the fire.
vec3 fire_char_albedo(vec3 albedo, vec3 wp, float kind, float receive) {
	vec3 e;
	float a;
	return fire_ground_mark(albedo, wp, kind, receive, e, a);
}

// How far a point is burnt, 0..1 (plants: what keeps the sun out of a burnt crown).
float fire_char_amount(vec3 wp, float receive) {
	vec3 e;
	float a;
	fire_ground_mark(vec3(0.0), wp, 1.0, receive, e, a);
	return a;
}

// Light given off by the ground: the burning edge and, mostly at night, the embers.
vec3 fire_ground_emission(vec3 wp, float receive) {
	vec3 e;
	float a;
	fire_ground_mark(vec3(0.0), wp, 0.0, receive, e, a);
	return e;
}
