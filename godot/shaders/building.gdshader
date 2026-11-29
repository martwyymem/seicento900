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

const vec3 BRICKS[4] = vec3[](vec3(0.21, 0.075, 0.05), vec3(0.16, 0.065, 0.045), vec3(0.25, 0.11, 0.07), vec3(0.15, 0.075, 0.055));
// shop sign bands and the painted accent strips on renovated blocks (linear)
const vec3 ACCENTS[6] = vec3[](vec3(0.55, 0.08, 0.05), vec3(0.05, 0.18, 0.45), vec3(0.08, 0.35, 0.12),
	vec3(0.75, 0.42, 0.03), vec3(0.42, 0.12, 0.30), vec3(0.06, 0.32, 0.36));
const vec3 CURTAINS[4] = vec3[](vec3(0.85, 0.82, 0.74), vec3(0.75, 0.55, 0.40), vec3(0.55, 0.62, 0.70), vec3(0.80, 0.78, 0.60));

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

// 1 if the window in the bay holding x lies wholly on this wall, so none is cut off at a corner.
float fits_wall(float x, float bay, float w) {
	if (v_wall_len < 0.5) {
		return 1.0;
	}
	float c = (floor(x / bay) + 0.5) * bay;
	return step(0.7, c - w * 0.5) * step(c + w * 0.5, v_wall_len - 0.7);
}

