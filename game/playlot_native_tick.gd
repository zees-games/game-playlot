extends RefCounted

const PlaylotPlayerBase := preload("playlot_player_base.gd")
const PlaylotEntity := preload("entities/playlot_entity.gd")
const PlaylotPropNet := preload("net/playlot_prop_net.gd")

## Asks `GSSimPlaylot` once per stage which bodies, players, debris and doors have work this tick. It only narrows: the game
## repeats its own test and does the work, so with no library, [member enabled] off or a mod's [GSPropPaneImpacts] it returns
## everything. Players walking into toys also go to gs-props in one batch, where its version has one.

const MODULE := &"playlot"
const NATIVE := &"GSSimPlaylot"
const PANE_HOOKS: PackedStringArray = ["note_body", "note_walker"]
const PANE_SYSTEM := "playlot pane impacts"

## Ask the library when it is there, in every game.
static var enabled := true
## Work out the script's answer beside each native one, count what was compared and what differed, and use the script's.
static var verify := false
static var compared := 0
static var mismatches := 0
## Calls answered by the library, a stage each, and the toy batches.
static var movers_ran := 0
static var debris_ran := 0
static var doors_ran := 0
static var toys_ran := 0
## A toy NPC's steps and searches answered by the library, and the armed NPCs whose senses went in one batch.
static var steps_ran := 0
static var searches_ran := 0
static var sensed_ran := 0
static var ropes_ran := 0
## Ticks whose prop pull, and frames whose splash check, the library made.
static var pulls_ran := 0
static var splashes_ran := 0

## gs-npc's API level with [method GSNpcSenses.update_targets].
const SENSES_BATCH_LEVEL := 17

var _native: Object = null
var _looked := false
## Whether the library has the NPC calls too (gs-sim API 16).
var _has_steps := false
var _has_ropes := false
var _has_frame := false
var _liquids_sent := false
var _senses_batch := -1
var _rows: Array[GSNpcInstance] = []
var _hits: GSPropPaneImpacts = null
var _hits_stock := false
var _toys: GSPropBodyBox = null
var _toys_batch := false

var _feet := PackedVector3Array()
var _velocities := PackedVector3Array()
var _radii := PackedFloat64Array()
var _heights := PackedFloat64Array()
var _grounded := PackedVector3Array()


## Notes this tick's fast bodies and players in [param hits], which tests each again.
func note_movers(hits: GSPropPaneImpacts, live: Array[GSPropInstance], players: Dictionary) -> void:  # perf-lint: allow untyped_array the game's own player table
	if not _ready_for() or not _stock(hits):
		_note_all(hits, live, players)
		return
	movers_ran += 1
	var bodies: PackedInt32Array = _native.call(&"fast_bodies", live, GSPropPaneImpacts.FAST_SQ)  # perf-lint: allow dynamic_call one call a tick
	var walkers: PackedInt32Array = _native.call(&"fast_walkers", players, GSPropPaneImpacts.FAST_SQ)  # perf-lint: allow dynamic_call one call a tick
	if verify:
		_compare(bodies == _fast_bodies_script(live))
		_compare(walkers == _fast_walkers_script(players))
		_note_all(hits, live, players)
		return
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


## The debris in [param expiry] (id to time) that may be due at [param now].
func due(expiry: Dictionary, now: float) -> PackedInt64Array:  # perf-lint: allow untyped_array the game's own debris table
	if not _ready_for():
		return PackedInt64Array(expiry.keys())
	debris_ran += 1
	var ids: PackedInt64Array = _native.call(&"due", expiry, now)  # perf-lint: allow dynamic_call one call a tick
	if verify:
		_compare(ids == _due_script(expiry, now))
		return PackedInt64Array(expiry.keys())
	return ids


## The doors in [param doors] (id to `{open, t}`) that may still have to move.
func swinging(doors: Dictionary) -> PackedInt64Array:  # perf-lint: allow untyped_array the game's own door table
	if not _ready_for():
		return PackedInt64Array(doors.keys())
	doors_ran += 1
	var ids: PackedInt64Array = _native.call(&"swinging", doors)  # perf-lint: allow dynamic_call one call a tick
	if verify:
		_compare(ids == _swinging_script(doors))
		return PackedInt64Array(doors.keys())
	return ids


