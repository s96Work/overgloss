#include "native.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <map>
#include <mutex>
#include <string>
#include <unistd.h>
#include <vector>

#include <leptonica/allheaders.h>
#include <llama.h>
#include <tesseract/baseapi.h>

namespace {
std::string errors;
std::mutex lock;

void on_log(ggml_log_level level, const char *text, void *) {
    std::lock_guard<std::mutex> hold(lock);
    if (level >= GGML_LOG_LEVEL_WARN || strstr(text, "offloaded") || strstr(text, "GPU name") || strstr(text, "buffer size"))
        errors += text;
    if (errors.size() > 6000) errors.erase(0, errors.size() - 6000);
}
std::string take_log() {
    std::lock_guard<std::mutex> hold(lock);
    std::string out;
    out.swap(errors);
    return out;
}
double now() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}
char *copy(const std::string &s) { return strdup(s.c_str()); }

std::vector<llama_token> tokenize(const llama_vocab *vocab, const std::string &text, bool special) {
    if (text.empty()) return {};
    std::vector<llama_token> out(text.size() + 8);
    int n = llama_tokenize(vocab, text.data(), (int)text.size(), out.data(), (int)out.size(), false, special);
    out.resize(n < 0 ? 0 : n);
    return out;
}
std::string piece(const llama_vocab *vocab, llama_token t, bool special) {
    char buf[256];
    int n = llama_token_to_piece(vocab, t, buf, sizeof buf, 0, special);
    return n > 0 ? std::string(buf, n) : "";
}
}  // namespace

char *og_devices(void) {
    llama_log_set(on_log, nullptr);
    llama_backend_init();
    std::string out;
    for (size_t i = 0; i < ggml_backend_dev_count(); i++) {
        ggml_backend_dev_t d = ggml_backend_dev_get(i);
        size_t free_ = 0, total = 0;
        ggml_backend_dev_memory(d, &free_, &total);
        static const char *kinds[] = {"CPU", "GPU", "iGPU", "accelerator"};
        int kind = ggml_backend_dev_type(d);
        out += std::string(ggml_backend_dev_name(d)) + " | " + ggml_backend_dev_description(d) + " | " +
               (kind < 4 ? kinds[kind] : "other") + " | " + std::to_string(total >> 20) + " MB\n";
    }
    return copy(out + take_log());
}

void *og_model_open(int fd, int layers, char **log) {
    llama_log_set(on_log, nullptr);
    llama_backend_init();
    take_log();
    FILE *file = fdopen(dup(fd), "rb");
    if (!file) { *log = copy("fdopen failed"); return nullptr; }
    rewind(file);
    llama_model_params p = llama_model_default_params();
    p.n_gpu_layers = layers;
    ggml_backend_dev_t none[] = {nullptr};
    if (layers == 0) p.devices = none;  // otherwise Metal still gets the compute buffers
    llama_model *model = llama_model_load_from_file_ptr(file, p);
    fclose(file);  // llama.cpp keeps its own mapping
    *log = copy(take_log());
    return model;
}

void og_model_close(void *model) { llama_model_free((llama_model *)model); }

