extends GSSimPlaylotGrenades

## What flash, smoke and incendiary grenades leave behind, on the authority: fc_weapons' [GSUtilityZones]
## does the zones and the blinds, and this plugs the sandbox's bodies, world trace and hurt path into it.
## The projectile layer builds one, sets each utility blast off through it and ages it, all in Rust
## (gs-sim's `playlot_port/zones.rs`, `blasts.rs`, `flight.rs`).

## A cloud or a fire to draw, as [method AwGrenadeFx.show] reads it. Offline play shows it; a server sends it.
signal effect(info: Dictionary)

## A flash blinded the player [param player_id] for [param seconds].
signal blinded(player_id: StringName, seconds: float, strength: float)

## The zones, ticked with the projectiles.
var zones := GSUtilityZones.new()

## The layer whose blasts are turned into zones; set by [method bind].
var projectiles: Node = null

## Fire zones in the world: `{position, radius, left}`, so a pulse can find who stands in one.
var _regions: Array[Dictionary] = []
## gs-npc's senses, when the game has them: a smoke cloud registers a sight blocker there. Set by the world.
var senses: GSNpcSenses = null
## Smoke clouds up: `{id, left}`, the blocker's id in [member senses] and its seconds to go.
var _blockers: Array[Dictionary] = []


func bind(layer: Node) -> void:
	projectiles = layer
	zones.victims = zone_victims
	zones.los = zone_sees
	zones.damage = zone_damage
	zones.effect.connect(zone_effect)


func clear() -> void:
	zones.clear()
	_drop_blockers()
	_regions.clear()


func active_smokes() -> int:
	return zones.active_smokes()


func active_fires() -> int:
	return zones.active_fires()


func describe() -> Dictionary:
	return zones.describe()


func _drop_blockers() -> void:
	for b in _blockers:
		if senses != null:
			senses.remove_sight_blocker(int(b["id"]))

	_blockers.clear()
