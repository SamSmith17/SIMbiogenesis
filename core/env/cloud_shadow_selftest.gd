extends SceneTree

## Offline deterministic selftest for the cloud shadow map (F-042 slice 6a): the pure rules in
## CloudShadowMath, and the files that must agree with them, parsed as text because nothing headless
## compiles a shader (the readers, the map shader, the moved sky text, project.godot, Main).
##
## Run: Godot.exe.exe --headless --path . --script core/env/cloud_shadow_selftest.gd
## (after --import once, so the class_names register).
##
## Carries EXPECTED_CHECKS: a Godot runtime error aborts the enclosing test function while the
## suite still prints PASS.

const EXPECTED_CHECKS := 108

const P_SKY := "res://core/env/sky.gdshader"
const P_SKY_INC := "res://core/env/sky_clouds.gdshaderinc"
const P_COVER := "res://core/env/sky_clouds_cover.gdshaderinc"
const P_NOISE := "res://core/env/sky_noise_value.gdshaderinc"
const P_READ := "res://core/env/cloud_shadow.gdshaderinc"
const P_MAP := "res://core/env/cloud_shadow_map.gdshader"
const P_ALPHA := "res://core/env/cloud_layer_alpha.gdshaderinc"
const P_TERRAIN_BODY := "res://core/terrain/terrain_detail_body.gdshaderinc"
const READERS := {
	"terrain": "res://core/terrain/terrain_detail_body.gdshaderinc",
	"foliage": "res://vegetation/foliage.gdshader",
	"leaf_canopy": "res://vegetation/leaf_canopy.gdshader",
	"impostor": "res://vegetation/veg_impostor.gdshader",
	"grass": "res://vegetation/grass.gdshader",
}

var _fails := 0
var _checks := 0


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _initialize() -> void:
	_test_snap_and_uv()
	_test_fade_and_projection()
	_test_strength()
	_test_look_rules()
	_test_needs_update()
	_test_mirrors()
	_test_moved_text()
	_test_readers()
	_test_wiring()
	_check("expected check count", _checks == EXPECTED_CHECKS,
		"ran %d, expected %d: a runtime error aborted a test function, or update EXPECTED_CHECKS" % [_checks, EXPECTED_CHECKS])
	print("cloud shadow selftest: %d checks, %d failure(s) -> %s" % [_checks, _fails, "PASS" if _fails == 0 else "FAIL"])
	quit(1 if _fails > 0 else 0)


func _txt(path: String) -> String:
	return FileAccess.get_file_as_string(path)


func _float_after(src: String, key: String) -> float:
	var at := src.find(key)
	if at < 0:
		return NAN
	return src.substr(at + key.length(), 16).get_slice(";", 0).strip_edges().to_float()


# ---------------------------------------------------------------------------
# The pure rules
# ---------------------------------------------------------------------------

func _test_snap_and_uv() -> void:
	_check("the window is 8 km over 256 texels: 31.25 m a texel", CloudShadowMath.TEXEL_M == 31.25
		and CloudShadowMath.TEX_PX == 256 and CloudShadowMath.WINDOW_M == 8000.0)
	var c := CloudShadowMath.snap_centre(Vector2(100.0, -47.0))
	_check("snap_centre rounds to whole texels (100 -> 93.75, -47 -> -62.5)", c == Vector2(93.75, -62.5), str(c))
	_check("snap_centre is idempotent", CloudShadowMath.snap_centre(c) == c)
	_check("snap_centre of garbage is the origin", CloudShadowMath.snap_centre(Vector2(NAN, 1.0)) == Vector2.ZERO
		and CloudShadowMath.snap_centre(Vector2(INF, 0.0)) == Vector2.ZERO)
	var moved := CloudShadowMath.snap_centre(Vector2(101.0, -47.0))
	_check("a sub-texel camera move leaves the window where it was (no shimmer)", moved == c)
	_check("one whole texel of camera move moves the window one texel",
		CloudShadowMath.snap_centre(Vector2(100.0 + 31.25, -47.0)) == c + Vector2(31.25, 0.0))
	var cen := Vector2(1234.0, -987.0)
	_check("world_to_uv: the centre is the middle of the map", CloudShadowMath.world_to_uv(cen, cen, 8000.0) == Vector2(0.5, 0.5))
	var e := CloudShadowMath.world_to_uv(cen + Vector2(4000.0, -4000.0), cen, 8000.0)
	_check("world_to_uv: east is +u, north (-z) is -v, the edge is 1 / 0", is_equal_approx(e.x, 1.0) and is_equal_approx(e.y, 0.0), str(e))
	var t00 := CloudShadowMath.texel_to_world(0, 0, cen)
	_check("texel_to_world: texel (0,0) is a half texel in from the north-west corner",
		t00.is_equal_approx(cen + Vector2(-4000.0 + 15.625, -4000.0 + 15.625)), str(t00))
	var round_ok := true
	for ix in [0, 17, 128, 255]:
		for iz in [0, 99, 255]:
			var uv := CloudShadowMath.world_to_uv(CloudShadowMath.texel_to_world(ix, iz, cen), cen, 8000.0)
			if absf(uv.x - (float(ix) + 0.5) / 256.0) > 1e-6 or absf(uv.y - (float(iz) + 0.5) / 256.0) > 1e-6:
				round_ok = false
	_check("a texel's world spot maps back to its own texel centre", round_ok)
	var t_a := CloudShadowMath.texel_to_world(10, 20, cen)
	var t_b := CloudShadowMath.texel_to_world(10, 20, cen + Vector2(31.25, 0.0))
	_check("moving the centre a texel moves every texel's spot by exactly that", t_b.is_equal_approx(t_a + Vector2(31.25, 0.0)))


