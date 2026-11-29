/// Shape and storage of inference results in TinyStan's native order.
module dstan.result;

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

/// Sampling results own their flat D storage and copied column metadata.
struct Draws
{
    double[] values;             /// Contiguous chain, draw, column storage.
    immutable(string)[] names;   /// Diagnostic columns followed by flattened Stan outputs.
    size_t[3] shape;             /// Chains, saved rows per chain (including saved warmup), columns.
    size_t savedWarmup;          /// Number of leading warmup rows per chain, zero by default.

    /**
    Params:
        chain = Zero-based chain index.
        draw = Zero-based saved draw index.
        column = Zero-based output column.
    Returns: The value at the requested indices.
    Throws: Exception for out-of-range indices.
    */
    double opIndex(size_t chain, size_t draw, size_t column) const @safe
    {
        if (chain >= shape[0] || draw >= shape[1] || column >= shape[2])
            throw new Exception("Draw index outside result dimensions");
        return values[(chain * shape[1] + draw) * shape[2] + column];
    }
    ///
    unittest
    {
        auto draws = Draws([0.1, 2.0, 0.2, 3.0], ["lp__", "theta"], [1, 2, 2]);
        assert(draws[0, 1, 1] == 3.0);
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
}
