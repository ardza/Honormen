extends RefCounted
## Shared materials for economy visuals. One ShaderMaterial serves every building
## (per-instance uniforms drive construction reveal, damage holes and scorching).

const BUILDING_SHADER := """
shader_type spatial;
render_mode cull_disabled;

instance uniform float reveal_y = 1000.0;
instance uniform float damage = 0.0;
instance uniform float scorch = 0.0;

varying vec3 lpos;
varying vec3 wpos;

float hash3(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.1, 0.17, 0.23));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash3(i), hash3(i + vec3(1, 0, 0)), f.x),
			mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), f.x),
			mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void vertex() {
	lpos = VERTEX;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (lpos.y > reveal_y) {
		discard;
	}
	// Missing planks / stones: chunky cells knocked out, more of them higher up.
	if (damage > 0.01) {
		vec3 cell = floor(lpos * vec3(1.9, 1.5, 1.9) + vec3(0.37, 0.11, 0.53));
		float hole = damage * 0.55 * smoothstep(0.3, 2.2, lpos.y);
		if (hash3(cell) < hole) {
			discard;
		}
	}
	vec3 col = COLOR.rgb;
	float n = vnoise(wpos * 2.6) * 0.6 + vnoise(wpos * 9.0) * 0.4;
	col *= 0.84 + 0.3 * n;
	float s = clamp(max(scorch, damage * 0.5) * (0.35 + 1.1 * vnoise(wpos * 1.3 + vec3(3.1))), 0.0, 1.0);
	col = mix(col, vec3(0.035, 0.03, 0.028), s * 0.9);
	// fresh-cut edge while the building is rising
	float edge = smoothstep(0.35, 0.0, reveal_y - lpos.y);
	col = mix(col, vec3(0.62, 0.47, 0.27), edge * 0.6);
	float glow = (1.0 - COLOR.a) * (1.0 - s);
	ALBEDO = col * (1.0 - glow * 0.5);
	EMISSION = COLOR.rgb * glow * 2.2;
	ROUGHNESS = 0.93;
	SPECULAR = 0.15;
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
}
"""

static var _building: ShaderMaterial
static var _ghost: StandardMaterial3D
static var _scaffold: StandardMaterial3D
static var _ring: StandardMaterial3D
static var _particle: StandardMaterial3D


static func building() -> ShaderMaterial:
	if _building == null:
		var sh := Shader.new()
		sh.code = BUILDING_SHADER
		_building = ShaderMaterial.new()
		_building.shader = sh
	return _building


## Translucent untextured material for placement ghosts (each ghost gets its own copy to tint).
static func ghost() -> StandardMaterial3D:
	if _ghost == null:
		_ghost = StandardMaterial3D.new()
		_ghost.albedo_color = Color(0.75, 0.95, 0.75, 0.55)
		_ghost.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_ghost.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		_ghost.cull_mode = BaseMaterial3D.CULL_DISABLED
		_ghost.roughness = 1.0
	return _ghost.duplicate()


static func scaffold() -> StandardMaterial3D:
	if _scaffold == null:
		_scaffold = StandardMaterial3D.new()
		_scaffold.vertex_color_use_as_albedo = true
		_scaffold.cull_mode = BaseMaterial3D.CULL_DISABLED
		_scaffold.roughness = 1.0
	return _scaffold


static func ring(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = false
	return m


static func particle() -> StandardMaterial3D:
	if _particle == null:
		_particle = StandardMaterial3D.new()
		_particle.vertex_color_use_as_albedo = true
		_particle.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_particle.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_particle.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		_particle.billboard_keep_scale = true
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.set_color(1, Color(1, 1, 1, 0))
		var tex := GradientTexture2D.new()
		tex.gradient = g
		tex.fill = GradientTexture2D.FILL_RADIAL
		tex.fill_from = Vector2(0.5, 0.5)
		tex.fill_to = Vector2(0.5, 0.0)
		tex.width = 32
		tex.height = 32
		_particle.albedo_texture = tex
	return _particle
