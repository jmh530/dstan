import dstan;
import std.exception : enforce;
import std.string : indexOf;
import dstan.internal.tinystan;

private bool observed;
private extern(C) void callback(const(char)* message, size_t length, bool isError) nothrow
{
    observed = length == 2 && message[0 .. 2] == "ok" && isError;
}

private void withSymbol(T)(string path, string symbol, scope void delegate(T) use)
{
    version (Windows)
    {
        import core.sys.windows.windows;
        import std.string : toStringz;
        import std.utf : toUTF16z;
        auto lib = LoadLibraryW(path.toUTF16z);
        enforce(lib);
        scope(exit) FreeLibrary(lib);
        auto address = GetProcAddress(lib, symbol.toStringz);
    }
    else
    {
        import core.sys.posix.dlfcn;
        import std.string : toStringz;
        auto lib = dlopen(path.toStringz, RTLD_NOW | RTLD_LOCAL);
        enforce(lib);
        scope(exit) dlclose(lib);
        auto address = dlsym(lib, symbol.toStringz);
    }
    enforce(address);
    use(cast(T) address);
}

private struct InferenceProbe
{
    import core.sync.semaphore : Semaphore;
    Semaphore sampleEntered, contenderStarting, contenderEntered;
    bool overlapped;
}

private extern(C) int inferenceEntry(void* context, bool contender) nothrow
{
    import core.time : msecs, seconds;
    auto probe = cast(InferenceProbe*) context;
    try
    {
        if (contender) probe.contenderEntered.notify();
        else
        {
            probe.sampleEntered.notify();
            if (!probe.contenderStarting.wait(10.seconds)) return 1;
            // Keep the native sampler active while the other thread attempts inference.
            probe.overlapped = probe.contenderEntered.wait(500.msecs);
        }
        return 0;
    }
    catch (Throwable) { return 1; } // Never unwind through the C fixture.
}

private void checkInferenceLock(string path, string operation, scope void delegate() compete)
{
    import core.sync.semaphore : Semaphore;
    import core.thread : Thread;
    import core.time : msecs, seconds;

    alias Hook = typeof(&inferenceEntry);
    alias SetHook = extern(C) void function(Hook, void*);
    withSymbol!SetHook(path, "dstan_set_inference_probe", (setHook) {
        InferenceProbe probe = {new Semaphore, new Semaphore, new Semaphore};
        setHook(&inferenceEntry, &probe);
        scope(exit) setHook(null, null);
        auto sampler = new Thread({
            auto model = Model(path);
            SampleOptions options;
            options.draws = 1;
            model.sample(options);
        });
        {
            sampler.start();
            scope(exit) sampler.join();
            enforce(probe.sampleEntered.wait(10.seconds), "Sampler did not enter the ABI fixture");
            probe.contenderStarting.notify();
            compete();
        }
        enforce(!probe.overlapped, operation ~ " entered the ABI fixture while sampling was active");
        enforce(probe.contenderEntered.wait(0.msecs), operation ~ " did not enter the ABI fixture");
    });
}

private void checkPathfinder(ref Model model)
{
    import std.exception : assertThrown, collectExceptionMsg;
    import std.math : isNaN;
    auto defaults = model.pathfinder();
    enforce(defaults.shape == [1, 1000, 6] && defaults.savedWarmup == 0);
    enforce(defaults.names == ["lp_approx__", "lp__", "path__", "adapt", "delta", "metric"]);
    enforce(defaults[0, 24, 1] == 24 && isNaN(defaults[0, 25, 1]));
    enforce(defaults.values[$-6] == 1 && isNaN(defaults.values[$-5]));
    enforce(defaults.values[$-4 .. $] == [1, 0.001, 5, 0]);
    auto fit = model.pathfinder(2, 42, `{"adapt":1}`);
    enforce(fit.values == [42, 0, 1, 0.001, 5, 1, 42, 1, 1, 0.001, 5, 1]);
    PathfinderOptions options;
    options.draws = 1;
    options.initialStepSize = 0.25;
    enforce(model.pathfinder(options)[0, 0, 3] == 0.25, "Wrong single-path initial step size");
    assertThrown(model.pathfinder(0));
    assertThrown(model.pathfinder(1, 1, "inits.json"));
    assertThrown(model.pathfinder(1, 1, "{}\x1e{}"));
    foreach (init; [`{"partial":true}`, `{"replay":true}`])
        enforce(collectExceptionMsg(model.pathfinder(26, 1, init)) ==
            "Pathfinder returned an unexpected number of draws");
}

