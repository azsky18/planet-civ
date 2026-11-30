extends SceneTree
## 초반 식량 밸런스 시뮬레이션: godot --headless -s tools/food_sim.gd [-- --seeds=20 --turns=60]
## 단순한 봇이 시작 칸에 야영지를 세우고, 남은 부족민 하나로 보급권 안에서 가장 가까운 채집·사냥감을 쫓는다.
## 시드마다 살아남은 턴, 인구, 거둔 식량을 찍고, 굶어 죽은 판 수를 센다.

const GameRules := preload("res://scripts/game_rules.gd")

var seeds: int = 20
var turns: int = 60


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seeds="):
			seeds = int(a.substr(8))
		elif a.begins_with("--turns="):
			turns = int(a.substr(8))
	var hs := HexSphere.new()
	hs.build(6)
	var dead: int = 0
	var pop_sum: int = 0
	var low_pop: int = 0
	for s in seeds:
		var r: Dictionary = run(hs, 1000 + s * 7919)
		print(r["line"])
		if r["dead"]:
			dead += 1
		pop_sum += r["pop"]
		if r["pop"] <= 2:
			low_pop += 1
	print("== %d판: 전멸 %d, 인구 2 이하 %d, 평균 인구 %.1f (%d턴)" % [seeds, dead, low_pop, float(pop_sum) / seeds, turns])
	quit()


func run(hs: HexSphere, seed_v: int) -> Dictionary:
	var g := WorldGen.new()
	g.seed_value = seed_v
	g.generate(hs)
	var gr := GameRules.new()
	gr.setup(g, seed_v)
	var area: Dictionary = gr.within(gr.start_tile, 4)
	var land: int = 0
	var res: int = 0
	for j in area:
		if gr.is_land(j):
			land += 1
		if gr.res_kind[j] != GameRules.Res.NONE and area[j] <= 3:
			res += 1
	var land7: int = 0
	for j in gr.within(gr.start_tile, 7):
		if gr.is_land(j):
			land7 += 1
	var prey: int = 0
	for u in gr.units:
		if u.side() == GameRules.Side.PREY and gr.within(gr.start_tile, 5).has(u.tile):
			prey += 1
	var gathered: int = 0
	var hunted: int = 0
	var died_at: int = -1
	var pu: Array = gr.player_units()
	gr.found_camp(pu[0])
	for t in turns:
		var before: int = gr.food_store
		for u in gr.player_units():
			var got: Array = act(gr, u)
			gathered += got[0]
			hunted += got[1]
		# 넉넉하면 인구 1을 부족민으로 내보낸다 (일손 늘리기)
		for c in gr.camps:
			if c.pop >= 2 and gr.player_units().size() < 2 + gr.camps.size() and gr.food_store >= 6:
				gr.release_unit(c)
		gr.end_turn()
		if gr.game_over or gr.population() == 0:
			died_at = gr.turn
			break
	var line := "seed %7d 땅%2d/%3d 자원%2d 먹잇감%d | 채집 %3d 사냥 %3d | %s 인구 %d 창고 %d" % [seed_v, land, land7, res, prey,
			gathered, hunted, ("%d턴 전멸" % died_at) if died_at > 0 else "생존", gr.population(), gr.food_store]
	return {"line": line, "dead": died_at > 0, "pop": gr.population()}


## 한 부족민의 턴: 곁 먹잇감 사냥 → 채집 → 가장 가까운 목표로 이동. [채집량, 사냥량]
func act(gr, u) -> Array:
	var store0: int = gr.food_store + u.carry
	for j in gr.neighbors(u.tile):
		var a = gr.animal_at(j)
		if a != null and a.side() == GameRules.Side.PREY and gr.attack_odds(u, a) > 0.6 and u.hp >= 2:
			gr.attack(u, a)
			return [0, maxi(gr.food_store + (u.carry if gr.units.has(u) else 0) - store0, 0)]
	if u.hp < 2:
		return [0, 0]   # 쉬어서 회복
	if gr.gather_target(u) >= 0:
		return [gr.gather(u), 0]
	# 가장 가까운 목표 (자원 칸이나 그 곁 물가, 먹잇감 곁)
	var best: int = -1
	var bd: int = 99
	var reach: Dictionary = gr.within(u.tile, 8)
	for j in reach:
		if reach[j] >= bd or not gr.in_supply(j):
			continue
		var want := false
		if gr.res_kind[j] != GameRules.Res.NONE and gr.res_amt[j] > 0:
			want = true
		var a = gr.animal_at(j)
		if a != null and a.side() == GameRules.Side.PREY:
			want = true
		if want:
			var goal: int = j
			if not gr.is_land(j):
				goal = -1
				for k in gr.neighbors(j):
					if gr.is_land(k) and gr.animal_at(k) == null:
						goal = k
						break
			if goal >= 0:
				best = goal
				bd = reach[j]
	if best >= 0:
		gr.order_move(u, best)
	# 다가간 뒤 이동력이 남았으면 곁 먹잇감을 치거나 그 자리에서 채집
	if gr.units.has(u) and u.mp > 0:
		for j in gr.neighbors(u.tile):
			var a = gr.animal_at(j)
			if a != null and a.side() == GameRules.Side.PREY and gr.attack_odds(u, a) > 0.6:
				var s0: int = gr.food_store + u.carry
				gr.attack(u, a)
				return [0, maxi(gr.food_store + (u.carry if gr.units.has(u) else 0) - s0, 0)]
		if gr.gather_target(u) >= 0:
			return [gr.gather(u), 0]
	return [0, 0]
