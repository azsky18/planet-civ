extends "res://scripts/main.gd"
## 게임: 채집 → 인구 상승 → 사냥 → 인구 상승 순환을 직접 해 보는 화면.
## 행성, 카메라, 타일 정보는 맵 테스트(main.gd)의 것을 그대로 쓰고, 그 위에 유닛과 야영지를 얹는다.

## class_name 대신 preload: 에디터가 전역 클래스 목록을 아직 갱신하지 않은 PC 에서도 바로 실행되도록
const GameRules := preload("res://scripts/game_rules.gd")
const SaveStore := preload("res://scripts/save_store.gd")

var rules: GameRules
var marks := Node3D.new()
var sel_mi := MeshInstance3D.new()
var path_mi := MeshInstance3D.new()
var sel_unit: GameRules.Unit = null
var sel_camp: GameRules.Camp = null
var sel_farm: GameRules.Farm = null
var range_mi := MeshInstance3D.new()   # 고른 야영지의 범위

var _unit_nodes := {}            # unit id -> Node3D
var _res_nodes := {}             # tile -> [Node3D, Label3D, 마지막 양]
var _font_bold: Font
var _tag_nodes := {}             # 칸 -> Label3D (야영지·부족민 이름표)
var _mats := {}
var _labels: Array = []          # 깊이 검사를 끈 글자와 체력 막대 (뒤쪽 숨김 대상)
var _token_mesh: Mesh
var _res_mesh: Mesh
var _camp_sig: String = "[]"

# HUD
var turn_lbl := Label.new()
var pop_lbl := Label.new()
var econ_lbl := Label.new()
var research_panel: PanelContainer
var food_panel: PanelContainer
var food_list := VBoxContainer.new()
var research_list := VBoxContainer.new()
var log_lbl := Label.new()
var sel_title := Label.new()
var sel_body := RichTextLabel.new()
var sel_buttons := HBoxContainer.new()
var msg_lbl := Label.new()
var over_lbl := Label.new()
var help_panel: PanelContainer
var save_panel: PanelContainer
var save_list := VBoxContainer.new()
var seed_now: int = 0
var info_panel: PanelContainer
var log_panel := PanelContainer.new()
var hp_row := HBoxContainer.new()
var end_btn: Button
var banner_layer := Control.new()
var _banners := {}               # 칸 -> 야영지 배너 (2D)
var shot_wait: float = 0.0
var fight_shots: String = ""   # 점검용: 합마다 화면을 이 경로(%d 포함)로 저장
var _fight_shot_n: int = 0


func _ready() -> void:
	font_body = load("res://fonts/NanumGothic-Regular.ttf")
	font_title = load("res://fonts/NanumMyeongjo-ExtraBold.ttf")
	_font_bold = load("res://fonts/NanumGothic-Bold.ttf")
	_setup_scene()
	add_child(marks)
	_setup_rings()
	_setup_ui()
	var seed_v: int = randi() % 1000000
	var shot: String = ""
	var script_steps: Array = []
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seed="):
			seed_v = int(a.substr(7))
		elif a.begins_with("--shot="):
			shot = a.substr(7)
		elif a.begins_with("--dist="):
			dist = float(a.substr(7))
			dist_target = dist
		elif a.begins_with("--fightshots="):
			fight_shots = a.substr(13)
		elif a.begins_with("--wait="):
			shot_wait = float(a.substr(7))
		elif a.begins_with("--play="):
			script_steps = Array(a.substr(7).split(","))
	await get_tree().process_frame
	# 처음 화면이나 게임 안에서 불러오기를 골랐으면 그 세이브로 시작한다
	var pending: String = ""
	if Engine.has_meta(SaveStore.PENDING_KEY):
		pending = Engine.get_meta(SaveStore.PENDING_KEY)
		Engine.remove_meta(SaveStore.PENDING_KEY)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--load="):
			pending = a.substr(7)
	var loaded := false
	if pending != "":
		var data: Dictionary = SaveStore.read(pending)
		if data.is_empty():
			_say("세이브를 읽지 못해 새 게임을 시작합니다.")
		else:
			loaded = await _new_game(int(data["header"]["seed"]), data["body"])
			if loaded:
				_say("%s 불러왔습니다." % GameRules.josa(SaveStore.SLOT_NAMES.get(pending, pending), "을"))
	if not loaded:
		await _new_game(seed_v)
	for s in script_steps:
		_scripted(s)
	_update_camera()
	if shot != "":
		if shot_wait > 0.0:
			await get_tree().create_timer(shot_wait).timeout
		for _f in 10:
			await get_tree().process_frame
		get_viewport().get_texture().get_image().save_png(shot)
		get_tree().quit()


## 스크린샷 점검용 동작 (--play=camp,next,gather,end,hunt ...)
func _scripted(s: String) -> void:
	match s:
		"camp":
			_act_camp()
		"end":
			_end_turn()
		"hurt":
			# 체력 막대 점검용
			if sel_unit != null:
				sel_unit.hp = maxi(sel_unit.hp - 1, 1)
				_after_action()
		"fight":
			# 전투 연출 점검용: 곁에 들소를 두고 공격한다
			if sel_unit != null:
				for j in rules.neighbors(sel_unit.tile):
					if rules.is_land(j) and rules.unit_at(j) == null and rules.camp_at(j) == null:
						rules.spawn("bison", j)
						_sync_marks()
						_order(j)
						break
		"inspect":
			# 칸 정보 점검용: 가까운 동물 칸을 고정해서 보여 준다
			if sel_unit != null:
				var near3: Dictionary = rules.within(sel_unit.tile, 4)
				for j in near3:
					if rules.animal_at(j) != null:
						selected = j
						_update_info()
						break
		"next":
			_select_next()
		"agri":
			# 점검용: 농업을 바로 안다
			if not rules.has_tech("agriculture"):
				rules.techs.append("agriculture")
			_refresh_hud()
		"research":
			_toggle_research()
		"foodpanel":
			_toggle_food()
		"crowd":
			# 점검용: 첫 야영지 인구를 제한 넘게
			if not rules.camps.is_empty():
				rules.camps[0].pop = 5
				_select_camp(rules.camps[0])
				_after_action()
		"farm":
			# 야영지 곁 빈 칸으로 한 칸 옮겨 농지를 세운다
			if sel_unit != null and not rules.camps.is_empty():
				var ct: int = rules.camps[0].tile
				for j in rules.neighbors(ct):
					if rules.is_land(j) and rules.unit_at(j) == null and TileLayers.can_build(gen, j, TileLayers.Struct.FARM):
						rules._move_to(sel_unit, j)
						_act_farm()
						break
		"selcamp":
			if not rules.camps.is_empty():
				_select_camp(rules.camps[0])
		"save":
			_save_to("quick")
		"savepanel":
			_toggle_save_panel()
		"gather":
			_act_gather()
		"release":
			if not rules.camps.is_empty():
				_select_camp(rules.camps[0])
				_act_release()
		"food":
			# 가장 가까운 땅 위 식량 칸으로 보낸다
			if sel_unit != null:
				var near: Dictionary = rules.within(sel_unit.tile, 3)
				var best: int = -1
				for j in near:
					if rules.is_land(j) and rules.res_kind[j] != GameRules.Res.NONE and near[j] > 0:
						if best < 0 or near[j] < near[best]:
							best = j
				if best >= 0:
					_order(best)
		"hunt":
			if sel_unit != null:
				var near2: Dictionary = rules.within(sel_unit.tile, 5)
				for j in near2:
					var a: GameRules.Unit = rules.animal_at(j)
					if a != null and a.side() == GameRules.Side.PREY:
						_order(j)
						break


## save 가 있으면 같은 시드로 세계를 만든 뒤 저장된 상태를 되살린다. 되살렸으면 true.
func _new_game(seed_v: int, save: Dictionary = {}) -> bool:
	busy = true
	msg_lbl.text = "세계를 만드는 중..."
	await get_tree().process_frame
	hs = HexSphere.new()
	hs.build(6)
	view.hs = hs
	gen = WorldGen.new()
	gen.seed_value = seed_v
	gen.generate(hs)
	view.gen = gen
	current_level = 6
	seed_now = seed_v
	rules = GameRules.new()
	var restored := false
	if not save.is_empty():
		var why: String = rules.load_save(gen, save.get("rules", {}))
		if why == "":
			restored = true
		else:
			push_warning("세이브 불러오기 실패: " + why)
			rules = GameRules.new()
	if not restored:
		rules.setup(gen, seed_v)
	view.rebuild()
	view.recolor()
	_make_meshes()
	_sync_marks(true)
	_look_at_tile(rules.start_tile)
	dist = 1.16
	dist_target = 1.16

	if restored:
		var cam: Dictionary = save.get("camera", {})
		yaw = float(cam.get("yaw", yaw))
		pitch = float(cam.get("pitch", pitch))
		dist = float(cam.get("dist", dist))
		dist_target = dist

	_update_camera()
	busy = false
	msg_lbl.text = "시드 %d" % seed_v
	_select_next()
	_refresh_hud()
	return restored


# ---------------------------------------------------------------- 저장·불러오기

func _save_to(slot: String, quiet: bool = false) -> bool:
	if rules == null or busy:
		return false
	var header := {"seed": seed_now, "turn": rules.turn, "pop": rules.population(), "build": BUILD.split(" ")[0]}
	var body := {"rules": rules.to_save(), "camera": {"yaw": yaw, "pitch": pitch, "dist": dist_target}}
	var err: String = SaveStore.write(slot, header, body)
	if err != "":
		_say("저장하지 못했습니다: " + err)
		return false
	if not quiet:
		_say("%s에 저장했습니다 (%d턴)." % [SaveStore.SLOT_NAMES.get(slot, slot), rules.turn])
	if save_panel != null and save_panel.visible:
		_fill_save_list()
	return true


## 장면을 새로 열어 깨끗한 상태에서 불러온다 (지도 위 표시를 하나하나 지우지 않아도 된다).
func _load_from(slot: String) -> void:
	if busy:
		return
	if SaveStore.header(slot).is_empty():
		_say("%s 비어 있습니다." % GameRules.josa(SaveStore.SLOT_NAMES.get(slot, slot), "은"))
		return
	Engine.set_meta(SaveStore.PENDING_KEY, slot)
	get_tree().change_scene_to_file("res://game.tscn")


func _toggle_save_panel() -> void:
	save_panel.visible = not save_panel.visible
	if save_panel.visible:
		help_panel.visible = false
		_fill_save_list()


