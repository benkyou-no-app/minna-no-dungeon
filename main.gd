extends Node
## 画面の切り替え(タイトル・部屋一覧・待合室・ゲーム)と通信の受け渡し。

const Net := preload("res://net.gd")
const View := preload("res://view.gd")
const Hud := preload("res://hud.gd")
const Sfx := preload("res://sfx.gd")
const Menu := preload("res://menu.gd")
# 公開サーバーは1つの接続につき毎秒10通まで。超えた分は捨てられるので、まとめて送る
const SEND_RATE := 1.0 / 8.0
const DIRECT_RATE := 1.0 / 20.0 # 全員と直接つながっていれば、こまめに送る

var net: Node
var view: Node2D
var hud: Control
var sfx: Node
var sim: Sim = null # 部屋を作った人だけが持つ

var ui: CanvasLayer
var panel_root: Control
var screen := "" # title / create / list / lobby / game
var status_label: Label
var room_box: VBoxContainer
var result_box: Control

var pname := "ぼうけん者"
var cls := "knight"
var server_url := Net.DEFAULT_URL
var pending: Dictionary = {} # つながったら送るもの
var my_id := 0
var room_name := ""
var room_max := 4
var members: Array = []
var my_pos := Vector2.ZERO
var my_warp := -1
var dash_time := 0.0
var dash_cd := 0.0
var dash_dir := Vector2.ZERO
var send_time := 0.0
var outbox: Array = [] # 次にまとめて送る分
var remote := {} # ホスト: ほかの人の最後の位置 [位置, 向き, 動いているか, ダッシュ, 階]
var local_cd := 0.0 # 参加者: 手元で先に見せる攻撃の間隔
var clock := 0.0
var snap_time := -9.0 # 参加者: 最後に映した状況の時刻
var list_time := 0.0
var shown_state := "play"
var room_code := ""
var chat_log: Array = []
var chat_label: Label
var chat_input: LineEdit # ゲーム中の入力欄
var lobby_box: VBoxContainer
var join_password := ""
var drop_done := false
var hero: Dictionary = {} # 自分のキャラクター(このパソコンに保存する)
var heroes := {} # ホスト: id -> 受け取ったキャラクター
var hero_ok := false # 参加者: ホストが自分のキャラクターを受け取ったか
var hero_wait := 0.0
var me_time := 0.0
var menu: PanelContainer
var menu_safe_time := 0.0
var key_was := {}
var args := {}
var bot_time := 0.0

func _ready() -> void:
	var argv := OS.get_cmdline_user_args()
	for i in argv.size():
		if argv[i].begins_with("--"):
			args[argv[i].substr(2)] = argv[i + 1] if i + 1 < argv.size() and not argv[i + 1].begins_with("--") else ""
	_load_settings()
	net = Net.new()
	add_child(net)
	if args.has("space"):
		net.space = args.space
	net.connected.connect(_on_connected)
	net.disconnected.connect(_on_disconnected)
	net.message.connect(_on_message)
	view = View.new()
	add_child(view)
	sfx = Sfx.new()
	add_child(sfx)
	ui = CanvasLayer.new()
	ui.layer = 10
	add_child(ui)
	hud = Hud.new()
	hud.view = view
	hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(hud)
	panel_root = Control.new()
	panel_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var theme := Theme.new()
	theme.default_font = view.font
	theme.default_font_size = 22
	panel_root.theme = theme
	ui.add_child(panel_root)
	show_title()
	if args.has("test"):
		add_child(load("res://test.gd").new())
	elif args.has("bot"):
		_start_bot()

func _load_settings() -> void:
	# server.txt に書くと、中継サーバーを変えられる
	for path in ["res://server.txt", OS.get_executable_path().get_base_dir() + "/server.txt"]:
		if FileAccess.file_exists(path):
			var line := FileAccess.get_file_as_string(path).strip_edges()
			if line != "":
				server_url = line
	var cfg := ConfigFile.new()
	if cfg.load("user://settings.cfg") == OK:
		pname = cfg.get_value("me", "name", pname)
		cls = cfg.get_value("me", "class", cls)
	if not Sim.CLASSES.has(cls):
		cls = "knight"
	if args.has("server"):
		server_url = args.server

func _save_settings() -> void:
	if args.has("bot") or args.has("test"):
		return
	var cfg := ConfigFile.new()
	cfg.set_value("me", "name", pname)
	cfg.set_value("me", "class", cls)
	cfg.save("user://settings.cfg")

# ---------- 画面 ----------

