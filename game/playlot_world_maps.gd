extends "playlot_setup_props.gd"
## The map catalogue: the maps this build ships, the solo host's mounted packs and the documents a map folder holds.
## Split out of playlot_world.gd; static, so the server browser reads it without a game.

## The client shell's solo host, which mounts map packs for a game played with no server.
const SOLO_SERVICE := &"gs_solo"
## A converted map's Garry's Mod name (`meta.source_map`), its alias for `pg_map` and for a dropped .bsp.
const PlaylotMapSources := preload("client/playlot_map_sources.gd")
const PlaylotPackMaps := preload("playlot_pack_maps.gd")

## Whether [method add_map_docs] reads a folder's documents on the worker pool (cvar `map_docs_threaded`, set from
## [member PlaylotConfig.map_docs_threaded] before the catalogue is built). With the converted maps linked the serial read
## was about 3 s of the client's first frame. Off reads them one by one on the calling thread, as before.
static var docs_threaded: bool = true


## The maps this build ships; a server with delivered maps loads a JSON catalogue. An instance method that forwards, and a static
## one beside it because the server browser needs the list without a game: a copy written into the menu went stale four times.
func _map_catalogue() -> GSMapCatalogue:
	docs_threaded = config == null or config.map_docs_threaded
	return map_catalogue()


static func map_catalogue() -> GSMapCatalogue:
	var catalogue := GSMapCatalogue.new()

	var table := [
		# The base: a big flat plate of grass, and the default everywhere.
		[&"pg_flatgrass", "Flatgrass", GSMapDef.KIND_SANDBOX, 1],
		# The one map in this family that is not written down. A sandbox's content is
		# what the players build in it, so "somewhere new" is worth more here than
		# "somewhere good".
		[&"pg_generated", "Playlot: Generated", GSMapDef.KIND_SANDBOX, 1],
	]

	for row in table:
		var map := GSMapDef.new()
		map.id = row[0]
		map.display_name = row[1]
		map.kind = row[2]
		map.tier = row[3]
		map.scene_path = PlaylotPaths.rebase("res://maps/%s.tscn") % String(row[0])
		map.author = "playlot"
		catalogue.add(map)

	# Custom maps from playlot-maps, where a checkout links them in (gs-bootstrap's
	# `maps/custom`). A delivered server and client add the same documents from the mounted
	# pack instead, with [method add_map_directory].
	var _linked := add_map_docs(catalogue, PlaylotPaths.rebase(CUSTOM_MAPS_DIR), true)
	# Internal-use-only originals (`*_orig` ids) unzipped into the user folder, never shipped; a built-in or linked id wins.
	var _unzipped := add_map_docs(catalogue, USER_MAPS_DIR)

	return catalogue


## The `<pack>/<subdir>` directories of the map packs the client shell mounted for solo play (its `client/solo.json`, or the one
## map pack of a "Play map" link), from the host it publishes as `gs_solo`. Looked up by name and duck-typed: a delivered game
## may not name a host's class. Empty everywhere else (a server, a networked client, a run from the repository, a suite).
static func solo_map_dirs(subdir: String) -> PackedStringArray:
	var host: Object = GSRegistry.get_service(SOLO_SERVICE)
	if host == null or not host.has_method(&"map_dirs"):
		return PackedStringArray()
	return host.call(&"map_dirs", subdir)


## The map the client shell was asked to start solo on (`--solo-map`, a hotspot "Play map" link), or empty with no host, an
## older shell without `start_map`, or none asked. The first map is [member PlaylotConfig.initial_map] unless this names one
## the catalogue has.
static func solo_start_map() -> StringName:
	var host: Object = GSRegistry.get_service(SOLO_SERVICE)
	if host == null or not (&"start_map" in host):
		return &""
	return StringName(str(host.get(&"start_map")))


## Adds every map document (`*.json`) in [param dir] to [param catalogue], each built by [constant DATA_MAP_SCENE] with its path in
## `meta.doc` and the Source map it was converted from, if any, in `meta.source_map`. An unreadable document is left out with a WARN; an existing id is kept, so a delivered map never replaces a
## built-in one. [param suggested] marks each added map a suggestion ([GSMapSuggested]: the maps pack's own, which the "Show suggested maps" setting hides). Returns how many were added.
static func add_map_docs(catalogue: GSMapCatalogue, dir: String, suggested: bool = false) -> int:
	if not DirAccess.dir_exists_absolute(dir):
		return 0
	var added := 0
	var files := DirAccess.get_files_at(dir)
	files.sort()
	var paths := PackedStringArray()
	for file in files:
		if file.ends_with(".json"):
			paths.append(dir.path_join(file))
	if docs_threaded and paths.size() > 1 and not OS.has_feature("web"):
		return _add_listings(catalogue, paths, _load_listings(paths), suggested)
	for path in paths:
		var made := doc_map(path)
		if made == null or catalogue.get_map(made.id) != null:
			continue
		if suggested:
			var _marked := GSMapSuggested.mark(made)
		catalogue.add(made)
		added += 1
	return added


