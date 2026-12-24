extends "playlot_panes.gd"

## Reused per-tick buffers; none escapes the function that fills it.
var _entity_buf: Array[PlaylotEntity] = []
## The senses candidates, reused tick to tick: [method _rebuild_npc_candidates] rewrites them in place. The senses
## read them inside one update_target and keep only ids, so nothing holds one across ticks.
var _candidate_pool: Array[GSNpcSenses.Candidate] = []
var _melting_next: Dictionary = {}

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


## The simulation loop: a fixed step accumulated from the frame time, not the frame's own delta, which would make the same play move
## differently per machine and a run's time depend on frame rate. The budget bound stops a spike spending the next frame on a hundred ticks.
func _physics_process(delta: float) -> void:
	if external_tick:
		return

	var step := 1.0 / float(maxi(tick_rate, 1))

	_accumulator += delta

	var budget := 8

	while _accumulator >= step and budget > 0:
		_accumulator -= step
		budget -= 1
		_tick += 1
		_simulate_tick(step)

	if _accumulator >= step:
		GSLog.debug(CHANNEL, "tick budget exhausted; dropping simulation time", {
			"dropped_s": snappedf(_accumulator, 0.001)
		})
		_accumulator = 0.0


## One simulated tick for everything, in the order a dedicated server uses: move every player, then time the tick with the
## position the move produced. Timing first shifts every run by one tick, a different amount at each tickrate.
func _simulate_tick(step: float) -> void:
	_advance_flashlights()
	var _t_props_maps := GSFrameCost.now()
	props.advance(step)
	maps.advance(step)
	GSFrameCost.add(&"tick.props_maps", _t_props_maps)

	# Drivers' intent, then the chassis, before the players move: a rider's own move is skipped.
	var _t_vehicles := GSFrameCost.now()
	_drive_vehicles()
	vehicles.tick(step)
	GSFrameCost.add(&"tick.vehicles", _t_vehicles)

	# What the entities can see, rebuilt before any of them thinks: a list built at the end of a tick is last tick's positions,
	# and a chaser steering at them lags its target by one tick.
	var _t_npc_candidates := GSFrameCost.now()
	_rebuild_npc_candidates()
	GSFrameCost.add(&"tick.npc_candidates", _t_npc_candidates)

	var _t_npc_world := GSFrameCost.now()
	if npc_world != null:
		npc_world.advance(step)
	GSFrameCost.add(&"tick.npc_world", _t_npc_world)

	var _t_entities := GSFrameCost.now()
	_tick_entities(step)
	GSFrameCost.add(&"tick.entities", _t_entities)

	if authoritative:
		_sync_noclip_permits()

	var _t_players_simulate := GSFrameCost.now()
	_simulate_players(step)
	GSFrameCost.add(&"tick.players_simulate", _t_players_simulate)

	# The toys after everybody moved: a walk into a ball pushes it, weight tips a see-saw.
	var _t_toys := GSFrameCost.now()
	_advance_toys(step)
	GSFrameCost.add(&"tick.toys", _t_toys)

	# Held players after every holder has moved and aimed, and before the timers.
	var _t_pickup_weapons := GSFrameCost.now()
	pickup.tick(players, step)
	weapon_layer.tick(step)
	GSFrameCost.add(&"tick.pickup_weapons", _t_pickup_weapons)

	# After everybody has moved, so a grenade is swept against the world as the tick
	# leaves it, which is also where anybody it could hit now is.
	var _t_projectiles := GSFrameCost.now()
	if projectiles != null:
		projectiles.tick(step)
	GSFrameCost.add(&"tick.projectiles", _t_projectiles)

	var _t_debris_doors_liquid := GSFrameCost.now()
	_expire_debris()
	_swing_doors(step)
	_liquid_tick(step)
	_pane_impacts()
	GSFrameCost.add(&"tick.debris_doors_liquid", _t_debris_doors_liquid)

	# After the moves and before the timers, which is the same ordering rule: a rider's
	# position for this tick is where the vehicle carried them, not where they were.
	var _t_riders := GSFrameCost.now()
	_carry_riders()
	GSFrameCost.add(&"tick.riders", _t_riders)

	# Locomotion state from the movement just done: fed last tick's position it animates a tick late.
	var _t_drive_character := GSFrameCost.now()
	for id in players:
		(players[id] as PlaylotPlayer).drive_character(step)
	GSFrameCost.add(&"tick.drive_character", _t_drive_character)

	# The run timer last, with the positions every move above produced.
	if run_timer != null:
		run_timer.call("tick", _tick)