char *og_model_run(void *m, const char *message, int max_tokens, char **report) {
    llama_model *model = (llama_model *)m;
    const llama_vocab *vocab = llama_model_get_vocab(model);

    // Render the template around a marker, then tokenize the two halves with
    // special tokens on and the message itself with them off.
    const std::string marker = "\x01MESSAGE\x01";
    const char *tmpl = llama_model_chat_template(model, nullptr);
    llama_chat_message chat{"user", marker.c_str()};
    std::vector<char> buf(8192);
    int n = llama_chat_apply_template(tmpl, &chat, 1, true, buf.data(), (int)buf.size());
    std::string around = n > 0 ? std::string(buf.data(), n) : marker;
    size_t at = around.find(marker);
    std::vector<llama_token> prompt = tokenize(vocab, around.substr(0, at), true);
    llama_token bos = llama_vocab_bos(vocab);
    // llama.cpp's built-in templates leave out the start token.
    if (bos != LLAMA_TOKEN_NULL && (prompt.empty() || prompt[0] != bos)) prompt.insert(prompt.begin(), bos);
    for (llama_token t : tokenize(vocab, message, false)) prompt.push_back(t);
    for (llama_token t : tokenize(vocab, around.substr(at + marker.size()), true)) prompt.push_back(t);

    llama_context_params cp = llama_context_default_params();
    cp.n_ctx = (uint32_t)std::max<size_t>(1024, prompt.size() + max_tokens + 8);
    cp.n_batch = cp.n_ctx;
    double t0 = now();
    llama_context *ctx = llama_init_from_model(model, cp);
    if (!ctx) { *report = copy("no context: " + take_log()); return copy(""); }
    double t1 = now();

    // The vendor's settings for Hy-MT3 1.8B and 7B. The fixed seed repeats.
    llama_sampler *s = llama_sampler_chain_init(llama_sampler_chain_default_params());
    llama_sampler_chain_add(s, llama_sampler_init_penalties(llama_vocab_n_tokens(vocab), 64, 1.05f, 0, 0));
    llama_sampler_chain_add(s, llama_sampler_init_top_k(20));
    llama_sampler_chain_add(s, llama_sampler_init_top_p(0.6f, 1));
    llama_sampler_chain_add(s, llama_sampler_init_temp(0.7f));
    llama_sampler_chain_add(s, llama_sampler_init_dist(42));

    std::string out;
    double first = 0;
    int made = 0;
    bool ended = false;
    llama_batch_ext *batch = llama_batch_ext_init(ctx);
    llama_pos pos = 0;
    auto add = [&](llama_token t, bool wants_logits) {
        int32_t i = llama_batch_ext_add_token(batch, 0, t);
        llama_batch_ext_set_pos(batch, i, &pos);
        llama_batch_ext_set_output_logits(batch, i, wants_logits);
        pos++;
    };
    for (size_t i = 0; i < prompt.size(); i++) add(prompt[i], i + 1 == prompt.size());
    int status = 0;
    while (made < max_tokens && (status = llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch)) == 0) {
        llama_token token = llama_sampler_sample(s, ctx, -1);
        if (!first) first = now();
        if (llama_vocab_is_eog(vocab, token)) { ended = true; break; }
        out += piece(vocab, token, false);
        made++;
        llama_batch_ext_clear(batch);
        add(token, true);
    }
    llama_batch_ext_free(batch);
    double t2 = now();
    char line[512];
    snprintf(line, sizeof line, "decode status %d, %zu prompt tokens, %d new, %s; context %.0f ms, first token %.0f ms, then %.1f tokens/s; template %s",
             status, prompt.size(), made, ended ? "ended by itself" : "cut off", (t1 - t0) * 1e3, (first - t1) * 1e3,
             made > 1 ? (made - 1) / (t2 - first) : 0.0, n > 0 ? "applied" : "not known");
    std::string r = line;
    r += "; starts with";
    for (size_t i = 0; i < std::min<size_t>(3, prompt.size()); i++) r += " [" + piece(vocab, prompt[i], true) + "]";
    r += ", ends with [" + piece(vocab, prompt.back(), true) + "]";
    *report = copy(r + "\n" + take_log());
    llama_sampler_free(s);
    llama_free(ctx);
    return copy(out);
}

namespace {
// Tesseract asks for "<datapath>/<lang>.traineddata" through a plain function
// pointer, so the models for the current call sit in a thread-local table.
thread_local std::map<std::string, std::pair<const char *, long>> table;
bool read_model(const char *name, std::vector<char> *data) {
    std::string key = name;
    key = key.substr(key.find_last_of('/') + 1);
    auto it = table.find(key);
    if (it == table.end()) return false;
    data->assign(it->second.first, it->second.first + it->second.second);
    return true;
}
}  // namespace

char *og_read_line(const uint8_t *gray, int width, int height, const char *langs,
                   const void *const *models, const long *sizes, int count, int *confidence) {
    table.clear();
    std::string rest = langs;
    for (int i = 0; i < count; i++) {
        size_t plus = rest.find('+');
        table[rest.substr(0, plus) + ".traineddata"] = {(const char *)models[i], sizes[i]};
        rest = plus == std::string::npos ? "" : rest.substr(plus + 1);
    }
    setMsgSeverity(L_SEVERITY_NONE);  // Leptonica complains about fonts we don't use
    tesseract::TessBaseAPI api;
    *confidence = -1;
    if (api.Init("/", 0, langs, tesseract::OEM_LSTM_ONLY, nullptr, 0, nullptr, nullptr, false, read_model)) return copy("");
    api.SetVariable("debug_file", "/dev/null");
    std::string best;
    for (auto mode : {tesseract::PSM_SINGLE_LINE, tesseract::PSM_RAW_LINE}) {  // psm 7, then 13 if blank
        api.SetPageSegMode(mode);
        api.SetImage(gray, width, height, 1, width);
        api.SetSourceResolution(144);
        char *text = api.GetUTF8Text();
        std::string t = text ? text : "";
        delete[] text;
        while (!t.empty() && isspace((unsigned char)t.back())) t.pop_back();
        *confidence = api.MeanTextConf();
        if (!t.empty()) { best = t; break; }
    }
    return copy(best);
}
