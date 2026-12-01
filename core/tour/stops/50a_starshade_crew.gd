extends TourStop

## A StarShade built by a crew of twelve on the shared crew build site
## (PalletRackBuildSite): the kit laid out in a yard, the frame put up folded
## in the Lab's own step order (bottom ring, V modules, top ring, supports),
## then opened about its own middle — played on the clock as a rehearsal on a
## freshly placed structure, which is removed again afterwards.

const DESIGN := "res://core/linkage/presets/ll_starshade_v1_soak_2026.json"
const CREW := 12
## Seconds of tour time for the whole build.
const PLAY_S := 30.0
var _pid := ""
var _clock := {}


func _init() -> void:
	id = "starshade_crew"
	added = "2026-10-16"
	title = "StarShade: built by the crew"
	chapter = "Labs"
	summary = "Twelve people put a StarShade up from its real parts, folded, then open it."
	how = PackedStringArray(["Place a StarShade (Linkage Lab → Place in world)",
		"Click it → Crew → Rehearse build, or queue the build for the camp's crew",
		"Scrub the timeline: the build runs forwards and backwards with the clock"])
	button = "Rehearse build (prop editor)"
	world = "walton"
	budget_s = 55.0
	hour = 11.0
	blurb = ("Every structure a crew builds runs on the same site: the kit is laid out " +
		"in a yard, and each piece of the real structure is carried out and fitted in " +
		"the Lab's own order — bottom ring, V modules, top ring, supports — with the " +
		"frame folded, then the StarShade opens about its own middle. The build is a " +
		"pure function of the clock — scrub it back and it comes apart again. Queued " +
		"for a camp, the real crew builds it as fast as their credited work allows.")


func run(ctx: TourContext) -> void:
	var m := ctx.main
	var pps := ctx.klass("PlacedPropService")
	var lbs := ctx.klass("PalletRackBuildSite")
	var f := FileAccess.open(DESIGN, FileAccess.READ)
	var cfg: Variant = JSON.parse_string(f.get_as_text()) if f != null else null
	if not ctx.require(pps != null and lbs != null and cfg is Dictionary, "the StarShade design and the build site load"):
		return
	_clock = ctx.save_clock()
	m.set("time_scale", 0.0)
	ctx.set_hour(11.0)
	await ctx.frames(1)
	var h0 := float(m.call("get_absolute_hours"))
	var fwd := ctx.player_forward()
	var at := ctx.find_flat(ctx.player_xz() + Vector2(fwd.x, fwd.z) * 30.0, 12.0, 200.0, 10.0)
	var placed: Dictionary = pps.call("place_model_at_xz", m, "linkage_structure", at.x, at.z, {"linkage_spec": cfg})
	_pid = str(placed.get("prop_id", ""))
	if not ctx.require(not _pid.is_empty(), "the StarShade was placed"):
		return
	await ctx.frames(6)
	if not ctx.require(bool(lbs.call("start_rehearsal", m, _pid, CREW, h0)), "the crew rehearsal started"):
		return
	await ctx.frames(2)
	var site: Variant = lbs.call("site_for", m, _pid)
	if not ctx.require(site != null, "the build site is up"):
		return
	var tl: Dictionary = site.call("timeline")
	var mk := float(tl.get("makespan", 0.0))
	if not ctx.require(mk > 0.0, "the crew has a build plan"):
		return
	var lbt := ctx.klass("PalletRackBuildPlan")
	ctx.note(str(lbt.call("summary", tl)) if lbt != null else "plan %.0f s" % mk)
	var dir := Vector3(at.x, 0.0, at.z) - Vector3(ctx.player.global_position.x, 0.0, ctx.player.global_position.z)
	dir = dir.normalized() if dir.length() > 0.5 else fwd
	var side := dir.cross(Vector3.UP)
	var look := at + Vector3.UP * 1.5
	var eye := at - dir * 16.0 + side * 6.0 + Vector3.UP * 7.0
	eye.y = maxf(eye.y, ctx.ground_y(eye.x, eye.z) + 3.0)
	ctx.place_camera(eye, look)
	# One unbroken run: the whole build plays through (yard, bottom ring, V modules, top ring,
	# supports, the unfold) while the camera circles it. No captions, no stops.
	var dep := float(lbs.get("LINKAGE_DEPLOY_S")) if lbs != null else 120.0
	var total := mk + dep + 10.0
	var done := [false]
	_play(ctx, m, h0, total, PLAY_S, done)
	# Close and low among the crew, then tighter overhead, then a wide finish: quick moves
	# between the people at work rather than one slow lap.
	await ctx.orbit(look, 13.0, 2.6, -50.0, 40.0, PLAY_S * 0.25)
	await ctx.orbit(look, 9.0, 5.0, 40.0, 170.0, PLAY_S * 0.3)
	await ctx.hero(true)
	await ctx.orbit(look, 15.0, 1.8, 170.0, 280.0, PLAY_S * 0.22)
	await ctx.orbit(look, 26.0, 13.0, 280.0, 380.0, PLAY_S * 0.23 + 1.0)
	while not done[0] and not ctx.cancelled:
		await ctx.tree().process_frame


## Build time 0 to `total` (seconds into the build) over `seconds`, ending with `done`.
func _play(ctx: TourContext, m: Node, h0: float, total: float, seconds: float, done: Array) -> void:
	var dur := maxf(seconds * ctx.pace, 0.05)
	var e := 0.0
	while e < dur and not ctx.cancelled:
		var u := e / dur
		m.call("set_absolute_hours", h0 + total * u / 3600.0)
		await ctx.tree().process_frame
		e += ctx.host.get_process_delta_time()
	m.call("set_absolute_hours", h0 + total / 3600.0)
	done[0] = true


func teardown(ctx: TourContext) -> void:
	var lbs := ctx.klass("PalletRackBuildSite")
	if not _pid.is_empty():
		if lbs != null:
			lbs.call("clear_rehearsal", ctx.main, _pid)
		ctx.remove_prop(_pid)
	_pid = ""
	ctx.restore_clock(_clock)
	_clock = {}