func _clear_screen(name_: String) -> VBoxContainer:
	screen = name_
	for c in panel_root.get_children():
		c.queue_free()
	result_box = null
	chat_label = null
	chat_input = null
	lobby_box = null
	room_box = null
	status_label = null
	menu = null
	hud.visible = name_ == "game"
	if name_ == "game":
		return null
	var bg := ColorRect.new()
	bg.color = Color(0.09, 0.065, 0.11)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel_root.add_child(bg)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel_root.add_child(center)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(620, 0)
	box.add_theme_constant_override("separation", 12)
	center.add_child(box)
	return box

func _label(box: Control, text: String, fs := 22, color := Color.WHITE) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", fs)
	l.add_theme_color_override("font_color", color)
	box.add_child(l)
	return l

func _button(box: Control, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 48)
	b.pressed.connect(action)
	box.add_child(b)
	return b

func _field(box: Control, caption: String, value: String, max_len: int) -> LineEdit:
	var row := HBoxContainer.new()
	box.add_child(row)
	var l := Label.new()
	l.text = caption
	l.custom_minimum_size = Vector2(170, 0)
	row.add_child(l)
	var e := LineEdit.new()
	e.text = value
	e.max_length = max_len
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(e)
	return e

func show_title(message := "") -> void:
	net.close()
	outbox.clear()
	remote.clear()
	sim = null
	view.clear()
	var box := _clear_screen("title")
	_label(box, "みんなのダンジョン", 56, Color(1, 0.85, 0.45))
	_label(box, "仲間と部屋を作って、地下3階の主をたおそう", 18, Color(0.75, 0.72, 0.85))
	var name_edit := _field(box, "なまえ", pname, 8)
	name_edit.text_changed.connect(func(t): pname = t)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(row)
	var group := ButtonGroup.new()
	var note := Label.new()
	for key in Sim.CLASSES:
		var b := Button.new()
		b.text = Sim.CLASSES[key].label
		b.icon = View.tile_texture(Sim.CLASSES[key].tile)
		b.expand_icon = true
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = key == cls
		b.custom_minimum_size = Vector2(120, 64)
		b.add_theme_font_size_override("font_size", 16)
		b.pressed.connect(func():
			cls = key
			note.text = Sim.CLASSES[key].note)
		row.add_child(b)
	note.text = Sim.CLASSES[cls].note
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.add_theme_font_size_override("font_size", 16)
	box.add_child(note)
	_button(box, "部屋を作る", show_create)
	_button(box, "部屋一覧から参加する", show_list)
	_button(box, "装備・持ち物（倉庫・お店・スキル）", _title_menu)
	_label(box, "公開サーバーを使います。名前に本名などは入れないでください。", 16, Color(0.65, 0.62, 0.75))
	status_label = _label(box, message, 18, Color(1, 0.6, 0.55))

func show_create() -> void:
	_save_settings()
	var box := _clear_screen("create")
	_label(box, "部屋を作る", 36, Color(1, 0.85, 0.45))
	var name_edit := _field(box, "部屋の名前", (pname if pname != "" else "ぼうけん者") + "の部屋", 16)
	var row := HBoxContainer.new()
	box.add_child(row)
	var l := Label.new()
	l.text = "最大人数"
	l.custom_minimum_size = Vector2(170, 0)
	row.add_child(l)
	var spin := SpinBox.new()
	spin.min_value = 1
	spin.max_value = 8
	spin.value = room_max
	spin.suffix = "人"
	row.add_child(spin)
	var pw_edit := _field(box, "パスワード", "", 20)
	pw_edit.placeholder_text = "空欄ならだれでも入れる"
	var public_check := CheckBox.new()
	public_check.text = "部屋一覧に出す（外すと招待コードだけで参加）"
	public_check.button_pressed = true
	box.add_child(public_check)
	var direct_check := CheckBox.new()
	direct_check.text = "直接つないで遅れを減らす（相手にIPアドレスが伝わります）"
	direct_check.button_pressed = true
	direct_check.visible = Net.Direct.supported()
	box.add_child(direct_check)
	_button(box, "この内容で作る", func():
		room_max = int(spin.value)
		_request({"t": "create", "name": name_edit.text, "max": room_max, "pname": pname, "cls": cls,
			"password": pw_edit.text, "public": public_check.button_pressed, "direct": direct_check.button_pressed}))
	_button(box, "もどる", show_title)
	status_label = _label(box, "", 18, Color(1, 0.8, 0.5))

