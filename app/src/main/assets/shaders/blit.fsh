precision lowp float;

uniform sampler2D uSampler;

fshin vec2 vTexCoord;

#if GLES3
out vec4 fragColor;
#else
#define fragColor gl_FragColor
#endif

void main()
{
    fragColor = texture( uSampler, vTexCoord );
}
