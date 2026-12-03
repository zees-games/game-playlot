extends Node

const Playlot := preload("../game/playlot.gd")
const PlaylotConfig := preload("../game/playlot_config.gd")
const PlaylotZee := preload("../game/playlot_zee.gd")

## An armed NPC's server tick split into senses, think and weapon drive, per soldier, on soldiers and rebels fighting on
## pg_flatgrass; the soldiers are taken out of the game's tick (`_dead`) and driven here in the same order.
## Run: godot --headless --path . res://tools/npc_tick_bench.tscn [-- --frames N]. A measurement, never a gate.

var _game: Playlot = null


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	var frames := 600
	var args := OS.get_cmdline_user_args()
	var at := args.find("--frames")
	if at >= 0 and at + 1 < args.size():
		frames = int(args[at + 1])

	var config := PlaylotConfig.new()
	config.records_directory = ""
	config.map_seconds = 0.0
	config.initial_map = &"pg_flatgrass"
	config.authoritative = true
	config.prop_spawn_interval = 0.0
	_game = Playlot.new()
	_game.name = "Server"
	_game.config = config
	_game.service_scope = &"npc_tick_bench"
	add_child(_game)
	for _i in range(120):
		await get_tree().process_frame
		if _game.maps != null and _game.maps.current != null:
			break
	_game.spawn_player(&"bot")
	_game.props.limits.spawn_interval = 0.0

	var bodies: Array[Node] = []
	for i in range(16):
		var angle := TAU * float(i) / 16.0
		var radius := 12.0 if i % 2 == 0 else 18.0
		var id: StringName = &"npc_soldier" if i % 2 == 0 else &"npc_rebel"
		var made := _game.props.spawn(id, &"bot", Vector3(cos(angle) * radius, 1.2, sin(angle) * radius))
		if made != null:
			bodies.append(made.node)
	for _i in range(90):
		await get_tree().physics_frame
	print("npc_tick_bench: %d armed NPCs, %d frames" % [bodies.size(), frames])

	for body in bodies:
		body.set("_dead", true)
	var delta := 1.0 / float(Engine.physics_ticks_per_second)
	await _time_ticks(bodies, frames, delta)
	await _time_think(bodies, frames / 2, delta)
	_time_calls(bodies[0], delta)
	get_tree().quit(0)


## The whole armed-NPC tick per soldier: senses, think, weapon drive.
func _time_ticks(bodies: Array[Node], frames: int, delta: float) -> void:
	var senses: Array[int] = []
	var think: Array[int] = []
	var drive: Array[int] = []
	var whole: Array[int] = []
	for _f in range(frames):
		await get_tree().physics_frame
		for body in bodies:
			if not is_instance_valid(body):
				continue
			var brain: Object = body.get("brain")
			var npc: GSNpcInstance = body.get("npc")
			var t0 := Time.get_ticks_usec()
			var _target := _game.npc_senses.update_target(npc, _game.npc_candidates_all, _game.npc_world.now(), _game.npc_candidates_all.size())
			var t1 := Time.get_ticks_usec()
			brain.set("wants_fire", false)
			brain.call("think", delta)
			var t2 := Time.get_ticks_usec()
			if body.call("is_armed"):
				body.call("_drive_weapon")
			var t3 := Time.get_ticks_usec()
			senses.append(t1 - t0)
			think.append(t2 - t1)
			drive.append(t3 - t2)
			whole.append(t3 - t0)

	print("npc_tick_bench: per soldier tick, us: median senses %.1f think %.1f drive %.1f whole %.1f" % [
		_median(senses), _median(think), _median(drive), _median(whole)])
	print("npc_tick_bench: means, us: senses %.2f think %.2f drive %.2f whole %.2f" % [
		_mean(senses), _mean(think), _mean(drive), _mean(whole)])


