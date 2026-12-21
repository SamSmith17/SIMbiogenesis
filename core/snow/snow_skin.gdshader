shader_type spatial;
// The snow skin (F-051 Phase 3): see snow_skin_body.gdshaderinc. Lit like the ground it lies on
// (core/terrain/terrain_detail.gdshader); only its upper side is ever seen.
render_mode cull_back, diffuse_lambert, specular_disabled;

#include "res://core/snow/snow_skin_body.gdshaderinc"
