#include "TesseractNative.h"

#include <algorithm>
#include <cstring>
#include <memory>
#include <mutex>
#include <shared_mutex>
#include <string>
#include <vector>

#include <leptonica/allheaders.h>
#include <tesseract/baseapi.h>
#include <tesseract/resultiterator.h>

struct og_reader {
    tesseract::TessBaseAPI api;
};

namespace {
// Tesseract asks for "<folder>/<name>.traineddata" through a plain function pointer, so the model of the
// current call sits in variables of this thread. Bengali's large model also asks for English, which it
// doesn't get: English words are read on their own.
thread_local std::string wanted;
thread_local const char *model = nullptr;
thread_local int64_t model_size = 0;

// Opening a model sets variables all readers share, such as the file for messages. So nobody reads meanwhile.
std::shared_mutex settings;

bool read_model(const char *path, std::vector<char> *out) {
    std::string name = path;
    if (name.substr(name.find_last_of('/') + 1) != wanted) return false;
    out->assign(model, model + model_size);
    return true;
}
}  // namespace

og_reader *og_reader_open(const char *name, const void *data, int64_t size) try {
    if (!data || size <= 0) return nullptr;
    std::unique_lock<std::shared_mutex> alone(settings);
    setMsgSeverity(L_SEVERITY_NONE);
    wanted = std::string(name) + ".traineddata";
    model = static_cast<const char *>(data);
    model_size = size;
    auto reader = std::make_unique<og_reader>();
    // Its messages can hold what it read, so they go nowhere, from the first one on.
    std::vector<std::string> variables = {"debug_file", "tessedit_do_invert"};
    std::vector<std::string> values = {"/dev/null", "0"};  // We always give it dark text on white.
    int status = reader->api.Init(
        "/", 0, name, tesseract::OEM_LSTM_ONLY, nullptr, 0, &variables, &values, false, read_model);
    model = nullptr;
    return status == 0 ? reader.release() : nullptr;
} catch (...) {
    // Such as too little memory. Swift can't take a C++ error, the process would end.
    model = nullptr;
    return nullptr;
}

void og_reader_close(og_reader *reader) {
    std::shared_lock<std::shared_mutex> with_others(settings);
    delete reader;
}

char *og_reader_read(og_reader *reader, const uint8_t *pixels, int32_t width, int32_t height, bool raw) try {
    std::shared_lock<std::shared_mutex> with_others(settings);
    std::string words;
    reader->api.SetPageSegMode(raw ? tesseract::PSM_RAW_LINE : tesseract::PSM_SINGLE_LINE);
    reader->api.SetImage(pixels, width, height, 1, width);
    reader->api.SetSourceResolution(144);
    std::unique_ptr<tesseract::ResultIterator> word(
        reader->api.Recognize(nullptr) == 0 ? reader->api.GetIterator() : nullptr);
    if (word) {
        do {
            std::unique_ptr<char[]> found(word->GetUTF8Text(tesseract::RIL_WORD));
            std::string text = found ? found.get() : "";
            text.erase(std::remove_if(text.begin(), text.end(), [](unsigned char c) { return c <= ' '; }), text.end());
            int left = 0, top = 0, right = 0, bottom = 0;
            if (text.empty() || !word->BoundingBox(tesseract::RIL_WORD, &left, &top, &right, &bottom)) continue;
            words += std::to_string(static_cast<int>(word->Confidence(tesseract::RIL_WORD))) + "\t" + std::to_string(left) +
                     "\t" + std::to_string(right) + "\t" + text + "\n";
        } while (word->Next(tesseract::RIL_WORD));
    }
    word.reset();
    reader->api.Clear();
    return strdup(words.c_str());
} catch (...) {
    return nullptr;
}

void og_reader_free(char *text) { free(text); }
