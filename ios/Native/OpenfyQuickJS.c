#include "OpenfyQuickJS.h"
#include "quickjs.h"

#include <stdlib.h>
#include <string.h>
#include <time.h>

typedef struct {
    uint64_t deadline;
    int expired;
} OpenfyDeadline;

static uint64_t openfy_now_ms(void) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return (uint64_t)now.tv_sec * 1000u + (uint64_t)now.tv_nsec / 1000000u;
}

static int openfy_interrupt(JSRuntime *runtime, void *opaque) {
    (void)runtime;
    OpenfyDeadline *deadline = opaque;
    if (openfy_now_ms() >= deadline->deadline) {
        deadline->expired = 1;
        return 1;
    }
    return 0;
}

static char *openfy_copy(JSContext *context, JSValueConst value) {
    size_t length = 0;
    const char *text = JS_ToCStringLen(context, &length, value);
    if (!text) return NULL;
    char *copy = malloc(length + 1);
    if (copy) {
        memcpy(copy, text, length);
        copy[length] = 0;
    }
    JS_FreeCString(context, text);
    return copy;
}

static char *openfy_strdup(const char *text) {
    size_t length = strlen(text);
    char *copy = malloc(length + 1);
    if (copy) memcpy(copy, text, length + 1);
    return copy;
}

char *openfy_qjs_evaluate(const char *source, size_t length, int64_t timeout_ms, int32_t *status) {
    *status = OPENFY_QJS_ERROR;
    JSRuntime *runtime = JS_NewRuntime();
    if (!runtime) return NULL;
    JS_SetMemoryLimit(runtime, 64 * 1024 * 1024);
    JS_SetMaxStackSize(runtime, 1024 * 1024);
    OpenfyDeadline deadline = { openfy_now_ms() + (uint64_t)(timeout_ms > 0 ? timeout_ms : 0), 0 };
    JS_SetInterruptHandler(runtime, openfy_interrupt, &deadline);
    JSContext *context = JS_NewContext(runtime);
    if (!context) {
        JS_FreeRuntime(runtime);
        return NULL;
    }

    char *output = NULL;
    JSValue result = JS_Eval(context, source, length, "<decipher>", JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(result)) {
        JSValue exception = JS_GetException(context);
        *status = deadline.expired ? OPENFY_QJS_TIMEOUT : OPENFY_QJS_ERROR;
        output = deadline.expired ? openfy_strdup("Decipher timed out") : openfy_copy(context, exception);
        JS_FreeValue(context, exception);
    } else if (JS_IsString(result)) {
        output = openfy_copy(context, result);
        *status = output ? OPENFY_QJS_OK : OPENFY_QJS_ERROR;
    } else {
        output = openfy_strdup("Decipher result is not a string");
    }
    JS_FreeValue(context, result);
    JS_FreeContext(context);
    JS_FreeRuntime(runtime);
    if (!output) output = openfy_strdup("Decipher failed");
    return output;
}

void openfy_qjs_free(char *value) {
    free(value);
}
