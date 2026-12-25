class_name SongShelf
extends RefCounted
## The songs that were loaded from song sources: the files, and what is known about them,
## so they don't have to be read again at every start.
## File names are made here, never taken from the source.

const DIR := "user://loaded_songs"
const INDEX := "user://loaded_songs/index.json"

var entries := {}            # "github.com/a/b:path" -> {file, title, composer, source, licence, dur, notes}
var sources: Array = []      # addresses the user keeps


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	var j: Variant = JSON.parse_string(FileAccess.get_file_as_string(INDEX)) if FileAccess.file_exists(INDEX) else null
	if j is Dictionary:
		entries = j.get("songs", {})
		sources = j.get("sources", [])


func save() -> void:
	var f := FileAccess.open(INDEX + ".new", FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({"songs": entries, "sources": sources}))
	f.close()
	DirAccess.rename_absolute(INDEX + ".new", INDEX)


static func key(repo: Dictionary, path: String) -> String:
	return repo["id"] + ":" + path


## Keeps the bytes of a song if it can be read: "" or what is wrong with it. May run on any thread, except for `entries`.
static func check(bytes: PackedByteArray, path: String, repo: Dictionary, title: String, composer: String) -> Dictionary:
	var name := key(repo, path).sha256_text().left(24) + "." + path.get_extension().to_lower()
	var file := DIR.path_join(name)
	var f := FileAccess.open(file, FileAccess.WRITE)
	if f == null:
		return {"error": "cannot save the file"}
	f.store_buffer(bytes)
	f.close()
	var s := MidiSong.load_file(file)
	if s.error != "" or s.notes.is_empty():
		DirAccess.remove_absolute(file)
		return {"error": s.error if s.error != "" else "no notes found"}
	if composer == "" and s.composer != "":
		composer = s.composer
	return {"error": "", "file": name, "title": title, "composer": composer, "source": repo["path"], "licence": repo.get("licence", ""),
		"dur": s.duration, "notes": s.notes.size(), "hard": SongDifficulty.rate(s.notes)}


## Songs kept before there was a rating get one.
func rate_missing() -> void:
	var todo := entries.values().filter(func(e: Dictionary) -> bool: return not e.has("hard"))
	if todo.is_empty():
		return
	var work := func(i: int) -> void:
		todo[i]["hard"] = SongDifficulty.rate(MidiSong.load_file(DIR.path_join(str(todo[i]["file"]).get_file())).notes)
	WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(work, todo.size(), -1, true))
	save()


func add(repo: Dictionary, path: String, entry: Dictionary) -> void:
	entry.erase("error")
	entries[key(repo, path)] = entry


func has(repo: Dictionary, path: String) -> bool:
	return entries.has(key(repo, path))


## Takes a source and everything loaded from it away again.
func remove(id: String) -> void:
	sources.erase(id)
	for k: String in entries.keys():
		if k.begins_with(id + ":"):
			DirAccess.remove_absolute(DIR.path_join(entries[k]["file"].get_file()))
			entries.erase(k)
	save()


func count(id: String) -> int:
	return entries.keys().filter(func(k: String) -> bool: return k.begins_with(id + ":")).size()