func _fill_save_list() -> void:
	for c in save_list.get_children():
		c.queue_free()
	for slot in SaveStore.SLOTS:
		var h: Dictionary = SaveStore.header(slot)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		save_list.add_child(row)
		var name_l := Label.new()
		name_l.text = SaveStore.SLOT_NAMES[slot]
		name_l.custom_minimum_size = Vector2(86, 0)
		name_l.add_theme_color_override("font_color", UI_GOLD)
		row.add_child(name_l)
		var desc := Label.new()
		desc.text = SaveStore.describe(h)
		desc.custom_minimum_size = Vector2(300, 0)
		desc.add_theme_font_size_override("font_size", 13)
		desc.add_theme_color_override("font_color", UI_TEXT if not h.is_empty() else UI_MUTED)
		row.add_child(desc)
		# 자동 저장 칸은 턴을 마칠 때마다 게임이 쓰므로 손으로 저장하지 않는다
		var sb := _button("저장", func(): _save_to(slot), slot != "auto" and not rules.game_over)
		sb.custom_minimum_size = Vector2(64, 0)
		row.add_child(sb)
		var lb := _button("불러오기", func(): _load_from(slot), not h.is_empty())
		lb.custom_minimum_size = Vector2(80, 0)
		row.add_child(lb)


# ---------------------------------------------------------------- 화면 구성

func _setup_rings() -> void:
	for mi in [sel_mi, path_mi, range_mi]:
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color("ffe27a") if mi == sel_mi else (Color(1, 1, 1, 0.8) if mi == path_mi else Color(0.55, 0.85, 1.0, 0.95))
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.no_depth_test = false
		mi.material_override = m
		add_child(mi)


func _make_meshes() -> void:
	var s: float = hs.spacing
	var body := CylinderMesh.new()
	body.top_radius = s * 0.07
	body.bottom_radius = s * 0.16
	body.height = s * 0.34
	body.radial_segments = 12
	_token_mesh = body
	var disc := CylinderMesh.new()
	disc.top_radius = s * 0.1
	disc.bottom_radius = s * 0.12
	disc.height = s * 0.04
	disc.radial_segments = 6
	_res_mesh = disc


func _mat(c: Color) -> StandardMaterial3D:
	var key: String = c.to_html()
	if not _mats.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = c
		m.roughness = 0.7
		_mats[key] = m
	return _mats[key]


func _ground(tile: int) -> Vector3:
	var c: Vector3 = hs.centers[tile]
	var p: Vector3 = view.surface_point(c, tile)
	var r: float = maxf(p.length(), 1.0)
	if gen.is_lake[tile] == 1:
		r = maxf(r, view.lake_level(tile))
	return c * r


func _frame(pos: Vector3) -> Transform3D:
	var up: Vector3 = pos.normalized()
	var ref: Vector3 = Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT
	var x: Vector3 = ref.cross(up).normalized()
	var z: Vector3 = x.cross(up).normalized()
	return Transform3D(Basis(x, up, z), pos)


## 지도 위 글자: 문명 시리즈처럼 작고 차분하게. 얇은 어두운 외곽선만 두른다.
func _label(text: String, col: Color, size: int, range_end: float, font: Font = null) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font = font if font != null else font_body
	l.font_size = size
	l.outline_size = 8
	l.outline_modulate = Color(0.07, 0.06, 0.04, 0.95)
	l.modulate = col
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.fixed_size = true
	l.pixel_size = 0.0009
	l.double_sided = true
	l.visibility_range_end = range_end
	# 강, 격자, 물, 다른 그림에 가려 글자가 끊기지 않게 깊이 검사를 끄고 맨 나중에 그린다.
	# 대신 행성 뒤쪽에 있는 글자는 _process 에서 숨긴다.
	l.no_depth_test = true
	l.render_priority = 20
	l.outline_render_priority = 19
	l.set_meta("on", true)
	_labels.append(l)
	return l


func _unit_color(u: GameRules.Unit) -> Color:
	match u.side():
		GameRules.Side.PLAYER:
			return Color("3d7be0")
		GameRules.Side.PREY:
			return Color("8fbf4a")
	return Color("d2452f")


var _hp_tex := {}
var _res_tex := {}

## 채집 식량 그림: art/tiles/resource/ 의 이름.svg (같은 이름의 PNG 가 있으면 그것). 256px, 바닥 점 (128,244).
## 그림을 바꾸려면 파일만 바꾸면 된다. 만드는 스크립트는 art/tools/gen_resources.py.
const RES_ART := ["", "wheat", "rice", "berry", "fish", "shell"]


func _res_icon(r: int) -> Texture2D:
	if _res_tex.has(r):
		return _res_tex[r]
	var path: String = ""
	for e in TileArt.scan("resource"):
		if e[0] == RES_ART[r]:
			path = e[1]
	var img: Image = TileArt.Atlas.load_image(path, 256) if path != "" else null
	if img == null:
		img = Image.create(4, 4, false, Image.FORMAT_RGBA8)
		img.fill(GameRules.RES_COLORS[r])
	img.generate_mipmaps()
	var t := ImageTexture.create_from_image(img)
	_res_tex[r] = t
	return t


## 야생동물 그림: art/tiles/animal/ 의 종류이름.svg (같은 이름의 PNG 가 있으면 그것). 256px, 오른쪽을 보는 옆모습,
## 바닥 점 (128,244). 만드는 스크립트는 art/tools/gen_animals.py. 그림이 없으면 색 네모로 대신한다.
## 종류마다 칸 너비에 대한 그림 크기 (큰 짐승은 크게)
const ANIMAL_SIZE := {"deer": 0.78, "bison": 0.9, "boar": 0.68, "wolf": 0.72, "bear": 0.88, "tiger": 0.82}
var _animal_tex := {}


func _animal_icon(kind: String) -> Texture2D:
	if _animal_tex.has(kind):
		return _animal_tex[kind]
	var path: String = ""
	for e in TileArt.scan("animal"):
		if e[0] == kind:
			path = e[1]
	var img: Image = TileArt.Atlas.load_image(path, 256) if path != "" else null
	if img == null:
		img = Image.create(4, 4, false, Image.FORMAT_RGBA8)
		img.fill(Color("8fbf4a") if GameRules.KINDS[kind]["side"] == GameRules.Side.PREY else Color("d2452f"))
	img.generate_mipmaps()
	var t := ImageTexture.create_from_image(img)
	_animal_tex[kind] = t
	return t


func _animal_sprite(u: GameRules.Unit) -> Sprite3D:
	var sp := Sprite3D.new()
	sp.name = "body"
	sp.texture = _animal_icon(u.kind)
	sp.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sp.pixel_size = hs.spacing * float(ANIMAL_SIZE.get(u.kind, 0.75)) / 256.0
	sp.offset = Vector2(0, 128 - 12)   # 그림의 바닥 점이 땅에 닿게
	sp.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	sp.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	sp.shaded = false
	sp.position = Vector3(0, hs.spacing * 0.01, 0)
	sp.visibility_range_end = 1.2
	# 처음에는 반반 좌우를 섞어 세운다. 움직이면 가는 쪽을 본다.
	sp.flip_h = u.id % 2 == 1
	return sp


## 동물 그림이 화면에서 a 에서 b 쪽을 보게 한다 (그림은 오른쪽을 본다).
func _face(node: Node3D, a: Vector3, b: Vector3) -> void:
	var sp := node.get_node_or_null("body") as Sprite3D
	if sp == null or cam == null:
		return
	var dx: float = cam.unproject_position(marks.to_global(b)).x - cam.unproject_position(marks.to_global(a)).x
	if absf(dx) > 0.5:
		sp.flip_h = dx < 0.0


## 체력 막대 그림: 칸 하나가 체력 1. 남은 체력은 초록, 잃은 체력은 빨강, 위에서부터 잃는다.
func _hp_texture(hp: int, full: int) -> ImageTexture:
	var key: String = "%d/%d" % [hp, full]
	if _hp_tex.has(key):
		return _hp_tex[key]
	var seg_h: int = 7
	var w: int = 7
	var h: int = full * seg_h + 1
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.05, 0.04, 0.03, 0.9))
	for k in full:
		# k = 0 이 맨 아래 칸
		var col: Color = Color("3fcf4a") if k < hp else Color("e8382a")
		var y1: int = h - 1 - k * seg_h
		for y in range(y1 - seg_h + 1, y1):
			for x in range(1, w - 1):
				img.set_pixel(x, y, col)
	var t := ImageTexture.create_from_image(img)
	_hp_tex[key] = t
	return t


## 문명3 처럼 공격/방어/이동력
static func stat_text(u: GameRules.Unit) -> String:
	return "%d/%d/%d" % [u.info()["a"], u.info()["d"], u.info()["mp"]]


func _unit_text(u: GameRules.Unit) -> String:
	var t: String = "%s %s" % [u.name(), stat_text(u)]
	if u.carry > 0:
		t += " 식량 %d" % u.carry
	return t


