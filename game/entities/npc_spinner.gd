extends "playlot_entity.gd"

## Spins in place and shoves whatever comes near it. A hazard, and a toy.
##
## Extends a PATH rather than a class for the reason in `npc_wanderer.gd`.
##
## [b]It shoves through the prop spawner's own list rather than a physics query.[/b]
## The spawner already knows every prop in the world and what owns it, so this is a
## walk over a dictionary instead of a shape cast every tick — and it means the shove
## respects exactly the same set of things a physics gun can touch, which is the
## answer a player expects when they ask why their frozen tower was not thrown about.

## gs-sim runs this for every stock spinner; a subclass's own tick calls it here.
func _entity_tick(delta: float) -> void:
	if game != null:
		game.tick_native().brain_tick(self, delta)
