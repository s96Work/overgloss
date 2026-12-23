#pragma once

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Reads one line at a time. Use it from one thread at a time.
typedef struct og_reader og_reader;

/// `name` is a model such as "ben" and `data` its file. Nothing is opened. The data can be freed afterwards.
/// NULL when the model can't be used.
og_reader *og_reader_open(const char *name, const void *data, int64_t size);
void og_reader_close(og_reader *reader);

/// Dark text on white, one byte a pixel. Returns one line for each word: confidence from 0 to 100, its left
/// and right edge in pixels, and the text, separated by tabs. Free it with og_reader_free.
/// NULL when it can't be read.
/// `raw` skips the search for words and letters, which finds nothing in some perfectly clear lines.
char *og_reader_read(og_reader *reader, const uint8_t *pixels, int32_t width, int32_t height, bool raw);
void og_reader_free(char *text);

#ifdef __cplusplus
}
#endif
