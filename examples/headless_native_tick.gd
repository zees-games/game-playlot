extends GSGameCheckSuite

const Playlot := preload("../game/playlot.gd")
const PlaylotConfig := preload("../game/playlot_config.gd")
const PlaylotPlayer := preload("../game/playlot_player.gd")
const NativeTick := preload("../game/playlot_native_tick.gd")

## Which props, players, debris and doors have work this tick, from gs-sim's `GSSimPlaylot` against the script: the same answers in a
## match of bots on pg_flatgrass, the same doors on the same ticks, a mod's own pane impacts still shown everything. With no library
## the native half is skipped, and says so; the counters printed are the proof that it ran.


## A mod's pane impacts: its hook must see every body, fast or not.
class ModdedImpacts extends GSPropPaneImpacts:
	var noted := 0

	func note_body(body: RigidBody3D) -> void:
		noted += 1
		super.note_body(body)


const SECTIONS := 5
const CHECKS := 14
const BOTS := 32
const DOORS := 24
const DEBRIS := 48
const BALLS := 24
const MATCH_TICKS := 900
const MOD_TICKS := 20
const BENCH_TICKS := 600
## An index no map box has.
const PANE := 900001

var playlot: Playlot = null

var _entered := 0
var _finished := 0
var _tick := 0
var _doors: Array[int] = []
var _balls: Array[RigidBody3D] = []


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("Playlot native tick")
	print("")
	if not _section_library():
		return
	await _boot()
	await _section_match()
	_section_doors()
	await _section_override()
	_section_cost()
	_report_sections(_entered, _finished, SECTIONS, CHECKS)


func _section_library() -> bool:
	_entered += 1
	print("the library has the tick")
	if not GSSim.has(NativeTick.MODULE):
		print("  gs-sim's playlot module is not loaded: the native half is skipped")
		_check(OS.get_environment("GS_SIM_REQUIRE_NATIVE") != "1", "the library is loaded (GS_SIM_REQUIRE_NATIVE=1)")
		_finished += 1
		_report_sections(_entered, _finished, 1, 1)
		return false
	_check(NativeTick.enabled and not NativeTick.verify, "it is on without the game turning it on")
	_finished += 1
	return true


## The sandbox on a server's settings, its loop driven from here, with bots, doors, debris and balls in it.
func _boot() -> void:
	var config := PlaylotConfig.new()
	config.records_directory = ""
	config.map_seconds = 0.0
	config.initial_map = &"pg_flatgrass"
	config.authoritative = true
	config.prop_spawn_interval = 0.0
	playlot = Playlot.new()
	playlot.name = "Server"
	playlot.config = config
	playlot.service_scope = &"headless_native_tick"
	add_child(playlot)
	for _i in 120:
		await get_tree().process_frame
		if playlot.maps != null and playlot.maps.current != null:
			break
	playlot.external_tick = true
	playlot.props.limits.spawn_interval = 0.0
	for i in BOTS:
		var bot := playlot.add_player(StringName("bot%d" % i), "Bot %d" % i)
		var angle := TAU * i / BOTS
		bot.teleport(Vector3(cos(angle) * 14.0, 1.0, sin(angle) * 14.0), 0.0)
	for i in DOORS:
		var door := playlot.props.spawn(&"door", Playlot.MAP_OWNER, Vector3(-60.0 + 4.0 * i, 1.3, -44.0))
		if door != null:
			_doors.append(door.instance_id)
	for i in BALLS:
		var ball := playlot.props.spawn(&"ball", Playlot.MAP_OWNER, Vector3(-20.0 + 1.7 * i, 1.0, 26.0))
		if ball != null and ball.node is RigidBody3D:
			_balls.append(ball.node)
	_add_pane(Vector3(0.0, 3.0, 60.0))


## A sheet of glass off the bots' ground: pg_flatgrass has none, and with none no mover is looked at.
func _add_pane(at: Vector3) -> void:
	var glass := StaticBody3D.new()
	glass.set_meta(&"pg_box", PANE)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(6.0, 6.0, 0.1)
	shape.shape = box
	glass.add_child(shape)
	playlot.add_child(glass)
	glass.global_position = at
	playlot.panes[PANE] = {"node": glass, "health": 25.0, "material": &"glass"}
	playlot._pane_hits.invalidate()


