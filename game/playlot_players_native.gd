extends RefCounted
## What the tick asks of every player around the shared walk, by gs-sim's GSSimPlaylotPlayers: one call a tick for each.

const NATIVE := &"GSSimPlaylotPlayers"

static var _native: RefCounted = null
static var _missing := false


## Samples the commands and steps each player whose class has its own step ([param own]), or everybody while
## [param rowed] is false. Returns the walk's `[on, scales]` columns. [param hulls] is the hull view while it is lagged.
static func gather(players: Array, ids: Array, own: PackedByteArray, rowed: bool, tick: int, delta: float, hulls: RefCounted) -> Array:  # perf-lint: allow untyped_array the game's own rows, once a tick
	if not _ready_for():
		return [PackedByteArray(), PackedFloat64Array()]
	return _native.call(&"gather", players, ids, own, rowed, tick, delta, hulls)  # perf-lint: allow dynamic_call one a tick, for every player


## Four ints an id: the lag, tick, back and span its last command named. [param behaviours] is the bridge's own table.
static func sent_rows(behaviours: Dictionary, ids: Array) -> PackedInt64Array:  # perf-lint: allow untyped_array the game's own ids, once a tick
	if not _ready_for():
		return PackedInt64Array()
	return _native.call(&"sent_rows", behaviours, ids)  # perf-lint: allow dynamic_call one a tick, for every player


## Where the simulation has everybody in [param players], id to feet.
static func positions(players: Dictionary) -> Dictionary:  # perf-lint: allow untyped_array the game's own table, once a tick
	if not _ready_for():
		return {}
	return _native.call(&"positions", players)  # perf-lint: allow dynamic_call one a tick, for every player


## Moves everybody's locomotion state on. A player whose class overrides `drive_character` is driven by it, unless
## [param stock]: the stock method itself is asking.
static func drive_characters(players: Dictionary, delta: float, stock := false) -> void:  # perf-lint: allow untyped_array the game's own table, once a tick
	if _ready_for():
		_native.call(&"drive_characters", players, delta, stock)  # perf-lint: allow dynamic_call one a tick, for every player


static func _ready_for() -> bool:
	if _native == null and not _missing:
		if ClassDB.class_exists(NATIVE):
			_native = ClassDB.instantiate(NATIVE)
		else:
			_missing = true
			push_error("Playlot moves its players in gs-sim, and this build has no %s." % NATIVE)
	return _native != null
