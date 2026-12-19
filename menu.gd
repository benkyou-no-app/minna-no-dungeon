extends PanelContainer
## 装備・持ち物・倉庫・お店・スキルの画面。
## 表示するだけで、操作は command 信号で持ち主(ゲーム中はホスト)に送る。

signal command(cmd: Array)
signal closed

const View := preload("res://view.gd")
const TABS := {"equip": "装備", "bag": "持ち物", "storage": "倉庫", "shop": "お店・薬", "skill": "能力・スキル"}

var profile: Dictionary
var tab := "equip"
var body: VBoxContainer
var head: Label
var note: Label
var scroll: ScrollContainer
var safe := true

static func icon(type: String) -> Texture2D:
	var tiles := {"sword": 104, "greatsword": 107, "dagger": 103, "staff": 129, "shield": 102, "hp": 115, "mp": 116, "buff": 114}
	if tiles.has(type):
		return View.tile_texture(tiles[type])
	if not View.textures.has(type):
		View.textures[type] = ImageTexture.create_from_image(_draw_icon(type))
	return View.textures[type]

## 素材にない絵は自分で描く
static func _draw_icon(type: String) -> Image:
	var shapes := {
		"helm": ["....####....", "..##++++##..", ".#++++++++#.", ".#++++++++#.", "#++######++#", "#++#....#++#", "#++#....#++#", ".##......##."],
		"armor": [".###....###.", "#+++####+++#", "#++++++++++#", ".##++++++##.", "..#++++++#..", "..#++++++#..", "..#++++++#..", "..########.."],
		"gloves": ["...#.#.#....", "..#+#+#+#...", "..#+#+#+#...", "..#+++++###.", "..#+++++++#.", "..#++++++#..", "...#++++#...", "...######..."],
		"boots": ["..####......", "..#++#......", "..#++#......", "..#++#......", "..#++###....", "..#++++###..", "..#++++++#..", "..########.."],
		"accessory": [".#........#.", ".#........#.", "..#......#..", "...#....#...", "....####....", "...#++++#...", "...#++++#...", "....####...."],
		"bow": ["..##........", "..#+#.......", "..#.+#......", "..#..+#.....", "..#..+#.....", "..#.+#......", "..#+#.......", "..##........"],
		"gem": ["....####....", "..##++++##..", ".#++++++++#.", "#++++++++++#", ".#++++++++#.", "..#++++++#..", "...#++++#...", ".....##....."],
	}
	var rows: Array = shapes.get(type, shapes.gem)
	var img := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	for y in rows.size():
		for x in rows[y].length():
			if rows[y][x] == "#":
				img.set_pixel(x + 2, y + 4, Color8(63, 38, 49))
			elif rows[y][x] == "+":
				img.set_pixel(x + 2, y + 4, Color8(190, 200, 220) if type != "bow" else Color8(190, 120, 80))
	return img

func _ready() -> void:
	set_anchors_preset(Control.PRESET_CENTER)
	custom_minimum_size = Vector2(960, 600)
	offset_left = -480
	offset_right = 480
	offset_top = -300
	offset_bottom = 300
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.075, 0.13, 0.97)
	style.border_color = Color(0.55, 0.45, 0.65)
	style.set_border_width_all(2)
	style.set_content_margin_all(14)
	add_theme_stylebox_override("panel", style)
	var root := VBoxContainer.new()
	add_child(root)
	head = Label.new()
	head.add_theme_font_size_override("font_size", 20)
	root.add_child(head)
	var tabs := HBoxContainer.new()
	root.add_child(tabs)
	var group := ButtonGroup.new()
	for key in TABS:
		var b := Button.new()
		b.text = TABS[key]
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = key == tab
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(150, 40)
		b.pressed.connect(func():
			tab = key
			scroll.scroll_vertical = 0
			refresh())
		tabs.add_child(b)
	var close := Button.new()
	close.text = "閉じる (Tab)"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(func(): closed.emit())
	tabs.add_child(close)
	scroll = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	body = VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(body)
	note = Label.new()
	note.add_theme_color_override("font_color", Color(1, 0.85, 0.5))
	root.add_child(note)
	refresh()

func _text(text: String, color := Color.WHITE, fs := 18, parent: Control = null) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_size_override("font_size", fs)
	(parent if parent else body).add_child(l)
	return l

func _button(row: Control, text: String, cmd: Array, enabled := true) -> void:
	var b := Button.new()
	b.text = text
	b.disabled = not enabled
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 16)
	b.pressed.connect(func(): command.emit(cmd))
	row.add_child(b)

func _row(tex: Texture2D, title: String, detail: String, color := Color.WHITE) -> HBoxContainer:
	var row := HBoxContainer.new()
	body.add_child(row)
	var pic := TextureRect.new()
	pic.texture = tex
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.custom_minimum_size = Vector2(40, 40)
	row.add_child(pic)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 0)
	row.add_child(col)
	_text(title, color, 18, col)
	var d := _text(detail, Color(0.75, 0.75, 0.85), 14, col)
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return row

