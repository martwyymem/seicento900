// Buildings from OpenStreetMap footprints (surroundings.gd, town_builder.gd): windows, doors, cladding and
// weathering drawn from each face's own measurements, so one material serves every building.
// Vertex data: COLOR = wall (or roof) colour; UV = metres along the wall and up from its foot;
// UV2.x = the building's seed (fraction) + the wall's top height in decimetres (integer part, 0 = none),
// UV2.y = kind + 10 * face (face 0 wall, 1 roof) + 20 * the wall's length in decimetres (0 = unknown). On walls UV.x
// restarts at 0 at each wall's start, so the shader knows how far a point is from the wall's ends (corner quoins) and
// from its top (cornice) without extra geometry. Kinds (build_surroundings.py):
// 0 house, 1 flats/town, 2 industrial or large, 3 shed/garage, 4 farm, 5 church, 6 grandstand,
// 7 shops and public buildings (town_builder.gd only).
// The seed also picks the facade: some houses, farms, churches and halls are bare red brick, blocks of flats
// are prefab panels with stacked balconies, shops have a glazed ground floor under a sign band.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;

uniform float night = 0.0;
uniform float wet = 0.0;
uniform float rain : hint_range(0.0, 1.0) = 0.0;
uniform float snow : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
uniform vec3 glass_color : source_color = vec3(0.24, 0.32, 0.42);
uniform vec3 frame_color : source_color = vec3(0.92, 0.91, 0.88);
// Detail textures from tools/build_building_textures.py: all cover 1.5 m, so the texel density is the same everywhere.
// building_wall: R roughcast, G smooth plaster, B concrete panel; building_brick: RGB brick tint, A mortar;
// building_roof: R tile shade, G moss, B per-tile tint. Left unset they would read as all-mortar, so set them.
uniform sampler2D tex_wall : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_brick : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_roof : filter_linear_mipmap, repeat_enable;
const float TEX_M = 1.5;

const vec3 BRICKS[5] = vec3[](
	vec3(0.42, 0.12, 0.065),
	vec3(0.33, 0.10, 0.058),
	vec3(0.48, 0.18, 0.08),
	vec3(0.37, 0.145, 0.082),
	vec3(0.28, 0.095, 0.062)
);
// Polish Silesian plaster palette (linear): warm ochre, terracotta, dusty peach, sage, cream, honey gold, rose clay, pistachio-sage
const vec3 PLASTER_PAL[8] = vec3[](
	vec3(0.80, 0.54, 0.19),
	vec3(0.72, 0.33, 0.19),
	vec3(0.82, 0.47, 0.30),
	vec3(0.40, 0.56, 0.35),
	vec3(0.86, 0.74, 0.46),
	vec3(0.78, 0.60, 0.28),
	vec3(0.70, 0.38, 0.33),
	vec3(0.56, 0.64, 0.44)
);
// Deep clay/terracotta, chestnut brown, oxblood, and charcoal slate roof tiles (linear)
const vec3 ROOF_TILES[6] = vec3[](
	vec3(0.38, 0.11, 0.06),
	vec3(0.44, 0.16, 0.08),
	vec3(0.25, 0.11, 0.065),
	vec3(0.28, 0.08, 0.055),
	vec3(0.34, 0.13, 0.07),
	vec3(0.11, 0.115, 0.13)
);
// shop sign bands and the painted accent strips on renovated blocks (linear)
const vec3 ACCENTS[6] = vec3[](vec3(0.55, 0.08, 0.05), vec3(0.05, 0.18, 0.45), vec3(0.08, 0.35, 0.12),
	vec3(0.75, 0.42, 0.03), vec3(0.42, 0.12, 0.30), vec3(0.06, 0.32, 0.36));
const vec3 CURTAINS[4] = vec3[](vec3(0.85, 0.82, 0.74), vec3(0.75, 0.55, 0.40), vec3(0.55, 0.62, 0.70), vec3(0.80, 0.78, 0.60));
const float CORNER_MARGIN = 0.6; // >= 0.55 m from wall corners (covers 0.1 m UV2.y quantization)

varying vec3 world_pos;
varying vec3 world_normal;
varying flat float v_seed;
varying flat float v_kind;
varying flat float v_face;
varying flat float v_wall_len; // m, 0 when the generator did not say
varying flat float v_top; // m: the wall's top over the highest ground (the eave), 0 when it is not level

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	float top_dm = floor(UV2.x + 0.0001);
	v_seed = UV2.x - top_dm;
	v_top = top_dm * 0.1;
	float len_dm = floor(UV2.y / 20.0 + 0.001);
	v_wall_len = len_dm * 0.1;
	float kf = UV2.y - len_dm * 20.0;
	v_face = floor(kf / 10.0 + 0.01);
	v_kind = kf - v_face * 10.0;
}

// Centered window bay layout with >= 0.55 m corner margins on both ends of the wall.
// Returns (bay_coordinate bx, 1.0 if inside the centered bay span else 0.0).
vec2 bay_grid(float x, float bay, out float start_x) {
	float bays = max(0.0, floor((v_wall_len - 2.0 * CORNER_MARGIN) / bay));
	start_x = (v_wall_len - bays * bay) * 0.5;
	float bx = (x - start_x) / bay;
	float valid = step(0.5, bays) * step(0.0, bx) * step(bx, bays);
	return vec2(bx, valid);
}

