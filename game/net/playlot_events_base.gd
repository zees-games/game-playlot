extends RefCounted

## The wire format for everything that is not a snapshot or an input.
##
## Encoders and decoders in pairs, exact inverses; the headless net suite round-trips each.
##
## A prop is announced (catalogue id, net id), not spawned by a factory: props are named by path
## in the catalogue so a gs-cloud pack can deliver them.

enum Kind {
	## Tick rate, who you are, the map, the server tick.
	HELLO,
	## A player joined, or changed: name, net id, style.
	JOIN,
	LEAVE,
	## The map changed. Clients load it from their own build.
	MAP,
	## A prop or an entity now exists: net id, catalogue id, owner.
	PROP,
	## It is gone. Net id and why.
	PROP_GONE,
	## A player's held prop changed — what the physics gun has, for the beam.
	HELD,
	## What a player is carrying, so the client draws the right viewmodel.
	WEAPON,
	## Reserved: a run timer's run state, before the timer became optional. Never sent now
	## (`game/hooks/pg_timer` speaks through ADDON); kept so no later kind is renumbered.
	TIMER,
	## Reserved, as TIMER: a finish. Never sent now.
	FINISH,
	## Text for everyone, or for one player: a refusal, a budget, a vote result.
	NOTICE,
	## A player got into or out of a vehicle.
	SEAT,
	## One chat line, already routed, sanitised and addressed by [GSChatRouter].
	CHAT,
	## A player's health, armour or death. See [PlaylotArena].
	COMBAT,
	## The match clock: warmup, a round starting, a score.
	MATCH,
	## Something somebody earned: an achievement or a personal best.
	PROGRESS,
	## The map vote: a sound cue to play, or a second of the countdown before a ballot.
	## Last, because a kind is its index on the wire.
	VOTE,
	## The map's time left, from the vote's clock: sent when it changes rather than
	## counted, so an extend reaches the HUD. Last, for the same reason.
	CLOCK,
	## The player's OWN inventory: an answer to one op they sent, or the whole bag. Only
	## ever to the owner's peer — see [PlaylotInventoryNet]. Last, for the same reason.
	INVENTORY,
	## A grenade or a rocket: launched (everything a client needs to fly its own copy), or
	## gone off (where, and how big). One kind with a sub-kind, [enum ProjectileTell].
	PROJECTILE,
	## The builds this player has saved, for the Q menu's Builds tab: a name, a size and
	## whether it is one welded piece (a custom prop). Sent only to the player who asked.
	## Last, because a kind is its index on the wire; an older client refuses it as unknown.
	BUILDS,
	## The prop this player's tool gun has selected to edit, and its properties as the edit
	## mode's settings, so the Q menu shows what the prop IS. Net id 0 is "nothing selected".
	## Sent only to the player whose gun it is. Last, for the same reason.
	SELECTION,
	## A breakable map box broke (glass): its index in the map document. To everybody, and
	## every one broken so far to a joiner. Last, for the same reason as the others.
	PANE,
	## Your hit landed: on what, how much, where, and whether it killed or was a head. Only
	## ever to the shooter's peer, for the hit marker and the damage numbers, which are drawn
	## from this and never from the local prediction. Last, for the same reason.
	HIT,
	## The map's toys' net ids in toy order, and which map they are for (both ends build the
	## toys in the same order from the map). After MAP, and to a joiner after HELLO. Last, for
	## the same reason.
	TOYS,
	## A message from an addon's hook to its own client half: the addon's folder name and
	## a dictionary as JSON. To everybody. Last, for the same reason.
	ADDON,
	## Zee gun dropped, settled, or taken or expired; a joiner gets every gun lying about.
	WEAPON_DROP,
	WEAPON_SETTLED,
	WEAPON_GONE,
	## A prop broke: where and what it was made of, to everybody, for the splinters.
	SHATTER,
	## The server's move_speed, jump_height and move_gravity changed. After SHATTER, last. A joiner has them in HELLO.
	MOVEMENT,
}

## What a [constant Kind.PROJECTILE] event says.
## BLIND goes to the one player a flash caught: how long.
enum ProjectileTell { LAUNCH, DETONATE, BLIND }
const PROJECTILE_SUB_BITS := 2
## A detonation's utility kind: 0 none, 1 smoke, 2 fire.
const DETONATE_FX_BITS := 2

