/// Shape and storage of inference results in TinyStan's native order.
module dstan.result;

private size_t findColumn(scope immutable(string)[] names, scope string name) @safe
{
    import std.algorithm.searching : countUntil;
    auto index = names.countUntil(name);
    if (index < 0) throw new Exception("Unknown result column: " ~ name);
    return cast(size_t) index;
}

/// Reason Stan 2.39.0 wrote a final optimizer row. Named reasons use Stan's numeric codes.
enum OptimizationTermination
{
    unknown,                     /// Missing or unrecognized final-row code.
    parameterChange = 10,        /// Absolute parameter change met its tolerance.
    objectiveChange = 20,        /// Absolute objective change met its tolerance.
    relativeObjectiveChange = 21, /// Relative objective change met its tolerance.
    gradientNorm = 30,           /// The gradient norm met its absolute tolerance.
    relativeGradient = 31,       /// The relative gradient norm met its tolerance.
    iterationLimit = 40,         /// Reached the iteration limit and returned the last iterate.
}

/// Final optimizer output, usable after closing the model.
struct OptimizationResult
{
    double[] values;           /// One D-owned row, in the same order as names.
    immutable(string)[] names; /// lp__, converged__, then flattened model output names.
    bool jacobian;             /// Parameter-transform adjustment used to optimize the objective.

    /**
    Params:
        name = Exact, case-sensitive diagnostic or flattened Stan output name.
    Returns: The value in the first matching column of the optimizer row.
    Throws: Exception if the name is absent or the row and names have different lengths.
    */
    double opIndex(scope string name) const scope @safe
    {
        if (names.length != values.length) throw new Exception("Optimizer row width differs from its names");
        return values[findColumn(names, name)];
    }
    ///
    unittest
    {
        auto mode = OptimizationResult([-3.0, 40.0, 2.5], ["lp__", "converged__", "theta"]);
        assert(mode["theta"] == 2.5);
    }
    unittest
    {
        import std.exception : assertThrown;
        auto mode = OptimizationResult([1.0], ["theta"]);
        assertThrown(mode["Theta"]);
        mode.values = null;
        assertThrown(mode["theta"]);
    }

    /**
    Interpret the raw stopping code from the second column of the optimizer row.
    Returns: An OptimizationTermination reason, or unknown for a missing or unrecognized
        code. The original numeric code remains available in values[1] when present.
    */
    @property OptimizationTermination termination() const @safe pure nothrow @nogc
    {
        import std.traits : EnumMembers;
        if (values.length > 1)
            foreach (reason; EnumMembers!OptimizationTermination)
                if (values[1] == reason) return reason;
        return OptimizationTermination.unknown;
    }
    ///
    unittest
    {
        auto result = OptimizationResult([-3.0, 40.0, 2.5], ["lp__", "converged__", "theta"]);
        assert(result.termination == OptimizationTermination.iterationLimit);
        assert(result.values[1] == 40);
    }
    unittest
    {
        OptimizationResult result;
        assert(result.termination == OptimizationTermination.unknown);
        result.values = [0.0, 0.0];
        foreach (code; [double.nan, -1.0, 0.5, 41.0])
        {
            result.values[1] = code;
            assert(result.termination == OptimizationTermination.unknown);
        }
    }
}

/// D-owned Laplace draws and curvature at the supplied optimizer mode.
struct LaplaceResult
{
    Draws draws;      /// One chain of Laplace draws with zero warmup.
    /// Second derivatives of the mode's selected log objective in unconstrained coordinates.
    /// For p = Model.numFreeParams, element (row, column) is at column * p + row.
    double[] hessian;
}

/// D-owned draws and final per-chain tuning values from adaptive NUTS.
struct AdaptationResult
{
    Draws draws;            /// Saved warmup and posterior draws, as selected by SampleOptions.
    double[] stepSizes;     /// Final nominal step size for each chain, in chain order.
    double[] inverseMetric; /// One block per chain, in initialInverseMetric layout. Empty for the unit metric.
}

/// Inference draws over contiguous D storage with flattened column names.
struct Draws
{
    private double[] storage;
    private immutable(string)[] columnNames;
    private size_t[3] dimensions;
    private size_t warmupRows;

    // The public overloads give literals and null the element type of the requested result.
    private this(size_t[3] shape, size_t savedWarmup, return scope immutable(string)[] names,
                 return scope inout(double)[] values) inout pure @safe
    {
        import core.checkedint : mulu;
        bool overflow;
        const perChain = mulu(shape[1], shape[2], overflow);
        const count = mulu(shape[0], perChain, overflow);
        if (overflow || count > size_t.max / double.sizeof || count != values.length)
            throw new Exception("Draw dimensions do not match the backing storage");
        if (names.length != shape[2]) throw new Exception("Draw column count differs from its names");
        if (savedWarmup > shape[1]) throw new Exception("Saved warmup exceeds rows per chain");
        storage = values;
        columnNames = names;
        dimensions = shape;
        warmupRows = savedWarmup;
    }

