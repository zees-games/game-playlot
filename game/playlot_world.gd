extends "playlot_world_maps.gd"

const BreakFx := preload("playlot_break_fx.gd")

func _build_props() -> void:
	props = GSPropSpawner.new()
	props.name = "Props"
	props.authoritative = authoritative and config.allow_props
	props.catalogue = _prop_catalogue()

	var limits := GSPropLimits.new()
	limits.per_player_budget = config.prop_budget
	limits.world_budget = config.prop_world_budget
	limits.spawn_interval = config.prop_spawn_interval
	props.limits = limits

	# A count per kind, beside the cost budget, with per-role overrides. See
	# PlaylotLimits; the server module binds the `pg_max_*` cvars and the roles.
	spawn_limits.apply_to(limits)
	props.limit_resolver = spawn_limits.resolve

	props.world_ref = GSNodeRef.of_path(^"../World")

		# Every prop this build ships is the same scene; what makes a plank a plank is three fields of its definition. gs-props does
		# not know that: it instantiates a scene and places it, because a server with real content has a scene per prop.
	props.spawned.connect(_on_prop_spawned)
	props.removed.connect(_on_prop_removed)

	add_child(props)

	carry = GSPropCarry.new()
	carry.name = "PropCarry"
	props.add_child(carry)

	io = GSPropIO.new()
	io.name = "PropIO"
	io.authoritative = authoritative
	props.add_child(io)
	io.input_received.connect(_on_io_input)

	prop_damage = GSPropDamage.new()
	prop_damage.name = "PropDamage"
	prop_damage.authoritative = authoritative
	props.add_child(prop_damage)
	prop_damage.broken.connect(_on_prop_broken)
	prop_damage.exploded.connect(_on_prop_exploded)


## After the props, because the item catalogue is derived from the prop catalogue — one
## list, so a prop somebody adds can be carried without anybody remembering to say so.
func _build_inventory() -> void:
	inventory = PlaylotInventory.new()
	inventory.name = "Inventory"
	inventory.authoritative = authoritative
	add_child(inventory)

	var res := inventory.setup(props.catalogue, service_scope)

	if not res.ok:
		GSLog.warn(CHANNEL, "the inventory is off", {"why": res.error.message})
		remove_child(inventory)
		inventory.queue_free()
		inventory = null


## The current map's swimmable liquids (water, slime), as the boxes a player's swim mode is
## given. Lava is not here: a person does not swim in it.
func water_boxes() -> Array[AABB]:
	var out: Array[AABB] = []
	for liquid: Dictionary in liquids:
		if PlaylotMaterials.is_swimmable(String(liquid["material"])):
			out.append(liquid["box"] as AABB)
	return out


func _index_panes(map: Node) -> void:
	broken_panes.clear()
	_pane_hits.forget()
	_pane_hits.invalidate()
	panes = GSPropPanes.index_map(map, &"pg_box",
		func(n: Node) -> StringName: return PlaylotMaterials.material_of(n),
		func(material: StringName) -> float:
			var s := PlaylotMaterials.surface(String(material))
			return s.break_health if s != null else 0.0)


