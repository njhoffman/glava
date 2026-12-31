 #ifndef _SMOOTH_GLSL
#define _SMOOTH_GLSL

#include ":util/common.glsl"

#include "@smooth_parameters.glsl"
#include ":smooth_parameters.glsl"

#define average 0
#define maximum 1
#define hybrid 2

/* The sample rate of the audio textures, in Hz: GLava sets it in every program that uses it */
uniform float _audio_rate;

/* At most 1, the end of the texture: with SAMPLE_RANGE 1.0 the logarithm of 0 is infinite, and the loops below
   would never end */
float scale_audio(float idx) {
    if (float(SAMPLE_LOW_HZ) > 0.0 || float(SAMPLE_HIGH_HZ) > 0.0) {
        /* the same curve between the two limits: exp(-SAMPLE_SCALE * f) falls evenly along it */
        float top = 0.5 * max(_audio_rate, 1.0); /* the frequency at the end of the texture */
        float lo = exp(-(SAMPLE_SCALE) * min(float(SAMPLE_LOW_HZ) / top, 1.0));
        float hi = float(SAMPLE_HIGH_HZ) > 0.0 ? exp(-(SAMPLE_SCALE) * min(float(SAMPLE_HIGH_HZ) / top, 1.0))
                                               : 1.0 - (SAMPLE_RANGE);
        return clamp(-log(max(mix(lo, hi, idx), 1e-30)) / (SAMPLE_SCALE), 0.0, 1.0);
    }
    return min(-log(max((-(SAMPLE_RANGE) * idx) + 1, 1e-30)) / (SAMPLE_SCALE), 1.0);
}

float iscale_audio(float idx) {
    return -log((SAMPLE_RANGE) * idx) / (SAMPLE_SCALE);
}

/* Note: the _SMOOTH_FACTOR macro is defined by GLava itself, from `#request setsmoothfactor`*/

/* The texel at s, inside the texture; and the weight at s of a range with the middle rm and the half width m */
#define AUDIO_TEXEL(s) texelFetch(tex, min(int(round(s)), tex_sz - 1), 0).r
#define AUDIO_WEIGHT(s) ROUND_FORMULA(clamp((m - abs(rm - (s))) / max(m, 1e-6), 0, 1))

float smooth_audio(in sampler1D tex, int tex_sz, highp float idx) {
    
    #if _PRE_SMOOTHED_AUDIO < 1
    float
        smin = scale_audio(clamp(idx - _SMOOTH_FACTOR, 0, 1)) * tex_sz,
        smax = scale_audio(clamp(idx + _SMOOTH_FACTOR, 0, 1)) * tex_sz;
    float m = ((smax - smin) / 2.0F), s, w;
    float rm = smin + m; /* middle */
    
    #if SAMPLE_MODE == average
    float avg = 0, weight = 0;
    for (s = smin; s <= smax; s += 1.0F) {
        w = AUDIO_WEIGHT(s);
        weight += w;
        avg += AUDIO_TEXEL(s) * w;
    }
    /* a range of about one texel gives it no weight */
    return weight > 0 ? avg / weight : AUDIO_TEXEL(rm);
    #elif SAMPLE_MODE == hybrid
    float vmax = 0, avg = 0, weight = 0, v;
    for (s = smin; s < smax; s += 1.0F) {
        w = AUDIO_WEIGHT(s);
        weight += w;
        v = AUDIO_TEXEL(s) * w;
        avg += v;
        if (vmax < v)
            vmax = v;
    }
    if (weight <= 0) return AUDIO_TEXEL(rm);
    return (vmax * (1 - SAMPLE_HYBRID_WEIGHT)) + ((avg / weight) * SAMPLE_HYBRID_WEIGHT);
    #elif SAMPLE_MODE == maximum
    float vmax = 0, weight = 0, v;
    for (s = smin; s < smax; s += 1.0F) {
        w = AUDIO_WEIGHT(s);
        weight += w;
        v = AUDIO_TEXEL(s) * w;
        if (vmax < v)
            vmax = v;
    }
    return weight > 0 ? vmax : AUDIO_TEXEL(rm);
    #endif
    #else
    return texelFetch(tex, clamp(int(round(idx * tex_sz)), 0, tex_sz - 1), 0).r; /* 1.0 is the last texel */
    #endif
}

/* Applies the audio smooth sampling function three times to the adjacent values */
float smooth_audio_adj(in sampler1D tex, int tex_sz, highp float idx, highp float pixel) {
    float
        al = smooth_audio(tex, tex_sz, max(idx - pixel, 0.0F)),
        am = smooth_audio(tex, tex_sz, idx),
        ar = smooth_audio(tex, tex_sz, min(idx + pixel, 1.0F));
    return (al + am + ar) / 3.0F;
}

#ifdef TWOPI
#undef TWOPI
#endif
#ifdef PI
#undef PI
#endif
#endif /* _SMOOTH_GLSL */
