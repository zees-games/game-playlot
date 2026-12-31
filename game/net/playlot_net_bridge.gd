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


func _exit_tree() -> void:
	if game != null and is_instance_valid(game) and game.hull_view != null:
		game.hull_view = null


## Client: [param net_id]'s mirror ([param behaviour]) now exists: give it the mirror lookup and
## draw every rope already tied to it. Not left to the next snapshot: gs-net skips
## `_net_state_applied` on unchanged props, which for a rope to a later prop is every snapshot.