## Puts down a map document's props and wires them (`maps/pg_data.gd`). An id this server's
## catalogue lacks is skipped with a WARN rather than refusing the map: a map is boxes first,
## and a missing barrel is not a reason to have no floor. Returns how many were placed.
func spawn_map_props(entries: Array, wires: Array) -> int:
	if props == null or entries.is_empty():
		return 0

	# The spawn rate limit is for players clicking; a map's props arrive in one frame.
	var interval := props.limits.spawn_interval if props.limits != null else 0.0
	if props.limits != null:
		props.limits.spawn_interval = 0.0

	var placed: Array = []
	var missing: PackedStringArray = []

	for entry: Dictionary in entries:
		var at: Array = entry.get("at", [0, 0, 0])
		var where := Vector3(float(at[0]), float(at[1]), float(at[2]))
		var prop := props.spawn(StringName(str(entry.get("id", ""))), MAP_OWNER, where)
		placed.append(prop)

		if prop == null:
			missing.append(str(entry.get("id", "")))
			continue

		var node := prop.node as Node3D
		node.global_transform = Transform3D(Basis(Vector3.UP, deg_to_rad(float(entry.get("yaw", 0.0)))), where)

		if node.has_method("set_size_scale") and entry.has("scale"):
			var _s: float = node.call("set_size_scale", float(entry["scale"]))
		if node.has_method("set_tint") and Color.html_is_valid(str(entry.get("tint", ""))):
			node.call("set_tint", Color.html(str(entry["tint"])))
		if entry.get("physics") is Dictionary and node is RigidBody3D and node.has_method("refresh_mass"):
			var physics: Dictionary = entry["physics"]
			ToolPhysprop._apply(node as RigidBody3D, bool(physics.get("gravity", true)),
				clampf(float(physics.get("weight", 1.0)), 0.1, 10.0),
				clampf(float(physics.get("friction", 1.0)), 0.0, 2.0),
				clampf(float(physics.get("bounce", 0.0)), 0.0, 1.0))

		if bool(entry.get("frozen", true)):
			GSPhysGun.set_frozen(prop, true)
			reclassify_prop(node, true, false)
		elif node is RigidBody3D:
			GSPhysGun.set_frozen(prop, false)
			reclassify_prop(node, false, false)

		# A door keeps its shut transform from where the map put it, not from the spawn point.
		if _doors.has(prop.instance_id):
			(_doors[prop.instance_id] as Dictionary)["base"] = node.global_transform

	if props.limits != null:
		props.limits.spawn_interval = interval

	for wire: Dictionary in wires:
		var from: GSPropInstance = placed[int(wire["from"])]
		var to: GSPropInstance = placed[int(wire["to"])]
		if from != null and to != null and io != null:
			var _linked := io.link(from.instance_id, StringName(str(wire["out"])), to.instance_id, StringName(str(wire["in"])))

	if not missing.is_empty():
		GSLog.warn(CHANNEL, "a map named props this server does not have; left them out",
			{"missing": ", ".join(missing)})

	return placed.filter(func(p: Variant) -> bool: return p != null).size()


## The vehicle spawner, and the handover it drives. It spawns nothing: every vehicle arrives through [GSPropSpawner] and is handed over with
## [method GSVehicleSpawner.adopt], because a vehicle is a prop first (budgeted, undoable). Its own budget is left generous so the prop
## budget is what limits vehicles; a second limit biting first is a refusal `pg_prop_budget` could not explain.
func _build_vehicles() -> void:
	vehicles = GSVehicleSpawner.new()
	vehicles.name = "Vehicles"
	vehicles.authoritative = authoritative and config.allow_props
	vehicles.catalogue = PlaylotVehicles.catalogue()
	vehicles.world_ref = GSNodeRef.of_path(^"../World")
	vehicles.world_budget = 0
	vehicles.per_player_budget = 0
	vehicles.spawn_interval = 0.0

		# The rider node IS carried: a PlaylotPlayer is a Node3D with the camera under it on a client, so parenting it into the seat puts a
		# rider's view on the vehicle with no camera code here. The controller state is pulled back each tick, see [method _carry_riders].
	vehicles.ride.carry_rider_nodes = true

		# Layer 1 is the world's, checked rather than left at the addon's default by luck: an exit sweep against the wrong mask
		# finds nothing, always succeeds and puts players through walls.
	vehicles.ride.exit_mask = 1

	vehicles.ride.on_seated = _on_seated
	vehicles.ride.on_unseated = _on_unseated

	add_child(vehicles)


