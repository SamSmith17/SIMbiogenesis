class_name RealCamSkyline
extends RefCounted

## The far-skyline refinement's image side (F-052 slice 6, plans/
## REAL_CAMERA_MATCH_PLAN.md "Slice 6"). PURE and static: Images and packed
## arrays in, packed arrays and Dictionaries out; no node, autoload, viewport
## or renderer. Every function loads under `--script`.
##
## MASKS are L8 SKY masks: 255 = open sky, 0 = anything else. The REAL frame's
## comes from `sky_mask` (a 480-wide copy, Otsu on luminance and blue ratio,
## flood fill from the top row); the SIM's comes from `sim_sky_mask` (the
## magenta background of RealCamRenderer's "mask" render). `median_masks`
## votes several real frames (cloud tops come and go; the skyline stays).
##
## THE SKYLINE of a mask, per column, is the LAST SKY PIXEL above the first
## non-sky one (pixel centre (x, y - 1) in mask pixels, y = the first non-sky
## row; a column that starts non-sky or is all sky has none). The real edge
## image marks every SKY pixel that has a non-sky 4-neighbour, and the sim's
## directions are taken at the same last-sky-pixel centre: both sides carry the
## same half-pixel convention, so it cancels (a band on BOTH sides would put a
## ridge, not a valley, on the boundary itself).
##
## DISTANCE TRANSFORM. `distance_transform` is the exact Euclidean EDT
## (Felzenszwalb and Huttenlocher's 1-D lower envelope of parabolas, a column
## pass then a row pass). `dt_pyramid` repeats it on 2x max-pooled edge images
## (any edge in a block keeps the block an edge), `levels` deep, for the coarse
## to fine solve. A pyramid is a Dictionary:
##   {levels: [{w, h, dt: PackedFloat32Array, px}], n_levels, w0, h0,
##    scale0 (image px per level-0 pixel), img_w, img_h, has_edge}
## `px` is the image pixels per DT pixel of that level, so `sample_dt` answers
## in IMAGE PIXELS at every level. Image pixel (u, v) (centres at integers, the
## outer edge at -0.5) maps to level L's grid by
##   a = (u + 0.5) / scale0 - 0.5            level-0 coordinate
##   x = (a - (2^L - 1) / 2) / 2^L           level-L coordinate
## Outside the grid the sample is the border value plus the distance out.
##
## THE SIM'S FAR SKYLINE. `sim_skyline_dirs` takes the two masks (far = the
## record's far plane, and far = FAR_SPLIT_M), keeps the columns where the
## all-mask's skyline is geometry the near mask lacks, and unprojects those
## pixels to WORLD directions (the lens at the sim's size, xf the camera's
## transform). With the real mask it also leaves out the columns where the sim
## has open sky at the height of the real skyline, allowing the pose's slop:
## "the map ends before the real skyline" (terrain beyond the loaded extent),
## reported as a fraction of the width.

const MASK_WIDTH := 480
const SKY := 255
## The far skyline is what only the far render (rec.far) has, beyond this.
const FAR_SPLIT_M := 2000.0
const LEVELS := 4
## An Otsu split counts as real when it explains this share of the variance.
const MIN_SEPARATION := 0.30
## A bluish pixel is sky only when at least this share of the luminance threshold bright.
const BLUE_LUM_FLOOR := 0.5
const BIG_SQ := 1.0e12
const FAR_MARGIN_PX := 2
const SLOP_DEG := 2.5


# ---------------------------------------------------------------------------
# The real frame's sky mask
# ---------------------------------------------------------------------------

