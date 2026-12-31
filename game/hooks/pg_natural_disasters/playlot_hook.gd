extends Node3D

## The playlot's side of natural-disasters: one Addons-tab entry per disaster kind.
##
## [b]An adapter beside the addon, not a change to it.[/b] natural-disasters knows nothing of
## the playlot and should not; this file is the only place that knows both. It lives in
## its own folder so the addon itself can stay a symlink to its own repository
## (`ln -s ../../natural-disasters/addons/natural_disasters addons/natural_disasters`), and
## when that link is absent the hook registers nothing and the playlot starts as before.
##
## Paths are loaded rather than named: a script that mentioned `GSDisasterManager` would
## not compile in a checkout without the addon.

const MANAGER := "res://addons/natural_disasters/runtime/gs_disaster_manager.gd"

const PlaylotAddons := preload("../../playlot_addons.gd")
const PlaylotSetup := preload("../../playlot_setup.gd")
const PlaylotPlayerBase := preload("../../playlot_player_base.gd")

## The addon's GSDisasterManager, or null when it is not linked. Untyped on purpose: naming its
## class would stop this script compiling in a checkout without the addon.
var manager: Node = null
var _host: PlaylotSetup = null

## The host again, when it has a `ragdolls` member (the server does not; a client host would).
var _ragdoll_host: Node = null

## The bodies a storm may throw, gathered natively: the world's, and with `disaster_fling_extra` the group
## `disaster_bodies` and the live ragdolls. Held here because a Callable does not keep a RefCounted alive.
var _hooks: RefCounted = GSNativeHooks.make(&"GSSimPlaylotHooks", "a disaster throws no props")

## Returned by [method _players]: the manager walks it at once and keeps nothing, so one buffer is reused.
var _players_buf: Array[Node3D] = []


func playlot_register(menu: PlaylotAddons.Menu) -> void:
	_setup(menu)


## The client half: draw what the authority announced. [param msg] is the untyped dictionary
## the wire decoded; a typed one would be refused by the call.
func playlot_receive(msg: Variant) -> void:
	_on_receive(msg)


func _setup(menu: PlaylotAddons.Menu) -> void:
	if not ResourceLoader.exists(MANAGER):
		GSLog.info("pg.addons", "natural-disasters is not linked; no disasters in the menu")
		return

	_host = menu.host as PlaylotSetup
	if _host != null and "ragdolls" in _host:
		_ragdoll_host = _host
	manager = (load(MANAGER) as GDScript).new()
	manager.set("authority", menu.authoritative)
	# The sandbox's props are the bodies a tornado should throw, wherever they were put.
	if _hooks != null:
		manager.set("bodies_fn", Callable(_hooks, &"bodies").bind(_host, _ragdoll_host))
	# Without these a tornado never reaches a player: they are not in the addon's group, and a
	# controller overwrites a plain velocity write on its next tick.
	manager.set("players_fn", _players)
	manager.set("player_push_fn", _push_player)
	manager.set("send_fn", menu.send_fn)
	add_child(manager)

	for kind_id in manager.call("kind_ids"):
		var kind: Object = manager.call("get_kind", StringName(kind_id))
		var label: String = str(kind.get("display_name"))
		menu.add_item(
			str(kind_id), label if label != "" else String(kind_id).capitalize(),
			_on_start.bind(StringName(kind_id)), "Disasters",
			"Starts a %s where you are looking." % String(kind_id)
		)


func _on_receive(msg: Variant) -> void:
	if manager != null:
		var received: GSResult = manager.call("receive", msg)
		GSLog.result("pg.addons", "a disaster message", received)


func _on_start(ctx: PlaylotAddons.Context, kind_id: StringName) -> GSResult:
	if manager == null:
		return GSResult.fail(GSError.CODE_STATE, "natural-disasters is not linked")

	var overrides := {"origin": ctx.at}
	var started: GSResult = manager.call("start", kind_id, overrides)
	if started.ok and started.value != null:
		# One undo entry per spawn; stopping it sends the stop message every client's view obeys.
		var event_id: int = int(started.value.get("id"))
		ctx.push_undo(_on_stop.bind(event_id))
	return started


func _on_stop(event_id: int) -> void:
	if manager != null:
		manager.call("stop", event_id)


func _players() -> Array[Node3D]:
	_players_buf.clear()
	if _host == null:
		return _players_buf
	for key in _host.players:
		var body: Variant = _host.players[key]
		if body is Node3D and is_instance_valid(body):
			_players_buf.append(body as Node3D)
	return _players_buf


func _push_player(player: Node3D, dv: Vector3, _ev: Object) -> void:
	var based := player as PlaylotPlayerBase
	if based != null and based.controller != null:
		based.controller.apply_external_velocity(dv)
