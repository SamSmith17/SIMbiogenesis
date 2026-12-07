shader_type spatial;

// Mapped river and canal areas (WaterAreaMesh grids): WaterBuilder.
// The body is res://core/terrain/terrain_river.gdshaderinc; the look is core/water/water_look.gdshaderinc.
// This file is the Simple (no screen or depth read) variant (WaterLook.shader_for picks it from the Water
// quality tier).
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_lambert, specular_schlick_ggx, ambient_light_disabled;

#include "res://core/water/water_quality.gdshaderinc"
#include "res://core/terrain/terrain_river.gdshaderinc"
