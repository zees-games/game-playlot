extends RefCounted
## Every player drawn for a frame, by gs-sim's GSSimPlaylotFaces: facing, motion, the hold, the pose, and the beacons.

const NATIVE := &"GSSimPlaylotFaces"

static var _native: RefCounted = GSNativeHooks.make(NATIVE, "players are not drawn")


## Poses [param players] (id to PlaylotPlayer) as they are now. Returns how many bodies are shown. A player whose class
## overrides `face_body` is posed by it, unless [param stock]: the stock method itself is asking.
# native-twin: GSSimPlaylotFaces.present
static func present(players: Dictionary[Variant, Variant], stock := false) -> int:
	if _native == null:
		return 0
	var posed: Array[Variant] = _native.present(players, stock)
	GSHumanoidFigureBatch.animate_all(posed[1], posed[2], posed[3])
	return posed[0]


## Advances every beacon. Returns where a ripple started. [param eyes] is the player whose eyes the camera is behind, or
## null; [param stock] as for [method present], for `present_beacon`.
# native-twin: GSSimPlaylotFaces.beacons
static func beacons(players: Dictionary[Variant, Variant], eyes: Node, delta: float, stock := false) -> PackedVector3Array:
	if _native == null:
		return PackedVector3Array()
	return _native.beacons(players, eyes, delta, stock)
