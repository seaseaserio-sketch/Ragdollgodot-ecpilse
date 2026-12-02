class_name GaitAnimator
extends RefCounted
## Procedural idle / walk / run / jump / landing animation.
##
## als_ragdoll.glb has no animations, so the living character is posed by
## code. Rotations are described in the CHARACTER frame (right = +X,
## up = +Y, forward = -Z) and converted into each bone's own parent frame,
## so the odd UE-style bone axes of the mannequin don't matter.
##
## Extras over a plain swing cycle:
##  - the pelvis is lowered so the most extended leg always reaches the floor
##    (natural walk bob, deep landing crouches, no floating feet)
##  - toe-off / heel-strike on the feet, hip roll and sway
##  - the head and upper spine look where the camera looks
##  - the body leans into turns, idle weight shifting and breathing

const ARM_ADDUCT := 0.5 ## Brings the A-pose arms closer to the body.
const LAND_TIME := 0.5

class BoneRef:
	var idx: int = -1
	var rest_rot: Quaternion = Quaternion.IDENTITY
	var rest_pos: Vector3 = Vector3.ZERO
	## Maps character-frame vectors into the parent's rest frame.
	var conv: Basis = Basis.IDENTITY

var skeleton: Skeleton3D
var bones: Dictionary = {}
var unit_scale: float = 100.0 ## Skeleton units per metre (the glb is in cm).
var leg_len1: float = 0.42
var leg_len2: float = 0.40

var phase: float = 0.0
var gait: float = 0.0 ## 0 = idle, 1 = moving
var run: float = 0.0 ## 0 = walk, 1 = full run
var air: float = 0.0 ## 0 = grounded, 1 = airborne
var time: float = 0.0
var turn_lean: float = 0.0
var head_yaw: float = 0.0
var head_pitch: float = 0.0
var land_t: float = 1.0
var land_amp: float = 0.0


func setup(p_skeleton: Skeleton3D, visual: Node3D) -> void:
	skeleton = p_skeleton
	unit_scale = 1.0 / maxf(skeleton.global_transform.basis.get_scale().x, 0.0001)
	var skel_to_char: Basis = visual.global_transform.basis.orthonormalized().inverse() \
			* skeleton.global_transform.basis.orthonormalized()
	var char_to_skel: Basis = skel_to_char.inverse()
	var names: Dictionary = {
		"pelvis": "pelvis",
		"spine1": "spine_01",
		"spine2": "spine_02",
		"spine3": "spine_03",
		"head": "head",
		"thigh_l": "thigh_l", "calf_l": "calf_l", "foot_l": "foot_l",
		"thigh_r": "thigh_r", "calf_r": "calf_r", "foot_r": "foot_r",
		"upperarm_l": "upperarm_l", "lowerarm_l": "lowerarm_l",
		"upperarm_r": "upperarm_r", "lowerarm_r": "lowerarm_r",
	}
	for key in names:
		var idx: int = BoneUtil.find_bone(skeleton, names[key])
		if idx < 0:
			push_warning("GaitAnimator: bone not found: %s" % names[key])
			continue
		var b := BoneRef.new()
		b.idx = idx
		b.rest_rot = skeleton.get_bone_rest(idx).basis.get_rotation_quaternion()
		b.rest_pos = skeleton.get_bone_rest(idx).origin
		var parent: int = skeleton.get_bone_parent(idx)
		var parent_rest: Basis = Basis.IDENTITY
		if parent >= 0:
			parent_rest = skeleton.get_bone_global_rest(parent).basis.orthonormalized()
		b.conv = parent_rest.inverse() * char_to_skel
		bones[key] = b

	# Real leg bone lengths (metres) for the pelvis grounding.
	var thigh: int = BoneUtil.find_bone(skeleton, "thigh_l")
	var calf: int = BoneUtil.find_bone(skeleton, "calf_l")
	var foot: int = BoneUtil.find_bone(skeleton, "foot_l")
	if thigh >= 0 and calf >= 0 and foot >= 0:
		var pt: Vector3 = BoneUtil.rest_world(skeleton, thigh).origin
		var pc: Vector3 = BoneUtil.rest_world(skeleton, calf).origin
		var pf: Vector3 = BoneUtil.rest_world(skeleton, foot).origin
		leg_len1 = pc.distance_to(pt)
		leg_len2 = pf.distance_to(pc)


## Call when the character touches the ground after a fall (impact = downward speed).
func land(impact: float) -> void:
	land_amp = clampf(impact / 14.0, 0.25, 1.0)
	land_t = 0.0