## 규칙 상태에 맞춰 표식을 만들거나 옮기거나 지운다.
func _sync_marks(full: bool = false, keep: Dictionary = {}) -> void:
	var alive := {}
	var stack := {}
	for u in rules.units:
		alive[u.id] = true
		var node: Node3D = _unit_nodes.get(u.id)
		if node == null:
			node = Node3D.new()
			if u.side() == GameRules.Side.PLAYER:
				var mi := MeshInstance3D.new()
				mi.mesh = _token_mesh
				mi.material_override = _mat(_unit_color(u))
				mi.position = Vector3(0, hs.spacing * 0.12, 0)
				mi.visibility_range_end = 1.2
				mi.name = "body"
				node.add_child(mi)
			else:
				node.add_child(_animal_sprite(u))
			if u.side() == GameRules.Side.PLAYER:
				var head := MeshInstance3D.new()
				var sp := SphereMesh.new()
				sp.radius = hs.spacing * 0.08
				sp.height = hs.spacing * 0.16
				head.mesh = sp
				head.material_override = _mat(Color("f0d6a8"))
				head.position = Vector3(0, hs.spacing * 0.33, 0)
				head.visibility_range_end = 1.2
				node.add_child(head)
			if u.side() != GameRules.Side.PLAYER:
				var col: Color = Color("d9d0b8") if u.side() == GameRules.Side.PREY else Color("e3a493")
				var lbl := _label("", col, 16, 0.32)
				# 그림 머리 위에
				lbl.offset = Vector2(0, 10)
				lbl.position = Vector3(0, hs.spacing * float(ANIMAL_SIZE.get(u.kind, 0.75)) * 0.94, 0)
				lbl.name = "label"
				node.add_child(lbl)
			var bar := Sprite3D.new()
			bar.name = "hp"
			bar.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			bar.fixed_size = true
			bar.pixel_size = 0.0017
			bar.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
			bar.no_depth_test = true
			bar.render_priority = 21
			bar.shaded = false
			bar.position = Vector3(0, hs.spacing * 0.2, 0)
			# 문명3 처럼 유닛 왼쪽에 세로 체력 막대 (화면 기준으로 왼쪽에 붙도록 픽셀 오프셋)
			bar.offset = Vector2(-11, 2) if u.side() == GameRules.Side.PLAYER else Vector2(-17, 2)
			bar.visibility_range_end = 0.6 if u.side() == GameRules.Side.PLAYER else 0.32
			if u.side() != GameRules.Side.PLAYER:
				# 동물 그림은 확대에 따라 크기가 바뀌므로 막대도 세상 크기로 두고 그림 왼쪽 가장자리에 붙인다
				var sz: float = float(ANIMAL_SIZE.get(u.kind, 0.75))
				bar.fixed_size = false
				bar.pixel_size = hs.spacing * 0.011
				bar.position = Vector3(0, hs.spacing * sz * 0.36, 0)
				bar.offset = Vector2(-sz * 32.0, 0)
			bar.set_meta("on", true)
			node.add_child(bar)
			_labels.append(bar)
			node.set_meta("kind", u.kind)
			marks.add_child(node)
			_unit_nodes[u.id] = node
		(node.get_node("hp") as Sprite3D).texture = _hp_texture(u.hp, int(u.info()["hp"]))
		var k: int = stack.get(u.tile, 0)
		stack[u.tile] = k + 1
		var tf: Transform3D = _frame(_ground(u.tile))
		if k > 0:
			var ang: float = k * 2.1
			tf.origin += (tf.basis.x * cos(ang) + tf.basis.z * sin(ang)) * hs.spacing * 0.3
		if u.side() != GameRules.Side.PLAYER and node.get_meta("tile", -1) != u.tile:
			if node.get_meta("tile", -1) >= 0:
				_face(node, node.position, tf.origin)
			node.set_meta("tile", u.tile)
		node.transform = tf
		if u.side() != GameRules.Side.PLAYER:
			(node.get_node("label") as Label3D).text = _unit_text(u)
	for id in _unit_nodes.keys():
		if not alive.has(id) and not keep.has(id):
			_unit_nodes[id].queue_free()
			_unit_nodes.erase(id)
	# 채집 식량: 칸 가운데에 그림으로만 보여 준다 (남은 양은 칸을 클릭하면 오른쪽 정보 창에)
	for i in gen.n:
		var r: int = rules.res_kind[i]
		if r == GameRules.Res.NONE:
			continue
		var amt: int = rules.res_amt[i]
		var entry: Array = _res_nodes.get(i, [])
		if entry.is_empty():
			var icon := Sprite3D.new()
			icon.texture = _res_icon(r)
			icon.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			# 칸 너비의 절반쯤 되는 크기로, 그림의 바닥 점이 칸 가운데 땅에 닿게 세운다
			icon.pixel_size = hs.spacing * 0.62 / 256.0
			icon.offset = Vector2(0, 128 - 12)
			icon.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
			icon.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			icon.shaded = false
			icon.visibility_range_end = 0.9
			var tf: Transform3D = _frame(_ground(i))
			icon.position = tf.origin + tf.basis.y * hs.spacing * 0.01
			marks.add_child(icon)
			entry = [icon, -1]
			_res_nodes[i] = entry
		if entry[1] != amt or full:
			entry[1] = amt
			# 다 쓴 자원은 흐리게
			(entry[0] as Sprite3D).modulate = Color(1, 1, 1, 1) if amt > 0 else Color(0.6, 0.6, 0.6, 0.45)
			(entry[0] as Sprite3D).alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD if amt > 0 else SpriteBase3D.ALPHA_CUT_DISABLED
	# 야영지와 부족민이 있는 칸: 이름표 하나에 모아 쓴다 (겹치지 않게)
	var tags := {}
	_sync_banners()
	for u in rules.player_units():
		if not tags.has(u.tile):
			tags[u.tile] = []
	for f in rules.farms:
		tags[f.tile] = ["농지 · %s" % ("일꾼 1" if f.pop > 0 else "빈 곳")]
	for t in tags:
		var ps: Array = rules.players_at(t)
		if not ps.is_empty():
			var carry: int = 0
			var hurt: int = 0
			for u in ps:
				carry += u.carry
				hurt += int(u.info()["hp"]) - u.hp
			var line: String = ("부족민 " if ps.size() == 1 else "부족민 ×%d " % ps.size()) + stat_text(ps[0])
			if carry > 0:
				line += " · 식량 %d" % carry
			tags[t].append(line)
		var r2: int = rules.res_kind[t]
	for t in _tag_nodes.keys():
		if not tags.has(t):
			_tag_nodes[t].queue_free()
			_tag_nodes.erase(t)
	for t in tags:
		var lbl: Label3D = _tag_nodes.get(t)
		if lbl == null:
			lbl = _label("", Color("e6e8ea"), 16, 1.0)
			# 칸 가운데에서 화면 아래쪽으로 늘어지게 (문명 시리즈의 도시 이름처럼 칸 아래에)
			lbl.vertical_alignment = VERTICAL_ALIGNMENT_TOP
			lbl.transform = _frame(_ground(t))
			lbl.position += lbl.transform.basis.y * hs.spacing * 0.05
			marks.add_child(lbl)
			_tag_nodes[t] = lbl
		lbl.text = "\n".join(tags[t])
		# 야영지 이름 아래 줄에 오도록 (화면 픽셀 기준으로 내림)
		lbl.offset = Vector2(0, -48) if rules.camp_at(t) != null else Vector2.ZERO
	var sig: String = str(rules.camp_tiles.keys()) + str(rules.farm_tiles.keys())
	if sig != _camp_sig:
		_camp_sig = sig
		view.recolor()
	_draw_selection()


func _process(delta: float) -> void:
	super._process(delta)
	_cull_labels()
	if rules != null:
		_place_banners()
		# 문명3 처럼 움직일 부족민이 없으면 턴 종료 단추가 은은하게 깜빡인다
		if end_btn != null:
			var idle: bool = _movable_count() == 0 and not busy
			var k: float = 0.5 + 0.5 * sin(Time.get_ticks_msec() / 260.0) if idle else 1.0
			end_btn.modulate = Color(1, 1, 1).lerp(Color(1.25, 1.12, 0.8), (1.0 - k) if idle else 0.0)


func _movable_count() -> int:
	var n: int = 0
	for u in rules.player_units():
		if u.mp > 0 and u.path.is_empty():
			n += 1
	return n


## 행성 뒤쪽(지평선 너머)에 있는 글자와 꺼 둔 글자를 숨긴다.
func _cull_labels() -> void:
	var cp: Vector3 = cam.global_position
	var k: int = 0
	while k < _labels.size():
		var obj = _labels[k]
		if not is_instance_valid(obj) or (obj as Node3D).is_queued_for_deletion() or not (obj as Node3D).is_inside_tree():
			_labels.remove_at(k)
			continue
		var l: Node3D = obj
		var p: Vector3 = l.global_position
		l.visible = bool(l.get_meta("on", true)) and (cp - p).dot(p.normalized()) > 0.0
		k += 1


func _ring(i: int, im: ImmediateMesh, lift: float) -> void:
	var off: int = hs.nb_offsets[i]
	var deg: int = hs.degree(i)
	im.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	for k in deg + 1:
		var p: Vector3 = view.corner_pos(off + k % deg)
		p = p.normalized() * maxf(p.length(), 1.0)
		var cc: Vector3 = _ground(i)
		p = p.lerp(cc, 0.12)
		im.surface_add_vertex(p + p.normalized() * lift)
	im.surface_end()


func _draw_selection() -> void:
	var t: int = -1
	if sel_unit != null and rules.units.has(sel_unit):
		t = sel_unit.tile
	elif sel_camp != null:
		t = sel_camp.tile
	elif sel_farm != null:
		t = sel_farm.tile
	# 고른 야영지(또는 고른 농지가 딸린 야영지)의 범위를 칸마다 옅은 초록 테두리로
	var rc: GameRules.Camp = sel_camp
	if rc == null and sel_farm != null:
		rc = rules.owner_camp(sel_farm.tile)
	if rc != null and rules.camps.has(rc):
		var rm := ImmediateMesh.new()
		for j in rules.camp_area(rc):
			_ring(j, rm, 0.0022)
		range_mi.mesh = rm
	else:
		range_mi.mesh = null
	if t < 0:
		sel_mi.mesh = null
		path_mi.mesh = null
		return
	var im := ImmediateMesh.new()
	_ring(t, im, 0.002)
	_ring(t, im, 0.0026)
	sel_mi.mesh = im
	if sel_unit != null and not sel_unit.path.is_empty():
		var pm := ImmediateMesh.new()
		pm.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		pm.surface_add_vertex(_ground(sel_unit.tile) * 1.002)
		for j in sel_unit.path:
			pm.surface_add_vertex(_ground(j) * 1.002)
		pm.surface_end()
		path_mi.mesh = pm
	else:
		path_mi.mesh = null


# ---------------------------------------------------------------- HUD

