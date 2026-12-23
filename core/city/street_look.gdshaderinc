// What the mapped streets are made of and how they have worn (F-058 phase 3b):
// asphalt (new, aged, patched), concrete, sett, dirt and gravel, wheel paths,
// seams and cracks, dust at dry edges, wet roads and puddles, ploughed snow.
// Pure functions: no uniforms, no textures, no derivatives, no TIME. The caller
// hands in the pixel's size on the ground (taken outside every branch) and the
// surface's three noises (mottle, grain, broad tone), which it reads from one
// small tiling texture whose mipmaps fade them; every pattern drawn here fades
// to its own mean colour before it is smaller than a pixel.
// StreetLook (core/city/street_look.gd) holds the same ids and numbers;
// street_look_selftest reads them out of this text.
// Every name here starts stl_ / STL_.

// The part of a street a corner belongs to (StreetLook.PART_*).
const int STL_PART_ROAD = 0;
const int STL_PART_WALK = 1;
const int STL_PART_SOFT = 2;
const int STL_PART_PLATE = 3;
const int STL_PART_SKIRT = 4;
// What it is made of (StreetLook.SURF_*).
const int STL_SURF_ASPHALT = 0;
const int STL_SURF_CONCRETE = 1;
const int STL_SURF_SETT = 2;
const int STL_SURF_DIRT = 3;
const int STL_SURF_GRAVEL = 4;

// The plain colours of phase 3a (StreetRibbon.ASPHALT / CONCRETE / DIRT).
const vec3 STL_ASPHALT = vec3( 0.27, 0.27, 0.28 );
const vec3 STL_CONCRETE = vec3( 0.56, 0.55, 0.53 );
const vec3 STL_DIRT = vec3( 0.43, 0.37, 0.29 );
const vec3 STL_GRAVEL = vec3( 0.40, 0.38, 0.34 );
const vec3 STL_SETT = vec3( 0.33, 0.32, 0.31 );
// Fresh asphalt and a tar patch against the aged surface.
const float STL_NEW_DARK = 0.74;
const float STL_PATCH_DARK = 0.78;
// A stretch of one paving job is this long (m).
const float STL_PAVING_M = 80.0;
// How far the photo's own road colour pulls asphalt toward it, and a dirt road
// toward the ground beside it.
const float STL_TINT_PULL = 0.45;
const float STL_DIRT_PULL = 0.88;
// A dry, dusty place bleaches old asphalt by this much.
const float STL_BLEACH = 0.16;
// Ploughed: what is left of the snow on the driven part.
const float STL_PLOUGH_KEEP = 0.15;
// A wet road: how dark porous asphalt goes, and how smooth.
const float STL_WET_DARK = 0.58;
const float STL_WET_ROUGH = 0.42;
const float STL_POOL_ROUGH = 0.12;
// A puddle stands where the hollow field is over AT - GAIN x how full the puddles are.
const float STL_POOL_AT = 0.88;
const float STL_POOL_GAIN = 0.24;
// Grain is whole while a pixel is under a quarter of this (m) and gone at it.
const float STL_FINE_PX = 0.03;
const float STL_MID_PX = 1.2;
// Sealed cracks (StreetLook mirrors the rule and these numbers).
const float STL_CRACK_HW = 0.008;      // half the line's width (m)
const float STL_CRACK_RUN_M = 17.0;    // the long crack comes and goes over this length
const float STL_CRACK_KNOT_M = 4.0;    // it changes course every so far
const float STL_CRACK_JAG_M = 0.4;     // and jags every so far
const float STL_CRACK_CROSS_M = 9.0;   // at most one crack across and one branch in this length

float stl_hash( vec2 stl_p ) {
	vec3 stl_q = fract( vec3( stl_p.xyx ) * 0.1031 );
	stl_q += dot( stl_q, stl_q.yzx + 33.33 );
	return fract( ( stl_q.x + stl_q.y ) * stl_q.z );
}

