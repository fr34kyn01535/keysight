class_name WifiPiano
extends Node
## A piano that isn't plugged into the headset: something near it passes the keys on over the network.
##
## - A phone: Chrome on Android can read MIDI devices. KeySight serves the page that does it.
##   Browsers only allow that on encrypted pages, so KeySight makes its own certificate and the
##   phone warns about it once.
## - RTP-MIDI (AppleMIDI): built into macOS, there are programs for Windows and Linux, apps and boxes.
##
## Only listens while the option is on, and only ever takes in notes and pedals.

signal message(status: int, data1: int, data2: int)
signal device(name: String)          # "" = gone
signal output(headset: bool)         # does the headset make the sound (the phone chooses)

const PAGE_PORT := 4700              # plain, sends the browser on to the next one
const TLS_PORT := 4701
const RTP_PORT := 5004               # and 5005 for the notes
const KEY_FILE := "user://wifi_piano.key"
const CERT_FILE := "user://wifi_piano.crt"
const MAX_CLIENTS := 12
const MAX_REQUEST := 8192

var on := false
var connected := ""                  # name of the piano
var delay_ms := -1.0
var samples := {}                    # note -> {velocity: path}, for a phone that plays the piano
var why := ""                        # why the last one went

var _plain := TCPServer.new()
var _tls := TCPServer.new()
var _options: TLSOptions
var _task := -1
var _page := PackedByteArray()
var _clients: Array[Dictionary] = []   # {tcp, tls, buf, state, since, name}
var _control := PacketPeerUDP.new()
var _data := PacketPeerUDP.new()
var _session := {}                   # the RTP-MIDI partner
var _ssrc := randi() | 1
var _sound := ""                     # as last told to the phone
var _held := {}                      # [channel, note] -> true
var _pedals := {}                    # [channel, controller] -> value


func start() -> void:
	if on:
		return
	on = true
	_page = FileAccess.get_file_as_bytes("res://web/piano.html")
	_plain.listen(PAGE_PORT)
	_tls.listen(TLS_PORT)
	_control.bind(RTP_PORT)
	_data.bind(RTP_PORT + 1)
	if _options == null and _task < 0:
		_task = WorkerThreadPool.add_task(_make_certificate)   # takes a few seconds the first time


func stop() -> void:
	if not on:
		return
	on = false
	if not _session.is_empty():
		_send(_control, _command("BY", _session["token"]), _session["host"], _session["port"])
	for c in _clients:
		c["tcp"].disconnect_from_host()
	_clients.clear()
	output.emit(true)
	_plain.stop()
	_tls.stop()
	_control.close()
	_data.close()
	_gone()


func _exit_tree() -> void:
	stop()
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