## Whoever is in a vehicle stops being a player who walks. The controller is turned OFF, not ignored: one still simulating a player
## parented into a moving vehicle writes its own answer each tick and the two fight, reading as the vehicle shaking itself apart.
## [method PlaylotPlayer.set_riding] is the switch; [method _carry_riders] keeps the replicated state honest meanwhile.
func _on_seated(
	rider_id: StringName, vehicle: GSVehicleInstance, seat: GSVehicleSeat
) -> void:
	var player: PlaylotPlayer = players.get(rider_id)

	if player == null:
		return

	# Out of anybody's hands, and out of theirs, before the seat takes them: a seat and a
	# beam both own a rider's position, and the seat is the one that was asked for.
	pickup.forget(players, rider_id)

	player.set_riding(true, vehicle.node as Node3D)

	# A run timer decides what getting in means for a run (it ends one on foot and keeps
	# one on a driving track; see `PlaylotMap.track_is_driven`).
	if run_timer != null:
		run_timer.call("on_seated", player)

	# A physics gun cannot hold a prop from inside a car. Not a rule about vehicles: the
	# tools reach from the eye and the eye has just moved, so whatever was on the end of
	# the beam is now somewhere the player never aimed.
	if player.phys_gun != null:
		player.phys_gun.release()
	if player.grav_gun != null:
		player.grav_gun.drop()

	GSLog.debug(CHANNEL, "a player got in", {
		"player": String(rider_id), "vehicle": String(vehicle.def.id), "seat": String(seat.id)
	})


func _on_unseated(
	rider_id: StringName,
	_vehicle: GSVehicleInstance,
	_seat: GSVehicleSeat,
	at: Vector3
) -> void:
	var player: PlaylotPlayer = players.get(rider_id)

	if player == null:
		return

	player.set_riding(false)

	# And the mirror image: on a driving track the run ends when the driver leaves the car.
	if run_timer != null:
		run_timer.call("on_unseated", player)

	# Put down where the sweep said there was room, through the controller's own state
	# rather than by moving the node: the movement reads position from the state and
	# would put them straight back otherwise. `teleport` is the one call that sets both.
	player.teleport(at)


## The constraints and the armed NPCs' world. After the props and the senses, which both
## of them read.
func _build_npc_world() -> void:
	constraints = PlaylotConstraints.new()
	constraints.name = "Constraints"
	add_child(constraints)

	npc_world = PlaylotNpcWorld.new()
	npc_world.name = "NpcWorld"
	npc_world.game = self
	add_child(npc_world)

	# Metadata on the director, where gs-npc-ai's brain looks — see GSNpcAiSkill.attach.
	npc_skill.attach(npc_world)
	npc_squads.attach(npc_world)
	npc_sounds.attach(npc_world)

	projectiles = PlaylotProjectiles.new()
	projectiles.game = self
	projectiles.authority = authoritative
	projectiles.catalogue = PlaylotZee.catalogue()
	projectiles.rules = grenade_rules
	projectiles.add_board(npc_sounds, npc_world.now)
	projectiles.effects.senses = npc_senses
	add_child(projectiles)


func _build_npc_senses() -> void:
	npc_senses = GSNpcSenses.new()

	# Tuned for a sandbox rather than for a horde. A playlot NPC is something a
	# player is poking at, so it should be harder to make it change its mind and quicker
	# to give up than a zombie in a corridor would be.
	npc_senses.switch_ratio = 0.55
	npc_senses.commitment_grace = 2.5

	# Off. A line-of-sight raycast per candidate per NPC at 128 Hz is the single most
	# expensive thing an NPC layer can do, and in a sandbox where the NPCs are toys
	# nobody is hiding from them. A catalogue entry can still ask for it per kind.
	npc_senses.line_of_sight_enabled = true


func _build_maps() -> void:
	maps = GSMapSession.new()
	maps.name = "Maps"
	maps.world_ref = GSNodeRef.of_path(^"../World")
	add_child(maps)

	maps.catalogue = _map_catalogue()
	# Solo in the client shell: the map packs it mounted for this game (a whole maps pack, or one map's own pack for a
	# "Play map" link), added before the first map so `start_map` can name one. See [method solo_map_dirs].
	if authoritative:
		for dir in solo_map_dirs("maps"):
			var _added := add_map_docs(maps.catalogue, dir, true)
		# Then every other map the host can download, marked as not downloaded: the list is the pack's, whatever the player
		# answered about downloading them all. Picking one fetches it ([method change_map]).
		var _listed := add_solo_available(maps.catalogue)
		_follow_solo_host()

	if config.catalogue_path != "":
		var loaded := maps.load_catalogue(config.catalogue_path)
		GSLog.result(CHANNEL, "loading the map catalogue", loaded)

	maps.rotation = GSMapRotation.of(maps.catalogue)
	maps.rotation.cooldown = 1

	maps.time_limit.duration = config.map_seconds
	maps.time_limit.rtv_fraction = config.rtv_fraction

	maps.changing.connect(_on_map_changing)
	maps.changed.connect(_on_map_changed)
	maps.map_over.connect(_on_map_over)


