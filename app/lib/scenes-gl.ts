import { BIG_PICTURE_SCENES } from '../../shared/utils/kinetic'
import {
  WEB_SCENES,
  normalizeScenesBlendBalance,
  normalizeScenesBlendMode,
  resolveScenesPalette,
  type SceneRgb,
  type ScenesBlendMode,
  type ScenesPalette,
  type WebSceneName,
} from './scenes-palette'

export { WEB_SCENES, type WebSceneName } from './scenes-palette'

const SCENES_VERTEX = `#version 300 es
void main() {
  vec2 pos = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));
  gl_Position = vec4(pos * 2.0 - 1.0, 0.0, 1.0);
}
`

/**
 * Single-pass WebGL2 GLSL ES 3.00 fragment shader for Openfy Big Picture «Escenas».
 * Top-down UV coordinates, derivative-free analytical anti-aliasing, linear HDR lighting
 * with soft filmic tone mapping, living OKLCH album palette uniforms, and analog dither.
 */
export const SCENES_FRAGMENT = `#version 300 es
precision highp float;

uniform float uTime;
uniform vec2 uResolution;
uniform float uBass;
uniform float uMid;
uniform float uHigh;
uniform float uBeat;
uniform vec3 uPrimary;
uniform vec3 uSecondary;
uniform vec3 uAccent;
uniform vec3 uDeep;
uniform vec3 uVignette;
uniform vec3 uLyricScrim; // normalized vertical center, right edge, and highlight ceiling
uniform float uChromeFade; // 0..1 top/bottom concert chrome vignette weight
uniform int uSceneFrom; // 0..8
uniform int uSceneTo; // 0..8
uniform float uMix; // 0..1 transition progress
uniform int uBlendScene; // 0..8 secondary overlay scene
uniform int uBlendMode; // 0=none, 1=screen, 2=veil, 3=duet
uniform float uBlendBalance; // 0..1 overlay mix strength
uniform float uAtmosphere; // HDR concert gain (0.78 velvet, 1.0 balanced, 1.24 radiant)
uniform float uReactivity; // audio band/beat multiplier
uniform int uScrimMode; // 0=left, 1=center, 2=bottom

out vec4 fragColor;

const float PI = 3.14159265;

// --- Color space & filmic helpers ---

vec3 srgbToLin(vec3 c) {
  vec3 safe = clamp(c, 0.0, 1.0);
  return mix(safe / 12.92, pow((safe + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), safe));
}

vec3 linToSrgb(vec3 c) {
  vec3 safe = max(c, vec3(0.0));
  return mix(safe * 12.92, 1.055 * pow(max(safe, vec3(1e-5)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), safe));
}

vec3 filmicToneMap(vec3 hdr) {
  // Luminance-preserving soft concert shoulder keeps deep floors velvety and hues vivid.
  vec3 x = max(hdr, vec3(0.0));
  float lum = dot(x, vec3(0.2126, 0.7152, 0.0722));
  float mapped = lum / (1.0 + lum * 0.48);
  vec3 scaled = x * (mapped / max(lum, 1e-4));
  // Gentle optical highlight rolloff only at extreme peaks so intense beams breathe naturally.
  float peak = smoothstep(0.75, 2.2, lum);
  return mix(scaled, vec3(mapped), peak * 0.14);
}

// --- Portable scalar/vector math & procedural noise (no textures, no derivatives) ---

float hash21(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * 0.1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  float a = hash21(i);
  float b = hash21(i + vec2(1.0, 0.0));
  float c = hash21(i + vec2(0.0, 1.0));
  float d = hash21(i + vec2(1.0, 1.0));
  return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm2(vec2 p) {
  float v = 0.62 * vnoise(p);
  p = mat2(0.80, -0.60, 0.60, 0.80) * p * 2.06 + vec2(11.3, 6.7);
  v += 0.38 * vnoise(p);
  return v;
}

float fbm3(vec2 p) {
  float v = 0.0;
  float a = 0.52;
  mat2 rot = mat2(0.80, -0.60, 0.60, 0.80);
  v += a * vnoise(p); p = rot * p * 2.03 + vec2(13.7, 7.1); a *= 0.50;
  v += a * vnoise(p); p = rot * p * 2.05 + vec2(5.3, 19.4); a *= 0.50;
  v += a * vnoise(p);
  return v;
}

float fbm4(vec2 p) {
  float v = 0.0;
  float a = 0.50;
  mat2 rot = mat2(0.80, -0.60, 0.60, 0.80);
  v += a * vnoise(p); p = rot * p * 2.02 + vec2(9.2, 4.7); a *= 0.50;
  v += a * vnoise(p); p = rot * p * 2.04 + vec2(3.1, 14.8); a *= 0.50;
  v += a * vnoise(p); p = rot * p * 2.06 + vec2(17.4, 2.3); a *= 0.50;
  v += a * vnoise(p);
  return v;
}

// Sparse soft star/dust layer free of aliasing.
float starField(vec2 uv, float aspect, float scale, float density, float t, float high, float seed) {
  vec2 p = vec2(uv.x * aspect, uv.y) * scale + seed;
  vec2 id = floor(p);
  vec2 f = fract(p) - 0.5;
  float rnd = hash21(id + seed * 3.17);
  if (rnd < density) return 0.0;
  vec2 offset = (vec2(hash21(id + 17.3), hash21(id + 43.9)) - 0.5) * 0.58;
  float d = length(f - offset);
  float size = mix(0.035, 0.095, hash21(id + 91.2));
  float nd = d / max(size, 0.01);
  float core = exp(-nd * nd * 3.2);
  float twinkle = 0.68 + 0.32 * sin(t * (1.2 + rnd * 2.6) + rnd * 41.0);
  return core * twinkle * (0.75 + high * 0.65);
}

// --- Scene 0: Aurora — Volumetric silk curtains in 3 depth planes & obsidian mirror sea ---

vec3 evalAuroraPlane(
  vec2 uv, float skyY, float t, float bass, float mid, float high, float beat,
  vec3 cLow, vec3 cMid, vec3 cHigh,
  float freq, float speed, float heightOffset, float phaseSeed, float intensity
) {
  float sway = sin(uv.x * (freq * 0.9) + t * speed + phaseSeed) * 0.14
             + cos(uv.x * (freq * 1.45) - t * speed * 0.65 + phaseSeed * 1.7) * 0.08;
  float warp = fbm3(vec2(uv.x * freq * 0.85 + sway + t * speed * 0.35 + phaseSeed, skyY * 0.42 - t * 0.03));
  float fold = fbm2(vec2(uv.x * freq * 1.95 + warp * 1.15 - t * speed * 0.45, skyY * 0.25 + phaseSeed));

  // Ribbon base curves organically across the sky while rising into silky vertical rays.
  float curtainBase = heightOffset + sway * 0.58 + (warp - 0.5) * 0.28;
  float relY = skyY - curtainBase;
  float lowerEdge = smoothstep(-0.045, 0.032, relY);
  float upperDecay = exp(-max(0.0, relY) * (2.15 - bass * 0.30));
  float verticalSheet = lowerEdge * upperDecay;

  // Higher-contrast vertical drapery shafts sculpt recognizable silk aurora curtains.
  float rayA = 0.28 + 0.72 * (0.5 + 0.5 * sin(uv.x * 19.0 + warp * 6.4 + t * 0.42 + phaseSeed));
  float rayB = 0.40 + 0.60 * (0.5 + 0.5 * sin(uv.x * 33.0 - fold * 4.8 - t * 0.30 + phaseSeed * 2.1));
  float drape = smoothstep(0.30, 0.84, warp * 0.58 + fold * 0.52) * rayA * rayB;

  vec3 grad = mix(cLow, cMid, smoothstep(0.0, 0.26, relY));
  grad = mix(grad, cHigh, smoothstep(0.20, 0.62, relY));

  float bright = verticalSheet * (0.14 + 1.32 * drape) * intensity;
  bright *= (1.0 + bass * 0.16 + mid * 0.10 + beat * 0.22);
  // Defined luminous lower hem catches high-frequency shimmer along the curtain wave.
  float rimD = (relY - 0.016) / 0.034;
  float lowerRim = exp(-rimD * rimD) * (0.28 + 0.72 * drape) * (0.90 + high * 0.38);
  return grad * bright + mix(cLow, cHigh, 0.24) * lowerRim * intensity * 0.74;
}

vec3 evalAuroraSky(vec2 uv, float skyY, float aspect, float t, float bass, float mid, float high, float beat, vec3 pLin, vec3 sLin, vec3 aLin, vec3 dLin, bool withStars) {
  vec3 zenith = dLin * 0.82;
  vec3 horizonBase = mix(dLin * 1.12, pLin * 0.18 + sLin * 0.12, 0.52);
  vec3 col = mix(horizonBase, zenith, smoothstep(0.0, 0.78, skyY));

  // Right-side stage bias keeps the left lyric pocket calm while framing the vista richly.
  float stageWeight = mix(0.62, 1.24, smoothstep(0.16, 0.84, uv.x));
  float darkPocket = 1.0 - 0.56 * smoothstep(0.04, 0.34, uv.x) * smoothstep(0.16, 0.88, skyY);

  col += evalAuroraPlane(uv, skyY, t, bass, mid, high, beat, mix(pLin, sLin, 0.35), sLin * 1.22, sLin * 1.32, 2.3, 0.11, 0.36, 1.2, 0.76) * darkPocket;
  col += evalAuroraPlane(uv, skyY, t, bass, mid, high, beat, pLin * 1.15, mix(pLin, sLin, 0.72), mix(sLin, aLin, 0.42), 3.1, 0.16, 0.21, 4.7, 0.94) * stageWeight;
  col += evalAuroraPlane(uv, skyY, t, bass, mid, high, beat, mix(pLin, aLin, 0.52), pLin * 1.08, sLin * 1.24, 3.9, 0.21, 0.08, 8.3, 0.78) * stageWeight;

  // Restrained horizon glow so upper vertical curtains remain crisp and readable.
  float hGlow = exp(-skyY * (5.2 - bass * 0.45)) * (0.42 + 0.58 * smoothstep(0.18, 0.95, uv.x));
  col += mix(pLin, sLin, 0.38 + 0.18 * sin(uv.x * 3.0 + t * 0.12)) * hGlow * (0.28 + beat * 0.16);

  if (withStars) {
    vec2 starUv = vec2(uv.x, 1.0 - skyY * 0.5);
    float starMask = smoothstep(0.16, 0.78, skyY) * mix(0.45, 1.0, smoothstep(0.25, 0.90, uv.x));
    float s1 = starField(starUv, aspect, 28.0, 0.90, t, high, 1.0);
    float s2 = starField(starUv, aspect, 46.0, 0.93, t * 1.1, high, 9.4);
    col += mix(vec3(0.95, 0.97, 1.0), aLin, 0.28) * (s1 * 0.70 + s2 * 0.46) * starMask;
  }
  return col;
}

vec3 sceneAurora(vec2 uv, float aspect, float t, float bass, float mid, float high, float beat, vec3 pLin, vec3 sLin, vec3 aLin, vec3 dLin) {
  float horizon = 0.50;
  float skyY = clamp((horizon - uv.y) / horizon, 0.0, 1.0);
  float seaY = clamp((uv.y - horizon) / (1.0 - horizon), 0.0, 1.0);

  // Evaluate sky and soft blurred mirror reflection around a feathered horizon seam.
  vec3 skyCol = evalAuroraSky(uv, skyY, aspect, t, bass, mid, high, beat, pLin, sLin, aLin, dLin, true);

  float persp = seaY / max(seaY + 0.16, 0.01);
  float waveA = sin((uv.x * aspect * 7.5 + sin(persp * 26.0 - t * 0.95) * 0.4) + t * 0.32);
  float waveB = fbm2(vec2(uv.x * aspect * 4.5 + t * 0.08, persp * 14.0 - t * 0.42)) - 0.5;
  float rippleOffset = (waveA * 0.008 + waveB * 0.022) * smoothstep(0.0, 0.22, seaY);
  vec2 reflUv = vec2(clamp(uv.x + rippleOffset, 0.0, 1.0), uv.y);

  // Vertically stretched sky reflection softened with distance into the foreground water.
  float reflSkyY = clamp(seaY * 0.72 + waveB * 0.06, 0.0, 1.0);
  vec3 reflRaw = evalAuroraSky(reflUv, reflSkyY, aspect, t, bass, mid, high, beat, pLin, sLin, aLin, dLin, false);
  float fresnel = mix(0.62, 0.16, smoothstep(0.0, 0.85, seaY));
  vec3 seaCol = dLin * 0.72 + reflRaw * fresnel * exp(-seaY * 1.45);

  // Broad, silky specular water glints (low-frequency, zero contour noise/moiré).
  float glintNoise = fbm2(vec2(uv.x * aspect * 5.2 + waveB * 1.8, (1.0 / max(seaY + 0.12, 0.05)) * 1.4 - t * 0.55));
  float glintBase = smoothstep(0.54, 0.90, glintNoise);
  float glint = glintBase * glintBase * exp(-seaY * 2.4) * smoothstep(0.02, 0.12, seaY);
  float rightLight = smoothstep(0.18, 0.88, uv.x);
  seaCol += mix(pLin, aLin, 0.52) * glint * (0.28 + 0.45 * rightLight) * (0.9 + high * 0.35 + beat * 0.25);

  float waterBlend = smoothstep(horizon - 0.035, horizon + 0.045, uv.y);
  vec3 col = mix(skyCol, seaCol, waterBlend);

  // Continuous luminous horizon mist dissolves any transition seam between sky and mirror sea.
  float mistD = (uv.y - horizon) / 0.075;
  float mistBand = exp(-mistD * mistD);
  vec3 mistCol = mix(pLin, sLin, 0.36 + 0.22 * uv.x) * (0.34 + 0.14 * beat + 0.08 * bass);
  col += mistCol * mistBand * (0.68 + 0.32 * rightLight);
  return col;
}

// --- Scene 1: Relief — Layered perspective mountain & wave ridges emerging from velvety fog ---

float reliefCrest(float x, float depth, float t, float bass, float seed) {
  // Smooth organic mountain peaks rising gracefully toward center-right stage.
  float n1 = fbm3(vec2(x * mix(1.45, 0.95, depth) + seed * 3.1 + t * mix(0.04, 0.09, depth), seed * 1.7 + depth * 2.1));
  float n2 = fbm2(vec2(x * mix(2.7, 1.85, depth) - t * mix(0.02, 0.06, depth) + seed * 5.2, depth * 3.4));
  float ridge = 1.0 - abs(n1 * 2.0 - 1.0);
  ridge = ridge * ridge * 0.62 + n2 * 0.38;

  // Gentle right-leaning asymmetric elevation leaves left lyric area calmer.
  float stageSlope = mix(0.46, 1.16, smoothstep(0.06, 0.84, x));
  float flankEnvelope = smoothstep(-0.08, 0.24, x) * (1.0 - 0.32 * smoothstep(0.84, 1.10, x));
  float amplitude = mix(0.11, 0.20, sin(depth * PI) * 0.8 + 0.2) * (0.90 + bass * 0.22);
  float baseY = mix(0.32, 0.96, pow(max(depth, 1e-5), 1.08));
  return baseY - ridge * stageSlope * flankEnvelope * amplitude;
}

vec3 sceneRelief(vec2 uv, float aspect, float t, float bass, float mid, float high, float beat, vec3 pLin, vec3 sLin, vec3 aLin, vec3 dLin) {
  vec3 col = mix(dLin * 0.88, dLin * 1.32, smoothstep(0.0, 0.55, uv.y));

  // Backlit atmospheric stage glow behind the mountain range.
  vec2 glowCenter = vec2(0.70, 0.36);
  vec2 gDiff = (uv - glowCenter) * vec2(aspect * 0.68, 1.0);
  float backGlow = exp(-dot(gDiff, gDiff) * 2.2);
  col += mix(sLin, pLin, 0.48) * backGlow * (0.44 + mid * 0.14 + beat * 0.20);

  // Secondary warm/primary wash across upper-right skyline.
  float uwd = (uv.y - 0.28) / 0.24;
  float upperWash = exp(-uwd * uwd) * smoothstep(0.16, 0.92, uv.x);
  col += pLin * upperWash * 0.22;

  float pxY = 1.0 / max(uResolution.y, 1.0);
  float xCoord = uv.x * clamp(aspect / 1.65, 0.82, 1.18);

  // Edge fade masks dissolve the entire terrain organically into atmospheric darkness (zero box clipping).
  float sideFade = smoothstep(-0.02, 0.20, uv.x) * smoothstep(1.02, 0.82, uv.x);
  float topBotFade = smoothstep(0.04, 0.24, uv.y) * smoothstep(1.02, 0.86, uv.y);
  float edgeFade = mix(0.28, 1.0, sideFade) * topBotFade;

  const int LAYERS = 18;
  for (int i = 0; i < LAYERS; i++) {
    float depth = float(i) / float(LAYERS - 1);
    float seed = float(i) * 1.37 + 2.4;
    float crestY = reliefCrest(xCoord, depth, t, bass, seed);
    float distBelow = uv.y - crestY;

    // Anti-aliased ridge coverage fills below the crest occluding farther layers cleanly.
    float fillMask = smoothstep(-pxY * 1.4, pxY * 1.4, distBelow);
    if (fillMask > 0.001) {
      // Aerial perspective: far layers glow misty secondary/primary; near layers sink into velvety obsidian.
      float haze = pow(max(1.0 - depth, 1e-5), 1.35);
      vec3 bodyColor = mix(dLin * 0.78, mix(sLin, pLin, depth * 0.55) * 0.42, haze * 0.72);
      // Soft atmospheric gradient descending down the front slope of each ridge.
      float slopeGlow = exp(-max(0.0, distBelow) * mix(16.0, 9.5, depth));
      vec3 rimHue = mix(sLin, pLin, smoothstep(0.15, 0.85, depth));
      float rightLight = mix(0.32, 1.0, smoothstep(0.10, 0.84, uv.x));
      vec3 ridgeBody = bodyColor + rimHue * slopeGlow * mix(0.24, 0.52, depth) * rightLight * (0.9 + beat * 0.22);

      // Subtle atmospheric valley fog lifts near the horizon between ridges.
      float ridgeAlpha = fillMask * mix(0.76, 0.98, depth);
      col = mix(col, ridgeBody, ridgeAlpha);
    }

    // Razor-crisp derivative-free glowing crest hairline (zero moiré, zero dots).
    float crestDist = abs(distBelow);
    float lineHalf = pxY * mix(1.05, 1.55, depth);
    float crestLine = 1.0 - smoothstep(lineHalf * 0.30, lineHalf * 1.25, crestDist);
    float crestHalo = exp(-crestDist / (pxY * mix(7.0, 12.0, depth)));

    float peakShimmer = smoothstep(0.24, 0.86, uv.x) * (0.72 + 0.28 * sin(xCoord * 5.0 + depth * 6.0 - t * 0.9));
    vec3 lineHue = mix(sLin, pLin, smoothstep(0.12, 0.78, depth));
    lineHue = mix(lineHue, aLin, peakShimmer * (0.45 + 0.40 * depth));
    float crestStrength = (crestLine * mix(0.55, 1.05, depth) + crestHalo * mix(0.10, 0.24, depth))
                        * edgeFade * (0.84 + high * 0.26 + beat * 0.24);
    col += lineHue * crestStrength * mix(0.45, 1.0, smoothstep(0.06, 0.72, uv.x));
  }

  // Soft foreground mist grounds the bottom edge seamlessly.
  float floorMist = smoothstep(0.76, 1.02, uv.y);
  col = mix(col, dLin * 0.58 + pLin * 0.04, floorMist * 0.52);
  return col;
}

// --- Scene 2: Contours — Silky well-spaced flowing topographic silk ribbons ---

float silkContourField(vec2 p, float t, float bass) {
  // Smooth low-frequency organic field yielding wide, sculptural silk ribbons (zero zebra noise).
  vec2 q = p + vec2(t * 0.09, -t * 0.05);
  vec2 warp = vec2(
    fbm2(q * 0.62 + vec2(2.1, 5.4)),
    fbm2(q * 0.62 + vec2(8.7, 1.9))
  ) - 0.5;
  vec2 w = p + warp * (0.68 + bass * 0.14);

  // Broad sweeping flow curves anchored toward lower-left rising diagonally right.
  float radial = length((w - vec2(-0.35, 1.25)) * vec2(0.88, 1.02));
  float waveA = sin(w.x * 2.15 + w.y * 1.15 + t * 0.36) * 0.12;
  float waveB = cos(w.x * 1.25 - w.y * 2.05 - t * 0.24) * 0.09;
  float ridge = fbm3(w * 0.78 + vec2(t * 0.05, -t * 0.04)) * 0.34;
  return (radial + waveA + waveB + ridge) * 11.5;
}

vec3 sceneContours(vec2 uv, float aspect, float t, float bass, float mid, float high, float beat, vec3 pLin, vec3 sLin, vec3 aLin, vec3 dLin) {
  vec2 p = vec2((uv.x - 0.18) * aspect * 0.92, uv.y * 0.98);
  float eps = 1.0 / max(min(uResolution.x, uResolution.y), 1.0);
  float f = silkContourField(p, t, bass);
  float fx = silkContourField(p + vec2(eps * aspect, 0.0), t, bass);
  float fy = silkContourField(p + vec2(0.0, eps), t, bass);
  vec2 grad = vec2(fx - f, fy - f);
  float gradLen = length(grad);

  // Derivative-free gradient-normalized distance gives perfectly uniform silk stroke width.
  float cellDist = abs(fract(f + 0.5) - 0.5);
  float pxDist = cellDist / max(gradLen, 0.004);
  float moireAtten = 1.0 - smoothstep(0.24, 0.55, gradLen);

  float lineId = floor(f + 0.5);
  float isMajor = 1.0 - step(0.1, abs(fract(lineId * 0.25)));
  float halfWidthPx = mix(0.85, 1.45, isMajor);
  float stroke = (1.0 - smoothstep(halfWidthPx - 0.55, halfWidthPx + 0.85, pxDist)) * moireAtten;
  float softHalo = exp(-pxDist / mix(3.2, 5.8, isMajor)) * moireAtten;

  // Pseudo-3D silk satin shading using the normalized contour normal.
  vec2 norm = grad / max(gradLen, 1e-4);
  float lightDot = clamp(dot(norm, normalize(vec2(0.68, -0.72))) * 0.5 + 0.5, 0.0, 1.0);
  float sheenD = ((uv.x * 0.78 + (1.0 - uv.y) * 0.34) - (0.68 + 0.14 * sin(t * 0.32))) / 0.32;
  float sheenBand = exp(-sheenD * sheenD);
  float rightPresence = smoothstep(0.12, 0.86, uv.x);

  // Rich satin base tinted softly by the album palette.
  vec3 satinBase = dLin * 0.92
                 + sLin * (0.07 + 0.18 * pow(max(lightDot, 1e-5), 2.4) * rightPresence)
                 + pLin * (0.08 + 0.22 * sheenBand * rightPresence) * (0.88 + mid * 0.20 + beat * 0.22);

  // Flowing color gradient along the ribbons from secondary (cooler) into primary & luminous accent sheen.
  float colorWave = clamp(0.5 + 0.5 * sin(lineId * 0.35 + uv.x * 2.2 - t * 0.22), 0.0, 1.0);
  vec3 ribbonCol = mix(sLin, pLin, colorWave);
  ribbonCol = mix(ribbonCol, aLin, sheenBand * (0.45 + 0.35 * isMajor) + isMajor * 0.22);

  float linePower = (stroke * mix(0.46, 0.94, isMajor) + softHalo * mix(0.08, 0.20, isMajor))
                  * mix(0.32, 1.05, rightPresence)
                  * (0.86 + high * 0.22 + beat * 0.26);

  // Subtle ribbon-band depth relief between adjacent contours.
  float bandShade = 0.92 + 0.10 * sin(f * 2.0 * PI);
  return satinBase * bandShade + ribbonCol * linePower;
}

// --- Scene 3: Nebula — Volumetric concert fluid light clouds with internal scattering ---

vec2 nebulaWarp(vec2 p, float t) {
  return vec2(
    fbm3(p + vec2(t * 0.045, -t * 0.032) + vec2(1.7, 9.2)),
    fbm3(p + vec2(-t * 0.038, t * 0.041) + vec2(8.3, 2.8))
  );
}

vec3 sceneNebula(vec2 uv, float aspect, float t, float bass, float mid, float high, float beat, vec3 pLin, vec3 sLin, vec3 aLin, vec3 dLin) {
  // Position primary swirl across the right two-thirds for concert editorial balance.
  vec2 centered = vec2((uv.x - 0.64) * aspect * 1.18, (uv.y - 0.48) * 1.24);
  float r = length(centered);

  // Multi-stage domain-warped fluid coordinate field.
  vec2 q = nebulaWarp(centered * 0.92, t);
  vec2 w = nebulaWarp(centered * 1.22 + (q - 0.5) * 1.85 + vec2(t * 0.03, -t * 0.02), t * 0.85);

  float cloudBase = fbm4(centered * 1.10 + (w - 0.5) * 1.55);
  float cloudCore = fbm3(centered * 1.75 + (q - 0.5) * 1.35 - vec2(t * 0.05, t * 0.04));

  // Self-shadowing directional sample creates genuine 3D volumetric cloud lighting.
  float shadowSample = fbm3((centered + vec2(0.14, -0.10)) * 1.10 + (w - 0.5) * 1.55);
  float litRim = clamp((cloudBase - shadowSample) * 2.8 + 0.52, 0.0, 1.0);

  // Soft stage envelope keeps left lyric space calm and velvety.
  float stageMask = exp(-r * r * 0.82) * mix(0.32, 1.15, smoothstep(0.08, 0.72, uv.x));
  float outerDensity = smoothstep(0.24, 0.82, cloudBase) * stageMask;
  float innerGlow = pow(max(smoothstep(0.36, 0.88, cloudCore), 1e-5), 1.8) * stageMask;

  // Delicate iridescent shear filaments tracing the nebula's luminous ridges.
  float filamentRaw = 1.0 - abs(fbm3(centered * 2.15 + (w - 0.5) * 2.10) * 2.0 - 1.0);
  float filament = pow(max(clamp(filamentRaw, 0.0, 1.0), 1e-5), 4.2) * stageMask * (0.72 + mid * 0.35 + high * 0.30);

  vec3 col = dLin * 0.90;
  // Deep background volumetric haze in secondary hue.
  col += sLin * outerDensity * (0.36 + 0.42 * litRim) * (0.94 + bass * 0.16);
  // Warm/vivid primary core blooming softly on bass & beat transients.
  col += mix(pLin, sLin, 0.25) * innerGlow * (0.72 + bass * 0.24 + beat * 0.32);
  // Delicate iridescent accent veil.
  col += mix(aLin, pLin, 0.22) * filament * (0.62 + beat * 0.28);

  // Subtle ambient starfield shining in darker pockets behind the nebula.
  float starOcc = 1.0 - clamp(outerDensity * 1.25, 0.0, 0.85);
  float s1 = starField(uv, aspect, 26.0, 0.90, t, high, 3.2);
  float s2 = starField(uv, aspect, 48.0, 0.93, t * 1.08, high, 14.7);
  col += mix(vec3(0.96, 0.97, 1.0), aLin, 0.30) * (s1 * 0.62 + s2 * 0.38) * starOcc;

  return col;
}

// --- Scene 4: Prism — Volumetric concert light beams, caustic arcs & floating bokeh motes ---

vec3 evalPrismBeam(vec2 uv, float aspect, vec2 origin, float angle, float spread, float t, float seed, vec3 cLeft, vec3 cCore, vec3 cRight) {
  vec2 delta = vec2((uv.x - origin.x) * aspect, uv.y - origin.y);
  float dist = length(delta);
  vec2 dir = vec2(cos(angle), sin(angle));
  vec2 perp = vec2(-dir.y, dir.x);
  float along = dot(delta, dir);
  float across = dot(delta, perp);

  // Only project forward from the off-stage fixture.
  float forward = smoothstep(-0.08, 0.25, along);
  float coneWidth = spread * (0.14 + max(along, 0.0) * 0.56);

  // Pronounced chromatic prism dispersion separates left, core, and right edges smoothly.
  float disp = coneWidth * 0.38;
  float bl = (across + disp) / max(coneWidth * 0.92, 0.02);
  float bc = across / max(coneWidth * 0.58, 0.02);
  float br = (across - disp) / max(coneWidth * 0.92, 0.02);
  float beamL = exp(-bl * bl * 2.1);
  float beamC = exp(-bc * bc * 3.0);
  float beamR = exp(-br * br * 2.1);

  // Volumetric concert haze drifting lazily inside the light shafts.
  float haze = 0.56 + 0.44 * fbm3(vec2(along * 2.6 - t * 0.08 + seed, across * 3.8 + t * 0.05));
  float decay = exp(-dist * 0.78) * forward;

  return (cLeft * beamL * 0.74 + cCore * beamC * 0.82 + cRight * beamR * 0.76) * haze * decay;
}

float bokehLayer(vec2 uv, float aspect, float scale, float t, float seed, float radius) {
  vec2 p = vec2(uv.x * aspect, uv.y) * scale + vec2(0.0, t * 0.14) + seed;
  vec2 id = floor(p);
  vec2 f = fract(p) - 0.5;
  float rnd = hash21(id + seed * 2.13);
  if (rnd < 0.68) return 0.0;
  vec2 drift = vec2(sin(t * (0.3 + rnd * 0.4) + rnd * 19.0), cos(t * (0.25 + rnd * 0.35) + rnd * 31.0)) * 0.14;
  vec2 offset = (vec2(hash21(id + 12.1), hash21(id + 57.4)) - 0.5) * 0.36 + drift;
  float d = length(f - offset);
  float r = radius * mix(0.65, 1.25, hash21(id + 88.2));
  // Soft luminous bokeh disc with subtle brighter edge.
  float disc = 1.0 - smoothstep(r * 0.45, r, d);
  float rim = smoothstep(r * 0.35, r * 0.82, d) * (1.0 - smoothstep(r * 0.82, r * 1.05, d));
  float pulse = 0.68 + 0.32 * sin(t * (1.1 + rnd * 1.8) + rnd * 25.0);
  return (disc * 0.58 + rim * 0.42) * pulse;
}

vec3 scenePrism(vec2 uv, float aspect, float t, float bass, float mid, float high, float beat, vec3 pLin, vec3 sLin, vec3 aLin, vec3 dLin) {
  vec3 col = dLin * 0.84;

  // Ambient soft haze concentrated around the upper-right light rig.
  vec2 rigGlow = (uv - vec2(0.92, 0.08)) * vec2(aspect * 0.72, 1.0);
  col += mix(pLin, sLin, 0.38) * exp(-dot(rigGlow, rigGlow) * 1.65) * (0.36 + beat * 0.24);

  // Three sweeping diagonal prism spotlight cones.
  float sway1 = sin(t * 0.19) * 0.10;
  float sway2 = cos(t * 0.15 + 1.3) * 0.09;
  float sway3 = sin(t * 0.13 + 2.8) * 0.08;
  float beamBoost = 0.88 + bass * 0.18 + beat * 0.32;

  col += evalPrismBeam(uv, aspect, vec2(1.06, -0.06), 2.38 + sway1, 0.24, t, 1.4, pLin * 1.12, aLin * 1.08, sLin * 1.16) * 0.78 * beamBoost;
  col += evalPrismBeam(uv, aspect, vec2(0.94, -0.14), 2.12 + sway2, 0.31, t, 5.2, sLin * 1.14, pLin * 1.04, aLin) * 0.62 * beamBoost;
  col += evalPrismBeam(uv, aspect, vec2(1.12, 0.24), 2.72 + sway3, 0.23, t, 9.7, pLin * 0.92, sLin * 1.10, aLin * 1.05) * 0.54 * (0.9 + mid * 0.18);

  // Soft, asymmetric optical lens caustics (offset centers + strong angular taper avoid radar rings).
  float px = 1.0 / max(min(uResolution.x, uResolution.y), 1.0);
  float stageArcMask = smoothstep(0.18, 0.82, uv.x) * smoothstep(-0.04, 0.26, uv.y) * smoothstep(1.06, 0.78, uv.y);

  for (int i = 0; i < 3; i++) {
    float fi = float(i);
    vec2 offset = vec2(1.04 + fi * 0.18, 0.04 + fi * 0.22 - (fi > 1.5 ? 0.32 : 0.0));
    vec2 arcPos = vec2(uv.x * aspect, uv.y) - vec2(offset.x * aspect, offset.y);
    float rad = length(arcPos);
    float ang = atan(arcPos.y, arcPos.x);
    float targetR = 0.54 + fi * 0.29 + sin(ang * 2.4 + t * (0.28 + fi * 0.07) + fi * 2.3) * 0.095;
    float dArc = abs(rad - targetR);
    float ad1 = dArc / (px * (18.0 + fi * 7.0));
    float ad2 = (rad - targetR - 0.018) / (px * (24.0 + fi * 6.0));
    float arcLine = exp(-ad1 * ad1 * 1.2);
    float arcDisp = exp(-ad2 * ad2 * 1.25);
    float arcSweep = smoothstep(0.22, 0.96, 0.5 + 0.5 * sin(ang * 1.7 + fi * 2.6 - t * 0.22));
    arcSweep *= arcSweep;
    vec3 arcHue = mix(pLin, sLin, fi * 0.45);
    col += (arcHue * arcLine * 0.19 + mix(aLin, sLin, 0.35) * arcDisp * 0.12) * arcSweep * stageArcMask * (0.86 + mid * 0.20 + beat * 0.24);
  }

  // Floating bokeh dust motes catching light inside the beams.
  float lightField = clamp((dot(col - dLin * 0.84, vec3(0.333))) * 1.65, 0.14, 1.0);
  float b1 = bokehLayer(uv, aspect, 9.5, t * 0.55, 2.7, 0.19);
  float b2 = bokehLayer(uv, aspect, 15.5, t * 0.78, 8.1, 0.16);
  col += mix(aLin, sLin, 0.28) * (b1 * 0.38 + b2 * 0.26) * lightField * (0.80 + high * 0.48 + beat * 0.30);

  return col;
}

// --- Scene 5: Horizon — Atmospheric solar eclipse, blazing corona & planetary horizon ---

vec3 sceneHorizon(vec2 uv, float aspect, float t, float bass, float mid, float high, float beat, vec3 pLin, vec3 sLin, vec3 aLin, vec3 dLin) {
  vec2 center = vec2(0.70, 0.44);
  vec2 d = vec2((uv.x - center.x) * aspect, uv.y - center.y);
  float dist = length(d);
  vec2 dir = d / max(dist, 1e-4);

  float discR = 0.215;
  float px = 1.35 / max(uResolution.y, 1.0);
  float outD = max(0.0, dist - discR);

  // Seamless 360-degree radial corona streamers driven by unit-circle direction (zero polar seam).
  float rayBroad = fbm3(dir * 2.6 + vec2(t * 0.075, -t * 0.055) + outD * 0.85);
  float rayFine = fbm2(dir * 6.4 - vec2(t * 0.12, t * 0.085) + outD * 1.45);
  float rayMod = smoothstep(0.18, 0.88, rayBroad * 0.65 + rayFine * 0.45);

  // Subtle diamond-ring asymmetry on upper-right limb.
  float flareAng = clamp(dot(dir, normalize(vec2(0.74, -0.67))) * 0.5 + 0.5, 0.0, 1.0);
  float diamondRing = pow(max(flareAng, 1e-5), 4.2);

  float beatPulse = 1.0 + bass * 0.20 + beat * 0.34;
  float innerRim = exp(-outD * (32.0 - beat * 4.5));
  float midCorona = exp(-outD * (6.8 - bass * 0.85 - beat * 0.95));
  float outerRays = exp(-outD * (3.6 - bass * 0.50)) * (0.28 + 0.95 * rayMod);
  float outsideMask = smoothstep(discR - px, discR + px, dist);

  vec3 col = dLin * 0.72;

  // Wide elliptical atmospheric horizon glow sweeping quietly along the lower sky.
  vec2 hDiff = vec2((uv.x - 0.66) * aspect * 0.52, (uv.y - 0.90) * 3.1);
  float horizonArc = exp(-dot(hDiff, hDiff) * 1.45) * smoothstep(0.06, 0.78, uv.x);
  col += mix(sLin, pLin, 0.44) * horizonArc * (0.34 + mid * 0.14 + beat * 0.16);

  // Layered blazing corona: outer secondary streamers -> vivid primary bloom -> fiery accent inner limb.
  vec3 coronaCol = sLin * outerRays * 0.48 * beatPulse
                 + mix(pLin, sLin, 0.26) * midCorona * (0.58 + 0.42 * rayMod) * beatPulse
                 + mix(aLin, pLin, 0.25) * innerRim * (0.95 + diamondRing * 0.75) * (0.92 + high * 0.26 + beat * 0.36);
  // Extra concentrated solar prominence flare at the diamond-ring shoulder.
  float flareD = length(d - normalize(vec2(0.74, -0.67)) * (discR + 0.008));
  float flareGlow = exp(-flareD * 14.0) * (0.55 + 0.45 * sin(t * 1.4 + 0.6)) * (0.85 + beat * 0.40);
  coronaCol += mix(aLin, vec3(1.0, 0.97, 0.92), 0.32) * flareGlow * 0.72;

  col += coronaCol * outsideMask;

  // Velvety eclipsed planetary disc with faint dark atmospheric earthshine rim.
  float discMask = 1.0 - outsideMask;
  float innerLimb = smoothstep(discR * 0.62, discR, dist);
  vec3 discBody = dLin * 0.34 + sLin * innerLimb * innerLimb * (0.06 + 0.08 * flareAng);
  col = mix(col, discBody, discMask);

  // Subtle atmospheric dust & crisp distant starfield outside the bright corona core.
  float starMask = smoothstep(discR + 0.10, discR + 0.48, dist) * (1.0 - horizonArc * 0.65);
  float s1 = starField(uv, aspect, 27.0, 0.90, t, high, 5.1);
  float s2 = starField(uv, aspect, 49.0, 0.93, t * 1.12, high, 19.3);
  col += mix(vec3(0.96, 0.97, 1.0), aLin, 0.30) * (s1 * 0.64 + s2 * 0.40) * starMask;

  return col;
}

// --- Scene 6: Caustics — Liquid glass optical refraction & submerged light network ---

float causticNet(vec2 p, float t) {
  vec2 z = p;
  float net = 0.0;
  float minW = 1.0;
  mat2 rot = mat2(0.80, -0.60, 0.60, 0.80);
  for (int n = 0; n < 3; n++) {
    float fn = float(n);
    float ph = t * (0.28 + fn * 0.075) + fn * 2.15;
    z = rot * z + vec2(sin(z.y * 0.94 + ph), cos(z.x * 0.94 - ph)) * 0.86;
    // Optical focus ridges sit where sin crosses zero, forming crisp interconnected liquid-glass cells.
    float w = abs(sin(z.x + 0.58 * cos(z.y + ph * 0.55)));
    float filament = exp(-w * 6.2);
    net += filament * (0.62 - fn * 0.10);
    minW = min(minW, w);
  }
  return net * 0.72 + exp(-minW * 7.8) * 0.46;
}

vec3 sceneCaustics(vec2 uv, float aspect, float t, float bass, float mid, float high, float beat, vec3 pLin, vec3 sLin, vec3 aLin, vec3 dLin) {
  vec2 p = vec2((uv.x - 0.52) * aspect, uv.y - 0.50) * 7.4;
  float swell = 1.0 + bass * 0.06;
  vec2 drift = vec2(t * 0.11, -t * 0.075);

  // Chromatic optical refraction separates primary & secondary liquid caustic filaments cleanly.
  vec2 disp = vec2(0.125, -0.078) * (1.0 + mid * 0.24);
  float cPrimary = causticNet(p * swell + drift + disp, t);
  float cSecondary = causticNet(p * swell + drift - disp, t + 0.28);
  float cDeep = causticNet(p * 0.58 - drift * 0.55 + vec2(3.7, -2.4), t * 0.62);

  // Luminous caustic field across the right two-thirds, fading calmly behind the left lyric stage.
  float rightStage = mix(0.18, 1.18, smoothstep(0.14, 0.70, uv.x));
  float edgeFade = smoothstep(-0.04, 0.16, uv.y) * smoothstep(1.05, 0.80, uv.y);
  vec2 sunVec = (uv - vec2(0.74, 0.24)) * vec2(aspect * 0.58, 0.90);
  float sunBath = exp(-dot(sunVec, sunVec) * 1.55);

  vec3 col = dLin * 0.72;
  col += mix(sLin, pLin, 0.45) * sunBath * (0.20 + 0.10 * mid + 0.14 * beat);
  // Subtle unfocused submerged floor caustics for 3D aquatic depth.
  col += sLin * smoothstep(0.26, 1.15, cDeep) * 0.24 * rightStage * edgeFade;

  // Sharp glowing chromatic filaments with bright nodal intersection sparkles.
  float netP = smoothstep(0.28, 1.08, cPrimary);
  float netS = smoothstep(0.30, 1.10, cSecondary);
  float crossNodes = pow(max(netP * netS, 1e-5), 1.85);
  float peakSparkle = pow(max(cPrimary * cSecondary * 0.68, 1e-5), 2.8);

  float pulse = 0.90 + bass * 0.18 + beat * 0.28;
  col += pLin * netP * 0.68 * rightStage * edgeFade * pulse;
  col += sLin * netS * 0.54 * rightStage * edgeFade * pulse;
  col += mix(aLin, vec3(0.98, 0.99, 1.0), 0.28) * (crossNodes * 0.52 + peakSparkle * 0.46) * rightStage * edgeFade * (0.88 + high * 0.52 + beat * 0.34);

  return col;
}

// --- Scene 7: Orbit — Perspective-projected tilted celestial rings & gliding comet trails ---

vec3 sceneOrbit(vec2 uv, float aspect, float t, float bass, float mid, float high, float beat, vec3 pLin, vec3 sLin, vec3 aLin, vec3 dLin) {
  vec2 center = vec2(0.68, 0.50);
  vec2 o = vec2((uv.x - center.x) * aspect, uv.y - center.y);
  float coreDist = length(o);

  // Tilted 3D orbital plane with gentle cinematic roll.
  float roll = -0.31 + sin(t * 0.10) * 0.035;
  float cr = cos(roll), sr = sin(roll);
  vec2 rp = vec2(o.x * cr - o.y * sr, o.x * sr + o.y * cr);
  const float tiltY = 0.36;
  vec2 plane = vec2(rp.x, rp.y / tiltY);
  float rad = length(plane);
  float ang = atan(plane.y, plane.x);

  // Analytical screen-space radial gradient guarantees uniform ~1.5px ring AA around tight ellipse tips.
  float gradMag = length(vec2(plane.x, plane.y / tiltY)) / max(rad, 1e-4);
  float px = 1.0 / max(uResolution.y, 1.0);

  // Front half (plane.y > 0) sits closer to camera; back half recedes softly behind the orbital core.
  float depthFront = mix(0.42, 1.08, smoothstep(-0.32, 0.32, plane.y / max(rad, 0.12)));

  vec3 col = dLin * 0.74;

  // Background twinkling celestial starfield.
  float s1 = starField(uv, aspect, 28.0, 0.89, t, high, 7.3);
  float s2 = starField(uv, aspect, 52.0, 0.93, t * 1.15, high, 23.1);
  col += mix(vec3(0.95, 0.97, 1.0), aLin, 0.32) * (s1 * 0.68 + s2 * 0.44);

  // Translucent tilted celestial dust band haze in secondary hue.
  float dustD = (rad - 0.48) / 0.26;
  vec2 unitPlane = plane / max(rad, 1e-4);
  float dustNoise = fbm3(unitPlane * 2.4 + vec2(rad * 2.6 - t * 0.04, t * 0.03));
  float dustBand = exp(-dustD * dustD) * (0.42 + 0.58 * dustNoise) * depthFront;
  col += mix(sLin, pLin, 0.34) * dustBand * (0.28 + mid * 0.10 + beat * 0.14);

  // Evaluate 6 elliptical orbital rings split cleanly into back-pass and front-pass around the core.
  vec3 ringsBack = vec3(0.0);
  vec3 ringsFront = vec3(0.0);
  float frontSelect = smoothstep(-0.02, 0.02, plane.y);

  for (int i = 0; i < 6; i++) {
    float fi = float(i);
    float ringR = 0.21 + fi * 0.122 + (fi * fi) * 0.005;
    float screenDist = abs(rad - ringR) / max(gradMag, 1.0);

    float lineHalf = px * mix(1.05, 1.55, fract(fi * 0.37));
    float stroke = 1.0 - smoothstep(lineHalf * 0.32, lineHalf * 1.35, screenDist);
    float ringHalo = exp(-screenDist / (px * 4.5));
    // Tight radial confinement ensures comet trails hug their own ring without fanning across neighbors.
    float tightHalo = exp(-screenDist / (px * 2.4));

    // Traveling comet arc gliding smoothly along the ring with zero-discontinuity leading taper.
    float dirSign = mod(fi, 2.0) < 0.5 ? 1.0 : -0.82;
    float speed = dirSign * (0.34 / (0.42 + ringR));
    float headAng = t * speed + fi * 1.85;
    float tailPhase = fract(((dirSign > 0.0 ? (headAng - ang) : (ang - headAng))) / (2.0 * PI));
    float cometTrail = smoothstep(0.0, 0.024, tailPhase) * exp(-tailPhase * 5.6);

    // True isotropic 2D screen-space pinpoint glow centered exactly on the comet head.
    vec2 headRp = vec2(cos(headAng) * ringR, sin(headAng) * ringR * tiltY);
    float headDist = length(rp - headRp);
    float headStar = exp(-headDist / (px * 3.8)) + 0.38 * exp(-headDist / (px * 9.5));

    vec3 ringHue = mix(sLin, pLin, fi / 5.0);
    vec3 trailCol = mix(ringHue, aLin, 0.58);
    float ringFade = mix(0.95, 0.62, fi / 5.0) * depthFront;

    vec3 contrib = ringHue * (stroke * 0.28 + ringHalo * 0.06) * ringFade
                 + trailCol * (stroke * 0.96 + tightHalo * 0.32) * cometTrail * ringFade * (0.90 + bass * 0.18 + beat * 0.32)
                 + mix(aLin, vec3(0.98, 0.99, 1.0), 0.30) * headStar * 0.68 * ringFade * (0.90 + high * 0.36 + beat * 0.38);

    ringsBack += contrib * (1.0 - frontSelect);
    ringsFront += contrib * frontSelect;
  }

  col += ringsBack;

  // Serene glowing orbital planet/core occludes back rings and sits behind front rings.
  float coreR = 0.128;
  float coreMask = 1.0 - smoothstep(coreR - px * 1.5, coreR + px * 1.5, coreDist);
  vec2 coreDir = o / max(coreDist, 1e-4);
  float keyLight = clamp(dot(coreDir, normalize(vec2(0.65, -0.76))) * 0.5 + 0.5, 0.0, 1.0);
  float rimGlow = smoothstep(coreR * 0.48, coreR, coreDist);
  vec3 coreCol = dLin * 0.55
               + pLin * (0.12 + 0.34 * keyLight * rimGlow)
               + aLin * pow(max(keyLight * rimGlow, 1e-5), 2.8) * (0.48 + beat * 0.24);
  // Soft atmospheric aura surrounding the core.
  col += mix(pLin, sLin, 0.42) * exp(-max(0.0, coreDist - coreR) * 9.5) * (0.34 + beat * 0.18);
  col = mix(col, coreCol, coreMask);

  col += ringsFront;
  return col;
}

// --- Scene 8: Velvet — Sculptural anisotropic liquid silk drapery folds ---

float velvetHeight(vec2 p, float t, float bass, float mid) {
  // Organic S-curved flow warp gives each silk pleat graceful sculptural curvature.
  vec2 warp = vec2(
    fbm2(p * 0.44 + vec2(t * 0.045, -t * 0.032) + vec2(2.3, 4.1)),
    fbm2(p * 0.44 + vec2(-t * 0.036, t * 0.042) + vec2(7.9, 1.6))
  ) - 0.5;
  float drapeCurve = sin(p.y * 0.78 - t * 0.15) * 1.18 + warp.x * 1.45;
  float phase = p.x * 3.55 + drapeCurve + t * 0.24;

  // Sculpted silk pleats: rounded luminous ridges separated by deep velvety shadow troughs.
  float primaryPleat = sin(phase);
  float secondaryFold = sin(phase * 2.0 + 0.72 + sin(p.y * 1.05 + t * 0.14) * 0.55) * 0.34;
  float crossSwell = sin(p.x * 1.45 - p.y * 0.92 + warp.y * 1.2 - t * 0.13) * 0.42;
  return (primaryPleat * 0.74 + secondaryFold + crossSwell * 0.45) * (0.94 + bass * 0.16 + mid * 0.08);
}

vec3 sceneVelvet(vec2 uv, float aspect, float t, float bass, float mid, float high, float beat, vec3 pLin, vec3 sLin, vec3 aLin, vec3 dLin) {
  // Diagonal sweeping drapery coordinates across right two-thirds & lower stage.
  vec2 centered = vec2((uv.x - 0.46) * aspect, uv.y - 0.50);
  vec2 p = mat2(0.82, -0.57, 0.57, 0.82) * centered * 2.55;

  float eps = 0.005;
  float h0 = velvetHeight(p, t, bass, mid);
  float hx = velvetHeight(p + vec2(eps, 0.0), t, bass, mid);
  float hy = velvetHeight(p + vec2(0.0, eps), t, bass, mid);
  // Steep sculptural normal reveals genuine 3D pleated silk valleys and illuminated fold flanks.
  vec3 N = normalize(vec3(-(hx - h0) / eps * 0.62, -(hy - h0) / eps * 0.62, 1.0));

  vec3 V = vec3(0.0, 0.0, 1.0);
  // Silk weave tangent follows the flowing pleats for anisotropic studio highlights.
  vec3 T = normalize(cross(N, vec3(0.24, 0.97, 0.0)));

  vec3 L1 = normalize(vec3(0.68 + 0.08 * sin(t * 0.18), -0.44, 0.58));
  vec3 L2 = normalize(vec3(-0.70, 0.46, 0.54));
  vec3 H1 = normalize(L1 + V);
  vec3 H2 = normalize(L2 + V);

  float ndotl1 = clamp(dot(N, L1), 0.0, 1.0);
  float ndotl2 = clamp(dot(N, L2), 0.0, 1.0);
  float ndotv = clamp(N.z, 0.0, 1.0);

  // Deep velvety trough ambient occlusion creates unmistakable chiaroscuro fold separation.
  float troughAO = smoothstep(-1.05, 0.82, h0);
  float crestFocus = smoothstep(0.10, 0.96, h0);

  // Velvet grazing sheen + crisp studio silk specular ribbon along each pleat crest.
  float velvetFuzz = pow(max(1.0 - ndotv, 1e-5), 1.85);
  float tdoth1 = dot(T, H1);
  float tdoth2 = dot(T, H2);
  float aniso1 = pow(max(sqrt(max(1.0 - tdoth1 * tdoth1, 1e-5)), 1e-5), 8.5) * smoothstep(0.08, 0.85, ndotl1);
  float aniso2 = pow(max(sqrt(max(1.0 - tdoth2 * tdoth2, 1e-5)), 1e-5), 6.0) * smoothstep(0.10, 0.88, ndotl2);
  float specKey = pow(max(dot(N, H1), 1e-5), 14.0);

  float stageBias = mix(0.20, 1.18, smoothstep(0.12, 0.70, uv.x * 0.86 + uv.y * 0.22));
  float edgeFade = smoothstep(-0.04, 0.18, uv.y) * smoothstep(1.06, 0.82, uv.y);
  float pulse = 0.90 + mid * 0.14 + beat * 0.26;

  // Plush dark velvet valleys drop to rich uDeep shadows between brightly sculpted silk ridges.
  vec3 col = dLin * (0.42 + 0.48 * troughAO);
  // Primary studio softbox illumination sculpts the sunlit pleat flanks and glossy silk ridges.
  col += pLin * (ndotl1 * 0.40 * troughAO + velvetFuzz * ndotl1 * 0.56 + aniso1 * 0.58 + specKey * 0.42 * crestFocus) * stageBias * edgeFade * pulse;
  // Secondary iridescent studio rim light catches the opposing curved bevel of each fold.
  col += sLin * (ndotl2 * 0.22 * troughAO + velvetFuzz * ndotl2 * 0.58 + aniso2 * 0.46) * stageBias * edgeFade * (0.90 + bass * 0.16);
  // Delicate luminous accent grazing sheen kissing the sharpest silk fold crests.
  col += aLin * (pow(max(specKey * crestFocus, 1e-5), 1.2) * 0.52 + pow(max(aniso1 * velvetFuzz, 1e-5), 1.3) * 0.58) * stageBias * edgeFade * (0.86 + high * 0.34 + beat * 0.30);

  return col;
}

vec3 renderScene(int idx, vec2 uv, float aspect, float t, float bass, float mid, float high, float beat, vec3 pLin, vec3 sLin, vec3 aLin, vec3 dLin, vec3 vLin) {
  vec3 col;
  if (idx == 0) {
    col = sceneAurora(uv, aspect, t, bass, mid, high, beat, pLin, sLin, aLin, dLin);
  } else if (idx == 1) {
    col = sceneRelief(uv, aspect, t, bass, mid, high, beat, pLin, sLin, aLin, dLin);
  } else if (idx == 2) {
    col = sceneContours(uv, aspect, t, bass, mid, high, beat, pLin, sLin, aLin, dLin);
  } else if (idx == 3) {
    col = sceneNebula(uv, aspect, t, bass, mid, high, beat, pLin, sLin, aLin, dLin);
  } else if (idx == 4) {
    col = scenePrism(uv, aspect, t, bass, mid, high, beat, pLin, sLin, aLin, dLin);
  } else if (idx == 5) {
    col = sceneHorizon(uv, aspect, t, bass, mid, high, beat, pLin, sLin, aLin, dLin);
  } else if (idx == 6) {
    col = sceneCaustics(uv, aspect, t, bass, mid, high, beat, pLin, sLin, aLin, dLin);
  } else if (idx == 7) {
    col = sceneOrbit(uv, aspect, t, bass, mid, high, beat, pLin, sLin, aLin, dLin);
  } else {
    col = sceneVelvet(uv, aspect, t, bass, mid, high, beat, pLin, sLin, aLin, dLin);
  }

  // Subtle tinted perimeter vignette unifies every scene with the album color.
  vec2 edge = smoothstep(vec2(0.68), vec2(1.0), abs(uv * 2.0 - 1.0));
  float vig = max(edge.x, edge.y);
  return mix(col, mix(dLin * 0.6, vLin * 0.22, 0.55), vig * vig * 0.28);
}

vec3 blendScenes(vec3 base, vec3 overlay, vec2 uv, int mode, float balance, vec3 pLin, vec3 sLin) {
  float b = clamp(balance, 0.0, 1.0);
  if (mode == 1) {
    // Screen: soft HDR concert light fusion preserving saturated color without flat white clipping.
    return max(base + overlay * b * 0.85 - base * overlay * b * 0.26, vec3(0.0));
  }
  if (mode == 2) {
    // Veil: chromatic spatial sweep across the right/upper arena while keeping the left lyric pocket calm.
    float veilMask = smoothstep(0.10, 0.88, uv.x * 0.72 + (1.0 - uv.y) * 0.28);
    float w = clamp(veilMask * b * 1.15, 0.0, 0.92);
    return mix(base, max(base * 0.35 + overlay * 0.92, overlay * 0.85), w);
  }
  // Duet (mode == 3): atmospheric horizon split with subtle luminous mist seam.
  float splitCenter = mix(0.62, 0.38, b);
  float splitMask = smoothstep(splitCenter - 0.18, splitCenter + 0.18, uv.y);
  vec3 blended = mix(base, overlay, splitMask);
  float seamD = (uv.y - splitCenter) / 0.075;
  float seamMist = exp(-seamD * seamD) * smoothstep(0.08, 0.82, uv.x) * (0.14 + 0.10 * b);
  return blended + mix(pLin, sLin, 0.5) * seamMist;
}

vec3 darkenBehindLyrics(vec3 col, vec2 uv, vec3 dSrgb) {
  if (uLyricScrim.y <= 0.0) return col;
  float centerY = clamp(uLyricScrim.x, 0.15, 0.85);
  float mask;
  if (uScrimMode == 1) {
    // Symmetric soft centered halo for monumental centered typography.
    float halfSpan = clamp(uLyricScrim.y, 0.24, 0.56);
    vec2 rel = vec2((uv.x - 0.50) / max(halfSpan + 0.20, 0.38), (uv.y - centerY) / 0.42);
    mask = 1.0 - smoothstep(0.42, 1.24, length(rel));
  } else if (uScrimMode == 2) {
    // Lower-third cinema veil leaving the upper ~65% vista open and untouched.
    float startY = clamp(centerY - 0.12, 0.56, 0.74);
    mask = smoothstep(startY - 0.08, min(0.96, startY + 0.22), uv.y);
  } else {
    // Broad asymmetric velvety curve prevents any visible oval edge over bright shaders.
    float rightEdge = max(0.22, uLyricScrim.y);
    float horiz = 1.0 - smoothstep(rightEdge * 0.28, rightEdge + 0.34, uv.x);
    float vertDist = abs(uv.y - centerY);
    float vert = 1.0 - smoothstep(0.18, 0.66, vertDist);
    mask = horiz * vert;
  }
  mask = mask * mask * (3.0 - 2.0 * mask);

  float level = sqrt(dot(col * col, vec3(0.2126, 0.7152, 0.0722)));
  float knee = 0.16;
  float ceiling = max(knee + 0.06, uLyricScrim.z);
  float range = ceiling - knee;
  float excess = max(0.0, level - knee);
  float compressed = level - excess + range * (1.0 - exp(-excess / max(range, 0.01)));
  vec3 darkened = col * mix(1.0, compressed / max(level, 0.001), mask);
  return mix(darkened, dSrgb * 0.72, mask * 0.26);
}

void main() {
  vec2 res = max(uResolution, vec2(1.0));
  vec2 uv = vec2(gl_FragCoord.x / res.x, 1.0 - gl_FragCoord.y / res.y);
  float aspect = res.x / res.y;

  vec3 pLin = srgbToLin(uPrimary);
  vec3 sLin = srgbToLin(uSecondary);
  vec3 aLin = srgbToLin(uAccent);
  vec3 dLin = srgbToLin(uDeep);
  vec3 vLin = srgbToLin(uVignette);

  float react = clamp(uReactivity, 0.0, 2.0);
  float rBass = clamp(uBass * react, 0.0, 1.6);
  float rMid = clamp(uMid * react, 0.0, 1.6);
  float rHigh = clamp(uHigh * react, 0.0, 1.6);
  float rBeat = clamp(uBeat * react, 0.0, 1.6);

  float mixAmt = clamp(uMix, 0.0, 1.0);
  bool transitioning = (uSceneFrom != uSceneTo) && (mixAmt > 0.001) && (mixAmt < 0.999);
  bool blending = (uBlendMode > 0) && (uBlendBalance > 0.001);
  int baseIdx = (!transitioning && mixAmt >= 0.999) ? uSceneTo : uSceneFrom;
  int passCount = 1 + (transitioning ? 1 : 0) + (blending ? 1 : 0);

  vec3 baseCol = vec3(0.0);
  vec3 toCol = vec3(0.0);
  vec3 ovCol = vec3(0.0);

  // Single static renderScene call site keeps shader IR compact and fast to compile.
  for (int pass = 0; pass < 3; pass++) {
    if (pass >= passCount) break;
    bool isOverlay = blending && (pass == passCount - 1);
    int sceneIdx = isOverlay ? uBlendScene : (pass == 0 ? baseIdx : uSceneTo);
    float passTime = isOverlay ? (uTime * 0.94 + 2.7) : uTime;
    vec3 passP = isOverlay ? mix(pLin, sLin, 0.35) : pLin;
    vec3 passS = isOverlay ? mix(sLin, pLin, 0.35) : sLin;
    vec3 sampled = renderScene(sceneIdx, uv, aspect, passTime, rBass, rMid, rHigh, rBeat, passP, passS, aLin, dLin, vLin);
    if (isOverlay) {
      ovCol = sampled;
    } else if (pass == 0) {
      baseCol = sampled;
    } else {
      toCol = sampled;
    }
  }

  vec3 hdr = baseCol;
  if (transitioning) {
    float k = mixAmt * mixAmt * (3.0 - 2.0 * mixAmt);
    float drift = (fbm2(uv * 2.4 + vec2(3.1, 7.2)) - 0.5) * 0.14;
    float sweep = clamp(uv.x * 0.68 + (1.0 - uv.y) * 0.24 + drift + 0.06, 0.0, 1.0);
    float edge = mix(-0.32, 1.32, k);
    float localK = 1.0 - smoothstep(edge - 0.30, edge + 0.30, sweep);
    hdr = mix(baseCol, toCol, localK);
    // Subtle theatrical exposure exhale during scene transition.
    hdr *= 1.0 - 0.18 * sin(PI * k);
  }
  if (blending) {
    hdr = blendScenes(hdr, ovCol, uv, uBlendMode, uBlendBalance, pLin, sLin);
  }

  vec3 col = linToSrgb(filmicToneMap(hdr * 0.96 * clamp(uAtmosphere, 0.5, 1.6)));
  col = darkenBehindLyrics(clamp(col, 0.0, 1.0), uv, uDeep);

  // Top (14%) and bottom (22% * uChromeFade) concert vignettes protecting header icons & floating HUD.
  float chrome = clamp(uChromeFade, 0.0, 1.0);
  float topVig = smoothstep(0.14, 0.0, uv.y) * 0.26 * mix(0.65, 1.0, chrome);
  float botVig = smoothstep(0.78, 1.0, uv.y) * 0.44 * chrome;
  col = mix(col, uDeep * 0.42, clamp(topVig + botVig, 0.0, 0.58));

  // Temporal-stable analog film micro-grain + triangular dither (+/- 1.5/255) eliminating banding.
  vec2 pixel = floor(uv * res);
  float grain = (hash21(pixel + vec2(37.2, 11.7)) - 0.5) * 0.008;
  float dither = (hash21(pixel) + hash21(pixel + vec2(19.19, 7.31)) - 1.0) * (1.5 / 255.0);
  fragColor = vec4(clamp(col + grain + dither, 0.0, 1.0), 1.0);
}
`

