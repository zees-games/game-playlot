extends GSNetBehaviour

const PlaylotNetBridge := preload("playlot_net_bridge.gd")
const PlaylotMultitool := preload("../playlot_multitool.gd")
const PlaylotNetCommand := preload("playlot_net_command.gd")
const PlaylotPlayer := preload("../playlot_player.gd")
const PlaylotZee := preload("../playlot_zee.gd")

## What a networked playlot player replicates: the movement state, and an
## administrator's two marks.
##
## No run timer is replicated. A server that added gs-timer (`addons/pg_timer`) times on
## both ends: a client runs its own timer over its own copy of the zones for its HUD, and
## the server's verdict on a finish arrives as an addon message.
##
## The props a player spawns are NOT here either. They are their own entities with their
## own behaviour, because a prop outlives the player who spawned it and a barrel punted
## across the map is not part of anybody's movement state.

var player: PlaylotPlayer = null
var bridge: PlaylotNetBridge = null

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


func _register_net_vars() -> void:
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
	var command := input as PlaylotNetCommand
	if command != null:
		last_move = command.move
		last_aim = command.aim
		last_view_q = command.view_lag_q
		last_view_back = command.view_back
		last_view_span = command.view_span
		last_view_tick = command.tick


## On the authority the whole game ticks as one — every entity moves, then every player,
## then every timer sees the positions those moves produced — so the first behaviour
## through drives the game and the rest find it done. On a predicting client there is one
## predicted player, and simulating it directly is the whole of what a client may
## compute: the props are rigid bodies and a client cannot reproduce them.
func _net_simulate(tick: int, delta: float) -> void:
	if player == null:
		return

	if identity != null and identity.is_authoritative:
		if bridge != null:
			bridge.ensure_game_ticked(tick)
	elif player.riding:
		# A rider is not predicted, because a rider is not walking. The controller is the
		# thing that would be predicting, and while its owner is in a vehicle it has no
		# answer to predict: the vehicle's position comes from the server, it is not
		# reproducible across machines, and a controller simulating on top of it fights
		# every snapshot at a metre a time. The command is still applied so the driver's
		# keys are in the input the predictor sends — which is the whole of what a
		# driving client does.
		player.controller.apply_command(last_move.duplicate_command())
	else:
		player.controller.apply_command(last_move.duplicate_command())
		var hulls: Object = bridge.game.hull_view if bridge != null and bridge.game != null else null
		if hulls != null and hulls.live():
			hulls.around(player.player_id, tick, player.step_controller.bind(tick, delta))
		else:
			player.step_controller(tick, delta)

	pull()


func pull() -> void:
	var t := GSFrameCost.now()
	if player != null:
		GSFpsNetSync.pull(player.controller.state, self)
		net_blind = player.blinded
		net_beacon = player.beacon
		net_creative = player.creative
		net_downed = player.downed
		net_flashlight = player.flashlight
		net_multi = PlaylotMultitool.pack(player.multi_raised, player.multi_mode, player.multi_fire)
		# A rig that has gone leaves the last values: the counter stops, so nothing fires.
		PlaylotZee.net_pull(player.zee_rig, self)
	GSFrameCost.add(&"pn.pull", t)


## The server's answer, adopted wholesale. On the owner it is the rewind half of
## reconciliation and the predictor replays every unacknowledged command on top.
func _net_state_applied(tick: int) -> void:
	if player == null:
		return
	last_state_tick = tick
	GSFpsNetSync.push(self, player.controller.state)
	player.blinded = net_blind
	player.beacon = net_beacon
	player.creative = net_creative
	player.downed = net_downed
	player.flashlight = net_flashlight
	var multi := PlaylotMultitool.unpack(net_multi)
	player.multi_raised = bool(multi["raised"])
	player.multi_mode = int(multi["mode_index"])
	player.multi_fire = int(multi["fire"])
	_apply_weapon()
	_correct_drawn()
	# NOT the node, on a predicted entity: receive_snapshot calls this before the
	# predictor reconciles, and reconcile's first act is to read the node as "what the
	# client is showing". Moving it here makes the measured error the whole replay
	# distance and the correction rate reads as if every snapshot snapped. Both
	# HungryPieceNet and AirdriftPlayerNet shipped with that line.
	# ...unless they are riding, when there is no replay to spoil: nothing was predicted,
	# so the server's answer IS what the client should be showing. Without this the local
	# player's node — and the camera under it — stays where they got in, and the player
	# watches the car drive away from inside their own head.
	if identity == null or not identity.is_predicted() or player.riding:
		player.global_position = player.controller.state.position


## Every frame on a remote player. Without this the interpolator's work sits in a
## property nothing reads and the remote player moves in snapshot-sized steps.
func _net_interpolated(_tick: int) -> void:
	if player == null:
		return
	GSFpsNetSync.push(self, player.controller.state)
	player.global_position = player.controller.state.position


## The owner's own count (owner-only fields), put onto the gun this client draws once that has
## been quiet long enough for the server to have heard every shot it fired.
##
## [b]Nothing else ever writes the server's count back.[/b] The drawn rig simulates from the same
## buttons, so the two agree until the server refuses a shot or refills the gun (asking again for
## the gun in hand), and from then the HUD showed the client's own sum for good. The rig is only
## the drawn one on its owner: a LOCAL rig without the authority. Watchers have no rig, and the
## owner-only fields are stale on them.
func _correct_drawn() -> void:
	var drawn := PlaylotZee.rig_of(player)
	if drawn == null:
		return
	if bool(drawn.get(&"authority")) or PlaylotZee.role_of(drawn) != PlaylotZee.ROLE_LOCAL:
		return
	var _corrected := PlaylotZee.correct(drawn, net_magazine, net_reserve, net_slot,
		net_reloading or net_switching, player.zee_quiet)


## The held weapon's world model was just (re)built (the WEAPON event, which can land after the
## snapshot it belongs to). Put the replicated switch/reload/charge/fitted state on it now:
## gs-net skips [method _net_state_applied] while no replicated value changes, so the next
## snapshot may never come back to do it. The fire counter is not replayed.
func held_changed() -> void:
	if player == null:
		return
	_apply_weapon()


## Somebody's zee weapon, as a watcher sees it: the world model kicks once per snapshot the
## fire counter moved in, however many shots that was. A counter, not an event per shot,
## for the reasons `ZeeWeaponNet.apply` gives.
func _apply_weapon() -> void:
	var held: Variant = player.zee_world
	var model: Variant = held if PlaylotZee.is_world_model(held) else null

	var answer := PlaylotZee.net_apply(self, model, _seen_fire_seq)
	_seen_fire_seq = int(answer["seq"])
