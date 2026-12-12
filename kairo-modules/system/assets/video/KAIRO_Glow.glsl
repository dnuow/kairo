//!HOOK MAIN
//!BIND HOOKED
//!DESC KAIRO Glow

#define sampleAt(x,y) HOOKED_tex(HOOKED_pos + HOOKED_pt * vec2(x,y)).rgb
vec4 hook() {
    vec4 src=HOOKED_tex(HOOKED_pos);
    vec3 c=src.rgb;
    const vec3 luma=vec3(0.2126,0.7152,0.0722);
    vec3 n=sampleAt(0,-2), s=sampleAt(0,2);
    vec3 e=sampleAt(2,0), w=sampleAt(-2,0);
    // Sparse two-radius highlight diffusion. Leave flat fields unchanged.
    vec3 nearLight=(n+s+e+w)*0.25;
    vec3 farLight=(sampleAt(6,6)+sampleAt(-6,6)+sampleAt(6,-6)+sampleAt(-6,-6))*0.25;
    vec3 halo=max(mix(nearLight,farLight,0.4)-c,vec3(0.0));
    vec3 outColor=c+halo*0.34*smoothstep(0.36,0.82,dot(max(nearLight,farLight),luma));
    return vec4(outColor,src.a);
}
#undef sampleAt
