precision highp float;

vshin vec2 aPosition;
vshin vec2 aTexCoord;

vshout vec2 vTexCoords[5];

uniform mat3 uPositionTransform;
uniform vec2 uTextureUnit;

void main()
{
    // Hardcoded: gaussian weights with sigma = 1.00 sampled at [-4,4], see dng_resample_gaussian
    // Linear filtering taken advantage of to reduce sample count
    // kernel.py 4 1.00

    vTexCoords[0] = aTexCoord + (-3.02931223 * uTextureUnit);
    vTexCoords[1] = aTexCoord + (-1.18242552 * uTextureUnit);
    vTexCoords[2] = aTexCoord;
    vTexCoords[3] = aTexCoord + (1.18242552 * uTextureUnit);
    vTexCoords[4] = aTexCoord + (3.02931223 * uTextureUnit);

    vec3 pos = uPositionTransform * vec3( aPosition, 1.0 );
    gl_Position = vec4( pos.x, pos.y, 0.0, 1.0 );
}
