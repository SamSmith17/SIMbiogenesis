class_name WorldCheckpoints
extends RefCounted

## Checkpoints (F-041 P5): whole-world copies taken at milestones, so a run
## that goes wrong can be started again from a good moment. Not live time
## travel: a checkpoint is an ordinary dir world, hidden from the world list.
##
## A checkpoint world's world.json carries `checkpoint_of` (the parent world)
## and `checkpoint` {key, kind, label, at_abs_h}. The parent keeps the list in
## its own folder, `checkpoints.json` = {"v": 1, "entries": [{id, key, kind,
## label, at_abs_h, created_unix, bytes}]} oldest first. The list is not a
## WorldPaths kind on purpose: copying a world (duplicate_world, an asset
## pack) never carries checkpoints with it.
##
## Taking one in game: the caller saves the running world (WorldSession.flush
## then save_snapshot_now, on two frames), begin_copy() plans the files,
## CopyJob.start_async() copies them on a thread of its own (creating
## files is slow on Windows while the virus scanner looks at each one, ~10 ms
## a step on the main thread even in 1 MB pieces), poll() says when it is
## done, and finish() writes the record and the parent's list and prunes.
## step() copies on the calling thread (tests); take_now() does it all at once.
##
## prune() moves the oldest checkpoints past KEEP to the world trash, never
## deletes. go_back() copies a checkpoint into a FRESH run world (the
## checkpoint itself stays untouched), hands it the checkpoints up to that
## moment, and trashes the abandoned run with its later checkpoints.
##
## Static, every function takes the worlds root (the selftest runs on TEMP).

const LIST_FILE := "checkpoints.json"
const KEEP := 12
## A milestone counts only if the clock crossed it at most this long ago: a
## jump far past it would copy a world that is no longer at that moment.
const MAX_LATE_H := 0.5
## Files up to this size are copied whole in one step; bigger ones in chunks.
const CHUNK := 1024 * 1024
## A file that changed while it was being copied is copied again, at most this
## many times.
const MAX_RETRIES := 3


# --- the parent's list ---------------------------------------------------------------

static func list_path(parent_id: String, root: String = WorldPaths.WORLDS_DIR) -> String:
	return "%s/%s" % [WorldStore.world_dir(parent_id, root), LIST_FILE]


## The parent's checkpoints, oldest first. Entries whose world is gone (trashed
## by hand) are left out.
static func list(parent_id: String, root: String = WorldPaths.WORLDS_DIR) -> Array:
	var out: Array = []
	if parent_id.is_empty():
		return out
	var d := WorldStore._read_json(list_path(parent_id, root))
	for e in d.get("entries", []):
		if e is Dictionary and not WorldStore.get_world(str((e as Dictionary).get("id", "")), root).is_empty():
			out.append(e)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ca := float(a.get("created_unix", 0.0))
		var cb := float(b.get("created_unix", 0.0))
		if ca != cb:
			return ca < cb
		return float(a.get("at_abs_h", 0.0)) < float(b.get("at_abs_h", 0.0)))
	return out


static func _write_list(parent_id: String, entries: Array, root: String) -> bool:
	return WorldStore._write_json(list_path(parent_id, root), {"v": 1, "entries": entries})


## Keys already taken (a milestone is copied once).
static func taken_keys(parent_id: String, root: String = WorldPaths.WORLDS_DIR) -> Dictionary:
	var out := {}
	for e in list(parent_id, root):
		out[str((e as Dictionary).get("key", ""))] = true
	return out


static func total_bytes(parent_id: String, root: String = WorldPaths.WORLDS_DIR) -> int:
	var n := 0
	for e in list(parent_id, root):
		n += int((e as Dictionary).get("bytes", 0))
	return n


# --- when -----------------------------------------------------------------------------

## The milestones ({key, kind, label, at_h}) the clock crossed FORWARD from
## prev_h to now_h, at most max_late ago, not in `taken`. A step back, or a
## jump far past a milestone, takes nothing.
static func due(milestones: Array, prev_h: float, now_h: float, taken: Dictionary = {},
		max_late: float = MAX_LATE_H) -> Array:
	var out: Array = []
	if not (now_h > prev_h):
		return out
	for m in milestones:
		var md: Dictionary = m
		var at := float(md.get("at_h", NAN))
		if is_nan(at) or taken.has(str(md.get("key", ""))):
			continue
		if at > prev_h and at <= now_h and now_h - at <= max_late:
			out.append(md)
	return out


# --- taking one ---------------------------------------------------------------------------