// A window grid on a wall: returns (inside window 0/1, the window's id hash, frame 0/1).
vec3 windows(vec2 uv, float bay, float storey, float w, float h, float sill, float first_row) {
	float bx = uv.x / bay;
	float row = floor((uv.y - first_row) / storey);
	vec2 f = vec2(fract(bx), fract((uv.y - first_row) / storey));
	float hw = w / bay * 0.5;
	float lo = sill / storey;
	float hi = (sill + h) / storey;
	float inside = step(0.5 - hw, f.x) * step(f.x, 0.5 + hw) * step(lo, f.y) * step(f.y, hi) * step(0.0, row)
		* step(first_row, uv.y) * fits_wall(uv.x, bay, w);
	float fw = 0.08 / bay;
	float fh = 0.08 / storey;
	float frame = inside * (1.0 - step(0.5 - hw + fw, f.x) * step(f.x, 0.5 + hw - fw) * step(lo + fh, f.y) * step(f.y, hi - fh));
	return vec3(inside, hash12(vec2(floor(bx), row) + v_seed * 7.13), frame);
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
// blind or a curtain behind some, a mullion, and after dark a lit room (its own colour and brightness) or a dark one.
// `ww`, `wh` and `sill` are the window's size on the wall; its position in the pane comes from the bay and storey.
vec3 glass(vec3 w, vec2 uv, float storey, float bay, float ww, float wh, float sill, float first, out vec3 glow, float lit_share, float grazing) {
	float hw = ww / bay * 0.5;
	float lx = (fract(uv.x / bay) - (0.5 - hw)) / (2.0 * hw);
	float ly = (fract((uv.y - first) / storey) - sill / storey) / (wh / storey);
	// the glass: what it mirrors (a bright sky above, dark ground below) over a dim room, lifted gently at grazing angles
	float refl = (0.55 + 0.45 * fract(w.y * 53.7)) * mix(0.88, 1.18, grazing);
	vec3 sky = mix(vec3(0.22, 0.3, 0.4), vec3(0.62, 0.74, 0.9), smoothstep(0.0, 1.0, ly)) * refl;
	vec3 g = mix(glass_color * 0.35, sky, clamp(0.5 + 0.2 * w.y + 0.14 * grazing, 0.0, 0.92));
	// a roller blind or a curtain, more in the upper part of the pane
	float blind_h = 0.2 + 0.7 * fract(w.y * 9.31);
	float blind = step(0.62, fract(w.y * 13.7)) * step(1.0 - blind_h, ly);
	vec3 cloth = CURTAINS[int(fract(w.y * 31.1) * 4.0)];
	g = mix(g, cloth * 0.55 * (0.8 + 0.2 * ly), blind * 0.9);
	float curtain = step(0.45, fract(w.y * 17.3)) * (1.0 - blind);
	float side = min(lx, 1.0 - lx);
	g = mix(g, cloth * 0.32, curtain * smoothstep(0.32, 0.12, side) * 0.8);
	// the reveal: shadow under the lintel, on the jamb, light on the sill
	float rev = smoothstep(0.86, 1.0, ly) * 0.58 + smoothstep(0.11, 0.0, lx) * 0.45;
	g *= 1.0 - rev;
	g += vec3(0.14, 0.14, 0.13) * smoothstep(0.14, 0.0, ly) * 0.4;
	// the mullion splitting the pane in two
	float mull = 1.0 - smoothstep(0.03, 0.05, abs(fract(uv.x / bay) - 0.5) * bay);
	g = mix(g, frame_color, mull);
	// a lit room with per-room warm/cool hue variation and soft ceiling-to-wall interior colour gradient
	float on = step(w.y, lit_share) * night;
	float hue = fract(w.y * 71.3 + v_seed * 1.9);
	float tint_v = fract(w.y * 41.7);
	float strength = 0.48 + 0.60 * fract(w.y * 23.9); // up to ~1.08: rich and coloured under night exposure, never clipped white
	vec3 lamp_hi = lamp_colour(hue, tint_v);
	vec3 lamp_lo = mix(lamp_hi * vec3(0.95, 0.82, 0.72), lamp_hi * (0.55 + 0.55 * cloth), 0.35);
	vec3 lamp = mix(lamp_lo, lamp_hi, smoothstep(0.12, 0.82, ly)) * strength;
	float room = 0.64 + 0.36 * smoothstep(0.0, 0.72, ly) * (1.0 - 0.5 * abs(lx - 0.5)); // brighter near ceiling fixture, dimmer at jambs
	lamp *= room * (1.0 - 0.65 * blind) * (1.0 - 0.45 * curtain * smoothstep(0.32, 0.12, side));
	glow = lamp * on * (1.0 - mull) * (1.0 - rev * 0.6);
	return g;
}

void fragment() {
	vec3 base = COLOR.rgb;
	vec2 uv = UV;
	vec2 fw = fwidth(uv);
	float g = texture(grain, world_pos.xz * 0.11 + world_pos.y * 0.07).r;
	float g2 = texture(grain, world_pos.xz * 0.023 + world_pos.y * 0.019).r;
	vec3 col = base * (0.9 + 0.2 * g);
	float rough = 0.88;
	float metal = 0.0;
	vec3 glow = vec3(0.0);
	bool is_window = false;
	float grazing = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 3.0);
	int kind = int(v_kind + 0.5);
	float pick = fract(v_seed * 17.31);
	// bare red brick: a fifth of houses, a third of farms, most churches, half the halls (the mine buildings)
	bool brick = v_face < 0.5 && ((kind == 0 && pick < 0.2) || (kind == 4 && pick < 0.35) || kind == 5 || (kind == 2 && pick < 0.5));
	if (brick) {
		vec3 b = BRICKS[int(fract(v_seed * 5.7) * 4.0)];
		// the baked brick texture (1.5 m = 6 bricks x 20 courses); the seed shifts it so two walls never repeat in step
		vec4 bt = texture(tex_brick, uv / TEX_M + vec2(fract(v_seed * 3.1), fract(v_seed * 7.3)));
		b *= 0.55 + 0.9 * bt.rgb;
		col = mix(b, vec3(0.42, 0.40, 0.36), bt.a * 0.75) * (0.88 + 0.24 * g);
		rough = 0.92;
	}
	if (v_face > 0.5) {
		// roofs: clay or concrete tiles in courses, flat roofs of tar paper with seams, patches and puddle stains
		if (kind == 0 || kind == 4 || kind == 5) {
			// UV is metres across and up the slope, so the 1.5 m texture's 5 courses of 0.3 m run eave to ridge
			vec4 rt = texture(tex_roof, uv / TEX_M + vec2(fract(v_seed * 5.3), 0.0));
			col *= 0.45 + 1.1 * rt.r * (0.85 + 0.3 * rt.b);
			// moss and soot gathered in patches, plus subtle gutter/eave weathering at the bottom of the slope
			col = mix(col, vec3(0.06, 0.07, 0.04), smoothstep(0.35, 0.9, rt.g * 0.6 + g2 * 0.5) * 0.35);
			col *= 1.0 - 0.10 * (1.0 - smoothstep(0.0, 0.75, uv.y));
		} else {
			float seam = lines(uv.x + uv.y * 0.02, 1.0, 0.05, fw.x);
			col *= (0.78 + 0.3 * texture(grain, world_pos.xz * 0.05).r) * (1.0 - 0.12 * seam);
			col = mix(col, col * 0.6, smoothstep(0.6, 0.75, g2) * 0.6);
			metal = kind == 2 ? 0.1 : 0.0;
		}
		rough = 0.9;
	} else if ((kind == 2 || kind == 6) && !brick) {
		// halls: ribbed metal cladding, a band of high windows, roller doors on the ground
		float rib = lines(uv.x, 0.8, 0.12, fw.x);
		col *= 0.95 - 0.1 * rib;
		col *= 0.97 + 0.06 * step(fract(uv.y / 12.0 + v_seed), 0.5) * step(4.5, uv.y);
		metal = 0.2;
		rough = 0.55;
		vec3 w = windows(uv, 6.0, 100.0, 4.6, 1.1, 0.0, 5.2);
		if (w.x > 0.5 && uv.y < 6.3) {
			is_window = w.z < 0.5;
			col = mix(glass_color, frame_color * 0.6, w.z);
			rough = 0.15;
			vec3 hall_l = mix(vec3(1.0, 0.78, 0.46), vec3(0.74, 0.90, 0.98), step(0.58, fract(w.y * 19.3 + v_seed)));
			glow = hall_l * (0.85 + 0.35 * fract(w.y * 37.1)) * step(w.y, 0.45) * night * (1.0 - w.z);
		}
		float door_x = fract(uv.x / 18.0 + v_seed);
		if (uv.y < 4.2 && door_x > 0.35 && door_x < 0.6) {
			col = base * 0.6 * (0.85 + 0.15 * lines(uv.y, 0.12, 0.03, fw.y));
		}
	} else if (kind == 2) {
		// brick halls: tall windows with arched-looking lintels, a stone sill band
		vec3 w = windows(uv, 5.0, 7.0, 2.0, 4.2, 1.6, 0.0);
		float lintel = step(abs(fract(uv.x / 5.0) - 0.5) * 5.0, 1.25) * step(abs(fract(uv.y / 7.0) - (5.95 / 7.0)) * 7.0, 0.22);
		col = mix(col, col * 0.75, lintel);
		if (w.x > 0.5) {
			is_window = w.z < 0.5;
			float pane = max(lines(uv.x, 0.5, 0.05, fw.x), lines(uv.y, 0.6, 0.05, fw.y));
			col = mix(glass_color * (0.7 + 0.4 * w.y), frame_color * 0.35, max(w.z, pane));
			rough = 0.2;
			vec3 brick_l = mix(vec3(1.0, 0.74, 0.40), vec3(0.76, 0.88, 0.98), step(0.65, fract(w.y * 23.7 + v_seed)));
			glow = brick_l * (0.85 + 0.35 * fract(w.y * 43.1)) * step(w.y, 0.3) * night * (1.0 - w.z);
		}
	} else if (kind == 3) {
		if (pick < 0.45) {
			// garden sheds: vertical boards
			col *= 0.88 + 0.12 * hash12(vec2(floor(uv.x / 0.18), v_seed)) - 0.15 * lines(uv.x, 0.18, 0.02, fw.x);
			rough = 0.95;
		} else {
			// garages: a ribbed up-and-over door
			float door_x = fract(uv.x / 3.2 + v_seed);
			if (uv.y < 2.1 && door_x > 0.12 && door_x < 0.88) {
				vec3 door = ACCENTS[int(fract(v_seed * 9.3) * 6.0)] * 0.5 + base * 0.25;
				col = door * (0.9 + 0.1 * g) * (1.0 - 0.18 * lines(uv.y, 0.15, 0.02, fw.y));
				metal = 0.3;
				rough = 0.5;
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
		vec3 w = windows(uv, bay, storey, ww, wh, kind == 5 ? 3.0 : 0.9, first);
		float column = floor(uv.x / bay);
		float in_row = fract((uv.y - first) / storey) * storey;
		float in_bay = abs(fract(uv.x / bay) - 0.5) * bay;
		if (block) {
			// wielka płyta: a panel joint at every floor and every two bays, a painted accent strip on some
			float joint = max(lines(uv.y, storey, 0.04, fw.y), lines(uv.x, bay * 2.0, 0.04, fw.x));
			col *= 1.0 - 0.18 * joint;
			float strip = step(0.55, pick) * step(abs(fract(column / 9.0 + v_seed) - 0.5) * 9.0, 0.6);
			col = mix(col, ACCENTS[int(fract(v_seed * 3.3) * 6.0)] * (0.8 + 0.2 * g) + col * 0.15, strip * 0.85);
			// loggias stacked in some columns: a dark recess with a solid balcony front below the window
			float loggia = step(hash12(vec2(column, v_seed * 3.1)), 0.32) * step(storey, uv.y);
			if (loggia > 0.5 && in_bay < bay * 0.47) {
				if (in_row < 1.0) {
					col = mix(col * 1.05, ACCENTS[int(fract(column * 0.37 + v_seed) * 6.0)] * 0.6, step(0.7, pick) * 0.6);
					col *= 1.0 - 0.3 * smoothstep(0.9, 1.0, in_row);
				} else {
					col = base * 0.28 + glass_color * 0.25;
					w.x = step(0.9, in_row) * step(in_row, 2.5) * step(in_bay, 0.6);
					w.z = 0.0;
				}
			}
			// the stairwell: a glass-block strip up the middle of the wall
			float stair = step(abs(fract(uv.x / (bay * 7.0) + v_seed) - 0.5) * bay * 7.0, 0.5) * step(1.5, uv.y);
			if (stair > 0.5) {
				col = vec3(0.45, 0.5, 0.5) * (0.8 + 0.2 * max(lines(uv.x, 0.2, 0.03, fw.x), lines(uv.y, 0.2, 0.03, fw.y)));
				vec3 stair_l = mix(vec3(1.0, 0.82, 0.52), vec3(0.74, 0.92, 0.86), step(0.5, fract(v_seed * 11.3)));
				glow = stair_l * night * 0.18 * step(0.4, fract(v_seed * 6.1));
				w.x = 0.0;
			}
		}
		if (shop && uv.y < 3.0) {
			// a glazed shop front under a coloured sign band, a darker pillar between the windows
			vec3 sign_c = ACCENTS[int(fract(v_seed * 7.7) * 6.0)];
			float unit = floor(uv.x / 6.0 + v_seed); // one shop per 6 m of front
			float uh = hash12(vec2(unit, v_seed * 13.0));
			float pillar = step(abs(fract(uv.x / 6.0 + v_seed) - 0.5) * 6.0, 0.35);
			if (uv.y > 2.45) {
				// the sign: lettering blocks on a coloured board, backlit after dark
				vec3 board = mix(sign_c, ACCENTS[int(fract(uh * 5.1) * 6.0)], step(0.6, uh));
				float letters = step(0.35, hash12(vec2(floor(uv.x / 0.22), unit))) * step(abs(uv.y - 2.725), 0.12) * step(abs(fract(uv.x / 6.0 + v_seed) - 0.5) * 6.0, 2.3);
				col = mix(board * 0.85, vec3(0.95, 0.94, 0.9), letters);
				col = mix(col, board * 0.5, 1.0 - smoothstep(0.0, 0.05, min(uv.y - 2.45, 3.0 - uv.y)));
				// backlit after dark in its own colour: the board glows, the letters a warm light tinted by it, kept under
				// the night exposure's white point (letters at 1.8 clipped the whole band to white and bloomed)
				vec3 lettering = mix(vec3(1.0, 0.9, 0.72), board * 1.4 + 0.15, 0.35);
				glow = (board * 0.55 * (1.0 - letters) + lettering * letters * 0.5) * night;
				rough = 0.35;
			} else if (uv.y > 0.35 && pillar < 0.5) {
				is_window = true;
				float ly = (uv.y - 0.35) / 2.1;
				// day: the street and the sky in the glass over a dim interior with shelves
				vec3 sky = mix(vec3(0.18, 0.24, 0.3), vec3(0.45, 0.58, 0.72), smoothstep(0.0, 1.0, ly));
				vec3 inside = mix(vec3(0.05, 0.045, 0.04), vec3(0.2, 0.17, 0.12), step(0.5, fract(uv.y * 2.4)) * 0.3);
				col = mix(sky, inside + sky * 0.35, 0.5);
				float mul = max(lines(uv.x, 1.5, 0.06, fw.x), step(2.35, uv.y));
				col = mix(col, frame_color * 0.4, mul);
				col = mix(col, vec3(0.9, 0.85, 0.7) * 0.3, step(0.4, uv.y) * step(uv.y, 1.6) * 0.15 * g);
				// night: a lit interior, each shop in its own light, shelves and a brighter floor
				float open_ = step(0.3, hash12(vec2(unit, 5.0)));
				vec3 shop_l = mix(lamp_colour(uh, fract(uh * 17.3)), vec3(1.0, 0.92, 0.78), 0.35);
				float shelf = 0.75 + 0.25 * step(0.5, fract(uv.y * 2.4 + uh));
				float up = 0.7 + 0.5 * smoothstep(0.0, 1.0, ly);
				glow = shop_l * open_ * shelf * up * night * 0.42 * (1.0 - mul); // a lit interior, not a light box
				rough = 0.08;
			} else {
				col = base * 0.6;
			}
		} else if (w.x > 0.5 && (kind != 4 || w.y < 0.5)) {
			is_window = w.z < 0.5;
			bool shutter = kind == 0 && w.y > 0.82;
			vec3 lit;
			vec3 pane = glass(w, uv, storey, bay, ww, wh, kind == 5 ? 3.0 : 0.9, first, lit, block ? 0.42 : 0.36, grazing);
			col = shutter ? base * vec3(0.55, 0.62, 0.55) * (1.0 - 0.2 * lines(uv.y, 0.1, 0.02, fw.y)) : mix(pane, frame_color, w.z);
			rough = shutter ? 0.8 : 0.12;
			glow = shutter ? vec3(0.0) : lit * (1.0 - w.z);
		} else if (!brick) {
			// plaster: a little roughcast, a light sill under every window and a lintel over it
			float sill_band = step(in_bay, ww * 0.5 + 0.08) * step(abs(in_row - 0.84), 0.06) * step(first, uv.y);
			float lintel = step(in_bay, ww * 0.5 + 0.05) * step(abs(in_row - (0.9 + wh + 0.12)), 0.1) * step(first, uv.y) * step(0.5, float(kind == 0 || kind == 4));
			// plaster from the baked texture: roughcast, smooth with trowel marks, or (on blocks) prefab concrete
			vec3 pl = texture(tex_wall, uv / TEX_M + vec2(fract(v_seed * 11.7), fract(v_seed * 5.9))).rgb;
			float variant = kind == 1 ? pl.b : (pick < 0.5 ? pl.r : pl.g);
			col *= 0.84 + 0.32 * variant;
			col = mix(col, vec3(0.82, 0.8, 0.76), sill_band * 0.8);
			// rain runs off every sill and stains the wall below it; prefab panels are each a shade apart
			float drip = step(in_bay, ww * 0.42) * smoothstep(0.0, 0.86, in_row) * (1.0 - smoothstep(0.86, 0.9, in_row)) * step(first, uv.y) * step(storey * 0.99, uv.y + first);
			float drip_n = smoothstep(0.35, 0.8, texture(grain, vec2(uv.x * 1.7, uv.y * 0.2 + v_seed)).r);
			col *= 1.0 - 0.16 * drip * (0.45 + 0.55 * drip_n) * (1.0 - smoothstep(0.1, 0.4, fw.x));
			if (kind == 1) {
				col *= 0.95 + 0.1 * hash12(vec2(floor(uv.x / (bay * 2.0)), floor(uv.y / storey)) + v_seed * 31.0);
			}
			// a moulded band at each floor on some houses and halls, a lit edge over a shadow
			if (kind != 1 && fract(v_seed * 3.7) > 0.5 && uv.y > first + storey * 0.9) {
				float bh = mod(uv.y - first, storey);
				float lit_edge = 1.0 - smoothstep(0.05, 0.09, abs(bh - 0.05));
				float shade_b = (1.0 - smoothstep(0.1, 0.3, bh)) * step(0.1, bh);
				col = col * (1.0 + 0.1 * lit_edge * (1.0 - smoothstep(0.1, 0.4, fw.y))) * (1.0 - 0.1 * shade_b * (1.0 - smoothstep(0.1, 0.4, fw.y)));
			}
			col = mix(col, col * 1.1 + 0.03, lintel);
			if (kind == 1 && fract(uv.y / storey) < 0.06) {
				col *= 1.08;
			}
		} else if (w.x < 0.5) {
			// brick houses: a concrete sill under each window
			col = mix(col, vec3(0.6, 0.58, 0.55), fits_wall(uv.x, bay, ww) * step(in_bay, ww * 0.5 + 0.06) * step(abs(in_row - 0.85), 0.05) * step(first, uv.y));
		}
		// the front door on houses and farms
		float door_x = fract(uv.x / 11.0 + v_seed);
		if ((kind == 0 || kind == 4 || kind == 5) && uv.y < 2.2 && uv.y > 0.15 && door_x > 0.46 && door_x < 0.55) {
			vec3 door = mix(vec3(0.12, 0.06, 0.03), ACCENTS[int(fract(v_seed * 4.1) * 6.0)] * 0.3, step(0.6, fract(v_seed * 2.9)));
			col = door * (0.9 + 0.2 * lines(uv.x, 0.33, 0.03, fw.x));
			rough = 0.6;
		}
	}
	float wall_streak = 0.0;
	if (v_face < 0.5) {
		// weathering: rain streaks running down from the top, and a stone or concrete plinth
		// broad, faint stains rather than thin dark lines (a headlight on the wall turned the thin ones into scratches)
		float streak = texture(grain, vec2(uv.x * 0.3, uv.y * 0.03 + v_seed)).r;
		float streak_fade = 1.0 - smoothstep(0.1, 0.4, fw.x); // and none once a pixel spans a few cm
		wall_streak = smoothstep(0.45, 0.85, streak) * streak_fade * (is_window ? 0.0 : 1.0);
		col *= 1.0 - 0.06 * wall_streak;
		float plinth = 1.0 - step(0.55, uv.y);
		if (!is_window && kind != 3 && kind != 2) {
			col = mix(col, vec3(0.32, 0.31, 0.29) * (0.85 + 0.3 * g), plinth * 0.85);
		}
		// Ground-contact ambient occlusion: tight seam where the wall meets ground/pavement + soft lower-wall grounding
		float foot_tight = 1.0 - smoothstep(0.0, 0.42, uv.y);
		float foot_soft = 1.0 - smoothstep(0.0, 1.45, uv.y);
		float foot_ao = (foot_tight * 0.22 + foot_soft * 0.12) * (is_window ? 0.35 : 1.0) * (1.0 - snow * 0.5);
		col *= 1.0 - foot_ao;
		// corner quoins and a cornice, read from the wall's own length and top (see the header)
		if (!is_window && v_wall_len > 2.0 && (kind == 0 || kind == 4 || kind == 5 || kind == 7) && !brick) {
			float de = min(uv.x, v_wall_len - uv.x);
			float course = floor(uv.y / 0.3);
			float qw = 0.5 + 0.22 * mod(course, 2.0);
			float quoin = (1.0 - smoothstep(qw - 0.01, qw + 0.01, de)) * step(0.55, uv.y) * step(uv.y, max(v_top, 4.0) - 0.4) * step(0.0, de) * (kind == 7 ? step(3.0, uv.y) : 1.0);
			col = mix(col, mix(vec3(0.62, 0.6, 0.56), col * 1.12, 0.35) * (0.9 + 0.2 * g) * (1.0 - 0.2 * lines(uv.y, 0.3, 0.025, fw.y)), quoin * 0.9);
		}
		// Subtle vertical corner-edge crevice darkening so adjoining facades separate crisply
		if (!is_window && v_wall_len > 2.0) {
			float corner_d = max(min(uv.x, v_wall_len - uv.x), 0.0);
			col *= 1.0 - 0.08 * (1.0 - smoothstep(0.0, 0.35, corner_d));
		}
		if (v_top > 2.0) {
			float d_top = max(v_top - uv.y, 0.0);
			// Soft under-eave / roof-overhang ambient occlusion shading on every facade with a known eave height
			float eave_reach = (kind == 0 || kind == 4 || kind == 5) ? 1.15 : 0.70;
			float eave_ao = (1.0 - smoothstep(0.0, eave_reach, d_top)) * (is_window ? 0.45 : 1.0);
			col *= 1.0 - 0.24 * eave_ao;
			if (!is_window && kind != 2 && kind != 3 && kind != 6) {
				// a lit cornice band at the eave, the shadow it throws just below
				float band = 1.0 - smoothstep(0.18, 0.23, d_top);
				float shade = smoothstep(0.18, 0.25, d_top) * (1.0 - smoothstep(0.25, 0.62, d_top));
				col = col * (1.0 + 0.12 * band) * (1.0 - 0.14 * shade);
			}
		}
	}
	vec3 wn = normalize(world_normal);
	float up = clamp(wn.y, 0.0, 1.0);
	float spec = is_window ? 0.8 : 0.35;
	float w_eff = clamp(max(wet, rain * 0.75), 0.0, 1.0);
	if (w_eff > 0.001) {
		// roofs and windward walls soak more; a strip under the eave stays slightly sheltered
		float wind_face = smoothstep(-0.2, 0.8, dot(wn.xz, normalize(vec2(0.75, 0.65))));
		float exposed = mix(0.45 + 0.55 * wind_face, 1.0, smoothstep(0.1, 0.5, up));
		if (v_face < 0.5 && v_top > 2.0) {
			exposed *= mix(0.65, 1.0, smoothstep(0.0, 0.8, v_top - uv.y));
		}
		float w_surf = clamp(w_eff * exposed + rain * exposed * wall_streak * 0.25, 0.0, 1.0);
		col *= mix(1.0, is_window ? 0.9 : 0.68, w_surf);
		// keep wet vertical walls matte enough that headlights do not blow out into a specular blob
		float wet_rough = is_window ? rough * 0.7 : (v_face > 0.5 ? 0.26 : max(rough * 0.48, 0.36));
		rough = mix(rough, wet_rough, w_surf);
		if (!is_window) {
			spec = mix(spec, 0.48, w_surf);
		}
	}
	if (snow > 0.001) {
		float sn = g * 0.45 + g2 * 0.55;
		float snow_cover = snow * smoothstep(0.30, 0.70, up + (sn - 0.5) * 0.32);
		if (v_face < 0.5 && !is_window) {
			// subtle ground-level snow drift at the foot of walls (below shop glazing)
			float drift = smoothstep(0.30, 0.0, uv.y) * smoothstep(0.32, 0.75, sn) * 0.55;
			snow_cover = max(snow_cover, snow * drift);
		}
		snow_cover = clamp(snow_cover, 0.0, 1.0);
		vec3 snow_col = vec3(0.90, 0.93, 0.98) * (0.91 + 0.15 * sn);
		col = mix(col, snow_col, snow_cover * 0.92);
		rough = mix(rough, 0.85, snow_cover);
		metal *= 1.0 - snow_cover;
		spec = mix(spec, 0.25, snow_cover);
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	METALLIC = metal;
	SPECULAR = spec;
	EMISSION = glow;
}
