class_name GitHost
extends Node
## Finds songs in public git repositories without git: asks the host (GitHub, GitLab, or any
## Forgejo / Gitea such as Codeberg) for the list of files and fetches single files.
## Only HTTPS, nothing is ever executed, and the size of every answer is limited.
##
## GitHub allows 60 questions an hour, or 5000 when you are logged in. So the lists are kept
## and only asked for again when the repository has changed.

const AGENT := "User-Agent: KeySight"
const MAX_LIST := 24 << 20
const MAX_FILE := 20 << 20
const MAX_SONGS := 10000
const SONG_FILES := ["mid", "midi", "mxl", "musicxml"]
const CACHE := "user://repositories.cfg"

## The application at GitHub that a login belongs to (not a secret). Empty: no login is offered.
const GITHUB_CLIENT_ID := ""
const TOKEN_FILE := "user://github_login"

var github_api := "https://api.github.com"     # the self-test puts a server of its own here
var github_login := "https://github.com"
var limit_until := 0                            # Unix time until which GitHub doesn't answer

var _token := ""
var _cache := ConfigFile.new()


func _init() -> void:
	_cache.load(CACHE)
	_token = FileAccess.get_file_as_string(TOKEN_FILE).strip_edges() if FileAccess.file_exists(TOKEN_FILE) else ""


# ---------------------------------------------------------------- addresses

## "https://codeberg.org/someone/songs.git", "github.com/a/b/tree/main/midi" or "a/b" (GitHub)
## -> {host, path, id}, or {} when it is no address.
static func parse(address: String) -> Dictionary:
	var a := address.strip_edges().trim_prefix("https://").trim_prefix("http://")
	if a.begins_with("git@"):
		a = a.trim_prefix("git@").replace(":", "/")
	a = a.get_slice("?", 0).get_slice("#", 0).trim_suffix("/")
	var parts := Array(a.split("/", false))
	if parts.size() < 2:
		return {}
	var host := "github.com"
	if "." in parts[0] and parts.size() >= 3:
		host = parts.pop_front().to_lower().trim_prefix("www.")
	elif parts.size() > 2 or parts[0].contains("."):
		return {}
	for stop: String in ["-", "tree", "blob", "src", "raw"]:   # a page inside the repository
		var at := parts.find(stop, 2)
		if at > 0:
			parts = parts.slice(0, at)
	if host == "github.com":
		parts = parts.slice(0, 2)
	parts[-1] = parts[-1].trim_suffix(".git")
	var ok := RegEx.create_from_string("^[A-Za-z0-9_.\\-]+$")
	var ok_host := RegEx.create_from_string("^[a-z0-9.\\-]+\\.[a-z]{2,}(:\\d+)?$")
	if ok_host.search(host) == null or not parts.all(func(p: String) -> bool: return ok.search(p) != null and not p in [".", ".."]):
		return {}
	var path := "/".join(parts)
	return {"host": host, "path": path, "id": host + "/" + path}


## Where a single file is; the address of a file does not count towards GitHub's limit.
static func file_url(repo: Dictionary, file: String) -> String:
	var f := "/".join(Array(file.split("/")).map(func(p: String) -> String: return p.uri_encode()))
	match repo["kind"]:
		"github": return "https://raw.githubusercontent.com/%s/%s/%s" % [repo["path"], repo["branch"].uri_encode(), f]
		"gitlab": return "https://%s/%s/-/raw/%s/%s" % [repo["host"], repo["path"], repo["branch"].uri_encode(), f]
	return "https://%s/%s/raw/branch/%s/%s" % [repo["host"], repo["path"], repo["branch"].uri_encode(), f]


# ---------------------------------------------------------------- asking

