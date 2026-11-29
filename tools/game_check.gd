extends SceneTree
## 채집·인구 순환 규칙 점검: godot --headless -s tools/game_check.gd
## 시작 배치, 야영지, 채집, 성장, 내보내기, 전투 확률, 턴 진행을 돌려 보고 기대와 다르면 FAIL 을 찍는다.

const GameRules := preload("res://scripts/game_rules.gd")

var fails: int = 0


func check(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
	print(("ok   " if ok else "FAIL ") + what)


func _init() -> void:
	var hs := HexSphere.new()
	hs.build(6)
	var g := WorldGen.new()
	g.seed_value = 3
	g.generate(hs)
	var t0: int = Time.get_ticks_msec()
	var gr := GameRules.new()
	gr.setup(g, 3)
	print("setup %d ms" % (Time.get_ticks_msec() - t0))
	var counts := {}
	for r in GameRules.Res.size():
		counts[GameRules.RES_NAMES[r]] = 0
	for i in g.n:
		counts[GameRules.RES_NAMES[gr.res_kind[i]]] += 1
	print("자원: ", counts)
	var kinds := {}
	for u in gr.units:
		kinds[u.kind] = kinds.get(u.kind, 0) + 1
	print("유닛: ", kinds, " 목표 동물 수 ", gr.animal_target)
	check(gr.player_units().size() == 2, "시작 부족민 2명")
	check(gr.population() == 2, "시작 인구 2")
	check(gr.is_land(gr.start_tile), "시작 칸이 땅")
	for k in ["deer", "bison", "boar", "wolf", "bear", "tiger"]:
		check(kinds.get(k, 0) > 0, "동물 배치: " + k)
	for r in range(1, GameRules.Res.size()):
		check(counts[GameRules.RES_NAMES[r]] > 0, "식량 자원 배치: " + GameRules.RES_NAMES[r])

	# 전투 확률
	check(absf(GameRules.win_chance(0.5, 3, 3) - 0.5) < 1e-6, "같은 힘, 같은 체력이면 50%")
	check(GameRules.win_chance(0.25, 3, 3) < 0.2, "방어가 셋 배면 승률 낮음")

	# 야영지
	var a: GameRules.Unit = gr.player_units()[0]
	var b: GameRules.Unit = gr.player_units()[1]
	var camp: GameRules.Camp = gr.found_camp(a)
	check(camp != null and camp.pop == 1, "야영지 설치, 인구 1")
	check(gr.population() == 2, "설치해도 총 인구 그대로 (유닛 1 = 인구 1)")
	check(gr.camp_block_reason(b) != "", "같은 칸에 또 설치 불가")

	# 순환 점검이 포식자 운에 좌우되지 않게 포식자를 치운다
	for u in gr.units.duplicate():
		if u.side() == GameRules.Side.PREDATOR:
			gr.remove_unit(u)
	gr.animal_target = gr.count_animals()
	# 식량 소비: 모든 인구가 턴마다 1. 땅은 산출이 없다.
	check(b.carry == GameRules.START_CARRY, "처음 부족민은 식량 %d을 들고 옴" % GameRules.START_CARRY)
	check(camp.food == GameRules.START_CARRY, "야영지를 세운 부족민의 식량이 창고로")
	check(gr.camp_net(camp) == -1, "인구 1 야영지, 농지 없음: 턴당 식량 -1 (땅 산출·모닥불 없음)")
	var f0: int = camp.food
	var c0: int = b.carry
	gr.end_turn()
	check(camp.food == f0 - 1, "야영지 인구가 창고에서 1을 먹음")
	check(b.carry == c0 - 1, "부족민은 들고 있는 식량에서 1을 먹음")
	check(gr.gold == 1 and gr.science == 1, "야영지 인구 1: 골드 +1, 연구 +1")

	# 연구: 농업 → 농지
	check(gr.farm_block_reason(b) != "", "농업 전에는 농지 불가")
	check(gr.set_research("agriculture"), "농업 연구 시작")
	var guard: int = 0
	while not gr.has_tech("agriculture") and guard < 40:
		guard += 1
		camp.food = 5
		b.carry = 5
		gr.end_turn()
	check(gr.has_tech("agriculture"), "농업을 깨침 (%d턴)" % guard)
	check(gr.researching == "pottery", "다음 연구는 토기로 저절로")
	var ft: int = -1
	for j in gr.neighbors(camp.tile):
		if gr.is_land(j) and gr.animal_at(j) == null and gr.camp_at(j) == null and TileLayers.can_build(g, j, TileLayers.Struct.FARM):
			ft = j
			break
	check(ft >= 0, "야영지 곁에 농지 칸이 있음")
	if ft >= 0:
		gr._move_to(b, ft)
		b.carry = 2
		var popb: int = gr.population()
		camp.food = 4
		var farm: GameRules.Farm = gr.build_farm(b)
		check(farm != null and farm.pop == 1 and gr.farm_at(ft) == farm, "농지 세움, 일꾼 1")
		check(gr.population() == popb, "농지를 세워도 총 인구 그대로 (일꾼도 인구)")
		check(camp.food == 6, "일꾼이 들고 있던 식량이 야영지로")
		check(g.structure[ft] == TileLayers.Struct.FARM, "경작지 시설 레이어")
		check(gr.owner_camp(ft) == camp, "농지가 가장 가까운 야영지에 딸림")
		check(gr.camp_net(camp) == 0, "농지 +2, 인구 1과 일꾼 1이 먹어 -2: 턴당 0")
		var spare := gr.spawn("tribe", ft)
		check(gr.farm_join_block_reason(spare) != "", "농지 일꾼은 최대 1")
		gr.remove_unit(spare)
		# 범위: 범위 밖으로 밀어내면 소속이 없어진다
		gr.set_camp_radius(camp, 1)
		check(gr.owner_camp(ft) == camp, "범위 1에도 이웃 농지는 딸림")
		var far2: int = -1
		var a2: Dictionary = gr.within(camp.tile, 2)
		for j in a2:
			if a2[j] == 2 and gr.is_land(j) and gr.animal_at(j) == null:
				far2 = j
				break
		if far2 >= 0:
			var probe := gr.spawn("tribe", far2)
			check(gr.farm_block_reason(probe) != "", "범위 1이면 2칸 떨어진 곳에는 농지 불가")
			gr.set_camp_radius(camp, 2)
			check(gr.owner_camp(far2) == camp, "범위 2로 넓히면 2칸 떨어진 칸도 범위 안")
			gr.remove_unit(probe)
		while not gr.has_tech("pottery") and guard < 80:
			guard += 1
			camp.food = 5
			gr.end_turn()
		check(gr.has_tech("pottery"), "토기를 깨침")
		check(gr.camp_net(camp) == 1, "토기: 야영지 식량 +1 → 턴당 +1")
		var out := gr.release_farm(farm)
		check(out != null and farm.pop == 0 and gr.farm_at(ft) == farm, "농지 일꾼 내보내기, 농지는 남음")
		check(gr.camp_net(camp) == 0, "빈 농지는 식량을 내지 않음 (토기 +1, 인구 -1)")
		check(gr.join_farm(out) and farm.pop == 1, "다시 일꾼으로")

	# 성장: 창고가 기준만큼 차면 인구 +1
	camp.food = GameRules.growth_need(camp.pop)
	gr.end_turn()
	check(camp.pop == 2, "창고가 차서 인구 2")
	gr.end_turn()
	check(gr.gold > 0 and gr.science_per_turn() == 2, "인구 2: 연구 +2")

	# 굶주림: 들고 있는 것도 창고도 없으면 체력이 준다
	var hungry := gr.spawn("tribe", camp.tile)
	var hungry_tile: int = -1
	for j in gr.within(camp.tile, 5):
		if gr.is_land(j) and gr.unit_at(j) == null and gr.within(camp.tile, 5)[j] >= 4:
			hungry_tile = j
			break
	gr._move_to(hungry, hungry_tile)
	camp.food = 0
	for fm in gr.farms:
		fm.pop = 0   # 농지 일꾼을 잠깐 빼서 야영지 식량이 모자라게
	gr.end_turn()
	for fm in gr.farms:
		fm.pop = 1
	check(hungry.hp == 2, "먹을 것이 없는 부족민은 체력 -1")
	check(camp.pop == 1, "창고가 바닥난 야영지는 인구 -1")
	gr.remove_unit(hungry)

	# 후퇴: 이동력이 높은 부족민(2)은 들소(1)를 공격하다 체력 1이 되면 물러난다
	var deaths: int = 0
	var retreats: int = 0
	var sim := gr.spawn("tribe", camp.tile)
	var bt: int = -1
	for j in gr.neighbors(camp.tile):
		if gr.is_land(j) and gr.unit_at(j) == null and gr.farm_at(j) == null:
			bt = j
			break
	for _k in 60:
		sim.hp = 3
		sim.mp = 2
		var bison := gr.spawn("bison", bt)
		bison.hp = 3
		var msg2: String = gr.attack(sim, bison)
		if not gr.units.has(sim):
			deaths += 1
			sim = gr.spawn("tribe", camp.tile)
		elif sim.hp == 1 and gr.units.has(bison):
			retreats += 1
		if gr.units.has(bison):
			gr.remove_unit(bison)
	gr.fights.clear()
	print("들소 공격 60번: 후퇴 %d, 쓰러짐 %d" % [retreats, deaths])
	check(deaths == 0 and retreats > 0, "빠른 쪽은 체력 1에서 물러나 쓰러지지 않음")
	var oo: Array = GameRules.fight_odds(0.4, 3, 3, true, false)
	check(absf(oo[0] + oo[1] + oo[2] + oo[3] - 1.0) < 1e-6 and oo[3] == 0.0, "후퇴하는 공격자는 질 확률 0, 확률 합 1")
	var wolf := gr.spawn("wolf", bt)
	check(not gr.can_retreat(sim, wolf) and not gr.can_retreat(wolf, sim), "이동력이 같으면 후퇴 없음")
	gr.remove_unit(wolf)
	var bear := gr.spawn("bear", bt)
	sim.hp = 3
	var dtile: int = camp.tile
	gr._move_to(sim, dtile)
	var def_retreats: int = 0
	var ok_def := true
	for _k in 30:
		sim.hp = 3
		bear.hp = 3
		bear.mp = 1
		if not gr.is_adjacent(bear.tile, sim.tile):
			break
		gr.attack(bear, sim)
		if not gr.units.has(sim):
			ok_def = false
			break
		if sim.tile != dtile:
			def_retreats += 1
		if not gr.units.has(bear):
			bear = gr.spawn("bear", bt)
		if not gr.is_adjacent(bear.tile, sim.tile):
			gr._move_to(sim, dtile)
			if not gr.is_adjacent(bear.tile, sim.tile):
				break
	gr.fights.clear()
	print("곰 공격 30번: 부족민 후퇴 %d" % def_retreats)
	check(ok_def and def_retreats > 0, "곰(이동력 1)에게 공격받은 부족민도 체력 1에서 물러남")
	if gr.units.has(bear):
		gr.remove_unit(bear)
	gr.remove_unit(sim)
	camp.food = 10

	# 사냥: 체력을 붙여 둔 부족민으로 사슴 공격
	var hunter: GameRules.Unit = gr.spawn("tribe", camp.tile)
	var deer: GameRules.Unit = null
	for j in gr.neighbors(camp.tile):
		if gr.unit_at(j) == null and gr.is_land(j):
			deer = gr.spawn("deer", j)
			break
	if deer != null:
		var odds: float = gr.attack_odds(hunter, deer)
		print("사슴 사냥 승률 %.0f%%" % (odds * 100))
		var msg: String = gr.order_move(hunter, deer.tile)
		print(msg)
		check(msg != "", "곁의 동물을 누르면 공격")
		check(not gr.units.has(deer) or not gr.units.has(hunter), "전투 뒤 한쪽이 쓰러짐")
		check(not gr.fights.is_empty() and gr.fights[-1]["rounds"].size() >= 2, "전투가 합마다 기록됨 (화면에서 한 칸씩 깎임)")
		gr.fights.clear()

	# 쉬면 한 턴에 한 칸 회복 (야영지 안에서도 한 칸)
	var rest: GameRules.Unit = gr.spawn("tribe", camp.tile)
	rest.hp = 1
	rest.carry = 3
	gr.end_turn()
	check(rest.hp == 2, "쉰 부족민은 한 턴에 체력 한 칸 회복")
	check(GameRules.KINDS["tribe"]["a"] == 2 and GameRules.KINDS["tribe"]["d"] == 2 and GameRules.KINDS["tribe"]["mp"] == 2, "부족민 2/2/2")

	# 인구 1 야영지에서 내보내면 야영지가 사라진다
	var lone := gr.spawn("tribe", camp.tile)
	var far: int = -1
	for j in gr.within(camp.tile, 6):
		if gr.is_land(j) and gr.unit_at(j) == null and gr.within(j, 2).keys().all(func(t): return gr.camp_at(t) == null):
			far = j
			break
	if far >= 0:
		gr._move_to(lone, far)
		lone.carry = 4
		var c2 = gr.found_camp(lone)
		var before: int = gr.population()
		var out = gr.release_unit(c2)
		check(out != null and gr.camp_at(far) == null and not gr.camps.has(c2), "인구 1 야영지에서 내보내면 야영지가 사라짐")
		check(gr.population() == before, "야영지가 사라져도 총 인구 그대로")
		check(out.carry == 4, "창고 식량을 들고 나옴")

	# 턴 여러 번 돌려도 오류 없이 동물 수 유지
	for _t in 30:
		gr.end_turn()
	print("30턴 뒤 동물 %d / 목표 %d, 턴 %d" % [gr.count_animals(), gr.animal_target, gr.turn])
	check(gr.count_animals() > gr.animal_target * 0.7, "동물이 다시 생겨 수를 유지")
	for line in gr.events.slice(-8):
		print("  ", line)
	print("FAILS: %d" % fails)
	quit(1 if fails > 0 else 0)
