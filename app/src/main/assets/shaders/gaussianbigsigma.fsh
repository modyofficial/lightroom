precision mediump float;

uniform sampler2D uSampler;
fshin vec2 vTexCoords[8];

#if GLES3
out vec4 fragColor;
#else
#define fragColor gl_FragColor
#endif

void main()
{
    // Hardcoded: gaussian weights with sigma = 3.50 sampled at [-14,14], see dng_resample_gaussian
    // Linear filtering taken advantage of to reduce sample count
    // kernel.py 14 3.50
    
    fragColor =
    vec4(
         0.00015335 * (texture( uSampler, vTexCoords[0] ).xyz )+ // texture( uSampler, vTexCoords[14] ).xyz) +
         0.00113588 * (texture( uSampler, vTexCoords[1] ).xyz )+ // texture( uSampler, vTexCoords[13] ).xyz) +
         0.00610264 * (texture( uSampler, vTexCoords[2] ).xyz )+ // texture( uSampler, vTexCoords[12] ).xyz) +
         0.02378969 * (texture( uSampler, vTexCoords[3] ).xyz )+ // texture( uSampler, vTexCoords[11] ).xyz) +
         0.06731104 * (texture( uSampler, vTexCoords[4] ).xyz )+ // texture( uSampler, vTexCoords[10] ).xyz) +
         0.13826867 * (texture( uSampler, vTexCoords[5] ).xyz )+ // texture( uSampler, vTexCoords[9] ).xyz) +
         0.20624514 * (texture( uSampler, vTexCoords[6] ).xyz )+ // texture( uSampler, vTexCoords[8] ).xyz) +
         0.11398719 * texture( uSampler, vTexCoords[7] ).xyz,
         1.0 );
}
