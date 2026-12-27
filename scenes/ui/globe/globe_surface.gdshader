shader_type spatial;
// The globe's ground: one Web Mercator tile per patch (or an ancestor's
// pixels through day_rect while the tile itself loads), lit by the real Sun
// (sun_dir, the globe frame), NASA Black Marble city lights on the night
// side, a warm band along the terminator and blue haze toward the limb.
// Unshaded: the globe's own World3D has no lights; the shading is here.
render_mode unshaded, cull_back, depth_draw_opaque;
#include "res://scenes/ui/globe/globe_eq.gdshaderinc"
// Sea ice (F-050): has_ice, ice_north / ice_south / ice_step / ice_mix and
// sea_ice_amount(n), read off NSIDC's native polar grids.
#include "res://core/globe/sea_ice.gdshaderinc"
uniform vec3 ice_color : source_color = vec3(0.86, 0.90, 0.94);
// The sea as water (F-059): the mask, the wind and the glint.
#include "res://core/globe/globe_ocean.gdshaderinc"
// Snow on land, a month at a time.
#include "res://core/globe/globe_snow.gdshaderinc"
// City lights near the ground: lamps placed by the night picture.
#include "res://core/globe/globe_lights_near.gdshaderinc"

uniform sampler2D day_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 day_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform bool has_day = false;
// A slow film over the globe (GlobeView.set_film_pose): the next coarser tile's
// picture fades into this one's as the camera nears, so a tile never pops when
// it splits. Off (and not sampled) everywhere else.
uniform sampler2D day_up_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 day_up_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform bool has_day_up = false;
uniform float day_own = 1.0;
uniform bool solid = false;
uniform vec3 solid_color : source_color = vec3(0.86, 0.90, 0.95);
// Polar cap (past the Mercator edge). UV is polar stereographic, the pole
// at the centre. The outer cap_edge degrees blend into solid_color, which
// the view sets from the last Mercator row so the join is not a ring.
uniform sampler2D cap_tex : source_color, filter_linear, repeat_disable;
uniform bool has_cap = false;
uniform float cap_edge = 1.5;
uniform vec3 ocean_color : source_color = vec3(0.03, 0.07, 0.15);
uniform vec3 sun_dir = vec3(0.0, 0.0, 1.0);
uniform float night_gain = 1.0;
// How strong the night's own light is (1 = the look it was made for).
uniform float ambient = 1.0;
// The light's colour past the terminator (the sky alone), under a low Sun,
// and at night; how much less of the night the sea shows, how much more the
// polar photo.
const vec3 LT_DUSK = vec3(0.40, 0.55, 1.0);
const vec3 LT_LOW = vec3(1.0, 0.84, 0.68);
const vec3 LT_NIGHT = vec3(0.0068, 0.0105, 0.021);
const float LT_NIGHT_SEA = 0.6;
const float LT_NIGHT_CAP = 1.8;
uniform float haze = 0.55;
// Cloud shadows: the weather shell's infrared clouds (globe_clouds) darken
// the sunlit ground under them; gone close to the ground (blurry blobs).
uniform sampler2D cloud_tex : filter_linear_mipmap, repeat_enable;
uniform bool has_cloud_shadow = false;
// A world's own terrain photos (GlobeDrape): d0 = the wide drape, d1 = the
// fine site patch, drawn over the tiles with a feathered edge. Positions go
// through d = lat - centre and a Mercator series (k), never an absolute
// Mercator difference (float32 cannot hold one).
uniform sampler2D d0_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool has_d0 = false;
uniform vec2 d0_c;
uniform vec3 d0_k;
uniform vec4 d0_box;
uniform sampler2D d1_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool has_d1 = false;
uniform vec2 d1_c;
uniform vec3 d1_k;
uniform vec4 d1_box;

