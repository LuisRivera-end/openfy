import { BIG_PICTURE_SCENES, SCENES, type SceneName } from '../../shared/utils/kinetic'
import { resolveScenesPalette, type ScenesPalette, type SceneRgb } from './scenes-palette'

const SCENES_VERTEX = `#version 300 es
void main() {
  vec2 pos = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));
  gl_Position = vec4(pos * 2.0 - 1.0, 0.0, 1.0);
}
`

/**
 * Portable single-pass scene shader shared with the HLSL and AGSL ports.
 * uTime is scene phase in seconds and uResolution is drawing-buffer pixels.
 * uBass/uMid/uHigh are normalized audio bands. uVignette is graded cover sRGB.
 * uLyricScrim holds normalized vertical center, right edge, and highlight ceiling.
 * uSceneFrom/uSceneTo index SCENES and uMix is linear fade progress (eased here).
 */
export const SCENES_FRAGMENT = `#version 300 es
precision highp float;

uniform float uTime;
uniform vec2 uResolution;
uniform float uBass;
uniform float uMid;
uniform float uHigh;
uniform vec3 uVignette;
uniform vec3 uLyricScrim; // vertical center, right boundary, and highlight ceiling
uniform int uSceneFrom;
uniform int uSceneTo;
uniform float uMix;

out vec4 fragColor;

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

float fbm3(vec2 p) {
  float v = 0.0;
  float a = 0.54;
  v += a * vnoise(p); p = p * 2.04 + vec2(13.7, 7.1); a *= 0.5;
  v += a * vnoise(p); p = p * 2.03 + vec2(5.3, 19.4); a *= 0.5;
  v += a * vnoise(p);
  return v;
}

float fbm2(vec2 p) {
  return vnoise(p) * 0.66 + vnoise(p * 2.07 + vec2(11.3, 6.7)) * 0.34;
}

float smax(float a, float b, float k) {
  float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
  return mix(a, b, h) + k * h * (1.0 - h);
}

// --- Scene 0: Aurora curtains (upper 45%) + drifting perspective topographic sea (lower 55%) ---

float seaHeight(vec2 p, float t, float bass) {
  vec2 q = p + vec2(0.0, t * 0.46);
  vec2 warp = vec2(
    fbm2(q * 0.73 + vec2(1.7, 3.2)),
    fbm2(q * 0.73 + vec2(8.3, 2.8))
  ) - 0.5;
  float ridges = fbm3(q * 0.87 + warp * 1.48);
  vec2 cell = fract((q + warp * 1.30) * 0.22 + 0.5) - 0.5;
  float dist2 = dot(cell, cell);
  float eddy = (1.0 - smoothstep(0.22, 0.48, sqrt(dist2)))
             * exp(-dist2 * 10.0) * 0.22 * cos(sqrt(dist2) * 25.0);
  return (ridges + eddy) * (1.0 + bass * 0.20);
}

const vec3 AURORA_GREEN = vec3(0.22, 0.88, 0.62);

vec3 evalAuroraSky(vec2 uv, float skyY, float t, float bass, float mid, float high) {
  vec3 night = vec3(0.010, 0.014, 0.026);

  // Flowing multi-ribbon aurora drapery with crisp vertical light shafts
  float sway = sin(uv.x * 3.8 + t * 0.22) * 0.18 + cos(uv.x * 2.1 - t * 0.15) * 0.12;
  float n1 = fbm3(vec2(uv.x * 4.4 + sway + t * 0.06, skyY * 0.24 - t * 0.025));
  float n2 = fbm2(vec2(uv.x * 10.5 - t * 0.09 + n1 * 0.85, skyY * 0.18 + 3.1));

  // Fine vertical shimmering pillars
  float shaftA = 0.55 + 0.45 * sin(uv.x * 34.0 + n1 * 8.5 + t * 0.50);
  float shaftB = 0.65 + 0.35 * sin(uv.x * 62.0 - n2 * 6.0 - t * 0.35);
  float curtain = smoothstep(0.14, 0.86, n1 * 0.66 + n2 * 0.44) * shaftA * shaftB;

  // Atmospheric dark night pocket in upper-right (reference frames 04-08)
  float darkPocket = 1.0 - 0.85 * smoothstep(0.48, 0.88, uv.x) * smoothstep(0.08, 0.70, skyY);

  // Emerald-mint luminous lower band rising through cyan into violet/magenta shafts.
  vec3 lowBand = mix(vec3(0.50, 1.0, 0.20), AURORA_GREEN * vec3(1.32, 1.06, 0.66), 0.64);
  vec3 midBand = mix(vec3(0.20, 0.88, 0.86), AURORA_GREEN * 0.72 + vec3(0.08, 0.16, 0.30), 0.55);
  vec3 highBand = mix(vec3(0.72, 0.16, 0.89), AURORA_GREEN.rbg * 0.52 + vec3(0.30, 0.03, 0.30), 0.32);

  float horizonGlow = exp(-skyY * (3.15 - bass * 0.28));
  float midDistance = (skyY - 0.43 + sway * 0.22) * 3.15;
  float midMask = exp(-midDistance * midDistance);
  float upperMask = smoothstep(0.42, 0.97, skyY + sway * 0.32);

  vec3 col = night;
  col += lowBand * horizonGlow * (0.75 + 0.48 * curtain) * (1.0 + bass * 0.16);
  col += midBand * midMask * (0.38 + 0.85 * curtain) * (0.89 + mid * 0.18) * darkPocket;
  col += highBand * upperMask * (0.35 + 0.90 * curtain) * (1.0 + high * 0.22) * darkPocket;

  col *= mix(1.0, 0.66, smoothstep(0.90, 1.0, skyY));
  return col;
}

vec3 sceneAurora(vec2 uv, float aspect, float t, float bass, float mid, float high) {
  float horizon = 0.45;

  if (uv.y < horizon) {
    float skyY = clamp((horizon - uv.y) / horizon, 0.0, 1.0);
    vec3 sky = evalAuroraSky(uv, skyY, t, bass, mid, high);
    float rim = smoothstep(0.0, 0.018, skyY);
    return sky * mix(0.18, 1.0, rim);
  }

  // Lower 55%: dark glossy sea with intricate perspective topographic contour lines drifting forward
  float seaY = clamp((uv.y - horizon) / (1.0 - horizon), 0.0, 1.0);
  float depth = 1.0 / (seaY + 0.068);
  vec2 p = vec2((uv.x - 0.5) * aspect * depth * 1.22 + 2.40, depth * 1.55);

  float reflFade = exp(-seaY * 4.2);
  float waterRipple = sin(p.x * 3.4 + p.y * 5.6 + t * 1.3) * 0.016;
  vec3 reflSky = evalAuroraSky(
    vec2(clamp(uv.x + waterRipple, 0.0, 1.0), 0.0),
    clamp(seaY * 0.52, 0.0, 1.0),
    t, bass, mid, high
  );
  vec3 seaBase = vec3(0.014, 0.017, 0.028) + reflSky * reflFade * 0.28;

  // Sample the projected field one pixel away in each direction for derivative-free AA.
  float depthStep = 1.0 / (seaY + 0.068 + 1.0 / (uResolution.y * (1.0 - horizon))) - depth;
  vec2 pxX = vec2(aspect * depth * 1.22 / uResolution.x, 0.0);
  vec2 pxY = vec2((uv.x - 0.5) * aspect * 1.22, 1.55) * depthStep;
  float level = seaHeight(p, t, bass) * 19.5;
  float levelX = seaHeight(p + pxX, t, bass) * 19.5;
  float levelY = seaHeight(p + pxY, t, bass) * 19.5;
  float footprint = length(vec2(levelX - level, levelY - level));
  float dist = abs(fract(level + 0.5) - 0.5);
  float width = clamp(footprint * 0.92 + 0.031, 0.031, 0.39);
  float resolved = 1.0 - smoothstep(width * 0.25, width, dist);
  float line = mix(resolved, 0.12, smoothstep(0.27, 0.74, footprint));
  float major = 1.0 - step(0.1, fract(floor(level + 0.5) * 0.25));

  float horizonMask = smoothstep(0.012, 0.14, seaY);
  float nearFade = 0.52 + 0.48 * smoothstep(0.06, 0.68, seaY);

  vec3 lineCol = mix(vec3(0.68, 0.61, 0.74), AURORA_GREEN * 0.38 + vec3(0.54, 0.58, 0.71), 0.46);
  vec3 col = seaBase + lineCol * line * (0.74 + major * 0.25) * horizonMask * nearFade * (0.94 + high * 0.28);

  col *= mix(0.20, 1.0, smoothstep(0.0, 0.016, seaY));
  return col;
}

// --- Scene 1: 3/4 perspective fine point-cloud height-field terrain on black with silky colored edge vignette ---

float reliefHeight(vec2 p, float t, float bass) {
  vec2 q = p + vec2(t * 0.12, -t * 0.08);
  float n1 = 1.0 - abs(vnoise(q * 2.6) * 2.0 - 1.0);
  float n2 = 1.0 - abs(vnoise(q * 5.8 + vec2(7.3, 4.1)) * 2.0 - 1.0);
  float n3 = 1.0 - abs(vnoise(q * 11.4 + vec2(2.1, 11.4)) * 2.0 - 1.0);
  float ridge = n1 * n1 * 0.52 + n2 * n2 * 0.32 + n3 * 0.18;
  // The left flank drops to the base. The right flank meets the clipped side of the height field.
  float edgeX = smoothstep(-0.74, -0.22, p.x) * (1.0 - 0.76 * smoothstep(0.36, 0.74, p.x));
  float ridgeBias = smoothstep(0.0, 0.58, p.y) * (1.0 - 0.61 * smoothstep(0.68, 1.0, p.y));
  return ridge * edgeX * ridgeBias * (0.78 + bass * 0.30);
}

vec3 sceneRelief(vec2 uv, float aspect, float t, float bass, float mid, float high) {
  // A faint continuous rim and broad patches of light along the right and bottom edges.
  vec2 d = (uv - 0.5) * 2.0;
  float superR = pow(pow(abs(d.x), 3.4) + pow(abs(d.y), 3.4), 1.0 / 3.4);
  float vig = smoothstep(0.74, 1.16, superR);
  float rightGlow = smoothstep(0.44, 1.0, d.x) * (1.0 - smoothstep(0.16, 0.94, abs(d.y - 0.21)));
  float horizontalGlow = smoothstep(0.73, 1.0, abs(d.y)) * (1.0 - smoothstep(0.02, 0.81, abs(d.x + 0.23)));
  float rim = smoothstep(0.969, 1.0, max(abs(d.x), abs(d.y)));

  vec3 magenta = vec3(0.88, 0.15, 0.84);
  vec3 vigColor = mix(magenta, uVignette, 0.44);
  vec3 col = vec3(0.012, 0.009, 0.016);
  col += vigColor * (vig * vig * (0.10 + mid * 0.08) + rightGlow * rightGlow * 0.47
                   + horizontalGlow * horizontalGlow * 0.34 + rim * 0.13);

  float x = (uv.x - 0.5) * clamp(aspect / 1.78, 0.95, 1.14) + 0.5;
  float y = uv.y;

  // Project 42 depth slices and keep the front-to-back outline for occlusion.
  float minY = 10.0;
  vec3 terrainAcc = vec3(0.0);
  float terrainAlpha = 0.0;

  for (int i = 0; i < 42; i++) {
    float rowT = float(i) / 41.0;
    float width = mix(0.80, 0.75, rowT);
    float across = (x - (0.035 + rowT * 0.10)) / width;
    if (across < 0.0 || across > 1.0) continue;
    float depthRise = mix(0.18, 0.42, smoothstep(0.0, 0.36, across));
    float baseY = 0.55 + across * 0.30 - rowT * depthRise;
    if (y > baseY + 0.009 || y < baseY - 0.30) continue;

    float u = (across - 0.5) * 1.48;
    float h = reliefHeight(vec2(u, rowT), t, bass);
    float crestY = baseY - h * 0.32;

    if (y <= minY + 0.006) {
      // Fine delicate dotted column grid (reference frames 09-16)
      float colCoord = u * 74.0;
      float colFrac = abs(fract(colCoord + 0.5) - 0.5);
      float colDot = 1.0 - smoothstep(0.10, 0.38, colFrac);

      // Subtle per-column sparkle hash for organic shimmering light points
      float colId = floor(colCoord + 0.5);
      float sparkle = 0.68 + 0.32 * hash21(vec2(colId, float(i) * 1.7));

      float crestDist = abs(y - crestY);
      float crestDot = (1.0 - smoothstep(0.0015, 0.0086, crestDist)) * colDot;

      // Vertical fine micro-beads descending down illuminated front ridges
      float onSlope = step(crestY, y) * step(y, min(minY, baseY + 0.003));
      float slopeDepth = clamp((y - crestY) * 10.5, 0.0, 1.0);
      float vBead = 1.0 - smoothstep(0.14, 0.44, abs(fract((y - crestY) * 153.0 + sparkle) - 0.5));
      float slopeDots = onSlope * colDot * vBead * exp(-slopeDepth * 0.67);

      if (y >= crestY && y <= baseY) {
        terrainAlpha = max(terrainAlpha, 0.96);
      }

      float intensity = max(crestDot, slopeDots) * sparkle;
      if (intensity > 0.005) {
        float depthFade = mix(1.0, 0.81, rowT);
        float peakGlow = 0.91 + 0.69 * smoothstep(0.04, 0.50, h);
        vec3 dotColor = mix(vec3(0.98, 0.98, 1.0), magenta * 0.40 + vec3(0.74), 0.14 + 0.14 * smoothstep(0.38, 0.80, h));
        terrainAcc = max(terrainAcc, dotColor * intensity * depthFade * peakGlow * (1.06 + high * 0.34));
      }
    }

    minY = min(minY, crestY);
  }

  col = mix(col, vec3(0.015, 0.011, 0.019), terrainAlpha);
  col += terrainAcc;
  return col;
}

// --- Scene 2: Near-white parallel level curves bending around bottom-left with right->left traveling wave ---

float contourField(vec2 uv, float aspect, float t, float bass) {
  vec2 q = vec2(uv.x + 0.03, (1.0 - uv.y) + 0.03);

  // Organic layered waves traveling right -> left (+t with +uv.x)
  float rightMask = smoothstep(0.12, 0.64, uv.x);
  float w1 = sin(uv.x * 11.5 + t * 2.1 + sin(uv.y * 5.4 - t * 0.78) * 1.25);
  float w2 = sin(uv.x * 23.0 + t * 3.2 - uv.y * 7.8 + fbm2(vec2(uv.x * 4.2 + t * 0.52, uv.y * 4.6)) * 2.8);
  float w3 = (fbm2(vec2(uv.x * 5.8 + t * 0.68, uv.y * 6.2)) - 0.5) * 2.0;

  float amp = (0.035 + bass * 0.025) * rightMask;
  float waveX = (w1 * 0.44 + w2 * 0.28 + w3 * 0.56) * amp;
  float waveY = (w1 * 0.24 - w3 * 0.26) * amp * 0.36;

  float ax = (q.x + waveX) * mix(0.88, 1.0, clamp(aspect / 1.777, 0.7, 1.15));
  float ay = (q.y + waveY) * 1.04;
  float d = smax(ax, ay, 0.024);
  return pow(max(d, 0.002), 2.34) * 78.0;
}

vec3 sceneContours(vec2 uv, float aspect, float t, float bass, float mid, float high) {
  float f = contourField(uv, aspect, t, bass);
  float epsX = 1.3 / max(1.0, uResolution.x);
  float epsY = 1.3 / max(1.0, uResolution.y);
  float fx = contourField(uv + vec2(epsX, 0.0), aspect, t, bass);
  float fy = contourField(uv + vec2(0.0, epsY), aspect, t, bass);
  float gradPx = length(vec2(fx - f, fy - f));

  float dist = abs(fract(f + 0.5) - 0.5);
  float halfWidth = clamp(gradPx * 0.90 + 0.042, 0.042, 0.44);
  float line = 1.0 - smoothstep(halfWidth * 0.30, halfWidth, dist);

  // Luminous glossy specular wave sheen dancing on the right half (reference frames 17-24)
  float crestWave = sin(uv.x * 11.5 + t * 2.1 + sin(uv.y * 5.6 - t * 0.85) * 1.4);
  float crestWave2 = cos(uv.x * 6.5 + t * 1.4 - uv.y * 4.2);
  float shimmer = pow(clamp(0.5 + 0.5 * crestWave * crestWave2, 0.0, 1.0), 2.4)
                * smoothstep(0.36, 0.94, uv.x)
                * (0.38 + high * 0.36);

  vec3 grey = vec3(0.97, 0.97, 0.97);
  vec3 bg = vec3(0.016) + grey * shimmer * 0.28;
  vec3 col = bg + grey * line * (0.88 + shimmer * 0.46 + mid * 0.08);
  return col;
}

vec3 renderScene(int idx, vec2 uv, float aspect, float t, float bass, float mid, float high) {
  if (idx == 1) return sceneRelief(uv, aspect, t, bass, mid, high);
  vec3 col = idx == 0
    ? sceneAurora(uv, aspect, t, bass, mid, high)
    : sceneContours(uv, aspect, t, bass, mid, high);
  vec2 edge = smoothstep(vec2(0.62), vec2(1.0), abs(uv * 2.0 - 1.0));
  float vignette = max(edge.x, edge.y);
  return mix(col, uVignette * 0.48, vignette * vignette * 0.34);
}

vec3 darkenBehindLyrics(vec3 col, vec2 uv) {
  if (uLyricScrim.y <= 0.0) return col;
  vec2 offset = (uv - vec2(0.10, uLyricScrim.x)) / vec2(max(0.18, uLyricScrim.y - 0.10), 0.34);
  vec2 squared = offset * offset;
  float mask = 1.0 - smoothstep(1.02, 1.36, sqrt(length(squared)));
  // Compress highlights inside the ellipse, preserving shadow detail and line geometry.
  float level = sqrt(dot(col * col, vec3(0.2126, 0.7152, 0.0722)));
  float knee = 0.23;
  float range = uLyricScrim.z - knee;
  float excess = max(0.0, level - knee);
  float compressed = level - excess + range * (1.0 - exp(-excess / range));
  return col * mix(1.0, compressed / max(level, 0.001), mask);
}

void main() {
  vec2 res = max(uResolution, vec2(1.0));
  // Top-down UV: (0,0) top-left, (1,1) bottom-right — identical to HLSL SV_Position and AGSL fragCoord
  vec2 uv = vec2(gl_FragCoord.x / res.x, 1.0 - gl_FragCoord.y / res.y);
  float aspect = res.x / res.y;

  float mixAmt = clamp(uMix, 0.0, 1.0);
  vec3 col;
  if (uSceneFrom == uSceneTo || mixAmt <= 0.001) {
    col = renderScene(uSceneFrom, uv, aspect, uTime, uBass, uMid, uHigh);
  } else if (mixAmt >= 0.999) {
    col = renderScene(uSceneTo, uv, aspect, uTime, uBass, uMid, uHigh);
  } else {
    float k = mixAmt * mixAmt * (3.0 - 2.0 * mixAmt);
    vec3 a = renderScene(uSceneFrom, uv, aspect, uTime, uBass, uMid, uHigh);
    vec3 b = renderScene(uSceneTo, uv, aspect, uTime, uBass, uMid, uHigh);
    col = mix(a, b, k);
  }

  col = darkenBehindLyrics(clamp(col, 0.0, 1.0), uv);

  vec2 pixel = uv * res;
  float dither = (hash21(pixel) + hash21(pixel + vec2(19.19, 7.31)) - 1.0) / 255.0;
  fragColor = vec4(clamp(col + dither, 0.0, 1.0), 1.0);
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
}

export interface ScenesRenderer {
  setScene(name: SceneName, instant: boolean): void
  setPalette(palette: ScenesPalette): void
  setActive(active: boolean): void
  setPulse(read: () => AudioBands): void
  resize(): void
  renderOnce(): void
  dispose(): void
}

const STATIC_TIME: Record<SceneName, number> = { aurora: 11.4, relief: 16.2, contours: 29.8 }
const NO_PULSE = { bass: 0, mid: 0, high: 0 }
const NO_SCRIM: LyricScrim = [0, 0, 0]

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
  const program = linkProgram(gl)
  if (!program) return null
  const vao = gl.createVertexArray()
  if (!vao) {
    gl.deleteProgram(program)
    return null
  }

  const uniform = (name: string) => gl.getUniformLocation(program, name)
  const location = {
    time: uniform('uTime'), resolution: uniform('uResolution'),
    bass: uniform('uBass'), mid: uniform('uMid'), high: uniform('uHigh'),
    vignette: uniform('uVignette'), scrim: uniform('uLyricScrim'),
    from: uniform('uSceneFrom'), to: uniform('uSceneTo'), mix: uniform('uMix'),
  }
  const interval = 1000 / (budget.maxFps ?? 60)
  const fadeDuration = BIG_PICTURE_SCENES.sceneFadeMs
  let frame = 0, nextDraw = 0, lastDraw = 0
  let active = false, disposed = false, lost = false
  let from = 0, to = 0, fade: number = fadeDuration, hasScene = false
  let phase = STATIC_TIME.aurora
  let vignette: SceneRgb = resolveScenesPalette('aurora', null).vignette
  let readPulse = () => NO_PULSE

  function schedule() {
    if (!frame && !disposed && !lost) frame = requestAnimationFrame(draw)
  }

  function draw(now: number) {
    frame = 0
    if (disposed || lost) return
    if (active && now + .25 < nextDraw) {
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
    const { bass, mid, high } = active ? readPulse() : NO_PULSE
    phase += Math.min(elapsed, 100) / 1000 * (budget.motion ?? 1)
    fade = Math.min(fadeDuration, fade + elapsed)
    const scrim = budget.lyricScrim?.() ?? NO_SCRIM
    const width = gl.drawingBufferWidth, height = gl.drawingBufferHeight

    gl.viewport(0, 0, width, height)
    gl.useProgram(program)
    gl.bindVertexArray(vao)
    gl.uniform1f(location.time, phase)
    gl.uniform2f(location.resolution, width, height)
    gl.uniform1f(location.bass, bass)
    gl.uniform1f(location.mid, mid)
    gl.uniform1f(location.high, high)
    gl.uniform3fv(location.vignette, vignette)
    gl.uniform3fv(location.scrim, scrim)
    gl.uniform1i(location.from, from)
    gl.uniform1i(location.to, to)
    gl.uniform1f(location.mix, fade / fadeDuration)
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
      const next = SCENES.indexOf(name)
      if (instant || !hasScene) {
        from = to = next
        fade = fadeDuration
        phase = STATIC_TIME[name]
        hasScene = true
      } else if (to !== next) {
        // A seek during a fade starts from the scene that contributes most to the image.
        if (fade >= fadeDuration / 2) from = to
        to = next
        fade = 0
      }
    },
    setPalette(palette) { vignette = palette.vignette },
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
      const scale = Math.min(window.devicePixelRatio || 1, budget.resolution ?? Infinity, 1920 / width, 1080 / height)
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