func show_list() -> void:
	_save_settings()
	var box := _clear_screen("list")
	_label(box, "部屋一覧", 36, Color(1, 0.85, 0.45))
	var pw_edit := _field(box, "パスワード", join_password, 20)
	pw_edit.placeholder_text = "鍵つきの部屋に入るときだけ"
	pw_edit.text_changed.connect(func(t): join_password = t)
	var code_edit := _field(box, "招待コード", "", 6)
	code_edit.placeholder_text = "友だちに教えてもらった6文字"
	_button(box, "招待コードで参加", func(): _join(code_edit.text))
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 240)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	room_box = VBoxContainer.new()
	room_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(room_box)
	_button(box, "もどる", show_title)
	status_label = _label(box, "", 18, Color(1, 0.8, 0.5))
	_request({"t": "list"})

func _join(code: String) -> void:
	if status_label:
		status_label.text = "参加しています…"
	_request({"t": "join", "room": code, "pname": pname, "cls": cls, "password": join_password})

func _fill_list(rooms: Array) -> void:
	if room_box == null:
		return
	for c in room_box.get_children():
		c.queue_free()
	if rooms.is_empty():
		_label(room_box, "まだ部屋がありません。だれかが作るとここに出ます。", 18, Color(0.75, 0.72, 0.85))
	for r in rooms:
		var full: bool = r.n >= r.max
		var state := "満員" if full else ("探索中・途中参加できる" if r.playing else "募集中")
		var id := str(r.id)
		var lock := "［鍵］ " if r.get("locked", false) else ""
		var b := _button(room_box, "%s%s    %d / %d 人    %s" % [lock, r.name, int(r.n), int(r.max), state], func(): _join(id))
		b.disabled = full

func show_lobby() -> void:
	if screen != "lobby":
		var box := _clear_screen("lobby")
		_label(box, room_name, 34, Color(1, 0.85, 0.45))
		var row := HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		box.add_child(row)
		var code_label := Label.new()
		code_label.text = "招待コード  %s" % room_code
		code_label.add_theme_font_size_override("font_size", 28)
		row.add_child(code_label)
		_button(row, "コピー", func(): DisplayServer.clipboard_set(room_code))
		lobby_box = VBoxContainer.new()
		box.add_child(lobby_box)
		chat_label = _label(box, "", 17, Color(0.8, 0.9, 1))
		chat_label.custom_minimum_size = Vector2(0, 110)
		chat_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		var input := LineEdit.new()
		input.placeholder_text = "チャット（Enterで送る）"
		input.max_length = 60
		input.keep_editing_on_text_submit = true
		input.text_submitted.connect(func(t):
			net.send({"t": "chat", "text": t})
			input.clear())
		box.add_child(input)
		_button(box, "部屋を出る", show_title)
		_show_chat()
	for c in lobby_box.get_children():
		lobby_box.remove_child(c)
		c.queue_free()
	_label(lobby_box, "参加者 %d / %d 人" % [members.size(), room_max], 20)
	if net.allow_direct:
		_label(lobby_box, "この部屋は直接つなぐ設定です（参加者どうしにIPアドレスが伝わります）", 15, Color(0.75, 0.72, 0.85))
	var me_ready := false
	for m in members:
		var c: Dictionary = Sim.CLASSES.get(m.cls, Sim.CLASSES.knight)
		var row := HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		lobby_box.add_child(row)
		var icon := TextureRect.new()
		icon.texture = View.tile_texture(c.tile)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.custom_minimum_size = Vector2(30, 30)
		row.add_child(icon)
		var l := Label.new()
		var tag: String = "★部屋を作った人" if int(m.id) == 1 else ("準備完了" if m.get("ready", false) else "準備中")
		if int(m.id) == my_id:
			tag += "（あなた）"
			me_ready = m.get("ready", false)
		l.text = "%s  %s    %s" % [m.name, c.label, tag]
		row.add_child(l)
	if my_id == 1:
		var all := _all_ready()
		var start := _button(lobby_box, "冒険をはじめる" if all else "全員の準備完了を待っています", _host_start)
		start.disabled = not all
	else:
		_button(lobby_box, "準備をやめる" if me_ready else "準備完了！", func(): net.send({"t": "ready", "v": not me_ready}))

func _all_ready() -> bool:
	return members.all(func(m): return int(m.id) == 1 or m.get("ready", false))

func _show_chat() -> void:
	if chat_label:
		chat_label.text = "\n".join(chat_log.slice(-5))

## ゲーム中は Enter で入力欄を出す
func _open_chat() -> void:
	chat_input = LineEdit.new()
	chat_input.max_length = 60
	chat_input.placeholder_text = "チャット（Enterで送る・Escで閉じる）"
	chat_input.anchor_left = 0.25
	chat_input.anchor_right = 0.75
	chat_input.anchor_top = 1.0
	chat_input.anchor_bottom = 1.0
	chat_input.offset_top = -100
	chat_input.offset_bottom = -56
	panel_root.add_child(chat_input)
	chat_input.text_submitted.connect(func(t):
		net.send({"t": "chat", "text": t})
		_close_chat())
	chat_input.grab_focus()