private void checkPathfinderSettings(ref Model model)
{
    import std.exception : collectException, collectExceptionMsg;
    PathfinderOptions s;
    s.seed = 1234;
    s.initRadius = 0;
    s.objectiveTolerance = 0.125;
    s.relativeObjectiveTolerance = 0.25;
    s.gradientTolerance = 0.5;
    s.relativeGradientTolerance = 1.5;
    s.parameterTolerance = 2.5;
    s.maxIterations = 31;
    s.elboDraws = 4;
    s.refresh = -1;
    s.threads = -1;
    s.pathId = uint.max;
    s.maxHistorySize = 9;
    s.initialStepSize = 0.25;
    // Below, at and above the threshold for an appended recovery block.
    foreach (draws; [3, 4, 5])
    {
        s.draws = draws;
        s.calculateLp = draws <= s.elboDraws;
        auto fit = model.pathfinder(s);
        enforce(fit.shape == [1, draws, 6]);
        foreach (i; 0 .. draws)
        {
            enforce(fit[0, i, 2] == uint.max);
            enforce(fit[0, i, 3] == 0.25 && fit[0, i, 4] == 9);
        }
    }
    auto unsafeSettings = s;
    unsafeSettings.calculateLp = true;
    enforce(collectExceptionMsg(model.pathfinder(unsafeSettings)) ==
        "Set calculateLp to false when Pathfinder draws exceed elboDraws to detect replayed draws");
    s.pathId = 7;
    foreach (init; [`{"partial":true}`, `{"replay":true}`, `{"bad_id":true}`])
    {
        s.initialValues = [init];
        enforce(collectExceptionMsg(model.pathfinder(s)) == "Pathfinder returned an unexpected number of draws");
    }
    s.initialValues = null;

    // Distinguish D validation from an error returned by the native fixture.
    void requireInvalid(PathfinderOptions invalid)
    {
        auto error = collectException(model.pathfinder(invalid));
        enforce(error && !cast(StanException) error, "Expected invalid Pathfinder settings to be rejected before inference");
    }
    foreach (invalid; [0, -1])
    {
        auto elbo = s, iterations = s, history = s;
        elbo.elboDraws = iterations.maxIterations = history.maxHistorySize = invalid;
        requireInvalid(elbo);
        requireInvalid(iterations);
        requireInvalid(history);
    }
    foreach (invalid; [0, -2])
    {
        auto threads = s;
        threads.threads = invalid;
        requireInvalid(threads);
    }
    foreach (invalid; [0.0, -1.0, double.nan, double.infinity])
    {
        auto obj = s, relObj = s, grad = s, relGrad = s, param = s;
        obj.objectiveTolerance = relObj.relativeObjectiveTolerance = grad.gradientTolerance =
            relGrad.relativeGradientTolerance = param.parameterTolerance = invalid;
        foreach (option; [obj, relObj, grad, relGrad, param]) requireInvalid(option);
        if (invalid != 0)
        {
            auto radius = s;
            radius.initRadius = invalid;
            requireInvalid(radius);
        }
    }
    s.initialValues = ["{}", "{}"];
    requireInvalid(s);
    s.initialValues = null;
    s.pathId = 0;
    requireInvalid(s);
    s.pathId = 1;
    s.paths = 0;
    requireInvalid(s);
    s.paths = 2;
    foreach (threads; [1, 2, -1])
    {
        s.threads = threads;
        enforce(collectExceptionMsg(model.pathfinder(s)) == "Multi-path Pathfinder is disabled for TinyStan 0.3.3");
    }
}

