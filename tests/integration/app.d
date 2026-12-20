import dstan;
import std.exception : collectExceptionMsg, enforce, assertThrown;
import std.string : indexOf;
import std.math : abs, sqrt;
import std.path : absolutePath, buildPath;
import std.stdio : writefln;
import std.process : environment, execute;

private void checkBuildRevisions(string[] dirs)
{
    import std.file : copy, mkdir, rmdirRecurse, tempDir, write;
    import std.string : replace;
    import std.uuid : randomUUID;

    auto dir = buildPath(tempDir, "dstan-revisions-" ~ randomUUID().toString);
    version (Windows) dir = dir.replace("\\", "/");
    mkdir(dir);
    scope(exit) rmdirRecurse(dir);
    auto source = dir ~ "/fit.stan";
    mkdir(dir ~ "/v2");
    auto nextSource = dir ~ "/v2/fit.stan";
    write(source, "parameters { real x; }\nmodel {\n#include outer.stan\n}\n");
    copy(source, nextSource);
    auto firstIncludes = dir ~ "/first";
    auto nextIncludes = dir ~ "/second";
    mkdir(firstIncludes);
    mkdir(nextIncludes);
    write(firstIncludes ~ "/outer.stan", "#include prior.stan\n");
    copy(firstIncludes ~ "/outer.stan", nextIncludes ~ "/outer.stan");
    auto prior = firstIncludes ~ "/prior.stan";
    write(prior, "x ~ normal(-2, 1);\n");
    write(nextIncludes ~ "/prior.stan", "x ~ normal(3, 1);\n");
    // Load a Make setting after the upstream rules without editing the installation.
    auto local = dir ~ "/flags.mk";
    write(local, "STANCFLAGS = --include-paths=" ~ firstIncludes ~ "\n");
    CompileOptions options;
    options.makeArgs = ["-f", "Makefile", "-f", local];
    auto first = Model(compileModel(source, options), "{}", 1, dirs);

    auto nextOptions = options;
    nextOptions.stancArgs = ["--include-paths=" ~ nextIncludes];
    auto second = Model(compileModel(nextSource, nextOptions), "{}", 1, dirs);
    assert(abs(second.optimize()["x"] - 3) < 1e-6);
    assert(abs(first.optimize()["x"] + 2) < 1e-6);
    second.close();
    first.close();

    write(prior, "x ~ ; // changed nested prior\n");
    try
    {
        compileModel(source, options);
        assert(0, "Reused a model built with a different nested include");
    }
    catch (Exception e) { assert(e.msg.indexOf("changed nested prior") >= 0, e.msg); }
}

private string incrementalModel(string source, string settings)
{
    CompileOptions options;
    options.incremental = true;
    options.makeArgs = ["-f", "Makefile", "-f", settings];
    return compileModel(source, options);
}

private void checkIncremental(string[] dirs)
{
    import std.file : mkdir, readText, remove, rmdirRecurse, setTimes, tempDir,
        thisExePath, timeLastModified, write;
    import std.process : spawnProcess, wait;
    import std.string : replace;
    import std.uuid : randomUUID;

    auto dir = buildPath(tempDir, "dstan-inc-" ~ randomUUID().toString);
    version (Windows) dir = dir.replace("\\", "/");
    mkdir(dir);
    scope(exit) rmdirRecurse(dir);
    mkdir(dir ~ "/a");
    mkdir(dir ~ "/b");
    auto source = dir ~ "/fit.stan";
    auto settings = dir ~ "/flags.mk";
    auto prior = dir ~ "/b/prior.stan";
    auto flags = "STANCFLAGS = --include-paths=" ~ dir ~ "/a," ~ dir ~ "/b\n";
    // Exercise a cold prerequisite without requiring a full Stan PCH in
    // every integration run. Leave an enabled TinyStan PCH untouched.
    flags ~= "ifndef PRECOMPILED_MODEL_HEADER\n" ~
        "PRECOMPILED_MODEL_HEADER := " ~ dir ~ "/cold.gch\n" ~
        "$(PRECOMPILED_MODEL_HEADER):\n\t@echo ready > $@\nendif\n";
    write(settings, flags);
    write(source, "parameters { real x; }\nmodel {\n#include outer.stan\n}\n");
    write(dir ~ "/a/outer.stan", "#include prior.stan\n");
    write(prior, "x ~ normal(-2, 1);\n");

    // Two cold callers must agree on a complete, loadable revision.
    auto args = [thisExePath(), "--build-incremental", source, settings];
    auto left = spawnProcess(args ~ (dir ~ "/left"));
    auto right = spawnProcess(args ~ (dir ~ "/right"));
    auto a = wait(left);
    auto b = wait(right);
    enforce(!a && !b, "Concurrent incremental compilation failed");
    auto original = readText(dir ~ "/left");
    enforce(original == readText(dir ~ "/right"));
    auto stamp = original.timeLastModified;
    auto first = Model(original, "{}", 1, dirs);
    enforce(incrementalModel(source, settings) == original && original.timeLastModified == stamp);

    auto old = prior.timeLastModified;
    write(prior, "x ~ normal(4, 1);\n");
    setTimes(prior, old, old);
    auto revised = incrementalModel(source, settings);
    enforce(revised != original);
    auto second = Model(revised, "{}", 1, dirs);
    enforce(abs(second.optimize()["x"] - 4) < 1e-6);
    enforce(abs(first.optimize()["x"] + 2) < 1e-6);

    auto shadow = dir ~ "/a/prior.stan";
    write(shadow, "x ~ ; // invalid shadow\n");
    enforce(collectExceptionMsg(incrementalModel(source, settings)).indexOf("invalid shadow") >= 0);
    remove(shadow);
    enforce(incrementalModel(source, settings) == revised);
    // TinyStan uses override CXXFLAGS, so a plain += here has no effect.
    // The stem of fit_model.so must be fit for both the probe and link.
    foreach (setting; ["override CXXFLAGS += -DDSTAN_TEST_REVISION",
                      "%.o: private override CXXFLAGS += $(if $(filter fit,$(notdir $*)),-DDSTAN_TEST_OBJECT)",
                      "%_model.so: private override LDFLAGS += $(if $(filter fit,$(notdir $*)),-lm)"])
    {
        write(settings, flags ~ setting ~ "\n");
        auto changed = incrementalModel(source, settings);
        enforce(changed != revised, "Changed flags reused a previous build: " ~ setting);
        enforce(incrementalModel(source, settings) == changed, "Cache miss for " ~ setting);
    }
    write(settings, flags);
    enforce(incrementalModel(source, settings) == revised);
    first.close();
    second.close();
}

