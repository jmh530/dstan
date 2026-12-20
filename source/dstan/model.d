/// Resource ownership and synchronous inference.
module dstan.model;

import dstan.internal.library;
import dstan.result;
import posterior.result : DrawLayout;
import dstan.internal.tinystan;
import std.string : fromStringz, split, strip, toStringz;

// TinyStan temporarily installs process-wide interrupt handlers during inference.
private shared Object inferenceLock;

shared static this()
{
    inferenceLock = new shared Object;
}

/// Euclidean metric used by NUTS on the unconstrained parameter scale.
enum Metric
{
    diagonal = dstan.internal.tinystan.diagonal, /// Adapt a separate scale for each parameter when adaptation is enabled.
    unit = dstan.internal.tinystan.unit,         /// Keep the identity metric even during adaptation.
    dense = dstan.internal.tinystan.dense,       /// Adapt a full matrix when adaptation is enabled.
}

/// NUTS settings. Warmup is discarded by default.
struct SampleOptions
{
    uint seed = 1;       /// Sampling RNG seed. Each chain ID selects its own stream.
    int warmup = 1000;   /// Warmup iterations per chain, including when adaptation is disabled.
    int draws = 1000;    /// Post-warmup draws per chain.
    int chains = 1;      /// Positive number of chains in a single TinyStan call.
    int threads = 1;     /// Requested Stan thread-pool size. Set on first use; -1 requests available cores.
    bool saveWarmup = false;  /// Keep warmup rows at the beginning of each chain.

    const(string)[] initialValues; /// In-memory JSON objects on the constrained scale. Supply zero, one shared object, or one per chain.
    double initRadius = 2.0;       /// Finite nonnegative radius for unspecified coordinates on the unconstrained scale.
    double stepSize = 1.0;         /// Initial NUTS step size. Must be finite and positive.

    /// Maximum fractional variation in step size per trajectory. Zero disables jitter.
    /// Use a finite value greater than or equal to zero and less than one. See $(LINK2 https://github.com/stan-dev/stan/issues/3462, Stan issue 3462).
    double stepSizeJitter = 0.0;

    /// Maximum tree depth per NUTS transition, from 1 through 31 inclusive. Trees may stop growing earlier.
    int maxTreeDepth = 10;

    /// Adapt the step size and any diagonal or dense metric during warmup.
    bool adapt = true;

    /// Target average acceptance probability during adaptation. Must be in (0, 1) when adapt is true.
    double adaptDelta = 0.8;

    /// NUTS metric for all chains. Dense supports up to 46,340 unconstrained parameters in TinyStan 0.3.3.
    Metric metric = Metric.diagonal;

    /// Initial inverse mass matrix on the unconstrained scale. Empty selects identity.
    /// Supply one contiguous block per chain: p positive values for a diagonal metric,
    /// or a symmetric positive-definite p-by-p matrix in column-major order for a dense
    /// metric, where p is Model.numFreeParams. Entries must be finite. Keep the slice
    /// readable and unchanged until sampling returns. Unit metrics require empty input.
    const(double)[] initialInverseMetric;

    uint firstChainId = 1;    /// First RNG chain ID. IDs must fit in the positive uint range.
    double adaptGamma = 0.05; /// Dual-averaging regularization scale. Finite and positive during adaptation.
    double adaptKappa = 0.75; /// Dual-averaging relaxation exponent. Finite and positive during adaptation.
    double adaptT0 = 10;      /// Dual-averaging iteration offset. Finite and positive during adaptation.
    uint initBuffer = 75;     /// Initial fast adaptation iterations for diagonal and dense metrics.
    uint termBuffer = 50;     /// Final fast adaptation iterations for diagonal and dense metrics.
    uint window = 25;         /// Initial slow adaptation interval width for diagonal and dense metrics.
    int refresh = 0;          /// Positive iteration-report interval. Zero silences ordinary progress output. Negative values enable other Stan messages only.

    private void checkAdaptation() const @safe
    {
        import std.math : isFinite;
        if (!(adaptDelta > 0 && adaptDelta < 1))
            throw new Exception("Target acceptance probability must be in (0, 1)");
        if (!isFinite(adaptGamma) || adaptGamma <= 0 ||
            !isFinite(adaptKappa) || adaptKappa <= 0 || !isFinite(adaptT0) || adaptT0 <= 0)
            throw new Exception("Adaptation gamma, kappa and t0 must be finite and positive");
        if (metric == Metric.unit || warmup < 20) return;

        // Stan 2.39.0 compares this unsigned sum before choosing its short-warmup fallback.
        const total = ulong(initBuffer) + termBuffer + window;
        if (total > uint.max) throw new Exception("Adaptation intervals exceed TinyStan unsigned-int limits");
        if (total > warmup || window == 0) return;

        // windowed_adaptation doubles the width and looks ahead two more new
        // widths before stretching the final window. Its intermediates are uint.
        const last = ulong(warmup) - termBuffer - 1;
        ulong width = window;
        ulong end = initBuffer + width - 1;
        while (end < last)
        {
            width *= 2;
            end += width;
            if (end == last) break;
            const lookahead = end + 2 * width;
            if (lookahead > uint.max) throw new Exception("Adaptation window growth exceeds TinyStan unsigned-int limits");
            if (lookahead > last) break;
        }
    }

    private int savedWarmup() const @safe pure nothrow @nogc
    {
        return saveWarmup ? warmup : 0;
    }

    private int savedRows() const @safe
    {
        if (warmup < 0 || draws <= 0 || warmup > int.max - draws)
            throw new Exception("Invalid iteration count");
        return savedWarmup() + draws;
    }
}

