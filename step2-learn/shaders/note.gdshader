// Glowing, rounded note tiles and light beams for the falling notes.
// One quad per instance (MultiMesh). INSTANCE_CUSTOM:
//   x = width of the shape in metres, y = height in metres,
//   z = mode (0 = tile, 1 = light beam, 2 = hit burst, 3 = flame, 4 = frame of the next key), w = strength 0..1.
// The quad is larger than the shape by MARGIN on every side so the glow fits.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, shadows_disabled;

const float MARGIN = 0.014;

uniform int style = 0;      // 0 neon, 1 solid, 2 outline, 3 glass (NoteHighway.STYLE_*)
uniform float glow_amount = 1.0;

varying vec4 custom;
varying vec4 tint;
varying float seed;

void vertex() {
	custom = INSTANCE_CUSTOM;
	tint = COLOR;
	seed = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).x * 37.0 + (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).z * 91.0;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float sd_round_box(vec2 p, vec2 half_size, float r) {
	vec2 q = abs(p) - half_size + vec2(r);
	return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

void fragment() {
	vec2 size = custom.xy;
	float mode = custom.z;
	float strength = custom.w;
	vec2 full = size + vec2(2.0 * MARGIN);
	// UV.y = 0 at the top in Godot's QuadMesh: flip so +y is up.
	vec2 p = (vec2(UV.x, 1.0 - UV.y) - 0.5) * full;
	vec3 col = tint.rgb;
	float a = 0.0;
	vec3 outc = col;

	if (mode < 0.5) {
		// Tile: rounded rectangle, bright rim, soft outer glow.
		float r = min(0.006, min(size.x, size.y) * 0.45);
		float d = sd_round_box(p, size * 0.5, r);
		float aa = fwidth(d) * 1.2 + 1e-5;
		float fill = 1.0 - smoothstep(-aa, aa, d);
		float edge = exp(-abs(d) / 0.0007);
		float glow = exp(-max(d, 0.0) / 0.0045) * (1.0 - fill);
		glow *= 1.0 - smoothstep(MARGIN * 0.55, MARGIN * 0.95, max(d, 0.0));
		// Gradient inside: brighter at the bottom (where the note touches the key).
		float hgt = clamp((p.y + size.y * 0.5) / max(size.y, 0.001), 0.0, 1.0);
		vec3 inner = col * mix(1.05, 0.62, hgt);
		// Shiny streak in the middle, like a neon tube.
		float core = exp(-pow(p.x / max(size.x * 0.22, 0.0005), 2.0));
		inner = mix(inner, mix(col, vec3(1.0), 0.45), core * 0.35 * fill);
		vec3 rimc = mix(col, vec3(1.0), 0.35);
		outc = mix(inner, rimc, clamp(edge * 0.8, 0.0, 1.0));
		outc = mix(outc, col, glow * (1.0 - fill));
		a = max(fill * 0.78, edge * 0.9);
		if (style == 1) {
			outc = mix(col, col * 0.8, hgt);
			a = fill;
		} else if (style == 2) {
			float line = 1.0 - smoothstep(0.0008, 0.0014, abs(d + 0.0008));
			outc = mix(col, vec3(1.0), 0.15 * line);
			a = max(line, fill * 0.10);
		} else if (style == 3) {
			// Glass: see-through, thin white rim, a highlight on the left.
			float shine = exp(-pow((p.x + size.x * 0.28) / max(size.x * 0.12, 0.0004), 2.0)) * fill;
			outc = mix(col, vec3(1.0), clamp(shine * 0.6 + edge * 0.6, 0.0, 1.0));
			a = max(fill * 0.32, max(shine * 0.55, edge * 0.7));
		}
		if (glow * glow_amount * 0.4 > a) {
			outc = col;
			a = glow * glow_amount * 0.4;
		}
		a *= tint.a;
	} else if (mode < 1.5) {
		// Light beam: soft vertical lane, fading upwards and to the sides.
		float x = abs(p.x) / (size.x * 0.5);
		float side = exp(-x * x * 2.2);
		float h = clamp((p.y + size.y * 0.5) / size.y, 0.0, 1.0);
		float up = pow(1.0 - h, 1.6);
		outc = mix(col, vec3(1.0), 0.15);
		a = side * up * 0.22 * strength * tint.a;
	} else if (mode > 3.5) {
		// The next key: a frame that breathes, with a soft glow around it.
		float d = sd_round_box(p, size * 0.5, 0.003);
		float pulse = 0.5 + 0.5 * sin(TIME * 7.0);
		float line = 1.0 - smoothstep(0.0009, 0.0018, abs(d + 0.0009));
		float glow = exp(-max(d, 0.0) / 0.004) * step(0.0, d) * (1.0 - smoothstep(MARGIN * 0.55, MARGIN * 0.95, d));
		outc = mix(col, vec3(1.0), 0.55 * line);
		a = max(line * 0.95, glow * mix(0.35, 0.8, pulse)) * strength * tint.a;
	} else if (mode > 2.5) {
		// Flame: narrow towards the top, torn by noise that rises.
		float h = clamp((p.y + size.y * 0.5) / size.y, 0.0, 1.0);
		float rise = TIME * 2.2;
		float n = noise(vec2(p.x * 170.0 + seed, h * 2.2 - rise + seed)) * 0.6 + noise(vec2(p.x * 380.0 - seed, h * 5.0 - rise * 1.8)) * 0.4;
		float x = abs(p.x / (size.x * 0.5) + (noise(vec2(seed, h * 2.0 - rise)) - 0.5) * 0.7 * h);
		// How high it burns differs from tongue to tongue.
		float reach = (0.35 + 0.95 * noise(vec2(p.x * 210.0 + seed * 3.0, rise * 0.55))) * (1.0 - 0.45 * x * x);
		float body = (1.0 - smoothstep(0.7, 1.0, x)) * (1.0 - smoothstep(reach * 0.45, reach, h));
		float heat = clamp(body * (0.45 + 0.75 * n) - h * 0.18, 0.0, 1.0);
		vec3 fire = mix(vec3(0.85, 0.09, 0.0), vec3(1.0, 0.42, 0.02), smoothstep(0.08, 0.45, heat));
		fire = mix(fire, vec3(1.0, 0.82, 0.30), smoothstep(0.55, 0.95, heat));
		outc = mix(fire, col, 0.06);
		a = smoothstep(0.04, 0.40, heat) * 0.92 * strength * tint.a;
	} else {
		// Hit burst: flattened radial glow at the key.
		vec2 q = p / (size * 0.5);
		float d = length(q);
		float core = exp(-d * d * 3.0);
		outc = mix(col, vec3(1.0), 0.45 * core);
		a = core * 0.85 * strength * tint.a;
	}
	ALBEDO = outc;
	ALPHA = clamp(a, 0.0, 1.0);
}
