extends RefCounted

const PlaylotEntity := preload("entities/playlot_entity.gd")

## The game's side of gs-sim's playlot module: `GSSimPlaylot` answers one question a call, `GSSimPlaylotTick` runs a whole
## stage of the tick. There is no script twin, so the library is required.

const Candidate := GSNpcSenses.Candidate
var VehicleCommand: Variant = GSVehicleCommand
const Cleanup := GSPropSpawner.REASON_CLEANUP
const NATIVE := &"GSSimPlaylot"
const TICKS := &"GSSimPlaylotTick"
const ENTITIES := &"GSSimPlaylotEntities"

var _native: RefCounted = GSNativeHooks.make(NATIVE, "the tick cannot run")
var _ticks: RefCounted = GSNativeHooks.make(TICKS, "the tick cannot run")
var _entities: RefCounted = GSNativeHooks.make(ENTITIES, "entities do not tick")
var _rows: Array[GSNpcInstance] = []


## Forgets what was burning, for a new map.
func clear_melting() -> void:
	if _ticks != null:
		_ticks.clear_melting()


## The water step's volume of one live prop, m3.
# native-twin: GSSimPlaylotTick.volume_of
func volume_of(prop: GSPropInstance) -> float:
	return float(_ticks.volume_of(prop)) if _ticks != null else 1.0


## The stock [method PlaylotEntity.entity_tick], for an override that calls it.
# native-twin: GSSimPlaylotEntities.tick_entity
func tick_entity(entity: PlaylotEntity, step: float) -> void:
	if _entities != null:
		_entities.tick_entity(entity, step)


## The stock `row_to_sense` of an armed NPC, for an override that calls it.
# native-twin: GSSimPlaylotEntities.soldier_row
func soldier_row(entity: PlaylotEntity, now: float, tick: int) -> GSNpcInstance:
	return _entities.soldier_row(entity, now, tick) as GSNpcInstance if _entities != null else null


## The armed NPC's `_entity_tick`, for a subclass that calls it; gs-sim ticks the stock one inside `GSSimPlaylotEntities.tick`.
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


## The stock tick of a wanderer, chaser or spinner, for a subclass that calls it.
# hot-script: hook the native tick asks it only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
func brain_tick(entity: Node3D, step: float) -> void:
	if _entities != null:
		_entities.brain_tick(entity, step)


# hot-script: hook the native tick asks it only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
func wanderer_reconsider(entity: Node3D, speed: float) -> void:
	if _entities != null:
		_entities.wanderer_reconsider(entity, speed)


# hot-script: hook the native tick asks it only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
func wanderer_heading(entity: Node3D) -> Vector3:
	return _entities.wanderer_heading(entity) if _entities != null else Vector3.FORWARD


# hot-script: hook the native tick asks it only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
func target_of(entity: Node3D) -> Node3D:
	return _entities.target_of(entity) if _entities != null else null


func on_ground(entity: Node3D, reach: float) -> bool:
	return _entities != null and bool(_entities.on_ground(entity, reach))


# hot-script: hook the native tick asks it only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
func hop(entity: Node3D, speed: float) -> bool:
	return _entities != null and bool(_entities.hop(entity, speed))


# hot-script: hook the native tick asks it only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
func soldier_damage(entity: Node3D, amount: float, by: StringName) -> void:
	if _entities != null:
		_entities.soldier_damage(entity, amount, by)


## Every constraint, once when it is made; see [code]GSSimPlaylot.keep_constraint[/code].
# native-twin: GSSimPlaylot.keep_constraint
func keep_constraint(id: int, a: RigidBody3D, b: RigidBody3D, a_local: Vector3, b_local: Vector3, length: float, rope: bool) -> void:
	if _native != null:
		_native.keep_constraint(id, a, b, a_local, b_local, length, rope)


# native-twin: GSSimPlaylot.drop_constraint
func drop_constraint(id: int) -> void:
	if _native != null:
		_native.drop_constraint(id)
