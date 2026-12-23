extends GSGameRealMatch

## Playlot's real-match capture on gs-game's shared GSGameRealMatch (docs/real-match.md there): the shipped client offline with bots, one stretch of play.
## The game has no map picker, so it plays the map it boots into.

## Playlot's menu ids carry no "map:" prefix and its catalogue may need downloads: the capture plays the map it boots into.
func _default_maps() -> PackedStringArray:
	return PackedStringArray(["boot"])


func _change_map(_map_id: String, _mode: String) -> GSResult:
	return GSResult.success(null)


## Playlot plays offline only on the `--offline` user arg (tools/real_match_shot.sh passes it), builds its own map and has no match node or server bots: it is playing once the client holds its player.
func _configure_client(c: Node) -> void:
	super._configure_client(c)
	c.set("fetch_content", false)


func _is_live() -> bool:
	var p: Variant = client.get("player")
	return p != null and is_instance_valid(p)


func _armed(me: Node, _clip: String) -> bool:
	return me != null and is_instance_valid(me) and me == client.get("player")


## Playlot's third person is a different motor, not a moved camera: the behind-right view only needs the body drawn whole, which the selfie view's `detached_view` does without switching motors (the default hook finds no toggle here and leaves the legs-only first-person body).
func _third_person(on: bool) -> void:
	var p: Variant = client.get("player")
	if p == null or not is_instance_valid(p):
		return
	p.detached_view = on
	p.refresh_body()


## Playlot has no bots offline, so the menu background still would be one figure on grass: it spawns NPCs, a crowd and props around the player, each under its own id (one id is rate limited).
func _arm(clip: String) -> Node:
	var me: Node = await super._arm(clip)
	if me == null or float(background.get("--background", 0.0)) <= 0.0:
		return me
	var game: Object = client.get("game")
	var body := me as Node3D
	var ids: Array[StringName] = [&"npc_soldier", &"npc_rebel", &"barrel", &"npc_hunter", &"npc_wanderer", &"sofa", &"npc_soldier_elite",
		&"npc_hopper", &"barrel", &"npc_rebel", &"npc_soldier", &"npc_chaser"]
	for i in ids.size():
		var away := Vector3.FORWARD.rotated(Vector3.UP, TAU * i / ids.size()) * (4.0 + 2.0 * (i % 3))
		var made: Object = game.props.spawn(ids[i], StringName("bg_%d" % i), body.global_position + away + Vector3.UP)
		print("REALMATCH_BG spawn %s at %s: %s" % [ids[i], body.global_position + away, made != null])
	return me
