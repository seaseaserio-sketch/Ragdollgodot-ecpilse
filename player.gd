class_name Player
extends CharacterBody3D
## Third-person character: CharacterBody3D movement, orbit camera on a
## SpringArm3D, procedural animation while alive and a physics ragdoll when
## knocked down. Everything is built from code, no scene setup needed.

enum State { ALIVE, RAGDOLL, RECOVERING }

const MODEL_PATH := "res://assets/als_ragdoll.glb"
## The .glb faces +X. Rotating it +90 degrees about Y makes it face -Z (Godot's forward).
## If your character walks sideways or backwards, change this value.
const MODEL_YAW := PI / 2.0
const LAYER_WORLD := 1
const LAYER_PLAYER := 2
const LAYER_PROPS := 4
const LAYER_RAGDOLL := 8

@export_group("Movement")
@export var run_speed: float = 5.2
@export var sprint_speed: float = 8.5
@export var acceleration: float = 17.0
@export var air_acceleration: float = 4.5
@export var jump_velocity: float = 5.8
@export var gravity_scale: float = 1.8
@export var turn_speed: float = 10.0

@export_group("Ragdoll")
@export var hard_landing_speed: float = 11.0 ## Landing faster than this knocks you down.
@export var recover_time: float = 0.7
@export var push_force: float = 260.0 ## Steering force while ragdolled.
@export var launch_speed: float = 14.0
@export var auto_get_up: bool = false

@export_group("Camera")
@export var mouse_sensitivity: float = 0.0025
@export var stick_sensitivity: float = 2.8
@export var camera_distance: float = 3.4
@export var camera_shoulder: float = 0.35
@export var shake_strength: float = 1.0 ## 0 disables camera shake.

var state: State = State.ALIVE
var visual: Node3D
var model: Node3D
var skeleton: Skeleton3D
var animator: GaitAnimator
var ragdoll: RagdollRig
var camera_rig: Node3D
var spring_arm: SpringArm3D
var camera: Camera3D

var cam_yaw: float = 0.0
var cam_pitch: float = -0.25
var gravity: float = 9.8
var coyote: float = 0.0
var jump_buffer: float = 0.0
var recover_t: float = 0.0
var recover_pos: PackedVector3Array = PackedVector3Array()
var recover_rot: Array[Quaternion] = []
var still_time: float = 0.0
var spawn_point: Vector3 = Vector3.ZERO
var shake: float = 0.0
var prev_yaw: float = 0.0
var turn_rate: float = 0.0
var hit_area: Area3D


func _ready() -> void:
	gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	spawn_point = global_position
	collision_layer = LAYER_PLAYER
	collision_mask = LAYER_WORLD | LAYER_PROPS
	floor_snap_length = 0.35
	floor_max_angle = deg_to_rad(50.0)
	_build_collision()
	_build_model()
	_build_camera()
	_build_hit_area()


func _build_collision() -> void:
	var shape := CapsuleShape3D.new()
	shape.radius = 0.3
	shape.height = 1.8
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position = Vector3(0.0, 0.9, 0.0)
	add_child(cs)


## Detects fast props (crates, the wrecking ball...) slamming into the living character.
func _build_hit_area() -> void:
	hit_area = Area3D.new()
	hit_area.collision_layer = 0
	hit_area.collision_mask = LAYER_PROPS
	var shape := CapsuleShape3D.new()
	shape.radius = 0.38
	shape.height = 1.9
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position = Vector3(0.0, 0.95, 0.0)
	hit_area.add_child(cs)
	add_child(hit_area)
	hit_area.body_entered.connect(_on_hit_area_body_entered)


func _on_hit_area_body_entered(body: Node3D) -> void:
	if state != State.ALIVE:
		return
	var rb := body as RigidBody3D
	if rb != null and rb.mass >= 3.0 and rb.linear_velocity.length() > 5.5:
		knock_down(rb.linear_velocity * 0.7)


func _build_model() -> void:
	visual = Node3D.new()
	visual.name = "Visual"
	add_child(visual)

	var packed := load(MODEL_PATH) as PackedScene
	if packed == null:
		push_error("Player: cannot load " + MODEL_PATH)
		return
	model = packed.instantiate() as Node3D
	model.rotation.y = MODEL_YAW
	visual.add_child(model)

	var skeletons: Array[Node] = model.find_children("*", "Skeleton3D", true, false)
	if skeletons.is_empty():
		push_error("Player: no Skeleton3D found in the model")
		return
	skeleton = skeletons[0] as Skeleton3D

	# Skinned meshes are culled using their bind-pose AABB; make it generous so the
	# flailing ragdoll never pops out of view.
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		mi.custom_aabb = AABB(Vector3(-600, -600, -600), Vector3(1200, 1200, 1200))

	animator = GaitAnimator.new()
	animator.setup(skeleton, visual)

	ragdoll = RagdollRig.new()
	ragdoll.name = "RagdollRig"
	ragdoll.top_level = true
	add_child(ragdoll)
	ragdoll.setup(skeleton, visual)