private void checkNativeInput(string library, string[] dirs)
{
    import std.file : write;
    auto prefix = environment.get("DSTAN_REFERENCE_DRAWS", "");
    if (prefix.length)
    {
        float value = 0.1f;
        double[] values = [-0.0, 1.0 + double.epsilon, double.max, -double.max,
            double.min_normal, double.min_normal * double.epsilon, cast(double) value];
        write(prefix ~ ".input-floats.json", toStanJson(["x": values]));
        write(prefix ~ ".input-floats.bin", values);
    }

    struct Data { double mu; }
    auto native = Model(library, toStanJson(Data(1.0 + double.epsilon)), 123, dirs);
    auto raw = Model(library, `{"mu":1.0000000000000002}`, 123, dirs);
    SampleOptions options;
    options.seed = 321;
    options.chains = 2;
    options.warmup = 30;
    options.draws = 8;
    options.initialValues = [toStanJson(["theta": -0.125]), toStanJson(["theta": 1.25])];
    auto fit = native.sample(options);
    options.initialValues = [`{"theta":-0.125}`, `{"theta":1.25}`];
    auto reference = raw.sample(options);
    assert(fit.shape == [2, 8, 8] && fit.values == reference.values);
}

private void checkChains(ref Model model, int threads)
{
    import std.file : write;

    SampleOptions options;
    options.seed = 321;
    options.draws = 4000;
    options.chains = 2;
    options.threads = threads;
    auto fit = model.sample(options);
    assert(fit.shape == [2, 4000, 8]);
    assert(fit.names == model.names);
    assert(fit.savedWarmup == 0);
    const stride = options.draws * fit.names.length;
    assert(model.requiredCount(options) == 2 * stride);
    auto storage = new double[2 * stride + 2];
    storage[0] = storage[$-1] = -123;
    auto used = model.sampleInto(storage[1 .. $-1], options);
    assert(used == 2 * stride && storage[1 .. $-1] == fit.values);
    assert(storage[0] == -123 && storage[$-1] == -123);
    assertThrown(model.sampleInto(storage[1 .. $-2], options));
    assert(fit.values[0 .. stride] != fit.values[stride .. $]);
    foreach (chain; 0 .. options.chains)
    {
        double mean = 0;
        foreach (draw; 0 .. options.draws)
        {
            auto theta = fit[chain, draw, 7];
            assert(theta == storage[1 + chain * stride + draw * 8 + 7]);
            mean += theta;
        }
        assert(abs(mean / options.draws - 2.5) < 0.1);
    }
    auto prefix = environment.get("DSTAN_REFERENCE_DRAWS", "");
    auto suffix = threads == 1 ? ".serial" : ".parallel";
    if (prefix.length) write(prefix ~ suffix, fit.values);

    options.saveWarmup = true;
    auto full = model.sample(options);
    assert(full.shape == [2, 5000, 8] && full.savedWarmup == options.warmup);
    auto fullStride = full.shape[1] * full.names.length;
    foreach (chain; 0 .. full.shape[0])
    {
        auto start = chain * fullStride + full.savedWarmup * full.names.length;
        assert(full.values[start .. start + stride] == fit.values[chain * stride .. (chain + 1) * stride]);
    }
    assert(model.requiredCount(options) == full.values.length);
    auto guarded = new double[full.values.length + 2];
    guarded[0] = guarded[$-1] = -123;
    assertThrown(model.sampleInto(guarded[1 .. $-2], options));
    assert(model.sampleInto(guarded[1 .. $-1], options) == full.values.length);
    assert(guarded[1 .. $-1] == full.values && guarded[0] == -123 && guarded[$-1] == -123);
    if (prefix.length) write(prefix ~ suffix ~ ".warmup", full.values);

    options.warmup = 100;
    options.draws = 20;
    options.stepSize = 0.25;
    auto smallerStep = model.sample(options);
    assert(smallerStep.shape == [2, 120, 8]);
    if (prefix.length) write(prefix ~ suffix ~ ".step-size", smallerStep.values);
    auto adaptation = options;
    adaptation.adaptDelta = 0.9;
    auto adapted = model.sample(adaptation);
    if (prefix.length) write(prefix ~ suffix ~ ".adapt-delta", adapted.values);
    foreach (invalid; [-0.1, 0.0, 1.0, 1.1, double.nan, double.infinity, -double.infinity])
    {
        adaptation.adaptDelta = invalid;
        assertThrown(model.requiredCount(adaptation));
    }
    adaptation.adapt = false;
    adaptation.adaptDelta = double.nan; // Ignored when adaptation is disabled.
    auto fixed = model.sample(adaptation);
    assert(fixed.shape == smallerStep.shape && fixed.savedWarmup == options.warmup);
    assert(fixed.names[2] == "stepsize__");
    foreach (chain; 0 .. fixed.shape[0])
        foreach (row; 0 .. fixed.shape[1])
            assert(fixed[chain, row, 2] == options.stepSize);
    if (prefix.length) write(prefix ~ suffix ~ ".no-adapt", fixed.values);
    auto depthOptions = options;
    depthOptions.maxTreeDepth = 1;
    auto capped = model.sample(depthOptions);
    assert(capped.shape == smallerStep.shape && capped.names[3] == "treedepth__");
    foreach (chain; 0 .. capped.shape[0])
    {
        bool defaultExceededCap;
        foreach (row; 0 .. capped.shape[1])
        {
            assert(capped[chain, row, 3] <= depthOptions.maxTreeDepth);
            if (smallerStep[chain, row, 3] > depthOptions.maxTreeDepth)
                defaultExceededCap = true;
        }
        assert(defaultExceededCap);
    }
    if (prefix.length) write(prefix ~ suffix ~ ".depth", capped.values);
    foreach (invalid; [0, -1, 32, int.max])
    {
        depthOptions.maxTreeDepth = invalid;
        assertThrown(model.requiredCount(depthOptions));
    }
    options.stepSizeJitter = 0.25;
    auto jittered = model.sample(options);
    assert(jittered.shape == smallerStep.shape && jittered.values != smallerStep.values);
    if (prefix.length) write(prefix ~ suffix ~ ".jitter", jittered.values);
    foreach (invalid; [-0.01, 1.0, 1.01, double.nan, double.infinity, -double.infinity])
    {
        options.stepSizeJitter = invalid;
        assertThrown(model.requiredCount(options));
    }
    options.stepSizeJitter = 0;
    foreach (invalid; [0.0, -1.0, double.nan, double.infinity, -double.infinity])
    {
        options.stepSize = invalid;
        assertThrown(model.requiredCount(options));
    }
    options.stepSize = 1.0;
    options.initialValues = [`{"theta":-2}`, `{"theta":2}`];
    options.initRadius = 0.75;
    auto initialized = model.sample(options);
    assert(initialized.shape == [2, 120, 8]);
    if (prefix.length) write(prefix ~ suffix ~ ".initialized", initialized.values);
    options.initialValues = [`{"theta":-2}`];
    auto sharedInit = model.sample(options);
    options.initialValues = [`{"theta":-2}`, `{"theta":-2}`];
    assert(sharedInit.values == model.sample(options).values);
    // theta is unconstrained, so radius zero should reproduce an explicit zero start.
    options.initRadius = 0;
    options.initialValues = ["{}"];
    auto zero = model.sample(options);
    options.initialValues = [`{"theta":0}`];
    assert(zero.values == model.sample(options).values);
    if (prefix.length) write(prefix ~ suffix ~ ".zero-radius", zero.values);
    options.initialValues = [`{broken}`];
    assertThrown!StanException(model.sample(options));
    options.initialValues = ["{}", "{}", "{}"];
    assertThrown(model.requiredCount(options));
    options.initialValues = null;
    foreach (invalid; [-1.0, double.nan, double.infinity])
    {
        options.initRadius = invalid;
        assertThrown(model.requiredCount(options));
    }
}

