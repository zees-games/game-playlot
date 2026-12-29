extends RefCounted

const PlaylotPlayerBase := preload("playlot_player_base.gd")
const PlaylotEntity := preload("entities/playlot_entity.gd")
const PlaylotPropNet := preload("net/playlot_prop_net.gd")

## The game's side of gs-sim's playlot module: `GSSimPlaylot` answers one question a call, `GSSimPlaylotTick` runs a whole
## stage of the tick. There is no script twin, so the library is required. A mod's [GSPropPaneImpacts] is still shown every mover.

const MODULE := &"playlot"
const NATIVE := &"GSSimPlaylot"
const TICKS := &"GSSimPlaylotTick"
const ENTITIES := &"GSSimPlaylotEntities"
const PANE_HOOKS: PackedStringArray = ["note_body", "note_walker", "place_walker"]
const PANE_SYSTEM := "playlot pane impacts"

## gs-npc's API level with [method GSNpcSenses.update_targets].
const SENSES_BATCH_LEVEL := 17

var _native: Object = null
var _ticks: Object = null
var _entities: Object = null
var _looked := false
var _liquids_sent := false
var _senses_batch := -1
var _rows: Array[GSNpcInstance] = []
var _hits: GSPropPaneImpacts = null
var _hits_stock := false


## Notes this tick's fast bodies and players in [param hits], which tests each again.
func note_movers(hits: GSPropPaneImpacts, live: Array[GSPropInstance], players: Dictionary) -> void:  # perf-lint: allow untyped_array the game's own player table
	if not _stock(hits):
		_note_all(hits, live, players)
		return
	if not _ready_for():
		return
	var bodies: PackedInt32Array = _native.call(&"fast_bodies", live, GSPropPaneImpacts.FAST_SQ)  # perf-lint: allow dynamic_call one call a tick
	var walkers: PackedInt32Array = _native.call(&"fast_walkers", players, GSPropPaneImpacts.FAST_SQ)  # perf-lint: allow dynamic_call one call a tick
	for at in bodies:
		var body := live[at].node as RigidBody3D
		if body != null:
			hits.note_body(body)
	if walkers.is_empty():
		return
	var ids := players.keys()
	for at in walkers:
		var id: StringName = ids[at]
		hits.note_walker(id, (players[id] as PlaylotPlayerBase).controller.state.velocity)


## Tells [param hits] where its noted walkers are now.
func place_walkers(hits: GSPropPaneImpacts, players: Dictionary) -> void:  # perf-lint: allow untyped_array the game's own player table
	if _ready_for():
		_ticks.call(&"place_walkers", hits, players, not _stock(hits))  # perf-lint: allow dynamic_call one call a tick


## Removes the debris in [param expiry] (id to time) that is due at [param now].
func expire_debris(expiry: Dictionary, props: GSPropSpawner, now: float) -> void:  # perf-lint: allow untyped_array the game's own debris table
	if _ready_for():
		_ticks.call(&"expire_debris", expiry, props, now, GSPropSpawner.REASON_CLEANUP)  # perf-lint: allow dynamic_call one call a tick


## Swings the doors in [param doors] (id to `{open, t}`) [param travel] of the way toward where each was told.
func swing_doors(doors: Dictionary, props: GSPropSpawner, io: Object, travel: float) -> void:  # perf-lint: allow untyped_array the game's own door table
	if _ready_for():
		_ticks.call(&"swing_doors", doors, props, io, travel)  # perf-lint: allow dynamic_call one call a tick


## Everybody on foot against the toys: a walk into a ball pushes it, weight on a see-saw tips it.
func walk_into(toys: GSPropBodyBox, players: Dictionary, mass: float) -> void:  # perf-lint: allow untyped_array the game's own player table
	if _ready_for():
		_ticks.call(&"walk_into", toys, players, mass)  # perf-lint: allow dynamic_call one call a tick


## Gives each player who has not had one their starting flashlight, asking [param starts] once if anybody needs it.
func light_newcomers(players: Dictionary, starts: Callable) -> void:  # perf-lint: allow untyped_array the game's own player table
	if _ready_for():
		_ticks.call(&"light_newcomers", players, starts)  # perf-lint: allow dynamic_call one call a tick


## The players as perception candidates into [param seen], and those with the [param armed] NPCs into [param all].
func rebuild_candidates(seen: Array, all: Array, players: Dictionary, armed: Array) -> void:  # perf-lint: allow untyped_array the game's own tables
	if _ready_for():
		_ticks.call(&"rebuild_candidates", seen, all, players, armed, GSNpcSenses.Candidate)  # perf-lint: allow dynamic_call one call a tick


## The players as wave NPC candidates into [param out], their ids behind [param prefix].
func wave_candidates(out: Array, players: Dictionary, prefix: String) -> void:
	if _ready_for():
		_ticks.call(&"wave_candidates", out, players, GSNpcSenses.Candidate, prefix)


