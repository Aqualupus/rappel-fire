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
	// Show only where something well in front of the model hides it (a trunk, a ridge).
	// The model's own arms / tools, and the slope just in front of its boots, are within
	// ~1 m (+2% of the distance, for grazing views of the ground): those
	// don't count, so the figure isn't painted over itself.
	float scene = texture(depth_tex, SCREEN_UV).r;
	vec4 sv = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, scene, 1.0);
	float scene_d = -sv.z / sv.w;
	float frag_d = -VERTEX.z;
	if (scene_d >= frag_d - (1.0 + frag_d * 0.02)) discard;
	float rim = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	ALBEDO = color.rgb;
	ALPHA = color.a * (0.55 + 0.45 * rim);
}
