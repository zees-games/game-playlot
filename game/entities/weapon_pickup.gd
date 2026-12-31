extends "playlot_entity.gd"

## A weapon lying in the world. Walk over it and it is yours.
##
## Spawned from the Q menu's weapons tab (right click a weapon) and counted against the
## spawner's `weapons` limit, or dropped by an NPC that died holding one. Either way it is a
## prop, so a physics gun can throw it to somebody.

## The game's weapon id this gives.
var weapon_id: StringName = &""

## Seconds until it is cleaned up, or 0 for never. A dropped weapon is; a spawned one is not.
var lifetime: float = 0.0


func _entity_ready() -> void:
	weapon_id = StringName(tune_string(&"weapon", ""))


## gs-sim runs this for every stock pickup; a subclass's own tick calls it here.
func _entity_tick(delta: float) -> void:
	if game != null:
		game.tick_native().brain_tick(self, delta)
