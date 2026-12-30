precision highp float;

fshin vec2 vTexCoord;

uniform sampler2D uSampler;
uniform sampler2D uCompressed;

uniform float uDiffMid;

#if GLES3
out vec4 fragColor;
#else
#define fragColor gl_FragColor
#endif

#define ToneMapLimitShadowGain 1

void main()
{
    float src = texture( uSampler, vTexCoord ).x;
    float dst = texture( uCompressed, vTexCoord ).x + uDiffMid;
#if ToneMapLimitShadowGain
    float diff = min( dst - src, 4.0 );
#else
    float diff = dst - src;
#endif
    fragColor = vec4( vec3( diff ), 1.0 );
}
