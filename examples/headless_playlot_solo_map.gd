extends "res://examples/headless_playlot_collision_audit_and_materials.gd"
## headless_playlot: the console's `solo_map`, split from headless_playlot_client_boot.gd (size gate); client_boot calls it.

## `solo_map <id>` typed at the booted client's own console changes the map as M does, there and back: gs-server-deploy's
## live sweep drives the web match's map switch (a, b, a) this way and waits for each "map ready". Last, as the client goes next.
func _solo_map_switches_maps(client: PlaylotClient) -> void:
	var game: Playlot = client.playlot
	var console: GSConsoleController = client.presentation.console if client.presentation != null else null
	var home: StringName = game.maps.current.id if game.maps.current != null else &""
	var other: StringName = &""
	for def in game.maps.catalogue.available():
		if def.id != home and not Playlot.needs_download(def):
			other = def.id
			break
	var readied: Array[StringName] = []
	var on_ready := func(_m: Variant) -> void: readied.append(game.maps.current.id if game.maps.current != null else &"")
	game.map_ready.connect(on_ready)
	var reached := PackedStringArray()
	for id in [other, home]:
		var said: GSResult = console.submit("solo_map %s" % id) if console != null else GSResult.fail(GSError.CODE_STATE, "no console")
		var waited := 0
		while readied.size() < reached.size() + 1 and waited < 1200:
			await get_tree().process_frame
			waited += 1
		reached.append("%s (%s)" % [readied.back() if readied.size() > reached.size() else &"none", said.ok])
	game.map_ready.disconnect(on_ready)
	# map_ready comes before the client's load gate reopens (camera and player
	# land after it): wait for the state, bounded, rather than reading it at once.
	var gate_wait := 0
	while not client.gate.is_open() and gate_wait < 600:
		await get_tree().process_frame
		gate_wait += 1
	_check(home != &"" and other != &"", "there is a second map to switch to", "%s -> %s" % [home, other])
	_check(readied.size() == 2 and readied[0] == other, "`solo_map %s` typed at the console loads it, as M does" % other, ", ".join(reached))
	_check(readied.size() == 2 and readied[1] == home and client.gate.is_open(),
		"and `solo_map %s` goes back, the load gate open again" % home, "%s; gate after %d frames" % [", ".join(reached), gate_wait])
