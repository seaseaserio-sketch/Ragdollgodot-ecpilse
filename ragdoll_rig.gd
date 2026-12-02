class_name RagdollRig
extends Node3D
## Physics ragdoll for the ALS mannequin skeleton, built entirely at runtime.
##
## Why RigidBody3D + joints instead of PhysicalBone3D?
## The imported skeleton lives under a 0.01-scaled node (FBX centimetres), and
## physics bodies don't support scaled parents. So the bodies live in world
## space (this node is top_level) and every frame their transforms are written
## back into the skeleton's bone poses.
##
## The rig is built once while the skeleton is in its REST pose, so joint limits
## are relative to the rest pose. Bodies sit idle (no collisions, no gravity)
## until activate() teleports them onto the current animated pose.

const LAYER_WORLD := 1
const LAYER_PLAYER := 2
const LAYER_PROPS := 4
const LAYER_RAGDOLL := 8
const COLLIDE_WITH := LAYER_WORLD | LAYER_PROPS ## Ragdoll parts never hit each other.

## Hinge ranges (radians) about the character's right axis.
## Positive swings a limb forward. If a knee or elbow bends the wrong way in
## your build (Godot Physics vs Jolt sign conventions), flip the signs here.
const KNEE_RANGE := Vector2(-2.4, 0.05)
const ELBOW_RANGE := Vector2(-0.05, 2.5)

class Segment:
	var id: String = ""
	var bone: int = -1
	var spec: Dictionary = {}
	var p0: Vector3 = Vector3.ZERO
	var dir: Vector3 = Vector3.UP
	var body: RigidBody3D
	var bone_to_body: Transform3D = Transform3D.IDENTITY
	var body_to_bone: Transform3D = Transform3D.IDENTITY

var skeleton: Skeleton3D
var segments: Array[Segment] = []
var by_id: Dictionary = {}
var is_built: bool = false
var active: bool = false

var _core: Segment
var _char_in_core: Basis = Basis.IDENTITY
var _side: Vector3 = Vector3.RIGHT


# --------------------------------------------------------------------------- #
# Construction
# --------------------------------------------------------------------------- #

func _specs() -> Array[Dictionary]:
	var s: Array[Dictionary] = []
	s.append({"id": "pelvis", "bone": "pelvis", "child": "spine_01", "parent": "",
			"shape": "box", "size": Vector3(0.30, 0.20, 0.20), "off": 0.0,
			"mass": 11.0, "joint": "none"})
	s.append({"id": "abdomen", "bone": "spine_01", "child": "spine_03", "parent": "pelvis",
			"shape": "box", "size": Vector3(0.28, 0.0, 0.19),
			"mass": 7.0, "joint": "cone", "swing": 0.32, "twist": 0.35})
	s.append({"id": "chest", "bone": "spine_03", "child": "head", "parent": "abdomen",
			"shape": "box", "size": Vector3(0.34, 0.30, 0.22), "off": 0.10,
			"mass": 14.0, "joint": "cone", "swing": 0.32, "twist": 0.35})
	s.append({"id": "head", "bone": "head", "child": "", "len": 0.22, "parent": "chest",
			"shape": "sphere", "radius": 0.105, "off": 0.085,
			"mass": 5.0, "joint": "cone", "swing": 0.55, "twist": 0.7})
	for sd in ["l", "r"]:
		s.append({"id": "upperarm_" + sd, "bone": "upperarm_" + sd, "child": "lowerarm_" + sd,
				"parent": "chest", "shape": "capsule", "radius": 0.05,
				"mass": 2.0, "joint": "cone", "swing": 1.45, "twist": 1.0})
		s.append({"id": "lowerarm_" + sd, "bone": "lowerarm_" + sd, "child": "hand_" + sd,
				"parent": "upperarm_" + sd, "shape": "capsule", "radius": 0.04,
				"mass": 1.4, "joint": "hinge", "range": ELBOW_RANGE})
		s.append({"id": "hand_" + sd, "bone": "hand_" + sd, "child": "middle_03_" + sd + "_end",
				"parent": "lowerarm_" + sd, "shape": "capsule", "radius": 0.035,
				"mass": 0.5, "joint": "cone", "swing": 0.55, "twist": 0.25})
		s.append({"id": "thigh_" + sd, "bone": "thigh_" + sd, "child": "calf_" + sd,
				"parent": "pelvis", "shape": "capsule", "radius": 0.085,
				"mass": 7.0, "joint": "cone", "swing": 1.05, "twist": 0.45})
		s.append({"id": "calf_" + sd, "bone": "calf_" + sd, "child": "foot_" + sd,
				"parent": "thigh_" + sd, "shape": "capsule", "radius": 0.06,
				"mass": 3.5, "joint": "hinge", "range": KNEE_RANGE})
		s.append({"id": "foot_" + sd, "bone": "foot_" + sd, "child": "ball_" + sd, "ext": 0.09,
				"parent": "calf_" + sd, "shape": "capsule", "radius": 0.04,
				"mass": 1.0, "joint": "cone", "swing": 0.55, "twist": 0.2})
	return s


