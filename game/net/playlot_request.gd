extends GSNetMessage

const PlaylotEvents := preload("playlot_events.gd")

## Anything a client asks the authority for. Reliable, rare, to the server only.
##
## Small on purpose: every one of these costs the server work — a spawn is a rigid body
## and a budget check — and the manager rate-limits them per peer. A client sending
## thousands is broken or hostile, and in a sandbox the difference does not matter.

const NAME := &"pg.request"
## Room for 32 asks. It was 4 bits with [enum PlaylotEvents.Ask] at 16 of 16, so the
## next ask added would have gone out as READY: the writer masks a value to its field without
## a word (game-zombie-zone sent HURT and AMMO as HELLO and MAP that way). headless_net
## checks every ask fits ([method fits]).
const KIND_BITS := 5
const MAX_BODY := 2048

var _kind_limit: int = PlaylotEvents.Ask.size()
var kind: int = 0
var body: PackedByteArray = PackedByteArray()


## [b]Built with [code]new(kind, body)[/code], and this file does not preload itself.[/b]
## It used to, for a typed [code]static func of() -> PlaylotRequest[/code] factory. A script that
## [code]extends GSNetMessage[/code] and preloads ITSELF, first loaded from a module a
## running [GSServer] loads at runtime — which is how every deployed server loads this
## game — leaks the whole script graph at exit on Godot 4.7.2. Measured in
## mg-buses-from-hell (8ed866c) with a two-line reproduction. The registry decodes with a
## bare [code]new()[/code], which is why both arguments default.
func _init(p_kind: int = 0, p_body: PackedByteArray = PackedByteArray()) -> void:
	kind = p_kind
	body = p_body


@warning_ignore("native_method_override")
func _type_name() -> StringName:
	return NAME

## Whether every [enum PlaylotEvents.Ask] fits in [constant KIND_BITS]. What a check reads: the writer
## masks a value to its field, so a kind past it goes out as a smaller one and nothing errors.
static func fits() -> bool:
	return int(PlaylotEvents.Ask.values().max()) < (1 << KIND_BITS)

func _to_string() -> String:
	return "PlaylotRequest(%s, %d bytes)" % [PlaylotEvents.ask_name(kind), body.size()]