func _close_chat() -> void:
	if chat_input:
		chat_input.queue_free()
		chat_input = null

# ---------- 通信 ----------

func _request(msg: Dictionary) -> void:
	if net.is_open:
		net.send(msg)
		return
	pending = msg
	if net.ws == null:
		if status_label:
			status_label.text = "サーバーにつないでいます…"
		net.connect_to(server_url)

func _on_connected() -> void:
	if status_label:
		status_label.text = ""
	if not pending.is_empty():
		net.send(pending)
		pending = {}

func _on_disconnected(reason: String) -> void:
	pending = {}
	show_title(reason)

func _on_message(m: Dictionary) -> void:
	match m.get("t", ""):
		"rooms":
			_fill_list(m.rooms)
		"error":
			if status_label:
				status_label.text = str(m.text)
		"joined":
			my_id = int(m.you)
			view.my_id = my_id
			room_name = str(m.name)
			room_code = str(m.room)
			chat_log = []
			_load_hero()
			heroes = {}
			hero_ok = false
			hero_wait = 0.0
			room_max = int(m.max)
			members = []
			shown_state = "play"
			if my_id == 1:
				sim = Sim.new()
		"members":
			var before := members
			members = m.list
			_members_changed(before)
		"chat":
			var line := "%s: %s" % [m.name, m.text]
			chat_log.append(line)
			_show_chat()
			if screen == "game":
				hud.say(line)
		"reconnecting":
			_say("接続が切れました。再接続しています…")
		"direct":
			_say("直接つながりました（遅れが少なくなります）")
		"rehosted":
			_say("再接続しました")
		"reconnected":
			my_id = int(m.you)
			view.my_id = my_id
			hero_ok = false
			_say("再接続しました")
		"closed":
			show_title("部屋を作った人が抜けたので、部屋が閉じました")
		"from":
			_on_client_data(int(m.from), Net.unpack(m.d))
		"msg":
			_on_host_data(Net.unpack(m.d))

func _say(text: String) -> void:
	chat_log.append(text)
	_show_chat()
	if screen == "game":
		hud.say(text)

func _members_changed(before: Array) -> void:
	if sim and sim.floor_no > 0 and screen == "game":
		var ids := members.map(func(x): return int(x.id))
		for id in sim.players.keys():
			if not id in ids:
				sim.events.append({"k": "msg", "text": sim.players[id].name + " が抜けました"})
				if sim.players[id].loaded:
					heroes[id] = sim.players[id].prof
				sim.players.erase(id)
		for x in members:
			var id := int(x.id)
			if not sim.players.has(id): # 途中参加
				sim.add_player(id, x.name, x.cls, heroes.get(id))
				sim.events.append({"k": "msg", "text": x.name + " が参加しました"})
	elif screen != "game":
		show_lobby()

func _host_start() -> void:
	if sim: # 次の挑戦に、今の成長を引き継ぐ
		for p in sim.players.values():
			if p.loaded:
				heroes[p.id] = p.prof
				if p.id == my_id:
					hero = p.prof.duplicate(true)
	sim = Sim.new()
	for x in members:
		var id := int(x.id)
		sim.add_player(id, x.name, x.cls, hero if id == my_id else heroes.get(id))
	sim.start(randi() % 1000000 + 1)
	net.send({"t": "start"})
	_enter_game()

func _enter_game() -> void:
	_clear_screen("game")
	my_warp = -1
	remote.clear()
	view.delay = 0.0 if my_id == 1 else View.DELAY
	snap_time = -9.0
	shown_state = "play"
	hud.feed.clear()
	hud.code = room_code
	hud.profile = hero

## まとめて送るものに加える
func _queue(item: Variant) -> void:
	outbox.append(item)

## 参加者の位置は、次に届くまで新しいものに置き換える
func _queue_input(item: Array) -> void:
	for i in outbox.size():
		if outbox[i][0] == "i":
			item[4] = item[4] or outbox[i][4]
			outbox[i] = item
			return
	outbox.append(item)

