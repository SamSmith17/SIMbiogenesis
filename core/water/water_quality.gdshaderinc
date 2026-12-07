// The water quality tier (Settings -> Lighting -> Water; Main.water_quality,
// RenderProfile "water"): one global for every water shader. Never added at
// runtime: it is declared in project.godot's [shader_globals].
global uniform int water_quality;

// 0: no screen reads and one octave of ripples. 1 and up: depth colour. What 2
// and 3 add comes with the water look (F-044 slice 6).
const int WATER_SIMPLE = 0;
const int WATER_CLEAR = 1;
const int WATER_REFLECTIVE = 2;
const int WATER_FULL = 3;
