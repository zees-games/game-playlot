extends GSNetBehaviour

## What a prop, an NPC or anything else with rigid-body physics replicates: where it is
## and how it is turned.
##
## [b]Server-authoritative and never predicted, and that is a decision rather than an
## omission.[/b] Godot's rigid-body solver is not reproducible across machines — island
## ordering, sleep thresholds and contact caching all differ — so a client that
## predicted a stack of barrels would disagree with the server within a second and be
## corrected continuously. That is why the whole sandbox is built around the client
## sending INTENT (spawn this, grab that) and the server owning the answer.
##
## The consequence a player feels is one round trip between clicking the physics gun and
## the prop moving, and it is the correct trade: a wrong-but-immediate barrel that snaps
## back is worse than a right one that starts a moment later.
##
## [member net_position] and [member net_rotation] are interpolated. Nothing else is
## replicated per tick: a client draws a prop, it does not simulate one.

var prop: Node3D = null


## gs-sim measures the motion between two snapshots, so it needs the hook on
## every one: skipped while a prop rests (gs-net API 26), a stopped prop would keep its last
## velocity and carry its rider on. Set before registration, where the native batch reads it.
func _init() -> void:
	state_applied_every_snapshot = true

var net_position: Vector3 = Vector3.ZERO
var net_rotation: Quaternion = Quaternion.IDENTITY

## Whether the server has frozen it — a physics gun's freeze. Replicated because it
## changes how the prop is drawn, and because a frozen prop stops sending changes and a
## client otherwise cannot tell "frozen" from "the packets stopped".
var net_frozen: bool = false

## The tool gun's resize. Quantised: nobody tells 1.003 from 1.0, and a float per prop per
## change is bandwidth for nothing.
var net_scale: float = 1.0

## The tool gun's paint, as RGBA8 in one int; 0 is "the catalogue's own colour".
var net_tint: int = 0

## The ropes from this prop, one slot of four fields each, up to
## [constant PlaylotProp.ROPE_SLOTS]: `peer` -1 none, 0 to a point in the world, otherwise
## the other prop's net id. Fields rather than an array because a replicated field is a
## property; slot 0 keeps the names the single rope had. The physics of every rope is the
## server's either way.
var net_rope_peer: int = -1
var net_rope_a: Vector3 = Vector3.ZERO
var net_rope_b: Vector3 = Vector3.ZERO
var net_rope_length: float = 0.0
var net_rope1_peer: int = -1
var net_rope1_a: Vector3 = Vector3.ZERO
var net_rope1_b: Vector3 = Vector3.ZERO
var net_rope1_length: float = 0.0
var net_rope2_peer: int = -1
var net_rope2_a: Vector3 = Vector3.ZERO
var net_rope2_b: Vector3 = Vector3.ZERO
var net_rope2_length: float = 0.0

## The field-name prefix of each slot.
const ROPE_FIELDS := ["net_rope", "net_rope1", "net_rope2"]

## `func(node: Node) -> int`: a body's net id. Set by the server's bridge, which knows them.
var net_id_of: Callable = Callable()

## `func(net_id: int) -> Node3D`: the mirror a net id draws. Set by a client's bridge.
var mirror_of: Callable = Callable()

## One view per slot, null where nothing is drawn.
var _rope_views: Array = [null, null, null]
var _applied_scale: float = 1.0
var _applied_tint: int = 0


func _register_net_vars() -> void:
	_mirrored_as(&"playlot_prop", "playlot_prop_net.gd")

	replicate(&"net_position", GSNetVar.Type.VECTOR3_POSITION).interpolated()
	# Smallest-three, nine bits an element. A prop's orientation does not need more:
	# the error is under a degree and nobody aligns a barrel to a degree.
	replicate(&"net_rotation", GSNetVar.Type.QUATERNION).bits(9).interpolated()
	replicate(&"net_frozen", GSNetVar.Type.BOOL)
	replicate(&"net_scale", GSNetVar.Type.FLOAT_RANGE).range_of(0.25, 4.0).bits(10)
	replicate(&"net_tint", GSNetVar.Type.UINT).bits(32)
	for slot: String in ROPE_FIELDS:
		replicate(StringName(slot + "_peer"), GSNetVar.Type.INT).bits(32)
		replicate(StringName(slot + "_a"), GSNetVar.Type.VECTOR3_RANGE).range_of(-16.0, 16.0).bits(12)
		replicate(StringName(slot + "_b"), GSNetVar.Type.VECTOR3_POSITION)
		replicate(StringName(slot + "_length"), GSNetVar.Type.FLOAT_RANGE).range_of(0.0, 64.0).bits(10)


## Authority only: where the physics server left the prop, its look and its ropes, into the replicated fields. The bridge
## has every one read at once each tick; this is for a script that extends this one.
func pull() -> void:
	pull_now(self)


## `func() -> float`: seconds per server tick, for the `mirror_velocity` meta gs-sim keeps on the node, which whoever
## stands on the mirror moves with (from two snapshots, never a clock). Set by a client's
## bridge on every mirror; unset, a mirror reports no velocity.
var tick_seconds_fn: Callable = Callable()

## The snapshot tick and the server's position at it, last time one arrived.
var _sent_tick: int = -1
var _sent_position: Vector3 = Vector3.ZERO


## How many ropes this mirror draws. For a check.
func ropes_drawn() -> int:
	var drawn := 0
	for view: Object in _rope_views:
		if view != null and bool(view.get(&"drawn")):
			drawn += 1
	return drawn


## `GSSimBodyMirror`: reads every body into its behaviour before a snapshot and draws a client's from it. Null
## without a gs-sim that has it.
static var _mirror: Object = null


static func mirror() -> Object:
	if _mirror == null and ClassDB.class_exists(&"GSSimBodyMirror"):
		_mirror = ClassDB.instantiate(&"GSSimBodyMirror")

	return _mirror


## Names what gs-sim does for this script: where the body is and how it is drawn. A script that extends it and has a
## `pull` or a `_draw` of its own keeps it.
func _mirrored_as(shape: StringName, stock: String) -> void:
	var native := mirror()

	if native != null:
		native.call(&"bind", self, stock, shape)  # perf-lint: allow dynamic_call once per body


## Reads one body now, for its announcement; the bridge reads all of them every tick.
static func pull_now(behaviour: GSNetBehaviour) -> void:
	var native := mirror()

	if native != null:
		native.call(&"pull", behaviour)  # perf-lint: allow dynamic_call once per spawn
