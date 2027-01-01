extends Node

## What a sandbox NPC's brain asks the world: the time, where somebody is, who is near.
##
## [b]A director without a spawner.[/b] gs-npc-ai's brain is written to be bound to a
## `GSNpcSpawner` and asks it four things by name — `now`, `candidate_position`,
## `npcs_near`, `path_toward` — never by type. The sandbox's NPCs are props first (budgeted,
## undoable, punt-able) and are deliberately not spawned by gs-npc, so this answers the
## same four questions from the Playlot instead, plus `all_npcs`, so gs-npc-ai's `GSNpcAiCrowd`
## spaces the brains from one native grid a tick, not a `npcs_near` scan per NPC. The squads,
## the sounds and the server's NPC skill hang off it as metadata, where the brain looks for them.

const PlaylotEntity := preload("entities/playlot_entity.gd")

var game: Node = null

## Seconds the world has run. The native tick (`GSSimPlaylotGame`) adds to it.
var _now: float = 0.0


func now() -> float:
	return _now


## Where candidate [param id] is — a player (`u3`) or an armed NPC (`n…`) — or
## [param fallback] when it is gone.
func candidate_position(id: StringName, fallback: Vector3 = Vector3.ZERO) -> Vector3:
	return game.call("candidate_position", id, fallback) if game != null else fallback


## Every armed NPC as a gs-npc instance, for gs-npc-ai's [GSNpcAiCrowd]: asked once a tick (when
## [method now] moves). Refills one array in place, so the tick allocates nothing; callers only read it.
# native-twin: GSSimPlaylotHeld.fill_npcs
func all_npcs() -> Array[GSNpcInstance]:
	if _lists != null:
		_lists.fill_npcs(_armed_list(), _all)
	return _all


## The game's `armed_npcs`, looked up once per game: the game edits that one array in place.
# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func _armed_list() -> Array:  # perf-lint: allow untyped_array the game's own armed_npcs, untyped there
	if _armed_of != game:
		_armed_of = game
		_armed = game.get(&"armed_npcs") if game != null else []  # perf-lint: allow dynamic_call once per game, then cached
	return _armed


var _all: Array[GSNpcInstance] = []
static var _lists: RefCounted = GSNativeHooks.make(&"GSSimPlaylotHeld", "armed creatures do not think")
var _armed: Array = []  # perf-lint: allow untyped_array the game's own armed_npcs, untyped there
var _armed_of: Node = null


## The armed NPCs within [param radius] of [param point], as gs-npc instances.
func npcs_near(point: Vector3, radius: float) -> Array:
	var out: Array = []

	if game == null:
		return out

	for entity in game.get("armed_npcs"):
		if not is_instance_valid(entity):
			continue

		var npc: Variant = entity.get("npc")

		if npc is GSNpcInstance and (entity as Node3D).global_position.distance_to(point) <= radius:
			out.append(npc)

	return out
