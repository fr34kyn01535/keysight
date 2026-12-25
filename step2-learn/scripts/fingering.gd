class_name Fingering
extends RefCounted
## Suggests a finger (1 = thumb .. 5 = little finger) for every note.
##
## MIDI files don't contain fingerings, so the easiest one is searched with
## the ergonomic model of Parncutt, Sloboda, Clarke, Raekallio and Desain
## (Music Perception 14(4), 1997): spans per finger pair, rules for the effort,
## and the cheapest path through all notes. Rules 6 to 8 (avoid the fourth and
## fifth finger) are left out: without them the result is closer to the usual
## fingerings of scales. The model is for melodies; chords, rests and jumps are
## our own simple additions. It is a suggestion: teachers
## and editions may choose differently.

## Span in semitones per finger pair of the right hand:
## [MinPrac, MinComf, MinRel, MaxRel, MaxComf, MaxPrac]
const SPANS := {
	12: [-5, -3, 1, 5, 8, 10], 13: [-4, -2, 3, 7, 10, 12], 14: [-3, -1, 5, 9, 12, 14], 15: [-1, 1, 7, 10, 13, 15],
	23: [1, 1, 1, 2, 3, 5], 24: [1, 1, 3, 4, 5, 7], 25: [2, 2, 5, 6, 8, 10],
	34: [1, 1, 1, 2, 2, 4], 35: [1, 1, 3, 4, 5, 7], 45: [1, 1, 1, 2, 3, 5]}
const IMPRACTICAL := 10.0
const MAX_PAIR := 24.0
const CHORD_WINDOW := 0.040   # s: like PracticeSession
const REST := 0.45            # s without a sounding note: the hand can move freely

const HOP := 20.0             # the same finger on another key: the line is interrupted
static var _combos := {}      # size of the chord -> all ascending finger combinations


