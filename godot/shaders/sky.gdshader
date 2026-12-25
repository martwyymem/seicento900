// Seicento sky: procedural gradient, sun and moon discs, drifting clouds and stars, with optional
// HDRI panoramas blended on top. race_world.gd drives every uniform from the time of day and weather.
// Each HDRI is turned about the vertical axis so its own sun lines up with the game's sun.
shader_type sky;
render_mode use_debanding;

uniform vec3 top_color : source_color = vec3(0.29, 0.44, 0.61);
uniform vec3 horizon_color : source_color = vec3(0.64, 0.71, 0.8);
uniform vec3 ground_color : source_color = vec3(0.13, 0.16, 0.13);
uniform vec3 glow_color : source_color = vec3(0.91, 0.52, 0.35);
uniform float glow_amount = 0.0;
uniform float sky_energy = 1.0;
uniform float night = 0.0;
uniform float overcast = 0.0;

uniform vec3 sun_dir = vec3(0.0, 0.7, -0.7); // toward the real sun (may be below the horizon)
uniform vec3 moon_dir = vec3(0.0, 0.6, 0.8);
uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.86);
uniform float sun_disc = 1.0;

uniform sampler2D cloud_noise : filter_linear_mipmap, repeat_enable;
uniform float cloud_cover = 0.35;
uniform float cloud_speed = 0.004;
uniform vec3 cloud_lit : source_color = vec3(1.0);
uniform vec3 cloud_shade : source_color = vec3(0.55, 0.6, 0.68);
uniform float star_amount = 0.0;
uniform float cloud_opacity = 1.0;
// race_world.gd's look (the defaults keep the plain look for other callers, e.g. the open world):
uniform float cloud_paint = 0.0; // 1 = painted clouds: crisper edges, lit sun-side rims, darker bellies
uniform float halo_amount = 0.0; // a wide warm aureole round the sun
uniform float hdri_saturation = 1.0; // > 1 deepens the clear panoramas' pale blue
// after dark: a town's or a floodlit circuit's light glowing low on the horizon and lighting the cloud bellies
uniform vec3 city_glow : source_color = vec3(0.0);

// HDRI layers: A and B are two clear-sky times of day, O is an overcast sky.
uniform sampler2D hdri_a : filter_linear, repeat_enable, hint_default_black;
uniform sampler2D hdri_b : filter_linear, repeat_enable, hint_default_black;
uniform sampler2D hdri_o : filter_linear, repeat_enable, hint_default_black;
uniform float hdri_rot_a = 0.0;
uniform float hdri_rot_b = 0.0;
uniform float hdri_rot_o = 0.0;
uniform float hdri_gain_a = 1.0;
uniform float hdri_gain_b = 1.0;
uniform float hdri_gain_o = 1.0;
uniform float hdri_ab = 0.0; // 0 = all A, 1 = all B
uniform float hdri_mix = 0.0; // clear HDRI over the procedural sky
uniform float hdri_o_mix = 0.0; // overcast HDRI over everything
uniform float hdri_clamp = 48.0; // keeps a raw HDRI sun from flooding reflections and bloom
uniform vec3 hdri_tint = vec3(1.0); // the clear panoramas' colour cast (a night blue over the grey night panoramas)


float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

vec3 panorama_uv(sampler2D tex, float u, float v) {
	return min(texture(tex, vec2(u, v)).rgb, vec3(hdri_clamp));
}