## The library's half of the tick, for the entities.
func tick_native() -> PlaylotNativeTick:
	return _tick_native


## Entities before players, as the timer runs after them: an NPC moved after the player lags what collided with it by a tick.
## Iterated over a copy because an entity may remove itself and `_on_prop_removed` erases from this list.
func _tick_entities(step: float) -> void:
	_entity_buf.assign(entities)
	if npc_senses != null and npc_world != null:
		_tick_native.sense(npc_senses, _entity_buf, npc_candidates_all, npc_world.now(), _tick)
	for entity in _entity_buf:
		if is_instance_valid(entity):
			entity.entity_tick(step)


## A body the client's load gate froze (`process_mode` DISABLED) is skipped: simulating it is how it fell through an unbuilt map.
func _simulate_players(step: float) -> void:
	var walking := config != null and config.native_walk
	for id in players:
		var body := players[id] as PlaylotPlayer
		if body.is_inside_tree() and not body.can_process():
			continue
		body.native_walk = walking
		# A mover's step against the hulls where its own view had them, when the rules ask (mp_solidplayers_unlag).
		if hull_view != null and hull_view.live():
			var _stepped: Variant = hull_view.around(id, _tick, body.simulate.bind(_tick, step))
		else:
			body.simulate(_tick, step)


## One authoritative tick driven from outside, at a tick number the driver chose. The net bridge calls this instead of
## [method _physics_process] because the tick has to happen between gs-net applying inputs and building the snapshot; a game
## running its own loop would send state from the wrong instant.
func tick_once(tick: int) -> void:
	_tick = tick
	_simulate_tick(1.0 / float(maxi(tick_rate, 1)))

	if player_stack != null:
		player_stack.tick(tick)


## The client's half of a tick: what it was told is in the air, and the run timer. A client may not simulate props (rigid bodies are not
## reproducible across machines) or remote players (interpolated); its own player is predicted through [PlaylotPlayerNet].
## It feeds a run timer the position it can see, so a local run reads a tick earlier than any packet could deliver it.
func tick_timers_only(tick: int) -> void:
	_tick = tick

	# What this client was told is in the air. It decides nothing; see PlaylotProjectiles.
	if projectiles != null:
		projectiles.tick(1.0 / float(maxi(tick_rate, 1)))

	if run_timer != null:
		run_timer.call("tick", _tick)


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


## What the liquids do, on the authority: lava burns a player (through [member hazard_hurt],
## or back to the spawn) and melts a prop that stays in it. Water's own behaviour, floating
## and swimming, is not here.
func _liquid_tick(step: float) -> void:
	if not authoritative or liquids.is_empty():
		return

	_float_props(step)

	var lava := _lava_of_liquids()
	if lava.boxes.is_empty():
		return

	for id: StringName in players.keys():
		var player: PlaylotPlayer = players[id]
		if player == null or player.riding:
			continue
		var feet := player.controller.state.position + Vector3.UP * 0.1
		var in_lava := lava.first_near(feet, 0.0)
		if in_lava < 0:
			continue
		var hurt := hazard_hurt.is_valid() and bool(hazard_hurt.call(id, _lava_damage[in_lava] * step))
		if not hurt:
			spawn_player(id)

	# Once a prop has touched lava it is burning, and goes MELT_SECONDS later whether or not it
	# bounced clear in between: a timer reset by every bounce let a light crate ride a lava lake.
	var still := _melting_next
	still.clear()
	for prop: GSPropInstance in props.live_props():
		var node := prop.node as Node3D
		if node == null or not prop.is_alive():
			continue
		if _melting.has(prop.instance_id):
			still[prop.instance_id] = float(_melting[prop.instance_id]) + step
			continue
				# Its underside in the lava, not its centre: a crate floats on lava (it is denser than wood) and a centre test let one
				# ride a lava lake for ever. A light one floats by millimetres, so the bottom is asked of the lava grown a little.
		var underside := node.global_position - Vector3.UP * _half_height_of(prop)
		if lava.first_near(underside, 0.1) >= 0:
			still[prop.instance_id] = step
	_melting_next = _melting
	_melting = still
	for instance_id: int in still.keys():
		if float(still[instance_id]) >= MELT_SECONDS:
			_melting.erase(instance_id)
			var _gone := props.remove(instance_id, GSPropSpawner.REASON_CLEANUP)