func spawn_player(id: StringName) -> void:
	var player: PlaylotPlayer = players.get(id)

	if player == null:
		return

	# A respawn is a teleport, and a held player teleported is pulled straight back to the
	# beam on the next tick.
	pickup.forget(players, id)

	var track := track_of(id)
	var map := current_map_node()

		# The director chooses among the map's own starts; the map is the fallback. `PlaylotPlayerStack.refresh_spawns` copies every
		# track's start into it, so this is a better choice among one set: the per-site cooldown, occupancy check, and the arena's protection
		# window granted inside `choose` and nowhere else.
	if player_stack != null:
		var chosen := player_stack.choose_start(id, track)

		if chosen.ok:
			var choice := chosen.value as GSSpawnChoice
			# Degrees out, for the same reason radians went in: `GSFpsState.yaw` is in
			# degrees and `GSFpsController` converts at exactly this boundary too.
			player.teleport(
				_clear_of_players(choice.transform.origin, id),
				rad_to_deg(choice.transform.basis.get_euler().y)
			)
			return

	var start := start_for(track)

	if not start.is_empty():
		player.teleport(_clear_of_players(start["at"], id), float(start["yaw"]))
	elif map != null:
		player.teleport(_clear_of_players(map.fallback_spawn, id), map.fallback_yaw)
	else:
		player.teleport(_clear_of_players(Vector3(0.0, 2.0, 0.0), id), 0.0)


## [param at], or the nearest point on a ring round it that nobody else is standing on. Every start is a single point and every
## player was put on it: two joiners stood inside each other and each first-person camera was inside the other's head. gs-spawn's
## occupancy cannot help with one site. Two rings of eight at 1.5 m fit the smallest pad (6 m); a crowd past seventeen shares the centre.
func _clear_of_players(at: Vector3, id: StringName) -> Vector3:
	for ring in range(SPAWN_RINGS + 1):
		var steps := 1 if ring == 0 else 8

		for step in range(steps):
			var angle := TAU * float(step) / float(steps)
			var spot := at + Vector3(cos(angle), 0.0, sin(angle)) * SPAWN_SPACING * ring

			if not _someone_at(spot, id):
				return spot

	return at


func _someone_at(spot: Vector3, id: StringName) -> bool:
	for other_id: Variant in players:
		if other_id == id:
			continue

		var other: PlaylotPlayer = players[other_id]

		if other == null or other.controller == null or other.controller.state == null:
			continue

		var there := other.controller.state.position
		if Vector2(there.x - spot.x, there.z - spot.z).length() < SPAWN_SPACING * 0.9 \
				and absf(there.y - spot.y) < 2.0:
			return true

	return false


## A shot or a blast reached [param node]: if it is a prop with health and `destruction` is
## on, it takes [param amount] from [param by]. True when it did. One place, so the gun, the
## NPC's gun and the grenade cannot disagree about what breaks.
func hurt_prop(node: Node, amount: float, by: StringName) -> bool:
	if not authoritative or config == null or not config.destruction or prop_damage == null or props == null:
		return false

	var prop := props.prop_for_node(node)

	if prop == null or _breaking.has(prop.instance_id) or not prop_damage.is_breakable(prop.instance_id):
		return false

	var before := prop_damage.health_of(prop.instance_id)
	var at := prop.position()
	var taken := prop_damage.hurt(prop.instance_id, amount, by)

	if taken.ok:
		confirm_hit(by, hit_victim_id(GSEntity.KIND_PROP, prop.instance_id),
			minf(amount, maxf(before, 0.0)), at, float(taken.value) <= 0.0)

	return taken.ok


