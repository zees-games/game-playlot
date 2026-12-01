extends GSGameCheckSuite

const PlaylotBoxBatch := preload("../game/playlot_box_batch.gd")
const PgData := preload("../maps/pg_data.gd")
const PlaylotBoxBodies := preload("../game/playlot_box_bodies.gd")
const PlaylotMapSurvey := preload("../game/playlot_map_survey.gd")
const PlaylotMap := preload("../game/playlot_map.gd")
const PlaylotWorldGen := preload("../game/playlot_worldgen.gd")

## A box map is drawn as one mesh per material per cell, not one per box, and nothing a player collides with or breaks changes. This is the draw budget for the web renderer.
## Liquid and foliage volumes fold into one mesh per look per 64 m cell (`cl_liquid_merge 1`), one per box with it off,
## counted on a synthetic set and on pgc_balkans (pgc_bigisland and pgc_valley are printed too).
## The plain boxes share a body per material per 64 m cell (`pl_box_batch 1`, PlaylotBoxBodies), at most 256 shapes a body,
## and a hit, the survey and the drawn meshes still find every box; the first two sections build the old body per box.
## The last section: a body's lone-colour box is drawn with the others of its 256 m cell, the contact shade still
## finds the drawn shared boxes, and pg_flatgrass and pg_generated share bodies too with the same survey.
## Run: godot --headless --path . res://examples/headless_box_batch.tscn

const CHECKS := 17 + 9 + 6
const SECTIONS := 4
const LIQUID_MAP := "res://maps/custom/pgc_balkans.json"
const LIQUID_EXTRA_MAPS: Array[String] = ["res://maps/custom/pgc_bigisland.json", "res://maps/custom/pgc_valley.json"]


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _visible_meshes(root: Node) -> int:
	var n := 0
	for c in root.find_children("*", "MeshInstance3D", true, false):
		var m := c as MeshInstance3D
		if m.is_visible_in_tree():
			n += 1
	return n


func _run() -> void:
	print("game-playlot: box batching")
	var boxes: Array = []
	for i in 40:
		boxes.append({"at": [float(i) * 2.0, 1, 0], "size": [1, 2, 1], "colour": "floor"})
	boxes.append({"at": [200, 1, 0], "size": [1, 2, 1], "colour": "floor"})
	boxes.append({"at": [300, 1, 0], "size": [1, 2, 1], "colour": "floor"})
	boxes.append({"at": [400, 1, 0], "size": [1, 2, 1], "colour": "floor"})
	boxes.append({"at": [0, 1, 5], "size": [1, 2, 1], "colour": "#ff0000"})
	boxes.append({"at": [2, 1, 5], "size": [1, 2, 1], "colour": "#ff000040"})
	var root := Node3D.new()
	add_child(root)
	PgData.build_into(root, {"boxes": boxes}, false, true)
	var before := _visible_meshes(root)
	var got := PlaylotBoxBatch.build(root, PlaylotBoxBatch.CELL, true)
	var after := _visible_meshes(root)
	_check(before == 45, "45 boxes draw 45 meshes before batching (%d)" % before)
	_check(int(got["boxes"]) == 42, "the 40 floor boxes of two cells and the 2 lone ones of one 256 m cell fold (%s)" % [got])
	_check(after < before / 2, "the draws fall by more than half (%d -> %d)" % [before, after])
	_check(after == 6, "two floor cells, the coarse cell, the far box, the lone red and the see-through one (%d)" % after)
	var bodies := 0
	for c in root.get_children():
		if c is StaticBody3D:
			bodies += 1
	_check(bodies == 45, "every box keeps its body (%d)" % bodies)
	var holder: Node = root.get_node(PlaylotBoxBatch.NODE_NAME)
	var merged: MeshInstance3D = holder.get_child(0)
	var box := merged.mesh.get_aabb()
	_check(box.size.x > 60.0 and box.size.x < 90.0, "a cell's mesh spans its boxes (%s)" % [box.size])
	_check(merged.mesh.surface_get_material(0) != null, "the merged mesh keeps the shared material")
	var again := PlaylotBoxBatch.build(root, PlaylotBoxBatch.CELL, true)
	_check(int(again["boxes"]) == 0, "a second pass folds nothing")
	var uses := _visible_meshes(root)
	_check(uses == after, "and the draws stay where they were (%d)" % uses)
	root.queue_free()
	_run_liquids()
	await _run_bodies()
	await _run_maps()
	_report_sections(4, 4, SECTIONS, CHECKS)


