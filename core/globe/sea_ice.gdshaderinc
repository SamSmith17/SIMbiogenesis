// Sea ice on the globe's surface (F-050 slice 2b). MIRROR of
// core/globe/globe_sea_ice.gd (GlobeSeaIce): every SI_* below must equal its
// constant there, and globe_selftest reads them out of this file as text (the
// way it reads aurora.gdshaderinc).
//
// The picture is NSIDC's own data on its NATIVE polar stereographic grids
// (north 304 x 448, EPSG:3411; south 316 x 332, EPSG:3412), not an equirect:
// the fragment's surface normal becomes a latitude / longitude (GlobeMath
// frame: +Y north, lon 0 on +Z, 90 E on +X), then a position on the pole's
// grid by the same Hughes 1980 projection GlobeSeaIce.project uses, and the
// cells are read here (a bilinear over OCEAN cells only, as GlobeSeaIce.sample
// does, without its nearest-cell coast fallback: that is slice 3).
//
// One R8 texture per pole, GlobeSeaIce.pair_image: three grids side by side,
// the month before the date (A), the month after (B) and the mask. Raw bytes:
// concentration % = byte * ice_step; mask 0 ocean, 1 coast, 2 land. The
// texture changes only when the month pair does; per frame only ice_mix moves.

const float SI_A = 6378273.0;
const float SI_E2 = 0.006693883;
const float SI_LAT_TS = 70.0;
const float SI_CELL = 25000.0;
const float SI_N_W = 304.0;
const float SI_N_H = 448.0;
const float SI_N_X0 = -3850000.0;
const float SI_N_Y0 = 5850000.0;
const float SI_N_LON0 = -45.0;
const float SI_S_W = 316.0;
const float SI_S_H = 332.0;
const float SI_S_X0 = -3950000.0;
const float SI_S_Y0 = 4350000.0;
const float SI_S_LON0 = 0.0;
// Under this concentration nothing is drawn (GlobeSeaIce.ICE_MIN).
const float SI_MIN = 0.15;
// Camera distance in globe radii: gone below NEAR, whole from FAR out
// (GlobeSeaIce.FADE_NEAR / FADE_FAR).
const float SI_FADE_FAR = 0.03;
const float SI_FADE_NEAR = 0.012;
// The ice fades out as the ocean share of the four cells round a point falls
// under this (GlobeSeaIce.SHORE_SHARE).
const float SI_SHORE = 0.35;

uniform bool has_ice = false;
uniform sampler2D ice_north : filter_nearest, repeat_disable;
uniform sampler2D ice_south : filter_nearest, repeat_disable;
// Percent per stored unit (the files' step) and the weight of month B.
uniform float ice_step = 5.0;
uniform float ice_mix = 0.0;

float si_t(float phi) {
	float e = sqrt(SI_E2);
	float s = sin(phi);
	return tan(0.78539816339 - 0.5 * phi) / pow((1.0 - e * s) / (1.0 + e * s), 0.5 * e);
}

float si_m(float phi) {
	float s = sin(phi);
	return cos(phi) / sqrt(1.0 - SI_E2 * s * s);
}

// Fractional (column, row) on the pole's grid; cell centres at integer + 0.5.
// GlobeSeaIce.grid_pos, for a unit direction.
vec2 sea_ice_grid_pos(vec3 n, bool north) {
	float sg = north ? 1.0 : -1.0;
	float phi = asin(clamp(n.y, -1.0, 1.0)) * sg;
	float phic = radians(SI_LAT_TS);
	float rho = SI_A * si_m(phic) * si_t(phi) / si_t(phic);
	float dl = atan(n.x, n.z) - radians(north ? SI_N_LON0 : SI_S_LON0);
	vec2 p = vec2(rho * sin(dl), -sg * rho * cos(dl));
	vec2 o = north ? vec2(SI_N_X0, SI_N_Y0) : vec2(SI_S_X0, SI_S_Y0);
	return vec2((p.x - o.x) / SI_CELL, (o.y - p.y) / SI_CELL);
}

// Concentration 0..1 at a direction from one pole's texture (0 off the grid,
// on land, or with no ocean cell around). GlobeSeaIce.image_sample twin.
float sea_ice_conc(sampler2D t, vec3 n, bool north) {
	vec2 g = sea_ice_grid_pos(n, north);
	ivec2 wh = north ? ivec2(int(SI_N_W), int(SI_N_H)) : ivec2(int(SI_S_W), int(SI_S_H));
	if (g.x < 0.0 || g.y < 0.0 || g.x >= float(wh.x) || g.y >= float(wh.y)) {
		return 0.0;
	}
	vec2 f = g - 0.5;
	vec2 fl = floor(f);
	vec2 tt = f - fl;
	ivec2 i0 = ivec2(fl);
	float sum = 0.0;
	float wsum = 0.0;
	for (int dj = 0; dj < 2; dj++) {
		for (int di = 0; di < 2; di++) {
			ivec2 c = i0 + ivec2(di, dj);
			if (c.x < 0 || c.y < 0 || c.x >= wh.x || c.y >= wh.y) {
				continue;
			}
			if (texelFetch(t, c + ivec2(2 * wh.x, 0), 0).r > 0.5 / 255.0) {
				continue;
			}
			float a = floor(texelFetch(t, c, 0).r * 255.0 + 0.5);
			float b = floor(texelFetch(t, c + ivec2(wh.x, 0), 0).r * 255.0 + 0.5);
			float wt = (di == 1 ? tt.x : 1.0 - tt.x) * (dj == 1 ? tt.y : 1.0 - tt.y);
			sum += wt * mix(a, b, ice_mix);
			wsum += wt;
		}
	}
	// Fade out over the last part of the way to land (wsum = the bilinear share
	// of ocean round the point): averaging the ocean cells alone kept full ice
	// right up to a grid line next to land and then dropped it, which drew the
	// coasts as 25 km saw teeth.
	return wsum > 1e-4 ? clamp(sum / wsum * ice_step / 100.0, 0.0, 1.0) * smoothstep(0.0, SI_SHORE, wsum) : 0.0;
}

// The concentration under a unit direction on the globe, either pole.
float sea_ice_amount(vec3 n) {
	if (n.y > 0.0) {
		return sea_ice_conc(ice_north, n, true);
	}
	return sea_ice_conc(ice_south, n, false);
}
