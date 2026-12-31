// Apache-2.0 JNI bridge connecting Android Kotlin to Telegram's TinyASR C API.
#define _GNU_SOURCE
#include <jni.h>
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef HAS_TINYASR
#include "tinyasr.h"
#include "tinylid.h"
static TinylidModel *g_lid = NULL;
#endif

#define JNI_FN(name) Java_com_jasonpraful_oakenkey_engine_TinyASRNative_##name

static int pin_to_performance_cores(void) {
    int cap[CPU_SETSIZE];
    int count = 0, max_cap = 0, pinned = 0;
    for (; count < CPU_SETSIZE; count++) {
        char path[64];
        snprintf(path, sizeof(path), "/sys/devices/system/cpu/cpu%d/cpu_capacity", count);
        FILE *f = fopen(path, "r");
        if (!f) break;
        if (fscanf(f, "%d", &cap[count]) != 1) cap[count] = 0;
        fclose(f);
        if (cap[count] > max_cap) max_cap = cap[count];
    }
    if (max_cap <= 0) return 0;
    cpu_set_t set;
    CPU_ZERO(&set);
    for (int i = 0; i < count; i++) {
        if (cap[i] * 10 >= max_cap * 9) {
            CPU_SET(i, &set);
            pinned++;
        }
    }
    if (pinned > 0 && sched_setaffinity(0, sizeof(set), &set) == 0) {
        return pinned;
    }
    return 0;
}

static jbyteArray cstr_to_utf8_bytes(JNIEnv *env, const char *str) {
    if (!str) return NULL;
    jsize len = (jsize)strlen(str);
    jbyteArray arr = (*env)->NewByteArray(env, len);
    if (arr) (*env)->SetByteArrayRegion(env, arr, 0, len, (const jbyte *)str);
    return arr;
}

JNIEXPORT jboolean JNICALL JNI_FN(isAvailable)(JNIEnv *env, jclass cls) {
    (void)env; (void)cls;
#ifdef HAS_TINYASR
    return JNI_TRUE;
#else
    return JNI_FALSE;
#endif
}

JNIEXPORT jlong JNICALL JNI_FN(loadModel)(JNIEnv *env, jclass cls, jobject modelBuf, jobject vadBuf, jobject paraBuf) {
    (void)cls;
#ifdef HAS_TINYASR
    pin_to_performance_cores();
    const uint8_t *m_ptr = (*env)->GetDirectBufferAddress(env, modelBuf);
    const uint8_t *v_ptr = (*env)->GetDirectBufferAddress(env, vadBuf);
    if (!m_ptr || !v_ptr) return 0;
    char err[256] = {0};
    tinyasr_models *m = tinyasr_load(
        m_ptr, (size_t)(*env)->GetDirectBufferCapacity(env, modelBuf),
        v_ptr, (size_t)(*env)->GetDirectBufferCapacity(env, vadBuf),
        err, sizeof(err)
    );
    if (!m) return 0;
    if (paraBuf) {
        const uint8_t *p_ptr = (*env)->GetDirectBufferAddress(env, paraBuf);
        if (p_ptr) {
            char perr[256] = {0};
            tinyasr_set_para(m, p_ptr, (size_t)(*env)->GetDirectBufferCapacity(env, paraBuf), perr, sizeof(perr));
        }
    }
    {
        int big = pin_to_performance_cores();
        tinyasr_set_threads(m, big > 0 ? (uint32_t)big : 4);
    }
    return (jlong)(intptr_t)m;
#else
    (void)env; (void)modelBuf; (void)vadBuf; (void)paraBuf;
    return 0;
#endif
}

JNIEXPORT void JNICALL JNI_FN(freeModel)(JNIEnv *env, jclass cls, jlong handle) {
    (void)env; (void)cls;
#ifdef HAS_TINYASR
    if (handle) tinyasr_free((tinyasr_models *)(intptr_t)handle);
#else
    (void)handle;
#endif
}

JNIEXPORT jboolean JNICALL JNI_FN(loadLid)(JNIEnv *env, jclass cls, jobject modelBuf, jobject vadBuf) {
    (void)cls;
#ifdef HAS_TINYASR
    if (g_lid) {
        tinylid_free(g_lid);
        g_lid = NULL;
    }
    const uint8_t *m_ptr = (*env)->GetDirectBufferAddress(env, modelBuf);
    const uint8_t *v_ptr = vadBuf ? (*env)->GetDirectBufferAddress(env, vadBuf) : NULL;
    if (!m_ptr) return JNI_FALSE;
    g_lid = tinylid_load(m_ptr, (size_t)(*env)->GetDirectBufferCapacity(env, modelBuf));
    if (!g_lid) return JNI_FALSE;
    if (v_ptr) {
        tinylid_set_vad(g_lid, v_ptr, (size_t)(*env)->GetDirectBufferCapacity(env, vadBuf));
    }
    return JNI_TRUE;
#else
    (void)env; (void)modelBuf; (void)vadBuf;
    return JNI_FALSE;
#endif
}

