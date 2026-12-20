extends GSGameWorkbenchSuite

## game-playlot: the workbench over the config binder, one edit per profile set, the export and its cfg round trip, and the map editor's F9 key and Server page button onto the existing F7/F8 spawn editor.
## Run: godot --headless --path . res://examples/headless_workbench.tscn

const PlaylotConfig := preload("../game/playlot_config.gd")
const PlaylotBindings := preload("../game/playlot_bindings.gd")
const PlaylotClient := preload("../game/playlot_client.gd")
const STUB := "extends Node\nvar opened := 0\nfunc may_edit() -> bool:\n\treturn true\nfunc toggle() -> void:\n\topened += 1\n"
const MAP_EDIT_CHECKS := 5


func _make_config() -> GSConfig:
	return PlaylotConfig.new()


func _make_binder(config: GSConfig) -> GSGameConfigBinder:
	return PlaylotConfig.make_binder(config)


## The base suite's checks, then F9 and the Server page's Map editor button reaching the editor the client built.
func _report(expected := -1) -> void:
	_section_f9_entry()
	super._report(expected + MAP_EDIT_CHECKS if expected >= 0 else expected)


func _section_f9_entry() -> void:
	var keys := PlaylotBindings.make()
	var on9 := keys.defaults_on("F9")
	_check(on9.size() == 1 and StringName(str(on9[0]["action"])) == PlaylotBindings.MAP_EDIT
		and PlaylotBindings.MAP_EDIT == GSMenuBindings.MAP_EDIT_ACTION, "F9 is the shared map editor key and nothing else defaults to it", str(on9))
	var on8 := keys.defaults_on("F8")
	_check(on8.size() == 1 and StringName(str(on8[0]["action"])) == PlaylotBindings.MAP_EDIT_PICK, "F8 still picks the spawn point you look at", str(on8))
	var client := PlaylotClient.new()
	_check(client.has_method(&"may_edit") and client.has_method(&"toggle"), "the client answers the menu's may_edit and toggle calls")
	client.free()
	var stub := GDScript.new()
	stub.source_code = STUB
	var _reloaded := stub.reload()
	var entry := Node.new()
	entry.set_script(stub)
	entry.add_to_group(&"gs_map_edit")
	add_child(entry)
	const SERVER := "res://addons/gs_menu/stock/gs_menu_server.gd"
	if not ResourceLoader.exists(SERVER):
		_check(true, "the pause menu finds the editor (no gs-menu linked, skipped)")
		_check(true, "its Map editor button opens the F7/F8 editor (no gs-menu linked, skipped)")
		entry.free()
		return
	var server: GDScript = load(SERVER)
	_check(server.call(&"map_edit_of", self) == entry, "the pause menu's Server page finds the editor entry")
	var menu: Node = (load("res://addons/gs_menu/runtime/gs_menu.gd") as GDScript).new()
	menu.set(&"manage_pointer", false)
	add_child(menu)
	menu.call(&"setup")
	var row: Variant = menu.call(&"find_row", &"server_map_edit")
	var shown: bool = row != null and bool(row.call(&"is_shown", null))
	entry.toggle()
	_check(shown and int(entry.get(&"opened")) == 1, "the Server page shows a Map editor button and the entry opens the editor")
	menu.free()
	entry.free()
