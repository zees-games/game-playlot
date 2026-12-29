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
# hot-script: runs when somebody joins or leaves, not per tick
func reseat() -> void:
	_stale = true


# hot-script: runs once after a join or a leave, not per tick
func _seat(players: Dictionary) -> void:  # perf-lint: allow untyped_array the game's own player table
	_stale = false
	_seated.clear()
	_ids.clear()
	_own.clear()
	var controllers: Array[GSFpsController] = []  # perf-lint: allow alloc once per join
	var nodes: Array[Node3D] = []  # perf-lint: allow alloc once per join
	for id: Variant in players:
		var player: PlaylotPlayer = players[id]
		_seated.append(player)
		_ids.append(id)
		var _o := _own.append(int(GSNativeHooks.overridden(player, PlaylotPlayer, PLAYER_STEPS, "the players' walk")))
		controllers.append(player.controller)
		nodes.append(player)
	if _rows != null:
		_rows.call(&"set_rows", controllers, nodes, _ids)  # perf-lint: allow dynamic_call an addon script older pins lack; once per join


## Ticks everybody in [param players], but one the client's load gate froze (`process_mode` DISABLED).
func tick(players: Dictionary, tick_number: int, delta: float) -> void:  # perf-lint: allow untyped_array the game's own player table
	if _stale or _seated.size() != players.size():
		_seat(players)
	var hulls: RefCounted = _game.get(&"hull_view")  # perf-lint: allow dynamic_call the game, held untyped to keep the scripts apart; once a tick
	var lagged: bool = hulls != null and hulls.call(&"live")  # perf-lint: allow dynamic_call once a tick
	var rowed := _ready_for(players, hulls, lagged)
	var gathered := PlaylotPlayers.gather(_seated, _ids, _own, rowed, tick_number, delta, hulls if lagged else null)
	if not rowed:
		return
	_rows.set(&"on", gathered[0])  # perf-lint: allow dynamic_call one column for everybody, once a tick
	_rows.set(&"scales", gathered[1])  # perf-lint: allow dynamic_call one column for everybody, once a tick
	if lagged:
		_rows.set(&"views", hulls.call(&"sent_rows", _ids))  # perf-lint: allow dynamic_call one column for everybody, once a tick
	_rows.call(&"tick", tick_number, delta)  # perf-lint: allow dynamic_call an addon script older pins lack; once a tick


# hot-script: a handful of flags a tick, no loop over players
func _ready_for(players: Dictionary, hulls: RefCounted, lagged: bool) -> bool:  # perf-lint: allow untyped_array the game's own player table
	if _rows == null or players.is_empty():
		return false
	var view: GSPlayerHullView = null
	if hulls != null:
		view = hulls.get(&"view")  # perf-lint: allow dynamic_call once a tick
		# A client's hulls come from its interpolator, which the rows cannot ask.
		if lagged and not view.is_server:
			return false
	_rows.set(&"rules", _game.get(&"body_rules"))  # perf-lint: allow dynamic_call an addon script older pins lack; once a tick
	_rows.set(&"view", view)  # perf-lint: allow dynamic_call an addon script older pins lack; once a tick
	_rows.set(&"bodies", players)  # perf-lint: allow dynamic_call an addon script older pins lack; once a tick
	return _rows.call(&"ready")  # perf-lint: allow dynamic_call an addon script older pins lack; once a tick
