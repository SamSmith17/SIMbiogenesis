// Glass inside a house with a plan (F-043): a pane in a partition. It goes
// with its wall in a cutaway (see house_surface.gdshaderinc).
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never;

#include "res://core/house/house_surface.gdshaderinc"

void vertex() {
	v_c0 = CUSTOM0;
	v_c1 = CUSTOM1;
	v_nlocal = NORMAL;
	VERTEX = house_cut_vertex(VERTEX, CUSTOM0, CUSTOM1);
	v_local = VERTEX;
}

void fragment() {
	ALBEDO = pow(COLOR.rgb, vec3(2.2));
	ALPHA = COLOR.a;
	ROUGHNESS = 0.08;
	SPECULAR = 0.6;
}