/// Settings for Pathfinder draws without importance resampling.
struct PathfinderOptions
{
    int paths = 1;            /// Must be one for TinyStan 0.3.3 because the multi-path service has a writer data race.
    int draws = 1000;         /// Positive draw count per path.
    uint seed = 1;            /// Seed for Pathfinder and generated quantities.
    const(string)[] initialValues; /// Zero or one in-memory JSON object of constrained initial values.
    int maxHistorySize = 5;   /// Positive maximum number of L-BFGS inverse-Hessian updates retained per path.
    double initialStepSize = 0.001; /// Finite, positive initial line-search step size for each path.
    uint pathId = 1;          /// Positive RNG stream ID, written to the path__ column.
    double initRadius = 2;    /// Finite nonnegative radius for random initialization on the unconstrained scale.
    double objectiveTolerance = 1e-12;         /// Finite positive tolerance for absolute objective change.
    double relativeObjectiveTolerance = 1e4;   /// Finite positive relative objective tolerance in units of double.epsilon.
    double gradientTolerance = 1e-8;           /// Finite positive tolerance for the gradient norm.
    double relativeGradientTolerance = 1e7;    /// Finite positive relative gradient tolerance in units of double.epsilon.
    double parameterTolerance = 1e-8;          /// Finite positive tolerance for the norm of the unconstrained parameter change.
    int maxIterations = 1000; /// Positive L-BFGS iteration limit per path.
    int elboDraws = 25;       /// Positive draw count for estimating the evidence lower bound at each candidate approximation.
    /// Defaults to false. Stan still computes lp__ for the ELBO draws and leaves it NaN in subsequent rows.
    /// Set true only when the requested draw count is at most elboDraws.
    bool calculateLp = false;
    int refresh = 0;          /// Positive iteration-report interval. Zero silences ordinary logging, negative values enable other messages.
    int threads = 1;          /// Requested Stan thread count, positive or -1 for available cores.
}

// Stan 2.39.0 allocates Ykt and Skt at the configured history capacity
// before iterating. Only the active history h enters the square h-by-h
// factors and the sparse (2h)-by-p or dense p-by-p approximation.
private bool pathfinderHistoryFits(size_t p, int capacity, int iterations) @safe
{
    import std.algorithm.comparison : min;
    enum limit = size_t.max / double.sizeof;
    const size_t h = min(capacity, iterations);
    return capacity <= limit / p && h <= limit / h && min(2 * h, p) <= limit / p;
}

unittest
{
    enum size_t limit = size_t.max / double.sizeof;
    enum int side = size_t.sizeof == 8 ? 1_518_500_249 : 23_170;
    // A short run limits active history, but not the initial allocation.
    enum size_t p = size_t(side) + 1;
    enum int columns = cast(int)(limit / p);
    assert(pathfinderHistoryFits(p, columns, 1));
    assert(!pathfinderHistoryFits(p, columns + 1, 1));
    enum size_t wide = side + side / 4;
    enum int sparseLimit = cast(int)(limit / wide / 2);
    assert(pathfinderHistoryFits(wide, sparseLimit + 1, sparseLimit));
    assert(!pathfinderHistoryFits(wide, sparseLimit + 1, sparseLimit + 1));
    // The dense approximation stops growing at p, while history factors
    // can still grow past p.
    assert(pathfinderHistoryFits(side, side, int.max));
    assert(!pathfinderHistoryFits(p, columns, columns));
    assert(!pathfinderHistoryFits(1, side + 1, int.max));
}

/// Algorithm used to find a mode of the selected log objective.
enum OptimizationAlgorithm
{
    lbfgs = dstan.internal.tinystan.lbfgs,   /// Limited-memory BFGS (default).
    bfgs = dstan.internal.tinystan.bfgs,     /// Full-memory BFGS.
    newton = dstan.internal.tinystan.newton, /// Newton's method. Requires 1 to 46,341 unconstrained parameters.
}

/// Settings for one optimization run.
struct OptimizeOptions
{
    uint seed = 1;            /// RNG seed for initialization and generated quantities.
    string initialValues;     /// In-memory JSON object of constrained initial values. Empty uses Stan's random start.
    int maxIterations = 2000; /// Positive iteration limit. Stan may stop earlier on convergence.
    bool jacobian = false;    /// Include the parameter-transform log Jacobian in the objective. Outputs remain on the constrained scale.
    OptimizationAlgorithm algorithm = OptimizationAlgorithm.lbfgs; /// Optimizer, defaulting to L-BFGS.
    int maxHistorySize = 5;   /// Maximum number of inverse-Hessian updates retained by L-BFGS. Must be positive for L-BFGS. Ignored by BFGS and Newton.
    double initialStepSize = 0.001; /// Finite, positive initial line-search step size for L-BFGS and BFGS. Ignored by Newton.
    uint rngId = 1;           /// Positive random stream ID for initialization and generated quantities.
    double initRadius = 2;    /// Finite nonnegative radius for random initialization on the unconstrained scale.
    // Newton uses a fixed stopping rule and ignores all five tolerances.
    double objectiveTolerance = 1e-12;         /// Finite positive tolerance for absolute objective change (BFGS and L-BFGS).
    double relativeObjectiveTolerance = 1e4;   /// Finite positive relative objective tolerance, in units of double.epsilon (BFGS and L-BFGS).
    double gradientTolerance = 1e-8;           /// Finite positive tolerance for the gradient norm (BFGS and L-BFGS).
    double relativeGradientTolerance = 1e7;    /// Finite positive relative gradient tolerance, in units of double.epsilon (BFGS and L-BFGS).
    double parameterTolerance = 1e-8;          /// Finite positive tolerance for the norm of the unconstrained parameter change (BFGS and L-BFGS).
    /// Zero suppresses progress. Positive values set the BFGS/L-BFGS interval.
    /// Negative values enable other messages. Newton logs each iteration for any nonzero value.
    int refresh = 0;
    int threads = 1;          /// Requested Stan thread count, positive or -1 for available cores.
}

/// Settings for draws around a mode of the selected log objective.
struct LaplaceOptions
{
    int draws = 1000;         /// Positive number of independent approximate draws.
    uint seed = 1;            /// Seed for approximate draws and generated quantities.
    bool calculateLp = true;  /// Evaluate log_p__ for each draw. False leaves that column NaN.
    int refresh = 0;          /// Positive progress interval in draws. Zero disables ordinary logging.
    int threads = 1;          /// Requested Stan thread count. Use -1 for available cores.
}

