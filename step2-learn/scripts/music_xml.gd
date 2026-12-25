class_name MusicXml
extends RefCounted
## Reads sheet music as MusicXML (.musicxml, .xml, or .mxl, which is the same in a zip) into a
## MidiSong: notes per hand, ties, repeats with their endings, tempo, key and time signature.
## Left out: grace notes, trills, dynamics and jumps such as "da capo".

const TPQ := 480
const MAX_BYTES := 40 << 20      # unpacked; a bigger file is not a piano piece
const MAX_BARS := 6000


static func is_score(file: String) -> bool:
	return file.get_extension().to_lower() in ["mxl", "musicxml", "xml"]


## The XML in a file, or nothing.
static func read_bytes(path: String) -> PackedByteArray:
	if path.get_extension().to_lower() != "mxl":
		var f := FileAccess.open(path, FileAccess.READ)
		return f.get_buffer(f.get_length()) if f != null and f.get_length() <= MAX_BYTES else PackedByteArray()
	var sizes := zip_sizes(path)
	var zip := ZIPReader.new()
	if zip.open(path) != OK:
		return PackedByteArray()
	var name := ""
	if sizes.get("META-INF/container.xml", MAX_BYTES) < 65536:
		var m := RegEx.create_from_string("full-path\\s*=\\s*[\"']([^\"']+)").search(zip.read_file("META-INF/container.xml").get_string_from_utf8())
		if m != null:
			name = m.get_string(1)
	if not sizes.has(name):
		for f: String in sizes:
			if is_score(f) and not f.begins_with("META-INF"):
				name = f
				break
	var out := PackedByteArray()
	if sizes.get(name, MAX_BYTES + 1) <= MAX_BYTES:
		out = zip.read_file(name)
	zip.close()
	return out


