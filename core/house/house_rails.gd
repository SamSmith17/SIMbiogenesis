class_name HouseRails
extends RefCounted
## One railing between two points (on a floor's edge, a landing, or along a
## stair's slope: the points may differ in height). Pure: draws into a HouseMesh.
##
## Styles: "bars" (a top rail, a mid rail and posts: the look every stair and
## open edge had before styles), "balusters" (close uprights between a top and a
## bottom rail), "glass" (panels under a top rail), "cable" (five wires), "none".
## A stair record and a floor opening's record both carry `rail`.

const STYLES := ["bars", "balusters", "glass", "cable", "none"]
const POST_STEP_M := 1.2
const BALUSTER_STEP_M := 0.11      ## under the 4 in sphere rule (IRC R312.1.3)
const BALUSTER_MAX := 90
const CABLES := 5
const CABLE_COL := Color(0.62, 0.64, 0.66)
const GLASS_COL := Color(0.62, 0.76, 0.86, 0.28)


static func style_of(v: Variant) -> String:
	var s := str(v)
	return s if STYLES.has(s) else "bars"


## [[id, words] ...] for a picker.
static func options() -> Array:
	return [["bars", "Rails and posts"], ["balusters", "Balusters"], ["glass", "Glass panels"],
		["cable", "Cables"], ["none", "No railing"]]


## A railing `h` high from a to b (points on the walking surface).
static func emit(m: HouseMesh, a: Vector3, b: Vector3, h: float, style: String, col: Color,
		posts: bool = true) -> void:
	if style == "none":
		return
	var ln := a.distance_to(b)
	var flat := Vector2(b.x - a.x, b.z - a.z).length()
	if ln < 0.02:
		return
	var up := Vector3(0, h, 0)
	m.bar("trim", a + up, b + up, 0.05, 0.05, col)
	if posts:
		var n := maxi(ceili(flat / POST_STEP_M), 1)
		for i in range(n + 1):
			var c := a.lerp(b, float(i) / float(n))
			m.box("trim", c + Vector3(0, h * 0.5, 0), Vector3(0.06, h, 0.06), col)
	match style:
		"balusters":
			m.bar("trim", a + Vector3(0, 0.1, 0), b + Vector3(0, 0.1, 0), 0.03, 0.03, col)
			var nb := clampi(ceili(flat / BALUSTER_STEP_M), 1, BALUSTER_MAX)
			for i in range(1, nb):
				var c2 := a.lerp(b, float(i) / float(nb))
				m.box("trim", c2 + Vector3(0, (h + 0.1) * 0.5, 0), Vector3(0.02, h - 0.1, 0.02), col)
		"cable":
			for k in CABLES:
				var f := 0.12 + 0.165 * float(k)
				m.bar("trim", a + up * f, b + up * f, 0.012, 0.012, CABLE_COL)
		"glass":
			var n2 := Vector3(-(b.z - a.z), 0.0, b.x - a.x)
			if n2.length_squared() < 1e-10:
				return
			n2 = n2.normalized()
			m.quad2("glass", a + Vector3(0, 0.08, 0), b + Vector3(0, 0.08, 0), b + up * 0.95, a + up * 0.95, n2, GLASS_COL)
		_:
			m.bar("trim", a + up * 0.45, b + up * 0.45, 0.03, 0.03, col)