## Tells the shooter their hit landed ([signal hit_landed]): from the arena's damage to a player, an NPC's [code]take_damage[/code],
## [method hurt_prop] and [method hurt_pane]. Only for a player, only on the authority, only for something taken: a hit that took
## nothing (a dead body, a protected prop) did not land.
func confirm_hit(by: StringName, victim: int, amount: float, point: Vector3, killed: bool, headshot: bool = false) -> void:
	if not authoritative or amount <= 0.0 or by == &"" or not players.has(by):
		return
	hit_landed.emit(by, victim, amount, point, killed, headshot)


## A key for [param serial] of [param kind] ([code]GSEntity.KIND_*[/code]) in one space, so the
## damage numbers on an NPC, a crate and a pane never add up together. Not an entity id: a
## pane and an NPC have none, and an NPC's serial here is its object id.
static func hit_victim_id(kind: int, serial: int) -> int:
	return kind * GSEntity.STRIDE + posmod(serial, GSEntity.STRIDE)


## Broken: a few pieces in its colour where it stood, owned by nobody and gone in
## `debris_seconds`. Spawned through the spawner so every client draws them.
func _on_prop_broken(prop: GSPropInstance, at: Vector3, _by: StringName) -> void:
	_breaking[prop.instance_id] = true

	if not authoritative or config == null or props == null:
		return

	prop_shattered.emit(at, BreakFx.material_of(prop.def.id if prop.def != null else &""))

	var colour := PlaylotProp.colour_of(prop.def) if prop.def != null else Color.GRAY
	var extent := PlaylotProp.extent_of(prop.def) if prop.def != null else Vector3.ONE
	var count := mini(config.debris_pieces, maxi(1, int(ceil(extent.x * extent.y * extent.z * 4.0))))
	var rng := RandomNumberGenerator.new()
	rng.seed = next_seed(&"debris")

	for i in count:
		var offset := Vector3(rng.randf_range(-0.5, 0.5) * extent.x, rng.randf_range(0.0, 0.5) * extent.y, rng.randf_range(-0.5, 0.5) * extent.z)
		var piece := props.spawn(&"debris", &"", at + offset)

		if piece == null:
			break

		if piece.node is PlaylotProp:
			(piece.node as PlaylotProp).set_tint(colour)

		if piece.node is RigidBody3D:
			(piece.node as RigidBody3D).linear_velocity = offset.normalized() * rng.randf_range(2.0, 5.0) + Vector3.UP * 2.0

		_debris_expiry[piece.instance_id] = _clock_seconds() + config.debris_seconds


## A barrel went up: players beside it are hurt through the arena (so only with it on),
## armed NPCs through their own health, and other breakables take the blast too.
func _on_prop_exploded(at: Vector3, radius: float, damage: float, _force: float, by: StringName) -> void:
	if not authoritative or radius <= 0.0:
		return

	for id in players:
		var player: PlaylotPlayer = players[id]
		var distance := player.global_position.distance_to(at)
		if distance <= radius and arena_hurt.is_valid():
			arena_hurt.call(by, id, damage * (1.0 - distance / radius), distance)

	_blast_depth += 1

	var _thrown := blast_toys(at, radius)

	if addons != null:
		var _monsters := addons.blast_monsters(self, at, radius, damage, by)

	if props != null:
		for other in props.all_props():
			if other == null or not other.is_alive() or other.node == null or _breaking.has(other.instance_id):
				continue
			var distance := other.position().distance_to(at)
			if distance > radius:
				continue
			if other.node.has_method("take_damage"):
				other.node.call("take_damage", damage * (1.0 - distance / radius), by)
			else:
				var _hurt := hurt_prop(other.node, damage * (1.0 - distance / radius), by)

	_blast_depth -= 1

	if _blast_depth == 0:
		_breaking.clear()


