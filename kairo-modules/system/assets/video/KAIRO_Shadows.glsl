//!HOOK MAIN
//!BIND HOOKED
//!DESC KAIRO Shadows

vec4 hook() {
    vec4 src = HOOKED_tex(HOOKED_pos);
    vec3 w = clamp(src.rgb, 0.0, 1.0);
    src.rgb += 0.42 * w * (1.0-w) * (1.0-w);
    return src;
}
