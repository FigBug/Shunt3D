class_name MeshBaker
extends RefCounted
## Collects primitive parts (boxes, cylinders, spheres) with transforms and
## materials, then bakes them into a single ArrayMesh with one surface per
## material. Keeps the object count (and shadow-pass cost) low for vehicles
## and yard furniture made of many small pieces.

var _parts: Array = []   # [Mesh, Transform3D, Material]


func add(mesh: Mesh, xform: Transform3D, mat: Material) -> void:
	_parts.append([mesh, xform, mat])


func box(size: Vector3, pos: Vector3, mat: Material, basis: Basis = Basis.IDENTITY) -> void:
	var m := BoxMesh.new()
	m.size = size
	add(m, Transform3D(basis, pos), mat)


func cylinder(radius: float, height: float, pos: Vector3, mat: Material, axis: Vector3 = Vector3.UP, segments: int = 16) -> void:
	var m := CylinderMesh.new()
	m.top_radius = radius
	m.bottom_radius = radius
	m.height = height
	m.radial_segments = segments
	m.rings = 1
	var b := Basis.IDENTITY
	if axis == Vector3.RIGHT:
		b = Basis(Vector3.BACK, PI * 0.5)
	elif axis == Vector3.BACK:
		b = Basis(Vector3.RIGHT, PI * 0.5)
	add(m, Transform3D(b, pos), mat)


func sphere(radius: float, pos: Vector3, mat: Material, scale: Vector3 = Vector3.ONE) -> void:
	var m := SphereMesh.new()
	m.radius = radius
	m.height = radius * 2.0
	m.radial_segments = 16
	m.rings = 8
	add(m, Transform3D(Basis.IDENTITY.scaled(scale), pos), mat)


## Bake everything added so far into one mesh.
func bake() -> ArrayMesh:
	var by_mat: Dictionary = {}
	var order: Array = []
	for part in _parts:
		var mat: Material = part[2]
		if not by_mat.has(mat):
			by_mat[mat] = []
			order.append(mat)
		by_mat[mat].append(part)
	var out := ArrayMesh.new()
	for mat in order:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for part in by_mat[mat]:
			st.append_from(part[0], 0, part[1])
		st.index()
		out = st.commit(out)
		out.surface_set_material(out.get_surface_count() - 1, mat)
	_parts.clear()
	return out


## Bake into a MeshInstance3D under `parent`.
func commit(parent: Node3D, name: String = "Baked", cast_shadow: bool = true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = name
	mi.mesh = bake()
	if not cast_shadow:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi
