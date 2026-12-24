extends RefCounted
## The maps of a delivered map pack whose files come one map at a time (playlot-maps' `groups.json`): a join brings the pack's
## list and its small documents, a converted map's document and world arrive when that map is loaded. Static, both ends.

const PlaylotPaths := preload("playlot_paths.gd")
const PlaylotMapSources := preload("client/playlot_map_sources.gd")
const DATA_MAP_SCENE := "res://maps/pg_data.tscn"
const CHANNEL := "playlot.maps"
## The pack's own list of maps, and what a list row shows that only the document says otherwise (`{id: {author, tier, source_map}}`).
const PROVIDES := "provides.json"
const LISTING := "listing.json"
## What the group with a map's raw art is called after the map's own.
const ART_SUFFIX := "-art"


## Where the pack [param key] (`id@version`) keeps its map documents once it is mounted.
static func maps_dir(key: String) -> String:
	var parts := GSGameDescriptor.split_key(key)
	return GSGameContent.mounted_root(GSCloudClient.mount_prefix_for(StringName(parts[0]), parts[1])).path_join("maps")  # perf-lint: allow all once per map pack or map load


## Lists in [param catalogue] every map of the mounted pack [param key] (`id@version`) whose document is not there yet, each
## fetched by [GSMapLoader] (its content id and its own group) when it is loaded. An id the catalogue has is kept, so call it
## after the documents were read. A pack with no groups has every document and adds nothing here. Returns how many.
static func add_undelivered(catalogue: GSMapCatalogue, key: String) -> int:
	var parts := GSGameDescriptor.split_key(key)
	var prefix := maps_dir(key).get_base_dir()
	var entries: Variant = _read(prefix.path_join(PROVIDES)).get("entries")  # perf-lint: allow all once per map pack or map load
	if catalogue == null or not (entries is Array):
		return 0
	var listing := _read(prefix.path_join(LISTING))
	var added := 0
	for entry: Variant in entries:
		if not (entry is Dictionary) or str((entry as Dictionary).get("kind", "")) != "map":  # perf-lint: allow all once per map pack or map load
			continue
		var scene := str((entry as Dictionary).get("scene", ""))  # perf-lint: allow all once per map pack or map load
		var id := scene.get_file().get_basename()
		if not scene.ends_with(".json") or catalogue.get_map(StringName(id)) != null or FileAccess.file_exists(prefix.path_join(scene)):  # perf-lint: allow all once per map pack or map load
			continue
		var row: Variant = listing.get(id)
		var map := _listed(id, entry, row if row is Dictionary else {})
		map.content_id = StringName(parts[0])  # perf-lint: allow all once per map pack or map load
		map.content_version = parts[1]
		map.content_groups = PackedStringArray([id])  # perf-lint: allow all once per map pack or map load
		map.meta["doc"] = prefix.path_join(scene)
		var _marked := GSMapSuggested.mark(map)
		if map.validate().ok and catalogue.add(map).ok:
			added += 1
		else:
			GSLog.warn(CHANNEL, "a pack's map was left out", {"map": id, "pack": key})  # perf-lint: allow all once per map pack or map load
	if added > 0:
		GSLog.info(CHANNEL, "a map pack's maps are fetched when played", {"pack": key, "maps": added})  # perf-lint: allow all once per map pack or map load
	return added


static func _listed(id: String, entry: Dictionary, row: Dictionary) -> GSMapDef:  # perf-lint: allow all once per map pack or map load
	var map := GSMapDef.new()
	map.id = StringName(id)  # perf-lint: allow all once per map pack or map load
	map.display_name = str(entry.get("name", id))  # perf-lint: allow all once per map pack or map load
	map.kind = StringName(str(entry.get("map_kind", GSMapDef.KIND_SANDBOX)))  # perf-lint: allow all once per map pack or map load
	map.tier = int(row.get("tier", 1))
	map.author = str(row.get("author", ""))  # perf-lint: allow all once per map pack or map load
	map.scene_path = PlaylotPaths.rebase(DATA_MAP_SCENE)
	var source := str(row.get("source_map", ""))  # perf-lint: allow all once per map pack or map load
	if source != "":
		map.meta["source_map"] = PlaylotMapSources.name_of(source)
	return map


## Fetches the raw library art of map [param id] from the pack its files at [param prefix] came from, when the store slices that
## carry the same art for the GPU are not mounted ([param licence]'s `store_pack`: not published, or no room for them; the raw files are a quarter of their size). Does
## nothing for a map with its slices, one that names none, or a pack that is not a cloud mount (a checkout has the store beside it).
static func ensure_art(licence: Dictionary, cloud: Object, prefix: String, id: String) -> void:  # perf-lint: allow all once per map pack or map load
	if cloud == null or not cloud.has_method(&"ensure_groups_at") or GSMapStore.pack_of(licence).is_empty():  # perf-lint: allow all once per map pack or map load
		return
	if not GSMapStore.mount_dir(licence, cloud).is_empty():
		return
	var got: GSResult = await cloud.call(&"ensure_groups_at", prefix, PackedStringArray([id, id + ART_SUFFIX]))  # perf-lint: allow all once per map pack or map load
	if not got.ok:
		GSLog.warn(CHANNEL, "a map's own art could not be fetched either; plain materials are drawn", {"map": id, "why": got.error.message})  # perf-lint: allow all once per map pack or map load


static func _read(path: String) -> Dictionary:  # perf-lint: allow all once per map pack or map load
	if not FileAccess.file_exists(path):
		return {}  # perf-lint: allow all once per map pack or map load
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}
