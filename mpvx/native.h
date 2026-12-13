#pragma once
#include "config.h"
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

float mpvx_dot(const float *, const float *, int);
uint64_t mpvx_vint(const uint8_t *, size_t);
int mpvx_edl_len(const void *, size_t, size_t *);
size_t mpvx_cookie(const char *, size_t, const char **);
bool mpvx_playlist_uri(const void *, size_t);
size_t mpvx_extinf_title(const void *, size_t);
bool mpvx_json_valid(const char *);
void *mpvx_re_new(const char *);
bool mpvx_re_match(const void *, const char *);
void mpvx_re_free(void *);
