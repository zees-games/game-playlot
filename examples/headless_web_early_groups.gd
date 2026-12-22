extends Node

## A web client starts on the fc_weapons groups web_early_groups.json names and gets the rest after the game's gate opens. Playlot
## arms nobody with an fc gun at start, so only the frag is early; without the file the shell fetched all 447 MiB before starting.
## Run: [code]./game.sh --no-parse test headless_web_early_groups[/code]

var _checks := 0
var _failed := 0


func _ready() -> void:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://web_early_groups.json"))
	_check(data is Dictionary and (data as Dictionary).has("fc_weapons"), "the file names the fc_weapons addon")
	var named: Array = (data as Dictionary).get("fc_weapons", []) if data is Dictionary else []
	var all := AwWeaponGroups.all_groups()
	# The shell reads an empty list as every group.
	_check(not named.is_empty(), "at least one group is named")
	_check(named.all(func(g: Variant) -> bool: return all.has(str(g))), "every early group %s is one of fc_weapons'" % str(named))
	_check(named.size() == 1 and named.has(AwWeaponGroups.group_of(&"frag")), "only the frag is early, got %s" % str(named))
	print("web_early_groups: %d checks, %d failed" % [_checks, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_failed += 1
		push_error("FAIL: " + what)
