class_name RealCamFrameCache
extends RefCounted

## Frames of a real camera's VIDEO, one PNG each, found by ffmpeg (F-052, plan
## slice 3). IMPURE (processes, worker threads, disk), so the selftest never
## constructs it: it only calls the static `prune_plan`, which is pure.
##
## WHERE   user://realcam_cache/<sig>/f_<n>.png  (sig = the record's file_sig)
## HOW     ffmpeg -ss t -i <video> -frames:v 1, started with OS.create_process
##         (never waited for on the main thread) into f_<n>.tmp.png, renamed to
##         f_<n>.png when OS.is_process_running(pid) turns false. At most
##         MAX_PROCS processes at once. A fast input seek is frame-accurate on
##         H.264 in current ffmpeg; realcam_workspace_check pins it.
## TOOLS   ffmpeg = ClimelapseVideoEncoder.find_ffmpeg(); ffprobe is a sibling
##         of it, then PATH. find_ffmpeg runs `where` through OS.execute, so the
##         lookup (and every probe) happens on a WorkerThreadPool task; the
##         main thread only starts / polls processes.
## DECODE  Image.load_from_file runs on a worker too; poll() hands the images back.
## BOUND   LRU by access time over MAX_FRAMES frames and MAX_BYTES bytes, kept in
##         an index (user://realcam_cache/index.json), pruned when it is first
##         read and after inserts. prune_plan decides what goes (pure).
## CLOSE   cancel_all() kills the processes, deletes their half-written files and
##         waits for the short worker tasks.
## PNG FOLDER (a TEST SEAM, F-052 slice 5, realcam_sky_check): when the "video" path is a
##         DIRECTORY (a real video is always a file), its frames are the folder's
##         f_<n>.png files, numbered from 0, and no ffmpeg or ffprobe is involved: the
##         probe counts the files and reads the first one's size on the worker, and a
##         frame is just decoded from its file on the worker like a cached one. The
##         user's folder is never written, deleted or indexed (a damaged file there is
##         reported as an unreadable frame, nothing more). A normal video path (a file)
##         goes through ffmpeg exactly as before; is_png_folder is the one switch.
##
## Drive it from a node's _process: poll() every frame.

signal probe_finished(result: Dictionary)

const MAX_FRAMES := 400
const MAX_BYTES := 600 * 1024 * 1024
const MAX_PROCS := 2
const MAX_DECODES := 2
const ROOT := "user://realcam_cache"
const INDEX_PATH := "user://realcam_cache/index.json"
## Frames kept decoded in memory (a scrub back and forth costs nothing).
const MEM_FRAMES := 8
## Neighbours worth fetching while the player scrubs.
const PREFETCH_STEPS: Array = [1, -1, 10, -10]
const MAX_QUEUED_PREFETCH := 8

var _ffmpeg := ""
var _ffprobe := ""
var _tools_task := -1
var _tools_box: Dictionary = {}
var _tools_ready := false

var _probe_path := ""
var _probe_pending := false
var _probe_task := -1
var _probe_box: Dictionary = {}
var _probe_result: Dictionary = {}

var _ticket := 0
var _cur_sig := ""
var _jobs: Array = []        # {ticket, n, sig, path, fps, prio, kind, seq}
var _running: Array = []     # {job, pid, tmp, final}
var _decoding: Array = []    # {job, task, box}
var _results: Array = []
var _mem: Dictionary = {}
var _mem_order: Array = []
var _index: Dictionary = {}  # abs-less user:// path -> {bytes, atime}
var _index_loaded := false
var _inserts := 0
var _seq := 0
var _shut := false


# -- Pure: what the LRU throws away ------------------------------------------------------