func _test_fade_and_projection() -> void:
	_check("edge_fade: 1 in the middle and out to 0.45 of the window", CloudShadowMath.edge_fade(Vector2(0.5, 0.5)) == 1.0
		and CloudShadowMath.edge_fade(Vector2(0.9, 0.5)) == 1.0 and CloudShadowMath.edge_fade(Vector2(0.5, 0.06)) == 1.0)
	_check("edge_fade: exactly 0 at and past the edge", CloudShadowMath.edge_fade(Vector2(0.0, 0.5)) == 0.0
		and CloudShadowMath.edge_fade(Vector2(1.0, 0.5)) == 0.0 and CloudShadowMath.edge_fade(Vector2(-3.0, 4.0)) == 0.0)
	var mid := CloudShadowMath.edge_fade(Vector2(0.975, 0.5))
	_check("edge_fade: in between it is strictly between 0 and 1, and falls outward",
		mid > 0.0 and mid < 1.0 and CloudShadowMath.edge_fade(Vector2(0.99, 0.5)) < CloudShadowMath.edge_fade(Vector2(0.96, 0.5)))
	_check("projection_offset: a sun 37 degrees up in the east puts the cloud 750 m east per km up",
		CloudShadowMath.projection_offset(Vector3(0.6, 0.8, 0.0), 1000.0).is_equal_approx(Vector2(750.0, 0.0)))
	_check("projection_offset: a sun overhead and a cloud on the ground put it right above",
		CloudShadowMath.projection_offset(Vector3.UP, 1500.0) == Vector2.ZERO
		and CloudShadowMath.projection_offset(Vector3(0.6, 0.8, 0.0), 0.0) == Vector2.ZERO)
	var low := CloudShadowMath.projection_offset(Vector3(0.9999, 0.01, 0.0), 1000.0)
	_check("projection_offset: the sun's height is held to MIN_SUN_Y (a 1 degree sun does not blow up)",
		is_finite(low.x) and absf(low.x - 0.9999 / CloudShadowMath.MIN_SUN_Y * 1000.0) < 0.5, str(low))
	_check("projection_offset: south sun (+z) moves the cloud south, garbage gives zero",
		CloudShadowMath.projection_offset(Vector3(0.0, 0.5, 0.5), 1000.0).is_equal_approx(Vector2(0.0, 1000.0))
		and CloudShadowMath.projection_offset(Vector3(NAN, 1.0, 0.0), 1000.0) == Vector2.ZERO
		and CloudShadowMath.projection_offset(Vector3.UP, INF) == Vector2.ZERO)


