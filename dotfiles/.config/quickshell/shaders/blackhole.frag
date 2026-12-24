#version 440

// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/shaders/blackhole.frag
// Agujero negro cinematográfico (geodésica nula de Schwarzschild con integrador
// Velocity Verlet simpléctico) cuantizado en matriz de micro-glifos 5x7
// alineados a píxel físico sobre negro puro #000000.
//
// Compilar con:
//   /usr/lib/qt6/bin/qsb --glsl "300 es,330,440" --hlsl 50 --msl 12 \
//       -o blackhole.frag.qsb blackhole.frag
// -----------------------------------------------------------------------------

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float uTime;
    vec2 uResolution;
    vec2 uCellSize;
};

const float TAU = 6.28318530718;

// Parámetros ópticos compartidos entre trazador y capa bloom
const float CAM_DIST  = 15.8;
const float CAM_ELEV  = 0.220;   // ángulo bajo dramático tipo Gargantua (~12.6° cámara, ~20° escorzo aparente)
const float CAM_ROLL  = -0.105;  // -6.0° inclinación editorial sutil
const float FOV_SCALE = 0.50;
const float R_EVENT   = 1.00;    // radio de Schwarzschild r_s = 1.0
const float B_CRIT    = 2.59;    // sqrt(27)/2 * r_s ≈ 2.598
const float Y_SHIFT   = 0.036;   // margen superior amplio para que Bar.qml respire

// Paleta editorial sobre #000000 absoluto:
// - Plata / azul-gris frío en polvo exterior, alas y lente
// - Ámbar-cobre muy contenido SOLO en el núcleo energético interno
const vec3 COL_SLATE  = vec3(0.549, 0.600, 0.667); // #8C99AA
const vec3 COL_SILVER = vec3(0.863, 0.894, 0.933); // #DCE4EE
const vec3 COL_AMBER  = vec3(0.851, 0.541, 0.306); // #D98A4E
const vec3 COL_CREAM  = vec3(0.961, 0.812, 0.627); // #F5CFA0
const vec3 COL_IVORY  = vec3(0.992, 0.955, 0.905); // pico energético limpio

// -----------------------------------------------------------------------------
// Hashes y ruido fractal suave sin costuras
// -----------------------------------------------------------------------------
float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