// A jagged value along one line: straight runs between knots, never rounded.
float stl_jag( float stl_x, float stl_seed ) {
	float stl_i = floor( stl_x );
	return mix( stl_hash( vec2( stl_i, stl_seed ) ), stl_hash( vec2( stl_i + 1.0, stl_seed ) ), stl_x - stl_i );
}

// 1 while a pattern of this size (m) is drawn whole, 0 once a pixel is as big.
float stl_keep( float stl_size, float stl_px ) {
	return 1.0 - smoothstep( stl_size * 0.25, stl_size, stl_px );
}

// A thin dark line at every multiple of stl_period (box filtered).
float stl_joint( float stl_x, float stl_period, float stl_hw, float stl_f ) {
	float stl_d = abs( fract( stl_x / stl_period + 0.5 ) - 0.5 ) * stl_period;
	float stl_fw = max( stl_f, 1e-4 );
	return clamp( ( stl_hw - stl_d ) / stl_fw + 0.5, 0.0, 1.0 ) * min( 2.0 * stl_hw / stl_fw, 1.0 );
}

// The plain 3a colour of a corner.
vec3 stl_plain( int stl_part, int stl_surf ) {
	if ( stl_part == STL_PART_WALK || stl_part == STL_PART_SKIRT ) {
		return STL_CONCRETE;
	}
	if ( stl_surf == STL_SURF_DIRT || stl_surf == STL_SURF_GRAVEL ) {
		return STL_DIRT;
	}
	return STL_ASPHALT;
}

// How strongly wheels have worked this spot, 0..1: two paths a lane.
float stl_wheels( float stl_lat, float stl_w, int stl_lanes, float stl_fl ) {
	float stl_n = float( max( stl_lanes, 1 ) );
	float stl_lw = 2.0 * max( stl_w, 0.5 ) / stl_n;
	float stl_x = ( fract( ( stl_lat + stl_w ) / stl_lw ) - 0.5 ) * stl_lw;
	float stl_off = min( 0.85, stl_lw * 0.27 );
	float stl_d = abs( abs( stl_x ) - stl_off );
	float stl_soft = 0.32 + stl_fl;
	return ( 1.0 - smoothstep( 0.08, stl_soft, stl_d ) ) * ( 1.0 - smoothstep( 0.6, 2.4, stl_fl ) );
}

