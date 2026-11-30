# Design notes moved out of the code

The longer reasoning that used to sit above code in the files below, kept here when the comment was cut to its summary. Each entry starts with the line that stayed in the code.

## `examples/headless_mountload.gd`

- A maps pack mounted at runtime (gs-cloud's mounter, client config) is listed by [method PlaylotWorldMaps.add_map_docs]. Mounted through gs-cloud's mounter with the config a client uses (replaced files allowed); its map loads through [GSMapLoader]: the data scene `maps/pg_data.tscn` is a PackedScene before and after the mount, from the game's own root.

## `game/client/playlot_client_prewarm.gd`

- Builds, under the loading cover, what the first spawn, shot and menu would build in play. On the web, WebGL compiles a shader, loads a scene and compiles a script on the frame that first needs it; building those under the cover and handing the gate what they draw moves that cost off the first frame of play.

## `game/playlot_zee_art.gd`

- Starts zee's weapon-view warm (`ZeeWeaponViewWarm.start_for`, zee API 8) under [param camera]. One zee weapon per slot (the first the menu lists; one slot's weapons share their materials): each view is built on a hidden spare under [param gate]'s cover, holding its `weapons` reason, and what it draws goes to the gate's `warm_up`, so its shaders compile there and not on the first draw.
