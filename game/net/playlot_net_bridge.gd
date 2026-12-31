extends "playlot_net_bridge_ask.gd"

const PlaylotHullView := preload("playlot_hull_view.gd")

## Hands the connected players their commands and runs the tool in each hand.
static var _hands: RefCounted = GSNativeHooks.make(&"GSSimPlaylotHands", "connected players neither move nor use tools")



func attach(p_game: Playlot, p_net: GSNetManager, link_parent: Node) -> GSResult:
	if p_game == null or p_net == null or link_parent == null:
		return GSResult.fail(GSError.CODE_INVALID, "A bridge needs all three.")

	if p_game.authoritative != p_net.is_server:
		return GSResult.fail(
			GSError.CODE_STATE,
			"The game and the manager disagree about who is authoritative.",
			"game=%s net.is_server=%s" % [p_game.authoritative, p_net.is_server]
		)

	game = p_game
	net = p_net
	weapon_net.attach(self)
	game.hull_view = PlaylotHullView.new(game, self, net.is_server)
	_entities = Node.new()
	_entities.name = "Entities"
	add_child(_entities)

	# The styles' declared ordering, not a sort of the ids: StringNames compare by interned pointer,
	# so a sort gives two peers two tables and a style index that means a different style on each.
	_style_ids.assign(game.style_order)

	net.send_fn = _send

	var event := net.messages.register(
		PlaylotEvent.NAME, PlaylotEvent,
		GSNetMessage.Delivery.RELIABLE, GSNetMessage.Direction.TO_CLIENT
	)
	if not event.ok:
		return event
	var request := net.messages.register(
		PlaylotRequest.NAME, PlaylotRequest,
		GSNetMessage.Delivery.RELIABLE, GSNetMessage.Direction.TO_SERVER
	)
	if not request.ok:
		return request

	net.messages.on(PlaylotEvent.NAME, _on_event)
	net.messages.on(PlaylotRequest.NAME, _on_request)

	link = PlaylotNetLink.attached_to(link_parent, self, net.is_server)
	# Not parent.add_child: the link must sit under the server (RPC paths) yet die with this bridge;
	# a bare add_child left a second link after a module reload and renamed the live one.
	GSGameLink.attach(link, link_parent, self, PlaylotNetLink.NODE_NAME)

	_attach_inventory()

	# Both ends: a client game running its own loop would simulate the local player twice a tick.
	game.external_tick = true

	# The map's toys: the server's leave the registry before their nodes go and the new ones are
	# named; a client's mirrors stay registered and are handed this end's toys when they exist.
	if net.is_server:
		game.toys_clearing.connect(_release_toys)
	else:
		game.toys_clearing.connect(_unpair_toys)
		game.toys_built.connect(_pair_pending_toys)

	if net.is_server:
		game.player_added.connect(_on_player_added)
		game.player_removed.connect(_on_player_removed)
		game.props.spawned.connect(_on_prop_spawned)
		game.props.removed.connect(_on_prop_removed)
		game.props.refused.connect(_on_prop_refused)
		game.map_ready.connect(_on_map_ready)
		game.vehicles.ride.entered.connect(_on_ride_entered)
		game.vehicles.ride.exited.connect(_on_ride_exited)
		game.pickup.changed.connect(_on_pickup_changed)
		game.held_changed.connect(_on_held_changed)
		game.pane_broken.connect(_on_pane_broken)
		game.prop_shattered.connect(_on_shattered)
		game.movement_changed.connect(_on_movement_changed)
		game.addon_message.connect(func(addon: String, body: Dictionary) -> void:
			_broadcast(PlaylotEvents.Kind.ADDON, PlaylotEvents.write_addon(addon, body)))
		# To the one who hit, and nobody else: a confirmation is about what YOU did.
		game.hit_landed.connect(_on_hit_landed)
		game.weapon_picked_up.connect(_on_weapon_picked_up)

		_connect_projectiles()

		# A map loaded before the bridge was attached has its toys already.
		if game.toys != null:
			_register_toys()

	return GSResult.success(true)


func remove_peer(peer_id: int) -> void:
	_ready_unseated.erase(peer_id)

	if _player_of_peer.has(peer_id):
		remove_player(int(_player_of_peer[peer_id]))


