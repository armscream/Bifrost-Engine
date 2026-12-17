// Engine/src/Modules/BF_Graph/animation_catalog.odin
//
// GUI-free Animation and Rig (pose graph) catalogs for the runtime compiler and
// the editor extension. Definitions mirror the pins and configs authored in
// `.bgraph` files, so `BF_Editor_Anim` converts these descriptors directly into
// CalcUI node types and the runtime validator reads the same names. Registration
// is explicit (Animation_Catalog) with no @(init) globals.

package BF_Graph

import "base:runtime"
import "core:sync"

ANIM_KIND_ANIMATION :: "Animation"
ANIM_KIND_RIG       :: "Rig"

ANIM_TYPE_POSE          :: "pose"
ANIM_TYPE_STATE         :: "state"
ANIM_TYPE_TRANSITION    :: "transition"
ANIM_TYPE_BLEND_SAMPLE  :: "blend_sample"
ANIM_TYPE_BONE_MASK     :: "bone_mask"
ANIM_TYPE_TRANSFORM     :: "transform"
ANIM_TYPE_QUAT          :: "quat"
ANIM_TYPE_ROOT_MOTION   :: "root_motion"
ANIM_TYPE_EVENT         :: "event"
ANIM_TYPE_QUERY         :: "query"
// Variant pins use CalcUI's empty-type wildcard so the generic serializer
// accepts them without a connection policy installed on its temporary graph.
ANIM_TYPE_VARIANT       :: ""
ANIM_TYPE_BOOL          :: "bool"
ANIM_TYPE_INT           :: "int"
ANIM_TYPE_FLOAT         :: "float"
ANIM_TYPE_VEC2          :: "vec2"
ANIM_TYPE_VEC3          :: "vec3"
ANIM_TYPE_STRING        :: "string"

Anim_Graph_Kind :: enum {
	Animation,
	Rig,
}

Anim_Node_Kind :: enum u32 {
	// Animation graph.
	Anim_Output,
	State_Machine,
	State,
	Transition,
	Pose_Graph,
	Clip_Player,
	Pose_Evaluator,
	Reference_Pose,
	Save_Cached_Pose,
	Use_Cached_Pose,
	Blend_1D,
	Blend_2D,
	Blend_Sample,
	Blend_Bool,
	Layered_Blend,
	Additive_Blend,
	Mirror_Pose,
	Pose_Blend,
	Anim_Event,
	Sync_Group,
	Sync_Phase,
	Extract_Root_Motion,
	Scale_Root_Motion,
	Apply_Root_Motion,
	Get_Curve,
	Get_Attribute,
	Set_Curve,
	Set_Attribute,
	Get_Morph_Weight,
	Set_Morph_Weight,
	Morph_Pose,
	Get_Param,
	// Rig graph.
	Pose_Input,
	Pose_Output,
	Bone_Pose_Get,
	Bone_Pose_Set,
	Transform_Bone,
	Rotate_Bone,
	Translate_Bone,
	Scale_Bone,
	Copy_Bone,
	Parent_Constraint,
	Bone_Mask,
	Pose_Space_Convert,
	Make_Transform,
	Break_Transform,
	Two_Bone_IK,
	FABRIK,
	CCD,
	Full_Body_IK,
	Full_Body_IK_Collision,
	Foot_IK,
	Hand_IK,
	Spline_IK,
	Twist_Distribution,
	Look_At,
	Multi_Bone_Look_At,
	Aim_Offset,
	Spring_Bone,
	Inertia,
	Wind,
	Physics_Pose,
	Spline_Follow,
	Line_Trace,
	Sphere_Trace,
	Ground_Query,
	Spline_Sample,
	Socket_Transform,
	Bone_Transform,
	Anim_Param,
	Curve_Sample,
	Joint_Limit,
	Bone_Length,
	Debug_Draw,
	// Shared constants, math, logic and vector helpers.
	Constant_Float,
	Constant_Bool,
	Constant_Int,
	Constant_Vec2,
	Constant_Vec3,
	Constant_String,
	Add,
	Subtract,
	Multiply,
	Divide,
	Negate,
	Abs,
	Clamp,
	Lerp,
	Select,
	And,
	Or,
	Not,
	Equal,
	Less,
	Greater,
	Make_Vec2,
	Break_Vec2,
	Make_Vec3,
	Break_Vec3,
	Vector_Add,
	Vector_Subtract,
	Vector_Scale,
	Dot,
	Cross,
	Length,
	Distance,
	Normalize,
	Quat_Multiply,
	Quat_Slerp,
	Euler_Angles,
	Clamp_Angle,
}

Anim_Port_Def :: struct {
	name:      string,
	direction: Graph_Port_Direction,
	kind:      Graph_Port_Kind,
	type:      string,
	required:  bool,
	capacity:  i32,
}

Anim_Config_Kind :: enum u8 {
	Bool,
	Int,
	Float,
	Vec2,
	Vec3,
	String,
}

Anim_Config_Def :: struct {
	key:          string,
	kind:         Anim_Config_Kind,
	bool_value:   bool,
	int_value:    i32,
	float_value:  f32,
	vec2_value:   Vec2,
	vec3_value:   Vec3,
	string_value: string,
	options:      []string,
	read_only:    bool,
}

Anim_Node_Def :: struct {
	name:              string,
	category:          string,
	description:       string,
	kind:              Anim_Node_Kind,
	in_animation:      bool,
	in_rig:            bool,
	cpu_preview_only:  bool,
	cpu_required:      bool,
	inputs:            []Anim_Port_Def,
	outputs:           []Anim_Port_Def,
	config:            []Anim_Config_Def,
}

Anim_Catalog :: struct {
	defs:  [dynamic]Anim_Node_Def,
	index: map[string]int,
}

@(private)
ANIM_OP_OPTIONS := [?]string{"bool", "greater", "less", "equal", "not_equal", "range", "trigger"}
@(private)
ANIM_PARAM_TYPE_OPTIONS := [?]string{"bool", "int", "float", "vec2", "vec3"}
@(private)
ANIM_ATTRIBUTE_TYPE_OPTIONS := [?]string{"bool", "int", "float", "vec3", "string"}
@(private)
ANIM_SPACE_OPTIONS := [?]string{"local", "parent", "component", "world"}
@(private)
ANIM_AXIS_OPTIONS := [?]string{"X", "Y", "Z"}
@(private)
ANIM_EVENT_KIND_OPTIONS := [?]string{"instant", "begin", "end"}
@(private)
ANIM_BONE_SPACE_OPTIONS := [?]string{"local", "parent", "component"}
@(private)
ANIM_BONE_GET_SPACE_OPTIONS := [?]string{"local", "parent", "component", "world"}