## Visible meshes and liquid records of a document built with the volume merge [param merge], after the box batch.
func _build_counts(doc: Dictionary, merge: bool) -> Dictionary:
	var keep := PgData.liquid_merge
	PgData.liquid_merge = merge
	var root := Node3D.new()
	add_child(root)
	var liquids := PgData.build_into(root, doc, false, true)
	PgData.liquid_merge = keep
	var _batched := PlaylotBoxBatch.build(root, PlaylotBoxBatch.CELL, true)
	var counts := {"meshes": _visible_meshes(root), "liquids": liquids.size(), "bodies": 0}
	var bodies := 0
	for c in root.get_children():
		if c is StaticBody3D:
			bodies += 1
	counts["bodies"] = bodies
	root.free()
	return counts


func _run_liquids() -> void:
	print("game-playlot: liquid volume merge")
	var boxes: Array = []
	for i in 20:
		boxes.append({"at": [float(i) * 2.0, 0, 0], "size": [2, 1, 2], "material": "water"})
	boxes.append({"at": [100, 0, 0], "size": [2, 1, 2], "material": "water", "turn": [0, 1, 0, 45]})
	var doc := {"boxes": boxes}
	var off := _build_counts(doc, false)
	var on := _build_counts(doc, true)
	_check(int(off["meshes"]) == 21, "with cl_liquid_merge 0, 21 water boxes draw 21 meshes (%d)" % int(off["meshes"]))
	_check(int(on["meshes"]) == 2, "with it on, one mesh per 64 m cell: 2 (%d)" % int(on["meshes"]))
	_check(int(on["liquids"]) == 21 and int(off["liquids"]) == 21, "both keep all 21 liquid volumes (%d, %d)" % [int(on["liquids"]), int(off["liquids"])])
	_check(int(on["bodies"]) == 0 and int(off["bodies"]) == 0, "and no water box gets a body either way")

	var read := PgData.read_doc(LIQUID_MAP)
	_check(read.ok, "%s reads (%s)" % [LIQUID_MAP, read.error])
	if not read.ok:
		_check(false, "balkans not counted")
		_check(false, "balkans not counted")
		_check(false, "balkans not counted")
		return
	var map: Dictionary = read.value
	var map_off := _build_counts(map, false)
	var map_on := _build_counts(map, true)
	print("  liquid merge pgc_balkans: visible meshes %d -> %d, liquid volumes %d -> %d" % [
		int(map_off["meshes"]), int(map_on["meshes"]), int(map_off["liquids"]), int(map_on["liquids"])])
	_check(int(map_on["meshes"]) * 2 < int(map_off["meshes"]), "balkans draws fall by more than half (%d -> %d)" % [int(map_off["meshes"]), int(map_on["meshes"])])
	_check(int(map_on["liquids"]) == int(map_off["liquids"]) and int(map_on["liquids"]) > 0, "balkans keeps every liquid volume (%d)" % int(map_on["liquids"]))
	_check(int(map_on["bodies"]) == int(map_off["bodies"]), "and every body (%d)" % int(map_on["bodies"]))
	for path in LIQUID_EXTRA_MAPS:
		var extra := PgData.read_doc(path)
		if not extra.ok:
			print("  liquid merge %s: not readable (%s)" % [path.get_file(), extra.error])
			continue
		var e_off := _build_counts(extra.value, false)
		var e_on := _build_counts(extra.value, true)
		print("  liquid merge %s: visible meshes %d -> %d" % [path.get_file().get_basename(), int(e_off["meshes"]), int(e_on["meshes"])])


## Every StaticBody3D under [param root], parts included.
func _bodies(root: Node) -> Array[StaticBody3D]:
	var out: Array[StaticBody3D] = []
	for c in root.find_children("*", "StaticBody3D", true, false):
		out.append(c as StaticBody3D)
	return out


## Solids the survey reads from [param root].
func _surveyed(root: Node3D) -> Array:
	var survey: RefCounted = PlaylotMapSurvey.new()
	survey.call(&"_collect", root)
	return survey.get(&"solids")


