// Same-protocol ASR bench over the NeMo-Speech C ABI v1, built once per runtime.
// Options match the orukeet pip worker: word times + punctuation, language NULL, default configs.
// usage: asr_bench MODEL REPS OUT.json clip1.f32 [clip2.f32 ...]   (16 kHz mono float32)
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "nemo_speech/asr.h"

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static void jstr(FILE* f, const char* s) {
    fputc('"', f);
    for (const unsigned char* p = (const unsigned char*)(s ? s : ""); *p; ++p) {
        if (*p == '"' || *p == '\\') { fputc('\\', f); fputc(*p, f); }
        else if (*p < 0x20) fprintf(f, "\\u%04x", *p);
        else fputc(*p, f);
    }
    fputc('"', f);
}
static int cmp(const void* a, const void* b) { double x = *(const double*)a, y = *(const double*)b; return (x > y) - (x < y); }

int main(int argc, char** argv) {
    if (argc < 5) { fprintf(stderr, "usage: asr_bench MODEL REPS OUT.json clips.f32...\n"); return 1; }
    int reps = atoi(argv[2]);
    nemo_speech_asr_backend_config b = { sizeof(b), 0 };
    nemo_speech_asr_model_config m = { sizeof(m), argv[1], NULL };
    nemo_speech_asr_recognizer_config rc; memset(&rc, 0, sizeof(rc));
    rc.size = sizeof(rc); rc.backend = &b; rc.model = &m;
    nemo_speech_asr_recognizer* rec = NULL;
    double t0 = now();
    if (nemo_speech_asr_create(&rc, &rec)) { fprintf(stderr, "create: %s\n", nemo_speech_asr_last_error()); return 3; }
    double load = now() - t0;
    nemo_speech_asr_recognition_options o = nemo_speech_asr_recognition_options_default();
    o.enable_word_time_offsets = true; o.enable_automatic_punctuation = true; o.interim_results = true;
    FILE* out = fopen(argv[3], "w");
    fprintf(out, "{\"version\":"); jstr(out, nemo_speech_asr_version());
    fprintf(out, ",\"load_s\":%.4f,\"reps\":%d,\"clips\":[", load, reps);
    double total_audio = 0, total_med = 0;
    double* ts = calloc(reps > 0 ? reps : 1, sizeof(double));
    for (int c = 4; c < argc; ++c) {
        FILE* fp = fopen(argv[c], "rb"); if (!fp) { perror(argv[c]); return 2; }
        fseek(fp, 0, SEEK_END); long sz = ftell(fp); fseek(fp, 0, SEEK_SET);
        size_t n = sz / sizeof(float); float* x = malloc(sz);
        if (fread(x, sizeof(float), n, fp) != n) return 2;
        fclose(fp);
        nemo_speech_asr_result* r = NULL;
        double tw = now();
        if (nemo_speech_asr_recognize_f32(rec, &o, x, n, 16000, &r)) { fprintf(stderr, "recognize: %s\n", nemo_speech_asr_last_error()); return 4; }
        double first = now() - tw;
        for (int i = 0; i < reps; ++i) {
            nemo_speech_asr_result* r2 = NULL;
            double t = now();
            nemo_speech_asr_recognize_f32(rec, &o, x, n, 16000, &r2);
            ts[i] = now() - t;
            nemo_speech_asr_result_destroy(r2);
        }
        qsort(ts, reps, sizeof(double), cmp);
        double med = reps ? ts[reps / 2] : first, mn = reps ? ts[0] : first;
        total_audio += n / 16000.0; total_med += med;
        if (c > 4) fputc(',', out);
        fprintf(out, "{\"clip\":"); jstr(out, argv[c]);
        fprintf(out, ",\"audio_s\":%.4f,\"first_s\":%.5f,\"median_s\":%.5f,\"min_s\":%.5f,\"text\":", n / 16000.0, first, med, mn);
        jstr(out, nemo_speech_asr_result_transcript(r, 0));
        fprintf(out, ",\"words\":[");
        size_t nw = nemo_speech_asr_result_word_count(r, 0);
        for (size_t i = 0; i < nw; ++i) {
            if (i) fputc(',', out);
            fprintf(out, "["); jstr(out, nemo_speech_asr_result_word_text(r, 0, i));
            fprintf(out, ",%d,%d]", nemo_speech_asr_result_word_start_time(r, 0, i), nemo_speech_asr_result_word_end_time(r, 0, i));
        }
        fprintf(out, "]}");
        nemo_speech_asr_result_destroy(r); free(x);
    }
    fprintf(out, "],\"total_audio_s\":%.3f,\"total_median_s\":%.4f}\n", total_audio, total_med);
    fclose(out);
    fprintf(stderr, "%s load %.2fs audio %.1fs median-sum %.3fs (%.1fx realtime)\n", nemo_speech_asr_version(), load, total_audio, total_med, total_audio / total_med);
    nemo_speech_asr_destroy(rec);
    return 0;
}