## Removes a player whether or not a peer is behind it — a bot has none.
func remove_player(session_id: int) -> void:
	if not _behaviours.has(session_id):
		return

	var peer_id := peer_for_player(session_id)
	var was_ready := _ready_peers.has(peer_id)
	_player_of_peer.erase(peer_id)
	_peer_of_player.erase(session_id)
	_ready_peers.erase(peer_id)
	_tool_of.erase(session_id)
	held_props.erase(session_id)
	_prev_buttons.erase(session_id)
	_drop_toy(session_id)
	_armed_of.erase(session_id)
	_multi_pick_of.erase(session_id)

	# Released before the game is told, so _on_player_removed finds nothing and this stays the one
	# place a leaving player is announced.
	_release_entity(session_id)

	if inventory_net != null:
		inventory_net.release(peer_id, session_id)

	game.remove_player(_player_key(session_id))

	if net != null and peer_id > 0:
		# By whether gs-net has the peer, not `was_ready`: a real disconnect is already off the
		# ready set, and keying on it leaked every disconnected peer's buffers for the server's life.
		if net.peers().has(peer_id):
			net.remove_peer(peer_id)
		if net.interest != null:
			net.interest.forget_peer(peer_id)

	_broadcast(PlaylotEvents.Kind.LEAVE, PlaylotEvents.write_player(session_id))
	# Off the ready set by now, so the broadcast skipped them; a still-connected one is told, a
	# closed socket is not sent to (rpc_id would log an unknown peer).
	if was_ready and link != null and link.can_reach(peer_id):
		_tell(peer_id, PlaylotEvents.Kind.LEAVE, PlaylotEvents.write_player(session_id))
	roster_changed.emit(session_id)


## [param player] pressed the physics gun's trigger.
func _on_grab_pressed(
	session_id: int, player: PlaylotPlayer, space: PhysicsDirectSpaceState3D, origin: Vector3,
	aim: Vector3, may_touch: bool
) -> void:
	var grabbed := game.phys_gun_grab(player, space, origin, aim, Basis(), may_touch)
	# A refusal to pick somebody up says why; a prop refusal is already reported by
	# the spawner's own signal, and a miss is not worth a notice.
	if not grabbed.ok and grabbed.error.context.has("pickup"):
		_tell(peer_for_player(session_id), PlaylotEvents.Kind.NOTICE,
			PlaylotEvents.write_notice(session_id, grabbed.error.message))


## One ARM_PROP ask: which tool mode, NPC weapon, spawned weapon, build or addon item the player armed.
func _on_arm(peer_id: int, session_id: int, id: StringName, arm: Dictionary) -> void:
	match int(arm["sub"]):
		PlaylotEvents.ARM_TOOL:
			_set_tool_mode(session_id, arm["id"] as StringName, str(arm["payload"]))
		PlaylotEvents.ARM_NPC_WEAPON:
			var chosen := game.set_npc_weapon_choice(id, arm["id"] as StringName)
			if not chosen.ok:
				_tell(peer_id, PlaylotEvents.Kind.NOTICE,
					PlaylotEvents.write_notice(session_id, chosen.error.message))
		PlaylotEvents.ARM_SPAWN_WEAPON:
			var weapon_id := arm["id"] as StringName
			if game.weapon_def(weapon_id) != null:
				_spawn_for(id, Playlot.pickup_id_of(weapon_id))
		PlaylotEvents.ARM_DROP_WEAPON:
			var _gun = game.weapon_layer.throw_for(id)
		PlaylotEvents.ARM_MULTI_MODE:
			_set_multi_mode(peer_id, session_id, id, arm["id"] as StringName)
		PlaylotEvents.ARM_MULTI_SPAWN:
			_set_multi_spawn(peer_id, session_id, id, str(arm["payload"]), arm["id"] as StringName)
		PlaylotEvents.ARM_MULTI_RAISE:
			var raising: PlaylotPlayer = game.players.get(id)
			if raising != null:
				raising.multi_raised = str(arm["payload"]) == "1"
		PlaylotEvents.ARM_FLASHLIGHT:
			var _switched := game.toggle_flashlight(id)
		PlaylotEvents.ARM_BUILDS:
			builds_requested.emit(peer_id)
		PlaylotEvents.ARM_LOAD_BUILD:
			build_load_requested.emit(peer_id, String(arm["id"]))
		PlaylotEvents.ARM_ADDON_ITEM:
			var at := PlaylotEvents.read_point(str(arm["payload"]))
			var started := game.activate_addon_item(String(arm["id"]), session_id, at, id)
			GSLog.result(CHANNEL, "an addon item was asked for", started)
			if not started.ok:
				_tell(peer_id, PlaylotEvents.Kind.NOTICE,
					PlaylotEvents.write_notice(session_id, started.error.message))
		_:
			var prop_id := arm["id"] as StringName
			if game.props.catalogue != null and game.props.catalogue.get_prop(prop_id) != null:
				_armed_of[session_id] = prop_id
				_multi_pick_of[session_id] = prop_id
				var toy: PlaylotWeapon = _toy_of.get(session_id)
				if toy != null:
					toy.armed = prop_id


func _exit_tree() -> void:
	if game != null and is_instance_valid(game) and game.hull_view != null:
		game.hull_view = null


## Client: [param net_id]'s mirror ([param behaviour]) now exists: give it the mirror lookup and
## draw every rope already tied to it. Not left to the next snapshot: gs-net skips
## `_net_state_applied` on unchanged props, which for a rope to a later prop is every snapshot.
