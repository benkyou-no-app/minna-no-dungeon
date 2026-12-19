class_name Hero
extends RefCounted
## キャラクターの成長・装備・持ち物。データは辞書で持ち、保存も通信もそのままできる。

const MAX_LV := 30
const BAG_MAX := 30
const STORE_MAX := 40
const POTION_MAX := 20
const ENHANCE_MAX := 10

const CLASSES := {
	"knight": {"label": "戦士", "hp": 130, "mp": 40, "atk": 22, "def": 18, "speed": 72.0, "cd": 0.40, "tile": 96,
		"note": "近接と防御が得意。体力が高い", "skills": ["盾なぐり", "雄叫び", "大回転斬り"]},
	"mage": {"label": "魔法使い", "hp": 75, "mp": 90, "atk": 26, "def": 4, "speed": 72.0, "cd": 0.75, "tile": 84,
		"note": "爆発する魔法と範囲攻撃が得意", "skills": ["氷の嵐", "稲妻", "メテオ"]},
	"thief": {"label": "盗賊", "hp": 90, "mp": 50, "atk": 15, "def": 8, "speed": 92.0, "cd": 0.24, "tile": 111,
		"note": "足が速く連撃が得意。宝箱から多くもらえる", "skills": ["影走り", "毒の刃", "千の刃"]},
	"priest": {"label": "僧侶", "hp": 95, "mp": 80, "atk": 18, "def": 10, "speed": 74.0, "cd": 0.55, "tile": 99,
		"note": "味方の回復と支援が得意。幽霊に強い", "skills": ["いやし", "守りの祈り", "大いなる光"]},
	"archer": {"label": "弓使い", "hp": 85, "mp": 55, "atk": 19, "def": 8, "speed": 84.0, "cd": 0.42, "tile": 112,
		"note": "遠くから矢を撃つ", "skills": ["三連射", "貫通矢", "矢の雨"]},
}
## スキル1・2・必殺技の [必要レベル, MP, 待ち時間]
const SKILL_RULES := [[1, 12, 5.0], [3, 20, 10.0], [5, 35, 30.0]]

const RARITY := ["普通", "良質", "希少", "英雄", "伝説", "神話"]
const RARITY_COLOR := [Color(0.82, 0.82, 0.82), Color(0.45, 0.9, 0.45), Color(0.4, 0.65, 1.0), Color(0.8, 0.45, 1.0), Color(1.0, 0.65, 0.15), Color(1.0, 0.3, 0.35)]
const RARITY_MULT := [1.0, 1.25, 1.55, 1.95, 2.5, 3.2]

const SLOTS := ["weapon", "shield", "helm", "armor", "gloves", "boots", "accessory"]
const SLOT_NAME := {"weapon": "武器", "shield": "盾", "helm": "兜", "armor": "鎧", "gloves": "手袋", "boots": "靴", "accessory": "アクセサリー"}
## 種類: 部位, 名前, 使える職業(空なら全員), 基本の能力
const TYPES := {
	"sword": {"slot": "weapon", "name": "剣", "cls": ["knight"], "stats": {"atk": 7}},
	"greatsword": {"slot": "weapon", "name": "大剣", "cls": ["knight"], "stats": {"atk": 11, "spd": -4}},
	"dagger": {"slot": "weapon", "name": "短剣", "cls": ["thief"], "stats": {"atk": 5, "crit": 8}},
	"bow": {"slot": "weapon", "name": "弓", "cls": ["archer"], "stats": {"atk": 7, "crit": 4}},
	"staff": {"slot": "weapon", "name": "杖", "cls": ["mage", "priest"], "stats": {"atk": 7, "mp": 10}},
	"shield": {"slot": "shield", "name": "盾", "cls": ["knight", "priest"], "stats": {"def": 8, "hp": 8}},
	"helm": {"slot": "helm", "name": "兜", "cls": [], "stats": {"def": 4, "hp": 10}},
	"armor": {"slot": "armor", "name": "鎧", "cls": [], "stats": {"def": 8, "hp": 18}},
	"gloves": {"slot": "gloves", "name": "手袋", "cls": [], "stats": {"atk": 2, "crit": 4}},
	"boots": {"slot": "boots", "name": "靴", "cls": [], "stats": {"spd": 6, "def": 2}},
	"accessory": {"slot": "accessory", "name": "首飾り", "cls": [], "stats": {"hp": 8, "mp": 8, "crit": 3}},
}
const EFFECTS := {"": "", "lifesteal": "吸収(与えた傷の一部を回復)", "burn": "炎(燃やすことがある)", "freeze": "氷(凍らせることがある)",
	"poison": "毒(毒にすることがある)", "thorns": "とげ(受けた傷を返す)", "mana": "魔力(MPが早く戻る)", "wisdom": "知恵(経験値+10%)", "greed": "強欲(お金+15%)"}