    /**
    Construct a result over existing D storage. The default-initialized result is empty.
    Params:
        values = Contiguous doubles in chain, saved row, column order. The result shares the
            storage and preserves its element qualifiers. Keep supplied storage live while using its views.
        names = Immutable flattened names in output order, including diagnostic columns. The result shares this slice.
        shape = Number of chains, saved rows per chain and columns. Their product must equal values.length.
        savedWarmup = Number of leading warmup rows in each chain, zero by default.
    Returns: A Draws with the supplied layout. Mutable draws have writable numerical elements.
    Throws: Exception for overflowing dimensions, mismatched names or storage, or excess warmup.
    */
    this(return scope double[] values, return scope immutable(string)[] names,
         size_t[3] shape, size_t savedWarmup = 0) pure @safe
    {
        this(shape, savedWarmup, names, values);
    }
    ///
    pure @safe unittest
    {
        double[] buffer = [4.0, 5.0];
        auto fit = Draws(buffer, ["theta"], [1, 2, 1], 1);
        fit.values[1] = 6.0;
        assert(buffer[1] == 6.0);
    }
    /// ditto
    this(return scope const(double)[] values, return scope immutable(string)[] names,
         size_t[3] shape, size_t savedWarmup = 0) const pure @safe
    {
        this(shape, savedWarmup, names, values);
    }
    /// ditto
    this(return scope immutable(double)[] values, return scope immutable(string)[] names,
         size_t[3] shape, size_t savedWarmup = 0) immutable pure @safe
    {
        this(shape, savedWarmup, names, values);
    }
    @safe unittest
    {
        double[4] buffer = [0, 1, 2, 3];
        immutable string[2] names = ["lp__", "theta"];
        auto fit = Draws(buffer[], names[], [1, 2, 2], 1);
        assert(fit.names is names[] && fit.shape == [1, 2, 2] && fit.savedWarmup == 1);
        assert(fit.chainValues(0) is buffer[] && fit.warmupValues(0) is buffer[0 .. 2]);
        assert(fit.posteriorValues(0) is buffer[2 .. $]);
        immutable char[5] key = "theta";
        auto theta = fit.posteriorColumn(0, key[]);
        theta.front = 4;
        assert(fit[0, 1, "theta"] == 4 && buffer[3] == 4);

        immutable double[] frozen = [1.0, 2.0];
        immutable Draws readOnly = immutable Draws(frozen, ["theta"], [1, 2, 1]);
        auto column = readOnly.posteriorColumn(0, "theta");
        assert(readOnly.values is frozen && column.back == 2);
        assert(readOnly[0, 1, "theta"] == frozen[1]);
        static assert(!__traits(compiles, column.front = 3.0));
    }
    pure @safe unittest
    {
        auto literal = immutable Draws([3.0], ["theta"], [1, 1, 1]);
        assert(literal.values[0] == 3.0);
        double[2] buffer = [1, 2];
        const(double)[] readBuffer = buffer[];
        auto borrowed = const Draws(readBuffer, ["theta"], [1, 2, 1]);
        assert(borrowed.values is readBuffer);
    }
    unittest
    {
        import std.exception : assertThrown;
        assertThrown(Draws([1.0], ["a"], [1, 2, 1]));
        assertThrown(Draws([1.0], [], [1, 1, 1]));
        assertThrown(Draws([1.0], ["a"], [1, 1, 1], 2));
        // Each product would wrap to zero and appear to match empty storage.
        assertThrown(Draws(null, ["a", "b"], [1, size_t.max / 2 + 1, 2]));
        assertThrown(Draws(null, ["a"], [size_t.max / 2 + 1, 2, 1]));
        Draws empty;
        assert(empty.shape == [0, 0, 0] && empty.names.length == 0 && empty.values.length == 0);
        static assert(!__traits(compiles, empty.shape = [1, 1, 1]));
        static assert(!__traits(compiles, empty.shape[0] = 1));
        static assert(!__traits(compiles, empty.names = ["other"]));
        static assert(!__traits(compiles, empty.savedWarmup = 1));
        static assert(!__traits(compiles, empty.values = null));
    }

