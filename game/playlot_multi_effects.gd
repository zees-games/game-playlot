extends Node3D
## What leaves the multi-tool's palm emitter, one look per mode: the physics gun's grab flare, the gravity gun's punt shock ring, push's double pulse, spawn's orb, the remover's red lance and the tool gun's thin trace; and while a prop is held, a ring spinning round the palm.
## Owned by the device and drawn in world space from its muzzle, so it is the same on the player's own arms, on everyone else's wrist and in third person. Driven only by replicated state: a mode, the fire counter's kick and the server's held list.
## Five nodes built once and reused, so a burst allocates nothing.

const PlaylotMultitool := preload("playlot_multitool.gd")

const HOLD_LINGER := 0.12

## The emitter's mouth: every burst and the hold ring follow it, read after the client's frame placed it.
var muzzle: Node3D = null

var _rings: Array[MeshInstance3D] = []
var _tracer: MeshInstance3D
var _orb: MeshInstance3D
var _hold_ring: MeshInstance3D
var _mode: StringName = &""
var _age := 1.0
var _from := Vector3.ZERO
var _aim := Vector3.FORWARD
var _hold := 0.0
var _hold_at := Transform3D.IDENTITY
var _spin := 0.0
var _last_fired: StringName = &""
## Places, sizes and fades the parts each frame, in gs-sim.
var _frame: RefCounted = GSNativeHooks.make(&"GSSimPlaylotEffects", "nothing leaves the multi-tool")


func _init() -> void:
	name = "Effects"
	top_level = true
	process_priority = 100
	for i in 2:
		_rings.append(_part("Ring%d" % i, _torus()))
	var line := CylinderMesh.new()
	line.top_radius = 1.0
	line.bottom_radius = 1.0
	line.height = 1.0
	line.radial_segments = 8
	line.rings = 1
	line.cap_top = false
	line.cap_bottom = false
	_tracer = _part("Tracer", line)
	var ball := SphereMesh.new()
	ball.radius = 1.0
	ball.height = 2.0
	ball.radial_segments = 12
	ball.rings = 6
	_orb = _part("Orb", ball)
	_hold_ring = _part("HoldRing", _torus())


## A burst of [param mode]'s effect from [param from] along [param aim] (world space).
func fire(mode: StringName, from: Vector3, aim: Vector3) -> void:
	_mode = mode
	_last_fired = mode
	_from = from
	_aim = aim.normalized() if aim.length_squared() > 0.0001 else Vector3.FORWARD
	_age = 0.0
	var colour: Color = PlaylotMultitool.COLOURS.get(mode, Color.WHITE)
	for part in [_rings[0], _rings[1], _tracer, _orb]:
		(part.material_override as StandardMaterial3D).albedo_color = colour


## A prop held this frame by [param mode] from [param from]: the palm ring spins while it lasts.
func hold(mode: StringName, from: Vector3, aim: Vector3) -> void:
	_hold = HOLD_LINGER
	_hold_at = _facing(from, aim)
	var colour: Color = PlaylotMultitool.COLOURS.get(mode, Color.WHITE)
	(_hold_ring.material_override as StandardMaterial3D).albedo_color = colour


## The mode of the last burst, and whether one or a hold is showing: for the suites.
func describe() -> Dictionary:
	return {"fired": _last_fired, "bursting": _tracer.visible or _orb.visible or _rings[0].visible, "holding": _hold_ring.visible}


# native-twin: GSSimPlaylotEffects.frame
func _process(delta: float) -> void:
	if _frame != null:
		_frame.frame(self, delta)


## A transform at [param at] whose -Z is [param direction]; the torus is turned so its hole faces along it.
static func _facing(at: Vector3, direction: Vector3) -> Transform3D:
	var forward := direction.normalized() if direction.length_squared() > 0.0 else Vector3.FORWARD
	var up := Vector3.RIGHT if absf(forward.dot(Vector3.UP)) > 0.99 else Vector3.UP
	return Transform3D(Basis.looking_at(forward, up), at)


static func _torus() -> TorusMesh:
	var ring := TorusMesh.new()
	ring.inner_radius = 0.86
	ring.outer_radius = 1.0
	ring.rings = 24
	ring.ring_segments = 6
	return ring


func _part(part_name: String, mesh: Mesh) -> MeshInstance3D:
	var made := MeshInstance3D.new()
	made.name = part_name
	made.mesh = mesh
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# Mixed, not added: added over sky and grass the orange ring and the yellow one read the same.
	material.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.no_depth_test = false
	made.material_override = material
	made.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	made.visible = false
	add_child(made)
	return made
