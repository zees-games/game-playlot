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
static var _shared_work: RefCounted = null
static var _shared_wire: RefCounted = null

## Both halves of a tick, a peer's command and the step, in gs-sim. The server and the predictor call it directly; the two
## methods below are for a script that calls or extends them.
var _work: RefCounted = _player_work()


## One object for every behaviour, or null without the library.
static func _player_work() -> RefCounted:
	if _shared_work == null:
		var native := GSNativeHooks.make(&"GSSimPlaylotPlayerWork", "players do not tick")
		var work := GSNativeHooks.make(&"GSSimNetPlayerWork", "players take no input and do not tick")

		if native != null and work != null and _wire() != null:
			native.seats(_wire())
			work.setup(INPUTS, _no_extras, &"step_controller", true, false, false)
			work.step_by(native, &"simulate", GSFpsNetSync)
			_shared_work = work

	return _shared_work


## What copies a player to and from the wire, one for every behaviour, or null without the library.
static func _wire() -> RefCounted:
	if _shared_wire == null:
		_shared_wire = GSNativeHooks.make(&"GSSimPlaylotSeatWire", "players do not reach the wire")
		if _shared_wire != null:
			_shared_wire.setup(PULLS, ADOPTS)
	return _shared_wire


func _register_net_vars() -> void:
	use_net_work(_work, "playlot_player_net.gd")
	for spec in GSFpsNetSync.state_specs():
		var declaration := replicate(spec["property"], GSNetVar.Type[spec["type"]])
		if int(spec["bits"]) > 0:
			declaration.bits(int(spec["bits"]))
		if bool(spec["interpolated"]):
			declaration.interpolated()
		if spec["property"] == &"net_crouch":
			declaration.range_of(0.0, 1.0)

	# Owner-only jump timers, appended after the movement specs (declaration order is wire order).
	# Guarded: a shell without API 10 has no GSFpsNetSync.rewind_specs().
	if GSAddonApi.build_level("gs_player_controller") >= 10:
		for spec in GSFpsNetSync.rewind_specs():
			var _timers := replicate(spec["property"], GSNetVar.Type[spec["type"]]).bits(int(spec["bits"])).to_owner_only()

	# The four below are server-driven: only pull() writes them, so a change is not a misprediction.
	# [b]Per-player state rather than an event, and that is what makes both of these
	# survive what an event does not.[/b] A client that joins after the admin typed
	# `beacon`, a snapshot lost on the way, a map change: each is a baseline the next
	# snapshot corrects, where an event sent once is simply missed. Two bits, and nothing
	# at all on a tick where neither changed.
	#
	# The blind goes to its owner alone. Nobody else's screen changes, and with the arena
	# on an opponent who received it would know the moment somebody could not see them.
	#
	# [b]No relevance change for the beacon, unlike the reference game's.[/b] Every player
	# here is already `always_relevant` (`PlaylotNetBridge._build_entity`), so a beaconed
	# one reaches every client however far away they are with nothing added — and a beacon
	# that switched relevance off when it was lifted would cut every player it had ever
	# marked out of everybody else's world.
	replicate(&"net_blind", GSNetVar.Type.BOOL).to_owner_only().server_driven()
	replicate(&"net_beacon", GSNetVar.Type.BOOL).server_driven()
	replicate(&"net_creative", GSNetVar.Type.BOOL).server_driven()

	for spec in PlaylotZee.net_specs():
		var weapon := replicate(spec["property"], GSNetVar.Type[spec["type"]])
		if int(spec["bits"]) > 0:
			weapon.bits(int(spec["bits"]))
		if bool(spec["interpolated"]):
			weapon.interpolated()
		if bool(spec["owner_only"]):
			var _owner := weapon.to_owner_only()

	# Last, so the fields before it keep their places in the schema.
	replicate(&"net_downed", GSNetVar.Type.BOOL).server_driven()
	replicate(&"net_flashlight", GSNetVar.Type.BOOL).server_driven()
	replicate(&"net_multi", GSNetVar.Type.UINT).bits(11).server_driven()


func _net_apply_input(input: GSNetInput, _tick: int) -> void:
	if _work != null:
		_work.apply_input(self, input)


## On the authority the whole game ticks as one — every entity moves, then every player,
## then every timer sees the positions those moves produced — so the first behaviour
## through drives the game and the rest find it done. On a predicting client there is one
## predicted player, and simulating it directly is the whole of what a client may
## compute: the props are rigid bodies and a client cannot reproduce them.
func _net_simulate(tick: int, delta: float) -> void:
	if _work != null:
		_work.simulate(self, tick, delta)


## A rig that has gone leaves the last values: the counter stops, so nothing fires.
func pull() -> void:
	var t := GSFrameCost.now()
	var wire := _wire()
	if wire != null:
		wire.pull(self, GSFpsNetSync.timer_scale)
	GSFrameCost.add(&"pn.pull", t)


## The server's answer, adopted wholesale. On the owner it is the rewind half of
## reconciliation and the predictor replays every unacknowledged command on top.
##
## [b]The node is not moved on a predicted entity:[/b] receive_snapshot calls this before the
## predictor reconciles, and reconcile's first act is to read the node as "what the client is
## showing". Moving it here makes the measured error the whole replay distance, and the
## correction rate reads as if every snapshot snapped. A rider is the exception: nothing was
## predicted, so the server's answer is what the client should be showing; without it the node,
## and the camera under it, stays where they got in.
##
## The owner's own count (owner-only fields) also goes onto the gun this client draws, once that
## has been quiet for [constant PlaylotZee.SETTLE_SEC], long enough for the server to have heard
## every shot it fired. Nothing else writes the server's count back: the drawn rig simulates from
## the same buttons, so the two agree until the server refuses a shot or refills the gun.
func _net_state_applied(tick: int) -> void:
	var wire := _wire()
	if wire != null:
		wire.applied(self, tick, GSFpsNetSync.timer_scale)


## Every frame on a remote player. Without this the interpolator's work sits in a
## property nothing reads and the remote player moves in snapshot-sized steps.
func _net_interpolated(_tick: int) -> void:
	var wire := _wire()
	if wire != null:
		wire.interpolated(self, GSFpsNetSync.timer_scale)


## The WEAPON event just (re)built the held world model, maybe after its snapshot. Put the
## replicated switch/reload/charge/fitted state on it now (not the fire counter): gs-net skips
## [method _net_state_applied] on unchanged snapshots, so none may come back to do it.
func held_changed() -> void:
	var wire := _wire()
	if wire != null:
		wire.held(self)
