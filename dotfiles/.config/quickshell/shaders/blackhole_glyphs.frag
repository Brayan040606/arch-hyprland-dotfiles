#version 440

// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/shaders/blackhole_glyphs.frag
// PASADA 2 (resolución nativa 1920×1080 — acabado metálico v3 pulido):
//   - Conserva exactamente la silueta horizontal simétrica y el círculo central
//     negro limpio de v3 con borde Fresnel interno frío muy sutil.
//   - Anillo de fotones más fino y preciso + halo/bloom exponencial más suave y amplio.
//   - Micro-hebras metálicas afiladas de alto contraste (grietas #05070A vs platino).
//   - Polvo estelar más nítido a lo largo de la banda ecuatorial.
//   - Tonemapping ACES + dithering IGN sutil contra banding.
//
// Compilar con:
//   /usr/lib/qt6/bin/qsb --glsl "300 es,330,440" --hlsl 50 --msl 12 \
//       -o blackhole_glyphs.frag.qsb blackhole_glyphs.frag
// -----------------------------------------------------------------------------

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float uTime;
    vec2 uResolution;
    vec2 uCellSize;
    vec2 uGridSize;
};

layout(binding = 1) uniform sampler2D uSimTex;

const float TAU = 6.28318530718;
// Radio exacto del horizonte de sucesos de v3 (sincronizado con blackhole_sim.frag)
const float R_HORIZON = 0.275;

// Paleta metálica fría cromo/titanio sobre negro puro #000000
const vec3 COL_STEEL    = vec3(0.020, 0.027, 0.039); // #05070A acero/grafito oscuro
const vec3 COL_TITANIUM = vec3(0.490, 0.560, 0.655); // medios plata/titanio
const vec3 COL_PLATINUM = vec3(0.950, 0.980, 1.030); // crestas platino/blanco frío
const vec3 COL_CYAN_CA  = vec3(0.610, 0.815, 1.070); // aberración cromática mínima azul/cian
const vec3 COL_FRESNEL  = vec3(0.440, 0.615, 0.830); // luz rasante interna fría muy sutil

float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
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

// Interleaved Gradient Noise (dithering sutil anti-banding)
float ign(vec2 fragPx) {
    return fract(52.9829189 * fract(dot(fragPx, vec2(0.06711056, 0.00583715))));
}

// Tonemapping fílmico ACES (Narkowicz)
vec3 acesToneMap(vec3 x) {
    const float a = 2.51;
    const float b = 0.03;
    const float c = 2.43;
    const float d = 0.59;
    const float e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}

// Doble anillo de fotones más fino y preciso
float evalDoubleRing(float r, float rBase, float wPrimary, float irreg, float doppler) {
    float d1 = r - rBase;
    float d2 = r - (rBase + 0.0165);
    float primary   = exp(-pow(d1 / wPrimary, 2.0)) * 2.65 * irreg * doppler;
    float secondary = exp(-pow(d2 / (wPrimary * 1.45), 2.0)) * 0.52 * mix(0.84, 1.18, clamp(doppler - 0.72, 0.0, 1.0));
    return primary + secondary;
}

// Polvo estelar y chispas metálicas más nítidas a lo largo de la banda ecuatorial (1080p)
vec2 equatorialSparks(vec2 p, float psi, float phi, float t) {
    float ax = abs(p.x);
    float wingMask = smoothstep(0.32, 0.90, ax)
                   * exp(-pow(abs(psi) / mix(0.068, 0.036, smoothstep(0.42, 1.65, ax)), 2.0));
    if (wingMask < 0.008) return vec2(0.0);

    float uFlow = abs(phi) + t * 0.058;

    // Capa A: chispas brillantes nítidas con variación de tamaño/brillo
    vec2 g1 = vec2(uFlow * 64.0, psi * 205.0);
    vec2 id1 = floor(g1);
    vec2 f1 = fract(g1) - 0.5;
    float r1 = hash12(id1 + 3.17);
    float sparkHi = 0.0;
    if (r1 > 0.905) {
        vec2 j = (vec2(hash12(id1 + 11.3), hash12(id1 + 29.7)) - 0.5) * 0.62;
        float sizeVar = mix(0.065, 0.18, hash12(id1 + 43.2));
        vec2 d = f1 - j;
        float dist = length(vec2(d.x * 0.62, d.y * 1.55));
        float tw = 0.72 + 0.28 * sin(t * (0.55 + r1 * 0.75) + r1 * TAU * 9.0);
        sparkHi = smoothstep(sizeVar, 0.012, dist) * mix(0.75, 2.35, smoothstep(0.905, 0.999, r1)) * tw;
    }

    // Capa B: partículas medias finas a lo largo de toda la banda ecuatorial
    vec2 g2 = vec2(uFlow * 142.0, psi * 360.0);
    vec2 id2 = floor(g2);
    vec2 f2 = fract(g2) - 0.5;
    float r2 = hash12(id2 + 41.9);
    float sparkMid = 0.0;
    if (r2 > 0.78) {
        vec2 d = f2 - (vec2(hash12(id2 + 5.1), hash12(id2 + 19.4)) - 0.5) * 0.68;
        float sz = mix(0.09, 0.20, hash12(id2 + 67.3));
        sparkMid = smoothstep(sz, 0.018, length(d)) * smoothstep(0.78, 0.996, r2) * 0.95;
    }

    // Capa C: micro-polvo estelar subpíxel más nítido
    float micro = max(0.0, hash12(floor(vec2(uFlow * 680.0, psi * 760.0))) - 0.46) * 0.28
                * smoothstep(0.48, 1.48, ax);

    return vec2((sparkHi + sparkMid + micro) * wingMask, sparkHi * wingMask);
}

