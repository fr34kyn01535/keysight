class_name SourcesPage
extends VBoxContainer
## Song sources: public git repositories with MIDI files or MusicXML. You search GitHub or type
## the address of any repository, see its songs, and load the ones you want, one by one or all.

signal songs_changed
signal play(key: String)          # a loaded song was chosen

const SUGGESTIONS := [
	["github.com/pepperhorn/opensongs-json", "Easy melodies, folk songs and themes"],
	["github.com/NobiDevs/keyframe-library", "Piano scores, from easy to hard"],
	["github.com/christianpasinrey/falling-notes", "Mutopia, for all instruments"],
]
const MAX_ROWS := 120
const AT_ONCE := 4

var shelf: SongShelf
var host: GitHost
var pad: TypePad

var _ui: AppUI
var _mode := "start"             # start, results, repo, login
var _run := 0                    # goes up when something else is shown; answers to old questions are dropped
var _repo := {}
var _files: Array = []
var _busy := {}                  # path -> being loaded
var _loading_all := false
var _title: Label
var _status: Label
var _keep: Button
var _all: Button
var _scroll: ScrollContainer
var _box: VBoxContainer


func _init(ui: AppUI) -> void:
	_ui = ui
	add_theme_constant_override("separation", 12)
	pad = TypePad.new(ui, "Search GitHub, or type an address", "-_./:", "Search")
	add_child(pad)
	var back := ui._button("Back", "", null)
	back.pressed.connect(go_back, CONNECT_DEFERRED)
	back.custom_minimum_size = Vector2(180, 58)
	pad.top.add_child(back)
	pad.top.move_child(back, 0)
	pad.changed.connect(func(_t: String) -> void:
		if _mode == "repo":
			_show_files())
	pad.submitted.connect(_on_submitted)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	add_child(head)
	_title = ui._label("", "H2", 34)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.clip_text = true
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(_title)
	_keep = ui._plain_key("", _toggle_kept, true)
	_all = ui._plain_key("", _toggle_all, true)
	for b: Button in [_keep, _all]:
		b.custom_minimum_size = Vector2(270, 54)
		b.add_theme_font_size_override("font_size", 24)
		head.add_child(b)
	_status = ui._label("", "Muted", 25)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(_status)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	_box = VBoxContainer.new()
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_box.add_theme_constant_override("separation", 4)
	_scroll.add_child(_box)


## Called when the page is opened.
func start() -> void:
	if shelf == null:
		shelf = SongShelf.new()
	if host == null:
		host = GitHost.new()
		add_child(host)
	_show_start()


func go_back() -> void:
	if _mode == "login":
		host.cancel_login()
	if _mode == "start":
		_run += 1
		_ui.action.emit("back", null)
	else:
		_show_start()


func scroll(pixels: float) -> void:
	_scroll.scroll_vertical += int(pixels)


# ---------------------------------------------------------------- what is shown

func _show(mode: String, title: String, status := "") -> void:
	_mode = mode
	_run += 1
	_title.text = title
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED if mode in ["repo", "login"] else Node.AUTO_TRANSLATE_MODE_INHERIT
	_status.text = status
	_keep.visible = mode == "repo"
	_all.visible = mode == "repo"
	pad.hint = "Search in this source" if mode == "repo" else "Search GitHub, or type an address"
	_clear()


func _clear() -> void:
	for c in _box.get_children():
		_box.remove_child(c)
		c.queue_free()
	_scroll.scroll_vertical = 0


## A row with a name, a line about it and something short at the end.
func _row(name: String, about: String, end: String, pressed: Callable, translate := false) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.theme_type_variation = "GroupRow"
	b.custom_minimum_size = Vector2(0, 58)
	b.pressed.connect(pressed, CONNECT_DEFERRED)
	_ui.fill_row(b, [[name, 28, 1.0], [about, 24, 1.0], [end, 24, 0.0]], not translate)
	_box.add_child(b)
	return b


func _show_start() -> void:
	_show("start", "Song sources", tr("Public collections of MIDI files and sheet music. Only load what you are allowed to use."))
	pad.set_text("")
	for id: String in shelf.sources:
		_row(id.trim_prefix("github.com/"), "", tr("%d loaded") % shelf.count(id), open_address.bind(id))
	for s: Array in SUGGESTIONS:
		if not s[0] in shelf.sources:
			_row(s[0].trim_prefix("github.com/"), tr(s[1]), "", open_address.bind(s[0]))
	if host.is_logged_in():
		_row("Log out of GitHub", "", "", func() -> void: host.logout(); _show_start(), true)


