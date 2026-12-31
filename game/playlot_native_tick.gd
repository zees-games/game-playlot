extends RefCounted

const PlaylotPlayerBase := preload("playlot_player_base.gd")
const PlaylotEntity := preload("entities/playlot_entity.gd")
const PlaylotPropNet := preload("net/playlot_prop_net.gd")

## The game's side of gs-sim's playlot module: `GSSimPlaylot` answers one question a call, `GSSimPlaylotTick` runs a whole
## stage of the tick. There is no script twin, so the library is required. A mod's [GSPropPaneImpacts] is still shown every mover.

const Candidate := GSNpcSenses.Candidate
const VehicleCommand := GSVehicleCommand
const Cleanup := GSPropSpawner.REASON_CLEANUP
const NATIVE := &"GSSimPlaylot"
const TICKS := &"GSSimPlaylotTick"
const ENTITIES := &"GSSimPlaylotEntities"
const PANE_HOOKS: PackedStringArray = ["note_body", "note_walker", "place_walker"]
const PANE_SYSTEM := "playlot pane impacts"

## gs-npc's API level with [method GSNpcSenses.update_targets].
const SENSES_BATCH_LEVEL := 17

var _native: RefCounted = GSNativeHooks.make(NATIVE, "the tick cannot run")
var _ticks: RefCounted = GSNativeHooks.make(TICKS, "the tick cannot run")
var _entities: RefCounted = GSNativeHooks.make(ENTITIES, "entities do not tick")
var _liquids_sent := false
var _senses_batch := -1
var _rows: Array[GSNpcInstance] = []
var _hits: GSPropPaneImpacts = null
var _hits_stock := false


## Notes this tick's fast bodies and players in [param hits], which tests each again.
func note_movers(hits: GSPropPaneImpacts, live: Array[GSPropInstance], players: Dictionary[Variant, Variant]) -> void:
	if not _stock(hits):
		_note_all(hits, live, players)
		return
	if _native == null:
		return
	var bodies: PackedInt32Array = _native.fast_bodies(live, GSPropPaneImpacts.FAST_SQ)
	var walkers: PackedInt32Array = _native.fast_walkers(players, GSPropPaneImpacts.FAST_SQ)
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
# native-twin: GSSimPlaylotTick.place_walkers
func place_walkers(hits: GSPropPaneImpacts, players: Dictionary[Variant, Variant]) -> void:
	if _ticks != null:
		_ticks.place_walkers(hits, players, not _stock(hits))


## Removes the debris in [param expiry] (id to time) that is due at [param now].
# native-twin: GSSimPlaylotTick.expire_debris
func expire_debris(expiry: Dictionary[Variant, Variant], props: GSPropSpawner, now: float) -> void:
	if _ticks != null:
		_ticks.expire_debris(expiry, props, now, GSPropSpawner.REASON_CLEANUP)


## Swings the doors in [param doors] (id to `{open, t}`) [param travel] of the way toward where each was told.
# native-twin: GSSimPlaylotTick.swing_doors
func swing_doors(doors: Dictionary[Variant, Variant], props: GSPropSpawner, io: Object, travel: float) -> void:
	if _ticks != null:
		_ticks.swing_doors(doors, props, io, travel)


## Everybody on foot against the toys: a walk into a ball pushes it, weight on a see-saw tips it.
func walk_into(toys: GSPropBodyBox, players: Dictionary[Variant, Variant], mass: float) -> void:
	if _ticks != null:
		_ticks.walk_into(toys, players, mass)


## Gives each player who has not had one their starting flashlight, asking [param starts] once if anybody needs it.
# native-twin: GSSimPlaylotTick.light_newcomers
func light_newcomers(players: Dictionary[Variant, Variant], starts: Callable) -> void:
	if _ticks != null:
		_ticks.light_newcomers(players, starts)


## The players as perception candidates into [param seen], and those with the [param armed] NPCs into [param all].
# native-twin: GSSimPlaylotTick.rebuild_candidates
func rebuild_candidates(seen: Array[Variant], all: Array[Variant], players: Dictionary[Variant, Variant], armed: Array[Variant]) -> void:
	if _ticks != null:
		_ticks.rebuild_candidates(seen, all, players, armed, GSNpcSenses.Candidate)