private void checkNutsSettings(ref Model model)
{
    import std.exception : assertThrown;
    SampleOptions s;
    s.initialValues = [`{"settings":true}`];
    s.draws = 2;
    enforce(model.sample(s).values[0 .. 8] == [1, 0.05, 0.75, 10, 75, 50, 25, 0]);
    s.firstChainId = uint.max;
    s.adaptGamma = 0.11;
    s.adaptKappa = 1.25;
    s.adaptT0 = 3.5;
    s.initBuffer = 0;
    s.termBuffer = 9;
    s.window = 7;
    s.refresh = 42;
    enforce(model.sample(s).values[0 .. 8] == [double(uint.max), 0.11, 1.25, 3.5, 0, 9, 7, 42]);
    s.chains = 2;
    assertThrown(model.requiredCount(s));
    s.firstChainId--;
    enforce(model.requiredCount(s) == 40);
    s.firstChainId = 0;
    assertThrown(model.requiredCount(s));
    s.firstChainId = 1;
    s.refresh = -1;
    enforce(model.sample(s)[0, 0, 7] == -1);
    s.refresh = 0;
    foreach (invalid; [0.0, -1.0, double.nan, double.infinity])
    {
        auto gamma = s, kappa = s, t0 = s;
        gamma.adaptGamma = kappa.adaptKappa = t0.adaptT0 = invalid;
        assertThrown(model.requiredCount(gamma));
        assertThrown(model.requiredCount(kappa));
        assertThrown(model.requiredCount(t0));
    }
    s.initBuffer = uint.max;
    assertThrown(model.requiredCount(s));
    s.metric = Metric.unit;
    enforce(model.requiredCount(s) == 40);
    s.metric = Metric.diagonal;
    s.warmup = 19;
    enforce(model.requiredCount(s) == 40);
    s.warmup = 1_000_000_001;
    s.initBuffer = s.termBuffer = 0;
    s.window = 1_000_000_000;
    assertThrown(model.requiredCount(s)); // Native window-growth lookahead wraps.
    s.window = 0;
    enforce(model.requiredCount(s) == 40);
    s.adapt = false;
    s.initBuffer = s.termBuffer = s.window = uint.max;
    s.adaptGamma = s.adaptKappa = s.adaptT0 = double.nan;
    enforce(model.requiredCount(s) == 40);
}

private void checkOptimizerSettings(ref Model model)
{
    import std.exception : assertThrown;
    OptimizeOptions options;
    options.initialValues = `{"stream":true}`;
    enforce(model.optimize(options).values == [1, 2, 0, 1, cast(int) lbfgs]);
    foreach (algorithm; [OptimizationAlgorithm.lbfgs, OptimizationAlgorithm.bfgs, OptimizationAlgorithm.newton])
    {
        options.algorithm = algorithm;
        options.rngId = uint.max;
        options.initRadius = 0;
        options.threads = -1;
        options.refresh = -1;
        enforce(model.optimize(options).values == [double(uint.max), 0, -1, -1, cast(int) algorithm]);
    }
    options.threads = 0;
    assertThrown(model.optimize(options));
    options.threads = -2;
    assertThrown(model.optimize(options));
    options.threads = 2;
    options.refresh = 13;
    options.rngId = 0;
    assertThrown(model.optimize(options));
    options.rngId = 3;
    foreach (invalid; [-1.0, double.nan, double.infinity])
    {
        options.initRadius = invalid;
        assertThrown(model.optimize(options));
    }
    options.initRadius = 0.25;
    enforce(model.optimize(options).values == [3, 0.25, 13, 2, cast(int) newton]);

    options = OptimizeOptions.init;
    options.initialValues = `{"tolerances":true}`;
    enforce(model.optimize(options).values == [1e-12, 1e4, 1e-8, 1e7, 1e-8]);
    options.objectiveTolerance = 1e-5;
    options.relativeObjectiveTolerance = 200;
    options.gradientTolerance = 0.125;
    options.relativeGradientTolerance = 150;
    options.parameterTolerance = 0.25;
    foreach (algorithm; [OptimizationAlgorithm.lbfgs, OptimizationAlgorithm.bfgs])
    {
        options.algorithm = algorithm;
        enforce(model.optimize(options).values == [1e-5, 200, 0.125, 150, 0.25]);
    }
    static foreach (field; ["objectiveTolerance", "relativeObjectiveTolerance", "gradientTolerance",
                            "relativeGradientTolerance", "parameterTolerance"])
    {
        foreach (invalid; [0.0, -1.0, double.nan, double.infinity])
        {
            auto settings = options;
            __traits(getMember, settings, field) = invalid;
            assertThrown(model.optimize(settings));
            settings.algorithm = OptimizationAlgorithm.newton;
            enforce(model.optimize(settings).values.length == 5);
        }
    }
}

