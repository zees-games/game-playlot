extends GSGameMapRoam

## Playlot's map roam (gs-game docs/map-roam.md): this file only builds one map document the way the game does (boxes, then its world pack when it has one)
## and names its spawn. tools/map_roam.sh drives it.

const PlaylotPresentation := preload("../game/playlot_presentation.gd")


func _scratch() -> Variant:
	return PlaylotPresentation.use_scratch_settings("map_roam")


func _default_maps() -> PackedStringArray:
	return PackedStringArray(["pgc_town", "pgc_fork"])


func _load_map(id: String, holder: Node3D) -> Dictionary:
	var doc := "res://maps/custom/%s.json" % id
	if not FileAccess.file_exists(doc):
		return {}
	var map: Node3D = (load("res://maps/pg_data.tscn") as PackedScene).instantiate()
	map.set(&"draw_world", false)  # configure_doc would start the world build without waiting for it
	holder.add_child(map)
	var res: GSResult = map.call(&"configure_doc", doc)
	if not res.ok:
		return {}
	map.set(&"draw_world", true)
	map.set(&"world_slice_ms", 0)
	var drawn: GSResult = await map.call(&"load_world")
	if not drawn.ok:
		printerr("map_roam: %s drawn as boxes: %s" % [id, str(drawn.error)])
	var spawns: Array[Vector3] = [map.call(&"spawn_for", 0)]
	return {"scene": map, "body": map, "spawns": spawns, "nav_source": null}


## A converted world's textures are read at run time and have no resource path, so the default test would flag every one of them.
func _is_stand_in(_tex: Texture2D) -> bool:
	return false
