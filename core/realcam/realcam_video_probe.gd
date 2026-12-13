class_name RealCamVideoProbe
extends RefCounted

## What a video file says about itself (F-052 slice 3). PURE: text in, Dictionary
## out, no process is started here (RealCamFrameCache runs ffprobe / ffmpeg on a
## worker and hands the text to these two parsers). Never raises.
##
## Both parsers return the same shape:
##   {ok, w, h, fps, frame_count, duration_s, creation_time_unix}
## `ok` is true when a video stream with a size was found. A number the file does
## not carry is 0 (creation_time_unix is NAN: "no time", never a guess).
##
## parse_ffprobe_json reads `ffprobe -print_format json -show_format -show_streams`.
## parse_ffmpeg_banner reads the stderr banner of `ffmpeg -i <file>` (the fallback
## when ffprobe is missing); its frame count is duration x fps, so it is exact
## only for a constant frame rate.
##
## QuickTime `creation_time` is UTC by the spec but some cameras write LOCAL time
## into it as if it were UTC: the record's start_is_local flag (RealCamTime) is
## how the player says so. This file only reports what the file holds.


static func _blank() -> Dictionary:
	return {"ok": false, "w": 0, "h": 0, "fps": 0.0, "frame_count": 0,
		"duration_s": 0.0, "creation_time_unix": NAN}


## "25/1", "30000/1001", "25" -> 25, 29.97, 25. 0 for anything unusable.
static func parse_rate(s: String) -> float:
	var t := s.strip_edges()
	if t.is_empty():
		return 0.0
	if t.contains("/"):
		var p := t.split("/")
		if p.size() != 2 or not p[0].strip_edges().is_valid_float() or not p[1].strip_edges().is_valid_float():
			return 0.0
		var den := float(p[1])
		if den <= 0.0:
			return 0.0
		var v := float(p[0]) / den
		return v if is_finite(v) and v > 0.0 else 0.0
	if t.is_valid_float():
		var v2 := float(t)
		return v2 if is_finite(v2) and v2 > 0.0 else 0.0
	return 0.0


static func _num(v: Variant) -> float:
	if v is float or v is int:
		return float(v) if is_finite(float(v)) else 0.0
	if v is String and (v as String).strip_edges().is_valid_float():
		var f := float((v as String).strip_edges())
		return f if is_finite(f) else 0.0
	return 0.0


static func parse_ffprobe_json(text: String) -> Dictionary:
	var out := _blank()
	var json := JSON.new()
	if text.strip_edges().is_empty() or json.parse(text) != OK or not (json.data is Dictionary):
		return out
	var doc: Dictionary = json.data
	var streams = doc.get("streams", [])
	if not (streams is Array):
		return out
	var vs: Dictionary = {}
	for s in streams:
		if s is Dictionary and str((s as Dictionary).get("codec_type", "")) == "video":
			vs = s
			break
	if vs.is_empty():
		return out
	var w := int(_num(vs.get("width", 0)))
	var h := int(_num(vs.get("height", 0)))
	if w <= 0 or h <= 0:
		return out
	var fmt: Dictionary = doc.get("format", {}) if doc.get("format") is Dictionary else {}
	var fps := parse_rate(str(vs.get("avg_frame_rate", "")))
	if fps <= 0.0:
		fps = parse_rate(str(vs.get("r_frame_rate", "")))
	var dur := _num(vs.get("duration", 0))
	if dur <= 0.0:
		dur = _num(fmt.get("duration", 0))
	var frames := int(_num(vs.get("nb_frames", 0)))
	if frames <= 0 and dur > 0.0 and fps > 0.0:
		frames = int(round(dur * fps))
	var ct := NAN
	var tags: Variant = vs.get("tags")
	if tags is Dictionary and (tags as Dictionary).has("creation_time"):
		ct = RealCamTime.parse_iso_utc(str((tags as Dictionary)["creation_time"]))
	if is_nan(ct):
		var ftags: Variant = fmt.get("tags")
		if ftags is Dictionary and (ftags as Dictionary).has("creation_time"):
			ct = RealCamTime.parse_iso_utc(str((ftags as Dictionary)["creation_time"]))
	out["ok"] = true
	out["w"] = w
	out["h"] = h
	out["fps"] = fps
	out["frame_count"] = frames
	out["duration_s"] = dur
	out["creation_time_unix"] = ct
	return out


## `Duration: 00:10:00.00,` -> 600.0 (0 when absent or "N/A").
static func _banner_duration(text: String) -> float:
	var re := RegEx.new()
	re.compile("Duration:\\s*(\\d+):(\\d+):(\\d+(?:\\.\\d+)?)")
	var m := re.search(text)
	if m == null:
		return 0.0
	return float(m.get_string(1)) * 3600.0 + float(m.get_string(2)) * 60.0 + float(m.get_string(3))


static func parse_ffmpeg_banner(stderr_text: String) -> Dictionary:
	var out := _blank()
	if stderr_text.strip_edges().is_empty():
		return out
	# The video stream's own line: "Stream #0:0(und): Video: h264 ..., 1920x1080 [SAR ...], 25 fps".
	var line := ""
	for l in stderr_text.split("\n"):
		if l.contains("Stream #") and l.contains("Video:"):
			line = l
			break
	if line.is_empty():
		return out
	var size_re := RegEx.new()
	# A space or comma before the size keeps "0x31637661" (a codec tag) out.
	size_re.compile("[ ,](\\d{2,5})x(\\d{2,5})[ ,\\[]")
	var sm := size_re.search(line + " ")
	if sm == null:
		return out
	var w := int(sm.get_string(1))
	var h := int(sm.get_string(2))
	if w <= 0 or h <= 0:
		return out
	var fps := 0.0
	var fps_re := RegEx.new()
	fps_re.compile("(\\d+(?:\\.\\d+)?)\\s*fps")
	var fm := fps_re.search(line)
	if fm != null:
		fps = float(fm.get_string(1))
	if fps <= 0.0:
		var tbr_re := RegEx.new()
		tbr_re.compile("(\\d+(?:\\.\\d+)?)\\s*tbr")
		var tm := tbr_re.search(line)
		if tm != null:
			fps = float(tm.get_string(1))
	var dur := _banner_duration(stderr_text)
	var ct := NAN
	var ct_re := RegEx.new()
	ct_re.compile("creation_time\\s*:\\s*(\\S+)")
	var cm := ct_re.search(stderr_text)
	if cm != null:
		ct = RealCamTime.parse_iso_utc(cm.get_string(1))
	out["ok"] = true
	out["w"] = w
	out["h"] = h
	out["fps"] = fps
	out["frame_count"] = int(round(dur * fps)) if dur > 0.0 and fps > 0.0 else 0
	out["duration_s"] = dur
	out["creation_time_unix"] = ct
	return out