## A planned copy: walk it with step() until it returns true, then finish().
class CopyJob extends RefCounted:
	var parent_id := ""
	var root := ""
	var record: Dictionary = {}
	var meta: Dictionary = {}
	var files: Array = []      # [[src, dst]]
	var index := 0
	var bytes := 0
	var _src: FileAccess = null
	var _dst: FileAccess = null
	var _mtime := 0
	var _tries := 0
	var failed := ""
	var _thread: Thread = null

	func is_done() -> bool:
		return index >= files.size()

	## Copy every file on a thread of its own. Only file I/O runs there. Not a
	## WorkerThreadPool task: a long copy there held up the engine's own frame
	## work (one frame took 1.8 s, the whole copy, on a 720 run).
	func start_async() -> void:
		if _thread == null:
			_thread = Thread.new()
			_thread.start(_run_all, Thread.PRIORITY_LOW)

	func _run_all() -> void:
		while not step(1000000000):
			pass

	## True once the copy has finished (then finish() may run).
	func poll() -> bool:
		if _thread == null:
			return is_done()
		if _thread.is_alive():
			return false
		_thread.wait_to_finish()
		_thread = null
		return true

	## Block until the copy is done (leaving the scene, quitting).
	func wait() -> void:
		if _thread != null:
			_thread.wait_to_finish()
			_thread = null

	## Copy until `budget_us` is spent. True once every file is copied.
	func step(budget_us: int = 4000) -> bool:
		var t0 := Time.get_ticks_usec()
		while index < files.size():
			if _copy_some():
				index += 1
			if Time.get_ticks_usec() - t0 >= budget_us:
				break
		return index >= files.size()

	## One piece of the current file; true when that file is done.
	func _copy_some() -> bool:
		var pair: Array = files[index]
		var src := str(pair[0])
		var dst := str(pair[1])
		if _src == null:
			if not FileAccess.file_exists(src):
				return true
			_mtime = FileAccess.get_modified_time(src)
			var probe := FileAccess.open(src, FileAccess.READ)
			var size := probe.get_length() if probe != null else 0
			probe = null
			DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dst.get_base_dir()))
			if size <= CHUNK:
				var data := FileAccess.get_file_as_bytes(src)
				var f := FileAccess.open(dst, FileAccess.WRITE)
				if f == null:
					failed = "cannot write %s" % dst
					return true
				f.store_buffer(data)
				f.close()
				bytes += data.size()
				return _verify(src)
			_src = FileAccess.open(src, FileAccess.READ)
			_dst = FileAccess.open(dst, FileAccess.WRITE)
			if _src == null or _dst == null:
				failed = "cannot copy %s" % src
				_src = null
				_dst = null
				return true
		var buf := _src.get_buffer(CHUNK)
		_dst.store_buffer(buf)
		bytes += buf.size()
		if _src.get_position() < _src.get_length():
			return false
		_src.close()
		_dst.close()
		_src = null
		_dst = null
		return _verify(src)

	## The world wrote the file while it was copied: copy it again.
	func _verify(src: String) -> bool:
		if FileAccess.get_modified_time(src) == _mtime or _tries >= WorldCheckpoints.MAX_RETRIES:
			_tries = 0
			return true
		_tries += 1
		return false


## Plan a checkpoint of `parent_id` (already saved by the caller): makes the
## checkpoint's record and lists the files. meta = {key, kind, label, at_abs_h}.
static func begin_copy(parent_id: String, meta: Dictionary, root: String = WorldPaths.WORLDS_DIR) -> CopyJob:
	var parent := WorldStore.get_world(parent_id, root)
	if parent.is_empty():
		return null
	var pname := WorldStore.display_name(parent)
	var rec := WorldStore.create(parent.get("map", {}), "%s · %s" % [pname, str(meta.get("label", ""))],
		WorldPaths.STORAGE_DIR, root)
	rec["checkpoint_of"] = parent_id
	rec["checkpoint"] = meta.duplicate(true)
	WorldStore.save_record(rec, root)
	var job := CopyJob.new()
	job.parent_id = parent_id
	job.root = root
	job.record = rec
	job.meta = meta.duplicate(true)
	var droot := WorldStore.world_dir(str(rec["id"]), root)
	var files := WorldStore.data_files(parent, root)
	for tag in files:
		job.files.append([str(files[tag]), WorldStore.dir_path_for_tag(str(tag), droot)])
	var sroot := WorldStore.world_dir(parent_id, root)
	for m in [WorldStore.SNAPSHOT_FILE, WorldStore.THUMB_FILE]:
		job.files.append(["%s/%s" % [sroot, m], "%s/%s" % [droot, m]])
	_tree_files("%s/assets" % sroot, "%s/assets" % droot, job.files)
	return job


static func _tree_files(src_dir: String, dst_dir: String, out: Array) -> void:
	var da := DirAccess.open(src_dir)
	if da == null:
		return
	for fn in da.get_files():
		out.append(["%s/%s" % [src_dir, fn], "%s/%s" % [dst_dir, fn]])
	for sub in da.get_directories():
		_tree_files("%s/%s" % [src_dir, sub], "%s/%s" % [dst_dir, sub], out)