## The burning liquids (lava) of [member liquids], on their own grid and in list order, rebuilt only when the list is replaced:
## [method _liquid_tick] once walked every liquid to pick these out, into a fresh array, every tick.
var _lava_index: GSLiquidIndex = null
## Each [member _lava_index] box's damage per second, by box index.
var _lava_damage := PackedFloat64Array()
var _lava_source: Array = []  # perf-lint: allow untyped_array the host's own liquids list, kept to compare by identity
var _lava_source_size := -1


## [member _lava_index] for the current [member liquids], rebuilt when the list was replaced.
func _lava_of_liquids() -> GSLiquidIndex:
	if _lava_index != null and is_same(_lava_source, liquids) and _lava_source_size == liquids.size():
		return _lava_index
	var burning: Array[Dictionary]  # rebuilt only when the host replaces its liquids list
	_lava_damage = PackedFloat64Array()
	for liquid: Dictionary in liquids:
		var s := PlaylotMaterials.surface(String(liquid["material"]))
		if s != null and s.hazard_damage > 0.0:
			burning.append(liquid)
			var _added := _lava_damage.push_back(s.hazard_damage)
	_lava_index = GSLiquidIndex.new(burning, 0.1)
	_lava_source = liquids
	_lava_source_size = liquids.size()
	return _lava_index


## Gravity and the material lookup [method _float_props] hands GSPropBuoyancy, made once.
var _buoyancy_gravity: float = -1.0
var _buoyancy_surface: Callable
## [member liquids] on a grid (rebuilt when the list is replaced), so a prop asks only the liquids near it.
var _liquid_index: GSLiquidIndex = null
## Props found asleep and out of every liquid's reach, by instance id, at the position they were found: a sleeping body does not
## move, so it stays dry until it wakes or is moved, and [method _float_props] skips it without asking the liquids again.
var _dry_sleepers: Dictionary[int, Vector3] = {}


## Buoyancy and drag on every loose prop in a liquid, on the authority (props are not predicted), by [GSPropBuoyancy]. Density is
## the catalogue's `density` when given (rock, concrete: the catalogue's masses are tuned for a physics gun and a 900 kg boulder
## works out lighter than water), else mass over volume.
func _float_props(step: float) -> void:
	if liquids.is_empty():
		return
	if _buoyancy_gravity < 0.0:
		_buoyancy_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
		_buoyancy_surface = func(material: Variant) -> Variant: return PlaylotMaterials.surface(String(material))
	if _liquid_index == null or not _liquid_index.is_for(liquids):
		_liquid_index = GSLiquidIndex.new(liquids, 2.0)
		_dry_sleepers.clear()
	var index := _liquid_index
	var gravity := _buoyancy_gravity
	var surface := _buoyancy_surface
	var live := props.live_props()
	if _dry_sleepers.size() > live.size() + 64:
		_dry_sleepers.clear()  # removed props' entries, dropped now and then rather than tracked
	for prop: GSPropInstance in live:
		var body := prop.node as RigidBody3D
		if body == null or body.freeze or not body.is_inside_tree() or prop.held_by != &"":
			continue
		var at := body.global_position
		var asleep := body.sleeping
		if asleep and _dry_sleepers.get(prop.instance_id, Vector3.INF) == at:
			continue
		if not GSPropBuoyancy.near_liquid_in(at, index):
			if asleep:
				_dry_sleepers[prop.instance_id] = at
			continue
		var volume := _volume_of(prop)
		var density := float(prop.def.meta.get("density", body.mass / maxf(volume, 0.001))) if prop.def != null else body.mass / maxf(volume, 0.001)
		var _acted := GSPropBuoyancy.apply_indexed(body, volume, _half_height_of(prop), density, index, surface, step, gravity)


## GSPropBuoyancy's shape names, indexed by [enum PlaylotProp.Shape] (a constant, so the per-prop water step allocates nothing).
const _BUOYANCY_SHAPES: Array[String] = ["box", "sphere", "cylinder"]