## The players as wave NPC candidates into [param out], their ids behind [param prefix].
# native-twin: GSSimPlaylotTick.wave_candidates
func wave_candidates(out: Array[Variant], players: Dictionary[Variant, Variant], prefix: String) -> void:
	if _ticks != null:
		_ticks.wave_candidates(out, players, GSNpcSenses.Candidate, prefix)


## Buoyancy, lava damage and melting for one step. [param surface] answers a material's surface.
# native-twin: GSSimPlaylotTick.liquid_tick
func liquid_tick(game: Node, liquids: Array[Variant], surface: Callable, step: float, gravity: float, melt_seconds: float) -> void:
	if _ticks != null:
		_ticks.liquid_tick(game, liquids, surface, step, gravity, melt_seconds, GSPropSpawner.REASON_CLEANUP)


## Turns each driver's movement keys into what their vehicle is asked for, before the chassis tick. The mapping is the game's,
## not gs-vehicle's, which has no input at all: W and S throttle (S brakes while the car still rolls forward), A and D steer,
## crouch brakes and jump is the handbrake. A passenger's keys do nothing.
# native-twin: GSSimPlaylotTick.drive_vehicles
func drive_vehicles(vehicles: Object, players: Dictionary[Variant, Variant]) -> void:
	if _ticks != null:
		_ticks.drive_vehicles(vehicles, players, GSVehicleCommand)


## Keeps each riding player's movement state on the seat they are in. gs-vehicle carries the rider's NODE; the timer, the NPC
## list, the HUD and [PlaylotPlayerNet] read [code]controller.state.position[/code]. After the vehicles tick, before the timers.
# native-twin: GSSimPlaylotTick.carry_riders
func carry_riders(vehicles: Object, players: Dictionary[Variant, Variant]) -> void:
	if _ticks != null:
		_ticks.carry_riders(vehicles, players)


## Forgets what was burning, for a new map.
func clear_melting() -> void:
	if _ticks != null:
		_ticks.clear_melting()


## The water step's volume of one live prop, m3.
# native-twin: GSSimPlaylotTick.volume_of
func volume_of(prop: GSPropInstance) -> float:
	return float(_ticks.volume_of(prop)) if _ticks != null else 1.0


## Has [method splashes] take the liquids' boxes again, and forget who was wet.
func clear_liquids() -> void:
	_liquids_sent = false


## Where a player, live prop or mirrored prop crossed into a liquid since the last frame.
# native-twin: GSSimPlaylot.splashes
func splashes(boxes: Array[AABB], tops: PackedFloat32Array, players: Dictionary[Variant, Variant], live: Array[GSPropInstance], nets: Dictionary[Variant, Variant]) -> PackedVector3Array:
	if _native == null:
		return PackedVector3Array()
	if not _liquids_sent:
		_liquids_sent = true
		_native.set_liquids(boxes, tops)
	return _native.splashes(players, live, nets)


## Looks for the armed NPCs among [param entities] in one gs-npc call, before any of them thinks, and marks each as looked for
## at [param tick]. One that asks on another clock, or is not marked, still looks for itself.
func sense(senses: Object, entities: Array[PlaylotEntity], candidates: Array[Variant], now: float, tick: int) -> void:
	if _senses_batch < 0:
		_senses_batch = 1 if GSAddonApi.build_level("gs_npc") >= SENSES_BATCH_LEVEL else 0
	if _senses_batch == 0 or _entities == null:
		return
	_rows.clear()
	_entities.rows_to_sense(entities, now, tick, _rows)
	if _rows.is_empty():
		return
	senses.update_targets(_rows, candidates, now, candidates.size())
	_rows.clear()


## Every entity's tick; a script is called only for a class with an `_entity_tick` or [method PlaylotEntity.entity_tick] of its own.
# native-twin: GSSimPlaylotEntities.tick
func tick_entities(entities: Array[PlaylotEntity], step: float) -> void:
	if _entities != null:
		_entities.tick(entities, step)


## The stock [method PlaylotEntity.entity_tick], for an override that calls it.
# native-twin: GSSimPlaylotEntities.tick_entity
func tick_entity(entity: PlaylotEntity, step: float) -> void:
	if _entities != null:
		_entities.tick_entity(entity, step)


## The stock `row_to_sense` of an armed NPC, for an override that calls it.
# native-twin: GSSimPlaylotEntities.soldier_row
func soldier_row(entity: PlaylotEntity, now: float, tick: int) -> GSNpcInstance:
	return _entities.soldier_row(entity, now, tick) as GSNpcInstance if _entities != null else null


