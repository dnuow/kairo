//!HOOK MAIN
//!BIND HOOKED
//!DESC KAIRO gentle sharpen
vec4 hook() {
    vec4 center = HOOKED_tex(HOOKED_pos);
    vec3 average = (HOOKED_texOff(vec2(-1.0, 0.0)).rgb +
                    HOOKED_texOff(vec2(1.0, 0.0)).rgb +
                    HOOKED_texOff(vec2(0.0, -1.0)).rgb +
                    HOOKED_texOff(vec2(0.0, 1.0)).rgb) * 0.25;
    vec3 difference = clamp(center.rgb - average, vec3(-0.035), vec3(0.035));
    return vec4(clamp(center.rgb + difference * 0.35, 0.0, 1.0), center.a);
}
