// City blocks: rows of windows with shutters, floor bands and a darker roof, drawn from the box's own
// coordinates, so one material serves every building. Windows light up at random after dark.
// Per-building values are instance uniforms set with set_instance_shader_parameter(), or, with
// `instanced` on, come from a MultiMesh of unit boxes: INSTANCE_CUSTOM = (width, height, depth, seed),
// COLOR.rgb = wall colour and COLOR.a = shutter colour index / 4.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;

instance uniform vec4 wall_color : source_color = vec4(0.83, 0.77, 0.66, 1.0);
instance uniform vec4 shutter_color : source_color = vec4(0.25, 0.38, 0.3, 1.0);
instance uniform vec4 dims = vec4(12.0, 18.0, 10.0, 0.0); // width, height, depth, seed
uniform float night = 0.0;
uniform float wet = 0.0;
uniform float rain : hint_range(0.0, 1.0) = 0.0;
uniform float snow : hint_range(0.0, 1.0) = 0.0;
uniform float floor_height = 3.1;
uniform float bay_width = 2.6;
uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
uniform bool instanced = false;

const vec3 SHUTTERS[4] = vec3[](vec3(0.25, 0.37, 0.28), vec3(0.36, 0.44, 0.48), vec3(0.42, 0.29, 0.2), vec3(0.48, 0.54, 0.35));

varying vec3 local_pos;
varying vec3 local_normal;
varying vec3 world_pos;
varying vec3 world_normal;
varying flat vec4 v_dims;
varying flat vec3 v_wall;
varying flat vec3 v_shutter;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void vertex() {
	local_pos = VERTEX;
	local_normal = NORMAL;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	v_dims = dims;
	v_wall = wall_color.rgb;
	v_shutter = shutter_color.rgb;
	if (instanced) {
		v_dims = INSTANCE_CUSTOM;
		local_pos = VERTEX * v_dims.xyz;
		v_wall = COLOR.rgb;
		v_shutter = SHUTTERS[int(COLOR.a * 4.0 + 0.5) % 4];
	}
}