func _test_strength() -> void:
	var s := func(alt: float, detail: int = 1, en: bool = true, clr: bool = false, user: float = 0.6, hl: bool = false) -> float:
		return CloudShadowMath.strength(alt, detail, en, clr, user, hl)
	var full := 0.6 * CloudShadowMath.MAP_DEPTH
	_check("strength: the player's setting x MAP_DEPTH by day", is_equal_approx(s.call(30.0), full) and is_equal_approx(s.call(6.0), full))
	_check("strength 0 at cloud detail 0", s.call(30.0, 0) == 0.0)
	_check("strength 0 with the player's shadows off", s.call(30.0, 1, false) == 0.0)
	_check("strength 0 under the clear-sky override", s.call(30.0, 1, true, true) == 0.0)
	_check("strength 0 under --headless", s.call(30.0, 1, true, false, 0.6, true) == 0.0)
	_check("strength 0 with the sun at 2 degrees or under the horizon", s.call(2.0) == 0.0 and s.call(0.0) == 0.0 and s.call(-20.0) == 0.0)
	var mid: float = s.call(4.0)
	_check("strength fades in between 2 and 6 degrees", mid > 0.0 and mid < full and float(s.call(3.0)) < mid and mid < float(s.call(5.0)))
	_check("strength follows the user setting and is clamped to 0..1", s.call(30.0, 1, true, false, 0.0) == 0.0
		and is_equal_approx(s.call(30.0, 1, true, false, 5.0), 1.0) and s.call(30.0, 1, true, false, -1.0) == 0.0)
	_check("strength of garbage is 0", s.call(NAN) == 0.0 and s.call(30.0, 1, true, false, NAN) == 0.0)
	_check("is_active: detail 1+, shadows on, no override (the sun does not matter)", CloudShadowMath.is_active(1, true, false)
		and CloudShadowMath.is_active(3, true, false) and not CloudShadowMath.is_active(0, true, false)
		and not CloudShadowMath.is_active(2, false, false) and not CloudShadowMath.is_active(2, true, true))


func _deck(layers: Array, cells: int = 0) -> Dictionary:
	var la := PackedVector4Array()
	la.resize(3)
	for i in mini(layers.size(), 3):
		la[i] = layers[i]
	return {"cloud_layers_a": la, "cloud_cell_count": cells, "cloud_ground_y": 0.0}