## The listings of [param paths] ([method _load_doc_listing]), in order, read on the worker pool. What the readers share is
## built here first (the data map script, the materials table, the attribution pattern), so the workers only read it.
static func _load_listings(paths: PackedStringArray) -> Array[Dictionary]:
	var script := _data_map_script()
	var _warm_known := PlaylotMaterials.is_known("concrete")
	var _warm_volume := PlaylotMaterials.is_volume("concrete")
	var _warm_source := PlaylotMapSources.source_of({"attribution": ""})
	var listings: Array[Dictionary] = []
	listings.resize(paths.size())
	var lock := Mutex.new()
	var task := WorkerThreadPool.add_group_task(func(i: int) -> void:
		var listing := _load_doc_listing(script, paths[i])
		lock.lock()
		listings[i] = listing
		lock.unlock()
	, paths.size(), -1, true, "playlot map docs")
	WorkerThreadPool.wait_for_group_task_completion(task)
	return listings


## Adds the maps of [param listings] (one per path of [param paths], in order) the way the serial read in
## [method add_map_docs] does: a refused document WARNs here, on the calling thread, and an existing id is kept.
static func _add_listings(catalogue: GSMapCatalogue, paths: PackedStringArray, listings: Array[Dictionary], suggested: bool = false) -> int:
	var added := 0
	for i in paths.size():
		var made := _load_listed_map(paths[i], listings[i])
		if made == null or catalogue.get_map(made.id) != null:
			continue
		if suggested:
			var _marked := GSMapSuggested.mark(made)
		catalogue.add(made)
		added += 1
	return added


## The map built by [constant DATA_MAP_SCENE] from the document at [param path] (its path in `meta.doc`, the Source map it was
## converted from in `meta.source_map`), or null with a WARN when the document cannot be read.
static func doc_map(path: String) -> GSMapDef:
	return _load_listed_map(path, _load_doc_listing(_data_map_script(), path))


## What the catalogue keeps of the document at [param path], read by [param script]'s `read_doc`: `id`, `name`, `kind`,
## `tier`, `author`, `source` (the Source map), or only `why` when it cannot be read. Small, so a folder of large documents
## read at once is not all held; safe on a worker thread once [method _load_listings] has built what it shares.
static func _load_doc_listing(script: GDScript, path: String) -> Dictionary:  # perf-lint: allow untyped_array JSON listing, once per map doc at load
	var read: GSResult = script.read_doc(path)
	if not read.ok:
		return {"why": read.error.message}
	var doc: Dictionary = read.value  # perf-lint: allow untyped_array parsed JSON document
	var id := str(doc["id"])
	return {
		"id": id,
		"name": str(doc.get("name", id)),
		"kind": str(doc.get("map_kind", GSMapDef.KIND_SANDBOX)),
		"tier": int(doc.get("tier", 1)),
		"author": str(doc.get("author", "")),
		"source": PlaylotMapSources.source_of(doc),
	}


## The map of [param listing] ([method _load_doc_listing]) for the document at [param path], or null with a WARN.
static func _load_listed_map(path: String, listing: Dictionary) -> GSMapDef:  # perf-lint: allow untyped_array JSON listing, once per map doc at load
	if listing.has("why"):
		GSLog.warn(CHANNEL, "a map document was left out", {"path": path, "why": listing["why"]})
		return null
	var map := GSMapDef.new()
	map.id = StringName(str(listing["id"]))
	map.display_name = str(listing["name"])
	map.kind = StringName(str(listing["kind"]))
	map.tier = int(listing["tier"])
	map.author = str(listing["author"])
	map.scene_path = PlaylotPaths.rebase(DATA_MAP_SCENE)
	map.meta["doc"] = path
	var source := str(listing["source"])
	if source != "":
		map.meta["source_map"] = source
	return map


