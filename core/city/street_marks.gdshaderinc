// The paint on the mapped streets (F-058 phase 3b): centre lines, lane lines,
// edge lines, stop lines and crossings, each a box-filtered distance function of
// (metres along, metres across), so a line thinner than a pixel fades instead of
// flickering. Pure: no uniforms, no textures, no derivatives (the caller hands in
// the pixel's size along and across, taken outside every branch).
// StreetLook (core/city/street_look.gd) holds the same numbers and the same rule
// in GDScript; street_look_selftest reads the constants out of this text.
// Every name here starts stm_ / STM_ (a name shared with a uniform of the
// including shader would stop it compiling).

const float STM_LINE_W = 0.12;
const float STM_DASH_ON = 3.05;
const float STM_DASH_PERIOD = 12.2;
const float STM_EDGE_INSET = 0.3;
const float STM_DOUBLE_OFF = 0.11;
const float STM_STOP_W = 0.45;
const float STM_ZEBRA_LEN = 3.0;
const float STM_ZEBRA_BAR = 0.5;
const float STM_ZEBRA_PERIOD = 1.0;
const float STM_STOP_BACK = 2.6;
// Broken lines keep this far clear of a stop line or crossing, and a stop
// line's own side of the junction is kept clear this far ahead of it (m).
const float STM_MARK_CLEAR = 0.5;
const float STM_STOP_AHEAD = 6.0;
// No line's paint reaches further than this from its middle (m).
const float STM_NEAR_M = 0.2;

// How much of a pixel stm_f wide at stm_x the band |x - c| < hw covers.
float stm_band( float stm_x, float stm_c, float stm_hw, float stm_f ) {
	float stm_fw = max( stm_f, 1e-4 );
	return clamp( ( stm_x - stm_c + stm_hw ) / stm_fw + 0.5, 0.0, 1.0 )
		- clamp( ( stm_x - stm_c - stm_hw ) / stm_fw + 0.5, 0.0, 1.0 );
}

// The length of paint from 0 to stm_x of a line painted stm_on in every stm_period.
float stm_pulse_int( float stm_x, float stm_on, float stm_period ) {
	float stm_k = floor( stm_x / stm_period );
	return stm_k * stm_on + min( stm_x - stm_k * stm_period, stm_on );
}

// How much of a pixel stm_f long at stm_s a broken line's paint covers.
float stm_dash( float stm_s, float stm_f ) {
	float stm_fw = max( stm_f, 1e-3 );
	return ( stm_pulse_int( stm_s + stm_fw * 0.5, STM_DASH_ON, STM_DASH_PERIOD )
		- stm_pulse_int( stm_s - stm_fw * 0.5, STM_DASH_ON, STM_DASH_PERIOD ) ) / stm_fw;
}

// The way traffic on this half runs along the street: +1 with the points.
float stm_travel( float stm_lat, int stm_ow, bool stm_left ) {
	if ( stm_ow == 1 ) {
		return 1.0;
	}
	if ( stm_ow == 2 ) {
		return -1.0;
	}
	return ( ( stm_lat < 0.0 ) != stm_left ) ? 1.0 : -1.0;
}

// 1 where a dash of a broken line may be painted, 0 for a dash any part of which
// lies between stm_lo and stm_hi (metres along). Whole dashes go: a dash cut by
// the zone's edge would leave a stub.
float stm_dash_clear( float stm_s, float stm_lo, float stm_hi ) {
	float stm_k0 = floor( stm_s / STM_DASH_PERIOD ) * STM_DASH_PERIOD;
	return ( stm_k0 < stm_hi && stm_k0 + STM_DASH_ON > stm_lo ) ? 0.0 : 1.0;
}