private void checkQuasiNewtonSettings(Options)(ref const Options options) @safe
{
    import std.math : isFinite;
    if (!isFinite(options.initialStepSize) || options.initialStepSize <= 0)
        throw new Exception("Initial line-search step size must be finite and positive");
    const double[5] tolerances = [options.objectiveTolerance, options.relativeObjectiveTolerance,
        options.gradientTolerance, options.relativeGradientTolerance, options.parameterTolerance];
    foreach (tol; tolerances)
        if (!isFinite(tol) || tol <= 0)
            throw new Exception("Optimization tolerances must be finite and positive");
}

private string checkedJsonObject(string json) @safe
{
    json = json.strip;
    if (!json.length || json[0] != '{' || json[$-1] != '}' || json.hasNul)
        throw new Exception("Expected an in-memory JSON object");
    return json;
}

// TinyStan parses each object itself. Its delimiter must never occur as a
// literal byte inside one object, even for a shared initialization.
private string encodeInitialValues(const(string)[] values, char separator) @safe
{
    import std.array : join;
    import std.string : indexOf;

    foreach (value; values)
    {
        checkedJsonObject(value);
        if (value.indexOf(separator) >= 0)
            throw new Exception("TinyStan separator in an initial-value object");
    }
    if (values.length == 1) return values[0];
    return values.join([separator]);
}

unittest
{
    import std.exception : assertThrown;
    enum sep = '\x1c';
    assert(encodeInitialValues(["{}", " {} "], sep) == "{}\x1c {} ");
    foreach (invalid; ["", "init.json", "[]", "{\0}", "{}\x1c{}"])
        assertThrown(encodeInitialValues([invalid], sep));
}

/// TinyStan status translated into D-owned exception data.
class StanException : Exception
{
    int category; /// TinyStan error type (generic=0, configuration=1, interrupt=2).
    package this(string msg, int category) { super(msg); this.category = category; }
}

private immutable string[] diagnostics = ["lp__", "accept_stat__", "stepsize__", "treedepth__",
    "n_leapfrog__", "divergent__", "energy__"];
private immutable string[] optimizerDiagnostics = ["lp__", "converged__"];

/// A scoped, noncopyable owner of one initialized Stan model and its library.
/// Keep the model local to one thread. Finish all inference calls before closing it.
/// A local Model value closes automatically on scope exit. D-owned results remain usable after it closes.
struct Model
{
    @disable this(this);
    private Library lib;
    private TinyStanModel* handle;
    private size_t freeParamCount;
    private immutable(string)[] columns;
    private DrawLayout samplingLayout;

    /**
    Params:
        library = Path of a model compiled with TinyStan 0.3.3 and Stan 2.39.0. Windows accepts either path separator.
        json = In-memory Stan data object, defaulting to an empty object.
        seed = Seed for model construction, including transformed data.
        dependencyDirs = Additional Windows DLL directories for model loading, using either path separator.
    Throws: StanException if TinyStan cannot initialize the model with the supplied data.
        Exception if the data contains a NUL or lacks enclosing braces, the library or its
        symbols cannot be loaded, or the version is unsupported.
    */
    this(string library, string json = "{}", uint seed = 1, string[] dependencyDirs = null)
    {
        json = checkedJsonObject(json);
        synchronized { lib.open(library, dependencyDirs); }
        scope(failure) close();
        TinyStanError* error;
        handle = lib.create(json.toStringz, seed, null, &error);
        if (!handle || error) fail(error, "TinyStan model construction failed");
        freeParamCount = lib.numFreeParams(handle);
        auto names = lib.names(handle).fromStringz.idup;
        columns = diagnostics;
        if (names.length) columns ~= names.split(",").idup;
    }

    /// Releases the model before its library. Repeated calls are safe.
    void close() nothrow
    {
        if (handle)
        {
            // The pinned implementation only deletes the C++ model.
            alias Destroy = extern(C) void function(TinyStanModel*) nothrow;
            (cast(Destroy)lib.destroy)(handle);
            handle = null;
        }
        lib.close();
    }
    ~this() { close(); }

    /// Returns: Embedded Stan major, minor and patch version.
    @property int[3] stanVersion() const @safe pure nothrow @nogc { return lib.stanVersion; }
    /// Returns: D-owned diagnostic and flattened model column names in draw order.
    @property immutable(string)[] names() const @safe pure nothrow @nogc { return columns; }
    /// Returns: Number of unconstrained real parameters per chain, used to size inverse metrics.
    @property size_t numFreeParams() const @safe pure nothrow @nogc { return freeParamCount; }

    /**
    Draw from a single Pathfinder approximation without importance resampling.
    Params:
        draws = Positive number of draws, defaulting to 1000.
        seed = Pathfinder and generated-quantity RNG seed, defaulting to one.
        initialValues = In-memory JSON object on the constrained scale. Empty uses Stan's random start.
    Returns: D-owned Draws of shape [1, draws, columns] with zero warmup. Each row contains
        lp_approx__, lp__, path__ (one), then the flattened constrained model outputs.
        The first min(draws, 25) rows carry target log densities. Later rows have NaN in lp__.
    Throws: Exception for a closed model, unsupported dimensions, invalid initialization,
        incomplete output or replayed draws. StanException on upstream failure.
    */
    Draws pathfinder(int draws = 1000, uint seed = 1, string initialValues = null) @safe
    {
        PathfinderOptions options;
        options.draws = draws;
        options.seed = seed;
        if (initialValues.length) options.initialValues = [initialValues];
        return pathfinder(options);
    }

