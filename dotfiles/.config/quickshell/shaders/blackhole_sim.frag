#version 440

// -----------------------------------------------------------------------------
// dotfiles/.config/quickshell/shaders/blackhole_sim.frag
// PASADA 1 (media resolución: 960×540 -> 4× menos carga GPU).
// Forma exacta de la silueta horizontal simétrica (v3) con acabado pulido:
//   - Sin zonas quemadas en los flancos izquierdo/derecho (combinación suave
//     sin doble suma entre arco envolvente y banda ecuatorial).
//   - Grietas más profundas (#05070A) y hebras finas afiladas de metal líquido.
// Empaqueta en RGBA8:
//   R = luminancia HDR de filamentos comprimida (1 - exp(-e * 0.82))
//   G = máscara de cresta especular [0..1]
//   B = semilla de bloom (solo crestas brillantes)
//   A = máscara envolvente suave (cero sangrado dentro del círculo negro)
//
// Compilar con:
//   /usr/lib/qt6/bin/qsb --glsl "300 es,330,440" --hlsl 50 --msl 12 \
//       -o blackhole_sim.frag.qsb blackhole_sim.frag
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

// Radio exacto del horizonte de sucesos de v3 (sincronizado con blackhole_glyphs.frag)
const float R_HORIZON = 0.275;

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