private void checkNutsSchedule(ref Model model)
{
    import std.file : write;

    SampleOptions options;
    options.seed = 321;
    options.chains = 2;
    options.firstChainId = 7;
    options.warmup = 180;
    options.draws = 12;
    options.saveWarmup = true;
    options.adaptGamma = 0.08;
    options.adaptKappa = 0.65;
    options.adaptT0 = 6;
    options.initBuffer = 20;
    options.termBuffer = 35;
    options.window = 15;
    options.refresh = 1000;
    auto fit = model.sample(options);
    assert(fit.shape == [2, 192, 8] && fit.savedWarmup == 180);
    auto prefix = environment.get("DSTAN_REFERENCE_DRAWS", "");
    if (prefix.length) write(prefix ~ ".nuts-schedule", fit.values);

    // Each chain uses the same RNG stream when run alone with its own ID.
    auto single = options;
    single.chains = 1;
    single.refresh = 0;
    const stride = fit.shape[1] * fit.shape[2];
    foreach (chain; 0 .. options.chains)
    {
        single.firstChainId = options.firstChainId + chain;
        auto alone = model.sample(single);
        assert(alone.values == fit.values[chain * stride .. (chain + 1) * stride]);
    }
}

private void checkMetrics(ref Model model)
{
    import std.conv : to;
    import std.file : write;

    SampleOptions options;
    options.seed = 321;
    options.chains = 2;
    options.warmup = 200;
    options.draws = 20;
    options.saveWarmup = true;
    auto prefix = environment.get("DSTAN_REFERENCE_DRAWS", "");
    assert(model.numFreeParams == 2);
    foreach (metric; [Metric.unit, Metric.diagonal, Metric.dense])
        foreach (adapt; [false, true])
        {
            options.metric = metric;
            options.adapt = adapt;
            options.initialInverseMetric = null;
            auto fit = model.sample(options);
            assert(fit.shape == [2, 220, model.names.length] && fit.savedWarmup == options.warmup);
            assert(fit.names == model.names);
            foreach (chain; 0 .. fit.shape[0])
                foreach (row; 0 .. fit.shape[1])
                {
                    assert(abs(fit[chain, row, 7] + fit[chain, row, 8] - fit[chain, row, 9]) < 1e-10);
                    // Stan varies the first index fastest for both generated quantities.
                    foreach (i, expected; [11, 21, 12, 22, 13, 23, 101, 201, 102, 202, 103, 203])
                        assert(fit[chain, row, 10 + i] == expected);
                }
            if (prefix.length)
                write(prefix ~ "." ~ metric.to!string ~ (adapt ? ".adapted" : ".fixed"), fit.values);
            if (metric == Metric.unit) continue;
            options.initialInverseMetric = metric == Metric.diagonal
                ? [0.5, 2.0, 1.5, 0.75]
                : [0.5, 0.25, 0.25, 2.0, 1.5, -0.125, -0.125, 0.75];
            auto initialized = model.sample(options);
            assert(initialized.shape == fit.shape && initialized.values != fit.values);
            if (prefix.length)
                write(prefix ~ "." ~ metric.to!string ~ (adapt ? ".adapted" : ".fixed") ~ ".initial", initialized.values);
        }

    options.metric = Metric.unit;
    assertThrown(model.requiredCount(options));
    options.metric = Metric.diagonal;
    foreach (wrongLength; [2, 3, 5])
    {
        options.initialInverseMetric = new double[wrongLength];
        assertThrown(model.requiredCount(options));
    }
    options.initialInverseMetric = [1.0, 1.0, 1.0, -0.5];
    assertThrown!StanException(model.sample(options));
    options.metric = Metric.dense;
    options.initialInverseMetric = [1.0, 0, 0, 1, 1, 2, 2, 1];
    assertThrown!StanException(model.sample(options));
    options.initialInverseMetric = [1.0, 0, 0, 1, 1, 0.5, 0, 1];
    assertThrown!StanException(model.sample(options));
    options.initialInverseMetric = [1.0, 0, 0, 1, double.infinity, 0, 0, 1];
    assertThrown(model.sample(options));
    auto storage = new double[model.requiredCount(options)];
    storage[$-8 .. $] = [1.0, 0, 0, 1, 1, 0, 0, 1];
    options.initialInverseMetric = storage[$-8 .. $];
    assertThrown(model.sampleInto(storage, options));
}

