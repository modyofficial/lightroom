precision mediump float;

fshin vec2 vTexCoord;

uniform sampler2D uSampler;

#if GLES3
out vec4 fragColor;
#else
#define fragColor gl_FragColor
#endif

// Luminance calculated in prophoto linear

vec3 evalUndoRenderCurve(vec3 col)
{
    vec2 fMinMax;
    vec2 nMinMax;
    
    float eps = 0.00001;
    
    fMinMax.x = min(min(col.r,col.g),col.b);
    fMinMax.y = max(max(col.r,col.g),col.b);
    
    vec2 t = pow(fMinMax,vec2(3.14453125));
    
    nMinMax = pow(fMinMax,vec2(0.8125))*0.3828125*(1.0-t) + (1.0-pow(1.0-fMinMax,vec2(0.69140625)))*t;
    
    fMinMax.y = (nMinMax.y-nMinMax.x)/(fMinMax.y-fMinMax.x+eps);
    
    return (col-fMinMax.x)*fMinMax.y + nMinMax.x;
}

void main()
{
    const mat3 fromSRGBMatr = mat3(0.529285,0.098394,0.016823,
                                   0.330046,0.873493,0.117671,
                                   0.140669,0.028113,0.865506);

    vec3 col = clamp( evalUndoRenderCurve( fromSRGBMatr * texture( uSampler, vTexCoord ).xyz ), 0.0, 1.0 );
    const vec3 weights = vec3( 0.25, 0.5, 0.25 );
    fragColor = vec4( vec3( dot( col, weights ) ), 1.0 );
}
