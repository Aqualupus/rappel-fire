shader_type spatial;
// Draped ribbon, depth-tested (see line_ribbon.gdshaderinc).
render_mode cull_disabled, depth_draw_opaque;
#include "res://shaders/line_ribbon.gdshaderinc"

void fragment() {
	if (ribbon_alpha() < 0.5) discard;
	ALBEDO = color.rgb;
	ROUGHNESS = 0.95;
	EMISSION = color.rgb * glow * mix(1.0, 2.5, 1.0 - daylight);
}