private void checkAdaptationInto(ref Model model, SampleOptions options, ref AdaptationResult fit)
{
    import std.exception : collectExceptionMsg;
    const count = model.requiredCount(options);
    auto draws = new double[count + 1];
    auto steps = new double[options.chains + 1];
    auto metric = new double[fit.inverseMetric.length + 1];
    draws[] = 0.0;
    steps[] = 1.0;
    draws[$-1] = steps[$-1] = metric[$-1] = -123;
    assert(model.sampleWithAdaptationInto(draws, steps, metric, options) == count);
    assert(draws[0 .. $-1] == fit.draws.values && draws[$-1] == -123);
    assert(steps[0 .. $-1] == fit.stepSizes && steps[$-1] == -123);
    assert(metric[0 .. $-1] == fit.inverseMetric && metric[$-1] == -123);

    if (options.metric != Metric.dense) return;
    assertThrown(model.sampleWithAdaptationInto(draws[0 .. count - 1], steps, metric, options));
    assertThrown(model.sampleWithAdaptationInto(draws, steps[0 .. $-2], metric, options));
    assertThrown(model.sampleWithAdaptationInto(draws, steps, metric[0 .. $-2], options));
    assertThrown(model.sampleWithAdaptationInto(draws, draws[1 .. $], metric, options));
    assertThrown(model.sampleWithAdaptationInto(draws, steps, draws[1 .. $], options));
    assertThrown(model.sampleWithAdaptationInto(draws, metric[1 .. $], metric, options));
    options.initialInverseMetric = metric[0 .. $-1];
    assertThrown(model.sampleWithAdaptationInto(draws, steps, metric, options));
    assertThrown(model.sampleWithAdaptationInto(draws, metric, new double[metric.length], options));
    options.initialInverseMetric = null;
    // Supply a slice with valid byte extent but a deliberately unaligned start.
    auto bytes = new double[metric.length + 1];
    auto unaligned = cast(double[]) (cast(ubyte[]) bytes)[1 .. 1 + metric.length * double.sizeof];
    assert(collectExceptionMsg(model.sampleWithAdaptationInto(draws, unaligned, metric, options)) ==
        "Misaligned output buffer");
    assert(collectExceptionMsg(model.sampleWithAdaptationInto(draws, steps, unaligned, options)) ==
        "Misaligned output buffer");
    options.adapt = false;
    assertThrown(model.sampleWithAdaptationInto(draws, steps, metric, options));
}

private void checkAdaptationResults(ref Model model)
{
    import std.conv : to;
    import std.file : write;
    SampleOptions options;
    options.seed = 321;
    options.chains = 2;
    options.warmup = 200;
    options.draws = 20;
    auto prefix = environment.get("DSTAN_REFERENCE_DRAWS", "");
    foreach (metric; [Metric.unit, Metric.diagonal, Metric.dense])
    {
        options.metric = metric;
        auto fit = model.sampleWithAdaptation(options);
        checkAdaptationInto(model, options, fit);
        assert(fit.draws.savedWarmup == 0 && fit.draws.shape == [2, 20, model.names.length]);
        assert(fit.draws.values == model.sample(options).values);
        assert(fit.stepSizes.length == options.chains);
        foreach (chain, step; fit.stepSizes)
            foreach (row; 0 .. options.draws)
                assert(step == fit.draws[chain, row, 2]); // stepsize__, zero jitter
        const expected = metric == Metric.unit ? 0 : metric == Metric.diagonal ? 4 : 8;
        assert(fit.inverseMetric.length == expected);
        auto reuse = options;
        reuse.adapt = false;
        reuse.initialInverseMetric = fit.inverseMetric;
        auto fixed = model.sample(reuse);
        assert(fixed.shape == fit.draws.shape);
        if (prefix.length)
        {
            auto base = prefix ~ "." ~ metric.to!string;
            write(base ~ ".step-sizes", fit.stepSizes);
            if (expected) write(base ~ ".inverse-metric", fit.inverseMetric);
            write(base ~ ".reused", fixed.values);
        }
    }
    options.adapt = false;
    assertThrown(model.sampleWithAdaptation(options));
}

