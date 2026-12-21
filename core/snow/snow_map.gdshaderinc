// F-051 Phase 1: the snow HOLD MAP, read by the terrain shader (core/snow/snow_hold.gd is its
// pure twin: edit both, the selftest compares the constants).
//
// Two layers, each RGBA8, premultiplied by A (R bare share, G hollow 0.5 neutral, B wind
// scour, A valid; a texel with no ground is all zeros, so a mip average of it is still an
// average of ground that is there and dividing by A recovers it). The FAR layer covers the
// whole map, the NEAR layer the detail square at full resolution; the near one takes over
// from the far one over the last SNM_NEAR_BLEND of its own width. Where neither has ground
// the reader is NEUTRAL (bare 0, hollow 0, scour 0) and the terrain keeps its own mesh slope.
//
// Look only. Every name here starts snm_ / SNM_: an include may not name a local or a
// parameter like a uniform of the shader that includes it. No derivatives (the level is
// worked out from the pixel's distance), no TIME, no instance uniforms.

global uniform sampler2D snow_hold_tex : filter_linear_mipmap, repeat_disable;
global uniform sampler2D snow_hold_near_tex : filter_linear_mipmap, repeat_disable;
// (min x, min z, 1 / side in metres, on)
global uniform vec4 snow_hold_rect;
global uniform vec4 snow_hold_near_rect;

const float SNM_HOLLOW_GAIN = 0.5;
const float SNM_SCOUR_GAIN = 0.6;
const float SNM_MAX_HOLD = 1.3;
const float SNM_NEAR_BLEND = 0.10;
const float SNM_DEPTH_FULL_M = 1.5;
// A texel with less valid ground than this is neutral.
const float SNM_VALID_MIN = 0.02;
const float SNM_MAX_LOD = 9.0;

// The ground metres one screen pixel covers at distance `dist_m` (view space), with the surface
// seen at `facing` (|n . v|). Worked out by the caller from built-ins.
float snm_footprint_m(float dist_m, float proj_y, float view_h_px, float facing) {
	return dist_m * 2.0 / (abs(proj_y) * max(view_h_px, 1.0)) / max(facing, 0.1);
}

// vec4(bare, hollow -1..1, scour, weight 0..1) of the layer at world xz; weight 0 = no ground.
// `foot_m` is the pixel footprint in metres (mip level from it).
vec4 snm_far_at(vec2 xz, float foot_m) {
	vec2 uv = (xz - snow_hold_rect.xy) * snow_hold_rect.z;
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		return vec4(0.0);
	}
	float texel_m = 1.0 / (snow_hold_rect.z * float(textureSize(snow_hold_tex, 0).x));
	float lod = clamp(log2(max(foot_m / texel_m, 1.0)), 0.0, SNM_MAX_LOD);
	vec4 t = textureLod(snow_hold_tex, uv, lod);
	if (t.a < SNM_VALID_MIN) {
		return vec4(0.0);
	}
	vec3 v = t.rgb / t.a;
	return vec4(v.r, v.g * 2.0 - 1.0, v.b, clamp(t.a * 2.0, 0.0, 1.0));
}

vec4 snm_near_at(vec2 xz, float foot_m) {
	vec2 uv = (xz - snow_hold_near_rect.xy) * snow_hold_near_rect.z;
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		return vec4(0.0);
	}
	float texel_m = 1.0 / (snow_hold_near_rect.z * float(textureSize(snow_hold_near_tex, 0).x));
	float lod = clamp(log2(max(foot_m / texel_m, 1.0)), 0.0, SNM_MAX_LOD);
	vec4 t = textureLod(snow_hold_near_tex, uv, lod);
	if (t.a < SNM_VALID_MIN) {
		return vec4(0.0);
	}
	vec3 v = t.rgb / t.a;
	// The map's own edge fades the layer out so it hands over to the far one.
	vec2 e = min(uv, 1.0 - uv);
	float edge = smoothstep(0.0, SNM_NEAR_BLEND, min(e.x, e.y));
	return vec4(v.r, v.g * 2.0 - 1.0, v.b, clamp(t.a * 2.0, 0.0, 1.0) * edge);
}