func _setup_ui() -> void:
	var theme := make_ui_theme()

	var layer := CanvasLayer.new()
	add_child(layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = theme
	layer.add_child(root)

	# 야영지 배너 (문명3 도시 배너처럼 지도 위에 2D 로 띄운다). 다른 판보다 먼저 넣어 아래에 깔리게.
	banner_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	banner_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(banner_layer)

	# 위: 한 줄 상단 막대
	var top := PanelContainer.new()
	var tsb := _panel_style(0.92)
	tsb.set_border_width_all(0)
	tsb.border_width_bottom = 1
	tsb.set_corner_radius_all(0)
	tsb.content_margin_top = 6
	tsb.content_margin_bottom = 6
	tsb.shadow_size = 0
	top.add_theme_stylebox_override("panel", tsb)
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	root.add_child(top)
	var tr := HBoxContainer.new()
	tr.add_theme_constant_override("separation", 18)
	top.add_child(tr)
	turn_lbl.add_theme_font_override("font", font_title)
	turn_lbl.add_theme_font_size_override("font_size", 18)
	turn_lbl.add_theme_color_override("font_color", UI_GOLD)
	tr.add_child(turn_lbl)
	tr.add_child(VSeparator.new())
	pop_lbl.add_theme_font_size_override("font_size", 13)
	pop_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tr.add_child(pop_lbl)
	tr.add_child(VSeparator.new())
	econ_lbl.add_theme_font_size_override("font_size", 13)
	econ_lbl.add_theme_color_override("font_color", Color("e6cf8a"))
	econ_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tr.add_child(econ_lbl)
	tr.add_child(_button("식량 (V)", _toggle_food, true, "국가 식량 창고와 배분 순서"))
	tr.add_child(_button("연구 (T)", _toggle_research, true, "기술 고르기"))
	var fill := Control.new()
	fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tr.add_child(fill)
	var sub := Label.new()
	sub.text = "빌드 " + BUILD.split(" ")[0]
	sub.tooltip_text = BUILD
	sub.add_theme_font_size_override("font_size", 10)
	sub.add_theme_color_override("font_color", Color(UI_MUTED.r, UI_MUTED.g, UI_MUTED.b, 0.7))
	sub.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sub.mouse_filter = Control.MOUSE_FILTER_PASS
	tr.add_child(sub)
	tr.add_child(_button("저장·불러오기 (F5/F9)", _toggle_save_panel, true, "F5 빠른 저장, F9 빠른 불러오기"))
	tr.add_child(_button("조작법 (F1)", _toggle_help))
	tr.add_child(_button("처음 화면 (Esc)", _to_menu))

	# 왼쪽 위: 사건 기록
	var left := log_panel
	var lsb := _panel_style(0.55)
	lsb.border_color = Color(UI_LINE.r, UI_LINE.g, UI_LINE.b, 0.15)
	lsb.shadow_size = 0
	left.add_theme_stylebox_override("panel", lsb)
	left.position = Vector2(12, 52)
	left.custom_minimum_size = Vector2(300, 0)
	left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(left)
	var lv := VBoxContainer.new()
	lv.add_theme_constant_override("separation", 4)
	left.add_child(lv)
	log_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	log_lbl.custom_minimum_size = Vector2(272, 0)
	log_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	log_lbl.add_theme_font_size_override("font_size", 12)
	log_lbl.add_theme_color_override("font_color", Color("c8c0ad"))
	lv.add_child(log_lbl)

	# 오른쪽 위: 칸 정보 (문명3 처럼 꼭 필요한 몇 줄만). 보여 줄 것이 없으면 숨긴다.
	info_panel = PanelContainer.new()
	info_panel.add_theme_stylebox_override("panel", _panel_style(0.9))
	info_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	info_panel.offset_left = -12 - 250
	info_panel.offset_right = -12
	info_panel.offset_top = 52
	info_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	info_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(info_panel)
	info_lbl.bbcode_enabled = true
	info_lbl.fit_content = true
	info_lbl.scroll_active = false
	info_lbl.custom_minimum_size = Vector2(222, 0)
	info_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_lbl.add_theme_font_override("bold_font", _font_bold)
	info_lbl.add_theme_font_size_override("normal_font_size", 13)
	info_lbl.add_theme_font_size_override("bold_font_size", 13)
	info_panel.add_child(info_lbl)

	# 오른쪽 아래: 문명3 의 정보 상자. 위에 명령 단추 줄, 안에 고른 유닛·야영지, 맨 아래 턴 종료.
	var br := VBoxContainer.new()
	br.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	br.offset_right = -12
	br.offset_bottom = -12
	br.offset_left = -12 - 340
	br.offset_top = -12
	br.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	br.grow_vertical = Control.GROW_DIRECTION_BEGIN
	br.add_theme_constant_override("separation", 6)
	root.add_child(br)
	sel_buttons.add_theme_constant_override("separation", 4)
	sel_buttons.alignment = BoxContainer.ALIGNMENT_END
	br.add_child(sel_buttons)
	var box := PanelContainer.new()
	var bsb := _panel_style(0.95)
	bsb.border_width_top = 2
	box.add_theme_stylebox_override("panel", bsb)
	box.custom_minimum_size = Vector2(340, 0)
	br.add_child(box)
	var bv := VBoxContainer.new()
	bv.add_theme_constant_override("separation", 6)
	box.add_child(bv)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	bv.add_child(head)
	sel_title.add_theme_font_override("font", font_title)
	sel_title.add_theme_font_size_override("font_size", 18)
	sel_title.add_theme_color_override("font_color", UI_GOLD)
	sel_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(sel_title)
	hp_row.add_theme_constant_override("separation", 2)
	hp_row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(hp_row)
	bv.add_child(HSeparator.new())
	sel_body.bbcode_enabled = true
	sel_body.fit_content = true
	sel_body.scroll_active = false
	sel_body.custom_minimum_size = Vector2(312, 0)
	sel_body.add_theme_font_override("bold_font", _font_bold)
	sel_body.add_theme_font_size_override("normal_font_size", 13)
	sel_body.add_theme_font_size_override("bold_font_size", 13)
	bv.add_child(sel_body)
	msg_lbl.add_theme_font_size_override("font_size", 12)
	msg_lbl.add_theme_color_override("font_color", Color("d9b46a"))
	msg_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	msg_lbl.custom_minimum_size = Vector2(312, 0)
	bv.add_child(msg_lbl)
	bv.add_child(HSeparator.new())
	var tail := HBoxContainer.new()
	tail.add_theme_constant_override("separation", 6)
	bv.add_child(tail)
	var nb := _button("다음 (N)", _select_next)
	nb.custom_minimum_size = Vector2(96, 40)
	tail.add_child(nb)
	end_btn = _button("턴 종료  ⏎", _end_turn, true, "Enter")
	end_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	end_btn.custom_minimum_size = Vector2(0, 40)
	end_btn.add_theme_font_override("font", font_title)
	end_btn.add_theme_font_size_override("font_size", 18)
	end_btn.add_theme_color_override("font_color", Color("f1e2bd"))
	end_btn.add_theme_stylebox_override("normal", _flat(Color("2a2418"), UI_GOLD, 2))
	end_btn.add_theme_stylebox_override("hover", _flat(Color("3a3120"), Color("e6c47a"), 2))
	end_btn.add_theme_stylebox_override("pressed", _flat(Color("1c1810"), UI_GOLD, 2))
	tail.add_child(end_btn)

	# 조작법: F1 로 여닫는 판
	help_panel = PanelContainer.new()
	help_panel.add_theme_stylebox_override("panel", _panel_style(0.95))
	help_panel.set_anchors_preset(Control.PRESET_CENTER)
	help_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	help_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	help_panel.visible = false
	root.add_child(help_panel)
	var hv := VBoxContainer.new()
	hv.add_theme_constant_override("separation", 8)
	help_panel.add_child(hv)
	var ht := Label.new()
	ht.text = "조작법"
	ht.add_theme_font_override("font", font_title)
	ht.add_theme_font_size_override("font_size", 20)
	ht.add_theme_color_override("font_color", UI_GOLD)
	hv.add_child(ht)
	hv.add_child(HSeparator.new())
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 5)
	hv.add_child(grid)
	for pair in [["왼쪽 클릭", "부족민·야영지·칸 고르기 (야영지 배너를 눌러도 됨)"], ["오른쪽 클릭", "이동, 곁의 동물 공격"],
			["B", "야영지 세우기"], ["F", "농지 세우기 (농업 필요)"], ["G", "채집"], ["J", "야영지에 합류 / 농지 일꾼"],
				["U", "부족민 내보내기"], ["[ / ]", "고른 야영지 범위 줄이기 / 넓히기"], ["T", "연구"], ["V", "식량 창고·배분 순서"],
			["N / Tab", "다음 부족민"], ["Space", "이번 턴 쉬기 (체력 1칸 회복)"], ["Enter", "턴 종료"],
			["드래그 / 휠", "회전 / 확대·축소"], ["Q / E", "시점 돌리기"], ["C", "고른 곳으로 시점 이동"],
			["F5 / F9", "빠른 저장 / 빠른 불러오기"], ["F1", "이 창 여닫기"], ["Esc", "처음 화면"]]:
		var k := Label.new()
		k.text = pair[0]
		k.add_theme_color_override("font_color", UI_GOLD)
		grid.add_child(k)
		var v := Label.new()
		v.text = pair[1]
		grid.add_child(v)

	# 저장·불러오기 판: 칸마다 저장 / 불러오기 단추
	save_panel = PanelContainer.new()
	save_panel.add_theme_stylebox_override("panel", _panel_style(0.95))
	save_panel.set_anchors_preset(Control.PRESET_CENTER)
	save_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	save_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	save_panel.visible = false
	root.add_child(save_panel)
	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 8)
	save_panel.add_child(sv)
	var st := Label.new()
	st.text = "저장 · 불러오기"
	st.add_theme_font_override("font", font_title)
	st.add_theme_font_size_override("font_size", 20)
	st.add_theme_color_override("font_color", UI_GOLD)
	sv.add_child(st)
	sv.add_child(HSeparator.new())
	save_list.add_theme_constant_override("separation", 6)
	sv.add_child(save_list)
	var hint := Label.new()
	hint.text = "턴을 마칠 때마다 자동 저장됩니다. 불러오면 지금 진행은 사라집니다."
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", UI_MUTED)
	sv.add_child(hint)
	var close_b := _button("닫기 (Esc)", _toggle_save_panel)
	close_b.size_flags_horizontal = Control.SIZE_SHRINK_END
	sv.add_child(close_b)

	# 식량 판: 국가 창고, 배분 순서, 등급, 이번 턴 미리보기
	food_panel = PanelContainer.new()
	food_panel.add_theme_stylebox_override("panel", _panel_style(0.95))
	food_panel.set_anchors_preset(Control.PRESET_CENTER)
	food_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	food_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	food_panel.visible = false
	root.add_child(food_panel)
	var fv := VBoxContainer.new()
	fv.add_theme_constant_override("separation", 8)
	food_panel.add_child(fv)
	var ftl := Label.new()
	ftl.text = "식량 · 국가 창고"
	ftl.add_theme_font_override("font", font_title)
	ftl.add_theme_font_size_override("font_size", 20)
	ftl.add_theme_color_override("font_color", UI_GOLD)
	fv.add_child(ftl)
	fv.add_child(HSeparator.new())
	food_list.add_theme_constant_override("separation", 6)
	fv.add_child(food_list)
	var fclose := _button("닫기 (Esc)", _toggle_food)
	fclose.size_flags_horizontal = Control.SIZE_SHRINK_END
	fv.add_child(fclose)

	# 연구 판: 기술마다 비용, 효과, 연구 단추
	research_panel = PanelContainer.new()
	research_panel.add_theme_stylebox_override("panel", _panel_style(0.95))
	research_panel.set_anchors_preset(Control.PRESET_CENTER)
	research_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	research_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	research_panel.visible = false
	root.add_child(research_panel)
	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 8)
	research_panel.add_child(rv)
	var rt := Label.new()
	rt.text = "연구"
	rt.add_theme_font_override("font", font_title)
	rt.add_theme_font_size_override("font_size", 20)
	rt.add_theme_color_override("font_color", UI_GOLD)
	rv.add_child(rt)
	rv.add_child(HSeparator.new())
	research_list.add_theme_constant_override("separation", 6)
	rv.add_child(research_list)
	var rhint := Label.new()
	rhint.text = "야영지 인구 1명마다 턴당 연구 +1, 골드 +1. 남은 연구력은 다음 기술로 이어집니다."
	rhint.add_theme_font_size_override("font_size", 12)
	rhint.add_theme_color_override("font_color", UI_MUTED)
	rv.add_child(rhint)
	var rclose := _button("닫기 (Esc)", _toggle_research)
	rclose.size_flags_horizontal = Control.SIZE_SHRINK_END
	rv.add_child(rclose)

	over_lbl.add_theme_font_override("font", font_title)
	over_lbl.add_theme_font_size_override("font_size", 40)
	over_lbl.add_theme_color_override("font_color", UI_GOLD)
	over_lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	over_lbl.add_theme_constant_override("outline_size", 6)
	over_lbl.set_anchors_preset(Control.PRESET_CENTER)
	over_lbl.position = Vector2(-200, -60)
	over_lbl.visible = false
	root.add_child(over_lbl)
	_update_info()