## Slice 6b: how dark, how soft, and that the map moves light instead of removing it.
func _test_look_rules() -> void:
	var G := CloudDeck.Genus
	_check("block: a kilometre of cumulus takes about four fifths", absf(CloudShadowMath.block(G.CU, 1.0) - (1.0 - exp(-1.6))) < 1e-6)
	_check("block: held between its floor and ceiling", is_equal_approx(CloudShadowMath.block(G.SC, 0.01), CloudShadowMath.BLOCK_MIN)
		and is_equal_approx(CloudShadowMath.block(G.NS, 6.0), CloudShadowMath.BLOCK_MAX))
	_check("block: deeper cloud is never lighter", CloudShadowMath.block(G.CU, 0.3) < CloudShadowMath.block(G.CU, 0.8)
		and CloudShadowMath.block(G.CU, 0.8) <= CloudShadowMath.block(G.CU, 3.0))
	_check("block: altostratus, altocumulus and stratus pass more light than cumulus of the same depth",
		CloudShadowMath.block(G.AS, 1.0) < CloudShadowMath.block(G.AC, 1.0)
		and CloudShadowMath.block(G.AC, 1.0) < CloudShadowMath.block(G.ST, 1.0)
		and CloudShadowMath.block(G.ST, 1.0) < CloudShadowMath.block(G.CU, 1.0))
	_check("block of garbage is finite", is_finite(CloudShadowMath.block(G.CU, NAN)) and is_finite(CloudShadowMath.block(99, INF)))
	# The penumbra, by hand: 1 km up under a 30 degree sun = 1000 x 0.0093 x 2 / 0.5 = 37.2 m.
	_check("penumbra by hand (1 km, 30 degrees)", absf(CloudShadowMath.penumbra_m(1000.0, 0.5) - 37.2) < 1e-3)
	_check("penumbra grows with height and with a lower sun", CloudShadowMath.penumbra_m(4000.0, 0.5) > CloudShadowMath.penumbra_m(1000.0, 0.5)
		and CloudShadowMath.penumbra_m(1000.0, 0.2) > CloudShadowMath.penumbra_m(1000.0, 0.9))
	_check("penumbra is capped, and 0 for garbage", is_equal_approx(CloudShadowMath.penumbra_m(12000.0, 0.01), CloudShadowMath.PEN_MAX_M)
		and CloudShadowMath.penumbra_m(NAN, 0.5) == 0.0 and CloudShadowMath.penumbra_m(-5.0, 0.5) == 0.0)
	# The mean, by hand: cumulus at 0.35 cover, 1 km deep: 0.35 x 1.0 x block.
	var cu := _deck([Vector4(G.CU, 1500.0, 2500.0, 0.35)])
	_check("mean shadow by hand (fair cumulus)", absf(CloudShadowMath.mean_shadow(cu) - 0.35 * CloudShadowMath.block(G.CU, 1.0)) < 1e-6)
	_check("mean shadow: no deck is 0, ice cloud casts none", CloudShadowMath.mean_shadow({}) == 0.0
		and CloudShadowMath.mean_shadow(_deck([Vector4(G.CI, 9000.0, 10000.0, 0.8)])) == 0.0)
	var two := _deck([Vector4(G.SC, 1200.0, 1700.0, 0.5), Vector4(G.AC, 4000.0, 4400.0, 0.4)])
	var a1 := 0.5 * 0.98 * CloudShadowMath.block(G.SC, 0.5)
	var a2 := 0.4 * 0.9 * CloudShadowMath.block(G.AC, 0.4)
	_check("mean shadow: two layers overlap at random", absf(CloudShadowMath.mean_shadow(two) - (1.0 - (1.0 - a1) * (1.0 - a2))) < 1e-6)
	var tcu := Vector4(G.TCU, 1200.0, 5000.0, 0.4)
	_check("mean shadow: a broken tower deck with cells keeps a quarter of its cover",
		CloudShadowMath.mean_shadow(_deck([tcu], 3)) < CloudShadowMath.mean_shadow(_deck([tcu], 0)) * 0.3)
	# The gain: the factor's mean over the ground is 1.
	var s := 0.81
	var m := CloudShadowMath.mean_shadow(cu)
	var g := CloudShadowMath.gain(s, m)
	_check("gain is 1 with no deck or no strength", CloudShadowMath.gain(s, 0.0) == 1.0 and CloudShadowMath.gain(0.0, 0.7) == 1.0)
	_check("gain by hand", absf(g - 1.0 / (1.0 - s * m)) < 1e-6)
	# Two kinds of ground: a share c under cloud (map value b), the rest in the sun (0).
	var c := 0.35
	var b := CloudShadowMath.block(G.CU, 1.0)
	var mean_factor := c * CloudShadowMath.light_factor(b, s, g) + (1.0 - c) * CloudShadowMath.light_factor(0.0, s, g)
	_check("the map moves light: the factor averages 1 over the ground", absf(mean_factor - 1.0) < 1e-6)
	_check("...a shadow is darker than the mean and the sunlit ground brighter",
		CloudShadowMath.light_factor(b, s, g) < 0.6 and CloudShadowMath.light_factor(0.0, s, g) > 1.1)
	var closed := _deck([Vector4(G.NS, 600.0, 3600.0, 1.0)])
	var mc := CloudShadowMath.mean_shadow(closed)
	var bs := CloudShadowMath.balanced_strength(s, mc)
	_check("under a closed deck the factor is 1 everywhere (nothing is dimmed twice)",
		absf(CloudShadowMath.light_factor(mc, bs, CloudShadowMath.gain(s, mc)) - 1.0) < 1e-6)
	_check("the strength is held back where the gaps would over-brighten, and left alone otherwise",
		bs < s and is_equal_approx(CloudShadowMath.balanced_strength(s, m), s)
		and is_equal_approx(CloudShadowMath.balanced_strength(s, 0.0), s))
	_check("gain is capped, and 1 for garbage", is_equal_approx(CloudShadowMath.gain(1.0, 0.95), CloudShadowMath.GAIN_MAX)
		and CloudShadowMath.gain(NAN, 0.5) == 1.0 and CloudShadowMath.balanced_strength(NAN, 0.5) == 0.0)


func _state(t: float, centre: Vector2 = Vector2.ZERO, sun: Vector3 = Vector3(0.0, 1.0, 0.0),
		drift: PackedVector2Array = PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]),
		cover: float = 0.3) -> Dictionary:
	var la := PackedVector4Array([Vector4(3.0, 1500.0, 2500.0, cover), Vector4.ZERO, Vector4.ZERO])
	return {"t": t, "centre": centre, "sun": sun, "drift": drift,
		"deck": {"cloud_layers_a": la, "cloud_cell_count": 0, "cloud_ground_y": 0.0}}


