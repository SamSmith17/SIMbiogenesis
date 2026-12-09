shader_type spatial;

// Flood water: FloodSurface (F-048 slice 9).
// The body is res://core/water/flood_water.gdshaderinc; the look is core/water/water_look.gdshaderinc.
// This file is the screen-reading (Clear, Reflective, Full) variant (WaterLook.shader_for picks it from the Water
// quality tier).
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_lambert, specular_schlick_ggx, ambient_light_disabled;

#define WL_SCREEN
#include "res://core/water/water_quality.gdshaderinc"
#include "res://core/water/flood_water.gdshaderinc"