func _item_row(it: Dictionary, title_prefix := "") -> HBoxContainer:
	var t: Dictionary = Hero.TYPES[it.type]
	var who := ""
	if not Hero.can_use(profile.cls, it):
		who = "（この職業は装備できない）"
	return _row(icon(it.type), title_prefix + Hero.item_name(it) + who, Hero.item_desc(it), Hero.RARITY_COLOR[it.rarity])

func _gem_buttons(row: Control, it: Dictionary) -> void:
	if it.gem != "":
		return
	for g in Hero.GEMS:
		if profile.gems.get(g, 0) > 0:
			_button(row, Hero.GEMS[g].name, ["gem", it.uid, g], safe)

func _enhance_button(row: Control, it: Dictionary) -> void:
	if it.plus < Hero.ENHANCE_MAX:
		_button(row, "強化 %dG %d%%" % [Hero.enhance_cost(it), roundi(Hero.enhance_chance(it) * 100)], ["enhance", it.uid],
			safe and profile.gold >= Hero.enhance_cost(it))

func refresh() -> void:
	if body == null or profile.is_empty():
		return
	var s := Hero.stats(profile)
	head.text = "%s  Lv%d   経験値 %d/%d   %d G      HP %d  MP %d  攻撃 %d  防御 %d  速さ %d  会心 %d%%" % [
		Hero.CLASSES[profile.cls].label, profile.lv, profile.exp, Hero.exp_need(profile.lv), profile.gold,
		s.hp, s.mp, roundi(s.atk), roundi(s.def), roundi(s.spd), roundi(s.crit)]
	for c in body.get_children():
		body.remove_child(c)
		c.queue_free()
	if not safe:
		_text("敵が近くにいます。売買・強化・倉庫は、まわりに敵がいないときだけ使えます。", Color(1, 0.6, 0.55))
	match tab:
		"equip":
			for slot in Hero.SLOTS:
				if profile.equip.has(slot):
					var it: Dictionary = profile.equip[slot]
					var row := _item_row(it, Hero.SLOT_NAME[slot] + "： ")
					_enhance_button(row, it)
					_gem_buttons(row, it)
					_button(row, "外す", ["unequip", slot])
				else:
					_row(null, Hero.SLOT_NAME[slot] + "： なし", "", Color(0.6, 0.6, 0.7))
		"bag":
			_text("持ち物 %d / %d　　宝石: %s" % [profile.bag.size(), Hero.BAG_MAX, _gem_text()])
			var sell_all := HBoxContainer.new()
			body.add_child(sell_all)
			_button(sell_all, "「普通」をまとめて売る", ["sell_common"], safe)
			var list: Array = profile.bag.duplicate()
			list.sort_custom(func(a, b): return a.rarity > b.rarity if a.rarity != b.rarity else a.uid > b.uid)
			for it in list:
				var row := _item_row(it)
				_button(row, "装備", ["equip", it.uid], Hero.can_use(profile.cls, it))
				_enhance_button(row, it)
				_gem_buttons(row, it)
				_button(row, "倉庫へ", ["store", it.uid], safe)
				_button(row, "売る %dG" % Hero.sell_value(it), ["sell", it.uid], safe)
		"storage":
			_text("倉庫 %d / %d（この職業の保存データに残ります）" % [profile.storage.size(), Hero.STORE_MAX])
			for it in profile.storage:
				var row := _item_row(it)
				_button(row, "取り出す", ["take", it.uid], safe)
		"shop":
			for k in Hero.POTIONS:
				var effect: String = {"hp": "HPを半分回復（キー 1）", "mp": "MPを回復（キー 2）", "buff": "30秒間、攻撃+30%（キー 3）"}[k]
				var row := _row(icon(k), "%s　×%d" % [Hero.POTIONS[k].name, profile.potions[k]], effect)
				_button(row, "買う %dG" % Hero.POTIONS[k].price, ["buy", k], safe and profile.gold >= Hero.POTIONS[k].price)
		"skill":
			_text("残りスキルポイント %d（レベルが上がると1もらえる）" % Hero.points(profile))
			for k in Hero.BRANCHES:
				var row := _row(null, "%s　%d / %d" % [Hero.BRANCHES[k], profile.skills[k], Hero.BRANCH_MAX], "")
				_button(row, "上げる", ["skill", k], Hero.points(profile) > 0 and profile.skills[k] < Hero.BRANCH_MAX)
			var reset := HBoxContainer.new()
			body.add_child(reset)
			_button(reset, "振り直す", ["reset"])
			var names: Array = Hero.CLASSES[profile.cls].skills
			var keys := ["右クリック / Q", "E", "R（必殺技）"]
			for i in 3:
				var rule: Array = Hero.SKILL_RULES[i]
				_text("%s　[%s]　Lv%dから・MP%d・待ち%d秒%s" % [names[i], keys[i], rule[0], rule[1], rule[2], "" if profile.lv >= rule[0] else "（まだ使えない）"])

func _gem_text() -> String:
	var parts := []
	for g in profile.gems:
		if profile.gems[g] > 0:
			parts.append("%s×%d" % [Hero.GEMS[g].name, profile.gems[g]])
	return "  ".join(parts) if not parts.is_empty() else "なし"
