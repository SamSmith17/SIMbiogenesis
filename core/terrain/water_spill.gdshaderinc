// Reach mask shared by the lake level plane (ShorelineHistory) and the sea
// (SeaLevelService): a texture of SPILL levels in world Y over spill_rect
// (x0, z0, 1/w, 1/d), from LakeSpill. Water is drawn only where it can reach
// at spill_level. Off by default, so every other water body is unchanged.
uniform bool use_spill = false;
uniform sampler2D spill_tex : filter_linear, repeat_disable;
uniform vec4 spill_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform float spill_level = 0.0;

// True when the reach mask says this world point is dry at spill_level.
bool spill_dry(vec2 world_xz) {
	if (!use_spill) {
		return false;
	}
	vec2 suv = (world_xz - spill_rect.xy) * spill_rect.zw;
	return suv.x >= 0.0 && suv.y >= 0.0 && suv.x <= 1.0 && suv.y <= 1.0
		&& texture(spill_tex, suv).r > spill_level;
}

// True when world_xz is inside the reach mask's square.
bool spill_inside(vec2 world_xz) {
	vec2 suv = (world_xz - spill_rect.xy) * spill_rect.zw;
	return use_spill && suv.x >= 0.0 && suv.y >= 0.0 && suv.x <= 1.0 && suv.y <= 1.0;
}