void fragment() {
	float g_n = texture(grain, world_pos.xy * 0.13 + world_pos.zy * 0.11).r;
	float wall_luma = dot(v_wall, vec3(0.2126, 0.7152, 0.0722));
	vec3 wall = mix(vec3(wall_luma), v_wall, 1.18) * (0.9 + 0.2 * g_n);
	float seed = v_dims.w;
	float w_eff = clamp(max(wet, rain * 0.75), 0.0, 1.0);
	if (local_normal.y > 0.5) {
		vec3 col = wall * vec3(0.55, 0.52, 0.5);
		float rough = 0.9;
		if (w_eff > 0.001) {
			col *= mix(1.0, 0.68, w_eff);
			rough = mix(rough, 0.28, w_eff);
		}
		if (snow > 0.001) {
			float up = clamp(normalize(world_normal).y, 0.0, 1.0);
			float snow_cover = clamp(snow * smoothstep(0.30, 0.70, up + (g_n - 0.5) * 0.30), 0.0, 1.0);
			col = mix(col, vec3(0.90, 0.93, 0.98) * (0.91 + 0.15 * g_n), snow_cover * 0.92);
			rough = mix(rough, 0.85, snow_cover);
		}
		ALBEDO = col;
		ROUGHNESS = rough;
	} else if (local_normal.y < -0.5) {
		ALBEDO = wall * 0.4;
		ROUGHNESS = 0.9;
	} else {
		float along = abs(local_normal.x) > 0.5 ? local_pos.z * sign(local_normal.x) : local_pos.x * sign(-local_normal.z);
		float face_w = abs(local_normal.x) > 0.5 ? v_dims.z : v_dims.x;
		float y = local_pos.y + v_dims.y * 0.5;
		vec2 fw = clamp(vec2(fwidth(along), fwidth(y)), vec2(1e-4), vec2(0.5));
		const float CORNER_MARGIN = 0.6; // >= 0.55 m from wall corners
		float bays = max(0.0, floor((face_w - 2.0 * CORNER_MARGIN) / bay_width));
		float start_x = (face_w - bays * bay_width) * 0.5;
		float bx = (along + face_w * 0.5 - start_x) / bay_width;
		float in_bays = step(0.5, bays) * step(0.0, bx) * step(bx, bays);
		float row = floor(y / floor_height);
		vec2 f = vec2(fract(bx), fract(y / floor_height));
		vec2 id = vec2(floor(bx) + seed * 17.0 + local_normal.x * 5.0 + local_normal.z * 11.0, row + seed * 3.0);
		float dx = abs(f.x - 0.5) * bay_width;
		float dy_m = f.y * floor_height;
		float top_cut = 1.0 - smoothstep(v_dims.y - 0.9 - fw.y * 0.5, v_dims.y - 0.9 + fw.y * 0.5, y);
		float win_hw = 0.26 * bay_width;
		float win_hh = 0.29 * floor_height;
		float win_dy = abs(dy_m - 0.51 * floor_height);
		float win_mask = in_bays * step(1.0, row) * top_cut
			* (1.0 - smoothstep(win_hw - fw.x * 0.5, win_hw + fw.x * 0.5, dx))
			* (1.0 - smoothstep(win_hh - fw.y * 0.5, win_hh + fw.y * 0.5, win_dy));
		float shop_hw = 0.38 * bay_width;
		float shop_hh = 0.35 * floor_height;
		float shop_mask = in_bays * (1.0 - step(1.0, row))
			* (1.0 - smoothstep(shop_hw - fw.x * 0.5, shop_hw + fw.x * 0.5, dx))
			* (1.0 - smoothstep(shop_hh - fw.y * 0.5, shop_hh + fw.y * 0.5, abs(dy_m - 0.43 * floor_height)));
		vec3 col = wall;
		float rough = 0.88;
		float metal = 0.0;
		vec3 glow = vec3(0.0);
		float glass_cov = 0.0;
		// cornice at the top and a thin band at every floor (fwidth anti-aliased)
		float top_band = smoothstep(v_dims.y - 0.9 - fw.y * 0.5, v_dims.y - 0.9 + fw.y * 0.5, y);
		float floor_band = (1.0 - smoothstep(0.05 * floor_height - fw.y * 0.5, 0.05 * floor_height + fw.y * 0.5, dy_m))
			* (1.0 - smoothstep(0.08, 0.25, fw.y));
		float trim_m = max(top_band, floor_band);
		col = mix(col, mix(wall * 1.16, vec3(0.86, 0.82, 0.74), 0.28), trim_m);
		float open_mask = max(win_mask, shop_mask);
		if (open_mask > 0.001) {
			float h = hash12(id);
			bool shut = win_mask > shop_mask && h < 0.28;
			vec3 open_col = col;
			float open_rough = 0.08;
			float open_metal = 0.4;
			vec3 open_glow = vec3(0.0);
			float is_pane_glass = 0.0;
			if (shut) {
				// fwidth anti-aliased louvred shutters (faded smoothly before sub-pixel shimmer)
				float slat_p = floor_height / 14.0;
				float slat_d = abs(fract(y / slat_p + 0.5) - 0.5) * slat_p;
				float slat = (1.0 - smoothstep(slat_p * 0.25 - fw.y * 0.5, slat_p * 0.25 + fw.y * 0.5, slat_d))
					* (1.0 - smoothstep(slat_p * 0.28, slat_p * 0.65, fw.y));
				open_col = v_shutter * (0.82 + 0.22 * slat);
				open_rough = 0.7;
				open_metal = 0.0;
			} else {
				float frame_w = 0.065;
				float pane_x = 1.0 - smoothstep(win_hw - frame_w - fw.x * 0.5, win_hw - frame_w + fw.x * 0.5, dx);
				float pane_y = 1.0 - smoothstep(win_hh - frame_w - fw.y * 0.5, win_hh - frame_w + fw.y * 0.5, win_dy);
				float frame_m = win_mask > shop_mask ? clamp(1.0 - pane_x * pane_y, 0.0, 1.0) : 0.0;
				float mull_m = win_mask > shop_mask
					? (1.0 - smoothstep(max(0.025 - fw.x * 0.5, 0.0), 0.025 + fw.x * 0.5, dx)) * (1.0 - smoothstep(0.05, 0.16, fw.x))
					: 0.0;
				float trim_w = max(frame_m, mull_m);
				vec3 glass_c = vec3(0.05, 0.07, 0.08);
				if (win_mask > shop_mask) {
					float rev = smoothstep(0.7, 0.8, f.y) * 0.5 + smoothstep(0.32, 0.24, f.x) * 0.4;
					glass_c *= 1.0 - rev;
					glass_c += vec3(0.1, 0.14, 0.2) * smoothstep(0.7, 0.3, f.y) * 0.6; // the sky in the pane
				}
				vec3 frame_c = mix(wall * 1.15, vec3(0.86, 0.84, 0.78), 0.75);
				open_col = mix(glass_c, frame_c, trim_w);
				open_rough = mix(0.08, 0.35, trim_w);
				open_metal = mix(0.4, 0.0, trim_w);
				is_pane_glass = 1.0 - trim_w;
				if (night > 0.001 && is_pane_glass > 0.001) {
					float lit = step(hash12(id + 19.7), shop_mask > win_mask ? 0.7 : 0.42);
					if (lit > 0.5) {
						float hue = hash12(id + 3.3);
						vec3 warm = hue < 0.55 ? vec3(1.0, 0.6, 0.28) : (hue < 0.8 ? vec3(1.0, 0.82, 0.55) : (hue < 0.92 ? vec3(0.85, 0.92, 1.0) : vec3(0.35, 0.5, 1.0)));
						warm *= 0.7 + 0.6 * hash12(id + 41.0);
						float rev_dim = win_mask > shop_mask ? 1.0 - (smoothstep(0.7, 0.8, f.y) * 0.5 + smoothstep(0.32, 0.24, f.x) * 0.4) * 0.6 : 1.0;
						open_glow = warm * lit * night * (shop_mask > win_mask ? 2.6 : 1.5) * rev_dim * is_pane_glass;
					}
				}
			}
			// window sill shadow
			float sill_s = win_mask * (1.0 - smoothstep(0.26 * floor_height - fw.y * 0.5, 0.26 * floor_height + fw.y * 0.5, dy_m));
			open_col *= 1.0 - 0.4 * sill_s;
			col = mix(col, open_col, open_mask);
			rough = mix(rough, open_rough, open_mask);
			metal = mix(metal, open_metal, open_mask);
			glow = open_glow * open_mask;
			glass_cov = open_mask * is_pane_glass;
		}
		// Ground-contact, under-cornice, and corner crevice ambient occlusion (matching building.gdshader)
		float y_ground = local_pos.y + v_dims.y * 0.5 - 3.0;
		float foot_tight = 1.0 - smoothstep(0.0, 0.42, y_ground);
		float foot_soft = 1.0 - smoothstep(0.0, 1.45, y_ground);
		float foot_ao = (foot_tight * 0.22 + foot_soft * 0.12) * mix(1.0, 0.35, glass_cov) * (1.0 - snow * 0.5);
		col *= 1.0 - foot_ao;
		if (face_w > 2.0) {
			float corner_d = max(face_w * 0.5 - abs(along), 0.0);
			col *= 1.0 - 0.08 * (1.0 - smoothstep(0.0, 0.35, corner_d)) * (1.0 - open_mask);
		}
		if (top_band < 0.999) {
			float d_eave = max((v_dims.y - 0.9) - y, 0.0);
			float eave_ao = (1.0 - smoothstep(0.0, 0.70, d_eave)) * mix(1.0, 0.45, glass_cov);
			col *= 1.0 - 0.24 * eave_ao * (1.0 - top_band);
		}
		if (w_eff > 0.001) {
			vec3 wn = normalize(world_normal);
			float wind_face = smoothstep(-0.2, 0.8, dot(wn.xz, normalize(vec2(0.75, 0.65))));
			float w_wall = w_eff * (0.45 + 0.55 * wind_face);
			col *= mix(1.0, 0.75, w_wall);
			float wet_rough = mix(max(rough * 0.65, 0.42), rough * 0.7, glass_cov);
			rough = mix(rough, wet_rough, w_wall);
		}
		ALBEDO = col;
		ROUGHNESS = rough;
		METALLIC = metal;
		EMISSION = glow;
	}
}
