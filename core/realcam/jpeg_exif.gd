class_name JpegExif
extends RefCounted

## A small, defensive EXIF reader for photos of a real camera (F-052, plan
## slice 1). Pure: bytes in, Dictionary out, never an engine error.
##
## Walks SOI -> APP1 "Exif\0\0" -> TIFF (II or MM) -> IFD0 (orientation,
## DateTime, make, model) -> ExifIFD via 0x8769 (DateTimeOriginal,
## OffsetTimeOriginal, SubSecTimeOriginal, FocalLength, FocalLengthIn35mm,
## pixel dimensions). Every offset is bounds-checked against the APP1
## segment, an IFD reads at most MAX_ENTRIES entries, the marker walk is
## bounded, and an IFD reached twice (a loop) is an error. Any error leaves
## ok = false (whatever was read before it is still in the dict).

const MAX_ENTRIES := 64
const MAX_SEGMENTS := 64
const MAX_ASCII := 256

const TAG_MAKE := 0x010F
const TAG_MODEL := 0x0110
const TAG_ORIENTATION := 0x0112
const TAG_DATETIME := 0x0132
const TAG_EXIF_IFD := 0x8769
const TAG_DATETIME_ORIGINAL := 0x9003
const TAG_OFFSET_TIME_ORIGINAL := 0x9011
const TAG_SUBSEC_ORIGINAL := 0x9291
const TAG_FOCAL_LENGTH := 0x920A
const TAG_PIXEL_X := 0xA002
const TAG_PIXEL_Y := 0xA003
const TAG_FOCAL_35MM := 0xA405

## The 35 mm film diagonal in mm (sqrt(36^2 + 24^2)).
const DIAG_35MM := 43.267

# Reader state for one read() call.
var _b: PackedByteArray
var _lo: int = 0       # TIFF start in `_b`
var _hi: int = 0       # end of the readable segment
var _le: bool = true
var _err: bool = false
var _seen: Dictionary = {}
var _out: Dictionary = {}


static func _blank() -> Dictionary:
	return {
		"ok": false, "datetime_original": "", "offset_time_original": "", "subsec": "",
		"orientation": 0, "focal_mm": 0.0, "focal_35mm": 0, "width": 0, "height": 0,
		"make": "", "model": "", "datetime": "",
	}


## Focal length in pixels from a 35 mm-equivalent focal length:
## f35 * sqrt(w^2 + h^2) / 43.267. 0 for unusable input.
static func f_px_guess(focal_35mm: float, w_px: float, h_px: float) -> float:
	if focal_35mm <= 0.0 or w_px <= 0.0 or h_px <= 0.0:
		return 0.0
	return focal_35mm * sqrt(w_px * w_px + h_px * h_px) / DIAG_35MM


static func read(bytes: PackedByteArray) -> Dictionary:
	var r := JpegExif.new()
	return r._read(bytes)


func _read(bytes: PackedByteArray) -> Dictionary:
	_out = _blank()
	_b = bytes
	var n := bytes.size()
	if n < 4 or bytes[0] != 0xFF or bytes[1] != 0xD8:
		return _out
	var pos := 2
	for _i in MAX_SEGMENTS:
		if pos + 4 > n or bytes[pos] != 0xFF:
			return _out
		var marker := int(bytes[pos + 1])
		if marker == 0xFF:
			pos += 1
			continue
		if marker == 0x01 or (marker >= 0xD0 and marker <= 0xD8):
			pos += 2
			continue
		if marker == 0xDA or marker == 0xD9:
			return _out
		var seg_len := (int(bytes[pos + 2]) << 8) | int(bytes[pos + 3])
		if seg_len < 2 or pos + 2 + seg_len > n:
			return _out
		if marker == 0xE1 and seg_len >= 8 and _is_exif_header(pos + 4):
			_lo = pos + 10
			_hi = pos + 2 + seg_len
			_parse_tiff()
			_out["ok"] = not _err and _out["ok"]
			return _out
		pos += 2 + seg_len
	return _out


func _is_exif_header(p: int) -> bool:
	return _b[p] == 0x45 and _b[p + 1] == 0x78 and _b[p + 2] == 0x69 and _b[p + 3] == 0x66 \
		and _b[p + 4] == 0 and _b[p + 5] == 0


func _parse_tiff() -> void:
	if _hi - _lo < 8:
		return
	if _b[_lo] == 0x49 and _b[_lo + 1] == 0x49:
		_le = true
	elif _b[_lo] == 0x4D and _b[_lo + 1] == 0x4D:
		_le = false
	else:
		return
	if _u16(_lo + 2) != 42:
		return
	var ifd0 := _u32(_lo + 4)
	if ifd0 < 8:
		_err = true
		return
	_out["ok"] = true
	_parse_ifd(ifd0, true)