func _test_needs_update() -> void:
	var base := _state(10.0)
	_check("needs_update: nothing drawn yet = draw", CloudShadowMath.needs_update({}, base))
	_check("needs_update: nothing changed = no", not CloudShadowMath.needs_update(base, _state(11.0)))
	_check("needs_update: a change inside 0.25 s waits", not CloudShadowMath.needs_update(base, _state(10.1, Vector2(31.25, 0.0))))
	_check("needs_update: the window's centre moved = yes", CloudShadowMath.needs_update(base, _state(10.3, Vector2(31.25, 0.0))))
	_check("needs_update: the deck changed = yes", CloudShadowMath.needs_update(base, _state(10.3, Vector2.ZERO,
		Vector3.UP, PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]), 0.5)))
	var sun1 := Vector3(0.0, 1.0, 0.0).rotated(Vector3(1.0, 0.0, 0.0), deg_to_rad(1.0))
	var sun02 := Vector3(0.0, 1.0, 0.0).rotated(Vector3(1.0, 0.0, 0.0), deg_to_rad(0.2))
	_check("needs_update: the sun moved 1 degree = yes", CloudShadowMath.needs_update(base, _state(10.3, Vector2.ZERO, sun1)))
	_check("needs_update: the sun moved 0.2 degrees = no", not CloudShadowMath.needs_update(base, _state(10.3, Vector2.ZERO, sun02)))
	var d_big := PackedVector2Array([Vector2(20.0, 0.0), Vector2.ZERO, Vector2.ZERO])
	var d_small := PackedVector2Array([Vector2(10.0, 0.0), Vector2.ZERO, Vector2.ZERO])
	_check("needs_update: the drift moved 20 m (over half a texel) = yes", CloudShadowMath.needs_update(base, _state(10.3, Vector2.ZERO, Vector3.UP, d_big)))
	_check("needs_update: the drift moved 10 m (under half a texel) = no", not CloudShadowMath.needs_update(base, _state(10.3, Vector2.ZERO, Vector3.UP, d_small)))
	_check("drift_moved: a different number of etages counts as moved", CloudShadowMath.drift_moved(PackedVector2Array(), d_small))
	_check("deck_same: equal decks, and a changed key", CloudShadowMath.deck_same(base["deck"], _state(1.0)["deck"])
		and not CloudShadowMath.deck_same(base["deck"], _state(1.0, Vector2.ZERO, Vector3.UP, d_small, 0.4)["deck"]))
	_check("the rate cap is 10 Hz", is_equal_approx(CloudShadowMath.MIN_PERIOD_S, 0.1))


# ---------------------------------------------------------------------------
# The files that mirror it
# ---------------------------------------------------------------------------

