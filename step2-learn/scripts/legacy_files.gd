class_name LegacyFiles
extends RefCounted
## Up to December 2026 KeySight stored its files under Dutch names. This takes
## over calibration, settings, best scores and reports once, so nobody has to
## start again after an update. Files that already exist are never overwritten.

## old file -> [new file, {old section: [new section, {old key: new key}]}]
## Keys that are not listed keep their name.
const FILES := {
	"kalibratie.cfg": ["calibration.cfg", {
		"klavier": ["keyboard", {"basis": "base", "bijstelling": "offset"}]}],
	"instellingen.cfg": ["settings.cfg", {
		"oefenen": ["practice", {"lied": "song", "wachten": "wait", "toetsen": "keys"}],
		"beeld": ["view", {"taal": "language", "weergave": "mode", "scherm_dy": "screen_dy", "scherm_kanteling": "screen_tilt"}]}],
	"scores.cfg": ["scores.cfg", {"beste": ["best", {}]}],
}
const REPORTS := ["rapporten", "reports"]


static func migrate(data_dir: String, app_dir: String) -> void:
	for old in FILES:
		_migrate_file(data_dir.path_join(old), data_dir.path_join(FILES[old][0]), FILES[old][1])
	for dir in [data_dir, app_dir]:
		var from: String = dir.path_join(REPORTS[0])
		var to: String = dir.path_join(REPORTS[1])
		if DirAccess.dir_exists_absolute(from) and not DirAccess.dir_exists_absolute(to):
			DirAccess.rename_absolute(from, to)


static func _migrate_file(from: String, to: String, sections: Dictionary) -> void:
	if not FileAccess.file_exists(from) or (from != to and FileAccess.file_exists(to)):
		return
	var old := ConfigFile.new()
	if old.load(from) != OK:
		return
	var out := ConfigFile.new()
	var changed := false
	for s in old.get_sections():
		var rule: Array = sections.get(s, [s, {}])
		changed = changed or rule[0] != s
		for k in old.get_section_keys(s):
			out.set_value(rule[0], rule[1].get(k, k), old.get_value(s, k))
	# Remove the old file only when the new one is safely written.
	if changed and out.save(to) == OK and from != to:
		DirAccess.remove_absolute(from)
