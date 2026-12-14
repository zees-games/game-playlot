extends GSGameCheckSuite

const PlaylotClient := preload("../game/playlot_client.gd")
const PlaylotConfig := preload("../game/playlot_config.gd")
const PlaylotZee := preload("../game/playlot_zee.gd")

## The weapons pack (gamemann/zee-gs-weapons) is default-installed and uninstallable, and a native build does not bundle it.
##
## Two clients in one run, with the pack and without ([member GSCloudPackSwitch.force_off], the switch the Workshop toggle and
## --no-weapons-pack set). With it: zee is found, no notice. Without it: the player spawns and walks about with the toys only, the HUD
## says there are no weapons, zee draws nothing and no script errors. The same switch is read from the device file. The native
## build's export filter is checked to leave the weapon models out and the game's own props in.
##
## [codeblock]
## ./game.sh test headless_no_weapons_pack
## [/codeblock]

const CHECKS := 16
const SECTIONS := 4

var _client: PlaylotClient = null


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-playlot: weapons pack optional")
	var entered := 0
	var finished := 0

	entered += 1
	_declared()
	finished += 1

	entered += 1
	await _boot(true)
	_with_pack()
	_client.queue_free()
	await get_tree().process_frame
	finished += 1

	entered += 1
	await _boot(false)
	await _without_pack()
	_client.queue_free()
	await get_tree().process_frame
	finished += 1

	entered += 1
	_native_filter()
	finished += 1

	GSCloudPackSwitch.reset()
	PlaylotZee.reset()
	_report_sections(entered, finished, SECTIONS, CHECKS)


## The pack is a recommended suggested entry, and the game's own requirements do not name it.
func _declared() -> void:
	var yml := FileAccess.get_file_as_string("res://game.yml")
	_check(yml.contains("weapons=gamemann/zee-gs-weapons!"), "game.yml suggests the weapons pack as recommended (`!`)")
	var floors := FileAccess.get_file_as_string("res://" + GSAddonApi.FLOOR_FILE)
	_check(floors.contains("gs_cloud"), "the floor names the gs_cloud that has GSCloudPackSwitch")
	GSCloudPackSwitch.reset()
	PlaylotZee.reset()
	_check(PlaylotZee.pack_on(), "the switch is on by default")


func _boot(with_pack: bool) -> void:
	GSCloudPackSwitch.reset()
	PlaylotZee.reset()
	if not with_pack:
		GSCloudPackSwitch.force_off[PlaylotZee.WEAPONS_ID] = true
	_client = PlaylotClient.new()
	_client.name = "Client"
	_client.fetch_content = false
	var config := PlaylotConfig.new()
	config.records_directory = ""
	config.record_replays = false
	_client.config = config
	add_child(_client)
	for _i in range(600):
		await get_tree().process_frame
		if _client.gate != null and _client.gate.is_open() and _client.player != null:
			break


func _with_pack() -> void:
	_check(_client.player != null, "with the pack the client is up with a player")
	_check(PlaylotZee.available() and PlaylotZee.missing_notice() == "", "zee is in use and there is nothing to say")
	_check(_pack_line(_client) == "", "the HUD shows no pack notice")


func _without_pack() -> void:
	_check(_client.player != null, "without the pack the client still spawns a player")
	_check(not PlaylotZee.available() and PlaylotZee.defs().is_empty(), "zee is off and brings no weapons")
	_check(_client.zee_view == null, "no first-person gun is drawn")
	_check(_pack_line(_client).begins_with("No weapons installed"), "the HUD says there are no weapons installed", _pack_line(_client))
	if _client.player == null:
		return
	var forward: StringName = _client.player.sampler.actions["forward"]
	for _i in range(60):
		await get_tree().physics_frame
	var from := _client.player.global_position
	Input.action_press(forward)
	for _i in range(30):
		await get_tree().physics_frame
	Input.action_release(forward)
	var walked := _client.player.global_position.distance_to(from)
	_check(walked > 0.1, "the player walks about", "%.3f m" % walked)
	_check(not _built_in_tools().is_empty(), "the game's own tools are still there")


static func _built_in_tools() -> Array:
	var weapons := preload("../game/playlot_weapons.gd")
	return weapons.built_in()


func _pack_line(client: PlaylotClient) -> String:
	var line := client.hud.get_node_or_null("PackNotice") as Label
	return line.text if line != null else "<no line>"


## The native build leaves the weapon models out of the pck and keeps what the game draws itself.
func _native_filter() -> void:
	var cfg := FileAccess.get_file_as_string("res://export_presets.example.cfg")
	var filters: Array[String] = []
	for line in cfg.split("\n"):
		if line.begins_with("exclude_filter="):
			filters.append(line)
	_check(filters.size() == 2, "both presets carry an exclude_filter", str(filters.size()))
	for f in filters:
		_check(f.contains("addons/fc_weapons/assets/models/*") and f.contains("assets/low-poly-guns/*"),
			"it leaves the weapon models and zee's art out")
	_check(not cfg.contains("assets/props/*") and not cfg.contains("grenade_sounds/*"),
		"and keeps the props and the grenade sounds")