func _test_mirrors() -> void:
	var rd := _txt(P_READ)
	var mp := _txt(P_MAP) + _txt(P_ALPHA)
	var inc := _txt(P_SKY_INC)
	_check("the reader include, the map shader and the sky include are all there", not rd.is_empty() and not mp.is_empty() and not inc.is_empty())
	_check("the reader's window edge fade is CloudShadowMath's",
		absf(_float_after(rd, "const float CLOUD_SHADOW_EDGE0 =") - CloudShadowMath.EDGE_FADE_FROM) < 1e-6
		and absf(_float_after(rd, "const float CLOUD_SHADOW_EDGE1 =") - CloudShadowMath.EDGE_FADE_TO) < 1e-6)
	_check("the reader declares the three globals", rd.contains("global uniform sampler2D cloud_shadow_tex;")
		and rd.contains("global uniform vec4 cloud_shadow_params;") and rd.contains("global uniform float cloud_shadow_gain;"))
	var i_zero := rd.find("if( strength <= 0.0")
	_check("the reader returns 1.0 for strength 0 BEFORE it samples (strength 0 is the identity)",
		i_zero > 0 and i_zero < rd.find("textureLod( cloud_shadow_tex")
		and rd.substr(i_zero, 80).contains("return 1.0;"))
	_check("the reader's factor is ( 1 - strength x s ) x gain, and exactly 1 outside the window",
		rd.contains("float lit = ( 1.0 - strength * s ) * max( cloud_shadow_gain, 1.0 );") and rd.contains("return mix( 1.0, lit, fade );"))
	var pairs := {"CLS_BLOCK_K": CloudShadowMath.BLOCK_K, "CLS_BLOCK_MIN": CloudShadowMath.BLOCK_MIN,
		"CLS_BLOCK_MAX": CloudShadowMath.BLOCK_MAX, "CLS_BLOCK_AS": CloudShadowMath.BLOCK_AS,
		"CLS_BLOCK_AC": CloudShadowMath.BLOCK_AC, "CLS_BLOCK_ST": CloudShadowMath.BLOCK_ST,
		"CLS_BLOCK_TOWER": CloudShadowMath.BLOCK_TOWER, "CLS_BLOCK_ANVIL": CloudShadowMath.BLOCK_ANVIL,
		"CLS_SUN_RAD": CloudShadowMath.SUN_RAD, "CLS_PEN_GAIN": CloudShadowMath.PEN_GAIN,
		"CLS_PEN_MAX_M": CloudShadowMath.PEN_MAX_M, "CLS_PEN_MIN_SUN_Y": CloudShadowMath.PEN_MIN_SUN_Y}
	var look_ok := true
	var look_bad := PackedStringArray()
	for k in pairs.keys():
		if absf(_float_after(mp, "const float %s =" % k) - float(pairs[k])) > 1e-6:
			look_ok = false
			look_bad.append(k)
	_check("the map shader's look constants (block, penumbra) are CloudShadowMath's", look_ok, ", ".join(look_bad))
	_check("the map shader takes a cumulus at ONE height (one cloud, one shadow)", mp.contains("shape = cl_cumulus( p, p, field_cover, foot, heavy );"))
	_check("the map shader softens each layer with four taps a penumbra apart", mp.count("a += cls_layer(") == 4
		and mp.contains("open *= 1.0 - 0.25 * a * cls_block( genus, thick );"))
	_check("a tower shades along its whole height (the ray's nearest approach to its axis)",
		mp.contains("clamp( -dot( q, slope ) / sl2, hb, ht )"))
	_check("the reader's uv is the window arithmetic of world_to_uv", rd.contains("( world_pos.xz - cloud_shadow_params.xy ) / cloud_shadow_params.z + vec2( 0.5 )"))
	_check("the map shader's texel count and sun floor are CloudShadowMath's",
		absf(_float_after(mp, "const float CLS_TEX_PX =") - float(CloudShadowMath.TEX_PX)) < 1e-6
		and absf(_float_after(mp, "const float CLS_MIN_SUN_Y =") - CloudShadowMath.MIN_SUN_Y) < 1e-6)
	_check("the map shader's tower constants are the sky include's (R_TCU, R_CB, ANVIL_SHIFT), its field share the cover include's",
		mp.contains("cl_tower_field( cover, towers )") and inc.contains("cl_tower_field( cover, towers )")
		and absf(_float_after(mp, "const float CLS_R_TCU =") - _float_after(inc, "const float CL_TW_R_TCU =")) < 1e-6
		and absf(_float_after(mp, "const float CLS_R_CB =") - _float_after(inc, "const float CL_TW_R_CB =")) < 1e-6
		and absf(_float_after(mp, "const float CLS_ANVIL_SHIFT =") - _float_after(inc, "const float CL_TW_ANVIL_SHIFT =")) < 1e-6)
	_check("the map shader is a canvas_item shader", mp.contains("shader_type canvas_item;"))
	var proj := "res://project.godot"
	var pt := _txt(proj)
	_check("project.godot declares cloud_shadow_tex as a sampler2D global",
		pt.contains("cloud_shadow_tex={\n\"type\": \"sampler2D\""))
	_check("project.godot declares cloud_shadow_params as a vec4 global with strength 0",
		pt.contains("cloud_shadow_params={\n\"type\": \"vec4\",\n\"value\": Vector4(0, 0, 8000, 0)"))
	_check("project.godot declares cloud_shadow_gain as a float global of 1",
		pt.contains("cloud_shadow_gain={\n\"type\": \"float\",\n\"value\": 1.0"))
	_check("the map shader reads the cell and layer uniforms the sky declares, by the same names",
		_uniforms_match(mp))


## Every deck uniform the map shader declares is declared in sky.gdshader with the same type.
func _uniforms_match(map_src: String) -> bool:
	var sky := _txt(P_SKY)
	for decl in ["uniform vec4 cloud_layers_a[3];", "uniform vec4 cloud_layers_b[3];", "uniform vec4 cloud_cells_a[8];",
			"uniform vec4 cloud_cells_b[8];", "uniform vec4 cloud_cells_c[8];", "uniform int cloud_cell_count",
			"uniform vec2 cloud_layer_drift_m[3];", "uniform float cloud_ground_y", "uniform float cirrus_direction"]:
		if not map_src.contains(decl) or not sky.contains(decl):
			push_error("uniform missing: " + decl)
			return false
	return true


func _count(src: String, key: String) -> int:
	return src.count(key)


