shader_type spatial;
// See-through silhouette for crew and aircraft: drawn only where something
// (trees, terrain) hides the model, as a tinted rim-lit ghost. Used as a
// material_overlay so the normal model draws as usual where it can be seen.
render_mode unshaded, depth_test_disabled, depth_draw_never, blend_mix, cull_back, shadows_disabled;

uniform vec4 color : source_color = vec4(0.45, 0.88, 1.0, 0.8);
uniform float grow = 0.03;     // m, fattens the silhouette a little
uniform float grow_far = 0.0018;  // extra m per m of camera distance, so far figures stay visible
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;

void vertex() {
	vec3 wc = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float d = length(CAMERA_POSITION_WORLD - wc);
	VERTEX += NORMAL * (grow + min(d, 400.0) * grow_far);
}

void fragment() {
	// reverse-Z: a larger depth value is closer to the camera
	float scene = texture(depth_tex, SCREEN_UV).r;
	if (scene <= FRAGCOORD.z * 1.0005) discard;   // nothing in front: the real model shows
	float rim = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	ALBEDO = color.rgb;
	ALPHA = color.a * (0.55 + 0.45 * rim);
}