## 글이 바뀐 판을 내용에 맞게 다시 잰다 (RichTextLabel 높이는 한 프레임 늦게 정해짐)
func _fit_panels() -> void:
	await get_tree().process_frame
	# 자동 줄바꿈 글의 최소 높이가 실제보다 작게 잡히는 일이 있어 줄 수로 직접 잡아 준다
	log_lbl.custom_minimum_size.y = log_lbl.get_line_count() * (log_lbl.get_line_height() + 3) + 6
	log_panel.reset_size()
	if info_panel != null:
		info_panel.reset_size()


func _toggle_help() -> void:
	help_panel.visible = not help_panel.visible


func _toggle_food() -> void:
	food_panel.visible = not food_panel.visible
	if food_panel.visible:
		research_panel.visible = false
		_fill_food()


func _hungry_count(plan: Dictionary) -> int:
	var n: int = 0
	for e in plan["queue"]:
		var short: int = e["need"] - e["got"]
		if short > 0 and not (e.has("unit") and e["unit"].carry >= GameRules.FOOD_PER_POP):
			n += short
	var area: Dictionary = rules.supply_area()
	for u in rules.player_units():
		if not area.has(u.tile) and u.carry < GameRules.FOOD_PER_POP:
			n += 1
	return n


func _rich(text: String, w: float) -> RichTextLabel:
	var l := RichTextLabel.new()
	l.bbcode_enabled = true
	l.fit_content = true
	l.scroll_active = false
	l.custom_minimum_size = Vector2(w, 0)
	l.add_theme_font_override("bold_font", _font_bold)
	l.add_theme_font_size_override("normal_font_size", 13)
	l.add_theme_font_size_override("bold_font_size", 13)
	l.text = text
	return l


func _small_button(text: String, cb: Callable, enabled: bool = true, tip: String = "") -> Button:
	var b := _button(text, cb, enabled, tip)
	b.custom_minimum_size = Vector2(30, 0)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return b


func _food_changed() -> void:
	_fill_food()
	_refresh_hud()


func _food_reserve(d: int) -> void:
	rules.reserve_turns = clampi(rules.reserve_turns + d, 0, GameRules.RESERVE_MAX)
	_food_changed()


func _food_units_first() -> void:
	rules.units_first = not rules.units_first
	_food_changed()


func _food_kind_grade(g: int) -> void:
	rules.kind_grade["tribe"] = g
	_food_changed()


func _food_move(c: GameRules.Camp, d: int) -> void:
	rules.move_camp_order(c, d)
	_food_changed()


func _fill_food() -> void:
	for c in food_list.get_children():
		c.queue_free()
	var plan: Dictionary = rules.food_plan()
	food_list.add_child(_rich("[b]창고[/b] %d   [b]이번 턴[/b] 들어옴 +%d, 먹음 −%d → 남음 %d" % [rules.food_store, plan["income"], plan["eat"], plan["left"]], 520))
	# 비축분
	var rrow := HBoxContainer.new()
	rrow.add_theme_constant_override("separation", 6)
	rrow.add_child(_rich("[color=#c8c0ad]넉넉 기준: [b]%d턴치[/b] 소비 (지금 %d). 먹고 남은 창고가 기준의 절반 아래면 인구가 늘지 않고, 기준이면 증가율 ×0.5, 1.5배면 ×1, 2배 이상이면 ×1.5.  지금 배수 [b]×%.2f[/b][/color]" % [rules.reserve_turns, rules.reserve_amount(), rules.plenty_mult(plan["left"])], 440))
	rrow.add_child(_small_button("−", _food_reserve.bind(-1), rules.reserve_turns > 0))
	rrow.add_child(_small_button("+", _food_reserve.bind(1), rules.reserve_turns < GameRules.RESERVE_MAX))
	food_list.add_child(rrow)
	# 규칙 스위치
	var srow := HBoxContainer.new()
	srow.add_theme_constant_override("separation", 6)
	srow.add_child(_rich("[b]배분 순서[/b]  [color=#9a917e]우선 유닛 → 정착지 → 보통 → 후순위 (보급권 안 유닛만)[/color]", 380))
	srow.add_child(_button("유닛을 정착지보다 먼저: %s" % ("켜짐" if rules.units_first else "꺼짐"), _food_units_first))
	food_list.add_child(srow)
	var krow := HBoxContainer.new()
	krow.add_theme_constant_override("separation", 6)
	krow.add_child(_rich("부족민 기본 등급", 140))
	for g in GameRules.Grade.size():
		var cur: bool = int(rules.kind_grade.get("tribe", GameRules.Grade.NORMAL)) == g
		krow.add_child(_button(("● " if cur else "") + GameRules.GRADE_NAMES[g], _food_kind_grade.bind(g), not cur))
	food_list.add_child(krow)
	food_list.add_child(HSeparator.new())
	# 배분 목록: 정착지는 한 줄씩 (순서 바꾸기), 유닛은 등급별로 한 줄
	var groups := {}
	var rank: int = 0
	for e in plan["queue"]:
		var short: int = e["need"] - e["got"]
		if e.has("camp"):
			rank += 1
			var c: GameRules.Camp = e["camp"]
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 6)
			var col: String = "#e07a5f" if short > 0 else "#9fd38a"
			row.add_child(_rich("%d. [b]%s[/b]  인구 %d%s   [color=%s]%d/%d[/color]%s" % [rank, e["camp"].name, c.pop,
					(" + 농지 일꾼 %d" % (e["need"] - c.pop)) if e["need"] > c.pop else "", col, e["got"], e["need"],
					("  [color=#e07a5f]모자람 → 인구 −1[/color]" if short > 0 else "")], 420))
			var idx: int = rules.camps.find(c)
			row.add_child(_small_button("▲", _food_move.bind(c, -1), idx > 0, "앞으로"))
			row.add_child(_small_button("▼", _food_move.bind(c, 1), idx < rules.camps.size() - 1, "뒤로"))
			food_list.add_child(row)
		else:
			var g: int = GameRules.Grade.NORMAL
			var who: String = "유닛"
			if e.has("unit"):
				g = rules.unit_grade(e["unit"])
			else:
				who = "소속 없는 농지 일꾼"
			var key: String = "%d:%s" % [g, who]
			if not groups.has(key):
				rank += 1
				groups[key] = {"rank": rank, "g": g, "who": who, "n": 0, "need": 0, "got": 0, "carry_ok": 0}
				var lbl := _rich("", 520)
				groups[key]["label"] = lbl
				food_list.add_child(lbl)
			var gr: Dictionary = groups[key]
			gr["n"] += 1
			gr["need"] += e["need"]
			gr["got"] += e["got"]
			if short > 0 and e.has("unit") and e["unit"].carry >= GameRules.FOOD_PER_POP:
				gr["carry_ok"] += 1
	for key in groups:
		var gr: Dictionary = groups[key]
		var short2: int = gr["need"] - gr["got"]
		var col2: String = "#e07a5f" if short2 > gr["carry_ok"] else ("#d9b46a" if short2 > 0 else "#9fd38a")
		var tail: String = ""
		if short2 > 0:
			tail = "  [color=%s]모자람 %d" % [col2, short2]
			if gr["carry_ok"] > 0:
				tail += " (휴대 식량으로 %d명 버팀)" % gr["carry_ok"]
			tail += "[/color]"
		(gr["label"] as RichTextLabel).text = "%d. %s %s %d명   [color=%s]%d/%d[/color]%s" % [gr["rank"], GameRules.GRADE_NAMES[gr["g"]], gr["who"], gr["n"], col2, gr["got"], gr["need"], tail]
	var area: Dictionary = rules.supply_area()
	var out_n: int = 0
	var out_starve: int = 0
	for u in rules.player_units():
		if not area.has(u.tile):
			out_n += 1
			if u.carry < GameRules.FOOD_PER_POP:
				out_starve += 1
	if out_n > 0:
		food_list.add_child(_rich("[color=#9a917e]보급권 밖 유닛 %d명: 휴대 식량만 먹음[/color]%s" % [out_n, ("  [color=#e07a5f]휴대 식량이 없어 굶을 유닛 %d명[/color]" % out_starve) if out_starve > 0 else ""], 520))
	food_list.add_child(_rich("[color=#9a917e]보급권 = 야영지 범위 + %d칸. 보급권 안 유닛은 창고에서 먹고 턴 끝에 휴대 식량을 %d까지 채웁니다. 유닛마다 등급은 유닛 정보 창에서 바꿉니다.[/color]" % [GameRules.SUPPLY_EXTRA, GameRules.CARRY_MAX], 520))


func _toggle_research() -> void:
	research_panel.visible = not research_panel.visible
	if research_panel.visible:
		food_panel.visible = false
		_fill_research()


func _pick_research(id: String) -> void:
	rules.set_research(id)
	_fill_research()
	_refresh_hud()


func _fill_research() -> void:
	for c in research_list.get_children():
		c.queue_free()
	for id in GameRules.TECH_ORDER:
		var tdef: Dictionary = GameRules.TECHS[id]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		var l := RichTextLabel.new()
		l.bbcode_enabled = true
		l.fit_content = true
		l.scroll_active = false
		l.custom_minimum_size = Vector2(330, 0)
		l.add_theme_font_override("bold_font", _font_bold)
		var state: String
		if rules.has_tech(id):
			state = "[color=#9fd38a]앎[/color]"
		elif rules.researching == id:
			var tl: int = rules.research_turns()
			state = "[color=#e6cf8a]연구 중 %d/%d%s[/color]" % [mini(rules.science, tdef["cost"]), tdef["cost"], (", %d턴" % tl) if tl > 0 else ""]
		else:
			state = "[color=#9a917e]연구 %d[/color]" % tdef["cost"]
		l.text = "[b]%s[/b]  %s\n[color=#c8c0ad]%s[/color]" % [tdef["name"], state, tdef["desc"]]
		row.add_child(l)
		var why: String = rules.research_block_reason(id)
		var b := _button("연구하기", _pick_research.bind(id), why == "" and rules.researching != id, why)
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(b)
		research_list.add_child(row)


## 체력 칸을 UI 로: 남은 칸 초록, 깎인 칸 빨강 (지도 위 막대와 같은 색)
func _set_hp_row(hp: int, full: int) -> void:
	for c in hp_row.get_children():
		c.queue_free()
	for k in full:
		var r := ColorRect.new()
		r.custom_minimum_size = Vector2(12, 9)
		r.color = Color("3fcf4a") if k < hp else Color("e8382a")
		hp_row.add_child(r)


