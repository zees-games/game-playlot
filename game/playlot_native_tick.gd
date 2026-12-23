extends RefCounted

const PlaylotPlayerBase := preload("playlot_player_base.gd")

## Which of a tick's bodies, players, debris and doors have any work, asked of GameSpice Sim's `GSSimPlaylot` in one call per stage
## instead of a script loop over every one of them. It only narrows: the game repeats its own test on what comes back and does the
## work, so with no library, [member enabled] off or a mod's own [GSPropPaneImpacts], it hands back everything and the game's loops
## are what they always were. Players walking into toys go to gs-props in one batch here too, where its version has one.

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

var _native: Object = null
var _looked := false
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


func _ready_for() -> bool:
	if not enabled:
		return false
	if not _looked:
		_looked = true
		if GSSim.has(MODULE):
			_native = ClassDB.instantiate(NATIVE)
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
