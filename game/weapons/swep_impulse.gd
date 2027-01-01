extends "playlot_weapon.gd"

## A shockwave. Left click shoves everything nearby away, right click pulls it in.
##
## Extends a PATH rather than a class, for the reason in `swep_launcher.gd`.
##
## [b]An impulse, not a velocity, and that is what makes it feel like it has weight.[/b]
## The solver divides an impulse by the mass, so a beach ball leaves at forty times a
## boulder's speed for the same push — free, and exactly what a shockwave should do.
## `GSGravGun.punt` makes the same choice for the same reason; `PlaylotWeapon.launch`
## deliberately makes the opposite one, because a launcher is aimed and a blast is not.
##
## [b]It walks the spawner's own list rather than casting a shape.[/b] The spawner
## already knows every prop in the world, so this is a loop over a dictionary instead
## of a physics query per click — and it means the blast touches exactly the set a
## physics gun could, which is the answer a player expects when they ask why a frozen
## tower did not move.

static var _shots: RefCounted = GSNativeHooks.make(&"GSSimPlaylotShots", "the shockwave moves nothing")


func _primary(_space: Variant, origin: Vector3, _aim: Vector3) -> GSResult:
	return _blast(origin, 1.0)


func _secondary(_space: Variant, origin: Vector3, _aim: Vector3) -> GSResult:
	# Inward, and weaker. A pull as strong as the push gathers the whole map into the
	# player's face and there is no way back out of it.
	return _blast(origin, -tune(&"pull_scale", 0.55))


# hot-script: rules runs when a weapon, its art or its effects are built, picked or used. Per-tick work here: WRITE IT IN RUST.
func _blast(origin: Vector3, sign_of: float) -> GSResult:
	if spawner == null:
		return GSResult.fail(GSError.CODE_STATE, "This weapon has no world.")

	var radius := tune(&"radius", 9.0)
	return GSResult.success(_shots.shockwave(spawner, origin, radius, tune(&"force", 900.0), sign_of))