func _flush(delta: float, snap: Variant) -> void:
	var direct: bool = net.all_direct()
	var rate := DIRECT_RATE if direct else SEND_RATE
	send_time += delta
	if send_time < rate:
		return
	send_time = minf(send_time - rate, rate)
	var items := outbox
	outbox = []
	if not net.is_open or not (my_id > 1 or members.size() > 1):
		return
	var kind := "h" if my_id > 1 else "a"
	if snap != null:
		if direct: # 状況は、遅れて届くくらいなら捨てる道で送る
			net.send({"t": kind, "fast": true, "d": Net.pack({"b": [{"snap": snap}]})})
		else:
			items = [{"snap": snap}] + items # 画面の切り替えがあるので状況を先に
	if not items.is_empty():
		net.send({"t": kind, "d": Net.pack({"b": items})})

## ほかの人のキャラを、届いた位置へなめらかに近づける
func _step_remote(delta: float) -> void:
	for id in remote.keys():
		if not sim.players.has(id):
			remote.erase(id)
			continue
		var r: Array = remote[id]
		var p: Dictionary = sim.players[id]
		var goal: Vector2 = r[0]
		var dist: float = p.pos.distance_to(goal)
		var next: Vector2 = goal if dist > 40.0 else p.pos.move_toward(goal, maxf(p.stats.spd, dist * 7.0) * delta)
		if sim.dg.blocked(next, Sim.PR - 0.5): # 角を曲がるとき
			next = goal
		sim.set_input(id, next, r[1], r[2] or dist > 1.0, r[3], r[4])
		r[3] = false

func _on_client_data(from: int, d: Variant) -> void:
	if d is Dictionary and d.get("b") is Array:
		for x in d.b:
			if not (x is Dictionary):
				_on_client_data(from, x)
		return
	if sim == null or not (d is Array) or d.is_empty():
		return
	if d[0] is String and d[0] == "hero" and d.size() == 2 and d[1] is Dictionary:
		var found := members.filter(func(x): return int(x.id) == from)
		if found.is_empty():
			return
		heroes[from] = Hero.sanitize(d[1], found[0].cls)
		if screen == "game":
			sim.set_hero(from, heroes[from])
		_queue({"ok": from})
		return
	if screen != "game":
		return
	if d[0] == "i" and d.size() == 6 and d[1] is Vector2 and d[2] is Vector2 and d[3] is bool and d[4] is bool and d[5] is int:
		if d[1].is_finite():
			var dash: bool = d[4] or (remote.has(from) and remote[from][3])
			remote[from] = [d[1], d[2], d[3], dash, d[5]]
	elif d[0] == "a" and d.size() == 2 and d[1] is Vector2:
		sim.request_attack(from, d[1])
	elif d[0] == "s" and d.size() == 4 and d[1] is int and d[2] is Vector2 and d[3] is Vector2:
		sim.skill(from, d[1], d[2], d[3])
	elif d[0] == "c" and d.size() == 2 and d[1] is Array:
		sim.command(from, d[1])

func _on_host_data(d: Variant) -> void:
	if not (d is Dictionary):
		return
	if d.get("b") is Array:
		for x in d.b:
			if x is Dictionary and not x.has("b"):
				_on_host_data(x)
		return
	if d.get("ok") == my_id:
		hero_ok = true
	# ホストが持っている自分のキャラクターを受け取って保存する
	if d.get("me") is Array and d.me.size() == 2 and d.me[0] == my_id and hero_ok:
		_take_hero(Hero.sanitize(d.me[1], cls))
	if screen != "game":
		if not d.has("snap"):
			return
		_enter_game()
	if d.has("ev"):
		for e in d.ev:
			_event(e)
	if d.has("snap"):
		var t: float = d.snap.get("t", 0.0)
		if t < snap_time and snap_time - t < 2.0: # 追い越されて届いた古い状況
			return
		snap_time = t
		_apply(d.snap)

func _apply(s: Dictionary) -> void:
	view.my_id = my_id
	for p in s.p:
		if p[0] == my_id and p[12] != my_warp: # 階が変わったら決められた場所へ
			my_warp = p[12]
			my_pos = p[1]
			view.my_pos = my_pos
	view.apply(s)
	if s.state != shown_state:
		shown_state = s.state
		if s.state == "play":
			if result_box:
				result_box.queue_free()
				result_box = null
		else:
			_show_result(s)

func _show_result(s: Dictionary) -> void:
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel_root.add_child(center)
	result_box = center
	var p := PanelContainer.new()
	center.add_child(p)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(460, 0)
	box.add_theme_constant_override("separation", 12)
	p.add_child(box)
	var clear: bool = s.state == "clear"
	_label(box, "ダンジョン制覇！" if clear else "全滅してしまった…", 40, Color(1, 0.85, 0.4) if clear else Color(1, 0.5, 0.5))
	_label(box, "集めたコイン %d 枚" % s.coins)
	if my_id == 1:
		_button(box, "新しいダンジョンに挑戦", _host_start)
	else:
		_label(box, "部屋を作った人がもう一度はじめるのを待っています", 18)
	_button(box, "部屋を出る", show_title)