## Everybody on foot against the toys: a walk into a ball pushes it, weight on a see-saw tips it. A push only writes a loose toy's
## speed and a weight only a hinged one's spin, so all the pushes may go before all the weights.
func walk_into(toys: GSPropBodyBox, players: Dictionary, mass: float) -> void:  # perf-lint: allow untyped_array the game's own player table
	_feet.clear()
	_velocities.clear()
	_radii.clear()
	_heights.clear()
	_grounded.clear()
	for id: StringName in players:
		var player: PlaylotPlayerBase = players[id]
		if player.riding:
			continue
		var state := player.controller.state
		if state == null:
			continue
		var tunables := player.controller.tunables
		_feet.append(state.position)
		_velocities.append(state.velocity)
		_radii.append(tunables.radius if tunables != null else 0.35)
		_heights.append(lerpf(tunables.stand_height, tunables.crouch_height, state.crouch_fraction) if tunables != null else 1.8)
		if state.is_grounded():
			_grounded.append(state.position)
	if _feet.is_empty():
		return
	if toys != _toys:
		_toys = toys
		_toys_batch = toys.has_method(&"push_all")  # perf-lint: allow dynamic_call once a map, when its toys change
	if enabled and _toys_batch:
		toys_ran += 1
		var _pushed: int = toys.call(&"push_all", _feet, _velocities, _radii, _heights)  # perf-lint: allow dynamic_call one call a tick; gs-props API 15, over this game's floor
	else:
		for at in _feet.size():
			var _pushed := toys.push_from(_feet[at], _velocities[at], _radii[at], _heights[at])
	for feet in _grounded:
		var _bore := toys.stand_on(feet, mass)


## [method PlaylotPropNet.pull] for every behaviour in [param nets], the stock ones in one library call; one with its own
## script, or with ropes, still pulls itself. False when the library did nothing, and the caller then pulls them all.
# native-twin: GSSimPlaylot.pull_props
func pull_props(nets: Dictionary) -> bool:  # perf-lint: allow untyped_array the bridge's own behaviour table
	if verify or not _ready_for() or not _has_frame:
		return false
	pulls_ran += 1
	var left: PackedInt64Array = _native.call(&"pull_props", nets, PlaylotPropNet)  # perf-lint: allow dynamic_call one call a tick
	for instance_id in left:
		(nets[instance_id] as PlaylotPropNet).pull()
	return true


## Has [method splashes] take the liquids' boxes again, and forget who was wet.
# native-twin: GSSimPlaylot.set_liquids
func forget_liquids() -> void:
	_liquids_sent = false


## Where a player, live prop or mirrored prop crossed into a liquid since the last frame, or null when the library cannot say.
# native-twin: GSSimPlaylot.splashes
func splashes(boxes: Array[AABB], tops: PackedFloat32Array, players: Dictionary, live: Array[GSPropInstance], nets: Dictionary) -> Variant:  # perf-lint: allow untyped_array the game's own tables
	if verify or not _ready_for() or not _has_frame:
		return null
	if not _liquids_sent:
		_liquids_sent = true
		_native.call(&"set_liquids", boxes, tops)  # perf-lint: allow dynamic_call once a map
	splashes_ran += 1
	return _native.call(&"splashes", players, live, nets)  # perf-lint: allow dynamic_call one call a frame


## Looks for the armed NPCs among [param entities] in one gs-npc call, before any of them thinks, and marks each as looked for
## at [param tick]. One that asks on another clock, or is not marked, still looks for itself.
func sense(senses: GSNpcSenses, entities: Array[PlaylotEntity], candidates: Array, now: float, tick: int) -> void:  # perf-lint: allow untyped_array the game's own candidate list
	if not enabled:
		return
	if _senses_batch < 0:
		_senses_batch = 1 if GSAddonApi.build_level("gs_npc") >= SENSES_BATCH_LEVEL else 0
	if _senses_batch == 0:
		return
	_rows.clear()
	for entity in entities:
		if not is_instance_valid(entity):
			continue
		var row := entity.row_to_sense(now, tick)
		if row != null:
			_rows.append(row)
	if _rows.is_empty():
		return
	sensed_ran += _rows.size()
	senses.call(&"update_targets", _rows, candidates, now, candidates.size())  # perf-lint: allow dynamic_call one call a tick; over this game's gs-npc floor
	_rows.clear()


## [method PlaylotEntity.drive] on the library. False when it did nothing, and the script then decides.
func drive(body: RigidBody3D, direction: Vector3, speed: float, delta: float, grip: float) -> bool:
	if verify or not _ready_for() or not _has_steps:
		return false
	steps_ran += 1
	return _native.call(&"drive", body, direction, speed, delta, grip)  # perf-lint: allow dynamic_call one call for the whole step


## [method PlaylotEntity.look_at_direction], as [method drive].
func look_at(body: RigidBody3D, direction: Vector3) -> bool:
	if verify or not _ready_for() or not _has_steps:
		return false
	steps_ran += 1
	return _native.call(&"look_at", body, direction)  # perf-lint: allow dynamic_call one call for the whole step