static func _volume_of(prop: GSPropInstance) -> float:
	if prop.def == null:
		return 1.0
	var scale := float(prop.node.get("size_scale")) if prop.node != null and prop.node.get("size_scale") != null else 1.0
	return GSPropBuoyancy.volume_of(PlaylotProp.extent_of(prop.def), scale, _BUOYANCY_SHAPES[PlaylotProp.shape_of(prop.def)])


static func _half_height_of(prop: GSPropInstance) -> float:
	if prop.def == null:
		return 0.5
	var scale := float(prop.node.get("size_scale")) if prop.node != null and prop.node.get("size_scale") != null else 1.0
	return PlaylotProp.extent_of(prop.def).y * 0.5 * scale


## Keeps a riding player's movement state on the seat they are in. The rider's NODE is carried by gs-vehicle, but everything
## reads [code]controller.state.position[/code] (timer, NPC list, HUD, [PlaylotPlayerNet]): without this a passenger is drawn
## elsewhere at the spot they got in. Run AFTER the vehicles tick and before the timers are fed, as the players' own rule.
func _carry_riders() -> void:
	if vehicles == null or vehicles.ride.rider_count() == 0:
		return

	for id in players:
		var player: PlaylotPlayer = players[id]

		if not player.riding:
			continue

		var vehicle := vehicles.vehicle_of_rider(id)

		if vehicle == null:
			continue

		player.adopt_ride(player.global_position, vehicle.velocity())


## The players as perception candidates. See [member npc_candidates].
func _rebuild_npc_candidates() -> void:
	npc_candidates.clear()
	var used := 0

	for id in players:
		var player: PlaylotPlayer = players[id]

		# Loudness is the player's own speed. A sprinting player is heard further than
		# one edging along a wall, which is the whole reason hearing is separate from
		# sight — and it is a number this game already has.
		var loudness := player.speed() * 0.9

		npc_candidates.append(_pooled_candidate(used, id, player.global_position, &"player", loudness))
		used += 1

		# The armed NPCs see the players and each other: a soldier on `hostile` and a rebel on `player` are candidates for one
		# another and the senses skip the perceiver's own faction, so a rebel never picks a player. Older entities keep [member npc_candidates].
	npc_candidates_all.assign(npc_candidates)

	for entity in armed_npcs:
		if not is_instance_valid(entity):
			continue

		var npc_entity := entity as PlaylotEntity
		if npc_entity == null:
			continue
		npc_candidates_all.append(_pooled_candidate(
			used, npc_id_of(entity), npc_entity.global_position, npc_entity.senses_faction(), 0.0
		))
		used += 1


## Candidate [param index] of [member _candidate_pool], grown on first use and overwritten with these values.
func _pooled_candidate(index: int, id: StringName, at: Vector3, faction: StringName,
		loudness: float) -> GSNpcSenses.Candidate:
	if index >= _candidate_pool.size():
		_candidate_pool.append(GSNpcSenses.Candidate.new())
	var cand := _candidate_pool[index]
	cand.id = id
	cand.position = at
	cand.faction = faction
	cand.loudness = loudness
	return cand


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


## Everybody against the toys this tick, after they moved: a walk into a ball pushes it, weight
## on a see-saw tips it, then the box's own tick (the awake cap, the lost sent home). A person
## is not a rigid body, so this is how one touches a toy at all. Server side.
func _advance_toys(step: float) -> void:
	if toys == null or not authoritative:
		return

	_tick_native.walk_into(toys, players, PERSON_MASS)
	toys.advance(step)


func _expire_debris() -> void:
	if _debris_expiry.is_empty() or props == null:
		return

	var now := _clock_seconds()

	for instance_id in _tick_native.due(_debris_expiry, now):
		if _debris_expiry.has(instance_id) and now >= float(_debris_expiry[instance_id]):
			_debris_expiry.erase(instance_id)
			var _gone := props.remove(instance_id, GSPropSpawner.REASON_CLEANUP)