func _build_camera() -> void:
	camera_rig = Node3D.new()
	camera_rig.name = "CameraRig"
	camera_rig.top_level = true
	add_child(camera_rig)
	camera_rig.global_position = global_position + Vector3(0.0, 1.45, 0.0)

	spring_arm = SpringArm3D.new()
	spring_arm.spring_length = camera_distance
	spring_arm.margin = 0.25
	spring_arm.collision_mask = LAYER_WORLD
	spring_arm.add_excluded_object(get_rid())
	camera_rig.add_child(spring_arm)

	camera = Camera3D.new()
	camera.fov = 72.0
	camera.near = 0.05
	camera.h_offset = camera_shoulder
	spring_arm.add_child(camera)
	camera.make_current()


# --------------------------------------------------------------------------- #
# Input
# --------------------------------------------------------------------------- #

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			var mm := event as InputEventMouseMotion
			cam_yaw -= mm.relative.x * mouse_sensitivity
			cam_pitch = clampf(cam_pitch - mm.relative.y * mouse_sensitivity, -1.25, 0.9)
	elif event.is_action_pressed("jump"):
		jump_buffer = 0.12
	elif event.is_action_pressed("toggle_ragdoll"):
		_toggle_ragdoll()
	elif event.is_action_pressed("launch"):
		var dir: Vector3 = -camera.global_transform.basis.z
		_enter_ragdoll(dir * launch_speed + Vector3.UP * 6.0)
	elif event.is_action_pressed("shoot"):
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			_throw_ball()


# --------------------------------------------------------------------------- #
# Physics
# --------------------------------------------------------------------------- #

func _physics_process(delta: float) -> void:
	match state:
		State.ALIVE:
			_alive_physics(delta)
		State.RAGDOLL:
			_ragdoll_physics(delta)
		State.RECOVERING:
			velocity = Vector3.ZERO
	if global_position.y < -30.0:
		respawn()


func _alive_physics(delta: float) -> void:
	var input: Vector2 = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var wish: Vector3 = Basis(Vector3.UP, cam_yaw) * Vector3(input.x, 0.0, input.y)
	var speed_cap: float = sprint_speed if Input.is_action_pressed("sprint") else run_speed
	var target: Vector3 = wish * speed_cap * minf(input.length(), 1.0)
	var accel: float = acceleration if is_on_floor() else air_acceleration
	var horizontal: Vector3 = Vector3(velocity.x, 0.0, velocity.z).move_toward(target, accel * delta)
	velocity.x = horizontal.x
	velocity.z = horizontal.z

	if is_on_floor():
		coyote = 0.12
	else:
		coyote = maxf(coyote - delta, 0.0)
		velocity.y -= gravity * gravity_scale * delta
	jump_buffer = maxf(jump_buffer - delta, 0.0)
	if jump_buffer > 0.0 and coyote > 0.0:
		velocity.y = jump_velocity
		jump_buffer = 0.0
		coyote = 0.0

	var was_on_floor: bool = is_on_floor()
	var v_before: Vector3 = velocity
	move_and_slide()
	_push_props()

	if not was_on_floor and is_on_floor():
		var impact: float = -v_before.y
		if impact > hard_landing_speed:
			_enter_ragdoll(Vector3(v_before.x, v_before.y * 0.35, v_before.z))
			return
		elif impact > 3.0:
			animator.land(impact)
			add_shake(clampf(impact / 14.0, 0.0, 0.6))

	if wish.length() > 0.1:
		var target_yaw: float = atan2(-wish.x, -wish.z)
		visual.rotation.y = lerp_angle(visual.rotation.y, target_yaw, 1.0 - exp(-turn_speed * delta))


func _push_props() -> void:
	for i in get_slide_collision_count():
		var c: KinematicCollision3D = get_slide_collision(i)
		var rb := c.get_collider() as RigidBody3D
		if rb != null:
			var spd: float = Vector2(velocity.x, velocity.z).length()
			rb.apply_central_impulse(-c.get_normal() * maxf(spd, 1.0) * 1.2)


