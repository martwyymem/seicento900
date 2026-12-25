shader_type spatial;
render_mode unshaded, blend_add, fog_disabled, depth_draw_never, cull_back;

// 3 simultaneous festival firework bursts driven from FestivalDressing._update_fireworks().
// Each MultiMesh instance carries its local spark velocity (rgb) and burst slot index (a = 0..2) in INSTANCE_CUSTOM.
uniform vec4 burst_origin[3]; // xyz = offset from festival_pos, w = per-burst yaw (rad)
uniform vec4 burst_color[3];  // rgb = hdr additive colour, a = fade alpha
uniform vec4 burst_kin[3];    // x = drag_t, y = exp(-t*1.15), z = age t, w = base spark scale

varying vec4 v_col;

void vertex() {
	int b = clamp(int(round(INSTANCE_CUSTOM.a)), 0, 2);
	vec4 orig = burst_origin[b];
	vec4 kin = burst_kin[b];
	v_col = burst_color[b];
	float ca = cos(orig.w);
	float sa = sin(orig.w);
	vec3 raw_v = INSTANCE_CUSTOM.rgb;
	vec3 vel = vec3(raw_v.x * ca - raw_v.z * sa, raw_v.y, raw_v.x * sa + raw_v.z * ca);
	float t = kin.z;
	vec3 cur_v = vel * kin.y + vec3(0.0, -9.2 * t, 0.0);
	float stretch = clamp(length(cur_v) * 0.12, 1.0, 4.0);
	float sc = kin.w;
	vec3 pos = orig.xyz + vel * kin.x + vec3(0.0, -4.6 * t * t, 0.0);
	VERTEX = VERTEX * vec3(sc, sc * stretch, sc) + pos;
}

void fragment() {
	ALBEDO = v_col.rgb;
	ALPHA = v_col.a;
}
