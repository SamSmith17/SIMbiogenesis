class_name SnowCoverGpu
extends RefCounted

## The snow's cover map on the graphics card (F-051 Phase 4a). A camera looks straight down at everything on
## the cover layer; its depth picture comes here through `Capture`, one small compute step turns it into
## world heights, drops lone specks (SnowRaster.despeckle is the same rule on the CPU) and one channel is
## read back later. Everything but the constructor, read() and free_all() runs on the render thread; the
## graphics resources are freed there too. Forward+ only (`available()`).

const SHADER := "#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0) uniform sampler2D depth_tex;
layout(r32f, set = 0, binding = 1) uniform restrict writeonly image2D top_img;
layout(push_constant, std430) uniform P {
	vec4 a; // texels, world height of the near plane, metres from it to the far one, nothing here
} p;

void main() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int n = int(p.a.x);
	if (c.x >= n || c.y >= n) {
		return;
	}
	// Godot's depth runs 1 at the near plane to 0 at the far one, straight for a camera with no perspective.
	float d = texelFetch(depth_tex, c, 0).r;
	int k = 0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 q = c + ivec2(x, y);
			if (q.x >= 0 && q.y >= 0 && q.x < n && q.y < n && texelFetch(depth_tex, q, 0).r > 0.0) {
				k++;
			}
		}
	}
	imageStore(top_img, c, vec4(d > 0.0 && k >= KEEP ? p.a.y - (1.0 - d) * p.a.z : p.a.w));
}
"

var n := 0
var error := ""

var _rd: RenderingDevice
var _shader := RID()
var _pipe := RID()
var _sampler := RID()
var _top := RID()
var _ready := false


## The depth of one drawing, taken once for each job: {near_y, depth_m}.
class Capture extends CompositorEffect:
	var gpu: SnowCoverGpu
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
		gpu._take(rsb.get_depth_layer(0), job)
		job = {}
		taken += 1


static func available() -> bool:
	return RenderingServer.get_rendering_device() != null


func start(px: int) -> void:
	n = px
	RenderingServer.call_on_render_thread(_setup)


## cb(PackedByteArray): n x n floats, row 0 = north; empty when it could not be read.
func read(cb: Callable) -> void:
	RenderingServer.call_on_render_thread(_read.bind(cb))


func free_all() -> void:
	# Bound to itself so it outlives the last reference until the render thread has been there.
	RenderingServer.call_on_render_thread(_free_of.bind(self))


# -- render thread ----------------------------------------------------------------------------------------

func _setup() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		error = "no rendering device"
		return
	var src := RDShaderSource.new()
	src.language = RenderingDevice.SHADER_LANGUAGE_GLSL
	src.source_compute = SHADER.replace("KEEP", str(SnowRaster.KEEP_OF_9))
	var spirv := _rd.shader_compile_spirv_from_source(src)
	if spirv == null or not spirv.compile_error_compute.is_empty():
		error = spirv.compile_error_compute if spirv != null else "no SPIR-V"
		push_error("SnowCoverGpu: %s" % error)
		return
	_shader = _rd.shader_create_from_spirv(spirv)
	_pipe = _rd.compute_pipeline_create(_shader)
	_sampler = _rd.sampler_create(RDSamplerState.new())
	var tf := RDTextureFormat.new()
	tf.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
	tf.width = n
	tf.height = n
	tf.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	_top = _rd.texture_create(tf, RDTextureView.new())
	if not _top.is_valid():
		error = "not enough graphics memory"
		return
	_ready = true


static func _free_of(g: SnowCoverGpu) -> void:
	g._free()


func _free() -> void:
	_ready = false
	if _rd == null:
		return
	# The pipeline goes with its shader.
	for r: RID in [_top, _shader, _sampler]:
		if r.is_valid():
			_rd.free_rid(r)
	_top = RID()
	_shader = RID()
	_sampler = RID()


func _take(depth: RID, job: Dictionary) -> void:
	if not _ready or not depth.is_valid():
		return
	var du := RDUniform.new()
	du.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	du.binding = 0
	du.add_id(_sampler)
	du.add_id(depth)
	var tu := RDUniform.new()
	tu.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	tu.binding = 1
	tu.add_id(_top)
	var us: Array[RDUniform] = [du, tu]
	var set0 := UniformSetCacheRD.get_cache(_shader, 0, us)
	var push := PackedFloat32Array([float(n), float(job["near_y"]), float(job["depth_m"]), SnowRaster.NONE]).to_byte_array()
	var groups := ceili(float(n) / 8.0)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipe)
	_rd.compute_list_bind_uniform_set(cl, set0, 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, groups, groups, 1)
	_rd.compute_list_end()


func _read(cb: Callable) -> void:
	if not _ready:
		cb.call_deferred(PackedByteArray())
		return
	var err := _rd.texture_get_data_async(_top, 0, func(b: PackedByteArray) -> void:
		if cb.is_valid():
			cb.call_deferred(b))
	if err != OK:
		cb.call_deferred(_rd.texture_get_data(_top, 0))