// A window grid on a wall with fwidth() anti-aliased borders and frames:
// returns (window coverage 0..1, the window's id hash, frame fraction within window 0..1).
vec3 windows(vec2 uv, vec2 bg, float bay, float storey, float w, float h, float sill, float first_row, vec2 fw) {
	float bx = bg.x;
	float in_bays = bg.y;
	float row = floor((uv.y - first_row) / storey);
	float fx = fract(bx);
	float dx = abs(fx - 0.5) * bay;
	float dy = abs((uv.y - first_row) - max(row, 0.0) * storey - (sill + h * 0.5));
	float hw = w * 0.5;
	float hh = h * 0.5;
	float win_x = 1.0 - smoothstep(hw - fw.x * 0.5, hw + fw.x * 0.5, dx);
	float win_y = 1.0 - smoothstep(hh - fw.y * 0.5, hh + fw.y * 0.5, dy);
	float inside = win_x * win_y * in_bays;
	float pane_x = 1.0 - smoothstep(hw - 0.08 - fw.x * 0.5, hw - 0.08 + fw.x * 0.5, dx);
	float pane_y = 1.0 - smoothstep(hh - 0.08 - fw.y * 0.5, hh - 0.08 + fw.y * 0.5, dy);
	float in_pane = pane_x * pane_y * in_bays;
	float frame = inside > 1e-4 ? clamp((inside - in_pane) / inside, 0.0, 1.0) : 0.0;
	return vec3(inside, hash12(vec2(floor(bx), max(row, 0.0)) + v_seed * 7.13), frame);
}

// Thin lines every `period` metres, faded out where they would shimmer (smaller than a pixel or so).
float lines(float x, float period, float width, float fw) {
	float d = abs(fract(x / period + 0.5) - 0.5) * period;
	float l = 1.0 - smoothstep(width * 0.5, width * 0.5 + fw, d);
	return l * (1.0 - smoothstep(period * 0.25, period * 0.5, fw));
}

// Running-bond brick: 1 where the mortar is.
float brick_mortar(vec2 uv, vec2 fw) {
	float course = floor(uv.y / 0.075);
	float bx = uv.x + mod(course, 2.0) * 0.125;
	return max(lines(uv.y, 0.075, 0.012, fw.y), lines(bx, 0.25, 0.012, fw.x));
}

// Window light after dark: rich warm/cool room palette — deep bedside amber, warm household tungsten,
// neutral kitchen/study, cool LED/fluorescent, soft TV blue-cyan, and occasional rose-apricot shade (linear).
vec3 lamp_colour(float h, float v) {
	if (h < 0.28) {
		return mix(vec3(1.0, 0.48, 0.18), vec3(1.0, 0.62, 0.28), v);
	} else if (h < 0.56) {
		return mix(vec3(1.0, 0.70, 0.36), vec3(1.0, 0.82, 0.54), v);
	} else if (h < 0.74) {
		return mix(vec3(0.98, 0.88, 0.70), vec3(0.92, 0.92, 0.84), v);
	} else if (h < 0.88) {
		return mix(vec3(0.76, 0.88, 1.0), vec3(0.66, 0.92, 0.95), v);
	} else if (h < 0.95) {
		return mix(vec3(0.34, 0.54, 1.0), vec3(0.42, 0.70, 0.96), v);
	}
	return mix(vec3(1.0, 0.56, 0.36), vec3(0.96, 0.68, 0.46), v);
}

// Glass in a recess: a sky reflection fading up the pane, reveals that shade the top and the sunny-side jamb, a roller
// blind or a curtain behind some, an anti-aliased mullion, and after dark a lit room or a dark one.
vec3 glass(vec3 w, float bx, vec2 uv, float storey, float bay, float ww, float wh, float sill, float first, vec2 fw, out vec3 glow, out float mull, float lit_share, float grazing) {
	float hw = ww / bay * 0.5;
	float lx = clamp((fract(bx) - (0.5 - hw)) / (2.0 * hw), 0.0, 1.0);
	float ly = clamp((fract((uv.y - first) / storey) - sill / storey) / (wh / storey), 0.0, 1.0);
	// the glass: what it mirrors (a bright sky above, dark ground below) over a dim room, lifted gently at grazing angles
	float refl = (0.55 + 0.45 * fract(w.y * 53.7)) * mix(0.88, 1.18, grazing);
	vec3 night_sky = mix(vec3(1.0), vec3(0.08, 0.11, 0.18), night);
	vec3 sky = mix(vec3(0.22, 0.3, 0.4), vec3(0.62, 0.74, 0.9), smoothstep(0.0, 1.0, ly)) * refl * night_sky;
	float w_glass = clamp(max(wet, rain * 0.75), 0.0, 1.0);
	sky = mix(sky, vec3(dot(sky, vec3(0.2126, 0.7152, 0.0722))), w_glass * 0.55);
	vec3 room_base = glass_color * 0.35 * mix(vec3(1.0), vec3(0.18, 0.22, 0.30), night);
	vec3 g = mix(room_base, sky, clamp(0.5 + 0.2 * w.y + 0.14 * grazing, 0.0, 0.92));
	// a roller blind or a curtain, more in the upper part of the pane
	float blind_h = 0.2 + 0.7 * fract(w.y * 9.31);
	float blind = step(0.62, fract(w.y * 13.7)) * smoothstep(1.0 - blind_h - fw.y / wh, 1.0 - blind_h + fw.y / wh, ly);
	vec3 cloth = CURTAINS[int(fract(w.y * 31.1) * 4.0)] * mix(1.0, 0.25, night);
	g = mix(g, cloth * 0.55 * (0.8 + 0.2 * ly), blind * 0.9);
	float curtain = step(0.45, fract(w.y * 17.3)) * (1.0 - blind);
	float side = min(lx, 1.0 - lx);
	g = mix(g, cloth * 0.32, curtain * smoothstep(0.32, 0.12, side) * 0.8);
	// the reveal: shadow under the lintel, on the jamb, light on the sill
	float rev = smoothstep(0.86, 1.0, ly) * 0.58 + smoothstep(0.11, 0.0, lx) * 0.45;
	g *= 1.0 - rev;
	g += vec3(0.14, 0.14, 0.13) * smoothstep(0.14, 0.0, ly) * 0.4 * mix(1.0, 0.25, night);
	// the mullion splitting the pane in two, fwidth-antialiased and faded before sub-pixel shimmer
	float mull_d = abs(fract(bx) - 0.5) * bay;
	mull = (1.0 - smoothstep(max(0.032 - fw.x * 0.5, 0.0), 0.032 + fw.x * 0.5, mull_d))
		* (1.0 - smoothstep(0.06, 0.18, fw.x));
	g = mix(g, frame_color, mull);
	// a lit room with per-room warm/cool hue variation and soft ceiling-to-wall interior colour gradient
	glow = vec3(0.0);
	if (night > 0.001) {
		float on = step(w.y, lit_share) * night;
		if (on > 0.001) {
			float hue = fract(w.y * 71.3 + v_seed * 1.9);
			float tint_v = fract(w.y * 41.7);
			float strength = 0.48 + 0.60 * fract(w.y * 23.9); // up to ~1.08: rich and coloured under night exposure, never clipped white
			vec3 lamp_hi = lamp_colour(hue, tint_v);
			vec3 lamp_lo = mix(lamp_hi * vec3(0.95, 0.82, 0.72), lamp_hi * (0.55 + 0.55 * cloth), 0.35);
			vec3 lamp = mix(lamp_lo, lamp_hi, smoothstep(0.12, 0.82, ly)) * strength;
			float room = 0.64 + 0.36 * smoothstep(0.0, 0.72, ly) * (1.0 - 0.5 * abs(lx - 0.5)); // brighter near ceiling fixture, dimmer at jambs
			lamp *= room * (1.0 - 0.65 * blind) * (1.0 - 0.45 * curtain * smoothstep(0.32, 0.12, side));
			glow = lamp * on * (1.0 - mull) * (1.0 - rev * 0.6);
		}
	}
	return g;
}

