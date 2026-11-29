extends RefCounted
## 세이브 파일 읽고 쓰기. user://saves/<칸>.sav 에 머리말(목록에 보여 줄 짧은 정보)과 본문을 차례로 store_var 로 쓴다.
## 객체는 넣지 않고 기본 자료형만 넣는다 (store_var 는 64비트 정수와 Packed 배열을 그대로 지킨다).
## 다른 스크립트에서는 preload 로 쓴다 (새 class_name 은 PC 에서 편집기 없이 실행하면 못 찾는다).

const DIR := "user://saves"
const VERSION := 4   # v10.0: 기복을 경사로 다시 정함 -> 같은 시드라도 세계가 달라져 v9.9 이전 세이브는 받지 않음
const SLOTS := ["auto", "quick", "1", "2", "3"]
const SLOT_NAMES := {"auto": "자동 저장", "quick": "빠른 저장", "1": "저장 칸 1", "2": "저장 칸 2", "3": "저장 칸 3"}
## 불러오기를 고른 칸을 다음 장면(game.tscn)에 넘길 때 쓰는 Engine 메타 키
const PENDING_KEY := "planet_civ_pending_load"


static func path(slot: String) -> String:
	return "%s/%s.sav" % [DIR, slot]


static func exists(slot: String) -> bool:
	return FileAccess.file_exists(path(slot))


## 성공하면 "", 실패하면 까닭을 돌려준다.
static func write(slot: String, header: Dictionary, body: Dictionary) -> String:
	DirAccess.make_dir_recursive_absolute(DIR)
	var h := header.duplicate()
	h["version"] = VERSION
	h["saved_at"] = int(Time.get_unix_time_from_system())
	# 먼저 임시 파일에 다 쓴 뒤 바꿔 끼워, 쓰다 끊겨도 예전 세이브가 남게 한다
	var tmp: String = path(slot) + ".tmp"
	var f := FileAccess.open_compressed(tmp, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return "파일을 열 수 없음 (%s)" % error_string(FileAccess.get_open_error())
	f.store_var(h)
	f.store_var(body)
	f.close()
	var err: int = DirAccess.rename_absolute(tmp, path(slot))
	if err != OK:
		return "파일을 바꿔 끼울 수 없음 (%s)" % error_string(err)
	return ""


## 머리말만 읽는다. 없거나 망가졌으면 {}.
static func header(slot: String) -> Dictionary:
	if not exists(slot):
		return {}
	var f := FileAccess.open_compressed(path(slot), FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return {}
	var h = f.get_var()
	if typeof(h) != TYPE_DICTIONARY or int(h.get("version", 0)) != VERSION:
		return {}
	return h


## 본문까지 읽어 {"header": .., "body": ..} 로 돌려준다. 실패하면 {}.
static func read(slot: String) -> Dictionary:
	if not exists(slot):
		return {}
	var f := FileAccess.open_compressed(path(slot), FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return {}
	var h = f.get_var()
	var b = f.get_var()
	if typeof(h) != TYPE_DICTIONARY or typeof(b) != TYPE_DICTIONARY:
		return {}
	if int(h.get("version", 0)) != VERSION:
		return {}
	return {"header": h, "body": b}


## 가장 최근에 저장된 칸 (없으면 "")
static func latest() -> String:
	var best: String = ""
	var best_t: int = -1
	for s in SLOTS:
		var h: Dictionary = header(s)
		if not h.is_empty() and int(h.get("saved_at", 0)) > best_t:
			best_t = int(h["saved_at"])
			best = s
	return best


## 목록에 보여 줄 한 줄: "12턴 · 인구 5명 · 11월 29일 13:05"
static func describe(h: Dictionary) -> String:
	if h.is_empty():
		return "비어 있음"
	var t: Dictionary = Time.get_datetime_dict_from_unix_time(int(h.get("saved_at", 0)) + _tz_bias())
	return "%d턴 · 인구 %d명 · 시드 %d · %d월 %d일 %02d:%02d" % [int(h.get("turn", 0)), int(h.get("pop", 0)),
			int(h.get("seed", 0)), t.month, t.day, t.hour, t.minute]


static func _tz_bias() -> int:
	return int(Time.get_time_zone_from_system().get("bias", 0)) * 60