# ---------------------------------------------------------------- 야영지 배너

## 문명3 도시 배너: [인구] 이름 [성장까지 턴], 아래에 식량 창고 막대
func _make_banner(c: GameRules.Camp) -> Control:
	var b := PanelContainer.new()
	var sb := _flat(Color(0.07, 0.08, 0.10, 0.9), Color(0.79, 0.65, 0.35, 0.8), 1)
	sb.content_margin_left = 0
	sb.content_margin_right = 6
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	b.add_theme_stylebox_override("panel", sb)
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT and not busy:
			var cc: GameRules.Camp = rules.camp_at(b.get_meta("tile"))
			if cc != null:
				_select_camp(cc))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(v)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(h)
	var pop := Label.new()
	pop.name = "pop"
	pop.custom_minimum_size = Vector2(24, 24)
	pop.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pop.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	pop.add_theme_font_override("font", _font_bold)
	pop.add_theme_font_size_override("font_size", 15)
	pop.add_theme_color_override("font_color", Color("ffffff"))
	var psb := StyleBoxFlat.new()
	psb.bg_color = Color("2f5fb8")
	psb.set_corner_radius_all(1)
	pop.add_theme_stylebox_override("normal", psb)
	h.add_child(pop)
	var name_l := Label.new()
	name_l.name = "name"
	name_l.add_theme_font_override("font", _font_bold)
	name_l.add_theme_font_size_override("font_size", 14)
	name_l.add_theme_color_override("font_color", Color("f3ead2"))
	name_l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(name_l)
	var grow := Label.new()
	grow.name = "grow"
	grow.add_theme_font_size_override("font_size", 11)
	grow.add_theme_color_override("font_color", Color("9fd38a"))
	grow.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(grow)
	var bar := ProgressBar.new()
	bar.name = "food"
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 4)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.2, 0.18, 0.12, 0.9)
	var fg := StyleBoxFlat.new()
	fg.bg_color = Color("6fbf4a")
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fg)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(bar)
	b.set_meta("tile", c.tile)
	banner_layer.add_child(b)
	return b


func _sync_banners() -> void:
	for c in rules.camps:
		var b: Control = _banners.get(c.tile)
		if b == null:
			b = _make_banner(c)
			_banners[c.tile] = b
		var rate: float = rules.camp_growth_preview(c)
		var pl := b.find_child("pop", true, false) as Label
		pl.text = str(c.pop)
		# 불만 인구가 있으면 인구 칸을 붉게
		var psb := pl.get_theme_stylebox("normal") as StyleBoxFlat
		if psb != null:
			psb.bg_color = Color("b8402f") if GameRules.camp_unrest(c.pop) > 0 else Color("2f5fb8")
		(b.find_child("name", true, false) as Label).text = c.name
		var g: String
		if rate <= 0.0:
			g = "정체"
		else:
			g = "%d턴" % int(ceil((1.0 - c.growth) / rate))
		(b.find_child("grow", true, false) as Label).text = g
		var bar := b.find_child("food", true, false) as ProgressBar
		bar.max_value = 100
		bar.value = c.growth * 100.0
		b.reset_size()
	for t in _banners.keys():
		if rules.camp_at(t) == null:
			_banners[t].queue_free()
			_banners.erase(t)


## 배너를 야영지 칸 바로 아래 화면 위치에 둔다. 행성 뒤쪽이거나 너무 멀면 숨긴다.
func _place_banners() -> void:
	var cp: Vector3 = cam.global_position
	for t in _banners:
		var b: Control = _banners[t]
		var p: Vector3 = _ground(t)
		var front: bool = (cp - p).dot(p.normalized()) > 0.0 and dist < 2.2
		b.visible = front and not cam.is_position_behind(p)
		if b.visible:
			var sp: Vector2 = cam.unproject_position(p)
			b.position = (sp + Vector2(-b.size.x * 0.5, 14)).round()


func _button(text: String, cb: Callable, enabled: bool = true, tip: String = "") -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.disabled = not enabled
	b.tooltip_text = tip
	b.pressed.connect(cb)
	return b


func _refresh_hud() -> void:
	if rules == null:
		return
	turn_lbl.text = "수렵채집 시대 · %d턴" % rules.turn
	var units: int = rules.player_units().size()
	var camp_pop: int = 0
	for c in rules.camps:
		camp_pop += c.pop
	var farm_pop: int = 0
	for f in rules.farms:
		farm_pop += f.pop
	pop_lbl.text = "인구 %d명 = 야영지 %d곳 %d명 + 농지 %d명 + 부족민 %d명" % [rules.population(), rules.camps.size(), camp_pop, farm_pop, units]
	var rs: String = "고르지 않음"
	if rules.researching != "":
		var td: Dictionary = GameRules.TECHS[rules.researching]
		rs = "%s %d/%d" % [td["name"], mini(rules.science, td["cost"]), td["cost"]]
	elif rules.science > 0:
		rs = "모은 연구 %d" % rules.science
	var plan: Dictionary = rules.food_plan()
	var hungry: int = _hungry_count(plan)
	econ_lbl.text = "식량 %d (+%d −%d)%s   골드 %d (%+d)   연구 %s (%+d)" % [rules.food_store, plan["income"], plan["eat"],
			("  굶을 사람 %d" % hungry) if hungry > 0 else "", rules.gold, rules.gold_per_turn(), rs, rules.science_per_turn()]
	if food_panel != null and food_panel.visible:
		_fill_food()
	if research_panel != null and research_panel.visible:
		_fill_research()
	var lines: Array = []
	for e in rules.events.slice(-6):
		lines.append(e)
	log_lbl.text = "\n".join(lines)
	_fit_panels.call_deferred()
	over_lbl.visible = rules.game_over
	over_lbl.text = "부족이 모두 사라졌습니다"
	_refresh_selection()
	_update_info()


func _refresh_selection() -> void:
	for c in sel_buttons.get_children():
		c.queue_free()
	if sel_unit != null and not rules.units.has(sel_unit):
		sel_unit = null
	if sel_camp != null and not rules.camps.has(sel_camp):
		sel_camp = null
	_set_hp_row(0, 0)
	if sel_unit != null:
		var u: GameRules.Unit = sel_unit
		sel_title.text = u.name()
		_set_hp_row(u.hp, int(u.info()["hp"]))
		var t: Array = []
		t.append("[b]공격[/b] %d   [b]방어[/b] %d   [b]이동[/b] %d/%d   [b]체력[/b] %d/%d" % [u.info()["a"], u.info()["d"], u.mp, u.info()["mp"], u.hp, u.info()["hp"]])
		t.append("[color=#9a917e]식량[/color] %d/%d   [color=#9a917e]땅[/color] %s" % [u.carry, GameRules.CARRY_MAX, _terrain_name(u.tile)])
		var gt: int = rules.gather_target(u)
		if gt >= 0:
			t.append("[color=#9fd38a]채집 가능: %s, 식량 %d[/color]" % [GameRules.RES_NAMES[rules.res_kind[gt]], rules.res_amt[gt]])
		if not u.path.is_empty():
			t.append("[color=#9a917e]목적지까지 %d칸[/color]" % u.path.size())
		var gname: String = GameRules.GRADE_NAMES[rules.unit_grade(u)] + (" (종류 기본)" if u.grade < 0 else "")
		if rules.in_supply(u.tile):
			t.append("[color=#9fd38a]보급권 안[/color] [color=#9a917e]국가 창고에서 먹고 휴대 식량을 채움 · 배분 %s[/color]" % gname)
		elif u.carry >= GameRules.FOOD_PER_POP:
			t.append("[color=#d9b46a]보급권 밖[/color] [color=#9a917e]휴대 식량으로 %d턴 버팀 · 배분 %s[/color]" % [u.carry / GameRules.FOOD_PER_POP, gname])
		else:
			t.append("[color=#e07a5f]보급권 밖, 휴대 식량 없음: 턴이 끝나면 굶어 체력 −1[/color]")
		sel_body.text = "\n".join(t)
		var why_c: String = rules.camp_block_reason(u)
		sel_buttons.add_child(_button("야영지 B", _act_camp, why_c == "", why_c if why_c != "" else "야영지 세우기"))
		var why_g: String = rules.gather_block_reason(u)
		sel_buttons.add_child(_button("채집 G", _act_gather, why_g == "", why_g if why_g != "" else "채집"))
		if rules.farm_at(u.tile) == null:
			var why_f: String = rules.farm_block_reason(u)
			sel_buttons.add_child(_button("농지 F", _act_farm, why_f == "", why_f if why_f != "" else "농지를 세우고 일꾼이 됨 (턴당 식량 +%d)" % GameRules.FARM_FOOD))
		if rules.camp_at(u.tile) != null:
			var why_j: String = rules.join_block_reason(u)
			sel_buttons.add_child(_button("합류 J", _act_join, why_j == "", why_j if why_j != "" else "야영지에 합류"))
		elif rules.farm_at(u.tile) != null:
			var why_jf: String = rules.farm_join_block_reason(u)
			sel_buttons.add_child(_button("일꾼 J", _act_join, why_jf == "", why_jf if why_jf != "" else "농지 일꾼이 됨"))
		sel_buttons.add_child(_button("쉬기 Space", _act_rest, u.mp > 0, "이번 턴 쉬기 (다음 턴 체력 1칸 회복)"))
		sel_buttons.add_child(_button("배분 " + GameRules.GRADE_NAMES[rules.unit_grade(u)], _act_grade, true, "이 유닛의 식량 배분 등급 바꾸기 (종류 기본 → 우선 → 보통 → 후순위)"))
	elif sel_camp != null:
		var c: GameRules.Camp = sel_camp
		sel_title.text = c.name
		var net: int = rules.camp_net(c)
		var rate: float = rules.camp_growth_preview(c)
		var t2: Array = []
		var unrest: int = GameRules.camp_unrest(c.pop)
		t2.append("[b]인구[/b] %d (일함 %d/%d%s)   [b]자연 증가[/b] %d%% (턴당 +%.1f%%, %s)" % [c.pop, GameRules.camp_workers(c.pop), GameRules.CAMP_MAX_POP,
				(", [color=#e07a5f]불만 %d[/color]" % unrest) if unrest > 0 else "", int(c.growth * 100.0), rate * 100.0, GameRules.POLICY_NAMES[c.policy]])
		t2.append("[color=#9a917e]배분 순서 정착지 %d번째[/color]" % (rules.camps.find(c) + 1))
		var inc: Dictionary = rules.camp_income(c)
		var parts: Array = ["농지 %d곳 +%d" % [inc["farms"], inc["farm"]]]
		if inc["pottery"] > 0:
			parts.append("토기 +%d" % inc["pottery"])
		parts.append("먹는 양 −%d (인구 %d%s)" % [inc["eat"], c.pop, (", 농지 일꾼 %d" % inc["workers"]) if inc["workers"] > 0 else ""])
		t2.append("[color=#9a917e]국가 창고에 %s → 턴당 %+d[/color]" % [", ".join(parts), net])
		t2.append("[b]골드[/b] +%d   [b]연구[/b] +%d   [b]범위[/b] %d칸" % [GameRules.camp_yield(c.pop, GameRules.GOLD_PER_POP), GameRules.camp_yield(c.pop, GameRules.SCIENCE_PER_POP), c.radius])
		if GameRules.camp_unruly(c.pop):
			t2.append("[color=#e07a5f]불만 인구가 %d%% 이상이라 골드·연구가 절반입니다. 내보내기 U 로 새 야영지나 농지에 쓰세요.[/color]" % int(GameRules.UNREST_RATIO * 100))
		elif unrest > 0:
			t2.append("[color=#d9a066]불만 인구 %d명은 일하지 않고 먹기만 합니다. 내보내기 U 로 쓰세요.[/color]" % unrest)
		if rate > 0.0:
			t2.append("[color=#9fd38a]지금 속도면 %d턴 뒤 인구 +1[/color]" % int(ceil((1.0 - c.growth) / rate)))
		elif c.policy == GameRules.Policy.RESTRAIN:
			t2.append("[color=#9a917e]성장 억제 중: 인구가 늘지 않습니다[/color]")
		else:
			t2.append("[color=#9a917e]국가 창고가 넉넉해야 자랍니다 (먹고 남은 식량이 넉넉 기준의 절반을 넘어야 함, 식량 V)[/color]")
		sel_body.text = "\n".join(t2)
		sel_buttons.add_child(_button("성장 " + GameRules.POLICY_NAMES[c.policy], _act_policy, true, "성장 정책 바꾸기: 장려(증가율 ×1.5) → 보통 → 억제(늘지 않음)"))
		var why_r: String = rules.release_block_reason(c)
		var rel_txt: String = "내보내기 U" if c.pop > 1 else "모두 떠나기 U"
		sel_buttons.add_child(_button("범위 − [", func(): _act_range(-1), c.radius > GameRules.CAMP_RANGE_MIN, "범위 줄이기"))
		sel_buttons.add_child(_button("범위 + ]", func(): _act_range(1), c.radius < GameRules.CAMP_RANGE_MAX, "범위 넓히기 (최대 %d칸)" % GameRules.CAMP_RANGE_MAX))
		sel_buttons.add_child(_button(rel_txt, _act_release, why_r == "", why_r if why_r != "" else ("부족민 1명 내보내기" if c.pop > 1 else "마지막 사람이 떠나면 야영지가 사라집니다")))
	elif sel_farm != null:
		var f: GameRules.Farm = sel_farm
		sel_title.text = "농지"
		var oc: GameRules.Camp = rules.owner_camp(f.tile)
		var t3: Array = []
		t3.append("[b]일꾼[/b] %d/%d   [b]식량[/b] 턴당 +%d" % [f.pop, GameRules.FARM_MAX_POP, GameRules.FARM_FOOD * f.pop])
		if oc != null:
			t3.append("[color=#9a917e]%s에 식량을 댐 (일꾼도 그 창고에서 먹음)[/color]" % oc.name)
		else:
			t3.append("[color=#e07a5f]어느 야영지 범위에도 들지 않아 식량을 대지 못함[/color]")
		if f.pop == 0:
			t3.append("[color=#d9a066]일꾼이 없습니다. 부족민을 보내 일꾼 J 를 누르세요.[/color]")
		sel_body.text = "\n".join(t3)
		sel_buttons.add_child(_button("일꾼 내보내기 U", _act_release, f.pop > 0, "일꾼을 부족민으로 내보냄 (농지는 남음)"))
	else:
		sel_title.text = "수렵채집 부족"
		if _movable_count() == 0:
			sel_body.text = "[color=#d9b46a]모든 부족민이 움직였습니다. 턴을 마치세요 (Enter).[/color]"
		else:
			sel_body.text = "[color=#9a917e]움직일 부족민 %d명. N 으로 다음 부족민을 고르세요.[/color]" % _movable_count()