## -> {code, body, headers (lower case), error}. The login only ever goes to GitHub.
func _get_url(url: String, limit: int, post := "") -> Dictionary:
	var out := {"code": 0, "body": PackedByteArray(), "headers": {}, "error": "No connection"}
	for hop in 4:
		var api := url.begins_with(github_api + "/")
		if not url.begins_with("https://") and not api and not url.begins_with(github_login + "/"):
			out["error"] = "Only https addresses"
			return out
		var h := HTTPRequest.new()
		h.use_threads = true
		h.timeout = 30.0
		h.body_size_limit = limit
		h.max_redirects = 0
		add_child(h)
		var headers := PackedStringArray([AGENT, "Accept: application/json" if limit == MAX_LIST else "Accept: */*"])
		if api and _token != "":
			headers.append("Authorization: Bearer " + _token)
		if post != "":
			headers.append("Content-Type: application/x-www-form-urlencoded")
		if h.request(url, headers, HTTPClient.METHOD_POST if post != "" else HTTPClient.METHOD_GET, post) != OK:
			h.queue_free()
			return out
		var r: Array = await h.request_completed
		h.queue_free()
		out["code"] = r[1]
		out["body"] = r[3]
		for line: String in r[2]:
			out["headers"][line.get_slice(":", 0).to_lower()] = line.substr(line.find(":") + 1).strip_edges()
		if r[0] == HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED:
			out["error"] = "Too big"
			return out
		if r[1] in [301, 302, 307, 308] and post == "" and out["headers"].has("location"):
			var to: String = out["headers"]["location"]
			url = to if "://" in to else url.substr(0, url.find("/", 8)) + to
			continue
		if r[1] == 0:
			return out
		if api and r[1] in [403, 429] and (out["headers"].get("x-ratelimit-remaining", "") == "0" or out["headers"].has("retry-after")):
			var now := int(Time.get_unix_time_from_system())
			limit_until = maxi(now + out["headers"].get("retry-after", "0").to_int(), out["headers"].get("x-ratelimit-reset", "0").to_int())
			out["error"] = "limit"
		elif api and r[1] == 401 and _token != "":
			logout()   # taken back at GitHub: go on without
			continue
		else:
			out["error"] = "" if r[1] == 200 else ("Not found" if r[1] in [401, 403, 404] else "The server answers with error %d")
		return out
	return out


func _json(url: String, post := "") -> Dictionary:
	var r := await _get_url(url, MAX_LIST, post)
	r["json"] = null
	if r["error"] == "":
		var box := []       # big lists take a moment: not on the thread that draws
		var task := WorkerThreadPool.add_task(func() -> void: box.append(JSON.parse_string(r["body"].get_string_from_utf8())))
		while not WorkerThreadPool.is_task_completed(task):
			await get_tree().process_frame
		WorkerThreadPool.wait_for_task_completion(task)
		r["json"] = box[0]
		if box[0] == null:
			r["error"] = "Not found"
	return r


static func problem(r: Dictionary) -> String:
	return TranslationServer.translate(r["error"]) % r["code"] if "%d" in r["error"] else String(TranslationServer.translate(r["error"]))


## The songs of a repository: {error, repo: {id, host, path, kind, branch, licence, text}, files: [{path, title, composer}]}.
## `known`: what a search already told about it, which saves questions.
func open(address: Dictionary, known := {}) -> Dictionary:
	var repo := address.duplicate()
	repo.merge(known, true)
	var id: String = repo["id"]
	if not repo.has("branch"):
		var r := await _describe(repo)
		if r["error"] != "":
			if _cache.has_section(id):   # better an old list than none
				return {"error": "", "repo": _cache.get_value(id, "repo"), "files": _cache.get_value(id, "files")}
			return {"error": r["error"], "code": r["code"]}
	if _cache.get_value(id, "changed", "") == repo["changed"] and repo["changed"] != "":
		return {"error": "", "repo": _cache.get_value(id, "repo"), "files": _cache.get_value(id, "files")}
	var list := await _files(repo)
	if list["error"] != "":
		return list
	var songs: Array = list["files"].filter(func(p: String) -> bool: return p.get_extension().to_lower() in SONG_FILES)
	songs = songs.slice(0, MAX_SONGS)
	var names := {}
	if not songs.is_empty():
		names = await _names(repo, list["files"], songs)
	var files := []
	for p: String in songs:
		var n: Array = names.get(p, [title_of(p), ""])
		files.append({"path": p, "title": n[0], "composer": n[1]})
	files.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["title"].naturalnocasecmp_to(b["title"]) < 0)
	_cache.set_value(id, "changed", repo["changed"])
	_cache.set_value(id, "repo", repo)
	_cache.set_value(id, "files", files)
	_cache.save(CACHE)
	return {"error": "", "repo": repo, "files": files}