vec2 drape_uv(vec3 n, vec2 c, vec3 k, vec4 box) {
	float d = asin(clamp(n.y, -1.0, 1.0)) - c.x;
	float dl = atan(n.x, n.z) - c.y;
	dl -= 6.28318530718 * round(dl / 6.28318530718);
	float s = ((k.z * d + k.y) * d + k.x) * d;
	return vec2((dl - box.z) / (box.w - box.z), (box.x - s) / (box.x - box.y));
}

float drape_w(vec2 uv) {
	float e = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
	return smoothstep(0.0, 0.09, e);
}
uniform float gray_lo = 0.30;
uniform float gray_hi = 0.66;
// A data layer over the ground (Globe mode): an equirect texture, R = value
// / overlay_max, G = coverage (land). Mode 0 = bands at overlay_steps with
// dark outlines, 1 = a smooth ramp through the band colours. Drawn half lit
// so it still reads on the night side.
uniform sampler2D overlay_tex : filter_linear, repeat_enable;
uniform bool has_overlay = false;
uniform float overlay_alpha = 0.6;
uniform int overlay_mode = 0;
uniform float overlay_max = 8.0;
uniform vec4 overlay_colors[6];
uniform float overlay_steps[5];
// value = R * overlay_max + overlay_offset; the smooth ramp puts colour i at
// overlay_ramp_lo + i * overlay_ramp_step.
uniform float overlay_offset = 0.0;
uniform float overlay_ramp_lo = 1.5;
uniform float overlay_ramp_step = 1.0;
// Mode 2 (a flood): shade only where overlay_level is above the value, the
// bands on the depth of water that leaves (GlobeSeaRise).
uniform float overlay_level = 0.0;
// Camera distance (radii) where the layer has faded in fully, and where it
// is gone: a 1-degree layer says nothing a photo does not from a few hundred
// km down, so it fades out well above the ground.
uniform float overlay_fade_far = 0.26;
uniform float overlay_fade_near = 0.047;
// Fill past a layer's coverage (the solar atlas stops at 65 N / 60 S): the
// value comes from fill_tex (R * fill_max, G = land) times fill_ratio_n / _s,
// blended in over fill_blend degrees before the edge. Mirrors
// GlobeSolarAtlas.fill_weight / fill_from_ghi.
uniform sampler2D fill_tex : filter_linear, repeat_enable;
uniform bool has_fill = false;
uniform float fill_max = 8.0;
uniform float fill_lat_n = 65.0;
uniform float fill_lat_s = -60.0;
uniform float fill_blend = 3.0;
uniform float fill_ratio_n = 1.2;
uniform float fill_ratio_s = 0.85;