## Buoyancy, lava damage and melting for one step. [param surface] answers a material's surface.
func liquid_tick(game: Node, liquids: Array, surface: Callable, step: float, gravity: float, melt_seconds: float) -> void:  # perf-lint: allow untyped_array the host's own liquids list
	if _ready_for():
		_ticks.call(&"liquid_tick", game, liquids, surface, step, gravity, melt_seconds, GSPropSpawner.REASON_CLEANUP)  # perf-lint: allow dynamic_call one call a tick


## Turns each driver's movement keys into what their vehicle is asked for, before the chassis tick. The mapping is the game's,
## not gs-vehicle's, which has no input at all: W and S throttle (S brakes while the car still rolls forward), A and D steer,
## crouch brakes and jump is the handbrake. A passenger's keys do nothing.
func drive_vehicles(vehicles: Object, players: Dictionary) -> void:  # perf-lint: allow untyped_array the game's own player table
	if _ready_for():
		_ticks.call(&"drive_vehicles", vehicles, players, GSVehicleCommand)  # perf-lint: allow dynamic_call one call a tick


## Keeps each riding player's movement state on the seat they are in. gs-vehicle carries the rider's NODE; the timer, the NPC
## list, the HUD and [PlaylotPlayerNet] read [code]controller.state.position[/code]. After the vehicles tick, before the timers.
func carry_riders(vehicles: Object, players: Dictionary) -> void:  # perf-lint: allow untyped_array the game's own player table
	if _ready_for():
		_ticks.call(&"carry_riders", vehicles, players)  # perf-lint: allow dynamic_call one call a tick


## Forgets what was burning, for a new map.
func clear_melting() -> void:
	if _ready_for():
		_ticks.call(&"clear_melting")  # perf-lint: allow dynamic_call once a map


## The water step's volume of one live prop, m3.
func volume_of(prop: GSPropInstance) -> float:
	return float(_ticks.call(&"volume_of", prop)) if _ready_for() else 1.0  # perf-lint: allow dynamic_call for a suite, not the tick


## Has [method splashes] take the liquids' boxes again, and forget who was wet.
# native-twin: GSSimPlaylot.set_liquids
func forget_liquids() -> void:
	_liquids_sent = false


## Where a player, live prop or mirrored prop crossed into a liquid since the last frame.
# native-twin: GSSimPlaylot.splashes
func splashes(boxes: Array[AABB], tops: PackedFloat32Array, players: Dictionary, live: Array[GSPropInstance], nets: Dictionary) -> PackedVector3Array:  # perf-lint: allow untyped_array the game's own tables
	if not _ready_for():
		return PackedVector3Array()
	if not _liquids_sent:
		_liquids_sent = true
		_native.call(&"set_liquids", boxes, tops)  # perf-lint: allow dynamic_call once a map
	return _native.call(&"splashes", players, live, nets)  # perf-lint: allow dynamic_call one call a frame


## Looks for the armed NPCs among [param entities] in one gs-npc call, before any of them thinks, and marks each as looked for
## at [param tick]. One that asks on another clock, or is not marked, still looks for itself.
func sense(senses: GSNpcSenses, entities: Array[PlaylotEntity], candidates: Array, now: float, tick: int) -> void:  # perf-lint: allow untyped_array the game's own candidate list
	if _senses_batch < 0:
		_senses_batch = 1 if GSAddonApi.build_level("gs_npc") >= SENSES_BATCH_LEVEL else 0
	if _senses_batch == 0 or not _ready_for():
		return
	_rows.clear()
	_entities.call(&"rows_to_sense", entities, now, tick, _rows)  # perf-lint: allow dynamic_call one call a tick
	if _rows.is_empty():
		return
	senses.call(&"update_targets", _rows, candidates, now, candidates.size())  # perf-lint: allow dynamic_call one call a tick; over this game's gs-npc floor
	_rows.clear()


## Every entity's tick; a script is called only for a class with an `_entity_tick` or [method PlaylotEntity.entity_tick] of its own.
func tick_entities(entities: Array[PlaylotEntity], step: float) -> void:
	if _ready_for():
		_entities.call(&"tick", entities, step)  # perf-lint: allow dynamic_call one call a tick


## The stock [method PlaylotEntity.entity_tick], for an override that calls it.
func tick_entity(entity: PlaylotEntity, step: float) -> void:
	if _ready_for():
		_entities.call(&"tick_entity", entity, step)  # perf-lint: allow dynamic_call one call for the whole step


## The stock `row_to_sense` of an armed NPC, for an override that calls it.
func soldier_row(entity: PlaylotEntity, now: float, tick: int) -> GSNpcInstance:
	return _entities.call(&"soldier_row", entity, now, tick) as GSNpcInstance if _ready_for() else null  # perf-lint: allow dynamic_call one call for the whole answer


## The armed NPC's `_entity_tick`, for a subclass that calls it; gs-sim ticks the stock one inside [method tick_entities].
func soldier_tick(entity: PlaylotEntity, step: float) -> void:
	if _ready_for():
		_entities.call(&"soldier_tick", entity, step)


