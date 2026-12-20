extends RefCounted
## Procedural low-poly unit meshes. Every unit type is ONE merged mesh; a
## vertex shader animates its parts (legs, weapon arm, shield, horse legs,
## wheels, throwing arm ...) from per-instance custom data, so a whole army is
## a handful of MultiMesh draw calls.
##
## Vertex attributes:
##   CUSTOM0 = (albedo rgb, team mask)   mask 1 -> albedo is multiplied by the team colour
##   CUSTOM1 = (part id, pivot y, pivot z, extra)
## Instance data (see unit_renderer.gd):
##   COLOR  = (team rgb, flags)          flags: +0.5 pose (braced/deployed/lance down), +0.25 leader
##   CUSTOM = (walk phase, attack 0..1, fall 0..2, move amplitude 0..2)
## Models face -Z, stand on y = 0.

const P_BODY := 0
const P_LEG_L := 1
const P_LEG_R := 2
const P_THRUST := 3
const P_SWING := 4
const P_BOW := 5
const P_DRAW := 6
const P_SHIELD := 7
const P_HORSE_F := 8
const P_HORSE_H := 9
const P_MOUNT := 10
const P_DEPLOY := 11
const P_ARM := 12
const P_WHEEL := 13
const P_RAM := 14
const P_LEADER := 15

const SKIN := Color(0.87, 0.68, 0.53)
const STEEL := Color(0.66, 0.68, 0.72)
const DARK_STEEL := Color(0.33, 0.34, 0.38)
const LEATHER := Color(0.42, 0.28, 0.16)
const WOOD := Color(0.5, 0.36, 0.2)
const DARK_WOOD := Color(0.3, 0.2, 0.12)
const CLOTH := Color(0.22, 0.2, 0.2)
const STRAW := Color(0.85, 0.74, 0.42)
const GOLD := Color(0.97, 0.8, 0.22)
const HIDE := Color(0.46, 0.38, 0.28)
const WHITE := Color(1, 1, 1)

const UNIT_SHADER := """
shader_type spatial;
render_mode cull_back, specular_disabled;
varying vec3 v_alb;

vec2 rot2(vec2 yz, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec2(yz.x * c - yz.y * s, yz.x * s + yz.y * c);
}

void vertex() {
	vec4 base = CUSTOM0;
	vec4 pd = CUSTOM1;
	vec4 cd = INSTANCE_CUSTOM;
	float flags = COLOR.a;
	float pose = step(0.45, flags);
	float leader = step(0.2, flags - 0.5 * pose);
	int part = int(pd.x + 0.5);
	vec2 piv = pd.yz;
	float sw = sin(cd.r);
	float pulse = sin(clamp(cd.g, 0.0, 1.0) * 3.14159);
	float amp = min(cd.a, 1.0);
	float gallop = clamp(cd.a - 1.0, 0.0, 1.0);
	float bob = abs(sw) * 0.05 * amp;
	vec3 v = VERTEX;
	vec3 n = NORMAL;
	float a = 0.0;
	vec3 off = vec3(0.0);
	if (part == 0) { off.y = bob; }
	else if (part == 1) { a = sw * 0.7 * amp; }
	else if (part == 2) { a = -sw * 0.7 * amp; }
	else if (part == 3) { a = -pose * 1.2 - pulse * mix(1.1, 0.12, pose); off.z = -pulse * 0.55; off.y = bob; }
	else if (part == 4) { a = -pulse * 1.5; off.y = bob; }
	else if (part == 5) { a = pulse * 0.35; off.y = bob; }
	else if (part == 6) { off.z = pulse * 0.3; off.y = bob; }
	else if (part == 7) { off = vec3(pose * 0.2, pose * 0.08 + bob, -pose * 0.16); }
	else if (part == 8) { a = sw * (0.55 + 0.3 * gallop) * amp; }
	else if (part == 9) { a = -sw * (0.55 + 0.3 * gallop) * amp; }
	else if (part == 10) { off.y = abs(sw) * (0.06 + 0.1 * gallop) * amp; }
	else if (part == 11) { v *= pose; }
	else if (part == 12) { a = -pulse * 1.45; }
	else if (part == 13) { a = -cd.r; }
	else if (part == 14) { off.z = -pulse * 1.1; }
	else if (part == 15) { v *= leader; off.y = bob * leader; }
	if (a != 0.0) {
		v.yz = rot2(v.yz - piv, a) + piv;
		n.yz = rot2(n.yz, a);
	}
	v += off;
	float fall = clamp(cd.b, 0.0, 1.0);
	if (fall > 0.0) {
		float fa = fall * 1.5;
		v.yz = rot2(v.yz, fa);
		n.yz = rot2(n.yz, fa);
		v.y += 0.18 * fall - max(cd.b - 1.0, 0.0) * 1.2;
	}
	VERTEX = v;
	NORMAL = n;
	v_alb = mix(base.rgb, COLOR.rgb * base.rgb, base.a);
}

void fragment() {
	ALBEDO = v_alb;
	ROUGHNESS = 0.85;
}
"""

