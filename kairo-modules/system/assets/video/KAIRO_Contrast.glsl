//!HOOK MAIN
//!BIND HOOKED
//!DESC KAIRO Contrast

#define sampleAt(x,y) HOOKED_tex(HOOKED_pos + HOOKED_pt * vec2(x,y)).rgb
vec4 hook() {
    vec4 src=HOOKED_tex(HOOKED_pos);
    vec3 c=src.rgb;
    const vec3 luma=vec3(0.2126,0.7152,0.0722);
    vec3 n=sampleAt(0,-8), s=sampleAt(0,8);
    vec3 e=sampleAt(8,0), w=sampleAt(-8,0);
    // Broad local contrast, with a soft roll-off at both ends of the range.
    float y=dot(c,luma);
    float delta=clamp(y-dot(n+s+e+w,luma)*0.25,-0.18,0.18);
    float amount=0.42*delta*smoothstep(0.0,0.22,min(y,1.0-y));
    vec3 outColor=c+clamp(vec3(amount),min(-c,vec3(0.0)),max(1.0-c,vec3(0.0)));
    return vec4(outColor,src.a);
}
#undef sampleAt