type AudioBands = { bass: number; mid: number; high: number }
type LyricScrim = [center: number, right: number, ceiling: number]

export interface ScenesBudget {
  maxFps?: number
  motion?: number
  /** Scale in CSS pixels. Omit to use devicePixelRatio subject to the buffer cap. */
  resolution?: number
  lyricScrim?: () => LyricScrim
  chromeFade?: () => number
}

export interface ScenesStyleOptions {
  atmosphere?: number
  speedScale?: number
  reactivity?: number
  scrimMode?: 'left' | 'center' | 'bottom'
}

export interface ScenesRenderer {
  setScene(name: WebSceneName, instant: boolean): void
  setPalette(palette: ScenesPalette, instant?: boolean): void
  setBlend(mode: ScenesBlendMode, scene: WebSceneName, balance: number, instant?: boolean): void
  setStyle(options: ScenesStyleOptions): void
  setActive(active: boolean): void
  setPulse(read: () => AudioBands): void
  resize(): void
  renderOnce(): void
  dispose(): void
}

const STATIC_TIME: Record<WebSceneName, number> = {
  aurora: 11.4,
  relief: 16.2,
  contours: 29.8,
  nebula: 18.6,
  prism: 14.3,
  horizon: 12.8,
  caustics: 21.5,
  orbit: 15.7,
  velvet: 19.2,
}
const NO_PULSE: AudioBands = { bass: 0, mid: 0, high: 0 }
const NO_SCRIM: LyricScrim = [0, 0, 0]
const PALETTE_FADE_MS = 900
const BLEND_FADE_MS = 650
const BEAT_DECAY_SECONDS = 0.22
const BLEND_MODE_INDEX: Record<ScenesBlendMode, number> = { none: 0, screen: 1, veil: 2, duet: 3 }
const SCRIM_MODE_INDEX: Record<'left' | 'center' | 'bottom', number> = { left: 0, center: 1, bottom: 2 }

