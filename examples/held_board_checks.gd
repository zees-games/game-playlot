extends RefCounted
## The held Tab board on a booted client: alt-tab with the key down sends no release event, so losing focus has to let go.


static func run(suite: GSGameCheckSuite, client: Node, which: String) -> void:
	var gone := true
	for what: int in [Node.NOTIFICATION_APPLICATION_FOCUS_OUT, Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT]:
		var key := InputEventKey.new()
		key.keycode = KEY_TAB
		key.physical_keycode = KEY_TAB
		key.pressed = true
		var taken: bool = client.call(&"_on_toggle_key", key)
		var board: Object = client.get(&"game_menu").scoreboard
		var up: bool = board.call(&"is_open")
		client.notification(what)
		gone = gone and taken and up and not board.call(&"is_open")
	suite._check(gone, "a held scoreboard goes when the window loses focus (%s)" % which)