private void checkOptimization(ref Model normal, ref Model structured)
{
    import std.file : write;
    OptimizeOptions options;
    options.seed = 321;
    options.initialValues = `{"theta":-2}`;
    auto fit = normal.optimize(options);
    assert(fit.names == ["lp__", "converged__", "theta"]);
    assert(fit.values.length == 3 && abs(fit.values[2] - 2.5) < 1e-6);
    assert(fit["theta"] == fit.values[2]);
    auto prefix = environment.get("DSTAN_REFERENCE_DRAWS", "");
    if (prefix.length) write(prefix ~ ".opt-normal", fit.values);
    auto approx = normal.laplaceSample(fit, 4000, 987);
    assert(approx.names == ["log_p__", "log_q__", "theta"]);
    assert(approx.shape == [1, 4000, 3] && approx.savedWarmup == 0);
    double sum = 0, squares = 0;
    foreach (i; 0 .. approx.shape[1])
    {
        auto theta = approx[0, i, 2];
        sum += theta;
        squares += theta * theta;
    }
    auto mean = sum / approx.shape[1];
    assert(abs(mean - 2.5) < 0.1 && abs(sqrt(squares / approx.shape[1] - mean * mean) - 1) < 0.1);
    if (prefix.length) write(prefix ~ ".laplace-normal", approx.values);
    assertThrown(normal.laplaceSample(fit, 0));
    assertThrown(structured.laplaceSample(fit));
    auto invalid = fit;
    invalid.names = ["lp__", "converged__", "other"];
    assertThrown(normal.laplaceSample(invalid));

    options.maxIterations = 1;
    auto limited = normal.optimize(options);
    assert(limited.values[1] == 40 && limited.termination == OptimizationTermination.iterationLimit);
    options.initialStepSize = 0.25;
    auto changedStep = normal.optimize(options);
    assert(changedStep.values[1] == 40 && abs(changedStep.values[2] - limited.values[2]) > 0.1);
    if (prefix.length) write(prefix ~ ".opt-initial-step", changedStep.values);
    options.maxIterations = 0;
    assertThrown(normal.optimize(options));
    options.maxIterations = 2000;
    options.initialValues = "init.json";
    assertThrown(normal.optimize(options));
    options.initialValues = "{broken}";
    assertThrown!StanException(normal.optimize(options));

    auto generated = structured.optimize();
    assert(generated.names[0 .. 2] == ["lp__", "converged__"]);
    assert(generated.names[2 .. $] == structured.names[7 .. $]);
    assert(generated.values.length == generated.names.length);
    assert(abs(generated.values[2]) < 1e-6 && abs(generated.values[3]) < 1e-6);
    assert(generated.values[4] == generated.values[2] + generated.values[3]);
    assert(generated.values[5 .. $] == [11, 21, 12, 22, 13, 23, 101, 201, 102, 202, 103, 203]);
    if (prefix.length) write(prefix ~ ".opt-structured", generated.values);
    auto wide = structured.laplaceSample(generated, 20, 987);
    assert(wide.names[2 .. $] == generated.names[2 .. $]);
    foreach (i; 0 .. wide.shape[1])
    {
        assert(wide[0, i, 4] == wide[0, i, 2] + wide[0, i, 3]);
        assert(wide[0, i, 16] == 203);
    }
    if (prefix.length) write(prefix ~ ".laplace-structured", wide.values);

    LaplaceOptions laplace;
    laplace.draws = 20;
    laplace.seed = 987;
    laplace.calculateLp = false;
    foreach (invalidMode; ["{broken}", "{}"])
        assertThrown!StanException(structured.laplaceSampleWithHessian(invalidMode, false, laplace));
    auto fromJson = structured.laplaceSampleWithHessian(toStanJson(["x": [0, 0]]), false, laplace);
    auto fromRow = structured.laplaceSample(generated, laplace);
    assert(fromJson.draws.names == wide.names && fromJson.draws.shape == wide.shape);
    foreach (i; 0 .. laplace.draws)
    {
        import std.math : isNaN;
        assert(isNaN(fromJson.draws[0, i, 0]) && isNaN(fromRow[0, i, 0]));
        foreach (col; 1 .. wide.shape[2])
        {
            assert(fromRow[0, i, col] == wide[0, i, col]);
            assert(abs(fromJson.draws[0, i, col] - wide[0, i, col]) < 1e-6);
        }
    }
    foreach (i, expected; [-1, 0, 0, -1])
        assert(abs(fromJson.hessian[i] - expected) < 1e-6);
    if (prefix.length) write(prefix ~ ".laplace-json-structured", fromJson.draws.values);
    generated.values = generated.values[0 .. 4]; // Diagnostics and x only.
    assertThrown(structured.laplaceSample(generated));
}

private void checkPathfinder(ref Model model, ref Model correlated)
{
    import std.file : write;
    import std.math : isFinite, isNaN;
    auto fit = model.pathfinder(100, 321, `{"x":[2,-1]}`);
    assertThrown!StanException(model.pathfinder(1, 321, "{broken}"));
    assert(fit.shape == [1, 100, model.names.length - 4] && fit.savedWarmup == 0);
    assert(fit.names[0 .. 3] == ["lp_approx__", "lp__", "path__"]);
    assert(fit.names[3 .. $] == model.names[7 .. $]);
    foreach (i; 0 .. fit.shape[1])
    {
        assert(isFinite(fit[0, i, 0]) && fit[0, i, 2] == 1);
        assert(i < 25 ? isFinite(fit[0, i, 1]) : isNaN(fit[0, i, 1]));
        assert(fit[0, i, 5] == fit[0, i, 3] + fit[0, i, 4]);
        assert(fit[0, i, fit.shape[2] - 1] == 203);
    }
    auto prefix = environment.get("DSTAN_REFERENCE_DRAWS", "");
    if (prefix.length) write(prefix ~ ".pathfinder", fit.values);

    import std.exception : collectExceptionMsg;
    PathfinderOptions options;
    options.paths = 2;
    options.draws = 40;
    options.seed = 321;
    options.initialValues = [`{"x":[2,-1]}`];
    assert(collectExceptionMsg(correlated.pathfinder(options)) == "Multi-path Pathfinder is disabled for TinyStan 0.3.3");

    options.paths = 1;
    options.maxHistorySize = 1;
    auto shortHistory = correlated.pathfinder(options);
    assert(shortHistory.shape == [1, 40, 5]);
    if (prefix.length) write(prefix ~ ".pathfinder-history-one", shortHistory.values);
    options.initialStepSize = 0.25;
    auto changedStep = correlated.pathfinder(options);
    if (prefix.length) write(prefix ~ ".pathfinder-initial-step", changedStep.values);
}

