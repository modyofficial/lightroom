precision highp float;

vshin vec2 aPosition;
vshin vec2 aTexCoord;

vshout vec2 vTexCoords[8];

uniform mat3 uPositionTransform;
uniform vec2 uTextureUnit;

void main()
{
    // Hardcoded: gaussian weights with sigma = 3.50 sampled at [-14,14], see dng_resample_gaussian
    // Linear filtering taken advantage of to reduce sample count
    // kernel.py 14 3.50
    
    vTexCoords[0] = aTexCoord + (-13.24935770 * uTextureUnit);
    vTexCoords[1] = aTexCoord + (-11.28114775 * uTextureUnit);
    vTexCoords[2] = aTexCoord + (-9.31528835 * uTextureUnit);
    vTexCoords[3] = aTexCoord + (-7.35154728 * uTextureUnit);
    vTexCoords[4] = aTexCoord + (-5.38960340 * uTextureUnit);
    vTexCoords[5] = aTexCoord + (-3.42905340 * uTextureUnit);
    vTexCoords[6] = aTexCoord + (-1.46942595 * uTextureUnit);
    vTexCoords[7] = aTexCoord;
 //   vTexCoords[8] = aTexCoord + (1.46942595 * uTextureUnit);
  //  vTexCoords[9] = aTexCoord + (3.42905340 * uTextureUnit);
  //  vTexCoords[10] = aTexCoord + (5.38960340 * uTextureUnit);
  //  vTexCoords[11] = aTexCoord + (7.35154728 * uTextureUnit);
  //  vTexCoords[12] = aTexCoord + (9.31528835 * uTextureUnit);
  //  vTexCoords[13] = aTexCoord + (11.28114775 * uTextureUnit);
  //  vTexCoords[14] = aTexCoord + (13.24935770 * uTextureUnit);
    
    vec3 pos = uPositionTransform * vec3( aPosition, 1.0 );
    gl_Position = vec4( pos.x, pos.y, 0.0, 1.0 );
    
}
