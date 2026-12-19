extends Control
## 体力・MP・経験値・スキル・地図・お知らせ

const Menu := preload("res://menu.gd")

var view
var feed: Array = [] # [text, 残り秒]
var banner := ""
var banner_time := 0.0
var explored := {}
var explored_key := ""
var code := ""
var profile: Dictionary = {} # 自分のキャラクター

## 下の中央にスキルと薬を並べる
func _draw_skills(me: Array) -> void:
	var names: Array = Sim.CLASSES[me[7]].skills
	var keys := ["右/Q", "E", "R"]
	var x := size.x / 2 - 300
	var y := size.y - 90
	for i in 3:
		var rule: Array = Hero.SKILL_RULES[i]
		var locked: bool = me[15] < rule[0]
		var wait: float = me[16][i]
		var ready: bool = not locked and wait <= 0.0 and me[13] >= rule[1]
		var box := Rect2(x + i * 118, y, 112, 52)
		draw_rect(box, Color(0.16, 0.12, 0.24, 0.9) if ready else Color(0, 0, 0, 0.6))
		if wait > 0.0 and not locked:
			draw_rect(Rect2(box.position, Vector2(box.size.x * minf(1.0, wait / rule[2]), 4)), Color(0.9, 0.8, 0.3))
		draw_rect(box, Color(1, 0.85, 0.45) if ready else Color(0.4, 0.4, 0.5), false, 2.0)
		_label(box.position + Vector2(56, 22), names[i], 15, Color.WHITE if ready else Color(0.6, 0.6, 0.65), true)
		_label(box.position + Vector2(56, 43), "Lv%dから" % rule[0] if locked else "%s  MP%d" % [keys[i], rule[1]], 13, Color(0.75, 0.8, 0.95), true)
	var potions := ["hp", "mp", "buff"]
	for i in 3:
		var box := Rect2(x + 372 + i * 66, y, 60, 52)
		draw_rect(box, Color(0, 0, 0, 0.6))
		draw_texture_rect(Menu.icon(potions[i]), Rect2(box.position + Vector2(12, 2), Vector2(36, 36)), false)
		_label(box.position + Vector2(5, 48), str(i + 1), 14, Color(1, 0.9, 0.5))
		_label(box.position + Vector2(36, 48), "×%d" % profile.potions[potions[i]], 14, Color.WHITE)
	# 経験値
	var need := Hero.exp_need(profile.lv)
	draw_rect(Rect2(x, y - 10, 564, 5), Color(0, 0, 0, 0.6))
	draw_rect(Rect2(x, y - 10, 564.0 * profile.exp / need, 5), Color(0.65, 0.9, 0.35))

func say(text: String) -> void:
	feed.append([text, 5.0])
	if feed.size() > 4:
		feed.pop_front()

func show_banner(text: String) -> void:
	banner = text
	banner_time = 2.5

func _process(delta: float) -> void:
	for f in feed:
		f[1] -= delta
	feed = feed.filter(func(f): return f[1] > 0.0)
	banner_time = maxf(0.0, banner_time - delta)
	if visible:
		queue_redraw()

func _label(pos: Vector2, text: String, fs: int, color: Color, center := false) -> void:
	var font: Font = view.font
	if center:
		pos.x -= font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x / 2
	draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 6, Color(0, 0, 0, color.a))
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)

