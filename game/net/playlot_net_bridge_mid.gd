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


## Tells one player what their tool gun has selected. The prop is named by the net id it
## replicates under, so the client can find its own mirror of it.
func _tell_selection(session_id: int, report: Dictionary) -> void:
	var node: Variant = report.get("node")
	var net_id := net_id_of_node(node) if node is Node else 0
	_tell(peer_for_player(session_id), PlaylotEvents.Kind.SELECTION, PlaylotEvents.write_selection(
		net_id, str(report.get("name", "")), report.get("settings", {}), str(report.get("refused", ""))
	))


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


## The replicated multi-tool state follows `_tool_of`: a mode of the tool is its index, a zee gun is none.
func _sync_multi(session_id: int, id: StringName) -> void:
	var player: PlaylotPlayer = game.players.get(id)
	if player != null:
		player.multi_mode = PlaylotMultitool.index_of(_tool_of.get(session_id, &""))


func _select_tool(session_id: int, id: StringName, tool_id: StringName) -> void:
	if not game.players.has(id):
		return
	if tool_id != &"phys" and tool_id != &"grav":
		return

	# Whatever the old tool was holding is let go. A player who swaps to the gravity gun
	# with a crate on the end of the physics gun would otherwise leave it hanging in the
	# air, owned by a tool they are no longer using and released by nothing.
	var player: PlaylotPlayer = game.players.get(id)
	if player != null:
		game.phys_gun_release(player)
		player.grav_gun.drop()
		PlaylotZee.disarm(player)
	_drop_toy(session_id)

	_tool_of[session_id] = tool_id
	_sync_multi(session_id, id)
	_broadcast(PlaylotEvents.Kind.WEAPON, PlaylotEvents.write_weapon(session_id, tool_id))


## The local thrower's own launches, flown now; [method _apply_projectile] adopts them when
## the server's launch arrives. Returns how many.
func predict_launches(outcome: GSWeaponOutcome, owner_body: Node = null) -> int:
	if game.projectiles == null or game.projectiles.authority or outcome == null:
		return 0

	var rid := (owner_body as CollisionObject3D).get_rid() if owner_body is CollisionObject3D else RID()

	for spawn: GSWeaponSpawn in outcome.spawns:
		var _f: Variant = game.projectiles.predict(spawn, _player_key(local_player_id), rid)

	return outcome.spawns.size()


func _on_ride_entered(
	vehicle: GSVehicleInstance, rider_id: StringName, seat: GSVehicleSeat
) -> void:
	announce_seat(vehicle, rider_id, seat, true)


func _on_ride_exited(
	vehicle: GSVehicleInstance,
	rider_id: StringName,
	seat: GSVehicleSeat,
	_at: Vector3
) -> void:
	announce_seat(vehicle, rider_id, seat, false)
