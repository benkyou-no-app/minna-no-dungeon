extends Node
## 通信。登録のいらない公開 MQTT サーバー(WebSocket)を中継に使う。
## 部屋の管理は、部屋を作った人のパソコンが行う。
## 公開サーバーなので、送る内容はほかの人にも見える可能性がある。

signal connected
signal disconnected(reason: String)
signal message(msg: Dictionary)

const Direct := preload("res://direct.gd")
const DEFAULT_URL := "wss://broker.emqx.io:8084/mqtt"
const CLASSES := ["knight", "archer", "mage", "thief", "priest"]
const BEAT := 2.0 # 生きている合図を送る間隔
const LOST := 12.0 # これだけ合図がなければ切れたと見なす
const MEMBER_LOST := 30.0 # ホストは、再接続できるように少し長く席を残す
const REJOIN_TRIES := 5
const LETTERS := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789" # 招待コード用(I O 0 1 は使わない)
const LIST_LOST := 9.0
const MAX_PACKET := 200000

var direct := Direct.new()
var allow_direct := false # この部屋で直接つないでよいか
var _sig_retry := 0.0
var space := "minnanodungeon-v2" # このゲーム用の置き場所。テストでは変える
var ws: WebSocketPeer = null
var is_open := false
var token := ""
var code := "" # 自分が部屋を作るときの招待コード

var _url := ""
var _rejoin := 0 # 残りの再接続回数(0 なら再接続中ではない)
var _rejoin_at := -1.0
var _hosting := false # 入り直すのが部屋を作った人かどうか
var _password := "" # ホスト: 部屋のパスワード(ハッシュ)
var _public := true
var _chat_time := {} # ホスト: token -> 最後の発言

var _buf := PackedByteArray()
var _wait := 0.0
var _clock := 0.0
var _beat := 0.0
var _ping := 0.0
var _packet_id := 0

var _role := "" # "" / list / host / joining / member
var _room := ""
var _info := {} # ホスト: 部屋の情報
var _members := {} # ホスト: token -> {id, name, cls, seen}
var _next_id := 2
var _heard := 0.0 # 参加者: ホストから最後に届いた時刻
var _rooms := {} # 一覧: id -> {info, seen}
var _listed := "" # 前回画面に出した一覧
var _join_msg := {} # 返事が来るまで送り直す参加のお願い
var _join_time := 0.0
var _retry := 0.0
var _seen_members := "" # 参加者: 前回受け取った参加者一覧

static func room_code() -> String:
	var out := ""
	for b in Crypto.new().generate_random_bytes(6):
		out += LETTERS[b % 32]
	return out

static func hash_password(room: String, password: String) -> String:
	return (room + ":" + password).sha256_text() if password != "" else ""

func _init() -> void:
	direct.outgoing.connect(_send_signal)
	direct.received.connect(_on_direct)
	direct.opened.connect(func(_key): message.emit({"t": "direct"}))

## 全員と直接つながっているか(送る回数を増やしてよいか)
func all_direct() -> bool:
	if _role == "member":
		return direct.is_open("host")
	if _role != "host" or _members.size() < 2:
		return false
	return _members.keys().all(func(k): return k == token or direct.is_open(k))

func _send_signal(key: String, data: Dictionary) -> void:
	if _role == "member":
		_publish("r/%s/h" % _room, {"t": "sig", "from": token, "v": data})
	elif _role == "host":
		_publish("r/%s/m/%s" % [_room, key], {"t": "sig", "v": data})

func _on_direct(key: String, text: String) -> void:
	if _role == "member" and key == "host":
		_heard = _clock
		message.emit({"t": "msg", "d": text})
	elif _role == "host" and _members.has(key):
		_members[key].seen = _clock
		message.emit({"t": "from", "from": _members[key].id, "d": text})

func connect_to(url: String) -> void:
	close()
	token = Crypto.new().generate_random_bytes(8).hex_encode()
	code = room_code()
	_url = url.strip_edges()
	_open_socket()