    /**
    Run a single Pathfinder approximation without importance resampling.
    Params:
        options = Path, initialization, L-BFGS, ELBO and reporting settings. Defaults to
            one path with ID one, 1000 draws, 25 ELBO draws, seed one and one requested thread.
    Returns: D-owned Draws of shape [1, draws, columns] with zero warmup.
        Rows retain TinyStan's write order. Column path__ contains the RNG stream ID.
        The first min(draws, elboDraws) rows carry target log densities. Later rows have NaN in lp__.
    Throws: Exception for a closed model, invalid settings (including calculateLp set to true
        with draws > elboDraws), overflow, an unexpected draw count or a computed target density
        in a row that should omit it. StanException on upstream failure.
    */
    Draws pathfinder(PathfinderOptions options) @safe
    {
        import std.algorithm.comparison : max;
        import std.math : isFinite, isNaN;
        if (!handle) throw new Exception("Closed Stan model");
        if (!numFreeParams || numFreeParams > int.max)
            throw new Exception("Unsupported Pathfinder parameter count");
        const draws = options.draws;
        if (draws <= 0) throw new Exception("Pathfinder draw count must be positive");
        if (options.paths <= 0) throw new Exception("Pathfinder path count must be positive");
        if (options.paths > 1) throw new Exception("Multi-path Pathfinder is disabled for TinyStan 0.3.3");
        if (!options.pathId) throw new Exception("Pathfinder path ID must be positive");
        if (!isFinite(options.initRadius) || options.initRadius < 0)
            throw new Exception("Initialization radius must be finite and nonnegative");
        if (options.threads == 0 || options.threads < -1) throw new Exception("Invalid Stan thread count");
        if (options.maxHistorySize <= 0) throw new Exception("Pathfinder history size must be positive");
        if (options.maxIterations <= 0) throw new Exception("Pathfinder iteration limit must be positive");
        if (options.elboDraws <= 0) throw new Exception("Pathfinder ELBO draw count must be positive");
        if (options.calculateLp && draws > options.elboDraws)
            throw new Exception("Set calculateLp to false when Pathfinder draws exceed elboDraws to detect replayed draws");
        checkQuasiNewtonSettings(options);
        if (options.initialValues.length > 1)
            throw new Exception("Supply at most one initial-value object for Pathfinder");
        auto inits = encodeInitialValues(options.initialValues, lib.separator);
        static immutable string[] prefix = ["lp_approx__", "lp__", "path__"];
        auto names = prefix ~ columns[diagnostics.length .. $];
        // Stan 2.39.0 can append its ELBO rows after a domain error writing a
        // later draw. At most draws - 1 rows have been written at that point.
        const capacity = size_t(draws) + (draws > options.elboDraws ? options.elboDraws - 1 : 0);
        if (names.length > size_t.max / double.sizeof / capacity)
            throw new Exception("Pathfinder draw buffer exceeds supported dimensions");
        // Stan generates a block of ELBO draws even if fewer rows are requested.
        // Each block has a parameter-by-draw matrix and two log densities per draw.
        const blockDraws = max(options.elboDraws, draws - options.elboDraws);
        if (max(numFreeParams, size_t(2)) > size_t.max / double.sizeof / blockDraws)
            throw new Exception("Pathfinder approximation draws exceed supported dimensions");
        if (!pathfinderHistoryFits(numFreeParams, options.maxHistorySize, options.maxIterations))
            throw new Exception("Pathfinder history matrices exceed supported dimensions");
        auto storage = new double[capacity * names.length];
        const count = size_t(draws) * names.length;
        runPathfinder(storage, options, inits);
        if (storage[count - names.length + 2] != options.pathId ||
            (storage.length > count && !isNaN(storage[count + 2])))
            throw new Exception("Pathfinder returned an unexpected number of draws");
        if (draws > options.elboDraws)
        {
            // Recovery can append ELBO rows with computed target densities even
            // when the total count matches. Ordinary additional rows have NaN.
            for (size_t i = size_t(options.elboDraws) * names.length + 1; i < count; i += names.length)
                if (!isNaN(storage[i]))
                    throw new Exception("Pathfinder returned an unexpected target density after the ELBO draws");
        }
        return Draws(storage[0 .. count], names, [size_t(1), size_t(draws), names.length]);
    }

    // Both GC pointers stay rooted for the synchronous call. The output length
    // includes recovery capacity. TinyStan retains neither pointer.
    private void runPathfinder(scope double[] storage, PathfinderOptions options, string initialValues) @trusted
    {
        import core.memory : GC;
        struct Buffers { double* output; const(char)* inits; }
        auto buffers = Buffers(storage.ptr, initialValues.length ? initialValues.toStringz : null);
        GC.addRange(&buffers, buffers.sizeof);
        scope(exit) GC.removeRange(&buffers);
        TinyStanError* error;
        int status;
        synchronized (inferenceLock)
        {
            version (Windows)
                if (options.threads != 1) lib.retainSamplingRuntime();
            status = lib.pathfinder(handle, 1, buffers.inits, options.seed, options.pathId,
                options.initRadius, options.draws, options.maxHistorySize, options.initialStepSize,
                options.objectiveTolerance, options.relativeObjectiveTolerance, options.gradientTolerance,
                options.relativeGradientTolerance, options.parameterTolerance, options.maxIterations,
                options.elboDraws, 1000, options.calculateLp, false, options.refresh, options.threads,
                buffers.output, storage.length, &error);
        }
        if (status || error) fail(error, "TinyStan Pathfinder failed");
    }

