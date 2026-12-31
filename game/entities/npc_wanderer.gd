extends "playlot_entity.gd"

## Walks about, turns when it is bored or stuck, and hops if the catalogue asks it to.
##
## [b]`extends` a PATH, not a class, and that is the point of this file.[/b] It is the
## template an entity delivered in a gs-cloud pack copies, and a mounted pack's
## `class_name` globals are not registered in the host — measured, and written down in
## game-dev/docs/bugs-found.md — so every cross-file type reference inside a pack fails to
## compile while `extends "res://x.gd"` works. Writing the shipped entities the way a
## delivered one has to be written is what keeps that path honest: if it ever stopped
## working, these would stop working with it.
##
## [b]Two catalogue entries run this file.[/b] `npc_wanderer` is the default and
## `npc_hopper` is the same script at a lower speed with `hop` set, which is what
## [method PlaylotEntity.tune] exists for — the alternative is a second script that
## differs by two numbers and drifts from this one.

var _heading: Vector3 = Vector3.FORWARD
var _next_turn: float = 0.0
var _rng := RandomNumberGenerator.new()


func _entity_ready() -> void:
	# Seeded from the spawn rather than randomised, so two wanderers spawned in the
	# same place do not walk in lockstep for ever — and so a headless test that spawns
	# one gets the same walk every run. Props are server-authoritative and never
	# predicted, so nothing here has to agree with a client.
	_rng.seed = hash(npc.seed if npc != null else 0)

	_heading = _random_heading()
	_next_turn = tune(&"turn_seconds", 3.0)


## gs-sim runs this for every stock wanderer; a subclass's own tick calls it here.
func _entity_tick(delta: float) -> void:
	if game != null:
		game.tick_native().brain_tick(self, delta)


## Picks a new heading, turned round when the last one went nowhere. gs-sim calls it only on a class that overrides it.
func _reconsider(speed: float) -> void:
	if game != null:
		game.tick_native().wanderer_reconsider(self, speed)


func _random_heading() -> Vector3:
	return game.tick_native().wanderer_heading(self) if game != null else _heading
