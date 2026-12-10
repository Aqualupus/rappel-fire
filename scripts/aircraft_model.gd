class_name AircraftModel
extends RefCounted
## Loads the aircraft meshes built in Blender (tools/blender/build_*.py ->
## assets/aircraft/*.glb) and finds the parts the game animates.
## Blender suffixes repeated object names (MainRotor.001 -> MainRotor_001 after
## import), so parts are looked up by prefix.

const MEDIUM_HELI := "res://assets/aircraft/medium_heli.glb"
const LIGHT_HELI := "res://assets/aircraft/light_heli.glb"
const BOMBER := "res://assets/aircraft/bomber.glb"


static func attach(parent: Node3D, path: String) -> Node3D:
	var scene := load(path) as PackedScene
	var root := scene.instantiate() as Node3D
	root.name = "Model"
	parent.add_child(root)
	return root


static func part(root: Node, prefix: String) -> Node3D:
	var n := root.find_child(prefix, true, false)
	if n == null:
		n = root.find_child(prefix + "*", true, false)
	return n as Node3D
