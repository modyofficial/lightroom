precision highp float;

fshin vec2 vTexCoords[4];

uniform sampler2D uSampler;
uniform float uMean;

#if GLES3
out vec4 fragColor;
#else
#define fragColor gl_FragColor
#endif

void main()
{
    float samples[4];
    samples[0] = texture( uSampler, vTexCoords[0] ).x;
    samples[1] = texture( uSampler, vTexCoords[1] ).x;
    samples[2] = texture( uSampler, vTexCoords[2] ).x;
    samples[3] = texture( uSampler, vTexCoords[3] ).x;
    
    vec4 diff = vec4( samples[0], samples[1], samples[2], samples[3] ) - vec4( uMean );
    vec4 diff2 = diff * diff;
    vec4 diff3 = diff2 * diff;
    float variance = 0.25*dot( diff2, vec4( 1.0 ) );
    float moment3 = 0.25*dot( diff3, vec4( 1.0 ) );
    fragColor = vec4( variance, moment3, 0.0, 0.0 );
}