## The text that moved between files (byte for byte): where it lives now, and that it lives once.
func _test_moved_text() -> void:
	var sky := _txt(P_SKY)
	var inc := _txt(P_SKY_INC)
	var cover := _txt(P_COVER)
	var noise := _txt(P_NOISE)
	var mp := _txt(P_MAP) + _txt(P_ALPHA)
	_check("the moved files exist", not cover.is_empty() and not noise.is_empty())
	_check("sky.gdshader includes the noise where the primitives stood, before the fractal that uses them",
		sky.contains("#include \"%s\"" % P_NOISE) and sky.find("#include \"%s\"" % P_NOISE) < sky.find("float gen_fractal_ping_pong("))
	_check("sky.gdshader no longer defines the primitives itself", not sky.contains("float single_value_cubic(")
		and not sky.contains("float cubic_lerp(") and not sky.contains("const int PRIME_X"))
	_check("the noise include holds each primitive once", _count(noise, "float single_value_cubic(") == 1
		and _count(noise, "float cubic_lerp(") == 1 and _count(noise, "float val_coord(") == 1 and _count(noise, "const int PRIME_X") == 1
		and _count(noise, "float ping_pong(") == 1 and _count(noise, "int hash(") == 1 and _count(noise, "float lerp(") == 1)
	_check("sky_clouds.gdshaderinc includes the cover block, before cl_cirrus which stayed",
		inc.contains("#include \"%s\"" % P_COVER) and inc.find("#include \"%s\"" % P_COVER) < inc.find("vec3 cl_cirrus("))
	var names := ["cl_etage", "cl_sunlit_depression_deg", "cl_shell_t", "cl_n", "cl_b", "cl_cut_billow", "cl_keep", "cl_nk",
		"cl_cut", "cl_veil", "cl_aniso", "cl_cumulus", "cl_stratocumulus", "cl_stratus", "cl_nimbostratus", "cl_cellular",
		"cl_veil_sheet", "cl_opacity"]
	var once := true
	var in_cover := true
	var bad := PackedStringArray()
	var re := RegEx.new()
	for nm in names:
		re.compile("(?m)^(?:float|vec2|vec3|vec4|int) %s\\(" % nm)
		var total := re.search_all(sky).size() + re.search_all(inc).size() + re.search_all(cover).size() \
			+ re.search_all(noise).size() + re.search_all(mp).size()
		if total != 1:
			once = false
			bad.append("%s x%d" % [nm, total])
		if re.search_all(cover).size() != 1:
			in_cover = false
	_check("each moved cover function is defined exactly once across the sky files", once, ", ".join(bad))
	_check("...and in the cover include", in_cover)
	_check("cl_cirrus (it reads the cirrus uniforms) and clouds_layered stayed in the sky include",
		inc.contains("vec3 cl_cirrus(") and inc.contains("vec3 clouds_layered(") and not cover.contains("cl_cirrus("))
	_check("the cover include declares no uniform and includes nothing (the noise is the includer's job)",
		not cover.contains("\nuniform ") and not cover.contains("#include"))
	_check("the cover include still carries the mirrored ids the sky selftest parses",
		cover.contains("const int CL_GENUS_CC = 11;") and cover.contains("const float CL_EARTH_R_KM =") and cover.contains("int cl_etage( int genus )"))
	_check("the map shader includes the noise, then the cover (cl_* call single_value_cubic)",
		mp.find("#include \"%s\"" % P_NOISE) > 0 and mp.find("#include \"%s\"" % P_NOISE) < mp.find("#include \"%s\"" % P_COVER))
	_check("the cover include moved with its comments (the first lines are the slice header)", cover.begins_with("// F-042 slice 6a: the per-genus COVER functions"))
	_check("the sky include does not read the shadow map", not inc.contains("cloud_shadow"))
	_check("the sky shader does not read the shadow map", not sky.contains("cloud_shadow"))


