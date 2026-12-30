extends RefCounted

## The players' movement tick as one native loop: gs-player-controller's roster rows, one row a player, walked by
## GSSimRosterLanes. The commands are sampled first, then everybody moves in one call, each against the hulls its own view
## drew when the rules ask (mp_solidplayers_unlag). A player whose class has its own [method PlaylotPlayer.simulate] or
## [method PlaylotPlayer.step_controller] is stepped through it; so is everybody while the rows cannot run (an older addon,
## the motor's profiler on, a client's own hull view).

const PlaylotPlayer := preload("playlot_player.gd")
const PlaylotPlayers := preload("playlot_players_native.gd")
const ROSTER_ROWS := "res://addons/gs_player_controller/fp/nodes/gs_fps_roster_rows.gd"
## A player's step a subclass may have made its own.
const PLAYER_STEPS: PackedStringArray = ["simulate", "step_controller"]

var _game: Object = null
var _rows: RefCounted = null
var _seated: Array[PlaylotPlayer] = []
var _ids: Array = []
var _own := PackedByteArray()
var _stale := true


func _init(game: Object) -> void:
	_game = game
	if ResourceLoader.exists(ROSTER_ROWS):
		_rows = (load(ROSTER_ROWS) as GDScript).new()


## Somebody joined or left: the rows are made again before the next tick.
func reseat() -> void:
	_stale = true


func _seat(players: Dictionary[Variant, Variant]) -> void:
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
func tick(players: Dictionary[Variant, Variant], tick_number: int, delta: float) -> void:
	if _stale or _seated.size() != players.size():
		_seat(players)
	var hulls: RefCounted = _game.get(&"hull_view")
	var lagged: bool = hulls != null and hulls.live()
	var rowed := _ready_for(players, hulls, lagged)
	var gathered := PlaylotPlayers.gather(_seated, _ids, _own, rowed, tick_number, delta, hulls if lagged else null)
	if not rowed:
		return
	_rows.set(&"on", gathered[0])
	_rows.set(&"scales", gathered[1])
	if lagged:
		_rows.set(&"views", hulls.sent_rows(_ids))
	_rows.tick(tick_number, delta)


func _ready_for(players: Dictionary[Variant, Variant], hulls: RefCounted, lagged: bool) -> bool:
	if _rows == null or players.is_empty():
		return false
	var view: GSPlayerHullView = null
	if hulls != null:
		view = hulls.get(&"view")
		# A client's hulls come from its interpolator, which the rows cannot ask.
		if lagged and not view.is_server:
			return false
	_rows.set(&"rules", _game.get(&"body_rules"))
	_rows.set(&"view", view)
	_rows.set(&"bodies", players)
	return _rows.call(&"ready")