const STAT_NAME := {"atk": "攻撃", "def": "防御", "hp": "HP", "mp": "MP", "spd": "速さ", "crit": "会心"}
const GEMS := {"ruby": {"name": "紅玉", "stats": {"atk": 4}}, "sapphire": {"name": "青玉", "stats": {"mp": 18}},
	"emerald": {"name": "翠玉", "stats": {"hp": 22}}, "topaz": {"name": "黄玉", "stats": {"crit": 6}}}
const POTIONS := {"hp": {"name": "回復薬", "price": 20}, "mp": {"name": "魔力薬", "price": 20}, "buff": {"name": "強化薬", "price": 50}}
const BRANCHES := {"power": "力（攻撃+8%）", "guard": "守り（HP+8%・防御+2）", "art": "技（スキル威力+10%・MP+6）"}
const BRANCH_MAX := 5

static func new_profile(cls: String) -> Dictionary:
	if not CLASSES.has(cls):
		cls = "knight"
	return {"cls": cls, "lv": 1, "exp": 0, "gold": 30, "skills": {"power": 0, "guard": 0, "art": 0},
		"equip": {}, "bag": [], "storage": [], "gems": {}, "potions": {"hp": 3, "mp": 2, "buff": 0}, "next": 1}

static func exp_need(lv: int) -> int:
	return int(30 + 22 * pow(lv - 1, 1.5))

static func points(p: Dictionary) -> int:
	return maxi(0, p.lv - 1 - p.skills.power - p.skills.guard - p.skills.art)

static func item_stats(it: Dictionary) -> Dictionary:
	var out := {}
	var mult: float = RARITY_MULT[it.rarity] * (1.0 + 0.06 * (it.ilvl - 1)) * (1.0 + 0.1 * it.plus)
	var base: Dictionary = TYPES[it.type].stats
	for k in base:
		# マイナスの能力と速さは、強くなっても増やしすぎない
		if base[k] < 0:
			out[k] = base[k]
		else:
			out[k] = roundi(base[k] * (minf(mult, 2.5) if k == "spd" or k == "crit" else mult))
	if it.gem != "":
		for k in GEMS[it.gem].stats:
			out[k] = out.get(k, 0) + GEMS[it.gem].stats[k]
	return out

static func item_name(it: Dictionary) -> String:
	var plus := " +%d" % it.plus if it.plus > 0 else ""
	return "%sの%s%s" % [RARITY[it.rarity], TYPES[it.type].name, plus]

static func item_desc(it: Dictionary) -> String:
	var parts := []
	var s := item_stats(it)
	for k in s:
		parts.append("%s%+d" % [STAT_NAME[k], s[k]])
	if it.fx != "":
		parts.append(EFFECTS[it.fx])
	if it.gem != "":
		parts.append("宝石:" + GEMS[it.gem].name)
	return "  ".join(parts)

static func sell_value(it: Dictionary) -> int:
	return int(8 * RARITY_MULT[it.rarity] * RARITY_MULT[it.rarity] + it.ilvl * 2 + it.plus * 12)