// The layers laid together: the near one over the far one by its weight.
// Returns vec4(bare, hollow, scour, weight): weight 0 = neutral (use the mesh slope alone).
vec4 snm_hold_at(vec2 xz, float foot_m) {
	vec4 f = vec4(0.0);
	vec4 n = vec4(0.0);
	if (snow_hold_rect.w > 0.5) {
		f = snm_far_at(xz, foot_m);
	}
	if (snow_hold_near_rect.w > 0.5) {
		n = snm_near_at(xz, foot_m);
	}
	vec3 m = mix(f.rgb, n.rgb, n.a);
	float w = max(f.a, n.a);
	return vec4(m, w);
}

// The rule: the mesh's own slope hold, thinned where the ground is rock, thickened in hollows,
// scoured on ridges (less so under a deep pack). `m` = snm_hold_at(...).
float snm_hold(float slope_hold, vec4 m, float depth_t) {
	float bare = clamp(m.x, 0.0, 1.0);
	float hollow = clamp(m.y, -1.0, 1.0);
	float scour = clamp(m.z, 0.0, 1.0);
	// A weight below 1 fades the map's say back toward the mesh slope alone.
	float h = slope_hold * (1.0 - bare) * (1.0 + SNM_HOLLOW_GAIN * hollow) * (1.0 - SNM_SCOUR_GAIN * scour * (1.0 - depth_t));
	return clamp(mix(slope_hold, h, m.w), 0.0, SNM_MAX_HOLD);
}

// ---------------------------------------------------------------------------------------------
// F-051 Phase 1b: the LOOK of rock and snow. The map's texels are tens of metres across, so on
// their own they draw soft smudges. Here the hold is THRESHOLDED against a noise (SnowHold
// .cover_of is the pure twin): near the camera the edge between rock and snow is about a pixel
// wide, far away the noise fades and the same rule becomes a contrast curve, so the share of
// rock stays about the same at every distance. All of it runs only inside the terrain's snow
// block: with no snow nothing here is called.
//
// COST. The noise is ONE small tiling texture with mipmaps (snow_noise_tex, made once by
// SnowHold.noise_image; SnowRuntime keeps the hold map off until it is there). It is read at a
// few scales, each turned and sheared so no tiling shows; the mip level comes from the pixel's
// footprint, so a scale fades by itself and is not read at all once it is gone.
// One BROAD read is made for every snow pixel. From it alone the terrain DECIDES (snm_decide):
// a hold at or over `hi` is snow and one at or under `lo` rock whatever the finer scales say,
// and only the pixels between the two read them (snm_breakup). Plain snow costs one read.
//
// The height is sheared into every read (a cliff does not smear the noise into streaks), and
// RIBS are added on steep ground: noise drawn out along the fall line, read along three fixed
// directions and blended by the slope's own direction, never along a per-pixel frame (that
// would swing the whole pattern about the world's origin).

// R, G: three octaves from cells of 32 texels. B: two from cells of 8 (grain). Mean 0.5.
global uniform sampler2D snow_noise_tex : filter_linear_mipmap, repeat_enable;