## `entries`: [{path, bytes, atime}]. Returns the paths to delete, oldest access first,
## until at most `max_n` entries and `max_bytes` bytes remain. Ties on atime go by path so
## the answer never depends on the order the entries came in.
static func prune_plan(entries: Array, max_n: int, max_bytes: int) -> Array:
	var sorted: Array = entries.duplicate()
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ta := float(a.get("atime", 0.0))
		var tb := float(b.get("atime", 0.0))
		if ta != tb:
			return ta < tb
		return str(a.get("path", "")) < str(b.get("path", "")))
	var count := sorted.size()
	var total := 0
	for e in sorted:
		total += int((e as Dictionary).get("bytes", 0))
	var out: Array = []
	for e in sorted:
		if count <= max_n and total <= max_bytes:
			break
		out.append(str((e as Dictionary).get("path", "")))
		count -= 1
		total -= int((e as Dictionary).get("bytes", 0))
	return out


# -- Files -----------------------------------------------------------------------------------

static func frame_path(sig: String, n: int) -> String:
	return "%s/%s/f_%d.png" % [ROOT, sig.validate_filename(), n]


## True for a DIRECTORY path: the PNG-folder seam (see the header). A file, a missing path
## and "" are false, so every normal video goes through ffmpeg.
static func is_png_folder(path: String) -> bool:
	if path.is_empty():
		return false
	return DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path))


## {count, w, h}: how many f_<n>.png the folder holds (highest n + 1) and the size of
## f_0.png (or the lowest-numbered one). WORKER-safe (reads files only).
static func folder_info(path: String) -> Dictionary:
	var dir := DirAccess.open(ProjectSettings.globalize_path(path))
	if dir == null:
		return {"count": 0, "w": 0, "h": 0}
	var top := -1
	var low := -1
	for f in dir.get_files():
		if not (f.begins_with("f_") and f.ends_with(".png")):
			continue
		var s := f.trim_prefix("f_").trim_suffix(".png")
		if not s.is_valid_int():
			continue
		var n := int(s)
		top = maxi(top, n)
		low = n if low < 0 else mini(low, n)
	if top < 0:
		return {"count": 0, "w": 0, "h": 0}
	var img := Image.load_from_file(ProjectSettings.globalize_path(path).path_join("f_%d.png" % low))
	if img == null or img.is_empty():
		return {"count": 0, "w": 0, "h": 0}
	return {"count": top + 1, "w": img.get_width(), "h": img.get_height()}


## The signature of a PNG folder: sha1 of its file names and sizes (stands in for
## file_signature, which reads a file). {size: file count, sig}.
static func folder_signature(path: String) -> Dictionary:
	var dir := DirAccess.open(ProjectSettings.globalize_path(path))
	if dir == null:
		return {"size": 0, "sig": ""}
	var names := Array(dir.get_files())
	names.sort()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA1)
	var n := 0
	for f in names:
		if str(f).begins_with("f_") and str(f).ends_with(".png"):
			var fa := FileAccess.open(ProjectSettings.globalize_path(path).path_join(str(f)), FileAccess.READ)
			var bytes := fa.get_length() if fa != null else 0
			ctx.update(("%s:%d;" % [f, bytes]).to_utf8_buffer())
			n += 1
	return {"size": n, "sig": ctx.finish().hex_encode()}


## {size, sig}: the file's byte size and the sha1 of its first 64 KB (what a record keeps instead of a path).
static func file_signature(path: String) -> Dictionary:
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return {"size": 0, "sig": ""}
	var size := fa.get_length()
	var head := fa.get_buffer(mini(size, 65536))
	fa.close()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA1)
	ctx.update(head)
	return {"size": size, "sig": ctx.finish().hex_encode()}


# -- Tools and the probe ---------------------------------------------------------------------

func _ensure_tools() -> void:
	if _tools_ready or _tools_task >= 0 or _shut:
		return
	_tools_task = WorkerThreadPool.add_task(_tools_worker, false, "realcam tools")