## Fills in kind, branch, licence, changed and text.
func _describe(repo: Dictionary) -> Dictionary:
	var r: Dictionary
	if repo["host"] == "github.com":
		r = await _json("%s/repos/%s" % [github_api, repo["path"]])
		if r["error"] == "":
			_from_github(repo, r["json"])
		return r
	r = await _json("https://%s/api/v1/repos/%s" % [repo["host"], repo["path"]])
	if r["error"] == "" and r["json"] is Dictionary and r["json"].has("default_branch"):
		var j: Dictionary = r["json"]
		var licences: Variant = j.get("licenses")
		repo.merge({"kind": "gitea", "branch": str(j["default_branch"]), "changed": str(j.get("updated_at", "")),
			"text": str(j.get("description", "")), "licence": ", ".join(licences) if licences is Array else ""}, true)
		return r
	if r["code"] == 0 or r["code"] >= 429:
		return r
	r = await _json("https://%s/api/v4/projects/%s?license=true" % [repo["host"], repo["path"].uri_encode()])
	if r["error"] == "" and r["json"] is Dictionary and r["json"].has("default_branch"):
		var j: Dictionary = r["json"]
		var l: Variant = j.get("license")
		repo.merge({"kind": "gitlab", "branch": str(j["default_branch"]), "changed": str(j.get("last_activity_at", "")),
			"text": str(j["description"]) if j.get("description") != null else "", "licence": str(l.get("name", "")) if l is Dictionary else ""}, true)
	elif r["error"] == "":
		r["error"] = "Not found"
	return r


static func _from_github(repo: Dictionary, j: Dictionary) -> void:
	var l: Variant = j.get("license")
	var spdx := str(l.get("spdx_id", "")) if l is Dictionary else ""
	repo.merge({"kind": "github", "branch": str(j.get("default_branch", "HEAD")), "changed": str(j.get("pushed_at", "")),
		"text": str(j["description"]) if j.get("description") != null else "", "licence": "" if spdx == "NOASSERTION" else spdx}, true)


## All paths in a repository: {error, files}.
func _files(repo: Dictionary) -> Dictionary:
	var out: Array[String] = []
	for page in range(1, 31):
		var url: String
		match repo["kind"]:
			"github": url = "%s/repos/%s/git/trees/%s?recursive=1" % [github_api, repo["path"], repo["branch"].uri_encode()]
			"gitlab": url = "https://%s/api/v4/projects/%s/repository/tree?recursive=true&per_page=100&page=%d&ref=%s" % [repo["host"], repo["path"].uri_encode(), page, repo["branch"].uri_encode()]
			_: url = "https://%s/api/v1/repos/%s/git/trees/%s?recursive=true&per_page=1000&page=%d" % [repo["host"], repo["path"], repo["branch"].uri_encode(), page]
		var r := await _json(url)
		if r["error"] != "":
			return r
		var tree: Variant = r["json"].get("tree") if r["json"] is Dictionary else r["json"]
		if not tree is Array:
			break
		for e: Variant in tree:
			if e is Dictionary and e.get("type") == "blob" and str(e.get("mode", "")) != "120000" and int(e.get("size", 0)) <= MAX_FILE:
				out.append(str(e["path"]))
		if repo["kind"] == "github" or tree.is_empty() or (repo["kind"] == "gitlab" and tree.size() < 100) \
				or (repo["kind"] == "gitea" and not r["json"].get("truncated", false)):
			break
	return {"error": "", "files": out}


# ---------------------------------------------------------------- names

## "scores/Chopin_-_Nocturne_Op.9_No.2.mxl" -> "Chopin - Nocturne Op.9 No.2"
static func title_of(path: String) -> String:
	var name := path.get_file().get_basename()
	if name.to_lower() in ["song", "score", "music", "index", "piece"] and "/" in path:
		name = path.get_base_dir().get_file()
	name = name.replace("_", " ")
	if not " " in name:
		name = name.replace("-", " ")
	return " ".join(name.split(" ", false))


## Many collections come with a list of titles and composers: index.json or catalog.json.
## -> path -> [title, composer]
func _names(repo: Dictionary, files: Array, songs: Array) -> Dictionary:
	for name: String in ["index.json", "catalog.json"]:
		var found := files.filter(func(p: String) -> bool: return p.get_file().to_lower() == name and p.count("/") <= 1)
		if found.is_empty():
			continue
		var r := await _json(file_url(repo, found[0]))
		if r["error"] == "":
			var names := names_from(r["json"], songs)
			if not names.is_empty():
				return names
	return {}


