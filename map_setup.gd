class_name MapSetup
extends Node3D
## Attach to the instanced map (GB27.glb) in main.tscn.
##
## The map is a plain .glb, so at game start this script makes it playable:
##  - hides leftovers of the original Unity export (face parts, extra LODs)
##  - adds collision to every visible mesh
##  - gives trees a simple trunk collider instead of a collider for the leaves
##  - turns the meshes under the "Dynamic" node into RigidBody3D props
## You can edit the map in the editor (Editable Children): move, delete or hide nodes
## and the collision follows. Add "-nocol" to a node name to skip its collision.

@export var generate_collision: bool = true
@export var hide_prefixes: PackedStringArray = PackedStringArray(
		["EyeLid", "Glint", "LeftBrow", "Mouth", "Muzzle", "GoreUI"])
@export var tree_prefix: String = "ntr_"
@export var tree_trunk_radius: float = 0.5
@export var tree_trunk_height: float = 6.0
@export var dynamic_node_name: String = "Dynamic"
@export var prop_mass: float = 5.0


func _ready() -> void:
	_setup.call_deferred()


func _setup() -> void:
	var meshes: Array[Node] = find_children("*", "MeshInstance3D", true, false)
	var dynamic_meshes: Array[MeshInstance3D] = []
	for n in meshes:
		var mi := n as MeshInstance3D
		var nm: String = String(mi.name)
		if _starts_with_any(nm, hide_prefixes) or _is_extra_lod(mi):
			mi.visible = false
			continue
		var parent := mi.get_parent()
		if parent != null and String(parent.name) == dynamic_node_name:
			dynamic_meshes.append(mi)
			continue
		if nm.ends_with("-nocol") or not generate_collision or mi.mesh == null:
			continue
		if nm.begins_with(tree_prefix):
			_add_trunk(mi)
		else:
			mi.create_trimesh_collision()
	for mi in dynamic_meshes:
		_make_dynamic(mi)


func _starts_with_any(text: String, prefixes: PackedStringArray) -> bool:
	for p in prefixes:
		if text.begins_with(p):
			return true
	return false


## True for LOD1/LOD2 meshes that have a LOD0 sibling (the Unity export keeps all LODs visible).
func _is_extra_lod(mi: MeshInstance3D) -> bool:
	var nm: String = String(mi.name)
	var idx: int = nm.find("_LOD")
	if idx < 0:
		return false
	if nm.substr(idx + 4).begins_with("0"):
		return false
	var base: String = nm.substr(0, idx) + "_LOD0"
	var parent := mi.get_parent()
	if parent == null:
		return false
	for sib in parent.get_children():
		if sib != mi and String(sib.name).begins_with(base):
			return true
	return false


func _add_trunk(mi: MeshInstance3D) -> void:
	var body := StaticBody3D.new()
	body.name = String(mi.name) + "_trunk"
	var shape := CylinderShape3D.new()
	shape.radius = tree_trunk_radius
	shape.height = tree_trunk_height
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	add_child(body)
	body.global_position = mi.global_position + Vector3.UP * (tree_trunk_height * 0.5)


func _make_dynamic(mi: MeshInstance3D) -> void:
	var xf: Transform3D = mi.global_transform
	var aabb: AABB = mi.get_aabb()
	var sc: Vector3 = xf.basis.get_scale()
	var rb := RigidBody3D.new()
	rb.name = String(mi.name) + "_body"
	rb.mass = prop_mass
	rb.collision_layer = 4
	rb.collision_mask = 1 | 2 | 4 | 8
	rb.add_to_group("props")
	mi.get_parent().add_child(rb)
	rb.global_transform = Transform3D(xf.basis.orthonormalized(), xf.origin)
	mi.reparent(rb, true)
	var cs := CollisionShape3D.new()
	if String(mi.name).begins_with("Sphere"):
		var sph := SphereShape3D.new()
		sph.radius = aabb.size.x * 0.5 * absf(sc.x)
		cs.shape = sph
	else:
		var box := BoxShape3D.new()
		box.size = aabb.size * sc.abs()
		cs.shape = box
	cs.position = aabb.get_center() * sc
	rb.add_child(cs)
