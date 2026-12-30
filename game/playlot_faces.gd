extends RefCounted
## Every player drawn for a frame, by gs-sim's GSSimPlaylotFaces: facing, motion, the hold, the pose, and the beacons.

const NATIVE := &"GSSimPlaylotFaces"

static var _native: RefCounted = null


## Poses [param players] (id to PlaylotPlayer) as they are now. Returns how many bodies are shown. A player whose class
## overrides `face_body` is posed by it, unless [param stock]: the stock method itself is asking.
static func present(players: Dictionary[Variant, Variant], stock := false) -> int:
	if not _ready_for():
		return 0
	var posed: Array[Variant] = _native.present(players, stock)
	GSHumanoidFigureBatch.animate_all(posed[1], posed[2], posed[3])
	return posed[0]


## Advances every beacon. Returns where a ripple started. [param eyes] is the player whose eyes the camera is behind, or
## null; [param stock] as for [method present], for `present_beacon`.
static func beacons(players: Dictionary[Variant, Variant], eyes: Node, delta: float, stock := false) -> PackedVector3Array:
	if not _ready_for():
		return PackedVector3Array()
	return _native.beacons(players, eyes, delta, stock)


static func _ready_for() -> bool:
	if _native == null:
		_native = GSNativeHooks.make(NATIVE, "players are not drawn")
	return _native != null
