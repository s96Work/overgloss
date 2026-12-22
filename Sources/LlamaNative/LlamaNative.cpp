#include "LlamaNative.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <string>
#include <unistd.h>
#include <vector>

#include <llama.h>

struct og_llama {
    llama_model *model = nullptr;
    llama_context *context = nullptr;
    const llama_vocab *vocab = nullptr;
    bool on_gpu = false;

    ~og_llama() {
        if (context) llama_free(context);
        if (model) llama_model_free(model);
    }
};

namespace {

// The library's log could hold parts of a prompt, so it goes nowhere.
void no_log(ggml_log_level, const char *, void *) {}

double now_ms() {
    using namespace std::chrono;
    return duration<double, std::milli>(steady_clock::now().time_since_epoch()).count();
}

std::vector<llama_token> tokenize(const llama_vocab *vocab, const std::string &text, bool special) {
    if (text.empty()) return {};
    std::vector<llama_token> out(text.size() + 8);
    int n = llama_tokenize(vocab, text.data(), (int32_t)text.size(), out.data(), (int32_t)out.size(), false, special);
    if (n < 0) {
        out.resize(-n);
        n = llama_tokenize(vocab, text.data(), (int32_t)text.size(), out.data(), (int32_t)out.size(), false, special);
    }
    out.resize(std::max(n, 0));
    return out;
}

bool is_mark(const llama_vocab *vocab, llama_token token) {
    int attributes = llama_vocab_get_attr(vocab, token);
    return attributes & (LLAMA_TOKEN_ATTR_CONTROL | LLAMA_TOKEN_ATTR_USER_DEFINED | LLAMA_TOKEN_ATTR_UNKNOWN);
}

/// Text from the screen. Without `special`, llama.cpp leaves out control tokens, but it still turns
/// other marks of the model, such as "<think>" or "/think", into one token. Those are taken apart here.
std::vector<llama_token> tokenize_plain(const llama_vocab *vocab, const std::string &text) {
    std::vector<llama_token> out;
    for (llama_token token : tokenize(vocab, text, false)) {
        const char *written = llama_vocab_get_text(vocab, token);
        size_t length = written ? strlen(written) : 0;
        if (length > 2 && is_mark(vocab, token) && (written[0] == '<' || written[0] == '/')) {
            for (llama_token piece : tokenize(vocab, std::string(written, 1), false)) out.push_back(piece);
            for (llama_token piece : tokenize_plain(vocab, written + 1)) out.push_back(piece);
        } else {
            out.push_back(token);
        }
    }
    return out;
}

/// The length of the whole characters at the start of `text`.
size_t whole_characters(const std::string &text) {
    size_t at = text.size(), back = 0;
    while (at > 0 && back < 4) {
        unsigned char c = text[at - 1];
        back++;
        if ((c & 0xC0) != 0x80) {  // the first byte of a character
            size_t needed = c < 0x80 ? 1 : c >= 0xF0 ? 4 : c >= 0xE0 ? 3 : 2;
            return back >= needed ? text.size() : at - 1;
        }
        at--;
    }
    return text.size();
}

struct Sampler {
    llama_sampler *chain = llama_sampler_chain_init(llama_sampler_chain_default_params());
    ~Sampler() { llama_sampler_free(chain); }
    void add(llama_sampler *part) { llama_sampler_chain_add(chain, part); }
};

struct Batch {
    llama_batch_ext *batch;
    llama_pos position = 0;
    explicit Batch(llama_context *context) : batch(llama_batch_ext_init(context)) {}
    ~Batch() { llama_batch_ext_free(batch); }
    void clear() { llama_batch_ext_clear(batch); }
    void add(llama_token token, bool wants_answer) {
        int32_t index = llama_batch_ext_add_token(batch, 0, token);
        llama_batch_ext_set_pos(batch, index, &position);
        llama_batch_ext_set_output_logits(batch, index, wants_answer);
        position++;
    }
};

bool has_usable_gpu() {
    for (size_t i = 0; i < ggml_backend_dev_count(); i++) {
        ggml_backend_dev_t device = ggml_backend_dev_get(i);
        auto kind = ggml_backend_dev_type(device);
        if (kind != GGML_BACKEND_DEVICE_TYPE_GPU && kind != GGML_BACKEND_DEVICE_TYPE_IGPU) continue;
        if (!strstr(ggml_backend_dev_description(device), "Paravirtual")) return true;
    }
    return false;
}

constexpr int32_t kStep = 512;

}  // namespace

