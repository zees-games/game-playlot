extends GSSimPlaylotWeaponNet

## Carries the weapon layer over the link: drop events out, a joiner's snapshot, a client's events
## into the mirror, and the server's hand-over of a gun. Lives beside the bridge to keep it under
## its size gate; it reaches the bridge's send and tool calls by name.

var _bridge: Object = null
var _watched: GSWeaponDrops = null


func attach(bridge: Object) -> void:
	_bridge = bridge