static func enhance_cost(it: Dictionary) -> int:
	return 25 * (it.plus + 1) * (it.rarity + 1)

static func enhance_chance(it: Dictionary) -> float:
	return clampf(1.0 - 0.08 * it.plus, 0.3, 1.0)

static func can_use(cls: String, it: Dictionary) -> bool:
	var allowed: Array = TYPES[it.type].cls
	return allowed.is_empty() or cls in allowed

static func roll_rarity(rng: RandomNumberGenerator, bonus: float) -> int:
	var roll := rng.randf() + bonus
	var limits := [0.55, 0.80, 0.93, 0.98, 0.997]
	for i in limits.size():
		if roll < limits[i]:
			return i
	return 5

## 落ちる装備を作る。自分の職業で使える物が出やすい。
static func make_item(rng: RandomNumberGenerator, ilvl: int, cls: String, min_rarity := 0, bonus := 0.0) -> Dictionary:
	var pool := TYPES.keys()
	if rng.randf() < 0.75:
		pool = pool.filter(func(t): return TYPES[t].cls.is_empty() or cls in TYPES[t].cls)
	var rarity := maxi(min_rarity, roll_rarity(rng, bonus))
	var fx := ""
	if rarity >= 2 and rng.randf() < 0.25 + 0.2 * (rarity - 2):
		var names := EFFECTS.keys().filter(func(k): return k != "")
		fx = names[rng.randi() % names.size()]
	return {"uid": 0, "type": pool[rng.randi() % pool.size()], "rarity": rarity, "ilvl": clampi(ilvl, 1, MAX_LV), "plus": 0, "fx": fx, "gem": ""}

## 持ち物に入れる。いっぱいなら false
static func give(p: Dictionary, it: Dictionary) -> bool:
	if p.bag.size() >= BAG_MAX:
		return false
	it.uid = p.next
	p.next += 1
	p.bag.append(it)
	return true

## 経験値を足して、上がったレベル数を返す
static func add_exp(p: Dictionary, n: int) -> int:
	var ups := 0
	if p.lv >= MAX_LV:
		return 0
	p.exp += n
	while p.lv < MAX_LV and p.exp >= exp_need(p.lv):
		p.exp -= exp_need(p.lv)
		p.lv += 1
		ups += 1
	return ups

## 装備とレベルとスキルを合わせた能力
static func stats(p: Dictionary) -> Dictionary:
	var c: Dictionary = CLASSES[p.cls]
	var grow: float = 1.0 + 0.07 * (p.lv - 1)
	var s := {"hp": c.hp * grow, "mp": c.mp * (1.0 + 0.04 * (p.lv - 1)), "atk": c.atk * grow, "def": c.def * grow,
		"spd": c.speed, "crit": 5.0 if p.cls != "thief" else 15.0, "power": 1.0, "fx": {}}
	for slot in p.equip:
		var it: Dictionary = p.equip[slot]
		var add := item_stats(it)
		for k in add:
			s[k] += add[k]
		if it.fx != "":
			s.fx[it.fx] = true
	s.atk *= 1.0 + 0.08 * p.skills.power
	s.hp *= 1.0 + 0.08 * p.skills.guard
	s.def += 2.0 * p.skills.guard
	s.power += 0.1 * p.skills.art
	s.mp += 6.0 * p.skills.art
	s.hp = roundi(s.hp)
	s.mp = roundi(s.mp)
	s.spd = clampf(s.spd, 55.0, 125.0)
	s.crit = minf(s.crit, 60.0)
	return s

static func _find(list: Array, uid: int) -> int:
	for i in list.size():
		if list[i].uid == uid:
			return i
	return -1