## Sky mask of a real frame. opts: {width: 480, min_sep: 0.30,
## fill_islands: true}. L8, 255 = sky, `width` wide. Empty Image when `img` is
## empty. Luminance and blue ratio (b / (r + g + b)) each get an Otsu
## threshold; a feature whose split explains < min_sep of its variance is not
## trusted (when neither is, luminance is used anyway). A pixel is sky-like
## when it is bright, or bluish and not much darker than the bright threshold
## (a dark blue sea is not sky); the mask is the sky-like pixels connected to
## the TOP row (4-connected), and, when fill_islands, any non-sky blob that
## touches no image edge (a bird, a dark cloud) is put back into the sky.
static func sky_mask(img: Image, opts: Dictionary = {}) -> Image:
	if img == null or img.is_empty():
		return Image.new()
	var mw := maxi(int(opts.get("width", MASK_WIDTH)), 2)
	var src := img
	if src.is_compressed():
		src = img.duplicate() as Image
		src.decompress()
	var w0 := src.get_width()
	var h0 := src.get_height()
	var mh := maxi(int(round(float(h0) * float(mw) / float(w0))), 2)
	var small := src.duplicate() as Image
	if w0 != mw or h0 != mh:
		small.resize(mw, mh, Image.INTERPOLATE_LANCZOS if w0 >= 2 * mw else Image.INTERPOLATE_BILINEAR)
	small.convert(Image.FORMAT_RGB8)
	var data := small.get_data()
	var n := mw * mh
	var lum := PackedByteArray()
	lum.resize(n)
	var blue := PackedByteArray()
	blue.resize(n)
	var hl := PackedInt32Array()
	hl.resize(256)
	var hb := PackedInt32Array()
	hb.resize(256)
	for i in n:
		var r := int(data[i * 3])
		var g := int(data[i * 3 + 1])
		var b := int(data[i * 3 + 2])
		var y := clampi(int((0.2126 * r + 0.7152 * g + 0.0722 * b) + 0.5), 0, 255)
		var br := clampi(int(255.0 * float(b) / float(r + g + b + 1)), 0, 255)
		lum[i] = y
		blue[i] = br
		hl[y] += 1
		hb[br] += 1
	var ol := otsu(hl)
	var ob := otsu(hb)
	var min_sep := float(opts.get("min_sep", MIN_SEPARATION))
	var use_l := float(ol["sep"]) >= min_sep
	var use_b := float(ob["sep"]) >= min_sep
	if not use_l and not use_b:
		use_l = true
	var tl := int(ol["t"])
	var tb := int(ob["t"])
	var lum_floor := int(float(tl) * BLUE_LUM_FLOOR)
	var cand := PackedByteArray()
	cand.resize(n)
	for i in n:
		var ok := false
		if use_l and int(lum[i]) >= tl:
			ok = true
		elif use_b and int(blue[i]) >= tb and int(lum[i]) >= lum_floor:
			ok = true
		cand[i] = 1 if ok else 0
	var sky := _flood(cand, mw, mh, _top_seeds(cand, mw), 1)
	if bool(opts.get("fill_islands", true)):
		_fill_islands(sky, mw, mh)
	var out := Image.create_from_data(mw, mh, false, Image.FORMAT_L8, _to_mask_bytes(sky))
	return out


## Otsu's threshold of a 256-bin histogram: {t: first bin of the upper class,
## sep: between-class variance / total variance in [0, 1]}.
static func otsu(hist: PackedInt32Array) -> Dictionary:
	var total := 0.0
	var sum_all := 0.0
	for i in 256:
		total += float(hist[i])
		sum_all += float(i) * float(hist[i])
	if total <= 0.0:
		return {"t": 128, "sep": 0.0}
	var mean := sum_all / total
	var var_t := 0.0
	for i in 256:
		var d := float(i) - mean
		var_t += float(hist[i]) * d * d
	var_t /= total
	var w_b := 0.0
	var sum_b := 0.0
	var best := -1.0
	var best_t := 0
	for t in 256:
		w_b += float(hist[t])
		if w_b <= 0.0:
			continue
		var w_f := total - w_b
		if w_f <= 0.0:
			break
		sum_b += float(t) * float(hist[t])
		var m_b := sum_b / w_b
		var m_f := (sum_all - sum_b) / w_f
		var between := (w_b / total) * (w_f / total) * (m_b - m_f) * (m_b - m_f)
		if between > best:
			best = between
			best_t = t
	if best < 0.0:
		return {"t": 128, "sep": 0.0}
	return {"t": best_t + 1, "sep": best / var_t if var_t > 0.0 else 0.0}


## Per-pixel majority of up to 8 sky masks of one size (sky when MORE than half
## say sky). Empty Image for an empty list or mixed sizes.
static func median_masks(masks: Array) -> Image:
	var list: Array = []
	for m in masks:
		if m is Image and not (m as Image).is_empty():
			list.append(m)
		if list.size() >= 8:
			break
	if list.is_empty():
		return Image.new()
	var w := (list[0] as Image).get_width()
	var h := (list[0] as Image).get_height()
	var votes := PackedInt32Array()
	votes.resize(w * h)
	for m in list:
		var im: Image = m
		if im.get_width() != w or im.get_height() != h:
			return Image.new()
		var d := _l8_bytes(im)
		for i in w * h:
			if int(d[i]) >= 128:
				votes[i] += 1
	var out := PackedByteArray()
	out.resize(w * h)
	var need := list.size() / 2 + 1
	for i in w * h:
		out[i] = SKY if votes[i] >= need else 0
	return Image.create_from_data(w, h, false, Image.FORMAT_L8, out)


