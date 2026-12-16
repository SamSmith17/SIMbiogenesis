class_name HouseReferencePanel
extends VBoxContainer

## The Photos tab of the House designer (F-057 slice 1.B): real street photos
## near a house (Mapillary, CC BY-SA, credited), ported from the Building
## Builder's Reference tab. Left-click a photo to take its colour for the walls,
## right-click for the roof; the designer turns `color_picked` into a look edit.
##
## The panel holds no spec. `set_centroid(xz)` says where the house is (site
## metres, +X east, -Z north). MapillaryService is an autoload, so it is found
## through the tree and the script still loads under --script.

signal color_picked(kind: String, col: Color)   ## "wall" or "roof"

const MAX_PHOTOS := 6
const RADIUS_M := 150.0

var _loader: Node = null
var _centroid := Vector2.INF
var _status: Label = null
var _list: VBoxContainer = null
var _thumbs: Dictionary = {}            ## photo id -> TextureRect
var _hooked: Node = null


func _init() -> void:
	name = "house_photos"
	add_theme_constant_override("separation", 6)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_status = Label.new()
	_status.name = "photos_status"
	_status.add_theme_font_size_override("font_size", UITheme.FONT_SM)
	_status.add_theme_color_override("font_color", UITheme.C_TEXT_S)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 8)
	scroll.add_child(_list)
	var attr := Label.new()
	attr.name = "photos_credit"
	attr.text = "Photos © Mapillary contributors, CC BY-SA 4.0"
	attr.add_theme_font_size_override("font_size", UITheme.FONT_XS)
	attr.add_theme_color_override("font_color", UITheme.C_TEXT_M)
	add_child(attr)


func _ready() -> void:
	_hook()


## The loader (the site's latitude and longitude for the photo index).
func bind(loader: Node) -> void:
	_loader = loader


## Where the house stands, in site metres. Vector2.INF = no house.
func set_centroid(xz: Vector2) -> void:
	_centroid = xz


func status_text() -> String:
	return _status.text if _status != null else ""


func thumb_count() -> int:
	return _thumbs.size()


func _service() -> Node:
	return get_node_or_null("/root/MapillaryService")


func _hook() -> void:
	var svc := _service()
	if svc == null or svc == _hooked:
		return
	_hooked = svc
	var attr := get_node_or_null("photos_credit") as Label
	if attr != null and svc.has_method("attribution"):
		attr.text = str(svc.call("attribution"))
	svc.connect("thumb_ready", _on_thumb_ready)
	svc.connect("photo_index_ready", func(_tag: String, _photos: Array) -> void:
		if is_visible_in_tree():
			refresh())


## Lists the photos near the house; asks for the index first when there is none.
func refresh() -> void:
	for child in _list.get_children():
		child.queue_free()
	_thumbs.clear()
	var svc := _service()
	if svc == null:
		_status.text = "The photo service is not available."
		return
	_hook()
	if not bool(svc.call("is_configured")):
		_status.text = "No Mapillary token. Add to user://terrain_config.cfg:\n[mapillary]\naccess_token=MLY|…\n(free token: mapillary.com/developer)"
		return
	if _centroid == Vector2.INF:
		_status.text = "Open a house to see nearby street photos."
		return
	if int(svc.call("photo_count")) == 0:
		_status.text = "Loading photo index …"
		var lat := float(_loader.get("_lat")) if _loader != null else 0.0
		var lon := float(_loader.get("_lon")) if _loader != null else 0.0
		if lat != 0.0 or lon != 0.0:
			svc.call("request_photo_index", lat, lon, 1500.0, "site")
		return
	var near: Array = svc.call("photos_near", _centroid.x, _centroid.y, RADIUS_M)
	if near.is_empty():
		_status.text = "No street photos within 150 m of this house."
		return
	_status.text = I18n.f("{near} nearby: click for the wall colour, right-click for the roof colour",
		{"near": UiText.count(mini(near.size(), MAX_PHOTOS), "street photo")})
	for i in mini(near.size(), MAX_PHOTOS):
		var photo: Dictionary = near[i]
		var id := str(photo.get("id", ""))
		var card := VBoxContainer.new()
		_list.add_child(card)
		var tex_rect := TextureRect.new()
		tex_rect.name = "photo_%s" % id
		tex_rect.custom_minimum_size = Vector2(300, 170)
		tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tex_rect.gui_input.connect(_on_thumb_input.bind(tex_rect))
		card.add_child(tex_rect)
		_thumbs[id] = tex_rect
		var cap := HBoxContainer.new()
		card.add_child(cap)
		var lbl := Label.new()
		lbl.text = "%.0f m %s" % [float(photo.get("dist_m", 0.0)),
			bearing_label(_centroid, Vector2(float(photo.get("x_m", 0.0)), float(photo.get("z_m", 0.0))))]
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cap.add_child(lbl)
		var open_btn := Button.new()
		open_btn.text = "Open"
		open_btn.add_theme_font_size_override("font_size", 11)
		open_btn.pressed.connect(func() -> void:
			OS.shell_open("https://www.mapillary.com/app/?pKey=%s&focus=photo" % id))
		cap.add_child(open_btn)
		svc.call("request_thumb", id, str(photo.get("thumb_url", "")))


func _on_thumb_ready(id: String, tex: ImageTexture) -> void:
	var tr: TextureRect = _thumbs.get(id)
	if tr != null and is_instance_valid(tr):
		tr.texture = tex


## Eyedropper: the clicked pixel of a photo, left = walls, right = roof.
func _on_thumb_input(event: InputEvent, tex_rect: TextureRect) -> void:
	if not (event is InputEventMouseButton) or not event.pressed:
		return
	var mb := event as InputEventMouseButton
	if mb.button_index != MOUSE_BUTTON_LEFT and mb.button_index != MOUSE_BUTTON_RIGHT:
		return
	if tex_rect.texture == null:
		return
	var img := tex_rect.texture.get_image()
	if img == null:
		return
	var size := tex_rect.size
	var px := Vector2i(clampi(int(mb.position.x / maxf(size.x, 1.0) * img.get_width()), 0, img.get_width() - 1),
		clampi(int(mb.position.y / maxf(size.y, 1.0) * img.get_height()), 0, img.get_height() - 1))
	var c := img.get_pixelv(px)
	c.a = 1.0
	color_picked.emit("wall" if mb.button_index == MOUSE_BUTTON_LEFT else "roof", c)


## "NE", "S" ...: where `to` lies from `from` (+X east, -Z north).
static func bearing_label(from: Vector2, to: Vector2) -> String:
	var ang := rad_to_deg(atan2(to.x - from.x, -(to.y - from.y)))
	ang = fmod(ang + 360.0, 360.0)
	var dirs := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	return dirs[int(round(ang / 45.0)) % 8]
