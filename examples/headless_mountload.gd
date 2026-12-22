extends GSGameCheckSuite

const PlaylotPaths := preload("../game/playlot_paths.gd")
const PlaylotWorldMaps := preload("../game/playlot_world_maps.gd")
const PlaylotPackMaps := preload("../game/playlot_pack_maps.gd")

## A maps pack mounted at runtime (gs-cloud's mounter, client config) is listed by [method PlaylotWorldMaps.add_map_docs]
## and its map loads through [GSMapLoader]; `maps/pg_data.tscn` stays a PackedScene across the mount.
## [codeblock] godot --headless --path . res://examples/headless_mountload.tscn [/codeblock]

const CHECKS := 13
const FIXTURE := "res://examples/fixtures/maps/pg_brushes.json"
const VERSION := "9.9.9"


## A cloud client that notes what it is asked for and has nothing.
class AskedCloud extends RefCounted:
	var asked: Array = []

	func ensure(id: StringName, version: String, groups: PackedStringArray, _url: String) -> GSResult:
		asked.append([String(id), version, groups])
		return GSResult.fail(GSError.CODE_IO, "nothing here")


func _ready() -> void:
	GSLog.set_level(GSLog.Level.OFF)
	_run.call_deferred()


func _run() -> void:
	print("game-playlot: a maps pack mounted at runtime")
	var data := PlaylotPaths.rebase("res://maps/pg_data.tscn")
	_check(load(data) is PackedScene, "the data scene loads before the mount", data)

	var cfg := GSCloudConfig.new()
	cfg.cache_dir = "user://headless_mountload_cloud"
	cfg.allow_replace_files = true
	var store := GSCloudStore.new(cfg)
	_check((await store.open()).ok, "the store opens")

	var bytes := FileAccess.get_file_as_bytes(FIXTURE)
	var sha := _sha256(bytes)
	var made := GSCloudManifest.from_dict({
		"content_id": "gamemann/playlot-maps-mountload", "version": VERSION, "mount_root": "dot_cloud",
		"files": [{"path": "maps/pgc_mountload.json", "sha256": sha, "size": bytes.size()}],
	})
	_check(made.ok and store.put_bytes(bytes, sha).ok, "the pack's manifest and object are ready")
	var mounted: GSResult = await GSCloudMounter.new(cfg).mount(made.value, store)
	_check(mounted.ok, "the pack mounts", "" if mounted.ok else mounted.error.message)

	_check(load(data) is PackedScene, "the data scene still loads after the mount", data)
	var catalogue := GSMapCatalogue.new()
	var added := PlaylotWorldMaps.add_map_docs(catalogue, str(mounted.value) + "/maps")
	_check(added == 1 and catalogue.maps.size() == 1, "its document is listed", str(added))
	var loaded: GSResult = await GSMapLoader.new().load_map(catalogue.maps[0])
	_check(loaded.ok and loaded.value is PackedScene, "its map loads as a PackedScene",
			"" if loaded.ok else loaded.error.message)

	await _test_maps_fetched_when_played(cfg, store, bytes)

	_wipe(cfg.cache_dir)
	_report(CHECKS)


## A pack whose map files are in download groups joins with its list alone: the maps are offered, and one's files are asked for by
## its own group when it is loaded.
func _test_maps_fetched_when_played(cfg: GSCloudConfig, store: GSCloudStore, doc: PackedByteArray) -> void:
	const ID := "gamemann/playlot-maps-grouped"
	var provides := JSON.stringify({"entries": [
		{"kind": "map", "name": "Here", "map_kind": "sandbox", "scene": "maps/pgc_here.json"},
		{"kind": "map", "name": "Later", "map_kind": "sandbox", "scene": "maps/pgc_later.json"},
		{"kind": "prop", "name": "Not a map", "scene": "maps/pgc_prop.json"},
	]}).to_utf8_buffer()
	var listing := JSON.stringify({"pgc_later": {"author": "Someone", "tier": 3, "source_map": "gm_later.bsp"}}).to_utf8_buffer()
	var files: Array[Dictionary] = []
	var stored := true
	for file: Array in [["provides.json", provides], ["listing.json", listing], ["maps/pgc_here.json", doc]]:
		var bytes: PackedByteArray = file[1]
		files.append({"path": file[0], "sha256": _sha256(bytes), "size": bytes.size()})
		stored = store.put_bytes(bytes, _sha256(bytes)).ok and stored
	var made := GSCloudManifest.from_dict({"content_id": ID, "version": VERSION, "mount_root": "gs_cloud", "files": files})
	var mounted: GSResult = await GSCloudMounter.new(cfg).mount(made.value, store)
	_check(stored and mounted.ok, "a pack mounts with its list and one document", "" if mounted.ok else mounted.error.message)
	var prefix := str(mounted.value)
	var catalogue := GSMapCatalogue.new()
	var _docs := PlaylotWorldMaps.add_map_docs(catalogue, prefix + "/maps")
	var before := catalogue.maps.duplicate()
	var added := PlaylotPackMaps.add_undelivered(catalogue, ID + "@" + VERSION)
	_check(added == 1 and before.size() == 1 and catalogue.maps.size() == 2 and catalogue.maps[0] == before[0],
			"only the map whose document did not come is added", str(added))
	var later := catalogue.get_map(&"pgc_later")
	_check(later != null and String(later.content_id) == ID and later.effective_content_version() == VERSION
			and later.content_groups == PackedStringArray(["pgc_later"]), "it is fetched by its own group")
	_check(later != null and later.author == "Someone" and later.tier == 3 and str(later.meta.get("source_map", "")).contains("gm_later")
			and str(later.meta.get("doc", "")) == prefix + "/maps/pgc_later.json", "the pack's listing fills its row", str(later.meta if later != null else {}))
	_check(PlaylotPackMaps.add_undelivered(catalogue, ID + "@" + VERSION) == 0, "a second look adds nothing")
	var cloud := AskedCloud.new()
	GSRegistry.register(GSMapLoader.CLOUD_SERVICE, cloud)
	var refused: GSResult = await GSMapLoader.new().load_map(later)
	GSRegistry.unregister(GSMapLoader.CLOUD_SERVICE)
	_check(not refused.ok and cloud.asked == [[ID, VERSION, PackedStringArray(["pgc_later"])]],
			"playing it asks for its own group, and it does not load without it", str(cloud.asked))


func _sha256(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish().hex_encode()


func _wipe(dir: String) -> void:
	for file in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(file))
	for sub in DirAccess.get_directories_at(dir):
		_wipe(dir.path_join(sub))
	DirAccess.remove_absolute(dir)