static func names_from(json: Variant, songs: Array) -> Dictionary:
	var list: Variant = json
	if json is Dictionary:
		for v: Variant in json.values():
			if v is Array and not v.is_empty() and v[0] is Dictionary:
				list = v
				break
	if not list is Array:
		return {}
	var by_path := {}
	var by_id := {}
	for e: Variant in list:
		if not e is Dictionary or str(e.get("title", "")) == "":
			continue
		var composer: Variant = e.get("composer")
		var n := [str(e["title"]).left(120), str(composer).left(80) if composer != null else ""]
		for k: String in ["path", "file", "filename", "midi", "mid"]:
			if e.get(k) is String:
				by_path[e[k].trim_prefix("./")] = n
		if e.has("id"):
			by_id[str(int(e["id"])) if e["id"] is float else str(e["id"])] = n
	var out := {}
	for p: String in songs:
		var stem := p.get_file().get_basename()
		var part := stem.get_slice("_", 1) if stem.count("_") == 1 and stem.get_slice("_", 1).is_valid_int() else ""
		if by_path.has(p):
			out[p] = by_path[p]
		elif by_id.has(stem):
			out[p] = by_id[stem]
		elif by_id.has(p.get_base_dir().get_file()):
			out[p] = by_id[p.get_base_dir().get_file()]
		elif part != "" and by_id.has(stem.get_slice("_", 0)):
			var n: Array = by_id[stem.get_slice("_", 0)]
			out[p] = ["%s (%s)" % [n[0], part], n[1]]
	return out


# ---------------------------------------------------------------- finding repositories

## One page of what GitHub finds: {error, repos: [{id, host, path, ...}], more}. Whether there are songs in them, open() tells.
func search(words: String, page := 1) -> Dictionary:
	var q := words.strip_edges() + " "
	if not RegEx.create_from_string("(?i)\\b(midi|musicxml|mxl)\\b").search(q):
		q += "midi "
	var r := await _json("%s/search/repositories?per_page=10&page=%d&q=%s" % [github_api, page, q.strip_edges().uri_encode()])
	if r["error"] != "":
		return r
	var repos := []
	for j: Variant in r["json"].get("items", []):
		var repo := parse("github.com/" + str(j.get("full_name", "")))
		if not repo.is_empty():
			_from_github(repo, j)
			repos.append(repo)
	return {"error": "", "repos": repos, "more": page * 10 < int(r["json"].get("total_count", 0)) and page < 30}


# ---------------------------------------------------------------- one file

## The bytes of a song: {error, code, body}.
func fetch(repo: Dictionary, file: String) -> Dictionary:
	var r := await _get_url(file_url(repo, file), MAX_FILE)
	if r["error"] == "" and r["body"].slice(0, 8).get_string_from_ascii() == "version ":
		r["error"] = "Not found"      # only a pointer to a file kept elsewhere
	return r


# ---------------------------------------------------------------- login
# GitHub shows a page where you type a short code, on any device. KeySight asks for no
# rights at all: it only counts as you, for the higher limit.

func can_login() -> bool:
	return GITHUB_CLIENT_ID != "" and _token == ""


func is_logged_in() -> bool:
	return _token != ""


func logout() -> void:
	_token = ""
	DirAccess.remove_absolute(TOKEN_FILE)


## `show`: called with the address and the code to type there. Returns "" or what went wrong.
func login(show: Callable, client := GITHUB_CLIENT_ID) -> String:
	var r := await _json(github_login + "/login/device/code", "client_id=" + client.uri_encode())
	if not r["json"] is Dictionary or not r["json"].has("device_code"):
		return problem(r) if r["error"] != "" else tr("Not found")
	var j: Dictionary = r["json"]
	show.call(str(j["verification_uri"]).trim_prefix("https://"), str(j["user_code"]))
	var wait := maxf(1.0, float(j.get("interval", 5)))
	var until := Time.get_ticks_msec() + int(j.get("expires_in", 900)) * 1000
	_login_cancelled = false
	while Time.get_ticks_msec() < until and not _login_cancelled:
		await get_tree().create_timer(wait).timeout
		if _login_cancelled:
			break
		r = await _json(github_login + "/login/oauth/access_token", "client_id=%s&device_code=%s&grant_type=urn:ietf:params:oauth:grant-type:device_code" % [client.uri_encode(), str(j["device_code"]).uri_encode()])
		if not r["json"] is Dictionary:
			continue
		if r["json"].has("access_token"):
			_token = str(r["json"]["access_token"])
			var f := FileAccess.open(TOKEN_FILE, FileAccess.WRITE)
			if f != null:
				FileAccess.set_unix_permissions(TOKEN_FILE, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
				f.store_string(_token)
				f.close()
			limit_until = 0
			return ""
		match r["json"].get("error", ""):
			"slow_down": wait += 5.0
			"authorization_pending": pass
			_: return tr("The login was refused.")
	return tr("The login was cancelled.") if _login_cancelled else tr("The code is no longer valid.")


var _login_cancelled := false


func cancel_login() -> void:
	_login_cancelled = true
