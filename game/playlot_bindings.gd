extends RefCounted

## Every key this game reads, as one gs-menu [GSMenuBindings] table: the action, the setting
## that stores it, the words a player sees, the default, and the card it goes on.
##
## [b]A table, because four things read it and they must never disagree:[/b] the client
## matches events against the actions, the settings document stores one binding per row
## ([method GSMenuBindings.add_to_schema], from [method PlaylotPresentation.schema]), the
## Escape menu's Controls page draws a key button per row, and the help screen (H) lists
## them with the key each is on now. Until 2026-10-11 every one of these was a keycode in
## `PlaylotClient._unhandled_input`, which no page could show or move.
##
## [b]R is two things on purpose, so it is one row.[/b] With a gun in hand (the tool gun
## counts) it reloads, otherwise it unfreezes everything you own; two rows on one default
## would be a conflict the table's swap cannot finish.
##
## [b]Escape is in no row[/b]: it is the menu, and how a browser lets go of the pointer.

const SPAWN := &"pg_spawn"
const SPAWN_MENU := &"pg_spawn_menu"
const UNDO := &"pg_undo"
const ROTATE := &"pg_rotate"
const RELOAD := &"pg_reload"
const VEHICLE := &"pg_vehicle"
## Throws the zee gun in hand (`sv_weapon_drop_key`). H is help, Q the menu.
const DROP_WEAPON := &"pg_drop_weapon"
const PHYS_GUN := &"pg_phys_gun"
const GRAV_GUN := &"pg_grav_gun"
const WEAPONS := &"pg_weapons"
## Down a zee gun's sights while held (right mouse, the family's Aim row). With a tool or a toy
## in hand the right button is still its secondary (freeze, pull, a mode's second button).
const AIM := &"pg_aim"
## A zee gun's quick melee, which was its right button until the button aimed: the middle one.
const BASH := &"pg_bash"
## M is gs-menu's map menu (`gs_menu_maps`): the map list solo, the server's (a change or a
## vote) online. Kept on `bind_map`, the setting it was stored under, so a key a player moved
## stays moved.
const MAP := &"gs_menu_maps"
const VOICE_GAG := &"voice_gag"
const VOICE_MUTE := &"voice_mute"
const VIEW := &"pg_view"
## The flashlight, on and off, for everybody who is up. F is use.
const FLASHLIGHT := &"pg_flashlight"
## The admin workbench (live NPC and weapon profile edits); only an admin is let in.
const PROFILES := &"pg_profiles"
## Staff: shows the map's spawn points and links, and the second key opens the one you look at.
## The shared map editor action (gs-menu API 29): F9 by default, the key GSGameMapEditMode uses in other games. Here it opens the F7/F8 spawn editor.
const MAP_EDIT := GSMenuBindings.MAP_EDIT_ACTION
const MAP_EDIT_PICK := &"pg_map_edit_pick"
const SCOREBOARD := &"pg_scoreboard"
## The chat box's own actions (`PlaylotPresentation`'s `GSChatWindow`).
const CHAT := &"playlot_chat"
const CHAT_NEAR := &"playlot_chat_near"


static func make() -> GSMenuBindings:
	var keys := GSMenuBindings.new()
	keys.add_movement()

	keys.add(SPAWN_MENU, &"bind_spawn_menu", "Spawn menu (hold, or press to pin it open)", "Q", "Building")
	keys.add(SPAWN, &"bind_spawn", "Spawn what is armed", "E", "Building")
	keys.add(UNDO, &"bind_undo", "Undo your last spawn", "Z", "Building")
	keys.add(ROTATE, &"bind_rotate", "Turn the held prop with the mouse (hold)", "Shift", "Building")
	keys.add(RELOAD, &"bind_reload", "Tap: reload a gun, or unfreeze everything yours. Hold: the multi-tool mode selector", "R", "Building")

	keys.add(PHYS_GUN, &"bind_phys_gun", "Physics gun", "1", "Tools")
	keys.add(GRAV_GUN, &"bind_grav_gun", "Gravity gun", "2", "Tools")
	keys.add(WEAPONS, &"bind_weapons", "Next weapon", "3", "Tools")
	# The wheel cycles tools (gs-menu API 10); a held prop keeps it for push and pull.
	keys.add_wheel_weapons(GSMenuBindings.WEAPON_PREVIOUS_ACTION, GSMenuBindings.WEAPON_NEXT_ACTION, "Tools")
	keys.add(VEHICLE, &"bind_vehicle", "Use what you look at, or get in or out of a vehicle", "F", "Tools")
	keys.add(DROP_WEAPON, &"bind_drop_weapon", "Throw the gun in your hands", "O", "Tools")
	keys.add(AIM, &"bind_aim", "Aim down a gun's sights (hold)", "Mouse 2", "Tools")
	keys.add(BASH, &"bind_bash", "A gun's quick melee", "Mouse 3", "Tools")

	keys.add(FLASHLIGHT, &"bind_flashlight", "Flashlight", "T", "Tools")

	keys.add(VIEW, &"bind_view", "First or third person", "F5", "General")
	keys.add(PROFILES, &"bind_profiles", "Profile workbench (admins): edit NPCs and weapons live", "F6", "General")
	var _edit := keys.add_map_edit("General")
	keys.add(MAP_EDIT_PICK, &"bind_map_edit_pick", "Map editor (staff): edit the spawn point you look at", "F8", "General")
	keys.add(MAP, &"bind_map", "Change map", "M", "General")
	keys.add(SCOREBOARD, &"bind_scoreboard", "Scoreboard (hold)", "Tab", "General")
	# The chat keys keep the settings they were stored under before this table existed
	# (declared in `PlaylotPresentation.schema`, per ACCOUNT, applied there as well).
	keys.add(CHAT, &"chat_open_key", "Chat", "Y", "General", GSSettingsDef.Scope.ACCOUNT)
	keys.add(CHAT_NEAR, &"chat_near_key", "Chat with nearby players", "U", "General", GSSettingsDef.Scope.ACCOUNT)
	# gs-voice's talk action (GSVoiceManager.TALK_ACTION).
	keys.add_voice("General", "K")
	# Look at a player and press (gs-game's GSGameClient): H is help.
	keys.add(VOICE_GAG, &"bind_voice_gag", "Look at a player: stop (or resume) hearing them", "J", "General")
	keys.add(VOICE_MUTE, &"bind_voice_mute", "Look at a player: mute (or unmute) their voice and chat", "L", "General")
	keys.add_help("General")
	# B is the arena's loadout (gs-menu's `gs_menu_loadout`), where the host has it (API 6).
	if GSAddonApi.build_level("gs_menu") >= 6 and keys.has_method(&"add_loadout"):
		var _l: Variant = keys.call(&"add_loadout", "General")
	return keys