## The sim's "mask" render (RealCamRenderer: a magenta background) as a sky
## mask: magenta = sky. Classified at the render's size (a blob of geometry
## touching no image edge is filled back into the sky), then a nearest-neighbour
## resize to `width` when it is another width (0 = keep).
static func sim_sky_mask(render: Image, width: int = 0) -> Image:
	if render == null or render.is_empty():
		return Image.new()
	var src := render.duplicate() as Image
	if src.is_compressed():
		src.decompress()
	src.convert(Image.FORMAT_RGB8)
	var w := src.get_width()
	var h := src.get_height()
	var data := src.get_data()
	var flags := PackedByteArray()
	flags.resize(w * h)
	for i in w * h:
		var r := int(data[i * 3])
		var g := int(data[i * 3 + 1])
		var b := int(data[i * 3 + 2])
		flags[i] = 1 if (r >= 204 and b >= 204 and g <= 64 and absi(r - b) <= 40) else 0
	# Geometry floating in the sky (rain, a bird mesh, a stray particle) is not a skyline.
	_fill_islands(flags, w, h)
	var m := Image.create_from_data(w, h, false, Image.FORMAT_L8, _to_mask_bytes(flags))
	if width > 0 and width != w:
		m.resize(width, maxi(int(round(float(h) * float(width) / float(w))), 1), Image.INTERPOLATE_NEAREST)
	return m


## Everything the real frame needs, in one call a worker thread can run: the
## sky mask of one frame, or the median of up to 8 (`frames`: Array of Image of
## one size), its edge image and the pyramid. `img_w` is the picture's width in
## px (the record's), which sets the DT's px per pixel. opts go to sky_mask.
## {mask, edge_pts (the skyline, mask px), pyramid} or {} when there is no usable frame.
static func prepare_real(frames: Array, img_w: int, opts: Dictionary = {}) -> Dictionary:
	var masks: Array = []
	for f in frames:
		if f is Image and not (f as Image).is_empty():
			var m := sky_mask(f as Image, opts)
			if not m.is_empty():
				masks.append(m)
		if masks.size() >= 8:
			break
	if masks.is_empty():
		return {}
	var mask: Image = masks[0] if masks.size() == 1 else median_masks(masks)
	if mask.is_empty():
		return {}
	return {"mask": mask, "edge_pts": skyline_edge(mask),
		"pyramid": dt_pyramid(edge_image(mask), LEVELS, img_w)}


# ---------------------------------------------------------------------------
# The skyline of a mask
# ---------------------------------------------------------------------------

## Per column: the row of the first non-sky pixel from the top (0 when the
## column starts non-sky, h when it is all sky).
static func skyline_rows(mask: Image) -> PackedInt32Array:
	var w := mask.get_width()
	var h := mask.get_height()
	var d := _l8_bytes(mask)
	var out := PackedInt32Array()
	out.resize(w)
	for x in w:
		var y := 0
		while y < h and int(d[y * w + x]) >= 128:
			y += 1
		out[x] = y
	return out


## The skyline as points in MASK pixels: (x, y - 1), the last sky pixel's
## centre, for every column that has one.
static func skyline_edge(mask: Image) -> PackedVector2Array:
	var out := PackedVector2Array()
	if mask == null or mask.is_empty():
		return out
	var h := mask.get_height()
	var rows := skyline_rows(mask)
	for x in rows.size():
		var y := rows[x]
		if y > 0 and y < h:
			out.append(Vector2(float(x), float(y - 1)))
	return out


## Edge image (L8, 255 on an edge): every sky pixel with a non-sky 4-neighbour.
static func edge_image(mask: Image) -> Image:
	if mask == null or mask.is_empty():
		return Image.new()
	var w := mask.get_width()
	var h := mask.get_height()
	return Image.create_from_data(w, h, false, Image.FORMAT_L8, _edge_bytes(_l8_bytes(mask), w, h))