func _open_socket() -> void:
	ws = WebSocketPeer.new()
	ws.supported_protocols = PackedStringArray(["mqtt"])
	ws.inbound_buffer_size = 1 << 20
	ws.outbound_buffer_size = 1 << 20
	ws.max_queued_packets = 4096
	_wait = 0.0
	_buf.clear()
	if ws.connect_to_url(_url if _url != "" else DEFAULT_URL) != OK:
		ws = null
		disconnected.emit.call_deferred("サーバーの住所が正しくありません")

func close() -> void:
	if ws and is_open:
		if _role == "host":
			_publish("r/%s/a" % _room, {"t": "closed"})
			_publish("rooms/" + _room, null, true)
			_chat_time.clear()
		elif _role == "member":
			_publish("r/%s/h" % _room, {"t": "leave", "from": token})
		_raw(0xE0, PackedByteArray()) # DISCONNECT
		ws.poll()
		ws.close()
		ws.poll()
	ws = null
	is_open = false
	direct.clear()
	allow_direct = false
	_role = ""
	_room = ""
	_rejoin = 0
	_rejoin_at = -1.0
	_members.clear()
	_rooms.clear()
	_listed = ""

## 画面側からのお願いを、MQTT の送信に置き換える
func send(msg: Dictionary) -> void:
	if not is_open:
		return
	match msg.get("t", ""):
		"list":
			if _role == "":
				_role = "list"
				_subscribe(["rooms/+"])
			_emit_rooms()
		"create":
			if _role == "host":
				return
			_role = "host"
			_room = code
			_public = msg.get("public", true) == true
			_password = hash_password(_room, str(msg.get("password", "")))
			_next_id = 2
			_members.clear()
			allow_direct = msg.get("direct", false) == true and Direct.supported()
			_info = {"name": _clean(msg.get("name"), 16, "ダンジョン"), "max": clampi(int(msg.get("max", 4)), 1, 8), "playing": false}
			_members[token] = {"id": 1, "name": _clean(msg.get("pname"), 8, "ぼうけん者"), "cls": _cls(msg.get("cls")), "seen": _clock, "ready": true}
			_subscribe(["r/%s/h" % _room])
			_advertise()
			message.emit({"t": "joined", "you": 1, "room": _room, "name": _info.name, "max": _info.max})
			message.emit({"t": "members", "list": _member_list()})
		"join":
			if _role == "joining" or _role == "member" or _role == "host":
				return
			_role = "joining"
			_room = str(msg.get("room", "")).strip_edges().to_upper()
			if _room.length() != 6 or not _valid_code(_room):
				_role = "list"
				message.emit({"t": "error", "text": "招待コードは6文字です"})
				return
			_rejoin = 0
			_heard = _clock
			_subscribe(["r/%s/a" % _room, "r/%s/m/%s" % [_room, token]])
			# 公開サーバーでは返事が届かないことがあるので、_process で送り直す
			_join_msg = {"t": "join", "from": token, "pname": msg.get("pname"), "cls": msg.get("cls"),
				"pw": hash_password(_room, str(msg.get("password", "")))}
			_join_time = _clock
			_retry = 0.0
			_publish("r/%s/h" % _room, _join_msg)
		"start":
			if _role == "host":
				_info.playing = true
				_advertise()
				_publish("r/%s/a" % _room, {"t": "started"})
		"ready":
			if _role == "member":
				_publish("r/%s/h" % _room, {"t": "ready", "from": token, "v": msg.v == true})
		"chat":
			var text := _clean(msg.get("text"), 60, "")
			if text == "":
				return
			if _role == "member":
				_publish("r/%s/h" % _room, {"t": "chat", "from": token, "text": text})
			elif _role == "host":
				_chat(_members[token].name, text)
		"h":
			if _role == "member" and not direct.send("host", msg.d):
				_publish("r/%s/h" % _room, {"t": "h", "from": token, "d": msg.d})
		"a":
			if _role == "host" and _members.size() > 1:
				var relay := false # 直接送れない人が1人でもいれば、中継にも出す
				for k in _members:
					if k != token and not direct.send(k, msg.d, msg.get("fast", false)):
						relay = true
				if relay:
					_publish("r/%s/a" % _room, {"t": "msg", "d": msg.d})

