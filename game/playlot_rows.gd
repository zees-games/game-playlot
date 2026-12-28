extends RefCounted

## The players' movement tick as one native loop: gs-player-controller's roster rows, one row a player, walked by
## GSSimRosterLanes. The commands are sampled first, then everybody moves in one call, each against the hulls its own view
## drew when the rules ask (mp_solidplayers_unlag). A player whose class has its own [method PlaylotPlayer.simulate] or
## [method PlaylotPlayer.step_controller] is stepped through it; so is everybody while the rows cannot run (an older addon,
## the motor's profiler on, a client's own hull view).

const PlaylotPlayer := preload("playlot_player.gd")
const PlaylotZee := preload("playlot_zee.gd")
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


## Ticks everybody in [param players]. One the client's load gate froze (`process_mode` DISABLED) is left out: simulating it
## is how it fell through an unbuilt map.
# hot-script: gathers the commands; the walk and the hulls are GSSimRosterLanes.run
func tick(players: Dictionary, tick_number: int, delta: float) -> void:  # perf-lint: allow untyped_array the game's own player table
	if _stale or _seated.size() != players.size():
		_seat(players)
	var hulls: RefCounted = _game.get(&"hull_view")  # perf-lint: allow dynamic_call the game, held untyped to keep the scripts apart; once a tick
	var lagged: bool = hulls != null and hulls.call(&"live")  # perf-lint: allow dynamic_call once a tick
	var rowed := _ready_for(players, hulls, lagged)
	var on := PackedByteArray()  # perf-lint: allow alloc one column for everybody, once a tick
	var scales := PackedFloat64Array()  # perf-lint: allow alloc one column for everybody, once a tick
	for row in _seated.size():
		var player := _seated[row]
		if not rowed or _own[row] != 0:
			_step(row, tick_number, delta, hulls if lagged else null)
			var _off := on.append(0)
			var _one := scales.append(1.0)
			continue
		if player.sampler != null and player.can_process():
			player.controller.apply_command(player.sampler.sample(delta))
		var _on := on.append(int(not player.riding))
		var aimed := PlaylotZee.is_rig(player.zee_rig)
		var _s := scales.append(clampf(player.zee_rig.ads_move_scale(), 0.05, 1.0) if aimed else 1.0)
	if not rowed:
		return
	_rows.set(&"on", on)  # perf-lint: allow dynamic_call one column for everybody, once a tick
	_rows.set(&"scales", scales)  # perf-lint: allow dynamic_call one column for everybody, once a tick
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


# hot-script: only a player class with its own step, or everybody while the rows cannot run
func _step(row: int, tick_number: int, delta: float, hulls: RefCounted) -> void:
	var player := _seated[row]
	if player.is_inside_tree() and not player.can_process():
		return
	if hulls != null:
		var _stepped: Variant = hulls.call(&"around", _ids[row], tick_number, player.simulate.bind(tick_number, delta))  # perf-lint: allow all the hulls as this player saw them
	else:
		player.simulate(tick_number, delta)