func _run_bodies() -> void:
	print("game-playlot: shared box bodies")
	# 300 plain boxes in one cell (a root and a part), 10 in the next, a metal one, a glass pane and a see-through box.
	var boxes: Array = []
	for i in 300:
		boxes.append({"at": [float(i % 30) * 2.0, 1, floorf(float(i) / 30.0) * 2.0], "size": [1, 2, 1], "colour": "floor"})
	for i in 10:
		boxes.append({"at": [100.0 + float(i) * 2.0, 1, 0], "size": [1, 2, 1], "colour": "#ff0000", "turn": [0, 1, 0, 30]})
	boxes.append({"at": [4, 1, 25], "size": [1, 2, 1], "material": "metal"})
	boxes.append({"at": [0, 1, 40], "size": [1, 2, 1], "material": "glass"})
	boxes.append({"at": [2, 1, 40], "size": [1, 2, 1], "colour": "#ff000040"})
	var doc := {"boxes": boxes}

	var old := Node3D.new()
	add_child(old)
	PgData.build_into(old, doc, false, true)
	var old_bodies := _bodies(old).size()
	var old_solids := _surveyed(old)

	var root := Node3D.new()
	add_child(root)
	PgData.build_into(root, doc, true, true)
	var bodies := _bodies(root)
	var shapes := 0
	var fullest := 0
	var tables_right := true
	for body in bodies:
		var table: PackedInt32Array = body.get_meta(PlaylotBoxBodies.META_BOXES, PackedInt32Array())
		var k := 0
		for c in body.get_children():
			if not (c is CollisionShape3D):
				continue
			var at := (root.global_transform.affine_inverse() * (c as Node3D).global_transform).origin
			var index := PlaylotBoxBodies.box_index(body, k)
			if index < 0 or not at.is_equal_approx(PgData._vec((boxes[index] as Dictionary)["at"])):
				tables_right = false
			k += 1
		shapes += k
		fullest = maxi(fullest, k)
		if not body.has_meta(&"pg_box") and table.size() != k:
			tables_right = false
	print("  shared box bodies: %d boxes on %d bodies (%d with one body each)" % [boxes.size(), bodies.size(), old_bodies])
	_check(old_bodies == 313, "pl_box_batch 0 builds a body per box (%d)" % old_bodies)
	_check(bodies.size() == 6, "on, the 300 share a root and a part, the 10 and the metal one a body each, glass and the see-through box keep their own (%d)" % bodies.size())
	_check(shapes == 313 and fullest <= PlaylotBoxBodies.SHAPES_PER_BODY, "every box still has its shape, at most 256 a body (%d, fullest %d)" % [shapes, fullest])
	_check(tables_right, "each body's shape -> box table names the box at that shape")
	var glass_own := false
	for body in bodies:
		if int(body.get_meta(&"pg_box", -1)) == 311 and String(body.get_meta(&"pg_material", "")) != "":
			glass_own = true
	_check(glass_own, "the glass pane keeps its own pg_box body, for the panes to break")

	await get_tree().physics_frame
	var space := root.get_world_3d().direct_space_state
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(30, 10, 18), Vector3(30, -10, 18)))
	var red := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(104, 10, 0), Vector3(104, -10, 0)))
	var hit_box := -1 if hit.is_empty() else PlaylotBoxBodies.box_index(hit["collider"], int(hit["shape"]))
	var red_box := -1 if red.is_empty() else PlaylotBoxBodies.box_index(red["collider"], int(red["shape"]))
	_check(hit_box == 285 and red_box == 302, "a ray finds which box it hit, on a part too (%d, %d)" % [hit_box, red_box])

	var solids := _surveyed(root)
	var sum_old := Vector3.ZERO
	var sum_new := Vector3.ZERO
	for s: RefCounted in old_solids:
		sum_old += (s.get(&"xform") as Transform3D).origin
	for s: RefCounted in solids:
		sum_new += (s.get(&"xform") as Transform3D).origin
	_check(solids.size() == old_solids.size() and sum_new.is_equal_approx(sum_old),
		"the survey reads the same %d solids either way (%d)" % [old_solids.size(), solids.size()])
	_check(_visible_meshes(root) == 5, "drawn as a merged mesh per colour per body, and the two see-through boxes (%d)" % _visible_meshes(root))
	root.free()

	var server := Node3D.new()
	add_child(server)
	PgData.build_into(server, doc, true, false)
	_check(_visible_meshes(server) == 2 and _bodies(server).size() == 6,
		"a server builds the shared bodies with no meshes (%d meshes, %d bodies)" % [_visible_meshes(server), _bodies(server).size()])
	server.free()
	old.free()


## The survey's solids under [param root]: their count and the sum of their origins.
func _solid_sum(root: Node3D) -> Array:
	var sum := Vector3.ZERO
	var solids := _surveyed(root)
	for s: RefCounted in solids:
		sum += (s.get(&"xform") as Transform3D).origin
	return [solids.size(), sum]


