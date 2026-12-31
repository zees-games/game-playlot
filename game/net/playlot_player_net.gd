extends GSNetBehaviour

const PlaylotPlayer := preload("../playlot_player.gd")
const PlaylotZee := preload("../playlot_zee.gd")

## What a networked playlot player replicates: the movement state, and an
## administrator's two marks.
##
## No run timer is replicated. A server that added gs-timer (`game/hooks/pg_timer`) times on
## both ends: a client runs its own timer over its own copy of the zones for its HUD, and
## the server's verdict on a finish arrives as an addon message.
##
## The props a player spawns are NOT here either. They are their own entities with their
## own behaviour, because a prop outlives the player who spawned it and a barrel punted
## across the map is not part of anybody's movement state.

var player: PlaylotPlayer = null
## Untyped: a typed reference back to the bridge is a script cycle GDScript never frees (24 MB).
var bridge: Object = null

var net_position: Vector3 = Vector3.ZERO
var net_velocity: Vector3 = Vector3.ZERO
var net_yaw: float = 0.0
var net_pitch: float = 0.0
var net_crouch: float = 0.0
var net_flags: int = 0
var net_modifiers: int = 0

## The jump timers (coyote, jump buffer, cooldown), owner only, for the owner's rewind. Opt-in on gs-player-controller API 10; see its docs/networking.md.
var net_timers: int = 0

# --- An administrator's marks, from PlaylotModTools ---

## `PlaylotPlayer.blinded`. Owner only: see [method _register_net_vars].
var net_blind: bool = false

## `PlaylotPlayer.beacon`. Everybody's.
var net_beacon: bool = false

## `PlaylotPlayer.creative`. Everybody's: a watcher sees who is building, and the client's
## own tools refuse a creative player's props before asking.
var net_creative: bool = false
## `PlaylotPlayer.flashlight`. Everybody's: the beam is drawn for the others.
var net_flashlight: bool = false
## `PlaylotPlayer.downed`. Everybody's: the figure crawls on every client.
var net_downed: bool = false
## `PlaylotMultitool.pack` of the player's multi-tool state. Everybody's: the device shows on the wrist for the others.
var net_multi: int = 0

# --- A zee weapon, from `ZeeWeaponNet.all_specs()` ---
#
# Seven fields, because GDScript has no dynamic properties and the spec table names one
# variable each. The magazine and the reserve are `owner_only`, as mg-smash-copter's are.

var net_slot: int = 0
var net_magazine: int = 0
var net_reserve: int = 0
var net_fire_seq: int = 0
var net_fire_kind: int = 0
var net_reloading: bool = false
var net_switching: bool = false

## The fire counter this watcher last acted on, so a wrap reads as uses.
var _seen_fire_seq: int = 0

## Retained, not cleared: a player whose packet was lost keeps moving in a straight line
## rather than stopping dead. The controller says the same of its own command.
var last_move: GSFpsCommand = GSFpsCommand.new()

## The aim button of the last command a peer sent (a zee gun's sights up), which the server builds the rig's weapon command from; the motor reads the rig.
var last_aim: bool = false

## The view the last command named ([PlaylotNetCommand.view_lag_q], `view_back`, `view_span`) and the tick it was for: what the hull rewind moves the other players' hulls by. Retained across a lost packet like the movement; -1 is no view.
var last_view_q: int = -1
var last_view_back: int = -1
var last_view_span: int = 0
var last_view_tick: int = -1
var last_state_tick: int = -1


## A command onto the behaviour, for gs-sim's [code]GSSimNetPlayerWork[/code]: `[target, op, source, bits]`.
const INPUTS: Array[Array] = [
	["last_move", "copy", "move"],
	["last_aim", "copy", "aim"],
	["last_view_q", "copy", "view_lag_q"],
	["last_view_back", "copy", "view_back"],
	["last_view_span", "copy", "view_span"],
	["last_view_tick", "copy", "tick"],
]

## What a behaviour says of its player beside the movement, for gs-sim's [code]GSSimPlaylotSeatWire[/code]:
## `[target, op, source]`. The multi-tool and the zee gun are the native's own.
const PULLS: Array[Array] = [
	["net_blind", "copy", "blinded"],
	["net_beacon", "copy", "beacon"],
	["net_creative", "copy", "creative"],
	["net_downed", "copy", "downed"],
	["net_flashlight", "copy", "flashlight"],
]

## The same marks out of a snapshot, onto a mirrored player.
const ADOPTS: Array[Array] = [
	["blinded", "copy", "net_blind"],
	["beacon", "copy", "net_beacon"],
	["creative", "copy", "net_creative"],
	["downed", "copy", "net_downed"],
	["flashlight", "copy", "net_flashlight"],
]

static var _no_extras: Array[Variant] = []
static var _wire: RefCounted = _make_wire()
var _seat_scale: Script = GSFpsNetSync
static var _shared_work: RefCounted = _make_player_work()

## Both halves of a tick, a peer's command and the step, in gs-sim. The server and the predictor call it directly; the two
## methods below are for a script that calls or extends them.
var _work: RefCounted = _shared_work


## One object for every behaviour, or null without the library.
static func _make_player_work() -> RefCounted:
	var native := GSNativeHooks.make(&"GSSimPlaylotPlayerWork", "players do not tick")
	var work := GSNativeHooks.make(&"GSSimNetPlayerWork", "players take no input and do not tick")
	if native == null or work == null or _wire == null:
		return null
	native.seats(_wire)
	work.setup(INPUTS, _no_extras, &"step_controller", true, false, false)
	work.step_by(native, &"simulate", GSFpsNetSync)
	return work


## What copies a player to and from the wire, one for every behaviour, or null without the library.
static func _make_wire() -> RefCounted:
	var wire := GSNativeHooks.make(&"GSSimPlaylotSeatWire", "players do not reach the wire")
	if wire != null:
		wire.setup(PULLS, ADOPTS)
	return wire
