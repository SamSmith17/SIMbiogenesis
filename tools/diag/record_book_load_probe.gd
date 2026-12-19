extends RefCounted

## Does the Climate Record Book get its data? Opens it on the world as saved
## and prints, second by second, what the weather service says about the
## records (status, loaded, retry state) and what the panel shows.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/diag/record_book_load_probe.gd -Label record_probe -Timeout 600
## RBP_SECS sets how long it watches (default 90).


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var ws: Node = tree.root.get_node_or_null("WeatherService")
	var tl: Node = main.find_child("TimelineUI", true, false)
	if ws == null or tl == null:
		print("rbprobe FAIL: no weather service or timeline")
		return {"ok": false}
	print("rbprobe: before open: status '%s' has_records %s" % [ws.call("records_book_status"), ws.call("has_records")])
	tl.call("_on_record_book_pressed")
	var panel: Variant = tl.get("_record_book_panel")
	var secs := int(OS.get_environment("RBP_SECS")) if not OS.get_environment("RBP_SECS").is_empty() else 90
	var last := ""
	for s in secs:
		await tree.create_timer(1.0).timeout
		var line := "status '%s' has_records %s fetching %s retry %s deferred %s | progress '%s' | status_lbl '%s'" % [
			ws.call("records_book_status"), ws.call("has_records"), ws.call("is_fetching_records"),
			str(ws.get("_retry")), ws.call("_records_deferred_by_weather"),
			str((panel.get("_progress_lbl") as Label).text) if panel != null and panel.get("_progress_lbl") != null else "",
			str((panel.get("_status_lbl") as Label).text) if panel != null and panel.get("_status_lbl") != null else ""]
		if line != last:
			print("rbprobe t=%d: %s" % [s + 1, line])
			last = line
		if bool(ws.call("has_records")) and s > 8:
			break
	var book: Dictionary = ws.call("compute_yearbook") if bool(ws.call("has_records")) else {}
	print("rbprobe: yearbook years %d" % book.size())
	print("rbprobe %s: records loaded" % ("PASS" if bool(ws.call("has_records")) else "FAIL"))
	return {"ok": true}