// Estrellas frías mínimas en el vacío profundo
float distantStars(vec2 fragPx, float t, float mask) {
    vec2 cell = floor(fragPx / 3.0);
    vec2 f = fract(fragPx / 3.0) - 0.5;
    float r = hash12(cell + 73.1);
    if (r < 0.9984) return 0.0;
    float tw = 0.82 + 0.18 * sin(t * (0.30 + hash12(cell + 7.4) * 0.42) + r * TAU * 13.0);
    float dotPx = smoothstep(0.48, 0.04, length(f));
    return smoothstep(0.9984, 0.99995, r) * 0.70 * tw * dotPx * mask;
}

void main() {
    vec2 res = max(uResolution, vec2(1.0));
    float aspect = res.x / res.y;

    vec2 fragPx = qt_TexCoord0 * res;
    vec2 uv = qt_TexCoord0 * 2.0 - 1.0;
    uv.y = -uv.y;
    vec2 p = vec2(uv.x * aspect, uv.y);

    float r = length(p);
    float r2 = max(r * r, 1e-5);

    // 1. Círculo central negro puro con borde Fresnel interno frío muy sutil (v3)
    if (r < R_HORIZON) {
        float rn = r / R_HORIZON;
        float nz = sqrt(max(0.0, 1.0 - rn * rn));
        float fresnel = pow(1.0 - nz, 12.5) * smoothstep(0.78, 0.996, rn);
        float dopplerIn = mix(0.80, 1.20, smoothstep(-1.0, 1.0, -p.x / max(r, 0.05)));
        vec3 innerCol = COL_FRESNEL * fresnel * 0.42 * dopplerIn + COL_STEEL * fresnel * 0.22;
        vec3 mappedIn = acesToneMap(innerCol);
        float maxIn = max(mappedIn.r, max(mappedIn.g, mappedIn.b));
        if (maxIn > 0.002) {
            mappedIn = clamp(mappedIn + (ign(fragPx) - 0.5) * (1.2 / 255.0), 0.0, 1.0);
        } else {
            mappedIn = vec3(0.0);
        }
        fragColor = vec4(mappedIn * qt_Opacity, qt_Opacity);
        return;
    }

    float dR = r - R_HORIZON;
    float invR2 = (R_HORIZON * R_HORIZON) / r2;
    float psi = p.y * (1.0 - invR2);
    float phi = p.x * (1.0 + invR2);

    // 2. Filamentos HDR + micro-hebras especulares afiladas a 1080p nativos
    vec4 sim = texture(uSimTex, qt_TexCoord0);
    float flowBase = -log(max(1.0 - min(sim.r, 0.985), 0.015)) / 0.86;
    float ridgeMask = sim.g;
    float envMask = sim.a;

    // 1 octava afilada nativa a 1080p para separar hebras metálicas de 1 px sobre grietas #05070A
    float uFlow1080 = abs(phi) + uTime * 0.048;
    float microN = valueNoise(vec2(uFlow1080 * 6.4, psi * 84.0 + sim.r * 2.4));
    float microRidge = pow(clamp(1.0 - abs(2.0 * microN - 1.0), 0.0, 1.0), 3.8);
    float sharpBoost = mix(0.58, 1.56, microRidge);
    float flowHDR = flowBase * sharpBoost;

    // 3. Halo/bloom exponencial más suave y amplio (caché L1 en un solo pase)
    vec2 txlMid  = 3.4 / max(uGridSize, vec2(1.0));
    vec2 txlWide = 11.0 / max(uGridSize, vec2(1.0));
    float bMid = (texture(uSimTex, clamp(qt_TexCoord0 + vec2( txlMid.x, 0.0), 0.0, 1.0)).b
                + texture(uSimTex, clamp(qt_TexCoord0 + vec2(-txlMid.x, 0.0), 0.0, 1.0)).b
                + texture(uSimTex, clamp(qt_TexCoord0 + vec2(0.0,  txlMid.y), 0.0, 1.0)).b
                + texture(uSimTex, clamp(qt_TexCoord0 + vec2(0.0, -txlMid.y), 0.0, 1.0)).b) * 0.25;
    float bWide = (texture(uSimTex, clamp(qt_TexCoord0 + vec2( txlWide.x,  txlWide.y * 0.72), 0.0, 1.0)).b
                 + texture(uSimTex, clamp(qt_TexCoord0 + vec2(-txlWide.x,  txlWide.y * 0.72), 0.0, 1.0)).b
                 + texture(uSimTex, clamp(qt_TexCoord0 + vec2( txlWide.x, -txlWide.y * 0.72), 0.0, 1.0)).b
                 + texture(uSimTex, clamp(qt_TexCoord0 + vec2(-txlWide.x, -txlWide.y * 0.72), 0.0, 1.0)).b) * 0.25;

    // 4. Doble anillo de fotones más fino y preciso + aberración cromática azul/cian mínima
    float ang = atan(p.y, p.x);
    float ringIrreg = 1.0
                    + 0.13 * sin(ang * 3.0 + uTime * 0.16)
                    + 0.08 * sin(ang * 7.0 - uTime * 0.10 + 1.3)
                    + 0.05 * sin(ang * 13.0 + uTime * 0.08 + 2.7)
                    + 0.04 * sin(ang * 23.0 - uTime * 0.06 + 0.5);
    float rOff = 0.0018 * sin(ang * 5.0 - uTime * 0.07)
               + 0.0010 * sin(ang * 11.0 + uTime * 0.05 + 1.1);
    float rBase = R_HORIZON + 0.0022 + rOff;
    float wPrim = 0.0034 + 0.0010 * sin(ang * 4.0 + 0.7);

    float doppler = mix(0.80, 1.24, smoothstep(-1.0, 1.0, -p.x / max(r, 0.08)));

    float caShift = 0.0014;
    float ringR = evalDoubleRing(r + caShift, rBase, wPrim, ringIrreg, doppler);
    float ringG = evalDoubleRing(r,           rBase, wPrim, ringIrreg, doppler);
    float ringB = evalDoubleRing(r - caShift, rBase, wPrim, ringIrreg, doppler);

    vec3 ringHDR = vec3(ringR * 0.88, ringG * 0.99, ringB * 1.14);

    // Bloom exponencial más suave y amplio fundiéndose limpiamente hacia #000000
    float ringBloomTight = exp(-dR * 30.0) * 0.52 * doppler * ringIrreg;
    float ringBloomMid   = exp(-dR * 9.0)  * 0.26 * mix(0.86, 1.14, clamp(doppler - 0.72, 0.0, 1.0));
    float ringBloomWide  = exp(-dR * 3.1)  * 0.115;

    // 5. Paleta metálica de alto contraste (#05070A -> plata/titanio -> platino frío)
    float specWeight = clamp(ridgeMask * 0.85 + microRidge * 0.52, 0.0, 1.0);
    vec3 flowTint = mix(COL_STEEL * 2.6, COL_TITANIUM, smoothstep(0.08, 0.82, flowHDR * 0.82));
    flowTint = mix(flowTint, COL_PLATINUM, smoothstep(0.62, 1.65, flowHDR * 0.90 + specWeight * 0.58));
    vec3 colHDR = flowTint * flowHDR + COL_STEEL * envMask * 0.28;

    colHDR += mix(COL_TITANIUM, COL_CYAN_CA, 0.36) * (bMid * 0.36 + bWide * 0.26);
    colHDR += ringHDR;
    colHDR += mix(COL_PLATINUM, COL_CYAN_CA, 0.28) * ringBloomTight;
    colHDR += mix(COL_TITANIUM, COL_CYAN_CA, 0.44) * (ringBloomMid + ringBloomWide);

    // Polvo estelar y chispas metálicas más nítidas en la banda ecuatorial
    vec2 sparks = equatorialSparks(p, psi, phi, uTime);
    colHDR += mix(COL_TITANIUM, COL_PLATINUM, clamp(sparks.y, 0.0, 1.0)) * sparks.x;

    // Estrellas frías discretas en el vacío exterior
    float starMask = (1.0 - smoothstep(0.03, 0.15, sim.r))
                   * smoothstep(R_HORIZON + 0.18, R_HORIZON + 0.44, r);
    float stars = distantStars(fragPx, uTime, starMask);
    colHDR += mix(COL_TITANIUM, COL_PLATINUM, 0.55) * stars;

    // Acoplamiento suave con Fresnel interno
    float horizonAA = smoothstep(R_HORIZON - 0.0016, R_HORIZON + 0.0024, r);
    vec3 fresnelOut = COL_FRESNEL * 0.40 * doppler * (1.0 - horizonAA);
    colHDR = colHDR * horizonAA + fresnelOut;

    // 6. Tonemapping ACES + dithering IGN sutil contra banding
    vec3 outCol = acesToneMap(colHDR);

    float maxOut = max(outCol.r, max(outCol.g, outCol.b));
    if (maxOut > 0.0025 && maxOut < 0.996) {
        outCol = clamp(outCol + (ign(fragPx) - 0.5) * (1.35 / 255.0), 0.0, 1.0);
    } else if (maxOut <= 0.0025) {
        outCol = vec3(0.0);
    }

    fragColor = vec4(outCol * qt_Opacity, qt_Opacity);
}