const float SNM_NOISE_PX = 256.0;
// The metres one tile of the texture covers at each scale (its broadest cells are an eighth).
const float SNM_TILE_BROAD_M = 2600.0;
const float SNM_TILE_MID_M = 420.0;
const float SNM_TILE_FINE_M = 68.0;
const float SNM_TILE_GRAIN_M = 24.0;
// The finer scales' weights against each other.
const float SNM_W_MID = 0.8;
const float SNM_W_FINE = 0.6;
const float SNM_W_GRAIN = 0.35;
// A scale fades between these mip levels and is not read past the second.
const float SNM_LOD_FROM = 3.5;
const float SNM_LOD_TO = 5.5;
// The broad noise breaks a gully's snow up less by this much (snow lies whole in hollows).
const float SNM_BIG_HOLLOW = 0.6;
// The broad noise moves the threshold by its gain, at most its reach; the finer scales likewise.
// Only a hold within SNM_FINE_REACH of the broad threshold reads the finer scales.
const float SNM_BROAD_GAIN = 1.2;
const float SNM_BROAD_REACH = 0.24;
const float SNM_FINE_GAIN = 1.3;
const float SNM_FINE_REACH = 0.20;
// (The mips already soften what a pixel cannot show: a larger SNM_EDGE_PX blurred every edge past 50 m
// and left the finer scales no reach.)
const float SNM_EDGE_NEAR = 0.02;
const float SNM_EDGE_PX = 0.12;
const float SNM_EDGE_FAR = 0.15;
// The hold at which half the ground is snow: a thin cover, a pack of SNM_DEPTH_FULL_M.
const float SNM_MID_THIN = 0.70;
const float SNM_MID_DEEP = 0.58;
// "Steep" for the ribs and the gullies: the mesh normal's up part from / to.
const float SNM_STEEP_FROM = 0.93;
const float SNM_STEEP_TO = 0.80;
// Ribs: across-slope width of the broadest, how many times longer they run downhill, and their
// weight among the finer scales.
const float SNM_RIB_M = 34.0;
const float SNM_RIB_LONG = 4.5;
const float SNM_RIB_AMP = 1.0;
// On steep ground a hollow of the map holds snow (a gully) and a ridge sheds it (a rib).
const float SNM_GULLY_GAIN = 0.22;
// Ground the map calls rock-free and the mesh calls flat is snow whatever ridge or hollow the
// map sees there (a stepped height map drew contour lines of rock across flat snow). The floor
// is gone once the bare share reaches 1 / SNM_FLAT_BARE.
const float SNM_FLAT_BARE = 4.0;
// Rock ledges: beds about this thick, dipping a little, only inside ground the map calls rock
// (bare share between the two), warped by at most a few metres and dropped out in patches.
// A ledge holds snow.
const float SNM_STRATA_M = 11.0;
const float SNM_STRATA_LONG = 7.0;
const float SNM_STRATA_WARP_M = 24.0;
const float SNM_STRATA_DIP = 0.15;
const float SNM_LEDGE_FROM = 0.22;
const float SNM_LEDGE_TO = 0.55;
const float SNM_LEDGE_SNOW = 0.34;
// A ledge also lifts the hold itself, so snow lies on ledges inside a face the map calls all rock;
// and rock the mesh does not draw as a cliff keeps pockets of snow (a floor under the hold).
const float SNM_LEDGE_HOLD = 0.45;
const float SNM_POCKET_HOLD = 0.27;
// Rock seen close. SHELVES: beds SNM_SHELF_M thick, SNM_SHELF_LONG times longer than thick,
// dipping by SNM_SHELF_DIP. JOINTS: blocks SNM_JOINT_M wide and SNM_JOINT_TALL times taller,
// with dark slits. No warp: a warped bed drew marble.
const float SNM_SHELF_M = 1.2;
const float SNM_SHELF_LONG = 10.0;
const float SNM_SHELF_DIP = 0.2;
const float SNM_JOINT_M = 3.0;
const float SNM_JOINT_TALL = 4.0;
// The close rock is read this many mip levels sharper than the footprint asks (the footprint is
// stretched for a grazing view, and rock is rough: a little too sharp reads better than smeared).
const float SNM_ROCK_SHARP = 0.7;
// Snow CAUGHT on a shelf: thin streaks along the beds with a grainy edge. It lies where the
// bed's profile (plus SNM_CATCH_GRAIN of the grain) is over SNM_CATCH_AT at the snow's edge and
// over SNM_CATCH_AT + SNM_CATCH_DEEP once the hold is SNM_CATCH_REACH under the threshold: none
// in the middle of a steep face. A one-sided threshold: no rings, no outlines.
const float SNM_CATCH_AT = 0.62;
const float SNM_CATCH_DEEP = 0.40;
const float SNM_CATCH_REACH = 0.30;
const float SNM_CATCH_GRAIN = 0.9;
const float SNM_CATCH_EDGE = 0.04;
const float SNM_SHELF_CATCH = 0.9;
// The snowline: where the pack thins from SNM_OPAQUE_M to nothing AND lies deeper
// SNM_LINE_RISE_M higher up (by SNM_LINE_DEPTH_M or more), thin snow is PATCHES, not a veil:
// the depth is thresholded against the break-up noise, hollows keeping snow longest and scoured
// ridges baring first. A dusting that is as thin higher up stays an even dusting.
const float SNM_LINE_RISE_M = 90.0;
const float SNM_LINE_DEPTH_M = 0.12;
const float SNM_PATCH_NOISE = 0.9;
const float SNM_PATCH_HOLLOW = 0.30;
const float SNM_PATCH_SCOUR = 0.25;
const float SNM_PATCH_MIN = 0.08;
const float SNM_PATCH_THIN = 0.85;
// Bare rock inside the snow is wet and dark, whatever the summer photo shows there.
const float SNM_ROCK_MIX = 0.82;
const float SNM_ROCK_VAR = 0.32;
const float SNM_ROCK_BAND = 0.60;
const float SNM_ROCK_HUE = 0.12;
const float SNM_ROCK_ROUGH = 0.78;
const vec3 SNM_ROCK_COL = vec3(0.120, 0.126, 0.138);
// Snow: whiter with depth, a little blue where it lies in a hollow or on a steep face, a faint
// broad variation (wind slab against powder), a crust that shines on scoured ridges.
const float SNM_WHITEN = 0.30;
const float SNM_SHADE_HOLLOW = 0.6;
const float SNM_SHADE_STEEP = 0.9;
const float SNM_SNOW_VAR = 0.07;
// Snow this deep hides the ground under it wholly.
const float SNM_OPAQUE_M = 0.25;
const float SNM_ROUGH_CRUST = 0.56;
const float SNM_ROUGH_POWDER = 0.93;
const vec3 SNM_SHADE_TINT = vec3(0.80, 0.89, 1.0);
const vec3 SNM_SNOW_WHITE = vec3(0.97, 0.98, 1.0);