vec3 procedural(vec3 d, vec3 sdir, bool cubemap_pass) {
	float up = d.y;
	vec3 col;
	if (up < 0.0) {
		// the ground side fades to a dim, horizon-tinted floor
		col = mix(horizon_color * 0.62, ground_color, clamp(-up * 6.0, 0.0, 1.0));
		col += city_glow * exp(-abs(up) * 7.0);
		return col;
	}
	float h = clamp(up, 0.0, 1.0);
	col = mix(horizon_color, top_color, pow(h, 0.55));
	// warm band hugging the horizon on the sun's side at dawn and dusk
	vec3 hor_d = normalize(vec3(d.x, 0.0, d.z) + 1e-5);
	vec3 hor_s = normalize(vec3(sdir.x, 0.0, sdir.z) + 1e-5);
	float az_sun = dot(hor_d, hor_s);
	if (glow_amount > 0.001) {
		float toward_sun = max(az_sun, 0.0);
		float band = exp(-up * 9.0) * (0.35 + 0.65 * (toward_sun * toward_sun * toward_sun));
		col = mix(col, glow_color, clamp(band * glow_amount, 0.0, 1.0));
	}
	// Atmospheric Mie forward scattering: warm golden-hour / dusk dome near the low sun horizon
	float warm_atm = clamp(glow_amount + max(halo_amount - 0.35, 0.0) * 0.85, 0.0, 1.0) * (1.0 - overcast) * (1.0 - night);
	if (warm_atm > 0.001) {
		float sd_mie = dot(d, sdir);
		if (sd_mie > 0.0) {
			float mie_air = exp(-h * 4.2) * smoothstep(0.0, 0.08, h + 0.02);
			float sd2 = sd_mie * sd_mie;
			float sd4 = sd2 * sd2;
			float mie_phase = sd4 * 0.35 + pow(sd_mie, 14.0) * 0.45;
			vec3 mie_tint = mix(sun_color, glow_color, 0.55);
			col += mie_tint * mie_phase * mie_air * warm_atm * 0.42;
		}
	}
	// Subtle cool anti-solar twilight deepening opposite the low sun for 360-degree horizon depth
	float anti_sun = max(-az_sun, 0.0);
	if (anti_sun > 0.001 && glow_amount > 0.001) {
		col *= 1.0 - vec3(0.10, 0.07, 0.0) * exp(-h * 5.0) * (anti_sun * anti_sun) * glow_amount * (1.0 - overcast) * (1.0 - night);
	}
	col += city_glow * exp(-up * 7.0);

	// stars, twinkling a little and hidden by cloud, daylight, and radiance cubemap passes
	if (!cubemap_pass && star_amount > 0.001) {
		vec3 cell = floor(d * 260.0);
		float r = hash13(cell);
		float star = step(0.9965, r) * smoothstep(0.0, 0.25, up);
		if (star > 0.0) {
			float tw = 0.7 + 0.3 * sin(TIME * (1.0 + r * 3.0) + r * 60.0);
			col += vec3(0.9, 0.93, 1.0) * star * tw * star_amount * (1.0 - overcast) * 2.5;
		}
	}
	return col;
}

// Cloud layer as (colour, coverage); drawn over both the procedural sky and the HDRIs.
vec4 clouds(vec3 d, vec3 sdir, bool cubemap_pass) {
	float up = d.y;
	if (up <= 0.0) {
		return vec4(0.0);
	}
	vec2 p = d.xz / (up + 0.12) * 0.22;
	vec2 wind = vec2(TIME * cloud_speed, TIME * cloud_speed * 0.35);
	float n = texture(cloud_noise, p + wind).r * 0.65 + texture(cloud_noise, p * 2.7 - wind * 1.6).r * 0.35;
	float cover = mix(cloud_cover, 0.92, overcast);
	float paint = cloud_paint * (1.0 - overcast);
	float dens = smoothstep(1.0 - cover, 1.0 - cover + mix(0.32, 0.16, paint), n) * smoothstep(0.0, 0.12, up);
	if (dens <= 0.001) {
		return vec4(0.0);
	}
	float lit = clamp(0.55 + 0.45 * dot(normalize(vec3(d.x, 0.0, d.z) + 1e-5), normalize(vec3(sdir.x, 0.0, sdir.z) + 1e-5)), 0.0, 1.0);
	// directional self-shadowing (1 sun-side density tap) + deeper cloud bellies and crisp silver-lining rims
	vec2 sun_xz = normalize(vec2(sdir.x, sdir.z) + 1e-5);
	float n_sun = texture(cloud_noise, p + wind + sun_xz * 0.024).r;
	float self_lit = clamp(0.55 + (n - n_sun) * 2.2, 0.0, 1.0);
	float core = smoothstep(1.0 - cover + 0.06, 1.0 - cover + 0.48, n);
	float depth_k = mix(0.45, 1.0, paint) * (1.0 - overcast * 0.7) * (1.0 - night * 0.85);
	lit = mix(lit, clamp(lit * (1.12 - core * 0.52) * (0.72 + 0.42 * self_lit) + 0.08, 0.0, 1.0), depth_k);
	vec3 cloud = mix(cloud_shade, cloud_lit, lit * (1.0 - overcast * 0.6));
	if (!cubemap_pass && night < 0.999) {
		float sun_dot = dot(d, sdir);
		if (sun_dot > 0.0) {
			float edge_thin = smoothstep(0.0, 0.35, dens) * (1.0 - core * 0.85);
			float sd2 = sun_dot * sun_dot;
			float sd4 = sd2 * sd2;
			float sd10 = sd4 * sd4 * sd2;
			float rim = (sd10 * 0.55 + pow(sun_dot, 36.0) * 0.65) * edge_thin * (1.0 - overcast * 0.85) * (1.0 - night);
			vec3 rim_col = mix(cloud_lit, mix(sun_color, glow_color, glow_amount * 0.6) * 1.25, 0.4 + 0.45 * glow_amount);
			cloud += rim_col * rim * mix(0.38, 0.68, paint);
		}
	}
	cloud = mix(cloud, glow_color * 1.2, glow_amount * 0.45 * (1.0 - overcast));
	cloud += city_glow * 1.6 * exp(-up * 3.0);
	return vec4(cloud, dens * 0.92);
}

