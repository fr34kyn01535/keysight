class_name SongVariant
extends RefCounted
## Makes a song easier, shorter or longer. Works on the notes that were read
## from the file; the file itself is not touched.

enum { EASY, MEDIUM, FULL }          # level
enum { SHORT, NORMAL, LONG }         # length


## `hand`: the hand that is practised (0 left, otherwise the melody hand counts).
static func apply(s: MidiSong, level: int, length: int, hand := -1) -> void:
	if s.notes.is_empty():
		return
	if level != FULL:
		_simplify(s, level, hand)
	var mark := "Short" if length == SHORT else "Normal"
	if not s.ends.is_empty():
		# A long song that says itself where to stop; "long" is all of it.
		if length != LONG and s.ends.has(mark):
			_cut(s, s.ends[mark])
	elif length == SHORT:
		_shorten(s)
	elif length == LONG:
		_repeat(s)


## Easy: one hand, one note at a time (the melody). Medium: melody plus the
## lowest note of the left hand, at most one per beat.
static func _simplify(s: MidiSong, level: int, hand: int) -> void:
	var hands := {0: [], 1: []}
	for n in s.notes:
		hands[n["hand"]].append(n)
	var melody: int = 0 if hand == 0 or hands[1].is_empty() else 1
	if hands[melody].is_empty():
		melody = 1 - melody
	var kept: Array[Dictionary] = []
	for h in 2:
		if level == EASY and h != melody:
			continue
		var last_tick := -1000000
		var i := 0
		while i < hands[h].size():
			var best: Dictionary = hands[h][i]
			var from: float = best["start"]
			while i < hands[h].size() and hands[h][i]["start"] - from <= PracticeSession.CHORD_WINDOW:
				var n: Dictionary = hands[h][i]
				if (n["pitch"] > best["pitch"]) == (h == 1) and n["pitch"] != best["pitch"]:
					best = n
				i += 1
			if h != melody and best["start_tick"] - last_tick < s.ticks_per_quarter() * 0.9:
				continue
			# A grace note and its main note: one of them is enough, the longer one.
			if not kept.is_empty() and kept[-1]["hand"] == h and best["start"] - kept[-1]["start"] <= PracticeSession.CHORD_WINDOW:
				if best["end"] - best["start"] <= kept[-1]["end"] - kept[-1]["start"]:
					continue
				kept.pop_back()
			last_tick = best["start_tick"]
			kept.append(best)
	_set_notes(s, kept)


static func _bar(s: MidiSong) -> int:
	return maxi(1, s.ticks_per_quarter() * 4 * s.time_sig.x / maxi(1, s.time_sig.y))


## The first half, in whole phrases of four bars if the song is long enough.
static func _shorten(s: MidiSong) -> void:
	var bars := ceili(float(s.last_tick) / _bar(s))
	var keep := ceili(bars / 2.0)
	if bars >= 8:
		keep = ceili(keep / 4.0) * 4
	_cut(s, keep * _bar(s))


static func _cut(s: MidiSong, cut: int) -> void:
	if cut >= s.last_tick:
		return
	var kept: Array[Dictionary] = []
	for n in s.notes:
		if n["start_tick"] < cut:
			n["end_tick"] = mini(n["end_tick"], cut)
			kept.append(n)
	if kept.is_empty():
		return
	var end := s.ticks_to_seconds(cut)
	s.pedal = s.pedal.filter(func(p: Array) -> bool: return p[0] < end)
	s.last_tick = cut
	_set_notes(s, kept)


## The song twice in a row, the second time from the next bar line.
static func _repeat(s: MidiSong) -> void:
	var shift := ceili(float(s.last_tick) / _bar(s)) * _bar(s)
	var seconds := s.ticks_to_seconds(shift)
	for p: Array in s.pedal.duplicate():
		s.pedal.append([p[0] + seconds, p[1]])
	for t: Array in s._tempo.duplicate():
		s._tempo.append([t[0] + shift, t[1]])
	var all := s.notes.duplicate()
	for n in s.notes:
		var c: Dictionary = n.duplicate()
		c["start_tick"] += shift
		c["end_tick"] += shift
		all.append(c)
	s.last_tick += shift
	_set_notes(s, all)


static func _set_notes(s: MidiSong, notes: Array[Dictionary]) -> void:
	s.duration = 0.0
	for n in notes:
		n["start"] = s.ticks_to_seconds(n["start_tick"])
		n["end"] = maxf(s.ticks_to_seconds(n["end_tick"]), n["start"] + 0.05)
		s.duration = maxf(s.duration, n["end"])
	notes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["start"] < b["start"] if not is_equal_approx(a["start"], b["start"]) else a["pitch"] < b["pitch"])
	s.notes = notes
