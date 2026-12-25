// Racing water (Monaco harbour, circuit rivers/lakes, Brzeszcze ponds/streams): multi-scale animated
// wave normals with distance anti-aliasing, raindrop impact rings, Schlick Fresnel sky/horizon reflection
// (so water reflects golden-hour and night skies cleanly even with SSR off), animated sun crest glints,
// organic shoreline shallow teal + gentle foam, and full weather response (rain, night, winter snow/frost).
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;

uniform vec3 deep_color : source_color = vec3(0.02, 0.17, 0.23);
uniform vec3 shallow_color : source_color = vec3(0.06, 0.36, 0.4);
uniform sampler2D ripples : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 size = vec2(300.0, 200.0);
uniform float choppy = 1.0;

// Atmosphere & weather uniforms (safe dry daytime defaults for callers that only bind ripples/colours)
uniform vec3 sky_top : source_color = vec3(0.24, 0.48, 0.78);
uniform vec3 sky_horizon : source_color = vec3(0.68, 0.78, 0.88);
uniform vec3 sun_dir = vec3(0.42, 0.68, 0.46);
uniform vec3 sun_color : source_color = vec3(1.0, 0.94, 0.82);
uniform float sun_power = 1.0;
uniform float night : hint_range(0.0, 1.0) = 0.0;
uniform float wet : hint_range(0.0, 1.0) = 0.0;
uniform float rain : hint_range(0.0, 1.0) = 0.0;
uniform float snow : hint_range(0.0, 1.0) = 0.0;

