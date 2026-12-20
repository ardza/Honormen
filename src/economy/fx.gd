extends RefCounted
## Small self-contained particle helpers (chimney smoke, fallback flames) so the
## economy visuals work even when the VFX system offers nothing.

const Mats := preload("res://src/economy/eco_materials.gd")


static func _quad(size: float) -> QuadMesh:
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	q.material = Mats.particle()
	return q


static func make_smoke(strength: float = 1.0) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.name = "Smoke"
	p.amount = int(10 * strength) + 4
	p.lifetime = 3.2
	p.mesh = _quad(0.7)
	p.direction = Vector3(0.15, 1, 0.05)
	p.spread = 12.0
	p.gravity = Vector3(0.25, 0.35, 0)
	p.initial_velocity_min = 0.6
	p.initial_velocity_max = 1.1
	p.scale_amount_min = 0.5 * strength
	p.scale_amount_max = 1.0 * strength
	var curve := Curve.new()
	curve.add_point(Vector2(0, 0.35))
	curve.add_point(Vector2(1, 1.6))
	p.scale_amount_curve = curve
	var g := Gradient.new()
	g.set_color(0, Color(0.25, 0.24, 0.23, 0.0))
	g.add_point(0.15, Color(0.3, 0.29, 0.28, 0.5))
	g.set_color(g.get_point_count() - 1, Color(0.55, 0.55, 0.55, 0.0))
	p.color_ramp = g
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p


## Fallback fire: flames + dark smoke + flickerless warm light, sized to a footprint.
static func make_fire(extents: Vector3) -> Node3D:
	var root := Node3D.new()
	root.name = "FireFallback"
	var area := maxf(1.0, extents.x * extents.z)
	var f := CPUParticles3D.new()
	f.amount = clampi(int(30 * area), 24, 160)
	f.lifetime = 0.9
	f.mesh = _quad(0.75)
	f.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	f.emission_box_extents = Vector3(extents.x, extents.y * 0.5, extents.z)
	f.position.y = extents.y * 0.6
	f.direction = Vector3.UP
	f.spread = 18.0
	f.gravity = Vector3(0, 2.5, 0)
	f.initial_velocity_min = 0.8
	f.initial_velocity_max = 2.0
	f.scale_amount_min = 0.6
	f.scale_amount_max = 1.5
	var fc := Curve.new()
	fc.add_point(Vector2(0, 1.0))
	fc.add_point(Vector2(1, 0.15))
	f.scale_amount_curve = fc
	var g := Gradient.new()
	g.set_color(0, Color(1.0, 0.9, 0.45, 0.95))
	g.add_point(0.4, Color(1.0, 0.5, 0.1, 0.85))
	g.set_color(g.get_point_count() - 1, Color(0.5, 0.08, 0.02, 0.0))
	f.color_ramp = g
	f.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(f)
	var s := make_smoke(1.6 + area * 0.15)
	s.position.y = extents.y * 1.2
	s.amount = clampi(int(8 * area), 8, 40)
	s.lifetime = 4.5
	s.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	s.emission_box_extents = Vector3(extents.x * 0.6, 0.2, extents.z * 0.6)
	var sg := Gradient.new()
	sg.set_color(0, Color(0.08, 0.07, 0.06, 0.0))
	sg.add_point(0.2, Color(0.1, 0.09, 0.08, 0.7))
	sg.set_color(sg.get_point_count() - 1, Color(0.3, 0.3, 0.3, 0.0))
	s.color_ramp = sg
	root.add_child(s)
	var l := OmniLight3D.new()
	l.light_color = Color(1.0, 0.55, 0.2)
	l.light_energy = 2.5
	l.omni_range = 6.0 + maxf(extents.x, extents.z) * 2.0
	l.position.y = extents.y + 1.0
	root.add_child(l)
	return root
