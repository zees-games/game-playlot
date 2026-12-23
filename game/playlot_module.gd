extends "playlot_module_build.gd"

const PlaylotAvatarLibrary := preload("playlot_avatar_library.gd")
const PlaylotLateArt := preload("playlot_late_art.gd")
const PgData := preload("../maps/pg_data.gd")
## Binds a [Playlot] to a [GSServer]: the console commands an operator and an admin type.
##
## The only file in the project that names gs-server; a game wanting a dedicated server writes
## this one file. Zone commands: stand on one corner, run the command, stand on the other, run it again.
##
## [codeblock]
## server.modules.load_module("res://game/playlot_module.gd")
## [/codeblock]

## The switch back to the script for gs-props' pane impact sweep, in GSGameNativeCvars' row shape: gs-game has it from API 69,
## this row binds it on an older gs-game. Drop it once requires.floor.json asks gs_game 69.
const PANES_NATIVE := ["props_native_panes", "res://addons/gs_props/runtime/gs_prop_pane_impacts.gd", "native_enabled",
	"1: fast props and players are swept against a map's glass in gs-sim when its library is installed (the same hits to the bit); 0: in script. Without the library it is script either way"]


func _module_version() -> String:
	return "0.1.0"


## The custom maps delivered beside this game: every pack its descriptor names, read for a `maps/` directory
## where it is mounted. Duck-typed, so a gs-server without the field offers the built-in maps.
func _add_delivered_maps() -> void:
	var games: Object = server.get("games") if server != null else null
	if games == null:
		return
	var keys := PackedStringArray()
	for method in ["current_dependencies", "current_server_dependencies"]:
		if games.has_method(method):
			keys.append_array(games.call(method))
	for key in keys:
		var _added := game.add_map_pack(key)


## The fc-weapons groups a joining client downloads before it starts; one with zee-gs-weapons fetches the rest as it plays (PlaylotLateArt).
func addon_groups() -> Dictionary[String, Array]:
	return PlaylotLateArt.join_groups()


func _module_description() -> String:
	return "A sandbox: maps, props, tools and toys."


func _module_author() -> String:
	return "dot"


func _module_load() -> GSResult:
	game = GSRegistry.get_node_service(Playlot.SERVICE) as Playlot

	if game == null:
		# Refuse: a module that loaded and did nothing accepts players into no game.
		return GSResult.fail(
			GSError.CODE_STATE,
			"No Playlot is registered. Create one before loading this module."
		)

	game.noclip_policy = _session_may_noclip
	# GameSpice Game's switches for the addons' native fast paths (bot_native*, motor_native*, ragdoll_native, net_pack_native,
	# props_native_panes from API 69).
	var _native := GSGameNativeCvars.register(add_cvar)
	if GSAddonApi.build_level("gs_game") < 69:
		var _panes_native := GSGameNativeCvars.register_one(add_cvar, PANES_NATIVE, GSConVar.FLAG_ARCHIVE)
	_add_delivered_maps()
	var netted := _build_netcode()

	if not netted.ok:
		return netted

	var extras := _build_extras()

	if not extras.ok:
		return extras

	# Who people are and what they wear. Never fatal: a server with no identity stack is a
	# server where everybody wears the stock look, which is a configuration.
	var dressed: GSResult = await _build_identity()
	if not dressed.ok:
		GSLog.result(CHANNEL, "the identity layer", dressed)

	_register_commands()
	_register_map_commands()
	_register_addon_cvars()

	_bind_limits()
	_bind_slots()
	_bind_pickup()
	_bind_creative()
	_bind_props_feel()
	var blocked := _bind_noblock()
	if not blocked.ok:
		return blocked
	_bind_config()

	server.client_disconnected.connect(_on_client_disconnected)
	game.maps.map_over.connect(_on_map_over)
	game.run_filed.connect(_on_run_filed)

	hook_post("client_spawn", _on_client_spawn)

	# gs-server's own chat is cancelled here, not listened to: [GSChatRouter] has the rules, and both
	# running would leak admin chat. Only a pre-hook can cancel; handle_message broadcasts on return.
	hook_pre("player_chat", _on_player_chat)

	# gs-chat makes the join and leave notices now, so gs-server's would be a second one
	# on a second path.
	if server.chat != null:
		server.chat.announce_joins = false

	# A headless server restarts itself for a new version of a delivered pack; GSGameModule's games get this from their base.
	var _updater := GSGameModule.start_auto_update(server)
	_build_query_provider()

	game.maps.changed.connect(_report_map)
	_report_map(game.maps.current)

	log_info("playlot loaded", {
		"map": String(game.maps.current.id) if game.maps.current != null else "-",
		"tick_rate": game.tick_rate,
	})

	return GSResult.success(null)


