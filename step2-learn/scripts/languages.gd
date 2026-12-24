class_name Languages
extends RefCounted
## Interface languages. English is the source text (the msgids); every other
## language is one file, translations/<code>.po. Adding a file is enough:
## it is found here and shows up in the language button of the menu.

const SOURCE := "en"
const DIR := "res://translations"

static var _catalogs := {}    # code -> Translation


static func load_all() -> void:
	if not _catalogs.is_empty():
		return
	for f in ResourceLoader.list_directory(DIR):
		if f.get_extension() == "po":
			var t: Translation = load(DIR.path_join(f))
			_catalogs[f.get_basename()] = t
			TranslationServer.add_translation(t)


static func codes() -> Array:
	var out := _catalogs.keys()
	out.append(SOURCE)
	out.sort()
	return out


static func catalog(code: String) -> Translation:
	return _catalogs.get(code)


static func next(code: String) -> String:
	var all := codes()
	return all[(all.find(code) + 1) % all.size()]


## Uses the language, or English if we don't have it. Returns the chosen code.
static func use(code: String) -> String:
	var lang := code if code in codes() else SOURCE
	TranslationServer.set_locale(lang)
	return lang