func setup(p_skeleton: Skeleton3D, visual: Node3D) -> void:
	skeleton = p_skeleton
	var vb: Basis = visual.global_transform.basis.orthonormalized()
	var up: Vector3 = vb.y
	_side = vb.x
	for spec in _specs():
		var seg: Segment = _build_segment(spec, up)
		if seg == null:
			continue
		segments.append(seg)
		by_id[seg.id] = seg
	for seg in segments:
		var parent_id: String = seg.spec["parent"]
		if parent_id != "" and by_id.has(parent_id):
			_build_joint(seg, by_id[parent_id])
	if by_id.has("pelvis"):
		_core = by_id["pelvis"]
		var core_bone: Basis = (_core.body.global_transform * _core.body_to_bone).basis.orthonormalized()
		_char_in_core = core_bone.inverse() * vb
		is_built = true
	else:
		push_error("RagdollRig: pelvis bone not found, ragdoll disabled")


func _build_segment(spec: Dictionary, up: Vector3) -> Segment:
	var bone: int = BoneUtil.find_bone(skeleton, spec["bone"])
	if bone < 0:
		push_warning("RagdollRig: bone not found: %s" % spec["bone"])
		return null
	var bone_xf: Transform3D = BoneUtil.rest_world(skeleton, bone)
	var p0: Vector3 = bone_xf.origin
	var dir: Vector3 = up
	var length: float = spec.get("len", 0.2)
	var child_name: String = spec.get("child", "")
	if child_name != "":
		var child: int = BoneUtil.find_bone(skeleton, child_name)
		if child >= 0:
			var d: Vector3 = BoneUtil.rest_world(skeleton, child).origin - p0
			if d.length() > 0.01:
				length = d.length()
				dir = d / length
	var ext: float = spec.get("ext", 0.0)
	var eff: float = length + ext

	var shape: Shape3D
	var center_off: float = spec.get("off", -1.0)
	var kind: String = spec["shape"]
	if kind == "box":
		var size: Vector3 = spec["size"]
		if size.y <= 0.0:
			size.y = eff
		var box := BoxShape3D.new()
		box.size = size
		shape = box
	elif kind == "sphere":
		var sph := SphereShape3D.new()
		sph.radius = spec["radius"]
		shape = sph
	else:
		var cap := CapsuleShape3D.new()
		var r: float = spec["radius"]
		cap.radius = r
		cap.height = maxf(eff + r, r * 2.0 + 0.005)
		shape = cap
	if center_off < 0.0:
		center_off = eff * 0.5

	# Body frame: Y along the segment, X as close to the character's right as possible.
	var bx: Vector3 = _side - dir * _side.dot(dir)
	if bx.length() < 0.01:
		bx = Vector3.RIGHT
	bx = bx.normalized()
	var body_basis := Basis(bx, dir, bx.cross(dir))

	var body := RigidBody3D.new()
	body.name = spec["id"]
	body.mass = spec["mass"]
	body.collision_layer = 0
	body.collision_mask = 0
	body.gravity_scale = 0.0
	body.linear_damp = 0.05
	body.angular_damp = 1.2
	body.continuous_cd = true
	var mat := PhysicsMaterial.new()
	mat.friction = 0.8
	mat.bounce = 0.0
	body.physics_material_override = mat
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	add_child(body)
	body.global_transform = Transform3D(body_basis, p0 + dir * center_off)

	var seg := Segment.new()
	seg.id = spec["id"]
	seg.bone = bone
	seg.spec = spec
	seg.p0 = p0
	seg.dir = dir
	seg.body = body
	seg.bone_to_body = bone_xf.affine_inverse() * body.global_transform
	seg.body_to_bone = seg.bone_to_body.affine_inverse()
	return seg


func _build_joint(seg: Segment, parent: Segment) -> void:
	var kind: String = seg.spec["joint"]
	if kind == "none":
		return
	var frame: Basis
	var joint: Joint3D
	if kind == "hinge":
		# Hinge axis = Z of the joint frame = the character's right axis.
		var z: Vector3 = _side
		var x: Vector3 = (seg.dir - z * seg.dir.dot(z)).normalized()
		frame = Basis(x, z.cross(x), z)
		var g := Generic6DOFJoint3D.new()
		_configure_hinge(g, seg.spec["range"])
		joint = g
	else:
		# Cone-twist: X of the joint frame is the twist axis, along the bone.
		var x: Vector3 = seg.dir
		var y: Vector3 = (_side - x * _side.dot(x)).normalized()
		frame = Basis(x, y, x.cross(y))
		var c := ConeTwistJoint3D.new()
		c.set_param(ConeTwistJoint3D.PARAM_SWING_SPAN, seg.spec["swing"])
		c.set_param(ConeTwistJoint3D.PARAM_TWIST_SPAN, seg.spec["twist"])
		joint = c
	joint.name = "Joint_" + seg.id
	joint.transform = Transform3D(frame, seg.p0) # This node is top_level at the origin.
	joint.node_a = NodePath("../" + parent.id)
	joint.node_b = NodePath("../" + seg.id)
	add_child(joint)