void fragment() {
	vec3 base = COLOR.rgb;
	vec2 uv = UV;
	vec2 fw = fwidth(uv);
	vec2 fw_aa = clamp(fw, vec2(1e-4), vec2(0.5));
	float g = texture(grain, world_pos.xz * 0.11 + world_pos.y * 0.07).r;
	float g2 = texture(grain, world_pos.xz * 0.023 + world_pos.y * 0.019).r;
	float base_luma = dot(base, vec3(0.2126, 0.7152, 0.0722));
	float base_sat = max(base.r, max(base.g, base.b)) - min(base.r, min(base.g, base.b));
	float norm_sat = base_sat / max(base_luma, 0.05);
	int kind = int(v_kind + 0.5);
	float pick = fract(v_seed * 17.31);
	// Enrich neutral/washed-out wall and roof vertex colours with Silesian plaster and tile hues
	vec3 rich_base = mix(vec3(base_luma), base, 1.45);
	if (v_face < 0.5 && (kind == 0 || kind == 1 || kind == 4 || kind == 7)) {
		int pal_idx = clamp(int(fract(v_seed * 23.17) * 8.0), 0, 7);
		vec3 pal_col = PLASTER_PAL[pal_idx] * mix(0.84, 1.08, clamp(base_luma * 1.1, 0.0, 1.0));
		float pal_mix = mix(kind == 1 ? 0.68 : 0.82, 0.42, smoothstep(0.18, 0.72, norm_sat));
		rich_base = mix(rich_base, pal_col, pal_mix);
	}
	vec3 col = rich_base * (0.9 + 0.2 * g);
	float rough = 0.88;
	float metal = 0.0;
	vec3 glow = vec3(0.0);
	float win_cov = 0.0;
	float win_glass = 0.0;
	float bump_h = 0.0;
	// bare red brick: a fifth of houses, a third of farms, most churches, half the halls (the mine buildings)
	bool brick = v_face < 0.5 && ((kind == 0 && pick < 0.2) || (kind == 4 && pick < 0.35) || kind == 5 || (kind == 2 && pick < 0.5));
	if (brick) {
		vec3 b = BRICKS[clamp(int(fract(v_seed * 5.7) * 5.0), 0, 4)];
		// the baked brick texture (1.5 m = 6 bricks x 20 courses); the seed shifts it so two walls never repeat in step
		vec4 bt = texture(tex_brick, uv / TEX_M + vec2(fract(v_seed * 3.1), fract(v_seed * 7.3)));
		b *= 0.65 + 0.85 * bt.rgb;
		col = mix(b, vec3(0.46, 0.42, 0.36), bt.a * 0.58) * (0.88 + 0.24 * g);
		rough = 0.92;
		bump_h = -0.005 * bt.a + 0.0015 * bt.r;
	}
	if (v_face > 0.5) {
		// roofs: clay or concrete tiles in courses, flat roofs of tar paper with seams, patches and puddle stains
		if (kind == 0 || kind == 4 || kind == 5) {
			int tile_idx = clamp(int(fract(v_seed * 19.43) * 6.0), 0, 5);
			vec3 tile_col = ROOF_TILES[tile_idx];
			if (kind == 5 && fract(v_seed * 11.1) > 0.5) {
				tile_col = vec3(0.14, 0.22, 0.17);
			}
			float tile_mix = mix(0.78, 0.35, smoothstep(0.18, 0.65, norm_sat));
			col = mix(rich_base, tile_col, tile_mix) * (0.9 + 0.2 * g);
			// UV is metres across and up the slope, so the 1.5 m texture's 5 courses of 0.3 m run eave to ridge
			vec4 rt = texture(tex_roof, uv / TEX_M + vec2(fract(v_seed * 5.3), 0.0));
			col *= 0.55 + 0.95 * rt.r * (0.82 + 0.36 * rt.b);
			// moss and soot gathered in patches, plus subtle gutter/eave weathering at the bottom of the slope
			col = mix(col, vec3(0.06, 0.08, 0.04), smoothstep(0.38, 0.9, rt.g * 0.6 + g2 * 0.5) * 0.32);
			col *= 1.0 - 0.10 * (1.0 - smoothstep(0.0, 0.75, uv.y));
			bump_h = 0.012 * rt.r;
		} else {
			float seam = lines(uv.x + uv.y * 0.02, 1.0, 0.05, fw.x);
			col *= (0.78 + 0.3 * texture(grain, world_pos.xz * 0.05).r) * (1.0 - 0.12 * seam);
			col = mix(col, col * 0.6, smoothstep(0.6, 0.75, g2) * 0.6);
			metal = kind == 2 ? 0.1 : 0.0;
			bump_h = -0.004 * seam;
		}
		rough = 0.9;
	} else if ((kind == 2 || kind == 6) && !brick) {
		// halls: ribbed metal cladding, a band of high windows, roller doors on the ground
		float rib = lines(uv.x, 0.8, 0.12, fw.x);
		col *= 0.95 - 0.1 * rib;
		col *= 0.97 + 0.06 * step(fract(uv.y / 12.0 + v_seed), 0.5) * smoothstep(4.5 - fw_aa.y, 4.5 + fw_aa.y, uv.y);
		metal = 0.2;
		rough = 0.55;
		bump_h = -0.012 * rib;
		float start_x;
		vec2 bg = bay_grid(uv.x, 6.0, start_x);
		vec3 w = windows(uv, bg, 6.0, 100.0, 4.6, 1.1, 0.0, 5.2, fw_aa);
		if (w.x > 0.001) {
			vec3 win_col = mix(glass_color, frame_color * 0.6, w.z);
			col = mix(col, win_col, w.x);
			rough = mix(rough, 0.15, w.x);
			metal = mix(metal, 0.0, w.x);
			bump_h = mix(bump_h, mix(-0.015, 0.008, w.z), w.x);
			win_cov = w.x;
			win_glass = w.x * (1.0 - w.z);
			if (night > 0.001 && win_glass > 0.001) {
				vec3 hall_l = mix(vec3(1.0, 0.78, 0.46), vec3(0.74, 0.90, 0.98), step(0.58, fract(w.y * 19.3 + v_seed)));
				glow = hall_l * (0.85 + 0.35 * fract(w.y * 37.1)) * step(w.y, 0.45) * night * win_glass;
			}
		}
		float door_x = fract(uv.x / 18.0 + v_seed);
		if (v_wall_len > 2.0 && min(uv.x, v_wall_len - uv.x) > 0.6 && uv.y < 4.2 && door_x > 0.35 && door_x < 0.6) {
			float door_rib = lines(uv.y, 0.12, 0.03, fw.y);
			col = rich_base * 0.6 * (0.85 + 0.15 * door_rib);
			bump_h = -0.006 * door_rib;
		}
	} else if (kind == 2) {
		// brick halls: tall windows with arched-looking lintels, a stone sill band
		float start_x;
		vec2 bg = bay_grid(uv.x, 5.0, start_x);
		vec3 w = windows(uv, bg, 5.0, 7.0, 2.0, 4.2, 1.6, 0.0, fw_aa);
		float lintel_x = 1.0 - smoothstep(1.25 - fw_aa.x * 0.5, 1.25 + fw_aa.x * 0.5, abs(fract(bg.x) - 0.5) * 5.0);
		float lintel_y = 1.0 - smoothstep(0.22 - fw_aa.y * 0.5, 0.22 + fw_aa.y * 0.5, abs(fract(uv.y / 7.0) * 7.0 - 5.95));
		float lintel = bg.y * lintel_x * lintel_y;
		col = mix(col, vec3(0.56, 0.52, 0.46) * (0.9 + 0.2 * g), lintel * 0.65);
		bump_h += 0.006 * lintel;
		if (w.x > 0.001) {
			float pane = max(lines(uv.x - start_x, 0.5, 0.05, fw.x), lines(uv.y, 0.6, 0.05, fw.y));
			float frame_m = clamp(max(w.z, pane), 0.0, 1.0);
			vec3 win_col = mix(glass_color * (0.7 + 0.4 * w.y), frame_color * 0.35, frame_m);
			col = mix(col, win_col, w.x);
			rough = mix(rough, 0.2, w.x);
			bump_h = mix(bump_h, mix(-0.015, 0.008, frame_m), w.x);
			win_cov = w.x;
			win_glass = w.x * (1.0 - w.z);
			if (night > 0.001 && win_glass > 0.001) {
				vec3 brick_l = mix(vec3(1.0, 0.74, 0.40), vec3(0.76, 0.88, 0.98), step(0.65, fract(w.y * 23.7 + v_seed)));
				glow = brick_l * (0.85 + 0.35 * fract(w.y * 43.1)) * step(w.y, 0.3) * night * win_glass;
			}
		}
	} else if (kind == 3) {
		if (pick < 0.45) {
			// garden sheds: vertical boards
			float seam = lines(uv.x, 0.18, 0.02, fw.x);
			col *= 0.88 + 0.12 * hash12(vec2(floor(uv.x / 0.18), v_seed)) - 0.15 * seam;
			rough = 0.95;
			bump_h = -0.006 * seam;
		} else {
			// garages: a ribbed up-and-over door
			float door_x = fract(uv.x / 3.2 + v_seed);
			if (v_wall_len > 1.8 && min(uv.x, v_wall_len - uv.x) > 0.55 && uv.y < 2.1 && door_x > 0.12 && door_x < 0.88) {
				float door_rib = lines(uv.y, 0.15, 0.02, fw.y);
				vec3 door = ACCENTS[int(fract(v_seed * 9.3) * 6.0)] * 0.5 + rich_base * 0.25;
				col = door * (0.9 + 0.1 * g) * (1.0 - 0.18 * door_rib);
				metal = 0.3;
				rough = 0.5;
				bump_h = -0.006 * door_rib;
			}
		}
	} else {
		bool shop = kind == 7;
		bool block = kind == 1;
		float storey = (block || shop) ? 3.0 : (kind == 5 ? 12.0 : 2.8);
		float bay = block ? 2.8 : (shop ? 3.2 : (kind == 5 ? 4.5 : 3.4));
		float ww = kind == 5 ? 1.4 : (shop ? 1.6 : 1.2);
		float wh = kind == 5 ? 6.0 : (shop ? 1.6 : 1.35);
		float first = kind == 4 ? 1.0 : (shop ? 3.0 : 0.0);
		float start_x;
		vec2 bg = bay_grid(uv.x, bay, start_x);
		vec3 w = windows(uv, bg, bay, storey, ww, wh, kind == 5 ? 3.0 : 0.9, first, fw_aa);
		float column = floor(bg.x);
		float in_row = fract((uv.y - first) / storey) * storey;
		float in_bay = abs(fract(bg.x) - 0.5) * bay;
		if (block) {
			// wielka płyta: a panel joint at every floor and every two bays, a painted accent strip on some
			float joint = max(lines(uv.y, storey, 0.04, fw.y), lines(uv.x - start_x, bay * 2.0, 0.04, fw.x));
			col *= 1.0 - 0.18 * joint;
			bump_h -= 0.006 * joint;
			float strip = bg.y * step(0.55, pick) * step(abs(fract(column / 9.0 + v_seed) - 0.5) * 9.0, 0.6);
			col = mix(col, ACCENTS[int(fract(v_seed * 3.3) * 6.0)] * (0.8 + 0.2 * g) + col * 0.15, strip * 0.85);
			// loggias stacked in some columns: a dark recess with a solid balcony front below the window
			float loggia = bg.y * step(hash12(vec2(column, v_seed * 3.1)), 0.32) * step(storey, uv.y);
			if (loggia > 0.5 && in_bay < bay * 0.47) {
				if (in_row < 1.0) {
					col = mix(col * 1.05, ACCENTS[int(fract(column * 0.37 + v_seed) * 6.0)] * 0.6, step(0.7, pick) * 0.6);
					col *= 1.0 - 0.3 * smoothstep(0.9, 1.0, in_row);
				} else {
					col = rich_base * 0.28 + glass_color * 0.25;
					float lw = (1.0 - smoothstep(0.6 - fw_aa.x * 0.5, 0.6 + fw_aa.x * 0.5, in_bay))
						* smoothstep(0.9 - fw_aa.y * 0.5, 0.9 + fw_aa.y * 0.5, in_row)
						* (1.0 - smoothstep(2.5 - fw_aa.y * 0.5, 2.5 + fw_aa.y * 0.5, in_row));
					w.x = lw;
					w.z = 0.0;
				}
			}
			// the stairwell: a glass-block strip up the middle of the wall (kept clear of wall corners)
			float stair = (v_wall_len > 2.5 ? step(1.1, min(uv.x, v_wall_len - uv.x)) : 0.0)
				* step(abs(fract(uv.x / (bay * 7.0) + v_seed) - 0.5) * bay * 7.0, 0.5) * step(1.5, uv.y);
			if (stair > 0.5) {
				col = vec3(0.45, 0.5, 0.5) * (0.8 + 0.2 * max(lines(uv.x, 0.2, 0.03, fw.x), lines(uv.y, 0.2, 0.03, fw.y)));
				if (night > 0.001) {
					vec3 stair_l = mix(vec3(1.0, 0.82, 0.52), vec3(0.74, 0.92, 0.86), step(0.5, fract(v_seed * 11.3)));
					glow = stair_l * night * 0.18 * step(0.4, fract(v_seed * 6.1));
				}
				w.x = 0.0;
			}
		}
		if (shop && uv.y < 3.0) {
			// a glazed shop front under a coloured sign band, a darker pillar between the windows and at wall corners
			vec3 sign_c = ACCENTS[int(fract(v_seed * 7.7) * 6.0)];
			float unit = floor(uv.x / 6.0 + v_seed); // one shop per 6 m of front
			float uh = hash12(vec2(unit, v_seed * 13.0));
			float corner_clear = v_wall_len > 1.5 ? smoothstep(0.55 - fw_aa.x * 0.5, 0.55 + fw_aa.x * 0.5, min(uv.x, v_wall_len - uv.x)) : 0.0;
			float pillar_d = abs(fract(uv.x / 6.0 + v_seed) - 0.5) * 6.0;
			float pillar = 1.0 - smoothstep(0.35 - fw_aa.x * 0.5, 0.35 + fw_aa.x * 0.5, pillar_d);
			if (uv.y > 2.45) {
				// the sign: lettering blocks on a coloured board, backlit after dark
				vec3 board = mix(sign_c, ACCENTS[int(fract(uh * 5.1) * 6.0)], step(0.6, uh));
				float letter_fade = 1.0 - smoothstep(0.05, 0.14, fw.x);
				float letters = step(0.35, hash12(vec2(floor(uv.x / 0.22), unit))) * step(abs(uv.y - 2.725), 0.12) * step(pillar_d, 2.3) * letter_fade;
				vec3 sign_col = mix(board * 0.85, vec3(0.95, 0.94, 0.9), letters);
				sign_col = mix(sign_col, board * 0.5, 1.0 - smoothstep(0.0, 0.05, min(uv.y - 2.45, 3.0 - uv.y)));
				col = mix(col * 0.65, sign_col, corner_clear);
				// backlit after dark in its own colour: the board glows, the letters a warm light tinted by it, kept under
				// the night exposure's white point (letters at 1.8 clipped the whole band to white and bloomed)
				if (night > 0.001) {
					vec3 lettering = mix(vec3(1.0, 0.9, 0.72), board * 1.4 + 0.15, 0.35);
					glow = (board * 0.55 * (1.0 - letters) + lettering * letters * 0.5) * night * corner_clear;
				}
				rough = mix(rough, 0.35, corner_clear);
			} else if (uv.y > 0.35) {
				float shop_open = corner_clear * (1.0 - pillar)
					* smoothstep(0.35 - fw_aa.y * 0.5, 0.35 + fw_aa.y * 0.5, uv.y)
					* (1.0 - smoothstep(2.45 - fw_aa.y * 0.5, 2.45 + fw_aa.y * 0.5, uv.y));
				float ly = clamp((uv.y - 0.35) / 2.1, 0.0, 1.0);
				// day: the street and the sky in the glass over a dim interior with shelves
				vec3 sky = mix(vec3(0.18, 0.24, 0.3), vec3(0.45, 0.58, 0.72), smoothstep(0.0, 1.0, ly));
				vec3 inside = mix(vec3(0.05, 0.045, 0.04), vec3(0.2, 0.17, 0.12), step(0.5, fract(uv.y * 2.4)) * 0.3);
				vec3 shop_col = mix(sky, inside + sky * 0.35, 0.5);
				float top_bar = smoothstep(2.35 - fw_aa.y * 0.5, 2.35 + fw_aa.y * 0.5, uv.y);
				float mul = max(lines(uv.x, 1.5, 0.06, fw.x), top_bar);
				shop_col = mix(shop_col, frame_color * 0.4, mul);
				shop_col = mix(shop_col, vec3(0.9, 0.85, 0.7) * 0.3, step(0.4, uv.y) * step(uv.y, 1.6) * 0.15 * g);
				vec3 pillar_col = rich_base * 0.6;
				col = mix(pillar_col, shop_col, shop_open);
				win_cov = shop_open;
				win_glass = shop_open * (1.0 - mul);
				// night: a lit interior, each shop in its own light, shelves and a brighter floor
				if (night > 0.001 && win_glass > 0.001) {
					float open_ = step(0.3, hash12(vec2(unit, 5.0)));
					if (open_ > 0.5) {
						vec3 shop_l = mix(lamp_colour(uh, fract(uh * 17.3)), vec3(1.0, 0.92, 0.78), 0.35);
						float shelf = 0.75 + 0.25 * step(0.5, fract(uv.y * 2.4 + uh));
						float up = 0.7 + 0.5 * smoothstep(0.0, 1.0, ly);
						glow = shop_l * open_ * shelf * up * night * 0.42 * win_glass; // a lit interior, not a light box
					}
				}
				rough = mix(rough, 0.08, shop_open);
			} else {
				col = rich_base * 0.6;
			}
		} else {
			float win_mask = w.x * ((kind != 4 || w.y < 0.5) ? 1.0 : 0.0);
			vec3 wall_col = col;
			float wall_bump = bump_h;
			if (!brick) {
				float bay_has_win = bg.y * ((kind != 4 || w.y < 0.5) ? 1.0 : 0.0) * smoothstep(first - fw_aa.y * 0.5, first + fw_aa.y * 0.5, uv.y);
				float sill_x = 1.0 - smoothstep(ww * 0.5 + 0.08 - fw_aa.x * 0.5, ww * 0.5 + 0.08 + fw_aa.x * 0.5, in_bay);
				float sill_y = 1.0 - smoothstep(0.06 - fw_aa.y * 0.5, 0.06 + fw_aa.y * 0.5, abs(in_row - 0.84));
				float sill_band = bay_has_win * sill_x * sill_y;
				float lintel_x = 1.0 - smoothstep(ww * 0.5 + 0.05 - fw_aa.x * 0.5, ww * 0.5 + 0.05 + fw_aa.x * 0.5, in_bay);
				float lintel_y = 1.0 - smoothstep(0.10 - fw_aa.y * 0.5, 0.10 + fw_aa.y * 0.5, abs(in_row - (0.9 + wh + 0.12)));
				float lintel = bay_has_win * lintel_x * lintel_y * step(0.5, float(kind == 0 || kind == 4));
				// plaster from the baked texture: roughcast, smooth with trowel marks, or (on blocks) prefab concrete
				vec3 pl = texture(tex_wall, uv / TEX_M + vec2(fract(v_seed * 11.7), fract(v_seed * 5.9))).rgb;
				float variant = kind == 1 ? pl.b : (pick < 0.5 ? pl.r : pl.g);
				wall_col *= 0.84 + 0.32 * variant;
				wall_col = mix(wall_col, vec3(0.84, 0.80, 0.73), sill_band * 0.82);
				wall_bump += 0.002 * variant + 0.006 * max(sill_band, lintel);
				// rain runs off every sill and stains the wall below it; prefab panels are each a shade apart
				float drip = bay_has_win * step(in_bay, ww * 0.42) * smoothstep(0.0, 0.86, in_row) * (1.0 - smoothstep(0.86, 0.9, in_row)) * step(storey * 0.99, uv.y + first);
				float drip_fade = 1.0 - smoothstep(0.1, 0.4, fw.x);
				if (drip > 0.001 && drip_fade > 0.001) {
					float drip_n = smoothstep(0.35, 0.8, texture(grain, vec2(uv.x * 1.7, uv.y * 0.2 + v_seed)).r);
					wall_col *= 1.0 - 0.16 * drip * (0.45 + 0.55 * drip_n) * drip_fade;
				}
				if (kind == 1) {
					wall_col *= 0.95 + 0.1 * hash12(vec2(floor(bg.x * 0.5), floor(uv.y / storey)) + v_seed * 31.0);
				}
				// a moulded band at each floor on some houses and halls, a lit edge over a shadow
				if (kind != 1 && fract(v_seed * 3.7) > 0.5 && uv.y > first + storey * 0.9) {
					float bh = mod(uv.y - first, storey);
					float band_fade = 1.0 - smoothstep(0.1, 0.35, fw.y);
					float lit_edge = 1.0 - smoothstep(0.05, 0.09 + fw_aa.y * 0.5, abs(bh - 0.05));
					float shade_b = (1.0 - smoothstep(0.1, 0.3 + fw_aa.y * 0.5, bh)) * smoothstep(0.1 - fw_aa.y * 0.5, 0.1 + fw_aa.y * 0.5, bh);
					wall_col = wall_col * (1.0 + 0.12 * lit_edge * band_fade) * (1.0 - 0.12 * shade_b * band_fade);
				}
				wall_col = mix(wall_col, mix(wall_col * 1.16, vec3(0.80, 0.76, 0.68), 0.45), lintel);
				if (kind == 1) {
					float slab_band = 1.0 - smoothstep(0.06 * storey - fw_aa.y * 0.5, 0.06 * storey + fw_aa.y * 0.5, mod(uv.y, storey));
					wall_col *= 1.0 + 0.08 * slab_band * (1.0 - smoothstep(0.12, 0.35, fw.y));
				}
			} else {
				// brick houses: a concrete sill under each drawn window
				float bay_has_win = bg.y * ((kind != 4 || w.y < 0.5) ? 1.0 : 0.0) * smoothstep(first - fw_aa.y * 0.5, first + fw_aa.y * 0.5, uv.y);
				float sill_x = 1.0 - smoothstep(ww * 0.5 + 0.06 - fw_aa.x * 0.5, ww * 0.5 + 0.06 + fw_aa.x * 0.5, in_bay);
				float sill_y = 1.0 - smoothstep(0.05 - fw_aa.y * 0.5, 0.05 + fw_aa.y * 0.5, abs(in_row - 0.85));
				float b_sill = bay_has_win * sill_x * sill_y;
				wall_col = mix(wall_col, vec3(0.66, 0.62, 0.57), b_sill);
			}
			col = wall_col;
			bump_h = wall_bump;
			if (win_mask > 0.001) {
				bool shutter = kind == 0 && w.y > 0.82;
				if (shutter) {
					float slat = lines(uv.y, 0.1, 0.02, fw.y);
					vec3 shut_col = mix(rich_base, vec3(0.28, 0.42, 0.28), 0.45) * 0.62 * (1.0 - 0.2 * slat);
					col = mix(wall_col, shut_col, win_mask);
					rough = mix(rough, 0.8, win_mask);
					bump_h = mix(wall_bump, 0.006 - 0.004 * slat, win_mask);
					win_cov = win_mask;
				} else {
					float one_m_ndv = 1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
					float grazing = (one_m_ndv * one_m_ndv) * one_m_ndv;
					vec3 lit;
					float mull;
					vec3 g_col = glass(w, bg.x, uv, storey, bay, ww, wh, kind == 5 ? 3.0 : 0.9, first, fw_aa, lit, mull, block ? 0.42 : 0.36, grazing);
					vec3 win_col = mix(g_col, frame_color, w.z);
					col = mix(wall_col, win_col, win_mask);
					rough = mix(rough, 0.12, win_mask);
					float glass_bump = mix(-0.015, 0.006, mull);
					bump_h = mix(wall_bump, mix(glass_bump, 0.008, w.z), win_mask);
					win_cov = win_mask;
					win_glass = win_mask * (1.0 - w.z);
					glow = lit * win_mask * (1.0 - w.z);
				}
			}
		}
		// the front door on houses and farms (kept clear of wall corners)
		float door_x = fract(uv.x / 11.0 + v_seed);
		if ((kind == 0 || kind == 4 || kind == 5) && v_wall_len > 2.2 && min(uv.x, v_wall_len - uv.x) > 0.65 && uv.y < 2.2 && uv.y > 0.15 && door_x > 0.46 && door_x < 0.55) {
			vec3 door = mix(vec3(0.16, 0.075, 0.035), ACCENTS[int(fract(v_seed * 4.1) * 6.0)] * 0.38, step(0.6, fract(v_seed * 2.9)));
			col = door * (0.9 + 0.2 * lines(uv.x, 0.33, 0.03, fw.x));
			rough = 0.6;
			win_cov = 0.0;
			win_glass = 0.0;
			glow = vec3(0.0);
		}
	}
	float wall_streak = 0.0;
	if (v_face < 0.5) {
		// weathering: rain streaks running down from the top, and a stone or concrete plinth
		// broad, faint stains rather than thin dark lines (a headlight on the wall turned the thin ones into scratches)
		float streak_fade = (1.0 - smoothstep(0.1, 0.4, fw.x)) * (1.0 - win_glass); // none once a pixel spans a few cm
		if (streak_fade > 0.001) {
			float streak = texture(grain, vec2(uv.x * 0.3, uv.y * 0.03 + v_seed)).r;
			wall_streak = smoothstep(0.45, 0.85, streak) * streak_fade;
			col *= 1.0 - 0.06 * wall_streak;
		}
		float plinth = 1.0 - smoothstep(0.55 - fw_aa.y * 0.5, 0.55 + fw_aa.y * 0.5, uv.y);
		if (kind != 3 && kind != 2) {
			vec3 plinth_tone = mix(vec3(0.20, 0.19, 0.18), vec3(0.30, 0.25, 0.20), step(0.45, fract(v_seed * 9.1)));
			col = mix(col, plinth_tone * (0.85 + 0.3 * g), plinth * 0.90 * (1.0 - win_cov));
		}
		// Ground-contact ambient occlusion: tight seam where the wall meets ground/pavement + soft lower-wall grounding
		float foot_tight = 1.0 - smoothstep(0.0, 0.42, uv.y);
		float foot_soft = 1.0 - smoothstep(0.0, 1.45, uv.y);
		float foot_ao = (foot_tight * 0.22 + foot_soft * 0.12) * mix(1.0, 0.35, win_glass) * (1.0 - snow * 0.5);
		col *= 1.0 - foot_ao;
		// corner quoins and a cornice, read from the wall's own length and top (see the header)
		if (v_wall_len > 2.0 && (kind == 0 || kind == 4 || kind == 5 || kind == 7) && !brick) {
			float de = min(uv.x, v_wall_len - uv.x);
			float course = floor(uv.y / 0.3);
			float qw = 0.5 + 0.22 * mod(course, 2.0);
			float quoin = (1.0 - smoothstep(qw - 0.01 - fw_aa.x * 0.5, qw + 0.01 + fw_aa.x * 0.5, de)) * step(0.55, uv.y) * step(uv.y, max(v_top, 4.0) - 0.4) * step(0.0, de) * (kind == 7 ? step(3.0, uv.y) : 1.0);
			vec3 quoin_col = mix(vec3(0.72, 0.68, 0.60), col * 1.15, 0.30) * (0.9 + 0.2 * g) * (1.0 - 0.22 * lines(uv.y, 0.3, 0.025, fw.y));
			col = mix(col, quoin_col, quoin * 0.9 * (1.0 - win_cov));
		}
		// Subtle vertical corner-edge crevice darkening so adjoining facades separate crisply
		if (v_wall_len > 2.0) {
			float corner_d = max(min(uv.x, v_wall_len - uv.x), 0.0);
			col *= 1.0 - 0.09 * (1.0 - smoothstep(0.0, 0.35, corner_d)) * (1.0 - win_cov);
		}
		if (v_top > 2.0) {
			float d_top = max(v_top - uv.y, 0.0);
			// Soft under-eave / roof-overhang ambient occlusion shading on every facade with a known eave height
			float eave_reach = (kind == 0 || kind == 4 || kind == 5) ? 1.15 : 0.70;
			float eave_ao = (1.0 - smoothstep(0.0, eave_reach, d_top)) * mix(1.0, 0.45, win_glass);
			col *= 1.0 - 0.24 * eave_ao;
			if (kind != 2 && kind != 3 && kind != 6) {
				// a lit cornice band at the eave, the shadow it throws just below
				float band = 1.0 - smoothstep(0.18 - fw_aa.y * 0.5, 0.23 + fw_aa.y * 0.5, d_top);
				float shade = smoothstep(0.18 - fw_aa.y * 0.5, 0.25 + fw_aa.y * 0.5, d_top) * (1.0 - smoothstep(0.25, 0.62, d_top));
				vec3 cornice_col = mix(col * 1.18, vec3(0.76, 0.72, 0.64), 0.35);
				col = mix(col, cornice_col, band * (1.0 - win_cov)) * (1.0 - 0.20 * shade * (1.0 - win_cov));
			}
		}
	}
	float spec = mix(0.35, 0.8, win_glass);
	float w_eff = clamp(max(wet, rain * 0.75), 0.0, 1.0);
	if (w_eff > 0.001 || snow > 0.001) {
		vec3 wn = normalize(world_normal);
		float up = clamp(wn.y, 0.0, 1.0);
		if (w_eff > 0.001) {
			// roofs and windward walls soak more; a strip under the eave stays slightly sheltered
			float wind_face = smoothstep(-0.2, 0.8, dot(wn.xz, normalize(vec2(0.75, 0.65))));
			float exposed = mix(0.45 + 0.55 * wind_face, 1.0, smoothstep(0.1, 0.5, up));
			if (v_face < 0.5 && v_top > 2.0) {
				exposed *= mix(0.65, 1.0, smoothstep(0.0, 0.8, v_top - uv.y));
			}
			float w_surf = clamp(w_eff * exposed + rain * exposed * wall_streak * 0.25, 0.0, 1.0);
			col *= mix(1.0, mix(0.68, 0.9, win_glass), w_surf);
			// keep wet vertical walls matte enough that headlights do not blow out into a specular blob
			float wet_rough = mix(v_face > 0.5 ? 0.26 : max(rough * 0.48, 0.36), rough * 0.7, win_glass);
			rough = mix(rough, wet_rough, w_surf);
			spec = mix(spec, mix(0.48, spec, win_glass), w_surf);
		}
		if (snow > 0.001) {
			float sn = g * 0.45 + g2 * 0.55;
			float snow_cover = snow * smoothstep(0.30, 0.70, up + (sn - 0.5) * 0.32);
			if (v_face < 0.5) {
				// subtle ground-level snow drift at the foot of walls (below shop glazing)
				float drift = smoothstep(0.30, 0.0, uv.y) * smoothstep(0.32, 0.75, sn) * 0.55 * (1.0 - win_glass);
				snow_cover = max(snow_cover, snow * drift);
			}
			snow_cover = clamp(snow_cover, 0.0, 1.0);
			vec3 snow_col = vec3(0.90, 0.93, 0.98) * (0.91 + 0.15 * sn);
			col = mix(col, snow_col, snow_cover * 0.92);
			rough = mix(rough, 0.85, snow_cover);
			metal *= 1.0 - snow_cover;
			spec = mix(spec, 0.25, snow_cover);
		}
	}
	// Screen-space micro-normal perturbation from brick, roof, rib, and window-frame height cues (fwidth + distance-faded)
	float bump_fade = (1.0 - smoothstep(0.012, 0.045, max(fw.x, fw.y))) * (1.0 - smoothstep(18.0, 48.0, -VERTEX.z));
	if (bump_fade > 0.001) {
		vec3 dpdx = dFdx(VERTEX);
		vec3 dpdy = dFdy(VERTEX);
		float dhdx = dFdx(bump_h);
		float dhdy = dFdy(bump_h);
		vec3 n = normalize(NORMAL);
		vec3 r1 = cross(dpdy, n);
		vec3 r2 = cross(n, dpdx);
		float det = dot(dpdx, r1);
		if (abs(det) > 1e-10) {
			vec3 surf_grad = sign(det) * (dhdx * r1 + dhdy * r2) * bump_fade;
			NORMAL = normalize(abs(det) * n - surf_grad);
		}
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	METALLIC = metal;
	SPECULAR = spec;
	EMISSION = glow;
}