// Ridged fBm afilado (metal líquido / plasma con grietas oscuras profundas)
float ridgedFbm4(vec2 p) {
    float sum = 0.0;
    float amp = 0.56;
    float weight = 1.0;
    mat2 m = mat2(0.84, -0.54, 0.54, 0.84);
    for (int i = 0; i < 4; i++) {
        float n = valueNoise(p);
        float r = 1.0 - abs(2.0 * n - 1.0);
        r = r * r * weight;
        weight = clamp(r * 1.85, 0.14, 1.0);
        sum += r * amp;
        p = m * p * 2.08 + vec2(7.3, 13.1);
        amp *= 0.48;
    }
    return sum;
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

void main() {
    vec2 res = max(uResolution, vec2(1.0));
    float aspect = res.x / res.y;

    vec2 uv = qt_TexCoord0 * 2.0 - 1.0;
    uv.y = -uv.y;
    vec2 p = vec2(uv.x * aspect, uv.y);

    float r = length(p);
    float r2 = max(r * r, 1e-5);

    if (r < R_HORIZON - 0.015) {
        fragColor = vec4(0.0, 0.0, 0.0, 0.0);
        return;
    }

    float dR = max(r - R_HORIZON, 0.0);
    float ax = abs(p.x);
    float ay = abs(p.y);

    // Coordenadas armónicas exactas de v3 (silueta horizontal simétrica)
    float invR2 = (R_HORIZON * R_HORIZON) / r2;
    float psi = p.y * (1.0 - invR2);
    float apsi = abs(psi);
    float phi = p.x * (1.0 + invR2);

    // Flujo lento y orgánico hacia el horizonte (cero costura en x=0)
    float flowSpeed = 0.048;
    float uLeft  = (-phi) + uTime * flowSpeed;
    float uRight = ( phi) + uTime * flowSpeed;
    float centerBlend = smoothstep(-0.36, 0.36, p.x);

    // Domain warping + ridged fBm (ramas optimizadas para Intel iGPU)
    float warp = 0.0;
    float rBroad = 0.0;
    float rSharp = 0.0;
    if (centerBlend <= 0.001) {
        warp = fbm3(vec2(uLeft * 0.95, psi * 7.2 + 1.5)) - 0.5;
        rBroad = ridgedFbm4(vec2(uLeft * 1.48 + warp * 1.25, psi * 17.5 - warp * 2.35 + 0.8));
        rSharp = ridgedFbm4(vec2(uLeft * 2.75 + rBroad * 0.58, psi * 36.0 + warp * 2.00 + 4.1));
    } else if (centerBlend >= 0.999) {
        warp = fbm3(vec2(uRight * 0.95, psi * 7.2 + 5.7)) - 0.5;
        rBroad = ridgedFbm4(vec2(uRight * 1.48 + warp * 1.25, psi * 17.5 - warp * 2.35 + 8.3));
        rSharp = ridgedFbm4(vec2(uRight * 2.75 + rBroad * 0.58, psi * 36.0 + warp * 2.00 + 11.4));
    } else {
        float wL = fbm3(vec2(uLeft  * 0.95, psi * 7.2 + 1.5));
        float wR = fbm3(vec2(uRight * 0.95, psi * 7.2 + 5.7));
        warp = mix(wL, wR, centerBlend) - 0.5;

        float bL = ridgedFbm4(vec2(uLeft  * 1.48 + warp * 1.25, psi * 17.5 - warp * 2.35 + 0.8));
        float bR = ridgedFbm4(vec2(uRight * 1.48 + warp * 1.25, psi * 17.5 - warp * 2.35 + 8.3));
        rBroad = mix(bL, bR, centerBlend);

        float sL = ridgedFbm4(vec2(uLeft  * 2.75 + bL * 0.58, psi * 36.0 + warp * 2.00 + 4.1));
        float sR = ridgedFbm4(vec2(uRight * 2.75 + bR * 0.58, psi * 36.0 + warp * 2.00 + 11.4));
        rSharp = mix(sL, sR, centerBlend);
    }

    // Contraste refinado: grietas acero/grafito muy oscuras + hebras finas y capas superpuestas
    float strandsMain = pow(smoothstep(0.18, 0.94, rBroad), 2.25);
    float strandsFine = pow(smoothstep(0.20, 0.96, rSharp), 2.65);
    float darkCracks  = smoothstep(0.12, 0.54, rBroad * 0.62 + rSharp * 0.38);
    float metalCore   = (strandsMain * 0.92 + strandsFine * 0.88) * mix(0.14, 1.0, darkCracks);
    float ridgeMask   = clamp(pow(max(rBroad * 0.52 + rSharp * 0.68 - 0.28, 0.0), 1.95) * 1.65, 0.0, 1.0);

    // Envolventes C∞ exactas de v3 (misma forma simétrica arriba/abajo y borde a borde)
    float archW   = mix(0.022, 0.235, exp(-pow(ax / 0.62, 1.65)));
    float lensEnv = exp(-pow(apsi / max(archW, 0.010), 2.0));

    float outerW   = mix(0.055, 0.375, exp(-pow(ax / 0.78, 1.50)));
    float outerEnv = exp(-pow(apsi / max(outerW, 0.014), 2.0));

    float extFactor = smoothstep(0.42, 1.55, ax);
    float eqSigma   = mix(0.014, 0.052, exp(-pow(max(ax - R_HORIZON, 0.0) / 0.46, 1.80)));
    float eqEnv     = exp(-pow(apsi / eqSigma, 2.0));

    // Asimetría Doppler sutil
    float doppler = mix(0.84, 1.20, smoothstep(-1.0, 1.0, -p.x / max(r, 0.08)));
    doppler = mix(1.0, doppler, exp(-dR * 1.65));

    // Control estricto de zonas quemadas en los costados (9 y 3 en punto pegados al círculo)
    float poleLift  = 0.82 + 0.48 * exp(-pow(ax / (R_HORIZON * 1.50), 2.0)) * exp(-pow(dR / 0.20, 1.6));
    float flankTame = mix(1.0, 0.44, exp(-pow((ax - (R_HORIZON + 0.10)) / 0.22, 2.0))
                                   * exp(-pow(ay / 0.16, 2.0)));
    // Atenuación suave también justo en el nacimiento de ambas alas internas (evita parche blanco)
    float innerWingTame = mix(1.0, 0.62, exp(-pow((ax - 0.56) / 0.28, 2.0))
                                       * exp(-pow(ay / 0.10, 2.0)));

    // Fusión sin doble suma entre arco envolvente y banda ecuatorial (revela capas superpuestas)
    float lensLayer = lensEnv * (0.02 + metalCore * 1.04) * poleLift * flankTame;
    float eqLayer   = eqEnv * (0.03 + metalCore * 0.96) * mix(0.56, 0.52, extFactor) * flankTame * innerWingTame;
    float flowHDR   = max(lensLayer, eqLayer) + min(lensLayer, eqLayer) * 0.22 + outerEnv * strandsFine * 0.36;

    float edgeTaper = mix(1.0, 0.80, smoothstep(1.22, 1.78, ax));
    float vFade     = 1.0 - smoothstep(0.56, 0.90, ay);
    flowHDR *= edgeTaper * vFade * doppler;

    // Compresión suave solo de picos extremos para que nunca se empasten en un bloque blanco
    flowHDR = flowHDR / (1.0 + flowHDR * 0.24);

    // Valle oscuro nítido justo fuera del anillo de fotones
    float innerContrast = mix(0.24, 1.0, smoothstep(0.012, 0.068, dR));
    flowHDR *= innerContrast;

    // Semilla de bloom solo desde crestas brillantes
    float bloomSeed = max(0.0, flowHDR - 0.28);

    float encR = 1.0 - exp(-flowHDR * 0.86);
    float encG = clamp(ridgeMask * vFade * edgeTaper, 0.0, 1.0);
    float encB = 1.0 - exp(-bloomSeed * 1.18);
    float encA = clamp(max(lensEnv, eqEnv * 0.65), 0.0, 1.0) * vFade * smoothstep(0.0, 0.008, dR);

    fragColor = vec4(encR, encG, encB, encA);
}
