extends GSGameCheckSuite

const Playlot := preload("../game/playlot.gd")
const PlaylotConfig := preload("../game/playlot_config.gd")
const PlaylotPlayer := preload("../game/playlot_player.gd")
const NativeTick := preload("../game/playlot_native_tick.gd")

## The tick's stages on gs-sim's `GSSimPlaylot` and `GSSimPlaylotTick`: a match of bots on pg_flatgrass with debris falling due,
## doors shut and opened and a ball through a pane, a chain of doors, and a mod's own pane impacts still shown everything. With no
## library it is skipped, and says so.


## A mod's pane impacts: its hook must see every body, fast or not.
class ModdedImpacts extends GSPropPaneImpacts:
	var noted := 0

	func note_body(body: RigidBody3D) -> void:
		noted += 1
		super.note_body(body)


const SECTIONS := 4
const CHECKS := 7
const BOTS := 32
const DOORS := 24
const DEBRIS := 48
const BALLS := 24
const MATCH_TICKS := 900
const MOD_TICKS := 20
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
	_check(ClassDB.class_exists(NativeTick.NATIVE) and ClassDB.class_exists(NativeTick.TICKS), "it has both of the game's classes")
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


## Bots running in circles, balls thrown about, doors opened and shut, debris falling due.
func _section_match() -> void:
	_entered += 1
	print("a match of %d bots" % BOTS)
	var gone := await _play(MATCH_TICKS)
	_check(gone == DEBRIS, "the debris that fell due all went", "%d of %d gone" % [gone, DEBRIS])
	_check(_doors.any(func(id: int) -> bool: return playlot.door_swing(id) > 0.0), "doors told to open have swung")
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
		playlot.tick_native()._ticks.expire_debris(playlot._debris_expiry, playlot.props, playlot._clock_seconds(), GSPropSpawner.REASON_CLEANUP)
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


## One door's arrival opening the next one down the table, and one before it.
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
	playlot._set_door(playlot.props.get_prop(first), true)
	_settle()
	_check(playlot.door_is_open(_doors[5]) and is_equal_approx(playlot.door_swing(_doors[1]), 1.0), "the chain swings to its end")
	_finished += 1


func _settle() -> void:
	for _i in 240:
		playlot.tick_native()._ticks.swing_doors(playlot._doors, playlot.props, playlot.io, (1.0 / 60.0) / 0.6)  # a door takes 0.6 s


func _section_override() -> void:
	_entered += 1
	print("a mod's own pane impacts")
	_add_pane(Vector3(0.0, 300.0, 60.0))  # out of reach: with the last pane gone nothing is noted
	var stock := playlot._pane_hits
	var modded := ModdedImpacts.new()
	playlot._pane_hits = modded
	for _i in MOD_TICKS:
		await _step()
	_check(modded.noted >= MOD_TICKS * _balls.size(), "are shown every body", "%d shown" % modded.noted)
	playlot._pane_hits = stock
	_finished += 1