@(private)
animation_catalog_init :: proc(catalog: ^Anim_Catalog) {
	if catalog == nil {return}
	catalog^ = {}
}

Anim_Catalog_Destroy :: proc(catalog: ^Anim_Catalog) {
	if catalog == nil {return}
	for &def in catalog.defs {
		if def.inputs != nil {delete(def.inputs)}
		if def.outputs != nil {delete(def.outputs)}
		for &cfg in def.config {
			if cfg.options != nil {delete(cfg.options)}
		}
		if def.config != nil {delete(def.config)}
	}
	delete(catalog.defs)
	if catalog.index != nil {delete(catalog.index)}
	catalog^ = {}
}

Anim_Catalog_Register :: proc(catalog: ^Anim_Catalog, def: Anim_Node_Def) {
	if catalog == nil || def.name == "" {return}
	if existing, found := catalog.index[def.name]; found {
		catalog.defs[existing] = def
		return
	}
	if catalog.index == nil {catalog.index = make(map[string]int)}
	catalog.index[def.name] = len(catalog.defs)
	append(&catalog.defs, def)
}

Anim_Catalog_Find :: proc(catalog: ^Anim_Catalog, name: string) -> ^Anim_Node_Def {
	if catalog == nil || catalog.index == nil {return nil}
	index, found := catalog.index[name]
	if !found || index < 0 || index >= len(catalog.defs) {return nil}
	return &catalog.defs[index]
}

Anim_Catalog_Count :: proc(catalog: ^Anim_Catalog) -> int {
	if catalog == nil {return 0}
	return len(catalog.defs)
}

Anim_Catalog_Node :: proc(catalog: ^Anim_Catalog, index: int) -> ^Anim_Node_Def {
	if catalog == nil || index < 0 || index >= len(catalog.defs) {return nil}
	return &catalog.defs[index]
}

@(private)
ANIMATION_CATALOG: Anim_Catalog
@(private)
ANIMATION_CATALOG_READY: bool
@(private)
ANIMATION_CATALOG_MUTEX: sync.Mutex

// Animation_Catalog returns the shared Animation + Rig catalog, registering it
// on first use. Like the Script catalog it is process-lifetime data on the heap
// allocator and does not depend on the caller's context.
Animation_Catalog :: proc() -> ^Anim_Catalog {
	sync.mutex_lock(&ANIMATION_CATALOG_MUTEX)
	defer sync.mutex_unlock(&ANIMATION_CATALOG_MUTEX)
	if !ANIMATION_CATALOG_READY {
		old := context.allocator
		context.allocator = runtime.heap_allocator()
		animation_catalog_init(&ANIMATION_CATALOG)
		Anim_Catalog_Register_All(&ANIMATION_CATALOG)
		context.allocator = old
		ANIMATION_CATALOG_READY = true
	}
	return &ANIMATION_CATALOG
}

Animation_Catalog_Shutdown :: proc() {
	sync.mutex_lock(&ANIMATION_CATALOG_MUTEX)
	defer sync.mutex_unlock(&ANIMATION_CATALOG_MUTEX)
	if ANIMATION_CATALOG_READY {
		old := context.allocator
		context.allocator = runtime.heap_allocator()
		Anim_Catalog_Destroy(&ANIMATION_CATALOG)
		context.allocator = old
		ANIMATION_CATALOG_READY = false
	}
}

// --- descriptor helpers ----------------------------------------------------

@(private)
ain :: proc(name, type_name: string, required := false, capacity := i32(1)) -> Anim_Port_Def {
	return Anim_Port_Def{
		name = name, direction = .Input, kind = .Data, type = type_name,
		required = required, capacity = capacity,
	}
}

@(private)
aout :: proc(name, type_name: string, capacity := i32(-1)) -> Anim_Port_Def {
	return Anim_Port_Def{
		name = name, direction = .Output, kind = .Data, type = type_name,
		capacity = capacity,
	}
}

@(private)
anim_ports :: proc(items: ..Anim_Port_Def) -> []Anim_Port_Def {
	if len(items) == 0 {return nil}
	out := make([]Anim_Port_Def, len(items))
	copy(out, items)
	return out
}

@(private)
ac_bool :: proc(key: string, value := false) -> Anim_Config_Def {
	return Anim_Config_Def{key = key, kind = .Bool, bool_value = value}
}

@(private)
ac_int :: proc(key: string, value := i32(0)) -> Anim_Config_Def {
	return Anim_Config_Def{key = key, kind = .Int, int_value = value}
}

@(private)
ac_float :: proc(key: string, value := f32(0)) -> Anim_Config_Def {
	return Anim_Config_Def{key = key, kind = .Float, float_value = value}
}

@(private)
ac_vec2 :: proc(key: string, value := Vec2{}) -> Anim_Config_Def {
	return Anim_Config_Def{key = key, kind = .Vec2, vec2_value = value}
}

@(private)
ac_vec3 :: proc(key: string, value := Vec3{}) -> Anim_Config_Def {
	return Anim_Config_Def{key = key, kind = .Vec3, vec3_value = value}
}

@(private)
ac_string :: proc(key, value: string, options: []string = nil) -> Anim_Config_Def {
	def := Anim_Config_Def{
		key = key, kind = .String, string_value = value,
	}
	if len(options) > 0 {
		def.options = make([]string, len(options))
		copy(def.options, options)
	}
	return def
}

@(private)
anim_cfgs :: proc(items: ..Anim_Config_Def) -> []Anim_Config_Def {
	if len(items) == 0 {return nil}
	out := make([]Anim_Config_Def, len(items))
	copy(out, items)
	return out
}

@(private)
anim_def :: proc(
	catalog: ^Anim_Catalog,
	name, category, description: string,
	kind: Anim_Node_Kind,
	animation, rig: bool,
	cpu_preview_only: bool,
	inputs: []Anim_Port_Def,
	outputs: []Anim_Port_Def,
	config: []Anim_Config_Def = nil,
) {
	Anim_Catalog_Register(catalog, Anim_Node_Def{
		name             = name,
		category         = category,
		description      = description,
		kind             = kind,
		in_animation     = animation,
		in_rig           = rig,
		cpu_preview_only = cpu_preview_only,
		// Collision-aware FBIK and other data-dependent solvers cannot be
		// lowered to the fixed GPU command list; they mark the graph for the
		// CPU pose VM fallback instead of failing runtime compilation.
		cpu_required     = kind == .Full_Body_IK_Collision,
		inputs           = inputs,
		outputs          = outputs,
		config           = config,
	})
}

