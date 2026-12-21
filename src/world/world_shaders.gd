extends RefCounted
## Shader sources for the World subsystem (kept in code: no imported assets).

## Shared by every world shader: fog-of-war lookup, cloud shadows, colour helpers.
const COMMON := """
uniform sampler2D fog_a : filter_linear, repeat_disable, hint_default_white;
uniform sampler2D fog_b : filter_linear, repeat_disable, hint_default_white;
uniform float fog_blend = 1.0;
uniform float map_size = 256.0;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable, hint_default_white;

vec3 srgb(vec3 c) { return pow(max(c, vec3(0.0)), vec3(2.2)); }

float fow_sample(vec2 p) {
	vec2 uv = p / map_size;
	return clamp(mix(textureLod(fog_a, uv, 0.0).r, textureLod(fog_b, uv, 0.0).r, clamp(fog_blend, 0.0, 1.0)), 0.0, 1.0);
}

float fow_soft(vec2 p) {
	float o = 1.3;
	float f = fow_sample(p) * 0.4;
	f += fow_sample(p + vec2(o, o)) * 0.15;
	f += fow_sample(p + vec2(-o, o)) * 0.15;
	f += fow_sample(p + vec2(o, -o)) * 0.15;
	f += fow_sample(p + vec2(-o, -o)) * 0.15;
	return f;
}

vec3 fow_apply(vec3 col, float f) {
	float explored = smoothstep(0.04, 0.42, f);
	float vis = smoothstep(0.56, 0.94, f);
	float g = dot(col, vec3(0.3, 0.5, 0.2));
	vec3 dim = mix(vec3(g), col, 0.4) * vec3(0.40, 0.44, 0.52);
	col = mix(dim, col, vis);
	return mix(vec3(0.012, 0.014, 0.02), col, explored);
}

float cloud_shadow(vec2 p) {
	float a = texture(noise_tex, p / 330.0 + TIME * vec2(0.0045, 0.0021)).r;
	float b = texture(noise_tex, p.yx / 190.0 - TIME * vec2(0.0031, 0.0052)).r;
	return mix(0.74, 1.0, smoothstep(0.16, 0.34, a * b + 0.04));
}
"""

