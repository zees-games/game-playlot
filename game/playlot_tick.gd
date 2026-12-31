extends "playlot_panes.gd"

const PlaylotPlayers := preload("playlot_players_native.gd")

## Reused per-tick buffers; none escapes the function that fills it.
## Asked by [method _liquid_tick]'s library call for a material's surface.
var _surface_of: Callable = func(material: Variant) -> Variant: return PlaylotMaterials.surface(String(material))
var _gravity: float = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
## Whether a newcomer's flashlight starts on, asked by [method _advance_flashlights].
var _flashlight_starts: Callable = func() -> bool: return PlaylotFlashlight.starts_on(flashlight_conf(), flashlight_map_id())

func _ready() -> void:
	if config == null:
		config = PlaylotConfig.new()
	if not body_rules.changed.is_connected(_on_body_rules_changed):
		body_rules.changed.connect(_on_body_rules_changed)

	# Layered before anything reads it: a file, cfg/ yml, the environment, then argv. Strict
	# (a typo or bad value stops the boot) on a dedicated or headless server.
	config_binder = PlaylotConfig.make_binder(config, config_file)
	var loaded := config_binder.load_layers()

	if not loaded.ok:
		GSGameConfigBinder.fail_boot(get_tree(), loaded)
		return

	authoritative = config.authoritative
	# The default records folder had the old Playlot name; adopt it once.
	if authoritative:
		var records := PlaylotUserFiles.resolve(config.records_directory)
		if records != config.records_directory:
			config.records_directory = records
	tick_rate = _resolve_tick_rate()

	GSLog.info(CHANNEL, "playlot starting", {
		"config": config.describe_summary(),
		"tick_rate": tick_rate,
		"authoritative": authoritative,
	})

	GSRegistry.register(GSRegistry.scoped_name(SERVICE, service_scope), self)

	world = Node3D.new()
	world.name = "World"
	add_child(world)

	weapons = PlaylotWeapons.built_in()
	# zee-gs-weapons after the toys, so the menu's first weapons are still this game's own.
	weapons.append_array(PlaylotZee.defs())

	_build_styles()
	_build_leaderboards()
	_build_props()
	_build_inventory()
	_build_vehicles()
	_build_npc_senses()
	_build_npc_world()
	_build_maps()
	weapon_layer = preload("playlot_weapon_layer.gd").new()
	weapon_layer.setup(self)
	_build_player_stack()
	_build_addons()

	# A run timer's records keyed the old way are moved aside before the first map. The
	# timer's own business, here only because it has to come before `change_map`.
	if authoritative and run_timer != null:
		await run_timer.call("retire_legacy_records")

	# Physics ticks drive everything. Not _process: a timer sampled per frame counts
	# a different number of ticks on a 144 Hz monitor than on a 60 Hz one, and the
	# player's time then depends on their hardware.
	set_physics_process(true)

	var first := config.initial_map
	var asked := solo_start_map()
	if authoritative and asked != &"" and maps.catalogue.get_map(asked) != null:
		first = asked
	elif asked != &"":
		GSLog.warn(CHANNEL, "the shell's start map is not one this game has; the usual first map", {"map": asked})

	if first != &"":
		var started: GSResult = await change_map(first)
		GSLog.result(CHANNEL, "loading the first map", started)

	booted = true
	ready_for_players.emit()


## Runs a menu entry an addon registered, as [param player_id] looking at [param at].
func activate_addon_item(
	key: String, player_id: int = 0, at: Vector3 = Vector3.ZERO, who: StringName = &""
) -> GSResult:
	if addons == null:
		return GSResult.fail(GSError.CODE_STATE, "the addons are not built yet")

	if not authoritative:
		return GSResult.fail(GSError.CODE_FORBIDDEN, "only the authority starts an addon item")

	var ctx := PlaylotAddons.Context.new()
	ctx.authoritative = true
	ctx.world = world
	ctx.player_id = player_id
	ctx.at = at
	ctx.game = self
	ctx.who = who
	return addons.activate(key, ctx)


## The library's half of the tick, for the entities.
func tick_native() -> PlaylotNativeTick:
	return _tick_native


## Puts the whole game on a tick rate decided elsewhere (a server's `sv_tickrate`, reaching a client through HELLO). Every player's
## controller moves with it, not just the loop: a controller keeps its own rate, and a mismatch is correct on one's own screen and wrong everywhere else.
## The tick accessor `FcGame` and `AirdriftGame` also have, so a layer ticked from the module need not reach past the underscore of `_tick`.
func current_tick() -> int:
	return _tick


func set_tick_rate(rate: int) -> bool:
	if rate <= 0 or rate == tick_rate:
		return false

	tick_rate = rate

	# The run timer is told, because two copies of this number that disagree is the
	# failure the whole method exists to prevent.
	if run_timer != null:
		run_timer.call("set_tick_rate", rate)

	for id in players:
		(players[id] as PlaylotPlayer).tick_rate = tick_rate

	GSLog.info(CHANNEL, "tick rate adopted", {"tick_rate": tick_rate})
	return true


## The water step's volume of one prop, m3.
func _volume_of(prop: GSPropInstance) -> float:
	return _tick_native.volume_of(prop)


func register_waypoint(entity: Node) -> void:
	if not waypoints.has(entity):
		waypoints.append(entity)


## The waypoint of [param owner]'s nearest to [param at] within [param radius] metres, or
## null. By owner, because two builders in one sandbox each laying a patrol would otherwise
## send one's soldiers along the other's route.
func nearest_waypoint(owner: StringName, at: Vector3, radius: float = 80.0) -> Node3D:
	var best: Node3D = null
	var best_d := radius

	for point in waypoints:
		if not is_instance_valid(point):
			continue

		var node := point as Node3D
		var instance: Variant = point.get("instance")

		if instance == null or (instance as GSPropInstance).owner_id != owner:
			continue

		var d := node.global_position.distance_to(at)

		if d < best_d:
			best_d = d
			best = node

	return best