JNIEXPORT jstring JNICALL JNI_FN(detectLanguage)(JNIEnv *env, jclass cls, jfloatArray pcm, jstring candidates) {
    (void)cls;
#ifdef HAS_TINYASR
    if (!g_lid || !pcm) return NULL;
    jsize n = (*env)->GetArrayLength(env, pcm);
    if (n <= 0) return NULL;
    jfloat *samples = (*env)->GetFloatArrayElements(env, pcm, NULL);
    float *speech = (float *)malloc((size_t)n * sizeof(float));
    const float *heard = samples;
    size_t heard_n = (size_t)n;
    if (speech) {
        int64_t spoken = tinylid_speech(g_lid, samples, (size_t)n, speech);
        if (spoken > 0) {
            heard = speech;
            heard_n = (size_t)spoken;
        }
    }
    const char *cand = candidates ? (*env)->GetStringUTFChars(env, candidates, NULL) : NULL;
    char lang[32] = {0};
    float p = 0.f;
    int32_t rc = tinylid_detect(g_lid, heard, heard_n, cand, lang, sizeof lang, &p);
    (*env)->ReleaseFloatArrayElements(env, pcm, samples, JNI_ABORT);
    free(speech);
    if (cand) (*env)->ReleaseStringUTFChars(env, candidates, cand);
    if (rc != 1 || !lang[0]) return NULL;
    char out[48];
    snprintf(out, sizeof out, "%s|%.4f", lang, p);
    return (*env)->NewStringUTF(env, out);
#else
    (void)env; (void)pcm; (void)candidates;
    return NULL;
#endif
}

JNIEXPORT void JNICALL JNI_FN(sessionSetContext)(JNIEnv *env, jclass cls, jlong sessionHandle, jstring context) {
    (void)cls;
#ifdef HAS_TINYASR
    if (!sessionHandle || !context) return;
    const char *title = (*env)->GetStringUTFChars(env, context, NULL);
    tinyasr_session_set_context((tinyasr_session *)(intptr_t)sessionHandle, title, NULL, NULL, 0);
    (*env)->ReleaseStringUTFChars(env, context, title);
#else
    (void)env; (void)sessionHandle; (void)context;
#endif
}

JNIEXPORT jlong JNICALL JNI_FN(sessionNew)(JNIEnv *env, jclass cls, jlong modelHandle, jstring langStr) {
    (void)cls;
#ifdef HAS_TINYASR
    if (!modelHandle || !langStr) return 0;
    const char *lang = (*env)->GetStringUTFChars(env, langStr, NULL);
    char err[512] = {0};
    tinyasr_session *s = tinyasr_session_new(
        (tinyasr_models *)(intptr_t)modelHandle,
        lang,
        NULL,
        0,
        0,
        err,
        sizeof(err)
    );
    (*env)->ReleaseStringUTFChars(env, langStr, lang);
    return (jlong)(intptr_t)s;
#else
    (void)env; (void)modelHandle; (void)langStr;
    return 0;
#endif
}

JNIEXPORT jbyteArray JNICALL JNI_FN(sessionPush)(JNIEnv *env, jclass cls, jlong sessionHandle, jfloatArray pcm) {
    (void)cls;
#ifdef HAS_TINYASR
    if (!sessionHandle || !pcm) return NULL;
    jsize n = (*env)->GetArrayLength(env, pcm);
    jfloat *samples = (*env)->GetFloatArrayElements(env, pcm, NULL);
    const char *json = tinyasr_session_push((tinyasr_session *)(intptr_t)sessionHandle, samples, (size_t)n);
    (*env)->ReleaseFloatArrayElements(env, pcm, samples, JNI_ABORT);
    return cstr_to_utf8_bytes(env, json);
#else
    (void)env; (void)sessionHandle; (void)pcm;
    return NULL;
#endif
}

JNIEXPORT jbyteArray JNICALL JNI_FN(sessionFinish)(JNIEnv *env, jclass cls, jlong sessionHandle) {
    (void)cls;
#ifdef HAS_TINYASR
    if (!sessionHandle) return NULL;
    const char *json = tinyasr_session_finish((tinyasr_session *)(intptr_t)sessionHandle);
    jbyteArray out = cstr_to_utf8_bytes(env, json);
    tinyasr_session_free((tinyasr_session *)(intptr_t)sessionHandle);
    return out;
#else
    (void)env; (void)sessionHandle;
    return NULL;
#endif
}