const BANNER_SHADER := """
shader_type spatial;
render_mode cull_disabled, specular_disabled;
varying vec3 v_alb;

void vertex() {
	vec4 base = CUSTOM0;
	vec4 pd = CUSTOM1;
	vec4 cd = INSTANCE_CUSTOM;   // state (0 steady, 1 wavering, 2 routing), lowered 0..1, phase, veterancy
	vec3 v = VERTEX;
	int part = int(pd.x + 0.5);
	if (part == 1) {
		v.z += sin(TIME * 5.0 + pd.y * 5.0 + cd.b) * 0.22 * pd.y;
		v.y += cos(TIME * 3.7 + pd.y * 4.0 + cd.b) * 0.06 * pd.y;
	} else if (part == 2) {
		v = mix(vec3(0.0), v, step(pd.z - 0.5, cd.a));
	}
	v.y *= mix(1.0, 0.6, cd.g);
	VERTEX = v;
	vec3 team = COLOR.rgb;
	float flash = 0.5 + 0.5 * sin(TIME * 9.0);
	if (cd.r > 1.5) { team = vec3(0.96); }
	else if (cd.r > 0.5) { team = mix(team, vec3(1.0), flash); }
	v_alb = mix(base.rgb, team * base.rgb, base.a);
}

void fragment() {
	ALBEDO = v_alb;
	ROUGHNESS = 0.9;
}
"""

var _st: SurfaceTool


func build(visual: StringName, def: Dictionary) -> ArrayMesh:
	_st = SurfaceTool.new()
	_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_st.set_custom_format(0, SurfaceTool.CUSTOM_RGBA_FLOAT)
	_st.set_custom_format(1, SurfaceTool.CUSTOM_RGBA_FLOAT)
	match visual:
		&"peasant":
			_peasant()
		&"spear":
			_spearman()
		&"sword":
			_swordsman(false)
		&"bow":
			_archer()
		&"crossbow":
			_crossbowman()
		&"light_horse":
			_rider(false)
		&"knight":
			_rider(true)
		&"lord":
			_swordsman(true)
		&"ram":
			_ram(int(def.get("crew", 4)))
		&"mangonel":
			_mangonel(int(def.get("crew", 3)))
		&"cart":
			_cart()
		_:
			if def.get("mounted", false):
				_rider(false)
			elif def.has("ranged"):
				_archer()
			else:
				_spearman()
	var mesh := _st.commit()
	_st = null
	return mesh


func build_banner() -> ArrayMesh:
	_st = SurfaceTool.new()
	_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_st.set_custom_format(0, SurfaceTool.CUSTOM_RGBA_FLOAT)
	_st.set_custom_format(1, SurfaceTool.CUSTOM_RGBA_FLOAT)
	_box(Vector3(0, 2.6, 0), Vector3(0.1, 5.2, 0.1), DARK_WOOD)
	_box(Vector3(0, 5.25, 0), Vector3(0.22, 0.22, 0.22), GOLD)
	# cloth: a strip of quads that waves further from the pole
	var segs := 6
	var w := 2.0
	var top := 5.1
	var bot := 3.7
	for i in segs:
		var u0 := float(i) / segs
		var u1 := float(i + 1) / segs
		var shade := 1.0 if (i & 1) == 0 else 0.86
		var col := Color(shade, shade, shade)
		var a := Vector3(0.05 + u0 * w, top, 0)
		var b := Vector3(0.05 + u1 * w, top, 0)
		var c := Vector3(0.05 + u1 * w, bot + 0.25 * u1, 0)
		var d := Vector3(0.05 + u0 * w, bot + 0.25 * u0, 0)
		_vert(a, Vector3(0, 0, 1), col, 1.0, 1, u0, 0)
		_vert(b, Vector3(0, 0, 1), col, 1.0, 1, u1, 0)
		_vert(c, Vector3(0, 0, 1), col, 1.0, 1, u1, 0)
		_vert(a, Vector3(0, 0, 1), col, 1.0, 1, u0, 0)
		_vert(c, Vector3(0, 0, 1), col, 1.0, 1, u1, 0)
		_vert(d, Vector3(0, 0, 1), col, 1.0, 1, u0, 0)
	# veterancy pips on the pole
	for i in 3:
		_box(Vector3(0, 3.45 - i * 0.3, 0), Vector3(0.34, 0.2, 0.34), GOLD, 0.0, 2, Vector2(0, i + 1))
	var mesh := _st.commit()
	_st = null
	return mesh


