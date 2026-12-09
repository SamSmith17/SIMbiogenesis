shader_type spatial;
// The bits a tornado whirls round its foot (F-048 slice 6b): one MultiMesh of small dark flecks, each
// on its own orbit. Where a fleck is comes from its INSTANCE_CUSTOM and the cosmetic clock alone
// (TornadoView sets t_fx; still while paused): it is lifted from the ground near the funnel, carried
// round (faster near the middle, counter-clockwise seen from above) and out, and dropped. Opaque,
// with depth: the dust volume (tornado_volume.gdshader) stops at them, so they sit inside the dust.
// Look only: nothing is damaged and nothing reads them.
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;

global uniform vec4 water_sky_horizon;  // rgb the haze

uniform float t_fx = 0.0;
uniform float spin = 1.0;
uniform float r0 = 40.0;
uniform float deb_r = 150.0;
uniform float deb_h = 150.0;
uniform float amt = 1.0;
uniform vec2 foot = vec2(0.0);       // the funnel's foot, metres from the node
uniform float min_px_r = 0.0;        // metres a pixel spans per metre of distance
uniform float exposure = 1.0;

varying float v_keep;
varying float v_tone;
varying vec2 v_q;

void vertex() {
	vec4 c = INSTANCE_CUSTOM;   // x how far out, y where in its flight, z where round, w size and kind
	float life = fract(c.y + t_fx * (0.018 + 0.03 * c.w));
	float out01 = pow(c.x, 2.2);
	float rad = mix(r0 * 0.9, deb_r * 0.8, out01) * (0.75 + 0.45 * life);
	float w = spin * 2.4 * r0 / (rad + r0);
	float a = c.z * 6.2831853 - w * t_fx;
	float y = deb_h * (0.02 + (1.25 - 0.85 * out01) * pow(sin(life * 3.14159265), 0.8));
	vec3 centre = vec3(foot.x + cos(a) * rad, y, foot.y + sin(a) * rad);
	vec4 vc = MODELVIEW_MATRIX * vec4(centre, 1.0);
	float size = mix(0.4, 2.6, c.w * c.w);
	float s = max(size, -vc.z * min_px_r * 1.6);
	// It tumbles: a flat fleck turning in the view.
	float tum = t_fx * (2.0 + 5.0 * c.w) + c.z * 40.0;
	vec2 q = VERTEX.xy * vec2(s, s * (0.3 + 0.6 * abs(sin(tum * 0.37))));
	float cs = cos(tum);
	float sn = sin(tum);
	vc.xy += vec2(cs * q.x - sn * q.y, sn * q.x + cs * q.y);
	POSITION = PROJECTION_MATRIX * vc;
	v_keep = amt * smoothstep(0.0, 0.06, life) * (1.0 - smoothstep(0.92, 1.0, life)) * clamp(size / s, 0.15, 1.0);
	v_tone = 0.5 + 0.5 * fract(c.z * 7.31 + c.w * 3.7);
	v_q = VERTEX.xy * 2.0;
}

void fragment() {
	// Fewer of them, never half-transparent ones (they keep their depth).
	float h = fract(52.9829189 * fract(dot(floor(FRAGCOORD.xy), vec2(0.06711056, 0.00583715))));
	if (v_keep < 0.05 + 0.9 * h) {
		discard;
	}
	// A ragged shard, not a square.
	if (abs(v_q.x) + abs(v_q.y) * (0.6 + 0.8 * v_tone) > 1.0) {
		discard;
	}
	float lum = dot(water_sky_horizon.rgb, vec3(0.2126, 0.7152, 0.0722));
	ALBEDO = vec3(0.16, 0.14, 0.12) * v_tone * (0.35 + lum) * exposure;
}