func _configure_hinge(j: Generic6DOFJoint3D, angle_range: Vector2) -> void:
	# Lock all linear axes.
	j.set_flag_x(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_LIMIT, true)
	j.set_flag_y(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_LIMIT, true)
	j.set_flag_z(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_LIMIT, true)
	j.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_LOWER_LIMIT, 0.0)
	j.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_UPPER_LIMIT, 0.0)
	j.set_param_y(Generic6DOFJoint3D.PARAM_LINEAR_LOWER_LIMIT, 0.0)
	j.set_param_y(Generic6DOFJoint3D.PARAM_LINEAR_UPPER_LIMIT, 0.0)
	j.set_param_z(Generic6DOFJoint3D.PARAM_LINEAR_LOWER_LIMIT, 0.0)
	j.set_param_z(Generic6DOFJoint3D.PARAM_LINEAR_UPPER_LIMIT, 0.0)
	# Lock angular X and Y, free (limited) rotation about Z.
	j.set_flag_x(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
	j.set_flag_y(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
	j.set_flag_z(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
	j.set_param_x(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, 0.0)
	j.set_param_x(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, 0.0)
	j.set_param_y(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, 0.0)
	j.set_param_y(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, 0.0)
	j.set_param_z(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, angle_range.x)
	j.set_param_z(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, angle_range.y)


# --------------------------------------------------------------------------- #
# Runtime
# --------------------------------------------------------------------------- #

## Teleports the bodies onto the skeleton's current pose and lets physics take over.
func activate(velocity: Vector3) -> void:
	if not is_built:
		return
	for seg in segments:
		var bone_xf: Transform3D = BoneUtil.pose_world(skeleton, seg.bone)
		seg.body.global_transform = bone_xf * seg.bone_to_body
		seg.body.gravity_scale = 1.0
		seg.body.collision_layer = LAYER_RAGDOLL
		seg.body.collision_mask = COLLIDE_WITH
		seg.body.sleeping = false
		seg.body.linear_velocity = velocity
		seg.body.angular_velocity = Vector3.ZERO
	active = true


func deactivate() -> void:
	for seg in segments:
		seg.body.collision_layer = 0
		seg.body.collision_mask = 0
		seg.body.gravity_scale = 0.0
		seg.body.linear_velocity = Vector3.ZERO
		seg.body.angular_velocity = Vector3.ZERO
	active = false


## World transforms (bone frames) for every segment, parents first.
func capture_world_poses() -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	for seg in segments:
		out.append(seg.body.global_transform * seg.body_to_bone)
	return out


## Writes world-space bone transforms into the skeleton (parents first).
func apply_world_poses(poses: Array[Transform3D]) -> void:
	var sk_xf: Transform3D = skeleton.global_transform
	var inv: Transform3D = sk_xf.affine_inverse()
	var rot_inv: Basis = sk_xf.basis.orthonormalized().inverse()
	for i in segments.size():
		var bw: Transform3D = poses[i]
		var pose := Transform3D(rot_inv * bw.basis, inv * bw.origin)
		_set_global_pose(segments[i].bone, pose)


## Call every frame while the ragdoll is active.
func sync_skeleton() -> void:
	apply_world_poses(capture_world_poses())


func _set_global_pose(bone: int, pose: Transform3D) -> void:
	var parent: int = skeleton.get_bone_parent(bone)
	var parent_global: Transform3D = Transform3D.IDENTITY
	if parent >= 0:
		parent_global = skeleton.get_bone_global_pose(parent)
	var local: Transform3D = parent_global.affine_inverse() * pose
	skeleton.set_bone_pose_position(bone, local.origin)
	skeleton.set_bone_pose_rotation(bone, local.basis.get_rotation_quaternion())
	skeleton.set_bone_pose_scale(bone, Vector3.ONE)


func get_core_position() -> Vector3:
	return _core.body.global_position


func get_core_velocity() -> Vector3:
	return _core.body.linear_velocity


## The character frame (right, up, back) as dragged around by the pelvis.
func get_character_frame() -> Basis:
	var bone_basis: Basis = (_core.body.global_transform * _core.body_to_bone).basis.orthonormalized()
	return bone_basis * _char_in_core


## Continuous steering force (call from _physics_process).
func push(force: Vector3) -> void:
	for id in ["pelvis", "chest"]:
		var s: Segment = by_id.get(id)
		if s != null:
			s.body.apply_central_force(force)


## Radial explosion impulse.
func blast(origin: Vector3, radius: float, strength: float) -> void:
	for seg in segments:
		var d: Vector3 = seg.body.global_position - origin
		var dist: float = d.length()
		if dist > radius:
			continue
		var falloff: float = 1.0 - dist / radius
		var dir: Vector3 = (d.normalized() + Vector3.UP * 0.35).normalized()
		var jitter := Vector3(randf_range(-0.1, 0.1), randf_range(-0.1, 0.1), randf_range(-0.1, 0.1))
		seg.body.apply_impulse(dir * strength * falloff * seg.body.mass * 0.1, jitter)