## Spawn and style, props, and the commands of the addons an operator turns on.
func _register_commands() -> void:
	# --- Spawn and style ---------------------------------------------------
	add_command(
		"pg_restart", _cmd_restart,
		"Put yourself back at the map's spawn", ""
	).with_chat()
	add_command(
		"pg_style", _cmd_style,
		"List the styles, or switch to one", ""
	).with_chat()
	# The run timer's commands (pg_timer, pg_track, pg_top, pg_cp, pg_tp, pg_cp_clear) belong to
	# `game/hooks/pg_timer`, which registers them only when gs-timer is present.
	if game.run_timer != null and game.run_timer.has_method("bind_commands"):
		game.run_timer.call("bind_commands", add_command, _target)

	# --- Props -------------------------------------------------------------
	add_command("pg_prop", _cmd_prop, "Spawn a prop in front of you", "").with_chat()
	add_command("pg_undo", _cmd_undo, "Remove the last prop you spawned", "").with_chat()
	add_command("pg_save", _cmd_save, "Save everything you have built: pg_save <name>", "").with_chat()
	add_command("pg_load", _cmd_load, "Put a saved build down in front of you: pg_load <name>", "").with_chat()
	add_command("pg_builds", _cmd_builds, "List your saved builds", "").with_chat()
	add_command("pg_build_delete", _cmd_build_delete, "Delete a saved build: pg_build_delete <name>", "").with_chat()
	add_command(
		"pg_props_clear", _cmd_props_clear,
		"Remove every prop, or one player's",
		GSAdminFlags.GENERIC
	).with_chat()

	add_command("pg_status", _cmd_status, "What this server is doing", "").with_chat()
	_register_addon_commands()


## Maps: `map`, `maps` and `mapinfo` and the rotation file.
func _register_map_commands() -> void:
	# `.with_chat()` makes a command typable from chat whatever `sv_chat_commands` says; these survive an
	# operator turning it off, and the map commands below rely on the flag.

	# Maps: `map`, `maps` and `mapinfo` come from gs-map. `install_with` rather than `install`, because
	# `Playlot.change_map` resets the props, NPCs and run timer before it touches the session.
	# `allow_chat_change` is on: a map change destroys no ranked run here.
	var _rotation := game.load_rotation()
	add_cvar(
		"sv_map_rotation_file", game.config.map_rotation_file,
		"maps.yml: the maps that rotate, in named rotations. Unlisted maps stay installed."
	).changed.connect(
		func(_old: String, new_value: String) -> void:
			game.config.map_rotation_file = new_value.strip_edges()
			var _read := game.load_rotation()
	)

	var map_commands := GSMapCommands.new()
	map_commands.session = game.maps
	map_commands.change_fn = func(id: StringName) -> GSResult:
		return await game.change_map(id)
	map_commands.allow_chat_change = true
	map_commands.player_count_fn = func() -> int:
		return game.players.size()
	map_commands.rotation_file_fn = func() -> GSMapRotationFile:
		return game.rotation_file
	map_commands.spec_fn = game.rotation_commands
	map_commands.bind(self)

	bind_map_commands(add_command)


## The cvars the addons' rule sets bind, and the Workbench sets over them.
func _register_addon_cvars() -> void:
	# The tick rate is gs-server's `sv_tickrate`, not duplicated: a second cvar could disagree with the engine's.
	add_cvar(
		"pg_map_seconds",
		str(int(game.maps.time_limit.duration)),
		"Seconds a map runs before the next one is chosen. 0 disables it."
	)
	# Read at each map build, so a change shows from the next map (offline and listen servers build here).
	add_cvar(
		"cl_liquid_merge", "1" if PgData.liquid_merge else "0",
		"1 folds a map's water, lava and foliage volumes into one mesh per look per 64 m cell; 0 draws one per box",
		GSConVar.FLAG_ARCHIVE
	).changed.connect(
		func(_old: String, new_value: String) -> void:
			PgData.liquid_merge = new_value.strip_edges() != "0"
	)
	# Read at each map build too. The same shapes either way, so a server and its clients may differ.
	add_cvar(
		"pl_box_batch", "1" if PgData.box_batch else "0",
		"1 puts a map's plain boxes on a few shared bodies per 64 m cell (256 shapes each); 0 builds one body per box",
		GSConVar.FLAG_ARCHIVE
	).changed.connect(
		func(_old: String, new_value: String) -> void:
			PgData.box_batch = new_value.strip_edges() != "0"
	)

	# Every NPC's reaction time and how good it is, over the character its kind was given.
	# NOTIFY, because players should know the NPCs just got harder.
	game.npc_skill.bind_cvars(add_cvar, GSConVar.FLAG_NOTIFY)

	# Thrown grenades: fc_weapons' sv_grenade_* set (bounce, friction, flash, smoke and fire times).
	var _grenades := game.grenade_rules.bind_cvars(add_cvar, GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY)
	# Dead bodies: gs-player-char's sv_ragdoll* set. The server only picks each death's
	# reaction from them; REPLICATED, because the clients draw the bodies.
	var _ragdolls := game.ragdoll_rules.bind_cvars(
		add_cvar, GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED
	)
	var _drops = game.weapon_layer.bind_cvars(add_cvar)
	# The map's toys: gs-props' sv_toys* set. REPLICATED, because a client hides the toys the
	# server took away and draws the rest.
	var _toys := game.toy_rules.bind_cvars(
		add_cvar, GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED
	)
	# Aim down sights: the numbers the simulation reads cross as one JSON cvar, `zee_ads_rules`.
	if game.ads_rules != null:
		var _ads: Variant = game.ads_rules.call(&"bind_cvars",
			add_cvar, GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED
		)

	# gs-player-controller's mp_forceview (view mode) and mp_solidplayers (players block each other),
	# REPLICATED: the client places its camera under the first and predicts its player under the second.
	var _views := game.view_rules.bind_cvars(
		add_cvar, GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED
	)
	# sv_mobile_*, sv_aim_assist*, sv_autofire*: gs-mobile's touch controls.
	var _mobile := game.mobile_rules.bind_cvars(
		add_cvar, GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED
	)
	var _bodies := game.body_rules.bind_cvars(
		add_cvar, GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED
	)

	var _ambient := game.ambient_rules.bind_cvars(
		add_cvar, GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED,
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY
	)
	_add_avatar_library_cvars()
	# The Workbench started with the netcode, before these addon cvars existed: list their sets now.
	var _addon_sets := PlaylotWorkbenchSets.add_cvar_sets(workbench, console, game.profiles.runtime)