// Anim_Catalog_Register_All fills the catalog with the Animation and Rig node
// definitions. It is public so editor tests can build with an explicit
// allocator if they want a disposable catalog.
Anim_Catalog_Register_All :: proc(catalog: ^Anim_Catalog) {
	if catalog == nil {return}

	// --- Animation graph ----------------------------------------------------
	anim_def(catalog, "Anim Output", "Output",
		"The final pose, root motion and graph events",
		.Anim_Output, true, false, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Root Motion", ANIM_TYPE_ROOT_MOTION),
			ain("Events", ANIM_TYPE_EVENT, false, -1),
		),
		nil)

	anim_def(catalog, "State Machine", "State",
		"Selects and crossfades between pose states",
		.State_Machine, true, false, false,
		anim_ports(
			ain("States", ANIM_TYPE_STATE, true, -1),
			ain("Transitions", ANIM_TYPE_TRANSITION, false, -1),
		),
		anim_ports(
			aout("Pose", ANIM_TYPE_POSE),
			aout("Root Motion", ANIM_TYPE_ROOT_MOTION),
			aout("Current State", ANIM_TYPE_STRING),
			aout("State Time", ANIM_TYPE_FLOAT),
			aout("Normalized Time", ANIM_TYPE_FLOAT),
		),
		anim_cfgs(ac_string("default_state", "")))

	anim_def(catalog, "State", "State",
		"Defines one state of a state machine",
		.State, true, false, false,
		anim_ports(ain("Pose", ANIM_TYPE_POSE, true)),
		anim_ports(aout("State", ANIM_TYPE_STATE)),
		anim_cfgs(
			ac_string("name", "Idle"),
			ac_float("speed", 1),
		))

	anim_def(catalog, "Transition", "State",
		"Defines a state-machine transition condition",
		.Transition, true, false, false,
		nil,
		anim_ports(aout("Transition", ANIM_TYPE_TRANSITION)),
		anim_cfgs(
			ac_string("from", ""),
			ac_string("to", ""),
			ac_bool("any_state", false),
			ac_string("op", "bool", ANIM_OP_OPTIONS[:]),
			ac_string("param", ""),
			ac_float("threshold", 0),
			ac_float("range_min", 0),
			ac_float("range_max", 1),
			ac_float("duration", 0.15),
		))

	anim_def(catalog, "Pose Graph", "Pose",
		"Invokes a Rig graph inline at this point in the pose flow",
		.Pose_Graph, true, false, false,
		anim_ports(ain("Pose", ANIM_TYPE_POSE, true)),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(ac_string("rig", "")))

	anim_def(catalog, "Clip Player", "Source",
		"Plays one animation clip",
		.Clip_Player, true, false, false,
		anim_ports(
			ain("Speed", ANIM_TYPE_FLOAT),
			ain("Phase", ANIM_TYPE_FLOAT),
		),
		anim_ports(
			aout("Pose", ANIM_TYPE_POSE),
			aout("Time", ANIM_TYPE_FLOAT),
			aout("Normalized Time", ANIM_TYPE_FLOAT),
			aout("Root Motion", ANIM_TYPE_ROOT_MOTION),
			aout("Events", ANIM_TYPE_EVENT),
		),
		anim_cfgs(
			ac_string("clip", ""),
			ac_bool("loop", true),
			ac_float("speed", 1),
			ac_float("start_phase", 0),
			ac_bool("mirror", false),
			ac_bool("root_lock", false),
		))

	anim_def(catalog, "Pose Evaluator", "Source",
		"Evaluates a stored pose asset",
		.Pose_Evaluator, true, false, false,
		nil,
		anim_ports(aout("Pose", ANIM_TYPE_POSE), aout("Root Motion", ANIM_TYPE_ROOT_MOTION)),
		anim_cfgs(ac_string("pose", "")))

	anim_def(catalog, "Reference Pose", "Source",
		"The skeleton rest pose",
		.Reference_Pose, true, false, false,
		nil,
		anim_ports(aout("Pose", ANIM_TYPE_POSE)))

	anim_def(catalog, "Save Cached Pose", "Source",
		"Saves a pose for reuse by Use Cached Pose nodes",
		.Save_Cached_Pose, true, false, false,
		anim_ports(ain("Pose", ANIM_TYPE_POSE, true)),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(ac_string("name", "cached")))

	anim_def(catalog, "Use Cached Pose", "Source",
		"Reads a pose saved by Save Cached Pose",
		.Use_Cached_Pose, true, false, false,
		nil,
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(ac_string("name", "cached")))

	anim_def(catalog, "Blend 1D", "Blend",
		"Blends pose samples along a one-dimensional value",
		.Blend_1D, true, false, false,
		anim_ports(
			ain("Value", ANIM_TYPE_FLOAT, true),
			ain("Samples", ANIM_TYPE_BLEND_SAMPLE, true, -1),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE), aout("Phase", ANIM_TYPE_FLOAT)),
		anim_cfgs(ac_string("sync_group", "")))

	anim_def(catalog, "Blend 2D", "Blend",
		"Blends pose samples in a two-dimensional blend space",
		.Blend_2D, true, false, false,
		anim_ports(
			ain("X", ANIM_TYPE_FLOAT, true),
			ain("Y", ANIM_TYPE_FLOAT, true),
			ain("Samples", ANIM_TYPE_BLEND_SAMPLE, true, -1),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE), aout("Phase", ANIM_TYPE_FLOAT)),
		anim_cfgs(ac_string("sync_group", "")))

	anim_def(catalog, "Blend Sample", "Blend",
		"Adds a pose sample at a blend-space position",
		.Blend_Sample, true, false, false,
		anim_ports(ain("Pose", ANIM_TYPE_POSE, true)),
		anim_ports(aout("Sample", ANIM_TYPE_BLEND_SAMPLE)),
		anim_cfgs(
			ac_float("threshold", 0),
			ac_float("x", 0),
			ac_float("y", 0),
		))

	anim_def(catalog, "Blend Bool", "Blend",
		"Selects between true and false poses",
		.Blend_Bool, true, false, false,
		anim_ports(
			ain("Condition", ANIM_TYPE_BOOL, true),
			ain("True Pose", ANIM_TYPE_POSE, true),
			ain("False Pose", ANIM_TYPE_POSE, true),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(ac_float("blend_time", 0.1)))

	anim_def(catalog, "Layered Blend", "Blend",
		"Applies an override pose through a bone mask",
		.Layered_Blend, true, false, false,
		anim_ports(
			ain("Base Pose", ANIM_TYPE_POSE, true),
			ain("Override Pose", ANIM_TYPE_POSE, true),
			ain("Mask", ANIM_TYPE_BONE_MASK),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)))

	anim_def(catalog, "Additive Blend", "Blend",
		"Adds a delta pose on top of a base pose",
		.Additive_Blend, true, false, false,
		anim_ports(
			ain("Base Pose", ANIM_TYPE_POSE, true),
			ain("Delta Pose", ANIM_TYPE_POSE, true),
			ain("Mask", ANIM_TYPE_BONE_MASK),
			ain("Alpha", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)))

	anim_def(catalog, "Mirror Pose", "Blend",
		"Mirrors a pose across an axis",
		.Mirror_Pose, true, true, false,
		anim_ports(ain("Pose", ANIM_TYPE_POSE, true)),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(ac_string("axis", "X", ANIM_AXIS_OPTIONS[:])))

	anim_def(catalog, "Pose Blend", "Blend",
		"Blends two poses by an explicit weight",
		.Pose_Blend, true, true, false,
		anim_ports(
			ain("A", ANIM_TYPE_POSE, true),
			ain("B", ANIM_TYPE_POSE, true),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)))

	anim_def(catalog, "Anim Event", "Event",
		"Emits an animation event from the graph",
		.Anim_Event, true, false, false,
		nil,
		anim_ports(aout("Event", ANIM_TYPE_EVENT)),
		anim_cfgs(
			ac_string("name", ""),
			ac_float("time", 0),
			ac_string("kind", "instant", ANIM_EVENT_KIND_OPTIONS[:]),
		))

	anim_def(catalog, "Sync Group", "Sync",
		"Assigns a pose to a phase-sync group",
		.Sync_Group, true, false, false,
		anim_ports(ain("Pose", ANIM_TYPE_POSE, true)),
		anim_ports(aout("Pose", ANIM_TYPE_POSE), aout("Phase", ANIM_TYPE_FLOAT)),
		anim_cfgs(
			ac_string("group", ""),
			ac_bool("leader", true),
			ac_bool("mirror", false),
			ac_float("phase_offset", 0),
		))

	anim_def(catalog, "Sync Phase", "Sync",
		"Reads the normalized phase of a sync group",
		.Sync_Phase, true, false, false,
		nil,
		anim_ports(aout("Phase", ANIM_TYPE_FLOAT)),
		anim_cfgs(ac_string("group", "")))

	anim_def(catalog, "Extract Root Motion", "Root Motion",
		"Extracts the root delta from a pose or clip",
		.Extract_Root_Motion, true, true, false,
		anim_ports(ain("Pose", ANIM_TYPE_POSE, true)),
		anim_ports(
			aout("Root Motion", ANIM_TYPE_ROOT_MOTION),
			aout("Translation", ANIM_TYPE_VEC3),
			aout("Rotation", ANIM_TYPE_QUAT),
		))

	anim_def(catalog, "Scale Root Motion", "Root Motion",
		"Scales a root-motion delta",
		.Scale_Root_Motion, true, true, false,
		anim_ports(ain("Root Motion", ANIM_TYPE_ROOT_MOTION, true)),
		anim_ports(aout("Root Motion", ANIM_TYPE_ROOT_MOTION)),
		anim_cfgs(ac_float("scale", 1)))

	anim_def(catalog, "Apply Root Motion", "Root Motion",
		"Applies a root delta to a pose for extraction/visualization",
		.Apply_Root_Motion, true, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Root Motion", ANIM_TYPE_ROOT_MOTION, true),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)))

	anim_def(catalog, "Get Curve", "Curves",
		"Reads a named animation curve",
		.Get_Curve, true, true, false,
		anim_ports(ain("Pose", ANIM_TYPE_POSE)),
		anim_ports(aout("Value", ANIM_TYPE_FLOAT)),
		anim_cfgs(ac_string("name", ""), ac_float("default", 0)))

	anim_def(catalog, "Set Curve", "Curves",
		"Writes a named curve on the pose channel",
		.Set_Curve, true, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Value", ANIM_TYPE_FLOAT, true),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(ac_string("name", "")))

	anim_def(catalog, "Get Attribute", "Curves",
		"Reads a named animation attribute",
		.Get_Attribute, true, true, false,
		anim_ports(ain("Pose", ANIM_TYPE_POSE)),
		anim_ports(aout("Value", ANIM_TYPE_VARIANT)),
		anim_cfgs(
			ac_string("name", ""),
			ac_string("type", "float", ANIM_ATTRIBUTE_TYPE_OPTIONS[:]),
		))

	anim_def(catalog, "Set Attribute", "Curves",
		"Writes a named attribute on the pose channel",
		.Set_Attribute, true, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Value", ANIM_TYPE_VARIANT, true),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("name", ""),
			ac_string("type", "float", ANIM_ATTRIBUTE_TYPE_OPTIONS[:]),
		))

	anim_def(catalog, "Get Morph Weight", "Morph",
		"Reads a named morph target weight",
		.Get_Morph_Weight, true, true, false,
		anim_ports(ain("Pose", ANIM_TYPE_POSE)),
		anim_ports(aout("Weight", ANIM_TYPE_FLOAT)),
		anim_cfgs(ac_string("name", "")))

	anim_def(catalog, "Set Morph Weight", "Morph",
		"Writes a named morph target weight",
		.Set_Morph_Weight, true, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Weight", ANIM_TYPE_FLOAT, true),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(ac_string("name", "")))

	anim_def(catalog, "Morph Pose", "Morph",
		"Blends morph weights from another pose",
		.Morph_Pose, true, true, false,
		anim_ports(
			ain("Base Pose", ANIM_TYPE_POSE, true),
			ain("Source Pose", ANIM_TYPE_POSE, true),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)))

	anim_def(catalog, "Get Param", "Parameters",
		"Reads a typed animation graph parameter",
		.Get_Param, true, true, false,
		nil,
		anim_ports(aout("Value", ANIM_TYPE_VARIANT)),
		anim_cfgs(
			ac_string("name", "speed"),
			ac_string("type", "float", ANIM_PARAM_TYPE_OPTIONS[:]),
		))

	// --- Rig (Pose Graph) ---------------------------------------------------
	anim_def(catalog, "Pose Input", "Pose",
		"The input pose of a Rig graph",
		.Pose_Input, false, true, false,
		nil,
		anim_ports(aout("Pose", ANIM_TYPE_POSE)))

	anim_def(catalog, "Pose Output", "Pose",
		"The final pose of a Rig graph",
		.Pose_Output, false, true, false,
		anim_ports(ain("Pose", ANIM_TYPE_POSE, true)),
		nil)

	anim_def(catalog, "Bone Pose Get", "Pose",
		"Reads a bone transform from the pose",
		.Bone_Pose_Get, false, true, false,
		nil,
		anim_ports(
			aout("Local Transform", ANIM_TYPE_TRANSFORM),
			aout("World Transform", ANIM_TYPE_TRANSFORM),
		),
		anim_cfgs(ac_string("bone", "")))

	anim_def(catalog, "Bone Pose Set", "Pose",
		"Sets a bone transform in the pose",
		.Bone_Pose_Set, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Transform", ANIM_TYPE_TRANSFORM, true),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("bone", ""),
			ac_string("space", "local", ANIM_BONE_SPACE_OPTIONS[:]),
		))

	anim_def(catalog, "Transform Bone", "Pose",
		"Sets or offsets a bone transform",
		.Transform_Bone, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Offset", ANIM_TYPE_TRANSFORM),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("bone", ""),
			ac_string("space", "local", ANIM_BONE_SPACE_OPTIONS[:]),
			ac_string("mode", "offset", []string{"set", "offset"}),
		))

	anim_def(catalog, "Rotate Bone", "Pose",
		"Rotates a bone by a quaternion",
		.Rotate_Bone, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Rotation", ANIM_TYPE_QUAT, true),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("bone", ""),
			ac_string("space", "local", ANIM_BONE_SPACE_OPTIONS[:]),
		))

	anim_def(catalog, "Translate Bone", "Pose",
		"Translates a bone",
		.Translate_Bone, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Translation", ANIM_TYPE_VEC3),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("bone", ""),
			ac_string("space", "local", ANIM_BONE_SPACE_OPTIONS[:]),
		))

	anim_def(catalog, "Scale Bone", "Pose",
		"Scales a bone",
		.Scale_Bone, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Scale", ANIM_TYPE_VEC3),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(ac_string("bone", "")))

	anim_def(catalog, "Copy Bone", "Pose",
		"Copies one bone's transform onto another",
		.Copy_Bone, false, true, false,
		anim_ports(ain("Pose", ANIM_TYPE_POSE, true)),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("source_bone", ""),
			ac_string("target_bone", ""),
			ac_string("space", "local", ANIM_BONE_SPACE_OPTIONS[:]),
		))

	anim_def(catalog, "Parent Constraint", "Pose",
		"Constrains a bone to a target transform or parent bone",
		.Parent_Constraint, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Target", ANIM_TYPE_TRANSFORM),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("bone", ""),
			ac_string("parent_bone", ""),
		))

	anim_def(catalog, "Bone Mask", "Pose",
		"Defines a bone mask for blending",
		.Bone_Mask, false, true, false,
		nil,
		anim_ports(aout("Mask", ANIM_TYPE_BONE_MASK)),
		anim_cfgs(ac_string("bones", "")))

	anim_def(catalog, "Pose Space Convert", "Pose",
		"Converts a transform between pose spaces",
		.Pose_Space_Convert, false, true, false,
		anim_ports(ain("Value", ANIM_TYPE_TRANSFORM, true)),
		anim_ports(aout("Result", ANIM_TYPE_TRANSFORM)),
		anim_cfgs(
			ac_string("bone", ""),
			ac_string("from_space", "local", ANIM_BONE_GET_SPACE_OPTIONS[:]),
			ac_string("to_space", "component", ANIM_BONE_GET_SPACE_OPTIONS[:]),
		))

	anim_def(catalog, "Make Transform", "Pose",
		"Builds a transform from position, rotation and scale",
		.Make_Transform, true, true, false,
		anim_ports(
			ain("Position", ANIM_TYPE_VEC3),
			ain("Rotation", ANIM_TYPE_QUAT),
			ain("Scale", ANIM_TYPE_VEC3),
		),
		anim_ports(aout("Transform", ANIM_TYPE_TRANSFORM)))

	anim_def(catalog, "Break Transform", "Pose",
		"Splits a transform into position, rotation and scale",
		.Break_Transform, true, true, false,
		anim_ports(ain("Transform", ANIM_TYPE_TRANSFORM, true)),
		anim_ports(
			aout("Position", ANIM_TYPE_VEC3),
			aout("Rotation", ANIM_TYPE_QUAT),
			aout("Scale", ANIM_TYPE_VEC3),
		))

	anim_def(catalog, "Two Bone IK", "IK",
		"Two-bone IK solver for limbs",
		.Two_Bone_IK, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Target", ANIM_TYPE_TRANSFORM, true),
			ain("Pole", ANIM_TYPE_VEC3),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("root_bone", ""),
			ac_string("mid_bone", ""),
			ac_string("end_bone", ""),
			ac_bool("stretch", false),
			ac_float("max_stretch", 1.2),
		))

	anim_def(catalog, "FABRIK", "IK",
		"Chain IK solver with a fixed iteration cap",
		.FABRIK, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Target", ANIM_TYPE_TRANSFORM, true),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("chain", ""),
			ac_int("iterations", 8),
			ac_bool("tip_rotation", false),
		))

	anim_def(catalog, "CCD", "IK",
		"Cyclic-coordinate chain IK solver",
		.CCD, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Target", ANIM_TYPE_TRANSFORM, true),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("chain", ""),
			ac_int("iterations", 8),
			ac_float("tolerance", 0.001),
		))

	anim_def(catalog, "Full Body IK", "IK",
		"Curated GPU full-body IK solver with pins and limits",
		.Full_Body_IK, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("pins", ""),
			ac_int("iterations", 8),
			ac_string("preferred_angles", ""),
			ac_string("joint_limits", ""),
		))

	anim_def(catalog, "Full Body IK (Collision)", "IK",
		"Collision-aware dynamic FBIK; CPU pose VM fallback",
		.Full_Body_IK_Collision, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)))

	anim_def(catalog, "Foot IK", "IK",
		"Two-bone leg IK with an uploaded ground query",
		.Foot_IK, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Ground", ANIM_TYPE_QUERY),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("hip_bone", ""),
			ac_string("pelvis_bone", ""),
			ac_string("foot_bone", ""),
			ac_float("lock_weight", 1),
			ac_bool("pelvis_drop", true),
		))

	anim_def(catalog, "Hand IK", "IK",
		"Two-bone/FABRIK hand IK preset",
		.Hand_IK, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Target", ANIM_TYPE_TRANSFORM, true),
			ain("Pole", ANIM_TYPE_VEC3),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("upper_bone", ""),
			ac_string("lower_bone", ""),
			ac_string("hand_bone", ""),
		))

	anim_def(catalog, "Spline IK", "IK",
		"Fits a bone chain along a spline query",
		.Spline_IK, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Spline", ANIM_TYPE_QUERY),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("chain", ""),
			ac_float("roll", 0),
		))

	anim_def(catalog, "Twist Distribution", "IK",
		"Distributes twist along a bone chain",
		.Twist_Distribution, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("chain", ""),
			ac_string("twist_axis", "X", ANIM_AXIS_OPTIONS[:]),
		))

	anim_def(catalog, "Look At", "Aim",
		"Aims one bone toward a point",
		.Look_At, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Target Position", ANIM_TYPE_VEC3, true),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("bone", ""),
			ac_float("max_angle", 60),
			ac_float("damping", 0.1),
		))

	anim_def(catalog, "Multi Bone Look At", "Aim",
		"Distributes a look-at aim across a bone chain",
		.Multi_Bone_Look_At, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Target Position", ANIM_TYPE_VEC3, true),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("chain", ""),
			ac_float("max_angle", 60),
			ac_float("damping", 0.1),
			ac_float("update_rate", 0),
		))

	anim_def(catalog, "Aim Offset", "Aim",
		"Adds a pitch/yaw aim offset to a bone",
		.Aim_Offset, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Yaw", ANIM_TYPE_FLOAT),
			ain("Pitch", ANIM_TYPE_FLOAT),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("bone", ""),
			ac_float("max_angle", 45),
		))

	anim_def(catalog, "Spring Bone", "Secondary",
		"Substepped spring chain for hair, cloth and tails",
		.Spring_Bone, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("chain", ""),
			ac_float("stiffness", 80),
			ac_float("damping", 12),
			ac_float("gravity", 1),
		))

	anim_def(catalog, "Inertia", "Secondary",
		"Lower-cost lag/jiggle secondary motion",
		.Inertia, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("chain", ""),
			ac_float("amount", 1),
		))

	anim_def(catalog, "Wind", "Secondary",
		"Deterministic wind offset on a bone chain",
		.Wind, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Direction", ANIM_TYPE_VEC3),
			ain("Strength", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(ac_string("chain", "")))

	anim_def(catalog, "Physics Pose", "Secondary",
		"Blends the compact Box3D physics pose set into the pose",
		.Physics_Pose, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_int("body_set", 0),
			ac_string("bone_map", ""),
		))

	anim_def(catalog, "Spline Follow", "Secondary",
		"Places a bone chain along a spline query",
		.Spline_Follow, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Spline", ANIM_TYPE_QUERY),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(ac_string("chain", "")))

	anim_def(catalog, "Line Trace", "Queries",
		"Uploaded CPU line-trace query binding",
		.Line_Trace, false, true, false,
		anim_ports(
			ain("Start", ANIM_TYPE_VEC3),
			ain("End", ANIM_TYPE_VEC3),
		),
		anim_ports(aout("Result", ANIM_TYPE_QUERY)),
		anim_cfgs(ac_string("channel", "")))

	anim_def(catalog, "Sphere Trace", "Queries",
		"Uploaded CPU sphere-trace query binding",
		.Sphere_Trace, false, true, false,
		anim_ports(
			ain("Start", ANIM_TYPE_VEC3),
			ain("End", ANIM_TYPE_VEC3),
			ain("Radius", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Result", ANIM_TYPE_QUERY)),
		anim_cfgs(ac_string("channel", "")))

	anim_def(catalog, "Ground Query", "Queries",
		"Uploaded CPU ground query for Foot IK",
		.Ground_Query, false, true, false,
		nil,
		anim_ports(aout("Result", ANIM_TYPE_QUERY)),
		anim_cfgs(
			ac_string("bone", ""),
			ac_float("height", 1.5),
		))

	anim_def(catalog, "Spline Sample", "Queries",
		"Samples an authored spline through the query ring",
		.Spline_Sample, false, true, false,
		anim_ports(ain("Spline", ANIM_TYPE_QUERY)),
		anim_ports(aout("Transform", ANIM_TYPE_TRANSFORM), aout("Result", ANIM_TYPE_QUERY)),
		anim_cfgs(
			ac_string("spline", ""),
			ac_float("t", 0.5),
		))

	anim_def(catalog, "Socket Transform", "Queries",
		"Reads a socket transform from the pose output",
		.Socket_Transform, false, true, false,
		nil,
		anim_ports(aout("Transform", ANIM_TYPE_TRANSFORM)),
		anim_cfgs(
			ac_string("socket", ""),
			ac_string("space", "world", ANIM_BONE_GET_SPACE_OPTIONS[:]),
		))

	anim_def(catalog, "Bone Transform", "Queries",
		"Reads a bone transform from the pose output",
		.Bone_Transform, false, true, false,
		nil,
		anim_ports(aout("Transform", ANIM_TYPE_TRANSFORM)),
		anim_cfgs(
			ac_string("bone", ""),
			ac_string("space", "world", ANIM_BONE_GET_SPACE_OPTIONS[:]),
		))

	anim_def(catalog, "Anim Param", "Queries",
		"Reads a typed animation parameter in a Rig graph",
		.Anim_Param, false, true, false,
		nil,
		anim_ports(aout("Value", ANIM_TYPE_VARIANT)),
		anim_cfgs(
			ac_string("name", "speed"),
			ac_string("type", "float", ANIM_PARAM_TYPE_OPTIONS[:]),
		))

	anim_def(catalog, "Curve Sample", "Queries",
		"Samples a named curve from the clip or pose",
		.Curve_Sample, false, true, false,
		nil,
		anim_ports(aout("Value", ANIM_TYPE_FLOAT)),
		anim_cfgs(
			ac_string("curve", ""),
			ac_float("default", 0),
		))

	anim_def(catalog, "Joint Limit", "Limits",
		"Clamps a bone to swing and twist limits",
		.Joint_Limit, false, true, false,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Weight", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(
			ac_string("bone", ""),
			ac_float("swing_angle", 45),
			ac_float("twist_angle", 30),
		))

	anim_def(catalog, "Bone Length", "Limits",
		"Reports the posed length of a bone",
		.Bone_Length, false, true, false,
		anim_ports(ain("Pose", ANIM_TYPE_POSE, true)),
		anim_ports(aout("Length", ANIM_TYPE_FLOAT)),
		anim_cfgs(ac_string("bone", "")))

	anim_def(catalog, "Debug Draw", "Limits",
		"Editor overlay debug draw; not available on the runtime path",
		.Debug_Draw, false, true, true,
		anim_ports(
			ain("Pose", ANIM_TYPE_POSE, true),
			ain("Value", ANIM_TYPE_FLOAT),
		),
		anim_ports(aout("Pose", ANIM_TYPE_POSE)),
		anim_cfgs(ac_string("bone", "")))

	// --- Shared parameters, math, logic and vectors -------------------------
	anim_def(catalog, "Float Input", "Input", "A constant float value",
		.Constant_Float, true, true, false,
		nil, anim_ports(aout("Value", ANIM_TYPE_FLOAT)),
		anim_cfgs(ac_float("value", 0)))

	anim_def(catalog, "Boolean Input", "Input", "A constant boolean value",
		.Constant_Bool, true, true, false,
		nil, anim_ports(aout("Value", ANIM_TYPE_BOOL)),
		anim_cfgs(ac_bool("value", false)))

	anim_def(catalog, "Integer Input", "Input", "A constant integer value",
		.Constant_Int, true, true, false,
		nil, anim_ports(aout("Value", ANIM_TYPE_INT)),
		anim_cfgs(ac_int("value", 0)))

	anim_def(catalog, "Vector2 Input", "Input", "A constant two-dimensional vector",
		.Constant_Vec2, true, true, false,
		nil, anim_ports(aout("Value", ANIM_TYPE_VEC2)),
		anim_cfgs(ac_vec2("value", Vec2{})))

	anim_def(catalog, "Vector3 Input", "Input", "A constant three-dimensional vector",
		.Constant_Vec3, true, true, false,
		nil, anim_ports(aout("Value", ANIM_TYPE_VEC3)),
		anim_cfgs(ac_vec3("value", Vec3{})))

	anim_def(catalog, "String Input", "Input", "A constant text value",
		.Constant_String, true, true, false,
		nil, anim_ports(aout("Value", ANIM_TYPE_STRING)),
		anim_cfgs(ac_string("value", "")))

	anim_def(catalog, "Add", "Math", "Adds two floats", .Add, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_FLOAT, true), ain("B", ANIM_TYPE_FLOAT, true)),
		anim_ports(aout("Result", ANIM_TYPE_FLOAT)))
	anim_def(catalog, "Subtract", "Math", "Subtracts B from A", .Subtract, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_FLOAT, true), ain("B", ANIM_TYPE_FLOAT, true)),
		anim_ports(aout("Result", ANIM_TYPE_FLOAT)))
	anim_def(catalog, "Multiply", "Math", "Multiplies two floats", .Multiply, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_FLOAT, true), ain("B", ANIM_TYPE_FLOAT, true)),
		anim_ports(aout("Result", ANIM_TYPE_FLOAT)))
	anim_def(catalog, "Divide", "Math", "Divides A by B", .Divide, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_FLOAT, true), ain("B", ANIM_TYPE_FLOAT, true)),
		anim_ports(aout("Result", ANIM_TYPE_FLOAT)))
	anim_def(catalog, "Negate", "Math", "Negates a float", .Negate, true, true, false,
		anim_ports(ain("Value", ANIM_TYPE_FLOAT, true)),
		anim_ports(aout("Result", ANIM_TYPE_FLOAT)))
	anim_def(catalog, "Abs", "Math", "The absolute value of a float", .Abs, true, true, false,
		anim_ports(ain("Value", ANIM_TYPE_FLOAT, true)),
		anim_ports(aout("Result", ANIM_TYPE_FLOAT)))
	anim_def(catalog, "Clamp", "Math", "Clamps a value to a range", .Clamp, true, true, false,
		anim_ports(
			ain("Value", ANIM_TYPE_FLOAT, true),
			ain("Min", ANIM_TYPE_FLOAT, true),
			ain("Max", ANIM_TYPE_FLOAT, true),
		),
		anim_ports(aout("Result", ANIM_TYPE_FLOAT)))
	anim_def(catalog, "Lerp", "Math", "Interpolates A and B by T", .Lerp, true, true, false,
		anim_ports(
			ain("A", ANIM_TYPE_FLOAT, true),
			ain("B", ANIM_TYPE_FLOAT, true),
			ain("T", ANIM_TYPE_FLOAT, true),
		),
		anim_ports(aout("Result", ANIM_TYPE_FLOAT)))
	anim_def(catalog, "Select", "Logic", "Chooses one of two floats", .Select, true, true, false,
		anim_ports(
			ain("Condition", ANIM_TYPE_BOOL, true),
			ain("True", ANIM_TYPE_FLOAT, true),
			ain("False", ANIM_TYPE_FLOAT, true),
		),
		anim_ports(aout("Result", ANIM_TYPE_FLOAT)))
	anim_def(catalog, "And", "Logic", "True when both inputs are true", .And, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_BOOL, true), ain("B", ANIM_TYPE_BOOL, true)),
		anim_ports(aout("Result", ANIM_TYPE_BOOL)))
	anim_def(catalog, "Or", "Logic", "True when either input is true", .Or, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_BOOL, true), ain("B", ANIM_TYPE_BOOL, true)),
		anim_ports(aout("Result", ANIM_TYPE_BOOL)))
	anim_def(catalog, "Not", "Logic", "Inverts a boolean", .Not, true, true, false,
		anim_ports(ain("Value", ANIM_TYPE_BOOL, true)),
		anim_ports(aout("Result", ANIM_TYPE_BOOL)))
	anim_def(catalog, "Equal", "Logic", "True when both floats are equal", .Equal, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_FLOAT, true), ain("B", ANIM_TYPE_FLOAT, true)),
		anim_ports(aout("Result", ANIM_TYPE_BOOL)))
	anim_def(catalog, "Less", "Logic", "True when A is less than B", .Less, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_FLOAT, true), ain("B", ANIM_TYPE_FLOAT, true)),
		anim_ports(aout("Result", ANIM_TYPE_BOOL)))
	anim_def(catalog, "Greater", "Logic", "True when A is greater than B", .Greater, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_FLOAT, true), ain("B", ANIM_TYPE_FLOAT, true)),
		anim_ports(aout("Result", ANIM_TYPE_BOOL)))

	anim_def(catalog, "Make Vector2", "Vector", "Builds a two-dimensional vector",
		.Make_Vec2, true, true, false,
		anim_ports(ain("X", ANIM_TYPE_FLOAT, true), ain("Y", ANIM_TYPE_FLOAT, true)),
		anim_ports(aout("Vector", ANIM_TYPE_VEC2)))
	anim_def(catalog, "Break Vector2", "Vector", "Splits a two-dimensional vector",
		.Break_Vec2, true, true, false,
		anim_ports(ain("Vector", ANIM_TYPE_VEC2, true)),
		anim_ports(aout("X", ANIM_TYPE_FLOAT), aout("Y", ANIM_TYPE_FLOAT)))
	anim_def(catalog, "Make Vector3", "Vector", "Builds a three-dimensional vector",
		.Make_Vec3, true, true, false,
		anim_ports(
			ain("X", ANIM_TYPE_FLOAT, true),
			ain("Y", ANIM_TYPE_FLOAT, true),
			ain("Z", ANIM_TYPE_FLOAT, true),
		),
		anim_ports(aout("Vector", ANIM_TYPE_VEC3)))
	anim_def(catalog, "Break Vector3", "Vector", "Splits a three-dimensional vector",
		.Break_Vec3, true, true, false,
		anim_ports(ain("Vector", ANIM_TYPE_VEC3, true)),
		anim_ports(
			aout("X", ANIM_TYPE_FLOAT),
			aout("Y", ANIM_TYPE_FLOAT),
			aout("Z", ANIM_TYPE_FLOAT),
		))
	anim_def(catalog, "Vector Add", "Vector", "Adds two vectors",
		.Vector_Add, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_VEC3, true), ain("B", ANIM_TYPE_VEC3, true)),
		anim_ports(aout("Result", ANIM_TYPE_VEC3)))
	anim_def(catalog, "Vector Subtract", "Vector", "Subtracts two vectors",
		.Vector_Subtract, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_VEC3, true), ain("B", ANIM_TYPE_VEC3, true)),
		anim_ports(aout("Result", ANIM_TYPE_VEC3)))
	anim_def(catalog, "Vector Scale", "Vector", "Scales a vector",
		.Vector_Scale, true, true, false,
		anim_ports(ain("Vector", ANIM_TYPE_VEC3, true), ain("Scale", ANIM_TYPE_FLOAT, true)),
		anim_ports(aout("Result", ANIM_TYPE_VEC3)))
	anim_def(catalog, "Dot", "Vector", "The dot product of two vectors",
		.Dot, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_VEC3, true), ain("B", ANIM_TYPE_VEC3, true)),
		anim_ports(aout("Result", ANIM_TYPE_FLOAT)))
	anim_def(catalog, "Cross", "Vector", "The cross product of two vectors",
		.Cross, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_VEC3, true), ain("B", ANIM_TYPE_VEC3, true)),
		anim_ports(aout("Result", ANIM_TYPE_VEC3)))
	anim_def(catalog, "Length", "Vector", "The length of a vector",
		.Length, true, true, false,
		anim_ports(ain("Vector", ANIM_TYPE_VEC3, true)),
		anim_ports(aout("Result", ANIM_TYPE_FLOAT)))
	anim_def(catalog, "Distance", "Vector", "The distance between two vectors",
		.Distance, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_VEC3, true), ain("B", ANIM_TYPE_VEC3, true)),
		anim_ports(aout("Result", ANIM_TYPE_FLOAT)))
	anim_def(catalog, "Normalize", "Vector", "The unit vector",
		.Normalize, true, true, false,
		anim_ports(ain("Vector", ANIM_TYPE_VEC3, true)),
		anim_ports(aout("Result", ANIM_TYPE_VEC3)))

	anim_def(catalog, "Quat Multiply", "Quaternion", "Multiplies two quaternions",
		.Quat_Multiply, true, true, false,
		anim_ports(ain("A", ANIM_TYPE_QUAT, true), ain("B", ANIM_TYPE_QUAT, true)),
		anim_ports(aout("Result", ANIM_TYPE_QUAT)))
	anim_def(catalog, "Quat Slerp", "Quaternion", "Interpolates two quaternions",
		.Quat_Slerp, true, true, false,
		anim_ports(
			ain("A", ANIM_TYPE_QUAT, true),
			ain("B", ANIM_TYPE_QUAT, true),
			ain("T", ANIM_TYPE_FLOAT, true),
		),
		anim_ports(aout("Result", ANIM_TYPE_QUAT)))
	anim_def(catalog, "Euler Angles", "Quaternion", "Builds a quaternion from Euler angles",
		.Euler_Angles, true, true, false,
		anim_ports(
			ain("Roll", ANIM_TYPE_FLOAT, true),
			ain("Pitch", ANIM_TYPE_FLOAT, true),
			ain("Yaw", ANIM_TYPE_FLOAT, true),
		),
		anim_ports(aout("Rotation", ANIM_TYPE_QUAT)))
	anim_def(catalog, "Clamp Angle", "Quaternion", "Clamps an angle to a range",
		.Clamp_Angle, true, true, false,
		anim_ports(
			ain("Angle", ANIM_TYPE_FLOAT, true),
			ain("Min", ANIM_TYPE_FLOAT, true),
			ain("Max", ANIM_TYPE_FLOAT, true),
		),
		anim_ports(aout("Result", ANIM_TYPE_FLOAT)))
}