// Sealed cracks in old asphalt, 0..1. Every crack is the GRAPH of a jagged
// function, so none can curl back and close into a ring:
//   one long crack runs ALONG the street (its place across is a function of the
//   distance along), coming and going in stretches;
//   now and then one runs ACROSS (its place along is a function of the distance
//   across), either from edge to edge or from the long crack to one edge;
//   and a short twig leaves the long crack at a slant.
// A twig lies in the first part of a 9 m cell and the crack across in its last
// part, so the two never meet and cut off a small piece.
//   stl_a, stl_b   metres along and across (from the middle)
//   stl_w          half the paved width
//   stl_soft       the line's soft half width (its own plus the pixel's share)
float stl_cracks( float stl_a, float stl_b, float stl_w, float stl_soft ) {
	float stl_out = 0.0;
	// The long crack: only where this stretch has one.
	float stl_on = smoothstep( 0.5, 0.58, stl_jag( stl_a / STL_CRACK_RUN_M, 5.0 ) );
	float stl_off = 0.0;
	if ( stl_on > 0.0 ) {
		float stl_lat_c = stl_w * 0.8 * ( stl_jag( stl_a / STL_CRACK_KNOT_M, 7.0 ) - 0.5 )
			+ 0.16 * ( stl_jag( stl_a / STL_CRACK_JAG_M, 11.0 ) - 0.5 );
		stl_off = stl_b - stl_lat_c;
		stl_out = ( 1.0 - smoothstep( STL_CRACK_HW, stl_soft, abs( stl_off ) ) ) * stl_on;
		// A twig: it leaves the long crack at a slant and dies out.
		float stl_k = floor( stl_a / STL_CRACK_CROSS_M );
		float stl_r = stl_hash( vec2( stl_k, 41.0 ) );
		float stl_u = stl_a - ( stl_k + 0.05 + 0.25 * fract( stl_r * 7.31 ) ) * STL_CRACK_CROSS_M;
		float stl_len = 1.0 + 1.8 * fract( stl_r * 13.7 );
		if ( stl_r > 0.45 && stl_u > 0.0 && stl_u < stl_len ) {
			float stl_m = ( stl_r > 0.72 ? 1.0 : -1.0 ) * ( 0.45 + 0.6 * fract( stl_r * 29.3 ) );
			float stl_d = abs( stl_off - stl_m * stl_u - 0.07 * ( stl_jag( stl_u / 0.27, stl_k + 43.0 ) - 0.5 ) * min( stl_u * 4.0, 1.0 ) );
			stl_out = max( stl_out, ( 1.0 - smoothstep( STL_CRACK_HW, stl_soft, stl_d ) ) * stl_on * ( 1.0 - smoothstep( 0.7, 1.0, stl_u / stl_len ) ) );
		}
	}
	// A crack across.
	float stl_c = floor( stl_a / STL_CRACK_CROSS_M );
	float stl_q = stl_hash( vec2( stl_c, 21.0 ) );
	if ( stl_q > 0.55 ) {
		float stl_at = ( stl_c + 0.7 + 0.25 * fract( stl_q * 9.7 ) ) * STL_CRACK_CROSS_M;
		if ( abs( stl_a - stl_at ) < 0.3 + stl_soft ) {
			float stl_d = abs( stl_a - stl_at - 0.4 * ( stl_jag( stl_b / 0.9, stl_c + 31.0 ) - 0.5 ) );
			// Half of them stop at the long crack: that reads as a branch.
			float stl_part_w = 1.0;
			if ( stl_q > 0.78 && stl_on > 0.0 ) {
				stl_part_w = smoothstep( -stl_soft, stl_soft, stl_off * ( fract( stl_q * 3.3 ) > 0.5 ? 1.0 : -1.0 ) );
			}
			stl_out = max( stl_out, ( 1.0 - smoothstep( STL_CRACK_HW, stl_soft, stl_d ) ) * stl_part_w );
		}
	}
	return stl_out;
}

