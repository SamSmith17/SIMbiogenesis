shader_type spatial;
render_mode cull_disabled, diffuse_burley;

#include "res://vegetation/veg_lighting.gdshaderinc"
#include "res://vegetation/veg_wind_look.gdshaderinc"

// Vines on a trellis (VineGrower meshes). The mesh is the vine fully grown;
// this grows it through the season with nothing rebuilt:
//   UV.x   part: 0 leaf, 1 fruit, 2 woody, 3 flower, 4 green stem
//   UV.y   a 0..1 seed (fruit: the season share at which it is ripe)
//   UV2.x  a1, CUSTOM0.w a0, CUSTOM0.xyz the pivot it grows out of
// Stems and leaves: a0 / a1 are shares of the vine's full extension; fruit and
// flowers: shares of the season. VineTrellis sets season_f twice a second
// (< 0 not planted, > 1 dormant).

uniform float season_f = 0.6;
uniform float fixed_f = -1.0;
// The vine reaches its full extension at this share of the season.
uniform float mature = 0.5;
uniform float sen_from = 0.85;
// Perennials drop their leaves here (1 = annuals keep them to the end).
uniform float drop_at = 1.0;
uniform float pick_at = 2.0;
// Annual beds stand bare this share of each cycle before they are sown.
uniform float fallow = 0.0;
uniform vec3 unripe : source_color = vec3(0.4, 0.58, 0.26);
uniform vec3 autumn : source_color = vec3(0.62, 0.56, 0.28);
uniform float sway = 0.01;
// The world's wind (VegetationWindDriver sets these four times a second, the
// same names as wind_vertex.gdshaderinc). A vine is tied to its trellis, so
// nothing leans as a whole: leaves bend downwind about their stalks and
// flutter, flowers with them, and hanging fruit swings on its stalk. The
// amounts are estimates for the look (no plant-mechanics model).
uniform float wind_speed_ms = 2.0;
uniform float gust_intensity = 0.0;
uniform vec2 wind_direction = vec2(0.0, 1.0);

varying vec3 v_col;
varying float v_part;

void vertex() {
	float f = fixed_f >= 0.0 ? fixed_f : season_f;
	float part = UV.x;
	v_part = part;
	vec3 piv = CUSTOM0.xyz;
	float a0 = CUSTOM0.w;
	float a1 = UV2.x;
	bool planted = f >= 0.0;
	bool dormant = f > 1.0;
	float g = clamp(f / max(mature, 0.05), 0.0, 1.0);
	// Extension follows a logistic-like curve: slow, fast, slow.
	float ext = g * g * (3.0 - 2.0 * g);
	float s = 1.0;
	bool absent = false;
	vec3 col = COLOR.rgb;
	if (part > 1.5 && part < 2.5) {
		absent = !planted;
	} else if (part < 0.5 || part > 3.5) {
		absent = !planted || dormant || f < fallow;
		s = a1 - a0 < 1e-4 ? step(a0, ext) : smoothstep(a0, a1, ext);
		absent = absent || ext < a0 || s <= 0.001;
		float old_age = smoothstep(sen_from, min(drop_at, 1.0), f);
		col = mix(col, autumn * (part < 0.5 ? 1.0 : 0.85), old_age * (part < 0.5 ? 0.85 : 0.5));
		if (part < 0.5 && drop_at < 0.999 && f > drop_at) {
			absent = true;
		}
	} else if (part > 0.5 && part < 1.5) {
		float grow = smoothstep(a0, a1, f);
		float ripe = smoothstep(UV.y, UV.y + 0.08, f);
		col = mix(unripe, COLOR.rgb, ripe);
		s = mix(0.1, 1.0, grow);
		absent = !planted || dormant || grow <= 0.001 || f > pick_at;
	} else {
		float show = smoothstep(a0, a0 + 0.02, f) * (1.0 - smoothstep(a1 - 0.02, a1, f));
		s = show;
		absent = !planted || dormant || show <= 0.001;
	}
	if (absent) {
		VERTEX = piv;
	} else {
		VERTEX = piv + (VERTEX - piv) * s;
		bool leafy = part < 0.5 || (part > 2.5 && part < 3.5);
		bool fruit = part > 0.5 && part < 1.5;
		if (leafy || fruit) {
			mat3 m3 = mat3(MODEL_MATRIX);
			vec2 wdir = length(wind_direction) > 1e-4 ? normalize(wind_direction) : vec2(0.0, 1.0);
			vec3 piv_w = (MODEL_MATRIX * vec4(piv, 1.0)).xyz;
			float wind = vwl_gust(wind_speed_ms, gust_intensity, piv_w.xz, wdir).x;
			// 0 in calm, about a third at 8 m/s, all of it from 20 m/s.
			float w = clamp((wind - 1.0) / 19.0, 0.0, 1.0);
			w = w * (2.0 - w);
			vec3 down_l = normalize(vwl_to_local(m3, vec3(wdir.x, 0.0, wdir.y)));
			vec3 dv = VERTEX - piv;
			float r = length(dv);
			float seed = UV.y;
			if (leafy) {
				// Bend downwind about the stalk (tips move most) and flutter
				// faster as the wind rises.
				// The blade turns rigidly about the axis across the wind, so its
				// tip goes downwind and it keeps its size.
				float fq = 1.3 + 5.0 * w;
				float fl = sin(TIME * fq + seed * 6.283 + piv.y * 1.7);
				float th = w * (1.05 + 0.35 * fl);
				vec3 ax = cross(vec3(0.0, 1.0, 0.0), down_l);
				if (dot(ax, ax) > 1e-6) {
					ax = normalize(ax);
					float cs = cos(th);
					float sn = sin(th);
					dv = dv * cs + cross(ax, dv) * sn + ax * dot(ax, dv) * (1.0 - cs);
					VERTEX = piv + dv;
				}
				VERTEX.x += sin(TIME * 1.3 + seed * 6.283 + piv.y) * sway * s;
				VERTEX.z += cos(TIME * 1.1 + seed * 4.0 + piv.x) * sway * s;
			} else {
				// A pendulum about the top of the stalk: pushed downwind, swinging
				// round it (about 2.5 rad/s, a 1.5 m pendulum's; estimate).
				float sw = sin(TIME * 2.5 + seed * 6.283 + piv.x * 0.9);
				float ang = w * (0.2 + 0.12 * sw);
				VERTEX += down_l * r * ang;
				VERTEX.y += r * ang * ang * 0.5;
			}
		}
	}
	v_col = col * (part < 0.5 ? (0.9 + 0.2 * UV.y) : 1.0);
}

void fragment() {
	// Leaves and stems: the same sky fill as the rest of the vegetation, so a
	// pergola seen from below is not black where the world's ambient is ~0.
	vec3 c = veg_saturate(v_col, veg_saturation);
	ALBEDO = c * (FRONT_FACING ? 1.0 : VEG_BACK_FACE);
	EMISSION = c * veg_fill_amount();
	ROUGHNESS = v_part > 0.5 && v_part < 1.5 ? 0.42 : (v_part > 1.5 && v_part < 2.5 ? 0.92 : 0.72);
	SPECULAR = 0.35;
	BACKLIGHT = v_part < 0.5 || (v_part > 2.5 && v_part < 3.5) ? c * 0.45 : vec3(0.0);
}
