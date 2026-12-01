extends RefCounted

const PlaylotGeometry := preload("playlot_geometry.gd")
const PlaylotMaterials := preload("playlot_materials.gd")

## A map document's plain boxes on a few shared static bodies instead of one body each.
##
## [b]Why.[/b] A body per box made pgc_fork 27,000 StaticBody3Ds: each costs a node, a physics
## object and a free, so building and freeing the map was most of its load. Here the plain boxes
## of one material in one [constant CELL] cell share a body, spread over parts of at most
## [constant SHAPES_PER_BODY] shapes by gs-map's [GSMapShapeChunks] (Godot frees a body's shapes in
## O(n²)), and are drawn, when drawn, as one merged mesh per colour under that body.
##
## [b]Which boxes.[/b] [method batches] says: not a volume or brush (built elsewhere), not of a
## material that breaks (a pane is hit, broken and hidden on its own: `pg_box` per node, read by
## gs-props' GSPropPanes), and not see-through (hide_box_meshes keeps those drawn). Everything else
## in a document is static, never moved, toggled or scripted.
##
## [b]Which box a hit was.[/b] A shared body has no `pg_box`; it has [constant META_BOXES], a
## PackedInt32Array from shape index to box index, on the root and on each part.
## [method box_index] answers both kinds from a ray's `collider` and `shape`.
##
## `pl_box_batch 0` (PgData.box_batch) builds the old body per box.

## Side of a cell, in metres, whose boxes of one material share a body (PlaylotBoxBatch's mesh cell).
const CELL := 64.0
## Shapes on one body before a part is made.
const SHAPES_PER_BODY := 256
## Shape index -> box index, on every shared body (root and parts).
const META_BOXES := &"pg_boxes"
## True on a shared root body, whose meshes hide_box_meshes hides.
const META_BATCH := &"pg_box_batch"


## Whether box [param b] of [param material] and [param colour] may share a body.
static func batches(b: Dictionary, material: String, colour: Color) -> bool:
	if b.has("brush") or colour.a < 0.999:
		return false
	if material == "":
		return true
	if PlaylotMaterials.is_volume(material):
		return false
	var surface := PlaylotMaterials.surface(material)
	return surface == null or surface.break_health <= 0.0


## The key of the body box [param at] of [param material] goes on.
static func key_of(at: Vector3, material: String) -> String:
	return "%d|%d|%s" % [floori(at.x / CELL), floori(at.z / CELL), material]


## Builds [param groups] (key -> `{material, items: [[index, frame, size, colour], ...]}`) under
## [param parent], one shared body per group, and returns how many bodies (roots and parts) it
## made. Draws a merged mesh per colour under each root when [param draw].
static func build(parent: Node3D, groups: Dictionary, draw: bool) -> int:
	var made := 0
	var n := 0
	for key: String in groups:
		var group: Dictionary = groups[key]
		var material: String = group["material"]
		var root := StaticBody3D.new()
		root.name = "BoxCell%d" % n
		n += 1
		root.set_meta(META_BATCH, true)
		if material != "":
			PlaylotMaterials.apply(root, material)
		parent.add_child(root)
		var chunks := GSMapShapeChunks.new(root, SHAPES_PER_BODY)
		var tables := {}
		var tools := {}
		for item: Array in group["items"]:
			var frame: Transform3D = item[1]
			var size: Vector3 = item[2]
			var cube := BoxShape3D.new()
			cube.size = size
			var cs := CollisionShape3D.new()
			cs.shape = cube
			cs.transform = frame
			var body := chunks.body_for_next()
			body.add_child(cs)
			var id := body.get_instance_id()
			if not tables.has(id):
				tables[id] = PackedInt32Array()
			var table: PackedInt32Array = tables[id]
			table.append(int(item[0]))
			tables[id] = table
			if draw:
				var colour: Color = item[3]
				if not tools.has(colour):
					var tool := SurfaceTool.new()
					tool.begin(Mesh.PRIMITIVE_TRIANGLES)
					tools[colour] = tool
				GSMapBoxWorld.add_box(tools[colour] as SurfaceTool, frame, size)
		# After building: a part copies the root's metadata when it is made.
		for body: StaticBody3D in GSMapShapeChunks.bodies_of(root):
			body.set_meta(META_BOXES, tables.get(body.get_instance_id(), PackedInt32Array()))
			made += 1
		var look := 0
		for colour: Color in tools:
			var mesh := MeshInstance3D.new()
			mesh.name = "Boxes%d" % look
			look += 1
			mesh.mesh = (tools[colour] as SurfaceTool).commit()
			mesh.material_override = PlaylotGeometry._material(colour)
			root.add_child(mesh)
	return made


## The document box a physics hit was, from its `collider` and `shape`; -1 for none.
static func box_index(collider: Object, shape: int) -> int:
	var node := collider as Node
	if node == null:
		return -1
	if node.has_meta(&"pg_box"):
		return int(node.get_meta(&"pg_box"))
	if not node.has_meta(META_BOXES):
		return -1
	var table: PackedInt32Array = node.get_meta(META_BOXES)
	return table[shape] if shape >= 0 and shape < table.size() else -1
