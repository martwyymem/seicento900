// Grass, gravel and terrain. The colour comes from the circuit palette (or the terrain's vertex colours);
// noise breaks up tiling at several scales and optional photo textures add close-up detail.
// For run-off, UV.x is the lateral offset from the centreline so the edge of the road can wear bare.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled;

uniform vec3 base_color : source_color = vec3(0.4, 0.55, 0.3);
uniform bool use_vertex_color = false;
uniform bool is_runoff = false;
uniform float track_half = 6.0;
uniform bool use_paved = false; // run-off: tarmac next to the track, its width per side in the vertex colour (r left, g right, 32 m per 1.0)
uniform vec3 paved_run_color : source_color = vec3(0.3);
uniform vec3 worn_color : source_color = vec3(0.42, 0.38, 0.3);
uniform float roughness_dry = 0.95;
uniform float wet = 0.0;
uniform float snow : hint_range(0.0, 1.0) = 0.0;
uniform float tuft = 1.0; // grass-like colour variation; lower for gravel and paved run-off
uniform float slope_rock = 1.0;
uniform vec3 rock_color : source_color = vec3(0.42, 0.4, 0.37);
// richer verges (race_world sets it; 0 keeps the plain look for other callers): broad hue drift between warm and
// cool greens, clover and wild flowers up close, mowing stripes and a ragged dirt-and-gravel edge on the run-off
uniform float lush : hint_range(0.0, 1.0) = 0.0;
// the open world's meadows (land map grass that is no field, wood, yard or paving): the bare ground under and beyond
// the planted grass takes the grass's own olive, drier in broad patches, so the edge of the planted ring (vegetation.gd)
// shows no change of colour. 0 keeps the plain ground.
uniform float meadow_amount : hint_range(0.0, 1.0) = 0.0;
uniform vec3 meadow_color : source_color = vec3(0.45, 0.53, 0.2);
uniform vec3 meadow_dry_color : source_color = vec3(0.56, 0.54, 0.25);

uniform sampler2D grain : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D surf_micro : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D surf_macro : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grain_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

uniform bool use_textures = false;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rough_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool has_rough_tex = false;
uniform float tex_scale = 0.35;
uniform float tex_color_mix = 0.3;

// The land map from OpenStreetMap (surroundings.gd): per texel how much is paved (R), farmland (G), bare
// ground (B) and forest (A), over a rectangle of the world's x/z.
uniform bool use_land = false;
uniform sampler2D land_map : filter_linear, repeat_disable;
uniform vec2 land_origin = vec2(0.0);
uniform vec2 land_size = vec2(1.0);
uniform vec3 paved_color : source_color = vec3(0.34, 0.34, 0.33);
uniform vec3 farm_color_a : source_color = vec3(0.62, 0.58, 0.33); // ripe crops
uniform vec3 farm_color_b : source_color = vec3(0.4, 0.5, 0.24); // green crops
uniform vec3 farm_color_c : source_color = vec3(0.42, 0.33, 0.24); // ploughed
uniform vec3 bare_color : source_color = vec3(0.5, 0.43, 0.32);
uniform vec3 forest_floor_color : source_color = vec3(0.2, 0.22, 0.13);

varying vec3 world_pos;
varying vec3 world_normal;
varying vec3 v_col_lin;

float hash_p(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// vertex colours are stored as sRGB
vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_col_lin = use_vertex_color ? to_linear(COLOR.rgb) : base_color;
}

