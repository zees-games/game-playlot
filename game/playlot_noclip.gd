extends "playlot_world.gd"

## Whether a player may use noclip: `(player_id: StringName) -> bool`. Empty means solo rules (any mode but `off`); the server
## module assigns one that asks the player's admin session. See [member PlaylotConfig.noclip].
var noclip_policy: Callable = Callable()
