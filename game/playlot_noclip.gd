extends "playlot_world.gd"

## Whether a player may use noclip: `(player_id: StringName) -> bool`. Empty means solo rules (any mode but `off`); the server
## module assigns one that asks the player's admin session. See [member PlaylotConfig.noclip].
var noclip_policy: Callable = Callable()


## Whether [param id] may noclip under the config and [member noclip_policy].
func may_noclip(id: StringName) -> bool:
	var mode := "permission" if config == null else config.noclip
	if mode == "off":
		return false
	if mode == "everyone" or not noclip_policy.is_valid():
		return true
	return bool(noclip_policy.call(id))