func _on_submitted(text: String) -> void:
	if _mode == "repo" or text.strip_edges() == "":
		return
	if not " " in text.strip_edges() and not GitHost.parse(text).is_empty():
		open_address(text)
	else:
		search(text)


# ---------------------------------------------------------------- searching GitHub

func search(words: String) -> void:
	_show("results", "On GitHub", tr("Searching ..."))
	var run := _run
	var shown := 0
	var without := 0
	var page := 1
	while true:
		var r: Dictionary = await host.search(words, page)
		if run != _run:
			return
		if r["error"] != "":
			_problem(r, search.bind(words))
			return
		# Only the ones with songs in them are worth showing, so look into each.
		var box := {"open": 0, "error": {}}
		for repo: Dictionary in r["repos"]:
			while box["open"] >= AT_ONCE:
				await get_tree().process_frame
			if run != _run:
				return
			if not box["error"].is_empty():
				break
			box["open"] += 1
			_look_into(repo, box, run)
		while box["open"] > 0:
			await get_tree().process_frame
		if run != _run:
			return
		shown = _box.get_child_count()
		without = page * 10 - shown
		if not box["error"].is_empty():
			_problem(box["error"], search.bind(words))
			return
		page += 1
		if not r["more"] or page > 2 and shown > 0 or page > 3:
			break
	_status.text = tr("Only repositories with songs in them are shown.") if shown > 0 else tr("Nothing found")


func _look_into(repo: Dictionary, box: Dictionary, run: int) -> void:
	var r: Dictionary = await host.open(repo, repo)
	box["open"] -= 1
	if run != _run:
		return
	if r["error"] == "limit":
		box["error"] = r
	elif r["error"] == "" and not r["files"].is_empty():
		_row(repo["path"], repo["text"], _count_and_licence(r), _show_repo.bind(r))


func _count_and_licence(r: Dictionary) -> String:
	return _count(r["files"].size()) + "  ·  " + _licence(r["repo"])


func _count(n: int) -> String:
	return tr("1 song") if n == 1 else tr("%d songs") % n


func _licence(repo: Dictionary) -> String:
	return repo["licence"] if repo.get("licence", "") != "" else tr("no licence given")


## Says what went wrong; when GitHub's limit is reached, offers to log in.
func _problem(r: Dictionary, again: Callable) -> void:
	if r["error"] != "limit":
		_status.text = GitHost.problem(r)
		return
	var zone: int = Time.get_time_zone_from_system()["bias"] * 60
	var at := Time.get_datetime_dict_from_unix_time(host.limit_until + zone + 59)
	_status.text = tr("GitHub answers only so many questions an hour. It goes on at %02d:%02d.") % [at["hour"], at["minute"]]
	if host.can_login():
		_status.text += " " + tr("Logged in you may ask much more.")
		_row("Log in to GitHub", "", "", login.bind(again), true)


func login(again: Callable, client := GitHost.GITHUB_CLIENT_ID) -> void:
	_show("login", tr("Log in to GitHub"), tr("One moment ..."))
	var run := _run
	var problem: String = await host.login(func(address: String, code: String) -> void:
		if run == _run:
			_title.text = code
			_status.text = tr("Open %s on your phone or PC and type this code there. KeySight can't see or change anything of yours.") % address, client)
	if run != _run:
		return
	if problem == "":
		again.call()
	else:
		_status.text = problem


# ---------------------------------------------------------------- one repository

func open_address(address: String) -> void:
	var repo := GitHost.parse(address)
	_show("results", "Song sources", tr("One moment ..."))
	var run := _run
	var r: Dictionary = await host.open(repo)
	if run != _run:
		return
	if r["error"] != "":
		_problem(r, open_address.bind(address))
	elif r["files"].is_empty():
		_status.text = tr("There are no songs in it (.mid, .mxl, .musicxml).")
	else:
		_show_repo(r)


func _show_repo(r: Dictionary) -> void:
	_repo = r["repo"]
	_files = r["files"]
	_loading_all = false
	_show("repo", _repo["path"], _about())
	pad.set_text("")        # shows the files too


func _about() -> String:
	var parts := [_count(_files.size()), tr("Licence: %s") % _licence(_repo)]
	if _repo.get("text", "") != "":
		parts.append(_repo["text"].left(110))
	return "  ·  ".join(parts)