## WORKER THREAD: OS.execute is allowed here (and only here).
func _tools_worker() -> void:
	var ff := ClimelapseVideoEncoder.find_ffmpeg()
	var fp := ""
	if not ff.is_empty():
		var exe := "ffprobe.exe" if OS.get_name() == "Windows" else "ffprobe"
		var sib := ff.get_base_dir().path_join(exe)
		if FileAccess.file_exists(sib):
			fp = sib
	if fp.is_empty():
		var out: Array = []
		var err := OS.execute("where" if OS.get_name() == "Windows" else "which", ["ffprobe"], out, true, false)
		if err == 0 and not out.is_empty():
			var line := str(out[0]).split("\n")[0].strip_edges()
			if not line.is_empty() and FileAccess.file_exists(line):
				fp = line.replace("\\", "/")
	_tools_box = {"ffmpeg": ff, "ffprobe": fp}


func has_ffmpeg() -> bool:
	return _tools_ready and not _ffmpeg.is_empty()


func tools_ready() -> bool:
	return _tools_ready


## Read `path`'s size, frame rate, frame count and creation time. The answer comes
## through `probe_finished` (from poll()); the tools are looked for first.
func probe(path: String) -> void:
	if _shut:
		return
	_probe_path = path
	_probe_pending = true
	_probe_result = {}
	_ensure_tools()
	_load_index()


func probe_result() -> Dictionary:
	return _probe_result


## WORKER THREAD.
func _probe_worker(path: String, ffprobe: String, ffmpeg: String) -> void:
	var parsed := {}
	if is_png_folder(path):
		# The test seam: no ffprobe, the folder itself is the answer (fps 1, no creation time:
		# the check sets the interval and the start on its record).
		var info := folder_info(path)
		_probe_box = {"ok": int(info["count"]) > 0, "w": int(info["w"]), "h": int(info["h"]), "fps": 1.0,
			"frame_count": int(info["count"]), "duration_s": float(info["count"]), "creation_time_unix": NAN}
		return
	if not ffprobe.is_empty():
		var out: Array = []
		var err := OS.execute(ffprobe, ["-v", "error", "-print_format", "json", "-show_format", "-show_streams", path], out, false, false)
		if err == 0:
			parsed = RealCamVideoProbe.parse_ffprobe_json("\n".join(PackedStringArray(out)))
	if (parsed.is_empty() or not bool(parsed.get("ok", false))) and not ffmpeg.is_empty():
		var out2: Array = []
		OS.execute(ffmpeg, ["-hide_banner", "-i", path], out2, true, false)
		parsed = RealCamVideoProbe.parse_ffmpeg_banner("\n".join(PackedStringArray(out2)))
	if parsed.is_empty():
		parsed = RealCamVideoProbe.parse_ffmpeg_banner("")
	_probe_box = parsed


# -- Requests --------------------------------------------------------------------------------------

## Ask for frame `n` of the video at `path` (its record signature `sig`, frame rate
## `fps`). Returns a ticket; the picture arrives in poll() as {ticket, n, sig, image}.
## `prio` 0 is the frame on screen; 1+ are look-aheads (dropped when something nearer is wanted).
func request(path: String, sig: String, n: int, fps: float, prio: int = 0) -> int:
	if _shut or sig.is_empty() or n < 0:
		return 0
	_cur_sig = sig
	_ensure_tools()
	_load_index()
	for j in _jobs:
		if int((j as Dictionary)["n"]) == n and str((j as Dictionary)["sig"]) == sig:
			(j as Dictionary)["prio"] = mini(int((j as Dictionary)["prio"]), prio)
			return int((j as Dictionary)["ticket"])
	for r in _running:
		var rj: Dictionary = (r as Dictionary)["job"]
		if int(rj["n"]) == n and str(rj["sig"]) == sig:
			return int(rj["ticket"])
	for d in _decoding:
		var dj: Dictionary = (d as Dictionary)["job"]
		if int(dj["n"]) == n and str(dj["sig"]) == sig:
			return int(dj["ticket"])
	if prio == 0:
		# What is wanted now comes before every look-ahead; the old ones are asked again.
		_jobs = _jobs.filter(func(j: Dictionary) -> bool: return int(j["prio"]) == 0)
	_ticket += 1
	_seq += 1
	var kind := "decode" if FileAccess.file_exists(frame_path(sig, n)) else "extract"
	if is_png_folder(path):
		kind = "folder"  # the test seam: decode the folder's own f_<n>.png, no ffmpeg
	_jobs.append({"ticket": _ticket, "n": n, "sig": sig, "path": path, "fps": maxf(fps, 0.001),
		"prio": prio, "kind": kind, "seq": _seq})
	return _ticket