// The mip level of a read whose tile covers `snm_tile_m` for a pixel `snm_foot` metres wide.
float snm_noise_lod(float snm_foot, float snm_tile_m) {
	return log2(max(snm_foot * SNM_NOISE_PX / snm_tile_m, 1.0));
}

// The share of a scale left at mip level `snm_l`: 0 = do not read it.
float snm_scale_keep(float snm_l) {
	return 1.0 - smoothstep(SNM_LOD_FROM, SNM_LOD_TO, snm_l);
}

// Where a scale reads the texture: the ground plan turned by `snm_r` (cos, sin), the height
// sheared in by `snm_shear`, over the scale's tile.
vec2 snm_noise_uv(vec3 snm_pos, float snm_tile_m, vec2 snm_r, vec2 snm_shear) {
	vec2 snm_q = vec2(snm_pos.x * snm_r.x - snm_pos.z * snm_r.y, snm_pos.x * snm_r.y + snm_pos.z * snm_r.x);
	return (snm_q + snm_pos.y * snm_shear) / snm_tile_m;
}

// The BROAD read, made for every snow pixel: r the break-up, g where ledges show, b their warp.
vec3 snm_broad(vec3 snm_pos, float snm_foot) {
	return textureLod(snow_noise_tex, snm_noise_uv(snm_pos, SNM_TILE_BROAD_M, vec2(1.0, 0.0), vec2(0.25, -0.2)),
			min(snm_noise_lod(snm_foot, SNM_TILE_BROAD_M), SNM_LOD_FROM)).rgb;
}

// How steep the mesh is for the look, 0 flat .. 1 steep (`snm_up` = the world normal's up part).
float snm_steep(float snm_up) {
	return smoothstep(SNM_STEEP_FROM, SNM_STEEP_TO, snm_up);
}

// What the broad noise alone settles. `snm_bd` = the broad deviation about 0, `snm_bias` moves
// the threshold toward snow (a gully, a ledge) or rock (a rib) when below 0.
// vec3(the threshold before the finer scales, lo, hi): a hold at or under lo is rock and one at
// or over hi snow whatever snm_breakup would return.
vec3 snm_decide(float snm_bd, float snm_depth_t, float snm_bias) {
	float snm_mid = mix(SNM_MID_THIN, SNM_MID_DEEP, clamp(snm_depth_t, 0.0, 1.0));
	float snm_tc = snm_mid + clamp(snm_bd * SNM_BROAD_GAIN, -SNM_BROAD_REACH, SNM_BROAD_REACH) - snm_bias;
	return vec3(snm_tc, min(max(snm_tc - SNM_FINE_REACH, 0.0), 1.0 - 2.0 * SNM_EDGE_FAR),
			max(min(snm_tc + SNM_FINE_REACH, 1.0), 2.0 * SNM_EDGE_FAR));
}

