// A clear coat's mirror: an alpha-blended pass over the paint (and, with other uniforms, the glass and the lamp lenses)
// that adds what a glossy surface would reflect, with a dual-lobe Fresnel weight: the sky's gradient, a crisp horizon,
// a broken skyline of trees and houses just above it, dark ground with warm horizon bounce along lower panels below it,
// a sharp sun glint with smooth satin roll-off across curved bodywork, and soft overhead streetlight/floodlight bands
// sweeping across bonnet and roof at night. Kept out of panel gaps (vertex colour), fades with distance, with night
// (set_night) and on damaged paint (the per-car "coat" uniform).
// Drawn by race_car_visual.gd, which keeps sky_*, ground, sun_* and night in step with the world.
shader_type spatial;
render_mode blend_mix, unshaded, depth_draw_never, cull_back, fog_disabled, shadows_disabled;

uniform vec3 sky_top : source_color = vec3(0.38, 0.56, 0.82);
uniform vec3 sky_horizon : source_color = vec3(0.78, 0.84, 0.9);
uniform vec3 ground : source_color = vec3(0.06, 0.06, 0.065); ///< the road and verge the paint mirrors below the horizon
uniform vec3 sun_dir = vec3(0.42, 0.78, 0.46);                  ///< towards the sun, world space
uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.85);
uniform float sun_power = 1.0;
uniform float strength = 0.65;  ///< overall weight (set_night lowers it after dark)
uniform float f0 = 0.07;        ///< reflectance face-on: 0.04 is bare clear coat, more for glass and lenses
uniform float skyline = 1.0;    ///< 0 hides the trees and houses
uniform float exposure = 1.7;   ///< the real sky is far brighter than the screen's white, so the mirror is too
uniform float use_vertex_color = 1.0;
uniform float night : hint_range(0.0, 1.0) = 0.0;
instance uniform float coat : instance_index(3) = 1.0;

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	vec3 wn = normalize(world_normal);
	vec3 r = normalize((INV_VIEW_MATRIX * vec4(reflect(-v, n), 0.0)).xyz);
	float nv = clamp(dot(n, v), 0.0, 1.0);
	float one_minus_nv = 1.0 - nv;

	// Dual-lobe clearcoat Fresnel: crisp mirror lacquer lobe + subtle broad satin shoulder on curved bodywork
	float F_coat = f0 + (1.0 - f0) * pow(one_minus_nv, 5.0);
	float F_satin = pow(one_minus_nv, 2.2) * 0.14 * use_vertex_color;
	float F = clamp(F_coat + F_satin * (1.0 - F_coat), 0.0, 1.0);
	float h = r.y;

	// the sky: horizon haze up into the zenith blue
	vec3 sky = mix(sky_horizon, sky_top, smoothstep(0.0, 0.75, h));
	sky = mix(sky, vec3(dot(sky, vec3(0.3, 0.59, 0.11))), 0.42); // lacquer mirrors hazy white more than saturated blue
	// a broken skyline (world-fixed, so it slides along the panels as the car turns)
	float az = atan(r.x, r.z);
	float sk = 0.03 + 0.016 * sin(az * 3.0 + 1.0) + 0.012 * sin(az * 7.0 + 2.3) + 0.010 * sin(az * 17.0 + 0.4) + 0.008 * sin(az * 31.0);
	sk = max(sk, 0.0) * skyline;
	vec3 dark = mix(ground * 1.8, sky_horizon * 0.25, 0.55);
	vec3 up = mix(dark, sky, smoothstep(sk, sk + 0.012, h));

	// below the horizon: dark tarmac grounding the car plus subtle warm golden-hour horizon bounce on lower side panels
	float warm_sky = clamp((sky_horizon.r - sky_horizon.b) * 2.2, 0.0, 1.0) * (1.0 - night);
	float side_wrap = smoothstep(0.65, 0.05, abs(wn.y)) * smoothstep(-0.55, 0.05, h);
	vec3 horizon_bounce = mix(sky_horizon, sun_color * 0.85, 0.35 * warm_sky) * (0.11 + 0.14 * warm_sky);
	vec3 down = ground * mix(1.55, 0.55, smoothstep(0.0, -0.7, h))
		+ sky_horizon * 0.11 * exp(min(h, 0.0) * 16.0)
		+ horizon_bounce * side_wrap * (1.0 - night * 0.85);
	vec3 env = mix(down, up, smoothstep(-0.006, 0.006, h));

	// the sun: tight mirror disc, wider clearcoat glare, and smooth satin/metallic curvature roll-off on bodywork
	float sd = max(dot(r, normalize(sun_dir)), 0.0);
	float curve_satin = pow(1.0 - abs(nv - 0.45), 3.0) * use_vertex_color;
	float sun_roll = pow(sd, 16.0) * (0.18 + 0.16 * curve_satin);
	env += sun_color * (pow(sd, 1200.0) * 60.0 + pow(sd, 90.0) * 1.25 + sun_roll) * sun_power * (1.0 - night * 0.92);

	float fade = 1.0 - smoothstep(60.0, 160.0, length(VERTEX));
	float vc = mix(1.0, COLOR.r, use_vertex_color);
	float a_env = clamp(F * strength * coat * fade * vc, 0.0, 1.0);

	// Soft overhead streetlight / circuit floodlight reflection bands sweeping across bonnet and roof at night
	vec3 out_col = env * exposure;
	float a_tot = a_env;
	if (night > 0.05) {
		float up_mask = smoothstep(0.08, 0.65, r.y) * smoothstep(-0.05, 0.35, wn.y);
		vec2 lamp_p = world_pos.xz * 0.038 + r.xz * (0.28 / max(r.y, 0.28));
		float s1 = clamp(0.5 + 0.5 * sin(lamp_p.x * 6.28318 + sin(lamp_p.y * 1.9) * 0.65), 0.0, 1.0);
		float s2 = clamp(0.5 + 0.5 * sin(lamp_p.y * 6.28318 - sin(lamp_p.x * 1.7) * 0.65), 0.0, 1.0);
		float band1 = pow(s1, 6.0) * smoothstep(0.25, 0.85, 0.5 + 0.5 * cos(lamp_p.y * 3.14159));
		float band2 = pow(s2, 8.0) * smoothstep(0.30, 0.85, 0.5 + 0.5 * cos(lamp_p.x * 3.14159 + 1.1));
		float ribbon = clamp(band1 * 0.75 + band2 * 0.55, 0.0, 1.0) * up_mask;
		vec3 sodium = vec3(1.0, 0.72, 0.40);
		vec3 flood = vec3(0.76, 0.86, 1.0);
		vec3 lamp_col = mix(sodium, flood, clamp(band2 / max(band1 + band2, 0.001), 0.0, 1.0));
		float n_w = smoothstep(0.05, 0.55, night) * coat * fade * vc;
		float band_a = clamp(ribbon * (0.14 + 0.34 * F_coat) * n_w, 0.0, 0.28);
		if (band_a > 0.0001) {
			vec3 night_bands = lamp_col * (0.95 + 0.35 * F_coat);
			a_tot = clamp(a_env + band_a * (1.0 - a_env), 0.0, 1.0);
			out_col = (out_col * a_env + night_bands * band_a * (1.0 - a_env)) / max(a_tot, 1e-4);
		}
	}

	ALBEDO = out_col;
	ALPHA = a_tot;
}
