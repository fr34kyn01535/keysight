shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled;
// A see-through hand: only the outline glows, so the keys stay readable.

uniform vec4 color : source_color = vec4(1.0);

void fragment() {
	float rim = 1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	ALBEDO = mix(color.rgb, vec3(1.0), pow(rim, 3.0) * 0.5);
	ALPHA = color.a * (0.10 + 0.75 * pow(rim, 1.8));
}