## The map's toys from its `map_toys()` (gs-props placements), on both ends, in the order the
## map lists them: that order is how a client pairs each with the server's entity. Every player
## is handed the box for the trampolines and the roundabout.
func _build_toys(loaded: Node) -> void:
	_clear_toys()
	var placements: Array = loaded.call("map_toys") if loaded != null and loaded.has_method("map_toys") else []
	var layout: GSPhysicsLayout = player_stack.physics.layout if player_stack != null and player_stack.physics != null else null

	toys = GSPropBodyBox.new()
	toys.name = "Toys"
	toys.authoritative = authoritative
	toys.rules = toy_rules
	toys.gravity = config.move_gravity if config != null else PlaylotMap.MOVE_GRAVITY
	toys.kill_y = -60.0
	if layout != null:
		toys.loose_layer = layout.layer_mask(&"toy")
		toys.loose_mask = layout.collision_mask(&"toy")
		toys.solid_layer = layout.layer_mask(&"frozen_prop")
		toys.solid_mask = layout.collision_mask(&"frozen_prop")
		toys.footprint_layer = layout.layer_mask(&"footprint")
		toys.aim_mask = layout.mask_of([&"world", &"prop", &"frozen_prop", &"toy"] as Array[StringName])
	add_child(toys)

	var built := toys.build(placements)
	if not built.ok:
		GSLog.warn(CHANNEL, "a map's toys would not build", {"why": built.error.message})

	var _sounds := toys.sound.connect(func(id: StringName, at: Vector3, strength: float) -> void: toy_sound.emit(id, at, strength))

	if carry != null:
		carry.toys = toys
	for id in players:
		(players[id] as PlaylotPlayer).toys = toys

	toys_built.emit()


func _clear_toys() -> void:
	if toys == null:
		return
	toys_clearing.emit()
	if carry != null:
		carry.toys = null
	for id in players:
		(players[id] as PlaylotPlayer).toys = null
	remove_child(toys)
	toys.queue_free()
	toys = null


## A blast at [param at]: every moving toy within [param radius] thrown away from it. Server
## side; a grenade's ([PlaylotProjectiles]) and a breaking barrel's. How many it moved.
func blast_toys(at: Vector3, radius: float) -> int:
	if toys == null or not authoritative:
		return 0
	return toys.blast(at, radius, TOY_BLAST_SPEED)


func current_map_node() -> PlaylotMap:
	return maps.world as PlaylotMap if maps != null else null


## The track [param id] is on: the run timer's answer, or 0 (the main track).
func track_of(id: StringName) -> int:
	if run_timer != null:
		return int(run_timer.call("track_of", id))

	return 0


## Where a player on [param track] starts, as `{at: Vector3, yaw: float}` (degrees), or an empty dictionary with no map or no start.
## The run timer's SPAWN zone first when it has one for the track; a sandbox with no timer starts every track at the map's spawn.
func start_for(track: int) -> Dictionary:
	if run_timer != null:
		var zoned: Dictionary = run_timer.call("start_for", track)

		if not zoned.is_empty():
			return zoned

	var map := current_map_node()

	if map == null:
		return {}

	return {"at": map.spawn_for(track), "yaw": map.spawn_yaw_for(track)}


## The workbench's "restart round": everybody back to a start of their track (a sandbox has no rounds, so this is the restart there is).
func restart_all_players() -> GSResult:
	var ids: Array = players.keys()
	for id: Variant in ids:
		spawn_player(StringName(id))
	return GSResult.success("%d player(s) sent to a start" % ids.size())


func change_map(id: StringName) -> GSResult:
	var def: GSMapDef = maps.catalogue.get_map(id) if maps != null and maps.catalogue != null else null
	if needs_download(def):
		var fetched := await download_map(def)
		if not fetched.ok:
			return fetched
	return await maps.change_to(id)


