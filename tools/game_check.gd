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
	var pu: Array = gr.player_units()
	check(pu[0].tile != pu[1].tile, "시작 부족민 둘은 서로 다른 칸")
	var crowd := 0
	for u in gr.units:
		if u.side() != GameRules.Side.PLAYER and (gr.within(pu[0].tile, 2).has(u.tile) or gr.within(pu[1].tile, 2).has(u.tile)):
			crowd += 1
	check(crowd == 0, "시작 부족민 2칸 이내에 동물 없음")
	for k in ["deer", "bison", "boar", "wolf", "bear", "tiger"]:
		check(kinds.get(k, 0) > 0, "동물 배치: " + k)
	for r in range(1, GameRules.Res.size()):
		check(counts[GameRules.RES_NAMES[r]] > 0, "식량 자원 배치: " + GameRules.RES_NAMES[r])

	# 전투 확률
	check(absf(GameRules.win_chance(0.5, 3, 3) - 0.5) < 1e-6, "같은 힘, 같은 체력이면 50%")
	check(GameRules.win_chance(0.25, 3, 3) < 0.2, "방어가 셋 배면 승률 낮음")

	# 야영지 전 (떠도는 무리): 채집·사냥한 식량도 국가 창고로
	var a: GameRules.Unit = gr.player_units()[0]
	check(gr.in_supply(a.tile) and gr.food_store == 0, "야영지 전에는 무리 전체가 보급권")
	var hunt0: int = gr._take_meat(a, 6)
	check(hunt0 == 6 and gr.food_store == 6 and a.carry == GameRules.START_CARRY, "야영지 전에 사냥한 고기가 국가 창고로")
	gr.food_store = 0

	# 야영지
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
	# 국가 식량 창고: 모든 인구가 턴마다 1. 땅은 산출이 없다.
	check(b.carry == GameRules.START_CARRY, "처음 부족민은 휴대 식량 %d" % GameRules.START_CARRY)
	check(gr.food_store == GameRules.START_CARRY, "야영지를 세운 부족민의 식량은 국가 창고로")
	check(gr.camp_net(camp) == 0, "인구 1 야영지, 농지 없음: 모닥불 +1, 먹는 양 −1 → 턴당 0")
	check(gr.in_supply(b.tile), "야영지 칸은 보급권")
	gr.reserve_turns = 10
	var s0: int = gr.food_store
	var c0: int = b.carry
	gr.end_turn()
	check(gr.food_store == s0 + 1 - 2 and b.carry == c0, "보급권 안: 모닥불 +1, 야영지 인구와 부족민 모두 창고에서 먹음 (휴대 식량은 그대로)")
	check(gr.gold == 1 and gr.science == 1, "야영지 인구 1: 골드 +1, 연구 +1")
	b.carry = 1
	gr.food_store = 10
	gr.end_turn()
	check(b.carry == GameRules.CARRY_MAX and gr.food_store == 10 + 1 - 2 - 4, "보급권 안 유닛은 턴 끝에 휴대 식량을 가득 채움")
	# 보급권 밖은 휴대 식량만
	var far_t: int = -1
	var big: Dictionary = gr.within(camp.tile, camp.radius + GameRules.SUPPLY_EXTRA + 2)
	for j in big:
		if big[j] == camp.radius + GameRules.SUPPLY_EXTRA + 1 and gr.is_land(j) and gr.unit_at(j) == null:
			far_t = j
			break
	check(far_t >= 0 and not gr.in_supply(far_t), "보급권 밖 칸 (범위 %d + %d)" % [camp.radius, GameRules.SUPPLY_EXTRA])
	var home_t: int = b.tile
	gr._move_to(b, far_t)
	gr.food_store = 10
	gr.end_turn()
	check(b.carry == GameRules.CARRY_MAX - 1 and gr.food_store == 10, "보급권 밖: 휴대 식량에서 1, 창고는 야영지만 (모닥불 +1 −1)")
	b.carry = 0
	gr.end_turn()
	check(b.hp == 2, "보급권 밖에서 휴대 식량이 없으면 체력 −1")
	b.hp = 3
	gr._move_to(b, home_t)

	# 연구: 농업 → 농지
	check(gr.farm_block_reason(b) != "", "농업 전에는 농지 불가")
	check(gr.set_research("agriculture"), "농업 연구 시작")
	var guard: int = 0
	while not gr.has_tech("agriculture") and guard < 40:
		guard += 1
		gr.food_store = 20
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
		gr.food_store = 4
		var farm: GameRules.Farm = gr.build_farm(b)
		check(farm != null and farm.pop == 1 and gr.farm_at(ft) == farm, "농지 세움, 일꾼 1")
		check(gr.population() == popb, "농지를 세워도 총 인구 그대로 (일꾼도 인구)")
		check(gr.food_store == 6, "일꾼이 들고 있던 식량이 국가 창고로")
		check(g.structure[ft] == TileLayers.Struct.FARM, "경작지 시설 레이어")
		check(gr.owner_camp(ft) == camp, "농지가 가장 가까운 야영지에 딸림")
		check(gr.camp_net(camp) == 1 and gr.food_income() == 3, "농지 +2, 모닥불 +1, 인구 1과 일꾼 1이 먹어 −2")
		var spare := gr.spawn("tribe", ft)
		check(gr.farm_join_block_reason(spare) != "", "농지 일꾼은 최대 1")
		gr.remove_unit(spare)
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
			gr.food_store = 20
			gr.end_turn()
		check(gr.has_tech("pottery"), "토기를 깨침")
		check(gr.camp_net(camp) == 2, "토기: 야영지 식량 +1 → 턴당 +2")
		gr.food_store = 3
		var out := gr.release_farm(farm)
		check(out != null and farm.pop == 0 and gr.farm_at(ft) == farm and out.carry == 3, "농지 일꾼 내보내기, 창고에서 휴대 식량 챙김")
		check(gr.join_farm(out) and farm.pop == 1, "다시 일꾼으로")

	# 자연 증가: 다 먹은 정착지에 인구 × 증가율이 쌓여 1이 되면 +1
	gr.reserve_turns = 3
	var base: int = gr.reserve_amount()
	check(absf(gr.plenty_mult(base) - 0.5) < 1e-6 and gr.plenty_mult(base / 2) == 0.0 and absf(gr.plenty_mult(base * 3) - 1.5) < 1e-6, "국고 여유 배수: 기준 0.5, 절반 이하 0, 많으면 1.5")
	camp.growth = 0.0
	gr.food_store = 0
	gr.end_turn()
	check(camp.growth == 0.0 and camp.pop == 1, "창고가 빠듯하면 자라지 않음")
	gr.food_store = 1000
	var turns_g: int = 0
	while camp.pop == 1 and turns_g < 30:
		turns_g += 1
		gr.food_store = 1000
		gr.end_turn()
	print("넉넉한 창고에서 인구 1 → 2: %d턴" % turns_g)
	check(camp.pop == 2 and turns_g <= 8, "창고가 넉넉하면 인구 1도 몇 턴 안에 자람")
	gr.set_camp_policy(camp, GameRules.Policy.RESTRAIN)
	var g0: float = camp.growth
	gr.food_store = 1000
	gr.end_turn()
	check(camp.growth == g0 and camp.pop == 2, "억제: 자라지 않음")
	gr.set_camp_policy(camp, GameRules.Policy.ENCOURAGE)
	check(gr.camp_growth_rate(camp, 1.0) > GameRules.GROWTH_BASE * 2 * 1.4, "장려: 증가율 ×1.5")
	gr.set_camp_policy(camp, GameRules.Policy.NORMAL)
	check(absf(gr.camp_growth_rate(camp, 1.0) - GameRules.GROWTH_BASE * 2) < 1e-6, "보통: 인구 × 기본 증가율")
	camp.growth = 0.0

	# 배분 순서와 등급
	var c2t: int = -1
	for j in gr.within(camp.tile, 5):
		if gr.is_land(j) and gr.unit_at(j) == null and gr.farm_at(j) == null and gr.within(j, 2).keys().all(func(t): return gr.camp_at(t) == null):
			c2t = j
			break
	var u2 := gr.spawn("tribe", c2t)
	var camp2: GameRules.Camp = gr.found_camp(u2)
	check(camp2 != null and gr.camps[1] == camp2, "두 번째 야영지는 배분 순서 2번")
	var eater := gr.spawn("tribe", camp.tile)
	eater.carry = 0
	var q: Array = gr.food_queue()
	check(q[0].has("camp") and q[0]["camp"] == camp and q[1]["camp"] == camp2 and q[2].has("unit"), "기본: 정착지(설립 순) → 보통 유닛")
	gr.units_first = true
	check(gr.food_queue()[0].has("unit"), "유닛을 정착지보다 먼저")
	gr.units_first = false
	gr.set_unit_grade(eater, GameRules.Grade.FIRST)
	check(gr.food_queue()[0].has("unit"), "우선 등급 유닛은 정착지보다 먼저")
	gr.set_unit_grade(eater, -1)
	check(gr.move_camp_order(camp2, -1) and gr.camps[0] == camp2, "정착지 순서 바꾸기")
	gr.move_camp_order(camp2, 1)
	# 창고가 모자라면 뒤 순서가 굶는다: 야영지 1(인구2+일꾼1=3), 야영지 2(1), 유닛 1
	gr.food_store = 0
	for f2 in gr.farms:
		f2.pop = 0
	var plan: Dictionary = gr.food_plan()
	print("배분 계획: 들어옴 %d, 먹음 %d" % [plan["income"], plan["eat"]])
	var inc: int = plan["income"]
	gr.food_store = 2 - inc
	plan = gr.food_plan()
	check(plan["queue"][0]["got"] == plan["queue"][0]["need"] and plan["queue"][1]["got"] < plan["queue"][1]["need"], "창고 2: 앞 야영지는 먹고 뒤 야영지는 모자람")
	var pop1: int = camp.pop
	var pop2: int = camp2.pop
	gr.end_turn()
	check(camp.pop == pop1 and (camp2.pop == pop2 - 1 or not gr.camps.has(camp2)), "모자란 야영지만 인구 −1")
	check(eater.hp == 2 or not gr.units.has(eater), "뒤 순서 유닛은 굶어 체력 −1")
	for f2 in gr.farms:
		f2.pop = 1
	if gr.units.has(eater):
		gr.remove_unit(eater)
	if gr.camps.has(camp2):
		gr._remove_camp(camp2)
	camp.pop = 1
	gr.food_store = 50
	gr.reserve_turns = 10

	# 제한을 넘는 성장과 불만 인구
	camp.pop = 3
	camp.growth = 0.99
	gr.food_store = 1000
	gr.end_turn()
	check(camp.pop == 4 and GameRules.camp_unrest(camp.pop) == 1, "제한(3)을 넘어 인구 4, 불만 1")
	check(absf(gr.camp_growth_rate(camp, 1.0) - 4 * GameRules.GROWTH_BASE * 0.75) < 1e-6, "불만 비율(1/4)만큼 증가율이 줄어듦")
	check(GameRules.camp_yield(4, 1) == 3, "불만 1/4 (25%): 일하는 3명만 골드·연구")
	check(GameRules.camp_yield(5, 1) == 1, "불만 2/5 (40%): 일하는 3명의 절반 (내림)")
	var rel := gr.release_unit(camp)
	check(rel != null and camp.pop == 3 and GameRules.camp_unrest(camp.pop) == 0, "불만 인구를 부족민으로 내보냄")
	gr.remove_unit(rel)
	camp.pop = 5
	for f2 in gr.farms:
		f2.pop = 0
	gr.food_store = -gr.food_income() + 2   # 들어올 식량 포함 2: 5명 가운데 3명이 못 먹음
	gr.end_turn()
	check(camp.pop == 2 and camp.growth == 0.0, "못 먹은 사람 수만큼 인구 감소 (5 → 2, 불만 인구부터), 쌓인 증가는 0으로")
	for f2 in gr.farms:
		f2.pop = 1
	camp.pop = 1
	gr.food_store = 50
	gr.reserve_turns = 10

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
		check(out.carry == GameRules.CARRY_MAX, "국가 창고에서 휴대 식량을 채워 나옴")

	# 턴 여러 번 돌려도 오류 없이 동물 수 유지
	for _t in 30:
		gr.end_turn()
	print("30턴 뒤 동물 %d / 목표 %d, 턴 %d" % [gr.count_animals(), gr.animal_target, gr.turn])
	check(gr.count_animals() > gr.animal_target * 0.7, "동물이 다시 생겨 수를 유지")
	for line in gr.events.slice(-8):
		print("  ", line)
	# 강 방어: 강변 칸 자체에는 보정이 없고, 강을 건너 공격받을 때만 +50%
	var ra: int = -1
	var rb: int = -1
	var rc: int = -1
	for i in g.n:
		if g.is_river[i] == 0 or not gr.is_land(i):
			continue
		var cross: int = -1
		var dry: int = -1
		for j in gr.neighbors(i):
			if not gr.is_land(j):
				continue
			if gr.river_between(i, j):
				cross = j
			else:
				dry = j
		if cross >= 0 and dry >= 0:
			ra = i
			rb = cross
			rc = dry
			break
	check(ra >= 0, "강을 사이에 둔 땅 칸 찾음")
	if ra >= 0:
		check(gr.river_between(rb, ra), "강 변은 양쪽 칸에서 같게 보임")
		var dv: GameRules.Unit = gr.spawn("deer", ra)
		var rbase: float = float(dv.info()["d"]) * gr.terrain_defense(ra)
		var dd: float = float(dv.info()["d"])
		check(is_equal_approx(gr.defense_of(dv, rc), dd * (gr.terrain_defense(ra) + gr.uphill_defense(ra, rc))), "강을 건너지 않은 공격: 강 보정 없음")
		check(is_equal_approx(gr.defense_of(dv, rb), dd * (gr.terrain_defense(ra) + gr.uphill_defense(ra, rb) + 0.5)), "도하 공격: 방어 +50%")
		check(is_equal_approx(rbase, dd * gr.terrain_defense(ra)), "강변 칸 자체에는 보정 없음")
		gr.remove_unit(dv)
	# 고도: 구릉·산지 자체 보정 없음, 오르막 공격만 300m 마다 +25% (최대 +75%), 내리막 0
	var hi: int = -1
	var lo: int = -1
	for i in g.n:
		if not gr.is_land(i):
			continue
		for j in gr.neighbors(i):
			if gr.is_land(j) and g.height_m(i) - g.height_m(j) > 600.0:
				hi = i
				lo = j
				break
		if hi >= 0:
			break
	check(hi >= 0, "고도 차 600m 넘는 이웃 칸 찾음")
	if hi >= 0:
		var dh: float = g.height_m(hi) - g.height_m(lo)
		check(is_equal_approx(gr.uphill_defense(hi, lo), minf(dh / 300.0 * 0.25, 0.75)), "오르막 공격: 300m마다 방어 +25%% (차 %d m → +%d%%)" % [int(dh), int(round(gr.uphill_defense(hi, lo) * 100.0))])
		check(gr.uphill_defense(lo, hi) == 0.0, "내리막 공격: 고도 보정 없음")
	var mt: int = -1
	for i in g.n:
		if gr.is_land(i) and g.relief[i] == 2 and g.veg[i] != GameRules.L.Veg.FOREST and g.veg[i] != GameRules.L.Veg.WETLAND:
			mt = i
			break
	if mt >= 0:
		check(gr.terrain_defense(mt) == 1.0, "산지 칸 자체에는 방어 보정 없음")
	print("FAILS: %d" % fails)
	quit(1 if fails > 0 else 0)
