extends RefCounted
## What the tick asks of every player around the shared walk, by gs-sim's GSSimPlaylotPlayers: one call a tick for each.

const NATIVE := &"GSSimPlaylotPlayers"

static var _native: RefCounted = GSNativeHooks.make(NATIVE, "players do not move")


const NOWHERE: Dictionary = {}


## Where the simulation has everybody in [param players], id to feet.
# native-twin: GSSimPlaylotPlayers.positions
static func positions(players: Dictionary[Variant, Variant]) -> Dictionary[Variant, Variant]:
	if _native == null:
		return NOWHERE
	return _native.positions(players)


## Moves everybody's locomotion state on. A player whose class overrides `drive_character` is driven by it, unless
## [param stock]: the stock method itself is asking.
# native-twin: GSSimPlaylotPlayers.drive_characters
static func drive_characters(players: Dictionary[Variant, Variant], delta: float, stock := false) -> void:
	if _native != null:
		_native.drive_characters(players, delta, stock)
