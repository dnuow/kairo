//!HOOK MAIN
//!BIND HOOKED
//!DESC KAIRO soft image
vec4 hook() {
    vec4 center = HOOKED_tex(HOOKED_pos);
    vec3 average = (HOOKED_texOff(vec2(-1.0, 0.0)).rgb +
                    HOOKED_texOff(vec2(1.0, 0.0)).rgb +
                    HOOKED_texOff(vec2(0.0, -1.0)).rgb +
                    HOOKED_texOff(vec2(0.0, 1.0)).rgb) * 0.25;
    return vec4(mix(center.rgb, average, 0.18), center.a);
}