## `off` is relative to the TIFF start.
func _parse_ifd(off: int, is_ifd0: bool) -> void:
	if _err:
		return
	if off < 8:
		_err = true            # inside the TIFF header, or out of range (-1)
		return
	if _seen.has(off):
		_err = true            # an IFD that points back at one already read
		return
	_seen[off] = true
	var base := _lo + off
	var count := _u16(base)
	if count < 0:
		_err = true
		return
	count = mini(count, MAX_ENTRIES)
	if base + 2 + count * 12 > _hi:
		_err = true
		return
	var exif_off := -1
	for i in count:
		var e := base + 2 + i * 12
		var tag := _u16(e)
		var typ := _u16(e + 2)
		var cnt := _u32(e + 4)
		if tag < 0 or typ < 0 or cnt < 0:
			_err = true
			return
		if is_ifd0:
			match tag:
				TAG_ORIENTATION:
					_out["orientation"] = maxi(_int_value(e, typ, cnt), 0)
				TAG_MAKE:
					_out["make"] = _ascii_value(e, typ, cnt)
				TAG_MODEL:
					_out["model"] = _ascii_value(e, typ, cnt)
				TAG_DATETIME:
					_out["datetime"] = _ascii_value(e, typ, cnt)
				TAG_EXIF_IFD:
					exif_off = _int_value(e, typ, cnt)
		else:
			match tag:
				TAG_DATETIME_ORIGINAL:
					_out["datetime_original"] = _ascii_value(e, typ, cnt)
				TAG_OFFSET_TIME_ORIGINAL:
					_out["offset_time_original"] = _ascii_value(e, typ, cnt)
				TAG_SUBSEC_ORIGINAL:
					_out["subsec"] = _ascii_value(e, typ, cnt)
				TAG_FOCAL_LENGTH:
					_out["focal_mm"] = _rational_value(e, typ, cnt)
				TAG_FOCAL_35MM:
					_out["focal_35mm"] = maxi(_int_value(e, typ, cnt), 0)
				TAG_PIXEL_X:
					_out["width"] = maxi(_int_value(e, typ, cnt), 0)
				TAG_PIXEL_Y:
					_out["height"] = maxi(_int_value(e, typ, cnt), 0)
		if _err:
			return
	if is_ifd0 and exif_off >= 0 and not _err:
		_parse_ifd(exif_off, false)


# -- Bounds-checked readers (-1 = out of range; callers treat it as an error) ----------

func _u16(p: int) -> int:
	if p < _lo or p + 2 > _hi:
		return -1
	if _le:
		return int(_b[p]) | (int(_b[p + 1]) << 8)
	return (int(_b[p]) << 8) | int(_b[p + 1])


func _u32(p: int) -> int:
	if p < _lo or p + 4 > _hi:
		return -1
	if _le:
		return int(_b[p]) | (int(_b[p + 1]) << 8) | (int(_b[p + 2]) << 16) | (int(_b[p + 3]) << 24)
	return (int(_b[p]) << 24) | (int(_b[p + 1]) << 16) | (int(_b[p + 2]) << 8) | int(_b[p + 3])


static func _type_size(typ: int) -> int:
	match typ:
		1, 2, 6, 7:
			return 1
		3, 8:
			return 2
		4, 9, 11:
			return 4
		5, 10, 12:
			return 8
	return 0


## Where an entry's value bytes start (absolute index), or -1 (and _err) when
## they would leave the segment. `e` is the entry's own position.
func _value_pos(e: int, typ: int, cnt: int) -> int:
	var unit := _type_size(typ)
	if unit == 0 or cnt <= 0 or cnt > 0x100000:
		_err = true
		return -1
	var total := unit * cnt
	if total <= 4:
		return e + 8
	var off := _u32(e + 8)
	if off < 0 or _lo + off + total > _hi:
		_err = true
		return -1
	return _lo + off


## First integer of a BYTE / SHORT / LONG entry; -1 (with _err) on trouble.
func _int_value(e: int, typ: int, cnt: int) -> int:
	if typ != 1 and typ != 3 and typ != 4:
		_err = true
		return -1
	var p := _value_pos(e, typ, cnt)
	if p < 0:
		return -1
	if typ == 1:
		return int(_b[p])
	if typ == 3:
		return _u16(p)
	return _u32(p)


func _ascii_value(e: int, typ: int, cnt: int) -> String:
	if typ != 2:
		_err = true
		return ""
	var p := _value_pos(e, typ, cnt)
	if p < 0:
		return ""
	var take := mini(cnt, MAX_ASCII)
	var s := ""
	for i in take:
		var c := int(_b[p + i])
		if c == 0:
			break
		s += char(c)
	return s.strip_edges()


func _rational_value(e: int, typ: int, cnt: int) -> float:
	if typ != 5:
		_err = true
		return 0.0
	var p := _value_pos(e, typ, cnt)
	if p < 0:
		return 0.0
	var num := _u32(p)
	var den := _u32(p + 4)
	if num < 0 or den <= 0:
		return 0.0
	return float(num) / float(den)