const TERRAIN := """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
#include_common
uniform sampler2D height_tex : filter_linear, repeat_disable;
uniform sampler2D type_tex : filter_linear, repeat_disable;
uniform sampler2D road_tex : filter_linear, repeat_disable;
uniform float verts = 129.0;
uniform float water_level = 0.0;
varying vec3 wpos;

float hsample(vec2 p) {
	return textureLod(height_tex, (p * 0.5 + 0.5) / verts, 0.0).r;
}

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = hsample(w.xz);
	VERTEX.y = h;
	wpos = vec3(w.x, h, w.z);
	NORMAL = normalize(vec3(hsample(w.xz - vec2(2.0, 0.0)) - hsample(w.xz + vec2(2.0, 0.0)), 4.0,
		hsample(w.xz - vec2(0.0, 2.0)) - hsample(w.xz + vec2(0.0, 2.0))));
}

void fragment() {
	vec2 p = wpos.xz;
	float n1 = texture(noise_tex, p / 37.0).r;
	float n2 = texture(noise_tex, p.yx / 41.0 + vec2(0.37, 0.11)).r;
	float n3 = texture(noise_tex, p / 9.0 + vec2(0.7, 0.2)).r;
	float n4 = texture(noise_tex, p.yx / 6.3 + vec2(0.13, 0.57)).r;
	float nl = texture(noise_tex, p / 140.0 + vec2(0.21, 0.63)).r;
	float nf = texture(noise_tex, p / 2.3).r;

	vec3 nw = normalize(vec3(hsample(p - vec2(1.0, 0.0)) - hsample(p + vec2(1.0, 0.0)), 2.0,
		hsample(p - vec2(0.0, 1.0)) - hsample(p + vec2(0.0, 1.0))));
	float steep = 1.0 - nw.y;

	vec2 warp = (vec2(n3, n4) - 0.5) * 3.2;
	vec2 o = max(max(-p, p - vec2(map_size)), vec2(0.0));
	float beyond = max(o.x, o.y);
	vec4 ty = texture(type_tex, (p + warp) / map_size) * (1.0 - smoothstep(0.0, 5.0, beyond));
	float road = texture(road_tex, (p + warp * 0.35) / map_size).r;

	// meadow: two greens, sun-bleached patches, darker in hollows
	vec3 grass = mix(srgb(vec3(0.30, 0.43, 0.15)), srgb(vec3(0.39, 0.51, 0.18)), smoothstep(0.2, 0.8, n1 * 0.6 + n2 * 0.4));
	grass = mix(grass, srgb(vec3(0.55, 0.55, 0.24)), smoothstep(0.45, 0.8, nl) * 0.45);
	grass *= 0.9 + 0.2 * nf;
	grass *= 0.9 + 0.035 * clamp(wpos.y - 3.0, -3.0, 6.0);
	vec3 col = mix(grass, srgb(vec3(0.17, 0.24, 0.10)) * (0.8 + 0.4 * n3), smoothstep(0.2, 0.75, ty.b) * 0.85);

	// mud near water
	vec3 mud = mix(srgb(vec3(0.33, 0.27, 0.17)), srgb(vec3(0.43, 0.36, 0.22)), n3);
	col = mix(col, mud, smoothstep(0.3, 0.75, ty.r + (n4 - 0.5) * 0.3) * 0.85);

	// dirt roads with ragged edges and a paler worn centre
	float rmask = smoothstep(0.30, 0.55, road + (n3 - 0.5) * 0.35);
	vec3 dirt = mix(srgb(vec3(0.43, 0.32, 0.19)), srgb(vec3(0.62, 0.50, 0.32)), smoothstep(0.45, 0.95, road + (n4 - 0.5) * 0.3));
	dirt *= 0.88 + 0.24 * nf;
	col = mix(col, dirt, rmask);

	// rock on cliffs / boulder ground, with strata
	float rock_m = max(smoothstep(0.35, 0.7, ty.g), smoothstep(0.13, 0.26, steep + (n3 - 0.5) * 0.08));
	float strata = sin(wpos.y * 3.1 + n1 * 5.0 + n3 * 2.0) * 0.5 + 0.5;
	vec3 rock = mix(srgb(vec3(0.34, 0.31, 0.29)), srgb(vec3(0.56, 0.52, 0.46)), strata * 0.6 + n4 * 0.4);
	rock = mix(rock, srgb(vec3(0.44, 0.46, 0.32)), smoothstep(0.6, 0.9, n2) * (1.0 - smoothstep(0.1, 0.3, steep)) * 0.5);
	col = mix(col, rock, rock_m);

	// river bed and wet banks
	float under = smoothstep(water_level + 0.30, water_level - 0.10, wpos.y);
	vec3 bed = mix(srgb(vec3(0.60, 0.54, 0.38)), srgb(vec3(0.33, 0.33, 0.25)), smoothstep(water_level - 0.1, water_level - 1.0, wpos.y));
	bed *= 0.85 + 0.3 * n4;
	col = mix(col, bed, under);
	col *= mix(1.0, 0.78, smoothstep(water_level + 0.5, water_level + 0.05, wpos.y) * (1.0 - under));

	// scorched ground where trees burned
	col = mix(col, srgb(vec3(0.09, 0.08, 0.07)) * (0.7 + 0.6 * n3), smoothstep(0.15, 0.6, ty.a) * 0.85);

	col *= cloud_shadow(p);
	float fw = fow_soft(p);
	col = fow_apply(col, fw);

	// beyond the map edge everything dissolves into haze
	float outside = smoothstep(2.0, 30.0, beyond + (n1 - 0.5) * 6.0);
	vec3 haze = srgb(vec3(0.32, 0.35, 0.39)) * mix(0.55, 1.0, smoothstep(0.04, 0.42, fw));
	ALBEDO = mix(col, vec3(0.0), outside);
	EMISSION = haze * outside;
	nw = normalize(nw + vec3(n3 - 0.5, 0.0, n4 - 0.5) * 0.22 * (0.4 + rock_m));
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	ROUGHNESS = mix(0.95, 0.75, under);
	SPECULAR = 0.12;
}
"""

const WATER := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, specular_schlick_ggx;
#include_common
uniform sampler2D height_tex : filter_linear, repeat_disable;
uniform sampler2D flow_tex : filter_linear, repeat_disable;
uniform float verts = 129.0;
uniform float water_level = 0.0;
uniform float flow_along_z = 0.0;
varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float wave(vec2 uv) {
	return texture(noise_tex, uv).r;
}

