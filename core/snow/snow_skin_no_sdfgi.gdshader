shader_type spatial;
// The snow skin with "SDFGI on terrain" off: the ground's own sky light, as in
// core/terrain/terrain_detail_no_sdfgi.gdshader. See snow_skin_body.gdshaderinc.
render_mode cull_back, diffuse_lambert, specular_disabled, ambient_light_disabled;

#define TERRAIN_CUSTOM_AMBIENT 1
#include "res://core/snow/snow_skin_body.gdshaderinc"
