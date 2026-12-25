class_name SongList
extends VBoxContainer
## The list of songs in the menu: a search field, four ways to group the songs, and the
## groups, of which one at a time is open. Only the rows you can see exist, so the list
## stays quick with thousands of songs.

signal chosen(index: int)
signal grouped(by: String, group: String)

const GROUPINGS := [["genre", "Genre"], ["composer", "Composer"], ["source", "Source"], ["hard", "Difficulty"]]
const MAX_ROWS := 120
const ACCENTS := {"a": "áàâäãåā", "e": "éèêëēě", "i": "íìîïī", "o": "óòôöõøōő", "u": "úùûüūůű", "c": "çćč", "n": "ñńň", "r": "ř", "s": "šśș", "z": "žźż", "y": "ýÿ", "ss": "ß", "l": "ł", "d": "đ"}

var songs: Array = []          # [{title, composer, genre, source, dur, best, hard}]
var by := "genre"
var group := ""                # the open one; "" = none, then next / previous goes through all songs
var query := ""

var pad: TypePad
var _ui: AppUI
var _selected := -1
var _order: Array[int] = []    # what next / previous goes through
var _rows := {}                # song index -> Button
var _tabs: HBoxContainer
var _tab := {}
var _scroll: ScrollContainer
var _box: VBoxContainer


func _init(ui: AppUI) -> void:
	_ui = ui
	add_theme_constant_override("separation", 10)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	pad = TypePad.new(ui, "Search")
	add_child(pad)
	pad.changed.connect(_on_query)
	_tabs = HBoxContainer.new()
	_tabs.add_theme_constant_override("separation", 8)
	add_child(_tabs)
	for g: Array in GROUPINGS:
		var b := _button(g[1], func() -> void: set_grouping(g[0]))
		b.toggle_mode = true
		_tabs.add_child(b)
		_tab[g[0]] = b
	ui._stretch(_tabs, 50, 25)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	_box = VBoxContainer.new()
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_box.add_theme_constant_override("separation", 4)
	_scroll.add_child(_box)
	var more := _button("Search for more songs on GitHub", func() -> void: ui.action.emit("sources", null))
	add_child(more)
	more.custom_minimum_size = Vector2(0, 50)
	more.add_theme_font_size_override("font_size", 25)
	pad.opened.connect(func(on: bool) -> void:
		_tabs.visible = not on
		more.visible = not on)