void sky() {
	vec3 d = EYEDIR;
	vec3 sdir = normalize(sun_dir);
	vec3 col = vec3(0.0);

	float base_u = 0.0;
	float base_v = 0.0;
	bool need_hdri = (hdri_mix > 0.001 && hdri_o_mix < 0.999) || hdri_o_mix > 0.001;
	if (need_hdri) {
		base_u = atan(d.x, -d.z) / TAU + 0.5;
		base_v = acos(clamp(d.y, -1.0, 1.0)) / PI;
	}

	if (hdri_o_mix < 0.999) {
		if (hdri_mix < 0.999) {
			col = procedural(d, sdir, AT_CUBEMAP_PASS) * sky_energy;
			// sun and moon discs (the radiance pass skips them so reflections do not get a hot spot)
			if (!AT_CUBEMAP_PASS && d.y > -0.02) {
				float sd = dot(d, sdir);
				if (sd > 0.0 && night < 0.999) {
					float disc = smoothstep(0.99985, 0.99993, sd);
					float halo = pow(sd, 900.0) * 0.6 + pow(sd, 40.0) * 0.12;
					col += sun_color * (disc * 22.0 + halo * 2.0) * sun_disc * (1.0 - overcast * 0.92) * (1.0 - night);
					// a wide warm Mie aureole around the sun, richest at golden hour and dusk
					if (halo_amount > 0.001) {
						vec3 aureole_col = mix(sun_color, glow_color, clamp(glow_amount * 0.45, 0.0, 0.45));
						float sd2 = sd * sd;
						float sd4 = sd2 * sd2;
						col += aureole_col * (sd4 * sd4) * 0.21 * halo_amount * (1.0 - overcast) * (1.0 - night);
					}
				}
				if (night > 0.001) {
					float md = dot(d, normalize(moon_dir));
					if (md > 0.0) {
						float moon = smoothstep(0.99955, 0.99968, md);
						col += vec3(0.85, 0.88, 0.95) * (moon * 3.0 + pow(md, 400.0) * 0.25) * night * (1.0 - overcast * 0.85);
					}
				}
			}
		}

		if (hdri_mix > 0.001) {
			vec3 hd;
			if (hdri_ab <= 0.001) {
				hd = panorama_uv(hdri_a, base_u + hdri_rot_a / TAU, base_v) * hdri_gain_a;
			} else if (hdri_ab >= 0.999) {
				hd = panorama_uv(hdri_b, base_u + hdri_rot_b / TAU, base_v) * hdri_gain_b;
			} else {
				vec3 ha = panorama_uv(hdri_a, base_u + hdri_rot_a / TAU, base_v) * hdri_gain_a;
				vec3 hb = panorama_uv(hdri_b, base_u + hdri_rot_b / TAU, base_v) * hdri_gain_b;
				hd = mix(ha, hb, hdri_ab);
			}
			float hl = dot(hd, vec3(0.2126, 0.7152, 0.0722));
			hd = max(mix(vec3(hl), hd, hdri_saturation), vec3(0.0)) * hdri_tint;
			col = hdri_mix >= 0.999 ? hd : mix(col, hd, hdri_mix);
		}
		if (cloud_opacity > 0.001 && (cloud_cover > 0.001 || overcast > 0.001)) {
			vec4 cl = clouds(d, sdir, AT_CUBEMAP_PASS);
			if (cl.a > 0.001) {
				col = mix(col, cl.rgb * sky_energy, cl.a * cloud_opacity);
			}
		}
	}
	if (hdri_o_mix > 0.001) {
		vec3 ho = panorama_uv(hdri_o, base_u + hdri_rot_o / TAU, base_v) * hdri_gain_o;
		col = hdri_o_mix >= 0.999 ? ho : mix(col, ho, hdri_o_mix);
	}
	COLOR = col;
}
