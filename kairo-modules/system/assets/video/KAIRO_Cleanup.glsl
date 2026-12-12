//!HOOK MAIN
//!BIND HOOKED
//!DESC KAIRO Cleanup

#define sampleAt(x,y) HOOKED_tex(HOOKED_pos + HOOKED_pt * vec2(x,y)).rgb
vec4 hook() {
    vec4 src=HOOKED_tex(HOOKED_pos);
    vec3 c=src.rgb;
    const vec3 luma=vec3(0.2126,0.7152,0.0722);
    vec3 n=sampleAt(0,-1), s=sampleAt(0,1);
    vec3 e=sampleAt(1,0), w=sampleAt(-1,0);
    // Bilateral cross. Reject neighbours of dissimilar colour, including chroma edges.
    vec4 d=vec4(dot(c-n,c-n),dot(c-s,c-s),dot(c-e,c-e),dot(c-w,c-w));
    vec4 k=exp2(-d*125.0);
    vec3 outColor=(1.4*c+k.x*n+k.y*s+k.z*e+k.w*w)/(1.4+dot(k,vec4(1.0)));
    return vec4(outColor,src.a);
}
#undef sampleAt