private void checkPathfinderControls(ref Model model)
{
    import std.conv : to;
    import std.file : write;
    import std.math : isFinite, isNaN;
    auto prefix = environment.get("DSTAN_REFERENCE_DRAWS", "");
    PathfinderOptions options;
    options.pathId = 7;
    options.seed = 321;
    options.initRadius = 0.5;
    options.objectiveTolerance = 1e-10;
    options.relativeObjectiveTolerance = 1e3;
    options.gradientTolerance = 1e-6;
    options.relativeGradientTolerance = 1e5;
    options.parameterTolerance = 1e-7;
    options.maxIterations = 8;
    options.elboDraws = 9;
    foreach (draws; [7, 14])
    {
        options.draws = draws;
        options.calculateLp = draws <= options.elboDraws;
        auto fit = model.pathfinder(options);
        assert(fit.shape == [1, draws, 5]);
        foreach (row; 0 .. fit.shape[1])
        {
            assert(fit[0, row, 2] == options.pathId);
            // Stan retains the target density already computed for each ELBO draw.
            if (row < options.elboDraws) assert(isFinite(fit[0, row, 1]));
            else assert(isNaN(fit[0, row, 1]));
            assert(isFinite(fit[0, row, 0]) && isFinite(fit[0, row, 3]) && isFinite(fit[0, row, 4]));
        }
        if (prefix.length) write(prefix ~ ".pathfinder-controls-" ~ to!string(draws), fit.values);
    }
}

private void checkPathfinderRecovery(string library, string[] dirs)
{
    import std.exception : collectExceptionMsg;
    import std.format : format;
    PathfinderOptions options;
    options.seed = 321;
    options.initialValues = [`{"x":2}`];
    options.elboDraws = 4;
    options.draws = 8;
    auto model = Model(library, `{"trigger":1e10}`, 1, dirs);
    auto ordinary = model.pathfinder(options);
    const trigger = ordinary[0, options.elboDraws, 3];
    foreach (i; 0 .. options.elboDraws)
        assert(abs(ordinary[0, i, 3] - trigger) >= 1e-12);
    // Reject the first additional draw. Stan replays all four ELBO rows and reports success.
    auto failing = Model(library, format(`{"trigger":%.17g}`, trigger), 1, dirs);
    assert(collectExceptionMsg(failing.pathfinder(options)) ==
        "Pathfinder returned an unexpected target density after the ELBO draws");
    options.calculateLp = true;
    assert(collectExceptionMsg(model.pathfinder(options)) ==
        "Set calculateLp to false when Pathfinder draws exceed elboDraws to detect replayed draws");
}

private void checkLaplaceHessian(ref Model model)
{
    OptimizeOptions options;
    options.initialValues = `{"x":[2,-1]}`;
    foreach (algorithm; [OptimizationAlgorithm.lbfgs, OptimizationAlgorithm.bfgs, OptimizationAlgorithm.newton])
    {
        options.algorithm = algorithm;
        auto mode = model.optimize(options);
        assert(mode.names == ["lp__", "converged__", "x.1", "x.2"]);
        if (algorithm == OptimizationAlgorithm.newton)
            assert(mode.termination == OptimizationTermination.objectiveChange);
        // Newton stops on absolute objective change and reaches about 1.6e-4
        // in the first coordinate from this start with TinyStan 0.3.3.
        const tolerance = algorithm == OptimizationAlgorithm.newton ? 3e-4 : 1e-5;
        assert(abs(mode.values[2]) < tolerance && abs(mode.values[3]) < tolerance);
        auto draws = model.laplaceSample(mode, 20, 987);
        auto fit = model.laplaceSampleWithHessian(mode, 20, 987);
        assert(fit.draws == draws);
        // log p(x) = -0.5 * (x1^2 + (x2 - x1)^2) + constant.
        assert(fit.hessian.length == 4);
        foreach (i, expected; [-2, 1, 1, -1])
            assert(abs(fit.hessian[i] - expected) < 1e-6);
    }
}

private void checkOptimizerHistory(ref Model model)
{
    import std.file : write;
    OptimizeOptions options;
    options.initialValues = `{"x":[2,-1]}`;
    options.maxHistorySize = 1;
    auto fit = model.optimize(options);
    assert(fit.names == ["lp__", "converged__", "x.1", "x.2"]);
    assert(abs(fit.values[2]) < 1e-5 && abs(fit.values[3]) < 1e-5);
    auto prefix = environment.get("DSTAN_REFERENCE_DRAWS", "");
    if (prefix.length) write(prefix ~ ".opt-history-one", fit.values);
}

