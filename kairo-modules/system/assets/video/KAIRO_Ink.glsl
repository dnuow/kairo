//!HOOK MAIN
//!BIND HOOKED
//!DESC KAIRO Ink

#define sampleAt(x,y) HOOKED_tex(HOOKED_pos + HOOKED_pt * vec2(x,y)).rgb
vec4 hook() {
    vec4 src=HOOKED_tex(HOOKED_pos);
    vec3 c=src.rgb;
    const vec3 luma=vec3(0.2126,0.7152,0.0722);
    vec3 n=sampleAt(0,-1), s=sampleAt(0,1);
    vec3 e=sampleAt(1,0), w=sampleAt(-1,0);
    // Reinforce dark ridges bounded by brighter pixels on opposite sides.
    float ridge=max(min(dot(n-c,luma),dot(s-c,luma)),min(dot(e-c,luma),dot(w-c,luma)));
    float ink=smoothstep(0.015,0.14,ridge)*min(0.115,max(ridge,0.0)*0.55);
    vec3 outColor=c-min(max(c,vec3(0.0)),vec3(ink));
    return vec4(outColor,src.a);
}
#undef sampleAt