## Bots running in circles, balls thrown about, doors opened and shut, debris falling due: first on the library's answers, then with
## each compared with the script's.
func _section_match() -> void:
	_entered += 1
	print("a match of %d bots" % BOTS)
	_zero()
	var gone := await _play(MATCH_TICKS)
	print("  on the library's answers: %d ticks, native ran movers %d, debris %d, doors %d, toys %d; %d debris gone" % [
		MATCH_TICKS, NativeTick.movers_ran, NativeTick.debris_ran, NativeTick.doors_ran, NativeTick.toys_ran, gone])
	_check(NativeTick.movers_ran == MATCH_TICKS, "every tick's movers were native", str(NativeTick.movers_ran))
	_check(NativeTick.doors_ran == MATCH_TICKS, "so were its doors", str(NativeTick.doors_ran))
	_check(NativeTick.debris_ran > 0 and gone == DEBRIS, "and its debris, which all went", "%d ran, %d gone" % [NativeTick.debris_ran, gone])
	_check(not playlot.toys.has_method(&"push_all") or NativeTick.toys_ran == MATCH_TICKS, "the toys were pushed in one batch a tick", str(NativeTick.toys_ran))
	_zero()
	NativeTick.verify = true
	var _again := await _play(MATCH_TICKS)
	NativeTick.verify = false
	print("  beside the script: %d answers compared, %d differed" % [NativeTick.compared, NativeTick.mismatches])
	_check(NativeTick.compared > MATCH_TICKS * 3 and NativeTick.mismatches == 0, "every answer is the script's", "%d of %d differ" % [NativeTick.mismatches, NativeTick.compared])
	# A ball thrown at the glass: nothing but the mover pass can tell the game of it.
	var ball := _balls[0]
	ball.freeze = false
	ball.mass = 20.0
	ball.global_position = Vector3(0.0, 3.0, 57.0)
	ball.linear_velocity = Vector3(0.0, 0.0, 14.0)
	for _i in 30:
		await _step()
	_check(not playlot.panes.has(PANE), "a ball thrown at the glass breaks it")
	_finished += 1


## Plays [param ticks]; the debris spawned for it that fell due and went.
func _play(ticks: int) -> int:
	var spawned: Array[int] = []
	for i in DEBRIS:
		var piece := playlot.props.spawn(&"debris", Playlot.MAP_OWNER, Vector3(-24.0 + i, 1.0, 34.0))
		if piece != null:
			spawned.append(piece.instance_id)
			playlot._debris_expiry[piece.instance_id] = playlot._clock_seconds() + 0.1 * i
	for tick in ticks:
		if tick % 20 == 0:
			var id := _doors[(tick / 20) % _doors.size()]
			playlot._set_door(playlot.props.get_prop(id), not playlot.door_is_open(id))
			var ball := _balls[(tick / 20) % _balls.size()]
			ball.linear_velocity = Vector3(5.0 - tick % 11, 4.0, 5.0 - tick % 7)
		await _step()
	# The clock is the wall's, and a box may run the ticks faster than it.
	for _i in 900:
		if not spawned.any(func(id: int) -> bool: return playlot._debris_expiry.has(id)):
			break
		await get_tree().physics_frame
		playlot._expire_debris()
	return spawned.filter(func(id: int) -> bool: return playlot.props.get_prop(id) == null).size()


func _step() -> void:
	_tick += 1
	var at := 0
	for id: StringName in playlot.players:
		var command := GSFpsCommand.new()
		command.move = Vector2(0.0, 1.0)
		command.yaw = fmod(_tick * 2.0 + at * 11.25, 360.0)
		command.buttons = GSFpsCommand.BUTTON_SPRINT | (GSFpsCommand.BUTTON_JUMP if (_tick + at * 7) % 90 == 0 else 0)
		(playlot.players[id] as PlaylotPlayer).controller.apply_command(command)
		at += 1
	await get_tree().physics_frame
	playlot.tick_once(_tick)


