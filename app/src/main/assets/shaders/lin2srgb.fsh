precision mediump float;

uniform sampler2D uSampler;

fshin vec2 vTexCoord;

#if GLES3
out vec4 fragColor;
#else
#define fragColor gl_FragColor
#endif

void main()
{
    vec3 cl = clamp( texture( uSampler, vec2( vTexCoord.s, vTexCoord.t ) ).xyz, 0.0, 1.0 );
    fragColor = vec4( mix( 12.92 * cl, 1.055 * pow( cl, vec3( 0.41666 ) ) - 0.055, step( 0.0031308, cl ) ), 1.0 );
}