## Turns each driver's movement keys into what their vehicle is being asked for. The mapping is here, not in gs-vehicle, which has no
## input at all: a [GSVehicleCommand] is built from a keyboard, pad, touch layout or bot. Reuses [GSFpsCommand] rather than a second
## wire format: a client already sends one per tick, sanitised, replayed by the predictor and quantised.
func _drive_vehicles() -> void:
	if vehicles == null or vehicles.ride.rider_count() == 0:
		return

	for id in players:
		var player: PlaylotPlayer = players[id]

		if not player.riding:
			continue

		var vehicle := vehicles.vehicle_of_rider(id)

		if vehicle == null or vehicle.driver() != id:
						# A passenger's keys do nothing, and the refusal is gs-vehicle's anyway: `set_command` checks the driver on the server
						# every command, because a client can be edited and driving from the back seat is the hole that would give.
			continue

				# S brakes while the car still rolls forward and reverses once stopped (gs-vehicle's `brake_then_reverse`); reverse thrust alone
				# took about three times the brake's distance. Here and not in `drive_command`, which has no vehicle to read a speed from.
		var cmd := drive_command(player.pending_command())
		vehicles.set_command(vehicle.instance_id, id, cmd.brake_then_reverse(vehicle.forward_speed()))


## One tick of driving, from one tick of movement input. Static and public because it is the whole mapping, and a suite that had
## to build a player to test it would be testing something else.
static func drive_command(move: GSFpsCommand) -> GSVehicleCommand:
	var cmd := GSVehicleCommand.new()

	if move == null:
		return cmd

	# W and S. `move.y` is forward in GSFpsCommand and +1 is forward in
	# GSVehicleCommand, so this is not a coincidence worth inverting.
	cmd.throttle = move.move.y
	# A and D. `move.x` strafes right and +1 steers right.
	cmd.steer = move.move.x

	# Crouch brakes and jump is the handbrake. Both are chosen so a player who gets into
	# a car with their fingers where they were still has a brake under one of them.
	cmd.brake = 1.0 if move.is_pressed(GSFpsCommand.BUTTON_CROUCH) else 0.0
	cmd.handbrake = move.is_pressed(GSFpsCommand.BUTTON_JUMP)

	cmd.aim_yaw = deg_to_rad(move.yaw)
	cmd.aim_pitch = deg_to_rad(move.pitch)

	return cmd.sanitise()


## Every door moving toward where it was told, about the hinge on its left edge, written as a
## transform: frozen, so nothing else moves it. Says `opened` / `closed` on arriving.
func _swing_doors(step: float) -> void:
	if _doors.is_empty() or props == null:
		return

	var ids: PackedInt64Array = _tick_native.swinging(_doors)
	var at := 0
	var fired := false

	while at < ids.size():
		var instance_id := ids[at]
		at += 1
		if not _doors.has(instance_id):
			continue
		var prop := props.get_prop(instance_id)
		var state: Dictionary = _doors[instance_id]

		if prop == null or not prop.is_alive() or not (prop.node is Node3D) or not prop.frozen:
			continue

		var target := 1.0 if bool(state["open"]) else 0.0
		var t := float(state["t"])

		if is_equal_approx(t, target):
			continue

		t = move_toward(t, target, step / DOOR_SECONDS)
		state["t"] = t
		var width := PlaylotProp.extent_of(prop.def).x
		var pivot := Vector3(-width * 0.5, 0.0, 0.0)
		var swing := Transform3D(Basis(Vector3.UP, deg_to_rad(90.0) * t), Vector3.ZERO)
		var local := Transform3D(Basis.IDENTITY, pivot) * swing * Transform3D(Basis.IDENTITY, -pivot)
		(prop.node as Node3D).global_transform = (state["base"] as Transform3D) * local

		if is_equal_approx(t, target):
			if not fired:
				# What this sets off may start a door further down the table, which still swings this tick.
				fired = true
				ids = PackedInt64Array(_doors.keys())
				at = ids.find(instance_id) + 1
			var _said := io.fire(instance_id, &"opened" if target > 0.5 else &"closed")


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


## A new map sets everybody's light by its mood (a lit map starts dark). Server side.
func _advance_flashlights() -> void:
	if not authoritative:
		return

	var cfg := flashlight_conf()
	var map_id := flashlight_map_id()

	if map_id != _flashlight_map:
		_flashlight_map = map_id
		for p: PlaylotPlayer in players.values():
			p.flashlight_ready = false

	for id: Variant in players:
		var body := players[id] as PlaylotPlayer

		if not body.flashlight_ready:
			body.flashlight_ready = true
			body.flashlight = PlaylotFlashlight.starts_on(cfg, map_id)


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
