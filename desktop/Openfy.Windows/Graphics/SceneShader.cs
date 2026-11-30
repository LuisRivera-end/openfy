namespace Openfy.Windows.Graphics;

/// <summary>Twin of SCENES_FRAGMENT in app/lib/scenes-gl.ts («Escenas» Big Picture). Keep both in sync.</summary>
internal static class SceneShader
{
    public const string Source = """
cbuffer Scene : register(b0)
{
    float4 sceneA; // (uTime, uBass, uMid, uHigh)
    float4 sceneB; // (uResolution.x, uResolution.y, uMix, uSceneFrom)
    float4 sceneC; // (uVignette.rgb, uSceneTo)
    float4 sceneD; // (uLyricScrim.xyz, 0)
};

#define uTime sceneA.x
#define uBass sceneA.y
#define uMid sceneA.z
#define uHigh sceneA.w
#define uResolution sceneB.xy
#define uMix sceneB.z
#define uVignette sceneC.xyz
#define uLyricScrim sceneD.xyz

struct Vertex { float4 p : SV_POSITION; float2 uv : TEXCOORD; };

Vertex VS(uint id : SV_VertexID)
{
    Vertex o;
    o.uv = float2((id << 1) & 2, id & 2);
    o.p = float4(o.uv * float2(2, -2) + float2(-1, 1), 0, 1);
    return o;
}

// --- Portable scalar/vector math & procedural noise ---

float mod(float x, float y) { return x - y * floor(x / y); }
float2 mod(float2 x, float y) { return x - y * floor(x / y); }
float3 mod(float3 x, float y) { return x - y * floor(x / y); }

float hash21(float2 p)
{
    float3 p3 = frac(p.xyx * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return frac((p3.x + p3.y) * p3.z);
}

float vnoise(float2 p)
{
    float2 i = floor(p);
    float2 f = frac(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return lerp(lerp(a, b, u.x), lerp(c, d, u.x), u.y);
}

float fbm3(float2 p)
{
    float v = 0.0;
    float a = 0.54;
    v += a * vnoise(p); p = p * 2.04 + float2(13.7, 7.1); a *= 0.5;
    v += a * vnoise(p); p = p * 2.03 + float2(5.3, 19.4); a *= 0.5;
    v += a * vnoise(p);
    return v;
}

float fbm2(float2 p)
{
    return vnoise(p) * 0.66 + vnoise(p * 2.07 + float2(11.3, 6.7)) * 0.34;
}

float smax(float a, float b, float k)
{
    float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
    return lerp(a, b, h) + k * h * (1.0 - h);
}

// --- Scene 0: Aurora ---

float seaHeight(float2 p, float t, float bass)
{
    float2 q = p + float2(0.0, t * 0.46);
    float2 warp = float2(
        fbm2(q * 0.73 + float2(1.7, 3.2)),
        fbm2(q * 0.73 + float2(8.3, 2.8))
    ) - 0.5;
    float ridges = fbm3(q * 0.87 + warp * 1.48);
    float2 cell = frac((q + warp * 1.30) * 0.22 + 0.5) - 0.5;
    float dist2 = dot(cell, cell);
    float eddy = (1.0 - smoothstep(0.22, 0.48, sqrt(dist2)))
               * exp(-dist2 * 10.0) * 0.22 * cos(sqrt(dist2) * 25.0);
    return (ridges + eddy) * (1.0 + bass * 0.20);
}

static const float3 AURORA_GREEN = float3(0.22, 0.88, 0.62);

float3 evalAuroraSky(float2 uv, float skyY, float t, float bass, float mid, float high)
{
    float3 night = float3(0.010, 0.014, 0.026);

    float sway = sin(uv.x * 3.8 + t * 0.22) * 0.18 + cos(uv.x * 2.1 - t * 0.15) * 0.12;
    float n1 = fbm3(float2(uv.x * 4.4 + sway + t * 0.06, skyY * 0.24 - t * 0.025));
    float n2 = fbm2(float2(uv.x * 10.5 - t * 0.09 + n1 * 0.85, skyY * 0.18 + 3.1));

    float shaftA = 0.55 + 0.45 * sin(uv.x * 34.0 + n1 * 8.5 + t * 0.50);
    float shaftB = 0.65 + 0.35 * sin(uv.x * 62.0 - n2 * 6.0 - t * 0.35);
    float curtain = smoothstep(0.14, 0.86, n1 * 0.66 + n2 * 0.44) * shaftA * shaftB;

    float darkPocket = 1.0 - 0.85 * smoothstep(0.48, 0.88, uv.x) * smoothstep(0.08, 0.70, skyY);

    float3 lowBand = lerp(float3(0.50, 1.0, 0.20), AURORA_GREEN * float3(1.32, 1.06, 0.66), 0.64);
    float3 midBand = lerp(float3(0.20, 0.88, 0.86), AURORA_GREEN * 0.72 + float3(0.08, 0.16, 0.30), 0.55);
    float3 highBand = lerp(float3(0.72, 0.16, 0.89), AURORA_GREEN.rbg * 0.52 + float3(0.30, 0.03, 0.30), 0.32);

    float horizonGlow = exp(-skyY * (3.15 - bass * 0.28));
    float midDistance = (skyY - 0.43 + sway * 0.22) * 3.15;
    float midMask = exp(-midDistance * midDistance);
    float upperMask = smoothstep(0.42, 0.97, skyY + sway * 0.32);

    float3 col = night;
    col += lowBand * horizonGlow * (0.75 + 0.48 * curtain) * (1.0 + bass * 0.16);
    col += midBand * midMask * (0.38 + 0.85 * curtain) * (0.89 + mid * 0.18) * darkPocket;
    col += highBand * upperMask * (0.35 + 0.90 * curtain) * (1.0 + high * 0.22) * darkPocket;

    col *= lerp(1.0, 0.66, smoothstep(0.90, 1.0, skyY));
    return col;
}

float3 sceneAurora(float2 uv, float aspect, float t, float bass, float mid, float high)
{
    float horizon = 0.45;

    if (uv.y < horizon)
    {
        float skyY = clamp((horizon - uv.y) / horizon, 0.0, 1.0);
        float3 sky = evalAuroraSky(uv, skyY, t, bass, mid, high);
        float rim = smoothstep(0.0, 0.018, skyY);
        return sky * lerp(0.18, 1.0, rim);
    }

    float seaY = clamp((uv.y - horizon) / (1.0 - horizon), 0.0, 1.0);
    float depth = 1.0 / (seaY + 0.068);
    float2 p = float2((uv.x - 0.5) * aspect * depth * 1.22 + 2.40, depth * 1.55);

    float reflFade = exp(-seaY * 4.2);
    float waterRipple = sin(p.x * 3.4 + p.y * 5.6 + t * 1.3) * 0.016;
    float3 reflSky = evalAuroraSky(
        float2(clamp(uv.x + waterRipple, 0.0, 1.0), 0.0),
        clamp(seaY * 0.52, 0.0, 1.0),
        t, bass, mid, high
    );
    float3 seaBase = float3(0.014, 0.017, 0.028) + reflSky * reflFade * 0.28;

    float depthStep = 1.0 / (seaY + 0.068 + 1.0 / (uResolution.y * (1.0 - horizon))) - depth;
    float2 pxX = float2(aspect * depth * 1.22 / uResolution.x, 0.0);
    float2 pxY = float2((uv.x - 0.5) * aspect * 1.22, 1.55) * depthStep;
    float level = seaHeight(p, t, bass) * 19.5;
    float levelX = seaHeight(p + pxX, t, bass) * 19.5;
    float levelY = seaHeight(p + pxY, t, bass) * 19.5;
    float footprint = length(float2(levelX - level, levelY - level));
    float dist = abs(frac(level + 0.5) - 0.5);
    float width = clamp(footprint * 0.92 + 0.031, 0.031, 0.39);
    float resolved = 1.0 - smoothstep(width * 0.25, width, dist);
    float lineV = lerp(resolved, 0.12, smoothstep(0.27, 0.74, footprint));
    float major = 1.0 - step(0.1, frac(floor(level + 0.5) * 0.25));

    float horizonMask = smoothstep(0.012, 0.14, seaY);
    float nearFade = 0.52 + 0.48 * smoothstep(0.06, 0.68, seaY);

    float3 lineCol = lerp(float3(0.68, 0.61, 0.74), AURORA_GREEN * 0.38 + float3(0.54, 0.58, 0.71), 0.46);
    float3 col = seaBase + lineCol * lineV * (0.74 + major * 0.25) * horizonMask * nearFade * (0.94 + high * 0.28);

    col *= lerp(0.20, 1.0, smoothstep(0.0, 0.016, seaY));
    return col;
}

// --- Scene 1: Relief ---

float reliefHeight(float2 p, float t, float bass)
{
    float2 q = p + float2(t * 0.12, -t * 0.08);
    float n1 = 1.0 - abs(vnoise(q * 2.6) * 2.0 - 1.0);
    float n2 = 1.0 - abs(vnoise(q * 5.8 + float2(7.3, 4.1)) * 2.0 - 1.0);
    float n3 = 1.0 - abs(vnoise(q * 11.4 + float2(2.1, 11.4)) * 2.0 - 1.0);
    float ridge = n1 * n1 * 0.52 + n2 * n2 * 0.32 + n3 * 0.18;
    float edgeX = smoothstep(-0.74, -0.22, p.x) * (1.0 - 0.76 * smoothstep(0.36, 0.74, p.x));
    float ridgeBias = smoothstep(0.0, 0.58, p.y) * (1.0 - 0.61 * smoothstep(0.68, 1.0, p.y));
    return ridge * edgeX * ridgeBias * (0.78 + bass * 0.30);
}

float3 sceneRelief(float2 uv, float aspect, float t, float bass, float mid, float high)
{
    float2 d = (uv - 0.5) * 2.0;
    float superR = pow(pow(abs(d.x), 3.4) + pow(abs(d.y), 3.4), 1.0 / 3.4);
    float vig = smoothstep(0.74, 1.16, superR);
    float rightGlow = smoothstep(0.44, 1.0, d.x) * (1.0 - smoothstep(0.16, 0.94, abs(d.y - 0.21)));
    float horizontalGlow = smoothstep(0.73, 1.0, abs(d.y)) * (1.0 - smoothstep(0.02, 0.81, abs(d.x + 0.23)));
    float rim = smoothstep(0.969, 1.0, max(abs(d.x), abs(d.y)));

    float3 magenta = float3(0.88, 0.15, 0.84);
    float3 vigColor = lerp(magenta, uVignette, 0.44);
    float3 col = float3(0.012, 0.009, 0.016);
    col += vigColor * (vig * vig * (0.10 + mid * 0.08) + rightGlow * rightGlow * 0.47
                     + horizontalGlow * horizontalGlow * 0.34 + rim * 0.13);

    float x = (uv.x - 0.5) * clamp(aspect / 1.78, 0.95, 1.14) + 0.5;
    float y = uv.y;

    float minY = 10.0;
    float3 terrainAcc = (float3)0.0;
    float terrainAlpha = 0.0;

    [loop]
    for (int i = 0; i < 42; i++)
    {
        float rowT = float(i) / 41.0;
        float width = lerp(0.80, 0.75, rowT);
        float across = (x - (0.035 + rowT * 0.10)) / width;
        if (across < 0.0 || across > 1.0) continue;
        float depthRise = lerp(0.18, 0.42, smoothstep(0.0, 0.36, across));
        float baseY = 0.55 + across * 0.30 - rowT * depthRise;
        if (y > baseY + 0.009 || y < baseY - 0.30) continue;

        float u = (across - 0.5) * 1.48;
        float h = reliefHeight(float2(u, rowT), t, bass);
        float crestY = baseY - h * 0.32;

        if (y <= minY + 0.006)
        {
            float colCoord = u * 74.0;
            float colFrac = abs(frac(colCoord + 0.5) - 0.5);
            float colDot = 1.0 - smoothstep(0.10, 0.38, colFrac);

            float colId = floor(colCoord + 0.5);
            float sparkle = 0.68 + 0.32 * hash21(float2(colId, float(i) * 1.7));

            float crestDist = abs(y - crestY);
            float crestDot = (1.0 - smoothstep(0.0015, 0.0086, crestDist)) * colDot;

            float onSlope = step(crestY, y) * step(y, min(minY, baseY + 0.003));
            float slopeDepth = clamp((y - crestY) * 10.5, 0.0, 1.0);
            float vBead = 1.0 - smoothstep(0.14, 0.44, abs(frac((y - crestY) * 153.0 + sparkle) - 0.5));
            float slopeDots = onSlope * colDot * vBead * exp(-slopeDepth * 0.67);

            if (y >= crestY && y <= baseY)
            {
                terrainAlpha = max(terrainAlpha, 0.96);
            }

            float intensity = max(crestDot, slopeDots) * sparkle;
            if (intensity > 0.005)
            {
                float depthFade = lerp(1.0, 0.81, rowT);
                float peakGlow = 0.91 + 0.69 * smoothstep(0.04, 0.50, h);
                float3 dotColor = lerp(float3(0.98, 0.98, 1.0), magenta * 0.40 + (float3)0.74, 0.14 + 0.14 * smoothstep(0.38, 0.80, h));
                terrainAcc = max(terrainAcc, dotColor * intensity * depthFade * peakGlow * (1.06 + high * 0.34));
            }
        }

        minY = min(minY, crestY);
    }

    col = lerp(col, float3(0.015, 0.011, 0.019), terrainAlpha);
    col += terrainAcc;
    return col;
}

// --- Scene 2: Contours ---

float contourField(float2 uv, float aspect, float t, float bass)
{
    float2 q = float2(uv.x + 0.03, (1.0 - uv.y) + 0.03);

    float rightMask = smoothstep(0.12, 0.64, uv.x);
    float w1 = sin(uv.x * 11.5 + t * 2.1 + sin(uv.y * 5.4 - t * 0.78) * 1.25);
    float w2 = sin(uv.x * 23.0 + t * 3.2 - uv.y * 7.8 + fbm2(float2(uv.x * 4.2 + t * 0.52, uv.y * 4.6)) * 2.8);
    float w3 = (fbm2(float2(uv.x * 5.8 + t * 0.68, uv.y * 6.2)) - 0.5) * 2.0;

    float amp = (0.035 + bass * 0.025) * rightMask;
    float waveX = (w1 * 0.44 + w2 * 0.28 + w3 * 0.56) * amp;
    float waveY = (w1 * 0.24 - w3 * 0.26) * amp * 0.36;

    float ax = (q.x + waveX) * lerp(0.88, 1.0, clamp(aspect / 1.777, 0.7, 1.15));
    float ay = (q.y + waveY) * 1.04;
    float d = smax(ax, ay, 0.024);
    return pow(max(d, 0.002), 2.34) * 78.0;
}

float3 sceneContours(float2 uv, float aspect, float t, float bass, float mid, float high)
{
    float f = contourField(uv, aspect, t, bass);
    float epsX = 1.3 / max(1.0, uResolution.x);
    float epsY = 1.3 / max(1.0, uResolution.y);
    float fx = contourField(uv + float2(epsX, 0.0), aspect, t, bass);
    float fy = contourField(uv + float2(0.0, epsY), aspect, t, bass);
    float gradPx = length(float2(fx - f, fy - f));

    float dist = abs(frac(f + 0.5) - 0.5);
    float halfWidth = clamp(gradPx * 0.90 + 0.042, 0.042, 0.44);
    float lineV = 1.0 - smoothstep(halfWidth * 0.30, halfWidth, dist);

    float crestWave = sin(uv.x * 11.5 + t * 2.1 + sin(uv.y * 5.6 - t * 0.85) * 1.4);
    float crestWave2 = cos(uv.x * 6.5 + t * 1.4 - uv.y * 4.2);
    float shimmer = pow(clamp(0.5 + 0.5 * crestWave * crestWave2, 0.0, 1.0), 2.4)
                  * smoothstep(0.36, 0.94, uv.x)
                  * (0.38 + high * 0.36);

    float3 grey = float3(0.97, 0.97, 0.97);
    float3 bg = (float3)0.016 + grey * shimmer * 0.28;
    float3 col = bg + grey * lineV * (0.88 + shimmer * 0.46 + mid * 0.08);
    return col;
}

float3 renderScene(int idx, float2 uv, float aspect, float t, float bass, float mid, float high)
{
    if (idx == 1) return sceneRelief(uv, aspect, t, bass, mid, high);
    float3 col;
    if (idx == 0) col = sceneAurora(uv, aspect, t, bass, mid, high);
    else col = sceneContours(uv, aspect, t, bass, mid, high);
    float2 edge = smoothstep((float2)0.62, (float2)1.0, abs(uv * 2.0 - 1.0));
    float vignette = max(edge.x, edge.y);
    return lerp(col, uVignette * 0.48, vignette * vignette * 0.34);
}

float3 darkenBehindLyrics(float3 col, float2 uv)
{
    if (uLyricScrim.y <= 0.0) return col;
    float2 offset = (uv - float2(0.10, uLyricScrim.x)) / float2(max(0.18, uLyricScrim.y - 0.10), 0.34);
    float2 squared = offset * offset;
    float mask = 1.0 - smoothstep(1.02, 1.36, sqrt(length(squared)));
    float level = sqrt(dot(col * col, float3(0.2126, 0.7152, 0.0722)));
    float knee = 0.23;
    float range = uLyricScrim.z - knee;
    float excess = max(0.0, level - knee);
    float compressed = level - excess + range * (1.0 - exp(-excess / range));
    return col * lerp(1.0, compressed / max(level, 0.001), mask);
}

float4 PS(Vertex i) : SV_TARGET
{
    float2 res = max(uResolution, float2(1.0, 1.0));
    // GLSL gl_FragCoord is bottom-left; SV_POSITION is top-left.
    float2 fragCoord = float2(i.p.x, sceneB.y - i.p.y);
    float2 uv = float2(fragCoord.x / res.x, 1.0 - fragCoord.y / res.y);
    float aspect = res.x / res.y;

    int sceneFrom = (int)round(sceneB.w);
    int sceneTo = (int)round(sceneC.w);

    float mixAmt = clamp(uMix, 0.0, 1.0);
    float3 col;
    if (sceneFrom == sceneTo || mixAmt <= 0.001)
    {
        col = renderScene(sceneFrom, uv, aspect, uTime, uBass, uMid, uHigh);
    }
    else if (mixAmt >= 0.999)
    {
        col = renderScene(sceneTo, uv, aspect, uTime, uBass, uMid, uHigh);
    }
    else
    {
        float k = mixAmt * mixAmt * (3.0 - 2.0 * mixAmt);
        float3 a = renderScene(sceneFrom, uv, aspect, uTime, uBass, uMid, uHigh);
        float3 b = renderScene(sceneTo, uv, aspect, uTime, uBass, uMid, uHigh);
        col = lerp(a, b, k);
    }

    col = darkenBehindLyrics(clamp(col, 0.0, 1.0), uv);

    float2 pix = uv * res;
    float dither = (hash21(pix) + hash21(pix + float2(19.19, 7.31)) - 1.0) / 255.0;
    return float4(clamp(col + dither, 0.0, 1.0), 1.0);
}
""";
}