varying vec3 world_pos;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = world_pos.xz;
	float px = length(fwidth(p)); // metres per pixel: fade fine ripples and rain rings in the distance to avoid shimmer
	float cap_fade = 1.0 - smoothstep(0.04, 0.36, px);
	vec2 edge = abs(UV - 0.5) * 2.0;
	float raw_edge = max(edge.x, edge.y);
	float edge_mask = smoothstep(0.30, 0.72, raw_edge);

	// Multi-scale animated wave normals: broad swell + medium chop + rotated fine capillary ripples
	float eff_chop = choppy * (1.0 + 0.45 * rain + 0.20 * wet) * (1.0 - 0.62 * snow);
	vec3 r1 = texture(ripples, p * 0.015 + TIME * vec2(0.008, 0.0045)).rgb;
	vec3 r2 = texture(ripples, p * 0.047 - TIME * vec2(0.0085, 0.013)).rgb;
	vec3 r3 = vec3(0.5, 0.5, 1.0);
	if (cap_fade > 0.001 || edge_mask > 0.001) {
		vec2 p_rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p;
		r3 = texture(ripples, p_rot * 0.145 + TIME * vec2(0.021, -0.016)).rgb;
	}

	vec2 n1 = r1.xy * 2.0 - 1.0;
	vec2 n2 = r2.xy * 2.0 - 1.0;
	vec2 n3 = r3.xy * 2.0 - 1.0;
	vec2 wave_xy = (n1 * 0.46 + n2 * 0.36 + n3 * 0.24 * cap_fade) * eff_chop;

	// Raindrop impact rings when raining (two staggered grids, faded before aliasing)
	if (rain > 0.02) {
		float rain_fade = 1.0 - smoothstep(0.03, 0.24, px);
		if (rain_fade > 0.01) {
			vec2 ring_n = vec2(0.0);
			for (int layer = 0; layer < 2; layer++) {
				float fl = float(layer);
				vec2 rp = p * (3.2 + fl * 1.9) + vec2(fl * 13.7, fl * 29.1);
				vec2 id = floor(rp);
				vec2 f = fract(rp) - 0.5;
				float t = fract(TIME * (1.25 + fl * 0.35) + hash12(id + fl * 5.3) * 7.0);
				vec2 off = (vec2(hash12(id + 3.1 + fl), hash12(id + 7.7 + fl)) - 0.5) * 0.42;
				vec2 d = f + off;
				float dist = length(d);
				float rad = t * 0.42;
				float ring = sin((dist - rad) * 52.0) * smoothstep(0.055, 0.0, abs(dist - rad)) * (1.0 - t);
				ring *= step(hash12(id + 1.3 + fl * 2.7), 0.35 + 0.35 * rain);
				ring_n += normalize(d + 1e-4) * ring;
			}
			wave_xy += ring_n * 0.19 * rain * rain_fade * (1.0 - snow * 0.85);
		}
	}

	// Flatten extreme waves slightly at night to keep reflections calm and glitter-free
	wave_xy *= mix(1.0, 0.65, night);
	vec3 tangent_n = normalize(vec3(wave_xy, 1.0));
	// Water planes face +Y; map wave slope into world space for Fresnel and sun crest glints
	vec3 wn = normalize(vec3(wave_xy.x * 0.72, 1.0, wave_xy.y * 0.72));
	vec3 V = normalize(CAMERA_POSITION_WORLD - world_pos);
	float ndv = clamp(dot(wn, V), 0.0, 1.0);

	// Organic shoreline shallow teal transition + gentle animated shore foam (active where UV approaches edges)
	float shore_n = r1.r * 0.6 + r2.g * 0.4;
	float edge_org = raw_edge + (shore_n - 0.5) * 0.20 * edge_mask;
	float shallow = smoothstep(0.66, 0.98, edge_org);

	// Weather-responsive absorbed water palette (richer deep/shallow in dry, muted in rain, wintry slate in snow)
	vec3 deep_c = mix(deep_color, deep_color * 0.78 + vec3(0.015, 0.025, 0.03), rain * 0.55);
	vec3 shal_c = mix(shallow_color, shallow_color * 0.78 + vec3(0.02, 0.035, 0.04), rain * 0.55);
	if (snow > 0.01) {
		deep_c = mix(deep_c, vec3(0.055, 0.11, 0.16), snow * 0.75);
		shal_c = mix(shal_c, vec3(0.18, 0.28, 0.34), snow * 0.75);
	}
	float depth_var = (r1.r - 0.5) * 0.14;
	vec3 body_col = mix(deep_c, shal_c, clamp(shallow + depth_var * (1.0 - shallow), 0.0, 1.0));

	// Gentle animated shore foam with organic noise breakup + wintry frost rim in snow
	float foam = 0.0;
	float frost = 0.0;
	if (edge_mask > 0.001) {
		float wave_lap = sin(TIME * 1.35 + p.x * 0.24 + p.y * 0.19 + shore_n * 5.2) * 0.5 + 0.5;
		float foam_tex = smoothstep(0.36, 0.74, r2.r * 0.55 + r3.g * 0.45);
		foam = smoothstep(0.84, 0.99, edge_org + wave_lap * 0.045 * edge_mask) * foam_tex * edge_mask * (1.0 - snow * 0.65) * 0.62;
		frost = smoothstep(0.75, 0.98, edge_org + (r2.r - 0.5) * 0.08 * edge_mask) * edge_mask * snow * 0.78;
		vec3 foam_col = mix(vec3(0.84, 0.90, 0.92), vec3(0.20, 0.25, 0.32), night * 0.8);
		vec3 frost_col = mix(vec3(0.82, 0.88, 0.94), vec3(0.22, 0.28, 0.38), night * 0.75);
		body_col = mix(body_col, foam_col, foam);
		body_col = mix(body_col, frost_col, frost);
	}

	// Schlick Fresnel (F0 = 0.02): blend absorbed water with reflected sky/horizon gradient
	float one_m_ndv = 1.0 - ndv;
	float f2 = one_m_ndv * one_m_ndv;
	float F = 0.02 + 0.98 * (f2 * f2 * one_m_ndv);
	float refl_mask = (1.0 - foam * 0.85) * (1.0 - frost * 0.75);
	vec3 R = reflect(-V, wn);
	float rh = clamp(R.y, 0.0, 1.0);
	vec3 refl_sky = mix(sky_horizon, sky_top, pow(max(rh, 1e-4), 0.52));
	// Deepen night sky reflection and slightly mute rain reflection so water stays grounded and glare-free
	refl_sky *= mix(1.0, 0.62, night) * mix(1.0, 0.82, rain);
	if (snow > 0.01) {
		refl_sky = mix(refl_sky, mix(refl_sky, vec3(0.55, 0.64, 0.74) * mix(1.0, 0.25, night), 0.35), snow);
	}

	// Crisp animated sun specular glints dancing across wave crests (suppressed at night and below horizon)
	vec3 sun_glint = vec3(0.0);
	vec3 L = normalize(sun_dir + vec3(0.0, 1e-5, 0.0));
	float sun_up = smoothstep(-0.02, 0.12, L.y);
	if (sun_up > 0.001 && sun_power > 0.001) {
		vec3 H = normalize(L + V + vec3(0.0, 1e-5, 0.0));
		float ndh = max(dot(wn, H), 0.0);
		if (ndh > 0.0) {
			float glint_tight = pow(ndh, mix(240.0, 85.0, rain)) * (0.40 + 0.60 * cap_fade) * 0.90;
			float glint_broad = pow(ndh, 34.0) * 0.18;
			float glint_k = sun_power * sun_up * (1.0 - night * 0.95) * (1.0 - rain * 0.68) * (1.0 - snow * 0.50) * refl_mask;
			sun_glint = min(sun_color * (glint_tight + glint_broad) * glint_k, vec3(1.6));
		}
	}

	// Output: absorbed water colour in ALBEDO, analytical Fresnel sky reflection + sun glints in EMISSION
	// so water reflects golden hour and starry night cleanly even when SSR is disabled
	ALBEDO = body_col * (1.0 - F * 0.68 * refl_mask);
	EMISSION = refl_sky * F * refl_mask * mix(0.58, 0.36, night) + sun_glint;
	ROUGHNESS = clamp(mix(0.05, 0.17, rain) + foam * 0.34 + frost * 0.45 + (1.0 - cap_fade) * 0.06, 0.04, 0.85);
	METALLIC = 0.0;
	SPECULAR = mix(0.55, 0.32, night) * refl_mask;
	NORMAL_MAP = tangent_n * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = mix(0.68, 0.42, night) * (1.0 - frost * 0.6);
}
