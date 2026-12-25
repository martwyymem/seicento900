// The Seicento's tail-lamp lens: red moulded glass with a fine prism pattern, a hard clear-coat sheen, and a glow
// that takes over when the lamps are lit (the per-car instance uniform "glow": about 0.25 for the running lights,
// 1 for the brake lights). Found from vertex positions, because the model has no UVs. The environment reflection
// (car_coat.gdshader) is added as the next pass.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;
#include "res://shaders/car_damage.gdshaderinc"

uniform vec3 tint : source_color = vec3(0.62, 0.012, 0.02);
uniform float cell = 190.0; // prisms per metre
// per car (CarCatalog visual "tail_lamp"; these defaults are the Seicento's): the lens's opacity unlit and lit, and a
// gain on its glow
uniform float alpha_off = 0.58;
uniform float alpha_lit = 0.74;
uniform float glow_gain = 1.0;
uniform float sheen = 1.0; // the lens's sun and sky highlights (specular and clear coat)
instance uniform float glow : instance_index(1) = 0.0;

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
	float fresnel = pow(1.0 - nv, 3.0);

	// Blend rear (xy) and side-wrap (zy) projections by local normal X so wrapped corners don't stripe
	float side = smoothstep(0.25, 0.75, abs(normalize(ln).x));
	vec2 q_xy = lp.xy * cell;
	vec2 q_zy = lp.zy * cell;
	vec2 bump_xy = vec2(sin(q_xy.x * 6.28318 + lp.z * 40.0), sin(q_xy.y * 6.28318));
	vec2 bump_zy = vec2(sin(q_zy.x * 6.28318 + lp.x * 40.0), sin(q_zy.y * 6.28318));
	vec2 bump = mix(bump_xy, bump_zy, side);
	float prism = 0.5 + 0.25 * (bump.x + bump.y); // 0..1 across a facet
	float w = mix(fwidth(q_xy.x) + fwidth(q_xy.y), fwidth(q_zy.x) + fwidth(q_zy.y), side);
	float fade = 1.0 - smoothstep(0.5, 1.4, w);   // the pattern disappears with distance

	// Subtle Fresnel-weighted prism normal breakup on the inner facets
	vec2 fine_xy = vec2(cos(q_xy.x * 12.5664 - q_xy.y * 6.28318), sin(q_xy.y * 12.5664 + q_xy.x * 6.28318));
	vec2 fine_zy = vec2(cos(q_zy.x * 12.5664 - q_zy.y * 6.28318), sin(q_zy.y * 12.5664 + q_zy.x * 6.28318));
	vec2 total_xy = bump_xy * (0.10 + 0.06 * fresnel) + fine_xy * (0.045 * fresnel);
	vec2 total_zy = bump_zy * (0.10 + 0.06 * fresnel) + fine_zy * (0.045 * fresnel);
	vec3 local_bump = mix(vec3(total_xy, 0.0), vec3(0.0, total_zy.y, total_zy.x), side);
	vec3 view_bump = mat3(VIEW_MATRIX) * (MODEL_NORMAL_MATRIX * local_bump);
	NORMAL = normalize(n + view_bump * fade);
	float inner = 0.8 + 0.2 * prism;
	ALBEDO = tint * (0.8 + 0.4 * prism);
	ALPHA = mix(alpha_off, alpha_lit, clamp(glow, 0.0, 1.0));
	ROUGHNESS = 0.05;
	SPECULAR = sheen;
	CLEARCOAT = sheen;
	CLEARCOAT_ROUGHNESS = 0.0;
	// kept moderate and green-free: ACES compresses a bright red channel and lets the green through, so a strong glow
	// read pumpkin orange at dusk (2026-11-21); the lens reads red and the bloom carries the brightness
	EMISSION = vec3(1.0, 0.0, 0.004) * (glow * glow * inner * 0.85 + glow * 0.1) * glow_gain;
	// smashed (car_damage.gdshaderinc): a dark, crazed lens over a dead bulb (opaque, so the lamp behind shows no glow)
	float smashed = lamp_smashed(lp);
	if (smashed > 0.0) {
		float cr = crack_lines(lp.xy + lp.z * 0.3, 30.0);
		ALBEDO = mix(ALBEDO, mix(tint * 0.25, vec3(0.75, 0.62, 0.62), cr), smashed);
		ALPHA = mix(ALPHA, 0.97, smashed);
		ROUGHNESS = mix(ROUGHNESS, 0.35, smashed);
		EMISSION *= 1.0 - smashed;
	}
}
