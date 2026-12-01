extends GSGameCheckSuite

const PlaylotBoxBatch := preload("../game/playlot_box_batch.gd")
const PgData := preload("../maps/pg_data.gd")

## A box map is drawn as one mesh per material per cell, not one per box, and nothing a player collides with or breaks changes. This is the draw budget for the web renderer.
## Liquid and foliage volumes fold into one mesh per look per 64 m cell (`cl_liquid_merge 1`), one per box with it off,
## counted on a synthetic set and on pgc_balkans (pgc_bigisland and pgc_valley are printed too).
## Run: godot --headless --path . res://examples/headless_box_batch.tscn

const CHECKS := 17
const SECTIONS := 2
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
	PgData.build_into(root, {"boxes": boxes})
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
	_report_sections(2, 2, SECTIONS, CHECKS)


## Visible meshes and liquid records of a document built with the volume merge [param merge], after the box batch.
func _build_counts(doc: Dictionary, merge: bool) -> Dictionary:
	var keep := PgData.liquid_merge
	PgData.liquid_merge = merge
	var root := Node3D.new()
	add_child(root)
	var liquids := PgData.build_into(root, doc)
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
