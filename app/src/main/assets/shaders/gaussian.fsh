precision highp float;

uniform sampler2D uSampler;
fshin vec2 vTexCoords[5];

#if GLES3
out vec4 fragColor;
#else
#define fragColor gl_FragColor
#endif

void main()
{
    // Hardcoded: gaussian weights with sigma = 1.00 sampled at [-4,4], see dng_resample_gaussian
    // Linear filtering taken advantage of to reduce sample count
    // kernel.py 4 1.00

    fragColor =
    vec4(
         0.00456569 * (texture( uSampler, vTexCoords[0] ).xyz + texture( uSampler, vTexCoords[4] ).xyz) +
         0.29596257 * (texture( uSampler, vTexCoords[1] ).xyz + texture( uSampler, vTexCoords[3] ).xyz) +
         0.39894347 * texture( uSampler, vTexCoords[2] ).xyz,
         1.0 );
}