// The finer scales at world position `snm_pos` (normal `snm_nrm`) for a pixel `snm_foot` metres
// wide; only called for a pixel snm_decide left open, or in a snowline.
// vec3(deviation about 0, the share of them the distance has faded out 0..1, how far the
// threshold changes across one pixel).
vec3 snm_breakup(vec3 snm_pos, vec3 snm_nrm, float snm_foot) {
	float snm_sum = 0.0;
	float snm_px = SNM_BROAD_GAIN * snm_foot * 16.0 / SNM_TILE_BROAD_M;
	float snm_lm = snm_noise_lod(snm_foot, SNM_TILE_MID_M);
	float snm_km = snm_scale_keep(snm_lm);
	if (snm_km > 0.001) {
		snm_sum += SNM_W_MID * snm_km * (textureLod(snow_noise_tex,
				snm_noise_uv(snm_pos, SNM_TILE_MID_M, vec2(0.8, 0.6), vec2(-0.45, 0.4)) + vec2(0.37, 0.61), snm_lm).r - 0.5);
		snm_px += SNM_FINE_GAIN * SNM_W_MID * snm_km * snm_foot * 16.0 / SNM_TILE_MID_M;
	}
	float snm_lf = snm_noise_lod(snm_foot, SNM_TILE_FINE_M);
	float snm_kf = snm_scale_keep(snm_lf);
	if (snm_kf > 0.001) {
		snm_sum += SNM_W_FINE * snm_kf * (textureLod(snow_noise_tex,
				snm_noise_uv(snm_pos, SNM_TILE_FINE_M, vec2(0.28, -0.96), vec2(0.5, 0.35)) + vec2(0.83, 0.19), snm_lf).g - 0.5);
		snm_px += SNM_FINE_GAIN * SNM_W_FINE * snm_kf * snm_foot * 16.0 / SNM_TILE_FINE_M;
	}
	float snm_lg = snm_noise_lod(snm_foot, SNM_TILE_GRAIN_M);
	float snm_kg = snm_scale_keep(snm_lg);
	if (snm_kg > 0.001) {
		snm_sum += SNM_W_GRAIN * snm_kg * (textureLod(snow_noise_tex,
				snm_noise_uv(snm_pos, SNM_TILE_GRAIN_M, vec2(-0.6, 0.8), vec2(-0.3, 0.55)) + vec2(0.07, 0.43), snm_lg).b - 0.5);
		snm_px += SNM_FINE_GAIN * SNM_W_GRAIN * snm_kg * snm_foot * 64.0 / SNM_TILE_GRAIN_M;
	}
	// Ribs down the fall line, on steep ground only.
	float snm_st = snm_steep(snm_nrm.y);
	float snm_len = length(snm_nrm.xz);
	if (snm_st > 0.001 && snm_len > 0.001) {
		float snm_tile = SNM_RIB_M * 8.0;
		float snm_lr = snm_noise_lod(snm_foot, snm_tile);
		float snm_kr = snm_scale_keep(snm_lr);
		if (snm_kr > 0.001) {
			vec2 snm_d = snm_nrm.xz / snm_len;
			vec3 snm_c = vec3(snm_d.x, dot(snm_d, vec2(0.5, 0.8660254)), dot(snm_d, vec2(-0.5, 0.8660254)));
			vec3 snm_wd = max(snm_c * snm_c - 0.25, vec3(0.0));
			snm_wd /= max(length(snm_wd), 0.0001);
			vec2 snm_xz = snm_pos.xz;
			float snm_r = 0.0;
			if (snm_wd.x > 0.001) {
				snm_r += snm_wd.x * (textureLod(snow_noise_tex, vec2(snm_xz.x / SNM_RIB_LONG, snm_xz.y) / snm_tile + vec2(0.13, 0.57), snm_lr).g - 0.5);
			}
			if (snm_wd.y > 0.001) {
				vec2 snm_q = vec2(dot(snm_xz, vec2(0.5, 0.8660254)), dot(snm_xz, vec2(-0.8660254, 0.5)));
				snm_r += snm_wd.y * (textureLod(snow_noise_tex, vec2(snm_q.x / SNM_RIB_LONG, snm_q.y) / snm_tile + vec2(0.47, 0.21), snm_lr).g - 0.5);
			}
			if (snm_wd.z > 0.001) {
				vec2 snm_q = vec2(dot(snm_xz, vec2(-0.5, 0.8660254)), dot(snm_xz, vec2(-0.8660254, -0.5)));
				snm_r += snm_wd.z * (textureLod(snow_noise_tex, vec2(snm_q.x / SNM_RIB_LONG, snm_q.y) / snm_tile + vec2(0.71, 0.89), snm_lr).g - 0.5);
			}
			snm_sum += SNM_RIB_AMP * snm_st * snm_kr * snm_r;
			snm_px += SNM_FINE_GAIN * SNM_RIB_AMP * snm_st * snm_kr * snm_foot * 2.0 / SNM_RIB_M;
		}
	}
	return vec3(snm_sum, 1.0 - (SNM_W_MID * snm_km + SNM_W_FINE * snm_kf) / (SNM_W_MID + SNM_W_FINE), snm_px);
}

