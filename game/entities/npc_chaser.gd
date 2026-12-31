extends "playlot_entity.gd"

## Walks toward the player it has committed to, and gives up when they get far enough.
##
## Extends a PATH rather than a class for the reason in `npc_wanderer.gd`: it is the
## shape an entity delivered in a gs-cloud pack must have.
##
## [b]It commits, and that is gs-npc's doing rather than this file's.[/b] The first
## version asked for the nearest player every tick, which at 128 Hz is the classic broken
## NPC: two players standing a metre apart made it turn back and forth for ever, and one
## who stepped behind a pillar made it forget instantly and walk away mid-swing.
## [method PlaylotEntity.target] goes through [GSNpcSenses], which acquires at one
## threshold, drops at a weaker one, and keeps chasing for a grace period measured from
## the last sighting.
##
## [b]It gives up, and that is a rule rather than a nicety.[/b] An NPC that chases for
## ever crosses the whole map, ends up in the middle of somebody's build, and cannot be
## escaped — so a sandbox fills with them and the only fix is `pg_props_clear`. The range
## is a catalogue field (`sight`), so a server that wants the other behaviour sets it high
## rather than editing this.

var _wander: Vector3 = Vector3.FORWARD


func _entity_ready() -> void:
	_wander = Vector3.FORWARD.rotated(
		Vector3.UP, float(npc.seed if npc != null else 0)
	)


## gs-sim runs this for every stock chaser; a subclass's own tick calls it here.
func _entity_tick(delta: float) -> void:
	if game != null:
		game.tick_native().brain_tick(self, delta)
