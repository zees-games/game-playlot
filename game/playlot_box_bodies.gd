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
## [b]Who uses it.[/b] PgData (a document's boxes), and through [method box] the built-in maps'
## own boxes: pg_flatgrass and pg_generated (PlaylotWorldGen), whose boxes have no document index
## (-1 in the table).
##
## [b]Drawn meshes.[/b] A colour with one box in its body is not drawn alone: those boxes fold into
## one mesh per colour per [constant COARSE] cell, under the first root of that cell (the 256 m
## singleton fold PlaylotBoxBatch does for unbatched boxes).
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
## True on a shared root body whose boxes were drawn: the map's contact shade reads its box shapes.
const META_DRAWN := &"pg_box_drawn"
## Whether [method build] folds a body's single-box colours into the coarse cell's mesh by default
## (pg_data's maps); off draws each body's colours under it.
static var coarse_fold := true
## Side of a cell, in metres, whose lone-colour boxes fold into one drawn mesh per colour.
const COARSE := CELL * 4.0


## Queues a box in [param groups] for [method build] (by its 64 m cell and [param material]);
## [param index] is its document box, -1 for none.
static func build_queue(groups: Dictionary[String, Array], index: int, frame: Transform3D, size: Vector3,
		colour: Color, material: String) -> void:
	var key := "%d|%d|%s" % [floori(frame.origin.x / CELL), floori(frame.origin.z / CELL), material]
	if not groups.has(key):
		groups[key] = []
	groups[key].append([index, frame, size, colour, material])


## A map script's static box: queued in [param groups] when [param batch] and it [method batches],
## returning null; otherwise its own body (PlaylotGeometry.box, [param material] applied).
static func box(parent: Node3D, groups: Dictionary[String, Array], batch: bool, at: Vector3,
		size: Vector3, colour: Color, material: String = "") -> StaticBody3D:
	if batch and batches(false, material, colour):
		build_queue(groups, -1, Transform3D(Basis.IDENTITY, at), size, colour, material)
		return null
	var body := PlaylotGeometry.box(parent, at, size, colour)
	if material != "":
		PlaylotMaterials.apply(body, material)
	return body


## Whether a box of [param material] and [param colour] may share a body ([param brush]: it is a brush).
static func batches(brush: bool, material: String, colour: Color) -> bool:
	if brush or colour.a < 0.999:
		return false
	if material == "":
		return true
	if PlaylotMaterials.is_volume(material):
		return false
	var surface := PlaylotMaterials.surface(material)
	return surface == null or surface.break_health <= 0.0


## Builds [param groups] (cell and material key -> `[[index, frame, size, colour, material], ...]`,
## never empty) under [param parent], one shared body per group, and returns how many bodies
## (roots and parts) it made. Draws a merged mesh per colour under each root when [param draw];
## [param fold] folds a body's single-box colours into the [constant COARSE] cell's mesh.
static func build(parent: Node3D, groups: Dictionary[String, Array], draw: bool, fold: bool = coarse_fold) -> int:
	var made := 0
	var n := 0
	# Keyed by coarse cell and colour: the lone-box mesh, the root it goes under, its colour.
	var coarse_tools: Dictionary[String, SurfaceTool] = {}
	var coarse_roots: Dictionary[String, StaticBody3D] = {}
	var coarse_colours: Dictionary[String, Color] = {}
	for key: String in groups:
		var material: String = (groups[key][0] as Array)[4]
		var root := StaticBody3D.new()
		root.name = "BoxCell%d" % n
		n += 1
		root.set_meta(META_BATCH, true)
		if draw:
			root.set_meta(META_DRAWN, true)
		if material != "":
			PlaylotMaterials.apply(root, material)
		parent.add_child(root)
		var chunks := GSMapShapeChunks.new(root, SHAPES_PER_BODY)
		var tables: Dictionary[int, PackedInt32Array] = {}
		var tools: Dictionary[Color, SurfaceTool] = {}
		var lone: Dictionary[Color, int] = {}
		var lone_frame: Dictionary[Color, Transform3D] = {}
		var lone_size: Dictionary[Color, Vector3] = {}
		for item: Array in groups[key]:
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
			# A PackedInt32Array is a value: append to a copy and store it back.
			var table := tables[id]
			table.append(int(item[0]))
			tables[id] = table
			if draw:
				var colour: Color = item[3]
				if not tools.has(colour):
					var tool := SurfaceTool.new()
					tool.begin(Mesh.PRIMITIVE_TRIANGLES)
					tools[colour] = tool
					lone_frame[colour] = frame
					lone_size[colour] = size
				lone[colour] = lone.get(colour, 0) + 1
				GSMapBoxWorld.add_box(tools[colour], frame, size)
		# After building: a part copies the root's metadata when it is made.
		for body: StaticBody3D in GSMapShapeChunks.bodies_of(root):
			body.set_meta(META_BOXES, tables.get(body.get_instance_id(), PackedInt32Array()))
			made += 1
		var look := 0
		for colour: Color in tools:
			if fold and lone[colour] == 1:
				# Drawn with the other lone boxes of its colour in its coarse cell.
				var at := lone_frame[colour].origin
				var coarse := "%d|%d|%s" % [floori(at.x / COARSE), floori(at.z / COARSE), colour.to_html()]
				if not coarse_tools.has(coarse):
					var tool := SurfaceTool.new()
					tool.begin(Mesh.PRIMITIVE_TRIANGLES)
					coarse_tools[coarse] = tool
					coarse_roots[coarse] = root
					coarse_colours[coarse] = colour
				GSMapBoxWorld.add_box(coarse_tools[coarse], lone_frame[colour], lone_size[colour])
				continue
			_add_mesh(root, tools[colour], colour, "Boxes%d" % look)
			look += 1
	var lone_n := 0
	for coarse: String in coarse_tools:
		_add_mesh(coarse_roots[coarse], coarse_tools[coarse], coarse_colours[coarse], "Lone%d" % lone_n)
		lone_n += 1
	return made


static func _add_mesh(root: StaticBody3D, tool: SurfaceTool, colour: Color, mesh_name: String) -> void:
	var mesh := MeshInstance3D.new()
	mesh.name = mesh_name
	mesh.mesh = tool.commit()
	mesh.material_override = PlaylotGeometry._material(colour)
	root.add_child(mesh, true)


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