func _ragdoll_physics(delta: float) -> void:
	var input: Vector2 = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	if input != Vector2.ZERO:
		var push_dir: Vector3 = Basis(Vector3.UP, cam_yaw) * Vector3(input.x, 0.0, input.y)
		ragdoll.push(push_dir * push_force)
	if ragdoll.get_core_velocity().length() < 0.35:
		still_time += delta
	else:
		still_time = 0.0
	if auto_get_up and still_time > 2.5:
		_exit_ragdoll()


# --------------------------------------------------------------------------- #
# Per-frame visuals
# --------------------------------------------------------------------------- #

func _process(delta: float) -> void:
	_update_camera(delta)
	if skeleton == null or ragdoll == null:
		return
	match state:
		State.ALIVE:
			var planar: float = Vector2(velocity.x, velocity.z).length()
			var yaw_now: float = visual.rotation.y
			turn_rate = angle_difference(prev_yaw, yaw_now) / maxf(delta, 0.0001)
			prev_yaw = yaw_now
			var look_yaw: float = wrapf(cam_yaw - yaw_now, -PI, PI)
			animator.update(delta, planar, is_on_floor(), velocity.y, turn_rate, look_yaw, cam_pitch)
		State.RAGDOLL:
			# Move the body first so the skeleton transform is up to date, then pose.
			global_position = ragdoll.get_core_position()
			ragdoll.sync_skeleton()
		State.RECOVERING:
			animator.update(delta, 0.0, true, 0.0)
			recover_t += delta
			var w: float = clampf(recover_t / recover_time, 0.0, 1.0)
			var e: float = w * w * (3.0 - 2.0 * w)
			for i in recover_pos.size():
				var p: Vector3 = recover_pos[i].lerp(skeleton.get_bone_pose_position(i), e)
				var q: Quaternion = recover_rot[i].slerp(skeleton.get_bone_pose_rotation(i), e)
				skeleton.set_bone_pose_position(i, p)
				skeleton.set_bone_pose_rotation(i, q)
			if w >= 1.0:
				state = State.ALIVE


func _update_camera(delta: float) -> void:
	var look: Vector2 = Input.get_vector("look_left", "look_right", "look_up", "look_down")
	cam_yaw -= look.x * stick_sensitivity * delta
	cam_pitch = clampf(cam_pitch - look.y * stick_sensitivity * delta, -1.25, 0.9)
	var offset := Vector3(0.0, 1.45, 0.0)
	if state == State.RAGDOLL:
		offset = Vector3(0.0, 0.6, 0.0)
	var target: Vector3 = global_position + offset
	camera_rig.global_position = camera_rig.global_position.lerp(target, 1.0 - exp(-14.0 * delta))
	shake = move_toward(shake, 0.0, delta * 2.2)
	var noise := Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), randf_range(-1.0, 1.0))
	camera_rig.rotation = Vector3(cam_pitch, cam_yaw, 0.0) + noise * shake * shake * 0.05 * shake_strength


# --------------------------------------------------------------------------- #
# Ragdoll state changes
# --------------------------------------------------------------------------- #

func add_shake(amount: float) -> void:
	shake = clampf(maxf(shake, amount), 0.0, 1.0)


## Safe to call from physics callbacks (defers the actual change).
func knock_down(impulse_velocity: Vector3) -> void:
	_enter_ragdoll.call_deferred(impulse_velocity)


func _toggle_ragdoll() -> void:
	if state == State.RAGDOLL:
		_exit_ragdoll()
	else:
		_enter_ragdoll(velocity)


func _enter_ragdoll(vel: Vector3) -> void:
	if state == State.RAGDOLL or ragdoll == null or not ragdoll.is_built:
		return
	ragdoll.activate(vel)
	add_shake(0.5)
	state = State.RAGDOLL
	collision_layer = 0
	collision_mask = 0
	velocity = Vector3.ZERO
	still_time = 0.0


