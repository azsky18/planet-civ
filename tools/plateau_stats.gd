extends SceneTree
## 시드별 고원 개수·크기, 구릉·산지 비율을 출력한다.
## godot --headless --script res://tools/plateau_stats.gd
func _init() -> void:
	var hs := HexSphere.new()
	hs.build(6)
	var tot_pl := 0
	for sd in [1, 2, 3, 4, 5, 6, 7, 8]:
		var g := WorldGen.new()
		g.seed_value = sd
		g.generate(hs)
		var land := 0
		var rc := [0, 0, 0]
		var pt := 0
		for i in hs.count:
			if g._is_dry_land(i):
				land += 1
				rc[g.relief[i]] += 1
				pt += g.plateau[i]
		# 고원 덩어리 수
		var seen := PackedByteArray()
		seen.resize(hs.count)
		var sizes := []
		for i in hs.count:
			if g.plateau[i] == 0 or seen[i] == 1:
				continue
			var st := [i]
			seen[i] = 1
			var c := 0
			while st.size() > 0:
				var a: int = st.pop_back()
				c += 1
				for k in range(hs.nb_offsets[a], hs.nb_offsets[a + 1]):
					var b: int = hs.nb_list[k]
					if g.plateau[b] == 1 and seen[b] == 0:
						seen[b] = 1
						st.append(b)
			sizes.append(c)
		sizes.sort()
		tot_pl += sizes.size()
		print("seed %d land %d flat %d%% hill %d%% mtn %d%% | plateaus %d tiles %d sizes %s lakes %d rivers %d" % [sd, land, 100 * rc[0] / land, 100 * rc[1] / land, 100 * rc[2] / land, sizes.size(), pt, str(sizes), g.stats["lakes"], g.stats["rivers"]])
	print("total plateaus ", tot_pl)
	quit()
