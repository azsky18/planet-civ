extends Control
## 임시 시작 화면: 게임 시작 / 맵 테스트 / 종료

const BUILD_SCRIPT := preload("res://scripts/main.gd")
const SaveStore := preload("res://scripts/save_store.gd")

var _box: VBoxContainer
var _load_box: VBoxContainer
var _btn_style: StyleBoxFlat
var _btn_hover: StyleBoxFlat
var _font_body: Font


func _ready() -> void:
	# 스크린샷 점검용: --game 이면 게임, 다른 -- 인자가 있으면 예전처럼 맵 테스트로 바로 간다
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.has("--game"):
		_go.call_deferred("res://game.tscn")
		return
	if args.size() > 0 and not args.has("--menu") and not args.has("--loadmenu"):
		_go.call_deferred("res://map_test.tscn")
		return
	_build()
	if args.has("--loadmenu"):
		_show_load(true)
	var shot: String = ""
	for a in args:
		if a.begins_with("--shot="):
			shot = a.substr(7)
	if shot != "":
		for _f in 6:
			await get_tree().process_frame
		get_viewport().get_texture().get_image().save_png(shot)
		get_tree().quit()


func _go(path: String) -> void:
	get_tree().change_scene_to_file(path)


func _build() -> void:
	var font_body: Font = load("res://fonts/NanumGothic-Regular.ttf")
	var font_title: Font = load("res://fonts/NanumMyeongjo-ExtraBold.ttf")
	var bg := ColorRect.new()
	bg.color = Color("0b0f17")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var glow := ColorRect.new()
	glow.set_anchors_preset(Control.PRESET_FULL_RECT)
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
void fragment() {
	vec2 p = UV - vec2(0.5, 0.62);
	p.x *= 1.78;
	float d = length(p);
	float planet = smoothstep(0.30, 0.295, d);
	float rim = smoothstep(0.36, 0.30, d) * (1.0 - planet);
	vec3 col = mix(vec3(0.05, 0.08, 0.13), vec3(0.13, 0.22, 0.33), planet * (0.6 + 0.4 * (0.5 - p.y)));
	col += vec3(0.25, 0.45, 0.7) * rim * 0.35;
	COLOR = vec4(col, 1.0);
}
"""
	var sm := ShaderMaterial.new()
	sm.shader = sh
	glow.material = sm
	add_child(glow)

	var box := VBoxContainer.new()
	_box = box
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.custom_minimum_size = Vector2(360, 0)
	box.position = Vector2(-180, -210)
	box.add_theme_constant_override("separation", 14)
	add_child(box)
	var title := Label.new()
	title.text = "행성 문명"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_override("font", font_title)
	title.add_theme_font_size_override("font_size", 54)
	title.add_theme_color_override("font_color", Color("c9a75a"))
	box.add_child(title)
	var sub := Label.new()
	sub.text = "수렵채집 시대 시제품"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_font_override("font", font_body)
	sub.add_theme_font_size_override("font_size", 16)
	sub.add_theme_color_override("font_color", Color("9a917e"))
	box.add_child(sub)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 18)
	box.add_child(gap)

	var btn := StyleBoxFlat.new()
	btn.bg_color = Color(0.075, 0.085, 0.10, 0.82)
	btn.border_color = Color(0.79, 0.65, 0.35, 0.45)
	btn.set_border_width_all(1)
	btn.set_corner_radius_all(2)
	btn.set_content_margin_all(11)
	var btn_h := btn.duplicate() as StyleBoxFlat
	btn_h.bg_color = Color(0.13, 0.145, 0.165, 0.92)
	btn_h.border_color = Color("c9a75a")
	_btn_style = btn
	_btn_hover = btn_h
	_font_body = font_body
	var latest: String = SaveStore.latest()
	if latest != "":
		var cont := _menu_button("이어하기", func(): _load_slot(latest))
		cont.tooltip_text = SaveStore.SLOT_NAMES[latest] + " · " + SaveStore.describe(SaveStore.header(latest))
		box.add_child(cont)
	box.add_child(_menu_button("새 게임", func(): _go("res://game.tscn")))
	var lb := _menu_button("불러오기", func(): _show_load(true))
	lb.disabled = latest == ""
	box.add_child(lb)
	box.add_child(_menu_button("맵 테스트", func(): _go("res://map_test.tscn")))
	box.add_child(_menu_button("종료", func(): get_tree().quit()))

	# 불러오기 목록 (처음에는 숨김)
	_load_box = VBoxContainer.new()
	_load_box.set_anchors_preset(Control.PRESET_CENTER)
	_load_box.custom_minimum_size = Vector2(560, 0)
	_load_box.position = Vector2(-280, -150)
	_load_box.add_theme_constant_override("separation", 10)
	_load_box.visible = false
	add_child(_load_box)

	var build := Label.new()
	build.text = "빌드: " + BUILD_SCRIPT.BUILD
	build.add_theme_font_override("font", font_body)
	build.add_theme_font_size_override("font_size", 12)
	build.add_theme_color_override("font_color", Color("6f6a60"))
	build.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	build.position = Vector2(16, -30)
	add_child(build)


func _menu_button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_override("font", _font_body)
	b.add_theme_font_size_override("font_size", 19)
	b.add_theme_stylebox_override("normal", _btn_style)
	b.add_theme_stylebox_override("hover", _btn_hover)
	b.add_theme_stylebox_override("pressed", _btn_hover)
	b.add_theme_stylebox_override("disabled", _btn_style)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.add_theme_color_override("font_color", Color("e4dccb"))
	b.add_theme_color_override("font_hover_color", Color("fff6e0"))
	b.add_theme_color_override("font_disabled_color", Color("5d584f"))
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	return b


func _load_slot(slot: String) -> void:
	Engine.set_meta(SaveStore.PENDING_KEY, slot)
	_go("res://game.tscn")


func _show_load(on: bool) -> void:
	_box.visible = not on
	_load_box.visible = on
	if not on:
		return
	for c in _load_box.get_children():
		c.queue_free()
	var t := Label.new()
	t.text = "불러오기"
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t.add_theme_font_override("font", load("res://fonts/NanumMyeongjo-ExtraBold.ttf"))
	t.add_theme_font_size_override("font_size", 30)
	t.add_theme_color_override("font_color", Color("c9a75a"))
	_load_box.add_child(t)
	for slot in SaveStore.SLOTS:
		var h: Dictionary = SaveStore.header(slot)
		var b := _menu_button("%s   ·   %s" % [SaveStore.SLOT_NAMES[slot], SaveStore.describe(h)], func(): _load_slot(slot))
		b.add_theme_font_size_override("font_size", 16)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.disabled = h.is_empty()
		_load_box.add_child(b)
	_load_box.add_child(_menu_button("돌아가기", func(): _show_load(false)))


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE and _load_box != null and _load_box.visible:
		_show_load(false)
