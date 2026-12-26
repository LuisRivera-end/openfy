export const SCENES_VERTEX = `#version 300 es
void main() {
  vec2 pos = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));
  gl_Position = vec4(pos * 2.0 - 1.0, 0.0, 1.0);
}
`

export const SCENE_LIGHTING = `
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
    float startY = clamp(centerY - 0.21, 0.20, 0.58);
    mask = smoothstep(startY - 0.15, startY + 0.19, uv.y) * (1.0 - smoothstep(0.21, 0.60, abs(uv.x - 0.5)));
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
`

export async function linkSceneProgram(gl: WebGL2RenderingContext, vertex: string, fragment: string, signal?: AbortSignal): Promise<WebGLProgram | null> {
  const parallel = gl.getExtension('KHR_parallel_shader_compile')
  const program = gl.createProgram()
  if (!program) return null
  const shaders: WebGLShader[] = []
  let linked = false
  try {
    for (const [type, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]] as const) {
      const shader = gl.createShader(type)
      if (!shader) return null
      shaders.push(shader)
      gl.shaderSource(shader, source)
      gl.compileShader(shader)
      gl.attachShader(program, shader)
    }
    gl.linkProgram(program)
    // Querying COMPILE_STATUS forces an early GPU synchronization. Keep the still visible while ANGLE links.
    if (parallel) {
      gl.flush()
      while (!signal?.aborted && !gl.isContextLost() && !gl.getProgramParameter(program, parallel.COMPLETION_STATUS_KHR)) {
        await new Promise(resolve => setTimeout(resolve, 32))
      }
    }
    if (signal?.aborted || gl.isContextLost()) return null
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
