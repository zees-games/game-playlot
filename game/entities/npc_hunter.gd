extends "playlot_entity.gd"

## A chaser with a **decision** rather than an `if`: gs-npc-ai's state machine and
## characteristics table, on top of gs-npc's senses.
##
## [b]`npc_chaser.gd` is still here and is still correct, and this is not a replacement for
## it.[/b] That one is thirty lines and does one thing; this one is what the same NPC looks
## like when a game wants it to be an opponent rather than a hazard. Both are in the
## catalogue, because a sandbox wants the cheap one for filling a room with and the
## expensive one for the arena — and because keeping both is the only honest way to say
## what the addon actually bought.
##
## What it buys, concretely:
##
## - **A reaction time.** `GSNpcAiCharacter` is the arena shooters' characteristics
##   table, and
##   `has_reacted()` is the gate every "act on what you see" branch belongs behind. An NPC
##   that turns and commits on the tick it first perceives somebody is one no player can
##   ever surprise, and that is the difference between a bot and a target.
## - **A character per NPC, which the server moves rather than replaces.** Each one gets its
##   own seed from its spawn (`npc.seed`), so twenty of them do not all react at the same moment —
##   which reads as a firing squad and is the bug the seeding exists to prevent. `npc_skill`
##   and `npc_reaction_scale` ([member Playlot.npc_skill]) shift it live.
## - **Separation.** Twelve of these converging on one player climb each other, and the one
##   on top has a horizontal offset of nothing from the one below: it chases perfectly at a
##   dead stop with every number about it correct. The chase is spaced from the entities near it.
## - **A machine rather than a tree**, because there are four states and the transitions
##   between them are the whole design. A tree here would be four leaves under a selector
##   pretending to be a hierarchy.
##
## [b]`extends` a PATH, not a class.[/b] A brain is named by path in the catalogue and a
## mounted gs-cloud pack's `class_name` globals are not registered in the host, so an
## entity that named a class could only ever ship inside a build.

const STATE_PATROL := &"patrol"
const STATE_ALERT := &"alert"
const STATE_CHASE := &"chase"
const STATE_LOST := &"lost"

## The decision, and the memory it is made against.
var machine: GSNpcAiMachine = null
var blackboard: GSNpcAiBlackboard = null
var context: GSNpcAiContext = null
var character: GSNpcAiCharacter = null

## The character as the catalogue named it, before the server's skill moved it.
var _base_character: GSNpcAiCharacter = null
var _skill_revision: int = -1

var _heading: Vector3 = Vector3.FORWARD
var _stand_off: float = 1.8
var _speed: float = 5.0

## What the machine's states run. Held here: a `Callable` does not keep it alive.
var _mind: RefCounted = GSNativeHooks.make(&"GSSimPlaylotHunter", "a hunter stands still")


# hot-script: rules runs on a player, entity or button event. Per-tick work here: WRITE IT IN RUST.
func _entity_ready() -> void:
	if _mind == null:
		return

	_speed = tune(&"speed", 5.0)
	_stand_off = tune(&"stand_off", 1.8)

	# [b]A character per NPC, seeded from the spawn.[/b] A preset is one resource, and
	# twenty NPCs sharing it share a seed — so every one of them reacts at the same
	# moment, which reads as a firing squad. `with_seed` is the one call that prevents it.
	_base_character = GSNpcAiCharacter.preset(tune_string(&"skill", "normal")).with_seed(
		npc.seed if npc != null else 0
	)

	blackboard = GSNpcAiBlackboard.new()
	context = GSNpcAiContext.make(npc, self, blackboard)
	_mind.refresh_character(self)

	_heading = Vector3.FORWARD.rotated(
		Vector3.UP, float(npc.seed if npc != null else 0)
	)

	machine = GSNpcAiMachine.new()

	machine.add(
		GSNpcAiState.make(STATE_PATROL, Callable(_mind, &"patrol"))
			.when(Callable(_mind, &"sees_somebody"), STATE_ALERT)
	)
	machine.add(
		# [b]ALERT is where the reaction time is spent, and it is a state rather than a
		# check inside CHASE.[/b] An NPC that "reacted" by standing perfectly still for a
		# third of a second and then sprinting is a different thing from one that turns to
		# look and then sprints — and only the second reads as having noticed you.
		GSNpcAiState.make(STATE_ALERT, Callable(_mind, &"turn_toward"))
			.when(Callable(_mind, &"lost"), STATE_LOST)
			.when(Callable(_mind, &"reacted"), STATE_CHASE)
	)
	machine.add(
		GSNpcAiState.make(STATE_CHASE, Callable(_mind, &"chase"))
			.when(Callable(_mind, &"lost"), STATE_LOST)
	)
	machine.add(
		# [b]LOST has a floor as well as a condition.[/b] Without the timer an NPC on the
		# edge of its sight range flickers between CHASE and PATROL every tick, which
		# looks like a fit — the classic broken NPC this family already documented once.
		GSNpcAiState.make(STATE_LOST, Callable(_mind, &"search"))
			.when(Callable(_mind, &"sees_somebody"), STATE_ALERT)
			.after(tune(&"give_up_seconds", 2.5), STATE_PATROL)
	)

	var started := machine.go_to(context, STATE_PATROL)

	if not started.ok:
		GSLog.warn("playlot.npc", "a hunter could not start patrolling", {
			"why": started.error.message,
		})


# hot-script: hook the native tick asks it only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
func _entity_tick(delta: float) -> void:
	if game != null:
		game.tick_native().brain_tick(self, delta)


func describe() -> Dictionary:
	var out := super.describe()
	out["state"] = String(machine.current()) if machine != null else "?"
	out["skill"] = character.id if character != null else &""
	return out
