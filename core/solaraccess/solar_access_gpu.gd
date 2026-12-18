class_name SolarAccessGpu
extends RefCounted

## The sums of a sun and shade study, on the graphics card.
##
## The study draws the real scene with ordinary cameras (SolarAccessStudy);
## a CompositorEffect on each one (`Capture`) hands its depth picture here:
##   1. one camera straight down over the area: the height of every point (the
##      top of whatever stands there: ground, roof, chimney, deck);
##   2. one camera per sun position, and one per patch of sky: a point is lit
##      when nothing in that picture is nearer the light than the point is.
##
## Textures, all n x n, row 0 = north, column 0 = west:
##   height  (height over the study's centre, valid)
##   normal  (the surface's slope)
##   sun     (beam that arrived, sunny hours, the same with nothing in the way)
##   sky     (sky light that arrived, the same with nothing in the way)
##   out     (kWh/m² a day, share of the open light, sunny hours a day, height;
##            x < 0 = nothing there)
##
## Everything but the constructor, status() and the job hand-over runs on the
## render thread.

const MODE_SURFACE := 0
const MODE_NORMALS := 1
const MODE_SUN := 2
const MODE_SKY := 3
const MODE_OUT := 4

const SHADER := "#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0) uniform sampler2D depth_tex;
layout(rg32f, set = 0, binding = 1) uniform restrict image2D height_img;
layout(rgba16f, set = 0, binding = 2) uniform restrict image2D normal_img;
layout(rgba32f, set = 0, binding = 3) uniform restrict image2D sun_img;
layout(rgba32f, set = 0, binding = 4) uniform restrict image2D sky_img;
layout(rgba32f, set = 0, binding = 5) uniform restrict image2D out_img;
layout(push_constant, std430) uniform P {
	vec4 a;   // n, mode, cell, lift
	vec4 cam; // camera from the area's centre, width of its picture (m)
	vec4 bx;  // picture right, near
	vec4 by;  // picture up, far
	vec4 l;   // toward the light, picture size (px)
	vec4 w;   // weight, hours, 1 = use the receiver, days
	vec4 r;   // receiver normal, scale of a part-done study
	vec4 x;
} p;

float dist_at(ivec2 q) {
	// Godot's depth runs 1 at the near plane to 0 at the far one, straight for
	// a camera with no perspective.
	float d = texelFetch(depth_tex, q, 0).r;
	return d <= 0.0 ? 1e20 : p.bx.w + (1.0 - d) * (p.by.w - p.bx.w);
}

float lit(vec3 pos, vec3 n) {
	float px = p.l.w;
	float texel = p.cam.w / px;
	float s = sqrt(max(0.0, 1.0 - pow(dot(n, p.l.xyz), 2.0)));
	vec3 q = pos + n * (texel * 1.5 * s + 0.02) - p.cam.xyz;
	vec2 uv = vec2(dot(q, p.bx.xyz), -dot(q, p.by.xyz)) / p.cam.w + 0.5;
	float me = -dot(q, p.l.xyz) - texel * 0.5 - 0.03;
	vec2 t = uv * px - 0.5;
	ivec2 b = ivec2(floor(t));
	vec2 f = t - vec2(b);
	ivec2 hi = ivec2(int(px)) - 1;
	if (b.x < 0 || b.y < 0 || b.x >= hi.x || b.y >= hi.y) {
		return 1.0;
	}
	vec4 o = vec4(dist_at(b), dist_at(b + ivec2(1, 0)), dist_at(b + ivec2(0, 1)), dist_at(b + ivec2(1, 1)));
	vec4 v = step(vec4(me), o);
	return mix(mix(v.x, v.y, f.x), mix(v.z, v.w, f.x), f.y);
}

