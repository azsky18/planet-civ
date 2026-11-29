extends SceneTree
## 세이브·불러오기 점검: godot --headless -s tools/save_check.gd
## 몇 턴 진행 → 저장 → 같은 시드로 새로 만든 세계에 불러오기 → 상태가 같은지, 그 뒤 몇 턴을 더 돌려도 똑같이 흘러가는지 본다.

const GameRules := preload("res://scripts/game_rules.gd")
const SaveStore := preload("res://scripts/save_store.gd")

var fails: int = 0


func check(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
	print(("ok   " if ok else "FAIL ") + what)


func world(seed_v: int) -> WorldGen:
	var hs := HexSphere.new()
	hs.build(6)
	var g := WorldGen.new()
	g.seed_value = seed_v
	g.generate(hs)
	return g


func _init() -> void:
	var seed_v := 7
	var a := GameRules.new()
	a.setup(world(seed_v), seed_v)
	var first: GameRules.Unit = a.player_units()[0]
	var camp0 = a.found_camp(first)
	check(camp0 != null, "야영지 세움")
	# v9.1 상태도 저장되는지: 농지, 연구, 골드, 야영지 범위
	a.food_store = 30
	a.units_first = true
	a.reserve_turns = 7
	camp0.radius = 3
	a.techs.append("agriculture")
	a.set_research("pottery")
	var worker: GameRules.Unit = a.player_units()[0]
	for j in a.neighbors(camp0.tile):
		if a.is_land(j) and a.animal_at(j) == null:
			a._move_to(worker, j)
			if a.build_farm(worker) != null:
				break
	check(a.farms.size() == 1, "농지 세움")
	a.spawn("tribe", camp0.tile).carry = 9
	for _t in 6:
		for u in a.player_units():
			var j: int = a.neighbors(u.tile)[0]
			if a.is_land(j):
				a.order_move(u, j)
		a.end_turn()
	a.fights.clear()
	var before: Dictionary = a.to_save()
	check(SaveStore.write("check", {"seed": seed_v, "turn": a.turn, "pop": a.population()}, {"rules": before}) == "", "파일 쓰기")
	var h: Dictionary = SaveStore.header("check")
	check(int(h.get("turn", 0)) == a.turn, "머리말 턴 %d" % a.turn)
	print("목록 표시: ", SaveStore.describe(h))
	var data: Dictionary = SaveStore.read("check")
	check(not data.is_empty(), "파일 읽기")
	var b := GameRules.new()
	var why: String = b.load_save(world(int(data["header"]["seed"])), data["body"]["rules"])
	check(why == "", "불러오기 " + why)
	check(var_to_str(b.to_save()) == var_to_str(before), "불러온 상태가 저장한 상태와 같음")
	check(b.units.size() == a.units.size() and b.camps.size() == a.camps.size(), "유닛 %d, 야영지 %d" % [b.units.size(), b.camps.size()])
	check(b.farms.size() == 1 and b.farm_at(a.farms[0].tile) != null, "농지 복원")
	check(b.gold == a.gold and b.science == a.science and b.researching == a.researching and b.techs == a.techs and b.has_tech("agriculture"), "골드 %d, 연구 %d, 연구 중 기술, 아는 기술" % [b.gold, b.science])
	check(b.camps[0].radius == 3 and b.food_store == a.food_store and b.units_first and b.reserve_turns == 7, "야영지 범위, 국가 식량 창고, 배분 설정 복원")
	check(b.camp_at(a.camps[0].tile) != null, "야영지 칸 찾기")
	check(b.gen.structure[a.camps[0].tile] == a.gen.structure[a.camps[0].tile], "야영지 시설 레이어")
	var occ_ok := true
	for t in a.occ:
		if b.occ.get(t, []).size() != a.occ[t].size():
			occ_ok = false
	check(occ_ok, "칸별 유닛 목록 복원")
	for _t in 8:
		a.end_turn()
		b.end_turn()
	a.fights.clear()
	b.fights.clear()
	check(var_to_str(a.to_save()) == var_to_str(b.to_save()), "불러온 뒤 8턴 더 진행해도 원래 게임과 똑같음 (난수 상태 복원)")
	var bad := GameRules.new()
	check(bad.load_save(world(3), before) != "", "다른 시드의 세계에는 불러오기를 거부")
	DirAccess.remove_absolute(SaveStore.path("check"))
	print("FAIL %d" % fails if fails > 0 else "ALL OK")
	quit(1 if fails > 0 else 0)