## 칸 이름: 생물군 + 기복 + 물 (문명3 의 "초원 (강)" 처럼 짧게)
func _terrain_name(i: int) -> String:
	if not rules.is_land(i):
		return "호수" if gen.is_lake[i] == 1 else "바다"
	var parts: Array = [WorldGen.BIOME_NAMES[gen.biome[i]]]
	if gen.relief[i] > 0 or gen.plateau[i] == 1:
		parts.append(gen.relief_name(i))
	if gen.is_river[i] == 1:
		parts.append("강변")
	return " · ".join(parts)


# ---------------------------------------------------------------- 행동

func _say(m: String) -> void:
	msg_lbl.text = m


func _after_action() -> void:
	if busy:
		return   # 전투를 보여 주는 중이면 끝날 때 한꺼번에 갱신된다
	if not rules.fights.is_empty():
		await _play_fights()
	_sync_marks()
	_refresh_hud()


## 전투를 한 합씩 보여 준다: 공격하는 쪽이 달려들고, 맞은 쪽 체력 막대가 한 칸씩 빨갛게 바뀐다.
func _play_fights() -> void:
	var keep := {}
	for f in rules.fights:
		keep[f["att"]] = true
		keep[f["def"]] = true
	_sync_marks(false, keep)
	busy = true
	for f in rules.fights:
		var an: Node3D = _unit_nodes.get(f["att"])
		var dn: Node3D = _unit_nodes.get(f["def"])
		if an == null or dn == null or not is_instance_valid(an) or not is_instance_valid(dn):
			continue
		var af: int = int(GameRules.KINDS[_kind_of(f["att"], an)]["hp"])
		var df: int = int(GameRules.KINDS[_kind_of(f["def"], dn)]["hp"])
		var ah: int = f["att_hp"]
		var dh: int = f["def_hp"]
		var abar := an.get_node("hp") as Sprite3D
		var dbar := dn.get_node("hp") as Sprite3D
		abar.texture = _hp_texture(ah, af)
		dbar.texture = _hp_texture(dh, df)
		# 공격자는 방어자 쪽 칸 경계까지 나와서 싸운다
		var home: Vector3 = an.position
		var front: Vector3 = home.lerp(dn.position, 0.45)
		# 싸우는 동물은 서로 마주 본다
		_face(an, an.position, dn.position)
		_face(dn, dn.position, an.position)
		var t0 := create_tween()
		t0.tween_property(an, "position", front, 0.18)
		await t0.finished
		for hit in f["rounds"]:
			var victim: Node3D = dn if hit else an
			if hit:
				dh -= 1
				dbar.texture = _hp_texture(dh, df)
			else:
				ah -= 1
				abar.texture = _hp_texture(ah, af)
			var base: Vector3 = victim.position
			var side: Vector3 = victim.transform.basis.x * hs.spacing * 0.05
			var tw := create_tween()
			tw.tween_property(victim, "position", base + side, 0.05)
			tw.tween_property(victim, "position", base - side, 0.08)
			tw.tween_property(victim, "position", base, 0.05)
			await tw.finished
			if fight_shots != "":
				await RenderingServer.frame_post_draw
				get_viewport().get_texture().get_image().save_png(fight_shots % _fight_shot_n)
				_fight_shot_n += 1
			await get_tree().create_timer(0.32).timeout
		if f.get("retreat", "") != "":
			# 이동력이 높은 쪽이 체력 1에서 물러난다: 쓰러지는 연출 없이 제자리로 (방어자는 물러난 칸으로)
			var back := create_tween()
			back.tween_property(an, "position", home, 0.15)
			if f["retreat"] == "def":
				var to_tf: Transform3D = _frame(_ground(int(f["retreat_tile"])))
				back.parallel().tween_property(dn, "position", to_tf.origin, 0.25)
			await back.finished
			continue
		var loser: Node3D = dn if dh <= 0 else an
		var tl := create_tween()
		tl.tween_property(loser, "scale", Vector3.ONE * 0.05, 0.3)
		await tl.finished
		loser.visible = false
		if loser != an:
			var tb := create_tween()
			tb.tween_property(an, "position", home, 0.15)
			await tb.finished
	rules.fights.clear()
	busy = false


func _kind_of(id: int, node: Node3D) -> String:
	for u in rules.units:
		if u.id == id:
			return u.kind
	return node.get_meta("kind", "tribe")


func _act_camp() -> void:
	if sel_unit == null:
		return
	var why: String = rules.camp_block_reason(sel_unit)
	if why != "":
		_say("야영지를 세울 수 없음: " + why)
		return
	var c: GameRules.Camp = rules.found_camp(sel_unit)
	sel_unit = null
	_select_camp(c)
	_say("%s 세웠습니다." % GameRules.josa(c.name, "을"))
	_after_action()


func _act_gather() -> void:
	if sel_unit == null:
		return
	var why: String = rules.gather_block_reason(sel_unit)
	if why != "":
		_say("채집할 수 없음: " + why)
		return
	var got: int = rules.gather(sel_unit)
	_say("식량 %d 채집했습니다." % got)
	_after_action()


func _act_farm() -> void:
	if sel_unit == null:
		return
	var why: String = rules.farm_block_reason(sel_unit)
	if why != "":
		_say("농지를 세울 수 없음: " + why)
		return
	var f: GameRules.Farm = rules.build_farm(sel_unit)
	sel_unit = null
	sel_farm = f
	sel_camp = null
	_say("농지를 세웠습니다.")
	_after_action()


func _act_policy() -> void:
	if sel_camp == null:
		return
	rules.set_camp_policy(sel_camp, (sel_camp.policy + 1) % GameRules.Policy.size())
	_say("%s 성장 정책: %s" % [sel_camp.name, GameRules.POLICY_NAMES[sel_camp.policy]])
	_after_action()


func _act_grade() -> void:
	if sel_unit == null:
		return
	# 종류 기본(-1) → 우선 → 보통 → 후순위 → 종류 기본
	var g: int = sel_unit.grade + 1
	if g > GameRules.Grade.LAST:
		g = -1
	rules.set_unit_grade(sel_unit, g)
	_say("식량 배분 등급: %s" % (GameRules.GRADE_NAMES[rules.unit_grade(sel_unit)] + (" (종류 기본)" if g < 0 else "")))
	_refresh_hud()


func _act_range(d: int) -> void:
	if sel_camp == null:
		return
	if rules.set_camp_radius(sel_camp, sel_camp.radius + d):
		_after_action()