// Rock ledges at world position `snm_pos`: beds about SNM_STRATA_M thick, SNM_STRATA_LONG times
// longer, that drop out in patches. `snm_bn` = snm_broad's read (g the patches, b a warp of a
// few metres). -1..1: above 0 a ledge (lighter, holds snow), below 0 an overhang (darker). The
// caller weights it by the map's bare share and does not call it where that is 0.
float snm_strata(vec3 snm_pos, float snm_foot, vec3 snm_bn) {
	float snm_gate = smoothstep(0.45, 0.60, snm_bn.g);
	if (snm_gate < 0.001) {
		return 0.0;
	}
	float snm_tile = SNM_STRATA_M * 8.0;
	float snm_l = snm_noise_lod(snm_foot, snm_tile);
	float snm_keep = snm_scale_keep(snm_l);
	if (snm_keep < 0.001) {
		return 0.0;
	}
	float snm_side = dot(snm_pos.xz, vec2(0.6, 0.8));
	float snm_up = snm_pos.y + (snm_bn.b - 0.5) * SNM_STRATA_WARP_M + SNM_STRATA_DIP * dot(snm_pos.xz, vec2(0.8, -0.6));
	float snm_v = textureLod(snow_noise_tex, vec2(snm_side / (snm_tile * SNM_STRATA_LONG) + 0.37, snm_up / snm_tile), snm_l).r - 0.5;
	return clamp(snm_v * 5.0, -1.0, 1.0) * snm_gate * snm_keep;
}

// The hold the look thresholds: the rule's hold, but never under the mesh's own slope hold on
// ground the map calls rock-free (`snm_bare` 0).
float snm_look_hold(float snm_k, float snm_slope, float snm_bare) {
	return max(snm_k, snm_slope * (1.0 - clamp(snm_bare * SNM_FLAT_BARE, 0.0, 1.0)));
}

