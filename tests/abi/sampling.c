/* Model fixture for checking the arguments DStan passes through the C ABI. */
#define TINYSTAN_EXPORT
#include "tinystan.h"
#include <math.h>
#include <string.h>

#ifdef _WIN32
__declspec(dllimport) int dstan_runtime_marker(void);
#endif

/* Deliberately different from 0.3.3's delimiter to check symbol lookup. */
TINYSTAN_PUBLIC char tinystan_separator_char(void) { return '\x1e'; }

struct TinyStanModel { int marker; size_t num_free_params; };

/* Installed before the sampler thread starts and removed after it joins. */
typedef int (*inference_hook)(void *, bool);
static inference_hook on_entry;
static void *probe_context;

TINYSTAN_PUBLIC void dstan_set_inference_probe(inference_hook hook, void *context) {
    on_entry = hook;
    probe_context = context;
}

TINYSTAN_PUBLIC void tinystan_api_version(int *major, int *minor, int *patch) {
    *major = 0; *minor = 3; *patch = 3;
}

TINYSTAN_PUBLIC void tinystan_stan_version(int *major, int *minor, int *patch) {
    *major = 2; *minor = 39; *patch = 0;
}

TINYSTAN_PUBLIC TinyStanModel *tinystan_create_model(
    const char *data, unsigned int seed, TINYSTAN_PRINT_CALLBACK callback,
    TinyStanError **err) {
    static TinyStanModel normal = {0, 46340}, oversized = {0, 46341};
    TinyStanModel *model = strcmp(data, "{\"oversized\":true}") == 0 ? &oversized : &normal;
    static TinyStanModel small = {0, 2};
    if (strcmp(data, "{\"hessian\":true}") == 0) model = &small;
    static TinyStanModel empty = {0, 0}, too_large_for_newton = {0, 46342};
    if (strcmp(data, "{\"free\":0}") == 0) model = &empty;
    if (strcmp(data, "{\"free\":46342}") == 0) model = &too_large_for_newton;
    static TinyStanModel too_large_for_nuts = {0, 2147483648u};
    if (strcmp(data, "{\"free\":2147483648}") == 0) model = &too_large_for_nuts;
    static TinyStanModel large_pathfinder = {0, 2147483647};
    if (strcmp(data, "{\"free\":2147483647}") == 0) model = &large_pathfinder;
    /* floor(sqrt(SIZE_MAX / sizeof(double))) for 64- and 32-bit size_t. */
    enum { hessian_limit = sizeof(size_t) == 8 ? 1518500249 : 23170 };
    static TinyStanModel last_hessian = {0, hessian_limit};
    static TinyStanModel first_oversized_hessian = {0, hessian_limit + 1};
    if (strcmp(data, "{\"hessian\":\"limit\"}") == 0) model = &last_hessian;
    if (strcmp(data, "{\"hessian\":\"oversized\"}") == 0) model = &first_oversized_hessian;
#ifdef _WIN32
    model->marker = dstan_runtime_marker();
#endif
    return model;
}

TINYSTAN_PUBLIC void tinystan_destroy_model(TinyStanModel *model) {}
TINYSTAN_PUBLIC const char *tinystan_model_param_names(const TinyStanModel *model) {
    return "adapt,delta,metric";
}
TINYSTAN_PUBLIC size_t tinystan_model_num_free_params(const TinyStanModel *model) {
    return model->num_free_params;
}
TINYSTAN_PUBLIC const char *tinystan_get_error_message(const TinyStanError *err) {
    return "sampling fixture error";
}
TINYSTAN_PUBLIC TinyStanErrorType tinystan_get_error_type(const TinyStanError *err) {
    return generic;
}
TINYSTAN_PUBLIC void tinystan_destroy_error(TinyStanError *err) {}

TINYSTAN_PUBLIC int tinystan_pathfinder(
    const TinyStanModel *model, size_t paths, const char *init, unsigned int seed,
    unsigned int id, double radius, int draws, int history, double alpha, double tol_obj,
    double tol_rel_obj, double tol_grad, double tol_rel_grad, double tol_param,
    int iterations, int elbo, int multi, bool calculate_lp, bool resample, int refresh,
    int threads, double *out, size_t count, TinyStanError **err) {
    if (on_entry && on_entry(probe_context, true)) return 1;
    if (paths != 1 || elbo < 1 || multi != 1000 || resample ||
        count != ((size_t)draws + (draws > elbo ? elbo - 1 : 0)) * 6)
        return 1;
    /* The configured probe uses a distinct seed so it can also exercise the
       partial and replay writers with exactly the same inference settings. */
    if (seed == 1234) {
        if (radius != 0 || tol_obj != 0.125 || tol_rel_obj != 0.25 ||
            tol_grad != 0.5 || tol_rel_grad != 1.5 || tol_param != 2.5 ||
            iterations != 31 || elbo != 4 || calculate_lp != (draws <= elbo) || refresh != -1 || threads != -1)
            return 1;
    } else if (id != 1 || radius != 2.0 || tol_obj != 1e-12 || tol_rel_obj != 1e4 ||
               tol_grad != 1e-8 || tol_rel_grad != 1e7 || tol_param != 1e-8 ||
               iterations != 1000 || elbo != 25 || calculate_lp || refresh != 0 ||
               (threads != 1 && !(draws == 1 && threads == 2))) {
        return 1;
    }
    if (init && !strcmp(init, "{\"partial\":true}") && draws > elbo) draws = elbo;
    if (init && !strcmp(init, "{\"replay\":true}")) draws = (int)(count / 6);
    for (int i = 0; i < draws; ++i) {
        int init_code = init == NULL ? 0 : strcmp(init, "{\"adapt\":1}") == 0 ? 1 : -1;
        double row[] = {seed, i, id, alpha, history, init_code};
        if (!calculate_lp && i >= elbo) row[1] = NAN;
        if (init && !strcmp(init, "{\"bad_id\":true}") && i == draws - 1) row[2] = 0;
        memcpy(out + (size_t)i * 6, row, sizeof(row));
    }
    return 0;
}