func _button(text: String, pressed: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(pressed, CONNECT_DEFERRED)   # the list may be rebuilt by it
	return b


# ---------------------------------------------------------------- words

## Without capitals and accents, so "Dvořák", "dvorak" and "Fuer" / "Für" / "Fur" are the same.
static func plain(text: String) -> String:
	var out := text.to_lower()
	for letter: String in ACCENTS:
		for c: String in ACCENTS[letter]:
			out = out.replace(c, letter)
	return out.replace("ae", "a").replace("oe", "o").replace("ue", "u")


## The name songs are grouped by: "J. S. Bach (1685-1750)" and "Johann Sebastian Bach" -> "Bach".
static func surname(composer: String) -> String:
	var s := RegEx.create_from_string("[\\(\\[].*|\\d.*|,.*").sub(composer, "", true)
	var words := s.strip_edges().split(" ", false)
	while words.size() > 1 and words[-1].trim_suffix(".").to_lower() in ["jr", "sr", "ii", "iii"]:
		words.remove_at(words.size() - 1)
	return words[-1].substr(0, 1).to_upper() + words[-1].substr(1) if not words.is_empty() else ""


func group_of(s: Dictionary) -> String:
	if by == "hard":
		return SongDifficulty.name_of(s["hard"]) if s["hard"] > 0 else "Unknown"
	var g: String = surname(s["composer"]) if by == "composer" else s[by]
	return g if g != "" else "Unknown"


## All groups, by name.
func groups() -> Array:
	var names := {}
	for s: Dictionary in songs:
		names[group_of(s)] = names.get(group_of(s), 0) + 1
	var list := names.keys()
	list.sort_custom(func(a: String, b: String) -> bool:
		if (a == "Unknown") != (b == "Unknown"):
			return b == "Unknown"
		if by == "hard":
			return SongDifficulty.NAMES.find(a) < SongDifficulty.NAMES.find(b)
		return plain(a) < plain(b))
	return list


## Every word has to be somewhere in the title, the composer, the genre or the source.
func _matches(s: Dictionary, words: PackedStringArray) -> bool:
	for w in words:
		if not w in s["words"]:
			return false
	return true


# ---------------------------------------------------------------- choosing

func set_songs(list: Array) -> void:
	songs = list
	for s: Dictionary in songs:
		s.get_or_add("hard", 0)
		s["words"] = plain(" ".join([s["title"], s["composer"], s["genre"], tr(s["genre"]), s["source"]]))
	_build()


func set_grouping(how: String, open := "") -> void:
	by = how if how in _tab else "genre"
	group = open
	if open == "" and _selected >= 0 and _selected < songs.size():
		group = group_of(songs[_selected])   # stay with the song you had
	if not group in groups():
		group = ""
	if query != "":
		pad.set_text("")
	_build()
	grouped.emit(by, group)


## Opens a group, or closes the open one.
func open_group(name: String) -> void:
	group = "" if name == group else name
	_build()
	grouped.emit(by, group)


## The next group, for the key on the piano. After the last one: all songs.
func next_group() -> void:
	var names := [""] + groups()
	group = names[(names.find(group) + 1) % names.size()]
	_build()
	grouped.emit(by, group)


func select(i: int) -> void:
	_selected = i
	if i < 0 or i >= songs.size():
		return
	if query == "" and group != "" and group_of(songs[i]) != group:
		group = group_of(songs[i])
		_build()
	elif not _rows.has(i):
		_build()
	for k: int in _rows:
		_rows[k].set_pressed_no_signal(k == i)
	if _rows.has(i):
		_ui.scroll_to.call_deferred(_rows[i])


## The song `step` places on in what the list shows.
func neighbour(step: int) -> int:
	if _order.is_empty():
		return _selected
	var at := _order.find(_selected)
	if at < 0:
		return _order[0]
	return _order[posmod(at + step, _order.size())]


func _on_query(text: String) -> void:
	query = text
	_build()
	_scroll.scroll_vertical = 0


# ---------------------------------------------------------------- rows

func _build() -> void:
	for c in _box.get_children():
		_box.remove_child(c)
		c.queue_free()
	_rows.clear()
	_order.clear()
	for g: String in _tab:
		_tab[g].set_pressed_no_signal(g == by)
	if query.strip_edges() != "":
		var words := plain(query).split(" ", false)
		for i in songs.size():
			if _matches(songs[i], words):
				_order.append(i)
		if _order.is_empty():
			_box.add_child(_ui.note_label("Nothing found"))
		_add_rows(_order)
		return
	var members := {}
	for i in songs.size():
		var g := group_of(songs[i])
		if not members.has(g):
			members[g] = [] as Array[int]
		members[g].append(i)
	if by == "hard":
		for g: String in members:
			members[g].sort_custom(func(a: int, b: int) -> bool:
				return songs[a]["hard"] < songs[b]["hard"] if songs[a]["hard"] != songs[b]["hard"] else a < b)
	for g: String in groups():
		var head := _button("", open_group.bind(g))
		head.theme_type_variation = "GroupRow"
		head.toggle_mode = true
		head.set_pressed_no_signal(g == group)
		head.custom_minimum_size = Vector2(0, 58)
		head.set_meta("group", g)
		var texts := [["–" if g == group else "+", 30, 0.0], [g, 30, 1.0], [str(members[g].size()), 26, 0.0]]
		_ui.fill_row(head, texts, g != "Unknown" and by == "composer")
		_box.add_child(head)
		if g == group:
			_add_rows(members[g])
		if g == group or group == "":
			_order.append_array(members[g])


## At most MAX_ROWS of them, around the chosen one.
func _add_rows(list: Array[int]) -> void:
	var from := clampi(list.find(_selected) - MAX_ROWS / 2, 0, maxi(0, list.size() - MAX_ROWS))
	if from > 0:
		_box.add_child(_ui.note_label(tr("%d more above") % from))
	for i: int in list.slice(from, from + MAX_ROWS):
		var s: Dictionary = songs[i]
		var b := _button("", func() -> void: chosen.emit(i))
		b.theme_type_variation = "SongRow"
		b.toggle_mode = true
		b.set_pressed_no_signal(i == _selected)
		b.custom_minimum_size = Vector2(0, 62)
		_ui.fill_row(b, [[str(s["hard"]) if s["hard"] > 0 else "–", 27, 0.0, SongDifficulty.color_of(s["hard"])], [s["title"], 29, 1.0], [s["dur"], 25, 0.0], [s["best"], 25, 0.0]], true)
		_box.add_child(b)
		_rows[i] = b
	if from + MAX_ROWS < list.size():
		_box.add_child(_ui.note_label(tr("%d more, the search finds them") % (list.size() - from - MAX_ROWS)))


func scroll(pixels: float) -> void:
	_scroll.scroll_vertical += int(pixels)