## Finger per note, in the order of `notes` ({pitch, start, end, hand}). 0 = none (more than five notes in a chord).
static func compute(notes: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(notes.size())
	for hand in 2:
		for e: Dictionary in _solve(_groups(notes, hand)):
			for i in e["idx"].size():
				out[e["idx"][i]] = e["fingers"][i]
	return out


## Notes that start together, seen from the thumb: for the left hand the
## keyboard is mirrored, so the rules only exist for the right hand.
static func _groups(notes: Array, hand: int) -> Array:
	var groups := []
	for i in notes.size():
		var n: Dictionary = notes[i]
		if n["hand"] != hand:
			continue
		if groups.is_empty() or n["start"] - groups[-1]["start"] > CHORD_WINDOW:
			groups.append({"start": n["start"], "end": n["end"], "idx": []})
		groups[-1]["idx"].append(i)
		groups[-1]["end"] = maxf(groups[-1]["end"], n["end"])
	var side := 1 if hand == 1 else -1
	for g: Dictionary in groups:
		g["idx"].sort_custom(func(a: int, b: int) -> bool: return notes[a]["pitch"] * side < notes[b]["pitch"] * side)
		g["all"] = g["idx"].size()
		if g["idx"].size() > 5:
			g["idx"] = g["idx"].slice(0, 5)
		var p := PackedInt32Array()
		var black := PackedByteArray()
		for i: int in g["idx"]:
			p.append(notes[i]["pitch"] * side)
			black.append(1 if PianoKeyboard.is_black(notes[i]["pitch"]) else 0)
		g["p"] = p
		g["black"] = black
	return groups


static func _combinations(size: int) -> Array:
	if not _combos.has(size):
		var all := []
		for mask in range(1, 32):
			var c := PackedInt32Array()
			for f in 5:
				if mask & (1 << f):
					c.append(f + 1)
			if c.size() == size:
				all.append(c)
		_combos[size] = all
	return _combos[size]


## Cheapest path. A state is the fingering of a group together with that of
## the group before it, because some rules look at three notes in a row.
static func _solve(groups: Array) -> Array:
	if groups.is_empty():
		return []
	var back := []          # per group: {state: previous state}
	var costs := {}         # state [previous combination, this combination] as a number -> cost
	for c in _combinations(groups[0]["p"].size()).size():
		costs[c] = _chord_cost(groups[0], _combinations(groups[0]["p"].size())[c])
	back.append({})
	for gi in range(1, groups.size()):
		var a: Dictionary = groups[gi - 1]
		var b: Dictionary = groups[gi]
		var ca := _combinations(a["p"].size())
		var cb := _combinations(b["p"].size())
		var o: Dictionary = groups[gi - 2] if gi > 1 else {}
		var co := _combinations(o["p"].size()) if gi > 1 else []
		var free: float = 0.25 if b["start"] - a["end"] > REST else 1.0
		var melody: bool = gi > 1 and a["p"].size() == 1 and b["p"].size() == 1 and o["p"].size() == 1 \
			and free == 1.0 and a["start"] - o["end"] <= REST
		var step := []
		for i in ca.size():
			for j in cb.size():
				step.append(_step_cost(a, ca[i], b, cb[j]) * free)
		var own := []
		for j in cb.size():
			own.append(_chord_cost(b, cb[j]))
		var next := {}
		var from := {}
		for state: int in costs:
			var h := state / 32
			var i := state % 32
			for j in cb.size():
				var cost: float = costs[state] + step[i * cb.size() + j] + own[j]
				if melody:
					cost += _triple_cost(o["p"][0], a["p"][0], b["p"][0], co[h][0], ca[i][0], cb[j][0])
				var key := i * 32 + j
				if not next.has(key) or cost < next[key]:
					next[key] = cost
					from[key] = state
		costs = next
		back.append(from)
	var best: int = costs.keys()[0]
	for state: int in costs:
		if costs[state] < costs[best]:
			best = state
	for gi in range(groups.size() - 1, -1, -1):
		groups[gi]["fingers"] = _combinations(groups[gi]["p"].size())[best % 32]
		if gi > 0:
			best = back[gi][best]
	return groups


## Rules 1-3: how far the hand is stretched or squeezed. `span` = interval
## from the lower to the higher finger.
static func _span_cost(low: int, high: int, span: int) -> float:
	var s: Array = SPANS[low * 10 + high]
	var w := 1.0 if low == 1 else 2.0
	var cost := 2.0 * (maxi(0, span - s[4]) + maxi(0, s[1] - span)) + w * (maxi(0, s[2] - span) + maxi(0, span - s[3]))
	if span < s[0] or span > s[5]:
		cost += IMPRACTICAL
	return minf(cost, MAX_PAIR)


static func _chord_cost(g: Dictionary, fingers: PackedInt32Array) -> float:
	var cost := 0.0
	var p: PackedInt32Array = g["p"]
	for i in fingers.size():
		if fingers.size() > 1 and fingers[i] == 1 and g["black"][i]:
			cost += 1.0
		if i > 0:
			cost += _span_cost(fingers[i - 1], fingers[i], p[i] - p[i - 1])
	if fingers.size() > 2:
		cost += _span_cost(fingers[0], fingers[-1], p[-1] - p[0])
	return cost


static func _step_cost(a: Dictionary, fa: PackedInt32Array, b: Dictionary, fb: PackedInt32Array) -> float:
	if fa.size() == 1 and fb.size() == 1:
		return _note_cost(a["p"][0], a["black"][0], fa[0], b["p"][0], b["black"][0], fb[0])
	# Chords: how much the hand has to change, on average over the finger pairs.
	var cost := 0.0
	for i in fa.size():
		for j in fb.size():
			var d: int = b["p"][j] - a["p"][i]
			if fa[i] == fb[j]:
				cost += minf(absf(d) * 1.0, 12.0)
			elif fa[i] < fb[j]:
				cost += _span_cost(fa[i], fb[j], d)
			else:
				cost += _span_cost(fb[j], fa[i], -d)
	return cost / (fa.size() * fb.size())


static func _note_cost(p1: int, black1: int, f1: int, p2: int, black2: int, f2: int) -> float:
	var d := p2 - p1
	if f1 == f2:
		return 0.0 if d == 0 else HOP + minf(absf(d), 12.0)   # not legato: the hand hops
	var cost := _span_cost(f1, f2, d) if f1 < f2 else _span_cost(f2, f1, -d)
	if (f1 == 3 and f2 == 4 and black2 and not black1) or (f1 == 4 and f2 == 3 and black1 and not black2):
		cost += 1.0                                                # 9
	if f1 == 1 and black1:
		cost += 1.0 + (2.0 if not black2 else 0.0)                 # 10
	if f2 == 1 and black2:
		cost += 2.0 if not black1 else 0.0
	if (f1 == 5 and black1 and not black2) or (f2 == 5 and black2 and not black1):
		cost += 2.0                                                # 11
	if (f1 == 1 and d < 0) or (f2 == 1 and d > 0):                     # 12: thumb under, or a finger over it
		if black1 == black2:
			cost += 1.0
		elif (f2 == 1 and black2) or (f1 == 1 and black1):
			cost += 3.0
	return cost


## Rules 4 and 5: three notes in a row.
static func _triple_cost(p1: int, p2: int, p3: int, f1: int, f2: int, f3: int) -> float:
	var cost := 0.0
	if f1 != f3:
		var low := mini(f1, f3)
		var high := maxi(f1, f3)
		var span := p3 - p1 if f1 < f3 else p1 - p3
		var s: Array = SPANS[low * 10 + high]
		var over := maxi(span - s[4], s[1] - span)
		if over > 0:
			var full: bool = f2 == 1 and (p2 - p1) * (p3 - p2) > 0 and (span > s[5] or span < s[0])
			cost += (2.0 if full else 1.0) + over
	elif p1 != p3:
		cost += 1.0 + mini(absi(p3 - p1), 12)                      # same finger on another key: the hand moved
	return cost
