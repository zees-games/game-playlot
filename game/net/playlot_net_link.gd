extends GSGameNetLink

const PlaylotNetLink := preload("playlot_net_link.gd")
const CHANNEL := "playlot.link"
const NODE_NAME := &"Playground"


func _init() -> void:
	channel = CHANNEL


## Makes the link; the caller places it (see [GSGameLink]).
static func attached_to(
	_parent: Node, p_bridge: Object, server: bool
) -> PlaylotNetLink:
	var link := PlaylotNetLink.new()
	link.bridge = p_bridge
	link.is_server = server
	return link


## Whether [param peer_id] is somebody a send could still reach: always over the loopback,
## and over a socket only while that peer is connected.
func can_reach(peer_id: int) -> bool:
	if loopback.is_valid():
		return true
	if not is_inside_tree() or multiplayer == null or not multiplayer.has_multiplayer_peer():
		return false
	return multiplayer.get_peers().has(peer_id)