private void checkWorkspaceLimits(string path)
{
    import std.exception : collectExceptionMsg;
    // Only the reported dimension changes. The fixture writes one small row.
    auto atLimit = Model(path, `{"hessian":"limit"}`);
    auto aboveLimit = Model(path, `{"hessian":"oversized"}`);
    OptimizeOptions full;
    full.algorithm = OptimizationAlgorithm.bfgs;
    enforce(atLimit.optimize(full).values[1] == bfgs);
    enforce(collectExceptionMsg(aboveLimit.optimize(full)) ==
        "BFGS inverse Hessian exceeds supported dimensions");
    enforce(aboveLimit.optimize().values[1] == lbfgs);

    PathfinderOptions options;
    options.draws = 1;
    options.maxHistorySize = cast(int)(size_t.max / double.sizeof / aboveLimit.numFreeParams);
    enforce(aboveLimit.pathfinder(options)[0, 0, 4] == options.maxHistorySize);
    ++options.maxHistorySize;
    enforce(collectExceptionMsg(aboveLimit.pathfinder(options)) ==
        "Pathfinder history matrices exceed supported dimensions");

    // L-BFGS keeps individual vector pairs. The same history capacity
    // does not require a contiguous Pathfinder history matrix.
    OptimizeOptions limited;
    limited.maxHistorySize = options.maxHistorySize;
    limited.maxIterations = 1;
    enforce(aboveLimit.optimize(limited).values[4] == limited.maxHistorySize);
}

private void checkLaplaceOptions(string path)
{
    import std.exception : assertThrown, collectExceptionMsg;
    auto model = Model(path, `{"hessian":true}`);
    enum json = `{"adapt":1}`;
    // Stan computes the Hessian even when only draws are requested. The
    // fixture reports the parameter count but writes just one five-value row.
    auto atLimit = Model(path, `{"hessian":"limit"}`);
    auto aboveLimit = Model(path, `{"hessian":"oversized"}`);
    enum size_t expectedLimit = size_t.sizeof == 8 ? 1_518_500_249 : 23_170;
    enforce(atLimit.numFreeParams == expectedLimit, "Expected the at-limit Hessian fixture");
    enforce(aboveLimit.numFreeParams == expectedLimit + 1, "Expected the oversized Hessian fixture");
    LaplaceOptions oneDraw;
    oneDraw.draws = 1;
    enforce(atLimit.laplaceSample(json, false, oneDraw).shape == [1, 1, 5]);
    enum oversizedHessian = "Laplace Hessian exceeds supported dimensions";
    enforce(collectExceptionMsg(aboveLimit.laplaceSample(json, false, oneDraw)) == oversizedHessian);
    enforce(collectExceptionMsg(aboveLimit.laplaceSampleWithHessian(json, false, oneDraw)) == oversizedHessian);
    auto defaults = model.laplaceSample(json, false);
    enforce(defaults.shape == [1, 1000, 5] && defaults.values[0 .. 5] == [1, 0, 1, 0, 1]);
    LaplaceOptions options;
    options.draws = 2;
    options.seed = 42;
    options.calculateLp = false;
    options.refresh = -3;
    options.threads = 2;
    auto fit = model.laplaceSampleWithHessian(json, true, options);
    enforce(fit.draws.shape == [1, 2, 5]);
    enforce(fit.draws.values == [42, 1, 0, -3, 2, 42, 1, 0, -3, 2]);
    enforce(fit.hessian == [1, 2, 3, 4]);
    options.threads = -1;
    options.refresh = 13;
    enforce(model.laplaceSample(json, false, options).values[0 .. 5] == [42, 0, 0, 13, -1]);
    foreach (invalid; ["", "mode.json", "[]", "{\0}"])
        assertThrown(model.laplaceSample(invalid, false));
    foreach (threads; [0, -2])
    {
        options.threads = threads;
        assertThrown(model.laplaceSample(json, false, options));
    }
    options.threads = 1;
    options.draws = 0;
    assertThrown(model.laplaceSampleWithHessian(json, true, options));
    model.close();
    assertThrown(model.laplaceSample(json, false));
}