static func unit_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = UNIT_SHADER
	var m := ShaderMaterial.new()
	m.shader = sh
	return m


static func banner_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = BANNER_SHADER
	var m := ShaderMaterial.new()
	m.shader = sh
	return m


# --- primitives -------------------------------------------------------------

func _vert(p: Vector3, n: Vector3, col: Color, mask: float, part: int, py: float, pz: float) -> void:
	_st.set_normal(n)
	_st.set_custom(0, Color(col.r, col.g, col.b, mask))
	_st.set_custom(1, Color(float(part), py, pz, 0.0))
	_st.add_vertex(p)


## Flat polygon fan a,b,c,d wound so that it faces away from `inside`.
func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, inside: Vector3, col: Color, mask: float, part: int,
		piv: Vector2) -> void:
	var n := (b - a).cross(c - a).normalized()
	if n.dot(a - inside) < 0.0:
		n = -n
	else:
		var t := b
		b = d
		d = t
	# Godot front faces are clockwise: with n outward, (a, b, c) must satisfy (b-a)x(c-a) = -n
	_vert(a, n, col, mask, part, piv.x, piv.y)
	_vert(b, n, col, mask, part, piv.x, piv.y)
	_vert(c, n, col, mask, part, piv.x, piv.y)
	_vert(a, n, col, mask, part, piv.x, piv.y)
	_vert(c, n, col, mask, part, piv.x, piv.y)
	_vert(d, n, col, mask, part, piv.x, piv.y)


func _box(c: Vector3, size: Vector3, col: Color, mask: float = 0.0, part: int = 0, piv: Vector2 = Vector2.ZERO,
		rot: Basis = Basis.IDENTITY) -> void:
	var h := size * 0.5
	var p: Array[Vector3] = []
	for i in 8:
		var v := Vector3(h.x if (i & 1) else -h.x, h.y if (i & 2) else -h.y, h.z if (i & 4) else -h.z)
		p.append(c + rot * v)
	_quad(p[0], p[1], p[3], p[2], c, col * 0.82, mask, part, piv)   # -z
	_quad(p[4], p[5], p[7], p[6], c, col * 0.9, mask, part, piv)    # +z
	_quad(p[0], p[2], p[6], p[4], c, col * 0.9, mask, part, piv)    # -x
	_quad(p[1], p[3], p[7], p[5], c, col * 0.9, mask, part, piv)    # +x
	_quad(p[2], p[3], p[7], p[6], c, col, mask, part, piv)          # +y
	_quad(p[0], p[1], p[5], p[4], c, col * 0.7, mask, part, piv)    # -y


## Wheel / log: cylinder with its axis along local X.
func _cyl(c: Vector3, radius: float, width: float, col: Color, part: int = 0, piv: Vector2 = Vector2.ZERO,
		rot: Basis = Basis.IDENTITY, sides: int = 8) -> void:
	var hw := width * 0.5
	for i in sides:
		var a0 := TAU * i / sides
		var a1 := TAU * (i + 1) / sides
		var r0 := Vector3(0, cos(a0), sin(a0)) * radius
		var r1 := Vector3(0, cos(a1), sin(a1)) * radius
		var l := Vector3(-hw, 0, 0)
		var r := Vector3(hw, 0, 0)
		var shade := col * (0.8 + 0.2 * (i & 1))
		_quad(c + rot * (l + r0), c + rot * (r + r0), c + rot * (r + r1), c + rot * (l + r1), c, shade, 0.0, part, piv)
		var n := rot * Vector3(1, 0, 0)
		_tri(c + rot * r, c + rot * (r + r0), c + rot * (r + r1), n, col * 0.75, part, piv)
		_tri(c + rot * l, c + rot * (l + r0), c + rot * (l + r1), -n, col * 0.75, part, piv)