## Look-ahead for a scrub: n+-1 and n+-10 inside [0, frame_count).
func prefetch(path: String, sig: String, n: int, fps: float, frame_count: int) -> void:
	var queued := 0
	for j in _jobs:
		if int((j as Dictionary)["prio"]) > 0:
			queued += 1
	for i in PREFETCH_STEPS.size():
		var m: int = n + int(PREFETCH_STEPS[i])
		if m < 0 or m >= frame_count or queued >= MAX_QUEUED_PREFETCH:
			continue
		if _mem.has(_mem_key(sig, m)):
			continue
		request(path, sig, m, fps, 1 + i)
		queued += 1


## Frame `n` of the last requested video, when it is on disk: from memory, else read now
## (a PNG of one frame: well under a frame of the UI). null when it is not there.
func cached(n: int) -> Image:
	return cached_of(_cur_sig, n)


func cached_of(sig: String, n: int) -> Image:
	if sig.is_empty():
		return null
	var key := _mem_key(sig, n)
	if _mem.has(key):
		_touch_mem(key)
		return _mem[key] as Image
	var path := frame_path(sig, n)
	if not FileAccess.file_exists(path):
		return null
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	if img == null or img.is_empty():
		return null
	_remember(key, img)
	_touch_index(path)
	return img


func has_frame(sig: String, n: int) -> bool:
	return _mem.has(_mem_key(sig, n)) or FileAccess.file_exists(frame_path(sig, n))


## Processes running and jobs waiting (for the check: never more than MAX_PROCS running).
func busy() -> Dictionary:
	return {"running": _running.size(), "queued": _jobs.size(), "decoding": _decoding.size()}


func _mem_key(sig: String, n: int) -> String:
	return "%s:%d" % [sig, n]


func _touch_mem(key: String) -> void:
	_mem_order.erase(key)
	_mem_order.append(key)


func _remember(key: String, img: Image) -> void:
	_mem[key] = img
	_touch_mem(key)
	while _mem_order.size() > MEM_FRAMES:
		_mem.erase(_mem_order[0])
		_mem_order.remove_at(0)


# -- The per-frame pump ----------------------------------------------------------------------

## Call every frame. Returns the frames that arrived: [{ticket, n, sig, image}] (image is
## null when ffmpeg could not make that frame).
func poll() -> Array:
	if _shut:
		return []
	_poll_tools()
	_poll_probe()
	_poll_running()
	_start_jobs()
	_poll_decodes()
	if _inserts >= 8:
		_inserts = 0
		_prune()
	var out := _results
	_results = []
	return out


func _poll_tools() -> void:
	if _tools_task >= 0 and WorkerThreadPool.is_task_completed(_tools_task):
		WorkerThreadPool.wait_for_task_completion(_tools_task)
		_tools_task = -1
		_ffmpeg = str(_tools_box.get("ffmpeg", ""))
		_ffprobe = str(_tools_box.get("ffprobe", ""))
		_tools_ready = true


func _poll_probe() -> void:
	if _probe_task >= 0:
		if WorkerThreadPool.is_task_completed(_probe_task):
			WorkerThreadPool.wait_for_task_completion(_probe_task)
			_probe_task = -1
			_probe_result = _probe_box
			_probe_box = {}
			probe_finished.emit(_probe_result)
		return
	if _probe_pending and (_tools_ready or is_png_folder(_probe_path)):
		_probe_pending = false
		_probe_task = WorkerThreadPool.add_task(_probe_worker.bind(_probe_path, _ffprobe, _ffmpeg), false, "realcam probe")