## The armed NPC's `_drive_weapon`.
func drive_weapon(entity: PlaylotEntity) -> void:
	if _ready_for():
		_entities.call(&"drive_weapon", entity)


## The armed NPC's `holds_melee`.
func soldier_holds_melee(entity: PlaylotEntity) -> bool:
	return _ready_for() and bool(_entities.call(&"soldier_holds_melee", entity))


## Sets an armed NPC's weapon context back to a new one's values.
func soldier_context(ctx: GSWeaponContext) -> Object:
	return _entities.call(&"soldier_context", ctx) if _ready_for() else ctx


## [method PlaylotEntity.drive] on the library. False when it left the body alone, or turned it and could not face it:
## [param turn] is false for an entity with its own [method PlaylotEntity.look_at_direction].
func drive(body: RigidBody3D, direction: Vector3, speed: float, delta: float, grip: float, turn: bool) -> bool:
	return _ready_for() and bool(_native.call(&"drive", body, direction, speed, delta, grip, turn))  # perf-lint: allow dynamic_call one call for the whole step


## [method PlaylotEntity.look_at_direction].
func look_at(body: RigidBody3D, direction: Vector3) -> void:
	if _ready_for():
		var _turned: bool = _native.call(&"look_at", body, direction)  # perf-lint: allow dynamic_call one call for the whole step


## The pull of one rope; nothing while slack. A null [param b] ties [param a] to [param b_local] in the world.
func hold_rope(a: RigidBody3D, b: RigidBody3D, a_local: Vector3, b_local: Vector3, length: float, bias: float, delta: float) -> void:
	if _ready_for():
		var _pulled: bool = _native.call(&"hold_rope", a, b, a_local, b_local, length, bias, delta)  # perf-lint: allow dynamic_call one call a rope


## Where in [param live] the bodies within [param reach] of [param centre] along the ground may be; the caller tests each again.
func near_bodies(live: Array[GSPropInstance], centre: Vector3, reach: float) -> PackedInt32Array:
	if not _ready_for():
		return PackedInt32Array()
	return _native.call(&"near_bodies", live, centre, reach)  # perf-lint: allow dynamic_call one call a search


## The positions of the [param nodes] within [param radius] of [param node], without itself.
func near_nodes(nodes: Array[PlaylotEntity], node: Node3D, radius: float) -> PackedVector3Array:
	if not _ready_for():
		return PackedVector3Array()
	return _native.call(&"near_nodes", nodes, node, radius)  # perf-lint: allow dynamic_call one call a search


# hot-script: binds the library once, then only returns the cached answer
## Every constraint, once when it is made; see [code]GSSimPlaylot.keep_constraint[/code].
func keep_constraint(id: int, a: RigidBody3D, b: RigidBody3D, a_local: Vector3, b_local: Vector3, length: float, rope: bool) -> void:
	if _ready_for():
		_native.call(&"keep_constraint", id, a, b, a_local, b_local, length, rope)  # perf-lint: allow dynamic_call once per constraint


func drop_constraint(id: int) -> void:
	if _ready_for():
		_native.call(&"drop_constraint", id)  # perf-lint: allow dynamic_call once per constraint


# hot-script: binds the library once, then only returns the cached answer
## Pulls every rope of the tick at once unless [param pull] is false; returns the constraints whose body has gone.
func hold_ropes(bias: float, delta: float, pull: bool) -> PackedInt64Array:
	if not _ready_for():
		return PackedInt64Array()
	return _native.call(&"hold_ropes", bias, delta, pull)  # perf-lint: allow dynamic_call one call a tick


func _ready_for() -> bool:
	if not _looked:
		_looked = true
		if GSSim.has(MODULE):
			_native = ClassDB.instantiate(NATIVE)
			_ticks = ClassDB.instantiate(TICKS)
			_entities = ClassDB.instantiate(ENTITIES)
		if _native == null or _ticks == null or _entities == null:
			push_error("playlot: gs-sim's playlot module is missing; the tick cannot run")
	return _native != null and _ticks != null and _entities != null


## Whether [param hits] notes movers as gs-props does; a mod's own is shown every one of them.
func _stock(hits: GSPropPaneImpacts) -> bool:
	if hits != _hits:
		_hits = hits
		_hits_stock = not GSNativeHooks.overridden(hits, GSPropPaneImpacts, PANE_HOOKS, PANE_SYSTEM)
	return _hits_stock


static func _note_all(hits: GSPropPaneImpacts, live: Array[GSPropInstance], players: Dictionary) -> void:  # perf-lint: allow untyped_array the game's own player table
	for prop in live:
		if prop.node is RigidBody3D:
			hits.note_body(prop.node as RigidBody3D)
	for id: StringName in players:
		hits.note_walker(id, (players[id] as PlaylotPlayerBase).controller.state.velocity)