// ( white paint, centre-colour paint ), each 0..1.
//   stm_s, stm_lat   metres along the street and across it (+ = left of the points)
//   stm_w            half the paved width
//   stm_code         centre (0 none, 1 broken, 2 double) + 4 edge lines + 8 lane lines
//   stm_lanes        lanes across the whole street
//   stm_ow           0 both ways, 1 one way with the points, 2 against them
//   stm_mark         mark (0 none, 1 stop, 2 crossing, 3 both) + 4 x halves + 16 x keep left
//   stm_mark_s       where along the street the mark is
//   stm_fs, stm_fl   the pixel's size along and across (m)
vec2 stm_paint( float stm_s, float stm_lat, float stm_w, int stm_code, int stm_lanes, int stm_ow,
		int stm_mark, float stm_mark_s, float stm_fs, float stm_fl ) {
	float stm_white = 0.0;
	float stm_cen = 0.0;
	int stm_centre = stm_code % 4;
	float stm_edge_at = stm_w - STM_EDGE_INSET;
	int stm_kind = stm_mark % 4;
	// Most of a road is nowhere near a line: those pixels stop here.
	float stm_gap = min( abs( stm_lat ), abs( abs( stm_lat ) - stm_edge_at ) );
	if ( ( stm_code & 8 ) != 0 && stm_lanes >= 2 ) {
		float stm_lw0 = 2.0 * stm_edge_at / float( stm_lanes );
		float stm_u0 = ( stm_lat + stm_edge_at ) / stm_lw0;
		stm_gap = min( stm_gap, abs( stm_u0 - floor( stm_u0 + 0.5 ) ) * stm_lw0 );
	}
	bool stm_at_mark = stm_kind != 0 && abs( stm_s - stm_mark_s ) < STM_STOP_BACK + STM_STOP_W + STM_ZEBRA_LEN * 0.5 + stm_fs;
	if ( stm_gap > STM_NEAR_M + stm_fl && !stm_at_mark ) {
		return vec2( 0.0 );
	}
	int stm_halves = ( stm_mark / 4 ) % 4;
	bool stm_left = ( stm_mark / 16 ) % 2 == 1;
	// Broken lines stop short of a stop line or crossing and start again past the junction.
	float stm_clear = 1.0;
	if ( stm_kind != 0 ) {
		float stm_reach = ( stm_kind == 1 ? STM_STOP_W * 0.5 : ( stm_kind == 2 ? STM_ZEBRA_LEN * 0.5 : STM_STOP_BACK + STM_STOP_W * 0.5 ) ) + STM_MARK_CLEAR;
		float stm_lo = stm_mark_s - stm_reach;
		float stm_hi = stm_mark_s + stm_reach;
		if ( stm_kind != 2 && ( stm_halves == 1 || stm_halves == 2 ) ) {
			// One half stops here: the junction lies the way that half drives.
			if ( stm_travel( stm_halves == 1 ? -1.0 : 1.0, stm_ow, stm_left ) > 0.0 ) {
				stm_hi = stm_mark_s + max( stm_reach, STM_STOP_AHEAD );
			} else {
				stm_lo = stm_mark_s - max( stm_reach, STM_STOP_AHEAD );
			}
		}
		stm_clear = stm_dash_clear( stm_s, stm_lo, stm_hi );
	}
	if ( stm_centre == 1 ) {
		stm_cen = stm_band( stm_lat, 0.0, STM_LINE_W * 0.5, stm_fl ) * stm_dash( stm_s, stm_fs ) * stm_clear;
	} else if ( stm_centre == 2 ) {
		stm_cen = stm_band( stm_lat, -STM_DOUBLE_OFF, STM_LINE_W * 0.5, stm_fl )
			+ stm_band( stm_lat, STM_DOUBLE_OFF, STM_LINE_W * 0.5, stm_fl );
	}
	if ( ( stm_code & 4 ) != 0 ) {
		float stm_e = stm_band( abs( stm_lat ), stm_edge_at, STM_LINE_W * 0.5, stm_fl );
		// A one-way road's left edge takes the centre colour.
		if ( stm_ow != 0 && ( ( stm_lat > 0.0 ) == ( stm_ow == 1 ) ) ) {
			stm_cen += stm_e;
		} else {
			stm_white += stm_e;
		}
	}
	if ( ( stm_code & 8 ) != 0 && stm_lanes >= 2 ) {
		float stm_lw = 2.0 * stm_edge_at / float( stm_lanes );
		float stm_u = ( stm_lat + stm_edge_at ) / stm_lw;
		float stm_k = floor( stm_u + 0.5 );
		bool stm_mid = stm_ow == 0 && stm_centre != 0 && int( stm_k ) * 2 == stm_lanes;
		if ( stm_k >= 1.0 && stm_k <= float( stm_lanes ) - 1.0 && !stm_mid ) {
			stm_white += stm_band( ( stm_u - stm_k ) * stm_lw, 0.0, STM_LINE_W * 0.5, stm_fl ) * stm_dash( stm_s, stm_fs ) * stm_clear;
		}
	}
	if ( stm_kind != 0 ) {
		float stm_ds = stm_s - stm_mark_s;
		if ( stm_kind >= 2 ) {
			float stm_zone = stm_band( stm_ds, 0.0, STM_ZEBRA_LEN * 0.5, stm_fs );
			float stm_fw = max( stm_fl, 1e-3 );
			float stm_bars = ( stm_pulse_int( stm_lat + stm_w + stm_fl * 0.5 + 64.0, STM_ZEBRA_BAR, STM_ZEBRA_PERIOD )
				- stm_pulse_int( stm_lat + stm_w - stm_fl * 0.5 + 64.0, STM_ZEBRA_BAR, STM_ZEBRA_PERIOD ) ) / stm_fw;
			float stm_keep = 1.0 - stm_band( stm_ds, 0.0, STM_ZEBRA_LEN * 0.5 + 0.3, stm_fs );
			stm_white = stm_white * stm_keep + stm_zone * stm_bars * stm_band( stm_lat, 0.0, stm_edge_at, stm_fl );
			stm_cen *= stm_keep;
		}
		if ( stm_kind == 1 || stm_kind == 3 ) {
			bool stm_on = stm_lat < 0.0 ? ( stm_halves & 1 ) != 0 : ( stm_halves & 2 ) != 0;
			if ( stm_on ) {
				float stm_dir = stm_travel( stm_lat, stm_ow, stm_left );
				float stm_c = stm_kind == 3 ? -stm_dir * STM_STOP_BACK : 0.0;
				float stm_span = stm_ow != 0 ? stm_band( stm_lat, 0.0, stm_edge_at, stm_fl )
					: stm_band( abs( stm_lat ), ( stm_edge_at + 0.1 ) * 0.5, ( stm_edge_at - 0.1 ) * 0.5, stm_fl );
				stm_white = max( stm_white, stm_band( stm_ds, stm_c, STM_STOP_W * 0.5, stm_fs ) * stm_span );
			}
		}
	}
	return vec2( clamp( stm_white, 0.0, 1.0 ), clamp( stm_cen, 0.0, 1.0 ) );
}
