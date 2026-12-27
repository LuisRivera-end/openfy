#ifndef OPENFY_QUICKJS_H
#define OPENFY_QUICKJS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Result of `openfy_qjs_evaluate`.
typedef enum {
    OPENFY_QJS_OK = 0,
    OPENFY_QJS_ERROR = 1,
    OPENFY_QJS_TIMEOUT = 2,
} OpenfyQJSStatus;

/// Evaluates `source` in a brand-new QuickJS runtime with no host functions, network or files.
/// The script must evaluate to a string. An interrupt handler stops it after `timeout_ms`.
/// Returns a malloc'd UTF-8 string (the result, or the error message) that the caller frees with
/// `openfy_qjs_free`; NULL only when the runtime could not be created.
/// Run it on a thread with at least 4 MB of stack: the runtime's stack limit is 1 MB.
char *openfy_qjs_evaluate(const char *source, size_t length, int64_t timeout_ms, int32_t *status);

void openfy_qjs_free(char *value);

#ifdef __cplusplus
}
#endif

#endif
