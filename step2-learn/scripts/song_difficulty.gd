class_name SongDifficulty
## How hard a song is to play, 1 (first lessons) to 10 (concert pieces), worked out from its notes.
##
## For each hand: how fast it has to play, how much at once, how far it has to jump; and whether
## the two hands have to do different things. The hardest passages count, not the average.
## It says nothing about how hard it is to play a song well.

const NAMES := ["Very easy", "Easy", "Medium", "Hard", "Very hard"]
const WINDOW := 2.0        # s that count as a passage


static func name_of(rating: int) -> String:
	return NAMES[clampi((rating - 1) / 2, 0, 4)] if rating > 0 else ""


static func color_of(rating: int) -> Color:
	return Color("3ddc97").lerp(Color("ffc145"), clampf((rating - 1) / 4.0, 0.0, 1.0)) if rating <= 5 \
		else Color("ffc145").lerp(Color("ff5a5a"), (rating - 5) / 5.0)


static func rate(notes: Array) -> int:
	return clampi(roundi(score(notes)), 1, 10) if not notes.is_empty() else 0


static func score(notes: Array) -> float:
	var f := features(notes)
	return f["speed"] + f["chords"] + f["jumps"] + f["hands"] + f["keys"] + f["length"] - 0.2


## What it consists of; everything is already weighted.
static func features(notes: Array) -> Dictionary:
	var strokes := [[], []]       # per hand: [start, lowest, highest, notes]
	var black := 0
	for n: Dictionary in notes:
		var s: Array = strokes[clampi(n["hand"], 0, 1)]
		if n["pitch"] % 12 in [1, 3, 6, 8, 10]:
			black += 1
		if not s.is_empty() and n["start"] - s[-1][0] < 0.035:
			s[-1][1] = mini(s[-1][1], n["pitch"])
			s[-1][2] = maxi(s[-1][2], n["pitch"])
			s[-1][3] += 1
		else:
			s.append([n["start"], n["pitch"], n["pitch"], 1])
	var speed := 0.0
	var chords := 0.0
	var jumps := 0.0
	for s: Array in strokes:
		if s.size() < 4:
			continue
		var fast := []
		var many := []
		var far := []
		var from := 0
		for i in s.size():
			while s[i][0] - s[from][0] > WINDOW:
				from += 1
			fast.append((i - from) / WINDOW)
			many.append((s[i][3] - 1) * 0.5 + maxf(0.0, s[i][2] - s[i][1] - 7.0) * 0.12)
			if i > 0:
				var way: float = absf((s[i][1] + s[i][2]) - (s[i - 1][1] + s[i - 1][2])) / 2.0
				far.append(maxf(0.0, way - 5.0) / clampf(s[i][0] - s[i - 1][0], 0.08, 1.5))
		speed = maxf(speed, _high(fast, 0.85)) + minf(speed, _high(fast, 0.85)) * 0.15
		chords = maxf(chords, _high(many, 0.8))
		jumps = maxf(jumps, _high(far, 0.88))
	# Moments when only one of two busy hands plays: they do different things.
	var apart := 0
	var all := 0
	if strokes[0].size() > 3 and strokes[1].size() > 3:
		var k := 0
		for a: Array in strokes[0]:
			while k < strokes[1].size() - 1 and strokes[1][k][0] < a[0] - 0.035:
				k += 1
			all += 1
			if absf(strokes[1][k][0] - a[0]) > 0.035:
				apart += 1
	var together := minf(strokes[0].size(), strokes[1].size()) / maxf(1.0, maxf(strokes[0].size(), strokes[1].size()))
	return {
		"speed": 5.0 * pow(speed / 10.0, 0.9),
		"chords": minf(chords, 2.5) * 0.7,
		"jumps": minf(jumps / 40.0, 1.0) * 1.8,
		"hands": together * (0.6 + 0.8 * apart / maxf(1.0, all)),
		"keys": minf(float(black) / notes.size(), 0.5) * 1.6,
		"length": minf(notes.size() / 3000.0, 1.0) * 1.0,
	}


static func _high(a: Array, part: float) -> float:
	if a.is_empty():
		return 0.0
	a.sort()
	return a[mini(int(a.size() * part), a.size() - 1)]