function clonePalette(palette: ScenesPalette): ScenesPalette {
  return {
    tint: [...palette.tint] as SceneRgb,
    primary: [...palette.primary] as SceneRgb,
    secondary: [...palette.secondary] as SceneRgb,
    accent: [...palette.accent] as SceneRgb,
    deep: [...palette.deep] as SceneRgb,
    vignette: [...palette.vignette] as SceneRgb,
  }
}

function rgbDiff(a: SceneRgb, b: SceneRgb): number {
  return Math.max(Math.abs(a[0] - b[0]), Math.abs(a[1] - b[1]), Math.abs(a[2] - b[2]))
}

function paletteChanged(a: ScenesPalette, b: ScenesPalette): boolean {
  return rgbDiff(a.primary, b.primary) > 1e-4
    || rgbDiff(a.secondary, b.secondary) > 1e-4
    || rgbDiff(a.accent, b.accent) > 1e-4
    || rgbDiff(a.deep, b.deep) > 1e-4
    || rgbDiff(a.vignette, b.vignette) > 1e-4
}

function lerpRgb(a: SceneRgb, b: SceneRgb, t: number): SceneRgb {
  return [
    a[0] + (b[0] - a[0]) * t,
    a[1] + (b[1] - a[1]) * t,
    a[2] + (b[2] - a[2]) * t,
  ]
}