// The surface of a street at a point.
//   stl_wp            world x, z (m)
//   stl_s, stl_lat    metres along the street and across it
//   stl_w             half the paved width (0 on a junction plate)
//   stl_px            the pixel's size on the ground (m)
//   stl_fs, stl_fl    the pixel's size along and across (m)
//   stl_mid           the metre-scale mottle, 0..1 (0.5 where too small to draw)
//   stl_fine          the grain, 0..1
//   stl_broad         the tone over tens of metres, 0..1
//   stl_tint_p        what the photo says asphalt is here (a = known)
//   stl_tint_d        the ground's colour beside the street (a = known)
//   stl_dust          how dusty the place is, 0..1
// Out: the colour, the roughness and how low the spot lies (wheel paths, 0..1).
void stl_surface( int stl_part, int stl_surf_in, int stl_lanes, vec2 stl_wp, float stl_s, float stl_lat, float stl_w,
		float stl_px, float stl_fs, float stl_fl, float stl_mid, float stl_fine, float stl_broad,
		vec4 stl_tint_p, vec4 stl_tint_d, float stl_dust,
		out vec3 stl_col, out float stl_rough, out float stl_low ) {
	stl_low = 0.0;
	int stl_surf = stl_surf_in;
	// A junction plate (and a plate's skirt) has no lanes and no frame along the street.
	bool stl_plate = stl_part == STL_PART_PLATE || stl_w < 0.05;
	// A paved road with no kerb ends in a strip that falls to the ground beside it.
	bool stl_shoulder = stl_part == STL_PART_SOFT && stl_surf != STL_SURF_DIRT && stl_surf != STL_SURF_GRAVEL;
	if ( stl_shoulder ) {
		// The ground beside the road, worn bare; in a dry place a band of grit of uneven
		// width (a hand to half a metre) lies on it against the paved edge.
		vec3 stl_g = mix( STL_DIRT, stl_tint_d.rgb, stl_tint_d.a );
		float stl_gl = dot( stl_g, vec3( 0.2126, 0.7152, 0.0722 ) );
		vec3 stl_grit = mix( stl_g, vec3( stl_gl ) * vec3( 1.06, 1.0, 0.9 ), 0.55 ) * ( 0.98 + 0.16 * stl_fine );
		float stl_reach = 0.1 + 0.5 * stl_mid + 0.2 * ( stl_broad - 0.5 );
		float stl_in = 1.0 - smoothstep( stl_reach - 0.12, stl_reach + 0.12, abs( stl_lat ) - stl_w );
		if ( stl_w < 0.05 ) {
			stl_in = 0.5;
		}
		stl_col = mix( stl_g, stl_grit, stl_in * smoothstep( 0.3, 0.9, stl_dust ) );
		stl_rough = 0.96;
	} else if ( stl_part == STL_PART_WALK || stl_part == STL_PART_SKIRT ) {
		// Kerb and sidewalk: brushed concrete slabs.
		vec3 stl_c = STL_CONCRETE * ( 0.92 + 0.16 * stl_broad ) * ( 0.95 + 0.1 * stl_mid ) * ( 0.96 + 0.08 * stl_fine );
		float stl_j = stl_joint( stl_s, 1.5, 0.006, stl_fs ) * stl_keep( 0.5, stl_px );
		stl_col = stl_c * ( 1.0 - 0.45 * stl_j );
		stl_rough = 0.92;
	} else if ( stl_surf == STL_SURF_DIRT || stl_surf == STL_SURF_GRAVEL ) {
		// A dirt road is the ground beside it with the plants worn off: packed, a
		// little paler and less green.
		vec3 stl_g = stl_tint_d.rgb;
		float stl_gl = dot( stl_g, vec3( 0.2126, 0.7152, 0.0722 ) );
		vec3 stl_worn = mix( stl_g, vec3( stl_gl ) * vec3( 1.1, 1.0, 0.84 ), 0.4 ) * 1.06;
		vec3 stl_own = stl_surf == STL_SURF_DIRT ? STL_DIRT : STL_GRAVEL;
		vec3 stl_base = mix( stl_own, stl_worn, ( stl_surf == STL_SURF_DIRT ? STL_DIRT_PULL : 0.5 ) * stl_tint_d.a );
		vec3 stl_c = stl_base * ( 0.93 + 0.14 * stl_broad ) * ( 0.94 + 0.12 * stl_mid ) * ( 0.94 + 0.12 * stl_fine );
		if ( !stl_plate ) {
			// Two wheel ruts, packed a shade darker; the crown between them is loose and pale.
			float stl_rut = stl_wheels( stl_lat, stl_w, 1, stl_fl );
			float stl_crown = ( 1.0 - smoothstep( 0.1, 0.5, abs( stl_lat ) ) ) * ( 0.5 + 0.5 * stl_mid );
			stl_c *= 1.0 - 0.09 * stl_rut;
			stl_c = mix( stl_c, stl_c * vec3( 1.06, 1.06, 1.02 ), 0.6 * stl_crown );
			// A soft edge: the road thins into the ground beside it over a wide, wandering strip.
			float stl_rag = smoothstep( stl_w - 0.9, stl_w + 0.35, abs( stl_lat ) + ( stl_broad - 0.5 ) * 0.5 + ( stl_mid - 0.5 ) * 0.5 );
			vec3 stl_beside = mix( stl_base * 0.94, stl_g, stl_tint_d.a );
			stl_c = mix( stl_c, stl_beside, 0.7 * stl_rag );
			stl_low = stl_rut;
		}
		stl_col = stl_c;
		stl_rough = 0.97;
	} else if ( stl_surf == STL_SURF_CONCRETE ) {
		vec3 stl_c = STL_CONCRETE * 0.86 * ( 0.92 + 0.16 * stl_broad ) * ( 0.95 + 0.1 * stl_mid ) * ( 0.96 + 0.08 * stl_fine );
		float stl_wh = 0.0;
		if ( !stl_plate ) {
			stl_wh = stl_wheels( stl_lat, stl_w, stl_lanes, stl_fl );
			stl_c *= 1.0 - 0.1 * stl_wh;
			// Slab joints: across every 4.5 m, along at every lane.
			float stl_lw = 2.0 * stl_w / float( max( stl_lanes, 1 ) );
			float stl_j = max( stl_joint( stl_s, 4.5, 0.008, stl_fs ), stl_joint( stl_lat + stl_w, stl_lw, 0.008, stl_fl ) );
			stl_c *= 1.0 - 0.5 * stl_j * stl_keep( 0.6, stl_px );
		}
		stl_col = stl_c;
		stl_rough = 0.9;
		stl_low = stl_wh * 0.5;
	} else if ( stl_surf == STL_SURF_SETT ) {
		vec3 stl_c = STL_SETT * ( 0.9 + 0.2 * stl_broad ) * ( 0.95 + 0.1 * stl_mid );
		// Stones 12 x 18 cm in staggered rows across the street, while a pixel is well under a stone.
		float stl_k = stl_keep( 0.12, stl_px );
		if ( stl_k > 0.001 ) {
			vec2 stl_g = stl_plate ? stl_wp / vec2( 0.18, 0.12 ) : vec2( stl_lat / 0.18, stl_s / 0.12 );
			stl_g.x += 0.5 * mod( floor( stl_g.y ), 2.0 );
			vec2 stl_cell = floor( stl_g );
			vec2 stl_in = abs( fract( stl_g ) - 0.5 );
			float stl_gap = smoothstep( 0.38, 0.47, max( stl_in.x, stl_in.y ) );
			float stl_tone = 0.8 + 0.4 * stl_hash( stl_cell + 3.0 );
			stl_c = mix( stl_c * 0.9, stl_c * stl_tone * ( 1.0 - 0.55 * stl_gap ), stl_k );
		} else {
			stl_c *= 0.9;
		}
		stl_col = stl_c;
		stl_rough = 0.88;
	} else {
		// Asphalt: aged grey, stretches of newer black, tar patches, wheel paths, a seam, sealed cracks.
		vec3 stl_base = mix( STL_ASPHALT, stl_tint_p.rgb, STL_TINT_PULL * stl_tint_p.a ) * ( 1.0 + STL_BLEACH * stl_dust );
		float stl_new = 0.0;
		float stl_wh = 0.0;
		if ( !stl_plate ) {
			// One paving job in three is newer: it ends in a straight joint across the street.
			float stl_job = stl_s / STL_PAVING_M;
			stl_new = step( 0.68, stl_hash( vec2( floor( stl_job ), 61.0 ) ) );
			float stl_in_job = fract( stl_job ) * STL_PAVING_M;
			float stl_je = 0.03 + stl_fs;
			if ( stl_in_job < stl_je ) {
				float stl_prev = step( 0.68, stl_hash( vec2( floor( stl_job ) - 1.0, 61.0 ) ) );
				stl_new = mix( stl_prev, stl_new, 0.5 + 0.5 * stl_in_job / stl_je );
			}
		}
		vec3 stl_c = stl_base * mix( 1.0, STL_NEW_DARK, stl_new );
		stl_c *= ( 0.92 + 0.16 * stl_broad ) * ( 0.94 + 0.12 * stl_mid ) * ( 0.92 + 0.16 * stl_fine );
		if ( !stl_plate ) {
			// Tar patches: boxes in the street's own frame, one cell in nine.
			if ( stl_px < 1.6 ) {
				vec2 stl_g = vec2( stl_s / 9.0, ( stl_lat + stl_w ) / 2.6 );
				float stl_r = stl_hash( floor( stl_g ) + 11.0 );
				if ( stl_r > 0.89 ) {
					vec2 stl_half = vec2( 0.12 + 0.3 * fract( stl_r * 17.3 ), 0.2 + 0.25 * fract( stl_r * 41.7 ) );
					vec2 stl_d = ( abs( fract( stl_g ) - 0.5 ) - stl_half ) * vec2( 9.0, 2.6 );
					float stl_e = 0.02 + stl_px * 0.7;
					stl_c *= mix( 1.0, STL_PATCH_DARK, ( 1.0 - smoothstep( -stl_e, stl_e, max( stl_d.x, stl_d.y ) ) ) * stl_keep( 1.6, stl_px ) );
				}
			}
			stl_wh = stl_wheels( stl_lat, stl_w, stl_lanes, stl_fl );
			// Wheel paths are polished a shade darker.
			stl_c *= 1.0 - 0.1 * stl_wh * ( 1.0 - 0.6 * stl_new );
			// The paving seam down the middle.
			stl_c *= 1.0 - 0.3 * stl_joint( stl_lat, 4.0 * stl_w + 8.0, 0.008, stl_fl ) * stl_keep( 0.4, stl_px );
		}
		if ( stl_plate && stl_part == STL_PART_PLATE ) {
			// A junction is repaved in pieces and patched where the turning wheels tear it:
			// broad areas a shade apart and tar patches, in the world's own frame.
			stl_c *= 1.0 - 0.1 * smoothstep( 0.42, 0.58, stl_broad ) - 0.05 * smoothstep( 0.5, 0.7, stl_mid );
			if ( stl_px < 1.6 ) {
				vec2 stl_pg = stl_wp / vec2( 7.0, 5.0 );
				float stl_pr = stl_hash( floor( stl_pg ) + 23.0 );
				if ( stl_pr > 0.8 ) {
					vec2 stl_ph = vec2( 0.1 + 0.3 * fract( stl_pr * 17.3 ), 0.12 + 0.3 * fract( stl_pr * 41.7 ) );
					vec2 stl_pd = ( abs( fract( stl_pg ) - 0.5 ) - stl_ph ) * vec2( 7.0, 5.0 );
					float stl_pe = 0.02 + stl_px * 0.7;
					stl_c *= mix( 1.0, STL_PATCH_DARK, ( 1.0 - smoothstep( -stl_pe, stl_pe, max( stl_pd.x, stl_pd.y ) ) ) * stl_keep( 1.6, stl_px ) );
				}
			}
		}
		// Sealed cracks, on the aged surface only, while a pixel is well under a hand wide.
		float stl_ck = stl_keep( 0.12, stl_px ) * ( 1.0 - stl_new );
		if ( stl_ck > 0.001 ) {
			float stl_cr = stl_plate ? stl_cracks( stl_wp.x, stl_wp.y, 3.0, STL_CRACK_HW + stl_px * 0.7 )
				: stl_cracks( stl_s, stl_lat, stl_w, STL_CRACK_HW + stl_px * 0.7 );
			stl_c *= 1.0 - 0.45 * stl_cr * stl_ck;
		}
		// Dust and grit gather at a dry road's edges.
		if ( !stl_plate && stl_dust > 0.001 ) {
			float stl_e = smoothstep( stl_w - 1.3, stl_w - 0.05, abs( stl_lat ) + ( stl_mid - 0.5 ) * 0.8 );
			vec3 stl_grit = mix( STL_DIRT, stl_tint_d.rgb, 0.6 * stl_tint_d.a ) * ( 0.95 + 0.2 * stl_fine );
			stl_c = mix( stl_c, stl_grit, 0.7 * stl_e * stl_dust );
		}
		stl_col = stl_c;
		stl_rough = mix( 0.9, 0.82, stl_wh );
		stl_low = stl_wh;
	}
}

