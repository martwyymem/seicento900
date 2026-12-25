// Front air-intake grille: a dark satin diamond mesh (the "Grille" surface of the Details mesh), found from the vertex
// position because the model has no UVs. The pattern fades to its average with distance so it never shimmers, and stays
// satin charcoal plastic so direct sunlight never throws a blinding glare blob across the nose.
shader_type spatial;

uniform float cell : hint_range(20.0, 200.0) = 78.0; // diamonds per metre
varying vec3 lp;
varying vec3 ln;

void vertex() {
	lp = VERTEX;
	ln = NORMAL;
}

void fragment() {
	// Blend front (xy) and wrapped corner (zy) projections by local normal X so corners don't stretch
	float side = smoothstep(0.25, 0.75, abs(normalize(ln).x));

	vec2 q_xy = lp.xy * cell;
	vec2 d_xy = vec2(q_xy.x + q_xy.y, q_xy.x - q_xy.y) * 0.7071;
	vec2 sf_xy = fract(d_xy) - 0.5;
	vec2 f_xy = abs(sf_xy);
	float m_xy = max(f_xy.x, f_xy.y);
	float wire_xy = smoothstep(0.30, 0.44, m_xy);
	float w_xy = fwidth(d_xy.x) + fwidth(d_xy.y);
	float kx_xy = smoothstep(-0.04, 0.04, f_xy.x - f_xy.y);
	vec2 gd_xy = normalize(mix(vec2(0.0, sign(sf_xy.y)), vec2(sign(sf_xy.x), 0.0), kx_xy) + vec2(1e-5));
	vec2 gq_xy = vec2(gd_xy.x + gd_xy.y, gd_xy.x - gd_xy.y) * 0.7071;
	float bevel_xy = smoothstep(0.26, 0.36, m_xy) * (1.0 - smoothstep(0.42, 0.50, m_xy));

	vec2 q_zy = lp.zy * cell;
	vec2 d_zy = vec2(q_zy.x + q_zy.y, q_zy.x - q_zy.y) * 0.7071;
	vec2 sf_zy = fract(d_zy) - 0.5;
	vec2 f_zy = abs(sf_zy);
	float m_zy = max(f_zy.x, f_zy.y);
	float wire_zy = smoothstep(0.30, 0.44, m_zy);
	float w_zy = fwidth(d_zy.x) + fwidth(d_zy.y);
	float kx_zy = smoothstep(-0.04, 0.04, f_zy.x - f_zy.y);
	vec2 gd_zy = normalize(mix(vec2(0.0, sign(sf_zy.y)), vec2(sign(sf_zy.x), 0.0), kx_zy) + vec2(1e-5));
	vec2 gq_zy = vec2(gd_zy.x + gd_zy.y, gd_zy.x - gd_zy.y) * 0.7071;
	float bevel_zy = smoothstep(0.26, 0.36, m_zy) * (1.0 - smoothstep(0.42, 0.50, m_zy));

	float w = mix(w_xy, w_zy, side);
	float fade = 1.0 - smoothstep(0.35, 0.9, w);
	float wire = mix(0.22, mix(wire_xy, wire_zy, side), fade); // far away: the average

	vec3 local_bevel = mix(
		vec3(-gq_xy * bevel_xy, 0.0),
		vec3(0.0, -gq_zy.y * bevel_zy, -gq_zy.x * bevel_zy),
		side
	);
	vec3 view_bevel = mat3(VIEW_MATRIX) * (MODEL_NORMAL_MATRIX * local_bevel);
	NORMAL = normalize(NORMAL + view_bevel * (0.22 * fade));

	ALBEDO = mix(vec3(0.002), vec3(0.065, 0.068, 0.072), wire);
	METALLIC = wire * 0.14;
	ROUGHNESS = mix(0.95, 0.40, wire);
	SPECULAR = mix(0.05, 0.48, wire);
}