float hash21(vec2 p) {
    return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

float valueNoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = hash12(i);
    float b = hash12(i + vec2(1.0, 0.0));
    float c = hash12(i + vec2(0.0, 1.0));
    float d = hash12(i + vec2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm3(vec2 p) {
    float v = 0.0;
    float a = 0.52;
    mat2 m = mat2(0.80, -0.60, 0.60, 0.80);
    for (int i = 0; i < 3; i++) {
        v += a * valueNoise(p);
        p = m * p * 2.04 + vec2(11.3, 7.1);
        a *= 0.48;
    }
    return v;
}

float fbm2(vec2 p) {
    float v = 0.0;
    float a = 0.60;
    mat2 m = mat2(0.80, -0.60, 0.60, 0.80);
    for (int i = 0; i < 2; i++) {
        v += a * valueNoise(p);
        p = m * p * 2.13 + vec2(5.7, 13.9);
        a *= 0.40;
    }
    return v;
}

mat2 rot2(float a) {
    float c = cos(a);
    float s = sin(a);
    return mat2(c, -s, s, c);
}

// Matriz Bayer 4x4 normalizada en [-0.5, 0.5] para dither editorial limpio
float bayer4(ivec2 p) {
    int x = p.x & 3;
    int y = p.y & 3;
    int m[16] = int[16](
         0,  8,  2, 10,
        12,  4, 14,  6,
         3, 11,  1,  9,
        15,  7, 13,  5
    );
    return (float(m[(y << 2) + x]) + 0.5) / 16.0 - 0.5;
}

// -----------------------------------------------------------------------------
// Rampa de 10 micro-glifos reales 5x7 en bitmasks uint (verificados bit a bit):
//   0: ' '  (0/35)  vacío
//   1: '·'  (1/35)  punto fino centrado
//   2: ':'  (2/35)  dos puntos
//   3: '-'  (3/35)  guion horizontal fino
//   4: '+'  (5/35)  signo +
//   5: 'x'  (9/35)  aspa / cruz diagonal
//   6: '░' (14/35)  cuadrícula ligera simétrica
//   7: '#' (20/35)  almohadilla
//   8: '▓' (28/35)  trama densa
//   9: '█' (31/35)  bloque denso biselado
// -----------------------------------------------------------------------------
float sampleGlyph5x7(int level, ivec2 p) {
    if (p.x < 0 || p.x >= 5 || p.y < 0 || p.y >= 7) {
        return 0.0;
    }

    uvec2 g = uvec2(0u, 0u);
    if (level <= 0) {
        return 0.0;
    } else if (level == 1) {
        g = uvec2(0x20000u, 0x0000u); // ·
    } else if (level == 2) {
        g = uvec2(0x01000u, 0x0004u); // :
    } else if (level == 3) {
        g = uvec2(0x70000u, 0x0000u); // -
    } else if (level == 4) {
        g = uvec2(0x71000u, 0x0004u); // +
    } else if (level == 5) {
        g = uvec2(0x22A20u, 0x022Au); // x
    } else if (level == 6) {
        g = uvec2(0x55415u, 0x5415u); // ░
    } else if (level == 7) {
        g = uvec2(0x57D4Au, 0x295Fu); // #
    } else if (level == 8) {
        g = uvec2(0x57EBFu, 0x7EBFu); // ▓
    } else {
        g = uvec2(0xFFFEEu, 0x3BFFu); // █
    }

    uint bits = (p.y < 4) ? (g.x >> uint(p.y * 5)) : (g.y >> uint((p.y - 4) * 5));
    return float((bits >> uint(p.x)) & 1u);
}

// -----------------------------------------------------------------------------
// Estructura de resultado del trazado geodésico
// -----------------------------------------------------------------------------
struct BHResult {
    vec3 color;
    float lum;
    float shadowMask;
    float midBand;
    float frontBridge;
};

// Evalúa densidad, color y Doppler del disco de acreción ecuatorial
vec4 sampleDisk(vec3 pos, vec3 viewDir, float t) {
    float r = length(pos.xz);
    const float rIn     = 2.15;
    const float rOutMax = 11.40;

    if (r < rIn - 0.14 || r > rOutMax) {
        return vec4(0.0);
    }

    // Rotación Kepleriana diferencial sin costuras (sin branch cut en atan2)
    // Ciclo lento e hipnótico (~31 s por revolución media)
    float normRBase = clamp((r - rIn) / (rOutMax - rIn), 0.0, 1.0);
    float baseOmega = TAU / 31.0;
    float omega = baseOmega * mix(2.15, 0.45, smoothstep(0.0, 1.0, normRBase));
    float spiralTwist = 3.25 * pow(r, -0.52) - omega * t;

    vec2 p1 = rot2(spiralTwist) * pos.xz;
    vec2 p2 = rot2(spiralTwist * 1.26 + 2.35) * pos.xz;
    vec2 pOuter = rot2(-omega * 0.36 * t + 1.1) * pos.xz;

    // Borde exterior orgánico que se disuelve en colas irregulares de polvo
    float edgeNoise = fbm2(pOuter * 0.32 + vec2(3.1, -2.4));
    float rOutEff = mix(8.2, 11.1, edgeNoise);
    float normR = clamp((r - rIn) / max(rOutEff - rIn, 1.0), 0.0, 1.0);

    // Envolvente radial: arranque nítido junto al ISCO, disipación sedosa
    float innerFade = smoothstep(rIn - 0.06, rIn + 0.46, r);
    float outerFade = pow(1.0 - normR, 1.48) * exp(-max(r - rOutEff * 0.72, 0.0) * 0.52);
    float radialEnv = innerFade * outerFade;

    // Perfil vertical afilado en el núcleo para que el puente frontal sea nítido
    float halfH = mix(0.072, 0.28, smoothstep(0.0, 0.85, normRBase));
    float yNorm = abs(pos.y) / max(halfH, 0.001);
    float vertFade = exp(-yNorm * yNorm * 2.2);

    float env = radialEnv * vertFade;
    if (env < 0.002) {
        return vec4(0.0);
    }

    // Filamentos en espiral con carriles oscuros de polvo bien marcados
    float nBroad = fbm3(p1 * 0.52 + vec2(r * 0.14, -r * 0.10));
    float nFine  = fbm2(p2 * 1.42 + vec2(-nBroad * 1.05, nBroad * 0.80));

    float bandA = 0.5 + 0.5 * sin(r * 6.0 - nBroad * 6.0 - t * 0.09);
    float bandB = 0.5 + 0.5 * sin(r * 12.6 + nFine * 4.8 + nBroad * 2.2);
    float lanes = smoothstep(0.22, 0.88, mix(nBroad, bandA, 0.54));
    float wisps = smoothstep(0.28, 0.92, mix(nFine, bandB, 0.46));
    float density = pow(clamp(lanes * 0.78 + wisps * 0.36, 0.0, 1.15), 1.15);

    // Cresta interna brillante (protagoniza el puente frontal y los arcos lensed)
    float innerCrest = exp(-pow((r - (rIn + 0.48)) / 0.86, 2.0)) * (0.76 + 0.52 * wisps);
    // Segundo filamento medio concéntrico
    float midRibbon  = exp(-pow((r - 5.10) / 0.88, 2.0)) * lanes * 0.72;

    // Doppler relativista equilibrado: izquierda luminosa y cálida, derecha más fría y presente
    vec3 tangent = normalize(vec3(pos.z, 0.0, -pos.x));
    float approach = dot(tangent, -viewDir);
    float doppler = mix(0.60, 1.54, smoothstep(-1.0, 1.0, approach));

    float energy = (env * (0.48 + 2.55 * density)
                    + (innerCrest * 1.28 + midRibbon * 0.76) * vertFade) * doppler;

    // Separación cromática editorial estricta:
    // - Exterior, alas, parte derecha y halo de lente -> plata / pizarra fría (#DCE4EE / #8C99AA)
    // - Zona energética interna + arco izquierdo en aproximación -> ámbar-cobre contenido (#D98A4E -> #F5CFA0)
    float coreProx = exp(-normRBase * 4.35);
    float approachWarm = smoothstep(-0.20, 0.85, approach);
    float heat = coreProx * mix(0.38, 1.25, approachWarm);

    vec3 coolCol = mix(COL_SLATE, COL_SILVER, smoothstep(0.10, 0.82, density + innerCrest * 0.38));
    vec3 warmCol = mix(COL_AMBER, COL_CREAM, smoothstep(0.28, 0.96, heat + innerCrest * 0.25));
    float warmMix = smoothstep(0.26, 0.82, heat) * 0.88;
    vec3 col = mix(coolCol, warmCol, warmMix);

    // Picos más energéticos suavemente hacia blanco marfil limpio
    col = mix(col, COL_IVORY, smoothstep(1.45, 3.00, energy) * 0.45);

    return vec4(col * energy, energy);
}

// -----------------------------------------------------------------------------
// Trazado geodésico Schwarzschild (Velocity Verlet sin normalizar v)
// -----------------------------------------------------------------------------
BHResult traceBlackHole(vec2 cellUv, float aspect, float t) {
    BHResult res;
    res.color = vec3(0.0);
    res.lum = 0.0;
    res.shadowMask = 1.0;
    res.midBand = 0.0;
    res.frontBridge = 0.0;

    // Escala de aspecto primero y luego roll cinematográfico
    vec2 p = vec2(cellUv.x * aspect, cellUv.y + Y_SHIFT);
    p = rot2(CAM_ROLL) * p;

    // Cámara en +Z mirando al origen -> +X derecha, +Y arriba (base diestra)
    vec3 ro = vec3(0.0, CAM_DIST * sin(CAM_ELEV), CAM_DIST * cos(CAM_ELEV));
    vec3 forward = normalize(-ro);
    vec3 right = normalize(cross(forward, vec3(0.0, 1.0, 0.0)));
    vec3 up = cross(right, forward);

    vec3 rd = normalize(forward + (p.x * right + p.y * up) * FOV_SCALE);

    vec3 pos = ro;
    vec3 vel = rd;
    vec3 Lvec = cross(pos, vel);
    float h2 = dot(Lvec, Lvec);
    float b = sqrt(h2);

    vec3 accumCol = vec3(0.0);
    float accumAlpha = 0.0;
    float minR = 1e6;
    bool hitHorizon = false;
    float maxMidBand = 0.0;

    float r2 = dot(pos, pos);
    float r = sqrt(r2);
    vec3 acc = -1.5 * h2 * pos / (r2 * r2 * r);

    // 64 pasos adaptativos con Velocity Verlet simpléctico
    for (int i = 0; i < 64; i++) {
        minR = min(minR, r);

        if (r < R_EVENT) {
            hitHorizon = true;
            break;
        }
        if (r > 24.0 && dot(pos, vel) > 0.0) {
            break;
        }

        float dt = clamp(r * 0.095, 0.06, 0.85);
        float distPlane = abs(pos.y);
        if (r > 1.7 && r < 11.6 && distPlane < 0.78) {
            dt = min(dt, mix(0.070, 0.25, distPlane / 0.78));
        }

        vec3 prevPos = pos;
        vec3 halfVel = vel + acc * (0.5 * dt);
        pos = prevPos + halfVel * dt;

        r2 = dot(pos, pos);
        r = sqrt(max(r2, 1e-4));
        acc = -1.5 * h2 * pos / (r2 * r2 * r);
        vel = halfVel + acc * (0.5 * dt);

        bool crossed = (prevPos.y * pos.y <= 0.0);
        if (crossed || abs(pos.y) < 0.34) {
            vec3 samplePos = pos;
            float weight = dt * 1.18;
            if (crossed) {
                float f = abs(prevPos.y) / max(abs(prevPos.y - pos.y), 1e-4);
                samplePos = mix(prevPos, pos, f);
                weight = max(weight, 0.28);
            }
            vec4 d = sampleDisk(samplePos, normalize(vel), t);
            if (d.a > 0.001) {
                float transmittance = 1.0 - accumAlpha;
                float contrib = min(1.0, d.a * weight * 0.92);
                accumCol += d.rgb * weight * 0.88 * transmittance;
                accumAlpha = min(0.985, accumAlpha + contrib * transmittance * 0.70);
                maxMidBand = max(maxMidBand,
                    smoothstep(0.10, 0.55, d.a) * (1.0 - smoothstep(0.75, 1.85, d.a)));
            }
        }
    }

    // Anillo de fotones nítido y continuo en 360° con asimetría Doppler
    float ringDist = b - B_CRIT;
    float dopplerAz = smoothstep(-0.92, 0.92, -p.x);
    float ringAsym = mix(0.74, 1.56, dopplerAz);

    float photonThin = exp(-pow((ringDist - 0.020) / 0.058, 2.0)) * ringAsym;
    float photonRim  = exp(-pow((ringDist - 0.145) / 0.20, 2.0)) * mix(0.46, 1.02, dopplerAz);
    float grazing    = exp(-max(minR - 1.50, 0.0) * 2.8) * (hitHorizon ? 0.0 : 1.0);

    // Anillo frío plata en derecha/lente, ámbar-crema sutil en arco izquierdo
    vec3 ringColor = mix(COL_SILVER, COL_CREAM, 0.56 * dopplerAz);
    vec3 rimColor  = mix(COL_SLATE, COL_AMBER, 0.34 * dopplerAz);

    if (!hitHorizon) {
        accumCol += ringColor * photonThin * 0.96;
        accumCol += rimColor  * photonRim  * 0.24;
        accumCol += COL_SILVER * grazing   * 0.22;
    }

    // Horizonte de sucesos negro puro #000000 (cruzado limpiamente por el puente frontal del disco)
    float shadowEdge  = hitHorizon ? 0.0 : smoothstep(-0.01, 0.04, ringDist);
    float frontBridge = smoothstep(0.02, 0.18, accumAlpha);
    float finalShadow = max(shadowEdge, frontBridge);

    res.shadowMask = finalShadow;
    res.frontBridge = frontBridge;
    res.color = accumCol * (hitHorizon ? frontBridge : 1.0);
    res.lum = dot(res.color, vec3(0.299, 0.587, 0.114));
    res.midBand = maxMidBand;
    return res;
}

// -----------------------------------------------------------------------------
// Campo estelar minimalista y sereno en el espacio negro exterior
// -----------------------------------------------------------------------------
vec3 sampleStarfield(vec2 cellId, float t, float bhMask) {
    float r = hash21(cellId + vec2(3.7, 9.2));
    if (r < 0.9902) return vec3(0.0);

    float intensity = smoothstep(0.9902, 0.9998, r);
    float twinkle = 0.87 + 0.13 * sin(t * (0.36 + hash21(cellId * 1.7) * 0.40)
                                     + hash21(cellId + 41.3) * TAU);
    float val = mix(0.14, 0.52, intensity) * twinkle * bhMask;
    vec3 tint = mix(COL_SLATE, COL_SILVER, hash21(cellId + 17.9));
    return tint * val;
}

void main() {
    vec2 res = max(uResolution, vec2(1.0));
    vec2 cellSz = max(uCellSize, vec2(4.0));

    // Coordenada física exacta alineada a la rejilla del panel
    vec2 fragPx = qt_TexCoord0 * res;
    vec2 cellId = floor(fragPx / cellSz);
    vec2 localPx = floor(fragPx - cellId * cellSz);

    // Centrado 5x7 dentro de celda 6x8 (1px limpio entre glifos)
    vec2 pad = floor((cellSz - vec2(5.0, 7.0)) * 0.5);
    ivec2 glyphCoord = ivec2(localPx - pad);

    vec2 cellCenterPx = (cellId + 0.5) * cellSz;
    vec2 cellUv = (cellCenterPx / res) * 2.0 - 1.0;
    cellUv.y = -cellUv.y;

    float aspect = res.x / res.y;

    // 1. Trazado principal en el centro exacto de la celda
    BHResult bh = traceBlackHole(cellUv, aspect, uTime);

    // Viñeta suave para negro puro editorial en bordes y bajo Bar.qml
    float edgeDist = length(vec2(cellUv.x * 0.84, cellUv.y * 1.02));
    float vignette = 1.0 - smoothstep(0.78, 1.42, edgeDist);
    float lum = bh.lum * vignette;

    // Parpadeo sutil solo en filamentos medios (calmado, sin estrobo)
    float cellSeed = hash12(cellId * 0.73 + 5.1);
    float microShimmer = 1.0 + 0.045 * bh.midBand * sin(uTime * 0.92 + cellSeed * TAU);
    lum *= microShimmer;

    // Tone-mapping suave editorial
    float mappedLum = 1.0 - exp(-lum * 0.90);
    mappedLum = pow(clamp(mappedLum, 0.0, 1.0), 0.84);

    // Estrellas mínimas solo fuera del disco y del horizonte
    float starMask = clamp(1.0 - smoothstep(0.015, 0.085, mappedLum), 0.0, 1.0)
                   * smoothstep(0.42, 0.72, length(vec2(cellUv.x * aspect, cellUv.y)));
    vec3 starCol = sampleStarfield(cellId, uTime, starMask);

    // Preservar tinte cromático editorial (plata fría exterior / ámbar contenido interior)
    vec3 baseTint = (bh.lum > 1e-4) ? (bh.color / bh.lum) : COL_SILVER;
    float maxC = max(baseTint.r, max(baseTint.g, baseTint.b));
    baseTint = (maxC > 1e-4) ? (baseTint / maxC) : COL_SILVER;

    // Selección de micro-glifo [0..9] con dither Bayer 4x4 para gradación sin banding
    float dither = bayer4(ivec2(cellId)) * 0.036;
    float glyphVal = clamp(mappedLum + dither, 0.0, 1.0);
    vec3 glyphColor = vec3(0.0);

    if (mappedLum > 0.024) {
        float curved = pow(glyphVal, 0.88);
        int level = clamp(int(floor(curved * 9.0 + 0.5)), 1, 9);
        float pxMask = sampleGlyph5x7(level, glyphCoord);
        float brightness = mix(0.24, 1.06, mappedLum) * microShimmer;
        glyphColor = baseTint * brightness * pxMask;
    } else if (dot(starCol, starCol) > 1e-6) {
        float sLum = max(starCol.r, max(starCol.g, starCol.b));
        int sLvl = (sLum > 0.30) ? 2 : 1;
        glyphColor = starCol * sampleGlyph5x7(sLvl, glyphCoord);
    }

    // 2. Capa óptica subyacente (~15%) 100% POR PÍXEL (cero escalones de celda en el halo!)
    vec2 pxUv = (fragPx / res) * 2.0 - 1.0;
    pxUv.y = -pxUv.y;
    vec2 pPx = rot2(CAM_ROLL) * vec2(pxUv.x * aspect, pxUv.y + Y_SHIFT);
    float pxEdgeDist = length(vec2(pxUv.x * 0.84, pxUv.y * 1.02));
    float pxVignette = 1.0 - smoothstep(0.78, 1.42, pxEdgeDist);

    float shadowProjR = (B_CRIT / sqrt(CAM_DIST * CAM_DIST - B_CRIT * B_CRIT)) / FOV_SCALE;
    float approxR = length(pPx);
    float dopplerPx = smoothstep(-0.90, 0.90, -pPx.x);

    // Máscara de horizonte suave por píxel (anillo nítido sin sangrar hacia el vacío interior)
    float innerCut = smoothstep(shadowProjR - 0.005, shadowProjR + 0.015, approxR);
    // Cinta ecuatorial frontal suave por píxel (curvatura real vista desde ~12.6°)
    float bandCenterY = -0.072 * sqrt(max(0.0, 1.0 - pow(pPx.x / 0.88, 2.0)));
    float bandShape   = exp(-pow((pPx.y - bandCenterY) / 0.048, 2.0))
                      * exp(-pow(abs(pPx.x) / 0.78, 2.2));

    float photonGlow = exp(-pow((approxR - (shadowProjR + 0.007)) / 0.028, 2.0))
                     * mix(0.55, 1.25, dopplerPx) * innerCut;
    float diskGlow   = bandShape * mix(0.50, 1.22, dopplerPx)
                     * max(innerCut, smoothstep(0.025, 0.000, abs(pPx.y - bandCenterY) - 0.012));

    // Halo frío plata en el lado derecho/exterior, ámbar suave solo en el núcleo izquierdo
    float warmGlowMask = exp(-max(approxR - shadowProjR, 0.0) * 5.2) * dopplerPx;
    vec3 bloomTint = mix(mix(COL_SLATE, COL_SILVER, dopplerPx),
                         mix(COL_AMBER, COL_CREAM, dopplerPx),
                         clamp(warmGlowMask * 1.15, 0.0, 0.85));

    // ~85% micro-glifos nítidos + ~15% halo suave subyacente (cinta contenida para preservar el vacío negro)
    vec3 bloomLayer = bloomTint * (photonGlow * 0.145 + diskGlow * 0.058) * pxVignette;

    vec3 outCol = glyphColor * 0.88 + bloomLayer;

    // Clamping limpio a #000000 absoluto en fondo y horizonte
    outCol = clamp(outCol, 0.0, 1.0);
    float dead = smoothstep(0.002, 0.010, max(outCol.r, max(outCol.g, outCol.b)));
    outCol *= dead;

    fragColor = vec4(outCol * qt_Opacity, qt_Opacity);
}
