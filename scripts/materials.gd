class_name Materials
extends RefCounted
## Shared, cached materials so the hundreds of small meshes making up the yard
## and its vehicles batch well and look consistent.

static var _cache: Dictionary = {}


static func solid(color: Color, roughness: float = 0.6, metallic: float = 0.0) -> StandardMaterial3D:
	var key := "s:%s:%.2f:%.2f" % [color.to_html(), roughness, metallic]
	if _cache.has(key):
		return _cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = metallic
	_cache[key] = m
	return m


static func emissive(color: Color, energy: float = 2.0) -> StandardMaterial3D:
	var key := "e:%s:%.2f" % [color.to_html(), energy]
	if _cache.has(key):
		return _cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	m.roughness = 0.4
	_cache[key] = m
	return m


static func glass() -> StandardMaterial3D:
	if _cache.has("glass"):
		return _cache["glass"]
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.55, 0.75, 0.9, 0.85)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.metallic = 0.6
	m.roughness = 0.05
	m.emission_enabled = true
	m.emission = Color(0.2, 0.3, 0.4)
	m.emission_energy_multiplier = 0.3
	_cache["glass"] = m
	return m


static func steel() -> StandardMaterial3D:
	return solid(Color(0.62, 0.63, 0.66), 0.3, 0.95)


static func dark_metal() -> StandardMaterial3D:
	return solid(Color(0.13, 0.13, 0.14), 0.55, 0.6)


static func rubber() -> StandardMaterial3D:
	return solid(Color(0.08, 0.08, 0.08), 0.9, 0.0)


static func wood() -> StandardMaterial3D:
	return _noisy("wood", Color(0.36, 0.27, 0.19), Color(0.25, 0.18, 0.12), 0.95, 3.0)


static func ballast() -> StandardMaterial3D:
	return _noisy("ballast", Color(0.52, 0.49, 0.45), Color(0.34, 0.32, 0.30), 1.0, 12.0)


static func grass() -> StandardMaterial3D:
	return _noisy("grass", Color(0.32, 0.46, 0.22), Color(0.22, 0.33, 0.15), 1.0, 0.35)


static func concrete() -> StandardMaterial3D:
	return _noisy("concrete", Color(0.6, 0.6, 0.58), Color(0.5, 0.5, 0.48), 0.9, 2.0)


## A triplanar material whose albedo is modulated by a noise texture, so large
## surfaces don't read as flat colour.
static func _noisy(key: String, light: Color, dark: Color, roughness: float, scale: float) -> StandardMaterial3D:
	if _cache.has(key):
		return _cache[key]
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.02 * scale
	noise.fractal_octaves = 4
	var tex := NoiseTexture2D.new()
	tex.noise = noise
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	var grad := Gradient.new()
	grad.set_color(0, dark)
	grad.set_color(1, light)
	tex.color_ramp = grad
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.uv1_triplanar = true
	m.uv1_scale = Vector3.ONE * 0.5
	m.roughness = roughness
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_cache[key] = m
	return m


## Soft radial sprite used for smoke and sparks.
static func soft_particle(tint: Color) -> StandardMaterial3D:
	var key := "p:" + tint.to_html()
	if _cache.has(key):
		return _cache[key]
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.width = 64
	tex.height = 64
	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	m.albedo_texture = tex
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	m.no_depth_test = false
	_cache[key] = m
	return m