void fragment() {
	vec2 p = wpos.xz;
	float h = textureLod(height_tex, (p * 0.5 + 0.5) / verts, 0.0).r;
	float depth = water_level - h;
	if (depth < -0.03) {
		discard;
	}
	float along = mix(p.x, p.y, flow_along_z) / map_size;
	vec2 fl = texture(flow_tex, vec2(along, 0.5)).rg * 2.0 - 1.0;
	float shallow = 1.0 - smoothstep(0.15, 0.9, depth);
	float speed = mix(2.2, 3.4, shallow);
	float ph0 = fract(TIME * 0.22);
	float ph1 = fract(TIME * 0.22 + 0.5);
	float wmix = abs(1.0 - 2.0 * ph0);
	vec2 base = p / 6.5;
	vec2 uv0 = base - fl * ph0 * speed * 0.35;
	vec2 uv1 = base - fl * ph1 * speed * 0.35 + vec2(0.37, 0.61);
	float e = 0.035;
	float a0 = mix(wave(uv0), wave(uv1), wmix);
	float ax = mix(wave(uv0 + vec2(e, 0.0)), wave(uv1 + vec2(e, 0.0)), wmix);
	float az = mix(wave(uv0 + vec2(0.0, e)), wave(uv1 + vec2(0.0, e)), wmix);
	float fine = mix(wave(uv0 * 3.1), wave(uv1 * 3.1), wmix);
	vec3 nw = normalize(vec3((a0 - ax) * 1.6, 1.0, (a0 - az) * 1.6));

	vec3 shallow_col = srgb(vec3(0.36, 0.55, 0.50));
	vec3 deep_col = srgb(vec3(0.09, 0.25, 0.33));
	vec3 col = mix(shallow_col, deep_col, smoothstep(0.1, 1.1, depth));
	col += (a0 - 0.5) * 0.05;
	// foam along the shore and broken water over the fords
	float foam = smoothstep(0.16, 0.02, depth) * smoothstep(0.35, 0.6, fine + a0 * 0.3);
	foam += shallow * smoothstep(0.05, 0.3, depth) * smoothstep(0.62, 0.78, fine) * 0.55;
	col = mix(col, vec3(0.85, 0.9, 0.9), clamp(foam, 0.0, 1.0) * 0.8);
	float alpha = smoothstep(-0.03, 0.10, depth) * mix(0.5, 0.92, smoothstep(0.05, 1.0, depth));
	alpha = max(alpha, clamp(foam, 0.0, 1.0) * 0.7 * smoothstep(-0.03, 0.03, depth));

	col *= cloud_shadow(p);
	float f = fow_soft(p);
	col = fow_apply(col, f);
	vec2 o = max(max(-p, p - vec2(map_size)), vec2(0.0));
	float outside = smoothstep(2.0, 30.0, max(o.x, o.y));
	ALBEDO = mix(col, vec3(0.0), outside);
	EMISSION = srgb(vec3(0.32, 0.35, 0.39)) * outside;
	ALPHA = mix(alpha, 1.0, outside * step(0.0, depth));
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	float lit = smoothstep(0.56, 0.94, f);
	ROUGHNESS = mix(0.6, 0.14, lit);
	SPECULAR = 0.55 * lit;
}
"""

## Trees, stumps, rocks, grass tufts and flowers. COLOR.a = sway weight, UV.x = foliage flag,
## INSTANCE_CUSTOM = (wind phase, burn 0..1, 0, 0).
const FOLIAGE := """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, CULL_MODE, diffuse_burley, specular_schlick_ggx, world_vertex_coords;
#include_common
uniform float wind_strength = 1.0;
varying float v_fow;
varying float v_burn;
varying float v_fol;
varying vec2 v_xz;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	float phase = INSTANCE_CUSTOM.r * 6.2831 + origin.x * 0.13 + origin.z * 0.17;
	float sway = COLOR.a * COLOR.a;
	float gust = 0.6 + 0.4 * sin(TIME * 0.35 + origin.x * 0.021 + origin.z * 0.017);
	vec2 wind = vec2(sin(TIME * 1.35 + phase), cos(TIME * 1.1 + phase * 1.3)) * 0.07 + vec2(0.10, 0.04) * sin(TIME * 0.7 + phase * 0.5);
	VERTEX.xz += wind * sway * gust * wind_strength * (1.0 + (VERTEX.y - origin.y) * 0.12);
	v_burn = INSTANCE_CUSTOM.g;
	v_fol = UV.x;
	VERTEX.xz = mix(VERTEX.xz, origin.xz, v_burn * v_fol * 0.45);
	VERTEX.y = mix(VERTEX.y, origin.y + 1.5, v_burn * v_fol * 0.2);
	v_fow = fow_sample(origin.xz);
	v_xz = VERTEX.xz;
}

