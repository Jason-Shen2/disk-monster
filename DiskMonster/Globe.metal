#include <SwiftUI/SwiftUI_Metal.h>
#include <metal_stdlib>
using namespace metal;

[[stitchable]] half4 globe(float2 p, half4 color, float size, float offset, float tilt, float type,
                           texture2d<half> map) {
    float2 q = p / size * 2 - 1;
    float r = dot(q, q);
    if (r > 1)
        return 0;
    float z = sqrt(1 - r);
    float3 n = float3(q.x, -q.y, z);
    float3 v = float3(n.x, n.y * cos(tilt) + n.z * sin(tilt), n.z * cos(tilt) - n.y * sin(tilt));
    float2 uv =
        float2(0.5 + atan2(v.x, v.z) / (2 * M_PI_F) + offset, 0.5 - asin(clamp(v.y, -1.f, 1.f)) / M_PI_F);
    constexpr sampler s(coord::normalized, address::repeat, filter::linear);
    float3 c = float3(map.sample(s, uv).rgb);
    float light = dot(n, normalize(float3(-.42, .56, 1)));
    if (type == 0) {
        c = pow(c, float3(.83)) * 1.17;
        if (c.b > c.r * 1.25)
            c = mix(c, float3(.23, .35, .61), .42);
        c = c * (.75 + .29 * light) + float3(.09, .17, .29) * pow(1 - z, 2.f);
    } else if (type == 4) {
        c = pow(c, float3(.68)) * float3(1.3, 1.04, .87);
    } else {
        c = pow(c, float3(.83)) * (.86 + .4 * light);
        if (type == 2)
            c *= float3(1.24, 1.2, 1.16);
    }
    return half4(half3(c), 1);
}
