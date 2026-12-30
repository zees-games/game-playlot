extends RefCounted

## The players' movement tick as one native loop: gs-player-controller's roster rows, one row a player, walked by
## GSSimRosterLanes. The commands are sampled first, then everybody moves in one call, each against the hulls its own view
## drew when the rules ask (mp_solidplayers_unlag). A player whose class has its own [method PlaylotPlayer.simulate] or
## [method PlaylotPlayer.step_controller] is stepped through it; so is everybody while the rows cannot run (an older addon,
## the motor's profiler on, a client's own hull view).

const PlaylotPlayer := preload("playlot_player.gd")
const ROSTER_ROWS := "res://addons/gs_player_controller/fp/nodes/gs_fps_roster_rows.gd"
## A player's step a subclass may have made its own.
const PLAYER_STEPS: PackedStringArray = ["simulate", "step_controller"]

var _game: Node = null
var _rows: RefCounted = null
var _walker: RefCounted = GSNativeHooks.make(&"GSSimPlaylotPlayers", "players do not move")
var _seated: Array[PlaylotPlayer] = []
var _ids: Array[Variant] = []
var _own := PackedByteArray()
var _stale := true


func _init(game: Node) -> void:
	_game = game
	game.player_added.connect(_on_roster_changed)
	game.player_removed.connect(_on_roster_changed)
	if ResourceLoader.exists(ROSTER_ROWS):
		_rows = (load(ROSTER_ROWS) as GDScript).new()


## Somebody joined or left: the rows are made again before the next tick.
func _on_roster_changed(_id: StringName) -> void:
	_stale = true


func _build_seats(players: Dictionary[Variant, Variant]) -> void:
	_stale = false
	_seated.clear()
	_ids.clear()
	_own.clear()
	var controllers: Array[GSFpsController] = []
	var nodes: Array[Node3D] = []
	for id: Variant in players:
		var player: PlaylotPlayer = players[id]
		_seated.append(player)
		_ids.append(id)
		var _o := _own.append(int(GSNativeHooks.overridden(player, PlaylotPlayer, PLAYER_STEPS, "the players' walk")))
		controllers.append(player.controller)
		nodes.append(player)
	if _rows != null:
		_rows.set_rows(controllers, nodes, _ids)


## Ticks everybody in [param players], but one the client's load gate froze (`process_mode` DISABLED).
# native-twin: GSSimPlaylotPlayers.walk
func tick(players: Dictionary[Variant, Variant], tick_number: int, delta: float) -> void:
	if _stale or _seated.size() != players.size():
		_build_seats(players)
	if _walker != null:
		_walker.walk(_rows, _game, players, _seated, _ids, _own, tick_number, delta)