static func _edge_bytes(d: PackedByteArray, w: int, h: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(w * h)
	out.fill(0)
	for y in h:
		for x in w:
			var i := y * w + x
			if int(d[i]) < 128:
				continue
			if (x > 0 and int(d[i - 1]) < 128) or (x < w - 1 and int(d[i + 1]) < 128) \
					or (y > 0 and int(d[i - w]) < 128) or (y < h - 1 and int(d[i + w]) < 128):
				out[i] = 255
	return out


# ---------------------------------------------------------------------------
# Distance transform
# ---------------------------------------------------------------------------

## Euclidean distance, in pixels, from every pixel to the nearest edge pixel
## (value > 0) of an L8 image; row-major w x h. With no edge at all every value
## is 1e6.
static func distance_transform(edge_img: Image) -> PackedFloat32Array:
	if edge_img == null or edge_img.is_empty():
		return PackedFloat32Array()
	return _dt_bytes(_l8_bytes(edge_img), edge_img.get_width(), edge_img.get_height())


static func _dt_bytes(d: PackedByteArray, w: int, h: int) -> PackedFloat32Array:
	var n := w * h
	var f := PackedFloat64Array()
	f.resize(n)
	for i in n:
		f[i] = 0.0 if int(d[i]) > 0 else BIG_SQ
	var g := PackedFloat64Array()
	g.resize(n)
	var m := maxi(w, h)
	var v := PackedInt32Array()
	v.resize(m + 1)
	var z := PackedFloat64Array()
	z.resize(m + 2)
	for x in w:
		_edt_1d(f, g, x, w, h, v, z)
	for y in h:
		_edt_1d(g, f, y * w, 1, w, v, z)
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		out[i] = sqrt(f[i])
	return out


## Felzenszwalb's 1-D squared distance transform of src[off + q * stride],
## q in 0..n-1, into dst; v and z are scratch (n + 1 and n + 2 long).
static func _edt_1d(src: PackedFloat64Array, dst: PackedFloat64Array, off: int, stride: int, n: int,
		v: PackedInt32Array, z: PackedFloat64Array) -> void:
	var k := 0
	v[0] = 0
	z[0] = -1.0e30
	z[1] = 1.0e30
	for q in range(1, n):
		var fq := src[off + q * stride] + float(q * q)
		var s := 0.0
		while true:
			var p := v[k]
			s = (fq - (src[off + p * stride] + float(p * p))) / (2.0 * float(q - p))
			if s <= z[k]:
				k -= 1
			else:
				break
		k += 1
		v[k] = q
		z[k] = s
		z[k + 1] = 1.0e30
	k = 0
	for q in n:
		while z[k + 1] < float(q):
			k += 1
		var p2 := v[k]
		dst[off + q * stride] = float((q - p2) * (q - p2)) + src[off + p2 * stride]


## The pyramid of distance transforms (see the header). `edge_img` is the
## level-0 edge image; `img_w` the width of the PICTURE it stands for (0 = the
## edge image's own width), which sets `px`.
static func dt_pyramid(edge_img: Image, levels: int = LEVELS, img_w: int = 0) -> Dictionary:
	if edge_img == null or edge_img.is_empty():
		return {}
	var w := edge_img.get_width()
	var h := edge_img.get_height()
	var iw := img_w if img_w > 0 else w
	var s0 := float(iw) / float(w)
	var cur := _l8_bytes(edge_img)
	var has_edge := false
	for i in cur.size():
		if int(cur[i]) > 0:
			has_edge = true
			break
	var lv: Array = []
	var cw := w
	var ch := h
	for l in maxi(levels, 1):
		lv.append({"w": cw, "h": ch, "dt": _dt_bytes(cur, cw, ch), "px": s0 * float(1 << l)})
		if l < levels - 1:
			cur = _pool2(cur, cw, ch)
			cw = (cw + 1) / 2
			ch = (ch + 1) / 2
	return {"levels": lv, "n_levels": lv.size(), "w0": w, "h0": h, "scale0": s0, "img_w": iw,
		"img_h": float(h) * s0, "has_edge": has_edge}


static func _pool2(d: PackedByteArray, w: int, h: int) -> PackedByteArray:
	var nw := (w + 1) / 2
	var nh := (h + 1) / 2
	var out := PackedByteArray()
	out.resize(nw * nh)
	out.fill(0)
	for y in h:
		var row := (y >> 1) * nw
		for x in w:
			if int(d[y * w + x]) > 0:
				out[row + (x >> 1)] = 255
	return out


## Distance (image pixels) to the nearest skyline at image pixel (u, v), from
## pyramid level `level`, bilinear; the border value plus the way out outside.
static func sample_dt(pyr: Dictionary, level: int, u: float, v: float) -> float:
	var lvs: Array = pyr["levels"]
	var l := clampi(level, 0, lvs.size() - 1)
	var lv: Dictionary = lvs[l]
	var s0 := float(pyr["scale0"])
	var n := float(1 << l)
	var half := (n - 1.0) * 0.5
	var x := (((u + 0.5) / s0 - 0.5) - half) / n
	var y := (((v + 0.5) / s0 - 0.5) - half) / n
	var w := int(lv["w"])
	var h := int(lv["h"])
	var ox := 0.0
	var oy := 0.0
	if x < 0.0:
		ox = -x
		x = 0.0
	elif x > float(w - 1):
		ox = x - float(w - 1)
		x = float(w - 1)
	if y < 0.0:
		oy = -y
		y = 0.0
	elif y > float(h - 1):
		oy = y - float(h - 1)
		y = float(h - 1)
	var x0 := mini(int(x), maxi(w - 2, 0))
	var y0 := mini(int(y), maxi(h - 2, 0))
	var x1 := mini(x0 + 1, w - 1)
	var y1 := mini(y0 + 1, h - 1)
	var fx := x - float(x0)
	var fy := y - float(y0)
	var dt: PackedFloat32Array = lv["dt"]
	var a := dt[y0 * w + x0]
	var b := dt[y0 * w + x1]
	var c := dt[y1 * w + x0]
	var e := dt[y1 * w + x1]
	var val := (a * (1.0 - fx) + b * fx) * (1.0 - fy) + (c * (1.0 - fx) + e * fx) * fy
	if ox > 0.0 or oy > 0.0:
		val += sqrt(ox * ox + oy * oy)
	return val * float(lv["px"])


# ---------------------------------------------------------------------------
# The sim's far skyline
# ---------------------------------------------------------------------------

## The far skyline of the sim as world directions.
##   mask_all   sky mask of the render with far = rec.far
##   mask_near  sky mask of the render with far = FAR_SPLIT_M (same size)
##   lens       the lens of the RENDER (any size: its w / h are read against the
##              masks' size, so a 480-wide mask under the 1920 lens works)
##   xf         the render camera's Transform3D (camera to world)
## opts: {real_mask: Image (sky mask of the real frame, any size: enables the
##   "map ends" test), far_margin_px: 2, slop_deg: 2.5}.
## Returns {dirs: PackedVector3Array (unit, world), cols: PackedInt32Array (the
##   mask column of each), n_cols, n_far (before the map-end test), n_masked
##   (columns left out), masked_out_frac (n_masked / n_cols), masked:
##   PackedByteArray (1 per column), rows_all: PackedInt32Array}.
static func sim_skyline_dirs(mask_all: Image, mask_near: Image, lens: CameraLens, xf: Transform3D,
		opts: Dictionary = {}) -> Dictionary:
	var out := {"dirs": PackedVector3Array(), "cols": PackedInt32Array(), "n_cols": 0, "n_far": 0,
		"n_masked": 0, "masked_out_frac": 0.0, "masked": PackedByteArray(), "rows_all": PackedInt32Array()}
	if mask_all == null or mask_near == null or mask_all.is_empty() or mask_near.is_empty():
		return out
	var mw := mask_all.get_width()
	var mh := mask_all.get_height()
	if mask_near.get_width() != mw or mask_near.get_height() != mh:
		return out
	var sx := float(lens.w) / float(mw)
	var sy := float(lens.h) / float(mh)
	var margin := int(opts.get("far_margin_px", FAR_MARGIN_PX))
	var ya := skyline_rows(mask_all)
	var yn := skyline_rows(mask_near)
	out["n_cols"] = mw
	out["rows_all"] = ya
	var masked := PackedByteArray()
	masked.resize(mw)
	masked.fill(0)
	var real_mask := opts.get("real_mask") as Image
	if real_mask != null and not real_mask.is_empty():
		var rw := real_mask.get_width()
		var rh := real_mask.get_height()
		var yr := skyline_rows(real_mask)
		var f_mask := lens.f * float(mw) / float(lens.w)
		var slop := maxi(int(round(f_mask * deg_to_rad(float(opts.get("slop_deg", SLOP_DEG))))), 2)
		for x in mw:
			var rc := clampi(int((float(x) + 0.5) * float(rw) / float(mw)), 0, rw - 1)
			var y_real := yr[rc]
			if y_real <= 0 or y_real >= rh:
				continue  # no real skyline here: nothing to compare with
			var real_y := float(y_real) * float(mh) / float(rh)
			var lo := maxi(x - slop, 0)
			var hi := mini(x + slop, mw - 1)
			var min_sim := mh
			for xx in range(lo, hi + 1):
				min_sim = mini(min_sim, ya[xx])
			if float(min_sim) > real_y + float(slop):
				masked[x] = 1
	var dirs := PackedVector3Array()
	var cols := PackedInt32Array()
	var n_far := 0
	var n_masked := 0
	for x in mw:
		if masked[x] == 1:
			n_masked += 1
		var y := ya[x]
		if y <= 0 or y >= mh:
			continue
		if yn[x] < y + margin:
			continue  # the near render has this geometry too: not far
		n_far += 1
		if masked[x] == 1:
			continue
		var u := (float(x) + 0.5) * sx - 0.5
		var v := (float(y - 1) + 0.5) * sy - 0.5
		var ray := RealCamResiduals.unproject(lens, u, v)
		if ray[3] < 0.5:
			continue
		var wd := RealCamPose.cam_to_world(xf, ray)
		dirs.append(Vector3(wd[0], wd[1], wd[2]))
		cols.append(x)
	out["dirs"] = dirs
	out["cols"] = cols
	out["n_far"] = n_far
	out["n_masked"] = n_masked
	out["masked_out_frac"] = float(n_masked) / float(mw)
	out["masked"] = masked
	return out


# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------

static func _l8_bytes(img: Image) -> PackedByteArray:
	if img.get_format() == Image.FORMAT_L8:
		return img.get_data()
	var c := img.duplicate() as Image
	if c.is_compressed():
		c.decompress()
	c.convert(Image.FORMAT_L8)
	return c.get_data()


static func _to_mask_bytes(flags: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(flags.size())
	for i in flags.size():
		out[i] = SKY if flags[i] != 0 else 0
	return out


static func _top_seeds(cand: PackedByteArray, w: int) -> PackedInt32Array:
	var s := PackedInt32Array()
	for x in w:
		if cand[x] != 0:
			s.append(x)
	return s


## 4-connected flood over pixels equal to `want`, from the seeds (which are
## taken as they are). Returns 1 on the filled pixels, 0 elsewhere.
static func _flood(cand: PackedByteArray, w: int, h: int, seeds: PackedInt32Array, want: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(w * h)
	out.fill(0)
	var stack := PackedInt32Array()
	for s in seeds:
		if out[s] == 0 and int(cand[s]) == want:
			out[s] = 1
			stack.append(s)
	while not stack.is_empty():
		var i := stack[stack.size() - 1]
		stack.resize(stack.size() - 1)
		var x := i % w
		var y := i / w
		if x > 0 and out[i - 1] == 0 and int(cand[i - 1]) == want:
			out[i - 1] = 1
			stack.append(i - 1)
		if x < w - 1 and out[i + 1] == 0 and int(cand[i + 1]) == want:
			out[i + 1] = 1
			stack.append(i + 1)
		if y > 0 and out[i - w] == 0 and int(cand[i - w]) == want:
			out[i - w] = 1
			stack.append(i - w)
		if y < h - 1 and out[i + w] == 0 and int(cand[i + w]) == want:
			out[i + w] = 1
			stack.append(i + w)
	return out


## Non-sky blobs that touch no image edge are sky (a bird, a dark cloud).
static func _fill_islands(sky: PackedByteArray, w: int, h: int) -> void:
	var seeds := PackedInt32Array()
	for x in w:
		seeds.append(x)
		seeds.append((h - 1) * w + x)
	for y in h:
		seeds.append(y * w)
		seeds.append(y * w + w - 1)
	var grounded := _flood(sky, w, h, seeds, 0)
	for i in w * h:
		if sky[i] == 0 and grounded[i] == 0:
			sky[i] = 1