private void checkOptimizerTolerances(ref Model model)
{
    import std.conv : to;
    import std.file : write;
    OptimizeOptions[5] runs;
    runs[0].parameterTolerance = 10;
    runs[1].objectiveTolerance = 10;
    runs[2].relativeObjectiveTolerance = 1e17;
    runs[3].gradientTolerance = 10;
    runs[4].relativeGradientTolerance = 1e17;
    alias Reason = OptimizationTermination;
    immutable reasons = [Reason.parameterChange, Reason.objectiveChange, Reason.relativeObjectiveChange,
                         Reason.gradientNorm, Reason.relativeGradient];
    auto prefix = environment.get("DSTAN_REFERENCE_DRAWS", "");
    foreach (i, ref options; runs)
    {
        options.rngId = 7;
        options.initRadius = 0.5;
        options.seed = 321;
        auto fit = model.optimize(options);
        assert(fit.termination == reasons[i] && fit.values[1] == cast(int) reasons[i]);
        if (prefix.length) write(prefix ~ ".opt-tolerance-" ~ (cast(int) reasons[i]).to!string, fit.values);
    }
}

private void checkOptimizerJacobian(ref Model model)
{
    import std.file : write;
    import std.math : exp;
    auto prefix = environment.get("DSTAN_REFERENCE_DRAWS", "");
    OptimizeOptions options;
    options.initialValues = `{"theta":2}`;
    assertThrown!StanException(model.laplaceSample(`{"theta":-1}`, false));
    foreach (adjust; [false, true])
    {
        options.jacobian = adjust;
        auto fit = model.optimize(options);
        assert(fit.names == ["lp__", "converged__", "theta"]);
        assert(abs(fit.values[2] - (adjust ? 1.0 : exp(-1.0))) < 1e-6);
        auto approx = model.laplaceSample(fit, 20, 987);
        LaplaceOptions optionsForJson;
        optionsForJson.draws = 20;
        optionsForJson.seed = 987;
        import std.format : format;
        auto fromJson = model.laplaceSample(format(`{"theta":%.17g}`, fit.values[2]), adjust, optionsForJson);
        foreach (i, value; approx.values) assert(abs(value - fromJson.values[i]) < 1e-10);
        if (prefix.length)
        {
            write(prefix ~ (adjust ? ".opt-lognormal-adjusted" : ".opt-lognormal"), fit.values);
            write(prefix ~ (adjust ? ".laplace-lognormal-adjusted" : ".laplace-lognormal"), approx.values);
        }
    }
}

