extends "playlot_net_bridge_base.gd"


## Builds the inventory's half of the wire, when the game has an inventory.
## Through [method _tell], never [method _broadcast]: [PlaylotInventoryNet] can reach ONE peer only.
func _attach_inventory() -> void:
	if game.inventory == null:
		return

	inventory_net = PlaylotInventoryNet.new()
	inventory_net.name = "Inventory"
	add_child(inventory_net)

	if net.is_server:
		inventory_net.bind_server(game.inventory)
		inventory_net.tell_fn = _inventory_tell
		inventory_net.notice_fn = func(peer_id: int, text: String) -> void:
			_tell(peer_id, PlaylotEvents.Kind.NOTICE,
				PlaylotEvents.write_notice(player_for_peer(peer_id), text))
		inventory_net.charge_fn = _charge
		inventory_net.bag_key_fn = inventory_key_fn
	else:
		inventory_net.bind_client(game.inventory)
		inventory_net.ask_fn = _inventory_ask
		inventory_net.refused.connect(func(reason: String) -> void:
			inventory_refused.emit(reason))


## Replicates everything [param spawner] spawns, as props are: a PROP event says what it is and a
## [PlaylotPropNet] moves it. Called by the module once the waves exist. Through the prop path,
## not a second one; the definition is found in [member npc_catalogue] when the prop catalogue lacks it.
func watch_npc_spawner(spawner: GSNpcSpawner, catalogue: GSNpcCatalogue) -> void:
	npc_catalogue = catalogue

	if spawner == null or net == null or not net.is_server:
		return

	spawner.spawned.connect(_on_npc_spawned)
	spawner.removed.connect(_on_npc_removed)
	# Before `removed`, while the body is there: how it falls, sent with the PROP_GONE.
	spawner.died.connect(func(npc: GSNpcInstance, by: StringName) -> void:
		var _fall := game.decide_npc_death(npc.node as Node3D, by, npc.def.max_health if npc.def != null else 0.0))


## Puts one of this player's saved builds down in front of them. Client side.
func ask_load_build(build_name: String) -> void:
	_ask(PlaylotEvents.Ask.ARM_PROP, PlaylotEvents.write_arm(
		PlaylotEvents.ARM_LOAD_BUILD, StringName(build_name)
	))


## Asks the server to start an addon's menu entry, [param key] being `addon/item`, with the
## point the player is looking at. Client side.
func ask_addon_item(key: String, at: Vector3) -> void:
	_ask(PlaylotEvents.Ask.ARM_PROP, PlaylotEvents.write_arm(
		PlaylotEvents.ARM_ADDON_ITEM, StringName(key), JSON.stringify([at.x, at.y, at.z])
	))


## A player's saved builds, to that player. Server side.
func send_builds(peer_id: int, list: Array) -> void:
	_tell(peer_id, PlaylotEvents.Kind.BUILDS, PlaylotEvents.write_builds(list))


## The local thrower's own launches, flown now; [method _apply_projectile] adopts them when
## the server's launch arrives. Returns how many.
func predict_launches(outcome: GSWeaponOutcome, owner_body: Node = null) -> int:
	if game.projectiles == null or game.projectiles.authority or outcome == null:
		return 0

	var rid := (owner_body as CollisionObject3D).get_rid() if owner_body is CollisionObject3D else RID()

	for spawn: GSWeaponSpawn in outcome.spawns:
		var _f: Variant = game.projectiles.predict(spawn, _player_key(local_player_id), rid)

	return outcome.spawns.size()