## 持ち物の操作。cmd は配列 [名前, 引数...]。safe はまわりに敵がいないか。
## 返り値は画面に出すお知らせ("" なら何も出さない)
static func command(p: Dictionary, cmd: Array, safe: bool, rng: RandomNumberGenerator) -> String:
	if cmd.is_empty() or not (cmd[0] is String):
		return ""
	var arg: Variant = cmd[1] if cmd.size() > 1 else null
	match cmd[0]:
		"equip":
			if not (arg is int):
				return ""
			var i := _find(p.bag, arg)
			if i < 0:
				return ""
			var it: Dictionary = p.bag[i]
			if not can_use(p.cls, it):
				return "この職業では装備できません"
			var slot: String = TYPES[it.type].slot
			# 大剣は両手持ちなので、盾と一緒には持てない
			if it.type == "greatsword" and p.equip.has("shield") and p.bag.size() >= BAG_MAX:
				return "持ち物がいっぱいで盾を外せません"
			p.bag.remove_at(i)
			if p.equip.has(slot):
				p.bag.append(p.equip[slot])
			p.equip[slot] = it
			if it.type == "greatsword" and p.equip.has("shield"):
				p.bag.append(p.equip.shield)
				p.equip.erase("shield")
			elif slot == "shield" and p.equip.has("weapon") and p.equip.weapon.type == "greatsword":
				p.bag.append(p.equip.weapon)
				p.equip.erase("weapon")
			return item_name(it) + " を装備した"
		"unequip":
			if not (arg is String) or not p.equip.has(arg):
				return ""
			if p.bag.size() >= BAG_MAX:
				return "持ち物がいっぱいです"
			p.bag.append(p.equip[arg])
			p.equip.erase(arg)
		"skill":
			if not (arg is String) or not BRANCHES.has(arg):
				return ""
			if points(p) <= 0 or p.skills[arg] >= BRANCH_MAX:
				return "スキルポイントが足りません"
			p.skills[arg] += 1
		"reset":
			p.skills = {"power": 0, "guard": 0, "art": 0}
		"sell", "store", "take", "enhance", "gem":
			if not safe:
				return "敵が近くにいるので、今はできません"
			if not (arg is int):
				return ""
			return _safe_command(p, cmd, arg, rng)
		"sell_common":
			if not safe:
				return "敵が近くにいるので、今はできません"
			var total := 0
			for it in p.bag.duplicate():
				if it.rarity == 0 and it.plus == 0 and it.gem == "":
					total += sell_value(it)
					p.bag.erase(it)
			p.gold += total
			return "普通の装備を売った（+%d G）" % total
		"buy":
			if not safe:
				return "敵が近くにいるので、今はできません"
			if not (arg is String) or not POTIONS.has(arg):
				return ""
			if p.potions[arg] >= POTION_MAX:
				return "これ以上は持てません"
			if p.gold < POTIONS[arg].price:
				return "お金が足りません"
			p.gold -= POTIONS[arg].price
			p.potions[arg] += 1
	return ""

static func _safe_command(p: Dictionary, cmd: Array, uid: int, rng: RandomNumberGenerator) -> String:
	match cmd[0]:
		"sell":
			var i := _find(p.bag, uid)
			if i < 0:
				return ""
			var it: Dictionary = p.bag[i]
			p.gold += sell_value(it)
			p.bag.remove_at(i)
			if it.gem != "":
				p.gems[it.gem] = p.gems.get(it.gem, 0) + 1
			return "売った（+%d G）" % sell_value(it)
		"store", "take":
			var from: Array = p.bag if cmd[0] == "store" else p.storage
			var to: Array = p.storage if cmd[0] == "store" else p.bag
			var i := _find(from, uid)
			if i < 0:
				return ""
			if to.size() >= (STORE_MAX if cmd[0] == "store" else BAG_MAX):
				return "いっぱいです"
			to.append(from[i])
			from.remove_at(i)
		"enhance", "gem":
			var it: Variant = null
			for x in p.bag + p.equip.values():
				if x.uid == uid:
					it = x
			if it == null:
				return ""
			if cmd[0] == "gem":
				var gem: Variant = cmd[2] if cmd.size() > 2 else null
				if not (gem is String) or p.gems.get(gem, 0) <= 0 or it.gem != "":
					return "宝石を付けられません"
				p.gems[gem] -= 1
				it.gem = gem
				return "%sを付けた" % GEMS[gem].name
			if it.plus >= ENHANCE_MAX:
				return "これ以上は強化できません"
			var cost := enhance_cost(it)
			if p.gold < cost:
				return "お金が足りません"
			p.gold -= cost
			if rng.randf() > enhance_chance(it):
				return "強化に失敗した…"
			it.plus += 1
			return "強化成功！ " + item_name(it)
	return ""