func _missing() -> Array:
	return _files.filter(func(f: Dictionary) -> bool: return not shelf.has(_repo, f["path"]))


func _show_buttons() -> void:
	var n := shelf.count(_repo["id"])
	_keep.text = tr("Keep") if not _repo["id"] in shelf.sources else (tr("Remove") if n == 0 else tr("Remove with %d songs") % n)
	_all.text = tr("Stop") if _loading_all else tr("Load all")
	_all.disabled = not _loading_all and _missing().is_empty()


func _show_files() -> void:
	var at := _scroll.scroll_vertical if pad.text == _shown_query else 0
	_shown_query = pad.text
	_clear()
	_show_buttons()
	var words := SongList.plain(pad.text).split(" ", false)
	var n := 0
	for f: Dictionary in _files:
		var all: String = SongList.plain(f["title"] + " " + f["composer"] + " " + f["path"]) if not words.is_empty() else ""
		if not Array(words).all(func(w: String) -> bool: return w in all):
			continue
		n += 1
		if n > MAX_ROWS:
			continue
		var state := tr("loaded") if shelf.has(_repo, f["path"]) else ("..." if _busy.has(f["path"]) else "")
		_row(f["title"], f["composer"], state, choose.bind(f))
	if n == 0:
		_box.add_child(_ui.note_label("Nothing found"))
	elif n > MAX_ROWS:
		_box.add_child(_ui.note_label(tr("%d more, the search finds them") % (n - MAX_ROWS)))
	_scroll.set_deferred("scroll_vertical", at)


var _shown_query := ""


func _toggle_kept() -> void:
	var id: String = _repo["id"]
	if id in shelf.sources:
		_loading_all = false
		shelf.remove(id)
		songs_changed.emit()
	else:
		shelf.sources.append(id)
		shelf.save()
	_show_files()


## Loads a song, or opens it when it is there already.
func choose(f: Dictionary) -> void:
	if shelf.has(_repo, f["path"]):
		play.emit(SongShelf.key(_repo, f["path"]))
		return
	if _busy.has(f["path"]):
		return
	var run := _run
	var repo := _repo
	var problem: String = await _load(repo, f)
	shelf.save()
	if problem == "":
		songs_changed.emit()
	if run != _run:
		return
	_status.text = "%s: %s" % [f["title"], problem] if problem != "" else _about()
	_show_files()
	if problem == "":
		play.emit(SongShelf.key(repo, f["path"]))


func _load(repo: Dictionary, f: Dictionary) -> String:
	_busy[f["path"]] = true
	if not _loading_all:
		_show_files()
	var r: Dictionary = await host.fetch(repo, f["path"])
	if r["error"] != "":
		_busy.erase(f["path"])
		return GitHost.problem(r)
	var box := []
	var task := WorkerThreadPool.add_task(func() -> void: box.append(SongShelf.check(r["body"], f["path"], repo, f["title"], f["composer"])))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	_busy.erase(f["path"])
	if box[0]["error"] != "":
		return tr("Can't read: %s") % tr(box[0]["error"])
	if not repo["id"] in shelf.sources:
		shelf.sources.append(repo["id"])
	shelf.add(repo, f["path"], box[0])
	return ""


func _toggle_all() -> void:
	if _loading_all:
		_loading_all = false
		return
	_loading_all = true
	var repo := _repo
	var run := _run
	var todo := _missing()
	var box := {"open": 0, "done": 0, "bad": 0, "row": 0}
	_show_buttons()
	for f: Dictionary in todo:
		while box["open"] >= AT_ONCE:
			await get_tree().process_frame
		if not _loading_all or run != _run or box["row"] >= 10:   # ten in a row failed: no use
			break
		box["open"] += 1
		_load_one_of_all(repo, f, box)
		_status.text = tr("Loading %d of %d ...") % [box["done"] + 1, todo.size()]
	while box["open"] > 0:
		await get_tree().process_frame
	shelf.save()
	songs_changed.emit()
	if run != _run:
		return
	_loading_all = false
	_status.text = tr("%d songs loaded") % box["done"] + (tr(", %d can't be read") % box["bad"] if box["bad"] > 0 else "")
	_show_files()


func _load_one_of_all(repo: Dictionary, f: Dictionary, box: Dictionary) -> void:
	var problem: String = await _load(repo, f)
	box["open"] -= 1
	box["done" if problem == "" else "bad"] += 1
	box["row"] = 0 if problem == "" else box["row"] + 1