    /**
    Params: options = Optimization settings, defaulting to L-BFGS with OptimizeOptions.init.
    Returns: One D-owned row containing the log objective, Stan's numeric termination
        code and the flattened constrained model outputs, including generated quantities.
        Code 40 indicates that the iteration limit was reached.
    Throws: Exception for a closed model or invalid settings. StanException on upstream failure.
    */
    OptimizationResult optimize(OptimizeOptions options = OptimizeOptions.init) @safe
    {
        import std.math : isFinite;
        if (!handle) throw new Exception("Closed Stan model");
        if (!options.rngId) throw new Exception("Optimization RNG ID must be positive");
        if (!isFinite(options.initRadius) || options.initRadius < 0)
            throw new Exception("Initialization radius must be finite and nonnegative");
        if (options.threads == 0 || options.threads < -1) throw new Exception("Invalid Stan thread count");
        if (options.maxIterations <= 0) throw new Exception("Optimization iteration limit must be positive");
        if (options.algorithm != OptimizationAlgorithm.lbfgs && options.algorithm != OptimizationAlgorithm.bfgs &&
            options.algorithm != OptimizationAlgorithm.newton)
            throw new Exception("Invalid optimization algorithm");
        if (options.algorithm == OptimizationAlgorithm.lbfgs && options.maxHistorySize <= 0)
            throw new Exception("L-BFGS history size must be positive");
        if (options.algorithm != OptimizationAlgorithm.newton)
            checkQuasiNewtonSettings(options);
        // Eigen's Newton solve requires a nonempty Hessian. Stan 2.39.0
        // stores its largest row offset, (p - 1) * p, in a signed int.
        const p = numFreeParams;
        if (options.algorithm == OptimizationAlgorithm.newton && (p == 0 || p - 1 > int.max / p))
            throw new Exception("Newton requires 1 to 46,341 unconstrained parameters");
        // Full BFGS updates a dense p-by-p inverse Hessian.
        if (options.algorithm == OptimizationAlgorithm.bfgs && p && p > size_t.max / double.sizeof / p)
            throw new Exception("BFGS inverse Hessian exceeds supported dimensions");
        if (options.initialValues.length)
            options.initialValues = checkedJsonObject(options.initialValues);

        auto names = optimizerDiagnostics ~ columns[diagnostics.length .. $];
        auto values = new double[names.length];
        runOptimizer(values, options);
        return OptimizationResult(values, names, options.jacobian);
    }

    // Each pinned optimizer writes one final vector of this exact width. Both
    // GC pointers stay rooted until its synchronous writer and JSON reader return.
    private void runOptimizer(scope double[] output, OptimizeOptions options) @trusted
    {
        import core.memory : GC;
        struct Buffers { double* output; const(char)* inits; }
        Buffers buffers;
        buffers.output = output.ptr;
        if (options.initialValues.length) buffers.inits = options.initialValues.toStringz;
        GC.addRange(&buffers, buffers.sizeof);
        scope(exit) GC.removeRange(&buffers);
        TinyStanError* error;
        int status;
        synchronized (inferenceLock)
        {
            version (Windows)
                if (options.threads != 1) lib.retainSamplingRuntime();
            status = lib.optimize(handle, buffers.inits, options.seed, options.rngId, options.initRadius,
                cast(TinyStanOptimizationAlgorithm) options.algorithm, options.maxIterations,
                options.jacobian, options.maxHistorySize, options.initialStepSize, options.objectiveTolerance,
                options.relativeObjectiveTolerance, options.gradientTolerance, options.relativeGradientTolerance,
                options.parameterTolerance, options.refresh, options.threads, buffers.output, output.length, &error);
        }
        if (status || error) fail(error, "TinyStan optimization failed");
    }

    /**
    Draw from the Gaussian approximation around an optimized mode in unconstrained space.
    Params:
        mode = Complete optimizer result for this model and data, at a mode with
            negative-definite Hessian. Its Jacobian setting selects the objective.
            Keep its storage readable and unchanged until the call returns.
        draws = Positive number of draws, defaulting to 1000.
        seed = Draw and generated-quantity RNG seed, defaulting to one.
    Returns: D-owned Draws of shape [1, draws, columns] with zero warmup.
        Each row contains log_p__, log_q__ and the flattened constrained model outputs.
    Throws: Exception for a closed model, incompatible layout or invalid dimensions.
        StanException on upstream failure.
    */
    Draws laplaceSample(const OptimizationResult mode, int draws = 1000, uint seed = 1) @safe
    {
        return laplaceSample(mode, LaplaceOptions(draws, seed));
    }

    /**
    Params:
        mode = Complete optimizer row for the same model and data, at a mode with a
            negative-definite Hessian. Its Jacobian setting selects the log objective.
            Keep its storage readable and unchanged during the call.
        options = Draw count, seed, target log-density calculation, progress and threads.
    Returns: D-owned Draws of shape [1, options.draws, columns] with zero warmup.
        log_p__ is NaN when calculateLp is false. log_q__ and the constrained model outputs follow.
    Throws: Exception for a closed model, incompatible row, invalid options or dimensions.
        StanException on upstream failure.
    */
    Draws laplaceSample(const OptimizationResult mode, LaplaceOptions options) @safe
    {
        return laplaceAllocated(mode, mode.jacobian, options, false).draws;
    }

    /**
    Params:
        modeJson = In-memory JSON object with all parameters on the constrained scale for
            this model and data. Supply a mode with a negative-definite Hessian for the
            selected log objective. Transformed parameters and generated quantities are unnecessary.
        jacobian = Include the parameter-transform log Jacobian in the objective.
        options = Draw count (1000), seed (one), target log-density calculation (enabled),
            progress interval (zero) and requested thread count (one).
    Returns: D-owned Draws of shape [1, options.draws, columns] with zero warmup.
        Rows contain log_p__ (NaN when calculateLp is false), log_q__ and constrained model outputs.
    Throws: Exception for a closed model, invalid object text, options or dimensions.
        StanException if Stan cannot parse or transform the mode, or sampling fails.
    */
    Draws laplaceSample(string modeJson, bool jacobian, LaplaceOptions options = LaplaceOptions.init) @safe
    {
        return laplaceAllocated(modeJson, jacobian, options, false).draws;
    }

    /**
    Draw from the Laplace approximation and save its Hessian at the mode.
    Params:
        mode = Complete optimizer result for this model and data, at a mode with
            negative-definite Hessian. Keep its storage readable and unchanged during the call.
        draws = Positive number of draws, defaulting to 1000.
        seed = Draw and generated-quantity RNG seed, defaulting to one.
    Returns: D-owned LaplaceResult containing the same Draws as laplaceSample and a
        column-major [numFreeParams, numFreeParams] matrix of second derivatives of the
        log objective in unconstrained parameter coordinates. The objective includes
        the parameter-transform Jacobian adjustment when mode.jacobian is true.
    Throws: Exception for a closed model, incompatible layout or invalid dimensions.
        StanException on upstream failure.
    */
    LaplaceResult laplaceSampleWithHessian(const OptimizationResult mode, int draws = 1000,
                                           uint seed = 1) @safe
    {
        return laplaceSampleWithHessian(mode, LaplaceOptions(draws, seed));
    }