TINYSTAN_PUBLIC int tinystan_optimize(
    const TinyStanModel *model, const char *init, unsigned int seed, unsigned int id,
    double init_radius, TinyStanOptimizationAlgorithm algorithm, int iterations,
    bool jacobian, int history, double alpha, double tol_obj, double tol_rel_obj,
    double tol_grad, double tol_rel_grad, double tol_param, int refresh, int threads,
    double *out, size_t count, TinyStanError **err) {
    if (on_entry && on_entry(probe_context, true)) return 1;
    int probe_step = init && strcmp(init, "{\"step\":true}") == 0;
    if (count != 5) return 1;
    if (init && !strcmp(init, "{\"stream\":true}")) {
        double settings[] = {id, init_radius, refresh, threads, algorithm};
        memcpy(out, settings, sizeof(settings));
        return 0;
    }
    if (init && !strcmp(init, "{\"tolerances\":true}")) {
        double tolerances[] = {tol_obj, tol_rel_obj, tol_grad, tol_rel_grad, tol_param};
        memcpy(out, tolerances, sizeof(tolerances));
        return 0;
    }
    if (id != 1 || init_radius != 2.0 ||
        (!probe_step && algorithm != newton && alpha != 0.001) || tol_obj != 1e-12 ||
        tol_rel_obj != 1e4 || tol_grad != 1e-8 || tol_rel_grad != 1e7 ||
        tol_param != 1e-8 || refresh != 0 || (threads != 1 && !(init == NULL && threads == 2)))
        return 1;
    out[0] = jacobian;
    out[1] = algorithm; /* Echo the C enum through the diagnostic slot. */
    out[2] = seed;
    out[3] = iterations;
    /* With random initialization, echo the history size in the last slot. */
    out[4] = init == NULL ? history : strcmp(init, "{\"adapt\":1}") == 0 ? 1 : -1;
    if (probe_step) out[4] = alpha;
    return 0;
}

TINYSTAN_PUBLIC int tinystan_laplace_sample(
    const TinyStanModel *model, const double *mode, const char *json, unsigned int seed,
    int draws, bool jacobian, bool calculate_lp, int refresh, int threads,
    double *out, size_t count, double *hessian, TinyStanError **err) {
    if (on_entry && on_entry(probe_context, true)) return 1;
    if ((mode == NULL) == (json == NULL) || (json && strcmp(json, "{\"adapt\":1}")) ||
        (hessian && model->num_free_params != 2) ||
        count != (size_t)draws * 5) return 1;
    if (hessian) {
        const double entries[] = {1, 2, 3, 4};
        memcpy(hessian, entries, sizeof(entries));
    }
    for (int i = 0; i < draws; ++i) {
        out[5 * i] = seed;
        out[5 * i + 1] = jacobian;
        if (mode) memcpy(out + 5 * i + 2, mode, 3 * sizeof(double));
        else {
            out[5 * i + 2] = calculate_lp;
            out[5 * i + 3] = refresh;
            out[5 * i + 4] = threads;
        }
    }
    return 0;
}

TINYSTAN_PUBLIC int tinystan_sample(
    const TinyStanModel *model, size_t num_chains, const char *inits,
    unsigned int seed, unsigned int chain_id, double init_radius,
    int num_warmup, int num_samples, TinyStanMetric metric_choice,
    const double *init_inv_metric, bool adapt, double delta, double gamma,
    double kappa, double t0, unsigned int init_buffer, unsigned int term_buffer,
    unsigned int window, bool save_warmup, double stepsize,
    double stepsize_jitter, int max_depth, int refresh, int num_threads,
    double *out, size_t out_size, double *stepsize_out, double *inv_metric_out,
    TinyStanError **err) {
    if (on_entry && on_entry(probe_context, false)) return 1;
    if (out_size < 10) return 1;
    /* Even an empty slice with backing storage must select identity. */
    if (init_inv_metric != NULL) return 1;
    /* Simulate a successful first chain and a second that never wrote its state. */
    if (stepsize_out != NULL) stepsize_out[0] = stepsize;
    size_t per_chain = out_size / num_chains;
    bool skip_first = inits && !strcmp(inits, "{\"skip_first\":true}");
    for (size_t chain = skip_first ? 1 : 0; chain < num_chains; ++chain)
        out[(chain + 1) * per_chain - 10 + 5] = 0; /* Final divergent__ for this chain. */
    if (skip_first) return 0; /* No first-chain rows, including the option echoes below. */
    if (inits && !strcmp(inits, "{\"settings\":true}")) {
        double settings[] = {chain_id, gamma, kappa, t0, init_buffer, term_buffer, window, refresh};
        memcpy(out, settings, sizeof(settings));
        return 0;
    }
    out[9] = metric_choice;
    out[7] = adapt;
    out[8] = delta;
    out[6] = max_depth;
    out[5] = stepsize_jitter;
    out[4] = stepsize;
    out[0] = (double)num_chains;
    out[1] = num_threads;
    out[2] = init_radius;
    if (!inits) out[3] = 0;
    else if (!strcmp(inits, "{\"theta\":-2}")) out[3] = 1;
    else if (!strcmp(inits, "{\"theta\":-2}\x1e{\"theta\":2}")) out[3] = 2;
    else return 1;
    return 0;
}