    /// Returns: A slice of all numerical elements in chain, saved row, column order.
    @property inout(double)[] values() inout return scope @safe pure nothrow @nogc { return storage; }
    /// Returns: Immutable diagnostic and flattened Stan output names in column order.
    @property immutable(string)[] names() const return scope @safe pure nothrow @nogc { return columnNames; }
    /// Returns: A read-only reference to the chain, saved-row and column counts, immutable for immutable draws.
    @property ref inout(const(size_t[3])) shape() inout scope return @safe pure nothrow @nogc { return dimensions; }
    @safe unittest
    {
        static const(size_t)[] borrowShape(return ref const Draws fit) @safe { return fit.shape[]; }
        auto fit = Draws([1.0, 2.0], ["x"], [1, 2, 1]);
        assert(borrowShape(fit).ptr == fit.shape.ptr);

        immutable frozen = immutable Draws([1.0, 2.0], ["x"], [1, 2, 1]);
        immutable(size_t)[] dimensions = frozen.shape[];
        assert(dimensions.ptr == frozen.shape.ptr);
    }
    /// Returns: The number of leading warmup rows saved in each chain.
    @property size_t savedWarmup() const scope @safe pure nothrow @nogc { return warmupRows; }

    /**
    Params:
        name = Exact, case-sensitive diagnostic or flattened Stan output name.
    Returns: The zero-based index of the first matching column.
    Throws: Exception if the name is absent.
    */
    size_t columnIndex(scope string name) const scope @safe { return findColumn(columnNames, name); }
    ///
    unittest
    {
        auto fit = Draws([1.0, 2.0], ["lp__", "theta.1"], [1, 1, 2]);
        assert(fit.columnIndex("theta.1") == 1);
    }
    unittest
    {
        import std.exception : assertThrown;
        auto fit = Draws([1.0, 2.0], ["x", "x"], [1, 1, 2]);
        assert(fit.columnIndex("x") == 0);
        assertThrown(fit.columnIndex("X"));
    }

    /**
    Params:
        chain = Zero-based chain index.
        draw = Zero-based saved draw index.
        column = Zero-based output column.
    Returns: The value at the requested indices.
    Throws: Exception for out-of-range indices.
    */
    double opIndex(size_t chain, size_t draw, size_t column) const scope @safe
    {
        if (chain >= dimensions[0] || draw >= dimensions[1] || column >= dimensions[2])
            throw new Exception("Draw index outside result dimensions");
        return storage[(chain * dimensions[1] + draw) * dimensions[2] + column];
    }
    ///
    unittest
    {
        auto draws = Draws([0.1, 2.0, 0.2, 3.0], ["lp__", "theta"], [1, 2, 2]);
        assert(draws[0, 1, 1] == 3.0);
    }

    /**
    Params:
        chain = Zero-based chain index.
        draw = Zero-based saved row index, including saved warmup.
        name = Exact diagnostic or flattened Stan output name.
    Returns: The value at the requested row in the first matching column.
    Throws: Exception for an unknown name or out-of-range coordinates.
    */
    double opIndex(size_t chain, size_t draw, scope string name) const scope @safe
    {
        return this[chain, draw, columnIndex(name)];
    }
    ///
    unittest
    {
        auto fit = Draws([1.0, 2.0], ["lp__", "theta"], [1, 1, 2]);
        assert(fit[0, 0, "theta"] == 2.0);
    }

    /**
    Params:
        chain = Zero-based chain index.
    Returns: A flat slice of all saved rows in the chain, with shape[2] consecutive values per row.
        Writes through a mutable slice update the original result.
    Throws: Exception if the chain is out of range.
    */
    inout(double)[] chainValues(size_t chain) inout return scope @safe
    {
        if (chain >= dimensions[0]) throw new Exception("Chain index outside result dimensions");
        const perChain = dimensions[1] * dimensions[2];
        const start = chain * perChain;
        return storage[start .. start + perChain];
    }
    ///
    unittest
    {
        auto fit = Draws([1.0, 2.0, 3.0, 4.0], ["theta"], [2, 2, 1]);
        assert(fit.chainValues(1) == [3.0, 4.0]);
    }

    /**
    Params:
        chain = Zero-based chain index.
    Returns: A flat slice of this chain's saved warmup rows, empty when savedWarmup is zero.
    Throws: Exception if the chain is out of range.
    */
    inout(double)[] warmupValues(size_t chain) inout return scope @safe
    {
        return chainValues(chain)[0 .. warmupRows * dimensions[2]];
    }
    ///
    unittest
    {
        auto fit = Draws([1.0, 2.0], ["theta"], [1, 2, 1], 1);
        assert(fit.warmupValues(0) == [1.0]);
    }