function linkProgram(gl: WebGL2RenderingContext): WebGLProgram | null {
  const program = gl.createProgram()
  if (!program) return null
  const shaders: WebGLShader[] = []
  let linked = false
  try {
    for (const [type, source] of [[gl.VERTEX_SHADER, SCENES_VERTEX], [gl.FRAGMENT_SHADER, SCENES_FRAGMENT]] as const) {
      const shader = gl.createShader(type)
      if (!shader) return null
      shaders.push(shader)
      gl.shaderSource(shader, source)
      gl.compileShader(shader)
      if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) return null
      gl.attachShader(program, shader)
    }
    gl.linkProgram(program)
    linked = !!gl.getProgramParameter(program, gl.LINK_STATUS)
    return linked ? program : null
  } finally {
    if (linked) {
      for (const shader of shaders) gl.detachShader(program, shader)
    } else {
      gl.deleteProgram(program)
    }
    for (const shader of shaders) gl.deleteShader(shader)
  }
}

const SOFTWARE_RENDERER_RE = /swiftshader|llvmpipe|software|basic render/i

function isSoftwareRenderer(gl: WebGL2RenderingContext): boolean {
  try {
    const renderer = String(gl.getParameter(gl.RENDERER) ?? '')
    if (SOFTWARE_RENDERER_RE.test(renderer)) return true
    const debug = gl.getExtension('WEBGL_debug_renderer_info')
    if (debug) {
      const unmasked = String(gl.getParameter(debug.UNMASKED_RENDERER_WEBGL) ?? '')
      if (SOFTWARE_RENDERER_RE.test(unmasked)) return true
    }
  } catch {
    // Ignore restricted WebGL parameter queries.
  }
  return false
}

