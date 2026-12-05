class_name CloudNoise3D
extends RefCounted

## The 3D noise volume of the convective cloud towers (F-042 slice 4a,
## plans/CLOUD_TYPES_PLAN.md, Phase 4). Pure and static: it touches no node and no
## singleton, so build_images() may run on a WorkerThreadPool task; make_texture()
## wraps the result on the main thread. The sky shader reads it as
## `uniform sampler3D cloud_noise3d` (slice 4b).
##
## Two channels of a size^3 volume, 8 bits each, both seamless in x, y and z:
##   R  a low-frequency Perlin fBm (the bulk shape of a tower)
##   G  inverted cellular (Worley) fBm (billow erosion: bright at the cell points)
## A given (size, seed) always makes the same bytes: nothing here uses randf.
##
## FastNoiseLite.get_seamless_image_3d() does the tiling (it blends the volume with
## itself shifted by half a period along each axis, weighted by a skirt); the
## selftest (cloud_noise3d_selftest.gd) pins that the wrap step in all three axes is
## no bigger than the steps inside the volume.

const DEFAULT_SIZE := 64
const DEFAULT_SEED := 1337
## The skirt of the seamless blend: the share of the volume near each face that is
## mixed with the opposite side.
const SKIRT := 0.15
## Cycles per voxel of the two channels at fractal octave 1, as a share of 1/size:
## R has 3 periods across the volume and G about 5 cells.
const BULK_CELLS := 3.0
const CELL_CELLS := 5.0


## `size` slices (z = 0 .. size-1) of size x size, FORMAT_RG8.
static func build_images(size: int = DEFAULT_SIZE, seed: int = DEFAULT_SEED) -> Array[Image]:
	var n := clampi(size, 4, 256)
	var bulk := FastNoiseLite.new()
	bulk.noise_type = FastNoiseLite.TYPE_PERLIN
	bulk.seed = seed
	bulk.frequency = BULK_CELLS / float(n)
	bulk.fractal_type = FastNoiseLite.FRACTAL_FBM
	bulk.fractal_octaves = 3
	bulk.fractal_lacunarity = 2.0
	bulk.fractal_gain = 0.5
	var cell := FastNoiseLite.new()
	cell.noise_type = FastNoiseLite.TYPE_CELLULAR
	cell.seed = seed + 1
	cell.frequency = CELL_CELLS / float(n)
	cell.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN
	cell.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	cell.fractal_type = FastNoiseLite.FRACTAL_FBM
	cell.fractal_octaves = 2
	cell.fractal_lacunarity = 2.0
	cell.fractal_gain = 0.5
	var r_slices: Array[Image] = bulk.get_seamless_image_3d(n, n, n, false, SKIRT, true)
	var g_slices: Array[Image] = cell.get_seamless_image_3d(n, n, n, true, SKIRT, true)
	var out: Array[Image] = []
	for z in n:
		var r := r_slices[z]
		var g := g_slices[z]
		if r.get_format() != Image.FORMAT_L8:
			r.convert(Image.FORMAT_L8)
		if g.get_format() != Image.FORMAT_L8:
			g.convert(Image.FORMAT_L8)
		var rd := r.get_data()
		var gd := g.get_data()
		var data := PackedByteArray()
		data.resize(n * n * 2)
		for i in n * n:
			data[i * 2] = rd[i]
			data[i * 2 + 1] = gd[i]
		out.append(Image.create_from_data(n, n, false, Image.FORMAT_RG8, data))
	return out


## The volume as a texture. No mipmaps (the slices are 64 px: the sky samples it with
## a linear filter at a few octaves, never far below one texel). Main thread.
static func make_texture(images: Array[Image]) -> ImageTexture3D:
	var tex := ImageTexture3D.new()
	if images.is_empty():
		return tex
	tex.create(Image.FORMAT_RG8, images[0].get_width(), images[0].get_height(), images.size(), false, images)
	return tex