# ---------- 受け取ったデータの確認 ----------

static func _num(v: Variant, lo: int, hi: int, fallback: int) -> int:
	return clampi(int(v), lo, hi) if v is int or v is float else fallback

static func _clean_item(v: Variant) -> Variant:
	if not (v is Dictionary) or not (v.get("type") is String) or not TYPES.has(v.type):
		return null
	var fx: Variant = v.get("fx", "")
	var gem: Variant = v.get("gem", "")
	return {"uid": 0, "type": v.type, "rarity": _num(v.get("rarity"), 0, 5, 0), "ilvl": _num(v.get("ilvl"), 1, MAX_LV, 1),
		"plus": _num(v.get("plus"), 0, ENHANCE_MAX, 0), "fx": fx if fx is String and EFFECTS.has(fx) else "",
		"gem": gem if gem is String and GEMS.has(gem) else ""}

## 保存データや他のパソコンから来たデータを、決まりの範囲に直す
static func sanitize(v: Variant, cls: String) -> Dictionary:
	var p := new_profile(cls)
	if not (v is Dictionary):
		return p
	p.lv = _num(v.get("lv"), 1, MAX_LV, 1)
	p.exp = _num(v.get("exp"), 0, exp_need(p.lv) - 1, 0)
	p.gold = _num(v.get("gold"), 0, 999999, 30)
	if v.get("skills") is Dictionary:
		var left: int = p.lv - 1
		for k in p.skills:
			p.skills[k] = mini(left, _num(v.skills.get(k), 0, BRANCH_MAX, 0))
			left -= p.skills[k]
	if v.get("potions") is Dictionary:
		for k in p.potions:
			p.potions[k] = _num(v.potions.get(k), 0, POTION_MAX, 0)
	if v.get("gems") is Dictionary:
		for k in GEMS:
			var n := _num(v.gems.get(k), 0, 99, 0)
			if n > 0:
				p.gems[k] = n
	if v.get("bag") is Array:
		for x in v.bag.slice(0, BAG_MAX):
			var it: Variant = _clean_item(x)
			if it != null:
				give(p, it)
	if v.get("storage") is Array:
		for x in v.storage.slice(0, STORE_MAX):
			var it: Variant = _clean_item(x)
			if it != null:
				it.uid = p.next
				p.next += 1
				p.storage.append(it)
	if v.get("equip") is Dictionary:
		for slot in SLOTS:
			var it: Variant = _clean_item(v.equip.get(slot))
			if it != null and TYPES[it.type].slot == slot and can_use(p.cls, it):
				it.uid = p.next
				p.next += 1
				p.equip[slot] = it
	return p

# ---------- 保存 ----------

static func path_for(cls: String) -> String:
	return "user://hero_%s.dat" % cls

static func load_profile(cls: String, path := "") -> Dictionary:
	if path == "":
		path = path_for(cls)
	for candidate in [path, path + ".bak"]:
		if FileAccess.file_exists(candidate):
			var f := FileAccess.open(candidate, FileAccess.READ)
			if f and f.get_length() > 8:
				var v: Variant = f.get_var()
				if v is Dictionary:
					return sanitize(v, cls)
	return new_profile(cls)

static func save_profile(p: Dictionary, path := "") -> void:
	if path == "":
		path = path_for(p.cls)
	# 書いている途中で落ちても消えないように、前の版を残す
	if FileAccess.file_exists(path):
		DirAccess.copy_absolute(path, path + ".bak")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_var(p)
