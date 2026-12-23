// Whether the town's power reaches a feeder, 0..1 (F-058). Every pole, wire and street
// light carries its feeder's number (0 = none known). For now the whole town is up or down
// together (grid_power: a solar storm's or a planned outage); a later slice gives each
// feeder its own state HERE, and nothing that includes this file has to change.
global uniform float grid_power;

float city_power(float feeder) {
	return clamp(grid_power, 0.0, 1.0);
}

// How far a street light has come on for a night of 0..1: all the way within twilight.
// StreetLightRuntime.ON_FROM / ON_FULL are the same numbers.
float city_lamp(float night) {
	return smoothstep(0.10, 0.34, night);
}