void main() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int n = int(p.a.x);
	if (c.x >= n || c.y >= n) {
		return;
	}
	int mode = int(p.a.y);
	if (mode == 0) {
		float d = texelFetch(depth_tex, c, 0).r;
		float y = p.cam.y - (p.bx.w + (1.0 - d) * (p.by.w - p.bx.w));
		imageStore(height_img, c, vec4(d <= 0.0 ? 0.0 : y, d <= 0.0 ? 0.0 : 1.0, 0.0, 0.0));
		return;
	}
	vec2 h = imageLoad(height_img, c).xy;
	if (mode == 1) {
		vec2 g = vec2(0.0);
		for (int k = 0; k < 2; k++) {
			ivec2 e = k == 0 ? ivec2(1, 0) : ivec2(0, 1);
			vec2 ha = imageLoad(height_img, clamp(c - e, ivec2(0), ivec2(n - 1))).xy;
			vec2 hb = imageLoad(height_img, clamp(c + e, ivec2(0), ivec2(n - 1))).xy;
			int i = k == 0 ? c.x : c.y;
			// The gentler side: at an eave or a wall's foot the steep side is
			// the step, not the slope of the surface the point is on.
			float da = (i > 0 && ha.y > 0.5) ? h.x - ha.x : 1e9;
			float db = (i < n - 1 && hb.y > 0.5) ? hb.x - h.x : 1e9;
			float best = abs(da) < abs(db) ? da : db;
			g[k] = abs(best) > 1e8 ? 0.0 : best / p.a.z;
			// The ground is drawn in triangles metres across. Where the slope
			// over 4 m either way agrees with the one here, take that one: the
			// land's own shape, not the mesh's corners.
			int w = max(int(4.0 / p.a.z), 1);
			if (i >= w && i < n - w) {
				vec2 wa = imageLoad(height_img, c - e * w).xy;
				vec2 wb = imageLoad(height_img, c + e * w).xy;
				if (wa.y > 0.5 && wb.y > 0.5) {
					float broad = (wb.x - wa.x) / (2.0 * float(w) * p.a.z);
					g[k] = mix(broad, g[k], smoothstep(0.12, 0.25, abs(broad - g[k])));
				}
			}
		}
		vec3 nn = normalize(vec3(-g.x, 1.0, -g.y));
		imageStore(normal_img, c, vec4(nn, h.y));
		imageStore(sun_img, c, vec4(0.0));
		imageStore(sky_img, c, vec4(0.0));
		imageStore(out_img, c, vec4(-1.0, 0.0, 0.0, h.x));
		return;
	}
	if (h.y < 0.5) {
		return;
	}
	if (mode == 4) {
		vec4 s = imageLoad(sun_img, c);
		vec4 k = imageLoad(sky_img, c);
		float open = s.z + k.y;
		imageStore(out_img, c, vec4((s.x + k.x) * p.r.w / p.w.w, open > 1e-6 ? (s.x + k.x) / open : 0.0,
			s.y * p.r.w / p.w.w, h.x));
		return;
	}
	vec3 ns = imageLoad(normal_img, c).xyz;
	vec3 face = p.w.z > 0.5 ? p.r.xyz : ns;
	float cs = max(dot(face, p.l.xyz), 0.0);
	vec3 pos = vec3((float(c.x) + 0.5 - 0.5 * float(n)) * p.a.z, h.x + p.a.w,
		(float(c.y) + 0.5 - 0.5 * float(n)) * p.a.z);
	float v = lit(pos, ns);
	if (mode == 2) {
		vec4 s = imageLoad(sun_img, c);
		float up = cs > 0.0 ? 1.0 : 0.0;
		imageStore(sun_img, c, s + vec4(p.w.x * cs * v, p.w.y * v * up, p.w.x * cs, p.w.y * up));
	} else {
		vec4 s = imageLoad(sky_img, c);
		imageStore(sky_img, c, s + vec4(p.w.x * cs * v, p.w.x * cs, 0.0, 0.0));
	}
}
"

var n := 0
var cell := 1.0
var out_tex := RID()
var error := ""

var _rd: RenderingDevice
var _shader := RID()
var _pipe := RID()
var _sampler := RID()
var _tex: Array[RID] = []   # height, normal, sun, sky, out, dummy
var _ready := false


## The depth of one camera, read once for each job it is given.
class Capture extends CompositorEffect:
	var gpu: SolarAccessGpu
	var job: Dictionary = {}
	var taken := 0

	func _init() -> void:
		effect_callback_type = EFFECT_CALLBACK_TYPE_POST_OPAQUE
		access_resolved_depth = true

	func _render_callback(_type: int, render_data: RenderData) -> void:
		if job.is_empty() or gpu == null:
			return
		var rsb := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
		if rsb == null:
			return
		gpu._take(rsb.get_depth_layer(0), rsb.get_internal_size(), job)
		job = {}
		taken += 1


static func available() -> bool:
	return RenderingServer.get_rendering_device() != null


func start(points: int, cell_m: float) -> void:
	n = points
	cell = cell_m
	RenderingServer.call_on_render_thread(_setup)


func ready_to_run() -> bool:
	return _ready


## No camera needed: slopes + empty sums, or the result so far.
func run_normals() -> void:
	RenderingServer.call_on_render_thread(_pass.bind(RID(), _push({"mode": MODE_NORMALS}, 0.0)))


func run_out(days: float, scale: float) -> void:
	RenderingServer.call_on_render_thread(_pass.bind(RID(), _push({"mode": MODE_OUT, "days": days, "scale": scale}, 0.0)))