## `turn_rate`: yaw speed of the body in rad/s (positive = turning left).
## `look_yaw` / `look_pitch`: where the camera looks, relative to the body.
func update(delta: float, planar_speed: float, on_floor: bool, vertical_speed: float,
		turn_rate: float = 0.0, look_yaw: float = 0.0, look_pitch: float = 0.0) -> void:
	time += delta
	skeleton.reset_bone_poses()

	var move_t: float = clampf(planar_speed / 2.0, 0.0, 1.0)
	gait = lerpf(gait, move_t, 1.0 - exp(-10.0 * delta))
	run = lerpf(run, clampf((planar_speed - 2.5) / 3.5, 0.0, 1.0), 1.0 - exp(-6.0 * delta))
	air = move_toward(air, 0.0 if on_floor else 1.0, delta * 7.0)
	phase = fposmod(phase + planar_speed * delta * lerpf(4.4, 3.0, run), TAU)
	turn_lean = lerpf(turn_lean, clampf(turn_rate * planar_speed * 0.03, -0.3, 0.3),
			1.0 - exp(-8.0 * delta))
	head_yaw = lerpf(head_yaw, clampf(look_yaw, -1.2, 1.2), 1.0 - exp(-9.0 * delta))
	head_pitch = lerpf(head_pitch, clampf(look_pitch, -0.5, 0.5), 1.0 - exp(-9.0 * delta))

	var crouch: float = 0.0
	if land_t < 1.0:
		land_t = minf(land_t + delta / LAND_TIME, 1.0)
		crouch = land_amp * sin(PI * pow(land_t, 0.6)) * (1.0 - air)

	var s_main: float = sin(phase)
	var idle: float = 1.0 - gait
	var lean: float = run * 0.16 + gait * 0.03 + air * 0.05 + crouch * 0.35
	var breathe: float = sin(time * 1.8) * 0.012 * idle
	var sway: float = sin(time * 0.7) * 0.025 * idle
	var hip_roll: float = s_main * 0.05 * gait + sway

	# Torso: hips and shoulders counter-rotate, lean into speed and turns.
	_apply("pelvis", Basis(Vector3.UP, -s_main * 0.10 * gait) * Basis(Vector3.BACK, hip_roll))
	_apply("spine1", Basis(Vector3.BACK, turn_lean * 0.4 - hip_roll * 0.5) \
			* Basis(Vector3.RIGHT, -lean * 0.35))
	_apply("spine2", Basis(Vector3.BACK, turn_lean * 0.3) \
			* Basis(Vector3.RIGHT, -lean * 0.30 + breathe))
	_apply("spine3", Basis(Vector3.UP, s_main * 0.14 * gait + head_yaw * 0.25) \
			* Basis(Vector3.BACK, turn_lean * 0.3) \
			* Basis(Vector3.RIGHT, -lean * 0.35 + breathe * 0.5))
	_apply("head", Basis(Vector3.UP, head_yaw * 0.75) \
			* Basis(Vector3.RIGHT, head_pitch + lean * 0.8) \
			* Basis(Vector3.BACK, -turn_lean * 0.6))

	var rise: float = clampf(vertical_speed / 5.0, 0.0, 1.0)
	var extents: Array[float] = [0.0, 0.0]
	for side in 2:
		var is_left: bool = side == 0
		var sfx: String = "_l" if is_left else "_r"
		var ph: float = phase + (0.0 if is_left else PI)
		var s: float = sin(ph)

		# Legs (positive rotation about the right axis swings a limb forward).
		var thigh: float = s * lerpf(0.40, 0.85, run) * gait
		var knee: float = (maxf(0.0, cos(ph)) * lerpf(0.6, 1.4, run) + 0.05 + 0.20 * run) * gait
		var air_thigh: float = lerpf(0.3, 0.6, rise) if is_left else lerpf(-0.2, -0.35, rise)
		var air_knee: float = lerpf(0.35, 1.0, rise) if is_left else lerpf(0.25, 0.75, rise)
		thigh = lerpf(thigh, air_thigh, air) + 0.7 * crouch
		knee = lerpf(knee, air_knee, air) + 1.3 * crouch
		var toe_off: float = clampf(-s, 0.0, 1.0) * 0.45 * gait * (1.0 - air)
		var heel: float = clampf(s - 0.5, 0.0, 1.0) * 0.4 * gait * (1.0 - air)
		var foot: float = -(thigh - knee) * 0.85 - toe_off + heel
		_apply("thigh" + sfx, Basis(Vector3.RIGHT, thigh))
		_apply("calf" + sfx, Basis(Vector3.RIGHT, -knee))
		_apply("foot" + sfx, Basis(Vector3.RIGHT, foot))
		extents[side] = leg_len1 * cos(thigh) + leg_len2 * cos(thigh - knee)

		# Arms swing opposite to the same-side leg; raised out to the sides in the air.
		var arm_swing: float = -s * lerpf(0.35, 0.85, run) * gait + sin(time * 1.1) * 0.03 * idle
		arm_swing += crouch * 0.5
		var adduct: float = lerpf(ARM_ADDUCT, -0.7, air)
		var side_sign: float = 1.0 if is_left else -1.0
		_apply("upperarm" + sfx, Basis(Vector3.RIGHT, arm_swing + air * 0.3) \
				* Basis(Vector3.BACK, adduct * side_sign))
		var elbow: float = 0.12 + gait * (0.25 + 0.9 * run) + air * 0.6 + crouch * 0.3
		_apply("lowerarm" + sfx, Basis(Vector3.RIGHT, elbow))

	# Lower the pelvis so the most extended leg still reaches the floor.
	var drop: float = clampf((leg_len1 + leg_len2) - maxf(extents[0], extents[1]), 0.0, 0.45)
	drop *= 1.0 - air
	_offset("pelvis", Vector3(s_main * 0.015 * gait, -drop, 0.0))


## Rotates a bone by `r_char` (a rotation expressed in the character frame).
func _apply(key: String, r_char: Basis) -> void:
	var b: BoneRef = bones.get(key)
	if b == null:
		return
	var r_local: Basis = b.conv * r_char * b.conv.transposed()
	var q: Quaternion = r_local.get_rotation_quaternion() * b.rest_rot
	skeleton.set_bone_pose_rotation(b.idx, q.normalized())


## Moves a bone by `v_char` metres (expressed in the character frame).
func _offset(key: String, v_char: Vector3) -> void:
	var b: BoneRef = bones.get(key)
	if b == null:
		return
	skeleton.set_bone_pose_position(b.idx, b.rest_pos + b.conv * v_char * unit_scale)