private void checkSampling(string[] paths)
{
    auto model = Model(paths[0]);
    checkNutsSettings(model);
    checkPathfinder(model);
    checkPathfinderSettings(model);
    checkWorkspaceLimits(paths[0]);
    auto noParams = Model(paths[0], `{"free":0}`);
    import std.exception : collectExceptionMsg;
    enforce(collectExceptionMsg(noParams.pathfinder()) == "Unsupported Pathfinder parameter count");
    auto largePath = Model(paths[0], `{"free":2147483647}`);
    PathfinderOptions largeBlock;
    largeBlock.draws = 1;
    largeBlock.elboDraws = int.max;
    enforce(collectExceptionMsg(largePath.pathfinder(largeBlock)) ==
        "Pathfinder approximation draws exceed supported dimensions");
    OptimizeOptions step;
    PathfinderOptions pathStep;
    step.initialValues = `{"step":true}`;
    foreach (invalid; [0.0, -1.0, double.nan, double.infinity, -double.infinity])
    {
        pathStep.initialStepSize = step.initialStepSize = invalid;
        enum message = "Initial line-search step size must be finite and positive";
        enforce(collectExceptionMsg(model.pathfinder(pathStep)) == message);
        foreach (algorithm; [OptimizationAlgorithm.lbfgs, OptimizationAlgorithm.bfgs])
        {
            step.algorithm = algorithm;
            enforce(collectExceptionMsg(model.optimize(step)) == message);
        }
        step.algorithm = OptimizationAlgorithm.newton;
        enforce(model.optimize(step).values[1] == cast(int) OptimizationAlgorithm.newton);
    }
    step.initialStepSize = 0.25;
    foreach (algorithm; [OptimizationAlgorithm.lbfgs, OptimizationAlgorithm.bfgs])
    {
        step.algorithm = algorithm;
        enforce(model.optimize(step).values[4] == 0.25);
    }
    auto mode = model.optimize();
    enforce(mode.names == ["lp__", "converged__", "adapt", "delta", "metric"]);
    enforce(mode.values == [0, cast(int) lbfgs, 1, 2000, 5], "Wrong C ABI optimizer defaults");
    OptimizeOptions history;
    history.maxHistorySize = 9;
    enforce(model.optimize(history).values[4] == 9, "Wrong C ABI L-BFGS history size");
    foreach (invalid; [0, -1])
    {
        history.maxHistorySize = invalid;
        enforce(collectExceptionMsg(model.optimize(history)) == "L-BFGS history size must be positive");
    }
    foreach (algorithm; [OptimizationAlgorithm.bfgs, OptimizationAlgorithm.newton])
    {
        history.algorithm = algorithm;
        enforce(model.optimize(history).values[1] == cast(int) algorithm);
    }
    OptimizeOptions optimization;
    optimization.seed = 123;
    optimization.maxIterations = 17;
    optimization.initialValues = `{"adapt":1}`;
    optimization.jacobian = true;
    auto adjusted = model.optimize(optimization);
    enforce(adjusted.values == [1, cast(int) lbfgs, 123, 17, 1], "Wrong explicit optimizer settings");
    auto selected = optimization;
    foreach (i, algorithm; [OptimizationAlgorithm.newton, OptimizationAlgorithm.bfgs, OptimizationAlgorithm.lbfgs])
    {
        selected.algorithm = algorithm;
        enforce(model.optimize(selected).values[1] == [newton, bfgs, lbfgs][i]);
    }
    selected.algorithm = cast(OptimizationAlgorithm) 99;
    enforce(collectExceptionMsg(model.optimize(selected)) == "Invalid optimization algorithm");
    foreach (data; [`{"free":0}`, `{"free":46342}`])
    {
        auto outside = Model(paths[0], data);
        selected.algorithm = OptimizationAlgorithm.newton;
        enforce(collectExceptionMsg(outside.optimize(selected)) == "Newton requires 1 to 46,341 unconstrained parameters");
        selected.algorithm = OptimizationAlgorithm.bfgs;
        enforce(outside.optimize(selected).values[1] == bfgs);
        enforce(outside.optimize().values[1] == lbfgs);
    }
    auto approx = model.laplaceSample(adjusted, 2, 42);
    enforce(approx.shape == [1, 2, 5] && approx.savedWarmup == 0);
    enforce(approx.names == ["log_p__", "log_q__", "adapt", "delta", "metric"]);
    enforce(approx.values == [42, 1, 123, 17, 1, 42, 1, 123, 17, 1]);
    auto defaultApprox = model.laplaceSample(mode);
    enforce(defaultApprox.shape == [1, 1000, 5] && defaultApprox.values[0 .. 2] == [1, 0]);
    auto small = Model(paths[0], `{"hessian":true}`);
    auto withHessian = small.laplaceSampleWithHessian(small.optimize(optimization), 2, 42);
    small.close();
    enforce(withHessian.draws == approx && withHessian.hessian == [1, 2, 3, 4]);
    version (Windows)
    {
        import core.sys.windows.windows;
        import std.utf : toUTF16z;
        // The model has already bound to its adjacent tbb.dll. Introduce a
        // second DLL with the same basename before the first multi-chain call.
        auto bound = GetModuleHandleW(paths[1].toUTF16z);
        enforce(bound, "Model runtime fixture missing");
        auto other = LoadLibraryW(paths[2].toUTF16z);
        enforce(other && other != bound, "Expected two distinct tbb.dll modules");
    }

    SampleOptions options;
    options.draws = 1;
    options.chains = 2;
    double[1] backing;
    options.initialInverseMetric = backing[0 .. 0];
    auto defaults = model.sample(options);
    checkLaplaceOptions(paths[0]);
    auto incomplete = options;
    incomplete.initialValues = [`{"skip_first":true}`];
    enum incompleteDraws = "Stan did not write all requested draws for every chain";
    foreach (draws; [1, 2])
    {
        incomplete.draws = draws;
        enforce(collectExceptionMsg(model.sample(incomplete)) == incompleteDraws);
        auto reused = new double[model.requiredCount(incomplete) + 1];
        reused[] = 0.0;
        reused[$-1] = 123;
        enforce(collectExceptionMsg(model.sampleInto(reused, incomplete)) == incompleteDraws);
        enforce(reused[$-1] == 123);
    }
    enforce(defaults[0, 0, 9] == diagonal, "Expected diagonal metric by default");
    foreach (i, metric; [Metric.unit, Metric.diagonal, Metric.dense])
    {
        options.metric = metric;
        enforce(model.sample(options)[0, 0, 9] == [unit, diagonal, dense][i], "Wrong C ABI metric");
    }
    import std.exception : assertThrown;
    // A deliberately short input distinguishes a representable dense metric
    // from a byte count overflow without allocating the metric itself.
    auto metricLimit = options;
    metricLimit.metric = Metric.dense;
    metricLimit.initialInverseMetric = [1.0];
    static if (size_t.sizeof == 8)
    {
        enum size_t side = 46_340;
        enforce(model.numFreeParams == side);
        enum int lastChains = size_t.max / double.sizeof / (side * side);
        static assert(lastChains > 0 && lastChains < int.max);
        metricLimit.chains = lastChains;
        enforce(collectExceptionMsg(model.requiredCount(metricLimit)) ==
            "Supply exactly one initial inverse metric per chain");
        ++metricLimit.chains;
    }
    else
        metricLimit.chains = 1; // A single dense block already exceeds 32-bit storage.
    auto message = collectExceptionMsg(model.requiredCount(metricLimit));
    enforce(message == "Inverse metric dimensions exceed supported limits",
        "Unexpected overflow diagnostic: " ~ message);
    static if (size_t.sizeof == 8)
    {
        metricLimit.initialInverseMetric = null;
        enforce(collectExceptionMsg(model.sampleWithAdaptation(metricLimit)) == message,
            "Expected metric output overflow before allocation");
    }
    auto missingState = options;
    missingState.metric = Metric.unit;
    enforce(collectExceptionMsg(model.sampleWithAdaptation(missingState)) ==
        "Stan did not return a valid final step size for every chain",
        "Expected the unwritten second-chain step size to be rejected");
    auto output = new double[model.requiredCount(missingState)];
    double[] steps = [1.0, 1.0];
    enforce(collectExceptionMsg(model.sampleWithAdaptationInto(output, steps, null, missingState)) ==
        "Stan did not return a valid final step size for every chain");
    auto missingMetric = Model(paths[0], `{"hessian":true}`);
    missingState.metric = Metric.diagonal;
    missingState.chains = 1;
    double[] metricBuffer = [1.0, 1.0];
    enforce(collectExceptionMsg(missingMetric.sampleWithAdaptationInto(output, steps, metricBuffer, missingState)) ==
        "Stan did not return a final inverse metric for every chain");
    auto oversized = Model(paths[0], `{"oversized":true}`);
    auto wide = Model(paths[0], `{"free":2147483648}`);
    foreach (metric; [Metric.unit, Metric.diagonal, Metric.dense])
    {
        auto settings = options;
        settings.metric = metric;
        enforce(collectExceptionMsg(wide.requiredCount(settings)) ==
            "NUTS parameter count exceeds TinyStan signed-int limits");
    }
    selected.algorithm = OptimizationAlgorithm.newton;
    enforce(oversized.optimize(selected).values[1] == newton); // Last valid Newton row offset at 46,341.
    assertThrown(oversized.requiredCount(options)); // Dense at 46,341 free parameters.
    options.metric = cast(Metric) 99;
    assertThrown(model.requiredCount(options));
    options.metric = Metric.diagonal;
    enforce(oversized.requiredCount(options) == defaults.values.length);
    oversized.close();
    enforce(defaults[0, 0, 0] == 2, "Wrong C ABI chain count");
    enforce(defaults[0, 0, 2] == 2 && defaults[0, 0, 3] == 0, "Wrong default initialization");
    enforce(defaults[0, 0, 4] == 1.0, "Wrong default C ABI step size");
    enforce(defaults[0, 0, 5] == 0.0, "Wrong default C ABI step-size jitter");
    enforce(defaults[0, 0, 6] == 10, "Wrong default C ABI maximum tree depth");
    enforce(defaults[0, 0, 7] == 1 && defaults[0, 0, 8] == 0.8, "Wrong default C ABI adaptation settings");
    options.adaptDelta = 0.9;
    enforce(model.sample(options)[0, 0, 8] == 0.9, "Wrong explicit C ABI adaptation target");
    options.adapt = false;
    enforce(model.sample(options)[0, 0, 7] == 0, "Expected adaptation disabled at the C ABI");
    foreach (depth; [1, 31])
    {
        options.maxTreeDepth = depth;
        enforce(model.sample(options)[0, 0, 6] == depth, "Wrong explicit C ABI maximum tree depth");
    }
    import std.math : nextDown;
    foreach (jitter; [0.25, nextDown(1.0)])
    {
        options.stepSizeJitter = jitter;
        enforce(model.sample(options)[0, 0, 5] == jitter, "Wrong explicit C ABI step-size jitter");
    }
    options.stepSizeJitter = 0;
    options.stepSize = 0.25;
    options.initialValues = [`{"theta":-2}`];
    options.initRadius = 0;
    auto sharedInit = model.sample(options);
    enforce(sharedInit[0, 0, 4] == 0.25, "Wrong explicit C ABI step size");
    enforce(sharedInit[0, 0, 2] == 0 && sharedInit[0, 0, 3] == 1, "Wrong shared initialization");
    options.initialValues = [`{"theta":-2}`, `{"theta":2}`];
    options.initRadius = 0.75;
    auto separate = model.sample(options);
    enforce(separate[0, 0, 2] == 0.75 && separate[0, 0, 3] == 2, "Wrong per-chain initialization");
    options.initialValues = null;
    options.chains = 1;
    foreach (requested; [1, 2, -1])
    {
        options.threads = requested;
        enforce(model.sample(options)[0, 0, 1] == requested, "Wrong C ABI thread count");
    }
    checkOptimizerSettings(model);
    model.close();
    version (Windows)
    {
        FreeLibrary(other);
        enforce(GetModuleHandleW(paths[1].toUTF16z) == bound, "Model runtime was unloaded");
        enforce(!GetModuleHandleW(paths[2].toUTF16z), "Unrelated runtime was pinned");
    }
}