# ---------- 届いたものの処理 ----------

func _on_publish(topic: String, payload: PackedByteArray) -> void:
	if not topic.begins_with(space + "/"):
		return
	var parts := topic.substr(space.length() + 1).split("/")
	var m: Variant = null
	if not payload.is_empty():
		var json := JSON.new()
		if json.parse(payload.get_string_from_utf8()) != OK or not (json.data is Dictionary):
			return
		m = json.data
	if parts[0] == "rooms" and parts.size() == 2:
		_on_listing(parts[1], m)
		return
	if m == null or parts.size() < 3 or parts[1] != _room:
		return
	if parts[2] == "h" and _role == "host":
		_on_member_message(m)
	elif (parts[2] == "a" or parts[2] == "m") and (_role == "joining" or _role == "member"):
		_on_host_message(m)

func _on_listing(id: String, m: Variant) -> void:
	if _role != "list":
		return
	if m == null:
		_rooms.erase(id)
	elif m.get("name") is String and m.get("n") is float and m.get("max") is float:
		_rooms[id] = {"seen": _clock, "info": {"id": id, "name": _clean(m.name, 16, "ダンジョン"),
			"n": int(m.n), "max": clampi(int(m.max), 1, 8), "playing": m.get("playing") == true,
			"locked": m.get("locked") == true}}
	_emit_rooms()

func _emit_rooms() -> void:
	var list := []
	for id in _rooms.keys():
		if _clock - _rooms[id].seen > LIST_LOST: # 消し忘れの古い部屋
			_rooms.erase(id)
		else:
			list.append(_rooms[id].info)
	list.sort_custom(func(a, b): return a.id < b.id)
	var key := JSON.stringify(list)
	if key != _listed: # 変わったときだけ描き直す(押している最中にボタンが消えないように)
		_listed = key
		message.emit({"t": "rooms", "rooms": list})

func _on_member_message(m: Dictionary) -> void:
	var from := str(m.get("from", ""))
	if from.length() != 16 or not from.is_valid_hex_number() or from == token:
		return
	match m.get("t"):
		"join":
			var reply := "r/%s/m/%s" % [_room, from]
			if not _members.has(from):
				if _password != "" and str(m.get("pw", "")) != _password:
					_publish(reply, {"t": "error", "text": "パスワードが違います"})
					return
				if _members.size() >= _info.max:
					_publish(reply, {"t": "error", "text": "その部屋は満員です"})
					return
				_members[from] = {"id": _next_id, "name": _clean(m.get("pname"), 8, "ぼうけん者"), "cls": _cls(m.get("cls")), "seen": _clock, "ready": false}
				_next_id += 1
			_publish(reply, {"t": "joined", "you": _members[from].id, "room": _room, "name": _info.name, "max": _info.max, "direct": allow_direct})
			_members_changed()
		"ready":
			if _members.has(from):
				_members[from].seen = _clock
				_members[from].ready = m.get("v") == true
				_members_changed()
		"chat":
			if _members.has(from) and _clock - _chat_time.get(from, -9.0) > 0.4:
				_chat_time[from] = _clock
				var text := _clean(m.get("text"), 60, "")
				if text != "":
					_chat(_members[from].name, text)
		"sig":
			if _members.has(from) and allow_direct:
				direct.accept(from, m.get("v"))
		"leave":
			direct.drop(from)
			if _members.erase(from):
				_members_changed()
		"ping":
			if _members.has(from):
				_members[from].seen = _clock
		"h":
			if _members.has(from) and m.get("d") is String:
				_members[from].seen = _clock
				message.emit({"t": "from", "from": _members[from].id, "d": m.d})