    /**
    Params:
        mode = Complete optimizer row for the same model and data, at a mode with a
            negative-definite Hessian. Its Jacobian setting selects the log objective.
            Keep its storage readable and unchanged during the call.
        options = Draw count, seed, target log-density calculation, progress and threads.
    Returns: LaplaceResult with the same draws as laplaceSample and a D-owned column-major
        [numFreeParams, numFreeParams] Hessian of the log objective in unconstrained coordinates.
    Throws: Exception for a closed model, incompatible row, invalid options or dimensions.
        StanException on upstream failure.
    */
    LaplaceResult laplaceSampleWithHessian(const OptimizationResult mode, LaplaceOptions options) @safe
    {
        return laplaceAllocated(mode, mode.jacobian, options, true);
    }

    /**
    Params:
        modeJson = In-memory JSON object containing all constrained parameter values at a mode
            of the selected objective for this model and data. The Hessian must be negative definite.
        jacobian = Include the parameter-transform log Jacobian in the objective.
        options = Draw count (1000), seed (one), target log-density calculation (enabled),
            progress interval (zero) and requested thread count (one).
    Returns: LaplaceResult with the same draws as laplaceSample and a D-owned column-major
        [numFreeParams, numFreeParams] Hessian of the log objective in unconstrained coordinates.
    Throws: Exception for a closed model, invalid object text, options or dimensions.
        StanException if Stan cannot parse or transform the mode, or sampling fails.
    */
    LaplaceResult laplaceSampleWithHessian(string modeJson, bool jacobian,
                                           LaplaceOptions options = LaplaceOptions.init) @safe
    {
        return laplaceAllocated(modeJson, jacobian, options, true);
    }

    private LaplaceResult laplaceAllocated(Mode)(Mode mode, bool jacobian, LaplaceOptions options,
                                                 bool saveHessian) @safe
    {
        if (!handle) throw new Exception("Closed Stan model");
        auto outputs = columns[diagnostics.length .. $];
        const(double)[] center;
        string json;
        static if (is(Mode : string)) json = checkedJsonObject(mode);
        else
        {
            const first = optimizerDiagnostics.length;
            if (mode.names.length != first + outputs.length || mode.values.length != mode.names.length ||
                mode.names[0 .. first] != optimizerDiagnostics || mode.names[first .. $] != outputs)
                throw new Exception("Laplace mode must contain the complete optimizer row for this model");
            center = mode.values[first .. $];
            if (cast(size_t) center.ptr % double.alignof)
                throw new Exception("Misaligned Laplace mode");
        }
        // Stan 2.39.0 accesses draw_vec(0) when emitting the first constrained output.
        if (!outputs.length) throw new Exception("Laplace sampling requires a model output");
        static immutable string[] prefix = ["log_p__", "log_q__"];
        const draws = options.draws;
        if (draws <= 0 || prefix.length + outputs.length > size_t.max / double.sizeof / draws)
            throw new Exception("Invalid Laplace draw buffer dimensions");
        if (options.threads == 0 || options.threads < -1) throw new Exception("Invalid Stan thread count");
        if (numFreeParams > int.max ||
            (numFreeParams && numFreeParams > size_t.max / double.sizeof / numFreeParams))
            throw new Exception("Laplace Hessian exceeds supported dimensions");
        auto names = prefix ~ outputs;
        auto values = new double[names.length * draws];
        double[] hessian;
        if (saveHessian && numFreeParams) hessian = new double[numFreeParams * numFreeParams];
        runLaplace(center, json, jacobian, options, values, hessian);
        return LaplaceResult(Draws(values, names, [size_t(1), cast(size_t) draws, names.length]), hessian);
    }

    // TinyStan 0.3.3 copies the full flattened model width from center, including
    // generated quantities. The fresh output holds exactly draws complete rows.
    // The optional Hessian buffer holds exactly numFreeParams squared doubles.
    // Alternatively TinyStan parses a NUL-terminated in-memory JSON object and
    // calls transform_inits. Exactly one input pointer is non-null. All pointers
    // stay rooted through the synchronous call. TinyStan retains none.
    private void runLaplace(scope const(double)[] center, string json, bool jacobian, LaplaceOptions options,
                            scope double[] output, scope double[] hessian) @trusted
    {
        import core.memory : GC;
        struct Buffers { const(double)* center; const(char)* json; double* output; double* hessian; }
        auto buffers = Buffers(center.ptr, json.length ? json.toStringz : null, output.ptr, hessian.ptr);
        GC.addRange(&buffers, buffers.sizeof);
        scope(exit) GC.removeRange(&buffers);
        TinyStanError* error;
        int status;
        synchronized (inferenceLock)
        {
            version (Windows)
                if (options.threads != 1) lib.retainSamplingRuntime();
            status = lib.laplace(handle, buffers.center, buffers.json, options.seed, options.draws, jacobian,
                options.calculateLp, options.refresh, options.threads, buffers.output, output.length, buffers.hessian, &error);
        }
        if (status || error) fail(error, "TinyStan Laplace sampling failed");
    }

    // Called after checking the dense dimension. TinyStan uses a signed int for
    // each per-chain block and accepts pointers without buffer lengths.
    private size_t metricCount(SampleOptions options) const @safe
    {
        if (options.metric == Metric.unit) return 0;
        const block = options.metric == Metric.dense ? numFreeParams * numFreeParams : numFreeParams;
        if (options.chains <= 0 || block > int.max || block > size_t.max / double.sizeof / options.chains)
            throw new Exception("Inverse metric dimensions exceed supported limits");
        return options.chains * block;
    }