varying vec3 w_pos;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 n = normalize(w_pos);
	vec3 day = ocean_color;
	if (solid) {
		day = solid_color;
		if (has_cap) {
			float lat_abs = abs(degrees(asin(clamp(n.y, -1.0, 1.0))));
			float dist = lat_abs - 85.0511287798066;
			float rim = 1.0 - smoothstep(0.0, cap_edge, dist);
			day = mix(texture(cap_tex, UV).rgb, solid_color, rim);
		}
	} else if (has_day) {
		day = texture(day_tex, day_rect.xy + UV * day_rect.zw).rgb;
		if (has_day_up && day_own < 0.999) {
			day = mix(texture(day_up_tex, day_up_rect.xy + UV * day_up_rect.zw).rgb, day, day_own);
		}
	}
	vec3 photo = day;
	float photo_l = dot(day, vec3(0.299, 0.587, 0.114));
	float cam_d_drape = length(CAMERA_POSITION_WORLD - w_pos);
	// Water replaces the photo's sea (never on the caps), fading back to the
	// photo near the ground. Ice and a world's own photos cover it below.
	float sea_w = 0.0;
	if (has_ocean && !solid) {
		vec2 oc_s = ocean_sample(n);
		sea_w = oc_s.x * ocean_amount * smoothstep(OC_FADE_NEAR, OC_FADE_FAR, cam_d_drape);
		day = mix(day, mix(ocean_deep, ocean_shelf, oc_s.y), sea_w);
	}
	// Sea ice: ocean only (the masked-out cells read 0), under 15 % nothing,
	// faded out as the camera nears (a 25 km cell has less to say than the
	// photo), below about 30 degrees skipped. Before the drapes, so a world's
	// photo still wins inside its box, and before the lighting, so polar night
	// darkens it.
	// ice_d = what the ice added to the ground colour (kept so a data layer
	// that covers the sea can take it back out, below). The edge is a ramp
	// round SI_MIN, not a cut: a hard 15 % cut drew the 25 km cells as stairs.
	vec3 ice_d = vec3(0.0);
	float ice_w = 0.0;
	if (has_ice && abs(n.y) > 0.5) {
		float ice_c = sea_ice_amount(n);
		ice_w = ice_c * smoothstep(SI_MIN * 0.4, SI_MIN * 1.6, ice_c)
			* smoothstep(SI_FADE_NEAR, SI_FADE_FAR, cam_d_drape);
		ice_d = (ice_color - day) * ice_w;
		day += ice_d;
	}
	sea_w *= 1.0 - ice_w;
	// Snow on the land, by the same rules as the ice: under a world's own
	// photos, before the light, taken back out where a data layer covers it.
	if (has_snow && !solid) {
		float wood = 0.0;
		// (The mip is worked out here: inside the branch there are no
		// derivatives to choose it by.)
		vec2 day_px = fwidth(UV) * day_rect.zw * vec2(textureSize(day_tex, 0));
		float soft_lod = log2(max(max(day_px.x, day_px.y), 1.0)) + 2.5;
		float sn = snow_amount(n, day, wood) * smoothstep(SNW_FADE_NEAR, SNW_FADE_FAR, cam_d_drape);
		if (sn > 0.0) {
			// The land's own light and shade stays in the snow: the picture
			// against a blurred copy of itself.
			vec3 soft = has_day ? textureLod(day_tex, day_rect.xy + UV * day_rect.zw, soft_lod).rgb : day;
			vec3 sn_d = (snow_look(photo, soft, wood) - day) * sn;
			ice_d += sn_d;
			day += sn_d;
		}
	}
	if (has_d0) {
		vec2 uv0 = drape_uv(n, d0_c, d0_k, d0_box);
		vec3 c0 = texture(d0_tex, clamp(uv0, 0.0, 1.0)).rgb;
		float w0 = drape_w(uv0) * smoothstep(0.032, 0.012, cam_d_drape);
		day = mix(day, c0, w0);
		ice_d *= 1.0 - w0;
		sea_w *= 1.0 - w0;
	}
	if (has_d1) {
		vec2 uv1 = drape_uv(n, d1_c, d1_k, d1_box);
		vec3 c1 = texture(d1_tex, clamp(uv1, 0.0, 1.0)).rgb;
		float w1 = drape_w(uv1) * smoothstep(0.012, 0.0045, cam_d_drape);
		day = mix(day, c1, w1);
		ice_d *= 1.0 - w1;
		sea_w *= 1.0 - w1;
	}
	float ndl = dot(n, normalize(sun_dir));
	float lit = smoothstep(-0.14, 0.20, ndl);
	// One light for everything on the ground. By day it is white; toward the
	// terminator the low Sun warms it (LT_LOW), and past it only the sky is
	// left, blue (LT_DUSK). No band is added on top: on snow that drew a
	// brown-pink smear.
	vec3 tone = mix(LT_DUSK, LT_LOW, smoothstep(-0.10, 0.07, ndl));
	tone = mix(tone, vec3(1.0), smoothstep(0.02, 0.24, ndl));
	vec3 lgt = tone * lit * (0.84 + 0.16 * clamp(ndl * 2.0, 0.0, 1.0));
	float cloud_cover = 0.0;
	if (has_cloud_shadow) {
		vec4 cs = globe_eq_sample(cloud_tex, n);
		float cover = smoothstep(gray_lo, gray_hi, cs.r) * cs.a;
		cloud_cover = cover;
		lgt *= 1.0 - 0.5 * cover * lit * smoothstep(0.004, 0.02, length(CAMERA_POSITION_WORLD - w_pos));
	}
	// The night: starlight and moonlight, deep blue. Bright ground answers it
	// less than in proportion (white snow would glow as a grey patch, dark
	// land would vanish), the sea least, so coasts read against it. The polar
	// photo has no city lights round it and takes a little more, or the cap
	// reads as a hole; not under the ice, which made a pale disc.
	vec3 night_l = vec3(0.0);
	if (lit < 1.0) {
		float day_l = dot(day, vec3(0.299, 0.587, 0.114));
		float night_k = (1.0 - lit) * (1.0 - LT_NIGHT_SEA * sea_w) * inversesqrt(max(day_l, 0.02));
		if (solid && has_cap) {
			night_k *= mix(LT_NIGHT_CAP, 1.0, ice_w);
		}
		night_l = LT_NIGHT * ambient * night_k;
	}
	vec3 col = day * (lgt + night_l);
	vec3 ice_col = ice_d * (lgt + night_l);
	if (has_night && !solid) {
		float dark = 1.0 - smoothstep(-0.16, 0.03, ndl);
		if (dark > 0.0) {
			float near_w = 0.0;
			vec3 lamps = has_near_lights ? near_lights(UV, photo_l, near_w) : vec3(0.0);
			lamps += night_glow(UV) * (1.0 - near_w) * night_glow_w;
			// The brightest cores keep a warm tone and some of their shape
			// in place of clipping to flat white.
			float core = smoothstep(0.45, 1.3, max(lamps.r, max(lamps.g, lamps.b)) * night_gain);
			lamps *= mix(vec3(1.0), vec3(0.78, 0.71, 0.58), core);
			col += lamps * dark * night_gain * (1.0 - 0.75 * cloud_cover);
		}
	}
	float ov_cover = 0.0;
	if (has_overlay) {
		// The 1° land mask drops the pole pixel, which left a pale disc in
		// the middle of a tinted Antarctica. Sample the cap as if it were
		// the last Mercator latitude, same longitude.
		vec3 n_ov = n;
		if (solid) {
			n_ov.y = clamp(n.y, -0.9961947, 0.9961947);
			n_ov = normalize(n_ov);
		}
		float lat_u = 0.5 - asin(clamp(n_ov.y, -1.0, 1.0)) / PI;
		float lon_u = atan(n_ov.x, n_ov.z) / (2.0 * PI) + 0.5;
		// Keep to the data rows: the sampler wraps, and the top row would
		// otherwise blend with the bottom one (the north pole with Antarctica).
		float ov_h = float(textureSize(overlay_tex, 0).y);
		vec2 ov = texture(overlay_tex, vec2(lon_u, clamp(lat_u, 0.5 / ov_h, 1.0 - 0.5 / ov_h))).rg;
		float val = ov.r * overlay_max + overlay_offset;
		if (has_fill) {
			float lat_deg = degrees(asin(clamp(n_ov.y, -1.0, 1.0)));
			float fw = lat_deg >= 0.0
				? smoothstep(fill_lat_n - fill_blend, fill_lat_n, lat_deg)
				: smoothstep(-fill_lat_s - fill_blend, -fill_lat_s, -lat_deg);
			if (fw > 0.0) {
				float fh = float(textureSize(fill_tex, 0).y);
				vec2 fv = texture(fill_tex, vec2(lon_u, clamp(lat_u, 0.5 / fh, 1.0 - 0.5 / fh))).rg;
				float fval = fv.r * fill_max * (lat_deg >= 0.0 ? fill_ratio_n : fill_ratio_s);
				// Inside the blend the atlas may have no land where the fill
				// has: take the fill there rather than fading to nothing.
				float aw = ov.g > 0.5 ? (1.0 - fw) : 0.0;
				val = mix(fval, val, aw);
				ov.g = max(ov.g * (1.0 - fw), fv.g * (1.0 - aw));
			}
		}
		vec3 oc = overlay_colors[5].rgb;
		float flood = 1.0;
		if (overlay_mode == 2) {
			float depth = overlay_level - val;
			flood = smoothstep(0.0, max(fwidth(depth), 1e-3), depth);
			for (int i = 4; i >= 0; i--) {
				if (depth < overlay_steps[i]) { oc = overlay_colors[i].rgb; }
			}
		} else if (overlay_mode == 0) {
			for (int i = 4; i >= 0; i--) {
				if (val < overlay_steps[i]) { oc = overlay_colors[i].rgb; }
			}
			float edge = 1e3;
			float fw = max(fwidth(val), 1e-4);
			for (int i = 0; i < 5; i++) { edge = min(edge, abs(val - overlay_steps[i]) / fw); }
			oc *= mix(0.35, 1.0, smoothstep(0.6, 1.6, edge));
		} else {
			float x = clamp((val - overlay_ramp_lo) / overlay_ramp_step, 0.0, 5.0);
			int i0 = int(floor(min(x, 4.999)));
			oc = mix(overlay_colors[i0].rgb, overlay_colors[i0 + 1].rgb, x - float(i0));
		}
		// The data is coarse: it fades out as the camera comes down to where
		// the photo says more than the colour.
		float cam_d = length(CAMERA_POSITION_WORLD - w_pos);
		float cover = flood * smoothstep(0.25, 0.6, ov.g) * smoothstep(overlay_fade_near, overlay_fade_far, cam_d);
		ov_cover = cover;
		float a = overlay_alpha * cover;
		// A layer that covers the sea (temperature, wind power) shows its own
		// colour there, not its colour over white ice: take the ice back out
		// where the layer is drawn (it washed the Arctic's blues to lilac).
		col -= ice_col * cover;
		// Quieter on the night side, so the lights and the aurora read.
		a *= mix(0.42, 1.0, lit);
		col = mix(col, oc * mix(0.38, 1.0, lit), a);
	}
	vec3 v = normalize(CAMERA_POSITION_WORLD - w_pos);
	// The sea's mirror, hidden by cloud and by a data layer: the sky toward
	// the limb (by day), then the Sun's glint off the waves.
	if (sea_w > 0.001) {
		float sea_open = sea_w * (1.0 - cloud_cover) * (1.0 - ov_cover);
		float sea_nv = clamp(dot(n, v), 0.0, 1.0);
		col = mix(col, OC_SKY, ocean_sky(sea_nv, ndl) * sea_open * clamp(ocean_glint_gain, 0.0, 1.0));
		float sea_gl = ocean_glint(n, normalize(sun_dir), v, ocean_wind(n))
			* ocean_glint_fade(cam_d_drape) * sea_open;
		if (sea_gl > 0.004) {
			sea_gl *= ocean_coast(n);
		}
		col = mix(col, ocean_sun_tint(ndl, sea_nv, sea_gl), sea_gl);
	}
	// The air between: little over most of the disc, thick in the last
	// degrees before the limb; warm where the Sun is on the horizon.
	float graze = 1.0 - clamp(dot(n, v), 0.0, 1.0);
	float g3 = graze * graze * graze;
	float rim = g3 * (0.72 + 0.28 * g3 * g3);
	float haze_lit = smoothstep(-0.25, 0.35, ndl);
	float low_sun = 1.0 - smoothstep(0.0, 0.26, abs(ndl));
	vec3 haze_c = mix(vec3(0.36, 0.56, 0.95), vec3(0.95, 0.62, 0.42), 0.5 * low_sun);
	col = mix(col, haze_c * haze_lit, rim * haze);
	ALBEDO = col;
}
