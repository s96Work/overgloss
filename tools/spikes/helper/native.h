// C interface to llama.cpp and Tesseract for spike S5. Reports are UTF-8 text
// that the caller frees with free().
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

/// Devices llama.cpp can use, one per line.
char *og_devices(void);

/// Opens a GGUF from a file descriptor. The descriptor stays the caller's.
/// layers: -1 puts every layer on the GPU, 0 none. NULL on failure; `log` then
/// holds llama.cpp's last errors (free it).
void *og_model_open(int fd, int layers, char **log);
void og_model_close(void *model);

/// Runs one user message through the model's own chat template. The message is
/// tokenized with special tokens off, so it can never become a control token.
/// `report` receives timings and the token layout.
char *og_model_run(void *model, const char *message, int max_tokens, char **report);

/// Reads one line of text. `langs` is like "ben+eng"; `models` holds one
/// traineddata file per language, in the same order. `confidence` is 0 to 100.
char *og_read_line(const uint8_t *gray, int width, int height, const char *langs,
                   const void *const *models, const long *sizes, int count, int *confidence);
#ifdef __cplusplus
}
#endif
