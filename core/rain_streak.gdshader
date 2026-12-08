shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, fog_disabled;

// One raindrop as a motion streak along its own VELOCITY. The particle system
// aligns each drop's Y axis to its velocity (particle_flag_align_y), so a drop
// blown sideways by the wind draws slanted and a drop in still air falls
// straight down. The quad turns about that axis to face the camera.
// Width and length come from PrecipitationVfx (drop diameter, and the distance
// the drop covers in a camera-shutter-like exposure).

uniform float streak_width = 0.01;    // metres
uniform float streak_length = 0.25;   // metres
uniform vec4 drop_color : source_color = vec4(0.82, 0.86, 0.92, 0.5);
// The scene's light under a storm sky (PrecipitationVfx; 1 = an open sky): a
// drop is no brighter than what lights it.
uniform float rain_light = 1.0;
// A drop this near the eye is not drawn (it filled the view as a thick bar);
// whole from NEAR_FULL_M.
const float NEAR_NONE_M = 0.9;
const float NEAR_FULL_M = 2.8;
// Share of a drop's brightness kept in the dark: rain does not glow at night.
const float NIGHT_LIGHT = 0.2;
// a = daylight 0..1 (Main pushes it for the water).
global uniform vec4 water_sky_zenith;

varying float v_edge;
varying float v_along;
varying float v_near;

void vertex() {
	vec3 center = MODEL_MATRIX[3].xyz;
	vec3 axis = MODEL_MATRIX[1].xyz;
	float al = length(axis);
	axis = al > 0.00001 ? axis / al : vec3(0.0, -1.0, 0.0);
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	vec3 to_cam = cam - center;
	float tl = length(to_cam);
	to_cam = tl > 0.00001 ? to_cam / tl : vec3(0.0, 0.0, 1.0);
	vec3 side = cross(axis, to_cam);
	float sl = length(side);
	side = sl > 0.00001 ? side / sl : vec3(1.0, 0.0, 0.0);
	// QuadMesh of size 1: VERTEX.xy in [-0.5, 0.5].
	vec3 world = center + side * VERTEX.x * streak_width + axis * VERTEX.y * streak_length;
	v_edge = VERTEX.x * 2.0;
	v_along = VERTEX.y + 0.5;
	v_near = smoothstep(NEAR_NONE_M, NEAR_FULL_M, tl);
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(world, 1.0);
}

void fragment() {
	// Soft across the streak; brightest at the head, fading along the tail.
	float edge = 1.0 - clamp(abs(v_edge), 0.0, 1.0);
	float tail = mix(0.25, 1.0, clamp(v_along, 0.0, 1.0))
			* smoothstep(0.0, 0.2, v_along) * (1.0 - smoothstep(0.88, 1.0, v_along));
	ALBEDO = drop_color.rgb * rain_light * mix(NIGHT_LIGHT, 1.0, clamp(water_sky_zenith.a, 0.0, 1.0));
	ALPHA = drop_color.a * edge * tail * v_near;
}