    /**
    Params: options = NUTS sampling settings.
    Returns: Required number of doubles for the requested saved draws.
    Throws: Exception for a closed model, invalid settings or overflow.
    */
    size_t requiredCount(SampleOptions options = SampleOptions.init) const @safe
    {
        if (!handle) throw new Exception("Closed Stan model");
        import std.math : isFinite;
        if (options.metric != Metric.unit && options.metric != Metric.diagonal && options.metric != Metric.dense)
            throw new Exception("Invalid NUTS metric");
        // TinyStan 0.3.3 narrows this dimension to int for every metric,
        // and squares it for dense metrics even with null metric buffers.
        if (numFreeParams > int.max)
            throw new Exception("NUTS parameter count exceeds TinyStan signed-int limits");
        if (options.metric == Metric.dense && numFreeParams > 46_340)
            throw new Exception("Dense NUTS metric exceeds 46,340 unconstrained parameters");
        if (options.initialInverseMetric.length)
        {
            if (options.metric == Metric.unit)
                throw new Exception("Unit metrics require an empty initial inverse metric");
            if (options.initialInverseMetric.length != metricCount(options))
                throw new Exception("Supply exactly one initial inverse metric per chain");
            if ((cast(size_t) options.initialInverseMetric.ptr) % double.alignof)
                throw new Exception("Misaligned initial inverse metric");
        }
        // A full depth-d transition takes 2^d - 1 leapfrog steps. Stan 2.39.0
        // accumulates that count in a signed 32-bit int.
        if (options.maxTreeDepth < 1 || options.maxTreeDepth > 31)
            throw new Exception("Maximum NUTS tree depth must be between 1 and 31 inclusive");
        if (!isFinite(options.stepSize) || options.stepSize <= 0)
            throw new Exception("Initial step size must be finite and positive");
        if (options.adapt) options.checkAdaptation();
        if (!options.firstChainId || (options.chains > 0 && options.chains - 1 > uint.max - options.firstChainId))
            throw new Exception("Chain IDs must fit in the positive unsigned-int range");
        // Stan 2.39.0 silently ignores 1.0. Revisit the exclusive upper bound
        // when updating Stan: https://github.com/stan-dev/stan/issues/3462
        if (!(options.stepSizeJitter >= 0 && options.stepSizeJitter < 1))
            throw new Exception("Step-size jitter must be in [0, 1). Stan 2.39.0 silently ignores 1.0.");
        if (!isFinite(options.initRadius) || options.initRadius < 0)
            throw new Exception("Initialization radius must be finite and nonnegative");
        if (options.initialValues.length > 1 && options.initialValues.length != options.chains)
            throw new Exception("Supply zero initial-value objects, one shared object, or one per chain");
        if (options.threads == 0 || options.threads < -1) throw new Exception("Invalid Stan thread count");
        return checkedCount(options.chains, options.savedRows(), columns.length);
    }

    /**
    Params: options = NUTS sampling settings.
    Returns: D-owned draws with shape [options.chains, saved rows per chain, names.length].
        Each chain contains options.draws posterior rows preceded by any saved warmup rows.
    Throws: Exception on invalid settings or inference failure.
    */
    Draws sample(SampleOptions options = SampleOptions.init) @safe
    {
        return sampleAllocated(options, requiredCount(options), null, null);
    }

    /**
    Params: options = NUTS settings, defaulting to SampleOptions.init. Adaptation must be enabled.
    Returns: D-owned draws plus one final nominal step size per chain and a flat inverse metric
        in chain order. Each diagonal block has numFreeParams entries and each dense block has
        numFreeParams squared entries in column-major order. Unit metrics return an empty slice.
        Tuning values are available whether or not warmup draws are saved.
    Throws: Exception for a closed model, invalid settings, size overflow, inference failure,
        or a chain that did not return its final inverse metric or a valid final step size.
    */
    AdaptationResult sampleWithAdaptation(SampleOptions options = SampleOptions.init) @safe
    {
        if (!options.adapt) throw new Exception("Adaptation results require adaptation to be enabled");
        const count = requiredCount(options);
        const metricSize = metricCount(options);
        // The checked draw buffer already holds at least one double per chain.
        auto stepSizes = new double[options.chains];
        double[] inverseMetric;
        if (metricSize) inverseMetric = new double[metricSize];
        auto draws = sampleAllocated(options, count, stepSizes, inverseMetric);
        return AdaptationResult(draws, stepSizes, inverseMetric);
    }

    /**
    Save NUTS draws and final adaptation state in caller-provided storage.
    Params:
        output = Writable buffer for at least requiredCount(options) doubles in chain, draw,
            column order. Each chain's saved warmup, when requested, precedes its posterior rows.
        stepSizes = Writable buffer for at least options.chains final nominal step sizes, in chain order.
        inverseMetric = Writable buffer for the final inverse metric in chain order. Each diagonal
            block has numFreeParams entries and each dense block has numFreeParams squared entries
            in column-major order. The unit metric writes no entries and accepts an empty buffer.
        options = NUTS settings, defaulting to SampleOptions.init. Adaptation must be enabled.
    Precondition: The written prefixes must be aligned, mutually disjoint, disjoint from
        initialInverseMetric, and exclusively available until the call returns.
    Returns: Number of doubles written to output. Only the required prefixes are used.
    Throws: Exception for a closed model, invalid settings, insufficient or overlapping storage,
        misalignment, overflow, incomplete draws or missing adaptation state. StanException on
        upstream failure. An unsuccessful sampling call can leave partially written outputs.
    */
    size_t sampleWithAdaptationInto(scope double[] output, scope double[] stepSizes,
                                    scope double[] inverseMetric, SampleOptions options = SampleOptions.init) @safe
    {
        import std.array : overlap;
        if (!options.adapt) throw new Exception("Adaptation results require adaptation to be enabled");
        const count = requiredCount(options);
        auto draws = outputPrefix(output, count, options.initialInverseMetric);
        auto steps = outputPrefix(stepSizes, options.chains, options.initialInverseMetric);
        auto metric = outputPrefix(inverseMetric, metricCount(options), options.initialInverseMetric);
        if (overlap(draws, steps).length || overlap(draws, metric).length || overlap(steps, metric).length)
            throw new Exception("NUTS output buffers overlap");
        runSampler(draws, options, steps, metric);
        return count;
    }