// anim_config_value converts a catalog config default into the graph value
// union used by the GUI-free document.
anim_config_value :: proc(def: Anim_Config_Def) -> Graph_Value {
	switch def.kind {
	case .Bool:   return Graph_Value(def.bool_value)
	case .Int:    return Graph_Value(def.int_value)
	case .Float:  return Graph_Value(def.float_value)
	case .Vec2:   return Graph_Value(def.vec2_value)
	case .Vec3:   return Graph_Value(def.vec3_value)
	case .String: return Graph_Value(def.string_value)
	}
	return Graph_Value(f32(0))
}

// Graph_Add_Anim_Node adds a node with the catalog's pins and config defaults.
// The editor's CalcUI serializer writes the same rows; this helper lets runtime
// tests and programmatic builders create a document without the UI.
Graph_Add_Anim_Node :: proc(
	graph: ^Graph,
	catalog: ^Anim_Catalog,
	type_name: string,
) -> Graph_Node_ID {
	id := Graph_Add_Node(graph, type_name)
	def := Anim_Catalog_Find(catalog, type_name)
	if def == nil {return id}
	node := Graph_Node_Of(graph, id)
	if node == nil {return id}
	for input in def.inputs {
		Graph_Add_Port(node, Graph_Port_Desc{
			name      = input.name,
			direction = input.direction,
			port_kind = input.kind,
			type      = input.type,
		})
	}
	for output in def.outputs {
		Graph_Add_Port(node, Graph_Port_Desc{
			name      = output.name,
			direction = output.direction,
			port_kind = output.kind,
			type      = output.type,
		})
	}
	for entry in def.config {
		Graph_Set_Config_Value(graph, id, entry.key, anim_config_value(entry))
	}
	return id
}

// Animation_Type_Compatible is the dataflow wiring rule for Animation and Rig
// kinds: exact types match (case-insensitively), `variant` is a wildcard and
// the scalar/vector value kinds keep the blueprint conversion rules. Pose and
// other structural graph types only connect to the same type.
Animation_Type_Compatible :: proc(from_type, to_type: string) -> bool {
	if from_type == "" || to_type == "" {return true}
	if Type_Matches(from_type, to_type) {return true}
	if Type_Matches(from_type, ANIM_TYPE_VARIANT) || Type_Matches(to_type, ANIM_TYPE_VARIANT) {
		return true
	}
	known := proc(t: string) -> bool {
		return Type_Matches(t, TYPE_BOOL) || Type_Matches(t, TYPE_INT) ||
			Type_Matches(t, TYPE_FLOAT) || Type_Matches(t, TYPE_VEC2) ||
			Type_Matches(t, TYPE_VEC3) || Type_Matches(t, TYPE_STRING)
	}
	if known(from_type) && known(to_type) {
		return Can_Convert(from_type, to_type)
	}
	return false
}