## Turns the maps a followed content pack lists (gs-map's [method GSMapCatalogue.follow_content]) into maps this game can build. A playlot-maps entry's `scene` is its document, `maps/<id>.json`, which is no PackedScene, so the loader would refuse it ("A map's scene path must point at a PackedScene"), and a switch on the web, where the pack mounts after the first map, would fail.
## Each such def keeps its content id, version and entry key (so ensure finds the pack mounted, and an unfollow still drops it) and is built by [constant DATA_MAP_SCENE] from the document. On the web its download group is the map's own, so the first switch fetches that map's world files and nothing else. Returns how many were shaped.
static func shape_content_maps(catalogue: GSMapCatalogue, web: bool = OS.has_feature("web")) -> int:
	if catalogue == null:
		return 0
	var shaped := 0
	for map in catalogue.maps:
		if map.entry_key == "" or not map.scene_path.ends_with(".json"):
			continue
		var path := map.scene_path
		var made := doc_map(path) if FileAccess.file_exists(path) else null
		map.scene_path = PlaylotPaths.rebase(DATA_MAP_SCENE)
		map.meta["doc"] = path
		var _marked := GSMapSuggested.mark(map)
		if made != null:
			if made.meta.has("source_map"):
				map.meta["source_map"] = made.meta["source_map"]
			if map.author == "":
				map.author = made.author
		if web and map.content_groups.is_empty():
			map.content_groups = PackedStringArray([String(map.id)])
		shaped += 1
	return shaped


## Placeholders for the maps the solo host lists as downloadable but has not mounted ([code]available_maps()[/code] on the `gs_solo` host: `{id, name, map_kind, pack, key}` rows from the map pack's manifest), so the list shows every map whether or not the player chose to download them all.
## Each is marked `meta.download` (and `meta.pack`), is out of the rotation, and is fetched by [method PlaylotWorld.change_map] when picked. An id the catalogue has is skipped. Empty with no host or an older shell. Returns how many were added.
static func add_solo_available(catalogue: GSMapCatalogue) -> int:
	var host: Object = GSRegistry.get_service(SOLO_SERVICE)
	if catalogue == null or host == null or not host.has_method(&"available_maps"):
		return 0
	var added := 0
	for row: Variant in host.call(&"available_maps"):
		if not (row is Dictionary):
			continue
		var id := StringName(str((row as Dictionary).get("id", "")))
		if id == &"" or catalogue.get_map(id) != null:
			continue
		var map := GSMapDef.new()
		map.id = id
		map.display_name = str(row.get("name", String(id)))
		var kind := str(row.get("map_kind", ""))
		map.kind = StringName(kind) if kind != "" else GSMapDef.KIND_SANDBOX
		map.scene_path = PlaylotPaths.rebase(DATA_MAP_SCENE)
		map.author = "playlot"
		map.in_rotation = false
		map.meta["download"] = true
		map.meta["pack"] = str(row.get("pack", ""))
		var _marked := GSMapSuggested.mark(map)
		if not map.validate().ok or not catalogue.add(map).ok:
			continue
		added += 1
	if added > 0:
		ensure_data_scene()
	return added


## Replaces each placeholder of [method add_solo_available] whose pack [param index] says is mounted with the pack's own document,
## found at the entry's `scene` resolved onto the prefix the pack really mounted at. The host's `map_dirs` can miss a fetched pack:
## the shell records `res://gs_cloud/<id>/<version>`, but a pack published before the rename mounts under its manifest's
## `mount_root` (`res://dot_cloud/...`), and that switch failed with "the map was not in it". Returns how many were replaced.
static func adopt_indexed_downloads(catalogue: GSMapCatalogue, index: GSContentIndex) -> int:
	if catalogue == null or index == null:
		return 0
	var adopted := 0
	for entry in index.entries(&"map", GSContentIndex.SESSION_SOLO):
		# The entry's String id goes straight to the catalogue (an interned lookup); the only StringName kept is the made map's own.
		if not needs_download(catalogue.get_map(entry.id)):
			continue
		var path := entry.path("scene")
		if not path.ends_with(".json") or not FileAccess.file_exists(path):
			continue
		var made := doc_map(path)
		if made == null or made.id != entry.id:
			continue
		var _gone := catalogue.remove(made.id)
		var _marked := GSMapSuggested.mark(made)
		if catalogue.add(made).ok:
			adopted += 1
	return adopted + _load_from_pack_prefixes(catalogue, index)