func _poll_running() -> void:
	var still: Array = []
	for r in _running:
		var rd: Dictionary = r
		if OS.is_process_running(int(rd["pid"])):
			still.append(rd)
			continue
		var job: Dictionary = rd["job"]
		var tmp := str(rd["tmp"])
		var final := str(rd["final"])
		if FileAccess.file_exists(tmp):
			if FileAccess.file_exists(final):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(final))
			DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(final))
		if FileAccess.file_exists(final):
			_register(final)
			_inserts += 1
			job["kind"] = "decode"
			_jobs.push_front(job)
		else:
			_results.append({"ticket": int(job["ticket"]), "n": int(job["n"]), "sig": str(job["sig"]), "image": null})
	_running = still


func _start_jobs() -> void:
	if _jobs.is_empty():
		return
	# Lowest priority number first, then the order asked.
	_jobs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["prio"]) != int(b["prio"]):
			return int(a["prio"]) < int(b["prio"])
		return int(a["seq"]) < int(b["seq"]))
	var rest: Array = []
	for j in _jobs:
		var job: Dictionary = j
		if str(job["kind"]) == "decode" or str(job["kind"]) == "folder":
			if _decoding.size() >= MAX_DECODES:
				rest.append(job)
				continue
			_start_decode(job)
		else:
			if not _tools_ready:
				rest.append(job)
				continue
			if _ffmpeg.is_empty():
				_results.append({"ticket": int(job["ticket"]), "n": int(job["n"]), "sig": str(job["sig"]), "image": null})
				continue
			if _running.size() >= MAX_PROCS:
				rest.append(job)
				continue
			if not _start_extract(job):
				_results.append({"ticket": int(job["ticket"]), "n": int(job["n"]), "sig": str(job["sig"]), "image": null})
	_jobs = rest


func _start_extract(job: Dictionary) -> bool:
	var final := frame_path(str(job["sig"]), int(job["n"]))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(final.get_base_dir()))
	var tmp := final.get_basename() + ".tmp.png"
	if FileAccess.file_exists(tmp):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
	var t := float(int(job["n"])) / float(job["fps"])
	var args := PackedStringArray(["-v", "error", "-ss", "%.4f" % t, "-i", str(job["path"]),
		"-frames:v", "1", "-y", ProjectSettings.globalize_path(tmp)])
	var pid := OS.create_process(_ffmpeg, args)
	if pid <= 0:
		return false
	_running.append({"job": job, "pid": pid, "tmp": tmp, "final": final})
	return true


func _start_decode(job: Dictionary) -> void:
	var path := frame_path(str(job["sig"]), int(job["n"]))
	if str(job["kind"]) == "folder":
		path = str(job["path"]).path_join("f_%d.png" % int(job["n"]))
	var box := {"image": null}
	var abs_path := ProjectSettings.globalize_path(path)
	var tid := WorkerThreadPool.add_task(_decode_worker.bind(abs_path, box), false, "realcam decode")
	_decoding.append({"job": job, "task": tid, "box": box})


## WORKER THREAD.
func _decode_worker(abs_path: String, box: Dictionary) -> void:
	box["image"] = Image.load_from_file(abs_path)


func _poll_decodes() -> void:
	var still: Array = []
	for d in _decoding:
		var dd: Dictionary = d
		if not WorkerThreadPool.is_task_completed(int(dd["task"])):
			still.append(dd)
			continue
		WorkerThreadPool.wait_for_task_completion(int(dd["task"]))
		var job: Dictionary = dd["job"]
		var img: Image = (dd["box"] as Dictionary)["image"] as Image
		var path := frame_path(str(job["sig"]), int(job["n"]))
		var from_folder := str(job["kind"]) == "folder"
		if img == null or img.is_empty():
			if not from_folder:
				# A damaged file (a killed ffmpeg): forget it, so the next ask extracts again.
				DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
				_index.erase(path)
			_results.append({"ticket": int(job["ticket"]), "n": int(job["n"]), "sig": str(job["sig"]), "image": null})
			continue
		_remember(_mem_key(str(job["sig"]), int(job["n"])), img)
		if not from_folder:
			_touch_index(path)
		_results.append({"ticket": int(job["ticket"]), "n": int(job["n"]), "sig": str(job["sig"]), "image": img})
	_decoding = still


