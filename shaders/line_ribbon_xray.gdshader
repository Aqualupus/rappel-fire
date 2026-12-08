shader_type spatial;
// The same ribbon drawn through trees and hills, for planning views (see line_ribbon.gdshaderinc).
render_mode cull_disabled, unshaded, depth_test_disabled, blend_mix;
#include "res://shaders/line_ribbon.gdshaderinc"

void fragment() {
	float a = ribbon_alpha();
	if (a <= 0.01) discard;
	ALBEDO = color.rgb * mix(1.0, 1.3, glow);
	ALPHA = a * color.a;
}
