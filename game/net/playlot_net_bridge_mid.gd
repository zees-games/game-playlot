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
		inventory_net.notice_fn = tell_notice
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


## The local thrower's own launches, flown now; [method _apply_projectile] adopts them when
## the server's launch arrives. Returns how many.
func predict_launches(outcome: GSWeaponOutcome, owner_body: Node = null) -> int:
	if game.projectiles == null or game.projectiles.authority or outcome == null:
		return 0

	var rid := (owner_body as CollisionObject3D).get_rid() if owner_body is CollisionObject3D else RID()

	return game.projectiles.predict_all(outcome.spawns, _player_key(local_player_id), rid)