func _same_solids(a: Array, b: Array) -> bool:
	return int(a[0]) == int(b[0]) and int(a[0]) > 0 and (a[1] as Vector3).is_equal_approx(b[1])


## Shade boxes PlaylotMap.add_contact_shade would read under [param root].
func _shade_boxes(root: Node3D) -> int:
	var map: Node3D = PlaylotMap.new()
	var boxes: Array = []
	map.call(&"_gather_shade_boxes", root, Transform3D.IDENTITY, boxes)
	map.free()
	return boxes.size()


func _run_maps() -> void:
	print("game-playlot: shared box bodies on the built-in maps")
	var keep := PgData.box_batch
	# Lone red boxes: three in three 64 m cells of one 256 m cell, one in the next.
	var lone: Array[Vector3] = [Vector3(10, 1, 10), Vector3(70, 1, 10), Vector3(130, 1, 10), Vector3(300, 1, 10)]
	var meshes: Dictionary[bool, int] = {}
	var made: Dictionary[bool, int] = {}
	for fold: bool in [true, false]:
		var groups: Dictionary[String, Array] = {}
		for i in lone.size():
			PlaylotBoxBodies.build_queue(groups, i, Transform3D(Basis.IDENTITY, lone[i]), Vector3(1, 2, 1), Color.RED, "")
		var at := Node3D.new()
		add_child(at)
		made[fold] = PlaylotBoxBodies.build(at, groups, true, fold)
		meshes[fold] = _visible_meshes(at)
		at.free()
	_check(meshes[true] == 2 and meshes[false] == 4 and made[true] == 4 and made[false] == 4,
		"lone boxes draw one mesh per 256 m cell (%d, %d unfolded), bodies unchanged (%d)" % [meshes[true], meshes[false], made[true]])

	var boxes: Array = []
	for i in 20:
		boxes.append({"at": [float(i) * 2.0, 1, 0], "size": [1, 2, 1], "colour": "floor"})
	for p: Vector3 in lone:
		boxes.append({"at": [p.x, p.y, p.z], "size": [1, 2, 1], "colour": "#ff0000"})
	var shade: Dictionary[bool, int] = {}
	for batch: bool in [false, true]:
		var at := Node3D.new()
		add_child(at)
		PgData.build_into(at, {"boxes": boxes}, batch, true)
		shade[batch] = _shade_boxes(at)
		at.free()
	_check(shade[true] == shade[false] and shade[true] == 24, "the contact shade finds the same %d boxes on shared bodies (%d)" % [shade[false], shade[true]])

	var flat_bodies: Dictionary[bool, int] = {}
	var flat_solids: Dictionary[bool, Array] = {}
	for batch: bool in [false, true]:
		PgData.box_batch = batch
		var flat := (load("res://maps/pg_flatgrass.tscn") as PackedScene).instantiate() as Node3D
		add_child(flat)
		flat_bodies[batch] = _bodies(flat).size()
		flat_solids[batch] = _solid_sum(flat)
		flat.free()
	print("  pg_flatgrass: %d bodies -> %d" % [flat_bodies[false], flat_bodies[true]])
	_check(flat_bodies[true] < flat_bodies[false], "pg_flatgrass shares bodies (%d -> %d)" % [flat_bodies[false], flat_bodies[true]])
	_check(_same_solids(flat_solids[false], flat_solids[true]), "and the survey reads the same solids (%s, %s)" % [flat_solids[false], flat_solids[true]])

	var gen := PlaylotWorldGen.generate(7)
	var gen_bodies: Dictionary[bool, int] = {}
	var gen_solids: Dictionary[bool, Array] = {}
	for batch: bool in [false, true]:
		var at := Node3D.new()
		add_child(at)
		if gen.ok:
			PlaylotWorldGen.build(at, gen.value, batch)
		gen_bodies[batch] = _bodies(at).size()
		gen_solids[batch] = _solid_sum(at)
		at.free()
	print("  pg_generated seed 7: %d bodies -> %d" % [gen_bodies[false], gen_bodies[true]])
	_check(gen.ok and gen_bodies[true] < gen_bodies[false], "pg_generated shares bodies (%d -> %d)" % [gen_bodies[false], gen_bodies[true]])
	_check(_same_solids(gen_solids[false], gen_solids[true]), "and the survey reads the same solids (%s, %s)" % [gen_solids[false], gen_solids[true]])
	PgData.box_batch = keep
	await get_tree().process_frame