## Downloads the listed map [param def] through the solo host (`fetch_map(id)`, which shows the shell's progress panel), then re-reads the host's mounted map folders so the real document replaces the placeholder.
## A failure is said loudly, through [signal GSMapSession.change_failed] as a failed load is (the client releases its cover and tells the player), and the placeholder stays, so picking the map again retries.
func download_map(def: GSMapDef) -> GSResult:
	var host: Object = GSRegistry.get_service(SOLO_SERVICE)
	var got: GSResult = null
	if host == null or not host.has_method(&"fetch_map"):
		got = GSResult.fail(GSError.CODE_UNSUPPORTED, "This shell cannot download maps.", String(def.id))
	else:
		var answer: Variant = await host.call(&"fetch_map", def.id)
		got = answer if answer is GSResult else GSResult.fail(GSError.CODE_INTERNAL, "The shell's map download returned no result.", str(answer))
	if got.ok:
		_reread_solo_maps()
		if needs_download(maps.catalogue.get_map(def.id)):
			got = GSResult.fail(GSError.CODE_IO, "The download finished but the map was not in it.", String(def.id))
	if not got.ok:
		GSLog.error(CHANNEL, "a map could not be downloaded", {"map": String(def.id), "why": got.error.message})
		maps.change_failed.emit(def, got.error.message)
	return got


## Listens for the solo host's `maps_changed` (packs mounted in the background, or one map fetched), once.
func _follow_solo_host() -> void:
	var host: Object = GSRegistry.get_service(SOLO_SERVICE)
	if host == null or not host.has_signal(&"maps_changed"):
		return
	var on_change := Callable(self, &"_reread_solo_maps")
	if not host.is_connected(&"maps_changed", on_change):
		host.connect(&"maps_changed", on_change)


## Marks the catalogue's maps in or out of rotation; [code]playlot.gd[/code] reads maps.yml for it.
func apply_rotation() -> void:
	pass


## Adds the map documents in [param dir] to this game's live catalogue, and puts them in
## the rotation. For a mounted maps pack: the module calls it with each dependency's mount
## prefix on a server, the client with each pack the server told it to fetch. [param suggested]: see [method add_map_docs].
func add_map_directory(dir: String, suggested: bool = false) -> int:
	if maps == null or maps.catalogue == null:
		return 0
	var added := add_map_docs(maps.catalogue, dir, suggested)
	if added > 0:
		maps.rotation = GSMapRotation.of(maps.catalogue)
		maps.rotation.cooldown = 1
		# A new rotation object has forgotten the file's order and its in/out marks.
		apply_rotation()
		GSLog.info(CHANNEL, "custom maps added", {"dir": dir, "maps": added})
	return added


## The content index [method _reread_solo_maps] asks where a fetched pack mounted; null is the shared one (a suite sets its own).
var solo_index: GSContentIndex = null


## The host's mounted map folders again: a downloaded map's document replaces its placeholder, new documents join, and the
## rotation is rebuilt by [method add_map_directory]; a fetched pack outside those folders is found through the content index.
func _reread_solo_maps() -> void:
	if maps == null or maps.catalogue == null:
		return
	for dir in solo_map_dirs("maps"):
		for file in DirAccess.get_files_at(dir):
			var id := StringName(file.get_basename())
			if file.ends_with(".json") and needs_download(maps.catalogue.get_map(id)):
				var _gone := maps.catalogue.remove(id)
		var _added := add_map_directory(dir, true)
	# A fetched pack the host's folders miss (it mounted under another root) is found where the content index says it is.
	if adopt_indexed_downloads(maps.catalogue, solo_index if solo_index != null else GSContentIndex.shared()) > 0:
		maps.rotation = GSMapRotation.of(maps.catalogue)
		maps.rotation.cooldown = 1
		apply_rotation()
	# The shell lists the packs' maps after the game started: they join the list here.
	var _listed := add_solo_available(maps.catalogue)


func _on_map_changing(_from: GSMapDef, _to: GSMapDef) -> void:
	# Announced before anything is torn down, which is the whole point of the signal:
	# every run in progress is on geometry that is about to stop existing, and every
	# prop is parented to it.
	pickup.release_all(players)

	if run_timer != null:
		run_timer.call("on_map_changing")

	for id in players:
		var player: PlaylotPlayer = players[id]

		if player.phys_gun != null:
			player.phys_gun.release()

		if player.grav_gun != null:
			player.grav_gun.drop()

	props.clear_all(GSPropSpawner.REASON_CLEANUP)

	if projectiles != null:
		projectiles.clear()

	_clear_toys()

	# Pack-made monsters and the undo history that would reach for them (props went above).
	if addons != null:
		addons.despawn_all(world)

	if undo_stack != null:
		undo_stack.clear()