func _exit_ragdoll() -> void:
	if state != State.RAGDOLL:
		return
	var poses: Array[Transform3D] = ragdoll.capture_world_poses()
	var frame: Basis = ragdoll.get_character_frame()
	var pelvis_pos: Vector3 = ragdoll.get_core_position()
	ragdoll.deactivate()

	# Stand the capsule up under the pelvis, facing a sensible direction.
	global_position = _ground_below(pelvis_pos)
	visual.rotation.y = _facing_yaw(frame)
	velocity = Vector3.ZERO
	collision_layer = LAYER_PLAYER
	collision_mask = LAYER_WORLD | LAYER_PROPS

	# Keep the exact lying pose (re-expressed for the new origin), then blend to standing.
	ragdoll.apply_world_poses(poses)
	recover_pos = PackedVector3Array()
	recover_rot.clear()
	for i in skeleton.get_bone_count():
		recover_pos.append(skeleton.get_bone_pose_position(i))
		recover_rot.append(skeleton.get_bone_pose_rotation(i))
	recover_t = 0.0
	state = State.RECOVERING


func _ground_below(p: Vector3) -> Vector3:
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(
			p + Vector3.UP * 0.6, p + Vector3.DOWN * 4.0, LAYER_WORLD | LAYER_PROPS)
	var hit: Dictionary = space.intersect_ray(query)
	if hit.is_empty():
		return Vector3(p.x, p.y - 0.8, p.z)
	var pos: Vector3 = hit["position"]
	return pos


## Heading to stand up with, from how the body is lying.
func _facing_yaw(frame: Basis) -> float:
	var fwd: Vector3 = -frame.z
	var up: Vector3 = frame.y
	var flat := Vector3(fwd.x, 0.0, fwd.z)
	if flat.length() < 0.5:
		# Lying down: face-down -> head direction, face-up -> feet direction.
		var alt: Vector3 = up if fwd.y < 0.0 else -up
		flat = Vector3(alt.x, 0.0, alt.z)
	if flat.length() < 0.05:
		return visual.rotation.y
	flat = flat.normalized()
	return atan2(-flat.x, -flat.z)


func respawn() -> void:
	if state == State.RAGDOLL and ragdoll != null:
		ragdoll.deactivate()
	state = State.ALIVE
	global_position = spawn_point
	velocity = Vector3.ZERO
	collision_layer = LAYER_PLAYER
	collision_mask = LAYER_WORLD | LAYER_PROPS
	if skeleton != null:
		skeleton.reset_bone_poses()


## Explosion hook (see main.gd).
func blast(origin: Vector3, radius: float, strength: float) -> void:
	if state == State.RAGDOLL:
		ragdoll.blast(origin, radius, strength)
		return
	var d: Vector3 = (global_position + Vector3(0.0, 0.9, 0.0)) - origin
	var dist: float = d.length()
	if dist < radius:
		var falloff: float = 1.0 - dist / radius
		var dir: Vector3 = (d.normalized() + Vector3.UP * 0.35).normalized()
		add_shake(falloff)
		knock_down(dir * strength * falloff * 0.08)


# --------------------------------------------------------------------------- #
# Throwable ball
# --------------------------------------------------------------------------- #

func _throw_ball() -> void:
	var dir: Vector3 = -camera.global_transform.basis.z
	var ball := RigidBody3D.new()
	ball.mass = 4.0
	ball.collision_layer = LAYER_PROPS
	ball.collision_mask = LAYER_WORLD | LAYER_PLAYER | LAYER_PROPS | LAYER_RAGDOLL
	ball.contact_monitor = true
	ball.max_contacts_reported = 4
	ball.continuous_cd = true

	var shape := SphereShape3D.new()
	shape.radius = 0.2
	var cs := CollisionShape3D.new()
	cs.shape = shape
	ball.add_child(cs)

	var mesh := SphereMesh.new()
	mesh.radius = 0.2
	mesh.height = 0.4
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.45, 0.1)
	mat.roughness = 0.4
	mesh.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	ball.add_child(mi)

	get_tree().current_scene.add_child(ball)
	ball.global_position = global_position + Vector3(0.0, 1.4, 0.0) + dir * 0.8
	ball.linear_velocity = dir * 24.0
	ball.body_entered.connect(_on_ball_hit.bind(ball))
	get_tree().create_timer(10.0).timeout.connect(ball.queue_free)


func _on_ball_hit(body: Node, ball: RigidBody3D) -> void:
	if body == self and state == State.ALIVE and ball.linear_velocity.length() > 5.0:
		knock_down(ball.linear_velocity * 0.8)


# --------------------------------------------------------------------------- #
# HUD helpers
# --------------------------------------------------------------------------- #

func get_state_name() -> String:
	match state:
		State.RAGDOLL:
			return "RAGDOLL"
		State.RECOVERING:
			return "GETTING UP"
	return "ALIVE"


func get_speed() -> float:
	if state == State.RAGDOLL and ragdoll != null:
		return ragdoll.get_core_velocity().length()
	return velocity.length()