func _draw() -> void:
	if view == null or view.snap.is_empty():
		return
	var s: Dictionary = view.snap
	var y := 16.0
	var me: Array = []
	for p in s.p:
		var mine: bool = p[0] == view.my_id
		if mine:
			me = p
		draw_rect(Rect2(10, y - 6, 300, 50), Color(0, 0, 0, 0.55 if mine else 0.35))
		draw_texture_rect(view.tile_texture(Sim.CLASSES[p[7]].tile), Rect2(14, y - 2, 40, 40), false)
		_label(Vector2(60, y + 11), "%s Lv%d %s%s" % [p[8], p[15], Sim.CLASSES[p[7]].label, "  ダウン" if p[5] else ""], 15,
			Color(1, 0.95, 0.55) if mine else Color.WHITE)
		draw_rect(Rect2(60, y + 18, 190, 11), Color(0.15, 0.05, 0.08))
		draw_rect(Rect2(60, y + 18, 190.0 * p[3] / maxf(1, p[4]), 11), Color(0.9, 0.25, 0.3))
		draw_rect(Rect2(60, y + 32, 190, 6), Color(0.05, 0.07, 0.2))
		draw_rect(Rect2(60, y + 32, 190.0 * p[13] / maxf(1, p[14]), 6), Color(0.3, 0.55, 1))
		_label(Vector2(256, y + 29), str(p[3]), 14, Color.WHITE)
		y += 56
	if not me.is_empty() and not profile.is_empty():
		_draw_skills(me)

	var title := "最後の階" if s.floor >= Dungeon.LAST_FLOOR else "地下 %d 階" % s.floor
	_label(Vector2(size.x / 2, 32), "%s    %d G" % [title, profile.get("gold", 0)], 24, Color.WHITE, true)

	for e in s.e:
		if e[1] == "boss":
			var w := 520.0
			var x := size.x / 2 - w / 2
			_label(Vector2(size.x / 2, 66), "ダンジョンの主", 18, Color(1, 0.7, 0.6), true)
			draw_rect(Rect2(x - 3, 73, w + 6, 18), Color(0, 0, 0, 0.7))
			draw_rect(Rect2(x, 76, w * e[3], 12), Color(0.85, 0.2, 0.2))

	_draw_map(s)
	_label(Vector2(size.x - 120, 186), "招待コード %s" % code, 14, Color(1, 1, 1, 0.75), true)

	var fy := size.y - 120.0
	for i in range(feed.size() - 1, -1, -1):
		_label(Vector2(16, fy), feed[i][0], 17, Color(1, 1, 1, minf(1.0, feed[i][1])))
		fy -= 26
	_label(Vector2(size.x / 2, size.y - 14), "移動 WASD ／ 攻撃 クリック・スペース ／ ダッシュ Shift ／ 持ち物 Tab ／ チャット Enter ／ 抜ける Esc", 13, Color(1, 1, 1, 0.7), true)
	if banner_time > 0.0:
		_label(Vector2(size.x / 2, size.y * 0.3), banner, 44, Color(1, 0.95, 0.7, minf(1.0, banner_time)), true)

func _draw_map(s: Dictionary) -> void:
	var dg: Dungeon = view.dg
	if explored_key != view.built:
		explored_key = view.built
		explored.clear()
	# 仲間が通った場所が地図に出る
	for p in s.p:
		var c := Vector2i(p[1] / Dungeon.T)
		for dy in range(-6, 7):
			for dx in range(-7, 8):
				if dg.is_floor(c.x + dx, c.y + dy):
					explored[Vector2i(c.x + dx, c.y + dy)] = true
	var cell := 4.0
	var origin := Vector2(size.x - Dungeon.W * cell - 14, 14)
	draw_rect(Rect2(origin - Vector2(4, 4), Vector2(Dungeon.W, Dungeon.H) * cell + Vector2(8, 8)), Color(0, 0, 0, 0.55))
	for c in explored:
		draw_rect(Rect2(origin + Vector2(c) * cell, Vector2(cell, cell)), Color(0.55, 0.5, 0.45, 0.9))
	if s.floor < Dungeon.LAST_FLOOR and explored.has(Vector2i(dg.center(dg.exit_room) / Dungeon.T)):
		draw_rect(Rect2(origin + dg.center(dg.exit_room) / Dungeon.T * cell - Vector2(4, 4), Vector2(8, 8)), Color(0.3, 1, 0.9))
	for e in s.e:
		if e[1] == "chest" and explored.has(Vector2i(e[2] / Dungeon.T)):
			draw_rect(Rect2(origin + e[2] / Dungeon.T * cell - Vector2(3, 3), Vector2(6, 6)), Color(1, 0.75, 0.2))
	for p in s.p:
		draw_circle(origin + p[1] / Dungeon.T * cell, 3.5, Color(1, 0.95, 0.4) if p[0] == view.my_id else Color(0.5, 0.8, 1))