func _event(e: Dictionary) -> void:
	if e.k == "note": # 本人にだけ見せるお知らせ
		if int(e.id) == my_id:
			hud.say(e.text)
			if menu:
				menu.note.text = e.text
		return
	if not (sim == null and e.get("o") == my_id): # 自分の攻撃はもう手元で見せた
		view.fx(e)
		sfx.play(e.k)
	if e.k == "level":
		hud.say("%s がレベル%dになった" % [e.name, e.n])
	elif e.k == "msg":
		hud.say(e.text)
	elif e.k == "floor":
		hud.show_banner("最後の階　主をたおせ！" if e.n >= Dungeon.LAST_FLOOR else "地下 %d 階" % e.n)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and net: # 閉じるときに部屋を片づける
		net.close()

# ---------- キャラクターと持ち物画面 ----------

func _load_hero() -> void:
	if args.has("bot") or args.has("test"):
		hero = Hero.new_profile(cls) # テストでは保存データに触らない
		if args.has("level"):
			hero.lv = int(args.level)
		if args.has("gear"): # 画面確認用の持ち物
			var rng := RandomNumberGenerator.new()
			rng.seed = 8
			hero.gold = 900
			hero.gems = {"ruby": 2, "topaz": 1}
			for i in 14:
				Hero.give(hero, Hero.make_item(rng, hero.lv, cls, i % 6))
			for it in hero.bag.duplicate():
				if Hero.can_use(cls, it) and not hero.equip.has(Hero.TYPES[it.type].slot):
					Hero.command(hero, ["equip", it.uid], true, rng)
	else:
		hero = Hero.load_profile(cls)

func _store_hero() -> void:
	if not args.has("bot") and not args.has("test") and not hero.is_empty():
		Hero.save_profile(hero)

func _take_hero(p: Dictionary) -> void:
	hero = p
	hud.profile = hero
	_store_hero()
	if menu:
		menu.profile = hero
		menu.refresh()

func _title_menu() -> void:
	_load_hero()
	_open_menu()
	menu.command.connect(func(cmd):
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		menu.note.text = Hero.command(hero, cmd, true, rng)
		_store_hero()
		menu.refresh())

func _open_menu() -> void:
	menu = Menu.new()
	menu.profile = hero
	panel_root.add_child(menu)
	menu.closed.connect(_close_menu)

func _close_menu() -> void:
	if menu:
		menu.queue_free()
		menu = null

func _toggle_game_menu() -> void:
	if menu:
		_close_menu()
		return
	var me := _me()
	if me.is_empty():
		return
	_open_menu()
	menu_safe_time = 1.0
	menu.command.connect(_send_command)

func _send_command(cmd: Array) -> void:
	if sim:
		sim.command(my_id, cmd)
	else:
		_queue(["c", cmd])

func _use_skill(index: int, aim: Vector2, target: Vector2) -> void:
	if sim:
		sim.skill(my_id, index, aim, target)
	else:
		_queue(["s", index, aim, target])

## 押した瞬間だけ true
func _tapped(key: int, down: bool) -> bool:
	var was: bool = key_was.get(key, false)
	key_was[key] = down
	return down and not was

## ホスト: 変わったキャラクターを持ち主に届ける。取りこぼしに備えて時々全部送る。
func _sync_heroes(delta: float) -> void:
	me_time += delta
	if me_time < 0.4:
		return
	me_time = 0.0
	hero_wait += 0.4
	var all := hero_wait >= 6.0
	if all:
		hero_wait = 0.0
	for p in sim.players.values():
		if not (p.dirty or all) or not (p.loaded or p.id == my_id):
			continue
		p.dirty = false
		if p.id == my_id:
			_take_hero(p.prof.duplicate(true))
		else:
			_queue({"me": [p.id, p.prof.duplicate(true)]})

# ---------- 毎フレーム ----------

func _input(event: InputEvent) -> void:
	if screen != "game" or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	if chat_input:
		if event.keycode == KEY_ESCAPE:
			_close_chat()
			get_viewport().set_input_as_handled()
		return
	if event.keycode == KEY_TAB or event.keycode == KEY_I:
		_toggle_game_menu()
		get_viewport().set_input_as_handled()
	elif event.keycode == KEY_ESCAPE and menu:
		_close_menu()
	elif event.keycode == KEY_ESCAPE:
		show_title()
	elif event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER:
		_open_chat()
		get_viewport().set_input_as_handled()