// Rock seen close, at world position `snm_pos` for a pixel `snm_foot` wide; only called for a
// pixel that shows rock. `snm_deep` = how far under the snow's edge the hold is, 0 at the edge
// .. 1 (SNM_CATCH_REACH under it or more).
// vec2(tone -1..1: lighter and darker beds and blocks, dark slits;
//      snow caught on a shelf 0..1). vec2(0) once a pixel is too wide for either.
vec2 snm_rock_detail(vec3 snm_pos, float snm_foot, float snm_deep) {
	float snm_jt = SNM_JOINT_M * 8.0;
	float snm_lj = snm_noise_lod(snm_foot, snm_jt);
	float snm_kj = snm_scale_keep(snm_lj);
	if (snm_kj < 0.001) {
		return vec2(0.0);
	}
	float snm_sa = dot(snm_pos.xz, vec2(0.8, -0.6));
	float snm_sb = dot(snm_pos.xz, vec2(0.6, 0.8));
	// Blocks taller than wide (r), slits a quarter as wide (b): the low tail only, never a band.
	vec3 snm_j = textureLod(snow_noise_tex, vec2(snm_sb / snm_jt + 0.71, (snm_pos.y + 0.8 * snm_sa) / (snm_jt * SNM_JOINT_TALL) + 0.29), max(snm_lj - SNM_ROCK_SHARP, 0.0)).rgb;
	float snm_tone = snm_kj * ((snm_j.r - 0.5) * 2.2 + (snm_j.b - 0.5) * 1.6 - 0.8 * (1.0 - smoothstep(0.28, 0.34, snm_j.b)));
	float snm_catch = 0.0;
	float snm_st = SNM_SHELF_M * 8.0;
	float snm_ls = snm_noise_lod(snm_foot, snm_st);
	float snm_ks = snm_scale_keep(snm_ls);
	if (snm_ks > 0.001) {
		// Beds (r), and along them a grain a quarter as thick (b).
		vec3 snm_s = textureLod(snow_noise_tex, vec2(snm_sa / (snm_st * SNM_SHELF_LONG) + 0.11, (snm_pos.y + SNM_SHELF_DIP * snm_sb) / snm_st + 0.53), max(snm_ls - SNM_ROCK_SHARP, 0.0)).rgb;
		snm_tone += snm_ks * ((smoothstep(0.43, 0.57, snm_s.r) - 0.5) * 1.1 + (snm_s.b - 0.5) * 0.8);
		float snm_at = SNM_CATCH_AT + SNM_CATCH_DEEP * clamp(snm_deep, 0.0, 1.0);
		snm_catch = snm_ks * smoothstep(snm_at, snm_at + SNM_CATCH_EDGE, snm_s.r + SNM_CATCH_GRAIN * (snm_s.b - 0.5));
	}
	return vec2(clamp(snm_tone, -1.0, 1.0), snm_catch);
}

// How much this spot lies in a SNOWLINE, 0..1: the pack is `snm_sd` m here and deeper by
// SNM_LINE_DEPTH_M or more SNM_LINE_RISE_M higher up. 0 with the bands off. Reads the band table
// of core/snow/snow_band.gdshaderinc, which the includer includes first.
float snm_line(vec3 snm_pos, vec3 snm_n, float snm_sd) {
	if (snow_band_params.w * snow_map_receive <= 0.0 || snm_sd >= SNM_OPAQUE_M) {
		return 0.0;
	}
	float snm_t = clamp((snm_pos.y + SNM_LINE_RISE_M - snow_band_params.x) * snow_band_params.y, 0.0, 1.0);
	float snm_f = clamp(snm_n.z * snow_band_params.z / SNM_FACING_FULL, -1.0, 1.0);
	vec2 snm_uv = vec2((snm_t * (SNM_BANDS - 1.0) + 0.5) / SNM_BANDS, 0.5 + snm_f / 3.0);
	float snm_up = textureLod(snow_band_tex, snm_uv, 0.0).r;
	return clamp((snm_up - snm_sd) / SNM_LINE_DEPTH_M, 0.0, 1.0);
}

// Thin snow as patches: how much of a spot whose pack is `snm_thin` (depth / SNM_OPAQUE_M, 0..1)
// is snow. 1 at a full pack and 0 at none for any noise; hollows keep snow longest, scoured
// ridges bare first. `snm_bd` = the broad deviation, `snm_fz` = snm_breakup's vec3.
float snm_patch(float snm_thin, float snm_bd, vec3 snm_fz, float snm_hollow, float snm_scour) {
	float snm_e = min(SNM_PATCH_MIN, SNM_EDGE_NEAR + SNM_EDGE_PX * snm_fz.z + SNM_EDGE_FAR * snm_fz.y * snm_fz.y);
	float snm_p = 0.5 + SNM_PATCH_NOISE * (SNM_BROAD_GAIN * snm_bd + SNM_FINE_GAIN * snm_fz.x) - SNM_PATCH_HOLLOW * snm_hollow + SNM_PATCH_SCOUR * snm_scour;
	snm_p = clamp(snm_p, SNM_PATCH_MIN + snm_e, 1.0 - SNM_PATCH_MIN - snm_e);
	return smoothstep(snm_p - snm_e, snm_p + snm_e, snm_thin);
}