## One door's arrival opening the next one down the table, and one before it: the same swing on the same tick both ways.
func _section_doors() -> void:
	_entered += 1
	print("doors that open doors")
	var first := _doors[2]
	for id in _doors:
		playlot._set_door(playlot.props.get_prop(id), false)
	_settle()
	var later := playlot.io.link(first, &"opened", _doors[5], &"toggle")
	var earlier := playlot.io.link(_doors[5], &"opened", _doors[1], &"toggle")
	_check(later.ok and earlier.ok, "a door is wired to two others")
	var traces: Array[PackedFloat64Array] = []
	for native: bool in [true, false]:
		NativeTick.enabled = native
		playlot._set_door(playlot.props.get_prop(first), true)
		var trace := PackedFloat64Array()
		for _i in 240:
			playlot._swing_doors(1.0 / 60.0)
			for id in _doors:
				trace.append(playlot.door_swing(id))
		traces.append(trace)
		_check(playlot.door_is_open(_doors[5]) and is_equal_approx(playlot.door_swing(_doors[1]), 1.0),
			"the chain swings to its end, %s" % ("native" if native else "script"))
		for id in _doors:
			playlot._set_door(playlot.props.get_prop(id), false)
		_settle()
	NativeTick.enabled = true
	_check(traces[0] == traces[1], "every door is where the script has it on every tick", "%d positions" % traces[0].size())
	_finished += 1


func _settle() -> void:
	for _i in 240:
		playlot._swing_doors(1.0 / 60.0)


func _section_override() -> void:
	_entered += 1
	print("a mod's own pane impacts")
	_add_pane(Vector3(0.0, 300.0, 60.0))  # out of reach: with the last pane gone nothing is noted
	var stock := playlot._pane_hits
	var modded := ModdedImpacts.new()
	playlot._pane_hits = modded
	_zero()
	for _i in MOD_TICKS:
		await _step()
	_check(modded.noted >= MOD_TICKS * _balls.size() and NativeTick.movers_ran == 0, "are shown every body", "%d shown, %d native" % [modded.noted, NativeTick.movers_ran])
	_check(NativeTick.doors_ran == MOD_TICKS, "the stages it leaves alone stay native", str(NativeTick.doors_ran))
	playlot._pane_hits = stock
	_finished += 1


## The four stages alone, alternated so both ways see the same world; nothing is due, so nothing changes between them.
func _section_cost() -> void:
	_entered += 1
	print("the cost of the stages, alternated")
	for i in DEBRIS:
		playlot._debris_expiry[-1 - i] = playlot._clock_seconds() + 100000.0
	var native_us := PackedInt64Array()
	var script_us := PackedInt64Array()
	for tick in BENCH_TICKS:
		for turn in 2:
			var way := (turn + tick) % 2
			NativeTick.enabled = way == 0
			var start := Time.get_ticks_usec()
			playlot._expire_debris()
			playlot._swing_doors(1.0 / 60.0)
			playlot._pane_impacts()
			var took := Time.get_ticks_usec() - start
			if way == 0:
				native_us.append(took)
			else:
				script_us.append(took)
	NativeTick.enabled = true
	playlot._debris_expiry.clear()
	native_us.sort()
	script_us.sort()
	print("  %d players, %d props, %d doors, %d debris: median script %d us, native %d us a tick" % [playlot.players.size(),
		playlot.props.live_props().size(), _doors.size(), DEBRIS, script_us[script_us.size() >> 1], native_us[native_us.size() >> 1]])
	_check(native_us[-1] > 0 and script_us[-1] > 0, "both ways were timed")
	_finished += 1


func _zero() -> void:
	NativeTick.compared = 0
	NativeTick.mismatches = 0
	NativeTick.movers_ran = 0
	NativeTick.debris_ran = 0
	NativeTick.doors_ran = 0
	NativeTick.toys_ran = 0
