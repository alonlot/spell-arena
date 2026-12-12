// Sky for every time of day: the HDR panorama by day, blended into a procedural sky for dusk
// and night (gradient, sun glow, noise clouds lit by the sun, stars, moon).
shader_type sky;

uniform sampler2D panorama : source_color, filter_linear;
uniform sampler2D cloud_noise : filter_linear_mipmap, repeat_enable;
uniform float day_mix = 1.0;            // 1 = panorama only
uniform float pano_energy = 1.0;
uniform vec3 zenith : source_color = vec3(0.12, 0.2, 0.42);
uniform vec3 horizon : source_color = vec3(0.95, 0.55, 0.3);
uniform vec3 ground_col : source_color = vec3(0.12, 0.1, 0.09);
uniform vec3 sun_dir = vec3(0.0, 0.1, -1.0);   // toward the sun
uniform vec3 sun_col : source_color = vec3(1.0, 0.6, 0.3);
uniform float sun_size = 0.9995;
uniform float sun_glow = 1.0;
uniform vec3 moon_dir = vec3(0.3, 0.6, 0.7);
uniform float moon_amt = 0.0;
uniform float stars = 0.0;
uniform float cloud_amt = 0.5;
uniform vec3 cloud_col : source_color = vec3(1.0, 0.7, 0.5);
uniform vec3 cloud_shadow : source_color = vec3(0.3, 0.25, 0.3);

float hash(vec3 p) {
	p = fract(p * vec3(443.897, 441.423, 437.195));
	p += dot(p, p.yzx + 19.19);
	return fract((p.x + p.y) * p.z);
}

void sky() {
	vec3 d = EYEDIR;
	vec3 col = vec3(0.0);
	if (day_mix > 0.001) {
		col = texture(panorama, SKY_COORDS).rgb * pano_energy;
	}
	if (day_mix < 0.999) {
		float y = d.y;
		float t = pow(clamp(1.0 - max(y, 0.0), 0.0, 1.0), 4.0);
		vec3 sky = mix(zenith, horizon, t);
		// warm glow around the sun, wider near the horizon
		float sd = max(dot(d, normalize(sun_dir)), 0.0);
		sky += sun_col * (pow(sd, 6.0) * 0.6 + pow(sd, 64.0) * 1.2) * sun_glow;
		// clouds: a noise layer on a flat ceiling, lit from the sun side
		if (y > 0.0) {
			vec2 cuv = d.xz / (y + 0.12) * 0.18;
			float c = texture(cloud_noise, cuv).r;
			float c2 = texture(cloud_noise, cuv * 2.7 + 0.3).r;
			float cov = smoothstep(0.45, 0.75, c * 0.75 + c2 * 0.35) * cloud_amt * smoothstep(0.0, 0.12, y);
			vec3 cl = mix(cloud_shadow, cloud_col, clamp(pow(sd, 3.0) * 1.4 + c2 * 0.4, 0.0, 1.0));
			sky = mix(sky, cl, cov);
			// stars, hidden by clouds
			vec3 sp = floor(d * 380.0);
			float s = step(0.9975, hash(sp)) * hash(sp + 3.1);
			sky += vec3(0.9, 0.95, 1.0) * s * stars * (1.0 - cov) * smoothstep(0.0, 0.25, y) * 3.0;
		}
		// sun and moon discs
		{
			float sdisc = smoothstep(sun_size, sun_size + 0.0003, dot(d, normalize(sun_dir)));
			sky += sun_col * sdisc * 12.0 * sun_glow;
			float md = dot(d, normalize(moon_dir));
			float moon = smoothstep(0.99955, 0.9997, md);
			sky += vec3(0.85, 0.9, 1.0) * moon * moon_amt * 3.0;
			sky += vec3(0.25, 0.32, 0.5) * pow(max(md, 0.0), 40.0) * moon_amt * 0.3;
		}
		// below the horizon
		sky = mix(sky, ground_col, smoothstep(0.0, -0.08, y));
		col = mix(sky, col, day_mix);
	}
	COLOR = col;
}