func _on_host_message(m: Dictionary) -> void:
	_heard = _clock
	match m.get("t"):
		"sig":
			if _role == "member" and allow_direct:
				direct.accept("host", m.get("v"))
		"joined":
			if _role == "joining":
				_role = "member"
				allow_direct = m.get("direct") == true and Direct.supported()
				if allow_direct and not direct.is_open("host"):
					_sig_retry = 0.0
					direct.offer("host")
				_seen_members = ""
				if _rejoin > 0: # 再接続できた
					_rejoin = 0
					message.emit({"t": "reconnected", "you": int(m.get("you", 0))})
					return
				message.emit({"t": "joined", "you": int(m.get("you", 0)), "room": _room,
					"name": _clean(m.get("name"), 16, "ダンジョン"), "max": clampi(int(m.get("max", 4)), 1, 8)})
		"error":
			if _role != "joining":
				return
			_rejoin = 0
			_leave_room()
			message.emit({"t": "error", "text": _clean(m.get("text"), 40, "参加できませんでした")})
		"members":
			if _role == "member" and m.get("list") is Array:
				var list := []
				for x in m.list:
					if x is Dictionary and x.get("id") is float:
						list.append({"id": int(x.id), "name": _clean(x.get("name"), 8, "ぼうけん者"), "cls": _cls(x.get("cls")), "ready": x.get("ready") == true})
				var key := JSON.stringify(list)
				if key != _seen_members:
					_seen_members = key
					message.emit({"t": "members", "list": list})
		"msg":
			if _role == "member" and m.get("d") is String and not direct.is_fresh("host"):
				message.emit({"t": "msg", "d": m.d})
		"chat":
			if _role == "member":
				message.emit({"t": "chat", "name": _clean(m.get("name"), 8, "?"), "text": _clean(m.get("text"), 60, "")})
		"closed":
			if _role == "member":
				message.emit({"t": "closed"})
			elif _role == "joining":
				_leave_room()
				message.emit({"t": "error", "text": "その部屋はもうありません"})

func _leave_room() -> void:
	_unsubscribe(["r/%s/a" % _room, "r/%s/m/%s" % [_room, token]])
	_role = "list"
	_room = ""

func _member_list() -> Array:
	return _members.values().map(func(x): return {"id": x.id, "name": x.name, "cls": x.cls, "ready": x.ready})

func _chat(name_: String, text: String) -> void:
	_publish("r/%s/a" % _room, {"t": "chat", "name": name_, "text": text})
	message.emit({"t": "chat", "name": name_, "text": text})

static func _valid_code(s: String) -> bool:
	for c in s:
		if not c in LETTERS:
			return false
	return true

func _members_changed() -> void:
	var list := _member_list()
	_publish("r/%s/a" % _room, {"t": "members", "list": list})
	_advertise()
	message.emit({"t": "members", "list": list})

func _advertise() -> void:
	if _public:
		_publish("rooms/" + _room, {"name": _info.name, "max": _info.max, "n": _members.size(),
			"playing": _info.playing, "locked": _password != ""}, true)

static func _clean(s: Variant, n: int, fallback: String) -> String:
	if not (s is String):
		return fallback
	var out := ""
	for c in s:
		if c.unicode_at(0) >= 32:
			out += c
	out = out.strip_edges().left(n)
	return out if out != "" else fallback

static func _cls(c: Variant) -> String:
	return c if c is String and c in CLASSES else "knight"

# ---------- 状況データの圧縮 ----------

static func pack(v: Variant) -> String:
	var raw := var_to_bytes(v)
	var head := PackedByteArray([0, 0, 0, 0])
	head.encode_u32(0, raw.size())
	return Marshalls.raw_to_base64(head + raw.compress(FileAccess.COMPRESSION_DEFLATE))

