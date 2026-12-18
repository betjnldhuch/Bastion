// Single pass in display space, before Bastion UI. Constants set per backbuffer.
sampler2D scene : register(s0);
float4 params : register(c0); // 1/w, 1/h, detail, blend
float4 levels : register(c1); // brightness, contrast, saturation, reserved

float4 main(float2 uv : TEXCOORD0) : COLOR0 {
    float3 src = tex2D(scene, uv).rgb;
    float3 c = src;
    [branch] if (params.z > 0) {
        float2 x = float2(params.x, 0), y = float2(0, params.y);
        float3 a = tex2Dlod(scene, float4(uv - x,0,0)).rgb, b = tex2Dlod(scene, float4(uv + x,0,0)).rgb;
        float3 d = tex2Dlod(scene, float4(uv - y,0,0)).rgb, e = tex2Dlod(scene, float4(uv + y,0,0)).rgb;
        float3 lo = min(min(a,b), min(d,e)), hi = max(max(a,b), max(d,e));
        // Limit halos near hard edges, signs and fine foliage.
        float3 detail = c - (a+b+d+e) * 0.25;
        c += clamp(detail * params.z, -0.035, 0.035) * saturate(1.0 - (hi-lo));
    }
    float luma = dot(c, float3(0.2126, 0.7152, 0.0722));
    float3 chroma = c - luma;
    float muted = saturate(1.0 - 2.0 * max(abs(chroma.r), max(abs(chroma.g), abs(chroma.b))));
    c += chroma * (0.13 * muted);
    // Mild S curve, cooler shadows and warm sunlight. Preserve black and white.
    float3 mid = saturate(c * (1.0-c));
    c += mid * ((c-0.46) * 0.31 + lerp(float3(-0.035,0.014,0.08), float3(0.105,0.028,-0.072), luma));
    // Manual grading is independent of the adaptive blend. 100% keeps the original look.
    c = lerp(src,c,params.w);
    float grey = dot(c, float3(0.2126, 0.7152, 0.0722));
    c = lerp(grey.xxx, c, levels.z);
    c = ((c - 0.5) * levels.y + 0.5) * levels.x;
    return float4(saturate(c), 1.0);
}