export function createScenesRenderer(canvas: HTMLCanvasElement, onLost: () => void, budget: ScenesBudget = {}): ScenesRenderer | null {
  const context = canvas.getContext('webgl2', {
    alpha: false,
    antialias: false,
    depth: false,
    stencil: false,
    powerPreference: 'low-power',
    preserveDrawingBuffer: true, // Keep the still visible after the animation loop stops.
  })
  if (!context) return null
  const gl: WebGL2RenderingContext = context
  const softwareResolutionCap = isSoftwareRenderer(gl) ? 0.55 : Infinity
  const program = linkProgram(gl)
  if (!program) return null
  const vao = gl.createVertexArray()
  if (!vao) {
    gl.deleteProgram(program)
    return null
  }

  const uniform = (name: string) => gl.getUniformLocation(program, name)
  const location = {
    time: uniform('uTime'),
    resolution: uniform('uResolution'),
    bass: uniform('uBass'),
    mid: uniform('uMid'),
    high: uniform('uHigh'),
    beat: uniform('uBeat'),
    primary: uniform('uPrimary'),
    secondary: uniform('uSecondary'),
    accent: uniform('uAccent'),
    deep: uniform('uDeep'),
    vignette: uniform('uVignette'),
    scrim: uniform('uLyricScrim'),
    chromeFade: uniform('uChromeFade'),
    from: uniform('uSceneFrom'),
    to: uniform('uSceneTo'),
    mix: uniform('uMix'),
    blendScene: uniform('uBlendScene'),
    blendMode: uniform('uBlendMode'),
    blendBalance: uniform('uBlendBalance'),
    atmosphere: uniform('uAtmosphere'),
    reactivity: uniform('uReactivity'),
    scrimMode: uniform('uScrimMode'),
  }
  const interval = 1000 / (budget.maxFps ?? 60)
  const fadeDuration = BIG_PICTURE_SCENES.sceneFadeMs
  let frame = 0, nextDraw = 0, lastDraw = 0
  let active = false, disposed = false, lost = false
  let from = 0, to = 0, fade: number = fadeDuration, hasScene = false
  let phase = STATIC_TIME.aurora

  const initialPalette = resolveScenesPalette('aurora', null)
  let startPalette = clonePalette(initialPalette)
  let currentPalette = clonePalette(initialPalette)
  let targetPalette = clonePalette(initialPalette)
  let paletteElapsed = PALETTE_FADE_MS
  let hasPalette = false

  let blendModeIdx = 0
  let targetBlendModeIdx = 0
  let blendSceneIdx = WEB_SCENES.indexOf('orbit')
  let startBlendBalance = 0
  let currentBlendBalance = 0
  let targetBlendBalance = 0
  let blendElapsed = BLEND_FADE_MS

  let atmosphere = 1
  let speedScale = 1
  let reactivity = 1
  let scrimModeIdx = 0

  let readPulse = () => NO_PULSE
  let bassAvg = 0
  let prevBass = 0
  let beat = 0

  function schedule() {
    if (!frame && !disposed && !lost) frame = requestAnimationFrame(draw)
  }

  function advancePalette(elapsedMs: number) {
    if (paletteElapsed >= PALETTE_FADE_MS) return
    paletteElapsed = Math.min(PALETTE_FADE_MS, paletteElapsed + elapsedMs)
    const raw = paletteElapsed / PALETTE_FADE_MS
    const k = raw * raw * (3 - 2 * raw)
    currentPalette = {
      tint: lerpRgb(startPalette.tint, targetPalette.tint, k),
      primary: lerpRgb(startPalette.primary, targetPalette.primary, k),
      secondary: lerpRgb(startPalette.secondary, targetPalette.secondary, k),
      accent: lerpRgb(startPalette.accent, targetPalette.accent, k),
      deep: lerpRgb(startPalette.deep, targetPalette.deep, k),
      vignette: lerpRgb(startPalette.vignette, targetPalette.vignette, k),
    }
  }

  function advanceBlend(elapsedMs: number) {
    if (blendElapsed >= BLEND_FADE_MS) return
    blendElapsed = Math.min(BLEND_FADE_MS, blendElapsed + elapsedMs)
    const raw = blendElapsed / BLEND_FADE_MS
    const k = raw * raw * (3 - 2 * raw)
    currentBlendBalance = startBlendBalance + (targetBlendBalance - startBlendBalance) * k
    if (blendElapsed >= BLEND_FADE_MS && targetBlendModeIdx === 0) {
      blendModeIdx = 0
      currentBlendBalance = 0
    }
  }

  function draw(now: number) {
    frame = 0
    if (disposed || lost) return
    if (active && now + 0.25 < nextDraw) {
      schedule()
      return
    }

    const elapsed = active && lastDraw ? now - lastDraw : 0
    if (active) {
      // Keep the fractional frame period across vsync ticks, without replaying missed frames.
      nextDraw = Math.max(nextDraw + interval, now)
      if (!lastDraw) nextDraw = now + interval
      lastDraw = now
    }

    const dt = Math.min(elapsed, 100) / 1000
    const { bass, mid, high } = active ? readPulse() : NO_PULSE
    if (active && dt > 0) {
      const attack = Math.max(0, bass - prevBass)
      bassAvg += (bass - bassAvg) * Math.min(1, dt * 5.0)
      prevBass += (bass - prevBass) * Math.min(1, dt * 18.0)
      const jump = Math.max(0, bass - bassAvg)
      const impulse = Math.min(1, jump * 3.6 + (attack > 0.08 ? attack * 2.2 : 0))
      beat = Math.max(beat * Math.exp(-dt / BEAT_DECAY_SECONDS), impulse)
      advancePalette(elapsed)
      advanceBlend(elapsed)
    } else if (!active) {
      beat = 0
      bassAvg = 0
      prevBass = 0
    }

    phase += dt * (budget.motion ?? 1) * speedScale
    fade = Math.min(fadeDuration, fade + elapsed)
    const scrim = budget.lyricScrim?.() ?? NO_SCRIM
    const chromeFade = budget.chromeFade?.() ?? 1
    const width = gl.drawingBufferWidth, height = gl.drawingBufferHeight

    gl.viewport(0, 0, width, height)
    gl.useProgram(program)
    gl.bindVertexArray(vao)
    gl.uniform1f(location.time, phase)
    gl.uniform2f(location.resolution, width, height)
    gl.uniform1f(location.bass, bass)
    gl.uniform1f(location.mid, mid)
    gl.uniform1f(location.high, high)
    gl.uniform1f(location.beat, beat)
    gl.uniform3fv(location.primary, currentPalette.primary)
    gl.uniform3fv(location.secondary, currentPalette.secondary)
    gl.uniform3fv(location.accent, currentPalette.accent)
    gl.uniform3fv(location.deep, currentPalette.deep)
    gl.uniform3fv(location.vignette, currentPalette.vignette)
    gl.uniform3fv(location.scrim, scrim)
    gl.uniform1f(location.chromeFade, chromeFade)
    gl.uniform1i(location.from, from)
    gl.uniform1i(location.to, to)
    gl.uniform1f(location.mix, fade / fadeDuration)
    gl.uniform1i(location.blendScene, blendSceneIdx)
    gl.uniform1i(location.blendMode, blendModeIdx)
    gl.uniform1f(location.blendBalance, currentBlendBalance)
    gl.uniform1f(location.atmosphere, atmosphere)
    gl.uniform1f(location.reactivity, reactivity)
    gl.uniform1i(location.scrimMode, scrimModeIdx)
    gl.drawArrays(gl.TRIANGLES, 0, 3)
    if (active) schedule()
  }

  const onContextLost = (event: Event) => {
    event.preventDefault()
    lost = true
    cancelAnimationFrame(frame)
    frame = 0
    onLost()
  }
  canvas.addEventListener('webglcontextlost', onContextLost)

  return {
    setScene(name, instant) {
      const next = WEB_SCENES.indexOf(name)
      if (next < 0) return
      if (instant || !hasScene) {
        from = to = next
        fade = fadeDuration
        phase = STATIC_TIME[name]
        hasScene = true
      } else if (to !== next) {
        // A switch during a fade starts from whichever scene dominates the current frame.
        if (fade >= fadeDuration / 2) from = to
        to = next
        fade = 0
      }
    },
    setPalette(palette, instant = false) {
      if (instant || !hasPalette || !active) {
        startPalette = clonePalette(palette)
        currentPalette = clonePalette(palette)
        targetPalette = clonePalette(palette)
        paletteElapsed = PALETTE_FADE_MS
        hasPalette = true
        return
      }
      if (!paletteChanged(targetPalette, palette)) return
      startPalette = clonePalette(currentPalette)
      targetPalette = clonePalette(palette)
      paletteElapsed = 0
    },
    setBlend(mode, scene, balance, instant = false) {
      const normalizedMode = normalizeScenesBlendMode(mode)
      const nextModeIdx = BLEND_MODE_INDEX[normalizedMode]
      const nextSceneIdx = WEB_SCENES.indexOf(scene)
      if (nextSceneIdx >= 0) blendSceneIdx = nextSceneIdx
      const nextBalance = nextModeIdx === 0 ? 0 : normalizeScenesBlendBalance(balance)

      if (instant || !active) {
        blendModeIdx = nextModeIdx
        targetBlendModeIdx = nextModeIdx
        startBlendBalance = nextBalance
        currentBlendBalance = nextBalance
        targetBlendBalance = nextBalance
        blendElapsed = BLEND_FADE_MS
        return
      }

      if (nextModeIdx === targetBlendModeIdx && Math.abs(nextBalance - targetBlendBalance) < 1e-4) return
      targetBlendModeIdx = nextModeIdx
      if (nextModeIdx > 0) blendModeIdx = nextModeIdx
      startBlendBalance = currentBlendBalance
      targetBlendBalance = nextBalance
      blendElapsed = 0
    },
    setStyle(options) {
      if (typeof options.atmosphere === 'number' && Number.isFinite(options.atmosphere)) {
        atmosphere = Math.min(1.6, Math.max(0.5, options.atmosphere))
      }
      if (typeof options.speedScale === 'number' && Number.isFinite(options.speedScale)) {
        speedScale = Math.min(2.5, Math.max(0.2, options.speedScale))
      }
      if (typeof options.reactivity === 'number' && Number.isFinite(options.reactivity)) {
        reactivity = Math.min(2.0, Math.max(0, options.reactivity))
      }
      if (options.scrimMode && options.scrimMode in SCRIM_MODE_INDEX) {
        scrimModeIdx = SCRIM_MODE_INDEX[options.scrimMode]
      }
    },
    setActive(value) {
      if (value === active) return
      active = value
      nextDraw = lastDraw = 0
      if (active) schedule()
      else {
        cancelAnimationFrame(frame)
        frame = 0
      }
    },
    setPulse(read) { readPulse = read },
    resize() {
      if (disposed || lost) return
      const width = Math.max(1, canvas.clientWidth), height = Math.max(1, canvas.clientHeight)
      const scale = Math.min(window.devicePixelRatio || 1, budget.resolution ?? Infinity, softwareResolutionCap, 1920 / width, 1080 / height)
      const scaledWidth = Math.max(1, Math.round(width * scale))
      const scaledHeight = Math.max(1, Math.round(height * scale))
      if (canvas.width !== scaledWidth) canvas.width = scaledWidth
      if (canvas.height !== scaledHeight) canvas.height = scaledHeight
    },
    renderOnce: schedule,
    dispose() {
      if (disposed) return
      disposed = true
      cancelAnimationFrame(frame)
      frame = 0
      canvas.removeEventListener('webglcontextlost', onContextLost)
      gl.useProgram(null)
      gl.bindVertexArray(null)
      gl.deleteVertexArray(vao)
      gl.deleteProgram(program)
    },
  }
}
