class_name BoneUtil
extends RefCounted
## Small helpers shared by the procedural animator and the ragdoll.
##
## The ALS mannequin comes from an FBX export, so its Skeleton3D sits under
## a node that scales everything by 0.01 (bones are in centimetres). All
## helpers here return plain, scale-free world transforms in metres.


## Finds the first bone whose name starts with `prefix`.
## Bones ending in "_end" are skipped unless the prefix itself asks for them.
static func find_bone(skeleton: Skeleton3D, prefix: String) -> int:
	var allow_end: bool = prefix.contains("_end")
	for i in skeleton.get_bone_count():
		var bone_name: String = skeleton.get_bone_name(i)
		if bone_name.begins_with(prefix) and (allow_end or not bone_name.contains("_end")):
			return i
	return -1


## World transform of a bone in its REST pose (orthonormal basis).
static func rest_world(skeleton: Skeleton3D, bone: int) -> Transform3D:
	var t: Transform3D = skeleton.global_transform * skeleton.get_bone_global_rest(bone)
	t.basis = t.basis.orthonormalized()
	return t


## World transform of a bone in its CURRENT pose (orthonormal basis).
static func pose_world(skeleton: Skeleton3D, bone: int) -> Transform3D:
	var t: Transform3D = skeleton.global_transform * skeleton.get_bone_global_pose(bone)
	t.basis = t.basis.orthonormalized()
	return t
