extends RefCounted

## Which folds a Settings page opens with (read-only, sandbox):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/diag/settings_folds_probe.gd
## Prints every FoldableContainer on the page, folded or open, with its
## title and its parent's name. SETTINGS_PAGE picks the page (Environment).


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var tl: Control = main.get_node_or_null("UILayer/TimelineUI")
	if tl == null:
		return {"ok": false}
	tl.call("_on_settings_pressed")
	for _i in 8:
		await tree.process_frame
	var panel: Control = tl.get("_settings_panel")
	var page_name := OS.get_environment("SETTINGS_PAGE")
	if page_name.is_empty():
		page_name = "Environment"
	panel.call("open_page", page_name)
	for _i in 6:
		await tree.process_frame
	var tabs := panel.get("_tabs") as TabContainer
	var page := tabs.get_tab_control(tabs.current_tab)
	for f in page.find_children("*", "FoldableContainer", true, false):
		var fc := f as FoldableContainer
		print("folds-probe: %s  '%s'  parent=%s depth=%d" % ["OPEN  " if not fc.folded else "folded", fc.title,
			str(fc.get_parent().name), str(page.get_path_to(fc)).count("/")])
	return {"ok": true}
