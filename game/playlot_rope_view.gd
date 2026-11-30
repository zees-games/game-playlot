extends MeshInstance3D

## A rope, drawn: a line between two points, redrawn when either end moves.
##
## One drawer for both ends of the wire. The server's [PlaylotConstraints] draws the ropes
## it simulates — which is all an offline game or a listen server ever sees — and a
## connected client's [PlaylotPropNet] draws the ones it is told about. Two drawers would
## be two ropes that disagree about where a rope is.
##
## Top level, so the line is in world space whatever it is parented under: the endpoints
## are world points and a mesh inheriting a rotating crate's transform would draw the rope
## spinning with the crate.

const COLOUR := Color(0.85, 0.80, 0.62)

var _drawn: ImmediateMesh = ImmediateMesh.new()

## Whether [method draw_between] has drawn anything yet.
var drawn := false

## What [method follow] tracks: the body this end hangs from and its point on it, the peer's
## node and its point on it, and the rope's length.
var _from: Node3D = null
var _from_local := Vector3.ZERO
var _peer_node: Node3D = null
var _peer_local := Vector3.ZERO
var _length := 0.0
var _last_a := Vector3.INF
var _last_b := Vector3.INF


func _init() -> void:
	name = "Rope"
	top_level = true
	mesh = _drawn
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = COLOUR
	material_override = material
	set_process(false)


## Draws the rope from [param a] to [param b], with a little sag on a slack one.
func draw_between(a: Vector3, b: Vector3, length: float = 0.0) -> void:
	drawn = true
	_drawn.clear_surfaces()
	global_transform = Transform3D.IDENTITY

	var span := a.distance_to(b)
	var slack := maxf(length - span, 0.0)
	var segments := 8 if slack > 0.05 else 1

	_drawn.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)

	for i in segments + 1:
		var t := float(i) / float(segments)
		var point := a.lerp(b, t)
		# A parabola under the straight line, as deep as half the slack. Not a catenary,
		# and nobody can tell at a rope's thickness.
		point.y -= sin(t * PI) * slack * 0.5
		_drawn.surface_add_vertex(point)

	_drawn.surface_end()


## A client's rope to another mirror: drawn from [param from]'s [param from_local] to
## [param peer]'s [param peer_local], every frame either end moved, until called again.
## A null [param peer] (its mirror not built yet) draws nothing until it is given.
##
## [b]Followed here, not redrawn by the snapshot hook.[/b] gs-net skips
## [code]_net_state_applied[/code] when a snapshot changes none of a prop's values
## (GSNetConfig.skip_unchanged_state_applied), so a rope drawn only from the hook froze where it
## was when its peer swung and this end hung still.
func follow(from: Node3D, from_local: Vector3, peer: Node3D, peer_local: Vector3, length: float) -> void:
	_from = from
	_from_local = from_local
	_peer_node = peer
	_peer_local = peer_local
	_length = length
	_last_a = Vector3.INF
	set_process(peer != null)
	_follow()


func _process(_delta: float) -> void:
	_follow()


func _follow() -> void:
	if _from == null or _peer_node == null or not is_instance_valid(_from) or not is_instance_valid(_peer_node):
		return
	var a := _from.to_global(_from_local)
	var b := _peer_node.to_global(_peer_local)
	if a == _last_a and b == _last_b:
		return
	_last_a = a
	_last_b = b
	draw_between(a, b, _length)
