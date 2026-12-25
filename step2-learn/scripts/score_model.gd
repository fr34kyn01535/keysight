class_name ScoreModel
extends RefCounted
## Converts the notes of a MIDI file to simple notation: bars,
## staves (right hand = treble clef, left hand = bass clef),
## note values on a 16th grid (32nds and triplets where the notes need them), key signature and accidentals.
## Read-only; changes nothing in the song or the lesson.
##
## Approximation: MIDI has no real notation. Notes are quantised to
## sixteenths, notes across the bar line are cut off (no ties),
## and rests are filled in simply.

const STD_VALUES := [16, 12, 8, 6, 4, 3, 2, 1.5, 1, 0.5]   # in sixteenths (12/6/3/1.5 = dotted)
const FINE := 12              # positions are counted in twelfths of a sixteenth

# Krumhansl-Kessler key profiles.
const MAJOR := [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
const MINOR := [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
# Tonic (pitch class) of a major key -> number of sharps (+) or flats (-).
const PC_TO_FIFTHS := {0: 0, 7: 1, 2: 2, 9: 3, 4: 4, 11: 5, 6: 6, 1: -5, 8: -4, 3: -3, 10: -2, 5: -1}
const SHARP_ORDER := [3, 0, 4, 1, 5, 2, 6]   # F C G D A E B (letters 0=C..6=B)
const FLAT_ORDER := [6, 2, 5, 1, 4, 0, 3]    # B E A D G C F
const LETTER_PC := [0, 2, 4, 5, 7, 9, 11]

var tpq := 480
var grid := 120               # ticks per sixteenth
var num := 4
var den := 4
var bar_len := 16             # sixteenths per bar
var fifths := 0
var minor := false
var key_from_file := false
var bars: Array = []          # [{staves: [treble_events, bass_events]}]
var bars_per_page := 4


func build(song: MidiSong, notes: Array) -> void:
	bars.clear()
	if song == null or notes.is_empty():
		return
	tpq = maxi(song.ticks_per_quarter(), 1)
	grid = maxi(tpq / 4, 1)
	num = maxi(song.time_sig.x, 1)
	den = maxi(song.time_sig.y, 1)
	bar_len = maxi(int(num * 16 / den), 1)
	if song.key_sig != -99:
		fifths = clampi(song.key_sig, -7, 7)
		minor = song.key_minor
		key_from_file = true
	else:
		var k := estimate_key(notes)
		fifths = k[0]
		minor = k[1]
		key_from_file = false
	_layout(notes)


## Estimates the key with Krumhansl profiles. Returns [fifths, minor].
static func estimate_key(notes: Array) -> Array:
	var hist := []
	hist.resize(12)
	hist.fill(0.0)
	for n in notes:
		hist[int(n["pitch"]) % 12] += maxf(0.05, float(n["end"]) - float(n["start"]))
	var best := -INF
	var best_key := [0, false]
	for tonic in 12:
		for m in [false, true]:
			var prof: Array = MINOR if m else MAJOR
			var r := _corr(hist, prof, tonic)
			if r > best:
				best = r
				var major_pc := (tonic + 3) % 12 if m else tonic
				best_key = [PC_TO_FIFTHS[major_pc], m]
	return best_key


static func _corr(hist: Array, prof: Array, tonic: int) -> float:
	var mh := 0.0
	var mp := 0.0
	for i in 12:
		mh += hist[i]
		mp += prof[i]
	mh /= 12.0
	mp /= 12.0
	var num_ := 0.0
	var dh := 0.0
	var dp := 0.0
	for i in 12:
		var h: float = hist[(i + tonic) % 12] - mh
		var p: float = prof[i] - mp
		num_ += h * p
		dh += h * h
		dp += p * p
	if dh <= 0.0 or dp <= 0.0:
		return -1.0
	return num_ / sqrt(dh * dp)


## Accidental of a letter in the key: -1 flat, 0, +1 sharp.
static func key_alter(letter: int, key_fifths: int) -> int:
	if key_fifths > 0 and SHARP_ORDER.find(letter) < key_fifths:
		return 1
	if key_fifths < 0 and FLAT_ORDER.find(letter) < -key_fifths:
		return -1
	return 0


## Spelling of a pitch: {letter, alter, step} with step = octave*7+letter.
static func spell(pitch: int, key_fifths: int) -> Dictionary:
	var pc := pitch % 12
	var letter := LETTER_PC.find(pc)
	var alter := 0
	if letter < 0:
		# Without a key signature B flat is far more common than A sharp.
		if key_fifths > 0 or (key_fifths == 0 and pc != 10):
			letter = LETTER_PC.find(pc - 1)
			alter = 1
		else:
			letter = LETTER_PC.find((pc + 1) % 12)
			alter = -1
	var octave := floori((pitch - alter) / 12.0) - 1
	return {"letter": letter, "alter": alter, "step": octave * 7 + letter}


## Staff position: 0 = bottom line, every step = half a space.
static func staff_pos(step: int, treble: bool) -> int:
	return step - (30 if treble else 18)   # E4 and G2 on the bottom line


## Reduces a duration (sixteenths) to the largest standard value that fits.
static func note_value(dur16: float) -> float:
	for v in STD_VALUES:
		if v <= dur16 + 0.01:
			return v
	return 0.5


## Step of the grid (in twelfths of a sixteenth) for every eighth of one staff:
## sixteenths, unless all its notes fit clearly better on 32nds or triplets.
func _steps(notes: Array, hand: int) -> Dictionary:
	var at := {}
	for n: Dictionary in notes:
		if n.has("start_tick") and n["hand"] == hand:
			var p := float(n["start_tick"]) / grid
			var w := floori((p + 0.1) / 2.0)
			if not at.has(w):
				at[w] = []
			at[w].append(p - w * 2)
	var out := {}
	for w: int in at:
		out[w] = FINE
		for step: int in [FINE, FINE / 2, FINE * 2 / 3]:
			if at[w].all(func(p: float) -> bool: return absf(p - snappedf(p, step / float(FINE))) < 0.08):
				out[w] = step
				break
	return out


func _layout(notes: Array) -> void:
	var max_bar := 0
	var per_staff := [{}, {}]   # staff -> {start in twelfths of a sixteenth: [note_idx...]}
	var steps := [_steps(notes, 1), _steps(notes, 0)]
	for i in notes.size():
		var n: Dictionary = notes[i]
		if not n.has("start_tick"):
			continue
		var st := 0 if n["hand"] == 1 else 1
		var p16 := float(n["start_tick"]) / grid
		var step: int = steps[st][floori((p16 + 0.1) / 2.0)]
		var s16 := roundi(p16 * FINE / step) * step
		# MIDI notes are often played slightly shorter than written (legato gap):
		# round up by a small margin.
		var len16 := (float(n["end_tick"]) - float(n["start_tick"])) / grid
		var len_fine := maxi(1, roundi(len16 + 0.35)) * FINE
		if step != FINE:
			len_fine = maxi(1, roundi(len16 * FINE / step + 0.2)) * step
		if not per_staff[st].has(s16):
			per_staff[st][s16] = []
		per_staff[st][s16].append([i, len_fine])
		max_bar = maxi(max_bar, int(s16 / (bar_len * FINE)))
	for b in max_bar + 1:
		bars.append({"staves": [[], []]})
	var max_events := 0
	var min_dur := 16.0
	for st in 2:
		var starts: Array = per_staff[st].keys()
		starts.sort()
		for k in starts.size():
			var s16: int = starts[k]
			var bi := int(s16 / (bar_len * FINE))
			var pos := s16 - bi * bar_len * FINE
			var group: Array = per_staff[st][s16]
			var dur := 9999
			for g in group:
				dur = mini(dur, g[1])
			if k + 1 < starts.size():
				dur = mini(dur, starts[k + 1] - s16)
			dur = clampi(dur, 1, bar_len * FINE - pos)
			# Two thirds of a sixteenth is written as a sixteenth under a "3".
			# (A note just before the eighth can be rounded into one that has no notes of its own.)
			var triplet: bool = steps[st].get(floori((float(s16) / FINE + 0.1) / 2.0), FINE) == FINE * 2 / 3
			var value := note_value(dur / float(FINE) * (1.5 if triplet else 1.0))
			var heads: Array = []
			for g in group:
				var p: int = notes[g[0]]["pitch"]
				var sp := spell(p, fifths)
				heads.append({"pitch": p, "note": g[0], "letter": sp["letter"], "alter": sp["alter"],
					"pos": staff_pos(sp["step"], st == 0), "acc": null})
			heads.sort_custom(func(a, c): return a["pos"] < c["pos"])
			bars[bi]["staves"][st].append({"pos": pos / float(FINE), "dur": value, "len": dur / float(FINE) if triplet else value,
				"rest": false, "heads": heads, "three": triplet and pos % (FINE * 2) == FINE * 2 / 3})
			min_dur = minf(min_dur, value)
	# Accidentals per bar and filling in rests.
	for bar in bars:
		for st in 2:
			var evs: Array = bar["staves"][st]
			evs.sort_custom(func(a, c): return a["pos"] < c["pos"])
			_accidentals(evs)
			bar["staves"][st] = _fill_rests(evs)
			max_events = maxi(max_events, evs.size())
	# Bars per page by density: sixteenths need more room.
	var px_per16 := 22.0 if min_dur >= 4 else (28.0 if min_dur >= 2 else (40.0 if min_dur >= 1 else 56.0))
	bars_per_page = clampi(floori(1560.0 / (bar_len * px_per16 + 70.0)), 1, 4)


func _accidentals(evs: Array) -> void:
	var current := {}   # (step) -> alter in this bar
	for e in evs:
		for h in e["heads"]:
			var step: int = h["pos"]
			var key_alt := key_alter(h["letter"], fifths)
			var cur: int = current.get(step, key_alt)
			if h["alter"] != cur:
				h["acc"] = h["alter"]
				current[step] = h["alter"]


func _fill_rests(evs: Array) -> Array:
	var out: Array = []
	if evs.is_empty():
		out.append({"pos": 0, "dur": bar_len, "rest": true, "whole_bar": true, "heads": []})
		return out
	var cursor := 0.0
	for e in evs:
		if e["pos"] > cursor + 0.4:
			out.append_array(_rests(cursor, e["pos"] - cursor))
		out.append(e)
		cursor = maxf(cursor, e["pos"] + e["len"])
	if cursor < bar_len - 0.4:
		out.append_array(_rests(cursor, bar_len - cursor))
	return out


## Rests per beat (simple): fill up to the next beat, then whole beats.
func _rests(pos: float, length: float) -> Array:
	var out: Array = []
	var beat := maxi(int(16 / den), 1)
	while length > 0.4:
		var v := 0.5
		for cand in [16, 8, 4, 2, 1]:
			if cand <= length and is_zero_approx(fmod(pos, cand)) and (cand <= beat or is_zero_approx(fmod(pos, beat))):
				v = cand
				break
		v = minf(v, bar_len)
		out.append({"pos": pos, "dur": v, "rest": true, "heads": []})
		pos += v
		length -= v
	return out


func page_count() -> int:
	return maxi(1, ceili(float(bars.size()) / bars_per_page))


## Position in sixteenths for a tick.
func pos16(tick: float) -> float:
	return tick / grid
