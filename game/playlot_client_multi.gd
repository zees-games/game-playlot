extends "playlot_client_net.gd"

## The multi-tool's input and presentation, split out of the client: R held opens the mode selector (the wrist device raises its hologram), R tapped keeps its old job; the device is drawn on every hand. No `class_name`; the flash half extends this.
## [b]Held R owns the keyboard and mouse.[/b] Number keys pick a mode only while it is down; without it 1 2 3 and the wheel are the weapon inventory.
## While down the mouse moves the cursor on the hologram rather than the view, and a click confirms.

var _multi_held := false
var _multi_open := false
var _multi_held_for := 0.0
## How long R must be down before the selector opens: the setting, read on the press.
var _multi_threshold := PlaylotMultitool.HOLD_SECONDS
var _multi_cursor := 0.0
var _multi_stick_armed := true
## A mode was chosen with R down, so releasing is no tap.
var _multi_used := false
## The bracelet built only for the selector while a zee gun owns the hands: worn on the arm that holds the gun.
var _multi_temp: Node3D = null
## Left button down with the multi-tool in hand, for spawn mode's hold-to-repeat offline.
var _spawn_firing := false
## What spawn mode has armed, by name, for the device's screen and hologram.
var _spawn_pick_name := ""


func multi_held() -> bool:
	return _multi_held


func multi_open() -> bool:
	return _multi_open


# hot-script: builds once, when the selector opens over a gun
## The borrowed bracelet, when a zee gun owns the view model. The selector itself (press, hover, pick, release) is native.
func _make_multi_temp() -> Node3D:
	_multi_temp = PlaylotMultiDevice.make(camera, PlaylotViewGrip.available() and view_arms is GSPlayerViewArms)
	_multi_temp.call(&"set_modes", multi_modes())
	return _multi_temp


## Builds once when a player's wrist first needs a device.
func _make_multi_mount(who: PlaylotPlayer) -> void:
	if who.character == null:
		return
	var figure := who.character.figure()
	if figure == null:
		return
	var mount := PlaylotMultiMount.mount(figure, String(who.name))
	if mount == null:
		return
	var device := PlaylotMultiDevice.make(null)
	device.call(&"set_modes", multi_modes())
	mount.add_child(device)
	who.multi_device = device
	who.multi_mount_fire = who.multi_fire


# hot-script: runs when a menu takes or gives back the input, never per tick
func _suspend_input(blocked: bool) -> void:
	if blocked:
		_release_held()
	super(blocked)


# hot-script: runs once when a menu or focus change takes the input, never per tick
## A menu, chat or another window eats the button's release, so what is held is let go here or it stays down (fire behind the menu).
func _release_held() -> void:
	_aiming = false
	_rotating = false
	_multi_cancel()
	_primary_up()
	_secondary_up()
	_set_reload(false)


# hot-script: runs once when a menu or focus change takes the input, never per tick
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_release_held()
		# No key-up arrives after an alt-tab; release() leaves a right-clicked board up.
		if game_menu != null:
			game_menu.scoreboard.release()


func open_spawn_menu() -> void:
	if screens.is_open(menu.screen_id()):
		return
	_primary_up()
	_secondary_up()
	_rotating = false
	menu.selected = selected_prop
	menu.tool = tool
	screens.push(menu.screen_id())
	_menu_pinned = true


## "Spawn with multi-tool" on a Q menu card: spawn mode in hand with [param item_id] armed, menu closed.
func _on_multi_spawn_chosen(kind: String, item_id: StringName) -> void:
	if not PlaylotMultitool.PICK_KINDS.has(kind) or item_id == &"":
		GSLog.warn("playlot.client", "spawn mode was asked for something it cannot put down", {"kind": kind, "id": String(item_id)})
		return
	if kind == "prop":
		selected_prop = item_id
	_set_tool(&"spawn")
	if tool != &"spawn":
		return
	var picked := PlaylotMultitool.pick(kind, String(item_id))
	if bridge != null:
		bridge.ask_multi_spawn(kind, item_id)
	elif weapon != null:
		weapon.armed = picked
	_spawn_pick_name = _pick_name(kind, item_id)
	if toy_view != null and is_instance_valid(toy_view):
		toy_view.call(&"set_pick", _spawn_pick_name)
	if menu != null and screens != null and screens.is_open(menu.screen_id()):
		screens.pop(menu.screen_id())
	_menu_pinned = false


func _pick_name(kind: String, item_id: StringName) -> String:
	match kind:
		"prop":
			var def: GSPropDef = playlot.props.catalogue.get_prop(item_id) if playlot.props.catalogue != null else null
			return def.name_or_id() if def != null else String(item_id)
		"weapon":
			var weapon_def := playlot.weapon_def(item_id)
			return weapon_def.name_or_id() if weapon_def != null else String(item_id)
		"addon":
			for row in (menu.addon_items if menu != null else []):
				if str((row as Dictionary).get("key", "")) == String(item_id):
					return str((row as Dictionary).get("label", item_id))
	return String(item_id)
