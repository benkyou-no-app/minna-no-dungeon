extends RefCounted
## ブラウザどうしを直接つなぐ(WebRTC)。つながるまで、また切れたときは中継サーバーを使う。
## 最初の打ち合わせ(signal)は net.gd が中継サーバー経由で届ける。

signal outgoing(key: String, data: Dictionary) # 相手に届けてほしい打ち合わせ
signal received(key: String, text: String)
signal opened(key: String)

const ICE := {"iceServers": [{"urls": ["stun:stun.l.google.com:19302"]}]} # 自分の住所を教えてくれる無料のサーバー
const GATHER_WAIT := 2.5 # 道の候補を集める時間。1通にまとめて送る(送れる数に限りがあるため)
const MAX_TEXT := 200000

var peers := {} # key -> {pc, sure, fast, sdp, type, ice, wait, sent, open, heard}
var clock := 0.0

static func supported() -> bool:
	return OS.has_feature("web") # PC版には直接つなぐ部品が入っていない

func _make(key: String) -> Dictionary:
	drop(key)
	var pc := WebRTCPeerConnection.new()
	if pc.initialize(ICE) != OK:
		return {}
	var p := {"pc": pc, "sdp": "", "type": "", "ice": [], "wait": 0.0, "sent": false, "open": false, "heard": -9.0}
	# sure は必ず届く。fast は古くなった状況を捨ててよいときに使う
	p.sure = pc.create_data_channel("sure", {"negotiated": true, "id": 1})
	p.fast = pc.create_data_channel("fast", {"negotiated": true, "id": 2, "ordered": false, "maxRetransmits": 0})
	if p.sure == null or p.fast == null:
		return {}
	pc.session_description_created.connect(func(type: String, sdp: String):
		p.type = type
		p.sdp = sdp
		pc.set_local_description(type, sdp))
	pc.ice_candidate_created.connect(func(media: String, index: int, name_: String):
		p.ice.append([media, index, name_]))
	peers[key] = p
	return p

## こちらから誘う
func offer(key: String) -> void:
	var p := _make(key)
	if not p.is_empty():
		p.pc.create_offer()

## 相手からの打ち合わせを受け取る
func accept(key: String, data: Variant) -> void:
	if not (data is Dictionary) or not (data.get("sdp") is String) or not (data.get("ice") is Array) or data.ice.size() > 40:
		return
	var type := str(data.get("type"))
	var p: Dictionary
	if type == "offer":
		p = _make(key)
	elif type == "answer" and peers.has(key):
		p = peers[key]
	if p.is_empty() or p.pc.set_remote_description(type, data.sdp) != OK:
		return
	for c in data.ice:
		if c is Array and c.size() == 3 and c[0] is String and c[2] is String:
			p.pc.add_ice_candidate(c[0], int(c[1]), c[2])

func poll(delta: float) -> void:
	clock += delta
	for key in peers.keys():
		var p: Dictionary = peers[key]
		p.pc.poll()
		if p.sdp != "" and not p.sent:
			p.wait += delta
			if p.wait >= GATHER_WAIT or p.pc.get_gathering_state() == WebRTCPeerConnection.GATHERING_STATE_COMPLETE:
				p.sent = true
				outgoing.emit(key, {"type": p.type, "sdp": p.sdp, "ice": p.ice})
		for ch in [p.sure, p.fast]:
			while ch.get_ready_state() == WebRTCDataChannel.STATE_OPEN and ch.get_available_packet_count() > 0:
				var bytes: PackedByteArray = ch.get_packet()
				if bytes.size() <= MAX_TEXT:
					p.heard = clock
					received.emit(key, bytes.get_string_from_utf8())
		if not p.open and is_open(key):
			p.open = true
			opened.emit(key)

func is_open(key: String) -> bool:
	if not peers.has(key):
		return false
	var p: Dictionary = peers[key]
	return p.pc.get_connection_state() == WebRTCPeerConnection.STATE_CONNECTED \
		and p.sure.get_ready_state() == WebRTCDataChannel.STATE_OPEN and p.fast.get_ready_state() == WebRTCDataChannel.STATE_OPEN

## 最近も直接届いているか
func is_fresh(key: String) -> bool:
	return is_open(key) and clock - peers[key].heard < 1.0

func send(key: String, text: String, fast := false) -> bool:
	if not is_open(key):
		return false
	var ch: WebRTCDataChannel = peers[key].fast if fast else peers[key].sure
	return ch.put_packet(text.to_utf8_buffer()) == OK

func drop(key: String) -> void:
	if peers.has(key):
		peers[key].pc.close()
		peers.erase(key)

func clear() -> void:
	for key in peers.keys():
		drop(key)
