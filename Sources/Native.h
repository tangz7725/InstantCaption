#pragma once
#ifdef __cplusplus
extern "C" {
#endif
void *mt_open(const char *path, int gpu, int threads);
const char *mt_error(void);
const char *mt_translate(void *model, const char *lang, const char *text);
void mt_close(void *model);
void *vad_open(const char *path);
float vad_score(void *vad, const float *samples);
void vad_close(void *vad);
#ifdef __cplusplus
}
#endif