## The pull of one rope. True when the library answered for it, slack or not; the script then has nothing to do.
func hold_rope(a: RigidBody3D, b: RigidBody3D, a_local: Vector3, b_local: Vector3, length: float, bias: float, delta: float) -> bool:
	if verify or not _ready_for() or not _has_ropes:
		return false
	ropes_ran += 1
	var _pulled: bool = _native.call(&"hold_rope", a, b, a_local, b_local, length, bias, delta)  # perf-lint: allow dynamic_call one call a rope
	return true


## Where in [param live] the bodies within [param reach] of [param centre] along the ground may be; the caller tests each again.
func near_bodies(live: Array[GSPropInstance], centre: Vector3, reach: float) -> PackedInt32Array:
	if _ready_for() and _has_steps:
		searches_ran += 1
		var found: PackedInt32Array = _native.call(&"near_bodies", live, centre, reach)  # perf-lint: allow dynamic_call one call a search
		if not verify:
			return found
		_compare(found == _near_bodies_script(live, centre, reach))
	return _near_bodies_script(live, centre, reach)


## The positions of the [param nodes] within [param radius] of [param node], without itself.
func near_nodes(nodes: Array[PlaylotEntity], node: Node3D, radius: float) -> PackedVector3Array:
	if _ready_for() and _has_steps:
		searches_ran += 1
		var found: PackedVector3Array = _native.call(&"near_nodes", nodes, node, radius)  # perf-lint: allow dynamic_call one call a search
		if not verify:
			return found
		_compare(found == _near_nodes_script(nodes, node, radius))
	return _near_nodes_script(nodes, node, radius)


# hot-script: binds the library once, then only returns the cached answer
func _ready_for() -> bool:
	if not enabled:
		return false
	if not _looked:
		_looked = true
		if GSSim.has(MODULE):
			_native = ClassDB.instantiate(NATIVE)
			_has_steps = _native != null and _native.has_method(&"near_nodes")  # perf-lint: allow dynamic_call once per instance, an older library lacks it
			_has_ropes = _native != null and _native.has_method(&"hold_rope")  # perf-lint: allow dynamic_call once per instance, an older library lacks it
			_has_frame = _native != null and _native.has_method(&"pull_props")  # perf-lint: allow dynamic_call once per instance, an older library lacks it
	return _native != null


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


static func _compare(same: bool) -> void:
	compared += 1
	if not same:
		mismatches += 1


static func _fast_bodies_script(live: Array[GSPropInstance]) -> PackedInt32Array:
	var out := PackedInt32Array()
	for at in live.size():
		var body := live[at].node as RigidBody3D
		if body != null and body.linear_velocity.length_squared() > GSPropPaneImpacts.FAST_SQ:
			out.append(at)
	return out


static func _fast_walkers_script(players: Dictionary) -> PackedInt32Array:  # perf-lint: allow untyped_array the game's own player table
	var out := PackedInt32Array()
	var at := 0
	for id: StringName in players:
		if (players[id] as PlaylotPlayerBase).controller.state.velocity.length_squared() > GSPropPaneImpacts.FAST_SQ:
			out.append(at)
		at += 1
	return out


static func _near_bodies_script(live: Array[GSPropInstance], centre: Vector3, reach: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	for at in live.size():
		var body := live[at].node as RigidBody3D
		if body == null:
			continue
		var away := body.global_position - centre
		away.y = 0.0
		var distance := away.length()
		if not (distance < 0.01 or distance > reach):
			out.append(at)
	return out


static func _near_nodes_script(nodes: Array[PlaylotEntity], node: Node3D, radius: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	for other in nodes:
		if other != node and is_instance_valid(other) and other.global_position.distance_to(node.global_position) <= radius:
			out.append(other.global_position)
	return out


static func _due_script(expiry: Dictionary, now: float) -> PackedInt64Array:  # perf-lint: allow untyped_array the game's own debris table
	var out := PackedInt64Array()
	for id: int in expiry:
		if now >= float(expiry[id]):
			out.append(id)
	return out


static func _swinging_script(doors: Dictionary) -> PackedInt64Array:  # perf-lint: allow untyped_array the game's own door table
	var out := PackedInt64Array()
	for id: int in doors:
		var door: Dictionary = doors[id]  # perf-lint: allow untyped_array the game's own door row; verify only, never in a normal tick
		if not is_equal_approx(float(door["t"]), 1.0 if bool(door["open"]) else 0.0):
			out.append(id)
	return out