func register_armed_npc(entity: Node) -> void:
	if not armed_npcs.has(entity):
		armed_npcs.append(entity)
	if entity is Node3D:
		_armed_by_id[npc_id_of(entity)] = entity


## The candidate id an armed NPC is known by: `n` and its instance id.
static func npc_id_of(entity: Node) -> StringName:
	if not entity.has_meta(&"pg_npc_id"):
		entity.set_meta(&"pg_npc_id", StringName(String.num_int64(entity.get_instance_id()).insert(0, "n")))
	return entity.get_meta(&"pg_npc_id")


## The armed NPC a candidate id names, or null.
func armed_npc(id: StringName) -> Node3D:
	var known: Variant = _armed_by_id.get(id)
	if is_instance_valid(known):
		return known
	for entity in armed_npcs:
		if is_instance_valid(entity) and npc_id_of(entity) == id:
			return entity
	return null


## Where a perception candidate is: a player's chest or an armed NPC's.
func candidate_position(id: StringName, fallback: Vector3 = Vector3.ZERO) -> Vector3:
	var player: Variant = players.get(id)

	if player is Node3D:
		return (player as Node3D).global_position + Vector3.UP * 0.9

	var npc := armed_npc(id)
	return npc.global_position + Vector3.UP * 0.4 if npc != null else fallback


## How a dead NPC's body falls (a sandbox soldier, a wave): the reaction rule over the server's `sv_ragdoll_reactions`, pushed away
## from [param by] when that is a player, from [method next_seed]. Kept as `pg_death` for the bridge, which sends it with the PROP_GONE;
## every client copies a ragdoll from the figure it drew.
func decide_npc_death(body: Node3D, by: StringName, damage: float = 0.0) -> GSPlayerDeath:
	if body == null:
		return null
	var direction := Vector3.ZERO
	var killer: PlaylotPlayer = players.get(by, null)
	if killer != null and killer.controller != null:
		direction = body.global_position - killer.controller.state.position
		direction.y = 0.0
	var death := GSPlayerDeath.decide(
		ragdoll_rules.reactions(), false, damage, direction, next_seed(&"npc_death")
	)
	body.set_meta(&"pg_death", death)
	return death


## The combat entity id an armed NPC shoots as. Its candidate id's number: unique, stable
## for its life, and never a player's session id because those are small.
func npc_entity_id(entity: Node) -> int:
	return entity.get_instance_id()


## The player's motor mask under `mp_solidplayers`, and the standing hull the others stop at (a player's body has no shape of its
## own): with the rule on, somebody walking into you stops at your shoulder. Through `apply_to`, which goes through `set_collision_mask`
## (a style does not undo it) and makes the players' layer one a player may walk out of.
func _apply_body_mask(player: PlaylotPlayer) -> void:
	if player_stack == null or player == null or player.controller == null:
		return
	var layout: GSPhysicsLayout = player_stack.physics.layout if player_stack.physics != null else null
	var players_layer := layout.layer_mask(&"player") if layout != null else 0
	body_rules.apply_to(player.controller, player_stack.player_collision_mask(), players_layer)
	var tunables := player.controller.tunables
	if player.zee_rig != null and is_instance_valid(player.zee_rig):
		player.zee_rig.set("wall_extra_mask", tunables.collision_mask)
	body_rules.apply_hull(player, tunables.stand_height, tunables.radius)


## `mp_solidplayers` changed: every player's mask and hull now.
func _on_body_rules_changed() -> void:
	for id in players:
		_apply_body_mask(players[id] as PlaylotPlayer)
	apply_pass_through()


## Hands every controller the bodies it passes through under `block_rules` (teammates and
## `!noblock` requests); the same call on every machine, or a client predicts a wall.
func apply_pass_through() -> void:
	var entries := {}
	for id: Variant in players:
		var who := players[id] as PlaylotPlayer
		if who != null and who.controller != null:
			entries[id] = {"body": who, "controller": who.controller}
	body_rules.apply_exceptions(entries)


## The flashlight config, made on first use.
func flashlight_conf() -> GSFlashlightConfig:
	if flashlight_config == null:
		flashlight_config = PlaylotFlashlight.make_config()
		flashlight_binder = PlaylotFlashlight.make_binder(flashlight_config)
		GSLog.result(CHANNEL, "flashlight config", flashlight_binder.load_layers())
	return flashlight_config


## The map id the light rules are asked about.
func flashlight_map_id() -> String:
	return String(maps.current.id) if maps != null and maps.current != null else ""


## A player who is up switches their light. Refused while downed or watching, and where the config disallows it. Server side.
func toggle_flashlight(id: StringName) -> bool:
	var body := players.get(id) as PlaylotPlayer

	if body == null or body.downed \
			or (player_stack != null and player_stack.spectate != null and player_stack.spectate.is_spectating(String(id))) \
			or not GSFlashlightRules.allowed_on(flashlight_conf(), flashlight_map_id()):
		return false

	body.flashlight = not body.flashlight
	return true


## What [param player_id] wants their NPCs to carry, or [param fallback].
func npc_weapon_for(player_id: StringName, fallback: StringName = &"") -> StringName:
	var chosen: Variant = npc_weapon_choice.get(player_id, null)

	if chosen == null or StringName(str(chosen)) == &"":
		return fallback

	return StringName(str(chosen))