## The copy is done: carry the parent's record fields, list it on the parent,
## prune. Returns the list entry ({} if the job failed: its world is trashed).
static func finish(job: CopyJob) -> Dictionary:
	if job == null:
		return {}
	var root := job.root
	var cid := str(job.record.get("id", ""))
	if not job.failed.is_empty():
		push_warning("WorldCheckpoints: %s" % job.failed)
		WorldStore.trash(cid, root)
		return {}
	var parent := WorldStore.get_world(job.parent_id, root)
	var rec := WorldStore.get_world(cid, root)
	for k in ["playtime_s", "game_time", "summary", "last_saved_unix", "sim_fidelity", "city_default", "first_arrival",
			"terrain_imagery", "ha_profile_id"]:
		if parent.has(k):
			rec[k] = parent[k]
	rec["checkpoint_of"] = job.parent_id
	rec["checkpoint"] = job.meta.duplicate(true)
	WorldStore.save_record(rec, root)
	var entry := {"id": cid, "key": str(job.meta.get("key", "")), "kind": str(job.meta.get("kind", "")),
		"label": str(job.meta.get("label", "")), "at_abs_h": float(job.meta.get("at_abs_h", 0.0)),
		"created_unix": Time.get_unix_time_from_system(), "bytes": job.bytes}
	var entries := list(job.parent_id, root)
	entries.append(entry)
	_write_list(job.parent_id, entries, root)
	prune(job.parent_id, KEEP, root)
	return entry


## begin_copy + every step + finish in one call.
static func take_now(parent_id: String, meta: Dictionary, root: String = WorldPaths.WORLDS_DIR) -> Dictionary:
	var job := begin_copy(parent_id, meta, root)
	if job == null:
		return {}
	while not job.step(1000000):
		pass
	return finish(job)


## Past `keep`, the oldest checkpoints go to the world trash (never deleted).
## Returns how many were trashed.
static func prune(parent_id: String, keep: int = KEEP, root: String = WorldPaths.WORLDS_DIR) -> int:
	var entries := list(parent_id, root)
	var n := 0
	while entries.size() > maxi(keep, 0):
		var e: Dictionary = entries.pop_front()
		if WorldStore.trash(str(e.get("id", "")), root):
			n += 1
	if n > 0:
		_write_list(parent_id, entries, root)
	return n


# --- going back --------------------------------------------------------------------------

## Copy checkpoint `cp_id` into a fresh run world named like its parent. The
## run inherits the parent's checkpoints up to and including this one (they
## now point at the run); the parent and its LATER checkpoints are trashed
## unless keep_parent. Returns the new run's record ({} if cp_id is not a
## checkpoint).
static func go_back_record(cp_id: String, root: String = WorldPaths.WORLDS_DIR, keep_parent: bool = false) -> Dictionary:
	var cp := WorldStore.get_world(cp_id, root)
	var parent_id := str(cp.get("checkpoint_of", ""))
	if cp.is_empty() or parent_id.is_empty():
		return {}
	var parent := WorldStore.get_world(parent_id, root)
	var name := WorldStore.display_name(parent) if not parent.is_empty() else str(cp.get("name", ""))
	var run := WorldStore.duplicate_world(cp_id, name, root)
	if run.is_empty():
		return {}
	var rid := str(run["id"])
	for k in ["first_arrival", "sim_fidelity", "terrain_imagery", "ha_profile_id"]:
		if cp.has(k):
			run[k] = cp[k]
	run.erase("checkpoint_of")
	run.erase("checkpoint")
	run["went_back_to"] = cp_id
	WorldStore.save_record(run, root)
	var at := float((cp.get("checkpoint", {}) as Dictionary).get("at_abs_h", INF))
	var kept: Array = []
	var later: Array = []
	for e in list(parent_id, root):
		var ed: Dictionary = e
		if float(ed.get("at_abs_h", 0.0)) <= at + 1e-6:
			kept.append(ed)
			var crec := WorldStore.get_world(str(ed.get("id", "")), root)
			if not crec.is_empty():
				crec["checkpoint_of"] = rid
				WorldStore.save_record(crec, root)
		else:
			later.append(ed)
	_write_list(rid, kept, root)
	if not keep_parent:
		for e in later:
			WorldStore.trash(str((e as Dictionary).get("id", "")), root)
		if not parent.is_empty():
			WorldStore.trash(parent_id, root)
	return run


## In game or at the hub: make the run, launch it, then trash the abandoned
## one (after the scene switch has sealed its paths: its exit flushes go to
## the discard folder, never into the trashed folder).
static func go_back(cp_id: String, root: String = WorldPaths.WORLDS_DIR) -> Error:
	var cp := WorldStore.get_world(cp_id, root)
	var parent_id := str(cp.get("checkpoint_of", ""))
	var run := go_back_record(cp_id, root, true)
	if run.is_empty():
		return ERR_DOES_NOT_EXIST
	var err := WorldSession.launch(run)
	if err != OK:
		return err
	var at := float((cp.get("checkpoint", {}) as Dictionary).get("at_abs_h", INF))
	for e in list(parent_id, root):
		if float((e as Dictionary).get("at_abs_h", 0.0)) > at + 1e-6:
			WorldStore.trash(str((e as Dictionary).get("id", "")), root)
	if not parent_id.is_empty():
		WorldStore.trash(parent_id, root)
	return OK
