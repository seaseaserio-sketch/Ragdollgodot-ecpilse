class_name Dummy
extends Node3D
## A standing crash-test dummy built from the same model and ragdoll as the
## player. It idles until something fast hits it (a ball, a crate, you
## sprinting into it, an explosion), then falls apart.
## Place Dummy nodes in main.tscn (Dummies group node) or drop them with V.

@export var facing_yaw_degrees: float = 0.0
@export var start_ragdolled: bool = false
@export var tint: Color = Color(1.0, 0.55, 0.1)
## Drops the dummy onto the map's ground when the game starts.
@export var snap_to_ground: bool = true

var start_velocity: Vector3 = Vector3.ZERO
var visual: Node3D
var skeleton: Skeleton3D
var animator: GaitAnimator
var ragdoll: RagdollRig
var area: Area3D
var active: bool = false


func _ready() -> void:
	add_to_group("dummies")
	if snap_to_ground:
		# Wait until the map colliders exist, then stand on whatever is below.
		await get_tree().physics_frame
		await get_tree().physics_frame
		_snap()
	_build()


func _snap() -> void:
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(
			global_position + Vector3.UP * 3.0, global_position + Vector3.DOWN * 8.0, 1)
	var hit: Dictionary = space.intersect_ray(query)
	if not hit.is_empty():
		var p: Vector3 = hit["position"]
		global_position = p


func _build() -> void:
	visual = Node3D.new()
	visual.name = "Visual"
	visual.rotation.y = deg_to_rad(facing_yaw_degrees)
	add_child(visual)

	var packed := load(Player.MODEL_PATH) as PackedScene
	if packed == null:
		push_error("Dummy: cannot load " + Player.MODEL_PATH)
		return
	var model := packed.instantiate() as Node3D
	model.rotation.y = Player.MODEL_YAW
	visual.add_child(model)

	var skeletons: Array[Node] = model.find_children("*", "Skeleton3D", true, false)
	if skeletons.is_empty():
		return
	skeleton = skeletons[0] as Skeleton3D

	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	mat.roughness = 0.55
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		mi.custom_aabb = AABB(Vector3(-600, -600, -600), Vector3(1200, 1200, 1200))
		mi.material_override = mat

	animator = GaitAnimator.new()
	animator.setup(skeleton, visual)
	animator.time = randf() * 10.0

	ragdoll = RagdollRig.new()
	ragdoll.name = "RagdollRig"
	ragdoll.top_level = true
	add_child(ragdoll)
	ragdoll.setup(skeleton, visual)

	# Trigger volume: reacts to the player, props and other ragdolls.
	area = Area3D.new()
	area.collision_layer = 0
	area.collision_mask = Player.LAYER_PLAYER | Player.LAYER_PROPS | Player.LAYER_RAGDOLL
	var shape := CapsuleShape3D.new()
	shape.radius = 0.38
	shape.height = 1.9
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position = Vector3(0.0, 0.95, 0.0)
	area.add_child(cs)
	add_child(area)
	area.body_entered.connect(_on_body_entered)

	if start_ragdolled:
		_activate.call_deferred(start_velocity)


func _process(delta: float) -> void:
	if skeleton == null or ragdoll == null:
		return
	if active:
		global_position = ragdoll.get_core_position()
		ragdoll.sync_skeleton()
	else:
		animator.update(delta, 0.0, true, 0.0)


func _on_body_entered(body: Node3D) -> void:
	if active:
		return
	var v: Vector3 = Vector3.ZERO
	if body is RigidBody3D:
		var rb := body as RigidBody3D
		if rb.mass >= 1.0:
			v = rb.linear_velocity
	elif body is CharacterBody3D:
		v = (body as CharacterBody3D).velocity
	if v.length() >= 3.5:
		knock_down(v * 0.8)


## Safe to call from physics callbacks.
func knock_down(vel: Vector3) -> void:
	_activate.call_deferred(vel)


func _activate(vel: Vector3) -> void:
	if active or ragdoll == null or not ragdoll.is_built:
		return
	ragdoll.activate(vel)
	active = true
	area.set_deferred("monitoring", false)


func blast(origin: Vector3, radius: float, strength: float) -> void:
	if ragdoll == null:
		return
	if active:
		ragdoll.blast(origin, radius, strength)
		return
	var d: Vector3 = (global_position + Vector3(0.0, 0.9, 0.0)) - origin
	var dist: float = d.length()
	if dist < radius:
		var falloff: float = 1.0 - dist / radius
		var dir: Vector3 = (d.normalized() + Vector3.UP * 0.35).normalized()
		knock_down(dir * strength * falloff * 0.08)