func _tri(a: Vector3, b: Vector3, c: Vector3, n: Vector3, col: Color, part: int, piv: Vector2) -> void:
	if (b - a).cross(c - a).dot(n) > 0.0:
		var t := b
		b = c
		c = t
	_vert(a, n, col, 0.0, part, piv.x, piv.y)
	_vert(b, n, col, 0.0, part, piv.x, piv.y)
	_vert(c, n, col, 0.0, part, piv.x, piv.y)


# --- figures ------------------------------------------------------------------

## A man on foot at offset `o`. `anim` false = static crew figure. Returns nothing; parts:
## legs, team-coloured torso, left arm, head. Right arm comes with the weapon.
func _man(o: Vector3, torso_shade: float, sleeve: Color, anim: bool = true, legs: Color = CLOTH, body: int = P_BODY) -> void:
	var ll := P_LEG_L if anim else body
	var lr := P_LEG_R if anim else body
	_box(o + Vector3(-0.15, 0.42, 0), Vector3(0.22, 0.84, 0.26), legs, 0.0, ll, Vector2(o.y + 0.84, o.z))
	_box(o + Vector3(0.15, 0.42, 0), Vector3(0.22, 0.84, 0.26), legs, 0.0, lr, Vector2(o.y + 0.84, o.z))
	_box(o + Vector3(0, 1.2, 0), Vector3(0.64, 0.74, 0.38), Color(torso_shade, torso_shade, torso_shade), 1.0, body)
	_box(o + Vector3(-0.41, 1.2, 0), Vector3(0.17, 0.62, 0.2), sleeve, 0.0, body)
	_box(o + Vector3(0, 1.76, 0), Vector3(0.34, 0.36, 0.34), SKIN, 0.0, body)


func _right_arm(o: Vector3, sleeve: Color, part: int, piv: Vector2) -> void:
	_box(o + Vector3(0.41, 1.2, 0), Vector3(0.17, 0.62, 0.2), sleeve, 0.0, part, piv)


func _helmet(o: Vector3, col: Color, body: int = P_BODY) -> void:
	_box(o + Vector3(0, 1.97, 0), Vector3(0.4, 0.2, 0.4), col, 0.0, body)


func _peasant() -> void:
	var o := Vector3.ZERO
	_man(o, 0.72, Color(0.62, 0.52, 0.38), true, Color(0.4, 0.3, 0.2))
	_box(Vector3(0, 1.08, -0.2), Vector3(0.44, 0.5, 0.04), Color(0.7, 0.62, 0.48))      # apron
	_box(Vector3(0, 1.97, 0), Vector3(0.66, 0.07, 0.66), STRAW)                         # straw hat
	_box(Vector3(0, 2.04, 0), Vector3(0.32, 0.12, 0.32), STRAW)
	var piv := Vector2(1.5, 0.0)
	_right_arm(o, Color(0.62, 0.52, 0.38), P_SWING, piv)
	_box(Vector3(0.44, 1.55, -0.12), Vector3(0.07, 1.1, 0.07), WOOD, 0.0, P_SWING, piv)  # tool haft
	_box(Vector3(0.44, 2.05, -0.26), Vector3(0.08, 0.26, 0.36), DARK_STEEL, 0.0, P_SWING, piv)


func _spearman() -> void:
	var o := Vector3.ZERO
	_man(o, 0.95, Color(0.55, 0.47, 0.36))
	_box(Vector3(0, 1.97, 0), Vector3(0.42, 0.16, 0.42), LEATHER)                       # kettle hat
	_box(Vector3(0, 1.9, 0), Vector3(0.56, 0.05, 0.56), DARK_STEEL)
	var piv := Vector2(1.15, -0.1)
	_right_arm(o, Color(0.55, 0.47, 0.36), P_THRUST, Vector2(1.5, 0.0))
	_box(Vector3(0.46, 1.85, -0.1), Vector3(0.08, 3.3, 0.08), WOOD, 0.0, P_THRUST, piv)
	_box(Vector3(0.46, 3.65, -0.1), Vector3(0.14, 0.42, 0.06), STEEL, 0.0, P_THRUST, piv)