## The commands of the addons an operator turns on.
func _register_addon_commands() -> void:
	add_command(
		"pg_services", _cmd_services,
		"Show chat, voice and moderation", GSAdminFlags.GENERIC
	)
	add_command(
		"pg_arena", _cmd_arena,
		"pg_arena [on|off] — health, weapons that hurt, and a round",
		GSAdminFlags.CHANGEMAP
	)
	add_command(
		"pg_waves", _cmd_waves,
		"pg_waves [on|off|clear] — NPCs the server releases",
		GSAdminFlags.CHANGEMAP
	)
	# No flag: this is a player command rather than an administrative one, and
	# `_on_chat_command` routes `!pg_spec` through the console like every other.
	add_command(
		"pg_spec", _cmd_spec,
		"pg_spec [player|off|next] — watch somebody else", ""
	).with_chat()
	add_command(
		"pg_shop", _cmd_shop,
		"pg_shop [on|off|prices] — a price list over the spawn menu",
		GSAdminFlags.CHANGEMAP
	)
	add_command(
		"pg_credits", _cmd_credits,
		"pg_credits [player] [+amount] — what somebody has, and giving them some",
		GSAdminFlags.CHANGEMAP
	)
	add_command(
		"pg_give", _cmd_give,
		"pg_give <player> <prop> [count] — put something in somebody's bag",
		GSAdminFlags.CHANGEMAP
	)
	add_command(
		"pg_inv", _cmd_inv,
		"pg_inv <player> — what somebody is carrying", GSAdminFlags.GENERIC
	)
	add_command(
		"pg_achievements", _cmd_achievements,
		"pg_achievements [player] — what somebody has earned", ""
	).with_chat()
	# MUTE rather than BAN: quieting somebody and removing them are different powers, and
	# gs-server's own flags are what distinguish them.
	add_command(
		"pg_gag", _cmd_gag, "pg_gag <who> <seconds> [reason]", GSAdminFlags.MUTE
	).with_chat()
	add_command(
		"pg_mute", _cmd_mute, "pg_mute <who> <seconds> [reason]", GSAdminFlags.MUTE
	).with_chat()


## `sv_avatar_app_id`: this game's app id on Gamespice, sent on every avatar library call (0 = not set, calls refused).
## `sv_avatar_loadout_max_entries` / `sv_avatar_loadout_max_per_kind`: how many entries one loadout message carries and
## how many equipped actions of a kind the server accepts; 0 = unlimited, over it is refused, never trimmed.
func _add_avatar_library_cvars() -> void:
	add_cvar("sv_avatar_app_id", str(PlaylotAvatarLibrary.app_id),
		"Playlot's app id on Gamespice, sent on every avatar library call (0 = not set)",
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			PlaylotAvatarLibrary.app_id = int(new_value.to_float()))
	add_cvar("sv_avatar_loadout_max_entries", "0",
		"Most entries one avatar loadout message carries (0 = unlimited); over it the loadout is refused, never trimmed",
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			var _r := PlaylotAvatarLibrary.apply_loadout_limits(int(new_value.to_float()), GSGameAvatarLoadouts.max_per_kind))
	add_cvar("sv_avatar_loadout_max_per_kind", "0",
		"Most equipped emotes, poses or gestures of one kind the server accepts (0 = unlimited); over it the read is refused",
		GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			var _r := PlaylotAvatarLibrary.apply_loadout_limits(GSGameAvatarLoadoutMessage.max_entries, int(new_value.to_float())))