    /**
    Params:
        chain = Zero-based chain index.
    Returns: A flat slice of the chain's rows following saved warmup, empty if all rows are warmup.
    Throws: Exception if the chain is out of range.
    */
    inout(double)[] posteriorValues(size_t chain) inout return scope @safe
    {
        return chainValues(chain)[warmupRows * dimensions[2] .. $];
    }
    ///
    unittest
    {
        auto fit = Draws([1.0, 2.0], ["theta"], [1, 2, 1], 1);
        assert(fit.posteriorValues(0) == [2.0]);
    }

    /**
    Params:
        T = Inferred type of the receiving Draws, including its qualifiers.
        chain = Zero-based chain index.
        name = Exact diagnostic or flattened Stan output name.
    Returns: A borrowed random-access range over one posterior value per row in the first
        matching column. Successive elements are shape[2] doubles apart. A mutable result
        yields writable elements. The range is empty when the chain has no posterior rows.
    Throws: Exception for an unknown name or out-of-range chain.
    */
    auto posteriorColumn(this T)(size_t chain, scope string name) return scope @safe
    {
        import std.range : stride;
        const column = columnIndex(name);
        auto rows = posteriorValues(chain);
        if (rows.length) rows = rows[column .. $];
        return rows.stride(dimensions[2]);
    }
    ///
    unittest
    {
        auto fit = Draws([0.0, 10, 1, 11, 2, 12], ["lp__", "theta"], [1, 3, 2], 1);
        auto theta = fit.posteriorColumn(0, "theta");
        assert(theta.length == 2 && theta[0] == 11 && theta[1] == 12);
        theta[0] = 42;
        assert(fit[0, 1, "theta"] == 42);
    }
    @safe unittest
    {
        static auto columnFromLocalResult() @safe
        {
            auto fit = Draws([0.0, 10, 1, 11], ["lp__", "theta"], [1, 2, 2]);
            return fit.posteriorColumn(0, "theta");
        }
        auto theta = columnFromLocalResult();
        assert(theta.front == 10 && theta.back == 11);
    }
    unittest
    {
        import std.exception : assertThrown;
        auto fit = Draws([0.0, 1, 2, 3, 4, 5, 6, 7], ["x", "y"], [2, 2, 2]);
        assert(fit.warmupValues(1).length == 0);
        assert(fit.posteriorValues(1) == fit.chainValues(1));
        const readOnly = fit;
        auto y = readOnly.posteriorColumn(1, "y");
        assert(&y[1] == &fit.values[7]);
        static assert(!__traits(compiles, y[0] = 1.0));
        assertThrown(fit.posteriorColumn(2, "y"));
        assertThrown(fit.posteriorColumn(1, "z"));
        assertThrown(fit[0, 2, "x"]);
        assertThrown(fit[2, 0, 0]);
        assertThrown(fit[0, 0, 2]);
        auto warm = Draws([1.0, 2.0], ["x", "y"], [1, 1, 2], 1);
        assert(warm.posteriorColumn(0, "y").empty);
        auto noRows = Draws(null, ["x"], [2, 0, 1]);
        assert(noRows.chainValues(1).length == 0 && noRows.posteriorColumn(1, "x").empty);
        assertThrown(Draws.init.chainValues(0));
    }
}

package size_t checkedCount(int chains, int draws, size_t columns) @safe
{
    if (chains <= 0 || draws <= 0 || columns < 7 || columns > int.max / draws)
        throw new Exception("Draw buffer exceeds TinyStan signed-int limits or has invalid dimensions");
    size_t perChain = columns * draws;
    if (perChain > size_t.max / double.sizeof / chains)
        throw new Exception("Draw buffer byte count overflows size_t");
    return perChain * chains;
}

unittest
{
    import std.exception : assertThrown;
    assert(checkedCount(2, 4, 8) == 64);
    assertThrown(checkedCount(0, 4, 8));
    assertThrown(checkedCount(1, int.max / 8 + 1, 8));
    assertThrown(checkedCount(1, 0, 8));
    assertThrown(checkedCount(1, 1, size_t.max));
    assertThrown(checkedCount(int.max, 1, int.max));
    static if (size_t.sizeof == 8)
        assert(checkedCount(2, 1, int.max) == 2 * cast(size_t)int.max);

    // Keep each chain within TinyStan's signed-int limit while making the
    // byte limit reachable with a positive int chain count on either target.
    enum columns = 8;
    enum draws = size_t.sizeof == 8 ? int.max / columns : 1;
    enum size_t perChain = draws * columns;
    enum int maxChains = size_t.max / (perChain * double.sizeof);
    static assert(maxChains > 0 && maxChains < int.max);
    assert(checkedCount(maxChains, draws, columns) == maxChains * perChain);
    assertThrown(checkedCount(maxChains + 1, draws, columns));
}