## cb(PackedFloat32Array) with a texture's numbers: "height" (2 a point) | "out" (4).
func read(which: String, cb: Callable) -> void:
	RenderingServer.call_on_render_thread(_read.bind(which, cb))


func free_all() -> void:
	_ready = false
	RenderingServer.call_on_render_thread(_free_rids.bind(_rd, _tex.duplicate(), _shader, _sampler))
	_tex.clear()
	_shader = RID()
	_sampler = RID()
	out_tex = RID()


# -- render thread ----------------------------------------------------------

static func _free_rids(rd: RenderingDevice, tex: Array, shader: RID, sampler: RID) -> void:
	if rd == null:
		return
	for t in tex:
		if (t as RID).is_valid():
			rd.free_rid(t)
	for r in [shader, sampler]:
		if (r as RID).is_valid():
			rd.free_rid(r)


func _setup() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		error = "no rendering device"
		return
	var src := RDShaderSource.new()
	src.language = RenderingDevice.SHADER_LANGUAGE_GLSL
	src.source_compute = SHADER
	var spirv := _rd.shader_compile_spirv_from_source(src)
	if spirv == null or not spirv.compile_error_compute.is_empty():
		error = spirv.compile_error_compute if spirv != null else "no SPIR-V"
		push_error("SolarAccessGpu: %s" % error)
		return
	_shader = _rd.shader_create_from_spirv(spirv)
	_pipe = _rd.compute_pipeline_create(_shader)
	_sampler = _rd.sampler_create(RDSamplerState.new())
	for f in [RenderingDevice.DATA_FORMAT_R32G32_SFLOAT, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT,
			RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT,
			RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT]:
		_tex.append(_make(f, n))
	_tex.append(_make(RenderingDevice.DATA_FORMAT_R32_SFLOAT, 1))
	for t in _tex:
		if not t.is_valid():
			error = "not enough graphics memory"
			return
	_rd.texture_clear(_tex[4], Color(-1.0, 0.0, 0.0, 0.0), 0, 1, 0, 1)
	out_tex = _tex[4]
	_ready = true


func _make(format: int, size: int) -> RID:
	var tf := RDTextureFormat.new()
	tf.format = format
	tf.width = size
	tf.height = size
	tf.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	return _rd.texture_create(tf, RDTextureView.new())


func _take(depth: RID, size: Vector2i, job: Dictionary) -> void:
	if _ready and depth.is_valid():
		_pass(depth, _push(job, float(size.x)))


## A job: {mode, cam (from the centre), size, near, far, basis, weight, hours,
## lift, receiver (ZERO = the surface's own), days, scale}.
func _push(j: Dictionary, px: float) -> PackedByteArray:
	var cam: Vector3 = j.get("cam", Vector3.ZERO)
	var b: Basis = j.get("basis", Basis.IDENTITY)
	var r: Vector3 = j.get("receiver", Vector3.ZERO)
	return PackedFloat32Array([
		n, int(j["mode"]), cell, float(j.get("lift", 0.0)),
		cam.x, cam.y, cam.z, float(j.get("size", 1.0)),
		b.x.x, b.x.y, b.x.z, float(j.get("near", 0.0)),
		b.y.x, b.y.y, b.y.z, float(j.get("far", 1.0)),
		b.z.x, b.z.y, b.z.z, px,
		float(j.get("weight", 0.0)), float(j.get("hours", 0.0)), 1.0 if r != Vector3.ZERO else 0.0, float(j.get("days", 1.0)),
		r.x, r.y, r.z, float(j.get("scale", 1.0)),
		0.0, 0.0, 0.0, 0.0]).to_byte_array()


func _pass(depth: RID, push: PackedByteArray) -> void:
	if not _ready:
		return
	var us: Array[RDUniform] = []
	var du := RDUniform.new()
	du.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	du.binding = 0
	du.add_id(_sampler)
	du.add_id(depth if depth.is_valid() else _tex[5])
	us.append(du)
	for k in 5:
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		u.binding = k + 1
		u.add_id(_tex[k])
		us.append(u)
	var set0 := UniformSetCacheRD.get_cache(_shader, 0, us)
	var groups := ceili(float(n) / 8.0)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipe)
	_rd.compute_list_bind_uniform_set(cl, set0, 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, groups, groups, 1)
	_rd.compute_list_end()


func _read(which: String, cb: Callable) -> void:
	if not _ready:
		cb.call_deferred(PackedFloat32Array())
		return
	var t := _tex[0] if which == "height" else _tex[4]
	var err := _rd.texture_get_data_async(t, 0, func(b: PackedByteArray) -> void:
		cb.call_deferred(b.to_float32_array()))
	if err != OK:
		cb.call_deferred(_rd.texture_get_data(t, 0).to_float32_array())
