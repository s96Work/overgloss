// The few calls Overgloss needs from llama.cpp, as plain C.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct og_llama og_llama;

typedef struct {
    int32_t context_tokens;
    int32_t threads;
    bool use_gpu;
} og_open_options;

/// Opens a GGUF from a file descriptor, which stays the caller's. NULL when it can't be used.
/// A virtual Mac's GPU is far slower than its processor, so it is left alone.
og_llama *_Nullable og_llama_open(int fd, og_open_options options);
void og_llama_close(og_llama *_Nonnull model);
bool og_llama_is_on_gpu(const og_llama *_Nonnull model);

/// Tokens of plain text.
int32_t og_llama_count(og_llama *_Nonnull model, const char *_Nonnull text);

typedef struct {
    /// Control tokens of the model's format. Only these are read as tokens.
    const char *_Nonnull before;
    const char *_Nonnull after;
    /// Plain text. Nothing in it can become a control token.
    const char *_Nonnull text;
    int32_t max_tokens;
    float temperature, top_p, repeat_penalty;
    int32_t top_k;
    uint32_t seed;
} og_request;

typedef struct {
    int32_t prompt_tokens, new_tokens;
    /// The model ended by itself, not by the limit.
    bool ended;
    double first_ms, write_ms;
} og_stats;

typedef enum { OG_OK = 0, OG_TOO_LONG = 1, OG_STOPPED = 2, OG_FAILED = 3 } og_status;

/// `wrote` gets whole UTF-8 characters. `stop` is asked before every step.
og_status og_llama_generate(og_llama *_Nonnull model, og_request request, void *_Nullable user,
                            bool (*_Nonnull stop)(void *_Nullable user),
                            void (*_Nonnull wrote)(void *_Nullable user, const char *_Nonnull bytes, size_t length),
                            og_stats *_Nonnull stats);

#ifdef __cplusplus
}
#endif