# -- The index and the bound ---------------------------------------------------------------

func _register(path: String) -> void:
	var fa := FileAccess.open(path, FileAccess.READ)
	var bytes := fa.get_length() if fa != null else 0
	if fa != null:
		fa.close()
	_index[path] = {"bytes": bytes, "atime": Time.get_unix_time_from_system()}


func _touch_index(path: String) -> void:
	if _index.has(path):
		(_index[path] as Dictionary)["atime"] = Time.get_unix_time_from_system()
	elif FileAccess.file_exists(path):
		_register(path)


## Read the index once, reconcile it with what is on disk and prune ("pruned on open").
func _load_index() -> void:
	if _index_loaded:
		return
	_index_loaded = true
	if FileAccess.file_exists(INDEX_PATH):
		var json := JSON.new()
		if json.parse(FileAccess.get_file_as_string(INDEX_PATH)) == OK and json.data is Dictionary:
			for k in (json.data as Dictionary).keys():
				var v: Variant = (json.data as Dictionary)[k]
				if v is Dictionary and FileAccess.file_exists(str(k)):
					_index[str(k)] = {"bytes": int((v as Dictionary).get("bytes", 0)), "atime": float((v as Dictionary).get("atime", 0.0))}
	var root := DirAccess.open(ROOT)
	if root != null:
		for sub in root.get_directories():
			var dir := DirAccess.open("%s/%s" % [ROOT, sub])
			if dir == null:
				continue
			for f in dir.get_files():
				if not f.begins_with("f_") or not f.ends_with(".png"):
					continue
				var p := "%s/%s/%s" % [ROOT, sub, f]
				if f.ends_with(".tmp.png"):
					DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
				elif not _index.has(p):
					_index[p] = {"bytes": 0, "atime": float(FileAccess.get_modified_time(p))}
					_register(p)
					(_index[p] as Dictionary)["atime"] = float(FileAccess.get_modified_time(p))
	_prune()


func _prune() -> void:
	var entries: Array = []
	for k in _index.keys():
		entries.append({"path": str(k), "bytes": int((_index[k] as Dictionary)["bytes"]), "atime": float((_index[k] as Dictionary)["atime"])})
	for victim in prune_plan(entries, MAX_FRAMES, MAX_BYTES):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(str(victim)))
		_index.erase(victim)
		_mem.erase(_key_of_path(str(victim)))
	_save_index()


func _key_of_path(path: String) -> String:
	var n := path.get_file().get_basename().trim_prefix("f_")
	return "%s:%s" % [path.get_base_dir().get_file(), n]


func _save_index() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ROOT))
	var fa := FileAccess.open(INDEX_PATH, FileAccess.WRITE)
	if fa != null:
		fa.store_string(JSON.stringify(_index))
		fa.close()


# -- Close ------------------------------------------------------------------------------------------

## Kill what is running, delete the half-written files, forget what is queued and wait
## for the short worker tasks. Idempotent.
func cancel_all() -> void:
	for r in _running:
		var rd: Dictionary = r
		OS.kill(int(rd["pid"]))
		var tmp := str(rd["tmp"])
		if FileAccess.file_exists(tmp):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
	_running.clear()
	_jobs.clear()
	_results.clear()
	for d in _decoding:
		WorkerThreadPool.wait_for_task_completion(int((d as Dictionary)["task"]))
	_decoding.clear()
	if _probe_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_probe_task)
		_probe_task = -1
	if _tools_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_tools_task)
		_tools_task = -1
		_tools_ready = false
	_probe_pending = false
	if _index_loaded:
		_save_index()


## cancel_all, and nothing more is accepted.
func shutdown() -> void:
	cancel_all()
	_shut = true
	_mem.clear()
	_mem_order.clear()