func _physics_process(delta: float) -> void:
	if screen == "list":
		list_time += delta
		if list_time > 2.0 and net.is_open:
			list_time = 0.0
			net.send({"t": "list"})
	if args.has("bot"):
		_bot(delta)
	# 参加者: 自分のキャラクターを届くまで送る
	if my_id > 1 and not hero_ok and net.is_open and (screen == "lobby" or screen == "game"):
		hero_wait -= delta
		if hero_wait <= 0.0:
			hero_wait = 1.0
			_queue(["hero", hero])
	clock += delta
	if my_id > 1 and view.delay > 0.0: # 直接つながると遅れが減るので、映す時刻を今に近づける
		view.delay = move_toward(view.delay, View.DIRECT_DELAY if net.all_direct() else View.DELAY, delta * 0.1)
	if screen != "game":
		if screen == "lobby":
			_flush(delta, null)
		return
	var me := _me()
	if not me.is_empty():
		_control(me, delta)
	var snap: Variant = null
	if sim:
		_step_remote(delta)
		sim.step(delta)
		var s := sim.snapshot()
		s["t"] = clock
		if not sim.events.is_empty():
			var ev := sim.events.duplicate()
			sim.events.clear()
			_queue({"ev": ev})
			for e in ev:
				_event(e)
		_apply(s)
		_sync_heroes(delta)
		snap = s
	_flush(delta, snap)
	if menu:
		menu_safe_time += delta
		if menu_safe_time >= 0.5:
			menu_safe_time = 0.0
			var safe := _safe_here()
			if safe != menu.safe:
				menu.safe = safe
				menu.refresh()

func _safe_here() -> bool:
	for e in view.snap.get("e", []):
		if e[1] != "chest" and e[2].distance_to(my_pos) < 130.0 and view.dg.line_clear(my_pos, e[2]):
			return false
	return true

func _process(delta: float) -> void:
	if screen == "game":
		view.update(delta)

func _me() -> Array:
	if view.snap.is_empty():
		return []
	for p in view.snap.p:
		if p[0] == my_id:
			return p
	return []

## 自分のキャラは自分のパソコンで動かすので、操作が遅れない
func _control(me: Array, delta: float) -> void:
	var move := Vector2.ZERO
	var aim: Vector2 = me[2]
	var attacking := false
	var dash := false
	if args.has("bot"):
		var b := _bot_input(me)
		move = b.move
		aim = b.aim
		attacking = b.attack
	elif chat_input == null and menu == null: # 文字や持ち物画面の間は動かない
		if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
			move.x -= 1
		if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
			move.x += 1
		if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
			move.y -= 1
		if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
			move.y += 1
		var mouse := view.get_global_mouse_position() - my_pos
		if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			attacking = true
			aim = mouse.normalized()
		elif Input.is_physical_key_pressed(KEY_SPACE):
			attacking = true
			aim = move.normalized() if move != Vector2.ZERO else me[2]
		elif move != Vector2.ZERO:
			aim = move.normalized()
		dash = Input.is_physical_key_pressed(KEY_SHIFT)
		var target := view.get_global_mouse_position()
		var right := Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
		var skills := [right or Input.is_physical_key_pressed(KEY_Q), Input.is_physical_key_pressed(KEY_E), Input.is_physical_key_pressed(KEY_R)]
		for i in 3:
			if _tapped(100 + i, skills[i]):
				_use_skill(i, mouse.normalized(), target)
		var potions := {KEY_1: "hp", KEY_2: "mp", KEY_3: "buff"}
		for k in potions:
			if _tapped(k, Input.is_physical_key_pressed(k)):
				_send_command(["use", potions[k]])
	var down: bool = me[5]
	dash_cd = maxf(0.0, dash_cd - delta)
	dash_time = maxf(0.0, dash_time - delta)
	var started_dash := false
	if not down and view.snap.state == "play":
		move = move.limit_length(1.0)
		if dash and dash_cd <= 0.0 and move != Vector2.ZERO:
			dash_cd = 1.1
			dash_time = 0.16
			dash_dir = move.normalized()
			started_dash = true
			view.burst(my_pos, Color(0.8, 0.85, 1), 8, 40)
		var vel: Vector2 = move * me[18]
		if dash_time > 0.0:
			vel = dash_dir * 250.0
		my_pos = view.dg.move(my_pos, vel * delta, Sim.PR)
	else:
		my_pos = me[1]
	view.my_pos = my_pos
	var moving := move != Vector2.ZERO
	if sim:
		sim.set_input(my_id, my_pos, aim, moving, started_dash, my_warp)
		if attacking:
			sim.attack(my_id, aim)
	else:
		_queue_input(["i", my_pos, aim, moving, started_dash, my_warp])
		local_cd = maxf(0.0, local_cd - delta)
		if attacking and local_cd <= 0.0 and not down and view.snap.state == "play":
			local_cd = Sim.CLASSES[me[7]].cd
			_queue(["a", aim])
			# 返事を待たずに、振った様子と音を出す
			var kind: String = {"archer": "shoot", "mage": "cast", "priest": "cast"}.get(me[7], "swing")
			view.fx({"k": kind, "p": my_pos, "d": aim, "big": false})
			sfx.play(kind)

