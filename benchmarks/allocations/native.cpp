// Ubuntu x86-64 only. GNU ld redirects direct references from the linked
// objects. Calls inside shared libraries and other threads are not counted.
#include <algorithm>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <memory>
#include <vector>
#include "tinystan.h"

struct Counter {
    size_t calls, bytes;
    void add(size_t size) {
        ++calls;
        bytes += size;
    }
};
static thread_local Counter plain, resized, scalar, array_new;

extern "C" {
void* __real_malloc(size_t);
void* __real_realloc(void*, size_t);
void* __real__Znwm(size_t);
void* __real__Znam(size_t);
void* __wrap_malloc(size_t n) { plain.add(n); return __real_malloc(n); }
void* __wrap_realloc(void* p, size_t n) { resized.add(n); return __real_realloc(p, n); }
void* __wrap__Znwm(size_t n) { scalar.add(n); return __real__Znwm(n); }
void* __wrap__Znam(size_t n) { array_new.add(n); return __real__Znam(n); }
}

static int fail(TinyStanError* err) {
    if (err) {
        std::fprintf(stderr, "%s\n", tinystan_get_error_message(err));
        tinystan_destroy_error(err);
    }
    return 1;
}

int main(int argc, char** argv) {
    if (argc != 3) return 2;
    const long draws = std::strtol(argv[1], nullptr, 10);
    const long width = std::strtol(argv[2], nullptr, 10);
    if (!(width == 8 && (draws == 4000 || draws == 40000 || draws == 400000))
        && !(draws == 4000 && (width == 128 || width == 1024))) return 2;

    char data[80] = "{\"mu\":2.5}";
    if (width > 8)
        std::snprintf(data, sizeof(data), "{\"mu\":2.5,\"extra\":%ld}", width - 8);
    TinyStanError* err = nullptr;
    // Match the D runner's setup, with output and reference storage
    // owned by this process and valid throughout each synchronous call.
    std::unique_ptr<TinyStanModel, decltype(&tinystan_destroy_model)> model(
        tinystan_create_model(data, 321, nullptr, &err), tinystan_destroy_model);
    if (!model || err) return fail(err);
    const char* names = tinystan_model_param_names(model.get());
    if (!names || !*names || 8 + std::count(names, names + std::strlen(names), ',') != width)
        return 2;
    std::vector<double> out(size_t(draws) * width), reference;
    for (int fit = 1; fit <= 5; ++fit) {
        std::fill(out.begin(), out.end(), std::numeric_limits<double>::infinity());
        plain = resized = scalar = array_new = {};
        int status = tinystan_sample(model.get(), 1, nullptr, 321, 1, 2.0,
            1000, draws, diagonal, nullptr, true, 0.8, 0.05, 0.75, 10.0,
            75, 50, 25, false, 1.0, 0.0, 10, 0, 1, out.data(), out.size(),
            nullptr, nullptr, &err);
        const Counter stats[] = {plain, resized, scalar, array_new};
        if (status || err) return fail(err);
        std::fprintf(stderr, "%ld,%ld,%d", draws, width, fit);
        for (auto counter : stats)
            std::fprintf(stderr, ",%zu,%zu", counter.calls, counter.bytes);
        std::fprintf(stderr, "\n");
        if (fit == 1) reference = out;
        else if (std::memcmp(out.data(), reference.data(), out.size() * sizeof(double))) return 3;
    }
    return std::fwrite(out.data(), sizeof(double), out.size(), stdout) == out.size() ? 0 : 4;
}
