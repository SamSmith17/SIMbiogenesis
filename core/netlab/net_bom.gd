class_name NetBom
extends RefCounted
## The network's build list and cost (plans/NETWORK_DESIGNER_PLAN.md §3):
## devices, their power adapters, cable by type (metres + two plugs a run).
## The same total reaches the graph's cost (one function).
##
## of(d) → {lines: [{kind device | adapter | cable | plug, id, what, qty, unit, usd_each, usd}],
##          total_usd}
##
## Pure and autoload-free.


static func of(d: Dictionary) -> Dictionary:
	var lines: Array = []
	var by_model := {}
	var devs: Dictionary = d.get("devices", {}) as Dictionary
	var keys := devs.keys()
	keys.sort()
	for uid in keys:
		var dv: Dictionary = devs[uid]
		var r: Dictionary = dv["row"]
		var mid := str(dv["model"])
		if not by_model.has(mid):
			by_model[mid] = {"kind": "device", "id": mid, "what": str(r.get("name", mid)), "qty": 0,
				"unit": "", "usd_each": float(r.get("cost_usd", 0.0)), "usd": 0.0}
		by_model[mid]["qty"] = int(by_model[mid]["qty"]) + 1
	var mkeys := by_model.keys()
	mkeys.sort()
	for k in mkeys:
		var ln: Dictionary = by_model[k]
		ln["usd"] = float(ln["usd_each"]) * int(ln["qty"])
		lines.append(ln)
	# Adapters a device needs and does not come with (opts.adapter_have false).
	var ads := {}
	for uid in keys:
		var dv: Dictionary = devs[uid]
		var pw: Dictionary = dv.get("power", {}) as Dictionary
		var ad := str(pw.get("adapter", ""))
		var o: Dictionary = dv.get("opts", {}) as Dictionary
		if ad == "" or ad == "gen_psu_internal" or str(pw.get("via", "")) == "poe":
			continue
		if not bool(o.get("adapter_in_bom", false)):
			continue
		ads[ad] = int(ads.get(ad, 0)) + 1
	var akeys := ads.keys()
	akeys.sort()
	for ad in akeys:
		var a: Dictionary = NetCatalog.ADAPTERS.get(ad, {}) as Dictionary
		lines.append({"kind": "adapter", "id": ad, "what": str(a.get("label", ad)), "qty": int(ads[ad]),
			"unit": "", "usd_each": float(a.get("cost_usd", 0.0)), "usd": float(a.get("cost_usd", 0.0)) * int(ads[ad])})
	# Cable.
	var cab := {}
	var runs := 0
	var links: Dictionary = d.get("links", {}) as Dictionary
	for lu in links:
		var l: Dictionary = links[lu]
		if not (str(l["kind"]) in ["ethernet", "fiber"]):
			continue
		var cid := str(l.get("cable", ""))
		if cid == "":
			cid = "gen_cat6_indoor"
		cab[cid] = float(cab.get(cid, 0.0)) + maxf(float(l.get("length_m", 0.0)), NetSpec.DEFAULT_PATCH_M)
		runs += 1
	var ckeys := cab.keys()
	ckeys.sort()
	for cid in ckeys:
		var c: Dictionary = NetCatalog.CABLES.get(cid, {}) as Dictionary
		var m := ceilf(float(cab[cid]))
		lines.append({"kind": "cable", "id": cid, "what": str(c.get("label", cid)), "qty": m, "unit": "m",
			"usd_each": float(c.get("usd_per_m", 0.0)), "usd": float(c.get("usd_per_m", 0.0)) * m})
	if runs > 0:
		lines.append({"kind": "plug", "id": "rj45_plug", "what": "RJ45 plugs", "qty": runs * 2, "unit": "",
			"usd_each": NetCatalog.PLUG_USD, "usd": NetCatalog.PLUG_USD * runs * 2})
	var total := 0.0
	for ln in lines:
		total += float((ln as Dictionary)["usd"])
	return {"lines": lines, "total_usd": total}
