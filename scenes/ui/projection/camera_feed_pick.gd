class_name CameraFeedPick
extends RefCounted

## Which camera feed to use: the choice the projection canvas always made
## (a saved id, else the saved name, else the OBS virtual camera by name),
## pulled out so the Display Lab's webcam source picks the SAME one.
##
## Static and given the feed list (CameraServer.feeds() or a test's stand-ins:
## anything with get_id() / get_name()), so it runs under --script. It never
## names the CameraServerBootstrap autoload.

const OBS_PATTERNS: PackedStringArray = [
	"obs virtual camera", "obs virtual", "obs-camera", "obs camera", "obs-cam",
]


## The engine's feed list (empty where there is no camera support).
static func feeds() -> Array:
	return CameraServer.feeds()


static func display_name(feed: Variant) -> String:
	var n := str(feed.get_name()).strip_edges()
	if n == "":
		n = I18n.f("Camera Feed {id}", {"id": "%d" % (int(feed.get_id()))})
	return n


## The first feed whose name holds one of the patterns (case-insensitive), or -1.
static func find_obs(feed_list: Array, patterns: PackedStringArray = OBS_PATTERNS) -> int:
	for feed in feed_list:
		var n := str(feed.get_name()).to_lower()
		for p in patterns:
			if n.contains(p.to_lower()):
				return int(feed.get_id())
	return -1


static func find_by_id(feed_list: Array, feed_id: int) -> Variant:
	for feed in feed_list:
		if int(feed.get_id()) == feed_id:
			return feed
	return null


## A feed by its display name (case-insensitive), or -1.
static func find_by_name(feed_list: Array, feed_name: String) -> int:
	var target := feed_name.strip_edges().to_lower()
	if target == "":
		return -1
	for feed in feed_list:
		if display_name(feed).to_lower() == target:
			return int(feed.get_id())
	return -1


## The feed to show: `want_id` when it exists, else the one named `want_name`,
## else the OBS virtual camera, else (when `any`) the first feed, else -1.
static func pick(feed_list: Array, want_id: int = -1, want_name: String = "",
		any: bool = true, patterns: PackedStringArray = OBS_PATTERNS) -> int:
	if want_id >= 0 and find_by_id(feed_list, want_id) != null:
		return want_id
	var by_name := find_by_name(feed_list, want_name)
	if by_name >= 0:
		return by_name
	var obs := find_obs(feed_list, patterns)
	if obs >= 0:
		return obs
	if any and not feed_list.is_empty():
		return int(feed_list[0].get_id())
	return -1