func _swordsman(lord: bool) -> void:
	var o := Vector3.ZERO
	var mail := Color(0.56, 0.58, 0.62)
	_man(o, 1.0, mail, true, DARK_STEEL)
	_helmet(o, GOLD if lord else STEEL)
	_box(Vector3(0, 1.8, -0.18), Vector3(0.3, 0.08, 0.04), DARK_STEEL)                  # visor slit
	var piv := Vector2(1.5, 0.0)
	_right_arm(o, mail, P_SWING, piv)
	_box(Vector3(0.46, 1.7, -0.14), Vector3(0.09, 1.15, 0.05), Color(0.86, 0.88, 0.92), 0.0, P_SWING, piv)
	_box(Vector3(0.46, 1.14, -0.14), Vector3(0.3, 0.07, 0.08), GOLD if lord else DARK_STEEL, 0.0, P_SWING, piv)
	# heater shield on the left, team colours with a pale chief
	_box(Vector3(-0.42, 1.2, -0.26), Vector3(0.62, 0.86, 0.08), WHITE, 1.0, P_SHIELD)
	_box(Vector3(-0.42, 1.52, -0.31), Vector3(0.62, 0.2, 0.03), Color(0.92, 0.9, 0.82), 0.0, P_SHIELD)
	if lord:
		_box(Vector3(0, 2.13, 0), Vector3(0.46, 0.16, 0.46), GOLD, 0.0, P_LEADER)       # crown
		_box(Vector3(0, 2.25, 0), Vector3(0.2, 0.14, 0.2), Color(0.8, 0.1, 0.12), 0.0, P_LEADER)
		_box(Vector3(0, 1.05, 0.27), Vector3(0.78, 1.25, 0.08), Color(1.15, 1.15, 1.15), 1.0, P_LEADER)   # cape
		_box(Vector3(0, 1.62, 0.25), Vector3(0.84, 0.14, 0.14), Color(0.95, 0.93, 0.88), 0.0, P_LEADER)   # ermine
		_box(Vector3(0, 0.95, 0.24), Vector3(0.6, 0.9, 0.05), Color(0.8, 0.8, 0.8), 1.0)  # guard cloak


func _archer() -> void:
	var o := Vector3.ZERO
	var sleeve := Color(0.35, 0.42, 0.26)
	_man(o, 0.85, sleeve, true, Color(0.34, 0.28, 0.2))
	_box(Vector3(0, 1.93, 0.02), Vector3(0.42, 0.22, 0.44), Color(0.3, 0.38, 0.22))     # hood
	_box(Vector3(0.12, 1.3, 0.25), Vector3(0.16, 0.7, 0.14), LEATHER, 0.0, P_BODY, Vector2.ZERO,
		Basis(Vector3(0, 0, 1), 0.35))                                                 # quiver
	_box(Vector3(0.14, 1.72, 0.27), Vector3(0.16, 0.14, 0.12), Color(0.93, 0.9, 0.8))   # fletchings
	var piv := Vector2(1.3, -0.42)
	_box(Vector3(-0.3, 1.42, -0.22), Vector3(0.15, 0.15, 0.5), sleeve, 0.0, P_BOW, piv)   # bow arm
	_box(Vector3(-0.3, 1.35, -0.46), Vector3(0.07, 1.9, 0.07), Color(0.66, 0.5, 0.26), 0.0, P_BOW, piv)
	_box(Vector3(-0.3, 2.3, -0.4), Vector3(0.07, 0.2, 0.12), Color(0.66, 0.5, 0.26), 0.0, P_BOW, piv)
	_box(Vector3(-0.3, 0.4, -0.4), Vector3(0.07, 0.2, 0.12), Color(0.66, 0.5, 0.26), 0.0, P_BOW, piv)
	_box(Vector3(0.36, 1.42, -0.1), Vector3(0.15, 0.15, 0.44), sleeve, 0.0, P_DRAW)       # draw arm