version (Windows)
private void checkDependencyDirectory(string library, string runtime)
{
    import core.sys.windows.windows : GetModuleHandleW;
    import std.exception : assertThrown;
    import std.file : copy, mkdir, remove, rmdir, tempDir;
    import std.path : buildPath, dirName;
    import std.string : replace;
    import std.utf : toUTF16z;
    import std.uuid : randomUUID;

    auto dir = buildPath(tempDir, "dstan-abi-" ~ randomUUID().toString);
    mkdir(dir);
    scope(exit) rmdir(dir);
    auto isolated = buildPath(dir, "sampling.dll");
    copy(library, isolated);
    scope(exit) remove(isolated);

    assertThrown(Model(isolated));
    auto model = Model(isolated, "{}", 1, [runtime.dirName.replace(`\`, "/")]);
    enforce(GetModuleHandleW(runtime.toUTF16z), "Expected the runtime from the explicit DLL directory");
    model.close();
    assertThrown(Model(isolated));
}

void main(string[] args)
{
    version (Windows)
    {
        import core.sys.windows.windows;
        import std.file : thisExePath;
        import std.process : execute;
        import std.utf : toUTF16z;

        if (args.length == 5 && args[1].indexOf("--runtime-") == 0)
        {
            import std.string : replace;
            // Load the adjacent tbb.dll through the model directory in a fresh process.
            auto model = Model(args[2].replace(`\`, "/"));
            auto bound = GetModuleHandleW(args[3].toUTF16z);
            auto decoy = LoadLibraryW(args[4].toUTF16z);
            enforce(bound && decoy && bound != decoy, "Expected two distinct TBB fixtures");
            switch (args[1])
            {
                case "--runtime-pathfinder":
                    PathfinderOptions paths;
                    paths.threads = 2;
                    paths.draws = 1;
                    model.pathfinder(paths);
                    break;
                case "--runtime-optimize":
                    OptimizeOptions optimizer;
                    optimizer.threads = 2;
                    model.optimize(optimizer);
                    break;
                case "--runtime-laplace":
                    LaplaceOptions laplace;
                    laplace.draws = 1;
                    laplace.threads = 2;
                    model.laplaceSample(model.optimize(), laplace);
                    break;
                default:
                    throw new Exception("Unknown runtime probe: " ~ args[1]);
            }
            model.close();
            enforce(FreeLibrary(decoy));
            enforce(GetModuleHandleW(args[3].toUTF16z) == bound, args[1] ~ " lost the model runtime");
            enforce(!GetModuleHandleW(args[4].toUTF16z), args[1] ~ " pinned the decoy runtime");
            return;
        }
        enum expectedArgs = 6;
    }
    else enum expectedArgs = 4;
    enforce(args.length == expectedArgs, "Pass the fixture library paths from the CI workflow");
    version (Windows)
    {
        // Exercise directory registration before any model can pin tbb.dll in this process.
        checkDependencyDirectory(args[3], args[4]);
        // A previously pinned DLL could mask a missing pin in a later call.
        foreach (command; ["--runtime-pathfinder", "--runtime-optimize", "--runtime-laplace"])
        {
            auto child = execute([thisExePath(), command] ~ args[3 .. $]);
            enforce(child.status == 0, command ~ " failed\n" ~ child.output);
        }
    }
    alias Check = extern(C) bool function(TinyStanMetric, size_t, uint, TINYSTAN_PRINT_CALLBACK);
    withSymbol!Check(args[1], "dstan_check_callback", (check) {
        assert(check(diagonal, size_t.max, uint.max, &callback));
        assert(observed);
    });
    alias SetPatch = extern(C) void function(int);
    withSymbol!SetPatch(args[2], "dstan_set_stan_patch", (setPatch) {
        import std.exception : collectExceptionMsg;
        setPatch(1);
        scope(exit) setPatch(0);
        enforce(collectExceptionMsg(Model(args[2])) == "Expected Stan 2.39.0, got 2.39.1");
    });
    foreach (i, expected; ["Expected TinyStan 0.3.3", "tinystan_separator_char"])
    {
        try
        {
            auto model = Model(args[i + 1]);
            assert(0, "Partial model library was accepted");
        }
        catch (Exception e) { assert(e.msg.indexOf(expected) >= 0, e.msg); }
    }
    checkSampling(args[3 .. $]);
    auto contender = Model(args[3], `{"oversized":true}`); // Distinct native fixture handle.
    auto mode = contender.optimize(); // Prepare the Laplace input before installing the hook.
    checkInferenceLock(args[3], "Optimizer", { contender.optimize(); });
    checkInferenceLock(args[3], "Pathfinder", { contender.pathfinder(1); });
    checkInferenceLock(args[3], "Laplace", { contender.laplaceSample(mode, 1); });
}
