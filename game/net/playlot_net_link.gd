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