func _crossbowman() -> void:
	var o := Vector3.ZERO
	var sleeve := Color(0.4, 0.38, 0.36)
	_man(o, 0.9, sleeve, true, Color(0.25, 0.25, 0.28))
	_helmet(o, DARK_STEEL)
	_box(Vector3(0, 1.9, 0), Vector3(0.52, 0.05, 0.52), DARK_STEEL)
	var piv := Vector2(1.35, -0.2)
	_box(Vector3(0.3, 1.38, -0.16), Vector3(0.15, 0.15, 0.46), sleeve, 0.0, P_BOW, piv)
	_box(Vector3(-0.3, 1.38, -0.2), Vector3(0.15, 0.15, 0.5), sleeve, 0.0, P_BOW, piv)
	_box(Vector3(0, 1.38, -0.55), Vector3(0.1, 0.1, 0.9), WOOD, 0.0, P_BOW, piv)          # stock
	_box(Vector3(0, 1.4, -0.92), Vector3(0.95, 0.07, 0.09), DARK_STEEL, 0.0, P_BOW, piv)  # prod
	# pavise: appears when planted
	_box(Vector3(0, 0.85, -1.2), Vector3(1.15, 1.7, 0.1), WHITE, 1.0, P_DEPLOY)
	_box(Vector3(0, 0.85, -1.26), Vector3(0.2, 1.7, 0.04), Color(0.92, 0.9, 0.82), 0.0, P_DEPLOY)
	_box(Vector3(0, 0.55, -1.0), Vector3(0.08, 1.2, 0.08), WOOD, 0.0, P_DEPLOY, Vector2.ZERO,
		Basis(Vector3(1, 0, 0), -0.5))


func _horse(o: Vector3, coat: Color, caparison: bool, body: int = P_MOUNT) -> void:
	var dark := coat * 0.6
	for sx: float in [-0.21, 0.21]:
		_box(o + Vector3(sx, 0.47, -0.72), Vector3(0.17, 0.94, 0.19), dark, 0.0, P_HORSE_F, Vector2(o.y + 0.94, o.z - 0.72))
		_box(o + Vector3(sx, 0.47, 0.72), Vector3(0.17, 0.94, 0.19), dark, 0.0, P_HORSE_H, Vector2(o.y + 0.94, o.z + 0.72))
	_box(o + Vector3(0, 1.22, 0), Vector3(0.62, 0.7, 1.95), coat, 0.0, body)
	if caparison:
		_box(o + Vector3(0, 1.14, 0.05), Vector3(0.72, 0.78, 1.7), WHITE, 1.0, body)
		_box(o + Vector3(0, 0.74, 0.05), Vector3(0.74, 0.1, 1.72), Color(0.92, 0.9, 0.82), 0.0, body)
	else:
		_box(o + Vector3(0, 1.5, 0.1), Vector3(0.7, 0.2, 0.8), WHITE, 1.0, body)          # saddle cloth
	_box(o + Vector3(0, 1.78, -1.0), Vector3(0.3, 0.85, 0.38), coat, 0.0, body, Vector2.ZERO, Basis(Vector3(1, 0, 0), -0.55))
	_box(o + Vector3(0, 2.12, -1.42), Vector3(0.27, 0.3, 0.62), coat, 0.0, body)          # head
	_box(o + Vector3(0, 1.95, -1.05), Vector3(0.08, 0.7, 0.3), dark, 0.0, body, Vector2.ZERO, Basis(Vector3(1, 0, 0), -0.55))
	_box(o + Vector3(0, 1.2, 1.05), Vector3(0.12, 0.7, 0.12), dark, 0.0, body, Vector2.ZERO, Basis(Vector3(1, 0, 0), 0.3))


