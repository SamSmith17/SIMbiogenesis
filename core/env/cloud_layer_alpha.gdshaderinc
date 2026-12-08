// How much of the sky a layer closes at a point of its shell ( 0..1, its opacity in it ): the
// choice of the sky's own cover function by type. Read by the shadows on the ground
// (cloud_shadow_map.gdshader) and by the sun rays (sky_ray_cover.gdshader).
// Include it after sky_noise_value.gdshaderinc and sky_clouds_cover.gdshaderinc.
// w_km = the point, world km; foot = the footprint the fine octaves fade by, km;
// centre_km = what the cross-wind scaling pivots on (the camera); tune = ( wave strength, closeness ).
float cloud_layer_alpha( int genus, int org, float cover, float towers, vec2 w_km,
		float foot, vec2 drift_km, vec2 centre_km, vec2 wind_u, vec2 tune )
{
	vec2 p = w_km - drift_km;
	vec2 base_km = centre_km - drift_km;
	vec2 rel_km = w_km - centre_km;
	vec3 shape = vec3( 0.0 );
	vec4 wv = CL_NO_WAVE;
	if( org == CL_ORG_WAVES )
		wv = cl_wave( w_km, p, wind_u, cl_wave_len( genus ), foot, tune );
	if( genus == CL_GENUS_CU || genus == CL_GENUS_TCU || genus == CL_GENUS_CB )
	{
		float heavy = cl_heavy( genus, org, cover, towers );
		float field_cover = genus == CL_GENUS_CU ? cover : cover * cl_tower_field( cover, towers );
		// Both of the sky's taps at ONE height (see the header): one cloud, one shadow.
		shape = cl_cumulus( p, p, field_cover, foot, heavy );
	}
	else if( genus == CL_GENUS_SC )
	{
		float across = org == CL_ORG_ROLLS ? 0.4 : ( org == CL_ORG_SHEET ? 0.65 : 0.8 );
		shape = cl_stratocumulus( p, cl_aniso( rel_km, base_km, wind_u, across ), cover, foot,
			org == CL_ORG_SHEET ? 1.0 : 0.3, wv );
	}
	else if( genus == CL_GENUS_ST )
	{
		shape = cl_stratus( p, cover, foot );
	}
	else if( genus == CL_GENUS_NS )
	{
		shape = cl_nimbostratus( p, cover, foot );
	}
	else if( genus == CL_GENUS_AC )
	{
		float lumpy = org == CL_ORG_TOWERS ? 1.0 : 0.0;
		float across = ( org == CL_ORG_ROLLS || org == CL_ORG_STREAKS ) ? 0.45 : 1.0;
		shape = cl_cellular( p, cl_aniso( rel_km, base_km, wind_u, across ), cover, foot,
			mix( 0.2, 0.3, lumpy ), lumpy, wv );
	}
	else if( genus == CL_GENUS_AS )
	{
		shape = cl_veil_sheet( p, p, cover, foot, 0.0, wv );
	}
	return clamp( shape.x, 0.0, 1.0 ) * cl_opacity( genus ) * cl_faint( cover );
}