    private Draws sampleAllocated(SampleOptions options, size_t count, scope double[] stepSizes,
                                   scope double[] inverseMetric) @safe
    {
        auto values = new double[count];
        runSampler(values, options, stepSizes, inverseMetric);
        // The model is thread-local. Cache only metadata, never a previous draw buffer.
        if (!samplingLayout.names.length)
            samplingLayout = DrawLayout(columns);
        return samplingLayout.bind(values, options.chains, options.savedRows(), options.savedWarmup());
    }

    /**
    Params:
        output = Contiguous writable doubles, exclusively available during this call.
            Writes the required prefix in chain/draw/column order. The prefix must be disjoint from
            initialInverseMetric. Saved warmup rows come first within each chain.
            Failure may leave partial draws.
        options = NUTS sampling settings.
    Returns: Number of doubles written.
    Throws: Exception on invalid capacity, settings or inference failure.
    */
    size_t sampleInto(scope double[] output, SampleOptions options = SampleOptions.init) @safe
    {
        auto count = requiredCount(options);
        auto draws = outputPrefix(output, count, options.initialInverseMetric);
        runSampler(draws, options, null, null);
        return count;
    }

    private static double[] outputPrefix(return scope double[] buffer, size_t count,
                                         scope const(double)[] initialMetric) @safe
    {
        import std.array : overlap;
        if (!count) return null; // TinyStan selects outputs by pointer presence.
        if (buffer.length < count) throw new Exception("Insufficient output buffer capacity");
        if ((cast(size_t) buffer.ptr) % double.alignof)
            throw new Exception("Misaligned output buffer");
        auto prefix = buffer[0 .. count];
        if (overlap(prefix, initialMetric).length)
            throw new Exception("Initial inverse metric overlaps a NUTS output buffer");
        return prefix;
    }

    // Each output is a checked, aligned prefix, disjoint from the metric input
    // and other outputs. Fresh D arrays or the caller own the storage; the pinned
    // library joins its workers and releases its writers before returning.
    private void runSampler(scope double[] output, SampleOptions options, scope double[] stepSizes,
                            scope double[] inverseMetric) @trusted
    {
        import core.memory : GC;
        import std.math : isFinite;
        foreach (value; options.initialInverseMetric)
            if (!isFinite(value)) throw new Exception("Initial inverse metric entries must be finite");
        // Root borrowed buffers for the synchronous call. TinyStan's metric readers
        // hold pointers into the checked slice until they copy the values into Stan.
        struct Buffers
        {
            double* output;
            const(char)* inits;
            const(double)* metric;
            double* stepSizes;
            double* inverseMetric;
        }
        Buffers buffers;
        buffers.output = output.ptr;
        buffers.stepSizes = stepSizes.ptr;
        buffers.inverseMetric = inverseMetric.ptr;
        if (options.initialInverseMetric.length)
            buffers.metric = options.initialInverseMetric.ptr;
        if (options.initialValues.length)
            buffers.inits = encodeInitialValues(options.initialValues, lib.separator).toStringz;
        GC.addRange(&buffers, buffers.sizeof);
        scope(exit) GC.removeRange(&buffers);
        TinyStanError* error;
        int status;
        const chainWidth = output.length / options.chains;
        // The synchronous writer appends complete rows to each chain's block.
        // divergent__ is always zero or one. Mark its slot in the final row
        // even in reused caller storage, where old draws may look valid.
        const lastDivergent = chainWidth - columns.length + 5;
        const metricWidth = inverseMetric.length / options.chains;
        synchronized (inferenceLock)
        {
            version (Windows)
                if (options.chains > 1 || options.threads != 1)
                    lib.retainSamplingRuntime();
            foreach (chain; 0 .. options.chains)
                output[chain * chainWidth + lastDivergent] = double.nan;
            // The synchronous structured writer copies a whole metric block per
            // chain. Mark its final element so old caller data cannot mask a missing block.
            stepSizes[] = double.nan;
            if (metricWidth)
                foreach (chain; 0 .. options.chains)
                    inverseMetric[(chain + size_t(1)) * metricWidth - 1] = double.nan;
            status = lib.sample(handle, options.chains, buffers.inits, options.seed, options.firstChainId, options.initRadius,
                options.warmup, options.draws, cast(TinyStanMetric) options.metric, buffers.metric,
                options.adapt, options.adaptDelta, options.adaptGamma, options.adaptKappa, options.adaptT0,
                options.initBuffer, options.termBuffer, options.window, options.saveWarmup, options.stepSize, options.stepSizeJitter,
                options.maxTreeDepth, options.refresh, options.threads,
                buffers.output, output.length, buffers.stepSizes, buffers.inverseMetric, &error);
        }
        if (status || error) fail(error, "TinyStan sampling failed");
        import std.math : isNaN;
        foreach (chain; 0 .. options.chains)
            if (isNaN(output[chain * chainWidth + lastDivergent]))
                throw new Exception("Stan did not write all requested draws for every chain");
        foreach (step; stepSizes)
            if (!isFinite(step) || step <= 0)
                throw new Exception("Stan did not return a valid final step size for every chain");
        if (metricWidth)
            foreach (chain; 0 .. options.chains)
                if (!isFinite(inverseMetric[(chain + size_t(1)) * metricWidth - 1]))
                    throw new Exception("Stan did not return a final inverse metric for every chain");
    }

    private void fail(TinyStanError* error, string fallback)
    {
        if (!error) throw new StanException(fallback, 0);
        scope(exit) lib.freeError(error);
        auto message = lib.message(error);
        throw new StanException(message ? message.fromStringz.idup : fallback, lib.errorType(error));
    }
}

unittest
{
    import std.exception : assertThrown;
    Model empty;
    static assert(!__traits(compiles, { auto duplicate = empty; }));
    empty.close();
    assertThrown(empty.requiredCount());
}
