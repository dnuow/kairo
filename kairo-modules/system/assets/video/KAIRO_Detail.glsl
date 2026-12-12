//!HOOK MAIN
//!BIND HOOKED
//!DESC KAIRO Detail

#define sampleAt(x,y) HOOKED_tex(HOOKED_pos + HOOKED_pt * vec2(x,y)).rgb
vec4 hook() {
    vec4 src=HOOKED_tex(HOOKED_pos);
    vec3 c=src.rgb;
    const vec3 luma=vec3(0.2126,0.7152,0.0722);
    vec3 n=sampleAt(0,-1), s=sampleAt(0,1);
    vec3 e=sampleAt(1,0), w=sampleAt(-1,0);
    // Reduce gain across strong edges and constrain the result to local extrema.
    vec3 lo=min(c,min(min(n,s),min(e,w)));
    vec3 hi=max(c,max(max(n,s),max(e,w)));
    float gain=0.92-0.68*smoothstep(0.08,0.42,dot(hi-lo,luma));
    vec3 outColor=clamp(c+gain*(c-0.25*(n+s+e+w)),lo,hi);
    return vec4(outColor,src.a);
}
#undef sampleAt
