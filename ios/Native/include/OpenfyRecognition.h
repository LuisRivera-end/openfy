#pragma once
#include <stdint.h>
#include <stddef.h>

char * _Nullable openfy_signature(const int16_t * _Nonnull samples, size_t count);
void openfy_signature_free(char * _Nullable uri);