func _on_map_changed(map: GSMapDef, loaded: Node) -> void:
		# A map that has to be told something before it can build itself, duck-typed so a delivered map of the same shape works and this
		# file names nothing from `maps/`. Before the spawns below: a generated map's spawn comes out of the generator, and spawning
		# before it ran puts a player at the fallback, a guess that may be inside a wall.
	if loaded != null and loaded.has_method("configure"):
		loaded.call("configure", map_seed(), GSRegistry.get_service(&"gs_random_source"))

	# A map that is a document is told which one, for the same reason and in the same place.
	if loaded != null and loaded.has_method("configure_doc"):
		loaded.call("configure_doc", str(map.meta.get("doc", "")))
	liquids = loaded.call("liquid_volumes") if loaded != null and loaded.has_method("liquid_volumes") else []
	_melting.clear()
	for id in players:
		(players[id] as PlaylotPlayer).set_water(water_boxes())
	_index_panes(loaded)
	if config != null:
		panes_break = config.breakable_glass

	_build_toys(loaded)

	# Its props, once the boxes they stand on exist. The server's only: a client gets them
	# through the prop path like anything else anybody spawned.
	if authoritative and loaded != null and loaded.has_method("map_props"):
		spawn_map_props(loaded.call("map_props"), loaded.call("map_wires"))

	# The run timer's zones before anybody is spawned: a course's start is one of them.
	if run_timer != null:
		run_timer.call("on_map_changed", map, loaded)

	for id in players:
		spawn_player(id)

	GSLog.info(CHANNEL, "map ready", {
		"map": String(map.id),
		"players": players.size(),
	})

	map_ready.emit(map)


## The map ran out of time, or enough players rocked the vote. The session says the map is over; what happens next is here, since
## a session that changed the map itself would be fought by every game that wanted a vote, a scoreboard or a finished round first.
## A run in progress is not protected: waiting for the last runner would never end a map while one person keeps restarting.
func _on_map_over(_map: GSMapDef, reason: StringName) -> void:
	if not rotation_ends_maps:
		GSLog.debug(CHANNEL, "the map clock ran out; the vote decides", {"reason": String(reason)})
		return

	var next := maps.rotation.choose(players.size())

	if next == null:
		GSLog.warn(CHANNEL, "the map is over and the rotation has nothing to offer")
		return

	GSLog.info(CHANNEL, "changing map", {
		"reason": String(reason), "to": String(next.id)
	})

	var changed: GSResult = await change_map(next.id)

	if not changed.ok:
		# Still on the old map, which is what gs-map's ordering guarantees. Restart
		# its clock rather than leaving a server that will never try again.
		GSLog.warn(CHANNEL, "the map change failed; extending instead", {
			"why": changed.error.message
		})
		maps.time_limit.extend(120.0)


## Registers a rock-the-vote from a player.

## An input reached a prop through a wire. A door is the one that hears: `open`, `close`, and
## `toggle`, which a button (no value) flips and a lever (its on/off) sets.
func _on_io_input(target: GSPropInstance, input: StringName, value: Variant, _source: GSPropInstance) -> void:
	if not _doors.has(target.instance_id):
		return

	var open: bool = _doors[target.instance_id]["open"]

	match input:
		&"open":
			open = true
		&"close":
			open = false
		&"toggle":
			open = bool(value) if value is bool else not open

	_set_door(target, open)


func _set_door(prop: GSPropInstance, open: bool) -> void:
	var state: Dictionary = _doors.get(prop.instance_id, {})

	if state.is_empty() or bool(state["open"]) == open:
		return

	# Shut and about to open: where it stands now is where it swings from.
	if open and float(state["t"]) <= 0.0 and prop.node is Node3D:
		state["base"] = (prop.node as Node3D).global_transform

	state["open"] = open