## The armed NPC's `_entity_tick`, for a subclass that calls it; gs-sim ticks the stock one inside [method tick_entities].
# native-twin: GSSimPlaylotEntities.soldier_tick
func soldier_tick(entity: PlaylotEntity, step: float) -> void:
	if _entities != null:
		_entities.soldier_tick(entity, step)


## The armed NPC's `_drive_weapon`.
# native-twin: GSSimPlaylotEntities.drive_weapon
func drive_weapon(entity: PlaylotEntity) -> void:
	if _entities != null:
		_entities.drive_weapon(entity)


## The armed NPC's `holds_melee`.
# native-twin: GSSimPlaylotEntities.soldier_holds_melee
func soldier_holds_melee(entity: PlaylotEntity) -> bool:
	return _entities != null and bool(_entities.soldier_holds_melee(entity))


## Sets an armed NPC's weapon context back to a new one's values.
# native-twin: GSSimPlaylotEntities.soldier_context
func soldier_context(ctx: GSWeaponContext) -> Object:
	return _entities.soldier_context(ctx) if _entities != null else ctx


## [method PlaylotEntity.drive] on the library. False when it left the body alone, or turned it and could not face it:
## [param turn] is false for an entity with its own [method PlaylotEntity.look_at_direction].
func drive(body: RigidBody3D, direction: Vector3, speed: float, delta: float, grip: float, turn: bool) -> bool:
	return _native != null and bool(_native.drive(body, direction, speed, delta, grip, turn))


## [method PlaylotEntity.look_at_direction].
func look_at(body: RigidBody3D, direction: Vector3) -> void:
	if _native != null:
		var _turned: bool = _native.look_at(body, direction)


## The pull of one rope; nothing while slack. A null [param b] ties [param a] to [param b_local] in the world.
func hold_rope(a: RigidBody3D, b: RigidBody3D, a_local: Vector3, b_local: Vector3, length: float, bias: float, delta: float) -> void:
	if _native != null:
		var _pulled: bool = _native.hold_rope(a, b, a_local, b_local, length, bias, delta)


## Where in [param live] the bodies within [param reach] of [param centre] along the ground may be; the caller tests each again.
func near_bodies(live: Array[GSPropInstance], centre: Vector3, reach: float) -> PackedInt32Array:
	if _native == null:
		return PackedInt32Array()
	return _native.near_bodies(live, centre, reach)


## The positions of the [param nodes] within [param radius] of [param node], without itself.
func near_nodes(nodes: Array[PlaylotEntity], node: Node3D, radius: float) -> PackedVector3Array:
	if _native == null:
		return PackedVector3Array()
	return _native.near_nodes(nodes, node, radius)


## Every constraint, once when it is made; see [code]GSSimPlaylot.keep_constraint[/code].
# native-twin: GSSimPlaylot.keep_constraint
func keep_constraint(id: int, a: RigidBody3D, b: RigidBody3D, a_local: Vector3, b_local: Vector3, length: float, rope: bool) -> void:
	if _native != null:
		_native.keep_constraint(id, a, b, a_local, b_local, length, rope)


# native-twin: GSSimPlaylot.drop_constraint
func drop_constraint(id: int) -> void:
	if _native != null:
		_native.drop_constraint(id)


## Pulls every rope of the tick at once unless [param pull] is false; returns the constraints whose body has gone.
# native-twin: GSSimPlaylot.hold_ropes
func hold_ropes(bias: float, delta: float, pull: bool) -> PackedInt64Array:
	if _native == null:
		return PackedInt64Array()
	return _native.hold_ropes(bias, delta, pull)


## Whether [param hits] notes movers as gs-props does; a mod's own is shown every one of them.
func _stock(hits: GSPropPaneImpacts) -> bool:
	if hits != _hits:
		_hits = hits
		_hits_stock = not GSNativeHooks.overridden(hits, GSPropPaneImpacts, PANE_HOOKS, PANE_SYSTEM)
	return _hits_stock


static func _note_all(hits: GSPropPaneImpacts, live: Array[GSPropInstance], players: Dictionary[Variant, Variant]) -> void:
	for prop in live:
		if prop.node is RigidBody3D:
			hits.note_body(prop.node as RigidBody3D)
	for id: StringName in players:
		hits.note_walker(id, (players[id] as PlaylotPlayerBase).controller.state.velocity)