func _time_think(bodies: Array[Node], frames: int, delta: float) -> void:
	# The think itself, in the brain's own order (Playlot runs no scheduler): clock + character, senses, tree, machine.
	var advance: Array[int] = []
	var sense: Array[int] = []
	var tree_tick: Array[int] = []
	var machine_tick: Array[int] = []
	for _f in range(frames):
		await get_tree().physics_frame
		for body in bodies:
			if not is_instance_valid(body):
				continue
			var brain: Object = body.get("brain")
			var npc: GSNpcInstance = body.get("npc")
			var _target := _game.npc_senses.update_target(npc, _game.npc_candidates_all, _game.npc_world.now(), _game.npc_candidates_all.size())
			brain.set("wants_fire", false)
			var context: Object = brain.get("context")
			var tree: Object = brain.get("tree")
			var machine: Object = brain.get("machine")
			var t0 := Time.get_ticks_usec()
			context.call("advance", delta)
			brain.call("_refresh_character")
			var t1 := Time.get_ticks_usec()
			brain.call("_sense")
			var t2 := Time.get_ticks_usec()
			if tree != null:
				brain.set("last_status", tree.call("tick", context))
			var t3 := Time.get_ticks_usec()
			if machine != null:
				machine.call("tick", context)
			var t4 := Time.get_ticks_usec()
			if body.call("is_armed"):
				body.call("_drive_weapon")
			advance.append(t1 - t0)
			sense.append(t2 - t1)
			tree_tick.append(t3 - t2)
			machine_tick.append(t4 - t3)
	print("npc_tick_bench: think split, mean us: advance %.2f sense %.2f tree %.2f machine %.2f" % [
		_mean(advance), _mean(sense), _mean(tree_tick), _mean(machine_tick)])


## Per call, the helpers the tick makes many of, and the leaves a fighting soldier runs every think.
func _time_calls(body0: Node, delta: float) -> void:
	var brain0: Object = body0.get("brain")
	var rig: Node = body0.get("zee_rig")
	const N := 20000
	var t := Time.get_ticks_usec()
	for _i in N:
		var _m: bool = brain0.call("_is_melee")
	var melee_ns := float(Time.get_ticks_usec() - t) * 1000.0 / N
	t = Time.get_ticks_usec()
	for _i in N:
		var _d := PlaylotZee.current_def(rig)
	var def_ns := float(Time.get_ticks_usec() - t) * 1000.0 / N
	print("npc_tick_bench: per call, ns: _is_melee %.0f current_def %.0f" % [melee_ns, def_ns])

	_time_leaves(brain0, body0, delta)


## The leaves, per call (side effects and all: the run is over).
func _time_leaves(brain0: Object, body0: Node, delta: float) -> void:
	var t := 0
	var ctx0: Object = brain0.get("context")
	var muzzle: Vector3 = body0.call("muzzle")
	var leaves := {
		"flee_danger": func() -> void: brain0.call("flee_danger", ctx0, 5.0),
		"hold_range": func() -> void: brain0.call("hold_range", ctx0, 4.5, 8.0, 16.0),
		"ready_to_fire": func() -> void: brain0.call("ready_to_fire", muzzle, 14.0),
		"aim_solution": func() -> void: brain0.call("aim_solution", muzzle),
		"steer_goal": func() -> void: brain0.call("_steer_goal", Vector3(3, 0, 3)),
		"spaced_direction": func() -> void: brain0.call("_spaced_direction", brain0.get("npc").call("position"), Vector3(3, 0, 3), 1.6),
		"steer_toward": func() -> void: brain0.call("steer_toward", Vector3(3, 0, 3), 4.5, delta),
		"watch_progress": func() -> void: brain0.call("_watch_progress", brain0.get("npc").call("position"), Vector3(3, 0, 3)),
		"face": func() -> void: brain0.call("face", Vector3(1, 0, 1)),
		"target_position": func() -> void: brain0.call("target_position", Vector3.INF),
		"tune": func() -> void: brain0.call("tune", &"speed", 4.5),
		"claim_role": func() -> void: brain0.call("claim_role", &"flank", 1),
		"tactics": func() -> void: brain0.call("tactics"),
		"has_target": func() -> void: brain0.get("npc").call("has_target"),
	}
	var line := "npc_tick_bench: leaves, ns:"
	for leaf: String in leaves:
		var fn: Callable = leaves[leaf]
		t = Time.get_ticks_usec()
		for _i in 2000:
			fn.call()
		line += " %s %.0f" % [leaf, float(Time.get_ticks_usec() - t) * 1000.0 / 2000.0]
	print(line, " (target %s)" % String(brain0.get("npc").get("target_id")))


static func _median(values: Array[int]) -> float:
	if values.is_empty():
		return 0.0
	var sorted := values.duplicate()
	sorted.sort()
	return float(sorted[sorted.size() / 2])


static func _mean(values: Array[int]) -> float:
	if values.is_empty():
		return 0.0
	var total := 0
	for v in values:
		total += v
	return float(total) / float(values.size())