func _rider(heavy: bool) -> void:
	var coat := Color(0.36, 0.33, 0.32) if heavy else Color(0.52, 0.36, 0.22)
	_horse(Vector3.ZERO, coat, heavy)
	var arm := STEEL if heavy else Color(0.5, 0.42, 0.32)
	var b := P_MOUNT
	_box(Vector3(-0.4, 1.45, 0.05), Vector3(0.18, 0.66, 0.24), DARK_STEEL if heavy else CLOTH, 0.0, b)
	_box(Vector3(0.4, 1.45, 0.05), Vector3(0.18, 0.66, 0.24), DARK_STEEL if heavy else CLOTH, 0.0, b)
	_box(Vector3(0, 2.0, 0.08), Vector3(0.6, 0.74, 0.38), WHITE if heavy else Color(0.9, 0.9, 0.9), 1.0, b)
	_box(Vector3(-0.39, 2.0, 0.08), Vector3(0.17, 0.6, 0.2), arm, 0.0, b)
	_box(Vector3(0, 2.56, 0.08), Vector3(0.34, 0.36, 0.34), STEEL if heavy else SKIN, 0.0, b)
	if heavy:
		_box(Vector3(0, 2.78, 0.08), Vector3(0.38, 0.12, 0.38), STEEL, 0.0, b)
		_box(Vector3(0, 3.0, 0.12), Vector3(0.1, 0.36, 0.3), WHITE, 1.0, b)               # crest
		_box(Vector3(-0.46, 2.0, -0.12), Vector3(0.1, 0.8, 0.56), WHITE, 1.0, b)          # shield
	else:
		_box(Vector3(0, 2.76, 0.08), Vector3(0.4, 0.14, 0.4), LEATHER, 0.0, b)
	var piv := Vector2(1.95, -0.1)
	_box(Vector3(0.39, 2.0, 0.08), Vector3(0.17, 0.6, 0.2), arm, 0.0, P_THRUST, Vector2(2.3, 0.08))
	var len := 3.9 if heavy else 3.0
	_box(Vector3(0.46, 1.95 + len * 0.5 - 0.6, -0.1), Vector3(0.09, len, 0.09), WOOD if not heavy else Color(0.85, 0.83, 0.78),
		0.0, P_THRUST, piv)
	_box(Vector3(0.46, 1.35 + len + 0.12, -0.1), Vector3(0.13, 0.36, 0.06), STEEL, 0.0, P_THRUST, piv)
	_box(Vector3(0.46, 1.35 + len - 0.35, 0.14), Vector3(0.04, 0.34, 0.5), WHITE, 1.0, P_THRUST, piv)   # pennon


func _wheel(c: Vector3, r: float, w: float = 0.22) -> void:
	_cyl(c, r, w, DARK_WOOD, P_WHEEL, Vector2(c.y, c.z))
	_box(c, Vector3(w + 0.06, r * 0.5, r * 0.5), DARK_STEEL, 0.0, P_WHEEL, Vector2(c.y, c.z))


func _ram(crew: int) -> void:
	for sx: float in [-0.95, 0.95]:
		_box(Vector3(sx, 0.75, 0), Vector3(0.26, 0.3, 4.6), WOOD)
		for sz: float in [-2.0, 2.0]:
			_box(Vector3(sx, 1.55, sz), Vector3(0.22, 1.6, 0.22), DARK_WOOD)
		for sz: float in [-1.5, 1.5]:
			_wheel(Vector3(sx * 1.2, 0.55, sz), 0.55)
	# hide-covered roof
	_box(Vector3(-0.62, 2.55, 0), Vector3(1.55, 0.14, 4.9), HIDE, 0.0, P_BODY, Vector2.ZERO, Basis(Vector3(0, 0, 1), 0.6))
	_box(Vector3(0.62, 2.55, 0), Vector3(1.55, 0.14, 4.9), HIDE, 0.0, P_BODY, Vector2.ZERO, Basis(Vector3(0, 0, 1), -0.6))
	_box(Vector3(0, 3.02, 0), Vector3(0.34, 0.16, 5.0), WHITE, 1.0)
	_box(Vector3(0, 2.6, -2.48), Vector3(1.5, 0.7, 0.06), WHITE, 1.0)
	# the ram itself
	_cyl(Vector3(0, 1.35, -0.3), 0.3, 5.2, WOOD, P_RAM, Vector2.ZERO, Basis(Vector3(0, 1, 0), PI * 0.5))
	_box(Vector3(0, 1.35, -3.05), Vector3(0.66, 0.66, 0.6), DARK_STEEL, 0.0, P_RAM)
	var spots: Array[Vector3] = [Vector3(-0.5, 0, 1.2), Vector3(0.5, 0, 1.2), Vector3(-0.5, 0, -0.9), Vector3(0.5, 0, -0.9),
		Vector3(-0.5, 0, 0.2), Vector3(0.5, 0, 0.2)]
	for i in mini(crew, spots.size()):
		_man(spots[i], 0.85, LEATHER, false)