func _test_readers() -> void:
	var all_ok := true
	var bad := PackedStringArray()
	for k in READERS.keys():
		var t := _txt(READERS[k])
		if not t.contains("#include \"%s\"" % P_READ) or t.count("cloud_light_at(") != 1:
			all_ok = false
			bad.append(k)
	_check("every reader includes the helper once and calls cloud_light_at once", all_ok, ", ".join(bad))
	var no_inst := true
	for p in [P_READ, P_MAP, READERS["terrain"]]:
		if _txt(p).contains("instance uniform"):
			no_inst = false
	_check("the helper, the map shader and the terrain body gained no instance uniform", no_inst)
	var inst_ok := true
	for k in ["foliage", "leaf_canopy", "impostor", "grass"]:
		var t := _txt(READERS[k])
		# Whatever instance uniforms a vegetation shader had, it still has no cloud_shadow one.
		for line in t.split("\n"):
			if line.contains("instance uniform") and line.contains("cloud_shadow"):
				inst_ok = false
	_check("no reader has a cloud shadow instance uniform", inst_ok)
	var fol := _txt(READERS["foliage"])
	var i_l := fol.find("void light()")
	var i_f := fol.find("void fragment()")
	var i_s := fol.find("cloud_light_at(")
	_check("foliage takes it on its albedo in fragment(), like the ground (not in light()), before the selection glow",
		i_l > 0 and i_f > i_l and i_s > i_f and i_s < fol.find("ALBEDO    = veg_hl_albedo(ALBEDO);"))
	var no_light := true
	for k in ["terrain", "leaf_canopy", "impostor", "grass"]:
		if _txt(READERS[k]).contains("void light("):
			no_light = false
	_check("no light() was added to a shader that had none", no_light)
	_check("terrain: both terrain shaders get it through the shared body",
		_txt("res://core/terrain/terrain_detail.gdshader").contains("terrain_detail_body.gdshaderinc")
		and _txt("res://core/terrain/terrain_detail_no_sdfgi.gdshader").contains("terrain_detail_body.gdshaderinc"))
	_check("every reader multiplies its albedo by the one factor (exactly 1.0 at strength 0)",
		_txt(READERS["terrain"]).contains("ALBEDO = col * cloud_light_at(v_world_pos);")
		and _txt(READERS["grass"]).contains("ALBEDO = fire_char_albedo(albedo, v_world_pos, 1.0, cloud_shadow_receive) * cloud_light_at(v_world_pos);")
		and _txt(READERS["leaf_canopy"]).contains("ALBEDO *= cloud_light_at(v_world_pos);")
		and _txt(READERS["foliage"]).contains("ALBEDO   *= cloud_light_at(v_world_pos);")
		and _txt(READERS["impostor"]).contains("ALBEDO *= cloud_light_at(v_origin);"))
	_check("the impostor reads the shadow at the tree's foot (v_origin), unshaded",
		_txt(READERS["impostor"]).contains("render_mode unshaded") and _txt(READERS["impostor"]).contains("varying vec3 v_origin;"))
	_check("the old per-reader constant is gone (the depth is the strength alone)", not _txt(P_READ).contains("CLOUD_SHADOW_K"))
	# A private world (the impostor bake, the Tune-look studio) must not take the map's shadow.
	var rd := _txt(P_READ)
	_check("the helper has a per-material switch and applies it before sampling",
		rd.contains("uniform float cloud_shadow_receive") and not rd.contains("instance uniform float cloud_shadow_receive")
		and rd.contains("cloud_shadow_params.w * cloud_shadow_receive"))
	_check("the impostor bake and the Tune-look studio switch the shadow off on their materials",
		_txt("res://vegetation/veg_impostor_baker.gd").contains("[\"cloud_shadow_receive\", 0.0]")
		and _txt("res://scenes/ui/vegetation_preview_editor.gd").contains("set_shader_parameter(\"cloud_shadow_receive\", 0.0)"))


func _test_wiring() -> void:
	var main := _txt("res://scenes/maps/main.gd")
	_check("Main makes the CloudShadowMap node beside CloudSky", main.contains("CloudShadowMap.new()")
		and main.find("CloudShadowMap.new()") > main.find("CloudSkyDriver.new()"))
	var i_f := main.find("func _compute_cloud_shadow_factor()")
	var i_c := main.find("csm.is_active()", i_f)
	_check("Main's dimmer returns 1.0 while the map is active, before it does any noise", i_f > 0 and i_c > i_f
		and i_c < main.find("_cloud_shadow_noise == null", i_f))
	_check("the old dimmer is untouched below the early return (cloud detail 0 keeps it)", main.contains("var shadow : float = smoothstep( 1.0 - coverage, 1.0 - coverage * 0.35, n )")
		and main.contains("var factor : float = 1.0 - shadow * cloud_shadow_strength * coverage"))
	var drv := load("res://core/env/cloud_sky_driver.gd") as GDScript
	var drv_node: Node = drv.new() if drv != null and drv.can_instantiate() else null
	_check("the driver hands out its pushed uniforms (empty before the first push)", drv_node != null
		and drv_node.call("pushed_uniforms") == {})
	if drv_node != null:
		drv_node.free()
	var map := load("res://core/env/cloud_shadow_map.gd") as GDScript
	_check("the map node script compiles and is instantiable", map != null and map.can_instantiate())
	var bench := _txt("res://tools/bench/gpu_toggle_bench.gd")
	_check("gpu_toggle_bench has the cloud_shadow_off toggle", bench.contains("\"cloud_shadow_off\"") and bench.contains("set_suspended(true)")
		and bench.contains("set_suspended(false)"))
	_check("the world check exists", FileAccess.file_exists("res://tools/checks/cloud_shadow_check.gd"))
