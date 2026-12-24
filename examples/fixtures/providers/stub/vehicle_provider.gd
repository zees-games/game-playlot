extends RefCounted
## A stand-in for a vehicle addon, for the suite: what gs-vehicle's GSVehicleProviders finds.


static func catalogue_path() -> String:
	return "res://examples/fixtures/providers/stub/vehicles.json"


static func credits() -> Array:
	return []
