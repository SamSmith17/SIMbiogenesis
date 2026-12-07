// The water quality tier (Settings -> Lighting -> Water; Main.water_quality,
// RenderProfile "water"): one global for every water shader. Never added at
// runtime: it is declared in project.godot's [shader_globals].
global uniform int water_quality;

// 0: its own compiled shaders with no screen or depth read (WaterLook swaps
// them in). 1: refraction, depth colour, the sky from the screen. 2: + marched
// reflections and rain rings. 3: + longer rays, fine waves, caustics
// (core/water/water_look.gdshaderinc).
const int WATER_SIMPLE = 0;
const int WATER_CLEAR = 1;
const int WATER_REFLECTIVE = 2;
const int WATER_FULL = 3;