// How much of a spot with hold `snm_k` is snow, 0..1. `snm_tc` = snm_decide's threshold,
// `snm_fz` = snm_breakup's vec3. 1 at or over snm_decide's hi and 0 at or under its lo.
float snm_cover(float snm_k, float snm_tc, vec3 snm_fz) {
	float snm_e = min(SNM_EDGE_FAR, SNM_EDGE_NEAR + SNM_EDGE_PX * snm_fz.z + SNM_EDGE_FAR * snm_fz.y * snm_fz.y);
	float snm_reach = max(SNM_FINE_REACH - snm_e, 0.0);
	float snm_t = snm_tc + clamp(snm_fz.x * SNM_FINE_GAIN, -snm_reach, snm_reach);
	snm_t = clamp(snm_t, snm_e, 1.0 - snm_e);
	return smoothstep(snm_t - snm_e, snm_t + snm_e, snm_k);
}

// The ground where the snow has let go: wet rock of its own tone (the summer photo of a cliff
// is often near black shadow), keeping a little of the photo's hue. `snm_rk` 0 returns the
// ground as it is. `snm_dev` the broad deviation (wet chutes dark, dry faces lighter),
// `snm_band` the ledges and the close detail, -1..1.
vec3 snm_rock(vec3 snm_ground, float snm_rk, float snm_dev, float snm_band) {
	float snm_lum = max(dot(snm_ground, vec3(0.2126, 0.7152, 0.0722)), 0.02);
	vec3 snm_hue = clamp(snm_ground / snm_lum, vec3(0.6), vec3(1.5));
	float snm_lit = max(1.0 + SNM_ROCK_VAR * clamp(snm_dev * 4.5, -1.0, 1.0) + SNM_ROCK_BAND * clamp(snm_band, -1.0, 1.0), 0.3);
	vec3 snm_tone = SNM_ROCK_COL * mix(vec3(1.0), snm_hue, SNM_ROCK_HUE) * snm_lit;
	return mix(snm_ground, snm_tone, SNM_ROCK_MIX * clamp(snm_rk, 0.0, 1.0));
}

// The snow's own colour. `snm_slant` = 1 - the mesh normal's up component; `snm_dev` the broad
// deviation; `snm_wt` the map's weight.
vec3 snm_snow(vec3 snm_pack, float snm_hollow, float snm_slant, float snm_dev, float snm_depth_t, float snm_wt) {
	vec3 snm_c = mix(snm_pack, SNM_SNOW_WHITE, SNM_WHITEN * snm_wt * snm_depth_t);
	float snm_shade = clamp(SNM_SHADE_HOLLOW * max(snm_hollow, 0.0) + SNM_SHADE_STEEP * snm_slant, 0.0, 1.0) * snm_wt;
	snm_c *= mix(vec3(1.0), SNM_SHADE_TINT, snm_shade);
	snm_c *= 1.0 + SNM_SNOW_VAR * clamp(snm_dev * 2.5, -1.0, 1.0) * snm_wt;
	return min(snm_c, vec3(1.0));
}

// The snow's roughness: a wind crust on scoured ridges, powder in hollows.
float snm_snow_rough(float snm_base, float snm_hollow, float snm_scour, float snm_wt) {
	float snm_r = mix(snm_base, SNM_ROUGH_CRUST, clamp(snm_scour, 0.0, 1.0) * 0.8 * snm_wt);
	return mix(snm_r, SNM_ROUGH_POWDER, clamp(snm_hollow, 0.0, 1.0) * 0.6 * snm_wt);
}

// How opaque lying snow is: the old strength, or the pack's depth against SNM_OPAQUE_M if more.
float snm_opacity(float snm_strength, float snm_depth_t) {
	return clamp(max(snm_strength, snm_depth_t * SNM_DEPTH_FULL_M / SNM_OPAQUE_M), 0.0, 1.0);
}