enum Ask {
	## I have loaded and can receive. Tell me everything.
	READY,
	## Spawn this prop from the catalogue, in front of me.
	SPAWN_PROP,
	## Give me this weapon.
	GIVE_WEAPON,
	## Select this tool — physics gun, gravity gun, remover.
	SELECT_TOOL,
	## Remove the last thing I spawned.
	UNDO,
	## Remove everything I spawned.
	CLEAR_MINE,
	## Put me back at the start of the course.
	RESTART,
	## Save a checkpoint (0), teleport to it (1), clear them (2). A run timer's practice
	## checkpoints; ignored by a server without one.
	CHECKPOINT,
	## Rock the vote.
	RTV,
	## Put me on this style (index into the server's ordered table).
	STYLE,
	## Get me into whatever I am standing next to, or out of what I am in. One ask for both, because the
	## player pressed one key: a client guessing which would ask to enter the car it is already in.
	USE_VEHICLE,
	## I typed a line. The server decides what channel it lands on and who hears it.
	SAY,
	## Rock the vote, nominate, or cast one. The body is a token a [GSVoteSource] resolves.
	VOTE,
	## Here is what I want to spawn with.
	LOADOUT,
	## Something about my inventory: an op I have already predicted, a request for the
	## whole bag, or a purchase into it. One kind with a sub-kind, because this enum is
	## [constant PlaylotRequest.KIND_BITS] wide and three would have filled it.
	INVENTORY,
	## Load this prop into the toy in my hand: what the launcher throws.
	##
	## The sixteenth kind, the last four bits hold: later ones go in as a sub-kind, as [constant INVENTORY] does.
	ARM_PROP,
}

## Every decoder returns an `ok` alongside its fields, and every caller checks it.
##
## A reader past its end returns plausible zeros, so a skipped check gets a believable value
## after an overrun and a truncated packet decodes as a valid message about nothing.
const NAME_BYTES := 64
const ID_BYTES := 64
const TEXT_BYTES := 256

## Where a prop may be, in metres. Generous: a punted barrel leaves any sane map.
const WORLD_EXTENT := 8192.0
const POS_BITS := 26


static func kind_name(kind: int) -> String:
	var names := Kind.keys()
	return String(names[kind]) if kind >= 0 and kind < names.size() else "?"


static func ask_name(ask: int) -> String:
	var names := Ask.keys()
	return String(names[ask]) if ask >= 0 and ask < names.size() else "?"


# --- Asks ------------------------------------------------------------------


# The Ask enum is four bits and full, so tool gun settings, the NPC weapon choice and weapon spawns ride on
# ARM_PROP as sub-kinds after its id. A body with nothing after the id is the original ARM_PROP.

const ARM_PROP_SUB := 0
## The tool gun: id is the mode, payload its settings as JSON.
const ARM_TOOL := 1
## What my NPCs carry: id is the weapon, or `none`, or empty for the catalogue's choice.
const ARM_NPC_WEAPON := 2
## Put this weapon on the ground in front of me: id is the weapon.
const ARM_SPAWN_WEAPON := 3
## Send me my saved builds (a [constant Kind.BUILDS] back). id is empty.
const ARM_BUILDS := 4
## Put my saved build down in front of me: id is its name.
const ARM_LOAD_BUILD := 5
## Start an addon's menu entry: id is `addon/item`, payload the point the player looks at as
## three numbers in JSON, `[x, y, z]`, or empty.
const ARM_ADDON_ITEM := 6
## Throw the gun in my hands.
const ARM_DROP_WEAPON := 7
## Switch my flashlight.
const ARM_FLASHLIGHT := 8
## The multi-tool's mode: id is the mode (`PlaylotMultitool.MODES`). The server refuses an unknown one.
const ARM_MULTI_MODE := 9
## The multi-tool's arm is raised (R held, the selector open): payload `1` or `0`.
const ARM_MULTI_RAISE := 10
## The multi-tool's spawn mode puts this down: id is the item, payload its kind (`prop`, `weapon`,
## `addon` or `build`, `PlaylotMultitool.PICK_KINDS`). The server checks both and refuses out loud.
const ARM_MULTI_SPAWN := 11

## The most a tool's settings may take on the wire. A tool has a handful of numbers.
const TOOL_SETTINGS_BYTES := 512


# --- CHAT ------------------------------------------------------------------

const CHAT_BYTES := 200
const CHAT_CHANNEL_BYTES := 24
const CHAT_KEY_BYTES := 48
const CHAT_KIND_BITS := 4


## Whether every [enum GSChatMessage.Kind] fits in [constant CHAT_KIND_BITS]. gs-chat owns
## that enum, so it can grow under this game; headless_net reads this.
static func chat_kinds_fit() -> bool:
	return GSChatMessage.KIND_NAMES.size() <= (1 << CHAT_KIND_BITS)


# --- COMBAT ----------------------------------------------------------------

## Health and armour are 0..255 here, which is a shooter's whole range.
const HEALTH_BITS := 8


# --- MATCH -----------------------------------------------------------------

const MATCH_STATE_BITS := 4
const MATCH_LABEL_BYTES := 48


# --- PROGRESS --------------------------------------------------------------

const PROGRESS_ID_BYTES := 40
const PROGRESS_TEXT_BYTES := 96


# --- VOTES AND LOADOUTS ----------------------------------------------------

const VOTE_TOKEN_BYTES := 48
const LOADOUT_SLOT_BYTES := 32
const LOADOUT_MAX_SLOTS := 8
const LOADOUT_COUNT_BITS := 4


## Bytes a vote cue id may occupy. An id, never a path.
const CUE_BYTES := 32