void fragment() {
	vec2 p = world_pos.xz;
	vec2 dpx = dFdx(p);
	vec2 dpy = dFdy(p);
	vec2 fwp = vec2(length(vec2(dpx.x, dpy.x)), length(vec2(dpx.y, dpy.y)));
	float px = length(abs(dpx) + abs(dpy)); // metres per pixel, to fade close-up detail before it shimmers
	vec3 base = v_col_lin;
	float macro = texture(grain, p * 0.0045).r;
	float broad = texture(grain, p * 0.031 + 0.5).r;
	float fine = texture(grain, p * 0.47).r;
	float micro = texture(grain, p * 2.9).r;

	vec3 col;
	float rough = roughness_dry;
	vec3 nmap;
	if (use_textures) {
		// two rotated samples hide the tile repeat
		vec2 tuv = p * tex_scale;
		vec2 tuv2 = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p * tex_scale * 0.37 + 0.31;
		vec3 photo = mix(texture(albedo_tex, tuv).rgb, texture(albedo_tex, tuv2).rgb, smoothstep(0.35, 0.65, broad));
		col = mix(base * photo / max(textureLod(albedo_tex, vec2(0.5), 12.0).rgb, vec3(0.004)), photo, tex_color_mix);
		nmap = texture(normal_tex, tuv).rgb;
		if (has_rough_tex) {
			rough = texture(rough_tex, tuv).r;
		}
	} else {
		col = base * (0.74 + 0.42 * fine + 0.2 * micro);
		nmap = texture(grain_normal, p * 0.35).rgb;
	}
	// patchy colour: sun-bleached and lush areas
	vec3 dry_tint = vec3(1.08, 1.04, 0.84);
	vec3 lush_tint = vec3(0.86, 0.96, 0.86);
	col *= mix(vec3(1.0), mix(lush_tint, dry_tint, smoothstep(0.3, 0.7, macro)), tuft) * (0.8 + 0.4 * broad);
	if (lush > 0.001) {
		float g = tuft * lush;
		// meadows drift between yellow-green and blue-green over a few hundred metres, a little more saturated
		float hue = texture(grain, p * 0.0023 + 0.73).r;
		vec3 drift = mix(vec3(0.84, 1.0, 0.9), vec3(1.1, 1.05, 0.74), smoothstep(0.28, 0.72, hue));
		col = mix(col, col * drift, g);
		float lum = dot(col, vec3(0.299, 0.587, 0.114));
		col = max(mix(vec3(lum), col, 1.0 + 0.2 * g), vec3(0.0));
		// darker clumps and lighter blades, then clover and flowers, only while a pixel is small
		float near = 1.0 - smoothstep(0.015, 0.07, px);
		if (near > 0.001) {
			float clump = texture(grain, p * 1.9 + 0.29).r;
			col *= 1.0 + (clump - 0.5) * 0.3 * g * near;
			float bloom = texture(grain, p * 6.1 + 0.83).r;
			float flowers = smoothstep(0.76, 0.8, bloom) * smoothstep(0.45, 0.7, broad) * near * g;
			vec3 petal = mix(vec3(0.85, 0.82, 0.62), vec3(0.8, 0.68, 0.18), step(0.5, fract(bloom * 37.0)));
			col = mix(col, petal, flowers * 0.55);
		}
	}

	float nmap_depth = use_textures ? 1.0 : 0.45;
	float paved = 0.0;
	if (use_land) {
		vec2 luv = (p - land_origin) / land_size;
		if (luv.x > 0.0 && luv.y > 0.0 && luv.x < 1.0 && luv.y < 1.0) {
			vec4 lm = texture(land_map, luv);
			// farmland: G is 0.35-1 in a field, its value the field's crop; smooth anti-aliased rows + leafy canopy fill
			// so maize and wheat fields never show bare flat soil between stalks or past the far LOD ring
			float field = smoothstep(0.12, 0.3, lm.g);
			if (field > 0.001) {
				float crop = clamp((lm.g - 0.35) / 0.65, 0.0, 1.0);
				vec3 farm = crop < 0.45 ? farm_color_b : (crop < 0.75 ? farm_color_a : farm_color_c);
				farm *= 0.9 + 0.15 * fract(crop * 7.3);
				float row_fade = 1.0 - smoothstep(0.08, 0.55, px);
				float row_wave = row_fade > 0.001 ? (0.5 + 0.5 * sin(dot(p, vec2(0.6, 0.8)) * 8.05)) : 0.5; // 0.78 m row period (matches planted maize rows)
				if (crop < 0.45) {
					// maize understorey and distant canopy: dark shaded troughs + lush mottled foliage + faint pale tassel speckle
					float canopy = texture(grain, p * 0.22 + 0.17).r;
					float leaves = 0.78 + 0.34 * canopy + 0.14 * (fine - 0.5) * row_fade;
					farm *= mix(0.84, 1.08, row_wave * row_fade + 0.5 * (1.0 - row_fade)) * leaves;
					float tassel = smoothstep(0.68, 0.86, fine * 0.65 + canopy * 0.35);
					farm = mix(farm, vec3(0.55, 0.52, 0.26), tassel * 0.18);
				} else if (crop < 0.75) {
					// ripe wheat understorey and distant grain mass: soft row drift + warm sunlit ear mottling
					float grain_tex = texture(grain, p * 0.28 + 0.41).r;
					farm *= mix(0.90, 1.08, row_wave * row_fade + 0.5 * (1.0 - row_fade)) * (0.86 + 0.26 * grain_tex);
				} else {
					// ploughed earth: clean tractor furrows
					farm *= 0.86 + 0.20 * (row_wave * row_fade + 0.5 * (1.0 - row_fade)) * (0.5 + 0.5 * fine);
				}
				col = mix(col, farm * (0.88 + 0.2 * broad), field);
			}
			col = mix(col, forest_floor_color * (0.7 + 0.5 * fine), lm.a * 0.9);
			col = mix(col, bare_color * (0.8 + 0.3 * fine + 0.15 * micro), lm.b);
			if (meadow_amount > 0.0) {
				float meadow_px = (1.0 - field) * (1.0 - lm.a) * (1.0 - lm.b) * (1.0 - smoothstep(0.04, 0.1, lm.r));
				vec3 mc = mix(meadow_color, meadow_dry_color, smoothstep(0.35, 0.75, macro));
				col = mix(col, mc * (0.8 + 0.25 * fine + 0.1 * micro) * (0.9 + 0.2 * broad), meadow_px * meadow_amount);
			}
			paved = smoothstep(0.25, 0.75, lm.r);
			if (paved > 0.01) {
				vec3 pave_c;
				if (px < 0.35) {
					pave_c = paved_color * (0.88 + 0.16 * fine + 0.08 * micro);
					// yards, plazas and car parks: concrete slabs 1 m square or paving blocks, cracked joints, patched dark and stained
					vec2 cell = p / 0.9;
					vec2 id = floor(cell);
					vec2 f = fract(cell);
					float blocks = step(0.45, hash_p(floor(p / 22.0) + 3.0)); // some stretches are laid in small blocks instead
					if (blocks > 0.5) {
						cell = vec2(p.x / 0.2 + 0.5 * mod(floor(p.y / 0.1), 2.0), p.y / 0.1);
						id = floor(cell);
						f = fract(cell);
					}
					vec2 cell_m = blocks > 0.5 ? vec2(0.2, 0.1) : vec2(0.9);
					vec2 e = min(f, 1.0 - f) * cell_m;
					vec2 aa = fwp * 0.8 + 0.002;
					float jw = blocks > 0.5 ? 0.008 : 0.016;
					vec2 jj = 1.0 - smoothstep(vec2(jw * 0.5) - aa, vec2(jw * 0.5) + aa, e);
					float joint = max(jj.x, jj.y) * (1.0 - smoothstep(0.03, 0.09, px));
					float ih = hash_p(id + 9.0);
					vec4 ma = texture(surf_macro, p * 0.25);
					vec4 mi = texture(surf_micro, p);
					pave_c *= (0.86 + 0.28 * ih) * (1.0 - 0.18 * smoothstep(0.35, 0.8, ma.b)) * (0.9 + 0.2 * mi.r);
					pave_c *= 1.0 - 0.25 * ma.g * (1.0 - smoothstep(0.02, 0.07, px));
					pave_c = mix(pave_c, vec3(0.06), joint * 0.7);
					if (blocks > 0.5) {
						float sel = hash_p(floor(p / 2.5) + 5.0);
						pave_c = mix(pave_c, vec3(0.3, 0.14, 0.1) * (0.8 + 0.4 * ih), step(0.8, sel) * 0.9);
					}
					// fade to one tone far off, where a slab is a pixel
					pave_c = mix(pave_c, paved_color * 0.85, smoothstep(0.08, 0.3, px));
				} else {
					pave_c = paved_color * 0.85;
				}
				col = mix(col, pave_c, paved);
				rough = mix(rough, 0.82, paved);
			} else if (paved > 0.0) {
				vec3 pave_c = paved_color * (0.88 + 0.16 * fine + 0.08 * micro);
				col = mix(col, pave_c, paved);
				rough = mix(rough, 0.82, paved);
			}
		}
	}

	// steep ground turns to bare earth and rock
	if (!is_runoff) {
		float steep = smoothstep(0.8, 0.62, abs(world_normal.y)) * slope_rock * (1.0 - paved); // abs: the terrain is two-sided
		col = mix(col, rock_color * (0.8 + 0.4 * fine), steep);
		rough = mix(rough, 0.85, steep);
	} else {
		// tyre-worn strip along the road edge
		float from_edge = abs(UV.x) - track_half;
		float worn = smoothstep(1.6, 0.2, from_edge) * step(0.0, from_edge) * (0.5 + 0.5 * broad);
		if (lush > 0.001) {
			// a ragged band of dirt and gravel where wheels drop off the edge, then mowing stripes along the track
			if (from_edge > 0.0 && from_edge < 1.9) {
				float ragged = 0.55 + 0.9 * texture(grain, vec2(UV.x * 0.3, world_pos.x * 0.11 + world_pos.z * 0.11) + 0.4).r;
				float dirt = smoothstep(1.3 * ragged, 0.15, from_edge);
				worn = mix(worn, max(worn, dirt), lush);
			}
			if (worn > 0.001 && px < 0.065) {
				float stones = smoothstep(0.62, 0.7, texture(grain, p * 4.3 + 0.12).r) * (1.0 - smoothstep(0.02, 0.06, px));
				col *= 1.0 + stones * worn * 0.35 * lush;
			}
			float band = smoothstep(0.42, 0.58, abs(fract(abs(UV.x) / 3.2) - 0.5) * 2.0);
			col *= 1.0 + (band - 0.5) * 0.11 * lush * tuft * smoothstep(0.0, 1.5, from_edge);
		}
		float tarmac = 0.0;
		if (use_paved) {
			float reach = (UV.x < 0.0 ? COLOR.r : COLOR.g) * 32.0;
			tarmac = smoothstep(reach, reach - 0.4, from_edge) * step(0.0, from_edge);
			worn *= 1.0 - tarmac;
		}
		col = mix(col, worn_color * (0.85 + 0.3 * fine), worn * tuft * 0.8);
		col = mix(col, paved_run_color * (0.86 + 0.22 * fine + 0.1 * micro), tarmac);
		rough = mix(rough, 0.86, tarmac);
		nmap_depth = mix(nmap_depth, 0.3, tarmac);
	}

	// meadow: the photo normal map and its roughness light up as thin bright straw-like scratches under
	// headlights and a low moon; keep grass matte, with a gentle normal map
	float meadow = (use_textures ? tuft : clamp(lush * tuft, 0.0, 1.0)) * (1.0 - paved); // the open world has photo grass but no `lush`
	rough = mix(rough, max(rough, 0.92), meadow);
	nmap_depth = mix(nmap_depth, nmap_depth * 0.65, meadow);

	col *= mix(1.0, 0.72, wet);
	if (snow > 0.01) {
		col = mix(col, vec3(0.92, 0.94, 0.98), snow * 0.85);
	}
	ALBEDO = col;
	ROUGHNESS = clamp(mix(rough, rough * 0.62, wet), 0.05, 1.0);
	// no extra specular when wet: wet paved run-off at a grazing angle already mirrors the sky, and more
	// turned it into flat white glare that hid the road edge
	SPECULAR = 0.35;
	NORMAL_MAP = nmap;
	NORMAL_MAP_DEPTH = nmap_depth;
}