# ---------- 自動テスト用の自動プレイヤー ----------
# --bot host|join  --wait 人数  --seconds 秒  --shot 保存先

var bot_seen := {"snap": 0, "floor": 0, "hits": 0}
var bot_started := false

func _start_bot() -> void:
	pname = args.get("name", "bot")
	cls = args.get("class", "knight")
	if args.bot == "host":
		_request({"t": "create", "name": "テスト部屋", "max": int(args.get("max", "4")), "pname": pname, "cls": cls, "password": args.get("password", "")})
	elif args.bot == "title":
		return
	elif args.bot == "list":
		show_list()
	else:
		list_time = -0.5
		_request({"t": "list"})
		net.message.connect(func(m):
			if m.t == "rooms" and my_id == 0 and not m.rooms.is_empty():
				my_id = -1
				join_password = args.get("password", "")
				_join(str(m.rooms[0].id)))
		show_list()

func _bot_input(me: Array) -> Dictionary:
	var best := INF
	var target: Vector2 = me[1]
	for e in view.snap.e:
		var d: float = e[2].distance_to(my_pos)
		if d < best and view.dg.line_clear(my_pos, e[2]):
			best = d
			target = e[2]
	if best == INF:
		return {"move": Vector2.from_angle(bot_time), "aim": Vector2.RIGHT, "attack": true}
	var dir := (target - my_pos).normalized()
	return {"move": dir if best > 26.0 else Vector2.ZERO, "aim": dir, "attack": best < 120.0}

func _bot(delta: float) -> void:
	bot_time += delta
	if args.bot == "join" and screen == "lobby" and fmod(bot_time, 1.0) < delta:
		for m in members:
			if int(m.id) == my_id and not m.get("ready", false):
				net.send({"t": "ready", "v": true})
	if args.has("say") and my_id > 0 and bot_time >= 3.0:
		net.send({"t": "chat", "text": args.say})
		args.erase("say")
	if args.has("drop-at") and not drop_done and screen == "game" and bot_time >= float(args["drop-at"]):
		drop_done = true
		net.ws.close()
		print("DROP")
	if args.bot == "host" and screen == "lobby" and not bot_started and members.size() >= int(args.get("wait", "1")) and _all_ready():
		bot_started = true
		_host_start()
		if args.has("floor"):
			sim.load_floor(int(args.floor))
			if int(args.floor) >= Dungeon.LAST_FLOOR:
				for p in sim.players.values():
					p.pos = sim.dg.center(1) + Vector2(-20, 0)
					p.warp += 1
	if screen == "game" and not view.snap.is_empty() and args.has("skills") and fmod(bot_time, 0.6) < delta:
		var aim := _bot_input(_me())
		_use_skill(randi() % 3, aim.aim, my_pos + aim.aim * 60.0)
	if args.has("menu") and screen == "game" and bot_time >= float(args.get("menu-at", "4")) and menu == null and not _me().is_empty():
		_toggle_game_menu()
		menu.tab = args.menu
		menu.refresh()
	if screen == "game" and not view.snap.is_empty():
		bot_seen.snap = view.snap.p.size()
		bot_seen.floor = view.snap.floor
	if args.has("shot") and bot_time >= float(args.get("shot-at", "5")):
		var path: String = args.shot
		args.erase("shot")
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(path)
		print("SHOT ", path)
	if bot_time >= float(args.get("seconds", "8")):
		var me := _me()
		print("CHAT %s %s" % [pname, str(chat_log)])
		if not hero.is_empty():
			print("HERO %s lv=%d exp=%d gold=%d bag=%d ok=%s" % [pname, hero.lv, hero.exp, hero.gold, hero.bag.size(), hero_ok])
		print("BOT %s id=%d screen=%s players=%d floor=%d enemies=%d hp=%s pos=%s fps=%d" % [args.bot, my_id, screen, bot_seen.snap,
			bot_seen.floor, view.snap.get("e", []).size(), str(me[3]) if not me.is_empty() else "-", str(my_pos.round()), Engine.get_frames_per_second()])
		args.erase("bot")
		net.close()
		get_tree().quit()