## The fallback of [method adopt_indexed_downloads] for a pack whose entry names no usable `scene` (or none at all): each solo pack's
## mount prefix is asked for `maps/<id>.json` of every placeholder still waiting, and the document is taken when its own id agrees.
static func _load_from_pack_prefixes(catalogue: GSMapCatalogue, index: GSContentIndex) -> int:
	var waiting: Array[GSMapDef] = []
	for map in catalogue.maps:
		if needs_download(map):
			waiting.append(map)
	if waiting.is_empty():
		return 0
	var adopted := 0
	for pack in index.packs(GSContentIndex.SESSION_SOLO):
		var prefix := str(pack.get("prefix", ""))
		if prefix == "":
			continue
		for map in waiting:
			if not needs_download(catalogue.get_map(map.id)):
				continue
			var path := prefix.path_join("maps").path_join(String(map.id) + ".json")
			if not FileAccess.file_exists(path):
				continue
			var made := doc_map(path)
			if made == null or made.id != map.id:
				continue
			var _gone := catalogue.remove(made.id)
			var _marked := GSMapSuggested.mark(made)
			if catalogue.add(made).ok:
				adopted += 1
	return adopted


## Whether a solo picker lists [param map]: every enabled map, the ones [method add_solo_available] listed but the player has not
## downloaded yet included. [method GSMapCatalogue.available] is the rotation's list and leaves those out (they are not in the
## rotation until picked), so a picker built on it showed only the built-in maps and none of the playlot-maps pack.
## [param show_suggested] false (the "Show suggested maps" setting off) leaves out the maps [GSMapSuggested] marks: the maps pack's.
static func is_listed(map: GSMapDef, show_suggested: bool = true) -> bool:
	return map != null and map.enabled and map.available_for_players(0) and GSMapSuggested.is_listed(map, show_suggested)


## True for a map listed by [method add_solo_available] that is not downloaded yet.
static func needs_download(map: GSMapDef) -> bool:
	return map != null and bool(map.meta.get("download", false))


## Makes sure [constant DATA_MAP_SCENE] loads as a PackedScene where the map loader will ask for it. A delivered build has been seen to
## answer `exists` and then load nothing (the loader's "must point at a PackedScene"), with no reason given, so a failure is logged
## here with what the engine knows, and the scene is built in memory from the script and answered for that path instead.
static func ensure_data_scene() -> bool:
	var scene_path := PlaylotPaths.rebase(DATA_MAP_SCENE)
	if ResourceLoader.load(scene_path, "PackedScene", ResourceLoader.CACHE_MODE_REUSE) is PackedScene:
		return true
	var script := _data_map_script()
	GSLog.error(CHANNEL, "the data map scene did not load; building it in memory", {
		"scene": scene_path,
		"exists": ResourceLoader.exists(scene_path),
		"file": FileAccess.file_exists(scene_path),
		"script": script != null,
		"can_instantiate": script != null and script.can_instantiate(),
	})
	if script == null or not script.can_instantiate():
		return false
	var root := Node3D.new()
	root.name = "PgData"
	root.set_script(script)
	var packed := PackedScene.new()
	var packed_ok := packed.pack(root) == OK
	root.free()
	if not packed_ok:
		return false
	packed.take_over_path(scene_path)
	return true


## `maps/pg_data.gd`, loaded when first wanted rather than preloaded: it extends the map
## base, which preloads the player, and this file is preloaded by both.
static func _data_map_script() -> GDScript:
	return load(PlaylotPaths.rebase("res://maps/pg_data.gd")) as GDScript


## Marks the catalogue's maps in or out of rotation; [code]playlot.gd[/code] reads maps.yml for it.
func apply_rotation() -> void:
	pass


## Adds the map documents in [param dir] to this game's live catalogue, and puts them in
## the rotation. For a delivered maps pack see [method add_map_pack]. [param suggested]: see [method add_map_docs].
func add_map_directory(dir: String, suggested: bool = false) -> int:
	if maps == null or maps.catalogue == null:
		return 0
	var added := add_map_docs(maps.catalogue, dir, suggested)
	if added > 0:
		_rebuild_rotation()
		GSLog.info(CHANNEL, "custom maps added", {"dir": dir, "maps": added})  # perf-lint: allow alloc once per map folder at load
	return added


## [method add_map_directory] for the delivered map pack [param key] (`id@version`): the documents that came with it, and the maps
## whose files come when they are loaded ([PlaylotPackMaps]).
func add_map_pack(key: String) -> int:
	if maps == null or maps.catalogue == null:
		return 0
	var added := add_map_directory(PlaylotPackMaps.maps_dir(key), true)
	var later := PlaylotPackMaps.add_undelivered(maps.catalogue, key)
	if later > 0:
		_rebuild_rotation()
	return added + later


## A new rotation over the live catalogue. It has forgotten the file's order and its in/out marks, so those are read again.
func _rebuild_rotation() -> void:
	maps.rotation = GSMapRotation.of(maps.catalogue)
	maps.rotation.cooldown = 1
	apply_rotation()