void main(string[] args)
{
    if (args.length == 5 && args[1] == "--build-incremental")
    {
        import std.file : write;
        write(args[4], incrementalModel(args[2], args[3]));
        return;
    }
    if (args.length == 3 && args[1] == "--compile-interrupt")
    {
        CompileOptions options;
        options.stancArgs = ["--allow-undefined"];
        compileModel(args[2], options);
        return;
    }
    if (args.length >= 5 && args[1] == "--interrupt")
    {
        import interrupts : checkInterrupt;
        import std.conv : to;
        checkInterrupt(args[2], args[3].to!int, args[4], args[5 .. $]);
        return;
    }
    if (args.length >= 3 && args[1] == "--parallel")
    {
        auto model = Model(args[2], `{"mu":2.5}`, 123, args[3 .. $]);
        checkChains(model, 2);
        return;
    }
    enforce(args.length >= 2, "Pass tests/models and optionally Windows DLL directories");
    auto root = args[1].absolutePath;
    auto dirs = args[2 .. $];
    CompileOptions missing;
    missing.root = buildPath(root, "missing-installation");
    auto source = buildPath(root, "normal.stan");
    assert(collectExceptionMsg(compileModel(source, missing)).indexOf("complete TinyStan 0.3.3 release") >= 0);
    CompileOptions missingMake;
    missingMake.make = buildPath(root, "no-such-make");
    assert(collectExceptionMsg(compileModel(source, missingMake)).indexOf("CompileOptions.make or MAKE") >= 0);
    try
    {
        compileModel(buildPath(root, "invalid.stan"));
        assert(0, "Expected stanc to reject invalid source");
    }
    catch (Exception ex)
    {
        assert(ex.msg.indexOf("Syntax error") >= 0, ex.msg);
    }
    auto normal = compileModel(buildPath(root, "normal.stan"));
    auto structured = compileModel(buildPath(root, "structured.stan"));
    {
        import std.file : copy, mkdir, rmdirRecurse, tempDir;
        import std.uuid : randomUUID;
        auto dir = buildPath(tempDir, "dstan loader " ~ randomUUID().toString);
        mkdir(dir);
        scope(exit) rmdirRecurse(dir);
        auto spacedPath = buildPath(dir, "normal model.so");
        copy(normal, spacedPath);
        auto loadDirs = dirs;
        version (Windows)
        {
            import std.algorithm.iteration : map;
            import std.array : array;
            import std.string : replace;
            // The dedicated Windows run keeps TBB outside the default DLL directories.
            if (dirs.length) assertThrown(Model(spacedPath, `{"mu":0}`));
            spacedPath = spacedPath.replace(`\`, "/");
            loadDirs = dirs.map!(dir => dir.replace(`\`, "/")).array;
        }
        auto spaced = Model(spacedPath, `{"mu":0}`, 1, loadDirs);
        assert(spaced.names[$-1] == "theta");
        spaced.close();
    }
    checkBuildRevisions(dirs);
    checkIncremental(dirs);
    assertThrown!StanException(Model(normal, `{"mu":[]}`, 1, dirs));
    assertThrown(Model(normal, "bad.json", 1, dirs));
    assertThrown(Model(normal ~ ".missing", "{}", 1, dirs));
    auto model = Model(normal, `{"mu":2.5}`, 123, dirs);
    auto second = Model(structured, "{}", 123, dirs);
    checkNativeInput(normal, dirs);
    assert(model.stanVersion == [2, 39, 0]);
    assert(model.names == ["lp__", "accept_stat__", "stepsize__", "treedepth__",
        "n_leapfrog__", "divergent__", "energy__", "theta"]);
    assert(second.names[7 .. $] == ["x.1", "x.2", "total",
        "grid.1.1", "grid.2.1", "grid.1.2", "grid.2.2", "grid.1.3", "grid.2.3",
        "points.1.1", "points.2.1", "points.1.2", "points.2.2", "points.1.3", "points.2.3"]);
    SampleOptions options;
    options.warmup = -1;
    assertThrown(model.requiredCount(options));
    options.draws = 1;
    options.warmup = 0;
    options.saveWarmup = true;
    assert(model.requiredCount(options) == model.names.length);
    options.warmup = int.max / cast(int) model.names.length;
    assertThrown(model.requiredCount(options));
    options.warmup = int.max;
    assertThrown(model.requiredCount(options));
    options.saveWarmup = false;
    options.warmup = 1000;
    options.threads = -2;
    assertThrown(model.requiredCount(options));
    options.threads = 0;
    assertThrown(model.requiredCount(options));
    options.threads = 1;
    options.draws = 4000;
    options.seed = 321;
    auto result = model.sample(options);
    assert(result.shape == [1, 4000, 8]);
    auto storage = new double[model.requiredCount(options) + 2];
    storage[0] = storage[$-1] = -123;
    auto buf = storage[1 .. $-1];
    assert(model.sampleInto(buf, options) == buf.length);
    assert(buf.ptr == &storage[1] && buf == result.values);
    assert(storage[0] == -123 && storage[$-1] == -123);
    assertThrown(model.sampleInto(buf[1 .. $], options));
    checkChains(model, 1);
    checkNutsSchedule(model);
    checkOptimization(model, second);
    auto correlated = Model(compileModel(buildPath(root, "correlated.stan")), "{}", 1, dirs);
    checkPathfinder(second, correlated);
    checkPathfinderControls(correlated);
    checkPathfinderRecovery(compileModel(buildPath(root, "pathfinder_recovery.stan")), dirs);
    checkLaplaceHessian(correlated);
    checkOptimizerHistory(correlated);
    checkOptimizerTolerances(correlated);
    auto positive = Model(compileModel(buildPath(root, "lognormal.stan")), "{}", 1, dirs);
    checkOptimizerJacobian(positive);
    {
        import std.exception : collectExceptionMsg;
        import std.algorithm.mutation : move;
        auto original = Model(compileModel(buildPath(root, "improper.stan")), "{}", 1, dirs);
        auto improper = move(original);
        original.close();
        SampleOptions shortRun;
        shortRun.draws = 2;
        shortRun.warmup = 10;
        shortRun.saveWarmup = true;
        auto reused = new double[improper.requiredCount(shortRun)];
        reused[] = 0.0;
        assert(collectExceptionMsg(improper.sampleInto(reused, shortRun)) ==
            "Stan did not write all requested draws for every chain");
    }
    // TBB keeps the first pool size. Start a new process to exercise two threads.
    import std.file : thisExePath;
    auto parallel = execute([thisExePath(), "--parallel", normal] ~ dirs);
    enforce(parallel.status == 0, parallel.output);
    model.close();
    model.close();
    assertThrown(model.sample(options));
    assertThrown(model.optimize());
    assertThrown(model.pathfinder());
    assertThrown(model.laplaceSample(OptimizationResult.init));
    double mean = 0, variance = 0;
    foreach (i; 0 .. options.draws) mean += result[0, i, 7];
    mean /= options.draws;
    foreach (i; 0 .. options.draws) variance += (result[0, i, 7] - mean) ^^ 2;
    auto sd = sqrt(variance / (options.draws - 1));
    assert(abs(mean - 2.5) < 0.1 && abs(sd - 1) < 0.1);
    checkMetrics(second);
    checkAdaptationResults(second);
    SampleOptions shortFit;
    shortFit.chains = 2;
    shortFit.warmup = 30;
    shortFit.draws = 4;
    shortFit.saveWarmup = true;
    auto structuredFit = second.sample(shortFit);
    auto repeatedFit = second.sample(shortFit);
    assert(repeatedFit.sampling.names.ptr == structuredFit.sampling.names.ptr);
    assert(repeatedFit.values.ptr != structuredFit.values.ptr);
    auto column = structuredFit.posteriorColumn(1, "grid.2.1");
    second.close();
    assert(structuredFit["x"].shape == [2]);
    assert(structuredFit["grid"].shape == [2, 3]);
    assert(structuredFit.warmup["total"][1].length == shortFit.warmup);
    assert(structuredFit["points"].component(1, 2)[1][0] == 203);
    assert(&structuredFit["grid"].component(1, 0)[1][0] == &column[0]);
    assert(column.length == shortFit.draws && structuredFit.columnIndex("grid.2.1") == 11);
    auto width = structuredFit.names.length;
    auto chain = structuredFit.chainValues(1);
    auto warmup = structuredFit.warmupValues(1);
    auto posterior = structuredFit.posteriorValues(1);
    assert(warmup.ptr == chain.ptr && warmup.length == shortFit.warmup * width);
    assert(posterior.ptr == &chain[warmup.length] && posterior.length == shortFit.draws * width);
    foreach (i; 0 .. column.length)
    {
        assert(column[i] == 21 && &column[i] == &posterior[i * width + 11]);
        assert(structuredFit[1, shortFit.warmup + i, "points.2.3"] == 203);
    }
    import posterior : Statistic, summarizeDraws;
    column[1] = -21;
    assert(repeatedFit["grid.2.1"][1][1] == 21);
    // One modified observation among eight post-warmup values across two chains.
    assert(summarizeDraws!(Statistic.moments)(structuredFit["grid"].component(1, 0)).mean == 15.75);
    assert(structuredFit[1, shortFit.warmup + 1, 11] == -21);
    auto reopened = Model(normal, `{"mu":1}`, 1, dirs);
    assert(reopened.names == result.names);
    writefln("shape=%s mean=%.12f sd=%.12f", result.shape, mean, sd);
}
