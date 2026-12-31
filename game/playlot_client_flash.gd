extends "playlot_client_multi.gd"

## The flashlight's presentation, split out of the client: the light on the eye and the others' beams (gs-flashlight); the server owns on/off. No `class_name`; the fx half extends this.

## The light on the eye and the others' beams.
var flash: GSFlashlight = null
var flash_crowd: GSFlashlightCrowd = null
var _flash_msec := -100000
var _eye_light: RefCounted = GSNativeHooks.make(&"GSSimEyeLight", "the own flashlight stays off")
var _eye_beams: RefCounted = GSNativeHooks.make(&"GSSimEyeBeams", "nobody's flashlight beam is drawn")


## The sound manager the flashlight clicks play through, or null before audio is up.
func _flash_audio_ref() -> GSNodeRef:
	if presentation == null or presentation.audio == null or not presentation.audio.is_inside_tree():
		return null
	return GSNodeRef.of_path(presentation.audio.get_path())


func _make_flashlights() -> void:
	var cfg := playlot.flashlight_conf()

	if flash == null or not is_instance_valid(flash):
		flash = GSFlashlight.new()
		flash.name = "Flashlight"
		flash.config = cfg
		flash.handle_input = false
		flash.authoritative = false
		flash.audio = _flash_audio_ref()
		flash.switch_requested.connect(_on_flash_switch)
		camera.add_child(flash)

	if flash_crowd == null:
		flash_crowd = GSFlashlightCrowd.new()
		flash_crowd.name = "Flashlights"
		flash_crowd.config = cfg
		flash_crowd.audio = _flash_audio_ref()
		add_child(flash_crowd)


## The flashlight key: shown at once, asked of the server.
func _toggle_flashlight() -> void:
	if flash != null and player != null and not player.downed:
		var _asked := flash.toggle()


## Our own switch: asked of the server (or done here, offline).
func _on_flash_switch(_want: bool) -> void:
	_flash_msec = Time.get_ticks_msec()
	if bridge != null:
		bridge.ask_flashlight()
	elif playlot != null and player != null:
		var _switched := playlot.toggle_flashlight(player_id)