// Rain on the road. stl_wetness 0..1 = how wet, stl_pool 0..1 = how full the puddles.
//   stl_low     how low this spot lies (wheel paths, 0..1)
//   stl_mid     the surface's metre-scale mottle, 0..1
//   stl_field   a slow field over tens of metres, 0..1: where the road's hollows are
// Returns the puddle's share here. Most of a road has no puddle: one stands
// here and there where the slow field peaks, uneven in size and outline, more
// often against the edge. Wet stone is darker and greyer, never browner.
float stl_wet( int stl_part, int stl_surf, float stl_lat, float stl_w, float stl_px, float stl_wetness,
		float stl_pool, float stl_low, float stl_mid, float stl_field, inout vec3 stl_col, inout float stl_rough, inout float stl_spec ) {
	float stl_p = 0.0;
	if ( stl_wetness > 0.0 || stl_pool > 0.0 ) {
		bool stl_loose = stl_surf == STL_SURF_DIRT || stl_surf == STL_SURF_GRAVEL;
		float stl_dark = stl_loose ? 0.62 : ( stl_part == STL_PART_WALK ? 0.72 : STL_WET_DARK );
		float stl_lum = dot( stl_col, vec3( 0.2126, 0.7152, 0.0722 ) );
		stl_col = mix( stl_col, vec3( stl_lum ), 0.5 * stl_wetness ) * mix( 1.0, stl_dark, stl_wetness );
		stl_rough = mix( stl_rough, stl_loose ? 0.7 : STL_WET_ROUGH, stl_wetness );
		if ( stl_pool > 0.0 && stl_part == STL_PART_ROAD && stl_w > 0.05 ) {
			float stl_gut = smoothstep( stl_w - 1.4, stl_w - 0.2, abs( stl_lat ) );
			float stl_level = 0.7 * stl_field + 0.3 * stl_mid + 0.1 * stl_gut + 0.03 * stl_low;
			float stl_at = STL_POOL_AT - STL_POOL_GAIN * stl_pool;
			float stl_rim = 0.02 + stl_px * 0.3;
			stl_p = smoothstep( stl_at - stl_rim, stl_at + stl_rim, stl_level ) * stl_keep( 4.0, stl_px );
			// Seen from above a puddle is dark, clear water; the sky shows in it only at a low angle.
			stl_col *= mix( 1.0, 0.55, stl_p );
			stl_rough = mix( stl_rough, STL_POOL_ROUGH, stl_p );
			stl_spec = mix( stl_spec, 0.4, stl_p );
		}
	}
	return stl_p;
}

// How much of a street's snow lies here: all of it on the sidewalk and the edges,
// STL_PLOUGH_KEEP of it where it is driven, none in the wheel paths.
float stl_snow_share( int stl_part, float stl_lat, float stl_w, float stl_low, float stl_mid ) {
	if ( stl_part == STL_PART_WALK || stl_part == STL_PART_SOFT || stl_part == STL_PART_SKIRT ) {
		return 1.0;
	}
	if ( stl_part == STL_PART_PLATE ) {
		return STL_PLOUGH_KEEP;
	}
	// The plough leaves a bank along each edge.
	float stl_bank = smoothstep( stl_w - 1.1, stl_w - 0.25, abs( stl_lat ) + ( stl_mid - 0.5 ) * 0.5 );
	return mix( STL_PLOUGH_KEEP * ( 1.0 - 0.85 * stl_low ), 1.0, stl_bank );
}