og_llama *og_llama_open(int fd, og_open_options options) {
    static const bool started = [] {
        llama_log_set(no_log, nullptr);
        llama_backend_init();
        return true;
    }();
    (void)started;

    int copy = dup(fd);
    FILE *file = copy >= 0 ? fdopen(copy, "rb") : nullptr;
    if (!file) {
        if (copy >= 0) close(copy);
        return nullptr;
    }
    rewind(file);
    auto *self = new og_llama;
    self->on_gpu = options.use_gpu && has_usable_gpu();
    llama_model_params params = llama_model_default_params();
    params.n_gpu_layers = self->on_gpu ? -1 : 0;
    ggml_backend_dev_t none[] = {nullptr};
    if (!self->on_gpu) params.devices = none;  // otherwise Metal still gets some of the work
    self->model = llama_model_load_from_file_ptr(file, params);
    fclose(file);  // llama.cpp keeps its own mapping
    if (self->model) {
        self->vocab = llama_model_get_vocab(self->model);
        llama_context_params context = llama_context_default_params();
        context.n_ctx = (uint32_t)std::min(options.context_tokens, llama_model_n_ctx_train(self->model));
        context.n_batch = kStep;
        context.n_ubatch = kStep;
        context.n_threads = context.n_threads_batch = std::max(1, options.threads);
        self->context = llama_init_from_model(self->model, context);
    }
    if (!self->context) {
        delete self;
        return nullptr;
    }
    return self;
}

void og_llama_close(og_llama *model) { delete model; }
bool og_llama_is_on_gpu(const og_llama *model) { return model->on_gpu; }
int32_t og_llama_count(og_llama *model, const char *text) { return (int32_t)tokenize_plain(model->vocab, text).size(); }

og_status og_llama_generate(og_llama *self, og_request request, void *user, bool (*stop)(void *),
                            void (*wrote)(void *, const char *, size_t), og_stats *stats) {
    *stats = {};
    double start = now_ms();
    std::vector<llama_token> prompt = tokenize(self->vocab, request.before, true);
    for (llama_token token : tokenize_plain(self->vocab, request.text)) prompt.push_back(token);
    for (llama_token token : tokenize(self->vocab, request.after, true)) prompt.push_back(token);
    stats->prompt_tokens = (int32_t)prompt.size();
    if (prompt.empty()) return OG_FAILED;
    if (prompt.size() + request.max_tokens > llama_n_ctx(self->context)) return OG_TOO_LONG;

    struct Stop { bool (*ask)(void *); void *user; } asking{stop, user};
    llama_set_abort_callback(self->context, [](void *p) { auto *s = (Stop *)p; return s->ask(s->user); }, &asking);
    struct Reset {
        llama_context *context;
        ~Reset() {
            llama_set_abort_callback(context, nullptr, nullptr);
            llama_memory_clear(llama_get_memory(context), true);
        }
    } reset{self->context};

    Sampler sampler;
    if (request.repeat_penalty != 1.0f)
        sampler.add(llama_sampler_init_penalties(llama_vocab_n_tokens(self->vocab), 64, request.repeat_penalty, 0, 0));
    if (request.top_k > 0) sampler.add(llama_sampler_init_top_k(request.top_k));
    if (request.top_p < 1.0f) sampler.add(llama_sampler_init_top_p(request.top_p, 1));
    sampler.add(llama_sampler_init_temp(request.temperature));
    sampler.add(llama_sampler_init_dist(request.seed));

    Batch batch(self->context);
    for (size_t from = 0; from < prompt.size(); from += kStep) {
        if (stop(user)) return OG_STOPPED;
        batch.clear();
        size_t to = std::min(prompt.size(), from + kStep);
        for (size_t i = from; i < to; i++) batch.add(prompt[i], i + 1 == prompt.size());
        if (llama_process(self->context, LLAMA_PROCESS_TYPE_DECODE, batch.batch) != 0) return stop(user) ? OG_STOPPED : OG_FAILED;
    }

    std::string pending;
    double first = 0;
    while (true) {
        if (stop(user)) return OG_STOPPED;
        llama_token token = llama_sampler_sample(sampler.chain, self->context, -1);
        if (first == 0) {
            first = now_ms();
            stats->first_ms = first - start;
        }
        // A translation holds no control tokens, so any of them ends it.
        if (llama_vocab_is_eog(self->vocab, token) || llama_vocab_is_control(self->vocab, token)) {
            stats->ended = true;
            break;
        }
        char piece[256];
        int length = llama_token_to_piece(self->vocab, token, piece, sizeof piece, 0, false);
        if (length > 0) pending.append(piece, length);
        stats->new_tokens++;
        stats->write_ms = now_ms() - first;
        if (size_t whole = whole_characters(pending)) {
            wrote(user, pending.data(), whole);
            pending.erase(0, whole);
        }
        if (stats->new_tokens >= request.max_tokens) break;
        batch.clear();
        batch.add(token, true);
        if (llama_process(self->context, LLAMA_PROCESS_TYPE_DECODE, batch.batch) != 0) return stop(user) ? OG_STOPPED : OG_FAILED;
    }
    return OG_OK;
}
