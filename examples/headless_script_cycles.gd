extends GSGameCheckSuite

## No script under res://game depends on itself through preload, extends or a class_name. GDScript never
## frees the parser data of scripts in such a cycle, nor of anything they depend on. Break one by not
## naming the owner from the script it owns: type the back-reference as its engine class.
##
## [codeblock]
## godot --headless --path . res://examples/headless_script_cycles.tscn
## [/codeblock]

const CHECKS := 2
const SECTIONS := 1
## Left in on purpose: cutting it measured 0.00 MB.
const KNOWN: Array[String] = ["playlot_zee.gd", "playlot_zee_art.gd"]


func _ready() -> void:
	print("game-playlot: script cycles")
	var graph := _graph("res://game")
	_check(graph.size() > 100, "the scan found the game's scripts", str(graph.size()))
	var looped := PackedStringArray()
	for path: String in graph:
		if not KNOWN.has(path.trim_prefix("res://game/")) and _reaches(graph, path, path):
			looped.append(path.trim_prefix("res://game/"))
	_check(looped.is_empty(), "no game script is in a dependency cycle", ", ".join(looped))
	_report_sections(1, 1, SECTIONS, CHECKS)
	get_tree().quit(0 if _failed == 0 else 1)


## Script path to the script paths it names at parse time.
func _graph(root: String) -> Dictionary:
	var sources := {}
	var stack: Array[String] = [root]
	while not stack.is_empty():
		var dir: String = stack.pop_back()
		for sub in DirAccess.get_directories_at(dir):
			stack.append(dir.path_join(sub))
		for file in DirAccess.get_files_at(dir):
			if file.ends_with(".gd"):
				sources[dir.path_join(file)] = FileAccess.get_file_as_string(dir.path_join(file))

	var names := {}
	var declared := RegEx.create_from_string("(?m)^class_name\\s+(\\w+)")
	for path: String in sources:
		var found := declared.search(sources[path])
		if found != null:
			names[found.get_string(1)] = path

	# Comments and strings are dropped, except the paths preload and extends take.
	var noise := RegEx.create_from_string("((?:preload\\(|extends\\s+)\"[^\"\\n]*\")|\"(?:\\\\.|[^\"\\\\\\n])*\"|#[^\\n]*")
	var named := RegEx.create_from_string("(?:preload\\(|extends\\s+)\"([^\"]+\\.gd)\"")
	var word := RegEx.create_from_string("\\b[A-Z]\\w*\\b")
	var graph := {}
	for path: String in sources:
		var code := noise.sub(sources[path], "$1", true)
		var edges := {}
		for hit in named.search_all(code):
			var to := hit.get_string(1)
			if not to.begins_with("res://"):
				to = path.get_base_dir().path_join(to).simplify_path()
			# A script naming itself is no cycle: GDScript reuses the parser it is already running.
			if to != path:
				edges[to] = true
		for hit in word.search_all(code):
			var to: String = names.get(hit.get_string(), "")
			if not to.is_empty() and to != path:
				edges[to] = true
		graph[path] = edges.keys()
	return graph


func _reaches(graph: Dictionary, from: String, target: String) -> bool:
	var seen := {}
	var stack: Array = [from]
	while not stack.is_empty():
		for next: String in graph.get(stack.pop_back(), []):
			if next == target:
				return true
			if not seen.has(next):
				seen[next] = true
				stack.append(next)
	return false