void fragment() {
	vec3 col = srgb(COLOR.rgb);
	float flick = texture(noise_tex, v_xz * 0.9 + vec2(TIME * 0.9, TIME * 1.7)).r;
	vec3 ember = mix(srgb(vec3(0.95, 0.42, 0.08)), srgb(vec3(0.07, 0.06, 0.05)), smoothstep(0.25, 0.95, v_burn + (flick - 0.5) * 0.3));
	float bm = smoothstep(0.0, 0.25, v_burn);
	col = mix(col, mix(srgb(vec3(0.07, 0.06, 0.05)), ember, v_fol), bm);
	col *= cloud_shadow(v_xz);
	float vis = smoothstep(0.56, 0.94, v_fow);
	ALBEDO = fow_apply(col, v_fow);
	EMISSION = srgb(vec3(1.0, 0.38, 0.06)) * bm * v_fol * (1.0 - smoothstep(0.5, 1.0, v_burn)) * (0.5 + flick) * 1.6 * vis;
	ROUGHNESS = 0.92;
	SPECULAR = 0.08;
	BACKLIGHT = vec3(0.10, 0.14, 0.03) * v_fol * vis * (1.0 - bm);
}
"""

## Fallback flames (used when the VFX system provides no fire handle). Billboarded quads.
const FLAME := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable, hint_default_white;
varying float v_seed;

void vertex() {
	v_seed = INSTANCE_CUSTOM.g;
	float s = INSTANCE_CUSTOM.r;
	vec3 centre = MODEL_MATRIX[3].xyz;
	vec3 right = normalize(vec3(INV_VIEW_MATRIX[0].x, 0.0, INV_VIEW_MATRIX[0].z));
	vec3 wp = centre + right * VERTEX.x * s * 1.5 + vec3(0.0, 1.0, 0.0) * VERTEX.y * s * 2.2;
	// pull the sprite toward the camera so the canopy does not swallow it
	wp += normalize(CAMERA_POSITION_WORLD - wp) * 2.4;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(wp, 1.0);
}

void fragment() {
	vec2 uv = UV;
	float t = TIME * 1.6 + v_seed * 7.0;
	float n = texture(noise_tex, vec2(uv.x * 0.5 + v_seed, uv.y * 0.6 + t * 0.55)).r;
	float n2 = texture(noise_tex, vec2(uv.x * 1.3 - v_seed, uv.y * 1.1 + t * 0.9)).r;
	float y = 1.0 - uv.y;
	float width = mix(0.46, 0.05, y) * (0.75 + n * 0.6);
	float shape = smoothstep(width, width * 0.35, abs(uv.x - 0.5 + (n2 - 0.5) * 0.25 * y));
	shape *= smoothstep(1.0, 0.55, y + n2 * 0.35) * smoothstep(0.0, 0.08, y);
	vec3 col = mix(vec3(1.0, 0.25, 0.03), vec3(1.0, 0.85, 0.35), smoothstep(0.3, 0.9, shape * (1.0 - y * 0.6)));
	ALBEDO = col * shape * 1.5;
}
"""

## A handful of birds wheeling over the map. INSTANCE_CUSTOM = (orbit radius / 100, phase, speed, flap phase).
const BIRDS := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, world_vertex_coords;
void vertex() {
	vec3 centre = MODEL_MATRIX[3].xyz;
	float r = INSTANCE_CUSTOM.r * 100.0;
	float ang = INSTANCE_CUSTOM.g * 6.2831 + TIME * INSTANCE_CUSTOM.b;
	vec3 local = VERTEX - centre;
	local.y += abs(local.x) * sin(TIME * 7.0 + INSTANCE_CUSTOM.a * 6.2831) * 0.7;
	float c = cos(ang);
	float s = sin(ang);
	vec3 fwd = vec3(-s, 0.0, c);
	vec3 right = vec3(c, 0.0, s);
	vec3 pos = centre + vec3(c, 0.0, s) * r + right * local.x + fwd * local.z + vec3(0.0, local.y + sin(ang * 3.0) * 1.5, 0.0);
	VERTEX = pos;
}
void fragment() {
	ALBEDO = vec3(0.04, 0.04, 0.05);
}
"""


static func make(src: String, cull: String = "cull_back") -> Shader:
	var sh := Shader.new()
	sh.code = src.replace("#include_common", COMMON).replace("CULL_MODE", cull)
	return sh
