shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, skip_vertex_transform;

// A lightning channel as a strip of quads, one a segment, turned to the camera here. Mesh (world metres, from
// LightningVfx._bolt_mesh): VERTEX = the segment's end, NORMAL = its direction, UV.x = -1 / 1 the side,
// UV.y = -1 / 1 which end, COLOR = ( width, brightness, place 0..1 down the bolt, 0 ).

uniform float strength = 0.0;         // the stroke's light now
uniform float reveal = 1.0;           // how far down the leader has come
uniform float core_m = 2.2;           // half the glowing core's width, metres (drawn at least a pixel wide)
uniform float haze = 1.0;             // what the air leaves of it
uniform vec3 bolt_color : source_color = vec3( 0.72, 0.80, 1.0 );

const float HALO = 9.0;

void vertex()
{
	vec3 p = ( VIEW_MATRIX * vec4( VERTEX, 1.0 ) ).xyz;
	vec3 d = normalize( ( VIEW_MATRIX * vec4( NORMAL, 0.0 ) ).xyz );
	vec3 side = cross( d, normalize( p ) );
	float sl = length( side );
	side = sl > 0.0001 ? side / sl : vec3( 1.0, 0.0, 0.0 );
	float px = 2.0 * max( -p.z, 1.0 ) / ( abs( PROJECTION_MATRIX[1][1] ) * VIEWPORT_SIZE.y );
	float w = max( core_m * COLOR.r, px * 0.62 * mix( 0.5, 1.0, COLOR.r ) ) * HALO;
	p += side * ( UV.x * w ) + d * ( UV.y * w * 0.12 );
	VERTEX = p;
	NORMAL = vec3( 0.0, 0.0, 1.0 );
	vec4 clip = PROJECTION_MATRIX * vec4( p, 1.0 );
	// A storm stands beyond the camera's far plane: hold the bolt on it, behind everything that is drawn.
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	clip.z = min( clip.z, 0.99999 * clip.w );
#else
	clip.z = max( clip.z, 0.0000001 * clip.w );
#endif
	POSITION = clip;
}

void fragment()
{
	if( COLOR.b > reveal )
		discard;
	float r = min( abs( UV.x ), 1.0 );
	float core = exp( -r * r * HALO * HALO * 0.9 );
	float halo = exp( -r * 4.0 ) * ( 1.0 - r );
	vec3 c = mix( bolt_color, vec3( 1.0 ), core ) * ( core * 7.0 + halo * 0.4 );
	ALBEDO = c * ( strength * COLOR.g * haze );
}