## Kept, so the phone only has to be told once that the page is all right.
func _make_certificate() -> void:
	var key := CryptoKey.new()
	var cert := X509Certificate.new()
	if key.load(KEY_FILE) != OK or cert.load(CERT_FILE) != OK:
		var crypto := Crypto.new()
		key = crypto.generate_rsa(2048)
		cert = crypto.generate_self_signed_certificate(key, "CN=KeySight,O=KeySight,C=DE", "20250101000000", "20450101000000")
		key.save(KEY_FILE)
		FileAccess.set_unix_permissions(KEY_FILE, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
		cert.save(CERT_FILE)
	_options = TLSOptions.server(key, cert)


## This device's address in the home network, or "".
static func address() -> String:
	var other := RegEx.create_from_string("^(lo|docker|br-|veth|virbr|podman|cni|flannel|tailscale|wg|tun|usb)|ap$")
	for i: Dictionary in IP.get_local_interfaces():
		if other.search(i["name"]) != null:
			continue
		for a: String in i["addresses"]:
			if a.count(".") == 3 and not a.begins_with("127.") and not a.begins_with("169.254."):
				return a
	return ""


func _process(_delta: float) -> void:
	if not on:
		return
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	while _plain.is_connection_available():
		_accept(_plain.take_connection(), false)
	while _options != null and _tls.is_connection_available():
		_accept(_tls.take_connection(), true)
	for c: Dictionary in _clients.duplicate():
		if not _serve(c):
			_drop(c)
	_rtp()


func _drop(c: Dictionary) -> void:
	c["tcp"].disconnect_from_host()
	_clients.erase(c)
	_choose_output()
	if c["name"] != "":
		_choose_name()


# ---------------------------------------------------------------- the page for the phone

func _accept(tcp: StreamPeerTCP, encrypted: bool) -> void:
	if _clients.size() >= MAX_CLIENTS:
		tcp.disconnect_from_host()
		return
	tcp.set_no_delay(true)
	var c := {"tcp": tcp, "tls": null, "buf": PackedByteArray(), "state": "request", "since": Time.get_ticks_msec(), "name": "",
		"out": PackedByteArray(), "files": [], "sound": ""}
	if encrypted:
		c["tls"] = StreamPeerTLS.new()
		if c["tls"].accept_stream(tcp, _options) != OK:
			tcp.disconnect_from_host()
			return
	_clients.append(c)


## Reads and answers; false when the connection is over.
func _serve(c: Dictionary) -> bool:
	if Time.get_ticks_msec() - c["since"] > 10000:   # nothing heard: the page asks every two seconds
		why = "nothing heard for 10 s"
		return false
	why = "closed by the other side"
	var s: StreamPeer = c["tcp"]
	c["tcp"].poll()
	if c["tls"] != null:
		c["tls"].poll()
		if c["tls"].get_status() == StreamPeerTLS.STATUS_HANDSHAKING:
			return true
		if c["tls"].get_status() != StreamPeerTLS.STATUS_CONNECTED:
			return false
		s = c["tls"]
	elif c["tcp"].get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	var n := s.get_available_bytes()
	if n > 0:
		var r := s.get_partial_data(mini(n, MAX_REQUEST))
		if r[0] != OK:
			return false
		c["buf"].append_array(r[1])
		if c["state"] != "sent":
			c["since"] = Time.get_ticks_msec()
	if c["buf"].size() > MAX_REQUEST * 2:
		return false
	if not _write(c, s):
		return false
	match c["state"]:
		"request": return _answer(c, s)
		"socket": return _frames(c, s)
	if not c["out"].is_empty():
		return true
	return Time.get_ticks_msec() - c["since"] < 1000    # "sent": leave it a moment to arrive


## A little at a time, so that the picture doesn't stop while the phone loads the piano.
func _write(c: Dictionary, s: StreamPeer) -> bool:
	for i in 4:
		if c["out"].size() < 16384 and not c["files"].is_empty():
			var f: Array = c["files"].pop_front()          # note, velocity, size, sound
			var b := FileAccess.get_file_as_bytes(f[2])
			c["out"] += PackedByteArray([f[0], f[1]]) + _b32(b.size()) + b
		if c["out"].is_empty():
			return true
		var r := s.put_partial_data(c["out"].slice(0, 16384))
		if r[0] != OK:
			return false
		if r[1] == 0:
			return true
		c["out"] = c["out"].slice(r[1])
		c["since"] = Time.get_ticks_msec()
	return true


## The piano for the phone: two of the loudnesses, that is enough there and loads faster.
func _sample_list() -> Array:
	var out := []
	for wanted: int in [85, 54]:
		for note: int in samples:
			var best := -1
			for v: int in samples[note]:
				if best < 0 or absi(v - wanted) < absi(best - wanted):
					best = v
			if not out.any(func(f: Array) -> bool: return f[0] == note and f[1] == best):
				out.append([note, best, samples[note][best]])
	return out


func _answer(c: Dictionary, s: StreamPeer) -> bool:
	var text: String = c["buf"].get_string_from_ascii()
	var end := text.find("\r\n\r\n")
	if end < 0:
		return true
	var head := text.left(end).split("\r\n")
	var h := {}
	for i in range(1, head.size()):
		h[head[i].get_slice(":", 0).strip_edges().to_lower()] = head[i].substr(head[i].find(":") + 1).strip_edges()
	var path := head[0].get_slice(" ", 1)
	var host: String = h.get("host", "")
	c["buf"] = PackedByteArray()
	if c["tls"] == null:
		var name := host.get_slice(":", 0)
		if RegEx.create_from_string("^[A-Za-z0-9.\\-]+$").search(name) == null:
			return false
		_reply(s, "302 Found", PackedByteArray(), "Location: https://%s:%d/\r\n" % [name, TLS_PORT])
	elif path == "/ws" and h.get("upgrade", "").to_lower() == "websocket":
		if h.get("origin", "") != "https://" + host:   # not from other web pages
			return false
		var sha: PackedByteArray = str(h.get("sec-websocket-key", "") + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").sha1_buffer()
		s.put_data(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %s\r\n\r\n" % Marshalls.raw_to_base64(sha)).to_ascii_buffer())
		c["state"] = "socket"
		return true
	elif path == "/":
		_reply(s, "200 OK", _page.get_string_from_utf8().replace("lang=\"en\"", "lang=\"%s\"" % TranslationServer.get_locale().left(2)).to_utf8_buffer(), "Content-Type: text/html; charset=utf-8\r\nPermissions-Policy: midi=(self)\r\n")
	elif path == "/piano":
		c["files"] = _sample_list()
		s.put_data("HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".to_ascii_buffer())
	else:
		_reply(s, "404 Not Found", PackedByteArray(), "")
	c["state"] = "sent"
	return true


static func _reply(s: StreamPeer, code: String, body: PackedByteArray, headers: String) -> void:
	s.put_data(("HTTP/1.1 %s\r\n%sContent-Length: %d\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n" % [code, headers, body.size()]).to_ascii_buffer() + body)


## The messages of a web socket: text "name ...", "sound headset|phone|both|off" or "ping", or the bytes of one MIDI message.
func _frames(c: Dictionary, s: StreamPeer) -> bool:
	var b: PackedByteArray = c["buf"]
	while b.size() >= 6:
		var size := b[1] & 0x7F
		if size > 125 or not b[1] & 0x80 or not b[0] & 0x80:   # ours are short, whole and masked
			return false
		if b.size() < 6 + size:
			break
		var d := b.slice(6, 6 + size)
		for i in size:
			d[i] ^= b[2 + i % 4]
		var kind := b[0] & 0x0F
		b = b.slice(6 + size)
		match kind:
			1:
				var text := d.get_string_from_utf8()
				if text == "ping":
					_say(c, "")
				elif text.begins_with("name "):
					c["name"] = text.substr(5).strip_edges().left(60)
					for other: Dictionary in _clients.duplicate():     # it came back before we noticed it was gone
						if other != c and other["state"] == "socket" and other["name"] == c["name"] and c["name"] != "":
							_release()
							other["tcp"].disconnect_from_host()
							_clients.erase(other)
					_choose_name()
				elif text.begins_with("sound "):
					c["sound"] = text.substr(6)
					_choose_output()
					if _sound != "":
						_say(c, _sound)
			2:
				if d.size() >= 2:
					_emit(d[0], d[1], d[2] if d.size() > 2 else 0)
			8: return false
			9: c["out"] += PackedByteArray([0x8A, size]) + d
	c["buf"] = b
	return true


# ---------------------------------------------------------------- notes

func _emit(status: int, d1: int, d2: int) -> void:
	if status < 0x80 or status >= 0xF0 or d1 > 127 or d2 > 127:
		return
	var ch := status & 0x0F
	match status & 0xF0:
		0x90 when d2 > 0: _held[[ch, d1]] = true
		0x90, 0x80: _held.erase([ch, d1])
		0xB0: _pedals[[ch, d1]] = d2
	message.emit(status, d1, d2)


func _choose_name() -> void:
	var name := ""
	for c in _clients:
		if c["name"] != "":
			name = c["name"]
	if name == "" and not _session.is_empty():
		name = _session["name"]
	if name == connected:
		return
	if name == "":
		_gone()
		return
	connected = name
	device.emit(name)


## The phone that connected last decides; without one the headset plays.
func _choose_output() -> void:
	var where := ""
	for c in _clients:
		if c["sound"] != "":
			where = c["sound"]
	output.emit(where not in ["phone", "off"])


## A line for every phone that makes sound.
func tell(text: String) -> void:
	for c in _clients:
		if c["sound"] in ["phone", "both"]:
			_say(c, text)


static func _say(c: Dictionary, text: String) -> void:
	var b := text.to_utf8_buffer()
	if c["state"] == "socket" and c["out"].size() < 65536:
		c["out"] += (PackedByteArray([0x81, b.size()]) if b.size() < 126 else PackedByteArray([0x81, 126, b.size() >> 8, b.size() & 0xFF])) + b


## The keys of a piano at the phone are played there without the way to the headset and back.
func pass_note(note: int, velocity: int, own: bool) -> void:
	for c in _clients:
		if c["sound"] in ["phone", "both"] and not (own and c["name"] != ""):
			_say(c, "note %d %d" % [note, velocity])


## Do the piano's own keys make a sound, how loud, which ones operate the menu, and the language.
func set_sound(own: bool, volume: float, silent: Array) -> void:
	var text := "set %d %.2f %s %s" % [int(own), volume, ",".join(silent), TranslationServer.get_locale().left(2)]
	if text == _sound:
		return
	_sound = text
	for c in _clients:
		if c["sound"] != "":
			_say(c, text)


## Nothing may keep sounding when the connection is lost.
func _gone() -> void:
	_session = {}
	_release()
	if connected != "":
		connected = ""
		device.emit("")


func _release() -> void:
	for k: Array in _held.keys():
		_emit(0x80 | k[0], k[1], 0)
	for k: Array in _pedals:
		if k[1] in [64, 66, 67] and _pedals[k] > 0:
			message.emit(0xB0 | k[0], k[1], 0)
	_pedals.clear()


# ---------------------------------------------------------------- RTP-MIDI
# RFC 6295 and Apple's session protocol. KeySight waits to be invited.

func _rtp() -> void:
	while _control.is_bound() and _control.get_available_packet_count() > 0:
		var p := _control.get_packet()
		_session_command(_control, p, _control.get_packet_ip(), _control.get_packet_port())
	while _data.is_bound() and _data.get_available_packet_count() > 0:
		var p := _data.get_packet()
		if p.size() > 1 and p[0] == 0xFF and p[1] == 0xFF:
			_session_command(_data, p, _data.get_packet_ip(), _data.get_packet_port())
		elif not _session.is_empty() and p.size() > 12 and _data.get_packet_ip() == _session["host"] and _u32(p, 8) == _session["ssrc"]:
			_session["heard"] = Time.get_ticks_msec()
			read_packet(p, _session)
	if not _session.is_empty():
		var now := Time.get_ticks_msec()
		if now - _session["heard"] > 60000:
			_session = {}
			_choose_name()
		elif _session["seq"] >= 0 and now - _session["told"] > 1000 and _session["seq"] != _session["told_seq"]:
			_session["told"] = now           # what has arrived, so the sender can forget it
			_session["told_seq"] = _session["seq"]
			_send(_control, PackedByteArray([0xFF, 0xFF, 0x52, 0x53]) + _b32(_ssrc) + PackedByteArray([_session["seq"] >> 8, _session["seq"] & 0xFF, 0, 0]), _session["host"], _session["port"])


static func _u32(b: PackedByteArray, i: int) -> int:
	return b[i] << 24 | b[i + 1] << 16 | b[i + 2] << 8 | b[i + 3]


static func _b32(v: int) -> PackedByteArray:
	return PackedByteArray([v >> 24 & 0xFF, v >> 16 & 0xFF, v >> 8 & 0xFF, v & 0xFF])


func _command(what: String, token: int, name := "") -> PackedByteArray:
	var b := PackedByteArray([0xFF, 0xFF]) + what.to_ascii_buffer() + _b32(2) + _b32(token) + _b32(_ssrc)
	if name != "":
		b += name.to_utf8_buffer() + PackedByteArray([0])
	return b


static func _send(from: PacketPeerUDP, b: PackedByteArray, host: String, port: int) -> void:
	from.set_dest_address(host, port)
	from.put_packet(b)


func _session_command(on_port: PacketPeerUDP, p: PackedByteArray, host: String, port: int) -> void:
	if p.size() < 8 or p[0] != 0xFF or p[1] != 0xFF:
		return
	match p.slice(2, 4).get_string_from_ascii():
		"IN":
			if p.size() < 16 or _u32(p, 4) != 2:
				return
			var ssrc := _u32(p, 12)
			if not _session.is_empty() and _session["ssrc"] != ssrc and Time.get_ticks_msec() - _session["heard"] < 15000 and _session["open"]:
				_send(on_port, _command("NO", _u32(p, 8)), host, port)   # one at a time
				return
			if on_port == _control:
				var name := p.slice(16)
				var zero := name.find(0)
				var text := (name.slice(0, zero) if zero >= 0 else name).get_string_from_utf8().strip_edges().left(60)
				_session = {"host": host, "port": port, "token": _u32(p, 8), "ssrc": ssrc, "name": text if text != "" else "RTP-MIDI",
					"open": false, "heard": Time.get_ticks_msec(), "seq": -1, "told": 0, "told_seq": -1}
			elif _session.is_empty() or _session["ssrc"] != ssrc:
				return
			else:
				_session["open"] = true
				_session["heard"] = Time.get_ticks_msec()
				_choose_name()
			_send(on_port, _command("OK", _u32(p, 8), "KeySight"), host, port)
		"CK":
			if p.size() < 36 or _session.is_empty() or _u32(p, 4) != _session["ssrc"]:
				return
			_session["heard"] = Time.get_ticks_msec()
			if p[8] == 0:                    # their time, ours; then they know how long it takes
				var t := Time.get_ticks_usec() / 100
				_send(on_port, PackedByteArray([0xFF, 0xFF, 0x43, 0x4B]) + _b32(_ssrc) + PackedByteArray([1, 0, 0, 0]) + p.slice(12, 20)
					+ _b32(t >> 32) + _b32(t & 0xFFFFFFFF) + _b32(0) + _b32(0), host, port)
			elif p[8] == 2:
				delay_ms = (_u32(p, 32) - _u32(p, 16)) / 20.0
		"BY":
			if p.size() >= 16 and not _session.is_empty() and _u32(p, 12) == _session["ssrc"]:
				_session = {}
				_choose_name()


## The notes in a packet, and what the journal says about packets that were lost.
func read_packet(p: PackedByteArray, session: Dictionary) -> void:
	if p.size() < 13 or p[0] >> 6 != 2:
		return
	var i := 12 + 4 * (p[0] & 0x0F)
	var seq := p[2] << 8 | p[3]
	var last: int = session["seq"]
	var ahead := (seq - last) & 0xFFFF
	if last >= 0 and (ahead == 0 or ahead > 0x8000):
		return                               # twice, or older than what we had
	session["seq"] = seq
	if i >= p.size():
		return
	var flags := p[i]
	var size := flags & 0x0F
	i += 1
	if flags & 0x80:
		if i >= p.size():
			return
		size = size << 8 | p[i]
		i += 1
	var end := i + size
	if end > p.size():
		return
	if flags & 0x40 and last >= 0 and ahead > 1:
		_journal(p, end)
	var first := true
	var status := 0
	while i < end:
		if not first or flags & 0x20:        # time since the one before
			for k in 4:
				i += 1
				if i >= end or not p[i - 1] & 0x80:
					break
		first = false
		if i >= end:
			break
		if p[i] & 0x80:
			status = p[i]
			i += 1
			if status == 0xF0 or status == 0xF7:   # system exclusive: skip
				while i < end and not p[i] & 0x80:
					i += 1
				i += 1
				status = 0
				continue
			if status >= 0xF0:
				i += {0xF1: 1, 0xF2: 2, 0xF3: 1}.get(status, 0)
				if status < 0xF8:
					status = 0
				continue
		if status == 0:
			break
		var need := 1 if status & 0xF0 in [0xC0, 0xD0] else 2
		if i + need > end:
			break
		_emit(status, p[i], p[i + 1] if need == 2 else 0)
		i += need


## Recovery journal: brings notes and controllers to where they are for the sender.
func _journal(p: PackedByteArray, i: int) -> void:
	if i + 3 > p.size():
		return
	var head := p[i]
	i += 3
	if head & 0x40:                          # system part
		if i + 2 > p.size():
			return
		i += (p[i] & 0x03) << 8 | p[i + 1]
	if not head & 0x20:
		return
	for n in (head & 0x0F) + 1:
		if i + 3 > p.size():
			return
		var ch := p[i] >> 3 & 0x0F
		var next := i + ((p[i] & 0x03) << 8 | p[i + 1])
		var toc := p[i + 2]
		var at := i + 3
		if next > p.size() or next < at:
			return
		if toc & 0x80:                       # P: program
			at += 3
		if toc & 0x40 and at < next:         # C: controllers
			for k in (p[at] & 0x7F) + 1:
				var c := at + 1 + 2 * k
				if c + 1 < next and not p[c + 1] & 0x80:
					var nr := p[c] & 0x7F
					if _pedals.get([ch, nr], 0) != p[c + 1]:
						_emit(0xB0 | ch, nr, p[c + 1])
			at += 1 + 2 * ((p[at] & 0x7F) + 1)
		if toc & 0x20 and at + 1 < next:     # M: parameters
			at += (p[at] & 0x03) << 8 | p[at + 1]
		if toc & 0x10:                       # W: pitch wheel
			at += 2
		if toc & 0x08 and at + 1 < next:     # N: notes
			var count := p[at] & 0x7F
			var low := p[at + 1] >> 4
			var high := p[at + 1] & 0x0F
			if count == 127 and low == 15 and high == 0:
				count = 128
			at += 2
			var logs := at
			at += 2 * count
			for o in range(low, high + 1):   # released
				if at + o - low < next:
					for bit in 8:
						if p[at + o - low] & (0x80 >> bit) and _held.has([ch, o * 8 + bit]):
							_emit(0x80 | ch, o * 8 + bit, 0)
			for k in count:                  # pressed and still down
				var c := logs + 2 * k
				if c + 1 < next and p[c + 1] & 0x80 and p[c + 1] & 0x7F and not _held.has([ch, p[c] & 0x7F]):
					_emit(0x90 | ch, p[c] & 0x7F, p[c + 1] & 0x7F)
		i = next
