// Whether the town's power reaches a feeder, 0..1 (F-058). Every pole, wire and street
// light carries its feeder's number (0 = none known, 2048 up = high-voltage lines). The
// whole town can be down (grid_power: a solar storm's or a planned outage), or one feeder
// (slice 6: GridRuntime writes city_feeders). StreetLightRuntime.power is the CPU's half.
global uniform float grid_power;
// R = has power, G = how loaded, 0..1; one texel a feeder (GridFlow.image).
global uniform sampler2D city_feeders : filter_nearest, repeat_disable;
// x = 1 once that picture is there, y = 1 to show power moving, z = how loaded the high-voltage lines are.
global uniform vec4 city_grid;

vec2 city_feeder_(float feeder) {
	int id = clamp(int(floor(feeder)), 0, 4095);
	return texelFetch(city_feeders, ivec2(id % 256, id / 256), 0).rg;
}

float city_power(float feeder) {
	float on = city_grid.x > 0.5 ? city_feeder_(feeder).r : 1.0;
	return clamp(grid_power, 0.0, 1.0) * on;
}

// How loaded a feeder's wires are at the place they are fed, 0..1.
float city_load(float feeder) {
	if (city_grid.x < 0.5) {
		return 0.0;
	}
	return feeder >= 2048.0 ? city_grid.z : city_feeder_(feeder).g;
}

// How far a street light has come on for a night of 0..1: all the way within twilight.
// StreetLightRuntime.ON_FROM / ON_FULL are the same numbers.
float city_lamp(float night) {
	return smoothstep(0.10, 0.34, night);
}
