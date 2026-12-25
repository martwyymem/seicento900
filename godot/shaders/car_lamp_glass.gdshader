// Clear polycarbonate headlamp cover ("LampGlass" surface of the Details mesh): crystal clear with a hard clearcoat
// sheen by day (car_coat.gdshader runs as next_pass for sky reflections), and a soft internal light-scatter veil on the
// front headlamps (lp.z < 0) at night so the whole lamp unit glows smoothly without affecting rear clear tail lenses.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;
#include "res://shaders/car_damage.gdshaderinc"

instance uniform float lit : instance_index(2) = 0.0;
uniform vec2 centre = vec2(0.55, 0.68);
uniform vec2 lamp_half = vec2(0.16, 0.055);
uniform vec3 beam : source_color = vec3(1.0, 0.94, 0.82);
varying vec3 lp;
varying vec3 ln;

void vertex() {
	lp = VERTEX;
	ln = NORMAL;
}

void fragment() {
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	float nv = clamp(dot(n, v), 0.0, 1.0);
	float fresnel = pow(1.0 - nv, 4.0);
	float edge = pow(1.0 - nv, 2.5);

	// Subtle vertical fluted Fresnel lens micro-normals (anti-aliased by distance, wrapped around corners)
	float side = smoothstep(0.25, 0.75, abs(normalize(ln).x));
	float fx = lp.x * 95.0;
	float fz = lp.z * 95.0;
	float flute_x = sin(fx * 6.28318);
	float flute_z = sin(fz * 6.28318);
	float w_flute = mix(fwidth(fx), fwidth(fz), side);
	float flute_fade = 1.0 - smoothstep(0.45, 1.35, w_flute);
	float flute_amp = (0.075 + 0.055 * fresnel) * flute_fade;
	vec3 local_flute = mix(vec3(flute_x, 0.0, 0.0), vec3(0.0, 0.0, flute_z), side);
	vec3 view_flute = mat3(VIEW_MATRIX) * (MODEL_NORMAL_MATRIX * local_flute);
	NORMAL = normalize(n + view_flute * flute_amp);

	// Only front headlamps scatter headlight glow; rear clear tail-lamp lenses (lp.z > 0) stay clear
	float is_front = step(lp.z, 0.0);
	float on = clamp(lit / 3.6, 0.0, 1.0) * is_front;

	vec2 p = vec2(abs(lp.x), lp.y);
	float dx = max(abs(p.x - centre.x) - lamp_half.x * 0.50, 0.0) / max(lamp_half.x * 0.82, 0.05);
	float dy = (p.y - centre.y) / max(lamp_half.y * 1.15, 0.04);
	float spill = exp(-(dx * dx + dy * dy) * 1.65);

	// Edge-thickness darkening at grazing angles so molded polycarbonate/glass rims read solid
	vec3 glass_tint = mix(vec3(0.84, 0.90, 0.96), vec3(0.06, 0.09, 0.12), smoothstep(0.15, 0.85, edge));
	ALBEDO = mix(glass_tint, beam, on * spill * 0.55);
	ALPHA = clamp(mix(0.04, 0.42, edge) + on * (0.13 * spill + 0.04 * fresnel), 0.0, 0.85);
	ROUGHNESS = 0.02;
	SPECULAR = 1.0;
	CLEARCOAT = 1.0;
	CLEARCOAT_ROUGHNESS = 0.0;
	EMISSION = beam * lit * (0.13 * spill + 0.025 * fresnel) * is_front;
	// smashed (car_damage.gdshaderinc): the cover is crazed white round its holes and the glow goes out
	float smashed = lamp_smashed(lp);
	if (smashed > 0.0) {
		float cr = crack_lines(lp.xy + lp.z * 0.3, 34.0);
		ALBEDO = mix(ALBEDO, vec3(0.92), cr * smashed);
		ALPHA = mix(ALPHA, 0.75, cr * smashed);
		EMISSION *= 1.0 - smashed;
	}
}