## name -> unpacked size, from the directory at the end of a zip file, so nothing has to be unpacked to know it.
static func zip_sizes(path: String) -> Dictionary:
	var out := {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() < 22:
		return out
	var tail := mini(f.get_length(), 65557)
	f.seek(f.get_length() - tail)
	var b := f.get_buffer(tail)
	var at := -1
	for i in range(b.size() - 22, -1, -1):
		if b.decode_u32(i) == 0x06054b50:
			at = i
			break
	if at < 0:
		return out
	f.seek(b.decode_u32(at + 16))
	var dir := f.get_buffer(b.decode_u32(at + 12))
	var p := 0
	while p + 46 <= dir.size() and dir.decode_u32(p) == 0x02014b50:
		var n := dir.decode_u16(p + 28)
		out[dir.slice(p + 46, p + 46 + n).get_string_from_utf8()] = dir.decode_u32(p + 24)
		p += 46 + n + dir.decode_u16(p + 30) + dir.decode_u16(p + 32)
	return out


static func _text(b: PackedByteArray) -> PackedByteArray:
	if b.size() > 2 and ((b[0] == 0xFF and b[1] == 0xFE) or (b[0] == 0xFE and b[1] == 0xFF)):
		return b.get_string_from_utf16().to_utf8_buffer()
	return b


## Title and composer, without reading the notes: {title, composer, rights}.
static func info(b: PackedByteArray) -> Dictionary:
	var head := _text(b).slice(0, 60000).get_string_from_utf8()
	var find := func(pattern: String) -> String:
		var m := RegEx.create_from_string(pattern).search(head)
		return " ".join(m.get_string(1).xml_unescape().split("\n", false)).strip_edges() if m != null else ""
	var title: String = find.call("<work-title>([^<]*)<")
	if title == "":
		title = find.call("<movement-title>([^<]*)<")
	return {"title": title, "composer": find.call("<creator[^>]*type=\"composer\"[^>]*>([^<]*)<"), "rights": find.call("<rights[^>]*>([^<]*)<")}


static func read(path: String, song: MidiSong) -> void:
	var bytes := _text(read_bytes(path))
	if song.composer == "":
		song.composer = info(bytes)["composer"].left(80)
	var x := XMLParser.new()
	if bytes.is_empty() or x.open_buffer(bytes) != OK:
		song.error = "cannot read the file"
		return
	var parts := _parse(x)
	parts = parts.filter(func(p: Dictionary) -> bool: return p["count"] > 0)
	if parts.is_empty():
		song.error = "no notes found"
		return
	_build(parts, song)


## -> parts: [{bars: [...], staves, count, pitch_sum}], a bar is
## {notes: [[start, length, pitch, staff, tie_stop, tie_start]], len, tempo: [[at, bpm]], pedal, forward, backward, ending}
static func _parse(x: XMLParser) -> Array:
	var parts := []
	var part := {}
	var bar := {}
	var divisions := 1.0
	var shift := 0
	var at := 0.0
	var last_start := 0.0
	var ending := []
	var note := {}
	var step := ""
	var tag := ""
	var in_note := false
	var move := ""          # inside <backup> or <forward>
	var time := [4, 4]
	while x.read() == OK:
		var type := x.get_node_type()
		if type == XMLParser.NODE_TEXT:
			var t := x.get_node_data().strip_edges()
			if t == "":
				continue
			match tag:
				"divisions": divisions = maxf(1.0, t.to_float())
				"beats": time = [maxi(1, t.to_int()), time[1]]
				"beat-type":
					time = [time[0], maxi(1, t.to_int())]
					bar["time"] = time
				"fifths": bar["fifths"] = t.to_int()
				"mode": bar["minor"] = t == "minor"
				"chromatic": shift += t.to_int()
				"octave-change": shift += 12 * t.to_int()
				"step": step = t
				"alter": note["alter"] = roundi(t.to_float())
				"octave": note["octave"] = t.to_int()
				"staff":
					if in_note:
						note["staff"] = t.to_int()
				"duration":
					var d := t.to_float() / divisions * TPQ
					if in_note:
						note["dur"] = d
					elif move == "backup":
						at = maxf(0.0, at - d)
					elif move == "forward":
						at += d
						bar["len"] = maxf(bar["len"], at)
			continue
		if type == XMLParser.NODE_ELEMENT_END:
			tag = ""
			match x.get_node_name():
				"note":
					in_note = false
					if note.has("grace") or note.has("cue"):
						continue
					var start := last_start if note.has("chord") else at
					if step != "" and note.has("octave") and note.get("dur", 0.0) > 0.0:
						var pitch: int = 12 * (note["octave"] + 1) + {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}.get(step, 0) + note.get("alter", 0) + shift
						if pitch >= 0 and pitch < 128:
							bar["notes"].append([start, note["dur"], pitch, note.get("staff", 1), note.has("stop"), note.has("start")])
							part["count"] += 1
							part["pitch_sum"] += pitch
							part["staves"] = maxi(part["staves"], note.get("staff", 1))
					if not note.has("chord"):
						last_start = at
						at += note.get("dur", 0.0)
						bar["len"] = maxf(bar["len"], at)
				"backup", "forward": move = ""
			continue
		if type != XMLParser.NODE_ELEMENT:
			continue
		tag = x.get_node_name()
		var empty := x.is_empty()
		match tag:
			"part":
				part = {"bars": [], "staves": 1, "count": 0, "pitch_sum": 0}
				parts.append(part)
				divisions = 1.0
				shift = 0
				ending = []
			"measure":
				if part.is_empty() or part["bars"].size() >= MAX_BARS:
					break
				bar = {"notes": [], "len": 0.0, "tempo": [], "pedal": [], "ending": ending}
				part["bars"].append(bar)
				at = 0.0
			"transpose": shift = 0
			"note":
				in_note = true
				note = {}
				step = ""
			"chord", "grace", "cue":
				note[tag] = true
			"tie": note[x.get_named_attribute_value_safe("type")] = true
			"backup", "forward": move = tag
			"sound":
				var bpm := x.get_named_attribute_value_safe("tempo").to_float()
				if bpm >= 10.0 and bpm <= 500.0 and not bar.is_empty():
					bar["tempo"].append([at, bpm])
			"pedal":
				var what := x.get_named_attribute_value_safe("type")
				if what in ["start", "stop", "change"] and not bar.is_empty():
					if what != "start":
						bar["pedal"].append([at, false])
					if what != "stop":
						bar["pedal"].append([at + 1.0, true])
			"repeat":
				if x.get_named_attribute_value_safe("direction") == "forward":
					bar["forward"] = true
				else:
					bar["backward"] = maxi(2, x.get_named_attribute_value_safe("times").to_int())
			"ending":
				if x.get_named_attribute_value_safe("type") == "start":
					ending = Array(x.get_named_attribute_value_safe("number").replace(" ", ",").split(",", false)).map(func(n: String) -> int: return n.to_int())
					bar["ending"] = ending
				else:
					ending = []
					bar["ending_stop"] = true
		if empty:
			tag = ""
			if x.get_node_name() == "note":
				in_note = false
	return parts


## The bars in the order they are played.
static func _order(bars: Array) -> Array[int]:
	var out: Array[int] = []
	var from := 0
	var turn := 1
	var i := 0
	while i < bars.size() and out.size() < MAX_BARS:
		var b: Dictionary = bars[i]
		if b.has("forward") and i != from:
			from = i
			turn = 1
		if not b["ending"].is_empty() and not turn in b["ending"]:
			i += 1
			continue
		out.append(i)
		if b.has("backward") and turn < b["backward"]:
			turn += 1
			i = from
			continue
		if b.has("backward") or (b.has("ending_stop") and turn > 1):
			from = i + 1
			turn = 1
		i += 1
	return out


static func _build(parts: Array, song: MidiSong) -> void:
	# Which part is played: a piano part with two staves, or else the first two parts.
	var piano: Array = parts.filter(func(p: Dictionary) -> bool: return p["staves"] >= 2)
	var played: Array = [piano[0]] if not piano.is_empty() else parts.slice(0, 2)
	if played.size() == 2 and played[0]["pitch_sum"] * played[1]["count"] < played[1]["pitch_sum"] * played[0]["count"]:
		played.reverse()   # the higher one is the right hand
	song._division = TPQ
	song._tempo = []
	var bars: Array = parts[0]["bars"]
	var full := 4.0 * TPQ
	for b: Dictionary in bars:
		if b.has("time"):
			song.time_sig = Vector2i(b["time"][0], b["time"][1])
			full = 4.0 * TPQ * b["time"][0] / b["time"][1]
			break
	for b: Dictionary in bars:
		if b.has("fifths"):
			song.key_sig = b["fifths"]
			song.key_minor = b.get("minor", false)
			break
	var pos := 0.0
	var tied := {}
	var first := true
	for i in _order(bars):
		var length := 0.0
		for p: Dictionary in parts:
			if i < p["bars"].size():
				length = maxf(length, p["bars"][i]["len"])
		if bars[i].has("time"):
			full = 4.0 * TPQ * bars[i]["time"][0] / bars[i]["time"][1]
		if length <= 0.0:
			length = full
		if first and length < full - 1.0:
			pos = full - length   # an upbeat: the first whole bar begins on a bar line
		first = false
		for p: Dictionary in parts:
			if i < p["bars"].size():
				for t: Array in p["bars"][i]["tempo"]:
					song._tempo.append([roundi(pos + t[0]), roundi(60000000.0 / t[1])])
		for h in played.size():
			if i >= played[h]["bars"].size():
				continue
			for t: Array in played[h]["bars"][i]["pedal"]:
				song.pedal.append([roundi(pos + t[0]), t[1]])
			for n: Array in played[h]["bars"][i]["notes"]:
				var hand := 1 if (n[3] == 1 if played.size() == 1 else h == 0) else 0
				var key: int = n[2] + 128 * hand
				var from := roundi(pos + n[0])
				var to := roundi(pos + n[0] + n[1])
				if n[4] and tied.has(key) and absi(tied[key]["end_tick"] - from) <= 2:
					tied[key]["end_tick"] = to
				else:
					var d := {"pitch": n[2], "start_tick": from, "end_tick": to, "vel": 84 if hand == 1 else 66, "track": 1 - hand, "channel": 0, "hand": hand}
					song.notes.append(d)
					tied[key] = d
				if not n[5]:
					tied.erase(key)
		pos += length
	song._tempo.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	if song._tempo.is_empty():
		song._tempo.append([0, 600000])
	song._tempo[0][0] = 0
	song.last_tick = roundi(pos)
	song.track_count = 2
	song.hand_rule = "per staff" if played.size() == 1 else "per part"
	if played.size() == 1 and played[0]["staves"] < 2:   # one staff only: like a MIDI file with one track
		for n in song.notes:
			n["hand"] = 0 if n["pitch"] < 60 else 1
		song.hand_rule = "split at middle C"
	_once(song)
	for p: Array in song.pedal:
		p[0] = song.ticks_to_seconds(p[0])
	for n in song.notes:
		n["start"] = song.ticks_to_seconds(n["start_tick"])
		n["end"] = maxf(song.ticks_to_seconds(n["end_tick"]), n["start"] + 0.05)
		song.duration = maxf(song.duration, n["end"])
	song.notes.sort_custom(func(a: Dictionary, c: Dictionary) -> bool:
		return a["start_tick"] < c["start_tick"] if a["start_tick"] != c["start_tick"] else a["pitch"] < c["pitch"])


## Two voices on the same key: struck together it is one note, otherwise the first ends when the key is struck again.
static func _once(song: MidiSong) -> void:
	song.notes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["start_tick"] < b["start_tick"] if a["start_tick"] != b["start_tick"] else a["hand"] > b["hand"])
	var last := {}
	var out: Array[Dictionary] = []
	for n in song.notes:
		var prev: Dictionary = last.get(n["pitch"], {})
		if not prev.is_empty() and n["start_tick"] - prev["start_tick"] < TPQ / 32:
			prev["end_tick"] = maxi(prev["end_tick"], n["end_tick"])
			continue
		if not prev.is_empty() and prev["end_tick"] > n["start_tick"]:
			prev["end_tick"] = n["start_tick"]
		last[n["pitch"]] = n
		out.append(n)
	song.notes = out