func _mangonel(crew: int) -> void:
	for sx: float in [-0.85, 0.85]:
		_box(Vector3(sx, 0.8, 0), Vector3(0.26, 0.3, 3.8), WOOD)
		_box(Vector3(sx, 1.7, -0.5), Vector3(0.24, 1.6, 0.24), DARK_WOOD)
		_box(Vector3(sx, 1.35, 0.15), Vector3(0.16, 1.7, 0.16), DARK_WOOD, 0.0, P_BODY, Vector2.ZERO, Basis(Vector3(1, 0, 0), -0.75))
		for sz: float in [-1.4, 1.4]:
			_wheel(Vector3(sx * 1.25, 0.55, sz), 0.55)
	_box(Vector3(0, 0.8, 1.75), Vector3(1.9, 0.26, 0.26), WOOD)
	_box(Vector3(0, 0.8, -1.75), Vector3(1.9, 0.26, 0.26), WOOD)
	_box(Vector3(0, 2.5, -0.5), Vector3(2.0, 0.3, 0.3), WOOD)
	_box(Vector3(0, 2.72, -0.5), Vector3(1.2, 0.2, 0.34), WHITE, 1.0)
	_box(Vector3(0, 2.2, -0.68), Vector3(1.1, 0.5, 0.05), WHITE, 1.0)
	_cyl(Vector3(0, 1.0, -0.2), 0.22, 1.7, DARK_WOOD)
	# throwing arm, cocked back; swings up and over about the axle
	var piv := Vector2(1.0, -0.2)
	var tilt := Basis(Vector3(1, 0, 0), 0.22)
	_box(Vector3(0, 1.32, 1.25), Vector3(0.2, 0.2, 3.1), WOOD, 0.0, P_ARM, piv, tilt)
	_box(Vector3(0, 1.72, 2.7), Vector3(0.62, 0.3, 0.62), DARK_WOOD, 0.0, P_ARM, piv, tilt)
	_box(Vector3(0, 1.92, 2.72), Vector3(0.4, 0.34, 0.4), Color(0.5, 0.5, 0.5), 0.0, P_ARM, piv, tilt)
	var spots: Array[Vector3] = [Vector3(-1.7, 0, 0.9), Vector3(1.7, 0, 0.9), Vector3(0.4, 0, 3.4), Vector3(-0.6, 0, 3.3)]
	for i in mini(crew, spots.size()):
		_man(spots[i], 0.85, LEATHER, false)


func _cart() -> void:
	_box(Vector3(0, 0.95, 0.5), Vector3(1.4, 0.3, 2.6), WOOD)
	for sx: float in [-0.72, 0.72]:
		_box(Vector3(sx, 1.25, 0.5), Vector3(0.1, 0.4, 2.6), DARK_WOOD)
		_wheel(Vector3(sx * 1.2, 0.7, 0.7), 0.7)
		_box(Vector3(sx * 0.6, 0.95, -1.7), Vector3(0.08, 0.08, 2.0), DARK_WOOD)
	# canvas tilt in team colours, sacks and a barrel
	_box(Vector3(0, 1.75, 0.8), Vector3(1.46, 0.75, 1.9), WHITE, 1.0)
	_box(Vector3(0, 2.16, 0.8), Vector3(1.0, 0.14, 1.9), Color(0.92, 0.9, 0.82))
	_box(Vector3(-0.3, 1.3, -0.5), Vector3(0.5, 0.4, 0.5), Color(0.8, 0.72, 0.55))
	_box(Vector3(0.3, 1.32, -0.45), Vector3(0.44, 0.5, 0.44), DARK_WOOD)
	_horse(Vector3(0, 0, -2.4), Color(0.56, 0.46, 0.34), false, P_MOUNT)
	# driver (upper body)
	_box(Vector3(0, 1.75, -0.55), Vector3(0.56, 0.66, 0.34), Color(0.85, 0.85, 0.85), 1.0)
	_box(Vector3(0, 2.26, -0.55), Vector3(0.32, 0.34, 0.32), SKIN)
	_box(Vector3(0, 2.45, -0.55), Vector3(0.6, 0.06, 0.6), STRAW)
