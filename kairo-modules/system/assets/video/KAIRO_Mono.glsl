//!HOOK MAIN
//!BIND HOOKED
//!DESC KAIRO Mono

vec4 hook() {
    vec4 src = HOOKED_tex(HOOKED_pos);
    src.rgb = vec3(dot(src.rgb, vec3(0.2126, 0.7152, 0.0722)));
    return src;
}