func _act_join() -> void:
	if sel_unit == null:
		return
	if rules.farm_at(sel_unit.tile) != null:
		var why_f: String = rules.farm_join_block_reason(sel_unit)
		if why_f != "":
			_say("일꾼이 될 수 없음: " + why_f)
			return
		var fm: GameRules.Farm = rules.farm_at(sel_unit.tile)
		rules.join_farm(sel_unit)
		sel_unit = null
		sel_farm = fm
		_after_action()
		return
	var why: String = rules.join_block_reason(sel_unit)
	if why != "":
		_say("합류할 수 없음: " + why)
		return
	var c: GameRules.Camp = rules.camp_at(sel_unit.tile)
	rules.join_camp(sel_unit)
	sel_unit = null
	_select_camp(c)
	_after_action()


func _act_release() -> void:
	if sel_farm != null:
		var fu: GameRules.Unit = rules.release_farm(sel_farm)
		if fu != null:
			sel_farm = null
			sel_unit = fu
			_after_action()
		return
	var c: GameRules.Camp = sel_camp
	if c == null and sel_unit != null:
		c = rules.camp_at(sel_unit.tile)
	if c == null:
		return
	var why: String = rules.release_block_reason(c)
	if why != "":
		_say("내보낼 수 없음: " + why)
		return
	var u: GameRules.Unit = rules.release_unit(c)
	sel_camp = null
	sel_unit = u
	_after_action()


func _act_rest() -> void:
	if sel_unit == null:
		return
	sel_unit.mp = 0
	sel_unit.path.clear()
	_select_next()


func _order(goal: int) -> void:
	if sel_unit == null or goal < 0 or busy:
		return
	var m: String = rules.order_move(sel_unit, goal)
	if m != "":
		_say(m)
	_after_action()


func _end_turn() -> void:
	if rules == null or busy or rules.game_over:
		return
	rules.end_turn()
	_say("")
	sel_camp = null
	sel_unit = null
	sel_farm = null
	if not rules.fights.is_empty():
		await _play_fights()
	_sync_marks()
	_select_next()
	_refresh_hud()
	if not rules.game_over:
		_save_to("auto", true)


func _select_camp(c: GameRules.Camp) -> void:
	sel_camp = c
	sel_unit = null
	sel_farm = null
	_draw_selection()
	_refresh_hud()


## 아직 이동력이 남은 부족민을 차례로 고르고 카메라를 그쪽으로 돌린다.
func _select_next() -> void:
	if rules == null:
		return
	var list: Array = rules.player_units()
	if list.is_empty():
		sel_unit = null
		if not rules.camps.is_empty() and sel_camp == null:
			sel_camp = rules.camps[0]
		_draw_selection()
		_refresh_hud()
		return
	var start: int = list.find(sel_unit) + 1
	for k in list.size():
		var u: GameRules.Unit = list[(start + k) % list.size()]
		if u.mp > 0 and u.path.is_empty():
			sel_unit = u
			sel_camp = null
			sel_farm = null
			_look_at_tile(u.tile)
			_draw_selection()
			_refresh_hud()
			return
	_say("모든 부족민이 이번 턴 행동을 마쳤습니다. Enter 로 턴을 마치세요.")
	_draw_selection()
	_refresh_hud()


func _look_at_tile(i: int) -> void:
	var d: Vector3 = hs.centers[i]
	pitch = -asin(d.y)
	yaw = atan2(d.x, d.z)
	# 비스듬한 시점에서도 칸이 화면 가운데쯤 오도록 살짝 남쪽으로
	_update_camera()


func _to_menu() -> void:
	get_tree().change_scene_to_file("res://main.tscn")


func _on_left_click(t: int) -> void:
	if t < 0:
		return
	var ps: Array = rules.players_at(t)
	if not ps.is_empty():
		var idx: int = ps.find(sel_unit)
		sel_unit = ps[(idx + 1) % ps.size()]
		sel_camp = null
		sel_farm = null
	elif rules.camp_at(t) != null:
		_select_camp(rules.camp_at(t))
		return
	elif rules.farm_at(t) != null:
		sel_unit = null
		sel_camp = null
		sel_farm = rules.farm_at(t)
	else:
		sel_unit = null
		sel_camp = null
		sel_farm = null
		# 빈 칸을 누르면 그 칸 정보를 오른쪽 창에 고정한다 (한 번 더 누르면 풀림)
		selected = -1 if selected == t else t
		_draw_selection()
		_refresh_hud()
		return
	selected = -1
	_draw_selection()
	_refresh_hud()


# ---------------------------------------------------------------- 입력

func _unhandled_input(event: InputEvent) -> void:
	if busy or rules == null:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				dragging = true
				_drag_moved = 0.0
			else:
				dragging = false
				if _drag_moved < 4.0:
					if mb.button_index == MOUSE_BUTTON_LEFT:
						_on_left_click(hover)
					else:
						_order(hover)
			return
		super._unhandled_input(event)
	elif event is InputEventMouseMotion:
		super._unhandled_input(event)
	elif event is InputEventKey and event.pressed and not event.echo:
		match (event as InputEventKey).keycode:
			KEY_ENTER, KEY_KP_ENTER:
				_end_turn()
			KEY_N, KEY_TAB:
				_select_next()
			KEY_B:
				_act_camp()
			KEY_G:
				_act_gather()
			KEY_J:
				_act_join()
			KEY_F:
				_act_farm()
			KEY_T:
				_toggle_research()
			KEY_V:
				_toggle_food()
			KEY_BRACKETLEFT, KEY_MINUS:
				_act_range(-1)
			KEY_BRACKETRIGHT, KEY_EQUAL:
				_act_range(1)
			KEY_U:
				_act_release()
			KEY_SPACE:
				_act_rest()
			KEY_C:
				if sel_unit != null:
					_look_at_tile(sel_unit.tile)
				elif sel_camp != null:
					_look_at_tile(sel_camp.tile)
				elif sel_farm != null:
					_look_at_tile(sel_farm.tile)
			KEY_F1:
				_toggle_help()
			KEY_F5:
				_save_to("quick")
			KEY_F9:
				_load_from("quick")
			KEY_ESCAPE:
				if food_panel.visible:
					food_panel.visible = false
				elif research_panel.visible:
					research_panel.visible = false
				elif save_panel.visible:
					save_panel.visible = false
				elif help_panel.visible:
					help_panel.visible = false
				else:
					_to_menu()
			KEY_R:
				super._unhandled_input(event)


func _pick(mp: Vector2) -> void:
	var before: int = hover
	super._pick(mp)
	if hover != before:
		_update_info()


func _update_info() -> void:
	if rules == null or info_panel == null:
		return
	var i: int = selected if selected >= 0 else hover
	if i < 0:
		info_panel.visible = false
		return
	view.set_hover(i)
	info_panel.visible = true
	var lines: Array = []
	lines.append("[font_size=16][color=#c9a75a]%s[/color][/font_size]%s" % [_terrain_name(i), "  [color=#9a917e]고정[/color]" if selected >= 0 else ""])
	if rules.is_land(i):
		var dfn: int = int(round((rules.terrain_defense(i) - 1.0) * 100.0))
		if dfn > 0:
			lines.append("[color=#9a917e]방어[/color] +%d%%" % dfn)
		lines.append("[color=#9a917e]고도[/color] %d m  [color=#9a917e](낮은 곳에서 치면 300m마다 방어 +25%%, 최대 +75%%)[/color]" % int(round(maxf(rules.gen.height_m(i), 0.0))))
		if rules.gen.is_river[i] == 1:
			lines.append("[color=#9a917e]강변: 강 건너 공격받으면 방어 +%d%%[/color]" % int(round(GameRules.RIVER_CROSS_DEFENSE * 100.0)))
	var r: int = rules.res_kind[i]
	if r != GameRules.Res.NONE:
		if rules.res_amt[i] > 0:
			lines.append("[color=#9fd38a]%s[/color]  채집하면 식량 %d" % [GameRules.RES_NAMES[r], rules.res_amt[i]])
		else:
			lines.append("[color=#9a917e]%s  다 거둠, %d턴 뒤 다시 자람[/color]" % [GameRules.RES_NAMES[r], rules.res_wait[i]])
	var c: GameRules.Camp = rules.camp_at(i)
	if c != null:
		lines.append("[b]%s[/b]  인구 %d, 범위 %d칸" % [c.name, c.pop, c.radius])
	var fm: GameRules.Farm = rules.farm_at(i)
	if fm != null:
		var fo: GameRules.Camp = rules.owner_camp(i)
		lines.append("[b]농지[/b]  일꾼 %d/%d → %s" % [fm.pop, GameRules.FARM_MAX_POP, fo.name if fo != null else "소속 없음"])
	elif rules.is_land(i) and rules.camp_at(i) == null:
		var ow: GameRules.Camp = rules.owner_camp(i)
		if ow != null:
			lines.append("[color=#9a917e]%s 범위 · 보급권[/color]" % ow.name)
		elif rules.in_supply(i):
			lines.append("[color=#9a917e]보급권[/color]")
	var ps: Array = rules.players_at(i)
	if not ps.is_empty():
		lines.append("부족민 %d명" % ps.size())
	var a: GameRules.Unit = rules.animal_at(i)
	if a != null:
		var col: String = "#d9d0b8" if a.side() == GameRules.Side.PREY else "#e3a493"
		lines.append("[b][color=%s]%s[/color][/b] %s   체력 %d/%d" % [col, a.name(), stat_text(a), a.hp, a.info()["hp"]])
		if sel_unit != null and rules.units.has(sel_unit):
			var oo: Array = rules.attack_outcomes(sel_unit, a)
			var odds: int = int(round(oo[0] * 100.0))
			var oc: String = "#9fd38a" if odds >= 60 else ("#d9b46a" if odds >= 40 else "#e07a5f")
			var note: String = "  [color=#9a917e](곁으로 가야 함)[/color]"
			if rules.is_adjacent(sel_unit.tile, i):
				var bits: Array = []
				var up: int = int(round(rules.uphill_defense(i, sel_unit.tile) * 100.0))
				if up > 0:
					bits.append("오르막 +%d%%" % up)
				if rules.river_between(sel_unit.tile, i):
					bits.append("도하 +%d%%" % int(round(GameRules.RIVER_CROSS_DEFENSE * 100.0)))
				note = "  [color=#d9b46a](방어 %s)[/color]" % ", ".join(bits) if not bits.is_empty() else ""
			lines.append("공격 승률 [b][color=%s]%d%%[/color][/b]%s" % [oc, odds, note])
			var rpct: int = int(round((oo[1] + oo[2]) * 100.0))
			if rpct > 0:
				var who: String = "부족민" if oo[1] > 0.0 else a.name()
				lines.append("[color=#9a917e]%s 후퇴 %d%%, 쓰러짐 %d%%[/color]" % [who, rpct, int(round(oo[3] * 100.0))])
	info_lbl.text = "\n".join(lines)
	_fit_panels.call_deferred()