static func unpack(s: Variant) -> Variant:
	if not (s is String) or s.length() < 8 or s.length() > MAX_PACKET:
		return null
	var data := Marshalls.base64_to_raw(s)
	if data.size() < 5:
		return null
	var size := data.decode_u32(0)
	if size == 0 or size > MAX_PACKET:
		return null
	var raw := data.slice(4).decompress(size, FileAccess.COMPRESSION_DEFLATE)
	return bytes_to_var(raw) if raw.size() == size else null

# ---------- MQTT ----------

static func _str(s: String) -> PackedByteArray:
	var b := s.to_utf8_buffer()
	return PackedByteArray([b.size() >> 8, b.size() & 255]) + b

static func frame(type: int, body: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray([type])
	var n := body.size()
	while true:
		var digit := n % 128
		n /= 128
		out.append(digit | (128 if n > 0 else 0))
		if n == 0:
			break
	return out + body

## たまったデータから、そろった分だけ取り出す -> [[種類, 中身], ...]
static func parse(buf: PackedByteArray) -> Dictionary:
	var out := []
	var pos := 0
	while pos + 2 <= buf.size():
		var n := 0
		var mul := 1
		var i := pos + 1
		var done := false
		while i < buf.size() and i < pos + 5:
			n += (buf[i] & 127) * mul
			mul *= 128
			i += 1
			if buf[i - 1] < 128:
				done = true
				break
		if not done or i + n > buf.size():
			break
		out.append([buf[pos], buf.slice(i, i + n)])
		pos = i + n
	return {"packets": out, "rest": buf.slice(pos)}

func _raw(type: int, body: PackedByteArray) -> void:
	if ws and ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		ws.send(frame(type, body), WebSocketPeer.WRITE_MODE_BINARY)

func _publish(topic: String, data: Variant, retain := false) -> void:
	var body := _str(space + "/" + topic)
	if data != null:
		body.append_array(JSON.stringify(data).to_utf8_buffer())
	_raw(0x31 if retain else 0x30, body)

func _subscribe(topics: Array) -> void:
	_packet_id = _packet_id % 65000 + 1
	var body := PackedByteArray([_packet_id >> 8, _packet_id & 255])
	for t in topics:
		body.append_array(_str(space + "/" + t))
		body.append(0)
	_raw(0x82, body)

func _unsubscribe(topics: Array) -> void:
	_packet_id = _packet_id % 65000 + 1
	var body := PackedByteArray([_packet_id >> 8, _packet_id & 255])
	for t in topics:
		body.append_array(_str(space + "/" + t))
	_raw(0xA2, body)

func _send_connect() -> void:
	# 突然切れたら、サーバーが部屋一覧の自分の部屋を消してくれる(遺言)
	var body := _str("MQTT")
	body.append_array(PackedByteArray([4, 0x26, 0, 30])) # 3.1.1 / 新規+遺言+遺言を保持 / 30秒
	body.append_array(_str("mnd-" + token))
	body.append_array(_str(space + "/rooms/" + code))
	body.append_array(PackedByteArray([0, 0]))
	_raw(0x10, body)

func _process(delta: float) -> void:
	_clock += delta
	direct.poll(delta)
	# 打ち合わせが届かなかったときは、何回か誘い直す
	if _role == "member" and allow_direct and is_open and not direct.is_open("host"):
		_sig_retry += delta
		if _sig_retry > 12.0:
			_sig_retry = 0.0
			direct.offer("host")
	if ws == null:
		if _rejoin_at >= 0.0 and _clock >= _rejoin_at:
			_rejoin_at = -1.0
			_open_socket()
		return
	var peer := ws
	peer.poll()
	var st := peer.get_ready_state()
	if st == WebSocketPeer.STATE_OPEN:
		if _wait >= 0.0: # つながった直後に一度だけ
			_wait = -1.0
			_send_connect()
		while ws == peer and peer.get_available_packet_count() > 0:
			_buf.append_array(peer.get_packet())
			var r := parse(_buf)
			_buf = r.rest
			for p in r.packets:
				if ws != peer:
					return
				_on_packet(p[0], p[1])
		if ws == peer and is_open:
			_tick(delta)
			if _role == "joining":
				_retry += delta
				if _retry >= 0.7:
					_retry = 0.0
					_publish("r/%s/h" % _room, _join_msg)
	elif st == WebSocketPeer.STATE_CONNECTING:
		_wait += delta
		if _wait > 15.0:
			_fail("サーバーにつながりませんでした")
	elif st == WebSocketPeer.STATE_CLOSED:
		_fail("サーバーとの接続が切れました" if is_open else "サーバーにつながりませんでした")

## 接続が切れたら入り直す。参加者は同じ席へ、部屋を作った人は同じ部屋を続ける
func _start_rejoin() -> bool:
	if _role == "member" or _role == "host":
		_rejoin = REJOIN_TRIES
		_hosting = _role == "host"
		message.emit({"t": "reconnecting"})
	if _rejoin <= 0:
		return false
	_rejoin -= 1
	if ws:
		ws.close()
	ws = null
	is_open = false
	_role = "rejoin"
	_rejoin_at = _clock + 2.0
	return true

func _fail(reason: String) -> void:
	if _start_rejoin():
		return
	ws = null
	is_open = false
	close()
	disconnected.emit(reason)

func _on_packet(type: int, body: PackedByteArray) -> void:
	if type >> 4 == 2: # CONNACK
		if body.size() == 2 and body[1] == 0:
			is_open = true
			_ping = 0.0
			if _role == "rejoin" and _hosting:
				_resume_room()
			elif _role == "rejoin":
				_role = "joining"
				_rejoin = maxi(_rejoin, 1)
				_heard = _clock
				_join_time = _clock
				_retry = 0.0
				_subscribe(["r/%s/a" % _room, "r/%s/m/%s" % [_room, token]])
				_publish("r/%s/h" % _room, _join_msg)
			else:
				connected.emit()
		else:
			_fail("サーバーに断られました")
	elif type >> 4 == 3 and body.size() >= 2: # PUBLISH
		var n := body[0] * 256 + body[1]
		var start := 2 + n + (2 if type & 6 else 0)
		if start <= body.size():
			_on_publish(body.slice(2, 2 + n).get_string_from_utf8(), body.slice(start))

func _resume_room() -> void:
	_role = "host"
	_rejoin = 0
	for k in _members: # 切れていた間の分で、参加者を追い出さない
		_members[k].seen = _clock
	_subscribe(["r/%s/h" % _room])
	_members_changed()
	message.emit({"t": "rehosted"})

func _tick(delta: float) -> void:
	_ping += delta
	if _ping > 10.0:
		_ping = 0.0
		_raw(0xC0, PackedByteArray()) # PINGREQ
	_beat += delta
	if _beat < BEAT:
		return
	_beat = 0.0
	match _role:
		"host":
			_advertise()
			# 生きている合図を兼ねて参加者一覧を送る(取りこぼしても次で直る)
			_publish("r/%s/a" % _room, {"t": "members", "list": _member_list()})
			var gone := _members.keys().filter(func(k): return k != token and _clock - _members[k].seen > MEMBER_LOST)
			for k in gone:
				_members.erase(k)
				direct.drop(k)
			if not gone.is_empty():
				_members_changed()
		"member":
			_publish("r/%s/h" % _room, {"t": "ping", "from": token})
			if _clock - _heard > LOST:
				_start_rejoin()
		"joining":
			if _clock - _join_time > LOST:
				if _rejoin > 0:
					_rejoin = 0
					message.emit({"t": "closed"})
					return
				_leave_room()
				message.emit({"t": "error", "text": "部屋から返事がありません"})
		"list":
			_emit_rooms()
