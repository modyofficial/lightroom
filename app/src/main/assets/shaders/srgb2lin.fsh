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
    vec3 cs = clamp( texture( uSampler, vec2( vTexCoord.s, vTexCoord.t ) ).xyz, 0.0, 1.0 );
    fragColor = vec4( mix( cs / 12.92, pow( (cs + 0.055)/1.055, vec3( 2.4 ) ), step( 0.04045, cs ) ), 1.0 );
}
