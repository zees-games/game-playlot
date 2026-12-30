extends RefCounted
## What the tick asks of every player around the shared walk, by gs-sim's GSSimPlaylotPlayers: one call a tick for each.

const NATIVE := &"GSSimPlaylotPlayers"

static var _native: RefCounted = null
## What [method gather] answers without the library: nobody on, no scales.
static var _nobody: Array[Variant] = [PackedByteArray(), PackedFloat64Array()]


## Samples the commands and steps each player whose class has its own step ([param own]), or everybody while
## [param rowed] is false. Returns the walk's `[on, scales]` columns. [param hulls] is the hull view while it is lagged.
static func gather(players: Array[Variant], ids: Array[Variant], own: PackedByteArray, rowed: bool, tick: int, delta: float, hulls: RefCounted) -> Array[Variant]:
	if not _ready_for():
		return _nobody
	return _native.gather(players, ids, own, rowed, tick, delta, hulls)


## Four ints an id: the lag, tick, back and span its last command named. [param behaviours] is the bridge's own table.
static func sent_rows(behaviours: Dictionary[Variant, Variant], ids: Array[Variant]) -> PackedInt64Array:
	if not _ready_for():
		return PackedInt64Array()
	return _native.sent_rows(behaviours, ids)


const NOWHERE: Dictionary = {}


## Where the simulation has everybody in [param players], id to feet.
static func positions(players: Dictionary[Variant, Variant]) -> Dictionary[Variant, Variant]:
	if not _ready_for():
		return NOWHERE
	return _native.positions(players)


## Moves everybody's locomotion state on. A player whose class overrides `drive_character` is driven by it, unless
## [param stock]: the stock method itself is asking.
static func drive_characters(players: Dictionary[Variant, Variant], delta: float, stock := false) -> void:
	if _ready_for():
		_native.drive_characters(players, delta, stock)


static func _ready_for() -> bool:
	if _native == null:
		_native = GSNativeHooks.make(NATIVE, "players do not move")
	return _native != null
